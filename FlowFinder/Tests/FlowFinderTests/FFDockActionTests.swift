import AppKit
import XCTest

@testable import FlowFinder

final class FFDockActionTests: XCTestCase {
    func testActionRowVisibilityFollowsSelection() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)

        let entry = FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)
        bar.update(with: [entry])
        bar.setTierForTesting(.large)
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

@MainActor
final class FFLargeDockCardTests: XCTestCase {
    private var oldTier: Any?
    private var oldPreview: Any?

    override func setUp() {
        super.setUp()
        oldTier = UserDefaults.standard.object(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        oldPreview = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.detailsPreviewSize)
        UserDefaults.standard.set(240.0, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        UserDefaults.standard.set(64.0, forKey: FFUserDefaultsKeys.detailsPreviewSize)
    }

    override func tearDown() {
        if let oldTier {
            UserDefaults.standard.set(oldTier, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        } else {
            UserDefaults.standard.removeObject(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        }
        if let oldPreview {
            UserDefaults.standard.set(oldPreview, forKey: FFUserDefaultsKeys.detailsPreviewSize)
        } else {
            UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.detailsPreviewSize)
        }
        super.tearDown()
    }

    private func makeBar() -> (ExpandableDetailsBar, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 800))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -40),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        container.layoutSubtreeIfNeeded()
        return (bar, container)
    }

    func testLargeCardUsesConfirmedChrome() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.png", name: "case.png", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        bar.rearrangeFlow()

        XCTAssertEqual(bar.tierForTesting, .large)
        XCTAssertEqual(bar.currentHeight, 240, accuracy: 0.5)
        XCTAssertEqual(bar.expandedSideInsetForTesting, 16, accuracy: 0.5)
        XCTAssertEqual(bar.largePreviewSizeForTesting, 110, accuracy: 0.5)
        XCTAssertEqual(bar.bigIconSizeForTesting, 110, accuracy: 0.5)
        XCTAssertTrue(bar.topGripHiddenForTesting, "240 拉手在底部，顶部小白条隐藏")
        XCTAssertTrue(bar.statusLabelHiddenForTesting, "240 底部是药丸拉手，不再显示项数状态行")
        XCTAssertFalse(bar.largeBottomHandleHiddenForTesting)
        XCTAssertEqual(bar.largeHandleNameForTesting, "case.png")
        XCTAssertNotNil(bar.dockActionRowForTesting.superview)
        XCTAssertFalse(bar.dockActionRowForTesting.isHidden)
    }

    func testLargeCardKeepsFourCoreFields() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.largeRowIdentifiersForTesting,
                       ["type", "size", "modified", "tags", "desc"],
                       "240 只保留种类/大小/修改 + 标签 + 说明；名称/位置/创建日期不进入卡片")
    }

    func testLargeBodyRehostsTagsAndDescriptionThenRestores() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.tagsValueSuperviewForTesting === bar.largeTagsHostForTesting)
        XCTAssertTrue(bar.descriptionSuperviewForTesting === bar.largeDescBoxForTesting)

        bar.setTierForTesting(.collapsed)
        XCTAssertTrue(bar.tagsValueSuperviewForTesting === bar.tagsRowSuperviewForTesting)
        XCTAssertTrue(bar.descriptionSuperviewForTesting === bar.descRowSuperviewForTesting)
    }

    func testLeavingLargeRestoresPreviewAndChrome() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.largePreviewSizeForTesting, 110, accuracy: 0.5)

        bar.setTierForTesting(.collapsed)
        XCTAssertEqual(bar.largePreviewSizeForTesting, 64, accuracy: 0.5)
        XCTAssertTrue(bar.largeBottomHandleHiddenForTesting)
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)
    }
}
