import AppKit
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

/// 标签数据文件（TagLibrary / rules / runs）的损坏隔离。
///
/// 解码失败时绝不覆盖原文件，而是把它移到同目录的
/// `<name>.corrupt-<timestamp>`，让下一次保存写入新文件；
/// 用户仍可从备份里抢救手工编辑过的数据。
enum TagStoreFile {
    static func quarantineCorruptStore(at url: URL,
                                       fileManager: FileManager = .default,
                                       now: Date = Date()) -> URL? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "\(url.lastPathComponent).corrupt-\(formatter.string(from: now))"
        let directory = url.deletingLastPathComponent()
        var destination = directory.appendingPathComponent(base)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(base)-\(suffix)")
            suffix += 1
        }
        do {
            try fileManager.moveItem(at: url, to: destination)
            return destination
        } catch {
            NSLog("[TagStore] 无法隔离损坏文件 %@: %@", url.path, error.localizedDescription)
            return nil
        }
    }
}

/// 标签定义的唯一真值，落盘到
/// `~/Library/Application Support/FlowFinder/Tags/TagLibrary.json`。
/// 首次使用且本地无库时从旧 UserDefaults 键迁移，再回落默认三标签。
///
/// 线程约定：UI（主线程）写、规则/预览（后台）读，因此所有读写都在同一把
/// 递归锁内完成；`entries` / `tags` / `tag(named:)` 返回快照，调用方遍历时
/// 不会与并发的增删改互相踩踏（规则预览读到的永远是某个完整状态）。
final class TagLibraryStore {
    static let shared = TagLibraryStore()

    /// 落盘信封版本；当前只读 `tags`，未来结构变更靠它迁移。
    private static let schemaVersion = 1

    private struct Envelope: Codable {
        var version: Int
        var tags: [TagLibraryEntry]
    }

    private var storage: [TagLibraryEntry] = []
    private let lock = NSRecursiveLock()
    private let fileURL: URL

    init(fileURL: URL = TagLibraryStore.defaultURLForCurrentProcess()) {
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

    /// G03A（2026-11-29 真机缺陷）：测试宿主**不得**落到真实用户标签库。
    ///
    /// 真机现场：侧栏标签区里躺着 6 个「回归红 / 后台绿 / 会话A / 原生B / 只读标签 / 读回绿」，
    /// 全部是 XCTest 用例给临时文件打标签时，经 fileTagsDidChange → TagsSidebarDataSource
    /// 「发现库外标签就补进 TagCatalog」这条**生产路径**写进真实 TagLibrary.json 的。
    /// 用户看到的是一列莫名其妙的测试垃圾，且删掉后下次跑测试又长回来。
    ///
    /// 判据与 MainWindowController.isRunningTests 同源（同一套环境变量），
    /// 命中时把共享库改签到系统临时目录 —— 测试仍能完整跑通，只是不再碰用户数据。
    static func defaultURLForCurrentProcess() -> URL {
        if isRunningTests {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("FlowFinder-TestTags", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir.appendingPathComponent("TagLibrary.json")
        }
        return defaultURL()
    }

    /// 是否运行在 XCTest（或 FF_TESTING 自检）进程里。
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["FF_TESTING"] == "1"
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// 安全快照：拿到的是当前状态，后续写入不会影响它。
    var entries: [TagLibraryEntry] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    var tags: [Tag] {
        lock.lock(); defer { lock.unlock() }
        return storage.sorted { $0.order < $1.order }.map { tag(from: $0) }
    }

    func tag(named name: String) -> Tag? {
        let key = TagIndexStore.normalize(name)
        lock.lock(); defer { lock.unlock() }
        return storage.first { TagIndexStore.normalize($0.name) == key }.map { tag(from: $0) }
    }

    @discardableResult
    func add(name: String, color: TagColor) -> Tag? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = TagIndexStore.normalize(trimmed)

        lock.lock()
        if let existing = storage.first(where: { TagIndexStore.normalize($0.name) == key }) {
            defer { lock.unlock() }
            return tag(from: existing)
        }
        let entry = TagLibraryEntry(name: trimmed, colorIndex: color, order: storage.count)
        storage.append(entry)
        saveLocked()
        lock.unlock()
        postChange()
        return tag(from: entry)
    }

    @discardableResult
    func rename(named oldName: String, to newName: String) -> TagLibraryMutation {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .rejected("名称为空或标签不存在") }
        let oldKey = TagIndexStore.normalize(oldName)
        let newKey = TagIndexStore.normalize(trimmed)

        lock.lock()
        guard let index = storage.firstIndex(where: { TagIndexStore.normalize($0.name) == oldKey }) else {
            lock.unlock()
            return .rejected("名称为空或标签不存在")
        }

        if let target = storage.firstIndex(where: {
            TagIndexStore.normalize($0.name) == newKey && $0.id != storage[index].id
        }) {
            let targetName = storage[target].name
            storage.remove(at: index)
            normalizeOrdersLocked()
            saveLocked()
            lock.unlock()
            postChange()
            return .merged(into: targetName)
        }

        let previous = storage[index].name
        storage[index].name = trimmed
        saveLocked()
        lock.unlock()
        postChange()
        return .renamed(from: previous, to: trimmed)
    }

    func setColor(named name: String, color: TagColor) {
        let key = TagIndexStore.normalize(name)
        lock.lock()
        guard let index = storage.firstIndex(where: {
            TagIndexStore.normalize($0.name) == key
        }) else {
            lock.unlock()
            return
        }
        storage[index].colorIndex = color
        saveLocked()
        lock.unlock()
        postChange()
    }

    func delete(named name: String) {
        let key = TagIndexStore.normalize(name)
        lock.lock()
        storage.removeAll { TagIndexStore.normalize($0.name) == key }
        normalizeOrdersLocked()
        saveLocked()
        lock.unlock()
        postChange()
    }

    func move(named name: String, to destination: Int) {
        let key = TagIndexStore.normalize(name)
        lock.lock()
        guard let index = storage.firstIndex(where: {
            TagIndexStore.normalize($0.name) == key
        }) else {
            lock.unlock()
            return
        }
        let entry = storage.remove(at: index)
        storage.insert(entry, at: min(max(destination, 0), storage.count))
        normalizeOrdersLocked()
        saveLocked()
        lock.unlock()
        postChange()
    }

    /// 仅在标签库文件尚不存在时迁移旧 UserDefaults / 补种默认标签。
    /// 文件一旦存在（包括用户删光标签后落盘的 `[]`）即视为已初始化，
    /// 绝不再回填，避免删除全部标签后重启被「复活」。
    func migrateLegacyDefaultsIfNeeded(defaults: UserDefaults = .standard) {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }

        var changed = false
        var seeded = false
        lock.lock()
        // 区分「键不存在」与「键存在但为空数组」两种来源状态：
        // - 键不存在 = 首次安装，补种默认三标签；
        // - 键存在（哪怕解码结果是 []）= 用户曾明确清空过标签，迁成空库并落盘，
        //   绝不能把空数组当成缺失去复活默认标签。
        if defaults.object(forKey: FFUserDefaultsKeys.sidebarTags) == nil {
            storage = [TagLibraryEntry(name: "重要", colorIndex: .red, order: 0),
                       TagLibraryEntry(name: "工作", colorIndex: .blue, order: 1),
                       TagLibraryEntry(name: "个人", colorIndex: .green, order: 2)]
            seeded = true
            changed = true
        } else {
            let legacy = defaults.data(forKey: FFUserDefaultsKeys.sidebarTags)
                .flatMap { try? JSONDecoder().decode([Tag].self, from: $0) } ?? []
            var seen = Set<String>()
            storage = legacy.compactMap { tag in
                let key = TagIndexStore.normalize(tag.name)
                guard !key.isEmpty, seen.insert(key).inserted else { return nil }
                return TagLibraryEntry(id: tag.id,
                                       name: tag.name,
                                       colorIndex: tag.colorIndex,
                                       order: seen.count - 1)
            }
            changed = !storage.isEmpty
        }
        saveLocked()
        lock.unlock()
        if changed && !seeded { postChange() }
    }

    private func tag(from entry: TagLibraryEntry) -> Tag {
        Tag(id: entry.id, name: entry.name, colorIndex: entry.colorIndex)
    }

    private func normalizeOrdersLocked() {
        for index in storage.indices { storage[index].order = index }
    }

    /// 新版写入带 `version` 信封；旧版裸数组仍可读（见 reload）。
    private func saveLocked() {
        let data: Data
        do {
            data = try JSONEncoder().encode(Envelope(version: Self.schemaVersion, tags: storage))
        } catch {
            FFLog.error("TagStore 编码失败: \(error)", log: FFLog.bridge)
            return
        }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            FFLog.error("TagStore 写盘失败 \(fileURL.path): \(error)", log: FFLog.bridge)
        }
    }

    private func reload() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            lock.lock(); storage = envelope.tags; lock.unlock()
            return
        }
        // 旧版本落盘的是裸 `[TagLibraryEntry]`，必须继续可读。
        if let legacy = try? decoder.decode([TagLibraryEntry].self, from: data) {
            lock.lock(); storage = legacy; lock.unlock()
            return
        }
        // 损坏：先隔离到 `.corrupt-<timestamp>`，绝不覆盖原文件，再从空库开始。
        _ = TagStoreFile.quarantineCorruptStore(at: fileURL)
    }

    /// 以 Finder 标签清单为唯一真源同步侧栏标签库（增强型标签插件未就绪时）。
    ///
    /// - 仅保留 Finder 侧栏可见标签，严格保持 Finder 的顺序、名称与 7 色索引；
    /// - 按规范化名称复用既有 `id`，避免侧栏/管理页 UI 身份抖动；
    /// - `allowEmpty == true` 时（成功解析到合法的 SyncedPreferences `FinderTags`），允许清空侧栏标签，
    ///   防止用户在 Finder 全部隐藏后旧清单残留或被 Spotlight 回填；
    /// - 内容无变化时不写盘也不广播。
    func syncFromFinder(_ records: [FinderTagRecord], allowEmpty: Bool = false) {
        let visible = records.filter(\.isVisibleInSidebar)
        guard !visible.isEmpty || allowEmpty else { return }

        lock.lock()
        let existingByKey = Dictionary(
            storage.map { (TagIndexStore.normalize($0.name), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var seen = Set<String>()
        var next: [TagLibraryEntry] = []
        for record in visible {
            let trimmed = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = TagIndexStore.normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let id = existingByKey[key]?.id ?? UUID().uuidString
            next.append(TagLibraryEntry(id: id,
                                        name: trimmed,
                                        colorIndex: record.colorIndex,
                                        order: next.count))
        }
        guard next != storage else {
            lock.unlock()
            return
        }
        storage = next
        saveLocked()
        lock.unlock()
        postChange()
    }

    private func postChange() {
        // UI 观察者（侧栏/管理页）必须在主线程收到；后台测试/迁移写库时不能
        // 在写线程同步回调 AppKit，否则观察者里的 main.sync 会把写线程卡死。
        let post = { ffNotify(name: .sidebarTagsDidRefresh, object: nil) }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

// MARK: - Finder 标签清单同步（增强型标签插件未就绪时的唯一真源）

/// Finder `SyncedPreferences/com.apple.finder.plist` 里的单条标签记录。
struct FinderTagRecord: Equatable {
    let name: String
    let colorIndex: TagColor
    let isVisibleInSidebar: Bool
}

/// 读取并持续监听 macOS Finder 标签清单，使 FlowFinder 侧栏标签与 Finder 保持 1:1 同步。
///
/// 多源策略（按优先级，不再因单路径缺失而静默退回默认三标签）：
/// 1. `~/Library/SyncedPreferences/com.apple.finder.plist`（`values.FinderTagDict.value.FinderTags` 或顶层 `FinderTags`）
/// 2. `~/Library/Preferences/com.apple.finder.plist`（`FavoriteTagNames`，结合 `NSWorkspace.shared.fileLabels` 映射 7 色索引）
/// 3. Spotlight 已使用标签补充（`mdfind 'kMDItemUserTags == *'` 抽样读取原生 `_kMDItemUserTags`，补全 Finder 中已使用但未出现在上述 plist 中的自定义标签）
final class FinderTagSyncService {
    static let shared = FinderTagSyncService()

    private let queue = DispatchQueue(label: "com.flowfinder.findertagsync", qos: .utility)
    private var dirSources: [DispatchSourceFileSystemObject] = []
    private var activeObserver: NSObjectProtocol?
    private var debounceWork: DispatchWorkItem?
    private var isMonitoring = false

    private init() {}

    static var defaultPlistURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/SyncedPreferences/com.apple.finder.plist")
    }

    static var localFinderPrefsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/com.apple.finder.plist")
    }

    /// Finder `SyncedPreferences` 解析结果：区分「合法（含合法空集）」「损坏/畸形」「文件缺失」。
    enum FinderTagParseResult: Equatable {
        case valid([FinderTagRecord])
        case unavailable
    }

    /// 内部读取结果：用于 `syncNow` 严格区分「文件不存在」与「文件存在但损坏/无权限」，
    /// 避免主数据源损坏时被备用 Spotlight / FavoriteTagNames 覆盖正确清单。
    enum FinderTagSourceReadResult: Equatable {
        case valid([FinderTagRecord])
        case corrupt
        case missing
    }

    static func readPrimarySource(at url: URL) -> FinderTagSourceReadResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        guard let data = try? Data(contentsOf: url) else {
            return .corrupt
        }
        switch parseFinderTagsResult(from: data) {
        case .valid(let records): return .valid(records)
        case .unavailable: return .corrupt
        }
    }

    /// 解析 `SyncedPreferences/com.apple.finder.plist` 中的 `FinderTags`（保留成功/失败状态）。
    /// 若 `FinderTags` 中存在缺失有效名称 `n` 的畸形字典，整份视为 `.unavailable` 以免误清空现有清单。
    static func parseFinderTagsResult(from data: Data) -> FinderTagParseResult {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return .unavailable
        }
        let rawTags: [[String: Any]]?
        if let values = root["values"] as? [String: Any],
           let tagDict = values["FinderTagDict"] as? [String: Any],
           let value = tagDict["value"] as? [String: Any],
           let list = value["FinderTags"] as? [[String: Any]] {
            rawTags = list
        } else if let tagDict = root["FinderTagDict"] as? [String: Any],
                  let value = tagDict["value"] as? [String: Any],
                  let list = value["FinderTags"] as? [[String: Any]] {
            rawTags = list
        } else if let list = root["FinderTags"] as? [[String: Any]] {
            rawTags = list
        } else {
            rawTags = nil
        }
        guard let rawTags else { return .unavailable }
        var records: [FinderTagRecord] = []
        records.reserveCapacity(rawTags.count)
        for item in rawTags {
            guard let name = item["n"] as? String else {
                return .unavailable
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return .unavailable
            }
            let colorIdx = (item["l"] as? Int) ?? (item["l"] as? NSNumber)?.intValue ?? 0
            let visible: Bool
            if let v = item["v"] as? Bool {
                visible = v
            } else if let num = item["v"] as? NSNumber {
                visible = num.boolValue
            } else if let p = item["p"] as? Bool {
                visible = p
            } else if let num = item["p"] as? NSNumber {
                visible = num.boolValue
            } else {
                // Finder 未在侧栏勾选的标签常省略 "v" 键，不可默认视为可见，避免多出一堆未用默认标签。
                visible = false
            }
            records.append(FinderTagRecord(name: trimmed,
                                           colorIndex: TagColor.fromFinderIndex(colorIdx),
                                           isVisibleInSidebar: visible))
        }
        return .valid(records)
    }

    /// 解析 `SyncedPreferences/com.apple.finder.plist` 中的 `FinderTags`。
    static func parseFinderTags(from data: Data) -> [FinderTagRecord] {
        switch parseFinderTagsResult(from: data) {
        case .valid(let records): return records
        case .unavailable: return []
        }
    }

    /// 解析本地 `~/Library/Preferences/com.apple.finder.plist` 中的 `FavoriteTagNames`，
    /// 并通过 `NSWorkspace.shared.fileLabels`（索引 0...7 与 Finder 颜色索引一一对应）反推系统标签色。
    static func parseLocalFinderFavoriteTags(from data: Data,
                                             systemLabels: [String] = NSWorkspace.shared.fileLabels) -> [FinderTagRecord] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let names = root["FavoriteTagNames"] as? [String] else {
            return []
        }
        var colorByLabelKey: [String: TagColor] = [:]
        for (idx, label) in systemLabels.enumerated() where idx > 0 {
            let key = TagIndexStore.normalize(label)
            if !key.isEmpty { colorByLabelKey[key] = TagColor.fromFinderIndex(idx) }
        }
        let builtinFallback: [(String, TagColor)] = [
            ("红色", .red), ("red", .red),
            ("橙色", .orange), ("orange", .orange),
            ("黄色", .yellow), ("yellow", .yellow),
            ("绿色", .green), ("green", .green),
            ("蓝色", .blue), ("blue", .blue),
            ("紫色", .purple), ("purple", .purple),
            ("灰色", .grey), ("gray", .grey), ("grey", .grey),
        ]
        for (name, color) in builtinFallback {
            let key = TagIndexStore.normalize(name)
            if colorByLabelKey[key] == nil { colorByLabelKey[key] = color }
        }

        var seen = Set<String>()
        return names.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = TagIndexStore.normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            let color = colorByLabelKey[key] ?? .none
            return FinderTagRecord(name: trimmed, colorIndex: color, isVisibleInSidebar: true)
        }
    }

    /// 通过 Spotlight 发现本机已打在文件/文件夹上的真实 Finder 标签（保留准确的颜色索引）。
    private static func discoverSpotlightTags(limit: Int = 180) -> [FinderTagRecord] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemUserTags == *"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let group = DispatchGroup()
        group.enter()
        var output = Data()
        DispatchQueue.global(qos: .utility).async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        if group.wait(timeout: .now() + .seconds(3)) == .timedOut {
            process.terminate()
            return []
        }
        process.waitUntilExit()
        guard let text = String(data: output, encoding: .utf8) else { return [] }
        let paths = text.split(separator: "\n").prefix(limit).map(String.init)
        let io = NativeTagIO()
        var byKey: [String: FinderTagRecord] = [:]
        var orderedKeys: [String] = []
        for path in paths {
            guard let tags = try? io.read(path: path), !tags.isEmpty else { continue }
            for tag in tags {
                let key = TagIndexStore.normalize(tag.name)
                guard !key.isEmpty else { continue }
                if let existing = byKey[key] {
                    if existing.colorIndex == .none && tag.colorIndex != .none {
                        byKey[key] = FinderTagRecord(name: existing.name,
                                                     colorIndex: tag.colorIndex,
                                                     isVisibleInSidebar: true)
                    }
                } else {
                    byKey[key] = FinderTagRecord(name: tag.name,
                                                 colorIndex: tag.colorIndex,
                                                 isVisibleInSidebar: true)
                    orderedKeys.append(key)
                }
            }
        }
        return orderedKeys.compactMap { byKey[$0] }
    }

    /// 快速读取 Finder 偏好 plist（毫秒级，可安全用于启动首帧同步）。
    ///
    /// 仅在 `SyncedPreferences/com.apple.finder.plist` 存在且包含显式可见标签时返回；
    /// 不再硬编码回落 7 色系统标签，避免把用户在 Finder 取消勾选的默认标签塞进侧栏。
    static func readSystemFinderTags(from url: URL = defaultPlistURL,
                                     localPrefsURL: URL = localFinderPrefsURL) -> [FinderTagRecord] {
        if let data = try? Data(contentsOf: url) {
            let synced = parseFinderTags(from: data)
            let visibleSynced = synced.filter(\.isVisibleInSidebar)
            if !visibleSynced.isEmpty {
                FFLog.debug("[FinderTagSync] 从 SyncedPreferences 读取 \(visibleSynced.count) 条可见标签", log: FFLog.bridge)
                return visibleSynced
            }
        }
        return []
    }

    static func mergeFinderRecords(primary: [FinderTagRecord],
                                   isCompleteSyncedSource: Bool,
                                   discovered: [FinderTagRecord]) -> [FinderTagRecord] {
        guard !discovered.isEmpty else { return primary }
        let discoveredByKey = Dictionary(
            discovered.map { (TagIndexStore.normalize($0.name), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [FinderTagRecord] = []
        var seen = Set<String>()
        for rec in primary {
            let key = TagIndexStore.normalize(rec.name)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            var color = rec.colorIndex
            if color == .none, let found = discoveredByKey[key], found.colorIndex != .none {
                color = found.colorIndex
            }
            result.append(FinderTagRecord(name: rec.name,
                                          colorIndex: color,
                                          isVisibleInSidebar: rec.isVisibleInSidebar))
        }
        if !isCompleteSyncedSource {
            for rec in discovered {
                let key = TagIndexStore.normalize(rec.name)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                result.append(rec)
            }
        }
        return result
    }

    /// 启动首帧快速同步（仅读本地 plist，不跑 Spotlight），保证侧栏第一帧即与 Finder 对齐。
    /// - 主源 `.valid`（含合法空集）：直接同步并允许清空；
    /// - 主源 `.corrupt`：保护现有清单，绝不回退备用数据源；
    /// - 主源 `.missing`：才回退 Preferences/FavoriteTagNames。
    func syncFastNow(into store: TagLibraryStore = .shared,
                     plistURL: URL = defaultPlistURL,
                     localPrefsURL: URL = localFinderPrefsURL) {
        switch Self.readPrimarySource(at: plistURL) {
        case .valid(let records):
            store.syncFromFinder(records, allowEmpty: true)
            return
        case .corrupt:
            FFLog.debug("[FinderTagSync] 主源存在但损坏/不可读，保护现有清单", log: FFLog.bridge)
            return
        case .missing:
            break
        }
        let records = Self.readSystemFinderTags(from: plistURL, localPrefsURL: localPrefsURL)
        guard !records.isEmpty else { return }
        store.syncFromFinder(records)
    }

    /// 完整后台同步（优先 SyncedPreferences 合法真源；主源存在但损坏时保护现有清单；仅主源缺失时才回退 Spotlight / FavoriteTagNames）。
    func syncNow(into store: TagLibraryStore = .shared,
                 plistURL: URL = defaultPlistURL,
                 localPrefsURL: URL = localFinderPrefsURL,
                 completion: (() -> Void)? = nil) {
        queue.async {
            defer { completion?() }
            switch Self.readPrimarySource(at: plistURL) {
            case .valid(let allRecords):
                let syncedVisible = allRecords.filter(\.isVisibleInSidebar)
                if syncedVisible.isEmpty {
                    store.syncFromFinder([], allowEmpty: true)
                } else {
                    let discovered = Self.discoverSpotlightTags()
                    let merged = Self.mergeFinderRecords(primary: syncedVisible,
                                                         isCompleteSyncedSource: true,
                                                         discovered: discovered)
                    store.syncFromFinder(merged, allowEmpty: true)
                }
                return
            case .corrupt:
                FFLog.debug("[FinderTagSync] 主源存在但损坏/不可读，保护现有清单，跳过备用回退", log: FFLog.bridge)
                return
            case .missing:
                break
            }
            let discovered = Self.discoverSpotlightTags()
            if !discovered.isEmpty {
                FFLog.debug("[FinderTagSync] 从 Spotlight 发现 \(discovered.count) 条已用标签", log: FFLog.bridge)
                store.syncFromFinder(discovered)
                return
            }
            if let data = try? Data(contentsOf: localPrefsURL) {
                let favorites = Self.parseLocalFinderFavoriteTags(from: data)
                if !favorites.isEmpty {
                    FFLog.debug("[FinderTagSync] 兜底读取 Preferences/FavoriteTagNames \(favorites.count) 条标签", log: FFLog.bridge)
                    store.syncFromFinder(favorites)
                }
            }
        }
    }

    /// 开始监听 Finder 偏好目录变动与应用回到前台，自动同步 Finder 新增/改名/改色/排序。
    func startMonitoring(store: TagLibraryStore = .shared,
                         plistURL: URL = defaultPlistURL,
                         localPrefsURL: URL = localFinderPrefsURL) {
        queue.async { [weak self] in
            guard let self, !self.isMonitoring else { return }
            self.isMonitoring = true

            let watchDirs = Array(Set([
                plistURL.deletingLastPathComponent().path,
                localPrefsURL.deletingLastPathComponent().path
            ]))
            for dirPath in watchDirs {
                let fd = Darwin.open(dirPath, O_EVTONLY)
                guard fd >= 0 else { continue }
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: [.write, .rename, .extend, .attrib],
                    queue: self.queue
                )
                source.setEventHandler { [weak self] in
                    self?.scheduleSync(into: store, plistURL: plistURL, localPrefsURL: localPrefsURL)
                }
                source.setCancelHandler {
                    Darwin.close(fd)
                }
                self.dirSources.append(source)
                source.resume()
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.activeObserver = NotificationCenter.default.addObserver(
                    forName: NSApplication.didBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.scheduleSync(into: store, plistURL: plistURL, localPrefsURL: localPrefsURL)
                }
            }
        }
    }

    private func scheduleSync(into store: TagLibraryStore,
                              plistURL: URL,
                              localPrefsURL: URL) {
        queue.async { [weak self] in
            guard let self else { return }
            self.debounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.syncNow(into: store, plistURL: plistURL, localPrefsURL: localPrefsURL)
            }
            self.debounceWork = work
            self.queue.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }
}

// MARK: - 文件标签 IO（原生 xattr 单源）

enum TagIOError: Error, Equatable {
    case unsupported
    case readOnly
    /// 原生 xattr 存在但内容无法解析（损坏的 plist / 非法编码）
    case malformed
    case failed(Int32)

    static func from(errno code: Int32) -> TagIOError {
        switch code {
        case EACCES, EPERM, EROFS: return .readOnly
        case ENOTSUP, EOPNOTSUPP: return .unsupported
        default: return .failed(code)
        }
    }
}

/// 文件标签的读写端口。生产实现是 `NativeTagIO`；测试可注入失败/记录实现。
protocol TagIO {
    func read(path: String) throws -> [Tag]
    func write(_ tags: [Tag], path: String) throws
    /// 旧自有 xattr（`com.flowfinder.tags`）内容；nil 表示不存在或不可解码
    func legacyTags(path: String) throws -> [Tag]?
    func removeLegacy(path: String)
}

/// 只读写 Finder 原生 `com.apple.metadata:_kMDItemUserTags`。
///
/// 格式：binary plist 字符串数组，每项 `名称\n颜色索引`。
/// 旧自有 xattr 仅作为迁移来源读取，任何写入都不再产生它。
struct NativeTagIO: TagIO {
    static let nativeName = "com.apple.metadata:_kMDItemUserTags"
    static let legacyName = "com.flowfinder.tags"

    func read(path: String) throws -> [Tag] {
        guard let data = try readXattr(path: path, name: Self.nativeName) else { return [] }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            guard let entries = plist as? [String] else { throw TagIOError.malformed }
            return entries.compactMap(Self.tag(fromEntry:))
        }
        // 旧错误格式：换行串，按两两配对。二进制 plist 损坏时不能当作空标签，
        // 否则读失败会被下游误判为「原生无标签」并用旧数据覆盖。
        guard let raw = String(data: data, encoding: .utf8),
              !raw.hasPrefix("bplist"),
              !raw.contains("\0") else {
            throw TagIOError.malformed
        }
        return Self.parseLegacyLines(raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    func write(_ tags: [Tag], path: String) throws {
        let unique = Self.dedupe(tags)
        if unique.isEmpty {
            try removeXattr(path: path, name: Self.nativeName)
            return
        }
        let entries = unique.map { "\($0.name)\n\($0.colorIndex.rawValue)" }
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        try writeXattr(path: path, name: Self.nativeName, data: data)
    }

    func legacyTags(path: String) throws -> [Tag]? {
        guard let data = try readXattr(path: path, name: Self.legacyName) else { return nil }
        return try JSONDecoder().decode([Tag].self, from: data)
    }

    func removeLegacy(path: String) {
        try? removeXattr(path: path, name: Self.legacyName)
    }

    /// 按规范化名称去重，并把颜色收敛到 7 色 hex（无色为空串）。
    static func dedupe(_ tags: [Tag]) -> [Tag] {
        var seen = Set<String>()
        return tags.compactMap { tag in
            let key = TagIndexStore.normalize(tag.name)
            guard !key.isEmpty, seen.insert(key).inserted else { return nil }
            var normalized = tag
            normalized.color = tag.colorIndex.hex ?? ""
            return normalized
        }
    }

    static func tag(fromEntry entry: String) -> Tag? {
        let parts = entry.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let rawName = parts.first else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let index = parts.dropFirst().compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.first ?? 0
        return Tag(name: name, colorIndex: TagColor.fromFinderIndex(index))
    }

    static func parseLegacyLines(_ lines: [String]) -> [Tag] {
        var tags: [Tag] = []
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || Int(line) != nil { index += 1; continue }
            var color = TagColor.none
            if index + 1 < lines.count, let next = Int(lines[index + 1].trimmingCharacters(in: .whitespacesAndNewlines)) {
                color = TagColor.fromFinderIndex(next)
                index += 2
            } else {
                index += 1
            }
            tags.append(Tag(name: line, colorIndex: color))
        }
        return tags
    }

    private func readXattr(path: String, name: String) throws -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        if size < 0 {
            // 属性不存在 = 无标签；其它错误（EIO/EACCES…）必须上抛，
            // 读失败不得伪装成「空标签」。
            guard errno == ENOATTR else { throw TagIOError.from(errno: errno) }
            return nil
        }
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let result = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        if result < 0 {
            guard errno == ENOATTR else { throw TagIOError.from(errno: errno) }
            return nil
        }
        return data
    }

    private func writeXattr(path: String, name: String, data: Data) throws {
        let result = data.withUnsafeBytes { setxattr(path, name, $0.baseAddress, data.count, 0, 0) }
        guard result == 0 else { throw TagIOError.from(errno: errno) }
    }

    private func removeXattr(path: String, name: String) throws {
        let result = removexattr(path, name, 0)
        guard result == 0 || errno == ENOATTR else { throw TagIOError.from(errno: errno) }
    }
}

/// 写入失败卷的会话内标签：只在内存，不落盘、不进 TagIndexStore。
enum TagSessionReason: String, Equatable { case unsupported, readOnly }

/// SMB / 只读卷的提示文案（spec §5.3）。
/// 文案区分「不支持」与「只读」，窗口层按卷根每会话只提示一次。
enum TagSessionPromptPolicy {
    static func title(for reason: TagSessionReason) -> String {
        switch reason {
        case .unsupported: return "这个磁盘不支持同步标签"
        case .readOnly: return "磁盘只读"
        }
    }

    static func message(for reason: TagSessionReason) -> String {
        switch reason {
        case .unsupported: return "这个磁盘不支持同步标签。标签仅在本次打开 FlowFinder 期间可见，访达中不会显示。"
        case .readOnly: return "这个磁盘只能读取。退出 FlowFinder 后，本次添加的标签不会保留。"
        }
    }

    /// 已有 sheet 占用窗口时的底部 banner 文案（避免 NSAlert 抢 sheet 崩溃）。
    static func bannerText(for reason: TagSessionReason, volume: String) -> String {
        volume.isEmpty ? message(for: reason) : "\(message(for: reason))（磁盘：\(volume)）"
    }
}

/// 每卷每会话只提示一次的纯状态门（窗口层持有，测试可独立验证）。
struct TagSessionPromptGate {
    private(set) var shownVolumes: Set<String> = []

    /// 首次遇到该卷返回 true；空卷根（无法归属卷）不提示。
    mutating func shouldPrompt(for volumeRoot: String) -> Bool {
        guard !volumeRoot.isEmpty else { return false }
        return shownVolumes.insert(volumeRoot).inserted
    }

    /// 只读查询：已提示过的卷（用于通知到达时先行去重，不消耗门）。
    func hasPrompted(for volumeRoot: String) -> Bool {
        !volumeRoot.isEmpty && shownVolumes.contains(volumeRoot)
    }
}

final class SessionTagOverlay {
    private let lock = NSLock()
    private var tagsByPath: [String: [Tag]] = [:]
    private var failedVolumes: Set<String> = []

    static func volumeRoot(for path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.volumeURLKey]),
           let volume = values.volume {
            return volume.path
        }
        return (path as NSString).deletingLastPathComponent
    }

    /// 返回本次写入归属的卷根：调用方用它发「仅本会话」提示，避免二次卷查询。
    @discardableResult
    func set(_ tags: [Tag], for path: String, reason: TagSessionReason) -> String {
        // volumeRoot 要走 URL resourceValues（阻塞文件系统查询），必须在锁外算，
        // 否则 cachedTags/tags 每次读取都会排在卷查询后面。
        let root = Self.volumeRoot(for: path)
        lock.lock(); defer { lock.unlock() }
        tagsByPath[path] = NativeTagIO.dedupe(tags)
        failedVolumes.insert(root)
        return root
    }

    /// 移除某路径的会话覆盖层（原生写入成功后调用，避免旧会话值继续优先返回）。
    func remove(path: String) {
        lock.lock(); defer { lock.unlock() }
        tagsByPath.removeValue(forKey: path)
    }

    func tags(for path: String) -> [Tag]? {
        lock.lock(); defer { lock.unlock() }
        return tagsByPath[path]
    }

    var volumeRoots: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return failedVolumes
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        tagsByPath.removeAll()
        failedVolumes.removeAll()
    }
}

enum TagWriteOutcome: Equatable {
    case native
    case session(reason: TagSessionReason)
    case failed
}

/// 文件标签门面：原生 xattr 单源 + 缓存 + 会话覆盖层 + 旧数据迁移。
final class TagService {
    private let locks = (0..<64).map { _ in NSRecursiveLock() }
    private func lockFor(_ path: String) -> NSRecursiveLock {
        locks[Int(path.hashValue.magnitude % UInt(locks.count))]
    }

    /// 可靠读取当前标签后再做增量变更；读失败或损坏时返回 `.failed`，绝不写回空集合。
    func mutate(_ path: String, transform: ([Tag]) -> [Tag]?) -> TagWriteOutcome? {
        let lock = lockFor(path)
        lock.lock(); defer { lock.unlock() }
        do {
            let original: [Tag]
            if let current = overlay.tags(for: path) {
                original = current
            } else {
                let native = try io.read(path: path)
                let legacy = try io.legacyTags(path: path) ?? []
                original = NativeTagIO.dedupe(native + legacy)
            }
            guard let next = transform(original) else { return nil }
            return setTags(next, for: path)
        } catch {
            return .failed
        }
    }

    static let shared = TagService()
    private let io: TagIO
    private let overlay: SessionTagOverlay
    private let cache = NSCache<NSString, NSArray>()
    /// 最近一次读/写观察到的规范化标签名（按路径）。外部改名检测用它对比
    /// FSEvents 之后的当前值；NSCache 线程安全，随浏览规模自然有界。
    private let observedTags = NSCache<NSString, NSArray>()
    /// 批量写入通知合并：规则一次运行会逐文件写 xattr，不能每文件广播一次。
    private let batchLock = NSLock()
    private var batchDepth = 0
    private var batchDidChange = false
    /// FSEvents 同步专用串行队列：不与其他后台任务抢全局线程池，
    /// 大目录同步时也不会与规则/计数互相排队。
    private let syncQueue = DispatchQueue(label: "com.flowfinder.tagsync", qos: .utility)
    /// 标签库当前名称（规范化前）；测试注入固定集合，生产读 TagLibraryStore。
    private let libraryNames: () -> Set<String>
    /// 某标签名在索引里的全部持有路径；提示前用它确认旧名没有残留在别的文件上。
    /// 测试注入固定集合，生产读 TagIndexStore（主线程调用）。
    private let holderPaths: (String) -> Set<String>

    init(io: TagIO = NativeTagIO(),
         overlay: SessionTagOverlay = SessionTagOverlay(),
         libraryNames: @escaping () -> Set<String> = {
             Set(TagLibraryStore.shared.entries.map(\.name))
         },
         holderPaths: @escaping (String) -> Set<String> = {
             TagIndexStore.shared.paths(forTagNamed: $0)
         }) {
        self.io = io
        self.overlay = overlay
        self.libraryNames = libraryNames
        self.holderPaths = holderPaths
        cache.countLimit = 5000
        observedTags.countLimit = 5000
    }

    func tags(for path: String) -> [Tag] {
        let tags = loadTags(for: path)
        noteObservedTags(path: path, tags: tags)
        return tags
    }

    private func loadTags(for path: String) -> [Tag] {
        let lock = lockFor(path)
        lock.lock(); defer { lock.unlock() }
        if let session = overlay.tags(for: path) { return session }
        if let cached = cache.object(forKey: path as NSString) as? [Tag] { return cached }

        let native: [Tag]
        do {
            native = try io.read(path: path)
        } catch {
            // 原生读失败（ENOATTR 之外的错误 / 损坏内容）时无法确认原生标签，
            // 只读回退到旧自有 xattr：不写原生、不删旧 xattr、不写缓存，
            // 避免把旧数据覆盖到未知的原生内容上。
            guard let legacy = try? io.legacyTags(path: path), !legacy.isEmpty else { return [] }
            return NativeTagIO.dedupe(legacy)
        }
        // 旧自有 xattr 只在读取时迁移；迁移是 best-effort，失败不影响返回。
        if let legacy = try? io.legacyTags(path: path), !legacy.isEmpty {
            let nativeNames = Set(native.map { TagIndexStore.normalize($0.name) })
            let extra = legacy.filter { !nativeNames.contains(TagIndexStore.normalize($0.name)) }
            let merged = NativeTagIO.dedupe(native + extra)
            // 只有原生写入成功才删除旧 xattr；只读/不支持卷保留唯一存量。
            if (try? io.write(merged, path: path)) != nil {
                io.removeLegacy(path: path)
            }
            cache.setObject(merged as NSArray, forKey: path as NSString)
            return merged
        }

        let merged = NativeTagIO.dedupe(native)
        cache.setObject(merged as NSArray, forKey: path as NSString)
        return merged
    }

    func cachedTags(for path: String) -> [Tag] {
        if let session = overlay.tags(for: path) { return session }
        return cache.object(forKey: path as NSString) as? [Tag] ?? []
    }

    /// 后台预热；不触发主线程 IO。完成后在主线程回调（保留旧 TagBridge 语义：
    /// 广播必须晚于缓存填充，否则 UI 会在预热前刷新一次空标签）。
    func warm(paths: [String], completion: (() -> Void)? = nil) {
        guard !paths.isEmpty else {
            DispatchQueue.main.async { completion?() }
            return
        }
        DispatchQueue.global(qos: .utility).async {
            for path in paths { _ = self.tags(for: path) }
            DispatchQueue.main.async { completion?() }
        }
    }

    /// `.fileTagsDidChange` 统一回主线程广播：已在主线程则同步发出，
    /// 后台调用者改投 `DispatchQueue.main.async`，UI 观察者不会被动跨线程。
    /// 批量期间只记脏，批次结束时合并成一次广播（I2：规则运行不逐文件刷 UI）。
    private func postTagsDidChange(path: String, tags: [Tag]) {
        batchLock.lock()
        if batchDepth > 0 {
            batchDidChange = true
            batchLock.unlock()
            return
        }
        batchLock.unlock()
        Self.postTagsDidChangeNotification(path: path, tags: tags)
    }

    /// 开始一次批量写入：期间所有 `.fileTagsDidChange` 合并为批次结束时的一次。
    func beginChangeBatch() {
        batchLock.lock()
        batchDepth += 1
        batchLock.unlock()
    }

    /// 结束批量写入；最外层结束时若有变化则只广播一次。
    func endChangeBatch() {
        batchLock.lock()
        if batchDepth > 0 { batchDepth -= 1 }
        let shouldPost = batchDepth == 0 && batchDidChange
        if shouldPost { batchDidChange = false }
        batchLock.unlock()
        if shouldPost { Self.postTagsDidChangeNotification(path: "", tags: []) }
    }

    private static func postTagsDidChangeNotification(path: String, tags: [Tag]) {
        let userInfo: [AnyHashable: Any]? = path.isEmpty ? nil : ["path": path, "tags": tags]
        let post = {
            ffNotify(name: .fileTagsDidChange, object: nil,
                                            userInfo: userInfo)
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }

    @discardableResult
    func setTags(_ tags: [Tag], for path: String) -> TagWriteOutcome {
        let lock = lockFor(path)
        lock.lock(); defer { lock.unlock() }
        let normalized = NativeTagIO.dedupe(tags)
        do {
            try io.write(normalized, path: path)
            io.removeLegacy(path: path)
            // 原生已是最新真值：清掉同路径的历史会话覆盖层，否则降级期间写入的
            // 旧标签会继续优先返回。
            overlay.remove(path: path)
            cache.setObject(normalized as NSArray, forKey: path as NSString)
            noteObservedTags(path: path, tags: normalized)
            TagIndexStore.shared.record(tags: normalized, path: path)
            postTagsDidChange(path: path, tags: normalized)
            return .native
        } catch {
            // 旧缓存与旧会话值都可能已过期，先清掉再按错误类型决定是否重建会话。
            cache.removeObject(forKey: path as NSString)
            overlay.remove(path: path)
            let reason: TagSessionReason?
            switch error as? TagIOError {
            case .unsupported: reason = .unsupported
            case .readOnly: reason = .readOnly
            case .failed, .malformed, nil: reason = nil
            }
            guard let reason else { return .failed }
            let volumeRoot = overlay.set(normalized, for: path, reason: reason)
            noteObservedTags(path: path, tags: normalized)
            postTagsDidChange(path: path, tags: normalized)
            // 会话覆盖层只在内存：通知窗口层按卷提示「仅本会话可见」。
            Self.postSessionOnlyDetected(path: path, volumeRoot: volumeRoot, reason: reason)
            return .session(reason: reason)
        }
    }

    // MARK: - 外部同步（FSEvents）

    /// 记录某路径最近一次被观察到的规范化标签名。
    /// 浏览、预热、写入都会经过这里，因此 Finder 外部改名时能拿到改名前的名字。
    private func noteObservedTags(path: String, tags: [Tag]) {
        let names = Set(tags.map { TagIndexStore.normalize($0.name) }.filter { !$0.isEmpty })
        observedTags.setObject(Array(names) as NSArray, forKey: path as NSString)
    }

    private func observedNames(for path: String) -> Set<String>? {
        guard let names = observedTags.object(forKey: path as NSString) as? [String] else { return nil }
        return Set(names)
    }

    /// FSEvents 批次的标签同步：失效缓存 → 读取当前值 → 与上次观察值对比。
    ///
    /// `previous` 必须在调用线程同步抓取（调用方在主线程、任何刷新之前调用），
    /// 否则同一批次的目录刷新会先把观察值更新成「当前」，改名检测永远为空。
    /// 只有曾经观察过的路径参与对比：新路径没有基线，不能推断「消失」，只静默建基线。
    ///
    /// 检测按路径配对：同一路径必须恰好少一个库标签、多一个库外新名才算候选。
    /// 批次内 A 删标签 + B 加新名的组合不是改名（旧实现按批次并集会误报）。
    func syncExternalChanges(paths: [String], folder: String) {
        let uniquePaths = Array(Set(paths)).filter { !$0.isEmpty }
        guard !uniquePaths.isEmpty, !folder.isEmpty else { return }

        var previousByPath: [String: Set<String>] = [:]
        for path in uniquePaths {
            if let names = observedNames(for: path) { previousByPath[path] = names }
        }
        // 标签库也在调用线程（生产为主线程）同步取快照：
        // 后台只读 xattr，不跨线程访问 TagLibraryStore.entries（无锁数组）。
        let library = Set(libraryNames().map(TagIndexStore.normalize))

        syncQueue.async { [weak self] in
            guard let self else { return }
            var candidates: [(path: String, candidate: TagRenameCandidate)] = []
            for path in uniquePaths.sorted() {
                // 失效只在这里做一次（读取之前）；刷新批次不再重复失效，
                // 否则 sync 刚重读的缓存又会被清空，行渲染读到旧值/空值。
                self.invalidate(path: path)
                var names = Set<String>()
                // 展示名（保留用户输入大小写）：detector 只比较规范化名，提示里要还原。
                var displayNames: [String: String] = [:]
                for tag in self.tags(for: path) {
                    let key = TagIndexStore.normalize(tag.name)
                    guard !key.isEmpty else { continue }
                    names.insert(key)
                    if displayNames[key] == nil { displayNames[key] = tag.name }
                }
                guard let before = previousByPath[path],
                      var candidate = TagSyncDetector.detectRename(previous: before,
                                                                   current: names,
                                                                   library: library) else { continue }
                if let display = displayNames[candidate.newName] {
                    candidate = TagRenameCandidate(oldName: candidate.oldName, newName: display)
                }
                candidates.append((path, candidate))
            }

            DispatchQueue.main.async {
                // I1：同一批次里 N 个文件一起改名时，候选按 (oldName, newName) 去重，
                // 只弹一次；旧名是否仍在别处持有按批次整体判断——把整个批次路径
                // 从持有者集合里减掉，而不是只减当前候选路径，否则多文件改名
                // 永远会被「别的文件还带旧名」误挡。
                let batchPaths = Set(uniquePaths)
                var seenKeys = Set<String>()
                var uniqueCandidates: [TagRenameCandidate] = []
                for entry in candidates {
                    let key = TagIndexStore.normalize(entry.candidate.oldName)
                        + "\u{0}" + TagIndexStore.normalize(entry.candidate.newName)
                    guard seenKeys.insert(key).inserted else { continue }
                    uniqueCandidates.append(entry.candidate)
                }
                for candidate in uniqueCandidates {
                    let remaining = self.holderPaths(candidate.oldName)
                        .subtracting(batchPaths)
                    guard remaining.isEmpty else { continue }
                    ffNotify(name: .tagRenameCandidateDetected, object: nil,
                                                    userInfo: ["candidate": candidate,
                                                               "folder": folder])
                }
                // sync 重读了标签：用既有刷新通道让文件视图重绘标签点，
                // 避免本批次 flush 的刷新早于 sync 读取而显示旧值/空值。
                ffNotify(name: .refreshFileTags, object: nil)
            }
        }
    }

    /// `.tagSessionOnlyDetected` 与标签变更广播一致：非主线程调用改投主线程。
    private static func postSessionOnlyDetected(path: String, volumeRoot: String,
                                                reason: TagSessionReason) {
        let post = {
            ffNotify(name: .tagSessionOnlyDetected, object: nil,
                                            userInfo: ["path": path,
                                                       "volume": volumeRoot,
                                                       "reason": reason.rawValue])
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }

    @discardableResult
    func addTag(_ tag: Tag, for path: String) -> TagWriteOutcome {
        mutate(path) { existing in
            guard !existing.contains(where: { TagIndexStore.normalize($0.name) == TagIndexStore.normalize(tag.name) }) else { return nil }
            return existing + [tag]
        } ?? .native
    }

    @discardableResult
    func removeTag(named name: String, for path: String) -> TagWriteOutcome {
        mutate(path) { existing in
            let next = existing.filter { TagIndexStore.normalize($0.name) != TagIndexStore.normalize(name) }
            return next.count == existing.count ? nil : next
        } ?? .native
    }

    func invalidate(path: String) { cache.removeObject(forKey: path as NSString) }
    func invalidateAll() { cache.removeAllObjects() }
    func isSessionOnly(path: String) -> Bool { overlay.tags(for: path) != nil }
    func sessionVolumeRoot(for path: String) -> String? {
        let root = SessionTagOverlay.volumeRoot(for: path)
        return overlay.volumeRoots.contains(root) ? root : nil
    }
    func clearSessionOverlay() { overlay.clear() }
}

// MARK: - 外部改名检测（纯函数）

/// 一次外部标签改名的候选：监听集里恰好一个库标签消失、同时出现一个库外新名。
struct TagRenameCandidate: Equatable {
    let oldName: String
    let newName: String
}

enum TagSyncDetector {
    /// `previous` / `current` / `library` 都按 `TagIndexStore.normalize` 归一后比较；
    /// 返回值也是规范化名称（窗口层负责还原展示名）。
    ///
    /// 为什么要求「恰好 1 个消失 + 恰好 1 个出现」：批量外部编辑可能同时移除
    /// 多个库标签并引入多个新名，自动认定其中任一为改名会写错文件；宁可不提示。
    static func detectRename(previous: Set<String>, current: Set<String>,
                             library: Set<String>) -> TagRenameCandidate? {
        let libraryKeys = Set(library.map(TagIndexStore.normalize))
        let previousKeys = Set(previous.map(TagIndexStore.normalize))
        let currentKeys = Set(current.map(TagIndexStore.normalize))
        let disappeared = previousKeys.intersection(libraryKeys).subtracting(currentKeys)
        let appeared = currentKeys.subtracting(previousKeys).subtracting(libraryKeys)
        guard disappeared.count == 1, appeared.count == 1,
              let old = disappeared.first, let new = appeared.first else { return nil }
        return TagRenameCandidate(oldName: old, newName: new)
    }
}

/// 改名提示的文案（NSAlert 与测试共用，避免两处口径漂移）。
enum TagSyncPromptText {
    static let mergeTitle = "合并到…"
    static let ignoreTitle = "忽略"

    static func renameTitle(_ candidate: TagRenameCandidate) -> String {
        "改名为「\(candidate.newName)」"
    }

    static func informativeText(_ candidate: TagRenameCandidate) -> String {
        "检测到标签「\(candidate.oldName)」已被外部改名为「\(candidate.newName)」。"
            + "要同步这次改名吗？选择「忽略」会把新名加入标签库，旧标签保留为 0 个文件。"
    }
}

/// 改名提示按钮语义：只有用户明确点了「忽略」才把新名入库；
/// Esc / 取消 / 关闭窗口（`.abort`、`.cancel` 等）一律 no-op。
enum TagSyncPromptAction: Equatable {
    case rename
    case merge
    case ignore
    case cancel
}

extension TagSyncPromptText {
    static func action(for response: NSApplication.ModalResponse,
                       hasMergeTargets: Bool) -> TagSyncPromptAction {
        if response == .alertFirstButtonReturn { return .rename }
        if hasMergeTargets {
            switch response {
            case .alertSecondButtonReturn: return .merge
            case .alertThirdButtonReturn: return .ignore
            default: return .cancel
            }
        }
        return response == .alertSecondButtonReturn ? .ignore : .cancel
    }
}
