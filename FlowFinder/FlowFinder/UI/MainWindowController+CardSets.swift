import AppKit

/// N05（2026-12-02）：常用卡组（Saved Card Sets）在窗口侧的接线。
///
/// 存储与文件格式全在 `FFSavedCardSetStore`；这里只负责两件事：
/// ① 把「当前窗口里真实的卡片集合」翻译成可重建的最小描述（种类 + 路径 + 工具 id）；
/// ② 把一个已保存的卡组还原成真实标签（目录卡进槽位、工具卡走既有工具页落栏策略）。
///
/// 关键约束：卡组里存的是**描述**而不是标签 id。标签 id 每次启动都会变，
/// 存下来只会恢复出一堆指向不存在标签的死磁贴。
struct FFOverviewWindowRecord: Codable {
    let main: Bool
    let current: FFSavedCardSet
    let previous: FFSavedCardSet
    let frame: CGRect
}

extension MainWindowController {
    func overviewWindowRecord(main: Bool) -> FFOverviewWindowRecord? {
        guard let previous = overviewSession.previous, let window else { return nil }
        let current = FFSavedCardSet(name: "当前工作区", cards: currentCardSetEntries(), lockedCount: activeLockCount)
        return .init(main: main, current: current, previous: previous, frame: window.frame)
    }

    func resumeOverviewWindow(_ record: FFOverviewWindowRecord) {
        overviewSession.previous = record.previous
        if let window, record.frame.width > 0, record.frame.height > 0,
           let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(record.frame) }) {
            window.setFrame(window.constrainFrameRect(record.frame, to: screen), display: false)
        }
        let tabs = record.current.cards.compactMap(rebuiltTab)
        guard !tabs.isEmpty, tabs.count == record.current.cards.count else {
            flashTransientHint("部分位置暂不可用，已保留上次工作区")
            return
        }
        installWorkspace(record.current, tabs: tabs)
    }


    func currentCardSetEntries() -> [FFSavedCardSet.Entry] {
        cardSetEntries(ids: cardDeck.cards.map(\.id))
    }

    static func cardSetEntry(for tab: PaneTabSession) -> FFSavedCardSet.Entry {
        var entry = FFSavedCardSet.Entry(kind: "folder", path: tab.state.path)
        switch tab.content {
        case .files:
            entry.sort = tab.state.sortField.rawValue
            entry.ascending = tab.state.sortAscending
            entry.mode = tab.state.viewMode.rawValue
        case .newCard: entry = .init(kind: "newCard")
        case let .search(query, scope):
            entry = .init(kind: "search", path: scope ?? "")
            entry.query = query
        case let .tool(tool):
            entry = .init(kind: tool.rawValue, path: tool == .preview ? tab.state.path : "", toolID: tool.rawValue)
        }
        return entry
    }

    func cardSetEntries(ids: [UUID], includeThumbnails: Bool = false) -> [FFSavedCardSet.Entry] {
        let selected = Set(ids)
        let columns = (Array(0..<activeLockCount) + cardDeck.visibleTrackIndices).compactMap {
            cardDeck.cards.indices.contains($0) ? cardDeck.cards[$0].id : nil
        }.filter(selected.contains)
        return cardDeck.cards.compactMap { card in
            guard selected.contains(card.id), var tab = tabSession(for: card.id), !tab.isPlaceholder else { return nil }
            let slot = (0..<4).first { boundTabID(slot: $0) == tab.id }
            if let slot, tab.isFileTab { tab.state = viewModel(slot: slot).state }
            var entry = Self.cardSetEntry(for: tab)
            if includeThumbnails, !tab.content.isPreview,
               let image = FFCardSnapshotCache.shared.image(for: tab.id, path: tab.state.path),
               let small = FFCardSnapshotCache.downscaled(image, maxPixelWidth: 320),
               let cg = small.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                entry.thumbnailJPEG = NSBitmapImageRep(cgImage: cg)
                    .representation(using: .jpeg, properties: [.compressionFactor: 0.78])
            }
            entry.column = columns.firstIndex(of: tab.id)
            entry.focused = tab.id == cardDeck.focusedCardIDForQA
            if let slot, tab.isFileTab, let anchor = fileListView(slot: slot)?.overviewAnchor() {
                entry.anchor = anchor.path
                entry.anchorOffset = anchor.offset
            } else if let saved = overviewSession.anchors[tab.id] {
                entry.anchor = saved.path
                entry.anchorOffset = saved.offset
            }
            return entry
        }
    }

    @discardableResult
    func saveCardSet(named name: String, ids: [UUID]) -> FFSavedCardSet? {
        let entries = cardSetEntries(ids: ids, includeThumbnails: true)
        let locked = cardDeck.cards.prefix(activeLockCount).filter { ids.contains($0.id) }.count
        return FFSavedCardSetStore.shared.add(name: name, cards: entries, lockedCount: locked)
    }

    func updateCardSet(_ id: UUID) {
        FFSavedCardSetStore.shared.update(id, cards: cardSetEntries(ids: cardDeck.cards.map(\.id), includeThumbnails: true), lockedCount: activeLockCount)
    }

    func applyCardSet(_ id: UUID) {
        if let set = FFSavedCardSetStore.shared.set(id) { _ = openWorkspace(set) }
    }

    private func rebuiltTab(_ entry: FFSavedCardSet.Entry) -> PaneTabSession? {
        var state = PaneState()
        state.path = entry.path
        if !entry.path.isEmpty {
            state.history = [entry.path]
            state.historyIndex = 0
        }
        if let field = entry.sort.flatMap(SortField.init(rawValue:)) { state.sortField = field }
        if let mode = entry.mode.flatMap(ViewMode.init(rawValue:)) { state.viewMode = mode }
        if let ascending = entry.ascending { state.sortAscending = ascending }
        var tab = PaneTabSession(state: state)
        switch entry.kind {
        case "folder":
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &dir), dir.boolValue else { return nil }
        case "newCard": tab.content = .newCard
        case "search": tab.content = .search(query: entry.query ?? "", scopePath: entry.path.isEmpty ? nil : entry.path)
        default:
            guard let tool = FFToolTabID(rawValue: entry.toolID ?? entry.kind) else { return nil }
            if tool == .preview && !FileManager.default.fileExists(atPath: entry.path) { return nil }
            tab.content = .tool(tool)
        }
        return tab
    }

    enum WorkspaceDestination { case replace, append, newWindow }

    @discardableResult
    func openWorkspace(_ set: FFSavedCardSet, destination: WorkspaceDestination = .replace) -> UUID? {
        let tabs = set.cards.compactMap(rebuiltTab)
        guard let first = tabs.first, tabs.count == set.cards.count else {
            flashTransientHint("卡组有失效路径或不支持的卡片，已保留原工作区")
            return nil
        }
        if destination == .newWindow {
            let host = FFWindowFactory.makeDetachedWindow(session: first, settings: FFWindowFactory.settings(from: self))
            host.installWorkspace(set, tabs: tabs)
            host.showWindow(nil)
            return first.id
        }
        if destination == .append {
            guard let store = tabsStore(slot: activePaneSlot) else { return nil }
            let index = store.activeIndex
            let old = cardDeck.cards.map(\.id)
            for tab in tabs { _ = store.add(tab) }
            _ = store.select(index)
            deckOrderOverride = old + tabs.map(\.id)
            syncDeckCards()
            relayoutCardDeck()
            refreshPillRail()
            restoreAnchors(set, tabs: tabs)
            refreshCardOverviewIfVisible()
            return first.id
        }
        guard !(0..<4).contains(where: { slot in
            tabsStore(slot: slot)?.tabs.contains { tab in
                !tab.isPlaceholder && (previewEditor(for: tab.id)?.hasUnsavedChanges == true || tab.state.smartFolder != nil)
            } == true
        }) else {
            flashTransientHint("请先保存编辑或关闭智能文件夹，再替换工作区")
            return nil
        }
        let storedIDs = Set((0..<4).flatMap { tabsStore(slot: $0)?.tabs ?? [] }.filter { !$0.isPlaceholder }.map(\.id))
        let old = currentCardSetEntries()
        guard storedIDs == Set(cardDeck.cards.map(\.id)), old.count == storedIDs.count, !old.isEmpty, old.allSatisfy({ rebuiltTab($0) != nil }) else {
            flashTransientHint("当前工作区无法完整恢复，请使用新窗口打开")
            return nil
        }
        overviewSession.previous = .init(name: "上次工作区", cards: old, lockedCount: activeLockCount)
        hideCardOverview()
        installWorkspace(set, tabs: tabs)
        return first.id
    }

    private func installWorkspace(_ set: FFSavedCardSet, tabs: [PaneTabSession]) {
        let focusIndex = set.cards.firstIndex { $0.focused == true } ?? 0
        let columns = set.cards.indices.filter { set.cards[$0].column != nil }
            .sorted { (set.cards[$0].column ?? 0) < (set.cards[$1].column ?? 0) }
        overviewSession.anchors.removeAll()
        cardDeck.setPinnedCount(0)
        activePane = .left
        for slot in 1..<4 { tabsStore(slot: slot)?.resetToPlaceholder(placeholderSession()) }
        leftTabsStore?.replaceAll(tabs, activeAt: focusIndex)
        deckOrderOverride = tabs.map(\.id)
        loadActiveTab(side: .left)
        syncDeckCards()
        let count = min(maxAllowedColumnsNow, tabs.count, columns.isEmpty ? targetColumns : columns.count)
        selectManualColumnCount(max(1, count))
        let locked = FFCardLockPolicy.clampLockedCount(set.lockedCount, visibleCount: count)
        cardDeck.setPinnedCount(locked)
        cardDeck.restoreOverviewColumns(columns.filter { $0 >= locked }.map { tabs[$0].id })
        relayoutCardDeck()
        focusCard(tabs[focusIndex].id)
        refreshPillRail()
        restoreAnchors(set, tabs: tabs)
    }

    private func restoreAnchors(_ set: FFSavedCardSet, tabs: [PaneTabSession]) {
        for (tab, entry) in zip(tabs, set.cards) {
            if let anchor = entry.anchor { overviewSession.anchors[tab.id] = (anchor, entry.anchorOffset ?? 0) }
        }
        restoreVisibleAnchors()
    }

    func restoreVisibleAnchors() {
        guard !overviewSession.anchors.isEmpty else { return }
        for slot in 0..<4 {
            guard let id = boundTabID(slot: slot), let anchor = overviewSession.anchors[id] else { continue }
            if fileListView(slot: slot)?.restoreOverviewAnchor(anchor.path, offset: anchor.offset) == true {
                overviewSession.anchors.removeValue(forKey: id)
            }
        }
    }

    // MARK: - 轻提示

    /// 一次性淡出提示（不打断操作、不弹模态）。复用总览之外的极简胶囊，2.2s 自动消失。
    func flashTransientHint(_ text: String) {
        guard let host = (cardOverview as NSView?) ?? mainContainerView else { return }
        let label = NSTextField(labelWithString: text)
        label.font = FFDesign.Font.system(12, weight: .medium)
        label.textColor = .labelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        label.wantsLayer = true
        label.layer?.backgroundColor = ffLayerColor(
            NSColor.controlBackgroundColor.withAlphaComponent(0.94), in: label.effectiveAppearance)
        label.applyContinuousCorner(9)
        host.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            label.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -28),
            label.heightAnchor.constraint(equalToConstant: 28)
        ])
        label.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            label.animator().alphaValue = 1
        }
        FFMotion.settle(after: 2.2) {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                label.animator().alphaValue = 0
            }, completionHandler: {
                label.removeFromSuperview()
            })
            label.removeFromSuperview()
        }
    }
}