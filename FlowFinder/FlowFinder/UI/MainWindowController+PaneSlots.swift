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

    /// **真实存在**的物理面板容器数（`leftPaneContainer` / `rightPaneContainer` / `thirdPaneContainer`）。
    ///
    /// Plan 10C-R2 · T4.2：舞台侧 `visibleCapacity` 已按「380pt 下限 + 10pt 柄」动态给到最多 6 槽，
    /// 但**数据源**仍受物理容器约束 —— `viewModel(slot:)` / `tabsStore(slot:)` / `paneContainer(slot:)`
    /// 等访问器的 `default:` 一律回落到第三槽，一旦让 `activeSlots` 吐第 4 个槽，
    /// 槽 3 会拿到与槽 2 **同一个** 容器，两张卡正文当场串台。
    ///
    /// 因此这里把「写死 3」改成「按物理容器数解」，语义上是同一组数字，但扩容器时自动跟随：
    /// 以后给 `setupUI` 补第 4/5 套三件套，本属性立刻变 4/5，无需再改这一层。
    /// **W8-1.2**：上限从 3 槽扩到 **4 槽**（按需懒创建 —— 启动只建 1 槽，
    /// 升栏时才补建，绝不为「可能的第 4 栏」预建一套完整三件套）。
    ///
    /// 语义仍是「有多少个真实可用的物理容器」，扩容器时这里自动跟随。
    var deckPhysicalContainerCount: Int {
        [0, 1, 2, 3].reduce(into: 0) { count, slot in
            if paneContainer(slot: slot) != nil { count += 1 }
        }
    }

    /// 动态物理容器池槽位（不再写死 [0,1,2]）：按真实拥有的容器枚举。
    var allPaneSlots: [Int] { Array(0..<max(1, deckPhysicalContainerCount)) }

    /// 本次渲染实际参与布局的槽位数。
    /// - 单栏模式：1（只有活动栏）
    /// - 卡片流接管：`min(舞台可见槽位, 物理容器数, 第三槽是否在用)`
    /// - 其余：2
    var activeSlotCount: Int { activeSlots.count }

    /// 参与本次渲染的槽位列表（顺序即左→右）。
    ///
    /// Plan 10C-R2 · T4.2：不再写死 `[0, 1, 2]` —— 上限取三者最小值：
    /// ① 舞台此刻能给几个槽（`cardDeck.metrics.visibleCount`，随窗宽动态）；
    /// ② 真实物理容器数（`deckPhysicalContainerCount`，当前 3）；
    /// ③ 第三槽是否真的在用（未 engaged 时只到 2）。
    /// 超出上限的可见卡不会有数据源，正文如实显示「点按此卡切到该标签」占位说明，
    /// **绝不复用同一个容器**（否则两张卡正文串台）。
    var activeSlots: [Int] {
        if isSinglePaneMode { return [slot(for: activePane)] }
        let physical = deckPhysicalContainerCount
        guard deckTakeoverApplied else { return Array(0..<max(1, min(2, physical))) }
        let slots = cardDeck.metrics.visibleCount >= 3 ? 3 : 2
        let capped = min(slots, physical)
        if capped >= 3, !isThirdSlotEngaged { return [0, 1] }
        return Array(0..<max(1, capped))
    }

    // MARK: 委托反查

    /// 工具栏 → 槽位。第三栏的工具栏与右栏同为 `.right` 语义，只能按实例比对。
    func slotIndex(for toolbar: PaneToolbar) -> Int {
        if toolbar === leftPaneToolbar { return 0 }
        if toolbar === rightPaneToolbar { return 1 }
        if toolbar === thirdPaneToolbar { return 2 }
        // P2-10：第四槽工具栏必须反查回槽位 3（旧实现落到 default → activePane 的 0/1，
        // 第四卡工具栏动作会打到另一张卡上）。
        if toolbar === fourthPaneToolbar { return 3 }
        return slot(for: activePane)
    }

    /// 面包屑 → 槽位。
    func slotIndex(for bar: BreadcrumbBar) -> Int {
        if bar === leftBreadcrumbBar { return 0 }
        if bar === rightBreadcrumbBar { return 1 }
        if bar === thirdBreadcrumbBar { return 2 }
        // P2-10：第四槽面包屑反查槽位 3。
        if bar === fourthBreadcrumbBar { return 3 }
        return slot(for: activePane)
    }

    // MARK: 槽位访问器

    func viewModel(slot: Int) -> PaneViewModel {
        switch slot {
        case 0: return leftPaneViewModel
        case 1: return rightPaneViewModel
        case 2: return thirdPaneViewModel
        // **W9-1.3**：第 4 槽独立 viewModel，绝不回落第三槽（会正文串台）。
        default: return fourthPaneViewModel
        }
    }

    func tabsStore(slot: Int) -> PaneTabsStore? {
        switch slot {
        case 0: return leftTabsStore
        case 1: return rightTabsStore
        case 2: return thirdTabsStore
        default: return fourthTabsStore
        }
    }

    func contentHost(slot: Int) -> FFPaneContentHostView? {
        switch slot {
        case 0: return leftContentHost
        case 1: return rightContentHost
        case 2: return thirdContentHost
        default: return fourthContentHost
        }
    }

    func paneContainer(slot: Int) -> NSView? {
        switch slot {
        case 0: return leftPaneContainer
        case 1: return rightPaneContainer
        case 2: return thirdPaneContainer
        // **W8-1.2**：第 4 槽**绝不**回落到第三槽（那会让两张卡共用容器、正文串台）。
        // 懒创建尚未发生时返回 nil —— 调用方按「无容器」处理，`deckPhysicalContainerCount`
        // 也只会数到真实存在的数量，不会虚报 4 槽。
        case 3: return fourthPaneContainer
        default: return nil
        }
    }

    /// **W8-1.2**：按需创建第 4 槽容器（升到 4 栏前调用；幂等）。
    func ensureFourthPaneContainer() {
        guard fourthPaneContainer == nil else { return }
        fourthPaneContainer = createPaneContainer(side: .right, slotIndex: 3)
    }

    func paneWrapper(slot: Int) -> NSView? {
        switch slot {
        case 0: return leftPaneWrapper
        case 1: return rightPaneWrapper
        case 2: return thirdPaneWrapper
        default: return fourthPaneWrapper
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
        case 2: return thirdFileListView
        default: return fourthFileListView
        }
    }

    func fileGridView(slot: Int) -> FileGridView? {
        switch slot {
        case 0: return leftFileGridView
        case 1: return rightFileGridView
        case 2: return thirdFileGridView
        default: return fourthFileGridView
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
        case 2: return thirdPaneToolbar
        // P2-10：第四槽独立工具栏（旧实现 default 回落第三槽，第四卡操作串台）。
        case 3: return fourthPaneToolbar
        default: return nil
        }
    }

    func breadcrumbBar(slot: Int) -> BreadcrumbBar? {
        switch slot {
        case 0: return leftBreadcrumbBar
        case 1: return rightBreadcrumbBar
        case 2: return thirdBreadcrumbBar
        // P2-10：第四槽独立面包屑。
        case 3: return fourthBreadcrumbBar
        default: return nil
        }
    }

    func terminalDrawer(slot: Int) -> FFTerminalDrawerView? {
        switch slot {
        case 0: return leftTerminalDrawer
        case 1: return rightTerminalDrawer
        case 2: return thirdTerminalDrawer
        case 3: return fourthTerminalDrawer
        default: return nil
        }
    }

    /// P2-9：指定槽位终端抽屉当前高度（未创建/默认时回退契约 136pt）。
    func terminalDrawerHeight(slot: Int) -> CGFloat {
        terminalDrawer(slot: slot)?.preferredHeight ?? FFDockLayoutContract.terminalDrawerHeight
    }

    /// P2-9：拖拽调高终端后的统一落位：更新高度约束 → 列表/网格避让 → 底坞偏移。
    func applyTerminalDrawerHeight(_ height: CGFloat, slot: Int) {
        let clamped = min(max(height, FFTerminalDrawerView.minPreferredHeight),
                          FFTerminalDrawerView.maxPreferredHeight)
        terminalDrawerHeightConstraints[slot]?.constant = clamped
        let barHeight = FFUnifiedDockMetrics.height(for: windowDockCoordinator.model.state)
        let open = isTerminalOpen(slot: slot)
        fileListView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight,
                                                           terminalOpen: open,
                                                           terminalHeight: clamped)
        fileGridView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight,
                                                           terminalOpen: open,
                                                           terminalHeight: clamped)
        refreshWindowDock()
        paneContainer(slot: slot)?.needsLayout = true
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
    ///
    /// **Plan 10C · T2：焦点链单源化。**
    ///
    /// 旧实现的缺陷（真机 26120901）：点右卡文件列表内容区后，卡头焦点框与底坞焦点态
    /// 全部卡死在旧卡 —— 因为这里只写 `activePaneSlot` 与面板描边，从未通知 `cardDeck`
    /// 换焦点卡；而 `isDockSlotFocused(_:)` 读的正是 `cardDeck.focusedCardIDForQA`。
    ///
    /// 现在：先由 `slot` 反查**此刻渲染着这个槽位的那张卡**的 cardID，再统一走
    /// `applyCardFocus(cardID:)` 这唯一聚焦入口（它内部已串起 `cardDeck.focusedSlot`、
    /// 卡片 `isFocused`、顶栏药丸、`activePaneSlot`、键盘焦点与 `syncAllBottomDockFocusStates`）。
    ///
    /// 防重入：`applyCardFocus` 内部会回调 `selectTab` → 列表重新载入 → 可能再次触发
    /// `onActivatePane`。用 `isApplyingPaneFocus` 闸住第二次进入，否则会无限递归。
    func activatePane(slot: Int) {
        guard !isApplyingPaneFocus else { return }
        // 焦点卡已经就是该槽位正在渲染的卡：只补面板视觉，不必再走整条聚焦链
        // （否则每次点击列表都会重排视口、把滚动位置弹回顶部）。
        if let cardID = renderedCardID(slot: slot), let focused = cardDeck.focusedCardIDForQA,
           cardID == focused, activePaneSlot == slot {
            refreshWindowDock()
            syncAllBottomDockFocusStates()
            return
        }
        isApplyingPaneFocus = true
        defer { isApplyingPaneFocus = false }
        let previousSlot = activePaneSlot
        _ = previousSlot
        if let cardID = renderedCardID(slot: slot) {
            // 唯一聚焦入口：卡片焦点框 / 顶栏药丸 / activePaneSlot / 底坞焦点态一次同步。
            applyCardFocus(cardID: cardID)
        } else {
            // 该槽位此刻没有卡片（工具卡 / 尚未布局完成）：退回纯面板语义。
            activePaneSlot = slot
            updateActivePaneVisual()
            refreshWindowDock()
            syncAllBottomDockFocusStates()
        }
    }

    /// 该槽位此刻正在渲染的卡片 id（按物理容器绑定的标签反查）。
    ///
    /// 与 `containerSlot(forCardID:)` 互为逆运算：那个回答「这张卡渲染在哪个槽」，
    /// 这个回答「这个槽渲染的是哪张卡」。两者必须成对使用，否则焦点会落到**归属**
    /// 槽位而不是**渲染**槽位（同侧双卡同屏时报的就是这个错）。
    func renderedCardID(slot: Int) -> UUID? {
        if isCardDeckTakeoverOn, let bound = boundTabID(slot: slot) { return bound }
        guard let store = tabsStore(slot: slot) else { return nil }
        return store.active.id
    }

    /// 槽位版双击（普通目录 → 该槽 viewModel 导航；包/应用/文件 → 预览或系统打开）。
    func handleDoubleClick(_ entry: FileEntry, slot: Int) {
        let isPackage = NSWorkspace.shared.isFilePackage(atPath: entry.path)
        FFDebug.log("[OPEN] handleDoubleClick slot=\(slot) name=\(entry.name) path=\(entry.path) isDir=\(entry.isDirectory) isPackage=\(isPackage)")
        if entry.isDirectory && !isPackage {
            viewModel(slot: slot).navigate(to: entry.path)
        } else {
            let url = URL(fileURLWithPath: entry.path)
            if !isPackage && FFPreviewCapability.canPreviewInApp(url: url) {
                activePaneSlot = slot
                _ = openPreviewCardForDoubleClick(url: url)
            } else {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// 槽位版选中变化：详情栏 + 预览联动都按槽位取宿主。
    func handleSelectionChanged(slot: Int, files: [FileEntry]) {
        selectionChangeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refreshPreviewForSelection(slot: slot, files: files)
            self.refreshWindowDock()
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
        // Wave 1：底坞位置由窗口级协调器按 `dockBottomOffset(terminalOpen:)` 直接算，
        // 这里只需刷新列表避让并让协调器重排一次。
        let barHeight = FFUnifiedDockMetrics.height(for: windowDockCoordinator.model.state)
        let terminalHeight = drawer.preferredHeight
        fileListView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open,
                                                           terminalHeight: terminalHeight)
        fileGridView(slot: slot)?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open,
                                                           terminalHeight: terminalHeight)
        refreshWindowDock()
        if animated, let host = paneContainer(slot: slot) {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                host.needsLayout = true
            }
        } else {
            paneContainer(slot: slot)?.needsLayout = true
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

// MARK: - Plan 10B · T2 底坞焦点单源同步

extension MainWindowController {
    /// **唯一**底坞焦点同步入口（Plan 10B · T2）。
    ///
    /// 不变量（由 `FFPlan10BBottomDockAndPolishTests` 钉死）：
    /// 1. 任意时刻全窗最多 **1 张**目录卡的底坞处于聚焦态；
    /// 2. 该卡必定就是 `cardDeck.focusedSlot` 指向的那张；
    /// 3. 焦点切到工具卡（设置 / 搜索 / 新建 / 插件…）时，全部目录卡底坞即时收回紧凑态。
    ///
    /// **单真源纪律**：本函数不自己算焦点、也不直接写 `dockModel.setState`，
    /// 一律转交给既有的唯一通道 `ExpandableDetailsBar.setDockFocused(_:)` ——
    /// 那里的判据 `isDockSlotFocused(_:)` 已经是「焦点卡是不是目录卡、且这个槽位
    /// 正在渲染它」的唯一真源。
    ///
    /// 为什么仍然需要这个入口：`updateActivePaneVisual()` 只在**面板焦点**变化时被调，
    /// 而「切标签 / 切工具卡 / 新建关闭卡」走的是 `syncDeckCards`，那条路径不会经过
    /// 面板焦点逻辑。两处都必须落到同一个 `setDockFocused`，焦点才不会反置。
    /// Wave 1：本函数保留为**唯一公开入口**，但内部已收成一次窗口级刷新。
    ///
    /// 旧实现逐槽下发 `setDockFocused(force: true)`，本质是在解决「三份实例各自记一份
    /// 焦点」的双写问题。现在全窗只有一份 model、一个宿主，焦点本身就是卡片流真源
    /// （`cardDeck.focusedCardIDForQA`），不存在需要「同步」的第二份状态。
    func syncAllBottomDockFocusStates() {
        refreshWindowDock()
    }

    /// 该槽位的活动标签是不是一张目录卡。
    ///
    /// 注：`isDockSlotFocused` 用的是卡片模型（更权威），本函数只作为它的**测试替身**
    /// 与诊断口径存在，生产路径不依赖它。
    static func isFolderCardAtFocus(slot: Int, controller: MainWindowController) -> Bool {
        guard let tab = controller.tabsStore(slot: slot)?.active else { return false }
        if case .files = tab.content { return true }
        return false
    }
}
