import Foundation
import os

/// 主线程卡顿累计统计（纯数据，供确定性单测读取）。
struct FFHitchStats: Equatable {
    var hitchCount: Int = 0
    var maxHitchMs: Double = 0
    var lastHitchMs: Double = 0
}

/// Debug 主线程卡顿看门狗（Chromium `DroppedFrameCounter` 式开发期哨兵）。
/// Release 下 start/stop 为空实现，零线程、零定时器、零开销。
final class FFMainThreadHitchWatchdog {
    static let shared = FFMainThreadHitchWatchdog()

    private let lock = NSLock()
    private var stats = FFHitchStats()

    init() {}

    var currentStats: FFHitchStats {
        lock.lock(); defer { lock.unlock() }
        return stats
    }

    func resetStatsForTesting() {
        lock.lock(); defer { lock.unlock() }
        stats = FFHitchStats()
    }

    /// 纯逻辑判定：`<= thresholdMs` 不计卡顿，`> thresholdMs` 递增次数并刷新峰值/末次。
    @discardableResult
    func evaluateTick(elapsedMs: Double, thresholdMs: Double) -> Bool {
        guard elapsedMs > thresholdMs else { return false }
        lock.lock(); defer { lock.unlock() }
        stats.hitchCount += 1
        stats.lastHitchMs = elapsedMs
        stats.maxHitchMs = max(stats.maxHitchMs, elapsedMs)
        return true
    }

    #if DEBUG
    private var timer: DispatchSourceTimer?
    private var isRunning = false
    private let logger = Logger(subsystem: "com.flowfinder.perf", category: "HitchWatchdog")

    /// 后台高优定时向主队列投递轻量探针；响应延迟超过阈值时输出结构化告警。
    func start(thresholdMs: Double = 20.0, pollIntervalMs: Int = 16) {
        guard !isRunning else { return }
        isRunning = true
        let interval = max(1, pollIntervalMs)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(interval), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            let sent = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async {
                guard let self else { return }
                let received = DispatchTime.now().uptimeNanoseconds
                let elapsedMs = Double(received &- sent) / 1_000_000.0
                if self.evaluateTick(elapsedMs: elapsedMs, thresholdMs: thresholdMs) {
                    let snapshot = self.currentStats
                    self.logger.warning("main-thread hitch elapsedMs=\(elapsedMs, privacy: .public) count=\(snapshot.hitchCount, privacy: .public) maxMs=\(snapshot.maxHitchMs, privacy: .public) lastMs=\(snapshot.lastHitchMs, privacy: .public)")
                }
            }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.cancel()
        timer = nil
    }
    #else
    func start(thresholdMs: Double = 20.0, pollIntervalMs: Int = 16) {}
    func stop() {}
    #endif
}
