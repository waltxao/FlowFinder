import AppKit

/// N04（2026-12-02）：Ghost Drop Slot —— 拖拽时原槽位的「虚位以待」占位。
///
/// 设计稿口径：14pt 连续圆角、0.06 主色填充、1.5pt 虚线描边、居中提示「松手放置到此槽位」。
/// 它只在拖拽抬起后出现，松手 / Esc / 失焦立刻收起 —— 是「卡片离开原位」的唯一视觉凭据，
/// 没有它，用户看到的是「卡被拿走了，底下空了一块」这种无解释的空洞。
///
/// 实现约束（static-scan 第 ⑦/⑨ 项）：
///  - 圆角只走 `ff_applyContinuousCorner`，虚线路径只走 `FFContinuousCornerPath.cgPath`；
///  - 不手写普通圆弧矩形构造（贝塞尔 / CGPath 的 roundedRect 便捷入口），避免退化成正圆弧。
final class FFDeckGhostSlotView: NSView {

    /// Ghost 槽的圆角（设计稿 14pt，比卡片 12pt 略大，视觉上「比卡更软」）。
    static let cornerRadius: CGFloat = 14
    /// 虚线描边宽度。
    static let strokeWidth: CGFloat = 1.5
    /// 虚线段长 / 间隔。
    static let dashPattern: [NSNumber] = [5, 4]
    /// 主色填充透明度。
    static let fillAlpha: CGFloat = 0.06
    /// 主色描边透明度。
    static let strokeAlpha: CGFloat = 0.55

    private let shape = CAShapeLayer()
    private let hint = NSTextField(labelWithString: "松手放到这里")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }

    /// Ghost 槽纯装饰：命中一律穿透，绝不能抢走拖拽卡或下方卡片的鼠标事件。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = true
        alphaValue = 0
        isHidden = true

        shape.fillColor = nil
        shape.strokeColor = nil
        shape.lineWidth = Self.strokeWidth
        shape.lineDashPattern = Self.dashPattern
        shape.lineCap = .round
        shape.lineJoin = .round
        layer?.addSublayer(shape)

        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.font = FFDesign.Font.system(11, weight: .medium)
        hint.alignment = .center
        hint.textColor = .secondaryLabelColor
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.centerXAnchor.constraint(equalTo: centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: centerYAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
        ])
    }

    /// 跟随拖拽实时刷新几何与配色（外观切换时也由舞台在 layout 里重调）。
    func update(frame newFrame: NSRect, appearance: NSAppearance?) {
        if frame != newFrame { frame = newFrame }
        let accent = FFAccent.current
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = FFContinuousCornerPath.cgPath(in: bounds, cornerRadius: Self.cornerRadius)
        shape.fillColor = ffLayerColor(accent.withAlphaComponent(Self.fillAlpha), in: appearance)
        shape.strokeColor = ffLayerColor(accent.withAlphaComponent(Self.strokeAlpha), in: appearance)
        hint.textColor = accent.blended(withFraction: 0.25, of: .labelColor) ?? accent
        CATransaction.commit()
    }

    /// 出现 / 收起。reduceMotion 时直接切，不做淡入淡出。
    func setActive(_ active: Bool, animated: Bool = true) {
        guard isActive != active else { return }
        isActive = active
        isHidden = false
        let apply = {
            self.alphaValue = active ? 1 : 0
        }
        if animated, !FFMotionTokens.prefersReducedMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FFMotionTokens.reorderSpec.response
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                apply()
            } completionHandler: { [weak self] in
                guard let self, !self.isActive else { return }
                self.isHidden = true
            }
        } else {
            // 非动画路径必须**同步**落定：Esc / 失焦回滚、以及 reduceMotion 下都要
            // 立刻从屏幕上消失。走 0 时长动画组会把 isHidden 推给下一次 runloop，
            // 回滚瞬间仍残留一块虚线槽（离屏单测里则永远等不到那次 runloop）。
            apply()
            if !isActive { isHidden = true }
        }
    }

    private(set) var isActive = false

    // MARK: - 测试探针

    var ghostPathForTesting: CGPath? { shape.path }
    var ghostDashPatternForTesting: [NSNumber] { shape.lineDashPattern ?? [] }
    var ghostStrokeWidthForTesting: CGFloat { shape.lineWidth }
    var ghostHintTextForTesting: String { hint.stringValue }
}