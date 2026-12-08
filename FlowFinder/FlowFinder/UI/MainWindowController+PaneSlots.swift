import AppKit

// MARK: - N03（2026-12-02）三栏容器池：槽位层
//
// 设计取舍：`PaneSide` 保持二元不动。全仓有 200+ 处 `side == .left`、5 处穷举 switch、
// `PaneSide.allCases` 6 处，加第三个 case 会让所有「遍历两侧」的地方凭空多出幽灵栏。
// 第三栏改用**槽位索引 2** 表达：槽位 0 = 左栏、1 = 右栏、2 = 第三栏。
// `side` 版访问器全部保留为薄包装（side 0/1 一一对应），既有调用点零改动。
//
// 槽位 2 只在「卡片流接管 + 舞台放得下 3 张卡」时参与渲染，但它的容器、视图模型、
// 标签库在窗口初始化时就已经建好——中途创建会让 PaneStore 的 previous 记账断档。
extension MainWindowController {

    // MARK: 槽位映射

    /// side → 槽位（.left = 0，.right = 1）。
    func slot(for side: PaneSide) -> Int {
        side == .left ? 0 : 1
    }

    /// 槽位 → side。槽位 2 沿用 `.right` 的行为分支（工具栏 / 面包屑 / 拖放都按右栏语义走）。
    func side(forSlot slot: Int) -> PaneSide {
        slot == 0 ? .left : .right
    }

    /// 当前活动槽位（活动面板是第三栏时返回 2）。
    var activeSlot: Int {
        get { activePaneSlot }
        set { activePaneSlot = newValue }
    }

    /// 活动槽位的真源：`activePane` 只认 0/1，第三栏单独记。
    /// 两者必须互斥——写一边就把另一边归位，避免出现「活动面板是右栏、活动槽位是 2」。
    var activePaneSlot: Int {
        get { thirdPaneActive ? 2 : slot(for: activePane) }
        set {
            if newValue == 2 {
                thirdPaneActive = true
            } else {
                thirdPaneActive = false
                activePane = side(forSlot: newValue)
            }
        }
    }

    /// 第三槽是否「真的被用起来了」。
    ///
    /// 第三槽的标签库在窗口初始化时就建好（PaneStore 需要连续记账），它自带一个
    /// `isAutoCreatedDefault` 的默认标签。若不加这道闸，任何窗口都会凭空多出第 6 张卡
    /// （实测：双栏 5 张卡的夹具在卡片流里变成 6 张，两条轨道守护测试直接判红）。
    /// 判定口径：标签数 > 1，或唯一那个标签已被用户导航成真实标签。
    var isThirdSlotEngaged: Bool {
        guard let store = thirdTabsStore else { return false }
        if store.tabs.count > 1 { return true }
        return !store.active.isAutoCreatedDefault
    }

    /// 本次渲染实际参与布局的槽位数。
    /// - 单栏模式：1（只有活动栏）
    /// - 卡片流接管、舞台放得下 3 张、且第三槽真的在用：3
    /// - 其余：2
    var activeSlotCount: Int {
        if isSinglePaneMode { return 1 }
        if deckTakeoverApplied, cardDeck.metrics.visibleCount >= 3, isThirdSlotEngaged { return 3 }
        return 2
    }

    /// 参与本次渲染的槽位列表（顺序即左→右）。
    var activeSlots: [Int] {
        if isSinglePaneMode { return [slot(for: activePane)] }
        if deckTakeoverApplied, cardDeck.metrics.visibleCount >= 3, isThirdSlotEngaged { return [0, 1, 2] }
        return [0, 1]
    }

    // MARK: 委托反查

    /// 工具栏 → 槽位。第三栏的工具栏与右栏同为 `.right` 语义，只能按实例比对。
    func slotIndex(for toolbar: PaneToolbar) -> Int {
        if toolbar === leftPaneToolbar { return 0 }
        if toolbar === rightPaneToolbar { return 1 }
        if toolbar === thirdPaneToolbar { return 2 }
        return slot(for: activePane)
    }

    /// 面包屑 → 槽位。
    func slotIndex(for bar: BreadcrumbBar) -> Int {
        if bar === leftBreadcrumbBar { return 0 }
        if bar === rightBreadcrumbBar { return 1 }
        if bar === thirdBreadcrumbBar { return 2 }
        return slot(for: activePane)
    }

    // MARK: 槽位访问器

    func viewModel(slot: Int) -> PaneViewModel {
        switch slot {
        case 0: return leftPaneViewModel
        case 1: return rightPaneViewModel
        default: return thirdPaneViewModel
        }
    }

    func tabsStore(slot: Int) -> PaneTabsStore? {
        switch slot {
        case 0: return leftTabsStore
        case 1: return rightTabsStore
        default: return thirdTabsStore
        }
    }

    func contentHost(slot: Int) -> FFPaneContentHostView? {
        switch slot {
        case 0: return leftContentHost
        case 1: return rightContentHost
        default: return thirdContentHost
        }
    }

    func paneContainer(slot: Int) -> NSView? {
        switch slot {
        case 0: return leftPaneContainer
        case 1: return rightPaneContainer
        default: return thirdPaneContainer
        }
    }

    func paneWrapper(slot: Int) -> NSView? {
        switch slot {
        case 0: return leftPaneWrapper
        case 1: return rightPaneWrapper
        default: return thirdPaneWrapper
        }
    }

    func deckHandoff(slot: Int) -> FFDeckContentHandoff {
        switch slot {
        case 0: return leftDeckHandoff
        case 1: return rightDeckHandoff
        default: return thirdDeckHandoff
        }
    }

    func fileListView(slot: Int) -> FileListView? {
        switch slot {
        case 0: return leftFileListView
        case 1: return rightFileListView
        default: return thirdFileListView
        }
    }

    func fileGridView(slot: Int) -> FileGridView? {
        switch slot {
        case 0: return leftFileGridView
        case 1: return rightFileGridView
        default: return thirdFileGridView
        }
    }

    func detailsBar(slot: Int) -> ExpandableDetailsBar? {
        switch slot {
        case 0: return leftDetailsBar
        case 1: return rightDetailsBar
        default: return thirdDetailsBar
        }
    }

    func titleHeader(slot: Int) -> FFPaneTitleHeaderView? {
        switch slot {
        case 0: return leftTitleHeader
        case 1: return rightTitleHeader
        default: return thirdTitleHeader
        }
    }

    func titleHeaderHeightConstraint(slot: Int) -> NSLayoutConstraint? {
        switch slot {
        case 0: return leftTitleHeaderHeight
        case 1: return rightTitleHeaderHeight
        default: return thirdTitleHeaderHeight
        }
    }

    func paneToolbar(slot: Int) -> PaneToolbar? {
        switch slot {
        case 0: return leftPaneToolbar
        case 1: return rightPaneToolbar
        default: return thirdPaneToolbar
        }
    }

    func breadcrumbBar(slot: Int) -> BreadcrumbBar? {
        switch slot {
        case 0: return leftBreadcrumbBar
        case 1: return rightBreadcrumbBar
        default: return thirdBreadcrumbBar
        }
    }

    func toolsModule(slot: Int) -> FFToolsModuleCoordinator? {
        switch slot {
        case 0: return leftToolsModule
        case 1: return rightToolsModule
        default: return thirdToolsModule
        }
    }

    func toolsHost(slot: Int) -> NSView? {
        switch slot {
        case 0: return leftToolsHost
        case 1: return rightToolsHost
        default: return thirdToolsHost
        }
    }

    func terminalDrawer(slot: Int) -> FFTerminalDrawerView? {
        switch slot {
        case 0: return leftTerminalDrawer
        case 1: return rightTerminalDrawer
        default: return thirdTerminalDrawer
        }
    }

    /// 槽位 → PaneStore（已渲染状态记账）。
    func paneStore(slot: Int) -> PaneStore {
        paneCoordinator.store(forSlot: slot)
    }

    // MARK: 每槽渲染记账（W01 · Plan 08：统一为 [Int: X]，槽位 2 不再走影子字段）

    func renderedState(slot: Int) -> PaneState? { renderedStatesBySlot[slot] }

    func setRenderedState(_ state: PaneState, slot: Int) { renderedStatesBySlot[slot] = state }

    func appliedViewMode(slot: Int) -> ViewMode? { appliedViewModesBySlot[slot] }

    func setAppliedViewMode(_ mode: ViewMode, slot: Int) { appliedViewModesBySlot[slot] = mode }

    func tagCountSignature(slot: Int) -> String? { tagCountSignaturesBySlot[slot] }

    func setTagCountSignature(_ signature: String, slot: Int) { tagCountSignaturesBySlot[slot] = signature }

    func titleScrollOffset(slot: Int) -> CGFloat { titleScrollOffsetsBySlot[slot] ?? 0 }

    func setTitleScrollOffset(_ offset: CGFloat, slot: Int) { titleScrollOffsetsBySlot[slot] = offset }

    func boundTabID(slot: Int) -> UUID? { boundTabIDsBySlot[slot] }

    func setBoundTabID(_ id: UUID?, slot: Int) { boundTabIDsBySlot[slot] = id }

    func isTerminalOpen(slot: Int) -> Bool { terminalOpenBySlot[slot] ?? false }

    /// **W01 唯一解析函数**：反查「此刻真正渲染着 `cardID` 的物理容器槽位」。
    ///
    /// 为什么不能只靠 `locateCardSlot`：那个函数回答的是「这张卡**归属**哪个标签库」
    /// （槽位 0/1/2 谁拥有它的 PaneTabSession），而物理容器是**按可见顺序动态复用**的
    /// （见 `handOffPaneContainers`：第 i 张可见文件卡 → 槽位 i，与它属于哪一侧无关）。
    /// 两者在「同侧两张卡同屏」时必然分叉：第 2 张卡归属槽位 0、却渲染在槽位 1。
    /// 卡头按钮若按归属槽位取 viewModel，就会去操作第 1 张卡的面板 —— B01 的根因。
    ///
    /// 判定顺序（先问渲染、再退归属）：
    /// 1. 绑定记账：哪一槽的 `boundTabID` 正是它；
    /// 2. 可见卡顺序：它在 `visibleCardViews` 里排第 i，就落在第 i 个有文件卡的槽位；
    /// 3. 兜底：归属槽位（工具卡 / 尚未布局完成的瞬间）。
    func containerSlot(forCardID cardID: UUID) -> Int? {
        for slot in [0, 1, 2] where boundTabID(slot: slot) == cardID { return slot }
        if let track = cardDeck.cards.firstIndex(where: { $0.id == cardID }),
           let offset = cardDeck.visibleCardViews.firstIndex(where: { $0.cardIDForTesting == cardID }) {
            let fileTracks = cardDeck.trackWindow.slots.filter { index in
                cardDeck.cards.indices.contains(index) && !Self.isToolCardKind(cardDeck.cards[index].kind)
            }
            if fileTracks.contains(track) { return offset }
        }
        return locateCardSlot(cardID)?.slot
    }

    /// B01（Plan 08 · M4）：卡头动作的唯一定位出口。
    ///
    /// 卡头按钮（视图 / 分组 / 更多 / 终端 / 面包屑 / 插件药丸）都必须按
    /// 「**此刻真正渲染着这张卡的物理容器槽位**」出手，而不是「这张卡归属哪个标签库」。
    /// 同侧双卡同屏时两者必然分叉：第 2 张卡归属槽位 0、却渲染在槽位 1 ——
    /// 按归属槽位取 viewModel 就会去操作第 1 张卡的面板（B01 的根因）。
    func cardActionSlot(_ id: UUID) -> Int? {
        containerSlot(forCardID: id) ?? locateCardSlot(id)?.slot
    }
}
// MARK: - N03 槽位化动作入口
//
// 既有 `side:` 入口全部保留（200+ 调用点零改动），但槽位 2 必须走这些 slot 版本：
// 第三栏的工具栏 / 列表回调如果继续捕获 `side`（= .right），点击会落到右栏的
// viewModel 上，表现为「点第三张卡，第二张卡跳目录」。所以容器内部一律捕获 slotIndex。
extension MainWindowController {

    /// 把某个槽位设为活动面板（槽位 2 走 thirdPaneActive，不动 PaneSide 二元语义）。
    func activatePane(slot: Int) {
        let previousSlot = activePaneSlot
        activePaneSlot = slot
        if previousSlot != slot {
            leftToolsModule?.closeIfActivePaneChanged()
            rightToolsModule?.closeIfActivePaneChanged()
            thirdToolsModule?.closeIfActivePaneChanged()
        }
        updateActivePaneVisual()
        updateDockVisibility()
    }

    /// 槽位版双击（目录 → 该槽 viewModel 导航；文件 → 系统打开）。
    func handleDoubleClick(_ entry: FileEntry, slot: Int) {
        if entry.isDirectory {
            viewModel(slot: slot).navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    /// 槽位版选中变化：详情栏 + 预览联动都按槽位取宿主。
    func handleSelectionChanged(slot: Int, files: [FileEntry]) {
        selectionChangeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refreshPreviewForSelection(slot: slot, files: files)
            self.detailsBar(slot: slot)?.update(with: files)
        }
        selectionChangeWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    /// 槽位版视图模式切换。
    func updateViewMode(slot: Int, mode: ViewMode) {
        let listView = fileListView(slot: slot)
        let gridView = fileGridView(slot: slot)
        switch mode {
        case .list:
            listView?.isHidden = false
            Self.moveFocusOff(window: window, from: gridView, to: listView?.keyFocusTarget)
            gridView?.isHidden = true
            listView?.reloadData()
        case .grid:
            gridView?.isHidden = false
            Self.moveFocusOff(window: window, from: listView, to: gridView?.keyFocusTarget)
            listView?.isHidden = true
            gridView?.reloadData()
        }
        buildKeyViewLoops()
        refreshInitialFirstResponder()
    }

    /// 槽位版标题区滚动（写槽位记账，不再直接写 [PaneSide: CGFloat]）。
    func updateTitleScroll(slot: Int, offset: CGFloat) {
        let distance = abs(offset)
        setTitleScrollOffset(distance, slot: slot)
        refreshTitleHeaderMode(slot: slot)
        updateCardHeaderCompaction(slot: slot, offset: distance, maxOffset: nil)
    }

    func updateTitleScroll(slot: Int, offset: CGFloat, maxOffset: CGFloat) {
        let distance = abs(offset)
        setTitleScrollOffset(distance, slot: slot)
        refreshTitleHeaderMode(slot: slot)
        updateCardHeaderCompaction(slot: slot, offset: distance, maxOffset: maxOffset)
    }

    /// 槽位版卡头紧凑态推进（接管期按槽位标签的卡片推进状态机）。
    ///
    /// W01（Plan 08 · M3）：三槽彻底同构 —— 状态机 / 认领卡 / 认领目录全部落在
    /// `[Int: X]` 字典里，不再有 `slot == 2 ? third : side` 的分叉分支。
    /// 那条分支正是「第三槽永远读到上一张卡旧态」的入口。
    /// `now` 取 `TimeInterval`（systemUptime），不是 Date。
    func updateCardHeaderCompaction(slot: Int,
                                    offset: CGFloat,
                                    maxOffset: CGFloat?,
                                    now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard deckTakeoverApplied,
              let activeID = tabsStore(slot: slot)?.active.id,
              let card = cardDeck.cardView(for: activeID) else { return }
        var state = cardHeaderScrollStatesBySlot[slot] ?? FFCardHeaderScrollState()
        var didReset = false
        // T00b（Plan 07）：换标签/换卡 **或** 同标签内换目录都必须复位卡头。
        let currentPath = tabsStore(slot: slot)?.active.state.path ?? ""
        if cardHeaderStateOwnersBySlot[slot] != activeID || cardHeaderStatePathsBySlot[slot] != currentPath {
            cardHeaderStateOwnersBySlot[slot] = activeID
            cardHeaderStatePathsBySlot[slot] = currentPath
            state.reset(at: now)
            didReset = true
        }
        _ = state.update(offset: offset,
                         maxOffset: maxOffset ?? .greatestFiniteMagnitude,
                         at: now)
        cardHeaderScrollStatesBySlot[slot] = state
        if didReset || state.isCompact != card.isCompactHeader {
            card.setCompactHeader(state.isCompact)
        }
    }

    /// E00 测试入口（槽位版）：把状态机复位到「已认领当前活动卡 + 冷却已过」。
    func resetCardHeaderScrollStateForTesting(slot: Int, at now: TimeInterval) {
        cardHeaderStateOwnersBySlot[slot] = tabsStore(slot: slot)?.active.id
        cardHeaderStatePathsBySlot[slot] = tabsStore(slot: slot)?.active.state.path ?? ""
        var state = FFCardHeaderScrollState()
        state.reset(at: now - FFMotionTokens.headerCompactCooldown * 2)
        cardHeaderScrollStatesBySlot[slot] = state
    }

    /// T00b（Plan 07）：把某张卡**所在渲染槽位**的卡头状态机强制复位为展开态。
    ///
    /// 为什么必须连状态机一起复位：卡片自己 `setCompactHeader(false)` 只是把这一刻的头高改回去，
    /// 下一个滚动采样（同一次 layout 回调）若还带着 isCompact == true，就会立刻把它再收起来 ——
    /// 真机表现就是「点一下卡头闪一下大标题又没了」。
    ///
    /// W01（Plan 08 · M3）：定位改用 `containerSlot(forCardID:)`。旧写法按标签归属槽位取
    /// 状态机，同侧双卡同屏时会把**另一张卡**的状态机复位掉，本人这张仍停在紧凑态。
    func expandCardHeader(_ cardID: UUID) {
        guard let slot = containerSlot(forCardID: cardID) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var state = cardHeaderScrollStatesBySlot[slot] ?? FFCardHeaderScrollState()
        state.forceExpand(at: now)
        cardHeaderScrollStatesBySlot[slot] = state
        cardHeaderStatePathsBySlot[slot] = tabsStore(slot: slot)?.active.state.path ?? ""
        cardDeck.cardView(for: cardID)?.setCompactHeader(false)
    }

    /// 槽位版标题区模式刷新。
    func refreshTitleHeaderMode(slot: Int) {
        guard let header = titleHeader(slot: slot),
              let height = titleHeaderHeightConstraint(slot: slot) else { return }
        if deckTakeoverApplied {
            height.constant = 0
            header.setCollapsed(true)
            header.isHidden = true
            return
        }
        let content = tabsStore(slot: slot)?.active.content ?? .files
        let mode = FFTitleHeaderPolicy.mode(content: content,
                                            isSinglePane: isSinglePaneMode,
                                            scrollOffset: titleScrollOffset(slot: slot))
        height.constant = FFTitleHeaderPolicy.height(for: mode)
        header.setCollapsed(mode == .collapsed)
        header.isHidden = (mode == .hidden)
    }

    /// 槽位版底坞动作。
    func dockOpen(slot: Int) {
        activatePane(slot: slot)
        guard let entry = viewModel(slot: slot).selectedFiles.first else { return }
        if entry.isDirectory {
            viewModel(slot: slot).navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    func dockCopy(slot: Int) {
        activatePane(slot: slot)
        menuCopy(nil)
    }

    func dockMove(slot: Int) {
        activatePane(slot: slot)
        menuMoveToOther(nil)
    }

    func dockMore(slot: Int, anchor: NSView) {
        activatePane(slot: slot)
        let menu = NSMenu()
        let trash = NSMenuItem(title: "移到废纸篓", action: #selector(menuMoveToTrash(_:)), keyEquivalent: "")
        trash.target = self
        menu.addItem(trash)
        let copyPaths = NSMenuItem(title: "拷贝路径", action: #selector(menuCopyPaths(_:)), keyEquivalent: "")
        copyPaths.target = self
        menu.addItem(copyPaths)
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: anchor.bounds.maxY + 4),
                   in: anchor)
    }

    func detailsBarBottomConstraint(slot: Int) -> NSLayoutConstraint? {
        switch slot {
        case 0: return leftDetailsBarBottomConstraint
        case 1: return rightDetailsBarBottomConstraint
        default: return thirdDetailsBarBottomConstraint
        }
    }

    /// 槽位版终端抽屉开合。
    ///
    /// B01（Plan 08 · M4）真实缺陷修复：旧实现只写 `drawer.isHidden = !open`，
    /// **从未调用 `drawer.open(at:)` 启动 PTY shell** —— 于是抽屉「打开」后是一片空白，
    /// 用户在卡头点 `>_` 看到一条空栏，判定「终端完全不可用」。
    /// 现在：打开时先取本槽当前目录并真正拉起 shell，再把抽屉提到容器最上层
    /// （旧实现被 `contentHost` 盖住，只有一条缝露出来）。
    func setTerminalDrawerOpen(_ open: Bool, forSlot slot: Int, animated: Bool = true) {
        terminalOpenBySlot[slot] = open
        guard let drawer = terminalDrawer(slot: slot) else { return }
        let home = viewModel(slot: slot).state.path
        if open {
            drawer.open(at: home.isEmpty ? NSHomeDirectory() : home)
            drawer.isHidden = false
            if let container = paneContainer(slot: slot) {
                container.addSubview(drawer, positioned: .above, relativeTo: nil)
            }
        } else {
            drawer.close()
            drawer.isHidden = true
        }
        detailsBarBottomConstraint(slot: slot)?.constant = -FFDockLayoutContract.dockBottomOffset(terminalOpen: open)
        let barHeight = detailsBar(slot: slot)?.currentHeight ?? 0
        fileListView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open)
        fileGridView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open)
        if animated, let host = paneContainer(slot: slot) {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                host.layoutSubtreeIfNeeded()
            }
        } else {
            paneContainer(slot: slot)?.layoutSubtreeIfNeeded()
        }
    }

    /// 槽位版终端工作目录同步。
    func syncTerminalDirectory(_ path: String, slot: Int) {
        guard let drawer = terminalDrawer(slot: slot), !path.isEmpty else { return }
        drawer.syncDirectory(path)
    }

    /// 槽位版预览联动（第三栏预览不在本轮范围，槽位 0/1 与原行为一致）。
    func refreshPreviewForSelection(slot: Int, files: [FileEntry]) {
        refreshPreviewForSelection(side: side(forSlot: slot), files: files)
    }

    // MARK: - P01（2026-12-03）视图 → 槽位反查

    /// 视图 → 所属槽位。
    ///
    /// 卡片自带的 AppKit 工具页宿主（标签管理 / 任务中心 / 欢迎页）既不在
    /// leftContentHost 也不在 rightContentHost 之列，工具页不能再靠那两个属性反推栏位。
    /// 这里沿 superview 链向上走，命中某个槽位的 paneContainer / contentHost 就返回该槽位；
    /// 都没有则返回 nil（工具页据此降级为「无上下文」）。
    func paneSlot(containingView view: NSView?) -> Int? {
        guard var node = view else { return nil }
        let containers: [(Int, NSView?)] = [0, 1, 2].map { ($0, paneContainer(slot: $0)) }
        let hosts: [(Int, NSView?)] = [0, 1, 2].map { ($0, contentHost(slot: $0)) }
        var guardRounds = 0
        while guardRounds < 64 {
            for (slot, container) in containers where container === node { return slot }
            for (slot, host) in hosts where host === node { return slot }
            guard let parent = node.superview else { return nil }
            node = parent
            guardRounds += 1
        }
        return nil
    }
}
