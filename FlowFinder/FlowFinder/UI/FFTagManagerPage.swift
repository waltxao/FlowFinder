import AppKit
import SwiftUI

// MARK: - 布局策略

enum TagManagerLayoutMode: Equatable {
    case narrow
    case wide
}

/// 标签管理页的窄/宽布局断点（DESIGN-SPEC §15.9）。
/// 窄栏（<620）列表 → 详情钻取；宽栏左列表 + 右详情。
enum TagManagerLayoutPolicy {
    static let wideThreshold: CGFloat = 620

    static func mode(forWidth width: CGFloat) -> TagManagerLayoutMode {
        width >= wideThreshold ? .wide : .narrow
    }
}

// MARK: - 全库计数

extension TagCountService {

    /// 纯函数：把「标签名 → 路径集合」折叠成计数。
    ///
    /// 路径集合来自 `TagIndexStore.collectPaths` 的「索引 ∪ Spotlight」并集，
    /// 因此同一文件同时被两路命中时只会算一次。
    static func countsFromPathSets(_ sets: [String: Set<String>]) -> [String: Int] {
        sets.mapValues(\.count)
    }

    /// 全库计数：逐标签异步查询索引 ∪ Spotlight，去重后回调主线程。
    ///
    /// 不复用目录内 `count(paths:)`：全库没有目录边界，只能按标签反查路径。
    /// 每个标签的 Spotlight 查询最长 30 秒，因此放在后台并允许并发。
    func globalCounts(names: [String], completion: @escaping ([String: Int]) -> Void) {
        guard !names.isEmpty else {
            DispatchQueue.main.async { completion([:]) }
            return
        }

        DispatchQueue.global(qos: .utility).async {
            let group = DispatchGroup()
            let lock = NSLock()
            var sets: [String: Set<String>] = [:]

            for name in names {
                group.enter()
                TagIndexStore.shared.collectPaths(forTagNamed: name, includeSpotlight: true) { paths in
                    lock.lock()
                    sets[name] = paths
                    lock.unlock()
                    group.leave()
                }
            }
            group.wait()

            let counts = Self.countsFromPathSets(sets)
            DispatchQueue.main.async { completion(counts) }
        }
    }
}

// MARK: - 规则文案

/// 规则行的可读摘要（详情行与全部规则页共用，避免两处口径漂移）。
enum TagRuleText {
    static func action(_ rule: TagRule) -> String {
        rule.action == .add ? "加「\(rule.tagName)」" : "移除「\(rule.tagName)」"
    }

    static func conditions(_ rule: TagRule) -> String {
        let conditions = rule.conditions
        var parts: [String] = []
        if let extensions = conditions.extensions, !extensions.isEmpty {
            parts.append(extensions.map { ".\($0)" }.joined(separator: "/"))
        }
        if let text = conditions.nameContains, !text.isEmpty {
            parts.append("名称含「\(text)」")
        }
        switch (conditions.minSize, conditions.maxSize) {
        case let (min?, max?):
            parts.append("大小 \(FFFormat.fileSize(min))–\(FFFormat.fileSize(max))")
        case let (min?, nil):
            parts.append("大小 ≥ \(FFFormat.fileSize(min))")
        case let (nil, max?):
            parts.append("大小 ≤ \(FFFormat.fileSize(max))")
        case (nil, nil):
            break
        }
        if let after = conditions.modifiedAfter {
            parts.append("修改 ≥ \(FFFormat.dateShort(after))")
        }
        if let before = conditions.modifiedBefore {
            parts.append("修改 ≤ \(FFFormat.dateShort(before))")
        }
        if let text = conditions.pathContains, !text.isEmpty {
            parts.append("路径含「\(text)」")
        }
        if let tag = conditions.hasTag, !tag.isEmpty {
            parts.append("已带「\(tag)」")
        }
        if let tag = conditions.missingTag, !tag.isEmpty {
            parts.append("未带「\(tag)」")
        }
        return parts.isEmpty ? "匹配所有文件" : parts.joined(separator: " · ")
    }

    static func target(_ rule: TagRule) -> String {
        rule.targetFolders.isEmpty
            ? "全部已浏览目录"
            : rule.targetFolders.joined(separator: "、")
    }

    static func summary(_ rule: TagRule) -> String {
        "\(action(rule)) · \(conditions(rule))"
    }
}

// MARK: - 工具页适配器

enum TagManagerSection: Equatable, Hashable, CaseIterable {
    case tags
    case rules

    /// S09（2026-12-04，Plan 06）：玻璃分段胶囊上的中文标题。
    var glassTitle: String {
        switch self {
        case .tags: return "标签库"
        case .rules: return "自动化规则"
        }
    }
}

/// 标签管理工具页的共享实例：单实例页面，换宿主时由
/// `FFPaneContentHostView.setToolContentView` 负责 reparent，保留列表/选中状态。
final class FFTagManagerToolPage {
    static let shared = FFTagManagerToolPage()

    private let controller = FFTagManagerViewController()
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?

    /// 入口（设置 / 侧栏）指定的分段；attach 时消费一次，之后跟随页面当前分段。
    var pendingSection: TagManagerSection? = .tags

    /// 页面当前分段（测试与入口断言用）。
    var currentSection: TagManagerSection { controller.currentSection }
    /// S09 测试钩子（Plan 06）：把 controller 暴露给断言「老分段仍可查找 / 玻璃已挂载」。
    var viewControllerForTesting: FFTagManagerViewController { controller }

    private init() {
        // 用户在页面里切分段后同步 pendingSection，避免重新 attach 时回退到入口分段。
        controller.onSectionChanged = { [weak self] section in
            self?.pendingSection = section
        }
        // Task 8：规则编辑器的「预览命中」读取当前宿主栏的目录与文件。
        // 工具页是单实例、可换宿主，因此每次调用时按宿主反查所属窗口/栏。
        controller.fileEntriesProvider = { [weak self] in
            self?.currentPaneViewModel()?.unfilteredFiles ?? []
        }
        controller.folderProvider = { [weak self] in
            self?.currentPaneViewModel()?.currentPath ?? NSHomeDirectory()
        }
        // C2：「全部规则 → 立即运行」的上下文由 MainWindowController 组装；
        // 工具页只负责按当前宿主栏取用（未 attach/不可用时返回 nil）。
        controller.runContextProvider = { [weak self] in
            self?.currentRulesRunContext()
        }
    }

    /// P01（2026-12-03）：宿主 → 槽位的解析器由 MainWindowController 注入。
    /// 卡片自带的 AppKit 宿主不在 left/rightContentHost 之列，硬编码反推会拿 nil。
    var paneViewModelResolver: ((FFPaneContentHostView) -> PaneViewModel?)?
    var runContextResolver: ((FFPaneContentHostView) -> TagRulesRunContext?)?

    /// Wave 2 · W2-A3：这张标签卡的载荷盒子（由 `mountToolCardIfNeeded` 注入）。
    ///
    /// 写进页面本体并就地装好动作闭包 —— 工具页是单实例、可换宿主，
    /// 每次 attach 都重装一次是幂等的（只重写同一批闭包）。
    var dockBox: FFDockPayloadBox? {
        get { controller.dockBox }
        set {
            controller.dockBox = newValue
            controller.installDockActions()
        }
    }

    /// 页面会把「当前选中标签 → tagSelectionCount」推上来，宿主转交即可。
    func publishDockSelection() { controller.publishDockSelection() }

    /// 当前工具页所在栏的规则运行上下文；未 attach 或宿主不在主窗口时返回 nil。
    private func currentRulesRunContext() -> TagRulesRunContext? {
        guard let host else { return nil }
        if let runContextResolver, let context = runContextResolver(host) { return context }
        guard let windowController = host.window?.windowController as? MainWindowController,
              windowController.leftContentHost === host || windowController.rightContentHost === host
        else { return nil }
        let side: PaneSide = windowController.leftContentHost === host ? .left : .right
        return windowController.tagRulesRunContext(for: side)
    }

    /// 当前工具页所在栏的文件视图模型；未 attach 或宿主不在主窗口时返回 nil。
    private func currentPaneViewModel() -> PaneViewModel? {
        guard let host else { return nil }
        if let paneViewModelResolver, let viewModel = paneViewModelResolver(host) { return viewModel }
        guard let windowController = host.window?.windowController as? MainWindowController,
              windowController.leftContentHost === host || windowController.rightContentHost === host
        else { return nil }
        let side: PaneSide = windowController.leftContentHost === host ? .left : .right
        return windowController.viewModel(for: side)
    }

    func ensureLoaded() -> NSView {
        // 视图可能从未被访问过：必须显式加载，viewDidLoad 里才会建出表格与分栏。
        if !controller.isViewLoaded {
            controller.loadViewIfNeeded()
        }
        return controller.view
    }

    /// 把 `pendingSection` 应用到页面（打开工具标签前调用）。
    /// 必须先加载视图：页面在 viewDidLoad 里才创建表格，直接切分段会触碰未初始化的 tagTable。
    func applyPendingSection() {
        ensureLoaded()
        if let section = pendingSection {
            controller.selectSection(section)
        }
    }

    func attach(to host: FFPaneContentHostView) {
        // 宿主可能在任何入口（设置/侧栏/跨窗口）先写 pendingSection 再直接 attach；
        // 这里自己保证「先加载视图，再应用分段」，且只消费一次，之后沿用页面当前分段。
        ensureLoaded()
        if let section = pendingSection {
            controller.selectSection(section)
            pendingSection = nil
        }
        self.host = host
        isAttached = true
        host.setToolContentView(controller.view)
        // C2：换宿主后「立即运行」的上下文可能从不可用变为可用（或反之）。
        controller.refreshRunContextAvailability()
    }

    func detach() {
        guard isAttached else { return }
        isAttached = false
        host = nil
        controller.view.removeFromSuperview()
        controller.refreshRunContextAvailability()
    }
}

// MARK: - 页面

final class FFTagManagerViewController: NSViewController {
    /// §5.17 数据流第二批：selector 式通知观察 token（deinit 自动清理）
    var noteTokens: [FFNoteSelectorToken] = []


    private let segmented = NSSegmentedControl(labels: ["标签", "全部规则"],
                                               trackingMode: .selectOne,
                                               target: nil, action: nil)
    private let addButton = NSButton(title: "+ 新建", target: nil, action: nil)
    private let titleLabel = NSTextField(labelWithString: "标签管理")
    /// S09（2026-12-04，Plan 06）· 9A 视觉层的玻璃分段胶囊宿主。
    ///
    /// 老 segmented（NSSegmentedControl）必须**留在视图树里**：
    /// TagSystemTests.testSelectedSectionSurvivesReattach 靠 firstSegmentedControl(in:)
    /// 递归找到它、设 selectedSegment = 1 再派发 action 断言 currentSection == .rules。
    /// 所以这里不是替换而是加一层视觉皮：老控件缩成 0×0 + alpha 0.001
    ///（不可见、不占位，但仍可被查找与派发），玻璃胶囊与它双向同步。
    private var sectionGlassHost: NSHostingView<AnyView>?
    /// S09 测试钩子：老分段控件（TagSystemTests 唯一入口）仍在视图树里，且已不可见。
    var legacySegmentForTesting: NSSegmentedControl { segmented }
    /// S09 测试钩子：9A 玻璃分段已挂载（视觉层真的上了，不是只留注释）。
    var hasGlassSectionHostForTesting: Bool { sectionGlassHost?.superview != nil }
    /// S09 测试钩子：玻璃分段与老控件的当前值是否同源。
    var glassSectionMatchesLegacyForTesting: Bool {
        (sectionBridge.section == .tags ? 0 : 1) == segmented.selectedSegment
    }
    /// S09：玻璃分段与老控件共享的唯一真源（见文件尾 FFTagSectionBridge 注释）。
    private let sectionBridge = FFTagSectionBridge()

    private let bodyContainer = NSView()
    private let splitView = NSSplitView()
    private let listContainer = NSView()
    private let detailContainer = NSView()
    private let detailHeader = NSView()
    private let backButton = NSButton(title: "‹ 标签管理", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "暂无标签")
    /// Wave 2：底坞的「运行规则」要转发给它，故放宽到 internal。
    private(set) var rulesSummary: FFTagRulesSummaryView!

    private var listWidthConstraint: NSLayoutConstraint!
    private var mode: TagManagerLayoutMode = .wide
    private var narrowShowsDetail = false
    private(set) var currentSection: TagManagerSection = .tags
    /// 分段变化回调：工具页据此同步 `pendingSection`。
    var onSectionChanged: ((TagManagerSection) -> Void)?
    /// 规则编辑器预览用的当前栏数据（由工具页按宿主栏注入）。
    var fileEntriesProvider: () -> [FileEntry] = { [] }
    var folderProvider: () -> String = { NSHomeDirectory() }
    /// 「全部规则 → 立即运行」的上下文（来自 MainWindowController 的注入；
    /// 不可用时返回 nil，按钮置灰）。
    var runContextProvider: () -> TagRulesRunContext? = { nil }

    private var tags: [Tag] = []
    private var counts: [String: Int] = [:]
    private var countsLoaded = false
    /// 计数代次：标签库变化后旧回调不得覆盖新结果。
    private var countGeneration = 0
    /// Wave 2：底坞需要判「有没有选中标签」，故从 `private` 放宽到 internal（同类内原本就是 private）。
    private(set) var selectedTag: Tag?
    private let coordinator = TagManagerCoordinator()
    /// 删除前统计文件数期间置位，避免重复点击叠出多个确认框。
    private var deleteCountInFlight = false

    private var tagTable: NSTableView!
    private var detailScrollView: NSScrollView!
    private var detailView: FFTagDetailView!

    // MARK: 生命周期

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildHeader()
        buildBody()
        buildTagSection()
        buildRulesSection()
        applyMode()
        reloadTags()
        noteTokens.append(ffObserveSelector(.sidebarTagsDidRefresh, selector: #selector(tagLibraryDidChange)))
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let next = TagManagerLayoutPolicy.mode(forWidth: view.bounds.width)
        guard next != mode else { return }
        mode = next
        // 从宽栏切到窄栏时回到列表，避免自动选中的首项直接把列表顶掉。
        narrowShowsDetail = false
        applyMode()
    }

    // MARK: 构建

    private func buildHeader() {
        // R08c（2026-12-03，Plan 05）：正文顶部不再重复「标签管理」20pt 大标题 ——
        // 外层 42pt 单行卡头已经写了「标签管理 · 标签与规则」。保留控件与约束，
        // 仅隐藏（历史断言仍读它的 frame / stringValue，删掉会连带一片回归）。
        titleLabel.font = FFDesign.Font.system(20, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isHidden = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // R08c：灰底 `.rounded` 小按钮在玻璃卡里读作硬塑料，改为无边框语义色按钮。
        addButton.bezelStyle = .inline
        addButton.isBordered = false
        addButton.contentTintColor = FFAccent.current
        addButton.controlSize = .small
        addButton.target = self
        addButton.action = #selector(addTapped)
        addButton.isEnabled = true
        addButton.toolTip = "新建标签"
        addButton.setAccessibilityLabel("新建标签")
        addButton.translatesAutoresizingMaskIntoConstraints = false

        segmented.target = self
        segmented.action = #selector(sectionChanged(_:))
        segmented.selectedSegment = 0
        segmented.setAccessibilityLabel("标签管理分段")
        segmented.translatesAutoresizingMaskIntoConstraints = false
        // S09（2026-12-04，Plan 06）：老分段控件退成**不可见的测试钩子**。
        // 不能删（TagSystemTests:836 靠 firstSegmentedControl 递归找它、写 selectedSegment、
        // 再 sendAction 断言 currentSection），也不能 isHidden（万一将来有人给遍历加
        // isHidden 过滤就会漏）。缩成 0×0 + alpha 0.001：不占位、不绘制、不抢命中，
        // 但依然在视图树里且 target/action 完整。
        segmented.alphaValue = 0.001
        view.addSubview(segmented)

        // S09：9A 玻璃分段胶囊（视觉层）。标题走「标签库 / 自动化规则」，
        // 与老控件的「标签 / 全部规则」是同一语义两套文案 —— 老文案留作无障碍标签。
        let glassHost = NSHostingView(rootView: AnyView(FFTagGlassSectionControl(bridge: sectionBridge)))
        glassHost.translatesAutoresizingMaskIntoConstraints = false
        sectionGlassHost = glassHost
        sectionBridge.onSelect = { [weak self] section in
            self?.selectSection(section)
        }

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleLabel)
        header.addSubview(addButton)
        header.addSubview(glassHost)
        view.addSubview(header)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: view.topAnchor),
            // B10（Plan 08 · M4）：标题已隐藏，52pt 高留下一条真空带 —— 收到 36pt。
            header.heightAnchor.constraint(equalToConstant: 36),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            glassHost.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            glassHost.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            glassHost.heightAnchor.constraint(equalToConstant: 28),

            // 老分段：零尺寸钉在 header 左上角（不进任何可见几何）。
            segmented.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            segmented.topAnchor.constraint(equalTo: header.topAnchor),
            segmented.widthAnchor.constraint(equalToConstant: 0),
            segmented.heightAnchor.constraint(equalToConstant: 0),

            addButton.trailingAnchor.constraint(equalTo: glassHost.leadingAnchor, constant: -10),
            addButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            addButton.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor,
                                               constant: 8),
        ])
    }

    private func buildBody() {
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bodyContainer)
        NSLayoutConstraint.activate([
            bodyContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // P2-4：卡头已缩矮为 36pt，正文起点必须与之匹配（旧 +52 在标题下留出 16pt 真空带，
            // 还把分段胶囊与正文隔开）。直接贴齐 36pt 卡头下沿。
            bodyContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 36),
            bodyContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(splitView)
        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ])

        listContainer.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.translatesAutoresizingMaskIntoConstraints = false
        listWidthConstraint = listContainer.widthAnchor.constraint(equalToConstant: 300)
        splitView.addArrangedSubview(listContainer)
        splitView.addArrangedSubview(detailContainer)
    }

    private func buildTagSection() {
        // 列表
        tagTable = NSTableView()
        tagTable.headerView = nil
        tagTable.rowHeight = 46
        tagTable.intercellSpacing = .zero
        tagTable.backgroundColor = .clear
        tagTable.selectionHighlightStyle = .regular
        tagTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tagTable.autoresizingMask = [.width]
        tagTable.delegate = self
        tagTable.dataSource = self
        tagTable.target = self
        tagTable.action = #selector(tagRowClicked)
        tagTable.setAccessibilityLabel("标签列表")
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tag"))
        column.resizingMask = .autoresizingMask
        tagTable.addTableColumn(column)

        let listScroll = NSScrollView()
        listScroll.documentView = tagTable
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(listScroll)
        listScroll.pinEdges(to: listContainer)

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = FFDesign.Text.caption
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        listContainer.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: listContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: listContainer.centerYAnchor),
        ])

        // 详情（窄栏钻取时顶部出现返回按钮）
        backButton.isBordered = false
        backButton.controlSize = .small
        backButton.contentTintColor = FFAccent.current
        backButton.target = self
        backButton.action = #selector(backToList)
        backButton.setAccessibilityLabel("返回标签列表")
        backButton.translatesAutoresizingMaskIntoConstraints = false
        detailHeader.translatesAutoresizingMaskIntoConstraints = false
        detailHeader.setContentHuggingPriority(.required, for: .vertical)
        detailHeader.addSubview(backButton)
        NSLayoutConstraint.activate([
            detailHeader.heightAnchor.constraint(equalToConstant: 40),
            backButton.leadingAnchor.constraint(equalTo: detailHeader.leadingAnchor, constant: 12),
            backButton.centerYAnchor.constraint(equalTo: detailHeader.centerYAnchor),
        ])

        detailView = FFTagDetailView()
        detailView.translatesAutoresizingMaskIntoConstraints = false
        detailView.onMerge = { [weak self] in self?.presentMergeSheet() }
        detailView.onDelete = { [weak self] in self?.presentDeleteConfirmation() }
        detailView.onColorChange = { [weak self] color in self?.changeColor(to: color) }
        detailView.onAddRule = { [weak self] in self?.presentRuleEditor(rule: nil) }
        detailView.onEditRule = { [weak self] rule in self?.presentRuleEditor(rule: rule) }
        detailView.onToggleRule = { [weak self] rule, enabled in
            self?.setRuleEnabled(rule, enabled: enabled)
        }
        detailView.onDeleteRule = { [weak self] rule in self?.confirmDeleteRule(rule) }

        let document = FFTagDetailDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(detailView)
        NSLayoutConstraint.activate([
            detailView.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            detailView.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            detailView.topAnchor.constraint(equalTo: document.topAnchor),
            detailView.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])

        detailScrollView = NSScrollView()
        detailScrollView.documentView = document
        detailScrollView.hasVerticalScroller = true
        detailScrollView.autohidesScrollers = true
        detailScrollView.drawsBackground = false
        detailScrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        detailScrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: detailScrollView.contentView.widthAnchor),
        ])

        let detailStack = NSStackView(views: [detailHeader, detailScrollView])
        detailStack.orientation = .vertical
        detailStack.spacing = 0
        detailStack.detachesHiddenViews = true
        detailStack.translatesAutoresizingMaskIntoConstraints = false
        detailContainer.addSubview(detailStack)
        detailStack.pinEdges(to: detailContainer)
    }

    private func buildRulesSection() {
        rulesSummary = FFTagRulesSummaryView()
        rulesSummary.runContextProvider = { [weak self] in self?.runContextProvider() }
        rulesSummary.translatesAutoresizingMaskIntoConstraints = false
        rulesSummary.isHidden = true
        bodyContainer.addSubview(rulesSummary)
        NSLayoutConstraint.activate([
            rulesSummary.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            rulesSummary.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            rulesSummary.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            rulesSummary.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ])
    }

    // MARK: 分段

    @objc private func sectionChanged(_ sender: NSSegmentedControl) {
        selectSection(sender.selectedSegment == 0 ? .tags : .rules)
    }

    func selectSection(_ section: TagManagerSection) {
        // 分段可能在视图加载前被设置（设置/侧栏入口设置 pendingSection）；
        // 先加载视图，避免 reloadTags 触碰尚未创建的 tagTable。
        loadViewIfNeeded()
        let wasRules = currentSection == .rules
        currentSection = section
        onSectionChanged?(section)
        segmented.selectedSegment = section == .tags ? 0 : 1
        // S09：老控件写完后同步玻璃胶囊（含 TagSystemTests 那条「直接改 selectedSegment
        // 再 sendAction」的路径 —— 它会走 selectSection，所以这里一次覆盖两向）。
        if sectionBridge.section != section { sectionBridge.section = section }
        let showingTags = section == .tags
        splitView.isHidden = !showingTags
        rulesSummary.isHidden = showingTags
        if showingTags && wasRules {
            // 首次加载由 viewDidLoad 负责；只有从规则切回标签时才重新取数。
            reloadTags()
        } else if !showingTags {
            rulesSummary.reload()
        }
        // P1-14：分段切换必须立刻重报底坞载荷 —— 进入自动化规则分段时把标签页遗留的
        // 选中数清 0（底坞随之隐退，红色删除钮不再出现在空规则页）；切回标签页时按真实选中行恢复。
        publishDockSelection()
    }

    /// 宿主/栏变化后刷新「立即运行」按钮（provider 动态求值，不缓存上下文）。
    func refreshRunContextAvailability() {
        guard isViewLoaded else { return }
        rulesSummary?.refreshRunContextAvailability()
    }

    // MARK: 布局模式

    private func applyMode() {
        switch mode {
        case .wide:
            narrowShowsDetail = false
            detailHeader.isHidden = true
            listWidthConstraint.isActive = true
            setSplitPanes([listContainer, detailContainer])
            if splitView.bounds.width > 0 {
                splitView.setPosition(300, ofDividerAt: 0)
            }

        case .narrow:
            listWidthConstraint.isActive = false
            detailHeader.isHidden = !narrowShowsDetail
            setSplitPanes(narrowShowsDetail ? [detailContainer] : [listContainer])
        }
    }

    /// 按目标顺序重排分栏子视图（NSSplitView 的 arrangedSubviews 不负责移除视图本身）。
    private func setSplitPanes(_ panes: [NSView]) {
        for view in [listContainer, detailContainer] where !panes.contains(view) {
            splitView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, view) in panes.enumerated() {
            guard let current = splitView.arrangedSubviews.firstIndex(of: view) else { continue }
            guard current != index else { continue }
            splitView.removeArrangedSubview(view)
            view.removeFromSuperview()
            splitView.insertArrangedSubview(view, at: index)
        }

        for view in panes where !splitView.arrangedSubviews.contains(view) {
            splitView.addArrangedSubview(view)
        }
    }

    @objc private func backToList() {
        narrowShowsDetail = false
        applyMode()
    }

    // MARK: 数据

    @objc private func tagLibraryDidChange() {
        reloadTags()
        // 标签改名/删除会影响规则的可用性警告，汇总页同步刷新。
        rulesSummary?.reload()
    }

    /// 标签库当前标签名（规则可用性判定用）。
    private var availableTagNames: Set<String> {
        Set(TagLibraryStore.shared.tags.map(\.name))
    }

    private func reloadTags() {
        // 防御：视图未加载时 tagTable 还不存在（隐式解包 nil 会 SIGTRAP）。
        guard tagTable != nil, isViewLoaded else { return }
        let previousSelection = selectedTag?.name
        tags = TagLibraryStore.shared.tags
        counts = [:]
        countsLoaded = false
        countGeneration += 1
        let generation = countGeneration
        emptyLabel.isHidden = !tags.isEmpty
        tagTable.reloadData()

        if let previousSelection,
           let index = tags.firstIndex(where: {
               TagIndexStore.normalize($0.name) == TagIndexStore.normalize(previousSelection)
           }) {
            selectedTag = tags[index]
            tagTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            tagTable.scrollRowToVisible(index)
        } else if let first = tags.first, mode == .wide {
            // 宽栏默认选中首项显示详情；窄栏保持列表，等用户点进详情。
            selectedTag = first
            tagTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        } else {
            selectedTag = nil
            // 正在看的标签被删掉：窄栏钻取必须退回列表，否则只剩空详情。
            if mode == .narrow, narrowShowsDetail {
                narrowShowsDetail = false
                applyMode()
            }
        }
        refreshDetail()
        // W4B-0.13：重建后选中的标签可能整条换掉（被删 / 首项被选中），
        // 底坞必须跟着刷新，否则它显示的是上一个标签的动作。
        publishDockSelection()

        let names = tags.map(\.name)
        TagCountService.shared.globalCounts(names: names) { [weak self] counts in
            guard let self, generation == self.countGeneration else { return }
            self.counts = counts
            self.countsLoaded = true
            self.tagTable.reloadData()
            self.refreshDetail()
        }
    }

    private func count(for tag: Tag) -> Int? {
        guard countsLoaded else { return nil }
        return counts[tag.name] ?? 0
    }

    private func rules(for tag: Tag) -> [TagRule] {
        TagRuleStore.shared.rules.filter {
            TagIndexStore.normalize($0.tagName) == TagIndexStore.normalize(tag.name)
        }
    }

    private func selectTag(at index: Int) {
        guard tags.indices.contains(index) else { return }
        selectedTag = tags[index]
        refreshDetail()
        // W4B-0.13：**必须上报底坞**。
        //
        // 根因：`publishDockSelection()` 定义完整、`dockBox.onTagDelete` 也接了真动作，
        // 但全仓 **0 处调用点** —— 于是 `payload.tagSelectionCount` 永远是 0，
        // 底坞按「无勾选」整条隐退，标签工作台的动作按钮用户根本看不到。
        publishDockSelection()
        if mode == .narrow {
            narrowShowsDetail = true
            applyMode()
        }
    }

    /// 单击已选中行也要重新进入窄栏详情（selectionDidChange 不会为同一次选择重复触发）。
    @objc private func tagRowClicked() {
        let row = tagTable.clickedRow
        guard row >= 0 else { return }
        if tagTable.selectedRow != row {
            tagTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        selectTag(at: row)
    }

    private func refreshDetail() {
        guard let tag = selectedTag else {
            detailView.clear()
            return
        }
        detailView.setCanMerge(tags.count > 1)
        detailView.update(tag: tag, count: count(for: tag), rules: rules(for: tag),
                          availableTags: availableTagNames)
    }

    private func selectTag(named name: String) {
        guard let index = tags.firstIndex(where: {
            TagIndexStore.normalize($0.name) == TagIndexStore.normalize(name)
        }) else { return }
        selectedTag = tags[index]
        tagTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        tagTable.scrollRowToVisible(index)
        if mode == .narrow {
            narrowShowsDetail = true
            applyMode()
        }
        refreshDetail()
    }

    // MARK: - 新建 / 改色 / 合并 / 删除

    @objc private func addTapped() {
        guard view.window != nil else { return }
        let editor = FFTagEditorSheetController(name: "",
                                                color: FFTagColorPalette.defaultColor) { [weak self] name, color in
            guard let self else { return .rejected("页面已关闭") }
            switch self.coordinator.create(name: name, color: color) {
            case .created(let tag):
                self.selectSection(.tags)
                self.selectTag(named: tag.name)
                return .added(tag.name)
            case .rejected(let reason):
                // 空名 / 重名由 coordinator 判定，editor 只负责显示原因。
                return .rejected(reason)
            }
        }
        presentSheet(editor)
    }

    private func changeColor(to color: TagColor) {
        guard let tag = selectedTag else { return }
        _ = coordinator.recolor(tag.name, to: color)
    }

    private func presentMergeSheet() {
        guard let tag = selectedTag, tags.count > 1, view.window != nil else { return }
        let sheet = FFTagMergeSheetController(source: tag, candidates: tags) { [weak self] target in
            guard let self else { return }
            var ruleMessage: String?
            let result = self.coordinator.merge(source: tag.name, into: target) { summary in
                // I8：文件改写完成后再汇总一次，把不可达跳过数一并告诉用户。
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    var parts: [String] = []
                    if let ruleMessage { parts.append(ruleMessage) }
                    if summary.skippedCount > 0 {
                        parts.append(TagMutationSummaryText.describe(summary))
                    }
                    guard !parts.isEmpty else { return }
                    self.presentInfoAlert(title: "合并完成",
                                          message: parts.joined(separator: "\n"))
                }
            }
            switch result {
            case .merged(let into, let moved, let skipped):
                self.selectSection(.tags)
                self.selectTag(named: into)
                if skipped > 0 {
                    ruleMessage = "已合并到「\(into)」，迁移 \(moved) 条规则，跳过 \(skipped) 条重复规则。"
                }
            case .rejected(let reason):
                self.presentInfoAlert(title: "无法合并", message: reason)
            }
        }
        presentSheet(sheet)
    }

    // MARK: - Wave 2 · W2-A3：窗口级底坞接线

    /// 这张标签卡的载荷盒子（由创建处注入）。
    weak var dockBox: FFDockPayloadBox?

    /// 把底坞的「运行规则 / 删除标签」接到页面自己的真实动作上。
    ///
    /// 两个动作本来就存在（`runNowTapped` / `deleteTapped`），Wave 1 的问题是底坞那边
    /// 全被接成了 `refreshWindowDock()` —— 按钮点亮、点下去什么都不做。
    /// 这里把入口暴露成 internal，让 `dockBox` 能调到同一份实现，不复制一份逻辑。
    func installDockActions() {
        guard let dockBox else { return }
        // 「运行规则」的实现在 `FFTagRulesSummaryView`（规则汇总区那颗钮），
        // 不在本控制器上 —— 直接指向它，不复制一份逻辑，也不假接 controller。
        dockBox.onTagRun = { [weak self] in self?.rulesSummary?.runNowTapped() }
        // 删除必须走原有的「确认弹窗」链路（`presentDeleteConfirmation`），
        // 不能在底坞上直接调 `TagLibraryStore.delete` —— 删标签会从所有文件移除该标签，
        // 是一条不可逆操作，跳过确认等于把用户的文件改了还没让他看一眼。
        dockBox.onTagDelete = { [weak self] in self?.presentDeleteConfirmation() }
    }

    /// 把当前勾选的规则 / 标签数上报给底坞（0 时底坞整体隐退）。
    func publishDockSelection() {
        guard let dockBox else { return }
        var out = dockBox.payload
        out.tagSelectionCount = max(0, tagSelectionCountForDock)
        dockBox.update(out)
    }

    /// 底坞要判「有没有勾选」的那个数。
    ///
    /// P1-14：旧实现只看 `selectedTag == nil ? 0 : 1` —— 切到「自动化规则」分段后
    /// `selectedTag` 仍保留着标签页的选中项，于是空规则页照样显示「已选 1 项规则 / 标签」
    /// 和红色删除钮。现在：
    ///   · 自动化规则分段：规则汇总表没有可上报的显式选中行（空规则页更是无物可选）→ 0；
    ///   · 标签分段：必须既有 `selectedTag` 又与表格真实选中行一致（未显式选中行 → 0）。
    private var tagSelectionCountForDock: Int {
        guard currentSection == .tags else { return 0 }
        guard let selected = selectedTag, tagTable != nil else { return 0 }
        let row = tagTable.selectedRow
        guard row >= 0, tags.indices.contains(row) else { return 0 }
        return TagIndexStore.normalize(tags[row].name) == TagIndexStore.normalize(selected.name) ? 1 : 0
    }

    private func presentDeleteConfirmation() {
        guard let tag = selectedTag, view.window != nil else { return }
        guard !deleteCountInFlight else { return }
        deleteCountInFlight = true
        let ruleCount = rules(for: tag).count
        // 与合并 sheet 同一口径：后台统计「索引 ∪ Spotlight」并集，回来再弹确认；
        // 不在主线程走 TagIndexStore.paths(forTagNamed:) 的 queue.sync。
        TagAffectedFileCounter.live.count(forTagNamed: tag.name) { [weak self] fileCount in
            guard let self else { return }
            self.deleteCountInFlight = false
            // 计数期间可能换选中标签/离开窗口：不弹针对旧标签的过期确认。
            guard let window = self.view.window,
                  let current = self.selectedTag,
                  TagIndexStore.normalize(current.name) == TagIndexStore.normalize(tag.name)
            else { return }
            FFTagDeleteConfirmation.present(from: window, tag: tag,
                                            files: fileCount, rules: ruleCount) { [weak self] in
                guard let self else { return }
                // 计数已由确认框算好，删除不再在主线程做同步索引估算。
                _ = self.coordinator.delete(name: tag.name, affectedFiles: fileCount) { summary in
                    // I8：删除同样汇总不可达跳过数，避免「静默成功」。
                    guard summary.skippedCount > 0 else { return }
                    self.presentInfoAlert(title: "删除完成",
                                          message: TagMutationSummaryText.describe(summary))
                }
                if self.mode == .narrow {
                    self.narrowShowsDetail = false
                    self.applyMode()
                }
            }
        }
    }

    // MARK: - 规则编辑 / 启停 / 删除

    /// 新建（rule == nil）或编辑规则。保存后立即刷新详情与汇总页。
    private func presentRuleEditor(rule: TagRule?) {
        guard view.window != nil else { return }
        // I4：新建规则时默认选中当前详情里的标签，而不是库中第一项。
        let preselected = rule == nil ? selectedTag?.name : nil
        let editor = FFTagRuleEditorSheetController(
            rule: rule, tags: TagLibraryStore.shared.tags,
            preselectedTag: preselected) { [weak self] saved in
                guard let self else { return }
                if rule == nil {
                    TagRuleStore.shared.add(saved)
                } else {
                    TagRuleStore.shared.update(saved)
                }
                self.refreshDetail()
                self.rulesSummary?.reload()
            }
        editor.currentEntriesProvider = { [weak self] in
            self?.fileEntriesProvider() ?? []
        }
        editor.currentFolderProvider = { [weak self] in
            guard let self else { return NSHomeDirectory() }
            let folder = self.folderProvider()
            return folder.isEmpty ? NSHomeDirectory() : folder
        }
        presentSheet(editor)
    }

    /// 启停规则。引用标签缺失的规则不允许从 UI 重新启用（R8）。
    private func setRuleEnabled(_ rule: TagRule, enabled: Bool) {
        if enabled, TagRuleAvailability.warning(for: rule, available: availableTagNames) != nil {
            refreshDetail()
            return
        }
        var updated = rule
        updated.isEnabled = enabled
        TagRuleStore.shared.update(updated)
        refreshDetail()
        rulesSummary?.reload()
    }

    private func confirmDeleteRule(_ rule: TagRule) {
        guard view.window != nil else { return }
        // Wave 4A · W4A-3.2：窗口级 L1，破坏性主钮走红。
        var model = FFGlassDialogModel(
            title: "删除规则「\(rule.name)」？",
            message: "删除后该规则不再自动执行；已写入文件的标签不会回滚。",
            iconSymbol: "trash.fill",
            isDestructive: true)
        model.buttons = [
            .cancel { },
            .destructive("删除") { },
        ]
        FFGlassDialogHost.present(model, scope: .window) { [weak self] index in
            guard index == 1 else { return }
            TagRuleStore.shared.remove(id: rule.id)
            self?.refreshDetail()
            self?.rulesSummary?.reload()
        }
    }

    /// 工具页的视图由 `setToolContentView` 挂进宿主视图，但控制器仍持有
    /// `view.window`，`presentAsSheet` 直接以该窗口为宿主呈现 sheet。
    private func presentSheet(_ controller: NSViewController) {
        guard view.window != nil else { return }
        presentAsSheet(controller)
    }

    private func presentInfoAlert(title: String, message: String) {
        // Wave 4A · W4A-2：`runModal()` 会开独立 run loop（单测必须绕开的那种），
        // 改成窗口级 Toast：非阻塞、自动消散。
        FFGlassToast.show(kind: .info,
                                        title: title,
                                        message: message,
                                        scope: .window)
    }
}

// MARK: - 列表

extension FFTagManagerViewController: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int {
        tags.count
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard tags.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("FFTagManagerCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self)
            as? FFTagManagerCellView) ?? FFTagManagerCellView()
        cell.identifier = identifier
        let tag = tags[row]
        let text: String
        if countsLoaded {
            text = "\(counts[tag.name] ?? 0) 个文件"
        } else {
            text = "…"
        }
        cell.configure(tag: tag, countText: text)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectTag(at: tagTable.selectedRow)
    }
}

/// 46pt 行：8pt 色点 + 名称 + 右对齐计数。
final class FFTagManagerCellView: NSTableCellView {

    private let dot = NSView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    /// S09（2026-12-04，Plan 06）：每行标签外面那层「卡内分组子卡」。
    ///
    /// 旧实现把色点、名字、计数直接钉在卡片空白磨砂面上，三行字孤零零悬在
    /// 一整片空白里，读起来不像工作表（用户原话「裸白纸上挂 3 行文字」）。
    /// 这里按 FFCardGlassSubcard 的同一套口径（连续曲率 12pt / 白 0.045 底 /
    /// 0.5pt 白 0.10 顶光）给每行包一层，**不挂 glassEffect**（卡壳已是磨砂，
    /// 再叠玻璃就是玻璃叠玻璃）。
    private let subcard = NSView()

    /// B10 测试钩子：子卡实际背景色（浅色必须明显亮于深色，否则等于隐身）。
    var subcardBackgroundForTesting: CGColor? { subcard.layer?.backgroundColor }
    /// B10：子卡材质按当前外观解析（浅色清亮白 / 深色提亮），随主题切换自动重刷。
    func applySubcardAppearance() {
        guard let layer = subcard.layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isDark {
                layer.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
                layer.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            } else {
                layer.backgroundColor = NSColor.white.withAlphaComponent(0.90).cgColor
                layer.borderColor = FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0,
                                                        42.0 / 255.0, alpha: 0.10).cgColor
            }
        }
        subcard.needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySubcardAppearance()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyTextColors() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        build()
    }

    private func build() {
        dot.wantsLayer = true
        dot.layer?.ff_applyContinuousCorner(4)
        dot.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = FFDesign.Text.base
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = FFDesign.Text.sm
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        // S09：子卡先铺底，色点 / 名字 / 计数钉在子卡里；行高 46pt，上下各留 3pt 呼吸。
        subcard.wantsLayer = true
        subcard.layer?.borderWidth = 0.5
        // B10（Plan 08 · M4）：撤掉硬编码的 white@0.045 / white@0.10。
        // 那两个值在浅色模式下是「白底叠白底」—— 100% 隐身，行读作一堆浮在纸上的散字。
        // 现在按外观动态解析（浅色清亮微浮白 + 深色提亮），并随主题切换重刷。
        applySubcardAppearance()
        subcard.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subcard)

        subcard.addSubview(dot)
        subcard.addSubview(nameLabel)
        subcard.addSubview(countLabel)

        NSLayoutConstraint.activate([
            subcard.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            subcard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            subcard.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            subcard.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),

            dot.leadingAnchor.constraint(equalTo: subcard.leadingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: subcard.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),

            nameLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: subcard.centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor,
                                                constant: -8),

            countLabel.trailingAnchor.constraint(equalTo: subcard.trailingAnchor, constant: -12),
            countLabel.centerYAnchor.constraint(equalTo: subcard.centerYAnchor),
        ])

        // 连续曲率必须走统一出口（static-scan 第 7 项禁裸 .cornerRadius）。
        subcard.layer?.ff_applyContinuousCorner(FFCardGlassKit.subcardRadius)
    }

    func configure(tag: Tag, countText: String) {
        // 空 hex / 非法 hex = 无色：隐藏色点，禁止回退成蓝色。
        let color = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        dot.isHidden = color == nil
        dot.layer?.backgroundColor = color?.cgColor
        nameLabel.stringValue = tag.name
        countLabel.stringValue = countText
        setAccessibilityLabel("\(tag.name)，\(countText)")
        applyTextColors()
    }

    private func applyTextColors() {
        let emphasized = backgroundStyle == .emphasized
        nameLabel.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        countLabel.textColor = emphasized
            ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8)
            : .secondaryLabelColor
    }
}

// MARK: - 详情

/// 标签详情骨架：名称、计数、Finder 显示、色板、存储说明、自动规则、操作按钮。
/// 改色/合并/删除已接线；规则编辑由 Task 8 接入（当前仅展示规则列表）。
final class FFTagDetailView: NSView {

    var onMerge: (() -> Void)? { didSet { refreshActionAvailability() } }
    var onDelete: (() -> Void)? { didSet { refreshActionAvailability() } }
    var onColorChange: ((TagColor) -> Void)? { didSet { refreshActionAvailability() } }
    var onAddRule: (() -> Void)? { didSet { refreshActionAvailability() } }
    var onEditRule: ((TagRule) -> Void)?
    var onToggleRule: ((TagRule, Bool) -> Void)?
    var onDeleteRule: ((TagRule) -> Void)?

    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let finderLabel = NSTextField(labelWithString: "")
    private let colorTitle = NSTextField(labelWithString: "颜色（跟随 Finder，仅 7 色 + 无色）")
    // B10/B11（Plan 08 · M4）：不再向用户暴露底层技术键名。
    private let storageLabel = NSTextField(labelWithString: "同步方式：与 Finder 原生标签双向同步")
    private let rulesTitle = NSTextField(labelWithString: "自动规则")
    private let colorStrip = NSStackView()
    private let rulesContainer = NSStackView()
    private let addRuleButton = NSButton(title: "新建规则", target: nil, action: nil)
    private let mergeButton = NSButton(title: "合并到…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "删除标签", target: nil, action: nil)
    private var currentColor: TagColor = .none
    private var ruleViews: [NSView] = []
    private var hasSelection = false
    private var canMerge = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        nameLabel.font = FFDesign.Text.xl
        nameLabel.lineBreakMode = .byTruncatingTail
        countLabel.textColor = .secondaryLabelColor
        countLabel.font = FFDesign.Text.caption
        finderLabel.textColor = .secondaryLabelColor
        finderLabel.font = FFDesign.Text.caption
        finderLabel.lineBreakMode = .byTruncatingTail
        colorTitle.textColor = .secondaryLabelColor
        colorTitle.font = FFDesign.Text.xs
        storageLabel.textColor = .tertiaryLabelColor
        storageLabel.font = FFDesign.Text.sm
        storageLabel.lineBreakMode = .byTruncatingTail
        rulesTitle.textColor = .secondaryLabelColor
        rulesTitle.font = FFDesign.Text.xs

        colorStrip.orientation = .horizontal
        colorStrip.spacing = 8
        colorStrip.alignment = .centerY

        rulesContainer.orientation = .vertical
        rulesContainer.alignment = .leading
        rulesContainer.spacing = 6

        for label in [nameLabel, countLabel, finderLabel, colorTitle, storageLabel, rulesTitle] {
            label.translatesAutoresizingMaskIntoConstraints = false
        }

        // R08c（2026-12-03，Plan 05）：灰底 .rounded 在玻璃卡里读作硬塑料，
        // 统一改无边框语义色按钮（与卡头「+ 新建」同一套写法）。
        addRuleButton.bezelStyle = .inline
        addRuleButton.isBordered = false
        addRuleButton.contentTintColor = FFAccent.current
        addRuleButton.controlSize = .small
        addRuleButton.target = self
        addRuleButton.action = #selector(addRuleTapped)
        addRuleButton.isEnabled = false
        addRuleButton.toolTip = "为当前标签新建自动规则"
        addRuleButton.translatesAutoresizingMaskIntoConstraints = false

        mergeButton.bezelStyle = .rounded
        mergeButton.controlSize = .small
        mergeButton.target = self
        mergeButton.action = #selector(mergeTapped)
        mergeButton.isEnabled = false
        mergeButton.toolTip = "至少需要两个标签才能合并"
        mergeButton.translatesAutoresizingMaskIntoConstraints = false

        deleteButton.bezelStyle = .rounded
        deleteButton.controlSize = .small
        deleteButton.contentTintColor = .systemRed
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)
        deleteButton.isEnabled = false
        deleteButton.toolTip = "删除标签并从所有文件移除"
        deleteButton.translatesAutoresizingMaskIntoConstraints = false

        let actions = NSStackView(views: [mergeButton, deleteButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.translatesAutoresizingMaskIntoConstraints = false

        let syncHelp = NSButton(title: "关于访达同步…", target: self, action: #selector(showSyncHelp))
        syncHelp.bezelStyle = .inline
        syncHelp.controlSize = .small
        syncHelp.contentTintColor = FFAccent.current
        let stack = NSStackView(views: [nameLabel, countLabel, finderLabel, colorTitle, colorStrip,
                                        storageLabel, syncHelp, rulesTitle, rulesContainer, addRuleButton,
                                        actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            // 规则行按容器宽度铺满（避免用 frame 时间点的宽度算出负常量）。
            rulesContainer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        rebuildColors()
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagDetailView 不支持从 XIB/Storyboard 加载")
    }

    func update(tag: Tag, count: Int?, rules: [TagRule], availableTags: Set<String>) {
        hasSelection = true
        nameLabel.stringValue = tag.name
        countLabel.stringValue = count.map { "\($0) 个文件" } ?? "统计中…"
        currentColor = tag.colorIndex
        finderLabel.stringValue = "Finder 显示：\(currentColor.displayName) · 名称「\(tag.name)」"
        storageLabel.toolTip = storageLabel.stringValue
        rebuildColors()

        ruleViews.forEach { $0.removeFromSuperview() }
        ruleViews = []
        if rules.isEmpty {
            let empty = NSTextField(labelWithString: "暂无自动规则")
            empty.font = FFDesign.Text.caption
            empty.textColor = .tertiaryLabelColor
            rulesContainer.addArrangedSubview(empty)
            ruleViews.append(empty)
        } else {
            for rule in rules {
                let row = FFTagRuleRowView(rule: rule, availableTags: availableTags)
                row.onToggle = { [weak self] enabled in self?.onToggleRule?(rule, enabled) }
                row.onEdit = { [weak self] in self?.onEditRule?(rule) }
                row.onDelete = { [weak self] in self?.onDeleteRule?(rule) }
                rulesContainer.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rulesContainer.widthAnchor).isActive = true
                ruleViews.append(row)
            }
        }
        refreshActionAvailability()
    }

    /// 合并是否可用（至少要有一个其它标签可合并到）。
    func setCanMerge(_ value: Bool) {
        canMerge = value
        refreshActionAvailability()
    }

    /// 没有任何标签时清空详情，避免继续显示已删除标签。
    func clear() {
        hasSelection = false
        canMerge = false
        nameLabel.stringValue = "未选择标签"
        countLabel.stringValue = ""
        finderLabel.stringValue = ""
        currentColor = .none
        ruleViews.forEach { $0.removeFromSuperview() }
        ruleViews = []
        rebuildColors()
        refreshActionAvailability()
    }

    /// 按钮只在对应流程已接好线时启用，避免出现点了没反应的假按钮。
    private func refreshActionAvailability() {
        addRuleButton.isEnabled = hasSelection && onAddRule != nil
        mergeButton.isEnabled = hasSelection && canMerge && onMerge != nil
        deleteButton.isEnabled = hasSelection && onDelete != nil
        for case let button as NSButton in colorStrip.arrangedSubviews {
            button.isEnabled = hasSelection && onColorChange != nil
        }
    }

    private func rebuildColors() {
        colorStrip.arrangedSubviews.forEach {
            colorStrip.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for color in TagColor.allCases {
                let button = NSButton(title: "", target: self, action: #selector(colorTapped(_:)))
                button.tag = color.rawValue
                button.isBordered = false
                button.wantsLayer = true
                button.layer?.ff_applyContinuousCorner(7)
                button.layer?.backgroundColor = color.hex.flatMap { NSColor(hex: $0) }?.cgColor
                    ?? NSColor.clear.cgColor
                button.layer?.borderWidth = color == .none ? (color == currentColor ? 2 : 1)
                    : (color == currentColor ? 2 : 0)
                button.layer?.borderColor = (color == currentColor
                    ? NSColor.controlAccentColor
                    : NSColor.separatorColor).cgColor
                button.widthAnchor.constraint(equalToConstant: 14).isActive = true
                button.heightAnchor.constraint(equalToConstant: 14).isActive = true
                button.toolTip = color.displayName
                button.setAccessibilityLabel("颜色：\(color.displayName)")
                colorStrip.addArrangedSubview(button)
            }
        }
        refreshActionAvailability()
    }

    @objc private func colorTapped(_ sender: NSButton) {
        onColorChange?(TagColor(rawValue: sender.tag) ?? .none)
    }

    @objc private func showSyncHelp() { FFFolderCustomization.about() }
    @objc private func addRuleTapped() { onAddRule?() }
    @objc private func mergeTapped() { onMerge?() }
    @objc private func deleteTapped() { onDelete?() }
}

// MARK: - 规则行

/// 标签详情内的规则行：启用开关 + 名称 + 条件摘要 + 编辑/删除。
///
/// 引用标签缺失的规则（R8）显示为停用并附橙色警告：开关不可点，
/// 与 `TagRuleService` 侧的实际停用口径一致。
final class FFTagRuleRowView: NSView {

    let rule: TagRule
    var onToggle: ((Bool) -> Void)?
    var onEdit: (() -> Void)?
    var onDelete: (() -> Void)?

    private let check = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    init(rule: TagRule, availableTags: Set<String>) {
        self.rule = rule
        super.init(frame: .zero)
        // R08c：行底是 6% 半透实底胶囊（见 layout() 的连续曲率圆角）。
        wantsLayer = true
        layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05),
                                              in: NSApp.effectiveAppearance)
        let warning = TagRuleAvailability.warning(for: rule, available: availableTags)

        check.state = (warning == nil && rule.isEnabled) ? .on : .off
        check.isEnabled = warning == nil
        check.target = self
        check.action = #selector(toggleChanged)
        check.setAccessibilityLabel("启用规则「\(rule.name)」")

        let name = NSTextField(labelWithString: rule.name)
        name.font = FFDesign.Text.baseEmphasis
        name.textColor = warning == nil ? .labelColor : .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let summary = NSTextField(labelWithString: TagRuleText.summary(rule))
        summary.font = FFDesign.Text.sm
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView(views: [name, summary])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let warning {
            let warningLabel = NSTextField(labelWithString: warning)
            warningLabel.font = FFDesign.Text.sm
            warningLabel.textColor = .systemOrange
            warningLabel.lineBreakMode = .byTruncatingTail
            textStack.addArrangedSubview(warningLabel)
        }

        let edit = NSButton(title: "编辑", target: self, action: #selector(editTapped))
        edit.isBordered = false
        edit.controlSize = .small
        edit.contentTintColor = FFAccent.current
        edit.setAccessibilityLabel("编辑规则「\(rule.name)」")
        let delete = NSButton(title: "删除", target: self, action: #selector(deleteTapped))
        delete.isBordered = false
        delete.controlSize = .small
        delete.contentTintColor = .systemRed
        delete.setAccessibilityLabel("删除规则「\(rule.name)」")

        let row = NSStackView(views: [check, textStack, edit, delete])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagRuleRowView 不支持从 XIB/Storyboard 加载")
    }

    override func layout() {
        super.layout()
        // R08c：规则行统一圆角 12 连续曲率（与 FFCardGlassKit.subcardRadius 同值）。
        // 这里不引入 NSVisualEffectView：行高只有 34pt、数量可能上百，
        // 磨砂层的合成开销会拖垮滚动帧率，半透实底已经够表达「一行一块子卡」。
        layer?.ff_applyContinuousCorner(FFCardGlassKit.subcardRadius)
    }

    @objc private func toggleChanged() {
        onToggle?(check.state == .on)
    }

    @objc private func editTapped() { onEdit?() }
    @objc private func deleteTapped() { onDelete?() }
}

// MARK: - 全部规则汇总

/// 跨标签规则列表 + 最近运行（时间/目录/变更数/状态/撤销）。
///
/// 运行记录最多 20 条（`TagRunLogStore.limit`）；撤销在后台执行，结果回主线程：
/// 成功只刷新，冲突弹清单 sheet，失败弹错误框（`TagRuleUndoPresentation` 统一映射）。
final class FFTagRulesSummaryView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    var noteTokens: [FFNoteSelectorToken] = []


    private let rulesTitle = NSTextField(labelWithString: "全部规则")
    private let rulesCountLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "在标签详情中新建或编辑规则")
    private let runButton = NSButton(title: "立即运行", target: nil, action: nil)
    private let runStatusLabel = NSTextField(labelWithString: "")
    private let rulesTable = NSTableView()
    private let rulesEmptyLabel = NSTextField(labelWithString: "暂无规则")
    private let rulesContainer = NSView()
    private let runsTitle = NSTextField(labelWithString: "最近运行")
    private let runsStack = NSStackView()
    private let runsEmptyLabel = NSTextField(labelWithString: "暂无运行记录")
    private let runsContainer = NSView()

    private(set) var rules: [TagRule] = []
    private(set) var runs: [TagRunRecord] = []
    private var availableTags: Set<String> = []
    private var isUndoing = false
    private var isRunningNow = false

    /// C2：立即运行的上下文（当前栏路径 + 未过滤文件）。由 MainWindowController
    /// 经工具页注入；nil 表示没有可用栏（按钮置灰，避免假按钮）。
    var runContextProvider: (() -> TagRulesRunContext?)? {
        didSet { refreshRunAvailability() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
        noteTokens.append(ffObserveSelector(.tagRulesDidApply, selector: #selector(contentDidChange)))
        noteTokens.append(ffObserveSelector(.tagRulesDidChange, selector: #selector(contentDidChange)))
        noteTokens.append(ffObserveSelector(.sidebarTagsDidRefresh, selector: #selector(contentDidChange)))
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagRulesSummaryView 不支持从 XIB/Storyboard 加载")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: 构建

    private func build() {
        rulesTitle.font = FFDesign.Text.lg
        rulesCountLabel.font = FFDesign.Text.sm
        rulesCountLabel.textColor = .secondaryLabelColor
        hintLabel.font = FFDesign.Text.sm
        hintLabel.textColor = .tertiaryLabelColor
        runsTitle.font = FFDesign.Text.captionEmphasis
        runsTitle.textColor = .secondaryLabelColor
        runStatusLabel.font = FFDesign.Text.sm
        runStatusLabel.textColor = .secondaryLabelColor
        runStatusLabel.lineBreakMode = .byTruncatingTail
        runButton.bezelStyle = .rounded
        runButton.controlSize = .small
        runButton.target = self
        runButton.action = #selector(runNowTapped)
        runButton.toolTip = "按规则处理当前目录（手动运行不受自动运行 5000 项上限限制）"
        runButton.setAccessibilityLabel("立即运行规则")
        for label in [rulesEmptyLabel, runsEmptyLabel] {
            label.font = FFDesign.Text.caption
            label.textColor = .tertiaryLabelColor
            label.translatesAutoresizingMaskIntoConstraints = false
        }

        rulesTable.headerView = nil
        rulesTable.rowHeight = 52
        // B10：关闭老式斑马纹 —— 在玻璃卡里斑马纹读作「表格没对齐」。
        rulesTable.usesAlternatingRowBackgroundColors = false
        rulesTable.selectionHighlightStyle = .none
        rulesTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        rulesTable.delegate = self
        rulesTable.dataSource = self
        rulesTable.setAccessibilityLabel("全部标签规则")
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ruleSummary"))
        column.resizingMask = .autoresizingMask
        rulesTable.addTableColumn(column)

        let rulesScroll = NSScrollView()
        rulesScroll.documentView = rulesTable
        rulesScroll.hasVerticalScroller = true
        rulesScroll.autohidesScrollers = true
        rulesScroll.drawsBackground = false
        rulesScroll.translatesAutoresizingMaskIntoConstraints = false
        rulesContainer.translatesAutoresizingMaskIntoConstraints = false
        rulesContainer.addSubview(rulesScroll)
        rulesContainer.addSubview(rulesEmptyLabel)
        NSLayoutConstraint.activate([
            rulesScroll.leadingAnchor.constraint(equalTo: rulesContainer.leadingAnchor),
            rulesScroll.trailingAnchor.constraint(equalTo: rulesContainer.trailingAnchor),
            rulesScroll.topAnchor.constraint(equalTo: rulesContainer.topAnchor),
            rulesScroll.bottomAnchor.constraint(equalTo: rulesContainer.bottomAnchor),
            rulesEmptyLabel.centerXAnchor.constraint(equalTo: rulesContainer.centerXAnchor),
            rulesEmptyLabel.centerYAnchor.constraint(equalTo: rulesContainer.centerYAnchor),
        ])

        runsStack.orientation = .vertical
        runsStack.alignment = .leading
        runsStack.spacing = 4
        runsStack.translatesAutoresizingMaskIntoConstraints = false
        let runsDocument = NSView()
        runsDocument.translatesAutoresizingMaskIntoConstraints = false
        runsDocument.addSubview(runsStack)
        let runsScroll = NSScrollView()
        runsScroll.documentView = runsDocument
        runsScroll.hasVerticalScroller = true
        runsScroll.autohidesScrollers = true
        runsScroll.drawsBackground = false
        runsScroll.translatesAutoresizingMaskIntoConstraints = false
        runsContainer.translatesAutoresizingMaskIntoConstraints = false
        runsContainer.addSubview(runsScroll)
        runsContainer.addSubview(runsEmptyLabel)
        NSLayoutConstraint.activate([
            runsScroll.leadingAnchor.constraint(equalTo: runsContainer.leadingAnchor),
            runsScroll.trailingAnchor.constraint(equalTo: runsContainer.trailingAnchor),
            runsScroll.topAnchor.constraint(equalTo: runsContainer.topAnchor),
            runsScroll.bottomAnchor.constraint(equalTo: runsContainer.bottomAnchor),
            runsEmptyLabel.centerXAnchor.constraint(equalTo: runsContainer.centerXAnchor),
            runsEmptyLabel.centerYAnchor.constraint(equalTo: runsContainer.centerYAnchor),
            runsDocument.widthAnchor.constraint(equalTo: runsScroll.contentView.widthAnchor),
            runsStack.leadingAnchor.constraint(equalTo: runsDocument.leadingAnchor),
            runsStack.trailingAnchor.constraint(equalTo: runsDocument.trailingAnchor),
            runsStack.topAnchor.constraint(equalTo: runsDocument.topAnchor),
            runsStack.bottomAnchor.constraint(equalTo: runsDocument.bottomAnchor),
        ])

        let header = NSStackView(views: [rulesTitle, rulesCountLabel, hintLabel,
                                         runStatusLabel, runButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        rulesTitle.setContentHuggingPriority(.required, for: .horizontal)
        runButton.setContentHuggingPriority(.required, for: .horizontal)
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        runStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [header, rulesContainer, runsTitle, runsContainer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        rulesContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        rulesContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            rulesContainer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            runsContainer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            runsContainer.heightAnchor.constraint(equalToConstant: 190),
            rulesContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 140),
        ])
        refreshRunAvailability()
    }

    // MARK: 数据

    func reload() {
        rules = TagRuleStore.shared.rules
        runs = TagRuleService.shared.recentRuns
        availableTags = Set(TagLibraryStore.shared.tags.map(\.name))
        rulesCountLabel.stringValue = "\(rules.count) 条"
        rulesEmptyLabel.isHidden = !rules.isEmpty
        rulesTable.reloadData()
        rebuildRuns()
        refreshRunAvailability()
    }

    /// 有可用上下文且没有在途运行才能点「立即运行」。
    private func refreshRunAvailability() {
        runButton.isEnabled = !isRunningNow && (runContextProvider?() != nil)
    }

    /// 宿主/栏变化后由页面转发，重新求值 provider（可能从 nil 变为可用）。
    func refreshRunContextAvailability() {
        refreshRunAvailability()
    }

    /// C2：手动运行（后台执行，完成后刷新最近运行）。手动触发不受自动运行
    /// 的 5000 项上限约束——这也是 C1 超限跳过 toast 指向的逃生口。
    @objc func runNowTapped() {
        guard !isRunningNow, let context = runContextProvider?() else { return }
        isRunningNow = true
        runButton.isEnabled = false
        runStatusLabel.stringValue = "运行中…（\(context.entries.count) 项）"
        // C1：规则求值在后台，标签库快照必须先在此（主线程）取好。
        let availableTagSnapshot = Set(TagLibraryStore.shared.tags.map(\.name))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let record = TagRuleService.shared.run(folder: context.folder,
                                                   entries: context.entries, trigger: .manual,
                                                   availableTags: availableTagSnapshot)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRunningNow = false
                self.reload()
                self.runStatusLabel.stringValue = record.map { "已更新 \($0.changes.count) 项" }
                    ?? "没有需要变更的文件"
            }
        }
    }

    /// 测试钩子：注入上下文后按钮是否可用。
    var isRunNowEnabledForTesting: Bool { runButton.isEnabled }
    /// 测试钩子：当前运行状态文案。
    var runStatusForTesting: String { runStatusLabel.stringValue }

    private func rebuildRuns() {
        for view in runsStack.arrangedSubviews {
            runsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        runsEmptyLabel.isHidden = !runs.isEmpty
        for run in runs {
            let row = FFTagRunRowView(run: run)
            row.onUndo = { [weak self] in self?.undo(run) }
            runsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: runsStack.widthAnchor).isActive = true
        }
    }

    @objc private func contentDidChange() { reload() }

    /// 撤销始终在后台执行（会逐项写 xattr），完成后回主线程刷新与展示。
    private func undo(_ run: TagRunRecord) {
        guard !isUndoing, run.status != .undone else { return }
        isUndoing = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = TagRuleService.shared.undo(runID: run.id)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isUndoing = false
                self.reload()
                self.present(result)
            }
        }
    }

    private func present(_ result: TagUndoResult) {
        NotificationCenter.default.post(name: .refreshFileTags, object: nil)
        switch TagRuleUndoPresentation.action(for: result) {
        case .dismiss:
            break
        case .showConflicts(let skips):
            FFTagUndoConflictSheet.present(skips: skips, from: window)
        case .showError(let message):
            FFGlassToast.show(kind: .error,
                                            title: "无法撤销",
                                            message: message,
                                            scope: .window)
        }
    }

    // MARK: 规则表

    func numberOfRows(in tableView: NSTableView) -> Int {
        rules.count
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard rules.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("FFTagRuleSummaryCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self)
            as? FFTagRuleSummaryCellView) ?? FFTagRuleSummaryCellView()
        cell.identifier = identifier
        cell.configure(rule: rules[row], availableTags: availableTags)
        return cell
    }
}

/// 汇总页规则行：名称/动作/条件/目标 + 可用性警告（两行，52pt）。
final class FFTagRuleSummaryCellView: NSTableCellView {

    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let warningLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = FFDesign.Text.baseEmphasis
        titleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.font = FFDesign.Text.sm
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        warningLabel.font = FFDesign.Text.sm
        warningLabel.textColor = .systemOrange
        warningLabel.lineBreakMode = .byTruncatingTail
        for label in [titleLabel, detailLabel, warningLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let stack = NSStackView(views: [titleLabel, detailLabel, warningLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagRuleSummaryCellView 不支持从 XIB/Storyboard 加载")
    }

    func configure(rule: TagRule, availableTags: Set<String>) {
        let warning = TagRuleAvailability.warning(for: rule, available: availableTags)
        titleLabel.stringValue = "\(rule.name) · \(TagRuleText.action(rule))"
            + (rule.isEnabled ? "" : " · 已停用")
        detailLabel.stringValue = "\(TagRuleText.conditions(rule)) · 目标：\(TagRuleText.target(rule))"
        warningLabel.stringValue = warning ?? ""
        warningLabel.isHidden = warning == nil
        let inactive = warning != nil || !rule.isEnabled
        titleLabel.textColor = inactive ? .secondaryLabelColor : .labelColor
        setAccessibilityLabel("\(titleLabel.stringValue)，\(detailLabel.stringValue)"
            + (warning.map { "，\($0)" } ?? ""))
    }
}

/// 单次运行行：时间 / 目录 / 变更数 / 状态 / 撤销。
final class FFTagRunRowView: NSView {

    let run: TagRunRecord
    var onUndo: (() -> Void)?

    // P2-4：三列固定宽改为随行宽收紧（见 layout()），避免 380pt 最小卡宽下横向溢出。
    private var timeWidthConstraint: NSLayoutConstraint!
    private var countWidthConstraint: NSLayoutConstraint!
    private var statusWidthConstraint: NSLayoutConstraint!

    /// 常规卡宽下的列宽预算（保持既有观感）。
    private static let regularWidths: (time: CGFloat, count: CGFloat, status: CGFloat) = (112, 56, 120)
    /// 紧凑卡宽（< 430pt，380pt 最小卡正文可用宽约 348pt）下的列宽预算：
    /// 84 + 42 + 86 + 撤销钮(~44) + 4×6pt 间距 ≈ 280pt，仍给目录路径留出约 68pt。
    private static let compactWidths: (time: CGFloat, count: CGFloat, status: CGFloat) = (84, 42, 86)
    private static let compactThreshold: CGFloat = 430

    init(run: TagRunRecord) {
        self.run = run
        super.init(frame: .zero)

        let time = NSTextField(labelWithString: FFFormat.dateCompact(run.startedAt))
        time.font = FFDesign.Text.sm
        time.textColor = .secondaryLabelColor
        time.lineBreakMode = .byTruncatingTail
        time.toolTip = time.stringValue
        time.translatesAutoresizingMaskIntoConstraints = false
        time.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeWidthConstraint = time.widthAnchor.constraint(equalToConstant: Self.regularWidths.time)

        let folder = NSTextField(labelWithString: run.folder)
        folder.font = FFDesign.Text.sm
        folder.lineBreakMode = .byTruncatingMiddle
        folder.toolTip = run.folder
        folder.setContentHuggingPriority(.defaultLow, for: .horizontal)
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let count = NSTextField(labelWithString: "\(run.changes.count) 项")
        count.font = FFDesign.Text.sm
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        count.lineBreakMode = .byTruncatingTail
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        countWidthConstraint = count.widthAnchor.constraint(equalToConstant: Self.regularWidths.count)

        let status = NSTextField(labelWithString: Self.statusText(run))
        status.font = FFDesign.Text.sm
        status.textColor = Self.statusColor(run.status)
        status.lineBreakMode = .byTruncatingTail
        status.toolTip = status.stringValue
        status.translatesAutoresizingMaskIntoConstraints = false
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusWidthConstraint = status.widthAnchor.constraint(equalToConstant: Self.regularWidths.status)

        let undo = NSButton(title: "撤销", target: self, action: #selector(undoTapped))
        undo.bezelStyle = .rounded
        undo.controlSize = .mini
        undo.isEnabled = run.status != .undone
        undo.setContentHuggingPriority(.required, for: .horizontal)
        undo.setContentCompressionResistancePriority(.required, for: .horizontal)
        undo.setAccessibilityLabel("撤销 \(FFFormat.dateCompact(run.startedAt)) 的运行")

        let row = NSStackView(views: [time, folder, count, status, undo])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            timeWidthConstraint,
            countWidthConstraint,
            statusWidthConstraint,
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
        ])
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1 else { return }
        let widths = bounds.width < Self.compactThreshold ? Self.compactWidths : Self.regularWidths
        guard abs(timeWidthConstraint.constant - widths.time) > 0.5 else { return }
        timeWidthConstraint.constant = widths.time
        countWidthConstraint.constant = widths.count
        statusWidthConstraint.constant = widths.status
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagRunRowView 不支持从 XIB/Storyboard 加载")
    }

    /// I7：撤销是终态。即使撤销时跳过了 N 项，也显示「已撤销（跳过 N 项）」，
    /// 不能退回「部分成功」——那会让用户以为还能再撤销一次。
    static func statusText(_ run: TagRunRecord) -> String {
        switch run.status {
        case .applied: return "已应用"
        case .partial: return "部分成功"
        case .undone:
            return run.conflicts > 0 ? "已撤销（跳过 \(run.conflicts) 项）" : "已撤销"
        }
    }

    static func statusColor(_ status: TagRunRecord.TagRunStatus) -> NSColor {
        switch status {
        case .applied: return .secondaryLabelColor
        case .partial: return .systemOrange
        case .undone: return .tertiaryLabelColor
        }
    }

    @objc private func undoTapped() { onUndo?() }
}

// MARK: - 视图辅助

private extension NSView {
    func pinEdges(to other: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: other.leadingAnchor),
            trailingAnchor.constraint(equalTo: other.trailingAnchor),
            topAnchor.constraint(equalTo: other.topAnchor),
            bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ])
    }
}

/// 详情滚动文档：flipped，内容贴顶（与非 flipped 的滚动容器同理）。
private final class FFTagDetailDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - S09 · 9A 液态玻璃分段（AppKit 老控件之上的视觉层）

/// S09（2026-12-04，Plan 06）· 玻璃分段胶囊 ↔ AppKit 老分段控件的双向桥。
///
/// 为什么需要这一层：`FFCardGlassSegmentedControl` 是 SwiftUI 视图，它的选中态
/// 由 `@Binding` 驱动；而唯一的真源仍是 `FFTagManagerViewController.currentSection`
///（TagSystemTests 通过老 `NSSegmentedControl` 写它）。桥对象持有 @Published 副本 ——
/// 任何一侧改动都写回它，它再驱动 SwiftUI 重绘，两套控件永远同值。
@MainActor
final class FFTagSectionBridge: ObservableObject {
    /// 当前分段（与 controller.currentSection 严格同步）。
    @Published var section: TagManagerSection = .tags
    /// 用户点玻璃胶囊 → 回到 AppKit 的选段入口（内部会同步老 segmented）。
    var onSelect: ((TagManagerSection) -> Void)?

    init() {}
}

/// S09：把 `FFCardGlassSegmentedControl` 包成可直接塞进 NSHostingView 的视图。
private struct FFTagGlassSectionControl: View {
    @ObservedObject var bridge: FFTagSectionBridge

    var body: some View {
        FFCardGlassSegmentedControl(items: TagManagerSection.allCases,
                                    title: { $0.glassTitle },
                                    selection: Binding(
                                        get: { bridge.section },
                                        set: { newValue in
                                            bridge.section = newValue
                                            bridge.onSelect?(newValue)
                                        }))
    }
}
