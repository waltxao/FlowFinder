import Foundation
import Darwin

/// 目录枚举的阻塞实现抽象，供测试注入慢/计数实现。
///
/// 实现方在后台线程被调用，可以安全执行阻塞的 `FileManager` / syscall。
protocol FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry]
}

/// 本地卷直接读取文件元数据，远程卷或卷类型不明时保留 Foundation 的批量预取。
struct FFFileManagerListing: FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        if (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true {
            return try listLocal(path: path)
        }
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

    /// 仅用于本地卷。按原路径拼接名称，避免把 /tmp 改成 /private/tmp。
    /// 不跟随 symlink，也不在网络卷上逐个发起 lstat 请求。
    private func listLocal(path: String) throws -> [FileEntry] {
        let names = try FileManager.default.contentsOfDirectory(atPath: path)
        let prefix = path.hasSuffix("/") ? path : path + "/"
        let protected = Self.isSystemProtectedPath(prefix)
        return names.map { name in
            let child = prefix + name
            var info = stat()
            let available = child.withCString { Darwin.lstat($0, &info) } == 0
            if !available {
                FFDebug.log("[DIR] 元数据读取失败，降级为仅名称条目 path=\(child)")
            }
            let kind = available ? info.st_mode & mode_t(S_IFMT) : 0
            let regular = kind == mode_t(S_IFREG)
            let hidden = name.hasPrefix(".") || (available && info.st_flags & UInt32(UF_HIDDEN) != 0)
            return FileEntry(
                path: child, name: name,
                isDirectory: kind == mode_t(S_IFDIR), isFile: regular,
                isSymlink: kind == mode_t(S_IFLNK), isHidden: hidden,
                isSystemProtected: protected,
                size: regular ? UInt64(clamping: info.st_size) : 0,
                modificationDate: available ? Self.date(info.st_mtimespec) : .distantPast,
                creationDate: available ? Self.date(info.st_birthtimespec) : .distantPast,
                tags: [])
        }
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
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

/// 超时后的可读性探测（第一百一十九轮）。
///
/// 为什么需要它：读取超时（`PaneViewModel.defaultDirectoryTimeout`，当前 30s）是
/// 「不知道发生了什么」的中性结论 —— TCC 未授权、
/// iCloud 首次同步、网络卷卡死都会落在这里。旧实现一律当超时上屏，
/// `isPermission` 因此为 false，「打开系统设置」按钮不出现，
/// 用户看到一个只能反复点「重新加载」的死路。
///
/// 做法：用 open(2) 试开目录。这个调用**立刻返回**（不枚举内容），
/// 未授权时返回 EACCES(13)/EPERM(1)，网络卷卡死时不会伪装成 EACCES。
/// 因此它只把「明确的权限拒绝」挑出来，其余情况仍按超时处理。
enum FFDirectoryPermissionProbe {
    /// 探测自身的硬上界（秒）。
    ///
    /// 为什么必须有上界：`open(2)` 在 TCC 有待应答对话框时会**一直阻塞**。
    /// 探测一旦无界，`FFDirectoryFailureText.message(for:path:)` 就永远算不出文案，
    /// 面板会永久停在「正在加载…」——超时兜底形同不存在（真机 sample 实测：
    /// 右栏 Desktop 加载 3 分钟以上没有任何错误态，栈里 4 条线程卡在 open）。
    /// 有界之后探不到就退回中性超时文案，用户至少能看到「重试」入口。
    static let probeTimeout: TimeInterval = 0.35

    /// 目录是否明确因缺少访问权限而打不开（有界版本）。
    /// - 返回 true：open 报 EACCES(13) / EPERM(1)，判定为权限问题。
    /// - 返回 false：能打开、错误是 ENOENT/EIO 等其它 errno，**或探测本身超时**
    ///   （超时不等于没权限，交给中性超时文案，不越权解释）。
    static func isPermissionDenied(path: String) -> Bool {
        boundedIsPermissionDenied(path: path, timeout: probeTimeout)
    }

    /// 带硬上界的探测：永不无限等待。超时返回 false。
    static func boundedIsPermissionDenied(path: String, timeout: TimeInterval) -> Bool {
        let box = FFProbeResultBox()
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.set(rawIsPermissionDenied(path: path))
            sem.signal()
        }
        if sem.wait(timeout: .now() + max(0, timeout)) == .timedOut { return false }
        return box.value
    }

    /// 有界可读性探测（`open(2)` 即时返回，不枚举内容）。
    ///
    /// 与 `boundedIsPermissionDenied` 同一套上界：TCC 有待应答对话框时 `open(2)`
    /// 会一直阻塞，无界复查会让调用方永远拿不到结论（真机实测：启动权限门
    /// `FFPermissionGate.requestAccess` 的复查卡死 → `completion` 永不回调 →
    /// 界面永不构建，只剩 5 行日志、主线程空转）。超时按「不可读」返回，
    /// 但调用方必须把「超时」与「明确拒绝」区分开（超时 ≠ 没权限）。
    static func boundedIsReadable(path: String, timeout: TimeInterval) -> Bool {
        let box = FFProbeResultBox()
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.set(!rawIsPermissionDenied(path: path))
            sem.signal()
        }
        if sem.wait(timeout: .now() + max(0, timeout)) == .timedOut { return false }
        return box.value
    }

    /// 无上界的原始探测。只允许被 `boundedIsPermissionDenied` 在工作线程上调用——
    /// 直接调用会让调用方在 TCC 待应答时无限阻塞。
    static func rawIsPermissionDenied(path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd >= 0 {
            close(fd)
            return false
        }
        let code = errno
        return code == EACCES || code == EPERM
    }
}

/// 测试与内部共用入口：只暴露「有界探测」这一条语义（无界版本不外露）。
enum FFPermissionProbeBounded {
    static func isPermissionDenied(path: String, timeout: TimeInterval) -> Bool {
        FFDirectoryPermissionProbe.boundedIsPermissionDenied(path: path, timeout: timeout)
    }
}

// MARK: - K02① 枚举前的权限预探（TCC 受限目录不再傻等 30s）

/// 枚举前的权限预判结果。
enum FFPermissionVerdict: Equatable {
    /// 明确被拒（open(2) 返回 EACCES / EPERM）—— 不必发起枚举，直接落权限文案。
    case denied
    /// 明确可读 —— 正常枚举，走完整超时。
    case readable
    /// 探针自身被挂住（典型：TCC 权限对话框正在等用户点）—— 缩短超时并优先给权限指引。
    case unknown
}

/// K02①：目录枚举前的有界权限预探。
///
/// 真机缺陷（1201 计划 K02①）：Desktop / Documents 这类 TCC 管辖目录在没有授权时，
/// 枚举会一直挂在 syscall 上，用户看到的是「目录读取超时」要等满 30 秒。
/// 实测（/tmp/ff_tcc_probe.swift）权限拒绝本身在 open(2) 上毫秒级返回 errno 13，
/// 所以「先探一次再决定要不要枚举」成本只有 0.1–0.4ms，却能省掉整段等待。
///
/// 三级结论：denied → 立刻权限文案；readable → 正常枚举；unknown（探针被挂住，
/// 说明 TCC 对话框正在等应答）→ 把超时压到 `tccSuspectTimeout`，不让用户等 30 秒。
enum FFDirectoryPermissionPreflight {
    /// 单次预探的有界等待上限（与 FFDirectoryPermissionProbe.probeTimeout 同量级）。
    static let probeTimeout: TimeInterval = 0.35
    /// 预探被挂住时使用的缩短超时。
    static let tccSuspectTimeout: TimeInterval = 3.0
    /// 结论缓存上限（避免反复 open(2)；一次导航一条）。
    static let cacheLimit = 256

    private static let lock = NSLock()
    private static var verdicts: [String: FFPermissionVerdict] = [:]
    private static var order: [String] = []

    /// 纯函数式核心：在后台线程跑一次 raw open(2) 探测，最多等 `timeout`。
    static func boundedVerdict(path: String, timeout: TimeInterval = probeTimeout) -> FFPermissionVerdict {
        if timeout <= 0 { return .unknown }
        let box = FFProbeResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.set(FFDirectoryPermissionProbe.rawIsPermissionDenied(path: path))
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else { return .unknown }
        return box.value ? .denied : .readable
    }

    /// 异步包装：调用方（MainActor 上的导航）不会因为预探而阻塞。
    static func verdict(path: String, timeout: TimeInterval = probeTimeout) async -> FFPermissionVerdict {
        if let cached = cachedVerdict(path: path) { return cached }
        let fresh = await withCheckedContinuation { (cont: CheckedContinuation<FFPermissionVerdict, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: boundedVerdict(path: path, timeout: timeout))
            }
        }
        store(fresh, for: path)
        return fresh
    }

    static func cachedVerdict(path: String) -> FFPermissionVerdict? {
        lock.lock()
        defer { lock.unlock() }
        return verdicts[path]
    }

    static func store(_ verdict: FFPermissionVerdict, for path: String) {
        // unknown 不入缓存：TCC 应答后同一路径可能立刻变可读，缓存住会一直误判。
        guard verdict != .unknown else { return }
        lock.lock()
        if verdicts[path] == nil { order.append(path) }
        verdicts[path] = verdict
        while order.count > cacheLimit {
            let victim = order.removeFirst()
            verdicts[victim] = nil
        }
        lock.unlock()
    }

    /// 用户点了「打开系统设置」并授权后调用，让下一次枚举重新探测。
    static func forget(path: String) {
        lock.lock()
        verdicts[path] = nil
        order.removeAll { $0 == path }
        lock.unlock()
    }

    static func forgetAll() {
        lock.lock()
        verdicts.removeAll()
        order.removeAll()
        lock.unlock()
    }

    static var cachedCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return verdicts.count
    }
}

/// K02①：枚举前判定为权限拒绝时的错误载体。
/// 单独成类型（不塞进 CoreBridgeError）是为了不改动既有 error 的穷尽 switch。
enum FFDirectoryAccessError: Error, Equatable {
    case permissionDenied(String)
}

/// 探测结果的一次性传递盒（跨队列写、单次读，锁保护）。
private final class FFProbeResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    func set(_ value: Bool) {
        lock.lock(); stored = value; lock.unlock()
    }
    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return stored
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
                // 第一百四十九轮：按钮名不再写死。错误态全屏只有一个操作钮，
                // 权限态是「打开系统设置」、其它态是「重新加载」（descriptor.nextStepTitle），
                // 文案里点名「重试」会让用户去找一个不存在的按钮（真机实测）。
                return permissionMessage(path: path)
            case NSFileNoSuchFileError:         // 260 / ENOENT
                return "找不到「\(folder)」：它可能已被移动、重命名或删除（No such file or directory，os error 2）。点下面的按钮重新读一次，或返回上级目录。"
            default:
                break
            }
        }
        // 系统原文（可能是英文，也可能是「未能打开文件“桌面”。」这种机器翻译腔）
        // 只作为诊断信息拼在中文事实之后，由 FFErrorText 统一降级到 detail 末行。
        return "无法读取「\(folder)」：\(ns.localizedDescription)点下面的按钮再试一次。"
    }

    /// 超时文案（第一百一十九轮）。
    ///
    /// 超时本身不说明原因，所以先做一次可读性探测：
    /// - 探测到 EACCES/EPERM → 生成带 os error 13 的权限文案，
    ///   经 `FFErrorText` 后 `isPermission` 为 true，「打开系统设置」按钮出现；
    /// - 否则保持中性超时串（三种可能同时摆出来），不轻易断言没权限。
    static func timeoutMessage(path: String) -> String {
        if FFDirectoryPermissionProbe.isPermissionDenied(path: path) {
            return permissionMessage(path: path)
        }
        return "目录读取超时"
    }

    /// 权限拒绝的唯一文案出口（K02①：预探命中与超时后探测命中必须字字相同）。
    static func permissionMessage(path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let folder = last.isEmpty ? path : last
        return "无法打开「\(folder)」：没有访问权限（Permission denied，os error 13）。请在「系统设置 › 隐私与安全性 › 文件和文件夹」中允许 FlowFinder 访问，然后点下面的按钮。"
    }

    /// K02① 收口：预探结论是「探针自己被挂住」（TCC 对话框正在等应答）时的文案。
    ///
    /// 真机缺陷（0.8.1-26120201，Desktop 未授权首启）：预探 .unknown → 超时压到 3s →
    /// 枚举超时 → 超时后那次探测同样被 TCC 挂住返回 false → 落中性的「目录读取超时」，
    /// 经 FFErrorText 后 isPermission 为 false，于是栏内**只剩「重新加载」**，
    /// 而「打开系统设置」这条唯一能自救的路被藏掉了。
    ///
    /// 这里不断言「一定没权限」（探针确实没拿到 errno 13），但把结论收敛到权限态：
    /// 文案必须含 permission denied 关键词，FFErrorText 才会给 isPermission = true。
    static func permissionSuspectedMessage(path: String) -> String {
        let last = (path as NSString).lastPathComponent
        let folder = last.isEmpty ? path : last
        return "无法打开「\(folder)」：macOS 还没有回应文件访问授权（Permission denied，os error 13）。请在「系统设置 › 隐私与安全性 › 文件和文件夹」中允许 FlowFinder 访问，然后点下面的按钮重新读取。"
    }
}

/// 枚举失败 → 上屏文案的唯一判定点（第一百一十九轮）。
///
/// 收敛到一处的原因：PaneState 的 catch 分支里做三元判断，改错了单测看不见
/// （反证实测：把接线退回旧行为，5 条单测仍全绿）。这里把「超时 / 其它」两个
/// 分支放进同一个纯函数，PanelState 只做一次调用，分支逻辑全部可测。
enum FFDirectoryFailureText {
    /// - 超时（`CoreBridgeError.directoryListTimeout`）：先探测权限，再决定口径。
    /// - 其它错误：按 CocoaError / errno 生成带下一步的中文。
    /// - `permissionSuspect`：调用方的权限预探结论是 `.unknown`（探针自己被挂住 =
    ///   TCC 对话框正在等应答）。此时超时不是「读不完」，而是「还没拿到授权」，
    ///   必须落到权限态，否则栏内只剩「重新加载」、「打开系统设置」被藏掉。
    static func message(for error: Error, path: String,
                        permissionSuspect: Bool = false) -> String {
        // K02①：预探命中权限拒绝 —— 文案与「超时后探测命中」必须字字相同。
        if let access = error as? FFDirectoryAccessError, case .permissionDenied = access {
            return FFDirectoryErrorText.permissionMessage(path: path)
        }
        if let bridge = error as? CoreBridgeError, case .directoryListTimeout = bridge {
            // 预探挂住时不再做第二次探测：那一次同样会被 TCC 挂住并返回 false。
            if permissionSuspect {
                return FFDirectoryErrorText.permissionSuspectedMessage(path: path)
            }
            return FFDirectoryErrorText.timeoutMessage(path: path)
        }
        return FFDirectoryErrorText.message(for: error, path: path)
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
