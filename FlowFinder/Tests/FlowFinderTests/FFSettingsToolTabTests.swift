import AppKit
import XCTest

@testable import FlowFinder

final class FFSettingsToolTabTests: XCTestCase {
    override func setUp() {
        super.setUp()
        FFSettingsToolPage.shared.detach()
    }

    override func tearDown() {
        FFSettingsToolPage.shared.detach()
        super.tearDown()
    }

    private func makeController(single: Bool) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: single,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    private func settingsSide(in controller: MainWindowController) -> PaneSide? {
        if controller.leftTabsStore?.tabs.contains(where: { $0.toolID == .settings }) == true { return .left }
        if controller.rightTabsStore?.tabs.contains(where: { $0.toolID == .settings }) == true { return .right }
        return nil
    }

    func testDualPaneOpensSettingsInNonFocusedPane() throws {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.activePane = .left

        XCTAssertTrue(controller.openToolTab(.settings))
        let side = try XCTUnwrap(settingsSide(in: controller))
        XCTAssertEqual(side, .right)
        XCTAssertEqual(controller.tabsStore(for: side)?.active.toolID, .settings)
        XCTAssertTrue(controller.contentHost(for: side)?.isShowingTool ?? false)
        XCTAssertFalse(controller.contentHost(for: .left)?.isShowingTool ?? true)
        let page = try XCTUnwrap(FFSettingsToolPage.shared.view)
        XCTAssertTrue(page.isDescendant(of: try XCTUnwrap(controller.contentHost(for: side))))
    }

    func testOpeningSettingsAgainReusesTheTab() throws {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.activePane = .left

        XCTAssertTrue(controller.openToolTab(.settings))
        let side = try XCTUnwrap(settingsSide(in: controller))
        let count = try XCTUnwrap(controller.tabsStore(for: side)?.count)

        XCTAssertTrue(controller.openToolTab(.settings))
        XCTAssertEqual(controller.tabsStore(for: side)?.count, count)
        XCTAssertEqual(controller.tabsStore(for: side)?.active.toolID, .settings)
        XCTAssertTrue(controller.activateExistingSettingsTab())
    }

    func testSinglePaneSplitsAndOpensSettingsOnTheOtherSide() throws {
        let controller = makeController(single: true)
        defer { controller.close() }
        controller.activePane = .left

        XCTAssertTrue(controller.openToolTab(.settings))
        XCTAssertFalse(controller.isSinglePaneMode)
        let side = try XCTUnwrap(settingsSide(in: controller))
        XCTAssertEqual(side, .right)
        XCTAssertTrue(controller.contentHost(for: side)?.isShowingTool ?? false)
    }

    func testSwitchingBackToFileTabRestoresFileUI() throws {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(controller.openToolTab(.settings))
        let side = try XCTUnwrap(settingsSide(in: controller))

        controller.selectTab(side: side, index: 0)

        XCTAssertFalse(controller.contentHost(for: side)?.isShowingTool ?? true)
        XCTAssertEqual(controller.tabsStore(for: side)?.active.toolID, nil)
        XCTAssertTrue(FFSettingsToolPage.shared.view?.isHidden ?? false)
    }

    func testClosingLastSettingsTabReturnsContentToSettingsWindow() throws {
        let controller = makeController(single: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(controller.openToolTab(.settings))
        let side = try XCTUnwrap(settingsSide(in: controller))
        let store = try XCTUnwrap(controller.tabsStore(for: side))
        let index = try XCTUnwrap(store.tabs.firstIndex(where: { $0.toolID == .settings }))

        controller.closeTab(side: side, index: index)

        XCTAssertFalse(FFSettingsToolPage.shared.isAttached)
        XCTAssertNil(settingsSide(in: controller))
        XCTAssertTrue(SettingsWindowController.shared.window?.contentView === FFSettingsToolPage.shared.view)
    }
}
