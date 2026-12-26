import AppKit
import SwiftUI
import Defaults

// MARK: - 04-4 菜单栏快捷浮窗（不抢前台焦点、悬停/点击/拖入三触发、暂存篮 + 快捷目录双标签）

/// 顶部菜单栏快捷浮窗控制器。
///
/// 设计要点：
/// 1. 使用 `NSStatusBar.system.statusItem` + 无边框 `NSPanel(.nonactivatingPanel)`，
///    悬停展开或拖文件进微信/邮件等前台应用时**绝不抢占焦点**；
/// 2. 触发：点击固定/收起、悬停 250ms 展开 + 移出 320ms 宽限收起、拖入文件 0ms 瞬开；
/// 3. 与主窗共享 `FFDropStackStore.shared`，双向 1:1 实时同步；
/// 4. 测试宿主与自动化巡检下绝不启动，避免污染菜单栏。
@MainActor
final class FFMenuBarShelfController: NSObject {

    static let shared = FFMenuBarShelfController()

    private static let hoverOpenDelay: TimeInterval = 0.25
    private static let hoverCloseGrace: TimeInterval = 0.32
    private static let panelWidth: CGFloat = 336
    private static let panelHeight: CGFloat = 420
    private static let dropZoneWidth: CGFloat = 248
    private static let dropZoneHeight: CGFloat = 76
    private static let popoverInnerPadding: CGFloat = 8
    private static let shadowInset: CGFloat = 30

    private var statusItem: NSStatusItem?
    private var triggerView: FFMenuBarStatusTriggerView?
    private var panel: FFNonActivatingShelfPanel?
    private var dropZonePanel: FFNonActivatingShelfPanel?
    private let viewModel = FFMenuBarShelfViewModel()
    private let dropZoneState = FFMenuBarDropZoneState()

    private var hoverOpenWork: DispatchWorkItem?
    private var hoverCloseWork: DispatchWorkItem?
    private var dropZoneDismissWork: DispatchWorkItem?
    private var dragReleaseTimer: Timer?
    private var dropZoneConfirmed = false
    private var lastDragPasteboardChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var isPinned = false
    private var isPointerInTrigger = false
    private var isPointerInPanel = false

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var globalDragMonitor: Any?
    private var localDragMonitor: Any?
    private var stackObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?

    private override init() {
        super.init()
    }

    // MARK: - 生命周期

    func startIfEnabled() {
        installObserversIfNeeded()
        if Defaults[.menuBarShelfEnabled] {
            installStatusItemIfNeeded()
            updateStatusBadge()
        } else {
            removeStatusItem()
        }
    }

    func stop() {
        cancelTimers()
        dismissPanel()
        dismissDropZonePanel()
        removeStatusItem()
        if let stackObserver {
            NotificationCenter.default.removeObserver(stackObserver)
            self.stackObserver = nil
        }
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
    }

    private func installObserversIfNeeded() {
        if stackObserver == nil {
            stackObserver = NotificationCenter.default.addObserver(
                forName: FFDropStackStore.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.viewModel.reloadDropStack()
                    self?.updateStatusBadge()
                }
            }
        }
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if Defaults[.menuBarShelfEnabled] {
                        self.installStatusItemIfNeeded()
                        self.updateStatusBadge()
                    } else {
                        self.dismissPanel()
                        self.removeStatusItem()
                    }
                }
            }
        }
    }

    private func installStatusItemIfNeeded() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.toolTip = "FlowFinder 快捷浮窗（点击固定 / 悬停展开 / 拖入文件暂存）"

            let overlay = FFMenuBarStatusTriggerView(frame: button.bounds)
            overlay.autoresizingMask = [.width, .height]
            overlay.onMouseEntered = { [weak self] in self?.handleTriggerMouseEntered() }
            overlay.onMouseExited = { [weak self] in self?.handleTriggerMouseExited() }
            overlay.onClicked = { [weak self] in self?.handleTriggerClicked() }
            overlay.onDragEntered = { [weak self] in self?.handleTriggerDragEntered() }
            overlay.onFilesDropped = { [weak self] urls in self?.handleFilesDropped(urls) }
            button.addSubview(overlay)
            triggerView = overlay
        }
        statusItem = item
        updateStatusBadge()
        installGlobalDragMonitors()
    }

    private func removeStatusItem() {
        removeGlobalDragMonitors()
        dismissDropZonePanel()
        triggerView?.removeFromSuperview()
        triggerView = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateStatusBadge() {
        guard let button = statusItem?.button else { return }
        let count = FFDropStackStore.shared.count
        let symbol = count > 0 ? "tray.and.arrow.down.fill" : "tray.and.arrow.down"
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "FlowFinder 暂存篮")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.contentTintColor = nil
        button.image = image
        button.title = count > 0 ? " \(count)" : ""
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    }

    // MARK: - 触发状态机（点击固定 / 250ms 悬停展开 / 320ms 移出宽限 / 0ms 拖入瞬开）

    private func handleTriggerClicked() {
        cancelTimers()
        if panel?.isVisible == true && isPinned {
            dismissPanel()
        } else {
            isPinned = true
            presentPanel(preferredTab: nil)
        }
    }

    private func handleTriggerMouseEntered() {
        isPointerInTrigger = true
        hoverCloseWork?.cancel()
        hoverCloseWork = nil
        guard Defaults[.menuBarShelfHoverEnabled] else { return }
        guard panel?.isVisible != true else { return }

        hoverOpenWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.isPointerInTrigger else { return }
                self.isPinned = false
                self.presentPanel(preferredTab: nil)
            }
        }
        hoverOpenWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverOpenDelay, execute: work)
    }

    private func handleTriggerMouseExited() {
        isPointerInTrigger = false
        hoverOpenWork?.cancel()
        hoverOpenWork = nil
        scheduleHoverCloseIfNeeded()
    }

    private func handleTriggerDragEntered() {
        cancelTimers()
        dismissDropZonePanel()
        presentPanel(preferredTab: .dropStack)
    }

    private func handleFilesDropped(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let items = urls.map { url -> FFDropStackItem in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return FFDropStackItem(url: url, isDirectory: isDir.boolValue)
        }
        FFDropStackStore.shared.add(contentsOf: items)
        viewModel.reloadDropStack()
        updateStatusBadge()
        presentPanel(preferredTab: .dropStack)
    }

    private func handlePanelMouseEntered() {
        isPointerInPanel = true
        hoverCloseWork?.cancel()
        hoverCloseWork = nil
    }

    private func handlePanelMouseExited() {
        isPointerInPanel = false
        scheduleHoverCloseIfNeeded()
    }

    private func scheduleHoverCloseIfNeeded() {
        guard panel?.isVisible == true, !isPinned, !viewModel.isDraggingOut else { return }
        guard !isPointerInTrigger && !isPointerInPanel else { return }
        hoverCloseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.isPinned, !self.viewModel.isDraggingOut,
                      !self.isPointerInTrigger, !self.isPointerInPanel else { return }
                self.dismissPanel()
            }
        }
        hoverCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverCloseGrace, execute: work)
    }

    private func cancelTimers() {
        hoverOpenWork?.cancel()
        hoverOpenWork = nil
        hoverCloseWork?.cancel()
        hoverCloseWork = nil
    }

    // MARK: - 浮窗展示与关闭

    private func presentPanel(preferredTab: FFMenuBarShelfViewModel.Tab?) {
        _ = FFDropStackStore.shared.resolveItems()
        viewModel.prepareForOpen(preferredTab: preferredTab)
        viewModel.isPinned = isPinned
        viewModel.onTogglePin = { [weak self] in
            guard let self else { return }
            self.isPinned.toggle()
            self.viewModel.isPinned = self.isPinned
        }
        viewModel.onOpenMainWindow = { [weak self] path in
            self?.dismissPanel()
            (NSApp.delegate as? AppDelegate)?.showOrCreateMainWindow(openingPath: path)
        }
        viewModel.onQuitApp = {
            NSApp.terminate(nil)
        }
        viewModel.onDragStateChanged = { [weak self] dragging in
            guard let self else { return }
            if !dragging {
                self.scheduleHoverCloseIfNeeded()
            }
        }

        let targetFrame = computePanelFrame()
        if let existing = panel {
            existing.setFrame(targetFrame, display: true)
            existing.orderFrontRegardless()
            installDismissMonitors()
            return
        }

        let newPanel = FFNonActivatingShelfPanel(contentRect: targetFrame)
        let container = FFMenuBarShelfHoverContainerView(frame: NSRect(origin: .zero, size: targetFrame.size))
        container.onMouseEntered = { [weak self] in self?.handlePanelMouseEntered() }
        container.onMouseExited = { [weak self] in self?.handlePanelMouseExited() }

        let root = FFGlassPopover(anchorSide: .below) {
            FFMenuBarShelfView(model: self.viewModel)
                .frame(width: Self.panelWidth, height: Self.panelHeight)
        }
        .padding(Self.shadowInset)

        let hosting = NSHostingView(rootView: root)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        newPanel.contentView = container
        panel = newPanel
        newPanel.orderFrontRegardless()
        installDismissMonitors()
    }

    func dismissPanel() {
        cancelTimers()
        isPinned = false
        viewModel.isPinned = false
        isPointerInPanel = false
        panel?.orderOut(nil)
        removeDismissMonitors()
    }

    private func computePanelFrame() -> NSRect {
        let totalW = Self.panelWidth + Self.popoverInnerPadding * 2 + Self.shadowInset * 2
        let totalH = Self.panelHeight + Self.popoverInnerPadding * 2 + Self.shadowInset * 2
        guard let button = statusItem?.button,
              let buttonWindow = button.window else {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            return NSRect(x: screen.maxX - totalW - 12,
                          y: screen.maxY - totalH - 4,
                          width: totalW,
                          height: totalH)
        }
        let buttonScreenRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(buttonScreenRect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = buttonScreenRect.midX - totalW / 2
        x = min(max(x, visible.minX + 4), max(visible.minX + 4, visible.maxX - totalW - 4))
        let y = buttonScreenRect.minY - totalH + Self.shadowInset - 4
        return NSRect(x: x, y: max(visible.minY + 4, y), width: totalW, height: totalH)
    }

    private func installDismissMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let panel = self.panel, panel.isVisible else { return }
                    let point = NSEvent.mouseLocation
                    if panel.frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset).contains(point) { return }
                    if let button = self.statusItem?.button,
                       let bw = button.window,
                       bw.convertToScreen(button.convert(button.bounds, to: nil)).contains(point) {
                        return
                    }
                    self.dismissPanel()
                }
            }
        }
        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53, self?.panel?.isVisible == true {
                    self?.dismissPanel()
                    return nil
                }
                return event
            }
        }
    }

    private func removeDismissMonitors() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    // MARK: - 全局拖动文件自动弹出「拖拽到这里放入暂存篮」

    private func installGlobalDragMonitors() {
        lastDragPasteboardChangeCount = NSPasteboard(name: .drag).changeCount
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if globalDragMonitor == nil {
            globalDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
                let type = event.type
                Task { @MainActor in
                    self?.handleObservedDragEvent(type)
                }
            }
        }
        if localDragMonitor == nil {
            localDragMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                let type = event.type
                Task { @MainActor in
                    self?.handleObservedDragEvent(type)
                }
                return event
            }
        }
    }

    private func removeGlobalDragMonitors() {
        if let globalDragMonitor {
            NSEvent.removeMonitor(globalDragMonitor)
            self.globalDragMonitor = nil
        }
        if let localDragMonitor {
            NSEvent.removeMonitor(localDragMonitor)
            self.localDragMonitor = nil
        }
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = nil
    }

    private func handleObservedDragEvent(_ type: NSEvent.EventType) {
        let pasteboard = NSPasteboard(name: .drag)
        switch type {
        case .leftMouseDown:
            // 记录按下瞬间拖拽剪贴板的 changeCount；只有本次拖动真正写入了新文件项才会递增，
            // 拖窗口/框选/拖文字不会改写 .drag 剪贴板，彻底杜绝历史残留误触发。
            lastDragPasteboardChangeCount = pasteboard.changeCount
        case .leftMouseDragged:
            let currentCount = pasteboard.changeCount
            guard currentCount != lastDragPasteboardChangeCount else { return }
            if viewModel.isDraggingOut {
                lastDragPasteboardChangeCount = currentCount
                return
            }
            guard panel?.isVisible != true else {
                lastDragPasteboardChangeCount = currentCount
                return
            }
            guard dropZonePanel?.isVisible != true else { return }
            let hasFileURLs = pasteboard.canReadObject(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            )
            lastDragPasteboardChangeCount = currentCount
            guard hasFileURLs else { return }
            presentDropZonePanel()
        case .leftMouseUp:
            lastDragPasteboardChangeCount = pasteboard.changeCount
            scheduleDropZoneDismissAfterRelease()
        default:
            break
        }
    }

    private func presentDropZonePanel() {
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneConfirmed = false
        dropZoneState.isHovered = false
        dropZoneState.droppedCount = nil

        let targetFrame = computeDropZoneFrame()
        if let existing = dropZonePanel {
            existing.setFrame(targetFrame, display: true)
            existing.orderFrontRegardless()
            startDragReleaseWatchdog()
            return
        }

        let newPanel = FFNonActivatingShelfPanel(contentRect: targetFrame)
        let container = FFMenuBarDropZoneContainerView(frame: NSRect(origin: .zero, size: targetFrame.size))
        container.onHoverChanged = { [weak self] hovered in
            self?.dropZoneState.isHovered = hovered
        }
        container.onFilesDropped = { [weak self] urls in
            self?.handleDropZoneFilesDropped(urls)
        }

        let root = FFGlassPopover(anchorSide: .below) {
            FFMenuBarDropZoneView(state: self.dropZoneState)
                .frame(width: Self.dropZoneWidth, height: Self.dropZoneHeight)
        }
        .padding(Self.shadowInset)

        let hosting = NSHostingView(rootView: root)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        newPanel.contentView = container
        dropZonePanel = newPanel
        newPanel.orderFrontRegardless()
        startDragReleaseWatchdog()
    }

    private func computeDropZoneFrame() -> NSRect {
        let totalW = Self.dropZoneWidth + Self.popoverInnerPadding * 2 + Self.shadowInset * 2
        let totalH = Self.dropZoneHeight + Self.popoverInnerPadding * 2 + Self.shadowInset * 2
        guard let button = statusItem?.button,
              let buttonWindow = button.window else {
            let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            return NSRect(x: screen.maxX - totalW - 12,
                          y: screen.maxY - totalH - 4,
                          width: totalW,
                          height: totalH)
        }
        let buttonScreenRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(buttonScreenRect) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = buttonScreenRect.midX - totalW / 2
        x = min(max(x, visible.minX + 4), max(visible.minX + 4, visible.maxX - totalW - 4))
        let y = buttonScreenRect.minY - totalH + Self.shadowInset - 4
        return NSRect(x: x, y: max(visible.minY + 4, y), width: totalW, height: totalH)
    }

    private func startDragReleaseWatchdog() {
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.dropZonePanel?.isVisible == true else {
                    self.dragReleaseTimer?.invalidate()
                    self.dragReleaseTimer = nil
                    return
                }
                if (NSEvent.pressedMouseButtons & 1) == 0 {
                    self.scheduleDropZoneDismissAfterRelease()
                }
            }
        }
    }

    private func scheduleDropZoneDismissAfterRelease() {
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = nil
        guard dropZonePanel?.isVisible == true, !dropZoneConfirmed else { return }
        dropZoneDismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, !self.dropZoneConfirmed else { return }
                self.dismissDropZonePanel()
            }
        }
        dropZoneDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func handleDropZoneFilesDropped(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let items = urls.map { url -> FFDropStackItem in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return FFDropStackItem(url: url, isDirectory: isDir.boolValue)
        }
        FFDropStackStore.shared.add(contentsOf: items)
        viewModel.reloadDropStack()
        updateStatusBadge()

        dropZoneConfirmed = true
        dropZoneState.isHovered = false
        dropZoneState.droppedCount = urls.count
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = nil
        dropZoneDismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.dismissDropZonePanel()
            }
        }
        dropZoneDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
    }

    private func dismissDropZonePanel() {
        dragReleaseTimer?.invalidate()
        dragReleaseTimer = nil
        dropZoneDismissWork?.cancel()
        dropZoneDismissWork = nil
        dropZoneConfirmed = false
        dropZoneState.isHovered = false
        dropZoneState.droppedCount = nil
        dropZonePanel?.orderOut(nil)
    }
}

// MARK: - 无焦点激活面板（绝不打断微信等前台软件）

private final class FFNonActivatingShelfPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - 状态栏图标悬停 / 点击 / 拖入拦截视图

private final class FFMenuBarStatusTriggerView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    var onClicked: (() -> Void)?
    var onDragEntered: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }

    override func mouseDown(with event: NSEvent) {
        onClicked?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        onDragEntered?()
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }
}

// MARK: - 浮窗悬停追踪容器

private final class FFMenuBarShelfHoverContainerView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseExited: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered?()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited?()
    }
}

// MARK: - 视图模型

private struct FFMenuBarPlaceEntry: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let isNetwork: Bool
}

private struct FFMenuBarQuickEntry: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let isDirectory: Bool
}

@MainActor
private final class FFMenuBarShelfViewModel: ObservableObject {
    enum Tab: String {
        case dropStack
        case quickBrowse
    }

    @Published var selectedTab: Tab = .dropStack
    @Published var isPinned: Bool = false
    @Published var dropStackItems: [FFDropStackItem] = []
    @Published var favorites: [FavoriteItem] = []
    @Published var places: [FFMenuBarPlaceEntry] = []
    @Published var browsedPath: String?
    @Published var entries: [FFMenuBarQuickEntry] = []
    @Published var searchQuery: String = ""
    @Published var isLoading: Bool = false
    @Published var isDraggingOut: Bool = false

    var onTogglePin: (() -> Void)?
    var onOpenMainWindow: ((String?) -> Void)?
    var onQuitApp: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?

    private var browseTask: Task<Void, Never>?

    func prepareForOpen(preferredTab: Tab?) {
        reloadDropStack()
        reloadRootShortcuts()
        if let preferredTab {
            selectedTab = preferredTab
        } else {
            selectedTab = dropStackItems.isEmpty ? .quickBrowse : .dropStack
        }
        if let current = browsedPath {
            loadDirectory(current)
        }
    }

    func reloadDropStack() {
        dropStackItems = FFDropStackStore.shared.items
    }

    func reloadRootShortcuts() {
        let favStore = SidebarFavoritesStore()
        favorites = favStore.items

        var list: [FFMenuBarPlaceEntry] = [
            FFMenuBarPlaceEntry(id: "/", name: FFVolumeDisplayName.root, path: "/", isNetwork: false)
        ]
        if let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey, .volumeIsLocalKey, .volumeIsBrowsableKey],
            options: [.skipHiddenVolumes]
        ) {
            for url in urls where url.path != "/" && url.path.hasPrefix("/Volumes/") {
                let vals = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeIsLocalKey, .volumeIsBrowsableKey])
                if vals?.volumeIsBrowsable == false { continue }
                let name = vals?.volumeName ?? url.lastPathComponent
                let isNet = (vals?.volumeIsLocal == false)
                list.append(FFMenuBarPlaceEntry(id: url.path, name: name, path: url.path, isNetwork: isNet))
            }
        }
        if let iCloud = FFSidebarViewModel.iCloudDrivePath {
            list.append(FFMenuBarPlaceEntry(id: iCloud, name: "iCloud 云盘", path: iCloud, isNetwork: false))
        }
        places = list
    }

    func enterDirectory(_ path: String) {
        searchQuery = ""
        browsedPath = path
        loadDirectory(path)
    }

    func goBack() {
        searchQuery = ""
        guard let current = browsedPath else { return }
        if favorites.contains(where: { $0.path == current }) || places.contains(where: { $0.path == current }) {
            browsedPath = nil
            entries = []
            return
        }
        let parent = (current as NSString).deletingLastPathComponent
        if parent.isEmpty || parent == current {
            browsedPath = nil
            entries = []
        } else {
            browsedPath = parent
            loadDirectory(parent)
        }
    }

    func goRoot() {
        searchQuery = ""
        browsedPath = nil
        entries = []
    }

    func stageToDropStack(path: String, isDirectory: Bool) {
        FFDropStackStore.shared.add(FFDropStackItem(url: URL(fileURLWithPath: path), isDirectory: isDirectory))
        reloadDropStack()
    }

    func removeFromDropStack(path: String) {
        _ = FFDropStackStore.shared.remove(path: path)
        reloadDropStack()
    }

    func clearDropStack() {
        FFDropStackStore.shared.clear()
        reloadDropStack()
    }

    func handleDragOutCompleted(path: String, operation: NSDragOperation, fromDropStack: Bool) {
        isDraggingOut = false
        onDragStateChanged?(false)
        guard fromDropStack, operation.contains(.move) || operation.contains(.delete) else { return }
        _ = FFDropStackStore.shared.remove(path: path)
        reloadDropStack()
    }

    func handleDragOutBegan() {
        isDraggingOut = true
        onDragStateChanged?(true)
    }

    private func loadDirectory(_ path: String) {
        browseTask?.cancel()
        isLoading = true
        let target = path
        browseTask = Task { [weak self] in
            let loaded: [FFMenuBarQuickEntry] = await Task.detached(priority: .userInitiated) {
                let url = URL(fileURLWithPath: target)
                let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .isPackageKey]
                guard let urls = try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles]
                ) else { return [] }

                var items: [FFMenuBarQuickEntry] = []
                items.reserveCapacity(min(urls.count, 300))
                for child in urls {
                    let vals = try? child.resourceValues(forKeys: Set(keys))
                    let isDir = (vals?.isDirectory ?? false) && !(vals?.isPackage ?? false)
                    items.append(FFMenuBarQuickEntry(
                        id: child.path,
                        name: child.lastPathComponent,
                        path: child.path,
                        isDirectory: isDir
                    ))
                }
                items.sort { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return items
            }.value
            guard !Task.isCancelled, let self, self.browsedPath == target else { return }
            self.entries = loaded
            self.isLoading = false
        }
    }

    var filteredEntries: [FFMenuBarQuickEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var filteredFavorites: [FavoriteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return favorites }
        return favorites.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var filteredPlaces: [FFMenuBarPlaceEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return places }
        return places.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }
}

// MARK: - 浮窗 SwiftUI 主视图

private struct FFMenuBarShelfView: View {
    @ObservedObject var model: FFMenuBarShelfViewModel
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider().opacity(0.32)

            if model.selectedTab == .dropStack {
                dropStackTab
            } else {
                quickBrowseTab
            }

            Divider().opacity(0.32)
            bottomActionBar
        }
    }

    // MARK: - 顶部双标签 + 图钉按钮

    private var headerBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                tabButton(title: "暂存篮 (\(model.dropStackItems.count))", tab: .dropStack)
                tabButton(title: "快捷目录", tab: .quickBrowse)
            }
            .padding(2)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
            )

            Spacer(minLength: 4)

            Button {
                model.onTogglePin?()
            } label: {
                Image(systemName: model.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(model.isPinned ? Color(nsColor: accentStore.color) : Color.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.isPinned ? "已固定浮窗（点击取消固定）" : "固定浮窗（鼠标移开不自动收起）")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func tabButton(title: String, tab: FFMenuBarShelfViewModel.Tab) -> some View {
        let active = model.selectedTab == tab
        return Button {
            model.selectedTab = tab
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active
                                 ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                                 : Color.primary.opacity(0.78))
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    Capsule(style: .continuous)
                        .fill(active ? Color(nsColor: accentStore.color) : Color.clear)
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1: 暂存篮

    private var dropStackTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.dropStackItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("暂存篮为空")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("将文件拖到顶部菜单栏图标，或切到「快捷目录」直拖进微信")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.dropStackItems, id: \.id) { item in
                            dropStackRow(item)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: .infinity)
            }

            Divider().opacity(0.24)
            HStack(spacing: 8) {
                Text("移动移出 · ⌘ 复制保留")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("拖出移动后自动移出；按住 ⌘ 复制拖出或拖入外部应用时保留在篮中")
                Spacer(minLength: 0)
                Button("清空") {
                    model.clearDropStack()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(model.dropStackItems.isEmpty ? Color.secondary.opacity(0.45) : Color.red)
                .disabled(model.dropStackItems.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private func dropStackRow(_ item: FFDropStackItem) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                if !item.isMissing {
                    FFAsyncIconView(path: item.path, size: 18)
                } else {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isMissing {
                        Text("原文件已移动或删除")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .overlay {
                if !item.isMissing {
                    FFNativeFileDragOverlay(
                        filePath: item.path,
                        onDragBegan: { model.handleDragOutBegan() },
                        onDragCompleted: { path, op in
                            model.handleDragOutCompleted(path: path, operation: op, fromDropStack: true)
                        }
                    )
                }
            }

            Button {
                model.removeFromDropStack(path: item.path)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("从暂存篮移除")
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .opacity(item.isMissing ? 0.45 : 1)
    }

    // MARK: - Tab 2: 快捷目录（轻浏览 + 搜索 + 直接拖入微信）

    private var quickBrowseTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let current = model.browsedPath {
                    Button {
                        model.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("返回上一级")

                    Text((current as NSString).lastPathComponent.isEmpty ? FFVolumeDisplayName.root : (current as NSString).lastPathComponent)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField(model.browsedPath == nil ? "筛选常用目录…" : "筛选当前目录…", text: $model.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !model.searchQuery.isEmpty {
                        Button {
                            model.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Divider().opacity(0.22)

            if model.browsedPath == nil {
                rootShortcutsList
            } else if model.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.filteredEntries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(model.searchQuery.isEmpty ? "此文件夹为空" : "无匹配项")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(model.filteredEntries) { entry in
                            directoryEntryRow(entry)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var rootShortcutsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if !model.filteredFavorites.isEmpty {
                    sectionTitle("个人收藏")
                    ForEach(model.filteredFavorites, id: \.id) { fav in
                        shortcutRow(
                            name: fav.name,
                            path: fav.path,
                            symbol: FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: false, path: fav.path),
                            tint: Color(nsColor: accentStore.readableForeground())
                        )
                    }
                }

                if !model.filteredPlaces.isEmpty {
                    sectionTitle("位置")
                    ForEach(model.filteredPlaces) { place in
                        shortcutRow(
                            name: place.name,
                            path: place.path,
                            symbol: FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: place.isNetwork, path: place.path),
                            tint: .secondary
                        )
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(maxHeight: .infinity)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func shortcutRow(name: String, path: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                model.enterDirectory(path)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(tint)
                        .frame(width: 18, height: 18)
                    Text(name)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }

    private func directoryEntryRow(_ entry: FFMenuBarQuickEntry) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                FFAsyncIconView(path: entry.path, size: 18)
                Text(entry.name)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if entry.isDirectory {
                    model.enterDirectory(entry.path)
                }
            }
            .overlay {
                if !entry.isDirectory {
                    FFNativeFileDragOverlay(
                        filePath: entry.path,
                        onDragBegan: { model.handleDragOutBegan() },
                        onDragCompleted: { path, op in
                            model.handleDragOutCompleted(path: path, operation: op, fromDropStack: false)
                        }
                    )
                }
            }

            if entry.isDirectory {
                Button {
                    model.enterDirectory(entry.path)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("进入文件夹")
            }

            Button {
                model.stageToDropStack(path: entry.path, isDirectory: entry.isDirectory)
            } label: {
                Image(systemName: "plus.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("加入暂存篮")
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    // MARK: - 底部操作条

    private var bottomActionBar: some View {
        HStack(spacing: 8) {
            Button {
                model.onOpenMainWindow?(model.browsedPath)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11, weight: .semibold))
                    Text("在主窗打开")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                model.onQuitApp?()
            } label: {
                Text("退出 FlowFinder")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - 全局拖文件自动弹出「拖拽到这里放入暂存篮」投递浮窗

@MainActor
private final class FFMenuBarDropZoneState: ObservableObject {
    @Published var isHovered = false
    @Published var droppedCount: Int? = nil
}

private final class FFMenuBarDropZoneContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        onHoverChanged?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onHoverChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onHoverChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        onHoverChanged?(false)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }
}

private struct FFMenuBarDropZoneView: View {
    @ObservedObject var state: FFMenuBarDropZoneState
    @ObservedObject private var accentStore = FFAccentStore.shared

    var body: some View {
        let accent = Color(nsColor: accentStore.color)
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(state.isHovered ? accent.opacity(0.10) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            state.isHovered ? accent.opacity(0.65) : Color.primary.opacity(0.08),
                            style: StrokeStyle(lineWidth: state.isHovered ? 1.5 : 0.5, dash: state.isHovered ? [5, 3] : [])
                        )
                )
                .padding(6)

            HStack(spacing: 8) {
                if let count = state.droppedCount {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(accent)
                    Text("已放入暂存篮 (\(count))")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                } else {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(state.isHovered ? accent : Color.primary.opacity(0.82))
                    Text("拖拽到这里放入暂存篮")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                }
            }
        }
        .animation(.easeOut(duration: 0.14), value: state.isHovered)
    }
}
