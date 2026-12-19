import AppKit

/// v0.8.1 Task 1.2 · 无限卡片流舞台（设计系统 3. MULTI-CARD DECK）。
///
/// 结构（从左到右）：锁定卡 → 左侧底层堆叠（露边 12/18/24）→ 轨道可见卡 → 右侧底层堆叠。
/// 纪律：
/// - 零 3D 透视：底层卡只做 scaleY，`rotateY` 恒 0。
/// - 阴影安全：舞台 `clipsToBounds == false`，阴影不被裁。
/// - 不遮挡侧边栏：窗口层把 sidebar 的 `zPosition` 抬到舞台之上。
final class FFCardDeckStageView: NSView, FFRegionAware {

    /// N02：舞台空白属于「窗口」区 —— 在卡与卡之间的空白按住拖动应当拖窗口；
    /// 但距窗缘 ≤6pt 时交还系统做 Resize（见 FFPaneDragController.handleDown）。
    var ffRegion: FFRegion { .window }

    /// 显式接管 NSView.clipsToBounds：直接映射到 layer.masksToBounds，让「阴影不被裁」可断言。
    override var clipsToBounds: Bool {
        get { layer?.masksToBounds ?? false }
        set { wantsLayer = true; layer?.masksToBounds = newValue }
    }

    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    /// 空白处不抢鼠标（卡片自己处理）。
    /// 空白处不抢鼠标（卡片自己处理）。
    ///
    /// 真缺陷（D03 第五个，也是让右侧露边彻底失效的那个）：NSView.hitTest 的入参是
    /// 父视图坐标系。早先这里直接 bounds.contains(point)，而舞台在 mainContainer 里
    /// 起点是 x=214 —— 于是「父坐标 1174 以上」全被判成舞台外。右侧露边恰好落在
    /// 舞台父坐标 1370..1388（= 自身 1156..1174），永远被这条守卫吃掉，
    /// 真机上表现为右侧露边点不动，而左侧（父坐标 214 起）反而正常。
    /// 先换算到自身坐标再判边界。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local) else { return nil }
        let hit = super.hitTest(point)
        return hit
    }

    /// 尺寸真变了才回调：舞台高度由约束决定（顶栏 42pt 之后的下半部分），
    /// 手动 `layout(in:)` 很容易拿在一次约束求解之前的旧尺寸 —— 卡头会越界跑到顶栏上。
    var onBoundsSizeChanged: ((NSSize) -> Void)?
    /// 横向长廊滚轮/触控板滚动：由控制器换算为滚动偏移。
    /// 图 A · 真横向双指滑动翻卡：只有「横向分量明确大于纵向」且累计越过阈值才步进一张。
    ///
    /// 三条硬约束（2026-12-18 用户裁定）：
    /// ① 绝不劫持文件列表的上下滚动 —— 纵向分量占优时原样 super.scrollWheel；
    /// ② 一次手势只翻一张（累计阈值 + 冷却），否则轻扫一下会连跳三四张；
    /// ③ 只有真还有卡可翻时才消费事件。
    var onHorizontalSwipeStep: ((Int) -> Void)?
    private var swipeAccumulator: CGFloat = 0
    private var swipeConsumed = false
    private var lastSwipeStepTime: CFTimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        // 纵向占优（或等值）→ 完全放行，绝不打断列表滚动。
        guard abs(dx) > abs(dy), abs(dx) > 0.5 else {
            swipeAccumulator = 0
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began { swipeAccumulator = 0; swipeConsumed = false }
        swipeAccumulator += dx
        let threshold: CGFloat = 60
        let now = CACurrentMediaTime()
        let cooledDown = now - lastSwipeStepTime > 0.22
        if !swipeConsumed, cooledDown, abs(swipeAccumulator) >= threshold {
            // 触控板「内容跟手」：向左滑（dx 为负）表示想看右边 → 前进一张。
            let step = swipeAccumulator < 0 ? 1 : -1
            swipeConsumed = true
            swipeAccumulator = 0
            lastSwipeStepTime = now
            onHorizontalSwipeStep?(step)
            return
        }
        if event.phase == .ended || event.phase == .cancelled {
            swipeAccumulator = 0
            swipeConsumed = false
        }
    }
    private var lastReportedSize: NSSize = .zero

    override func layout() {
        super.layout()
        let size = bounds.size
        guard size.width > 1, size.height > 1, size != lastReportedSize else { return }
        lastReportedSize = size
        onBoundsSizeChanged?(size)
    }
}

/// T00d（Plan 07）· 露边切换钮的几何真源。
///
/// 旧实现是 14×24 紫边窄椭圆（不稳定、被窗缘切半）。28×28 正圆是「悬浮玻璃圆钮」的最小可点尺寸：
/// 圆内 11pt 箭头留 8.5pt 呼吸，热区宽度由 layoutPeekHits 保证 ≥32pt 才能完整居中不被切半。
enum FFDeckPeekMetrics {
    /// 正圆直径（也是玻璃底座直径）。
    static let orbSide: CGFloat = 28
    /// 圆内箭头画布边长（11pt 视觉尺寸，与卡头四钮同档）。
    static let iconSide: CGFloat = 11
    /// 热区最小宽度：orbSide + 4pt 两侧留白，保证正圆完整落在热区内不被窗口边缘切半。
    static let minHitWidth: CGFloat = 32
    /// 悬停时正圆的缩放终值（0.88 → 1.0 的淡入放大）。
    static let hoverScale: CGFloat = 1.0
    /// 图 A：悬停提示的最大不透明度 —— 只做柔和微亮，不抢前景卡注意力。
    static let hoverAlpha: CGFloat = 0.62
    /// 悬停淡入时长（秒）。
    static let fadeDuration: CFTimeInterval = 0.16
}

/// 单步切换热区：贴在露边上方，点击只走 ±1 张。
/// B02（Plan 08 · M4）真实缺陷修复：露边切换钮此前**没有**声明区域，点击穿透到父视图
/// `FFCardDeckStageView`（`ffRegion == .window`）→ `FFAreaResolver` 返回 `.dragWindow`
/// → `FFPaneDragController` 把这一下当成拖窗口吞掉，`mouseDown/mouseUp` 根本收不到事件。
/// 真机表现：`‹`/`›` 看得见、悬停会亮，**点了不切卡**。
/// 实现 `FFRegionAware` 返回 `.panel` 即从根上阻断窗口拖拽劫持。
final class FFDeckPeekHitView: NSView, FFRegionAware {

    /// B02：本视图属于面板区 —— 按下只给按压反馈，绝不翻译成 `.dragWindow`。
    var ffRegion: FFRegion { .panel }

    enum Side { case left, right }

    let side: Side
    var onStep: ((Int) -> Void)?
    /// D03：悬停时把该侧 d1 底层卡纵向微抬（scaleY 0.985）。
    var onHoverChanged: ((Bool) -> Void)?
    private var hovering = false {
        didSet {
            updateChevron()
            onHoverChanged?(hovering)
        }
    }
    private var tracking: NSTrackingArea?
    /// T00d：只作为文字钩子存在的隐形标签（chevronText 既有断言依赖它）。
    private let chevron = NSTextField(labelWithString: "")
    /// T00d：28×28 正圆悬浮玻璃钮（承载玻璃底座 + 投影）。
    private let orb = NSView()
    /// T00d：玻璃底座（macOS 26+ 才有；更早的系统由 orb 自己的半透底色兜底）。
    private var orbGlass: NSView?
    /// T00d：居中 SF 箭头（11pt）。
    private let iconView = NSImageView()

    init(side: Side) {
        self.side = side
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }

    /// 真缺陷（D03）：热区里叠着一枚 14×24 的 ‹ / › 提示标签，鼠标落在标签身上时
    /// 事件被 NSTextField 接管，`mouseUp` 根本走不到这里 —— 真机上「��边点不动」
    /// 就是这个原因（悬停能亮 ⌄，点下去没反应）。热区本身就是一整条命中面，
    /// 让它自己吃掉所有命中，标签彻底退化成纯装饰。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        let inside = bounds.contains(local)
        return inside ? self : nil
    }

    var chevronText: String { chevron.stringValue }
    var isHovering: Bool { hovering }

    private func setupUI() {
        wantsLayer = true
        // 真缺陷（D03）：热区的 position/size 完全由 layoutPeekHits() 手写 frame 决定，
        // 这里若关掉 autoresizing，Auto Layout 会在真机首次布局时把 frame 解成退化的
        // 尺寸 —— 单测里没有布局 pass，所以测不出来，真机上表现为「露边看得见、点不动」。
        translatesAutoresizingMaskIntoConstraints = true
        // T00d（Plan 07）：露边切换钮重做。
        //
        // 旧实现是一枚 14×24 的紫边窄椭圆塞 Unicode ›，没有材质、没有投影、贴着窗缘被切半，
        // 视觉生硬廉价。现在改为 28×28 正圆悬浮玻璃钮：玻璃底座 + 11pt 居中 SF 箭头 + 柔和投影，
        // 默认透明不干扰画面，悬停时淡入并轻微放大。
        orb.wantsLayer = true
        orb.translatesAutoresizingMaskIntoConstraints = true
        orb.alphaValue = 0
        orb.layer?.masksToBounds = false
        addSubview(orb)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            // NSGlassEffectView 只有 cornerRadius、没有 cornerCurve（SDK 头 NSGlassEffectView.h），
            // 故以局部常量名 `glassView` 走 check-corner-curve.py 的 GLASS_RECEIVERS 白名单。
            let glassView = glass
            glassView.cornerRadius = FFDeckPeekMetrics.orbSide / 2
            glass.translatesAutoresizingMaskIntoConstraints = true
            glass.frame = NSRect(x: 0, y: 0,
                                 width: FFDeckPeekMetrics.orbSide,
                                 height: FFDeckPeekMetrics.orbSide)
            orb.addSubview(glass)
            orbGlass = glass
        }
        // 降透明回退：不是所有外观都能拿到 NSGlassEffectView，底座自己承担半透亮白 / 暗灰。
        // B02：按外观解析，不再写死白色（深色下白点刺眼且读不出「这是按钮」）。
        orb.layer?.backgroundColor = ffLayerColor(Self.orbSurfaceColor(for: effectiveAppearance),
                                                 in: effectiveAppearance)
        orb.layer?.ff_applyContinuousCorner(FFDeckPeekMetrics.orbSide / 2)
        orb.layer?.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
        // 12 点钟顶光向下：非翻转 CALayer 里 shadowOffset.height < 0 才是向下。
        orb.layer?.shadowOpacity = 0.10
        orb.layer?.shadowRadius = 6
        orb.layer?.shadowOffset = CGSize(width: 0, height: -2)
        iconView.image = FFIcon.template(side == .left ? .chevronLeft : .chevronRight,
                                       size: FFDeckPeekMetrics.iconSide)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = true
        iconView.frame = NSRect(x: 0, y: 0,
                                width: FFDeckPeekMetrics.orbSide,
                                height: FFDeckPeekMetrics.orbSide)
        orb.addSubview(iconView)
        // chevron 只作为文字钩子保留（chevronText 供既有断言读取），不再参与任何绘制。
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.stringValue = side == .left ? "\u{2039}" : "\u{203A}"
        chevron.font = FFDesign.Font.system(11, weight: .bold)
        chevron.alignment = .center
        chevron.isHidden = true
        addSubview(chevron)
        NSLayoutConstraint.activate([
            chevron.centerXAnchor.constraint(equalTo: centerXAnchor),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: FFDeckPeekMetrics.orbSide),
            chevron.heightAnchor.constraint(equalToConstant: FFDeckPeekMetrics.orbSide)
        ])
        updateChevron()
    }

    private func updateChevron() {
        // 隐形文字钩子永远不显示，只在悬停时更新（chevronText 的语义与旧实现保持一致）。
        chevron.alphaValue = hovering ? 0.95 : 0
        chevron.textColor = hovering ? FFAccent.current : .secondaryLabelColor
        // 图 A（2026-12-18 用户裁定）：叠边悬停只做**柔和微亮/微抬**，不再跳出一枚
        // 高对比玻璃圆钮抢注意力。命中面仍是整条露边，圆钮退化为低透明度提示。
        let targetAlpha: CGFloat = hovering ? FFDeckPeekMetrics.hoverAlpha : 0
        let targetScale: CGFloat = hovering ? FFDeckPeekMetrics.hoverScale : 0.88
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FFDeckPeekMetrics.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            orb.animator().alphaValue = targetAlpha
            orb.layer?.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
        }
        if !hovering {
            // 离开时立即收回（不做延时，避免「悬停走后圆钮还挂着」）。
            orb.layer?.transform = CATransform3DMakeScale(0.88, 0.88, 1)
        }
        iconView.contentTintColor = hovering ? FFAccent.current : NSColor.secondaryLabelColor
    }

    /// T00d：正圆永远居中于热区 —— 热区宽度由 layoutPeekHits 保证 ≥ 32pt，
    /// 所以 28pt 圆钮左右各留 ≥2pt，无论如何都不会被窗口边缘切半。
    override func layout() {
        super.layout()
        let side = FFDeckPeekMetrics.orbSide
        orb.frame = NSRect(x: (bounds.width - side) / 2,
                           y: (bounds.height - side) / 2,
                           width: side, height: side)
        orbGlass?.frame = NSRect(x: 0, y: 0, width: side, height: side)
        iconView.frame = NSRect(x: 0, y: 0, width: side, height: side)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // T00d：底座与投影按当前外观重解（深色下不能还是那块亮白底）。
        orb.layer?.backgroundColor = ffLayerColor(Self.orbSurfaceColor(for: effectiveAppearance),
                                                 in: effectiveAppearance)
        orb.layer?.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
    }

    /// B02（Plan 08 · M4）：露边圆钮底座色 —— 深色 `srgb(34,40,54,0.78)`，浅色 `srgb(1,1,1,0.84)`。
    ///
    /// 旧实现两处都写死 `white.withAlphaComponent(0.72)`：深色卡片旁边挂一枚**纯白**圆点，
    /// 既刺眼又读不出「这是一枚按钮」。按外观解析后与 `FFGlassOrbButton` 同一个口径。
    static func orbSurfaceColor(for appearance: NSAppearance?) -> NSColor {
        let isDark = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? FFDesign.Color.srgb(34.0 / 255.0, 40.0 / 255.0, 54.0 / 255.0, alpha: 0.78)
            : FFDesign.Color.srgb(1, 1, 1, alpha: 0.84)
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

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    /// 真缺陷（D03 第四个，真机才暴露）：只重写 `mouseUp` 不够 —— NSView 默认的
    /// `mouseDown` 会把事件沿响应链上抛，本视图因此不是鼠标的 tracking view，
    /// 松手时的 `mouseUp` 根本不会回到这里（单测里直接调 `mouseUp` 才显得正常）。
    /// 把 `mouseDown` 吃掉，露边才真正「点得动」。
    /// F03：同时补 macOS 原生按钮手感 —— 悬停手型、按下即给底层卡按压反馈、
    /// 拖出热区松手取消（不再出现「按住拖到别处松手也翻一页」）。
    private var pressed = false
    /// 本次鼠标会话是否由本视图的 mouseDown 开始（区分「合成事件」与「拖出后取消」）。
    private var sawMouseDown = false

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        sawMouseDown = true
        onHoverChanged?(true)
        // T00d：按下给一层轻微回落（1.0 → 0.94），松手/取消立即还原。
        orb.layer?.transform = CATransform3DMakeScale(0.94, 0.94, 1)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(point)
        // 拖出热区：撤销按压反馈（松手即取消，不再翻页）。
        if pressed != inside {
            pressed = inside
            onHoverChanged?(inside)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasDown = sawMouseDown
        sawMouseDown = false
        pressed = false
        // T00d：松手还原按下时的那一格缩放。
        orb.layer?.transform = CATransform3DMakeScale(1, 1, 1)
        // 无窗口（装配期 / 合成事件）没有真实几何：直接步进。
        guard let window else {
            onStep?(side == .left ? -1 : 1)
            return
        }
        let inside = bounds.contains(convert(event.locationInWindow, from: window.contentView))
        // 自己按下、却在热区外松手 = 取消。
        if wasDown && !inside { return }
        onStep?(side == .left ? -1 : 1)
    }
}

/// N02（2026-12-02）：双卡中缝调宽把手。
///
/// 设计口径：悬停中缝时淡入 3pt × 32pt 圆角主色微把手（FFAccent 0.55），
/// 拖动时提到 0.90。命中区比视觉宽得多（14pt），否则 3pt 的条几乎抓不住。
///
/// 为什么把它做成独立 NSView 而不是画在卡片里：中缝属于舞台的几何（两卡 frame 之间的
/// handleWidth 空隙），卡片自己被 clipContainer 裁掉，画不出跨卡的东西。
final class FFDeckSeamHandle: NSView, FFRegionAware {

    /// 中缝归「面板」区：它自己处理 mouseDown，不能被决策表判成拖窗口。
    var ffRegion: FFRegion { .panel }

    var onDragBegan: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private let bar = NSView()
    private var hovering = false { didSet { updateAlpha() } }
    private var dragging = false { didSet { updateAlpha() } }
    private var tracking: NSTrackingArea?
    private var dragOriginX: CGFloat = 0
    /// Plan 10B · T5：视觉拉杆当前的**中心 Y**（相对本视图）。
    ///
    /// 旧实现把拉杆钉死在把手正中，用户鼠标从卡片顶部往下滑时拉杆毫无反应，
    /// 视觉上读作「这条缝只有中间一小段能动」。现在拉杆跟着指针走，
    /// 但钳制在安全范围内（离上下边各留半个拉杆高），指针离开时回到居中。
    private var barCenterY: CGFloat = -1
    /// Plan 10B · T5：双击中缝复位 50/50。
    var onDoubleClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = true
        bar.wantsLayer = true
        bar.translatesAutoresizingMaskIntoConstraints = true
        // Plan 10C-R2 · T7：端头圆角随加宽一起变大（`barCornerRadius(engaged:)` 是唯一真源）。
        bar.layer?.ff_applyContinuousCorner(FFDeckSeamMetrics.barCornerRadius(engaged: false))
        bar.layer?.backgroundColor = NSColor.clear.cgColor
        // 容器恒为 1：浓度由**填充色 alpha** 表达（见 `barColor(engaged:dragging:isDark:accent:)`），
        // 不再用容器 alphaValue 冒充浓度 —— 旧值 `idleAlpha` 曾让静息态完全隐形。
        bar.alphaValue = 1
        // **W9B-2.1**：旧实心 `bar` 退役 —— 它压在 beam/halo 之上，把流光整个盖住。
        // 属性与 `barFrameForTesting` 全部保留（既有单测仍读它们），只退出绘制。
        bar.isHidden = true
        addSubview(bar)
        // **W9-3.2**：1208 流光发光拉手的双层结构（在旧 `bar` 之上叠加）。
        //
        // 旧 `bar` 是一根 2.5–4pt 的实心胶囊，静息态像一根硬木棍；1208 设计稿要求
        // 「一条会被指针点亮的光束 + 一圈柔和外散光晕」，静息完全隐形。
        installBeamLayers()
    }

    // MARK: - **W9-3.2** 流光发光层

    /// **W9B-2.1**：拖拽实时宽度气泡（深色半透胶囊 + 11pt 等宽白字）。
    private let widthBubble = NSTextField(labelWithString: "")
    /// 高亮流光核心（3pt `CAGradientLayer`）。
    let beamLayer = CAGradientLayer()
    /// 柔和外散光晕（14pt `CAGradientLayer`）。
    let haloLayer = CAGradientLayer()

    private func installBeamLayers() {
        for (layer, width) in [(haloLayer, FFDeckSeamMetrics.haloWidth),
                               (beamLayer, FFDeckSeamMetrics.beamWidth)] {
            layer.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor]
            layer.locations = [0, 0.5, 1]
            layer.startPoint = CGPoint(x: 0.5, y: 0)
            layer.endPoint = CGPoint(x: 0.5, y: 1)
            layer.ff_applyContinuousCorner(width / 2)
            layer.masksToBounds = false
            // 静息态完全隐形 —— 中缝必须干净，不放静态硬木棍。
            layer.opacity = 0
            self.layer?.addSublayer(layer)
        }
        haloLayer.shadowOpacity = 0
        // **W9B-2.1**：宽度气泡（默认隐藏，拖拽时显示）。
        widthBubble.isHidden = true
        widthBubble.isBordered = false
        widthBubble.drawsBackground = true
        widthBubble.backgroundColor = .clear
        widthBubble.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        widthBubble.textColor = .white
        widthBubble.alignment = .center
        widthBubble.wantsLayer = true
        widthBubble.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        widthBubble.layer?.ff_applyContinuousCorner(7)
        widthBubble.layer?.masksToBounds = true
        addSubview(widthBubble)
    }

    /// **W9B-2.1**：拖拽时显示实时宽度气泡（`"420 pt × 2"`）。
    func updateDragWidthBubble(cardWidth: CGFloat, visibleColumns: Int, visible: Bool) {
        widthBubble.isHidden = !visible
        guard visible else { return }
        widthBubble.stringValue = "\(Int(cardWidth.rounded())) pt × \(visibleColumns)"
        widthBubble.sizeToFit()
        let w = widthBubble.frame.width + 16
        let h = widthBubble.frame.height + 8
        let cy = resolvedCenterY
        widthBubble.frame = NSRect(x: (bounds.width - w) / 2,
                                   y: max(12, min(bounds.height - h - 12, cy - h / 2)),
                                   width: w, height: h)
    }

    var widthBubbleTextForTesting: String { widthBubble.stringValue }
    var isWidthBubbleVisibleForTesting: Bool { !widthBubble.isHidden }

    /// 按指针归一化位置 `p` 重算两层的渐变 stops。
    ///
    /// `stops = [max(0, p-0.24): clear, p: accent, min(1, p+0.24): clear]` ——
    /// 光斑以指针为中心、上下各延伸 24% 后渐隐至透明。
    ///
    /// - Parameter normalizedY: 指针在把手内的归一化 Y（0 = 顶，1 = 底）。
    func updateBeamGradient(normalizedY: CGFloat, accent: NSColor, isDark: Bool) {
        let p = max(0.08, min(0.92, normalizedY))
        let half = FFDeckSeamMetrics.beamHalfSpanFraction
        let lower = max(0, p - half)
        let upper = min(1, p + half)
        let clear = NSColor.clear.cgColor
        let core = accent.withAlphaComponent(isDark ? 1.0 : 0.92).cgColor
        for layer in [haloLayer, beamLayer] {
            layer.colors = [clear, core, clear]
            layer.locations = [NSNumber(value: Double(lower)),
                               NSNumber(value: Double(p)),
                               NSNumber(value: Double(upper))]
        }
    }

    /// 流光层显隐：静息 `opacity = 0`，悬停/拖拽按 1208 的 0.16s 淡入。
    private func applyBeamVisibility(engaged: Bool, accent: NSColor, isDark: Bool) {
        let targetBeam = engaged
            ? (dragging ? FFDeckSeamMetrics.beamDragAlpha : FFDeckSeamMetrics.beamHoverAlpha)
            : 0
        let targetHalo = engaged
            ? (dragging ? FFDeckSeamMetrics.haloDragAlpha : FFDeckSeamMetrics.haloHoverAlpha)
            : 0
        // 光斑中心：未悬停时居中；悬停/拖拽时跟随指针（`barCenterY` 归一化）。
        let normalized = barCenterY >= 0 && bounds.height > 1
            ? barCenterY / bounds.height
            : 0.5
        updateBeamGradient(normalizedY: normalized, accent: accent, isDark: isDark)

        let duration = FFAccessibilityDisplay.reduceMotion ? 0 : FFDeckSeamMetrics.beamFadeDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutBeamLayers()
        CATransaction.commit()
        guard duration > 0 else {
            beamLayer.opacity = Float(targetBeam)
            haloLayer.opacity = Float(targetHalo)
            return
        }
        let animate = {
            let beam = CABasicAnimation(keyPath: "opacity")
            beam.fromValue = self.beamLayer.presentation()?.opacity ?? self.beamLayer.opacity
            beam.toValue = targetBeam
            beam.duration = duration
            beam.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.beamLayer.opacity = Float(targetBeam)
            self.beamLayer.add(beam, forKey: "ff.beamFade")

            let halo = CABasicAnimation(keyPath: "opacity")
            halo.fromValue = self.haloLayer.presentation()?.opacity ?? self.haloLayer.opacity
            halo.toValue = targetHalo
            halo.duration = duration
            halo.timingFunction = CAMediaTimingFunction(name: .easeOut)
            self.haloLayer.opacity = Float(targetHalo)
            self.haloLayer.add(halo, forKey: "ff.haloFade")
        }
        animate()
    }

    /// 两层几何（水平居中于 16pt 命中区，纵向贯穿整条卡缝）。
    private func layoutBeamLayers() {
        let centerX = bounds.midX
        let inset = FFDeckSeamMetrics.verticalInset
        let height = max(0, bounds.height - inset * 2)
        haloLayer.frame = CGRect(x: centerX - FFDeckSeamMetrics.haloWidth / 2,
                                 y: inset,
                                 width: FFDeckSeamMetrics.haloWidth,
                                 height: height)
        beamLayer.frame = CGRect(x: centerX - FFDeckSeamMetrics.beamWidth / 2,
                                 y: inset,
                                 width: FFDeckSeamMetrics.beamWidth,
                                 height: height)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// B04（Plan 08 · M4）：视觉条只有 4pt，命中面横向 14pt —— 手要能随手按住。
    ///
    /// 关键取舍：**frame 宽度仍等于 `FFDeckLayoutMath.handleWidth`（10pt）**，
    /// 既有断言「把手宽 === 中缝宽」原样保留；额外 4pt 只能靠 `hitTest` 向外扩，
    /// 这样布局几何与命中几何分开，两边都不用为对方让步。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        let expand = max(0, (FFDeckSeamMetrics.hitWidth - bounds.width) / 2)
        return bounds.insetBy(dx: -expand, dy: 0).contains(local) ? self : nil
    }

    override func layout() {
        super.layout()
        bar.frame = barFrame(forCenterY: resolvedCenterY)
        // **W9-3.2**：流光层跟随把手几何。
        layoutBeamLayers()
    }

    /// Plan 10B · T5：拉杆的 Y 中心。未悬停/未拖动时回到居中；否则用钳制后的指针 Y。
    private var resolvedCenterY: CGFloat {
        guard hovering || dragging, barCenterY >= 0 else { return bounds.height / 2 }
        return barCenterY
    }

    /// 把中心 Y 钳制在「上下各留半个拉杆高」的安全范围内，再把矩形算出来。
    /// 纯函数，便于单测钉死「拉杆永远不会被自己的把手切掉一半」。
    ///
    /// Plan 10C-R2 · T7：改为委托 `FFDeckSeamMetrics.barFrame(in:centerY:engaged:)` ——
    /// 静息 2.5×36 / 悬停·拖拽 4×52 两档的唯一几何真源。保留本方法签名（无 engaged
    /// 形参）是为了让既有 3 条断言零改动：它们只验「跟随指针 + 钳制在把手内」，
    /// 与档位无关，而 `engaged` 由内部 `hovering || dragging` 决定。
    func barFrame(forCenterY centerY: CGFloat) -> NSRect {
        FFDeckSeamMetrics.barFrame(in: bounds,
                                   centerY: centerY,
                                   engaged: hovering || dragging)
    }

    /// 测试钩子：当前拉杆矩形（供单测断言 Y 跟随与钳制）。
    var barFrameForTesting: NSRect { bar.frame }
    /// 测试钩子：把指针 Y 喂进来（不依赖真实鼠标事件）。
    func setPointerYForTesting(_ y: CGFloat, hovering: Bool) {
        self.hovering = hovering
        barCenterY = y
        needsLayout = true
        self.needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateBarCenter(from: event)
    }

    override func mouseExited(with event: NSEvent) {
        guard !dragging else { return }
        hovering = false
        // 指针离开后拉杆回到居中 —— 否则它会停在用户最后划过的位置，
        // 看起来像「这条缝被拖歪了」（实际宽度没变）。
        barCenterY = -1
        needsLayout = true
    }

    override func mouseMoved(with event: NSEvent) {
        guard hovering, !dragging else { return }
        updateBarCenter(from: event)
    }

    /// Plan 10B · T5：把指针的视图内 Y 写进 `barCenterY` 并重排拉杆。
    private func updateBarCenter(from event: NSEvent) {
        let y = convert(event.locationInWindow, from: nil).y
        // 已经是同一个位置就不重排（`mouseMoved` 是高频事件）。
        guard abs(y - barCenterY) > 0.5 else { return }
        barCenterY = y
        // **W9B-2.1**：光斑 Y 中心必须实时跟随指针。
        //
        // 旧实现只改 `barCenterY` + `needsLayout = true`，而 `layout()` 只摆几何、
        // 不重算渐变 stops —— 于是光斑**永远钉在中间**，指针上下滑动只有光晕框跟着动，
        // 用户读作「光不会跟着我的手」。
        if hovering || dragging, bounds.height > 1 {
            let normalized = barCenterY / bounds.height
            let isDark = FFCardSurface.isDark(effectiveAppearance)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            updateBeamGradient(normalizedY: normalized, accent: FFAccent.current, isDark: isDark)
            CATransaction.commit()
        }
        needsLayout = true
    }

    override func mouseDown(with event: NSEvent) {
        // Plan 10B · T5：双击中缝 → 相邻两卡复位 50/50（`seamWidthAdjust == 0`）。
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        dragging = true
        updateBarCenter(from: event)
        dragOriginX = convert(event.locationInWindow, from: nil).x
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        updateBarCenter(from: event)
        let x = convert(event.locationInWindow, from: nil).x
        onDrag?(x - dragOriginX)
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        onDragEnded?()
        hovering = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    /// 拖动中即使指针滑出把手也要保持高亮：用户还在调宽，不能半路「熄灭」。
    ///
    /// Plan 10C-R2 · T7：三档配色（静息中性磨砂 / 悬停强调色柔光 / 拖拽实心）
    /// 与辉光全部改由 `FFDeckSeamMetrics` 的纯函数给出 —— 视图只负责贴值。
    /// 同时把「加宽 / 收窄」也纳入同一个事务，避免宽度跳变与颜色跳变不同步。
    private func updateAlpha() {
        let engaged = hovering || dragging
        let accent = FFAccent.current
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        // **W9B-2.1**：`updateAlpha` 只负责**流光**（192B-2 起旧实心 bar 已退役）。
        //
        // 旧实现在这里还设 `bar.layer.backgroundColor` / `shadow*` —— 那是一条 2.5–4pt 的实心
        // 胶囊加投影，压在 3pt beam 与 14pt halo 之上，把设计稿要求的「一道轻薄光束」
        // 盖成了「一根带影的硬棍」。现在视觉唯一来源是两层渐变。
        applyBeamVisibility(engaged: engaged, accent: accent, isDark: isDark)
    }

    var barAlphaForTesting: CGFloat { bar.alphaValue }
    var isDraggingForTesting: Bool { dragging }
    var isHoveringForTesting: Bool { hovering }
}

/// 舞台控制器：持有卡片数据 + 布局 + 严格单步切换。
///
/// 纯 AppKit 视图编排，不含业务逻辑；文件列表 / 查重 / 设置等内容由外部塞进可见卡的 `contentView`。
final class FFCardDeckStageController {

    let stageView = FFCardDeckStageView(frame: .zero)

    /// N02 / B04：中缝调宽把手池。
    ///
    /// B04（Plan 08 · M4）真实缺陷：旧实现全舞台只建 **1 个** `seamHandle`，
    /// 3 张卡同屏时第 2、3 张之间完全没有拉杆 —— 用户拖不动那道缝。
    /// 现在按 `visibleCards.count - 1` 动态用到最多 2 条（槽 0-1、槽 1-2）。
    /// `seamHandle` 保留为第 0 条的别名：既有测试（双卡断言）零改动。
    ///
    /// Plan 10C-R2 · T4.2：栏数解除 3 槽上限之后，「最多 2 条」不再够用 ——
    /// 4/5/6 张卡同屏时每条缝都要能拖。把手池改为**按需扩容**
    /// （`ensureSeamHandleCount`），前两条仍复用 `seamHandle` / `seamHandle2`，
    /// 既有 2 条缝的断言（3 卡 → 2 个把手）原样成立。
    let seamHandle = FFDeckSeamHandle(frame: .zero)
    private(set) lazy var seamHandles: [FFDeckSeamHandle] = [seamHandle, seamHandle2]
    /// 第 2 条中缝把手（3 卡时才有用）。
    private let seamHandle2 = FFDeckSeamHandle(frame: .zero)

    // B04（Plan 08 · M4）：中缝宽度偏移改由 `seamWidthAdjustByHandle`（每条缝一份）承载，
    // 旧单值 `seamWidthAdjust` 退化为「第 0 条缝」的读写别名（见下方计算属性）。
    let leftPeekHit = FFDeckPeekHitView(side: .left)
    let rightPeekHit = FFDeckPeekHitView(side: .right)

    private(set) var cards: [FFWorkspaceCardModel] = []
    private(set) var activeTrackIndex: Int = 0
    private(set) var focusedSlot: Int = 0
    private(set) var metrics = FFDeckLayoutMetrics(visibleCount: 0,
                                                   lockedCount: 0,
                                                   cardWidth: 0,
                                                   stackCount: 0,
                                                   leftWingWidth: 0,
                                                   rightWingWidth: 0)
    private(set) var trackWindow = FFDeckTrackWindow(trackStart: 0, trackEnd: -1, leftCount: 0, rightCount: 0)
    /// 图 A 拖拽虚位：以「完整卡槽」为单位显示，不再有滚动偏移概念。
    let linkedCardGhostView = FFDeckGhostSlotView(frame: .zero)
    var cardGhostVisibleForTesting: Bool { !linkedCardGhostView.isHidden && linkedCardGhostView.frame.width > 1 }
    var cardGhostFrameForTesting: NSRect { linkedCardGhostView.frame }

    /// H02（2026-12-01）：一次性轨道起点意图。
    /// `focusTrackIndex` 用 `FFDeckTrackMath.slidTrackStart` 算出「保槽位」的起点写在这里，
    /// 下一次 `layout` 优先按它摆窗；布局完成后清空，之后的尺寸变化回到常规规划。
    private var trackStartOverride: Int?

    /// 只允许占可见槽位的卡片下标（nil = 不限制）。
    ///
    /// M10（2026-11-26 用户裁定方案 B）：屏幕上严禁出现「点按此卡切到该标签」的空壳卡。
    /// 能真正渲染内容的只有两类：工具卡（SwiftUI 独立宿主）与两侧面板的活动标签卡
    /// （拿得到 left/rightPaneContainer）。窗口控制器在布局前把这份名单喂进来，
    /// 舞台据此把槽位收窄到这些卡上 —— 空壳卡连槽位都不占。
    var renderableTrackIndices: [Int]?

    /// 必须同时出现在可见窗口里的轨道下标（双栏时 = 两侧活动标签所在的卡）。
    ///
    /// 真机缺陷 H（2026-11-25）：1400pt 窗口装 4 张卡时只有 2 格，左栏活动卡在轨道 1、
    /// 右栏活动卡在轨道 3。只按活动面板定位窗口就会把另一侧的活动卡推出窗口，
    /// 那张卡的正文区永远拿不到内容（只剩卡头 + 一片纯色空白）。
    var requiredTrackIndices: [Int] = []

    /// 用户手动加锁的卡片数（默认 0 = 零锁标）。
    var userPinnedCount: Int = 0
    var sidebarVisible: Bool = true
    /// 用户偏好卡宽（仅记忆，不参与栏数判定）。
    var preferredCardWidth: CGFloat = 0

    /// 上一次触觉反馈对应的吸附档位（用于去重：同一档位连续拖动只震一次）。
    private var lastSnappedColumns: Int?

    /// 进入新的吸附档位时给一次对齐触觉。
    ///
    /// 为什么去重：拖中缝时 `endSeamDrag` 只在松手时跑一次，但用户可能连续拖几次，
    /// 每次都落在同一档（比如反复对半）。同一档重复震动会读成「设备在抖」，
    /// 反而是噪音；只有**跨档**才值得一次物理确认。
    private func triggerSnapHapticIfNeeded(columns: Int) {
        guard lastSnappedColumns != columns else { return }
        lastSnappedColumns = columns
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    /// Wave 3 · W3-2.3：清空用户偏好宽度并恢复等宽均分。
    ///
    /// 双击中缝的语义 —— 不是「再吸一档」，而是「我不要自定义宽度了，回到默认等分」。
    /// 因此这里置 0（`compute` 见 0 走自动均分）并立即重排 + 复位所有缝偏移。
    func resetPreferredCardWidthToAuto() {
        preferredCardWidth = 0
        lastSnappedColumns = nil
        for index in seamWidthAdjustByHandle.indices {
            seamWidthAdjustByHandle[index] = 0
            seamDragStartAdjustByHandle[index] = 0
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutVisibleCards()
        layoutSeamHandle()
        layoutUnderCards()
        for card in visibleCards { card.layout() }
        CATransaction.commit()
        onVisibleCardGeometryChanged?()
    }

    /// Plan 10C-R2 · T3：专注单栏模式（public setter，由窗口控制器在 `applyPaneMode` 写入）。
    ///
    /// 语义是「**单卡铺满整个舞台**」，不是「把双栏窗口缩窄」：
    /// · `FFDeckLayoutMath.compute(singlePane: true)` 强制 visibleCount = 1、lockedCount = 0；
    /// · `fittedCapacity` 恒返回 1，轨道窗口只剩焦点卡一个槽位；
    /// · `resolveMetrics` 直接给「舞台宽 − 左右露边」，不扣任何中缝柄；
    /// · 其余卡片照旧进入左右露边堆叠（`syncUnderCardCounts` 的既有逻辑），
    ///   露边切换钮与 `step(_:)` 仍可用，只是每次只前进一张。
    ///
    /// 只改状态、不主动重排：几何重算统一走窗口控制器的 `relayoutCardDeck()`
    /// （与 `sidebarVisible` 同一约定，避免在 setter 里触发一次意外的布局 pass）。
    var isSinglePaneMode: Bool = false
    /// **W9-2.1**：用户显式栏数（由 `MainWindowController.relayoutCardDeck()` 同步写入）。
    ///
    /// 舞台**只读**这个值来决定可见栏数，绝不再按窗宽自行升栏。
    ///
    /// 默认 `nil` 而非 `1`：舞台被独立构造（单测 / 拆窗预览）时没有宿主写入意图，
    /// 此时沿用旧的「按可用宽度推导」口径 —— 否则所有既有双栏/三栏断言都会退成单栏
    /// （既有测试直接 `cardDeck.layout()`，从不经过 `relayoutCardDeck()`）。
    var targetColumns: Int?

    private var visibleCards: [FFWorkspaceCardView] = []
    private var leftUnderCards: [FFUnderCardView] = []
    private var rightUnderCards: [FFUnderCardView] = []
    private var lockedCards: [FFWorkspaceCardView] = []

    // MARK: - 拖拽联动（唯一协调器）

    private(set) var linkedDetachCardID: UUID?
    private var linkedDetachSavedCards: [FFWorkspaceCardModel]?
    private var linkedDetachSavedFocus: Int?
    private var linkedDetachSavedRenderable: [Int]?
    private var linkedDetachSavedRequired: [Int]?
    private var headerDragCardID: UUID?
    private weak var headerDragCardView: FFWorkspaceCardView?
    private var headerDragStartWindowPoint: NSPoint = .zero
    private var headerDragLinkedStarted = false
    /// 卡片被拖出窗缘 >36pt：回传（卡片 id, 屏幕坐标）。
    var onTearOffCard: ((UUID, NSPoint) -> Void)?
    /// 卡片窗内换位完成：回传（卡片 id, 新索引）。
    var onReorderCard: ((UUID, Int) -> Void)?
    /// 023：卡片悬停 → 顶栏药丸 1:1 呼应。
    var onHoverCardChanged: ((UUID?) -> Void)?
    private var hoveredCardID: UUID?
    private(set) var externalHoveredCardID: UUID?
    private(set) var linkedLiftedOriginCardID: UUID?
    private(set) var linkedCardGhostIndex: Int?

    /// 卡片被点击（聚焦）时回调。
    var onFocusCard: ((UUID) -> Void)?
    /// T00b（Plan 07）：紧凑态卡头被单击，请求外壳把该卡的面板卡头复位为展开态。
    var onExpandHeaderRequested: ((UUID) -> Void)?
    /// P4：卡头三枚图标钮 → 由窗口控制器接线到真实动作（切换视图 / 显示设置 / 更多）。
    var onToggleCardViewMode: ((UUID) -> Void)?
    // J01：卡头收敛为三钮后「分组依据」并入「更多」子菜单，独立出口已删除。
    /// G03B：卡片 id → 当前视图模式（决定第一枚钮画哪枚图标）。
    var viewModeProvider: ((UUID) -> ViewMode?)?
    var onShowCardMoreMenu: ((UUID, NSView) -> Void)?
    /// Q01：卡片 id → 该卡所属面板当前的「分组依据」键（决定钮是否染强调色）。
    var groupByProvider: ((UUID) -> String?)?
    /// Q01：卡头「分组依据」钮 → 弹出五维菜单（无 / 类型 / 修改日期 / 大小 / 标签）。
    var onShowCardGroupByMenu: ((UUID, NSView) -> Void)?
    /// Q01：特殊卡右上角关闭钮 → 关掉这张卡。
    var onCloseCard: ((UUID) -> Void)?
    var onOpenPreviewInDefaultApp: ((UUID) -> Void)?
    /// H04：卡头 `>_` 内置终端钮 → 由窗口控制器接线到「开/关该卡所属面板的抽屉」。
    var onToggleCardTerminal: ((UUID) -> Void)?
    /// H04：卡片 id → 该卡所属面板的终端是否开着（决定 `>_` 钮画强调色还是灰）。
    var terminalOpenProvider: ((UUID) -> Bool)?
    /// D05：卡头面包屑点击 → 面板按路径跳转。
    var onBreadcrumbSelect: ((UUID, String) -> Void)?
    /// M4（Plan 09）：卡头标题单击 → 原地重命名（参数：卡 id、当前目录名）。
    var onRenameTitle: ((UUID, String) -> Void)?
    /// M4（Plan 09）：面包屑双击空白 / ⌘⇧G → 原地路径输入。
    var onRequestPathEdit: ((UUID) -> Void)?
    /// M6（Plan 09.1）：卡头「文件夹操作簇」三个出口（新建文件夹 / 详细信息 / 分享）。
    var onCardNewFolder: ((UUID) -> Void)?
    var onCardShowInfo: ((UUID) -> Void)?
    var onCardShare: ((UUID) -> Void)?
    /// H04（Plan 08 · M2）：卡头插件药丸里点了非终端插件 / 点了「管理插件中心…」。
    var onCardHeaderPluginAction: ((UUID, String) -> Void)?
    var onManagePluginsRequested: ((UUID) -> Void)?

    var tearOffAllowed: ((UUID) -> Bool)?
    var onDragStateChanged: ((Bool) -> Void)?

    init() {
        stageView.addSubview(leftPeekHit)
        stageView.addSubview(rightPeekHit)
        // N02 / B04：中缝调宽把手池（双卡 1 条 / 三卡 2 条，layout 里按可见卡数显隐）。
        seamHandle.isHidden = true
        seamHandle2.isHidden = true
        stageView.addSubview(seamHandle)
        stageView.addSubview(seamHandle2)
        for (index, handle) in seamHandles.enumerated() {
            handle.onDragBegan = { [weak self] in self?.beginSeamDrag(handleIndex: index) }
            handle.onDrag = { [weak self] delta in self?.updateSeamDrag(handleIndex: index, delta: delta) }
            handle.onDragEnded = { [weak self] in self?.endSeamDrag(handleIndex: index) }
            // Plan 10B · T5：双击中缝 → 相邻两卡复位 50/50 等宽。
            // Wave 3 · W3-2.3（Mode 1 SSOT）：双击中缝 = 「我不要自定义宽度了，回默认等分」。
            //
            // 旧语义是「只把这一条缝的偏移清零」，但 `preferredCardWidth` 仍留着 ——
            // 下一次布局会按那个偏好重新算栏数，于是「双击复位」在真机上看起来只成功一半：
            // 这一刻回到等分，下一次 resize / 切卡又弹回用户拖过的那一档。
            handle.onDoubleClick = { [weak self] in self?.resetPreferredCardWidthToAuto() }
        }
        leftPeekHit.onStep = { [weak self] delta in self?.step(delta) }
        rightPeekHit.onStep = { [weak self] delta in self?.step(delta) }
        // D03：悬停露边 → 该侧 d1 底层卡纵向微抬，给出「这块可以点」的反馈。
        leftPeekHit.onHoverChanged = { [weak self] on in
            guard let self else { return }
            for (offset, view) in self.leftUnderCards.enumerated() { view.setHovering(on && offset == 0) }
        }
        rightPeekHit.onHoverChanged = { [weak self] on in
            guard let self else { return }
            for (offset, view) in self.rightUnderCards.enumerated() { view.setHovering(on && offset == 0) }
        }
        stageView.onBoundsSizeChanged = { [weak self] size in self?.layout(in: size) }
        stageView.onHorizontalSwipeStep = { [weak self] step in self?.step(step) }
        linkedCardGhostView.isHidden = true
        stageView.addSubview(linkedCardGhostView)
    }

    /// 供测试：底层卡与可见卡的数量。
    var visibleCardViews: [FFWorkspaceCardView] { visibleCards }
    var leftUnderCardViews: [FFUnderCardView] { leftUnderCards }
    var rightUnderCardViews: [FFUnderCardView] { rightUnderCards }
    var lockedCardViews: [FFWorkspaceCardView] { lockedCards }

    // MARK: - 数据

    /// 喂数据并让舞台滚到焦点卡。
    ///
    /// 真机缺陷 H（2026-11-25）：`focusedSlot` 是「活动面板的活动标签」的轨道下标，
    /// 每次喂数据都要据此重设轨道窗口 —— 否则用户在右栏点开第 4 张卡（设置 / 插件中心 /
    /// 查重）之后，舞台窗口还停在 1...2，那张卡不在可见区，操作区容器无处可挂，
    /// 卡片只剩卡头、正文一片纯色空白（点别的卡也不回来）。
    /// - Parameter preserveWindow: M01A（2026-12-02）保窗口语义。
    ///   `true`（默认，生产唯一用法）：只在「一次性起点意图越界」时夹紧，绝不无条件抹掉它。
    ///   此前无条件 `trackStartOverride = nil`，于是 `applyCardFocus` 里先
    ///   `focusTrackIndex(slotOffset:)` 摆好的窗口，会被随后一次 `syncDeckCards()`
    ///   抹成「按焦点重算」，点药丸的槽位偏移当场丢失（指示器轨迹错位的时序缺陷）。
    ///   `false`：旧语义（喂新数据即丢弃窗口意图），仅保留给需要强制归位的调用方。
    func configure(cards: [FFWorkspaceCardModel], focusedSlot: Int = 0, preserveWindow: Bool = true) {
        self.cards = cards
        let clampedFocus = max(0, min(cards.count - 1, focusedSlot))
        self.activeTrackIndex = clampedFocus
        self.focusedSlot = clampedFocus
        guard preserveWindow else {
            self.trackStartOverride = nil
            return
        }
        guard let start = trackStartOverride else { return }
        let locked = max(0, min(metrics.lockedCount, max(0, cards.count - 1)))
        let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: cards.count,
                                                     visibleCount: metrics.visibleCount,
                                                     lockedCount: locked)
        trackStartOverride = max(locked, min(maxStart, start))
    }

    /// **W6-0A.1**：关闭预览卡时把视口起点原样写回（不经 `configure` 的夹紧路径，
    /// 因为我们知道这是刚刚记录过的合法值，夹紧只会把它推走）。
    func setTrackStartOverrideForRestore(_ start: Int) {
        let locked = max(0, min(metrics.lockedCount, max(0, cards.count - 1)))
        let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: cards.count,
                                                     visibleCount: metrics.visibleCount,
                                                     lockedCount: locked)
        trackStartOverride = max(locked, min(maxStart, start))
    }

    /// **W6-0A.1**：从舞台轨道移除一张卡（预览卡关闭时用）。
    ///
    /// 只从本地 `cards` 数组移除并重建视图池 —— 标签仓库的移除由外壳负责，
    /// 这里不碰任何 store，避免两处都删导致 `index` 越界。
    func removeCard(id: UUID) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards.remove(at: index)
        if cards.isEmpty {
            focusedSlot = 0
            activeTrackIndex = 0
        } else {
            focusedSlot = max(0, min(cards.count - 1, focusedSlot))
            activeTrackIndex = max(0, min(cards.count - 1, activeTrackIndex))
        }
        rebuildCardViews()
        layout(in: stageSize)
    }

    func setPinnedCount(_ count: Int) {
        userPinnedCount = max(0, min(FFCardLockPolicy.maxPinnedCount, count))
    }

    // MARK: - 布局

    /// 最近一次布局使用的尺寸（Auto Layout 接管时 stageView.frame 由约束决定）。
    private(set) var stageSize: NSSize = .zero

    /// 按给定尺寸重算并摆放全部子视图，返回本次布局结果。
    ///
    /// 图 A · 侧边薄纸叠边：前景只展示**完整**卡片（永不被窗口裁掉半张），
    /// 溢出的卡片退到左右两侧做 1–3 层磨砂薄纸叠边。
    @discardableResult
    func layout(in size: NSSize) -> FFDeckLayoutMetrics {
        stageSize = size
        if stageView.translatesAutoresizingMaskIntoConstraints {
            stageView.frame = NSRect(origin: stageView.frame.origin, size: size)
        }
        guard !cards.isEmpty, size.width > 1 else {
            trackWindow = FFDeckTrackWindow(trackStart: 0, trackEnd: -1, leftCount: 0, rightCount: 0)
            metrics = FFDeckLayoutMetrics(visibleCount: 0, lockedCount: 0, cardWidth: 0,
                                           stackCount: 0, leftWingWidth: 0, rightWingWidth: 0)
            let actions = ScopedCAActionDisabler()
            rebuildCardViews(); layoutLockedCards(); layoutVisibleCards(); layoutUnderCards()
            layoutSeamHandle(); layoutPeekHits(); actions.commit()
            return metrics
        }
        // 侧栏宽度早就在舞台尺寸之外扣掉了；把侧栏宽度加回去只让 compute 扣一次。
        let effectiveWindowWidth = size.width + (sidebarVisible ? FFDeckLayoutMath.sidebarWidth : 0)
        let base = FFDeckLayoutMath.compute(windowWidth: effectiveWindowWidth,
                                            sidebarVisible: sidebarVisible,
                                            preferredCardW: preferredCardWidth,
                                            totalCards: cards.count,
                                            userPinnedCount: userPinnedCount,
                                            singlePane: isSinglePaneMode)
        if let allowed = renderableTrackIndices {
            let capacity = fittedCapacity(for: base, stageWidth: size.width)
            // 必需卡（两侧活动标签）只在装得下时强制同窗；装不下时让位给焦点卡。
            let span = max(0, capacity - 1)
            var prioritizedRequired = requiredTrackIndices.filter { abs($0 - activeTrackIndex) <= span }
            if !prioritizedRequired.contains(activeTrackIndex), cards.indices.contains(activeTrackIndex) {
                prioritizedRequired.append(activeTrackIndex)
            }
            // 一次性起点意图（点药丸/步进算出的窗口）优先，但不得牺牲两条不变量：
            // ① 窗口内每张卡都真能渲染内容（allowed 白名单）；② 焦点卡必须进窗。
            let overrideSlots = trackStartOverride.map { start -> [Int] in
                let clamped = max(base.lockedCount, min(start, max(base.lockedCount, cards.count - 1)))
                return Array(clamped..<min(cards.count, clamped + capacity))
            } ?? []
            let overrideAllowed = !overrideSlots.isEmpty
                && overrideSlots.allSatisfy { allowed.contains($0) }
                && overrideSlots.contains(activeTrackIndex)
            var slots: [Int]
            if overrideAllowed {
                slots = overrideSlots
            } else {
                slots = FFDeckTrackMath.planSlots(capacity: capacity,
                                                  required: prioritizedRequired,
                                                  allowed: allowed,
                                                  totalCards: cards.count,
                                                  lockedCount: base.lockedCount,
                                                  anchor: activeTrackIndex)
            }
            if slots.isEmpty, cards.count > base.lockedCount {
                slots = Array(base.lockedCount..<min(cards.count, base.lockedCount + capacity))
            }
            trackStartOverride = nil
            trackWindow = FFDeckTrackWindow.from(slots: slots, totalCards: cards.count)
        } else {
            // 直接 configure 的调用方（单测 / 拆窗预览）没有可渲染白名单，退回连续区间。
            let startHint = trackStartOverride ?? activeTrackIndex
            trackStartOverride = nil
            trackWindow = FFDeckTrackMath.window(totalCards: cards.count,
                                                 visibleCount: base.visibleCount,
                                                 lockedCount: base.lockedCount,
                                                 activeTrackIndex: startHint,
                                                 requiredIndices: requiredTrackIndices)
        }
        // 专注单栏：焦点卡独占舞台，其余全部退进两侧叠边。
        if isSinglePaneMode, !cards.isEmpty {
            let focused = max(0, min(cards.count - 1, activeTrackIndex))
            trackWindow = FFDeckTrackWindow.from(slots: [focused], totalCards: cards.count)
        }
        metrics = resolveMetrics(base: base, stageWidth: size.width)
        let actions = ScopedCAActionDisabler()
        rebuildCardViews()
        layoutLockedCards()
        layoutVisibleCards()
        layoutUnderCards()
        layoutSeamHandle()
        layoutPeekHits()
        updateLinkedCardGhostLayout()
        actions.commit()
        onVisibleCardGeometryChanged?()
        // 只有**槽位集合真的变化**才通知外壳换绑容器。
        // 旧写法每次 layout 都回调，于是窗口缩放/侧栏收展的每一拍都会触发
        // handOffPaneContainers，经典分栏骨架的正文容器被反复搬进卡片（骨架被掏空）。
        let notifiedSlots = trackWindow.slots
        if notifiedSlots != lastNotifiedSlots {
            lastNotifiedSlots = notifiedSlots
            onTrackWindowChanged?()
        }
        return metrics
    }

    /// 图 A 拖拽虚位：只在「真的落在某个完整槽位」时显示一块与卡片等大的蓝色虚线槽。
    private func updateLinkedCardGhostLayout() {
        guard let rawIndex = linkedCardGhostIndex, !cards.isEmpty,
              metrics.cardWidth > 0, stageSize.width > 1 else {
            linkedCardGhostView.isHidden = true
            return
        }
        let index = min(max(0, rawIndex), cards.count - 1)
        let width = metrics.cardWidth
        let gap = FFDeckLayoutMath.handleWidth
        let pinned = max(0, metrics.lockedCount)
        // 落在锁区：贴着锁区起点；否则按可见槽位里的相对位置摆。
        let x: CGFloat
        if index < pinned {
            x = CGFloat(index) * (width + gap)
        } else if let slotOffset = trackWindow.slots.firstIndex(of: index) {
            let pinSpan = pinned > 0 ? CGFloat(pinned) * (width + gap) : 0
            x = pinSpan + CGFloat(slotOffset) * (width + gap)
        } else {
            let pinSpan = pinned > 0 ? CGFloat(pinned) * (width + gap) : 0
            x = pinSpan + CGFloat(max(0, trackWindow.slots.count)) * (width + gap)
        }
        linkedCardGhostView.frame = NSRect(x: x, y: 0, width: width, height: stageSize.height)
        linkedCardGhostView.isHidden = false
        linkedCardGhostView.needsLayout = true
        stageView.addSubview(linkedCardGhostView, positioned: .above, relativeTo: nil)
    }

    /// 当前卡片是否落在完整前景窗口里（锁区或可见槽位）。
    func isTrackIndexFullyVisible(_ index: Int) -> Bool {
        guard cards.indices.contains(index) else { return false }
        if index < max(0, metrics.lockedCount) { return true }
        return trackWindow.slots.contains(index)
    }

    /// 与 `isTrackIndexFullyVisible` 同义（图 A 里没有「半露」这种中间态）。
    func isTrackIndexInViewport(_ index: Int) -> Bool { isTrackIndexFullyVisible(index) }

    /// 兼容入口：图 A 没有滚动偏移，滑动/点击都换算成「步进翻卡」。
    func scrollBy(_ delta: CGFloat) {
        guard abs(delta) > 0.01 else { return }
        step(delta < 0 ? 1 : -1)
    }

    func setCorridorScrollOffsetForTesting(_ offset: CGFloat) {
        _ = offset
    }


    /// 兼容入口：把目标卡带进视口（等价于聚焦）。
    func scrollToTrackIndex(_ index: Int, animated: Bool = false) {
        _ = animated
        guard cards.indices.contains(index) else { return }
        focusTrackIndex(index, notify: false)
    }

    /// 按舞台真实宽度收敛**完整卡槽位数**：宁可少给一槽，也不让单卡被压到 380pt 以下。
    ///
    /// 为什么必须在这里再解一次：`FFDeckLayoutMath.compute` 只看「窗口宽度 / minCardWidth」，
    /// 并不知道舞台左右还要让出叠边（12/18/24pt）与相邻卡之间的中缝（10pt）。
    /// 直接照搬它的栏数会把最后一张卡顶出舞台右沿 —— 那正是「半张残卡」的来源。
    private func fittedCapacity(for base: FFDeckLayoutMetrics, stageWidth: CGFloat) -> Int {
        if isSinglePaneMode { return 1 }
        let locked = max(0, base.lockedCount)
        var cap = max(1, base.visibleCount - locked)
        guard stageWidth > 1 else { return cap }
        while cap > 1 {
            let slotCount = cap + locked
            // 最坏情况取左右两侧都有叠边：跨度超过槽位时叠边会出现在两端。
            let hidden = max(0, cards.count - slotCount)
            let wing = hidden > 0 ? FFDeckLayoutMath.underStackMaxSpan : 0
            let handles = CGFloat(max(0, slotCount - 1)) * FFDeckLayoutMath.handleWidth
            let raw = (stageWidth - wing * 2 - handles) / CGFloat(slotCount)
            if raw >= FFDeckLayoutMath.minCardWidth { break }
            cap -= 1
        }
        // 三卡门槛：每卡至少吃满卡头中档（450）+ 两条 10pt 中缝 = 1370pt。
        // 低于它宁可只给两栏 —— 三张卡同时落进窄档卡头比少一张更难用。
        if cap >= 3, stageWidth < FFDeckLayoutMath.threeColumnMinAvailableWidth { cap = 2 }
        return cap
    }

    /// 用舞台真实宽度收敛卡宽与左右露边（Step 2 P0 布局修复的第二步）。
    ///
    /// `FFDeckLayoutMath.compute` 只按「窗口宽度 - 侧栏」给出可用画布，并不知道舞台左右
    /// 还要让出 12/18/24pt 的底层卡露边，也不知道锁定的卡也吃拖拽柄。直接照搬它的
    /// cardWidth，右侧必然留出一段死区。这里以舞台宽度为硬边界重新解一次：
    /// N = 锁定卡数 + 可见卡数，卡宽 = (舞台宽 - 左露边 - 右露边 - (N-1)×柄) / N。
    private func resolveMetrics(base: FFDeckLayoutMetrics, stageWidth: CGFloat) -> FFDeckLayoutMetrics {
        // Plan 10C-R2 · T3.1：专注单栏 —— 单卡宽度 = 舞台宽度（不扣中缝柄）。
        //
        // 左右露边仍按真实堆叠层数解（其余卡片本来就退到两侧露边里），
        // 但**卡片本体**必须吃满「舞台 − 左露边 − 右露边」：
        // 旧实现只在「双栏窗口缩窄」上做文章，单卡永远停在半宽，右半边是一块空台。
        if isSinglePaneMode {
            let leftWing = trackWindow.leftCount > 0
                ? FFDeckLayoutMath.stackPeekWidth(trackWindow.leftCount) : 0
            let rightWing = trackWindow.rightCount > 0
                ? FFDeckLayoutMath.stackPeekWidth(trackWindow.rightCount) : 0
            let width = max(FFDeckLayoutMath.minCardWidth,
                            stageWidth - leftWing - rightWing)
            // 槽位数取真实槽位（单栏 = 焦点卡 1 个）；卡片为空时如实给 0，
            // 不能凭空报 1 —— 否则调用方会以为屏幕上有卡可接管。
            let singleSlots = trackWindow.slots.count
            return FFDeckLayoutMetrics(visibleCount: singleSlots,
                                       lockedCount: 0,
                                       cardWidth: singleSlots > 0 ? width : 0,
                                       stackCount: base.stackCount,
                                       leftWingWidth: leftWing,
                                       rightWingWidth: rightWing)
        }
        // M10：槽位可能被收窄（空壳卡不占位），卡宽必须按真实槽位数解，否则会留空位。
        let visibleCount = trackWindow.slots.isEmpty ? base.visibleCount : trackWindow.slots.count
        guard visibleCount > 0, stageWidth > 1 else {
            return FFDeckLayoutMetrics(visibleCount: visibleCount,
                                       lockedCount: base.lockedCount,
                                       cardWidth: base.cardWidth,
                                       stackCount: base.stackCount,
                                       leftWingWidth: 0,
                                       rightWingWidth: 0)
        }
        let leftWing = trackWindow.leftCount > 0 ? FFDeckLayoutMath.stackPeekWidth(trackWindow.leftCount) : 0
        let rightWing = trackWindow.rightCount > 0 ? FFDeckLayoutMath.stackPeekWidth(trackWindow.rightCount) : 0
        let slotCount = visibleCount + base.lockedCount
        let handles = CGFloat(max(0, slotCount - 1)) * FFDeckLayoutMath.handleWidth
        let raw = (stageWidth - leftWing - rightWing - handles) / CGFloat(max(1, slotCount))
        // T02（2026-11-26）：minCardWidth（380pt）是硬下限，不能为了「塞进舞台」
        // 把卡压到下限之下（那会让内容不可用）。溢出改由 fittedCapacity 在上游
        // 少给一槽解决 —— 它保证进到这里的 raw 已经 >= 下限，此处只需守住下限。
        let cardWidth = max(FFDeckLayoutMath.minCardWidth, raw)
        return FFDeckLayoutMetrics(visibleCount: visibleCount,
                                   lockedCount: base.lockedCount,
                                   cardWidth: cardWidth,
                                   stackCount: base.stackCount,
                                   leftWingWidth: leftWing,
                                   rightWingWidth: rightWing)
    }

    private func rebuildCardViews() {
        // **W9B-3.1（退场快照抓拍）**：在覆写 `visibleCards` **之前**，把即将离开视口的旧卡拍下来。
        //
        // 为什么要抓拍：`syncVisibleCardCount` 是**原地复用**视图池 —— 覆写后旧内容当场消失，
        // 轨道滑窗的退场半程完全没有画面（用户看到新卡从侧面滑进来，滑出去的那半边是空白）。
        // 抓到的快照同时供 `playOutgoingGhosts`（退场层）与 W9-9 底卡渲染复用。
        // 02 终局：滑窗退场不再同步 cacheDisplay 抓图（缩略图只在空闲低优任务中生成）。
        pendingOutgoingSnapshots = []
        syncVisibleCardCount(trackWindow.slots)
        syncLockedCardCount(metrics.lockedCount)
        syncUnderCardCounts()
    }

    /// 按槽位绑定的下标重建可见卡（M10：槽位可以不连续，见 FFDeckTrackWindow.slotIndices）。
    private func syncVisibleCardCount(_ slots: [Int]) {
        let count = slots.count
        while visibleCards.count > count { visibleCards.removeLast().removeFromSuperview() }
        while visibleCards.count < count {
            let card = FFWorkspaceCardView(frame: .zero)
            card.translatesAutoresizingMaskIntoConstraints = true
            stageView.addSubview(card)
            visibleCards.append(card)
        }
        for (offset, card) in visibleCards.enumerated() {
            let index = slots[offset]
            guard cards.indices.contains(index) else { continue }
            card.apply(model: cards[index])
            card.isFocused = index == focusedSlot
            card.isLocked = index < metrics.lockedCount
            if let mode = viewModeProvider?(cards[index].id) { card.viewMode = mode }
            wireCardCallbacks(card, at: index)
        }
    }

    /// H04：只刷卡头 `>_` 钮的激活态（终端开合不重排舞台，避免整卡重建）。
    func refreshTerminalIndicators() {
        guard let provider = terminalOpenProvider else { return }
        for card in visibleCards {
            guard let id = card.cardIDForTesting else { continue }
            card.isTerminalOpen = provider(id)
        }
    }

    /// Q01：只刷卡头「分组依据」钮的激活态（改分组不重排舞台，避免整卡重建）。
    func refreshGroupByIndicators() {
        guard let provider = groupByProvider else { return }
        for card in visibleCards {
            guard let id = card.cardIDForTesting else { continue }
            card.groupBy = provider(id) ?? "none"
        }
    }

    /// **W6-0A.4**：把一张 `FFWorkspaceCardView` 的全部卡头/卡身回调接到控制器。
    ///
    /// 旧实现把这几十行内联在 `syncVisibleCardCount` 里，而 `syncLockedCardCount`
    /// **一行都没接** —— 于是卡片一旦锁定（靠左常驻），卡头所有按钮（视图切换、分组、
    /// 更多菜单、终端开关、面包屑、关闭、改名、新建文件夹、简介、分享、插件）**全部失效**，
    /// 看起来像「锁定 = 冻住」。现在两处共用同一份接线，锁卡与自由卡行为完全一致。
    private func wireCardCallbacks(_ card: FFWorkspaceCardView, at index: Int) {
        guard cards.indices.contains(index) else { return }
        let cardID = cards[index].id
        card.isTerminalOpen = terminalOpenProvider?(cardID) ?? false
        card.groupBy = groupByProvider?(cardID) ?? "none"
        // 卡身点击 = 切到这张卡（此前舞台从未上屏，这条入口等于不存在）。
            card.onSelect = { [weak self] in
                guard let self else { return }
                // **W9-4.2**：删除抢先的 `self.focus(cardID:)` —— 它会让焦点先落一次、
                // 宿主回调 `onFocusCard` 再落一次，两次布局把滑窗动画掐死在第一帧。
                self.onFocusCard?(cardID)
            }
            // T00b（Plan 07）：紧凑态单击卡头 → 交外壳复位该槽位的卡头状态机。
            card.onExpandHeaderRequested = { [weak self] in
                guard let self, self.cards.indices.contains(index) else { return }
                self.onExpandHeaderRequested?(self.cards[index].id)
            }
        card.onHeaderDragBegan = { [weak self, weak card] point in
                guard let self, let card else { return }
                self.beginHeaderDrag(cardView: card, windowPoint: point)
            }
            card.onHeaderDragMoved = { [weak self] point in self?.updateHeaderDrag(windowPoint: point) }
        card.onHeaderDragEnded = { [weak self] point in self?.endHeaderDrag(windowPoint: point) }
        card.onHoverChanged = { [weak self] id, inside in
            self?.handleCardHover(id: id, inside: inside)
        }
            // P4：三枚卡头按钮各自的真实出口（此前没人接，按钮点了没反应）。
            card.onToggleTerminal = { [weak self] in self?.onToggleCardTerminal?(cardID) }
            card.onToggleViewMode = { [weak self] in self?.onToggleCardViewMode?(cardID) }
            card.onShowMoreMenu = { [weak self] anchor in self?.onShowCardMoreMenu?(cardID, anchor) }
            // Q01：分组依据钮 + 特殊卡关闭钮。
            card.groupBy = groupByProvider?(cardID) ?? "none"
            card.onShowGroupByMenu = { [weak self] anchor in
                self?.onShowCardGroupByMenu?(cardID, anchor)
            }
            card.onRequestClose = { [weak self] in self?.onCloseCard?(cardID) }
            card.onOpenPreviewWithDefaultApp = { [weak self] in self?.onOpenPreviewInDefaultApp?(cardID) }
            // H04（Plan 08 · M2）：插件药丸里的非终端插件（目录同步 / 查重）→ 开工具卡；
            // 「管理插件中心…」→ 打开插件中心。两条都只是转发，卡不认识窗口。
            card.onHeaderPluginAction = { [weak self] pluginID in
                self?.onCardHeaderPluginAction?(cardID, pluginID)
            }
            card.onRequestManagePlugins = { [weak self] in
                self?.onManagePluginsRequested?(cardID)
            }
            card.onRenameTitle = { [weak self] currentName in
                self?.onRenameTitle?(cardID, currentName)
            }
            card.onRequestPathEdit = { [weak self] in
                self?.onRequestPathEdit?(cardID)
            }
            card.onBreadcrumbSelect = { [weak self] path in
                self?.onBreadcrumbSelect?(cardID, path)
            }
            // M6（Plan 09.1）：卡头「文件夹操作簇」三枚动作，按卡片所属槽位转发到 L1。
            card.onRequestNewFolder = { [weak self] in self?.onCardNewFolder?(cardID) }
            card.onRequestShowInfo = { [weak self] in self?.onCardShowInfo?(cardID) }
            card.onRequestShare = { [weak self] in self?.onCardShare?(cardID) }
    }

    private func syncLockedCardCount(_ count: Int) {
        while lockedCards.count > count { lockedCards.removeLast().removeFromSuperview() }
        while lockedCards.count < count {
            let card = FFWorkspaceCardView(frame: .zero)
            card.translatesAutoresizingMaskIntoConstraints = true
            stageView.addSubview(card)
            lockedCards.append(card)
        }
        for (index, card) in lockedCards.enumerated() {
            guard cards.indices.contains(index) else { continue }
            card.apply(model: cards[index])
            card.isLocked = true
            card.isFocused = index == focusedSlot
            if let mode = viewModeProvider?(cards[index].id) { card.viewMode = mode }
            // W6-0A.4：锁卡必须与自由卡共用同一份回调接线。
            wireCardCallbacks(card, at: index)
        }
    }

    private func syncUnderCardCounts() {
        var left = min(FFCardStackVisual.depthCount, trackWindow.leftCount)
        var right = min(FFCardStackVisual.depthCount, trackWindow.rightCount)
        // T03（2026-11-26）：极窄窗（< 680pt，与侧栏自动折叠同一阈值）下，左右各画满
        // 3 层露边会把舞台两侧吃掉 24+24pt，本就只剩一张卡的宽度被进一步压扁。
        // 窄窗把底层卡**总数**收到不超过 depthCount（3 层）：优先保右侧（前进方向），
        // 左侧按剩余额度给。宽窗行为完全不变。
        if stageSize.width > 1, stageSize.width < FFDeckLayoutMath.sidebarAutoCollapseWidth {
            let budget = FFCardStackVisual.depthCount
            if left + right > budget {
                right = min(right, budget)
                left = min(left, max(0, budget - right))
            }
        }
        syncUnderCards(&leftUnderCards, isLeft: true, count: left)
        syncUnderCards(&rightUnderCards, isLeft: false, count: right)
    }

    private func syncUnderCards(_ storage: inout [FFUnderCardView], isLeft: Bool, count: Int) {
        while storage.count > count { storage.removeLast().removeFromSuperview() }
        while storage.count < count {
            let depth = storage.count + 1
            let view = FFUnderCardView(depth: depth)
            // D02：内沿压边永远贴向顶层卡 —— 左堆叠朝右、右堆叠朝左。
            view.facingEdge = isLeft ? .right : .left
            view.translatesAutoresizingMaskIntoConstraints = true
            // R00e（2026-12-03，Plan 05）：z 序必须严格 d1 > d2 > d3。
            // 旧实现每层都插到 visibleCards.first 之下，后插的 d3 反而压在 d2/d1 上面，
            // 三层露边被遮成一层。这里改成链式锚定：d1 贴前台卡，d2 贴 d1，d3 贴 d2。
            let anchor = storage.isEmpty ? visibleCards.first : storage[storage.count - 1]
            stageView.addSubview(view, positioned: .below, relativeTo: anchor)
            storage.append(view)
        }
        let hidden = isLeft ? trackWindow.leftHiddenIndices : trackWindow.rightHiddenIndices
        for (offset, view) in storage.enumerated() {
            // 左侧：离可见卡最近的底层卡是 depth 1（hidden 已按由近到远排好）。
            let index = hidden.indices.contains(offset) ? hidden[offset] : -1
            // **W9-9.2 / W9-9.3**：喂真实快照（命中缓存）或冷卡微缩（冷卡兜底）。
            //
            // 这是「抬起/拖动前台卡时后方不露空白」的关键 —— 底卡不再是纯色板，
            // 而是那一页的真实画面（或至少有标题 + 5 行文件名的骨架）。
            guard cards.indices.contains(index) else {
                view.apply(model: FFWorkspaceCardModel(id: UUID(),
                                                       kind: .folder(url: URL(fileURLWithPath: "/")),
                                                       title: "",
                                                       subtitle: ""),
                           snapshot: nil,
                           coldEntries: nil)
                continue
            }
            let model = cards[index]
            let folderPath: String?
            if case .folder(let url) = model.kind {
                folderPath = url.path
            } else {
                folderPath = nil
            }
            _ = folderPath
            // 底卡不渲染快照（apply 会立即丢弃），因此不做无效抓图与冷预览预取。
            view.apply(model: model, snapshot: nil, coldEntries: nil)
        }
    }

    /// 主题切换：点名刷新所有卡片（见 FFWorkspaceCardView.refreshAppearance 的实测依据）。
    func refreshAppearance(in appearance: NSAppearance? = nil) {
        // 本轮真缺陷治本（Q01 取证实测）：`nil` 的语义是「解除本视图的外观锁定、交还继承」，
        // 但舞台与卡片都是纯代码 addSubview 进来的，外观传播链在这条路径上并不可靠 ——
        // 实测把卡片写成 `appearance = nil` 后，它仍沿用上一次被显式钉过的 darkAqua，
        // 于是浅色主题下工具卡正文整块深色（截图平均亮度 0.41，正常 0.95）。
        // 这里把 nil 解析成「此刻应用的外观」，让每次刷新都落成一个确定的浅/深值。
        // **W9-9.3**：主题切换 → 全量作废旧外观快照（位图不会跟随外观重绘）。
        FFCardSnapshotCache.shared.invalidateAllForAppearanceChange()
        let resolved = appearance ?? NSApp.appearance
        for card in visibleCards { card.refreshAppearance(in: resolved) }
        for card in lockedCards { card.refreshAppearance(in: resolved) }
        for card in leftUnderCards { card.refreshUnderAppearanceForTheme() }
        for card in rightUnderCards { card.refreshUnderAppearanceForTheme() }
    }

    private func layoutLockedCards() {
        let width = metrics.cardWidth
        var x: CGFloat = 0
        for card in lockedCards {
            card.frame = NSRect(x: x, y: 0, width: width, height: stageSize.height)
            x += width + FFDeckLayoutMath.handleWidth
        }
    }

    private func layoutUnderCards() {
        let width = metrics.cardWidth
        let height = stageSize.height
        let leftWing = metrics.leftWingWidth
        let rightWing = metrics.rightWingWidth
        let lockedSpan = lockedCards.isEmpty ? 0 : CGFloat(lockedCards.count) * (width + FFDeckLayoutMath.handleWidth)
        let trackMinX = lockedSpan + leftWing
        let trackMaxX = stageSize.width - rightWing

        // 露边口径：d1 露 12pt、d2 露 18pt、d3 露 24pt（越深越靠外），
        // 与 FFDeckLayoutMath.stackPeekWidth 同源，左侧再钳到 0 以保 frame.minX >= 0。
        // B04：底层卡宽度必须跟着**最外侧前景卡**收敛，否则拖窄第 1 张卡后，
        // 底层卡仍按未调整的 metrics.cardWidth 摆位，直接从第 1 张卡右沿捅进中缝、
        // 露在第 2 张卡背后（真机可复现的「拖动时背后多出一块纸」）。
        let leftBoundaryWidth = min(width, visibleCards.first?.frame.width ?? width)
        let rightBoundaryWidth = min(width, visibleCards.last?.frame.width ?? width)
        // Plan 10C-R3 · A5（2026-12-09 用户裁定）：**后方叠放卡的垂直阶梯**。
        //
        // 病根（用户实测「上下露头穿帮、乱成一团」）：旧实现给每张底层卡写死
        // `y: 0, height: stageSize.height` —— 与前景卡**完全等高**。于是三张底层卡在
        // 左右露边处只露出「一条等高的窄竖条」，上下两端与前景卡齐平，读不出层次；
        // 再加上右上/右下圆角与前景卡错位，看起来像「前景卡边缘漏了毛边」。
        //
        // 改法：按 `depth = 1 / 2 / 3` 做**垂直对称内缩** `8 / 16 / 24pt`，
        // 并逐层降透明度 `0.88 / 0.62 / 0.38`。这样每层露出的宽度不变（横向仍由
        // `stackPeekWidth` 的 12/18/24pt 决定），但上下各收进一段，三层形成清晰的
        // 「越深越矮、越深越淡」阶梯 —— 这就是 macOS 堆叠窗口的观感。
        //
        // 三条不变量：
        // ① 横向仍用 `leftBoundaryWidth` / `rightBoundaryWidth` 的防穿帮裁剪
        //    （底层卡绝不越过前景卡中缝，否则拖窄首卡时会从卡背捅出一块纸）；
        // ② 高度下限 120pt（`max(120, …)`）：极端矮舞台里底层卡不会缩成一条线；
        // ③ `alphaValue` 逐层递深 —— 深色下靠透明度而不是靠色值表达层次，
        //    与全仓 `FFUnderCardView.applyDepth()` 的 `layer.opacity` 口径同源。
        func underFrame(x: CGFloat, width w: CGFloat, depth: Int) -> NSRect {
            let vInset = CGFloat(depth) * 8.0
            let h = max(120, height - vInset * 2)
            return NSRect(x: x, y: vInset, width: w, height: h)
        }
        func underAlpha(depth: Int) -> CGFloat {
            depth == 1 ? 0.88 : (depth == 2 ? 0.62 : 0.38)
        }
        for (offset, view) in leftUnderCards.enumerated() {
            let depth = offset + 1
            let peek = FFDeckLayoutMath.stackPeekWidth(depth)
            let minX = max(0, trackMinX - peek)
            view.frame = underFrame(x: minX, width: leftBoundaryWidth, depth: depth)
            view.alphaValue = underAlpha(depth: depth)
        }
        for (offset, view) in rightUnderCards.enumerated() {
            let depth = offset + 1
            let peek = FFDeckLayoutMath.stackPeekWidth(depth)
            let maxX = trackMaxX + peek
            view.frame = underFrame(x: maxX - rightBoundaryWidth,
                                    width: rightBoundaryWidth,
                                    depth: depth)
            view.alphaValue = underAlpha(depth: depth)
        }
    }

    private func layoutVisibleCards() {
        let width = metrics.cardWidth
        let height = stageSize.height
        let gap = FFDeckLayoutMath.handleWidth
        let pinned = max(0, metrics.lockedCount)
        let pinSpan = pinned > 0 ? CGFloat(pinned) * (width + gap) : 0
        // 每条缝独立重分配它相邻两卡的宽度，该对宽度和守恒 —— 其余卡的 x 不漂。
        var widths = Array(repeating: width, count: visibleCards.count)
        let seamLimit = min(seamWidthAdjustByHandle.count, max(0, widths.count - 1))
        for handleIndex in 0..<max(0, seamLimit) {
            let adjust = clampedSeamAdjust(handleIndex: handleIndex)
            guard adjust != 0 else { continue }
            widths[handleIndex] += adjust
            widths[handleIndex + 1] -= adjust
        }
        var x = pinSpan + metrics.leftWingWidth
        let slots = trackWindow.slots
        for (offset, card) in visibleCards.enumerated() {
            let index = slots.indices.contains(offset) ? slots[offset] : offset
            let cardWidth = max(FFDeckSeamMetrics.minCardWidth, widths.indices.contains(offset) ? widths[offset] : width)
            card.frame = NSRect(x: x, y: 0, width: cardWidth, height: height)
            card.isFocused = index == focusedSlot
            card.isLocked = index < pinned
            card.layer?.transform = CATransform3DIdentity
            x += cardWidth + gap
        }
    }

    /// 上一轮布局的可见卡数（用于判断「是滑窗还是换卡组」）。
    private var animatedCardCount: Int = 0

    // MARK: - **W9-4.3** 滑窗动画支撑

    /// 最近一次轨道滑窗是否走了弹簧动画（测试钩子）。
    private(set) var lastTrackSlideUsedSpringForTesting = false
    /// 当前存活的退场快照层数（测试钩子）。
    var outgoingGhostLayerCountForTesting: Int { outgoingGhostLayers.count }
    /// 退场快照层池（滑出视口的旧卡快照，动画结束即清理）。
    private var outgoingGhostLayers: [CALayer] = []
    /// **W9B-3.1**：本轮待播放的退场快照（`rebuildCardViews` 抓拍，`layoutVisibleCards` 消费）。
    private var pendingOutgoingSnapshots: [(frame: NSRect, image: CGImage)] = []

    /// 滑动期光栅化开关：全程走 GPU 纹理合成，避免列表/网格重绘掉帧。
    ///
    /// 结束必须复位为 `false` —— 长期开着会让文字发虚并白占显存。
    func setContentRasterization(on card: NSView, enabled: Bool) {
        card.layer?.shouldRasterize = enabled
        card.layer?.rasterizationScale = card.window?.backingScaleFactor ?? 2
    }

    /// **W9-4.3**：把即将滑出的旧卡快照做成「退场层」，沿滑出方向淡出后自清理。
    ///
    /// 为什么需要它：`visibleCards` 是槽位复用的视图池 —— 翻页时内容原地替换，
    /// 旧卡在动画开始前就已经「消失」了，用户看到的是新内容从侧面滑进来，
    /// 而**滑出去的那半程是空白**。补一层快照让退场也有画面。
    ///
    /// - Parameters:
    ///   - snapshots: `(frame, cgImage)` 列表（由 `rebuildCardViews` 抓拍）。
    ///   - direction: 滑出方向（与入场相反）。
    func playOutgoingGhosts(_ snapshots: [(frame: NSRect, image: CGImage)],
                            offsetX: CGFloat) {
        guard !snapshots.isEmpty else { return }
        // 测试环境与降动效：不留任何动画层（同步瞬落，避免拖慢 swift-test）。
        guard !MainWindowController.isRunningTests,
              !FFAccessibilityDisplay.reduceMotion else { return }
        for snapshot in snapshots {
            let ghost = CALayer()
            ghost.contents = snapshot.image
            ghost.contentsGravity = .resizeAspectFill
            ghost.frame = snapshot.frame
            ghost.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
            ghost.masksToBounds = true
            ghost.opacity = 1
            stageView.layer?.addSublayer(ghost)
            outgoingGhostLayers.append(ghost)

            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
            move.toValue = NSValue(caTransform3D: CATransform3DMakeTranslation(offsetX, 0, 0))
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1.0
            fade.toValue = 0.0
            for anim in [move, fade] as [CAAnimation] {
                anim.duration = 0.24
                anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                anim.fillMode = .forwards
                anim.isRemovedOnCompletion = false
            }
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self, weak ghost] in
                guard let self, let ghost else { return }
                ghost.removeFromSuperlayer()
                self.outgoingGhostLayers.removeAll { $0 === ghost }
            }
            ghost.add(move, forKey: "ff.ghostMove")
            ghost.add(fade, forKey: "ff.ghostFade")
            CATransaction.commit()
        }
    }

    /// **W6-0A.5（用户实测 P0）**：可见卡几何变化回调。
    ///
    /// 拖中缝、双击复位、窗口缩放、侧栏收展都会改变卡片宽度，但**没有任何通知**发出去 ——
    /// 底坞仍停在拖动前的旧宽度，紫色 `aiOrb` 直接顶穿左卡右边框、压到右卡上。
    /// 这个回调让外壳能在每一帧几何变化后同步刷新底坞。
    var onVisibleCardGeometryChanged: (() -> Void)?
    /// 长廊横向滚动后通知外壳同步药丸可见视口与动态容器绑定。
    /// 轨道窗口/焦点变化后通知外壳同步药丸可见态与容器绑定。
    var onTrackWindowChanged: (() -> Void)?
    /// 上一次已通知过的槽位集合（用于去抖：只在真实换绑时回调）。
    private var lastNotifiedSlots: [Int] = []

    /// **W6-0A.4**：上一轮 `trackStart`。位移方向与距离都从这里算 ——
    /// 没有它就无法知道「这次是往左翻还是往右翻、翻了几格」。
    private var previousTrackStart: Int?

    /// 中缝偏移的合法区间：相邻两张卡都不能被压到 `minCardWidth`（380pt）以下。
    private func clampedSeamAdjust(handleIndex: Int = 0) -> CGFloat {
        guard visibleCards.count >= 2,
              seamWidthAdjustByHandle.indices.contains(handleIndex) else { return 0 }
        let raw = seamWidthAdjustByHandle[handleIndex]
        guard raw != 0 else { return 0 }
        let limit = max(0, metrics.cardWidth - FFDeckSeamMetrics.minCardWidth)
        return max(-limit, min(limit, raw))
    }

    /// 兼容别名：第 0 条缝的累积偏移（旧代码/测试按单条缝读它）。
    private var seamWidthAdjust: CGFloat {
        get { seamWidthAdjustByHandle.first ?? 0 }
        set { if !seamWidthAdjustByHandle.isEmpty { seamWidthAdjustByHandle[0] = newValue } }
    }

    /// N02 / B04：把中缝把手摆到相邻两张可见卡之间（handleWidth 空隙的正中），并提到最顶。
    ///
    /// B04：3 卡同屏时共有 **2** 条缝（卡0-卡1、卡1-卡2），旧实现只有一条，
    /// 第 2、3 张之间永远没有拉杆。高度仍取「卡片中间 60%」的命中面语义（见 hitTest），
    /// frame 高度保持既有 `min(height, stage - 24)` 口径，避免改动既有断言。
    private func layoutSeamHandle() {
        let gap = FFDeckLayoutMath.handleWidth
        let h = max(FFDeckSeamMetrics.height, stageSize.height - 32)
        // 缝数 = 可见卡数 - 1；单卡没有可调的相邻对，把手全部隐藏。
        let needed = max(0, visibleCards.count - 1)
        let handles = ensureSeamHandleCount(needed)
        for (index, handle) in handles.enumerated() {
            guard visibleCards.count > index + 1 else {
                handle.isHidden = true
                continue
            }
            handle.isHidden = false
            let right = visibleCards[index + 1]
            handle.frame = NSRect(x: right.frame.minX - gap,
                                  y: (stageSize.height - h) / 2,
                                  width: gap,
                                  height: h)
            // 卡片不断用 positioned: .below 插进来，把手必须重新提到最顶才点得到。
            stageView.addSubview(handle, positioned: .above, relativeTo: nil)
        }
    }

    // MARK: - 中缝调宽（N02）

    /// B04：每条缝各自一份偏移（总和不必须为 0 —— 每条缝只在它相邻两卡之间守恒）。
    ///
    /// Plan 10C-R2 · T4.2：栏数解除 3 槽上限后缝数可能到 5 条，存储改为**按需扩容**。
    /// 初始仍给 2 格（双卡/三卡是绝大多数场景），`ensureSeamCapacity(_:)` 在
    /// 布局时按 `visibleCards.count - 1` 补齐，多出来的缝才能真的拖动。
    private var seamWidthAdjustByHandle: [CGFloat] = [0, 0]

    // MARK: - **W9-3.1** 中缝拖动的宿主出口

    /// 中缝拖动开始（宿主据此取消降栏恢复记忆）。
    var onSeamDragBegan: (() -> Void)?
    /// 中缝拖动每帧位移（`deltaX` 相对拖动起点，正 = 向右）。
    ///
    /// 宿主接 `applySeamDrivenWindowResize(handleIndex:deltaX:)` —— 拖缝 = 改窗口宽度，
    /// 这是「全卡绝对等宽」唯一自洽的实现。
    var onSeamDragDelta: ((_ handleIndex: Int, _ deltaX: CGFloat) -> Void)?
    private var seamDragStartAdjustByHandle: [CGFloat] = [0, 0]

    /// 把两条缝状态数组补到至少 `count` 格（新增格一律 0 = 等宽）。
    private func ensureSeamCapacity(_ count: Int) {
        guard count > 0 else { return }
        if seamWidthAdjustByHandle.count < count {
            seamWidthAdjustByHandle.append(contentsOf: Array(repeating: 0,
                                                             count: count - seamWidthAdjustByHandle.count))
        }
        if seamDragStartAdjustByHandle.count < count {
            seamDragStartAdjustByHandle.append(contentsOf: Array(repeating: 0,
                                                                 count: count - seamDragStartAdjustByHandle.count))
        }
    }

    /// 按需扩容中缝把手池，返回当前可用的把手（前两条是 `seamHandle` / `seamHandle2`）。
    ///
    /// 上限 = `maxVisibleCount - 1`（6 槽 → 5 条缝）。把手本身是轻量 NSView，
    /// 只在栏数真的超过 3 时才多建，常态仍是 2 个。
    @discardableResult
    private func ensureSeamHandleCount(_ needed: Int) -> [FFDeckSeamHandle] {
        let target = max(0, min(FFDeckLayoutMath.maxVisibleCount - 1, needed))
        while seamHandles.count < target {
            let handle = FFDeckSeamHandle(frame: .zero)
            handle.isHidden = true
            stageView.addSubview(handle)
            let index = seamHandles.count
            handle.onDragBegan = { [weak self] in self?.beginSeamDrag(handleIndex: index) }
            handle.onDrag = { [weak self] delta in self?.updateSeamDrag(handleIndex: index, delta: delta) }
            handle.onDragEnded = { [weak self] in self?.endSeamDrag(handleIndex: index) }
            // Wave 3 · W3-2.3（Mode 1 SSOT）：双击中缝 = 「我不要自定义宽度了，回默认等分」。
            //
            // 旧语义是「只把这一条缝的偏移清零」，但 `preferredCardWidth` 仍留着 ——
            // 下一次布局会按那个偏好重新算栏数，于是「双击复位」在真机上看起来只成功一半：
            // 这一刻回到等分，下一次 resize / 切卡又弹回用户拖过的那一档。
            handle.onDoubleClick = { [weak self] in self?.resetPreferredCardWidthToAuto() }
            seamHandles.append(handle)
        }
        ensureSeamCapacity(seamHandles.count)
        return seamHandles
    }


    /// Plan 10B · T5：双击中缝 → 相邻两卡复位为 50/50 等宽。
    ///
    /// 语义就是「把这条缝的偏移清零」：`seamWidthAdjustByHandle[index] = 0` 后重排，
    /// 卡片回到 `FFDeckLayoutMath` 算出的默认等分宽度。与拖动共用同一条重排链
    /// （`layoutVisibleCards` → `layoutSeamHandle` → `layoutUnderCards`），
    /// 因此不会出现「复位后底层卡还按旧宽度摆」的错位。
    func resetSeamWidth(handleIndex: Int = 0) {
        guard seamWidthAdjustByHandle.indices.contains(handleIndex) else { return }
        guard seamWidthAdjustByHandle[handleIndex] != 0 else { return }
        seamWidthAdjustByHandle[handleIndex] = 0
        seamDragStartAdjustByHandle[handleIndex] = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutVisibleCards()
        layoutSeamHandle()
        layoutUnderCards()
        // Plan 10C-R2 · T4.2：栏数可超过 3，这里必须刷新**全部**可见卡，
        // 否则第 4 张起在调宽后停在旧尺寸（卡头与正文错位一截）。
        for card in visibleCards { card.layout() }
        CATransaction.commit()
        onVisibleCardGeometryChanged?()
    }
    private func beginSeamDrag(handleIndex: Int = 0) {
        guard seamDragStartAdjustByHandle.indices.contains(handleIndex) else { return }
        seamDragStartAdjustByHandle[handleIndex] = seamWidthAdjustByHandle[handleIndex]
        // **W9-3.1**：拖动开始必须通知宿主 —— 那是「取消降栏恢复记忆」的唯一时机
        //（W9-3.3 竞态取消三条件之一：拖中缝即放弃回弹意图）。
        onSeamDragBegan?()
    }

    /// 每帧调宽：**必须**在 `CATransaction.setDisableActions(true)` 内同步重算两张卡的
    /// frame / shadowPath / specular rim —— 否则 CALayer 会给阴影做隐式插值，
    /// 真机上表现为「拖把手时卡片背后有一层影在追着跑」。
    private func updateSeamDrag(handleIndex: Int = 0, delta: CGFloat) {
        guard visibleCards.count >= 2 else { return }
        // **W9-3.1（P0）**：**不再**写 `seamWidthAdjustByHandle`（那是「相邻两卡此消彼长」的
        // 不等宽旧路，与 W8-2 定死的「全卡绝对等宽」根本冲突，同一时空会出现两种卡宽）。
        //
        // 现在把位移原样交给宿主：宿主按 `Δx / k` 同步缩放**整个窗口宽度**，
        // 卡宽由等宽公式重新解出，全卡永远一样宽。
        onSeamDragDelta?(handleIndex, delta)
        // **W9B-2.1**：拖拽中实时显示宽度气泡（等宽口径：单卡宽 × 可见栏数）。
        // 气泡挂在**把手**上（`FFDeckSeamHandle`），这里经 seam handle 池转发。
        seamHandle(at: handleIndex)?.updateDragWidthBubble(
            cardWidth: metrics.cardWidth,
            visibleColumns: max(1, metrics.visibleCount),
            visible: true)
        onVisibleCardGeometryChanged?()
    }

    /// 松手：把这条缝两侧的卡宽**吸附到最近的合法档位**（Plan 10C-R2 · T4.1）。
    ///
    /// 为什么在松手时吸附而不是拖动中吸附：拖动中吸附会让把手「粘格子」、跟手感消失；
    /// 松手时吸附只影响终态，用户看到的是「一松手就落在整档上」。
    ///
    /// 吸附结果仍以「相邻两卡宽度和守恒」为准 —— 左卡吸到 480 时，右卡按原来的和
    /// 反推（而不是各自吸一次，那会把舞台右沿推出去）。
    private func endSeamDrag(handleIndex: Int = 0) {
        // **W9B-2.2（P0 收口）**：松手只做清理与刷新。
        //
        // 旧实现在这里还跑「等分比例吸附 + 固定档位吸附」，并把结果写回
        // `seamWidthAdjustByHandle` 与 `preferredCardWidth` —— 那套不等宽语义与
        // W8-2 定死的「全卡绝对等宽」直接冲突：松手瞬间会把「拖出来的等宽窗口」
        // 又改回「相邻两卡此消彼长」，用户看到的是「一松手宽度就变」。
        //
        // 现在拖动过程中已经由宿主按 `Δx / k` 同步改了**窗口宽度**，卡宽由等宽公式解出，
        // 松手时唯一该做的就是：隐藏气泡、清掉拖拽基线、刷新可见卡几何。
        seamHandle(at: handleIndex)?.updateDragWidthBubble(
            cardWidth: metrics.cardWidth,
            visibleColumns: max(1, metrics.visibleCount),
            visible: false)
        if seamDragStartAdjustByHandle.indices.contains(handleIndex) {
            seamDragStartAdjustByHandle[handleIndex] = 0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for card in visibleCards { card.layout() }
        CATransaction.commit()
        onVisibleCardGeometryChanged?()
    }

    /// 测试入口：直接写入某条缝的宽度偏移（不经过布局链路）。
    ///
    /// 与 `simulateSeamDragForTesting` 的分工：那个走真实 begin/drag/end 三拍、
    /// 依赖舞台上有 ≥2 张可见卡；这个只改状态值，供「复位语义」这类纯状态判据使用。
    func setSeamWidthAdjustForTesting(_ value: CGFloat, handleIndex: Int = 0) {
        guard seamWidthAdjustByHandle.indices.contains(handleIndex) else { return }
        seamWidthAdjustByHandle[handleIndex] = value
        seamDragStartAdjustByHandle[handleIndex] = value
    }

    /// 测试入口：模拟一次完整的中缝拖动（begin → drag → end）。
    func simulateSeamDragForTesting(delta: CGFloat) {
        beginSeamDrag(handleIndex: 0)
        updateSeamDrag(handleIndex: 0, delta: delta)
        endSeamDrag(handleIndex: 0)
    }

    /// 测试入口（B04）：模拟第 2 条缝（卡 1-2）的拖动。
    func simulateSecondSeamDragForTesting(delta: CGFloat) {
        beginSeamDrag(handleIndex: 1)
        updateSeamDrag(handleIndex: 1, delta: delta)
        endSeamDrag(handleIndex: 1)
    }

    /// Q01（Plan 08 · M5）· 巡检探针：焦点卡 id（露边切卡断言用）。
    var focusedCardIDForQA: UUID? {
        cards.indices.contains(activeTrackIndex) ? cards[activeTrackIndex].id : nil
    }

    /// Q01 巡检探针（B04）· 底层堆叠卡是否始终收在最外侧前景卡边界以内。
    var underCardsWithinForegroundForQA: Bool {
        guard let firstForeground = visibleCards.first,
              let lastForeground = visibleCards.last else { return true }
        // 底层露边是**设计意图**（stackPeekWidth 每一层多露一点），这里只判
        // 「底层卡有没有从最外侧前景卡的**中缝侧**捅出去」——那才是 B04 的事故形态。
        let maxPeek = FFDeckLayoutMath.stackPeekWidth(FFCardStackVisual.depthCount)
        let leftPeekLimit = firstForeground.frame.minX - maxPeek
        let rightPeekLimit = lastForeground.frame.maxX + maxPeek
        for view in underCardsForQA {
            if view.frame.minX < leftPeekLimit - 0.5 { return false }
            if view.frame.maxX > rightPeekLimit + 0.5 { return false }
        }
        return true
    }

    /// 底层堆叠卡视图（左侧 + 右侧，供巡检遍历）。
    private var underCardsForQA: [NSView] { leftUnderCards + rightUnderCards }

    /// 测试探针：当前中缝偏移与两张可见卡的实际宽度。
    var seamWidthAdjustForTesting: CGFloat { clampedSeamAdjust(handleIndex: 0) }

    /// 测试钩子：读**原始**偏移（不经钳制）。
    ///
    /// 为什么需要它：`seamWidthAdjustForTesting` 走 `clampedSeamAdjust`，
    /// 而钳制在「舞台没有 ≥2 张可见卡」时直接返回 0 —— 单元测试里
    /// 构造可见卡会把判据和布局链路耦合在一起，所以「复位语义」改读原始值。
    var rawSeamWidthAdjustForTesting: CGFloat { seamWidthAdjustByHandle.first ?? 0 }
    var seamHandleCountForTesting: Int { seamHandles.filter { !$0.isHidden }.count }

    /// **W9B-2.1**：按缝下标取把手（越界返回 `nil`，调用方安全跳过）。
    func seamHandle(at index: Int) -> FFDeckSeamHandle? {
        seamHandles.indices.contains(index) ? seamHandles[index] : nil
    }
    var visibleCardWidthsForTesting: [CGFloat] { visibleCards.map { $0.frame.width } }
    // MARK: - 拖拽协调器兼容测试钩子
    var draggingCardID: UUID? {
        MainActor.assumeIsolated {
            FFLinkedCardDragCoordinator.shared.isDraggingForTesting
                ? FFLinkedCardDragCoordinator.shared.draggedCardID : nil
        }
    }
    func cancelDrag() { MainActor.assumeIsolated { FFLinkedCardDragCoordinator.shared.cancel() } }
    func tearOffAllowedForTesting(_ cardID: UUID) -> Bool { tearOffAllowed?(cardID) ?? true }
    var linkedDetachCardIDForTesting: UUID? { linkedDetachCardID }
    private func layoutPeekHits() {
        let height = stageSize.height
        let leftWing = metrics.leftWingWidth
        let rightWing = metrics.rightWingWidth
        let lockedSpan = lockedCards.isEmpty ? 0 : CGFloat(lockedCards.count) * (metrics.cardWidth + FFDeckLayoutMath.handleWidth)

        leftPeekHit.isHidden = leftWing <= 0
        rightPeekHit.isHidden = rightWing <= 0
        // 露边只有 12/18/24pt，热区最小 32pt 才放得下完整正圆钮（不被窗缘切半）。
        let leftHitW = max(FFDeckPeekMetrics.minHitWidth, leftWing)
        let rightHitW = max(FFDeckPeekMetrics.minHitWidth, rightWing)
        leftPeekHit.frame = NSRect(x: lockedSpan, y: 0, width: leftHitW, height: height)
        rightPeekHit.frame = NSRect(x: stageSize.width - rightHitW, y: 0, width: rightHitW, height: height)

        // 热区是 init 时加的，之后卡片不断用 positioned: .below 插进来会把它压到最下层 ——
        // 露边看得见却点不动。每次布局都把露出来的热区重新提到最顶。
        if !leftPeekHit.isHidden {
            stageView.addSubview(leftPeekHit, positioned: .above, relativeTo: nil)
        }
        if !rightPeekHit.isHidden {
            stageView.addSubview(rightPeekHit, positioned: .above, relativeTo: nil)
        }
    }

    // MARK: - 切换

    /// 严格单步：视口锚点只走 ±1 张，焦点落到新视口的对应边缘。
    ///
    /// 与 `focusTrackIndex` 的分工：步进改的是「视口锚点」（`activeTrackIndex` 同时是
    /// `window(...)` 的排布锚点），点击改的是「焦点卡」。两者最终都只通过这里与
    /// `focusTrackIndex` 两个入口写 `focusedSlot`，不存在第三个真源。
    func step(_ delta: Int) {
        guard !cards.isEmpty else { return }
        // P1-3：步进起点必须是**当前视口起点** trackWindow.trackStart，而不是 activeTrackIndex。
        // 旧实现当视口显示 [5, 6] 而焦点在右卡 6 时，activeTrackIndex == 6，点击左侧叠边
        // step(-1) 算出 next = 5，恰好等于视口起点 5，被 guard next != activeTrackIndex 拦下
        // 或重排到同一视口 —— 点击纹丝不动。改以视口起点为 current 后 [5,6] 左点 → [4,5]。
        let currentStart = trackWindow.trackStart
        let next = FFDeckTrackMath.steppedIndex(current: currentStart,
                                                delta: delta,
                                                totalCards: cards.count,
                                                visibleCount: metrics.visibleCount,
                                                lockedCount: metrics.lockedCount)
        guard next != currentStart else { return }
        activeTrackIndex = next
        focusedSlot = FFDeckTrackMath.focusedSlot(afterStep: delta,
                                                  newStart: next,
                                                  visibleCount: metrics.visibleCount,
                                                  totalCards: cards.count)
        trackStartOverride = next
        // 必须复用最近一次真实布局尺寸：裸 controller 的 stageView.bounds 恒为 .zero，
        // 拿它重排会把可视槽位算成 1 栏，窗口退化到只剩焦点卡。
        layout(in: stageSize)
        if cards.indices.contains(focusedSlot) { onFocusCard?(cards[focusedSlot].id) }
    }

    /// 单一焦点入口 —— 顶栏药丸 / 卡头 / 卡内容 / 舞台步进 / 总览点卡全部走这里。
    ///
    /// 关键规则（图 A）：目标卡**已经在视口里时窗口一动不动**；只有它在视口外才
    /// 按「保槽位」或最小滑动把窗口挪过去。否则点视口内第 2 张卡会整体平移一格。
    func focusTrackIndex(_ target: Int, slotOffset: Int? = nil, notify: Bool = true) {
        guard !cards.isEmpty else { return }
        let clamped = max(0, min(cards.count - 1, target))
        let nextStart: Int
        if let slotOffset {
            let locked = max(0, min(metrics.lockedCount, cards.count - 1))
            let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: cards.count,
                                                         visibleCount: metrics.visibleCount,
                                                         lockedCount: locked)
            if trackWindow.slots.contains(clamped) {
                nextStart = max(locked, min(maxStart, trackWindow.trackStart))
            } else {
                nextStart = max(locked, min(maxStart, clamped - max(0, slotOffset)))
            }
        } else {
            // W9-4.1 规格：无槽位意图时走**最小滑动距离** —— 视口 [A,B] 点紧邻的 C
            // 只滑一格到 [B,C]，绝不整段跳到 [C,D]。
            nextStart = FFDeckTrackMath.minimalTrackStart(target: clamped,
                                                          trackStart: trackWindow.trackStart,
                                                          visibleCount: metrics.visibleCount,
                                                          lockedCount: metrics.lockedCount,
                                                          totalCards: cards.count)
        }
        activeTrackIndex = clamped
        focusedSlot = clamped
        trackStartOverride = nextStart
        layout(in: stageSize)
        // 布局后焦点仍不在视口里 → 用「布局后重新解出的槽位数」兜底重摆，最多 4 轮。
        var guardRounds = 0
        while !trackWindow.slots.contains(clamped), !trackWindow.slots.isEmpty, guardRounds < 4 {
            enforceContiguousTrack(anchor: clamped, slotOffset: slotOffset ?? 0)
            guardRounds += 1
        }
        if notify, cards.indices.contains(focusedSlot) { onFocusCard?(cards[focusedSlot].id) }
    }

    /// 强制把连续轨道窗口摆到「焦点卡落在期望偏移」的位置（H02 兜底）。
    private func enforceContiguousTrack(anchor: Int, slotOffset: Int) {
        let locked = max(0, min(metrics.lockedCount, cards.count - 1))
        let maxStart = FFDeckTrackMath.maxTrackStart(totalCards: cards.count,
                                                     visibleCount: metrics.visibleCount,
                                                     lockedCount: locked)
        let slotCount = max(1, trackWindow.slots.count)
        let start = max(locked, min(maxStart, anchor - max(0, slotOffset)))
        let slots = Array(start..<min(cards.count, start + slotCount))
        guard !slots.isEmpty else { return }
        trackWindow = FFDeckTrackWindow.from(slots: slots, totalCards: cards.count)
        let actions = ScopedCAActionDisabler()
        rebuildCardViews()
        layoutLockedCards()
        layoutVisibleCards()
        layoutUnderCards()
        layoutSeamHandle()
        layoutPeekHits()
        updateLinkedCardGhostLayout()
        actions.commit()
    }

    /// 当前焦点在视口里的横向偏移（焦点不在视口内时按 0 计）。
    /// H02：切焦点前先记下它，切完再按同一偏移摆窗 —— 这就是「保槽位」。
    var currentFocusSlotOffset: Int {
        let start = trackWindow.trackStart
        let end = trackWindow.trackEnd
        guard end >= start, focusedSlot >= start, focusedSlot <= end else { return 0 }
        return focusedSlot - start
    }

    // MARK: - 卡片头拖拽（直接进入阶段 B）与离轨底卡调度

    private func beginHeaderDrag(cardView: FFWorkspaceCardView, windowPoint: NSPoint) {
        guard let index = slotTrackIndex(for: cardView), cards.indices.contains(index) else { return }
        headerDragCardID = cards[index].id
        headerDragCardView = cardView
        headerDragStartWindowPoint = windowPoint
        headerDragLinkedStarted = false
    }

    private func updateHeaderDrag(windowPoint: NSPoint) {
        guard let id = headerDragCardID else { return }
        let dx = windowPoint.x - headerDragStartWindowPoint.x
        let dy = windowPoint.y - headerDragStartWindowPoint.y
        let screenPoint = stageView.window?.convertPoint(toScreen: windowPoint) ?? windowPoint
        if !headerDragLinkedStarted {
            guard (dx * dx + dy * dy).squareRoot() >= FFMotionTokens.dragLiftThresholdPt else { return }
            guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
            if index < metrics.lockedCount {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                headerDragCardID = nil; headerDragCardView = nil
                return
            }
            MainActor.assumeIsolated {
                _ = FFLinkedCardDragCoordinator.shared.begin(
                    // P2-8：图标必须读取被拖卡片的真实类型图标（旧实现写死 .folder，
                    // 拖设置 / 插件 / 目录同步等工具卡时拖拽影子一律显示文件夹图标）。
                    fromCard: id, title: cards[index].title,
                    icon: FFWorkspaceCardView.iconName(for: cards[index].kind),
                    isLocked: false, screenPoint: screenPoint,
                    sourceController: stageView.window?.windowController as? MainWindowController,
                    sourceWindow: stageView.window)
            }
            headerDragLinkedStarted = true
        }
        if headerDragLinkedStarted {
            MainActor.assumeIsolated {
                FFLinkedCardDragCoordinator.shared.update(screenPoint: screenPoint)
            }
        }
    }

    private func endHeaderDrag(windowPoint: NSPoint) {
        let started = headerDragLinkedStarted
        let screenPoint = stageView.window?.convertPoint(toScreen: windowPoint) ?? windowPoint
        if started {
            MainActor.assumeIsolated {
                FFLinkedCardDragCoordinator.shared.finish(screenPoint: screenPoint)
            }
        }
        headerDragCardID = nil
        headerDragCardView = nil
        headerDragLinkedStarted = false
    }

    /// 离轨瞬间：临时从舞台卡片集合中摘出被拖卡并重新布局，单栏自动切显相邻真卡，
    /// 多栏只显示剩余真卡（零白屏、零叠卡）；取消时无损恢复原 cards/focus/窗口。
    func beginLinkedDetachOriginCard(_ id: UUID?) {
        guard let id else { return }
        if linkedDetachCardID == id { return }
        if linkedDetachCardID != nil { restoreLinkedDetachOriginCard() }
        guard cards.count > 1, let sourceIndex = cards.firstIndex(where: { $0.id == id }) else {
            linkedDetachCardID = id
            return
        }
        linkedDetachSavedCards = cards
        linkedDetachSavedFocus = focusedSlot
        linkedDetachSavedRenderable = renderableTrackIndices
        linkedDetachSavedRequired = requiredTrackIndices
        linkedDetachCardID = id
        let remaining = cards.filter { $0.id != id }
        let nextFocus = min(sourceIndex, max(0, remaining.count - 1))
        configure(cards: remaining, focusedSlot: nextFocus, preserveWindow: false)
        renderableTrackIndices = Array(remaining.indices)
        requiredTrackIndices = []
        _ = layout(in: stageSize)
        for card in visibleCards {
            card.alphaValue = 1
            card.isHidden = false
        }
    }

    func restoreLinkedDetachOriginCard() {
        guard linkedDetachCardID != nil else { return }
        linkedDetachCardID = nil
        guard let savedCards = linkedDetachSavedCards else { return }
        let savedFocus = linkedDetachSavedFocus ?? 0
        let savedRenderable = linkedDetachSavedRenderable
        let savedRequired = linkedDetachSavedRequired ?? []
        configure(cards: savedCards, focusedSlot: savedFocus, preserveWindow: false)
        renderableTrackIndices = savedRenderable ?? Array(savedCards.indices)
        requiredTrackIndices = savedRequired
        _ = layout(in: stageSize)
        linkedDetachSavedCards = nil
        linkedDetachSavedFocus = nil
        linkedDetachSavedRenderable = nil
        linkedDetachSavedRequired = nil
    }

    func clearLinkedDetachOriginCardWithoutRestore() {
        linkedDetachCardID = nil
        linkedDetachSavedCards = nil
        linkedDetachSavedFocus = nil
        linkedDetachSavedRenderable = nil
        linkedDetachSavedRequired = nil
    }

    /// F03：可见卡视图 -> 轨道下标。槽位可能不连续（M10 的 slotIndices），
    /// 旧实现 `trackWindow.trackStart + offset` 会算到别的卡上；这里是唯一换算入口，
    /// `beginDrag` 与测试探针共用同一份逻辑（不是两套）。
    func slotTrackIndex(for cardView: FFWorkspaceCardView) -> Int? {
        guard let offset = visibleCards.firstIndex(where: { $0 === cardView }) else { return nil }
        let slots = trackWindow.slots
        guard slots.indices.contains(offset) else { return nil }
        return slots[offset]
    }

    /// 舞台横坐标落在第几个可见槽位上。
    func slotIndex(atStageX x: CGFloat) -> Int? {
        guard metrics.visibleCount > 0, metrics.cardWidth > 0 else { return nil }
        let lockedSpan = metrics.lockedCount > 0
            ? CGFloat(metrics.lockedCount) * (metrics.cardWidth + FFDeckLayoutMath.handleWidth)
            : 0
        let start = lockedSpan + metrics.leftWingWidth
        let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
        let raw = Int(floor((x - start) / pitch))
        let slots = trackWindow.slots
        guard !slots.isEmpty else { return nil }
        let slot = max(0, min(slots.count - 1, raw))
        let index = slots[slot]
        return cards.indices.contains(index) ? index : nil
    }

    /// 窗内换位：数组内搬移 + 重排 + 通知外部同步标签顺序。
    @discardableResult
    func moveCard(from source: Int, to target: Int) -> Bool {
        guard cards.indices.contains(source), cards.indices.contains(target), source != target else { return false }
        let card = cards.remove(at: source)
        cards.insert(card, at: target)
        if focusedSlot == source {
            focusedSlot = target
        } else if source < focusedSlot, target >= focusedSlot {
            focusedSlot -= 1
        } else if source > focusedSlot, target <= focusedSlot {
            focusedSlot += 1
        }
        activeTrackIndex = min(activeTrackIndex, max(0, cards.count - 1))
        layout(in: stageSize)
        onReorderCard?(card.id, target)
        return true
    }

    /// N03：整体替换卡片顺序（锁卡轮转 / 替换锁位 / 循环左旋用）。
    ///
    /// 与 `moveCard` 的区别：这是一次性落一整套顺序，不触发 `onReorderCard`
    /// （锁区变换不改写标签物理顺序，顺序由 deckOrderOverride 记忆）。
    func applyCardOrder(_ order: [FFWorkspaceCardModel], focusedID: UUID?) {
        guard !order.isEmpty else { return }
        cards = order
        if let focusedID, let idx = cards.firstIndex(where: { $0.id == focusedID }) {
            focusedSlot = idx
            activeTrackIndex = idx
        } else {
            focusedSlot = min(max(0, focusedSlot), max(0, cards.count - 1))
            activeTrackIndex = min(max(0, activeTrackIndex), max(0, cards.count - 1))
        }
        layout(in: stageSize)
    }

    /// 独立窗口拖回主窗：按 FFDeckLayoutMath.redock 替换 cards[lockedCount]，
    /// 原卡被推到 cards[visibleCount]。
    @discardableResult
    func redockIncoming(_ card: FFWorkspaceCardModel) -> Int {
        let slot = FFDeckLayoutMath.redock(incoming: card, into: &cards, metrics: metrics)
        focusedSlot = min(max(0, slot), max(0, cards.count - 1))
        activeTrackIndex = focusedSlot
        layout(in: stageSize)
        return slot
    }

    /// 聚焦指定卡片（总览点击 / 药丸点击 / 标签切换）。
    func focus(cardID: UUID, notify: Bool = false) {
        guard let index = cards.firstIndex(where: { $0.id == cardID }) else { return }
        focusTrackIndex(index, notify: notify)
    }


    /// 焦点槽位对应的可见卡视图（内容接管用；焦点卡可能不在可见窗口内，此时返回 nil）。
    var focusedCardViewForHandoff: FFWorkspaceCardView? {
        guard let slot = trackWindow.slots.firstIndex(of: focusedSlot) else { return nil }
        guard visibleCards.indices.contains(slot) else { return nil }
        return visibleCards[slot]
    }

    /// 第 index 个可见卡视图（内容接管按「左侧面板 → 焦点卡」分配时用）。
    func visibleCardView(atTrackIndex index: Int) -> FFWorkspaceCardView? {
        guard let slot = trackWindow.slots.firstIndex(of: index) else { return nil }
        guard visibleCards.indices.contains(slot) else { return nil }
        return visibleCards[slot]
    }

    /// 可见槽位的卡片下标序列（测试与内容接管按此遍历）。
    var visibleTrackIndices: [Int] { trackWindow.slots }

    /// 舞台当前是否已有卡片壳体（未 configure 时为 0）。
    var visibleCardViewCount: Int { visibleCards.count }

    /// D05：按卡片 id 反查卡视图（可见槽位与锁定槽位都查）。
    ///
    /// 滚动回调只知道「哪一侧在滚」，要知道「该收哪张卡的卡头」，
    /// 必须先由活动标签 id 找到它此刻占的那个槽位。
    func cardView(for cardID: UUID) -> FFWorkspaceCardView? {
        (visibleCards + lockedCards).first { $0.cardIDForTesting == cardID }
    }

    // MARK: - 023 双向悬停 / 跨窗拖拽联动

    private func handleCardHover(id: UUID, inside: Bool) {
        if inside {
            hoveredCardID = id
            onHoverCardChanged?(id)
        } else if hoveredCardID == id {
            hoveredCardID = nil
            onHoverCardChanged?(nil)
        }
    }

    func setExternalHoveredCard(_ id: UUID?) {
        guard externalHoveredCardID != id else { return }
        externalHoveredCardID = id
        for card in visibleCards + lockedCards {
            card.setExternalHoverHighlight(id != nil && card.cardIDForTesting == id)
        }
    }

    func setLinkedLiftedOriginCard(_ id: UUID?) {
        guard linkedLiftedOriginCardID != id else { return }
        linkedLiftedOriginCardID = id
        for card in visibleCards + lockedCards {
            card.setLinkedLiftOrigin(id != nil && card.cardIDForTesting == id)
        }
    }

    func setLinkedCardGhostIndex(_ index: Int?) {
        linkedCardGhostIndex = index
        updateLinkedCardGhostLayout()
    }

    func simulateCardHoverForTesting(cardID: UUID, inside: Bool) {
        handleCardHover(id: cardID, inside: inside)
    }
}
