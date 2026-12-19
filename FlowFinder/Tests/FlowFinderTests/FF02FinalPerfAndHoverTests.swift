import AppKit
import XCTest
@testable import FlowFinder

/// 02 终局 · 8 项确定性回归（不使用 Thread.sleep，不改动任何既有测试）。
final class FF02FinalPerfAndHoverTests: XCTestCase {

    // MARK: 1. 浮签显隐判定与立即隐藏

    @MainActor
    func testPillHoverTipVisibilityAndImmediateHide() {
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: true, frameWidth: 24, naturalWidth: 120))
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: false, frameWidth: 59, naturalWidth: 100))
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: false, frameWidth: 99, naturalWidth: 100),
                      "Chrome TabHoverCard 语义：所有药丸状态均展示浮窗")
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: false, frameWidth: 100, naturalWidth: 100),
                      "标准未截断药丸同样必须展示浮窗")

        let panel = FFPillHoverTipPanel()
        let visible = NSRect(x: 0, y: 0, width: 1200, height: 800)
        panel.present(tip: "完整标题",
                      pillScreenRect: NSRect(x: 200, y: 680, width: 40, height: 24),
                      visibleFrame: visible,
                      windowFrame: NSRect(x: 100, y: 200, width: 800, height: 500))
        XCTAssertTrue(panel.isPresented)
        XCTAssertEqual(panel.tipText, "完整标题")
        panel.hideImmediately()
        XCTAssertFalse(panel.isPresented)

        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 600, height: 30),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = rail
        defer { window.close() }
        let title = "一个很长很长需要浮签完整显示的药丸标题"
        rail.update(pills: [FFPillSpec(id: "p1", title: title, isFocused: true, isVisibleCard: true)],
                    compact: true, dotDiameter: 24, dotGap: 5, showsAddButton: true)
        rail.layoutSubtreeIfNeeded()
        rail.setHoveredPillForTesting("p1")
        XCTAssertTrue(rail.isHoverTipVisibleForTesting)
        XCTAssertEqual(rail.hoverTipTextForTesting, title)
        rail.setHoveredPillForTesting(nil)
        XCTAssertFalse(rail.isHoverTipVisibleForTesting, "清空悬停必须立即收起浮签")
        rail.setHoveredPillForTesting("p1")
        XCTAssertTrue(rail.isHoverTipVisibleForTesting)
        rail.beginDragForTesting(pillID: "p1")
        XCTAssertFalse(rail.isHoverTipVisibleForTesting, "进入拖拽必须立即收起浮签")
    }

    // MARK: 2. 浮签屏幕几何夹紧

    func testPillHoverTipGeometryClampsToScreenAndWindow() {
        let visible = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let window = NSRect(x: 200, y: 300, width: 800, height: 450)
        let size = CGSize(width: 200, height: 26)

        let left = FFPillHoverTipRules.frame(
            pillScreenRect: NSRect(x: 200, y: 720, width: 40, height: 24),
            tipSize: size, visibleFrame: visible, windowFrame: window)
        XCTAssertGreaterThanOrEqual(left.minX, window.minX + 4)
        XCTAssertLessThanOrEqual(left.maxX, window.maxX - 4)
        XCTAssertEqual(left.maxY, 720 - 6, accuracy: 0.001, "浮签必须紧贴药丸正下方 6pt")

        let right = FFPillHoverTipRules.frame(
            pillScreenRect: NSRect(x: 960, y: 720, width: 40, height: 24),
            tipSize: size, visibleFrame: visible, windowFrame: window)
        XCTAssertGreaterThanOrEqual(right.minX, window.minX + 4)
        XCTAssertLessThanOrEqual(right.maxX, window.maxX - 4)
        XCTAssertEqual(right.maxY, 720 - 6, accuracy: 0.001)

        let wideWindow = NSRect(x: -100, y: 300, width: 1500, height: 450)
        let screenClamped = FFPillHoverTipRules.frame(
            pillScreenRect: NSRect(x: -80, y: 720, width: 40, height: 24),
            tipSize: size, visibleFrame: visible, windowFrame: wideWindow)
        XCTAssertGreaterThanOrEqual(screenClamped.minX, visible.minX + 4)
        XCTAssertLessThanOrEqual(screenClamped.maxX, visible.maxX - 4)
    }

    // MARK: 3. 顶栏签名去重

    @MainActor
    func testTopBarRenderSignatureDeduplicatesRefreshes() {
        let bar = FFGlobalTopBar()
        let left0 = bar.leftClusterRefreshCountForTesting
        let right0 = bar.rightClusterRefreshCountForTesting

        bar.setSidebarVisible(false)
        let left1 = bar.leftClusterRefreshCountForTesting
        XCTAssertEqual(left1, left0 + 1, "状态真正变化时左簇只更新一次")
        bar.setSidebarVisible(false)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, left1, "等值调用不得重复刷新")
        bar.setSidebarVisible(true)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, left1 + 1)

        let right1 = bar.rightClusterRefreshCountForTesting
        let frames = (left: NSRect(x: 0, y: 0, width: 400, height: 40),
                      right: NSRect(x: 400, y: 0, width: 400, height: 40))
        bar.update(paneFrames: frames, isSinglePane: false, activePane: .left, sidebarVisible: true)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, left1 + 1)
        XCTAssertEqual(bar.rightClusterRefreshCountForTesting, right1)
        bar.update(paneFrames: frames, isSinglePane: false, activePane: .left, sidebarVisible: true)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, left1 + 1)
        XCTAssertEqual(bar.rightClusterRefreshCountForTesting, right1)

        let rightBefore = bar.rightClusterRefreshCountForTesting
        bar.setSearchExpanded(true)
        XCTAssertEqual(bar.rightClusterRefreshCountForTesting, rightBefore + 1)
        bar.setSearchExpanded(true)
        XCTAssertEqual(bar.rightClusterRefreshCountForTesting, rightBefore + 1)

        let leftBefore = bar.leftClusterRefreshCountForTesting
        var descriptor = FFTopBarContextDescriptor()
        descriptor.showsNavigation = true
        descriptor.canGoBack = true
        bar.setContextDescriptor(descriptor)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, leftBefore + 1)
        bar.setContextDescriptor(descriptor)
        XCTAssertEqual(bar.leftClusterRefreshCountForTesting, leftBefore + 1)
        XCTAssertEqual(right0, 0)
    }

    // MARK: 4. 起始页缓存与异步回填

    @MainActor
    func testNewCardStartDataCacheDefaultsAndAsyncRefresh() async throws {
        let fixed = Date(timeIntervalSince1970: 1000)
        let cache = FFNewCardStartDataCache(clock: { fixed })
        let first = cache.initialFrame()
        XCTAssertEqual(first.commonPlaces.count, 4, "冷启动首帧必须是零 IO 的默认 4 项")
        XCTAssertEqual(first.commonPlaces.map(\.name), ["桌面", "下载", "文稿", "应用程序"])
        XCTAssertTrue(first.recents.isEmpty)
        XCTAssertTrue(cache.needsRefresh(now: fixed))

        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff02-start-cache-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let missing = temp.appendingPathComponent("missing").path
        let snapshot = await Task.detached(priority: .utility) {
            FFNewCardStartDataCache.loadFromDisk(rawRecents: [missing, temp.path],
                                                 now: fixed,
                                                 volumeURLs: [])
        }.value
        XCTAssertEqual(snapshot.recents, [temp.path], "失效最近访问必须剔除，存在项回填")
        XCTAssertGreaterThanOrEqual(snapshot.commonPlaces.count, 4)
        XCTAssertTrue(snapshot.commonPlaces.contains { $0.name == "应用程序" })
        cache.apply(snapshot, now: fixed)
        let second = cache.initialFrame(now: fixed)
        XCTAssertEqual(second.recents, [temp.path])
        XCTAssertEqual(second.commonPlaces, snapshot.commonPlaces)
        XCTAssertEqual(cache.refreshCount, 1)
        XCTAssertFalse(cache.needsRefresh(now: fixed.addingTimeInterval(10)))
        XCTAssertTrue(cache.needsRefresh(now: fixed.addingTimeInterval(16)))
    }

    // MARK: 5. 新建卡防级联与目标激活

    @MainActor
    func testConsecutiveNewCardsActivateTargetWithSingleHandoff() throws {
        FFDeckPresentationPolicy.setEnabled(true)
        let temp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff02-newcard-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.endDeckTakeover(); controller.close() }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: temp.path)
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.activatePane(.left)

        let handoff0 = controller.handOffPaneContainersCountForTesting
        let capture0 = controller.snapshotCaptureCountForTesting
        XCTAssertTrue(controller.openOrFocusNewCard())
        let first = try XCTUnwrap(controller.cardDeck.cards.filter { $0.kind == .newCard }.last?.id)
        XCTAssertEqual(controller.handOffPaneContainersCountForTesting - handoff0, 1,
                       "单次 + 最多 1 轮舞台换绑，不得级联")
        XCTAssertEqual(controller.snapshotCaptureCountForTesting, capture0,
                       "常规新建/激活刷新不得触发同步抓图")
        XCTAssertEqual(controller.cardDeck.focusedCardIDForQA, first)

        let handoff1 = controller.handOffPaneContainersCountForTesting
        XCTAssertTrue(controller.openOrFocusNewCard())
        let second = try XCTUnwrap(controller.cardDeck.cards.filter { $0.kind == .newCard }.last?.id)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(controller.cardDeck.focusedCardIDForQA, second, "目标新建卡必须正确激活")
        XCTAssertEqual(controller.handOffPaneContainersCountForTesting - handoff1, 1)
        XCTAssertEqual(controller.snapshotCaptureCountForTesting, capture0)
    }

    // MARK: 6. 热路径快照节流

    @MainActor
    func testHotPathSnapshotCaptureIsThrottled() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 60))
        let id = UUID()
        var calls = 0
        controller.snapshotCaptureHandlerForTesting = { _, capturedID, _ in
            XCTAssertEqual(capturedID, id)
            calls += 1
        }
        let t0 = Date(timeIntervalSince1970: 5000)
        XCTAssertTrue(controller.captureSnapshotIfNeeded(for: view, cardID: id, folderPath: nil, now: t0))
        XCTAssertFalse(controller.captureSnapshotIfNeeded(for: view, cardID: id, folderPath: nil,
                                                          now: t0.addingTimeInterval(0.2)))
        XCTAssertFalse(controller.captureSnapshotIfNeeded(for: view, cardID: id, folderPath: nil,
                                                          now: t0.addingTimeInterval(0.99)))
        XCTAssertEqual(calls, 1, "节流窗口内不得反复同步光栅化")
        XCTAssertEqual(controller.snapshotThrottleSkipsForTesting, 2)
        XCTAssertTrue(controller.captureSnapshotIfNeeded(for: view, cardID: id, folderPath: nil,
                                                         now: t0.addingTimeInterval(1.0)))
        XCTAssertEqual(calls, 2)
        controller.snapshotCaptureGate.markDirty(id)
        XCTAssertTrue(controller.captureSnapshotIfNeeded(for: view, cardID: id, folderPath: nil,
                                                         now: t0.addingTimeInterval(1.1)))
        XCTAssertEqual(calls, 3, "内容标脏后可立即重抓")
    }

    // MARK: 7. 合批去重与固定拓扑序

    @MainActor
    func testStageCommitCoalescerBatchesAndOrders() {
        var received: [FFStageCommitFlags] = []
        let coalescer = FFStageCommitCoalescer { received.append($0) }
        coalescer.schedule(.pillRail)
        coalescer.schedule(.deckCards)
        coalescer.schedule(.pillRail)
        coalescer.schedule(.topBar)
        XCTAssertEqual(coalescer.commitCount, 0)
        coalescer.flushNow()
        XCTAssertEqual(coalescer.commitCount, 1)
        XCTAssertEqual(received, [.deckCards, .pillRail, .topBar], "必须按固定拓扑序执行")
        coalescer.flushNow()
        XCTAssertEqual(coalescer.commitCount, 1)
        XCTAssertEqual(received.count, 3)

        var reentrant: FFStageCommitCoalescer!
        var order: [FFStageCommitFlags] = []
        reentrant = FFStageCommitCoalescer { flag in
            order.append(flag)
            if flag == .deckCards { reentrant.schedule(.dock) }
        }
        reentrant.schedule(.deckCards)
        reentrant.flushNow()
        XCTAssertEqual(order, [.deckCards], "回调内再次 schedule 不得递归提交")
        XCTAssertEqual(reentrant.commitCount, 1)
        reentrant.flushNow()
        XCTAssertEqual(order, [.deckCards, .dock])
        XCTAssertEqual(reentrant.commitCount, 2)
        reentrant.invalidate()
        reentrant.schedule(.pillRail)
        reentrant.flushNow()
        XCTAssertEqual(reentrant.commitCount, 2, "invalidate 后安全停止")
    }

    // MARK: 8. 看门狗阈值与统计

    func testHitchWatchdogThresholdAndStats() {
        let watchdog = FFMainThreadHitchWatchdog()
        watchdog.resetStatsForTesting()
        XCTAssertFalse(watchdog.evaluateTick(elapsedMs: 12, thresholdMs: 20))
        XCTAssertFalse(watchdog.evaluateTick(elapsedMs: 20, thresholdMs: 20))
        XCTAssertEqual(watchdog.currentStats.hitchCount, 0)
        XCTAssertTrue(watchdog.evaluateTick(elapsedMs: 20.5, thresholdMs: 20))
        XCTAssertTrue(watchdog.evaluateTick(elapsedMs: 48, thresholdMs: 20))
        XCTAssertFalse(watchdog.evaluateTick(elapsedMs: 8, thresholdMs: 20))
        let stats = watchdog.currentStats
        XCTAssertEqual(stats.hitchCount, 2)
        XCTAssertEqual(stats.maxHitchMs, 48, accuracy: 0.0001)
        XCTAssertEqual(stats.lastHitchMs, 48, accuracy: 0.0001)
    }
}
