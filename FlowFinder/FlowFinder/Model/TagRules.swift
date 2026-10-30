import Foundation

// MARK: - 规则模型

/// 规则对命中文件执行的动作。
enum TagRuleAction: String, Codable, Equatable {
    case add
    case remove
}

/// 规则的命中条件。所有非 nil 条件取「与」，nil 表示不限制。
struct TagRuleConditions: Codable, Equatable {
    /// 扩展名白名单（大小写不敏感，不含点）
    var extensions: [String]? = nil
    /// 文件名包含（本地化大小写不敏感）
    var nameContains: String? = nil
    var minSize: UInt64? = nil
    var maxSize: UInt64? = nil
    var modifiedAfter: Date? = nil
    var modifiedBefore: Date? = nil
    /// 完整路径包含
    var pathContains: String? = nil
    /// 必须已带该标签（规范化名称比较）
    var hasTag: String? = nil
    /// 必须不带该标签（规范化名称比较）
    var missingTag: String? = nil

    var isEmpty: Bool {
        extensions == nil && nameContains == nil && minSize == nil && maxSize == nil
            && modifiedAfter == nil && modifiedBefore == nil && pathContains == nil
            && hasTag == nil && missingTag == nil
    }
}

/// 一条标签规则。`order` 决定求值顺序：后面的规则覆盖前面的规则。
struct TagRule: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var isEnabled: Bool
    var tagName: String
    var action: TagRuleAction
    /// 目标文件夹前缀；空数组表示所有文件夹
    var targetFolders: [String]
    var conditions: TagRuleConditions
    var order: Int
}

/// 求值输入：一个文件及其当前标签。
struct TagRuleInput {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let modified: Date
    let tags: Set<String>
}

/// 一条「某文件的某标签 before→after」变更记录，可落盘、可撤销。
struct TagRuleChange: Codable, Equatable {
    let path: String
    let tag: String
    let before: Bool
    let after: Bool
    let ruleID: UUID?
}

// MARK: - 求值

enum TagRuleEngine {
    /// 目标范围按「路径前缀」匹配；空目标表示全部文件夹。
    /// 前缀比较前统一补尾 `/`，避免 `/tmp` 命中 `/tmpfoo`。
    static func targets(_ rule: TagRule, folder: String) -> Bool {
        guard !rule.targetFolders.isEmpty else { return true }
        let normalizedFolder = folder.hasSuffix("/") ? folder : folder + "/"
        return rule.targetFolders.contains { target in
            let normalized = target.hasSuffix("/") ? target : target + "/"
            return normalizedFolder.hasPrefix(normalized)
        }
    }

    /// 单条规则对当前标签集是否命中。条件之间取「与」。
    static func matches(_ rule: TagRule, input: TagRuleInput, tags: Set<String>) -> Bool {
        let conditions = rule.conditions
        if let extensions = conditions.extensions {
            let ext = (input.name as NSString).pathExtension.lowercased()
            guard extensions.map({ $0.lowercased() }).contains(ext) else { return false }
        }
        if let text = conditions.nameContains, !text.isEmpty {
            guard input.name.localizedCaseInsensitiveContains(text) else { return false }
        }
        if let min = conditions.minSize, input.size < min { return false }
        if let max = conditions.maxSize, input.size > max { return false }
        if let after = conditions.modifiedAfter, input.modified < after { return false }
        if let before = conditions.modifiedBefore, input.modified > before { return false }
        if let text = conditions.pathContains, !text.isEmpty {
            guard input.path.localizedCaseInsensitiveContains(text) else { return false }
        }
        if let tag = conditions.hasTag,
           !tags.contains(where: { TagIndexStore.normalize($0) == TagIndexStore.normalize(tag) }) {
            return false
        }
        if let tag = conditions.missingTag,
           tags.contains(where: { TagIndexStore.normalize($0) == TagIndexStore.normalize(tag) }) {
            return false
        }
        return true
    }

    /// 按 `order` 顺序逐条递推，最后把每个「被规则改动过」的标签折叠成
    /// 一条最终态 before→after（同一标签的多条规则只产生一条变更）。
    ///
    /// 判别性场景：add 后 remove 同一标签 → 1 条 `before=false, after=false`
    /// 的变更，`ruleID` 为最后一次真正改动它的规则。
    static func evaluate(input: TagRuleInput, rules: [TagRule]) -> [TagRuleChange] {
        let folder = (input.path as NSString).deletingLastPathComponent
        let active = rules.enumerated()
            .filter { $0.element.isEnabled && targets($0.element, folder: folder) }
            .sorted { lhs, rhs in
                lhs.element.order == rhs.element.order
                    ? lhs.offset < rhs.offset
                    : lhs.element.order < rhs.element.order
            }
            .map(\.element)
        guard !active.isEmpty else { return [] }

        // key = 规范化标签名；present 递推当前存在性，display 保留展示名。
        var present: [String: Bool] = [:]
        var display: [String: String] = [:]
        for tag in input.tags {
            let key = TagIndexStore.normalize(tag)
            guard !key.isEmpty else { continue }
            present[key] = true
            display[key] = tag
        }
        let initial = present

        var touched: [String] = []
        var lastRule: [String: UUID] = [:]

        for rule in active {
            let key = TagIndexStore.normalize(rule.tagName)
            guard !key.isEmpty else { continue }
            let currentTags = Set(present.filter { $0.value }.keys.compactMap { display[$0] })
            guard matches(rule, input: input, tags: currentTags) else { continue }

            let existed = present[key] ?? false
            switch rule.action {
            case .add:
                present[key] = true
                if display[key] == nil { display[key] = rule.tagName }
            case .remove:
                present[key] = false
                if display[key] == nil { display[key] = rule.tagName }
            }

            // 只有真正改变过存在性的标签才记录：规则全部为 no-op 时不产生变更，
            // 避免每次运行都重写 xattr 并产生无意义的运行日志。
            guard existed != (present[key] ?? false) else { continue }
            if !touched.contains(key) { touched.append(key) }
            lastRule[key] = rule.id
        }

        return touched
            .compactMap { key -> TagRuleChange? in
                guard let name = display[key] else { return nil }
                return TagRuleChange(path: input.path, tag: name,
                                     before: initial[key] ?? false,
                                     after: present[key] ?? false,
                                     ruleID: lastRule[key])
            }
            .sorted { $0.tag < $1.tag }
    }
}

// MARK: - 规则可用性（R8）

/// 规则可用性判定：`hasTag` / `missingTag` 引用了标签库中不存在的标签时，
/// 规则会静默变成「永不命中」或「命中全部」——两者都必须在执行与 UI 两侧停用，
/// 并明确告诉用户原因，不能留下死规则。
///
/// 纯函数、无状态：UI 与执行侧共用同一判定，避免两边口径漂移。
enum TagRuleAvailability {

    /// 规则引用但标签库中不存在的标签名（保持用户输入的大小写与顺序）。
    static func missingReferences(in rule: TagRule, available: Set<String>) -> [String] {
        let known = Set(available.map(TagIndexStore.normalize))
        var missing: [String] = []
        for reference in [rule.conditions.hasTag, rule.conditions.missingTag] {
            guard let reference else { continue }
            let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = TagIndexStore.normalize(trimmed)
            guard !key.isEmpty, !known.contains(key),
                  !missing.contains(where: { TagIndexStore.normalize($0) == key }) else { continue }
            missing.append(trimmed)
        }
        return missing
    }

    /// 规则不可用时的警告文案；可用返回 nil。
    static func warning(for rule: TagRule, available: Set<String>) -> String? {
        let missing = missingReferences(in: rule, available: available)
        guard !missing.isEmpty else { return nil }
        return "引用的标签「\(missing.joined(separator: "、"))」不存在，规则已停用"
    }

    /// 过滤出可执行规则（保留原顺序）。
    static func usable(_ rules: [TagRule], available: Set<String>) -> [TagRule] {
        rules.filter { warning(for: $0, available: available) == nil }
    }
}

/// 目录加载完成后的自动运行门控（纯函数，便于测试）：
/// 上限 5000 项、至少一条启用且标签可用的规则命中该目录。
enum TagRuleAutoRunPolicy {
    static func shouldRun(rules: [TagRule], availableTags: Set<String>,
                          folder: String, entryCount: Int) -> Bool {
        guard entryCount > 0, entryCount <= TagRuleService.maxEntriesPerRun else { return false }
        return TagRuleAvailability.usable(rules, available: availableTags)
            .contains { $0.isEnabled && TagRuleEngine.targets($0, folder: folder) }
    }
}

/// 撤销结果 → UI 动作（纯映射，便于测试与 toast/汇总页共用）。
enum TagRuleUndoPresentation {
    enum Action: Equatable {
        case dismiss
        case showConflicts([TagUndoSkip])
        case showError(String)
    }

    static func action(for result: TagUndoResult) -> Action {
        switch result {
        case .undone: return .dismiss
        case .partial(let skips): return .showConflicts(skips)
        case .failed(let message): return .showError(message)
        }
    }

    /// 冲突清单每行：路径 · 标签 · 原因。
    static func conflictLines(_ skips: [TagUndoSkip]) -> [String] {
        skips.map { "\($0.path) · \($0.tag) · \($0.reason)" }
    }
}

// MARK: - 规则存储

/// 规则列表的落盘真值，与 `TagLibrary.json` 同目录的 `rules.json`。
///
/// 线程约定：所有读写都在同一把 `NSLock` 内完成；`rules` 返回快照副本，
/// 调用方遍历时不会与并发的增删改互相踩踏（Task 8 自动运行 + UI 编辑）。
final class TagRuleStore {
    static let shared = TagRuleStore()

    private var storage: [TagRule] = []
    private let lock = NSLock()
    private let fileURL: URL

    init(fileURL: URL = TagRuleStore.defaultURL()) {
        self.fileURL = fileURL
        storage = Self.load(from: fileURL)
    }

    static func defaultURL() -> URL {
        TagLibraryStore.defaultURL().deletingLastPathComponent()
            .appendingPathComponent("rules.json")
    }

    /// 安全副本：拿到的是当前快照，后续写入不会影响它。
    var rules: [TagRule] { locked { storage } }

    func save() {
        locked { saveLocked() }
    }

    func add(_ rule: TagRule) {
        locked {
            storage.append(rule)
            normalizeLocked()
            saveLocked()
        }
    }

    func update(_ rule: TagRule) {
        locked {
            guard let index = storage.firstIndex(where: { $0.id == rule.id }) else { return }
            storage[index] = rule
            normalizeLocked()
            saveLocked()
        }
    }

    func remove(id: UUID) {
        locked {
            storage.removeAll { $0.id == id }
            normalizeLocked()
            saveLocked()
        }
    }

    /// 标签被删除时，连带删除引用它的规则。
    func removeRules(forTag name: String) {
        locked {
            storage.removeAll { TagIndexStore.normalize($0.tagName) == TagIndexStore.normalize(name) }
            normalizeLocked()
            saveLocked()
        }
    }

    /// 标签改名时，把规则里的目标标签一起改名（不新建规则）。
    func migrateRules(from: String, to: String) {
        locked {
            let key = TagIndexStore.normalize(from)
            for index in storage.indices where TagIndexStore.normalize(storage[index].tagName) == key {
                storage[index].tagName = to
            }
            normalizeLocked()
            saveLocked()
        }
    }

    /// 同标签 + 同动作 + 同条件 + 同范围视为重复规则。
    func duplicateExists(_ candidate: TagRule) -> Bool {
        locked {
            storage.contains {
                $0.id != candidate.id
                    && TagIndexStore.normalize($0.tagName) == TagIndexStore.normalize(candidate.tagName)
                    && $0.action == candidate.action
                    && $0.conditions == candidate.conditions
                    && $0.targetFolders == candidate.targetFolders
            }
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func normalizeLocked() {
        for index in storage.indices { storage[index].order = index }
    }

    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(storage) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [TagRule] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([TagRule].self, from: data) else { return [] }
        return decoded
    }
}

// MARK: - 运行记录

enum TagRunTrigger: String, Codable {
    case auto
    case manual
}

struct TagRunRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let startedAt: Date
    let folder: String
    let trigger: TagRunTrigger
    var changes: [TagRuleChange]
    var status: TagRunStatus
    var conflicts: Int

    enum TagRunStatus: String, Codable {
        case applied
        case partial
        case undone
    }
}

/// 撤销时被跳过的条目（值已被后续修改 / 写入失败）。
struct TagUndoSkip: Equatable {
    let path: String
    let tag: String
    let reason: String
}

enum TagUndoResult: Equatable {
    case undone
    case partial([TagUndoSkip])
    case failed(String)
}

/// 运行记录的落盘真值，只保留最近 20 次（新的在前），供「整批撤销」使用。
///
/// 线程约定：与 `TagRuleStore` 相同，所有读写都在同一把 `NSLock` 内完成，
/// `records` 返回快照副本。
final class TagRunLogStore {
    static let shared = TagRunLogStore()
    static let limit = 20

    private var storage: [TagRunRecord] = []
    private let lock = NSLock()
    private let fileURL: URL

    init(fileURL: URL = TagRunLogStore.defaultURL()) {
        self.fileURL = fileURL
        storage = Self.load(from: fileURL)
    }

    static func defaultURL() -> URL {
        TagLibraryStore.defaultURL().deletingLastPathComponent()
            .appendingPathComponent("runs.json")
    }

    /// 安全副本：撤销与 UI 读取到的是同一时刻的快照。
    var records: [TagRunRecord] { locked { storage } }

    func append(_ record: TagRunRecord) {
        locked {
            storage.insert(record, at: 0)
            if storage.count > Self.limit { storage.removeLast(storage.count - Self.limit) }
            saveLocked()
        }
    }

    func markUndone(id: UUID, conflicts: Int) {
        locked {
            var changed = false
            for index in storage.indices where storage[index].id == id {
                storage[index].status = conflicts > 0 ? .partial : .undone
                storage[index].conflicts = conflicts
                changed = true
            }
            if changed { saveLocked() }
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(storage) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [TagRunRecord] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([TagRunRecord].self, from: data) else { return [] }
        return Array(decoded.prefix(Self.limit))
    }
}

// MARK: - 规则执行

/// 规则的门面：预览 → 执行（写 xattr）→ 按运行记录整批撤销。
///
/// 读写闭包可注入，测试不触碰磁盘 xattr；默认实现走 `TagService` +
/// `TagLibraryStore`（标签颜色跟随标签库，库中没有的颜色为「无色」）。
///
/// 线程约定：`run` / `undo` 各自整段串行（预览、逐条写、落记录是一个原子操作），
/// 自动运行与 UI 撤销不会交错。`preview` 只读，不加锁。
/// 用递归锁而非 `NSLock`：默认写入走 `TagService`，在主线程会同步广播
/// `.fileTagsDidChange`，观察者若在同一线程回调 `run`/`undo` 不应自锁死。
final class TagRuleService {
    static let shared = TagRuleService()

    /// 单次运行的文件数上限，超出直接放弃（避免误扫大目录）。
    static let maxEntriesPerRun = 5000

    private let runLog: TagRunLogStore
    private let store: TagRuleStore
    private let availableTags: () -> Set<String>
    private let readTags: (String) -> Set<String>
    private let writeTags: ([String], String) -> TagWriteOutcome
    private let lock = NSRecursiveLock()
    private var observer: NSObjectProtocol?

    init(runLog: TagRunLogStore = .shared,
         store: TagRuleStore = .shared,
         availableTags: @escaping () -> Set<String> = {
             Set(TagLibraryStore.shared.tags.map(\.name))
         },
         readTags: @escaping (String) -> Set<String> = { path in
             Set(TagService.shared.tags(for: path).map(\.name))
         },
         writeTags: @escaping ([String], String) -> TagWriteOutcome = { names, path in
             TagService.shared.setTags(
                 names.map { name in
                     Tag(name: name,
                         colorIndex: TagColor.fromHex(TagLibraryStore.shared.tag(named: name)?.color))
                 },
                 for: path)
         }) {
        self.runLog = runLog
        self.store = store
        self.availableTags = availableTags
        self.readTags = readTags
        self.writeTags = writeTags
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var recentRuns: [TagRunRecord] { runLog.records }

    /// 订阅「目录加载完成」并自动运行规则。幂等：重复调用只保留一个观察者。
    ///
    /// 通知在主线程发出；这里只做轻量门控（规则快照 + 标签库快照），
    /// 真正的预览/写入派发到后台，避免 xattr I/O 阻塞目录渲染。
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .paneDidFinishLoading, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let path = note.userInfo?["path"] as? String,
                      let entries = note.userInfo?["entries"] as? [FileEntry],
                      TagRuleAutoRunPolicy.shouldRun(rules: self.store.rules,
                                                     availableTags: self.availableTags(),
                                                     folder: path,
                                                     entryCount: entries.count) else { return }
                DispatchQueue.global(qos: .utility).async {
                    _ = self.run(folder: path, entries: entries, trigger: .auto)
                }
            }
    }

    /// 只读预览：返回将会发生的变更，不写任何东西。
    ///
    /// 引用标签缺失的规则在这里统一停用（R8）：missingTag 引用不存在的标签
    /// 会命中全部文件，若照常执行会把标签从整目录删光。
    func preview(folder: String, entries: [FileEntry], rules: [TagRule]? = nil) -> [TagRuleChange] {
        let active = TagRuleAvailability.usable(rules ?? store.rules,
                                                available: availableTags())
        guard !active.isEmpty else { return [] }
        return entries.flatMap { entry in
            TagRuleEngine.evaluate(
                input: TagRuleInput(path: entry.path, name: entry.name,
                                    isDirectory: entry.isDirectory, size: entry.size,
                                    modified: entry.modificationDate,
                                    tags: readTags(entry.path)),
                rules: active)
        }
    }

    /// 执行规则并落一条运行记录；没有「真实写入」时返回 nil 且不落记录。
    ///
    /// 只为真正改了值的标签写 xattr：
    /// - `before == after`（add+remove 折叠出的净零变更）直接跳过；
    /// - 写前重读当前值，`currentlyHas == after` 说明预览之后已被改成目标值，跳过；
    /// - 记录里的 `before` 用写前重读到的 `currentlyHas`，撤销只回滚自己真正写下的值。
    @discardableResult
    func run(folder: String, entries: [FileEntry], trigger: TagRunTrigger,
             rules: [TagRule]? = nil) -> TagRunRecord? {
        lock.lock()
        defer { lock.unlock() }
        return performRun(folder: folder, entries: entries, trigger: trigger, rules: rules)
    }

    private func performRun(folder: String, entries: [FileEntry], trigger: TagRunTrigger,
                            rules: [TagRule]?) -> TagRunRecord? {
        guard entries.count <= Self.maxEntriesPerRun else { return nil }
        let changes = preview(folder: folder, entries: entries, rules: rules)
        guard !changes.isEmpty else { return nil }

        var recorded: [TagRuleChange] = []
        var failed = 0
        for change in changes {
            // 净零变更没有可写内容，也绝不能挤掉真实撤销历史。
            guard change.before != change.after else { continue }

            var names = Set(readTags(change.path))
            let key = TagIndexStore.normalize(change.tag)
            let currentlyHas = names.contains { TagIndexStore.normalize($0) == key }
            // 值已经是目标值：预览之后别人已经写过了，再写一遍只会误删/误报。
            guard currentlyHas != change.after else { continue }

            if change.after {
                names.insert(change.tag)
            } else {
                names = names.filter { TagIndexStore.normalize($0) != key }
            }
            switch writeTags(Array(names), change.path) {
            case .native, .session:
                recorded.append(TagRuleChange(path: change.path, tag: change.tag,
                                              before: currentlyHas, after: change.after,
                                              ruleID: change.ruleID))
            case .failed:
                failed += 1
            }
        }
        guard !recorded.isEmpty else { return nil }

        let record = TagRunRecord(id: UUID(), startedAt: Date(), folder: folder, trigger: trigger,
                                  changes: recorded,
                                  status: failed == 0 ? .applied : .partial,
                                  conflicts: failed)
        runLog.append(record)
        Self.postRulesDidApply(recordID: record.id, count: recorded.count, folder: folder)
        return record
    }

    /// 整批撤销。只回滚「当前值仍等于当时写入值」的条目；
    /// 已被后续修改的条目跳过并在结果里报告，绝不覆盖用户的新选择。
    func undo(runID: UUID) -> TagUndoResult {
        lock.lock()
        defer { lock.unlock() }
        return performUndo(runID: runID)
    }

    private func performUndo(runID: UUID) -> TagUndoResult {
        guard let run = runLog.records.first(where: { $0.id == runID }) else {
            return .failed("找不到该次运行")
        }
        guard run.status != .undone else { return .failed("该次运行已撤销") }

        var skipped: [TagUndoSkip] = []
        for change in run.changes {
            // 净零变更（add 后 remove）没有可回滚的内容。
            guard change.before != change.after else { continue }

            var names = Set(readTags(change.path))
            let key = TagIndexStore.normalize(change.tag)
            let currentlyHas = names.contains { TagIndexStore.normalize($0) == key }
            guard currentlyHas == change.after else {
                skipped.append(TagUndoSkip(path: change.path, tag: change.tag,
                                           reason: "值已被后续修改"))
                continue
            }
            if change.before {
                if !currentlyHas { names.insert(change.tag) }
            } else {
                names = names.filter { TagIndexStore.normalize($0) != key }
            }
            if case .failed = writeTags(Array(names), change.path) {
                skipped.append(TagUndoSkip(path: change.path, tag: change.tag,
                                           reason: "写入失败"))
            }
        }
        runLog.markUndone(id: runID, conflicts: skipped.count)
        return skipped.isEmpty ? .undone : .partial(skipped)
    }

    /// `.tagRulesDidApply` 与标签变更广播一致：非主线程调用改投主线程，
    /// UI 观察者不会被动跨线程刷新。
    ///
    /// `folder` 供各窗口判断 toast 是否与当前打开的目录相关（多窗口去噪）。
    private static func postRulesDidApply(recordID: UUID, count: Int, folder: String) {
        let post = {
            NotificationCenter.default.post(name: .tagRulesDidApply, object: nil,
                                            userInfo: ["runID": recordID, "count": count,
                                                       "folder": folder])
        }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

// MARK: - 通知

extension Notification.Name {
    /// 规则批量执行完成（userInfo: runID / count / folder），由规则 UI 与浏览器刷新消费。
    static let tagRulesDidApply = Notification.Name("TagRulesDidApply")
    /// 分栏一次目录加载结束（Task 8 自动运行规则的触发点）。
    static let paneDidFinishLoading = Notification.Name("PaneDidFinishLoading")
}
