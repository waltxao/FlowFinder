import AppKit
import XCTest

@testable import FlowFinder

final class FFTitleHeaderTests: XCTestCase {
    func testPolicySingleHeroCollapseAndDualHidden() {
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 0), .hero)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 24), .hero)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: true, scrollOffset: 25), .collapsed)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .files, isSinglePane: false, scrollOffset: 0), .hidden)
        XCTAssertEqual(FFTitleHeaderPolicy.mode(content: .tool(.settings), isSinglePane: true, scrollOffset: 0), .hidden)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .hero), FFMainWindowMetrics.titleHeroHeight)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .hidden), 0)
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .collapsed), 0)
    }

    func testHeaderViewShowsTitleCountAndQuery() {
        let header = FFPaneTitleHeaderView(frame: NSRect(x: 0, y: 0, width: 600, height: 104))
        header.update(title: "Desktop", count: 13)
        XCTAssertEqual(header.titleForTesting, "Desktop")
        XCTAssertEqual(header.countForTesting, "13 项")

        var callbacks = 0
        header.onSearchQueryChanged = { _ in callbacks += 1 }
        header.setQuery("alpha")
        XCTAssertEqual(header.searchFieldForTesting.stringValue, "alpha")
        XCTAssertEqual(callbacks, 0, "程序化同步不应触发搜索回调")
    }

    private func makeController(single: Bool) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: single,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    func testSinglePaneShowsHeroAndHidesToolbarSearch() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
        XCTAssertTrue(controller.paneToolbar(for: .left)?.isSearchContainerHiddenForTesting ?? false)
    }

    func testScrollingCollapsesHeroAndReturningRestoresIt() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 0)

        // AppKit 非翻转坐标下向下滚动是负值，同样必须收起
        controller.updateTitleScroll(side: .left, offset: 0)
        controller.updateTitleScroll(side: .left, offset: -200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 0)

        controller.updateTitleScroll(side: .left, offset: 0)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
    }

    func testDualPaneHidesHeroAndShowsToolbarSearch() {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 0)
        XCTAssertTrue(controller.titleHeader(for: .left)?.isHidden ?? false)
        XCTAssertFalse(controller.paneToolbar(for: .left)?.isSearchContainerHiddenForTesting ?? true)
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
        FFSettingsToolPage.shared.detach()
    }
}
