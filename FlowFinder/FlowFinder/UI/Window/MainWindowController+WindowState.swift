import AppKit

/// Wave 3 · W3-1.1：`FFWindowState` 在 `MainWindowController` 侧的全部写入点。
///
/// 集中成一个文件，是因为这五件事在语义上属于同一层「窗口此刻是什么样」，
/// 散进 5 个既有文件会让「谁还能改 windowState」再次变成谜（Wave 1 底坞就是这样烂掉的）。
///
/// 纪律：**只有这里可以写 `windowState`**。视图 / 卡片 / 协调器一律只读。
extension MainWindowController {

    /// 同步卡片集合与可见区间。
    ///
    /// 调用点：`syncDeckCards()` 末尾（卡片增删 / 排序 / 换栏都汇合到那里）。
    func syncWindowStateCards() {
        windowState.cards = cardDeck.cards
        // 轨道窗口按「可见槽位下标」给出；`trackEnd` 越界时夹回卡片数，
        // 避免出现 `4..<2` 这种非法区间（`Range` 会直接崩）。
        let lower = max(0, min(cardDeck.trackWindow.trackStart, cardDeck.cards.count))
        let upper = max(lower, min(cardDeck.trackWindow.trackEnd + 1, cardDeck.cards.count))
        windowState.visibleRange = lower..<upper
        windowState.visibleIndices = Array(0..<cardDeck.metrics.lockedCount) + cardDeck.visibleTrackIndices
        // 焦点卡以卡片流为权威；卡片流未接管时退回活动面板的活动标签。
        if let focused = cardDeck.focusedCardIDForQA {
            windowState.focusedCardID = focused
        } else if let tab = FFWindowDockCoordinator.classicFocusTab(controller: self) {
            windowState.focusedCardID = tab.id
        } else {
            windowState.focusedCardID = nil
        }
    }

    /// 同步焦点卡（`applyCardFocus` / 药丸点击 / 键盘切换都汇合到那里）。
    func syncWindowStateFocus(_ cardID: UUID?) {
        windowState.focusedCardID = cardID
    }

    /// 同步单双栏状态。
    ///
    /// 这两条路径都会改 `isSinglePaneMode`：`applyPaneMode()`（用户切栏）与
    /// `applyCardFocus()` 内部（单栏模式下点别的卡会自动退出单栏）。
    func syncWindowStatePaneMode() {
        windowState.isSinglePaneMode = isSinglePaneMode
    }

    /// 同步侧栏展开/收起。
    func syncWindowStateSidebar() {
        windowState.sidebarVisible = isSidebarVisible
    }

    /// 一次性全量同步（窗口初始化、外部批量改动后调用）。
    func syncWindowStateAll() {
        syncWindowStateCards()
        syncWindowStatePaneMode()
        syncWindowStateSidebar()
    }
}
