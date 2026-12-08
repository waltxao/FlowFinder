import AppKit

/// v0.8.1 Task 1.1：顶栏圆形图标按钮。
///
/// 规格来源：架构文档 :102（42pt 顶栏 ◧ → ‹ → › → ↩ + ⊞/⇄/🔍/🧩/⚙️）、
/// :444 图标清单、设计系统 HTML .circle-btn（26×26 / .sm 24×24 / 0.5pt 描边 /
/// hover 上浮 0.5pt / disabled 0.30 透明度）。
///
/// 与 FFHoverIconButton 的分工：那个是方形 6pt 圆角 hover 底的通用图标按钮（工具栏在用），
/// 这个严格画圆并使用 AppKit 原生 toolTip（G05 起不再自绘悬停浮层）。
final class FFCircleIconButton: NSButton {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 常规直径（设计系统 .circle-btn）
    static let regularDiameter: CGFloat = 26
    /// 紧凑直径（设计系统 .circle-btn.sm；窗口 ≤ 860pt 时使用）
    static let compactDiameter: CGFloat = 24
    /// 图标点尺寸（架构文档「顶栏导航 14pt .regular」）
    static let regularGlyph: CGFloat = 14
    /// 紧凑态图标点尺寸
    static let compactGlyph: CGFloat = 13

    /// 激活态：accent 淡底（设计系统 .circle-btn.active），侧栏展开 / 工具卡打开时置 true。
    var isActive = false {
        didSet { guard isActive != oldValue else { return }; needsDisplay = true }
    }

    /// 主操作态：accent 实底 + 白色图标（设计系统 .circle-btn.primary 的 color:#fff）。
    var isPrimary = false {
        didSet {
            guard isPrimary != oldValue else { return }
            updateGlyphTint()
            needsDisplay = true
        }
    }

    /// 悬停提示文案。G05 起直接写进 AppKit 原生 toolTip（系统气泡已足够贴合设计稿）。
    var tooltipText: String = "" {
        didSet { tooltipTextDidChange() }
    }

    private(set) var isCompact = false

    /// 悬停状态变化回调（总览钮用它做 350ms 弹性展开）。
    var onHoverChanged: ((Bool) -> Void)?

    private var iconName: FFIconName = FFIconName("circle")
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            needsDisplay = true
            onHoverChanged?(hovering)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureBase()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureBase()
    }

    convenience init(icon: FFIconName,
                     tooltip: String,
                     target: AnyObject?,
                     action: Selector) {
        self.init(frame: .zero)
        setIcon(icon)
        tooltipText = tooltip
        // Swift 铁律：属性观察器在「类自己的初始化器」里不触发，
        // 所以上面那行 `tooltipText = tooltip` 不会跑到 didSet 里，
        // 必须显式再调一次，否则用这个构造器建的圆钮全都拿不到 toolTip。
        tooltipTextDidChange()
        self.target = target
        self.action = action
    }

    private func configureBase() {
        bezelStyle = .inline
        isBordered = false
        imagePosition = .imageOnly
        setButtonType(.momentaryChange)
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        updateGlyphTint()
    }

    /// 图标颜色唯一真源：主操作态用白色（压在 accent 实底上），其余用次级文字色。
    /// 失效态统一压到 0.3 alpha。
    private func updateGlyphTint() {
        let base: NSColor = isPrimary ? .white : NSColor.secondaryLabelColor
        contentTintColor = isEnabled ? base : base.withAlphaComponent(0.3)
    }

    // MARK: - 图标 / 紧凑态

    func setIcon(_ icon: FFIconName) {
        iconName = icon
        image = FFIcon.template(icon, size: isCompact ? Self.compactGlyph : Self.regularGlyph)
        needsDisplay = true
    }

    func setCompact(_ compact: Bool) {
        guard isCompact != compact else { return }
        isCompact = compact
        image = FFIcon.template(iconName, size: compact ? Self.compactGlyph : Self.regularGlyph)
        needsDisplay = true
    }

    /// 当前直径（常规 26 / 紧凑 24）。
    var diameter: CGFloat { isCompact ? Self.compactDiameter : Self.regularDiameter }

    /// G05：浮层改回 AppKit 原生 toolTip（macOS 26 的系统气泡样式已与设计稿一致），
    /// 自绘 FFHoverTooltip 只保留源码待 G12 审批删除。
    private func tooltipTextDidChange() {
        toolTip = tooltipText.isEmpty ? nil : tooltipText
    }

    // MARK: - 悬停

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited,
                                                 .activeInKeyWindow,
                                                 .inVisibleRect],
                                       owner: self,
                                       userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        hovering = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovering = false }
    }

    override var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            updateGlyphTint()
            needsDisplay = true
        }
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        let d = diameter
        let circle = NSRect(x: (bounds.width - d) / 2,
                            y: (bounds.height - d) / 2,
                            width: d,
                            height: d)
        let fillAlpha: CGFloat = isEnabled ? 1 : 0.35
        // 圆底必须用 NSBezierPath(ovalIn:).fill()；NSRect.fill() 是矩形填充，
        // 会把主按钮画成实心方块（真机 24×24pt 灰方块缺陷的根因）。
        let shape = NSBezierPath(ovalIn: circle)
        if isPrimary {
            FFAccent.current.withAlphaComponent(0.95 * fillAlpha).setFill()
            shape.fill()
        } else if isActive {
            FFAccent.current.withAlphaComponent(0.16 * fillAlpha).setFill()
            shape.fill()
        } else if hovering && isEnabled {
            NSColor.secondaryLabelColor.withAlphaComponent(0.12).setFill()
            shape.fill()
        }

        let border = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
        let strokeColor: NSColor = isPrimary
            ? FFAccent.current.withAlphaComponent(0.9)
            : NSColor.separatorColor.withAlphaComponent(0.55 * fillAlpha)
        strokeColor.setStroke()
        border.lineWidth = 0.5
        border.stroke()

        super.draw(dirtyRect)
    }

    override var isOpaque: Bool { false }
}
