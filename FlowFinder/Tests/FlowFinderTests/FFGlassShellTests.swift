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
// MARK: - Task 0.3 安全玻璃容器加固（hitTest 穿透 + 深浅外观动态刷新）

final class FFGlassHitTestTests: XCTestCase {

    /// 玻璃壳自身的合成面不吃点击：点在没有控件的空白玻璃上必须穿透到下层（文件列表）。
    func testGlassShellSurfacePassesThroughClicks() {
        let shell = FFGlassShell()
        shell.view.frame = NSRect(x: 0, y: 0, width: 240, height: 120)
        shell.view.layoutSubtreeIfNeeded()
        XCTAssertNil(shell.view.hitTest(NSPoint(x: 6, y: 6)),
                     "玻璃壳合成面不得截获点击")
        XCTAssertNil(shell.content.hitTest(NSPoint(x: 6, y: 6)),
                     "壳内容容器自身不得截获点击")
    }

    /// 壳内的真实控件仍然可点（穿透不能把工具圆钮一起穿透掉）。
    func testGlassShellKeepsInteractiveSubviewsHittable() {
        let shell = FFGlassShell()
        shell.view.frame = NSRect(x: 0, y: 0, width: 240, height: 120)
        let button = NSButton(title: "工具", target: nil, action: nil)
        button.frame = NSRect(x: 20, y: 20, width: 80, height: 30)
        shell.content.addSubview(button)
        shell.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(shell.view.hitTest(NSPoint(x: 30, y: 30)) === button,
                      "壳内控件必须保持可点")
    }


    /// 详情栏穿透宿主：自身不吃点击，子视图照常。
    func testDetailsHostViewPassesThroughItsOwnSurface() {
        let host = FFDockDetailsHostView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(host.hitTest(NSPoint(x: 10, y: 10)))
        let child = NSButton(title: "详情", target: nil, action: nil)
        child.frame = NSRect(x: 10, y: 10, width: 60, height: 24)
        host.addSubview(child)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.hitTest(NSPoint(x: 20, y: 20)) === child)
    }

    /// 窗口根容器：自身不吃点击。
    func testWindowRootViewPassesThroughItsOwnSurface() {
        let root = FFWindowRootView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        root.layoutSubtreeIfNeeded()
        XCTAssertNil(root.hitTest(NSPoint(x: 50, y: 50)))
    }
}

final class FFGlassAppearanceRefreshTests: XCTestCase {

    private func makeWindow(appearance name: NSAppearance.Name) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: false)
        window.appearance = NSAppearance(named: name)
        return window
    }


    /// G05：原生玻璃卡片底（FFGlassCardView）必须自己跟随外观，且不参与命中判定。
    /// 它取代了 FFGlassView(level: .component, decoration: .strokeOnly)——旧的五层容器
    /// 曾在 `.clear` 玻璃 + 弱描边下实测「几乎看不出来」，这里钉死三件事：
    /// 描边/染色取 component 档令牌、点击穿透、允许拖动标志默认关。
    func testGlassCardViewUsesComponentTokensAndPassesThroughHitTest() {
        let window = makeWindow(appearance: .aqua)
        let card = FFGlassCardView(cornerRadius: 6)
        card.frame = NSRect(x: 0, y: 0, width: 200, height: 52)
        window.contentView = card
        card.layoutSubtreeIfNeeded()

        XCTAssertEqual(card.appliedBorderColorForTesting?.alphaComponent ?? -1, 0.45, accuracy: 0.01,
                       "浅色下卡片描边应取 borderLightComponent（白 0.45）")
        XCTAssertEqual(card.appliedTintColorForTesting?.alphaComponent ?? -1, 0.10, accuracy: 0.01,
                       "浅色下卡片 tint 应取 tintLight（白 0.10）")
        XCTAssertFalse(card.mouseDownCanMoveWindow, "卡片必须不拖动窗口")
        XCTAssertNil(card.hitTest(NSPoint(x: 100, y: 26)),
                     "装饰层自身不得命中，点击要落到下层内容")

        window.appearance = NSAppearance(named: .darkAqua)
        card.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(card.appliedBorderColorForTesting?.alphaComponent ?? -1, 0.14, accuracy: 0.01,
                       "深色下卡片描边应取 borderDarkComponent（白 0.14）")
        XCTAssertEqual(card.appliedTintColorForTesting?.alphaComponent ?? -1, 0.18, accuracy: 0.01,
                       "深色下卡片 tint 应取 tintDark（黑 0.18）")
    }

    /// 窗口根容器的圆角在 appearance 变化后要重新压回去（AppKit 会重置手工 layer 属性）。
    func testWindowRootViewReappliesCornerRadiusAfterAppearanceChange() {
        let window = makeWindow(appearance: .aqua)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView = content
        FFWindowShape.install(on: window)
        guard let root = window.contentView as? FFWindowRootView else {
            return XCTFail("窗口内容根容器应为 FFWindowRootView")
        }
        XCTAssertEqual(root.layer?.cornerRadius ?? -1, FFWindowShape.cornerRadius, accuracy: 0.01)

        root.layer?.cornerRadius = 0
        window.appearance = NSAppearance(named: .darkAqua)
        root.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(root.layer?.cornerRadius ?? -1, FFWindowShape.cornerRadius, accuracy: 0.01,
                       "外观变化后圆角必须重新压回")
        XCTAssertTrue(root.layer?.masksToBounds ?? false)
    }
}
