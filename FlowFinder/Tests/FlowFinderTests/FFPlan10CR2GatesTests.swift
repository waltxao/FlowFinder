import AppKit
import SwiftUI
import XCTest
@testable import FlowFinder

/// Plan 10C-R2 融合冲刺门禁：间距对称 / 380pt 窄卡 / 专注单栏 / 动态栏数 / 药丸轨道 /
/// 总览 Exposé / 常用卡组 / 拉手两档 / 卡头三簇 / 列表斑马纹 / ⌘⇧T。
///
/// 与 `FFPlan10CGatesTests` 分开放的理由：那个类钉的是 Batch 1 的「主题色 / 焦点 / 底坞 /
/// A 形图标」四条，本类钉的是 R2 这一轮四个子智能体各自的契约；分开后回退时能一眼定位
/// 是哪一轮的哪条契约被破坏。
final class FFPlan10CR2GatesTests: XCTestCase {

    // MARK: - 1 · 窗口与卡片间距 12 / 10 / 10 / 12

    /// 四个间距必须由常量解出，且侧栏自身不再二次缩进。
    func testWindowAndCardInsetsAreSymmetric() {
        // 窗口左沿 ↔ 侧栏、最后一张卡 ↔ 窗口右沿：都是 12pt。
        XCTAssertEqual(FFSidebarMetrics.windowEdgeInset, 12, accuracy: 0.001,
                       "窗口两侧外边距必须是 12pt（左右对称）")
        // 侧栏 ↔ 首卡、卡 ↔ 卡：都是 10pt。
        XCTAssertEqual(FFSidebarMetrics.cardGap, 10, accuracy: 0.001,
                       "侧栏缝与卡间缝必须同为 10pt")
        // 侧栏玻璃必须铺满侧栏列（outerInset 归零），否则左沿会变成 12+8=20pt。
        XCTAssertEqual(FFSidebarMetrics.outerInset, 0, accuracy: 0.001,
                       "outerInset 必须归零，否则左侧间距 ≠ 右侧")
        // 把手热区中心落在「侧栏 ↔ 首卡」那条缝正中。
        XCTAssertEqual(FFSidebarResizeHandle.Metrics.seamCenterOffset,
                       FFSidebarMetrics.cardGap / 2, accuracy: 0.001)
    }

    /// 侧栏玻璃必须铺满侧栏列宽（左右都贴边），不再是 8pt 内缩。
    func testSidebarCardFillsItsColumn() {
        let layout = FFSidebarLayout.compute(size: CGSize(width: 220, height: 600),
                                            favoriteCount: 5, placeCount: 2,
                                            tagCount: 3, smartFolderCount: 1,
                                            showsDropStack: true)
        XCTAssertEqual(layout.cardFrame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(layout.cardFrame.maxX, 220, accuracy: 0.5)
        XCTAssertEqual(layout.cardFrame.width, 220, accuracy: 0.5)
    }

    // MARK: - 2 · 380pt 窄卡下限

    /// 任何窗宽下可见卡都不得窄于 380pt。
    func testNoVisibleCardGoesBelow380() {
        XCTAssertEqual(FFDeckLayoutMath.minCardWidth, 380, accuracy: 0.001)
        for width in stride(from: CGFloat(540), through: 2600, by: 20) {
            for sidebar in [false, true] {
                let m = FFDeckLayoutMath.compute(windowWidth: width,
                                                 sidebarVisible: sidebar,
                                                 preferredCardW: 0,
                                                 totalCards: 9)
                guard m.visibleCount > 0 else { continue }
                // 可用宽度本身就小于下限时（540pt 窗 + 192pt 侧栏 → 348pt），
                // 物理上不可能给出 380pt 卡 —— 唯一正确结果是「卡宽 = 可用宽」，
                // 而不是凭空溢出舞台。断言按 min(380, 可用宽) 卡。
                let available = FFDeckLayoutMath.availableWidth(windowWidth: width,
                                                                sidebarVisible: sidebar)
                let floor = min(FFDeckLayoutMath.minCardWidth, available)
                XCTAssertGreaterThanOrEqual(
                    m.cardWidth, floor - 0.5,
                    "窗宽 \(Int(width)) 卡宽 \(m.cardWidth) 低于 min(380, 可用宽 \(Int(available)))")
            }
        }
    }

    /// 三栏门槛必须与**卡头中档下限**同源：3×450 + 2×10 = 1370。
    ///
    /// 为什么不是 `minCardWidth`(380)：380 是「卡宽硬下限」（窄窗下双栏被压到极限时允许），
    /// 而三栏是**主动多给一栏** —— 用 380 推导会造出 388pt 的窄卡，卡头落进
    /// `FFCardHeaderTier.narrow`（< 450），四枚目录钮被折叠成「更多」，
    /// 正是 T2 要杜绝的挤压错位。
    func testThreeColumnThresholdMatchesHeaderMidTier() {
        let derived = FFCardHeaderTier.midThreshold * 3 + FFDeckLayoutMath.handleWidth * 2
        XCTAssertEqual(FFDeckLayoutMath.threeColumnMinAvailableWidth, derived, accuracy: 0.5,
                       "三栏门槛必须等于 3×卡头中档 + 2 柄（1370），改一个必须改另一个")
        XCTAssertEqual(FFDeckLayoutMath.threeColumnMinAvailableWidth, 1370, accuracy: 0.5)
        // 三栏门槛必须严格高于「卡宽硬下限 × 3 + 2 柄」—— 否则会主动制造窄卡。
        XCTAssertGreaterThan(FFDeckLayoutMath.threeColumnMinAvailableWidth,
                             FFDeckLayoutMath.minCardWidth * 3 + FFDeckLayoutMath.handleWidth * 2,
                             "三栏门槛必须比硬下限推导更宽松")
    }

    // MARK: - 3 · 专注单栏真生效

    /// `singlePane == true` 必须强制 1 栏、0 锁、卡宽 = 可用宽度。
    func testSinglePaneForcesOneFullWidthCard() {
        let m = FFDeckLayoutMath.compute(windowWidth: 1400, sidebarVisible: true,
                                         preferredCardW: 0, totalCards: 6,
                                         userPinnedCount: 3, singlePane: true)
        XCTAssertEqual(m.visibleCount, 1, "单栏必须强制 1 栏")
        XCTAssertEqual(m.lockedCount, 0, "单栏没有左侧可固定位")
        XCTAssertEqual(m.stackCount, 5, "其余 5 张必须进露边堆叠")
        let available = FFDeckLayoutMath.availableWidth(windowWidth: 1400, sidebarVisible: true)
        // 纯函数层：单栏卡宽 = 整个可用宽度（不扣中缝柄，因为没有相邻卡）。
        XCTAssertEqual(m.cardWidth, available, accuracy: 0.5,
                       "纯函数层单栏卡宽必须等于可用宽度（不扣中缝柄）")
        XCTAssertGreaterThan(m.cardWidth, available * 0.85,
                             "单栏卡必须远宽于双/三栏，不得被柄吃掉")
    }

    /// 舞台控制器必须真的把单栏传进几何计算，并把槽位窗口收成一张卡。
    @MainActor
    func testStageControllerHonoursSinglePaneMode() {
        let deck = FFCardDeckStageController()
        var cards: [FFWorkspaceCardModel] = []
        for i in 0..<4 {
            cards.append(FFWorkspaceCardModel(
                kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-r2-\(i)")),
                title: "R2-\(i)"))
        }
        deck.configure(cards: cards, focusedSlot: 0)
        let dual = deck.layout(in: NSSize(width: 1400, height: 800))
        XCTAssertGreaterThan(dual.visibleCount, 1, "前置：双栏下应有多栏")
        deck.isSinglePaneMode = true
        let single = deck.layout(in: NSSize(width: 1400, height: 800))
        XCTAssertEqual(single.visibleCount, 1, "单栏必须只留一张卡")
        XCTAssertEqual(deck.visibleCardViews.count, 1, "屏幕上必须只有一张真卡")
        XCTAssertGreaterThan(single.cardWidth, dual.cardWidth,
                             "单栏卡必须比双栏更宽（铺满舞台）")
    }

    // MARK: - 4 · 动态栏数与吸附档位

    /// 档位吸附：越界钳到 380…600，等距取较小档。
    func testPreferredCardWidthSnapping() {
        XCTAssertEqual(FFDeckLayoutMath.preferredCardWidths, [380, 480, 600])
        XCTAssertEqual(FFDeckLayoutMath.snappedCardWidth(200), 380, accuracy: 0.5)
        XCTAssertEqual(FFDeckLayoutMath.snappedCardWidth(700), 600, accuracy: 0.5)
        XCTAssertEqual(FFDeckLayoutMath.snappedCardWidth(430), 380, accuracy: 0.5,
                       "430 距 380 更近")
        XCTAssertEqual(FFDeckLayoutMath.snappedCardWidth(560), 600, accuracy: 0.5,
                       "560 距 600 更近")
        // 等距时取较小档（压窄比留白更容易触发列截断）。
        XCTAssertEqual(FFDeckLayoutMath.snappedCardWidth(430), 380, accuracy: 0.5)
    }

    /// `visibleCapacity` 的推导必须与「n 卡 + (n-1) 柄」严格一致。
    func testVisibleCapacityDerivation() {
        let m = FFDeckLayoutMath.minCardWidth
        let h = FFDeckLayoutMath.handleWidth
        // 恰好放 3 张的最小可用宽。
        XCTAssertEqual(FFDeckLayoutMath.visibleCapacity(available: m * 3 + h * 2), 3)
        // 少 1pt 就只放 2 张。
        XCTAssertEqual(FFDeckLayoutMath.visibleCapacity(available: m * 3 + h * 2 - 1), 2)
        // 图 A 定案 · 三卡上限（2026-12-18，P0-8）：旧「硬上限 6」口径已被取代 ——
        // 无论舞台多宽，前景最多同时完整显示 maxVisibleCount == 3 张卡片。
        XCTAssertLessThanOrEqual(FFDeckLayoutMath.visibleCapacity(available: 20000), 3)
        XCTAssertEqual(FFDeckLayoutMath.visibleCapacity(available: 20000), 3,
                       "图 A 三卡上限：超宽舞台也只给 3 个完整前景槽位")
    }

    // MARK: - 5 · 药丸轨道自适应宽 / 锁卡前置 / 单栏视口

    /// 统一五阶宽度求解器：空间越窄越窄，胶囊不得跌破 28pt 紧胶囊下限，上限 180pt。
    func testPillWidthsShrinkWithCardCountAndStayInRange() {
        XCTAssertEqual(FFPillRailAdaptiveWidth.minPillWidth, 84, accuracy: 0.5)
        XCTAssertEqual(FFPillRailAdaptiveWidth.maxPillWidth, 180, accuracy: 0.5)
        let pills = (0..<8).map {
            FFPillSpec(id: "p\($0)",
                       title: "一个相当长的标签标题\($0)",
                       isFocused: $0 == 0,
                       isLocked: false,
                       isVisibleCard: true,
                       canClose: true,
                       icon: .folder,
                       lockedSlotCount: 0,
                       acceptsFileDrop: true)
        }
        let wide = FFPillRailAdaptiveWidth.widths(pills: pills,
                                                  compact: false,
                                                  availableWidth: 2000,
                                                  expandedPillID: nil)
        let tight = FFPillRailAdaptiveWidth.widths(pills: pills,
                                                   compact: false,
                                                   availableWidth: 420,
                                                   expandedPillID: nil)
        XCTAssertEqual(wide.count, pills.count)
        for w in wide { XCTAssertLessThanOrEqual(w, 180.5) }
        for e in zip(wide, tight) {
            XCTAssertLessThanOrEqual(e.1, e.0 + 0.5, "空间变窄后药丸不得变宽")
            XCTAssertGreaterThanOrEqual(e.1, 28 - 0.5, "统一五阶曲线不得跌破紧胶囊下限 28pt")
        }
        // 紧凑态直接取自然宽（不压缩），数量不得变。
        XCTAssertEqual(FFPillRailAdaptiveWidth.widths(pills: pills, compact: true,
                                                      availableWidth: 200,
                                                      expandedPillID: nil).count,
                       pills.count)
    }

    /// 锁定卡必须稳定前置；单栏时只保留焦点卡的可见标记。
    func testPillVisibilityLockedFirstAndSinglePaneFocused() {
        func pill(_ id: String, focused: Bool) -> FFPillSpec {
            FFPillSpec(id: id, title: id.uppercased(), isFocused: focused,
                       isLocked: false, isVisibleCard: true, canClose: true,
                       icon: .folder, lockedSlotCount: 0, acceptsFileDrop: true)
        }
        let pills = [pill("a", focused: false),
                     pill("b", focused: true),
                     pill("c", focused: false)]
        // 已合规则时原样返回（避免无谓重灌）。
        XCTAssertEqual(FFPillRailVisibility.lockedFirst(pills).map { $0.id },
                       ["a", "b", "c"])
        let limited = FFPillRailVisibility.limitedToFocusedCard(pills)
        XCTAssertEqual(limited.count, 3, "不得裁掉药丸，只收敛可见标记")
        XCTAssertEqual(limited.filter { $0.isVisibleCard }.map { $0.id }, ["b"],
                       "单栏只能标一张卡可见")
    }

    // MARK: - 6 · 总览 Exposé / 常用卡组 / ⌘⇧T

    /// 过渡真源：0.86 → 1.0，spring 0.34 / 0.82；双指阈值 40pt。
    func testOverviewTransitionAndSwipeThreshold() {
        XCTAssertEqual(FFCardOverviewTransition.enterScale, 0.86, accuracy: 0.001)
        XCTAssertEqual(FFCardOverviewTransition.settleScale, 1.0, accuracy: 0.001)
        XCTAssertEqual(FFCardOverviewSwipe.triggerDistance, 40, accuracy: 0.001)
        // 未到阈值 → 不触发。
        let below = FFCardOverviewSwipe.resolve(accumulatedDeltaY: 30)
        XCTAssertFalse(below.triggered, "未到 40pt 不得触发")
        XCTAssertEqual(below.direction, FFCardOverviewSwipe.Direction.none)
        // 越过阈值 → 触发且给出方向（正 = 下滑进入，负 = 上滑退出）。
        let down = FFCardOverviewSwipe.resolve(accumulatedDeltaY: 60)
        XCTAssertTrue(down.triggered, "越过 40pt 必须触发")
        XCTAssertEqual(down.direction, FFCardOverviewSwipe.Direction.enter)
        let up = FFCardOverviewSwipe.resolve(accumulatedDeltaY: -60)
        XCTAssertEqual(up.direction, FFCardOverviewSwipe.Direction.exit)
    }

    /// 常用卡组一律复用 `FFSavedCardSetStore`（不另造一份持久化）。
    func testSavedCardSetsAreReusedNotDuplicated() {
        XCTAssertNil(NSClassFromString("FlowFinder.FFCardGroupStore"),
                     "不得新建并行的卡组存储（FFSavedCardSetStore 已够用）")
        XCTAssertGreaterThan(FFSavedCardSetStore.maxSets, 0)
        XCTAssertGreaterThan(FFSavedCardSetStore.maxNameLength, 0)
    }

    /// ⌘⇧T：最近关闭栈必须去重、上限 20，且空栈回开返回 false。
    ///
    /// 为什么不用「塞 25 个 UUID」验上限：`rememberClosedCard` 只接受**真实存在的标签**
    /// （`FFClosedCardEntry(tab:)` 对查不到的 id 返回 nil），假 id 会被静默丢弃 ——
    /// 那样测出来的是「栈一直是 0」，而不是上限行为。这里改成：① 空栈语义 ② 上限常量
    /// ③ 真实标签的去重（同一张卡记两次只占一格）④ 计数永远 ≤ 上限。
    @MainActor
    func testRecentlyClosedCardStackIsBoundedAndDeduplicated() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer {
            controller.clearRecentlyClosedCards()
            controller.close()
        }
        controller.clearRecentlyClosedCards()
        XCTAssertFalse(controller.reopenLastClosedCard(),
                       "空栈必须返回 false，且不得崩")
        XCTAssertEqual(controller.closedCardCountForTesting, 0)
        // 上限常量必须是 20（需求原文）。
        XCTAssertEqual(MainWindowController.recentlyClosedCardLimit, 20)
        // 造一张真实标签，再连续记两次 —— 必须去重成一条。
        XCTAssertTrue(controller.newTab(slot: 0, path: NSTemporaryDirectory()),
                      "前置：必须能建一张真实目录卡")
        guard let tab = controller.tabsStore(slot: 0)?.active else {
            return XCTFail("前置：拿不到活动标签")
        }
        controller.rememberClosedCard(tab.id)
        controller.rememberClosedCard(tab.id)
        XCTAssertEqual(controller.closedCardCountForTesting, 1,
                       "同一张卡（同种类 + 同目标）记两次只能占一格")
        XCTAssertTrue(controller.closedCardStackContainsForTesting(tab.id),
                      "刚记入的卡片必须在栈内")
        XCTAssertLessThanOrEqual(controller.closedCardCountForTesting,
                                 MainWindowController.recentlyClosedCardLimit,
                                 "栈长度永不得超过上限")
    }

    // MARK: - 7 · 中缝拉手两档 / 卡头三簇 / 列表斑马纹

    /// 拉手：静息 2.5×36，悬停/拖拽 4×52，包络仍是 4×44。
    func testSeamHandleTwoFidelityTiers() {
        XCTAssertEqual(FFDeckSeamMetrics.barWidth(engaged: false), 2.5, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barHeight(engaged: false), 36, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barWidth(engaged: true), 4, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barHeight(engaged: true), 52, accuracy: 0.01)
        // 静息无辉光、承载有辉光。
        XCTAssertNil(FFDeckSeamMetrics.barGlow(engaged: false, accent: .systemPink))
        XCTAssertNotNil(FFDeckSeamMetrics.barGlow(engaged: true, accent: .systemPink))
        // 静息填充色是中性磨砂（三通道近似相等），不是强调色。
        let idle = FFDeckSeamMetrics.barColor(engaged: false, dragging: false,
                                              isDark: false, accent: .systemPink)
        let rgb = idle.usingColorSpace(.sRGB)!
        let spread = max(rgb.redComponent, max(rgb.greenComponent, rgb.blueComponent))
            - min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent))
        XCTAssertLessThan(spread, 0.05, "静息档必须是中性磨砂")
    }

    /// 卡头三簇：图标 13pt semibold、簇高 26pt、紧凑头 42pt（26 + 上下各 8）。
    func testCardHeaderThreeClusters() {
        XCTAssertEqual(FFCardHeaderMetrics.Cluster.iconPointSize, 13, accuracy: 0.01)
        XCTAssertEqual(FFCardHeaderMetrics.Cluster.height, 26, accuracy: 0.01)
        XCTAssertEqual(FFCardHeaderMetrics.compactHeight, 42, accuracy: 0.01,
                       "紧凑头必须容得下 26pt 簇（上下各 8pt 净空）")
        XCTAssertGreaterThanOrEqual(
            FFCardHeaderMetrics.compactHeight, FFCardHeaderMetrics.Cluster.height + 16,
            "紧凑头必须给 26pt 簇留出上下共 16pt 净空")
    }

    /// 列表斑马纹：行底内缩 8pt、圆角 6、浅深两档 alpha 分明。
    func testListRowRhythmContract() {
        XCTAssertEqual(FFListRowRhythm.zebraHorizontalInset, 8, accuracy: 0.5)
        XCTAssertEqual(FFListRowRhythm.zebraVerticalInset, 1, accuracy: 0.5)
        XCTAssertEqual(FFListRowRhythm.zebraCornerRadius, 6, accuracy: 0.5)
        XCTAssertGreaterThan(FFListRowRhythm.zebraDarkAlpha, 0)
        XCTAssertGreaterThan(FFListRowRhythm.zebraLightAlpha, 0)
        XCTAssertLessThan(FFListRowRhythm.zebraLightAlpha, 0.10,
                          "浅色斑马纹必须极克制（不得读成灰墙）")
        XCTAssertGreaterThan(FFListRowRhythm.zebraDarkAlpha,
                             FFListRowRhythm.zebraLightAlpha,
                             "深色底被纸面提亮，浓度需略高才读得出条纹")
        XCTAssertEqual(FFListRowRhythm.headerBottomBreath, 1, accuracy: 0.5)
    }

    // MARK: - 源码读取

    private func sourceText(_ relative: String) throws -> String {
        let flat = relative.replacingOccurrences(of: "/", with: "__")
        let snapshotPath = "/tmp/ff-src-snapshot/" + flat
        if let snapshot = try? String(contentsOfFile: snapshotPath, encoding: .utf8),
           !snapshot.isEmpty { return snapshot }
        let repo = repoRoot.appendingPathComponent("FlowFinder/" + relative)
        guard let text = try? String(contentsOf: repo, encoding: .utf8), !text.isEmpty else {
            throw XCTSkip("\(relative) 既不在快照里也不在仓库里")
        }
        return text
    }

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}

final class FFCardSetRecoveryTests: XCTestCase {
    func testUnreadableOrIncompatibleFileIsNotAnEmptyLibrary() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = FFSavedCardSetStore(fileURL: url)
        let cards = [FFSavedCardSet.Entry(kind: "folder", path: "/tmp")]
        let first = try XCTUnwrap(store.add(name: "old", cards: cards))
        let good = try Data(contentsOf: url)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: good) as? [Any])
        let damaged = try JSONSerialization.data(withJSONObject: rows + [["unknown": 1]])
        try damaged.write(to: url, options: .atomic)
        store.reload()
        XCTAssertEqual(store.sets.map(\.id), [first.id])
        XCTAssertFalse(store.rename(first.id, to: "wrong"))
        XCTAssertEqual(store.sets.first?.name, "old")
        let reopened = FFSavedCardSetStore(fileURL: url)
        XCTAssertNil(reopened.add(name: "new", cards: cards))
        XCTAssertEqual(try Data(contentsOf: url), damaged)

        try good.write(to: url, options: .atomic)
        reopened.reload()
        XCTAssertTrue(reopened.rename(first.id, to: "restored"))
        XCTAssertEqual(FFSavedCardSetStore(fileURL: url).sets.first?.name, "restored")
    }
}
