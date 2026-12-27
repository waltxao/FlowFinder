import Foundation

/// Represents a mounted volume/drive
public struct VolumeInfo: Identifiable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let fsType: String
    public let totalSize: UInt64
    public let freeSize: UInt64
    public let usedSize: UInt64
    public let isRemovable: Bool
    public let isEjectable: Bool
    public let isWritable: Bool

    /// Initialize from FFI reference
    /// - Parameter ref: FFVolumeInfo structure from Rust core
    public init(from ref: FFVolumeInfo) {
        // 安全解包：Rust 侧字符串指针可能为 nil（例如卷信息查询失败时），
        // 强制解包会崩溃。退化为空字符串以保持结构体可构造性。
        self.name = ref.name.map { String(cString: $0) } ?? ""
        self.path = ref.path.map { String(cString: $0) } ?? ""
        self.fsType = ref.fs_type.map { String(cString: $0) } ?? ""
        self.totalSize = ref.total_size
        self.freeSize = ref.free_size
        self.usedSize = ref.used_size
        self.isRemovable = ref.is_removable
        self.isEjectable = ref.is_ejectable
        self.isWritable = ref.is_writable
        self.id = self.path
    }

    /// Convenience initializer with all fields
    public init(name: String, path: String, fsType: String, totalSize: UInt64,
                freeSize: UInt64, usedSize: UInt64, isRemovable: Bool,
                isEjectable: Bool, isWritable: Bool) {
        self.name = name
        self.path = path
        self.fsType = fsType
        self.totalSize = totalSize
        self.freeSize = freeSize
        self.usedSize = usedSize
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isWritable = isWritable
        self.id = path
    }

}

// MARK: - N00（2026-12-02）根卷显示名的唯一出口

/// 根卷 `/` 的显示名。
///
/// 此前仓里有 4 处各写各的：`SmartFolder.paneTitle` / `PaneTabSession.title` 硬编码
/// 「Macintosh HD」，`BreadcrumbBar.volumeName` 走 `.volumeNameKey`，`SidebarView` 走
/// `.volumeLocalizedNameKey` 还带一个 `!= currentLocalizedName` 的怪守卫。
/// 结果同一台机器上，卡片头写「Macintosh HD」、面包屑写「Iris」、侧栏又写别的。
///
/// `FileManager.default.displayName(atPath: "/")` 就是访达显示的那个名字（本机实测「Iris」），
/// 也是 Apple 文档里给 UI 用的正式 API；只读一次并缓存，卷重命名时由 `invalidate()` 失效。
enum FFVolumeDisplayName {

    private static let lock = NSLock()
    private static var cachedRoot: String?

    /// 根卷显示名。读不到（极罕见）时回退 `NSLocalizedString("Macintosh HD")` 语义的字面量。
    static var root: String {
        lock.lock()
        let hit = cachedRoot
        lock.unlock()
        if let hit { return hit }
        let resolved = FileManager.default.displayName(atPath: "/")
        let value = resolved.isEmpty ? fallbackRoot : resolved
        lock.lock()
        cachedRoot = value
        lock.unlock()
        return value
    }

    static let fallbackRoot = "Macintosh HD"

    /// 任意路径的显示名：`/` 走根卷名，`~/.Trash` 显示「废纸篓」，其余取末级目录名（与访达一致）。
    static func displayName(forPath path: String) -> String {
        if path == "/" { return root }
        let normalized = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if normalized == FFAliasHelper.trashPath || normalized.hasSuffix("/.Trash") {
            return FFNaming.trashDisplayName
        }
        let name = (normalized as NSString).lastPathComponent
        return name.isEmpty ? path : name
    }

    /// 卷挂载/卸载/重命名后调用（侧栏已有 `NSWorkspace` 通知，接在那里）。
    static func invalidate() {
        lock.lock()
        cachedRoot = nil
        lock.unlock()
    }

    static var cachedRootForTesting: String? {
        lock.lock()
        defer { lock.unlock() }
        return cachedRoot
    }
}

// MARK: - K02② 卷身份（拖放「同盘移动 / 跨盘复制」的唯一判定出口）

/// 判断两个路径是否在同一物理卷。
///
/// 为什么不用 `statfs` 的 `f_fsid`：实测同一 APFS 容器的不同挂载点取值不同
/// （`/` 是 16777235，`/Users` 是 16777231），于是「把文件从家目录拖到根目录」
/// 会被判成跨盘复制——访达的语义是移动。`URLResourceValues.volumeIdentifier`
/// 才真正标识同一个卷（SidebarView 的 Issue #3 容量汇总已踩过同一个坑）。
///
/// 原来 FileListView / FileGridView 各有一份 `isSameVolume`，两份都在主线程
/// 连打两次 `statfs`；这里收成一处并加路径→身份的缓存（拖放判定是低频操作，
/// 但大目录滚动时同一落点会被反复问）。
enum FFVolumeIdentity {

    /// 缓存上限：一次拖放最多问两条路径，256 条足够覆盖一个会话里的所有落点。
    static let cacheLimit = 256

    private static let lock = NSLock()
    private static var identities: [String: String] = [:]
    private static var order: [String] = []

    /// 路径所在卷的稳定身份串；读不到（路径不存在 / 卷已卸载）返回 nil。
    static func identity(atPath path: String) -> String? {
        guard !path.isEmpty else { return nil }
        lock.lock()
        let cached = identities[path]
        lock.unlock()
        if let cached { return cached }
        guard let resolved = resolveIdentity(atPath: path) else { return nil }
        store(resolved, for: path)
        return resolved
    }

    /// 无缓存的原始解析（`volumeIdentifierKey` 是系统真源）。
    static func resolveIdentity(atPath path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard let identifier = try? url.resourceValues(forKeys: [.volumeIdentifierKey])
            .volumeIdentifier else { return nil }
        return String(describing: identifier)
    }

    /// 两个路径是否同一卷。任一路径读不到身份时按「不同卷」处理（保守：复制不丢数据）。
    static func isSameVolume(_ lhs: String, _ rhs: String) -> Bool {
        guard let a = identity(atPath: lhs), let b = identity(atPath: rhs) else { return false }
        return a == b
    }

    /// 卷挂载/卸载后缓存必须失效（否则拔盘再插会沿用旧身份）。
    static func invalidateAll() {
        lock.lock()
        identities.removeAll()
        order.removeAll()
        lock.unlock()
    }

    static func forget(path: String) {
        lock.lock()
        identities[path] = nil
        order.removeAll { $0 == path }
        lock.unlock()
    }

    static var cachedCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return identities.count
    }

    private static func store(_ identity: String, for path: String) {
        lock.lock()
        if identities[path] == nil { order.append(path) }
        identities[path] = identity
        while order.count > cacheLimit {
            let victim = order.removeFirst()
            identities[victim] = nil
        }
        lock.unlock()
    }
}
