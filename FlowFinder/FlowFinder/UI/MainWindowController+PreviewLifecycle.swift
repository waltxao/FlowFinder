import AppKit
import Defaults
import Quartz

// MARK: - W6-0A.1 预览卡生命周期

/// 预览卡打开前的状态快照（关闭时按它还原）。
///
/// 为什么必须记这些：空格开预览是「临时看一眼」的动作，用户的预期是
/// **关掉之后回到我刚才那个样子** —— 焦点还是原来那张目录卡、视口没挪、
/// 单栏还是单栏。少记任何一项，关闭都会让界面「回不到刚才」。
struct FFPreviewOriginSnapshot: Equatable {
    /// 预览卡自己的 id。
    let previewCardID: UUID
    /// 发起预览的源目录卡 id。
    let sourceCardID: UUID
    /// 打开前的轨道起点（关闭时原样写回，视口不漂）。
    let previousTrackStart: Int
    /// 打开前是否处于单栏专注模式。
    let wasSinglePane: Bool

    /// **W8-7**：打开前的栏数（单栏开预览会临时扩到 2 栏，关闭时按它还原）。
    ///
    /// `wasSinglePane` 是布尔旧口径，`previousColumns` 是新栏数引擎的整数口径 ——
    /// 两者并存是为了让旧调用点无需改动即可继续工作，新逻辑一律读 `previousColumns`。
    var previousColumns: Int = 1
}

extension MainWindowController {

    /// 打开预览卡时的快照登记（按 previewCardID 索引，支持多预览卡）。
    func previewOriginSnapshot(for cardID: UUID) -> FFPreviewOriginSnapshot? {
        previewOriginSnapshots[cardID]
    }

    /// 记录快照。
    func recordPreviewOrigin(previewCardID: UUID,
                             sourceCardID: UUID,
                             previousTrackStart: Int,
                             wasSinglePane: Bool) {
        previewOriginSnapshots[previewCardID] = FFPreviewOriginSnapshot(
            previewCardID: previewCardID,
            sourceCardID: sourceCardID,
            previousTrackStart: previousTrackStart,
            wasSinglePane: wasSinglePane)
    }

    /// **W8-5**：把键盘焦点直落到目标卡**自己的**真实容器里。
    ///
    /// 与旧 `restoreFilePaneFocus(side:)` 的根本差别：那条按 `activePane` 找左右列表，
    /// 多槽容器下会把焦点塞回上一张卡；这里按 `cardID` 精确定位到该卡的卡槽容器，
    /// 再取容器内的 `keyFocusTarget`（列表 / 网格 / 编辑器 / 终端都实现这个协议）。
    func focusTargetCardResponder(cardID: UUID) {
        guard let cardView = cardDeck.cardView(for: cardID) else { return }
        // 在卡内深搜第一个「声明了 keyFocusTarget 且能成为 firstResponder」的视图。
        //
        // 用 `value(forKey:)` 反射而不是统一协议：`keyFocusTarget` 已经在 FileListView /
        // FileGridView / 编辑器 / 终端上各自实现，但它们分属不同类层次，
        // 引入一个公共协议要改十几处继承声明 —— 收益远小于成本。
        func keyTarget(of view: NSView) -> NSView? {
            guard view.responds(to: NSSelectorFromString("keyFocusTarget")) else { return nil }
            guard let target = view.value(forKey: "keyFocusTarget") as? NSView else { return nil }
            // `acceptsFirstResponder` 是 NSView 上的查询属性；`canBecomeFirstResponder`
            // 是 NSResponder 的方法，Swift 侧 NSView 未暴露。
            return target.acceptsFirstResponder ? target : nil
        }
        func firstKeyTarget(in view: NSView) -> NSView? {
            if let target = keyTarget(of: view) { return target }
            for sub in view.subviews {
                if let found = firstKeyTarget(in: sub) { return found }
            }
            return nil
        }
        guard let target = firstKeyTarget(in: cardView) else { return }
        window?.makeFirstResponder(target)
    }

    /// **W8-7**：记录带栏数的快照（新栏数引擎路径）。
    func recordPreviewOrigin(previewCardID: UUID,
                             sourceCardID: UUID,
                             previousTrackStart: Int,
                             previousColumns: Int) {
        previewOriginSnapshots[previewCardID] = FFPreviewOriginSnapshot(
            previewCardID: previewCardID,
            sourceCardID: sourceCardID,
            previousTrackStart: previousTrackStart,
            wasSinglePane: previousColumns <= 1,
            previousColumns: previousColumns)
    }

    /// **W8-7**：预览卡被拆窗拉出时，源窗口立刻丢弃还原快照并退回原栏数。
    ///
    /// 为什么必须有这一条：拆窗后预览卡已不属于源窗口，若还留着快照，
    /// 源窗口会在「那张卡永远关不掉」的状态下吊着一个待还原意图；
    /// 更糟的是独立窗里关掉预览卡时，源窗口会被误当成「该还原了」，
    /// 平白把栏数改掉 —— 那是跨窗状态泄漏。
    ///
    /// - Parameter previewCardID: 被拆出去的预览卡 id。
    /// - Returns: 是否确实丢弃了一份快照。
    @discardableResult
    func invalidatePreviewRestoreSnapshotOnDetach(previewCardID: UUID) -> Bool {
        guard let snapshot = previewOriginSnapshots.removeValue(forKey: previewCardID) else {
            return false
        }
        // 长廊模型不恢复栏数；焦点回到源目录卡即可。
        if cardDeck.cards.contains(where: { $0.id == snapshot.sourceCardID }) {
            applyCardFocus(cardID: snapshot.sourceCardID)
        }
        return true
    }

    /// 源目录卡在轨道中的下标（找不到则 nil）。
    func trackIndexOfCard(_ cardID: UUID) -> Int? {
        cardDeck.cards.firstIndex { $0.id == cardID }
    }

    /// **W6-0A.1**：预览卡的 4 条关闭入口统一走这里。
    ///
    /// 4 条入口：空格/`Esc`、卡头 `×`、顶栏药丸 `×`、菜单/`⌘W`。
    /// 旧实现每一条各写一段「删标签 + restoreFilePaneFocus」，
    /// 既不切回源目录卡、也不还原 `trackStart` 与单栏状态 ——
    /// 关掉预览后界面停在预览卡原来的位置，用户得自己找回原来那张卡。
    ///
    /// 返回 `true` 表示这确实是一张**预览卡**且已处理（调用方据此决定后续流程）。
    /// 关闭预览卡：走普通关卡逻辑，同时把视口/焦点平滑还给**来源卡**。
    ///
    /// 图 A（2026-12-18 用户裁定）：预览卡不再是「临时扩栏」的产物，所以关闭时
    /// 不需要恢复栏数；但用户仍然预期「关掉之后回到我刚才那张卡」。因此这里读取
    /// `openPreviewToolTab` / `addPreviewTab` 记录的 `previewOriginSnapshots`，
    /// 把轨道起点写回、焦点落回源卡，并恢复源卡真实容器的键盘焦点。
    /// - Returns: `true` 表示这是本流程打开的预览卡且已处理（调用方无需再关卡）。
    @discardableResult
    func closePreviewCardAndRestore(cardID: UUID) -> Bool {
        guard cardDeck.cards.contains(where: { $0.id == cardID }),
              let snapshot = previewOriginSnapshots.removeValue(forKey: cardID) else { return false }
        // ① 卸载预览会话并从标签仓库移除该卡（最后一张时用同目录占位兜底）。
        for slot in allPaneSlots {
            guard let store = tabsStore(slot: slot),
                  let index = store.tabs.firstIndex(where: { $0.id == cardID }) else { continue }
            if store.count <= 1 {
                let path = viewModel(slot: slot).currentPath
                var state = PaneState()
                state.path = path.isEmpty ? NSHomeDirectory() : path
                state.history = [state.path]
                state.historyIndex = 0
                var session = PaneTabSession(state: state)
                session.content = .files
                store.replaceAll([session], activeIndex: 0)
            } else {
                store.removeTab(at: index)
            }
            loadActiveTab(side: side(forSlot: slot))
        }
        // ② 从舞台轨道移除并固化顺序，避免下一次 syncDeckCards 把已删卡排回来。
        deckOrderOverride.removeAll { $0 == cardID }
        cardDeck.removeCard(id: cardID)
        syncDeckCards()
        // ③ 视口回到打开前的位置（不夹紧，因为我们知道它是刚记下的合法值）。
        cardDeck.setTrackStartOverrideForRestore(snapshot.previousTrackStart)
        if cardDeck.cards.contains(where: { $0.id == snapshot.sourceCardID }) {
            applyCardFocus(cardID: snapshot.sourceCardID)
            focusTargetCardResponder(cardID: snapshot.sourceCardID)
        }
        refreshPillRail()
        refreshWindowDock()
        return true
    }
}

// MARK: - 三层轻重分离预览系统

enum FFPreviewCapability {
    static let imageExts: Set<String> = ["jpg","jpeg","png","gif","heic","heif","webp","bmp","tiff","tif","svg"]
    static let videoExts: Set<String> = ["mov","mp4","m4v","avi","mkv","webm"]
    static let audioExts: Set<String> = ["mp3","wav","m4a","aac","flac","ogg"]
    static let textExts: Set<String> = ["txt","md","markdown","swift","py","js","ts","json","yaml","yml","html","css","xml","csv","log","ini","conf","sh","zsh","c","h","cpp","hpp","java","go","rs","rb","php"]
    static func canPreviewInApp(url: URL) -> Bool {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return true }
        return imageExts.contains(ext) || videoExts.contains(ext) || audioExts.contains(ext) || textExts.contains(ext)
    }
}

@MainActor
final class FFQuickLookOverlayPanel: NSPanel {
    static let shared = FFQuickLookOverlayPanel()
    private let surface = NSVisualEffectView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let convertButton = NSButton(title: "转为预览卡片", target: nil, action: nil)
    private let closeButton = NSButton(title: "×", target: nil, action: nil)
    private var previewView: FFItemPreviewSurface?
    private(set) var paths: [String] = []
    private(set) var currentIndex: Int = 0
    private(set) var isShown: Bool = false
    private var onConvert: ((String) -> Void)?
    weak var hostWindow: NSWindow?
    private weak var attachedParentWindow: NSWindow?
    var convertButtonForTesting: NSButton { convertButton }
    var closeButtonForTesting: NSButton { closeButton }
    var currentPath: String? { paths.indices.contains(currentIndex) ? paths[currentIndex] : nil }
    var currentPathForTesting: String? { currentPath }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true; level = .floating
        isFloatingPanel = true; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        surface.material = .hudWindow; surface.blendingMode = .withinWindow; surface.state = .active
        surface.wantsLayer = true; surface.layer?.cornerRadius = 16; surface.layer?.masksToBounds = true
        contentView = surface
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle; titleLabel.textColor = .labelColor
        convertButton.bezelStyle = .rounded; convertButton.controlSize = .small
        convertButton.target = self; convertButton.action = #selector(convertClicked)
        closeButton.bezelStyle = .circular; closeButton.controlSize = .small
        closeButton.target = self; closeButton.action = #selector(closeClicked)
        surface.addSubview(titleLabel); surface.addSubview(convertButton); surface.addSubview(closeButton)
    }
    required init?(coder: NSCoder) { fatalError("FFQuickLookOverlayPanel 不支持 IB 初始化") }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    func show(in window: NSWindow, paths: [String], startingAt index: Int, onConvert: @escaping (String) -> Void) {
        guard !paths.isEmpty else { return }
        self.paths = paths; self.currentIndex = max(0, min(index, paths.count - 1)); self.onConvert = onConvert; self.hostWindow = window
        if attachedParentWindow !== window {
            attachedParentWindow?.removeChildWindow(self)
            window.addChildWindow(self, ordered: .above)
            attachedParentWindow = window
        }
        if previewView == nil {
            let view = FFItemPreviewSurface(frame: .zero)
            previewView = view
            surface.addSubview(view)
        }
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let w = min(760, max(420, window.frame.width * 0.62)), h = min(560, max(320, window.frame.height * 0.66))
        let local = NSRect(x: (window.frame.width - w) / 2, y: (window.frame.height - h) / 2, width: w, height: h)
        let screenRect = window.convertToScreen(local)
        let x = min(max(screenRect.minX, visible.minX + 20), visible.maxX - w - 20)
        let y = min(max(screenRect.minY, visible.minY + 20), visible.maxY - h - 20)
        setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        layoutContent(); updateCurrent()
        if !MainWindowController.isRunningTests { orderFront(nil) }
        isShown = true
    }
    private func layoutContent() {
        let b = surface.bounds; let header: CGFloat = 38
        titleLabel.frame = NSRect(x: 16, y: b.height - header + 8, width: max(80, b.width - 210), height: 20)
        convertButton.frame = NSRect(x: b.width - 160, y: b.height - header + 4, width: 106, height: 26)
        closeButton.frame = NSRect(x: b.width - 44, y: b.height - header + 4, width: 28, height: 26)
        previewView?.frame = NSRect(x: 10, y: 10, width: b.width - 20, height: max(40, b.height - header - 8))
    }
    private func updateCurrent() {
        guard let path = currentPath else { return }
        titleLabel.stringValue = (path as NSString).lastPathComponent
        previewView?.show(URL(fileURLWithPath: path))
    }
    func step(_ delta: Int) {
        guard paths.count > 1 else { return }
        currentIndex = (currentIndex + delta + paths.count) % paths.count
        updateCurrent()
    }
    func dismiss() {
        if let parent = attachedParentWindow { parent.removeChildWindow(self); attachedParentWindow = nil }
        orderOut(nil)
        isShown = false
    }
    override func cancelOperation(_ sender: Any?) { dismiss() }
    @objc private func convertClicked() { guard let path = currentPath else { return }; let cb = onConvert; dismiss(); cb?(path) }
    @objc private func closeClicked() { dismiss() }
}

extension MainWindowController {
    var quickLookOverlayShownForTesting: Bool { FFQuickLookOverlayPanel.shared.isShown }
    var quickLookOverlayPathForTesting: String? { FFQuickLookOverlayPanel.shared.currentPath }
    func quickLookOverlayStepForTesting(_ delta: Int) { FFQuickLookOverlayPanel.shared.step(delta) }
    func dismissQuickLookOverlay() { FFQuickLookOverlayPanel.shared.dismiss() }
    func handleQuickLookOverlayKey(_ event: NSEvent) -> Bool {
        let overlay = FFQuickLookOverlayPanel.shared
        guard overlay.isShown else { return false }
        if event.keyCode == 53 || ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) { overlay.dismiss(); return true }
        switch event.keyCode {
        case 123, 126: overlay.step(-1); return true
        case 124, 125: overlay.step(1); return true
        default: return false
        }
    }
    @discardableResult
    func openPreviewCardForDoubleClick(url: URL) -> Bool {
        guard FFPreviewCapability.canPreviewInApp(url: url) else { NSWorkspace.shared.open(url); return false }
        let slot = activePaneSlot
        let files = viewModel(slot: slot).files.filter { !$0.isDirectory }.map(\.path)
        let paths = files.contains(url.path) ? files : [url.path]
        let index = paths.firstIndex(of: url.path) ?? 0
        FFPreviewToolPage.shared.pendingFiles = paths
        FFPreviewToolPage.shared.pendingIndex = index
        previewSourceSide = activePane
        _ = AppCoordinator.shared.openTool(.preview, in: self)
        return true
    }

    // B4-1：常驻右侧预览栏（FFDockedPreviewBar）已物理删除多轮，退役测试钩子
    // `hasDockedPreviewBarForTesting` 一并清理；预览仅保留空格浮窗 + 双击预览卡两种模式。

    /// 预览卡卡头「用默认软件打开」出口（不关闭预览卡）。
    @discardableResult
    func openPreviewCardInDefaultApp(cardID: UUID) -> Bool {
        guard let tab = tabSession(for: cardID), tab.content.isPreview,
              !tab.state.path.isEmpty else { return false }
        NSWorkspace.shared.open(URL(fileURLWithPath: tab.state.path))
        return true
    }
}


/// Shared by the space-bar panel and its promoted card.
final class FFItemPreviewSurface: NSView {
    private let artwork = NSImageView()
    private var quickLook: QLPreviewView?
    private(set) var directoryURL: URL?
    private var revision = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        artwork.imageScaling = .scaleProportionallyUpOrDown
        addSubview(artwork)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshArtwork),
            name: ThumbnailManager.workspaceIconsChanged, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        quickLook?.frame = bounds
        let side = min(256, min(bounds.width, bounds.height) * 0.72)
        artwork.frame = NSRect(x: bounds.midX - side/2, y: bounds.midY - side/2, width: side, height: side)
    }

    func show(_ url: URL) {
        revision += 1
        artwork.image = nil
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        if values?.isDirectory == true && values?.isPackage != true {
            quickLook?.removeFromSuperview()
            quickLook = nil
            directoryURL = url
            artwork.isHidden = false
            artwork.setAccessibilityLabel(url.lastPathComponent)
            refreshArtwork()
        } else {
            directoryURL = nil
            artwork.isHidden = true
            if quickLook == nil {
                guard let view = QLPreviewView(frame: bounds, style: .normal) ?? QLPreviewView(frame: bounds, style: .compact) else { return }
                view.shouldCloseWithWindow = false
                addSubview(view)
                quickLook = view
            }
            quickLook?.previewItem = url as NSURL
        }
        needsLayout = true
    }

    @objc private func refreshArtwork() {
        guard let url = directoryURL else { return }
        revision += 1
        let token = revision
        let manager = ThumbnailManager.shared
        if let cached = manager.cachedWorkspaceIcon(for: url.path, pointSize: 256, directoryCard: true) {
            artwork.image = cached
        } else {
            manager.fetchWorkspaceIcon(for: url.path, pointSize: 256, directoryCard: true) { [weak self] image in
                guard let self, self.revision == token else { return }
                self.artwork.image = image ?? FFIcon.directoryArtwork(folder: true, side: 256, filled: false)
            }
        }
    }
}
