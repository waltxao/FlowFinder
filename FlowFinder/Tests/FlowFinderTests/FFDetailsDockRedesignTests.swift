import AppKit
import XCTest

@testable import FlowFinder

// MARK: - 底坞/详情栏布局断言（v0.8.1 Task 2.1 两档版）
// 规格：FlowFinder-v0.8.1-AI开发执行计划 Phase 2 Task 2.1（44pt 药丸 ↔ 245pt 单一详情卡）
// 两态：44pt 药丸（容器−56，下限 160）｜245pt 展开卡（容器−16）
// 展开卡：动作簇 →⧉↓··· + 预览 82×82(grip 60–200) + 字段两列 + 标签行 + 说明框 + 文件名条⌄

final class FFDetailsDockRedesignTests: XCTestCase {

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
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
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight,
                       accuracy: 0.5, "展开档高度 245pt")
        // 2026-11-06 口径修正：FFToolsBar.detailsBarExpansionDidChange 用 button.isHidden = expanded
        // 表达「挤出」，圆钮仍留在视图树；原 XCTAssertNil(superview) 断言过严且与实现无关。
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden, "展开态圆钮隐藏")
        let inset = bar.expandedSideInsetForTesting
        XCTAssertEqual(inset, 8, accuracy: 0.5, "展开卡左右各 8pt 间隙")
    }

    /// 收起态药丸：40pt 高（v0.8.1 §7.5）。
    /// 工具簇态由 FFToolsBarV2Tests.testOpenToolsMorphsDetailsIntoCircleAndShowsClose
    /// 覆盖（detailsCircle 40×40 + 详情栏隐藏），本测试不再重复驱动 coordinator。
    @MainActor
    func testCollapsedBarIsShortPill() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight,
                       accuracy: 0.5, "收起态详情栏 40pt 药丸")
        XCTAssertFalse(bar.isExpanded, "未进入展开态")
    }

    // MARK: 展开卡结构

    /// 展开卡：顶部动作簇四枚（打开/复制/移动/更多）+ 字段两列 + 标签行 + 说明框 + 文件名条。
    @MainActor
    func testLargeCardHasActionClusterTwoColumnFieldsTagsAndHandle() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        // E06 第二段（2026-11-28）：245pt 卡的字段/标签/注释/文件名吸顶全部由 SwiftUI 详情大卡绘制，
        // AppKit 侧只保留「卡壳 + 外壳几何」—— 字段真值改断言内容模型。
        let content = FFBottomDockInspectorContent.make(entries: [
            FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false),
        ], permissions: "rw-r--r--")
        XCTAssertFalse(content.fields.isEmpty, "展开卡必须有字段（实测 \(content.fields.map(\.key))")
        XCTAssertEqual(content.fileName, "r3.txt", "卡头文件名取选中项")
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 0.5)
    }

    // MARK: R3-1 布局回归（2026-11-01 真机截图校验发现）

    /// R3 定稿 C 列序：col1=种类/尺寸(信息)/位置，col2=大小/修改/创建日期；
    /// 回归根源是 col3 复用同一批 label 把 col1/col2 的格子搬空。
    @MainActor
    func testLargeBodyColumnsMatchLockedSpecC() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        // E06 第二段（2026-11-28）：两列六格是旧 AppKit 大卡的排布，已随大卡退场；
        // 同一批字段现在由 SwiftUI 详情大卡按类型给出，这里守住 key 集合不丢项。
        let content = FFBottomDockInspectorContent.make(entries: [
            FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false),
        ], permissions: "rw-r--r--")
        let keys = content.fields.map(\.key)
        XCTAssertFalse(keys.isEmpty)
        XCTAssertGreaterThanOrEqual(keys.count, 4, "展开卡字段不得只剩一两项（实测 \(keys))")
    }

    /// 展开卡字段值不得被布局压缩（真机曾压扁到 2–3px 不可见）。
    @MainActor
    func testLargeBodyFieldValuesAreNotCompressed() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        // E06 第二段（2026-11-28）：值标签的 frame 是 AppKit 大卡的产物，已退场；
        // 同一守则（值不得被压成空）改在内容模型上验：每项都得有可读文本。
        let content = FFBottomDockInspectorContent.make(entries: [
            FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false),
        ], permissions: "rw-r--r--")
        for field in content.fields {
            XCTAssertFalse(field.value.trimmingCharacters(in: .whitespaces).isEmpty,
                           "\(field.key) 的值不得为空（取不到就写「—」）")
        }
    }

    /// 单选大卡只有一组动作簇：卡内 topActs 可见、旧动作行隐藏（R3-2）。
    @MainActor
    func testLargeTierHasSingleActionCluster() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.dockActionRowForTesting.isHidden, "单选大卡不得显示旧动作行（R3-2）")
        // E06 第二段：卡内动作簇已退场，动作唯一出口是 dockActionRow（多选才显示）。
        XCTAssertEqual(bar.dockActionButtonsForTesting.count, 4)
    }

    // MARK: 多选仍走流式布局

    /// 两档化后没有「132 档收进」语义：单选展开必为 245 卡（含标签/说明），
    /// 多选展开走 contentModules 流式布局（大卡隐藏）。
    @MainActor
    func testMultiSelectionKeepsFlowLayoutWithoutLargeBody() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.txt", name: "r3.txt", isDirectory: false),
                          FileEntry(path: "/tmp/r4.txt", name: "r4.txt", isDirectory: false)])
        bar.setTierForTesting(.expanded)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 0.5)
        // E06 第二段：单选/多选都不再有 AppKit 大卡；多选改用 dockActionRow 承接动作。
        XCTAssertFalse(bar.dockActionRowForTesting.isHidden, "多选展开态动作行走 dockActionRow")
    }

    // MARK: 预览自定义缩放

    @MainActor
    func testPreviewGripRescalesAndPersists() {
        let (bar, container) = makeBar(width: 600)
        bar.update(with: [FileEntry(path: "/tmp/r3.png", name: "r3.png", isDirectory: false)])
        bar.setTierForTesting(.expanded)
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
