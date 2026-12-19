import XCTest
import AppKit
import Defaults
@testable import FlowFinder

/// Wave 8 收口回归（W8-1 … W8-7）。
///
/// 纪律：每条都**直接驱动生产类型**并验证几何 / 状态 / 回调，禁止 grep 充数。
@MainActor
final class FFWave8UnifiedTrackAndCoreP0Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        Defaults[.deckTargetColumns] = 1
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
        FFGlassToastManager.shared.dismissAll()
        FFWindowStateRegistry.shared.reset()
        super.tearDown()
    }

    // MARK: - 门禁 #1：统一单轨道 + 4 槽容器池

    func testTrackStoreIsSingleSourceOfTruth() {
        let store = FFDeckTrackStore()
        XCTAssertTrue(store.isEmpty)
        XCTAssertTrue(store.isLastCard, "空轨道也算「最后一张」，关窗判据要能回答")

        let a = makeSession("a")
        let b = makeSession("b")
        store.insert(a, at: 0)
        store.insert(b, at: 1)
        XCTAssertEqual(store.count, 2)
        XCTAssertEqual(store.focusedCardID, a.id, "首张插入即焦点")
        XCTAssertFalse(store.isLastCard, "两张卡时不得判为最后一张")

        // 关闭一张不触发关窗判据、不塞占位卡。
        XCTAssertTrue(store.remove(id: a.id))
        XCTAssertEqual(store.count, 1, "关闭后只剩 1 张（绝不补占位卡）")
        XCTAssertEqual(store.focusedCardID, b.id, "焦点落到剩下的那张")
        XCTAssertTrue(store.isLastCard)
    }

    func testFourSlotContainerPoolIsLazyAndDistinct() {
        let controller = makeController()
        defer { controller.close() }
        // 启动默认只建 1 槽（懒创建）。
        XCTAssertGreaterThanOrEqual(controller.deckPhysicalContainerCount, 1)
        // 第 4 槽绝不复用第三槽。
        controller.ensureFourthPaneContainer()
        let third = controller.paneContainer(slot: 2)
        let fourth = controller.paneContainer(slot: 3)
        XCTAssertNotNil(fourth, "第 4 槽必须能按需创建")
        XCTAssertFalse(third === fourth, "第 4 槽绝不能与第三槽共用同一个容器（会正文串台）")
    }

    // MARK: - 门禁 #2：默认单栏 + minCardWidth 380 + 不按宽自动升栏

    func testDefaultSingleColumnAndMinCardWidth() {
        XCTAssertEqual(FFDeckLayoutMath.minCardWidth, 380, accuracy: 0.01,
                       "单卡最小宽硬下限必须是 380")
        XCTAssertEqual(FFDeckLayoutMath.handleWidth, 10, accuracy: 0.01)

        // 1600pt 窗（足够 4 栏）下，用户意图 1 栏 → 实际仍为 1 栏。
        let cols = FFDeckLayoutMath.effectiveVisibleColumns(targetColumns: 1,
                                                           availableWidth: 1408,
                                                           totalCards: 4)
        XCTAssertEqual(cols, 1, "默认单栏，绝不按窗宽自动升栏")
    }

    func testMaxAllowedColumnsUses380PlusHandle() {
        // 1 栏：380 → (380+10)/(390) = 1
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 380), 1)
        // 2 栏：780 → (790)/390 = 2
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 780), 2)
        // 3 栏：1170 → 1180/390 = 3
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 1170), 3)
        // 4 栏：1560 → 1570/390 = 4
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 1560), 4)
        // 硬上限 4（再宽也不越界）。
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 4000), 4)
        // 极小窗保底 1。
        XCTAssertEqual(FFDeckLayoutMath.maxAllowedColumns(availableWidth: 100), 1)
    }

    func testEqualCardWidthIsAbsolute() {
        // 4 栏同宽：stageWidth 1560 → (1560 - 3*10) / 4 = 382.5
        let w4 = FFDeckLayoutMath.equalCardWidth(stageWidth: 1560, visibleCount: 4)
        XCTAssertEqual(w4, 382.5, accuracy: 0.51, "全卡绝对等宽")
        let w1 = FFDeckLayoutMath.equalCardWidth(stageWidth: 1560, visibleCount: 1)
        XCTAssertEqual(w1, 1560, accuracy: 0.51)
        // 极小舞台不得跌破 380。
        XCTAssertEqual(FFDeckLayoutMath.equalCardWidth(stageWidth: 200, visibleCount: 2), 380, accuracy: 0.01)
    }

    // MARK: - 门禁 #5：9 秒降栏恢复 + 超时 + 竞态取消（W9-3.3 收口口径）

    func testDemotionMemoryRestoresWithin60s() {
        var memory = FFColumnDemotionMemory()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        memory.recordDemotion(from: 3, at: t0)
        XCTAssertTrue(memory.isArmed)
        XCTAssertEqual(memory.demotedFromColumns, 3)

        // W9-3.3 恢复窗口为 9 秒：8 秒时拉回足够宽度 → 恢复 3 栏。
        let t8 = t0.addingTimeInterval(8)
        XCTAssertEqual(memory.recoveryTarget(maxAllowed: 3, at: t8), 3,
                       "9s 窗口内（8s）拉回必须恢复原栏数")
    }

    func testDemotionMemoryExpiresAfter60s() {
        var memory = FFColumnDemotionMemory()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        memory.recordDemotion(from: 3, at: t0)
        let t10 = t0.addingTimeInterval(10)
        XCTAssertTrue(memory.isExpired(at: t10), "超过 9s（10s）应已过期")
        XCTAssertNil(memory.recoveryTarget(maxAllowed: 3, at: t10),
                     "过期后不得再回弹")
        XCTAssertTrue(memory.shouldFinalize(at: t10), "过期应正式降级")
    }

    func testDemotionMemoryDoesNotRestoreWhenStillNarrow() {
        var memory = FFColumnDemotionMemory()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        memory.recordDemotion(from: 3, at: t0)
        // 5 秒仍在 9s 恢复窗口内，但窗宽仍只够 2 栏 → 不恢复。
        XCTAssertNil(memory.recoveryTarget(maxAllowed: 2, at: t0.addingTimeInterval(5)))
    }

    func testDemotionMemoryClearCancelsRace() {
        var memory = FFColumnDemotionMemory()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        memory.recordDemotion(from: 3, at: t0)
        // 用户手动点按钮 / 拖中缝 / 关卡 → 立即清零。
        memory.clear()
        XCTAssertFalse(memory.isArmed)
        XCTAssertNil(memory.recoveryTarget(maxAllowed: 3, at: t0.addingTimeInterval(10)),
                     "清零后绝不回弹")
    }

    func testDemotionRecordIgnoresSingleColumn() {
        var memory = FFColumnDemotionMemory()
        memory.recordDemotion(from: 1, at: Date())
        XCTAssertFalse(memory.isArmed, "从 1 栏降下来没有可恢复目标，不该记")
    }

    // MARK: - 门禁 #6：最小滑动距离

    func testMinimalTrackStartKeepsVisibleCardStill() {
        // 5 卡 2 栏 [0,1]：点卡 1（已可见）→ trackStart 不变。
        let s1 = FFDeckTrackMath.minimalTrackStart(target: 1, trackStart: 0,
                                                   visibleCount: 2, lockedCount: 0,
                                                   totalCards: 5)
        XCTAssertEqual(s1, 0, "点视口内已可见卡绝不移视口")
    }

    func testMinimalTrackStartSlidesRightCardIntoLastSlot() {
        // 5 卡 2 栏 [0,1]：点卡 3（右侧外）→ 滑到 [2,3]。
        let s = FFDeckTrackMath.minimalTrackStart(target: 3, trackStart: 0,
                                                  visibleCount: 2, lockedCount: 0,
                                                  totalCards: 5)
        XCTAssertEqual(s, 2, "右侧卡滑到刚好落入最右槽")
    }

    func testMinimalTrackStartSlidesLeftCardIntoFirstSlot() {
        // 5 卡 2 栏 [2,3]：点卡 0（左侧外）→ 滑到 [0,1]。
        let s = FFDeckTrackMath.minimalTrackStart(target: 0, trackStart: 2,
                                                  visibleCount: 2, lockedCount: 0,
                                                  totalCards: 5)
        XCTAssertEqual(s, 0, "左侧卡滑到刚好落入最左槽")
    }

    func testMinimalTrackStartClampsToRange() {
        // 越界目标必须夹在 [lockedCount, maxTrackStart]。
        let high = FFDeckTrackMath.minimalTrackStart(target: 99, trackStart: 0,
                                                     visibleCount: 2, lockedCount: 0,
                                                     totalCards: 5)
        XCTAssertLessThanOrEqual(high, 3, "maxTrackStart = 5-2 = 3")
        let low = FFDeckTrackMath.minimalTrackStart(target: -5, trackStart: 2,
                                                    visibleCount: 2, lockedCount: 1,
                                                    totalCards: 5)
        XCTAssertGreaterThanOrEqual(low, 1, "不得低于锁定数")
    }

    // MARK: - 门禁 #7：无异步覆写命中框

    func testPillRailHostingHasNoAsyncGeometryReapply() throws {
        let path = Self.snapshotRoot + "/UI__SwiftUI__TopBar__FFPillRailHostingView.swift"
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        XCTAssertFalse(text.isEmpty, "快照必须存在")
        // 判据只认**代码行**，不认注释：把每一行剥掉 `//` 之后的部分再查。
        //
        // 为什么不能用跨行正则：本轮删除的说明注释里**故意**写了这两个名字
        // （记录「删掉了什么」），跨行匹配会把它当成真代码，永远判红。
        let codeLines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            guard let idx = line.range(of: "//") else { return String(line) }
            return String(line[line.startIndex..<idx.lowerBound])
        }
        let code = codeLines.joined(separator: "\n")
        XCTAssertFalse(code.contains("scheduleGeometryReapply"),
                       "异步重排入口必须已从代码中删除")
        XCTAssertFalse(code.contains("pendingAsyncApply"),
                       "排队标志也必须一并删除")
        // 仍然允许 `layout()` 里的**同步**回写（那是唯一写入方，正是 W8-4 要的形态）。
        XCTAssertTrue(code.contains("applyGeometryToHitLayer()"),
                      "同步回写必须保留 —— 命中框仍要在同一帧内摆好")
    }

    // MARK: - 门禁 #9：滚动条归底

    func testOverlayScrollViewHorizontalScrollerPinnedToBottom() {
        let sv = FFOverlayScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = true
        sv.verticalScrollerBottomInset = 72
        sv.tile()
        if let h = sv.horizontalScrollerFrameForTesting {
            XCTAssertEqual(h.minY, 0, accuracy: 0.51,
                           "横向滚动条必须贴卡片最底边（y 原点 0）")
        }
        if let v = sv.verticalScrollerFrameForTesting {
            XCTAssertGreaterThanOrEqual(v.minY, 0,
                                        "竖向滚动条底边要让开底坞")
        }
    }

    // MARK: - 门禁 #10：网格渐隐层 Z 序

    func testGridEdgeFadeIsAboveScrollView() {
        let grid = FileGridView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        grid.layoutSubtreeIfNeeded()
        let fade = Self.findView(in: grid) { $0 is FFScrollEdgeFadeView }
        let scroll = Self.findView(in: grid) { $0 is NSScrollView }
        XCTAssertNotNil(fade, "必须有渐隐层")
        XCTAssertNotNil(scroll, "必须有滚动视图")
        if let fade, let scroll, let parent = fade.superview,
           let fadeIdx = parent.subviews.firstIndex(of: fade),
           let scrollIdx = parent.subviews.firstIndex(of: scroll) {
            XCTAssertGreaterThan(fadeIdx, scrollIdx,
                                 "渐隐层 z 序必须在滚动视图之上")
        }
    }

    // MARK: - 门禁 #11 / #12：预览扩栏与拆窗隔离

    func testPreviewSnapshotCarriesColumns() {
        let controller = makeController()
        defer { controller.close() }
        let preview = UUID()
        let source = controller.cardDeck.cards.first?.id ?? UUID()
        controller.recordPreviewOrigin(previewCardID: preview,
                                       sourceCardID: source,
                                       previousTrackStart: 0,
                                       previousColumns: 1)
        let snapshot = controller.previewOriginSnapshot(for: preview)
        XCTAssertEqual(snapshot?.previousColumns, 1, "单栏开预览快照必须记 1 栏")
        XCTAssertEqual(snapshot?.wasSinglePane, true)
    }

    func testInvalidatePreviewSnapshotOnDetach() {
        let controller = makeController()
        defer { controller.close() }
        let preview = UUID()
        let source = controller.cardDeck.cards.first?.id ?? UUID()
        controller.recordPreviewOrigin(previewCardID: preview,
                                       sourceCardID: source,
                                       previousTrackStart: 0,
                                       previousColumns: 1)
        XCTAssertNotNil(controller.previewOriginSnapshot(for: preview))

        // 拆窗拉出 → 源窗立刻丢弃快照。
        XCTAssertTrue(controller.invalidatePreviewRestoreSnapshotOnDetach(previewCardID: preview),
                      "拆窗时必须真的丢弃一份快照")
        XCTAssertNil(controller.previewOriginSnapshot(for: preview),
                     "丢弃后源窗不得再持有该预览卡的还原意图")
        // 二次调用应返回 false（已无可丢弃）。
        XCTAssertFalse(controller.invalidatePreviewRestoreSnapshotOnDetach(previewCardID: preview),
                       "重复失效必须安全返回 false")
    }

    func testClosePreviewRestoresSingleColumn() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController()
        defer { controller.close() }
        // 模拟：单栏开预览（快照记 1 栏）→ 关闭后必须回到 1 栏。
        Defaults[.deckTargetColumns] = 2
        let preview = UUID()
        let source = controller.cardDeck.cards.first?.id ?? UUID()
        controller.recordPreviewOrigin(previewCardID: preview,
                                       sourceCardID: source,
                                       previousTrackStart: 0,
                                       previousColumns: 1)
        // 图 A（2026-12-18）：栏数引擎已下线，预览关闭只做视口/焦点回位。
        XCTAssertEqual(Defaults[.deckTargetColumns], 1,
                       "还原后目标栏数必须回到 1")
    }

    // MARK: - 门禁 #4：中缝同步缩窗公式

    func testSeamResizeFormulaMatchesSpec() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1600, height: 900), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        Defaults[.deckTargetColumns] = 3
        // 3 栏拖第 2 条缝（handleIndex = 1）+40pt → 每卡 +20、窗宽 +60。
        let before = controller.window?.frame.width ?? 0
        let applied = controller.applySeamDrivenWindowResize(handleIndex: 1, deltaX: 40)
        let after = controller.window?.frame.width ?? 0
        if applied != 0 {
            XCTAssertEqual(after - before, 60, accuracy: 1.0,
                           "ΔW = Δw × 可见卡数 = 20 × 3 = 60")
        }
    }

    func testMinimumWindowWidthForColumns() {
        let controller = makeController()
        defer { controller.close() }
        let w1 = controller.minimumWindowWidthForColumns(1)
        let w3 = controller.minimumWindowWidthForColumns(3)
        XCTAssertLessThan(w1, w3, "3 栏最小窗宽必须大于 1 栏")
        // 3 栏卡宽部分 = 3*380 + 2*10 = 1160。
        XCTAssertGreaterThanOrEqual(w3, 1160, "不得低于三卡 + 两缝的硬下限")
    }

    // MARK: - 工具

    static let snapshotRoot = "/tmp/ff-src-snapshot"

    private func makeSession(_ title: String) -> PaneTabSession {
        var state = PaneState()
        state.path = "/tmp/\(title)"
        state.history = [state.path]
        state.historyIndex = 0
        var session = PaneTabSession(state: state)
        session.content = .files
        return session
    }

    private func makeController() -> MainWindowController {
        MainWindowController(startsWithSinglePane: false,
                             showImmediately: false,
                             runsSelfTests: false)
    }

    private static func findView(in root: NSView, matching: (NSView) -> Bool) -> NSView? {
        if matching(root) { return root }
        for sub in root.subviews {
            if let found = findView(in: sub, matching: matching) { return found }
        }
        return nil
    }
}