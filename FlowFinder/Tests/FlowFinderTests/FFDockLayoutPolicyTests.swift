import XCTest

@testable import FlowFinder

final class FFDockLayoutPolicyTests: XCTestCase {
    func testSinglePaneDockUsesSpecSizes() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: true, paneWidth: 584, tier: .collapsed)
        XCTAssertEqual(layout.pillWidth, 340)
        XCTAssertEqual(layout.pillHeight, 54)
        XCTAssertEqual(layout.cardWidth, 568)
        XCTAssertEqual(layout.previewSize, 96)
        XCTAssertEqual(layout.previewSizeLarge, 110)
        XCTAssertEqual(layout.actionSize, 36)
        XCTAssertEqual(layout.handleSize, 54)
        XCTAssertEqual(layout.visibleActions, 4)
        XCTAssertFalse(layout.actionsBottomRow)
        XCTAssertFalse(layout.actionsInsideCard)
        XCTAssertEqual(layout.cardWidth,
                       FFDockLayoutPolicy.preferredWidth(isSinglePane: true, tier: .expanded))
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidth(isSinglePane: true, tier: .expanded), 568)
    }

    func testDualPaneDockUsesCompactSizes() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: false, paneWidth: 426, tier: .expanded)
        XCTAssertEqual(layout.pillWidth, 180)
        XCTAssertEqual(layout.pillHeight, 44)
        XCTAssertEqual(layout.cardWidth, 402)
        XCTAssertEqual(layout.previewSize, 50)
        XCTAssertEqual(layout.previewSizeLarge, 90)
        XCTAssertEqual(layout.actionSize, 30)
        XCTAssertEqual(layout.handleSize, 44)
        XCTAssertTrue(layout.actionsInsideCard)
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidth(isSinglePane: false, tier: .expanded), 402)
    }

    func testNarrowPaneMovesActionsToBottomRowAndKeepsTwo() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: false, paneWidth: 379, tier: .collapsed)
        XCTAssertTrue(layout.actionsBottomRow)
        XCTAssertEqual(layout.visibleActions, 2)
    }

    func testFixedWidthTrailingMath() {
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 600, preferredWidth: 340), -252)
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 600, preferredWidth: 568), -24)
        // 容器太窄时夹到两侧 8pt 留白
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 400, preferredWidth: 568), -8)
    }

    /// v0.8.1 Task 2.1：R3 宽度不再是第二套数值，必须委托 FFDockLayoutContract
    /// （2026-11-06 红灯根因就是两套数值混写）。
    func testR3WidthDelegatesToDockContract() {
        // G02：折叠态也是 w − 16（✦ 已进底坞槽位，右侧不再留 40pt 缝）。
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidthR3(containerWidth: 300, isExpanded: false), 284)
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidthR3(containerWidth: 100, isExpanded: false),
                       FFDockLayoutContract.collapsedMinWidth)
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidthR3(containerWidth: 800, isExpanded: true), 784)
        XCTAssertEqual(FFDockLayoutPolicy.preferredWidthR3(containerWidth: 300, isExpanded: false),
                       FFDockLayoutContract.preferredWidthR3(containerWidth: 300, isExpanded: false))
    }

    func testThresholdIsInclusive() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: true, paneWidth: 380, tier: .collapsed)
        XCTAssertFalse(layout.actionsBottomRow)
        XCTAssertEqual(layout.visibleActions, 4)
    }
}

final class FFDockVisibilityTests: XCTestCase {
    private func makeController(single: Bool = false) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: single,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    /// R1/T3：底坞显隐的判据从「是否焦点」改成「这一侧的活动标签是不是文件」。
    ///
    /// 旧口径的后果：点右侧工具卡时，左侧文件卡（非焦点）与右侧工具卡（非文件）
    /// 同时被隐藏，整窗口底部空白。现在非焦点的文件卡照样保留底坞，只轻度降权。
    func testDockShowsForEveryFilePaneNotOnlyFocusedOne() {
        let controller = makeController()
        defer { controller.close() }
        controller.activatePane(.left)

        XCTAssertFalse(controller.leftDetailsBarForTesting?.isHidden ?? true)
        XCTAssertFalse(controller.leftToolsHost.isHidden)
        XCTAssertFalse(controller.rightDetailsBarForTesting?.isHidden ?? true,
                       "右卡也是文件卡：非焦点同样保留 40pt 底坞")
        XCTAssertFalse(controller.rightToolsHost.isHidden)
        XCTAssertEqual(controller.leftDetailsBarForTesting?.alphaValue ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(controller.rightDetailsBarForTesting?.alphaValue ?? 0, 0.88, accuracy: 0.001,
                       "非焦点一侧只做轻度降权")

        controller.activatePane(.right)
        XCTAssertFalse(controller.leftDetailsBarForTesting?.isHidden ?? true)
        XCTAssertFalse(controller.leftToolsHost.isHidden)
        XCTAssertFalse(controller.rightDetailsBarForTesting?.isHidden ?? true)
        XCTAssertFalse(controller.rightToolsHost.isHidden)
        XCTAssertEqual(controller.rightDetailsBarForTesting?.alphaValue ?? 0, 1.0, accuracy: 0.001)
    }

    /// v0.8.1 Task 2.1：底坞高度固定 40pt，单/双栏不再分档（只缩拉手与动作钮）。
    func testDualAndSinglePaneShareCollapsedDockHeight40() {
        let dual = makeController(single: false)
        defer { dual.close() }
        dual.applyDockCompactMode()
        XCTAssertEqual(dual.leftDetailsBarForTesting?.currentHeight,
                       FFDockLayoutContract.collapsedHeight)

        let single = makeController(single: true)
        defer { single.close() }
        single.applyDockCompactMode()
        XCTAssertEqual(single.leftDetailsBarForTesting?.currentHeight,
                       FFDockLayoutContract.collapsedHeight)
    }

    func testToolTabHidesItsPaneDock() {
        let controller = makeController()
        defer { controller.close() }
        controller.activatePane(.left)
        guard let store = controller.leftTabsStore else { return XCTFail("缺少标签") }
        var tool = PaneTabSession(state: PaneState())
        tool.content = .tool(.settings)
        store.replaceAll([tool], activeIndex: 0)
        controller.applyActiveTabContent(side: .left)

        XCTAssertTrue(controller.leftDetailsBarForTesting?.isHidden ?? false)
        XCTAssertTrue(controller.leftToolsHost.isHidden)
        FFSettingsToolPage.shared.detach()
    }
}
