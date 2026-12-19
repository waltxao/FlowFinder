import SwiftUI
import AppKit

/// Wave 4A · W4A-1：液态玻璃弹窗族的**唯一尺寸与材质真源**。
///
/// 为什么单独一个文件：L1 弹窗 / L2 工作表 / L3 浮层 / L4 Toast 四层用的是同一套
/// 圆角、间距、按钮与井的规格。任何一层自己写死一个 `20` 或 `0.74`，
/// 下一次调参就必然漂移（Wave 3 的 420/450 两处散落常量就是这么来的）。
/// 这里集中成常量，视图层只引用、不写字面量。
///
/// 数值来源：`docs/ssot/snapshots/v0.8.1-global-dialogs-liquid-glass-1209.html`
/// 与 `docs/plans/1209-FF执行计划-10D-全局弹窗液态玻璃重构与作用域隔离.md`。
enum FFGlassDialogMetrics {

    // MARK: - 圆角（连续曲率）

    /// L1 核心模态窗 / L2 工作表：20pt 连续圆角。
    static let modalCornerRadius: CGFloat = 20
    /// L3 锚点浮层：16pt 连续圆角（比模态更紧跟控件，圆角略小才不显笨重）。
    static let popoverCornerRadius: CGFloat = 16
    /// L4 Toast 胶囊：999pt（全圆角，等价于高度的一半）。
    static let toastCornerRadius: CGFloat = 999

    // MARK: - 尺寸

    /// L1 标准宽度。卡片作用域会再按 `min(standardWidth, cardWidth - 28)` 收窄。
    static let modalStandardWidth: CGFloat = 420
    /// 卡片作用域下弹体与卡沿的横向留白（左右各 28，即 `cardWidth - 28` 里的 28）。
    static let cardHorizontalInset: CGFloat = 28
    /// 窄卡阈值：低于它时 L2 工作表自动升格为窗口级（否则表单会被挤到换行）。
    static let narrowCardThreshold: CGFloat = 360

    /// L2 固定玻璃顶栏高度。
    static let sheetHeaderHeight: CGFloat = 48
    /// L2 固定页脚高度。
    static let sheetFooterHeight: CGFloat = 56
    /// L2 顶栏右侧圆形关闭钮直径。
    static let sheetCloseButtonSide: CGFloat = 26

    /// Footer 按钮：高 30、全胶囊、最小宽 76、间距 8。
    static let buttonHeight: CGFloat = 30
    static let buttonMinWidth: CGFloat = 76
    static let buttonSpacing: CGFloat = 8
    static let buttonHorizontalPadding: CGFloat = 14

    /// L3 浮层与锚点之间的间隙（底坞那类需要额外呼吸的场景用 8）。
    static let popoverGap: CGFloat = 6
    static let popoverGapOverDock: CGFloat = 8
    /// L3 菜单行高。
    static let popoverRowHeight: CGFloat = 30

    /// L4 Toast 高度区间与锚点偏移。
    static let toastHeightMin: CGFloat = 36
    static let toastHeightMax: CGFloat = 38
    /// 卡片级 Toast 锚在底坞上方 12pt（绝不遮挡卡头）。
    static let toastOffsetAboveDock: CGFloat = 12
    /// 窗口级 Toast 锚在顶栏下方 12pt。
    static let toastOffsetBelowTopBar: CGFloat = 12
    /// 同屏最多叠放条数。
    static let toastMaxVisible: Int = 2
    /// 倒计时：普通 3.2s / 带动作按钮 5.5s。
    static let toastDurationPlain: TimeInterval = 3.2
    static let toastDurationWithAction: TimeInterval = 5.5

    // MARK: - 内凹微实井（Recessed Well）

    /// 浅色井底：`rgba(255,255,255,0.74)`。
    static func wellFill(isDark: Bool) -> Color {
        isDark
            ? Color(nsColor: FFDesign.Color.srgb(15/255, 20/255, 30/255, alpha: 0.56))
            : Color(nsColor: FFDesign.Color.srgb(1, 1, 1, alpha: 0.74))
    }
    /// 井的 0.5pt 细边。
    static func wellBorder(isDark: Bool) -> Color {
        isDark
            ? Color.white.opacity(0.10)
            : Color(nsColor: FFDesign.Color.srgb(15/255, 23/255, 42/255, alpha: 0.09))
    }
    static let wellCornerRadius: CGFloat = 12
    static let wellBorderWidth: CGFloat = 0.5

    /// 顶部 0.5pt 镜面内描边（玻璃边缘的实感来源）。
    static func topRim(isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.72)
    }
    static let topRimWidth: CGFloat = 0.5

    // MARK: - 排版

    static let titleFontSize: CGFloat = 15
    static let titleWeight: Font.Weight = .semibold
    static let bodyFontSize: CGFloat = 12
    static let badgeSide: CGFloat = 34
}