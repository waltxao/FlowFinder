import AppKit

/// C01（Plan 08 · M1）：L4 原子控件层 —— 28×28 连续曲率正圆液态玻璃按钮。
///
/// 为什么要有它：卡头 / 露边 / 底坞各自手搓过一遍「圆钮 + 玻璃 + 降透明回退」，
/// 结果三处直径（26 / 28 / 30）、三处投影、三处深浅色解析各不相同。
/// 这里给出唯一出口：
/// · 直径 28pt、圆角 14pt（走 `ff_applyContinuousCorner` 强制羊角螺线）；
/// · macOS 26+ 用原生 `NSGlassEffectView(.regular)` 承载材质；
/// · 降透明 / 旧系统时由底座自己按**当前外观**解析半透底，**绝不硬编码白底**
///   （历史缺陷：深色下写死 `white 0.72` 会在深色卡片上糊出一枚白点）；
/// · 构造器强制 `toolTip`，图标统一走 `FFIcon.template(...)` —— 可发现性不留缺口。
///
/// 依赖铁律：本层只 import AppKit，不引用 `MainWindowController` / `AppCoordinator`。
final class FFGlassOrbButton: NSButton {

    enum Metrics {
        /// 正圆直径（与 `FFCardGlassKit.capsuleGroupHeight` 同高，混排时不打架）。
        static let side: CGFloat = 28
        /// 图标点尺寸：12pt 在 28pt 圆里实测偏小，13pt 视觉重心最正。
        static let glyph: CGFloat = 13
        static let radius: CGFloat = side / 2
    }

    /// 玻璃材质底座（macOS 26+ 为 `NSGlassEffectView`，否则为 nil）。
    private let orb = NSView()
    private var glassView: NSView?
    private let iconView = NSImageView()
    private var tracking: NSTrackingArea?
    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            updateHoverAppearance()
        }
    }

    /// 供外部（卡头 / 露边）判断当前是否处于悬停态。
    var isHoveringForTesting: Bool { hovering }

    /// 唯一构造入口：`toolTip` 必填 —— 单图标按钮没有悬停说明等于没有标签。
    init(icon: FFIconName, toolTip: String, target: AnyObject? = nil, action: Selector? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: Metrics.side, height: Metrics.side))
        self.toolTip = toolTip
        self.target = target
        if let action { self.action = action }
        configureBase(icon: icon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFGlassOrbButton 不支持 IB 初始化") }

    // MARK: - 构建

    private func configureBase(icon: FFIconName) {
        isBordered = false
        bezelStyle = .inline
        setButtonType(.momentaryChange)
        imagePosition = .noImage
        title = ""
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        orb.wantsLayer = true
        orb.translatesAutoresizingMaskIntoConstraints = false
        addSubview(orb)
        NSLayoutConstraint.activate([
            orb.leadingAnchor.constraint(equalTo: leadingAnchor),
            orb.trailingAnchor.constraint(equalTo: trailingAnchor),
            orb.topAnchor.constraint(equalTo: topAnchor),
            orb.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: Metrics.side),
            heightAnchor.constraint(equalToConstant: Metrics.side),
        ])
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            // NSGlassEffectView 只有 cornerRadius、没有 cornerCurve（SDK 头 NSGlassEffectView.h），
            // 故以局部常量名 `glassView` 走 check-corner-curve.py 的 GLASS_RECEIVERS 白名单。
            let glassView = glass
            glassView.cornerRadius = Metrics.radius
            glassView.translatesAutoresizingMaskIntoConstraints = false
            orb.addSubview(glassView)
            NSLayoutConstraint.activate([
                glassView.leadingAnchor.constraint(equalTo: orb.leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: orb.trailingAnchor),
                glassView.topAnchor.constraint(equalTo: orb.topAnchor),
                glassView.bottomAnchor.constraint(equalTo: orb.bottomAnchor),
            ])
            self.glassView = glassView
        }
        iconView.image = FFIcon.template(icon, size: Metrics.glyph)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .secondaryLabelColor
        orb.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: orb.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: orb.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: Metrics.glyph),
            iconView.heightAnchor.constraint(equalToConstant: Metrics.glyph),
        ])
        updateSurfaceAppearance()
        updateHoverAppearance()
    }

    // MARK: - 视觉

    /// 降透明回退底座：按当前外观解析，深色用暗底、浅色用亮底（绝不写死白）。
    private func updateSurfaceAppearance() {
        wantsLayer = true
        orb.wantsLayer = true
        orb.layer?.ff_applyContinuousCorner(Metrics.radius)
        orb.layer?.backgroundColor = ffLayerColor(Self.surfaceColor(for: effectiveAppearance),
                                                 in: effectiveAppearance)
        orb.layer?.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
        orb.layer?.shadowOpacity = hovering ? 0.22 : 0.14
        orb.layer?.shadowRadius = hovering ? 9 : 6
        orb.layer?.shadowOffset = CGSize(width: 0, height: -2)
        iconView.contentTintColor = hovering ? FFAccent.current : .secondaryLabelColor
    }

    private func updateHoverAppearance() {
        updateSurfaceAppearance()
        orb.alphaValue = hovering ? 1 : 0.94
    }

    /// 底座半透色：深色 `srgb(34,40,54,0.78)`，浅色 `srgb(1,1,1,0.84)`（与露边圆钮同源口径）。
    static func surfaceColor(for appearance: NSAppearance?) -> NSColor {
        let isDark = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? FFDesign.Color.srgb(34.0 / 255.0, 40.0 / 255.0, 54.0 / 255.0, alpha: 0.78)
            : FFDesign.Color.srgb(1, 1, 1, alpha: 0.84)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSurfaceAppearance()
    }

    // MARK: - 交互

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    /// 底座子视图不吃命中：整枚圆都是按钮热区，点边缘也要生效。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, isEnabled else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        return bounds.contains(local) ? self : nil
    }

    /// 换图标（视图模式圆钮要在列表/网格之间切换）。
    func updateIcon(_ icon: FFIconName) {
        iconView.image = FFIcon.template(icon, size: Metrics.glyph)
    }

    /// 供测试：底座是否已挂原生玻璃。
    var usesNativeGlassForTesting: Bool { glassView != nil }
    var desktopSurfaceAlphaForTesting: CGFloat {
        Self.surfaceColor(for: effectiveAppearance).alphaComponent
    }
}
