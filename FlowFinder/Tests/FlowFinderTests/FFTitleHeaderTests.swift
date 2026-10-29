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
        XCTAssertEqual(FFTitleHeaderPolicy.height(for: .collapsed), 32)
    }

    func testScrolledHeroKeepsCompact32ptHeader() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()
        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 32)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
    }

    func testHeaderViewShowsTitleAndCount() {
        let header = FFPaneTitleHeaderView(frame: NSRect(x: 0, y: 0, width: 600, height: 56))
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

    func testSinglePaneShowsHeroAndToolbarSearch() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant,
                       FFMainWindowMetrics.titleHeroHeight)
        XCTAssertFalse(controller.titleHeader(for: .left)?.isHidden ?? true)
        XCTAssertFalse(controller.paneToolbar(for: .left)?.isSearchContainerHiddenForTesting ?? true)
    }

    func testScrollingCollapsesHeroAndReturningRestoresIt() {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.refreshAllTitleHeaders()

        controller.updateTitleScroll(side: .left, offset: 200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 32)

        // AppKit 非翻转坐标下向下滚动是负值，同样必须收起
        controller.updateTitleScroll(side: .left, offset: 0)
        controller.updateTitleScroll(side: .left, offset: -200)
        XCTAssertEqual(controller.titleHeaderHeightConstraint(for: .left)?.constant, 32)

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
