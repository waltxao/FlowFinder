import Foundation
import Defaults

// MARK: - 双模式离线语义后端（G11 · mlx-swift）

/// 本地语义引擎当前对外呈现的三态。字符串即设置卡上显示的文案，测试逐字钉死。
public enum FFEmbeddingEngineStatus: String, Equatable, CaseIterable {
    /// 模型目录齐备且平台支持：MLX 后端已就绪（可能尚未懒加载进内存）。
    case modelReady
    /// 没有模型文件、或平台不支持：退回既有 FNV-1a 词法向量 + RRF。
    case lexicalFallback
    /// 用户关掉了「本地 AI」（Kill Switch）：既不加载模型也不算词法向量。
    case disabled

    public var displayText: String {
        switch self {
        case .modelReady: return "MLX 本地模型已就绪"
        case .lexicalFallback: return "未下载模型·词法降级模式"
        case .disabled: return "已关闭"
        }
    }
}

/// 语义后端失败原因。全部都是「优雅降级」而不是崩溃，所以只用于状态文案与日志。
public enum FFSemanticBackendError: Error, Equatable {
    case unsupportedPlatform
    case missingManifest
    case unreadableManifest(String)
    case emptyVocabulary
    case dimensionMismatch(expected: Int, actual: Int)
    case rowCountMismatch(vocab: Int, rows: Int)
}

/// 模型目录里的清单真值：`model.safetensors`（权重）+ `vocab.json`（词表）。
/// 两者都只做**只读**解析，绝不联网下载（架构 §4.1 默认离线红线）。
public struct FFSemanticModelManifest: Equatable {
    public static let weightFileName = "model.safetensors"
    public static let vocabularyFileName = "vocab.json"

    public let directory: URL
    public let tokens: [String]
    /// 权重矩阵的行数（= 词表大小）。
    public let rowCount: Int
    /// 权重矩阵的列数（= 向量维度）。必须等于 `FFLocalEmbeddingEngine.dimension`，
    /// 否则向量与 Rust 索引里存的 128 维向量不可比，必须降级。
    public let dimension: Int

    public var weightURL: URL { directory.appendingPathComponent(Self.weightFileName) }

    /// 目录是否「看起来」有模型（只查文件存在，不解析内容）。
    public static func exists(in directory: URL, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        return fileManager.fileExists(atPath: directory.appendingPathComponent(weightFileName).path)
            && fileManager.fileExists(atPath: directory.appendingPathComponent(vocabularyFileName).path)
    }

    /// 纯 `Data` 解析，不依赖 MLX：维度/行数这类契约可以在任何平台先验一遍。
    public static func load(from directory: URL) throws -> FFSemanticModelManifest {
        let vocabURL = directory.appendingPathComponent(vocabularyFileName)
        let weightURL = directory.appendingPathComponent(weightFileName)
        guard let vocabData = try? Data(contentsOf: vocabURL),
              let weightData = try? Data(contentsOf: weightURL) else {
            throw FFSemanticBackendError.missingManifest
        }
        let tokens: [String]
        do {
            guard let object = try JSONSerialization.jsonObject(with: vocabData) as? [String: Any],
                  let list = object["tokens"] as? [String] else {
                throw FFSemanticBackendError.unreadableManifest("vocab.json 缺 tokens 数组")
            }
            tokens = list
        } catch let error as FFSemanticBackendError {
            throw error
        } catch {
            throw FFSemanticBackendError.unreadableManifest("vocab.json 不是合法 JSON")
        }
        guard !tokens.isEmpty else { throw FFSemanticBackendError.emptyVocabulary }
        let shape = try SafetensorsHeader.shape(of: weightData, key: "weight")
        guard shape.count == 2 else {
            throw FFSemanticBackendError.unreadableManifest("weight 必须是二维矩阵")
        }
        guard shape[0] == tokens.count else {
            throw FFSemanticBackendError.rowCountMismatch(vocab: tokens.count, rows: shape[0])
        }
        return FFSemanticModelManifest(directory: directory, tokens: tokens, rowCount: shape[0], dimension: shape[1])
    }
}

/// safetensors 头部解析（只读 8 字节长度 + JSON 头），用于在不加载权重前校验形状。
enum SafetensorsHeader {
    /// 返回指定张量的 shape。文件格式：`u64 headerLength` + `headerLength` 字节 JSON + 数据区。
    static func shape(of data: Data, key: String) throws -> [Int] {
        guard data.count > 8 else { throw FFSemanticBackendError.unreadableManifest("safetensors 过短") }
        let headerLength = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt64.self) }
        let start = 8
        guard headerLength > 0, UInt64(data.count) >= UInt64(start) + headerLength else {
            throw FFSemanticBackendError.unreadableManifest("safetensors 头长度越界")
        }
        let headerData = data.subdata(in: start..<(start + Int(headerLength)))
        guard let object = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let entry = object[key] as? [String: Any],
              let shape = entry["shape"] as? [Int] else {
            throw FFSemanticBackendError.unreadableManifest("safetensors 缺张量 \(key)")
        }
        return shape
    }
}

// MARK: - 后端契约

/// 语义后端最小契约。测试注入假后端，验证运行时状态机与幂等卸载。
protocol FFSemanticBackendProtocol: AnyObject {
    var dimension: Int { get }
    /// 后端自身持有的大致字节数（不含 MLX 内部缓存）。
    var residentBytes: Int { get }
    /// 返回已 L2 归一化的向量；词表内一个词都没命中时返回 nil（由调用方降级）。
    func embed(_ text: String) -> FFEmbedding?
}

// MARK: - MLX 后端

#if arch(arm64) && canImport(MLX)
import MLX

/// 真语义后端：`weight` 是 `[vocabSize, 128]` 的查表矩阵，文本 → 词表 id → 行向量取均值
/// → L2 归一化。整条链路都在 MLX 里算（Apple Silicon 统一内存），不联网、不下载。
final class FFMLXSemanticBackend: FFSemanticBackendProtocol {
    /// 测试宿主里一律不开 MLX：加载 Metal 上下文会让 XCTest 宿主进入 0% CPU 等待，
    /// 而本仓库的历史教训是「宿主挂死比漏测更难查」。真机路径由探针与上手实测覆盖。
    static var isSupported: Bool { !FFEmbeddingRuntime.isRunningTests }

    let dimension: Int
    private let tokenIDs: [String: Int]
    private var weight: MLXArray

    /// 权重矩阵的原始字节数：vocab × dim × 4B。
    var residentBytes: Int { tokenIDs.count * dimension * MemoryLayout<Float>.size }

    init(directory: URL) throws {
        let manifest = try FFSemanticModelManifest.load(from: directory)
        guard manifest.dimension == FFLocalEmbeddingEngine.dimension else {
            throw FFSemanticBackendError.dimensionMismatch(
                expected: FFLocalEmbeddingEngine.dimension, actual: manifest.dimension)
        }
        var map: [String: Int] = [:]
        map.reserveCapacity(manifest.tokens.count)
        for (index, token) in manifest.tokens.enumerated() { map[token] = index }
        let arrays = try loadArrays(url: manifest.weightURL, stream: .cpu)
        guard let loaded = arrays["weight"] else {
            throw FFSemanticBackendError.unreadableManifest("safetensors 缺 weight")
        }
        // 词表里的 id 只用于取行，权重按需在 GPU 上取出，避免再复制一份 64KB 级矩阵。
        self.tokenIDs = map
        self.dimension = manifest.dimension
        self.weight = loaded
    }

    func embed(_ text: String) -> FFEmbedding? {
        var ids: [Int32] = []
        for token in FFLocalEmbeddingEngine.tokenize(text) {
            if let id = tokenIDs[token] { ids.append(Int32(id)) }
        }
        guard !ids.isEmpty else { return nil }
        let index = MLXArray(ids)
        let picked = take(weight, index, axis: 0)
        var pooled = picked.mean(axis: 0)
        let norm = sqrt((pooled * pooled).sum())
        pooled = pooled / norm
        let values = pooled.asArray(Float.self)
        guard values.count == dimension else { return nil }
        return FFEmbedding(values: values)
    }

    /// 卸载：把权重交还给 MLX 的缓冲区池，再清空缓存（对应 Memory.clearCache()）。
    func release() {
        weight = MLXArray([Float](repeating: 0, count: dimension))
        Memory.clearCache()
    }
}

#else

/// 非 arm64 / 无 MLX 模块时的占位：一律不支持，运行时退回词法后端。
final class FFMLXSemanticBackend: FFSemanticBackendProtocol {
    static var isSupported: Bool { false }
    let dimension = FFLocalEmbeddingEngine.dimension
    var residentBytes: Int { 0 }
    init(directory: URL) throws { throw FFSemanticBackendError.unsupportedPlatform }
    func embed(_ text: String) -> FFEmbedding? { nil }
    func release() {}
}

#endif

// MARK: - 运行时

/// 双模式后端的运行时：懒加载、闲置 5 分钟卸载、Kill Switch 立刻卸载。
/// 所有状态变更都在串行队列上做，读取侧走 `stateLock`，保证 UI 与搜索线程都能安全取状态。
public final class FFEmbeddingRuntime {

    public static let shared = FFEmbeddingRuntime()

    /// 闲置多久自动卸载模型（计划 G11 明文 5 分钟）。
    public static let idleUnloadInterval: TimeInterval = 300

    /// 模型目录：`~/Library/Application Support/FlowFinder/Models/Embedding/`。
    public static var defaultModelDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("FlowFinder/Models/Embedding", isDirectory: true)
    }

    /// 与 App 其它位置同源的测试判定（FF_TESTING / XCTest 环境变量 / XCTestCase 类）。
    public static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["FF_TESTING"] == "1"
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private let stateLock = NSLock()
    private let queue = DispatchQueue(label: "com.flowfinder.embedding.runtime")
    private var backend: FFSemanticBackendProtocol?
    private var idleWorkItem: DispatchWorkItem?
    private var loadAttempted = false

    /// 测试注入点：换掉模型目录，避免读到用户真实目录。
    public var modelDirectory: URL = FFEmbeddingRuntime.defaultModelDirectory
    /// 测试注入点：换掉后端构造函数，验证状态机而不真的进 MLX。
    var backendFactory: ((URL) throws -> FFSemanticBackendProtocol)?
    /// 测试注入点：替换「本地 AI 是否开启」的读取。
    var enabledProvider: () -> Bool = {
        Defaults[.localAIEnabled]
    }
    /// 测试注入点：平台是否支持语义后端。
    var platformSupported: Bool = FFMLXSemanticBackend.isSupported

    init() {}

    // MARK: 状态

    /// 当前对外状态。模型存在但尚未懒加载时同样报 `modelReady`——「就绪」指能力就绪。
    public var status: FFEmbeddingEngineStatus {
        guard enabledProvider() else { return .disabled }
        guard platformSupported else { return .lexicalFallback }
        stateLock.lock()
        let loaded = backend != nil
        stateLock.unlock()
        if loaded { return .modelReady }
        return FFSemanticModelManifest.exists(in: modelDirectory) ? .modelReady : .lexicalFallback
    }

    /// 已加载模型占用的字节数；未加载为 0。
    public var loadedModelBytes: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return backend?.residentBytes ?? 0
    }

    public var isModelLoaded: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return backend != nil
    }

    // MARK: 嵌入

    /// 首选入口：语义后端可用则用它，否则退回 FNV-1a 词法向量（零崩溃、零联网）。
    public func embed(_ text: String) -> FFEmbedding {
        if let vector = semanticEmbed(text) {
            scheduleIdleUnload()
            return vector
        }
        return FFLocalEmbeddingEngine.embed(text)
    }

    /// 只走语义后端；不可用时返回 nil。给「必须知道是不是真语义」的调用方用。
    public func semanticEmbed(_ text: String) -> FFEmbedding? {
        guard let backend = ensureLoaded() else { return nil }
        return backend.embed(text)
    }

    // MARK: 加载 / 卸载

    /// 懒加载：只在首次需要时读权重。加载失败一次后不再重试（避免每次搜索都碰 IO）。
    @discardableResult
    func ensureLoaded() -> FFSemanticBackendProtocol? {
        guard enabledProvider(), platformSupported else { return nil }
        stateLock.lock()
        if let backend { stateLock.unlock(); return backend }
        if loadAttempted { stateLock.unlock(); return nil }
        loadAttempted = true
        stateLock.unlock()

        let directory = modelDirectory
        guard FFSemanticModelManifest.exists(in: directory) else { return nil }
        do {
            let factory = backendFactory ?? { try FFMLXSemanticBackend(directory: $0) }
            let created = try factory(directory)
            stateLock.lock()
            backend = created
            stateLock.unlock()
            scheduleIdleUnload()
            return created
        } catch {
            FFDebug.log("[Embedding] 语义后端加载失败，退回词法：\(error)")
            return nil
        }
    }

    /// 卸载模型并取消闲置计时。Kill Switch 与闲置超时共用这一条出口（幂等）。
    public func unload() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        stateLock.lock()
        let existing = backend
        backend = nil
        stateLock.unlock()
        if let mlx = existing as? FFMLXSemanticBackend { mlx.release() }
    }

    /// 重置「已尝试加载」的闸门，下次 `embed` 会重新尝试（设置里换目录后用）。
    public func resetLoadGate() {
        stateLock.lock(); loadAttempted = false; stateLock.unlock()
    }

    /// 闲置计时：每次成功用语义后端算完就重排一次，超时即卸载。
    func scheduleIdleUnload() {
        idleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.unload()
            FFDebug.log("[Embedding] 闲置 \(Int(Self.idleUnloadInterval))s，已卸载本地模型")
        }
        idleWorkItem = item
        queue.asyncAfter(deadline: .now() + Self.idleUnloadInterval, execute: item)
    }

    /// 与既有 Kill Switch / 设置开关接线：关掉 AI 立刻卸载，重新打开时清闸门以便懒加载。
    public func applyEnabled(_ enabled: Bool) {
        if enabled {
            resetLoadGate()
        } else {
            unload()
        }
    }
}

// MARK: - 引擎门面

extension FFLocalEmbeddingEngine {
    /// 双模式入口：有模型走 MLX，没模型走上面的 FNV-1a 词法实现。
    /// 旧调用点（以及既有的确定性测试）继续直接用 `embed(_:)`，行为零变化。
    public static func embedPreferred(_ text: String) -> FFEmbedding {
        FFEmbeddingRuntime.shared.embed(text)
    }

    /// 当前后端状态文案（设置卡「AI 引擎」分区直接显示）。
    public static var engineStatus: FFEmbeddingEngineStatus {
        FFEmbeddingRuntime.shared.status
    }
}