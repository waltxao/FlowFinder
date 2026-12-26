import AppKit
import QuartzCore

/// 02 终极返工：统一单例 Tooltip Widget（Chromium TabHoverCardController 风格）。
/// 极简为 [图标] + 完整标题，无状态胶囊；11pt 连续圆角 + 顶部 notch。
@MainActor
final class FFTooltipWidget: NSPanel {
    static let shared = FFTooltipWidget()
    static let verticalTolerance: CGFloat = 40
    static let cornerRadius: CGFloat = 10
    static let notchHeight: CGFloat = 5
    static let anchorGap: CGFloat = 6
    static let minCardWidth: CGFloat = 56
    static let maxCardWidthRatio: CGFloat = 0.6
    static let horizontalPadding: CGFloat = 9
    static let iconSize: CGFloat = 12
    static let iconTitleGap: CGFloat = 5
    static let titleSafety: CGFloat = 8

    enum State: Equatable { case hidden, pendingShow, visible }
    private(set) var state: State = .hidden
    private(set) var tipText: String = ""
    private(set) var isPresented = false

    private let root = NSView()
    private let effectView = NSVisualEffectView()
    private let maskLayer = CAShapeLayer()
    private var lastNotchX: CGFloat = 0
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private weak var attachedParentWindow: NSWindow?
    private var localEventMonitor: Any?
    private var pendingWork: DispatchWorkItem?
    private var anchorScreenRect: NSRect = .zero
    private(set) var titleTextSize = NSSize.zero
    private(set) var subtitleTextSize = NSSize.zero
    private(set) var subtitleText: String = ""
    private(set) var cardWidth: CGFloat = 64
    private(set) var cardHeight: CGFloat = 36

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.001)
        ignoresMouseEvents = true
        hasShadow = true
        level = .floating
        hidesOnDeactivate = true
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        root.wantsLayer = true
        root.layer?.backgroundColor = ffLayerColor(
            NSColor.windowBackgroundColor.withAlphaComponent(0.001), in: effectiveAppearance)
        contentView = root
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.masksToBounds = true
        root.addSubview(effectView)
        maskLayer.fillColor = CGColor(gray: 1, alpha: 1)
        maskLayer.fillRule = .nonZero
        effectView.layer?.mask = maskLayer
        iconView.imageScaling = .scaleProportionallyDown
        effectView.addSubview(iconView)
        titleLabel.font = FFDesign.Font.system(13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byClipping
        titleLabel.maximumNumberOfLines = 1
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.drawsBackground = false
        titleLabel.isBezeled = false
        effectView.addSubview(titleLabel)
        subtitleLabel.font = FFDesign.Font.system(11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byClipping
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.isEditable = false
        subtitleLabel.isSelectable = false
        subtitleLabel.drawsBackground = false
        subtitleLabel.isBezeled = false
        effectView.addSubview(subtitleLabel)
        installLocalMonitor()
    }

    required init?(coder: NSCoder) { fatalError("FFTooltipWidget 不支持 IB 初始化") }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    deinit {
        if let localEventMonitor { NSEvent.removeMonitor(localEventMonitor) }
    }

    // MARK: - 生命周期

    private func installLocalMonitor() {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
                if let self, self.state != .hidden {
                    MainActor.assumeIsolated { self.hideImmediately() }
                }
                return event
            }
    }

    func schedulePendingShow(title: String, icon: FFIconName, status: String = "",
                             subtitle: String = "",
                             anchorRect: NSRect, visibleFrame: NSRect? = nil,
                             windowFrame: NSRect? = nil, parentWindow: NSWindow? = nil,
                             delay: TimeInterval = 0.25,
                             validate: (() -> Bool)? = nil) {
        cancelPending()
        tipText = title
        _ = status
        subtitleText = subtitle
        anchorScreenRect = anchorRect
        state = .pendingShow
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .pendingShow else { return }
            if let validate, !validate() {
                self.state = .hidden
                return
            }
            self.show(title: title, icon: icon, status: status, subtitle: subtitle,
                      anchorRect: anchorRect, visibleFrame: visibleFrame,
                      windowFrame: windowFrame, parentWindow: parentWindow)
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func cancelPending() {
        pendingWork?.cancel()
        pendingWork = nil
        if state == .pendingShow { state = .hidden }
    }

    /// 立即显示 / 原地更新。同一父窗绝不重复 addChildWindow；切换父窗先摘旧子窗。
    func show(title: String, icon: FFIconName, status: String = "",
              subtitle: String = "",
              anchorRect: NSRect, visibleFrame: NSRect? = nil,
              windowFrame: NSRect? = nil, parentWindow: NSWindow? = nil) {
        pendingWork?.cancel()
        pendingWork = nil
        tipText = title
        _ = status
        subtitleText = subtitle
        anchorScreenRect = anchorRect
        configureContent(title: title, subtitle: subtitle, icon: icon,
                         visibleFrame: visibleFrame, windowFrame: windowFrame)
        if let parentWindow, parentWindow !== self,
           parentWindow.isVisible, parentWindow.isOnActiveSpace {
            if let attached = attachedParentWindow, attached !== parentWindow {
                attached.removeChildWindow(self)
                attachedParentWindow = nil
            }
            if attachedParentWindow !== parentWindow {
                parentWindow.addChildWindow(self, ordered: .above)
                attachedParentWindow = parentWindow
            }
        } else if let attached = attachedParentWindow {
            attached.removeChildWindow(self)
            attachedParentWindow = nil
        }
        if !MainWindowController.isRunningTests { orderFront(nil) }
        state = .visible
        isPresented = true
    }

    func hideImmediately() {
        pendingWork?.cancel()
        pendingWork = nil
        if let parent = attachedParentWindow {
            parent.removeChildWindow(self)
            attachedParentWindow = nil
        }
        orderOut(nil)
        state = .hidden
        isPresented = false
    }

    func present(tip: String, pillScreenRect: NSRect, visibleFrame: NSRect?,
                 windowFrame: NSRect?, parentWindow: NSWindow? = nil) {
        show(title: tip, icon: .folder, status: "",
             anchorRect: pillScreenRect, visibleFrame: visibleFrame,
             windowFrame: windowFrame, parentWindow: parentWindow)
    }

    func updatePointer(screenPoint: NSPoint) {
        guard state == .visible || state == .pendingShow else { return }
        if screenPoint.y < anchorScreenRect.minY - Self.verticalTolerance
            || screenPoint.y > anchorScreenRect.maxY + Self.verticalTolerance {
            hideImmediately()
        }
    }

    // MARK: - 标题卡布局（内容自适应 + 零截断）

    private func measure(_ text: String, font: NSFont) -> NSSize {
        let probe = NSTextField(labelWithString: text)
        probe.font = font
        probe.lineBreakMode = .byClipping
        probe.maximumNumberOfLines = 1
        return probe.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude,
                                        height: CGFloat.greatestFiniteMagnitude))
    }

    /// 从完整路径提取「上级目录名」：只保留紧邻上级，避免长路径撑大浮窗。
    private static func parentDirectoryName(from subtitle: String, currentTitle: String) -> String? {
        let trimmed = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let normalized = (trimmed as NSString).standardizingPath
        guard normalized != "/" else { return nil }
        let parentPath = (normalized as NSString).deletingLastPathComponent
        guard !parentPath.isEmpty, parentPath != "/", parentPath != "/Volumes" else { return nil }
        let parentName = (parentPath as NSString).lastPathComponent
        guard !parentName.isEmpty, parentName != currentTitle else { return nil }
        return parentName
    }

    private func buildCompactAttributedTitle(title: String, parent: String?) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let parentFont = FFDesign.Font.system(11.5, weight: .regular)
        let currentFont = FFDesign.Font.system(11.5, weight: .semibold)
        if let parent, !parent.isEmpty {
            result.append(NSAttributedString(string: parent, attributes: [
                .font: parentFont,
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            result.append(NSAttributedString(string: " / ", attributes: [
                .font: parentFont,
                .foregroundColor: NSColor.tertiaryLabelColor,
            ]))
        }
        result.append(NSAttributedString(string: title, attributes: [
            .font: currentFont,
            .foregroundColor: NSColor.labelColor,
        ]))
        return result
    }

    private func configureContent(title: String, subtitle: String, icon: FFIconName,
                                  visibleFrame: NSRect?, windowFrame: NSRect?) {
        let visible = visibleFrame ?? parentWindowScreenVisibleFrame()
        let parentName = Self.parentDirectoryName(from: subtitle, currentTitle: title)
        let attributed = buildCompactAttributedTitle(title: title, parent: parentName)
        let probe = NSTextField(labelWithAttributedString: attributed)
        probe.lineBreakMode = .byTruncatingMiddle
        probe.maximumNumberOfLines = 1
        let measuredSize = probe.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude))
        titleTextSize = measuredSize
        subtitleTextSize = .zero

        let naturalWidth = Self.horizontalPadding * 2 + Self.iconSize
            + Self.iconTitleGap + ceil(measuredSize.width) + Self.titleSafety
        let usable = visible.flatMap { screen in windowFrame.map { screen.intersection($0) } ?? screen } ?? windowFrame
        let maxCompactWidth: CGFloat = 280
        let limit = min(maxCompactWidth, max(Self.minCardWidth, (usable?.width ?? naturalWidth + 8) - 8))
        cardWidth = min(limit, max(Self.minCardWidth, naturalWidth))
        let textW = max(1, cardWidth - Self.horizontalPadding * 2 - Self.iconSize - Self.iconTitleGap)

        titleLabel.attributedStringValue = attributed
        titleLabel.usesSingleLineMode = true
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingHead
        let titleH = ceil(measuredSize.height)

        cardHeight = max(28, titleH + 10)
        let panelSize = NSSize(width: cardWidth, height: cardHeight + Self.notchHeight)
        effectView.frame = NSRect(x: 0, y: 0, width: cardWidth, height: cardHeight + Self.notchHeight)
        let iconY = floor((cardHeight - Self.iconSize) / 2)
        iconView.image = FFIcon.template(icon, size: Self.iconSize)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.frame = NSRect(x: Self.horizontalPadding, y: iconY,
                                width: Self.iconSize, height: Self.iconSize)
        subtitleLabel.isHidden = true
        subtitleLabel.frame = .zero
        let textX = Self.horizontalPadding + Self.iconSize + Self.iconTitleGap
        let titleY = floor((cardHeight - titleH) / 2)
        titleLabel.frame = NSRect(x: textX, y: titleY, width: textW, height: titleH)

        let target = Self.frame(anchorRect: anchorScreenRect, panelSize: panelSize,
                                visibleFrame: visible, windowFrame: windowFrame)
        root.frame = NSRect(origin: .zero, size: panelSize)
        setFrame(target, display: true)
        // notch X 精确对齐 anchorRect.midX（即便面板被屏幕/窗口边界夹紧）。
        let notchX = anchorScreenRect.midX - target.minX
        lastNotchX = notchX
        let cardRect = CGRect(x: 0, y: 0, width: cardWidth, height: cardHeight)
        let maskPath = CGMutablePath()
        maskPath.addPath(FFContinuousCornerPath.cgPath(in: cardRect, cornerRadius: Self.cornerRadius))
        maskPath.move(to: CGPoint(x: notchX - 5, y: cardHeight))
        maskPath.addLine(to: CGPoint(x: notchX, y: cardHeight + Self.notchHeight))
        maskPath.addLine(to: CGPoint(x: notchX + 5, y: cardHeight))
        maskPath.closeSubpath()
        maskLayer.frame = effectView.bounds
        maskLayer.path = maskPath
    }

    private func parentWindowScreenVisibleFrame() -> NSRect? {
        (attachedParentWindow?.screen ?? NSScreen.main)?.visibleFrame
    }

    static func frame(anchorRect: NSRect, panelSize: NSSize,
                      visibleFrame: NSRect?, windowFrame: NSRect?) -> NSRect {
        var minX = visibleFrame?.minX ?? -.greatestFiniteMagnitude
        var maxX = visibleFrame?.maxX ?? .greatestFiniteMagnitude
        if let windowFrame {
            minX = max(minX, windowFrame.minX)
            maxX = min(maxX, windowFrame.maxX)
        }
        var x = anchorRect.midX - panelSize.width / 2
        if maxX - minX >= panelSize.width {
            x = min(max(x, minX + 4), maxX - 4 - panelSize.width)
        } else { x = minX }
        var y = anchorRect.minY - anchorGap - panelSize.height
        if let visibleFrame {
            let minY = visibleFrame.minY + 4
            let maxY = visibleFrame.maxY - 4 - panelSize.height
            if maxY >= minY { y = min(max(y, minY), maxY) }
        }
        return NSRect(x: x, y: y, width: panelSize.width, height: panelSize.height)
    }

    // MARK: - 测试钩子

    var statusTextForTesting: String { "" }
    var subtitleForTesting: String { subtitleText }
    var subtitleFieldFrameForTesting: NSRect { subtitleLabel.frame }
    var subtitleSizeForTesting: NSSize { subtitleTextSize }
    var stateForTesting: State { state }
    var panelForTesting: NSPanel { self }
    var titleFieldFrameForTesting: NSRect { titleLabel.frame }
    var titleLabelForTesting: NSTextField { titleLabel }
    var cardCornerRadiusForTesting: CGFloat { Self.cornerRadius }
    var cardHeightForTesting: CGFloat { cardHeight }
    var notchLayerForTesting: CAShapeLayer { maskLayer }
    var notchTipXForTesting: CGFloat { lastNotchX }
    var maskLayerForTesting: CAShapeLayer { maskLayer }
    var iconFrameForTesting: NSRect { iconView.frame }
    var labelFrameForTesting: NSRect { titleLabel.frame }
    var effectViewFrameForTesting: NSRect { effectView.frame }
    var titleSuperviewIsEffectViewForTesting: Bool { titleLabel.superview === effectView }
    var iconSuperviewIsEffectViewForTesting: Bool { iconView.superview === effectView }
    var isTitleCardStyleForTesting: Bool {
        Self.cornerRadius == 10 && Self.cornerRadius < cardHeight / 2
    }

    func handleDismissingEventForTesting() {
        if state != .hidden { hideImmediately() }
    }
    func simulateMouseDownForTesting() { handleDismissingEventForTesting() }
    func simulateKeyDownForTesting() { handleDismissingEventForTesting() }
    func simulateScrollWheelForTesting() { handleDismissingEventForTesting() }
}

/// 兼容旧类型名。
typealias FFPillHoverTipPanel = FFTooltipWidget
