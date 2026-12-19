import Cocoa

// MARK: - 药丸按钮

/// 程序名称旁的「发现功能」药丸（2026-10-19 #9）。
///
/// 用 NSView 自绘而不是 NSButton：无边框 NSButton 拿不到内边距，
/// 图标与文字会贴到胶囊边上；这层只有一条标签和一个图标，自绘更可控。
final class FFPillButton: NSView, FFRegionAware {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 自绘按钮属于面板区：按压反馈不消费事件，`mouseUp` 仍会到达本视图。
    var ffRegion: FFRegion { .panel }

    var onClick: (() -> Void)?

    /// 供测试：药丸当前显示的标题文字（快速整理规则条据此断言顺序与文案）。
    var titleForTesting: String { label.stringValue }

    /// 选中态（如工具页打开时的「工具」胶囊）：强调色底 + 强调色字/图标。
    var isSelected = false {
        didSet {
            needsDisplay = true
            refreshContentTint()
            setAccessibilityValue(isSelected ? "已打开" : "已关闭")
        }
    }

    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false { didSet { needsDisplay = true; refreshGlassFeedback() } }
    private var isPressed = false { didSet { needsDisplay = true; refreshGlassFeedback() } }
    private var trackingArea: NSTrackingArea?
    /// macOS 26+ 液态玻璃背景（替代自绘胶囊底色）
    private var glassBackgroundView: NSView?
    /// macOS 26+ 选中态 tint 层（叠在玻璃背景上）
    private var glassTintLayer: CALayer?
    /// macOS 26+ 独立的悬停/按压玻璃叠加层（labelColor 0.06 / 0.12）
    private var glassFeedbackLayer: CALayer?

    init(title: String, icon: FFIconName, height: CGFloat = 20) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        iconView.image = FFIcon.template(icon, size: 12)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        label.stringValue = title
        label.font = FFDesign.Text.sm
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        // 药丸宽度由内容决定（本视图没有固有尺寸）。真机 2026-11-22：AI 条里
        // 输入框 placeholder 的固有宽度更大，求解器把标签压成 0 宽 → 药丸只剩 10pt，
        // 文字溢出压在 ✕ 上。药丸标签一律不许压缩，由同行其它控件去收缩。
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
        ])

        // 批次 1 B1-10：VoiceOver 与键盘可达
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityHelp("\(title)（空格或回车）")
        setAccessibilityValue("已关闭")
        // N06 步骤 5：自绘药丸不是 NSButton，系统不会自动给气泡；显式补原生 toolTip，
        // 让鼠标用户也能看到「这枚胶囊是干什么的」。
        toolTip = title

        // macOS 26+：液态玻璃背景替代自绘胶囊底色
        if #available(macOS 26.0, *) {
            setupGlassBackground(height: height)
        }
    }

    /// macOS 26+：创建 NSGlassEffectView 胶囊背景并置于最底层
    @available(macOS 26.0, *)
    private func setupGlassBackground(height: CGFloat) {
        let glassView = NSGlassEffectView()
        glassView.style = .clear
        glassView.cornerRadius = height / 2
        glassView.wantsLayer = true
        glassView.layer?.masksToBounds = true
        glassView.translatesAutoresizingMaskIntoConstraints = false
        // 置于最底层：用 positioned:.below 而不是「先移除再加回」。
        //
        // 真机取证（2026-11-25，AI 输入条的「快捷整理」药丸）：removeFromSuperview()
        // 会把 iconView / label 与药丸之间的 6 条布局约束一并撤掉（约束归药丸所有，
        // 子视图一离开就失效），重新 addSubview 不会把它们加回来 —— 图标与文字双双
        // 停在 {0,0}，⚡ 直接压在「快」字上。lldb 实测：药丸 {{439,9},{77,22}}、
        // 图标 {{0,-3.5},{12.5,19.5}}（应为 x=8）、标签 {{0,0},{48,14}}（应为 x=24）。
        // positioned:.below 只调整层序，不动视图层级与约束。
        addSubview(glassView, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        glassBackgroundView = glassView
        refreshGlassFeedback()
    }

    /// 药丸宽度由「图标 + 间距 + 文字 + 内边距」决定。
    ///
    /// 真机 2026-11-22：本视图原先没有固有尺寸，宽度只由内部约束链推出来；
    /// 在 AI 输入条里与 placeholder 固有宽度更长的 NSTextField 竞争时，
    /// 求解器直接把药丸压到 10pt、文字溢出压在 ✕ 上。给出固有宽度后，
    /// 谁该收缩由优先级决定，药丸不再被压扁。
    override var intrinsicContentSize: NSSize {
        let textWidth = ceil(label.intrinsicContentSize.width)
        return NSSize(width: 8 + 12 + 4 + textWidth + 9, height: NSView.noIntrinsicMetric)
    }

    /// 测试钩子：图标 / 标签在药丸内的实际帧。
    /// 真机 2026-11-25 缺陷——玻璃底板「先移除再加回」把两者的约束一起删了，
    /// 帧双双停在 {0,0}，⚡ 压在「快」字上；只有量帧才能守住。
    var iconFrameForTesting: NSRect { iconView.frame }
    var labelFrameForTesting: NSRect { label.frame }
    var iconLeadingForTesting: CGFloat { iconView.frame.minX }
    var labelLeadingForTesting: CGFloat { label.frame.minX }
    var glassFeedbackLayerForTesting: CALayer? { glassFeedbackLayer }
    var isGlassFeedbackVisibleForTesting: Bool {
        guard let glassFeedbackLayer else { return false }
        return !glassFeedbackLayer.isHidden && (glassFeedbackLayer.opacity > 0.01)
    }
    var glassFeedbackAlphaForTesting: CGFloat {
        guard let color = glassFeedbackLayer?.backgroundColor,
              let c = NSColor(cgColor: color) else { return 0 }
        return c.alphaComponent
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 {
            onClick?()
            return
        }
        super.keyDown(with: event)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refreshContentTint() {
        let color: NSColor = isSelected ? FFAccent.current : .secondaryLabelColor
        iconView.contentTintColor = color
        label.textColor = isSelected ? FFAccent.current : .secondaryLabelColor

        // macOS 26+：选中态在玻璃背景上叠 accent 色 tint
        if #available(macOS 26.0, *), let glassView = glassBackgroundView as? NSGlassEffectView {
            glassTintLayer?.removeFromSuperlayer()
            glassTintLayer = nil
            if isSelected {
                let tint = CALayer()
                tint.backgroundColor = FFAccent.current.withAlphaComponent(0.15).cgColor
                tint.ff_applyContinuousCorner(bounds.height / 2)
                tint.frame = glassView.bounds
                glassView.layer?.addSublayer(tint)
                glassTintLayer = tint
            }
            refreshGlassFeedback()
        }
    }

    /// macOS 26+ 悬停/按压反馈：独立单层，不复用选中 tint，避免状态互相覆盖。
    @available(macOS 26.0, *)
    private func refreshGlassFeedback() {
        guard let glassView = glassBackgroundView as? NSGlassEffectView else { return }
        let actions = ScopedCAActionDisabler()
        defer { actions.commit() }
        let layer: CALayer
        if let existing = glassFeedbackLayer {
            layer = existing
        } else {
            let created = CALayer()
            glassView.layer?.addSublayer(created)
            glassFeedbackLayer = created
            layer = created
        }
        layer.frame = glassView.bounds
        layer.ff_applyContinuousCorner(max(0, glassView.bounds.height / 2))
        let color: NSColor
        if isPressed {
            color = NSColor.labelColor.withAlphaComponent(0.12)
        } else if isHovered {
            color = NSColor.labelColor.withAlphaComponent(0.06)
        } else {
            color = .clear
        }
        layer.backgroundColor = color.cgColor
        layer.isHidden = !(isHovered || isPressed)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; isPressed = false }

    /// 标签 / 图标都是 NSTextField / NSImageView；让它们把点击让给药丸本身，
    /// 否则点文字时 `mouseDown` 被文本控件吃掉，`onClick` 永远不触发。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        onClick?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if glassBackgroundView == nil {
            // macOS < 26：自绘胶囊底色
            let path = FFContinuousCornerPath.bezierPath(in: bounds, cornerRadius: bounds.height / 2)
            if isSelected {
                FFAccent.current.withAlphaComponent(isPressed ? 0.30 : (isHovered ? 0.24 : 0.18)).setFill()
            } else {
                let alpha: CGFloat = isPressed ? 0.16 : (isHovered ? 0.12 : 0.07)
                NSColor.labelColor.withAlphaComponent(alpha).setFill()
            }
            path.fill()
        }
        // macOS 26+：NSGlassEffectView 提供液态玻璃背景，不画自绘底色

        // 焦点环始终绘制（macOS 26+ 玻璃上仍需要键盘焦点指示）
        if window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.withAlphaComponent(0.9).setStroke()
            let ring = FFContinuousCornerPath.bezierPath(in: bounds.insetBy(dx: -2, dy: -2),
                                                        cornerRadius: bounds.height / 2 + 2)
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    override func layout() {
        super.layout()
        // macOS 26+：同步玻璃背景圆角与 tint 层（bounds 变化时）
        if #available(macOS 26.0, *), let glassView = glassBackgroundView as? NSGlassEffectView {
            glassView.cornerRadius = bounds.height / 2
            glassTintLayer?.ff_applyContinuousCorner(bounds.height / 2)
            glassTintLayer?.frame = glassView.bounds
            glassFeedbackLayer?.frame = glassView.bounds
            glassFeedbackLayer?.ff_applyContinuousCorner(max(0, bounds.height / 2))
        }
    }
}
