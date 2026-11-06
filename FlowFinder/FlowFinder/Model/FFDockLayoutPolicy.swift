import Foundation

/// 底坞布局结果（B2 §3.6）。
struct FFDockLayout: Equatable {
    let pillWidth: CGFloat
    let pillHeight: CGFloat
    let cardWidth: CGFloat
    let previewSize: CGFloat
    let previewSizeLarge: CGFloat
    let actionSize: CGFloat
    let handleSize: CGFloat
    let visibleActions: Int
    let actionsBottomRow: Bool
    let actionsInsideCard: Bool
}

enum FFDockLayoutPolicy {
    /// R3 三态宽度（2026-11-01 22:55 定稿）的**唯一真源**，从 UI 层上提到策略层。
    /// 收起态药丸右端紧贴圆钮 → 容器宽 − 78；展开卡左右各 8 → 容器宽 − 16。
    /// 工具簇短药丸 54 由 `FFToolsModuleCoordinator` 在 `isToolsOpen` 时独立处理，不走这里。
    ///
    /// 与下面的 `preferredWidth(isSinglePane:tier:)` 是**两套不同用途**的数值：
    /// 后者是 B2 底坞布局模型的固定几何（供 `layout()` 与 `FFDockLayoutPolicyTests` 用），
    /// 不参与详情栏实际宽度计算。2026-11-06 的红灯就是两套数值混写造成的。
    static func preferredWidthR3(containerWidth: CGFloat, isExpanded: Bool) -> CGFloat {
        max(0, containerWidth - (isExpanded ? 16 : 78))
    }

    /// 详情栏 leading=8 时，为得到固定宽度需要的 trailing 常量（容器宽度变化时重算）。
    static func trailingConstant(containerWidth: CGFloat,
                                 preferredWidth: CGFloat,
                                 leading: CGFloat = 8) -> CGFloat {
        let width = min(preferredWidth, max(0, containerWidth - leading * 2))
        return width + leading - containerWidth
    }
    /// 确认稿固定宽度：单栏 340 / 568 / 552，双栏 180 / 402 / 402。
    static func preferredWidth(isSinglePane: Bool, tier: FFDetailsTier) -> CGFloat {
        let d = FFMainWindowMetrics.Dock.self
        switch tier {
        case .collapsed:
            return isSinglePane ? d.singlePillWidth : d.dualPillWidth
        case .standard:
            return isSinglePane ? d.singleCardWidth : d.dualCardWidth
        case .large:
            return isSinglePane ? d.singleLargeCardWidth : d.dualCardWidth
        }
    }

    static func layout(isSinglePane: Bool,
                       paneWidth: CGFloat,
                       tier: FFDetailsTier) -> FFDockLayout {
        let d = FFMainWindowMetrics.Dock.self
        let narrow = paneWidth < d.narrowPaneThreshold
        let expanded = tier != .collapsed
        if isSinglePane {
            return FFDockLayout(
                pillWidth: d.singlePillWidth,
                pillHeight: d.singlePillHeight,
                cardWidth: preferredWidth(isSinglePane: true, tier: tier == .collapsed ? .standard : tier),
                previewSize: d.singlePreview,
                previewSizeLarge: d.singlePreviewLarge,
                actionSize: d.singleAction,
                handleSize: d.singleHandle,
                visibleActions: narrow ? 2 : 4,
                actionsBottomRow: narrow,
                actionsInsideCard: expanded)
        }
        return FFDockLayout(
            pillWidth: d.dualPillWidth,
            pillHeight: d.dualPillHeight,
            cardWidth: d.dualCardWidth,
            previewSize: d.dualPreview,
            previewSizeLarge: d.dualPreviewLarge,
            actionSize: d.dualAction,
            handleSize: d.dualHandle,
            visibleActions: narrow ? 2 : 4,
            actionsBottomRow: narrow,
            actionsInsideCard: expanded)
    }
}
