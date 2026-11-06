import AppKit
import XCTest

@testable import FlowFinder

final class FFDockActionTests: XCTestCase {
    // 前提受控：ExpandableDetailsBar 的展开档位记忆读共享偏好域（com.flowfinder.native，
    // 与真机副本同 bundle id）。本类大量测试经 makeBar()/isExpanded 依赖「展开到 .large」，
    // 真机把 FFDetailsBarLastExpandedTier 写成 132 时这些测试会集体转红（2026-11-01 全量教训）。
    // 类内固定为 240，结束恢复。
    private var oldLastExpandedTier: Any?

    override func setUp() {
        super.setUp()
        oldLastExpandedTier = UserDefaults.standard.object(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        UserDefaults.standard.set(240.0, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
    }

    override func tearDown() {
        if let oldLastExpandedTier {
            UserDefaults.standard.set(oldLastExpandedTier, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        } else {
            UserDefaults.standard.removeObject(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        }
        super.tearDown()
    }

    func testActionRowVisibilityFollowsSelection() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)

        let entry = FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)
        // R3-2（2026-11-01）：单选大卡由卡内动作簇（topActs）负责，旧动作行只在多选展开态显示
        bar.update(with: [entry])
        bar.setTierForTesting(.large)
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡不再显示旧动作行")
        XCTAssertEqual(bar.actionClusterButtonsForTesting?.count, 4)

        bar.update(with: [entry, FileEntry(path: "/tmp/b.txt", name: "b.txt", isDirectory: false)])
        XCTAssertFalse(bar.dockActionRowForTesting.isHidden, "多选展开态保留旧动作行")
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

        let buttons = (bar.actionClusterButtonsForTesting ?? []).compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 4)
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
        // R3 卡内动作簇同步隐藏「移动」
        let topButtons = (bar.actionClusterButtonsForTesting ?? []).compactMap { $0 as? NSButton }
        XCTAssertEqual(topButtons.count, 4)
        XCTAssertTrue(topButtons[2].isHidden)

        bar.setDockNarrow(false)
        XCTAssertFalse(bar.dockActionButtonsForTesting[2].isHidden)
        XCTAssertFalse(topButtons[2].isHidden)
    }

    func testActionButtonsHaveAccessibilityLabels() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        let labels = (bar.actionClusterButtonsForTesting ?? []).compactMap { $0.accessibilityLabel() }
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
        XCTAssertEqual(bar.expandedSideInsetForTesting, 8, accuracy: 0.5, "R3 三态宽度：展开卡左右各 8")
        XCTAssertEqual(bar.largePreviewSizeForTesting, 110, accuracy: 0.5)
        XCTAssertEqual(bar.bigIconSizeForTesting, 110, accuracy: 0.5)
        XCTAssertTrue(bar.topGripHiddenForTesting, "240 拉手在底部，顶部小白条隐藏")
        XCTAssertTrue(bar.statusLabelHiddenForTesting, "240 底部是药丸拉手，不再显示项数状态行")
        XCTAssertFalse(bar.largeBottomHandleHiddenForTesting)
        XCTAssertEqual(bar.largeHandleNameForTesting, "case.png")
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡动作由卡内簇负责")
        XCTAssertEqual(bar.actionClusterButtonsForTesting?.count, 4)
        XCTAssertFalse(bar.largeBodyHiddenForTesting)
    }

    func testLargeCardShowsAllFieldsForR35() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        // D1 修复（R-35）：240 档不再裁剪为「四核心字段」，展开态全部 8 字段可见——
        // 旧断言（type/size/modified/tags/desc）描述的确认稿 A 设计已被推翻。
        XCTAssertEqual(bar.largeRowIdentifiersForTesting,
                       ["name", "type", "size", "location", "created", "modified", "tags", "desc"],
                       "240 档按 R-35 显示全部 8 字段：名称/种类/大小/位置/创建日期/修改/标签/说明")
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
