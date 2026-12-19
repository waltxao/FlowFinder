import Cocoa
import SwiftUI

/// Q03（2026-12-03 用户裁定·搜索重构）：顶栏原地搜索的控制器侧。
///
/// 三条纪律（计划原文）：
/// 1. 绝不弹居中模态浮层 —— 搜索胶囊在顶栏原位展开，结果以 360pt 玻璃下拉垂在它正下方；
/// 2. 两组结果有优先级 —— 先找「当前窗口已打开的卡片」（用户多半在找自己刚打开的那张），
///    再到「全盘快速匹配」（Spotlight 系统索引，不走 Rust 遍历，避免权限目录长时间阻塞）；
/// 3. 回车或点底部才升格成独立 `.search` 卡片 —— 那时才需要完整列表与筛选器。
extension MainWindowController {

    // MARK: - 展开 / 收起

    /// 顶栏搜索按钮与 ⌘⇧F 的共同入口。
    @discardableResult
    func toggleTopBarSearch() -> Bool {
        if globalTopBar.isSearchExpanded {
            collapseTopBarSearch()
        } else {
            expandTopBarSearch()
        }
        return true
    }

    func expandTopBarSearch() {
        guard !globalTopBar.isSearchExpanded else { return }
        globalTopBar.setSearchExpanded(true)
        topBarSearchModel.reset()
        installTopBarSearchDropdown()
        // B11（Plan 08 · M4）：点搜索胶囊 / 下拉面板**外面**立即收起。
        // 旧实现只有 Esc 与「升格」两条退出路径，用户点了别处胶囊一直挂着，
        // 顶栏被 264pt 输入框长期占位（真机最常被抱怨的一条）。
        installTopBarSearchOutsideMonitor()
        // 展开后立刻按当前窗口的卡片填第一组（空词时下拉显示提示语，不列结果）。
        refreshTopBarSearchHits(query: "")
    }

    func collapseTopBarSearch() {
        guard globalTopBar.isSearchExpanded else { return }
        globalTopBar.setSearchExpanded(false)
        teardownTopBarSearchDropdown()
        removeTopBarSearchOutsideMonitor()
        topBarSearchModel.reset()
    }

    // MARK: - B11 点击外部收起

    private func installTopBarSearchOutsideMonitor() {
        removeTopBarSearchOutsideMonitor()
        topBarSearchOutsideMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, self.globalTopBar.isSearchExpanded else { return event }
            let point = event.locationInWindow
            // 命中胶囊或下拉面板 → 放行；否则收起（事件本身照常派发）。
            if let hit = self.window?.contentView?.hitTest(point),
               self.isInsideTopBarSearchChrome(hit) {
                return event
            }
            if let panel = self.topBarSearchPanel,
               panel.frame.contains(NSEvent.mouseLocation) {
                return event
            }
            self.collapseTopBarSearch()
            return event
        }
    }

    private func removeTopBarSearchOutsideMonitor() {
        if let monitor = topBarSearchOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            topBarSearchOutsideMonitor = nil
        }
    }

    /// 命中判定：从命中的视图向上找，看到顶栏搜索宿主或搜索胶囊即视为「点在搜索里」。
    private func isInsideTopBarSearchChrome(_ view: NSView) -> Bool {
        var node: NSView? = view
        while let current = node {
            if current === globalTopBar { return true }
            node = current.superview
        }
        return false
    }

    // MARK: - 下拉面板

    /// 创建 / 复用下拉面板。用 `nonactivatingPanel` 是为了不抢走顶栏输入框的焦点：
    /// 用户边打字边看结果，键盘始终留在胶囊里。
    private func installTopBarSearchDropdown() {
        if let panel = topBarSearchPanel {
            attachTopBarSearchPanelIfNeeded(panel)
            panel.orderFrontRegardless()
            return
        }
        // P0-4（Plan 09 · M1）：panel 尺寸 = 卡片 + 两侧 28pt 透明阴影画布。
        // 旧实现给的 360×200 恰好等于卡片本身，投影完全没有地方落 —— 被窗口边界
        // 裁成四条黑边，真机读作「黑色方框」。
        let canvas = FFTopBarSearchDropdownSwiftUIView.shadowCanvas
        let initial = NSSize(width: FFTopBarSearchDropdownSwiftUIView.cardWidth + canvas * 2,
                             height: 200 + canvas * 2)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: initial),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.001)
        // 阴影由 SwiftUI 自己画在透明画布上；窗口再叠一层系统阴影就会在画布外
        // 多出一圈方形投影，反而把「圆角卡」读成「方窗里贴了一张圆卡」。
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let root = FFTopBarSearchDropdownSwiftUIView(
            model: topBarSearchModel,
            onPick: { [weak self] hit in self?.handleTopBarSearchPick(hit) },
            onPromote: { [weak self] in self?.promoteTopBarSearchToCard() },
            onContentHeightChange: { [weak self] height in
                guard let self else { return }
                // P0-4：高度由 SwiftUI 自己量出来再回传，绝不在布局里同步赌 fittingSize。
                // 只有真的变了才重排，避免 onGeometryChange 与 setFrame 互相触发。
                guard abs(self.topBarSearchContentHeight - height) > 0.5 else { return }
                self.topBarSearchContentHeight = height
                self.layoutTopBarSearchDropdown()
            }
        )
        let hosting = NSHostingView(rootView: root)
        // P0-4 第二处（120pt 截断）根因：旧实现 `sizingOptions = []` 关掉了固有尺寸测量，
        // 而布局代码同步读 `fittingSize` —— 首帧还没跑完布局时它返回一个极小的稳定值，
        // 于是面板高度永久停在 120pt，第二组结果与底部「升格」都被切掉。
        // 现在打开 `.intrinsicContentSize`，让 SwiftUI 自己报高度；同时高度变化经
        // `onGeometryChange` 异步回传，布局不再赌首帧。
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.translatesAutoresizingMaskIntoConstraints = true
        panel.contentView = hosting
        topBarSearchPanel = panel
        topBarSearchHosting = hosting
        layoutTopBarSearchDropdown()
        attachTopBarSearchPanelIfNeeded(panel)
        panel.orderFrontRegardless()
    }

    private func attachTopBarSearchPanelIfNeeded(_ panel: NSPanel) {
        guard let window, window.isVisible, window.isOnActiveSpace else { return }
        if window.childWindows?.contains(where: { $0 === panel }) != true {
            window.addChildWindow(panel, ordered: .above)
        }
    }

    private func teardownTopBarSearchDropdown() {
        if let panel = topBarSearchPanel {
            if let window, window.childWindows?.contains(where: { $0 === panel }) == true {
                window.removeChildWindow(panel)
            }
            panel.orderOut(nil)
        }
        topBarSearchPanel = nil
        topBarSearchHosting = nil
        topBarSearchDebounce?.cancel()
        topBarSearchDebounce = nil
        SpotlightBridge.shared.cancel()
    }

    /// 把下拉钉在**搜索胶囊**正下方（屏幕坐标，右对齐胶囊右沿，靠屏右缘自动左移）。
    ///
    /// P0-4（Plan 09 · M1）三处根治：
    /// ① **锚点**：旧实现锚的是整个 `rightClusterHost`（搜索圆钮 + 总览 + 插件 + 任务环 +
    ///    齿轮五颗钮的合体行），下拉于是从那一整行的右沿垂落，与胶囊差出几十 pt。
    ///    现在优先取控制器给的「展开态胶囊矩形」，取不到才退回整簇矩形。
    /// ② **高度**：不再同步赌 `fittingSize`（首帧恒小 → 停在 120pt 截断）。改为用
    ///    SwiftUI 报回的 `topBarSearchContentHeight`（由 `onGeometryChange` 异步写入），
    ///    上限 480pt，超出部分由内部 ScrollView 承担。
    /// ③ **阴影**：高度里已含上下各 28pt 透明画布，宽度同理，投影不再被窗口边界裁成方框。
    func layoutTopBarSearchDropdown() {
        guard let panel = topBarSearchPanel else { return }
        let canvas = FFTopBarSearchDropdownSwiftUIView.shadowCanvas
        let width = FFTopBarSearchDropdownSwiftUIView.cardWidth + canvas * 2
        // 内容高度：优先用 SwiftUI 回传的真实值；尚未回传时按「一行提示 + 底部升格」估算，
        // 保证首帧也不出现 120pt 那种贴地裁切。
        let contentHeight = topBarSearchContentHeight > 0 ? topBarSearchContentHeight : 92
        let cardHeight = min(FFTopBarSearchDropdownSwiftUIView.maxCardHeight, max(64, contentHeight))
        let height = cardHeight + canvas * 2
        let screen = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        guard let anchor = topBarSearchDroppingAnchorRect else {
            panel.setContentSize(NSSize(width: width, height: height))
            return
        }
        // 右对齐胶囊右沿；靠屏右缘时自动左移，绝不越界。
        var originX = anchor.maxX - width + canvas
        if let screen {
            originX = min(originX, screen.maxX - width - 8)
            originX = max(originX, screen.minX + 8)
        }
        var originY = anchor.minY - height + canvas - 6
        if let screen {
            originY = max(originY, screen.minY + 8)
        }
        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
    }

    // MARK: - 结果

    /// 输入词变化 → 刷新两组结果。卡片组即时（纯内存），全盘组 0.25s 防抖。
    func refreshTopBarSearchHits(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        topBarSearchModel.query = query
        guard !trimmed.isEmpty else {
            topBarSearchModel.cardHits = []
            topBarSearchModel.diskHits = []
            topBarSearchModel.isSearching = false
            topBarSearchDebounce?.cancel()
            SpotlightBridge.shared.cancel()
            layoutTopBarSearchDropdown()
            return
        }

        // 第一组：当前窗口已打开的卡片（标题 / 副标题命中，最多 4 条）。
        let lowered = trimmed.lowercased()
        var cardHits: [FFTopBarSearchHit] = []
        for card in cardDeck.cards {
            let haystack = (card.title + " " + card.subtitle).lowercased()
            guard haystack.contains(lowered) else { continue }
            cardHits.append(FFTopBarSearchHit(id: "card:" + card.id.uuidString,
                                              kind: .openCard,
                                              title: card.title,
                                              subtitle: card.subtitle.isEmpty ? "已打开的卡片" : card.subtitle,
                                              symbolName: cardSymbolName(for: card),
                                              cardID: card.id))
            if cardHits.count >= 4 { break }
        }
        topBarSearchModel.cardHits = cardHits
        layoutTopBarSearchDropdown()

        // 第二组：全盘快速匹配（Spotlight 系统索引，最多 6 条）。
        topBarSearchModel.isSearching = true
        topBarSearchDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            SpotlightBridge.shared.search(query: trimmed,
                                          scopes: [NSMetadataQueryLocalComputerScope]) { [weak self] results in
                guard let self else { return }
                // 迟到的结果不能覆盖新词：只接受与当前输入一致的回调。
                guard self.topBarSearchModel.query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else {
                    return
                }
                let hits = results.prefix(FFTopBarSearchDropdownModel.maxDiskHits).map { result -> FFTopBarSearchHit in
                    FFTopBarSearchHit(id: "disk:" + result.path,
                                      kind: .diskItem,
                                      title: result.name,
                                      subtitle: (result.path as NSString).deletingLastPathComponent,
                                      symbolName: result.isDir ? "folder" : "doc",
                                      path: result.path)
                }
                self.topBarSearchModel.diskHits = hits
                self.topBarSearchModel.isSearching = false
                self.layoutTopBarSearchDropdown()
            }
        }
        topBarSearchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// 点结果：卡片 → 滑到焦点；磁盘项 → 在活动面板里定位并选中。
    func handleTopBarSearchPick(_ hit: FFTopBarSearchHit) {
        switch hit.kind {
        case .openCard:
            guard let cardID = hit.cardID else { return }
            collapseTopBarSearch()
            focusCard(cardID)
        case .diskItem:
            guard let path = hit.path else { return }
            collapseTopBarSearch()
            let targetSlot = activePaneSlot
            let vm = viewModel(slot: targetSlot)
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            if exists && isDir.boolValue {
                vm.navigate(to: path)
            } else {
                vm.navigate(to: (path as NSString).deletingLastPathComponent, selecting: path)
            }
            activatePane(slot: targetSlot)
        }
    }

    /// 升格：收起下拉 + 打开/聚焦独立搜索卡（范围默认全盘）。
    func promoteTopBarSearchToCard() {
        let query = topBarSearchModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
        collapseTopBarSearch()
        _ = openSearchCard(query: query, scopePath: nil)
    }

    /// 卡片命中项用哪枚图标（与卡头保持一致：目录卡用文件夹、工具卡用各自语义）。
    private func cardSymbolName(for card: FFWorkspaceCardModel) -> String {
        // R00b 第 4 项（2026-12-03）：与卡头同源，三处（顶栏搜索 / 卡头 / 总览）不再各写一张表。
        FFIconResolver.symbol(for: FFWorkspaceCardView.iconName(for: card.kind))
    }
    // MARK: - ⌘F 分派：目录卡 → 底坞原地过滤

    /// 焦点卡若是目录卡，就把该卡所在槽位的底坞主胶囊原地变成目录过滤条。
    ///
    /// 返回 true 表示事件已被消费；返回 false 时调用方继续走顶栏搜索展开，
    /// 或直接放行（文本编辑卡内 ⌘F 必须落到编辑器自己的查找）。
    @discardableResult
    func focusFolderCardFilterIfPossible() -> Bool {
        guard deckTakeoverApplied else { return false }
        let track = cardDeck.activeTrackIndex
        guard cardDeck.cards.indices.contains(track) else { return false }
        let card = cardDeck.cards[track]
        switch card.kind {
        case .folder:
            break
        case .textEditor:
            // 编辑器内 ⌘F 是它自己的查找，不能被底坞抢走。
            return false
        default:
            return false
        }
        guard let located = locateCardSlot(card.id),
              let store = tabsStore(slot: located.slot),
              store.tabs.indices.contains(located.index) else { return false }
        let tab = store.tabs[located.index]
        guard tab.isFileTab, !tab.state.isSmartFolder else { return false }
        activatePane(slot: located.slot)
        // Wave 1：⌘F 直接切窗口级底坞到过滤态（唯一 model，不再逐侧下发）。
        let model = windowDockCoordinator.model
        model.filterDirectoryName = (tab.state.path as NSString).lastPathComponent
        model.setState(.filtering)
        refreshWindowDock()
        return true
    }
}
