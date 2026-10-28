import Foundation

/// 标题区显示模式（B2 §3.4，每栏独立）。
enum FFTitleHeaderMode: Equatable {
    case hidden
    case hero
    case collapsed
}

enum FFTitleHeaderPolicy {
    /// 单栏文件标签：滚动 ≤ 24pt 显示完整大标题，超过后收起；
    /// 双栏/工具标签：标题区隐藏，由工具栏的 32pt 路径行承担。
    static func mode(content: FFTabContent, isSinglePane: Bool, scrollOffset: CGFloat) -> FFTitleHeaderMode {
        guard content.isFiles, isSinglePane else { return .hidden }
        return max(0, scrollOffset) > FFMainWindowMetrics.titleCollapseThreshold ? .collapsed : .hero
    }

    static func height(for mode: FFTitleHeaderMode) -> CGFloat {
        mode == .hero ? FFMainWindowMetrics.titleHeroHeight : 0
    }
}
