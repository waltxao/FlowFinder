import Foundation

// MARK: - 06-T03 目录视图三层状态与持久化（全局默认 + 目录覆盖 + 实例独立）

/// 06-3 / 06-11：目录偏好视图模式（含仅单栏可用的分栏视图）。
enum FFDirectoryViewMode: String, Codable, CaseIterable, Equatable {
    case list
    case grid
    case columns

    /// 多栏时临时回列表显示，不修改已保存的 `.columns` 偏好。
    func effectiveMode(windowColumnCount: Int) -> FFDirectoryViewMode {
        if self == .columns && windowColumnCount > 1 {
            return .list
        }
        return self
    }
}

/// 06-4：列表行距三档。
enum FFDirectoryRowDensity: String, Codable, CaseIterable, Equatable {
    case compact
    case standard
    case comfortable

    var rowHeight: Double {
        switch self {
        case .compact: return 24
        case .standard: return 30
        case .comfortable: return 36
        }
    }
}

/// 06-7：图标视图名称位置。
enum FFDirectoryLabelPosition: String, Codable, CaseIterable, Equatable {
    case auto
    case bottom
    case right

    /// 06-7：自动模式下按卡片可用宽度与图标尺寸决定名称下置或右置（手动固定优先）。
    func resolved(cardWidth: Double, iconSize: Double) -> FFDirectoryLabelPosition {
        switch self {
        case .bottom, .right:
            return self
        case .auto:
            // 宽卡 + 小/中图标适合右置提高信息密度；窄卡或大图标自动切下置防截断。
            return (cardWidth >= 520 && iconSize <= 64) ? .right : .bottom
        }
    }
}

/// 06-8：图标排列模式。
enum FFDirectoryArrangeMode: String, Codable, CaseIterable, Equatable {
    case auto
    case snap
    case free
}

/// 完整解析后的目录视图配置（全局默认叠加目录覆盖后的结果）。
struct FFDirectoryViewConfig: Codable, Equatable {
    var viewMode: FFDirectoryViewMode = .list
    var sortFieldKey: String = "name"
    var sortAscending: Bool = true
    var groupBy: String = "none"
    var folderFirst: Bool = true
    var rowDensity: FFDirectoryRowDensity = .standard
    var showHiddenFiles: Bool = false
    var showExtensions: Bool = true
    var iconSize: Double = 64
    var labelPosition: FFDirectoryLabelPosition = .auto
    var arrangeMode: FFDirectoryArrangeMode = .auto
    var visibleColumns: [String] = ["name", "kind", "size", "modified"]
    var columnOrder: [String] = ["name", "kind", "size", "modified", "created", "tags", "comment"]
    var columnWidths: [String: Double] = [:]
}

/// 06-12：稀疏补丁——仅记录用户**主动修改**的字段。
/// 切焦、收纳、关闭绝不构造全量快照回写，防止覆盖同目录另一张卡片的新设置。
struct FFDirectoryViewPatch: Codable, Equatable {
    var viewMode: FFDirectoryViewMode?
    var sortFieldKey: String?
    var sortAscending: Bool?
    var groupBy: String?
    var folderFirst: Bool?
    var rowDensity: FFDirectoryRowDensity?
    var showHiddenFiles: Bool?
    var showExtensions: Bool?
    var iconSize: Double?
    var labelPosition: FFDirectoryLabelPosition?
    var arrangeMode: FFDirectoryArrangeMode?
    var visibleColumns: [String]?
    var columnOrder: [String]?
    var columnWidths: [String: Double]?

    var isEmpty: Bool {
        viewMode == nil && sortFieldKey == nil && sortAscending == nil &&
        groupBy == nil && folderFirst == nil && rowDensity == nil &&
        showHiddenFiles == nil && showExtensions == nil && iconSize == nil &&
        labelPosition == nil && arrangeMode == nil && visibleColumns == nil &&
        columnOrder == nil && columnWidths == nil
    }

    func merging(_ newer: FFDirectoryViewPatch) -> FFDirectoryViewPatch {
        var merged = self
        if let v = newer.viewMode { merged.viewMode = v }
        if let v = newer.sortFieldKey { merged.sortFieldKey = v }
        if let v = newer.sortAscending { merged.sortAscending = v }
        if let v = newer.groupBy { merged.groupBy = v }
        if let v = newer.folderFirst { merged.folderFirst = v }
        if let v = newer.rowDensity { merged.rowDensity = v }
        if let v = newer.showHiddenFiles { merged.showHiddenFiles = v }
        if let v = newer.showExtensions { merged.showExtensions = v }
        if let v = newer.iconSize { merged.iconSize = v }
        if let v = newer.labelPosition { merged.labelPosition = v }
        if let v = newer.arrangeMode { merged.arrangeMode = v }
        if let v = newer.visibleColumns { merged.visibleColumns = v }
        if let v = newer.columnOrder { merged.columnOrder = v }
        if let v = newer.columnWidths {
            var widths = merged.columnWidths ?? [:]
            for (k, w) in v { widths[k] = w }
            merged.columnWidths = widths
        }
        return merged
    }

    func applying(to base: FFDirectoryViewConfig) -> FFDirectoryViewConfig {
        var result = base
        if let v = viewMode { result.viewMode = v }
        if let v = sortFieldKey { result.sortFieldKey = v }
        if let v = sortAscending { result.sortAscending = v }
        if let v = groupBy { result.groupBy = v }
        if let v = folderFirst { result.folderFirst = v }
        if let v = rowDensity { result.rowDensity = v }
        if let v = showHiddenFiles { result.showHiddenFiles = v }
        if let v = showExtensions { result.showExtensions = v }
        if let v = iconSize { result.iconSize = v }
        if let v = labelPosition { result.labelPosition = v }
        if let v = arrangeMode { result.arrangeMode = v }
        if let v = visibleColumns { result.visibleColumns = v }
        if let v = columnOrder { result.columnOrder = v }
        if let v = columnWidths {
            for (k, w) in v { result.columnWidths[k] = w }
        }
        return result
    }
}

/// 06-16：分组折叠键（按 目录 + 分组依据 + 组标识 独立存储）。
struct FFDirectoryGroupCollapseKey: Hashable, Codable {
    let directoryKey: String
    let groupBy: String
    let groupID: String
}

/// 目录视图三层状态持久化仓库（可注入路径，测试完全隔离）。
final class FFDirectoryViewPreferenceStore {
    static let shared = FFDirectoryViewPreferenceStore()

    struct Snapshot: Codable, Equatable {
        var schemaVersion: Int = 1
        var globalDefault: FFDirectoryViewConfig = FFDirectoryViewConfig()
        var directoryOverrides: [String: FFDirectoryViewPatch] = [:]
        var collapsedGroups: [String: [String]] = [:]
    }

    private let fileURL: URL
    private let lock = NSLock()
    private var snapshot: Snapshot

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FlowFinder/directory-view-prefs.json")
    }

    init(fileURL: URL = FFDirectoryViewPreferenceStore.defaultFileURL()) {
        self.fileURL = fileURL
        self.snapshot = Self.load(from: fileURL) ?? Snapshot()
    }

    private static func normalize(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    private static func load(from url: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    private func saveLocked() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// 新建卡片打开某目录时调用：返回「全局默认 + 目录已保存覆盖」。
    func resolvedConfig(for path: String) -> FFDirectoryViewConfig {
        let key = Self.normalize(path)
        lock.lock()
        defer { lock.unlock() }
        guard let patch = snapshot.directoryOverrides[key] else {
            return snapshot.globalDefault
        }
        return patch.applying(to: snapshot.globalDefault)
    }

    /// 06-12：用户主动修改某个字段时调用。仅合并非 nil 字段，不影响已打开的其他同目录实例。
    func recordChange(for path: String, patch: FFDirectoryViewPatch) {
        guard !patch.isEmpty else { return }
        let key = Self.normalize(path)
        lock.lock()
        let existing = snapshot.directoryOverrides[key] ?? FFDirectoryViewPatch()
        snapshot.directoryOverrides[key] = existing.merging(patch)
        saveLocked()
        lock.unlock()
    }

    /// 06-11：「应用为默认」只更新全局默认，**绝不覆盖**任何已定制的目录覆盖项。
    func applyAsGlobalDefault(_ config: FFDirectoryViewConfig) {
        lock.lock()
        snapshot.globalDefault = config
        saveLocked()
        lock.unlock()
    }

    /// 06-11：「恢复默认」仅清除目标目录的覆盖记录，不影响全局默认与其他目录。
    func resetDirectoryToDefault(path: String) {
        let key = Self.normalize(path)
        lock.lock()
        snapshot.directoryOverrides.removeValue(forKey: key)
        saveLocked()
        lock.unlock()
    }

    /// 06-16：读写分组折叠状态（键 = 目录 + 分组依据）。
    func collapsedGroupIDs(for path: String, groupBy: String) -> Set<String> {
        let key = "\(Self.normalize(path))::\(groupBy)"
        lock.lock()
        defer { lock.unlock() }
        return Set(snapshot.collapsedGroups[key] ?? [])
    }

    func setGroupCollapsed(_ collapsed: Bool, groupID: String, for path: String, groupBy: String) {
        let key = "\(Self.normalize(path))::\(groupBy)"
        lock.lock()
        var current = Set(snapshot.collapsedGroups[key] ?? [])
        if collapsed {
            current.insert(groupID)
        } else {
            current.remove(groupID)
        }
        if current.isEmpty {
            snapshot.collapsedGroups.removeValue(forKey: key)
        } else {
            snapshot.collapsedGroups[key] = current.sorted()
        }
        saveLocked()
        lock.unlock()
    }
}
