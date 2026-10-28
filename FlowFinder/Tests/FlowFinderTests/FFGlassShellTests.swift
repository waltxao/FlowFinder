import AppKit
import XCTest

@testable import FlowFinder

final class FFChromeVisibilityTests: XCTestCase {
    func testFileTabsShowAllChrome() {
        for single in [false, true] {
            let flags = FFChromeVisibility.flags(for: .files, isSinglePane: single)
            XCTAssertTrue(flags.sidebar)
            XCTAssertTrue(flags.topBar)
            XCTAssertTrue(flags.tabStrip)
            XCTAssertTrue(flags.fileToolbar)
            XCTAssertTrue(flags.detailsBar)
            XCTAssertTrue(flags.dock)
        }
    }

    func testToolTabsKeepNavigationAndHideFileChrome() {
        for single in [false, true] {
            let flags = FFChromeVisibility.flags(for: .tool(.settings), isSinglePane: single)
            XCTAssertTrue(flags.sidebar)
            XCTAssertTrue(flags.topBar)
            XCTAssertTrue(flags.tabStrip)
            XCTAssertFalse(flags.fileToolbar)
            XCTAssertFalse(flags.detailsBar)
            XCTAssertFalse(flags.dock)
        }
    }
}

final class FFGlassShellTests: XCTestCase {
    func testUsesNativeGlassContainerOnMacOS26OrLater() {
        let shell = FFGlassShell()
        XCTAssertTrue(shell.usesGlassContainer, "macOS 26+ 应使用 NSGlassEffectContainerView")
        XCTAssertTrue(shell.content.isDescendant(of: shell.view))
    }

    func testPanePutsDockAndDetailsInsideGlassShell() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let shell = try? XCTUnwrap(controller.leftGlassShell)
        XCTAssertNotNil(shell)
        XCTAssertTrue(shell?.usesGlassContainer ?? false)
        let details = controller.leftDetailsBarForTesting
        let button = controller.leftToolsModuleForTesting?.button
        XCTAssertTrue(details?.isDescendant(of: shell!.content) ?? false)
        XCTAssertTrue(button?.isDescendant(of: shell!.content) ?? false)
    }
}
