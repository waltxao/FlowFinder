import Foundation

// MARK: - 通知名


/// 标签 → 路径 的本地索引。
///
/// 为什么需要它：标签写在每个文件的 xattr 上，没有中央表。删除一个标签时
/// 要「从所有已索引文件移除」，就必须能反查哪些文件带了这个标签。
/// 靠全盘遍历不现实（SMB 下分钟级），所以这里维护一份增量索引：
///
/// - 每次 `TagBridge` 写入成功的标签都会 `record` 进来（浏览目录、打标签、
///   `TagCountService` 计数时都会顺带写入），索引随使用自然变全。
/// - 删除标签时，索引 + Spotlight 查询 (`mdfind`) 两路合并取并集，
///   索引覆盖本地已见过的文件，Spotlight 补充历史遗留的。
///
/// 存储：`~/Library/Application Support/FlowFinder/TagIndex.json`
/// 结构：`{"version":1,"tags":{"重要":["/a","/b"]}}`
///
/// 并发：所有读写走串行队列；内存态为真值，写盘防抖 2 秒合并一次。
final class TagIndexStore {

    static let shared = TagIndexStore()

    /// 索引格式版本，将来结构变更时用于迁移
    private static let schemaVersion = 1

    private let queue = DispatchQueue(label: "com.flowfinder.tagindex", qos: .utility)

    /// 标签名（小写归一）→ 路径集合
    private var tagsToPaths: [String: Set<String>] = [:]
    /// 路径 → 标签名（小写归一）集合，用于 record 时快速摘除旧关系
    private var pathsToTags: [String: Set<String>] = [:]

    /// 写盘防抖：改动后延迟合并写入，避免批量打标签时频繁 IO
    private var flushWorkItem: DispatchWorkItem?
    private static let flushDelay: TimeInterval = 2.0

    private let fileURL: URL

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                              in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = support.appendingPathComponent("FlowFinder", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("TagIndex.json")
        load()
    }

    // MARK: - 写入

    /// 记录某路径当前的标签集合（覆盖该路径的旧关系，不追加）。
    /// `TagBridge.setTags` 成功后调用；空标签数组等于清空该路径的关系。
    func record(tags: [Tag], path: String) {
        let names = Set(tags.map { Self.normalize($0.name) }.filter { !$0.isEmpty })
        // Wave 3（真实缺陷修复）：内存索引改为**同步可见**，只有落盘保持异步。
        //
        // 旧实现整段 `queue.async(qos: .utility)`。后果是可稳定复现的数据分裂：
        // `TagService.setTags` 已返回 true（xattr 真的写进去了），但索引还没记住这条关系。
        // 紧接着的 rename / delete 走 `collectPaths(forTagNamed:)` **读**索引，拿到空集，
        // 于是 `mutateTag` 遍历 0 个文件 —— 文件上的标签名一个都没改，而标签库已经改了。
        // 用户看到的是「库里叫 B、文件上还叫 A」，全程没有任何报错。
        //
        // 为什么这次不会再自锁：`record` 的调用方（`TagService.setTags` / `TagCountService`）
        // 都不在本类的 `queue` 上；`replaceRelations` 只做字典增删（微秒级、无 I/O），
        // 真正贵的 `writeToDisk()` 仍由 `scheduleFlush()` 防抖异步完成。
        queue.sync { [weak self] in
            guard let self else { return }
            self.replaceRelations(path: path, with: names)
            self.scheduleFlush()
        }
    }

    /// 单个标签挂到路径上（增量，不覆盖该路径其它标签）
    func add(tagName: String, path: String) {
        let name = Self.normalize(tagName)
        guard !name.isEmpty else { return }
        // 与 `record` 同一口径：内存索引同步可见，只有落盘异步。
        // 理由同 `record`：紧随其后的 `collectPaths` 若读不到刚写的关系，
        // 就会静默遍历 0 个文件（改名 / 删除全部落空）。
        queue.sync { [weak self] in
            guard let self else { return }
            self.tagsToPaths[name, default: []].insert(path)
            self.pathsToTags[path, default: []].insert(name)
            self.scheduleFlush()
        }
    }

    /// 摘掉路径上的某个标签
    func remove(tagName: String, path: String) {
        let name = Self.normalize(tagName)
        guard !name.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.tagsToPaths[name]?.remove(path)
            if self.tagsToPaths[name]?.isEmpty == true {
                self.tagsToPaths.removeValue(forKey: name)
            }
            self.pathsToTags[path]?.remove(name)
            if self.pathsToTags[path]?.isEmpty == true {
                self.pathsToTags.removeValue(forKey: path)
            }
            self.scheduleFlush()
        }
    }

    /// 文件被删除/移动后清掉它的全部关系
    func forget(path: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.replaceRelations(path: path, with: [])
            self.scheduleFlush()
        }
    }

    // MARK: - 读取

    /// 查所有带该标签的路径（同步，会阻塞调用线程；删除流程在后台队列调用）
    func paths(forTagNamed name: String) -> Set<String> {
        let key = Self.normalize(name)
        return queue.sync { tagsToPaths[key] ?? [] }
    }

    /// 索引里出现过的全部标签名（原始大小写已丢失，仅作诊断用）
    func indexedTagNames() -> [String] {
        queue.sync { Array(tagsToPaths.keys).sorted() }
    }

    /// 索引条目总数（诊断用）
    func entryCount() -> Int {
        queue.sync { pathsToTags.count }
    }

    /// 清空**内存索引**（测试隔离用）。
    ///
    /// 为什么必须提供：索引是进程内单例，跨用例累积。`FFTagPhase5Tests` 这类用例
    /// 会在 `tearDown` 里删掉自己的临时目录与标签库，但索引里仍留着
    /// 「/tmp/ff-tags-<uuid>/xxx.txt ↔ Alpha」这类**已不存在的路径**。
    /// 后续用例用同名标签（`Alpha` / `Alpha` 这类固定名）时，
    /// `collectPaths(forTagNamed:)` 会把那些死路径一并返回，
    /// `mutateTag` 于是花时间在 `fileExists` 上逐个跳过 —— 表现就是
    /// 「单跑 8/8 全绿、全量超时」。
    ///
    /// 只清内存，不碰磁盘上的 JSON（那由 `defaultURL` 独立管理）。
    func clearInMemoryIndexForTesting() {
        queue.sync {
            tagsToPaths.removeAll()
            pathsToTags.removeAll()
        }
    }

    /// 立即落盘（退出前调用；平时靠防抖）
    func flushNow() {
        queue.sync {
            flushWorkItem?.cancel()
            flushWorkItem = nil
            writeToDisk()
        }
    }

    // MARK: - 内部

    private func replaceRelations(path: String, with names: Set<String>) {
        // 先摘掉旧关系
        if let old = pathsToTags[path] {
            for name in old {
                tagsToPaths[name]?.remove(path)
                if tagsToPaths[name]?.isEmpty == true {
                    tagsToPaths.removeValue(forKey: name)
                }
            }
        }
        // 再建立新关系
        if names.isEmpty {
            pathsToTags.removeValue(forKey: path)
        } else {
            pathsToTags[path] = names
            for name in names {
                tagsToPaths[name, default: []].insert(path)
            }
        }
    }

    private func scheduleFlush() {
        flushWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.writeToDisk()
        }
        flushWorkItem = item
        queue.asyncAfter(deadline: .now() + Self.flushDelay, execute: item)
    }

    private func writeToDisk() {
        var tagsObject: [String: [String]] = [:]
        for (name, paths) in tagsToPaths where !paths.isEmpty {
            tagsObject[name] = paths.sorted()
        }
        let payload: [String: Any] = [
            "version": Self.schemaVersion,
            "tags": tagsObject
        ]
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        } catch {
            FFLog.error("TagIndexStore 序列化失败: \(error)", log: FFLog.bridge)
            return
        }
        // 原子写：避免中途崩溃留下半截 JSON
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            FFLog.error("TagIndexStore 写盘失败 \(fileURL.path): \(error)", log: FFLog.bridge)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagsObject = root["tags"] as? [String: [String]] else {
            return
        }
        var forward: [String: Set<String>] = [:]
        var backward: [String: Set<String>] = [:]
        for (name, paths) in tagsObject {
            let key = Self.normalize(name)
            guard !key.isEmpty, !paths.isEmpty else { continue }
            forward[key] = Set(paths)
            for path in paths {
                backward[path, default: []].insert(key)
            }
        }
        tagsToPaths = forward
        pathsToTags = backward
    }

    /// 标签名归一化：大小写不敏感、去首尾空白。
    /// 用 lowercased 而非折叠变音符号——中文标签不受影响，
    /// 英文标签「Work」与「work」视为同一个是合理预期。
    static func normalize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - 批量移除

/// 一次跨文件标签改写的汇总：成功写入的文件数 + 不可达（已删除/卸载）路径。
struct TagMutationSummary: Equatable {
    let changed: Int
    let skippedPaths: [String]
    var failed: [String] = []
    var temporary = 0
    var unchanged = 0
    var hasWarnings: Bool { !failed.isEmpty || temporary > 0 || skippedCount > 0 }
    var skippedCount: Int { skippedPaths.count }
    static let empty = TagMutationSummary(changed: 0, skippedPaths: [])
}

/// 合并/删除/改名完成后的统一文案（sheet 完成提示与测试共用）。
enum TagMutationSummaryText {
    /// 「N 个文件已更新 / M 个不可达已跳过」
    static func describe(_ summary: TagMutationSummary) -> String {
        let base = "\(summary.changed) 个文件已更新 / \(summary.skippedCount) 个不可达已跳过"
        return summary.failed.isEmpty && summary.temporary == 0 ? base :
            base + " / 仅本次 " + String(summary.temporary) + " / 失败 " + String(summary.failed.count) + " " +
            summary.failed.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: "、")
    }
}

/// 一次「从所有文件移除某标签」的任务句柄，支持取消。
final class TagRemovalTask {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

extension TagIndexStore {

    /// 收集带某标签的所有文件路径：本地索引 ∪ Spotlight 结果。
    ///
    /// Spotlight 覆盖本机已索引但 App 从未浏览过的文件；索引覆盖
    /// Spotlight 未开或未索引的卷（例如外接硬盘、网络卷）。
    /// 两路都失败时至少返回索引里的部分，不会误报「全部删除成功」。
    func collectPaths(forTagNamed name: String,
                      includeSpotlight: Bool,
                      completion: @escaping (Set<String>) -> Void) {
        let indexed = paths(forTagNamed: name)
        guard includeSpotlight else {
            completion(indexed)
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let found = Self.spotlightPaths(forTagNamed: name)
            completion(indexed.union(found))
        }
    }

    /// P2-7：构造 mdfind 的 Spotlight 查询字符串。
    ///
    /// `mdfind` 是直接以 argv 接收查询（不经 shell），所以旧实现按 shell 习惯把单引号
    /// 拼成 `'\''` 是错误转义 —— 它会把标签名拆成多段并制造非法查询，含单引号的标签
    /// 永远查不到。Spotlight 查询语法自身支持双引号字符串：用双引号包裹标签名，并转义
    /// 反斜杠与双引号即可安全承载单引号 / 双引号 / 反斜杠等任意字符。
    static func mdfindTagQuery(forTagNamed name: String) -> String {
        var escaped = name.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        return "kMDItemUserTags == \"\(escaped)\""
    }

    /// 调用 `mdfind` 查询 Spotlight 标签索引。
    static func spotlightPaths(forTagNamed name: String) -> Set<String> {
        let query = Self.mdfindTagQuery(forTagNamed: name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = [query]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            NSLog("[TagIndexStore] mdfind 启动失败: %@", error.localizedDescription)
            return []
        }

        // 30 秒上限：索引损坏时 mdfind 可能长时间无响应，不能挂住删除流程
        let deadline = DispatchTime.now() + .seconds(30)
        let group = DispatchGroup()
        group.enter()
        var output = Data()
        DispatchQueue.global(qos: .utility).async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        if group.wait(timeout: deadline) == .timedOut {
            process.terminate()
            NSLog("[TagIndexStore] mdfind 超时，仅使用本地索引")
            return []
        }
        process.waitUntilExit()

        guard let text = String(data: output, encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map(String.init).filter { !$0.isEmpty })
    }
}

// MARK: - 改色传播

extension TagIndexStore {

    /// 把标签的新颜色同步到所有已带该标签的文件。
    ///
    /// 为什么需要：标签的颜色存在两处——侧栏的标签定义（UserDefaults）
    /// 与每个文件的 `com.flowfinder.tags`。只改前者会让同一标签在文件详情栏
    /// 保持旧色。这里以后台任务把后者一并改写。
    ///
    /// - 路径来源与删除流程一致（本地索引 ∪ Spotlight）；
    /// - 文件已被删除的跳过；单个失败不影响其余；
    /// - 完成后回主线程广播刷新。
    static func propagateColorChange(tagName: String,
                                     newHex: String,
                                     completion: (() -> Void)? = nil) {
        shared.collectPaths(forTagNamed: tagName, includeSpotlight: true) { paths in
            guard !paths.isEmpty else {
                DispatchQueue.main.async {
                    ffNotify(name: .fileTagsDidChange, object: nil)
                    completion?()
                }
                return
            }

            DispatchQueue.global(qos: .utility).async {
                let fm = FileManager.default
                for path in paths {
                    guard fm.fileExists(atPath: path) else { continue }
                    var tags = TagBridge.shared.getTags(path: path)
                    guard let index = tags.firstIndex(where: { $0.name == tagName }) else { continue }
                    guard tags[index].color.lowercased() != newHex.lowercased() else { continue }
                    tags[index].color = newHex
                    _ = TagBridge.shared.setTags(tags, path: path)
                }
                DispatchQueue.main.async {
                    ffNotify(name: .fileTagsDidChange, object: nil)
                    completion?()
                }
            }
        }
    }
}

// MARK: - 标签目录（兼容薄壳）

/// 兼容旧调用点的薄壳：定义/排序的唯一真值在 `TagLibraryStore`。
/// 新代码应直接使用 `TagLibraryStore`（Task 3 起为 `TagService`）。
final class TagCatalog {
    static let shared = TagCatalog()

    /// 测试注入 seam：非 nil 时所有读写都落到临时标签库，绝不碰真实用户数据。
    /// 生产保持 nil，解析为 `TagLibraryStore.shared`。
    var storeOverride: TagLibraryStore?

    private var store: TagLibraryStore { storeOverride ?? .shared }

    /// 不在此处迁移/播种：测试宿主也会访问单例，若在 init 里迁移就会写入
    /// 真实 `TagLibrary.json`。生产启动由 `AppDelegate` 显式调 `reload()`。
    private init() {}

    var tags: [Tag] { store.tags }

    /// 显式引导：仅在标签库文件不存在时迁移旧 UserDefaults / 补种默认标签。
    func reload() { store.migrateLegacyDefaultsIfNeeded() }

    func tag(named name: String) -> Tag? { store.tag(named: name) }

    func tag(id: String) -> Tag? { store.tags.first { $0.id == id } }

    @discardableResult
    func add(name: String, color: String) -> Tag? {
        store.add(name: name, color: TagColor.fromHex(color))
    }

    /// 改名；目标名已存在时合并到目标标签（文件上的旧名统一改成目标名）。
    @discardableResult
    func rename(id: String, to newName: String, includeSpotlight: Bool = true) -> Tag? {
        guard let current = tag(id: id) else { return nil }
        let result = store.rename(named: current.name, to: newName)
        switch result {
        case .renamed(let from, let to):
            TagIndexStore.mutateTag(oldName: from, newName: to,
                                    newColor: nil, includeSpotlight: includeSpotlight)
            return store.tag(named: to)
        case .merged(let into):
            // 合并到已存在标签时，文件必须采用目标标签的颜色，且要把目标色
            // 原样传下去：目标无色时 hex 为空串（Finder 索引 0），不能传 nil——
            // nil 的语义是「保留来源色」，会把来源红色错误留在文件上。
            let targetHex = store.tag(named: into)?.color ?? ""
            TagIndexStore.mutateTag(oldName: current.name, newName: into,
                                    newColor: targetHex, includeSpotlight: includeSpotlight)
            return store.tag(named: into)
        case .added, .rejected:
            return nil
        }
    }

    func recolor(id: String, hex: String) {
        guard let current = tag(id: id) else { return }
        let color = TagColor.fromHex(hex)
        store.setColor(named: current.name, color: color)
        // 空 hex 表示无色，必须原样传 ""（Finder 索引 0）；传 nil 会保留旧色。
        TagIndexStore.mutateTag(oldName: current.name, newName: current.name,
                                newColor: color.hex ?? "", includeSpotlight: true)
    }

    /// 只移除标签定义，不触碰文件（文件已由调用方批量清理时使用）。
    func removeDefinition(id: String, name: String) { store.delete(named: name) }

    func delete(id: String, includeSpotlight: Bool = true) {
        guard let current = tag(id: id) else { return }
        store.delete(named: current.name)
        TagIndexStore.mutateTag(oldName: current.name, newName: nil,
                                newColor: nil, includeSpotlight: includeSpotlight)
        ffNotify(name: .sidebarTagsDidRemoveTag, object: nil,
                                        userInfo: ["name": current.name])
    }

    func move(id: String, to destination: Int) {
        guard let current = tag(id: id) else { return }
        store.move(named: current.name, to: destination)
    }

    /// 目标文件数（本地索引 ∪ Spotlight），用于删除/改名前的影响提示。
    func affectedPathCount(forTagNamed name: String,
                           completion: @escaping (Int) -> Void) {
        TagIndexStore.shared.collectPaths(forTagNamed: name, includeSpotlight: true) { paths in
            completion(paths.count)
        }
    }

    func addTag(_ tag: Tag, to paths: [String], completion: (() -> Void)? = nil) {
        guard !paths.isEmpty else { completion?(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            for path in paths {
                _ = TagBridge.shared.addTag(tag, path: path)
            }
            DispatchQueue.main.async {
                ffNotify(name: .fileTagsDidChange, object: nil)
                completion?()
            }
        }
    }

    func removeTag(named name: String, from paths: [String], completion: (() -> Void)? = nil) {
        guard !paths.isEmpty else { completion?(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            for path in paths {
                _ = TagBridge.shared.removeTagByName(name, path: path)
            }
            DispatchQueue.main.async {
                ffNotify(name: .fileTagsDidChange, object: nil)
                completion?()
            }
        }
    }

    func clearTags(on paths: [String], completion: (() -> Void)? = nil) {
        guard !paths.isEmpty else { completion?(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            for path in paths {
                _ = TagBridge.shared.setTags([], path: path)
            }
            DispatchQueue.main.async {
                ffNotify(name: .fileTagsDidChange, object: nil)
                completion?()
            }
        }
    }
}

extension TagIndexStore {
    /// 跨文件改名/改色/删除。newName=nil 表示删除；
    /// newColor=nil 表示保留原色，newColor="" 表示改成无色（Finder 索引 0）。
    ///
    /// 匹配一律走 `TagIndexStore.normalize`：文件上可能有 `" Work "`、`"Work"`
    /// 这类同义变体，精确字符串比较会让它们残留在文件上。
    /// 批量把某标签改名 / 换色 / 删除，作用到所有带该标签的文件。
    ///
    /// - Parameters:
    ///   - oldName: 原标签名（规范化后匹配）。
    ///   - newName: 新名；`nil` 表示删除该标签。
    ///   - newColor: 新颜色 hex；`nil` 表示保持来源色，空串表示无色（Finder 索引 0）。
    ///   - includeSpotlight: 是否并查 Spotlight 索引。
    ///   - explicitPaths: **已知受影响路径**。传了就只用它，跳过索引查询。
    ///     索引是「浏览过的目录」的缓存，天然可能还没覆盖用户刚操作的那个目录；
    ///     调用方若已握有确切路径（批量重命名、测试夹具），直接给出比反查索引更准。
    ///   - completion: 完成后回调（主线程）。
    static func mutateTag(oldName: String,
                          newName: String?,
                          newColor: String?,
                          includeSpotlight: Bool = true,
                          explicitPaths: Set<String>? = nil,
                          completion: ((TagMutationSummary) -> Void)? = nil) {
        // 已知路径直接走，不进索引查询 —— 避免「索引还没收录刚写的文件」这类竞态。
        if let explicitPaths {
            applyMutationToPaths(explicitPaths, oldName: oldName, newName: newName,
                                 newColor: newColor, completion: completion)
            return
        }
        shared.collectPaths(forTagNamed: oldName, includeSpotlight: includeSpotlight) { paths in
            applyMutationToPaths(paths, oldName: oldName, newName: newName,
                                 newColor: newColor, completion: completion)
        }
    }

    /// 实际执行：对给定路径集合逐条应用标签变换。
    ///
    /// 抽出来是为了让「索引反查」与「调用方直接给路径」两条入口共用**同一份**
    /// 写盘逻辑 —— 否则两处各写一遍，改动时必然会漂移。
    private static func applyMutationToPaths(_ paths: Set<String>,
                                             oldName: String,
                                             newName: String?,
                                             newColor: String?,
                                             completion: ((TagMutationSummary) -> Void)?) {
        DispatchQueue.global(qos: .userInitiated).async {
            var changed = 0
            var skipped: [String] = []
            var failures: [String] = []
            var temporary = 0, unchanged = 0
            for path in paths.sorted() {
                guard FileManager.default.fileExists(atPath: path) else {
                    skipped.append(path)
                    continue
                }
                let outcome = TagService.shared.mutate(path) {
                    applyMutation(to: $0, oldName: oldName, newName: newName, newColor: newColor)
                }
                switch outcome {
                case .native: changed += 1
                case .failed: failures.append(path)
                case .session: temporary += 1
                case nil: unchanged += 1
                }
            }
            DispatchQueue.main.async {
                ffNotify(name: .fileTagsDidChange, object: nil)
                completion?(TagMutationSummary(changed: changed, skippedPaths: skipped.sorted(),
                                               failed: failures, temporary: temporary, unchanged: unchanged))
            }
        }
    }

    /// 单文件标签集上的改名/删除（纯函数，便于单测）。
    /// 返回 nil 表示该文件没有匹配的标签；改名后按规范化名称去重。
    static func applyMutation(to tags: [Tag], oldName: String,
                              newName: String?, newColor: String?) -> [Tag]? {
        let oldKey = normalize(oldName)
        guard !oldKey.isEmpty else { return nil }
        let matches = tags.indices.filter { normalize(tags[$0].name) == oldKey }
        guard !matches.isEmpty else { return nil }

        var result = tags
        if let newName, !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for index in matches {
                result[index].name = newName
                if let newColor { result[index].color = newColor }
            }
            var seen = Set<String>()
            result = result.filter { tag in
                let key = normalize(tag.name)
                return key.isEmpty || seen.insert(key).inserted
            }
        } else {
            // 删除要清掉全部同义变体（" Work " / "Work" / "work"），
            // 只删 firstIndex 会把其它大小写/空白变体留在文件上。
            result.removeAll { normalize($0.name) == oldKey }
        }
        return result
    }
}
