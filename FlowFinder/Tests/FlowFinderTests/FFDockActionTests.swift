import AppKit
import XCTest

@testable import FlowFinder

final class FFDockActionTests: XCTestCase {
    func testActionRowVisibilityFollowsSelection() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)

        let entry = FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)
        bar.update(with: [entry])
        XCTAssertFalse(bar.dockActionRowForTesting.isHidden)
        XCTAssertEqual(bar.dockActionButtonsForTesting.count, 4)

        bar.update(with: [])
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)
    }

    func testActionButtonsInvokeCallbacks() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        bar.update(with: [FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)])

        var open = 0, copy = 0, move = 0, more = 0
        bar.onDockOpen = { open += 1 }
        bar.onDockCopy = { copy += 1 }
        bar.onDockMove = { move += 1 }
        bar.onDockMore = { more += 1 }

        let buttons = bar.dockActionButtonsForTesting
        buttons[0].performClick(nil)
        buttons[1].performClick(nil)
        buttons[2].performClick(nil)
        buttons[3].performClick(nil)

        XCTAssertEqual([open, copy, move, more], [1, 1, 1, 1])
    }

    func testNarrowDockKeepsTwoMainActionsAndMore() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 380, height: 132))
        bar.setDockNarrow(true)
        XCTAssertTrue(bar.isDockNarrowForTesting)
        XCTAssertFalse(bar.dockActionButtonsForTesting[0].isHidden)
        XCTAssertFalse(bar.dockActionButtonsForTesting[1].isHidden)
        XCTAssertTrue(bar.dockActionButtonsForTesting[2].isHidden)
        XCTAssertFalse(bar.dockActionButtonsForTesting[3].isHidden)

        bar.setDockNarrow(false)
        XCTAssertFalse(bar.dockActionButtonsForTesting[2].isHidden)
    }

    func testActionButtonsHaveAccessibilityLabels() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        let labels = bar.dockActionButtonsForTesting.compactMap { $0.accessibilityLabel() }
        XCTAssertEqual(labels, ["打开", "复制", "移动到另一栏", "更多"])
    }
}
