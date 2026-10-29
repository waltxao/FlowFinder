import Foundation

/// B2 主窗口几何/字号常量（规格 §3.1–§3.6 的唯一来源）。
enum FFMainWindowMetrics {
    static let sidebarWidth: CGFloat = 220
    static let sidebarRowHeight: CGFloat = 30
    static let sidebarIconSize: CGFloat = 18

    /// B2 侧栏选中胶囊：整行高度的半圆端。
    static func sidebarCapsuleRadius(forRowHeight height: CGFloat) -> CGFloat { height / 2 }

    static let focusRingWidth: CGFloat = 1.5

    static let titleLargeFontSize: CGFloat = 22
    static let titleScrolledFontSize: CGFloat = 32
    static let titleCompactHeight: CGFloat = 32
    static let titleHeroHeight: CGFloat = 104
    static let titleCollapseThreshold: CGFloat = 24
    static let searchCapsuleHeight: CGFloat = 56

    enum Dock {
        static let singlePillWidth: CGFloat = 340
        static let singlePillHeight: CGFloat = 54
        static let singleCardWidth: CGFloat = 568
        static let singleLargeCardWidth: CGFloat = 552
        static let singleCardHeight: CGFloat = 132
        static let singlePreview: CGFloat = 60
        static let singlePreviewLarge: CGFloat = 110
        static let singleAction: CGFloat = 36
        static let singleHandle: CGFloat = 54

        static let dualPillWidth: CGFloat = 180
        static let dualPillHeight: CGFloat = 44
        static let dualCardWidth: CGFloat = 402
        static let dualCardHeight: CGFloat = 132
        static let dualPreview: CGFloat = 50
        static let dualPreviewLarge: CGFloat = 90
        static let dualAction: CGFloat = 30
        static let dualHandle: CGFloat = 44

        static let narrowPaneThreshold: CGFloat = 380
    }

    enum Grid {
        static let cellWidth: CGFloat = 112
        static let cellHeight: CGFloat = 124
        static let spacing: CGFloat = 16
        static let nameFontSize: CGFloat = 13
    }
}
