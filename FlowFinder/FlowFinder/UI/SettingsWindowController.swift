import Cocoa

// MARK: - OpaqueContainerView（设置窗口专用）

// FFOpaqueContainerView 已提取到 FFCommon.swift（统一实体背景容器）
// 原 SettingsOpaqueContainerView 已由 FFOpaqueContainerView 替代

// MARK: - SolidSidebarContainer（设置窗口侧边栏实体背景容器）

/// 任务 F11-2: 侧边栏实体背景容器（替代 FFGlassView .panel .sidebar，v0.6.7）。
/// 仅承载 sidebarScrollView，背景色使用系统动态 NSColor.windowBackgroundColor。
/// 注意：isOpaque 必须返回 false——isOpaque=true 会告知 AppKit「本视图内容不变，可缓存」，
/// 主题切换时系统会跳过该视图及子树的自动重绘，导致深色模式下侧边栏不跟随（视觉不变）。
/// 背景色由 layer.backgroundColor 提供（我们自行在主题刷新时重设），isOpaque 无需为 true。
private class SolidSidebarContainer: NSView {
    override var isOpaque: Bool { return false }
}

// MARK: - SettingsSection

/// 设置侧边栏分区枚举
enum SettingsSection: Int, CaseIterable {
    case general = 0      // 通用
    case appearance = 1   // 外观
    case fileManage = 2   // 文件管理
    case tagManage = 3    // 标签管理
    case smb = 4          // 网络存储 SMB
    case shortcuts = 5    // 快捷键
    case about = 6        // 关于

    var title: String {
        switch self {
        case .general:      return "通用"
        case .appearance:   return "外观"
        // R4-13：侧栏原名「文件管理」，页内却只有删除相关项——名实不符。
        case .fileManage:   return "安全与确认"
        case .tagManage:    return "标签管理"
        case .smb:          return "网络存储"
        case .shortcuts:    return "快捷键"
        case .about:        return "关于"
        }
    }

    /// 该分区是否有可被顶部搜索框过滤的设置行（R4-16：关于页没有，搜索框是假入口）。
    var isSearchable: Bool {
        return self != .about
    }

    /// 侧栏分区图标（Lucide）
    var icon: FFIconName {
        switch self {
        case .general:      return .settings
        case .appearance:   return .palette
        case .fileManage:   return .trash2
        case .tagManage:    return .tag
        case .smb:          return .network
        case .shortcuts:    return .listChecks
        case .about:        return .info
        }
    }
}

// MARK: - SettingsWindowController

/// 设置窗口控制器：左侧边栏（180pt，6 分区）+ 右侧滚动内容区
/// 任务 F11-2: 窗口实体背景（windowBackgroundColor），移除 FFGlassView 透明玻璃架构（v0.6.7）。
/// 用户反馈"完全看不清里面什么内容，透明度太高了"——实体背景后内容清晰可读。
public class SettingsWindowController: NSWindowController {

    public static let shared = SettingsWindowController()

    /// ⌘W 命中设置窗口时关闭自身，而不是落到主窗口的标签逻辑。
    @objc func menuCloseTab(_ sender: Any?) {
        close()
    }

    // MARK: - UI 引用

    private var sidebarTableView: NSTableView!
    private var sidebarScrollView: NSScrollView!
    private var contentContainer: NSView!
    /// 搜索框（内容区顶部，过滤设置项）
    private var searchField: NSSearchField!
    /// 主题变更时需重设背景色的容器（修复夜间模式适配：cgColor 静态值不随系统刷新）
    private var bgContainers: [NSView] = []
    /// 当前显示的内容视图（侧边栏选中项切换时替换）
    private var currentContentView: NSView?
    /// 当前分区所有行视图（用于搜索过滤）
    private var currentRows: [(section: SettingsSectionView, rows: [SettingsRowView])] = []

    // MARK: - 数据

    private let sidebarItems: [SettingsSection] = SettingsSection.allCases

    // MARK: - Init

    private override init(window: NSWindow?) {
        super.init(window: window)
    }

    private convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 640, height: 480)
        window.center()
        window.setFrameAutosaveName("SettingsWindow")
        self.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // 修复夜间模式适配：监听主题变更，刷新所有容器背景色 + 窗口 appearance
    public override func windowDidLoad() {
        super.windowDidLoad()
        registerAppearanceObserver()
    }

    /// 注册主题变更监听（windowDidLoad 可能不在 NSWindowController 单例 + setupUI 已建 contentView
    /// 的场景下被调用——即使首次 show 也可能跳过 windowDidLoad。改在 setupUI 末尾也注册一次确保挂上）。
    private var appearanceObserverRegistered = false
    private func registerAppearanceObserver() {
        guard !appearanceObserverRegistered else { return }
        appearanceObserverRegistered = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleAppearanceChanged),
            name: .appearanceChanged, object: nil
        )
        FFDebug.log("SettingsWindowController: 已注册 .appearanceChanged 监听")
    }

    @objc private func handleAppearanceChanged() {
        FFDebug.log("Settings.handleAppearanceChanged: 收到通知，准备刷背景与 appearance")
        // 容器背景已改为透明（由窗口动态背景色透出，系统自动跟随主题），无需再刷 cgColor 快照。
        // 仅同步各容器 appearance 跟随 NSApp.appearance + 强制子树重绘（isOpaque 已改 false，
        // 重绘应能正常触发）。
        window?.backgroundColor = NSColor.windowBackgroundColor
        window?.appearance = NSApp.appearance
        for v in bgContainers { v.appearance = NSApp.appearance }
        func markNeedsDisplay(_ view: NSView) {
            view.needsDisplay = true
            for sub in view.subviews { markNeedsDisplay(sub) }
        }
        if let content = window?.contentView {
            markNeedsDisplay(content)
        }
        window?.displayIfNeeded()
        let effNames = bgContainers.map { String(describing: $0.effectiveAppearance.name) }.joined(separator: ", ")
        FFDebug.log("Settings.handleAppearanceChanged: 刷新完成，容器数=\(bgContainers.count), winEffective=\(String(describing: window?.effectiveAppearance.name)), containerEffective=[\(effNames)], NSApp=\(String(describing: NSApp.appearance?.name))")
    }

    /// 诊断：首次布局后记录搜索栏 / newView / stack 的 frame，定位"搜索栏下方空白"层级
    private var hasLoggedSettingsLayout = false
    func logSettingsLayoutOnce() {
        guard !hasLoggedSettingsLayout, let sf = searchField, let cv = currentContentView, !sf.frame.isEmpty else { return }
        hasLoggedSettingsLayout = true
        let ccFrame = contentContainer?.frame ?? .zero
        let sfFrame = sf.frame
        let nvFrame = cv.frame
        // scrollView 内 stackFrame（从 cv 是 scrollView 取 documentView.frame）
        var stackFrame = NSRect.zero
        if let sc = cv as? NSScrollView, let doc = sc.documentView { stackFrame = doc.frame }
        FFDebug.log("SettingsLayout: contentContainer=\(ccFrame) searchField=\(sfFrame) newView=\(nvFrame) docStack=\(stackFrame)")
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .appearanceChanged, object: nil)
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let window = window else { return }

        // 任务 F11-2: 窗口实体背景（v0.6.7）
        // 移除透明窗口配置（isOpaque=false + backgroundColor=.clear），
        // 改为实体窗口背景。windowBackgroundColor 为系统动态色（日间浅灰/夜间深灰）。
        window.isOpaque = true
        window.backgroundColor = NSColor.windowBackgroundColor
        window.hasShadow = true

        // 左侧边栏（180pt）
        sidebarScrollView = makeSidebarScrollView()
        sidebarScrollView.translatesAutoresizingMaskIntoConstraints = false

        // 任务 F11-2: 侧边栏容器（背景透明，让窗口动态背景色透出）
        // 修复夜间模式：此前 sidebarContainer.layer.backgroundColor 用 windowBackgroundColor 的
        // cgColor 快照（浅色值），切深色后不跟随；改为透明让窗口动态背景色自动适配主题。
        let sidebarContainer = SolidSidebarContainer()
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.wantsLayer = true
        sidebarContainer.layer?.backgroundColor = NSColor.clear.cgColor
        sidebarContainer.addSubview(sidebarScrollView)
        bgContainers.append(sidebarContainer)
        // 任务 F11-2: sidebarScrollView 撑满 sidebarContainer（v0.6.7）
        NSLayoutConstraint.activate([
            sidebarScrollView.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor),
            sidebarScrollView.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            sidebarScrollView.topAnchor.constraint(equalTo: sidebarContainer.topAnchor),
            sidebarScrollView.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor),
        ])

        // 右侧内容区容器（滚动）
        contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor

        // 搜索框（内容区顶部，过滤设置项）
        searchField = NSSearchField()
        searchField.placeholderString = "搜索设置…"
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.target = self
        searchField.action = #selector(searchFieldChanged(_:))
        searchField.sendsSearchStringImmediately = true
        contentContainer.addSubview(searchField)

        // 主分栏视图
        let splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.wantsLayer = true
        splitView.layer?.backgroundColor = NSColor.clear.cgColor
        splitView.addArrangedSubview(sidebarContainer)
        splitView.addArrangedSubview(contentContainer)

        // 主容器（透明背景，让窗口动态背景色透出；主题切换由窗口系统自动处理）
        let mainContainer = NSView()
        mainContainer.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.wantsLayer = true
        mainContainer.layer?.backgroundColor = NSColor.clear.cgColor
        mainContainer.addSubview(splitView)
        // 修复夜间模式根因：原设 `mainContainer.appearance = NSApp.effectiveAppearance` 把
        // mainContainer 锁死在启动时的浅色 appearance 上（NSApp.effectiveAppearance 在
        // applyMode 切夜间后延迟更新，仍返回浅色），导致切夜间后设置页内容仍按浅色渲染 →
        // 看似"一片空白"。去掉这行，让 mainContainer 跟随 NSApp.appearance 自动适配。
        bgContainers.append(mainContainer)

        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: mainContainer.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor),
        ])

        // 顶层容器（透明背景，让窗口动态背景色透出；主题切换由窗口系统自动处理）
        let containerView = FFOpaqueContainerView()
        containerView.wantsLayer = true
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.layer?.backgroundColor = NSColor.clear.cgColor
        bgContainers.append(containerView)
        // 窗口使用 .fullSizeContentView + titlebarAppearsTransparent=true，
        // FFOpaqueContainerView 的 isOpaque=true 会导致 safeAreaLayoutGuide 不提供正确的顶部 inset。
        // 手动补充 28pt 顶部安全区域，确保内容不被红绿灯/标题栏遮挡。
        containerView.additionalSafeAreaInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)

        containerView.addSubview(mainContainer)
        NSLayoutConstraint.activate([
            mainContainer.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            mainContainer.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            // 修复：窗口使用 .fullSizeContentView + titlebarAppearsTransparent=true，
            // 内容从 y=0 开始会被标题栏/红绿灯区域遮挡。改用 safeAreaLayoutGuide
            // 让主容器从标题栏下方开始，避免侧边栏与内容区被遮挡。
            mainContainer.topAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.topAnchor),
            mainContainer.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        window.contentView = containerView

        // 侧边栏宽度固定 180pt
        sidebarContainer.widthAnchor.constraint(equalToConstant: 180).isActive = true
        splitView.setPosition(180, ofDividerAt: 0)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)

        // 修复夜间模式适配：windowDidLoad 在单例+setupUI 已建 contentView 场景不可靠，
        // 这里 setupUI 末尾再注册一次确保监听挂上（registerAppearanceObserver 用 flag 防重复）。
        registerAppearanceObserver()

        // 默认选中第一项（通用）
        selectSection(.general)
    }

    private func makeSidebarScrollView() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true

        let tableView = NSTableView()
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.backgroundColor = .clear
        tableView.rowHeight = 36
        tableView.headerView = nil
        tableView.selectionHighlightStyle = .none
        tableView.dataSource = self
        tableView.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)

        scrollView.documentView = tableView
        sidebarTableView = tableView
        return scrollView
    }

    // MARK: - Section 切换

    private func selectSection(_ section: SettingsSection) {
        // 选中对应行
        sidebarTableView.selectRowIndexes(IndexSet(integer: section.rawValue), byExtendingSelection: false)

        // R4-16：关于页没有任何可搜条目，搜索框摆在那里是个假入口。
        searchField.isHidden = !section.isSearchable
        if searchField.isHidden { searchField.stringValue = "" }

        // 移除旧内容视图
        currentContentView?.removeFromSuperview()
        currentRows = []
        // C1: 清空上一分区的 ActionTarget handler（旧控件已随旧视图释放，
        // 其注册项永不再触发；不清理会令单例字典无界增长 + 闭包捕获泄露）
        SettingsActionTarget.shared.removeAll()

        // 构建新内容视图
        let newView = buildSectionView(section)
        newView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(newView)

        // 搜索框约束（固定在内容区顶部）
        NSLayoutConstraint.deactivate(contentContainer.constraints.filter {
            $0.firstItem === searchField || $0.secondItem === searchField
        })
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 20),
            searchField.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -20),
            searchField.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 12),
            searchField.heightAnchor.constraint(equalToConstant: 28),
        ])

        let newTop: NSLayoutConstraint = searchField.isHidden
            // R4-16：搜索框隐藏的分区（关于）不能顶开 40pt 空档，内容直接贴顶。
            ? newView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 12)
            // 修复搜索栏下方大片空白：newView.top 紧贴 searchField.bottom（间距 0），
            // 内部 stack 距 clipView.top 也只留 4pt——叠合为搜索框下方仅 4pt 视觉间距。
            : newView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 0)

        NSLayoutConstraint.activate([
            newView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            newView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            newTop,
            newView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
        currentContentView = newView

        // 诊断：内容视图布局完成后再记录各层 frame（异步到下一 runloop 确保布局已结算）
        DispatchQueue.main.async { [weak self] in
            self?.logSettingsLayoutOnce()
        }
    }

    // MARK: - 搜索过滤

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        let query = sender.stringValue.lowercased().trimmingCharacters(in: .whitespaces)
        // 过滤当前分区行
        for entry in currentRows {
            // 无行的分区（如外观主题区的全宽内容视图）不参与行级过滤，保持可见
            guard !entry.rows.isEmpty else {
                entry.section.isHidden = false
                continue
            }
            var hasVisibleRow = false
            for row in entry.rows {
                let match = query.isEmpty
                    || row.title.lowercased().contains(query)
                    || row.desc.lowercased().contains(query)
                row.isHidden = !match
                if match { hasVisibleRow = true }
            }
            // 整个分区无匹配行时隐藏分区
            entry.section.isHidden = !hasVisibleRow && !query.isEmpty
        }
    }

    /// 注册分区和行到搜索过滤系统
    private func registerForSearch(_ section: SettingsSectionView, rows: [SettingsRowView]) {
        currentRows.append((section: section, rows: rows))
    }

    /// 构建各分区的内容视图
    private func buildSectionView(_ section: SettingsSection) -> NSView {
        switch section {
        case .general:      return buildGeneralSection()
        case .appearance:   return buildAppearanceSection()
        case .fileManage:   return buildFileManageSection()
        case .tagManage:    return buildTagManageSection()
        case .smb:          return buildSMBSection()
        case .shortcuts:    return buildShortcutsSection()
        case .about:        return buildAboutSection()
        }
    }

    // MARK: - 内容构建：通用

    private func buildGeneralSection() -> NSView {
        let container = makeScrollContainer()

        // 启动 section
        let startupSection = SettingsSectionView(title: "启动", icon: .monitor)
        let startupRow = SettingsRowView.popupRow(
            title: "启动时打开",
            desc: "应用启动时显示的初始位置",
            items: ["上次打开的位置", "主目录", "桌面"],
            selectedIndex: UserDefaults.standard.integer(forKey: FFUserDefaultsKeys.startupLocation),
            action: { idx in
                UserDefaults.standard.set(idx, forKey: FFUserDefaultsKeys.startupLocation)
            }
        )
        startupSection.addRow(startupRow)
        let checkUpdateRow = SettingsRowView.toggleRow(
            title: "启动时检查更新",
            desc: "自动检查应用新版本",
            state: UserDefaults.standard.object(forKey: FFUserDefaultsKeys.checkUpdateOnStartup) as? Bool ?? true,
            action: { state in
                UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.checkUpdateOnStartup)
            }
        )
        startupSection.addRow(checkUpdateRow)
        registerForSearch(startupSection, rows: [startupRow, checkUpdateRow])

        // 文件操作 section
        let fileOpsSection = SettingsSectionView(title: "文件操作", icon: .copy)
        let defaultViewRow = SettingsRowView.segmentedRow(
            title: "默认视图",
            desc: "新窗口的默认文件展示方式",
            labels: ["列表", "图标"],
            selected: (UserDefaults.standard.string(forKey: FFUserDefaultsKeys.defaultViewMode) == "grid") ? 1 : 0
        ) { idx in
            UserDefaults.standard.set(idx == 0 ? "list" : "grid", forKey: FFUserDefaultsKeys.defaultViewMode)
        }
        fileOpsSection.addRow(defaultViewRow)

        let showHiddenRow = SettingsRowView.toggleRow(
            title: "显示隐藏文件",
            desc: "显示以 . 开头的文件和系统隐藏文件",
            state: UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.showHiddenFiles)
        ) { state in
            UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.showHiddenFiles)
            NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
        }
        fileOpsSection.addRow(showHiddenRow)

        // 暂时隐藏「默认显示双面板」与「关闭窗口时记住面板状态」：
        // 这两项功能尚未接线（主窗口固定双面板，无单/双切换机制，也无面板状态持久化）。
        // 在接线完成前隐藏，避免作为摆设误导用户。
        // let dualPaneRow = SettingsRowView.toggleRow(...)  // 保留定义供未来接线恢复
        // let rememberPaneRow = SettingsRowView.toggleRow(...)

        // R4-13：删除/移动确认原先拆在「通用」与「文件管理」两处，同一类开关找不到齐。
        // 移动前确认已并入「安全与确认」分区。

        let behaviors: [FFDragBehavior] = [.finder, .alwaysCopy, .alwaysMove]
        let currentBehavior = FFAppSettings.dragBehavior()
        let defaultBehaviorRow = SettingsRowView.segmentedRow(
            title: "默认操作行为",
            desc: "拖拽时默认移动还是复制；按住 ⌘ 临时反转",
            labels: ["跟随访达", "总是复制", "总是移动"],
            selected: behaviors.firstIndex(of: currentBehavior) ?? 0
        ) { idx in
            guard behaviors.indices.contains(idx) else { return }
            UserDefaults.standard.set(behaviors[idx].rawValue,
                                      forKey: FFUserDefaultsKeys.defaultFileBehavior)
        }
        fileOpsSection.addRow(defaultBehaviorRow)

        let folderFirstRow = SettingsRowView.toggleRow(
            title: "文件夹优先排序",
            desc: "文件夹始终排在文件前；关闭后完全按字段排序",
            state: FFAppSettings.folderFirstSort(),
            action: { state in
                UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.folderFirstSort)
                NotificationCenter.default.post(name: .sortPreferencesChanged, object: nil)
            }
        )
        fileOpsSection.addRow(folderFirstRow)

        let keepSelectionRow = SettingsRowView.toggleRow(
            title: "刷新保持选中",
            desc: "同目录刷新后保留仍存在的选中项",
            state: FFAppSettings.keepSelectionPosition(),
            action: { state in
                UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.keepSelectionPosition)
            }
        )
        fileOpsSection.addRow(keepSelectionRow)
        registerForSearch(fileOpsSection, rows: [defaultViewRow, showHiddenRow,
                                                 defaultBehaviorRow, folderFirstRow, keepSelectionRow])

        let stack = NSStackView(views: [startupSection, fileOpsSection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 内容构建：外观

    private func buildAppearanceSection() -> NSView {
        let container = makeScrollContainer()

        // 主题切换 section：AppearanceSettingsView 提供三张主题卡与界面尺寸，
        // 作为全宽内容嵌入分区卡片。
        // R4-26：分区图标不再用月亮（与「深色」选项图标撞形）；视图内也不再重复「外观」标题。
        // v0.7.4 实测证据修复：主题卡片此前走 themeSection.addContentView(appearanceView)，
        // 运行时 LAYOUT-DIAG 显示主题卡片塌缩为 286pt（正常应全宽 531），按钮溢出。
        // 而关于页/标签列表走 addRow + setFullWidthContent 通道实测全宽正常（531）。
        // 故改为同一已验证通道：用 SettingsRowView 包住 appearanceView 再 addRow。
        let themeSection = SettingsSectionView(title: "主题", icon: FFSettingsIcons.themeSection)
        let appearanceView = AppearanceSettingsView(frame: .zero)
        let themeRow = SettingsRowView(title: "", desc: "")
        themeRow.setFullWidthContent(appearanceView)
        themeSection.addRow(themeRow)
        registerForSearch(themeSection, rows: [themeRow])

        // 强调色 section
        let accentSection = SettingsSectionView(title: "强调色", icon: .palette)
        let accentColors = ["#0a84ff", "#bf5af2", "#ff375f", "#ff453a", "#ff9f0a", "#30d158", "#8e8e93"]
        let accentRow = SettingsRowView.colorRow(
            title: "强调色",
            desc: "应用于按钮、选中状态等界面元素",
            colors: accentColors,
            selectedHex: FFAccent.currentHex
        ) { hex in
            // 接线 FFAccent.set：写 UserDefaults + 广播 .accentColorChanged，
            // 全应用所有 FFAccent.current 引用下次读取即生效。
            FFAccent.set(hex: hex)
        }
        accentSection.addRow(accentRow)
        registerForSearch(accentSection, rows: [accentRow])

        // Wave4 Task 4: 密度与缩放 section（列表密度三档 + 网格图标大小滑杆）。
        // 与网格 ⌘+滚轮/捏合手势双入口共用 UserDefaults 键，变更经通知广播全窗口即时生效，
        // 值跨会话记忆。
        let densitySection = SettingsSectionView(title: "密度与缩放", icon: .layoutGrid)
        let listDensityRow = SettingsRowView.segmentedRow(
            title: "列表密度",
            desc: "列表视图行高：紧凑 / 标准 / 宽松",
            labels: FFListDensity.allCases.map { $0.title },
            selected: FFListDensity.allCases.firstIndex(of: FFListDensity.current) ?? 1
        ) { idx in
            guard FFListDensity.allCases.indices.contains(idx) else { return }
            UserDefaults.standard.set(FFListDensity.allCases[idx].rawValue, forKey: FFUserDefaultsKeys.listDensity)
            NotificationCenter.default.post(name: .listDensityChanged, object: nil)
        }
        densitySection.addRow(listDensityRow)

        let iconSizeRow = SettingsRowView.sliderRow(
            title: "图标大小",
            desc: "网格视图图标尺寸（也可用 ⌘+滚轮或捏合实时调整）",
            minValue: 80,
            maxValue: 200,
            value: Double(FileGridView.currentGridIconSize())
        ) { value in
            UserDefaults.standard.set(value, forKey: FFUserDefaultsKeys.gridIconSize)
            NotificationCenter.default.post(name: .gridIconSizeChanged, object: nil)
        }
        densitySection.addRow(iconSizeRow)

        let detailsPreviewRow = SettingsRowView.sliderRow(
            title: "详情预览大小",
            desc: "文件详情展开时的预览图标尺寸（48–200pt；也可在详情栏拖动手柄/右键/捏合）",
            minValue: 48,
            maxValue: 200,
            value: Double(FFDetailsLayoutPolicy.storedIconSize())
        ) { value in
            UserDefaults.standard.set(value, forKey: FFUserDefaultsKeys.detailsPreviewSize)
            NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: nil)
        }
        densitySection.addRow(detailsPreviewRow)
        registerForSearch(densitySection, rows: [listDensityRow, iconSizeRow, detailsPreviewRow])

        let stack = NSStackView(views: [themeSection, accentSection, densitySection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 内容构建：文件管理

    private func buildFileManageSection() -> NSView {
        let container = makeScrollContainer()

        // 排序与显示：原「智能排序 / 保留选择位置」没有代码读取，属于死开关，已移除。
        let confirmSection = SettingsSectionView(title: "操作确认", icon: .circleCheck)
        let confirmRow = SettingsRowView.toggleRow(
            title: "删除前确认",
            desc: "移到废纸篓前显示确认弹窗",
            state: !UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.deleteConfirmDisabled),
            action: { state in
                UserDefaults.standard.set(!state, forKey: FFUserDefaultsKeys.deleteConfirmDisabled)
            }
        )
        confirmSection.addRow(confirmRow)
        let moveConfirmRow = SettingsRowView.toggleRow(
            title: "移动前确认",
            desc: "移动到另一目录前弹出确认对话框",
            state: FFAppSettings.confirmMove(),
            action: { state in
                UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.confirmFileOperations)
            }
        )
        confirmSection.addRow(moveConfirmRow)
        // R4-13：永久删除没有开关（不允许关掉二次确认），排成设置行会让用户去找控件。
        confirmSection.addFootnote(FFNaming.permanentDeleteNotice)
        registerForSearch(confirmSection, rows: [confirmRow, moveConfirmRow])

        let stack = NSStackView(views: [confirmSection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 内容构建：标签管理

    private func buildTagManageSection() -> NSView {
        let container = makeScrollContainer()

        // B3 Task 6：标签管理/规则作为工具标签页，设置页只保留入口。
        let entrySection = SettingsSectionView(title: "标签工具", icon: .tag)
        let managerRow = SettingsRowView.buttonRow(
            title: "标签管理器",
            desc: "新建、合并、删除标签；颜色跟随 Finder",
            buttonTitle: "打开") {
                MainWindowController.openTagManagerTabAcrossWindows(section: .tags)
            }
        let rulesRow = SettingsRowView.buttonRow(
            title: "标签规则",
            desc: "按目录自动运行；可预览、查看变更并撤销",
            buttonTitle: "打开") {
                MainWindowController.openTagManagerTabAcrossWindows(section: .rules)
            }
        entrySection.addRow(managerRow)
        entrySection.addRow(rulesRow)
        registerForSearch(entrySection, rows: [managerRow, rulesRow])

        let tagSection = SettingsSectionView(title: "标签列表", icon: .tag)
        let tagListRow = TagManagementRowView()
        tagSection.addRow(tagListRow)
        registerForSearch(tagSection, rows: [tagListRow])

        let stack = NSStackView(views: [entrySection, tagSection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 内容构建：SMB

    private func buildSMBSection() -> NSView {
        let container = makeScrollContainer()

        // SMB 配置 section
        let configSection = SettingsSectionView(title: "SMB 配置", icon: .server)
        let domainRow = SettingsRowView.textFieldRow(
            title: "默认域",
            // R4-14：占位符写成 WORKGROUP 时，用户分不清那是提示还是已生效的默认值。
            desc: "SMB 连接时预填的域；留空表示不使用域",
            placeholder: "留空（不使用域）",
            value: UserDefaults.standard.string(forKey: FFUserDefaultsKeys.smbDefaultDomain) ?? ""
        ) { val in
            UserDefaults.standard.set(val, forKey: FFUserDefaultsKeys.smbDefaultDomain)
        }
        configSection.addRow(domainRow)

        let autoReconnectRow = SettingsRowView.toggleRow(
            title: "自动重连",
            desc: "启动时自动重新连接上次的服务器",
            state: UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.smbAutoReconnect),
            action: { state in
                UserDefaults.standard.set(state, forKey: FFUserDefaultsKeys.smbAutoReconnect)
            }
        )
        configSection.addRow(autoReconnectRow)
        registerForSearch(configSection, rows: [domainRow, autoReconnectRow])

        // 服务器列表（使用现有 SMBManagerPanel，直接添加到堆栈，全宽显示）
        // 修复 T8：SMBManagerPanel 无 intrinsic size，原实现仅 heightAnchor >= 220，
        // 嵌入 centerX 对齐的垂直 stack 后宽度歧义 → 分区空白。
        // 宽度现由 constrainStackInScroll 对每个 arranged subview 的 leading/trailing
        // 钉到 stack 边缘统一处理（全宽），此处仅保留最小高度。
        let smbPanel = SMBManagerPanel(frame: .zero)
        smbPanel.translatesAutoresizingMaskIntoConstraints = false
        // 为 SMBManagerPanel 设置最小高度
        smbPanel.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        let stack = NSStackView(views: [configSection, smbPanel])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 内容构建：快捷键

    private func buildShortcutsSection() -> NSView {
        let container = makeScrollContainer()

        // R4-15：恢复默认按钮此前是一条浮在卡片外的裸 stack，看着像上一张卡掉出来的碎片。
        let resetSection = SettingsSectionView(title: "自定义", icon: .rotateCcw)
        let resetButton = NSButton(title: "恢复默认快捷键",
                                   target: self,
                                   action: #selector(resetShortcutsToDefaults(_:)))
        resetButton.bezelStyle = .rounded
        resetButton.controlSize = .small
        resetButton.heightAnchor.constraint(equalToConstant: FFSettingsMetrics.controlHeight).isActive = true
        let resetRow = SettingsRowView(title: "恢复默认快捷键",
                                       desc: "清除全部自定义键位，回到系统默认",
                                       control: resetButton)
        resetSection.addRow(resetRow)
        registerForSearch(resetSection, rows: [resetRow])

        let shortcuts: [(String, String, String)] = [
            ("新建文件夹", "⌘⇧N", FFUserDefaultsKeys.shortcutNewFolder),
            ("打开文件", "⌘O", FFUserDefaultsKeys.shortcutOpenFile),
            ("关闭窗口", "⌘⇧W", FFUserDefaultsKeys.shortcutCloseWindow),
            ("复制", "⌘C", FFUserDefaultsKeys.shortcutCopy),
            ("剪切", "⌘X", FFUserDefaultsKeys.shortcutCut),
            ("粘贴", "⌘V", FFUserDefaultsKeys.shortcutPaste),
            ("全选", "⌘A", FFUserDefaultsKeys.shortcutSelectAll),
            ("移动到废纸篓", "⌘⌫", FFUserDefaultsKeys.shortcutTrash),
            ("撤销", "⌘Z", FFUserDefaultsKeys.shortcutUndo),
            ("重做", "⌘⇧Z", FFUserDefaultsKeys.shortcutRedo),
            ("列表视图", "⌥⌘1", FFUserDefaultsKeys.shortcutListView),
            ("图标视图", "⌥⌘2", FFUserDefaultsKeys.shortcutGridView),
            ("刷新", "⌘R", FFUserDefaultsKeys.shortcutRefresh),
            ("搜索", "⌘F", FFUserDefaultsKeys.shortcutSearch),
            ("重复文件扫描", "⌘⇧D", FFUserDefaultsKeys.shortcutDuplicateScan),
            ("任务中心", "⌘0", FFUserDefaultsKeys.shortcutTaskPanel),
            ("QuickLook 预览", "空格键", FFUserDefaultsKeys.shortcutQuicklook),
            ("复制选中项", "⌘D", FFUserDefaultsKeys.shortcutDuplicate),
            ("连接服务器", "⌘K", FFUserDefaultsKeys.shortcutConnectServer),
            ("设置", "⌘,", FFUserDefaultsKeys.shortcutPreferences),
        ]

        // 文件操作快捷键 section
        let fileShortcutSection = SettingsSectionView(title: "文件操作", icon: .copy)
        var fileRows: [SettingsRowView] = []
        let fileShortcuts = shortcuts.filter { item in
            [FFUserDefaultsKeys.shortcutNewFolder, FFUserDefaultsKeys.shortcutOpenFile, FFUserDefaultsKeys.shortcutCopy, FFUserDefaultsKeys.shortcutCut, FFUserDefaultsKeys.shortcutPaste, FFUserDefaultsKeys.shortcutTrash, FFUserDefaultsKeys.shortcutDuplicate].contains(item.2)
        }
        for (name, defaultKey, key) in fileShortcuts {
            let saved = UserDefaults.standard.string(forKey: key) ?? defaultKey
            let row = SettingsRowView(title: name, desc: Self.shortcutRowHint[name] ?? "")
            let recorder = ShortcutRecorderView(storageKey: key, shortcut: saved)
            row.setControl(recorder)
            fileShortcutSection.addRow(row)
            fileRows.append(row)
        }
        registerForSearch(fileShortcutSection, rows: fileRows)

        // 窗口与视图快捷键 section
        let viewShortcutSection = SettingsSectionView(title: "窗口与视图", icon: .columns2)
        var viewRows: [SettingsRowView] = []
        let viewShortcuts = shortcuts.filter { item in
            [FFUserDefaultsKeys.shortcutCloseWindow, FFUserDefaultsKeys.shortcutListView, FFUserDefaultsKeys.shortcutGridView, FFUserDefaultsKeys.shortcutRefresh, FFUserDefaultsKeys.shortcutQuicklook, FFUserDefaultsKeys.shortcutTaskPanel].contains(item.2)
        }
        for (name, defaultKey, key) in viewShortcuts {
            let saved = UserDefaults.standard.string(forKey: key) ?? defaultKey
            let row = SettingsRowView(title: name, desc: Self.shortcutRowHint[name] ?? "")
            let recorder = ShortcutRecorderView(storageKey: key, shortcut: saved)
            row.setControl(recorder)
            viewShortcutSection.addRow(row)
            viewRows.append(row)
        }
        registerForSearch(viewShortcutSection, rows: viewRows)

        // 其他快捷键 section
        let otherShortcutSection = SettingsSectionView(title: "其他", icon: .ellipsis)
        var otherRows: [SettingsRowView] = []
        let otherShortcuts = shortcuts.filter { item in
            [FFUserDefaultsKeys.shortcutSelectAll, FFUserDefaultsKeys.shortcutUndo, FFUserDefaultsKeys.shortcutRedo, FFUserDefaultsKeys.shortcutSearch, FFUserDefaultsKeys.shortcutDuplicateScan, FFUserDefaultsKeys.shortcutConnectServer, FFUserDefaultsKeys.shortcutPreferences].contains(item.2)
        }
        for (name, defaultKey, key) in otherShortcuts {
            let saved = UserDefaults.standard.string(forKey: key) ?? defaultKey
            let row = SettingsRowView(title: name, desc: Self.shortcutRowHint[name] ?? "")
            let recorder = ShortcutRecorderView(storageKey: key, shortcut: saved)
            row.setControl(recorder)
            otherShortcutSection.addRow(row)
            otherRows.append(row)
        }
        registerForSearch(otherShortcutSection, rows: otherRows)

        let stack = NSStackView(views: [resetSection, fileShortcutSection, viewShortcutSection, otherShortcutSection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    /// R4-15：「复制」与「复制选中项」在快捷键列表里读起来像同一个动作，
    /// 给这两行一句副标题说明它们分别对应剪贴板与就地副本。
    private static let shortcutRowHint: [String: String] = [
        "复制": "复制到剪贴板，再粘贴到别处",
        "复制选中项": "在同一目录立即生成副本",
    ]

    /// Wave2 P0-3：恢复全部快捷键默认值：清空 shortcut_* 设置键 → 广播 .shortcutsChanged
    /// （MainMenu 重绑菜单键位到默认）→ 重建当前分区（录制器按钮显示回默认值）
    @objc private func resetShortcutsToDefaults(_ sender: Any?) {
        for key in FFUserDefaultsKeys.allShortcutKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
        // 按钮位于当前分区视图内，重建分区会移除按钮自身——异步执行避免在自身 action 栈内重建
        DispatchQueue.main.async { [weak self] in
            self?.selectSection(.shortcuts)
        }
    }

    // MARK: - 内容构建：关于

    @objc private func checkForUpdatesClicked() {
        FFUpdateChecker.shared.checkManually()
    }

    private func buildAboutSection() -> NSView {
        let container = makeScrollContainer()

        // R4-16：侧栏已写「关于」、卡片内已有大号「FlowFinder」，
        // 分区标题再叫「关于 FlowFinder」是第三处重复。改为「应用信息」。
        let aboutSection = SettingsSectionView(title: "应用信息", icon: .info)

        // 应用图标（64x64pt）
        let appIcon = NSImageView()
        appIcon.image = NSImage(named: "AppIcon") ?? FFIcon.image(.box, size: 64, color: .secondaryLabelColor)
        appIcon.imageScaling = .scaleProportionallyDown
        appIcon.translatesAutoresizingMaskIntoConstraints = false
        appIcon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        appIcon.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let appName = NSTextField(labelWithString: "FlowFinder")
        appName.font = NSFont.boldSystemFont(ofSize: 20)
        appName.translatesAutoresizingMaskIntoConstraints = false

        let versionLabel = NSTextField(labelWithString: "版本 \(FFBuildInfo.displayVersion)")
        versionLabel.font = NSFont.systemFont(ofSize: 12)
        versionLabel.textColor = NSColor.secondaryLabelColor
        versionLabel.translatesAutoresizingMaskIntoConstraints = false

        let checkUpdateButton = NSButton(title: "检查更新",
                                         target: self,
                                         action: #selector(checkForUpdatesClicked))
        checkUpdateButton.bezelStyle = .inline
        checkUpdateButton.controlSize = .small
        checkUpdateButton.font = NSFont.systemFont(ofSize: 12)
        checkUpdateButton.translatesAutoresizingMaskIntoConstraints = false

        let buildLabel = NSTextField(labelWithString: FFBuildInfo.aboutBuildLine)
        buildLabel.font = NSFont.systemFont(ofSize: 11)
        buildLabel.textColor = NSColor.tertiaryLabelColor
        buildLabel.lineBreakMode = .byTruncatingMiddle
        // R4-16：bundle 原始路径不再摊在页面上，需要时悬停取用。
        buildLabel.toolTip = "\(FFBuildInfo.aboutBuildLine) · \(FFBuildInfo.bundlePath)"
        buildLabel.translatesAutoresizingMaskIntoConstraints = false

        let descLabel = NSTextField(labelWithString: "原生 macOS 文件管理器，双面板、标签、查重、按类型自动分类")
        descLabel.font = NSFont.systemFont(ofSize: 12)
        descLabel.textColor = NSColor.secondaryLabelColor
        // 2026-11-01 审计 A6：单行 label 无宽度上限时按 intrinsic 宽画出容器右缘，
        // 「按类型自动分类」尾部被裁（真机复现）。允许两行换行并限制在卡片内宽。
        descLabel.lineBreakMode = .byWordWrapping
        descLabel.maximumNumberOfLines = 2
        descLabel.alignment = .center
        descLabel.translatesAutoresizingMaskIntoConstraints = false

        let copyrightLabel = NSTextField(labelWithString: "© 2026 FlowFinder. 保留所有权利。")
        copyrightLabel.font = NSFont.systemFont(ofSize: 11)
        copyrightLabel.textColor = NSColor.tertiaryLabelColor
        copyrightLabel.translatesAutoresizingMaskIntoConstraints = false

        // 信息卡片内容容器
        let infoContainer = NSView()
        infoContainer.translatesAutoresizingMaskIntoConstraints = false

        let infoStack = NSStackView(views: [appIcon, appName, versionLabel, checkUpdateButton,
                                            buildLabel, descLabel, copyrightLabel])
        infoStack.orientation = .vertical
        infoStack.spacing = 8
        // v0.7.4 关于页居中修复：
        // - .centerX alignment 让每个子视图在 stack 内水平居中
        // - 显式 width = infoContainer.width 让 stack 撑满全宽（避免 .centerX 下
        //   stack 塌缩到最宽子视图 64pt 图标导致文字截断的历史 bug）
        // 注意：不能同时用 .width alignment + 子视图 centerX（互相冲突，居中失效）。
        infoStack.alignment = .centerX
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoContainer.addSubview(infoStack)

        NSLayoutConstraint.activate([
            infoStack.widthAnchor.constraint(equalTo: infoContainer.widthAnchor),
            infoStack.centerXAnchor.constraint(equalTo: infoContainer.centerXAnchor),
            infoStack.topAnchor.constraint(equalTo: infoContainer.topAnchor, constant: 16),
            infoStack.bottomAnchor.constraint(equalTo: infoContainer.bottomAnchor, constant: -16),
            buildLabel.widthAnchor.constraint(lessThanOrEqualTo: infoContainer.widthAnchor, constant: -32),
            // A6：描述行同样限制在卡片内宽（intrinsic 宽超出时按两行换行，不再画出右缘）。
            descLabel.widthAnchor.constraint(lessThanOrEqualTo: infoContainer.widthAnchor, constant: -32),
        ])

        let aboutRow = SettingsRowView(title: "", desc: "")
        aboutRow.setFullWidthContent(infoContainer)
        aboutSection.addRow(aboutRow)
        registerForSearch(aboutSection, rows: [aboutRow])

        let stack = NSStackView(views: [aboutSection])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.detachesHiddenViews = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.documentView = stack

        constrainStackInScroll(stack, in: container)
        return container
    }

    // MARK: - 滚动容器辅助

    private func makeScrollContainer() -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.wantsLayer = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        // 边距改由 constrainStackInScroll 中 stack.top/bottom 常量提供。
        // 修复 T8：contentInsets 与 autolayout documentView 叠加时顶部 20pt 内容会被
        // 裁到可视区外/首行偏移，故移除 contentInsets 改用显式约束。
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        // 修复搜索栏下方留白：NSScrollView 默认 scrollerInsets 可能在顶部留位，
        // 显式置零让 clipView 顶紧贴 scrollView 顶，内容无额外偏移。
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        return scrollView
    }

    /// 在 NSScrollView 中布局设置卡片（纯 Auto Layout 约束方案）
    ///
    /// 方案：将 NSStackView 直接放入 FlippedStackContainer（isFlipped=true，y=0 在顶），
    /// stack 撑满容器宽度（减去左右各 24pt 边距），容器宽度跟随 scrollView 可视宽度。
    /// 卡片高度由 Auto Layout 根据内容自然计算，无需预计算 fittingSize（预计算在视图
    /// 未加入层级时宽度为 0，导致高度错误——历史 bug 根因）。
    ///
    /// 关键约束链：
    /// - container.width = scrollView.frameLayoutGuide.width（可视宽度，含 scroller 补偿）
    /// - stack.leading = container.leading + 24, stack.trailing = container.trailing - 24
    /// - stack.top = container.top + 4, stack.bottom = container.bottom - 4
    /// - stack 内部 alignment = .width 自动撑满子视图（在 buildXXXSection 中设置）
    private func constrainStackInScroll(_ stack: NSStackView, in scrollView: NSScrollView) {
        let container = FlippedStackContainer()
        container.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = container

        // v0.7.4 根因修复：不再依赖 stack.alignment = .width！
        // 运行时证据（LAYOUT-DIAG）：.width alignment 对含 setFullWidthContent 的卡片
        // （主题/关于/标签）失效——卡片右对齐塌缩（主题 x=213 w=318、标签 x=389 w=142）。
        // 改为：stack 内所有卡片显式 leading/trailing 钉到 stack 边缘（全宽），
        // 不依赖 NSStackView alignment 的隐式行为。
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            // stack 撑满 container（左右 24pt 边距，上下 4/12pt 间距）
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
        ])

        // 显式约束：所有卡片（arranged subviews）leading/trailing 钉到 stack 边缘，
        // 确保全宽铺满，不再右对齐塌缩
        for subview in stack.arrangedSubviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                subview.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
                subview.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            ])
        }

        // 容器宽度跟随 scrollView 可视区域（contentView = NSClipView）
        container.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor).isActive = true
    }

    // MARK: - Public API

    public func showWindow() {
        // B1：已有设置工具标签时激活标签，不再弹独立窗口。
        if MainWindowController.activateExistingSettingsTabAcrossWindows() { return }
        FFSettingsToolPage.shared.detach()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Wave2 P1：帮助菜单「键盘快捷键」入口——打开设置窗口并选中快捷键分区
    public func showShortcutsSection() {
        showWindow()
        selectSection(.shortcuts)
    }

    /// 2026-10-19 #7：点击侧栏程序名称 / 发现功能里的「关于」——
    /// 设置窗口不再有独立的关于窗，统一落到这里的「关于」分区。
    public func showAboutSection() {
        showWindow()
        selectSection(.about)
    }

    public func showTagManagementSection() {
        showWindow()
        selectSection(.tagManage)
    }
}

// MARK: - 侧栏行视图

/// R4-04：设置侧栏 7 个分区此前「同样无高亮」——选中态交给一层
/// `FFGlassView(.component, .strokeOnly)` 描边，叠在侧栏底色上实测完全看不出来。
/// 行自己画选中态：强调色淡底 + 描边 + 文字/图标同色，取消选中后整体还原。
final class FFSettingsSidebarRow: NSTableCellView {

    var isSelectedRow: Bool = false {
        didSet { guard oldValue != isSelectedRow else { return }; refreshChrome() }
    }

    let iconView = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")

    init(title: String, icon: FFIconName) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = FFIcon.template(icon, size: 14)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)
        self.imageView = iconView
        self.textField = titleLabel

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        ])

        refreshChrome()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshChrome),
            name: .appearanceChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshChrome),
            name: .accentColorChanged, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func refreshChrome() {
        let accent = FFAccent.current
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.borderWidth = isSelectedRow ? 1 : 0
        layer?.borderColor = (isSelectedRow ? accent.withAlphaComponent(0.5)
                                           : NSColor.clear).cgColor
        layer?.backgroundColor = (isSelectedRow ? accent.withAlphaComponent(0.14)
                                               : NSColor.clear).cgColor
        titleLabel.textColor = isSelectedRow ? accent : NSColor.labelColor
        titleLabel.font = NSFont.systemFont(ofSize: 13,
                                            weight: isSelectedRow ? .semibold : .regular)
        iconView.contentTintColor = isSelectedRow ? accent : NSColor.secondaryLabelColor
    }
}

// MARK: - NSTableViewDataSource / Delegate

extension SettingsWindowController: NSTableViewDataSource, NSTableViewDelegate {

    public func numberOfRows(in tableView: NSTableView) -> Int {
        return sidebarItems.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < sidebarItems.count else { return nil }
        let section = sidebarItems[row]

        let cellID = NSUserInterfaceItemIdentifier("sectionCell")
        let cell = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView
            ?? NSTableCellView()
        cell.identifier = cellID

        // 清除旧子视图
        cell.subviews.forEach { $0.removeFromSuperview() }
        cell.imageView = nil
        cell.textField = nil

        let rowView = FFSettingsSidebarRow(title: section.title, icon: section.icon)
        rowView.isSelectedRow = (tableView.selectedRow == row)
        cell.addSubview(rowView)
        NSLayoutConstraint.activate([
            rowView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            rowView.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            rowView.topAnchor.constraint(equalTo: cell.topAnchor, constant: 2),
            rowView.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
        ])
        cell.imageView = rowView.imageView
        cell.textField = rowView.textField

        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView = notification.object as? NSTableView else { return }
        // 更新所有可见行的选中态
        let selectedRow = tableView.selectedRow
        for row in 0..<tableView.numberOfRows {
            guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) else { continue }
            for subview in cell.subviews {
                if let rowView = subview as? FFSettingsSidebarRow {
                    rowView.isSelectedRow = (row == selectedRow)
                }
            }
        }
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard row < sidebarItems.count else { return false }
        selectSection(sidebarItems[row])
        return true
    }
}

// MARK: - ShortcutRecorderView

/// 快捷键录制器：点击进入录制模式，捕获下一次按键组合，存储到 UserDefaults
class ShortcutRecorderView: NSView {

    private let storageKey: String
    private let button = NSButton()
    private var isRecording = false
    private var currentShortcut: String

    init(storageKey: String, shortcut: String) {
        self.storageKey = storageKey
        self.currentShortcut = shortcut
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        button.title = currentShortcut
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        button.target = self
        button.action = #selector(startRecording)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)

        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
        ])
    }

    @objc private func startRecording() {
        if isRecording {
            // 已在录制中，点击则取消
            cancelRecording()
            return
        }
        isRecording = true
        button.title = "按下快捷键…"
        button.highlight(true)
        // 让当前窗口接受键盘事件
        window?.makeFirstResponder(self)
    }

    private func cancelRecording() {
        isRecording = false
        button.title = currentShortcut
        button.highlight(false)
        window?.makeFirstResponder(nil)
    }

    // MARK: - 键盘捕获

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        // ESC 取消录制
        if event.keyCode == 53 {
            cancelRecording()
            return
        }

        // 解析修饰键 + 按键
        let modifiers = event.modifierFlags
        let shortcutStr = ShortcutRecorderView.formatShortcut(modifiers: modifiers, keyCode: event.keyCode)

        // 必须至少包含一个修饰键（除功能键外）
        let hasModifier = modifiers.contains(.command) || modifiers.contains(.control) ||
                          modifiers.contains(.option) || modifiers.contains(.shift)
        let isFunctionKey = (event.keyCode >= 122 && event.keyCode <= 140) // F1-F13

        if !hasModifier && !isFunctionKey && event.keyCode != 49 { // 49 = space
            // 不含修饰键且非功能键，忽略
            return
        }

        let stored = FFShortcutSettings.storedShortcuts()
        if let conflictKey = FFShortcutSettings.conflict(for: shortcutStr,
                                                         storageKey: storageKey,
                                                         stored: stored) {
            let alert = NSAlert()
            alert.messageText = "快捷键冲突"
            alert.informativeText = "\(shortcutStr) 已用于「\(FFShortcutSettings.title(for: conflictKey))」。请换一个组合。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "好")
            alert.runModal()
            cancelRecording()
            return
        }

        currentShortcut = shortcutStr
        button.title = shortcutStr
        UserDefaults.standard.set(shortcutStr, forKey: storageKey)
        // C3: 快捷键已保存，广播通知 MainMenu 刷新对应菜单项
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
        isRecording = false
        button.highlight(false)
        window?.makeFirstResponder(nil)
    }

    /// 将修饰键 + keyCode 格式化为可读快捷键字符串
    static func formatShortcut(modifiers: NSEvent.ModifierFlags, keyCode: UInt16) -> String {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("⌃") }
        if modifiers.contains(.option) { parts.append("⌥") }
        if modifiers.contains(.shift) { parts.append("⇧") }
        if modifiers.contains(.command) { parts.append("⌘") }

        // 转换 keyCode 为可读字符
        let keyStr: String
        switch keyCode {
        case 36: keyStr = "↩"       // Return
        case 48: keyStr = "⇥"       // Tab
        case 49: keyStr = "空格键"   // Space
        case 51: keyStr = "⌫"       // Delete
        case 53: keyStr = "⎋"       // Escape
        case 76: keyStr = "↩"       // Enter (numpad)
        case 122...140:
            let fn = keyCode - 122 + 1
            keyStr = "F\(fn)"       // F1-F19
        default:
            // 尝试通过 TIS 转换为字符
            let translated = translateKeyCode(keyCode, modifiers: modifiers)
            keyStr = translated ?? "Key\(keyCode)"
        }
        parts.append(keyStr)
        return parts.joined()
    }

    /// 将 keyCode 转换为可读字符（常见按键映射表）
    private static func translateKeyCode(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> String? {
        // 常见 keyCode -> 字符映射（基于 ANSI 美式键盘布局）
        let keyMap: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "5",
            23: "6", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
            37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
            42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
            50: "`",
            65: ".", 67: "*", 69: "+", 71: "清除", 75: "/", 76: "↩",
            78: "-", 81: "=", 82: "0", 83: "1", 84: "2", 85: "3",
            86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
            96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8",
            101: "F9", 103: "F11", 109: "F10", 111: "F12",
            118: "F4", 120: "F2", 122: "F1",
            123: "←", 124: "→", 125: "↓", 126: "↑",
        ]
        return keyMap[keyCode]
    }
}

// MARK: - TagManagementRowView

/// 标签管理行视图：显示标签列表，支持新建/删除/编辑颜色
/// 使用 UserDefaults "SidebarTags" key 与侧边栏标签同步
class TagManagementRowView: SettingsRowView {

    private var tags: [Tag] = []
    private let tagsStack = NSStackView()

    init() {
        super.init(title: "", desc: "")
        loadTags()
        setupTagUI()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(catalogDidChange(_:)),
                                               name: .sidebarTagsDidRefresh,
                                               object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    private func loadTags() {
        tags = TagCatalog.shared.tags
    }

    @objc private func catalogDidChange(_ notification: Notification) {
        loadTags()
        refreshTagList()
    }

    private func setupTagUI() {
        tagsStack.orientation = .vertical
        tagsStack.spacing = 6
        // v0.7.4 修复标签列表布局：原默认 .leading 让标签行收缩到自身内容宽度，
        // 颜色圆点/名称/删除按钮挤在一起。改 .width 让每行撑满列表宽度，
        // 圆点靠左、删除按钮靠右。
        tagsStack.alignment = .width
        tagsStack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tagsStack)

        NSLayoutConstraint.activate([
            tagsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tagsStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tagsStack.topAnchor.constraint(equalTo: container.topAnchor),
            tagsStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        setFullWidthContent(container)
        refreshTagList()
    }

    /// 生成 16×16 色点 NSImage（用于下拉菜单 item 的图像，
    /// 让颜色选择直观且不依赖纯文字渲染——避免 macOS 26 窄 popup 显示占位缩写）。
    /// R7：色点只来自 Finder 7 色 + 无色；无色画空心描边。
    private func makeColorDotImage(color: TagColor) -> NSImage? {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(x: 1, y: 1, width: 14, height: 14)
        if let fill = FFTagColorPalette.nsColor(for: color) {
            fill.setFill()
            NSBezierPath(ovalIn: rect).fill()
        } else {
            NSColor.tertiaryLabelColor.setStroke()
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1
            path.stroke()
        }
        image.unlockFocus()
        return image
    }

    private func refreshTagList() {
        tagsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for (idx, tag) in tags.enumerated() {            let row = makeTagRow(tag: tag, index: idx)
            tagsStack.addArrangedSubview(row)
        }

        // 新建标签按钮行
        let addButton = NSButton(title: "＋ 新建标签", target: self, action: #selector(addTagClicked))
        addButton.bezelStyle = .rounded
        addButton.controlSize = .small
        tagsStack.addArrangedSubview(addButton)
    }

    private func makeTagRow(tag: Tag, index: Int) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        // 空 hex = 无色：隐藏色点，禁止回退成 systemBlue。
        let dotColor = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        dot.isHidden = dotColor == nil
        dot.layer?.backgroundColor = dotColor?.cgColor
        dot.layer?.cornerRadius = 7
        dot.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: tag.name)
        nameLabel.font = FFDesign.Text.base
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        func iconButton(_ icon: FFIconName, _ action: Selector, _ tip: String, enabled: Bool = true) -> NSButton {
            let button = NSButton()
            button.image = FFIcon.template(icon, size: 13)
            button.contentTintColor = .secondaryLabelColor
            button.isBordered = false
            button.controlSize = .small
            button.tag = index
            button.target = self
            button.action = action
            button.toolTip = tip
            button.isEnabled = enabled
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 20).isActive = true
            button.heightAnchor.constraint(equalToConstant: 20).isActive = true
            return button
        }

        let renameButton = iconButton(.pencil, #selector(renameTagClicked(_:)), "重命名")
        let editButton = iconButton(.palette, #selector(editColorClicked(_:)), "编辑颜色")
        let upButton = iconButton(.chevronUp, #selector(moveTagUp(_:)), "上移", enabled: index > 0)
        let downButton = iconButton(.chevronDown, #selector(moveTagDown(_:)), "下移", enabled: index < tags.count - 1)
        let deleteButton = iconButton(.trash2, #selector(deleteTagClicked(_:)), "删除标签")

        let actions = NSStackView(views: [renameButton, editButton, upButton, downButton, deleteButton])
        actions.orientation = .horizontal
        actions.spacing = 2
        actions.alignment = .centerY
        actions.translatesAutoresizingMaskIntoConstraints = false

        row.addSubview(dot)
        row.addSubview(nameLabel)
        row.addSubview(actions)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            dot.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 14),
            dot.heightAnchor.constraint(equalToConstant: 14),

            nameLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -8),

            actions.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            actions.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            row.heightAnchor.constraint(equalToConstant: 32),
        ])

        return row
    }

    // MARK: - Actions

    @objc private func addTagClicked() {
        guard let window = self.window else { return }
        FFCreateTagDialog.showCreateTagDialogAndSave(on: window) { tag in
            _ = TagCatalog.shared.add(name: tag.name, color: tag.color)
        }
    }

    @objc private func renameTagClicked(_ sender: NSButton) {
        let index = sender.tag
        guard tags.indices.contains(index) else { return }
        let tag = tags[index]
        let alert = NSAlert()
        alert.messageText = "重命名标签"
        alert.informativeText = "改名后，所有已打此标签的文件会同步更新；若新名称已存在，将合并到该标签。"
        alert.alertStyle = .informational
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = tag.name
        alert.accessoryView = field
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            _ = TagCatalog.shared.rename(id: tag.id, to: field.stringValue)
        }
    }

    @objc private func editColorClicked(_ sender: NSButton) {
        let index = sender.tag
        guard tags.indices.contains(index) else { return }
        let alert = NSAlert()
        alert.messageText = "编辑标签颜色"
        alert.informativeText = "为标签「\(tags[index].name)」选择新颜色"
        alert.alertStyle = .informational

        let colorPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        // R7：与侧栏/文件右键共用同一色板（Finder 7 色 + 无色），不再提供离线色列表。
        let colors = FFTagColorPalette.selectableColors
        let currentColor = tags[index].colorIndex
        var selectedIdx = 0
        for (i, color) in colors.enumerated() {
            colorPopup.addItem(withTitle: color.displayName)
            if let dot = makeColorDotImage(color: color) {
                colorPopup.item(at: i)?.image = dot
            }
            if color == currentColor {
                selectedIdx = i
            }
        }
        colorPopup.selectItem(at: selectedIdx)
        alert.accessoryView = colorPopup
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        if alert.runModal() == .alertFirstButtonReturn {
            let colorIdx = max(0, min(colorPopup.indexOfSelectedItem, colors.count - 1))
            // 无色写回空串（Finder 索引 0），与选色弹层口径一致。
            TagCatalog.shared.recolor(id: tags[index].id, hex: colors[colorIdx].hex ?? "")
        }
    }

    @objc private func moveTagUp(_ sender: NSButton) {
        let index = sender.tag
        guard tags.indices.contains(index), index > 0 else { return }
        TagCatalog.shared.move(id: tags[index].id, to: index - 1)
    }

    @objc private func moveTagDown(_ sender: NSButton) {
        let index = sender.tag
        guard tags.indices.contains(index), index < tags.count - 1 else { return }
        TagCatalog.shared.move(id: tags[index].id, to: index + 1)
    }

    @objc private func deleteTagClicked(_ sender: NSButton) {
        let index = sender.tag
        guard tags.indices.contains(index) else { return }
        let tag = tags[index]
        TagCatalog.shared.affectedPathCount(forTagNamed: tag.name) { [weak self] count in
            guard let self else { return }
            let alert = NSAlert()
            alert.messageText = "删除标签"
            alert.informativeText = count > 0
                ? "标签「\(tag.name)」将从 \(count) 个已索引文件中移除，标签定义也会删除。此操作不可撤销。"
                : "确定要删除标签「\(tag.name)」吗？此操作不可撤销。"
            alert.alertStyle = .warning
            alert.addButton(withTitle: "删除")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                TagCatalog.shared.delete(id: tag.id)
            }
        }
    }
}


// MARK: - FlippedStackContainer

/// 设置页滚动容器：isFlipped=true（y=0 在顶部）的 documentView。
/// NSScrollView 的 documentView 若 flipped，滚动方向与视觉一致——内容天然贴可视区顶部，
/// 无"搜索栏下方空白"，且鼠标事件坐标由系统正确处理（此前非 flipped 方案内容贴底/空白）。
/// 内部 stack 用 frame 布局（constrainStackInScroll 设置），窗口 resize 时由
/// settingsScrollFrameChanged 同步宽度。
private final class FlippedStackContainer: NSView {
    override var isFlipped: Bool { true }
}
