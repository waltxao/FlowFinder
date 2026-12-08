import Foundation

/// 设置的分区枚举（Plan 10A · T6 从已退役的 `SettingsWindowController` 迁出）。
///
/// 这是**设置分区的唯一真源**：AppKit 设置页与 SwiftUI 设置卡都按它排布。
/// 迁移时 rawValue 逐字保留（`aiOrganize = 7` 刻意不挤占既有序号，导航顺序由声明顺序决定），
/// 因为 `FFSettingsNavigationState` 的历史栈与测试都按 rawValue 记账。
enum SettingsSection: Int, CaseIterable {
    case general = 0      // 通用
    /// R1/T5：AI 路由独立成分区，专门承载 FFSettingsCardView。
    case aiOrganize = 7   // AI 与整理
    case appearance = 1   // 外观
    case fileManage = 2   // 文件管理
    case tagManage = 3    // 标签管理
    case smb = 4          // 网络存储 SMB
    case shortcuts = 5    // 快捷键
    case about = 6        // 关于

    var title: String {
        switch self {
        case .general:      return "通用"
        case .aiOrganize:   return "AI 与整理"
        case .appearance:   return "外观"
        // R4-13：侧栏原名「文件管理」，页内却只有删除相关项——名实不符。
        case .fileManage:   return "安全与确认"
        case .tagManage:    return "标签管理"
        case .smb:          return "网络存储"
        case .shortcuts:    return "快捷键"
        case .about:        return "关于"
        }
    }

    /// 该分区是否有可被顶部搜索框过滤的设置行。
    /// R4-16：关于页没有可过滤行，搜索框是假入口。
    /// P6：AI 与整理分区整页就是一张表单，同样没有可过滤行。
    var isSearchable: Bool {
        switch self {
        case .about, .aiOrganize: return false
        default: return true
        }
    }
}