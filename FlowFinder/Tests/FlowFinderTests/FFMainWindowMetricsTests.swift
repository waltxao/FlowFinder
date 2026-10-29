import XCTest

@testable import FlowFinder

final class FFMainWindowMetricsTests: XCTestCase {
    func testSpecConstants() {
        XCTAssertEqual(FFMainWindowMetrics.sidebarWidth, 220)
        XCTAssertEqual(FFMainWindowMetrics.sidebarRowHeight, 30)
        XCTAssertEqual(FFMainWindowMetrics.sidebarIconSize, 18)
        XCTAssertEqual(FFMainWindowMetrics.focusRingWidth, 1.5)

        XCTAssertEqual(FFMainWindowMetrics.titleLargeFontSize, 22)
        XCTAssertEqual(FFMainWindowMetrics.titleScrolledFontSize, 32)
        XCTAssertEqual(FFMainWindowMetrics.titleCompactHeight, 32)
        XCTAssertEqual(FFMainWindowMetrics.titleCollapseThreshold, 24)
        XCTAssertEqual(FFMainWindowMetrics.searchCapsuleHeight, 56)

        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePillWidth, 340)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePillHeight, 54)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleCardWidth, 568)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleLargeCardWidth, 552)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePreview, 60)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePreviewLarge, 110)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleAction, 36)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleHandle, 54)

        XCTAssertEqual(FFMainWindowMetrics.Dock.dualPillWidth, 180)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualPillHeight, 44)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualCardWidth, 402)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualPreview, 50)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualPreviewLarge, 90)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualAction, 30)
        XCTAssertEqual(FFMainWindowMetrics.Dock.dualHandle, 44)
        XCTAssertEqual(FFMainWindowMetrics.Dock.narrowPaneThreshold, 380)

        XCTAssertEqual(FFMainWindowMetrics.Grid.cellWidth, 112)
        XCTAssertEqual(FFMainWindowMetrics.Grid.cellHeight, 124)
        XCTAssertEqual(FFMainWindowMetrics.Grid.spacing, 16)
        XCTAssertEqual(FFMainWindowMetrics.Grid.nameFontSize, 13)
    }

    func testDensityHeightsMatchSpec() {
        XCTAssertEqual(FFListDensity.relaxed.rowHeight(isSinglePane: true), 44)
        XCTAssertEqual(FFListDensity.relaxed.rowHeight(isSinglePane: false), 38)
        XCTAssertEqual(FFListDensity.standard.rowHeight(isSinglePane: true), 40)
        XCTAssertEqual(FFListDensity.standard.rowHeight(isSinglePane: false), 34)
        XCTAssertEqual(FFListDensity.compact.rowHeight(isSinglePane: true), 36)
        XCTAssertEqual(FFListDensity.compact.rowHeight(isSinglePane: false), 30)
    }

    func testSidebarRowHeightHasSingleSource() {
        XCTAssertEqual(SidebarMetrics.rowHeight, FFMainWindowMetrics.sidebarRowHeight)
        XCTAssertEqual(SidebarMetrics.rowIconSize, FFMainWindowMetrics.sidebarIconSize)
    }

    func testDockWidthsKeepHandlesAndActionsInsideCard() {
        let dock = FFMainWindowMetrics.Dock.self
        XCTAssertLessThan(dock.dualPillWidth, dock.dualCardWidth)
        XCTAssertLessThan(dock.dualPreview, dock.dualCardWidth)
        XCTAssertLessThan(dock.singlePreviewLarge, dock.singleCardWidth)
        XCTAssertLessThan(dock.dualPillWidth, dock.narrowPaneThreshold)
    }
}
