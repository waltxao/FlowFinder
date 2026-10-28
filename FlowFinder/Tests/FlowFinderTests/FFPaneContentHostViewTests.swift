import AppKit
import XCTest

@testable import FlowFinder

final class FFPaneContentHostViewTests: XCTestCase {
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
}

final class FFPaneContentHostIntegrationTests: XCTestCase {
    private func makeController() -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    func testToolTabSwitchesPaneToToolContentAndFileTabRestores() {
        let controller = makeController()
        defer { controller.close() }
        guard let store = controller.leftTabsStore else { return XCTFail("缺少左栏标签") }
        guard let host = controller.leftContentHost else { return XCTFail("缺少内容宿主") }

        var file = PaneTabSession(state: PaneState(path: "/tmp/alpha"))
        var tool = PaneTabSession(state: PaneState(path: "/tmp/alpha"))
        tool.content = .tool(.settings)
        store.replaceAll([file, tool], activeIndex: 1)
        controller.applyActiveTabContent(side: .left)

        XCTAssertTrue(host.isShowingTool)
        XCTAssertTrue(controller.leftDetailsBarForTesting?.isHidden ?? false)

        file.content = .files
        store.replaceAll([file, tool], activeIndex: 0)
        controller.applyActiveTabContent(side: .left)

        XCTAssertFalse(host.isShowingTool)
        XCTAssertFalse(controller.leftDetailsBarForTesting?.isHidden ?? true)
    }

    func testRightPaneHasItsOwnHost() {
        let controller = makeController()
        defer { controller.close() }
        XCTAssertNotNil(controller.leftContentHost)
        XCTAssertNotNil(controller.rightContentHost)
        XCTAssertFalse(controller.leftContentHost === controller.rightContentHost)
    }

    /// 回归：详情坞宿主低于内容裁切层时，整张展开卡片会被文件列表盖住（看起来像空白）。
    func testDockDetailsHostStaysAboveContentClipAndGlassShell() {
        let controller = makeController()
        defer { controller.close() }
        guard let bar = controller.leftDetailsBarForTesting,
              let host = bar.superview,
              let pane = host.superview else {
            return XCTFail("缺少左栏详情坞宿主")
        }
        let siblings = pane.subviews
        guard let hostIndex = siblings.firstIndex(where: { $0 === host }) else {
            return XCTFail("详情坞宿主不在操作区容器内")
        }
        let clipIndices = siblings.indices.filter { siblings[$0] is FFPaneContentClipView }
        XCTAssertFalse(clipIndices.isEmpty, "缺少内容裁切层")
        for index in clipIndices {
            XCTAssertGreaterThan(hostIndex, index, "详情坞宿主必须在内容裁切层之上")
        }
        if let toolButton = controller.leftToolsModuleForTesting?.button {
            var topmost: NSView? = toolButton
            while let current = topmost, current.superview !== pane {
                topmost = current.superview
            }
            if let glassView = topmost, let glassIndex = siblings.firstIndex(where: { $0 === glassView }) {
                XCTAssertGreaterThan(hostIndex, glassIndex, "详情坞宿主必须在玻璃容器之上")
            }
        }
    }
}
