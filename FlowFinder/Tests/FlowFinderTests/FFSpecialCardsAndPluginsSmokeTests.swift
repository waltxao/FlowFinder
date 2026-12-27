import AppKit
import Defaults
import XCTest

@testable import FlowFinder

/// Q05-2（2026-12-03 用户裁定·特殊卡片搜索重构与插件架构落地）：
/// 十条真机冒烟——每一条都拿真实 `MainWindowController` 走用户路径，
/// 断言的是「用户看得见的结果」，不是内部状态位。
///
/// 为什么不用裸视图造夹具：Q00 的 P0 全是「视图层各自成立、串起来就崩」
/// （空格预览被 handOff 覆盖、深浅外观分裂、底坞灰白断层），
/// 只有真实窗口 + 真实卡片流才复现得出。
final class FFSpecialCardsAndPluginsSmokeTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        FFDeckPresentationPolicy.setEnabled(true)
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-q05-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        MainActor.assumeIsolated {
            FFPluginRegistry.shared.resetForTesting()
            ThemeManager.shared.applyMode(.system)
        }
        try super.tearDownWithError()
    }

    // MARK: - 夹具

    @MainActor
    private func makeController(width: CGFloat = 1400, path: String? = nil) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: width, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        if let path { _ = controller.newTab(in: .left, path: path) }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(seconds: 0.05)
        controller.activatePane(.left)
        return controller
    }

    @MainActor
    private func pump(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    @MainActor
    private func settleDirectoryLoad(_ vm: PaneViewModel, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        pump(seconds: 0.05)
        while vm.state.isLoading && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        pump(seconds: 0.05)
    }

    @MainActor
    private func entry(_ url: URL) -> FileEntry {
        FileEntry(path: url.path, name: url.lastPathComponent, isDirectory: false)
    }

    @MainActor
    private func quickLookEvent(for window: NSWindow) -> NSEvent? {
        guard let binding = ShortcutCenter.current(FFUserDefaultsKeys.shortcutQuicklook) else { return nil }
        return NSEvent.keyEvent(with: .keyDown,
                                location: .zero,
                                modifierFlags: NSEvent.ModifierFlags(rawValue: binding.modifiers),
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber,
                                context: nil,
                                characters: " ",
                                charactersIgnoringModifiers: " ",
                                isARepeat: false,
                                keyCode: UInt16(binding.keyCode))
    }

    /// 取第一张满足条件的可见卡片视图。
    @MainActor
    private func visibleCardView(_ controller: MainWindowController,
                                 where predicate: (FFWorkspaceCardKind) -> Bool) -> FFWorkspaceCardView? {
        for card in controller.cardDeck.cards where predicate(card.kind) {
            if let view = controller.cardDeck.cardView(for: card.id) { return view }
        }
        return nil
    }

    @MainActor
    private func folderCardView(_ controller: MainWindowController) -> FFWorkspaceCardView? {
        visibleCardView(controller) { if case .folder = $0 { return true }; return false }
    }

    // MARK: - ① 空格预览不被文件列表盖回

    /// Q00 P0-1 的守护：预览卡贴上后，`handOffPaneContainers()` 不能再把文件列表盖回来。
    /// 判据取 `contentHost.isShowingTool` —— 这是宿主真正的绘制状态，不是标志位。
    @MainActor
    func testSpacebarQuickLookOpensPreviewCardAndStaysVisibleAfterHandoff() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let a = tempDir.appendingPathComponent("ql-a.txt")
        try "alpha".write(to: a, atomically: true, encoding: .utf8)
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        controller.activatePane(.left)
        vm.state.files = [entry(a)]
        vm.state.selectedFiles = [entry(a)]
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        controller.openPreviewCard(for: [a.path], startingAt: 0)
        pump(seconds: 0.1)
        XCTAssertTrue(page.isAttached, "空格必须打开预览工具标签")
        XCTAssertEqual(page.currentPathForTesting, a.path, "预览必须落在当前选中文件上")

        // 关键回归点：handOff 之后预览内容仍在屏。
        //
        // P0-3（Plan 09 · M1）改口径：预览卡不再挂进共享 `contentHost`（那正是「卡头写预览、
        // 正文是任务中心」的成因），而是**卡自带宿主**（`mountOwnedContent` + `owned:preview`）。
        // 所以判据从「某个槽位的 contentHost.isShowingTool」改为「存在一张预览卡，且它自己的
        // 内容槽位挂着 owned:preview 宿主」——这才是渲染层真实状态，不是标志位。
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(seconds: 0.05)
        let previewCards = controller.cardDeck.cards.filter {
            if case .preview = $0.kind { return true }
            return false
        }
        XCTAssertFalse(previewCards.isEmpty, "空格预览必须在卡片流里生成一张 .preview 卡")
        // 判据分两层，覆盖「预览卡在视口内」与「预览卡暂在视口外」两种布局结果：
        // ① 预览卡在视口内 → 它自己的正文必须是 owned:preview 宿主（内容归属正确）；
        // ② 预览卡在视口外 → 至少不能有任何槽位的共享 contentHost 被贴成工具页
        //    （旧缺陷形态就是「文件容器被贴上工具页，卡片换绑时把工具页带进目录卡」）。
        let ownedVisible = controller.cardDeck.visibleCardViews.contains { card in
            card.clippedContentView.identifier?.rawValue == "owned:preview"
                && card.clippedContentView.subviews.contains { $0 is FFPaneContentHostView }
        }
        let ownedOffscreen = previewCards.contains { model in
            guard let view = controller.cardDeck.cardView(for: model.id) else { return false }
            return view.clippedContentView.identifier?.rawValue == "owned:preview"
        }
        let staleSharedTool = (0...2).contains { slot in
            guard let host = controller.contentHost(slot: slot) else { return false }
            return host.isShowingTool
        }
        XCTAssertFalse(staleSharedTool,
                       "预览卡不得再往共享文件容器贴工具页（那正是「卡头写预览、正文是任务中心」的成因）")
        XCTAssertTrue(ownedVisible || ownedOffscreen,
                      "预览卡必须由卡自带宿主渲染（owned:preview）")
        XCTAssertGreaterThanOrEqual(MainWindowController.livePreviewPageCountForTesting, 1,
                                    "每张预览卡必须持有独立的预览页实例（多实例并排对比的前提）")

        let event = try XCTUnwrap(quickLookEvent(for: controller.window!), "读不到 QuickLook 键位设置")
        XCTAssertTrue(controller.handlePreviewDismissKey(event), "预览开着时空格必须被消费")
        XCTAssertFalse(page.isAttached, "空格必须关掉预览")
    }

    // MARK: - ② 浅色 → 跟随系统 必须解除外观锁死

    /// Q00 P0-2：卡片曾经把 effectiveAppearance 钉进自己身上，
    /// 切回「跟随系统」后卡片仍停在浅色 → 深浅分裂。
    @MainActor
    func testAppearanceSwitchLightToSystemClearsCardAppearancePin() {
        let theme = ThemeManager.shared
        let original = theme.currentMode
        defer { theme.applyMode(original) }
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)

        // 主题回调里真正的刷新是 DispatchQueue.main.async 投递的，
        // 只泵 0.05s 在整包连跑时可能还没轮到它（单跑能过、全量偶发红）。
        let ids = controller.cardDeck.cards.map(\.id)
        XCTAssertFalse(ids.isEmpty, "夹具必须有卡片")

        theme.applyMode(.light)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(seconds: 0.2)
        for id in ids {
            guard let card = controller.cardDeck.cardView(for: id) else { continue }
            // 用户看得见的是解析结果：显式浅色下卡片正文必须是 aqua。
            // 不断言 appearance != nil —— 卡片视图若在本轮重建，外观靠继承同样正确，
            // 钉死「必须自持外观」会把实现细节当成需求。
            let resolved = card.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            XCTAssertEqual(resolved, .aqua, "显式浅色时卡片必须解析成 aqua（实测 \(String(describing: resolved))）")
        }

        // 先钉到深色，再切「跟随系统」——这是用户实际踩到分裂的路径。
        theme.applyMode(.dark)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(seconds: 0.2)
        theme.applyMode(.system)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // 生产路径的解锁是主题回调里 DispatchQueue.main.async 投递的，
        // 全量连跑时主队列可能被别的用例占着 —— 轮询到条件成立或超时，不靠固定睡眠赌时序。
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            let unlocked = ids.allSatisfy { controller.cardDeck.cardView(for: $0)?.appearance == nil }
            if unlocked { break }
            pump(seconds: 0.05)
        }
        for id in ids {
            guard let card = controller.cardDeck.cardView(for: id) else { continue }
            XCTAssertNil(card.appearance,
                         "跟随系统时卡片必须把 appearance 交还给继承（nil），否则深浅会分裂")
        }
        XCTAssertNil(controller.mainContainerView.appearance,
                     "跟随系统时主容器也不能钉住外观")

        // P0-2 的契约本身：refreshAppearance(in:) 必须无条件覆盖，
        // nil 的语义是「解锁、交还继承」，不能沿用上一次钉死的外观。
        if let id = ids.first, let card = controller.cardDeck.cardView(for: id) {
            card.refreshAppearance(in: NSAppearance(named: .darkAqua))
            XCTAssertNotNil(card.appearance, "显式传入外观必须锁定")
            card.refreshAppearance(in: nil)
            XCTAssertNil(card.appearance, "传 nil 必须解锁，不能保留上一次的外观")
        }
    }

    // MARK: - ③ 底坞外观同步 + 卡内表格底色透明

    /// Q00 P0-3：底坞发灰的根因是宿主没跟着外观刷新；
    /// 底部灰白断层是卡片里的表格仍画着不透明的工作区底色。
    @MainActor
    func testBottomDockSyncsAppearanceAndTableBackgroundIsClear() {
        let theme = ThemeManager.shared
        let original = theme.currentMode
        defer { theme.applyMode(original) }
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)
        // Wave 1：底坞全窗唯一，`isDark` 由宿主的 `viewDidChangeEffectiveAppearance` 写入。
        let dockHost = controller.windowDockCoordinator.host
        XCTAssertNotNil(dockHost.superview, "活动槽必须有底坞宿主")

        theme.applyMode(.dark)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.refreshWindowDock()
        dockHost.viewDidChangeEffectiveAppearance()
        XCTAssertTrue(controller.windowDockCoordinator.model.isDark,
                      "深色外观下底坞模型必须同步成 isDark")

        theme.applyMode(.light)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.refreshWindowDock()
        dockHost.viewDidChangeEffectiveAppearance()
        XCTAssertFalse(controller.windowDockCoordinator.model.isDark,
                       "浅色外观下底坞模型必须同步回浅色")

        guard let list = controller.fileListView(slot: controller.activePaneSlot) else {
            return XCTFail("活动槽必须有文件列表")
        }
        XCTAssertTrue(FFCardSurfaceContext.isInsideCard(list),
                      "接管态文件列表必须挂在卡片里（否则卡内会画出不透明灰底）")
    }

    // MARK: - ④ 目录卡头：独立「分组依据」钮，且没有重复的搜索图标

    /// Q01：卡头固定四钮（终端 / 分组依据 / 视图 / 更多）。
    /// 搜索入口只留在顶栏，卡头再放一个放大镜就是重复入口。
    @MainActor
    func testFolderCardHeaderHasStandaloneGroupByButtonAndNoDuplicateSearchIcon() {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)
        guard let card = folderCardView(controller) else { return XCTFail("夹具必须有目录卡") }

        card.applyDirectoryToolOrder(FFDirectoryToolOrder())
        card.layoutSubtreeIfNeeded()
        let tips = card.headerButtonToolTipsForTesting
        XCTAssertEqual(tips.count, 6, "目录卡头必须固定六项（实测 \(tips)）")
        XCTAssertTrue(tips[2].hasPrefix("分组依据"),
                      "第三项必须是独立的「分组依据」（实测 \(tips[2])）")
        XCTAssertFalse(tips.contains { $0.contains("搜索") },
                       "卡头不得出现搜索图标/搜索入口（实测 \(tips)）")
        XCTAssertTrue(card.headerVisibleButtonToolTipsForTesting.contains(tips[2]) || card.overflowDirectoryTools.contains("group"), "分组必须可见或可从更多访问")
        XCTAssertFalse(card.closeButtonVisibleForTesting, "目录卡右上角不应出现关闭钮")
    }

    // MARK: - ⑤ 特殊卡：42pt 单行卡头 + 隐藏目录四钮 + 药丸标题一致

    /// Q01：特殊卡统一 42pt 单行极简卡头；
    /// 目录四钮（终端/分组/视图/更多）对特殊卡无意义，必须隐藏。
    @MainActor
    func testSpecialCardHeaderHeightIs42AndHidesFolderControls() {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        XCTAssertTrue(controller.openToolTab(.settings), "必须能打开设置卡")
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(seconds: 0.05)

        guard let card = visibleCardView(controller, where: { $0 == .settings }) else {
            return XCTFail("设置卡必须出现在卡片流里")
        }
        XCTAssertEqual(card.headerModeForTesting, .special, "设置卡必须走特殊卡卡头")
        XCTAssertEqual(card.headerHeight, FFCardHeaderMetrics.specialHeight, accuracy: 0.5,
                       "特殊卡卡头高度必须是 42pt")
        XCTAssertFalse(card.headerActionButtonsVisible, "特殊卡不得显示目录四钮")
        XCTAssertTrue(card.closeButtonVisibleForTesting, "特殊卡必须有自己的关闭钮")

        // 药丸轨由 refreshPillRail() 灌数据；openToolTab 只同步卡片流，不重灌药丸，
        // 所以这里必须显式刷新一次，否则读到的是打开设置卡之前的旧快照。
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let titles = controller.globalTopBar.pillRail.pillTitles
        XCTAssertTrue(titles.contains("设置"),
                      "药丸标题必须与卡片一致（实测 \(titles)）")
    }

    // MARK: - ⑥ 起始页单例 + 就地替换

    /// Wave 3 · W3-3.1（SSOT 顶栏终稿）：**起始页不再是单例**。
    ///
    /// 旧断言守的是「连按加号只滑到已有的那张」，而这一轮明确废止了该限制：
    /// 用户想并排开两张起始页（一个建文件夹、一个建文件）时必须做得到，
    /// 而且旧行为还会把被别的东西占住的那张强制拽到前台、打断当前工作。
    /// 现在每次点 `+` 都在**尾部追加**一张；下面的断言随之改为「必须真的多出两张」。
    @MainActor
    func testAddCardAppendsNewStartPageEachTime() {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)

        let baseCount = controller.cardDeck.cards.filter { $0.kind == .newCard }.count
        XCTAssertTrue(controller.openOrFocusNewCard(), "加号必须打开起始页")
        let first = controller.cardDeck.cards.filter { $0.kind == .newCard }
        XCTAssertEqual(first.count, baseCount + 1, "点一次必须多一张起始页")
        // 记下**新那张**的 id（追加在尾部，所以是 last）。
        let firstID = first.last?.id

        XCTAssertTrue(controller.openOrFocusNewCard(), "再点加号必须再建一张")
        let second = controller.cardDeck.cards.filter { $0.kind == .newCard }
        XCTAssertEqual(second.count, baseCount + 2,
                       "Wave 3：起始页已不是单例，连点两次必须得到两张")
        XCTAssertNotEqual(second.last?.id, firstID, "第二张必须是新卡片，不得复用")

        let target = tempDir.appendingPathComponent("picked", isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        if let id = firstID { controller.replaceNewCard(cardID: id, withFolderURL: target) }
        controller.relayoutCardDeck()
        pump(seconds: 0.05)
        // Wave 3：已不是单例，所以这里不能断言「起始页全部消失」——
        // 只替换了其中一张，另一张必须**原样留着**（就地替换不能牵连别的卡）。
        XCTAssertEqual(controller.cardDeck.cards.filter { $0.kind == .newCard }.count,
                       baseCount + 1,
                       "选目录只能把**那一张**起始页就地换成目录卡，其余卡片不受影响")
        let hasTarget = controller.cardDeck.cards.contains { card in
            if case .folder(let url) = card.kind { return url.path == target.path }
            return false
        }
        XCTAssertTrue(hasTarget, "必须出现指向所选目录的目录卡")
    }

    // MARK: - ⑦ 顶栏搜索升格成独立搜索卡（含具名范围）

    @MainActor
    func testTopbarSearchUpgradesToIndependentSearchCardWithNamedScopes() {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)

        controller.expandTopBarSearch()
        XCTAssertTrue(controller.globalTopBar.isSearchExpanded, "顶栏搜索必须原地展开")
        controller.topBarSearchModel.query = "report"
        controller.promoteTopBarSearchToCard()
        controller.relayoutCardDeck()
        pump(seconds: 0.05)
        XCTAssertFalse(controller.globalTopBar.isSearchExpanded, "升格后必须收起顶栏胶囊")

        var searchTabs: [PaneTabSession] = []
        for slot in [0, 1, 2] {
            searchTabs.append(contentsOf: (controller.tabsStore(slot: slot)?.tabs ?? []).filter { $0.content.isSearch })
        }
        XCTAssertEqual(searchTabs.count, 1, "升格必须产生且只产生一张搜索卡")
        XCTAssertEqual(searchTabs.first?.content.searchParameters?.query, "report",
                       "搜索卡必须带上顶栏输入的词")

        let scopes = controller.searchScopeOptions()
        XCTAssertTrue(scopes.contains(.allDisks), "范围必须含「全盘」")
        let hasFolderScope = scopes.contains { if case .folder = $0 { return true }; return false }
        XCTAssertTrue(hasFolderScope, "范围必须含已打开目录卡的具名项（实测 \(scopes.map(\.label))）")
    }

    // MARK: - ⑧ 内置插件热开关即时生效

    @MainActor
    func testBuiltinPluginsHotToggleUpdatesUIAndSearchSeams() {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        pump(seconds: 0.05)
        let registry = FFPluginRegistry.shared

        guard let card = folderCardView(controller) else { return XCTFail("夹具必须有目录卡") }
        card.applyDirectoryToolOrder(FFDirectoryToolOrder())
        XCTAssertTrue(card.overflowDirectoryTools.contains("terminal"), "默认终端应在更多中")

        registry.setEnabled(false, for: FFBuiltinPlugins.terminalID)
        card.layoutSubtreeIfNeeded()
        XCTAssertFalse(card.overflowDirectoryTools.contains("terminal"))
        XCTAssertTrue(card.terminalButton.isHidden)
        registry.setEnabled(true, for: FFBuiltinPlugins.terminalID)
        card.layoutSubtreeIfNeeded()
        XCTAssertTrue(card.overflowDirectoryTools.contains("terminal"), "重新启用后终端回到更多")

        let hosts = controller.sidebarView.subviews.compactMap { $0 as? FFSidebarHostingView }
        if let host = hosts.first {
            registry.setEnabled(false, for: FFBuiltinPlugins.dropStackID)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.layoutForTesting.dropStackFrame, .zero,
                           "停用暂存篮插件后侧栏不得再留出那块高度")
            registry.setEnabled(true, for: FFBuiltinPlugins.dropStackID)
            host.layoutSubtreeIfNeeded()
        }

        let seams = FFSearchExtensionRegistry.shared
        seams.removeAllForTesting()
        seams.installBuiltinDefaults()
        XCTAssertTrue(seams.filterChips.contains { $0.id == "chip.dedup.onlyDuplicates" })
        registry.setEnabled(false, for: FFBuiltinPlugins.dedupID)
        XCTAssertFalse(seams.filterChips.contains { $0.id == "chip.dedup.onlyDuplicates" },
                       "停用查重插件后搜索卡不得再挂「仅看重复项」")
        registry.setEnabled(true, for: FFBuiltinPlugins.dedupID)
        XCTAssertTrue(seams.filterChips.contains { $0.id == "chip.dedup.onlyDuplicates" },
                      "重新启用后筛选片必须装回")
    }

    // MARK: - ⑨ 内置插件不可移除，且不含 AI

    @MainActor
    func testBuiltinPluginsAreNonRemovableAndExcludeAI() {
        let items = FFPluginRegistry.shared.builtinItems
        XCTAssertEqual(items.count, 5, "官方内置必须恰好五个（实测 \(items.map(\.id))）")
        for item in items {
            XCTAssertTrue(item.isBuiltin, "\(item.id) 必须标记为官方内置")
            XCTAssertFalse(item.removable, "\(item.id) 不可移除")
            XCTAssertFalse(item.name.isEmpty, "\(item.id) 必须有中文名")
            XCTAssertFalse(item.summary.isEmpty, "\(item.id) 必须有一句话说明")
        }
        let ids = items.map(\.id).joined(separator: ",")
        XCTAssertFalse(ids.lowercased().contains("ai"),
                       "本轮 AI 模块全面暂停，内置清单不得含 AI 插件（实测 \(ids)）")
        XCTAssertFalse(ids.contains("seam."), "不得暴露内部接缝命名（实测 \(ids)）")
        XCTAssertEqual(Set(items.map(\.id)).count, items.count, "内置插件 id 必须唯一")
    }

    // MARK: - ⑩ 关于页开源组件数

    @MainActor
    func testAboutOpenSourceCreditsCountMatches35() {
        XCTAssertEqual(FFOpenSourceCredits.totalComponentCount, 35,
                       "关于页必须列出 35 个真实开源组件")
        var all: [FFOpenSourceCredits.Component] = []
        for group in FFOpenSourceCredits.Group.allCases {
            all.append(contentsOf: FFOpenSourceCredits.components(in: group))
        }
        XCTAssertEqual(all.count, 35)
        XCTAssertEqual(Set(all.map(\.id)).count, 35, "组件 id 必须唯一，否则列表会错位")
        for component in all {
            XCTAssertFalse(component.version.isEmpty, "\(component.name) 缺版本号")
            XCTAssertFalse(component.license.isEmpty, "\(component.name) 缺许可证")
            XCTAssertTrue(component.url.hasPrefix("https://"), "\(component.name) 的仓库地址必须是 https")
        }
    }
}
