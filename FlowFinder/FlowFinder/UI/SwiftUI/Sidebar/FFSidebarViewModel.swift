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
    /// 物理可移除介质（U 盘 / SD 卡等）；外接 SSD 常为 false，需同时看 isEjectable。
    var isRemovable: Bool = false
    var isNetwork: Bool = false
    /// 可安全弹出（外接可弹出卷 / 网络卷，且非内置、非系统根卷）。
    var isEjectable: Bool = false
    /// 形如「33.16 GB 可用，共 245.0 GB」；读不到容量时为空串。
    var capacityText: String = ""
    /// 已用比例 0…1，用于行内细容量条。
    var usedFraction: Double = 0

    /// 行尾是否显示「安全推出」钮：可移除 或 可弹出，且绝不能是系统根卷 /。
    var canEject: Bool {
        path != "/" && (isRemovable || isEjectable)
    }

    /// 从设备真源拷贝出侧栏行（DeviceItem.isEjectable 对雷电/外接 SSD 才为真；
    /// 内置卷或根卷永远不可推出，网络卷沿用既有可推出语义）。
    static func make(device: DeviceItem, capacityText: String, usedFraction: Double) -> FFSidebarPlaceRow {
        let ejectable = (device.isEjectable || device.isNetwork)
            && !device.isInternal && !device.isRootVolume
        return FFSidebarPlaceRow(id: device.path,
                                 name: device.name,
                                 path: device.path,
                                 isRemovable: device.isRemovable,
                                 isNetwork: device.isNetwork,
                                 isEjectable: ejectable,
                                 capacityText: capacityText,
                                 usedFraction: usedFraction)
    }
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
    weak var basketAnchor: FFSidebarHostingView?
    @Published var basketExpanded = false
    var basketHeight: CGFloat?
    var onBasketResize: ((CGFloat?) -> Void)?
    var dropStackMissingPaths: Set<String> = []
    /// Drop Stack 项数（0 = 空态虚线框）。
    @Published var dropStackCount: Int = 0
    /// Drop Stack 里所有暂存项的显示名。
    @Published var dropStackNames: [String] = []
    /// Drop Stack 里所有暂存项的完整路径（与 dropStackNames 严格等长对齐，供缩略图与拖出使用）。
    @Published var dropStackPaths: [String] = []
    /// 浮层按条目 ID 取行状态，不能用重名文件或旧行号代替原件。
    @Published var dropStackItems: [FFDropStackItem] = []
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
    /// 当前悬停的分区标题 id（由宿主 mouseMoved 基于 sectionHeaderFrames 驱动，确保稳定触发）。
    @Published var hoveredSectionID: String? = nil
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
    /// Plan 10C-R3 · D1：宿主高度（AppKit 左下原点 → SwiftUI 左上原点的翻转基准）。
    ///
    /// 旧实现把它当作 FFSidebarSwiftUIView 的构造入参，于是每次 layout() 都要重灌
    /// 一整棵 rootView 才能把新高度送进去 —— 那正是崩溃栈里的根因。
    /// 现在它只是模型上的一个可观察值：宿主写一次、视图自己重读。
    @Published var hostHeight: CGFloat = 0
    /// Plan 10C-R3 · D1：侧栏几何快照（绘制与命中层共用的唯一真源）。
    ///
    /// 与 hostHeight 同理：从构造入参降级为可观察状态，recomputeLayout() 只写这里，
    /// 绝不再替换 NSHostingView.rootView。
    @Published var layout = FFSidebarLayout()
    /// 窗口是否处于激活/焦点态（失活时侧边栏强调色与彩色元素去色，对齐原生 Finder）。
    @Published var isWindowActive: Bool = true

    /// 逐字段比较后再写，避免 SwiftUI 每帧重绘（@Published 无条件触发 body 重算）。
    func apply(favorites newFavorites: [FFSidebarFavoriteRow],
               places newPlaces: [FFSidebarPlaceRow],
               tags newTags: [FFSidebarTagRow],
               smartFolders newSmartFolders: [FFSidebarSmartFolderRow],
               dropStackCount newCount: Int,
               dropStackNames newNames: [String],
               dropStackPaths newPaths: [String] = [],
               showsToolPage newShowsToolPage: Bool) {
        if favorites != newFavorites { favorites = newFavorites }
        if places != newPlaces { places = newPlaces }
        if tags != newTags { tags = newTags }
        if smartFolders != newSmartFolders { smartFolders = newSmartFolders }
        if (newCount == 0 || newShowsToolPage) && basketExpanded { basketExpanded = false }
        if dropStackCount != newCount { dropStackCount = newCount }
        if dropStackNames != newNames { dropStackNames = newNames }
        if dropStackPaths != newPaths { dropStackPaths = newPaths }
        if dropStackItems.count != newNames.count
            || (!newPaths.isEmpty && dropStackItems.map(\.path) != newPaths) {
            dropStackItems = newNames.enumerated().map { index, name in
                let path = newPaths.indices.contains(index) ? newPaths[index] : name
                return FFDropStackItem(path: path, isMissing: dropStackMissingPaths.contains(path))
            }
        }
        if showsToolPage != newShowsToolPage { showsToolPage = newShowsToolPage }
    }

    /// 写入选中（nil = 清空）。逐字段比较后再写，避免每帧重绘。
    func setSelectedPath(_ path: String?) {
        guard selectedPath != path else { return }
        selectedPath = path
    }

    /// 批次 4（2026-12-18）：侧栏图标异步就绪的行刷新信号。
    ///
    /// SwiftUI 不会因为 ThumbnailManager 的静态缓存变了就重绘某一行，
    /// 所以外接盘 / 自定义文件夹的图标会永远停在占位符号上。
    /// 把已就绪路径记进 @Published 集合，发布即触发依赖它的行重算。
    @Published private(set) var iconReadyPaths: Set<String> = []

    func markIconReady(path: String) {
        guard !path.isEmpty, !iconReadyPaths.contains(path) else { return }
        iconReadyPaths.insert(path)
    }

    /// 该路径图标是否已异步就绪（视图据此决定是否仍走占位分支）。
    func isIconReady(path: String) -> Bool { iconReadyPaths.contains(path) }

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

    /// 写入悬停分区标题 id。
    func setHoveredSection(_ id: String?) {
        guard hoveredSectionID != id else { return }
        hoveredSectionID = id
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

    /// Plan 10C-R3 · D1：写入宿主高度（等值守卫 —— 无变化的 layout 不得触发重绘）。
    func setHostHeight(_ value: CGFloat) {
        guard abs(hostHeight - value) > 0.01 else { return }
        hostHeight = value
    }

    /// Plan 10C-R3 · D1：写入几何快照（FFSidebarLayout 是 Equatable，逐字段比较后再写）。
    func setLayout(_ next: FFSidebarLayout) {
        guard layout != next else { return }
        layout = next
    }

    /// 写入窗口激活态（等值守卫，避免重复重绘）。
    func setWindowActive(_ active: Bool) {
        guard isWindowActive != active else { return }
        isWindowActive = active
    }

    /// E04：分区标题右侧 + 新建钮的两个出口（由 SidebarView 接到既有新建流程）。
    ///
    /// 用普通闭包而不是发布属性：它是动作、不是状态，放进 `@Published`
    /// 会让每次重绘都多触发一次 body 重算。
    var onAddTag: (() -> Void)?
    var onAddSmartFolder: (() -> Void)?
    /// **W7-6**：右键「自定义侧边栏分区…」出口（打开设置卡对应分组）。
    var onCustomizeSidebarSections: (() -> Void)?
    /// **W7-6**：外置卷「安全推出」出口（真实 `unmountAndEjectDevice` 在宿主做）。
    var onEjectVolume: ((String) -> Void)?
    /// **W7-6**：位置分区尾「+」→ 打开连接服务器对话框。
    var onAddServer: (() -> Void)?
    /// 侧栏内原位切换暂存篮。
    var onToggleBasket: (() -> Void)?
    /// **W7-7**：浮层内三条批量动作 + 两条单行动作（外壳接 `FFDropStackStore`）。
    var onDropStackArchive: (() -> Void)?
    var onDropStackMoveAll: (() -> Void)?
    var onDropStackClear: (() -> Void)?
    var onDropStackMoveOne: ((String) -> Void)?
    var onDropStackRemove: ((UUID) -> Void)?
    /// 04-3：分节目标选择器回调（全部移动到指定目录 / 单项移动到指定目录 / 拖出完成自动移出）。
    var onDropStackMoveAllTo: ((String) -> Void)?
    var onDropStackMoveOneTo: ((String, String) -> Void)?
    var dropStackDragURL: ((UUID) -> URL?)?
    var onDropStackDragCompleted: ((UUID, NSDragOperation) -> Void)?
    /// **W7-6**：`⌘+单击` / 中键 → 在当前窗口新开一张目录卡。
    var onOpenInNewCard: ((String) -> Void)?
    /// **W7-6**：`⌘+单击` 的新窗口变体（右键菜单「在新窗口打开」）。
    var onOpenInNewWindow: ((String) -> Void)?
    /// **W7-6**：行右键「显示简介」。
    var onShowInfo: ((String) -> Void)?
    /// **W7-6**：行右键「从个人收藏移除」。
    var onRemoveFavorite: ((String) -> Void)?

    /// 行数快照：几何计算与命中层读它，两处必须一致。
    /// **W7-7**：暂存篮主文案 —— 1 项时直接显示文件名，多项时「首项名 等 N 个项目」。
    var dropStackPrimaryText: String {
        let names = dropStackNames
        guard let first = names.first else { return "暂存篮为空" }
        return names.count == 1 ? first : "\(first) 等 \(names.count) 个项目"
    }

    /// **W7-7**：失效项数量（灰显角标用）。
    var dropStackMissingCount: Int { dropStackItems.filter(\.isMissing).count }

    /// **W7-6**：iCloud 云盘路径（存在才算一个位置项）。
    ///
    /// 直接查文件系统而不是问 `NSFileManager.url(forUbiquityContainerIdentifier:)`：
    /// 后者在未启用 iCloud 的机器上会返回 nil 且**首次调用会阻塞**（要初始化 ubiquity 容器）。
    static let iCloudDrivePath: String? = {
        let home = NSHomeDirectory()
        let path = home + "/Library/Mobile Documents/com~apple~CloudDocs"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
              isDir.boolValue else { return nil }
        return path
    }()

    var counts: (favorites: Int, places: Int, tags: Int, smartFolders: Int) {
        (favorites.count, places.count, tags.count, smartFolders.count)
    }
}
