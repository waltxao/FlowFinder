import Foundation

/// v0.8.1 Task 3.1 · Drop Stack 暂存篮数据层（架构文档 §7.4 C-07、设计系统 `.drop-stack-box`）。
///
/// 纯逻辑：只维护暂存项数组与迁移结果，不碰 AppKit、不直接做文件 IO。
/// 真实迁移动作用注入的 `mover` 执行，测试可传入假 mover 并断言撤销配对，
/// 无需触碰磁盘即可验证「跨目录迁入 + ⌘Z 回滚」这条契约。

// MARK: - 暂存项

/// 暂存篮里的一项（只记路径与显示名，不持有文件句柄）。
public struct FFDropStackItem: Equatable, Hashable {
    /// 稳定身份（撤销 / 列表 diff 用；路径会变，id 不变）。
    public let id: UUID
    /// 入栈时的绝对路径。
    public private(set) var path: String
    /// 显示名（取自路径末段，保留原名便于回滚后对账）。
    public let name: String
    /// 是否为目录；仅用于图标与「打包 ZIP」的可用性判定。
    public let isDirectory: Bool
    /// **W5-3**：`fileReferenceURL`（追踪 inode）。
    ///
    /// 只存路径的旧做法在「文件被改名 / 同卷移动」后立刻失联：篮里那条记录指向一个
    /// 不存在的路径，用户看到的是一个点了没反应的空壳。
    ///
    /// **实测限制**：`fileReferenceURL()` 在部分卷（如 `/tmp` 所在的 tmpfs 与某些网络卷）
    /// 会**退化成纯路径**（返回 `file:///private/tmp/x` 而非 `file:///.file/id=...`）。
    /// 因此本项另外保存 `inode`（`fileResourceIdentifier`），两条路一起走：
    ///   · 引用 URL 有效 → 直接读它；
    ///   · 引用退化 → 用 `inode` 在父目录里重新定位（覆盖改名）。
    public let referenceURL: URL?
    /// 文件系统 inode（`fileResourceIdentifier`）；用于引用退化时的兜底追踪。
    public let inode: UInt64?
    private let volume: dev_t?
    /// 路径存在不等于原件仍相同：卷和 inode 都匹配才允许继续操作。
    public func matches(_ candidate: String) -> Bool {
        var st = stat()
        return lstat(candidate, &st) == 0 && volume == st.st_dev && inode == UInt64(st.st_ino)
    }
    /// **W5-3**：原文件是否已不可达（被移动 / 删除 / 所在卷卸载）。
    /// 保留条目灰显而非静默消失 —— 用户需要知道「我暂存过这个东西，现在没了」。
    public private(set) var isMissing: Bool

    public init(path: String, name: String? = nil, isDirectory: Bool = false,
                referenceURL: URL? = nil, inode: UInt64? = nil, isMissing: Bool = false,
                id: UUID = UUID(), volume: dev_t? = nil) {
        self.id = id
        var info = stat()
        let found = lstat(path, &info) == 0
        self.volume = volume ?? (found ? info.st_dev : nil)
        self.inode = inode ?? (found ? UInt64(info.st_ino) : nil)
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.isDirectory = isDirectory
        // 默认就地生成 `fileReferenceURL`：APFS 上它是 inode 引用，改名可追踪。
        // 非 APFS 卷（FAT / 部分网络卷）返回 nil，此时退化为纯路径追踪。
        // `fileReferenceURL()` 是 NSURL 的 API（`URL` 结构体没有），因此走桥接。
        // 它是**尽力而为**：tmpfs / 部分网络卷上会退化成纯路径，此时靠 `inode` 兜底。
        self.referenceURL = referenceURL
            ?? (URL(fileURLWithPath: path) as NSURL).fileReferenceURL()
        self.isMissing = isMissing
    }

    /// 原始身份可能就是空，刷新可达状态不能把后来出现的新文件认成原件。
    func resolved(path newPath: String, isMissing missing: Bool) -> FFDropStackItem {
        var copy = self
        copy.path = newPath
        copy.isMissing = missing
        return copy
    }

    /// 与 `URL` 互转，便于拖拽来源直接入栈。
    public init(url: URL, isDirectory: Bool = false) {
        self.init(path: url.path, name: url.lastPathComponent, isDirectory: isDirectory)
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

// MARK: - 迁移结果

/// 一次「全部迁入目标目录」的结果。
///
/// `pairs` 是撤销所需的配对（src = 原路径，dst = 迁入后路径），
/// 顺序与成功迁移顺序一致；失败项单独列出，绝不混进 pairs——否则 ⌘Z 会把没迁成功的路径移回去。
public struct FFDropStackFlushResult: Equatable {
    /// 成功迁移的配对。
    public let pairs: [(src: String, dst: String)]
    /// 失败项（原路径 + 原因）。
    public let failures: [(path: String, reason: String)]

    public init(pairs: [(src: String, dst: String)] = [],
                failures: [(path: String, reason: String)] = []) {
        self.pairs = pairs
        self.failures = failures
    }

    /// 有没有真的迁走东西（决定要不要注册撤销）。
    public var didMoveAnything: Bool { !pairs.isEmpty }

    public static func == (lhs: FFDropStackFlushResult, rhs: FFDropStackFlushResult) -> Bool {
        lhs.pairs.elementsEqual(rhs.pairs, by: { $0.src == $1.src && $0.dst == $1.dst })
            && lhs.failures.elementsEqual(rhs.failures, by: { $0.path == $1.path && $0.reason == $1.reason })
    }
}

// MARK: - 迁移执行器

/// 迁移单个文件的抽象：返回 `nil` 表示成功，返回字符串表示失败原因。
/// 生产实现走 `CoreBridge.shared.moveFile`；测试传闭包即可。
public typealias FFDropStackMover = (_ src: String, _ dst: String) -> String?

// MARK: - 暂存篮

/// Drop Stack 暂存篮。
///
/// 契约：
/// 1. 入栈去重按路径（同一文件重复拖入不产生两条）；
/// 2. 入栈顺序即迁出顺序（先拖入的先迁，用户可预期）；
/// 3. 「全部迁入」成功后自动清空已成功项，失败项留在篮里；
/// 4. 迁入冲突（目标已存在同名）不覆盖，记为该条失败并保留在篮里。
public final class FFDropStackStore {

    /// 04-3：应用级共享暂存篮真源（主窗侧栏、多窗口与顶部菜单栏浮窗 1:1 实时同步）。
    public static let shared = FFDropStackStore()

    /// 任意增删/解析/迁出变更时广播（object = 发生变更的 store 实例）。
    public static let didChangeNotification = Notification.Name("FFDropStackStore.didChange")

    /// 当前暂存项（按入栈顺序）。
    public private(set) var items: [FFDropStackItem] = []

    public init(items: [FFDropStackItem] = []) {
        self.items = items
    }

    private func notifyDidChange() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
            }
        }
    }

    /// 是否为空（决定 UI 走虚线空态还是实线有内容态）。
    public var isEmpty: Bool { items.isEmpty }

    /// 项数（C-07 场景菜单要显示「全部迁入 N 项」）。
    public var count: Int { items.count }

    /// 入栈：按路径去重，重复项移到末尾（最近拖入的排最后，迁出顺序仍是先入先出）。
    @discardableResult
    public func add(_ item: FFDropStackItem) -> Bool {
        let isNew = !items.contains { $0.path == item.path }
        if !isNew { items.removeAll { $0.path == item.path } }
        items.append(item)
        notifyDidChange()
        return isNew
    }

    /// 批量入栈，返回新增条数（已存在的重复项不算新增）。
    @discardableResult
    public func add(contentsOf newItems: [FFDropStackItem]) -> Int {
        var added = 0
        for item in newItems where add(item) { added += 1 }
        return added
    }

    /// 批量入栈（URL 形态，供拖拽入口使用）。
    @discardableResult
    public func add(urls: [URL]) -> Int {
        let mapped = urls.map { url -> FFDropStackItem in
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return FFDropStackItem(url: url, isDirectory: exists && isDir.boolValue)
        }
        return add(contentsOf: mapped)
    }

    /// **W5-3**：撤销注册（`⌘Z` 恢复暂存条目）。由宿主注入（每窗口一份 UndoManager）。
    public var undoManager: UndoManager?

    /// **W5-3**：按 `referenceURL` 解析出各项的当前真实路径，并标记失效项。
    ///
    /// 追踪语义：
    ///   · `referenceURL` 能解析到现存文件 → 用新路径（覆盖改名 / 同卷移动）；
    ///   · 解析失败或文件不存在 → 保留原路径并置 `isMissing = true`（灰显，不静默消失）。
    ///
    /// - Returns: 本次是否真的改动了 items（调用方据此决定要不要刷新 UI）。
    @discardableResult
    public func resolveItems() -> Bool {
        var changed = false
        var resolved: [FFDropStackItem] = []
        resolved.reserveCapacity(items.count)
        for item in items {
            var newPath = item.path
            var missing = true
            if let reference = item.referenceURL {
                // `fileReferenceURL` 解析：改名 / 同卷移动后仍能拿到**最新路径**。
                // 判定标准就是「这个引用现在指向的文件还在不在」。
                if item.matches(reference.path) {
                    newPath = reference.path
                    missing = false
                }
            }
            if missing, item.matches(item.path) {
                // 引用失效但原路径还在（跨卷移动后 inode 变了但路径碰巧没变）。
                newPath = item.path
                missing = false
            }
            // **inode 兜底**：`fileReferenceURL()` 在 tmpfs / 部分网络卷上会退化成纯路径，
            // 此时改名后引用仍指向旧名。这里扫一遍父目录，找 inode 相同的那一项。
            if missing, item.inode != nil {
                let parent = (item.path as NSString).deletingLastPathComponent
                if let names = try? FileManager.default.contentsOfDirectory(atPath: parent) {
                    for name in names {
                        let candidate = (parent as NSString).appendingPathComponent(name)
                        if item.matches(candidate) {
                            newPath = candidate
                            missing = false
                            break
                        }
                    }
                }
            }
            if newPath != item.path || missing != item.isMissing { changed = true }
            resolved.append(item.resolved(path: newPath, isMissing: missing))
        }
        if changed {
            items = resolved
            notifyDidChange()
        }
        return changed
    }

    /// 在真正写入拖拽剪贴板前核验原件；不信任浮层打开时的路径快照。
    func dragURL(for id: UUID) -> URL? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let item = items[index]
        guard !item.isMissing else { return nil }
        if item.matches(item.path) { return item.url }
        if let path = item.referenceURL?.path, item.matches(path) {
            return URL(fileURLWithPath: path)
        }
        items[index] = item.resolved(path: item.path, isMissing: true)
        notifyDidChange()
        return nil
    }

    /// 移除单项（右键「从暂存篮移除」或拖出成功后默认自动移出）。
    @discardableResult
    public func remove(path: String) -> Bool {
        guard let item = items.first(where: { $0.path == path }) else { return false }
        return remove(id: item.id) != nil
    }

    @discardableResult
    func remove(id: UUID) -> FFDropStackItem? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = items.remove(at: index)
        // **W5-3**：注册撤销 —— `⌘Z` 把这一条放回原位置（而不是末尾）。
        undoManager?.registerUndo(withTarget: self) { store in
            store.insert(removed, at: index)
        }
        notifyDidChange()
        return removed
    }

    /// 批量移除（拖出多项成功后默认自动移出，整批支持一次 `⌘Z` 恢复）。
    @discardableResult
    public func remove(paths: [String]) -> Int {
        let targetSet = Set(paths)
        guard items.contains(where: { targetSet.contains($0.path) }) else { return 0 }
        let snapshot = items
        let beforeCount = items.count
        items.removeAll { targetSet.contains($0.path) }
        let removedCount = beforeCount - items.count
        if removedCount > 0 {
            undoManager?.registerUndo(withTarget: self) { store in
                store.restore(snapshot)
            }
            notifyDidChange()
        }
        return removedCount
    }

    /// 在指定下标插回（撤销用）。
    func insert(_ item: FFDropStackItem, at index: Int) {
        let clamped = max(0, min(items.count, index))
        items.insert(item, at: clamped)
        notifyDidChange()
    }

    /// 清空（C-07 菜单「清空」；不碰磁盘文件）。
    public func clear() {
        guard !items.isEmpty else { return }
        let snapshot = items
        items.removeAll()
        // **W5-3**：整批撤销。
        undoManager?.registerUndo(withTarget: self) { store in
            store.restore(snapshot)
        }
        notifyDidChange()
    }

    /// 恢复整批（撤销用）。
    func restore(_ snapshot: [FFDropStackItem]) {
        items = snapshot
        notifyDidChange()
    }

    /// 全部迁入目标目录。
    ///
    /// - Parameters:
    ///   - directory: 目标目录绝对路径。
    ///   - mover: 迁移执行器，返回 nil 表示成功。
    ///   - fileExists: 目标同名判定（测试注入，默认走 FileManager）。
    /// - Returns: 成功配对 + 失败明细；成功后已迁走的项从篮里移除。
    @discardableResult
    public func flush(into directory: String,
                      mover: FFDropStackMover,
                      fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                      sourceMatches: (FFDropStackItem) -> Bool = { $0.matches($0.path) }) -> FFDropStackFlushResult {
        var pairs: [(src: String, dst: String)] = []
        var failures: [(path: String, reason: String)] = []
        for item in items {
            let dst = (directory as NSString).appendingPathComponent(item.name)
            if dst == item.path {
                // 就在目标目录里：视作成功但无需移动，也不进撤销配对（移回自己无意义）。
                failures.append((item.path, "已在目标目录内"))
                continue
            }
            if item.isMissing || !sourceMatches(item) {
                failures.append((item.path, "原件已被替换或无法确认，请重新选择"))
                continue
            }
            if fileExists(dst) {
                failures.append((item.path, "目标已存在同名项，未覆盖"))
                continue
            }
            if let reason = mover(item.path, dst) {
                failures.append((item.path, reason))
                continue
            }
            pairs.append((src: item.path, dst: dst))
        }
        // 只移除真正迁走的项；失败项（含「目标已存在同名」「已在目标目录内」）留在篮里，
        // 由用户决定改名、覆盖还是移除，绝不静默丢弃。
        if !pairs.isEmpty {
            let moved = Set(pairs.map { $0.src })
            items.removeAll { moved.contains($0.path) }
            notifyDidChange()
        }
        return FFDropStackFlushResult(pairs: pairs, failures: failures)
    }

    /// 04-3：单项迁入指定目标目录（复用同名冲突与 inode 校验，成功后自动移出该项）。
    @discardableResult
    public func flushSingle(path: String,
                            into directory: String,
                            mover: FFDropStackMover,
                            fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                            sourceMatches: (FFDropStackItem) -> Bool = { $0.matches($0.path) }) -> FFDropStackFlushResult {
        guard let item = items.first(where: { $0.path == path }) else {
            return FFDropStackFlushResult(failures: [(path, "暂存篮中已无此项")])
        }
        let dst = (directory as NSString).appendingPathComponent(item.name)
        if dst == item.path {
            return FFDropStackFlushResult(failures: [(item.path, "已在目标目录内")])
        }
        if item.isMissing || !sourceMatches(item) {
            return FFDropStackFlushResult(failures: [(item.path, "原件已被替换或无法确认，请重新选择")])
        }
        if fileExists(dst) {
            return FFDropStackFlushResult(failures: [(item.path, "目标已存在同名项，未覆盖")])
        }
        if let reason = mover(item.path, dst) {
            return FFDropStackFlushResult(failures: [(item.path, reason)])
        }
        items.removeAll { $0.path == item.path }
        notifyDidChange()
        return FFDropStackFlushResult(pairs: [(src: item.path, dst: dst)], failures: [])
    }
}

// MARK: - 撤销配对

/// Drop Stack 迁入的撤销执行器：把已迁入的文件移回原目录。
///
/// 与 `undoMoveBack` 同构：只做「按配对反向移动」，撤销/重做的注册由调用方负责，
/// 这样 ⌘Z 走的是与普通移动完全一致的链路，不会出现第二套撤销语义。
public enum FFDropStackUndo {
    /// 反向移动（dst → src）。返回失败明细，空数组表示全部成功。
    public static func revert(pairs: [(src: String, dst: String)],
                              mover: FFDropStackMover) -> [(path: String, reason: String)] {
        var failures: [(path: String, reason: String)] = []
        for pair in pairs {
            if let reason = mover(pair.dst, pair.src) {
                failures.append((pair.dst, reason))
            }
        }
        return failures
    }
}
