import AppKit

/// T09（Plan 07）· 列表视图「计算文件夹大小」的后台计算服务。
///
/// 三个硬约束（对应计划 T09 逐条）：
/// 1. **默认关闭**：开关关着时 `FileListView` 恒显示 `--`，一次计算请求都不发 —— 大目录
///    里递归统计十万个文件会让列表翻页直接卡死，这个代价不能默认付。
/// 2. **并发限流 2**：`DispatchSemaphore(value: 2)` + `.utility` 队列。同时开 8 条递归统计
///    会把磁盘 IO 队列打满，用户切目录时的 `contentsOfDirectory` 都要排队。
/// 3. **可取消**：按面板 token 记账，切目录 / 关开关 / 切面板时 `cancelAll` 一次性取消该面板
///    全部排队与运行中的任务，且每步枚举都检查 `isCancelled` 早退（不只是排队段取消）。
///
/// 缓存键带上目录 mtime：目录内容变了就重算，未变直接返回（切回同一目录是毫秒级）。
final class FFFolderSizeCalculator {

    static let shared = FFFolderSizeCalculator()

    /// 缓存条目：大小 + 目录 mtime（用于失效判定）。
    private struct CacheEntry {
        let size: UInt64
        let mtime: TimeInterval
    }

    /// 缓存上限：500 条简单 FIFO 淘汰（不做 LRU，够用且无额外 bookkeeping）。
    static let cacheLimit = 500

    private let lock = NSLock()
    private var cache: [String: CacheEntry] = [:]
    private var cacheOrder: [String] = []
    /// 队列显式串行 + 信号量限流：`.concurrent` 会让 `workItem.cancel()` 之后的
    /// 已入队块仍能启动（并发队列没有顺序保证），串行队列下取消语义才是确定的。
    private let queue = DispatchQueue(label: "ff.folderSize", qos: .utility)
    private let semaphore = DispatchSemaphore(value: 2)
    /// 面板 token → 该面板当前在途的 work item 列表。
    private var activeWork: [UUID: [DispatchWorkItem]] = [:]

    private init() {}

    // MARK: - 缓存

    /// 命中则返回缓存大小（同时校验目录 mtime 未变）。
    func cachedSize(for path: String, mtime: TimeInterval?) -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = cache[path] else { return nil }
        if let mtime, abs(entry.mtime - mtime) > 0.001 { return nil }
        return entry.size
    }

    /// 写入缓存（超过上限先淘汰最早一条）。
    func store(size: UInt64, for path: String, mtime: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        if cache[path] == nil {
            cacheOrder.append(path)
            while cacheOrder.count > Self.cacheLimit {
                let oldest = cacheOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[path] = CacheEntry(size: size, mtime: mtime)
    }

    /// 清空缓存（设置里关掉开关或测试用）。
    func clearCache() {
        lock.lock(); defer { lock.unlock() }
        cache.removeAll()
        cacheOrder.removeAll()
    }

    // MARK: - 计算

    /// 递归统计目录占用（含所有后代文件大小），完成后回主线程回调。
    ///
    /// 跳过 `.skipsPackageDescendants`：`.app` / `.bundle` 内部动辄上万个小文件，
    /// 统计它们对「这个目录多大」的答案是 0.1% 的噪声，却会拖慢十倍。
    func requestSize(for path: String,
                     mtime: TimeInterval?,
                     paneToken: UUID,
                     completion: @escaping (UInt64) -> Void) {
        if let cached = cachedSize(for: path, mtime: mtime) {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        var item: DispatchWorkItem?
        item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.semaphore.wait()
            defer {
                self.semaphore.signal()
                self.finish(item, paneToken: paneToken)
            }
            guard let item, !item.isCancelled else { return }
            let total = Self.directorySize(at: path, isCancelled: { item.isCancelled })
            guard !item.isCancelled else { return }
            let stamp: TimeInterval
            if let mtime {
                stamp = mtime
            } else {
                let url = URL(fileURLWithPath: path)
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                stamp = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            }
            self.store(size: total, for: path, mtime: stamp)
            DispatchQueue.main.async { completion(total) }
        }
        guard let item else { return }
        lock.lock()
        activeWork[paneToken, default: []].append(item)
        lock.unlock()
        queue.async(execute: item)
    }

    /// 取消该面板全部在途 / 排队中的计算（切目录、切面板、关开关时调用）。
    func cancelAll(for paneToken: UUID) {
        lock.lock()
        let items = activeWork.removeValue(forKey: paneToken) ?? []
        lock.unlock()
        items.forEach { $0.cancel() }
    }

    private func finish(_ item: DispatchWorkItem?, paneToken: UUID) {
        guard let item else { return }
        lock.lock(); defer { lock.unlock() }
        activeWork[paneToken]?.removeAll { $0 === item }
        if activeWork[paneToken]?.isEmpty == true { activeWork.removeValue(forKey: paneToken) }
    }

    // MARK: - 纯计算

    /// 纯递归统计（可取消）。抽成 static 是为了单测能直接调，不经过队列与信号量。
    /// - Parameter isCancelled: 每次枚举前调用；返回 true 立刻早退（不再继续遍历）。
    static func directorySize(at path: String,
                              isCancelled: () -> Bool = { false }) -> UInt64 {
        var total: UInt64 = 0
        let url = URL(fileURLWithPath: path)
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .totalFileAllocatedSizeKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }) else { return 0 }
        for case let fileURL as URL in enumerator {
            if isCancelled() { return total }
            guard let values = try? fileURL.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey, .totalFileAllocatedSizeKey]),
                values.isRegularFile == true else { continue }
            // 优先用 allocatedSize（与 Finder「占用空间」一致），取不到再退回逻辑大小。
            if let allocated = values.totalFileAllocatedSize, allocated > 0 {
                total += UInt64(allocated)
            } else if let size = values.fileSize, size > 0 {
                total += UInt64(size)
            }
        }
        return total
    }

    /// 显示文案：`--` / `1.2 MB` 这类（与列表大小列同源格式化）。
    static func displayText(for bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}