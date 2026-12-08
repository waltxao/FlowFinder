import Foundation

/// M4（Plan 09）· 目录卡头三档渐进收纳。
///
/// 真源：`docs/ssot/snapshots/v0.8.1-folder-card-redesign-1206.html` 的 `setWidth()` 阈值。
/// 三档的语义（计划原文）：
/// · **宽卡**（≥ 680pt）：视图 / 分组 / 文件夹操作簇 / 插件簇 / 更多 全部独立展示；
/// · **中卡**（450…679pt）：文件夹操作簇、插件簇各收成 1 枚单钮，其余并排；
/// · **窄卡**（< 450pt）：右侧只留 1 枚「更多 ⋯」，**其余按钮的全部功能动态收进该菜单**。
///
/// 为什么把阈值放在 L4 纯值层：卡片壳、控制器菜单、单测三处都要用同一组数字；
/// 任何一处写死 450/680 都会在后续调参时漂移。本文件不 import AppKit，零依赖。
enum FFCardHeaderTier: Int, CaseIterable {
    case narrow = 0
    case mid = 1
    case wide = 2

    /// 宽卡下限（含）。
    static let wideThreshold: CGFloat = 680
    /// 中卡下限（含）；低于它就是窄卡。
    static let midThreshold: CGFloat = 450

    /// 按卡头可用宽度分流。
    /// - Parameter width: 卡片自身宽度（不是窗口宽度 —— 三栏下每张卡都更窄）。
    static func tier(forWidth width: CGFloat) -> FFCardHeaderTier {
        guard width > 0 else { return .wide }
        if width >= wideThreshold { return .wide }
        if width >= midThreshold { return .mid }
        return .narrow
    }

    /// 是否显示四枚目录操作钮（终端 / 分组 / 视图 / 更多）。
    var showsFolderOrbs: Bool { self != .narrow }
    /// 是否把插件药丸完整展开（中卡与窄卡都只留拼图钮）。
    var expandsPluginPill: Bool { self == .wide }
    /// 窄卡：只剩「更多」，其余功能必须并入该菜单。
    var foldsEverythingIntoMore: Bool { self == .narrow }

    /// 菜单里是否要补「被折叠的功能」（窄卡专属）。
    var needsFoldedActionsInMenu: Bool { self == .narrow }
}