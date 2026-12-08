import Foundation

/// Plan 10A · T4：全应用磁盘可用空间的唯一出口（≤ 90 行硬上限）。
///
/// 三处曾各写一套：侧栏 statfs.f_bavail、底坞 FileAttributeKey.systemFreeSize、
/// 新建卡 volumeAvailableCapacityForImportantUsageKey。同一块盘于是有三个数
/// （f_bavail 不含可清除空间，systemFreeSize 是严格空闲），同屏并存即读作数据错乱。
/// 系统真源只有一个：volumeAvailableCapacityForImportantUsage（Finder 显示的就是它）。
///
/// 纪律：① IO 只在后台队列（失联 SMB 卷上 resourceValues 会阻塞数秒），调用方负责
/// 把读取放到后台；② 按 volumeIdentifier 做 5 秒缓存，同一物理卷的多个挂载点共享
/// 一条读数（侧栏 / 底坞 / 新建卡因此拿到同一个数，不会差出 0.1 GB）。
enum FFDiskSpaceProvider {

    /// 读数快照（available = 可用，total = 卷总量，单位字节）。
    struct Snapshot: Equatable {
        let available: Int64
        let total: Int64

        /// 侧栏口径：「可用 24.3 GB / 245 GB」。
        var capacityText: String {
            guard total > 0 else { return "" }
            let free = FFDiskSpaceProvider.text(available, precise: true)
            return "可用 \(free) / \(FFDiskSpaceProvider.text(total, precise: false))"
        }
        /// 底坞口径：「24.3 GB 可用」。
        var availableSuffixText: String { "\(FFDiskSpaceProvider.text(available, precise: true)) 可用" }
    }

    /// 缓存有效期（秒）：拖大文件进来读数会跳，但不必每帧问内核。
    static let cacheLifetime: TimeInterval = 5

    private struct Entry { let snapshot: Snapshot; let storedAt: Date }
    private static let lock = NSLock()
    private static var entries: [String: Entry] = [:]

    /// 三处 UI 的唯一入口：命中新鲜缓存就用缓存，否则读一次并写回缓存。
    /// 调用方必须保证在后台队列调用（本方法会做同步 IO）。
    static func current(forPath path: String) -> Snapshot? {
        guard !path.isEmpty, let identity = FFVolumeIdentity.identity(atPath: path) else {
            return read(path: path)
        }
        lock.lock()
        let cached = entries[identity]
        let fresh = cached.map { Date().timeIntervalSince($0.storedAt) < cacheLifetime } ?? false
        lock.unlock()
        if fresh, let cached { return cached.snapshot }
        guard let value = read(path: path) else { return cached?.snapshot }
        lock.lock()
        entries[identity] = Entry(snapshot: value, storedAt: Date())
        lock.unlock()
        return value
    }

    /// 真实读数（volumeAvailableCapacityForImportantUsage 是系统真源）。
    static func read(path: String) -> Snapshot? {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let available = values.volumeAvailableCapacityForImportantUsage ?? 0
        let total = Int64(values.volumeTotalCapacity ?? 0)
        guard available > 0 || total > 0 else { return nil }
        return Snapshot(available: available, total: total)
    }

    /// 卷挂载/卸载后清缓存（否则拔盘再插会沿用旧读数）。
    static func invalidateAll() { lock.lock(); entries.removeAll(); lock.unlock() }

    /// 测试钩子：当前缓存条目数。
    static var cachedCountForTesting: Int { lock.lock(); defer { lock.unlock() }; return entries.count }

    /// 字节文案唯一格式化出口：precise 保留一位小数，否则取整；< 1 GB 仍给 MB。
    static func text(_ bytes: Int64, precise: Bool) -> String {
        guard bytes > 0 else { return "0 GB" }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1000 { return String(format: precise ? "%.1f TB" : "%.0f TB", gb / 1000.0) }
        if gb >= 1 { return String(format: precise ? "%.1f GB" : "%.0f GB", gb) }
        return String(format: "%.0f MB", Double(bytes) / 1_000_000.0)
    }
}