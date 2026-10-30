import Foundation

/// macOS Finder 原生标签的 7 种颜色 + 无色。
///
/// rawValue 必须与 `com.apple.metadata:_kMDItemUserTags` 中 "名称\n颜色索引"
/// 的索引严格一致：0=无色, 1=灰, 2=绿, 3=紫, 4=蓝, 5=黄, 6=红, 7=橙。
/// 该顺序与 Finder 标签面板的排列一致，不能按视觉习惯重排。
public enum TagColor: Int, CaseIterable, Codable, Equatable {
    case none = 0
    case grey = 1
    case green = 2
    case purple = 3
    case blue = 4
    case yellow = 5
    case red = 6
    case orange = 7

    /// App 内使用的 hex 表示；无色返回 nil（由调用方决定回退色）
    public var hex: String? {
        switch self {
        case .none: return nil
        case .grey: return "#8E8E93"
        case .green: return "#34C759"
        case .purple: return "#BF5AF2"
        case .blue: return "#0A84FF"
        case .yellow: return "#FFCC00"
        case .red: return "#FF3B30"
        case .orange: return "#FF9500"
        }
    }

    public var displayName: String {
        switch self {
        case .none: return "无色"
        case .grey: return "灰"
        case .green: return "绿"
        case .purple: return "紫"
        case .blue: return "蓝"
        case .yellow: return "黄"
        case .red: return "红"
        case .orange: return "橙"
        }
    }

    /// Finder 颜色索引 -> TagColor；越界索引按无色处理
    public static func fromFinderIndex(_ index: Int) -> TagColor {
        TagColor(rawValue: index) ?? .none
    }

    /// 任意 hex -> 最接近的系统标签色（按 RGB 欧氏距离平方）；
    /// 空串 / 非法 hex 返回 .none
    public static func fromHex(_ hex: String?) -> TagColor {
        guard let hex, !hex.isEmpty else { return .none }
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, let value = Int(cleaned, radix: 16) else { return .none }
        let target = (
            Double((value >> 16) & 0xFF),
            Double((value >> 8) & 0xFF),
            Double(value & 0xFF)
        )
        var best: (TagColor, Double)?
        for color in TagColor.allCases where color != .none {
            guard let candidateHex = color.hex,
                  let candidate = Int(candidateHex.dropFirst(), radix: 16) else { continue }
            let rgb = (
                Double((candidate >> 16) & 0xFF),
                Double((candidate >> 8) & 0xFF),
                Double(candidate & 0xFF)
            )
            let distance = pow(target.0 - rgb.0, 2) + pow(target.1 - rgb.1, 2) + pow(target.2 - rgb.2, 2)
            if best == nil || distance < best!.1 { best = (color, distance) }
        }
        return best?.0 ?? .grey
    }
}

// MARK: - 标签库

/// 标签库的落盘条目。
///
/// 身份仍是规范化名称；`id` 只用于 UI 侧引用（设置页先取快照、
/// 之后按 id 改色/排序/删除），必须跨读取稳定，否则那些操作会静默失配。
struct TagLibraryEntry: Codable, Equatable {
    var id: String
    var name: String
    var colorIndex: TagColor
    var order: Int

    init(id: String = UUID().uuidString,
         name: String,
         colorIndex: TagColor,
         order: Int) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.order = order
    }
}

enum TagLibraryMutation: Equatable {
    case added(String)
    case renamed(from: String, to: String)
    case merged(into: String)
    case rejected(String)
}

/// 标签定义的唯一真值，落盘到
/// `~/Library/Application Support/FlowFinder/Tags/TagLibrary.json`。
/// 首次使用且本地无库时从旧 UserDefaults 键迁移，再回落默认三标签。
final class TagLibraryStore {
    static let shared = TagLibraryStore()

    private(set) var entries: [TagLibraryEntry] = []
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.flowfinder.taglibrary")

    init(fileURL: URL = TagLibraryStore.defaultURL()) {
        self.fileURL = fileURL
        reload()
    }

    static func defaultURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("FlowFinder/Tags", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("TagLibrary.json")
    }

    var tags: [Tag] {
        entries.sorted { $0.order < $1.order }
            .map { tag(from: $0) }
    }

    func tag(named name: String) -> Tag? {
        let key = TagIndexStore.normalize(name)
        return entries.first { TagIndexStore.normalize($0.name) == key }
            .map { tag(from: $0) }
    }

    @discardableResult
    func add(name: String, color: TagColor) -> Tag? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let existing = tag(named: trimmed) { return existing }
        let entry = TagLibraryEntry(name: trimmed, colorIndex: color, order: entries.count)
        entries.append(entry)
        save()
        postChange()
        return tag(from: entry)
    }

    @discardableResult
    func rename(named oldName: String, to newName: String) -> TagLibraryMutation {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = entries.firstIndex(where: {
                  TagIndexStore.normalize($0.name) == TagIndexStore.normalize(oldName)
              })
        else { return .rejected("名称为空或标签不存在") }

        if let target = entries.firstIndex(where: {
            $0.order != entries[index].order
                && TagIndexStore.normalize($0.name) == TagIndexStore.normalize(trimmed)
        }) {
            let targetName = entries[target].name
            entries.remove(at: index)
            normalizeOrders()
            save()
            postChange()
            return .merged(into: targetName)
        }

        let previous = entries[index].name
        entries[index].name = trimmed
        save()
        postChange()
        return .renamed(from: previous, to: trimmed)
    }

    func setColor(named name: String, color: TagColor) {
        guard let index = entries.firstIndex(where: {
            TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name)
        }) else { return }
        entries[index].colorIndex = color
        save()
        postChange()
    }

    func delete(named name: String) {
        entries.removeAll { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name) }
        normalizeOrders()
        save()
        postChange()
    }

    func move(named name: String, to destination: Int) {
        guard let index = entries.firstIndex(where: {
            TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name)
        }) else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: min(max(destination, 0), entries.count))
        normalizeOrders()
        save()
        postChange()
    }

    /// 仅在标签库文件尚不存在时迁移旧 UserDefaults / 补种默认标签。
    /// 文件一旦存在（包括用户删光标签后落盘的 `[]`）即视为已初始化，
    /// 绝不再回填，避免删除全部标签后重启被「复活」。
    func migrateLegacyDefaultsIfNeeded(defaults: UserDefaults = .standard) {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }

        // 区分「键不存在」与「键存在但为空数组」两种来源状态：
        // - 键不存在 = 首次安装，补种默认三标签；
        // - 键存在（哪怕解码结果是 []）= 用户曾明确清空过标签，迁成空库并落盘，
        //   绝不能把空数组当成缺失去复活默认标签。
        guard defaults.object(forKey: FFUserDefaultsKeys.sidebarTags) != nil else {
            entries = [TagLibraryEntry(name: "重要", colorIndex: .red, order: 0),
                       TagLibraryEntry(name: "工作", colorIndex: .blue, order: 1),
                       TagLibraryEntry(name: "个人", colorIndex: .green, order: 2)]
            save()
            return
        }

        let legacy = defaults.data(forKey: FFUserDefaultsKeys.sidebarTags)
            .flatMap { try? JSONDecoder().decode([Tag].self, from: $0) } ?? []
        var seen = Set<String>()
        entries = legacy.compactMap { tag in
            let key = TagIndexStore.normalize(tag.name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            return TagLibraryEntry(id: tag.id,
                                   name: tag.name,
                                   colorIndex: tag.colorIndex,
                                   order: seen.count - 1)
        }
        save()
        if !entries.isEmpty { postChange() }
    }

    private func tag(from entry: TagLibraryEntry) -> Tag {
        Tag(id: entry.id, name: entry.name, colorIndex: entry.colorIndex)
    }

    private func normalizeOrders() {
        for index in entries.indices { entries[index].order = index }
    }

    private func reload() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TagLibraryEntry].self, from: data)
        else { return }
        entries = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func postChange() {
        NotificationCenter.default.post(name: .sidebarTagsDidRefresh, object: nil)
    }
}
