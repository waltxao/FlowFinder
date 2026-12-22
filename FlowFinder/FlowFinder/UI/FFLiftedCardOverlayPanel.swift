import AppKit

/// 拖拽落点语义：精简为落入槽位 / 并入目标窗 / 拆成独立窗三类。
enum FFLinkedDropStatus: Equatable {
    case reorder
    case mergeWindow
    case tearOff
    // 兼容旧调用点：长廊模型不再做左右 64pt 分屏。
    // 图 A：左右 64pt 边缘分屏已下线，仅保留三态。
}

/// 三段式抬起浮层：顶段强调色药丸头、中段真实截图、底段黑色状态提示条。
@MainActor
final class FFLiftedCardOverlayPanel: NSPanel {
    static let shared = FFLiftedCardOverlayPanel()
    static let cursorOffset: CGFloat = 18
    static let maxSnapshotSize = NSSize(width: 396, height: 258)
    static let snapshotCornerRadius: CGFloat = 10
    static let pillHeight: CGFloat = 32
    static let badgeHeight: CGFloat = 26

    private let root = NSView()
    private let snapshotHost = NSView()
    private let snapshotLayer = CALayer()
    private let pillView = NSView()
    private let pillIconView = NSImageView()
    private let pillTitleLabel = NSTextField(labelWithString: "")
    private let badgeView = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private weak var attachedParentWindow: NSWindow?

    private(set) var isShown = false
    private(set) var currentStatus: FFLinkedDropStatus = .reorder
    private(set) var currentScreenPoint: NSPoint = .zero
    private(set) var panelSize = NSSize(width: 396, height: 258)
    private(set) var snapshotImageSize: NSSize = .zero
    private(set) var edgeHintShown = false
    private(set) var edgeHintWarning = false
    private(set) var titleText = ""
    private(set) var statusText = ""

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hasShadow = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.clear.cgColor
        contentView = root
        snapshotHost.wantsLayer = true
        snapshotHost.layer?.masksToBounds = true
        root.addSubview(snapshotHost)
        // 图 A 卡片浮层：干净饱满的横向卡片裁剪（396×258 比例画布），顶锚定裁切，不做信箱式留边。
        snapshotLayer.contentsGravity = .resizeAspectFill
        snapshotLayer.masksToBounds = true
        snapshotLayer.borderWidth = 0.5
        snapshotLayer.borderColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.14), in: effectiveAppearance)
        snapshotHost.layer?.addSublayer(snapshotLayer)
        pillView.wantsLayer = true
        pillView.layer?.ff_applyContinuousCorner(16)
        pillView.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
        pillIconView.imageScaling = .scaleProportionallyUpOrDown
        pillIconView.contentTintColor = .white
        pillTitleLabel.textColor = .white
        pillTitleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        pillTitleLabel.lineBreakMode = .byTruncatingTail
        pillView.addSubview(pillIconView)
        pillView.addSubview(pillTitleLabel)
        root.addSubview(pillView)
        badgeView.wantsLayer = true
        badgeView.layer?.ff_applyContinuousCorner(8)
        badgeView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.86).cgColor
        statusLabel.textColor = .white
        statusLabel.font = .systemFont(ofSize: 11, weight: .medium)
        statusLabel.alignment = .center
        badgeView.addSubview(statusLabel)
        root.addSubview(badgeView)
    }

    required init?(coder: NSCoder) { fatalError("FFLiftedCardOverlayPanel 不支持 IB 初始化") }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static func statusCopy(_ status: FFLinkedDropStatus) -> String {
        switch status {
        case .mergeWindow: return "松手并入目标窗口"
        case .tearOff: return "松手拆成独立窗口"
        default: return "松手落入此槽位"
        }
    }

    /// 把任意比例（尤其单卡竖长截图）裁成横向卡片比例：竖向图保留顶部关键内容，
    /// 横向图保留完整高度并水平居中。裁剪后与画布同比例，配合 resizeAspectFill 不产生灰条/双框。
    static func topAnchoredAspectFillCrop(_ image: CGImage, targetSize: NSSize) -> CGImage {
        let targetAspect = max(0.01, targetSize.width / max(1, targetSize.height))
        let sourceW = CGFloat(image.width)
        let sourceH = CGFloat(image.height)
        guard sourceW > 0, sourceH > 0 else { return image }
        let sourceAspect = sourceW / sourceH
        var crop = CGRect(x: 0, y: 0, width: sourceW, height: sourceH)
        if sourceAspect > targetAspect {
            // 过宽：保留完整高度，左右居中裁掉两侧。
            let width = max(1, (sourceH * targetAspect).rounded(.down))
            crop = CGRect(x: max(0, ((sourceW - width) / 2).rounded(.down)), y: 0,
                          width: width, height: sourceH)
        } else if sourceAspect < targetAspect {
            // 过窄/竖长：保留完整宽度，从顶部（y=0）裁到目标比例，优先展示卡头与首屏正文。
            let height = max(1, (sourceW / targetAspect).rounded(.down))
            crop = CGRect(x: 0, y: 0, width: sourceW, height: height)
        }
        return image.cropping(to: crop.integral) ?? image
    }

    private static func snapshotCanvasSize(for fallbackSize: NSSize) -> NSSize {
        // 默认调用 fallbackSize 为 396×258；限制在既有 maxSnapshotSize 内，字号/布局不漂。
        let width = min(maxSnapshotSize.width, max(1, fallbackSize.width))
        let height = min(maxSnapshotSize.height, max(1, fallbackSize.height))
        return NSSize(width: width.rounded(), height: height.rounded())
    }

    /// 兼容旧签名：仅展示三段式占位（无真实截图时中段为空白玻璃区）。
    func show(snapshot: NSImage?, screenPoint: NSPoint, visibleFrame: NSRect? = nil,
              fallbackSize: NSSize = NSSize(width: 396, height: 258),
              title: String? = nil, icon: FFIconName = .folder,
              status: FFLinkedDropStatus? = nil) {
        currentScreenPoint = screenPoint
        if let status { currentStatus = status }
        let resolvedTitle = title ?? (self.titleText.isEmpty ? "卡片" : self.titleText)
        self.titleText = resolvedTitle
        statusText = Self.statusCopy(currentStatus)
        var cg: CGImage?
        if let snapshot {
            var rect = NSRect(origin: .zero, size: snapshot.size)
            cg = snapshot.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            snapshotImageSize = snapshot.size
        } else {
            snapshotImageSize = .zero
        }
        let canvas = Self.snapshotCanvasSize(for: fallbackSize)
        let snapW = canvas.width
        let snapH = canvas.height
        let spacing: CGFloat = 6
        panelSize = NSSize(width: max(240, snapW),
                           height: Self.pillHeight + spacing + snapH + spacing + Self.badgeHeight)
        root.frame = NSRect(origin: .zero, size: panelSize)
        snapshotHost.frame = NSRect(x: (panelSize.width - snapW) / 2, y: Self.badgeHeight + spacing,
                                    width: snapW, height: snapH)
        snapshotLayer.frame = snapshotHost.bounds
        // 外框严格等于裁剪后的横向卡片画布：竖向长图不再被 max(160,…) 硬撑成“窄图 + 宽空框”。
        let displayCG = cg.map { Self.topAnchoredAspectFillCrop($0, targetSize: canvas) }
        snapshotLayer.contents = displayCG
        snapshotLayer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        snapshotLayer.backgroundColor = (cg == nil ? ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05), in: effectiveAppearance) : nil)
        snapshotLayer.masksToBounds = true
        snapshotLayer.ff_applyContinuousCorner(Self.snapshotCornerRadius)
        snapshotLayer.contentsGravity = .resizeAspectFill
        let pillWidth = min(panelSize.width - 16, max(112, min(220, FFPillRailMath.pillWidth(title: resolvedTitle, compact: false) + 14)))
        pillView.frame = NSRect(x: (panelSize.width - pillWidth) / 2, y: panelSize.height - Self.pillHeight,
                                width: pillWidth, height: Self.pillHeight)
        let accent = FFAccent.current
        pillView.layer?.backgroundColor = accent.cgColor
        pillTitleLabel.textColor = FFAccent.onAccentForeground(for: accent)
        pillIconView.contentTintColor = pillTitleLabel.textColor
        pillIconView.frame = NSRect(x: 10, y: 6, width: 20, height: 20)
        pillIconView.image = FFIcon.image(icon, size: 16, color: .white)
        pillTitleLabel.stringValue = resolvedTitle
        pillTitleLabel.frame = NSRect(x: 36, y: 7, width: pillView.bounds.width - 46, height: 18)
        badgeView.frame = NSRect(x: (panelSize.width - 152) / 2, y: 2, width: 152, height: 22)
        statusLabel.stringValue = statusText
        statusLabel.frame = NSRect(x: 6, y: 3, width: badgeView.bounds.width - 12, height: 16)
        move(to: screenPoint, visibleFrame: visibleFrame)
        attachToParentIfPossible()
        if !MainWindowController.isRunningTests { orderFront(nil) }
        isShown = true
    }

    func show(title: String, icon: FFIconName, status: FFLinkedDropStatus,
              screenPoint: NSPoint, visibleFrame: NSRect? = nil) {
        show(snapshot: nil, screenPoint: screenPoint, visibleFrame: visibleFrame,
             title: title, icon: icon, status: status)
    }

    func move(to screenPoint: NSPoint, visibleFrame: NSRect? = nil) {
        currentScreenPoint = screenPoint
        let visible = visibleFrame ?? NSScreen.screens.first(where: { $0.frame.contains(screenPoint) })?.visibleFrame ?? NSScreen.main?.visibleFrame
        var x = screenPoint.x - panelSize.width / 2
        var y = screenPoint.y - panelSize.height + 16
        if let visible {
            x = min(max(x, visible.minX + 4), visible.maxX - 4 - panelSize.width)
            y = min(max(y, visible.minY + 4), visible.maxY - 4 - panelSize.height)
        }
        if isShown && frame.size == panelSize {
            setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            setFrame(NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height), display: true)
        }
    }

    func updateStatus(_ status: FFLinkedDropStatus) {
        guard status != currentStatus else { return }
        currentStatus = status
        statusText = Self.statusCopy(status)
        statusLabel.stringValue = statusText
    }

    private func attachToParentIfPossible() {
        guard attachedParentWindow == nil,
              let parent = NSApp.keyWindow ?? NSApp.mainWindow,
              parent !== self, parent.isVisible, parent.isOnActiveSpace else { return }
        parent.addChildWindow(self, ordered: .above)
        attachedParentWindow = parent
    }

    func hide() {
        if let parent = attachedParentWindow {
            parent.removeChildWindow(self)
            attachedParentWindow = nil
        }
        orderOut(nil)
        isShown = false
        hideEdgeHint()
    }

    // 长廊模型取消 64pt 左右分屏提示；保留空实现兼容旧调用。
    func showEdgeHint(frame: NSRect, warning: Bool, visibleFrame: NSRect? = nil) {
        edgeHintShown = false
        edgeHintWarning = false
    }
    func hideEdgeHint() {
        edgeHintShown = false
        edgeHintWarning = false
    }

    // MARK: - 测试钩子
    var frameForTesting: NSRect { frame }
    var screenPointForTesting: NSPoint { currentScreenPoint }
    var hasSnapshot: Bool { snapshotLayer.contents != nil }
    var hasRealSnapshotForTesting: Bool { hasSnapshot }
    var snapshotImageSizeForTesting: NSSize { snapshotImageSize }
    var snapshotLayerForTesting: CALayer { snapshotLayer }
    var containsTextForTesting: Bool { !titleText.isEmpty || !statusText.isEmpty }
    var titleTextForTesting: String { titleText }
    var statusTextForTesting: String { statusText }
    var statusBadgeFrameForTesting: NSRect { badgeView.frame }
    var previewFrameForTesting: NSRect { snapshotHost.frame }
    var pillFrameForTesting: NSRect { pillView.frame }
    var edgeHintShownForTesting: Bool { edgeHintShown }
    var edgeHintWarningForTesting: Bool { edgeHintWarning }
    var edgeHintFrameForTesting: NSRect { .zero }
    var edgeHintColorForTesting: CGColor? { nil }
}
