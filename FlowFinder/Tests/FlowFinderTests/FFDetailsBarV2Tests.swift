import AppKit
import XCTest
@testable import FlowFinder

/// 详情栏策略与行为回归（v0.8.1 Task 2.1 两档版）。
/// 覆盖：两档吸附 / 点击往返 / 图标边长三角夹紧 / 滚动列数 / 全部行可达 / 换行。
final class FFDetailsBarV2Tests: XCTestCase {

    // MARK: - 两档与吸附

    func testTierSnappingUsesMidpoint144Point5() {
        XCTAssertEqual(FFDetailsLayoutPolicy.snapTier(forHeight: 105, paneHeight: 900), .collapsed)
        XCTAssertEqual(FFDetailsLayoutPolicy.snapTier(forHeight: 144.5, paneHeight: 900), .expanded)
        XCTAssertEqual(FFDetailsLayoutPolicy.snapTier(forHeight: 144, paneHeight: 900), .collapsed)
        XCTAssertEqual(FFDetailsLayoutPolicy.snapTier(forHeight: 167, paneHeight: 900), .expanded)
        XCTAssertEqual(FFDetailsLayoutPolicy.snapTier(forHeight: 245, paneHeight: 900), .expanded)
    }

    func testExpandedHeightStaysFixed245() {
        XCTAssertEqual(FFDetailsLayoutPolicy.expandedHeight(forPaneHeight: 900), 245)
        XCTAssertEqual(FFDetailsLayoutPolicy.expandedHeight(forPaneHeight: 400), 245)
        XCTAssertEqual(FFDetailsLayoutPolicy.expandedHeight(forPaneHeight: 190), 158)
    }

    func testClickTogglesBetweenTwoTiers() {
        var state = FFDetailsBarTierState(tier: .collapsed)
        XCTAssertEqual(state.click(), .expanded)
        XCTAssertEqual(state.click(), .collapsed)

        state = FFDetailsBarTierState(tier: .expanded)
        XCTAssertEqual(state.click(), .collapsed)
        XCTAssertEqual(state.click(), .expanded, "收起后再点应回到展开档")
    }

    func testSnapStateFollowsThreshold() {
        var state = FFDetailsBarTierState(tier: .collapsed)
        XCTAssertEqual(state.snap(to: 200, paneHeight: 900), .expanded)
        XCTAssertEqual(state.snap(to: 60, paneHeight: 900), .collapsed)
    }

    // MARK: - 图标尺寸

    func testIconEdgeClampedByTierHeightAndWidth() {
        // 132 档：内容高 100，上下留白 8 → 上限 92
        XCTAssertEqual(FFDetailsLayoutPolicy.iconEdge(setting: 200, columnWidth: 232, contentHeight: 100), 92)
        // 240 档：内容高 216 → 上限 200
        XCTAssertEqual(FFDetailsLayoutPolicy.iconEdge(setting: 200, columnWidth: 232, contentHeight: 216), 200)
        // 列宽限制：132 − 32 = 100
        XCTAssertEqual(FFDetailsLayoutPolicy.iconEdge(setting: 200, columnWidth: 132, contentHeight: 300), 100)
        // 下限 48
        XCTAssertEqual(FFDetailsLayoutPolicy.iconEdge(setting: 20, columnWidth: 232, contentHeight: 300), 48)
    }

    func testIconColumnFollowsEdgeAndCapsAt232() {
        XCTAssertEqual(FFDetailsLayoutPolicy.iconColumnWidth(forEdge: 48), 132)
        XCTAssertEqual(FFDetailsLayoutPolicy.iconColumnWidth(forEdge: 100), 132)
        XCTAssertEqual(FFDetailsLayoutPolicy.iconColumnWidth(forEdge: 200), 232)
    }

    func testStoredIconSizeAllows200() {
        let name = "FFDetailsBarV2Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defaults.set(200.0, forKey: FFUserDefaultsKeys.detailsPreviewSize)
        XCTAssertEqual(FFDetailsLayoutPolicy.storedIconSize(defaults: defaults), 200)
        defaults.set(260.0, forKey: FFUserDefaultsKeys.detailsPreviewSize)
        XCTAssertEqual(FFDetailsLayoutPolicy.storedIconSize(defaults: defaults), 200)
    }

    // MARK: - 滚动与列数

    func testScrollColumnsFollowInfoWidth() {
        XCTAssertEqual(FFDetailsLayoutPolicy.scrollColumnCount(forWidth: 339), 1)
        XCTAssertEqual(FFDetailsLayoutPolicy.scrollColumnCount(forWidth: 340), 2)
        XCTAssertEqual(FFDetailsLayoutPolicy.scrollColumnCount(forWidth: 520), 2)
        XCTAssertEqual(FFDetailsLayoutPolicy.scrollColumnCount(forWidth: 700), 3)
    }

    func testScrollLayoutKeepsEveryRow() {
        let heights = Array(repeating: CGFloat(20), count: 14)
        let narrow = FFDetailsFlowLayout.scrollLayout(itemHeights: heights, availableWidth: 300)
        XCTAssertEqual(narrow.count, 1)
        XCTAssertEqual(narrow.flatMap { $0 }.count, 14)

        let wide = FFDetailsFlowLayout.scrollLayout(itemHeights: heights, availableWidth: 700)
        XCTAssertEqual(wide.flatMap { $0 }.count, 14)
        XCTAssertGreaterThan(wide.count, 1)
    }

    // MARK: - 视图行为

    @MainActor
    func testExpandedInfoShowsSingleDetailCard() {
        // v0.8.1 Task 2.1：展开只有 245pt 单一详情卡，不再读档位偏好。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 400))
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 420, height: 132))
        container.addSubview(bar)
        bar.update(with: FileEntry(path: "/tmp/ff-scroll-demo.pdf", name: "demo.pdf", isDirectory: false))
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        bar.rearrangeFlow()

        XCTAssertEqual(bar.currentTier, .expanded, "展开态只有 expanded 一档")
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 1,
                       "展开卡固定 245pt")
        // E06 第二段（2026-11-28）：详情卡改由 SwiftUI 绘制，AppKit 侧守「245pt 卡片形态」：
        // 卡片态不显示项数状态行，且左右各 8pt 内缩（与收起态药丸互斥）。
        XCTAssertTrue(bar.statusLabelHiddenForTesting, "卡片态不显示项数状态行")
        XCTAssertEqual(bar.expandedSideInsetForTesting, 8, accuracy: 0.5, "卡片左右各 8pt")
    }

    @MainActor
    func testNameAndLocationWrapWithoutFixedWidth() {        let container = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 400))
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 420, height: 132))
        container.addSubview(bar)
        let path = "/tmp/" + String(repeating: "很长的目录名/", count: 6) + "文件.txt"
        let name = String(repeating: "超长文件名", count: 5) + ".txt"
        bar.update(with: FileEntry(path: path, name: name, isDirectory: false))
        bar.isExpanded = true
        bar.layoutSubtreeIfNeeded()
        bar.rearrangeFlow()

        XCTAssertEqual(bar.nameFieldForTesting.maximumNumberOfLines, 0)
        XCTAssertEqual(bar.locationFieldForTesting.maximumNumberOfLines, 0)
        let available = bar.infoAreaSizeForFlow.width
        XCTAssertLessThanOrEqual(bar.nameFieldForTesting.preferredMaxLayoutWidth, available)
        XCTAssertLessThanOrEqual(bar.locationFieldForTesting.preferredMaxLayoutWidth, available)
    }

    @MainActor
    func testLargeIconAutoWidensIconColumn() {
        let bar = ExpandableDetailsBar(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        bar.applyPreviewIconSize(200, persist: false)
        XCTAssertEqual(bar.bigIconSizeForTesting, 200)
        XCTAssertEqual(bar.previewColumnWidthForTesting, 232,
                       "图标 200 时图标区应自动加宽到 232")
    }

    @MainActor
    func testScrollerAndContentInsetsFollowBarHeight() {
        let list = FileListView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        list.setBottomOverlayInset(132)
        // H03（2026-12-01）：浮空量 8 → 12，132 + 12 = 144。
        XCTAssertEqual(list.bottomOverlayInsetForTesting, 144, accuracy: 0.5,
                       "内容底部应让开栏高 + 12pt 浮层边距")
        XCTAssertEqual(list.scrollerBottomInsetForTesting, 144, accuracy: 0.5,
                       "滚动条轨道也应止于栏顶（D-01 C）")

        let grid = FileGridView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        grid.setBottomOverlayInset(240)
        XCTAssertEqual(grid.scrollerBottomInsetForTesting, 252, accuracy: 0.5)
    }
}
