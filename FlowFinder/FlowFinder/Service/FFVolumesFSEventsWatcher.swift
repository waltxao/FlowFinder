import Foundation
import CoreServices

/// `/Volumes` 级别的 FSEvents 监听（B3 Task 10 / 控制器裁定 R9）。
///
/// 背景：进程级 watcher 只监听 `NSHomeDirectory()`，用户项目卷位于 `/Volumes/...`
/// 时，Finder 侧的外部标签改名不会产生任何 `.fileSystemDidChange`，B3 Task 9 的
/// 外部同步因此对非主目录卷失效。Rust 侧 watcher 是单例且不提供多根监听，故这里
/// 用自包含的 `FSEventStreamCreate` 补一个同语义 watcher，不改 Rust。
///
/// 语义与 CoreBridge 版本对齐：
/// - `FileEvents`（逐路径）+ 0.3s 延迟批处理；
/// - 事件在私有串行队列上回调，调用方负责切回主线程；
/// - 只是「投递路径」，缓存失效/标签同步/面板刷新仍由现有
///   `.fileSystemDidChange` 接收方处理。
///
/// TCC：可移除卷的访问权限可能未授予（未点过系统授权弹窗时），此时 FSEvents
/// 可能只返回根级事件或完全不返回；本类不做权限探测、不代用户点击授权。
final class FFVolumesFSEventsWatcher {
    static let shared = FFVolumesFSEventsWatcher()

    /// 事件投递队列：FSEventStream 的 dispatch queue 与 start/stop 的状态读写都在这条
    /// 串行队列上，回调期间不需要加锁。
    private let queue = DispatchQueue(label: "com.flowfinder.fsevents.volumes")

    private var stream: FSEventStreamRef?
    private var handler: ((String) -> Void)?
    private var root: String?
    private(set) var lastError: String?

    var isRunning: Bool {
        queue.sync { stream != nil }
    }

    var watchedRoot: String? {
        queue.sync { root }
    }

    /// 启动监听。`root` 不存在时直接返回 false（`/Volumes` 在正常 macOS 上总是存在，
    /// 但沙箱/受限环境可能不可见）。
    ///
    /// - Parameters:
    ///   - root: 监听根，默认 `/Volumes`
    ///   - handler: 事件回调（在 `queue` 上触发，路径已通过 `FFVolumeWatchPolicy` 过滤）
    /// - Returns: 是否进入 running 状态
    @discardableResult
    func start(root rootPath: String = FFVolumeWatchPolicy.defaultVolumeRoot,
               handler: @escaping (String) -> Void) -> Bool {
        let normalized = FFVolumeWatchPolicy.normalizedRoot(rootPath)
        guard !normalized.isEmpty,
              FileManager.default.fileExists(atPath: normalized) else {
            lastError = "watch root does not exist: \(rootPath)"
            return false
        }

        var started = false
        queue.sync {
            stopLocked()
            self.root = normalized
            self.handler = handler

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)
            let created = FSEventStreamCreate(
                kCFAllocatorDefault,
                ffVolumesFSEventsCallback,
                &context,
                [normalized] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.3,
                flags
            )
            guard let created else {
                self.root = nil
                self.handler = nil
                self.lastError = "FSEventStreamCreate failed for \(normalized)"
                return
            }

            FSEventStreamSetDispatchQueue(created, queue)
            if FSEventStreamStart(created) {
                self.stream = created
                self.lastError = nil
                started = true
            } else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                self.root = nil
                self.handler = nil
                self.lastError = "FSEventStreamStart failed for \(normalized)"
            }
        }
        return started
    }

    /// 停止监听（幂等）。
    func stop() {
        queue.sync { stopLocked() }
    }

    /// 必须在 `queue` 上调用。FSEventStreamStop/Invalidate/Release 返回后不会再有回调，
    /// 随后才能清空 handler 与 stream。
    private func stopLocked() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
        handler = nil
    }

    /// 由 FSEvents 回调进入（`queue` 上）：过滤监听根之外/根自身的路径后投递。
    fileprivate func deliver(_ path: String) {
        guard let root, FFVolumeWatchPolicy.shouldAccept(path: path, root: root) else { return }
        handler?(path)
    }

    deinit {
        stop()
    }
}

/// 文件系统回调（C 函数指针）。不用 `UseCFTypes`，`eventPaths` 是 `char **`。
private let ffVolumesFSEventsCallback: FSEventStreamCallback = {
    _, info, numEvents, eventPaths, _, _ in
    guard let info, numEvents > 0 else { return }
    let watcher = Unmanaged<FFVolumesFSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
    let paths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
    for index in 0..<Int(numEvents) {
        guard let cPath = paths[index] else { continue }
        watcher.deliver(String(cString: cPath))
    }
}

/// `/Volumes` 监听路径判定（纯函数，可单测）。
enum FFVolumeWatchPolicy {
    static let defaultVolumeRoot = "/Volumes"

    /// 去掉末尾 `/`（根 `/` 原样保留），让 `/Volumes/` 与 `/Volumes` 同口径。
    static func normalizedRoot(_ path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    /// 路径是否属于监听根：根自身或其子孙（按路径段匹配，`/Volumes2` 不算 `/Volumes`）。
    static func shouldAccept(path: String, root: String) -> Bool {
        let candidate = normalizedRoot(path)
        let base = normalizedRoot(root)
        guard candidate.hasPrefix("/"), !base.isEmpty, base.hasPrefix("/"), base != "/" else {
            return false
        }
        return candidate == base || candidate.hasPrefix(base + "/")
    }

    /// 多根去重：根嵌套时只保留较短的父根（与顺序无关；事件去重由
    /// `FFPathDeliveryDeduplicator` 兜底）。
    static func deduplicatedRoots(_ roots: [String]) -> [String] {
        let normalized = roots.map(normalizedRoot).filter { !$0.isEmpty }
        var result: [String] = []
        for root in normalized where !result.contains(root) {
            let coveredByAnother = normalized.contains { other in
                other != root && shouldAccept(path: root, root: other)
            }
            if !coveredByAnother { result.append(root) }
        }
        return result
    }
}

/// 跨 watcher 的路径投递去重：主目录 watcher（Rust）与 `/Volumes` watcher 并行时，
/// 同一路径可能在极短时间内被两边各投递一次。这里按「路径 + 时间窗」丢弃重复，
/// 让 `.fileSystemDidChange` 的观察者每轮只处理一次同一路径。
final class FFPathDeliveryDeduplicator {
    private var lastDelivered: [String: TimeInterval] = [:]
    private let lock = NSLock()
    private let window: TimeInterval

    /// - Parameter window: 同一路径在该时间窗内只投递一次，默认 0.5s（大于 FSEvents
    ///   0.3s 批处理间隔与窗口 0.3s 合帧周期，足以吸收双 watcher 重复）。
    init(window: TimeInterval = 0.5) {
        self.window = window
    }

    /// - Returns: true 表示应投递；false 表示窗口内已投递过同一路径。
    func accept(path: String, now: TimeInterval = Date.timeIntervalSinceReferenceDate) -> Bool {
        let key = FFVolumeWatchPolicy.normalizedRoot(path)
        guard !key.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        if let last = lastDelivered[key], now - last < window {
            return false
        }
        // 长期运行防无界增长：超阈值时先清掉已过期项。
        if lastDelivered.count > 4096 {
            lastDelivered = lastDelivered.filter { now - $0.value < window }
        }
        lastDelivered[key] = now
        return true
    }

    func reset() {
        lock.lock()
        lastDelivered.removeAll()
        lock.unlock()
    }
}
