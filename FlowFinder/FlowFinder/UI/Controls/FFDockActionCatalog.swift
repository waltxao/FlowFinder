import AppKit

/// C04（Plan 08 · M1）：L4 原子控件层 —— 底坞动作图标与文案的纯映射表。
///
/// 原来这两份 switch 挂在 `FFBottomDockSwiftUIView`（一个 1200+ 行的 SwiftUI 视图）上，
/// 于是「底坞长什么样」和「动作叫什么」被焊在同一处：任何按图标名做判定的层
/// （卡头、右键菜单、辅助功能标签）都得反向依赖那个巨型视图。
///
/// 抽到本层后只剩纯函数：输入 `FFBottomDockAction`，输出 SF Symbol 名 / 中文标题，
/// 无 AppKit 视图、无窗口、无单例。旧视图保留同名转发方法，断言零改动。
enum FFDockActionCatalog {

    /// 图标一律对齐设计稿 `FlowFinder-底坞交互设计稿-1127.html` 的 ICONS 表。
    ///
    /// 三处曾与设计稿不符，已按设计稿纠正：
    /// · `copy` 设计稿画的是两个叠放的圆角方块，不是两页纸 → `square.on.square`；
    /// · `moveTo` 原本是直右箭头，N06 改成 `folder.badge.plus` 后与「新建文件夹」撞形，
    ///   R00b（Plan 05）按用户裁定改回 `arrow.up.right`：右上箭头 `↗` 表达「挪到别处」，
    ///   且与同一排「拷贝」（`square.on.square`）形状差异明显；
    /// · `rename` 设计稿是铅笔描线图标，而 `textformat` 在简体中文环境会被 SF Symbols
    ///   本地化成两个字面「格式」，圆钮里出现中文文字（真机 zh_CN 实测）→ `pencil.line`。
    /// `paste` 设计稿是单枚剪贴板 → `clipboard`。
    static func symbol(for action: FFBottomDockAction) -> String {
        switch action {
        case .copy: return "square.on.square"
        case .cut: return "scissors"
        case .moveTo: return "arrow.up.right"
        case .trash: return "trash"
        case .share: return "square.and.arrow.up"
        case .showInfo: return "info.circle"
        case .rename: return "pencil.line"
        case .paste: return "clipboard"
        }
    }

    static func title(for action: FFBottomDockAction) -> String {
        switch action {
        case .copy: return "拷贝"
        case .cut: return "剪切"
        case .moveTo: return "移动到…"
        case .trash: return "移至废纸篓"
        case .share: return "分享"
        case .showInfo: return "显示简介"
        case .rename: return "批量重命名…"
        case .paste: return "粘贴"
        }
    }

    /// 无障碍标签：底坞圆钮只有图标，VoiceOver 必须念得出动作。
    static func accessibilityLabel(for action: FFBottomDockAction) -> String {
        title(for: action)
    }

    /// 语义图标名（供需要 `FFIconName` 而非 SF 字符串的层使用）。
    static func iconName(for action: FFBottomDockAction) -> FFIconName? {
        switch action {
        case .moveTo: return .arrowUpRight
        case .rename: return .pencil
        case .showInfo: return .info
        case .share: return .squareAndArrowUp
        case .copy: return .copy
        case .cut: return .scissors
        case .trash: return .trash2
        case .paste: return .clipboard
        }
    }
}
