import AppKit
import SwiftUI

/// 侧栏行的种类（命中判定 / 右键菜单分发用）。
enum FFSidebarRowKind: Equatable {
    case favorite
    case place
    case tag
    case smartFolder
    case dropStack
}

// MARK: - 行模型（纯数据，不含 AppKit 视图）

/// 收藏行。`isMissing` 为 true 时灰显但保留（外置卷重插后自动恢复）。
struct FFSidebarFavoriteRow: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    var isMissing: Bool = false
}

/// 位置（卷）行：名称 + 可用空间一句话 + 容量条占比。
struct FFSidebarPlaceRow: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    var isRemovable: Bool = false
    var isNetwork: Bool = false
    /// 形如「33.16 GB 可用，共 245.0 GB」；读不到容量时为空串。
    var capacityText: String = ""
    /// 已用比例 0…1，用于行内细容量条。
    var usedFraction: Double = 0
}

/// 标签行：7pt 色点 + 文字 + 右侧计数（**不再有实心彩底药丸**）。
struct FFSidebarTagRow: Identifiable, Equatable {
    let id: String
    let name: String
    /// 空串 = 无色标签（Finder「无」），画空心圆点。
    var colorHex: String = ""
    var count: Int = 0
    var isFiltered: Bool = false
}

/// 智能文件夹行。`isReadable == false` 时禁用且只能去 Finder 查看。
struct FFSidebarSmartFolderRow: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    var isLossless: Bool = true
    var isReadable: Bool = true
}

// MARK: - ViewModel

/// T09 · 侧栏数据快照。
///
/// **唯一真源仍是 AppKit 侧既有数据源**（`SidebarFavoritesStore` / `DeviceSidebarDataSource` /
/// `TagCatalog` / `SmartFolderService` / `FFDropStackStore`）——本模型只做「拷贝成值类型」的快照，
/// SwiftUI 读它渲染，AppKit 逻辑读原对象。任何一边写回都先经过原对象，再调 `apply(...)` 刷新。
///
/// 为什么不把数据源搬进来：侧栏的收藏拖排、失效校验、标签 xattr 写入、卷容量读取
/// 都有既有测试与既有调用方（MainWindowController 多处），搬家等于同时改 20 个入口。
/// 绞杀者的做法是「先换皮，再逐块换内脏」，这一轮只换皮。
final class FFSidebarViewModel: ObservableObject {
    @Published var favorites: [FFSidebarFavoriteRow] = []
    @Published var places: [FFSidebarPlaceRow] = []
    @Published var tags: [FFSidebarTagRow] = []
    @Published var smartFolders: [FFSidebarSmartFolderRow] = []
    /// Drop Stack 项数（0 = 空态虚线框）。
    @Published var dropStackCount: Int = 0
    /// Drop Stack 里前几项的显示名（最多 3 条，与旧实现一致）。
    @Published var dropStackNames: [String] = []
    /// 工具页是否占住了侧栏内容区（此时隐藏分区与暂存篮）。
    @Published var showsToolPage: Bool = false
    /// Q04：中转暂存篮插件是否启用。停用后整块暂存篮从侧栏消失（内容视口随之拉长）。
    @Published var dropStackPluginEnabled: Bool = true

    // MARK: - E04（2026-11-27）· 交互反馈状态

    /// 当前选中行对应的路径（收藏 / 位置 / 智能文件夹按路径匹配；标签按 tag id）。
    ///
    /// 为什么按路径而不是行 id：同一目录可能同时出现在「收藏」与「位置」两个分区，
    /// 按路径匹配才能两处同时高亮 —— 这恰好是 Finder 的行为。
    @Published var selectedPath: String? = nil
    /// 当前悬停行的 id（同一时刻只允许一行，避免整屏都在发亮）。
    @Published var hoveredRowID: String? = nil
    /// F04：按下但尚未松手的行（画按压底色；松手前拖出该行即取消）。
    @Published var pressedRowID: String? = nil
    /// F04：拖文件悬停的落点行（画 1.5pt 主色圆角高亮框）。
    @Published var dropTargetRowID: String? = nil
    /// H05：拖到收藏区**行与行之间**时的插入位置（0...count，画一条 2pt 插入线）。
    ///
    /// 旧实现只有「拖到行上」一种语义：想把新目录插到收藏第 3 位，只能先拖上去再加、
    /// 再用右键上移三次。这里把「行间」单独表达出来 —— 与 Finder 侧栏一致：
    /// 落在行上 = 移动/复制到该目录，落在行间 = 在该位置插入收藏。
    @Published var favoriteInsertionIndex: Int? = nil
    /// F04：内容滚动位移。放进 @Published 后 SwiftUI 自己刷新，
    /// 不再每帧替换整棵 rootView（旧实现 120Hz 触控板滚动生涩的根因）。
    @Published var scrollOffset: CGFloat = 0

    /// 逐字段比较后再写，避免 SwiftUI 每帧重绘（@Published 无条件触发 body 重算）。
    func apply(favorites newFavorites: [FFSidebarFavoriteRow],
               places newPlaces: [FFSidebarPlaceRow],
               tags newTags: [FFSidebarTagRow],
               smartFolders newSmartFolders: [FFSidebarSmartFolderRow],
               dropStackCount newCount: Int,
               dropStackNames newNames: [String],
               showsToolPage newShowsToolPage: Bool) {
        if favorites != newFavorites { favorites = newFavorites }
        if places != newPlaces { places = newPlaces }
        if tags != newTags { tags = newTags }
        if smartFolders != newSmartFolders { smartFolders = newSmartFolders }
        if dropStackCount != newCount { dropStackCount = newCount }
        if dropStackNames != newNames { dropStackNames = newNames }
        if showsToolPage != newShowsToolPage { showsToolPage = newShowsToolPage }
    }

    /// 写入选中（nil = 清空）。逐字段比较后再写，避免每帧重绘。
    func setSelectedPath(_ path: String?) {
        guard selectedPath != path else { return }
        selectedPath = path
    }

    /// N00（2026-12-02）：把「主窗焦点目录」映射成侧栏里真实存在的行路径。
    ///
    /// 为什么需要映射：主窗导航给的是任意目录（可能是收藏的子目录、也可能完全不在侧栏里）。
    /// 旧实现只有「点侧栏」单向写入，切卡/导航从不回写，于是切到右卡（桌面）时
    /// 侧栏仍高亮上一张卡的目录 —— 真机上是明确的错位。
    /// 这里只认「收藏 / 位置 / 智能文件夹」三类行，且按 standardized 路径比对：
    /// 焦点目录不在侧栏任何一行时返回 nil，把高亮全部清掉（而不是硬塞一个不存在的行）。
    func resolvedSelection(for path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        if let row = favorites.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == target }) {
            return row.path
        }
        if let row = places.first(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == target }) {
            return row.path
        }
        if let row = smartFolders.first(where: { $0.url.standardizedFileURL.path == target }) {
            return row.url.path
        }
        return nil
    }

    /// 写入悬停行。
    func setHoveredRow(_ id: String?) {
        guard hoveredRowID != id else { return }
        hoveredRowID = id
    }

    /// F04：写入按下行（nil = 松手/取消）。
    func setPressedRow(_ id: String?) {
        guard pressedRowID != id else { return }
        pressedRowID = id
    }

    /// F04：写入拖放落点行（nil = 离开）。
    func setDropTargetRow(_ id: String?) {
        guard dropTargetRowID != id else { return }
        dropTargetRowID = id
    }

    /// H05：写入收藏区行间插入位置（nil = 当前不在插入带内）。
    func setFavoriteInsertionIndex(_ index: Int?) {
        guard favoriteInsertionIndex != index else { return }
        favoriteInsertionIndex = index
    }

    /// F04：写入滚动位移（夹紧由调用方负责）。
    func setScrollOffset(_ value: CGFloat) {
        guard abs(scrollOffset - value) > 0.01 else { return }
        scrollOffset = value
    }

    /// E04：分区标题右侧 + 新建钮的两个出口（由 SidebarView 接到既有新建流程）。
    ///
    /// 用普通闭包而不是发布属性：它是动作、不是状态，放进 `@Published`
    /// 会让每次重绘都多触发一次 body 重算。
    var onAddTag: (() -> Void)?
    var onAddSmartFolder: (() -> Void)?

    /// 行数快照：几何计算与命中层读它，两处必须一致。
    var counts: (favorites: Int, places: Int, tags: Int, smartFolders: Int) {
        (favorites.count, places.count, tags.count, smartFolders.count)
    }
}