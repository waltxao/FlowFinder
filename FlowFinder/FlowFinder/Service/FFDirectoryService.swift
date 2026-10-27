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
        // 单个子项的元数据读失败（权限被收回、加载中消失等）不拖垮整个列表：
        // 降级为「仅名称」条目并记日志，其余条目照常返回。
        return children.map { child in
            let name = child.lastPathComponent
            // 路径用「入参目录 + 文件名」拼装，而不是 `child.path`：
            // URL 会把 /tmp、/var 等符号链接标准化为 /private/...，既改变列表里显示的
            // 路径（选中恢复/重命名按字符串比较会失配），又会让 /tmp 下的普通文件被
            // 系统路径过滤误伤。旧 ff_list_dir 用 Path::join(dir_path, name)，口径一致。
            let childPath = (path as NSString).appendingPathComponent(name)
            do {
                let v = try child.resourceValues(forKeys: keySet)
                let isDirectory = v.isDirectory ?? false
                let isSymlink = v.isSymbolicLink ?? false
                return FileEntry(
                    path: childPath,
                    name: name,
                    isDirectory: isDirectory,
                    isFile: v.isRegularFile ?? false,
                    isSymlink: isSymlink,
                    isHidden: v.isHidden ?? false,
                    isSystemProtected: Self.isSystemProtectedPath(childPath),
                    // 与 Rust 同口径：只有普通文件报告字节数；目录和符号链接一律 0
                    //（symlink 若报告链接长度/目标大小，会让「按大小排序」与 Rust 结果不一致）
                    size: (isSymlink || !(v.isRegularFile ?? false)) ? 0 : UInt64(v.fileSize ?? 0),
                    modificationDate: v.contentModificationDate ?? .distantPast,
                    creationDate: v.creationDate ?? .distantPast,
                    tags: [])
            } catch {
                FFDebug.log("[DIR] 元数据读取失败，降级为仅名称条目 path=\(childPath) error=\(error.localizedDescription)")
                return FileEntry(
                    path: childPath,
                    name: name,
                    isDirectory: false,
                    isFile: false,
                    isSymlink: false,
                    isHidden: name.hasPrefix("."),
                    isSystemProtected: Self.isSystemProtectedPath(childPath),
                    size: 0,
                    modificationDate: .distantPast,
                    creationDate: .distantPast,
                    tags: [])
            }
        }
    }

    /// 与 `rust-core/src/core/utils.rs::is_system_protected_path` 保持同一口径：
    /// 仅这 7 个路径前缀，不看 `isSystemImmutable`（那是 schg/uchg 标志位，
    /// 对 `/System`、`/usr`、`/bin` 实测均为 false，与旧 FFI 行为不一致）。
    /// 非 private：测试按 Rust 原表逐条钉住这 7 个前缀。
    static func isSystemProtectedPath(_ path: String) -> Bool {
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
        .fileSizeKey, .contentModificationDateKey, .creationDateKey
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

/// UI 层目录读取超时（I1）。
///
/// 有界窗口里的 syscall 可能永久挂起（断网 SMB / 失联挂载），取消只能让调用方
/// 脱身，挂起的那次枚举仍占着一个窗口。这里在 **UI 层** 做可取消的 race：
/// 超时后 `cancelAll()` 取消枚举任务，调用方落 `CoreBridgeError.directoryListTimeout`。
///
/// 注意：race 只保证 UI 不再无限 loading；被阻塞的 syscall 仍会占住 service 的
/// 一个窗口直到返回。该「4 槽位楔死」问题按裁决留给 B1/B2。
enum FFDirectoryTimeout {
    /// 返回第一个完成的操作结果/错误；超时则抛
    /// `CoreBridgeError.directoryListTimeout("目录读取超时")`。
    static func race(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> [FileEntry]
    ) async throws -> [FileEntry] {
        try await withThrowingTaskGroup(of: [FileEntry].self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                throw CoreBridgeError.directoryListTimeout("目录读取超时")
            }
            // 退出时取消另一端：成功时分掉计时器，超时/取消时打断枚举任务
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw CancellationError()
            }
            return first
        }
    }
}

/// 目录枚举错误的用户可读文案（I2）。
///
/// 直接上屏 `error.localizedDescription` 会丢掉 errno：`FFErrorText` 认不出 EACCES，
/// 「打开系统设置」按钮消失；纯中文串又会短路 `FFErrorText` 的下一步说明。
/// 因此按 CocoaError code 生成带 `os error N` 的中文文案，保持与 FFI 时代同一口径。
enum FFDirectoryErrorText {
    static func message(for error: Error, path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let folder = last.isEmpty ? path : last
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileReadNoPermissionError:   // 257 / EACCES
                return "无法打开「\(folder)」：没有访问权限（Permission denied，os error 13）。请在「系统设置 › 隐私与安全性 › 文件和文件夹」中允许 FlowFinder 访问，然后点「重试」。"
            case NSFileNoSuchFileError:         // 260 / ENOENT
                return "找不到「\(folder)」：它可能已被移动、重命名或删除（No such file or directory，os error 2）。点「重试」，或返回上级目录。"
            default:
                break
            }
        }
        return "无法读取「\(folder)」：\(ns.localizedDescription)。点「重试」再试一次。"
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
