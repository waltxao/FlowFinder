import AppKit

/// 导航层 chrome 图标入口（L3 A / PLAN §4 :86「收敛到单一入口」）。
/// 语义名 → SF Symbol 名的唯一真源在 FFIconResolver.symbols；
/// 本类型保留 mapping / image(_:size:) 公共形状供 6 个 UI 调用方与既有测试使用，
/// 不再维护第二份 38 条映射表，也不再回退任何 Phosphor / Lucide 图标层。
enum FFChromeIcon {
    static var mapping: [FFIconName: String] { FFIconResolver.symbols }

    /// 导航动作图标 → template NSImage；统一走 FFIcon 单一后端。
    static func image(_ icon: FFIconName, size: CGFloat) -> NSImage? {
        FFIcon.template(icon, size: size)
    }
}
