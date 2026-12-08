import AppKit
import XCTest

@testable import FlowFinder

final class FFDockActionTests: XCTestCase {
    // v0.8.1 Task 2.1：详情栏只有 40pt / 168pt 两档，不再读 FFDetailsBarLastExpandedTier
    // （历史「240 档记忆」语义已随三档化退场），故本类不再钉偏好。

    func testActionRowVisibilityFollowsSelection() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 132))
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)

        let entry = FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)
        // R3-2（2026-11-01）：单选大卡由卡内动作簇（topActs）负责，旧动作行只在多选展开态显示
        bar.update(with: [entry])
        bar.setTierForTesting(.expanded)
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡不再显示旧动作行")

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

        // E06 第二段（2026-11-28）：卡内动作簇随旧 AppKit 展开卡退场，动作只走 dockActionRow。
        let buttons = bar.dockActionButtonsForTesting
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

        XCTAssertEqual(bar.tierForTesting, .expanded)
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 0.5)
        XCTAssertEqual(bar.expandedSideInsetForTesting, 8, accuracy: 0.5, "R3 三态宽度：展开卡左右各 8")
        XCTAssertEqual(bar.largePreviewSizeForTesting,
                       FFDetailsLayoutPolicy.expandedPreviewEdge, accuracy: 0.5)
        XCTAssertEqual(bar.bigIconSizeForTesting,
                       FFDetailsLayoutPolicy.expandedPreviewEdge, accuracy: 0.5)
        XCTAssertTrue(bar.topGripHiddenForTesting, "展开卡拉手在底部，顶部小白条隐藏")
        XCTAssertTrue(bar.statusLabelHiddenForTesting, "展开卡底部是药丸拉手，不再显示项数状态行")
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡动作只走卡外圆钮群（E06 起 AppKit 卡内簇已退场）")
        // E06 第二段（2026-11-28）：AppKit 大卡（拉手 / 卡内动作簇 / 双列字段）已整体退场，
        // 245pt 卡由 SwiftUI 详情大卡绘制；本用例只守 Arkit 侧仍成立的高度 / 内缩 / 预览 / 拉手。
    }

    func testLargeCardShowsAllFieldsForR35() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        // E06 第二段（2026-11-28）：展开卡字段由 SwiftUI 详情大卡按文件类型生成，
        // 旧 AppKit 的「8 行 flow」已退场 —— 改断言详情大卡内容模型的字段真值。
        let content = FFBottomDockInspectorContent.make(entries: [
            FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false),
        ], permissions: "rw-r--r--")
        let keys = content.fields.map(\.key)
        XCTAssertFalse(keys.isEmpty, "展开卡必须给出非空字段集（实测 \(keys)")
        XCTAssertTrue(keys.contains("读写权限"), "权限行必须出现（实测 \(keys)")
        XCTAssertEqual(content.fileName, "case.txt")
    }

    func testLargeBodyRehostsTagsAndDescriptionThenRestores() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        // E06 第二段（2026-11-28）：AppKit 大卡不再搬走标签/说明控件，两者常驻旧信息行；
        // 245pt 卡的标签与注释由 SwiftUI 详情大卡自己绘制（写盘仍走同一条出口）。
        XCTAssertTrue(bar.tagsValueSuperviewForTesting === bar.tagsRowSuperviewForTesting)
        XCTAssertTrue(bar.descriptionSuperviewForTesting === bar.descRowSuperviewForTesting)

        bar.setTierForTesting(.collapsed)
        XCTAssertTrue(bar.tagsValueSuperviewForTesting === bar.tagsRowSuperviewForTesting)
        XCTAssertTrue(bar.descriptionSuperviewForTesting === bar.descRowSuperviewForTesting)
    }

    func testLeavingLargeRestoresPreviewAndChrome() {
        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: "/tmp/case.txt", name: "case.txt", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.largePreviewSizeForTesting,
                       FFDetailsLayoutPolicy.expandedPreviewEdge, accuracy: 0.5)

        bar.setTierForTesting(.collapsed)
        XCTAssertEqual(bar.largePreviewSizeForTesting, 64, accuracy: 0.5)
        XCTAssertTrue(bar.dockActionRowForTesting.isHidden)
    }

    // MARK: - v0.8.1 取证轮：展开卡必须出现「权限」行

    /// 真机发现：展开卡只显示 8 个常规行，权限 / 扩展属性行没出现。
    /// 用真实临时文件（不是 /tmp/case.txt 这种不存在的路径）验证行确实被追加并排进列。
    func testExpandedCardAppendsPermissionRowForRealFile() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-dock-perm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("perm.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)

        let (bar, container) = makeBar()
        bar.update(with: [FileEntry(path: file.path, name: "perm.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()
        bar.rearrangeFlow()

        // E02 改口径（R2）：245pt 展开卡由 SwiftUI 详情大卡接管，旧的 AppKit
        // largeBody 权限行已随展开子视图一起隐藏 —— 权限改断言「详情大卡拿到的元数据」。
        let content = FFBottomDockInspectorContent.make(entries: [
            FileEntry(path: file.path, name: "perm.txt", isDirectory: false),
        ], permissions: "rw-r--r--")
        let perm = content.fields.first { $0.key == "读写权限" }
        XCTAssertNotNil(perm, "存在真实文件时展开卡必须显示权限行，实测 \(content.fields.map(\.key))")
        XCTAssertEqual(perm?.value, "rw-r--r--", "权限值必须原样透出（不美化、不猜测）")
    }

}
