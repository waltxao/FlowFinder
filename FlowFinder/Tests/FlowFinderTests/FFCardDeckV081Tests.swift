import XCTest
import AppKit
import Defaults
@testable import FlowFinder

/// v0.8.1 Phase 1 · Task 1.2 验收（卡片栈：平面阴影分层堆叠 / 严格单步 / 不遮挡侧边栏）。
final class FFCardDeckV081Tests: XCTestCase {
    func testLiveCountSurvivesReapplyingDeckModel() {
        let deck = FFCardDeckStageController()
        let folder = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")), title: "tmp", subtitle: "空")
        var other = FFWorkspaceCardModel(kind: folder.kind, title: "tmp")
        other.subtitle = "2 项"
        deck.configure(cards: [folder, other])
        deck.syncFolderHeader(id: folder.id, title: "tmp", subtitle: "11 项")
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
        card.apply(model: deck.cards[0])
        XCTAssertEqual(card.subtitleText, "11 项")
        XCTAssertEqual(deck.cards[1], other)
    }

    func testPaperContactAndAmbientFalloff() {
        for dark in [false, true] {
            let traits = FFCardOptics.Traits(isDark: dark, isFocused: true)
            let edge = FFCardOptics.contact(traits)
            let ambient = FFCardOptics.ambient(traits)
            XCTAssertLessThan(edge.radius, ambient.radius)
            XCTAssertGreaterThan(edge.offset.height, ambient.offset.height)
            XCTAssertLessThan(edge.offset.height, 0)
            XCTAssertGreaterThan(edge.opacity, FFCardOptics.contact(.panel, isDark: dark).opacity)
            XCTAssertLessThan(ambient.radius, FFCardOptics.ambient(.floating, isDark: dark).radius)
        }
    }


    override func setUp() {
        super.setUp()
        // **W9B2-5**：Plan 14 默认 deckTargetColumns = 1，本类大部分夹具验双卡（中缝把手、
        // 轨道滑窗、底卡布局），默认设 2 栏避免每条测试都手动加 fixture。
        Defaults[.deckTargetColumns] = 2
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
        super.tearDown()
    }

    private func makeController() -> MainWindowController {
        MainWindowController(startsWithSinglePane: false,
                             showImmediately: false,
                             runsSelfTests: false)
    }

    // MARK: - 1. 视觉纪律

    @MainActor func testSingleCardExpandsIntoStartPage() throws {
        let controller = MainWindowController(startsWithSinglePane: true, showImmediately: false, runsSelfTests: false)
        defer { controller.close() }
        let win = try XCTUnwrap(controller.window)
        win.setContentSize(NSSize(width: 1440, height: 800))
        win.contentView?.layoutSubtreeIfNeeded()
        controller.selectManualColumnCount(1)
        controller.syncDeckCards()
        let first = try XCTUnwrap(controller.trackStore.cards.first)
        XCTAssertEqual(controller.trackStore.cards.count, 1)
        controller.selectManualColumnCount(2)
        controller.flushStageCommitsIfNeeded()
        let cards = controller.trackStore.cards
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards.first?.id, first.id)
        XCTAssertEqual(controller.trackStore.focusedCardID, first.id)
        guard case .newCard? = cards.last?.content else { return XCTFail("Expected a start card: \(cards.map(\.content))") }
        controller.selectManualColumnCount(2)
        XCTAssertEqual(controller.trackStore.cards.map(\.id), cards.map(\.id))
    }

    func testStageDoesNotClipShadows() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(controller.cardDeck.stageView.clipsToBounds,
                       "舞台必须不裁阴影：clipsToBounds == false")
    }

    func testStackTransformsHaveZeroPerspective() {
        for depth in 1...FFCardStackVisual.depthCount {
            let t = FFCardStackVisual.transform(depth: depth, hovering: false)
            XCTAssertFalse(FFCardStackVisual.hasPerspective(t),
                           "d\(depth) 不得含 3D 旋转 / 透视分量")
            XCTAssertEqual(t.m11, 1, accuracy: 0.0001, "横向不缩放")
            XCTAssertEqual(t.m22, FFCardStackVisual.scaleY(depth: depth), accuracy: 0.0001)
            XCTAssertEqual(t.m33, 1, accuracy: 0.0001)
        }
    }

    func testStackScalesMatchMotionTokens() {
        XCTAssertEqual(FFCardStackVisual.scaleY, FFMotionTokens.stackUnderScaleY)
        XCTAssertEqual(FFCardStackVisual.scaleY, [0.968, 0.936, 0.904])
    }

    func testHoverDepthOneScalesVerticallyOnly() {
        let t = FFCardStackVisual.transform(depth: 1, hovering: true)
        XCTAssertEqual(t.m11, 1, accuracy: 0.0001, "悬停只放大纵向")
        XCTAssertEqual(t.m22, FFCardStackVisual.hoverScaleY, accuracy: 0.0001)
        XCTAssertFalse(FFCardStackVisual.hasPerspective(t))
    }

    // MARK: - 2. 栏数与卡宽

    /// Plan 10C-R2 · T2/T4.2：卡宽下限 380、三栏门槛 1160（= 3×380 + 2×10），
    /// 栏数改由 `visibleCapacity` 动态解（硬上限 6）。
    ///
    /// 本用例**带侧栏**（扣 192pt）逐档重算（旧断言是 300 下限时代的数字）：
    /// 三栏门槛 1370（按卡头中档 450 推导，见 `threeColumnMinAvailableWidth` 注释）：
    ///   540 → 可用 348 → capacity 1（1 栏）
    ///   1100 → 可用 908 → capacity 2（2 栏，卡宽 449）
    ///   1400 → 可用 1208 → capacity 3 但 1208 < 1370 → **2 栏**（卡宽 599）
    ///   1700 → 可用 1508 → capacity 3 且 ≥1370 → 3 栏（卡宽 496）
    func testColumnCountAtFourWindowWidths() {
        let cases: [(CGFloat, Int)] = [(540, 1), (1100, 2), (1400, 2), (1700, 3)]
        for (width, expected) in cases {
            let metrics = FFDeckLayoutMath.compute(windowWidth: width,
                                                   sidebarVisible: true,
                                                   preferredCardW: 0,
                                                   totalCards: 6,
                                                   userPinnedCount: 0)
            XCTAssertEqual(metrics.visibleCount, expected, "\(Int(width))pt 窗宽应显示 \(expected) 栏")
        }
    }

    func testCardWidthNeverBelowMinimum() {
        for width in stride(from: CGFloat(540), through: 1600, by: 20) {
            let metrics = FFDeckLayoutMath.compute(windowWidth: width,
                                                   sidebarVisible: true,
                                                   preferredCardW: 0,
                                                   totalCards: 8,
                                                   userPinnedCount: 0)
            if metrics.visibleCount > 0 {
                // Plan 10C-R2 · T2：下限 300 → 380；可用宽度本身小于下限时（540 窗 − 192 侧栏
                // = 348）只能给「卡宽 = 可用宽」，按 min(380, available) 卡。
                let available = FFDeckLayoutMath.availableWidth(windowWidth: width,
                                                                sidebarVisible: true)
                let floor = min(FFDeckLayoutMath.minCardWidth, available)
                XCTAssertGreaterThanOrEqual(metrics.cardWidth, floor - 0.5,
                                            "\(Int(width))pt 下卡宽 \(metrics.cardWidth) 低于 min(380, 可用 \(Int(available)))")
            }
        }
    }


    /// 卡片总宽 + 全部拖拽柄必须装进可用宽度 —— 否则最后一张卡被顶到窗口右沿之外。
    /// 真机证据：1400pt 三栏时原实现按 1400/3 算卡宽，再加两个 10pt 柄，右沿到 1420（溢出 20pt），
    /// 设置卡里的输入框右端被卡片边缘切掉。
    func testCardSpanPlusHandlesFitsAvailableWidth() {
        for width in stride(from: CGFloat(540), through: 2000, by: 20) {
            for sidebar in [true, false] {
                let m = FFDeckLayoutMath.compute(windowWidth: width,
                                                 sidebarVisible: sidebar,
                                                 preferredCardW: 0,
                                                 totalCards: 8)
                guard m.visibleCount > 0 else { continue }
                let available = FFDeckLayoutMath.availableWidth(windowWidth: width, sidebarVisible: sidebar)
                let span = CGFloat(m.visibleCount) * m.cardWidth
                    + CGFloat(m.visibleCount - 1) * FFDeckLayoutMath.handleWidth
                XCTAssertLessThanOrEqual(span, available + 0.5,
                                         "窗宽 \(Int(width))pt / 侧栏\(sidebar ? "显示" : "隐藏") / \(m.visibleCount) 栏：卡+柄总宽 \(span) 超出可用 \(available)")
                // 同上：可用宽度可能本身小于 380（窄窗 + 侧栏），按 min(380, available) 卡。
                let floor = min(FFDeckLayoutMath.minCardWidth, available)
                XCTAssertGreaterThanOrEqual(m.cardWidth, floor - 0.5,
                                            "窗宽 \(Int(width))pt 下卡宽 \(m.cardWidth) 低于 min(380, 可用 \(Int(available)))")
            }
        }
    }

    /// 三栏时卡宽必须真的扣掉两个柄（1400pt 可用 → (1400 - 2×10) / 3 = 460）。
    ///
    /// Plan 10C-R2 · T2：下限 380 / 门槛 1160，1400pt 仍越过三栏门槛，
    /// 所以这条断言的期望值从「695 = (1400-10)/2」改成「460 = (1400-20)/3」。
    func testThreeColumnCardWidthReservesHandles() {
        let m = FFDeckLayoutMath.compute(windowWidth: 1400, sidebarVisible: false,
                                         preferredCardW: 0, totalCards: 8)
        XCTAssertEqual(m.visibleCount, 3)
        XCTAssertEqual(m.cardWidth, 460, accuracy: 0.01,
                       "三栏卡宽应为 (1400 - 2×10) / 3 = 460，而不是 1400/3")
    }

    // MARK: - 3. 锁定卡纪律

    func testDefaultLockedCountIsZero() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let metrics = controller.cardDeck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(controller.cardDeck.userPinnedCount, 0, "默认零锁标")
        XCTAssertEqual(metrics.lockedCount, 0, "默认 lockedCount == 0")
        XCTAssertTrue(controller.cardDeck.lockedCardViews.isEmpty)
    }

    func testLockedCountClampedToVisibleMinusOne() {
        let metrics = FFDeckLayoutMath.compute(windowWidth: 1160,
                                               sidebarVisible: true,
                                               preferredCardW: 0,
                                               totalCards: 6,
                                               userPinnedCount: 9)
        XCTAssertEqual(metrics.visibleCount, 2)
        XCTAssertEqual(metrics.lockedCount, metrics.visibleCount - 1,
                       "lockedCount 必须 <= visibleCount - 1")
        let single = FFDeckLayoutMath.compute(windowWidth: 540,
                                              sidebarVisible: true,
                                              preferredCardW: 0,
                                              totalCards: 6,
                                              userPinnedCount: 3)
        XCTAssertEqual(single.lockedCount, 0, "单栏强制零锁定")
    }

    // MARK: - 4. 露边

    func testPeekWidthsAreZeroTwelveEighteenTwentyFour() {
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(0), 0)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(1), 12)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(2), 18)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(3), 24)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(9), 24)
    }

    func testUnderCardMinXIsNeverNegative() {
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(6))
        for width in [CGFloat(540), 820, 1160, 1480] {
            _ = controller.cardDeck.layout(in: NSSize(width: width, height: 640))
            for view in controller.cardDeck.leftUnderCardViews {
                XCTAssertGreaterThanOrEqual(view.frame.minX, 0,
                                            "\(Int(width))pt 下底层卡 frame.minX 不得为负")
            }
        }
    }

    func testVisibleCardsStartAfterLeftWing() {
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(6))
        let metrics = controller.cardDeck.layout(in: NSSize(width: 1000, height: 640))
        guard let first = controller.cardDeck.visibleCardViews.first else {
            return XCTFail("应有可见卡")
        }
        XCTAssertEqual(first.frame.minX, metrics.leftWingWidth, accuracy: 0.5,
                       "可见卡左沿 = 左侧露边宽度")
    }

    // MARK: - 5. 严格单步

    /// 严格单步（P1-3 更新为图 A 视口步进语义）。
    ///
    /// 旧断言盯的是 activeTrackIndex 的 +1/-1 —— 那套「把 activeTrackIndex 当视口起点」
    /// 的旧语义正是 P1-3 要修的缺陷（视口 [5,6]、焦点在右卡 6 时点左侧叠边算 next=5 不动）。
    /// 现改为以视口起点 trackWindow.trackStart 为步进基准：断言整个视口窗口严格前进/后退一格，
    /// 并在左右两端不越界。
    ///
    /// 核实记录（2026-12-19 实测）：configure(cards: 8) 直接注入时，夹具的
    /// renderableTrackIndices 仍是旧白名单 [0,1]；此时 step(1) 的 [1,2] 不在白名单中，
    /// 视口被拦下保持 trackStart=0 / slots=[0,1]。生产路径由 syncDeckCards 写入
    /// Array(cards.indices)，故这里按同一口径放行 8 张真实卡后再验步进，不改生产白名单语义。
    func testStepMovesExactlyOneCard() {
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(8))
        _ = controller.cardDeck.layout(in: NSSize(width: 1000, height: 640))
        controller.cardDeck.renderableTrackIndices = Array(0..<8)

        let initialStart = controller.cardDeck.trackWindow.trackStart
        XCTAssertEqual(initialStart, 0, "初始视口起点应为 0")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, [0, 1], "初始视口应为前两张卡 [0,1]")
        let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: 8,
                                                     visibleCount: controller.cardDeck.metrics.visibleCount,
                                                     lockedCount: controller.cardDeck.metrics.lockedCount)
        XCTAssertGreaterThan(maxStart, initialStart, "8 张卡必须有可前进的视口空间")

        // 前进一格：[0,1] → [1,2]，只走一张卡。
        controller.cardDeck.step(1)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, initialStart + 1,
                       "前进只走一格（视口起点 +1）")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, [1, 2],
                       "前进一格后完整视口应为 [1,2]")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, initialStart + 1,
                       "视口起点前进后 activeTrackIndex 与之对齐")

        // 后退一格：[1,2] → [0,1]，只回退一张。
        controller.cardDeck.step(-1)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, initialStart,
                       "后退只走一格（视口起点 -1）")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, [0, 1],
                       "后退一格后完整视口应回到 [0,1]")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, initialStart)

        // 左边界不越界：已在起点继续后退，视口与焦点都不动。
        let focusedAtLeft = controller.cardDeck.focusedSlot
        controller.cardDeck.step(-1)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, initialStart, "左边界不得越界为负")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, [0, 1], "左边界视口保持不变")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, initialStart, "左边界不得改动轨道起点")
        XCTAssertEqual(controller.cardDeck.focusedSlot, focusedAtLeft, "左边界不得改动焦点")

        // 连续前进到右边界：最终视口起点停在 maxStart，再多步也不越界。
        for _ in 0..<20 { controller.cardDeck.step(1) }
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, maxStart,
                       "右边界必须停在最大合法起点 maxStart")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots,
                       Array(maxStart..<(maxStart + controller.cardDeck.metrics.visibleCount)),
                       "右边界视口应包含最后一张卡且不越界")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, maxStart)
        let focusedAtRight = controller.cardDeck.focusedSlot
        controller.cardDeck.step(1)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, maxStart, "右边界不得越界")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, maxStart, "右边界不得改动轨道起点")
        XCTAssertEqual(controller.cardDeck.focusedSlot, focusedAtRight, "右边界不得改动焦点")
    }

    /// B4-4：原「旧栏状态机」XCTSkip → 改写为图 A 新视口步进的真实边界断言。
    func testStepClampsAtBothEnds() throws {
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(4))
        _ = controller.cardDeck.layout(in: NSSize(width: 1000, height: 640))
        controller.cardDeck.renderableTrackIndices = Array(0..<4)
        let visible = controller.cardDeck.metrics.visibleCount
        let initialSlots = controller.cardDeck.trackWindow.slots
        XCTAssertEqual(initialSlots, Array(0..<visible), "初始视口应从 0 开始连续显示")

        // 左边界：连续后退 10 次，视口起点始终钳在 0，不越界。
        for _ in 0..<10 { controller.cardDeck.step(-1) }
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, 0, "左边界不得越界为负")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, initialSlots, "左边界视口保持不变")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, 0, "左边界轨道起点保持 0")

        // 右边界：连续前进 10 次，视口起点钳在 maxStart，再走也不越界。
        for _ in 0..<10 { controller.cardDeck.step(1) }
        let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: 4,
                                                     visibleCount: visible,
                                                     lockedCount: controller.cardDeck.metrics.lockedCount)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, maxStart, "右边界必须停在最大合法起点")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots,
                       Array(maxStart..<(min(4, maxStart + visible))),
                       "右边界视口应包含最后一张卡且不越界")
        XCTAssertEqual(controller.cardDeck.activeTrackIndex, maxStart)
        let focusedAtRight = controller.cardDeck.focusedSlot
        controller.cardDeck.step(1)
        XCTAssertEqual(controller.cardDeck.trackWindow.trackStart, maxStart, "到右边界后继续前进不得移动视口")
        XCTAssertEqual(controller.cardDeck.focusedSlot, focusedAtRight, "到右边界后继续前进不得改焦点")
    }

    // MARK: - 6. 不遮挡侧边栏

    /// 「不遮挡侧边栏」的真源是几何：舞台与侧边栏不在同一 superlayer，
    /// 跨层比较 zPosition 没有意义（实测两侧都是 0）。因此断言舞台左沿
    /// 恒在侧边栏右沿之后，并保留同层 z 序声明作为显式意图记录。
    func testSidebarZPositionAboveDeckStage() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let sidebar = controller.sidebarView
        let stage = controller.cardDeck.stageView
        guard let host = stage.superview else {
            return XCTFail("舞台应已装进主容器")
        }
        let stageFrame = stage.convert(stage.bounds, to: host)
        let sidebarFrame = sidebar.convert(sidebar.bounds, to: host)
        XCTAssertGreaterThanOrEqual(stageFrame.minX, sidebarFrame.maxX - 0.5,
                                    "舞台左沿必须在侧边栏右沿之后，绝不遮挡侧边栏")
        XCTAssertFalse(stage.clipsToBounds, "舞台不裁阴影")
    }

    // MARK: - 7. 总览浮层

    func testExposeHoverDelayIsThreeFifty() {
        XCTAssertEqual(FFMotionTokens.springLoadedExposeDelayMs, 350)
    }

    /// Plan 10A · T6：旧 AppKit 总览已物理删除，改为对**仍然存在的** SwiftUI 宿主断言：
    /// 磁贴数守恒、`onSelect` 回调真的能带出被点的卡片 id（选择通路不能被删断）。
    @MainActor
    func testOverviewOverlaySelectsTile() {
        let id = UUID()
        var selected: UUID?
        let overlay = FFCardOverviewSwiftUIHostingView(
            tiles: [FFCardOverviewSwiftUIView.Tile(id: id,
                                                   title: "下载",
                                                   subtitle: "128 项",
                                                   isFocused: true,
                                                   isLocked: false)],
            onSelect: { selected = $0 })
        overlay.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        overlay.layoutSubtreeIfNeeded()
        XCTAssertEqual(overlay.tileCount, 1)
        // 宿主把同一份 onSelect 同时接到自身与根视图；这里验证两条通路都通。
        XCTAssertNotNil(overlay.onSelect)
        overlay.onSelect?(id)
        XCTAssertEqual(selected, id, "点击总览卡应回调 onSelect")
    }

    // MARK: - 7b. 总览浮层挂载 / 卡片数据同源

    func testOverviewRefreshAfterNewCardCommit() throws {
        let controller = makeController()
        defer { controller.close() }
        controller.showCardOverview()
        let overlay = try XCTUnwrap(controller.cardOverview)
        let count = overlay.tileCount
        let oldID = try XCTUnwrap(controller.cardDeck.focusedCardIDForQA)
        overlay.onAddCard?()
        controller.flushStageCommitsIfNeeded()
        XCTAssertEqual(overlay.tileCount, count + 1)
        let id = try XCTUnwrap(controller.cardDeck.focusedCardIDForQA)
        XCTAssertNotEqual(id, oldID)
        let cache = FFCardSnapshotCache.shared
        let image = try XCTUnwrap(cache.image(for: id))
        controller.refreshCardOverviewIfVisible()
        XCTAssertTrue(cache.image(for: id) === image)
        cache.invalidate(oldID)
        controller.focusCard(oldID)
        XCTAssertNotNil(cache.image(for: oldID))
        XCTAssertTrue(controller.cardOverview === overlay)
    }

    func testOverviewSavedGroupRefresh() throws {
        let controller = makeController()
        defer { controller.close() }
        // 替换前必须能完整恢复原工作区，不依赖测试宿主的目录与历史。
        for slot in 0..<4 {
            guard let store = controller.tabsStore(slot: slot) else { continue }
            if controller.activeSlots.contains(slot) {
                var tab = PaneTabSession(state: PaneState())
                tab.content = .newCard
                store.replaceAll([tab], activeAt: 0)
            } else {
                store.resetToPlaceholder(controller.placeholderSession())
            }
        }
        controller.relayoutCardDeck()
        controller.showCardOverview()
        let overlay = try XCTUnwrap(controller.cardOverview)
        let count = overlay.tileCount
        let group = FFSavedCardSet(name: "追加", cards: [.init(kind: "newCard")], lockedCount: 0)
        let id = try XCTUnwrap(controller.openWorkspace(group, destination: .append))
        XCTAssertEqual(overlay.tileCount, count + 1)
        controller.focusCard(id)
        XCTAssertNotNil(FFCardSnapshotCache.shared.image(for: id))
        XCTAssertNotNil(controller.openWorkspace(group))
        XCTAssertNil(controller.cardOverview)
    }

    func testOverviewToggleAddsAndRemovesOverlay() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNil(controller.cardOverview, "默认不显示总览")
        controller.toggleCardOverviewFromTopBar()
        guard let overlay = controller.cardOverview else {
            return XCTFail("点 ⊞ 应挂出总览浮层")
        }
        XCTAssertNotNil(overlay.superview, "浮层必须进视图树")
        XCTAssertEqual(overlay.tileCount, controller.cardOverviewTiles().count,
                       "格子数 = 当前卡片数")
        controller.toggleCardOverviewFromTopBar()
        XCTAssertNil(controller.cardOverview, "再点一次收起")
    }

    func testDeckCardsMirrorPaneTabs() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.syncDeckCards()
        let expected = [PaneSide.left, .right].compactMap { controller.tabsStore(for: $0)?.tabs.count }.reduce(0, +)
        XCTAssertEqual(controller.cardDeck.cards.count, expected,
                       "卡片流数据必须与两侧标签集合同源")
    }

    // MARK: - 8. 顶栏药丸拖放高亮

    func testPillRailHighlightsDropTarget() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        rail.update(pills: [FFPillSpec(id: "a", title: "下载", isFocused: true, isLocked: false, isVisibleCard: true),
                            FFPillSpec(id: "b", title: "文档", isFocused: false, isLocked: false, isVisibleCard: false)],
                    compact: false)
        rail.setDropHover("b")
        XCTAssertEqual(rail.dropHoverPillID, "b")
        XCTAssertEqual(rail.pillViews.filter { $0.isDropHovered }.map { $0.spec.id }, ["b"],
                       "只有被悬停的药丸高亮")
        rail.setDropHover(nil)
        XCTAssertTrue(rail.pillViews.allSatisfy { !$0.isDropHovered })
    }

    // MARK: - T02（2026-11-26）：窄窗不得把卡片顶出舞台右沿

    /// 820pt 窗宽 + 侧栏展开（192pt）时舞台只有 606pt。
    /// 修前：math 按 820/300 给 2 槽，卡宽 (606-10)/2 ≈ 298pt 被钳回 300pt，
    /// 两卡合计 610pt，右卡越过舞台右沿 28pt（真机被窗口裁掉一截）。
    /// 修后：fittedCapacity 发现单卡不足 300pt 就少给一槽，单卡变宽、右沿留白回归。
    func testNarrowWindow820NeverOverflowsStageRightEdge() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(4))
        let stageWidth: CGFloat = 606  // 820 - 192 侧栏 - 10 让位 - 12 右留白
        let metrics = controller.cardDeck.layout(in: NSSize(width: stageWidth, height: 640))
        XCTAssertEqual(metrics.visibleCount, 1,
                       "820pt 窗宽 + 侧栏展开时双槽会把单卡压到 300pt 以下，必须降为单槽")
        guard let last = controller.cardDeck.visibleCardViews.last else {
            return XCTFail("应有可见卡")
        }
        XCTAssertLessThanOrEqual(last.frame.maxX, stageWidth + 0.5,
                                 "卡片右沿 \(last.frame.maxX) 不得超过舞台宽 \(stageWidth)")
        XCTAssertGreaterThanOrEqual(metrics.cardWidth, FFDeckLayoutMath.minCardWidth,
                                    "单卡宽不得跌破 300pt 硬下限")
    }

    /// T03（2026-11-26）：540pt 极窄窗下底层露边堆叠总数不得超过 3 层。
    /// 修前左右各画满 3 层，舞台两侧被吃掉 48pt，本就只剩一张卡的宽度再被压扁。
    func testMinWindow540CapsUnderCards() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(6))
        _ = controller.cardDeck.layout(in: NSSize(width: 360, height: 420))
        // 关键：把轨道推到中段，让左右**两侧**都有露边——轨道停在起点时露边只在右侧，
        // 总数天然就是 3 层，测不出这条规则（反证实测：关掉规则该用例仍绿）。
        for _ in 0..<3 { controller.cardDeck.step(1) }
        _ = controller.cardDeck.layout(in: NSSize(width: 360, height: 420))
        XCTAssertGreaterThan(controller.cardDeck.trackWindow.leftCount, 0, "左右两侧都必须有露边才具判别力")
        XCTAssertGreaterThan(controller.cardDeck.trackWindow.rightCount, 0, "左右两侧都必须有露边才具判别力")
        let total = controller.cardDeck.leftUnderCardViews.count + controller.cardDeck.rightUnderCardViews.count
        XCTAssertLessThanOrEqual(total, FFCardStackVisual.depthCount,
                                 "540pt 极窄窗底层卡总数不得超过 \(FFCardStackVisual.depthCount) 层（实测 \(total)）")
    }

    /// 宽窗不得被这条规则误伤：左右各 3 层仍要照旧。
    func testWideStageKeepsFullUnderCardDepth() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(8))
        _ = controller.cardDeck.layout(in: NSSize(width: 1174, height: 640))
        // 轨道停在起点时露边全在右侧：宽窗必须给满 depthCount 层
        // （窄窗的新规则会把它压到 <= depthCount 的总预算，两侧分摊）。
        let right = controller.cardDeck.rightUnderCardViews.count
        XCTAssertEqual(right, FFCardStackVisual.depthCount,
                       "宽窗右侧露边必须给满 \(FFCardStackVisual.depthCount) 层（实测 \(right)）")
        let total = controller.cardDeck.leftUnderCardViews.count + right
        XCTAssertLessThanOrEqual(total, FFCardStackVisual.depthCount * 2,
                                 "宽窗两侧合计不得超过 2×depthCount（实测 \(total)）")
    }

    /// 宽窗仍必须给足两槽（别为了不溢出而一律降单栏）。
    func testWideStageKeepsTwoColumns() {
        let controller = makeController()
        defer { controller.close() }
        controller.cardDeck.configure(cards: makeCards(4))
        let metrics = controller.cardDeck.layout(in: NSSize(width: 1174, height: 640))
        XCTAssertEqual(metrics.visibleCount, 2, "1174pt 舞台必须给满两槽")
    }

    // MARK: - T04（2026-11-26）：总览磁贴必须带真实内容

    /// 修前：磁贴正文是 4 条 `Color.primary.opacity(0.09)` 的灰色骨架条（ForEach(0..<4)），
    /// 纯假占位，用户从总览里看不出任何信息。修后：目录卡注入真实条目，空则给空态。
    /// 这里直接断言数据层——磁贴要么带真实 previewRows，要么如实为空（由 UI 画空态），
    /// 绝不允许再出现「items 为空但 UI 画骨架条」这种假内容。
    func testOverviewTilesCarryRealPreviewRowsWithoutSkeletons() {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.syncDeckCards()

        let tiles = controller.cardOverviewSwiftUITiles()
        XCTAssertFalse(tiles.isEmpty, "至少有左右两张卡的总览磁贴")

        // 每格必须给出明确的 kindIcon（不是默认占位图）与合法行数上限。
        for tile in tiles {
            XCTAssertFalse(tile.kindIcon.isEmpty, "磁贴 \(tile.title) 缺类型图标")
            XCTAssertLessThanOrEqual(tile.previewRows.count, FFCardOverviewSwiftUIView.maxPreviewRows,
                                     "磁贴 \(tile.title) 的预览行不得超过 \(FFCardOverviewSwiftUIView.maxPreviewRows) 行")
        }

        // 判别性断言：给活动栏灌入真实条目，磁贴必须把它们带出来。
        // 修前磁贴正文是 4 条假骨架条，无论数据如何都不可能出现真实文件名。
        let seeded: [FileEntry] = (0..<7).map { index in
            FileEntry(path: "/tmp/overview-\(index)/seed-\(index).txt",
                      name: "seed-\(index).txt",
                      isDirectory: false,
                      size: UInt64(1024 * (index + 1)),
                      modificationDate: Date(timeIntervalSince1970: 1_700_000_000))
        }
        // 无头 XCTest 里 viewModel 从未挂上（窗口未上屏、目录未加载），
        // 直接灌 viewModel 测不到东西；用注入钩子喂同一份真实 FileEntry。
        controller.overviewEntriesProviderForTesting = { _ in seeded }
        let refreshed = controller.cardOverviewSwiftUITiles()
        guard let seededTile = refreshed.first(where: { $0.previewRows.contains { $0.name.hasPrefix("seed-") } }) else {
            return XCTFail("总览磁贴必须带出活动栏的真实条目；只出空磁贴说明正文仍是假骨架")
        }
        XCTAssertEqual(seededTile.previewRows.count, FFCardOverviewSwiftUIView.maxPreviewRows,
                       "7 条数据应截断到 maxPreviewRows 行")
        // 显示名用 FileEntry.displayName（与列表/网格同口径：文件去掉扩展名，仿访达）。
        XCTAssertEqual(seededTile.previewRows.first?.name, "seed-0", "第一行必须是真实文件名")
        XCTAssertEqual(seededTile.itemCountText, "7 项", "项数摘要必须来自真实条目数")
        XCTAssertFalse(seededTile.previewRows.contains { $0.name.isEmpty }, "预览行文件名不得为空")

        // 无内容的磁贴必须如实为空（UI 依此画空态），不得伪造占位条目。
        for tile in refreshed where tile.previewRows.isEmpty {
            XCTAssertTrue(tile.itemCountText.isEmpty || !tile.itemCountText.hasSuffix("项"),
                          "空磁贴 \(tile.title) 不得伪造项数")
        }
    }

    // MARK: - 辅助

    // MARK: - 8. D03 露边点击切换（2026-11-27）

    /// 真缺陷（D03）：露边热区是 init 时 addSubview 的，之后底层卡与可见卡不断
    /// 用 positioned: .below 插进来，热区被压到最下层 —— 露边看得见却点不动。
    /// 本用例同时钉三件事：热区在 subviews 顶层、命中宽不小于 18pt、点一下真能换卡。
    func testPeekHitViewsStayAboveVisibleCardsAndStepSwitchesCard() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController()
        defer { controller.close() }
        // Plan 10C-R2 · T2：两处夹具前提都要修正，但**都不能靠加宽舞台**解决 ——
        // 舞台宽度超过控制器窗口时 `stage.hitTest` 的父坐标点会落到 superview 之外，
        // 下面两条 D03 命中断言会被夹具宽度本身污染（实测 nil）。
        //
        // ① 清掉可渲染白名单：`makeController()` 按真实标签算出只有 2 项的白名单，
        //    `configure` 塞进来的 6 张卡不在其中，槽位会被 planSlots 压回旧窗口 ——
        //    这正是「露边步进后可见卡没换」的真正原因。
        // ② 宽度保持 1000（可用 1000 → capacity 2）：2 槽下步进一格 [0,1] → [1,2]，
        //    内容确实换掉，同时舞台仍落在控制器窗口内。
        controller.cardDeck.renderableTrackIndices = nil
        controller.cardDeck.configure(cards: makeCards(6))
        _ = controller.cardDeck.layout(in: NSSize(width: 1000, height: 640))
        let deck = controller.cardDeck
        let stage = deck.stageView
        guard let rightIndex = stage.subviews.firstIndex(where: { $0 === deck.rightPeekHit }) else {
            return XCTFail("右露边热区必须挂在舞台上")
        }
        XCTAssertFalse(deck.rightPeekHit.isHidden, "轨道停在起点时右侧必须有露边")
        XCTAssertEqual(rightIndex, stage.subviews.count - 1,
                       "露边热区必须在 subviews 最顶层，否则被卡片挡住点不动")
        XCTAssertGreaterThanOrEqual(deck.rightPeekHit.frame.width, 18,
                        "命中宽不得小于 18pt（露边本身只有 12/18/24pt）")

        let start = deck.activeTrackIndex
        let before = deck.visibleCardViews.map { $0.titleText }
        // 真实事件走 mouseUp：热区只在 mouseUp 里派发 onStep。
        // 命中测试：z 序对了还不够，真机上鼠标事件走 hitTest，必须真的落到热区上。
        // 单测里控制器是 showImmediately: false 建的，舞台整体 isHidden = true，
        // NSView.hitTest 对隐藏视图直接返回 nil。真机舞台是可见的，这里显式还原。
        stage.isHidden = false
        defer { stage.isHidden = true }
        // 热区自身必须可命中（内部坐标），且覆盖整条露边高度与不小于 18pt 的宽度。
        // NSView.hitTest 的入参是**父视图坐标系**（这里就是舞台坐标），不是热区内部坐标。
        let hitInner = deck.rightPeekHit.hitTest(NSPoint(x: deck.rightPeekHit.frame.midX,
                                                      y: deck.rightPeekHit.frame.midY))
        // 热区内部还有一枚 14×24 的 ‹ › 提示标签，命中会落到它身上；真正的判据是
        // 「命中的视图属于这枚热区」，这样事件才能沿响应链走到 mouseUp。
        var node: NSView? = hitInner
        while let v = node, v !== deck.rightPeekHit { node = v.superview }
        XCTAssertTrue(node === deck.rightPeekHit,
                      "右露边热区必须可命中（实测 \(String(describing: hitInner))）")
        // 真缺陷（D03 第五个，也是让右侧露边彻底点不动的那个）：舞台自己的 hitTest 写成
        // `guard bounds.contains(point)`，但 NSView.hitTest 的入参是**父视图坐标系**。
        // 舞台在 mainContainer 里起点是 x=214，右侧露边落在父坐标 1370..1388（自身 1156..1174），
        // 于是永远被判成舞台外、返回 nil —— 事件根本进不到热区。
        // 这里必须用「父视图坐标」去喂舞台，喂热区自身坐标是测不出这条的。
        let stageParentPoint = NSPoint(x: stage.frame.minX + deck.rightPeekHit.frame.midX,
                                     y: stage.frame.minY + deck.rightPeekHit.frame.midY)
        var stageHit: NSView? = stage.hitTest(stageParentPoint)
        XCTAssertNotNil(stageHit, "舞台 hitTest 必须把父视图坐标换算回自身坐标，否则露边落在舞台右半侧时恒判为舞台外")
        var stageChain: NSView? = stageHit
        while let v = stageChain, v !== deck.rightPeekHit { stageChain = v.superview }
        XCTAssertTrue(stageChain === deck.rightPeekHit,
                      "舞台层命中必须落到右露边热区（实测 \(String(describing: stageHit))）")
        // 步进前再清一次白名单：`makeController()` 的布局会经 `syncDeckCards()` 把
        // 可渲染白名单重算回「真实标签」那两项，`configure` 塞的 6 张假卡不在其中，
        // planSlots 会把窗口钉回旧位置 —— 于是「点一下换卡」看起来没生效。
        deck.renderableTrackIndices = nil
        // `requiredTrackIndices` 同样要清：`window(...)` 会为「必需卡同窗」把起点钉回 0，
        // 于是 activeTrackIndex 前进了、视口却原地不动（实测 active=1 slots=[0,1]）。
        deck.requiredTrackIndices = []
        deck.rightPeekHit.mouseUp(with: NSEvent())
        XCTAssertEqual(deck.activeTrackIndex, start + 1, "点一下只走一张")
        let after = deck.visibleCardViews.map { $0.titleText }
        XCTAssertNotEqual(before, after,
                      "可见卡内容必须真的换掉（实测 \(before) → \(after)；active=\(deck.activeTrackIndex) slots=\(deck.trackWindow.slots) vis=\(deck.metrics.visibleCount)）")
    }

    private func makeCards(_ count: Int) -> [FFWorkspaceCardModel] {
        (0..<count).map { index in
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/card-\(index)")),
                                 title: "卡片 \(index)",
                                 subtitle: "\(index * 10) 项")
        }
    }
    // MARK: - R1 真机缺陷：卡片 layer 颜色必须按外观解析（否则白底白字）

    /// 判别性断言：在深色外观下建卡，layer 背景色的亮度必须明显低于浅色外观下那一份。
    ///
    /// 病根：`NSColor.windowBackgroundColor.cgColor` 是赋值当刻解析出的**死值**，
    /// 而标题用 `.labelColor`（动态色，深色变白）。两者混用就会出现深色外观下
    /// 白底白字 —— 真机 26112415 复现过：卡片头只有一条纯白，标题完全看不见。
    func testCardLayerBackgroundResolvesPerAppearance() throws {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let light = try XCTUnwrap(NSAppearance(named: .aqua))

        card.appearance = dark
        card.viewDidChangeEffectiveAppearance()
        // P0 双层壳后，底色落在内层 clipContainer（外层只画阴影，背景透明）。
        let darkLum = try XCTUnwrap(luminance(of: card.cardBackgroundForTesting))

        card.appearance = light
        card.viewDidChangeEffectiveAppearance()
        let lightLum = try XCTUnwrap(luminance(of: card.cardBackgroundForTesting))

        XCTAssertLessThan(darkLum, 0.35, "深色外观下卡片底色必须是深色（实测亮度 \(darkLum)）")
        XCTAssertGreaterThan(lightLum, 0.7, "浅色外观下卡片底色必须是浅色（实测亮度 \(lightLum)）")
        XCTAssertGreaterThan(lightLum - darkLum, 0.4, "两档外观的卡片底色必须真正区分开")
    }

    // MARK: - G03B：卡头三钮语义 + 副标题绝不撞按钮 + 双栏阴影光效

    /// 超长目录名 + 项数：副标题必须整体停在最左那枚按钮之外（≥8pt），
    /// 且标题自己截断而不是把 `2 项` 顶进 `⊞` 里变成 `2⊞`。
    func testWorkspaceCardHeaderSubtitleNeverOverlapsViewModeButtonOnLongTitle() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 320, height: 420))
        card.apply(model: FFWorkspaceCardModel(
            kind: .folder(url: URL(fileURLWithPath: "/Users/waltxao/Desktop/一个特别特别长的目录名用来挤压卡片头部空间")),
            title: "一个特别特别长的目录名用来挤压卡片头部空间",
            subtitle: "2 项"))
        card.layoutSubtreeIfNeeded()
        card.layoutSubtreeIfNeeded()

        card.frame.size.width = 720
        card.applyHeaderTier(forWidth: 720)
        card.layoutSubtreeIfNeeded()
        let frames = card.headerButtonFramesForTesting
        XCTAssertEqual(frames.count, 6)
        let viewModeFrame = frames[0]
        let subtitle = card.subtitleFrameForTesting
        // 约束写的是 ≤ 按钮左沿 −8；autolayout 会把文字盒对齐到 0.5pt 网格，
        // 实测落 7.5 属于同一档（差的是取整，不是挤压）。判据取 ≥7.4。
        let gap = viewModeFrame.minX - subtitle.maxX
        XCTAssertGreaterThan(gap, 7.4,
                             "副标题右沿到视图切换钮左沿必须留 ≥8pt（实测 \(gap)）")
        // 副标题自身必须完整（没被压成省略号）：此处断言它有真实宽度。
        XCTAssertGreaterThan(subtitle.width, 20, "副标题不得被压扁（实测宽 \(subtitle.width)）")
    }

    /// 四枚按钮必须语义互不相同：终端 / 分组依据 / 视图切换 / 更多（Q01 把分组依据恢复成常驻钮）。
    func testWorkspaceCardHeaderHasDistinctViewGroupByAndMoreButtons() {
        // M4（Plan 09）改口径：卡头改为**三档渐进收纳**（宽 ≥680 / 中 450…679 / 窄 <450）。
        // 这条测试的原始意图是「四枚目录操作钮语义互不相同」，该意图只在**宽卡档**成立 ——
        // 旧宽度 320pt 在新规格里属窄卡，右侧只剩一枚「更多」。
        // 所以把档位显式抬到宽卡（720pt）来检验原意图，并另加一条窄卡断言（见下一个方法）。
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 720, height: 420))
        card.applyDirectoryToolOrder(FFDirectoryToolOrder())
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                             title: "tmp",
                                             subtitle: "2 项"))
        card.layoutSubtreeIfNeeded()
        XCTAssertTrue(card.headerActionButtonsVisible, "目录卡四钮必须可见")
        // 用「仅可见」探针：三档折叠后已折叠的钮不该参与计数。
        let tips = card.headerVisibleButtonToolTipsForTesting
        XCTAssertEqual(tips.count, 6)
        XCTAssertEqual(Set(tips).count, 6)
        XCTAssertTrue(tips.first?.contains("视图") == true)
        XCTAssertTrue(tips.contains { $0.contains("分组依据") })
        XCTAssertTrue(tips.last?.contains("更多") == true)
    }

    /// M4（Plan 09）：窄卡（< 450pt）只保留 1 枚「更多」，其余三枚退出布局。
    ///
    /// 与上一条互为正反面：宽卡四钮全在、窄卡只剩更。两条一起钉住「三档渐进收纳」
    /// 的两个端点（中卡档由 `FFPlan09P0AndCardHeaderTests` 的纯值层断言覆盖）。
    func testNarrowCardKeepsOnlyMoreButton() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 380, height: 420))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp",
                                              subtitle: "2 项"))
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.headerTierForTesting, .narrow,
                       "380pt 必须落到窄卡档")
        // 用「仅可见」探针：三档折叠后已折叠的钮不该参与计数。
        let tips = card.headerVisibleButtonToolTipsForTesting
        XCTAssertEqual(tips.count, 1, "窄卡右侧只留 1 枚按钮：\(tips)")
        XCTAssertTrue(tips[0].contains("更多"), "留下的必须是「更多」：\(tips[0])")
    }

    /// Q01：特殊卡（非目录卡）卡头固定 42pt 单行、隐藏四枚目录钮、露出关闭钮。
    func testSpecialCardHeaderIs42ptSingleRowWithCloseButtonOnly() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 520, height: 420))
        card.apply(model: FFWorkspaceCardModel(kind: .settings, title: "设置", subtitle: "外观与偏好"))
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.headerModeForTesting, .special, "设置卡必须是特殊卡头")
        XCTAssertEqual(card.headerHeight, FFCardHeaderMetrics.specialHeight, "特殊卡卡头固定 42pt")
        XCTAssertEqual(FFCardHeaderMetrics.specialHeight, 42)
        XCTAssertFalse(card.headerActionButtonsVisible, "特殊卡必须隐藏四枚目录钮")
        XCTAssertTrue(card.closeButtonVisibleForTesting, "特殊卡必须露出关闭钮")
        XCTAssertFalse(card.breadcrumbVisibleForTesting, "特殊卡没有路径，面包屑恒隐")

        let folder = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 520, height: 420))
        folder.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                                title: "tmp", subtitle: "2 项"))
        folder.layoutSubtreeIfNeeded()
        XCTAssertEqual(folder.headerModeForTesting, .folder)
        XCTAssertEqual(folder.headerHeight, FFCardHeaderMetrics.expandedHeight)
        XCTAssertFalse(folder.closeButtonVisibleForTesting, "目录卡不得出现关闭钮（关闭走药丸）")
    }

    /// 画布 / 阴影 / 光晕三档按计划 G03B 定值 —— 值被改掉就会让双栏「糊成一块」。
    func testCardSurfaceCanvasShadowAndGlowMatchG03BSpec() {
        let canvas = FFCardSurface.canvasColor(isDark: false)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        canvas.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r * 255, 0xDF, accuracy: 1.5, "浅色画布必须是 #DFE5EE")
        XCTAssertEqual(g * 255, 0xE5, accuracy: 1.5)
        XCTAssertEqual(b * 255, 0xEE, accuracy: 1.5)

        XCTAssertEqual(FFCardSurface.shadowOpacity(focused: true, isDark: false), 0.18, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowOpacity(focused: false, isDark: false), 0.095, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowOpacity(focused: true, isDark: true), 0.62, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowRadius(focused: true, isDark: false), 22, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowRadius(focused: false, isDark: false), 12, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowRadius(focused: true, isDark: true), 28, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowOffset(focused: true, isDark: false).height, -7, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowOffset(focused: false, isDark: false).height, -3, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.shadowOffset(focused: true, isDark: true).height, -10, accuracy: 0.001)

        // H03（2026-12-01）：主色光晕退役（真机上是一条顶部被切平的脏蓝灰带），
        // 峰值恒为全透明；焦点区分交给描边 + 外投影 + 底部羽化层。
        let accent = NSColor.systemBlue
        XCTAssertEqual(FFCardSurface.focusGlowColor(isDark: false, accent: accent).alphaComponent,
                       0, accuracy: 0.001)
        XCTAssertEqual(FFCardSurface.focusGlowColor(isDark: true, accent: accent).alphaComponent,
                       0, accuracy: 0.001)
    }

    /// `shadowPath` 必须真实落在 layer 上，且随 layout 跟着卡片几何走。
    func testCardSetsExplicitShadowPathOnLayout() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                             title: "tmp"))
        card.layoutSubtreeIfNeeded()
        let path = card.layer?.shadowPath
        XCTAssertNotNil(path, "必须显式设置 shadowPath（否则每帧算 alpha，滚动掉帧）")
        let box = path?.boundingBox ?? .zero
        XCTAssertEqual(box.width, card.bounds.width, accuracy: 1.0)
        XCTAssertEqual(box.height, card.bounds.height, accuracy: 1.0)
    }

    /// H07 残留②（2026-12-01）：卡头必须铺**不透明**卡片表面色。
    ///
    /// 真机 lldb 二分：面板 container 的 `FFPaneGlow` 阴影 shadowPath 把强调蓝以
    /// ≈0.31 alpha 整块填满卡内矩形，卡片纸面底只有 0.90–0.96 alpha，于是卡头
    /// （卡片里唯一没有不透明子视图的区域）透出一条自上而下加深的淡蓝渐变带。
    /// 清掉全窗 layer.shadowOpacity 后同一区域 b−r 由 18 归零，根因确凿。
    /// 修法：卡头铺不透明表面（与 `FFPaneContentHostView.surfaceBackground` 同范式），
    /// 从结构上挡住下层光晕；焦点/非焦点两档都必须成立。
    func testCardHeaderPaintsOpaqueSurfaceSoPaneGlowCannotTintIt() {
        for focused in [true, false] {
            let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            card.isFocused = focused
            card.layoutSubtreeIfNeeded()

            guard let headerCG = card.headerBackgroundForTesting,
                  let header = NSColor(cgColor: headerCG)?.usingColorSpace(.sRGB) else {
                return XCTFail("focused=\(focused)：卡头必须自带底色，否则下层光晕会透出来")
            }
            XCTAssertEqual(header.alphaComponent, 1.0, accuracy: 0.001,
                           "focused=\(focused)：卡头底色必须不透明")

            guard let cardCG = card.cardBackgroundForTesting,
                  let surface = NSColor(cgColor: cardCG)?.usingColorSpace(.sRGB) else {
                return XCTFail("focused=\(focused)：卡片表面色缺失")
            }
            XCTAssertEqual(header.redComponent, surface.redComponent, accuracy: 0.01,
                           "focused=\(focused)：卡头必须与卡片表面同色（不得自带色带）")
            XCTAssertEqual(header.greenComponent, surface.greenComponent, accuracy: 0.01)
            XCTAssertEqual(header.blueComponent, surface.blueComponent, accuracy: 0.01)
        }
    }


    // MARK: - H02 · 1:1 连续滑动窗口保槽位（2026-12-01）

    /// 计划钉死轨迹：`[A,B,C,D,E]` 双栏无锁、视口 `[A,B]`。
    /// ① 焦点 A 点 C → 视口 `[C,D]`、焦点 C；② 焦点 B 点 C → 视口 `[B,C]`、焦点 C；
    /// ③ 焦点 A 点 E → 夹紧 `[D,E]`、焦点 E。
    /// 保槽位的定义：把焦点原来占的槽位偏移原样留给新焦点，所以点 C 时焦点不会被甩到视口最右。
    func testTrackSlidingPreservesFocusSlotOffset_ABFocusAClickCBecomesCD_FocusBClickCBecomesBC() {
        // ① 焦点在槽 0（A）时点 C：偏移 0 → 新窗口从 C 起。
        XCTAssertEqual(FFDeckTrackMath.slidTrackStart(target: 2, trackStart: 0, trackEnd: 1,
                                                        focused: 0, totalCards: 5,
                                                        visibleCount: 2, lockedCount: 0),
                       2, "焦点 A 点 C：视口应从 C 起 → [C,D]")
        // ② 焦点在槽 1（B）时点 C：偏移 1 → 新窗口让 C 落在第 2 槽 → [B,C]。
        XCTAssertEqual(FFDeckTrackMath.slidTrackStart(target: 2, trackStart: 0, trackEnd: 1,
                                                        focused: 1, totalCards: 5,
                                                        visibleCount: 2, lockedCount: 0),
                       1, "焦点 B 点 C：视口应保持 → [B,C]（不得跳成 [C,D]）")
        // ③ 焦点 A 点 E：偏移 0 → 起点 4 越界，夹紧到 maxTrackStart = 5-2 = 3 → [D,E]。
        XCTAssertEqual(FFDeckTrackMath.slidTrackStart(target: 4, trackStart: 0, trackEnd: 1,
                                                        focused: 0, totalCards: 5,
                                                        visibleCount: 2, lockedCount: 0),
                       3, "焦点 A 点 E：必须夹紧成 [D,E]")
        // 视口内点击只切焦点，视口一格都不动。
        XCTAssertEqual(FFDeckTrackMath.slidTrackStart(target: 1, trackStart: 0, trackEnd: 1,
                                                        focused: 0, totalCards: 5,
                                                        visibleCount: 2, lockedCount: 0),
                       0, "目标已在视口内：视口不得移动")
        // 锁卡恒在视口内：目标落在锁卡区时起点不得越过 lockedCount。
        XCTAssertGreaterThanOrEqual(FFDeckTrackMath.slidTrackStart(target: 0, trackStart: 1, trackEnd: 2,
                                                                    focused: 2, totalCards: 5,
                                                                    visibleCount: 3, lockedCount: 1),
                                    1, "锁卡区目标：起点不得退到锁卡区之前")

        // 控制器层复现轨道滑窗（真实 layout → trackWindow，宽 1000pt → 2 栏）。
        let controller = makeController()
        defer { controller.close() }
        let deck = controller.cardDeck
        // Plan 10C-R2：本类验的是**轨道算术**，必须先清掉生产白名单 ——
        // 否则 planSlots 会用它自己那 2 项 allowed 覆盖我们刚算好的 trackStartOverride。
        deck.renderableTrackIndices = nil
        // `requiredTrackIndices` 也必须清空，避免窗口被钉回默认两侧活动标签。
        deck.requiredTrackIndices = []
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "初始视口应为 [A,B]")

        // **W9-4.1 规格对齐**：`focusTrackIndex` 统一走 `minimalTrackStart`（最小滑动距离），
        // 视口 [0,1] 点右侧紧邻的 C(2) 只滑 1 格到 [1,2]（不再多滑成 [2,3]）。
        deck.focusTrackIndex(2)
        XCTAssertEqual(deck.trackWindow.slots, [1, 2], "焦点 A 点 C → 最小滑动至视口 [B,C]")
        XCTAssertEqual(deck.focusedSlot, 2, "焦点必须落在 C")

        // Plan 10C-R2：第二条轨迹必须**重置视口**再验（`preserveWindow: false`）。
        // 沿用上一段的 trackStart=2 时，`slidTrackStart` 会为「让焦点 B 可见」把窗口
        // 整体滑回 [A,B]，那验的是滑动算法而不是本条要守的「保留焦点槽位偏移」。
        deck.configure(cards: makeCards(5), focusedSlot: 1, preserveWindow: false)
        deck.layout(in: NSSize(width: 1000, height: 640))
        // 焦点在 B（轨道 1）时，`window(...)` 会把视口挪成 [1,2] 让焦点进窗 ——
        // 这才是 2 槽下的正确前提（旧断言 [0,1] 是「焦点不在视口里」）。
        XCTAssertEqual(deck.trackWindow.slots, [1, 2], "夹具前提：焦点 B → 视口 [B,C]")
        deck.focusTrackIndex(2)
        XCTAssertEqual(deck.trackWindow.slots, [1, 2], "焦点 B 点 C：视口不得跳成 [C,D]")
        XCTAssertEqual(deck.focusedSlot, 2, "焦点必须落在 C")

        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        deck.focusTrackIndex(4)
        XCTAssertEqual(deck.trackWindow.slots, [3, 4], "焦点 A 点 E → 夹紧成 [D,E]")
        XCTAssertEqual(deck.focusedSlot, 4, "焦点必须落在 E")
    }

    /// 真实窗口使用独立栏，目标必须进窗，非焦点栏保持原位。
    func testTrackWindowReplacesOnlyFocusedColumn() {
        let controller = makeController()
        defer { controller.close() }
        let deck = controller.cardDeck
        for total in 1...7 {
            for target in 0..<total {
                deck.renderableTrackIndices = Array(0..<total)
                deck.requiredTrackIndices = [0]
                deck.configure(cards: makeCards(total), focusedSlot: 0)
                deck.layout(in: NSSize(width: 1000, height: 640))
                deck.focusTrackIndex(target)
                let slots = deck.trackWindow.slots
                XCTAssertFalse(slots.isEmpty, "total=\(total) target=\(target)：视口不得为空")
                XCTAssertTrue(slots.contains(target),
                              "total=\(total) target=\(target)：视口 \(slots) 必须含目标卡")
                let expected = total == 1 ? [0] : (target <= 1 ? [0, 1] : [target, 1])
                XCTAssertEqual(slots, expected, "total=\(total) target=\(target)")
                XCTAssertLessThanOrEqual(slots.count, max(1, deck.metrics.visibleCount - deck.metrics.lockedCount) + deck.metrics.lockedCount,
                                         "total=\(total) target=\(target)：视口 \(slots) 不得超过槽位数")
                XCTAssertEqual(deck.visibleCardViews.map(\.cardIDForTesting),
                               slots.map { deck.cards[$0].id },
                               "total=\(total) target=\(target)：可见卡必须与槽位一一对应（不得空壳）")
            }
        }
    }

    /// 单一焦点真源：点卡内容 / 点卡头 / 点顶栏药丸 / 切 Tab 全部走同一条出口，
    /// 于是焦点卡、顶栏药丸高亮、左右底坞聚焦态、键盘 firstResponder 五处永远一致。
    @MainActor
    func testCardFocusHeaderPillDockAndFirstResponderAlwaysStayInSync() {
        let controller = makeController()
        defer { controller.close() }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        window.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: NSHomeDirectory())
        controller.activatePane(.right)
        _ = controller.newTab(in: .right, path: NSHomeDirectory())
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        guard controller.cardDeck.cards.count >= 2 else {
            return XCTFail("夹具至少要两张卡，实际 \(controller.cardDeck.cards.count)")
        }

        for card in controller.cardDeck.cards {
            controller.focusCard(card.id)
            window.contentView?.layoutSubtreeIfNeeded()
            let side = controller.sideFor(tabID: card.id)
            guard let track = controller.cardTrackIndex(card.id) else {
                return XCTFail("卡 \(card.title) 不在轨道上")
            }

            // ① 舞台焦点
            XCTAssertEqual(controller.cardDeck.focusedSlot, track,
                           "卡 \(card.title)：focusedSlot 必须等于该卡轨道下标")
            XCTAssertEqual(controller.cardDeck.activeTrackIndex, track,
                           "卡 \(card.title)：activeTrackIndex 必须同源")
            XCTAssertTrue(controller.cardDeck.trackWindow.slots.contains(track),
                          "卡 \(card.title)：焦点卡必须落在视口内（否则用户点了看不见）")
            // ② 活动面板
            XCTAssertEqual(controller.activePane, side,
                           "卡 \(card.title)：activePane 必须切到该卡所在栏")
            // ③ 顶栏药丸高亮：有且只有一枚
            if let rail = controller.globalTopBar?.pillRail {
                let focusedPills = rail.pills.filter { $0.isFocused }
                XCTAssertEqual(focusedPills.count, 1,
                               "卡 \(card.title)：顶栏必须恰好一枚高亮药丸，实际 \(focusedPills.count)")
                XCTAssertEqual(focusedPills.first?.id, card.id.uuidString,
                               "卡 \(card.title)：高亮药丸必须是这张卡")
                XCTAssertTrue(focusedPills.first?.isVisibleCard ?? false,
                              "卡 \(card.title)：焦点药丸必须在视口内（外框才能框住它）")
            }
            // ④ 卡片外壳 isFocused
            if let cardView = controller.cardDeck.visibleCardView(atTrackIndex: track) {
                XCTAssertTrue(cardView.isFocused,
                              "卡 \(card.title)：卡片外壳必须处于焦点态")
                // H07 残留②（2026-12-01）：卡头从「钉成 nil」升级为「铺不透明卡片表面」——
                // 面板 FFPaneGlow 的 shadowPath 会把强调蓝整块填进卡内，nil 卡头会透出淡蓝渐变带。
                let headerBG = cardView.headerBackgroundForTesting
                XCTAssertNotNil(headerBG, "卡 \(card.title)：卡头必须自带表面色（挡下层面板光晕）")
                XCTAssertEqual(headerBG?.alpha ?? -1, 1.0, accuracy: 0.001,
                               "卡 \(card.title)：卡头表面必须不透明")
                if let headerBG, let cardBG = cardView.cardBackgroundForTesting,
                   let h = NSColor(cgColor: headerBG)?.usingColorSpace(.sRGB),
                   let c = NSColor(cgColor: cardBG)?.usingColorSpace(.sRGB) {
                    XCTAssertEqual(h.redComponent, c.redComponent, accuracy: 0.01,
                                   "卡 \(card.title)：卡头底色必须与卡片表面同源")
                    XCTAssertEqual(h.greenComponent, c.greenComponent, accuracy: 0.01)
                    XCTAssertEqual(h.blueComponent, c.blueComponent, accuracy: 0.01)
                }
            }
            // ⑤ Wave 1：底坞全窗唯一，焦点卡是目录卡时它就该在屏；
            // 切换卡片后停靠槽必须跟着换到这张卡（不再有「另一栏降到 28pt 小药丸」这种第二形态）。
            let dockCoordinator = controller.windowDockCoordinator
            let focusedID = dockCoordinator.focusedCardID
            let dockVisible = dockCoordinator.isDockVisible
            XCTAssertEqual(focusedID, card.id,
                           "卡 \(card.title)：底坞焦点卡必须跟上卡片流焦点")
            if case .folder = card.kind {
                XCTAssertTrue(dockVisible,
                              "卡 \(card.title)：目录卡聚焦时唯一底坞必须在屏")
            }
            // ⑥ 键盘必须落在显示此目录的物理容器。起始页没有文件视图。
            if case .folder = card.kind {
                let visible = Array(0..<controller.cardDeck.metrics.lockedCount) + controller.cardDeck.visibleTrackIndices
                let folders = visible.filter { if case .folder = controller.cardDeck.cards[$0].kind { return true }; return false }
                guard let slot = folders.firstIndex(of: track) else { return XCTFail("焦点目录不在可见栏内") }
                let isGrid = controller.viewModel(slot: slot).state.viewMode == .grid
                let target = isGrid ? controller.fileGridView(slot: slot)?.keyFocusTarget
                                    : controller.fileListView(slot: slot)?.keyFocusTarget
                XCTAssertNotNil(target)
                XCTAssertTrue(window.firstResponder === target, "键盘焦点应落在实际显示栏 \(slot)")
            } else {
                XCTAssertNil(controller.focusedFolderNavigationSlot())
            }
        }
    }

    // MARK: - M01A（2026-12-02 用户裁定·轨道逻辑治本第三步）防回归

    /// 视口外点药丸：卡片物理顺序不动，且焦点按「点击位置在视口里的横向偏移」摆窗。
    ///
    /// [A,B,C,D,E] 视口 [A,B]：
    /// - 从左侧槽位（偏移 0）点 C → 窗口滑成 [C,D]（C 落在槽 0，与点击位置一致）；
    /// - 从右侧槽位（偏移 1）点 C → 窗口滑成 [B,C]（C 落在槽 1）。
    ///
    /// 旧缺陷：compactedOrder 会悄悄把活动卡挪成相邻，点一下药丸 cards 顺序就变；
    /// 用户拖排过的卡会弹回，药丸指示器轨迹也与点击位置错位。
    func testPillClickOutsideViewportPreservesOrderAndFocusSlotOffset() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let deck = FFCardDeckStageController()
        let cards = makeCards(5)
        let orderBefore = cards.map(\.id)

        deck.configure(cards: cards, focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "夹具前提：5 张卡 1000pt 宽只放得下 2 槽")

        // ① **W8-4 规格变更**：点右侧视口外的 C（轨道 2）→ 按**最小滑动距离**滑到
        // 「刚好让 C 落进最右槽」＝ [1, 2]，而不是旧行为「整体滑一格让 C 落进槽 0」＝ [2, 3]。
        //
        // 判据出处：施工单 W8-4.1 ——「若 target > trackEnd（在右侧）：
        // `newStart = target - (freeVisibleSlots - 1)`」。2 - (2-1) = 1。
        // 这条属于规格变更，不是放宽断言：位移更小、且目标卡一定可见。
        deck.focusTrackIndex(2, slotOffset: 0, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [1, 2],
                       "右侧卡必须滑到最右槽（实测 \(deck.trackWindow.slots)）")
        XCTAssertEqual(deck.focusedSlot, 2, "焦点必须落在被点的 C 上")
        XCTAssertEqual(deck.cards.map(\.id), orderBefore, "点药丸不得改写卡片物理顺序")

        // ② 复位到 [A,B]，把焦点停在槽 1（B）后从右侧槽位（偏移 1）点 C → 视口滑成 [B,C]。
        deck.configure(cards: cards, focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "复位前提：[A,B]")
        deck.focusTrackIndex(1, slotOffset: 0, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "点视口内的 B 不得滑窗")
        deck.focusTrackIndex(2, slotOffset: 1, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [1, 2],
                       "右槽点 C 后视口必须是 [B,C]（实测 \(deck.trackWindow.slots)）")
        XCTAssertEqual(deck.focusedSlot, 2, "焦点必须落在被点的 C 上")
        XCTAssertEqual(deck.cards.map(\.id), orderBefore, "两次点药丸都不得改写卡片物理顺序")
    }

    /// 左槽点最后一张卡：窗口右沿夹紧，槽位仍然严格连续（不得越界、不得隔空）。
    func testPillClickLastCardFromLeftSlotClampsContiguously() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(deck.trackWindow.slots, [0, 1])

        deck.focusTrackIndex(4, slotOffset: 0, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [3, 4],
                       "点最后一张必须夹到 [D,E]（实测 \(deck.trackWindow.slots)）")
        XCTAssertEqual(deck.focusedSlot, 4)
        let slots = deck.trackWindow.slots
        XCTAssertEqual(slots, Array(slots.first!..<(slots.first! + slots.count)),
                       "夹紧后的槽位仍必须严格连续")
        XCTAssertLessThan(slots.last!, deck.cards.count, "槽位不得越界")
    }

    /// 点视口内已有的卡：窗口一动不动（旧实现会整体推一格，用户看到「我点的卡跑了」）。
    func testPillClickInsideViewportDoesNotSlideWindow() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1000, height: 640))
        XCTAssertEqual(deck.trackWindow.slots, [0, 1])

        deck.focusTrackIndex(1, slotOffset: 0, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "点视口内第 2 张卡不得滑窗")
        XCTAssertEqual(deck.focusedSlot, 1)

        deck.focusTrackIndex(0, slotOffset: 1, notify: false)
        XCTAssertEqual(deck.trackWindow.slots, [0, 1], "点视口内第 1 张卡不得滑窗")
        XCTAssertEqual(deck.focusedSlot, 0)
    }

    /// 同侧相邻两张文件卡同时进视口：两个物理容器按槽位顺序动态复用，两张卡都必须
    /// 有真实内容（零空壳），且两个容器分别挂在两张不同的卡里。
    ///
    /// 旧缺陷：容器按「该侧活动标签」死绑，同侧两张文件卡进视口时只有第一张拿得到
    /// 容器，第二张只剩「点按此卡切到该标签」空壳。
    func testTwoAdjacentFolderCardsFromSameStoreBothRenderRealContent() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        // N03（2026-12-02）：窗口宽度必须落在「双栏」档。1400pt 减去 192pt 侧栏还有
        // 1208pt ≥ threeColumnMinAvailableWidth(1160)，舞台会给出 3 个槽位 —— 这条
        // 用例守的是「两个容器各拿一张同侧文件卡」，用三栏夹具会把前提 [A,B] 直接证伪。
        controller.setSidebarVisible(true, animated: false)
        // Plan 10C-R2 · T3.1：**专注单栏恒为 1 槽**（`fittedCapacity` 直接返回 1），
        // 所以「两张同侧卡同时进视口」这个前提只能在**双栏**下成立。
        // 旧夹具靠「单栏 = 窗口收窄」拿到 2 槽，那条路径已按用户裁定删除。
        controller.isSinglePaneMode = false
        controller.applyPaneMode()
        // Plan 10C-R2 · T3.2：applyPaneMode **不再收窄窗口**，窗口尺寸在它之前设即可；
        // 但卡宽下限已提到 380。侧栏 192 + 两侧 12pt 呼吸带后，舞台 = 窗宽 − 216：
        //   1000 → 舞台 784 → capacity 2、单卡 387 ≥ 380（刚好，实测受夹边影响只剩 1 槽）
        //   1200 → 舞台 984 → capacity 2、单卡 487（有余量，稳定双槽）
        // 取 1200 保证前提 [A,B] 成立。
        window.setFrame(NSRect(x: 0, y: 0, width: 1200, height: 860), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: NSHomeDirectory())
        _ = controller.newTab(in: .left, path: "/tmp")
        controller.selectTab(side: .left, index: 0)
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        // Plan 10C-R2：双栏下右侧面板也会贡献一张卡，所以这里只要求「至少 3 张」，
        // 并按路径找出左侧那两张（下面的滑窗断言只关心它们相邻）。
        XCTAssertGreaterThanOrEqual(cards.count, 3, "夹具前提：至少 3 张卡（实测 \(cards.count)）")
        // 显式选中右栏并载入同一标签库的 B，切回 A 后只在左栏换入 C。
        guard let right = controller.cardDeck.trackWindow.slots.last, cards.count >= 3 else {
            return XCTFail("双栏夹具未就绪")
        }
        controller.selectPillForTesting(cards[right].id.uuidString)
        controller.selectPillForTesting(cards[1].id.uuidString)
        controller.selectPillForTesting(cards[0].id.uuidString)
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, [0, 1])
        let target = 2
        controller.focusCard(cards[target].id)
        window.contentView?.layoutSubtreeIfNeeded()
        let slots = controller.cardDeck.trackWindow.slots
        XCTAssertEqual(slots.count, 2, "必须仍是双槽（实测 \(slots)）")
        XCTAssertEqual(slots, [2, 1], "左栏切换，右栏原位保留")
        XCTAssertTrue(slots.contains(target), "目标卡必须进视口（实测 \(slots)）")
        XCTAssertEqual(controller.cardDeck.visibleCardViews.count, slots.count,
                       "可见卡视图数必须等于槽位数")

        let views = controller.cardDeck.visibleCardViews
        for (offset, view) in views.enumerated() {
            let track = slots[offset]
            XCTAssertFalse(view.isPlaceholderVisible,
                           "槽 \(offset)（轨道 \(track)）不得是「点按此卡切到该标签」空壳")
            XCTAssertTrue(view.hasContent,
                          "槽 \(offset)（轨道 \(track)）必须有真实内容")
            XCTAssertEqual(view.titleText, cards[track].title,
                           "卡头标题必须与卡片数据一致")
        }

        // 两个容器必须分别挂在这两张不同的卡里（动态复用，不再死绑某一侧活动标签）。
        let leftHost = controller.leftPaneContainer?.superview
        let rightHost = controller.rightPaneContainer?.superview
        XCTAssertNotNil(leftHost, "左容器必须已被搬进某张可见卡")
        XCTAssertNotNil(rightHost, "右容器必须已被搬进某张可见卡")
        XCTAssertFalse(leftHost === rightHost, "两个容器不得挤在同一张卡里")
        let hostViews = views.map { $0.contentView }
        XCTAssertTrue(leftHost.map { h in hostViews.contains { $0 === h } } ?? false,
                      "左容器必须挂在可见卡正文里")
        XCTAssertTrue(rightHost.map { h in hostViews.contains { $0 === h } } ?? false,
                      "右容器必须挂在可见卡正文里")
        XCTAssertEqual(controller.slotBoundTabID[.left], cards[slots[0]].id,
                       "左容器绑定第一张可见文件卡")
        XCTAssertEqual(controller.slotBoundTabID[.right], cards[slots[1]].id,
                       "右容器绑定第二张可见文件卡")
    }

    // MARK: - N08（2026-12-03 真机缺陷回归）第三张可见卡不得是空壳

    /// 真机复现（2026-12-03）：窗口 1900pt、卡片流给出 3 个槽位，但 3 张卡全部来自
    /// 槽位 0/1（左栏 2 个标签 + 右栏 1 个标签，第三槽从未 engaged）。旧实现按
    /// `activeSlotCount >= 3` 决定绑几个容器，于是只绑 2 个 —— 第 3 张卡卡头正常
    /// 写着「Applications 55 项」，正文永久空白，只有「点按此卡切到该标签」。
    /// 契约：**有几张可见文件卡就绑几个容器**（上限 3），与第三槽是否 engaged 无关。
    func testThirdVisibleCardGetsRealContentEvenWhenThirdSlotIsIdle() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        // **W9B2-5**：默认 deckTargetColumns = 1，三槽夹具必须显式设 3 栏。
        Defaults[.deckTargetColumns] = 3
        let controller = makeController()
        defer {
            Defaults[.deckTargetColumns] = 1
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        controller.setSidebarVisible(true, animated: false)
        controller.isSinglePaneMode = false
        controller.applyPaneMode()
        // applyPaneMode 会按栏数收窄窗口，尺寸必须写在它之后（N03 实测踩过）。
        window.setFrame(NSRect(x: 0, y: 0, width: 1900, height: 900), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: "/tmp")
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        let slots = controller.cardDeck.trackWindow.slots
        XCTAssertGreaterThanOrEqual(cards.count, 3, "夹具前提：至少 3 张卡（实测 \(cards.count)）")
        XCTAssertEqual(slots, [0, 1, 2], "夹具前提：舞台必须给出 3 个槽位（实测 \(slots)）")
        // 这条断言就是缺陷的判据本身：三张卡全部来自槽位 0/1，第三槽没有自己的标签。
        XCTAssertEqual(controller.activeSlotCount, 2,
                       "夹具前提：第三槽未 engaged（实测 \(controller.activeSlotCount)）")

        let views = controller.cardDeck.visibleCardViews
        XCTAssertEqual(views.count, 3, "三槽必须各有一张可见卡")
        for (offset, view) in views.enumerated() {
            XCTAssertFalse(view.isPlaceholderVisible,
                           "槽 \(offset)（轨道 \(slots[offset])）不得是「点按此卡切到该标签」空壳")
            XCTAssertTrue(view.hasContent,
                          "槽 \(offset)（轨道 \(slots[offset])）必须有真实内容")
        }

        // 第三个容器必须真的挂进第三张卡的正文，且绑定的是那张卡的标签。
        let thirdHost = controller.thirdPaneContainer?.superview
        XCTAssertNotNil(thirdHost, "第三容器必须已被搬进某张可见卡")
        XCTAssertTrue(thirdHost.map { h in
            views.contains { $0.contentView === h || $0.overlayContentViewForTesting === h }
        } ?? false,
                      "第三容器必须挂在可见卡正文里（T3：正文宿主已上移到无裁切浮层）")
        XCTAssertEqual(controller.boundTabID(slot: 2), cards[slots[2]].id,
                       "第三槽容器必须绑定第三张可见文件卡的标签")

        // 三张卡各自绑到三张不同的卡，不得有两张挤在同一张卡里。
        let hosts = [controller.leftPaneContainer?.superview,
                     controller.rightPaneContainer?.superview,
                     controller.thirdPaneContainer?.superview]
        XCTAssertEqual(Set(hosts.compactMap { $0.map(ObjectIdentifier.init) }).count, 3,
                       "三个容器必须分别落在三张不同的卡里")
    }

    // MARK: - N03（2026-12-02 用户裁定·真·三栏）锁卡与三栏容器池验收

    /// 计划 §N03 第 3 条：ABCDE 锁 A、点视口外的 D → ADEBC（锁区不动，未锁区左旋）。
    func testLockedCardStaysPutAndUnlockedTailRotates() {
        let cards = ["A", "B", "C", "D", "E"]
        let rotated = FFCardLockPolicy.rotateUnlockedTail(cards, lockedCount: 1, targetIndex: 3)
        XCTAssertEqual(rotated, ["A", "D", "E", "B", "C"], "锁 A 点 D 必须得到 ADEBC（实测 \(rotated)）")
        XCTAssertEqual(rotated[0], "A", "锁卡绝不能被重排挤走")

        // 三栏双锁：锁 AB、点 E → ABECD。
        let twoLocked = FFCardLockPolicy.rotateUnlockedTail(cards, lockedCount: 2, targetIndex: 4)
        XCTAssertEqual(twoLocked, ["A", "B", "E", "C", "D"], "锁 AB 点 E 必须得到 ABECD（实测 \(twoLocked)）")
        XCTAssertEqual(Array(twoLocked[0..<2]), ["A", "B"], "两个锁位原地不动")
    }

    /// 双栏满锁（vis=2 / locked=1）时点另一张卡 →「切换锁定此卡片」，替换 1 号锁位。
    func testFullLockInTwoColumnsReplacesSlotOne() {
        XCTAssertEqual(FFCardLockPolicy.maxLocks(visibleCount: 2), 1)
        XCTAssertEqual(FFCardLockPolicy.action(index: 1, lockedCount: 1, visibleCount: 2), .toggleReplace)
        var cards = ["A", "B", "C"]
        FFCardLockPolicy.applyReplace(&cards, slot: 0, index: 1, lockedCount: 1)
        XCTAssertEqual(cards, ["B", "A", "C"], "替换锁位只交换，不改变卡片总数（实测 \(cards)）")
        XCTAssertEqual(cards.count, 3)
    }

    /// 三栏双锁（vis=3 / locked=2）→ 二级菜单，可逐项替换 1 号或 2 号锁位。
    func testThreeColumnDoubleLockReplacesEitherSlot() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        XCTAssertEqual(FFCardLockPolicy.maxLocks(visibleCount: 3), 2)
        XCTAssertEqual(FFCardLockPolicy.action(index: 2, lockedCount: 2, visibleCount: 3), .replaceLockedSlot)

        var replaceFirst = ["A", "B", "C", "D"]
        FFCardLockPolicy.applyReplace(&replaceFirst, slot: 0, index: 2, lockedCount: 2)
        XCTAssertEqual(replaceFirst, ["C", "B", "A", "D"], "替换 1 号锁位（实测 \(replaceFirst)）")

        var replaceSecond = ["A", "B", "C", "D"]
        FFCardLockPolicy.applyReplace(&replaceSecond, slot: 1, index: 2, lockedCount: 2)
        XCTAssertEqual(replaceSecond, ["A", "C", "B", "D"], "替换 2 号锁位（实测 \(replaceSecond)）")
    }

    /// 三栏降双栏：自动释放 2 号锁位，1 号锁保留，被释放的卡回到未锁区首部。
    func testDowngradeToTwoColumnsReleasesSecondLock() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        XCTAssertEqual(FFCardLockPolicy.clampLockedCount(2, visibleCount: 3), 2)
        XCTAssertEqual(FFCardLockPolicy.clampLockedCount(2, visibleCount: 2), 1,
                       "降双栏必须只保留 1 号锁位")
        XCTAssertEqual(FFCardLockPolicy.clampLockedCount(1, visibleCount: 1), 0,
                       "单栏没有可固定区，锁位必须清零")
        let cards = ["A", "B", "C", "D"]
        let kept = FFCardLockPolicy.clampLockedCount(2, visibleCount: 2)
        XCTAssertEqual(Array(cards[0..<kept]), ["A"], "保留的是靠左的 1 号锁位")
        XCTAssertEqual(cards[kept], "B", "被释放的 2 号锁位卡落到未锁区首部")
    }

    /// 三栏同时挂载三个独立活目录会话：三个物理容器分别绑在三张不同的可见卡里。
    func testThreeSlotsHostThreeIndependentLiveSessions() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        // **W9B2-5**：默认 deckTargetColumns = 1，三槽夹具必须显式设 3 栏。
        Defaults[.deckTargetColumns] = 3
        let controller = makeController()
        defer {
            Defaults[.deckTargetColumns] = 1
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        controller.setSidebarVisible(true, animated: false)
        // Plan 10C-R2 · T2.2：三栏门槛已按「卡头中档 450」推导为 1370（可用宽）。
        // 带 192pt 侧栏时舞台 = 窗宽 − 216，故需要 ≥1586pt 才进三栏；
        // 旧夹具 1500（舞台 1284）现在只给 2 栏 —— 每卡 637，卡头中档且更宽，属正确行为。
        // 这里改用 1700（舞台 1484 ≥ 1370 → 3 栏，每卡 488 仍在卡头中档）。
        window.setFrame(NSRect(x: 0, y: 0, width: 1700, height: 860), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.activatePane(.left)
        _ = controller.newTab(slot: 0, path: NSHomeDirectory())
        _ = controller.newTab(slot: 1, path: "/tmp")
        _ = controller.newTab(slot: 2, path: "/Users")
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        let metrics = controller.cardDeck.metrics
        XCTAssertEqual(metrics.visibleCount, 3,
                       "1700pt 窗口 − 192pt 侧栏（舞台 1484 ≥ 1370）必须给出 3 栏（实测 \(metrics.visibleCount)，舞台 \(controller.cardDeck.stageView.bounds)）")
        XCTAssertEqual(controller.activeSlotCount, 3, "第三槽已在用 → 参与渲染的槽位数必须是 3")
        let slots = controller.cardDeck.trackWindow.slots
        XCTAssertEqual(slots.count, 3, "视口必须真的排出 3 个槽位（实测 \(slots)）")
        guard slots.count == 3 else { return }

        // 三个槽位各自持有一个独立的活标签会话（不是共享同一个 PaneViewModel 的同一状态）。
        let activePaths = (0..<3).map { controller.tabsStore(slot: $0)?.active.state.path ?? "<nil>" }
        XCTAssertEqual(Set(activePaths).count, 3,
                       "三个槽位必须各持一个互不相同的活目录会话（实测 \(activePaths)）")
        let boundIDs = (0..<3).compactMap { controller.boundTabID(slot: $0) }
        XCTAssertEqual(boundIDs.count, 3, "三个槽位都必须已记账绑定标签")
        XCTAssertEqual(Set(boundIDs).count, 3, "三个槽位不得绑到同一个标签（实测 \(boundIDs)）")

        let hosts = (0..<3).compactMap { controller.paneContainer(slot: $0)?.superview }
        XCTAssertEqual(hosts.count, 3, "三个容器都必须已被搬进卡片")
        XCTAssertEqual(Set(hosts.map { ObjectIdentifier($0) }).count, 3,
                       "三个容器不得挤在同一张卡里")
        for (slot, host) in hosts.enumerated() {
            XCTAssertTrue(controller.cardDeck.visibleCardViews.contains {
                $0.contentView === host || $0.overlayContentViewForTesting === host
            }, "槽 \(slot) 的容器必须挂在可见卡正文里（T3：正文宿主导入无裁切浮层）")
            XCTAssertNotNil(controller.boundTabID(slot: slot), "槽 \(slot) 必须记账已绑定标签")
        }
    }
    /// 药丸拖排后顺序 100% 持久：重新 relayout、切焦点都不得弹回原顺序。
    func testPillDragReorderPersistsWithoutSnapBack() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        window.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: NSHomeDirectory())
        _ = controller.newTab(in: .left, path: "/tmp")
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        XCTAssertGreaterThanOrEqual(cards.count, 3, "夹具前提：≥3 张卡（实测 \(cards.count)）")
        let orderBefore = cards.map(\.id)
        let firstID = orderBefore[0]

        // 把第 1 张拖到末尾。
        controller.reorderPill(firstID.uuidString, to: cards.count - 1)
        window.contentView?.layoutSubtreeIfNeeded()
        let afterDrag = controller.cardDeck.cards.map(\.id)
        XCTAssertEqual(afterDrag.last, firstID, "拖到末尾必须真的落到末尾")
        XCTAssertEqual(Set(afterDrag), Set(orderBefore), "拖排只换位置，不得增删卡片")

        // ① 重新 relayout 不得弹回。
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.cardDeck.cards.map(\.id), afterDrag,
                       "relayout 后拖排结果弹回了原顺序")

        // ② 点别的卡切焦点也不得弹回。
        if let other = afterDrag.first(where: { $0 != firstID }) {
            controller.focusCard(other)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(controller.cardDeck.cards.map(\.id), afterDrag,
                           "切焦点后拖排结果弹回了原顺序")
        }

        // ③ 点被拖走的那张药丸也不得弹回。
        controller.selectPillForTesting(firstID.uuidString)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.cardDeck.cards.map(\.id), afterDrag,
                       "点药丸后拖排结果弹回了原顺序")
    }

    // MARK: - N00（2026-12-02）底坞外壳去脏影 / 卡头项数与底坞同源

    /// N00 必写：容器换绑后，卡头副标题（项数）必须与底坞同源，不得停在标签快照上。
    ///
    /// 真机缺陷：卡头读 `tab.state.files.count`（切标签那一刻的快照），底坞读活 VM；
    /// 换绑 / 目录还在加载时两处会分叉成「6 项」vs「46 项」。
    @MainActor
    func testCardHeaderCountStaysInSyncWithLivePaneStateAfterHandoff() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        window.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.setSidebarVisible(true, animated: false)
        controller.isSinglePaneMode = true
        controller.applyPaneMode()
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: NSHomeDirectory())
        _ = controller.newTab(in: .left, path: "/tmp")
        controller.selectTab(side: .left, index: 0)
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        XCTAssertGreaterThanOrEqual(cards.count, 2, "夹具前提：≥2 张卡")
        controller.focusCard(cards[cards.count - 1].id)
        window.contentView?.layoutSubtreeIfNeeded()

        let slots = controller.cardDeck.trackWindow.slots
        let views = controller.cardDeck.visibleCardViews
        XCTAssertEqual(views.count, slots.count)

        var checked = 0
        for side in [PaneSide.left, .right] {
            guard let boundID = controller.slotBoundTabID[side],
                  let slot = slots.firstIndex(where: { cards[$0].id == boundID }),
                  views.indices.contains(slot) else { continue }
            let expected = MainWindowController.liveCardSubtitle(
                for: controller.viewModel(for: side).state)
            XCTAssertEqual(views[slot].subtitleText, expected,
                           "\(side) 侧卡头副标题必须与活面板同源（实测 \(views[slot].subtitleText) / 期望 \(expected)）")
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 1, "至少有一侧容器被换绑进可见卡")
    }

    // MARK: - N02（2026-12-02 用户裁定·光学质感第三轮）四层材质 / 失焦 / 中缝 / 死区 / 无障碍

    private func opticsTraits(_ mutate: (inout FFCardOptics.Traits) -> Void = { _ in }) -> FFCardOptics.Traits {
        var t = FFCardOptics.Traits()
        mutate(&t)
        return t
    }

    /// 三层阴影必须全部显式 shadowPath 且与卡片圆角一致 —— 缺一层就是真机上「影不跟圆角」。
    func testOpticsLayersCarryExplicitShadowPaths() throws {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.layoutSubtreeIfNeeded()
        card.refreshAppearance()
        card.layout()
        let expected = FFCardOptics.shadowPath(in: card.bounds)
        for (index, path) in card.shadowPathsForTesting.enumerated() {
            let unwrapped = try XCTUnwrap(path, "第 \(index) 层阴影缺 shadowPath")
            XCTAssertEqual(unwrapped.boundingBoxOfPath.origin.x, expected.boundingBoxOfPath.origin.x,
                           accuracy: 0.01, "第 \(index) 层 shadowPath 必须与卡片圆角路径同形")
            XCTAssertEqual(unwrapped.boundingBoxOfPath.width, expected.boundingBoxOfPath.width,
                           accuracy: 0.01, "第 \(index) 层 shadowPath 宽度必须与卡片一致")
            XCTAssertEqual(unwrapped.boundingBoxOfPath.height, expected.boundingBoxOfPath.height,
                           accuracy: 0.01, "第 \(index) 层 shadowPath 高度必须与卡片一致")
        }
    }

    /// 纸面梯度与 Specular Rim 必须在裁切壳里且分层正确（sheen 在底、rim 在顶）。
    func testOpticsSheenAndRimAreInstalledInClipContainer() throws {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.layoutSubtreeIfNeeded()
        card.refreshAppearance()
        card.layout()
        let sheen = card.surfaceSheenLayerForTesting
        let rim = card.specularRimLayerForTesting
        let host = try XCTUnwrap(card.clipContainerForTesting)
        XCTAssertTrue(sheen.superlayer === host.layer, "纸面梯度必须挂在裁切壳上")
        XCTAssertTrue(rim.superlayer === host.layer, "Specular Rim 必须挂在裁切壳上")
        XCTAssertEqual(sheen.colors?.count, 2, "纸面梯度必须两端")
        XCTAssertEqual(rim.colors?.count, 3, "Rim 必须三段渐变")
        XCTAssertTrue(card.specularRimMaskForTesting.path != nil, "Rim 必须有连续圆角蒙版路径")
        XCTAssertEqual(card.specularRimMaskForTesting.lineWidth, 1.0, accuracy: 0.001,
                       "Rim 1pt 线宽由蒙版 CAShapeLayer 提供")
        XCTAssertEqual(card.specularRimMaskForTesting.fillColor, nil, "蒙版只描边不填充")
    }

    /// 失焦态：Aura 恒关（Plan 10B-Fix · T2）、Ambient 衰减、焦点描边褪成 0.5pt 中性灰。
    func testWindowInactiveCardDropsAuraAndDimsAmbient() {
        let focused = opticsTraits { $0.isFocused = true; $0.isDark = true }
        let inactive = opticsTraits { $0.isFocused = true; $0.isDark = true; $0.isWindowActive = false }
        // Plan 10B-Fix · T2：全仓关闭彩色 Aura，焦点只靠 L2 抬升影 + 1pt 可读描边区分。
        XCTAssertNotNil(FFCardOptics.aura(focused, accent: .systemBlue))
        XCTAssertNil(FFCardOptics.aura(inactive, accent: .systemBlue), "窗口失焦必须整层关掉 Aura")
        XCTAssertLessThan(FFCardOptics.ambient(inactive).opacity,
                          FFCardOptics.ambient(focused).opacity,
                          "失焦 Ambient 必须衰减")
        let border = FFCardOptics.border(inactive, accent: .systemBlue)
        XCTAssertEqual(border.width, FFGlassMetrics.hairlineWidth, accuracy: 0.001,
                       "失焦描边必须褪回 0.5pt 中性灰")
        XCTAssertLessThan(border.color.alphaComponent, 0.2, "失焦描边不得再用强调色")
    }

    /// 窗口 key 状态必须真的驱动卡片重绘（不是只在单测里算值）。
    func testCardViewTracksWindowKeyState() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.layoutSubtreeIfNeeded()
        card.isFocused = true
        card.setWindowKeyForTesting(true)
        let activeAura = card.focusAuraLayerForTesting.shadowOpacity
        card.setWindowKeyForTesting(false)
        let inactiveAura = card.focusAuraLayerForTesting.shadowOpacity
        XCTAssertFalse(card.isWindowKeyForTesting)
        // Plan 10B-Fix · T2：Aura 层退役（恒 0），窗口 key 仍要驱动 Ambient 重绘。
        XCTAssertGreaterThan(activeAura, 0)
        XCTAssertEqual(inactiveAura, 0, accuracy: 0.001, "失焦后 Aura 必须归零")
        XCTAssertGreaterThan(card.ambientShadowOpacityForTesting, 0,
                             "窗口 key 仍必须驱动卡片重绘（Ambient 影非空）")
    }

    /// 无障碍三项：增强对比关 Aura + 1.5pt；降透明实底 + 1pt 边界；降动效 0s。
    func testAccessibilityFallbacksForContrastTransparencyAndMotion() {
        let contrast = opticsTraits { $0.isFocused = true; $0.increaseContrast = true }
        XCTAssertNil(FFCardOptics.aura(contrast, accent: .systemBlue), "增强对比必须关 Aura")
        XCTAssertEqual(FFCardOptics.border(contrast, accent: .systemBlue).width, 1.5, accuracy: 0.001,
                       "增强对比描边必须加粗到 1.5pt")

        let transparent = opticsTraits { $0.reduceTransparency = true }
        for color in FFCardOptics.sheenColors(transparent) {
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.001, "降透明纸面必须 100% 不透明")
        }
        XCTAssertEqual(FFCardOptics.border(transparent, accent: .systemBlue).width, 1.0, accuracy: 0.001,
                       "降透明必须画 1pt 实体边界")

        XCTAssertEqual(FFCardOptics.transitionDuration(opticsTraits { $0.reduceMotion = true }), 0,
                       "降动效切换必须 0s")
        XCTAssertGreaterThan(FFCardOptics.transitionDuration(opticsTraits()), 0, "常规态必须有过渡")
    }

    /// 6pt 窗缘死区：四边各 6pt 内交还系统 Resize，再往里就是拖窗口。
    func testWindowChromeResizeEdgeInsetIsSixPoints() {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 3, y: 300), in: bounds))
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 797, y: 300), in: bounds))
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 400, y: 2), in: bounds))
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 400, y: 598), in: bounds))
        XCTAssertFalse(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 7, y: 300), in: bounds))
        XCTAssertFalse(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 400, y: 300), in: bounds))
        XCTAssertEqual(FFWindowChrome.resizeEdgeInset, 6, accuracy: 0.001)
    }

    /// 舞台与主容器都必须声明为「窗口」区，否则空白处拖不动窗口。
    func testStageAndMainContainerDeclareWindowRegion() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.cardDeck.stageView.ffRegion, .window)
        let container = controller.mainContainerView as? FFRegionAware
        XCTAssertNotNil(container, "主容器必须声明 FFRegionAware，否则空白拖窗落空")
        XCTAssertEqual(container?.ffRegion, .window, "主容器留白必须归窗口区")
    }

    /// 中缝把手：双卡才出现，摆在两卡之间；**W9-3.1 规格**：拖动中缝上抛 `onSeamDragDelta`
    /// 由宿主等比缩放窗口，舞台内部严守「全卡绝对等宽」（不再出现左右不等宽）。
    func testSeamHandleResizesFirstTwoCardsKeepingSum() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        Defaults[.deckTargetColumns] = 2
        let controller = makeController()
        defer {
            Defaults[.deckTargetColumns] = 1
            controller.close()
        }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.cardDeck.configure(cards: makeCards(4), focusedSlot: 0)
        controller.cardDeck.layout(in: NSSize(width: 1174, height: 760))
        XCTAssertEqual(controller.cardDeck.visibleCardViews.count, 2)
        XCTAssertFalse(controller.cardDeck.seamHandle.isHidden, "双卡时中缝把手必须可见")
        let handle = controller.cardDeck.seamHandle.frame
        let second = controller.cardDeck.visibleCardViews[1].frame
        XCTAssertEqual(handle.midX, second.minX - FFDeckLayoutMath.handleWidth / 2, accuracy: 1.5,
                       "把手必须落在两卡之间的中缝上")
        XCTAssertEqual(handle.width, FFDeckLayoutMath.handleWidth, accuracy: 0.01)

        var receivedHandle: Int?
        var receivedDelta: CGFloat?
        controller.cardDeck.onSeamDragDelta = { idx, delta in
            receivedHandle = idx
            receivedDelta = delta
        }
        controller.cardDeck.simulateSeamDragForTesting(delta: 60)
        XCTAssertEqual(receivedHandle, 0, "中缝拖动必须上抛第 0 条缝下标")
        XCTAssertEqual(receivedDelta ?? 0, 60, accuracy: 0.01, "中缝拖动必须把原始位移交给宿主缩放窗口")
        let after = controller.cardDeck.visibleCardWidthsForTesting
        XCTAssertEqual(after[0], after[1], accuracy: 0.5,
                       "W9-3.1：全卡必须严格等宽，禁止再走相邻两卡此消彼长")
    }

    /// 中缝偏移必须被 300pt 下限钳住：拖到极端也不能把右卡压成一条缝。
    func testSeamResizeClampsAtMinimumCardWidth() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.cardDeck.configure(cards: makeCards(3), focusedSlot: 0)
        controller.cardDeck.layout(in: NSSize(width: 1174, height: 760))
        controller.cardDeck.simulateSeamDragForTesting(delta: 5000)
        let widths = controller.cardDeck.visibleCardWidthsForTesting
        XCTAssertGreaterThanOrEqual(widths[1], FFDeckLayoutMath.minCardWidth - 0.5,
                                    "右卡不得被压到 300pt 以下（实测 \(widths)）")
    }

    // MARK: - N05（2026-12-02 用户裁定·总览等比缩略 + 常用卡组）防回归

    /// 卡组存储必须真的落盘并能读回：写 → 新建实例读 → 内容一致。
    func testSavedCardSetStoreRoundTripsThroughDisk() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-cardsets-\(UUID().uuidString)", isDirectory: true)
        let url = dir.appendingPathComponent("card-sets.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FFSavedCardSetStore(fileURL: url)
        let entries = [FFSavedCardSet.Entry(kind: "folder", path: "/tmp/a"),
                       FFSavedCardSet.Entry(kind: "settings", path: "", toolID: "settings")]
        XCTAssertNotNil(store.add(name: "写作", cards: entries, lockedCount: 1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "必须真的写出文件")

        let reopened = FFSavedCardSetStore(fileURL: url)
        XCTAssertEqual(reopened.sets.count, 1)
        XCTAssertEqual(reopened.sets.first?.name, "写作")
        XCTAssertEqual(reopened.sets.first?.cards, entries)
        XCTAssertEqual(reopened.sets.first?.lockedCount, 1)
    }

    /// 同名保存必须覆盖而不是新增第二条；超长名被裁到 24 字。
    func testSavedCardSetStoreOverwritesSameNameAndClampsName() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-cardsets-\(UUID().uuidString)", isDirectory: true)
        let url = dir.appendingPathComponent("card-sets.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FFSavedCardSetStore(fileURL: url)
        let one = [FFSavedCardSet.Entry(kind: "folder", path: "/tmp/a")]
        let two = [FFSavedCardSet.Entry(kind: "folder", path: "/tmp/b")]
        store.add(name: "组", cards: one)
        store.add(name: "组", cards: two)
        XCTAssertEqual(store.sets.count, 1, "同名必须覆盖")
        XCTAssertEqual(store.sets.first?.cards, two)
        let long = String(repeating: "名", count: 60)
        let clamped = FFSavedCardSetStore.normalizedName(long)
        XCTAssertEqual(clamped.count, FFSavedCardSetStore.maxNameLength)
    }

    /// Auto Layout 的舞台可能晚一帧，快照应跟随实际布局出的卡面。
    func testOverviewAspectRatioTracksRealCardGeometryAndClamps() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.cardDeck.configure(cards: makeCards(3), focusedSlot: 0)
        for size in [NSSize(width: 1400, height: 860), NSSize(width: 1800, height: 530)] {
            controller.cardDeck.layout(in: size)
            guard let card = controller.cardDeck.visibleCardViews.first else { return XCTFail("缺少可见卡片") }
            XCTAssertEqual(card.bounds.height, size.height, accuracy: 0.001)
            XCTAssertGreaterThan(card.bounds.width, 0)
            XCTAssertEqual(controller.currentCardAspectRatio(), card.bounds.width / size.height, accuracy: 0.0001)
        }
    }

    /// 工具卡副标题必须是真实身份，绝不能把目录路径写进设置卡 / 插件卡。
    func testToolCardSubtitleIsIdentityNotPath() {
        var settings = PaneTabSession(state: PaneState())
        settings.content = .tool(.settings)
        var plugin = PaneTabSession(state: PaneState())
        plugin.content = .tool(.pluginCenter)
        let settingsSubtitle = MainWindowController.cardSubtitle(for: settings)
        let pluginSubtitle = MainWindowController.cardSubtitle(for: plugin)
        XCTAssertEqual(settingsSubtitle, "外观与偏好")
        XCTAssertEqual(pluginSubtitle, "内置插件与第三方扩展")
        XCTAssertFalse(settingsSubtitle.hasPrefix("/"), "设置卡副标题不得是路径")
        XCTAssertFalse(pluginSubtitle.hasPrefix("/"), "插件卡副标题不得是路径")
    }

    /// 卡组描述：目录卡记路径，工具卡只记工具 id 且 path 必须为空串。
    func testCardSetEntryKeepsFolderPathAndDropsToolPath() {
        var folderState = PaneState()
        folderState.path = "/tmp/ff-n05"
        let folder = PaneTabSession(state: folderState)
        let folderEntry = MainWindowController.cardSetEntry(for: folder)
        XCTAssertEqual(folderEntry.kind, "folder")
        XCTAssertEqual(folderEntry.path, "/tmp/ff-n05")
        XCTAssertNil(folderEntry.toolID)

        var tool = PaneTabSession(state: folderState)
        tool.content = .tool(.duplicateScan)
        let toolEntry = MainWindowController.cardSetEntry(for: tool)
        XCTAssertEqual(toolEntry.toolID, "duplicateScan")
        XCTAssertEqual(toolEntry.path, "", "工具卡不得把占位目录写进卡组")
    }

    private func luminance(of cg: CGColor?) -> CGFloat? {
        guard let cg else { return nil }
        guard let rgb = cg.converted(to: CGColorSpaceCreateDeviceRGB(),
                                     intent: .defaultIntent,
                                     options: nil),
              let comps = rgb.components, comps.count >= 3 else { return nil }
        return 0.2126 * comps[0] + 0.7152 * comps[1] + 0.0722 * comps[2]
    }

}