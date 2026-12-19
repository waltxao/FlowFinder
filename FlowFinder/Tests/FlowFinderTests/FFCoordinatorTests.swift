import AppKit
import XCTest

@testable import FlowFinder

/// Wave 2：整类 `@MainActor`（`setUp`/`tearDown` 要在主线程释放预览页等 AppKit 单例）。
@MainActor
final class FFCoordinatorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        for controller in AppCoordinator.shared.registeredWindows {
            AppCoordinator.shared.unregister(controller)
        }
        FFSettingsPaneHost.shared.detach()
        FFDuplicateScanToolPage.shared.detach()
        FFTaskCenterPaneHost.shared.detach()
        FFPreviewToolPage.shared.detach()
        FFWelcomeToolPage.shared.detach()
    }

    override func tearDown() {
        for controller in AppCoordinator.shared.registeredWindows {
            AppCoordinator.shared.unregister(controller)
        }
        FFSettingsPaneHost.shared.detach()
        FFDuplicateScanToolPage.shared.detach()
        FFTaskCenterPaneHost.shared.detach()
        FFPreviewToolPage.shared.detach()
        FFWelcomeToolPage.shared.detach()
        super.tearDown()
    }

    private func makeController() -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    private func hasSettingsTab(_ controller: MainWindowController) -> Bool {
        [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .settings } ?? false
        }
    }

    func testActiveWindowPrefersMostRecentlyRegistered() {
        let first = makeController()
        let second = makeController()
        defer { first.close(); second.close() }
        AppCoordinator.shared.register(first)
        AppCoordinator.shared.register(second)

        XCTAssertTrue(AppCoordinator.shared.activeWindow === second)

        AppCoordinator.shared.unregister(second)
        XCTAssertTrue(AppCoordinator.shared.activeWindow === first)
    }

    func testOpenToolRoutesAppToFeatureToWindow() {
        let controller = makeController()
        defer { controller.close() }
        AppCoordinator.shared.register(controller)

        XCTAssertTrue(FeatureCoordinatorRegistry.shared.registeredToolIDs.contains(.settings))
        XCTAssertTrue(AppCoordinator.shared.openTool(.settings))
        XCTAssertTrue(hasSettingsTab(controller))
    }

    func testWindowCoordinatorOpensAndReusesSettings() {
        let controller = makeController()
        defer { controller.close() }
        let window = WindowCoordinator(controller: controller)

        XCTAssertTrue(window.isAvailable)
        XCTAssertTrue(window.openToolTab(.settings))
        XCTAssertTrue(window.activateExistingSettingsTab())
        XCTAssertTrue(hasSettingsTab(controller))
    }

    func testBatch1RegistersTagManagerAndDuplicateScan() {
        let ids = FeatureCoordinatorRegistry.shared.registeredToolIDs
        XCTAssertTrue(ids.contains(.tagManager))
        XCTAssertTrue(ids.contains(.duplicateScan))
    }

    /// 判别性：显式传窗口时标签必须落在传入窗口，而不是 activeWindow。
    /// 若 openTool(_:in:) 错用 activeWindow 实现，本用例会 RED。
    func testOpenToolWithExplicitWindowRoutesToThatWindow() {
        let target = makeController()
        let other = makeController()
        defer { target.close(); other.close() }
        AppCoordinator.shared.register(other)

        XCTAssertTrue(AppCoordinator.shared.openTool(.settings, in: target))
        XCTAssertTrue(hasSettingsTab(target))
        XCTAssertFalse(hasSettingsTab(other))
    }

    func testOpenDuplicateScanToolTabInExplicitWindow() {
        let controller = makeController()
        defer { controller.close() }
        AppCoordinator.shared.register(controller)

        XCTAssertTrue(AppCoordinator.shared.openTool(.duplicateScan, in: controller))
        let hasTab = [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .duplicateScan } ?? false
        }
        XCTAssertTrue(hasTab)
    }

    func testBatch2RegistersTaskCenter() {
        XCTAssertTrue(FeatureCoordinatorRegistry.shared.registeredToolIDs.contains(.taskCenter))
    }

    func testOpenTaskCenterToolTabInExplicitWindow() {
        let controller = makeController()
        defer { controller.close() }
        AppCoordinator.shared.register(controller)

        XCTAssertTrue(AppCoordinator.shared.openTool(.taskCenter, in: controller))
        let hasTab = [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .taskCenter } ?? false
        }
        XCTAssertTrue(hasTab)
    }

    func testBatch3RegistersPreview() {
        XCTAssertTrue(FeatureCoordinatorRegistry.shared.registeredToolIDs.contains(.preview))
    }

    func testOpenPreviewToolTabInExplicitWindow() {
        let controller = makeController()
        defer { controller.close() }
        AppCoordinator.shared.register(controller)
        FFPreviewToolPage.shared.pendingFiles = ["/tmp/ff_preview_probe.txt"]
        FFPreviewToolPage.shared.pendingIndex = 0

        XCTAssertTrue(AppCoordinator.shared.openTool(.preview, in: controller))
        let hasTab = [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .preview } ?? false
        }
        XCTAssertTrue(hasTab)
    }

    func testBatch4RegistersAllSixRoutes() {
        // v0.8.1 Task 4.2 新增 folderSync → 7 条；Task 6.1 新增 pluginCenter → 8 条。
        XCTAssertEqual(FeatureCoordinatorRegistry.shared.registeredToolIDs.count, 8)
        for tool in FFToolTabID.allCases {
            XCTAssertTrue(FeatureCoordinatorRegistry.shared.registeredToolIDs.contains(tool),
                          "缺少路由: \(tool)")
        }
    }

    func testOpenWelcomeToolTabInExplicitWindow() {
        let controller = makeController()
        defer { controller.close() }
        AppCoordinator.shared.register(controller)

        XCTAssertTrue(AppCoordinator.shared.openTool(.welcome, in: controller))
        let hasTab = [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .welcome } ?? false
        }
        XCTAssertTrue(hasTab)
    }

    func testUnregisteredWindowIsNotTheActiveTarget() {
        let target = makeController()
        let other = makeController()
        defer { target.close(); other.close() }
        AppCoordinator.shared.register(other)

        XCTAssertTrue(AppCoordinator.shared.openTool(.settings))
        XCTAssertFalse(hasSettingsTab(target))
        XCTAssertTrue(hasSettingsTab(other))
    }
}
