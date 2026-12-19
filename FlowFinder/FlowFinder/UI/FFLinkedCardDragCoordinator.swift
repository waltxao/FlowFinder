import AppKit

/// 02 终极返工：跨全应用窗口的唯一拖拽调度器（药丸入口与卡片空白头部入口等价）。
@MainActor
final class FFLinkedCardDragCoordinator {
    static let shared = FFLinkedCardDragCoordinator()
    static let liftThreshold: CGFloat = 8
    static let railExitThreshold: CGFloat = 36
    static let verticalIntentThreshold: CGFloat = 64
    private enum EntryKind { case pill, card }
    private var entryKind: EntryKind = .pill

    let overlayPanel = FFLiftedCardOverlayPanel.shared
    private(set) var isDragging = false
    private(set) var isOffTrack = false
    private(set) var draggedCardID: UUID?
    private(set) var sourcePillID: String?
    private(set) var draggedTitle = ""
    private(set) var draggedIcon: FFIconName = .folder
    private(set) weak var sourceWindow: NSWindow?
    private(set) weak var sourceController: MainWindowController?
    private(set) weak var sourceRail: FFPillRailView?
    private(set) weak var sourceDeck: FFCardDeckStageController?
    private(set) weak var targetController: MainWindowController?
    private(set) var pillGhostIndex: Int?
    private(set) var cardGhostIndex: Int?
    private(set) var dropStatus: FFLinkedDropStatus = .reorder
    private(set) var hiddenShellWindow: NSWindow?
    private(set) weak var pendingCloseWindow: NSWindow?
    private weak var lastTargetRail: FFPillRailView?
    private weak var lastTargetDeck: FFCardDeckStageController?
    private var dragStartScreenPoint: NSPoint = .zero
    private var snapshotImage: NSImage?
    private(set) var snapshotCaptured = false
    private(set) var lastDeferredCloseCompletedForTesting = false
    private var savedShellAlpha: CGFloat = 1
    private var savedShellIgnoresMouse = false
    private var keyMonitor: Any?
    private var dragEventMonitors: [Any] = []
    private var resignObserver: NSObjectProtocol?

    private init() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated { self?.cancel() }
            }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        dragEventMonitors.forEach { NSEvent.removeMonitor($0) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    /// 拖拽事件所有权上提到协调器：即使源药丸视图被重建/移除，也能收到拖拽与松手。
    private func installDragEventMonitors() {
        removeDragEventMonitors()
        let localDrag = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.isDragging else { return }
                let point = event.window?.convertPoint(toScreen: event.locationInWindow)
                    ?? NSEvent.mouseLocation
                self.update(screenPoint: point)
            }
            return event
        }
        let localUp = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.isDragging else { return }
                let point = event.window?.convertPoint(toScreen: event.locationInWindow)
                    ?? NSEvent.mouseLocation
                self.finish(screenPoint: point)
            }
            return event
        }
        let globalDrag = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isDragging else { return }
                self.update(screenPoint: NSEvent.mouseLocation)
            }
        }
        let globalUp = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isDragging else { return }
                self.finish(screenPoint: NSEvent.mouseLocation)
            }
        }
        dragEventMonitors = [localDrag, localUp, globalDrag, globalUp].compactMap { $0 }
    }

    private func removeDragEventMonitors() {
        dragEventMonitors.forEach { NSEvent.removeMonitor($0) }
        dragEventMonitors.removeAll()
    }

    // MARK: - 入口 A：顶栏药丸

    @discardableResult
    func begin(fromPill pillID: String, title: String, icon: FFIconName = .folder,
               isLocked: Bool = false, screenPoint: NSPoint,
               sourceRail: FFPillRailView?,
               sourceController: MainWindowController? = nil,
               sourceWindow: NSWindow? = nil) -> Bool {
        if isLocked {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            return false
        }
        let window = sourceWindow ?? sourceRail?.window
        let controller = sourceController ?? (window?.windowController as? MainWindowController)
        let cardID = UUID(uuidString: pillID)
        if let controller, let cardID {
            controller.prepareCardForLinkedDrag(cardID)
        }
        entryKind = .pill
        beginCommon(cardID: cardID, pillID: pillID, title: title, icon: icon,
                    screenPoint: screenPoint, sourceRail: sourceRail ?? controller?.globalTopBar?.pillRail,
                    sourceController: controller, sourceWindow: window)
        return true
    }

    // MARK: - 入口 B：舞台卡片空白头部

    @discardableResult
    func begin(fromCard cardID: UUID, title: String, icon: FFIconName = .folder,
               isLocked: Bool = false, screenPoint: NSPoint,
               sourceController: MainWindowController? = nil,
               sourceWindow: NSWindow? = nil) -> Bool {
        if isLocked {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            return false
        }
        let controller = sourceController ?? (sourceWindow?.windowController as? MainWindowController)
        let window = sourceWindow ?? controller?.window
        entryKind = .card
        beginCommon(cardID: cardID, pillID: cardID.uuidString, title: title, icon: icon,
                    screenPoint: screenPoint, sourceRail: controller?.globalTopBar?.pillRail,
                    sourceController: controller, sourceWindow: window)
        return true
    }

    private func beginCommon(cardID: UUID?, pillID: String, title: String, icon: FFIconName,
                             screenPoint: NSPoint, sourceRail: FFPillRailView?,
                             sourceController: MainWindowController?,
                             sourceWindow: NSWindow?) {
        if isDragging { cancel() }
        pendingCloseWindow = nil
        lastDeferredCloseCompletedForTesting = false
        draggedCardID = cardID
        sourcePillID = pillID
        draggedTitle = title
        draggedIcon = icon
        self.sourceRail = sourceRail
        self.sourceController = sourceController
        self.sourceWindow = sourceWindow ?? sourceController?.window
        sourceDeck = sourceController?.cardDeck
        dragStartScreenPoint = screenPoint
        snapshotImage = nil
        snapshotCaptured = false
        isDragging = true
        installDragEventMonitors()
        isOffTrack = false
        dropStatus = .reorder
        pillGhostIndex = nil
        cardGhostIndex = nil
        FFTooltipWidget.shared.hideImmediately()
        sourceRail?.setLinkedLiftedOriginPill(pillID)
        sourceDeck?.setLinkedLiftedOriginCard(cardID)
        installSingleCardHiddenShellIfNeeded()
        update(screenPoint: screenPoint)
    }

    // MARK: - 阶段 A / 阶段 B 统一状态机

    func update(screenPoint: NSPoint) {
        guard isDragging else { return }
        let hasSourceContext = sourceController != nil || sourceWindow != nil || sourceRail != nil
        let target = hasSourceContext ? targetController(at: screenPoint) : nil
        let targetWindow = target?.window
        let insideTargetWindow = targetWindow?.frame.contains(screenPoint) ?? false
        let sameSource = target != nil && target === sourceController
        let railDistance = distanceFromSourceRail(screenPoint)
        // 图 A（2026-12-18 用户裁定）：只保留「窗内排序 / 跨窗合并 / 拖出独立成窗」三态，
        // 64pt 左右边缘分屏已彻底下线，不再打断阶段 A 的水平重排判定。
        let stageA = entryKind == .pill && sameSource && insideTargetWindow
            && sourceRail != nil && railDistance <= Self.railExitThreshold

        if targetController !== target {
            clearTargetGhosts()
            targetController = target
        }

        if stageA, let target {
            // 阶段 A：窗内水平重排——无浮层、无假虚线，主舞台保持稳定真卡。
            isOffTrack = false
            dropStatus = .reorder
            overlayPanel.hide()
            overlayPanel.hideEdgeHint()
            if let controller = sourceController, let id = draggedCardID {
                controller.restoreLinkedDetachPreview(for: id)
            }
            sourceDeck?.restoreLinkedDetachOriginCard()
            lastTargetRail?.setLinkedInsertionIndex(nil)
            let index = insertionIndex(for: screenPoint, in: target)
            let ghostCardIndex = min(index, max(0, target.cardDeck.cards.count - 1))
            cardGhostIndex = ghostCardIndex
            pillGhostIndex = ghostCardIndex
            sourceRail?.setLinkedDragStage(pillID: sourcePillID,
                                           offsetX: screenPoint.x - dragStartScreenPoint.x,
                                           targetIndex: index)
            sourceRail?.setLinkedPillGhostIndex(index)
            sourceDeck?.setLinkedCardGhostIndex(ghostCardIndex)
            return
        }

        // 阶段 B：离轨 / 64pt 边缘拆分 / 跨窗合并 / 窗外撕离。
        isOffTrack = true
        if entryKind == .pill {
            sourceRail?.setLinkedDragStage(pillID: nil, offsetX: 0, targetIndex: nil)
            sourceRail?.setLinkedInsertionIndex(nil)
        }
        sourceRail?.setLinkedPillGhostIndex(nil)
        if let target, insideTargetWindow {
            let index = insertionIndex(for: screenPoint, in: target)
            let ghostCardIndex = min(index, max(0, target.cardDeck.cards.count - 1))
            cardGhostIndex = ghostCardIndex
            pillGhostIndex = ghostCardIndex
            if target !== sourceController {
                dropStatus = .mergeWindow
                let targetRail = target.globalTopBar?.pillRail
                targetRail?.setLinkedInsertionIndex(index)
                lastTargetRail = targetRail
                target.cardDeck.setLinkedCardGhostIndex(ghostCardIndex)
                lastTargetDeck = target.cardDeck
                if entryKind == .card { sourceRail?.setLinkedDragStage(pillID: nil, offsetX: 0, targetIndex: nil) }
            } else {
                // 长廊模型：源窗内只按插入槽位落位，不再做 64pt 左右边缘分屏。
                dropStatus = .reorder
                sourceRail?.setLinkedDragStage(pillID: nil, offsetX: 0, targetIndex: nil)
                sourceRail?.setLinkedInsertionIndex(index)
                sourceDeck?.setLinkedCardGhostIndex(ghostCardIndex)
                lastTargetRail?.setLinkedInsertionIndex(nil)
            }
        } else {
            cardGhostIndex = nil
            pillGhostIndex = nil
            dropStatus = .tearOff
            clearTargetGhosts()
        }
        overlayPanel.hideEdgeHint()
        captureSnapshotIfNeeded()
        if let cardID = draggedCardID {
            sourceDeck?.setLinkedLiftedOriginCard(cardID)
            if let controller = sourceController {
                controller.beginLinkedDetachPreview(for: cardID)
            } else {
                sourceDeck?.beginLinkedDetachOriginCard(cardID)
            }
        }
        if entryKind == .card {
            sourceRail?.setLinkedPillGhostIndex(indexForGhost(sourcePoint: screenPoint))
        }
        overlayPanel.show(snapshot: snapshotImage, screenPoint: screenPoint,
                          title: draggedTitle, icon: draggedIcon, status: dropStatus)
    }

    private func indexForGhost(sourcePoint: NSPoint) -> Int? {
        if dropStatus == .reorder { return cardGhostIndex ?? pillGhostIndex }
        if dropStatus == .mergeWindow { return cardGhostIndex ?? pillGhostIndex }
        return nil
    }

    private func distanceFromSourceRail(_ screenPoint: NSPoint) -> CGFloat {
        guard let rail = sourceRail, let window = rail.window else { return .greatestFiniteMagnitude }
        let rect = window.convertToScreen(rail.convert(rail.bounds, to: nil))
        if screenPoint.y < rect.minY { return rect.minY - screenPoint.y }
        if screenPoint.y > rect.maxY { return screenPoint.y - rect.maxY }
        return 0
    }

    private func captureSnapshotIfNeeded() {
        guard !snapshotCaptured, let id = draggedCardID, let controller = sourceController else { return }
        controller.prepareCardForLinkedDrag(id)
        let deck = controller.cardDeck
        guard let view = deck.cardView(for: id),
              view.bounds.width > 1, view.bounds.height > 1 else { return }
        let path = controller.cardDirectoryPath(id)
        guard let image = FFCardSnapshotCache.shared.capture(view, id: id, path: path),
              image.size.width > 0, image.size.height > 0 else { return }
        snapshotImage = image
        snapshotCaptured = true
    }

    private func targetController(at screenPoint: NSPoint) -> MainWindowController? {
        // 指针仍在源窗口内时优先归源窗口：避免测试/多窗重叠场景里旧窗口抢占边缘命中。
        if let source = sourceController, let sw = source.window,
           sw !== hiddenShellWindow, sw.frame.contains(screenPoint) {
            return source
        }
        for window in NSApp.windows {
            if window === hiddenShellWindow { continue }
            guard let controller = window.windowController as? MainWindowController else { continue }
            if window.frame.contains(screenPoint) { return controller }
        }
        return nil
    }

    /// 目标插入下标：优先全量 pillRail.pillViews（覆盖所有非首屏药丸），再回退舞台可见卡。
    private func insertionIndex(for screenPoint: NSPoint, in controller: MainWindowController) -> Int {
        guard let window = controller.window else { return 0 }
        if let rail = controller.globalTopBar?.pillRail, !rail.pillViews.isEmpty {
            var index = 0
            for pill in rail.pillViews {
                let screen = window.convertToScreen(rail.convert(pill.frame, to: nil))
                if screenPoint.x > screen.midX { index += 1 }
            }
            return min(max(index, 0), rail.pillViews.count)
        }
        let cards = controller.cardDeck.visibleCardViews
        var index = 0
        for card in cards {
            let rect = window.convertToScreen(card.convert(card.bounds, to: nil))
            if screenPoint.x > rect.midX { index += 1 }
        }
        return min(max(index, 0), cards.count)
    }

    // MARK: - 单卡隐壳 / 跨窗合并 / 取消

    private func installSingleCardHiddenShellIfNeeded() {
        guard let controller = sourceController, let window = sourceWindow else { return }
        let singleCardWindow = controller.cardDeck.cards.count <= 1
            || controller.totalLiveCardCount <= 1
        guard singleCardWindow else { return }
        savedShellAlpha = window.alphaValue
        savedShellIgnoresMouse = window.ignoresMouseEvents
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        hiddenShellWindow = window
    }

    private func restoreHiddenShell() {
        if let window = hiddenShellWindow {
            window.alphaValue = savedShellAlpha
            window.ignoresMouseEvents = savedShellIgnoresMouse
        }
        hiddenShellWindow = nil
    }

    func finish(screenPoint: NSPoint) {
        guard isDragging else { return }
        update(screenPoint: screenPoint)
        let status = dropStatus
        let target = targetController
        let source = sourceController
        let cardID = draggedCardID
        let originalCardID = draggedCardID
        let pillID = sourcePillID
        let targetIndex = cardGhostIndex
        if status == .mergeWindow, let target, let source, target !== source {
            source.finishLinkedDetachPreview()
            var remaining = 0
            if let cardID, let detached = source.detachSession(withID: cardID) {
                target.adoptDetachedSession(detached.session, at: targetIndex)
                remaining = detached.remaining
            } else {
                if let fallback = source.leftTabsStore?.tabs.first(where: { !$0.isPlaceholder }) {
                    target.adoptDetachedSession(fallback, at: targetIndex)
                }
                remaining = source.cardDeck.cards.count > 1 ? 1 : 0
            }
            let sourceWindow = source.window
            restoreHiddenShell()
            cleanup(restoreSourceLayout: false)
            if remaining <= 0, let sourceWindow {
                sourceWindow.orderOut(nil)
                pendingCloseWindow = sourceWindow
                DispatchQueue.main.async { [weak sourceWindow, weak self] in
                    sourceWindow?.close()
                    MainActor.assumeIsolated {
                        self?.lastDeferredCloseCompletedForTesting = true
                    }
                }
            }
            return
        }
        if status == .reorder, let source, let pillID {
            restoreHiddenShell()
            if let originalCardID {
                source.restoreLinkedDetachPreview(for: originalCardID)
            }
            sourceDeck?.restoreLinkedDetachOriginCard()
            source.reorderPill(pillID, to: targetIndex ?? 0)
            cleanup(restoreSourceLayout: false)
            return
        }
        if status == .tearOff, let source, let cardID {
            restoreHiddenShell()
            source.finishLinkedDetachPreview()
            sourceDeck?.restoreLinkedDetachOriginCard()
            source.handleCardTearOff(cardID, at: screenPoint)
            cleanup(restoreSourceLayout: false)
            return
        }
        restoreHiddenShell()
        cleanup(restoreSourceLayout: true)
    }

    func cancel() {
        guard isDragging else { return }
        restoreHiddenShell()
        cleanup(restoreSourceLayout: true)
    }

    private func clearTargetGhosts() {
        lastTargetRail?.setLinkedInsertionIndex(nil)
        lastTargetRail?.setLinkedPillGhostIndex(nil)
        lastTargetDeck?.setLinkedCardGhostIndex(nil)
        lastTargetRail = nil
        lastTargetDeck = nil
    }

    private func cleanup(restoreSourceLayout: Bool) {
        let originalID = draggedCardID
        removeDragEventMonitors()
        sourceRail?.setLinkedLiftedOriginPill(nil)
        sourceRail?.setLinkedPillGhostIndex(nil)
        sourceRail?.setLinkedDragStage(pillID: nil, offsetX: 0, targetIndex: nil)
        sourceRail?.setLinkedInsertionIndex(nil)
        sourceRail?.clearDragInteractionState()
        sourceDeck?.setLinkedLiftedOriginCard(nil)
        sourceDeck?.setLinkedCardGhostIndex(nil)
        if restoreSourceLayout {
            if let originalID { sourceController?.restoreLinkedDetachPreview(for: originalID) }
            sourceDeck?.restoreLinkedDetachOriginCard()
        } else {
            sourceController?.finishLinkedDetachPreview()
            sourceDeck?.clearLinkedDetachOriginCardWithoutRestore()
        }
        clearTargetGhosts()
        overlayPanel.hide()
        isDragging = false
        isOffTrack = false
        draggedCardID = nil
        sourcePillID = nil
        draggedTitle = ""
        sourceWindow = nil
        sourceController = nil
        sourceRail = nil
        sourceDeck = nil
        targetController = nil
        pillGhostIndex = nil
        cardGhostIndex = nil
        dropStatus = .reorder
        dragStartScreenPoint = .zero
        snapshotImage = nil
        snapshotCaptured = false
    }

    // MARK: - 测试钩子

    var isDraggingForTesting: Bool { isDragging }
    var isOffTrackForTesting: Bool { isOffTrack }
    var pillGhostIndexForTesting: Int? { pillGhostIndex }
    var cardGhostIndexForTesting: Int? { cardGhostIndex }
    var dropStatusForTesting: FFLinkedDropStatus { dropStatus }
    var hiddenShellWindowForTesting: NSWindow? { hiddenShellWindow }
    var pendingCloseWindowForTesting: NSWindow? { pendingCloseWindow }
    var overlayPanelForTesting: FFLiftedCardOverlayPanel { overlayPanel }
    var snapshotImageForTesting: NSImage? { snapshotImage }
    var snapshotPixelSizeForTesting: NSSize {
        guard let rep = snapshotImage?.representations.first else { return .zero }
        return NSSize(width: max(rep.pixelsWide, Int(snapshotImage?.size.width ?? 0)),
                      height: max(rep.pixelsHigh, Int(snapshotImage?.size.height ?? 0)))
    }
    func handleEscapeForTesting() { cancel() }
    func handleResignActiveForTesting() { cancel() }
}
