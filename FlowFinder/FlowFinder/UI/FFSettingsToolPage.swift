import AppKit

/// G3/C11 (§5.54 档 1 / §5.55 重新授权)：设置工具标签的「真视图」。
///
/// 与 SettingsWindowController.shared 的独立设置窗口 contentView 完全分离：
/// 本视图自带 7 分区导航、搜索框与内容区，复用
/// SettingsWindowController.buildSectionView(_:) 的 7 个分区 builder（单一真源），
/// 但把 registerForSearch 的注册项收进独立的 FFSettingsSearchCollector，
/// 不写回单例窗口的 currentRows；本视图的 selectSection 也只操作自有状态。
///
/// detach() 不再把视图 reparent 回独立设置窗口 contentView（修掉第一百一十一轮
/// A-3 落差 3 的可见回归）：独立设置窗口的 contentView 全程保持自己的视图树不变。
final class FFSettingsToolPage: NSObject {
    static let shared = FFSettingsToolPage()

    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?

    /// 当前选中分区（attach 切回时按此分区重建，重新注册全局 action handler）。
    private var currentSection: SettingsSection = .general

    // 真视图自带状态（与独立设置窗口互不相干）
    private var sidebarButtons: [NSButton] = []
    /// 分区导航栏宽度约束（窄面板下收成图标窄栏，把宽度让给设置内容）。
    private var sidebarWidthConstraint: NSLayoutConstraint?
    /// 导航栏当前是否处于图标紧凑态。
    private(set) var isSidebarCollapsed = false
    /// Step 1（P0 崩溃）防重入：`layout()` 同步回调里改 sidebarWidthConstraint / 按钮标题会
    /// 触发 AppKit Layout Recursion 致命异常（+[NSApplication _crashOnException:] →
    /// ___NSViewLayout_block_invoke → -[NSView _layoutSubtreeWithOldSize:]）。
    /// 这里只记下待办目标态，真正改约束与标题推迟到下一个 runloop。
    private var pendingSidebarCollapse: Bool?
    private var contentContainer: NSView?
    private var searchField: NSSearchField?
    private var currentContentView: NSView?
    private var currentRows: [(section: SettingsSectionView, rows: [SettingsRowView])] = []
    /// v0.8.1 Task 4.4：通用分区顶部的 AI 路由卡片（只在本工具页出现，独立设置窗口不变）。
    private(set) var aiRoutingCard: FFSettingsCardView?

    /// 测试钩子：通用分区是否已挂上 AI 路由卡。
    var aiRoutingCardForTesting: FFSettingsCardView? { aiRoutingCard }

    /// 测试钩子：导航栏当前宽度约束常量。
    var sidebarWidthForTesting: CGFloat { sidebarWidthConstraint?.constant ?? -1 }

    /// 测试钩子：右栏内容视图的真实宽度（用来判断是否塌缩）。
    var currentContentWidthForTesting: CGFloat {
        guard let content = contentContainer else { return -1 }
        content.layoutSubtreeIfNeeded()
        return content.bounds.width
    }

    /// 分区导航栏常规宽度（视觉 A 定的 180pt）。
    static let sidebarWidth: CGFloat = 180
    /// 导航栏收成图标窄栏时的宽度。
    static let sidebarCompactWidth: CGFloat = 56
    /// 面板窄于此值就把导航栏收成图标栏，把宽度让给设置内容。
    static let sidebarCollapseThreshold: CGFloat = 620
    /// 导航按钮在紧凑态下的标题（宽态是「 通用」这种带前导空格的）。
    private var sidebarTitles: [String] = []

    private override init() { super.init() }

    @discardableResult
    func ensureLoaded() -> NSView {
        if let view { return view }
        let root = FFSettingsToolRootView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        root.onLayout = { [weak self] width in self?.syncSidebarCompactness(for: width) }

        // 左窄栏：7 分区导航（图标一律 L3 A 单色 SF，颜色跟随文字色）
        let sidebar = NSStackView()
        sidebar.orientation = .vertical
        sidebar.spacing = 2
        // R1/T5 Bug 1：.width 会让 NSButton 在栈内横向居中漂移，文字左右不齐。
        // 改成 .leading，并给每个按钮显式全宽约束（下面循环里加）。
        sidebar.alignment = .leading
        sidebar.edgeInsets = NSEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        for section in SettingsSection.allCases {
            let button = NSButton()
            sidebarTitles.append(" " + section.title)
            button.title = " " + section.title
            button.image = FFIcon.template(section.icon, size: 16)
            button.imagePosition = .imageLeading
            button.isBordered = false
            button.alignment = .left
            button.font = FFDesign.Text.base
            button.contentTintColor = NSColor.labelColor
            button.identifier = NSUserInterfaceItemIdentifier("ff.settings.section.\(section.rawValue)")
            button.tag = section.rawValue
            button.target = self
            button.action = #selector(sidebarClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            sidebar.addArrangedSubview(button)
            // R1/T5 Bug 1：显式全宽，左对齐到底，不随栈内 alignment 漂移。
            // 约束必须等按钮真的进了 sidebar（有共同祖先）之后再激活，否则抛
            // NSGenericException「no common ancestor」。
            button.widthAnchor.constraint(equalTo: sidebar.widthAnchor, constant: -16).isActive = true
            sidebarButtons.append(button)
        }

        let sidebarContainer = NSView()
        sidebarContainer.wantsLayer = true
        sidebarContainer.layer?.backgroundColor = NSColor.clear.cgColor
        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        sidebarContainer.addSubview(sidebar)
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 4),
            sidebar.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -4),
            sidebar.topAnchor.constraint(equalTo: sidebarContainer.topAnchor, constant: 4),
        ])

        // 右宽栏：搜索框 + 内容区
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        let field = NSSearchField()
        field.placeholderString = "搜索设置…"
        field.translatesAutoresizingMaskIntoConstraints = false
        field.target = self
        field.action = #selector(searchFieldChanged(_:))
        field.sendsSearchStringImmediately = true
        content.addSubview(field)
        contentContainer = content
        searchField = field

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        split.addArrangedSubview(sidebarContainer)
        split.addArrangedSubview(content)
        root.addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            split.topAnchor.constraint(equalTo: root.topAnchor),
            split.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        let widthC = sidebarContainer.widthAnchor.constraint(equalToConstant: Self.sidebarWidth)
        widthC.isActive = true
        sidebarWidthConstraint = widthC
        split.setPosition(Self.sidebarWidth, ofDividerAt: 0)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)

        view = root
        selectSection(.general)
        return root
    }

    /// 把真设置页装进指定面板的工具宿主；重复调用/换宿主时自动 reparent 容器本身。
    func attach(to host: FFPaneContentHostView) {
        let wasLoaded = (view != nil)
        let content = ensureLoaded()
        self.host = host
        isAttached = true
        host.setToolContentView(content)
        // 全局 SettingsActionTarget.shared 的 handler 可能被独立设置窗口的
        // selectSection 调 removeAll() 清掉；切回工具页时重建当前分区即恢复。
        if wasLoaded { selectSection(currentSection) }
    }

    /// 关闭最后一个设置标签：只把自己从宿主摘下，不再 reparent 到独立设置窗口。
    func detach() {
        guard isAttached, let view else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
    }

    /// 分区切换（工具页自有状态；复用单例控制器的 7 个 builder 但不写回其状态）。
    /// 注意：这里不调用 SettingsActionTarget.shared.removeAll() —— 它是全局单例，
    /// 清掉会连带失效独立设置窗口里控件的 handler。本视图每次切分区整页重建控件，
    /// 旧控件释放后其 ObjectIdentifier 注册项在字典里至多留少量无害残留。
    func selectSection(_ section: SettingsSection) {
        currentSection = section
        for button in sidebarButtons {
            let selected = (button.tag == section.rawValue)
            button.contentTintColor = selected ? FFAccent.current : NSColor.labelColor
            button.font = FFDesign.Font.system( 13, weight: selected ? .semibold : .regular)
        }
        guard let content = contentContainer, let field = searchField else { return }
        field.isHidden = !section.isSearchable
        if field.isHidden { field.stringValue = "" }
        currentContentView?.removeFromSuperview()
        currentRows = []

        // 关键：构建期间把 registerForSearch 重定向到独立 collector，隔离副作用。
        let newView: NSView = {
            // R1/T5：AI 与整理分区直接复用**工具页自己那张**卡片（已接线到 Keychain /
            // UserDefaults 通道），而不是让 buildSectionView 再造一张没人接线的。
            if section == .aiOrganize {
                let scroll = NSScrollView()
                scroll.hasVerticalScroller = true
                scroll.autohidesScrollers = true
                scroll.drawsBackground = false
                scroll.translatesAutoresizingMaskIntoConstraints = false
                let card = aiRoutingCard ?? FFSettingsCardView(config: Self.loadAIConfig())
                aiRoutingCard = card
                wireAIRoutingCard(card)

                // P6：必须用翻转容器，否则内容不足一屏时会被 NSScrollView 贴到底部
                // （真机症状：AI 与整理分区 70% 是黑区，表单沉在最下面）。
                let container = FFFlippedDocumentView()
                container.translatesAutoresizingMaskIntoConstraints = false
                card.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(card)
                NSLayoutConstraint.activate([
                    card.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
                    card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
                    card.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
                    card.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -12),
                ])
                scroll.documentView = container
                NSLayoutConstraint.activate([
                    container.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
                    container.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                    container.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                ])
                return scroll
            }
            let collector = FFSettingsSearchCollector()
            let controller = SettingsWindowController.shared
            let saved = controller.externalSearchCollector
            controller.externalSearchCollector = collector
            defer { controller.externalSearchCollector = saved }
            let built = controller.buildSectionView(section)
            currentRows = collector.entries
            return built
        }()

        newView.translatesAutoresizingMaskIntoConstraints = false

        // R1/T5 Bug 3 修：绝不再用一层 NSStackView(alignment: .width) 兜内容 ——
        // 那会让 NSScrollView 拿到不确定宽度、向右塌缩成窄条，左侧空出半屏。
        // 现在 newView 直接 addSubview 到 content 并四边钉满，永远 100% 占满右栏。
        // AI 路由卡也不再硬叠在「通用」上（那会和 buildGeneralSection 里的同名控件
        // 双套并存、「显示隐藏文件」出现两次），而是独立成 .aiOrganize 分区。
        content.addSubview(newView)
        NSLayoutConstraint.deactivate(content.constraints.filter {
            $0.firstItem === field || $0.secondItem === field
        })
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            field.heightAnchor.constraint(equalToConstant: 28),

            newView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            newView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            field.isHidden
                ? newView.topAnchor.constraint(equalTo: content.topAnchor, constant: 12)
                : newView.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 0),
            newView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        currentContentView = newView
    }

    // MARK: - v0.8.1 取证轮：窄面板下导航栏收成图标栏

    /// 面板变窄时把 7 分区导航从 180pt 文字栏收成 56pt 图标栏。
    ///
    /// 真机证据：760pt 窗口里设置页右栏只剩约 260pt，行宽不够横向并排三枚中文分段，
    /// 段控被裁成「跟随.../总是...」。收窄导航即可把 124pt 还给内容区。
    func syncSidebarCompactness(for width: CGFloat) {
        // Step 1（P0 崩溃）：本方法的唯一调用点 FFSettingsToolRootView.layout() 位于
        // AppKit 的 -[NSView _layoutSubtreeWithOldSize:] 同步栈内。在栈内直接改
        // sidebarWidthConstraint.constant 或按钮标题会让 AppKit 再次进入布局，
        // 抛出 Layout Recursion 致命异常（+[NSApplication _crashOnException:]，
        // 真机点「设置」100% 闪退）。所以这里只记目标态，改约束放到下一个 runloop。
        guard width > 1 else { return }
        let shouldCollapse = width < Self.sidebarCollapseThreshold
        // 目标态与当前态一致时，必须把可能残留的**相反**待办清掉。
        // 真机/全量回归实测：先前窄布局（如工具页被塞进 260pt 右栏）排下的
        // async 若还挂着 true，随后宽布局（720pt）因 shouldCollapse==isSidebarCollapsed
        // 直接 return、没清 pending，那条迟到的 async 会把宽栏又收成图标栏 ——
        // FlowFinderUITreeAuditTests 里 8 个导航按钮全变 .center 就是这个原因。
        guard shouldCollapse != isSidebarCollapsed else {
            pendingSidebarCollapse = nil
            return
        }
        guard pendingSidebarCollapse != shouldCollapse else { return }
        pendingSidebarCollapse = shouldCollapse
        DispatchQueue.main.async { [weak self] in
            guard let self, let queued = self.pendingSidebarCollapse else { return }
            self.pendingSidebarCollapse = nil
            // 执行时按视图**当前**宽度重算，不盲信入队时的判断：单例在进程内被
            // 多个用例/多个面板宽度反复驱动，迟到的待办可能来自上一次窄布局。
            // 实测症状：720pt 宽面板里 8 个导航按钮全变 .center（图标栏态）。
            let live = self.view?.bounds.width ?? 0
            let target = live > 1 ? (live < Self.sidebarCollapseThreshold) : queued
            guard target != self.isSidebarCollapsed else { return }
            self.isSidebarCollapsed = target
            self.sidebarWidthConstraint?.constant = target ? Self.sidebarCompactWidth : Self.sidebarWidth
            for (index, button) in self.sidebarButtons.enumerated() {
                let title = index < self.sidebarTitles.count ? self.sidebarTitles[index] : button.title
                button.title = target ? "" : title
                button.imagePosition = target ? .imageOnly : .imageLeading
                button.alignment = target ? .center : .left
                button.toolTip = target ? title.trimmingCharacters(in: .whitespaces) : nil
            }
        }
    }

    @objc private func sidebarClicked(_ sender: NSButton) {
        guard let section = SettingsSection(rawValue: sender.tag) else { return }
        selectSection(section)
    }

    // MARK: - v0.8.1 Task 4.4 · AI 路由卡片

    /// 读取已保存的 AI 引擎配置（Key 不在 UserDefaults 里，只有非敏感字段）。
    static func loadAIConfig() -> FFAIEngineConfig {
        FFAISettings.load()
    }

    // 键名真源迁到 FFAISettings（Task 5.3），这里保留别名避免旧调用点失效。
    static let aiModeKey = FFAISettings.modeKey
    static let aiProviderKey = FFAISettings.providerKey
    static let aiBaseURLKey = FFAISettings.baseURLKey
    static let aiModelKey = FFAISettings.modelKey
    static let aiMetadataOnlyKey = FFAISettings.metadataOnlyKey

    /// 卡片回调接线：模式 / 非敏感配置落 UserDefaults；API Key 只交给 Keychain 通道。
    private func wireAIRoutingCard(_ card: FFSettingsCardView) {
        let defaults = UserDefaults.standard
        card.onModeChanged = { mode in
            defaults.set(mode.rawValue, forKey: Self.aiModeKey)
            // 「仅本地规则」等价于 Kill Switch：同时关掉 AI 条（Phase 2 Task 2.3）。
            if mode == .disabledLocalRulesOnly {
                defaults.set(false, forKey: FFUserDefaultsKeys.localAIEnabled)
                NotificationCenter.default.post(name: .ffLocalAIEnabledChanged, object: nil)
            } else {
                defaults.set(true, forKey: FFUserDefaultsKeys.localAIEnabled)
                NotificationCenter.default.post(name: .ffLocalAIEnabledChanged, object: nil)
            }
        }
        card.onConfigChanged = { config in
            defaults.set(config.provider.rawValue, forKey: Self.aiProviderKey)
            defaults.set(config.baseURL, forKey: Self.aiBaseURLKey)
            defaults.set(config.modelName, forKey: Self.aiModelKey)
            defaults.set(config.metadataOnlyPrivacy, forKey: Self.aiMetadataOnlyKey)
        }
        card.onAPIKeyCommit = { [weak card] key in
            // 明文只在这一行活着：写钥匙串后立刻离开作用域，不进 UserDefaults、不进日志。
            do {
                try FFAISettings.saveAPIKey(key)
                card?.updateKeyStatus(saved: FFAISettings.hasAPIKey())
                FFDebug.log("[AI] API Key 已存入钥匙串（长度 \(key.count)）")
            } catch let error as FFKeychainError {
                FFDebug.log("[AI] 钥匙串写入失败：\(error.localizedMessage)")
                card?.updateKeyStatus(saved: FFAISettings.hasAPIKey())
                Self.presentKeychainFailure(error.localizedMessage)
            } catch {
                FFDebug.log("[AI] 钥匙串写入失败：\(error.localizedDescription)")
                Self.presentKeychainFailure(FFErrorText.humanize(error.localizedDescription).detail)
            }
        }
        card.onAPIKeyClear = { [weak card] in
            do {
                try FFAISettings.clearAPIKey()
            } catch let error as FFKeychainError {
                Self.presentKeychainFailure(error.localizedMessage)
            } catch {
                Self.presentKeychainFailure(FFErrorText.humanize(error.localizedDescription).detail)
            }
            card?.updateKeyStatus(saved: FFAISettings.hasAPIKey())
        }
        card.onToggleTheme = {
            // 与顶栏主题钮同一出口：只在 ThemeManager 里切，图标由窗口自己同步。
            ThemeManager.shared.applyMode(ThemeManager.shared.currentMode.toggled)
        }
        card.onToggleHiddenFiles = { [weak self] in
            NotificationCenter.default.post(name: NSNotification.Name("refreshHiddenFiles"), object: nil)
            self?.aiRoutingCard?.update(config: Self.loadAIConfig())
        }
    }
    /// 钥匙串失败：给中文原因 + 下一步，不用英文 errSec 码当标题。
    private static func presentKeychainFailure(_ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "没能保存 API Key"
        alert.informativeText = detail
        alert.addButton(withTitle: "知道了")
        alert.runModal()
    }

    @objc private func searchFieldChanged(_ sender: NSSearchField) {
        let query = sender.stringValue.lowercased().trimmingCharacters(in: .whitespaces)
        for entry in currentRows {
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
            entry.section.isHidden = !hasVisibleRow && !query.isEmpty
        }
    }
}

/// 设置工具页根视图：把每次布局的宽度回调出去，
/// 供导航栏按宽度决定「文字栏 180pt / 图标栏 56pt」。
final class FFSettingsToolRootView: NSView {
    var onLayout: ((CGFloat) -> Void)?
    private var lastReportedWidth: CGFloat = -1

    override func layout() {
        super.layout()
        guard abs(bounds.width - lastReportedWidth) > 0.5 else { return }
        lastReportedWidth = bounds.width
        onLayout?(bounds.width)
    }
}

/// G3/C11：工具页真视图构建分区时，registerForSearch 的注册项落到这里，
/// 而不是单例窗口的 currentRows —— 隔离副作用，避免两个视图树互相污染。
final class FFSettingsSearchCollector {
    var entries: [(section: SettingsSectionView, rows: [SettingsRowView])] = []
}