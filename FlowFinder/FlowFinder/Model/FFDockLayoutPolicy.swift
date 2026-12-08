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
    /// 底坞两档宽度的**唯一真源**已上提到 `FFDockLayoutContract`（v0.8.1 Task 0.2）：
    /// 收起态 = 容器宽 − (8 × 2 + 40 + 0) = 容器宽 − 56，且不低于 160pt；
    /// 展开态 = 容器宽 − (8 × 2) = 容器宽 − 16。（B 方案：circleGap 归零，药丸与圆钮贴齐）
    /// 这里只做委托，避免再出现第二套数值（2026-11-06 红灯的根因）。
    static func preferredWidthR3(containerWidth: CGFloat, isExpanded: Bool) -> CGFloat {
        FFDockLayoutContract.preferredWidthR3(containerWidth: containerWidth,
                                              isExpanded: isExpanded)
    }

    /// 详情栏 leading=8 时，为得到固定宽度需要的 trailing 常量（容器宽度变化时重算）。
    static func trailingConstant(containerWidth: CGFloat,
                                 preferredWidth: CGFloat,
                                 leading: CGFloat = 8) -> CGFloat {
        let width = min(preferredWidth, max(0, containerWidth - leading * 2))
        return width + leading - containerWidth
    }

    /// 确认稿固定宽度（B2 遗留几何，仅 `layout()` 与单元测试消费，不参与详情栏实际宽度）。
    /// v0.8.1 起档位收敛为两档：collapsed → 340 / 180，expanded → 568 / 402。
    static func preferredWidth(isSinglePane: Bool, tier: FFDetailsTier) -> CGFloat {
        let d = FFMainWindowMetrics.Dock.self
        switch tier {
        case .collapsed:
            return isSinglePane ? d.singlePillWidth : d.dualPillWidth
        case .expanded:
            return isSinglePane ? d.singleCardWidth : d.dualCardWidth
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
                cardWidth: preferredWidth(isSinglePane: true, tier: .expanded),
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
