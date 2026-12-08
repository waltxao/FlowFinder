import Foundation

/// 标题区显示模式（B2 §3.4，每栏独立）。
enum FFTitleHeaderMode: Equatable {
    case hidden
    case hero
    case collapsed
}

enum FFTitleHeaderPolicy {
    /// 文件标签（L0 §5.11 第四轴 D）：单栏与双栏完全同构——
    /// 滚动 ≤ 24pt 显示完整大标题，超过后收成 32pt 紧凑标题；每栏按自身滚动量独立计算。
    /// 工具标签：标题区隐藏。
    /// `isSinglePane` 保留为每栏上下文参数，不再影响显示模式（双栏 hidden 分支已废除）。
    static func mode(content: FFTabContent, isSinglePane: Bool, scrollOffset: CGFloat) -> FFTitleHeaderMode {
        guard content.isFiles else { return .hidden }
        return max(0, scrollOffset) > FFMainWindowMetrics.titleCollapseThreshold ? .collapsed : .hero
    }

    static func height(for mode: FFTitleHeaderMode) -> CGFloat {
        switch mode {
        case .hero: return FFMainWindowMetrics.titleHeroHeight
        case .collapsed: return FFMainWindowMetrics.titleCompactHeight
        case .hidden: return 0
        }
    }
}
