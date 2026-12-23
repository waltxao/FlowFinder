import AppKit
import Defaults
import XCTest
@testable import FlowFinder

final class FF02SidebarDeckColumnsRedesignTests: XCTestCase {

    // MARK: - Batch 1: 现代访达侧边栏默认值

    func testSidebarHighlightStyleDefaultsToNeutral() {
        let key = Defaults.Keys.sidebarHighlightStyle
        let original = Defaults[key]
        defer { Defaults[key] = original }
        Defaults.reset(key)
        XCTAssertEqual(Defaults[key], "neutral", "侧边栏选中高亮默认必须为中性灰阶（Finder 风格）")
    }

    // MARK: - Batch 2: 露边薄纸纯 2D 反馈（无悬浮圆钮、无 3D 透视）

    func testDeckPeekMetricsAndHoverPressOffsets() {
        XCTAssertEqual(FFDeckPeekMetrics.minHitWidth, 32)
        XCTAssertEqual(FFDeckPeekMetrics.hoverPeekOffset, 2.5, accuracy: 0.001)
        XCTAssertEqual(FFDeckPeekMetrics.pressInsetOffset, 1.5, accuracy: 0.001)
        XCTAssertEqual(FFDeckPeekMetrics.fadeDuration, 0.16, accuracy: 0.001)
    }

    func testUnderCardHoverAndPressUsePure2DTranslation() {
        let rightCard = FFUnderCardView(depth: 1)
        rightCard.facingEdge = .right
        rightCard.applyDepth(animated: false)
        XCTAssertEqual(rightCard.layer?.transform.m34 ?? 0, 0, accuracy: 0.00001, "禁止 3D 透视")
        XCTAssertEqual(rightCard.layer?.transform.m41 ?? 0, 0, accuracy: 0.001)

        rightCard.setHovering(true)
        XCTAssertEqual(rightCard.layer?.transform.m34 ?? 0, 0, accuracy: 0.00001)
        XCTAssertEqual(rightCard.layer?.transform.m41 ?? 0, -FFDeckPeekMetrics.hoverPeekOffset, accuracy: 0.01,
                       "右侧 d1 纸片悬停向左外探")

        rightCard.setPressed(true)
        XCTAssertEqual(rightCard.layer?.transform.m34 ?? 0, 0, accuracy: 0.00001)
        XCTAssertEqual(rightCard.layer?.transform.m41 ?? 0, FFDeckPeekMetrics.pressInsetOffset, accuracy: 0.01,
                       "右侧 d1 纸片按下向右内收")

        let leftCard = FFUnderCardView(depth: 1)
        leftCard.facingEdge = .left
        leftCard.setHovering(true)
        XCTAssertEqual(leftCard.layer?.transform.m41 ?? 0, FFDeckPeekMetrics.hoverPeekOffset, accuracy: 0.01,
                       "左侧 d1 纸片悬停向右外探")
        leftCard.setPressed(true)
        XCTAssertEqual(leftCard.layer?.transform.m41 ?? 0, -FFDeckPeekMetrics.pressInsetOffset, accuracy: 0.01,
                       "左侧 d1 纸片按下向左内收")

        let deepCard = FFUnderCardView(depth: 2)
        deepCard.facingEdge = .right
        deepCard.setHovering(true)
        deepCard.setPressed(true)
        XCTAssertEqual(deepCard.layer?.transform.m41 ?? 0, 0, accuracy: 0.001,
                       "depth > 1 的底层纸片不应随悬停/按压位移")
    }

    func testPeekHitViewKeepsChevronHookAndPanelRegion() {
        let left = FFDeckPeekHitView(side: .left)
        let right = FFDeckPeekHitView(side: .right)
        XCTAssertEqual(left.chevronText, "\u{2039}")
        XCTAssertEqual(right.chevronText, "\u{203A}")
        XCTAssertEqual(left.ffRegion, .panel)
        XCTAssertEqual(right.ffRegion, .panel)
        XCTAssertFalse(left.isHovering)
        XCTAssertFalse(right.isHovering)
    }

    // MARK: - Batch 3: 顶部栏 1/2/3 栏开关签名与受控属性

    func testRightClusterRenderSignatureTracksEffectiveColumns() {
        let a = FFGlobalTopBar.RightClusterRenderSignature(
            isOverviewActive: false,
            autoFoldedRightIDs: [],
            maxAllowedColumns: 3,
            effectiveColumns: 2,
            isSearchExpanded: false,
            isAppearanceExpanded: false,
            searchFieldWidth: 264,
            topBarCustomOrder: [],
            topBarMoreOrder: [],
            uiSizeLevel: "standard",
            appearanceMode: 0
        )
        let b = FFGlobalTopBar.RightClusterRenderSignature(
            isOverviewActive: false,
            autoFoldedRightIDs: [],
            maxAllowedColumns: 3,
            effectiveColumns: 3,
            isSearchExpanded: false,
            isAppearanceExpanded: false,
            searchFieldWidth: 264,
            topBarCustomOrder: [],
            topBarMoreOrder: [],
            uiSizeLevel: "standard",
            appearanceMode: 0
        )
        XCTAssertNotEqual(a, b, "effectiveColumns 变化必须触发右簇重渲染")
    }

    func testRightClusterViewStoresColumnSwitcherState() {
        var selected: Int?
        let view = FFTopBarRightClusterView(
            effectiveColumns: 2,
            maxAllowedColumns: 3,
            onSelectColumns: { selected = $0 }
        )
        XCTAssertEqual(view.effectiveColumns, 2)
        XCTAssertEqual(view.maxAllowedColumns, 3)
        view.onSelectColumns(3)
        XCTAssertEqual(selected, 3)
    }

    @MainActor
    func testColumnCapacityFollowsStageOnShrinkAndExpansion() {
        for (width, columns) in [(1370,3),(1369,2),(1160,2),(818,2),(817,1),(500,1),(818,2),(1370,3)] {
            XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: CGFloat(width), cards: 5), columns)
        }
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 1550, cards: 1), 4)
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 1549, cards: 4), 3)
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 1598, cards: 5), 4)
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 770, cards: 1), 2)
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 769, cards: 2), 1)
        XCTAssertEqual(MainWindowController.columnCapacity(stageWidth: 1370, cards: 1), 3)
    }

    @MainActor
    func testLiveColumnHostUpdatesAsWindowShrinksAndGrows() throws {
        let c = MainWindowController(startsWithSinglePane: false, showImmediately: false, runsSelfTests: false)
        defer { c.endDeckTakeover(); c.close() }
        let window = try XCTUnwrap(c.window)
        let bar = try XCTUnwrap(c.globalTopBar)
        for (width, options) in [(2200,[1,2,3,4]), (1300,[1,2]), (720,[]), (1300,[1,2]), (2200,[1,2,3,4])] {
            window.setFrame(NSRect(x: 0, y: 0, width: CGFloat(width), height: 800), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
            c.relayoutCardDeck()
            bar.layoutSubtreeIfNeeded()
            let host = try XCTUnwrap(bar.rightClusterHostForTesting)
            XCTAssertEqual(FFTopBarColumnSwitcherCapsule.options(for: host.currentContent.maxAllowedColumns),
                           options, "window=\(width) stage=\(c.expectedStageSize().width)")
        }
    }
}
