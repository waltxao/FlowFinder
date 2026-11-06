import AppKit
import XCTest

@testable import FlowFinder

// MARK: - R3 底坞/详情栏重设计布局断言（2026-11-01 确认稿锁定版）
// 规格：docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md「R3 最终确认稿锁定」
// 三态：默认药丸（全宽−圆钮−8）｜展开卡（全宽，圆钮隐藏）｜工具簇（短药丸 54）
// 240 卡：动作簇 →⧉↓··· + 预览150(grip 60–200) + 字段两列 + 标签行 + 说明框 + 文件名条⌄
// 132 档：预览 96、标签/说明隐藏；短药丸：54 高 = 缩略图42+文件名+⌄

final class FFDetailsDockRedesignTests: XCTestCase {

    private var oldTier: Any?

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
        oldTier = UserDefaults.standard.object(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        UserDefaults.standard.set(240.0, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
    }

    override func tearDown() {
        if let oldTier {
            UserDefaults.standard.set(oldTier, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        } else {
            UserDefaults.standard.removeObject(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        }
        super.tearDown()
    }

    @MainActor
    private func makeBar(width: CGFloat = 600) -> (ExpandableDetailsBar, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 800))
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

    // MARK: 三态宽度规则

    /// 态2 展开：详情卡占满全宽（圆钮隐藏），左右各 8pt 间隙。
    /// 圆钮归 FFToolsModuleCoordinator 管——断言走 coordinator 的 toolButtonForTesting。
    @MainActor
    func testExpandedCardFillsFullWidthAndHidesRoundButton() {
        let (bar, container) = makeBar(width: 600)
        let coordinator = FFToolsModuleCoordinator(
            container: container, detailsBar: bar, side: .right,
            contextProvider: { nil })
        coordinator.install()
        bar.update(with: [FileEntry(path: "/tmp/r3.png", name: "r3.png", isDirectory: false)])
        bar.isExpanded = true
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, 240, accuracy: 0.5, "240 档高度")
        XCTAssertNil(coordinator.toolButtonForTesting.superview,
                     "展开态圆钮应被挤出（superview 为 nil）")
        let inset = bar.expandedSideInsetForTesting
        XCTAssertEqual(inset, 8, accuracy: 0.5, "展开卡左右各 8pt 间隙")
    }

    /// 态3 工具簇：详情栏缩回 54 短药丸（缩略图 42 + 文件名 + ⌄）。
    @MainActor
    func testToolsClusterCollapsesBarToShortPill() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, 54, accuracy: 0.5, "工具簇态详情栏缩回 54 短药丸")
        XCTAssertTrue(bar.shortPillShowsFileNameForTesting, "短药丸保留文件名（非纯图标圆）")
    }

    // MARK: 240 卡结构

    /// 240 卡：顶部动作簇四枚（打开/复制/下载/更多）+ 字段两列四组 + 标签行 + 说明框 + 文件名条。
    @MainActor
    func testLargeCardHasActionClusterTwoColumnFieldsTagsAndHandle() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        // R3 确认稿：动作簇四枚（打开/复制/移动/更多），target/action 由 setupLargeCardChrome 接线。
        XCTAssertEqual(bar.actionClusterButtonsForTesting?.count, 4,
                       "顶部动作簇四枚：打开/复制/移动/更多")
        XCTAssertTrue(bar.hasTwoColumnFieldsForTesting, "字段区两列")
        XCTAssertTrue(bar.hasTagsRowForTesting, "240 卡含标签行")
        XCTAssertTrue(bar.hasDescriptionBoxForTesting, "240 卡含说明框")
        XCTAssertTrue(bar.hasFileNameHandleForTesting, "底部文件名条含 ⌄ 收起")
    }

    // MARK: R3-1 布局回归（2026-11-01 真机截图校验发现）

    /// R3 定稿 C 列序：col1=种类/尺寸(信息)/位置，col2=大小/修改/创建日期；
    /// 回归根源是 col3 复用同一批 label 把 col1/col2 的格子搬空。
    @MainActor
    func testLargeBodyColumnsMatchLockedSpecC() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.largeBodyColumnCaptionsForTesting,
                       [["种类", "信息", "位置"], ["大小", "修改", "创建日期"]])
        XCTAssertEqual(bar.largeBodyValueLabelsForTesting.count, 6,
                       "六个 value label 全部挂在视图树里（未被隐藏列搬走）")
    }

    /// 240 卡字段值不得被布局压缩（真机曾压扁到 2–3px 不可见）。
    @MainActor
    func testLargeBodyFieldValuesAreNotCompressed() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        for label in bar.largeBodyValueLabelsForTesting {
            XCTAssertGreaterThanOrEqual(label.frame.height, 10,
                                        "\(label.stringValue) 值标签被布局压缩（h=\(label.frame.height)）")
        }
    }

    /// 单选大卡只有一组动作簇：卡内 topActs 可见、旧动作行隐藏（R3-2）。
    @MainActor
    func testLargeTierHasSingleActionCluster() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡不得显示旧动作行（R3-2）")
        XCTAssertFalse(bar.largeBodyHiddenForTesting)
        XCTAssertEqual(bar.actionClusterButtonsForTesting?.count, 4)
    }

    // MARK: 132 档同构收进

    @MainActor
    func testStandardTierCollapsesTagsAndDescription() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.standard)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, 132, accuracy: 0.5, "132 档高度")
        XCTAssertFalse(bar.hasTagsRowForTesting, "132 档标签行收进")
        XCTAssertFalse(bar.hasDescriptionBoxForTesting, "132 档说明框收进")
    }

    // MARK: 预览自定义缩放

    @MainActor
    func testPreviewGripRescalesAndPersists() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.png", name: "r3.png", isDirectory: false)])
        bar.setTierForTesting(.large)
        container.layoutSubtreeIfNeeded()

        bar.setPreviewSizeForTesting(180)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.largePreviewSizeForTesting, 180, accuracy: 0.5, "grip 缩放生效")

        bar.setPreviewSizeForTesting(40)
        XCTAssertEqual(bar.largePreviewSizeForTesting, 60, accuracy: 0.5, "下限 60")
        bar.setPreviewSizeForTesting(500)
        XCTAssertEqual(bar.largePreviewSizeForTesting, 200, accuracy: 0.5, "上限 200")
    }
}
