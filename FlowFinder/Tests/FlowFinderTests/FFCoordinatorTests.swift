import AppKit
import XCTest

@testable import FlowFinder

final class FFCoordinatorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        for controller in AppCoordinator.shared.registeredWindows {
            AppCoordinator.shared.unregister(controller)
        }
        FFSettingsToolPage.shared.detach()
    }

    override func tearDown() {
        for controller in AppCoordinator.shared.registeredWindows {
            AppCoordinator.shared.unregister(controller)
        }
        FFSettingsToolPage.shared.detach()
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
