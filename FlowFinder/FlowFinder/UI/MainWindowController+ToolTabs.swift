import AppKit
import Defaults

/// B1：工具标签的打开/复用/落栏（设置与标签管理；其余工具页随 B5/B3 接入）。
extension MainWindowController {
    @discardableResult
    func openToolTab(_ tool: FFToolTabID) -> Bool {
        switch tool {
        case .settings:
            return openSettingsToolTab()
        case .tagManager:
            return openTagManagerToolTab()
        case .duplicateScan:
            return openDuplicateScanToolTab()
        case .taskCenter:
            return openTaskCenterToolTab()
        case .preview:
            return openPreviewToolTab()
        case .welcome:
            return openWelcomeToolTab()
        case .folderSync:
            return openFolderSyncToolTab()
        case .pluginCenter:
            return openPluginCenterToolTab()
        default:
            return false
        }
    }

    /// 工具标签的初始面板状态：**必须继承该侧当前目录**。
    ///
    /// 真缺陷 I（2026-11-26 真机）：这里此前一律用空的 `PaneState()`，
    /// `state.path` 因此是空串 `""`；而 `URL(fileURLWithPath: "")` 会退化成
    /// 进程当前工作目录（外置卷仓库根 `/` 形式），于是查重卡把 scope 解析成
    /// 「整块磁盘」，点重扫就对着 / 扫几十万文件（81.6% CPU 跑十几分钟、
    /// 界面上什么都不出现），看起来就像点了没反应。
    /// 工具标签继承当前目录后，查重 / 目录同步的 scope 才是用户眼前的那个文件夹。
    private func toolTabState(for side: PaneSide) -> PaneState {
        let current = viewModel(for: side).currentPath
        let path = current.isEmpty ? NSHomeDirectory() : current
        var state = PaneState()
        state.path = path
        state.history = [path]
        state.historyIndex = 0
        return state
    }

    private func paneContents() -> [PaneSide: [FFTabContent]] {
        [.left: leftTabsStore?.tabs.map(\.content) ?? [],
         .right: rightTabsStore?.tabs.map(\.content) ?? []]
    }

    private func openSettingsToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .settings,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .settings }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFSettingsPaneHost.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addSettingsTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            // 策略给的是「从哪一侧拆」，工具页落在另一侧。
            return addSettingsTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addSettingsTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.settings)
        store.add(session)
        FFSettingsPaneHost.shared.attach(to: host)
        // M01A（2026-12-02）：必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部要跑 syncDeckCards → configure(focusedSlot:)，而 syncDeckCards 的
        // focused 是「activePane 那一侧的活动标签」。旧顺序（load 在前、activate 在后）会让
        // 刚新建的工具卡被算成「另一侧的旧活动标签」：轨道窗口被拉回旧卡，新开的设置卡
        // 直接落在视口外，可见卡上只剩卡头（实测 [DECKMATH] active 从 4 被改回 1）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    private func leaveSinglePaneMode() {
        guard isSinglePaneMode else { return }
        isSinglePaneMode = false
        Defaults[.singlePaneMode] = false
        applyPaneMode()
    }

    // MARK: - 标签管理（B3 Task 6）

    private func openTagManagerToolTab() -> Bool {
        // 入口（设置 / 侧栏）可先设置 pendingSection；无论新建还是聚焦都先应用分段。
        FFTagManagerToolPage.shared.applyPendingSection()
        FFDebug.log("[TAGMGR] openTagManagerToolTab active=\(activePane) single=\(isSinglePaneMode) contents=\(paneContents().mapValues { $0.count })")

        let placement = FFToolTabPlacementPolicy.placement(
            tool: .tagManager,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .tagManager }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFTagManagerToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addTagManagerTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            // 策略给的是「从哪一侧拆」，工具页落在另一侧。
            return addTagManagerTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addTagManagerTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.tagManager)
        store.add(session)
        FFTagManagerToolPage.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    // MARK: - 查重（L1 第三轴批 1）

    private func openDuplicateScanToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .duplicateScan,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .duplicateScan }) else {
                return false
            }
            // R09（2026-12-07，Plan 05 收口轮·真机缺陷）：查重卡的扫描范围必须跟随
            // 「这一次要扫的目录」，而不是标签第一次建卡时那个快照。
            //
            // 现场：先看 A 目录按 ⌘⇧D（scope=A），再导航到 B 目录按 ⌘⇧D —— 走的是
            // `.existing` 复用分支，标签 `state.path` 仍是 A，卡片继续扫 A；用户手里
            // 明明站在 B 目录，点重扫（或首帧自动扫）出来的永远是 A 的结果，读作「扫错目录」。
            //
            // 卡片流接管期挂的是 SwiftUI 卡，`attach(to:)` 按设计**不消费**
            // `pendingScanPath`（那是窗口模式的预填通道，见 FFDuplicateScanToolPage:184），
            // 所以这里把预填目录转写进标签状态；scope 变了 tagID 就变，卡片会重挂并重扫。
            if isCardDeckTakeoverOn,
               let pending = FFDuplicateScanToolPage.shared.pendingScanPath,
               !pending.isEmpty,
               store.tabs.indices.contains(index),
               store.tabs[index].state.path != pending {
                var updated = store.tabs[index].state
                updated.path = pending
                updated.history = [pending]
                updated.historyIndex = 0
                store.updateState(at: index, updated)
                FFDuplicateScanToolPage.shared.pendingScanPath = nil
            }
            let alreadyActive = store.activeIndex == index
            FFDuplicateScanToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addDuplicateScanTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            return addDuplicateScanTab(in: activeSide == .left ? .right : .left)
        }
    }

    // MARK: - 目录同步（v0.8.1 Task 4.2）

    private func openFolderSyncToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .folderSync,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .folderSync }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFFolderSyncToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addFolderSyncTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            return addFolderSyncTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addFolderSyncTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.folderSync)
        store.add(session)
        FFFolderSyncToolPage.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }


    // MARK: - v0.8.1 Task 6.1 · 插件中心工具标签

    /// 与目录同步同构：已有标签就聚焦，没有就在活动面板新开一个。
    private func openPluginCenterToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .pluginCenter,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .pluginCenter }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFPluginCenterToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addPluginCenterTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            return addPluginCenterTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addPluginCenterTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.pluginCenter)
        store.add(session)
        FFPluginCenterToolPage.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    private func addDuplicateScanTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        // R09（2026-12-07，Plan 05 收口轮）：新建查重卡时优先用请求方预填的扫描目录。
        //
        // 旧实现一律继承「该侧当前目录」。用户从别的目录按 ⌘⇧D 时，scope 落在
        // 该侧面板的旧目录上，卡片扫的不是用户想扫的那个文件夹。
        // 预填值由 `menuDuplicateScan` 写入 `pendingScanPath`，这里消费掉即清空。
        var baseState = toolTabState(for: side)
        if let pending = FFDuplicateScanToolPage.shared.pendingScanPath,
           !pending.isEmpty, Self.dedupScanRoot(pending) != nil {
            baseState.path = pending
            baseState.history = [pending]
            baseState.historyIndex = 0
            FFDuplicateScanToolPage.shared.pendingScanPath = nil
        }
        var session = PaneTabSession(state: baseState)
        session.content = .tool(.duplicateScan)
        store.add(session)
        FFDuplicateScanToolPage.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    /// 标签关闭后：若所有面板都不再持有查重标签，把内容还给查重窗口。
    func syncDuplicateScanPageAttachment() {
        let hasDuplicateScan = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .duplicateScan } ?? false
        }
        if !hasDuplicateScan {
            FFDuplicateScanToolPage.shared.detach()
        }
    }

    // MARK: - 任务中心（L1 第三轴）

    private func openTaskCenterToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .taskCenter,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .taskCenter }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFTaskCenterPaneHost.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addTaskCenterTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            return addTaskCenterTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addTaskCenterTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.taskCenter)
        store.add(session)
        FFTaskCenterPaneHost.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    func syncTaskCenterPageAttachment() {
        let has = hasToolTab(.taskCenter)
        if !has { FFTaskCenterPaneHost.shared.detach() }
    }

    // MARK: - 文件预览（L1 第三轴）

    private func openPreviewToolTab() -> Bool {
        let pendingFiles = FFPreviewToolPage.shared.pendingFiles
        let pendingIndex = FFPreviewToolPage.shared.pendingIndex
        let previewTarget = pendingFiles.indices.contains(pendingIndex) ? pendingFiles[pendingIndex] : nil
        if let previewTarget, let side = sideContainingPreviewTab(for: previewTarget) {
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: {
                      $0.content.isPreview && ($0.state.path as NSString).standardizingPath
                          == (previewTarget as NSString).standardizingPath
                  }) else { return addPreviewTab(in: activePane) }
            FFPreviewToolPage.shared.attach(to: host)
            activatePane(side)
            if store.activeIndex != index { selectTab(side: side, index: index) }
            else { applyActiveTabContent(side: side) }
            return true
        }
        // 不再按 placement 拆栏/升级单栏；预览卡固定插入在当前卡片右侧。
        return addPreviewTab(in: activePane)
    }

    /// P0-3（Plan 09 · M1）：按**目标文件路径**找已存在的预览标签所在栏。
    /// 只看 `state.path`，不看 `toolID` 之外的任何东西 —— 预览卡的身份就是「它正在显示哪个文件」。
    private func sideContainingPreviewTab(for path: String) -> PaneSide? {
        let target = (path as NSString).standardizingPath
        for side in [PaneSide.left, .right] {
            guard let store = tabsStore(for: side) else { continue }
            if store.tabs.contains(where: {
                $0.content.isPreview && ($0.state.path as NSString).standardizingPath == target
            }) {
                return side
            }
        }
        return nil
    }

    /// - Parameter wasSinglePaneBeforeSplit: `.splitFromSingle` 分支在调用本方法**之前**
    ///   已经执行了 `leaveSinglePaneMode()`，此时 `isSinglePaneMode` 恒为 `false`。
    ///   若不在拆分前捕获真实值传进来，关闭预览卡时永远无法还原单栏模式（W7-1 根因 2）。
    private func addPreviewTab(in side: PaneSide,
                               wasSinglePaneBeforeSplit: Bool? = nil) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        // **W6-0A.1**：先在**改动任何状态之前**记录快照 —— 顺序很重要：
        // 一旦先 `store.add` / `applyPaneMode`，`previousTrackStart` 与 `wasSinglePane`
        // 就已经是「打开后」的值了，关闭时还原到的是错误状态。
        let sourceCardID = cardDeck.focusedCardIDForQA ?? store.tabs[store.activeIndex].id
        let previousTrackStart = cardDeck.trackWindow.trackStart
        // `.splitFromSingle` 进来时单栏已经被关掉了，必须用调用方捕获的真值。
        let wasSinglePane = wasSinglePaneBeforeSplit ?? isSinglePaneMode
        let focusIndex = trackIndexOfCard(sourceCardID) ?? (cardDeck.cards.count - 1)
        var state = toolTabState(for: side)
        // P0-3（Plan 09 · M1）：预览标签的 `state.path` 必须是**正在预览的那个文件**，
        // 不是继承来的目录。旧实现直接复用 `toolTabState`（当前目录），于是：
        // ① 卡头主标题按 `state.path` 取最后一段 → 显示的是上一个目录名（真机实测
        //    「deepseek-harness」而不是文件名）；
        // ② 预览卡按 `sameSingleton` 比对时用的是目录 URL → 同一目录下换文件不会新开卡。
        // 现在取 pendingFiles 的首项（入口已经把目标文件写进去了）。
        let pendingList = FFPreviewToolPage.shared.pendingFiles
        let pendingCursor = FFPreviewToolPage.shared.pendingIndex
        if pendingList.indices.contains(pendingCursor) {
            let pending = pendingList[pendingCursor]
            state.path = pending
            state.history = [pending]
            state.historyIndex = 0
        }
        var session = PaneTabSession(state: state)
        session.content = .tool(.preview)
        let previewCardID = session.id
        store.add(session)
        FFPreviewToolPage.shared.attach(to: host)
        if activePane != side { activePane = side }
        // 图 A（2026-12-18）：预览卡关闭要平滑回到来源卡，因此必须在**改动焦点之前**
        // 记录「源卡 + 打开前的轨道起点」。不记录的话关闭时只能停在预览卡原来的位置。
        recordPreviewOrigin(previewCardID: previewCardID,
                            sourceCardID: sourceCardID,
                            previousTrackStart: previousTrackStart,
                            wasSinglePane: wasSinglePane)
        // **W6-0A.1**：**严格插到源目录卡正后方（focusIndex + 1）**，绝不追加到轨道末尾。
        //
        // 旧实现 `store.add` + `syncDeckCards` 会把预览卡排到最右 —— 用户按空格看一张图，
        // 结果它跑到整排卡的最后面，还得横向滚过去找。设计预期是「预览紧挨着它来自的那张卡」。
        insertPreviewCardAfterSource(previewCardID, sourceCardID: sourceCardID)
        syncDeckCards()
        loadActiveTab(side: side)
        // 焦点切到预览卡（并让视口同时包含 [源卡, 预览卡]）。
        applyCardFocus(cardID: previewCardID)
        activatePane(side)
        return true
    }

    /// **W7-1（P0 · `FB-003`）**：把预览卡严格插到源目录卡**正后方**。
    ///
    /// 旧实现用 `focusIndex + 1 <= deckOrderOverride.count` 做守卫 —— `deckOrderOverride`
    /// 初始是**空数组**，`focusIndex+1`（通常 ≥1）永远大于 `count`（0），于是走 `append`，
    /// 得到 `[previewCardID]` 这么一条**只有预览卡**的表；`syncDeckCards()` 之后按
    /// `rank[id] ?? Int.max` 排序，预览卡 rank 是 0、所有目录卡是 `Int.max` ——
    /// **预览卡必然排到 index 0**，无论从左卡还是右卡按空格。
    ///
    /// 修法：先把 `deckOrderOverride` 补成「当前 `cardDeck.cards` 的完整有序基线」
    /// （保留已有相对顺序、补齐未入表卡片），再定位源卡的**真实下标** `srcIdx`，
    /// 把预览卡插到 `srcIdx + 1`。这样 `rank` 对每张卡都有定义，顺序才可控。
    func insertPreviewCardAfterSource(_ previewCardID: UUID, sourceCardID: UUID) {
        // ① 以 `cardDeck.cards` 为有序基线补全覆写表。
        var baseline = cardDeck.cards.map(\.id)
        // 保留 `deckOrderOverride` 里已存在的相对顺序（用户可能手动拖过卡），
        // 但只保留仍在轨道中的卡，且不重复。
        var merged: [UUID] = []
        for id in deckOrderOverride where baseline.contains(id) && !merged.contains(id) {
            merged.append(id)
        }
        // 未入表的卡按基线顺序补齐（插在其前一张已入表卡之后即可，这里直接按基线扫描）。
        for id in baseline where !merged.contains(id) {
            // 找到它在 baseline 里前一张已入表卡的位置，紧跟其后插入。
            guard let baseIdx = baseline.firstIndex(of: id) else { continue }
            if baseIdx == 0 {
                merged.insert(id, at: 0)
            } else if let prevID = baseline[0..<baseIdx].last(where: { merged.contains($0) }),
                      let prevIdx = merged.firstIndex(of: prevID) {
                merged.insert(id, at: prevIdx + 1)
            } else {
                merged.append(id)
            }
        }
        // ② 移除旧条目后，按源卡真实下标 +1 插入预览卡。
        deckOrderOverride = merged.filter { $0 != previewCardID }
        if let srcIdx = deckOrderOverride.firstIndex(of: sourceCardID) {
            deckOrderOverride.insert(previewCardID, at: srcIdx + 1)
        } else {
            // 源卡不在轨道里（罕见：刚被关掉）→ 退化为插到最前，但绝不重复插入。
            deckOrderOverride.insert(previewCardID, at: 0)
        }
    }

    /// 调试/测试用：预览卡是否紧邻源卡之后。
    func previewIsDirectlyAfterSource(_ previewCardID: UUID, sourceCardID: UUID) -> Bool {
        guard let p = cardDeck.cards.firstIndex(where: { $0.id == previewCardID }),
              let s = cardDeck.cards.firstIndex(where: { $0.id == sourceCardID }) else {
            return false
        }
        return p == s + 1
    }

    func syncPreviewPageAttachment() {
        let has = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .preview } ?? false
        }
        if !has { FFPreviewToolPage.shared.detach() }
    }

    // MARK: - 欢迎（L1 第三轴）

    private func openWelcomeToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .welcome,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .welcome }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFWelcomeToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addWelcomeTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            return addWelcomeTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addWelcomeTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: toolTabState(for: side))
        session.content = .tool(.welcome)
        store.add(session)
        FFWelcomeToolPage.shared.attach(to: host)
        // P0-6（2026-12-03）：与 addSettingsTab 同构 —— 必须先切 activePane 再 loadActiveTab。
        // loadActiveTab 内部的 syncDeckCards 用「activePane 那一侧的活动标签」算焦点，
        // 顺序写反会让刚开的工具卡落在视口外、顶栏药丸仍指着上一张卡（实测：正文是插件中心，
        // 药丸写「设置」）。
        if activePane != side { activePane = side }
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    func syncWelcomePageAttachment() {
        let has = hasToolTab(.welcome)
        if !has { FFWelcomeToolPage.shared.detach() }
    }

    /// 设置页与侧栏「管理标签…」共用的跨窗口入口。
    /// 先写 `pendingSection`，再在任一主窗口打开/聚焦标签管理工具标签。
    @discardableResult
    static func openTagManagerTabAcrossWindows(section: TagManagerSection) -> Bool {
        FFTagManagerToolPage.shared.pendingSection = section
        FFDebug.log("[TAGMGR] acrossWindows section=\(section) main=\(String(describing: NSApp.mainWindow?.windowController)) windows=\(NSApp.windows.count)")
        if let window = NSApp.mainWindow,
           let controller = window.windowController as? MainWindowController,
           AppCoordinator.shared.openTool(.tagManager, in: controller) {
            MainWindowController.presentWindowRespectingTestMode(window)
            FFDebug.log("[TAGMGR] opened in main window")
            return true
        }
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController,
                  AppCoordinator.shared.openTool(.tagManager, in: controller) else { continue }
            MainWindowController.presentWindowRespectingTestMode(window)
            FFDebug.log("[TAGMGR] opened in looping window")
            return true
        }
        FFDebug.log("[TAGMGR] failed to open")
        return false
    }

    /// 设置窗口入口的复用钩子：任一窗口已有设置标签时，激活标签而不是开窗。
    func activateExistingSettingsTab() -> Bool {
        let hasSettings = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .settings } ?? false
        }
        guard hasSettings else { return false }
        return AppCoordinator.shared.openTool(.settings, in: self)
    }

    static func activateExistingSettingsTabAcrossWindows() -> Bool {
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController else { continue }
            if controller.activateExistingSettingsTab() {
                MainWindowController.presentWindowRespectingTestMode(window)
                return true
            }
        }
        return false
    }

    /// 标签关闭后：若所有面板都不再持有设置标签，把设置内容还给设置窗口。
    func syncSettingsPageAttachment() {
        let hasSettings = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .settings } ?? false
        }
        if !hasSettings {
            FFSettingsPaneHost.shared.detach()
        }
    }

    /// 标签关闭后：若所有面板都不再持有标签管理标签，摘掉工具页内容。
    func syncTagManagerPageAttachment() {
        let hasTagManager = hasToolTab(.tagManager)
        if !hasTagManager {
            FFTagManagerToolPage.shared.detach()
        }
    }

    /// P01（2026-12-03）：标签是否还开在**任意**槽位（含第三栏）。
    /// 旧实现只查 left/right，第三栏里的工具标签会被误判为「已关闭」并 detach，
    /// 卡头还写着工具名、正文却空了。
    func hasToolTab(_ tool: FFToolTabID) -> Bool {
        for slot in [0, 1, 2] {
            if tabsStore(slot: slot)?.tabs.contains(where: { $0.toolID == tool }) == true {
                return true
            }
        }
        return false
    }
}
