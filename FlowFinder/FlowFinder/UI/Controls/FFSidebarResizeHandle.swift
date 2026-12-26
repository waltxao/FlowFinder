import AppKit

/// B03（Plan 08 · M4）：侧栏独立调宽把手。
///
/// 真缺陷现场：卡片流接管后 `paneSplitView.isHidden = true`，`mainSplitView.visibleSubviewCount`
/// 从 2 降到 1，`FFSplitView.mouseDown` 的 `guard visibleSubviewCount >= 2` 直接早退；
/// 而 `cardDeck.stageView`（`ffRegion == .window`）正压在 `mainSplitView` 上方 ——
/// 结果在侧栏右沿拖动调宽，命中的是 `.window`，**整个窗口被拖走**。
///
/// 本把手是那条缝上唯一合法的调宽入口：
/// · 遵循 `FFRegionAware` 返回 `.panel`，从根上阻断 `.dragWindow`；
/// · 16pt 宽热区，悬停显示 `.resizeLeftRight` 光标 + 2pt 主色竖条；
/// · 只改自己的 `onDrag` 回调，宽度写入与持久化全在 L1（它才知道 splitView 与偏好）。
///
/// 依赖铁律：只 import AppKit，不认识任何窗口控制器。
class FFResizeHandle: NSView, FFRegionAware {

    enum Metrics {
        /// 热区宽度（计划值 14pt）。
        static let hitWidth: CGFloat = 14
        /// 02 终局：实际可拖热区拓宽到 16pt（hitWidth 保留为旧测试兼容常量）。
        static let effectiveHitWidth: CGFloat = 16
        /// 悬停时可见的竖条宽度 / 高度比例。
        static let barWidth: CGFloat = 2
        static let barHeightRatio: CGFloat = 0.42
        /// 拖动时的可视宽度（加宽一档，给「正在调整」的手感）。
        static let barWidthActive: CGFloat = 2.5

        /// Plan 10C-R2 · T1.2：把手中心相对「侧栏玻璃右沿」的横向偏移。
        ///
        /// 必须落在「侧栏 ↔ 首卡」那条 10pt 缝的**正中**（= 5pt）。
        /// 写成推导式而不是字面量：`FFSidebarMetrics.outerInset` 从 8 归零之后，
        /// 玻璃右沿就等于 `sidebarView.trailingAnchor`，偏移从此是纯几何量；
        /// 以后若再调整缝宽，把手与舞台左沿会一起动，不会再出现「把手偏了 4pt」。
        static var seamCenterOffset: CGFloat { FFSidebarMetrics.cardGap / 2 }
    }

    /// 面板区 —— 本视图上的按下绝不翻译成拖窗口。
    var ffRegion: FFRegion { .panel }

    /// 拖动中：水平位移（pt，向右为正）。
    var onDragBegan: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    /// 松手（L1 在这里持久化宽度）。
    var onDragEnded: (() -> Void)?

    private let bar = NSView()
    private var tracking: NSTrackingArea?
    private var dragOriginX: CGFloat = 0
    private var dragging = false
    private var hovering = false {
        didSet { guard hovering != oldValue else { return }; updateBarVisibility() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = true
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFSidebarResizeHandle 不支持 IB 初始化") }

    private func build() {
        bar.wantsLayer = true
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.alphaValue = 0
        addSubview(bar)
        updateBarVisibility()
    }

    override func layout() {
        super.layout()
        let width = dragging ? Metrics.barWidthActive : Metrics.barWidth
        let height = bounds.height * Metrics.barHeightRatio
        // Plan 10C-R2 · T1.2：竖条**恒居中于热区**，热区中心由窗口层的约束钉在缝正中
        // （见 MainWindowController.setupUI 的 seamCenterOffset）。这里不参与横向定位，
        // 免得「热区宽度变化」把竖条自己推出缝外。
        bar.frame = NSRect(x: (bounds.width - width) / 2,
                           y: (bounds.height - height) / 2,
                           width: width,
                           height: height)
        bar.layer?.ff_applyContinuousCorner(width / 2)
        bar.layer?.backgroundColor = ffLayerColor(FFAccent.current.withAlphaComponent(dragging ? 0.92 : 0.60),
                                                 in: effectiveAppearance)
    }

    private func updateBarVisibility() {
        guard hovering || dragging else {
            bar.layer?.removeAllAnimations()
            bar.alphaValue = 0
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FFAccessibilityDisplay.reduceMotion ? 0 : 0.10
            bar.animator().alphaValue = 1
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        if hovering, !dragging, let window {
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            hovering = window.isKeyWindow && bounds.contains(local)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    // 拖动时把手本身也在移动，松手位置可能没有配对的 mouseExited。
    private func clearInteraction() {
        let wasDragging = dragging
        dragging = false
        hovering = false
        needsLayout = true
        bar.layer?.removeAllAnimations()
        bar.alphaValue = 0
        if wasDragging { onDragEnded?() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        clearInteraction()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
            clearInteraction()
        }
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(windowLostFocus),
                                                   name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func windowLostFocus() { clearInteraction() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let onDoubleClick { onDoubleClick(); return }
        dragging = true
        onDragBegan?()
        dragOriginX = event.locationInWindow.x
        needsLayout = true
        updateBarVisibility()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let delta = event.locationInWindow.x - dragOriginX
        let stepped = delta.rounded(.towardZero)
        guard abs(stepped) >= 1 else { return }
        dragOriginX += stepped
        onDrag?(stepped)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        needsLayout = true
        hovering = !isHiddenOrHasHiddenAncestor && bounds.contains(convert(event.locationInWindow, from: nil))
        updateBarVisibility()
        onDragEnded?()
    }

    // MARK: - 测试访问器

    var isHoveringForTesting: Bool { hovering }
    var isDraggingForTesting: Bool { dragging }
    var barFrameForTesting: NSRect { bar.frame }
    var barAlphaForTesting: CGFloat { bar.alphaValue }
}

final class FFSidebarResizeHandle: FFResizeHandle {}
