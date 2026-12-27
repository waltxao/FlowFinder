import Cocoa
import Defaults
import UniformTypeIdentifiers

/// 02 终局：快照抓取节流门（同一 cardID ≥1.0s 或内容标脏才允许再次同步光栅化）。
struct FFSnapshotCaptureGate {
    static let minimumInterval: TimeInterval = 1.0
    private var lastCapture: [UUID: Date] = [:]
    private var dirtyIDs: Set<UUID> = []

    mutating func markDirty(_ id: UUID) {
        dirtyIDs.insert(id)
    }

    mutating func shouldCapture(cardID: UUID, now: Date) -> Bool {
        if dirtyIDs.contains(cardID) { return true }
        if let last = lastCapture[cardID],
           now.timeIntervalSince(last) < Self.minimumInterval {
            return false
        }
        return true
    }

    mutating func recordCapture(cardID: UUID, now: Date) {
        lastCapture[cardID] = now
        dirtyIDs.remove(cardID)
    }

    mutating func reset() {
        lastCapture.removeAll()
        dirtyIDs.removeAll()
    }
}

// MARK: - 标签页集成（2026-10-18 #7）

extension MainWindowController: PaneTabStripDelegate {

    // MARK: 初始化

    /// 在两侧面板创建完成后建立标签集合（每个面板至少一个标签）
    func installTabStrips() {
        guard leftTabsStore == nil else { return }
        // 面板初始标签是自动默认标签：用户从未主动开过它，双→单收拢时应
        // 与折叠后补位的默认标签一样被丢弃，否则首次收拢会出现两个同路径标签。
        // 一旦用户导航（updateActiveState 检测到 path 变化）就转为真实标签。
        // 拖出新窗口的路径会 replaceAll 成被拖走的真实标签，不受此标记影响。
        var leftInitial = PaneTabSession(state: leftPaneViewModel.captureSession())
        leftInitial.isAutoCreatedDefault = true
        var rightInitial = PaneTabSession(state: rightPaneViewModel.captureSession())
        rightInitial.isAutoCreatedDefault = true
        leftTabsStore = PaneTabsStore(initial: leftInitial)
        rightTabsStore = PaneTabsStore(initial: rightInitial)
        // N03：第三栏的标签库同批建好（不进顶栏标签条，只供药丸 / 卡头 / 容器换绑用）。
        var thirdInitial = PaneTabSession(state: thirdPaneViewModel.captureSession())
        thirdInitial.isAutoCreatedDefault = true
        thirdTabsStore = PaneTabsStore(initial: thirdInitial)
        refreshTabStrip(side: .left)
        refreshTabStrip(side: .right)
        refreshTabStrip(slot: 2)
        // Plan 09.2：首帧就要把三枚导航钮摆到正确禁用态，否则窗口刚打开时
        // `<` / `>` 默认是**亮**的（SwiftUI 侧 `canGoBack: true` 的初值），
        // 用户点一下毫无反应，读起来就是「按钮坏了」。
        refreshTopBarNavigationAvailability(force: true)
    }

    // MARK: 访问器

    /// 刷新一侧的标签条：内容 + 可见性。
    /// 2026-10-18 #3：只有一个标签时不显示标签条（高度收 0，工具栏顶到卡片顶部），
    /// 第二个标签出现时再展开。新建标签入口保留在「文件 → 新建标签页 ⌘T」
    /// 与侧栏右键「在新标签页中打开」。
    func refreshTabStrip(side: PaneSide) {
        refreshTabStrip(slot: slot(for: side))
    }

    /// N03：槽位版。第三栏没有顶栏标签条（只有药丸），strip 为空时跳过绘制，
    /// 但仍要同步它自己的终端目录、刷新药丸轨道与卡头。
    func refreshTabStrip(slot: Int) {
        guard let store = tabsStore(slot: slot) else { return }
        let strip = tabStrip(slot: slot)
        strip?.refresh(sessions: store.tabs, activeIndex: store.activeIndex)
        // v0.8.1 Task 4.3：标签内容一刷新就说明目录可能变了，把**这一侧**的目录
        // 同步给它自己的终端抽屉（未打开时只更显示路径，不启 shell）。
        // H04：旧写法只在 `side == activePane` 时同步、且同时写给左右两只抽屉，
        // 于是左栏浏览 A 时右栏 shell 会被带着 cd 到 A —— 现在按侧各管各的。
        if let path = tabsStore(slot: slot)?.active.state.path, !path.isEmpty {
            syncTerminalDirectory(path, slot: slot)
        }
        // 2026-10-21 C2：标签条常显在全局顶栏内，位置由 updateTabStripFrames 计算。
        // v0.8.1 Task 1.1：updateTabStripFrames 内部已同步药丸轨道，这里不再重复刷新。
        updateTabStripFrames()
        // v0.8.1 卡片流接管：标签标题/路径/项数一变，卡头必须跟着变。
        // 此前接管只在窗口 resize 时同步，导航到新目录后卡头仍印着旧标题（真机实测）。
        if deckTakeoverApplied {
            if isStageCommitBatching {
                scheduleStageCommit([.deckCards, .deckTakeover])
            } else {
                relayoutCardDeck()
            }
        }
        // 诊断：各标签的实际位置（自动化拖拽测试用）
        for (i, item) in (strip?.allTabItems() ?? []).enumerated() {
            FFDebug.log("[GEO] 标签 slot=\(slot) #\(i) frame=\(item.convert(item.bounds, to: nil))")
        }
    }


    /// R1/T6：药丸图标按标签真实内容给（此前写死 .folder，设置药丸也画文件夹）。
    static func pillIcon(for tab: PaneTabSession) -> FFIconName {
        // R00a（2026-12-03，Plan 05）：搜索卡与起始页此前落到 `.folder` 分支，
        // 顶栏药丸会画成文件夹图标 + 目录名，与卡头身份不一致。
        if case .search = tab.content { return .search }
        if case .newCard = tab.content { return .plus }
        guard let tool = tab.toolID else { return .folder }
        switch tool {
        case .settings: return .settings
        case .duplicateScan: return .scanSearch
        case .folderSync: return .replace
        case .pluginCenter: return .puzzlepieceExtension
        case .preview: return .file
        case .tagManager: return .tag
        case .taskCenter: return .listChecks
        case .welcome: return .sparkles
        }
    }

    /// R00a（2026-12-03，Plan 05）：药丸标题。搜索卡显示「搜索：关键词」（空则「搜索」），
    /// 其余沿用标签标题（卡头标题）。
    static func pillTitle(for tab: PaneTabSession) -> String {
        if case let .search(query, _) = tab.content {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if let tag = tab.state.tagFilter {
                return trimmed.isEmpty ? "标签：\(tag.name)" : "\(tag.name) · \(trimmed)"
            }
            return trimmed.isEmpty ? "搜索" : "搜索：\(trimmed)"
        }
        return tab.title
    }

    /// 02 专项：浮窗副标题——文件卡给完整路径，工具/起始页给类型信息。
    static func pillSubtitle(for tab: PaneTabSession) -> String {
        if tab.content.isFiles { return tab.state.path.isEmpty ? "文件卡片" : tab.state.path }
        if case .newCard = tab.content { return "起始页" }
        if case .search = tab.content { return "搜索卡片" }
        if let tool = tab.toolID { return tool.title }
        return "卡片"
    }

    /// R1/T6：只有「真正可见的卡片」才被共享视口外框包住。
    ///
    /// 卡片流接管时按 `cardTrackIndex` 落在 trackStart…trackEnd（或锁定区）判定；
    /// 非接管态则每侧只有 activeIndex 那一个是可见的。
    func isPillVisibleCard(tab: PaneTabSession, side: PaneSide, index: Int) -> Bool {
        if deckTakeoverApplied {
            if isCardPinned(tab.id) { return true }
            guard let track = cardTrackIndex(tab.id) else { return false }
            return cardDeck.isTrackIndexInViewport(track)
        }
        return side == activePane && index == (tabsStore(for: side)?.activeIndex ?? -1)
    }

    /// N03：槽位版可见判定 —— 第三栏不能被当成右栏（否则三栏时药丸可见态错位）。
    func isPillVisibleCard(tab: PaneTabSession, slot: Int, index: Int) -> Bool {
        if deckTakeoverApplied {
            if isCardPinned(tab.id) { return true }
            guard let track = cardTrackIndex(tab.id) else { return false }
            return cardDeck.isTrackIndexInViewport(track)
        }
        return slot == activePaneSlot && index == (tabsStore(slot: slot)?.activeIndex ?? -1)
    }

    // MARK: - v0.8.1 Task 1.1 药丸轨道

    /// 把左右两侧标签集合折算成药丸数据灌进顶栏轨道。
    ///
    /// 双栏时先左后右，单栏只出活动侧；焦点 = 活动侧的活动标签；
    /// 可见卡片 = 当前窗口正在展示的卡片（Task 1.1 用标签集合近似，
    /// Task 1.2 卡片栈接管后改由 FFDeckLayoutMath 计算）。
    func refreshPillRail() {
        if isStageCommitBatching {
            scheduleStageCommit(.pillRail)
            return
        }
        guard let bar = globalTopBar else { return }
        var specs: [FFPillSpec] = []
        // T10-A：卡片流接管后，药丸顺序必须跟**卡片轨道**走，而不是跟标签枚举走。
        // 否则轨内拖排改了卡片顺序、药丸却按旧标签序重画，拖完立刻弹回原样。
        if isCardDeckTakeoverOn, !cardDeck.cards.isEmpty {
            for card in cardDeck.cards {
                guard let tab = tabSession(for: card.id), !tab.isPlaceholder else { continue }
                guard tab.id != linkedDetachPreviewCardID else { continue }
                // N03：按槽位反查（第三栏的卡不能落回右栏的标签库）。
                let slot = slotFor(tabID: card.id) ?? activePaneSlot
                let index = tabsStore(slot: slot)?.tabs.firstIndex(where: { $0.id == card.id }) ?? -1
                let focused = card.id == cardDeck.focusedCardIDForQA
                    || (slot == activePaneSlot && index == (tabsStore(slot: slot)?.activeIndex ?? -1))
                // 最后一张卡不画关闭钮（设计系统 :1774）；真源是 PaneTabsStore.canClose。
                let canClose = tabsStore(slot: slot)?.canClose ?? false
                specs.append(FFPillSpec(id: tab.id.uuidString,
                                        title: Self.pillTitle(for: tab),
                                        isFocused: focused,
                                        isLocked: isCardPinned(tab.id),
                                        isVisibleCard: isPillVisibleCard(tab: tab, slot: slot, index: index),
                                        canClose: canClose,
                                        icon: Self.pillIcon(for: tab),
                                        lockedSlotCount: activeLockCount,
                                        // N04：只有真目录卡能接收文件；工具卡拖入显示禁入光标。
                                        acceptsFileDrop: tab.content.isFiles && !tab.state.path.isEmpty,
                                        // 02-A：全轨仅剩一张卡可弹退出确认，允许悬停关闭/解锁。
                                        canLock: lockableColumnCount > 1,
                                        subtitle: Self.pillSubtitle(for: tab)))
            }
        } else {
            // N03：非接管态也按槽位枚举（第三栏若有标签同样出药丸）。
            for slot in activeSlots {
                guard let store = tabsStore(slot: slot) else { continue }
                for (index, tab) in store.tabs.enumerated() where !tab.isPlaceholder {
                    guard tab.id != linkedDetachPreviewCardID else { continue }
                    let focused = slot == activePaneSlot && index == store.activeIndex
                    // 最后一张卡不画关闭钮（设计系统 :1774）；真源是 PaneTabsStore.canClose。
                    let canClose = store.canClose
                    specs.append(FFPillSpec(id: tab.id.uuidString,
                                            title: Self.pillTitle(for: tab),
                                            isFocused: focused,
                                            isLocked: isCardPinned(tab.id),
                                            isVisibleCard: isPillVisibleCard(tab: tab, slot: slot, index: index),
                                            canClose: canClose,
                                            icon: Self.pillIcon(for: tab),
                                            lockedSlotCount: activeLockCount,
                                            acceptsFileDrop: tab.content.isFiles && !tab.state.path.isEmpty,
                                            canLock: lockableColumnCount > 1,
                                            subtitle: Self.pillSubtitle(for: tab)))
                }
            }
        }
        bar.updatePills(specs)
        bar.onSelectPill = { [weak self] id in self?.selectPill(id) }
        bar.onClosePill = { [weak self] id in self?.closePill(id) }
        bar.onReopenClosedCard = { [weak self] in _ = self?.reopenLastClosedCard() }
        bar.canReopenClosedCard = { [weak self] in (self?.closedCardCountForTesting ?? 0) > 0 }
        bar.onHoverPillChanged = { [weak self] id in self?.updatePillHoverEcho(id) }
        // 02-A-R2 P3：只在回调真正到来时更新，不把旧的硬编码默认值同步写回 minSize。
        bar.onMinimumWindowWidthChanged = { [weak self] minimum in
            self?.applyMinimumTopBarWindowWidth(minimum)
        }
        bar.onDetachPill = { [weak self] id in
            guard let self, let uuid = UUID(uuidString: id) else { return }
            let frame = self.window?.frame ?? .zero
            self.handleCardTearOff(uuid, at: NSPoint(x: frame.midX, y: frame.midY))
        }
        // v0.8.1 Task 3.2 · C-04 场景：滑至此卡片 / 锁定 / 拷贝路径。
        bar.onSlideToPill = { [weak self] id in
            self?.selectPill(id)
        }
        bar.onToggleLockPill = { [weak self] id in
            guard let self, let uuid = UUID(uuidString: id) else { return }
            self.toggleCardLock(uuid)
        }
        // N03：三栏双锁时的「替换 N 号锁位」二级菜单。
        bar.onReplaceLockPill = { [weak self] id, slot in
            guard let self, let uuid = UUID(uuidString: id) else { return }
            self.replaceLockedSlot(slot, with: uuid)
        }

        bar.onCopyPathPill = { [weak self] id in
            guard let self, let uuid = UUID(uuidString: id) else { return }
            guard let path = self.cardDirectoryPath(uuid) else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(path, forType: .string)
        }
        // T10-A：轨内拖排。药丸顺序 = 卡片顺序 = 标签顺序，三者必须同步，
        // 否则拖完药丸重排了、舞台与标签集还是旧序，用户第二次拖就对不上。
        bar.onReorderPill = { [weak self] id, target in self?.reorderPill(id, to: target) }
        // T10-C：拖文件悬停 350ms 切卡。
        bar.onHoverActivatePill = { [weak self] id in
            self?.selectPill(id)
        }
        // N04：拖文件悬停 —— 轨道内部已按 dropHoverPillID 画光环，这里只留转发口，
        // 供后续把「松手放入哪个目录」做进顶栏提示（当前不额外加视觉噪音）。
        bar.onDropHoverChanged = { _, _ in }
        // N04：文件真正落到药丸 → 走与列表/网格同一条搬运管线（冲突弹窗 / 进度条 / ⌘Z）。
        bar.onDropFileURLs = { [weak self] id, urls, forceCopy in
            guard let self, let uuid = UUID(uuidString: id) else { return false }
            return self.handlePillFileDrop(cardID: uuid, urls: urls, forceCopy: forceCopy)
        }
    }

    /// 标签 id → 标签会话（跨两侧查找）。
    func tabSession(for id: UUID) -> PaneTabSession? {
        // N03：第三栏的标签也要能找到（药丸 / 卡头 / 拖拽都按 id 反查）。
        for slot in [0, 1, 2] {
            if let tab = tabsStore(slot: slot)?.tabs.first(where: { $0.id == id }) { return tab }
        }
        return nil
    }

    /// N03：标签 id → 槽位（找不到时 nil）。
    func slotFor(tabID: UUID) -> Int? {
        for slot in [0, 1, 2] {
            if tabsStore(slot: slot)?.tabs.contains(where: { $0.id == tabID }) == true { return slot }
        }
        return nil
    }

    /// 标签 id → 所属面板（找不到时退回活动面板）。
    func sideFor(tabID: UUID) -> PaneSide {
        side(forSlot: slotFor(tabID: tabID) ?? activePaneSlot)
    }

    /// N03：标签 id → 槽位（0/1/2；找不到时 nil）。

    // MARK: - v0.8.1 Task 3.2 · 药丸右键三项

    var directoryColumnsAllowed: Bool { isSinglePaneMode || effectiveColumnsNow == 1 }

    var lockableColumnCount: Int {
        isSinglePaneMode ? 1 : min(4, cardDeck.cards.count, cardDeck.metrics.visibleCount + cardDeck.metrics.lockedCount)
    }

    var activeLockCount: Int {
        FFCardLockPolicy.clampLockedCount(cardDeck.userPinnedCount, visibleCount: lockableColumnCount)
    }

    func toggleCardLock(_ cardID: UUID) {
        guard let index = cardTrackIndex(cardID) else { return }
        // 图 A：锁位上限由**真实可见栏数**决定，绝不写死。写死 1 会让「双卡窗口里
        // 锁第二张」永远走成替换，用户点锁定看起来没反应。
        let visibleCount = lockableColumnCount
        let lockedCount = activeLockCount
        let action = FFCardLockPolicy.action(index: index, lockedCount: lockedCount, visibleCount: visibleCount)
        // N03：锁位从「只能锁 0 号位」泛化为「左侧连续锁区」，四态由纯逻辑
        // FFCardLockPolicy 裁定，这里只负责把裁定结果落到卡片数组与 pinnedCount 上。
        // 三栏双锁时 action 返回 .replaceLockedSlot，主菜单默认替换 1 号锁位；
        // 精确选位走二级菜单 replaceLockedSlot(_:with:)。
        var order = cardDeck.cards
        var nextLocked = lockedCount
        switch action {
        case .unlock:
            nextLocked = FFCardLockPolicy.applyUnlock(&order, index: index, lockedCount: lockedCount)
        case .lockToLeft:
            nextLocked = FFCardLockPolicy.applyLock(&order, index: index,
                                                    lockedCount: lockedCount,
                                                    visibleCount: visibleCount)
        case .toggleReplace, .replaceLockedSlot:
            FFCardLockPolicy.applyReplace(&order, slot: 0, index: index, lockedCount: lockedCount)
            nextLocked = lockedCount
        case .none:
            return
        }
        applyDeckCardOrder(order, focusedID: cardID)
        cardDeck.setPinnedCount(FFCardLockPolicy.clampLockedCount(nextLocked, visibleCount: visibleCount))
        relayoutCardDeck()
        refreshPillRail()
    }

    /// 把一次卡片顺序变换落到舞台与顺序记忆上（锁卡 / 循环轮转 / 替换锁位共用）。
    private func applyDeckCardOrder(_ order: [FFWorkspaceCardModel], focusedID: UUID?) {
        guard !order.isEmpty else { return }
        guard order.map(\.id) != cardDeck.cards.map(\.id) else { return }
        cardDeck.applyCardOrder(order, focusedID: focusedID)
        // 顺序必须固化成 override，否则下一次 syncDeckCards 会按标签序抹回去。
        deckOrderOverride = order.map(\.id)
    }

    /// N03：点视口外的未锁卡时，只对「未锁尾巴」循环左旋，让目标卡进入可见窗口。
    ///
    /// 锁区永远连续展示 cards[0..<lockedCount]，旋转移位后目标卡落在
    /// index == lockedCount，正好是未锁区第一张，视口从 lockedCount 起排。
    private func rotateUnlockedTailIfNeeded(cardID: UUID) {
        let lockedCount = cardDeck.metrics.lockedCount
        guard lockedCount > 0, let track = cardTrackIndex(cardID) else { return }
        guard track >= cardDeck.metrics.visibleCount else { return }
        let rotated = FFCardLockPolicy.rotateUnlockedTail(cardDeck.cards,
                                                          lockedCount: lockedCount,
                                                          targetIndex: track)
        applyDeckCardOrder(rotated, focusedID: cardID)
    }

    /// N03：三栏双锁时「替换 N 号锁位」二级菜单的落点（slot 从 0 起）。
    func replaceLockedSlot(_ slot: Int, with cardID: UUID) {
        guard let index = cardTrackIndex(cardID) else { return }
        let lockedCount = activeLockCount
        guard (0..<lockedCount).contains(slot), index >= lockedCount else { return }
        var order = cardDeck.cards
        FFCardLockPolicy.applyReplace(&order, slot: slot, index: index, lockedCount: lockedCount)
        applyDeckCardOrder(order, focusedID: cardID)
        relayoutCardDeck()
        refreshPillRail()
    }

    /// 药丸轨内拖排（T10-A）：同步舞台卡片顺序与所属侧标签顺序。
    ///
    /// - Parameters:
    ///   - id: 被拖药丸的标签 id
    ///   - target: 移出后的目标下标（与 `FFCardDeckStageController.moveCard` 一致）
    func reorderVisibleColumn(_ id: UUID, to destination: Int) {
        guard cardDeck.moveVisibleColumn(id: id, to: destination) else { return }
        deckOrderOverride = cardDeck.cards.map(\.id)
        applyCardFocus(cardID: id)
    }

    func reorderPill(_ id: String, to target: Int) {
        guard let uuid = UUID(uuidString: id), let from = cardTrackIndex(uuid) else { return }
        guard target != from, from >= activeLockCount, target >= activeLockCount else { return }
        let clamped = min(max(target, 0), max(0, cardDeck.cards.count - 1))
        cardDeck.moveCard(from: from, to: clamped)
        // 把舞台的新顺序固化成 override，否则下一次 syncDeckCards 会按标签序抹回去。
        deckOrderOverride = cardDeck.cards.map(\.id)
        relayoutCardDeck()
        refreshPillRail()
    }

    /// 卡片被关闭 / 新建时同步顺序记录，避免 override 引用已不存在的卡。
    func pruneDeckOrderOverride(liveIDs: [UUID]) {
        guard !deckOrderOverride.isEmpty else { return }
        let live = Set(liveIDs)
        deckOrderOverride = deckOrderOverride.filter { live.contains($0) }
    }

    /// 药丸「拷贝路径」用：标签对应目录（工具标签没有目录路径）。
    func cardDirectoryPath(_ cardID: UUID) -> String? {
        // N03：第三栏的卡也要能拷路径。
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let tab = store.tabs.first(where: { $0.id == cardID }) else { continue }
            guard tab.content.isFiles else { return nil }
            return tab.state.path
        }
        return nil
    }

    /// 标签 UUID → 卡片轨道下标（药丸菜单判定锁态用）。
    func cardTrackIndex(_ cardID: UUID) -> Int? {
        cardDeck.cards.firstIndex(where: { $0.id == cardID })
    }

    /// 药丸是否处于「固定到左侧」态。
    func isCardPinned(_ cardID: UUID) -> Bool {
        // N03：锁区从「仅 0 号位」泛化为「前 userPinnedCount 张连续锁卡」。
        guard cardDeck.userPinnedCount > 0,
              let track = cardTrackIndex(cardID) else { return false }
        return track < activeLockCount
    }

    /// 单一焦点真源（H02 / 2026-12-01）：卡内容、卡头、顶栏药丸、态1 小药丸、Tab 切换
    /// 全部走这一条出口，一次同步五处状态：
    /// ① `cardDeck.focusedSlot` / `activeTrackIndex`（并保槽位滑动视口）
    /// ② 顶栏药丸高亮（`refreshPillRail`）
    /// ③ 卡片外壳 `isFocused`（`relayoutCardDeck` 重建可见卡时按 focusedSlot 写）
    /// ④ 左右底坞聚焦态（`updateDockVisibility` / `updateActivePaneVisual`）
    /// ⑤ 键盘焦点（`syncKeyboardFocusWithActivePane` → makeFirstResponder）
    ///
    /// 之前的缺陷：`selectPill` / `focusCard` 各自只做前 3 处，底坞与键盘焦点靠别处
    /// 的事件补，切卡时会出现「左卡亮蓝框却配 28pt 小药丸」「焦点卡选中行灰底」。
    func applyCardFocus(cardID: UUID, minimalSlide: Bool = false) {
        // **W9-4.2（P0）**：重入护栏。
        //
        // `applyCardFocus` 内部会经 `selectTab` → `loadActiveTab` → `refreshTabStrip`
        // 触发多次 `cardDeck.layout()`；而每次 layout 都用当时的 `previousTrackStart`
        // 覆盖掉上一帧起点 —— 于是轨道滑窗动画在第一帧就被「复位」掐死（用户看到瞬移）。
        // 这里用一次性守卫：期间只允许最后**单次提交**布局，动画才有完整的一帧时间轴。
        guard !isApplyingCardFocus else { return }
        isApplyingCardFocus = true
        defer { isApplyingCardFocus = false }
        // 轨道顺序不变。多栏由舞台按卡片 ID 仅替换最后聚焦的自由栏。
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let index = store.tabs.firstIndex(where: { $0.id == cardID }) else { continue }
            let side = side(forSlot: slot)
            if isSinglePaneMode && slot != activePaneSlot {
                isSinglePaneMode = false
                Defaults[.singlePaneMode] = false
                applyPaneMode()
            }
            // 标签点击以按下前的视口为准，避免 selectTab 的中间布局改写起点。
            let previousStart = minimalSlide ? cardDeck.trackWindow.trackStart : nil
            let slotOffset = minimalSlide ? nil : cardDeck.currentFocusSlotOffset
            activePaneSlot = slot
            // 标签所属库和渲染栏位可以不同。接管时由 handOffPaneContainers 按实际
            // 栏位恢复会话，避免先把右栏的目录加载进左栏，再切回来。
            if deckTakeoverApplied && !isSinglePaneMode {
                _ = store.select(index)
            } else {
                selectTab(slot: slot, index: index)
            }
            syncDeckCards()
            if let track = cardTrackIndex(cardID) {
                cardDeck.focusTrackIndex(track, slotOffset: slotOffset, notify: false,
                                         previousStart: previousStart)
            }
            handOffPaneContainers()
            syncWindowStateCards()
            refreshPillRail()
            refreshFocusChromeAfterBatch(cardID: cardID, side: side)
            refreshCardOverviewIfVisible()
            return
        }
    }


    // MARK: - 02 专项：离轨底卡统一调度（顶栏/舞台/正文三方同步）
    /// 后台药丸起拖前先激活到舞台并挂载真实正文，供真实快照抓取。
    func prepareCardForLinkedDrag(_ cardID: UUID) {
        guard linkedDetachPreviewCardID == nil else { return }
        guard locateCardSlot(cardID) != nil else { return }
        let activeID = tabsStore(slot: activePaneSlot)?.active.id
        let visibleReady = cardDeck.visibleCardViews.contains {
            $0.cardIDForTesting == cardID && !$0.isHidden
                && $0.bounds.width > 1 && $0.bounds.height > 1
        }
        if activeID != cardID || !visibleReady {
            applyCardFocus(cardID: cardID, minimalSlide: true)
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        if let view = cardDeck.cardView(for: cardID) {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
        }
    }

    /// 离轨阶段 B：窗口统一把焦点/顶栏/舞台/正文切到相邻真卡，并临时隐藏被拖卡。
    func beginLinkedDetachPreview(for cardID: UUID) {
        guard linkedDetachPreviewCardID == nil else { return }
        guard cardDeck.cards.count > 1,
              let originalTrack = cardTrackIndex(cardID) else { return }
        let current = cardDeck.cards
        let fallbackTrack = originalTrack + 1 < current.count ? originalTrack + 1 : originalTrack - 1
        guard current.indices.contains(fallbackTrack) else { return }
        let fallbackID = current[fallbackTrack].id
        linkedDetachPreviewCardID = cardID
        linkedDetachPreviewFallbackID = fallbackID
        applyCardFocus(cardID: fallbackID)
        window?.contentView?.layoutSubtreeIfNeeded()
        if let view = cardDeck.cardView(for: fallbackID) {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
        }
    }

    /// 取消 / 拖回轨道：恢复原卡活跃标签、顶栏高亮、舞台与正文容器。
    func restoreLinkedDetachPreview(for originalCardID: UUID) {
        guard linkedDetachPreviewCardID != nil else { return }
        linkedDetachPreviewCardID = nil
        linkedDetachPreviewFallbackID = nil
        applyCardFocus(cardID: originalCardID)
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// 确认拆窗 / 合并：清除临时预览状态，后续由正式移除/迁移路径重排。
    func finishLinkedDetachPreview() {
        linkedDetachPreviewCardID = nil
        linkedDetachPreviewFallbackID = nil
    }

    var linkedDetachPreviewFallbackCardIDForTesting: UUID? { linkedDetachPreviewFallbackID }
    var activeCardIDForTesting: UUID? { tabsStore(slot: activePaneSlot)?.active.id }

    /// 焦点切换后的窗口级视觉/状态同步（applyCardFocus 与合批 replaceNewCard 共用）。
    private func refreshFocusChromeAfterBatch(cardID: UUID, side: PaneSide) {
        refreshWindowDock()
        updateActivePaneVisual()
        syncKeyboardFocusWithActivePane(side)
        // N00：焦点卡换人 → 侧栏高亮必须跟着换（否则切到右卡后仍亮着左卡目录）。
        syncSidebarFocus()
        // Wave 3 · W3-1.1：焦点与单栏状态（本方法内部可能已退出单栏）。
        syncWindowStateFocus(cardID)
        syncWindowStatePaneMode()
        // Plan 09.2：焦点卡切换是顶栏 `‹ ›` 可用态的第 ① 个触发源 ——
        // 换了一张卡，能退多远整段换掉（force：历史深度可能正好相同，但语义已变）。
        refreshTopBarNavigationAvailability(force: true)
    }

    /// 主窗卡片侧悬停可反哺药丸柔光；只当对应卡片当前在轨道上时转发。
    private func updatePillHoverEcho(_ cardID: String?) {
        // 023：药丸悬停 → 对应舞台卡片高亮（绝不回环给 bar 自己）。
        cardDeck.setExternalHoveredCard(cardID.flatMap { UUID(uuidString: $0) })
    }

    /// 全轨真实卡片数：跨左右与第三槽统计，占位空标签不参与末卡判定。
    var totalLiveCardCount: Int {
        [0, 1, 2].reduce(0) { count, slot in
            count + (tabsStore(slot: slot)?.tabs.filter { !$0.isPlaceholder }.count ?? 0)
        }
    }

    /// 当前槽位空占位的活跃索引（用于切换栏数后重新落焦点）。
    private func activeStoreID(slot: Int) -> UUID? {
        guard let index = tabsStore(slot: slot)?.activeIndex,
              let tabs = tabsStore(slot: slot)?.tabs,
              tabs.indices.contains(index) else { return nil }
        return tabs[index].id
    }

    /// 把药丸轨计算出的最小可读窗宽钳回主窗；在顶栏退化时仅抬宽，不改高度。
    private func applyMinimumTopBarWindowWidth(_ minimum: CGFloat) {
        guard let window else { return }
        // 保留既有 540pt 最小窗宽契约；新求解下限更高时再动态抬升，绝不缩小旧下限。
        let widthFloor = max(FFDeckLayoutMath.minWindowWidth, minimum)
        let height = max(window.minSize.height, 420)
        if abs(window.minSize.width - widthFloor) > 0.5 {
            window.minSize = NSSize(width: widthFloor, height: height)
        }
        if window.frame.width + 0.5 < widthFloor {
            var frame = window.frame
            frame.size.width = widthFloor
            window.setFrame(frame, display: false)
        }
    }

    /// 药丸点击 = 切到该标签所在面板并选中它。
    private func selectPill(_ id: String) {
        // N03：药丸可能属于第三栏，按槽位遍历。
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let index = store.tabs.firstIndex(where: { $0.id.uuidString == id }) else {
                continue
            }
            // P1：药丸点击必须走 applyCardFocus 这一条唯一收口路径。
            applyCardFocus(cardID: store.tabs[index].id, minimalSlide: true)
            return
        }
    }

    /// 药丸关闭 = 关掉对应标签（仅剩一个时忽略）。
    ///
    /// v0.8.1 取证轮真缺陷修复：此前只做 store.close + refreshTabStrip，
    /// 面板内容不重新载入，也没有跑 sync*PageAttachment —— 于是标签条少一枚药丸，
    /// 右半屏却还原样渲染已关闭的卡片（查重卡/设置卡都复现）。
    /// 现在与 closeTab 走同一条收口路径：关标签 → loadActiveTab → 各工具页 detach 同步。
    func closePill(_ id: String) {
        // 药丸 ×、卡头 × 与菜单统一进 closeTab，确认前不能消费来源快照。
        // N03：药丸可能属于第三栏，按槽位遍历。
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let index = store.tabs.firstIndex(where: { $0.id.uuidString == id }) else {
                continue
            }
            // Wave 3 · W3-3.1：不再拦「最后一张」。
            // 关倒数第 2 张 → 自动进专注单栏铺满舞台（窗口尺寸一律不动）；
            // 关最后 1 张 → 弹退出确认（测试钩子可拦截，见 `suppressExitConfirmationForTesting`）。
            closeTab(slot: slot, index: index)
            return
        }
    }

    // MARK: - v0.8.1 Task 1.1 顶栏工具簇占位行为

    /// Q03：顶栏搜索按钮 —— 原地展开胶囊 + 玻璃下拉（不再开居中模态浮层）。
    @discardableResult
    func togglePaneSearchFromTopBar() -> Bool {
        toggleTopBarSearch()
    }
    /// 总览点击 / 卡头点击 / 卡内容点击 = 切到该卡片所在面板的对应标签。
    func focusCard(_ id: UUID) {
        applyCardFocus(cardID: id)
    }

    /// 把左右标签集合折算成卡片数据喂给卡片栈（Task 1.3 起由卡片自己持有内容）。
    /// T10-A：卡片顺序的用户自定义记录（药丸轨内拖排写入）。
    /// `syncDeckCards()` 每次都会按标签集合重算卡片，若不记住用户拖出来的顺序，
    /// 下一次 relayout 就把它抹回去——真机表现为「拖完弹回原样」。

    func syncDeckCards() {
        // N03：按槽位遍历。第三槽（索引 2）只在「接管 + 舞台放得下 3 张」时参与；
        // 其余时刻它仍在后台保有标签库，只是不进卡片流（降栏时卡片自然回落）。
        let slots = activeSlots
        var cards: [FFWorkspaceCardModel] = []
        var focused = 0
        let focusSlot = activePaneSlot
        var liveHeaders: [UUID: PaneState] = [:]
        for slot in slots where deckTakeoverApplied {
            if let id = boundTabID(slot: slot) {
                let state = viewModel(slot: slot).state
                if !state.isLoading { liveHeaders[id] = state }
            }
        }
        for slot in slots {
            guard let store = tabsStore(slot: slot) else { continue }
            for (index, tab) in store.tabs.enumerated() where !tab.isPlaceholder {
                guard tab.id != linkedDetachPreviewCardID else { continue }
                let path = tab.state.path
                if slot == focusSlot && index == store.activeIndex {
                    focused = cards.count
                }
                // 卡片 id 必须复用标签 id：药丸右键「滑至此卡片 / 锁定 / 拷贝路径」、
                // 总览点击、内容接管全都靠 cardID == tab.id 反查卡片。
                // 此前这里吃默认值 `UUID()`，每轮 sync 都换一批新 id，
                // cardTrackIndex 恒 nil，那三条入口实际全是死路。
                //
                // R1/T1：卡片种类必须按标签的真实内容映射。此前一律塞 `.folder(path)`，
                // 于是设置卡 / 查重卡的卡头图标与类型全是「文件夹」，卡片流名存实亡。
                cards.append(FFWorkspaceCardModel(id: tab.id,
                                                  kind: Self.cardKind(for: tab, path: path),
                                                  title: tab.title,
                                                  subtitle: Self.cardSubtitle(for: tab)))
                if let state = liveHeaders[tab.id], state.path == path,
                   state.smartFolder?.url == tab.state.smartFolder?.url,
                   case .folder = cards[cards.count - 1].kind {
                    cards[cards.count - 1].subtitle = Self.liveCardSubtitle(for: state)
                }
            }
        }
        // T10-A：按用户拖出来的顺序重排卡片（未记录过的卡按原相对次序排在后面）。
        if !deckOrderOverride.isEmpty {
            let rank = Dictionary(uniqueKeysWithValues: deckOrderOverride.enumerated().map { ($1, $0) })
            cards.sort { lhs, rhs in
                let l = rank[lhs.id] ?? Int.max
                let r = rank[rhs.id] ?? Int.max
                return l == r ? false : l < r
            }
        }
        // M01A（2026-12-02 用户裁定·轨道逻辑治本第三步）：这里原本调用
        // `FFDeckTrackMath.compactedOrder` 把两张活动卡「自动收敛成相邻」。
        // 那段自动重排已彻底删除：卡片顺序只由新建位置与 deckOrderOverride 决定，
        // 点药丸 / 点露边 / 切焦点绝不改顺序；可见槽位按独立栏位绑定，
        // 两侧活动卡靠 requiredIndices 保证同窗，不再靠改写物理顺序去凑相邻。
        // 双侧活动卡都必须留在可见窗口里：舞台据此解轨道窗口（见 FFDeckTrackMath.window
        // 的 requiredIndices 注释）。单栏时只有一侧在轨道上，另一侧不算约束。
        var required: [Int] = []
        for slot in slots {
            guard let store = tabsStore(slot: slot),
                  let index = cards.firstIndex(where: { $0.id == store.active.id }) else { continue }
            required.append(index)
        }
        // focused 在排序后可能已移位，按活动标签 id 重算一次（否则焦点会落到别的卡上）。
        if let activeID = tabsStore(slot: focusSlot)?.active.id,
           let idx = cards.firstIndex(where: { $0.id == activeID }) {
            focused = idx
        }
        cardDeck.requiredTrackIndices = required
        // M01A（2026-12-02 用户裁定·轨道逻辑治本第三步）：不再用白名单过滤「目录卡」。
        // 旧规则只放行「工具卡 + 两侧活动标签卡」，于是同侧两张文件卡相邻时会有一张被判成
        // 不可渲染、退回露边堆叠 —— 视口里就只剩一张卡，用户点了药丸却看不到第二张。
        // 现在两个物理容器按「可见槽位顺序」动态复用（第 1 张文件卡给左、第 2 张给右，
        // 与卡片属于哪一侧无关，见 handOffPaneContainers），任一可见槽位都拿得到真实内容，
        // 空壳卡不再可能出现，因此这里放行全部卡片，槽位由舞台按可见卡身份决定。
        cardDeck.renderableTrackIndices = Array(cards.indices)
        let cardDump = cards.enumerated().map { "\($0.offset):\($0.element.title)" }.joined(separator: ",")
        FFDebug.log("[CARDLIST] \(cardDump) req=\(required) focused=\(focused) single=\(isSinglePaneMode)")
        FFDebug.log("[CARDDECK] sync cards=\(cards.count) slots=\(slots) focusSlot=\(focusSlot) leftActive=\(leftTabsStore?.activeIndex ?? -1)/\(leftTabsStore?.count ?? 0) rightActive=\(rightTabsStore?.activeIndex ?? -1)/\(rightTabsStore?.count ?? 0) thirdActive=\(thirdTabsStore?.activeIndex ?? -1)/\(thirdTabsStore?.count ?? 0) focused=\(focused) required=\(required) single=\(isSinglePaneMode) m=\(cardDeck.metrics.visibleCount)/\(cardDeck.metrics.lockedCount) win=\(cardDeck.trackWindow.trackStart)...\(cardDeck.trackWindow.trackEnd) stage=\(Int(cardDeck.stageView.bounds.width)) sidebar=\(cardDeck.sidebarVisible)")
        cardDeck.configure(cards: cards, focusedSlot: focused)
        // **W8-1**：把卡片顺序 / 焦点同步进统一轨道真源 `trackStore`。
        //
        // 过渡策略：`syncDeckCards()` 仍是「三仓 → 卡片数组」的汇合点（改它风险太大），
        // 但**顺序与焦点的读取方**从此一律走 `trackStore` —— 关窗判据、栏数补卡、
        // 预览插入位置、60 秒降栏全部读它，不再各自去拼三个 store。
        syncTrackStoreFromDeck(cards: cards, focusedIndex: focused)
        // Wave 3 · W3-1.1：卡片集合 / 可见区间 / 焦点一次性同步到窗口级真源。
        // 这是五个写入边界里最重的一个 —— 卡片增删、排序、换栏都汇合到这里。
        syncWindowStateCards()
        // Plan 10B · T2：卡片流重建后必须重算底坞焦点 —— 这是「切标签 / 切工具卡 /
        // 新建关闭卡」的共同汇合点，焦点真源刚被写入，正是同步的唯一时机。
        syncAllBottomDockFocusStates()
    }


    /// **W8-1**：把舞台卡片数组镜像进 `trackStore`（保留锁区长度与焦点）。
    ///
    /// 只在「集合真的变了」时整体替换，避免每次 sync 都重建 session 数组
    /// （那会让 `insert/remove` 的原子语义失效）。
    private func syncTrackStoreFromDeck(cards: [FFWorkspaceCardModel], focusedIndex: Int) {
        let incomingIDs = cards.map(\.id)
        let existingIDs = trackStore.cards.map(\.id)
        guard incomingIDs != existingIDs else {
            // 顺序一致：只校正焦点与锁区。
            if cards.indices.contains(focusedIndex) {
                _ = trackStore.focus(id: cards[focusedIndex].id)
            }
            trackStore.setPinnedCount(cardDeck.metrics.lockedCount)
            return
        }
        // 集合/顺序变了：按新顺序重建（保留已存在卡片的 session 实例，避免状态丢失）。
        let existingByID = Dictionary(uniqueKeysWithValues: trackStore.cards.map { ($0.id, $0) })
        let rebuilt = incomingIDs.compactMap { id -> PaneTabSession? in
            if let existing = existingByID[id] { return existing }
            // 新出现的卡片：从标签仓库里找它的真实 session。
            for slot in [0, 1, 2] {
                if let store = tabsStore(slot: slot),
                   let found = store.tabs.first(where: { $0.id == id }) {
                    return found
                }
            }
            return nil
        }
        let focusID = cards.indices.contains(focusedIndex) ? cards[focusedIndex].id : nil
        trackStore.replaceAll(rebuilt, focus: focusID)
        trackStore.setPinnedCount(cardDeck.metrics.lockedCount)
    }

    /// 标签 → 卡片种类（R1/T1）。
    ///
    /// 设置 / 查重 / 同步 / 插件中心 / 预览各有自己的 `FFWorkspaceCardKind`，卡片流按种类
    /// 决定卡头图标与去重槽位；把它们统一塞成 `.folder` 会让设置卡顶着文件夹图标。
    static func cardKind(for tab: PaneTabSession, path: String) -> FFWorkspaceCardKind {
        let url = URL(fileURLWithPath: path)
        switch tab.content {
        case .files:
            return .folder(url: url)
        case .newCard:
            // Q02：起始页有自己的卡片种类（卡头 plus 图标 + 42pt 单行 + 关闭钮）。
            return .newCard
        case .search(let query, let scopePath):
            // Q03：搜索卡带着查询词与范围走，重开时能复原上次的搜索现场。
            return .search(query: query, scopePath: scopePath)
        case .tool(let tool):
            switch tool {
            case .settings:
                return .settings
            case .duplicateScan:
                return .dedupWorkbench(scopeURL: url)
            case .folderSync:
                return .folderSync(leftURL: url, rightURL: url)
            case .pluginCenter:
                return .pluginCenter
            case .preview:
                // P0-3（Plan 09 · M1）：预览必须是**自己的卡片种类**，不能伪装成
                // `.textEditor` —— 那样 `isToolCardKind` 认不出它是工具卡，会把它绑进
                // 共享文件容器，正文于是变成上一次挂在那里的工具页（任务中心 UI）。
                return .preview(url: url)
            case .tagManager:
                // M01A：补专属种类，卡头不再顶文件夹图标。
                return .tagManager
            case .taskCenter:
                return .taskCenter
            case .welcome:
                return .welcome
            }
        }
    }

    /// 卡片副标题（R1/T1）：文件卡数项数，工具卡显示它的身份而不是「空」。
    static func cardSubtitle(for tab: PaneTabSession) -> String {
        // Q02：起始页的副状态固定为「起始页」，不跟随继承来的目录项数。
        if case .newCard = tab.content { return "起始页" }
        // Q03：搜索卡的副状态是「搜索结果」+ 范围，不跟随继承来的目录项数。
        if case .search = tab.content {
            if let tag = tab.state.tagFilter { return "标签筛选 · \(tag.name)" }
            return "搜索结果"
        }
        if let tool = tab.toolID {
            switch tool {
            case .settings: return "外观与偏好"
            // Plan 09.4 · P1-3：用户面零开发术语 —— 卡头副标题不再暴露实现算法名。
            case .duplicateScan: return "内容指纹查重"
            case .folderSync: return "双向目录同步"
            case .pluginCenter: return "内置插件与第三方扩展"
            case .preview: return "文本预览与编辑"
            case .tagManager: return "标签与规则"
            case .taskCenter: return "后台任务"
            case .welcome: return "快速上手"
            }
        }
        if tab.state.error != nil && tab.state.files.isEmpty { return "无法读取" }
        return tab.state.files.isEmpty ? "空" : "\(tab.state.files.count) 项"
    }

    /// N00：卡头副标题的「活状态」版本 —— 与底坞 `lastItemCount` 同源（都读 PaneViewModel.state）。
    /// 标签快照（`tab.state`）在换绑/加载窗口里会滞后，卡头与底坞就分叉；
    /// 绑定成功那一刻按活状态回填一次即可对齐，后续由 `updatePaneUI` 持续同步。
    static func liveCardSubtitle(for state: PaneState) -> String {
        if !state.selectedFiles.isEmpty { return "已选 \(state.selectedFiles.count) 项" }
        if state.error != nil && state.files.isEmpty { return "无法读取" }
        return state.files.isEmpty ? "空" : "\(state.files.count) 项"
    }

    /// P1-11：活会话对应的卡头主标题（与 `PaneTabSession.title` 的目录/智能文件夹口径一致）。
    /// 换绑容器时与异步加载完成后都由它回写，避免卡头停在旧标题或提前显示未载入会话的标题。
    static func liveCardTitle(for state: PaneState) -> String {
        if let smart = state.smartFolder { return smart.name }
        if state.path.isEmpty { return "新标签页" }
        return FFVolumeDisplayName.displayName(forPath: state.path)
    }

    /// P1-11：异步加载完成（或状态刷新）后，把活会话的最新标题与副标题项数回写到当前绑定卡。
    /// 只处理真·目录卡；工具卡 / 预览卡的卡头由各自模型维护。
    func refreshLiveHeaderForBoundCard(slot: Int, state: PaneState) {
        guard deckTakeoverApplied,
              let boundID = boundTabID(slot: slot),
              let card = cardDeck.cardView(for: boundID),
              let model = cardDeck.cards.first(where: { $0.id == boundID }),
              case .folder = model.kind else { return }
        card.applyLiveTitle(Self.liveCardTitle(for: state))
        card.applyLiveSubtitle(Self.liveCardSubtitle(for: state))
        cardDeck.syncFolderHeader(id: boundID, title: card.titleText, subtitle: card.subtitleText)
    }

    // MARK: - Task 1.3 卡片拖拽接线

    /// N03：卡片 id → (所在槽位, 标签索引)。第三栏必须拿到 2，不能被压成 .right。
    func locateCardSlot(_ id: UUID) -> (slot: Int, index: Int)? {
        for slot in 0..<4 {
            guard let store = tabsStore(slot: slot) else { continue }
            if let index = store.tabs.firstIndex(where: { $0.id == id }) {
                return (slot, index)
            }
        }
        return nil
    }

    /// 卡片 id → (所在面板, 标签索引)。
    func locateCard(_ id: UUID) -> (side: PaneSide, index: Int)? {
        // N03：第三栏的卡按 .right 语义返回（调用方只用 side 取 viewModel / toolbar）。
        guard let located = locateCardSlot(id) else { return nil }
        return (side(forSlot: located.slot), located.index)
    }

    /// 窗内换位：只在同一面板内重排（跨面板换位需搬动会话，属后续迭代）。
    func handleCardReorder(_ id: UUID, to targetIndex: Int) {
        guard let located = locateCardSlot(id), let store = tabsStore(slot: located.slot) else { return }
        // N03：基准偏移必须按**参与渲染的槽位**累计，否则三栏时第三栏的卡会被算进右栏。
        var base = 0
        for slot in activeSlots {
            if slot == located.slot { break }
            base += tabsStore(slot: slot)?.tabs.count ?? 0
        }
        let local = targetIndex - base
        guard local >= 0, local < store.tabs.count, local != located.index else { return }
        guard store.move(from: located.index, to: local) else { return }
        refreshTabStrip(slot: located.slot)
        relayoutCardDeck()
        FFDebug.log("[CARDDECK] 窗内换位 \(located.index) → \(local) slot=\(located.slot)")
    }

    /// 拖出窗缘 >36pt：把该卡拆成独立单栏窗口，继承当前窗口的侧栏可见性与尺寸。
    /// 若拖出的是原窗口最后一张卡片，新窗口展示后立刻关闭原窗口。
    func handleCardTearOff(_ id: UUID, at screenPoint: NSPoint) {
        guard let located = locateCardSlot(id), tabsStore(slot: located.slot) != nil else { return }
        guard let session = takeTabOut(slot: located.slot, index: located.index) else { return }
        let settings = FFWindowFactory.settings(from: self)
        let controller = FFWindowFactory.makeDetachedWindow(session: session,
                                                            settings: settings,
                                                            at: screenPoint)
        controller.showWindow(nil)
        if totalLiveCardCount <= 0 {
            window?.orderOut(nil)
            window?.close()
            FFDebug.log("[CARDDECK] 末卡拆窗后立刻关闭原窗口 title=\(session.title)")
        } else {
            relayoutCardDeck()
            FFDebug.log("[CARDDECK] 卡片拆窗 title=\(session.title)")
        }
    }

    /// 单卡窗口拖出松手时整体移位（夹紧在可见屏幕范围内），不新建第二个窗口。
    func repositionSingleCardWindow(to screenPoint: NSPoint) {
        guard let window else { return }
        var frame = window.frame
        let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) })
            ?? window.screen
            ?? NSScreen.main
        var origin = NSPoint(x: screenPoint.x - frame.width * 0.5,
                             y: screenPoint.y - frame.height + 24)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX), max(visible.minX, visible.maxX - frame.width))
            origin.y = min(max(origin.y, visible.minY), max(visible.minY, visible.maxY - frame.height))
        }
        frame.origin = origin
        window.setFrame(frame, display: true)
        window.makeKeyAndOrderFront(nil)
        relayoutCardDeck()
        refreshPillRail()
        FFDebug.log("[CARDDECK] 单卡窗口整体移位 origin=\(origin)")
    }

    /// N04 Stage 5：⌥⇧←/→ 键盘重排（受锁区约束）。
    /// 与鼠标拖拽走同一条出口 `cardDeck.moveCard(from:to:)`，因此锁区硬钳、
    /// 焦点保持、`onReorderCard` 持久化全部自动复用，不必再写第二套。
    /// 返回 true 表示事件已被消费。
    func handleDeckReorderKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers == [.option, .shift] else { return false }
        guard event.keyCode == 123 || event.keyCode == 124 else { return false }
        guard deckTakeoverApplied else { return false }
        let delta = event.keyCode == 123 ? -1 : 1
        // 焦点卡：优先 activePane 的活动标签，否则用舞台自己的活动轨道。
        let focusedID = tabsStore(slot: activePaneSlot)?.active.id
        let track: Int?
        if let focusedID, let index = cardTrackIndex(focusedID) {
            track = index
        } else {
            track = cardDeck.activeTrackIndex
        }
        guard let from = track, cardDeck.cards.indices.contains(from) else { return false }
        // 锁区（0..<lockedCount）任何方式不可移动，也不许把别的卡塞进去 ——
        // 判定抽在 FFCardLockPolicy 里，鼠标与键盘共用同一份规则，避免两条后门。
        guard let to = FFCardLockPolicy.keyboardReorderTarget(from: from,
                                                             delta: delta,
                                                             cardCount: cardDeck.cards.count,
                                                             lockedCount: cardDeck.metrics.lockedCount) else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            return true
        }
        cardDeck.moveCard(from: from, to: to)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        FFDebug.log("[CARDDECK] 键盘重排 \(from) → \(to)")
        return true
    }
    /// 窗口尺寸变化后重排卡片栈（舞台隐藏时也保持几何最新，Task 1.3 接管时零延迟）。
    ///
    /// P9 真缺陷修复：这里必须防重入。
    /// 链路 refreshTabStrip → relayoutCardDeck → applyDeckTakeover → layoutSubtreeIfNeeded
    /// → 视图 layout → 再次 refreshTabStrip，会形成无限递归，主线程 100% 卡死
    /// （真机 26112419 启动即挂，sample 的 786 个采样全落在这条链上）。
    func relayoutCardDeck() {
        if isStageCommitBatching {
            scheduleStageCommit([.deckCards, .deckTakeover])
            return
        }
        guard !isRelayoutingDeck else { return }
        guard cardDeck.stageView.superview != nil else { return }
        isRelayoutingDeck = true
        defer { isRelayoutingDeck = false }
        // Plan 10C-R2 · T3.2：舞台的单栏状态必须与窗口状态同源。
        // `applyPaneMode` 是主入口，但 `relayoutCardDeck` 也会被菜单/尺寸变化单独调用，
        // 这里补一次幂等同步 —— 否则「改过 isSinglePaneMode 却漏调 applyPaneMode」的
        // 路径会让舞台继续按多栏排，单卡又缩回半宽。
        cardDeck.isSinglePaneMode = isSinglePaneMode
        if targetColumns == 4 && !isSinglePaneMode { ensureFourthPaneContainer() }
        cardDeck.targetColumns = isSinglePaneMode ? 1 : min(4, max(1, targetColumns))
        syncDeckCards()
        applyWindowLayoutGeometry()
        let size = currentWindowLayoutOutput().stageFrame.size
        guard size.width > 1, size.height > 1 else { return }
        cardDeck.sidebarVisible = isSidebarVisible
        cardDeck.onReorderCard = { [weak self] id, index in
            self?.handleCardReorder(id, to: index)
        }
        cardDeck.onTearOffCard = { [weak self] id, point in
            self?.handleCardTearOff(id, at: point)
        }
        cardDeck.onHoverCardChanged = { [weak self] id in
            // 023：卡片悬停 → 顶栏药丸 1:1 呼应。
            self?.globalTopBar?.setExternalHoveredPill(id?.uuidString)
        }
        // N04 Stage 4：只有文件夹卡与代码编辑器卡允许拆窗。
        // 设置/查重/同步/插件/标签/任务/欢迎这些工具卡拖出窗口没有「独立单栏」语义
        // （它们本来就是全窗口唯一的单例页），允许拆出去只会得到一个空白窗口。
        cardDeck.tearOffAllowed = { [weak self] id in
            guard let self, let track = self.cardTrackIndex(id) else { return false }
            return Self.canTearOffCard(kind: self.cardDeck.cards[track].kind)
        }
        // N04 Stage 1：抬起期间底坞瞬时淡出 —— 拖拽时鼠标轨迹会从底坞上方掠过，
        // 底坞玻璃会跟着重绘折射，既掉帧又干扰「我要把卡放哪」的判断。
        cardDeck.onDragStateChanged = { [weak self] dragging in
            self?.setDockDimmedForCardDrag(dragging)
        }
        // 卡身点击 / 露边单步切换 → 切到那张卡（此前没人接，点卡片毫无反应）。
        cardDeck.onFocusCard = { [weak self] id in
            self?.focusCard(id)
        }
        // **W6-0A.5（用户实测 P0）**：卡片几何一变，底坞必须立刻跟着重算。
        //
        // 没有这条接线时：拖窄左卡后底坞宽度还是旧的，紫色 aiOrb 直接顶穿左卡右边框、
        // 压到右卡（Applications）上。拖动中缝每帧、双击复位、窗口缩放、侧栏收展
        // 现在都能同步跟随。
        cardDeck.onVisibleCardGeometryChanged = { [weak self] in
            self?.windowDockCoordinator.refresh()
        }
        cardDeck.onTrackWindowChanged = { [weak self] in
            guard let self else { return }
            // 合批提交期由 .deckTakeover 统一做唯一一次换绑；这里再换会变成两轮级联。
            guard !self.isStageCommitBatching, !self.isPerformingStageCommit, !self.isApplyingCardFocus else { return }
            self.syncWindowStateCards()
            self.handOffPaneContainers()
            self.refreshPillRail()
        }
        // **W9-3.1**：中缝拖动 → 同步缩放整个窗口（全卡绝对等宽的唯一实现）。
        cardDeck.onSeamDragBegan = { [weak self] in
            self?.cancelDemotionRecovery()
        }
        cardDeck.onSeamDragDelta = { [weak self] handleIndex, deltaX in
            self?.applySeamDrivenWindowResize(handleIndex: handleIndex, deltaX: deltaX)
        }
        // T00b（Plan 07）：紧凑态单击卡头 → 把这张卡的面板卡头复位为展开态（唤出面包屑）。
        cardDeck.onExpandHeaderRequested = { [weak self] id in
            self?.expandCardHeader(id)
        }
        // P4：卡头三枚图标钮 → 复用本栏 hero 动作簇同一条真实出口。
        cardDeck.onToggleCardViewMode = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id),
                  let toolbar = self.paneToolbar(slot: slot) else { return }
            self.focusCard(id)
            let vm = self.viewModel(slot: slot)
            let next: ViewMode = vm.state.viewMode == .list ? .grid : .list
            self.paneToolbar(toolbar, didChangeViewMode: next)
        }
        cardDeck.columnChoice = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return (false, false) }
            let vm = self.viewModel(slot: slot)
            return (self.directoryColumnsAllowed && !vm.isSmartFolder, vm.state.directory.viewMode == .columns)
        }
        cardDeck.onChooseDirectoryView = { [weak self] id, choice in
            guard let self, let slot = self.cardActionSlot(id), let toolbar = self.paneToolbar(slot: slot) else { return }
            self.focusCard(id)
            let vm = self.viewModel(slot: slot)
            if choice == .columns && (!self.directoryColumnsAllowed || vm.isSmartFolder) { return }
            let mode: ViewMode = choice == .grid ? .grid : .list
            self.paneToolbar(toolbar, didChangeViewMode: mode)
            if choice == .columns { vm.setColumnsView() }
            else if vm.state.directory.viewMode != choice { vm.setViewMode(mode) }
            self.fileListView(slot: slot)?.setSinglePaneMode(self.directoryColumnsAllowed)
            self.cardDeck.cardView(for: id)?.setColumnChoice(allowed: self.directoryColumnsAllowed, selected: choice == .columns)
        }
        cardDeck.viewModeProvider = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return nil }
            return self.viewModel(slot: slot).state.viewMode
        }
        // Q01：卡头恢复独立「分组依据」钮 —— 当前分组在卡头上必须一眼可见。
        cardDeck.groupByProvider = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return nil }
            return self.viewModel(slot: slot).state.groupBy
        }
        cardDeck.onPathDrop = { [weak self] id, urls, path, command in
            guard let self, let slot = self.cardActionSlot(id), let list = self.fileListView(slot: slot),
                  list.viewModel === self.viewModel(slot: slot) else { return false }
            return list.acceptDirectoryDrop(urls, into: path, command: command)
        }
        cardDeck.onHeaderTool = { [weak self] id, anchor, sort in
            guard let self, let slot = self.cardActionSlot(id), let toolbar = self.paneToolbar(slot: slot) else { return }
            self.focusCard(id)
            let menu = sort ? toolbar.makeSortSubmenu() : toolbar.makeDisplaySettingsMenu(directory: self.viewModel(slot: slot))
            menu.popUp(positioning: nil, at: Self.moreMenuPopUpPoint(anchor: anchor, menu: menu), in: anchor)
        }
        cardDeck.onShowCardGroupByMenu = { [weak self] id, anchor in
            guard let self, let slot = self.cardActionSlot(id),
                  let toolbar = self.paneToolbar(slot: slot) else { return }
            self.focusCard(id)
            let menu = toolbar.makeGroupByMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 2), in: anchor)
        }
        // Q01：特殊卡右上角关闭钮 → 关掉这张卡（与药丸 ✕ 同一条出口）。
        cardDeck.onCloseCard = { [weak self] id in
            self?.closePill(id.uuidString)
        }
        cardDeck.onOpenPreviewInDefaultApp = { [weak self] id in
            _ = self?.openPreviewCardInDefaultApp(cardID: id)
        }
        // P1-13：`⋯` 更多菜单弹出点。旧实现固定在锚点 x=0（菜单左沿贴按钮左沿、向右展开），
        // 最右一枚 ⋯ 的菜单因此约 70pt 伸出窗口右沿，桌面背景与菜单毛玻璃在窗口边界突变出黑竖带。
        // 现在按菜单实测宽度把右沿对齐按钮右沿、向左展开，并夹紧在主窗右侧内边距之内。
        cardDeck.onShowCardMoreMenu = { [weak self] id, anchor in
            guard let self, let slot = self.cardActionSlot(id),
                  let toolbar = self.paneToolbar(slot: slot) else { return }
            self.focusCard(id)
            guard let card = self.cardDeck.cardView(for: id) else { return }
            let vm = self.viewModel(slot: slot)
            let menu = NSMenu()
            @discardableResult
            func action(_ title: String, in parent: NSMenu, _ handler: @escaping () -> Void) -> NSMenuItem {
                let box = FFMenuActionBox { _ in handler() }
                let item = parent.addItem(withTitle: title, action: #selector(FFMenuActionBox.fire(_:)), keyEquivalent: "")
                item.ffRetain(box)
                item.target = box
                return item
            }
            for key in card.overflowDirectoryTools {
                guard let title = card.directoryTitle(for: key) else { continue }
                switch key {
                case "view":
                    let sub = NSMenu()
                    let options: [(FFDirectoryViewMode, String)] = [(.list, "列表视图"), (.grid, "图标视图"), (.columns, "分栏视图")]
                    let allowed = self.directoryColumnsAllowed && !vm.isSmartFolder
                    let selected = vm.state.directory.viewMode == .columns && !allowed ? FFDirectoryViewMode.list : vm.state.directory.viewMode
                    for (choice, label) in options where choice != .columns || allowed {
                        let item = action(label, in: sub) { [weak self] in self?.cardDeck.onChooseDirectoryView?(id, choice) }
                        item.state = choice == selected ? .on : .off
                    }
                    menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
                case "sort": menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = toolbar.makeSortSubmenu()
                case "group": menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = toolbar.makeGroupByMenu()
                case "display": menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = toolbar.makeDisplaySettingsMenu(directory: vm)
                case "inspect": action(title, in: menu) { [weak card] in card?.onRequestShowInfo?() }
                default: action(title, in: menu) { [weak card] in card?.runExtraTool(key) }
                }
            }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            action("自定义目录工具栏…", in: menu) { [weak card] in
                DispatchQueue.main.async { card?.presentToolEditor() }
            }
            action("插件中心…", in: menu) { [weak self] in self?.openToolTab(.pluginCenter) }
            action("刷新", in: menu) { [weak vm] in vm?.refresh() }
            Self.appendDirectoryPrefsAndPlugins(to: menu, viewModel: vm)
            let point = Self.moreMenuPopUpPoint(anchor: anchor, menu: menu)
            menu.popUp(positioning: nil, at: point, in: anchor)
        }
        // H04：卡头 `>_` 内置终端钮 → 开/关该卡所属面板的抽屉（按侧独立，只抬那一侧底坞）。
        cardDeck.terminalOpenProvider = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return false }
            return self.isTerminalOpen(slot: slot)
        }
        cardDeck.onToggleCardTerminal = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            self.setTerminalDrawerOpen(!self.isTerminalOpen(slot: slot), forSlot: slot, animated: true)
        }
        // D05：卡头面包屑任意层级 → 该卡所属面板按路径跳转（复用面板导航出口）。
        cardDeck.onBreadcrumbSelect = { [weak self] id, path in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            self.viewModel(slot: slot).navigate(to: path)
        }
        // M4（Plan 09）：单击卡头标题 → 原地重命名该目录。
        // 走与列表内联改名**同一条**链路：把该目录在父目录里的条目塞进选中集，
        // 再 `beginInlineRename()` —— 于是「改目录名」与「改文件名」共用同一套撤销、
        // 同一套冲突处理、同一套错误提示，不新造第二条写盘路径。
        cardDeck.onRenameTitle = { [weak self] id, currentName in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            self.beginDirectoryRename(slot: slot, fallbackName: currentName)
        }
        // M4（Plan 09）：面包屑空白处双击 / ⌘⇧G → 把面包屑原地换成路径输入框。
        cardDeck.onRequestPathEdit = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            self.beginPathEdit(slot: slot)
        }
        // M6（Plan 09.1）：卡头「文件夹操作簇」三个出口。
        //
        // 全部复用既有产品动作，不新造写盘路径：
        // · 新建文件夹 → 与 ⌘⇧N / 菜单同一条出口；
        // · 详细信息 → 选中项的真实信息窗（未选中时不弹空窗）；
        // · 分享… → 系统分享服务选择器，锚在该卡的卡头动作簇上。
        cardDeck.onCardNewFolder = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            self.menuNewFolder(nil)
        }
        cardDeck.onCardShowInfo = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            // **W9B-5.3**：无选中项 → 当前目录自身。
            let vm = self.viewModel(slot: slot)
            let path = vm.state.selectedFiles.first?.path ?? vm.state.path
            guard !path.isEmpty else { return }
            self.showFileInfo(forPath: path)
        }
        cardDeck.onCardShare = { [weak self] id in
            guard let self, let slot = self.cardActionSlot(id) else { return }
            self.focusCard(id)
            let vm = self.viewModel(slot: slot)
            var urls = vm.state.selectedFiles.map { URL(fileURLWithPath: $0.path) }
            // **W9B-5.3**：无选中项 → 分享当前目录自身。
            if urls.isEmpty, !vm.state.path.isEmpty { urls = [URL(fileURLWithPath: vm.state.path)] }
            guard !urls.isEmpty else { return }
            guard let anchor = self.cardDeck.cardView(for: id)?.folderOpsClusterForTesting else { return }
            NSSharingServicePicker(items: urls)
                .show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
        // H04（Plan 08 · M2）：卡头插件药丸里的非终端插件 → 开对应工具卡；
        // 「管理插件中心…」→ 开插件中心卡。两处都按**此刻渲染该卡的容器槽位**定位，
        // 该定位将在 M3 统一收敛到 `containerSlot(forCardID:)`（B01 的同一条根因链）。
        cardDeck.onCardHeaderPluginAction = { [weak self] id, pluginID in
            guard let self else { return }
            self.focusCard(id)
            switch pluginID {
            case FFBuiltinPlugins.folderSyncID:
                self.openToolTab(.folderSync)
            case FFBuiltinPlugins.dedupID:
                self.openToolTab(.duplicateScan)
            default:
                guard let slot = self.cardActionSlot(id),
                      FFPluginHostManager.shared.runDirectoryTool(pluginID, in: self.viewModel(slot: slot))
                else { NSSound.beep(); return }
            }
        }
        cardDeck.onManagePluginsRequested = { [weak self] id in
            guard let self else { return }
            self.focusCard(id)
            self.openToolTab(.pluginCenter)
        }
        cardDeck.layout(in: size)
        applyDeckTakeover()
        globalTopBar?.refreshColumnSwitcherState()
    }


    // MARK: - v0.8.1 卡片流接管（Task 1.2/1.3 的舞台从此真正上屏）

    /// 舞台是否正在接管操作区（供菜单打勾与测试断言）。
    var isCardDeckTakeoverOn: Bool { deckTakeoverApplied }

    /// 按 `FFDeckPresentationPolicy` 决定舞台显隐，并把真实操作区容器搬进/搬出卡片内容区。
    ///
    /// 顺序纪律：先 `relayoutCardDeck()` 让卡片壳体重建完毕，再搬内容 —— 反过来会把视图
    /// 搬进随后被 `removeFromSuperview` 的旧壳体里。
    func applyDeckTakeover() {
        // P9：同样的重入闸。外层 relayoutCardDeck 已持闸，这里再持一层是因为
        // applyDeckTakeover 也会被菜单/开关直接调用，内部同样触发布局。
        guard !isApplyingDeckTakeover else { return }
        isApplyingDeckTakeover = true
        defer { isApplyingDeckTakeover = false }
        guard let window else { return }
        if cardDeck.cards.isEmpty { syncDeckCards() }
        let decision = FFDeckPresentationPolicy.resolve(
            userEnabled: FFDeckPresentationPolicy.isEnabled(),
            cardCount: cardDeck.cards.count,
            windowWidth: window.frame.width)

        guard decision.showsDeck else {
            if deckTakeoverApplied { endDeckTakeover() }
            cardDeck.stageView.isHidden = true
            if !cardDeck.cards.isEmpty { FFDebug.log("[CARDDECK] 舞台不接管：\(decision.reason)") }
            return
        }

        cardDeck.stageView.isHidden = false
        // P9 真缺陷修复：这里绝不能对 superview 调 layoutSubtreeIfNeeded()。
        // 那会把整棵主容器（含仍在树里的 FileGridView 集合视图）强制同步布局一次，
        // 而集合视图逐格读标签走 getxattr —— 在外置卷 / TCC 未授权时是阻塞系统调用，
        // 主线程直接卡死（sample 实测 794 个采样全在 getxattr 上）。
        // 舞台尺寸本来就能由已知约束直接算出来，不需要驱动布局。
        applyWindowLayoutGeometry()
        let stageSize = currentWindowLayoutOutput().stageFrame.size
        if stageSize.width > 1, stageSize.height > 1 {
            cardDeck.layout(in: stageSize)
        }
        deckTakeoverApplied = true
        handOffPaneContainers()
        // Step 5（P0 视觉）：接管后旧的分栏骨架必须真的让位。
        // 此前只把容器搬进卡片，`paneSplitView` 仍然在布局里占着整块操作区——
        // 它的背景（operationAreaBackground）就在卡片下层，右侧被卡片让出的那段
        // 直接露出这块底色，真机上表现为「右侧 180pt 黑洞」。隐藏它，只留卡片流。
        paneSplitView.isHidden = true
        leftActiveBorder?.isHidden = true
        rightActiveBorder?.isHidden = true
        // M1（2026-11-26 真机 26112508 实测）：接管后必须立刻刷一次操作区背景。
        // refreshOperationAreaBackgrounds() 里那条 `if isCardDeckTakeoverOn { clear }` 分支
        // 只有在 deckTakeoverApplied == true 之后被调用才生效；此前接管路径从不调它，
        // 两个容器于是保留初始化时写进去的 #F5F5F5 死底色，深色下把卡片正文烧成纯白。
        refreshOperationAreaBackgrounds()
        // Step 5：面板内的 hero 标题区在接管期间也必须收起，否则「Desktop」上下各印一次。
        refreshAllTitleHeaders()
        // Plan 09.2：接管开/关会整套换掉「焦点卡是谁」的解析口径（见 focusedFolderNavigationSlot）,
        // 三钮可用态必须跟着重算一次。
        refreshTopBarNavigationAvailability(force: true)
        refreshPillRail()
        FFDebug.log("[CARDDECK] 舞台接管：\(decision.reason)")
    }

    /// P9：按已知约束直接推导舞台应有尺寸（顶 8 / 右 12 / 底 12 / 左 12 或侧栏右沿 +10）。
    ///
    /// 为什么不用 stage.bounds：舞台隐藏期间它不参与布局，bounds 是旧值；
    /// 而驱动布局又会把整棵主容器（含集合视图）同步布局一次，可能撞上阻塞的系统调用。
    /// 这里纯算术，零副作用。
    func expectedStageSize() -> NSSize {
        let size = currentWindowLayoutOutput().stageFrame.size
        return NSSize(width: max(0, size.width), height: max(0, size.height))
    }

    /// 把左右操作区容器搬进各自激活标签对应的卡片；找不到可见卡时只留占位说明。
    /// M3（2026-11-26）· 工具卡改为 SwiftUI 独立宿主，不再抢两个文件容器。
    ///
    /// 真机缺陷 H 的真正根因：`leftPaneContainer / rightPaneContainer` 只有两个，
    /// 而设置 / 插件中心 / 目录同步 / 查重四张工具卡都想把自己的单例视图塞进去。
    /// 一旦可见槽位复用，容器跟着跑到别的标签卡里，卡头与内容就错位、或者整片空白。
    /// 现在每张工具卡各自持有一棵 SwiftUI 视图树，文件容器只服务 `.folder` 卡。
    /// P0-3（Plan 09 · M1）：每张预览卡各自的预览页实例（按 cardID 存放，卡消失即回收）。
    private static var previewPages: [UUID: FFPreviewToolPage] = [:]

    /// 退出不能只检查当前窗口的焦点卡；后台卡、拆出窗口及旧预览宿主都可能有草稿。
    static var previewEditorsForQuit: [FFTextEditorCardView] {
        var editors = previewPages.values.compactMap { $0.editorCard }
        if let shared = FFPreviewToolPage.shared.editorCard { editors.append(shared) }
        return editors
    }

    /// 取（或建）某张预览卡的独立预览页，并把它切到 `url`。
    ///
    /// 为什么按 cardID 而不是按标签 / 路径：同路径也能开两张（锁一张看 A、另一张换到别处），
    /// 身份必须跟着卡片走。卡片被销毁时 `releasePreviewPage(for:)` 负责回收。
    private static func previewPage(for card: FFWorkspaceCardView,
                                    url: URL,
                                    dockBox: FFDockPayloadBox?,
                                    cardID: UUID) -> NSView {
        // 身份由调用方以 `model.id` 传入。旧实现用 `card.cardID ?? UUID()` 兜底 ——
        // 若挂载瞬间 cardID 还没写入，就会凭空造一个孤立 key，该预览页此后永不命中缓存、
        // 也无法被 `releasePreviewPage` 回收（每开一次预览就泄漏一个实例）。
        let key = cardID
        let page: FFPreviewToolPage
        if let existing = previewPages[key] {
            page = existing
        } else {
            page = FFPreviewToolPage.makeInstance()
            previewPages[key] = page
        }
        // Wave 2 · W2-A3：把这张卡的载荷盒子交给预览页。
        // 一旦注入，卡内胶片条整组退场，胶片轨搬到窗口级底坞上层。
        page.dockBox = dockBox
        page.installDockActions()
        // 每张卡都把「当前文件」显式推给它：同一路径重复调用只刷新胶片条高亮，不重建视图。
        page.display(path: url.path, files: [url.path])
        return page.ensureLoaded()
    }

    /// 卡片被回收 / 换到别的种类时，释放它那份预览页，避免实例与视图树泄漏。
    static func releasePreviewPage(for cardID: UUID?) {
        guard let cardID else { return }
        previewPages.removeValue(forKey: cardID)
    }

    /// 测试钩子：当前活着的预览页实例数（多实例并排比对的核心断言）。
    static var livePreviewPageCountForTesting: Int { previewPages.count }
    /// 测试钩子：清空全部预览页（单测之间隔离）。
    static func resetPreviewPagesForTesting() { previewPages.removeAll() }

    private func mountToolCardIfNeeded(_ card: FFWorkspaceCardView, model: FFWorkspaceCardModel) -> Bool {
        switch model.kind {
        case .settings:
            card.mountSwiftUIContent(FFSettingsCardSwiftUIView { enabled in
                FFLocalAIKillSwitch.shared.apply(enabled: enabled)
            }, tagID: "swiftui:settings")
            return true
        case .pluginCenter:
            card.mountSwiftUIContent(FFPluginCenterSwiftUIView(), tagID: "swiftui:pluginCenter")
            return true
        case .folderSync(let leftURL, let rightURL):
            // R09（2026-12-07，Plan 05 收口轮）：把双槽目录真正交给视图。
            //
            // 缺陷现场：这里此前一律 `FFFolderSyncSwiftUIView()`，卡片种类里带的
            // `leftURL` / `rightURL` 被整条丢弃，于是打开同步卡永远是
            // 「选两个文件夹后点『比对』」的一张空卡 —— 8B 的左右镜像对照表根本无从出现。
            //
            // 初值取**两侧面板各自的当前目录**（这才是「左目录 / 右目录」的语义），
            // 只有在那一侧没有真实目录时才回落到卡片种类里的同侧 URL。
            let leftPanePath = viewModel(for: .left).state.path
            let rightPanePath = viewModel(for: .right).state.path
            var leftPath = leftPanePath.isEmpty ? leftURL.path : leftPanePath
            var rightPath = rightPanePath.isEmpty ? rightURL.path : rightPanePath
            // Plan 09.4 · P1-4：两侧同目录时**优先取卡池里的另一张目录卡**。
            //
            // 缺陷现场（06 组真机）：左/右面板偶尔指向同一目录（split 刚建、两边都回到
            // 上次位置），同步卡于是左右都写同一个路径 —— 打开即「两槽同目录」空态，
            // 首帧自动比对也被 `leftPath != rightPath` 守卫拦下，整张卡看起来是坏的。
            // 现在右侧若与左侧相同，就从卡片池里挑一张**不同路径**的目录卡顶上。
            if leftPath == rightPath {
                let alternative = cardDeck.cards
                    .compactMap { card -> String? in
                        guard case .folder(let url) = card.kind else { return nil }
                        let candidate = url.path
                        guard !candidate.isEmpty,
                              candidate != leftPath,
                              !candidate.hasSuffix("/.Trash"),
                              !candidate.contains("/.Trash/"),
                              FileManager.default.isReadableFile(atPath: candidate) else { return nil }
                        return candidate
                    }
                    .first
                if let alternative { rightPath = alternative }
            }
            // Wave 2 · W2-A3：同步卡必须拿到属于自己的载荷盒子。
            // 没有它，「+N 新增 · ~M 覆盖 · !K 冲突」永远是空的，
            // 底坞上的「预演 / 执行同步」两个圆钮点下去也什么都不会发生。
            card.mountSwiftUIContent(
                FFFolderSyncSwiftUIView(initialLeftPath: leftPath,
                                        initialRightPath: rightPath,
                                        dockBox: windowDockBox(for: model.id)),
                tagID: "swiftui:folderSync:\(leftPath)→\(rightPath)")
            return true
        case .dedupWorkbench(let scope):
            let scopePath = scope.path
            var view = FFDedupCardSwiftUIView()
            view.onScan = { [weak self] completion in
                guard let self else { completion([]); return }
                self.runSwiftUIDedupScan(scope: scopePath, completion: completion)
            }
            // P1-15：空态「选择文件夹并开始扫描」主按钮 —— 扫描用户刚选的目录，复用同一出口。
            view.onScanPath = { [weak self] path, completion in
                guard let self else { completion([]); return }
                self.runSwiftUIDedupScan(scope: path, completion: completion)
            }
            view.onTrash = { paths in
                _ = FFDuplicateScanToolPage.shared.trashMarkedCopies(paths)
            }
            // B17（Plan 08 · M4 · P0）：接线副本右侧的「眼睛」预览钮。
            // 旧实现这个回调从未被赋值（永远是 nil），按钮点下去毫无反应 —— 空壳。
            // 复用预览卡通路（与搜索卡底坞空格预览同一条链路），不新造 QuickLook 实现。
            view.onQuickLook = { [weak self] path in
                guard let self else { return }
                self.previewSourceSide = self.activePane
                let entry = FileEntry(path: path,
                                      name: (path as NSString).lastPathComponent,
                                      isDirectory: false)
                self.previewPlaylist = [entry]
                FFPreviewToolPage.shared.pendingFiles = [path]
                FFPreviewToolPage.shared.pendingIndex = 0
                _ = AppCoordinator.shared.openTool(.preview, in: self)
            }
            // Wave 2 · W2-A3：查重卡同上 —— 勾选数 / 可释放字节 / 「移入废纸篓」都要走这条通道。
            view.dockBox = windowDockBox(for: model.id)
            card.mountSwiftUIContent(view, tagID: "swiftui:dedup:\(scopePath)")
            return true
        case .newCard:
            // Q02：起始页是纯 SwiftUI 卡，不占文件容器；三个回调都回到本控制器，
            // 视图自己不改标签库、不建卡、不改卡片顺序。
            // U1：每张新建卡拥有独立 tagID，并携带自己的卡片 id 回调 —— 同时开多张
            // 新建卡时，选路径/工具只转换此卡，不再误改全窗第一张。
            let sourceCardID = model.id
            let start = FFNewCardStartSwiftUIView(
                onOpenFolder: { [weak self] url in
                    self?.openNewCardTarget(folderURL: url, cardID: sourceCardID)
                },
                onOpenSearch: { [weak self] query in
                    self?.openNewCardTarget(searchQuery: query, cardID: sourceCardID)
                },
                onOpenTool: { [weak self] tool in
                    self?.openNewCardTarget(tool: tool, cardID: sourceCardID)
                },
                isBuiltinPluginEnabled: { FFPluginRegistry.shared.isEnabled($0) }
            )
            card.mountSwiftUIContent(start, tagID: "swiftui:newCard:\(model.id.uuidString)")
            return true
        case .search(let query, let scopePath):
            // Q03：搜索卡也是纯 SwiftUI 卡。范围选项在挂载时按当前窗口已打开的目录卡
            // 现算，所以用户开着「AI 生图」就能直接在范围里选到它，不需要先切过去。
            // W3-0.2：局部变量必须叫 `searchModel`。
            //
            // 旧实现叫 `model`，把外层形参 `model: FFWorkspaceCardModel`（带 `.id` 的那一个）
            // 遮蔽掉了，于是下面取不到卡片身份，只能退化成 `card.cardID ?? UUID()`。
            // 而 `card.cardID` 在挂载瞬间可能还是 nil —— 那样会凭空分出一个孤立 UUID，
            // 搜索卡的底坞载荷从此静默失联（底坞永远显示空态，且没有任何报错）。
            let tagFilter = tabSession(for: model.id)?.state.tagFilter
            let searchModel = FFSearchCardModel(query: query,
                                                scope: searchScope(for: scopePath),
                                                tagFilter: tagFilter)
            var view = FFSearchCardSwiftUIView(model: searchModel)
            view.scopeOptions = searchScopeOptions()
            view.onOpen = { [weak self] item in
                self?.openSearchResult(item)
            }
            view.onReveal = { item in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            }
            view.onPickFolder = { [weak self] in
                self?.pickSearchScopeFolder(for: searchModel)
            }
            // R04：底坞「空格预览」→ 复用预览卡（不新造 QuickLook 通路）。
            view.onQuickLook = { [weak self] item in
                guard let self else { return }
                self.previewSourceSide = self.activePane
                // `previewPlaylist` 是 `[FileEntry]`，不是 URL 数组（差一点写成 URL 会编译红）。
                let entry = FileEntry(path: item.path, name: item.name, isDirectory: item.isDirectory)
                self.previewPlaylist = [entry]
                AppCoordinator.shared.openTool(.preview, in: self)
            }
            // 身份取自形参 `model.id`（= 标签/卡片 id），与其余 4 类特化卡完全一致。
            view.dockBox = windowDockBox(for: model.id)
            let scopeKey = scopePath ?? "all"
            let tagKey = tagFilter?.name ?? ""
            card.mountSwiftUIContent(view, tagID: "swiftui:search:\(query):\(scopeKey):\(tagKey)")
            return true
        case .tagManager, .taskCenter, .welcome:
            // P01（2026-12-03 真机缺陷「卡头写标签管理、正文是插件中心」）：
            // 这三张卡此前返回 false —— 既不被当成工具卡（于是被 handOff 绑进
            // left/rightPaneContainer），又由 applyActiveTabContent 往那个共享容器上
            // 贴 AppKit 单例工具页。容器一换绑给别的目录卡，整块工具页被搬走，
            // 卡片正文就永久错位。现在给每张卡配一个**卡自带**的 FFPaneContentHostView，
            // 与文件容器彻底解耦（口径同设置 / 插件中心 / 同步 / 查重的 SwiftUI 宿主）。
            let tag: String
            switch model.kind {
            case .tagManager: tag = "owned:tagManager"
            case .taskCenter: tag = "owned:taskCenter"
            default: tag = "owned:welcome"
            }
            if let existing = card.ownedContentHost,
               // Plan 10B-Fix · T3：工具页挂在被裁切的 `clippedContentView` 上，
               // 幂等键也在那一层（`contentView` 现在是底坞用的无裁切浮层）。
               card.clippedContentView.identifier?.rawValue == tag {
                existing.showTool()
                return true
            }
            let ownedHost = FFPaneContentHostView(frame: .zero)
            card.mountOwnedContent(ownedHost, tagID: tag)
            switch model.kind {
            case .tagManager:
                // P01：卡片自带宿主不在 left/rightContentHost 之列，工具页不能再靠
                // 两个属性反推 side，改由控制器注入「宿主 → 槽位」解析器。
                FFTagManagerToolPage.shared.paneViewModelResolver = { [weak self] host in
                    guard let self, let slot = self.paneSlot(containingView: host) else { return nil }
                    return self.viewModel(slot: slot)
                }
                FFTagManagerToolPage.shared.runContextResolver = { [weak self] host in
                    guard let self, let slot = self.paneSlot(containingView: host) else { return nil }
                    return self.tagRulesRunContext(slot: slot)
                }
                // Wave 2 · W2-A3：标签卡同样要拿到载荷盒子，
                // 否则「运行规则 / 删除标签」两个圆钮在底坞上永远是空壳。
                FFTagManagerToolPage.shared.dockBox = windowDockBox(for: model.id)
                FFTagManagerToolPage.shared.attach(to: ownedHost)
            case .taskCenter:
                // R08d（2026-12-03，Plan 05）· 方案 10A：任务中心换成 SwiftUI 液态玻璃任务流。
                // Plan 10A · T6：旧的 `FFTaskCenterToolPage` / `TaskPanelWindowController`
                // 已物理删除（⌘0 与卡片流现在都经 `FFTaskCenterPaneHost` 用同一张 SwiftUI 卡）。
                var taskView = FFTaskCenterCardSwiftUIView()
                taskView.onReveal = { [weak self] path in
                    self?.revealTaskLocation(path: path)
                }
                card.mountSwiftUIContent(taskView, tagID: "swiftui:taskCenter")
                return true
            default:
                FFWelcomeToolPage.shared.attach(to: ownedHost)
            }
            ownedHost.showTool()
            return true
        case .preview(let url):
            // P0-3（Plan 09 · M1）：预览卡自带独立宿主（每卡一份 FFPreviewToolPage 实例）。
            // 旧实现把它塞进共享文件容器，容器里残留的上一张工具页就成了正文。
            let view = Self.previewPage(for: card,
                                        url: url,
                                        dockBox: windowDockBox(for: model.id),
                                        cardID: model.id)
            card.mountOwnedContent(view, tagID: "owned:preview")
            return true
        case .folder, .textEditor:
            // 文本编辑卡仍由既有 AppKit 编辑器承载；文件卡走分栏容器。
            return false
        }
    }

    /// N04 Stage 4：哪些卡允许拖出窗缘拆成独立窗口。
    ///
    /// 只有文件夹卡与代码编辑器卡有「独立单栏窗口」语义；设置 / 查重 / 同步 /
    /// 插件中心 / 标签 / 任务 / 欢迎都是全窗口唯一的单例页，拆出去只会得到一个
    /// 内容对不上的空窗，所以在拖拽阶段就钳死（徽标不出现 + 一次「不许」触觉）。
    static func canTearOffCard(kind: FFWorkspaceCardKind) -> Bool {
        _ = kind
        // 独立单卡窗完整保留 Card Deck 壳与顶栏药丸，任何非占位卡都可拆出。
        return true
    }

    /// N04：拖拽期底坞淡出 / 松手淡回。
    ///
    /// 只动 alpha，不动 isHidden —— 隐藏会触发一次完整的 dock 布局与玻璃重建，
    /// 抬起瞬间正好是 120Hz 跟手最敏感的时刻。Wave 1 起全窗只有一条底坞，
    /// 因此不再需要「逐槽按是否活动栏做 0.88 缩放」那套降权。
    func setDockDimmedForCardDrag(_ dimmed: Bool) {
        windowDockCoordinator.host.alphaValue = dimmed ? 0 : 1
    }

    /// 卡片种类是否由 SwiftUI 独立宿主承载（不占用 left/rightPaneContainer）。
    static func isToolCardKind(_ kind: FFWorkspaceCardKind) -> Bool {
        switch kind {
        case .settings, .pluginCenter, .folderSync, .dedupWorkbench, .newCard, .search, .preview:
            return true
        case .tagManager, .taskCenter, .welcome:
            // P01（2026-12-03）：这三张卡也必须是「工具卡」—— 它们由**卡自带**的
            // AppKit 宿主承载（不是 SwiftUI 宿主），但同样绝不占 left/rightPaneContainer。
            // 之前返回 false 会让 handOff 把它们当目录卡绑进共享容器，容器换绑时
            // 整块工具页被搬走，卡头与正文就错位了。
            return true
        case .folder, .textEditor:
            return false
        }
    }

    /// 查重扫描根的合法性判定（真缺陷 I 的判别性守卫）。
    ///
    /// 空串会被 `URL(fileURLWithPath: "")` 解析成进程当前工作目录，`/` 则是整块磁盘；
    /// 两者都会让 BLAKE3 全量哈希跑去扫几十万文件，界面上「点重扫毫无反应」。
    /// 只接受真实存在的目录。
    static func dedupScanRoot(_ scope: String) -> String? {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return trimmed
    }

    /// SwiftUI 查重卡的扫描出口：走与 AppKit 卡完全相同的 BLAKE3 后端与映射规则。
    private func runSwiftUIDedupScan(scope: String, completion: @escaping ([FFDedupGroupModel]) -> Void) {
        guard let root = Self.dedupScanRoot(scope) else {
            FFDebug.log("[DEDUP] 拒绝扫描非法 scope=\(scope)")
            DispatchQueue.main.async { completion([]) }
            return
        }
        FFDebug.log("[DEDUP] runSwiftUIDedupScan scope=\(root)")
        var collected: [FFDedupGroupModel] = []
        DuplicateScanBridge.shared.scanDuplicates(
            path: root,
            progressHandler: { _, _ in },
            groupHandler: { group in
                let copies = group.files.enumerated().map { index, file in
                    FFDedupCopyModel(id: group.id + "#" + String(index),
                                     path: file.path,
                                     modifiedText: FFDuplicateScanToolPage.dateText(file.modified),
                                     isKept: index == 0)
                }
                let firstName = group.files.first.map { ($0.path as NSString).lastPathComponent } ?? ""
                // S07：与 FFDupDuplicateScanToolPage 同口径 —— 组标题只放真实文件名。
                collected.append(FFDedupGroupModel(id: group.id,
                                                   title: firstName.isEmpty ? "未命名文件" : firstName,
                                                   hashText: String(group.hash.prefix(10)),
                                                   sizeBytes: Int64(group.size),
                                                   copies: copies))
            },
            completion: { _ in
                FFDebug.log("[DEDUP] scan completed groups=\(collected.count)")
                DispatchQueue.main.async { completion(collected) }
            }
        )
    }

    func handOffPaneContainers() {
        handOffPaneContainersCountForTesting += 1
        // 图 A（2026-12-18）：只有舞台真的接管正文时才允许搬容器。未接管时经典分栏
        // 骨架必须保持原样 —— 否则任何一次布局回调都会把正文容器搬进卡片，骨架被掏空。
        guard deckTakeoverApplied else { return }
        // 先把每一张**可见卡**按它自己的种类装好：工具卡走 SwiftUI 独立宿主，
        // 文件卡才允许使用分栏容器。这样「设置 + 插件中心」「同步 + 查重」任何组合
        // 都是两张各自完整的卡，不存在抢容器导致的空壳或错位。
        let slots = cardDeck.trackWindow.slots
        let pinnedSlots = Array(0..<min(max(0, cardDeck.metrics.lockedCount), cardDeck.cards.count))
        let bindingSlots = pinnedSlots + slots
        for slot in allPaneSlots {
            fileListView(slot: slot)?.setSinglePaneMode(directoryColumnsAllowed)
        }
        for index in pinnedSlots {
            guard cardDeck.cards.indices.contains(index) else { continue }
            let model = cardDeck.cards[index]
            guard let view = cardDeck.cardView(for: model.id) else { continue }
            let handled = mountToolCardIfNeeded(view, model: model)
            if !handled {
                view.unmountSwiftUIContent()
                view.unmountOwnedContent()
            }
        }
        for (offset, visibleCard) in cardDeck.visibleCardViews.enumerated() {
            guard slots.indices.contains(offset) else { continue }
            let index = slots[offset]
            guard cardDeck.cards.indices.contains(index) else { continue }
            let model = cardDeck.cards[index]
            let handled = mountToolCardIfNeeded(visibleCard, model: model)
            if !handled {
                visibleCard.unmountSwiftUIContent()
                // P01：卡片自带的 AppKit 宿主（标签管理 / 任务中心 / 欢迎页）也要清掉，
                // 否则卡从工具态切回目录态后，旧工具页会残留在正文里。
                visibleCard.unmountOwnedContent()
            }
        }

        // N03：三个槽位各自一条换绑链；本轮用不到的槽位必须 restore，否则容器会留在
        // 一张已离场的卡片里，下次升栏时正文错位。
        //
        // N08（2026-12-03 真机缺陷修复）：容器数量必须跟**可见文件卡数量**走，不能跟
        // `activeSlotCount` 走 —— 这两个口径本来就不一致。实测复现：左栏 2 个标签 + 右栏
        // 1 个标签 = 3 张卡全部来自槽位 0/1（第三槽未 engaged，`activeSlotCount` 仍是 2），
        // 于是只绑了 2 个容器，第 3 张卡卡头写着「Applications 55 项」、正文永久空白
        // （`[HANDOFF]` 日志里从来没有 slot=2）。
        // 正确口径：可见槽位里有几张文件卡，就绑几个容器（上限 3，槽位 0/1/2 顺序分配）。
        // 第三槽的容器与 PaneViewModel 在窗口初始化时就已建好，即使它自己的标签库没被
        // 用过也能当第三块渲染面复用 —— 换绑时靠上面的 captureSession/restoreSession
        // 双会话机制保证不串台。
        let visibleFolderTracksForBinding: [Int] = bindingSlots.filter { index in
            guard cardDeck.cards.indices.contains(index) else { return false }
            return !Self.isToolCardKind(cardDeck.cards[index].kind)
        }
        // Plan 10C-R2 · T4.3（2026-12-09 用户裁定）：绑定上限不再写死 3。
        //
        // 旧实现 `min(3, …)` + `Array(0..<3)` 两个 3 是「物理容器只有 3 个」时代的
        // 硬编码。舞台现在按宽度动态给到最多 6 槽，第 4 槽起没有真实容器可用，
        // 但也**绝不能复用同一容器**（复用会让两张卡的正文串台）。
        // 正确口径：
        //   · 物理容器数 = 本窗实际拥有的容器（左 / 右 / 第三槽，当前 3）；
        //   · 绑定上限 = min(物理容器数, 可见文件卡数)；
        //   · 超出上限的可见卡保持占位说明「点按此卡切到该标签」（下面 guard 分支已实现）。
        //
        // 为什么物理容器数与可见槽位数必须分开记账：可见槽位由舞台按宽度动态解
        // （最多 `FFDeckLayoutMath.maxVisibleCount` 个），而物理容器是窗口初始化时
        // 建好的固定几个（左 / 右 / 第三槽）。两者混用会让「4 张卡同屏」去问第 4 个容器，
        // 拿到 nil 后要么跳过、要么（更糟）被实现成复用第 3 个，两张卡正文当场串台。
        // 新增物理容器属于窗口层的改动（建 PaneViewModel / FileListView / 底坞三件套），
        // 不在本文件职责内：这里只如实统计现有容器，超出的槽位由下面的
        // `guard slot < boundContainerCount` 分支保持占位说明。
        // **W9B-1.2（第 4 槽真接入）**：4 栏时先按需创建第 4 槽，否则第 4 张目录卡永远显示空壳。
        if effectiveColumnsNow >= 4 {
            ensureFourthPaneContainer()
        }
        // 动态物理容器池：按当前真实容器槽位枚举，滚动到视口的目录卡即时换绑。
        let physicalPool: [NSView?] = allPaneSlots.map { paneContainer(slot: $0) }
        let physicalContainerCount = physicalPool.compactMap { $0 }.count
        let boundContainerCount = min(physicalContainerCount, visibleFolderTracksForBinding.count)
        let paneSlots = Array(0..<max(1, physicalContainerCount))
        let pairs: [(Int, NSView?, FFDeckContentHandoff)] = paneSlots.map { slot in
            (slot, paneContainer(slot: slot), deckHandoff(slot: slot))
        }
        // 02 终局：切卡只手切宿主容器可见性，彻底禁止同步 cacheDisplay 抓图。
        for (slot, container, handoff) in pairs {
            guard let container else { continue }
            // 真机缺陷 H（2026-11-25）：卡片壳会被 `syncVisibleCardCount` 按新的轨道窗口
            // 增删。如果容器上一次被搬进的那张卡刚好在这一轮被 removeFromSuperview 销毁，
            // 容器就跟着那张死卡一起离开视图树；而 handoff 的 isHandedOff 仍是 true、
            // superview 也仍指向那张死卡，于是下一次 move() 直接返回 false（“已经在目标里”），
            // 卡片便只剩卡头、正文永久空白（真机：左卡写 Applications 52 项，内容区全空）。
            // 因此每轮搬移前先核对宿主卡是否还活着，不在了就强制搬回包裹视图。
            if let liveContainer = handoff.container,
               let hostSuper = liveContainer.superview,
               // T3：接管容器的父视图现在是无裁切浮层里的 overlayContentView。
               // 固定卡（lockedCardViews）同样是合法宿主 —— 漏查它们会把固定卡的
               // 正文容器误判成「宿主卡已销毁」并强行搬回包裹视图，表现为固定卡正文空白。
               !cardDeck.visibleCardViews.contains(where: {
                   $0.contentView === hostSuper || $0.overlayContentViewForTesting === hostSuper
               }),
               !cardDeck.lockedCardViews.contains(where: {
                   $0.contentView === hostSuper || $0.overlayContentViewForTesting === hostSuper
               }) {
                let restored = handoff.restore()
                liveContainer.isHidden = true
                FFDebug.log("[HANDOFF] slot=\(slot) 宿主卡已被销毁 → 强制搬回包裹视图 restored=\(restored)")
            }
            // M01A（2026-12-02 轨道逻辑治本第三步）：动态槽位绑定，破除双物理面板死绑。
            // 旧逻辑是「side → tabsStore(for: side).active.id → cardTrackIndex」，容器绑的是
            // 「该侧活动标签」，于是两张同侧文件卡同时进视口时，第二个槽位永远拿不到容器
            // （两张卡只有一张有正文，另一张空壳）；反过来滑动视口后又会出现容器跟错卡。
            // 新逻辑：按「可见槽位里的文件卡」顺序分配 —— 第 i 张文件卡给槽位 i，
            // 与卡片属于哪一侧无关。可见文件卡不足时，靠后的槽位回包裹视图。
            let visibleFolderTracks: [Int] = bindingSlots.filter { index in
                guard cardDeck.cards.indices.contains(index) else { return false }
                return !Self.isToolCardKind(cardDeck.cards[index].kind)
            }
            let boundTrack: Int? = visibleFolderTracks.indices.contains(slot)
                ? visibleFolderTracks[slot] : nil
            guard slot < boundContainerCount,
                  let trackIndex = boundTrack,
                  let card = cardDeck.cardView(for: cardDeck.cards[trackIndex].id) else {
                // 这一槽位本轮没有可绑的文件卡（可见文件卡不足 / 该槽是工具卡）。
                // 内容搬回包裹视图，卡片如实显示占位说明（「点按此卡切到该标签」），
                // 绝不能让卡头写 A、正文空着 —— 更不能不 restore（那样容器随可见槽位
                // 复用跑到别的标签卡片里，卡头与内容会错位）。
                FFDebug.log("[HANDOFF] slot=\(slot) 无可用文件卡槽位（可见文件卡=\(visibleFolderTracks) 绑定上限=\(boundContainerCount)）→ restore")
                handoff.restore()
                container.isHidden = true
                setBoundTabID(nil, slot: slot)
                deferredHandoffSlots.remove(slot)
                continue
            }
            // 局部名不能叫 boundTabID：会遮蔽同名访问器 `boundTabID(slot:)`。
            let boundCardID = cardDeck.cards[trackIndex].id
            let targetIndex = slots.firstIndex(of: trackIndex) ?? -1
            // P1-11：目标卡会话与槽位活会话不同、且槽位 PaneViewModel 正在异步加载时，
            // 绝不能「跳过 restoreSession 却仍把旧容器搬进新卡」—— 那会让 B 卡的标题盖在
            // 仍属于 A 会话（加载中）的正文上。此处推迟换绑：保留旧绑定，让加载结果写回真正
            // 归属的标签；容器暂不搬入目标卡；加载完成后由 updatePaneUI(slot:) 重试本方法。
            let slotViewModel = viewModel(slot: slot)
            let targetTabForBinding = tabSession(for: boundCardID)
            let slotSessionMatchesTarget = targetTabForBinding.map {
                slotViewModel.state.path == $0.state.path
                    && slotViewModel.state.smartFolder?.url == $0.state.smartFolder?.url
            } ?? true
            if slotViewModel.state.isLoading, !slotSessionMatchesTarget {
                deferredHandoffSlots.insert(slot)
                FFDebug.log("[HANDOFF] slot=\(slot) 目标卡 \(boundCardID.uuidString.prefix(8)) 会话不同但槽位正在加载 → 推迟换绑")
                continue
            }
            deferredHandoffSlots.remove(slot)
            // 槽位绑定的标签变了：先把即将离场的面板状态写回它自己的 PaneTabSession，
            // 否则 A 目录的滚动位置/选中项会被 B 目录的刷新覆盖掉（双面板共用一个容器的
            // 经典串台缺陷）。目录没变就不重复写，避免每次 layout 都触发一次 store 变更。
            let previousBoundTabID = boundTabID(slot: slot)
            // N08（2026-12-03）：写回目标必须是「标签自己的归属槽位」，不是「容器所在槽位」。
            // 容器按可见顺序动态复用后，槽位 2 的容器很可能正渲染着左栏（槽位 0）的标签；
            // 若仍按 tabsStore(slot: 2) 找 previousTabID，永远找不到 → 用户在第 3 张卡里
            // 的导航/滚动全部丢失（换绑即回滚）。用 slotFor(tabID:) 反查真正的主人。
            let previousOwnerSlot = previousBoundTabID.flatMap { slotFor(tabID: $0) } ?? slot
            if let previousTabID = previousBoundTabID, previousTabID != boundCardID,
               let previousStore = tabsStore(slot: previousOwnerSlot),
               let previousIndex = previousStore.tabs.firstIndex(where: { $0.id == previousTabID }) {
                let previousVM = viewModel(slot: slot)
                let previousTab = previousStore.tabs[previousIndex]
                // 只有面板确实还停在这张卡的目录上才写回。接管期容器会按可见槽位换绑，
                // 而下面的 restoreSession 带 isLoading 闸门（防止打断在途导航），
                // 于是可能出现「已换绑到 C、面板里还是 A」的中间态：此时无条件写回会把
                // C 这张卡的目录改成 A（实测左栏标签变 ["/tmp/a", "/tmp/a"]、/tmp/c 丢失）。
                let stillOnPreviousTab = previousVM.state.path == previousTab.state.path
                    && previousVM.state.smartFolder?.url == previousTab.state.smartFolder?.url
                if stillOnPreviousTab {
                    previousStore.updateState(at: previousIndex, previousVM.captureSession())
                    FFDebug.log("[HANDOFF] slot=\(slot) 槽位换绑 \(previousTabID.uuidString.prefix(8)) → \(boundCardID.uuidString.prefix(8))，旧面板会话已写回")
                } else {
                    FFDebug.log("[HANDOFF] slot=\(slot) 槽位换绑 \(previousTabID.uuidString.prefix(8)) → \(boundCardID.uuidString.prefix(8))，面板未停在该卡目录（\(previousVM.state.path) ≠ \(previousTab.state.path)）→ 跳过写回")
                }
            }
            setBoundTabID(boundCardID, slot: slot)
            // M01A：双会话复用 —— 容器换了绑定的标签，必须把该标签自己的浏览会话
            // 载入这槽的 PaneViewModel，否则容器显示的还是上一张卡的目录（卡头写 B、
            // 正文是 A 的内容）。载入走 restoreSession，后续滚动/选中都落在正确会话上；
            // 离场时的写回见上面 captureSession 那段，两边合起来保证零丢状态。
            //
            // 三个必守条件（2026-12-02 实测踩过）：
            // ① 只在**真的换绑**时载入。每轮都按「路径不同就 restore」会让 handOff 与
            //    正在进行的 navigate 互相打架：用户刚导航到 B，标签里还是 A，于是 restore
            //    把面板按回 A，导航永远不收敛（实测 FFBatch2 六条「目录未加载完成」）。
            // ② 面板正在加载时不载入，否则会打断在途的目录读取。
            // ③ 目录与智能文件夹都相同就不载入 —— 同目录重载会白刷列表、把滚动位置弹回顶部。
            if !viewModel(slot: slot).state.isLoading,
               let targetTab = tabSession(for: boundCardID),
               viewModel(slot: slot).state.path != targetTab.state.path
                || viewModel(slot: slot).state.smartFolder?.url != targetTab.state.smartFolder?.url {
                viewModel(slot: slot).restoreSession(targetTab.state)
            }
            // N00：卡头项数与底坞同源 —— 换绑后容器渲染的是该槽位的活会话，
            // 卡头副标题必须按活状态回填，否则会出现「卡头 6 项 / 底坞 46 项」。
            //
            // R00a（2026-12-03，Plan 05）：只对真·目录卡回填项数。预览/编辑卡也走
            // 容器绑定，此前同样被回填成「N 项」，卡头副标题残留上一个目录的项数。
            if case .folder = cardDeck.cards[trackIndex].kind {
                card.applyLiveSubtitle(Self.liveCardSubtitle(for: viewModel(slot: slot).state))
                card.applyLiveTitle(Self.liveCardTitle(for: viewModel(slot: slot).state))
                cardDeck.syncFolderHeader(id: boundCardID, title: card.titleText, subtitle: card.subtitleText)
            }
            // P01（2026-12-03）：文件容器此前可能挂载过旧工具页（showTool()），
            // 换绑给 .folder 卡片时必须强制切回 showFiles()，杜绝「文件卡头 + 工具正文」缝合怪。
            //
            // Q00 P0-1（2026-12-03 用户裁定·空格预览被误杀）：这段绝不能无条件 showFiles()。
            // 上一版把「所有非 SwiftUI 工具卡」都当文件卡绑容器，其中包含 .textEditor ——
            // 而卡片流里 .textEditor 正是「文件预览」标签（cardKind(for:) 把 .tool(.preview)
            // 映射成 .textEditor）。于是空格刚 attach 完 FFPreviewToolPage 并 showTool()，
            // 紧随其后的 handOff 立刻 showFiles() 把它盖掉（实测预览闪 1ms 就消失）。
            // 正确口径：只有真·目录卡切文件视图，其余（预览 / 标签 / 任务 / 欢迎）一律 showTool()。
            if case .folder = cardDeck.cards[trackIndex].kind {
                contentHost(slot: slot)?.showFiles()
            } else {
                contentHost(slot: slot)?.showTool()
            }
            let moved: Bool
            container.isHidden = false
            if handoff.isHandedOff, container.superview === card.contentView {
                // W2-2：固定内容槽位复用——同一宿主卡不 remove/add，只做 frame 对齐。
                let actions = ScopedCAActionDisabler()
                if abs(container.frame.width - card.contentView.bounds.width) > 0.5
                    || abs(container.frame.height - card.contentView.bounds.height) > 0.5 {
                    container.frame = card.contentView.bounds
                }
                actions.commit()
                moved = false
            } else {
                moved = handoff.move(into: card.contentView, container: container)
                if moved {
                    let actions = ScopedCAActionDisabler()
                    container.frame = card.contentView.bounds
                    actions.commit()
                }
            }
            // Wave 1：底坞**不再随容器搬进卡片**。它已上提到窗口顶层唯一宿主
            // （`FFWindowDockOverlayHost`），物理上不可能被卡片圆角裁切碰到；
            // 因此这里既不需要搬迁、也不需要还原 —— `FFDockOverlayRelocation` 已删除。
            FFDebug.log("[HANDOFF] slot=\(slot) → slotIndex \(targetIndex) track=\(trackIndex) card=\(boundCardID.uuidString.prefix(8)) moved=\(moved)")
            card.refreshContentPlaceholder()
        }
        // 其余可见卡（既不是左也不是右的激活标签）保持占位说明。
        for index in slots {
            guard let card = cardDeck.visibleCardView(atTrackIndex: index) else { continue }
            card.refreshContentPlaceholder()
        }
        // N00：换绑后容器渲染的目录可能已不是焦点卡，侧栏高亮必须同源刷新。
        syncSidebarFocus()
    }

    private func cardViewHosting(_ container: NSView) -> FFWorkspaceCardView? {
        var view = container.superview
        while let current = view {
            if let card = current as? FFWorkspaceCardView { return card }
            view = current.superview
        }
        return nil
    }

    /// 热路径快照唯一出口：同一 cardID 节流 ≥1.0s，内容标脏可立即重抓。
    @discardableResult
    func captureSnapshotIfNeeded(for cardView: NSView,
                                 cardID: UUID,
                                 folderPath: String?,
                                 now: Date = Date()) -> Bool {
        guard snapshotCaptureGate.shouldCapture(cardID: cardID, now: now) else {
            snapshotThrottleSkipsForTesting += 1
            return false
        }
        if let handler = snapshotCaptureHandlerForTesting {
            handler(cardView, cardID, folderPath)
        } else {
            _ = FFCardSnapshotCache.shared.capture(cardView, id: cardID, path: folderPath)
        }
        snapshotCaptureGate.recordCapture(cardID: cardID, now: now)
        snapshotCaptureCountForTesting += 1
        return true
    }

    /// 退出接管：容器搬回原包裹视图、舞台隐藏、分栏骨架恢复。
    func endDeckTakeover() {
        // Wave 1：底坞已上提到窗口顶层，不再随容器搬迁，因此这里只需搬回容器本身。
        // Plan 10C-R2 · T4.3：按**实际容器数**遍历，不再写死 0/1/2。
        // **W9B-1.2**：同样纳入第 4 槽，否则 4 栏退出接管时第 4 张卡的容器不会被 restore。
        var endPool: [NSView?] = [leftPaneContainer, rightPaneContainer, thirdPaneContainer]
        if let fourth = fourthPaneContainer { endPool.append(fourth) }
        let containerSlots = Array(0..<max(1, endPool.compactMap { $0 }.count))
        for slot in containerSlots { deckHandoff(slot: slot).restore() }
        for container in endPool.compactMap({ $0 }) { container.isHidden = false }
        deckTakeoverApplied = false
        // Step 5：恢复旧分栏骨架（与 applyDeckTakeover 的隐藏动作对称）。
        paneSplitView?.isHidden = false
        leftActiveBorder?.isHidden = activePane != .left
        rightActiveBorder?.isHidden = activePane != .right
        refreshAllTitleHeaders()
        refreshTopBarNavigationAvailability(force: true)
    }

    /// 「显示」菜单里的开关（持久化 + 立刻生效）。
    @objc func menuToggleCardDeck(_ sender: Any?) {
        let next = !FFDeckPresentationPolicy.isEnabled()
        FFDeckPresentationPolicy.setEnabled(next)
        applyDeckTakeover()
        refreshTabStrip(side: activePane)
        FFDebug.log("[CARDDECK] 用户开关 → \(next)")
    }

    /// v0.8.1 Task 4.2：顶栏「同步」钮 → 打开目录同步工具页（不再只是记录意图）。
    func openFolderSyncCardFromTopBar() {
        _ = openToolTab(.folderSync)
    }

    /// 插件中心（v0.8.1 Task 6.1）：作为工具标签打开，与设置/同步同构。
    func openPluginCenterCardFromTopBar() {
        if !openToolTab(.pluginCenter) {
            FFDebug.log("[TOPBAR] 插件中心打开失败")
        }
    }

    func viewModel(for side: PaneSide) -> PaneViewModel {
        side == .left ? leftPaneViewModel : rightPaneViewModel
    }

    func tabsStore(for side: PaneSide) -> PaneTabsStore? {
        side == .left ? leftTabsStore : rightTabsStore
    }

    func contentHost(for side: PaneSide) -> FFPaneContentHostView? {
        side == .left ? leftContentHost : rightContentHost
    }

    // MARK: - P8 测试入口（不改生产行为，只把私有出口暴露给测试）

    func selectPillForTesting(_ id: String) { selectPill(id) }

    func focusCardForTesting(_ id: UUID) { focusCard(id) }

    func handleAddCardForTesting() {
        // Q02： 已改为打开起始页；测试入口保持同一路径。
        openOrFocusNewCard()
    }

    /// 按激活标签的内容类型切换文件 UI / 工具页（B1）。
    func applyActiveTabContent(side: PaneSide) {
        applyActiveTabContent(slot: slot(for: side))
    }

    /// N03：槽位版。
    func applyActiveTabContent(slot: Int) {
        guard let store = tabsStore(slot: slot), let host = contentHost(slot: slot) else { return }
        let flags = FFChromeVisibility.flags(for: store.active.content, isSinglePane: isSinglePaneMode)
        if flags.fileToolbar || flags.detailsBar || flags.dock {
            host.showFiles()
        } else {
            // P01（2026-12-03）：卡片流接管期内，工具卡已由 SwiftUI 独立宿主渲染
            // （见 mountToolCardIfNeeded），严禁再往文件容器的 contentHost 上贴旧版
            // AppKit 工具页 —— 否则容器换绑回目录卡时会把旧工具页带进文件夹卡片里，
            // 出现「文件夹卡头 Iris 4 项 + 插件中心正文」的缝合怪。
            // 注意：store.active.toolID 的类型是 FFToolTabID，其中没有 dedupWorkbench
            // （那是 FFWorkspaceCardKind 的 case），所以这里只列真实存在的三项。
            // Q02：起始页同样由 SwiftUI 独立宿主渲染，且它不是工具页（toolID 为 nil），
            // 不提前 return 就会一路走到 host.showTool() 把上一张工具页贴上来。
            if store.active.content.isNewCard || store.active.content.isSearch {
                viewModel(slot: slot).suspendSmartFolderQuery()
                refreshTitleHeaderMode(slot: slot)
                refreshWindowDock()
                return
            }
            if isCardDeckTakeoverOn,
               let toolID = store.active.toolID,
               // P0-3（Plan 09 · M1）：`.preview` 也由卡片自带宿主渲染 —— 不加进这份清单，
               // 它就会落到下面 `FFPreviewToolPage.shared.attach(to: host)` 分支，
               // 把共享单例页贴进文件容器，于是正文变成上一次挂在那里的工具页。
               [.settings, .pluginCenter, .folderSync, .tagManager, .taskCenter, .welcome, .preview].contains(toolID) {
                viewModel(slot: slot).suspendSmartFolderQuery()
                refreshTitleHeaderMode(slot: slot)
                refreshWindowDock()
                return
            }
            if store.active.toolID == .settings {
                FFSettingsPaneHost.shared.attach(to: host)
            } else if store.active.toolID == .tagManager {
                FFTagManagerToolPage.shared.attach(to: host)
            } else if store.active.toolID == .duplicateScan {
                FFDuplicateScanToolPage.shared.attach(to: host)
            } else if store.active.toolID == .taskCenter {
                FFTaskCenterPaneHost.shared.attach(to: host)
            } else if store.active.toolID == .preview {
                FFPreviewToolPage.shared.attach(to: host)
            } else if store.active.toolID == .welcome {
                FFWelcomeToolPage.shared.attach(to: host)
            } else if store.active.toolID == .folderSync {
                FFFolderSyncToolPage.shared.attach(to: host)
            } else if store.active.toolID == .pluginCenter {
                FFPluginCenterToolPage.shared.attach(to: host)
            }
            // review I2：工具标签激活时面板不可见，停止智能文件夹查询。
            viewModel(slot: slot).suspendSmartFolderQuery()
            host.showTool()
        }
        refreshTitleHeaderMode(slot: slot)
        refreshWindowDock()
    }

    func tabStrip(for side: PaneSide) -> PaneTabStripView? {
        tabStrip(slot: slot(for: side))
    }

    /// N03：第三栏没有顶栏标签条（顶栏只挂两条），槽位 2 恒为 nil。
    func tabStrip(slot: Int) -> PaneTabStripView? {
        switch slot {
        case 0: return leftTabStrip
        case 1: return rightTabStrip
        default: return nil
        }
    }

    /// 面板状态变化（导航/排序/筛选/选中）后同步到激活标签并刷新标题
    func syncTabStrip(side: PaneSide, state: PaneState) {
        syncTabStrip(slot: slot(for: side), state: state)
    }

    /// N03：槽位版（第三栏走独立绑定记账，不写 [PaneSide: UUID] 字典）。
    func syncTabStrip(slot: Int, state: PaneState) {
        // N08（2026-12-03）：容器的「所在槽位」与「绑定标签的归属槽位」不是一回事。
        // 容器按可见文件卡顺序动态复用后，槽位 2 的容器可能正渲染左栏（槽位 0）的标签；
        // 若仍拿 tabsStore(slot: 2) 去找 boundTabID，找不到就会退化成 updateActiveState，
        // 把这张卡的目录写进第三槽自己的活动标签（标签头与内容错位）。
        // 所以先把绑定标签解析回它的主人槽位，再在主人的标签库里写回。
        let boundID = isCardDeckTakeoverOn ? boundTabID(slot: slot) : nil
        let ownerSlot = boundID.flatMap { slotFor(tabID: $0) } ?? slot
        guard let store = tabsStore(slot: ownerSlot) else { return }
        // M01A（2026-12-02）：接管期容器按「可见槽位」绑定，未必绑在该侧的活动标签上。
        // 此时若照旧写 activeIndex，就会把 B 目录的路径盖到 A 标签头上
        // （实测：左栏 [a, c] 变成 [a, a]，c 的目录被 a 覆盖丢失）。
        // 面板状态属于「容器此刻渲染的那个标签」，所以优先写回槽位绑定的标签。
        // 02 专项：激活标签切换期间，VM(slot:) 会先载入新 active 标签的状态；此时容器
        // 仍绑定旧卡，绝不能把新 active 的目录写进旧绑定标签（否则出现两张 dir-3 复制卡）。
        let active = store.active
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
        refreshTabStrip(slot: slot)
    }

    // MARK: - N00（2026-12-02）侧栏高亮与焦点卡片同源

    /// 把当前焦点面板的目录同步到侧栏高亮（唯一出口）。
    ///
    /// 真机缺陷：切焦点到右卡（桌面）后侧栏仍亮着上一张卡的目录。
    /// 根因是侧栏 `setSelectedPath` 只有「点侧栏」三个调用点，主窗切卡 / 换绑 / 导航
    /// 从不回写。这里统一在三条链路的收尾处调用，路径经 SidebarView 映射成真实行。
    func syncSidebarFocus() {
        if isCardDeckTakeoverOn,
           let focusedID = cardDeck.focusedCardIDForQA,
           let tab = tabSession(for: focusedID) {
            if tab.content.isFiles {
                let path = tab.state.path
                sidebarView.syncFocusSelection(path: path.isEmpty ? nil : path)
            } else {
                sidebarView.syncFocusSelection(path: nil)
            }
            return
        }
        // B05（Plan 08 · M4）：焦点卡是工具卡 / 起始页 / 搜索卡时，侧栏**不许**再亮着
        // 背后那个隐藏 PaneViewModel 的旧目录 —— 旧实现在这类状态下盲目回写路径，
        // 于是「目录同步」卡亮在屏幕上、侧栏「桌面」却紫着（真机 a8798f4a 铁证）。
        if isCardDeckTakeoverOn, let content = focusedCardContent(), !content.isFiles {
            sidebarView.syncFocusSelection(path: nil)
            return
        }
        // 空路径不是「某个目录」：传 "" 会让侧栏把空串当选中态保留，真机表现为
        // 侧栏残留一条看不见的高亮。没有路径就明确清空。
        let path = viewModel(for: activePane).state.path
        sidebarView.syncFocusSelection(path: path.isEmpty ? nil : path)
    }

    // MARK: - B05 侧栏点击的唯一落点解析

    /// 当前焦点卡的内容类型（卡片接管关闭时返回 nil，走传统双栏语义）。
    func focusedCardContent() -> FFTabContent? {
        guard isCardDeckTakeoverOn else { return nil }
        // B05（Plan 08 · M4）：必须优先读**渲染层**焦点（用户眼睛看到的那张卡）。
        // `boundTabID(slot: activePaneSlot)` 是标签归属槽位，不是焦点：
        // 工具卡（设置 / 插件中心 / 同步…）打开后挡在文件卡前面时，槽位绑定的仍是
        // 背后的文件标签，于是「焦点是谁」判错 —— 侧栏点击分流会走错分支（点侧栏
        // 不切目录卡），高亮也清不掉。两者分叉时以渲染层为准。
        if let focusedCardID = cardDeck.focusedCardIDForQA,
           let content = tabSession(for: focusedCardID)?.content {
            return content
        }
        guard let cardID = boundTabID(slot: activePaneSlot) else { return nil }
        return tabSession(for: cardID)?.content
    }

    /// 已存在指向该目录的文件卡时聚焦它（跨三个槽位、跨全部标签）。
    @discardableResult
    func focusFolderCard(path: String) -> Bool {
        let target = (path as NSString).standardizingPath
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            for tab in store.tabs where tab.isFileTab {
                guard (tab.state.path as NSString).standardizingPath == target else { continue }
                applyCardFocus(cardID: tab.id)
                return true
            }
        }
        return false
    }

    /// 在活动槽位新建一张指向该目录的卡片并聚焦（工具卡挡在前面时的兜底）。
    func openFolderCard(focusing path: String) {
        let slot = activePaneSlot
        guard let store = tabsStore(slot: slot) else { return }
        newTab(slot: slot, path: path)
        guard store.tabs.indices.contains(store.activeIndex) else { return }
        applyCardFocus(cardID: store.tabs[store.activeIndex].id)
        refreshPillRail()
    }

    // MARK: 标签操作

    /// 新建标签：默认沿用当前路径（与访达「新建标签页」后仍是同一目录的直觉一致）
    @discardableResult
    func newTab(in side: PaneSide, path: String? = nil) -> Bool {
        newTab(slot: slot(for: side), path: path)
    }

    private func sessionForNewTab(slot: Int, store: PaneTabsStore) -> PaneState {
        // 同一标签库可能同时显示 A 与 C。只从当前卡实际绑定的容器保存会话。
        var state = store.active.state
        if store.active.isFileTab {
            let source = deckTakeoverApplied ? containerSlot(forCardID: store.active.id) : slot
            if let source, !deckTakeoverApplied || boundTabID(slot: source) == store.active.id {
                state = viewModel(slot: source).captureSession()
                store.updateActiveState(state)
            }
        }
        return state
    }

    /// N03：槽位版新建标签（第三栏也走同一条收口路径）。
    @discardableResult
    func newTab(slot: Int, path: String? = nil) -> Bool {
        guard let path, !path.isEmpty else { return appendStartCard(slot: slot) }
        guard let store = tabsStore(slot: slot) else { return false }
        var state = sessionForNewTab(slot: slot, store: store)
        // B3 SF-4：从智能文件夹结果页「在新标签页中打开」真实目录时，
        // 新标签必须离开虚拟源，否则标题/加载仍指向智能文件夹。
        state.smartFolder = nil
        state.path = path
        state.history = [path]
        state.historyIndex = 0
        state.files = []
        state.selectedFiles = []
        state.searchQuery = ""
        state.tagFilter = nil
        store.add(PaneTabSession(state: state))
        if deckTakeoverApplied && slot == activePaneSlot && !isStageCommitBatching {
            applyCardFocus(cardID: store.active.id)
        } else {
            loadActiveTab(slot: slot)
        }
        return true
    }


    // MARK: - Q03 搜索卡片（`.search`）

    /// 打开或聚焦独立搜索卡片。
    ///
    /// 单例语义：窗口内最多一张。已存在时不新建，而是把查询词与范围换成这次的值，
    /// 再把那张卡滑到焦点 —— 用户连按两次 ⌘⇧F 只会回到同一张卡，不会堆出两排结果。
    @discardableResult
    func openSearchCard(query: String, scopePath: String?, tagFilter: Tag? = nil) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedScope = searchScope(for: scopePath)
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let index = store.tabs.firstIndex(where: { $0.content.isSearch }) else { continue }
            var state = store.tabs[index].state
            if let path = resolvedScope.rootPath {
                state.smartFolder = nil
                state.path = path
                state.history = [path]
                state.historyIndex = 0
                state.files = []
                state.selectedFiles = []
            }
            state.searchQuery = trimmed
            state.tagFilter = tagFilter
            store.replaceContent(at: index,
                                 with: .search(query: trimmed, scopePath: resolvedScope.rootPath),
                                 state: state)
            activePaneSlot = slot
            selectTab(slot: slot, index: index)
            syncDeckCards()
            applyDeckTakeover()
            refreshPillRail()
            return true
        }

        let slot = activePaneSlot
        guard let store = tabsStore(slot: slot) else { return false }
        if store.active.isFileTab {
            store.updateActiveState(viewModel(slot: slot).captureSession())
        }
        var state = viewModel(slot: slot).captureSession()
        state.smartFolder = nil
        state.tagFilter = tagFilter
        state.searchQuery = trimmed
        if let path = resolvedScope.rootPath {
            state.path = path
            state.history = [path]
            state.historyIndex = 0
            state.files = []
            state.selectedFiles = []
        }
        var session = PaneTabSession(state: state)
        session.content = .search(query: trimmed, scopePath: resolvedScope.rootPath)
        store.add(session)
        loadActiveTab(slot: slot)
        syncDeckCards()
        applyDeckTakeover()
        refreshPillRail()
        return true
    }

    /// 把 `scopePath` 还原成搜索卡的初始范围。
    func searchScope(for scopePath: String?) -> FFSearchCardScope {
        guard let scopePath, !scopePath.isEmpty else { return .allDisks }
        return .folder(path: scopePath, label: Self.scopeLabel(for: scopePath))
    }

    /// 范围菜单的选项：全盘 + 当前窗口所有已打开目录卡的具名项。
    ///
    /// 具名项按卡片流顺序生成（左栏 / 右栏 / 第三栏），所以用户看到的顺序
    /// 与他眼睛看到的卡片顺序一致 —— 菜单里突然按路径字母序排会让人找不到。
    func searchScopeOptions() -> [FFSearchCardScope] {
        var options: [FFSearchCardScope] = [.allDisks]
        var seen = Set<String>()
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            for tab in store.tabs where tab.isFileTab {
                let path = tab.state.path
                guard !path.isEmpty, !seen.contains(path) else { continue }
                seen.insert(path)
                let sideName = Self.slotLabel(for: slot)
                let label = "\(FFVolumeDisplayName.displayName(forPath: path))（\(sideName)）"
                options.append(.folder(path: path, label: label))
            }
        }
        return options
    }

    /// 槽位的中文名（范围菜单里的「（左栏）」这类后缀）。
    private static func slotLabel(for slot: Int) -> String {
        switch slot {
        case 0: return "左栏"
        case 1: return "右栏"
        default: return "第三栏"
        }
    }

    /// 路径 → 菜单里那一项的标签（`docs / ssot` 这种相对根的最后两级，避免长路径把菜单撑爆）。
    static func scopeLabel(for path: String) -> String {
        let name = FFVolumeDisplayName.displayName(forPath: path)
        let parent = (path as NSString).deletingLastPathComponent
        guard parent != "/", !parent.isEmpty, parent != path else { return name }
        let parentName = (parent as NSString).lastPathComponent
        guard !parentName.isEmpty else { return name }
        return "\(parentName) / \(name)"
    }

    /// 搜索卡里双击/回车一条结果：目录就进去，文件就在其所在目录里选中它。
    func openSearchResult(_ item: FFSearchItem) {
        // B18（Plan 08 · M4 · P0 事故）：双击搜索结果**必须真的切到／新开一张目录卡**。
        //
        // 旧实现只往底层隐藏的 `PaneViewModel` 调 navigate —— 焦点本身还是那张 `.search`
        // 卡时，屏幕上什么都不变（用户点两下毫无反应，真机 a8798f4a 铁证）。
        // 而且它写的是「活动槽位的 VM」，同侧双卡时可能改到另一张卡的会话上。
        let targetDirectory = item.isDirectory ? item.path : item.parentDirectory
        let selection = item.isDirectory ? nil : item.path
        locateSearchResult(in: targetDirectory, selecting: selection)
    }

    func locateSearchResult(in targetDirectory: String, selecting selection: String?) {
        // ① 已有目录卡停在这个目录 → 直接聚焦它（同侧/另一侧、可见/不可见都算）。
        if focusFolderCard(path: targetDirectory) {
            let slot = activePaneSlot
            if let selection {
                viewModel(slot: slot).selectByPath(selection)
            }
            syncSidebarFocus()
            return
        }
        // ② 焦点卡本身就是目录卡（只是路径不同）→ 就地导航它，不额外开卡。
        if isCardDeckTakeoverOn,
           focusedCardContent()?.isFiles == true,
           let cardID = boundTabID(slot: activePaneSlot),
           let containerSlot = containerSlot(forCardID: cardID) {
            viewModel(slot: containerSlot).navigate(to: targetDirectory, selecting: selection)
            refreshAllTitleHeaders()
            refreshPillRail()
            syncSidebarFocus()
            return
        }
        // ③ 兜底：在活动槽位新开一张目录卡并聚焦。
        openFolderCard(focusing: targetDirectory)
        if let selection {
            viewModel(slot: activePaneSlot).selectByPath(selection)
        }
    }

    /// 搜索卡范围菜单里的「选择任意目录…」。
    func pickSearchScopeFolder(for model: FFSearchCardModel) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "作为搜索范围"
        panel.message = "选一个目录，只在这个目录里搜索"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let label = "\(FFVolumeDisplayName.displayName(forPath: url.path))（自选）"
        model.setScope(.folder(path: url.path, label: label))
    }

    // MARK: - Q02 起始页（`.newCard`）

    /// 打开一张新的起始页卡片。
    ///
    /// Wave 3 · W3-3.1（SSOT 顶栏终稿）：**取消 `.newCard` 单例限制**。
    ///
    /// 旧实现先在三栏里找已有的 `.newCard` 并滑过去 —— 连按 `+` / ⌘T 永远只有一张
    /// 起始页。用户想并排开两个「新建卡」（一个建文件夹、一个建文件）时做不到，
    /// 而且那张卡在被别的东西占住时还会被强制拽到前台（打断当前工作）。
    ///
    /// 现在每次都在**尾部追加**一张新卡；临时卡片（如独立触发的预览卡）另走
    /// `insertTransientCardAfterFocus()`，插在 `focusIndex + 1`。
    @discardableResult
    func openOrFocusNewCard() -> Bool {
        appendStartCard(slot: activePaneSlot)
    }

    private func appendStartCard(slot: Int) -> Bool {
        guard let store = tabsStore(slot: slot) else { return false }
        // 保存来源目录本身，起始卡不持有它的路径、文件、筛选、历史或视图配置。
        _ = sessionForNewTab(slot: slot, store: store)
        let session = PaneTabSession.startCard()
        stageCommitBatchingDepth += 1
        store.add(session)
        if !deckTakeoverApplied { loadActiveTab(slot: slot) }
        stageCommitBatchingDepth -= 1
        pendingNewCardFocusIDs.append(session.id)
        // 02 终局：不再在 loadActiveTab 之后再手写一轮同步级联；
        // 统一由单帧合批器按 deckCards → deckTakeover → pillRail 提交一次。
        scheduleStageCommit([.deckCards, .deckTakeover, .newCardFocus, .pillRail])
        return true
    }

    /// Wave 3 · W3-3.1：把一张**临时卡片**插到焦点卡之后（`focusIndex + 1`）。
    ///
    /// 与 `openOrFocusNewCard` 的区别只在落点：
    ///   · 新建卡（用户主动点 `+`）追加在**尾部** —— 它是要长期留着的；
    ///   · 临时卡（如独立触发的预览卡）插在**焦点之后** —— 用户刚看完的东西
    ///     应该紧挨着当前工作卡，而不是被扔到十几张卡的最后面。
    ///
    /// - Parameter content: 临时卡的标签内容类型。
    /// - Returns: 新卡片的 id（插入失败返回 nil）。
    @discardableResult
    func insertTransientCardAfterFocus(content: FFTabContent) -> UUID? {
        let slot = activePaneSlot
        guard let store = tabsStore(slot: slot) else { return nil }
        // 沿用当前目录状态，保证临时卡关掉后能退回一个合法目录（不留空 path 僵尸）。
        var state = viewModel(slot: slot).captureSession()
        state.smartFolder = nil
        state.searchQuery = ""
        state.tagFilter = nil
        var session = PaneTabSession(state: state)
        session.content = content
        // 落点：焦点标签下标 + 1；焦点不在本槽时退回尾部。
        let focusIndex = store.tabs.firstIndex(where: { $0.id == store.active.id })
        let insertAt = min((focusIndex ?? store.tabs.count - 1) + 1, store.tabs.count)
        store.insert(session, at: insertAt)
        loadActiveTab(slot: slot)
        syncDeckCards()
        applyDeckTakeover()
        refreshPillRail()
        return session.id
    }

    /// 起始页选定了目录 → 整张卡就地变成目录卡（不新增卡片）。
    func replaceNewCard(cardID: UUID, withFolderURL url: URL) {
        guard let located = locateCardSlot(cardID) else { return }
        var state = tabsStore(slot: located.slot)?.tabs[located.index].state ?? PaneState(path: url.path)
        state.smartFolder = nil
        state.path = url.path
        state.history = [url.path]
        state.historyIndex = 0
        state.files = []
        state.selectedFiles = []
        state.searchQuery = ""
        state.tagFilter = nil
        FFRecentFolders.record(url.path)
        replaceNewCard(at: located, content: .files, state: state)
    }

    /// 起始页选定了工具 → 整张卡就地变成工具卡。
    func replaceNewCard(cardID: UUID, withTool tool: FFToolTabID) {
        guard let located = locateCardSlot(cardID) else { return }
        var state = viewModel(slot: located.slot).captureSession()
        state.searchQuery = ""
        state.tagFilter = nil
        replaceNewCard(at: located, content: .tool(tool), state: state)
    }

    private func replaceNewCard(at located: (slot: Int, index: Int),
                               content: FFTabContent,
                               state: PaneState) {
        guard let store = tabsStore(slot: located.slot),
              store.tabs.indices.contains(located.index) else { return }
        let cardID = store.tabs[located.index].id
        guard store.replaceContent(at: located.index, with: content, state: state) else { return }
        // U1：就地转换后把该标签设为活动标签并刷新唯一焦点入口，避免转换后的卡
        // 仍在后台、焦点漂回旧卡；id 保持原标签 id，卡片轨道身份不漂移。
        _ = store.select(located.index)
        if isSinglePaneMode && located.slot != activePaneSlot {
            isSinglePaneMode = false
            Defaults[.singlePaneMode] = false
            applyPaneMode()
        }
        activePaneSlot = located.slot
        stageCommitBatchingDepth += 1
        // 接管时由舞台按新卡的实际位置恢复目录，不能向标签库所在的左栏写入。
        if !deckTakeoverApplied { loadActiveTab(slot: located.slot) }
        stageCommitBatchingDepth -= 1
        snapshotCaptureGate.markDirty(cardID)
        scheduleStageCommit([.deckCards, .deckTakeover, .pillRail])
        refreshFocusChromeAfterBatch(cardID: cardID, side: side(forSlot: located.slot))
    }

    // MARK: - 起始页回调（视图只表达「选了什么」，一切改状态都回到这里）

    /// 起始页选中一个目录。
    func openNewCardTarget(folderURL url: URL, cardID: UUID? = nil) {
        guard let located = locatedNewCard(preferredID: cardID) else {
            guard cardID == nil else { return }
            // 起始页已被关掉（或从别处触发）：退回普通新建标签语义。
            newTab(slot: activePaneSlot, path: url.path)
            FFRecentFolders.record(url.path)
            syncDeckCards()
            applyDeckTakeover()
            refreshPillRail()
            return
        }
        replaceNewCard(cardID: located.id, withFolderURL: url)
    }

    /// 起始页输入的不是目录路径 → 升格成独立搜索卡片。
    ///
    /// Q03：起始页这张卡就地变成 `.search`（范围默认全盘），不再退化成
    /// 「主目录 + 含子目录」的目录卡 —— 后者会把用户困在一个目录里，
    /// 而他要找的东西可能根本不在这儿。
    func openNewCardTarget(searchQuery: String, cardID: UUID? = nil) {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let located = locatedNewCard(preferredID: cardID) else {
            guard cardID == nil else { return }
            openSearchCard(query: query, scopePath: nil)
            return
        }
        var state = viewModel(slot: located.slot).captureSession()
        state.smartFolder = nil
        state.tagFilter = nil
        state.searchQuery = query
        // U1：搜索升格同样走唯一的 replaceNewCard 收口（选中 + 焦点一致）。
        replaceNewCard(at: (located.slot, located.index),
                       content: .search(query: query, scopePath: nil),
                       state: state)
    }

    /// 起始页选中一个工具卡。
    func openNewCardTarget(tool: FFToolTabID, cardID: UUID? = nil) {
        guard let located = locatedNewCard(preferredID: cardID) else {
            guard cardID == nil else { return }
            _ = openToolTab(tool)
            return
        }
        replaceNewCard(cardID: located.id, withTool: tool)
    }

    /// 当前要转换的起始页标签（返回它所在的槽位、下标与标签 id）。
    /// U1 的严格优先级：
    /// 1. 调用方持有的起始页 cardID 若仍是 `.newCard`，直接命中该卡；
    /// 2. 否则优先当前活动面板的当前激活标签（它若是 `.newCard`）；
    /// 3. 最后才兜底遍历全部槽位取第一张 `.newCard`（兼容无 cardID 的旧调用）。
    private func locatedNewCard(preferredID: UUID? = nil) -> (slot: Int, index: Int, id: UUID)? {
        if let preferredID,
           let hit = locateCardSlot(preferredID),
           let store = tabsStore(slot: hit.slot),
           store.tabs.indices.contains(hit.index),
           store.tabs[hit.index].id == preferredID,
           store.tabs[hit.index].content.isNewCard {
            return (hit.slot, hit.index, preferredID)
        }
        if preferredID != nil { return nil }
        if let store = tabsStore(slot: activePaneSlot) {
            let index = store.activeIndex
            if store.tabs.indices.contains(index), store.tabs[index].content.isNewCard {
                return (activePaneSlot, index, store.tabs[index].id)
            }
        }
        for slot in 0..<4 {
            guard let store = tabsStore(slot: slot) else { continue }
            if let index = store.tabs.firstIndex(where: { $0.content.isNewCard }) {
                return (slot, index, store.tabs[index].id)
            }
        }
        return nil
    }

    func selectTab(side: PaneSide, index: Int) {
        selectTab(slot: slot(for: side), index: index)
    }

    /// N03：槽位版（第三栏也走同一条收口路径）。
    func selectTab(slot: Int, index: Int) {
        guard let store = tabsStore(slot: slot), store.select(index) else { return }
        loadActiveTab(slot: slot)
    }

    func closeTab(side: PaneSide, index: Int) {
        closeTab(slot: slot(for: side), index: index)
    }

    /// Wave 3 · W3-3.1：测试钩子 —— 拦截「关闭最后一张卡 → 退出窗口」。
    ///
    /// 单测里会真的走到「关掉最后一张」，若不放行就会触发 `performClose`
    /// 把 xctest 宿主窗口关掉，后续用例全在一个没有窗口的控制器上跑（静默假绿）。
    /// 生产代码恒为 `false`，只有测试会置位。
    nonisolated(unsafe) static var suppressExitConfirmationForTesting = false

    /// N03：槽位版关闭标签（第三栏也走同一条收口路径）。
    func previewEditor(for cardID: UUID) -> FFTextEditorCardView? {
        guard let tab = tabSession(for: cardID), tab.content.isPreview else { return nil }
        if let page = Self.previewPages[cardID] { return page.editorCard }
        // 旧单页宿主只允许匹配本标签的文件，不能借用别张卡的编辑器。
        let shared = FFPreviewToolPage.shared
        return shared.currentPath == tab.state.path ? shared.editorCard : nil
    }

    func closeTab(slot: Int, index: Int) {
        guard let store = tabsStore(slot: slot), store.tabs.indices.contains(index) else { return }
        let tab = store.tabs[index]
        if tab.content.isPreview, let editor = previewEditor(for: tab.id), editor.hasUnsavedChanges {
            // 后台卡可能不在视口内，确认框要在窗口中可见。弹窗期间允许卡片重排。
            let id = tab.id
            editor.confirmCloseIfNeeded(scope: .window) { [weak self, weak editor] in
                guard let self, let editor, self.previewEditor(for: id) === editor,
                      let location = self.locateCardSlot(id) else { return }
                self.finishClosingTab(slot: location.slot, index: location.index)
            }
            return
        }
        finishClosingTab(slot: slot, index: index)
    }

    private func finishClosingTab(slot: Int, index: Int) {
        guard let store = tabsStore(slot: slot), store.tabs.indices.contains(index) else { return }
        let tab = store.tabs[index]
        defer {
            if tab.content.isPreview, tabSession(for: tab.id) == nil {
                Self.releasePreviewPage(for: tab.id)
                if FFPreviewToolPage.shared.currentPath == tab.state.path {
                    FFPreviewToolPage.shared.closeAndDetach()
                }
            }
        }
        if tab.content.isPreview, closePreviewCardAndRestore(cardID: tab.id) { return }
        // 02-A 4A：多栏单槽的最后一张不等于全轨最后一张；跨槽统计后只做同槽/单栏收拢。
        if totalLiveCardCount <= 1 {
            requestExitAfterClosingLastCard()
            return
        }
        if store.count <= 1 {
            // 真正从标签库移除本槽这唯一一张；只补明确的空占位，绝不保留被关卡片。
            rememberClosedCard(store.tabs[index].id)
            guard store.close(at: index) else { return }
            store.resetToPlaceholder(placeholderSession())
            if targetColumns > 1 {
                targetColumns = 1
            }
            if isSinglePaneMode {
                isSinglePaneMode = false
                Defaults[.singlePaneMode] = false
            }
            guard let survivor = firstSurvivingTab(excludingSlot: slot) else { return }
            // 先切焦点到真正存活的另一槽，再刷新同步；旧空槽占位不会进入卡片/药丸列表。
            selectTab(slot: survivor.slot, index: survivor.index)
            activePaneSlot = survivor.slot
            applyCardFocus(cardID: survivor.tab.id)
            relayoutCardDeck()
            refreshPillRail()
            syncSettingsPageAttachment()
            syncTagManagerPageAttachment()
            syncDuplicateScanPageAttachment()
            syncTaskCenterPageAttachment()
            syncPreviewPageAttachment()
            syncWelcomePageAttachment()
            return
        }
        // Plan 10C-R2 · 2.5：⌘⇧T 撤销关闭 —— 必须在 `close()` **之前**把 id 记进最近栈，
        // 因为 `tabSession(for:)` 在关闭后查不到会话，路径 / 工具 id 会当场丢失。
        // 这一处覆盖药丸关闭、标签条关闭、总览关闭三条入口（后两者都已转到本方法）。
        if store.tabs.indices.contains(index) {
            rememberClosedCard(store.tabs[index].id)
        }
        guard store.close(at: index) else { return }
        if isSinglePaneMode && totalLiveCardCount > 1,
           let survivor = firstSurvivingTab(excludingSlot: slot) {
            if store.count == 0 {
                isSinglePaneMode = false
                Defaults[.singlePaneMode] = false
            }
            applyCardFocus(cardID: survivor.tab.id)
        }
        loadActiveTab(slot: slot)
        syncSettingsPageAttachment()
        syncTagManagerPageAttachment()
        syncDuplicateScanPageAttachment()
        syncTaskCenterPageAttachment()
        syncPreviewPageAttachment()
        syncWelcomePageAttachment()
    }

    /// 关闭路径的统一出口：先问测试拦截，再由液态玻璃确认弹窗决定是否退出。
    private func requestExitAfterClosingLastCard() {
        if Self.suppressExitConfirmationForTesting {
            FFDebug.log("[TABS] 测试钩子拦截了「关闭最后一张卡 → 退出」")
            return
        }
        FFGlassDialogHost.presentConfirm(
            title: "关闭最后一张卡片并退出 FlowFinder？",
            message: "这是当前窗口的最后一张卡片。确认关闭后将退出 FlowFinder。",
            confirmTitle: "关闭并退出",
            isDestructive: true,
            scope: .window
        ) { confirmed in
            if confirmed { NSApp.terminate(nil) }
        }
    }

    /// 关闭一张药丸/标签后优先落到原槽的相邻标签，否则落到全轨任一存活标签。
    private func firstSurvivingTab(excludingSlot slot: Int) -> (slot: Int, index: Int, tab: PaneTabSession)? {
        for order in [slot, 0, 1, 2] where order < 3 {
            guard let candidate = tabsStore(slot: order) else { continue }
            if let pair = candidate.tabs.enumerated().first(where: { !$0.element.isPlaceholder }) {
                return (order, pair.offset, pair.element)
            }
        }
        return nil
    }

    func moveTab(side: PaneSide, from: Int, to: Int) {
        moveTab(slot: slot(for: side), from: from, to: to)
    }

    /// N03：槽位版标签换位。
    func moveTab(slot: Int, from: Int, to: Int) {
        guard let store = tabsStore(slot: slot), store.move(from: from, to: to) else { return }
        refreshTabStrip(slot: slot)
    }


    // MARK: - D04 独立窗拖回并入

    /// 接收一个从独立窗并入的会话（D04）。
    ///
    /// 落点语义与 `FFDeckLayoutMath.redock` 一致：并入的卡占据「首个非锁定可见槽位」。
    /// 实现上落到标签集合里紧邻活动标签的位置 —— 卡片轨道是按标签顺序重建的，
    /// 锁定卡恒在轨道首位，所以它一定纹丝不动；被顶开的卡自然退到后面。
    func adoptDetachedSession(_ session: PaneTabSession, at index: Int? = nil) {
        // 单栏窗并入双栏窗：先补成双栏，否则并进来的会话没有第二块面板可落。
        if isSinglePaneMode {
            isSinglePaneMode = false
            Defaults[.singlePaneMode] = false
            applyPaneMode()
        }
        let side = activePane
        guard let store = tabsStore(for: side) else { return }
        let target = index.map { min(max($0, 0), store.count) }
            ?? min(store.activeIndex + 1, store.count)
        store.insert(session, at: target)
        selectTab(side: side, index: target)
        relayoutCardDeck()
        refreshPillRail()
    }

    /// 02 终极返工：按 cardID 精确摘出跨窗被拖标签，仅移除该卡并保持其余卡存活。
    /// 返回被迁移的会话与源窗口剩余真实卡数（0 表示源窗口应延迟关闭）。
    @discardableResult
    func detachSession(withID id: UUID) -> (session: PaneTabSession, remaining: Int)? {
        for slot in 0..<4 {
            guard let store = tabsStore(slot: slot),
                  let idx = store.tabs.firstIndex(where: { $0.id == id && !$0.isPlaceholder }) else { continue }
            let session = store.tabs[idx]
            store.remove(sessionID: id)
            let remainingHere = store.tabs.filter { !$0.isPlaceholder }.count
            let otherReal = (0..<4).reduce(0) { sum, s in
                guard s != slot, let other = tabsStore(slot: s) else { return sum }
                return sum + other.tabs.filter { !$0.isPlaceholder }.count
            }
            if remainingHere == 0 {
                store.resetToPlaceholder(placeholderSession())
            } else {
                // 删除活动卡后 activeIndex 已指向相邻真卡，加载该卡并刷新焦点。
                loadActiveTab(slot: slot)
            }
            refreshTabStrip(slot: slot)
            relayoutCardDeck()
            refreshPillRail()
            let remaining = (0..<4).reduce(0) { sum, s in
                guard let st = tabsStore(slot: s) else { return sum }
                return sum + st.tabs.filter { !$0.isPlaceholder }.count
            }
            return (session, remaining)
        }
        return nil
    }

    /// 接收一个标签（拖到本面板的标签条上）。
    ///
    /// 2026-10-20 #1：跨面板的标签拖放已退役（拖标签现在＝搬整块面板），
    /// 这里只保留「插入到指定位置」这一条路径。
    func receiveTab(side: PaneSide, session: PaneTabSession, at index: Int) {
        guard let store = tabsStore(for: side) else { return }
        store.insert(session, at: index)
        loadActiveTab(side: side)
    }

    // MARK: - 标签拖放（2026-10-20 #4 重做）
    //
    // 语义：**拖的对象是标签**（不是整块面板），落点决定标签去哪。
    //
    //   落在标签条          → 并入那个面板（末尾或指定位置）
    //   落在操作区（单栏）  → 拆出第二块面板（窗口自动加宽）
    //   落在操作区（双栏）  → 并入那一侧面板
    //   落在窗口外          → 独立成新窗口
    //   源面板被搬空        → 源窗口自动关闭
    //
    // 跨窗口由 `FFPaneDragController` 按屏幕坐标遍历已注册窗口判定落点，
    // 目标窗口负责最后的落地动作。

    /// 占位标签会话（带占位标记，用于判断面板是否被搬空）
    func placeholderSession() -> PaneTabSession {
        var session = PaneTabSession(state: placeholderState())
        session.isPlaceholder = true
        return session
    }

    /// 从源面板摘走一个标签，返回被摘走的会话
    @discardableResult
    func takeTabOut(side: PaneSide, index: Int) -> PaneTabSession? {
        takeTabOut(slot: slot(for: side), index: index)
    }

    /// Wave 3 · W3-3.1：某个槽位被摘空后补一张干净的占位标签。
    ///
    /// 为什么需要：`takeTabOut` 现在允许把最后一张也真摘走（拆窗语义），
    /// 而槽位在 UI 上仍然在（分栏/卡片流要有个东西占着），所以必须补一个**空白**标签。
    /// 补的不是被摘走那张的副本 —— 那会让「拆出去」看起来像「复制了一份」。
    private func ensureSlotHasPlaceholder(slot: Int) {
        guard let store = tabsStore(slot: slot), store.tabs.isEmpty else { return }
        store.resetToPlaceholder(placeholderSession())
        loadActiveTab(slot: slot)
    }

    /// N03：槽位版摘标签（第三栏的标签必须从自己的 store 摘，不能落到右栏）。
    @discardableResult
    func takeTabOut(slot: Int, index: Int) -> PaneTabSession? {
        guard let store = tabsStore(slot: slot), store.tabs.indices.contains(index) else { return nil }
        let session = store.tabs[index]
        // Wave 3 · W3-3.1：**取消「至少保留 1 张」的硬拦截**，与 `canClose` 口径统一。
        //
        // 旧实现在这里分叉：只剩 1 张时 `resetToPlaceholder`（保留一张空占位），
        // 多于 1 张才真关。于是「把最后一张卡拆成独立窗」会留下一张与拆出内容
        // 重复的空占位卡 —— 用户看到的是「拆出去了，原位置还站着一张同名卡」。
        //
        // 现在一律真摘：摘空后由下面的 `ensureSlotHasPlaceholder` 统一补占位
        // （只在真的空了才补，且补出来的是明确的「新标签页」而不是内容副本）。
        store.close(at: index)
        ensureSlotHasPlaceholder(slot: slot)
        refreshTabStrip(slot: slot)
        return session
    }

    /// 面板是否已被搬空（只剩占位）
    func isPaneEmpty(side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side) else { return true }
        return store.tabs.allSatisfy { $0.isPlaceholder }
    }

    /// 拖动落点处理：把源面板的标签送到目标窗口的落点
    ///
    /// 2026-10-20 第五轮 C：**源面板被搬空 → 面板消失**（用户裁定）。
    ///   · 跨窗口：源窗口整个关掉（原有语义）
    ///   · 同窗口双栏：空面板折叠，窗口变单栏（此前空占位会留在原地）
    /// 注意 sourceEmpty 必须在 acceptTab **之后**计算——
    /// 同窗口拖回自己面板（重排）时，store 会先空再被填回，先算会误折叠。
    func transferTab(side: PaneSide, index: Int, to target: FFDropTarget) {
        guard let session = takeTabOut(side: side, index: index) else { return }
        target.window.acceptTab(session, into: target)
        guard isPaneEmpty(side: side) else { return }
        if target.window !== self {
            closeSelfAfterEmptyPane()
        } else if !isSinglePaneMode {
            // 同窗口双栏：折叠空面板，显示另一侧
            let revealed: PaneSide = side == .left ? .right : .left
            activePane = revealed
            // 2026-10-27 B0：收起前把空占位一侧的标签并进来（占位会被过滤，
            // 真正的标签不会随面板隐藏而丢失），并给隐藏侧补一个自动默认标签。
            mergePanesForCollapse()
            isSinglePaneMode = true
            Defaults[.singlePaneMode] = true
            applyPaneMode()
            loadActiveTab(side: revealed)
            FFDebug.log("[TABDRAG] 源面板搬空 → 面板折叠，窗口变单栏（\(revealed)）")
        }
    }

    /// 接收一个落点标签（本窗口执行落地）
    func acceptTab(_ session: PaneTabSession, into target: FFDropTarget) {
        switch target {
        case .tabStrip(_, let side, let index):
            guard let store = tabsStore(for: side) else { return }
            store.insert(session, at: index ?? store.count)
            refreshTabStrip(side: side)
            loadActiveTab(side: side)
            activatePane(side)
        case .paneContent(_, let side):
            acceptTabIntoPane(session, side: side)
        }
    }

    /// 落在操作区：单栏 → 拆出第二块面板；双栏 → 并入那一侧
    ///
    /// 2026-10-20 第五轮 C：单栏时**新面板出现在落点那一侧**（拖右出右、拖左出左），
    /// 原面板挪到另一侧——旧实现固定出在活动面板对侧，与落点语义相反。
    private func acceptTabIntoPane(_ session: PaneTabSession, side: PaneSide) {
        if isSinglePaneMode {
            let active = activePane
            let otherSide: PaneSide = side == .left ? .right : .left
            guard let activeStore = tabsStore(for: active),
                  let newStore = tabsStore(for: side),
                  tabsStore(for: otherSide) != nil else { return }

            // 必须在 newStore.replaceAll 之前读取：落点与活动面板同侧时 newStore === activeStore。
            let existingTabs = activeStore.tabs.filter { !$0.isPlaceholder }
            if existingTabs.isEmpty {
                // 目标面板本来是空的：直接填回，不拆出一个空面板。
                activeStore.replaceAll([session])
                loadActiveTab(side: active)
                return
            }

            newStore.replaceAll([session])
            tabsStore(for: otherSide)?.replaceAll(existingTabs)
            isSinglePaneMode = false
            Defaults[.singlePaneMode] = false
            activePane = side
            applyPaneMode()
            widenWindowForSecondPane(newSide: side)
            loadActiveTab(side: side)
            loadActiveTab(side: otherSide)
            return
        }

        guard let store = tabsStore(for: side) else { return }
        store.insert(session, at: store.count)
        refreshTabStrip(side: side)
        loadActiveTab(side: side)
        activatePane(side)
    }

    /// 窗口加宽到能放下第二块面板（2026-10-20 第五轮 C 重写）
    ///
    /// 旧实现的坑：单栏时 `paneSplitView.bounds.width` 是**整块操作区宽**
    /// （面板本来就占满），拿来当「新增面板宽」会把窗口加宽到 ~2000pt；
    /// 高度也可能被殃及。新实现：
    ///   目标宽 = 侧栏宽 + 操作区宽 × 2 + 卡片留白，**钳制到屏幕可视宽度**；
    ///   只改宽度与对应侧 origin，高度绝不动；向左加宽时左缘贴屏幕边保护。
    private func widenWindowForSecondPane(newSide: PaneSide) {
        guard let window, let screen = window.screen else { return }
        let sidebarWidth = sidebarView.frame.width
        let opWidth = max(FFDividerGlowMath.minPaneWidth, paneSplitView?.bounds.width ?? 0)
        let visibleW = screen.visibleFrame.width
        // 理想：侧栏 + 两倍操作区 + 两侧卡片留白
        var target = sidebarWidth + opWidth * 2 + FFActivePaneBorderView.edgeOutset * 2
        target = max(1060, min(target, visibleW))
        // 钳制后操作区可能小于理想值，交由 NSSplitView 自行分配（两侧各保最小宽）

        var frame = window.frame
        let delta = target - frame.width
        if newSide == .left {
            // 新面板在左 → 窗口向左加宽（右缘不动），左缘贴屏幕边保护
            frame.origin.x = max(screen.visibleFrame.minX, frame.origin.x - delta)
            frame.size.width = min(target, frame.maxX - frame.origin.x)
        } else {
            // 新面板在右 → 窗口向右加宽（左缘不动），右缘不超出屏幕
            let maxW = screen.visibleFrame.maxX - frame.origin.x
            frame.size.width = min(target, maxW)
        }
        guard abs(frame.width - window.frame.width) > 0.5 else { return }
        resizeWindowKeepingSidebar(frame)
    }

    /// 标签被拖出窗口 → 独立成新窗口
    ///
    /// 2026-10-20 第五轮 C：双栏窗口里搬空**一块**面板时，只折叠该面板
    /// （另一块还有标签，整窗关掉会连它一起丢）——仅当两块都空才关窗。
    func detachTabToNewWindow(side: PaneSide, index: Int, atScreenPoint point: NSPoint) {
        guard let session = takeTabOut(side: side, index: index) else { return }
        let sourceEmpty = isPaneEmpty(side: side)

        // 先注入标签、定位，再显示；避免新窗口在默认位置用默认内容闪一下。
        // 自检必须关掉：派生窗口若再跑拖拽自检，会无限递归创建窗口。
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.leftTabsStore?.replaceAll([session])
        controller.refreshTabStrip(side: .left)
        if let newWindow = controller.window {
            newWindow.setFrameOrigin(NSPoint(x: point.x - 60, y: point.y - 60))
        }
        controller.loadActiveTab(side: .left)
        (NSApp.delegate as? AppDelegate)?.registerWindowController(controller)
        controller.prepareForInitialDisplay()
        controller.showWindow(nil)
        FFLayoutDiagnostics.logTransition("拖出新窗口后", controller)
        FFLayoutDiagnostics.logNextRunLoop("拖出新窗口下一拍", controller)
        FFDebug.log("[TABDRAG] 标签拖出成独立窗口 title=\(session.title)")

        guard sourceEmpty else { return }
        // 另一块面板还有标签 → 只折叠空的那块（变单栏显示另一侧）
        let otherSide: PaneSide = side == .left ? .right : .left
        let otherHasContent = !(tabsStore(for: otherSide)?.tabs.allSatisfy { $0.isPlaceholder } ?? true)
        if otherHasContent && !isSinglePaneMode {
            activePane = otherSide
            isSinglePaneMode = true
            Defaults[.singlePaneMode] = true
            applyPaneMode()
            loadActiveTab(side: otherSide)
            FFDebug.log("[TABDRAG] 双栏中搬空一块 → 折叠该面板，窗口变单栏")
        } else {
            closeSelfAfterEmptyPane()
        }
    }

    /// 面板被搬空 → 关掉本窗口；若是最后一个窗口，补一个默认窗口
    private func closeSelfAfterEmptyPane() {
        let others = NSApp.windows.filter { $0.isVisible && $0 !== window }.count
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.close()
            FFDebug.log("[TABDRAG] 源面板已空，窗口关闭（其它窗口 \(others) 个）")
            if others == 0 {
                let fresh = MainWindowController()
                (NSApp.delegate as? AppDelegate)?.registerWindowController(fresh)
                fresh.showWindow(nil)
            }
        }
    }

    private func placeholderState() -> PaneState {
        var state = PaneState()
        state.path = NSHomeDirectory()
        state.history = [state.path]
        state.historyIndex = 0
        return state
    }

    /// 把标签快照载入面板（切换标签的唯一入口）
    /// 把标签快照载入面板（切换标签的唯一入口）
    func loadActiveTab(side: PaneSide) {
        loadActiveTab(slot: slot(for: side))
    }

    /// N03：槽位版（第三栏切标签也走同一收口）。
    func loadActiveTab(slot: Int) {
        guard let store = tabsStore(slot: slot) else { return }
        let vm = viewModel(slot: slot)
        // 工具标签不恢复文件会话，避免打开设置时触发无关目录加载。
        // Q02：起始页也走 suspend —— 它的 toolID 同样是 nil，但没有任何目录要恢复。
        if store.active.toolID == nil, !store.active.content.isNewCard, !store.active.content.isSearch {
            // restoreSession → refresh 会按重载语义重启智能文件夹查询（review I2/I5）。
            vm.restoreSession(store.active.state)
            vm.resumeSmartFolderQueryIfNeeded()
        } else {
            // review I2：切到工具标签后停止智能文件夹查询（保留虚拟源与结果）。
            vm.suspendSmartFolderQuery()
        }
        applyActiveTabContent(slot: slot)
        refreshTabStrip(slot: slot)
        // 02 终局：新建/替换卡批处理期间，舞台同步全部并入调用方最后那一次合批提交。
        if isStageCommitBatching { return }
        // 真机缺陷 H（2026-11-25）：卡片流下「切到哪张卡，舞台就滚到哪张」。
        // 此前只切 store.activeIndex，舞台窗口停在旧位置：4 张卡、1400pt 窗口只有 2 格时，
        // 用户点开右栏「插件中心」（轨道 3）后窗口还是 1...2 —— 活动卡的壳体不在可见区，
        // 操作区容器无处可挂，只能 restore 回接管期隐藏的分栏骨架，那张可见卡就只剩
        // 卡头、正文一片空白（点别的卡也不回来）。放在 loadActiveTab 而不是 selectTab，
        // 是因为新建工具标签走的是 store.add + loadActiveTab，不经过 selectTab。
        // M01A（2026-12-02 轨道逻辑治本第三步）：这一段同样严禁 relayoutCardDeck()。
        // 旧写法 cardDeck.focus(cardID:) 走 slidTrackStart「按焦点重算窗口」，
        // 会把 applyCardFocus 刚记下的槽位偏移再改一次；紧随其后的 relayoutCardDeck()
        // 又经 syncDeckCards → configure 抹一次 trackStartOverride。
        // 现在统一成与 applyCardFocus 完全相同的时序：
        // 记偏移 → syncDeckCards（configure 保窗口，仅越界夹紧）→ 按偏移摆窗 → handOff。
        if isCardDeckTakeoverOn {
            let slotOffset = cardDeck.currentFocusSlotOffset
            syncDeckCards()
            if let track = cardTrackIndex(store.active.id) {
                cardDeck.focusTrackIndex(track, slotOffset: slotOffset, notify: false)
            }
            handOffPaneContainers()
            // S10（2026-12-04，Plan 06）· 顶栏药丸必须与**这一帧的**可见卡 1:1。
            //
            // 根因（真机 12 图坐实）：loadActiveTab 里 refreshTabStrip 在**上面第 2340 行**
            // 就跑了，它内部 updateTabStripFrames → refreshPillRail 读的是 cardDeck.cards
            // 与 trackWindow 的**上一帧**状态 —— 而新工具卡（任务中心 / 搜索）要到下面
            // syncDeckCards 才进卡片流。于是「屏幕已经显示任务中心、顶栏没有它的药丸，
            // 高亮外框还框着旧卡」。activatePane 只更新底坞与视觉，不碰药丸。
            // 补在 focusTrackIndex 之后：此刻 cards / trackWindow / 焦点三者都已经新值。
            refreshPillRail()
        } else {
            refreshPillRail()
        }
    }

    /// review I2：某一侧重新可见时，仅在激活的是文件标签时重启被暂停的智能文件夹查询。
    func resumeSmartFolderQueryIfVisible(side: PaneSide) {
        guard let store = tabsStore(for: side), store.active.isFileTab else { return }
        viewModel(for: side).resumeSmartFolderQueryIfNeeded()
    }

    // MARK: - 双栏 → 单栏标签合并（2026-10-27 B0）

    /// 收起前把**将被隐藏那一侧**的标签合并进单栏中仍可见的一侧。
    ///
    /// 用户锁定规则：
    /// - 收起后可见的一般是左栏，此时就是「右栏标签并入左栏」，不关闭任何真实标签；
    /// - 结果按最近使用时间（MRU）排序；
    /// - 合并后的活动标签 = **可见（survivor）侧自己的当前标签**：
    ///   用户本来就在这一栏，不能被隐藏侧刚用过的标签顶走（右栏活动时尤其明显）；
    /// - 从未导航过的自动默认标签被丢弃，**两侧共用同一个过滤集合**。
    ///
    /// 隐藏侧随后补一个**自动默认标签**（`isAutoCreatedDefault = true`），
    /// 这就是「单→双时右栏只新建一个默认标签」的创建点：
    /// 它若再没被导航过，下一次收拢时会被同一条规则丢弃，不会越积越多。
    ///
    /// 两条收起路径共用：工具栏单/双栏切换 + `transferTab` 搬空面板后的折叠。
    func mergePanesForCollapse() {
        let visibleSide = activePane
        let hiddenSide: PaneSide = visibleSide == .left ? .right : .left
        guard let visibleStore = tabsStore(for: visibleSide),
              let hiddenStore = tabsStore(for: hiddenSide) else { return }

        // 可见侧自己的自动默认标签同样要丢：否则它会被当成真实标签保留下来，
        // 而隐藏侧又补一个新的默认标签，下次合并就在同一路径上出现两个标签。
        let unusedAutoIDs = Set((visibleStore.tabs + hiddenStore.tabs)
            .filter(\.isAutoCreatedDefault)
            .map(\.id))
        let result = FFTabMergePolicy.merge(
            survivor: visibleStore.tabs,
            survivorActive: visibleStore.activeIndex,
            incoming: hiddenStore.tabs,
            incomingActive: hiddenStore.activeIndex,
            unusedAutoIDs: unusedAutoIDs)
        visibleStore.replaceAll(result.tabs, activeIndex: result.activeIndex)

        // review I2：隐藏侧不可见 → 停止其智能文件夹查询（保留虚拟源与结果）。
        viewModel(for: hiddenSide).suspendSmartFolderQuery()
        var defaultSession = PaneTabSession(state: viewModel(for: hiddenSide).captureSession())
        defaultSession.isAutoCreatedDefault = true
        hiddenStore.replaceAll([defaultSession])

        refreshTabStrip(side: hiddenSide)
        loadActiveTab(side: visibleSide)
    }

    // MARK: 菜单

    @objc func menuNewTab(_ sender: Any?) {
        // Q02：⌘T 与  同语义 —— 打开/聚焦起始页，不再直接复制当前目录。
        openOrFocusNewCard()
    }

    @objc func menuCloseTab(_ sender: Any?) {
        // ⌘W 在辅助窗口（设置/搜索/查重）里应关闭该窗口，而不是操作主窗口标签。
        if let key = NSApp.keyWindow, key !== window {
            key.performClose(sender)
            return
        }
        let slot = activePaneSlot
        guard let store = tabsStore(slot: slot), store.canClose else { return }
        closeTab(slot: slot, index: store.activeIndex)
    }

    // MARK: PaneTabStripDelegate

    func tabStripDidRequestNewTab(_ strip: PaneTabStripView) {
        newTab(in: strip.side)
    }

    func tabStrip(_ strip: PaneTabStripView, didSelect index: Int) {
        selectTab(side: strip.side, index: index)
    }

    func tabStrip(_ strip: PaneTabStripView, didClose index: Int) {
        closeTab(side: strip.side, index: index)
    }

    /// P1-13：「更多 ⋯」菜单的弹出点（anchor 视图坐标系）。
    ///
    /// 以 `menu.update()` 后的实测宽度为准：菜单右沿与锚点（⋯ 按钮）右沿对齐、向左展开，
    /// 且右沿被夹紧在主窗口右侧 `rightInset`（默认 12pt）内边距之内，绝不伸出窗口外沿。
    /// 无窗口 / 宽度不可得时退回旧坐标（锚点左侧 x=0），保持其他弹出路径行为不变。
    static func moreMenuPopUpPoint(anchor: NSView, menu: NSMenu, rightInset: CGFloat = 12) -> NSPoint {
        menu.update()
        let menuWidth = menu.size.width
        let y = anchor.bounds.height + 2
        guard menuWidth > 0, let window = anchor.window else {
            return NSPoint(x: 0, y: y)
        }
        let anchorInWindow = anchor.convert(anchor.bounds, to: nil)
        let rightLimit = window.frame.width - rightInset
        let desiredRight = min(anchorInWindow.maxX, rightLimit)
        let originXInWindow = desiredRight - menuWidth
        let xInAnchor = anchor.convert(NSPoint(x: originXInWindow, y: anchorInWindow.minY), from: nil).x
        return NSPoint(x: xInAnchor, y: y)
    }

    /// 06-T03 & T04：向目录卡片「更多 ⋯」菜单挂载全局默认/恢复默认与已授权目录工具栏插件。
    /// 插件缺失、停用或无权限时静默跳过，绝不影响内置工具。
    static func appendDirectoryPrefsAndPlugins(
        to menu: NSMenu,
        viewModel: PaneViewModel,
        pluginHost: FFPluginHostManager = .shared
    ) {
        guard viewModel.state.smartFolder == nil, !viewModel.state.path.isEmpty else { return }

        menu.addItem(.separator())
        let applyDefaultItem = NSMenuItem(title: "应用当前视图为默认", action: nil, keyEquivalent: "")
        let applyBox = FFMenuActionBox { [weak viewModel] _ in
            viewModel?.applyCurrentViewAsGlobalDefault()
        }
        applyDefaultItem.ffRetain(applyBox)
        applyDefaultItem.target = applyBox
        applyDefaultItem.action = #selector(FFMenuActionBox.fire(_:))
        menu.addItem(applyDefaultItem)

        let resetDefaultItem = NSMenuItem(title: "恢复此目录默认视图", action: nil, keyEquivalent: "")
        let resetBox = FFMenuActionBox { [weak viewModel] _ in
            viewModel?.resetCurrentDirectoryViewToDefault()
        }
        resetDefaultItem.ffRetain(resetBox)
        resetDefaultItem.target = resetBox
        resetDefaultItem.action = #selector(FFMenuActionBox.fire(_:))
        menu.addItem(resetDefaultItem)

        let utiList = viewModel.state.selectedFiles.compactMap { entry in
            UTType(filenameExtension: entry.fileExtension)?.identifier
        }
        let context = FFSelectionContext(
            utiList: utiList,
            count: viewModel.state.selectedFiles.count,
            directoryPath: viewModel.state.path,
            singleFileName: viewModel.state.selectedFiles.count == 1 ? viewModel.state.selectedFiles.first?.name : nil
        )
        let registered = Set(pluginHost.directoryTools.map(\.pluginID))
        let toolbarPlugins = pluginHost.directoryToolbarPlugins(for: context).filter { !registered.contains($0.manifest.id) }
        if !toolbarPlugins.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "目录工具插件", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for plugin in toolbarPlugins {
                let item = NSMenuItem(title: plugin.manifest.name, action: nil, keyEquivalent: "")
                let info = "插件「\(plugin.manifest.name)」(\(plugin.manifest.id))"
                item.toolTip = info + " · 暂无可用工具"
                item.isEnabled = false
                menu.addItem(item)
            }
        }
    }

    func tabStrip(_ strip: PaneTabStripView, didMoveTabFrom from: Int, to: Int) {
        moveTab(side: strip.side, from: from, to: to)
    }

    func tabStrip(_ strip: PaneTabStripView, didReceive session: PaneTabSession, at index: Int) {
        receiveTab(side: strip.side, session: session, at: index)
    }
}

// MARK: - 拖放落点自检（仅 Debug，环境变量 FF_SELFTEST=1 时启动）
