import Foundation

/// B2 主窗口几何/字号常量（规格 §3.1–§3.6 的唯一来源）。
enum FFMainWindowMetrics {
    static let sidebarWidth: CGFloat = 192
    static let sidebarRowHeight: CGFloat = 28
    /// R1/T7：侧栏图标 18 -> 14。
    /// 2026-11-26：14 -> 16，与 macOS 访达侧栏一致；标准位置图标改为按槽位边长绘制
    /// 并做 ink 归一化（FFIconInk），不再先出 20pt 再被缩小。
    static let sidebarIconSize: CGFloat = 16

    /// B2 侧栏选中胶囊：整行高度的半圆端。
    static func sidebarCapsuleRadius(forRowHeight height: CGFloat) -> CGFloat { height / 2 }

    static let focusRingWidth: CGFloat = 1.5

    static let titleLargeFontSize: CGFloat = 22
    static let titleScrolledFontSize: CGFloat = 32
    /// R1/T4：目录头按 v0.8.1 定稿改为 46（展开）/ 34（收起）/ 16（收起阈值）。
    static let titleCompactHeight: CGFloat = 34
    static let titleHeroHeight: CGFloat = 46
    static let titleCollapseThreshold: CGFloat = 16

    enum Dock {
        static let singlePillWidth: CGFloat = 340
        static let singlePillHeight: CGFloat = 54
        static let singleCardWidth: CGFloat = 568
        static let singleLargeCardWidth: CGFloat = 552
        static let singleCardHeight: CGFloat = 132
        static let singlePreview: CGFloat = 96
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
