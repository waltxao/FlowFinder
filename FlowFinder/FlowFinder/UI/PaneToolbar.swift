import Cocoa
import Combine

// MARK: - PaneToolbarDelegate

protocol PaneToolbarDelegate: AnyObject {
    func paneToolbarDidClickBack(_ toolbar: PaneToolbar)
    func paneToolbarDidClickForward(_ toolbar: PaneToolbar)
    func paneToolbarDidClickUp(_ toolbar: PaneToolbar)
    func paneToolbarDidClickRefresh(_ toolbar: PaneToolbar)
    func paneToolbar(_ toolbar: PaneToolbar, didChangeSearchQuery query: String)
    func paneToolbar(_ toolbar: PaneToolbar, didChangeSearchScope scope: FFSearchScope)
    func paneToolbar(_ toolbar: PaneToolbar, didChangeSortField field: SortField, ascending: Bool)
    func paneToolbar(_ toolbar: PaneToolbar, didChangeGroupBy groupBy: String)
    func paneToolbar(_ toolbar: PaneToolbar, didChangeViewMode mode: ViewMode)
    func paneToolbar(_ toolbar: PaneToolbar, didClickPath path: String)
    /// 搜索框内按 ↓ / ↑：把键盘焦点交给本面板的文件视图并选中首 / 末项。
    /// 核心旅程 J3（⌘F → ↑↓ → Enter）在「↓ 进入结果列表」这一环原先断掉。
    func paneToolbarDidRequestMoveToResults(_ toolbar: PaneToolbar, toLast: Bool)
    /// 搜索框内按 Enter：打开当前结果（无选中则取第一个结果）
    func paneToolbarDidRequestOpenResult(_ toolbar: PaneToolbar)
}

// MARK: - PaneToolbarDelegate 默认实现
extension PaneToolbarDelegate {
    func paneToolbarDidRequestMoveToResults(_ toolbar: PaneToolbar, toLast: Bool) {}
    func paneToolbarDidRequestOpenResult(_ toolbar: PaneToolbar) {}
}

// MARK: - PaneToolbar

class PaneToolbar: NSView, FFRegionAware {

    /// 工具栏属于面板区：按下只给按压反馈，不产生任何拖动
    var ffRegion: FFRegion { .panel }
    weak var delegate: PaneToolbarDelegate?

    // 2026-10-20 #1：拖工具栏空白 = 拖操作面板（语义上等于拖当前那个标签）
    var side: PaneSide = .left



    /// 单面板且只有一个标签时，拖面板没有第二个标签可搬，
    /// 退化为「拖窗口」（SPEC-2026-10-20 §1.4 第 1 行）。由 MainWindowController 写入。

    // Row 1: Navigation
    private var backButton: NSButton!
    private var forwardButton: NSButton!
    private var upButton: NSButton!
    private var refreshButton: NSButton!
    private var row1: NSStackView!

    // Row 2: Search + Sort + Group + View
    /// 1.4 自定义搜索框（替代 NSSearchField）：图标 + 文本框，放入实体容器
    /// （Wave4 Task 1：容器由 FFGlassView 玻璃改实体，见 setupRow2 注释）
    private var searchContainer: NSView!
    private var searchTextField: NSTextField!
    private var scopePopup: NSPopUpButton!
    private(set) var searchScope: FFSearchScope = .current
    private var isProgrammaticSearchUpdate = false
    private var sortPopup: NSPopUpButton!
    private var groupPopup: NSPopUpButton!
    private var listViewButton: NSButton!
    private var gridViewButton: NSButton!
    /// R4-03：窄面板下收纳被收起的文字下拉（分组 / 范围 / 排序）
    private var row2OverflowButton: NSButton!
    /// 当前收进「更多」的槽位（空 = 行宽充足，全部行内显示）
    private(set) var row2OverflowedSlots: Set<FFToolbarRow2Fit.Slot> = []
    /// 第二行唯一的设置入口（R19-2 D-08）：显示开关 + 显示列 + 第二行配置并入同一个菜单。
    var displaySettingsButton: NSButton!

    // 任务 F3: BreadcrumbBar 嵌入 Row1（刷新按钮后），紧贴刷新按钮
    private var breadcrumbBar: BreadcrumbBar?

    // 2026-10-19 #10：两行内容的左边缘约束
    private var row1LeadingConstraint: NSLayoutConstraint!
    private var row2LeadingConstraint: NSLayoutConstraint!

    // 2026-10-21：恢复固定两行；第二行内容可按应用级配置隐藏。
    private var row2: FFNonDragStackView!
    private var row2HeightConstraint: NSLayoutConstraint!
    private var toolbarHeightConstraint: NSLayoutConstraint!
    var showsSecondaryRow: Bool { true }
    private(set) var visibleRow2Items: Set<FFToolbarRow2Item> =
        FFToolbarRow2Preferences.defaultItems
    var visibleRow2ItemsForTesting: Set<FFToolbarRow2Item> { visibleRow2Items }
    var searchFieldForTesting: NSTextField { searchTextField }
    var isSearchContainerHiddenForTesting: Bool { searchContainer?.isHidden ?? true }

    /// 左边缘缩进。侧栏隐藏后这一栏顶到窗口最左，红绿灯与「显示侧栏」浮动按钮会压在
    /// 导航按钮上，所以窗口会把这里推到它们右侧；侧栏可见时回到常规 8pt。
    var leadingInset: CGFloat = 16 {
        didSet {
            guard abs(leadingInset - oldValue) > 0.5 else { return }
            row1LeadingConstraint?.constant = leadingInset
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .appearanceChanged, object: nil)
        NotificationCenter.default.removeObserver(self, name: .toolbarRow2PreferencesChanged, object: nil)
    }

    // MARK: - 面板拖拽（2026-10-20 #1）

    /// 工具栏不参与窗口拖动：空白处起手的是「拖面板」
    override var mouseDownCanMoveWindow: Bool { false }

    /// 命中归并：按钮、搜索框、面包屑保留自身命中；
    /// 其余（两行堆栈之间的留白、行尾弹性占位、实体背景）一律归工具栏自己。
    ///
    /// 不做这一步的话，空白处会命中 NSStackView / 占位视图——那是纯排版容器，
    /// 既不响应点击也不响应拖拽，表现为「按住工具栏没反应」；
    /// 而它们默认又会触发窗口拖动，表现为「按住操作面板拖动的是窗口」。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        guard let hit = super.hitTest(point) else { return self }
        if hit === self { return self }
        if hit is NSControl { return hit }
        if let bar = breadcrumbBar, hit.isDescendant(of: bar) { return hit }
        if let container = searchContainer, hit.isDescendant(of: container) { return hit }
        return self
    }

    /// 行宽变化后重新分级（R4-03）。
    ///
    /// 只依据 `row2.bounds.width` 计算，而该宽度由工具栏左右边距决定、
    /// 与行内显示哪些项无关，所以收起不会反过来改变判定结果，不会来回抖动。
    override func layout() {
        super.layout()
        applyRow2Fit(rowWidth: row2?.bounds.width ?? 0)
    }

    /// 按行宽决定哪些文字下拉收进「更多」。
    func applyRow2Fit(rowWidth: CGFloat) {
        guard rowWidth > 0, row2 != nil else { return }
        var enabled = Set<FFToolbarRow2Fit.Slot>()
        if visibleRow2Items.contains(.group) { enabled.insert(.group) }
        if visibleRow2Items.contains(.sort) { enabled.insert(.sort) }
        let dropped = FFToolbarRow2Fit.overflowed(from: enabled, rowWidth: rowWidth)
        // 显隐必须与最新分级一致；早退会在宽度回弹时留下错误的「更多」按钮。
        row2OverflowedSlots = dropped
        applyRow2Visibility()
    }

    // 工具栏空白处的拖动由窗口级 `FFPaneDragController` 接管：
    // 窗口顶部 28pt 是系统标题栏的拖动区，它会先于内容视图吃掉 mouseDown，
    // 必须在事件分发之前拦下来才能把「拖面板」和「拖窗口」分开。

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 不设置 masksToBounds：避免裁剪工具栏内容（按钮、搜索框等）

        // Wave4 Task 1（审计 §1.1 材质去冲突）：工具栏背景由玻璃改实体。
        // 此前 FFGlassView(.panel, .headerView) 玻璃叠在实体操作区卡片上：玻璃模糊不到
        // 同窗内容，只透出 tint+描边（像半透明灰块），且与列表交界处有模糊/清晰突变。
        // 改为操作区「浅一档」实体灰度（FFDesign.operationAreaElevated：日间 #FAFAFA /
        // 夜间 #333333），与操作区基色形成同材质两级灰度；详情栏保留玻璃浮层作层级对比锚点。
        solidBackground = FFNonDragView()
        solidBackground.wantsLayer = true
        solidBackground.translatesAutoresizingMaskIntoConstraints = false
        solidBackground.layer?.backgroundColor = FFDesign.operationAreaElevated.cgColor
        addSubview(solidBackground)
        NSLayoutConstraint.activate([
            solidBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            solidBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            solidBackground.topAnchor.constraint(equalTo: topAnchor),
            solidBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 主题切换时重读令牌刷新实体底色与搜索框描边（cgColor 是快照，不自动跟随）
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshThemeColors),
            name: .appearanceChanged, object: nil
        )

        // 确认稿：26pt 单行（导航 + 面包屑 + 搜索 + 排序/分组 + 视图）
        toolbarHeightConstraint = heightAnchor.constraint(equalToConstant: 26)
        toolbarHeightConstraint.isActive = true

        setupRow1()
        setupRow2()
    }

    // MARK: - Wave4 Task 1: 实体表面主题刷新

    /// 工具栏实体背景视图（替代原 FFGlassView 玻璃背景）
    private var solidBackground: NSView!

    /// 主题切换时刷新实体表面颜色（令牌按 isDark 即时解析，cgColor 需重设）
    @objc private func refreshThemeColors() {
        solidBackground?.layer?.backgroundColor = FFDesign.operationAreaElevated.cgColor
        searchContainer?.layer?.backgroundColor = FFDesign.operationAreaElevated.cgColor
        searchContainer?.layer?.borderColor = NSColor.separatorColor.cgColor
    }

    // MARK: - Row 1: Navigation

    private func setupRow1() {
        backButton = createNavButton(icon: .chevronLeft, action: #selector(backClicked), label: "返回")
        forwardButton = createNavButton(icon: .chevronRight, action: #selector(forwardClicked), label: "前进")
        upButton = createNavButton(icon: .chevronUp, action: #selector(upClicked), label: "上级目录")
        refreshButton = createNavButton(icon: .refreshCw, action: #selector(refreshClicked), label: "刷新")

        row1 = FFNonDragStackView(views: [backButton, forwardButton, upButton, refreshButton])
        row1.orientation = .horizontal
        row1.alignment = .centerY
        row1.spacing = 4
        row1.detachesHiddenViews = false
        row1.translatesAutoresizingMaskIntoConstraints = false
        row1.setContentHuggingPriority(.defaultHigh, for: .vertical)
        // 单行时面包屑可被压缩，把宽度让给搜索与视图控件。
        row1.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        row1.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(row1)

        row1LeadingConstraint = row1.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        // 单行宽度预算：面包屑最多占 160pt，把空间让给搜索/排序/分组/视图。
        // 窄栏再按比例收缩，避免把右侧控件全部挤进「更多」。
        NSLayoutConstraint.activate([
            row1.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row1LeadingConstraint,
            row1.heightAnchor.constraint(equalToConstant: 22),
            row1.widthAnchor.constraint(lessThanOrEqualToConstant: 180),
        ])
    }

    // MARK: - 任务 F3: BreadcrumbBar 嵌入

    /// 接收外部 BreadcrumbBar 并嵌入 Row1（刷新按钮之后，紧贴刷新按钮 4pt）
    /// 由 MainWindowController.createPaneContainer 调用
    func setBreadcrumbBar(_ bar: BreadcrumbBar) {
        breadcrumbBar = bar
        bar.translatesAutoresizingMaskIntoConstraints = false
        // 插入到 row1 的 refreshButton 之后（index 4，位于行尾弹性占位之前）
        row1.insertArrangedSubview(bar, at: 4)
        // 面包屑保持内容宽度（hugging 高于行尾占位），窗口变窄时可被压缩以触发省略号
        bar.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    // MARK: - Row 2: Search + Sort + Group + View

    private func setupRow2() {
        // 1.4 自定义搜索框：实体容器 + 搜索图标 + 无边框文本框
        // Wave4 Task 1（审计 §1.1）：容器由 FFGlassView(.component) 玻璃改实体——玻璃叠在
        // 实体背景上只剩 tint+描边噪感。改用操作区浅一档实体灰度 + 1px 分隔线描边，
        // 与工具栏底同色，靠描边勾勒输入域边界（系统设置风格）。
        searchContainer = FFNonDragView()
        searchContainer.wantsLayer = true
        searchContainer.layer?.backgroundColor = FFDesign.operationAreaElevated.cgColor
        searchContainer.layer?.cornerRadius = 8
        searchContainer.layer?.borderWidth = 1
        searchContainer.layer?.borderColor = NSColor.separatorColor.cgColor
        searchContainer.translatesAutoresizingMaskIntoConstraints = false

        let searchIcon = NSImageView()
        searchIcon.image = FFChromeIcon.image(.search, size: 13)
        searchIcon.contentTintColor = NSColor.secondaryLabelColor
        searchIcon.imageScaling = .scaleProportionallyDown
        searchIcon.translatesAutoresizingMaskIntoConstraints = false

        searchTextField = NSTextField()
        searchTextField.placeholderString = "搜索"
        searchTextField.isBordered = false
        searchTextField.isBezeled = false
        searchTextField.drawsBackground = false
        // Wave2 P0-3：恢复默认焦点环（原 .none 致键盘焦点完全不可见——审计焦点环 §4）
        searchTextField.focusRingType = .default
        searchTextField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        searchTextField.target = self
        searchTextField.action = #selector(searchChanged)
        // 任务 F10-10: 设置 delegate，启用 controlTextDidChange 实时搜索（修复问题11）
        // 此前仅有 target/action，searchChanged 仅在按 Enter 时触发，输入过程无反馈
        searchTextField.delegate = self
        searchTextField.translatesAutoresizingMaskIntoConstraints = false
        searchTextField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let searchStack = FFNonDragStackView(views: [searchIcon, searchTextField])
        searchStack.orientation = .horizontal
        searchStack.alignment = .centerY
        searchStack.spacing = 6
        searchStack.detachesHiddenViews = false
        searchStack.translatesAutoresizingMaskIntoConstraints = false
        searchContainer.addSubview(searchStack)

        NSLayoutConstraint.activate([
            searchStack.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor, constant: 8),
            searchStack.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor, constant: -8),
            searchStack.topAnchor.constraint(equalTo: searchContainer.topAnchor, constant: 2),
            searchStack.bottomAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: -2),
            searchIcon.widthAnchor.constraint(equalToConstant: 13),
            searchIcon.heightAnchor.constraint(equalToConstant: 13),
            searchContainer.heightAnchor.constraint(equalToConstant: 22),
        ])
        searchContainer.widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        // 搜索框 hugging 设为最低（1）：弹性吸收 row2 剩余宽度（窗口越宽搜索框越宽），
        // 右侧图标簇（排序/分组/视图/显示设置）因默认 hugging 更高而固定贴最右。
        searchContainer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)

        // J2-07：搜索框右侧紧凑范围菜单（本栏 / 含子目录 / 双栏）
        scopePopup = NSPopUpButton()
        scopePopup.addItems(withTitles: FFSearchScope.allCases.map { $0.title })
        scopePopup.selectItem(withTitle: FFSearchScope.current.title)
        scopePopup.target = self
        scopePopup.action = #selector(scopeSelected(_:))
        scopePopup.controlSize = .small
        scopePopup.font = FFDesign.Text.sm
        scopePopup.translatesAutoresizingMaskIntoConstraints = false
        scopePopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        scopePopup.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(rawValue: 735), for: .horizontal)
        scopePopup.setAccessibilityLabel("搜索范围")
        scopePopup.toolTip = "搜索范围：本栏 / 含子目录 / 双栏"
        // 确认稿：26pt 单行不显示「本栏」范围选择器；范围改由显示设置菜单调整。
        scopePopup.isHidden = true

        sortPopup = NSPopUpButton()
        sortPopup.addItems(withTitles: SortField.allCases.map { $0.rawValue })
        sortPopup.target = self
        sortPopup.action = #selector(sortSelected(_:))
        sortPopup.translatesAutoresizingMaskIntoConstraints = false
        sortPopup.controlSize = .small
        sortPopup.font = FFDesign.Text.sm

        groupPopup = NSPopUpButton()
        groupPopup.addItems(withTitles: ["无分组", "按种类", "按日期", "按大小"])
        groupPopup.target = self
        groupPopup.action = #selector(groupSelected(_:))
        groupPopup.translatesAutoresizingMaskIntoConstraints = false
        groupPopup.controlSize = .small
        groupPopup.font = FFDesign.Text.sm
        // 防止下拉菜单被横向拉伸：保持固有宽度，剩余宽度全部给搜索框
        sortPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        groupPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        // R4-03：文字下拉的宽度由分级策略写死（覆盖最长标题，有测试守住）。
        // 此前它们随标题浮动，行宽不足时 Auto Layout 不是截断下拉，而是把
        // 28pt 的图标按钮压成 0 宽——视图切换与显示设置直接消失。
        scopePopup.widthAnchor.constraint(equalToConstant: FFToolbarRow2Fit.width(for: .scope)).isActive = true
        sortPopup.widthAnchor.constraint(equalToConstant: FFToolbarRow2Fit.width(for: .sort)).isActive = true
        groupPopup.widthAnchor.constraint(equalToConstant: FFToolbarRow2Fit.width(for: .group)).isActive = true
        sortPopup.heightAnchor.constraint(equalToConstant: 22).isActive = true
        groupPopup.heightAnchor.constraint(equalToConstant: 22).isActive = true

        // R4-03：溢出分级取代 Wave4 Task 6 的「按抗压缩优先级挤压」——
        // 挤压的分档顺序（图标按钮宽度约束优先级最低）恰好让主操作先消失，
        // 实测 1060×700 双栏行宽 416pt < 全部展开 508pt，三个图标按钮全部被压成 0 宽。
        // 现在图标主操作固定 28pt 不让位，文字下拉按 分组 → 范围 → 排序 收进「更多」菜单。
        listViewButton = createViewButton(icon: .list, action: #selector(listViewClicked), label: "列表视图")
        gridViewButton = createViewButton(icon: .grid2x2, action: #selector(gridViewClicked), label: "网格视图")

        updateViewModeHighlight(.list)

        // 任务 D15: 工具按钮分隔符（竖线）
        let toolsSeparator = NSBox()
        toolsSeparator.boxType = .separator
        toolsSeparator.translatesAutoresizingMaskIntoConstraints = false
        toolsSeparator.heightAnchor.constraint(equalToConstant: 16).isActive = true

        // R19-2 D-08：第二行只剩一个设置入口。模板色图标自动适配浅/深色；
        // 菜单内含显示开关、显示列与第二行配置（原齿轮按钮并入此处）。
        displaySettingsButton = createNavButton(icon: .eye,
                                                action: #selector(showDisplaySettingsMenu),
                                                label: "显示设置")
        displaySettingsButton.toolTip = "显示设置（隐藏文件 / 标签 / 后缀 / 列 / 第二行）"

        // R4-03：窄面板下被收起的下拉并入这里，功能不丢、行尾不留空位。
        row2OverflowButton = createNavButton(icon: .ellipsis,
                                             action: #selector(showRow2OverflowMenu),
                                             label: "更多工具栏项目")
        row2OverflowButton.toolTip = "更多（分组 / 搜索范围 / 排序）"
        row2OverflowButton.isHidden = true

        row2 = FFNonDragStackView(views: [
            searchContainer,
            scopePopup,
            sortPopup,
            groupPopup,
            listViewButton, gridViewButton,
            toolsSeparator,
            displaySettingsButton,
            row2OverflowButton,
        ])
        row2.orientation = .horizontal
        row2.alignment = .centerY
        row2.spacing = 4
        // 修复问题 2：默认 distribution 不会拉伸低 hugging 子视图，导致搜索框卡在 120pt 自然宽度、
        // 图标簇挤不到最右、行尾留白。设为 .fill 后，NSStackView 会拉伸水平 hugging 最低的子视图
        // （即 searchContainer，hugging=1）吃掉全部剩余宽度，排序/分组/视图/显示设置等
        // 高 hugging 控件保持固有宽度并整体贴到行最右。
        row2.distribution = .fill
        // 配置隐藏项必须真正让出宽度，而不是留下空位。
        row2.detachesHiddenViews = true
        row2.translatesAutoresizingMaskIntoConstraints = false
        row2.setContentHuggingPriority(.defaultHigh, for: .vertical)
        addSubview(row2)

        row2LeadingConstraint = row2.leadingAnchor.constraint(equalTo: row1.trailingAnchor, constant: 8)
        row2HeightConstraint = row2.heightAnchor.constraint(equalToConstant: 22)
        NSLayoutConstraint.activate([
            row2.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row2LeadingConstraint,
            row2.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row2HeightConstraint,
        ])

        visibleRow2Items = FFToolbarRow2Preferences.visibleItems(
            from: UserDefaults.standard.string(forKey: FFToolbarRow2Preferences.storageKey)
        )
        applyRow2Visibility()
        NotificationCenter.default.addObserver(
            self, selector: #selector(row2PreferencesChanged),
            name: .toolbarRow2PreferencesChanged, object: nil
        )
    }

    func applyRow2Visibility() {
        let searchVisible = visibleRow2Items.contains(.search)
        searchContainer.isHidden = !searchVisible
        // 用户关闭（`visibleRow2Items`）与行宽不足（`row2OverflowedSlots`）都要让位，
        // 后者由 `applyRow2Fit` 在布局时重算，面板变宽会自动回到行内。
        // 26pt 单行不再显示「本栏」范围选择器，范围改由显示设置菜单调整。
        scopePopup.isHidden = true
        sortPopup.isHidden = !visibleRow2Items.contains(.sort) || row2OverflowedSlots.contains(.sort)
        groupPopup.isHidden = !visibleRow2Items.contains(.group) || row2OverflowedSlots.contains(.group)
        listViewButton.isHidden = !visibleRow2Items.contains(.viewMode)
        gridViewButton.isHidden = !visibleRow2Items.contains(.viewMode)
        displaySettingsButton.isHidden = false
        row2OverflowButton.isHidden = row2OverflowedSlots.isEmpty
        needsLayout = true
    }

    func setRow2Item(_ item: FFToolbarRow2Item, visible: Bool) {
        visibleRow2Items = visible
            ? visibleRow2Items.union([item])
            : visibleRow2Items.subtracting([item])
        UserDefaults.standard.set(FFToolbarRow2Preferences.encode(visibleRow2Items),
                                  forKey: FFToolbarRow2Preferences.storageKey)
        // 分级结果依赖「用户开启了哪些项」，先清空交给下一次布局重算（R4-03）
        row2OverflowedSlots = []
        applyRow2Visibility()
        NotificationCenter.default.post(name: .toolbarRow2PreferencesChanged, object: nil)
    }

    @objc private func row2PreferencesChanged() {
        visibleRow2Items = FFToolbarRow2Preferences.visibleItems(
            from: UserDefaults.standard.string(forKey: FFToolbarRow2Preferences.storageKey)
        )
        row2OverflowedSlots = []
        applyRow2Visibility()
    }

    /// 第二行里的图标按钮（供布局与结构断言用）
    func row2Buttons() -> [NSButton] {
        row2.arrangedSubviews.compactMap { $0 as? NSButton }
    }

    /// 「第二行显示」子菜单：四类可配置项，勾选态跟随偏好。
    private func makeRow2Submenu() -> NSMenu {
        let menu = NSMenu()
        for item in FFToolbarRow2Item.allCases {
            let title: String
            switch item {
            case .search: title = "搜索"
            case .sort: title = "排序"
            case .group: title = "分组"
            case .viewMode: title = "列表 / 图标"
            }
            let menuItem = NSMenuItem(title: title,
                                      action: #selector(toggleRow2Item(_:)),
                                      keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = item.rawValue
            menuItem.state = visibleRow2Items.contains(item) ? .on : .off
            menu.addItem(menuItem)
        }
        return menu
    }

    /// 显示设置里的搜索范围子菜单（单行工具栏不再显示范围下拉）。
    private func makeScopeSubmenu() -> NSMenu {
        let menu = NSMenu()
        for scope in FFSearchScope.allCases {
            let item = NSMenuItem(title: scope.title,
                                  action: #selector(scopeMenuItemSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = scope.rawValue
            item.state = scope == searchScope ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    @objc private func scopeMenuItemSelected(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let scope = FFSearchScope(rawValue: raw) else { return }
        scopePopup.selectItem(withTitle: scope.title)
        scopeSelected(scopePopup)
    }

    @objc private func toggleRow2Item(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let item = FFToolbarRow2Item(rawValue: raw) else { return }
        setRow2Item(item, visible: !visibleRow2Items.contains(item))
    }

    // MARK: - R4-03: 窄面板「更多」菜单

    /// 被行宽收起的下拉逐项列在这里，标题带上当前值，勾选态与行内下拉同一份状态。
    /// 与按钮动作同一份代码，测试直接断言结构。
    func makeRow2OverflowMenu() -> NSMenu {
        let menu = NSMenu(title: "更多")
        menu.autoenablesItems = false
        if row2OverflowedSlots.contains(.scope) {
            menu.addItem(makeOverflowSubmenu(label: "搜索范围",
                                             options: FFSearchScope.allCases.map { $0.title },
                                             current: scopePopup.titleOfSelectedItem,
                                             action: #selector(overflowScopeSelected(_:))))
        }
        if row2OverflowedSlots.contains(.sort) {
            menu.addItem(makeOverflowSubmenu(label: "排序",
                                             options: SortField.allCases.map { $0.rawValue },
                                             current: sortPopup.titleOfSelectedItem,
                                             action: #selector(overflowSortSelected(_:))))
        }
        if row2OverflowedSlots.contains(.group) {
            menu.addItem(makeOverflowSubmenu(label: "分组",
                                             options: ["无分组", "按种类", "按日期", "按大小"],
                                             current: groupPopup.titleOfSelectedItem,
                                             action: #selector(overflowGroupSelected(_:))))
        }
        return menu
    }

    private func makeOverflowSubmenu(label: String,
                                     options: [String],
                                     current: String?,
                                     action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: current.map { "\(label)：\($0)" } ?? label,
                             action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: label)
        submenu.autoenablesItems = false
        for option in options {
            let optionItem = NSMenuItem(title: option, action: action, keyEquivalent: "")
            optionItem.target = self
            optionItem.state = option == current ? .on : .off
            submenu.addItem(optionItem)
        }
        item.submenu = submenu
        return item
    }

    /// 在按钮下方弹出「更多」菜单
    @objc private func showRow2OverflowMenu() {
        let menu = makeRow2OverflowMenu()
        let location = NSPoint(x: 0, y: row2OverflowButton.bounds.height + 2)
        menu.popUp(positioning: nil, at: location, in: row2OverflowButton)
    }

    // 选择仍写回原下拉，保持 `setSortField` / `setGroupBy` / `setSearchScope`
    // 的双栏镜像与后续读取路径只有一份真相。
    @objc private func overflowScopeSelected(_ sender: NSMenuItem) {
        scopePopup.selectItem(withTitle: sender.title)
        scopeSelected(scopePopup)
    }

    @objc private func overflowSortSelected(_ sender: NSMenuItem) {
        sortPopup.selectItem(withTitle: sender.title)
        sortSelected(sortPopup)
    }

    @objc private func overflowGroupSelected(_ sender: NSMenuItem) {
        groupPopup.selectItem(withTitle: sender.title)
        groupSelected(groupPopup)
    }

    // MARK: - Button Factory

    /// 创建访达风格的圆形药丸按钮
    /// - compressionPriority: Wave4 Task 6 溢出分级——非 nil 时按钮的固定 28pt 宽度约束
    ///   与横向抗压缩优先级同步降为该值（图标按钮才可能在窗口缩窄时按分级让位/截断；
    ///   required 宽度约束会让抗压缩分级形同虚设）。Row1 导航按钮不传（保持固定不压缩）。
    private func createNavButton(icon: FFIconName, action: Selector, label: String, compressionPriority: NSLayoutConstraint.Priority? = nil) -> NSButton {
        let button = NSButton()
        button.image = FFChromeIcon.image(icon, size: 16)
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityLabel(label)
        let widthConstraint = button.widthAnchor.constraint(equalToConstant: 22)
        if let priority = compressionPriority {
            widthConstraint.priority = priority
            button.setContentCompressionResistancePriority(priority, for: .horizontal)
        }
        widthConstraint.isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    /// 创建视图切换按钮（访达风格圆形药丸）
    /// - compressionPriority: 同 createNavButton（Wave4 Task 6 溢出分级）
    private func createViewButton(icon: FFIconName, action: Selector, label: String, compressionPriority: NSLayoutConstraint.Priority? = nil) -> NSButton {
        let button = NSButton()
        button.image = FFIcon.template(icon, size: 16)
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityLabel(label)
        let widthConstraint = button.widthAnchor.constraint(equalToConstant: 22)
        if let priority = compressionPriority {
            widthConstraint.priority = priority
            button.setContentCompressionResistancePriority(priority, for: .horizontal)
        }
        widthConstraint.isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    // MARK: - Public API

    func setPath(_ path: String) {
        // 面包屑已移至 BreadcrumbBar，此方法保留为空以兼容现有调用
    }

    func setCanGoBack(_ canGoBack: Bool) { backButton.isEnabled = canGoBack }
    func setCanGoForward(_ canGoForward: Bool) { forwardButton.isEnabled = canGoForward }
    func setViewMode(_ mode: ViewMode) { updateViewModeHighlight(mode) }

    func setSortField(_ field: SortField) {
        sortPopup.selectItem(withTitle: field.rawValue)
    }

    func setGroupBy(_ groupBy: String) {
        let title: String
        switch groupBy {
        case "kind": title = "按种类"
        case "date": title = "按日期"
        case "size": title = "按大小"
        default: title = "无分组"
        }
        groupPopup.selectItem(withTitle: title)
    }

    /// Wave2 P1：聚焦本面板搜索框（⌘F 分流入口；面板内筛选框获得全键盘可达性）
    func focusSearchField() {
        window?.makeFirstResponder(searchTextField)
    }

    /// J2-07：程序化同步范围菜单（不触发 delegate）。
    func setSearchScope(_ scope: FFSearchScope) {
        guard searchScope != scope else { return }
        searchScope = scope
        scopePopup.selectItem(withTitle: scope.title)
    }

    /// J2-07：程序化同步搜索词（双栏镜像用，不触发 delegate）。
    /// B2：单栏时搜索由大标题区承担，隐藏工具栏搜索框；双栏恢复。
    func setSearchQuery(_ query: String) {
        guard searchTextField.stringValue != query else { return }
        isProgrammaticSearchUpdate = true
        searchTextField.stringValue = query
        isProgrammaticSearchUpdate = false
    }

    var scopePopupForTesting: NSPopUpButton { scopePopup }
    var sortPopupForTesting: NSPopUpButton { sortPopup }
    var groupPopupForTesting: NSPopUpButton { groupPopup }
    var row1ForTesting: NSStackView { row1 }
    var row2ForTesting: NSStackView? { row2 }
    var searchContainerForTesting: NSView { searchContainer }
    var toolbarHeightForTesting: CGFloat { toolbarHeightConstraint?.constant ?? bounds.height }
    var listViewButtonForTesting: NSButton { listViewButton }
    var gridViewButtonForTesting: NSButton { gridViewButton }
    var row2OverflowButtonForTesting: NSButton { row2OverflowButton }

    /// Wave2 P0-1：返回本工具栏参与 keyViewLoop 的控件（数组顺序即 Tab 顺序）：
    /// 搜索框 → 排序 → 分组 → 视图分段（列表/网格切换按钮）。链尾由 MainWindowController
    /// 接到当前视图模式的文件列表/网格，再经窗口级 keyViewLoop 流转到另一面板。
    func keyViewControls() -> [NSView] {
        [searchTextField, sortPopup, groupPopup, listViewButton, gridViewButton,
         displaySettingsButton, row2OverflowButton]
            .compactMap { $0 }
            .filter { !$0.isHiddenOrHasHiddenAncestor }
    }

    private func updateViewModeHighlight(_ mode: ViewMode) {
        listViewButton.highlight(mode == .list)
        gridViewButton.highlight(mode == .grid)
    }

    // MARK: - Actions

    @objc private func backClicked() { delegate?.paneToolbarDidClickBack(self) }
    @objc private func forwardClicked() { delegate?.paneToolbarDidClickForward(self) }
    @objc private func upClicked() { delegate?.paneToolbarDidClickUp(self) }
    @objc private func refreshClicked() { delegate?.paneToolbarDidClickRefresh(self) }
    @objc private func searchChanged() {
        delegate?.paneToolbar(self, didChangeSearchQuery: searchTextField.stringValue)
    }

    @objc private func scopeSelected(_ sender: NSPopUpButton) {
        guard let title = sender.titleOfSelectedItem,
              let scope = FFSearchScope(rawValue: title) else { return }
        searchScope = scope
        delegate?.paneToolbar(self, didChangeSearchScope: scope)
    }

    @objc private func sortSelected(_ sender: NSPopUpButton) {
        guard let title = sender.titleOfSelectedItem,
              let field = SortField(rawValue: title) else { return }
        // 任务 F10-7: 排序方向改由列头点击控制（移除 sortDirectionButton 后）
        // 切换排序字段时默认升序；用户可点击列头切换升降序
        delegate?.paneToolbar(self, didChangeSortField: field, ascending: true)
    }

    @objc private func groupSelected(_ sender: NSPopUpButton) {
        let groupBy: String
        switch sender.titleOfSelectedItem {
        case "无分组": groupBy = "none"
        case "按种类": groupBy = "kind"
        case "按日期": groupBy = "date"
        case "按大小": groupBy = "size"
        default: groupBy = "none"
        }
        delegate?.paneToolbar(self, didChangeGroupBy: groupBy)
    }

    @objc private func listViewClicked() {
        updateViewModeHighlight(.list)
        delegate?.paneToolbar(self, didChangeViewMode: .list)
    }

    @objc private func gridViewClicked() {
        updateViewModeHighlight(.grid)
        delegate?.paneToolbar(self, didChangeViewMode: .grid)
    }

    @objc private func toggleListColumn(_ sender: NSMenuItem) {
        FFListColumnMenu.handleSelection(sender)
    }

    // MARK: - 显示设置（R19-2 D-08：第二行唯一的设置入口）

    /// 组装显示设置菜单。与按钮动作同一份代码，测试直接断言结构。
    func makeDisplaySettingsMenu() -> NSMenu {
        let menu = NSMenu()

        // 读取当前显示配置状态
        let showHidden = UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.showHiddenFiles)
        let showTags = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showFileTags) as? Bool ?? true
        let showExtensions = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showFileExtensions) as? Bool ?? true
        let showSystem = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showSystemFiles) as? Bool ?? false

        // 固定名词 + 勾选态；不要用「隐藏…」动作文案配勾选，避免语义反转
        let hiddenItem = NSMenuItem(
            title: "显示隐藏文件",
            action: #selector(toggleShowHidden),
            keyEquivalent: ""
        )
        hiddenItem.target = self
        hiddenItem.state = showHidden ? .on : .off
        menu.addItem(hiddenItem)

        let tagsItem = NSMenuItem(
            title: "显示文件标签",
            action: #selector(toggleShowTags),
            keyEquivalent: ""
        )
        tagsItem.target = self
        tagsItem.state = showTags ? .on : .off
        menu.addItem(tagsItem)

        let extensionsItem = NSMenuItem(
            title: "显示文件后缀",
            action: #selector(toggleShowExtensions),
            keyEquivalent: ""
        )
        extensionsItem.target = self
        extensionsItem.state = showExtensions ? .on : .off
        menu.addItem(extensionsItem)

        let systemItem = NSMenuItem(
            title: "显示系统文件",
            action: #selector(toggleShowSystemFiles),
            keyEquivalent: ""
        )
        systemItem.target = self
        systemItem.state = showSystem ? .on : .off
        menu.addItem(systemItem)

        // 26pt 单行移除「本栏」范围选择器后，范围仍从这里可调。
        menu.addItem(.separator())
        let scopeItem = NSMenuItem(title: "搜索范围", action: nil, keyEquivalent: "")
        scopeItem.submenu = makeScopeSubmenu()
        menu.addItem(scopeItem)

        // 2026-10-20 #3：显示列（与列头右键、菜单栏「显示」同一份状态）
        menu.addItem(.separator())
        let columnsItem = NSMenuItem(title: "显示列", action: nil, keyEquivalent: "")
        let columnsMenu = FFListColumnMenu.build(target: self,
                                                 action: #selector(toggleListColumn(_:)))
        columnsMenu.delegate = FFListColumnMenuDelegate.shared
        columnsItem.submenu = columnsMenu
        menu.addItem(columnsItem)

        // R19-2 D-08：齿轮按钮取消，第二行配置并入这里（应用级）
        menu.addItem(.separator())
        let row2Item = NSMenuItem(title: "第二行显示", action: nil, keyEquivalent: "")
        row2Item.submenu = makeRow2Submenu()
        menu.addItem(row2Item)

        return menu
    }

    /// 在按钮下方弹出显示设置菜单
    @objc private func showDisplaySettingsMenu() {
        let menu = makeDisplaySettingsMenu()
        let location = NSPoint(x: 0, y: displaySettingsButton.bounds.height + 2)
        menu.popUp(positioning: nil, at: location, in: displaySettingsButton)
    }

    // MARK: - v0.6.9: 显示配置切换回调

    @objc private func toggleShowHidden() {
        let current = UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.showHiddenFiles)
        UserDefaults.standard.set(!current, forKey: FFUserDefaultsKeys.showHiddenFiles)
        NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
    }

    @objc private func toggleShowTags() {
        let current = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showFileTags) as? Bool ?? true
        UserDefaults.standard.set(!current, forKey: FFUserDefaultsKeys.showFileTags)
        NotificationCenter.default.post(name: .refreshFileTags, object: nil)
    }

    @objc private func toggleShowExtensions() {
        let current = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showFileExtensions) as? Bool ?? true
        UserDefaults.standard.set(!current, forKey: FFUserDefaultsKeys.showFileExtensions)
        NotificationCenter.default.post(name: .refreshFileExtensions, object: nil)
    }

    @objc private func toggleShowSystemFiles() {
        let current = UserDefaults.standard.object(forKey: FFUserDefaultsKeys.showSystemFiles) as? Bool ?? false
        UserDefaults.standard.set(!current, forKey: FFUserDefaultsKeys.showSystemFiles)
        NotificationCenter.default.post(name: .refreshSystemFiles, object: nil)
    }
}

// MARK: - 任务 F10-10: NSTextFieldDelegate（搜索实时生效，修复问题11）

extension PaneToolbar: NSTextFieldDelegate {
    /// 搜索框文本变化时实时触发搜索（无需按 Enter）。
    /// 修复问题11：此前 searchTextField 仅 target/action，searchChanged 仅 Enter 触发，
    /// 输入过程无反馈。设置 delegate 后，每次按键都触发 controlTextDidChange -> searchChanged。
    public func controlTextDidChange(_ obj: Notification) {
        // 仅响应搜索框（避免将来若有其他 NSTextField 误触）；程序化镜像不回调
        guard !isProgrammaticSearchUpdate,
              let textField = obj.object as? NSTextField,
              textField === searchTextField else { return }
        searchChanged()
    }

    /// 搜索框内的特殊键。
    ///
    /// 设计取舍：Enter 在同项目里是「重命名」（访达语义，`FFCommon` 默认键位表
    /// `shortcutRename: (36,0)`），不能全局改成「打开」。这里只在**搜索框**作用域内
    /// 把 Enter 解释为「打开当前结果」——用户敲完关键词回车就是想要那个文件，
    /// 而列表里的 Enter 仍是重命名，两者不冲突。
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === searchTextField else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            delegate?.paneToolbarDidRequestMoveToResults(self, toLast: false)
            return true
        case #selector(NSResponder.moveUp(_:)):
            delegate?.paneToolbarDidRequestMoveToResults(self, toLast: true)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            delegate?.paneToolbarDidRequestOpenResult(self)
            return true
        default:
            return false
        }
    }
}

// MARK: - FFToolbarRow2Fit

/// 面板工具栏第二行的窄宽分级（R4-03）。
///
/// 实测 1060×700 双栏下面板 432pt、行宽 416pt，而第二行全部展开需要 508pt。
/// 原先交给 Auto Layout 挤压，被压的是「宽度约束优先级最低」的 28pt 图标按钮：
/// 列表/网格切换与显示设置直接变成 0 宽（功能消失），分组下拉截成「…」。
/// 现在改成显式分级：图标主操作固定不让位，文字型下拉按 分组 → 范围 → 排序
/// 整项收进「更多」菜单，面板变宽自动回到行内。
enum FFToolbarRow2Fit {

    /// 可收进「更多」的文字下拉槽位
    enum Slot: String, CaseIterable {
        case group
        case scope
        case sort
    }

    static let searchWidth: CGFloat = 100
    static let viewButtonWidth: CGFloat = 22
    static let separatorWidth: CGFloat = 5
    static let eyeWidth: CGFloat = 22
    static let overflowWidth: CGFloat = 22
    static let spacing: CGFloat = 4

    /// 每个槽位的预留宽度 = 最长标题的固有宽度（`testRow2FitWidthsCoverEveryPopupTitle` 守住）
    static func width(for slot: Slot) -> CGFloat {
        switch slot {
        case .group: return 75
        case .scope: return 84
        case .sort: return 84
        }
    }

    /// 让位顺序：最常用（排序）最后收；单行不再有 scope 槽位
    private static let dropOrder: [Slot] = [.group, .sort]

    /// 返回在 `rowWidth` 下需要收进「更多」的槽位。
    ///
    /// - Parameter enabled: 用户开启的槽位（关闭的项不占宽度，也不会计入结果）。
    static func overflowed(from enabled: Set<Slot>, rowWidth: CGFloat) -> Set<Slot> {
        var inline = dropOrder.filter { enabled.contains($0) }
        var dropped = Set<Slot>()
        while totalWidth(inline: inline, showsOverflow: !dropped.isEmpty) > rowWidth {
            guard !inline.isEmpty else { break }
            dropped.insert(inline.removeFirst())
        }
        return dropped
    }

    private static func totalWidth(inline: [Slot], showsOverflow: Bool) -> CGFloat {
        // 搜索框 + 列表 + 网格 + 分隔线 + 显示设置
        var width = searchWidth + viewButtonWidth * 2 + separatorWidth + eyeWidth
        var items: Int = 5
        for slot in inline {
            width += self.width(for: slot)
            items += 1
        }
        if showsOverflow {
            width += overflowWidth
            items += 1
        }
        return width + spacing * CGFloat(max(0, items - 1))
    }
}
