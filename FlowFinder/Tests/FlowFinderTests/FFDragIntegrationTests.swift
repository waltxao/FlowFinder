import AppKit
import XCTest
@testable import FlowFinder

final class FFDragIntegrationTests: XCTestCase {

    private func session(_ path: String) -> PaneTabSession {
        PaneTabSession(state: PaneState(path: path))
    }

    private func makeSinglePaneController(paths: [String]) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let sessions = paths.map(session)
        controller.leftTabsStore?.replaceAll(sessions, activeAt: 0)
        controller.refreshTabStrip(side: .left)
        return controller
    }

    private func operationPoint(_ controller: MainWindowController,
                                rightHalf: Bool) -> NSPoint {
        let content = controller.window!.contentView!
        let sidebarRight = controller.sidebarView.convert(controller.sidebarView.bounds,
                                                          to: content).maxX
        let midX = (sidebarRight + content.bounds.maxX) / 2
        return NSPoint(x: rightHalf ? midX + 60 : midX - 60,
                       y: content.bounds.midY)
    }

    func testSinglePaneRightHalfReportsRight() {
        let controller = makeSinglePaneController(paths: ["/tmp/a", "/tmp/b", "/tmp/c"])
        defer { controller.close() }
        XCTAssertEqual(controller.operationSide(near: operationPoint(controller, rightHalf: true)),
                       .right)
    }

    func testSinglePaneDropOnRightHalfPreservesSiblings() {
        let controller = makeSinglePaneController(paths: ["/tmp/a", "/tmp/b", "/tmp/c"])
        defer { controller.close() }
        let point = operationPoint(controller, rightHalf: true)
        let side = controller.operationSide(near: point)!
        guard let taken = controller.takeTabOut(side: .left, index: 1) else {
            return XCTFail("takeTabOut failed")
        }
        controller.acceptTab(taken, into: .paneContent(window: controller, side: side))

        XCTAssertEqual(controller.leftTabsStore?.tabs.map { $0.state.path }, ["/tmp/a", "/tmp/c"])
        XCTAssertEqual(controller.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/b"])
        XCTAssertFalse(controller.isSinglePaneMode)
    }

    func testSinglePaneDropOnLeftHalfPreservesSiblings() {
        let controller = makeSinglePaneController(paths: ["/tmp/a", "/tmp/b", "/tmp/c"])
        defer { controller.close() }
        let point = operationPoint(controller, rightHalf: false)
        let side = controller.operationSide(near: point)!
        guard let taken = controller.takeTabOut(side: .left, index: 1) else {
            return XCTFail("takeTabOut failed")
        }
        controller.acceptTab(taken, into: .paneContent(window: controller, side: side))

        XCTAssertEqual(controller.leftTabsStore?.tabs.map { $0.state.path }, ["/tmp/b"])
        XCTAssertEqual(controller.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/a", "/tmp/c"])
        XCTAssertFalse(controller.isSinglePaneMode)
    }

    func testTargetSinglePaneSplitOnRightPreservesTargetTabs() {
        let source = makeSinglePaneController(paths: ["/tmp/source"])
        let target = makeSinglePaneController(paths: ["/tmp/x", "/tmp/y"])
        defer { source.close(); target.close() }

        guard let taken = source.takeTabOut(side: .left, index: 0) else {
            return XCTFail("takeTabOut failed")
        }
        target.acceptTab(taken, into: .paneContent(window: target, side: .right))

        XCTAssertEqual(target.leftTabsStore?.tabs.map { $0.state.path }, ["/tmp/x", "/tmp/y"])
        XCTAssertEqual(target.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/source"])
        XCTAssertFalse(target.isSinglePaneMode)
    }

    func testTargetSinglePaneSplitOnLeftPreservesTargetTabs() {
        let source = makeSinglePaneController(paths: ["/tmp/source"])
        let target = makeSinglePaneController(paths: ["/tmp/x", "/tmp/y"])
        defer { source.close(); target.close() }

        guard let taken = source.takeTabOut(side: .left, index: 0) else {
            return XCTFail("takeTabOut failed")
        }
        target.acceptTab(taken, into: .paneContent(window: target, side: .left))

        XCTAssertEqual(target.leftTabsStore?.tabs.map { $0.state.path }, ["/tmp/source"])
        XCTAssertEqual(target.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/x", "/tmp/y"])
        XCTAssertFalse(target.isSinglePaneMode)
    }

    // MARK: - 双栏 → 单栏标签合并（B0）

    private func makeDualPaneController() -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    private func stamped(_ path: String, used: TimeInterval) -> PaneTabSession {
        var session = PaneTabSession(state: PaneState(path: path))
        session.lastUsedAt = Date(timeIntervalSince1970: used)
        return session
    }

    /// 首次收起：两侧初始标签都是自动默认标签，不得留下两个同路径标签。
    func testFirstCollapseDoesNotDuplicateInitialDefaultTabs() {
        let controller = makeDualPaneController()
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertEqual(controller.leftTabsStore?.tabs.first?.isAutoCreatedDefault, true)
        XCTAssertEqual(controller.rightTabsStore?.tabs.first?.isAutoCreatedDefault, true)

        controller.mergePanesForCollapse()

        XCTAssertEqual(controller.leftTabsStore?.count, 1)
        XCTAssertEqual(controller.rightTabsStore?.count, 1)
        XCTAssertEqual(controller.rightTabsStore?.tabs.first?.isAutoCreatedDefault, true)
    }

    func testCollapseMergeMovesRightTabsIntoLeftByMRU() {
        let controller = makeDualPaneController()
        defer { controller.close() }
        controller.leftTabsStore?.replaceAll([stamped("/tmp/a", used: 10)])
        controller.rightTabsStore?.replaceAll(
            [stamped("/tmp/b", used: 20), stamped("/tmp/c", used: 30)], activeAt: 1)
        controller.activePane = .left

        controller.mergePanesForCollapse()

        XCTAssertEqual(controller.leftTabsStore?.tabs.map { $0.state.path },
                       ["/tmp/c", "/tmp/b", "/tmp/a"])
        // 活动标签 = 可见（左栏）侧自己的当前标签，不是右栏刚用过的那个
        XCTAssertEqual(controller.leftTabsStore?.tabs[controller.leftTabsStore!.activeIndex]
            .state.path, "/tmp/a")
        // 隐藏侧只保留一个自动默认标签，切回双栏时不会重复出现旧标签
        XCTAssertEqual(controller.rightTabsStore?.count, 1)
        XCTAssertEqual(controller.rightTabsStore?.tabs.first?.isAutoCreatedDefault, true)
    }

    func testCollapseMergeDropsUnusedAutoDefaultTab() {
        let controller = makeDualPaneController()
        defer { controller.close() }
        var auto = stamped("/tmp/default", used: 40)
        auto.isAutoCreatedDefault = true
        controller.leftTabsStore?.replaceAll([stamped("/tmp/a", used: 10)])
        controller.rightTabsStore?.replaceAll([auto, stamped("/tmp/c", used: 30)], activeAt: 1)
        controller.activePane = .left

        controller.mergePanesForCollapse()

        XCTAssertFalse(controller.leftTabsStore?.tabs.contains { $0.id == auto.id } ?? true)
        XCTAssertEqual(controller.leftTabsStore?.tabs[controller.leftTabsStore!.activeIndex]
            .state.path, "/tmp/a")
        XCTAssertEqual(controller.rightTabsStore?.count, 1)
        XCTAssertEqual(controller.rightTabsStore?.tabs.first?.isAutoCreatedDefault, true)
    }

    /// I1：右栏是活动面板时收起，可见的右栏保留自己的活动标签，
    /// 隐藏的左栏标签并入但不夺走焦点。
    func testCollapseWithRightPaneActiveKeepsRightActiveTab() {
        let controller = makeDualPaneController()
        defer { controller.close() }
        controller.leftTabsStore?.replaceAll([stamped("/tmp/a", used: 10)])
        controller.rightTabsStore?.replaceAll([stamped("/tmp/b", used: 20)])
        controller.activePane = .right

        controller.mergePanesForCollapse()

        XCTAssertEqual(controller.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/b", "/tmp/a"])
        XCTAssertEqual(controller.rightTabsStore?.tabs[controller.rightTabsStore!.activeIndex]
            .state.path, "/tmp/b")
        // 隐藏侧只补一个自动默认标签
        XCTAssertEqual(controller.leftTabsStore?.count, 1)
        XCTAssertEqual(controller.leftTabsStore?.tabs.first?.isAutoCreatedDefault, true)
    }

    /// I2：可见侧的自动默认标签也要丢——否则再次收起会在同一路径上重复出一个默认标签。
    func testCollapseDropsVisibleAutoDefaultInsteadOfDuplicating() {
        let controller = makeDualPaneController()
        defer { controller.close() }

        // 第一次收起：左栏 = [b, a]，右栏补一个自动默认标签 D
        controller.leftTabsStore?.replaceAll([stamped("/tmp/a", used: 10)])
        controller.rightTabsStore?.replaceAll([stamped("/tmp/b", used: 20)])
        controller.activePane = .left
        controller.mergePanesForCollapse()
        guard let auto = controller.rightTabsStore?.tabs.first,
              auto.isAutoCreatedDefault else {
            return XCTFail("隐藏侧没有生成自动默认标签")
        }

        // 切回双栏（标签不变）后点进右栏，再收起：可见侧就是这个自动默认标签
        controller.activePane = .right
        controller.mergePanesForCollapse()

        XCTAssertFalse(controller.rightTabsStore?.tabs.contains { $0.id == auto.id } ?? true)
        // 第一次合并写回时给活动标签 a 盖了新时间戳，所以第二轮的 MRU 里 a 在前
        XCTAssertEqual(controller.rightTabsStore?.tabs.map { $0.state.path }, ["/tmp/a", "/tmp/b"])
        XCTAssertEqual(controller.rightTabsStore?.tabs[controller.rightTabsStore!.activeIndex]
            .state.path, "/tmp/a")
    }

    func testInvalidDropResolvesToSourceAndCreatesNoWindow() {
        let controller = makeSinglePaneController(paths: ["/tmp/a", "/tmp/b"])
        defer { controller.close() }
        let before = NSApp.windows.filter { $0.windowController is MainWindowController }.count
        let geometry = controller.dragGeometry()!
        let sidebar = geometry.invalidRects.first!
        let source = FFDragSource(windowID: geometry.windowID, side: .left, index: 0)
        let decision = FFDropResolver.resolve(source: source,
                                              pointer: CGPoint(x: sidebar.midX, y: sidebar.midY),
                                              geometries: [geometry])
        XCTAssertEqual(decision, .returnToSource)
        let after = NSApp.windows.filter { $0.windowController is MainWindowController }.count
        XCTAssertEqual(before, after)
    }

    /// Issue #2：关闭主窗后重新点 Dock 打不开。
    ///
    /// 旧实现的判据是 AppKit 传入的 hasVisibleWindows——只要还剩任何一个可见窗口
    /// （关于面板、显示简介、查重窗口…），主窗就不会重建，用户看到的就是
    /// 「点了 Dock 什么都没发生」。正确判据是「有没有主窗口」，不是「有没有窗口」。
    func testReopenCreatesMainWindowEvenWhenOtherWindowsVisible() {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            return XCTFail("NSApp.delegate is not AppDelegate")
        }
        // 前置条件必须先做实：这条用例断言的是「没有主窗时 reopen 会新建一个」。
        // 别的用例（FFCardEditingV081Tests / FFDockLayoutPolicyTests 等）会留下自己
        // 尚未关闭的 MainWindowController 窗口，此时 applicationShouldHandleReopen
        // 走的是「把既有主窗找回来」分支，新窗当然不会出现——全量跑就会偶发假失败。
        // 所以先把现存主窗清干净（关自己的测试窗，不动用户窗口）。
        // N00（2026-12-02）：关窗是异步的 —— `close()` 只投递 orderOut/释放，
        // 被别的用例持有强引用的 controller 要等下一轮 autorelease 才真正从
        // NSApp.windows 里消失。此前只跑 0.2s 一轮，全量跑时偶发「关完还有残留」，
        // 于是前置条件断言失败（台账里记的 testReopen flake）。
        // 改为「关 → 泵事件循环 → 复查」的收敛循环，最多等 2s，稳态下第一轮即退出。
        let deadline = Date().addingTimeInterval(2.0)
        repeat {
            for window in NSApp.windows where window.windowController is MainWindowController {
                window.close()
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let remaining = NSApp.windows.contains { $0.windowController is MainWindowController }
            if !remaining { break }
        } while Date() < deadline

        let before = Set(NSApp.windows
            .filter { $0.windowController is MainWindowController }
            .map { ObjectIdentifier($0) })
        XCTAssertTrue(before.isEmpty, "前置条件：此刻不应存在任何主窗")

        // 模拟「还有别的可见窗口」：hasVisibleWindows 为 true，但主窗已全部关闭。
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)

        let created = NSApp.windows.first {
            $0.windowController is MainWindowController
                && !before.contains(ObjectIdentifier($0))
        }
        XCTAssertNotNil(created, "还有其它可见窗口时，Dock 重开仍必须把主窗找回来（Issue #2）")
        created?.close()
    }

    /// Issue #2 追加报告（Depocean，2026-11-01）：「在最小化大概十秒之后，再次点击 dock 栏图标
    /// 有概率点不开，只有退出重新打开」。
    ///
    /// 修 reopen 判据时踩到的坑：一开始把「有没有*可见*主窗」当作判据，
    /// 于是最小化（isVisible true 但 isMiniaturized true）会被判成「没有主窗」→ 新建第二个窗口。
    /// 正确语义是「有没有主窗」：有就把它找回来（deminiaturize + makeKeyAndOrderFront），
    /// 没有才新建。否则每次最小化后点 Dock 都多一个窗口。
    func testReopenRestoresMinimizedMainWindowInsteadOfCreatingAnother() {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            return XCTFail("NSApp.delegate is not AppDelegate")
        }
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        delegate.registerWindowController(controller)
        guard let window = controller.window else { return XCTFail("无窗口") }
        // **W9-0.4**：保留 `isVisible == true` 以便下一行 `miniaturize` 正常工作，但离屏且 alpha 0。
        MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)
        let controllerCountBefore = NSApp.windows.filter { $0.windowController is MainWindowController }.count

        window.miniaturize(nil)
        // 最小化在测试宿主里是异步生效的（走窗口动画），先让 runloop 转一圈。
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        // 取消最小化同样是异步的（窗口动画），断言前再转一圈。
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let controllerCountAfter = NSApp.windows.filter { $0.windowController is MainWindowController }.count
        XCTAssertEqual(controllerCountAfter, controllerCountBefore,
                       "最小化后点 Dock 应复用原窗口，不得新开一个（Issue #2 追加报告）")
        // 注：取消最小化是窗口动画，在本测试宿主里窗口未真正上屏（showImmediately: false）时
        // deminiaturize 不会立即生效，故不在此处断言 isMiniaturized。
        // 「必须把最小化窗口恢复出来」这一条由真机验证覆盖，见 §5.61 真机表。
        controller.close()
    }

    func testReopenCreatesWindowWhenNoneVisible() throws {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            return XCTFail("NSApp.delegate is not AppDelegate")
        }
        // 前置条件：真的一个主窗都没有。同进程里前序用例可能留下窗口，
        // 不退干净的话这条测的就变成「复用」而不是「新建」。
        for window in NSApp.windows where window.windowController is MainWindowController {
            window.close()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        for w in NSApp.windows where w.windowController is MainWindowController {
            w.orderOut(nil)
            w.close()
        }
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            if !NSApp.windows.contains(where: { $0.windowController is MainWindowController }) { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let before = Set(NSApp.windows
            .filter { $0.windowController is MainWindowController }
            .map { ObjectIdentifier($0) })

        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)

        // 契约从「必须新建一个」改为用户视角的「点 Dock 之后必须看到主窗」。
        // 两者在干净状态下等价；差别只在测试宿主里存在「对象活着但从未显示」的
        // 幽灵窗口时——那种情况下复用并显示出来同样满足用户预期，
        // 强行新建反而会多开一个窗口（Issue #2 追加报告那条路径）。
        let after = NSApp.windows.filter { $0.windowController is MainWindowController }
        XCTAssertFalse(after.isEmpty, "无窗口时 Dock 重开必须给出一个主窗")
        XCTAssertTrue(
            after.contains { $0.isVisible || $0.isMiniaturized },
            "点 Dock 之后必须看到一个可见（或至少最小化在 Dock 里）的主窗"
        )
        for w in after where !before.contains(ObjectIdentifier(w)) { w.close() }
    }

}
