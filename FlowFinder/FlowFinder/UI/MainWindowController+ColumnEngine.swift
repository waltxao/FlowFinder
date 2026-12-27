import AppKit
import Defaults

// MARK: - W8-2 / W8-3：1/2/3/4 栏引擎 + 中缝同步缩窗 + 60 秒降栏恢复

extension MainWindowController {

    /// 侧栏是否可见（用于从窗宽里扣掉侧栏再算可用宽度）。
    ///
    /// 直接读 `splitView` 的真实折叠态，不再维护第二份布尔 —— 双真源必然失同步。
    var isSidebarVisibleForLayout: Bool {
        if let sidebarItem = sidebarSplitViewItem {
            return !sidebarItem.isCollapsed
        }
        guard let split = mainSplitView else { return true }
        return !split.isSubviewCollapsed(split.arrangedSubviews.first ?? NSView())
    }

    /// 与卡片舞台同源的可用宽度：优先取真实舞台宽，无窗/未布局时回退窗宽估算。
    private var availableStageWidthForColumns: CGFloat {
        let stageW = expectedStageSize().width
        if stageW > 1 { return stageW }
        return FFDeckLayoutMath.availableWidth(
            windowWidth: window?.frame.width ?? 0,
            sidebarVisible: isSidebarVisibleForLayout)
    }

    /// 当前窗宽允许的最大栏数（纯几何容量，与舞台 fittedCapacity 同源）。
    var maxAllowedColumnsNow: Int {
        Self.columnCapacity(stageWidth: availableStageWidthForColumns, cards: cardDeck.cards.count)
    }

    static func columnCapacity(stageWidth: CGFloat, cards: Int) -> Int {
        // 手动升栏会补卡。已存在更多卡时，按舞台相同规则预留两侧叠边。
        // 只为真实的后台卡预留叠边。试算四栏失败后，双栏候选不应继续扣掉两张虚拟卡。
        for count in (2...4).reversed() {
            let fit = FFDeckLayoutMath.foregroundCapacity(stageWidth: stageWidth, totalCards: max(count, cards))
            if FFDeckLayoutMath.clampedForegroundCapacity(fit, stageWidth: stageWidth) >= count { return count }
        }
        return 1
    }

    /// 实际生效的栏数（意图 ∩ 容量 ∩ 卡数）。
    var effectiveColumnsNow: Int {
        min(maxAllowedColumnsNow, max(1, targetColumns), max(1, trackStore.cards.count))
    }

    /// 02 专项：顶部栏 1/2/3/4 栏手动切换入口（与窗口宽度容量钳制双向联动）。
    func selectManualColumnCount(_ count: Int) {
        let clamped = min(4, max(1, count))
        guard clamped <= maxAllowedColumnsNow else { return }
        cancelDemotionRecovery()
        if clamped == 4 { ensureFourthPaneContainer() }
        cardDeck.setPinnedCount(FFCardLockPolicy.clampLockedCount(cardDeck.userPinnedCount, visibleCount: clamped))
        targetColumns = clamped
        if clamped == 1 {
            isSinglePaneMode = true
            Defaults[.singlePaneMode] = true
        } else {
            if isSinglePaneMode {
                let visibleIDs = Set(trackStore.cards.map(\.id))
                for slot in 0...1 where slot != activePaneSlot {
                    guard let store = tabsStore(slot: slot), store.tabs.count == 1,
                          store.active.isAutoCreatedDefault, store.active.isFileTab,
                          !visibleIDs.contains(store.active.id) else { continue }
                    store.resetToPlaceholder(placeholderSession())
                }
            }
            isSinglePaneMode = false
            Defaults[.singlePaneMode] = false
            ensureCardCount(atLeast: clamped)
        }
        applyPaneMode()
        relayoutCardDeck()
        globalTopBar?.refreshColumnSwitcherState()
    }

    /// **W9-3.3**：立即取消降栏恢复记忆（手动切栏 / 拖中缝 / 关卡使卡数不足时调用）。
    ///
    /// 三个触发点都必须调用它 —— 只要用户**主动**改变了空间意图，之前那次「被窗宽逼着降栏」
    /// 的记忆就不再成立，绝不能在 9 秒后突然回弹打脸。
    func cancelDemotionRecovery() {
        demotionFinalizeWork?.cancel()
        demotionFinalizeWork = nil
        demotionMemory.clear()
        trackStore.dropSuspendedPinnedRegion()
    }

    /// Count participating sessions, not spare pane stores or a deferred rail snapshot.
    func ensureCardCount(atLeast count: Int) {
        let live = activeSlots.reduce(0) { n, slot in
            n + (tabsStore(slot: slot)?.tabs.filter { !$0.isPlaceholder }.count ?? 0)
        }
        let missing = min(4, count) - live
        guard missing > 0, let store = tabsStore(slot: activePaneSlot) else { return }
        for _ in 0..<missing {
            store.insert(.startCard(), at: store.tabs.count, activate: store.active.isPlaceholder)
        }
        refreshTabStrip(slot: activePaneSlot)
        syncDeckCards()
    }

    // MARK: - W8-3.1 中缝拖动同步缩放整个窗口

    /// 拖动第 `k` 条中缝（1-indexed = `handleIndex + 1`）时同步缩放窗口宽度。
    ///
    /// **为什么是缩窗口而不是改单卡宽**：W8-2 定死「全卡绝对等宽」，
    /// 若只改相邻两卡的宽度，就又回到旧的「此消彼长」——同一时空出现两种卡宽。
    /// 唯一自洽的做法：拖缝 = 改窗口宽度，卡宽由等宽公式重新解出。
    ///
    /// - Parameters:
    ///   - handleIndex: 中缝下标（0 起）。
    ///   - deltaX: 累积横向位移（正 = 向右拖）。
    /// - Returns: 实际应用的窗口宽度增量（`0` 表示被钳制住）。
    @discardableResult
    func applySeamDrivenWindowResize(handleIndex: Int, deltaX: CGFloat) -> CGFloat {
        guard let window else { return 0 }
        let visible = max(1, effectiveColumnsNow)
        // 单卡增量 Δw = Δx / k（k = handleIndex + 1），保证指针咬住那条缝不漂。
        let perCard = deltaX / CGFloat(handleIndex + 1)
        // 窗口总增量 ΔW = Δw × 可见卡数。
        var newWidth = window.frame.width + perCard * CGFloat(visible)
        // 最小钳制：单卡不得低于 380。
        newWidth = max(minimumWindowWidthForColumns(visible), newWidth)
        // 最大钳制：窗口右缘不得越过屏幕可见区右沿。
        if let screen = window.screen ?? NSScreen.main {
            newWidth = min(newWidth, screen.visibleFrame.maxX - window.frame.minX)
        }
        let applied = newWidth - window.frame.width
        guard abs(applied) > 0.01 else { return 0 }
        var frame = window.frame
        frame.size.width = newWidth
        // **W9B-1.3**：拖中缝 = 主动操作 → 取消恢复记忆（含定时器），并立刻重排舞台。
        // 不调 `relayoutCardDeck()` 的话卡片仍按旧窗宽布局，要等下一帧布局事件才跟上 ——
        // 拖动过程中每帧都会慢一拍，手感像「卡片拖着一条橡皮筋」。
        cancelDemotionRecovery()
        window.setFrame(frame, display: true)
        relayoutCardDeck()
        return applied
    }

    /// 指定栏数下窗口的最小宽度（每卡 380 + 中缝 + 侧栏 + 外边距）。
    func minimumWindowWidthForColumns(_ columns: Int) -> CGFloat {
        let n = max(1, min(4, columns))
        let cards = CGFloat(n) * FFDeckLayoutMath.minCardWidth
            + CGFloat(n - 1) * FFDeckLayoutMath.handleWidth
        let sidebar = isSidebarVisibleForLayout ? FFMainWindowMetrics.sidebarWidth : 0
        return cards + sidebar + FFDockLayoutContract.outerInset * 2
    }
}