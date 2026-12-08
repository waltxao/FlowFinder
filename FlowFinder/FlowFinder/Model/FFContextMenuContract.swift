import Foundation

/// v0.8.1 Task 0.2 · 全场景动态右键菜单硬契约（架构文档 §7.4 :376-412）。
///
/// 本文件只定义「命中哪个场景」与「菜单必须守住的护栏」，
/// 具体菜单项由 UI 层按场景构建；护栏在这里集中成常量与断言，便于单测钉死。

/// 侧边栏「特殊位置」目标（C-06 场景）。
public enum SidebarSpecialTarget: Equatable {
    /// 可推出的卷。
    case volume(name: String)
    /// 标签。
    case tag(name: String)
    /// 智能文件夹。
    case smartFolder(name: String)
}

/// 右键命中场景（7 个，一个不少）。
public enum FFHitTestContext: Equatable {
    /// C-01：列表 / 网格内的选中项（7 组菜单 + Drop Stack）。
    case paneSelection(urls: [URL], hasOppositePane: Bool)
    /// C-02：面板空白画布（隐藏文件专属组，补终端与显隐点文件）。
    case paneEmptyCanvas(folderURL: URL)
    /// C-03：面包屑栏。
    case breadcrumbBar(folderURL: URL)
    /// C-04：顶栏目录药丸。
    case topbarCardPill(cardIndex: Int)
    /// C-05：侧边栏收藏项。
    case sidebarFavorite(itemIndex: Int, total: Int, isBroken: Bool)
    /// C-06：侧边栏特殊位置（卷 / 标签 / 智能文件夹）。
    case sidebarSpecial(SidebarSpecialTarget)
    /// C-07：拖拽暂存堆。
    case dropStack(itemCount: Int)

    /// 场景总数（C-01…C-07 = 7）。测试以此防止场景被悄悄删减。
    public static let scenarioCount: Int = 7

    /// 该场景的稳定标识，便于日志与菜单构建分发。
    public var scenarioID: String {
        switch self {
        case .paneSelection: return "C-01"
        case .paneEmptyCanvas: return "C-02"
        case .breadcrumbBar: return "C-03"
        case .topbarCardPill: return "C-04"
        case .sidebarFavorite: return "C-05"
        case .sidebarSpecial: return "C-06"
        case .dropStack: return "C-07"
        }
    }
}

/// 右键菜单四条硬护栏。
public enum FFContextMenuGuardrails {
    /// 1. 撤销 / 重做严禁进入任何右键菜单首位（固定归属系统「编辑」菜单）。
    public static let allowsUndoRedoInFirstPosition = false

    /// 2. 「显示简介」必须 keyEquivalent = ""，严禁抢占 ⌘I（⌘I 永久独占给底坞详情抽屉）。
    public static let showInfoKeyEquivalent = ""

    /// 3. 「批量重命名…」仅当 2 个以上且全部非目录时启用。
    public static func canBatchRename(urls: [URL]) -> Bool {
        guard urls.count >= 2 else { return false }
        return urls.allSatisfy { !$0.hasDirectoryPath }
    }

    /// 4. 「在新标签页中打开」全部统一改名「在新卡片中打开」。
    public static let openInNewCardTitle = "在新卡片中打开"

    /// 旧文案（应在本版本中彻底消失，供回归断言用）。
    public static let legacyOpenInNewTabTitle = "在新标签页中打开"
}
