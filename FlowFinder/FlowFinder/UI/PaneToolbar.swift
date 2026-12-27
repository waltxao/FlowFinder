import Cocoa
import Defaults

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

/// C1-v2（L0 §5.14）：26pt 行彻底移除、不可回滚。
/// 本类只保留 Row1 导航按钮 + 面包屑，恒 0 高隐藏；排序 / 分组 / 视图切换 / 内联筛选
/// 不再有行内容器。⌘F 与 ⌘⇧F 同路走全局搜索面板（+MenuActions.swift）。
/// hero 的「显示设置」「更多」改接下方不依赖 26pt 行的静态菜单。
class PaneToolbar: NSView, FFRegionAware {
    var noteTokens: [FFNoteSelectorToken] = []

    /// 工具栏属于面板区：按下只给按压反馈，不产生任何拖动
    var ffRegion: FFRegion { .panel }
    weak var delegate: PaneToolbarDelegate?
    var side: PaneSide = .left

    // Row 1: Navigation（保留）
    private var backButton: NSButton!
    private var forwardButton: NSButton!
    private var upButton: NSButton!
    private var refreshButton: NSButton!
    private var row1: NSStackView!
    private var breadcrumbBar: BreadcrumbBar?
    private var row1LeadingConstraint: NSLayoutConstraint!
    private var toolbarHeightConstraint: NSLayoutConstraint!
    private var solidBackground: NSView!

    /// 搜索范围（显示设置 / 更多菜单用；26pt 行移除后不再有行内范围下拉）
    private(set) var searchScope: FFSearchScope = .current
    /// G03B：卡头三钮要从这里读当前态画图标 / 打勾（26pt 行移除后本就无行内控件可写，
    /// 现在顺手把状态存下来，供卡片头部的「分组依据」「更多」菜单渲染。
    private(set) var viewMode: ViewMode = .list
    private(set) var sortField: SortField = .name
    private(set) var sortAscending: Bool = true
    private(set) var groupBy: String = "none"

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
    }

    // MARK: - 面板拖拽（2026-10-20 #1）

    /// 工具栏不参与窗口拖动：空白处起手的是「拖面板」
    override var mouseDownCanMoveWindow: Bool { false }

    /// 命中归并：按钮与面包屑保留自身命中，其余归工具栏自己。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        guard let hit = super.hitTest(point) else { return self }
        if hit === self { return self }
        if hit is NSControl { return hit }
        if let bar = breadcrumbBar, hit.isDescendant(of: bar) { return hit }
        return self
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        solidBackground = FFNonDragView()
        solidBackground.wantsLayer = true
        solidBackground.translatesAutoresizingMaskIntoConstraints = false
        solidBackground.layer?.backgroundColor = ffLayerColor(FFDesign.operationAreaElevated, in: effectiveAppearance)
        addSubview(solidBackground)
        NSLayoutConstraint.activate([
            solidBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            solidBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            solidBackground.topAnchor.constraint(equalTo: topAnchor),
            solidBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 主题切换时重读令牌刷新实体底色（cgColor 是快照，不自动跟随）
        noteTokens.append(ffObserveSelector(.appearanceChanged, selector: #selector(refreshThemeColors)))

        // 26pt 行彻底移除：恒 0 高、恒隐藏，列表锚 toolbar.bottom 等价于直接顶到 hero 下方。
        toolbarHeightConstraint = heightAnchor.constraint(equalToConstant: 0)
        toolbarHeightConstraint.isActive = true
        isHidden = true

        setupRow1()
    }

    @objc private func refreshThemeColors() {
        // T01（2026-11-26）：cgColor 必须按当前外观解析，否则切主题后仍是旧死值
        solidBackground?.layer?.backgroundColor = ffLayerColor(FFDesign.operationAreaElevated, in: effectiveAppearance)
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
        row1.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        row1.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(row1)

        row1LeadingConstraint = row1.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        NSLayoutConstraint.activate([
            row1.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row1LeadingConstraint,
            row1.heightAnchor.constraint(equalToConstant: 22),
            row1.widthAnchor.constraint(lessThanOrEqualToConstant: 180),
        ])
    }

    // MARK: - 任务 F3: BreadcrumbBar 嵌入（Row1，保留）

    /// 接收外部 BreadcrumbBar 并嵌入 Row1（刷新按钮之后，紧贴刷新按钮 4pt）
    /// 由 MainWindowController.createPaneContainer 调用
    func setBreadcrumbBar(_ bar: BreadcrumbBar) {
        breadcrumbBar = bar
        bar.translatesAutoresizingMaskIntoConstraints = false
        row1.insertArrangedSubview(bar, at: 4)
        bar.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    // MARK: - Button Factory

    private func createNavButton(icon: FFIconName, action: Selector, label: String) -> NSButton {
        let button = NSButton()
        button.image = FFChromeIcon.image(icon, size: 16)
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        // N06 步骤 5：纯图标钮必须有原生悬停提示（无障碍标签只在 VoiceOver 里生效，
        // 鼠标用户看不到），两者一起设才不会「有 label 但悬停没反应」。
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: 22).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return button
    }

    // MARK: - Public API（保留给 +PaneCoordination / +TitleHeader / +WindowChrome 零改动调用）

    func setPath(_ path: String) {}
    func setCanGoBack(_ canGoBack: Bool) { backButton.isEnabled = canGoBack }
    func setCanGoForward(_ canGoForward: Bool) { forwardButton.isEnabled = canGoForward }

    /// 26pt 行移除后，以下状态同步方法保留签名但无行内控件可写，退化为空实现。
    /// 模型层 PaneState 仍是唯一真相（N1：不可达潜在状态，不删不追认）。
    func setViewMode(_ mode: ViewMode) { viewMode = mode }
    func setSortField(_ field: SortField) { sortField = field }
    func setGroupBy(_ groupBy: String) { self.groupBy = groupBy }
    func setSearchQuery(_ query: String) {}
    func setSearchScope(_ scope: FFSearchScope) { searchScope = scope }

    /// 26pt 行移除后，Tab 链只含 Row1 导航四按钮。
    func keyViewControls() -> [NSView] {
        navigationButtonsForTesting.map { $0 as NSView }
    }

    var navigationButtonsForTesting: [NSButton] {
        [backButton, forwardButton, upButton, refreshButton]
    }
    var row1ForTesting: NSStackView { row1 }
    var toolbarHeightForTesting: CGFloat { toolbarHeightConstraint?.constant ?? 0 }

    // MARK: - 显示设置 / 更多（C1-v2：静态菜单，不依赖 26pt 行）

    /// 四勾选 + 搜索范围 + 显示列。26pt 行配置项已移除，不再挂对应子菜单。
    func makeDisplaySettingsMenu(directory: PaneViewModel? = nil) -> NSMenu {
        let menu = NSMenu()
        if directory == nil { appendDisplayToggles(to: menu) }
        if let directory {
            let config = directory.state.directory
            func option(_ title: String, _ checked: Bool, _ patch: FFDirectoryViewPatch, in parent: NSMenu) {
                let item = parent.addItem(withTitle: title, action: #selector(runClosureMenuItem(_:)), keyEquivalent: "")
                item.target = self
                item.state = checked ? .on : .off
                item.representedObject = { [weak directory] () -> Void in directory?.changeDirectory(patch) }
            }
            option("显示隐藏文件", config.showHiddenFiles, .init(showHiddenFiles: !config.showHiddenFiles), in: menu)
            option("显示文件后缀", config.showExtensions, .init(showExtensions: !config.showExtensions), in: menu)
            option("文件夹优先", config.folderFirst, .init(folderFirst: !config.folderFirst), in: menu)
            let tags = menu.addItem(withTitle: "显示文件标签", action: #selector(toggleShowTags), keyEquivalent: "")
            tags.target = self
            tags.state = Defaults[.showFileTags] ? .on : .off
            let names = NSMenu()
            for (i, value) in FFDirectoryLabelPosition.allCases.enumerated() {
                option(["自动", "下方", "右侧"][i], config.labelPosition == value, .init(labelPosition: value), in: names)
            }
            menu.addItem(withTitle: "图标名称位置", action: nil, keyEquivalent: "").submenu = names
            let arrange = NSMenu()
            for (i, value) in FFDirectoryArrangeMode.allCases.enumerated() {
                option(["自动排列", "吸附网格", "自由排列"][i], config.arrangeMode == value, .init(arrangeMode: value), in: arrange)
            }
            menu.addItem(withTitle: "图标排列", action: nil, keyEquivalent: "").submenu = arrange
            let sizes = NSMenu()
            for (size, label) in zip([48.0, 64, 88, 112, 144], ["很小", "小", "适中", "大", "很大"]) {
                option(label, config.iconSize == size, .init(iconSize: size), in: sizes)
            }
            menu.addItem(withTitle: "图标大小", action: nil, keyEquivalent: "").submenu = sizes
            let options = NSMenu()
            let choices: [(FFDirectoryRowDensity, String)] = [
                (.compact, "紧凑"), (.standard, "标准"), (.comfortable, "宽松")
            ]
            for (density, title) in choices {
                let item = options.addItem(withTitle: title, action: #selector(runClosureMenuItem(_:)), keyEquivalent: "")
                item.target = self
                item.state = directory.state.rowDensity == density ? .on : .off
                item.representedObject = { [weak directory] () -> Void in
                    directory?.setDirectoryRowDensity(density)
                }
            }
            menu.addItem(withTitle: "列表行距", action: nil, keyEquivalent: "").submenu = options
        }
        menu.addItem(.separator())
        let scopeItem = NSMenuItem(title: "搜索范围", action: nil, keyEquivalent: "")
        scopeItem.submenu = makeScopeSubmenu()
        menu.addItem(scopeItem)
        menu.addItem(.separator())
        let columnsItem = NSMenuItem(title: "显示列", action: nil, keyEquivalent: "")
        let columnsMenu = FFListColumnMenu.build(target: self, action: #selector(toggleListColumn(_:)))
        if let directory { columnsItem.submenu = FFListColumnMenu.directoryMenu(directory) }
        else {
            columnsMenu.delegate = FFListColumnMenuDelegate.shared
            columnsItem.submenu = columnsMenu
        }
        menu.addItem(columnsItem)
        return menu
    }

    /// §5.14「更多」：四勾选 + 搜索范围 + 显示列 + 可拖出动作区（排序子菜单删除）。
    /// 方法名沿用 wireHeroActions 的既有调用，内容改为不依赖溢出分级逻辑的静态菜单。
    func makeRow2OverflowMenu() -> NSMenu {
        let menu = makeDisplaySettingsMenu()
        menu.addItem(.separator())
        let dragItem = NSMenuItem(title: "可拖出动作", action: nil, keyEquivalent: "")
        let dragMenu = NSMenu(title: "可拖出动作")
        dragMenu.autoenablesItems = false
        // R1/T8：菜单标题不再用 Emoji / 箭头字符。
        for title in ["排序", "搜索"] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            dragMenu.addItem(item)
        }
        dragItem.submenu = dragMenu
        menu.addItem(dragItem)
        return menu
    }

    // MARK: - G03B · 卡片头部三钮的菜单真源

    /// 卡头与目录其他入口共享全部分组选项。
    func makeGroupByMenu() -> NSMenu {
        let menu = NSMenu(title: "分组依据")
        menu.autoenablesItems = false
        for (key, title) in Self.groupByOptions {
            let item = NSMenuItem(title: title,
                                  action: #selector(groupByMenuItemSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = key == groupBy ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    /// 计划 G03B 指定的五个分组维度（顺序即菜单顺序）。
    static let groupByOptions = FFFolderMenuFactory.groupByOptions

    /// 「更多」菜单：排序方式 + 显示列 + 显示隐藏文件 + 刷新。
    /// 刻意与 `makeRow2OverflowMenu()` 分开：后者被旧契约测试钉死为「不得含排序」，
    /// 而卡片头部的「更多」按计划必须承载排序。
    /// M4（Plan 09）· **窄卡专用**「更多」菜单：把被折叠按钮的完整功能全部收纳。
    ///
    /// 设计稿窄卡态（< 450pt）右侧只留 1 枚 `⋯`，但**零功能丢失**：视图切换、分组依据、
    /// 新建文件夹、详细信息、分享、终端、插件入口、本卡专属视图设置全部进这一张菜单。
    /// 这里不新造任何 IO —— 每一行都转调既有出口（`makeGroupByMenu` / `appendDisplayToggles`
    /// / 与卡头钮同一条 `onCardMoreAction` 回调），保证「菜单里点的」与「钮上点的」
    /// 走**同一条**代码路径。
    /// - Parameters:
    ///   - viewMode: 当前视图（决定「视图模式」子菜单打勾）。
    ///   - onSwitchView: 切到另一个视图（列表 ⇄ 网格）。
    ///   - onTerminal: 打开/关闭本卡所属面板的内置终端。
    ///   - onOpenPlugins: 打开插件中心卡片。
    func makeNarrowCardMoreMenu(viewMode: ViewMode, directory: PaneViewModel? = nil,
                                onSwitchView: @escaping () -> Void,
                                onTerminal: @escaping () -> Void,
                                onOpenPlugins: @escaping () -> Void,
                                onNewFolder: @escaping () -> Void,
                                onShowInfo: @escaping () -> Void,
                                onShare: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // ① 视图模式（设计稿「视图模式（1:1 访达）」）：列表 / 图标网格。
        let viewItem = NSMenuItem(title: "视图模式", action: nil, keyEquivalent: "")
        let viewMenu = NSMenu(title: "视图模式")
        viewMenu.autoenablesItems = false
        let listItem = NSMenuItem(title: "列表视图", action: nil, keyEquivalent: "")
        listItem.state = viewMode == .list ? .on : .off
        listItem.representedObject = { if viewMode != .list { onSwitchView() } }
        listItem.target = self
        listItem.action = #selector(runClosureMenuItem(_:))
        viewMenu.addItem(listItem)
        let gridItem = NSMenuItem(title: "图标网格", action: nil, keyEquivalent: "")
        gridItem.state = viewMode == .grid ? .on : .off
        gridItem.representedObject = { if viewMode != .grid { onSwitchView() } }
        gridItem.target = self
        gridItem.action = #selector(runClosureMenuItem(_:))
        viewMenu.addItem(gridItem)
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        // ② 分组依据：直接复用同一份菜单真源。
        let sortItem = NSMenuItem(title: "排序方式", action: nil, keyEquivalent: "")
        sortItem.submenu = makeSortSubmenu()
        menu.addItem(sortItem)
        let groupItem = NSMenuItem(title: "分组依据", action: nil, keyEquivalent: "")
        groupItem.submenu = makeGroupByMenu()
        menu.addItem(groupItem)

        menu.addItem(.separator())

        // ③ 文件夹操作：新建文件夹 / 详细信息 / 分享 —— 每一项都必须是**真实出口**，
        // 由调用方（控制器）注入闭包，转调既有菜单动作（与卡头文件夹簇同一批）。
        // 绝不留空 action 的占位项：那会变成点下去毫无反应的死菜单行。
        for (title, handler) in [("新建文件夹", onNewFolder),
                                 ("详细信息", onShowInfo),
                                 ("分享…", onShare)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = handler
            item.target = self
            item.action = #selector(runClosureMenuItem(_:))
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // ④ 插件与终端
        let terminalItem = NSMenuItem(title: "内置终端", action: nil, keyEquivalent: "")
        terminalItem.representedObject = onTerminal
        terminalItem.target = self
        terminalItem.action = #selector(runClosureMenuItem(_:))
        menu.addItem(terminalItem)
        let pluginsItem = NSMenuItem(title: "插件中心…", action: nil, keyEquivalent: "")
        pluginsItem.representedObject = onOpenPlugins
        pluginsItem.target = self
        pluginsItem.action = #selector(runClosureMenuItem(_:))
        menu.addItem(pluginsItem)

        menu.addItem(.separator())

        // ⑤ 本卡专属视图设置：隐藏文件 / 后缀 / 文件夹优先 / 列表密度 —— 与
        // `appendDisplayToggles` 同源（写完即广播 `.listDensityChanged` 等通知刷新）。
        let viewSettingsItem = NSMenuItem(title: "本卡片视图设置", action: nil, keyEquivalent: "")
        viewSettingsItem.submenu = makeDisplaySettingsMenu(directory: directory)
        menu.addItem(viewSettingsItem)

        menu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "刷新", action: #selector(refreshClicked), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)
        return menu
    }

    /// 菜单里点「闭包项」的统一出口（`representedObject` 存 `() -> Void`）。
    @objc private func runClosureMenuItem(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }

    func makeCardMoreMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let sortItem = NSMenuItem(title: "排序方式", action: nil, keyEquivalent: "")
        sortItem.submenu = makeSortSubmenu()
        menu.addItem(sortItem)
        // Q01：卡头恢复独立「分组依据」钮后，这里的重复子菜单必须撤掉 ——
        // 同一功能两个入口只会让人怀疑哪个才生效。
        menu.addItem(.separator())
        appendDisplayToggles(to: menu)
        menu.addItem(.separator())
        let columnsItem = NSMenuItem(title: "显示列", action: nil, keyEquivalent: "")
        let columnsMenu = FFListColumnMenu.build(target: self, action: #selector(toggleListColumn(_:)))
        columnsMenu.delegate = FFListColumnMenuDelegate.shared
        columnsItem.submenu = columnsMenu
        menu.addItem(columnsItem)
        menu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "刷新", action: #selector(refreshClicked), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)
        return menu
    }

    func makeSortSubmenu() -> NSMenu {
        let menu = NSMenu(title: "排序方式")
        menu.autoenablesItems = false
        for (field, title) in Self.sortOptions {
            let item = NSMenuItem(title: title,
                                  action: #selector(sortFieldMenuItemSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = field.rawValue
            item.state = field == sortField ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let asc = NSMenuItem(title: "升序", action: #selector(sortDirectionSelected(_:)), keyEquivalent: "")
        asc.target = self
        asc.representedObject = "asc"
        asc.state = sortAscending ? .on : .off
        menu.addItem(asc)
        let desc = NSMenuItem(title: "降序", action: #selector(sortDirectionSelected(_:)), keyEquivalent: "")
        desc.target = self
        desc.representedObject = "desc"
        desc.state = sortAscending ? .off : .on
        menu.addItem(desc)
        return menu
    }

    static let sortOptions: [(field: SortField, title: String)] = [
        (.name, "名称"),
        (.modifiedAt, "修改日期"),
        (.type, "类型"),
        (.size, "大小"),
    ]

    @objc private func groupByMenuItemSelected(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        groupBy = key
        delegate?.paneToolbar(self, didChangeGroupBy: key)
    }

    @objc private func sortFieldMenuItemSelected(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let field = SortField(rawValue: raw) else { return }
        sortField = field
        delegate?.paneToolbar(self, didChangeSortField: field, ascending: sortAscending)
    }

    @objc private func sortDirectionSelected(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        sortAscending = raw == "asc"
        delegate?.paneToolbar(self, didChangeSortField: sortField, ascending: sortAscending)
    }

    private func appendDisplayToggles(to menu: NSMenu) {
        // M03：显示开关统一走强类型 Defaults（键名与旧 UserDefaults 逐字相同，旧配置零丢失）
        let showHidden = Defaults[.showHiddenFiles]
        let showTags = Defaults[.showFileTags]
        let showExtensions = Defaults[.showFileExtensions]
        let entries: [(String, Selector, Bool)] = [
            ("显示隐藏文件", #selector(toggleShowHidden), showHidden),
            ("显示文件标签", #selector(toggleShowTags), showTags),
            ("显示文件后缀", #selector(toggleShowExtensions), showExtensions),
        ]
        for (title, action, on) in entries {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
    }

    private func makeScopeSubmenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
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
        searchScope = scope
        delegate?.paneToolbar(self, didChangeSearchScope: scope)
    }

    // MARK: - Actions

    @objc private func backClicked() { delegate?.paneToolbarDidClickBack(self) }
    @objc private func forwardClicked() { delegate?.paneToolbarDidClickForward(self) }
    @objc private func upClicked() { delegate?.paneToolbarDidClickUp(self) }
    @objc private func refreshClicked() { delegate?.paneToolbarDidClickRefresh(self) }

    @objc private func toggleListColumn(_ sender: NSMenuItem) {
        FFListColumnMenu.handleSelection(sender)
    }

    // MARK: - v0.6.9: 显示配置切换回调（静态菜单复用，保留）

    @objc private func toggleShowHidden() {
        Defaults[.showHiddenFiles].toggle()
        NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
    }

    @objc private func toggleShowTags() {
        Defaults[.showFileTags].toggle()
        NotificationCenter.default.post(name: .refreshFileTags, object: nil)
    }

    @objc private func toggleShowExtensions() {
        Defaults[.showFileExtensions].toggle()
        NotificationCenter.default.post(name: .refreshFileExtensions, object: nil)
    }

    @objc private func toggleShowSystemFiles() {
        Defaults[.showSystemFiles].toggle()
        NotificationCenter.default.post(name: .refreshSystemFiles, object: nil)
    }
}
