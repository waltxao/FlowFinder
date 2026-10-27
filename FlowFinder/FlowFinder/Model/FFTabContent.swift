import Foundation

/// B1 异构标签：工具标签的种类。
///
/// B1 只交付「设置」的页面内容；其余种类先进入模型与落栏策略，
/// 页面内容随 B5 重做后接入，避免搬两次。
enum FFToolTabID: String, CaseIterable, Hashable {
    case settings
    case tagManager
    case duplicateScan
    case taskCenter
    case preview
    case welcome

    var title: String {
        switch self {
        case .settings: return "设置"
        case .tagManager: return "标签管理"
        case .duplicateScan: return "重复文件扫描"
        case .taskCenter: return "任务中心"
        case .preview: return "文件预览"
        case .welcome: return "欢迎"
        }
    }

    /// 标签条图标（SF Symbols；文件类型图标仍走旧图标层）。
    var symbolName: String {
        switch self {
        case .settings: return "gearshape"
        case .tagManager: return "tag.circle"
        case .duplicateScan: return "doc.text.magnifyingglass"
        case .taskCenter: return "checklist"
        case .preview: return "eye"
        case .welcome: return "hand.wave"
        }
    }
}

/// 标签承载的内容类型。
enum FFTabContent: Hashable {
    case files
    case tool(FFToolTabID)

    var isFiles: Bool { self == .files }

    var toolID: FFToolTabID? {
        if case .tool(let id) = self { return id }
        return nil
    }
}
