//
//  FFDesignTokens.swift
//  FlowFinder
//
//  N07 步骤 2（2026-12-02）：设计令牌单一收口点。
//
//  背景：令牌此前散落在 9 份文件里（DesignTokens / FFMotionTokens / FFVisualTokens /
//  FFMainWindowMetrics / FFR1Metrics / FFSwiftUIDesign / SettingsSectionView /
//  FFCardOptics / 各视图内的 *Metrics enum），同一个「卡片圆角 14」「sheet 圆角 12」
//  在不同文件里各写一遍，色值与字号会随改动漂移。
//
//  收口方式：**只做转发，不搬实现**。所有既有类型原样保留（全仓有数百处引用），
//  这里用 typealias 把它们登记到同一个命名空间下，新增代码统一从 FFDesignTokens 取值；
//  未来要改某个令牌的真实数值，仍然改原文件，别名自动跟随，不会断链。
//

import AppKit
import SwiftUI

/// 设计令牌总入口（typealias 门面，不改各令牌本体）。
enum FFDesignTokens {

    // MARK: - 颜色 / 字体 / 玻璃

    /// 基础色板与字体工厂（`DesignTokens.swift`）。
    typealias Color = FFDesign.Color
    typealias Font = FFDesign.Font
    typealias Glass = FFDesign.Glass

    // MARK: - 动效

    /// 弹簧与时长（`FFMotionTokens.swift`）。
    typealias Motion = FFMotionTokens
    typealias SpringSpec = FFSpringSpec

    // MARK: - 间距 / 圆角

    /// 通用视觉令牌（`FFVisualTokens.swift`）。
    typealias Visual = FFVisualTokens
    typealias Spacing = FFVisualTokens.Spacing
    typealias Radius = FFVisualTokens.Radius

    // MARK: - 窗口与顶栏

    typealias MainWindow = FFMainWindowMetrics
    typealias TopBar = FFTopBarMetrics
    typealias R1Hero = FFR1HeroMetrics
    typealias R1Chrome = FFR1ChromeMetrics
    typealias R1PaneHeader = FFR1PaneHeaderMetrics

    // MARK: - 卡片与卡片流

    typealias CardHeader = FFCardHeaderMetrics
    typealias CardSurface = FFCardSurface
    typealias CardStackVisual = FFCardStackVisual
    typealias CardOptics = FFCardOptics
    typealias DeckSeam = FFDeckSeamMetrics

    // MARK: - 侧栏

    typealias Sidebar = SidebarMetrics
    typealias SidebarGeometry = FFSidebarMetrics

    // MARK: - 面板内构件

    typealias Tab = FFTabMetrics
    typealias Settings = FFSettingsMetrics
    typealias GlassMetrics = FFGlassMetrics

    // MARK: - 底坞

    typealias UnifiedDock = FFUnifiedDockMetrics
    typealias DockSlot = FFBottomDockSlotMetrics
    typealias Dock = FFBottomDockMetrics
    typealias DockInspector = FFBottomDockInspectorMetrics

    // MARK: - 模态

    /// 所有模态 sheet 共用的几何口径（与玻璃弹窗底座同源）。
    enum Modal {
        /// sheet 默认宽度。
        static let width: CGFloat = 420
        /// 内容最小高度。
        static let minContentHeight: CGFloat = 280
        /// header 高度。
        static let headerHeight: CGFloat = 40
        /// footer 高度。
        static let footerHeight: CGFloat = 56
        /// body 上下内边距。
        static let bodyVerticalPadding: CGFloat = 12
        /// 左右内边距。
        static let horizontalPadding: CGFloat = 20
        /// 连续曲率圆角。
        static let cornerRadius: CGFloat = 12
        /// 按钮高度。
        static let buttonHeight: CGFloat = 24
        /// 按钮间距。
        static let buttonSpacing: CGFloat = 8
        /// 按钮最小宽度。
        static let minButtonWidth: CGFloat = 80
    }

    /// 所有「四角一致」的圆角都应走连续曲率；此处集中登记高频值便于审查。
    enum ContinuousRadius {
        /// P03（2026-12-03）：与 `FFVisualTokens.Radius.window` 对齐（18 → 20），
        /// 两处圆角真源不同步会让 SwiftUI 卡片外壳与 AppKit 窗口各用一个值。
        static let window: CGFloat = 20
        static let card: CGFloat = 14
        static let section: CGFloat = 11
        static let sheet: CGFloat = Modal.cornerRadius
        static let row: CGFloat = 7
    }
}

extension FFDesignTokens {
    /// Decorative light only. Keep text, selection and destructive actions independent.
    enum Light {
        case cardHeader, header, ambient, focus, interaction
        func alpha(_ dark: Bool) -> Double {
            switch self {
            case .cardHeader: return dark ? 0.09 : 0.06
            case .header: return dark ? 0.036 : 0.022
            case .ambient: return dark ? 0.026 : 0.016
            case .focus: return dark ? 0.095 : 0.065
            case .interaction: return dark ? 0.135 : 0.09
            }
        }
        func decorativeAlpha(dark: Bool, reduceTransparency: Bool, highContrast: Bool) -> Double {
            reduceTransparency || highContrast ? 0 : alpha(dark)
        }
        static func outline(_ dark: Bool) -> CGFloat { dark ? 0.38 : 0.30 }
        static let radius: CGFloat = 6
    }
}

/// Soft, non-interactive lighting for translucent surfaces.
extension View {
    func ffSurfaceLight(_ color: SwiftUI.Color, level: FFDesignTokens.Light, dark: Bool) -> some View {
        shadow(color: color.opacity(level.alpha(dark)), radius: FFDesignTokens.Light.radius)
    }
}
