import AppKit
import XCTest
@testable import FlowFinder

/// R1 UIUX 重做「四轴锁定规格」的布局断言。
/// 规格：docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md（2026-11-01 17:45–18:00 用户裁定）
/// 令牌真源：docs/design/dashboard/assets/demos/demo.css:44-46
/// 本批只锁「值」与「组件两态」，窗口级条接线属 R1-B，不在本文件断言范围。
final class FFR1LayoutSpecTests: XCTestCase {

    func testHeroHeightsMatchLockedSpec() {
        XCTAssertEqual(FFR1HeroMetrics.expandedHeight, 56.0)
        XCTAssertEqual(FFR1HeroMetrics.collapsedHeight, 32.0)
        XCTAssertEqual(FFR1HeroMetrics.transitionDuration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(FFR1HeroMetrics.height(isCollapsed: false), 56.0)
        XCTAssertEqual(FFR1HeroMetrics.height(isCollapsed: true), 32.0)
    }

    func testHeroTypographyTokensMatchDemoCSS() {
        XCTAssertEqual(FFR1HeroMetrics.titleFontSize, 21.0)
        XCTAssertEqual(FFR1HeroMetrics.countFontSize, 10.0)
        XCTAssertEqual(FFR1HeroMetrics.horizontalPadding, 14.0)
    }

    func testChromeOrderIsUserLockedSequence() {
        XCTAssertEqual(FFR1ChromeMetrics.orderedItems, [
            .trafficLights, .backForward, .sidebarToggle,
            .leftTabGroup, .rightTabGroup, .search, .themeToggle, .paneModeToggle
        ])
        XCTAssertEqual(FFR1ChromeMetrics.orderedItems.count, 8)
    }

    func testPaneHeaderActionsAreAlwaysVisible() {
        XCTAssertEqual(FFR1PaneHeaderMetrics.orderedItems, [
            .viewToggle, .displaySettings, .overflowMenu
        ])
        XCTAssertTrue(FFR1PaneHeaderMetrics.alwaysVisibleInBothHeroStates)
    }

    func testHeroHeaderViewTwoStatesKeepActionCluster() {
        let hero = FFHeroHeaderView(frame: NSRect(x: 0, y: 0, width: 480, height: 56))
        hero.configure(directoryName: "Users", itemCount: 12, breadcrumb: "Macintosh HD / Users")

        XCTAssertFalse(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, 56.0)
        XCTAssertTrue(hero.showsTitleForTesting)
        XCTAssertFalse(hero.showsBreadcrumbForTesting)
        XCTAssertEqual(hero.actionItemCountForTesting, 3)

        hero.setCollapsed(true, animated: false)

        XCTAssertTrue(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, 32.0)
        XCTAssertFalse(hero.showsTitleForTesting)
        XCTAssertTrue(hero.showsBreadcrumbForTesting)
        XCTAssertEqual(hero.actionItemCountForTesting, 3)
    }
}
