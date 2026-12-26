import Cocoa
import Defaults
import ImageIO
import SwiftUI

// MARK: - Sidebar Notifications


// MARK: - 侧边栏布局度量（v0.8.0 P1）

/// 侧边栏行高度量：outline 行高、内容高度计算与测试共用，避免魔法数字分叉
enum SidebarMetrics {

    /// 2026-10-20 #6：侧栏行图标 18pt（原 20pt），与 13pt 文字的视觉重心更配
    /// R1/T7：14pt（收紧视觉重量，但真机对比发现标准位置图标显得比文件夹小一圈）。
    /// 2026-11-26：14 -> 16（与 macOS 访达侧栏一致）。配合 FFIconInk 的墨迹归一化，
    /// 「桌面/文稿/下载/应用程序」与普通蓝色文件夹在同一槽位里视觉大小齐平。
    static let rowIconSize: CGFloat = 16
    /// 分区标题行（访达 group row：11pt 灰色小字）
    static let sectionHeaderHeight: CGFloat = 22
    /// 收藏项行高（v0.8.1 Task 3.1：30 → 28，与访达侧栏密度对齐）
    static let rowHeight: CGFloat = 28
    /// 位置行：名称 + 容量文字 + 2pt 容量条（确认稿侧栏）。
    static let deviceRowHeight: CGFloat = 44
    /// 空态引导行
    static let emptyHintHeight: CGFloat = 26
}

// MARK: - 侧边栏分区节点（v0.8.0 P1）

/// outline 分区节点（group row）
///
/// P1 只有「个人收藏」一个分区；P2 标签并入后在此枚举增加 `.tags`，
/// 数据结构无需再改（设计稿 §3 单一 outline 分区模型）。
enum SidebarSectionKind {
    case favorites
    case places
    case tags
    case smartFolders

    var title: String {
        switch self {
        case .favorites: return "个人收藏"
        case .places: return "位置"
        case .tags: return "标签"
        case .smartFolders: return "智能文件夹"
        }
    }
}

/// 分区标题节点（NSOutlineView 的 group item，需为引用类型以便展开态稳定）
final class SidebarSectionNode: NSObject {
    let kind: SidebarSectionKind

    init(kind: SidebarSectionKind) {
        self.kind = kind
    }
}

/// 空态引导行（访达同款：分区下显示一行次要文字，不参与选中/拖拽）
final class SidebarEmptyHintNode: NSObject {
    let text: String

    init(text: String) {
        self.text = text
    }
}

// MARK: - DeviceExtendedInfo (设备扩展信息，用于悬停气泡)

/// 设备扩展信息：存储文件系统类型、挂载点等，供 tooltip 显示
/// 任务 F10-3: 改为 internal 可见性，供 MainWindowController 设备浮层复用（v0.6.6）
struct DeviceExtendedInfo {
    let fileSystemType: String
    let mountPoint: String
    let totalSize: UInt64
    let freeSize: UInt64
}

// MARK: - FFFNoDisclosureOutlineView

/// 隐藏系统 disclosure triangle 的 NSOutlineView 子类
/// 任务修复：收藏夹折叠箭头必须完全隐藏（问题1）
/// 系统 NSOutlineView 会自动绘制展开三角形（disclosure triangle），
/// 仅隐藏 cell 内部自定义 imageView 无效，需重写 frameOfOutlineCell 返回零矩形，
/// 使系统在布局时不为 disclosure triangle 分配空间，从而完全不绘制。
private class FFFNoDisclosureOutlineView: NSOutlineView {
    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        return .zero  // 返回零矩形，系统不绘制展开三角形
    }
    // 恢复 canBecomeKeyView=true：使 outlineView 能成为 key view，
    // NSTableRowView 选中绘制走标准强调蓝色（而非 de-emphasized 灰色），
    // 解决"高亮未完全包裹内容/颜色过淡"问题。焦点环由 focusRingType=.none 抑制。
    override var canBecomeKeyView: Bool {
        return true
    }
    // 消除 cell 左侧额外偏移，使图标最左边缘与标题文字最左边缘对齐
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        // NSOutlineView 默认在第一列左侧有约 6-8pt 偏移（即使 indentationPerLevel=0）
        // 将 cell frame 的 origin.x 移到最左边缘，宽度补偿
        if column == 0 {
            let offsetX = frame.origin.x
            frame.origin.x = 0
            frame.size.width += offsetX
        }
        return frame
    }

    // MARK: - v0.8.0 P1：滚动容器内的自适应高度

    /// 内容高度由数据源写入。
    ///
    /// 分区模型下行高混合（标题 22 / 空态 26 / 收藏 28），不能用 numberOfRows × rowHeight；
    /// 用 intrinsicContentSize 而非 NSLayoutConstraint 定高——outline 位于滚动文档内，
    /// 高度由内容驱动，不再与兄弟视图的定高约束互相钳制（v0.7.x 定高冲突的结构性根因）。
    var explicitContentHeight: CGFloat = 0 {
        didSet {
            guard abs(oldValue - explicitContentHeight) > 0.5 else { return }
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: explicitContentHeight)
    }

    /// Enter 激活选中行（导航到收藏目录）
    var onActivateRow: (() -> Void)?

    /// 已选中行再次单击（Finder 语义）：当前路径在其子目录时，复点仍应回到收藏根。
    /// 导航目前只挂在 selection change 上，选中行不变时不会触发，需在这里补一次。
    var onReselectRow: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        let wasSelected = row >= 0 && row == selectedRow
        super.mouseDown(with: event)
        guard wasSelected, row >= 0, event.clickCount == 1,
              let window else { return }
        // 拖动收藏重排也会从已选中行按下：位移超过 3pt 视为拖拽，不导航。
        let end = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard hypot(end.x - point.x, end.y - point.y) <= 3 else { return }
        onReselectRow?()
    }

    override func keyDown(with event: NSEvent) {
        // Enter 自带 .numericPad 标志，不能用 modifiers.isEmpty 判定
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn,
           !event.modifierFlags.contains(.command),
           !event.modifierFlags.contains(.option),
           !event.modifierFlags.contains(.control) {
            onActivateRow?()
            return
        }
        super.keyDown(with: event)
    }

    /// 侧边栏整体滚动：outline 本身不带滚动条，滚轮必须转交外层 NSScrollView，
    /// 否则光标停在收藏列表上时侧边栏不滚动（P1 验收标准 1）
    override func scrollWheel(with event: NSEvent) {
        if let outer = enclosingScrollView {
            outer.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

// MARK: - FFSidebarRowView（自绘选中高亮）

/// 自定义行视图：自绘选中高亮，精确覆盖行内容区域（图标+文字）。
/// 系统 NSTableRowView 的选中绘制与 cell 内容存在偏移，导致"高亮未完全包裹内容"。
/// 此子类在 drawSelection 中用强调色绘制覆盖整行内容区域的圆角矩形，
/// 高亮范围与内容精确对齐；行间无缝隙（intercellSpacing 由 makeOutlineView 设为 0）。
private class FFSidebarRowView: NSTableRowView, FFRegionAware {

    /// 侧栏行属于面板区：点击照常进入对应位置，不触发拖窗口
    var ffRegion: FFRegion { .panel }
    /// 高亮左右内边距（覆盖 cell 内容：图标左缘 x=0 到文字右缘）
    private let highlightInsetH: CGFloat = 3
    override func drawSelection(in dirtyRect: NSRect) {
        guard isSelected else { return }
        // B2 §3.2：玻璃胶囊——左右 3pt 内缩、整行高度、半圆端。
        let highlightRect = NSRect(
            x: bounds.minX + highlightInsetH,
            y: bounds.minY,
            width: bounds.width - highlightInsetH * 2,
            height: bounds.height
        )
        let radius = FFMainWindowMetrics.sidebarCapsuleRadius(forRowHeight: bounds.height)
        let path = FFContinuousCornerPath.bezierPath(in: highlightRect, cornerRadius: radius)
        let emphasized = isEmphasized
        let fill = emphasized
            ? FFAccent.current.withAlphaComponent(0.22)
            : NSColor.unemphasizedSelectedContentBackgroundColor.withAlphaComponent(0.55)
        fill.setFill()
        path.fill()
        let border = (emphasized ? NSColor.white : NSColor.labelColor).withAlphaComponent(emphasized ? 0.28 : 0.10)
        border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// 智能文件夹行按钮：NSButton 没有 `representedObject`，用子类携带 `.savedSearch` 的 URL。
private final class FFSmartFolderRowButton: NSButton {
    var folderURL: URL?
}

// MARK: - SidebarView

class SidebarView: NSView, FFRegionAware {

    /// §5.17 数据流第二批：selector 式通知观察 token（deinit 自动清理）
    var noteTokens: [FFNoteSelectorToken] = []

    /// NSWorkspace 的挂载/卸载通知注册在它自己的 notificationCenter 上，
    /// 走 block 式观察，token 类型与上面的 selector 式不同（Issue #3 关联修复）。
    private var workspaceNoteTokens: [FFNoteToken] = []

    /// 侧栏默认属于窗口区：空白处按住可拖动窗口。
    /// 侧栏内的行（收藏 / 位置 / 标签）另行声明为面板区，点击照常响应。
    var ffRegion: FFRegion { .window }

    /// 2026-10-20 #1：侧栏空白是窗口拖动区（唯一的显式放行处，SPEC §1.5）。
    ///
    /// 2026-10-20 #3 收拢：窗口拖动统一由窗口级 `FFPaneDragController` 接管
    /// （它按决策表判定区域 → 意图）。这里不再自己起拖动循环，
    /// 否则会出现两套窗口拖动机制并存、行为不一致。
    /// 本视图只负责声明区域（.window），拖动由控制器执行。
    /// 任务 R3: 侧边栏顶部应用名称 + 版本号（红绿灯下方，2026-10-18 移除图标）
    private var brandView: NSView!
    /// 2026-10-18 #7：应用名称改渐变绘制（取色自应用图标）
    private var appNameView: FFGradientLabelView!
    /// 2026-10-21：主题/单双栏/侧栏开关在窗口级全局顶栏；工具入口回到品牌旁（R19-2 D-02）。
    /// 由 MainWindowController 注入：每次打开工具页时构建最新活动面板上下文。
    var toolContextProvider: (() -> FFToolContext?)?

    /// 品牌旁的「工具」胶囊：2026-10-24 起入口迁到底栏右侧圆钮，不再加入视图层级。
    private var toolPill: FFPillButton!
    /// 工具页只替换侧栏内容，收藏/位置/标签原样保留（返回时恢复滚动位置）
    private var toolPageView: SidebarToolPageView?
    private(set) var isToolPageShown = false

    var toolPageForTesting: SidebarToolPageView? { toolPageView }
    var sidebarContentVisibleForTesting: Bool { sidebarHost?.isHidden == false }
    /// 批次 1 B1-10：工具页显示状态变化时重建窗口 keyViewLoop
    var onToolPageVisibilityChanged: (() -> Void)?
    var toolPillFocusView: NSView { toolPill }
    /// 侧栏收藏列表：批次 4 接入窗口 keyViewLoop（侧栏 → 左栏 → 右栏）
    var sidebarFocusableView: NSView { favoritesOutlineView }
    /// B3 SF-2：智能文件夹行（不含标题与空态提示），供测试断言重建结果
    var smartFolderRowsForTesting: [NSButton] {
        smartFoldersStack.arrangedSubviews.compactMap { $0 as? NSButton }
    }
    /// B3 SF-2：空态提示「暂无智能文件夹」，供测试断言
    var smartFolderEmptyStateForTesting: NSTextField? {
        smartFoldersStack.arrangedSubviews.compactMap { $0 as? NSTextField }.first
    }
    /// B3 I2：某智能文件夹行的右键菜单（断言「编辑条件…」的可用性/提示）
    func smartFolderMenuForTesting(_ url: URL) -> NSMenu? {
        smartFolderRowsForTesting.first { row in
            (row as? FFSmartFolderRowButton)?.folderURL?.standardizedFileURL == url.standardizedFileURL
        }?.menu
    }

    /// v0.8.0 P1: 侧边栏滚动容器——品牌区与底部工具行固定，中间内容整体滚动
    /// （访达同构：工具栏与底部不动，中间滚动；收藏 20+ 项不再溢出重叠）
    private var sidebarScrollView: NSScrollView!
    /// 滚动内容栈（收藏分区 + 标签分区）
    private var scrollContentStack: NSStackView!
    /// 标签分区标题行（标题 + "+" 按钮）；P2 标签并入 outline 后整体移除
    private var tagsHeaderView: NSView!
    /// B3 SF-2：智能文件夹分区（`~/Library/Saved Searches` 里的 `.savedSearch`）
    private var smartFoldersSectionView: NSStackView!
    /// **T09（2026-11-27）**：SwiftUI 侧栏（悬浮玻璃卡）——绞杀者薄壳的「皮」。
    /// 旧的 AppKit 视图全部保留在树里（数据源、拖排、右键菜单、失效校验都还靠它们），
    /// 但不再显示；点击由宿主按 `FFSidebarLayout` 转成与旧实现完全相同的回调/通知。
    private let sidebarModel = FFSidebarViewModel()
    /// 标签计数快照（key = 标签名，与旧 `TagFlowView.updateCounts` 同口径）。
    private var tagCounts: [String: Int] = [:]
    /// 当前高亮的标签 id（来自活动面板 tagFilters）。
    private var highlightedTagIds: Set<String> = []
    private var sidebarHost: FFSidebarHostingView?
    /// 暂存篮玻璃浮层面板（点击侧栏底部暂存篮卡片展开/收起）。
    private var dropStackPopover: FFGlassPopoverPanel?
    /// v0.8.1 Task 3.1：底部 Drop Stack 暂存篮（设计系统 .drop-stack-box）。
    private(set) var dropStackView: FFDropStackView!
    /// 智能文件夹行容器（标题下方，随 `.smartFoldersDidChange` 重建）
    private let smartFoldersStack = NSStackView()
    /// B3 SF-2：智能文件夹服务。默认 `.shared`；测试经 `init(frame:smartFolderService:)`
    /// 注入临时目录服务，不读写真实的 `~/Library/Saved Searches`。
    let smartFolderService: SmartFolderService

    private var favoritesOutlineView: FFFNoDisclosureOutlineView!
    /// 任务 F10-5: 标签视图（垂直纵向排列：圆点 + 完整标签名，每行一个）（v0.6.6）
    private var tagFlowView: TagFlowView!
    private var tagsTitleLabel: NSTextField!
    /// 标签标题旁"+"按钮
    private var tagsAddButton: NSButton!
    /// 2026-10-18 #4：位置分区（设备从窗口左下角浮层迁回侧栏，排在标签上方）
    private let placesDataSource = DeviceSidebarDataSource()
    /// 位置分区容器（标题 + 设备行）
    private var placesSectionView: NSStackView!
    /// 设备行纵向 stack
    private var placesRowsStack: NSStackView!
    /// 位置分区标题行
    private var placesHeaderView: NSView!
    /// v0.8.0 P1: 收藏数据层（顺序 / 失效状态 / 持久化）
    private let favoritesStore = SidebarFavoritesStore()
    private lazy var favoritesDataSource = FavoritesSidebarDataSource(store: favoritesStore)
    private let tagsDataSource = TagsSidebarDataSource()

    override init(frame frameRect: NSRect) {
        smartFolderService = .shared
        super.init(frame: frameRect)
        setupUI()
    }

    /// B3 SF-2 测试入口：注入 temp-backed service，避免读取真实 Saved Searches。
    init(frame frameRect: NSRect, smartFolderService: SmartFolderService) {
        self.smartFolderService = smartFolderService
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        smartFolderService = .shared
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        // 透明背景，依赖 MainWindowController 的窗口级液态玻璃（NSGlassEffectView / NSVisualEffectView 回退）
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // 任务 R3: 侧边栏顶部应用名称 + 版本号（红绿灯下方）
        // 2026-10-18 #7：名称改蓝紫渐变（取色自应用图标），整体下移离开红绿灯，
        // 版本号缩小到 10pt，设置与工具按钮从底部工具行移到名称后方（同一行）。
        // Step 5（P1）：侧栏改为悬浮卡片后，顶部那块紫色大号「FlowFinder」
        // 与卡片圆角、红色交通灯一起挤在左上角，是整窗最重的视觉噪音。
        // 产品名在窗口标题栏和「关于」页各有一份，侧栏这一份删除；
        // 品牌视图保留为 12pt 的空呼吸带（滚动区仍以它为锚点，避免改约束）。
        brandView = NSView()
        brandView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(brandView)

        appNameView = FFGradientLabelView(text: "FlowFinder", font: FFDesign.Text.xl)
        appNameView.isHidden = true
        brandView.addSubview(appNameView)

        // 2026-10-19 #7：设置入口不在名称旁——点击名称/版本直达设置里的「关于」分区。
        // 点击名称区域弹出设置（范围只限名称/版本）
        let brandClick = NSClickGestureRecognizer(target: self, action: #selector(openSettings))
        appNameView.addGestureRecognizer(brandClick)

        // 2026-10-24：工具入口迁到底栏右侧圆钮；pill 保留对象仅供旧测试直接调用 onClick，不再显示
        toolPill = FFPillButton(title: "工具", icon: .wrench, height: 24)
        toolPill.onClick = { [weak self] in self?.toggleToolPage() }
        toolPill.setAccessibilityLabel("工具")
        toolPill.isHidden = true

        NSLayoutConstraint.activate([
            brandView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            brandView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            brandView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            brandView.heightAnchor.constraint(equalToConstant: 12),

            appNameView.leadingAnchor.constraint(equalTo: brandView.leadingAnchor),
            appNameView.topAnchor.constraint(equalTo: brandView.topAnchor, constant: 2),

            // 侧栏拖窄时名称不得溢出品牌区（渐变文字按此宽度做尾部省略）
            appNameView.trailingAnchor.constraint(lessThanOrEqualTo: brandView.trailingAnchor),        ])

        // v0.8.0 P1：「个人收藏」标题改为 outline 分区标题行（group row），不再用外置 label。
        // 2026-10-18 #4/#5：位置与标签也用同一套分区标题视图——同字号、同缩进、同行高，
        // 三个栏目标题因此严格对齐（此前标签标题比收藏标题少 6pt 缩进）。
        tagsAddButton = NSButton()
        tagsAddButton.bezelStyle = .inline
        tagsAddButton.image = FFChromeIcon.image(.plus, size: 11)
        tagsAddButton.imagePosition = .imageOnly
        tagsAddButton.toolTip = "新建标签"
        tagsAddButton.setAccessibilityLabel("新建标签")
        tagsAddButton.isBordered = false
        tagsAddButton.contentTintColor = NSColor.secondaryLabelColor
        tagsAddButton.target = self
        tagsAddButton.action = #selector(showCreateTagDialog)
        tagsAddButton.translatesAutoresizingMaskIntoConstraints = false

        placesHeaderView = makeSidebarSectionHeader(SidebarSectionKind.places.title)
        tagsHeaderView = makeSidebarSectionHeader(SidebarSectionKind.tags.title, accessory: tagsAddButton)
        tagsTitleLabel = tagsHeaderView.subviews.compactMap { $0 as? NSTextField }.first

        // B3 SF-2：智能文件夹分区。`+` 只发 `.createSmartFolderRequested`（编辑器由 Task 3 接管），
        // 行点击只发 `.openSmartFolderRequested`（结果页由 Task 4 接管）。
        noteTokens.append(ffObserveSelector(.smartFoldersDidChange, selector: #selector(handleSmartFoldersDidChange(_:))))
        // Plan 10B-Fix · T4：磁盘快照更新 → 卷容量行即时重读（与底坞同源同步）。
        noteTokens.append(ffObserveSelector(FFDiskSpaceProvider.didUpdateNotification,
                                            selector: #selector(handleDiskSpaceSnapshotUpdated(_:))))
        // Q04：内置插件开关 —— 中转暂存篮停用后整块从侧栏消失，内容视口随之拉长。
        noteTokens.append(ffObserveSelector(.ffPluginsDidChange, selector: #selector(handlePluginsDidChange(_:))))
        // 04-3：暂存篮跨窗口 + 菜单栏浮窗 1:1 实时同步。
        noteTokens.append(ffObserveSelector(FFDropStackStore.didChangeNotification, selector: #selector(handleDropStackStoreDidChange(_:))))
        sidebarModel.dropStackPluginEnabled = FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.dropStackID)
        smartFoldersSectionView = makeSmartFoldersSection()

        // 位置分区：标题 + 设备行（设备数据由 DeviceSidebarDataSource 后台加载）
        placesRowsStack = NSStackView()
        placesRowsStack.orientation = .vertical
        placesRowsStack.alignment = .leading
        placesRowsStack.spacing = 0
        placesRowsStack.translatesAutoresizingMaskIntoConstraints = false

        placesSectionView = NSStackView(views: [placesHeaderView, placesRowsStack])
        placesSectionView.orientation = .vertical
        placesSectionView.alignment = .leading
        placesSectionView.spacing = 0
        placesSectionView.translatesAutoresizingMaskIntoConstraints = false

        // 侧栏底部不再有悬浮按钮排：主题/面板模式/显隐三个开关都在顶部控制行，
        // 设置入口在程序名称（点击直达设置里的「关于」分区）。

        // v0.8.0 P1: 收藏分区——单一 outline 的分区模型（「个人收藏」group row + 收藏项）
        favoritesOutlineView = makeOutlineView()
        favoritesOutlineView.dataSource = favoritesDataSource
        favoritesOutlineView.delegate = favoritesDataSource
        // 拖拽类型：外部文件夹（添加收藏）+ 内部重排（自定义粘贴板类型）
        favoritesOutlineView.registerForDraggedTypes([.fileURL, FavoritesSidebarDataSource.dragType])
        // 内部拖拽仅允许移动语义（重排），不对外导出文件副本
        favoritesOutlineView.setDraggingSourceOperationMask(.move, forLocal: true)
        favoritesOutlineView.setDraggingSourceOperationMask([], forLocal: false)
        favoritesOutlineView.onActivateRow = { [weak self] in
            self?.navigateToSelectedFavorite()
        }
        favoritesOutlineView.onReselectRow = { [weak self] in
            self?.navigateToSelectedFavorite()
        }
        // 右键菜单（多窗口/失效态均在 menuNeedsUpdate 中动态生成）
        let favoritesMenu = NSMenu()
        favoritesMenu.delegate = self
        favoritesOutlineView.menu = favoritesMenu

        // 任务 F10-5: 标签区域 - 垂直纵向排列（圆点 + 完整标签名，每行一个）（v0.6.6）
        tagFlowView = TagFlowView()
        tagFlowView.translatesAutoresizingMaskIntoConstraints = false
        tagFlowView.onAddTagTapped = { [weak self] in
            self?.showCreateTagDialog()
        }
        tagFlowView.onTagDeleted = { [weak self] tagId in
            self?.handleTagDeletion(tagId: tagId)
        }
        tagFlowView.onTagColorChanged = { [weak self] tagId, hex in
            guard let self else { return }
            self.tagsDataSource.updateColor(id: tagId, hex: hex)
            self.tagFlowView.updateTags(self.tagsDataSource.allTags())
            NotificationCenter.default.post(name: .sidebarTagsDidRefresh, object: nil)
        }
        // 任务 F11-8: 标签点击 -> 发送通知，由 MainWindowController 设置当前活动面板的 tagFilter（问题3）
        // Wave2 P0-4（多窗口）：object 携带本侧边栏实例身份，接收方据此过滤本窗口通知
        tagFlowView.onTagSelected = { [weak self] tag, additive in
            guard let self = self else { return }
            NotificationCenter.default.post(name: .sidebarDidSelectTag,
                                            object: self,
                                            userInfo: ["tag": tag, "additive": additive])
        }

        // 任务 F11-8: 监听面板标签筛选变化，更新标签行高亮（当前筛选的标签高亮显示）
        noteTokens.append(ffObserveSelector(.paneTagFilterChanged, selector: #selector(handlePaneTagFilterChanged(_:))))

        // 任务 F10-3: 设备区域相关视图（deviceHeaderView/deviceScrollView/deviceOutlineView）
        // 已迁移至 MainWindowController 的 createDevicePanel 浮层，此处不再创建

        // A1: 收藏变化（增删/外部拖入/内部重排）后重建 outline
        favoritesDataSource.onFavoritesChanged = { [weak self] in
            self?.reloadFavorites()
        }

        // 初始化标签数据
        tagFlowView.updateTags(tagsDataSource.allTags())

        // v0.8.1 Task 3.1：Drop Stack 暂存篮钉在侧栏底部（设计系统「margin-top:auto」同款位置），
        // 不随滚动区走——拖入目标必须永远在同一处，滚走就找不到落点了。
        dropStackView = FFDropStackView()
        dropStackView.onRequestFlush = { [weak self] in
            NotificationCenter.default.post(name: .dropStackRequestFlush, object: self?.dropStackView)
        }
        dropStackView.onRequestClear = { [weak self] in
            self?.dropStackView.store.clear()
            self?.dropStackView.refresh()
        }
        dropStackView.onRequestZip = { [weak self] in
            NotificationCenter.default.post(name: .dropStackRequestZip, object: self?.dropStackView)
        }
        addSubview(dropStackView)

        // v0.8.0 P1: 品牌区与底部工具行固定，中间内容整体滚动
        sidebarScrollView = makeSidebarScrollView()
        sidebarScrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(sidebarScrollView)

        scrollContentStack = NSStackView(views: [favoritesOutlineView, placesSectionView, tagsHeaderView,
                                                tagFlowView, smartFoldersSectionView])
        scrollContentStack.orientation = .vertical
        scrollContentStack.alignment = .leading
        scrollContentStack.distribution = .fill
        scrollContentStack.spacing = 0
        scrollContentStack.translatesAutoresizingMaskIntoConstraints = false
        // 分区之间留 16pt 区块间距（收藏 → 位置 → 标签 → 智能文件夹），访达同构
        scrollContentStack.setCustomSpacing(16, after: favoritesOutlineView)
        scrollContentStack.setCustomSpacing(16, after: placesSectionView)
        scrollContentStack.setCustomSpacing(16, after: tagFlowView)

        // 滚动文档视图：isFlipped=true，内容天然贴顶（非 flipped 会导致内容贴底/顶部空白）
        let scrollContainer = FlippedSidebarContainer()
        scrollContainer.translatesAutoresizingMaskIntoConstraints = false
        scrollContainer.addSubview(scrollContentStack)
        sidebarScrollView.documentView = scrollContainer

        let padding: CGFloat = 12

        NSLayoutConstraint.activate([
            // 滚动内容：宽度跟随可视区，高度由内容撑开（不钉死，内容少时不留空白）
            scrollContentStack.topAnchor.constraint(equalTo: scrollContainer.topAnchor, constant: 4),
            scrollContentStack.leadingAnchor.constraint(equalTo: scrollContainer.leadingAnchor, constant: padding),
            scrollContentStack.trailingAnchor.constraint(equalTo: scrollContainer.trailingAnchor, constant: -padding),
            scrollContentStack.bottomAnchor.constraint(equalTo: scrollContainer.bottomAnchor, constant: -12),
            scrollContainer.widthAnchor.constraint(equalTo: sidebarScrollView.contentView.widthAnchor),

            // 滚动区：品牌区下方 → Drop Stack 上沿（底部按钮行已撤销，2026-10-18 #7）
            sidebarScrollView.topAnchor.constraint(equalTo: brandView.bottomAnchor, constant: 4),
            sidebarScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebarScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            sidebarScrollView.bottomAnchor.constraint(equalTo: dropStackView.topAnchor, constant: -8),

            // Drop Stack：贴底、左右各 0（内部自带 12pt 内缩），高度由内容撑开。
            dropStackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dropStackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            dropStackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        // 每个分区视图铺满滚动内容宽度。
        // 不依赖 NSStackView alignment 的隐式行为——v0.7.4 设置页已证实 .width alignment
        // 与卡片内部约束冲突导致右对齐塌缩，改由显式 leading/trailing 约束接管。
        for subview in scrollContentStack.arrangedSubviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: scrollContentStack.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: scrollContentStack.trailingAnchor),
            ])
        }

        // 位置分区内部：标题与设备行铺满分区宽度（行内再按图标/名称/容量排布）
        NSLayoutConstraint.activate([
            placesHeaderView.leadingAnchor.constraint(equalTo: placesSectionView.leadingAnchor),
            placesHeaderView.trailingAnchor.constraint(equalTo: placesSectionView.trailingAnchor),
            placesRowsStack.leadingAnchor.constraint(equalTo: placesSectionView.leadingAnchor),
            placesRowsStack.trailingAnchor.constraint(equalTo: placesSectionView.trailingAnchor),
        ])

        // 首次加载设备列表（后台采集，回调在主线程重建行）
        refreshPlaces()

        // 任务 F10-3: 卷挂载/卸载监听已迁移至 MainWindowController（设备浮层负责刷新）（v0.6.6）

        // 首次布局：同步展开分区并同步内容高度（避免首帧收藏区高度为 0）；
        // 可用性校验另行异步（文件系统 I/O 不上主线程）
        reloadFavorites()
        validateFavoritesAvailability()
        // 监听标签数据源刷新通知，更新标签显示
        noteTokens.append(ffObserveSelector(.sidebarTagsDidRefresh, selector: #selector(refreshTagDisplay)))
        noteTokens.append(ffObserveSelector(FFVolumeEjectService.didEjectNotification,
                                            selector: #selector(handleVolumeEjected(_:))))

        // 2026-10-21：主题按钮已迁到全局顶栏，侧栏不再监听外观变更。

        // v0.8.0 P1: 卷挂载/卸载后重新校验收藏可用性（外置卷重插后失效项自动恢复）
        //
        // 注意不能用 ffObserveSelector：它固定注册在 NotificationCenter.default，
        // 而 NSWorkspace 的挂载/卸载通知只发在 NSWorkspace.shared.notificationCenter。
        // 实测通知在 default 上一次都收不到（插上 U 盘后「位置」分区不刷新）。
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            let observer = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                // N00：卷名/挂载点变化后，根卷显示名缓存必须失效，否则卡片头会一直写旧名。
                FFVolumeDisplayName.invalidate()
                self?.handleVolumesChanged()
            }
            workspaceNoteTokens.append(FFNoteToken(center: workspaceCenter, observer: observer))
        }

        installSwiftUISidebar()
    }

    // MARK: - T09 SwiftUI 侧栏（绞杀者薄壳）

    /// 装上 SwiftUI 悬浮玻璃卡，并隐藏旧 AppKit 侧栏的全部可见部件。
    ///
    /// 为什么旧视图不删：收藏拖排、失效校验、标签 xattr 写入、卷容量读取、
    /// 右键菜单与四条测试钩子全挂在它们身上；这一轮只换「皮」，
    /// 内脏仍由 AppKit 承担（与 T10 药丸轨、T08 底坞同一策略）。
    /// 桌面壁纸顶端主色采样器（对应 Apple 文档 Desktop Tinting 机制）：
    /// 当窗口背后被其他不透明窗口遮挡时，背后实时折射已无桌面像素；采样当前屏幕壁纸顶部 35% 主色
    /// （遵循 `AppleReduceDesktopTinting` 与无障碍「降低透明度」设置），在侧边栏顶端叠一层柔和衰减色罩，
    /// 还原 Finder / Gemini 侧边栏顶端透出微弱桌面色的质感。
    private final class FFDesktopWallpaperTintProvider {
        static let shared = FFDesktopWallpaperTintProvider()

        /// 壁纸不可读（动态 `.heic`/沙盒/无头测试）时的克制冷调兜底色。
        static let fallbackTint = FFDesign.Color.srgb(0.45, 0.58, 0.78, alpha: 1.0)

        private let queue = DispatchQueue(label: "com.flowfinder.wallpaper.tint", qos: .utility)
        private let cacheLock = NSLock()
        private var cache: [String: (modDate: Date?, color: NSColor)] = [:]

        private init() {}

        static var isDesktopTintingDisabled: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                || UserDefaults.standard.bool(forKey: "AppleReduceDesktopTinting")
        }

        func fetchTopTint(for screen: NSScreen?, completion: @escaping (NSColor?) -> Void) {
            guard !Self.isDesktopTintingDisabled else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let targetScreen = screen ?? NSScreen.main
            guard let targetScreen,
                  let url = NSWorkspace.shared.desktopImageURL(for: targetScreen) else {
                DispatchQueue.main.async { completion(Self.fallbackTint) }
                return
            }
            let path = url.path
            queue.async { [weak self] in
                guard let self else { return }
                let modDate = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
                self.cacheLock.lock()
                if let cached = self.cache[path], cached.modDate == modDate {
                    self.cacheLock.unlock()
                    DispatchQueue.main.async { completion(cached.color) }
                    return
                }
                self.cacheLock.unlock()

                let sampled = Self.sampleTopAverageColor(from: url) ?? Self.fallbackTint
                self.cacheLock.lock()
                self.cache[path] = (modDate, sampled)
                self.cacheLock.unlock()
                DispatchQueue.main.async { completion(sampled) }
            }
        }

        private static func sampleTopAverageColor(from url: URL) -> NSColor? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let width = cgImage.width
            let height = cgImage.height
            guard width > 0, height > 0 else { return nil }

            let bytesPerRow = width * 4
            var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
            guard let context = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

            // CGContext 原点在左下角，内存行 0 对应图像顶部；取前 35% 顶部区域平均 RGB。
            let topRows = max(1, Int(ceil(Double(height) * 0.35)))
            var rSum: Double = 0
            var gSum: Double = 0
            var bSum: Double = 0
            var count: Double = 0
            for y in 0..<topRows {
                let rowOffset = y * bytesPerRow
                for x in 0..<width {
                    let idx = rowOffset + x * 4
                    rSum += Double(pixels[idx]) / 255.0
                    gSum += Double(pixels[idx + 1]) / 255.0
                    bSum += Double(pixels[idx + 2]) / 255.0
                    count += 1
                }
            }
            guard count > 0 else { return nil }
            let raw = NSColor(srgbRed: CGFloat(rSum / count),
                              green: CGFloat(gSum / count),
                              blue: CGFloat(bSum / count),
                              alpha: 1.0)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            raw.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            let boostedS = min(0.75, s * 1.25)
            return NSColor(hue: h, saturation: boostedS, brightness: b, alpha: 1.0)
        }
    }

    /// 现代 macOS 访达 / Gemini 质感通栏侧边栏背景：
    /// 保留 `NSSplitViewItem(sidebarWithViewController:)` 原生 macOS 26/27 Liquid Glass + Desktop Tinting
    /// （绝不叠放会遮断原生液态玻璃的旧版 `NSVisualEffectView(.behindWindow)`），
    /// 在其上叠一层自底向上线性渐隐的雾面层（底部完全不透明，向上线性过渡到当前半透通透度），
    /// 并在顶端 160pt 叠加桌面壁纸主色渐隐层，
    /// 即使窗口被其他不透明窗口完全遮挡，侧边栏顶端仍能柔和透出桌面色调。
    private final class FFFinderSidebarBackdropView: NSView {
        private let frostTintView = NSView()
        private let frostGradientLayer = CAGradientLayer()
        private let topDesktopTintView = NSView()
        private let topDesktopGradient = CAGradientLayer()
        private let rightDivider = NSView()
        private var topDesktopTintHeightConstraint: NSLayoutConstraint!
        private var sampledDesktopTint: NSColor? = FFDesktopWallpaperTintProvider.fallbackTint
        private var isWindowActive: Bool = true

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor

            frostTintView.translatesAutoresizingMaskIntoConstraints = false
            frostTintView.wantsLayer = true
            frostGradientLayer.startPoint = CGPoint(x: 0.5, y: 1.0)
            frostGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
            frostGradientLayer.locations = [0.0, 0.45, 0.82, 1.0]
            frostTintView.layer = frostGradientLayer
            addSubview(frostTintView)

            topDesktopTintView.translatesAutoresizingMaskIntoConstraints = false
            topDesktopTintView.wantsLayer = true
            topDesktopGradient.startPoint = CGPoint(x: 0.5, y: 1.0)
            topDesktopGradient.endPoint = CGPoint(x: 0.5, y: 0.0)
            topDesktopGradient.locations = [0.0, 0.45, 1.0]
            topDesktopTintView.layer = topDesktopGradient
            addSubview(topDesktopTintView)

            rightDivider.wantsLayer = true
            rightDivider.translatesAutoresizingMaskIntoConstraints = false
            addSubview(rightDivider)

            topDesktopTintHeightConstraint = topDesktopTintView.heightAnchor.constraint(equalToConstant: 220)
            NSLayoutConstraint.activate([
                frostTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
                frostTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
                frostTintView.topAnchor.constraint(equalTo: topAnchor),
                frostTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

                topDesktopTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
                topDesktopTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
                topDesktopTintView.topAnchor.constraint(equalTo: topAnchor),
                topDesktopTintHeightConstraint,

                rightDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
                rightDivider.topAnchor.constraint(equalTo: topAnchor),
                rightDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
                rightDivider.widthAnchor.constraint(equalToConstant: FFGlassMetrics.hairlineWidth),
            ])

            let defaultCenter = NotificationCenter.default
            defaultCenter.addObserver(self,
                                      selector: #selector(handleEnvironmentTintChange),
                                      name: NSApplication.didChangeScreenParametersNotification,
                                      object: nil)
            let wsCenter = NSWorkspace.shared.notificationCenter
            wsCenter.addObserver(self,
                                 selector: #selector(handleEnvironmentTintChange),
                                 name: NSWorkspace.activeSpaceDidChangeNotification,
                                 object: nil)
            wsCenter.addObserver(self,
                                 selector: #selector(handleEnvironmentTintChange),
                                 name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                 object: nil)
            refreshColors()
            refreshDesktopWallpaperTint()
        }

        required init?(coder: NSCoder) { fatalError("FFFinderSidebarBackdropView 不支持 IB 初始化") }

        deinit {
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let oldWindow = window {
                let center = NotificationCenter.default
                center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: oldWindow)
                center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: oldWindow)
                center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: oldWindow)
                center.removeObserver(self, name: NSWindow.didBecomeMainNotification, object: oldWindow)
                center.removeObserver(self, name: NSWindow.didResignMainNotification, object: oldWindow)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                let center = NotificationCenter.default
                center.addObserver(self, selector: #selector(handleEnvironmentTintChange),
                                   name: NSWindow.didChangeScreenNotification, object: window)
                center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                                   name: NSWindow.didBecomeKeyNotification, object: window)
                center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                                   name: NSWindow.didResignKeyNotification, object: window)
                center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                                   name: NSWindow.didBecomeMainNotification, object: window)
                center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                                   name: NSWindow.didResignMainNotification, object: window)
            }
            isWindowActive = window.map { $0.isKeyWindow || $0.isMainWindow } ?? true
            refreshColors()
            refreshDesktopWallpaperTint()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            refreshColors()
        }

        @objc private func handleEnvironmentTintChange() {
            refreshDesktopWallpaperTint()
        }

        @objc private func handleWindowActiveStateChange() {
            let active = window.map { $0.isKeyWindow || $0.isMainWindow } ?? true
            guard active != isWindowActive else { return }
            isWindowActive = active
            refreshColors()
        }

        private func refreshDesktopWallpaperTint() {
            FFDesktopWallpaperTintProvider.shared.fetchTopTint(for: window?.screen) { [weak self] color in
                guard let self else { return }
                self.sampledDesktopTint = color
                self.applyTopDesktopGradient()
            }
        }

        private func applyTopDesktopGradient() {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if FFDesktopWallpaperTintProvider.isDesktopTintingDisabled || !isWindowActive {
                topDesktopGradient.colors = nil
            } else if let base = sampledDesktopTint {
                if isDark {
                    let topAlpha: CGFloat = 0.16
                    let midAlpha: CGFloat = 0.06
                    topDesktopGradient.colors = [
                        base.withAlphaComponent(topAlpha).cgColor,
                        base.withAlphaComponent(midAlpha).cgColor,
                        base.withAlphaComponent(0.0).cgColor,
                    ]
                } else {
                    // 浅色模式：对齐 Gemini 桌面端侧栏顶部清透天蓝冷光——
                    // 将采样到的壁纸色提亮至高明度低浊度柔色（中性灰壁纸回落清透天蓝），避免发灰发脏。
                    let srgb = base.usingColorSpace(.sRGB) ?? base
                    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                    let luminous: NSColor
                    if s < 0.08 {
                        luminous = FFDesign.Color.srgb(0.70, 0.80, 0.98, alpha: 1.0)
                    } else {
                        let targetSat = min(0.44, max(0.24, s * 0.72))
                        luminous = NSColor(hue: h, saturation: targetSat, brightness: 0.97, alpha: 1.0)
                    }
                    topDesktopGradient.colors = [
                        luminous.withAlphaComponent(0.26).cgColor,
                        luminous.withAlphaComponent(0.11).cgColor,
                        luminous.withAlphaComponent(0.0).cgColor,
                    ]
                }
            } else {
                topDesktopGradient.colors = nil
            }
            CATransaction.commit()
        }

        private(set) var currentFrostAlphaForTesting: CGFloat = 0

        var hasTopDesktopWallpaperTintForTesting: Bool {
            guard topDesktopTintView.superview === self,
                  topDesktopTintHeightConstraint.constant >= 120 else { return false }
            if FFDesktopWallpaperTintProvider.isDesktopTintingDisabled { return true }
            return (topDesktopGradient.colors?.count ?? 0) == 3
        }

        func refreshColors() {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            let gradientColors: [CGColor]
            if reduceTransparency {
                let solid = NSColor.windowBackgroundColor.cgColor
                gradientColors = [solid, solid, solid, solid]
                currentFrostAlphaForTesting = 1.0
            } else if !isWindowActive {
                // 窗口失去焦点时去色：统一收敛为原生访达式中性灰背板，不再透出桌面环境色。
                let neutral = isDark
                    ? FFDesign.Color.srgb(38.0 / 255.0, 38.0 / 255.0, 40.0 / 255.0, alpha: 0.96).cgColor
                    : FFDesign.Color.srgb(241.0 / 255.0, 241.0 / 255.0, 242.0 / 255.0, alpha: 0.96).cgColor
                gradientColors = [neutral, neutral, neutral, neutral]
                currentFrostAlphaForTesting = 0.96
            } else if isDark {
                // 深色模式：配合底层深度模糊，顶部 0.48 冷暗雾面充分柔化下层窗口内容，向下平滑过渡至底部 0.99。
                let r: CGFloat = 28.0 / 255.0
                let g: CGFloat = 30.0 / 255.0
                let b: CGFloat = 36.0 / 255.0
                gradientColors = [
                    FFDesign.Color.srgb(r, g, b, alpha: 0.48).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.74).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.94).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.99).cgColor,
                ]
                currentFrostAlphaForTesting = 0.48
            } else {
                // 浅色模式：配合底层深度模糊，顶部 0.42 柔和冷银灰（#EEF0F5）压住下层高对比度元素干扰，向下线性过渡至底部 0.99。
                let r: CGFloat = 238.0 / 255.0
                let g: CGFloat = 240.0 / 255.0
                let b: CGFloat = 245.0 / 255.0
                gradientColors = [
                    FFDesign.Color.srgb(r, g, b, alpha: 0.42).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.70).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.92).cgColor,
                    FFDesign.Color.srgb(r, g, b, alpha: 0.99).cgColor,
                ]
                currentFrostAlphaForTesting = 0.42
            }
            let divider: NSColor = isDark
                ? NSColor.white.withAlphaComponent(0.10)
                : FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.08)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            frostGradientLayer.colors = gradientColors
            rightDivider.layer?.backgroundColor = divider.cgColor
            CATransaction.commit()
            applyTopDesktopGradient()
        }
    }

    private var finderBackdropView: FFFinderSidebarBackdropView?

    /// 测试钩子：验证侧边栏未叠放会遮断原生 Liquid Glass 的旧版 NSVisualEffectView，
    /// 且已挂载适度降低透明度的雾面调光层。
    var hasNativeSidebarBlurBackdropForTesting: Bool {
        guard let backdrop = finderBackdropView else { return false }
        let hasLegacyEffect = backdrop.subviews.contains { $0 is NSVisualEffectView }
        guard !hasLegacyEffect else { return false }
        let alpha = backdrop.currentFrostAlphaForTesting
        return alpha >= 0.25 && alpha <= 1.0
    }

    /// 测试钩子：验证侧边栏顶端已挂载桌面壁纸主色渐隐层（被遮挡时仍透出柔和桌面色）。
    var hasTopDesktopWallpaperTintForTesting: Bool {
        finderBackdropView?.hasTopDesktopWallpaperTintForTesting ?? false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        finderBackdropView?.refreshColors()
    }

    private func installSwiftUISidebar() {
        guard sidebarHost == nil else { return }
        // 全高访达侧栏材质背板：从窗口顶(y=0)到底，右侧 0.5pt 发丝线与卡片舞台分隔。
        let backdrop = FFFinderSidebarBackdropView(frame: .zero)
        addSubview(backdrop, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        backdrop.layer?.zPosition = -1
        finderBackdropView = backdrop

        let host = FFSidebarHostingView(model: sidebarModel)
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        // 顶部留出 FFTopBarMetrics.height (42pt) 给红绿灯与顶栏左簇，其余三边贴齐访达侧栏列。
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor, constant: FFTopBarMetrics.height),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        host.layer?.zPosition = 10
        sidebarHost = host

        // 旧内容让位（对象全部保留，逻辑与测试钩子不受影响）。
        sidebarScrollView.isHidden = true
        dropStackView.isHidden = true

        // E04 / 04-1：选中高亮（点哪行亮哪行；失效收藏弹窗级 Toast 提示，不做导航）。
        host.onSelectFavorite = { [weak self, weak host] index in
            guard let self else { return }
            let items = self.favoritesStore.items
            guard items.indices.contains(index) else { return }
            let fav = items[index]
            guard !self.favoritesStore.isMissing(id: fav.id) else {
                FFGlassToast.show(kind: .info,
                                  title: "目录不可用",
                                  message: "所在卷未挂载或已删除",
                                  scope: .window)
                return
            }
            host?.setSelectedPath(fav.path)
            let entry = FileEntry(path: fav.path, name: fav.name, isDirectory: true)
            NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: host,
                                            userInfo: ["entry": entry])
        }
        host.onOpenInNewCard = { [weak host] path in
            NotificationCenter.default.post(name: .sidebarDidRequestOpenInNewTab,
                                            object: host,
                                            userInfo: ["path": path])
        }
        host.onOpenInNewWindow = { [weak host] path in
            NotificationCenter.default.post(name: .sidebarDidRequestOpenInNewWindow,
                                            object: host,
                                            userInfo: ["path": path])
        }

        // E04：分区标题右侧 + 新建钮接到既有新建流程（不新开路径）。
        sidebarModel.onAddTag = { [weak self] in
            self?.showCreateTagDialog()
        }
        sidebarModel.onAddSmartFolder = { [weak self] in
            self?.addSmartFolderTapped()
        }
        sidebarModel.onCustomizeSidebarSections = { [weak self] in
            guard self != nil else { return }
            NotificationCenter.default.post(name: .openSettings,
                                            object: nil,
                                            userInfo: ["section": "sidebar"])
        }
        // QA-P0 · P01：位置分区「+」与主菜单共用同一条连接服务器流程；向本窗控制器派发动作，
        // 不在这里另造弹窗/挂载逻辑。
        sidebarModel.onAddServer = { [weak self] in
            guard let self else { return }
            NSApp.sendAction(
                #selector(MainWindowController.menuConnectServer(_:)),
                to: self.window?.windowController,
                from: self
            )
        }
        // 外置卷推出唯一出口：SwiftUI 行尾推出钮与旧 AppKit 右键菜单同走这里。
        sidebarModel.onEjectVolume = { [weak self] path in
            self?.ejectVolume(atPath: path)
        }

        host.onSelectPlace = { [weak self, weak host] index in
            guard let self else { return }
            let places = self.sidebarModel.places
            guard places.indices.contains(index) else { return }
            let place = places[index]
            host?.setSelectedPath(place.path)
            let entry = FileEntry(path: place.path, name: place.name, isDirectory: true)
            NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: host,
                                            userInfo: ["entry": entry, "path": place.path])
        }
        host.onSelectTag = { [weak self] index, additive in
            guard let self else { return }
            let tags = self.tagsDataSource.allTags()
            guard tags.indices.contains(index) else { return }
            NotificationCenter.default.post(name: .sidebarDidSelectTag,
                                            object: host,
                                            userInfo: ["tag": tags[index], "additive": additive])
        }
        host.onSelectSmartFolder = { [weak self, weak host] index in
            guard let self else { return }
            let readable = self.smartFolderService.folders
            guard readable.indices.contains(index) else { return }
            host?.setSelectedPath(readable[index].url.path)
            self.requestOpenSmartFolder(readable[index])
        }
        host.onDropStackActivate = { [weak self] in
            self?.toggleDropStackPopover()
        }
        sidebarModel.onOpenDropStackPopover = { [weak self] in
            self?.toggleDropStackPopover()
        }
        sidebarModel.onDropStackArchive = { [weak self] in
            guard let self else { return }
            self.dropStackPopover?.dismiss()
            NotificationCenter.default.post(name: .dropStackRequestZip, object: self.dropStackView)
        }
        sidebarModel.onDropStackMoveAll = { [weak self] in
            guard let self else { return }
            self.dropStackPopover?.dismiss()
            NotificationCenter.default.post(name: .dropStackRequestFlush, object: self.dropStackView)
        }
        sidebarModel.onDropStackMoveAllTo = { [weak self] destination in
            self?.flushDropStack(singlePath: nil, into: destination)
        }
        sidebarModel.onDropStackMoveOneTo = { [weak self] path, destination in
            self?.flushDropStack(singlePath: path, into: destination)
        }
        sidebarModel.onDropStackClear = { [weak self] in
            guard let self else { return }
            let snapshot = self.dropStackView.store.items
            self.dropStackView.store.clear()
            self.registerDropStackUndo(restoring: snapshot)
            self.dropStackView.refresh()
            self.syncSidebarModel()
            self.dropStackPopover?.dismiss()
        }
        sidebarModel.onDropStackRemove = { [weak self] name in
            guard let self,
                  let item = self.dropStackView.store.items.first(where: { $0.name == name }) else { return }
            _ = self.dropStackView.store.remove(path: item.path)
            self.registerDropStackUndo(restoring: [item])
            self.dropStackView.refresh()
            self.syncSidebarModel()
        }
        sidebarModel.onDropStackDragCompleted = { [weak self] path, operation in
            guard let self, operation.contains(.move) || operation.contains(.delete) else { return }
            guard let item = self.dropStackView.store.items.first(where: { $0.path == path }) else { return }
            _ = self.dropStackView.store.remove(path: path)
            self.registerDropStackUndo(restoring: [item])
            self.dropStackView.refresh()
            self.syncSidebarModel()
        }
        sidebarModel.onDropStackMoveOne = { [weak self] name in
            guard let self else { return }
            self.dropStackPopover?.dismiss()
            NotificationCenter.default.post(name: .dropStackRequestFlush,
                                            object: self.dropStackView,
                                            userInfo: ["name": name])
        }
        // F04 真缺陷修复：宿主此前只有点击，没有任何 NSDraggingDestination 业务出口 ——
        // 往收藏 / 位置 / 标签 / Drop Stack 拖文件 100% 无反应。
        // 这里按落点行分发到既有实现，不新开文件操作路径。
        host.onDropFiles = { [weak self] urls, kind, index, mask in
            self?.handleSidebarDrop(urls: urls, kind: kind, index: index, sourceMask: mask) ?? false
        }
        // H05：落在收藏区**行间**插入线上 = 在该位置插入收藏（不移动文件）。
        host.onDropFavoritesAtInsertion = { [weak self] urls, insertionIndex in
            self?.handleSidebarFavoritesInsertion(urls: urls, insertionIndex: insertionIndex)
        }
        host.menuProvider = { [weak self] kind, index in
            self?.makeSwiftUISidebarMenu(kind: kind, index: index)
        }
        syncSidebarModel()
    }

    /// F04：侧栏落点分发（四条落点各自复用既有入口）。
    ///
    /// 口径（与旧 AppKit 侧栏一致）：
    /// - 收藏行 / 普通位置行：同卷移动、跨卷或 ⌘ 复制；行间插入只加收藏。
    /// - 标签行：批量追加该标签（后台写 xattr）；
    /// - Drop Stack：收入暂存篮。
    @discardableResult
    func handleSidebarDrop(urls: [URL], kind: FFSidebarRowKind, index: Int,
                           sourceMask: NSDragOperation = [.copy, .move]) -> Bool {
        guard !urls.isEmpty else { return false }
        switch kind {
        case .favorite:
            // 04-1：拖到收藏行上 = 移动/复制到该目录（行间 8pt 插入带负责把文件夹加入收藏）。
            let items = favoritesStore.items
            guard items.indices.contains(index) else { return false }
            let fav = items[index]
            guard !favoritesStore.isMissing(id: fav.id) else { return false }
            return moveOrCopy(urls: urls, toDirectory: fav.path, sourceMask: sourceMask)
        case .place:
            let places = sidebarModel.places
            guard places.indices.contains(index) else { return false }
            return moveOrCopy(urls: urls, toDirectory: places[index].path, sourceMask: sourceMask)
        case .tag:
            let tags = tagsDataSource.allTags()
            guard tags.indices.contains(index) else { return false }
            applyDroppedFilesToTag(urls, tag: tags[index])
        case .smartFolder:
            return false
        case .dropStack:
            guard let stack = dropStackView else { return false }
            let entries = urls.map { url -> FFDropStackItem in
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
                return FFDropStackItem(url: url, isDirectory: isDir.boolValue)
            }
            stack.store.add(contentsOf: entries)
            stack.refresh()
            syncSidebarModel()
        }
        return true
    }

    /// H05：拖到收藏区行间插入线 = 在该位置插入收藏（只收目录，不移动文件）。
    ///
    /// 与 `.favorite` 行命中同一业务口径（目录才收、只加收藏），差别只在**位置**：
    /// 行上落点追加到末尾，行间落点插到指定下标。去重由 store 负责 ——
    /// 已收藏过的目录在这里只做「挪到该位置」，不会长成两条。
    func handleSidebarFavoritesInsertion(urls: [URL], insertionIndex: Int) {
        guard !urls.isEmpty else { return }
        var added = 0
        var cursor = insertionIndex
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                  isDir.boolValue else { continue }
            let fav = favoritesStore.insert(name: url.lastPathComponent,
                                            path: url.path,
                                            insertionIndex: cursor)
            favoritesStore.setAvailability(.available, for: fav.id)
            added += 1
            cursor += 1
        }
        guard added > 0 else { return }
        reloadFavorites()
        syncSidebarModel()
    }

    /// F04：拖文件到标签行 = 给这些路径追加该标签（后台写 xattr，完成后广播刷新）。
    /// 与 `TagRowView.applyDroppedFiles` 同一口径，只是宿主换成侧栏（旧实现是 private）。
    private func applyDroppedFilesToTag(_ urls: [URL], tag: Tag) {
        let paths = urls.map(\.path)
        guard !paths.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var changed: [String] = []
            for path in paths where TagBridge.shared.addTag(tag, path: path) {
                changed.append(path)
            }
            guard !changed.isEmpty else { return }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .ffTagCacheWarmed, object: nil,
                                                userInfo: ["paths": changed])
                NotificationCenter.default.post(name: .fileTagsDidChange, object: nil,
                                                userInfo: ["tags": [tag]])
            }
        }
    }

    private func moveOrCopy(urls: [URL], toDirectory destination: String,
                            sourceMask: NSDragOperation) -> Bool {
        let operations = FFSidebarTransfer.operations(urls, into: destination, sourceMask: sourceMask,
                                                      command: NSEvent.modifierFlags.contains(.command))
        guard !operations.isEmpty else { return false }
        let active = Set(operations.movePaths + operations.copyPaths)
        let plan = ConflictResolver.resolveConflicts(srcPaths: urls.map(\.path).filter(active.contains),
                                                    destDir: destination, window: window, allowReplace: false)
        guard !plan.isEmpty else { return false }
        let moving = Set(operations.movePaths).intersection(plan.normalSrcs + plan.keepBoth.map { $0.src })
        if MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: !moving.isEmpty),
           !MoveConfirmation.confirmSynchronously(count: moving.count, destination: destination, window: window) {
            return false
        }
        let owner = window?.windowController as? MainWindowController
        MainWindowController.undoRedoQueue.async { [weak self, weak owner] in
            let result = FFSidebarTransfer.execute(plan, into: destination, moving: moving)
            let receipts = FFCopyReceiptBox(FFCopyReceipt.readAll(paths: result.copies.map { $0.dst }))
            DispatchQueue.main.async {
                let name = FFDragOperationPlan.undoActionName(movedCount: result.moves.count,
                                                              copiedCount: result.copies.count)
                if !result.moves.isEmpty || !result.copies.isEmpty {
                    if let owner {
                        owner.ffUndoManager.registerUndo(withTarget: owner) { controller in
                            if !result.moves.isEmpty {
                                controller.undoMoveBack(pairs: result.moves, actionName: name)
                            }
                            if !result.copies.isEmpty {
                                controller.undoDeleteCopied(pairs: result.copies, receipts: receipts, actionName: name)
                            }
                        }
                        owner.ffUndoManager.setActionName(name)
                    }
                    // 与 FSEvents 共用单路径协议，由接收窗口按批次合并刷新。
                    var paths = Set(result.moves.map { $0.src })
                    paths.formUnion(result.moves.map { $0.dst })
                    paths.formUnion(result.copies.map { $0.dst })
                    paths.insert(destination)
                    for path in paths {
                        NotificationCenter.default.post(name: .fileSystemDidChange, object: self,
                                                        userInfo: ["path": path])
                    }
                }
                if !result.errors.isEmpty {
                    FFGlassToast.show(kind: .warning, title: "\(result.errors.count) 项未能完成",
                                      message: result.errors.prefix(3).joined(separator: "\n"), scope: .window)
                }
            }
        }
        return true
    }

    /// T10（Plan 07）· 侧栏「位置」分组末尾的废纸篓固定行。
    ///
    /// 为什么挂在 places 而不是另起一个分组：废纸篓在 Finder 里就是「位置」
    /// （它是本机的一个固定位置，不是书签、不是标签）。多开一个只有一行的分组
    /// 会在侧栏里凭空多一条分隔与标题，视觉上比功能更抢眼。
    /// 容量文案留空：废纸篓的「占用」随选中文件变化，写在行上会天天跳。
    private static func trashPlaceRow() -> FFSidebarPlaceRow {
        FFSidebarPlaceRow(id: FFAliasHelper.trashPath,
                          name: FFNaming.trashDisplayName,
                          path: FFAliasHelper.trashPath)
    }

    /// 把 AppKit 侧的真实数据拷贝成值快照喂给 SwiftUI（唯一真源仍在 AppKit）。
    func syncSidebarModel() {
        guard sidebarHost != nil else { return }
        let favorites = favoritesStore.items.map { item in
            FFSidebarFavoriteRow(id: item.id,
                                 name: item.name,
                                 path: item.path,
                                 isMissing: favoritesStore.isMissing(id: item.id))
        }
        var places = placesDataSource.devices.map { dev -> FFSidebarPlaceRow in
            let used: Double = dev.totalSize > 0
                ? Double(dev.totalSize - dev.freeSize) / Double(dev.totalSize) : 0
            return FFSidebarPlaceRow.make(device: dev,
                                          capacityText: Self.capacityText(for: dev),
                                          usedFraction: min(max(used, 0), 1))
        }
        if let iCloudPath = FFSidebarViewModel.iCloudDrivePath {
            places.append(FFSidebarPlaceRow(id: iCloudPath, name: "iCloud 云盘", path: iCloudPath))
        }
        places.append(Self.trashPlaceRow())
        let tags = tagsDataSource.allTags().map { tag in
            FFSidebarTagRow(id: tag.id,
                            name: tag.name,
                            colorHex: tag.color,
                            count: tagCounts[tag.name] ?? 0,
                            isFiltered: highlightedTagIds.contains(tag.id))
        }
        var smart: [FFSidebarSmartFolderRow] = smartFolderService.folders.map { folder in
            FFSidebarSmartFolderRow(id: folder.url.path,
                                    name: folder.name,
                                    url: folder.url,
                                    isLossless: folder.isLossless,
                                    isReadable: true)
        }
        smart += smartFolderService.unreadableFolders.map { url in
            FFSidebarSmartFolderRow(id: url.path,
                                    name: url.deletingPathExtension().lastPathComponent,
                                    url: url,
                                    isLossless: false,
                                    isReadable: false)
        }
        let stackItems = dropStackView?.store.items ?? []
        let missingNames = stackItems.filter(\.isMissing).map(\.name)
        if sidebarModel.dropStackMissingNames != missingNames {
            sidebarModel.dropStackMissingNames = missingNames
        }
        sidebarModel.apply(favorites: favorites,
                           places: places,
                           tags: tags,
                           smartFolders: smart,
                           dropStackCount: stackItems.count,
                           dropStackNames: stackItems.map { $0.name },
                           dropStackPaths: stackItems.map { $0.path },
                           showsToolPage: isToolPageShown)
        sidebarHost?.refresh()
    }

    @objc private func handleDropStackStoreDidChange(_ notification: Notification) {
        dropStackView?.refresh()
        syncSidebarModel()
    }

    private func registerDropStackUndo(restoring items: [FFDropStackItem]) {
        guard !items.isEmpty, let undo = window?.undoManager else { return }
        let store = dropStackView.store
        undo.registerUndo(withTarget: self) { target in
            store.add(contentsOf: items)
            target.dropStackView.refresh()
            target.syncSidebarModel()
        }
        undo.setActionName("从暂存篮移除")
    }

    private func flushDropStack(singlePath: String?, into destination: String) {
        dropStackPopover?.dismiss()
        let mover: FFDropStackMover = { src, dst in
            let srcVol = (try? URL(fileURLWithPath: src).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier)
                .flatMap { $0 }.map { String(describing: $0) } ?? ""
            let dstVol = (try? URL(fileURLWithPath: destination).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier)
                .flatMap { $0 }.map { String(describing: $0) } ?? ""
            do {
                if !srcVol.isEmpty && srcVol == dstVol {
                    try CoreBridge.shared.moveFile(src: src, dst: dst)
                } else {
                    try CoreBridge.shared.copyFile(src: src, dst: dst)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        let result: FFDropStackFlushResult
        if let singlePath {
            result = dropStackView.store.flushSingle(path: singlePath, into: destination, mover: mover)
        } else {
            result = dropStackView.store.flush(into: destination, mover: mover)
        }
        dropStackView.refresh()
        syncSidebarModel()
        if result.didMoveAnything {
            NotificationCenter.default.post(name: .fileSystemDidChange,
                                            object: self,
                                            userInfo: ["paths": [destination]])
        }
        let destName = (destination as NSString).lastPathComponent
        if !result.failures.isEmpty {
            FFGlassToast.show(kind: .warning,
                              title: "部分项目移动失败（\(result.failures.count) 项）",
                              message: "已移动 \(result.pairs.count) 项到「\(destName)」",
                              scope: .window)
        } else if result.didMoveAnything {
            FFGlassToast.show(kind: .success,
                              title: "已移动 \(result.pairs.count) 项到「\(destName)」",
                              message: nil,
                              scope: .window)
        }
    }

    /// 展开或收起暂存篮玻璃浮层（点击侧栏底部暂存篮卡片触发）。
    private func toggleDropStackPopover() {
        if let existing = dropStackPopover {
            existing.dismiss()
            dropStackPopover = nil
            return
        }
        _ = dropStackView?.store.resolveItems()
        syncSidebarModel()
        // FFGlassPopoverPanel 四边各内缩 shadowInset(18pt)，内层 FFGlassPopover 再加 padding(8pt)，
        // 壳层总开销宽/高各 52pt，必须计入面板尺寸，否则 1~2 项时中间列表会被压成 0pt。
        let shellInset: CGFloat = (FFGlassPopoverPanel.shadowInset + 8) * 2
        let windowClamp = window?.frame.insetBy(dx: 8, dy: 8)
        let maxAllowedInnerHeight = windowClamp.map { max(180, $0.height - shellInset - 12) } ?? 420
        let rawInnerHeight: CGFloat
        if sidebarModel.dropStackNames.isEmpty {
            rawInnerHeight = 192
        } else {
            let listHeight = min(256, max(44, CGFloat(sidebarModel.dropStackNames.count) * 36 + 6))
            rawInnerHeight = 96 + listHeight
        }
        let innerHeight = min(rawInnerHeight, maxAllowedInnerHeight)
        let panel = FFGlassPopoverPanel(
            content: AnyView(FFDropStackPopoverView(model: sidebarModel)),
            size: NSSize(width: 320 + shellInset, height: innerHeight + shellInset)
        )
        panel.onDismiss = { [weak self] in self?.dropStackPopover = nil }
        let anchorView: NSView = sidebarHost ?? self
        let localRect = sidebarModel.layout.dropStackFrame.isEmpty
            ? anchorView.bounds
            : sidebarModel.layout.dropStackFrame
        let windowRect = anchorView.convert(localRect, to: nil)
        let screenRect = window?.convertToScreen(windowRect) ?? windowRect
        panel.show(anchoredTo: screenRect,
                   side: .trailing,
                   gap: FFGlassPopoverGeometry.gap(overDock: false),
                   constrainToBounds: windowClamp,
                   alignBottomToAnchor: true)
        dropStackPopover = panel
    }

    /// 「可用 24.3 GB / 245 GB」——H05 精简口径。
    ///
    /// 旧格式「33.16 GB 可用，共 245.0 GB」在 220pt 侧栏里必然被截（`minimumScaleFactor(0.8)` 也救不回），
    /// 且「共」字后面的总量几乎没人看：用户真正要的是「还剩多少」。现在把剩余量放前面、
    /// 总量压成整数（`245 GB` / `1 TB`），整句 20 个字符以内，10pt 下不再缩字。
    static func capacityText(for dev: DeviceItem) -> String {
        guard dev.totalSize > 0 else { return "" }
        // Plan 10A · T4：格式化也必须同源 —— 侧栏 / 底坞 / 新建卡三处若各算一遍
        // 「GB 与 TB 的进位」，同一块盘仍会出现「1.00 TB」与「1000 GB」两种写法。
        let free = FFDiskSpaceProvider.text(Int64(dev.freeSize), precise: true)
        let total = FFDiskSpaceProvider.text(Int64(dev.totalSize), precise: false)
        return "可用 \(free) / \(total)"
    }

    /// 精简字节文本（薄委托）：唯一实现已收口到 `FFDiskSpaceProvider.text(_:precise:)`，
    /// 这里保留旧名是因为同文件内多处历史调用点仍读它。三处 UI 口径因此逐字一致。
    static func compactByteText(_ bytes: Int64, precise: Bool) -> String {
        FFDiskSpaceProvider.text(bytes, precise: precise)
    }

    /// SwiftUI 行的右键菜单：复用旧实现的动作，只换触发源。
    private func makeSwiftUISidebarMenu(kind: FFSidebarRowKind, index: Int) -> NSMenu? {
        let menu = NSMenu()
        switch kind {
        case .favorite:
            let items = favoritesStore.items
            guard items.indices.contains(index) else { return nil }
            let fav = items[index]
            if favoritesStore.isMissing(id: fav.id) {
                let relocate = NSMenuItem(title: "重新定位…", action: #selector(relocateFavorite(_:)), keyEquivalent: "")
                relocate.representedObject = fav.id
                relocate.target = self
                menu.addItem(relocate)
                menu.addItem(.separator())
                let remove = NSMenuItem(title: "从个人收藏移除", action: #selector(removeFavorite(_:)), keyEquivalent: "")
                remove.representedObject = fav.id
                remove.target = self
                menu.addItem(remove)
                return menu
            }
            let newCard = NSMenuItem(title: FFDynamicContextMenuBuilder.Titles.openInNewCard,
                                     action: #selector(openFavoriteInNewTab(_:)), keyEquivalent: "")
            newCard.representedObject = fav.path
            newCard.target = self
            menu.addItem(newCard)
            let newWin = NSMenuItem(title: "在新窗口中打开",
                                    action: #selector(openFavoriteInNewWindow(_:)), keyEquivalent: "")
            newWin.representedObject = fav.path
            newWin.target = self
            menu.addItem(newWin)
            let reveal = NSMenuItem(title: "在 Finder 中显示", action: #selector(revealFavoritePath(_:)), keyEquivalent: "")
            reveal.representedObject = fav.path
            reveal.target = self
            menu.addItem(reveal)
            let info = NSMenuItem(title: "显示简介", action: #selector(showFavoriteInfo(_:)), keyEquivalent: "")
            info.representedObject = fav.path
            info.target = self
            menu.addItem(info)
            menu.addItem(.separator())
            let remove = NSMenuItem(title: "从个人收藏移除", action: #selector(removeFavorite(_:)), keyEquivalent: "")
            remove.representedObject = fav.id
            remove.target = self
            menu.addItem(remove)
        case .place:
            let places = sidebarModel.places
            guard places.indices.contains(index) else { return nil }
            let place = places[index]
            // T10（Plan 07）：废纸篓行的右键 —— 「打开」+「在新卡片中打开」+「清倒废纸篓…」（强制 .critical 确认）。
            if place.path == FFAliasHelper.trashPath {
                let open = NSMenuItem(title: "打开", action: #selector(openTrashPlace(_:)), keyEquivalent: "")
                open.target = self
                menu.addItem(open)
                let newCard = NSMenuItem(title: FFDynamicContextMenuBuilder.Titles.openInNewCard,
                                         action: #selector(openFavoriteInNewTab(_:)), keyEquivalent: "")
                newCard.representedObject = place.path
                newCard.target = self
                menu.addItem(newCard)
                menu.addItem(.separator())
                let empty = NSMenuItem(title: FFNaming.emptyTrashTitle, action: #selector(emptyTrashPlace(_:)), keyEquivalent: "")
                empty.target = self
                menu.addItem(empty)
                return menu
            }
            let newCard = NSMenuItem(title: FFDynamicContextMenuBuilder.Titles.openInNewCard,
                                     action: #selector(openFavoriteInNewTab(_:)), keyEquivalent: "")
            newCard.representedObject = place.path
            newCard.target = self
            menu.addItem(newCard)
            let newWin = NSMenuItem(title: "在新窗口中打开",
                                    action: #selector(openFavoriteInNewWindow(_:)), keyEquivalent: "")
            newWin.representedObject = place.path
            newWin.target = self
            menu.addItem(newWin)
            let reveal = NSMenuItem(title: "在 Finder 中显示", action: #selector(revealFavoritePath(_:)), keyEquivalent: "")
            reveal.representedObject = place.path
            reveal.target = self
            menu.addItem(reveal)
            if place.canEject {
                menu.addItem(.separator())
                let eject = NSMenuItem(title: "推出", action: #selector(ejectPlace(_:)), keyEquivalent: "")
                eject.representedObject = place.path
                eject.target = self
                menu.addItem(eject)
            }
        case .smartFolder:
            let readable = smartFolderService.folders
            if readable.indices.contains(index) { return makeSmartFolderMenu(for: readable[index]) }
            let unreadable = smartFolderService.unreadableFolders
            let unreadableIndex = index - readable.count
            guard unreadable.indices.contains(unreadableIndex) else { return nil }
            let reveal = NSMenuItem(title: "在 Finder 中显示", action: nil, keyEquivalent: "")
            reveal.representedObject = unreadable[unreadableIndex]
            reveal.target = self
            reveal.action = #selector(revealUnreadableSmartFolder(_:))
            menu.addItem(reveal)
        case .tag:
            let tags = tagsDataSource.allTags()
            guard tags.indices.contains(index) else { return nil }
            let tag = tags[index]
            let color = NSMenuItem(title: "编辑颜色…", action: nil, keyEquivalent: "")
            color.representedObject = tag.id
            color.target = self
            color.action = #selector(editTagColorFromSwiftUISidebar(_:))
            menu.addItem(color)
            menu.addItem(.separator())
            let del = NSMenuItem(title: "删除标签", action: nil, keyEquivalent: "")
            del.representedObject = tag.id
            del.target = self
            del.action = #selector(deleteTagFromSwiftUISidebar(_:))
            menu.addItem(del)
        case .dropStack:
            let flush = NSMenuItem(title: "全部迁入焦点卡", action: nil, keyEquivalent: "")
            flush.target = self
            flush.action = #selector(handleDropStackFlushMenu(_:))
            menu.addItem(flush)
            let zip = NSMenuItem(title: "打包为 ZIP…", action: nil, keyEquivalent: "")
            zip.target = self
            zip.action = #selector(handleDropStackZipMenu(_:))
            menu.addItem(zip)
            menu.addItem(.separator())
            let clear = NSMenuItem(title: "清空暂存", action: nil, keyEquivalent: "")
            clear.target = self
            clear.action = #selector(handleDropStackClearMenu(_:))
            menu.addItem(clear)
        }
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func revealFavoritePath(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// 04-1：失效收藏重新定位（选择新目录替换原路径，不丢排序位置）。
    @objc private func relocateFavorite(_ sender: NSMenuItem) {
        guard let favId = sender.representedObject as? String else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "重新定位"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard favoritesStore.relocate(id: favId, toPath: url.path, name: url.lastPathComponent) else { return }
        reloadFavorites(selecting: favId)
    }

    @objc private func revealUnreadableSmartFolder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func handleDropStackFlushMenu(_ sender: NSMenuItem) {
        NotificationCenter.default.post(name: .dropStackRequestFlush, object: dropStackView)
    }

    @objc private func handleDropStackZipMenu(_ sender: NSMenuItem) {
        NotificationCenter.default.post(name: .dropStackRequestZip, object: dropStackView)
    }

    @objc private func editTagColorFromSwiftUISidebar(_ sender: NSMenuItem) {
        guard let tagId = sender.representedObject as? String,
              let tag = tagsDataSource.allTags().first(where: { $0.id == tagId }) else { return }
        let anchor: NSView = sidebarHost ?? self
        FFTagColorPalette.present(from: anchor, currentColor: tag.colorIndex) { [weak self] color in
            guard let self else { return }
            self.tagsDataSource.updateColor(id: tagId, hex: color.hex ?? "")
            NotificationCenter.default.post(name: .sidebarTagsDidRefresh, object: nil)
        }
    }

    @objc private func deleteTagFromSwiftUISidebar(_ sender: NSMenuItem) {
        guard let tagId = sender.representedObject as? String else { return }
        handleTagDeletion(tagId: tagId)
    }

    @objc private func handleDropStackClearMenu(_ sender: NSMenuItem) {
        dropStackView.store.clear()
        dropStackView.refresh()
        syncSidebarModel()
    }

    // MARK: - Helpers

    /// 统一的侧栏图标按钮：24×24、无边框、仅图标、灰色
    /// 主题按钮图标：浅色显示太阳、深色显示月亮、跟随系统显示半明半暗圆点。
    static func themeIcon(for mode: AppearanceMode) -> FFIconName {
        switch mode {
        case .light: return .sun
        case .dark: return .moon
        case .system: return .circleDot
        }
    }

    /// 创建外置标题 Label（灰色小字，访达风格）
    private func makeSectionTitleLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = FFDesign.Font.system(11, weight: .medium)
        label.textColor = NSColor.secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    /// 统一的分区标题视图（2026-10-18 #5）
    ///
    /// 与「个人收藏」outline 组行逐项对齐：行高 22、11pt medium、secondaryLabel、
    /// 相对行左缘 6pt、基线距底 2pt。位置 / 标签两个外置标题由此与收藏标题严格对齐，
    /// 不再各写一套约束（此前标签标题少 6pt 缩进、行高 20）。
    private func makeSidebarSectionHeader(_ title: String, accessory: NSView? = nil) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        let label = makeSectionTitleLabel(title)
        container.addSubview(label)

        var constraints: [NSLayoutConstraint] = [
            container.heightAnchor.constraint(equalToConstant: SidebarMetrics.sectionHeaderHeight),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
        ]
        if let accessory = accessory {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(accessory)
            constraints += [
                accessory.centerYAnchor.constraint(equalTo: label.centerYAnchor),
                accessory.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
                accessory.widthAnchor.constraint(equalToConstant: 16),
                accessory.heightAnchor.constraint(equalToConstant: 16),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        return container
    }

    /// v0.8.0 P1：侧边栏滚动容器
    ///
    /// overlay 细滚动条 + 透明背景 + 零 contentInsets。侧边栏中间内容（收藏 + 标签）
    /// 整体滚动，品牌区与底部工具行固定不动（访达同构）。
    private func makeSidebarScrollView() -> NSScrollView {
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        // 任务 S1: 强制使用自定义细滚动条
        sv.verticalScroller = FFScroller()
        sv.scrollerStyle = .overlay
        sv.drawsBackground = false
        sv.backgroundColor = .clear
        sv.borderType = .noBorder
        // NSClipView 默认绘制 controlBackgroundColor（浅灰），必须显式清除
        sv.contentView.drawsBackground = false
        sv.contentView.backgroundColor = .clear
        // 顶部偏移会让首行内容压在品牌区下方留白（v0.7.2 设置页同类问题）
        sv.automaticallyAdjustsContentInsets = false
        sv.contentInsets = NSEdgeInsets()
        sv.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        return sv
    }

    private func makeOutlineView() -> FFFNoDisclosureOutlineView {
        let ov = FFFNoDisclosureOutlineView()
        ov.allowsMultipleSelection = false
        ov.headerView = nil  // 无表头
        // 收藏项行高 28pt（分区标题 22pt / 空态行 26pt 由数据源按行指定）
        ov.rowHeight = SidebarMetrics.rowHeight
        // 任务 F1: 收藏夹贴左边缘（Finder 风格，无缩进）
        ov.indentationPerLevel = 0
        // 行间距：水平无间距，垂直 0 间距——选中高亮由 FFSidebarRowView 自绘铺满整行，
        // 相邻选中行之间不留白色缝隙（自绘高亮上下铺满行框）
        ov.intercellSpacing = NSSize(width: 0, height: 0)
        // 选中样式：.regular——必须保留系统选中绘制机制，否则 NSTableRowView.drawSelection
        // 不会被调用（即便自定义了 FFSidebarRowView 子类也会被 .none 静默跳过 →「无高亮」根因）。
        // FFSidebarRowView.drawSelection 会绘制覆盖行内容区域的圆角矩形。
        ov.selectionHighlightStyle = .regular
        ov.backgroundColor = NSColor.clear
        // 禁止默认选中，避免启动时出现高亮
        ov.allowsEmptySelection = true
        ov.deselectAll(nil)
        // 禁用焦点框（蓝色边框），NSOutlineView 获得键盘焦点时不再显示蓝色 ring
        ov.focusRingType = .none
        // 行高由数据源按行指定，不使用自动行高
        ov.usesAutomaticRowHeights = false
        ov.translatesAutoresizingMaskIntoConstraints = false
        // 委托方法 rowViewForItem 在 SidebarDataSourceBase 中实现

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SidebarItem"))
        column.width = 200
        ov.addTableColumn(column)
        ov.outlineTableColumn = column
        return ov
    }

    // MARK: - 智能文件夹分区（B3 SF-2）

    /// 标题（右上「+」）+ 行栈。行只发意图通知，不直接打开编辑器/结果页。
    private func makeSmartFoldersSection() -> NSStackView {
        let addButton = NSButton()
        addButton.bezelStyle = .inline
        addButton.image = FFChromeIcon.image(.plus, size: 11)
        addButton.imagePosition = .imageOnly
        addButton.isBordered = false
        addButton.contentTintColor = NSColor.secondaryLabelColor
        addButton.target = self
        addButton.action = #selector(addSmartFolderTapped)
        addButton.toolTip = "新建智能文件夹"

        let header = makeSidebarSectionHeader(SidebarSectionKind.smartFolders.title,
                                              accessory: addButton)
        smartFoldersStack.orientation = .vertical
        smartFoldersStack.alignment = .leading
        smartFoldersStack.spacing = 2
        smartFoldersStack.translatesAutoresizingMaskIntoConstraints = false
        rebuildSmartFolders()

        let section = NSStackView(views: [header, smartFoldersStack])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6
        section.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: section.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: section.trailingAnchor),
            // 行与分区标题的 6pt 文字缩进对齐
            smartFoldersStack.leadingAnchor.constraint(equalTo: section.leadingAnchor, constant: 6),
            smartFoldersStack.trailingAnchor.constraint(equalTo: section.trailingAnchor, constant: -6),
        ])
        return section
    }

    private func rebuildSmartFolders() {
        guard sidebarHost == nil || MainWindowController.isRunningTests else {
            syncSidebarModel()
            return
        }
        defer { syncSidebarModel() }
        smartFoldersStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let folders = smartFolderService.folders
        let unreadable = smartFolderService.unreadableFolders
        guard !folders.isEmpty || !unreadable.isEmpty else {
            let empty = NSTextField(labelWithString: "暂无智能文件夹")
            empty.font = FFDesign.Text.sm
            empty.textColor = .tertiaryLabelColor
            smartFoldersStack.addArrangedSubview(empty)
            return
        }
        for folder in folders {
            let row = makeSmartFolderRow(folder)
            smartFoldersStack.addArrangedSubview(row)
            // 加进 stack 后再激活跨视图约束（否则两者还没有共同祖先）。
            row.widthAnchor.constraint(equalTo: smartFoldersStack.widthAnchor).isActive = true
        }
        // I3：解析失败的外部 `.savedSearch` 也要可见（禁用行、只能去 Finder 查看）。
        for url in unreadable {
            let row = makeUnreadableSmartFolderRow(url)
            smartFoldersStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: smartFoldersStack.widthAnchor).isActive = true
        }
    }

    private func makeSmartFolderRow(_ folder: SmartFolder) -> NSButton {
        let button = FFSmartFolderRowButton(title: folder.name, target: self,
                                            action: #selector(smartFolderTapped(_:)))
        button.bezelStyle = .inline
        button.isBordered = false
        button.alignment = .left
        button.font = FFDesign.Text.caption
        // 智能文件夹行图标走 FFIcon（.scanSearch 已映射到 doc.text.magnifyingglass）。
        button.image = FFIcon.template(.scanSearch, size: 13)
        button.imagePosition = .imageLeading
        button.toolTip = folder.url.path
        button.folderURL = folder.url
        button.menu = makeSmartFolderMenu(for: folder)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    /// I3：无法解析的 `.savedSearch`：禁用行，右键只保留「在 Finder 中显示」，不提供删除。
    private func makeUnreadableSmartFolderRow(_ url: URL) -> NSButton {
        let name = url.deletingPathExtension().lastPathComponent
        let button = FFSmartFolderRowButton(title: "\(name)（无法读取）", target: nil, action: nil)
        button.bezelStyle = .inline
        button.isBordered = false
        button.alignment = .left
        button.font = FFDesign.Text.caption
        button.contentTintColor = .tertiaryLabelColor
        button.image = FFIcon.template(.scanSearch, size: 13)
        button.imagePosition = .imageLeading
        button.isEnabled = false
        button.toolTip = "无法读取此智能文件夹的条件；可在 Finder 中打开或修改"
        button.folderURL = url
        let menu = NSMenu()
        menu.addItem(smartFolderMenuItem("在 Finder 中显示",
                                         action: #selector(revealSmartFolderURLMenu(_:)), url: url))
        button.menu = menu
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    /// 智能文件夹右键（v0.8.1 Task 3.2 · C-06 场景，骨架取自 `FFDynamicContextMenuBuilder`）。
    private func makeSmartFolderMenu(for folder: SmartFolder) -> NSMenu {
        let titles = FFDynamicContextMenuBuilder.Titles.self
        let menu = NSMenu()
        menu.addItem(smartFolderMenuItem(titles.open, action: #selector(openSmartFolderMenu(_:)),
                                         url: folder.url))
        // I2：编辑器入口。非无损文件夹只能原样改名，不能改条件（置灰并说明原因）。
        let edit = smartFolderMenuItem(titles.editCondition, action: #selector(editSmartFolderMenu(_:)),
                                       url: folder.url)
        edit.isEnabled = folder.isLossless
        edit.toolTip = folder.isLossless
            ? "编辑名称与搜索条件"
            : "该智能文件夹包含无法识别的条件，编辑会丢失这些条件"
        menu.addItem(edit)
        menu.addItem(smartFolderMenuItem(titles.renameItem, action: #selector(renameSmartFolderMenu(_:)),
                                         url: folder.url))
        menu.addItem(smartFolderMenuItem(titles.deleteItem, action: #selector(deleteSmartFolderMenu(_:)),
                                         url: folder.url))
        menu.addItem(.separator())
        menu.addItem(smartFolderMenuItem(titles.revealInFinderShort,
                                         action: #selector(revealSmartFolderMenu(_:)), url: folder.url))
        return menu
    }

    private func smartFolderMenuItem(_ title: String, action: Selector, url: URL) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }

    /// 菜单项与行按钮只携带 URL；每次动作都从 service 的最新列表取对象，避免持有过期副本。
    private func smartFolder(for represented: Any?) -> SmartFolder? {
        guard let url = represented as? URL else { return nil }
        return smartFolderService.folders.first {
            $0.url.standardizedFileURL == url.standardizedFileURL
        }
    }

    @objc private func smartFolderTapped(_ sender: NSButton) {
        guard let button = sender as? FFSmartFolderRowButton,
              let folder = smartFolder(for: button.folderURL) else { return }
        requestOpenSmartFolder(folder)
    }

    @objc private func openSmartFolderMenu(_ sender: NSMenuItem) {
        guard let folder = smartFolder(for: sender.representedObject) else { return }
        requestOpenSmartFolder(folder)
    }

    @objc private func revealSmartFolderMenu(_ sender: NSMenuItem) {
        guard let folder = smartFolder(for: sender.representedObject) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder.url])
    }

    /// I3：无法读取行的「在 Finder 中显示」——只有 URL，没有可解析的 SmartFolder。
    @objc private func revealSmartFolderURLMenu(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// I2：「编辑条件…」→ 只发意图（携带发起窗口与文件夹），编辑器由 MainWindowController 打开。
    @objc private func editSmartFolderMenu(_ sender: NSMenuItem) {
        guard let folder = smartFolder(for: sender.representedObject),
              folder.isLossless else { return }
        NotificationCenter.default.post(name: .editSmartFolderRequested, object: window,
                                        userInfo: ["folder": folder])
    }

    @objc private func renameSmartFolderMenu(_ sender: NSMenuItem) {
        guard let folder = smartFolder(for: sender.representedObject) else { return }
        // Wave 4A · W4A-3.2：窗口级 L1 液态玻璃弹窗（内凹输入井 + 两枚胶囊钮）。
        //
        // 旧实现用 `NSAlert.accessoryView` 塞一个裸 NSTextField ——
        // 那个输入框没有井、没有细边，在玻璃底上直接漂浮，与全仓控件风格断裂。
        // 现在输入框坐进内凹井，与快捷键输入、新建文件名的观感统一。
        let service = smartFolderService
        let currentName = folder.name
        let draft = FFGlassDialogDraft()
        draft.text = currentName
        var model = FFGlassDialogModel(
            title: "重命名智能文件夹",
            message: "为「\(currentName)」输入新名称。",
            iconSymbol: "pencil.circle.fill")
        model.well = .text(draft.textBinding, placeholder: "名称")
        model.buttons = [
            .cancel { },
            .primary("重命名") { },
        ]
        FFGlassDialogHost.present(model, scope: .window) { [weak self] index in
            guard index == 1 else { return }
            let newName = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty, newName != currentName else { return }
            do {
                _ = try service.rename(folder, to: newName)
            } catch {
                self?.presentSmartFolderError("无法重命名智能文件夹", error: error)
            }
        }
    }

    @objc private func deleteSmartFolderMenu(_ sender: NSMenuItem) {
        guard let folder = smartFolder(for: sender.representedObject) else { return }
        // Wave 4A · W4A-3.2：窗口级 L1，破坏性操作走红色徽标 + 红色主钮。
        let service = smartFolderService
        var model = FFGlassDialogModel(
            title: "删除「\(folder.name)」？",
            message: "仅从侧栏移除这个智能文件夹，不会删除任何文件。",
            iconSymbol: "trash.fill",
            isDestructive: true)
        model.buttons = [
            .cancel { },
            .destructive("删除") { },
        ]
        FFGlassDialogHost.present(model, scope: .window) { index in
            guard index == 1 else { return }
            service.delete(folder)
        }
    }

    /// 行点击/「打开」菜单：只发意图；object 携带发起窗口，后续任务可据此做窗口级作用域。
    private func requestOpenSmartFolder(_ folder: SmartFolder) {
        NotificationCenter.default.post(name: .openSmartFolderRequested, object: window,
                                        userInfo: ["folder": folder])
    }

    @objc private func addSmartFolderTapped() {
        // 编辑器由 Task 3 的 MainWindowController 打开；这里只发意图。
        NotificationCenter.default.post(name: .createSmartFolderRequested, object: window)
    }

    @objc private func handleSmartFoldersDidChange(_ notification: Notification) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rebuildSmartFolders() }
            return
        }
        rebuildSmartFolders()
    }

    private func presentSmartFolderError(_ message: String, error: Error) {
        // Wave 4A · W4A-2：侧栏智能文件夹的失败回执走窗口级 Toast。
        FFGlassToast.show(kind: .error,
                                        title: message,
                                        message: error.localizedDescription,
                                        scope: .window)
    }

    // 任务 F10-3: 设备区域已迁移至 MainWindowController，SidebarView 不再监听卷挂载/卸载通知（v0.6.6）
    // 原 deinit removeObserver、handleVolumeMount/Unmount、toggleDeviceExpanded、updateDeviceHeaderSummary
    // 已随设备浮层迁移

    // MARK: - Context Menu

    /// 任务 T1: 打开设置窗口（2026-10-19 #7：点击程序名称直达设置里的「关于」分区）
    @objc private func openSettings() {
        NotificationCenter.default.post(name: .openSettings, object: nil,
                                        userInfo: ["section": "about"])
    }

    // MARK: - 工具页（R19-2 D-02/D-03：品牌胶囊 → 侧栏内页面）

    /// 点胶囊进入；再点胶囊或「返回收藏」退出。文件区、活动面板、筛选都不受影响。
    func toggleToolPage() {
        if isToolPageShown {
            closeToolPage()
        } else {
            showToolPage()
        }
    }

    private func showToolPage() {
        guard let context = toolContextProvider?() else { return }
        FFToolRegistry.registerBuiltInsIfNeeded()
        toolPageView?.removeFromSuperview()

        let page = SidebarToolPageView(context: context)
        page.onDismiss = { [weak self] in self?.closeToolPage() }
        addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: brandView.bottomAnchor, constant: 4),
            page.leadingAnchor.constraint(equalTo: leadingAnchor),
            page.trailingAnchor.constraint(equalTo: trailingAnchor),
            page.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        toolPageView = page
        sidebarScrollView.isHidden = true
        isToolPageShown = true
        toolPill.isSelected = true
        onToolPageVisibilityChanged?()
    }

    /// 工具页打开期间，活动面板的选择/目录变化后刷新工具可用性。
    func refreshToolPageContext() {
        guard isToolPageShown, let context = toolContextProvider?() else { return }
        toolPageView?.updateContext(context)
    }

    private func closeToolPage() {
        toolPageView?.removeFromSuperview()
        toolPageView = nil
        sidebarScrollView.isHidden = false
        isToolPageShown = false
        toolPill.isSelected = false
        // P2：返回收藏后把键盘焦点还给胶囊，避免落到整个窗口
        if !toolPill.isHiddenOrHasHiddenAncestor {
            window?.makeFirstResponder(toolPill)
        }
        onToolPageVisibilityChanged?()
    }

    // MARK: - 收藏操作（v0.8.0 P1）

    /// 右键菜单作用的收藏 id：优先取 clickedRow（右键点中的行），其次当前选中行
    private func clickedFavoriteID() -> String? {
        let row = favoritesOutlineView.clickedRow >= 0
            ? favoritesOutlineView.clickedRow
            : favoritesOutlineView.selectedRow
        guard row >= 0,
              case .favorite(let fav)? = favoritesOutlineView.item(atRow: row) as? SidebarItem else {
            return nil
        }
        return fav.id
    }

    /// 当前选中的收藏 id（重排/重校验后恢复选中用）
    private var selectedFavoriteID: String? {
        let row = favoritesOutlineView.selectedRow
        guard row >= 0,
              case .favorite(let fav)? = favoritesOutlineView.item(atRow: row) as? SidebarItem else {
            return nil
        }
        return fav.id
    }

    @objc private func removeFavorite(_ sender: Any?) {
        let id = (sender as? NSMenuItem)?.representedObject as? String ?? clickedFavoriteID()
        guard let favoriteID = id, favoritesStore.remove(id: favoriteID) else { return }
        reloadFavorites()
    }

    @objc private func moveFavoriteUp(_ sender: Any?) {
        let id = (sender as? NSMenuItem)?.representedObject as? String ?? clickedFavoriteID()
        guard let favoriteID = id, let index = favoritesStore.index(of: favoriteID),
              favoritesStore.moveUp(index: index) != nil else { return }
        reloadFavorites(selecting: favoriteID)
    }

    @objc private func moveFavoriteDown(_ sender: Any?) {
        let id = (sender as? NSMenuItem)?.representedObject as? String ?? clickedFavoriteID()
        guard let favoriteID = id, let index = favoritesStore.index(of: favoriteID),
              favoritesStore.moveDown(index: index) != nil else { return }
        reloadFavorites(selecting: favoriteID)
    }

    /// 在新标签页中打开（窗口级动作交由 MainWindowController）
    @objc private func openFavoriteInNewTab(_ sender: Any?) {
        guard let path = (sender as? NSMenuItem)?.representedObject as? String else { return }
        NotificationCenter.default.post(name: .sidebarDidRequestOpenInNewTab,
                                        object: favoritesOutlineView,
                                        userInfo: ["path": path])
    }

    /// 在新窗口中打开
    @objc private func openFavoriteInNewWindow(_ sender: Any?) {
        guard let path = (sender as? NSMenuItem)?.representedObject as? String else { return }
        NotificationCenter.default.post(name: .sidebarDidRequestOpenInNewWindow,
                                        object: favoritesOutlineView,
                                        userInfo: ["path": path])
    }

    /// 显示简介
    @objc private func showFavoriteInfo(_ sender: Any?) {
        guard let path = (sender as? NSMenuItem)?.representedObject as? String else { return }
        NotificationCenter.default.post(name: .sidebarDidRequestShowFavoriteInfo,
                                        object: favoritesOutlineView,
                                        userInfo: ["path": path])
    }

    // MARK: - 收藏刷新与校验

    /// 重建收藏 outline：展开分区、同步内容高度、按需恢复选中（不触发导航）
    /// 强调色变更后刷新选中态（选中底色由 FFSidebarRowView 自绘，需重载行才重绘）
    func refreshSelectionAppearance() {
        favoritesOutlineView?.reloadData()
        needsDisplay = true
    }

    // MARK: - N00（2026-12-02）主窗焦点目录 → 侧栏高亮

    /// 主窗当前焦点目录（由 MainWindowController 在切卡 / 换绑 / 导航后写入）。
    private(set) var focusPathForTesting: String?

    /// N00 测试钩子：当前侧栏高亮行对应的路径（未高亮为 nil）。
    var sidebarSelectedPathForTesting: String? { sidebarModel.selectedPath }
    var highlightedTagIdsForTesting: Set<String> { highlightedTagIds }
    var sidebarTagsForTesting: [FFSidebarTagRow] { sidebarModel.tags }
    /// N00 测试钩子：收藏条数（验证「拖入目录才加收藏、拖入文件不加」）。
    var favoriteCountForTesting: Int { favoritesStore.items.count }
    /// N00 测试钩子：收藏里是否含某路径。
    func favoriteContainsForTesting(path: String) -> Bool {
        favoritesStore.items.contains { $0.path == path }
    }
    /// N00 测试钩子：按路径移除收藏（测试自己加的收藏必须自己收干净）。
    func removeFavoriteForTesting(path: String) {
        for item in favoritesStore.items where item.path == path {
            favoritesStore.remove(id: item.id)
        }
        reloadFavorites()
    }

    /// 把焦点卡片的目录同步到 SwiftUI 侧栏高亮。
    ///
    /// 真机缺陷：切焦点到右卡（桌面）后侧栏仍亮着上一张卡的目录。
    /// 根因是 `setSelectedPath` 只有「点侧栏」三个调用点，主窗导航从不回写。
    /// 这里做成唯一出口：任意目录进来都先经 view model 映射成侧栏真实行，
    /// 不在侧栏（例如进了某个子目录）就整体清空高亮 —— 与访达一致。
    func syncFocusSelection(path: String?) {
        focusPathForTesting = path
        sidebarHost?.syncFocusPath(path)
    }

    private func reloadFavorites(selecting favoriteID: String? = nil) {
        if sidebarHost == nil || MainWindowController.isRunningTests {
            favoritesOutlineView.reloadData()
            // 分区为 group item，需显式展开才会显示子行
            favoritesOutlineView.expandItem(nil, expandChildren: true)
            favoritesOutlineView.explicitContentHeight = favoritesDataSource.contentHeight
            if let favoriteID = favoriteID {
                selectFavorite(id: favoriteID)
            }
        }
        syncSidebarModel()
    }

    /// 按收藏 id 定位并选中（抑制导航副作用）
    private func selectFavorite(id: String) {
        for row in 0..<favoritesOutlineView.numberOfRows {
            guard case .favorite(let fav)? = favoritesOutlineView.item(atRow: row) as? SidebarItem else { continue }
            guard fav.id == id else { continue }
            favoritesDataSource.suppressSelectionNotification = true
            favoritesOutlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            favoritesDataSource.suppressSelectionNotification = false
            return
        }
    }

    /// Enter / 双击激活当前选中收藏
    private func navigateToSelectedFavorite() {
        guard let favoriteID = selectedFavoriteID,
              let favorite = favoritesStore.favorite(id: favoriteID) else { return }
        guard !favoritesStore.isMissing(id: favoriteID) else {
            NSSound.beep()
            return
        }
        let entry = FileEntry(path: favorite.path, name: favorite.name, isDirectory: true)
        NotificationCenter.default.post(name: .sidebarDidSelectDirectory,
                                        object: favoritesOutlineView,
                                        userInfo: ["entry": entry])
    }

    /// 后台校验收藏路径可用性（去抖 500ms，避免与首屏渲染争用主线程）
    private func validateFavoritesAvailability() {
        let store = favoritesStore
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
            var result: [String: FavoriteAvailability] = [:]
            for item in store.items {
                result[item.id] = FileManager.default.fileExists(atPath: item.path) ? .available : .missing
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                for (id, state) in result {
                    store.setAvailability(state, for: id)
                }
                self.reloadFavorites(selecting: self.selectedFavoriteID)
            }
        }
    }

    /// 卷挂载/卸载后重新校验（外置卷重插后失效收藏自动恢复，不删除）
    private func handleVolumesChanged() {
        validateFavoritesAvailability()
        // 2026-10-18 #4：位置分区随卷变化刷新
        refreshPlaces()
    }

    @objc private func handleVolumeEjected(_ notification: Notification) {
        handleVolumesChanged()
    }

    /// 统一推出出口（04-2）：成功与失败均给明确 L4 Toast 反馈，绝不静默吞错。
    private func ejectVolume(atPath path: String) {
        let volumeName = FFVolumeDisplayName.displayName(forPath: path)
        FFVolumeEjectService.shared.ejectVolume(atPath: path) { [weak self] result in
            switch result {
            case .success:
                FFDebug.log("[SIDEBAR] 已推出 path=\(path)")
                FFGlassToast.show(
                    kind: .success,
                    title: "已安全推出「\(volumeName)」",
                    message: nil,
                    scope: .window)
                self?.handleVolumesChanged()
            case .failure(let error):
                NSSound.beep()
                FFDebug.log("[SIDEBAR] 推出失败 path=\(path) reason=\(error.userMessage)")
                FFGlassDialogPresenter.shared.presentAlert(
                    title: "无法推出「\(volumeName)」",
                    message: error.userMessage,
                    iconSymbol: "eject.circle.fill",
                    scope: .window)
            }
        }
    }

    // MARK: - 位置分区（2026-10-18 #4）

    /// 后台加载设备列表，回调在主线程重建行（采集期间保留上次结果，不闪烁）
    private func refreshPlaces() {
        placesDataSource.loadDevices { [weak self] in
            self?.rebuildPlaceRows()
        }
    }

    private func rebuildPlaceRows() {
        guard sidebarHost == nil || MainWindowController.isRunningTests else {
            syncSidebarModel()
            return
        }
        defer { syncSidebarModel() }
        placesRowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for dev in placesDataSource.devices {
            let row = makePlaceRow(dev)
            placesRowsStack.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(equalToConstant: SidebarMetrics.deviceRowHeight),
                row.widthAnchor.constraint(equalTo: placesRowsStack.widthAnchor),
            ])
        }
    }

    /// 设备行复用 DeviceCellView（图标 + 名称 + 可用空间 + 悬停气泡），点击在活动面板打开该卷根目录
    private func makePlaceRow(_ dev: DeviceItem) -> NSView {
        let cell = DeviceCellView()
        cell.configure(dev: dev, extInfo: placesDataSource.deviceExtendedInfo[dev.path])
        cell.identifier = NSUserInterfaceItemIdentifier(dev.path)
        cell.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(handlePlaceRowClick(_:))))
        // B2 §3.2：可移除/网络卷提供右键「推出」（v0.8.1 Task 3.2 · C-06 骨架）
        if FFSidebarDevicePolicy.canEject(dev) {
            let menu = NSMenu()
            let eject = NSMenuItem(title: FFDynamicContextMenuBuilder.Titles.eject,
                                   action: #selector(ejectPlace(_:)), keyEquivalent: "")
            eject.target = self
            eject.representedObject = dev.path
            menu.addItem(eject)
            cell.menu = menu
        }
        return cell
    }

    /// T10（Plan 07）：右键废纸篓行「打开」——导航到 ~/.Trash。
    @objc private func openTrashPlace(_ sender: Any?) {
        let trash = FFAliasHelper.trashPath
        let entry = FileEntry(path: trash, name: FFNaming.trashDisplayName, isDirectory: true)
        NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: self,
                                        userInfo: ["entry": entry, "path": trash])
    }

    /// T10（Plan 07）· 清倒废纸篓：强制 `.critical` 二次确认后逐项 removeItem。
    ///
    /// 三条安全约束：默认焦点在「取消」、破坏性按钮 `hasDestructiveAction`、
    /// 无窗口时不执行（宁可不做也不在无确认下删数据）。
    /// 后台逐项删，汇总失败项（SIP / 权限）后回主线程提示 —— 不静默吞掉。
    @objc private func emptyTrashPlace(_ sender: Any?) {
        let trash = FFAliasHelper.trashPath
        guard let window else { NSSound.beep(); return }
        // Wave 4A · W4A-3.2：窗口级 L1，破坏性主钮（红），默认焦点在取消。
        _ = window
        var model = FFGlassDialogModel(
            title: "确定要永久清倒废纸篓中的所有项目吗？",
            message: "此操作无法撤销。",
            iconSymbol: "trash.slash.fill",
            isDestructive: true)
        model.buttons = [
            .cancel { },
            .destructive(FFNaming.trashDisplayName == "废纸篓" ? "清倒废纸篓" : "清倒") { },
        ]
        model.blocksScrimDismiss = true
        FFGlassDialogHost.present(model, scope: .window) { [weak self] index in
            guard index == 1 else { return }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: trash)) ?? []
            DispatchQueue.global(qos: .userInitiated).async {
                var failures: [String] = []
                for name in names {
                    let path = (trash as NSString).appendingPathComponent(name)
                    do {
                        try FileManager.default.removeItem(atPath: path)
                    } catch {
                        failures.append(name)
                    }
                }
                try? CoreBridge.shared.invalidateCache(path: trash)
                NotificationCenter.default.post(name: .fileSystemDidChange, object: nil,
                                                userInfo: ["paths": [trash]])
                DispatchQueue.main.async {
                    guard let self, !failures.isEmpty, let window = self.window else { return }
                    let detail = failures.prefix(10).joined(separator: "\n")
                    FFGlassToast.show(
                        kind: .warning,
                        title: "部分项目未能清倒（\(failures.count) 项）",
                        message: "因权限或系统保护无法删除",
                        scope: .window,
                        actionTitle: "查看详情"
                    ) {
                        FFGlassDialogPresenter.shared.presentAlert(
                            title: "未能清倒的项目",
                            message: detail,
                            iconSymbol: "exclamationmark.triangle.fill",
                            scope: .window)
                    }
                }
            }
        }
    }

    @objc private func ejectPlace(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        ejectVolume(atPath: path)
    }

    @objc private func handlePlaceRowClick(_ sender: NSClickGestureRecognizer) {
        guard let path = sender.view?.identifier?.rawValue else { return }
        let name = (path as NSString).lastPathComponent
        let entry = FileEntry(path: path, name: name.isEmpty ? path : name, isDirectory: true)
        // 复用收藏导航通知：MainWindowController 收到后在活动面板打开该路径
        NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: self, userInfo: ["entry": entry])
    }

    // 2026-10-21：单/双窗口切换已迁到全局顶栏。

    @objc private func removeTag(_ sender: NSMenuItem?) {
        guard let tagId = sender?.representedObject as? String else { return }
        handleTagDeletion(tagId: tagId)
    }

    /// 删除标签的完整流程：确认 + 后台清理所有文件上的该标签 + 完成后更新侧栏。
    /// 仅从侧栏移除条目是不够的——文件上的 xattr 会残留，重开目录标签又会出现。
    private func handleTagDeletion(tagId: String) {
        guard let tag = tagsDataSource.allTags().first(where: { $0.id == tagId }) else { return }
        guard let hostWindow = window else {
            // 没有窗口时（理论上不会发生）退化为只删侧栏条目，至少不让菜单失效
            tagsDataSource.removeTag(id: tagId)
            tagFlowView.updateTags(tagsDataSource.allTags())
            syncSidebarModel()
            return
        }
        TagRemovalCoordinator.begin(tag: tag, in: hostWindow) { [weak self] _ in
            guard let self else { return }
            self.tagsDataSource.removeTag(id: tagId)
            self.tagFlowView.updateTags(self.tagsDataSource.allTags())
            self.syncSidebarModel()
        }
    }

    /// Plan 10B-Fix · T4：磁盘快照落库 → 重载卷容量（后台采集，主线程只替换数据源）。
    ///
    /// 与底坞同源：两边都监听 `FFDiskSpaceProvider.didUpdateNotification`，
    /// 因此「侧栏 64.0 GB / 底坞 65.6 GB」这种跨面板数字漂移在结构上不可能再出现。
    @objc private func handleDiskSpaceSnapshotUpdated(_ note: Notification) {
        // 只在真的已经显示过卷行后重读：首帧那轮由 `refreshPlaces()` 自己负责，
        // 否则会与它撞成两次并发 `listVolumes`（Rust 侧会 spawn 两组 mount/df）。
        guard !placesDataSource.devices.isEmpty else { return }
        refreshPlaces()
    }

    /// 标签数据源刷新后更新标签流视图显示
    @objc private func refreshTagDisplay() {
        tagFlowView.updateTags(tagsDataSource.allTags())
        syncSidebarModel()
    }

    /// 更新标签计数（DESIGN-SPEC §5.2）。
    /// 由 MainWindowController 在活动面板目录/内容变化后推送，key 为标签名。
    /// 空字典表示「本目录不统计」（超上限或统计失败），侧栏不显示数字。
    func updateTagCounts(_ counts: [String: Int]) {
        tagCounts = counts
        tagFlowView.updateCounts(counts)
        syncSidebarModel()
    }

    /// 任务 F11-8: 处理面板标签筛选变化通知，更新标签行高亮。
    /// userInfo["tagFilter"] 为当前活动面板的 tagFilter（Tag 或 nil），用于高亮对应标签行。
    /// Q04：内置插件开关广播。只改一个布尔并重灌快照，不重建侧栏视图树。
    @objc private func handlePluginsDidChange(_ notification: Notification) {
        let enabled = FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.dropStackID)
        guard sidebarModel.dropStackPluginEnabled != enabled else { return }
        sidebarModel.dropStackPluginEnabled = enabled
        sidebarHost?.refresh()
        syncSidebarModel()
    }

    @objc private func handlePaneTagFilterChanged(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的筛选变化（object=所属窗口），
        // object 为 nil 时兼容旧 poster。避免 A 窗口的面板激活高亮到 B 窗口侧边栏。
        if let owner = notification.object as? NSWindow, !(owner === window) { return }
        if let tagFilters = notification.userInfo?["tagFilters"] as? [Tag] {
            highlightedTagIds = Set(tagFilters.map(\.id))
            syncSidebarModel()
            tagFlowView.setHighlightedTagIds(Set(tagFilters.map(\.id)))
        } else if let tagFilter = notification.userInfo?["tagFilter"] as? Tag {
            highlightedTagIds = [tagFilter.id]
            syncSidebarModel()
            tagFlowView.setHighlightedTagIds([tagFilter.id])
        } else {
            highlightedTagIds = []
            syncSidebarModel()
            tagFlowView.setHighlightedTagIds([])
        }
    }

    /// 任务 F11-8: 清理通知观察者（§5.17 第二批：noteTokens deinit 自动清理）

    /// 添加收藏夹（供外部调用）
    func addFavorite(name: String, path: String) {
        let favorite = favoritesStore.add(name: name, path: path)
        // 新增项立即可用（路径刚由用户选中/拖入，无需等待异步校验）
        favoritesStore.setAvailability(.available, for: favorite.id)
        reloadFavorites(selecting: favorite.id)
    }


    /// 返回侧边栏所有标签（供 TagSelectorDialog 使用，确保文件标签对话框显示用户自定义标签）
    func allSidebarTags() -> [Tag] {
        return tagsDataSource.allTags()
    }

    // MARK: - Create Tag Dialog

    @objc private func showCreateTagDialog() {
        guard let window = self.window else { return }
        // v0.7.4 项 1：统一改用共享模块 FFCreateTagDialog（预设色块 + 自定义系统颜色选择器）
        FFCreateTagDialog.showCreateTagDialogAndSave(on: window) { [weak self] _ in
            guard let self = self else { return }
            self.tagFlowView.updateTags(self.tagsDataSource.allTags())
            self.syncSidebarModel()
        }
    }

    // MARK: - Refresh

    // 任务 F10-3: 设备刷新逻辑（refreshDevices/updateDeviceHeight）已迁移至 MainWindowController 浮层（v0.6.6）
    //
    // v0.8.0 P1: updateFavoritesHeight / updateTagsHeight 与两条定高约束一并移除。
    // 高度改由内容驱动（outline.intrinsicContentSize + TagFlowView.intrinsicContentSize），
    // 收藏 20+ 项时侧边栏整体滚动，不再出现"定高溢出重叠"与"required 约束瞬态无解"。
}

// MARK: - SidebarView + NSMenuDelegate

extension SidebarView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard menu === favoritesOutlineView.menu else { return }
        // 收藏夹右键菜单：分区标题行/空态行不弹业务菜单
        guard let favoriteID = clickedFavoriteID(),
              let index = favoritesStore.index(of: favoriteID) else { return }
        let missing = favoritesStore.isMissing(id: favoriteID)

        let removeItem = menu.addItem(withTitle: "从边栏中移除",
                                      action: #selector(removeFavorite(_:)), keyEquivalent: "")
        removeItem.target = self
        removeItem.representedObject = favoriteID

        menu.addItem(.separator())

        // v0.8.1 Task 3.2：文案统一为「在新卡片中打开」
        let newTabItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.openInNewCard,
                                      action: #selector(openFavoriteInNewTab(_:)), keyEquivalent: "")
        newTabItem.target = self
        newTabItem.representedObject = favoritePath(for: favoriteID)
        // 使用应用内标签条；window.tabbingMode 被故意设为 .disallowed，不能据此禁用此入口。
        newTabItem.isEnabled = !missing

        let newWindowItem = menu.addItem(withTitle: "在新窗口中打开",
                                         action: #selector(openFavoriteInNewWindow(_:)), keyEquivalent: "")
        newWindowItem.target = self
        newWindowItem.representedObject = favoritePath(for: favoriteID)
        newWindowItem.isEnabled = !missing

        let infoItem = menu.addItem(withTitle: "显示简介",
                                    action: #selector(showFavoriteInfo(_:)), keyEquivalent: "")
        infoItem.target = self
        infoItem.representedObject = favoritePath(for: favoriteID)
        infoItem.isEnabled = !missing

        menu.addItem(.separator())

        let upItem = menu.addItem(withTitle: "上移",
                                  action: #selector(moveFavoriteUp(_:)), keyEquivalent: "")
        upItem.target = self
        upItem.representedObject = favoriteID
        upItem.isEnabled = index > 0

        let downItem = menu.addItem(withTitle: "下移",
                                    action: #selector(moveFavoriteDown(_:)), keyEquivalent: "")
        downItem.target = self
        downItem.representedObject = favoriteID
        downItem.isEnabled = index < favoritesStore.items.count - 1
    }

    private func favoritePath(for id: String) -> String? {
        favoritesStore.favorite(id: id)?.path
    }
}

// MARK: - TagColorHolder (颜色选择辅助类)

private class TagColorHolder: NSObject {
    private let colors: [String]
    private(set) var selectedHex: String
    /// 颜色圆点引用数组（纯视图无 tag，用数组下标定位点击的 dot）
    var dotDots: [NSView] = []

    init(colors: [String]) {
        self.colors = colors
        self.selectedHex = colors.first ?? FFTagColorPalette.defaultHex
        super.init()
    }

    @objc func selectDot(_ sender: NSClickGestureRecognizer) {
        guard let dot = sender.view, let idx = dotDots.firstIndex(of: dot), idx < colors.count else { return }
        selectedHex = colors[idx]
        // 更新选中边框
        for (i, d) in dotDots.enumerated() {
            d.layer?.borderWidth = (i == idx) ? 2 : 0
        }
    }
}

// MARK: - SidebarDataSourceBase

/// 任务 F10-3: 改为 internal 可见性，因 DeviceSidebarDataSource 需被 MainWindowController 复用（v0.6.6）
class SidebarDataSourceBase: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {

    /// 点击「添加标签」按钮的回调
    var onCreateTagTapped: (() -> Void)?

    /// 点击「添加收藏夹」按钮的回调（A1 后收藏夹标题不再有+按钮，保留以兼容）
    var onCreateFavoriteTapped: (() -> Void)?

    /// v0.8.0 P1: 程序化选中（重排后恢复选中）不应触发导航
    var suppressSelectionNotification = false

    /// B2：选中行加粗重绘用（记录上一次选中行）
    private var lastSidebarSelectedRow = -1

    /// v0.8.0 P1: 导航许可判定（失效收藏返回 false，点击/Enter 均无动作）
    var isItemNavigable: ((SidebarItem) -> Bool)?

    @objc func handleCreateTagButton() {
        onCreateTagTapped?()
    }

    @objc func handleCreateFavoriteButton() {
        onCreateFavoriteTapped?()
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        // 无 section 层级，收藏项均为叶子节点
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        return true
    }

    // MARK: - 自定义行视图（自绘选中高亮）

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let rowID = NSUserInterfaceItemIdentifier("SidebarRow")
        let row = (outlineView.makeView(withIdentifier: rowID, owner: self) as? FFSidebarRowView)
            ?? FFSidebarRowView()
        row.identifier = rowID
        return row
    }

    // MARK: - Collapse Control

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        return false
    }

    // MARK: - Shared Cell Rendering

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cellID = NSUserInterfaceItemIdentifier("SidebarCell")
        let cell = (outlineView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView)
            ?? NSTableCellView()
        cell.identifier = cellID

        // 清除旧子视图与引用
        cell.subviews.forEach { $0.removeFromSuperview() }
        cell.imageView = nil
        cell.textField = nil

        // 标签：药丸样式（自定义布局）
        if case .tag(let tag) = item as? SidebarItem {
            configureTagPill(cell: cell, tag: tag)
            return cell
        }

        // 设备：由 DeviceSidebarDataSource 子类覆盖处理（使用 DeviceCellView）
        // 基类不再处理设备 cell，避免与子类的 DeviceCellView 冲突
        if case .device = item as? SidebarItem {
            // 子类应已覆盖此方法处理设备项；若执行到这里则返回空 cell
            return cell
        }

        // 默认布局：图标 + 文字（收藏夹项）
        let textField = NSTextField(labelWithString: "")
        let itemRow = outlineView.row(forItem: item)
        let selected = itemRow >= 0 && outlineView.selectedRow == itemRow
        textField.font = FFDesign.Font.system( NSFont.systemFontSize,
                                         weight: selected ? .semibold : .regular)
        textField.textColor = NSColor.labelColor
        textField.lineBreakMode = .byTruncatingTail
        textField.translatesAutoresizingMaskIntoConstraints = false

        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(imageView)
        cell.addSubview(textField)
        cell.imageView = imageView
        cell.textField = textField

        NSLayoutConstraint.activate([
            // 修复问题 1（访达风格内缩）：图标不再贴行最左边（+0），改为往里缩 6pt。
            // 蓝色高亮（FFSidebarRowView.drawSelection）左右各内缩 3pt，是"飘在侧边栏中间"的圆角块。
            // 图标在 +6pt 即落在高亮内部（高亮左缘 +3pt 到图标左缘 +6pt 之间留 3pt 蓝边），
            // 与 macOS 访达侧边栏一致；文字本就在 trailing -6pt（高亮右缘内侧）。
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: SidebarMetrics.rowIconSize),
            imageView.heightAnchor.constraint(equalToConstant: SidebarMetrics.rowIconSize),
            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 8),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])

        // 收藏夹项：文本填充至右侧
        textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6).isActive = true

        switch item as? SidebarItem {
        case .favorite(let fav):
            textField.stringValue = fav.name
            // T13: 侧边栏条目无障碍标签（名称 + 选中状态）
            let isSelected = outlineView.selectedRowIndexes.contains(outlineView.row(forItem: item))
            cell.setAccessibilityLabel(FileEntryAccessibility.sidebarLabel(name: fav.name, isSelected: isSelected))
            // 任务 F10-4: 修正 F4 错误 - 收藏夹改回彩色真实图标（v0.6.6）
            // F4 错误地改为蓝色模板 SF Symbols，应使用 NSWorkspace 真实位置图标
            // 放大对齐访达 20pt，contentTintColor = nil 保留彩色（移除 F4 的 controlAccentColor）
            // B-06（v0.8.0）：标准位置改用专属彩色图标——系统文件夹图标在 20pt 下
            // 内嵌符号几乎不可见，桌面/文稿/下载/应用程序看起来完全一样。
            // 非标准位置仍回退真实文件图标（B-05 不变）。
            // 2026-11-26：直接按槽位边长（16pt）画，不再先出 20pt 再被 imageView 缩小。
            // 缩小会让字形边缘糊掉，且 SF Symbol 的 pointSize 与可见尺寸不成正比。
            // G03：外观显式传入 —— 离屏绘制时 .labelColor 会按当时上下文解析，
            // 深色侧栏里画出浅色墨迹就等于三枚图标隐身。
            let isDarkSidebar = cell.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if let standard = FFStandardLocationIcon.icon(forPath: fav.path,
                                                         side: SidebarMetrics.rowIconSize,
                                                         isDark: isDarkSidebar) {
                imageView.image = standard
            } else if ProcessInfo.processInfo.environment["FF_SKIP_SIDEBAR_ICONS"] == "1" {
                // 测试宿主：收藏夹可能指向慢卷/网络路径，NSWorkspace 同步查图标
                // 会卡住主线程布局；测试只关心布局与命中，不需要真实图标。
                imageView.image = NSImage(named: NSImage.folderName)
            } else {
                // **W5-0.7**：**清零主线程同步 `NSWorkspace.shared.icon(forFile:)`**。
                //
                // 这条路径在慢外置盘 / 网络卷 / TCC 未授权位置上单次可达数十毫秒，
                // 而它跑在侧栏**每一行**的 `configure` 里 —— 侧栏一展开就把主线程拖住。
                // 现在：主线程只读内存缓存（纯查表），未命中先给 SF Symbol 兜底，
                // 真图由后台队列回填后刷新该行。
                let iconSide = SidebarMetrics.rowIconSize
                if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: fav.path,
                                                                            pointSize: iconSide) {
                    imageView.image = cached
                } else {
                    // 未命中缓存：先给 SF Symbol 兜底（立即可见、无 I/O），后台回填真图。
                    //
                    // 回填不做 per-cell 路径校验：侧栏行是 `NSTableCellView` 复用，
                    // 而每次 `configure` 都会重设 `imageView.image`（缓存命中路径），
                    // 即使用户滚动复用了这一行，下一帧也会被正确图覆盖。
                    // 反之若在这里加不可靠的身份判断，反而可能永远不替换。
                    imageView.image = FFIcon.image(.folder, size: iconSide)
                    ThumbnailManager.shared.fetchWorkspaceIcon(for: fav.path,
                                                               pointSize: iconSide) { [weak imageView] image in
                        guard let imageView, let image else { return }
                        imageView.image = image
                    }
                }
            }
            imageView.contentTintColor = nil

        default:
            textField.stringValue = ""
        }

        return cell
    }

    // MARK: - Row Height

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        // B9: 设备行单行高度 28pt
        if case .device = item as? SidebarItem {
            return 28
        }
        // 收藏夹项目行 28pt
        return 28
    }

    // MARK: - Tag Pill (药丸样式，圆角背景 + 圆点 + 文字)

    /// 标签药丸：圆角胶囊背景 + 8x8 圆点 + 文字，宽度自适应内容
    /// 虽然保持行式布局，但视觉上呈现为药丸样式（接近设计稿 ff-pill-tag）
    private func configureTagPill(cell: NSTableCellView, tag: Tag) {
        // 清除旧子视图（处理 cell 复用，避免累积）
        cell.subviews.forEach { $0.removeFromSuperview() }
        cell.textField = nil
        cell.imageView = nil

        // 药丸容器（圆角背景）
        let pillContainer = FFContinuousCornerView()
        pillContainer.wantsLayer = true
        pillContainer.layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor,
                                                            in: cell.effectiveAppearance)
        pillContainer.continuousCornerRadius = 12  // 胶囊圆角（连续曲率）
        pillContainer.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(pillContainer)

        // 圆点（8x8）：空 hex = 无色，用中性灰而不是回退成蓝色。
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = ffLayerColor(NSColor(hex: tag.color)
                                                  ?? FFTagColorPalette.nsColor(for: tag.colorIndex)
                                                  ?? NSColor.secondaryLabelColor,
                                                  in: cell.effectiveAppearance)
        dot.layer?.ff_applyContinuousCorner(4)
        dot.translatesAutoresizingMaskIntoConstraints = false
        pillContainer.addSubview(dot)

        // 文字
        let label = NSTextField(labelWithString: tag.name)
        label.font = FFDesign.Text.caption
        label.textColor = NSColor.labelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        pillContainer.addSubview(label)
        cell.textField = label

        // 计算文字宽度以自适应药丸宽度
        let textWidth = (tag.name as NSString).size(withAttributes: [.font: label.font!]).width

        NSLayoutConstraint.activate([
            // pillContainer 左对齐，宽度 = 左padding(10) + dot(8) + gap(6) + text + 右padding(10)
            pillContainer.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            pillContainer.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            pillContainer.widthAnchor.constraint(equalToConstant: 10 + 8 + 6 + ceil(textWidth) + 10),
            pillContainer.heightAnchor.constraint(equalToConstant: 24),

            dot.leadingAnchor.constraint(equalTo: pillContainer.leadingAnchor, constant: 10),
            dot.centerYAnchor.constraint(equalTo: pillContainer.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),

            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: pillContainer.centerYAnchor),
        ])
    }

    // MARK: - Selection

    func outlineViewSelectionDidChange(_ notification: Notification) {
        // v0.8.0 P1: 程序化恢复选中（拖拽重排/后台校验后）不得触发导航
        guard !suppressSelectionNotification else { return }
        guard let outlineView = notification.object as? NSOutlineView else { return }
        let selectedRow = outlineView.selectedRow
        // B2 §3.2：选中行文字半粗体——重绘旧/新行，视图回调按选中态取字重。
        if lastSidebarSelectedRow >= 0, lastSidebarSelectedRow != selectedRow,
           lastSidebarSelectedRow < outlineView.numberOfRows {
            outlineView.reloadData(forRowIndexes: IndexSet(integer: lastSidebarSelectedRow),
                                   columnIndexes: IndexSet(integer: 0))
        }
        if selectedRow >= 0, selectedRow < outlineView.numberOfRows {
            outlineView.reloadData(forRowIndexes: IndexSet(integer: selectedRow),
                                   columnIndexes: IndexSet(integer: 0))
        }
        lastSidebarSelectedRow = selectedRow
        guard selectedRow >= 0 else { return }

        let item = outlineView.item(atRow: selectedRow)
        guard let sidebarItem = item as? SidebarItem else { return }
        // 失效收藏拦截（灰显项点击不作导航）
        if let isNavigable = isItemNavigable, !isNavigable(sidebarItem) { return }

        switch sidebarItem {
        case .favorite(let fav):
            let entry = FileEntry(path: fav.path, name: fav.name, isDirectory: true)
            // Wave2 P0-4（多窗口）：object 携带发起选择的 outlineView（本窗口视图），
            // entry 移入 userInfo，接收方按视图归属过滤本窗口通知（避免 A 窗口点击导航到 B 窗口）。
            // 注意：不能发数据源对象（NSObject 非 NSView）——接收方 isOwnSidebarNotification
            // 的视图归属判定会 cast 失败而误杀本窗口导航（「收藏无法点开」根因）
            NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: outlineView,
                                            userInfo: ["entry": entry])
        case .device(let dev):
            let entry = FileEntry(path: dev.path, name: dev.name, isDirectory: true)
            // B10: 同时附带 userInfo，便于新监听者按需读取；object 携带发起选择的 outlineView（本窗口视图）
            NotificationCenter.default.post(name: .sidebarDidSelectDirectory, object: outlineView,
                                            userInfo: ["entry": entry, "path": dev.path])
        case .tag:
            // 标签点击可选不做导航（未来可筛选同名标签文件）
            break
        }
    }
}

// MARK: - FavoritesSidebarDataSource（收藏分区，v0.8.0 P1 分区模型）

/// 收藏分区数据源
///
/// 结构：root → [「个人收藏」分区标题节点] → [收藏项… / 空态引导行]
/// - 分区标题为 group item：不折叠、不可选中、行高 22pt（访达样式）
/// - 收藏项行高 28pt；失效项灰显但保留（外置卷重插后自动恢复）
/// - 内部拖拽走自定义粘贴板类型，与外部文件拖拽区分（外部文件夹=添加收藏）
private final class FavoritesSidebarDataSource: SidebarDataSourceBase {

    /// 内部重排的粘贴板类型
    static let dragType = NSPasteboard.PasteboardType("com.flowfinder.sidebar.favorite")

    let store: SidebarFavoritesStore

    /// 收藏集合变化回调（增删/重排/外部拖入后通知 SidebarView 重建 outline）
    var onFavoritesChanged: (() -> Void)?

    private let favoritesSection = SidebarSectionNode(kind: .favorites)
    private let emptyHint = SidebarEmptyHintNode(text: "拖入文件夹以添加收藏")

    init(store: SidebarFavoritesStore) {
        self.store = store
        super.init()
        // 失效收藏不导航（灰显项点击/Enter 均无动作）
        isItemNavigable = { [weak self] item in
            guard let self = self, case .favorite(let fav) = item else { return true }
            return !self.store.isMissing(id: fav.id)
        }
    }

    /// outline 内容高度（分区标题 + 收藏行 / 空态行）
    var contentHeight: CGFloat {
        let body = store.items.isEmpty
            ? SidebarMetrics.emptyHintHeight
            : CGFloat(store.items.count) * SidebarMetrics.rowHeight
        return SidebarMetrics.sectionHeaderHeight + body
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        // root 只有一个分区；分区下为收藏项（空收藏时显示一行引导）
        guard let item = item else { return 1 }
        if item is SidebarSectionNode {
            return max(store.items.count, 1)
        }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard item is SidebarSectionNode else { return favoritesSection }
        if store.items.isEmpty { return emptyHint }
        return SidebarItem.favorite(store.items[index])
    }

    override func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is SidebarSectionNode
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        item is SidebarSectionNode
    }

    override func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        // 分区标题与空态行不可选中
        item is SidebarItem
    }

    override func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        if item is SidebarSectionNode { return SidebarMetrics.sectionHeaderHeight }
        if item is SidebarEmptyHintNode { return SidebarMetrics.emptyHintHeight }
        return SidebarMetrics.rowHeight
    }

    // MARK: - NSOutlineViewDelegate（分区 / 空态 / 失效渲染）

    override func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let section = item as? SidebarSectionNode {
            return makeSectionHeaderCell(title: section.kind.title)
        }
        if let hint = item as? SidebarEmptyHintNode {
            return makeEmptyHintCell(text: hint.text)
        }
        // 收藏项沿用基类「图标 + 文字」布局，再叠加失效态
        let baseCell = super.outlineView(outlineView, viewFor: tableColumn, item: item)
        if case .favorite(let fav)? = item as? SidebarItem, let cell = baseCell as? NSTableCellView {
            let missing = store.isMissing(id: fav.id)
            cell.imageView?.alphaValue = missing ? 0.4 : 1.0
            cell.textField?.textColor = missing ? NSColor.secondaryLabelColor : NSColor.labelColor
            cell.toolTip = missing ? "找不到该文件夹" : fav.path
        }
        return baseCell
    }

    /// 分区标题 cell：11pt medium 次级色，左缘与收藏图标对齐
    private func makeSectionHeaderCell(title: String) -> NSView {
        let cellID = NSUserInterfaceItemIdentifier("SidebarSectionCell")
        let cell = NSTableCellView()
        cell.identifier = cellID
        cell.subviews.forEach { $0.removeFromSuperview() }

        let label = NSTextField(labelWithString: title)
        label.font = FFDesign.Font.system(11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label

        NSLayoutConstraint.activate([
            // NSOutlineView 会给组行额外 16pt 缩进（即使 indentationPerLevel=0），
            // 组标题因此比普通行右移 16pt。这里用 -10 抵消（6 − 16），
            // 使「个人收藏」与「位置」「标签」三个外置标题落在同一 x（实测均 290）。
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: -10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
        ])
        cell.setAccessibilityElement(true)
        cell.setAccessibilityRole(.group)
        cell.setAccessibilityLabel(title)
        return cell
    }

    /// 空态引导 cell：次级色小字，不可选中
    private func makeEmptyHintCell(text: String) -> NSView {
        let cellID = NSUserInterfaceItemIdentifier("SidebarEmptyHintCell")
        let cell = NSTableCellView()
        cell.identifier = cellID
        cell.subviews.forEach { $0.removeFromSuperview() }

        let label = NSTextField(labelWithString: text)
        label.font = FFDesign.Text.sm
        label.textColor = FFVisualTokens.hint
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: - 拖拽（外部添加 + 内部重排）

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard case .favorite(let fav)? = item as? SidebarItem else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(fav.id, forType: Self.dragType)
        return pasteboardItem
    }

    func outlineView(_ outlineView: NSOutlineView,
                     validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?,
                     proposedChildIndex index: Int) -> NSDragOperation {
        // 内部重排：必须落在分区内且给出明确插入位置（落在行上=重新排序的父级调整，忽略）
        if info.draggingPasteboard.availableType(from: [Self.dragType]) != nil {
            guard store.items.count > 1, index != NSOutlineViewDropOnItemIndex else { return [] }
            let target = (item as? SidebarSectionNode) != nil ? item : favoritesSection
            outlineView.setDropItem(target, dropChildIndex: min(max(index, 0), store.items.count))
            return .move
        }
        // 外部拖拽：仅接受文件 URL（是否文件夹由 acceptDrop 过滤）
        guard info.draggingPasteboard.types?.contains(.fileURL) == true else { return [] }
        outlineView.setDropItem(favoritesSection, dropChildIndex: store.items.count)
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView,
                     acceptDrop info: NSDraggingInfo,
                     item: Any?,
                     childIndex index: Int) -> Bool {
        // 内部重排
        if let id = info.draggingPasteboard.string(forType: Self.dragType) {
            guard let from = store.index(of: id) else { return false }
            guard store.move(fromIndex: from, insertionIndex: min(max(index, 0), store.items.count)) else {
                return false
            }
            onFavoritesChanged?()
            return true
        }
        // 外部拖入文件夹 = 添加收藏（设计 D2 默认：不移动文件，防误操作）
        guard let pasteboardItems = info.draggingPasteboard.pasteboardItems else { return false }
        var addedCount = 0
        for pasteboardItem in pasteboardItems {
            guard let urlData = pasteboardItem.data(forType: .fileURL),
                  let url = URL(dataRepresentation: urlData, relativeTo: nil) else { continue }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            let favorite = store.add(name: url.lastPathComponent, path: url.path)
            store.setAvailability(.available, for: favorite.id)
            addedCount += 1
        }
        guard addedCount > 0 else { return false }
        onFavoritesChanged?()
        return true
    }
}

// MARK: - FlippedSidebarContainer（v0.8.0 P1 滚动文档视图）

/// 侧边栏滚动容器：isFlipped=true，内容天然贴顶。
/// 非 flipped 的 documentView 会让内容贴底并在顶部留白（v0.7.2 设置页同类根因）。
private final class FlippedSidebarContainer: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - TagsSidebarDataSource (标签)

private class TagsSidebarDataSource: SidebarDataSourceBase {
    var noteTokens: [FFNoteSelectorToken] = []

    override init() {
        super.init()
        noteTokens.append(ffObserveSelector(.fileTagsDidChange, selector: #selector(handleFileTagsChange(_:))))
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Finder 原生标签可能不在目录里；发现后补进 TagCatalog，侧栏才能显示与筛选。
    @objc private func handleFileTagsChange(_ notification: Notification) {
        if let tags = notification.userInfo?["tags"] as? [Tag] {
            for tag in tags where TagCatalog.shared.tag(named: tag.name) == nil {
                _ = TagCatalog.shared.add(name: tag.name, color: tag.color)
            }
        }
        NotificationCenter.default.post(name: .sidebarTagsDidRefresh, object: nil)
    }

    func allTags() -> [Tag] { TagCatalog.shared.tags }

    func addTag(_ tag: Tag) {
        _ = TagCatalog.shared.add(name: tag.name, color: tag.color)
    }

    func removeTag(id: String) {
        TagCatalog.shared.delete(id: id)
    }

    /// 改色：TagCatalog 负责同步所有文件并广播刷新。
    func updateColor(id: String, hex: String) {
        TagCatalog.shared.recolor(id: id, hex: hex)
    }
}

// MARK: - DeviceSidebarDataSource (存储设备)

/// 任务 F10-3: 改为 internal 可见性，供 MainWindowController 设备浮层复用（v0.6.6）
/// 设备数据源：负责 statfs 读取磁盘容量、过滤隐藏卷、提供设备列表
class DeviceSidebarDataSource: SidebarDataSourceBase {
    /// 任务 F10-3: 改为 internal，供浮层读取设备列表（v0.6.6）
    private(set) var devices: [DeviceItem] = []
    /// B11: 设备扩展信息（文件系统类型、挂载点），key 为设备 path
    /// 任务 F10-3: 改为 internal，供浮层读取扩展信息（v0.6.6）
    private(set) var deviceExtendedInfo: [String: DeviceExtendedInfo] = [:]


    // MARK: - 「位置」分区收录规则（R4-25）

    /// 只有挂载卷才算「位置」：根卷 `/` 与 `/Volumes/` 下的卷。
    ///
    /// 主目录是普通目录，而且默认就在「个人收藏」里——两处各列一次会让侧栏
    /// 出现两个同名条目（2026-10-23 第四轮审计 R4-25）。
    static func isVolumePlace(_ path: String) -> Bool {
        path == "/" || path.hasPrefix("/Volumes/")
    }

    /// 从候选设备里筛出属于「位置」分区的条目（保持原顺序）
    static func placeDevices(from candidates: [DeviceItem]) -> [DeviceItem] {
        candidates.filter { isVolumePlace($0.path) }
    }

    override init() {
        super.init()
        // Wave1 P0-3：不再在 init 内同步 loadDevices（旧实现会在主线程同步
        // spawn mount/df 子进程，可阻塞数秒）。设备数据改为后台加载，由
        // 使用方（MainWindowController 设备浮层）在 setup 时调用
        // refreshDevicePanel() → loadDevices(completion:) 触发首次加载。
    }

    // MARK: - B11: 真实磁盘容量读取（Plan 10A · T4 起统一走 FFDiskSpaceProvider）

    /// 读取卷容量（Plan 10A · T4）。
    ///
    /// 旧实现走 `statfs` 的 `f_bavail * f_bsize`：实测同一块 Iris-Data 上报 570.2 GB，
    /// 而 Finder / 底坞报 573.1 GB —— 差的就是 APFS 可清除空间。现在三处同源：
    /// `FFDiskSpaceProvider`（`volumeAvailableCapacityForImportantUsage`）。
    ///
    /// 这里用**同步 read** 而不是缓存的非阻塞 `snapshot(forPath:)`：本方法的唯一调用方
    /// `loadDevices(completion:)` 已经把整段采集放在 `DispatchQueue.global(qos: .userInitiated)`
    /// 里跑（Wave1 P0-3 的结论），因此同步 IO 不会碰主线程；而缓存版首帧返回 nil，
    /// 侧栏就会回落到 Rust 端 `statfs` 的旧值 —— 正是本轮要消灭的那个分叉。
    private func getDiskSpace(at path: String) -> (free: UInt64, total: UInt64)? {
        guard let snapshot = FFDiskSpaceProvider.current(forPath: path) else { return nil }
        return (UInt64(max(0, snapshot.available)), UInt64(max(0, snapshot.total)))
    }

    /// B11: 获取文件系统类型（如 apfs、hfs、smbfs 等）
    private func getFileSystemType(at path: String) -> String? {
        var stat = statfs()
        guard statfs(path, &stat) == 0 else { return nil }
        // f_fstypename 是长度为 16 的 CChar 元组，需转换为 String
        return withUnsafePointer(to: &stat.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 16) {
                String(cString: $0)
            }
        }
    }

    /// B11: 判断是否为系统隐藏卷（需要跳过）
    private func isSystemHiddenVolume(name: String, path: String) -> Bool {
        // 跳过 /System/Volumes/ 下的系统卷（除 /System/Volumes/Data 本身可选保留，这里全部跳过）
        if path.hasPrefix("/System/Volumes/") {
            return true
        }
        // 跳过名字包含 Recovery 或 VM 的卷
        if name.contains("Recovery") || name.contains("VM") { return true }
        // 跳过已知的系统隐藏卷名
        let systemNames: Set<String> = [
            "Preboot", "Update", "xarts", "iSCPreboot",
            "Hardware", "SSV", "Data"
        ]
        if systemNames.contains(name) { return true }
        // 跳过 UUID 命名的快照卷（36 字符且包含连字符）
        if name.count == 36 && name.contains("-") { return true }
        return false
    }

    // MARK: - Data Loading

    /// 加载设备列表（Wave1 P0-3：数据采集整体后台化）
    ///
    /// 旧实现在调用线程（主线程）同步执行 listVolumes（Rust 侧 spawn mount/df
    /// 子进程，挂载失联 SMB/NFS 时 df 可挂起数秒）+ 逐卷 statfs，主线程冻结；
    /// 且设备浮层的挂载/卸载通知路径每次事件都会同步重刷。现将采集移入后台
    /// 队列，主线程仅做数据源赋值与回调刷新：
    /// - 采集期间保留上次结果（浮层不闪烁）；首次加载显示既有空态；
    /// - 数据就绪后在主线程一次性替换 devices / deviceExtendedInfo，
    ///   随后触发 completion 重建 UI（outlineView 数据源仅在主线程读写）。
    /// - Parameter completion: 主线程回调（数据已就绪，可安全重建 UI）；可为 nil
    func loadDevices(completion: (() -> Void)? = nil) {

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let volumes = CoreBridge.shared.listVolumes()
            var newDevices: [DeviceItem] = []
            var newInfo: [String: DeviceExtendedInfo] = [:]

            // 1. 始终添加主硬盘（根目录 /）
            // N00：卷名改走唯一出口 FFVolumeDisplayName（`FileManager.displayName`），
            // 与卡片头 / 标签页 / 面包屑同源。原来这里有 `name != currentLocalizedName` 的
            // 怪守卫：卷名恰好等于主机名时会被丢掉、退回硬编码「Macintosh HD」，
            // 于是同一台机器上侧栏写卷名、卡片头写 Macintosh HD。
            let rootName = FFVolumeDisplayName.root
            let rootSpace = self.getDiskSpace(at: "/")
            let rootFsType = self.getFileSystemType(at: "/") ?? "apfs"
            newDevices.append(DeviceItem(
                name: rootName,
                path: "/",
                isRemovable: false,
                isNetwork: false,
                totalSize: rootSpace?.total ?? 0,
                freeSize: rootSpace?.free ?? 0
            ))
            newInfo["/"] = DeviceExtendedInfo(
                fileSystemType: rootFsType,
                mountPoint: "/",
                totalSize: rootSpace?.total ?? 0,
                freeSize: rootSpace?.free ?? 0
            )

            // 2. 外部/网络卷候选（B11: 增强过滤系统隐藏卷）
            //    主目录不再作为设备入口：它与「个人收藏」里的 Home 是同一路径（R4-25）
            for vol in volumes {
                let volName = vol.name

                // B11: 过滤系统隐藏卷
                if self.isSystemHiddenVolume(name: volName, path: vol.path) { continue }

                // B11: 使用 statfs 读取真实磁盘容量（覆盖 Rust 端的值）
                let realSpace = self.getDiskSpace(at: vol.path)
                let totalSize = realSpace?.total ?? vol.totalSize
                let freeSize = realSpace?.free ?? vol.freeSize
                let fsType = self.getFileSystemType(at: vol.path) ?? vol.fsType

                let isNetwork = vol.fsType.lowercased().contains("smb")
                    || vol.fsType.lowercased().contains("nfs")
                    || vol.fsType.lowercased().contains("afp")
                    || fsType.lowercased().contains("smb")
                    || fsType.lowercased().contains("nfs")
                    || fsType.lowercased().contains("afp")

                let traits = FFSidebarDevicePolicy.traits(
                    for: URL(fileURLWithPath: vol.path, isDirectory: true),
                    isNetwork: isNetwork)
                newDevices.append(DeviceItem(
                    name: volName,
                    path: vol.path,
                    isRemovable: traits.isRemovable,
                    isNetwork: isNetwork,
                    totalSize: totalSize,
                    freeSize: freeSize,
                    isEjectable: traits.isEjectable,
                    isInternal: traits.isInternal,
                    isLocal: traits.isLocal
                ))
                newInfo[vol.path] = DeviceExtendedInfo(
                    fileSystemType: fsType,
                    mountPoint: vol.path,
                    totalSize: totalSize,
                    freeSize: freeSize
                )
            }

            // 位置分区收录规则统一在此把关（R4-25），扩展信息只保留入选项
            let places = Self.placeDevices(from: newDevices)
            let keptPaths = Set(places.map(\.path))
            let placeInfo = newInfo.filter { keptPaths.contains($0.key) }

            // 数据就绪：主线程一次性替换数据源（ outlineView 读取均在主线程）
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.devices = places
                self.deviceExtendedInfo = placeInfo
                completion?()
            }
        }
    }

    // MARK: - B10: 汇总信息


    /// 物理卷身份（用于把同一块盘的多个挂载点折叠成一个）。
    ///
    /// GitHub Issue #3：`/` 与 `/Users/waltxao` 是同一块 APFS 盘的两个挂载点，
    /// 直接把每行 freeSize 相加会把 443.74 GB 报成 887.48 GB。
    /// 注意不能用 statfs 的 f_fsid——实测它在同一 APFS 容器的不同挂载点上取值不同
    /// （/ 是 16777235，/Users 是 16777231），只有 URLResourceValues 的
    /// volumeIdentifier 才真正标识「同一个卷」。
    static func volumeIdentity(atPath path: String) -> String? {
        let url = URL(fileURLWithPath: path)
        guard let identifier = try? url.resourceValues(forKeys: [.volumeIdentifierKey])
            .volumeIdentifier else {
            return nil
        }
        return String(describing: identifier)
    }

    /// 按物理卷去重后汇总容量（Issue #3）。
    ///
    /// 无法判定身份的条目（路径不存在 / 身份读取失败）各自独立计入——
    /// 宁可多算一个未知条目，也不要因为两个 nil 相等而误删一整块盘。
    static func spaceSummary(
        for devices: [DeviceItem],
        volumeIdentity: (String) -> String? = DeviceSidebarDataSource.volumeIdentity(atPath:)
    ) -> (free: UInt64, total: UInt64) {
        var seen = Set<String>()
        var totalFree: UInt64 = 0
        var totalTotal: UInt64 = 0
        for dev in devices {
            if let identity = volumeIdentity(dev.path) {
                guard seen.insert(identity).inserted else { continue }
            }
            totalFree += dev.freeSize
            totalTotal += dev.totalSize
        }
        return (totalFree, totalTotal)
    }

    // MARK: - B9: 获取设备扩展信息（供 cell tooltip 使用）


    // MARK: - NSOutlineViewDataSource (B10: 无 section，直接返回设备列表)

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            // B10: 直接返回设备数量（不再有 section 包装层）
            return devices.count
        }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return SidebarItem.device(devices[index])
        }
        return ""
    }

    /// 位置行 44pt：名称 + 容量文字 + 2pt 容量条（确认稿侧栏）。
    override func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        44
    }

    // MARK: - B9: 覆盖 viewFor，使用自定义 DeviceCellView

    override func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if case .device(let dev) = item as? SidebarItem {
            let cellID = NSUserInterfaceItemIdentifier("DeviceCell")
            let cell = (outlineView.makeView(withIdentifier: cellID, owner: self) as? DeviceCellView)
                ?? DeviceCellView()
            cell.identifier = cellID
            let extInfo = deviceExtendedInfo[dev.path]
            cell.configure(dev: dev, extInfo: extInfo)
            return cell
        }
        return super.outlineView(outlineView, viewFor: tableColumn, item: item)
    }
}

// MARK: - DeviceCellView (B9: 设备行单行布局 + 悬停气泡)

/// B9: 设备行自定义 cell
/// - 单行布局：图标(20x20) + 设备名称（铺满剩余宽；2026-10-18 #4 移除行内「X GB 可用」）
/// - 悬停 500ms 后显示 NSPopover 气泡（设备名、文件系统类型、挂载点、总容量、可用空间、使用率）
/// - 鼠标移出后隐藏气泡
/// 任务 F10-3: 改为 internal 可见性，供 MainWindowController 设备浮层复用（v0.6.6）
class DeviceCellView: NSTableCellView, FFRegionAware {

    /// 侧栏行属于面板区：点击照常进入对应位置，不触发拖窗口
    var ffRegion: FFRegion { .panel }
    private var trackingArea: NSTrackingArea?
    private var hoverTimer: Timer?
    private var popover: FFGlassPopoverPanel?

    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let capacityLabel = NSTextField(labelWithString: "")
    private let capacityTrack = NSView()
    private let capacityFill = NSView()
    private var capacityFillWidth: NSLayoutConstraint!
    private var usageRatio: CGFloat = 0

    /// 当前设备名（供 tooltip 使用）
    private var deviceName: String = ""
    /// 当前设备扩展信息（供 tooltip 使用）
    private var deviceInfo: DeviceExtendedInfo?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        // 修复：裁剪子视图内容到 cell 边界内，防止文字溢出到相邻行
        wantsLayer = true
        layer?.masksToBounds = true
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameField.font = FFDesign.Text.base
        nameField.textColor = NSColor.labelColor
        nameField.lineBreakMode = .byTruncatingTail
        nameField.cell?.truncatesLastVisibleLine = true
        nameField.cell?.wraps = false
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 任务修复：nameField 低拥抱优先级，允许被压缩以适应窄侧栏（问题2）
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameField)

        // 2026-10-18 #4：位置行不再显示「X GB 可用」——访达同构只留图标 + 名称，
        // 容量信息保留在悬停气泡里（不占行宽、不打断扫读）。

        capacityLabel.font = FFDesign.Text.xs
        capacityLabel.textColor = NSColor.secondaryLabelColor
        capacityLabel.lineBreakMode = .byTruncatingTail
        capacityLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capacityLabel)

        capacityTrack.wantsLayer = true
        capacityTrack.layer?.ff_applyContinuousCorner(1)
        capacityTrack.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.10),
                                                            in: effectiveAppearance)
        capacityTrack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capacityTrack)

        capacityFill.wantsLayer = true
        capacityFill.layer?.ff_applyContinuousCorner(1)
        capacityFill.translatesAutoresizingMaskIntoConstraints = false
        capacityTrack.addSubview(capacityFill)
        capacityFillWidth = capacityFill.widthAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: SidebarMetrics.rowIconSize),
            iconView.heightAnchor.constraint(equalToConstant: SidebarMetrics.rowIconSize),

            nameField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            nameField.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),

            capacityLabel.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            capacityLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            capacityLabel.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 1),

            capacityTrack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            capacityTrack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            capacityTrack.topAnchor.constraint(equalTo: capacityLabel.bottomAnchor, constant: 4),
            capacityTrack.heightAnchor.constraint(equalToConstant: 2),

            capacityFill.leadingAnchor.constraint(equalTo: capacityTrack.leadingAnchor),
            capacityFill.centerYAnchor.constraint(equalTo: capacityTrack.centerYAnchor),
            capacityFill.heightAnchor.constraint(equalTo: capacityTrack.heightAnchor),
            capacityFillWidth,
        ])
    }

    /// 配置设备行内容
    /// - Parameters:
    ///   - dev: 设备项
    ///   - extInfo: 扩展信息（文件系统类型、挂载点等，用于 tooltip）
    func configure(dev: DeviceItem, extInfo: DeviceExtendedInfo?) {
        deviceName = dev.name
        deviceInfo = extInfo

        nameField.stringValue = dev.name

        // 设备图标（B2：外置卷 externaldrive、网络卷 network 可区分）
        // v0.8.1 Task 3.1：卷图标 13 → 14（R7 定稿 A 的唯一改动点）
        // 2026-11-26：卷图标随行图标槽位一起到 16pt（原先硬编码 14，与 16pt 槽位不匹配）。
        iconView.image = FFChromeIcon.image(FFSidebarDevicePolicy.iconName(for: dev),
                                            size: SidebarMetrics.rowIconSize)

        if dev.totalSize > 0 {
            usageRatio = CGFloat(dev.totalSize - min(dev.freeSize, dev.totalSize)) / CGFloat(dev.totalSize)
            capacityLabel.stringValue = "\(Self.formatBytes(dev.freeSize)) 可用，共 \(Self.formatBytes(dev.totalSize))"
        } else {
            usageRatio = 0
            capacityLabel.stringValue = "容量未知"
        }
        let fillColor = usageRatio >= 0.85 ? NSColor.systemOrange : FFAccent.current
        effectiveAppearance.performAsCurrentDrawingAppearance {
            capacityFill.layer?.backgroundColor = fillColor.cgColor
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = max(0, capacityTrack.bounds.width * usageRatio)
        if abs(capacityFillWidth.constant - width) > 0.5 {
            capacityFillWidth.constant = width
        }
    }

    /// 主题切换时重解析 layer 颜色：cgColor 只在赋值时刻解析，
    /// 运行时切深色后不重解析会残留浅色（走查 D-A1：容量条行渲染异常）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.capacityTrack.layer?.backgroundColor =
                NSColor.labelColor.withAlphaComponent(0.10).cgColor
            let fillColor = self.usageRatio >= 0.85 ? NSColor.systemOrange : FFAccent.current
            self.capacityFill.layer?.backgroundColor = fillColor.cgColor
        }
    }

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useGB, .useMB, .useTB]
        formatter.includesUnit = true
        return formatter
    }()

    private static func formatBytes(_ bytes: UInt64) -> String {
        byteFormatter.string(fromByteCount: Int64(clamping: bytes))
    }

    // MARK: - Tracking Area (悬停检测)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: self.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        // B9: 悬停 500ms 后显示气泡
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                self?.showPopover()
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        // B9: 鼠标移出，取消定时器并隐藏气泡
        hoverTimer?.invalidate()
        hoverTimer = nil
        popover?.dismiss()
    }

    // MARK: - Popover (悬停气泡)

    /// B9: 显示气泡，包含设备详情
    private func showPopover() {
        guard let info = deviceInfo else { return }
        // 若已有气泡先关闭
        popover?.dismiss()

        // W4B-2：无箭角液态玻璃浮层（16pt 连续圆角 + 6pt 间隙）。
        // 旧 `.maxX` 边会在容量卡左侧画一个硬三角箭角。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 130))

        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useTB]
        formatter.countStyle = .file
        let freeStr = formatter.string(fromByteCount: Int64(info.freeSize))
        let totalStr = formatter.string(fromByteCount: Int64(info.totalSize))

        let usedPct: String
        if info.totalSize > 0 {
            let used = Double(info.totalSize - info.freeSize) / Double(info.totalSize) * 100
            usedPct = String(format: "%.1f%%", used)
        } else {
            usedPct = "—"
        }

        // 多行文本，使用 wrappingLabel
        let text = """
        设备名: \(deviceName)
        文件系统: \(info.fileSystemType)
        挂载点: \(info.mountPoint)
        总容量: \(totalStr)
        可用空间: \(freeStr)
        使用率: \(usedPct)
        """

        let textView = NSTextField(wrappingLabelWithString: text)
        textView.font = FFDesign.Text.sm
        textView.isSelectable = true
        textView.alignment = .left
        textView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(textView)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            textView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            textView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
        ])

        let panel = FFGlassPopoverPanel(content: AnyView(FFAppKitViewBox(view: container)),
                                        size: NSSize(width: 240, height: 130))
        let anchorRect = convert(bounds, to: nil)
        let screenRect = window?.convertToScreen(anchorRect) ?? anchorRect
        panel.onDismiss = { [weak self] in self?.popover = nil }
        panel.show(anchoredTo: screenRect,
                   side: .trailing,
                   gap: FFGlassPopoverGeometry.gap(overDock: false))
        popover = panel
    }

    /// cell 复用时清理资源
    override func prepareForReuse() {
        super.prepareForReuse()
        hoverTimer?.invalidate()
        hoverTimer = nil
        popover?.dismiss()
    }
}

// MARK: - NSColor Hex Extension

extension NSColor {
    convenience init?(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: CGFloat
        switch hex.count {
        case 6:
            r = CGFloat((int >> 16) & 0xFF) / 255.0
            g = CGFloat((int >> 8) & 0xFF) / 255.0
            b = CGFloat(int & 0xFF) / 255.0
        default:
            return nil
        }
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - TagFlowView (垂直纵向排列，圆点 + 完整标签名)

/// 任务 F10-5: 标签模块改为垂直纵向排列（v0.6.6）
/// 每行一个标签：8x8 彩色圆点 + 13pt 完整标签名，行高 28pt
/// 对齐访达侧边栏项目高度，标签名完整显示不截断，行宽填满侧边栏
/// 布局：[section header: "标签" + "+" 按钮] + [垂直标签行列表]
/// 标签行视图（DESIGN-SPEC §5.2）
///
/// 行式布局的三态背景：
/// - 常态：透明
/// - 悬停：`labelColor` 6%
/// - 筛选态：`controlAccentColor` 15%
///
/// 用 layer 背景而非绘制，是因为标签行会在悬停/筛选切换时高频改色；
/// 动态色必须经 `performAsCurrentDrawingAppearance` 解析，否则深浅色切换后
/// `cgColor` 会停留在旧外观（项目内既有同类坑，见 FFPanelView）。
private class TagRowView: NSView, FFRegionAware {

    /// 侧栏行属于面板区：点击照常进入对应位置，不触发拖窗口
    var ffRegion: FFRegion { .panel }

    var isFiltered: Bool = false {
        didSet { guard isFiltered != oldValue else { return }; applyBackground() }
    }
    /// 标签色：侧栏胶囊底色 = 标签色 14%，悬停 22%，筛选 30%。
    var tagColor: NSColor = .systemBlue {
        didSet { applyBackground() }
    }
    /// B2：键盘激活（空格/回车）与拖文件入标签。
    var onActivate: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    private var isHovered: Bool = false {
        didSet { guard isHovered != oldValue else { return }; applyBackground() }
    }
    private var isFocused = false {
        didSet { applyFocusRing() }
    }

    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.ff_applyContinuousCorner(9)
        layer?.backgroundColor = NSColor.clear.cgColor
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.ff_applyContinuousCorner(9)
        registerForDraggedTypes([.fileURL])
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        isFocused = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        isFocused = false
        return true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // 空格 / 回车触发筛选，与点按一致
        if event.keyCode == 49 || event.keyCode == 36 {
            onActivate?()
            return
        }
        super.keyDown(with: event)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func applyFocusRing() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = isFocused ? FFMainWindowMetrics.focusRingWidth : 0
        var color = NSColor.clear.cgColor
        if isFocused {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                color = FFAccent.current.withAlphaComponent(0.8).cgColor
            }
        }
        layer?.borderColor = color
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackground()
    }

    private func applyBackground() {
        let color: NSColor
        if isFiltered {
            color = tagColor.withAlphaComponent(0.30)
        } else if isHovered {
            color = tagColor.withAlphaComponent(0.22)
        } else {
            color = tagColor.withAlphaComponent(0.14)
        }
        var resolved = NSColor.clear.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = color.cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = resolved
        CATransaction.commit()
    }
}

private class TagFlowView: NSView {

    // MARK: - Callbacks

    var onAddTagTapped: (() -> Void)?
    var onTagDeleted: ((String) -> Void)?
    var onTagSelected: ((Tag, Bool) -> Void)?
    /// 标签改色：(tagId, 新 hex)。由 SidebarView 负责写回存储并广播刷新。
    var onTagColorChanged: ((String, String) -> Void)?

    // MARK: - State

    private var tags: [Tag] = []
    /// tagId → 行视图，供右键「编辑颜色」定位弹层锚点
    private var rowViews: [String: NSView] = [:]
    /// 当前高亮的标签 id 集合（Phase 5：支持 ⌘ 多选 AND）
    private var highlightedTagIds: Set<String> = []
    /// 标签计数：key = 标签名。原生标签（`_kMDItemUserTags`）每次读取生成随机 id，
    /// 不能作 key，故一律按名称匹配（与 TagBridge 的合并去重口径一致）。
    private var counts: [String: Int] = [:]

    // MARK: - UI Elements

    /// 标签行垂直列表容器（NSStackView，vertical）
    private let listContainer: NSStackView = {
        let sv = NSStackView()
        sv.orientation = .vertical
        // 行式：每行铺满侧栏宽度（计数需右对齐），故用 .width 而非 .leading 对齐
        sv.alignment = .leading
        sv.spacing = 4                   // 胶囊标签：左对齐、4pt 间距
        sv.distribution = .fill           // 各行按内容填充
        sv.translatesAutoresizingMaskIntoConstraints = false
        sv.wantsLayer = true
        sv.layer?.backgroundColor = NSColor.clear.cgColor
        return sv
    }()

    // MARK: - Layout Constants (行式，DESIGN-SPEC §5.2)

    /// 胶囊高 18pt
    private let rowHeight: CGFloat = 18
    /// 胶囊间距 4pt
    private let rowSpacing: CGFloat = 4
    private let dotSize: CGFloat = 8

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // 标签行列表容器直接填满整个视图（标题已外置到卡片上方）
        addSubview(listContainer)

        NSLayoutConstraint.activate([
            listContainer.topAnchor.constraint(equalTo: topAnchor, constant: 0),
            listContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            listContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 0),
            listContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 0),
        ])
    }

    // MARK: - Public API

    func updateTags(_ newTags: [Tag]) {
        self.tags = newTags
        rebuildRows()
    }

    /// 更新标签计数（DESIGN-SPEC §5.2）。key 为标签名，0 / 缺失一律不显示数字。
    func updateCounts(_ newCounts: [String: Int]) {
        guard newCounts != counts else { return }
        counts = newCounts
        rebuildRows()
    }

    /// 设置当前高亮标签集合（来自活动面板 tagFilters）。
    func setHighlightedTagIds(_ ids: Set<String>) {
        guard highlightedTagIds != ids else { return }
        highlightedTagIds = ids
        rebuildRows()
    }

    /// 计算指定宽度下的理想高度（供外部布局参考）
    /// 无 header：高度 = 行数 × 24pt + 行间距 2pt
    func idealHeight(forWidth width: CGFloat) -> CGFloat {
        let rowsHeight = CGFloat(tags.count) * rowHeight
        let spacing = CGFloat(max(tags.count - 1, 0)) * rowSpacing
        return rowsHeight + spacing
    }

    /// v0.8.0 P1: 高度由内容驱动，替代外部 tagsHeightConstraint 定高约束
    /// （定高约束在标签数超出估算值时必然无解，是 2026-08-28 冲突日志与
    ///  「收藏/标签重叠」缺陷的结构性来源）
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(idealHeight(forWidth: bounds.width), 1))
    }

    // MARK: - Rows Rebuild

    /// 重建所有标签行子视图
    private func rebuildRows() {
        // 移除旧的 arrangedSubviews
        listContainer.arrangedSubviews.forEach {
            listContainer.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for tag in tags {
            let row = makeTagRow(tag: tag)
            listContainer.addArrangedSubview(row)
            // 行式：宽度由 listContainer 的 .width 对齐自动铺满，此处只需固定行高
            row.heightAnchor.constraint(equalToConstant: rowHeight).isActive = true
        }
        // 丢弃已销毁行的引用，避免右键菜单持有失效视图
        let validIds = Set(tags.map { $0.id })
        rowViews = rowViews.filter { validIds.contains($0.key) }
        // 行集合变化后高度随之变化（intrinsicContentSize 驱动外层 stack）
        invalidateIntrinsicContentSize()
    }

    // MARK: - Tag Row Creation (行式：色点 + 名称 + 计数，DESIGN-SPEC §5.2)

    /// 标签文字动态色：浅色用原色；深色向白混合 40%（Finder 深色行为）。
    /// 固定 hex 标签色（如 Finder 红/绿）在深底 + 同色 14% tint 上对比度不足（走查 D-A1）。
    private static func adaptiveTagTextColor(_ base: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            guard isDark, let blended = base.usingColorSpace(.sRGB)?
                .blended(withFraction: 0.4, of: .white) else { return base }
            return blended
        }
    }

    /// 创建标签行：色点 + 名称 + 右侧计数，整行铺满侧栏宽度
    /// 常态透明，悬停 6% 底，筛选态 15% 强调色底 + 名称加粗（不再使用药丸底）
    private func makeTagRow(tag: Tag) -> NSView {
        let isHighlighted = highlightedTagIds.contains(tag.id)
        // 空 hex = 无色（B3 Task 4）：中性文字/底色，不回退成 systemBlue。
        let tagColor = NSColor(hex: tag.color)
            ?? FFTagColorPalette.nsColor(for: tag.colorIndex)
            ?? NSColor.secondaryLabelColor

        let row = TagRowView()
        row.translatesAutoresizingMaskIntoConstraints = false
        row.identifier = NSUserInterfaceItemIdentifier(tag.id)
        row.isFiltered = isHighlighted
        row.tagColor = tagColor
        row.toolTip = tag.name

        // 名称：标签色文字，胶囊底色由 TagRowView 统一绘制。
        // 深色模式向白混合提亮（Finder 行为）：固定 hex 在深底上对比度 < 4.5:1（2026-11-02 走查 D-A1）。
        let label = NSTextField(labelWithString: tag.name)
        label.font = isHighlighted
            ? NSFont.boldSystemFont(ofSize: 12)
            : FFDesign.Text.caption
        label.textColor = Self.adaptiveTagTextColor(tagColor)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 计数：同色系弱化，跟在名称后（胶囊内）
        let countLabel = NSTextField(labelWithString: "")
        countLabel.font = FFDesign.Text.xs
        countLabel.textColor = Self.adaptiveTagTextColor(tagColor).withAlphaComponent(0.75)
        countLabel.alignment = .left
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let count = counts[tag.name] ?? 0
        countLabel.stringValue = count > 0 ? "\(count)" : ""
        countLabel.isHidden = count <= 0

        row.addSubview(label)
        row.addSubview(countLabel)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            countLabel.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 5),
            countLabel.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -8),
            countLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])

        // 右键菜单：编辑颜色 + 管理标签 + 删除标签
        let menu = NSMenu()
        let colorItem = NSMenuItem(title: "编辑颜色…", action: #selector(handleEditColor(_:)), keyEquivalent: "")
        colorItem.target = self
        colorItem.representedObject = tag.id
        menu.addItem(colorItem)
        let manageItem = NSMenuItem(title: "管理标签…", action: #selector(handleManageTags(_:)), keyEquivalent: "")
        manageItem.target = self
        menu.addItem(manageItem)
        menu.addItem(.separator())
        let mi = NSMenuItem(title: "删除标签", action: #selector(handleDeleteTag(_:)), keyEquivalent: "")
        mi.target = self
        mi.representedObject = tag.id
        menu.addItem(mi)
        row.menu = menu
        // 名称/计数子视图几乎铺满整行；NSView 的右键菜单不会从子视图冒泡到行，
        // 必须显式挂同一份菜单，否则「编辑颜色…」「删除标签」在行内无法呼出。
        label.menu = menu
        countLabel.menu = menu
        rowViews[tag.id] = row

        // 点击选择（整行可点）
        let click = NSClickGestureRecognizer(target: self, action: #selector(handleRowClick(_:)))
        row.addGestureRecognizer(click)
        row.onActivate = { [weak self] in self?.onTagSelected?(tag, false) }
        row.onFilesDropped = { [weak self] urls in self?.applyDroppedFiles(urls, to: tag) }

        return row
    }

    /// B2：拖文件到标签 = 给这些路径追加 Finder 标签（后台写 xattr，完成后广播刷新）。
    private func applyDroppedFiles(_ urls: [URL], to tag: Tag) {
        guard !urls.isEmpty else { return }
        let paths = urls.map(\.path)
        DispatchQueue.global(qos: .userInitiated).async {
            var changed: [String] = []
            for path in paths where TagBridge.shared.addTag(tag, path: path) {
                changed.append(path)
            }
            guard !changed.isEmpty else { return }
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .ffTagCacheWarmed, object: nil,
                                                userInfo: ["paths": changed])
            }
        }
    }

    @objc private func handleDeleteTag(_ sender: NSMenuItem) {
        guard let tagId = sender.representedObject as? String else { return }
        // 确认与进度统一由 FFTagRemovalSheet 承担（含受影响文件数），此处不再二次确认
        onTagDeleted?(tagId)
    }

    /// B3 Task 6：标签区右键「管理标签…」→ 由主窗口打开标签管理工具标签页。
    /// 必须带上来源窗口：通知是广播，各窗口只处理自己发出的请求。
    @objc private func handleManageTags(_ sender: NSMenuItem) {
        if let window = window {
            NotificationCenter.default.post(name: .openTagManagerRequested, object: window)
        } else {
            // 无窗口上下文：退回跨窗口入口，行为与旧版一致。
            MainWindowController.openTagManagerTabAcrossWindows(section: .tags)
        }
    }

    @objc private func handleEditColor(_ sender: NSMenuItem) {
        guard let tagId = sender.representedObject as? String,
              let tag = tags.first(where: { $0.id == tagId }) else { return }
        let anchor = rowViews[tagId] ?? self
        // B3 Task 4：只提供 7 色 + 无色；无色写回空串（Finder 索引 0）。
        FFTagColorPalette.present(from: anchor, currentColor: tag.colorIndex) { [weak self] color in
            self?.onTagColorChanged?(tagId, color.hex ?? "")
        }
    }

    @objc private func handleRowClick(_ sender: NSClickGestureRecognizer) {
        guard let tagId = sender.view?.identifier?.rawValue else { return }
        if let tag = tags.first(where: { $0.id == tagId }) {
            let additive = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
            onTagSelected?(tag, additive)
        }
    }
}
