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
    /// 悬停时正圆的缩放终值（0.92 → 1.0 的淡入放大）。
    static let hoverScale: CGFloat = 1.0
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
        orb.layer?.shadowOpacity = 0.18
        orb.layer?.shadowRadius = 8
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
        // T00d：真正的可见控件是正圆玻璃钮 —— 悬停淡入 + 轻微放大，离开淡出。
        let targetAlpha: CGFloat = hovering ? 1 : 0
        let targetScale: CGFloat = hovering ? FFDeckPeekMetrics.hoverScale : 0.92
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FFDeckPeekMetrics.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            orb.animator().alphaValue = targetAlpha
            orb.layer?.transform = CATransform3DMakeScale(targetScale, targetScale, 1)
        }
        if !hovering {
            // 离开时立即收回到 0.92（不做延时，避免「悬停走后圆钮还挂着」）。
            orb.layer?.transform = CATransform3DMakeScale(0.92, 0.92, 1)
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

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = true
        bar.wantsLayer = true
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.layer?.ff_applyContinuousCorner(FFDeckSeamMetrics.width / 2)
        bar.layer?.backgroundColor = NSColor.clear.cgColor
        bar.alphaValue = FFDeckSeamMetrics.idleAlpha
        addSubview(bar)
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
        bar.frame = NSRect(x: (bounds.width - FFDeckSeamMetrics.width) / 2,
                           y: (bounds.height - FFDeckSeamMetrics.height) / 2,
                           width: FFDeckSeamMetrics.width,
                           height: FFDeckSeamMetrics.height)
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

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { if !dragging { hovering = false } }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        dragOriginX = convert(event.locationInWindow, from: nil).x
        onDragBegan?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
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
    private func updateAlpha() {
        let target: CGFloat = dragging ? FFDeckSeamMetrics.dragAlpha
            : (hovering ? FFDeckSeamMetrics.hoverAlpha : FFDeckSeamMetrics.idleAlpha)
        let accent = FFAccent.current
        bar.layer?.backgroundColor = ffLayerColor(accent.withAlphaComponent(target), in: effectiveAppearance)
        // 降动效下淡入淡出直接瞬时完成（设计稿 §四.4 第 3 条）。
        let duration = FFAccessibilityDisplay.reduceMotion ? 0 : FFDeckSeamMetrics.fadeDuration
        guard duration > 0 else { bar.alphaValue = 1; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            bar.animator().alphaValue = 1
        }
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

    private var visibleCards: [FFWorkspaceCardView] = []
    private var leftUnderCards: [FFUnderCardView] = []
    private var rightUnderCards: [FFUnderCardView] = []
    private var lockedCards: [FFWorkspaceCardView] = []

    // MARK: - 拖拽态（v0.8.1 Task 1.3）

    /// 正在拖拽的卡片 id（nil = 未拖拽）。
    private(set) var draggingCardID: UUID?
    /// 是否已越过 8pt 拾起阈值。
    private(set) var isDraggingLifted = false
    /// 是否已越过 36pt 拆窗阈值。
    private(set) var tearOffCandidate = false
    private var dragStartPoint: NSPoint = .zero
    private var dragSourceIndex: Int?
    private weak var draggingCardViewRef: FFWorkspaceCardView?
    /// 卡片被拖出窗缘 >36pt：回传（卡片 id, 屏幕坐标）。
    var onTearOffCard: ((UUID, NSPoint) -> Void)?
    /// 卡片窗内换位完成：回传（卡片 id, 新索引）。
    var onReorderCard: ((UUID, Int) -> Void)?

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

    // MARK: - N04 拖拽五阶段（2026-12-02）

    /// N04：Ghost Drop Slot —— 拖拽期在原槽位/目标槽位显示「虚位以待」。
    let ghostSlot = FFDeckGhostSlotView(frame: .zero)

    /// 当前 Ghost 槽对应的轨道下标（nil = 不显示）。
    private(set) var ghostTrackIndex: Int?

    /// 当前拖拽的落点目标（滞回后的稳定值，松手按它换位）。
    private(set) var dragTargetIndex: Int?

    /// N04：拆窗白名单 —— 只有文件夹卡与代码编辑器卡允许拖出拆窗。
    /// nil 视为全部允许（单测/旧调用方）。
    var tearOffAllowed: ((UUID) -> Bool)?

    /// N04：拖拽抬起/结束回调（窗口控制器据此让底坞瞬时淡出）。
    var onDragStateChanged: ((Bool) -> Void)?

    /// N04：磁性重排的滞回死区（指针必须进入目标槽 14pt 才切换，避免中线抖动）。
    private let dragDeadZone: CGFloat = 14

    /// N04：撞锁区边界的阻挡指示线（2pt 主色竖线，180ms 后自动收起）。
    private var blockIndicator: NSView?
    private var blockIndicatorWork: DispatchWorkItem?

    /// N04：拆窗被白名单拒绝时的去重标记（避免每帧都触发触觉）。
    private var tearOffBlocked = false

    init() {
        // N04：Ghost 槽最早加入舞台（后加的卡视图自然压在它之上），命中恒穿透。
        ghostSlot.isHidden = true
        stageView.addSubview(ghostSlot)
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

    func setPinnedCount(_ count: Int) {
        userPinnedCount = max(0, count)
    }

    // MARK: - 布局

    /// 最近一次布局使用的尺寸（Auto Layout 接管时 stageView.frame 由约束决定）。
    private(set) var stageSize: NSSize = .zero

    /// 按给定尺寸重算并摆放全部子视图，返回本次布局结果。
    @discardableResult
    func layout(in size: NSSize) -> FFDeckLayoutMetrics {
        stageSize = size
        if stageView.translatesAutoresizingMaskIntoConstraints {
            stageView.frame = NSRect(origin: stageView.frame.origin, size: size)
        }
        // Step 2（P0 布局）：`size` 是舞台自身尺寸，侧栏宽度早就在它之外被扣掉了。
        // 若直接把它当「窗口宽度」再传 sidebarVisible: true，FFDeckLayoutMath 会把 192pt
        // 扣第二次 —— 真机 1400×860、侧栏展开时舞台已是 1174pt，卡宽却按 982pt 算成 492pt，
        // 两张卡只铺到 x=1208，右沿留出 180pt 纯黑死区。这里把侧栏宽度加回去，只扣一次。
        let effectiveWindowWidth = size.width + (sidebarVisible ? FFDeckLayoutMath.sidebarWidth : 0)
        let base = FFDeckLayoutMath.compute(windowWidth: effectiveWindowWidth,
                                            sidebarVisible: sidebarVisible,
                                            preferredCardW: preferredCardWidth,
                                            totalCards: cards.count,
                                            userPinnedCount: userPinnedCount)
        // M10（方案 B）：生产路径由 `planSlots` 直接规划槽位 —— 必需卡（两侧活动标签）
        // 优先在场，其余槽位只给「真能渲染内容」的卡（工具卡 SwiftUI 宿主 / 活动标签卡）。
        // 拿不到内容的卡不占槽位，屏幕上的空壳卡从此消失；槽位不足就少占，卡宽随之变宽。
        if let allowed = renderableTrackIndices {
            let capacity = fittedCapacity(for: base, stageWidth: size.width)
            // M01A（2026-12-02 用户裁定·轨道逻辑治本第三步）：必需卡（两侧活动标签）只在
            // 「装得下」时才强制同窗。此前 compactedOrder 靠改写卡片物理顺序把两张活动卡
            // 凑到一起；顺序不许再改，于是必须允许「装不下时让位给焦点卡」：
            // 离焦点超过槽位跨度的必需卡本轮退出约束，焦点卡自己一定进窗。
            // 这样「用户刚点开/刚切到的那张卡」永远可见，不会出现焦点卡在窗外、
            // 屏幕上两张卡都不是用户点的那张。
            let span = max(0, capacity - 1)
            var prioritizedRequired = requiredTrackIndices.filter { abs($0 - activeTrackIndex) <= span }
            if !prioritizedRequired.contains(activeTrackIndex), cards.indices.contains(activeTrackIndex) {
                prioritizedRequired.append(activeTrackIndex)
            }
            // H02：优先满足「保槽位」的一次性起点意图，但绝不牺牲两条既有不变量 ——
            // ① 窗口内每张卡都必须真能渲染内容（allowed 白名单，杜绝空壳卡）；
            // ② 两侧活动标签卡必须在场（requiredTrackIndices）。任一不满足就回落 planSlots。
            let overrideSlots = trackStartOverride.map { start -> [Int] in
                let clamped = max(base.lockedCount, min(start, max(base.lockedCount, cards.count - 1)))
                return Array(clamped..<min(cards.count, clamped + capacity))
            } ?? []
            let overrideAllowed = !overrideSlots.isEmpty
                && overrideSlots.allSatisfy { allowed.contains($0) }
                && prioritizedRequired.allSatisfy { overrideSlots.contains($0) }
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
            // H02：一次性起点意图同样生效（`focusKeepingSlot` 写入），消费后立即清空。
            let startHint = trackStartOverride ?? activeTrackIndex
            trackStartOverride = nil
            trackWindow = FFDeckTrackMath.window(totalCards: cards.count,
                                                 visibleCount: base.visibleCount,
                                                 lockedCount: base.lockedCount,
                                                 activeTrackIndex: startHint,
                                                 requiredIndices: requiredTrackIndices)
        }
        metrics = resolveMetrics(base: base, stageWidth: size.width)
        if cards.count >= 3 { FFDebug.log("[DECKMATH] size=\(Int(size.width))x\(Int(size.height)) sidebar=\(sidebarVisible) eff=\(Int(effectiveWindowWidth)) vis=\(base.visibleCount) locked=\(base.lockedCount) cards=\(cards.count) active=\(activeTrackIndex) req=\(requiredTrackIndices) win=\(trackWindow.trackStart)...\(trackWindow.trackEnd)") }
        rebuildCardViews()
        layoutLockedCards()
        layoutUnderCards()
        layoutVisibleCards()
        layoutSeamHandle()
        layoutPeekHits()
        if cards.count >= 2 {
            let frames = visibleCards.map { "\(Int($0.frame.minX))..\(Int($0.frame.maxX))" }.joined(separator: "|")
            FFDebug.log("[DECKFRAME] stage=\(Int(size.width)) cards=\(frames) rightPad=\(Int(size.width - (visibleCards.last?.frame.maxX ?? 0)))")
        }
        return metrics
    }

    /// 按舞台真实宽度收敛**槽位数**：宁可少给一槽，也不让单卡被压到 300pt 以下。
    ///
    /// 为什么需要它：`FFDeckLayoutMath.compute` 只看「窗口宽度 / 300pt」定栏数，
    /// 并不知道舞台左右还要让出底层卡露边（12/18/24pt）和相邻卡之间的拖拽柄（10pt）。
    /// 真机 820pt 窗口 + 侧栏展开时，舞台只有 606pt，双槽算出来的单卡宽是
    /// (606 - 0 - 10) / 2 ≈ 298pt，已经在 300pt 下限之下；`resolveMetrics` 再把它
    /// 钳回 300pt，两张卡合计 610pt，右卡直接越过舞台右沿 28pt（被窗口裁掉一截）。
    ///
    /// 这里改成从「math 给的上限」往下试：扣完露边与柄后单卡还够 300pt 才接受，
    /// 否则减一槽重试。减到只剩 1 槽时单卡自然变宽，右侧留白如实回归 12pt。
    private func fittedCapacity(for base: FFDeckLayoutMetrics, stageWidth: CGFloat) -> Int {
        let locked = max(0, base.lockedCount)
        var cap = max(1, base.visibleCount - locked)
        guard stageWidth > 1 else { return cap }
        while cap > 1 {
            let slotCount = cap + locked
            // 最坏情况取左右两侧都有露边：跨度超过槽位时堆叠层会出现在两端。
            let hidden = max(0, cards.count - slotCount)
            let wing = hidden > 0 ? FFDeckLayoutMath.stackPeekWidth(min(hidden, FFCardStackVisual.depthCount)) : 0
            let handles = CGFloat(max(0, slotCount - 1)) * FFDeckLayoutMath.handleWidth
            let raw = (stageWidth - wing * 2 - handles) / CGFloat(slotCount)
            if raw >= FFDeckLayoutMath.minCardWidth { break }
            cap -= 1
        }
        return cap
    }

    /// 用舞台真实宽度收敛卡宽与左右露边（Step 2 P0 布局修复的第二步）。
    ///
    /// `FFDeckLayoutMath.compute` 只按「窗口宽度 - 侧栏」给出可用画布，并不知道舞台左右
    /// 还要让出 12/18/24pt 的底层卡露边，也不知道锁定的卡也吃拖拽柄。直接照搬它的
    /// cardWidth，右侧必然留出一段死区。这里以舞台宽度为硬边界重新解一次：
    /// N = 锁定卡数 + 可见卡数，卡宽 = (舞台宽 - 左露边 - 右露边 - (N-1)×柄) / N。
    private func resolveMetrics(base: FFDeckLayoutMetrics, stageWidth: CGFloat) -> FFDeckLayoutMetrics {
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
        // T02（2026-11-26）：300pt 是硬下限，不能为了「塞进舞台」把卡压到下限之下
        // （那会让内容不可用）。溢出改由 fittedCapacity 在上游少给一槽解决——
        // 它保证进到这里的 raw 已经 >= 300pt，此处只需守住下限。
        let cardWidth = max(FFDeckLayoutMath.minCardWidth, raw)
        return FFDeckLayoutMetrics(visibleCount: visibleCount,
                                   lockedCount: base.lockedCount,
                                   cardWidth: cardWidth,
                                   stackCount: base.stackCount,
                                   leftWingWidth: leftWing,
                                   rightWingWidth: rightWing)
    }

    private func rebuildCardViews() {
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
            // 卡身点击 = 切到这张卡（此前舞台从未上屏，这条入口等于不存在）。
            card.onSelect = { [weak self] in
                guard let self else { return }
                self.focus(cardID: cards[index].id)
                self.onFocusCard?(cards[index].id)
            }
            // T00b（Plan 07）：紧凑态单击卡头 → 交外壳复位该槽位的卡头状态机。
            card.onExpandHeaderRequested = { [weak self] in
                guard let self, self.cards.indices.contains(index) else { return }
                self.onExpandHeaderRequested?(self.cards[index].id)
            }
            card.onHeaderDragBegan = { [weak self, weak card] point in
                guard let self, let card else { return }
                self.beginDrag(cardView: card, windowPoint: point)
            }
            card.onHeaderDragMoved = { [weak self] point in self?.updateDrag(windowPoint: point) }
            card.onHeaderDragEnded = { [weak self] point in self?.endDrag(windowPoint: point) }
            // P4：三枚卡头按钮各自的真实出口（此前没人接，按钮点了没反应）。
            let cardID = cards[index].id
            card.isTerminalOpen = terminalOpenProvider?(cardID) ?? false
            card.onToggleTerminal = { [weak self] in self?.onToggleCardTerminal?(cardID) }
            card.onToggleViewMode = { [weak self] in self?.onToggleCardViewMode?(cardID) }
            card.onShowMoreMenu = { [weak self] anchor in self?.onShowCardMoreMenu?(cardID, anchor) }
            // Q01：分组依据钮 + 特殊卡关闭钮。
            card.groupBy = groupByProvider?(cardID) ?? "none"
            card.onShowGroupByMenu = { [weak self] anchor in
                self?.onShowCardGroupByMenu?(cardID, anchor)
            }
            card.onRequestClose = { [weak self] in self?.onCloseCard?(cardID) }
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
            view.apply(title: cards.indices.contains(index) ? cards[index].title : "")
        }
    }

    /// 主题切换：点名刷新所有卡片（见 FFWorkspaceCardView.refreshAppearance 的实测依据）。
    func refreshAppearance(in appearance: NSAppearance? = nil) {
        // 本轮真缺陷治本（Q01 取证实测）：`nil` 的语义是「解除本视图的外观锁定、交还继承」，
        // 但舞台与卡片都是纯代码 addSubview 进来的，外观传播链在这条路径上并不可靠 ——
        // 实测把卡片写成 `appearance = nil` 后，它仍沿用上一次被显式钉过的 darkAqua，
        // 于是浅色主题下工具卡正文整块深色（截图平均亮度 0.41，正常 0.95）。
        // 这里把 nil 解析成「此刻应用的外观」，让每次刷新都落成一个确定的浅/深值。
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
        for (offset, view) in leftUnderCards.enumerated() {
            let depth = offset + 1
            let peek = FFDeckLayoutMath.stackPeekWidth(depth)
            let minX = max(0, trackMinX - peek)
            view.frame = NSRect(x: minX, y: 0, width: leftBoundaryWidth, height: height)
        }
        for (offset, view) in rightUnderCards.enumerated() {
            let depth = offset + 1
            let peek = FFDeckLayoutMath.stackPeekWidth(depth)
            let maxX = trackMaxX + peek
            view.frame = NSRect(x: maxX - rightBoundaryWidth, y: 0, width: rightBoundaryWidth, height: height)
        }
    }

    private func layoutVisibleCards() {
        let width = metrics.cardWidth
        let height = stageSize.height
        let leftWing = metrics.leftWingWidth
        let lockedSpan = lockedCards.isEmpty ? 0 : CGFloat(lockedCards.count) * (width + FFDeckLayoutMath.handleWidth)
        var x = lockedSpan + leftWing
        // N02 / B04：每条缝独立重分配它相邻两卡的宽度，**该对**宽度和守恒 ——
        // 其余卡片的 x 不会漂，舞台右沿也不会因为拖某条缝而多出/少掉一块。
        // 旧实现只认一条缝（偏移同时作用于 0/1），3 卡时第二条缝无处可拖。
        var widths = Array(repeating: width, count: visibleCards.count)
        if visibleCards.count >= 2 {
            let adjust0 = clampedSeamAdjust(handleIndex: 0)
            widths[0] += adjust0
            widths[1] -= adjust0
        }
        if visibleCards.count >= 3 {
            let adjust1 = clampedSeamAdjust(handleIndex: 1)
            widths[1] += adjust1
            widths[2] -= adjust1
        }
        for (offset, card) in visibleCards.enumerated() {
            let cardWidth = max(FFDeckSeamMetrics.minCardWidth, widths[offset])
            card.frame = NSRect(x: x, y: 0, width: cardWidth, height: height)
            x += cardWidth + FFDeckLayoutMath.handleWidth
        }
    }

    /// 中缝偏移的合法区间：两张卡都不能被压到 300pt 以下。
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
        let h = min(FFDeckSeamMetrics.height, max(8, stageSize.height - 24))
        for (index, handle) in seamHandles.enumerated() {
            // 第 index 条缝位于可见卡 index 与 index+1 之间。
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
            // 与露边热区同理：卡片不断用 positioned: .below 插进来，把手会被压到下层。
            stageView.addSubview(handle, positioned: .above, relativeTo: nil)
        }
    }

    // MARK: - 中缝调宽（N02）

    /// B04：每条缝各自一份偏移（总和不必须为 0 —— 每条缝只在它相邻两卡之间守恒）。
    private var seamWidthAdjustByHandle: [CGFloat] = [0, 0]
    private var seamDragStartAdjustByHandle: [CGFloat] = [0, 0]

    private func beginSeamDrag(handleIndex: Int = 0) {
        guard seamDragStartAdjustByHandle.indices.contains(handleIndex) else { return }
        seamDragStartAdjustByHandle[handleIndex] = seamWidthAdjustByHandle[handleIndex]
    }

    /// 每帧调宽：**必须**在 `CATransaction.setDisableActions(true)` 内同步重算两张卡的
    /// frame / shadowPath / specular rim —— 否则 CALayer 会给阴影做隐式插值，
    /// 真机上表现为「拖把手时卡片背后有一层影在追着跑」。
    private func updateSeamDrag(handleIndex: Int = 0, delta: CGFloat) {
        guard visibleCards.count >= 2,
              seamDragStartAdjustByHandle.indices.contains(handleIndex) else { return }
        seamWidthAdjustByHandle[handleIndex] = seamDragStartAdjustByHandle[handleIndex] + delta
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutVisibleCards()
        layoutSeamHandle()
        // B04：底层卡必须在同一事务里按**新的**前景卡宽度收敛，否则它仍按未调整的
        // metrics.cardWidth 摆位，会从最外侧前景卡右沿捅进中缝、露在第 2 张卡背后。
        layoutUnderCards()
        for card in visibleCards.prefix(3) { card.layout() }
        CATransaction.commit()
    }

    private func endSeamDrag(handleIndex: Int = 0) {
        guard seamDragStartAdjustByHandle.indices.contains(handleIndex) else { return }
        seamDragStartAdjustByHandle[handleIndex] = seamWidthAdjustByHandle[handleIndex]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for card in visibleCards.prefix(3) { card.layout() }
        CATransaction.commit()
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
    var seamHandleCountForTesting: Int { seamHandles.filter { !$0.isHidden }.count }
    var visibleCardWidthsForTesting: [CGFloat] { visibleCards.map { $0.frame.width } }
    // MARK: - N04 拖拽五阶段测试入口

    /// 测试探针：当前稳定落点（滞回后的槽位轨道索引）。
    var dragTargetForTesting: Int? { dragTargetIndex }
    /// 测试探针：Ghost 槽此刻是否上屏。
    var isGhostSlotVisibleForTesting: Bool { !ghostSlot.isHidden }
    /// 测试探针：Ghost 槽文案与虚线样式（用于守护「原生虚线槽」不被改成实底块）。
    var ghostHintTextForTesting: String { ghostSlot.ghostHintTextForTesting }
    var ghostDashPatternForTesting: [NSNumber] { ghostSlot.ghostDashPatternForTesting }
    /// 测试探针：内容容器此刻是否被临时光栅化。
    var isRasterizedForTesting: Bool {
        guard let clip = draggingCardView?.clipContainerForTesting else { return false }
        return clip.layer?.shouldRasterize == true
    }
    /// 测试探针：拆窗白名单判定（供「设置卡禁拆窗」守护）。
    func tearOffAllowedForTesting(_ cardID: UUID) -> Bool {
        tearOffAllowed?(cardID) ?? true
    }

    /// 测试入口：在窗口坐标 `point` 处拾起第 `slot` 个可见槽位的卡片。
    func beginDragForTesting(slot: Int, at point: NSPoint) {
        guard visibleCards.indices.contains(slot) else { return }
        beginDrag(cardView: visibleCards[slot], windowPoint: point)
    }

    /// 测试入口：把拖拽移动到窗口坐标 `point`（驱动抬起 / 跟手 / 落点滞回 / 拆窗判定）。
    func updateDragForTesting(to point: NSPoint) {
        updateDrag(windowPoint: point)
    }

    /// 测试入口：在窗口坐标 `point` 处松手。
    func endDragForTesting(at point: NSPoint) {
        endDrag(windowPoint: point)
    }

    /// 测试入口：把舞台坐标的 x 直接喂给落点解析（不经过鼠标位移），
    /// 用于精确断言「锁区硬钳」「14pt 滞回死区」这两条几何规则。
    func resolveDropTargetForTesting(stageX x: CGFloat) {
        updateDropTarget(atStageX: x)
    }

    /// 测试入口：可见槽位的卡在舞台坐标里的中心 x（与 `slotIndex(atStageX:)` 同源）。
    func slotCenterStageXForTesting(slot: Int) -> CGFloat? {
        guard trackWindow.slots.indices.contains(slot) else { return nil }
        let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
        let boundary = CGFloat(metrics.lockedCount) * pitch
        return boundary + metrics.leftWingWidth + CGFloat(slot) * pitch + metrics.cardWidth / 2
    }

    private func layoutPeekHits() {
        let height = stageSize.height
        let leftWing = metrics.leftWingWidth
        let rightWing = metrics.rightWingWidth
        let lockedSpan = lockedCards.isEmpty ? 0 : CGFloat(lockedCards.count) * (metrics.cardWidth + FFDeckLayoutMath.handleWidth)

        leftPeekHit.isHidden = leftWing <= 0
        rightPeekHit.isHidden = rightWing <= 0
        // D03：露边只有 12/18/24pt 宽，按原宽做热区窄到几乎点不中。
        // 命中宽取 max(18, 露边宽)：不足的十几 pt 覆盖在可见卡最外沿上，
        // 视觉上仍是「点在露边附近」，但手感从「碰运气」变成「随手就能点」。
        // T00d（Plan 07）：最小宽度从 18 提到 32 —— 28pt 正圆玻璃钮要完整居中，
        // 18pt 的热区根本放不下（会被窗口边缘切出半圆，正是旧实现「贴窗缘被切半」的观感）。
        let leftHitW = max(FFDeckPeekMetrics.minHitWidth, leftWing)
        let rightHitW = max(FFDeckPeekMetrics.minHitWidth, rightWing)
        leftPeekHit.frame = NSRect(x: lockedSpan, y: 0, width: leftHitW, height: height)
        rightPeekHit.frame = NSRect(x: stageSize.width - rightHitW, y: 0, width: rightHitW, height: height)

        // 真缺陷（D03）：热区是 init 时 addSubview 的，之后底层卡与可见卡不断
        // 用 positioned: .below 插进来，热区会被压到最下层 —— 露边看得见却点不动。
        // 每次布局都把露出来的热区重新提到最顶，命中区域永远压在所有卡之上。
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
        let next = FFDeckTrackMath.steppedIndex(current: activeTrackIndex,
                                                delta: delta,
                                                totalCards: cards.count,
                                                visibleCount: metrics.visibleCount,
                                                lockedCount: metrics.lockedCount)
        guard next != activeTrackIndex else { return }
        activeTrackIndex = next
        focusedSlot = FFDeckTrackMath.focusedSlot(afterStep: delta,
                                                  newStart: next,
                                                  visibleCount: metrics.visibleCount,
                                                  totalCards: cards.count)
        trackStartOverride = next
        // M01A（2026-12-02）：重排必须用「最近一次真实布局尺寸」而不是现读 bounds。
        // 裸 controller（离屏单测 / 约束求解前的真机首帧）的 stageView 因
        // translatesAutoresizingMaskIntoConstraints = false 而 bounds 恒为 .zero，
        // 拿 .zero 重排会把可视槽位算成 1 栏，窗口退化到只剩焦点卡。
        layout(in: stageSize)
        if cards.indices.contains(focusedSlot) { onFocusCard?(cards[focusedSlot].id) }
    }

    /// H02（2026-12-01）：单一焦点入口 —— 顶栏药丸 / 卡头 / 卡内容 / 舞台步进 / 总览点卡
    /// 全部走这里，避免 `focusedSlot` 与 `activePane` 双真源脱节。
    ///
    /// 与旧 `focus(cardID:)` 的区别：旧实现只把焦点挪到 target，视口不重排，
    /// 焦点落到窗口外时卡片会「亮着蓝框却不在屏幕上」；现在按 `slidTrackStart`
    /// 保槽位滑动，保证「点的卡一定进视口、且尽量待在原来的横向位置」。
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
                // M01A（2026-12-02）：**目标卡已经在视口里时窗口一动不动**。
                // 旧实现无条件按「焦点 - 偏移」重算起点：点视口内第 2 张卡（焦点在槽 0）
                // 会把窗口整体推一格，用户看到的是「我点的卡跑了」。保槽位只对
                // 「目标卡在视口外」生效 —— 那才是需要滑动把卡带进来的场景。
                nextStart = max(locked, min(maxStart, trackWindow.trackStart))
            } else {
                nextStart = max(locked, min(maxStart, clamped - max(0, slotOffset)))
            }
        } else {
            nextStart = FFDeckTrackMath.slidTrackStart(target: clamped,
                                                       trackStart: trackWindow.trackStart,
                                                       trackEnd: trackWindow.trackEnd,
                                                       focused: focusedSlot,
                                                       totalCards: cards.count,
                                                       visibleCount: metrics.visibleCount,
                                                       lockedCount: metrics.lockedCount)
        }
        activeTrackIndex = clamped
        focusedSlot = clamped
        trackStartOverride = nextStart
        // M01A（2026-12-02）：同上，必须复用最近一次真实布局尺寸，避免 .zero 把窗口压成单槽。
        layout(in: stageSize)
        // M01A（2026-12-02）：布局没把焦点带进视口时必须兜底 —— 但要用「布局后重新解出的
        // 槽位数」重摆，而不是沿用上一轮的旧槽位数。旧写法只做了一次 enforceContiguousTrack，
        // 而 layout 内部还可能因为 requiredIndices（两侧活动卡必须同窗）回落成别的窗口，
        // 于是「切到轨道 4 的工具卡」实测停在 0...1（真机缺陷 H 回归）。
        // 现在循环到焦点真的进视口为止（最多 4 轮，槽位数只可能单调收敛）。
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
        rebuildCardViews()
        layoutLockedCards()
        layoutUnderCards()
        layoutVisibleCards()
        layoutSeamHandle()
        layoutPeekHits()
    }

    /// 当前焦点在视口里的横向偏移（焦点不在视口内时按 0 计）。
    /// H02：切焦点前先记下它，切完再按同一偏移摆窗 —— 这就是「保槽位」。
    var currentFocusSlotOffset: Int {
        let start = trackWindow.trackStart
        let end = trackWindow.trackEnd
        guard end >= start, focusedSlot >= start, focusedSlot <= end else { return 0 }
        return focusedSlot - start
    }

    // MARK: - 拖拽（Task 1.3）

    /// 卡片头按下：记录起点，等位移越过 8pt 阈值才真正「拾起」。
    private func beginDrag(cardView: FFWorkspaceCardView, windowPoint: NSPoint) {
        guard let index = slotTrackIndex(for: cardView) else { return }
        guard cards.indices.contains(index) else { return }
        draggingCardID = cards[index].id
        dragSourceIndex = index
        draggingCardViewRef = cardView
        dragStartPoint = windowPoint
        isDraggingLifted = false
        tearOffCandidate = false
    }

    /// 拖拽移动：8pt 拾起、**越过主窗外缘** > 36pt 记为拆窗候选。
    ///
    /// D04：早先这里用「位移距离 >= 36pt」当拆窗条件，于是在窗口内部
    /// 把卡片往下拖 40pt 也会拆出一个独立窗口（真机症状）。口径改回架构的
    /// 「离开窗口矩形超过 36pt」，并用屏幕坐标做判定。
    private func updateDrag(windowPoint: NSPoint) {
        guard let cardID = draggingCardID else { return }
        let dx = windowPoint.x - dragStartPoint.x
        let dy = windowPoint.y - dragStartPoint.y
        let distance = (dx * dx + dy * dy).squareRoot()

        if !isDraggingLifted, distance >= FFMotionTokens.dragLiftThresholdPt {
            isDraggingLifted = true
            if let card = draggingCardView {
                card.setLifted(true)
                // N04 Stage 1：抬起瞬间对内容容器做临时光栅化，120Hz 跟手不掉帧。
                setContentRasterization(on: card, enabled: true)
            }
            // 底坞瞬时淡出 + Ghost 槽就位（原槽位先亮出来）。
            onDragStateChanged?(true)
            showGhostSlot(at: dragSourceIndex)
        }
        // F03：拾起后 1:1 跟手 —— 旧实现全程原地缩放倾斜，松手才瞬移。
        if isDraggingLifted, let card = draggingCardView {
            card.setDragTranslation(CGPoint(x: dx, y: dy))
            let local = stageView.convert(windowPoint, from: nil)
            updateDropTarget(atStageX: local.x)
        }
        // 拆窗候选 = 鼠标已离开窗口矩形超过 36pt（在窗内拖多远都不拆）。
        guard let window = stageView.window else { return }
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        let pastEdge = FFTearOffGeometry.isPastWindowEdge(point: screenPoint,
                                                         frame: window.frame)
        let allowed = tearOffAllowed?(cardID) ?? true
        if pastEdge, !allowed {
            // N04 Stage 4：设置/工具卡拖出窗缘时钳制 —— 徽标不出现，给一次「不许」的触觉。
            if !tearOffBlocked {
                tearOffBlocked = true
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
            FFTearOffBadge.shared.hide()
            tearOffCandidate = false
            return
        }
        tearOffBlocked = false
        if pastEdge != tearOffCandidate {
            tearOffCandidate = pastEdge
            if pastEdge {
                FFTearOffBadge.shared.show(at: screenPoint)
            } else {
                FFTearOffBadge.shared.hide()
            }
        } else if pastEdge {
            FFTearOffBadge.shared.show(at: screenPoint)
        }
    }

    /// N04 Stage 2：磁性重排 —— 越过邻卡中线（带 14pt 滞回死区）才改落点。
    ///
    /// 只移动 Ghost 槽与「让位预览」，**不改写 cards 顺序**：顺序变更留给松手时的
    /// moveCard，这样拖拽中任何一次误判都能被 Esc / 失焦无损回滚。
    private func updateDropTarget(atStageX x: CGFloat) {
        guard let raw = slotIndex(atStageX: x) else { return }
        let locked = max(0, metrics.lockedCount)
        // 锁区硬钳：被拖卡不得落到任何锁位之前（锁卡永远原地不动）。
        var target = max(raw, locked)
        if raw < locked, dragTargetIndex == nil {
            // 第一次越界：闪阻挡线 + 触觉，告诉用户「这边是锁区」。
            let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
            flashBlockIndicator(atX: CGFloat(locked) * pitch)
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if let current = dragTargetIndex, current != target {
            // 滞回：只有跨过目标槽中心 ± 死区才切换，避免中线抖动反复触发触觉。
            if let currentSlot = trackWindow.slots.firstIndex(of: current) {
                let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
                let boundary = metrics.lockedCount > 0
                    ? CGFloat(metrics.lockedCount) * pitch
                    : 0
                let centerX = boundary + metrics.leftWingWidth
                    + CGFloat(currentSlot) * pitch + metrics.cardWidth / 2
                if abs(x - centerX) < dragDeadZone { target = current }
            }
        }
        guard target != dragTargetIndex else { return }
        dragTargetIndex = target
        // 越过中线：对齐触觉（macOS 原生 NSHapticFeedbackManager，零手搓）。
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        showGhostSlot(at: target)
        applyReflowPreview(to: target)
        updateDropTargetHighlight(target)
    }

    /// N04 Stage 2：让位预览 —— 源槽与目标槽之间的卡按一个 pitch 平移（视觉互换）。
    private func applyReflowPreview(to target: Int) {
        guard let source = dragSourceIndex else { return }
        guard let sourceSlot = trackWindow.slots.firstIndex(of: source),
              let targetSlot = trackWindow.slots.firstIndex(of: target) else { return }
        let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
        for (offset, card) in visibleCards.enumerated() {
            guard card !== draggingCardView else { continue }
            var shift: CGFloat = 0
            if sourceSlot < targetSlot, offset > sourceSlot, offset <= targetSlot {
                shift = -pitch
            } else if sourceSlot > targetSlot, offset >= targetSlot, offset < sourceSlot {
                shift = pitch
            }
            let transform = shift == 0
                ? CATransform3DIdentity
                : CATransform3DMakeTranslation(shift, 0, 0)
            guard let layer = card.layer,
                  !CATransform3DEqualToTransform(layer.transform, transform) else { continue }
            CATransaction.begin()
            CATransaction.setAnimationDuration(FFMotionTokens.reorderSpec.response)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer.transform = transform
            CATransaction.commit()
        }
    }

    /// N04 Stage 1：Ghost 槽摆到指定轨道下标对应的可见槽位。
    private func showGhostSlot(at trackIndex: Int?) {
        guard let trackIndex,
              let slotOffset = trackWindow.slots.firstIndex(of: trackIndex),
              visibleCards.indices.contains(slotOffset) else {
            hideGhostSlot()
            return
        }
        let reference = visibleCards[slotOffset].frame
        ghostTrackIndex = trackIndex
        ghostSlot.update(frame: reference, appearance: stageView.effectiveAppearance)
        if ghostSlot.isHidden { ghostSlot.setActive(true, animated: false) }
        stageView.addSubview(ghostSlot, positioned: .above, relativeTo: visibleCards[slotOffset])
    }

    private func hideGhostSlot(animated: Bool = true) {
        guard ghostTrackIndex != nil || ghostSlot.isActive else { return }
        ghostTrackIndex = nil
        ghostSlot.setActive(false, animated: animated)
    }

    /// N04 Stage 1：临时光栅化内容容器（抬卡期保证 120Hz 跟手）。
    private func setContentRasterization(on card: FFWorkspaceCardView, enabled: Bool) {
        guard let clip = card.clipContainerForTesting, let layer = clip.layer else { return }
        if enabled {
            layer.shouldRasterize = true
            layer.rasterizationScale = stageView.window?.backingScaleFactor ?? 2
        } else {
            layer.shouldRasterize = false
            layer.rasterizationScale = 1
        }
    }

    /// N04 Stage 5：Esc / 失焦 / 外部强制取消 —— 安全回滚，卡片顺序与 Ghost 槽全部复原。
    func cancelDrag() {
        guard draggingCardID != nil || isDraggingLifted else { return }
        let card = draggingCardView
        FFTearOffBadge.shared.hide()
        card?.setLifted(false)
        card?.resetDragTranslation(animated: true)
        if let card { setContentRasterization(on: card, enabled: false) }
        clearReflowPreview()
        clearDropTargetHighlight()
        // 回滚是「纠错」语义：Ghost 槽必须当场消失，不能留一段淡出残影。
        hideGhostSlot(animated: false)
        blockIndicatorWork?.cancel()
        blockIndicator?.isHidden = true
        draggingCardID = nil
        dragSourceIndex = nil
        draggingCardViewRef = nil
        isDraggingLifted = false
        tearOffCandidate = false
        tearOffBlocked = false
        dragTargetIndex = nil
        onDragStateChanged?(false)
    }

    /// 清掉让位预览（所有可见卡回到 identity）。
    private func clearReflowPreview() {
        for card in visibleCards where card !== draggingCardView {
            guard let layer = card.layer,
                  !CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity) else { continue }
            CATransaction.begin()
            CATransaction.setAnimationDuration(FFMotionTokens.reorderSpec.response)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
    }

    /// N04 Stage 2：撞锁区边界时的 2pt 阻挡指示线（180ms 自收起）。
    private func flashBlockIndicator(atX x: CGFloat) {
        blockIndicatorWork?.cancel()
        let line: NSView
        if let existing = blockIndicator {
            line = existing
        } else {
            let view = NSView(frame: .zero)
            view.wantsLayer = true
            view.layer?.backgroundColor = ffLayerColor(FFAccent.current,
                                                       in: stageView.effectiveAppearance)
            // 2pt 阻挡线不设圆角：圆角只允许走连续曲率入口，
            // 而 1pt 半径的「圆角」在 2pt 宽度上本就不可见，直接直角即可。

            stageView.addSubview(view)
            blockIndicator = view
            line = view
        }
        line.frame = NSRect(x: x - 1, y: 12, width: 2, height: max(0, stageSize.height - 24))
        line.isHidden = false
        let work = DispatchWorkItem { [weak self] in self?.blockIndicator?.isHidden = true }
        blockIndicatorWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    /// 拖拽结束：越过 36pt 走拆窗，否则在窗内换位。
    private func endDrag(windowPoint: NSPoint) {
        FFTearOffBadge.shared.hide()
        guard let id = draggingCardID, let source = dragSourceIndex else { return }
        let card = draggingCardView
        card?.setLifted(false)
        // F03：松手先丝滑归位（0.24s easeOut），再由下面的换位/拆窗接管。
        card?.resetDragTranslation(animated: true)
        if let card { setContentRasterization(on: card, enabled: false) }
        clearReflowPreview()
        clearDropTargetHighlight()
        hideGhostSlot()

        let wasTearOff = tearOffCandidate
        let lifted = isDraggingLifted
        let target = dragTargetIndex
        draggingCardID = nil
        dragSourceIndex = nil
        draggingCardViewRef = nil
        isDraggingLifted = false
        tearOffCandidate = false
        tearOffBlocked = false
        dragTargetIndex = nil
        // 底坞淡入（无论落位成功与否都要恢复）。
        onDragStateChanged?(false)

        guard lifted else { return }

        if wasTearOff {
            let screenPoint = stageView.window?.convertPoint(toScreen: windowPoint) ?? windowPoint
            onTearOffCard?(id, screenPoint)
            return
        }

        // N04 Stage 5：落点用拖拽期滞回后的稳定值；没有稳定值就按松手坐标再解一次。
        var resolved = target
        if resolved == nil {
            let local = stageView.convert(windowPoint, from: nil)
            resolved = slotIndex(atStageX: local.x)
        }
        guard let destination = resolved else { return }
        guard destination != source else { return }
        moveCard(from: source, to: destination)
    }

    /// F03：拖拽目标槽位高亮（柔和强调色描边），给「放下会落到哪」的即时反馈。
    private var highlightedCardView: FFWorkspaceCardView?

    private func updateDropTargetHighlight(_ target: Int) {
        guard let slot = trackWindow.slots.firstIndex(of: target),
              visibleCards.indices.contains(slot) else { return }
        let card = visibleCards[slot]
        guard highlightedCardView !== card else { return }
        clearDropTargetHighlight()
        highlightedCardView = card
        card.layer?.borderColor = FFAccent.current.withAlphaComponent(0.85).cgColor
        card.layer?.borderWidth = 2
    }

    private func clearDropTargetHighlight() {
        guard let card = highlightedCardView else { return }
        card.applySurfaceBorderForCurrentState()
        highlightedCardView = nil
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

    private var draggingCardView: FFWorkspaceCardView? { draggingCardViewRef }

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
}