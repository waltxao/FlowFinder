import AppKit

// MARK: - 域2：面板协调（L1-A 第四批，自 MainWindowController.swift 搬入，§5.16 批次表）
// 段：Properties(278) / Init(124) / UIUpdates(138) / 标签计数(99) / PaneToolbarDelegate(147) / Breadcrumb·SplitView(57) / PaneSide(28)
extension MainWindowController {
    // MARK: - UI Updates

    func updatePaneUI(side: PaneSide, state: PaneState) {
        updatePaneUI(slot: slot(for: side), state: state)
    }

    /// N03（2026-12-02）槽位版：第三栏（槽位 2）复用同一套刷新链，
    /// 但所有「取本栏视图 / 记账」都走槽位访问器，不再按 side 三元。
    func updatePaneUI(slot: Int, state: PaneState) {
        let toolbar = paneToolbar(slot: slot)
        let breadcrumbBar = breadcrumbBar(slot: slot)
        let fileListView = fileListView(slot: slot)

        // B3 I5：智能文件夹的面包屑显示「名称 · 智能」，不显示 `.savedSearch` 文件名。
        if let folder = state.smartFolder {
            breadcrumbBar?.setSmartFolder(folder)
        } else {
            breadcrumbBar?.setPath(state.path)
        }
        toolbar?.setCanGoBack(state.historyIndex > 0)
        toolbar?.setCanGoForward(state.historyIndex < state.history.count - 1)
        toolbar?.setViewMode(state.viewMode)
        toolbar?.setSearchQuery(state.searchQuery)
        toolbar?.setSearchScope(state.searchScope)
        toolbar?.setSortField(state.sortField)
        toolbar?.setGroupBy(state.groupBy)
        sidebarView.refreshToolPageContext()

        // Wave 1：工具簇已删除；底坞刷新统一走窗口级协调器（目录/选中变化都要重算载荷）。
        if slot == activePaneSlot { refreshWindowDock() }

        // 见 side 版注释：仅在实例变化时重绑，避免反复 reloadData。
        let paneVM = viewModel(slot: slot)
        if fileListView?.viewModel !== paneVM {
            fileListView?.viewModel = paneVM
        }

        // 更新网格视图
        let grid = fileGridView(slot: slot)
        if grid?.viewModel !== paneVM {
            grid?.viewModel = paneVM
        }

        let shouldReload = FFPaneReloadPolicy.shouldReloadList(
            previous: renderedState(slot: slot),
            current: state
        )
        setRenderedState(state, slot: slot)
        if shouldReload {
            fileListView?.reloadData()
            grid?.reloadData()
            // #7：导航 / 排序 / 筛选变化后同步标签标题与激活态
            syncTabStrip(slot: slot, state: state)
        } else {
            // 选中变化不需要重建标签条；只把状态写回活动标签。
            // N08（2026-12-03）：容器所在槽位未必拥有它此刻渲染的标签（可见槽位动态复用），
            // 所以写回目标按 boundTabID 反查归属槽位，否则第三槽会把左栏目录写进自己的
            // 默认标签（第三槽标签头与内容错位）。
            let boundID = isCardDeckTakeoverOn ? boundTabID(slot: slot) : nil
            let ownerSlot = boundID.flatMap { slotFor(tabID: $0) } ?? slot
            if let store = tabsStore(slot: ownerSlot) {
                let active = store.active
                // 02 专项：状态必须写回「它真正所属的标签」——优先匹配同路径标签，
                // 防止焦点切换期间把另一张卡的目录覆盖到当前 active/bound 标签上。
                let matches: (PaneTabSession) -> Bool = {
                    $0.state.path == state.path && $0.state.smartFolder?.url == state.smartFolder?.url
                }
                if boundID == active.id || matches(active) {
                    store.updateActiveState(state)
                } else if let boundID,
                          let boundIndex = store.tabs.firstIndex(where: { $0.id == boundID }),
                          matches(store.tabs[boundIndex]) {
                    store.updateState(at: boundIndex, state)
                } else if let matchIndex = store.tabs.firstIndex(where: matches) {
                    store.updateState(at: matchIndex, state)
                } else if let boundID,
                          boundID != active.id,
                          let boundIndex = store.tabs.firstIndex(where: { $0.id == boundID }) {
                    store.updateState(at: boundIndex, state)
                } else {
                    store.updateActiveState(state)
                }
            }
        }

        // 视图模式切换：只有真正变化才 reload / 重建 key loop。
        if FFViewModePolicy.shouldApply(previous: appliedViewMode(slot: slot),
                                        current: state.viewMode) {
            setAppliedViewMode(state.viewMode, slot: slot)
            updateViewMode(slot: slot, mode: state.viewMode)
        }

        // B2：标题区（每栏独立）
        let title = SmartFolderDisplay.paneTitle(path: state.path,
                                                 smartFolder: state.smartFolder)
        titleHeader(slot: slot)?.update(title: title, count: state.files.count)
        titleHeader(slot: slot)?.setBreadcrumb(state.path)
        refreshTitleHeaderMode(slot: slot)

        // Wave 1：底坞文案（项数 / 可用空间 / 目录名）由窗口级协调器从活会话读，
        // 这里只负责让它在目录变化后重算一次。
        if slot == activePaneSlot { refreshWindowDock() }

        // 任务 F11-8：状态变化时同步侧边栏标签高亮（仅活动槽位）
        if slot == activePaneSlot {
            NotificationCenter.default.post(
                name: .paneTagFilterChanged, object: window,
                userInfo: ["tagFilter": state.tagFilter as Any,
                           "tagFilters": state.tagFilters]
            )
            // DESIGN-SPEC §5.2：仅在目录/文件集合变化时统计标签（选中不触发）。
            let signature = FFPerformancePolicy.tagCountSignature(state)
            if tagCountSignature(slot: slot) != signature {
                setTagCountSignature(signature, slot: slot)
                scheduleTagCountRefresh(slot: slot)
            }
            // N00：焦点面板导航后，侧栏高亮同步跟随。
            syncSidebarFocus()
        }
        // P1-11：异步加载完成后回写最新标题与副标题项数（活会话 = 卡头唯一真源）。
        // 若该槽位此前因在途加载被推迟换绑，加载一结束就异步重试 handOffPaneContainers()，
        // 让容器正式搬入目标卡；届时目标会话标识（boundTabID）与卡头标题一起同步。
        if !state.isLoading {
            refreshLiveHeaderForBoundCard(slot: slot, state: state)
            if deferredHandoffSlots.contains(slot), deckTakeoverApplied {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.deckTakeoverApplied,
                          self.deferredHandoffSlots.contains(slot),
                          !self.viewModel(slot: slot).state.isLoading else { return }
                    self.handOffPaneContainers()
                }
            }
        }
        // Plan 09.2：目录导航状态变化（含 goBack/goForward 的 historyIndex 跳动）是
        // 顶栏 `‹ ›` 可用态的第 ② 个触发源。内部有去重缓存，逐帧调用不会重建玻璃簇。
        refreshTopBarNavigationAvailability()
    }

    /// 工具组上下文：读取活动面板与选择，不触碰视图内部状态。
    func toolContext() -> FFToolContext {
        toolContext(for: activePane)
    }

    /// N06（2026-12-02）：槽位版工具上下文。
    ///
    /// 槽位 2 的 side 也是 .right，按 side 取会读到右栏的路径与选中，
    /// 于是第三张卡上的「查重 / 批量整理 / 快捷整理」全作用到右栏目录上。
    func toolContext(slot: Int) -> FFToolContext {
        let viewModel = viewModel(slot: slot)
        let directoryPath = SmartFolderActionPolicy.directoryPath(
            viewModel.state.path, isSmartFolder: viewModel.isSmartFolder) ?? ""
        let context = toolCoordinator.context(activePane: side(forSlot: slot),
                                              currentPath: directoryPath,
                                              selection: viewModel.selectedFiles,
                                              window: self)
        context.hasTasks = FFTaskPresence.summary().hasTasks
        return context
    }

    /// 指定面板的工具上下文（底栏工具模块按面板各自取）。
    func toolContext(for side: PaneSide) -> FFToolContext {
        let viewModel = side == .left ? leftPaneViewModel : rightPaneViewModel
        // B3 I6：`.savedSearch` 不是目录——目录类工具（查重/批量整理）看到空路径时
        // 走「先进入文件夹」，而不是去扫描一个文件。
        let directoryPath = SmartFolderActionPolicy.directoryPath(
            viewModel.state.path, isSmartFolder: viewModel.isSmartFolder) ?? ""
        let context = toolCoordinator.context(activePane: side,
                                              currentPath: directoryPath,
                                              selection: viewModel.selectedFiles,
                                              window: self)
        context.hasTasks = FFTaskPresence.summary().hasTasks
        return context
    }

    /// ⌘I：展开当前活动面板的详情卡（窗口级底坞态 3）；不再创建独立浮层。
    func showDetailsForActiveSelection() {
        let viewModel = activePaneViewModel
        // ⌘I 的语义始终是「显示所选项目的详情」：空选时保持收起摘要条
        // （否则会弹出一张没有任何项目的详情卡）。空闲态展开仍可点主药丸进入。
        guard !viewModel.selectedFiles.isEmpty else {
            NSSound.beep()
            return
        }
        dockExpandInspector()
    }

    // MARK: - 标签计数（DESIGN-SPEC §5.2）


    /// 防抖 300ms 后统计当前活动面板目录内的标签分布并推给侧栏。
    /// 触发源是 updatePaneUI——分页加载、搜索、排序都会多次进入，
    /// 防抖把连续的进入合并成一次 xattr 扫描。
    func scheduleTagCountRefresh(side: PaneSide) {
        scheduleTagCountRefresh(slot: slot(for: side))
    }

    /// N03：槽位版（第三栏也按同一套防抖统计）。
    func scheduleTagCountRefresh(slot: Int) {
        tagCountWorkItem?.cancel()
        tagCountGeneration += 1
        let generation = tagCountGeneration
        let viewModel = viewModel(slot: slot)
        // 用未过滤列表作基数：筛选某标签时该标签自己的计数不应塌缩为筛后条数
        let paths = viewModel.unfilteredFiles.map { $0.path }
        guard !paths.isEmpty else {
            sidebarView.updateTagCounts([:])
            return
        }

        let work = DispatchWorkItem { [weak self] in
            TagCountService.shared.count(paths: paths) { counts in
                guard let self, self.tagCountGeneration == generation else { return }
                self.sidebarView.updateTagCounts(counts)
            }
        }
        tagCountWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
    }

    /// 问题7修复：获取指定路径所在卷的可用磁盘空间。
    /// 后台读取 + 按路径缓存，主线程先拿到 nil（或旧值），不阻塞状态刷新。
    /// Wave 1：底坞的「N 项 · X GB 可用」也要读它，改为 internal。
    func diskFreeText(for path: String) -> String? {
        guard !path.isEmpty else { return nil }
        if let cached = diskFreeCache[path] { return cached }
        guard !diskFreePending.contains(path) else { return nil }
        diskFreePending.insert(path)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let text = Self.readDiskFreeSpace(path)
            DispatchQueue.main.async {
                guard let self else { return }
                self.diskFreePending.remove(path)
                if let text {
                    self.diskFreeCache[path] = text
                }
                self.refreshStatusBars(for: path)
            }
        }
        return nil
    }

    /// 卷可用空间文案（Plan 10A · T4）。
    ///
    /// 旧实现读 `FileAttributeKey.systemFreeSize`（严格空闲），侧栏读 `statfs.f_bavail`，
    /// 新建卡读 `volumeAvailableCapacityForImportantUsage` —— 同一块盘三个数。
    /// 现在三处共用 `FFDiskSpaceProvider`，且格式化也走它的唯一出口。
    private static func readDiskFreeSpace(_ path: String) -> String? {
        guard let snapshot = FFDiskSpaceProvider.current(forPath: path) else { return nil }
        return snapshot.availableSuffixText
    }

    /// N06（2026-12-02）：底坞「移动到」的全部目标 —— 卡池里除自己以外每一张可写目录卡。
    ///
    /// 旧实现（H03）只给「对侧那一张」，理由写在原注释里：「双栏最多两张卡，
    /// 能当目标的永远只有对侧那一个」。三栏容器池 + 轨道堆叠之后这条前提已经不成立：
    /// 同一个窗口里可能有 4–6 张目录卡，用户要把文件挪到「第三张卡」时旧实现
    /// 根本给不出那个选项。
    ///
    /// 现在的口径：
    /// 1. 遍历**卡池**（`cardDeck.cards`）而不是面板数——卡池才是用户眼前真实的东西；
    /// 2. 跳过 `sourceSlot` 自己的活动目录（移到自己身上没有意义）；
    /// 3. 排除智能文件夹（虚拟只读）与空路径；
    /// 4. 按 `cardDeck.visibleTrackIndices` 分成「同屏可见 / 轨道堆叠」两组——
    ///    用户为此付出的代价完全不同（一个一眼可见，一个要先滑回去）。
    func dockMoveTargets(sourceSlot: Int) -> [FFDockMoveTarget] {
        let sourcePath = viewModel(slot: sourceSlot).currentPath
        let visibleTracks = Set(cardDeck.visibleTrackIndices)
        var targets: [FFDockMoveTarget] = []
        var seen = Set<String>()

        for (track, card) in cardDeck.cards.enumerated() {
            guard case let .folder(url) = card.kind else { continue }
            let path = url.path
            guard !path.isEmpty, path != sourcePath else { continue }
            guard seen.insert(path).inserted else { continue }
            // 智能文件夹是只读虚拟目录，不能作为写入目标。
            guard let located = locateCardSlot(card.id) else { continue }
            guard !viewModel(slot: located.slot).isSmartFolder else { continue }
            let name = (path as NSString).lastPathComponent.isEmpty
                ? path
                : (path as NSString).lastPathComponent
            targets.append(FFDockMoveTarget(
                path: path,
                name: name,
                detail: diskFreeCache[path] ?? "",
                group: visibleTracks.contains(track) ? .visible : .stacked
            ))
        }
        // 同屏可见在前，组内保持卡池顺序（即用户看到的从左到右）。
        return targets.filter { $0.group == .visible } + targets.filter { $0.group == .stacked }
    }

    /// Plan 10B-Fix · T4：磁盘快照落库后重算全部状态行的可用空间文案。
    ///
    /// 侧栏与底坞的读数差（64.0 GB vs 65.6 GB）根因是刷新时机不同步 —— 现在两边都
    /// 由 `FFDiskSpaceProvider.didUpdateNotification` 驱动，同一份快照同一帧刷新。
    @objc func handleDiskSpaceSnapshotUpdated(_ note: Notification) {
        let knownPaths = Set(diskFreeCache.keys).union([0, 1, 2].map { viewModel(slot: $0).state.path })
        var refreshed: Set<String> = []
        for path in knownPaths where !path.isEmpty {
            if let text = Self.readDiskFreeSpace(path) {
                diskFreeCache[path] = text
            }
            refreshed.insert(path)
        }
        for path in refreshed {
            refreshStatusBars(for: path)
        }
    }

    private func refreshStatusBars(for path: String) {
        // Wave 1：底坞的可用空间文案由协调器经 `dockDiskFreeText(slot:)` 从
        // `diskFreeCache` 现读，不再需要逐槽把文案推进三份实例。这里只需确认
        // 该快照确实属于某个面板当前目录，然后触发一次窗口级刷新。
        let matched = [0, 1, 2].contains { slot in
            let vm = viewModel(slot: slot)
            return SmartFolderDisplay.detailsDirectoryPath(path: vm.state.path,
                                                           smartFolder: vm.state.smartFolder) == path
        }
        if matched { refreshWindowDock() }
    }

    /// 判定点击命中的视图属于哪个操作面板。
    /// 归属范围 = 面板的工具栏（含面包屑/搜索/排序）/ 文件列表 / 网格 / 详情栏，
    /// 命中任一即算操作该面板（与「用户在操作哪一侧」的直觉一致）。
     func paneSideForHitView(_ hit: NSView) -> PaneSide? {
        guard let slot = paneSlotForHitView(hit) else { return nil }
        return side(forSlot: slot)
    }

    /// **W5-0B.1**：沿命中树上溯找到首个 `FFWorkspaceCardView`，返回其卡片 id。
    ///
    /// 这是「在任意位置点一张非焦点卡都能切焦点」的关键：卡片内部结构极其多样
    /// （文件列表 / 网格 / 工具卡 SwiftUI 宿主 / 终端抽屉 / 卡头按钮 / 面包屑 /
    /// 空状态页 / 卡片内边距），逐个枚举归属视图必然漏。上溯到卡片壳本身则一次覆盖全部。
    func workspaceCardIDForHitView(_ hit: NSView) -> UUID? {
        var node: NSView? = hit
        while let current = node {
            if let card = current as? FFWorkspaceCardView { return card.cardID }
            node = current.superview
        }
        return nil
    }

    /// N03：命中视图 → 槽位（0/1/2）。第三栏的工具栏/列表/网格/详情栏都能正确归属。
    func paneSlotForHitView(_ hit: NSView) -> Int? {
        func belongs(_ owner: NSView?) -> Bool {
            guard let owner else { return false }
            return hit === owner || hit.isDescendant(of: owner)
        }
        for slot in [0, 1, 2] {
            // Wave 1：底坞已移到窗口顶层，不再属于任何面板的命中归属。
            let owners: [NSView?] = [paneToolbar(slot: slot), fileListView(slot: slot),
                                     fileGridView(slot: slot)]
            if owners.contains(where: belongs) { return slot }
        }
        return nil
    }

}

// MARK: - PaneToolbarDelegate

extension MainWindowController: PaneToolbarDelegate {
    func paneToolbarDidClickBack(_ toolbar: PaneToolbar) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        _ = vm.goBack()
    }

    func paneToolbarDidClickForward(_ toolbar: PaneToolbar) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        _ = vm.goForward()
    }

    func paneToolbarDidClickUp(_ toolbar: PaneToolbar) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.goUp()
    }

    func paneToolbarDidClickRefresh(_ toolbar: PaneToolbar) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.refresh()
    }

    func paneToolbar(_ toolbar: PaneToolbar, didChangeSearchQuery query: String) {
        applySearchQuery(slot: slotIndex(for: toolbar), query: query)
    }

    /// 工具栏搜索入口（含双栏镜像）。
    func applySearchQuery(side: PaneSide, query: String) {
        applySearchQuery(slot: slot(for: side), query: query)
    }

    /// N03：槽位版（第三栏不参与 bothPanes 镜像）。
    func applySearchQuery(slot: Int, query: String) {
        let vm = viewModel(slot: slot)
        vm.setSearchQuery(query)

        // J2-07 双栏：任一侧输入都镜像到另一侧，两侧各自过滤当前目录。
        guard vm.state.searchScope == .bothPanes else { return }
        let peerSlot = slot == 0 ? 1 : 0
        let peerVM = viewModel(slot: peerSlot)
        let peerToolbar = paneToolbar(slot: peerSlot)
        peerVM.setSearchScope(.bothPanes)
        peerToolbar?.setSearchScope(.bothPanes)
        peerVM.setSearchQuery(query)
        peerToolbar?.setSearchQuery(query)
    }

    func paneToolbar(_ toolbar: PaneToolbar, didChangeSearchScope scope: FFSearchScope) {
        let slot = slotIndex(for: toolbar)
        let vm = viewModel(slot: slot)

        vm.setSearchScope(scope)
        toolbar.setSearchScope(scope)

        // N03：第三栏是独立工作区，不参与双栏镜像（否则会改写左栏搜索词）。
        guard slot < 2 else { return }
        let peerSlot = slot == 0 ? 1 : 0
        let peerVM = viewModel(slot: peerSlot)
        let peerToolbar = paneToolbar(slot: peerSlot)

        if scope == .bothPanes {
            peerVM.setSearchScope(.bothPanes)
            peerToolbar?.setSearchScope(.bothPanes)
            let query = vm.state.searchQuery
            peerVM.setSearchQuery(query)
            peerToolbar?.setSearchQuery(query)
        } else if peerVM.state.searchScope == .bothPanes {
            // 离开双栏：另一侧停止镜像并恢复完整列表
            peerVM.setSearchScope(.current)
            peerToolbar?.setSearchScope(.current)
            peerVM.setSearchQuery("")
            peerToolbar?.setSearchQuery("")
        }
    }

    func paneToolbar(_ toolbar: PaneToolbar, didChangeSortField field: SortField, ascending: Bool) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.setSortField(field, ascending: ascending)
    }

    func paneToolbar(_ toolbar: PaneToolbar, didChangeGroupBy groupBy: String) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.setGroupBy(groupBy)
        // Q01：分组依据钮在卡头上常驻，改完必须立刻刷它的激活态
        // （否则菜单勾选变了、钮还是灰的，用户会以为没生效）。
        cardDeck.refreshGroupByIndicators()
    }

    func paneToolbar(_ toolbar: PaneToolbar, didChangeViewMode mode: ViewMode) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.setViewMode(mode)
    }

    // MARK: - 核心旅程 J3：⌘F → ↑↓ → Enter

    /// 搜索框 ↓/↑：焦点交给本面板当前视图并选中首 / 末项
    func paneToolbarDidRequestMoveToResults(_ toolbar: PaneToolbar, toLast: Bool) {
        let slot = slotIndex(for: toolbar)
        let vm = viewModel(slot: slot)
        activatePane(slot: slot)
        switch vm.state.viewMode {
        case .list:
            fileListView(slot: slot)?.focusFirstSelectableRow(toLast: toLast)
        case .grid:
            fileGridView(slot: slot)?.focusFirstSelectableItem(toLast: toLast)
        }
    }

    /// 搜索框 Enter：打开结果。无选中时先落到第一项再打开，避免「回车没反应」
    func paneToolbarDidRequestOpenResult(_ toolbar: PaneToolbar) {
        let slot = slotIndex(for: toolbar)
        let vm = viewModel(slot: slot)
        activatePane(slot: slot)
        // 空搜索词（含纯空白）时 Enter 不打开任何结果：清空搜索后列表会恢复全量，
        // 此时再落首项+打开会让「清空后回车」直接进入第一个文件夹。
        guard !vm.state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        if vm.selectedFiles.isEmpty {
            paneToolbarDidRequestMoveToResults(toolbar, toLast: false)
        }
        // 让步一帧：选中 → selectedFiles 是同步的，但视图选中态需先落地再打开
        DispatchQueue.main.async { [weak self] in
            self?.menuOpen(nil)
        }
    }

    func paneToolbar(_ toolbar: PaneToolbar, didClickPath path: String) {
        let vm = viewModel(slot: slotIndex(for: toolbar))
        vm.navigate(to: path)
    }

    // 任务 F10-10: 补实现查重/批量重命名回调（v0.6.6）
    // 修复问题17：PaneToolbarDelegate 协议提供了默认空实现，MainWindowController 未覆写，
    // 导致工具按钮点击查重扫描/批量重命名时无任何响应（菜单栏菜单可用，工具栏按钮不可用）
    func paneToolbarDidClickDedupScan(_ toolbar: PaneToolbar) {
        DuplicateScanWindowController.shared.showWindow()
    }

    func paneToolbarDidClickBatchRename(_ toolbar: PaneToolbar) {
        // 转发到现有 menuBatchRename 逻辑：需至少选中 2 个文件
        let selected = activePaneViewModel.selectedFiles
        guard selected.count >= 2 else {
            // 选中不足 2 个时提示用户（与 menuBatchRename 的 validateMenuItem 行为一致）
            FFGlassToast.show(kind: .info,
                                            title: "批量重命名",
                                            message: "请至少选中 2 个文件后再使用批量重命名。",
                                            scope: .window)
            return
        }
        menuBatchRename(nil)
    }
}

// MARK: - BreadcrumbBarDelegate

extension MainWindowController: BreadcrumbBarDelegate {
    func breadcrumbBar(_ bar: BreadcrumbBar, didSelectPath path: String) {
        let vm = viewModel(slot: slotIndex(for: bar))
        // BreadcrumbBar 按路径分隔符拆分后重组路径会丢失前导 "/"，
        // 此处补回前导斜杠以确保绝对路径正确
        let absolutePath = path.hasPrefix("/") ? path : "/" + path
        vm.navigate(to: absolutePath)
    }
}

// MARK: - NSSplitViewDelegate

extension MainWindowController: NSWindowDelegate {}

extension MainWindowController: NSSplitViewDelegate {
    /// 限制每个面板的最小坐标，防止工具栏元素重叠
    public func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        // 主 split view（sidebar + panes）：sidebar 最小 160（DESIGN-SPEC B-01）
        // 侧栏收起时放开到 0，否则分隔线推不到底（2026-10-19 #10）
        if splitView === mainSplitView {
            return sidebarMinWidthOverride ?? MainWindowController.sidebarMinWidth
        }
        // pane split view（left + right panes）：首选 400，窗口窄时软降到 360
        if splitView === paneSplitView {
            return FFPaneWidthMath.effectiveMin(total: splitView.bounds.width)
        }
        return proposedMinimumPosition
    }

    /// 限制每个面板的最大坐标，防止一个面板占据过多空间
    public func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        // 主 split view：sidebar 最大 280（DESIGN-SPEC B-01）
        if splitView === mainSplitView {
            return MainWindowController.sidebarMaxWidth
        }
        // pane split view：留出同样的最小宽度给另一个面板
        if splitView === paneSplitView {
            let totalWidth = splitView.bounds.width
            let minPane = FFPaneWidthMath.effectiveMin(total: totalWidth)
            return max(totalWidth - minPane, minPane)
        }
        return proposedMaximumPosition
    }

    /// 拖动时实时更新布局 + 记忆侧栏宽度
    public func splitViewDidResizeSubviews(_ notification: Notification) {
        // 触发布局更新
        if let splitView = notification.object as? NSSplitView {
            // A3：侧栏拖拽/接管重排期间只排下一拍；常规窗口缩放保留原有同步落位语义。
            if !isAdjustingPaneMode, !isRelayoutingDeck {
                splitView.window?.layoutIfNeeded()
            } else {
                splitView.window?.contentView?.needsLayout = true
            }
            // 分栏位置变化会改变标签组位置，实时重算。
            updateTabStripFrames()
            // Phase 3：宽度记忆只在用户拖拽松手时写（onResizeDragEnded），
            // 窗口缩放/单双切换/程序化 setPosition 都不写。
        }
    }
}

// MARK: - PaneSide

enum FFViewModePolicy {
    static func shouldApply(previous: ViewMode?, current: ViewMode) -> Bool {
        previous != current
    }
}

/// 只有影响列表内容的字段变化才整表 reload；选中变化交给列表自己处理。
enum FFPaneReloadPolicy {
    static func shouldReloadList(previous: PaneState?, current: PaneState) -> Bool {
        guard let previous else { return true }
        return previous.path != current.path
            || previous.files != current.files
            || previous.viewMode != current.viewMode
            || previous.searchQuery != current.searchQuery
            || previous.tagFilter != current.tagFilter
            || previous.sortField != current.sortField
            || previous.sortAscending != current.sortAscending
            || previous.groupBy != current.groupBy
    }
}

enum PaneSide: Hashable, CaseIterable {
    case left
    case right
}
