import AppKit

final class FFOverviewSession {
    var anchors: [UUID: (path: String, offset: CGFloat)] = [:]
    var previous: FFSavedCardSet?
    var pinch: CGFloat?
    var startedOpen = false
    var controls: [(NSButton, Bool, Bool)] = []
    var chrome: [(NSView, Bool)] = []
    var exitToken = UUID()
}

extension MainWindowController {
    func routeOverviewMagnification(_ event: NSEvent) -> NSEvent? {
        let state = overviewSession
        if event.phase == .began {
            state.startedOpen = cardOverview != nil
            state.pinch = state.startedOpen ? 1 : 0
        }
        guard let previous = state.pinch else { return event }
        let value = min(1, max(0, previous - event.magnification * 3))
        state.pinch = value
        if value > 0.035 && cardOverview == nil { showCardOverview() }
        cardOverview?.setPinch(value)
        if event.phase == .ended || event.phase == .cancelled {
            let keep = event.phase == .cancelled ? state.startedOpen : value > 0.5
            state.pinch = nil
            cardOverview?.setPinch(nil)
            if !keep { hideCardOverview() }
        }
        return nil
    }
    /// 总览：把全部卡片排成网格浮层（设计系统 .expose-overlay）。
    /// 再点一次 ⊞ 收起；点任一格回到该卡（Task 1.3 前先落到对应标签/面板）。
    func toggleCardOverviewFromTopBar() {
        if cardOverview != nil {
            hideCardOverview()
            return
        }
        showCardOverview()
    }

    func showCardOverview() {
        guard cardOverview == nil, let window, let host = window.contentView else { return }
        // 顶栏搜索浮窗是独立子窗口，仅隐藏顶栏不会移除它的事件监视器。
        if globalTopBar != nil {
            collapseTopBarSearch()
            collapseTopBarAppearance()
        }
        // M8（2026-11-26）：换成 SwiftUI 总览。`LazyVGrid(.adaptive)` 天然等宽，
        // 不再出现「2 张卡排成 1093pt + 218pt」的畸形行；深浅色由系统材质自动解析，
        // 不需要像 AppKit 版那样手动 performAsCurrentDrawingAppearance 刷死值。
        //
        // N05：打开总览前先把可见活卡截成低成本缩略图（宽 ≤560px），冷卡交给后台预读
        // 真实前 5 条条目 —— 于是总览里看到的是「真的像那张卡」，而不是一排同构文字块。
        captureVisibleCardSnapshots()
        let tiles = cardOverviewSwiftUITiles()
        // P02（2026-12-03）：`FFCardOverviewSwiftUIHostingView.init` 早就声明了
        // `savedSets` 与 5 个卡组回调，但这里一直没传 → 总览里的「常用卡组」条
        // 永远拿不到数据、按钮点了没反应。这里一次性补齐（6 个参数全接线，不留 nil）。
        let overlay = FFCardOverviewSwiftUIHostingView(
            tiles: tiles, controller: self,
            aspectRatio: currentCardAspectRatio(),
            savedSets: FFSavedCardSetStore.shared.sets,
            onSelect: { [weak self] id in
                self?.hideCardOverview()
                self?.focusCard(id)
            },
            onClose: { [weak self] id in
                guard let self else { return }
                self.closeCardFromOverview(id)
                self.refreshCardOverviewIfVisible()
            },
            onBatchClose: { [weak self] ids in
                guard let self else { return }
                for id in ids {
                    self.closeCardFromOverview(id)
                }
                self.refreshCardOverviewIfVisible()
            },
            onToggleLock: { [weak self] id in
                guard let self else { return }
                self.toggleCardLock(id)
                self.refreshCardOverviewIfVisible()
            },
            onToggleLockSlot: { [weak self] id in
                guard let self else { return }
                // 三栏双锁：默认替换 1 号锁位（与药丸二级菜单默认项一致）。
                self.replaceLockedSlot(0, with: id)
                self.refreshCardOverviewIfVisible()
            },
            onReorder: { [weak self] source, target in
                guard let self, let from = self.cardTrackIndex(source),
                      let to = self.cardTrackIndex(target) else { return }
                guard from >= self.activeLockCount, to >= self.activeLockCount else { return }
                self.reorderPill(source.uuidString, to: to)
                self.refreshCardOverviewIfVisible()
            },
            // Wave 3 · W3-3.2：总览尾部虚线占位卡 → 新建一张卡片。
            // 这里**不关总览**：用户通常在总览里连着建好几张（铺成一组工作区），
            // 建完一张就把他弹出去会让「连续新建」变成「建一张 → 重开总览」的循环。
            onAddCard: { [weak self] in
                guard let self else { return }
                // 新卡在合批聚焦后才进入总览。
                _ = self.openOrFocusNewCard()
            },
            onDismiss: { [weak self] in self?.hideCardOverview() },
            onSaveSet: { [weak self] name, cardIDs in
                guard let self else { return }
                _ = self.saveCardSet(named: name, ids: cardIDs)
                self.refreshCardOverviewIfVisible()
            },
            onApplySet: { [weak self] setID in
                guard let self else { return }
                self.applyCardSet(setID)
            },
            onRenameSet: { [weak self] setID, newName in
                FFSavedCardSetStore.shared.rename(setID, to: newName)
                self?.refreshCardOverviewIfVisible()
            },
            onUpdateSet: { [weak self] setID in
                guard let self else { return }
                self.updateCardSet(setID)
                self.refreshCardOverviewIfVisible()
            },
            onDeleteSet: { [weak self] setID in
                FFSavedCardSetStore.shared.remove(setID)
                self?.refreshCardOverviewIfVisible()
            }
        )
        overlay.alphaValue = 0
        // 顶栏在工作区内设有独立层级，底坞挂在其父视图。总览必须位于两者以上。
        overviewSession.exitToken = UUID()
        if overviewSession.controls.isEmpty {
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type) else { continue }
                overviewSession.controls.append((button, button.isHidden, button.isEnabled))
                button.isEnabled = false
                button.isHidden = true
            }
        }
        if overviewSession.chrome.isEmpty {
            for view in [globalTopBar as NSView?, windowDockCoordinator.host as NSView?].compactMap({ $0 }) {
                overviewSession.chrome.append((view, view.isHidden))
                view.isHidden = true
            }
        }
        host.addSubview(overlay, positioned: .above, relativeTo: nil)
        overlay.layer?.zPosition = 100
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: host.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        cardOverview = overlay
        // 2026-11-26 返工：右上「总览」玻璃钮的高亮必须跟着浮层开合。
        globalTopBar?.setOverviewActive(true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            overlay.animator().alphaValue = 1
        }
    }

    func hideCardOverview() {
        globalTopBar?.setOverviewActive(false)
        guard let overlay = cardOverview else { return }
        cardOverview = nil
        // Plan 10C-R2 · 2.1：改走宿主自带的 Exposé 出场（0.86 缩放 + 淡出 + spring）。
        // `animateOut` 内部已带 `FFMotion.settle` 兜底（锁屏 / 离屏时动画回调不触发，
        // 遮罩会留在窗口上吞点击），所以这里不再叠第二层 alpha 动画与兜底。
        let token = UUID()
        overviewSession.exitToken = token
        overlay.animateOut { [weak self] in
            overlay.removeFromSuperview()
            guard let self, self.overviewSession.exitToken == token else { return }
            for (view, hidden) in self.overviewSession.chrome { view.isHidden = hidden }
            self.overviewSession.chrome.removeAll()
            for (button, hidden, enabled) in self.overviewSession.controls {
                button.isHidden = hidden
                button.isEnabled = enabled
            }
            self.overviewSession.controls.removeAll()
            self.alignTrafficLightsToTopBar()
        }
    }

    /// 总览格子数据：左右两侧标签集合 = 当前全部卡片。
    ///
    /// Plan 10A · T6：数据源统一到 SwiftUI 总览的 `Tile`（AppKit 版
    /// `FFCardOverviewOverlayView` 已物理删除）。迁移的只是**类型归属**，
    /// 字段语义与返回内容一字未改。
    func cardOverviewTiles() -> [FFCardOverviewSwiftUIView.Tile] {
        var tiles: [FFCardOverviewSwiftUIView.Tile] = []
        // N03：总览覆盖全部参与渲染的槽位（第三栏有标签时也要出磁贴）。
        for slot in activeSlots {
            guard let store = tabsStore(slot: slot) else { continue }
            for (index, tab) in store.tabs.enumerated() {
                let focused = slot == activePaneSlot && index == store.activeIndex
                tiles.append(FFCardOverviewSwiftUIView.Tile(id: tab.id,
                                                            title: tab.title,
                                                            subtitle: tab.state.path,
                                                            isFocused: focused,
                                                            isLocked: false))
            }
        }
        return tiles
    }

    /// T04（2026-11-26）：总览磁贴带**真实内容**。
    ///
    /// 此前磁贴正文是 4 条灰色骨架条（纯假占位），用户从总览里看不出任何信息。
    /// 现在目录卡注入当前已加载的前 5 条真实条目（名称 / 大小 / 是否目录），
    /// 工具卡注入一句当前真实状态；无内容时如实显示空态，不再画假骨架。
    func cardOverviewSwiftUITiles() -> [FFCardOverviewSwiftUIView.Tile] {
        cardDeck.cards.compactMap { card in
            guard let loc = locateCardSlot(card.id), let store = tabsStore(slot: loc.slot),
                  let tab = tabSession(for: card.id), !tab.isPlaceholder else { return nil }
            return overviewTile(for: tab, index: loc.index, slot: loc.slot, store: store)
        }
    }

    /// 构造单张总览磁贴（全量刷新与冷卡增量回填共用）。
    private func overviewTile(for tab: PaneTabSession,
                              index: Int,
                              slot: Int,
                              store: PaneTabsStore) -> FFCardOverviewSwiftUIView.Tile {
        let visibleCount = lockableColumnCount
        let lockedCount = activeLockCount
        let side = side(forSlot: slot)
        let focused = cardDeck.focusedCardIDForQA.map { $0 == tab.id } ?? (slot == activePaneSlot && index == store.activeIndex)
        let kind = cardKind(for: tab)
        let locked = (cardTrackIndex(tab.id) ?? Int.max) < lockedCount
        let preview = overviewPreviewEntries(for: side, tab: tab, isActiveTab: focused)
        let subtitle = tab.isFileTab ? tab.state.path : Self.cardSubtitle(for: tab)
        let trackIndex = cardTrackIndex(tab.id)
        let lockAction = trackIndex.map {
            FFCardLockPolicy.action(index: $0, lockedCount: lockedCount, visibleCount: visibleCount)
        }
        // 仅同目录、同视图和同排序的普通文件卡可共享当前可见缩略图。
        let cache = FFCardSnapshotCache.shared
        var image = cache.image(for: tab.id, path: tab.state.path)
        if image == nil, tab.isFileTab, tab.state.smartFolder == nil, !tab.state.path.isEmpty {
            for view in cardDeck.visibleCardViews + cardDeck.lockedCardViews {
                guard let id = view.cardIDForTesting, let live = tabSession(for: id),
                      live.isFileTab, live.state.smartFolder == nil,
                      live.state.path == tab.state.path, live.state.viewMode == tab.state.viewMode,
                      live.state.sortField == tab.state.sortField, live.state.sortAscending == tab.state.sortAscending else { continue }
                image = cache.image(for: id, path: tab.state.path)
                if image != nil { break }
            }
        }
        var tile = FFCardOverviewSwiftUIView.Tile(
            id: tab.id,
            title: tab.title,
            subtitle: subtitle,
            isFocused: focused,
            isLocked: locked,
            kindIcon: overviewKindIcon(for: kind),
            itemCountText: preview.countText,
            previewRows: preview.rows,
            snapshot: image,
            canClose: totalLiveCardCount > 1 && !locked,
            canToggleLockSlot: lockAction == .replaceLockedSlot,
            isReorderable: !locked && Self.canTearOffCard(kind: kind),
            canToggleLock: visibleCount > 1)
        tile.visible = locked || trackIndex.map { cardDeck.visibleTrackIndices.contains($0) } == true
        tile.entry = Self.cardSetEntry(for: tab)
        if let card = (cardDeck.visibleCardViews + cardDeck.lockedCardViews).first(where: { $0.cardIDForTesting == tab.id }),
           let host = mainContainerView {
            let rect = card.convert(card.bounds, to: host)
            tile.origin = CGRect(x: rect.minX, y: host.isFlipped ? rect.minY : host.bounds.height - rect.maxY,
                                 width: rect.width, height: rect.height)
        }
        return tile
    }

    /// N05：打开总览前把「当前可见的活卡」截成低成本缩略图（宽 ≤560px，内存可控）。
    /// 只有真正挂在舞台上的卡才有可截内容；冷卡不伪造，交给后台预读真实条目。
    func captureVisibleCardSnapshots(missingOnly: Bool = false) {
        // P0-7：截图时一并记下「这张卡当时在哪个目录」，供读图时校验。
        func captureCard(_ card: FFWorkspaceCardView) {
            guard let id = card.cardIDForTesting else { return }
            guard let path = tabSession(for: id)?.state.path else { return }
            let cache = FFCardSnapshotCache.shared
            if missingOnly, cache.image(for: id, path: path) != nil { return }
            card.layoutSubtreeIfNeeded()
            cache.capture(card, id: id, path: path)
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        cardDeck.visibleCardViews.forEach(captureCard)
        cardDeck.lockedCardViews.forEach(captureCard)
    }

    /// 同一窗口使用同一张实卡的比例，避免在宽窗里压扁或裁掉快照。
    func currentCardAspectRatio() -> CGFloat {
        let width = cardDeck.metrics.cardWidth
        let height = cardDeck.visibleCardViews.first?.bounds.height ?? cardDeck.stageView.bounds.height
        guard width > 1, height > 1 else { return FFCardOverviewSwiftUIView.defaultAspect }
        let ratio = width / height
        return ratio
    }

    /// N05：总览内改动了卡片状态（锁定 / 关闭 / 重排）后刷新浮层。
    ///
    /// Plan 10C-R2 · 2.1：由「hide + show」改为**原地刷新** —— 旧实现每次都让缩略图
    /// 闪一下、Exposé 入场动画重播一次，读作「点一下整个面板跳了一下」。
    /// `update(tiles:savedSets:)` 只换数据、不碰 rootView、不重播入场。
    func refreshCardOverviewIfVisible() {
        guard let overlay = cardOverview else { return }
        // 追加或切换卡片后，仅给新挂载且没有有效快照的卡补拍。
        captureVisibleCardSnapshots(missingOnly: true)
        overlay.updateRatio(currentCardAspectRatio())
        overlay.update(tiles: cardOverviewSwiftUITiles(),
                       savedSets: FFSavedCardSetStore.shared.sets)
    }

    /// N05：总览里关掉一张卡（走既有 closePill 管线，保证标签库与舞台同步）。
    func closeCardFromOverview(_ id: UUID) {
        closePill(id.uuidString)
    }

    /// 由标签推出卡片种类（与 `syncDeckCards` 走**同一条** `cardKind(for:path:)` 映射，
    /// 避免总览磁贴的图标与真实卡头图标各说一套）。
    private func cardKind(for tab: PaneTabSession) -> FFWorkspaceCardKind {
        Self.cardKind(for: tab, path: tab.state.path)
    }

    /// R00b 第 4 项（2026-12-03，Plan 05）：卡片图标单一真源。
    ///
    /// 旧实现自己维护一份 SF Symbol 表，与卡头 `FFWorkspaceCardView.iconName(for:)`
    /// 各说一套：总览写 `folder.fill` / `tag.circle` / `doc.on.doc`，卡头却是
    /// `folder` / `tag` / `doc.text.magnifyingglass`。同一张卡在三处（顶栏搜索、
    /// 卡头、总览）出现三种图标，用户无法把磁贴与卡片认成同一件东西。
    /// 这里改为直接向卡头解析器要符号，杜绝再漂移。
    private func overviewKindIcon(for kind: FFWorkspaceCardKind) -> String {
        FFIconResolver.symbol(for: FFWorkspaceCardView.iconName(for: kind))
    }

    /// 取某张卡能看到的真实条目：只有「当前活动文件栏」才有已加载的 state.files。
    ///
    /// 非活动栏的标签还没被读者看到过，`state.files` 可能是上一个目录的残留，
    /// 所以只对活动侧 + 活动标签取条目，其余如实给空态——宁缺毋假。
    private func overviewPreviewEntries(for side: PaneSide,
                                        tab: PaneTabSession,
                                        isActiveTab: Bool) -> (rows: [FFCardOverviewSwiftUIView.PreviewRow],
                                                               countText: String) {
        guard isActiveTab, tab.isFileTab, side == activePane else {
            // N05：冷卡（非活动栏 / 非活动标签）没有已加载的 state.files。
            // 先看后台预读是否已就绪；就绪就展示真实前 5 条，否则触发一次预读并在
            // 结果回来时重建总览——绝不用灰色骨架条冒充内容。
            if tab.isFileTab, !tab.state.path.isEmpty {
                if let cached = FFCardSnapshotCache.shared.cachedEntries(forPath: tab.state.path),
                   !cached.isEmpty {
                    let rows = cached.prefix(FFCardOverviewSwiftUIView.maxPreviewRows).map { entry in
                        FFCardOverviewSwiftUIView.PreviewRow(
                            id: "\(tab.id.uuidString)/\(entry.name)",
                            iconName: entry.isDirectory ? "folder.fill" : "doc",
                            name: entry.name,
                            trailingMeta: entry.isDirectory ? "--" : entry.sizeText,
                            isDirectory: entry.isDirectory
                        )
                    }
                    return (Array(rows), "")
                }
                let cardID = tab.id
                FFCardSnapshotCache.shared.prefetchEntries(forPath: tab.state.path) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.cardOverview != nil,
                              let located = self.locateCardSlot(cardID),
                              let store = self.tabsStore(slot: located.slot),
                              store.tabs.indices.contains(located.index) else { return }
                        let target = store.tabs[located.index]
                        let tile = self.overviewTile(for: target,
                                                     index: located.index,
                                                     slot: located.slot,
                                                     store: store)
                        self.cardOverview?.updateTile(tile)
                    }
                }
            }
            return ([], toolStatusText(for: tab))
        }
        let entries: [FileEntry]
        if let injected = overviewEntriesProviderForTesting {
            entries = injected(side)
        } else if side == .left {
            entries = leftFileListView?.viewModel?.files ?? []
        } else {
            entries = rightFileListView?.viewModel?.files ?? []
        }
        guard !entries.isEmpty else { return ([], "") }
        let rows = entries.prefix(FFCardOverviewSwiftUIView.maxPreviewRows).map { entry in
            FFCardOverviewSwiftUIView.PreviewRow(
                id: entry.path,
                iconName: entry.isDirectory ? "folder.fill" : (entry.fileExtension.isEmpty ? "doc" : "doc.text"),
                name: entry.displayName,
                trailingMeta: entry.isDirectory ? "--" : entry.formattedSize,
                isDirectory: entry.isDirectory
            )
        }
        return (Array(rows), "\(entries.count) 项")
    }

    /// 工具卡的一句真实状态（不做假数据，只描述当前真实配置）。
    private func toolStatusText(for tab: PaneTabSession) -> String {
        switch tab.toolID {
        case .settings:      return "外观与偏好"
        case .pluginCenter:  return "已装插件"
        case .folderSync:    return "目录对比"
        case .duplicateScan: return "重复文件"
        case .taskCenter:    return "任务队列"
        case .preview:       return "预览"
        case .tagManager:    return "标签与规则"
        case .welcome:       return "快速上手"
        case .none:          return ""
        }
    }
}
