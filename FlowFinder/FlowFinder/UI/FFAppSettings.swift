import Foundation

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

enum FFDragBehaviorPolicy {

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
