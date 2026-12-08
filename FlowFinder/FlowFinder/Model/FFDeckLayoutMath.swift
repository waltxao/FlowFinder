import Foundation
import CoreGraphics

/// v0.8.1 Task 0.2 · 无限卡片流视口锁定与拖回替换纯函数契约（架构文档 §7.2 :320-368）。
///
/// 本文件只做纯计算：不持有视图、不读全局状态。
/// 栏数、卡宽、堆叠露边全部由输入决定，便于单测逐档钉死。

/// 一次布局计算的结果（字段与架构 §7.2 一一对应）。
public struct FFDeckLayoutMetrics: Equatable {
    /// 1 = 单栏，2 = 双栏，3 = 三栏。
    public let visibleCount: Int
    /// 默认 0（用户手动加锁上限 visibleCount - 1）；单栏时强制 = 0。
    public let lockedCount: Int
    /// 全部可见卡片强制等宽，>= minCardWidth。
    public let cardWidth: CGFloat
    /// 左右溢出堆叠卡片总数 = leftCount + rightCount。
    public let stackCount: Int
    /// 左侧平面阴影分层露边宽：0 / 12 / 18 / 24pt。
    public let leftWingWidth: CGFloat
    /// 右侧平面阴影分层露边宽：0 / 12 / 18 / 24pt。
    public let rightWingWidth: CGFloat
}

public enum FFDeckLayoutMath {
    /// 主窗口最小宽度硬限（顶栏全图标可见）。
    public static let minWindowWidth: CGFloat = 540
    /// 主窗口 < 680pt 自动折叠侧边栏。
    public static let sidebarAutoCollapseWidth: CGFloat = 680
    /// 主窗口 <= 860pt 药丸缩回 24×24pt 圆形纯图标。
    public static let pillCompactWindowWidth: CGFloat = 860
    /// 单张卡片 < 520pt 时列表缩减为紧凑列（仅作用于单卡，与窗宽无关）。
    public static let narrowListCardWidth: CGFloat = 520
    /// 单卡宽度硬下限：任何情况下可见卡片都不得窄于此值。
    public static let minCardWidth: CGFloat = 300
    /// 相邻卡片之间的宽度拖拽柄。
    public static let handleWidth: CGFloat = 10
    /// 侧边栏宽度（v0.8.1 Task 3.1：220 → 192pt，min 180 / max 280）。
    public static let sidebarWidth: CGFloat = 192
    /// 栏数硬上限（两栏）。
    ///
    /// P2 定稿：主窗真实只有 `leftPaneContainer` + `rightPaneContainer` 两个内容容器，
    /// 3 栏时第 3 张卡没有任何真实内容可接管，只能挂「点按此卡切到该标签」的空壳，
    /// 且 3 卡时露边堆叠完全看不到。上限收到 2 之后：屏幕正中恒为 2 张真内容卡，
    /// 多余卡片自然进入左右 12/18/24pt 平面阴影堆叠露边。
    /// 栏数硬上限（三栏）。
    ///
    /// N03（2026-12-02）取消 P2 的「上限 2」定稿：P2 之所以只给 2 栏，是因为当时主窗
    /// 真实只有 leftPaneContainer + rightPaneContainer 两个内容容器，第 3 张卡只能挂
    /// 「点按此卡切到该标签」的空壳。N03 建了 3 槽动态容器池 panePool，每个槽位都有
    /// 独立的 PaneViewModel / FileListView / FileGridView / ExpandableDetailsBar 与终端
    /// 抽屉，第 3 栏因此能挂真内容会话，上限随之上调到 3。
    public static let maxVisibleCount: Int = 3

    /// 进入三栏所需的可用宽度下限（不含侧栏）。
    ///
    /// 三栏每卡至少 380pt（(1180 - 2×10) / 3 ≈ 386.7pt），比双栏的 300pt 下限更宽：
    /// 三栏若也压到 300pt，列表的「名称/大小/修改日期」三列会互相挤爆。
    /// 显示 192pt 侧栏时对应窗宽门槛 1372pt（≈1380）。
    public static let threeColumnMinAvailableWidth: CGFloat = 1180

    /// 0/1/2/3+ 张堆叠时的纤细露边宽。
    public static func stackPeekWidth(_ count: Int) -> CGFloat {
        switch count {
        case ...0: return 0
        case 1: return 12
        case 2: return 18
        default: return 24
        }
    }

    /// 可用画布宽度：侧边栏可见时扣掉 192pt。
    public static func availableWidth(windowWidth: CGFloat, sidebarVisible: Bool) -> CGFloat {
        max(0, windowWidth - (sidebarVisible ? sidebarWidth : 0))
    }

    /// 由窗宽推导栏数：可用宽度 / 最小卡宽向下取整，钳在 1…maxVisibleCount。
    ///
    /// 必须把相邻卡之间的拖拽柄（`handleWidth`）先扣掉：n 张卡共占 `n * cardWidth + (n-1) * handle`，
    /// 只按 `available / minCardWidth` 取整会算出「看着放得下、实际多出 (n-1) 个柄」的栏数，
    /// 最后一张卡便被顶到窗口右沿之外（1400pt 三栏实测溢出 20pt，设置卡输入框右端被切）。
    public static func columnCount(windowWidth: CGFloat, sidebarVisible: Bool) -> Int {
        let available = availableWidth(windowWidth: windowWidth, sidebarVisible: sidebarVisible)
        guard available > 0 else { return 1 }
        var fit = min(maxVisibleCount, max(1, Int((available / minCardWidth).rounded(.down))))
        // N03：三栏另有更严的可用宽度门槛（每卡 ≥380pt）。双栏仍按 300pt 判定。
        if fit >= 3, available < threeColumnMinAvailableWidth { fit = 2 }
        // 扣掉柄之后若卡宽跌破 300pt，就少给一栏，而不是让卡片越界。
        while fit > 1 {
            let width = (available - CGFloat(fit - 1) * handleWidth) / CGFloat(fit)
            if width >= minCardWidth { break }
            fit -= 1
        }
        return fit
    }

    /// 栏数与卡宽的联合解：卡宽 = (可用宽度 - 拖拽柄总宽) / 栏数。
    ///
    /// `compute` 与测试共用这一条，避免「栏数按不含柄算、卡宽按含柄算」两处口径漂移。
    public static func cardWidth(available: CGFloat, visibleCount: Int) -> CGFloat {
        guard visibleCount > 0 else { return max(0, available) }
        let handles = CGFloat(visibleCount - 1) * handleWidth
        return max(0, (available - handles) / CGFloat(visibleCount))
    }

    /// 主计算入口。
    ///
    /// - Parameters:
    ///   - windowWidth: 主窗口内容宽度（不含标题栏）。
    ///   - sidebarVisible: 侧边栏是否可见；可见时可用宽度扣掉 192pt。
    ///   - preferredCardW: 用户偏好的卡宽。架构 §7.2 的签名保留该形参，
    ///     但栏数只由「可用宽度 / 300pt 下限」决定——偏好值不得把卡片压到 300pt 以下，
    ///     也不得因为偏好值大就强行少给一栏（否则 820pt 窗宽会被压成单栏）。
    ///     它留给上层做「用户手拖后的宽度记忆」，不参与本纯函数的栏数判定。
    ///   - totalCards: 卡片总数；不足栏数时 visibleCount 随之收缩。
    ///   - userPinnedCount: 用户手动加锁的卡片数；钳到 visibleCount - 1，单栏强制 0。
    public static func compute(windowWidth: CGFloat,
                               sidebarVisible: Bool,
                               preferredCardW: CGFloat,
                               totalCards: Int,
                               userPinnedCount: Int = 0) -> FFDeckLayoutMetrics {
        _ = preferredCardW
        let available = availableWidth(windowWidth: windowWidth, sidebarVisible: sidebarVisible)
        let columns = columnCount(windowWidth: windowWidth, sidebarVisible: sidebarVisible)

        let visibleCount = max(0, min(columns, max(0, totalCards)))
        let cardWidth = Self.cardWidth(available: available, visibleCount: visibleCount)
        let lockedCap = max(0, visibleCount - 1)
        let lockedCount = visibleCount <= 1 ? 0 : min(max(0, userPinnedCount), lockedCap)
        let stackCount = max(0, totalCards - visibleCount)
        let wing = stackPeekWidth(stackCount)

        return FFDeckLayoutMetrics(visibleCount: visibleCount,
                                   lockedCount: lockedCount,
                                   cardWidth: cardWidth,
                                   stackCount: stackCount,
                                   leftWingWidth: wing,
                                   rightWingWidth: wing)
    }

    /// 独立窗口拖回主窗口时的唯一合法数组变换：
    /// 自动替换首个非锁状态的可见卡片（index = lockedCount），
    /// 原卡片退入堆叠首层（index = visibleCount）。
    ///
    /// 卡片数不足以填满可见位时直接追加（返回追加后的下标）。
    @discardableResult
    public static func redock<T>(incoming card: T,
                                 into cards: inout [T],
                                 metrics: FFDeckLayoutMetrics) -> Int {
        guard cards.count > metrics.visibleCount else {
            cards.append(card)
            return cards.count - 1
        }
        let targetSlot = min(max(0, metrics.lockedCount), cards.count - 1)
        let displaced = cards[targetSlot]
        cards[targetSlot] = card
        cards.insert(displaced, at: min(metrics.visibleCount, cards.count))
        return targetSlot
    }
}
