import AppKit
import Combine

// MARK: - 图标注水（任务进度）

/// 22pt 模板图标：已完成部分从底部向上注强调色，100% 注满。
final class FFWaterFillIconView: NSView {

    private let iconSize: CGFloat
    private let baseIcon = NSImageView()
    private let fillIcon = NSImageView()
    private let waterMask = CALayer()
    private(set) var progress: Double = 0

    var progressForTesting: Double { progress }

    init(icon: FFIconName, size: CGFloat) {
        self.iconSize = size
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        baseIcon.image = FFIcon.image(icon, size: size, color: .labelColor, style: .line)
        baseIcon.imageScaling = .scaleProportionallyUpOrDown
        baseIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(baseIcon)

        fillIcon.image = FFChromeIcon.image(icon, size: size)
        fillIcon.imageScaling = .scaleProportionallyUpOrDown
        fillIcon.contentTintColor = FFAccent.current
        fillIcon.translatesAutoresizingMaskIntoConstraints = false
        fillIcon.wantsLayer = true
        addSubview(fillIcon)

        waterMask.anchorPoint = .zero
        waterMask.position = .zero
        waterMask.bounds = CGRect(x: 0, y: 0, width: size, height: 0)
        waterMask.backgroundColor = NSColor.white.cgColor
        fillIcon.layer?.mask = waterMask

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            baseIcon.leadingAnchor.constraint(equalTo: leadingAnchor),
            baseIcon.trailingAnchor.constraint(equalTo: trailingAnchor),
            baseIcon.topAnchor.constraint(equalTo: topAnchor),
            baseIcon.bottomAnchor.constraint(equalTo: bottomAnchor),
            fillIcon.leadingAnchor.constraint(equalTo: leadingAnchor),
            fillIcon.trailingAnchor.constraint(equalTo: trailingAnchor),
            fillIcon.topAnchor.constraint(equalTo: topAnchor),
            fillIcon.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        fillIcon.isHidden = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("FFWaterFillIconView 不支持 IB 初始化") }

    func setProgress(_ value: Double, animated: Bool) {
        let clamped = min(1, max(0, value))
        let oldBounds = waterMask.bounds
        let newBounds = CGRect(x: 0, y: 0, width: iconSize, height: iconSize * clamped)
        progress = clamped

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        waterMask.bounds = newBounds
        CATransaction.commit()

        fillIcon.isHidden = clamped <= 0.001
        guard animated,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              abs(oldBounds.height - newBounds.height) > 0.01 else { return }
        let anim = CABasicAnimation(keyPath: "bounds")
        anim.fromValue = NSValue(rect: oldBounds)
        anim.toValue = NSValue(rect: newBounds)
        anim.duration = 0.30
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        waterMask.add(anim, forKey: "water")
    }
}

// MARK: - 40pt 玻璃圆钮基类

/// 底栏统一的 40pt 液态玻璃圆钮（v0.8.1 §7.5：与 40pt 折叠态药丸同高）。
/// 玻璃表面只负责材质；圆钮彼此独立，不共享药丸形容器。
class FFGlassCircleButton: NSView {

    static let diameter: CGFloat = 40
    static let radius: CGFloat = diameter / 2

    var onClick: (() -> Void)?

    let iconView = NSImageView()
    private let waterIcon = FFWaterFillIconView(icon: .listChecks, size: 22)
    /// v0.8.1 Task 2.3：AI 圆钮要在 ✦ / ⌕ 与两套文案之间切换，标签不再是常量。
    private var normalLabel: String
    private var normalHelp: String?
    /// 图标点尺寸（init 时定死，换图标沿用同尺寸，避免重建约束）。
    private let glyphSize: CGFloat
    /// 右键回调（AI 圆钮的物理 Kill Switch，架构文档 §4.1）。
    var onRightClick: (() -> Void)?
    private(set) var isTaskMode = false
    private(set) var isPressed = false
    private let hoverOverlay = NSView()
    private var hovering = false
    private var tracking: NSTrackingArea?

    var isTaskModeForTesting: Bool { isTaskMode }
    var waterProgressForTesting: Double? { isTaskMode ? waterIcon.progressForTesting : nil }
    var isPressedForTesting: Bool { isPressed }
    /// A1 v2 对比度审计：暴露图标是否 template（vibrancy 会重映射 template 内容）。
    var iconIsTemplateForTesting: Bool { iconView.image?.isTemplate ?? true }

    init(icon: FFIconName, iconSize: CGFloat, label: String, help: String? = nil) {
        normalLabel = label
        normalHelp = help
        glyphSize = iconSize
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.ff_applyContinuousCorner(Self.radius)
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: 2)

        installGlass()

        hoverOverlay.translatesAutoresizingMaskIntoConstraints = false
        hoverOverlay.wantsLayer = true
        hoverOverlay.layer?.ff_applyContinuousCorner(Self.radius)
        hoverOverlay.layer?.cornerCurve = .continuous
        hoverOverlay.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(hoverOverlay)

        // A1 v2（2026-11-01）：NSGlassEffectView 的 vibrancy 会把 template 图标按材质
        // 重映射为亮白——secondaryLabel/labelColor 语义色全部失效（实测 lum 155→255）。
        // 改用非 template 实色图（isTemplate=false），颜色烘焙进位图，不受 vibrancy 影响。
        iconView.image = FFIcon.image(icon, size: iconSize, color: .labelColor, style: .line)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = nil
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        waterIcon.isHidden = true
        addSubview(waterIcon)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.diameter),
            heightAnchor.constraint(equalToConstant: Self.diameter),
            hoverOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            hoverOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            hoverOverlay.topAnchor.constraint(equalTo: topAnchor),
            hoverOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize),
            waterIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            waterIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        setAccessibilityHelp(help ?? "")
        toolTip = help
    }

    required init?(coder: NSCoder) { fatalError("FFGlassCircleButton 不支持 IB 初始化") }

    /// v0.8.1 Task 2.3：切换图标（AI 圆钮 ✦ ↔ ⌕）。沿用 init 时定的图标点尺寸。
    func setIcon(_ icon: FFIconName) {
        iconView.image = FFIcon.image(icon, size: glyphSize, color: .labelColor, style: .line)
    }

    /// v0.8.1 Task 2.3：带色图标（AI 开态走 AI 紫，关态回落 labelColor）。
    func setIcon(_ icon: FFIconName, tint: NSColor) {
        iconView.image = FFIcon.image(icon, size: glyphSize, color: tint, style: .line)
    }

    /// v0.8.1 Task 2.3：切换文案与帮助（随 AI 开/关两态）。任务态不改，由 showTaskProgress 收口。
    func setContent(label: String, help: String?) {
        normalLabel = label
        normalHelp = help
        guard !isTaskMode else { return }
        setAccessibilityLabel(label)
        setAccessibilityHelp(help ?? "")
        toolTip = help
    }

    private func installGlass() {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.ff_applyContinuousCorner(Self.radius)
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        addSubview(host)

        // A1 v3（2026-11-01）：NSGlassEffectView 液态玻璃会把覆盖内容材质化——
        // 实色/非 template 图标实测仍被冲淡（lum≈157，白底不可辨）。暂退回
        // NSVisualEffectView 传统材质，图标对比恢复；玻璃样式随 R3 底坞重做再议。
        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.appearance = NSApp.appearance
        effect.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(effect)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            effect.topAnchor.constraint(equalTo: host.topAnchor),
            effect.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let border = NSView()
        border.translatesAutoresizingMaskIntoConstraints = false
        border.wantsLayer = true
        border.layer?.ff_applyContinuousCorner(Self.radius)
        border.layer?.cornerCurve = .continuous
        border.layer?.borderWidth = 0.5
        border.layer?.borderColor = ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.65),
                                                 in: effectiveAppearance)
        addSubview(border)
        NSLayoutConstraint.activate([
            border.leadingAnchor.constraint(equalTo: leadingAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.topAnchor.constraint(equalTo: topAnchor),
            border.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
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
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        hovering = true
        hoverOverlay.layer?.backgroundColor = FFAccent.current.withAlphaComponent(0.12).cgColor
        // A1 v2：实色图不走 tint，hover 用 overlay 高亮即可（原 tint 切换已无意义）。
        NSCursor.pointingHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hovering = false
        hoverOverlay.layer?.backgroundColor = NSColor.clear.cgColor
        NSCursor.arrow.set()
    }

    /// 任务模式：nil = 普通扳手/工具图标；有值 = 任务图标 + 图标注水。
    func showTaskProgress(_ progress: Double?, label: String = "任务") {
        let targetTask = progress != nil
        if let progress {
            waterIcon.setProgress(progress, animated: isTaskMode)
            setAccessibilityLabel(label)
            setAccessibilityValue("进度 \(Int((progress * 100).rounded()))%")
            setAccessibilityHelp("打开底栏工具，任务进度 \(Int((progress * 100).rounded()))%")
        } else {
            setAccessibilityLabel(normalLabel)
            setAccessibilityValue(nil)
            setAccessibilityHelp(normalHelp ?? "")
        }

        guard targetTask != isTaskMode else { return }
        isTaskMode = targetTask
        let incoming = targetTask ? waterIcon : iconView
        let outgoing = targetTask ? iconView : waterIcon
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard window != nil, !reduceMotion else {
            incoming.isHidden = false
            incoming.alphaValue = 1
            outgoing.isHidden = true
            outgoing.alphaValue = 1
            return
        }
        incoming.isHidden = false
        incoming.alphaValue = 0
        outgoing.isHidden = false
        outgoing.alphaValue = 1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            incoming.animator().alphaValue = 1
            outgoing.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            self?.settleCrossfade()
        }
        FFMotion.settle(after: 0.20) { [weak self] in self?.settleCrossfade() }
    }

    /// 图标交叉淡入的收口（幂等）：锁屏 / 离屏时动画回调不触发，靠 FFMotion.settle 兜底。
    private func settleCrossfade() {
        let target = isTaskMode ? waterIcon : iconView
        let other = isTaskMode ? iconView : waterIcon
        other.isHidden = true
        other.alphaValue = 1
        target.isHidden = false
        target.alphaValue = 1
    }

    override var mouseDownCanMoveWindow: Bool { false }

    /// 窗口未激活时首击也要生效（否则第一次点击只激活窗口）。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        !isHidden && alphaValue > 0.01
    }

    /// 整颗圆钮都是热区：图标子视图不拦截点击。
    /// 隐藏/淡出中的圆钮必须返回 nil——工具钮与关闭钮共用同一位置，
    /// 若隐藏视图仍参与命中，后添加的关闭钮会吞掉工具钮的点击。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isHidden else { return false }
        onClick?()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        animatePressDown()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !bounds.contains(point) {
            isPressed = false
            animatePressUp()
        }
    }

    /// 右键：AI 圆钮的物理 Kill Switch（架构文档 §4.1「右键点击底坞 AI 圆钮」）。
    /// 未设置回调时回退默认菜单行为。
    override func rightMouseDown(with event: NSEvent) {
        guard let onRightClick else {
            super.rightMouseDown(with: event)
            return
        }
        onRightClick()
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        animatePressUp()
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        onClick?()
    }

    private func animatePressDown() {
        guard let layer,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        layer.removeAnimation(forKey: "press")
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 1.0
        anim.toValue = 0.94
        anim.duration = 0.08
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        layer.add(anim, forKey: "press")
    }

    private func animatePressUp() {
        guard let layer,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        layer.removeAnimation(forKey: "press")
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.94
        spring.toValue = 1.0
        spring.mass = 1
        spring.stiffness = 260
        spring.damping = 14
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        layer.add(spring, forKey: "press")
    }
}

// MARK: - 工具入口 / 关闭

/// 默认态右端 40pt AI 圆钮：与折叠详情药丸同高（v0.8.1 唯一右侧圆钮）。
/// v0.8.1 Task 2.3：默认 ✦（AI 输入条入口，⌘K）；Kill Switch 关闭后退回 ⌕（仅本地规则）。
/// 右键 = Kill Switch 开关（架构文档 §4.1）。
final class FFRoundToolButton: FFGlassCircleButton {
    init() {
        super.init(icon: .sparkles, iconSize: 22, label: "AI 输入", help: "打开 AI 输入条 (⌘K)")
    }
    required init?(coder: NSCoder) { fatalError("FFRoundToolButton 不支持 IB 初始化") }

    /// Kill Switch 双态：开 = ✦（AI 紫）+ AI 文案；关 = ⌕（次级灰）+ 本地搜索文案。
    func setAIMode(enabled: Bool) {
        if enabled {
            setIcon(.sparkles, tint: FFDesign.Color.aiAccent)
            setContent(label: "AI 输入", help: "打开 AI 输入条 (⌘K)")
        } else {
            setIcon(.search, tint: .secondaryLabelColor)
            setContent(label: "本地搜索", help: "AI 已关闭（仅本地规则）")
        }
    }
}

/// 工具态右端 40pt × 关闭钮；× 是唯一手动关闭入口。
final class FFCloseToolButton: FFGlassCircleButton {
    init() {
        super.init(icon: .x, iconSize: 20, label: "关闭工具", help: "返回详情栏")
    }
    required init?(coder: NSCoder) { fatalError("FFCloseToolButton 不支持 IB 初始化") }
}

/// 单个工具圆钮：独立 40pt 玻璃圆，不带文字。
final class FFToolCircleButton: FFGlassCircleButton {
    let entry: FFToolPageCatalog.Entry
    var toolIDForTesting: String { entry.tool.id }

    init(entry: FFToolPageCatalog.Entry) {
        self.entry = entry
        super.init(icon: entry.tool.icon,
                   iconSize: 22,
                   label: entry.tool.title,
                   help: entry.tool.contextHint)
        setAccessibilityEnabled(entry.availability.isAvailable)
    }

    required init?(coder: NSCoder) { fatalError("FFToolCircleButton 不支持 IB 初始化") }
}

// MARK: - 详情圆（工具态左侧，只显示当前文件图标）

final class FFDetailsCircleView: NSView {
    private let iconView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.ff_applyContinuousCorner(FFGlassCircleButton.radius)
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: 2)

        installGlass()

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: FFGlassCircleButton.diameter),
            heightAnchor.constraint(equalToConstant: FFGlassCircleButton.diameter),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("FFDetailsCircleView 不支持 IB 初始化") }

    private func installGlass() {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.ff_applyContinuousCorner(FFGlassCircleButton.radius)
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        addSubview(host)

        // A1 v3 同批（2026-11-01）：NSGlassEffectView 液态玻璃把覆盖内容材质化致图标发糊，
        // 与 FFGlassCircleButton 同因同修——回退 NSVisualEffectView 传统材质。
        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.appearance = NSApp.appearance
        effect.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(effect)
        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            effect.topAnchor.constraint(equalTo: host.topAnchor),
            effect.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func updateIcon(_ image: NSImage?) {
        iconView.image = image ?? FFIcon.image(.folder, size: 32, color: .secondaryLabelColor)
    }
}

// MARK: - 工具簇（独立圆钮，无药丸容器）

/// N 个独立 40pt 工具圆：右对齐紧贴关闭钮；宽度不足时先压缩间隙 8→2，再横向滚动。
final class FFToolsClusterView: NSView {

    static let gap: CGFloat = 8
    static let compressedGap: CGFloat = 2

    var onRun: ((FFToolPageCatalog.Entry) -> Void)?
    /// 任务中心圆的注水进度；nil = 无任务（但此时通常已被可用性过滤掉）。
    var taskProgress: Double?

    private let scrollView = NSScrollView()
    private let documentView = FFToolsClusterDocumentView()
    private let stack = NSStackView()
    private var buttons: [FFToolCircleButton] = []
    private var documentWidth: NSLayoutConstraint!

    var spacingForTesting: CGFloat { stack.spacing }
    var isHorizontallyScrollableForTesting: Bool { scrollView.hasHorizontalScroller }
    var documentWidthForTesting: CGFloat { documentWidth.constant }
    var toolButtonsForTesting: [FFToolCircleButton] { buttons }
    var toolIDsForTesting: [String] { buttons.map(\.toolIDForTesting) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = false
        setup()
    }

    required init?(coder: NSCoder) { fatalError("FFToolsClusterView 不支持 IB 初始化") }

    private func setup() {
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = Self.gap
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)

        documentWidth = documentView.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            documentWidth,

            // 右对齐：最右工具圆紧贴簇右缘（簇右缘再让 8pt 给关闭钮）
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: documentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: documentView.leadingAnchor),
        ])
    }

    func update(entries: [FFToolPageCatalog.Entry]) {
        for button in buttons {
            stack.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        buttons.removeAll()

        for entry in entries {
            let button = FFToolCircleButton(entry: entry)
            if entry.tool.id == "task-center", let taskProgress {
                button.showTaskProgress(taskProgress, label: entry.tool.title)
            }
            button.onClick = { [weak self] in self?.onRun?(entry) }
            stack.addArrangedSubview(button)
            buttons.append(button)
        }
        needsLayout = true
        updateSpacing()
    }

    /// 进度变化时只更新任务中心圆的水位，不重建圆钮/不重播入场动画。
    func setTaskProgress(_ progress: Double?) {
        taskProgress = progress
        guard let progress,
              let button = buttons.first(where: { $0.toolIDForTesting == "task-center" }) else { return }
        button.showTaskProgress(progress, label: button.entry.tool.title)
    }

    // MARK: - 开合动画（从 × 一侧向左弹簧滑出；关闭反向）

    func animateEntrance() {
        guard window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            resetAnimationState()
            return
        }
        let now = CACurrentMediaTime()
        for (offset, button) in buttons.reversed().enumerated() {
            guard let layer = button.layer else { continue }
            let delay = Double(offset) * 0.025
            layer.removeAnimation(forKey: "toolEntrance")
            layer.removeAnimation(forKey: "toolEntranceFade")

            let spring = CASpringAnimation(keyPath: "transform.translation.x")
            spring.fromValue = FFGlassCircleButton.diameter
            spring.toValue = 0
            spring.mass = 1
            spring.stiffness = 190
            spring.damping = 14
            spring.initialVelocity = 0
            spring.beginTime = now + delay
            spring.fillMode = .backwards
            spring.duration = max(0.34, spring.settlingDuration)
            layer.add(spring, forKey: "toolEntrance")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.14
            fade.beginTime = now + delay
            fade.fillMode = .backwards
            layer.add(fade, forKey: "toolEntranceFade")
        }
    }

    func animateExit() {
        guard window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            resetAnimationState()
            return
        }
        let now = CACurrentMediaTime()
        for (offset, button) in buttons.reversed().enumerated() {
            guard let layer = button.layer else { continue }
            let delay = Double(offset) * 0.015
            layer.removeAnimation(forKey: "toolEntrance")
            layer.removeAnimation(forKey: "toolEntranceFade")

            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = 0
            slide.toValue = FFGlassCircleButton.diameter
            slide.duration = 0.20
            slide.beginTime = now + delay
            slide.fillMode = .forwards
            slide.isRemovedOnCompletion = false
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(slide, forKey: "toolEntrance")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.16
            fade.beginTime = now + delay
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer.add(fade, forKey: "toolEntranceFade")
        }
    }

    func resetAnimationState() {
        for button in buttons {
            button.layer?.removeAnimation(forKey: "toolEntrance")
            button.layer?.removeAnimation(forKey: "toolEntranceFade")
            button.layer?.opacity = 1
            button.layer?.transform = CATransform3DIdentity
        }
    }

    override func layout() {
        super.layout()
        updateSpacing()
    }

    /// 先压缩间隙，仍放不下再横向滚动（内容右对齐，默认滚到最右端）。
    private func updateSpacing() {
        guard bounds.width > 0 else { return }
        let count = CGFloat(buttons.count)
        let gaps = CGFloat(max(0, buttons.count - 1))
        let needAtGap8 = count * FFGlassCircleButton.diameter + gaps * Self.gap
        let needAtGap2 = count * FFGlassCircleButton.diameter + gaps * Self.compressedGap

        let gap: CGFloat
        let width: CGFloat
        let scrollable: Bool
        if needAtGap8 <= bounds.width {
            gap = Self.gap
            width = bounds.width
            scrollable = false
        } else if needAtGap2 <= bounds.width {
            gap = Self.compressedGap
            width = bounds.width
            scrollable = false
        } else {
            gap = Self.compressedGap
            width = needAtGap2
            scrollable = true
        }

        if abs(stack.spacing - gap) > 0.01 { stack.spacing = gap }
        if abs(documentWidth.constant - width) > 0.01 { documentWidth.constant = width }
        if scrollView.hasHorizontalScroller != scrollable {
            scrollView.hasHorizontalScroller = scrollable
        }
        if scrollable {
            let maxX = max(0, width - bounds.width)
            scrollView.contentView.scroll(to: NSPoint(x: maxX, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}

private final class FFToolsClusterDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - 协调器

/// 默认态：40pt 药丸详情栏 + 40pt 工具圆钮（同高，右侧唯一圆钮）。
/// 展开态：工具圆钮隐藏，详情栏成为铺满宽度的胶囊。
/// 工具态：详情栏缩成左侧 40pt 图标圆，工具按钮变 ×，N 个独立 40pt 工具圆紧贴 ×。
/// 执行工具后自动回到默认态；关闭只认 ×；上下文变化只刷新圆钮。
final class FFToolsModuleCoordinator {

    private let container: NSView
    private let detailsBar: ExpandableDetailsBar
    private let side: PaneSide
    private let contextProvider: () -> FFToolContext?
    /// B2：固定底坞宽度（单栏 340/568/552，双栏 180/402/402），由控制器按档位注入。
    var dockBarWidthProvider: ((FFDetailsTier) -> CGFloat)?
    /// v0.8.1 Task 2.3：AI 圆钮左键 → 打开/关闭 AI 输入条（⌘K 同入口）。
    var onAICommandRequested: (() -> Void)?
    /// v0.8.1 Task 2.3：AI 圆钮右键 → Kill Switch 开关（架构文档 §4.1）。
    var onKillSwitchRequested: (() -> Void)?
    private let taskSummaryProvider: () -> FFTaskSummary

    let button = FFRoundToolButton()
    let closeButton = FFCloseToolButton()
    let cluster = FFToolsClusterView()
    let detailsCircle = FFDetailsCircleView(frame: .zero)

    private(set) var isToolsOpen = false
    private var detailsBarTrailingConstraint: NSLayoutConstraint!
    private var detailsBarWidthConstraint: NSLayoutConstraint!
    /// v0.8.1 Task 2.2：底坞距底偏移（终端抽屉关闭 8 / 打开 144）。
    /// 四枚圆钮与详情栏必须整体上移，否则抽屉会盖住它们。
    private var dockBottomConstraints: [NSLayoutConstraint] = []
    private(set) var dockBottomOffset: CGFloat = FFDockLayoutContract.outerInset
    private var morphGeneration = 0
    /// 开合形变时长（秒）。收口兜底按它 + 余量排程，改时长只改这一处。
    private static let morphOpenDuration: TimeInterval = 0.34
    private static let morphCloseDuration: TimeInterval = 0.26
    private var lastRefreshSignature: String?
    private var currentTaskSummary: FFTaskSummary
    private var taskCancellables = Set<AnyCancellable>()

    var isToolsOpenForTesting: Bool { isToolsOpen }
    var toolButtonForTesting: FFRoundToolButton { button }
    var closeButtonForTesting: FFCloseToolButton { closeButton }
    var clusterForTesting: FFToolsClusterView { cluster }
    var detailsCircleForTesting: FFDetailsCircleView { detailsCircle }
    var detailsBarTrailingConstraintForTesting: NSLayoutConstraint { detailsBarTrailingConstraint }

    /// v0.8.1 Task 2.2：底坞距底偏移（终端抽屉开关时整组圆钮跟着上移）。
    func setDockBottomOffset(_ offset: CGFloat) {
        guard abs(dockBottomOffset - offset) > 0.01 else { return }
        dockBottomOffset = offset
        for c in dockBottomConstraints { c.constant = -offset }
        container.superview?.needsLayout = true
        container.needsLayout = true
    }

    var dockBottomOffsetForTesting: CGFloat { dockBottomOffset }

    init(container: NSView,
         detailsBar: ExpandableDetailsBar,
         side: PaneSide,
         contextProvider: @escaping () -> FFToolContext?,
         taskSummaryProvider: @escaping () -> FFTaskSummary = { FFTaskPresence.summary() }) {
        self.container = container
        self.detailsBar = detailsBar
        self.side = side
        self.contextProvider = contextProvider
        self.taskSummaryProvider = taskSummaryProvider
        self.currentTaskSummary = taskSummaryProvider()
    }

    /// G02（2026-11-29）：统一底坞接管后，外挂 40pt ✦ 圆钮永久退场。
    ///
    /// 为什么必须隐藏而不是留着：统一底坞把 ✦ 放进自己的槽位序列（K >= 2 恒定最右），
    /// 外挂圆钮继续画就会在 28pt 非焦点小药丸上下各戳出 6pt，并且 44pt 态会和
    /// SwiftUI 主药丸抢同一段右边缘 —— 这是 26112902 真机最刺眼的两处。
    /// 工具簇、关闭钮、详情圆不受影响（它们仍由本协调器管理）。
    static let unifiedDockOwnsAIOrb = true
    func install() {
        cluster.translatesAutoresizingMaskIntoConstraints = false
        detailsCircle.translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        container.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(containerFrameDidChange(_:)),                                               name: NSView.frameDidChangeNotification,                                               object: container)

        container.addSubview(cluster)
        container.addSubview(detailsCircle)
        container.addSubview(button)
        container.addSubview(closeButton)

        // G02（2026-11-29）：统一底坞接管后，右侧不再让位给外挂圆钮 —— ✦ 圆钮已进底坞自己的
        // 槽位序列（K >= 2 恒定最右），因此详情栏直接铺到右侧 8pt。
        detailsBarTrailingConstraint = detailsBar.trailingAnchor.constraint(
            equalTo: container.trailingAnchor, constant: -FFDockLayoutContract.outerInset)
        // 工具簇开合时临时用宽度约束把详情栏缩成 40pt 圆；平时由 trailing 决定宽度。
        detailsBarWidthConstraint = detailsBar.widthAnchor.constraint(equalToConstant: FFGlassCircleButton.diameter)
        detailsBarWidthConstraint.isActive = false

        NSLayoutConstraint.activate([
            detailsBarTrailingConstraint,

            button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            // 2026-11-27 底坞 44pt：40pt AI 圆钮必须与胶囊正中对齐（底边对齐会差 2pt）。
            // 圆钮由此跟随详情栏中线，终端抽屉上移时自动跟着走，不再单独改底边常量。
            button.centerYAnchor.constraint(equalTo: detailsBar.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),

            detailsCircle.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),

            cluster.leadingAnchor.constraint(equalTo: detailsCircle.trailingAnchor, constant: 8),
            cluster.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            cluster.heightAnchor.constraint(equalToConstant: FFGlassCircleButton.diameter),
        ])

        // v0.8.1 Task 2.2：底边约束统一收集，终端抽屉开合时整组改常量。
        dockBottomConstraints = [
            closeButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -dockBottomOffset),
            detailsCircle.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -dockBottomOffset),
            cluster.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -dockBottomOffset),
        ]
        NSLayoutConstraint.activate(dockBottomConstraints)

        detailsCircle.isHidden = true
        cluster.isHidden = true
        closeButton.isHidden = true

        // v0.8.1 Task 2.3：圆钮主职责从「打开工具簇」改为「打开 AI 输入条」，
        // 右键挂 Kill Switch。工具簇改由「工具 ▸ 底栏工具…」菜单驱动（openTools 仍公有）。
        button.onClick = { [weak self] in self?.onAICommandRequested?() }
        button.onRightClick = { [weak self] in self?.onKillSwitchRequested?() }
        closeButton.onClick = { [weak self] in self?.closeTools() }
        cluster.onRun = { [weak self] entry in self?.run(entry) }
        detailsBar.onExpansionChanged = { [weak self] expanded in
            self?.detailsBarExpansionDidChange(expanded)
        }
        detailsBar.onTierChanged = { [weak self] in
            self?.updateDockBarWidth()
        }

        applyTaskSummary(currentTaskSummary)
        Publishers.CombineLatest(FFTaskService.shared.$tasks,
                                 TaskSchedulerManager.shared.$allTasks)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                self.applyTaskSummary(self.taskSummaryProvider())
            }
            .store(in: &taskCancellables)

        updateDockBarWidth()
    }

    /// G02：统一底坞接管 ✦ 圆钮后，外挂圆钮永久隐藏（详见 `unifiedDockOwnsAIOrb` 的说明）。
    /// 工具簇仍可用：`openTools()` 由菜单驱动，`button` 只是不再上屏。
    private var legacyOrbForceHidden = true

    /// 由 `ExpandableDetailsBar.onLegacyToolOrbShouldHide` 调用（当前恒隐藏，留出口便于回退）。
    func setLegacyOrbHidden(_ hidden: Bool) {
        legacyOrbForceHidden = hidden
        if hidden { button.isHidden = true }
    }
    /// v0.8.1 Task 2.3：Kill Switch 状态同步到圆钮（✦ / ⌕ 双态）。
    func setLocalAIEnabled(_ enabled: Bool) {
        button.setAIMode(enabled: enabled)
    }

    /// 任务记录/进度变化：切换任务钮与注水；工具簇打开时刷新圆钮但不关闭。
    func applyTaskSummary(_ summary: FFTaskSummary) {
        let presenceChanged = currentTaskSummary.hasTasks != summary.hasTasks
        currentTaskSummary = summary
        button.showTaskProgress(summary.hasTasks ? summary.progress : nil)

        guard isToolsOpen else { return }
        if presenceChanged {
            if let context = contextProvider() {
                refresh(with: context, force: true)
            }
        } else {
            cluster.setTaskProgress(summary.hasTasks ? summary.progress : nil)
        }
    }

    func applyTaskSummaryForTesting(_ summary: FFTaskSummary) {
        applyTaskSummary(summary)
    }

    /// 展开/收起：展开时隐藏工具按钮并让胶囊铺到右侧 8pt；收起时恢复 54pt 圆钮。
    func detailsBarExpansionDidChange(_ expanded: Bool) {
        button.isHidden = expanded || legacyOrbForceHidden
        updateDockBarWidth()
        // 展开回调可能先于档位状态落定，下一拍按最终 isExpanded 再算一次固定宽度。
        DispatchQueue.main.async { [weak self] in
            self?.updateDockBarWidth()
        }
        if expanded {
            closeTools()
        }
    }

    /// 按注入的固定宽度更新 trailing 常量：leading=8，宽度 = 容器宽 - 8 - |trailing|。
    func updateDockBarWidth() {
        guard !isToolsOpen else { return }
        // Step 4：AI 输入条占用整条底坞时，右侧 40pt ✦ 圆钮必须让位——
        // 否则输入框右沿被圆钮顶住，条尾出现一块没有内容的空档（真机可见）。
        let aiBarOpen = detailsBar.isAICommandBarVisible
        if !detailsBar.isExpanded {
            button.isHidden = aiBarOpen || legacyOrbForceHidden
        }
        // 2026-11-07 口径漂移清理：provider 在这里只是「是否启用 R3 三态」的存在性开关，
        // 它返回的 B2 固定几何（340/568/552）**不参与**实际宽度计算，过去被读进
        // `guard let provider` 却从不使用，容易被误当成真源。改用明确的布尔判断。
        guard dockBarWidthProvider != nil else {
            // 旧行为：无宽度提供方时展开铺满、收起让出工具钮。
            detailsBarTrailingConstraint.constant = (detailsBar.isExpanded || aiBarOpen) ? -8 : -48
            container.layoutSubtreeIfNeeded()
            return
        }
        let containerWidth = container.bounds.width
        guard containerWidth > 0 else { return }
        // v0.8.1 底坞宽度（FFDockLayoutContract 唯一真源）：
        // 收起态药丸右端紧贴 40pt 圆钮——宽 = 容器宽 − 56（8 + 40 + 8），下限 160pt；
        // 展开态卡片占满全宽（圆钮被挤出）——宽 = 容器宽 − 16（左右各 8），trailing 推导 = 8。
        // Step 4：AI 条与展开卡一样铺满全宽（圆钮已隐藏）。
        let preferred = FFDockLayoutPolicy.preferredWidthR3(
            containerWidth: containerWidth,
            isExpanded: detailsBar.isExpanded || aiBarOpen)
        detailsBarTrailingConstraint.constant = FFDockLayoutPolicy.trailingConstant(
            containerWidth: containerWidth,
            preferredWidth: preferred)
        container.layoutSubtreeIfNeeded()
    }

    /// 栏宽变化由 AppKit 布局触发；此刻同步改约束会重入布局引擎并崩溃，合并到下一拍。
    private var isWidthUpdateScheduled = false

    @objc private func containerFrameDidChange(_ notification: Notification) {
        guard !isToolsOpen, !isWidthUpdateScheduled else { return }
        isWidthUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isWidthUpdateScheduled = false
            self.updateDockBarWidth()
        }
    }

    private var canAnimateMorph: Bool {
        container.window != nil
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 收起态宽度（G02）：铺满整栏左右各 8，不再为外挂 40pt 圆钮让位。
    /// 供 `openTools()` 的形变起点使用；正常布局走 `updateDockBarWidth()`。
    private var collapsedBarWidth: CGFloat {
        FFDockLayoutContract.preferredWidthR3(containerWidth: container.bounds.width,
                                              isExpanded: false)
    }

    func openTools() {
        guard !isToolsOpen, !detailsBar.isExpanded, let context = contextProvider() else { return }

        refresh(with: context, force: true)
        isToolsOpen = true
        morphGeneration += 1
        let generation = morphGeneration

        // 详情栏保持可见，先隐藏内容，再把它从整栏宽度弹性收缩成 54pt 圆。
        detailsBar.isHidden = false
        detailsBar.alphaValue = 1
        detailsBar.prepareForMorphOut()
        container.layoutSubtreeIfNeeded()
        let startWidth = max(FFGlassCircleButton.diameter, detailsBar.bounds.width)

        detailsBarTrailingConstraint.isActive = false
        detailsBarWidthConstraint.isActive = true
        detailsBarWidthConstraint.constant = startWidth

        closeButton.isHidden = false
        detailsCircle.isHidden = false
        cluster.isHidden = false
        button.isHidden = false

        guard canAnimateMorph else {
            detailsBarWidthConstraint.constant = FFGlassCircleButton.diameter
            container.layoutSubtreeIfNeeded()
            detailsBar.isHidden = true
            detailsBar.prepareForMorphIn()
            button.isHidden = true
            button.alphaValue = 1
            closeButton.alphaValue = 1
            detailsCircle.alphaValue = 1
            cluster.alphaValue = 1
            cluster.resetAnimationState()
            return
        }

        closeButton.alphaValue = 0
        detailsCircle.alphaValue = 0
        cluster.alphaValue = 1
        button.alphaValue = 1
        container.layoutSubtreeIfNeeded()
        cluster.animateEntrance()

        detailsBarWidthConstraint.constant = FFGlassCircleButton.diameter
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.morphOpenDuration
            ctx.allowsImplicitAnimation = true
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.18, 0.36, 1.0)
            button.animator().alphaValue = 0
            closeButton.animator().alphaValue = 1
            detailsCircle.animator().alphaValue = 1
            container.window?.layoutIfNeeded()
        } completionHandler: { [weak self] in
            self?.finishOpening(generation: generation)
        }
        scheduleMorphFallback(generation: generation, after: Self.morphOpenDuration) { coordinator in
            coordinator.finishOpening(generation: generation)
        }
    }

    /// 打开形变的收口（幂等）：详情栏交给左侧圆，宽度约束继续接管。
    ///
    /// K02：不能只挂在 NSAnimationContext 的 completionHandler 上。锁屏 / 窗口离屏 /
    /// 系统暂停 CoreAnimation 时该回调永远不触发（锁屏态实测 1.2s 仍为 false），
    /// 界面就会永久停在「详情栏可见 + 圆钮半透明」的半形变态。
    private func finishOpening(generation: Int) {
        guard morphGeneration == generation, isToolsOpen else { return }
        detailsBar.isHidden = true
        detailsBarWidthConstraint.constant = FFGlassCircleButton.diameter
        button.isHidden = true
        button.alphaValue = 1
        closeButton.alphaValue = 1
        detailsCircle.alphaValue = 1
    }

    /// 回到默认态（执行工具 / 点 ×）。
    func closeTools() {
        guard isToolsOpen else { return }
        isToolsOpen = false
        morphGeneration += 1
        let generation = morphGeneration

        detailsBar.isHidden = false
        detailsBar.alphaValue = 1
        detailsBar.prepareForMorphOut()
        detailsBarTrailingConstraint.isActive = false
        detailsBarWidthConstraint.isActive = true
        detailsBarWidthConstraint.constant = FFGlassCircleButton.diameter

        closeButton.isHidden = false
        detailsCircle.isHidden = false
        cluster.isHidden = false
        button.isHidden = false
        closeButton.alphaValue = 1
        detailsCircle.alphaValue = 1
        cluster.alphaValue = 1
        button.alphaValue = canAnimateMorph ? 0 : 1
        container.layoutSubtreeIfNeeded()

        guard canAnimateMorph else {
            finishClosing(restoreContentAnimated: false)
            return
        }

        cluster.animateExit()
        detailsBarWidthConstraint.constant = collapsedBarWidth
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.morphCloseDuration
            ctx.allowsImplicitAnimation = true
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.18, 0.36, 1.0)
            button.animator().alphaValue = 1
            closeButton.animator().alphaValue = 0
            detailsCircle.animator().alphaValue = 0
            container.window?.layoutIfNeeded()
        } completionHandler: { [weak self] in
            self?.finishClosingMorph(generation: generation)
        }
        scheduleMorphFallback(generation: generation, after: Self.morphCloseDuration) { coordinator in
            coordinator.finishClosingMorph(generation: generation)
        }
    }

    /// 关闭形变的收口（幂等）：恢复 trailing 约束并把内容交还详情栏。
    /// 与 finishOpening(generation:) 同理，必须有不依赖动画回调的兜底路径。
    private func finishClosingMorph(generation: Int) {
        guard morphGeneration == generation, !isToolsOpen else { return }
        detailsBarWidthConstraint.isActive = false
        detailsBarTrailingConstraint.isActive = true
        updateDockBarWidth()
        container.layoutSubtreeIfNeeded()
        finishClosing(restoreContentAnimated: true)
    }

    /// 形变收口的安全网：动画时长 + 一点余量后，若这一代形变仍未收口就补一次。
    /// 两个收口方法都按 morphGeneration 与开合态做幂等守卫，重复触发无副作用。
    private func scheduleMorphFallback(generation: Int,
                                       after duration: TimeInterval,
                                       settle: @escaping (FFToolsModuleCoordinator) -> Void) {
        FFMotion.settle(after: duration) { [weak self] in
            guard let self, self.morphGeneration == generation else { return }
            settle(self)
        }
    }

    private func finishClosing(restoreContentAnimated: Bool) {
        detailsBar.isHidden = false
        if restoreContentAnimated {
            detailsBar.animateMorphContentIn()
        } else {
            detailsBar.prepareForMorphIn()
        }
        detailsBarWidthConstraint.isActive = false
        detailsBarTrailingConstraint.isActive = true
        updateDockBarWidth()
        button.isHidden = detailsBar.isExpanded || legacyOrbForceHidden
        button.alphaValue = 1
        closeButton.isHidden = true
        detailsCircle.isHidden = true
        cluster.isHidden = true
        closeButton.alphaValue = 1
        detailsCircle.alphaValue = 1
        cluster.alphaValue = 1
        cluster.resetAnimationState()
        container.layoutSubtreeIfNeeded()
    }

    /// 选中/目录变化：保持工具态，只刷新可用工具与详情圆图标。
    func contextDidChange(path: String, selection: [FileEntry]) {
        guard isToolsOpen, let context = contextProvider() else { return }
        refresh(with: context)
    }

    /// 活动面板变化：同样只刷新，不自动关闭（关闭只认 ×）。
    func closeIfActivePaneChanged() {
        guard isToolsOpen, let context = contextProvider() else { return }
        refresh(with: context)
    }

    private func refresh(with context: FFToolContext, force: Bool = false) {
        context.hasTasks = currentTaskSummary.hasTasks
        let signature = context.currentPath + "|" + context.selection.map(\.path).joined(separator: "|")
            + "|tasks:\(currentTaskSummary.hasTasks)"
        guard force || signature != lastRefreshSignature else { return }
        lastRefreshSignature = signature
        detailsCircle.updateIcon(Self.icon(for: context))
        cluster.taskProgress = currentTaskSummary.hasTasks ? currentTaskSummary.progress : nil
        let entries = FFToolPageCatalog.entries(context: context)
            .filter { $0.availability.isAvailable }
        cluster.update(entries: entries)
    }

    private func run(_ entry: FFToolPageCatalog.Entry) {
        guard isToolsOpen, entry.availability.isAvailable,
              let context = contextProvider() else { return }
        entry.tool.run(in: context)
        closeTools()
    }

    func runForTesting(_ entry: FFToolPageCatalog.Entry) {
        run(entry)
    }

    private static func icon(for context: FFToolContext) -> NSImage? {
        if let first = context.selection.first {
            let image = NSWorkspace.shared.icon(forFile: first.path)
            image.size = NSSize(width: 32, height: 32)
            return image
        }
        guard !context.currentPath.isEmpty else { return nil }
        let image = NSWorkspace.shared.icon(forFile: context.currentPath)
        image.size = NSSize(width: 32, height: 32)
        return image
    }
}
