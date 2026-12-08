/// R1 UIUX 重做令牌层——四轴锁定规格在代码里的唯一真源。
///
/// 规格来源：`docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md`
/// （2026-11-01 17:45–18:00 用户逐项裁定，R1 四轴全部锁定）
/// 视觉令牌来源：`docs/design/dashboard/assets/demos/demo.css:44-46`
///
/// 设计约束：本文件是**纯值层**，不 import AppKit / 不引用项目其它类型，
/// 因此可由 `scripts/verify-r1-spec.swift` 用 swiftc 独立编译执行。
/// 理由：xcodebuild 的 XCTest 会话在 agent 执行上下文必然 hung，
/// 纯规格必须有第二条可当轮取证的通道。尺寸统一用 Double，接线时转 CGFloat。

enum FFR1HeroMetrics {
    /// 展开态：21px semibold 目录名 + 10px 项数统计。
    /// R1/T4：与 FFMainWindowMetrics.titleHeroHeight 同源（46pt），不再各写 56。
    static var expandedHeight: Double { Double(FFMainWindowMetrics.titleHeroHeight) }
    /// 收起态：大标题与项数隐藏，换成面包屑。
    /// R1/T4：与 FFMainWindowMetrics.titleCompactHeight 同源（34pt）。
    static var collapsedHeight: Double { Double(FFMainWindowMetrics.titleCompactHeight) }
    /// 列表滚动触发，下滚收起 / 回顶展开。
    static let transitionDuration: Double = 0.2
    static let titleFontSize: Double = 21
    static let countFontSize: Double = 10
    static let horizontalPadding: Double = 14

    static func height(isCollapsed: Bool) -> Double {
        isCollapsed ? collapsedHeight : expandedHeight
    }
}

/// 窗口级条控件顺序（用户 2026-11-01 17:58 原文定稿）。
/// 导航上提进 chrome 行、左右两组标签并入同一行、搜索改点击展开式。
enum FFR1ChromeItem: String, CaseIterable, Equatable {
    case trafficLights
    case backForward
    case sidebarToggle
    case leftTabGroup
    case rightTabGroup
    case search
    case themeToggle
    case paneModeToggle
}

enum FFR1ChromeMetrics {
    static let orderedItems: [FFR1ChromeItem] = [
        .trafficLights, .backForward, .sidebarToggle,
        .leftTabGroup, .rightTabGroup, .search, .themeToggle, .paneModeToggle
    ]
    /// 标签条并入 chrome 行后的高度；行高本身仍属 R1-B 待裁定细节。
    static let tabStripHeight: Double = 30
}

/// 面板头右侧常驻控件（用户 2026-11-01 18:00 定稿）：每栏独立、两态常驻，
/// 排序 / 分组归入溢出菜单。
enum FFR1PaneHeaderItem: String, CaseIterable, Equatable {
    case viewToggle
    case displaySettings
    case overflowMenu

    var title: String {
        switch self {
        case .viewToggle: return "视图"
        case .displaySettings: return "显示设置"
        case .overflowMenu: return "更多"
        }
    }

    /// R1/T4：无边框纯图标按钮的语义图标（走 FFIcon 单一真源，禁止裸 systemSymbolName）。
    var icon: FFIconName {
        switch self {
        case .viewToggle: return .viewGrid
        case .displaySettings: return .displaySettings
        case .overflowMenu: return .overflowDots
        }
    }

    /// 悬停提示（无障碍标签同源）。
    var tooltip: String {
        switch self {
        case .viewToggle: return "切换列表 / 网格视图"
        case .displaySettings: return "显示与排序选项"
        case .overflowMenu: return "更多操作"
        }
    }
}

enum FFR1PaneHeaderMetrics {
    static let orderedItems: [FFR1PaneHeaderItem] = [
        .viewToggle, .displaySettings, .overflowMenu
    ]
    static let alwaysVisibleInBothHeroStates = true
}
