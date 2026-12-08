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
        // G3/C11 新契约：真视图是独立视图树，7 分区导航按钮齐全，
        // 且不再是独立设置窗口的 contentView（不再借用）。
        func collectButtons(_ v: NSView, into out: inout [NSButton]) {
            if let b = v as? NSButton { out.append(b) }
            for s in v.subviews { collectButtons(s, into: &out) }
        }
        var allButtons: [NSButton] = []
        collectButtons(page, into: &allButtons)
        let buttons = allButtons.filter { ($0.identifier?.rawValue ?? "").hasPrefix("ff.settings.section.") }
        // R1/T5：新增「AI 与整理」分区，共 8 个导航按钮。
        XCTAssertEqual(buttons.count, 8, "真设置页应有 8 分区导航按钮（新增 AI 与整理）")
        XCTAssertFalse(SettingsWindowController.shared.window?.contentView === page,
                       "真视图不得再借用独立设置窗口的 contentView")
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

    func testClosingLastSettingsTabKeepsIndependentWindowView() throws {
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
        // G3/C11 新契约：detach 只把真视图从宿主摘下，不再 reparent 回独立窗口。
        // 独立设置窗口的 contentView 全程保持自己的视图树不变（修掉 A-3 落差 3 的可见回归）。
        XCTAssertNotNil(SettingsWindowController.shared.window?.contentView,
                        "独立设置窗口仍持有自己的内容视图")
        XCTAssertFalse(SettingsWindowController.shared.window?.contentView === FFSettingsToolPage.shared.view,
                       "detach 后不得把真视图塞回独立设置窗口 contentView")
        XCTAssertNil(FFSettingsToolPage.shared.view?.superview,
                     "detach 后真视图已从工具宿主移除")
    }
}
