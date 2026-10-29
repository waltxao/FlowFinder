import Foundation

/// 标题区显示模式（B2 §3.4，每栏独立）。
enum FFTitleHeaderMode: Equatable {
    case hidden
    case hero
    case collapsed
}

enum FFTitleHeaderPolicy {
    /// 单栏文件标签：滚动 ≤ 24pt 显示完整大标题，超过后收成 32pt 紧凑标题；
    /// 双栏/工具标签：标题区隐藏，路径由 26pt 工具栏的面包屑承担。
    static func mode(content: FFTabContent, isSinglePane: Bool, scrollOffset: CGFloat) -> FFTitleHeaderMode {
        guard content.isFiles, isSinglePane else { return .hidden }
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
