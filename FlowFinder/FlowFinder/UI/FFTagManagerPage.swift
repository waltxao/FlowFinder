import AppKit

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

// MARK: - 工具页适配器

enum TagManagerSection: Equatable {
    case tags
    case rules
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

    private init() {
        // 用户在页面里切分段后同步 pendingSection，避免重新 attach 时回退到入口分段。
        controller.onSectionChanged = { [weak self] section in
            self?.pendingSection = section
        }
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
    }

    func detach() {
        guard isAttached else { return }
        isAttached = false
        host = nil
        controller.view.removeFromSuperview()
    }
}

// MARK: - 页面

final class FFTagManagerViewController: NSViewController {

    private let segmented = NSSegmentedControl(labels: ["标签", "全部规则"],
                                               trackingMode: .selectOne,
                                               target: nil, action: nil)
    private let addButton = NSButton(title: "+ 新建", target: nil, action: nil)
    private let titleLabel = NSTextField(labelWithString: "标签管理")

    private let bodyContainer = NSView()
    private let splitView = NSSplitView()
    private let listContainer = NSView()
    private let detailContainer = NSView()
    private let detailHeader = NSView()
    private let backButton = NSButton(title: "‹ 标签管理", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "暂无标签")
    private let rulesPlaceholder = NSView()

    private var listWidthConstraint: NSLayoutConstraint!
    private var mode: TagManagerLayoutMode = .wide
    private var narrowShowsDetail = false
    private(set) var currentSection: TagManagerSection = .tags
    /// 分段变化回调：工具页据此同步 `pendingSection`。
    var onSectionChanged: ((TagManagerSection) -> Void)?

    private var tags: [Tag] = []
    private var counts: [String: Int] = [:]
    private var countsLoaded = false
    /// 计数代次：标签库变化后旧回调不得覆盖新结果。
    private var countGeneration = 0
    private var selectedTag: Tag?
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
        buildRulesPlaceholder()
        applyMode()
        reloadTags()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(tagLibraryDidChange),
                                               name: .sidebarTagsDidRefresh,
                                               object: nil)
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
        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addButton.bezelStyle = .rounded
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

        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleLabel)
        header.addSubview(addButton)
        header.addSubview(segmented)
        view.addSubview(header)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 52),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            segmented.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),
            segmented.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            addButton.trailingAnchor.constraint(equalTo: segmented.leadingAnchor, constant: -10),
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
            bodyContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 52),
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
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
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
        backButton.contentTintColor = .controlAccentColor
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

    private func buildRulesPlaceholder() {
        let icon = NSImageView()
        icon.image = FFIcon.template(.tag, size: 22)
        icon.contentTintColor = .tertiaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "全部规则")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .secondaryLabelColor

        let hint = NSTextField(labelWithString: "规则汇总、运行记录与撤销将在后续版本提供")
        hint.font = NSFont.systemFont(ofSize: 12)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .center
        hint.lineBreakMode = .byWordWrapping
        hint.maximumNumberOfLines = 2

        let stack = NSStackView(views: [icon, title, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        rulesPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        rulesPlaceholder.isHidden = true
        rulesPlaceholder.addSubview(stack)
        bodyContainer.addSubview(rulesPlaceholder)
        NSLayoutConstraint.activate([
            rulesPlaceholder.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            rulesPlaceholder.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            rulesPlaceholder.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            rulesPlaceholder.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: rulesPlaceholder.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: rulesPlaceholder.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: rulesPlaceholder.leadingAnchor,
                                           constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: rulesPlaceholder.trailingAnchor,
                                            constant: -24),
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
        let showingTags = section == .tags
        splitView.isHidden = !showingTags
        rulesPlaceholder.isHidden = showingTags
        // 首次加载由 viewDidLoad 负责；只有从规则切回标签时才重新取数。
        if showingTags && wasRules {
            reloadTags()
        }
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
        detailView.update(tag: tag, count: count(for: tag), rules: rules(for: tag))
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
            switch self.coordinator.merge(source: tag.name, into: target) {
            case .merged(let into, let moved, let skipped):
                self.selectSection(.tags)
                self.selectTag(named: into)
                if skipped > 0 {
                    self.presentInfoAlert(
                        title: "合并完成",
                        message: "已合并到「\(into)」，迁移 \(moved) 条规则，跳过 \(skipped) 条重复规则。")
                }
            case .rejected(let reason):
                self.presentInfoAlert(title: "无法合并", message: reason)
            }
        }
        presentSheet(sheet)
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
                _ = self.coordinator.delete(name: tag.name, affectedFiles: fileCount)
                if self.mode == .narrow {
                    self.narrowShowsDetail = false
                    self.applyMode()
                }
            }
        }
    }

    /// 工具页的视图由 `setToolContentView` 挂进宿主视图，但控制器仍持有
    /// `view.window`，`presentAsSheet` 直接以该窗口为宿主呈现 sheet。
    private func presentSheet(_ controller: NSViewController) {
        guard view.window != nil else { return }
        presentAsSheet(controller)
    }

    private func presentInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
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
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 13)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(dot)
        addSubview(nameLabel)
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),

            nameLabel.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor,
                                                constant: -8),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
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

    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let finderLabel = NSTextField(labelWithString: "")
    private let colorTitle = NSTextField(labelWithString: "颜色（跟随 Finder，仅 7 色 + 无色）")
    private let storageLabel = NSTextField(labelWithString: "存储：com.apple.metadata:_kMDItemUserTags")
    private let rulesTitle = NSTextField(labelWithString: "自动规则")
    private let colorStrip = NSStackView()
    private let rulesContainer = NSStackView()
    private let mergeButton = NSButton(title: "合并到…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "删除标签", target: nil, action: nil)
    private var currentColor: TagColor = .none
    private var ruleViews: [NSView] = []
    private var hasSelection = false
    private var canMerge = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        nameLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        countLabel.textColor = .secondaryLabelColor
        countLabel.font = NSFont.systemFont(ofSize: 12)
        finderLabel.textColor = .secondaryLabelColor
        finderLabel.font = NSFont.systemFont(ofSize: 12)
        finderLabel.lineBreakMode = .byTruncatingTail
        colorTitle.textColor = .secondaryLabelColor
        colorTitle.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        storageLabel.textColor = .tertiaryLabelColor
        storageLabel.font = NSFont.systemFont(ofSize: 11)
        storageLabel.lineBreakMode = .byTruncatingTail
        rulesTitle.textColor = .secondaryLabelColor
        rulesTitle.font = NSFont.systemFont(ofSize: 10, weight: .semibold)

        colorStrip.orientation = .horizontal
        colorStrip.spacing = 8
        colorStrip.alignment = .centerY

        rulesContainer.orientation = .vertical
        rulesContainer.alignment = .leading
        rulesContainer.spacing = 6

        for label in [nameLabel, countLabel, finderLabel, colorTitle, storageLabel, rulesTitle] {
            label.translatesAutoresizingMaskIntoConstraints = false
        }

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

        let stack = NSStackView(views: [nameLabel, countLabel, finderLabel, colorTitle, colorStrip,
                                        storageLabel, rulesTitle, rulesContainer, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
        ])

        rebuildColors()
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagDetailView 不支持从 XIB/Storyboard 加载")
    }

    func update(tag: Tag, count: Int?, rules: [TagRule]) {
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
            empty.font = NSFont.systemFont(ofSize: 12)
            empty.textColor = .tertiaryLabelColor
            rulesContainer.addArrangedSubview(empty)
            ruleViews.append(empty)
        } else {
            for rule in rules {
                let label = NSTextField(labelWithString:
                    "\(rule.name) · \(rule.action == .add ? "加" : "移除")\(rule.tagName)")
                label.font = NSFont.systemFont(ofSize: 12)
                label.textColor = .secondaryLabelColor
                label.lineBreakMode = .byTruncatingTail
                rulesContainer.addArrangedSubview(label)
                ruleViews.append(label)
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
                button.layer?.cornerRadius = 7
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

    @objc private func mergeTapped() { onMerge?() }
    @objc private func deleteTapped() { onDelete?() }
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
