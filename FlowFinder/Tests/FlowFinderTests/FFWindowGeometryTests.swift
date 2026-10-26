import XCTest
@testable import FlowFinder

final class FFWindowGeometryTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 0, width: 1920, height: 1055)

    func testWideDualWindowIsPulledInside() {
        let frame = NSRect(x: 945, y: 30, width: 1400, height: 900)
        let result = FFWindowGeometry.clamped(frame, visible: visible)
        XCTAssertLessThanOrEqual(result.maxX, visible.maxX)
        XCTAssertGreaterThanOrEqual(result.minX, visible.minX)
        XCTAssertEqual(result.size, frame.size)
    }

    func testNarrowWindowKeepsPositionWhenAlreadyVisible() {
        let frame = NSRect(x: 945, y: 30, width: 804, height: 900)
        XCTAssertEqual(FFWindowGeometry.clamped(frame, visible: visible), frame)
    }

    func testWindowLargerThanScreenIsShrunk() {
        let frame = NSRect(x: 0, y: 0, width: 2400, height: 1400)
        let result = FFWindowGeometry.clamped(frame, visible: visible)
        XCTAssertEqual(result.size, visible.size)
        XCTAssertEqual(result.origin, visible.origin)
    }

    /// 接入回归：切模式改窗口宽度时必须夹回可见屏幕（窗口单独 setFrame 不会自动收进屏幕）。
    func testResizeWindowKeepingSidebarClampsTargetToScreen() {
        guard let screen = NSScreen.main else { return XCTFail("缺少屏幕信息") }
        let visible = screen.visibleFrame
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        let wide = NSRect(x: visible.maxX - 200,
                          y: visible.minY,
                          width: visible.width,
                          height: min(900, visible.height))
        controller.resizeWindowKeepingSidebar(wide)
        guard let frame = controller.window?.frame else { return XCTFail("缺少窗口") }
        XCTAssertLessThanOrEqual(frame.maxX, visible.maxX + 1)
        XCTAssertGreaterThanOrEqual(frame.minX, visible.minX - 1)
    }

    /// 端到端：双栏宽窗贴屏幕右缘 → 切单栏 → 切回双栏（动画路径），窗口必须整体留在屏幕内。
    func testAnimatedPaneModeToggleKeepsWindowOnScreen() {
        guard let screen = NSScreen.main else { return XCTFail("缺少屏幕信息") }
        let visible = screen.visibleFrame
        let defaults = UserDefaults.standard
        let oldValue = defaults.object(forKey: MainWindowController.singlePaneModeKey)
        defaults.removeObject(forKey: MainWindowController.singlePaneModeKey)
        defer {
            if let oldValue {
                defaults.set(oldValue, forKey: MainWindowController.singlePaneModeKey)
            } else {
                defaults.removeObject(forKey: MainWindowController.singlePaneModeKey)
            }
        }
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        let wideWidth = min(1400, visible.width)
        window.setFrame(NSRect(x: visible.minX, y: visible.minY + 40,
                               width: wideWidth,
                               height: min(900, visible.height - 80)),
                        display: true)
        // 真实场景窗口是可见的；不可见窗口的动画会被 AppKit 自行约束，测不出问题。
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        // 双 → 单：窗口收窄，并记住双栏宽度。
        controller.togglePaneMode()
        RunLoop.current.run(until: Date().addingTimeInterval(FFPaneModeAnimator.duration + 0.2))
        // 把单栏窗口拖到屏幕右侧（1920 屏上的 x=945），再切回双栏。
        window.setFrame(NSRect(x: visible.maxX - 975,
                               y: visible.minY + 40,
                               width: window.frame.width,
                               height: min(900, visible.height - 80)),
                        display: true)
        controller.togglePaneMode()
        RunLoop.current.run(until: Date().addingTimeInterval(FFPaneModeAnimator.duration + 0.2))
        XCTAssertLessThanOrEqual(window.frame.maxX, visible.maxX + 1,
                                 "切回双栏后窗口右缘出屏：\(window.frame) visible=\(visible)")
        XCTAssertGreaterThanOrEqual(window.frame.minX, visible.minX - 1)
    }
}
