import Foundation
import CoreFoundation
import AppKit
import QuartzCore

/// 单帧脏标记集合：一次提交按固定拓扑序执行，避免单次点击触发多轮舞台级联重排。
struct FFStageCommitFlags: OptionSet, Equatable {
    let rawValue: Int

    static let deckCards = FFStageCommitFlags(rawValue: 1 << 0)
    static let deckTakeover = FFStageCommitFlags(rawValue: 1 << 1)
    static let pillRail = FFStageCommitFlags(rawValue: 1 << 2)
    static let topBar = FFStageCommitFlags(rawValue: 1 << 3)
    static let dock = FFStageCommitFlags(rawValue: 1 << 4)
    static let newCardFocus = FFStageCommitFlags(rawValue: 1 << 5)

    static let all: FFStageCommitFlags = [.deckCards, .deckTakeover, .newCardFocus, .pillRail, .topBar, .dock]

    /// 固定拓扑序：卡片模型 → 舞台接管/换绑 → 顶栏药丸 → 顶栏几何 → 底坞。
    static let executionOrder: [FFStageCommitFlags] = [
        .deckCards, .newCardFocus, .deckTakeover, .pillRail, .topBar, .dock
    ]
}

/// Chromium `BeginMainFrame` 式单帧提交合批器（FFStageCommitCoalescer）。
///
/// 同一 RunLoop 周期内任意次 `schedule` 只合并成一个脏标记集合；
/// `beforeWaiting` 或显式 `flushNow()` 时按固定拓扑序提交一次。
@MainActor
final class FFStageCommitCoalescer {
    private var pendingFlags: FFStageCommitFlags = []
    private var isFlushing = false
    private(set) var commitCount: Int = 0
    private var observer: CFRunLoopObserver?
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: FFDisplayLinkProxy?
    private var usesDisplayLink = false
    private var isValid = true
    private let handler: (FFStageCommitFlags) -> Void

    init(handler: @escaping (FFStageCommitFlags) -> Void = { _ in }) {
        self.handler = handler
        let created = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault,
            CFRunLoopActivity.beforeWaiting.rawValue,
            true,
            0
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.flushNow()
            }
        }
        observer = created
        if let created {
            CFRunLoopAddObserver(CFRunLoopGetMain(), created, .commonModes)
        }
    }

    func schedule(_ flags: FFStageCommitFlags) {
        guard isValid, !flags.isEmpty else { return }
        pendingFlags.formUnion(flags)
        if usesDisplayLink, let displayLink {
            displayLink.isPaused = false
        } else {
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    /// W2-1：挂载到舞台宿主视图；空闲 isPaused=true 零唤醒，schedule 唤醒下一 VSync。
    func attach(to view: NSView) {
        guard isValid, !MainWindowController.isRunningTests, view.window != nil else { return }
        installDisplayLink(on: view)
    }

    /// 单测显式挂载入口（绕过测试宿主自动回退，用于验证 CADisplayLink 生命周期）。
    func attachForDisplayLinkTesting(to view: NSView) {
        guard isValid else { return }
        installDisplayLink(on: view)
    }

    private func installDisplayLink(on view: NSView) {
        guard #available(macOS 14.0, *) else { return }
        if displayLink != nil, usesDisplayLink { return }
        displayLink?.invalidate()
        displayLinkProxy?.owner = nil
        let proxy = FFDisplayLinkProxy()
        proxy.owner = self
        displayLinkProxy = proxy
        let link = view.displayLink(target: proxy, selector: #selector(FFDisplayLinkProxy.tick(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link
        usesDisplayLink = true
        // 单一触发源：CADisplayLink 挂载后移除重复的 RunLoop observer，避免双源竞态。
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = nil
        }
    }

    fileprivate func handleDisplayLink(_ link: CADisplayLink) {
        link.isPaused = true
        flushNow()
        if usesDisplayLink, pendingFlags.isEmpty { displayLink?.isPaused = true }
    }

    var displayLinkForTesting: CADisplayLink? { displayLink }
    var isUsingDisplayLinkForTesting: Bool { usesDisplayLink }
    var isDisplayLinkPausedForTesting: Bool { displayLink?.isPaused ?? true }

    /// 原子取走 pendingFlags 并清空；回调内再次 schedule 留待下一拍，绝不递归。
    func flushNow() {
        guard isValid, !isFlushing, !pendingFlags.isEmpty else { return }
        let flags = pendingFlags
        pendingFlags = []
        isFlushing = true
        commitCount += 1
        defer {
            isFlushing = false
            if usesDisplayLink, pendingFlags.isEmpty { displayLink?.isPaused = true }
        }
        for flag in FFStageCommitFlags.executionOrder where flags.contains(flag) {
            handler(flag)
        }
    }

    /// 安全移除 RunLoop observer；窗口关闭 / deinit 后不再接收任何提交。
    func invalidate() {
        guard isValid else { return }
        isValid = false
        pendingFlags = []
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy?.owner = nil
        displayLinkProxy = nil
        usesDisplayLink = false
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = nil
        }
    }

    deinit {
        displayLink?.invalidate()
        displayLinkProxy?.owner = nil
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
        }
    }
}

/// CADisplayLink 的 weak proxy：避免 link 强持有 coalescer 造成循环引用。
private final class FFDisplayLinkProxy: NSObject {
    weak var owner: FFStageCommitCoalescer?

    @objc func tick(_ link: CADisplayLink) {
        MainActor.assumeIsolated { owner?.handleDisplayLink(link) }
    }
}
