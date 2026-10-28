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
}
