import AppKit
import XCTest

@testable import FlowFinder

final class FFPaneContentHostViewTests: XCTestCase {
    @MainActor func testEdgeScrollRestartsAfterWindowDetaches() {
        let frame = NSRect(x: 0, y: 0, width: 240, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSScrollView(frame: frame)
        view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 180))
        let edge = FFDirectoryEdgeScroll()
        defer { edge.stop(); window.close() }
        window.contentView = view
        let point = NSPoint(x: 237, y: 80)
        edge.update(view, location: point, paused: false)
        window.contentView = nil
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        window.contentView = view
        edge.update(view, location: point, paused: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        let position = view.contentView.bounds.minX
        XCTAssertGreaterThan(position, 0)
        edge.update(view, location: point, paused: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        XCTAssertEqual(view.contentView.bounds.minX, position)
    }

    func testToolModeHidesFileViewsAndRestoresOriginalHiddenState() {
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let visible = NSView()
        let alreadyHidden = NSView()
        alreadyHidden.isHidden = true
        host.adoptFileViews([visible, alreadyHidden])
        let tool = NSView()
        host.setToolContentView(tool)

        XCTAssertFalse(host.isShowingTool)
        XCTAssertTrue(host.isHidden)

        host.showTool()
        XCTAssertTrue(host.isShowingTool)
        XCTAssertFalse(host.isHidden)
        XCTAssertTrue(visible.isHidden)
        XCTAssertTrue(alreadyHidden.isHidden)
        XCTAssertFalse(tool.isHidden)

        host.showFiles()
        XCTAssertFalse(host.isShowingTool)
        XCTAssertTrue(host.isHidden)
        XCTAssertFalse(visible.isHidden)
        XCTAssertTrue(alreadyHidden.isHidden)
        XCTAssertTrue(tool.isHidden)
    }

    func testReplacingToolContentDetachesPreviousView() {
        let host = FFPaneContentHostView(frame: .zero)
        let first = NSView()
        let second = NSView()
        host.setToolContentView(first)
        host.setToolContentView(second)
        XCTAssertNil(first.superview)
        XCTAssertTrue(second.superview === host)
    }

    /// H07 真机缺陷回归：工具页宿主必须自带**不透明**表面。
    ///
    /// 真机实测（lldb 染色二分）：面板 container 的 `FFPaneGlow` 阴影把强调色以
    /// ≈0.314 alpha 铺满整张卡内部，而 container 纸面底只有 0.96 alpha，
    /// 于是所有挂在 `.clear` 宿主上的工具页都透出淡蓝 (188,206,236)。
    /// 宿主铺不透明表面后，工具页与文件列表卡同底 (251,252,254)。
    ///
    /// 注：本机测试宿主进程里 `NSAppearance.performAsCurrentDrawingAppearance` 对
    /// `NSColor(name:nil)` 动态 provider 不生效（深色窗口下仍返回浅色），
    /// 且 `brightnessComponent` 在 sRGB 色上会抛异常打崩宿主，所以这里直接比较
    /// 解析出的 RGB 分量与设计令牌常量。
    func testToolHostPaintsOpaqueSurfaceMatchingOperationArea() {
        var surfaces: [NSAppearance.Name: NSColor] = [:]
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            guard let surface = FFPaneContentHostView.surfaceBackgroundForTesting(appearanceName),
                  let resolved = NSColor(cgColor: surface) else {
                return XCTFail("\(appearanceName.rawValue): 工具页宿主没有表面色")
            }
            XCTAssertEqual(resolved.alphaComponent, 1.0, accuracy: 0.001,
                           "\(appearanceName.rawValue): 工具页表面必须不透明，否则光晕会透出来")

            let token = appearanceName == .darkAqua
                ? FFDesign.OperationArea.backgroundDark
                : FFDesign.OperationArea.backgroundLight
            let expected = token.withAlphaComponent(1)
            let expectedRGB = expected.usingColorSpace(.sRGB) ?? expected
            let actualRGB = resolved.usingColorSpace(.sRGB) ?? resolved
            XCTAssertEqual(actualRGB.redComponent, expectedRGB.redComponent, accuracy: 0.01,
                           "\(appearanceName.rawValue): 表面色必须与操作区基色同源")
            XCTAssertEqual(actualRGB.greenComponent, expectedRGB.greenComponent, accuracy: 0.01)
            XCTAssertEqual(actualRGB.blueComponent, expectedRGB.blueComponent, accuracy: 0.01)
            surfaces[appearanceName] = actualRGB
        }

        guard let light = surfaces[.aqua], let dark = surfaces[.darkAqua] else {
            return XCTFail("缺少浅/深两套表面色")
        }
        let lightLuma = 0.2126 * light.redComponent + 0.7152 * light.greenComponent + 0.0722 * light.blueComponent
        let darkLuma = 0.2126 * dark.redComponent + 0.7152 * dark.greenComponent + 0.0722 * dark.blueComponent
        XCTAssertGreaterThan(lightLuma - darkLuma, 0.5,
                             "浅色表面必须明显亮于深色表面")
    }

    /// 真实构造出来的宿主（不进窗口）也必须已经带上不透明表面色。
    /// 注：不在测试里建 NSWindow —— 本机 macOS 27 测试宿主里建窗会直接把进程打崩
    /// （日志只有 `Restarting after unexpected exit`），外观解析改用静态入口覆盖。
    func testToolHostCarriesOpaqueSurfaceRightAfterInit() {
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        guard let surface = host.surfaceBackgroundForTesting,
              let resolved = NSColor(cgColor: surface) else {
            return XCTFail("工具页宿主没有表面色")
        }
        XCTAssertEqual(resolved.alphaComponent, 1.0, accuracy: 0.001,
                       "工具页表面必须不透明，否则面板光晕会整片透出来")
    }
}
