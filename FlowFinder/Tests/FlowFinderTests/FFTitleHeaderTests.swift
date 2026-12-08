import AppKit
import XCTest

@testable import FlowFinder

final class FFTitleHeaderTests: XCTestCase {
    func testPolicySingleHeroCollapseAndDualHero() {
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 0), .hero)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 16), .hero)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 17), .collapsed)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: false, scrollOffset: 0), .hero)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: false, scrollOffset: 17), .collapsed)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .tool(.settings), isSinglePane: true, scrollOffset: 0), .hidden)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .hero), FFMainWindowMetrics.titleHeroHeight)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .hidden), 0)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .collapsed), 34)
    }

    func testScrolledHeroKeepsCompact34ptHeader() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()
        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 34)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
    }

    func testHeaderViewShowsTitleAndCount() {
        let header = FFPaneTitleHeaderView(frame: NSRect(x: 0, y: 0, width: 600, height: 46))
        header.update(title: "Desktop", count: 13)
        XCTAssertEqual(header.titleForTesting, "Desktop")
        XCTAssertEqual(header.countForTesting, "13 项")
    }

    private func makeController(single: Bool) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: single,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    /// C1-v2：单栏 hero 可见；26pt 工具栏行已彻底移除（恒 0 高隐藏），不再有行内搜索框。
    func testSinglePaneShowsHeroAndToolbarIsRemoved() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
        XCTAssertEqual(controller.paneToolbar(for: .left)?.toolbarHeightForTesting ?? -1, 0, accuracy: 0.5)
        XCTAssertTrue(controller.paneToolbar(for: .left)?.isHidden ?? false)
    }

    func testScrollingCollapsesHeroAndReturningRestoresIt() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 34)

        // AppKit 非翻转坐标下向下滚动是负值，同样必须收起
        controller.updateTitleScroll(side: .left, offset: 0)
        controller.updateTitleScroll(side: .left, offset: -200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 34)

        controller.updateTitleScroll(side: .left, offset: 0)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
    }

    /// L0 §5.11 第四轴 D：双栏每栏与单栏完全同构（R1/T4 起 46/34）。
    /// 26pt 工具栏行仍恒 0 高隐藏（C1-v2 既有结论不变）。
    func testDualPaneShowsHeroSameAsSingleAndToolbarIsRemoved() {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
        XCTAssertEqual(controller.paneToolbar(for: .left)?.toolbarHeightForTesting ?? -1, 0, accuracy: 0.5)
        XCTAssertTrue(controller.paneToolbar(for: .left)?.isHidden ?? false)

        // 滚动后双栏同样收起到 34pt，与单栏共用一套 policy。
        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 34)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
    }

    /// 任务 9 接线：FFPaneTitleHeaderView 内部承载 FFHeroHeaderView，
    /// 标题/项数/面包屑灌入、滚动两态、字号令牌对齐唯一真源。
    func testHeroWiringFeedsTitleBreadcrumbAndTwoStates() {
        let controller = makeController(single: true)
        defer { controller.close() }
        guard let header = controller.titleHeader(for: .left) else { return XCTFail("缺少标题区") }
        let hero = header.heroForTesting

        header.setBreadcrumb("/Users/waltxao/Documents")
        header.update(title: "Documents", count: 13)
        XCTAssertEqual(hero.titleForTesting, "Documents")
        XCTAssertEqual(hero.countForTesting, "13 项")
        XCTAssertEqual(hero.breadcrumbForTesting, "/Users/waltxao/Documents")
        XCTAssertEqual(hero.titleFontSizeForTesting, FFR1HeroMetrics.titleFontSize, accuracy: 0.01)
        XCTAssertEqual(hero.countFontSizeForTesting, FFR1HeroMetrics.countFontSize, accuracy: 0.01)
        XCTAssertEqual(hero.actionItemCountForTesting, 3, "动作簇三枚两态常驻")

        header.setCollapsed(true)
        XCTAssertTrue(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, FFR1HeroMetrics.collapsedHeight)
        XCTAssertTrue(hero.showsBreadcrumbForTesting)
        XCTAssertFalse(hero.showsTitleForTesting)
        XCTAssertEqual(hero.actionItemCountForTesting, 3, "收起态动作簇仍常驻")

        header.setCollapsed(false)
        XCTAssertFalse(hero.isCollapsed)
        XCTAssertEqual(hero.currentHeightForTesting, FFR1HeroMetrics.expandedHeight)
        XCTAssertTrue(hero.showsTitleForTesting)
    }

    func testToolTabHidesTitleHeader() {
        let controller = makeController(single: true)
        defer { controller.close() }
        guard let store = controller.leftTabsStore else { return XCTFail("缺少标签") }
        var tool = PaneTabSession(state: PaneState())
        tool.content = .tool(.settings)
        store.replaceAll([tool], activeIndex: 0)
        controller.applyActiveTabContent(side: .left)

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 0)
        XCTAssertTrue(controller.titleHeader(for: .left)?.isHidden ?? false)
        FFSettingsPaneHost.shared.detach()
    }
}
