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

    /// 回归：GlassEffectContainer 会把玻璃面合成到内容之上，详情栏必须留在容器外的
    /// 穿透宿主里；工具圆钮继续留在容器内保证相邻玻璃合并。
    func testPaneKeepsToolsInGlassShellAndDetailsOutsideAboveIt() {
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
        XCTAssertFalse(details?.isDescendant(of: shell!.content) ?? true,
                       "详情栏不得放进 GlassEffectContainer")
        XCTAssertTrue(button?.isDescendant(of: shell!.content) ?? false,
                      "工具圆钮仍在玻璃容器内合并")
        guard let host = details?.superview, let pane = host.superview else {
            return XCTFail("详情栏缺少独立宿主")
        }
        XCTAssertTrue(host is FFDockDetailsHostView)
        let siblings = pane.subviews
        guard let hostIndex = siblings.firstIndex(where: { $0 === host }),
              let shellIndex = siblings.firstIndex(where: { $0 === shell!.view }) else {
            return XCTFail("详情宿主与玻璃壳不在同一操作区容器")
        }
        XCTAssertGreaterThan(hostIndex, shellIndex, "详情宿主必须在玻璃壳之上")
    }
}
