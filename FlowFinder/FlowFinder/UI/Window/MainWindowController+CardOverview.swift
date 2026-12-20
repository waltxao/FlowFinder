import AppKit

// W02（Plan 08 · M3）：从 `MainWindowController+Tabs.swift`（3342 行）迁出的卡片总览。
//
// 迁移口径：整段 `MARK: 总览浮层` 原样搬出，不改一行实现 —— 行为零变化、测试零改动。
// 只做一件事：让「标签切换 / 卡片编排」与「总览浮层」各自有边界，
// 后续改总览不必在 3000 行文件里翻找。

extension MainWindowController {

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
        guard let host = mainContainerView else { return }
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
            tiles: tiles,
            aspectRatio: currentCardAspectRatio(),
            savedSets: FFSavedCardSetStore.shared.sets,
            onSelect: { [weak self] id in
                self?.focusCard(id)
                self?.hideCardOverview()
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
                self.handleCardReorder(source, to: to)
                _ = from
                self.refreshCardOverviewIfVisible()
            },
            // Wave 3 · W3-3.2：总览尾部虚线占位卡 → 新建一张卡片。
            // 这里**不关总览**：用户通常在总览里连着建好几张（铺成一组工作区），
            // 建完一张就把他弹出去会让「连续新建」变成「建一张 → 重开总览」的循环。
            onAddCard: { [weak self] in
                guard let self else { return }
                _ = self.openOrFocusNewCard()
                self.refreshCardOverviewIfVisible()
            },
            onDismiss: { [weak self] in self?.hideCardOverview() },
            onSaveSet: { [weak self] name, cardIDs in
                guard let self, self.saveCardSet(named: name, ids: cardIDs) != nil else { return false }
                self.refreshCardOverviewIfVisible()
                return true
            },
            onApplySet: { [weak self] setID in
                guard let self else { return }
                self.applyCardSet(setID)
                self.hideCardOverview()
            },
            onRenameSet: { [weak self] setID, newName in
                guard FFSavedCardSetStore.shared.rename(setID, to: newName) else { return false }
                self?.refreshCardOverviewIfVisible()
                return true
            },
            onUpdateSet: { [weak self] setID in
                guard let self, self.updateCardSet(setID) else { return false }
                self.refreshCardOverviewIfVisible()
                return true
            },
            onDeleteSet: { [weak self] setID in
                guard FFSavedCardSetStore.shared.remove(setID) else { return false }
                self?.refreshCardOverviewIfVisible()
                return true
            }
        )
        overlay.alphaValue = 0
        host.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 24),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -24),
            overlay.topAnchor.constraint(equalTo: host.topAnchor, constant: 16),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -24)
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
        overlay.animateOut {
            overlay.removeFromSuperview()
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
        var tiles: [FFCardOverviewSwiftUIView.Tile] = []
        // N03：总览覆盖全部参与渲染的槽位（第三栏有标签时也要出磁贴）。
        for slot in activeSlots {
            guard let store = tabsStore(slot: slot) else { continue }
            for (index, tab) in store.tabs.enumerated() {
                tiles.append(overviewTile(for: tab, index: index, slot: slot, store: store))
            }
        }
        return tiles
    }

    /// 构造单张总览磁贴（全量刷新与冷卡增量回填共用）。
    private func overviewTile(for tab: PaneTabSession,
                              index: Int,
                              slot: Int,
                              store: PaneTabsStore) -> FFCardOverviewSwiftUIView.Tile {
        let visibleCount = cardDeck.metrics.visibleCount
        let lockedCount = cardDeck.userPinnedCount
        let side = side(forSlot: slot)
        let focused = slot == activePaneSlot && index == store.activeIndex
        let kind = cardKind(for: tab)
        let locked = isCardPinned(tab.id)
        let preview = overviewPreviewEntries(for: side, tab: tab, isActiveTab: focused)
        let subtitle = tab.isFileTab ? tab.state.path : Self.cardSubtitle(for: tab)
        let trackIndex = cardTrackIndex(tab.id)
        let lockAction = trackIndex.map {
            FFCardLockPolicy.action(index: $0, lockedCount: lockedCount, visibleCount: visibleCount)
        }
        return FFCardOverviewSwiftUIView.Tile(
            id: tab.id,
            title: tab.title,
            subtitle: subtitle,
            isFocused: focused,
            isLocked: locked,
            kindIcon: overviewKindIcon(for: kind),
            itemCountText: preview.countText,
            previewRows: preview.rows,
            snapshot: FFCardSnapshotCache.shared.image(for: tab.id, path: tab.state.path),
            canClose: store.canClose && !locked,
            canToggleLockSlot: lockAction == .replaceLockedSlot,
            isReorderable: !locked && Self.canTearOffCard(kind: kind),
            canToggleLock: windowState.canLockFocusedCard || locked)
    }

    /// N05：打开总览前把「当前可见的活卡」截成低成本缩略图（宽 ≤560px，内存可控）。
    /// 只有真正挂在舞台上的卡才有可截内容；冷卡不伪造，交给后台预读真实条目。
    func captureVisibleCardSnapshots() {
        // P0-7：截图时一并记下「这张卡当时在哪个目录」，供读图时校验。
        func captureCard(_ card: FFWorkspaceCardView) {
            guard let id = card.cardIDForTesting else { return }
            let path = tabSession(for: id)?.state.path
            FFCardSnapshotCache.shared.capture(card, id: id, path: path)
        }
        cardDeck.visibleCardViews.forEach(captureCard)
        cardDeck.lockedCardViews.forEach(captureCard)
    }

    /// N05：主窗口当前真实单卡宽高比（clamp 到 0.72…1.05），总览磁贴按它等比渲染。
    func currentCardAspectRatio() -> CGFloat {
        let width = cardDeck.metrics.cardWidth
        let height = cardDeck.stageView.bounds.height
        guard width > 1, height > 1 else { return FFCardOverviewSwiftUIView.defaultAspect }
        let ratio = width / height
        return max(FFCardOverviewSwiftUIView.minAspect,
                   min(FFCardOverviewSwiftUIView.maxAspect, ratio))
    }

    /// N05：总览内改动了卡片状态（锁定 / 关闭 / 重排）后刷新浮层。
    ///
    /// Plan 10C-R2 · 2.1：由「hide + show」改为**原地刷新** —— 旧实现每次都让缩略图
    /// 闪一下、Exposé 入场动画重播一次，读作「点一下整个面板跳了一下」。
    /// `update(tiles:savedSets:)` 只换数据、不碰 rootView、不重播入场。
    func refreshCardOverviewIfVisible() {
        guard let overlay = cardOverview else { return }
        // C2：状态刷新不再同步全量重抓图；图片按路径一致性缓存读取。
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
