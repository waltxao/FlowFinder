import Foundation

/// N05（2026-12-02）：常用卡组（Saved Card Sets）持久化。
///
/// 用户把「现在这一组卡」（哪个目录、哪张设置卡、什么顺序、锁了几张）存成一个有名字的卡组，
/// 之后在总览里一键恢复。只存**可重建的最小描述**（种类 + 路径 + 工具 id），
/// 不存任何视图对象、不存标签 id —— 标签 id 每次启动都会变，存了也恢复不了。
///
/// 落盘位置：`~/Library/Application Support/FlowFinder/card-sets.json`。
/// 读取时对坏文件容错：解析失败视为空集，绝不让一个损坏的 JSON 挡住总览。
struct FFSavedCardSet: Codable, Equatable, Identifiable {

    /// 一张卡的「可重建描述」。
    struct Entry: Codable, Equatable {
        /// `folder` / `textEditor` / `settings` / `duplicateScan` / `folderSync` /
        /// `pluginCenter` / `tagManager` / `taskCenter` / `welcome`。
        var kind: String
        /// 目录卡 / 编辑器卡的路径；单例工具卡为空串。
        var path: String
        /// 工具卡的 `FFToolTabID.rawValue`；目录卡为 nil。
        var toolID: String?
        var column: Int?
        var focused: Bool?
        var sort: String?
        var ascending: Bool?
        var mode: String?
        var query: String?
        var anchor: String?
        var anchorOffset: CGFloat?
        var thumbnailJPEG: Data?

        var label: String {
            if kind == "search" { return "搜索 " + (query ?? "") }
            if kind == "newCard" { return "新卡片" }
            if !path.isEmpty { return (path as NSString).lastPathComponent }
            return FFToolTabID(rawValue: toolID ?? kind)?.title ?? kind
        }

        func matches(_ other: Self) -> Bool {
            kind == other.kind && path == other.path && toolID == other.toolID && query == other.query
        }

        init(kind: String, path: String = "", toolID: String? = nil) {
            self.kind = kind
            self.path = path
            self.toolID = toolID
        }
    }

    var id: UUID
    var name: String
    var cards: [Entry]
    var lockedCount: Int
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         cards: [Entry],
         lockedCount: Int = 0,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.cards = cards
        self.lockedCount = lockedCount
        self.createdAt = createdAt
    }

    /// 卡组摘要文案（总览胶囊条右侧的小字）。
    var summary: String { "\(cards.count) 张" }
}

/// 卡组集合的读写与增删改。全部方法都在主线程调用（总览 UI 与菜单）。
final class FFSavedCardSetStore {

    static let shared = FFSavedCardSetStore()

    /// 卡组名长度上限（命名条限制，避免胶囊条被撑爆）。
    static let maxNameLength = 24
    /// 卡组数量上限（超出淘汰最早创建的，防止无限增长）。
    static let maxSets = 20

    private let fileURL: URL
    private(set) var sets: [FFSavedCardSet] = []

    /// 测试可注入路径；生产走 Application Support。
    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        reload()
    }

    static func defaultFileURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent("FlowFinder", isDirectory: true)
            .appendingPathComponent("card-sets.json")
    }

    // MARK: - 读写

    private var readError: Error?
    private var lastLoaded: [FFSavedCardSet] = []

    func reload() {
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            lastLoaded = try decoder.decode([FFSavedCardSet].self, from: data)
            readError = nil
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            lastLoaded = []
            readError = nil
        } catch {
            readError = error
            FFDebug.log("[CARDSETS] 读取失败，保留原文件并暂停写入：" + error.localizedDescription)
        }
        sets = lastLoaded
    }

    @discardableResult
    func save() -> Bool {
        guard readError == nil else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sets) else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            lastLoaded = sets
            if self === Self.shared {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Self.changed, object: nil)
                }
            }
            return true
        } catch {
            FFDebug.log("[CARDSETS] 写入失败：\(error.localizedDescription)")
            return false
        }
    }

    static let changed = Notification.Name("FlowFinder.cardSetsChanged")

    func move(_ source: UUID, before target: UUID) {
        guard source != target, let i = sets.firstIndex(where: { $0.id == source }),
              let j = sets.firstIndex(where: { $0.id == target }) else { return }
        let item = sets.remove(at: i)
        sets.insert(item, at: j)
        if !save() { reload() }
    }

    // MARK: - 增删改

    /// 新增（同名覆盖更新内容，不新增第二条）。返回落盘后的卡组。
    @discardableResult
    func add(name: String, cards: [FFSavedCardSet.Entry], lockedCount: Int = 0) -> FFSavedCardSet? {
        let trimmed = Self.normalizedName(name)
        guard !trimmed.isEmpty, !cards.isEmpty else { return nil }
        if let existing = sets.firstIndex(where: { $0.name == trimmed }) {
            sets[existing].cards = cards
            sets[existing].lockedCount = lockedCount
            guard save() else { reload(); return nil }
            return sets[existing]
        }
        let set = FFSavedCardSet(name: trimmed, cards: cards, lockedCount: lockedCount)
        sets.append(set)
        if sets.count > Self.maxSets {
            sets.sort { $0.createdAt < $1.createdAt }
            sets.removeFirst(sets.count - Self.maxSets)
        }
        guard save() else { reload(); return nil }
        return set
    }

    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        let trimmed = Self.normalizedName(name)
        guard !trimmed.isEmpty, let index = sets.firstIndex(where: { $0.id == id }) else { return false }
        sets[index].name = trimmed
        guard save() else { reload(); return false }
        return true
    }

    /// 用当前卡片覆盖更新某一组的卡片列表。
    @discardableResult
    func update(_ id: UUID, cards: [FFSavedCardSet.Entry], lockedCount: Int) -> Bool {
        guard !cards.isEmpty, let index = sets.firstIndex(where: { $0.id == id }) else { return false }
        sets[index].cards = cards
        sets[index].lockedCount = lockedCount
        guard save() else { reload(); return false }
        return true
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return false }
        sets.remove(at: index)
        guard save() else { reload(); return false }
        return true
    }

    func set(_ id: UUID) -> FFSavedCardSet? { sets.first { $0.id == id } }

    static func normalizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxNameLength else { return trimmed }
        return String(trimmed.prefix(maxNameLength))
    }

    // MARK: - 测试入口

    var fileURLForTesting: URL { fileURL }
    func resetForTesting() {
        sets = []
        lastLoaded = []
        readError = nil
        try? FileManager.default.removeItem(at: fileURL)
    }
}
