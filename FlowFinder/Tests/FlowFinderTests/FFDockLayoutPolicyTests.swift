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

    /// Wave 1：底坞是**全窗唯一**的一层，焦点卡决定它停在哪。
    ///
    /// 旧口径按面板分「焦点侧 44pt / 非焦点侧 28pt 小药丸」，于是全窗同时存在两条底坞；
    /// 现在非焦点卡根本没有底坞可画 —— 「两张底坞同时亮」在结构上不可能再出现。
    @MainActor
    func testWindowDockHostIsSingleAndUnclipped() {
        let controller = makeController()
        defer { controller.close() }
        let host = controller.windowDockCoordinator.host
        XCTAssertNotNil(host.superview, "窗口级底坞宿主必须已挂到内容视图")
        XCTAssertTrue(host.superview === controller.window?.contentView,
                      "宿主必须直接挂在窗口内容视图顶层")
        XCTAssertFalse(host.clipsForTesting, "宿主不得裁切")
        XCTAssertFalse(host.hostingClipsForTesting, "内容层不得裁切")
    }

    /// 宿主全窗只有一份：内容视图的直接子视图里不允许第二层底坞。
    @MainActor
    func testOnlyOneDockHostInWindow() {
        let controller = makeController()
        defer { controller.close() }
        let hosts = (controller.window?.contentView?.subviews ?? [])
            .filter { $0 is FFWindowDockOverlayHost }
        XCTAssertEqual(hosts.count, 1, "窗口内容视图下必须恰好一个底坞宿主")
    }

    /// v0.8.1：底坞高度契约收敛成单一 44pt，单/双栏不再分档。
    func testDockHeightContractIsSingleValue() {
        XCTAssertEqual(FFUnifiedDockMetrics.pillHeight, 44)
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .focusedIdle), 44)
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .focusedSelected), 44)
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .filtering), 44)
    }
}
