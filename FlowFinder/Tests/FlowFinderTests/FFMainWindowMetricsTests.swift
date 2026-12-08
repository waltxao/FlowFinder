import XCTest

@testable import FlowFinder

final class FFMainWindowMetricsTests: XCTestCase {
    func testSpecConstants() {
        // v0.8.1 Task 3.1：侧栏默认宽 220 → 192，行高 30 → 28。
        XCTAssertEqual(FFMainWindowMetrics.sidebarWidth, 192)
        XCTAssertEqual(FFMainWindowMetrics.sidebarRowHeight, 28)
        // R1/T7：侧栏图标 18 -> 14；2026-11-26 再对齐访达 16（两处真源必须同值）。
        XCTAssertEqual(FFMainWindowMetrics.sidebarIconSize, 16)
        XCTAssertEqual(FFMainWindowMetrics.focusRingWidth, 1.5)

        XCTAssertEqual(FFMainWindowMetrics.titleLargeFontSize, 22)
        XCTAssertEqual(FFMainWindowMetrics.titleScrolledFontSize, 32)
        // R1/T4：目录头 46（展开）/ 34（收起）/ 16（收起阈值）。
        XCTAssertEqual(FFMainWindowMetrics.titleHeroHeight, 46)
        XCTAssertEqual(FFMainWindowMetrics.titleCompactHeight, 34)
        XCTAssertEqual(FFMainWindowMetrics.titleCollapseThreshold, 16)

        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePillWidth, 340)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePillHeight, 54)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleCardWidth, 568)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singleLargeCardWidth, 552)
        XCTAssertEqual(FFMainWindowMetrics.Dock.singlePreview, 96)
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
