import AppKit
import XCTest
@testable import FlowFinder

/// R1 UIUX 重做「四轴锁定规格」的布局断言。
/// 规格：docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md（2026-11-01 17:45–18:00 用户裁定）
/// 令牌真源：docs/design/dashboard/assets/demos/demo.css:44-46
/// 本批只锁「值」与「组件两态」，窗口级条接线属 R1-B，不在本文件断言范围。
final class FFR1LayoutSpecTests: XCTestCase {

    func testHeroHeightsMatchLockedSpec() {
        XCTAssertEqual(FFR1HeroMetrics.expandedHeight, 46.0, "R1/T4：目录头展开 46pt")
        XCTAssertEqual(FFR1HeroMetrics.collapsedHeight, 34.0, "R1/T4：目录头收起 34pt")
        XCTAssertEqual(FFR1HeroMetrics.transitionDuration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(FFR1HeroMetrics.height(isCollapsed: false), 46.0)
        XCTAssertEqual(FFR1HeroMetrics.height(isCollapsed: true), 34.0)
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
        let hero = FFHeroHeaderView(frame: NSRect(x: 0, y: 0, width: 480, height: 46))
        hero.configure(directoryName: "Users", itemCount: 12, breadcrumb: "Macintosh HD / Users")

        XCTAssertFalse(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, 46.0)
        XCTAssertTrue(hero.showsTitleForTesting)
        XCTAssertFalse(hero.showsBreadcrumbForTesting)
        XCTAssertEqual(hero.actionItemCountForTesting, 3)

        hero.setCollapsed(true, animated: false)

        XCTAssertTrue(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, 34.0)
        XCTAssertFalse(hero.showsTitleForTesting)
        XCTAssertTrue(hero.showsBreadcrumbForTesting)
        XCTAssertEqual(hero.actionItemCountForTesting, 3)
    }

    // E07A：FFWindowChromeBar 已退场（生产 0 引用，原先只有测试在用 7 处断言）。
    // 槽位顺序与条高真源全部收敛到 FFR1ChromeMetrics，不再依赖任何视图实例。
    func testWindowChromeSlotsFollowLockedOrder() {
        let items = FFR1ChromeMetrics.orderedItems
        XCTAssertEqual(items.count, 8, "R1 轴 2：8 槽位")
        XCTAssertEqual(items, [
            .trafficLights, .backForward, .sidebarToggle,
            .leftTabGroup, .rightTabGroup, .search, .themeToggle, .paneModeToggle
        ])
        XCTAssertEqual(Set(items.map { $0.rawValue }).count, 8, "槽位不重复")
        XCTAssertEqual(FFR1ChromeMetrics.tabStripHeight, 30.0, "标签条并入 chrome 行的最小条高")
    }

    func testChromeSearchSlotIsSingleAndOrderStable() {
        // 搜索为「点击展开」式；槽位唯一，且顺序不随展开态变化（原视图已退场，守真源）。
        let items = FFR1ChromeMetrics.orderedItems
        XCTAssertEqual(items.filter { $0 == .search }.count, 1)
        XCTAssertEqual(items.first, .trafficLights)
        XCTAssertEqual(items.last, .paneModeToggle)
        XCTAssertEqual(items.firstIndex(of: .leftTabGroup)! + 1, items.firstIndex(of: .rightTabGroup)!)
        XCTAssertEqual(FFR1ChromeMetrics.orderedItems, items, "重复取值顺序稳定")
    }
}
