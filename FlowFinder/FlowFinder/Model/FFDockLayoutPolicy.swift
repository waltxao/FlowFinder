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
    /// 详情栏 leading=8 时，为得到固定宽度需要的 trailing 常量（容器宽度变化时重算）。
    static func trailingConstant(containerWidth: CGFloat,
                                 preferredWidth: CGFloat,
                                 leading: CGFloat = 8) -> CGFloat {
        let width = min(preferredWidth, max(0, containerWidth - leading * 2))
        return width + leading - containerWidth
    }
    static func layout(isSinglePane: Bool,
                       paneWidth: CGFloat,
                       isExpanded: Bool) -> FFDockLayout {
        let d = FFMainWindowMetrics.Dock.self
        let narrow = paneWidth < d.narrowPaneThreshold
        if isSinglePane {
            return FFDockLayout(
                pillWidth: d.singlePillWidth,
                pillHeight: d.singlePillHeight,
                cardWidth: d.singleCardWidth,
                previewSize: d.singlePreview,
                previewSizeLarge: d.singlePreviewLarge,
                actionSize: d.singleAction,
                handleSize: d.singleHandle,
                visibleActions: narrow ? 2 : 4,
                actionsBottomRow: narrow,
                actionsInsideCard: isExpanded)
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
            actionsInsideCard: isExpanded)
    }
}
