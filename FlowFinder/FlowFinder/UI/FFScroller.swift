import AppKit

/// 自定义细滚动条：透明轨道 + 半透明圆角 thumb（macOS overlay 风格）
/// 不依赖 NSUserDefaults AppleShowScrollBars，显式控制样式
/// 任务 S1: 解决"全局滚动条依然很粗"问题
class FFScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    private var hoverTrackingArea: NSTrackingArea?
    private var isPointerHovered = false {
        didSet {
            guard oldValue != isPointerHovered else { return }
            needsDisplay = true
        }
    }

    /// 创建水平方向滚动条。
    /// AppKit 的 `NSScroller.init(frame:)` 按 `frame.width > frame.height` 判定方向；
    /// 若以 `.zero` 创建并赋给 `horizontalScroller`，会被误判为竖向滚动条，导致底部滑块无法拖动。
    static func horizontal() -> FFScroller {
        FFScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 15))
    }

    /// 创建垂直方向滚动条。
    static func vertical() -> FFScroller {
        FFScroller(frame: NSRect(x: 0, y: 0, width: 15, height: 100))
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureStyle()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureStyle()
    }

    private func configureStyle() {
        scrollerStyle = .overlay
        // 使用 .regular 保留舒适的 15pt 透明热区，实际视觉仍由 drawKnob 画成细胶囊。
        controlSize = .regular
        wantsLayer = true
        layer?.backgroundColor = .clear
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isPointerHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isPointerHovered = false
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // 透明轨道，不绘制背景槽
    }

    override func drawKnob() {
        let rawKnob = rect(for: .knob)
        guard !rawKnob.isEmpty else { return }

        let isHorizontal = bounds.width > bounds.height
        let targetThickness: CGFloat = isPointerHovered ? 7.0 : 5.5
        let thumbRect: NSRect
        if isHorizontal {
            let thickness = min(targetThickness, max(3, rawKnob.height - 2))
            let insetX = min(2, rawKnob.width * 0.1)
            let y = rawKnob.midY - thickness / 2
            thumbRect = NSRect(x: rawKnob.minX + insetX,
                               y: y,
                               width: max(thickness, rawKnob.width - insetX * 2),
                               height: thickness)
        } else {
            let thickness = min(targetThickness, max(3, rawKnob.width - 2))
            let insetY = min(2, rawKnob.height * 0.1)
            let x = rawKnob.midX - thickness / 2
            thumbRect = NSRect(x: x,
                               y: rawKnob.minY + insetY,
                               width: thickness,
                               height: max(thickness, rawKnob.height - insetY * 2))
        }

        let radius = min(thumbRect.width, thumbRect.height) / 2
        let path = FFContinuousCornerPath.bezierPath(in: thumbRect, cornerRadius: radius)
        let alpha: CGFloat = isPointerHovered ? 0.52 : 0.34
        NSColor.labelColor.withAlphaComponent(alpha).setFill()
        path.fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        // 透明轨道，不绘制背景
        NSColor.clear.setFill()
        dirtyRect.fill()
        drawKnob()
    }

    // 标记需要重绘（floatValue 变化时）
    override var floatValue: Float {
        didSet {
            needsDisplay = true
        }
    }
}
