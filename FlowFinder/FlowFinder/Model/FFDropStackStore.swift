import Foundation

/// v0.8.1 Task 3.1 · Drop Stack 暂存篮数据层（架构文档 §7.4 C-07、设计系统 `.drop-stack-box`）。
///
/// 纯逻辑：只维护暂存项数组与迁移结果，不碰 AppKit、不直接做文件 IO。
/// 真实迁移动作用注入的 `mover` 执行，测试可传入假 mover 并断言撤销配对，
/// 无需触碰磁盘即可验证「跨目录迁入 + ⌘Z 回滚」这条契约。

// MARK: - 暂存项

/// 暂存篮里的一项（只记路径与显示名，不持有文件句柄）。
public struct FFDropStackItem: Equatable, Hashable {
    /// 绝对路径。
    public let path: String
    /// 显示名（取自路径末段，保留原名便于回滚后对账）。
    public let name: String
    /// 是否为目录；仅用于图标与「打包 ZIP」的可用性判定。
    public let isDirectory: Bool

    public init(path: String, name: String? = nil, isDirectory: Bool = false) {
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.isDirectory = isDirectory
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

    /// 当前暂存项（按入栈顺序）。
    public private(set) var items: [FFDropStackItem] = []

    public init(items: [FFDropStackItem] = []) {
        self.items = items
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

    /// 移除单项（右键「从暂存篮移除」）。
    @discardableResult
    public func remove(path: String) -> Bool {
        let before = items.count
        items.removeAll { $0.path == path }
        return items.count != before
    }

    /// 清空（C-07 菜单「清空」；不碰磁盘文件）。
    public func clear() {
        items.removeAll()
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
                      fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> FFDropStackFlushResult {
        var pairs: [(src: String, dst: String)] = []
        var failures: [(path: String, reason: String)] = []
        for item in items {
            let dst = (directory as NSString).appendingPathComponent(item.name)
            if dst == item.path {
                // 就在目标目录里：视作成功但无需移动，也不进撤销配对（移回自己无意义）。
                failures.append((item.path, "已在目标目录内"))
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
        }
        return FFDropStackFlushResult(pairs: pairs, failures: failures)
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