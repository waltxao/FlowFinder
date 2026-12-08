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
/// · 14pt 宽热区，悬停显示 `.resizeLeftRight` 光标 + 3pt 主色竖条；
/// · 只改自己的 `onDrag` 回调，宽度写入与持久化全在 L1（它才知道 splitView 与偏好）。
///
/// 依赖铁律：只 import AppKit，不认识任何窗口控制器。
final class FFSidebarResizeHandle: NSView, FFRegionAware {

    enum Metrics {
        /// 热区宽度（计划值 14pt）。
        static let hitWidth: CGFloat = 14
        /// 悬停时可见的竖条宽度 / 高度比例。
        static let barWidth: CGFloat = 3
        static let barHeightRatio: CGFloat = 0.42
        /// 拖动时的可视宽度（加宽一档，给「正在调整」的手感）。
        static let barWidthActive: CGFloat = 4
    }

    /// 面板区 —— 本视图上的按下绝不翻译成拖窗口。
    var ffRegion: FFRegion { .panel }

    /// 拖动中：水平位移（pt，向右为正）。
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
        bar.frame = NSRect(x: (bounds.width - width) / 2,
                           y: (bounds.height - height) / 2,
                           width: width,
                           height: height)
        bar.layer?.ff_applyContinuousCorner(width / 2)
        bar.layer?.backgroundColor = ffLayerColor(FFAccent.current.withAlphaComponent(dragging ? 0.92 : 0.60),
                                                 in: effectiveAppearance)
    }

    private func updateBarVisibility() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            bar.animator().alphaValue = (hovering || dragging) ? 1 : 0
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { dragging = false; hovering = false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        dragOriginX = event.locationInWindow.x
        needsLayout = true
        updateBarVisibility()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let delta = event.locationInWindow.x - dragOriginX
        guard abs(delta) > 0.5 else { return }
        dragOriginX = event.locationInWindow.x
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        needsLayout = true
        updateBarVisibility()
        onDragEnded?()
    }

    // MARK: - 测试访问器

    var isHoveringForTesting: Bool { hovering }
    var isDraggingForTesting: Bool { dragging }
    var barAlphaForTesting: CGFloat { bar.alphaValue }
}
