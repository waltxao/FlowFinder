import Foundation

/// 目录枚举的阻塞实现抽象，供测试注入慢/计数实现。
///
/// 实现方在后台线程被调用，可以安全执行阻塞的 `FileManager` / syscall。
protocol FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry]
}

/// 基于 `FileManager` 的实现：`contentsOfDirectory` 一次性预取资源键，
/// 随后逐条读 `resourceValues` 时命中预取缓存，不再逐项 stat。
struct FFFileManagerListing: FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let children = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [])
        let keySet = Set(keys)
        return try children.map { child in
            let v = try child.resourceValues(forKeys: keySet)
            let isDirectory = v.isDirectory ?? false
            // 路径用「入参目录 + 文件名」拼装，而不是 `child.path`：
            // URL 会把 /tmp、/var 等符号链接标准化为 /private/...，既改变列表里显示的
            // 路径（选中恢复/重命名按字符串比较会失配），又会让 /tmp 下的普通文件被
            // 系统路径过滤误伤。旧 ff_list_dir 用 Path::join(dir_path, name)，口径一致。
            let childPath = (path as NSString).appendingPathComponent(child.lastPathComponent)
            return FileEntry(
                path: childPath,
                name: child.lastPathComponent,
                isDirectory: isDirectory,
                isFile: v.isRegularFile ?? false,
                isSymlink: v.isSymbolicLink ?? false,
                isHidden: v.isHidden ?? false,
                isSystemProtected: Self.isSystemProtectedPath(childPath)
                    || (v.isSystemImmutable ?? false),
                // 与旧 ff_list_dir 一致：目录不报告字节数（排序时按 0 处理）
                size: isDirectory ? 0 : UInt64(v.fileSize ?? 0),
                modificationDate: v.contentModificationDate ?? .distantPast,
                creationDate: v.creationDate ?? .distantPast,
                tags: [])
        }
    }

    /// 与 `rust-core/src/core/utils.rs::is_system_protected_path` 保持同一口径。
    ///
    /// 仅用 `isSystemImmutable` 不够：那是文件不可变标志位（schg/uchg），
    /// 对 `/System`、`/usr`、`/bin` 等路径实测均为 false，会让「显示系统文件」
    /// 关闭时重新冒出系统路径，属于旧 FFI 路径没有的行为变化。
    private static func isSystemProtectedPath(_ path: String) -> Bool {
        path.hasPrefix("/System/") || path.hasPrefix("/usr/") ||
        path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") ||
        path.hasPrefix("/etc/") || path.hasPrefix("/var/") ||
        path.hasPrefix("/private/")
    }
}

/// 有界并发、可取消的目录枚举服务。
///
/// 取代 `CoreBridge.listDirectory` 的信号量 + 全局队列热路径：
/// - 固定窗口（默认 4）的 `OperationQueue`，慢目录最多占满窗口，不会无界堆积线程；
/// - 调用方 Task 取消时立即以 `CancellationError` 恢复调用方，阻塞中的一次
///   枚举继续跑完但结果被结构性丢弃（`FFListingBox` 只接受首个结果）；
/// - 取消后队列仍可继续服务后续枚举。
///
/// `@unchecked Sendable`：实例只在初始化时写入 `queue`/`listing`/`keys`，
/// 之后只读；`OperationQueue` 本身线程安全，`list` 可被多个 Task 并发调用。
final class FFDirectoryService: @unchecked Sendable {
    static let shared = FFDirectoryService()

    private let queue: OperationQueue
    private let listing: FFDirectoryListing
    private let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey,
        .isSystemImmutableKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey
    ]

    init(listing: FFDirectoryListing = FFFileManagerListing(), maxConcurrent: Int = 4) {
        self.listing = listing
        let q = OperationQueue()
        q.name = "com.flowfinder.directory"
        q.maxConcurrentOperationCount = maxConcurrent
        q.qualityOfService = .userInitiated
        self.queue = q
    }

    func list(path: String) async throws -> [FileEntry] {
        try Task.checkCancellation()
        let box = FFListingBox()
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak operation] in
            if operation?.isCancelled == true {
                box.finish(.failure(CancellationError()))
                return
            }
            box.finish(Result { try self.listing.list(path: path, keys: self.keys) })
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.install(cont)
                queue.addOperation(operation)
            }
        } onCancel: {
            operation.cancel()
            box.finish(.failure(CancellationError()))
        }
    }
}

/// 一次性结果盒：把「Operation 已完成」与「continuation 已安装」两个可能
/// 先后到达的事件收敛到同一把锁下，保证恰好恢复一次。
private final class FFListingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<[FileEntry], Error>?
    private var continuation: CheckedContinuation<[FileEntry], Error>?

    func install(_ cont: CheckedContinuation<[FileEntry], Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            cont.resume(with: result)
            return
        }
        continuation = cont
        lock.unlock()
    }

    func finish(_ newResult: Result<[FileEntry], Error>) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = newResult
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: newResult)
    }
}
