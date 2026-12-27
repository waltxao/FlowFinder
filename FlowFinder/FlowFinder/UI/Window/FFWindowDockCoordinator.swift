import AppKit
import SwiftUI
import Defaults

/// Wave 1 · 窗口级底坞的**唯一业务协调器**。
///
/// 职责边界（严格三层，不许互相越权）：
///   · 卡片 → 只回答能力 / 停靠槽矩形 / 载荷（`FFDockContainerHosting`，只读）；
///   · 本协调器 → 决定「谁在焦点、底坞停哪儿、显示什么」；
///   · `FFWindowDockOverlayHost` → 只画，不算任何几何。
///
/// 旧实现把这套逻辑散在 `ExpandableDetailsBar`（每卡一份）+ `syncAllBottomDockFocusStates`
/// + `FFToolsModuleCoordinator`（宽度约束）+ `FFDockOverlayRelocation`（跨层搬家）四处，
/// 任何一处漏写都会表现为「底坞停在上一张卡上」。现在只有一个写入点：`refresh()`。
@MainActor
final class FFWindowDockCoordinator {

    let model = FFBottomDockViewModel()
    let callbacks = FFBottomDockV2Callbacks()
    private(set) lazy var host = FFWindowDockOverlayHost(model: model, callbacks: callbacks)

    /// SwiftUI 工具卡（搜索 / 查重 / 同步 / 预览）的载荷盒子注册表。
    private var dockBoxes: [UUID: FFDockPayloadBox] = [:]

    /// 窗口级宿主已挂载的容器（幂等安装锚点）。
    private weak var installedContainer: NSView?

    /// 当前焦点卡（用于判断是否需要重算）。
    private(set) var focusedCardID: UUID?
    /// 当前停靠槽在窗口坐标里的矩形（诊断与取证用）。
    private(set) var lastSlotRect: CGRect = .zero
    /// 当前底坞整体是否在屏。
    private(set) var isDockVisible = false
    var dockBodyRectForTesting: CGRect { host.dockBodyRect }
    var dockHostFrameForTesting: CGRect { host.frame }

    /// 弱引用控制器（避免协调器反向持有窗口）。
    weak var controller: MainWindowController?

    /// W4B-0.11：上一轮焦点卡与选区签名，用来判断「是否换了卡 / 换了选中项」。
    private var lastFocusedCardID: UUID?
    private var lastInspectorSelectionSignature: String?
    /// 窗口激活通知令牌（剪贴板状态需要在回到窗口时重读）。
    private var becomeKeyObserver: NSObjectProtocol?

    init(controller: MainWindowController) {
        self.controller = controller
        wire()
        // W4B-0.10：窗口回到前台时重读剪贴板 —— 用户去 Finder ⌘C 再切回来，
        // 粘贴圆钮必须立刻出现，而不是等下一次切卡才刷新。
        becomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            // 订阅**本窗口**而不是 `object: nil`：
            // `nil` 会为每个协调器收全部窗口的激活事件，全量跑测试时几十个窗口
            // 反复进出 key 状态，每次都要跑一遍完整 `refresh()`（含 `getxattr` 探测
            // 与整树布局），主线程直接饱和 —— 表现为无关用例大面积超时。
            object: controller.window,
            queue: .main) { [weak self] _ in
                guard let self else { return }
                MainActor.assumeIsolated {
                    // 只更新剪贴板这一项，不跑完整 refresh。
                    self.model.hasClipboardFiles = Self.pasteboardHasFileURLs()
                }
            }
    }

    deinit {
        if let becomeKeyObserver {
            NotificationCenter.default.removeObserver(becomeKeyObserver)
        }
    }

    // MARK: - 安装

    /// 把唯一宿主挂到窗口内容视图顶层（位于卡片舞台之上，无裁切）。
    ///
    /// 幂等：同一容器重复调用直接返回。**禁止**在任何卡片里再挂第二份。
    func install(in container: NSView, above sibling: NSView?) {
        if installedContainer === container, host.superview === container { return }
        host.removeFromSuperview()
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        // 只接受「把宿主放到 sibling 之上」的语义，但**始终**用 `relativeTo: nil` 落子 ——
        // AppKit 要求 relativeTo 必须真的是 container 的**直接**子视图，而 cardDeck.stageView
        // 挂在 mainContainer 里（孙辈）。传错会直接抛异常，把整个建窗流程带崩。
        // `addSubview` 不指定相对位置本来就是「加到最上层」，语义与诉求一致。
        _ = sibling
        container.addSubview(host)
        installedContainer = container
        host.isHidden = true
        isDockVisible = false
    }

    /// 取（或创建）某个工具卡的载荷盒子。
    func box(for cardID: UUID) -> FFDockPayloadBox {
        if let existing = dockBoxes[cardID] { return existing }
        let created = FFDockPayloadBox()
        // 卡片内部状态一变（勾选、切帧、扫描结果）就在这里把窗口级底坞推一帧。
        // 挂 `onPayloadChanged` 而不是让每张卡各自调控制器：卡不该知道窗口的存在。
        created.onPayloadChanged = { [weak self] in self?.controller?.refreshWindowDock() }
        dockBoxes[cardID] = created
        return created
    }

    func unregisterDockBox(_ cardID: UUID) { dockBoxes.removeValue(forKey: cardID) }

    // MARK: - 唯一刷新入口

    /// 按控制器当前状态重算「焦点卡 → 能力 → 载荷 → 停靠槽 → 宿主 frame」。
    ///
    /// 这是全窗唯一写入底坞的入口。选中变化、焦点切换、切标签、终端开合、窗口缩放
    /// 全部只调这一个方法（旧实现按场景写了 7 条不同路径，其中 2 条会写反焦点）。
    func refresh() {
        guard let c = controller, let window = c.window, window.contentView != nil else { return }

        // 两种宿主形态都必须支持（这不是两套底坞，只是「焦点卡从哪儿问」的两种来源）：
        //   · 卡片流接管期：焦点真源 = `cardDeck.focusedCardIDForQA`（唯一聚焦入口写的那一个）；
        //   · 传统分栏期（接管未开启 / 窗口尚未满足条件）：没有卡片流，焦点 = 活动面板的
        //     活动标签。旧实现在这里直接 return，于是经典模式下底坞整条不出现 ——
        //     而「底坞只在卡片流里才有」从来不是产品口径。
        let kind: FFWorkspaceCardKind
        let focused: UUID
        // 卡片流接管期才问 deck；未接管时 deck 里可能还残留上一轮的旧卡片，
        // 拿它当焦点会得到「已经不在屏上的那张卡」的能力（真机 = 底坞停在旧卡位置）。
        if c.isCardDeckTakeoverOn,
           let deckFocus = c.cardDeck.focusedCardIDForQA,
           let index = c.cardDeck.cards.firstIndex(where: { $0.id == deckFocus }) {
            focused = deckFocus
            kind = c.cardDeck.cards[index].kind
        } else if let tab = Self.classicFocusTab(controller: c) {
            focused = tab.id
            kind = MainWindowController.cardKind(for: tab, path: tab.state.path)
        } else {
            hideDock()
            return
        }
        focusedCardID = focused
        let capability = Self.capability(for: kind)
        // 能力必须**先**落进 model 再判隐退：否则设置卡/插件中心/起始页聚焦时，
        // model 会停在上一张目录卡的 `.folder` 上 —— 界面虽然隐退了，
        // 但任何读 `model.capability` 的代码（诊断 / 单测 / 无障碍）都会看到过期值。
        guard capability != .none else {
            model.apply(capability: .none, payload: .empty)
            hideDock()
            return
        }
        // W4B-0.14：定位锚点**必须**兼容两种模式。
        //
        // 根因：旧实现在经典模式（`!isCardDeckTakeoverOn`）已经算出 `focused` = 活动标签 id，
        // 但紧接着 `cardDeck.cardView(for: focused)` 必然返回 nil（那时卡片流没接管），
        // 于是 `hideDock()` —— 整个经典模式底坞从来就不出现。
        // 而「底坞只在卡片流里才有」从来不是产品口径。
        //
        // 现在：卡片流里取卡片视图；经典模式取活动面板容器。两者都拿不到才隐退。
        let anchorView: NSView? = {
            if c.isCardDeckTakeoverOn, let cardView = c.cardDeck.cardView(for: focused) {
                return cardView
            }
            return c.classicDockAnchorView()
        }()
        guard let anchorView else { hideDock(); return }
        let slotInWindow = anchorView.convert(anchorView.bounds, to: nil)
        guard slotInWindow.width > 1, slotInWindow.height > 1 else { hideDock(); return }

        let payload = Self.payload(for: kind, controller: c, cardID: focused, boxes: dockBoxes)
        // 预览双层态的**有效能力**：胶片层只有在「多图」且「用户没手动隐藏」时才存在。
        //
        // 单图预览若仍报 `.preview(.media)`，上层 58pt 胶片轨会画出一条只有一帧的空轨道，
        // 底坞高度还按 112 算 —— 用户看到的是「一张图配一条假胶片」。
        // 这里把它降级成 `.preview(.source)`，高度随之回落 44。
        let effectiveCapability: FFDockCapability
        if case .preview = capability {
            let showsFilmstrip = payload.previewPlaylist.count > 1 && !model.isFilmstripUserHidden
            effectiveCapability = .preview(showsFilmstrip ? .media : .source)
        } else {
            effectiveCapability = capability
        }
        model.isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        model.localAIEnabled = Defaults[.localAIEnabled]
        model.accent = FFAccent.current
        model.aiRules = FFQuickOrganizeCatalog.rules.map {
            FFDockAIRule(title: $0.title, action: $0.action, isAI: $0.isAI)
        }
        model.moveTargets = c.dockMoveTargets(sourceSlot: c.containerSlot(forCardID: focused) ?? c.activePaneSlot)
        // W4B-0.10：**粘贴圆钮的开关真源**。
        //
        // 根因：`hasClipboardFiles` 声明了、`FFWindowDockView` 也按它渲染粘贴圆钮，
        // 但全仓 **0 行代码给它赋过值** —— 粘贴圆钮永远不会出现。
        // 这里在每次 refresh（切卡 / 换选 / 窗口激活）时重读剪贴板。
        // 只在「有文件 URL」时算真：纯文本剪贴板不该让粘贴圆钮冒出来。
        model.hasClipboardFiles = Self.pasteboardHasFileURLs()
        // W4B-0.11：换卡判定必须在 `model.apply(...)` **之前**算 ——
        // `apply` 会改写 payload，之后就分不清「是换了卡」还是「同卡换了选中项」。
        // W4B-0.11：只有「**确实有上一张卡**且与当前不同」才算换卡。
        //
        // 首帧时 `lastFocusedCardID` 是 nil —— 若直接写 `(last != focused)`，
        // 第一次 refresh 就会判成「换卡」，把用户刚点开的 `.expanded` 当场清掉。
        // 表现是「点展开详情 → 面板闪一下又收回」，这条在接入状态复位后立刻暴露。
        let cardChanged = lastFocusedCardID.map { $0 != focused } ?? false
        let selectionSignature = payload.selectedFiles.map(\.path).sorted().joined(separator: "|")
        let selectionChanged = (lastInspectorSelectionSignature != selectionSignature)

        model.apply(capability: effectiveCapability, payload: payload, cardID: focused)
        model.updateCardWidth(slotInWindow.width)
        model.setState(Self.state(for: model,
                                   capability: effectiveCapability,
                                   cardChanged: cardChanged))

        // W4B-0.11：同卡保持展开态但选中项变了 → 必须重读详情。
        //
        // 旧实现从不刷新：用户从 20 个文件里点另一个，右侧详情还停在上一个文件的
        // 大小/修改时间 —— 那是「看起来有详情、其实全是陈旧数据」，比不显示更糟。
        if (cardChanged || selectionChanged), model.state == .expanded,
           effectiveCapability == .folder || effectiveCapability == .search {
            c.refreshDockInspectorContent()
        }
        lastFocusedCardID = focused
        lastInspectorSelectionSignature = selectionSignature
        // Wave 2 · W2-A4：目录卡选中态的缩略图叠层。
        if effectiveCapability == .folder || effectiveCapability == .search, !payload.selectedFiles.isEmpty {
            fillSelectedThumbnails(for: focused, files: payload.selectedFiles)
        }

        guard model.isRevealed else { hideDock(); return }

        let slot = c.containerSlot(forCardID: focused) ?? c.activePaneSlot
        let contentHeight = model.dockHeight
        let buffer = FFDockCanvasBuffer.render
        let bottomBuffer = FFDockCanvasBuffer.bottomShadow
        let slotX = slotInWindow.minX + FFDockLayoutContract.outerInset
        let slotWidth = max(120, slotInWindow.width - FFDockLayoutContract.outerInset * 2)
        let bottomOffset = FFDockLayoutContract.dockBottomOffset(
            terminalOpen: c.isTerminalOpen(slot: slot),
            terminalHeight: c.terminalDrawerHeight(slot: slot))
            + (c.activeSlots.contains { c.fileListView(slot: $0)?.needsHorizontalLane == true } ? 16 : 0)
        let expanded = model.state == .expanded
        let dockWidth = expanded ? min(slotWidth, FFDockLayoutContract.maxExpandedDockWidth) : slotWidth
        let dockX = slotX + max(0, (slotWidth - dockWidth) / 2)
        let bodyRect = CGRect(x: buffer, y: bottomBuffer, width: dockWidth, height: contentHeight)
        let frame = CGRect(x: dockX - buffer,
                           y: slotInWindow.minY + bottomOffset - bottomBuffer,
                           width: dockWidth + buffer * 2,
                           height: contentHeight + buffer + bottomBuffer)
        host.apply(frame: frame, bodyRect: bodyRect, cardWidth: slotWidth)
        lastSlotRect = slotInWindow
        host.isDockVisible = true
        isDockVisible = true
    }

    /// 剪贴板里是否有可粘贴的**文件 URL**（W4B-0.10）。
    ///
    /// 用 `canReadObject(forClasses:options:)` 而不是 `pasteboardTypes.contains(...)`：
    /// 前者会问每个类型「你能否解出 NSURL 且是文件 URL」，后者只比对类型名 ——
    /// 从浏览器复制一段文字时，类型里也可能带 `public.url`，那会让粘贴圆钮假亮。
    static func pasteboardHasFileURLs() -> Bool {
        NSPasteboard.general.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true])
    }

    /// 目录卡选中态缩略图：先用**已缓存**图标同步填一版，未命中的再异步回填。
    ///
    /// 为什么必须分两步：`refresh()` 在主线程、每次选中变化都会跑；
    /// 真机上一旦在这里同步调 `NSWorkspace.shared.icon(forFile:)`，
    /// 选 20 个外置卷上的文件就能把主线程卡出半秒（LaunchServices 逐条查询）。
    /// 缓存命中是纯内存查表（微秒级），未命中交给 `fetchWorkspaceIcon` 的后台队列。
    private func fillSelectedThumbnails(for cardID: UUID, files: [FileEntry]) {
        let head = Array(files.prefix(3))
        let paths = head.map(\.path)
        guard !paths.isEmpty else { return }
        let size = FFUnifiedDockMetrics.thumbSize

        // ① 同步：只取缓存，绝不在主线程生成。
        var images: [NSImage] = []
        var missing: [(index: Int, path: String)] = []
        for (index, path) in paths.enumerated() {
            if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: size) {
                images.append(cached)
            } else {
                // 占位：保持数组长度与路径对齐，稍后被异步结果替换。
                images.append(FFDockPlaceholderIcon.image(pointSize: size))
                missing.append((index, path))
            }
        }
        model.updateThumbnails(images, paths: paths)

        guard !missing.isEmpty else { return }

        // ② 异步：逐条回填，回来后校验「焦点卡没换、选中集没变」才写入。
        for item in missing {
            ThumbnailManager.shared.fetchWorkspaceIcon(for: item.path, pointSize: size) { [weak self] image in
                guard let self, let image else { return }
                MainActor.assumeIsolated {
                    // 这两条校验缺一不可：慢盘上取图标可能耗时数秒，
                    // 期间用户完全可能换卡或改选中 —— 写回去就是「A 的图标盖住 B」。
                    guard self.focusedCardID == cardID,
                          self.model.payload.selectedThumbnailPaths == paths else { return }
                    var updated = self.model.payload.selectedThumbnails
                    guard updated.indices.contains(item.index) else { return }
                    updated[item.index] = image
                    self.model.updateThumbnails(updated, paths: paths)
                }
            }
        }
    }

    /// 底坞整体隐退（能力 `.none` / 不在屏 / 查重 0 勾选 / 同步无差异）。
    func hideDock() {
        host.isDockVisible = false
        isDockVisible = false
    }

    // MARK: - 状态推导（纯函数，可单测）

    /// 传统分栏期的「焦点标签」：先认 `activePane` 对应的那一侧，再退回 `activePaneSlot`。
    ///
    /// 为什么不能只看 `activePaneSlot`：`activePane`（面板级活动侧）与 `activePaneSlot`
    /// （物理容器编号）是两个记账，两者在「点设置卡正文」这条路径上会短暂分叉 ——
    /// 面板已经切到右栏，槽位还停在上一次的编号上。只读槽位会拿到**上一张**卡的标签，
    /// 于是底坞能力停在 `.folder` 上（看得见的错位：焦点是设置卡，底坞却还在）。
    static func classicFocusTab(controller c: MainWindowController) -> PaneTabSession? {
        // 先认 `activePane` 的那些槽位（这才是「用户此刻在看哪一栏」），
        // 再退回 `activePaneSlot`（物理容器编号，可能在换栏瞬间还没跟上）。
        let sideSlots = [0, 1, 2].filter { c.side(forSlot: $0) == c.activePane }
        for slot in sideSlots + [c.activePaneSlot] {
            if let tab = c.tabsStore(slot: slot)?.active { return tab }
        }
        return nil
    }

    /// 卡片种类 → 底坞能力。
    static func capability(for kind: FFWorkspaceCardKind) -> FFDockCapability {
        switch kind {
        case .folder: return .folder
        case .search: return .search
        case .dedupWorkbench: return .dedupBatch
        case .folderSync: return .folderSync
        // 预览卡：媒体态走双层（胶片 + 媒体控制），源码态单层。
        case .preview: return .preview(.media)
        case .textEditor: return .preview(.source)
        case .tagManager: return .tagWorkbench
        case .settings, .pluginCenter, .newCard, .welcome, .taskCenter: return .none
        }
    }

    /// 五态判定：互斥优先级（AI > 过滤 > 展开 > 有选中 > 空选）。
    /// 由「新能力 + 是否换了卡」推导底坞状态。
    ///
    /// **W4B-0.11 修复的状态卡死**：旧实现在校验 `focusedCardID` 变更与
    /// `capability.isFolderLike` **之前**，无条件保留 `.aiCommand` / `.filtering` / `.expanded`。
    /// 于是从「展开态目录卡 A」切到查重卡 / 预览卡 / 目录卡 B 时，
    /// 底坞仍然显示 A 的展开面板 —— 状态机被旧卡锁死，只有手动收起才能恢复。
    ///
    /// 现在的判定顺序是有依赖的，不能调换：
    ///   1. 换了卡 → 三种交互态一律作废（它们都是「对着上一张卡做的动作」）；
    ///   2. 新卡不是目录卡 → 同样作废（查重/预览根本没有展开面板这回事）；
    ///   3. 只有「同一张目录卡」才允许保留用户的展开 / 筛选 / AI 态。
    ///
    /// - Parameters:
    ///   - model: 底坞视图模型（读 `state` 与 `payload`）。
    ///   - capability: 新算出的有效能力。
    ///   - cardChanged: 焦点卡是否与上一轮不同。
    static func state(for model: FFBottomDockViewModel,
                      capability: FFDockCapability,
                      cardChanged: Bool = false) -> FFBottomDockState {
        let preserved = model.state
        if model.previewPin != nil, capability == .folder, preserved == .expanded { return .expanded }
        if capability == .search && (!model.payload.hasSelection || preserved != .expanded) {
            return model.payload.hasSelection ? .focusedSelected : .focusedIdle
        }
        let isInteractionState = preserved == .aiCommand
            || preserved == .filtering
            || preserved == .expanded
        if isInteractionState {
            // 换卡或新卡不是目录卡 → 强制退出交互态，按新卡重算。
            if cardChanged || !capability.isFolderLike {
                return capability.isFolderLike
                    ? (model.payload.hasSelection ? .focusedSelected : .focusedIdle)
                    : .focusedIdle
            }
            return preserved
        }
        // 查重 / 同步 / 标签 / 预览不参与目录卡 5 态机器。
        guard capability.isFolderLike else { return .focusedIdle }
        return model.payload.hasSelection ? .focusedSelected : .focusedIdle
    }

    /// 卡片种类 → 载荷。目录卡读活会话，工具卡读盒子。
    static func payload(for kind: FFWorkspaceCardKind,
                        controller: MainWindowController,
                        cardID: UUID,
                        boxes: [UUID: FFDockPayloadBox]) -> FFDockPayload {
        switch kind {
        case .folder:
            let slot = controller.containerSlot(forCardID: cardID) ?? controller.activePaneSlot
            let vm = controller.viewModel(slot: slot)
            var out = FFDockPayload()
            // 智能文件夹的 `.savedSearch` 不是目录 —— 底坞必须显示它所在目录，
            // 否则展开卡会把「报表.savedSearch」当成一个文件夹报项数与可用空间。
            out.directoryPath = SmartFolderDisplay.detailsDirectoryPath(
                path: vm.state.path, smartFolder: vm.state.smartFolder)
            out.directoryName = SmartFolderDisplay.paneTitle(path: vm.state.path,
                                                             smartFolder: vm.state.smartFolder)
            out.itemCount = vm.state.files.count
            out.hasError = (vm.state.error != nil)
            out.diskFreeText = controller.dockDiskFreeText(slot: slot)
            out.selectedFiles = vm.selectedFiles
            // 「移动到…」的可用性：窗口里至少还有一张**别的**目录卡可作目标。
            let otherFolderCards = controller.cardDeck.cards.filter { card in
                guard card.id != cardID, case .folder = card.kind else { return false }
                return true
            }
            out.visibleCardCount = 1 + otherFolderCards.count
            out.hasOtherWritableTarget = !otherFolderCards.isEmpty
            return out
        case .search, .dedupWorkbench, .folderSync, .preview, .textEditor:
            return boxes[cardID]?.payload ?? .empty
        case .tagManager:
            // 标签工作台同样由卡片自己上报（勾选规则数 / 标签数），
            // 不再硬编码空载荷 —— 硬编码等于「勾了也不会浮现底坞」。
            return boxes[cardID]?.payload ?? .empty
        case .settings, .pluginCenter, .newCard, .welcome, .taskCenter:
            return .empty
        }
    }

    // MARK: - 业务出口接线（原地写入同一个回调实例，绝不替换引用）

    private func wire() {
        callbacks.expand = { [weak self] in self?.controller?.dockExpandInspector() }
        callbacks.collapse = { [weak self] in self?.controller?.dockCollapseInspector() }
        callbacks.action = { [weak self] action in self?.controller?.dockPerform(action: action) }
        callbacks.searchAction = { [weak self] target, action in
            self?.controller?.performSearchDockAction(action, target: target)
        }
        callbacks.openAI = { [weak self] in self?.controller?.dockOpenAI() }
        callbacks.closeAI = { [weak self] in self?.controller?.dockCloseAI() }
        callbacks.aiQueryChange = { [weak self] q in self?.controller?.dockAIQueryChange(q) }
        callbacks.aiSubmit = { [weak self] q in self?.controller?.dockAISubmit(q) }
        callbacks.aiRule = { [weak self] action in self?.controller?.dockRunQuickOrganize(action) }
        callbacks.filterChange = { [weak self] q in self?.controller?.dockFilterChange(q) }
        callbacks.filterPromote = { [weak self] in self?.controller?.dockFilterPromote() }
        callbacks.filterDismiss = { [weak self] in self?.controller?.dockFilterDismiss() }
        callbacks.moveTo = { [weak self] target in self?.controller?.dockMoveTo(target) }
        callbacks.chooseFolder = { [weak self] in self?.controller?.dockChooseFolder() }
        callbacks.killSwitch = { [weak self] in self?.controller?.dockKillSwitch() }
        callbacks.openPreviewCard = { [weak self] paths, index in
            self?.controller?.dockOpenPreviewCard(paths: paths, index: index)
        }
        callbacks.rename = { [weak self] name in self?.controller?.dockRenameSelected(to: name) }
        callbacks.toggleTag = { [weak self] hex in self?.controller?.dockToggleTag(hex) }
        callbacks.commitComment = { [weak self] text in self?.controller?.dockCommitComment(text) }
        callbacks.thumbEdgeChange = { [weak self] edge in
            guard let self else { return }
            self.model.inspectorThumbEdge = edge
            Defaults[.inspectorThumbEdge] = Double(edge)
            self.controller?.refreshDockInspectorContent()
        }
        callbacks.trashMarked = { [weak self] in self?.controller?.dockTrashMarked() }
        callbacks.syncCompare = { [weak self] in self?.controller?.dockSyncCompare() }
        callbacks.syncExecute = { [weak self] in self?.controller?.dockSyncExecute() }
        callbacks.tagRun = { [weak self] in self?.controller?.dockTagRun() }
        callbacks.tagDelete = { [weak self] in self?.controller?.dockTagDelete() }
        callbacks.previewStep = { [weak self] delta in self?.controller?.dockPreviewStep(delta) }
        callbacks.previewToggleFilmstrip = { [weak self] in self?.controller?.dockToggleFilmstrip() }
        callbacks.previewRotate = { [weak self] in self?.controller?.dockRotatePreview() }
        callbacks.previewOpenExternal = { [weak self] in self?.controller?.dockOpenPreviewExternal() }
    }
}
