import XCTest
@testable import FlowFinder

/// G11 · mlx-swift 双模式离线语义引擎的运行时契约。
///
/// 这些用例全部走**注入的假后端**与**临时模型目录**，绝不加载真实 Metal 上下文：
/// 真机 MLX 路径由 /tmp/mlxprobe2 的探针与上手实测覆盖，测试宿主里只验状态机。
@MainActor
final class FFSemanticBackendTests: XCTestCase {

    private var tempDirs: [URL] = []

    override func tearDown() {
        for dir in tempDirs { try? FileManager.default.removeItem(at: dir) }
        tempDirs.removeAll()
        super.tearDown()
    }

    // MARK: - 辅助

    private func makeTempDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-g11-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempDirs.append(dir)
        return dir
    }

    /// 手写一个最小 safetensors：8 字节小端头长度 + JSON 头 + 数据区。
    private func safetensors(rows: Int, columns: Int) -> Data {
        let json = "{\"weight\":{\"dtype\":\"F32\",\"shape\":[\(rows),\(columns)],\"data_offsets\":[0,\(rows * columns * 4)]}}"
        let header = Data(json.utf8)
        var out = Data()
        var length = UInt64(header.count).littleEndian
        withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
        out.append(header)
        out.append(Data(repeating: 0, count: rows * columns * 4))
        return out
    }

    /// 在目录里摆一份可被识别的模型：vocab.json + model.safetensors。
    private func writeModel(into dir: URL, tokens: [String], columns: Int) throws {
        let vocab = try JSONSerialization.data(withJSONObject: ["tokens": tokens])
        try vocab.write(to: dir.appendingPathComponent(FFSemanticModelManifest.vocabularyFileName))
        try safetensors(rows: tokens.count, columns: columns)
            .write(to: dir.appendingPathComponent(FFSemanticModelManifest.weightFileName))
    }

    /// 假后端：记录调用次数，不碰 MLX。
    private final class FakeBackend: FFSemanticBackendProtocol {
        let dimension = FFLocalEmbeddingEngine.dimension
        var residentBytes: Int { dimension * MemoryLayout<Float>.size }
        private(set) var embedCount = 0
        func embed(_ text: String) -> FFEmbedding? {
            embedCount += 1
            return FFEmbedding(values: [Float](repeating: 0.5, count: dimension))
        }
    }

    private func makeRuntime(directory: URL) -> FFEmbeddingRuntime {
        let runtime = FFEmbeddingRuntime()
        runtime.modelDirectory = directory
        runtime.enabledProvider = { true }
        runtime.platformSupported = true
        return runtime
    }

    // MARK: - 三态文案

    func testEngineStatusWordingMatchesPlanLiterally() {
        // 计划 G11 步骤 3 的三条文案是用户可见真值，逐字钉死。
        XCTAssertEqual(FFEmbeddingEngineStatus.modelReady.displayText, "MLX 本地模型已就绪")
        XCTAssertEqual(FFEmbeddingEngineStatus.lexicalFallback.displayText, "未下载模型·词法降级模式")
        XCTAssertEqual(FFEmbeddingEngineStatus.disabled.displayText, "已关闭")
        XCTAssertEqual(FFEmbeddingEngineStatus.allCases.count, 3)
    }

    func testIdleUnloadIntervalIsExactlyFiveMinutes() {
        XCTAssertEqual(FFEmbeddingRuntime.idleUnloadInterval, 300, "闲置卸载阈值必须是 5 分钟")
    }

    // MARK: - 零模型降级

    func testMissingModelFallsBackToLexicalAndNeverLoads() throws {
        let dir = try makeTempDir()
        let runtime = makeRuntime(directory: dir)
        XCTAssertEqual(runtime.status, .lexicalFallback)
        let vector = runtime.embed("发票 报销 凭证")
        XCTAssertEqual(vector.values.count, FFLocalEmbeddingEngine.dimension)
        // 与既有 FNV-1a 词法实现逐位相同 —— 降级路径不是另一套算法。
        XCTAssertEqual(vector, FFLocalEmbeddingEngine.embed("发票 报销 凭证"))
        XCTAssertFalse(runtime.isModelLoaded)
        XCTAssertEqual(runtime.loadedModelBytes, 0)
    }

    func testUnsupportedPlatformNeverLoadsSemanticBackend() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        runtime.platformSupported = false
        XCTAssertEqual(runtime.status, .lexicalFallback)
        XCTAssertNil(runtime.semanticEmbed("发票"))
        XCTAssertFalse(runtime.isModelLoaded)
    }

    // MARK: - Kill Switch

    func testKillSwitchReportsDisabledAndSkipsSemanticBackend() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        runtime.enabledProvider = { false }
        XCTAssertEqual(runtime.status, .disabled)
        XCTAssertNil(runtime.semanticEmbed("发票"))
        // 关掉 AI 仍要能搜文件名：词法向量照常返回。
        XCTAssertEqual(runtime.embed("发票").values.count, FFLocalEmbeddingEngine.dimension)
    }

    func testDisablingUnloadsLoadedModelImmediately() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        runtime.backendFactory = { _ in FakeBackend() }
        XCTAssertEqual(runtime.status, .modelReady, "有模型文件即报就绪（能力就绪，未必已载入）")
        XCTAssertNotNil(runtime.ensureLoaded())
        XCTAssertTrue(runtime.isModelLoaded)
        runtime.applyEnabled(false)
        XCTAssertFalse(runtime.isModelLoaded, "Kill Switch 必须同步卸载")
        XCTAssertEqual(runtime.loadedModelBytes, 0)
    }

    func testReEnablingClearsLoadGateSoModelCanComeBack() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        runtime.backendFactory = { _ in FakeBackend() }
        _ = runtime.ensureLoaded()
        runtime.applyEnabled(false)
        runtime.applyEnabled(true)
        XCTAssertNotNil(runtime.ensureLoaded(), "重新开启后必须能再次懒加载")
    }

    // MARK: - 懒加载与卸载

    func testSemanticBackendIsLazyLoadedOnceAndReused() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票", "报销"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        var built = 0
        runtime.backendFactory = { _ in built += 1; return FakeBackend() }
        XCTAssertEqual(built, 0, "状态查询不得触发加载")
        _ = runtime.semanticEmbed("发票")
        _ = runtime.semanticEmbed("报销 发票")
        XCTAssertEqual(built, 1, "后端只构造一次")
        XCTAssertTrue(runtime.isModelLoaded)
        XCTAssertEqual(runtime.loadedModelBytes, FFLocalEmbeddingEngine.dimension * MemoryLayout<Float>.size)
    }

    func testUnloadIsIdempotentAndStopsResidentBytes() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        runtime.backendFactory = { _ in FakeBackend() }
        _ = runtime.ensureLoaded()
        runtime.unload()
        runtime.unload()
        XCTAssertFalse(runtime.isModelLoaded)
        XCTAssertEqual(runtime.loadedModelBytes, 0)
    }

    func testFailedLoadIsNotRetriedOnEveryQuery() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: FFLocalEmbeddingEngine.dimension)
        let runtime = makeRuntime(directory: dir)
        var attempts = 0
        runtime.backendFactory = { _ in
            attempts += 1
            throw FFSemanticBackendError.unsupportedPlatform
        }
        _ = runtime.semanticEmbed("发票")
        _ = runtime.semanticEmbed("发票")
        _ = runtime.semanticEmbed("发票")
        XCTAssertEqual(attempts, 1, "加载失败后不得每次搜索都重试 IO")
        runtime.resetLoadGate()
        _ = runtime.semanticEmbed("发票")
        XCTAssertEqual(attempts, 2)
    }

    // MARK: - 清单契约

    func testManifestReadsVocabularyAndWeightShape() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票", "报销", "凭证"], columns: 128)
        let manifest = try FFSemanticModelManifest.load(from: dir)
        XCTAssertEqual(manifest.tokens, ["发票", "报销", "凭证"])
        XCTAssertEqual(manifest.rowCount, 3)
        XCTAssertEqual(manifest.dimension, 128)
    }

    func testManifestRejectsDimensionOtherThanEngineContract() throws {
        let dir = try makeTempDir()
        try writeModel(into: dir, tokens: ["发票"], columns: 64)
        let runtime = makeRuntime(directory: dir)
        // 维度不符必须在构造 MLX 后端前就被拦下（64 维向量与 128 维索引不可比）。
        XCTAssertThrowsError(try FFMLXSemanticBackend(directory: dir)) { error in
            XCTAssertEqual(error as? FFSemanticBackendError,
                           .dimensionMismatch(expected: 128, actual: 64))
        }
        XCTAssertNil(runtime.semanticEmbed("发票"))
    }

    func testManifestRejectsRowCountThatDisagreesWithVocabulary() throws {
        let dir = try makeTempDir()
        let vocab = try JSONSerialization.data(withJSONObject: ["tokens": ["发票", "报销"]])
        try vocab.write(to: dir.appendingPathComponent(FFSemanticModelManifest.vocabularyFileName))
        try safetensors(rows: 3, columns: 128)
            .write(to: dir.appendingPathComponent(FFSemanticModelManifest.weightFileName))
        XCTAssertThrowsError(try FFSemanticModelManifest.load(from: dir)) { error in
            XCTAssertEqual(error as? FFSemanticBackendError, .rowCountMismatch(vocab: 2, rows: 3))
        }
    }

    func testMissingVocabularyThrowsInsteadOfCrashing() throws {
        let dir = try makeTempDir()
        XCTAssertThrowsError(try FFSemanticModelManifest.load(from: dir)) { error in
            XCTAssertEqual(error as? FFSemanticBackendError, .missingManifest)
        }
        XCTAssertFalse(FFSemanticModelManifest.exists(in: dir))
    }

    // MARK: - 契约不变量

    func testSemanticEngineStillNeverGoesOnlineOrShipsModelInApp() {
        // 计划 G11 红线：零联网、零强拉下载。
        XCTAssertFalse(FFLocalEmbeddingEngine.usesNetwork)
        XCTAssertFalse(FFLocalEmbeddingEngine.requiresModelFile)
        XCTAssertEqual(FFLocalEmbeddingEngine.dimension, 128)
        XCTAssertLessThan(FFLocalEmbeddingEngine.residentBytes, 1024)
    }

    func testPreferredEmbedMatchesLexicalWhenNoModelPresent() throws {
        let dir = try makeTempDir()
        // 默认运行时本机没有模型目录时，门面入口必须与旧实现完全一致。
        let runtime = makeRuntime(directory: dir)
        XCTAssertEqual(runtime.embed("zoom_card"), FFLocalEmbeddingEngine.embed("zoom_card"))
    }
}