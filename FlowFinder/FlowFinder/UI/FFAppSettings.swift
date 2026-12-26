import Foundation
import AppKit

// MARK: - 设置读取（批次 1）

/// 拖拽默认行为三档（B1-06）。
enum FFDragBehavior: String {
    case finder
    case alwaysCopy
    case alwaysMove
}

/// 所有设置读取集中在这里；默认参数可注入，测试不污染真实偏好。
enum FFAppSettings {

    static func dragBehavior(defaults: UserDefaults = .standard) -> FFDragBehavior {
        guard let raw = defaults.string(forKey: FFUserDefaultsKeys.defaultFileBehavior),
              let value = FFDragBehavior(rawValue: raw) else { return .finder }
        return value
    }

    static func folderFirstSort(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: FFUserDefaultsKeys.folderFirstSort) != nil else { return true }
        return defaults.bool(forKey: FFUserDefaultsKeys.folderFirstSort)
    }

    /// T09（Plan 07）· 列表视图是否计算并显示目录占用空间。
    ///
    /// 默认 **false**：`object(forKey:)` 为 nil 时直接返回 false，而不是走 `bool()` 的零值语义 ——
    /// 后者在「键从未写过」与「显式写成 false」两种情况下都返回 false，看起来一样，
    /// 但这里刻意写明「没存过 = 关」，让默认口径在代码里可读、可测。
    static func calculateFolderSize(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: FFUserDefaultsKeys.calculateFolderSize) != nil else { return false }
        return defaults.bool(forKey: FFUserDefaultsKeys.calculateFolderSize)
    }

    static func keepSelectionPosition(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: FFUserDefaultsKeys.keepSelectionPosition)
    }

    /// 键名沿用 `confirm_file_operations`，语义收窄为「移动前确认」（B1-05）。
    static func confirmMove(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: FFUserDefaultsKeys.confirmFileOperations)
    }

    static func checkUpdateOnStartup(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: FFUserDefaultsKeys.checkUpdateOnStartup) != nil else { return true }
        return defaults.bool(forKey: FFUserDefaultsKeys.checkUpdateOnStartup)
    }

    static func smbDomain(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: FFUserDefaultsKeys.smbDefaultDomain) ?? ""
    }

    static func smbAutoReconnect(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: FFUserDefaultsKeys.smbAutoReconnect)
    }
}

// MARK: - 拖拽语义

/// 06-T01：逐项拖放操作计划，确保混卷多选时预览光标、实际执行与撤销严格一致。
struct FFDragOperationPlan: Equatable {
    let movePaths: [String]
    let copyPaths: [String]

    var isEmpty: Bool { movePaths.isEmpty && copyPaths.isEmpty }
    var hasMove: Bool { !movePaths.isEmpty }
    var hasCopy: Bool { !copyPaths.isEmpty }
    var isMixed: Bool { hasMove && hasCopy }

    /// 光标操作反馈：全移返回 .move，全拷或混卷返回 .copy（避免对跨卷复制项误示为移动）。
    var dragOperation: NSDragOperation {
        if isEmpty { return [] }
        if hasMove && !hasCopy { return .move }
        return .copy
    }

    /// 进度条与文案标签。
    var operationLabel: String {
        if isMixed { return "移动 \(movePaths.count)、复制 \(copyPaths.count)" }
        if hasMove { return "移动" }
        if hasCopy { return "复制" }
        return "操作"
    }

    /// 06-T01：按冲突处理后实际存活的源路径重算计划，确保确认框、进度条、文案与执行严格一致。
    func filtered(to allowedPaths: Set<String>) -> FFDragOperationPlan {
        FFDragOperationPlan(
            movePaths: movePaths.filter { allowedPaths.contains($0) },
            copyPaths: copyPaths.filter { allowedPaths.contains($0) }
        )
    }

    /// 撤销/重做动作名称。
    static func undoActionName(movedCount: Int, copiedCount: Int) -> String {
        if movedCount > 0 && copiedCount > 0 {
            return "移动 \(movedCount) 个、复制 \(copiedCount) 个项目"
        }
        if movedCount > 0 { return "移动 \(movedCount) 个项目" }
        return "复制 \(copiedCount) 个项目"
    }
}

/// 06-T01：逐批隔离执行的混卷传输结果（即使某一批抛出异常，已成功子批仍完整保留）。
struct FFDragBatchExecutionResult {
    var movedUndoPairs: [(src: String, dst: String)] = []
    var copiedUndoPairs: [(src: String, dst: String)] = []
    var successCount: Int = 0
    var totalCount: Int = 0
    var failureMessages: [String] = []
    var fatalError: Error?
}

enum FFDragTransferExecutor {
    /// 执行拆分后的移动与复制批次：moveBatch 与 copyBatch 各自独立捕获异常，
    /// 避免一批成功、下一批抛错时丢失已成功项的撤销/重做、缓存失效与 UI 刷新。
    static func execute(
        moveNormalSrcs: [String],
        copyNormalSrcs: [String],
        keepBoth: [(src: String, dstName: String)],
        movePathSet: Set<String>,
        destPath: String,
        moveBatch: ([String], String) throws -> [String],
        copyBatch: ([String], String) throws -> [String],
        moveSingle: (String, String) throws -> Void,
        copySingle: (String, String) throws -> Void,
        batchFailureDetail: () -> String = { "" }
    ) -> FFDragBatchExecutionResult {
        var result = FFDragBatchExecutionResult()
        result.totalCount = moveNormalSrcs.count + copyNormalSrcs.count + keepBoth.count

        if !moveNormalSrcs.isEmpty {
            do {
                let completed = try moveBatch(moveNormalSrcs, destPath)
                let pairs = completed.map { src in
                    (src: src, dst: (destPath as NSString).appendingPathComponent((src as NSString).lastPathComponent))
                }
                result.movedUndoPairs.append(contentsOf: pairs)
                result.successCount += completed.count
                if completed.count < moveNormalSrcs.count {
                    let detail = batchFailureDetail()
                    result.failureMessages.append(detail.isEmpty ? "部分移动项失败" : detail)
                }
            } catch {
                result.failureMessages.append("移动批次异常：\(error.localizedDescription)")
                result.fatalError = error
            }
        }

        if !copyNormalSrcs.isEmpty {
            do {
                let completed = try copyBatch(copyNormalSrcs, destPath)
                let pairs = completed.map { src in
                    (src: src, dst: (destPath as NSString).appendingPathComponent((src as NSString).lastPathComponent))
                }
                result.copiedUndoPairs.append(contentsOf: pairs)
                result.successCount += completed.count
                if completed.count < copyNormalSrcs.count {
                    let detail = batchFailureDetail()
                    result.failureMessages.append(detail.isEmpty ? "部分复制项失败" : detail)
                }
            } catch {
                result.failureMessages.append("复制批次异常：\(error.localizedDescription)")
                result.fatalError = error
            }
        }

        for pair in keepBoth {
            let dstFull = (destPath as NSString).appendingPathComponent(pair.dstName)
            let itemIsMove = movePathSet.contains(pair.src)
            do {
                if itemIsMove {
                    try moveSingle(pair.src, dstFull)
                    result.movedUndoPairs.append((src: pair.src, dst: dstFull))
                } else {
                    try copySingle(pair.src, dstFull)
                    result.copiedUndoPairs.append((src: pair.src, dst: dstFull))
                }
                result.successCount += 1
            } catch {
                result.failureMessages.append("保留两者失败(\((pair.src as NSString).lastPathComponent))：\(error.localizedDescription)")
            }
        }

        return result
    }
}

enum FFDragBehaviorPolicy {

    /// 06-14：悬停文件夹临时展开/进入的默认驻留时长（试调参数 560 ms，列表与网格单源共用）。
    static let springLoadDelay: TimeInterval = 0.56

    /// - finder：同盘移动 / 跨盘复制，⌘ 反转
    /// - alwaysCopy：默认复制，⌘ 反转成移动
    /// - alwaysMove：默认移动，⌘ 反转成复制
    static func shouldMove(behavior: FFDragBehavior,
                           commandPressed: Bool,
                           sameVolume: Bool) -> Bool {
        switch behavior {
        case .finder:
            return commandPressed ? !sameVolume : sameVolume
        case .alwaysCopy:
            return commandPressed
        case .alwaysMove:
            return !commandPressed
        }
    }

    /// 06-T01：逐项按源卷与目标卷生成移动/复制计划（禁止仅凭首项决定整组）。
    /// Option 单独按下不改变操作。
    static func plan(paths: [String],
                     destPath: String,
                     behavior: FFDragBehavior,
                     commandPressed: Bool,
                     isSameVolume: (String, String) -> Bool = FFVolumeIdentity.isSameVolume) -> FFDragOperationPlan {
        guard !destPath.isEmpty else {
            return FFDragOperationPlan(movePaths: [], copyPaths: [])
        }
        var movePaths: [String] = []
        var copyPaths: [String] = []
        for path in paths {
            let same = isSameVolume(path, destPath)
            if shouldMove(behavior: behavior, commandPressed: commandPressed, sameVolume: same) {
                movePaths.append(path)
            } else {
                copyPaths.append(path)
            }
        }
        return FFDragOperationPlan(movePaths: movePaths, copyPaths: copyPaths)
    }
}

// MARK: - 排序

enum FFSortPolicy {

    /// 批量排序入口（列表加载 / 排序切换走这里）。
    ///
    /// 为什么不直接 `entries.sorted { isOrderedBefore(...) }`：比较闭包每次都会读 `sortName`，
    /// 而它是 `name.lowercased()` —— 5,000 项要跑约 12 万次比较，每次比较分配两个新字符串。
    ///
    /// 做法是「装饰-排序-还原」：
    /// ① 键只算一次（`name` 一次 `lowercased()`；`fileExtension` 只在按类型排时才算 ——
    ///    它内部要构造 `URL`，5,000 项实测 32ms，按名称排时白算就是纯亏）；
    /// ② 排序期搬运的是 `Int` 下标而不是整个 `FileEntry`，排序后再按下标取回。
    /// 实测（/tmp/ff_k03_big，5,000 项，按名称升序 + 文件夹优先）：
    /// 逐条比较 64.7ms → 本入口 23.0ms。
    static func sorted(_ entries: [FileEntry],
                       field: SortField,
                       ascending: Bool,
                       folderFirst: Bool) -> [FileEntry] {
        guard entries.count > 1 else { return entries }
        // 只有按类型排才需要扩展名键；其余字段算它就是白花 32ms/5,000 项。
        let needsExtension = (field == .type)
        let keyed = entries.enumerated().map { index, entry in
            Keyed(index: index,
                  name: entry.sortName,
                  fileExtension: needsExtension ? entry.fileExtension : "",
                  isDirectory: entry.isDirectory,
                  modificationDate: entry.modificationDate,
                  size: entry.size)
        }
        let ordered = keyed.sorted { a, b in
            if folderFirst, a.isDirectory != b.isDirectory { return a.isDirectory }
            let (lhs, rhs) = ascending ? (a, b) : (b, a)
            let comparison: Bool
            switch field {
            case .name:
                comparison = lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .modifiedAt:
                comparison = lhs.modificationDate < rhs.modificationDate
            case .type:
                comparison = lhs.fileExtension.localizedCaseInsensitiveCompare(rhs.fileExtension) == .orderedAscending
            case .size:
                comparison = lhs.size < rhs.size
            }
            return comparison
        }
        return ordered.map { entries[$0.index] }
    }

    private struct Keyed {
        let index: Int
        let name: String
        let fileExtension: String
        let isDirectory: Bool
        let modificationDate: Date
        let size: UInt64
    }

    static func isOrderedBefore(_ a: FileEntry,
                                _ b: FileEntry,
                                field: SortField,
                                ascending: Bool,
                                folderFirst: Bool) -> Bool {
        if folderFirst, a.isDirectory != b.isDirectory {
            return a.isDirectory
        }
        let (lhs, rhs) = ascending ? (a, b) : (b, a)
        let comparison: Bool
        switch field {
        case .name:
            comparison = lhs.sortName.localizedCaseInsensitiveCompare(rhs.sortName) == .orderedAscending
        case .modifiedAt:
            comparison = lhs.modificationDate < rhs.modificationDate
        case .type:
            comparison = lhs.fileExtension.localizedCaseInsensitiveCompare(rhs.fileExtension) == .orderedAscending
        case .size:
            comparison = lhs.size < rhs.size
        }
        return comparison
    }
}

// MARK: - 第三方 AI 引擎配置（v0.8.1 Task 5.3）

/// AI 引擎配置的唯一读写出口。
///
/// 为什么从 `FFSettingsToolPage` 搬到这里：Task 5.3 之后设置卡片、快捷整理路由器、
/// 第三方客户端三处都要读同一份配置，键名散在视图文件里会让「改一处漏一处」。
/// 铁律不变：**只有非敏感字段进 UserDefaults，API Key 永远只进钥匙串**
/// （`FFKeychainStore` / `FFAPIKeyCenter`），本类型不提供任何把明文写进偏好的路径。
enum FFAISettings {

    static let modeKey = "ff_ai_engine_mode"
    static let providerKey = "ff_ai_engine_provider"
    static let baseURLKey = "ff_ai_engine_base_url"
    static let modelKey = "ff_ai_engine_model"
    static let metadataOnlyKey = "ff_ai_engine_metadata_only"

    /// 全部非敏感字段的键名（清空 / 审计时用）。
    static let nonSecretKeys = [modeKey, providerKey, baseURLKey, modelKey, metadataOnlyKey]

    static func load(defaults: UserDefaults = .standard) -> FFAIEngineConfig {
        let modeRaw = defaults.string(forKey: modeKey) ?? ""
        let mode = FFAIEngineConfig.Mode(rawValue: modeRaw) ?? .disabledLocalRulesOnly
        let providerRaw = defaults.string(forKey: providerKey) ?? ""
        let provider = FFThirdPartyAIProvider(rawValue: providerRaw) ?? .openAICompatible
        return FFAIEngineConfig(
            mode: mode,
            provider: provider,
            baseURL: defaults.string(forKey: baseURLKey) ?? "",
            modelName: defaults.string(forKey: modelKey) ?? "",
            metadataOnlyPrivacy: defaults.object(forKey: metadataOnlyKey) as? Bool ?? true
        )
    }

    static func save(_ config: FFAIEngineConfig, defaults: UserDefaults = .standard) {
        defaults.set(config.mode.rawValue, forKey: modeKey)
        defaults.set(config.provider.rawValue, forKey: providerKey)
        defaults.set(config.baseURL, forKey: baseURLKey)
        defaults.set(config.modelName, forKey: modelKey)
        defaults.set(config.metadataOnlyPrivacy, forKey: metadataOnlyKey)
    }

    /// 只写一个字段（模式 / provider 这类单点切换）。
    static func setMode(_ mode: FFAIEngineConfig.Mode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: modeKey)
    }

    // MARK: - 密钥（只走钥匙串）

    /// 保存 API Key。空串等价于清除，避免留下空条目。
    static func saveAPIKey(_ key: String, store: FFSecretStoring = FFAPIKeyCenter.store) throws {
        try store.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func clearAPIKey(store: FFSecretStoring = FFAPIKeyCenter.store) throws {
        try store.delete()
    }

    /// 是否已保存过（设置卡片显示「已保存在钥匙串」）。
    static func hasAPIKey(store: FFSecretStoring = FFAPIKeyCenter.store) -> Bool {
        store.hasSecret
    }

    /// 第三方 API 是否已具备发请求的条件（模式 / Base URL / 模型 / key 四件齐）。
    static func isThirdPartyReady(config: FFAIEngineConfig,
                                  store: FFSecretStoring = FFAPIKeyCenter.store) -> Bool {
        guard config.mode == .thirdPartyAPI else { return false }
        guard !config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !config.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return store.hasSecret
    }

    /// 缺什么（设置页与整理失败提示共用一句话）。
    static func missingRequirementText(config: FFAIEngineConfig,
                                       store: FFSecretStoring = FFAPIKeyCenter.store) -> String? {
        guard config.mode == .thirdPartyAPI else { return "当前 AI 路由不是「第三方 API」。" }
        if config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "缺少 Base URL。" }
        if config.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "缺少模型名称。" }
        if !store.hasSecret { return "缺少 API Key。" }
        return nil
    }
}

// MARK: - 刷新保持选中

enum FFSelectionRestore {

    /// 只保留仍然存在的路径，并沿用刷新前的选中顺序。
    static func pathsToRestore(previous: [String], available: [String]) -> [String] {
        let availableSet = Set(available)
        return previous.filter { availableSet.contains($0) }
    }
}
