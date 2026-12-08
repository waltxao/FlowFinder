import Cocoa

/// 搜索模式
public enum SearchMode: Int, CaseIterable {
    case local = 0     // Rust 文件名搜索（当前目录）
    case global = 1    // Spotlight 全局搜索
    case semantic = 2  // v0.8.1 Task 5.1：本地内容索引混合检索（词法 + 向量 RRF）

    public var title: String {
        switch self {
        case .local: return "当前目录"
        case .global: return "全局搜索"
        case .semantic: return "内容语义"
        }
    }

    /// 语义检索依赖内容索引：索引未就绪时该档位不可用（不回退到读盘）。
    public var requiresContentIndex: Bool {
        self == .semantic
    }
}

// MARK: - SearchOpaqueContainerView

// FFOpaqueContainerView 已提取到 FFCommon.swift（统一实体背景容器）
// 原 SearchOpaqueContainerView 已由 FFOpaqueContainerView 替代

// MARK: - FFSearchNameCell

/// 搜索结果名称列：文件名 12pt + 路径 10pt tertiary 双行堆叠
private class FFSearchNameCell: NSTableCellView {

    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        nameLabel.font = FFDesign.Text.caption
        nameLabel.textColor = NSColor.labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.cell?.truncatesLastVisibleLine = true

        pathLabel.font = FFDesign.Text.xs
        pathLabel.textColor = FFVisualTokens.hint
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.cell?.truncatesLastVisibleLine = true

        addSubview(nameLabel)
        addSubview(pathLabel)

        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 3),

            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            pathLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1),
            pathLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
        ])
    }

    func configure(name: String, path: String) {
        nameLabel.stringValue = name
        pathLabel.stringValue = path
    }
}

// MARK: - SearchPanelController

/// 搜索面板窗口控制器：大搜索框 + 筛选侧边栏 + 双行结果
/// 任务 F11-2: 窗口实体背景（windowBackgroundColor），移除 FFGlassView 透明玻璃架构（v0.6.7）。
public class SearchPanelController: NSWindowController {

    public static let shared = SearchPanelController()

    /// ⌘W 命中搜索窗口时关闭自身，而不是落到主窗口的标签逻辑。
    @objc func menuCloseTab(_ sender: Any?) {
        close()
    }

    // MARK: - UI 引用

    private var searchField: NSSearchField!
    private var modeSegmentedControl: NSSegmentedControl!
    private var scopePopup: NSPopUpButton!
    private var timePopup: NSPopUpButton!
    private var filterSidebar: SearchFilterSidebar!
    private var resultsTableView: NSTableView!
    private var scrollView: NSScrollView!
    private var resultsHeader: NSTextField!
    private var resultsHeaderContainer: NSView!
    private var progressIndicator: NSProgressIndicator!
    /// B3 SF-3：「保存为智能文件夹」入口（结果表头右侧；空查询时随表头一起隐藏）。
    private var saveAsSmartFolderButton: NSButton!
    /// SF-3：sheet 会话期间由搜索面板持有编辑器；`onDismiss` 后释放（恰好一次）。
    private var activeSmartFolderEditor: FFSmartFolderEditorSheetController?
    /// 搜索进行中标志（用于正确判断进度条状态，而非依赖 isDisplayedWhenStopped）
    private var isSearching: Bool = false
    /// D1: 搜索代次计数器。每次发起新搜索自增；回调校验代次一致才应用结果，
    /// 避免旧搜索的迟到结果混入新查询（竞态）。
    private var searchGeneration: Int = 0
    /// D5: 结果批量刷新计数器（每 32 条刷新一次表）
    private var searchBatchPending: Int = 0

    // MARK: - 内容索引（FTS5）状态

    /// 内容索引状态栏容器（结果区表头下方）
    private var contentIndexStatusBar: NSView!
    /// 内容索引状态标签
    private var contentIndexStatusLabel: NSTextField!
    /// 内容索引构建进度条
    private var contentIndexProgress: NSProgressIndicator!
    /// 内容索引动作按钮（构建/取消/继续/重试/重建）
    private var contentIndexActionButton: NSButton!
    /// 内容索引状态轮询定时器
    private var contentIndexPollTimer: Timer?
    /// 当前查询的匹配路径集合（nil = 未查询 / 索引未就绪 / 内容筛选关闭）
    private var contentMatches: Set<String>?

    /// 语义检索命中片段：path → 分块开头文本，用于结果详情与 tooltip。
    private var hybridSnippets: [String: String] = [:]
    /// 内容查询是否在途（避免重复发起）
    private var contentQueryInFlight: Bool = false

    // MARK: - 筛选口径（R4-17）

    /// 工具栏筛选控件的种类。类型筛选此前同时存在于工具栏 popup 与左侧
    /// 「文件类型」复选框组，两处取交集，用户看不出它们的关系；工具栏只留时间。
    enum ToolbarFilterKind: String, CaseIterable {
        case time
    }

    static let toolbarFilterKinds: [ToolbarFilterKind] = [.time]

    /// 「当前目录 / 全局搜索」段控件已经决定搜索位置，范围 popup 在全局模式下
    /// 才是在细化位置，在本地模式下与段控件同义——因此本地模式隐藏它。
    static func showsScopePopup(for mode: SearchMode) -> Bool {
        mode == .global || mode == .semantic
    }

    // MARK: - 数据

    /// F9-D: scopePopup 选项索引（工具栏范围筛选 popup，与 timePopup 配合缩小结果集）
    private enum ScopePopupIndex: Int {
        case all = 0              // 全部范围
        case currentLocation = 1  // 当前位置
        case customLocation = 2   // 指定位置...
    }

    private var results: [FFSearchResult] = []
    /// 过滤后的结果（应用筛选侧边栏配置）
    private var filteredResults: [FFSearchResult] = []
    private var currentMode: SearchMode = .local
    private var currentQuery: String = ""
    private var currentPath: String = ""
    /// scopePopup 选中"指定位置…"时用户选择的路径（nil 表示未选择）
    private var customScopePath: String? = nil
    private var searchStartTime: Date?

    /// 双击结果跳转回调
    public var onNavigateToPath: ((String) -> Void)?

    /// 结果详情标签（任务 T12：选中结果后动态更新，替代静态占位文案）
    private var detailsLabel: NSTextField!

    /// 详情条高度约束：普通结果 36pt（两行），语义命中 52pt（三行含「命中片段」）。
    private var detailsBarHeightConstraint: NSLayoutConstraint!
    /// 空查询时的居中空态
    private var emptyStateView: NSView!
    private var emptyStatePrimaryButton: NSButton!
    /// 任务 T12: 窗口是否已首次定位（首次显示 center，之后尊重 frame autosave 保存的 frame）
    private var hasPresentedBefore = false

    var isEmptyStateForTesting: Bool { !(emptyStateView?.isHidden ?? true) }
    var emptyStatePrimaryTitleForTesting: String { emptyStatePrimaryButton?.title ?? "" }

    private override init(window: NSWindow?) {
        super.init(window: window)
    }

    private convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
            // 不用 fullSizeContentView：内容从标题栏下方开始，避免搜索框被标题栏裁掉。
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "搜索"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 640, height: 400)
        window.center()
        window.setFrameAutosaveName("SearchPanelWindow")
        self.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let window = window else { return }

        // 任务 F11-2: 窗口实体背景（v0.6.7）
        // 移除透明窗口配置（isOpaque=false + backgroundColor=.clear），改为实体窗口背景。
        window.isOpaque = true
        window.backgroundColor = NSColor.windowBackgroundColor
        window.hasShadow = true

        // ===== 顶部搜索工具栏 =====
        let searchToolbar = makeSearchToolbar()
        searchToolbar.translatesAutoresizingMaskIntoConstraints = false

        // ===== 中部内容区（筛选侧边栏 + 结果区） =====
        // 任务 F11-2: 筛选侧边栏实体背景（替代 FFGlassView .panel .sidebar，v0.6.7）
        filterSidebar = SearchFilterSidebar(frame: .zero)
        filterSidebar.translatesAutoresizingMaskIntoConstraints = false
        filterSidebar.onConfigChanged = { [weak self] _ in
            self?.applyFiltersAndReload()
        }
        let sidebarContainer = makeSolidContainer(cornerRadius: FFVisualTokens.Radius.card)
        sidebarContainer.layer?.borderWidth = 1
        (sidebarContainer as? FFSolidSurfaceView)?.borderColor = .separatorColor
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(filterSidebar)

        // 结果区容器
        let resultsPane = NSView()
        resultsPane.translatesAutoresizingMaskIntoConstraints = false
        resultsPane.wantsLayer = true
        resultsPane.layer?.backgroundColor = NSColor.clear.cgColor

        // 任务 F11-2: resultsHeader 容器实体背景（替代 FFGlassView .component，v0.6.7）
        resultsHeaderContainer = makeSolidContainer()
        resultsHeaderContainer.translatesAutoresizingMaskIntoConstraints = false
        resultsHeader = NSTextField(labelWithString: "就绪")
        resultsHeader.font = FFDesign.Text.sm
        resultsHeader.textColor = NSColor.secondaryLabelColor
        resultsHeader.translatesAutoresizingMaskIntoConstraints = false
        resultsHeaderContainer.addSubview(resultsHeader)

        progressIndicator = NSProgressIndicator()
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        resultsHeaderContainer.addSubview(progressIndicator)

        // B3 SF-3：从当前搜索保存为智能文件夹（关键词 → 名称包含，已选标签 → AND 标签条件）。
        saveAsSmartFolderButton = NSButton(title: "保存为智能文件夹", target: self,
                                           action: #selector(saveAsSmartFolderTapped))
        saveAsSmartFolderButton.bezelStyle = .inline
        saveAsSmartFolderButton.isBordered = false
        saveAsSmartFolderButton.font = FFDesign.Text.sm
        saveAsSmartFolderButton.contentTintColor = NSColor.secondaryLabelColor
        saveAsSmartFolderButton.setAccessibilityLabel("保存为智能文件夹")
        saveAsSmartFolderButton.translatesAutoresizingMaskIntoConstraints = false
        resultsHeaderContainer.addSubview(saveAsSmartFolderButton)

        // 内容索引状态栏（结果区表头下方，常驻显示索引状态 + 动作入口）
        contentIndexStatusBar = makeSolidContainer()
        contentIndexStatusBar.translatesAutoresizingMaskIntoConstraints = false

        contentIndexStatusLabel = NSTextField(labelWithString: "内容索引：")
        contentIndexStatusLabel.font = FFDesign.Text.sm
        contentIndexStatusLabel.textColor = NSColor.secondaryLabelColor
        contentIndexStatusLabel.lineBreakMode = .byTruncatingTail
        contentIndexStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        contentIndexProgress = NSProgressIndicator()
        contentIndexProgress.style = .bar
        contentIndexProgress.controlSize = .small
        contentIndexProgress.isIndeterminate = true
        contentIndexProgress.isDisplayedWhenStopped = false
        contentIndexProgress.translatesAutoresizingMaskIntoConstraints = false

        contentIndexActionButton = NSButton(title: "构建索引", target: self, action: #selector(contentIndexActionClicked))
        contentIndexActionButton.bezelStyle = .rounded
        contentIndexActionButton.controlSize = .small
        contentIndexActionButton.font = FFDesign.Text.sm
        contentIndexActionButton.translatesAutoresizingMaskIntoConstraints = false

        contentIndexStatusBar.addSubview(contentIndexStatusLabel)
        contentIndexStatusBar.addSubview(contentIndexProgress)
        contentIndexStatusBar.addSubview(contentIndexActionButton)

        NSLayoutConstraint.activate([
            contentIndexStatusLabel.leadingAnchor.constraint(equalTo: contentIndexStatusBar.leadingAnchor, constant: 12),
            contentIndexStatusLabel.centerYAnchor.constraint(equalTo: contentIndexStatusBar.centerYAnchor),

            contentIndexProgress.leadingAnchor.constraint(equalTo: contentIndexStatusLabel.trailingAnchor, constant: 8),
            contentIndexProgress.centerYAnchor.constraint(equalTo: contentIndexStatusBar.centerYAnchor),
            contentIndexProgress.trailingAnchor.constraint(equalTo: contentIndexActionButton.leadingAnchor, constant: -8),

            contentIndexActionButton.trailingAnchor.constraint(equalTo: contentIndexStatusBar.trailingAnchor, constant: -12),
            contentIndexActionButton.centerYAnchor.constraint(equalTo: contentIndexStatusBar.centerYAnchor),
        ])

        // 结果列表
        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        resultsTableView = NSTableView()
        resultsTableView.allowsMultipleSelection = false
        resultsTableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        resultsTableView.usesAlternatingRowBackgroundColors = false
        resultsTableView.rowHeight = 40  // 双行堆叠需要更高行高
        resultsTableView.backgroundColor = .clear
        resultsTableView.doubleAction = #selector(resultDoubleClicked)
        resultsTableView.target = self

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = "名称"
        nameCol.width = 280
        nameCol.resizingMask = .autoresizingMask
        resultsTableView.addTableColumn(nameCol)

        let sizeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        sizeCol.title = "大小"
        sizeCol.width = 100
        sizeCol.resizingMask = .autoresizingMask
        resultsTableView.addTableColumn(sizeCol)

        let modifiedCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("modified"))
        modifiedCol.title = "修改时间"
        modifiedCol.width = 140
        modifiedCol.resizingMask = .autoresizingMask
        resultsTableView.addTableColumn(modifiedCol)

        resultsTableView.dataSource = self
        resultsTableView.delegate = self
        scrollView.documentView = resultsTableView

        // 任务 F11-2: 详情栏实体背景（替代 FFGlassView .panel .headerView，v0.6.7）
        // 保留 8pt 圆角卡片样式。
        let detailsBar = makeSolidContainer(cornerRadius: 8)
        detailsBar.translatesAutoresizingMaskIntoConstraints = false
        detailsLabel = NSTextField(wrappingLabelWithString: "选择一个结果以查看详情")
        detailsLabel.font = FFDesign.Text.sm
        detailsLabel.textColor = FFVisualTokens.hint
        // 语义档的详情多一行「命中片段」，所以上限给到 3 行；条高随之在选中回调里切换。
        detailsLabel.maximumNumberOfLines = 3
        detailsLabel.translatesAutoresizingMaskIntoConstraints = false
        detailsBar.addSubview(detailsLabel)

        // 空查询空态：覆盖结果区，居中展示主 CTA
        emptyStateView = makeEmptyStateView()

        // 组装结果区
        resultsPane.addSubview(resultsHeaderContainer)
        resultsPane.addSubview(contentIndexStatusBar)
        resultsPane.addSubview(scrollView)
        resultsPane.addSubview(emptyStateView)
        resultsPane.addSubview(detailsBar)

        // 主分栏视图
        let splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.wantsLayer = true
        splitView.layer?.backgroundColor = NSColor.clear.cgColor
        splitView.addArrangedSubview(sidebarContainer)
        splitView.addArrangedSubview(resultsPane)

        // 主容器（实体背景）
        let mainContainer = NSView()
        mainContainer.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.wantsLayer = true
        // D2: 不用静态 cgColor 快照（不随主题变化）；背景色由 viewDidChangeEffectiveAppearance 动态刷新
        mainContainer.addSubview(searchToolbar)
        mainContainer.addSubview(splitView)

        NSLayoutConstraint.activate([
            // 顶部工具栏
            searchToolbar.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            searchToolbar.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            searchToolbar.topAnchor.constraint(equalTo: mainContainer.topAnchor),
            searchToolbar.heightAnchor.constraint(equalToConstant: 68),

            // 分栏视图
            splitView.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: searchToolbar.bottomAnchor),
            splitView.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor),

            // 筛选侧边栏宽度 180pt
            sidebarContainer.widthAnchor.constraint(equalToConstant: 180),
        ])

        // 结果区内部约束
        NSLayoutConstraint.activate([
            resultsHeaderContainer.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            resultsHeaderContainer.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            resultsHeaderContainer.topAnchor.constraint(equalTo: resultsPane.topAnchor),
            resultsHeaderContainer.heightAnchor.constraint(equalToConstant: 22),

            resultsHeader.leadingAnchor.constraint(equalTo: resultsHeaderContainer.leadingAnchor, constant: 12),
            resultsHeader.centerYAnchor.constraint(equalTo: resultsHeaderContainer.centerYAnchor),
            resultsHeader.trailingAnchor.constraint(lessThanOrEqualTo: progressIndicator.leadingAnchor,
                                                    constant: -8),
            progressIndicator.trailingAnchor.constraint(equalTo: saveAsSmartFolderButton.leadingAnchor,
                                                        constant: -8),
            progressIndicator.centerYAnchor.constraint(equalTo: resultsHeaderContainer.centerYAnchor),
            saveAsSmartFolderButton.trailingAnchor.constraint(equalTo: resultsHeaderContainer.trailingAnchor,
                                                              constant: -12),
            saveAsSmartFolderButton.centerYAnchor.constraint(equalTo: resultsHeaderContainer.centerYAnchor),

            contentIndexStatusBar.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            contentIndexStatusBar.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            contentIndexStatusBar.topAnchor.constraint(equalTo: resultsHeaderContainer.bottomAnchor),
            contentIndexStatusBar.heightAnchor.constraint(equalToConstant: 26),

            scrollView.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: contentIndexStatusBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: detailsBar.topAnchor),

            emptyStateView.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            emptyStateView.topAnchor.constraint(equalTo: resultsPane.topAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: detailsBar.topAnchor),

            detailsBar.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor, constant: 8),
            detailsBar.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor, constant: -8),
            detailsBar.bottomAnchor.constraint(equalTo: resultsPane.bottomAnchor, constant: -4),
            detailsBar.heightAnchor.constraint(equalToConstant: 36),
            detailsLabel.leadingAnchor.constraint(equalTo: detailsBar.leadingAnchor, constant: 12),
            detailsLabel.centerYAnchor.constraint(equalTo: detailsBar.centerYAnchor),

            filterSidebar.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 8),
            filterSidebar.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -8),
            filterSidebar.topAnchor.constraint(equalTo: sidebarContainer.topAnchor, constant: 8),
            filterSidebar.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor, constant: -8),
        ])

        // 详情条高度要能被选中回调改写（语义命中多一行片段），单独持有引用。
        if let heightConstraint = detailsBar.constraints.first(where: {
            $0.firstAttribute == .height && $0.firstItem as? NSView === detailsBar
        }) {
            detailsBarHeightConstraint = heightConstraint
        }

        splitView.setPosition(180, ofDividerAt: 0)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)

        // 外观感知实体背景：主题切换时重新解析 windowBackgroundColor
        let containerView = FFSolidSurfaceView(color: .windowBackgroundColor)
        containerView.translatesAutoresizingMaskIntoConstraints = false

        containerView.addSubview(mainContainer)
        NSLayoutConstraint.activate([
            mainContainer.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            mainContainer.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            mainContainer.topAnchor.constraint(equalTo: containerView.topAnchor),
            mainContainer.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        window.contentView = containerView
    }

    // MARK: - 任务 F11-2: 实体背景容器工厂（v0.6.7）

    /// 创建实体背景 NSView 容器（替代 FFGlassView .panel/.component）。
    /// - Parameter cornerRadius: 圆角（默认 0；卡片样式传 8/10 等）
    /// - Returns: isOpaque=true 的 NSView，背景色为系统动态 controlBackgroundColor。
    private func makeSolidContainer(cornerRadius: CGFloat = 0) -> NSView {
        let view = FFSolidSurfaceView(color: .controlBackgroundColor)
        view.layer?.ff_applyContinuousCorner(cornerRadius)
        view.layer?.cornerCurve = .continuous
        // 不设置 masksToBounds：避免裁剪容器内内容
        return view
    }

    private func makeEmptyStateView() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.isHidden = true
        container.wantsLayer = true

        let icon = NSImageView()
        icon.image = FFIcon.template(.search, size: 44)
        icon.contentTintColor = .tertiaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 44).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 44).isActive = true

        let title = NSTextField(labelWithString: "搜索这台 Mac")
        title.font = FFVisualTokens.Font.emptyTitle
        title.textColor = .labelColor
        title.alignment = .center

        let subtitle = NSTextField(wrappingLabelWithString: "按文件名查找文件；构建内容索引后，还能搜索文件正文。")
        subtitle.font = FFDesign.Text.caption
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center
        subtitle.maximumNumberOfLines = 2
        subtitle.preferredMaxLayoutWidth = 360

        let primary = NSButton(title: "构建内容索引", target: self, action: #selector(emptyStateBuildIndexClicked))
        primary.bezelStyle = .rounded
        primary.controlSize = .large
        primary.keyEquivalent = "\r"
        emptyStatePrimaryButton = primary

        let secondary = NSButton(title: "只搜索文件名", target: self, action: #selector(emptyStateNameOnlyClicked))
        secondary.bezelStyle = .inline
        secondary.controlSize = .small

        let stack = NSStackView(views: [icon, title, subtitle, primary, secondary])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(4, after: title)
        stack.setCustomSpacing(18, after: subtitle)
        stack.setCustomSpacing(6, after: primary)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -48),
        ])
        return container
    }

    /// 构建顶部搜索工具栏（大搜索框 32pt + 控件行）（v0.6.7）
    private func makeSearchToolbar() -> NSView {
        // 任务 F11-2: 实体背景容器（替代 FFGlassView .panel .headerView，v0.6.7）
        let toolbar = makeSolidContainer()

        // 大搜索框（32pt 高）
        searchField = NSSearchField()
        searchField.placeholderString = "输入搜索关键词…"
        searchField.setAccessibilityLabel("搜索关键词")
        searchField.target = self
        searchField.action = #selector(searchClicked)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        // 与主工具栏统一：28pt 高度、13pt 字号、系统清除按钮。
        searchField.font = FFVisualTokens.Font.body
        searchField.controlSize = .regular

        // 控件行：模式切换 + 范围 + 类型 + 修改时间
        modeSegmentedControl = NSSegmentedControl(labels: SearchMode.allCases.map { $0.title }, trackingMode: .selectOne, target: self, action: #selector(modeChanged))
        modeSegmentedControl.selectedSegment = 0
        modeSegmentedControl.controlSize = .small
        modeSegmentedControl.translatesAutoresizingMaskIntoConstraints = false

        scopePopup = NSPopUpButton()
        scopePopup.addItems(withTitles: ["全部范围", "当前位置", "指定位置…"])
        scopePopup.controlSize = .small
        scopePopup.translatesAutoresizingMaskIntoConstraints = false
        scopePopup.target = self
        scopePopup.action = #selector(filterPopupChanged(_:))

        timePopup = NSPopUpButton()
        timePopup.addItems(withTitles: ["任意时间", "今天", "本周", "本月", "今年"])
        timePopup.controlSize = .small
        timePopup.translatesAutoresizingMaskIntoConstraints = false
        timePopup.target = self
        timePopup.action = #selector(filterPopupChanged(_:))

        let controlsStack = NSStackView(views: [modeSegmentedControl, scopePopup, timePopup])
        // 面板默认停在「当前目录」，范围 popup 与段控件同义，初始即隐藏（R4-17）
        scopePopup.isHidden = !Self.showsScopePopup(for: currentMode)
        controlsStack.orientation = .horizontal
        controlsStack.spacing = 8
        controlsStack.alignment = .centerY
        controlsStack.translatesAutoresizingMaskIntoConstraints = false

        toolbar.addSubview(searchField)
        toolbar.addSubview(controlsStack)

        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: toolbar.topAnchor, constant: 8),
            searchField.heightAnchor.constraint(equalToConstant: FFVisualTokens.searchFieldHeight),

            controlsStack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
            controlsStack.trailingAnchor.constraint(lessThanOrEqualTo: toolbar.trailingAnchor, constant: -12),
            controlsStack.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            controlsStack.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -6),
        ])

        return toolbar
    }

    // MARK: - Public API

    /// 显示搜索面板
    /// - Parameters:
    ///   - initialQuery: 初始查询（可选）
    ///   - searchPath: 搜索路径（本地模式使用）
    public func showPanel(initialQuery: String = "", searchPath: String = "") {
        currentPath = searchPath
        // 每次打开面板重置范围选择：清空自定义路径并回到"全部范围"，避免上次选择残留误导
        customScopePath = nil
        scopePopup.selectItem(at: ScopePopupIndex.all.rawValue)
        let query = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchField.stringValue = query
        currentQuery = query
        if !query.isEmpty {
            performSearch()
        } else {
            searchGeneration += 1
            results = []
            filteredResults = []
            resultsTableView.reloadData()
            resultsHeader.stringValue = "就绪"
            updateEmptyState()
        }
        // 确保应用在前台
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        // 显示窗口并置前
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        // 任务 T12: 仅首次显示时居中；之后尊重 setFrameAutosaveName 恢复的用户 frame，
        // 避免每次打开覆盖用户调整过的窗口位置/尺寸。
        if !hasPresentedBefore {
            window?.center()
            hasPresentedBefore = true
        }
        // 设置搜索框为第一响应者
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(self?.searchField)
        }
        // 启动内容索引状态轮询（窗口可见期间）
        startContentIndexPolling()
    }

    /// 关闭面板时停掉仍在跑的本地 Rust 搜索与内容索引状态轮询，避免后台继续遍历
    public override func close() {
        SearchBridge.shared.cancelSearch()
        stopContentIndexPolling()
        super.close()
    }

    // MARK: - Actions

    @objc private func modeChanged() {
        currentMode = SearchMode(rawValue: modeSegmentedControl.selectedSegment) ?? .local
        scopePopup.isHidden = !Self.showsScopePopup(for: currentMode)
        if !currentQuery.isEmpty {
            performSearch()
        }
    }

    @objc private func searchClicked() {
        currentQuery = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        performSearch()
    }

    @objc private func emptyStateBuildIndexClicked() {
        contentIndexActionClicked()
    }

    @objc private func emptyStateNameOnlyClicked() {
        searchField.placeholderString = "输入文件名…"
        window?.makeFirstResponder(searchField)
    }

    private func updateEmptyState() {
        guard emptyStateView != nil else { return }
        let status = ContentIndexBridge.shared.status()
        let shouldShow = currentQuery.isEmpty
            && filteredResults.isEmpty
            && !isSearching
            && status != .indexing
        emptyStateView.isHidden = !shouldShow
        scrollView.isHidden = shouldShow
        resultsHeaderContainer.isHidden = shouldShow
        contentIndexStatusBar.isHidden = shouldShow
    }

    @objc private func resultDoubleClicked() {
        guard resultsTableView.clickedRow >= 0,
              resultsTableView.clickedRow < filteredResults.count else { return }
        let result = filteredResults[resultsTableView.clickedRow]
        onNavigateToPath?(result.path)
        close()
    }

    // MARK: - 智能文件夹（B3 SF-3）

    /// 当前筛选面板勾选的标签（标签之间为 AND；排序保证保存结果稳定）。
    private var selectedSearchTags: [String] {
        Array(filterSidebar.config.enabledTags).sorted()
    }

    /// 从当前搜索打开「新建智能文件夹」编辑器：关键词 → 名称包含，已选标签 → 标签条件。
    @objc private func saveAsSmartFolderTapped() {
        guard let window, window.attachedSheet == nil,
              activeSmartFolderEditor == nil else { return }
        let criteria = SmartFolderCriteria.fromSearch(query: currentQuery,
                                                      tags: selectedSearchTags)
        let editor = FFSmartFolderEditorSheetController(folder: nil, initialCriteria: criteria)
        activeSmartFolderEditor = editor
        editor.onDismiss = { [weak self, weak editor] in
            guard let self, let editor, self.activeSmartFolderEditor === editor else { return }
            self.activeSmartFolderEditor = nil
        }
        guard editor.present(asSheetFor: window) else {
            activeSmartFolderEditor = nil
            return
        }
    }

    // MARK: - Search

    private func performSearch() {
        guard !currentQuery.isEmpty else {
            searchGeneration += 1
            contentMatches = nil
            contentQueryInFlight = false
            results = []
            filteredResults = []
            isSearching = false
            progressIndicator.stopAnimation(nil)
            resultsTableView.reloadData()
            resultsHeader.stringValue = "请输入搜索关键词"
            updateEmptyState()
            return
        }

        // D1: 自增代次，使旧搜索的迟到回调被丢弃
        searchGeneration += 1
        // 实际停掉仍在跑的本地 Rust 搜索（不再只是丢弃迟到结果）
        SearchBridge.shared.cancelSearch()
        // 清空内容匹配缓存：新查询需重新走一次索引查询
        contentMatches = nil
        contentQueryInFlight = false
        let generation = searchGeneration
        results = []
        filteredResults = []
        resultsTableView.reloadData()
        isSearching = true
        progressIndicator.startAnimation(nil)
        resultsHeader.stringValue = "搜索中…"
        searchStartTime = Date()
        updateEmptyState()

        switch currentMode {
        case .local:
            performLocalSearch(generation: generation)
        case .global:
            performGlobalSearch(generation: generation)
        case .semantic:
            performSemanticSearch(generation: generation)
        }
    }

    private func performLocalSearch(generation: Int) {
        let path = currentPath.isEmpty
            ? FileManager.default.homeDirectoryForCurrentUser.path
            : currentPath

        // D5: 结果批量刷新。每结果立即 reloadData 是 O(n²)（每次过滤全表+重载），
        // 改为每 32 条刷新一次，最后一条强制刷新。
        searchBatchPending = 0

        SearchBridge.shared.search(
            path: path,
            query: currentQuery,
            resultHandler: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self, self.searchGeneration == generation else { return }
                    self.results.append(result)
                    self.searchBatchPending += 1
                    if self.searchBatchPending >= 32 {
                        self.searchBatchPending = 0
                        self.applyFiltersAndReload()
                    }
                }
            },
            completion: { [weak self] error in
                DispatchQueue.main.async {
                    guard let self = self, self.searchGeneration == generation else { return }
                    if self.searchBatchPending > 0 {
                        self.searchBatchPending = 0
                        self.applyFiltersAndReload()
                    }
                    self.isSearching = false
                    self.progressIndicator.stopAnimation(nil)
                    self.updateResultsHeader(error: error)
                }
            }
        )
    }

    /// v0.8.1 Task 5.1：本地混合检索（FTS5 词法 + 本地向量，RRF 融合）。
    /// 索引未就绪时把状态写进结果头，绝不在主线程读文件兜底。
    private func performSemanticSearch(generation: Int) {
        let status = ContentIndexBridge.shared.status()
        guard status == .ready else {
            isSearching = false
            progressIndicator.stopAnimation(nil)
            results = []
            filteredResults = []
            hybridSnippets = [:]
            resultsTableView.reloadData()
            let descriptor = Self.contentIndexStatusDescriptor(
                status: status,
                stats: ContentIndexBridge.shared.stats()
            )
            resultsHeader.stringValue = "内容语义搜索需要先建立索引：\(descriptor.label)"
            updateEmptyState()
            return
        }

        ContentIndexBridge.shared.hybridQuery(currentQuery, maxResults: 200) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.searchGeneration == generation else { return }
                self.isSearching = false
                self.progressIndicator.stopAnimation(nil)
                switch result {
                case .success(let hits):
                    self.hybridSnippets = Dictionary(
                        hits.map { ($0.path, $0.snippet) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    self.results = hits.map { hit in
                        FFSearchResult(
                            path: hit.path,
                            name: hit.name,
                            size: hit.size,
                            modified: hit.modified,
                            isDir: false
                        )
                    }
                    self.applyFiltersAndReload()
                    self.updateResultsHeader(error: nil)
                case .failure(let error):
                    self.hybridSnippets = [:]
                    self.results = []
                    self.filteredResults = []
                    self.resultsTableView.reloadData()
                    self.updateResultsHeader(error: error)
                }
            }
        }
    }

    private func performGlobalSearch(generation: Int) {
        SpotlightBridge.shared.search(query: currentQuery) { [weak self] results in
            DispatchQueue.main.async {
                guard let self = self, self.searchGeneration == generation else { return }
                self.isSearching = false
                self.results = results
                self.applyFiltersAndReload()
                self.progressIndicator.stopAnimation(nil)
                self.updateResultsHeader(error: nil)
            }
        }
    }

    private func updateResultsHeader(error: Error?) {
        let elapsed = searchStartTime.map { Date().timeIntervalSince($0) } ?? 0
        if let error = error {
            resultsHeader.stringValue = "错误: \(error.localizedDescription)"
        } else {
            resultsHeader.stringValue = "找到 \(filteredResults.count) 个结果 · 用时 \(String(format: "%.2f", elapsed)) 秒"
        }
    }

    // MARK: - 筛选应用

    /// F9-D: 工具栏 popup 变更时触发重新筛选（scopePopup 切到"指定位置…"时先弹路径选择器）
    @objc private func filterPopupChanged(_ sender: NSPopUpButton) {
        // "指定位置…" 选中时弹出路径选择器，让用户选择目标目录
        if sender === scopePopup,
           ScopePopupIndex(rawValue: scopePopup.indexOfSelectedItem) == .customLocation {
            promptForCustomScopePath()
            return
        }
        applyFiltersAndReload()
    }

    /// F9-D: 弹出 NSOpenPanel 让用户选择"指定位置"目录，选定后存入 customScopePath 并重新筛选
    private func promptForCustomScopePath() {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = false
        openPanel.canChooseDirectories = true
        openPanel.allowsMultipleSelection = false
        openPanel.canCreateDirectories = false
        openPanel.prompt = "选择"
        openPanel.title = "选择搜索范围目录"
        // 起始目录优先用 currentPath
        if !currentPath.isEmpty {
            openPanel.directoryURL = URL(fileURLWithPath: currentPath)
        }

        openPanel.beginSheetModal(for: window!) { [weak self] response in
            guard let self = self else { return }
            if response == .OK, let url = openPanel.url {
                self.customScopePath = url.path
                self.applyFiltersAndReload()
            } else {
                // 用户取消：回退到"全部范围"并清空自定义路径，避免误导
                self.customScopePath = nil
                self.scopePopup.selectItem(at: ScopePopupIndex.all.rawValue)
                self.applyFiltersAndReload()
            }
        }
    }

    /// 根据筛选侧边栏配置过滤结果并重载表格。
    /// 内容包含时先确保索引查询在途（异步），其余筛选同步执行。
    private func applyFiltersAndReload() {
        let config = filterSidebar.config
        if config.matchContent && !currentQuery.isEmpty {
            ensureContentMatches(for: currentQuery)
        } else {
            contentMatches = nil
        }
        reloadFilteredResults()
    }

    /// 确保当前查询的内容匹配集合已就绪：索引就绪时异步发起一次索引查询，
    /// 未就绪时内容筛选禁用（不回退到主线程逐文件读取）。
    private func ensureContentMatches(for query: String) {
        guard ContentIndexBridge.shared.status() == .ready else {
            contentMatches = nil
            return
        }
        if contentMatches != nil || contentQueryInFlight { return }
        contentQueryInFlight = true
        let generation = searchGeneration
        let escaped = escapeContentQuery(query)
        ContentIndexBridge.shared.query(escaped, maxResults: 500) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard self.searchGeneration == generation else { return }
                self.contentQueryInFlight = false
                switch result {
                case .success(let matches):
                    self.contentMatches = matches
                case .failure:
                    self.contentMatches = []
                }
                self.reloadFilteredResults()
            }
        }
    }

    /// 实际执行筛选（同步，纯内存集合成员判断）+ 重载表格。
    private func reloadFilteredResults() {
        let config = filterSidebar.config
        let scopeIndex = ScopePopupIndex(rawValue: scopePopup.indexOfSelectedItem) ?? .all
        let timeIndex = timePopup.indexOfSelectedItem
        let now = Date()
        let calendar = Calendar.current

        // 计算 scope 过滤所需的前缀路径（nil 表示不限制路径）
        let scopePrefixPath: String? = {
            switch scopeIndex {
            case .all:
                return nil
            case .currentLocation:
                return currentPath.isEmpty ? nil : normalizePath(currentPath)
            case .customLocation:
                guard let custom = customScopePath, !custom.isEmpty else { return nil }
                return normalizePath(custom)
            }
        }()

        let query = currentQuery

        // N01：标签筛选此前只在「另存为智能文件夹」里被读，结果列表本身完全忽略它，
        // 用户勾了标签却看到不相关的行。这里把选中标签反查成本地索引的路径并集
        // （TagIndexStore 是内存字典 + queue.sync，零磁盘 I/O，可以放在过滤闭包前）。
        // 只查本地索引不跑 mdfind：搜索面板每次按键都重算，起子进程不可接受。
        let tagFilterPaths: Set<String>? = {
            let tags = config.enabledTags
            guard !tags.isEmpty else { return nil }
            var union = Set<String>()
            for tag in tags {
                union.formUnion(TagIndexStore.shared.paths(forTagNamed: tag))
            }
            return union
        }()

        filteredResults = results.filter { result in
            // 范围筛选：只保留路径以指定前缀开头的结果
            if let prefix = scopePrefixPath {
                if !isPath(result.path, under: prefix) { return false }
            }
            // 标签筛选（侧边栏「标签」分区）：选中标签之间是「或」，与其它条件是与
            if let tagPaths = tagFilterPaths {
                if !tagPaths.contains(normalizePath(result.path)) { return false }
            }
            // 文件类型筛选（侧边栏）
            if !config.enabledTypes.isEmpty {
                let matched = fileTypeOf(result)
                if !config.enabledTypes.contains(matched) { return false }
            }
            // 修改时间筛选（工具栏 popup）
            if timeIndex > 0 {
                let modDate = Date(timeIntervalSince1970: TimeInterval(result.modified))
                let cutoff: Date?
                switch timeIndex {
                case 1: cutoff = calendar.date(byAdding: .day, value: -1, to: now)
                case 2: cutoff = calendar.date(byAdding: .day, value: -7, to: now)
                case 3: cutoff = calendar.date(byAdding: .month, value: -1, to: now)
                case 4: cutoff = calendar.date(byAdding: .year, value: -1, to: now)
                default: cutoff = nil
                }
                if let cutoff = cutoff, modDate < cutoff { return false }
            }
            // 内容语义档的结果来自索引召回：文件名里根本没有关键词是常态，
            // 再要求「文件名包含」会把向量臂的命中全数丢掉（真机上表现为永远 0 结果）。
            // 所以语义档跳过这条过滤，过滤权交给下面的内容匹配与类型/时间筛选。
            if config.matchFileName && !query.isEmpty && !currentMode.requiresContentIndex {
                if config.caseSensitive {
                    if !result.name.contains(query) { return false }
                } else {
                    if !result.name.lowercased().contains(query.lowercased()) { return false }
                }
            }
            // 内容包含：用索引查询的匹配路径 Set 做 O(1) 成员判断，不再逐文件读取
            if config.matchContent && !query.isEmpty {
                if let matches = contentMatches, !matches.contains(result.path) {
                    return false
                }
                // contentMatches == nil：索引未就绪/查询未完成，内容筛选禁用（不过滤、不读文件）
            }
            return true
        }
        resultsTableView.reloadData()
        if isSearching {
            // 搜索进行中：显示省略号表示仍在更新
            resultsHeader.stringValue = "找到 \(filteredResults.count) 个结果…"
        } else {
            resultsHeader.stringValue = "找到 \(filteredResults.count) 个结果"
        }
        updateEmptyState()
    }

    /// FTS5 phrase 查询转义（契约 §8.4）：双引号包裹 + 内部双引号翻倍，
    /// 避免空格/引号/AND/OR/NEAR 被当作 FTS5 语法，实现子串式包含匹配。
    private func escapeContentQuery(_ query: String) -> String {
        let escaped = query.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    // MARK: - 内容索引状态

    /// 内容索引状态栏描述（纯函数，供 UI 与单元测试共用）。
    /// 契约 §6.2 逐状态唯一映射：label / 是否显示进度 / 动作按钮文案与可见性。
    struct ContentIndexStatusDescriptor: Equatable {
        let label: String
        let showsProgress: Bool
        let showsActionButton: Bool
        let actionTitle: String
    }

    static func contentIndexStatusDescriptor(status: ContentIndexStatus,
                                             stats: ContentIndexStats?) -> ContentIndexStatusDescriptor {
        switch status {
        case .empty:
            return ContentIndexStatusDescriptor(label: "内容索引尚未构建",
                                                showsProgress: false, showsActionButton: true, actionTitle: "构建索引")
        case .indexing:
            let paused = stats?.paused ?? false
            return ContentIndexStatusDescriptor(label: paused ? "内容索引构建已暂停" : "正在构建内容索引…",
                                                showsProgress: true, showsActionButton: true,
                                                actionTitle: paused ? "继续" : "取消")
        case .ready:
            return ContentIndexStatusDescriptor(label: "内容索引就绪（\(stats?.documentCount ?? 0) 个文件）",
                                                showsProgress: false, showsActionButton: true, actionTitle: "重建")
        case .error:
            return ContentIndexStatusDescriptor(label: "内容索引错误：\(stats?.error ?? "未知错误")",
                                                showsProgress: false, showsActionButton: true, actionTitle: "重试")
        case .cancelled:
            return ContentIndexStatusDescriptor(label: "内容索引构建已取消",
                                                showsProgress: false, showsActionButton: true, actionTitle: "继续构建")
        case .unavailable:
            return ContentIndexStatusDescriptor(label: "内容搜索不可用",
                                                showsProgress: false, showsActionButton: false, actionTitle: "")
        }
    }

    /// 结果详情文案（纯函数，供选中回调与单元测试共用）。
    /// - nil：无选中占位
    /// - 非 nil：第一行 名称 · 大小 · 修改时间，第二行完整路径
    static func detailsText(for result: FFSearchResult?) -> String {
        guard let result = result else { return "选择一个结果以查看详情" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let sizeText = formatter.string(fromByteCount: Int64(result.size))
        let dateText = result.modified > 0 ? FFFormat.date(Date(timeIntervalSince1970: TimeInterval(result.modified))) : "未知时间"
        return "\(result.name) · \(sizeText) · 修改于 \(dateText)\n\(result.path)"
    }

    /// v0.8.1 Task 5.1：语义检索的结果详情。
    /// 多出一行命中片段——用户判断「为什么这条被召回」全靠它。
    static func semanticDetailsText(for result: FFSearchResult?, snippet: String?) -> String {
        let base = detailsText(for: result)
        guard result != nil, let snippet = snippet, !snippet.isEmpty else { return base }
        return base + "\n命中片段：\(snippet)"
    }

    private func startContentIndexPolling() {
        stopContentIndexPolling()
        updateContentIndexStatusUI()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.updateContentIndexStatusUI()
        }
        RunLoop.main.add(timer, forMode: .common)
        contentIndexPollTimer = timer
    }

    private func stopContentIndexPolling() {
        contentIndexPollTimer?.invalidate()
        contentIndexPollTimer = nil
    }

    /// 内容索引状态机 → 状态行 UI（契约 §6.2 逐状态唯一映射，映射表抽为纯函数供测试）。
    private func updateContentIndexStatusUI() {
        let status = ContentIndexBridge.shared.status()
        let stats = ContentIndexBridge.shared.stats()
        let descriptor = Self.contentIndexStatusDescriptor(status: status, stats: stats)

        contentIndexStatusLabel.stringValue = descriptor.label

        if descriptor.showsProgress {
            if let stats = stats, stats.totalCandidates > 0 {
                contentIndexProgress.isIndeterminate = false
                contentIndexProgress.maxValue = Double(stats.totalCandidates)
                contentIndexProgress.doubleValue = Double(stats.processed)
            } else {
                contentIndexProgress.isIndeterminate = true
            }
            contentIndexProgress.isHidden = false
            contentIndexProgress.startAnimation(nil)
        } else {
            contentIndexProgress.isHidden = true
            contentIndexProgress.stopAnimation(nil)
        }

        updateEmptyState()
        contentIndexActionButton.isHidden = !descriptor.showsActionButton || !emptyStateView.isHidden
        if descriptor.showsActionButton {
            contentIndexActionButton.title = descriptor.actionTitle
        }
    }

    @objc private func contentIndexActionClicked() {
        let status = ContentIndexBridge.shared.status()
        switch status {
        case .empty, .error, .cancelled:
            startContentIndexBuild(mode: .incremental)
        case .indexing:
            if ContentIndexBridge.shared.stats()?.paused == true {
                ContentIndexBridge.shared.resume()
            } else {
                ContentIndexBridge.shared.cancel()
            }
        case .ready:
            startContentIndexBuild(mode: .rebuild)
        case .unavailable:
            break
        }
        updateContentIndexStatusUI()
    }

    private func startContentIndexBuild(mode: ContentIndexMode) {
        let root = NSHomeDirectory()
        _ = ContentIndexBridge.shared.start(rootPath: root, mode: mode)
    }

    /// F9-D: 规范化路径：去掉末尾的 "/"（根目录 "/" 除外），统一用于前缀比较
    private func normalizePath(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") {
            p = String(p.dropLast())
        }
        return p
    }

    /// F9-D: 判断 childPath 是否位于 parentPath 之下（含 parentPath 自身）
    /// 用前缀比较并确保边界是目录分隔符，避免 "/a/b" 误匹配 "/a/bc"
    private func isPath(_ childPath: String, under parentPath: String) -> Bool {
        let child = normalizePath(childPath)
        let parent = normalizePath(parentPath)
        if child == parent { return true }
        // 父路径为根目录 "/" 时，所有路径都匹配
        if parent == "/" { return true }
        return child.hasPrefix(parent + "/")
    }

    /// 根据文件扩展名推断 FileTypeFilter
    private func fileTypeOf(_ result: FFSearchResult) -> FileTypeFilter {
        let ext = (result.name as NSString).pathExtension.lowercased()
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "heic", "tiff", "bmp", "webp", "svg"]
        let videoExts: Set<String> = ["mp4", "mov", "avi", "mkv", "m4v", "wmv", "flv"]
        let audioExts: Set<String> = ["mp3", "wav", "aac", "flac", "m4a", "ogg"]
        let docExts: Set<String> = ["doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "rtf", "pages", "numbers", "key"]
        if ext == "pdf" { return .pdf }
        if imageExts.contains(ext) { return .image }
        if videoExts.contains(ext) { return .video }
        if audioExts.contains(ext) { return .audio }
        if docExts.contains(ext) { return .document }
        return .other
    }
}

// MARK: - NSTableViewDataSource

extension SearchPanelController: NSTableViewDataSource {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        return filteredResults.count
    }
}

// MARK: - NSTableViewDelegate

extension SearchPanelController: NSTableViewDelegate {
    /// 任务 T12: 选中结果后更新详情栏（替代静态"选择一个结果以查看详情"死 UI）。
    /// 无选中时回退占位文案；文案由纯函数 detailsText 生成（可单测）。
    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView, tableView === resultsTableView else { return }
        let row = resultsTableView.selectedRow
        guard row >= 0, row < filteredResults.count else {
            detailsLabel?.stringValue = Self.detailsText(for: nil)
            return
        }
        let selected = filteredResults[row]
        let snippet = currentMode.requiresContentIndex ? hybridSnippets[selected.path] : nil
        detailsLabel?.stringValue = currentMode.requiresContentIndex
            ? Self.semanticDetailsText(for: selected, snippet: snippet)
            : Self.detailsText(for: selected)
        // 有命中片段才需要第三行，条高跟着切换；否则保持 36pt 不白占位。
        let needsExtraLine = !(snippet ?? "").isEmpty
        if let constraint = detailsBarHeightConstraint,
           constraint.constant != (needsExtraLine ? 52 : 36) {
            constraint.constant = needsExtraLine ? 52 : 36
        }
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < filteredResults.count else { return nil }
        let result = filteredResults[row]

        let cellID = NSUserInterfaceItemIdentifier(tableColumn?.identifier.rawValue ?? "")
        let identifier = tableColumn?.identifier.rawValue ?? ""

        if identifier == "name" {
            // 名称列：使用双行堆叠 cell
            let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? FFSearchNameCell
                ?? FFSearchNameCell()
            cell.identifier = cellID
            cell.configure(name: result.name, path: result.path)
            // T13: 搜索结果行无障碍标签（文件名 + 大小）
            cell.setAccessibilityLabel(FileEntryAccessibility.searchResultLabel(result))
            return cell
        }

        // 其他列：标准单行 cell
        let cellView = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cellView.identifier = cellID

        if cellView.textField == nil {
            let tf = NSTextField(labelWithString: "")
            tf.font = FFDesign.Text.base
            tf.lineBreakMode = .byTruncatingTail
            cellView.addSubview(tf)
            cellView.textField = tf
            tf.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
            ])
        }

        switch identifier {
        case "size":
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            cellView.textField?.stringValue = formatter.string(fromByteCount: Int64(result.size))
        case "modified":
            if result.modified > 0 {
                let date = Date(timeIntervalSince1970: TimeInterval(result.modified))
                cellView.textField?.stringValue = FFFormat.date(date)
            } else {
                cellView.textField?.stringValue = "—"
            }
        default:
            break
        }

        return cellView
    }
}
