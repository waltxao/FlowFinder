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
    /// v0.8.1 Task 4.2：目录同步（FolderSync）工具页。
    case folderSync
    /// v0.8.1 Task 6.1：插件中心（Plugin SDK）。
    case pluginCenter

    var title: String {
        switch self {
        case .settings: return "设置"
        case .tagManager: return "标签管理"
        case .duplicateScan: return "重复文件扫描"
        case .taskCenter: return "任务中心"
        case .preview: return "文件预览"
        case .welcome: return "欢迎"
        case .folderSync: return "目录同步"
        case .pluginCenter: return "插件中心"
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
        case .folderSync: return "arrow.triangle.2.circlepath"
        // Plan 10C-R3 · A4：插件中心统一叠层图标。
        case .pluginCenter: return "puzzlepiece.extension"
        }
    }
}

/// 标签承载的内容类型。
enum FFTabContent: Hashable {
    case files
    case tool(FFToolTabID)
    /// Q02（2026-12-03）：新建卡片起始页。
    ///
    /// 它既不是文件浏览（不加载目录、不占左右文件容器），也不是 `FFToolTabID`
    /// 里的某个工具页（工具页有 Coordinator 路由与 allCases 契约）。起始页正文
    /// 由 SwiftUI 独立宿主渲染，选定目标后整张标签就地换成目录 / 搜索 / 工具标签。
    case newCard
    /// Q03（2026-12-03）：独立搜索卡标签。
    ///
    /// 与 `.newCard` 同一层次：不是文件浏览、也不是工具页。正文由 SwiftUI 搜索视图
    /// 渲染，`scopePath == nil` 表示全盘。同一个窗口内最多一张。
    case search(query: String, scopePath: String?)

    var isFiles: Bool { self == .files }

    /// Q02：起始页判定（不占文件容器、不显示底坞）。
    var isNewCard: Bool { self == .newCard }

    /// Q03：独立搜索卡判定。
    var isSearch: Bool {
        if case .search = self { return true }
        return false
    }

    /// Q03：搜索卡的查询词与范围（非搜索卡为 nil）。
    var searchParameters: (query: String, scopePath: String?)? {
        if case let .search(query, scopePath) = self { return (query, scopePath) }
        return nil
    }

    var toolID: FFToolTabID? {
        if case .tool(let id) = self { return id }
        return nil
    }

    /// P0-3（Plan 09 · M1）：预览卡判定。
    ///
    /// 预览卡是 `.tool(.preview)` 的标签，但它的**身份**是「正在显示哪个文件」
    /// （存在 `state.path`），所以单例比对 / 标题 / 卡片种类都按文件走。
    var isPreview: Bool { toolID == .preview }
}
