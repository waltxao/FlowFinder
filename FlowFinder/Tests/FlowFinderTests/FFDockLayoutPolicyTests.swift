import XCTest

@testable import FlowFinder

final class FFDockLayoutPolicyTests: XCTestCase {
    func testSinglePaneDockUsesSpecSizes() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: true, paneWidth: 584, isExpanded: false)
        XCTAssertEqual(layout.pillWidth, 300)
        XCTAssertEqual(layout.pillHeight, 54)
        XCTAssertEqual(layout.cardWidth, 552)
        XCTAssertEqual(layout.previewSize, 60)
        XCTAssertEqual(layout.previewSizeLarge, 110)
        XCTAssertEqual(layout.actionSize, 36)
        XCTAssertEqual(layout.handleSize, 54)
        XCTAssertEqual(layout.visibleActions, 4)
        XCTAssertFalse(layout.actionsBottomRow)
        XCTAssertFalse(layout.actionsInsideCard)
    }

    func testDualPaneDockUsesCompactSizes() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: false, paneWidth: 426, isExpanded: true)
        XCTAssertEqual(layout.pillWidth, 180)
        XCTAssertEqual(layout.pillHeight, 44)
        XCTAssertEqual(layout.cardWidth, 402)
        XCTAssertEqual(layout.previewSize, 50)
        XCTAssertEqual(layout.previewSizeLarge, 90)
        XCTAssertEqual(layout.actionSize, 30)
        XCTAssertEqual(layout.handleSize, 44)
        XCTAssertTrue(layout.actionsInsideCard)
    }

    func testNarrowPaneMovesActionsToBottomRowAndKeepsTwo() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: false, paneWidth: 379, isExpanded: false)
        XCTAssertTrue(layout.actionsBottomRow)
        XCTAssertEqual(layout.visibleActions, 2)
    }

    func testFixedWidthTrailingMath() {
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 600, preferredWidth: 300), -292)
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 600, preferredWidth: 552), -40)
        // 容器太窄时夹到两侧 8pt 留白
        XCTAssertEqual(FFDockLayoutPolicy.trailingConstant(containerWidth: 400, preferredWidth: 552), -8)
    }

    func testThresholdIsInclusive() {
        let layout = FFDockLayoutPolicy.layout(isSinglePane: true, paneWidth: 380, isExpanded: false)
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

    func testDockOnlyShowsInFocusedPane() {
        let controller = makeController()
        defer { controller.close() }
        controller.activatePane(.left)

        XCTAssertFalse(controller.leftDetailsBarForTesting?.isHidden ?? true)
        XCTAssertTrue(controller.leftToolsHost.isHidden == false)
        XCTAssertTrue(controller.rightDetailsBarForTesting?.isHidden ?? false)
        XCTAssertTrue(controller.rightToolsHost.isHidden)

        controller.activatePane(.right)
        XCTAssertTrue(controller.leftDetailsBarForTesting?.isHidden ?? false)
        XCTAssertTrue(controller.leftToolsHost.isHidden)
        XCTAssertFalse(controller.rightDetailsBarForTesting?.isHidden ?? true)
        XCTAssertFalse(controller.rightToolsHost.isHidden)
    }

    func testDualPaneUsesCompactDockHeightAndSingleUses54() {
        let dual = makeController(single: false)
        defer { dual.close() }
        dual.applyDockCompactMode()
        XCTAssertEqual(dual.leftDetailsBarForTesting?.currentHeight,
                       FFMainWindowMetrics.Dock.dualPillHeight)

        let single = makeController(single: true)
        defer { single.close() }
        single.applyDockCompactMode()
        XCTAssertEqual(single.leftDetailsBarForTesting?.currentHeight,
                       FFMainWindowMetrics.Dock.singlePillHeight)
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
