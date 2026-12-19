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

/// 目录加载完成后的自动运行门控结果（纯函数，便于测试与提示）：
/// - `.run`：条目数在上限内，且有启用 + 标签可用的规则命中该目录；
/// - `.skipTooLarge`：条目数超上限，但确有规则会作用于该目录——
///   必须提示用户去「全部规则 → 立即运行」，不能静默跳过；
/// - `.skipNoRules`：空目录 / 无规则命中 / 规则停用 / 引用标签缺失（静默）。
enum TagRuleAutoRunDecision: Equatable {
    case run
    case skipTooLarge
    case skipNoRules
}

enum TagRuleAutoRunPolicy {
    /// 一次运行或撤销之后，同一目录在该窗口内不再自动运行
    /// （避免用户刚撤销，目录重载又立刻把规则贴回去）。
    static let suppressionWindow: TimeInterval = 5

    static func decision(rules: [TagRule], availableTags: Set<String>,
                         folder: String, entryCount: Int) -> TagRuleAutoRunDecision {
        let targeted = TagRuleAvailability.usable(rules, available: availableTags)
            .contains { $0.isEnabled && TagRuleEngine.targets($0, folder: folder) }
        guard targeted, entryCount > 0 else { return .skipNoRules }
        return entryCount <= TagRuleService.maxEntriesPerRun ? .run : .skipTooLarge
    }

    static func shouldRun(rules: [TagRule], availableTags: Set<String>,
                          folder: String, entryCount: Int) -> Bool {
        decision(rules: rules, availableTags: availableTags,
                 folder: folder, entryCount: entryCount) == .run
    }

    /// 目录在 `lastActivity` 之后 `window` 秒内发生过运行/撤销 → 抑制自动运行。
    static func isSuppressed(lastActivity: Date?, now: Date,
                             window: TimeInterval = suppressionWindow) -> Bool {
        guard let lastActivity else { return false }
        return now.timeIntervalSince(lastActivity) < window
    }
}

/// 「目录加载完成」自动运行的合并状态机（纯函数，便于测试）：
/// 同目录运行中再来事件不并发跑，只记一次 trailing；结束后补跑一次。
struct TagRuleAutoRunCoalescer {
    enum Begin: Equatable {
        case start
        /// 已有在途运行：记 trailing，结束补跑。
        case queued
    }

    private(set) var inFlight: Set<String> = []
    private(set) var trailing: Set<String> = []

    mutating func begin(folder: String) -> Begin {
        if inFlight.contains(folder) {
            trailing.insert(folder)
            return .queued
        }
        inFlight.insert(folder)
        return .start
    }

    /// 结束后返回 true 表示需要立即补跑一次 trailing。
    mutating func finish(folder: String) -> Bool {
        inFlight.remove(folder)
        return trailing.remove(folder) != nil
    }
}

/// 超限提示文案（自动运行 toast 与编辑 sheet 预览拒绝共用，避免两处口径漂移）。
enum TagRuleAutoRunText {
    /// 「目录过大（N 项）」
    static func tooLarge(_ count: Int) -> String { "目录过大（\(count) 项）" }

    /// 非撤销 toast：「目录过大（N 项），已跳过自动规则」
    static func skipNotice(_ count: Int) -> String { "\(tooLarge(count))，已跳过自动规则" }
}

/// 超限提示与「已按规则更新 N 项 · 撤销」toast 共用一个位置：
/// 可撤销 toast 正在显示时，超限提示必须排队等它消失，绝不能顶掉撤销入口。
struct TagRuleSkipNoticeGate {
    private(set) var pendingCount: Int?

    /// 返回 true 表示可立即显示；false 表示已排队（连续事件只保留最新一条）。
    mutating func receive(count: Int, applyToastVisible: Bool) -> Bool {
        guard applyToastVisible else { return true }
        pendingCount = count
        return false
    }

    /// 取出并清空排队中的超限提示。
    mutating func takePending() -> Int? {
        defer { pendingCount = nil }
        return pendingCount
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

    /// 落盘信封版本；旧版裸数组仍可读（见 load）。
    private static let schemaVersion = 1

    private struct Envelope: Codable {
        var version: Int
        var rules: [TagRule]
    }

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
        let data: Data
        do {
            data = try JSONEncoder().encode(Envelope(version: Self.schemaVersion, rules: storage))
        } catch {
            // N01：编码失败说明内存结构不可序列化，属真异常，不能静默丢盘。
            FFLog.error("TagRuleStore 编码失败: \(error)", log: FFLog.bridge)
            return
        }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            FFLog.error("TagRuleStore 写盘失败 \(fileURL.path): \(error)", log: FFLog.bridge)
        }
    }

    private static func load(from url: URL) -> [TagRule] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            return envelope.rules
        }
        if let legacy = try? decoder.decode([TagRule].self, from: data) {
            return legacy
        }
        // 损坏（截断/半截 JSON）：先隔离备份，绝不在下次保存时覆盖原文件。
        _ = TagStoreFile.quarantineCorruptStore(at: url)
        return []
    }
}

// MARK: - 运行记录

enum TagRunTrigger: String, Codable {
    case auto
    case manual
}

/// 「全部规则 → 立即运行」的上下文快照：当前栏路径 + 未过滤文件。
/// 由 MainWindowController 组装并注入工具页，规则视图不自行反查窗口。
struct TagRulesRunContext {
    let folder: String
    let entries: [FileEntry]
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

    /// 落盘信封版本；旧版裸数组仍可读（见 load）。
    private static let schemaVersion = 1

    private struct Envelope: Codable {
        var version: Int
        var runs: [TagRunRecord]
    }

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
                storage[index].status = .undone
                storage[index].conflicts = conflicts
                changed = true
            }
            if changed { saveLocked() }
        }
    }

    /// I7：撤销时「所有条目都冲突、一个也没回滚」不得标成已撤销——
    /// 保持 `.partial` 并记录冲突数，让用户修正后还能重试这次撤销。
    func markPartial(id: UUID, conflicts: Int) {
        locked {
            var changed = false
            for index in storage.indices where storage[index].id == id {
                storage[index].status = .partial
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
        let data: Data
        do {
            data = try JSONEncoder().encode(Envelope(version: Self.schemaVersion, runs: storage))
        } catch {
            FFLog.error("TagRuleRunStore 编码失败: \(error)", log: FFLog.bridge)
            return
        }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            FFLog.error("TagRuleRunStore 写盘失败 \(fileURL.path): \(error)", log: FFLog.bridge)
        }
    }

    private static func load(from url: URL) -> [TagRunRecord] {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            return Array(envelope.runs.prefix(Self.limit))
        }
        if let legacy = try? decoder.decode([TagRunRecord].self, from: data) {
            return Array(legacy.prefix(Self.limit))
        }
        _ = TagStoreFile.quarantineCorruptStore(at: url)
        return []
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

    /// 单次「自动」运行的文件数上限，超出放弃并提示用户手动运行。
    /// 手动运行不受此限（C2 的「立即运行」是 C1 超限跳过的逃生口）。
    static let maxEntriesPerRun = 5000

    private let runLog: TagRunLogStore
    private let store: TagRuleStore
    private let availableTags: () -> Set<String>
    private let readTags: (String) -> Set<String>
    private let writeTags: ([String], String) -> TagWriteOutcome
    /// 时间源与抑制窗口可注入：测试不等待真实 5s/10s。
    private let clock: () -> Date
    private let suppressionWindow: TimeInterval
    private let skipNoticeInterval: TimeInterval
    /// 自动运行观察者的 trailing 防抖（默认 1s；测试可调小/置 0）。
    private let autoRunDebounce: TimeInterval
    /// 规则批量写入的通知合并钩子（默认包住 `TagService` 的批量广播）。
    private let beginWriteBatch: () -> Void
    private let endWriteBatch: () -> Void
    /// 超限跳过提示的出口（默认发 `.tagRulesDidSkip`，测试注入记录器）。
    private let didSkip: (String, Int) -> Void
    private let lock = NSRecursiveLock()
    private let stateLock = NSLock()
    /// 目录最近一次运行/撤销时间（自动运行抑制）。
    private var lastActivity: [String: Date] = [:]
    /// 目录最近一次超限提示时间（约 10s 内同目录只提示一次）。
    private var lastSkipNotice: [String: Date] = [:]
    /// 防抖 + 在途合并（只由 `scheduleAutoRun` / `beginAutoRun` 在锁内读写）。
    private let autoRunLock = NSLock()
    // 每次重新启用都换一代，关掉再打开也不能让旧的规则快照继续写入。
    private var automationID: UUID? = UUID()
    private let autoRunScheduler = DispatchQueue(label: "com.flowfinder.tagrules.debounce")
    private var pendingAutoRuns: [String: DispatchWorkItem] = [:]
    private var coalescer = TagRuleAutoRunCoalescer()
    private var trailingAutoRuns: [String: (id: UUID, entries: [FileEntry], rules: [TagRule],
                                           availableTags: Set<String>)] = [:]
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
         },
         clock: @escaping () -> Date = Date.init,
         suppressionWindow: TimeInterval = TagRuleAutoRunPolicy.suppressionWindow,
         skipNoticeInterval: TimeInterval = 10,
         autoRunDebounce: TimeInterval = 1,
         beginWriteBatch: @escaping () -> Void = { TagService.shared.beginChangeBatch() },
         endWriteBatch: @escaping () -> Void = { TagService.shared.endChangeBatch() },
         didSkip: @escaping (String, Int) -> Void = { folder, count in
             TagRuleService.postRulesDidSkip(folder: folder, count: count)
         }) {
        self.runLog = runLog
        self.store = store
        self.availableTags = availableTags
        self.readTags = readTags
        self.writeTags = writeTags
        self.clock = clock
        self.suppressionWindow = suppressionWindow
        self.skipNoticeInterval = skipNoticeInterval
        self.autoRunDebounce = autoRunDebounce
        self.beginWriteBatch = beginWriteBatch
        self.endWriteBatch = endWriteBatch
        self.didSkip = didSkip
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var recentRuns: [TagRunRecord] { runLog.records }

    func setAutomationEnabled(_ enabled: Bool) {
        autoRunLock.withLock {
            guard enabled != (automationID != nil) else { return }
            automationID = enabled ? UUID() : nil
            pendingAutoRuns.values.forEach { $0.cancel() }
            pendingAutoRuns.removeAll()
            trailingAutoRuns.removeAll()
        }
    }

    private var activeAutomationID: UUID? { autoRunLock.withLock { automationID } }
    var isAutomationEnabled: Bool { activeAutomationID != nil }

    /// 订阅「目录加载完成」并自动运行规则。幂等：重复调用只保留一个观察者。
    ///
    /// 通知在主线程发出：规则/标签库快照仍在主线程读取（与 UI 写入同线程），
    /// 之后按目录做 trailing 防抖（默认 1s）再切后台，FSEvents 刷新不会
    /// 每 0.3s 重跑一次完整预览；后台只使用快照，永远不再碰标签库存储。
    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .paneDidFinishLoading, object: nil, queue: .main) { [weak self] note in
                guard let self,
                      Self.shouldScheduleAutoRun(userInfo: note.userInfo),
                      let path = note.userInfo?["path"] as? String,
                      let entries = note.userInfo?["entries"] as? [FileEntry] else { return }
                self.scheduleAutoRun(path: path, entries: entries)
            }
    }

    /// 是否应针对这次「加载完成」自动运行规则。
    ///
    /// 智能文件夹结果来自 Spotlight 虚拟源，不是真实目录；把虚拟路径当成目录跑规则
    /// 既没有意义（会尝试给真实文件打标签但目录上下文是 `.savedSearch`），
    /// 也会在实时更新时反复触发。PaneState 会在 userInfo 里带 `isSmartFolder: true`。
    static func shouldScheduleAutoRun(userInfo: [AnyHashable: Any]?) -> Bool {
        guard let userInfo,
              userInfo["path"] is String,
              userInfo["entries"] is [FileEntry] else { return false }
        return (userInfo["isSmartFolder"] as? Bool) != true
    }

    /// 观察者入口（主线程）：抓取规则 + 标签库快照，按目录 trailing 防抖。
    /// 快照必须在调用线程完成，后台运行不得读取 `TagLibraryStore`。
    func scheduleAutoRun(path: String, entries: [FileEntry],
                         rules: [TagRule]? = nil,
                         availableTags: Set<String>? = nil) {
        guard !path.isEmpty, let id = activeAutomationID else { return }
        let snapshotRules = rules ?? store.rules
        let snapshotTags = availableTags ?? self.availableTags()
        let work = DispatchWorkItem { [weak self] in
            self?.beginAutoRun(id: id, path: path, entries: entries,
                               rules: snapshotRules, availableTags: snapshotTags)
        }
        autoRunLock.lock()
        guard automationID == id else { autoRunLock.unlock(); return }
        pendingAutoRuns[path]?.cancel()
        pendingAutoRuns[path] = work
        autoRunLock.unlock()
        autoRunScheduler.asyncAfter(deadline: .now() + autoRunDebounce, execute: work)
    }

    /// 测试钩子：仍在防抖队列里等待的目录数（同目录只保留最新一条）。
    var pendingAutoRunCount: Int {
        autoRunLock.lock(); defer { autoRunLock.unlock() }
        return pendingAutoRuns.count
    }

    /// 测试钩子：正在后台运行规则的目录数。
    var inFlightAutoRunCount: Int {
        autoRunLock.lock(); defer { autoRunLock.unlock() }
        return coalescer.inFlight.count
    }

    private func beginAutoRun(id: UUID, path: String, entries: [FileEntry],
                              rules: [TagRule], availableTags: Set<String>) {
        autoRunLock.lock()
        guard automationID == id else { autoRunLock.unlock(); return }
        pendingAutoRuns.removeValue(forKey: path)
        let begin = coalescer.begin(folder: path)
        guard begin == .start else {
            // 已有在途运行：只保留最新一次 trailing，结束后补跑。
            trailingAutoRuns[path] = (id, entries, rules, availableTags)
            autoRunLock.unlock()
            return
        }
        autoRunLock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let decision = TagRuleAutoRunPolicy.decision(rules: rules,
                                                         availableTags: availableTags,
                                                         folder: path,
                                                         entryCount: entries.count)
            self.performAutoRun(id: id, decision: decision, path: path, entries: entries, rules: rules,
                                availableTags: availableTags)
            self.finishAutoRun(path: path)
        }
    }

    private func finishAutoRun(path: String) {
        autoRunLock.lock()
        let needsTrailing = coalescer.finish(folder: path)
        let trailing = trailingAutoRuns.removeValue(forKey: path)
        autoRunLock.unlock()
        guard needsTrailing, let trailing else { return }
        beginAutoRun(id: trailing.id, path: path, entries: trailing.entries,
                     rules: trailing.rules, availableTags: trailing.availableTags)
    }

    /// 自动运行入口：门控 → 超限提示 / 运行（含撤销后的抑制窗口）。
    ///
    /// 同步执行（由观察者切到后台）；测试可直接调用并断言副作用。
    /// 规则/标签库快照在调用线程抓取，避免后台访问存储。
    func handlePaneDidFinishLoading(path: String, entries: [FileEntry]) {
        guard let id = activeAutomationID else { return }
        let rules = store.rules
        let tags = availableTags()
        let decision = TagRuleAutoRunPolicy.decision(rules: rules, availableTags: tags,
                                                     folder: path, entryCount: entries.count)
        performAutoRun(id: id, decision: decision, path: path, entries: entries, rules: rules,
                       availableTags: tags)
    }

    private func performAutoRun(id: UUID, decision: TagRuleAutoRunDecision,
                                path: String, entries: [FileEntry], rules: [TagRule],
                                availableTags: Set<String>) {
        guard activeAutomationID == id else { return }
        // I2：无论本次是运行、超限还是无规则，评估之后都记录目录活动。
        // 否则 FSEvents 刷新每 0.3s 一次就会把整目录预览反复重放。
        defer { if activeAutomationID == id { noteFolderActivity(path) } }
        switch decision {
        case .skipNoRules:
            return
        case .skipTooLarge:
            // 有规则本会作用于该目录：跳过是用户可见的，必须提示（C1），
            // 同目录约 10s 去重，避免连续重载刷屏。
            // 抑制窗口内不提示：刚运行/撤销后的可撤销 toast 不能被超限提示顶掉。
            guard !isAutoRunSuppressed(folder: path) else { return }
            notifyOversizedSkip(folder: path, count: entries.count)
        case .run:
            // 刚运行/撤销过该目录：短时间内不再自动贴回标签（I3）。
            guard !isAutoRunSuppressed(folder: path) else { return }
            // 锁外预检只挡绝大多数重复加载；撤销可能正在锁内进行（尚未记录活动），
            // 此时加载会通过预检并排在锁上。拿到锁后必须复查，否则撤销一结束
            // 这次排队的运行就会把用户刚撤销的标签立刻贴回去。
            lock.lock()
            defer { lock.unlock() }
            guard !isAutoRunSuppressed(folder: path) else { return }
            _ = performRun(folder: path, entries: entries, trigger: .auto, rules: rules,
                           availableTags: availableTags, automation: id)
        }
    }

    /// 记录目录活动时间；超过抑制窗口的旧记录顺手清理。
    private func noteFolderActivity(_ folder: String) {
        let now = clock()
        stateLock.lock()
        lastActivity[folder] = now
        lastActivity = lastActivity.filter { now.timeIntervalSince($0.value) < 60 }
        stateLock.unlock()
    }

    private func isAutoRunSuppressed(folder: String) -> Bool {
        let now = clock()
        stateLock.lock()
        let last = lastActivity[folder]
        stateLock.unlock()
        return TagRuleAutoRunPolicy.isSuppressed(lastActivity: last, now: now,
                                                 window: suppressionWindow)
    }

    private func notifyOversizedSkip(folder: String, count: Int) {
        let now = clock()
        stateLock.lock()
        let previous = lastSkipNotice[folder]
        let shouldNotify = previous.map { now.timeIntervalSince($0) >= skipNoticeInterval } ?? true
        if shouldNotify {
            lastSkipNotice[folder] = now
            // 只保留近 60s 的记录，避免访问过的大量目录永久驻留。
            lastSkipNotice = lastSkipNotice.filter { now.timeIntervalSince($0.value) < 60 }
        }
        stateLock.unlock()
        guard shouldNotify else { return }
        didSkip(folder, count)
    }

    /// 只读预览：返回将会发生的变更，不写任何东西。
    ///
    /// `availableTags` 由调用方在派发线程快照后传入；传 nil 时才回退读取
    /// `TagLibraryStore`（该回退只允许在主线程发生）。
    /// 引用标签缺失的规则在这里统一停用（R8）：missingTag 引用不存在的标签
    /// 会命中全部文件，若照常执行会把标签从整目录删光。
    func preview(folder: String, entries: [FileEntry], rules: [TagRule]? = nil,
                 availableTags: Set<String>? = nil) -> [TagRuleChange] {
        let active = TagRuleAvailability.usable(rules ?? store.rules,
                                                available: availableTags ?? self.availableTags())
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
             rules: [TagRule]? = nil, availableTags: Set<String>? = nil) -> TagRunRecord? {
        let id = activeAutomationID
        lock.lock()
        defer { lock.unlock() }
        return performRun(folder: folder, entries: entries, trigger: trigger, rules: rules,
                          availableTags: availableTags, automation: id)
    }

    private func performRun(folder: String, entries: [FileEntry], trigger: TagRunTrigger,
                            rules: [TagRule]?, availableTags: Set<String>?, automation: UUID?) -> TagRunRecord? {
        func canContinue() -> Bool {
            trigger == .manual || (automation != nil && automation == activeAutomationID)
        }
        guard canContinue() else { return nil }
        // 自动运行有 5000 上限（防止切进超大目录即全量写 xattr）；
        // 手动运行是用户显式动作，也是超限提示的逃生口，不套用该上限。
        guard trigger == .manual || entries.count <= Self.maxEntriesPerRun else { return nil }
        let changes = preview(folder: folder, entries: entries, rules: rules,
                              availableTags: availableTags)
        guard !changes.isEmpty else { return nil }

        var recorded: [TagRuleChange] = []
        var failed = 0
        var interrupted = false
        // I2：一次运行内逐文件写 xattr，`.fileTagsDidChange` 合并到批次结束时广播一次。
        beginWriteBatch()
        defer { endWriteBatch() }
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
            // 预览、读标签或上一项写入期间均可能停用。保留已成功的记录供撤销。
            guard canContinue() else {
                interrupted = true
                break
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
                                  status: failed == 0 && !interrupted ? .applied : .partial,
                                  conflicts: failed)
        runLog.append(record)
        // I3：刚运行过的目录短时间内不再自动运行，避免与用户撤销互相拉扯。
        if canContinue() { noteFolderActivity(folder) }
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
        var rolledBack = 0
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
            } else {
                rolledBack += 1
            }
        }
        // I7：只有真的回滚了至少一项才算「已撤销」。全部冲突时保持 `.partial`
        // 并记录冲突数——用户修正冲突后还能重试这次撤销，不能把入口关死。
        if skipped.isEmpty || rolledBack > 0 {
            runLog.markUndone(id: runID, conflicts: skipped.count)
        } else {
            runLog.markPartial(id: runID, conflicts: skipped.count)
        }
        // I3：撤销后同样抑制自动运行，目录重载不得把规则贴回去。
        noteFolderActivity(run.folder)
        // I7：撤销没有运行记录可刷新，单独广播「规则状态已变」，
        // 汇总页即使已在规则分段也能就地刷新。
        Self.postRulesDidChange()
        return skipped.isEmpty ? .undone : .partial(skipped)
    }

    /// `.tagRulesDidApply` 与标签变更广播一致：非主线程调用改投主线程，
    /// UI 观察者不会被动跨线程刷新。
    ///
    /// `folder` 供各窗口判断 toast 是否与当前打开的目录相关（多窗口去噪）。
    private static func postRulesDidApply(recordID: UUID, count: Int, folder: String) {
        postOnMain(name: .tagRulesDidApply,
                   userInfo: ["runID": recordID, "count": count, "folder": folder])
    }

    /// I7：撤销完成后广播（无 userInfo），汇总页监听后刷新运行列表与撤销态。
    private static func postRulesDidChange() {
        postOnMain(name: .tagRulesDidChange, userInfo: nil)
    }

    /// C1：超限跳过自动运行的通知出口（folder + count，由 MainWindowController 提示）。
    static func postRulesDidSkip(folder: String, count: Int) {
        postOnMain(name: .tagRulesDidSkip, userInfo: ["folder": folder, "count": count])
    }

    /// 非主线程调用改投主线程，UI 观察者不会被动跨线程刷新。
    private static func postOnMain(name: Notification.Name, userInfo: [AnyHashable: Any]?) {
        let post = { ffNotify(name: name, object: nil, userInfo: userInfo) }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }
}

// MARK: - 通知

