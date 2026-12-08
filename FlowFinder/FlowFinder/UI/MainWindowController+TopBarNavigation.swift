import AppKit

// MARK: - Plan 09.2 / 09.3（2026-12-07）· 顶栏左侧「卡片场景上下文」
//
// 演进：
//   · 09.2 先把 `<` `>` 从「彻底未接线的哑按钮」接到焦点目录卡的历史栈；
//   · 09.3 把整个左簇改成**描述符驱动** —— 顶栏不再写死 `[◧][‹|›][↩]`，
//     而由控制器按当前焦点卡片算出 `FFTopBarContextDescriptor`（含 ◧ 恒显、
//     `‹|›` 是否出场、`↑ 上一级` 是否出场、扩展动作数组）。
//
// 三条规格（来自用户裁定）：
//   ① `◧` 折叠收藏夹**恒显**，不受焦点卡片类型影响；
//   ② `↩` 撤销钮从顶栏撤下（撤销仍有 ⌘Z 与「编辑」菜单，不占导航位）；
//   ③ `↑ 上一级` 只在焦点是**目录卡**时出现，到根 `/` 置灰；
//      `‹ | ›` 只在焦点卡**支持历史导航**时出现（目录卡恒真，设置卡接分类历史，
//      起始页 / 标签管理 / 查重 / 同步 / 预览这类无历史栈的卡整组隐藏）。
extension MainWindowController {

    // MARK: - 焦点卡的导航能力解析

    /// 焦点目录卡对应的容器槽位（决定 `‹ › ↑` 该驱动哪一份 `PaneViewModel`）。
    ///
    /// 返回 nil 表示「此刻焦点不是目录卡」：卡片流接管期焦点是工具 / 起始页 / 搜索 /
    /// 预览这类卡时即为 nil，调用方据此忽略（不越权去动背后隐藏面板的历史）。
    func focusedFolderNavigationSlot() -> Int? {
        guard isCardDeckTakeoverOn else { return activePaneSlot }
        guard let focusedCardID = cardDeck.focusedCardIDForQA,
              let session = tabSession(for: focusedCardID) else {
            // 舞台刚建好、还没有渲染焦点时退回活动槽位（与旧行为等价，不留死路）。
            return activePaneSlot
        }
        guard session.isFileTab else { return nil }
        return containerSlot(forCardID: focusedCardID)
            ?? slotFor(tabID: focusedCardID)
            ?? activePaneSlot
    }

    /// 焦点卡片的种类（取渲染层真实卡片，不是 `activePaneSlot` 的标签归属）。
    func focusedCardKindForTopBar() -> FFWorkspaceCardKind? {
        guard isCardDeckTakeoverOn, let focusedCardID = cardDeck.focusedCardIDForQA else {
            // 非接管期（传统双栏）没有卡片概念，按目录卡处理。
            return .folder(url: URL(fileURLWithPath: viewModel(slot: activePaneSlot).state.path))
        }
        return cardDeck.cardView(for: focusedCardID)?.cardKindForQA
    }

    /// 焦点卡当前是否支持历史导航（决定 `‹ | ›` 出不出场）。
    ///
    /// 目前两种：目录卡（恒真，历史 = `PaneState.history`）、设置卡（分类切换历史）。
    /// 其余一律 false —— 与其硬套两枚点了会动背后面板的按钮，不如整组不出现。
    func focusedCardSupportsHistoryNavigation() -> Bool {
        switch focusedCardKindForTopBar() {
        case .folder, .none: return true
        case .settings: return true
        default: return false
        }
    }

    /// 目录是否可以继续向上（根 `/` 与智能文件夹视作不可）。
    func folderCanGoUp(_ state: PaneState) -> Bool {
        guard !state.path.isEmpty, state.smartFolder == nil else { return false }
        let parent = (state.path as NSString).deletingLastPathComponent
        return !parent.isEmpty && parent != state.path
    }

    // MARK: - 描述符

    /// 按当前焦点卡片算出顶栏左簇这一帧的完整渲染描述。
    func topBarContextDescriptor() -> FFTopBarContextDescriptor {
        var descriptor = FFTopBarContextDescriptor.sidebarOnly
        let kind = focusedCardKindForTopBar()
        switch kind {
        case .settings:
            // 设置卡：有分类历史栈 → 出 `‹ | ›`，但工具卡没有「父级」→ 不出 `↑`。
            descriptor.showsNavigation = focusedCardSupportsHistoryNavigation()
            descriptor.canGoBack = FFSettingsNavigationState.shared.canGoBack
            descriptor.canGoForward = FFSettingsNavigationState.shared.canGoForward
        case .folder, .none:
            descriptor.showsNavigation = focusedCardSupportsHistoryNavigation()
            if let slot = focusedFolderNavigationSlot() {
                let state = viewModel(slot: slot).state
                descriptor.canGoBack = state.historyIndex > 0
                descriptor.canGoForward = state.historyIndex < state.history.count - 1
                descriptor.showsGoUp = true
                descriptor.canGoUp = folderCanGoUp(state)
            } else {
                // 接管期却没有可解析的目录槽位：能力上仍是目录卡（占位），两枚都灰。
                descriptor.showsGoUp = true
            }
        default:
            // 起始页 / 标签管理 / 查重 / 同步 / 预览 / 欢迎 / 文本编辑：无历史栈 →
            // 整组导航与「上一级」都不出场，只剩 ◧。
            break
        }
        return descriptor
    }

    // MARK: - `‹` / `›` / `↑`

    /// 顶栏后退：与 ⌘[ 同一条 `PaneViewModel.goBack()` 链路，目标是焦点卡。
    /// 返回是否真的退了一步（不可退 / 焦点卡无历史栈时为 false）。
    @discardableResult
    func topBarGoBack() -> Bool {
        if case .settings? = focusedCardKindForTopBar() {
            let moved = FFSettingsNavigationState.shared.goBack()
            refreshTopBarNavigationAvailability(force: true)
            return moved
        }
        guard let slot = focusedFolderNavigationSlot() else {
            FFDebug.log("[TOPBAR-NAV] 焦点卡不支持历史导航 → 忽略后退")
            return false
        }
        let moved = viewModel(slot: slot).goBack()
        // 无论成没成都要刷一次状态：不可退时按钮本就该是灰的，这里补的是「刚退完变灰」。
        refreshTopBarNavigationAvailability(force: moved)
        return moved
    }

    /// 顶栏前进（同上）。
    @discardableResult
    func topBarGoForward() -> Bool {
        if case .settings? = focusedCardKindForTopBar() {
            let moved = FFSettingsNavigationState.shared.goForward()
            refreshTopBarNavigationAvailability(force: true)
            return moved
        }
        guard let slot = focusedFolderNavigationSlot() else {
            FFDebug.log("[TOPBAR-NAV] 焦点卡不支持历史导航 → 忽略前进")
            return false
        }
        let moved = viewModel(slot: slot).goForward()
        refreshTopBarNavigationAvailability(force: moved)
        return moved
    }

    /// 顶栏「上一级」：与菜单 ⌘↑（`menuGoUp`）同源，但目标是**焦点目录卡**。
    /// 根目录 / 智能文件夹 / 非目录卡一律返回 false。
    @discardableResult
    func topBarGoUp() -> Bool {
        guard let slot = focusedFolderNavigationSlot() else {
            FFDebug.log("[TOPBAR-NAV] 焦点卡不是目录卡 → 忽略上一级")
            return false
        }
        let vm = viewModel(slot: slot)
        guard folderCanGoUp(vm.state) else { return false }
        vm.goUp()
        refreshTopBarNavigationAvailability(force: true)
        return true
    }

    /// 卡片场景扩展动作分发（`extraActions` 里声明的 `id` → 具体行为）。
    ///
    /// 目前没有任何卡片注册额外动作，所以这里是一张空表 —— 但**出口必须已经接上**：
    /// 有了它，后续卡片类型只要在自己的描述符里追加 `FFTopBarContextAction`，
    /// 顶栏会自动出现那枚圆钮，宿主也只在这里加一个 case，两侧都不必改渲染代码。
    func handleTopBarContextAction(id: String) {
        FFDebug.log("[TOPBAR-CTX] 未注册的扩展动作 \(id)")
    }

    // MARK: - 描述符下发

    /// 把「焦点卡的导航能力 + 目录历史 + 设置分类历史」折算成左簇描述符并下发。
    ///
    /// 三个触发源都要覆盖（缺一条就会出现「退了但按钮还亮着」这类真机观感）：
    /// ① 焦点卡切换（`applyCardFocus` / 开卡 / 关卡）；
    /// ② 目录卡路径或历史栈变化（`updatePaneUI(slot:)`，`$state` 每次发射都会进）；
    /// ③ 支持历史的工具卡内部子页变化（设置卡的分类切换通知）。
    ///
    /// - Parameter force: 跳过去重缓存强制下发（刚做完一次后退/前进时必须强制，
    ///   因为「退完还能再退」时签名可能一字不变，但按钮必须已经按新状态重绘）。
    func refreshTopBarNavigationAvailability(force: Bool = false) {
        guard let bar = globalTopBar else { return }
        let descriptor = topBarContextDescriptor()
        let signature = descriptor.signature
        if !force, lastTopBarContextSignature == signature { return }
        lastTopBarContextSignature = signature
        // AppKit 侧的隐藏度量钮同步可用态（布局与既有测试钩子仍读它们）。
        bar.setNavigationAvailability(canGoBack: descriptor.canGoBack,
                                     canGoForward: descriptor.canGoForward,
                                     canGoUp: descriptor.canGoUp,
                                     // 撤销钮已不上屏，但它的 isEnabled 仍被「编辑」菜单
                                     // 的校验读着 —— 保持与真实撤销栈同步，别留一个死状态。
                                     canUndo: ffUndoManager.canUndo)
        bar.setContextDescriptor(descriptor)
    }

    /// UndoManager 入栈 / 撤销 / 重做完成 → 重算（撤销已不占顶栏位，但仍可作为
    /// 扩展动作的可用态来源，故保留这条链路）。
    @objc func handleUndoStackChanged(_ note: Notification) {
        refreshTopBarNavigationAvailability()
    }

    /// 设置卡的分类切换 / 前进后退 → 重算 `‹ | ›` 的可用态。
    @objc func handleSettingsNavigationChanged(_ note: Notification) {
        guard case .settings? = focusedCardKindForTopBar() else { return }
        refreshTopBarNavigationAvailability(force: true)
    }

    // MARK: - 测试钩子

    /// 顶栏后退 / 前进回调是否真的接线（P0 漏项的回归断言：此前两枚按钮恒为 nil）。
    var topBarNavigationWiredForTesting: Bool {
        guard let bar = globalTopBar else { return false }
        return bar.onBack != nil
            && bar.onForward != nil
            && bar.onGoUp != nil
            && bar.onContextAction != nil
    }

    /// 当前下发给顶栏的可用态（`〔‹, ›, ↑〕` 各自的 isEnabled）。
    var topBarNavigationAvailabilityForTesting: (canGoBack: Bool, canGoForward: Bool, canGoUp: Bool) {
        guard let bar = globalTopBar else { return (false, false, false) }
        return (canGoBack: bar.backButton.isEnabled,
                canGoForward: bar.forwardButton.isEnabled,
                canGoUp: bar.goUpButton.isEnabled)
    }

    /// 顶栏这一帧实际会渲染的条目序列（`◧` / `‹|›` / `↑` / 扩展动作）。
    var topBarPlannedItemsForTesting: [String] {
        globalTopBar.map {
            FFTopBarLeftClusterLayout.plannedItems(for: $0.contextDescriptorForTesting).map(\.key)
        } ?? []
    }

    /// 走顶栏按钮**真实回调**（不是直接调 viewModel），用于确认接线而非确认 goBack 本身。
    @discardableResult
    func triggerTopBarBackForTesting() -> Bool {
        guard let action = globalTopBar?.onBack else { return false }
        if case .settings? = focusedCardKindForTopBar() {
            let before = FFSettingsNavigationState.shared.historyIndex
            action()
            return FFSettingsNavigationState.shared.historyIndex < before
        }
        guard let slot = focusedFolderNavigationSlot() else { return false }
        let before = viewModel(slot: slot).state.historyIndex
        action()
        return viewModel(slot: slot).state.historyIndex < before
    }

    /// 走顶栏前进按钮真实回调（同上）。
    @discardableResult
    func triggerTopBarForwardForTesting() -> Bool {
        guard let action = globalTopBar?.onForward else { return false }
        if case .settings? = focusedCardKindForTopBar() {
            let before = FFSettingsNavigationState.shared.historyIndex
            action()
            return FFSettingsNavigationState.shared.historyIndex > before
        }
        guard let slot = focusedFolderNavigationSlot() else { return false }
        let before = viewModel(slot: slot).state.historyIndex
        action()
        return viewModel(slot: slot).state.historyIndex > before
    }

    /// 走顶栏「上一级」真实回调。
    @discardableResult
    func triggerTopBarGoUpForTesting() -> Bool {
        guard let action = globalTopBar?.onGoUp,
              let slot = focusedFolderNavigationSlot() else { return false }
        let before = viewModel(slot: slot).state.path
        action()
        return viewModel(slot: slot).state.path != before
    }
}