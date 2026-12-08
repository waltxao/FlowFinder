import AppKit

/// v0.8.1 Task 1.2 · 工作区卡片视图与平面阴影分层堆叠视觉（架构文档 §7.2 / 设计系统 3. MULTI-CARD DECK）。
///
/// 三条硬纪律：
/// 1. 纯平面纵向微缩，零 3D 透视——底层卡只做 scaleY，rotateY 恒 0。
/// 2. 阴影安全：底层卡与可见卡等宽，只向外偏移 12 / 18 / 24pt 露边，不裁阴影。
/// 3. 不遮挡侧边栏：底层卡的 minX 由上层钳在侧边栏右沿之后。

/// 堆叠视觉常量（纯值层，便于单测逐档钉死）。
public enum FFCardStackVisual {
    /// d1 / d2 / d3 的纵向微缩（严格对齐 FFMotionTokens.stackUnderScaleY）。
    public static let scaleY: [CGFloat] = [0.968, 0.936, 0.904]
    /// d1 / d2 / d3 的不透明度。
    public static let opacity: [CGFloat] = [0.96, 0.84, 0.68]
    /// 悬停 d1 时只放大纵向到 0.985（横向不动，保持「只露一条边」的视觉）。
    public static let hoverScaleY: CGFloat = 0.985
    /// 最多渲染三层底层卡。
    public static let depthCount: Int = 3
    /// 卡片圆角。
    public static let cornerRadius: CGFloat = 14

    // MARK: - M3（Plan 09）· 四边绝对安全留白

    /// 卡片正文的**左右安全留白**：任何文字、按钮、分割线、斑马纹、行底色都不得进入。
    ///
    /// 为什么必须由卡片壳统一给：列表行 / 网格项 / 工具卡内容各自写自己的内边距时，
    /// 总有一两处贴在圆角上（真机可见：斑马纹两头被 14pt 圆角啃掉一块、列表分割线
    /// 直接顶到卡片边）。统一成一层「正文容器内缩」后，所有内容天然落在留白之内，
    /// 圆角与描边永远不会被内容盖住。
    public static let safeHorizontalInset: CGFloat = 10

    /// Plan 09.4 · P0-7 · 四边绝对净空区的**唯一真源**（垂直方向）。
    ///
    /// 与 `safeHorizontalInset` 成对：卡片壳把正文容器上下各内缩这么多，卡头内容的
    /// 顶沿也必须落在同一条线上（`FFCardHeaderMetrics.expandedTitleTop` 与之同值，
    /// 由 `FFPlan094DefectRemediationTests` 钉死，禁止两处漂移）。
    /// 任何文字、图标、按钮、分割线、斑马纹、滚动内容都不得越过这条线进入圆角区。
    public static let safeVerticalInset: CGFloat = 8

    /// 底层卡阴影不透明度（R1/T2 定稿）：d1 0.065 / d2 0.045 / d3 0.030。
    public static func underShadowOpacity(depth: Int) -> Double {
        switch depth {
        case 1: return 0.065
        case 2: return 0.045
        default: return 0.030
        }
    }

    /// depth 从 1 起；越界返回最深一层。
    public static func scaleY(depth: Int) -> CGFloat {
        guard depth >= 1 else { return 1 }
        return scaleY[min(depth, depthCount) - 1]
    }

    public static func opacity(depth: Int) -> CGFloat {
        guard depth >= 1 else { return 1 }
        return opacity[min(depth, depthCount) - 1]
    }

    /// 任意深度的纵向变换矩阵：只有 y 分量缩放，rotateY / rotateX / translate 全为 0。
    public static func transform(depth: Int, hovering: Bool) -> CATransform3D {
        let y = hovering && depth == 1 ? hoverScaleY : scaleY(depth: depth)
        return CATransform3DMakeScale(1, y, 1)
    }

    /// 供测试断言：变换是否含任何 3D 旋转或透视分量。
    public static func hasPerspective(_ t: CATransform3D) -> Bool {
        t.m13 != 0 || t.m23 != 0 || t.m31 != 0 || t.m32 != 0 || t.m34 != 0
    }
}

/// P0 · 悬浮卡片表面（深浅色双轨 + 焦点态）。
///
/// 全部是纯值：颜色、描边、阴影参数都从这里取，视图只负责应用，
/// 因此每一项都能在单测里逐档钉死，不依赖真机肉眼。
enum FFCardSurface {

    /// 圆角（设计系统 `--card-*` 统一 14）。
    static let cornerRadius: CGFloat = 14
    /// 顶部玻璃高光线高度（设计系统 `inset 0 1px 0`）。
    static let topHighlightHeight: CGFloat = 1

    // MARK: 卡片底色（clipContainer.layer.backgroundColor）

    /// 深色：焦点 #1C212C / 非焦点 #171C25。
    static func darkBackground(focused: Bool) -> NSColor {
        focused
            ? FFDesign.Color.srgb(0.110, 0.129, 0.173, alpha: 0.94)
            : FFDesign.Color.srgb(0.090, 0.110, 0.145, alpha: 0.86)
    }

    /// 浅色：焦点纯白 0.96 / 非焦点 #FCFDFF 0.90。
    static func lightBackground(focused: Bool) -> NSColor {
        focused
            ? FFDesign.Color.srgb(1.0, 1.0, 1.0, alpha: 0.96)
            : FFDesign.Color.srgb(0.988, 0.992, 1.0, alpha: 0.90)
    }

    static func background(focused: Bool, isDark: Bool) -> NSColor {
        isDark ? darkBackground(focused: focused) : lightBackground(focused: focused)
    }

    // MARK: 顶部 1pt 玻璃高光线

    static func topHighlight(focused: Bool, isDark: Bool) -> NSColor {
        if isDark {
            return NSColor.white.withAlphaComponent(focused ? 0.24 : 0.12)
        }
        return NSColor.white.withAlphaComponent(focused ? 1.0 : 0.92)
    }

    // MARK: 描边

    /// 焦点描边透明度（对齐设计稿 `--card-focus-border`）。
    ///
    /// T06（2026-11-26）：从 0.55/0.46 收到 0.50。
    /// 2026-12-01 H07 真机取证：`FFActivePaneBorderView` 曾在**同一条矩形**上叠画
    /// 第二道 0.65 alpha 的描边，合成一条 2px 高饱和紫线；该重复描边已退役
    /// （`FFActivePaneBorderView.drawsStroke = false`），焦点描边自此只由本函数承担，
    /// 故直接取设计稿真值：浅色 0.40 / 深色 0.48。
    static func focusBorderAlpha(isDark: Bool) -> CGFloat { isDark ? 0.48 : 0.40 }

    static func border(focused: Bool, isDark: Bool, accent: NSColor) -> NSColor {
        if focused { return accent.withAlphaComponent(focusBorderAlpha(isDark: isDark)) }
        return isDark
            ? NSColor.white.withAlphaComponent(0.10)
            : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 0.08)
    }

    /// 描边宽度：非焦点 0.5pt 极细高光边，焦点 1.0pt（同心圆角体系见 FFGlassMetrics）。
    static func borderWidth(focused: Bool) -> CGFloat {
        focused ? FFGlassMetrics.focusBorderWidth : FFGlassMetrics.hairlineWidth
    }

    /// 兼容旧调用方与旧断言：默认按「非焦点」的极细边。
    static let borderWidth: CGFloat = 0.5

    // MARK: 外阴影（深色重、浅色轻——同一档位两种语言）

    /// D02（2026-11-27）：焦点卡投影刻意拉开档差 —— 底层卡已经在同一屏里排着，
    /// 焦点卡如果只比它们深一点点，整片卡区会糊成一块，看不出「谁在最上面」。
    /// 深色 0.56 / 浅色 0.14（浅色仍是深蓝灰，不用纯黑）。
    ///
    /// G03B（2026-11-30）：三档值按计划上调 —— 浅色画布由 #E7ECF4 压到 #DFE5EE 之后，
    /// 原来的 0.14 已经托不住焦点卡；深色同样从 0.56 提到 0.62。
    static func shadowOpacity(focused: Bool, isDark: Bool) -> Float {
        if isDark { return focused ? 0.62 : 0.30 }
        return focused ? 0.18 : 0.095
    }

    static func shadowRadius(focused: Bool, isDark: Bool) -> CGFloat {
        if isDark { return focused ? 28 : 14 }
        return focused ? 22 : 12
    }

    static func shadowOffset(focused: Bool, isDark: Bool) -> CGSize {
        if isDark { return CGSize(width: 0, height: focused ? -10 : -5) }
        return CGSize(width: 0, height: focused ? -7 : -3)
    }

    // MARK: 焦点卡底部主色光晕（D02）

    /// 光晕带高度：卡底往上 64pt 由主色渐隐到透明。
    static let focusGlowHeight: CGFloat = 64

    /// H03（2026-12-01）：底部主色光晕已退役。
    ///
    /// 真机缺陷：浅色 accent 0.14 / 深色 accent 0.20 的 64pt 径向光晕在卡片底部糊出
    /// 一条「顶部被切平」的脏蓝灰矩形带 —— 它既不像光晕也不像投影，只是把卡底染脏。
    /// 焦点区分回归纯净纸面 + 1pt 强调描边 + 清晰外投影；光晕层保留结构但恒为全透明，
    /// 这样既不动视图层级（subviews.last / 约束断言仍成立），也不会再画出任何颜色。
    static func focusGlowColor(isDark: Bool, accent: NSColor) -> NSColor {
        _ = isDark
        _ = accent
        return NSColor.clear
    }

    /// H03（2026-12-01）：卡片内容区底部羽化层高度。
    ///
    /// **J02（2026-12-01）已退役**：设计稿 §「2026-12-01 修订」明确要求撤销 64pt 纯白羽化遮罩，
    /// 让彩色缩略图与文件列表直接流经原生 Liquid Glass 下方，才能看到真实的光学折射。
    /// 该层现在恒为全透明（见 `FFBottomFadeView.disableFade()`），高度常量保留只为兼容
    /// 既有约束与抬升逻辑，不再参与任何视觉表达。
    static let bottomFadeHeight: CGFloat = 64

    /// 浅色阴影是深蓝灰而不是纯黑（纯黑在浅色画布上会硬切）。
    static func shadowColor(isDark: Bool) -> NSColor {
        isDark ? .black : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 1)
    }

    // MARK: 底层堆叠卡

    static func underShadowOpacity(depth: Int, isDark: Bool) -> Float {
        let index = max(0, min(2, depth - 1))
        // N02（2026-12-02）：按设计稿把底层卡外投影拉开 —— 深色 0.38/0.26/0.16、
        // 浅色 0.08/0.05/0.03。三层摞在一起时要能数得出「后面还有几张」。
        return isDark
            ? [Float(0.38), Float(0.26), Float(0.16)][index]
            : [Float(0.08), Float(0.05), Float(0.03)][index]
    }

    /// D02（2026-11-27）：把 d1/d2/d3 的明度阶梯拉开 —— 原来的 #151922→#0F131A
    /// 只差 6 个色阶，真机上三层摞起来仍像一块；现在深色 #141821→#0D1017（差 11）、
    /// 浅色 #EEF2F7→#DEE5EF（差 16），每层都肉眼可分辨「后面还有一张卡」。
    static func underBackground(depth: Int, isDark: Bool) -> NSColor {
        let index = max(0, min(2, depth - 1))
        if isDark {
            // N02（2026-12-02）：d1 #141923 → d2 #10141C → d3 #0C1017，
            // 明度阶梯 26.7 / 21.3 / 17.0，相邻差 5.3 与 4.3，肉眼分得清层数。
            let hexes = ["#141923", "#10141C", "#0C1017"]
            return NSColor(hex: hexes[index]) ?? .black
        }
        // R00e（2026-12-03，Plan 05）：浅色阶梯拉开对比 —— d1 #F4F7FC → d2 #E8EEF7 → d3 #DCE4F0。
        // 旧 N02 值（#ECF0F6/#E4E9F2/#DCE2EC）相邻只差 6 点明度，浅色下三层读作同一块。
        // 仍保持 d1 > d2 > d3 单调递减（FlowFinderUITreeAuditTests.swift:239 守着这条）。
        let hexes = ["#F4F7FC", "#E8EEF7", "#DCE4F0"]
        return NSColor(hex: hexes[index]) ?? .white
    }

    /// T00c（Plan 07）· 浅色底层卡顶缘高光 0.90 → 0.28。
    ///
    /// 0.90 的纯白直线压在 d1/d2/d3 的冷灰纸面上，等于在每张底层卡顶边刻一刀白线；
    /// 顶层卡的外投影再罩上去，视觉就变成「几条没对齐的白边」。压到 0.28 后它只承担
    /// 「顶面接光」的暗示，层与层的分离改由 underInnerEdgeWidth 的内侧压边阴影承担。
    /// 深色仍是 0.10（深底上这一点白是高光而不是污点）。
    static func underTopHighlight(isDark: Bool) -> NSColor {
        NSColor.white.withAlphaComponent(isDark ? 0.10 : 0.28)
    }

    /// D02：底层卡朝顶层卡那一侧的内侧压边阴影宽度。
    ///
    /// 顶层卡 `masksToBounds == false`、阴影半径 18–26pt，边缘是发散的；
    /// 光靠外阴影分不出「压在谁身上」。这条贴着底层卡内沿的硬渐变
    /// 才给出「顶层卡切下去」的接触感。
    ///
    /// N02（2026-12-02）：8pt → 10pt。真机 8pt 在 2× 屏上只有 16 物理像素，
    /// 顶层卡外投影一发散就被吃掉，看起来像「没压下去」。
    static let underInnerEdgeWidth: CGFloat = 10

    /// 内侧压边阴影的深端颜色（贴顶层卡那一侧）。
    /// N02：深 0.42 → 0.48、浅 0.10 → 0.13，配合加宽后的 10pt 保持压边浓度。
    static func underInnerEdgeColor(isDark: Bool) -> NSColor {
        // R00e：浅色外/内描边提升到 0.14（旧 0.13 在拉开的阶梯上仍偏弱），深色 0.12 由 borderColor 侧给。
        NSColor.black.withAlphaComponent(isDark ? 0.48 : 0.14)
    }

    /// R00e（2026-12-03，Plan 05）：底层卡外描边单一真源。
    /// 浅色 `rgba(15,23,42,0.14)`（不是纯黑，避免在白纸上发脏）/ 深色 `rgba(255,255,255,0.12)`
    /// （深底上白描边才读得出层与层的边界）。旧实现在两处各写一遍 `separatorColor 0.55`，
    /// 深浅两态都靠系统语义色兜底，浅色下几乎看不见。
    static func underBorderColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor.white.withAlphaComponent(0.12)
            : NSColor.black.withAlphaComponent(0.14)
    }

    // MARK: 画布

    /// 深色窗口底 #0C1119 / 浅色 #E7ECF4：卡片必须与画布拉开明度差。
    /// G03B：浅色画布 #E7ECF4 → **#DFE5EE**。原值比卡片只深 6%，整片卡区糊成一块；
    /// 压到 #DFE5EE 后白卡才真正「浮」起来（深色不动，本来就是深底白卡）。
    static func canvasColor(isDark: Bool) -> NSColor {
        isDark
            ? FFDesign.Color.srgb(0.047, 0.067, 0.098, alpha: 1.0)
            : NSColor(hex: "#DFE5EE") ?? FFDesign.Color.srgb(0.874, 0.898, 0.933, alpha: 1.0)
    }

    static func isDark(_ appearance: NSAppearance?) -> Bool {
        let resolved = appearance ?? NSApp.effectiveAppearance
        return resolved.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
/// P0：纯装饰层（顶部高光线等）——永不吃鼠标事件。
final class FFHitTransparentView: NSView {
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// D02：卡片底部主色光晕层（对应设计系统 `--glow-focus-bottom`）。

/// 规范原文是**径向**渐变：`radial-gradient(76% 42% at 50% 100%, accent, cyan 52%, transparent 82%)`
/// —— 中心和底部中点对齐、横向铺满 76% 卡宽、向上收束。早先写成竖直 linear 渐变，
/// 真机上是一条横贯卡底的通栏色带，看起来像「卡片底色没上满」而不是光晕。
/// 这里用 `CAGradientLayer.type = .radial` 复刻：中心 (0.5, 0) 即卡底中点（macOS 层原点在左下），
/// 椭圆半径 = (0.76, 1.0)（横向 76% 卡宽，纵向吃满 64pt 光晕带）。
/// 三停靠点复刻规范的 0 / 52% / 100%：主色 0.16 → 0.055 → 0，避免两停靠点线性衰减出的硬边。
/// 永不吃鼠标事件。
final class FFGlowView: NSView {
    private let gradient = CAGradientLayer()

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = gradient
        gradient.type = .radial
        // 中心在卡底中点：y=0 是底（层坐标不翻转）。
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        // 终点 = 中心 + 半径：横向 76% 卡宽、纵向 100% 光晕带高。
        gradient.endPoint = CGPoint(x: 1.26, y: 1.0)
        gradient.locations = [0, 0.52, 1]
    }

    required init?(coder: NSCoder) {
        fatalError("FFGlowView 不支持 IB 初始化")
    }

    /// 供测试：光晕峰值颜色（径向渐变的中心，即贴底中点）。
    var glowPeakColorForTesting: CGColor? {
        (gradient.colors as? [CGColor])?.first
    }

    /// 供测试：是否径向渐变、且中心落在卡底中点。
    var glowIsRadialAtBottomCenter: Bool {
        gradient.type == .radial
            && abs(gradient.startPoint.x - 0.5) < 0.001
            && gradient.startPoint.y < 0.001
    }

    /// 供测试：外沿必须收成全透明，否则就是给卡片糊了一块色。
    var glowFadesOutward: Bool {
        guard let colors = gradient.colors as? [CGColor], colors.count == 3,
              let outer = NSColor(cgColor: colors[2]) else { return false }
        return outer.alphaComponent == 0
    }

    func setGlowColor(_ color: NSColor, in appearance: NSAppearance) {
        var peak = color.cgColor
        var mid = color.withAlphaComponent(color.alphaComponent * 0.34).cgColor
        var outer = color.withAlphaComponent(0).cgColor
        appearance.performAsCurrentDrawingAppearance {
            peak = color.cgColor
            mid = color.withAlphaComponent(color.alphaComponent * 0.34).cgColor
            outer = color.withAlphaComponent(0).cgColor
        }
        gradient.colors = [peak, mid, outer]
    }
}

/// H03（2026-12-01）：卡片内容区底部羽化层。
///
/// 只做一件事：把「卡片底色」从底部往上渐隐成透明，压住滚动到底的最后一行文字。
/// 用卡片自己的底色（而非白/黑）着色，深浅两态都不会出现色带。永不吃鼠标事件。
///
/// **J02（2026-12-01）已退役为透明层**：设计稿要求彩色缩略图与文件列表直接流经原生
/// Liquid Glass 下方呈现真实折射，64pt 实底遮罩会把滚过底坞的内容提前涂白。
/// 视图与约束全部保留（`installBottomFade` 的 z 序仍是 H07 修复底坞被刷白的关键），
/// 但渐变恒为全透明 —— 相当于「层在、画不出来」。
final class FFBottomFadeView: NSView {
    private let gradient = CAGradientLayer()

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = gradient
        gradient.type = .axial
        // 层坐标不翻转：y=0 是底部。底部 32% 实色，往上收成全透明。
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.locations = [0, 0.68, 1]
        // J02：默认就是全透明，避免首帧（applyAppearance 之前）闪一下实底。
        let clear = NSColor.clear.cgColor
        gradient.colors = [clear, clear, clear]
    }

    required init?(coder: NSCoder) {
        fatalError("FFBottomFadeView 不支持 IB 初始化")
    }

    /// 供测试：羽化层渐变的三停靠点（底实色 → 中段 → 顶部全透明）。
    var fadeColorsForTesting: [CGColor] {
        (gradient.colors as? [CGColor]) ?? []
    }

    /// 供测试：底部实色、顶部收成全透明。
    var fadeIsVerticalBottomOpaque: Bool {
        gradient.type == .axial
            && abs(gradient.startPoint.y) < 0.001
            && abs(gradient.endPoint.y - 1) < 0.001
            && gradient.locations?.count == 3
            && (NSColor(cgColor: fadeColorsForTesting.last ?? NSColor.clear.cgColor)?.alphaComponent ?? 1) == 0
    }

    /// J02：退役羽化层 —— 渐变整体清成透明，层仍在、不再画任何颜色。
    func disableFade() {
        let clear = NSColor.clear.cgColor
        gradient.colors = [clear, clear, clear]
    }

    /// 供测试：羽化层是否已退役为全透明（J02 规格）。
    var fadeIsRetiredTransparent: Bool {
        let colors = fadeColorsForTesting
        guard colors.count == 3 else { return false }
        return colors.allSatisfy { (NSColor(cgColor: $0)?.alphaComponent ?? 1) <= 0.001 }
    }

    func setFadeColor(_ color: NSColor, in appearance: NSAppearance) {
        // 底端用不透明版本：卡片底色本身带 0.90–0.96 的透明度，直接拿它做遮罩
        // 只能压掉 96%，漏字仍会透出来；不透明同色叠在卡片底色上观感完全一致。
        var bottom = color.withAlphaComponent(1).cgColor
        var mid = color.withAlphaComponent(1).cgColor
        var top = color.withAlphaComponent(0).cgColor
        appearance.performAsCurrentDrawingAppearance {
            bottom = color.withAlphaComponent(1).cgColor
            mid = color.withAlphaComponent(1).cgColor
            top = color.withAlphaComponent(0).cgColor
        }
        gradient.colors = [bottom, mid, top]
    }
}

/// H07（2026-12-01）：卡片底部羽化层的落点锚点。
///
/// 真机缺陷：羽化层挂在卡片 `clipContainer` 顶层时，它会把**整条底坞**（态 1 小药丸 /
/// 态 3 主药丸）一起刷成卡片底色 —— 底坞在卡片内容宿主内部深处，羽化层是它的上一层兄弟。
/// 面板容器把「底坞宿主」暴露出来，卡片据此把羽化层插到**底坞之下、列表之上**：
/// 漏字照样被柔化，底坞不再被盖。
protocol FFBottomFadeAnchorProviding: AnyObject {
    /// 羽化层必须落在它的**下面**；返回 nil 表示此刻没有可用的锚点。
    var bottomFadeAnchorView: NSView? { get }
}

/// 一张工作区卡片的身份与标题（卡片流的最小数据单元）。
public struct FFWorkspaceCardModel: Equatable {
    public let id: UUID
    public var kind: FFWorkspaceCardKind
    public var title: String
    public var subtitle: String

    public init(id: UUID = UUID(), kind: FFWorkspaceCardKind, title: String, subtitle: String = "") {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
    }
}

/// 卡片本体：圆角 14、1pt 描边、焦点态强调色 + 底部加权辉光槽。
///
/// 只负责「壳」：内容由调用方塞进 contentHost，避免把文件列表 / 查重 / 设置页耦合进这里。
/// 把动态色按**指定外观**解析成 CGColor。
///
/// `CGColor` 是死值：`NSColor.windowBackgroundColor.cgColor` 在深色外观下拿到的仍是
/// 调用那一刻的解析结果。卡片要把 layer 颜色与 `.labelColor` 这类动态文字色混用，
/// 就必须显式在目标外观下解析，否则真机会出现「白底白字」。
private func ffResolvedCGColor(_ color: NSColor, in appearance: NSAppearance?) -> CGColor {
    var out = color.cgColor
    guard let appearance else { return out }
    appearance.performAsCurrentDrawingAppearance {
        out = color.cgColor
    }
    return out
}

/// D05（2026-11-27）· 卡头双态度量（计划原文：展开 52pt，滚动过 16pt 收起为 36pt）。
enum FFCardHeaderMetrics {
    /// 展开态头高。E00：52 → 58 —— 52pt 里塞「17pt 标题 + 18pt 面包屑」会贴到边，
    /// 真机上标题下沿与路径栏上沿只差 1pt，视觉上像被压扁。
    static let expandedHeight: CGFloat = 58
    /// 紧凑态头高。
    static let compactHeight: CGFloat = 36
    /// 展开态大号标题字号（17 semibold）。
    static let expandedTitleSize: CGFloat = 17
    /// 紧凑态标题字号。
    ///
    /// M4（Plan 09）：13 → **15.5**。设计稿要求「滚动进入紧凑态隐藏面包屑时，
    /// 标题由 13.5pt → 15.5pt 丝滑放大居中呼吸」—— 36pt 单行头里 13pt 标题四周
    /// 全是空档，读作「字变小了、卡变空了」；改成 15.5 后紧凑态反而是标题最清楚的
    static let compactTitleSize: CGFloat = 15.5
    /// 面包屑行高。
    static let breadcrumbHeight: CGFloat = 18
    /// 展开态标题距顶 —— **与四边净空区同源**（Plan 09.4 · P0-7）。
    ///
    /// 旧值是硬写的 8，和 `FFCardStackVisual.safeVerticalInset` 只是恰好相等；
    /// 一旦有人调了净空区（例如 8 → 10），卡头文字就会立刻越界但没人发现。
    /// 现在直接引用同一常量：净空区只有一个真源。
    static var expandedTitleTop: CGFloat { FFCardStackVisual.safeVerticalInset }
    /// E00：展开态左侧图标 16pt（原来 14pt 比标题视觉重心偏小）。
    static let expandedIconSize: CGFloat = 16
    /// E00：紧凑态左侧图标 13pt（跟着 13pt 标题一起缩）。
    static let compactIconSize: CGFloat = 13
    /// E00：面包屑距标题下沿。
    static let breadcrumbTop: CGFloat = 4
    /// E00：卡头左右内边距。
    static let horizontalInset: CGFloat = 10

    // MARK: - Q01（2026-12-03）· 特殊卡单行卡头

    /// 特殊卡卡头内**垂直净空**：固定 42pt 单行，标题居中后上下各留 (42−17)/2 ≈ 12.5pt，
    /// 恒大于 8pt 净空区要求（Plan 09.4 · P0-7 判别式在单测里钉死）。
    ///
    /// 特殊卡头高：固定 42pt 单行。
    ///
    /// 目录卡那套「58pt 两行（标题 + 面包屑）」对工具卡是纯浪费：设置卡 / 插件中心 /
    /// 查重 / 同步 / 标签 / 任务 / 欢迎 / 预览编辑器都没有路径可走，第二行只空着。
    static let specialHeight: CGFloat = 42
    /// 特殊卡标题字号（13.5 semibold）。
    static let specialTitleSize: CGFloat = 13.5
    /// 特殊卡图标尺寸（15pt）。
    static let specialIconSize: CGFloat = 15
    /// 特殊卡副状态字号（11.5）。
    static let specialSubtitleSize: CGFloat = 11.5
}

/// Q01（2026-12-03）：卡头两态。
///
/// - `.folder`：目录卡。58pt 展开（滚动后 36pt 紧凑），左侧文件夹图标 + 目录名 + 项数，
///   第二行面包屑，右侧四枚目录钮（终端 / 分组依据 / 视图 / 更多）。
/// - `.special`：全部非目录卡。固定 42pt 单行，只留 15pt 图标 + 13.5pt 标题 +
///   11.5pt 副状态 + 关闭 ×；面包屑与四枚目录钮一律不出现。
enum FFCardHeaderMode: Equatable {
    case folder
    case special

    /// 该态下的卡头高度（目录卡还要按紧凑态在 58/36 之间切换，见 `applyHeaderState`）。
    var height: CGFloat {
        switch self {
        case .folder: return FFCardHeaderMetrics.expandedHeight
        case .special: return FFCardHeaderMetrics.specialHeight
        }
    }
}

final class FFWorkspaceCardView: NSView, FFRegionAware {

    /// P01（2026-12-03）：卡片本体（含卡头、正文、SwiftUI 工具卡）恒属 .panel，
    /// 彻底阻断点击向上穿透到 FFCardDeckStageView(.window) 被误判为拖窗口。
    var ffRegion: FFRegion { .panel }

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// R1/T2：内层裁切壳。圆角 + masksToBounds 只在它身上，外层只画阴影。
    private let clipContainer = NSView()
    private let headerBar = NSView()
    /// M4（Plan 09）· 卡头与正文之间的**呼吸感微渐隐分割线**。
    ///
    /// 设计稿要求：分割线两端渐隐（不是一条等宽的实线），且列表滚动时自然浮出
    /// 一层极轻的顶部微投影，表达「内容从卡头下方滑过」。这里用 CAGradientLayer
    /// 从中段不透明渐变到两端透明，再叠一条 2pt 高的极淡顶部阴影层。
    private let headerDividerLayer = CAGradientLayer()
    private let headerTopShadowLayer = CAGradientLayer()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    /// R02（2026-12-03，Plan 05）：卡头两枚纯装饰层（图标徽标底 / 项数胶囊底）。
    /// 走 CALayer 而不是 NSView —— 不参与命中、不参与 autolayout，
    /// 既有 `subtitleFrameForTesting` / `headerButtonFramesForTesting` 几何断言零影响。
    private let iconBadgeLayer = CALayer()
    private let subtitlePillLayer = CALayer()
    /// R02：激活钮背后的强调色微胶囊（终端开着 / 分组依据非「无」）。
    private let headerActivePillLayer = CALayer()
    private let lockBadge = NSImageView()
    private let contentHost = NSView()
    /// 空壳卡的占位说明（没被真实内容接管时显示，避免「一张空白卡片」）。
    private let placeholderLabel = NSTextField(labelWithString: "")
    /// P0：顶部 1pt 玻璃高光线（设计系统 `inset 0 1px 0`）。纯装饰，不参与命中测试。
    private let topHighlightLine = FFHitTransparentView()
    /// D02：焦点卡底部主色光晕（只在顶卡可见，命中穿透）。
    private let focusGlowView = FFGlowView()

    // MARK: - N02 · 四层光学材质（2026-12-02）

    /// Layer 0-a：贴地 Contact 影（定边界）。外层 layer 画 Ambient（定高度），
    /// 这一层补「卡片真的落在画布上」的那条硬边；两者都显式 shadowPath。
    private let contactShadowLayer = CALayer()
    /// Layer 0-b：焦点外散射主色 Aura。只有「焦点 + 窗口是 key + 未开增强对比」才点亮。
    private let focusAuraLayer = CALayer()
    /// Layer 0：方向 A 微冷磨砂背板（R01，2026-12-03，Plan 05）。
    ///
    /// **只能是 `NSVisualEffectView`，绝不是 `NSGlassEffectView`** —— Apple HIG 明确禁止
    /// 「玻璃叠玻璃」：卡片内部还浮着卡头胶囊、底坞与工具胶囊这些真 `.glassEffect`，
    /// 卡壳若也用玻璃，内层玻璃的采样会失效、整卡糊成灰块。磨砂只负责给纸面一层
    /// 微冷通透感，真正的液态玻璃质感交给那些悬浮控件。
    private let cardFrostedBackdrop = NSVisualEffectView()
    /// R02（2026-12-03，Plan 05）：卡头四钮的**原生液态玻璃连体胶囊**背板。
    ///
    /// 用 AppKit `NSGlassEffectView(.regular)` 而不是 SwiftUI `.glassEffect`：四枚按钮是
    /// 既有 `NSButton` 实例（大量 `*ForTesting` 断言绑在它们身上），只能由 AppKit 侧
    /// 提供玻璃。它坐在 `headerBar`（不透明卡头面）内，周围没有第二层玻璃，不违反 HIG。
    private var headerClusterGlass: NSView?
    /// H04（Plan 08 · M2）：卡头右侧控件簇由 L3 组件统一托管。
    ///
    /// 只做两件事：① 提供唯一一层玻璃（`FFGlassPillCapsule`，替掉就地手搓的
    /// `NSGlassEffectView`）；② 提供插件药丸槽。四枚既有按钮实例仍留在 `headerCluster` 里 ——
    /// 它们的顺序与 tooltip 被 7 个测试类逐条钉死，搬走就得改断言，那是削弱既有测试。
    /// Q01（Plan 08 · M5）· 巡检探针：卡头右侧动作组（越界扫描取它的右沿）。
    var headerTrailingControlsForQA: NSView? { headerTrailingControls }
    /// Q01 巡检探针：卡片正文裁剪容器（真正会「把内容切掉」的那一层）。
    var contentClipViewForQA: NSView? { clipContainer }

    private(set) lazy var headerTrailingControls = FFCardTrailingControlsView(hosting: [
        terminalButton, groupByButton, viewModeButton, moreButton,
    ])
    /// H04（Plan 08 · M2）：四钮的玻璃胶囊（L4 组件，只取原生玻璃层）。
    private let headerClusterCapsule = FFGlassPillCapsule()
    /// M6（Plan 09.1）· 卡头「文件夹操作簇」（新建文件夹 / 详细信息 / 分享）。
    ///
    /// 按设计稿 `.pill-group` 独立成组：宽卡是 24pt 连体胶囊装三枚 22pt 图标钮，
    /// 中卡收成 1 枚单钮（点开弹同一组操作），窄卡整簇让位给「更多 ⋯」。
    /// 挂点在插件簇与四钮簇之间 —— 四钮簇的成员与顺序被 7 个测试类逐条断言，
    /// 本轮不重排它们，只把操作簇作为**新增的独立组**接进同一行。
    private let folderOpsCluster = FFCardFolderOpsCluster()
    /// S03（2026-12-04，Plan 06）测试钩子：四钮玻璃胶囊在卡头坐标系里的 frame。
    /// 供断言「未锁定时右沿落在 -10pt，与左侧 10pt 内缩镜像」。
    var headerClusterFrameForTesting: CGRect { headerCluster.frame }
    var headerBarWidthForTesting: CGFloat { headerBar.bounds.width }
    /// S03 测试钩子：三层装饰（图标徽标 / 项数胶囊 / 激活态微胶囊）的显隐。
    var decorationHiddenForTesting: (icon: Bool, subtitle: Bool, activePill: Bool) {
        (iconBadgeLayer.isHidden, subtitlePillLayer.isHidden, headerActivePillLayer.isHidden)
    }
    /// S03（2026-12-04，Plan 06）：四钮容器两套互斥右锚。
    ///
    /// 旧实现只有一条死锚（lockBadge.leading - 6 = -28pt），未锁定时锁标虽隐藏但
    /// 约束照算，四钮胶囊于是在右侧白空 18pt。改成按 isLocked 切换：未锁定贴右沿 -14
    /// （胶囊外扩 4pt → 玻璃右沿 -10，与左侧 10pt 内缩镜像），锁定才让位锁标。
    private var headerClusterTrailingUnlocked: NSLayoutConstraint!
    private var headerClusterTrailingLocked: NSLayoutConstraint!
    /// Layer 1：纸面顶→底梯度（插在 clipContainer 最底层，业务内容之上不可见它）。
    private let surfaceSheenLayer = CAGradientLayer()
    /// Layer 2：1pt 连续内描边（CAGradientLayer + CAShapeLayer 蒙版），替代旧 1px 直线高光。
    private let specularRimLayer = CAGradientLayer()
    private let specularRimMask = CAShapeLayer()
    /// 窗口是否处于 key 状态（失焦时整卡光学衰减 ~40%，Aura 关闭）。
    private var windowIsKey = true
    private var windowObservers: [NSObjectProtocol] = []
    /// H03：内容区底部羽化层（压住滚动到底时漏出的最后一行文字）。
    private let bottomFadeView = FFBottomFadeView()
    /// H07：羽化层当前挂在哪个宿主上（裸卡片 = clipContainer；接管的卡片 = 面板容器）。
    private weak var bottomFadeHost: NSView?
    /// H07 残留①：羽化层的底边约束（终端抽屉抬起底坞时必须同步抬起它）。
    private var bottomFadeBottomConstraint: NSLayoutConstraint?

    /// H07 残留①：羽化层随终端抽屉抬起的高度。
    ///
    /// 终端抽屉打开后底坞整体上移 `terminalDrawerHeight`（136pt），羽化层如果仍贴卡底，
    /// 底坞与终端顶栏之间会露出半行日期文字。这里直接取契约常量，和底坞抬升同源。
    static func bottomFadeLift(terminalOpen: Bool) -> CGFloat {
        terminalOpen ? FFDockLayoutContract.terminalDrawerHeight : 0
    }
    /// H07：羽化层自己的四条约束（换宿主时必须整体重挂）。
    private var bottomFadeConstraints: [NSLayoutConstraint] = []

    // MARK: - D05 · 卡头双态（大号标题 + 可点击面包屑路径栏）

    /// 卡头高度约束（展开 52 / 紧凑 36 之间动画）。
    private var headerHeightConstraint: NSLayoutConstraint!
    /// 展开态：标题贴顶；紧凑态：标题居中。两者互斥激活。
    private var titleTopConstraint: NSLayoutConstraint!
    private var titleCenterConstraint: NSLayoutConstraint!
    /// D05 紧凑态：副标题与标题同一行（右侧），避免 36pt 头里叠字。
    private var subtitleInlineLeading: NSLayoutConstraint!
    private var subtitleInlineCenter: NSLayoutConstraint!
    /// Q01：标题 / 副标题的右边界。目录卡让位给最左的终端钮；特殊卡让位给关闭钮
    /// （特殊卡没有那四枚目录钮，用终端钮当边界会白扔掉 100pt 宽度）。
    private var titleTrailingToFolderButtons: NSLayoutConstraint!
    private var titleTrailingToCloseButton: NSLayoutConstraint!
    private var subtitleTrailingToFolderButtons: NSLayoutConstraint!
    private var subtitleTrailingToCloseButton: NSLayoutConstraint!
    /// 展开态（仅非目录工具卡）：副标题独占第二行，贴标题左沿、压在大标题下方。
    private var subtitleColumnLeading: NSLayoutConstraint!
    private var subtitleColumnTop: NSLayoutConstraint!
    /// E00：图标尺寸与三枚右侧控件的纵向锚点都跟着标题走，不再是「卡头中心」。
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    /// 卡头内的可点击面包屑路径栏（复用面板工具栏那套分段点击 + 右键菜单）。
    let breadcrumbBar = BreadcrumbBar()
    /// 点击面包屑任意层级后的跳转出口（由卡片舞台转发给面板导航）。
    var onBreadcrumbSelect: ((String) -> Void)?
    /// M4（Plan 09）· 单击卡头标题原地重命名：把新名字上抛给 L1（由它走真实改名链路）。
    /// 系统 / 受保护目录由卡片自己拦下，不上抛 —— 用户拿不到「点了能改但改不了」的错觉。
    var onRenameTitle: ((String) -> Void)?
    /// M4（Plan 09）· 面包屑空白处双击 / ⌘⇧G → 请求把面包屑换成路径输入框。
    var onRequestPathEdit: (() -> Void)?
    /// 当前是否紧凑态（滚动超过 16pt）。
    private(set) var isCompactHeader = false
    /// 本卡是否为目录卡（决定面包屑是否出现）。
    private var showsBreadcrumb = false
    /// 卡 id：舞台据此把滚动事件路由到正确的卡。
    private(set) var cardID: UUID?

    // MARK: - P4 · 卡头三枚极简图标钮（仅 .folder 卡）

    /// H04：内置终端开关（SF `terminal`）。此前全界面没有任何终端可见入口 ——
    /// 功能一直在（⌘' 与菜单可开），但用户根本不知道它存在。
    let terminalButton = NSButton()
    /// 列表 / 网格切换（square.grid.2x2 ↔ list.bullet）。
    let viewModeButton = NSButton()
    /// 更多目录操作菜单（ellipsis）。
    let moreButton = NSButton()
    /// Q01（2026-12-03）：分组依据重新独立成钮（插在终端与视图切换之间）。
    ///
    /// J01 曾把它塞进「更多」子菜单，代价是「当前按什么分组」在卡头上完全不可见 ——
    /// 用户看到分组标题却找不到开关，还得先点开菜单才知道自己开过。计划 Q01 把它恢复为
    /// 常驻钮：非「无」时整枚钮染强调色，一眼可读当前状态。
    let groupByButton = NSButton()
    /// Q01：特殊卡（非目录卡）的单行卡头右上角关闭钮。目录卡沿用顶栏药丸关闭，不重复。
    private let closeButton = NSButton()
    /// Q04（2026-12-03）：四枚目录钮的容器。
    ///
    /// 为什么要把它们包起来：内置终端是可停用插件，停用后 `terminalButton` 必须整体消失；
    /// 若标题右边界仍锚在终端钮上，钮一隐藏（`isHidden` 只影响绘制、约束照算）就会留出一整枚
    /// 24pt 的空洞。把边界改锚到容器，容器宽度随可见子钮自适应，标题就能干净地顶到最右那枚。
    private let headerCluster = NSStackView()
    /// 四个回调，由 MainWindowController 接线到真实动作。
    var onToggleTerminal: (() -> Void)?
    var onToggleViewMode: (() -> Void)?
    var onShowMoreMenu: ((NSView) -> Void)?
    /// M6（Plan 09.1）：卡头「文件夹操作簇」三枚动作（宽卡胶囊 / 中卡单钮菜单共用）。
    var onRequestNewFolder: (() -> Void)?
    var onRequestShowInfo: (() -> Void)?
    var onRequestShare: (() -> Void)?
    /// Q01：分组依据钮 → 由窗口控制器弹该卡所属面板的五档菜单。
    var onShowGroupByMenu: ((NSView) -> Void)?
    /// Q01：特殊卡关闭钮 → 关掉这张卡对应的标签（复用 closePill 收口）。
    var onRequestClose: (() -> Void)?
    /// H04（Plan 08 · M2）：插件药丸里点了某插件 / 点了「管理插件中心…」。
    /// 卡本身不认识窗口，一律上抛给 L1 接线。
    var onHeaderPluginAction: ((String) -> Void)?
    var onRequestManagePlugins: (() -> Void)?
    private var cardKind: FFWorkspaceCardKind?

    /// Q01：卡头态。目录卡走 `.folder`（58/36 双态 + 四钮），其余一律 `.special`（42pt 单行）。
    private(set) var headerMode: FFCardHeaderMode = .folder
    /// 供测试读取。
    var headerModeForTesting: FFCardHeaderMode { headerMode }

    /// R09（2026-12-03，Plan 05）测试钩子：卡壳是否挂着方向 A 微冷磨砂背板。
    /// 供测试断言「有磨砂 / 且不是 NSGlassEffectView」（玻璃叠玻璃是 HIG 硬禁）。
    var frostedBackdropForTesting: NSView? { cardFrostedBackdrop }

    /// R09：卡头四钮背后的连体玻璃胶囊（目录卡才有；特殊卡 / 紧凑态为 nil 或隐藏）。
    var headerClusterGlassForTesting: NSView? { headerClusterGlass }

    /// Q01：当前分组维度（none / kind / date / size / tag）——决定分组钮是否高亮。
    var groupBy: String = "none" {
        didSet {
            guard oldValue != groupBy else { return }
            updateGroupByIcon()
        }
    }

    /// 内容宿主：调用方把真实内容视图加进来。
    var contentView: NSView { contentHost }

    var isFocused: Bool = false { didSet { applyAppearance() } }
    var isLocked: Bool = false { didSet { applyAppearance() } }

    /// G03B：卡片当前视图模式 —— 决定第一枚按钮画「切到网格」还是「切到列表」。
    /// 图标必须反映**下一步动作**（访达同款），否则点完图标不变会让人以为没生效。
    var viewMode: ViewMode = .list {
        didSet { guard oldValue != viewMode else { return }; updateViewModeIcon() }
    }

    /// H04：本卡所属面板的终端抽屉是否打开 —— 打开时终端钮亮成强调色（激活态）。
    var isTerminalOpen: Bool = false {
        didSet {
            guard oldValue != isTerminalOpen else { return }
            updateTerminalIcon()
            // H07 残留①：底坞被终端抽屉抬起时，羽化层必须同步抬起，否则两者之间漏字。
            bottomFadeBottomConstraint?.constant = -Self.bottomFadeLift(terminalOpen: isTerminalOpen)
            needsLayout = true
        }
    }

    private func updateViewModeIcon() {
        let name: FFIconName = viewMode == .list ? .grid2x2 : .list
        viewModeButton.image = FFIcon.template(name, size: 12)
        viewModeButton.toolTip = viewMode == .list ? "切换到图标视图" : "切换到列表视图"
    }

    /// N00（2026-12-02）：卡头项数改由**实时面板状态**驱动。
    ///
    /// 卡头副标题此前只读 `tab.state.files.count`（标签快照），而底坞读的是
    /// `PaneViewModel.state.files.count`（活状态）。两者在「换绑容器 / 正在加载 /
    /// 刚导航完还没写回快照」的窗口里会分叉 —— 真机实测同一张卡左边写「6 项」、
    /// 底坞写「46 项」。这里给舞台一个直接改副标题的入口，由 `handOffPaneContainers`
    /// 在绑定时按活状态回填，保证卡头与底坞同源。
    func applyLiveSubtitle(_ subtitle: String) {
        guard subtitleLabel.stringValue != subtitle else { return }
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        superview?.layoutSubtreeIfNeeded()
    }

    /// 供测试读取。
    var titleText: String { titleLabel.stringValue }
    /// N00 测试钩子：卡头副标题（项数）。
    var subtitleText: String { subtitleLabel.stringValue }
    var headerHeight: CGFloat { headerHeightConstraint?.constant ?? FFCardHeaderMetrics.expandedHeight }

    /// D05：供测试读取当前标题字号与面包屑可见性。
    var headerTitleFontSizeForTesting: Double { Double(titleLabel.font?.pointSize ?? 0) }
    /// D05 测试钩子：紧凑态副标题是否已挪到标题右侧（防止 36pt 头里叠字）。
    var subtitleInlineForTesting: Bool { subtitleInlineLeading.isActive }
    /// D05 测试钩子：副标题左沿相对标题右沿的间距（正数=不重叠）。
    var subtitleGapForTesting: CGFloat {
        subtitleLabel.frame.minX - titleLabel.frame.maxX
    }
    /// S03 测试钩子：副标题内联约束的**常量**（契约本身，不受 autolayout 取整影响）。
    var subtitleInlineLeadingConstantForTesting: CGFloat { subtitleInlineLeading?.constant ?? 0 }
    /// E00 测试钩子：项数是否压到了面包屑上（两矩形相交即为真缺陷）。
    var subtitleOverlapsBreadcrumbForTesting: Bool {
        guard !breadcrumbBar.isHidden, !subtitleLabel.isHidden else { return false }
        return subtitleLabel.frame.intersects(breadcrumbBar.frame)
    }
    /// E00 测试钩子：面包屑右沿是否顶到卡右沿 12pt 处（不再被三枚按钮截断）。
    var breadcrumbTrailingGapForTesting: CGFloat {
        headerBar.bounds.width - breadcrumbBar.frame.maxX
    }
    var expandedIconSizeForTesting: CGFloat { iconWidthConstraint?.constant ?? 0 }
    var breadcrumbVisibleForTesting: Bool { !breadcrumbBar.isHidden }
    var breadcrumbPathForTesting: String { breadcrumbBar.path }
    var cardIDForTesting: UUID? { cardID }
    /// Plan 09 · M6 巡检探针：卡片种类（判「这是不是目录卡」）。
    var cardKindForQA: FFWorkspaceCardKind? { cardKind }
    var breadcrumbBarForTesting: BreadcrumbBar { breadcrumbBar }

    /// R1/T2 测试钩子：内层裁切壳（圆角 + masksToBounds 只挂在它身上）。
    var clipContainerForTesting: NSView? { clipContainer }

    // MARK: - 卡头拖拽（v0.8.1 Task 1.3）

    /// 拾起态（0.95 缩放 + -0.6 度倾斜），由卡片栈控制器驱动。
    private(set) var isLifted = false
    var onHeaderDragBegan: ((NSPoint) -> Void)?
    var onHeaderDragMoved: ((NSPoint) -> Void)?
    var onHeaderDragEnded: ((NSPoint) -> Void)?
    private var headerDragging = false
    /// P1：这一次按住是否真的拖动过（>= 拖拽阈值）。
    /// 没有它就分不清「点一下卡头」与「拖起来又放回」——松手会被当成拖拽结束直接 return，
    /// 于是单击卡头切不到那张卡（真机症状：点卡头没反应）。
    private var headerDragMoved = false
    /// 卡头位移超过这个距离才算拖拽（与落点判定无关，只用于区分点击）。
    private let headerDragClickSlop: CGFloat = 8
    private var headerDragOrigin: NSPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    override var isOpaque: Bool { false }

    private func setupUI() {
        // R1/T2：双层壳。外层只负责阴影 —— masksToBounds 必须为 false，
        // 否则 CoreAnimation 会把同一个 layer 的阴影一起裁光（「卡片没有阴影」的根因）；
        // 内层 clipContainer 只负责圆角裁切（masksToBounds = true），职责不混。
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        translatesAutoresizingMaskIntoConstraints = false

        clipContainer.wantsLayer = true
        clipContainer.layer?.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        clipContainer.layer?.masksToBounds = true
        clipContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clipContainer)

        // N02 Layer 0：Contact / Aura 两层影挂在外层（masksToBounds == false），
        // 插到最底下，保证任何子视图都不会把它们当背景盖住。
        contactShadowLayer.masksToBounds = false
        contactShadowLayer.shadowPath = FFCardOptics.shadowPath(in: bounds)
        layer?.insertSublayer(contactShadowLayer, at: 0)
        focusAuraLayer.masksToBounds = false
        focusAuraLayer.shadowPath = FFCardOptics.shadowPath(in: bounds)
        layer?.insertSublayer(focusAuraLayer, at: 0)

        // R01 Layer 0：磨砂背板垫在 clipContainer **之下**（不是里面）——
        // clipContainer 里的纸面梯度（alpha 0.74–0.86）半透明地压在磨砂上，
        // 磨砂这才透得上来；若塞进 clipContainer，它自己会盖住梯度层。
        // 圆角与裁切必须独立给（外层 masksToBounds == false 是阴影需要）。
        cardFrostedBackdrop.material = .underWindowBackground
        cardFrostedBackdrop.blendingMode = .withinWindow
        cardFrostedBackdrop.state = .active
        cardFrostedBackdrop.translatesAutoresizingMaskIntoConstraints = false
        cardFrostedBackdrop.wantsLayer = true
        cardFrostedBackdrop.layer?.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        cardFrostedBackdrop.layer?.cornerCurve = .continuous
        cardFrostedBackdrop.layer?.masksToBounds = true
        addSubview(cardFrostedBackdrop, positioned: .below, relativeTo: clipContainer)
        NSLayoutConstraint.activate([
            cardFrostedBackdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardFrostedBackdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardFrostedBackdrop.topAnchor.constraint(equalTo: topAnchor),
            cardFrostedBackdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // N02 Layer 1：纸面梯度必须垫在 clipContainer 的最底层 —— 业务内容在它之上，
        // 否则文件列表的透明行会直接透出画布色。
        surfaceSheenLayer.startPoint = CGPoint(x: 0.5, y: 1)
        surfaceSheenLayer.endPoint = CGPoint(x: 0.5, y: 0)
        surfaceSheenLayer.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        clipContainer.layer?.insertSublayer(surfaceSheenLayer, at: 0)
        // M4（Plan 09）：分割线 + 顶部微投影挂在卡片裁剪壳上（不是 headerBar 内），
        // 这样它压住正文首行、随内容滚动自然显现，且不会被卡头高度动画带着抖。
        headerDividerLayer.startPoint = CGPoint(x: 0, y: 0.5)
        headerDividerLayer.endPoint = CGPoint(x: 1, y: 0.5)
        headerDividerLayer.isHidden = true
        clipContainer.layer?.addSublayer(headerDividerLayer)
        headerTopShadowLayer.startPoint = CGPoint(x: 0, y: 1)
        headerTopShadowLayer.endPoint = CGPoint(x: 0, y: 0)
        headerTopShadowLayer.isHidden = true
        clipContainer.layer?.addSublayer(headerTopShadowLayer)

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.wantsLayer = true
        // T00c（Plan 07）· 卡头必须自己裁切。
        //
        // 真机缺陷：标题缩小到 36pt 的过渡期里，按 58pt 坐标摆放的图标徽标 / 项数胶囊 /
        // 四钮会在动画若干帧内越出卡头下沿，肉眼就是「卡头上面露出一条组件边缘」。
        // 显隐虽然由 layoutHeaderDecorations 的 hide 分支管，但 CALayer 的隐式动画、
        // 以及 headerBar 高度约束先变、布局后到的中间帧，都会漏出去。从容器处裁掉最稳。
        headerBar.layer?.masksToBounds = true
        // R02：两枚装饰层压到 headerBar 最底层（at: 0），永远在图标 / 标题 / 按钮之下。
        headerBar.layer?.insertSublayer(iconBadgeLayer, at: 0)
        headerBar.layer?.insertSublayer(subtitlePillLayer, at: 0)
        headerBar.layer?.insertSublayer(headerActivePillLayer, at: 0)
        clipContainer.addSubview(headerBar)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        headerBar.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = FFDesign.Font.system(FFCardHeaderMetrics.expandedTitleSize, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        // M4（Plan 09）：单击标题 → 原地重命名（与访达一致）。
        // 用 gesture 而不是可编辑 NSTextField：标题在 99% 时间里必须是「标签」，
        // 常驻可编辑会让整张卡吃掉键盘焦点（空格 QuickLook / 方向键全失效）。
        titleLabel.isSelectable = false
        let titleClick = NSClickGestureRecognizer(target: self, action: #selector(handleTitleClick))
        titleLabel.addGestureRecognizer(titleClick)
        headerBar.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = FFDesign.Text.xs
        subtitleLabel.textColor = .tertiaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        headerBar.addSubview(subtitleLabel)

        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false
        breadcrumbBar.isHidden = true
        breadcrumbBar.delegate = self
        // M4（Plan 09）：面包屑空白处双击 → 原地路径输入（上抛给 L1 走「前往文件夹」）。
        breadcrumbBar.onRequestPathEdit = { [weak self] in
            self?.onRequestPathEdit?()
        }
        headerBar.addSubview(breadcrumbBar)

        lockBadge.translatesAutoresizingMaskIntoConstraints = false
        lockBadge.image = FFIcon.template(.lockFill, size: 11)
        lockBadge.contentTintColor = .systemOrange
        lockBadge.isHidden = true
        headerBar.addSubview(lockBadge)

        // P03-2（2026-12-03）：旧直线高光**永不参与绘制**。
        // 卡片顶部现在是 N02 的 `specularRimLayer` —— 沿羊角螺线连续曲率画的一圈 1pt
        // 内描边高光，肩部弧线自然收束；而这条 1pt 直线横在 14pt 圆角顶端，
        // 在两侧肩部会直接切出两条生硬的直线断头，真机上读作「卡片被贴了一条胶带」。
        // 保留属性与约束（旧测试仍引用 `topHighlightForTesting`），只隐藏 + 清色。
        topHighlightLine.translatesAutoresizingMaskIntoConstraints = false
        topHighlightLine.wantsLayer = true
        topHighlightLine.isHidden = true
        clipContainer.addSubview(topHighlightLine)

        // P4：卡头无边框 SF Symbol 图标钮，24×24，间距 4。
        // H04：最左补一枚「内置终端」——此前终端只能靠 ⌘' 或菜单唤起，界面上没有入口。
        // Q01（2026-12-03）：恢复为四钮（>_ 终端 / 分组依据 / ⊞≣ 视图 / … 更多）。
        // Q04：四钮容器用原生 NSStackView —— 停用某个插件时调 setVisibilityPriority(.notVisible)
        // 就能让该钮真正退出布局（isHidden 只是不绘制，约束照算，会留一整枚空洞）。
        headerCluster.orientation = .horizontal
        headerCluster.alignment = .centerY
        headerCluster.spacing = 4
        headerCluster.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerCluster)

        // R02：连体玻璃胶囊垫在四钮之下（同一坐标系，四边各外扩 4pt / 上下 2pt）。
        // 高 28pt 与 `FFCardGlassKit.capsuleGroupHeight` 同源，圆角 14pt = 高度一半。
        //
        // H04（Plan 08 · M2）：胶囊改由 L3 组件 `FFCardTrailingControlsView` 提供
        // （它内部用 `FFGlassPillCapsule`，与 `FFGlassOrbButton` 同源口径）。
        // 四枚既有按钮以 **hosted** 方式交给该组件托管：组件不改按钮实例、不改顺序，
        // 只负责「插件药丸 + 统一玻璃」，因此 7 个测试类的四钮断言零改动。
        // H04（Plan 08 · M2）：胶囊本体改用 L4 组件 `FFGlassPillCapsule`（统一降透明回退 +
        // 连续曲率 + 投影），但**只取它的原生玻璃层**对外暴露给 `headerClusterGlassForTesting`，
        // 既有断言「必须是原生 NSGlassEffectView」因此零改动。
        if #available(macOS 26.0, *) {
            headerClusterCapsule.showsBackdrop = false
            headerBar.addSubview(headerClusterCapsule, positioned: .below, relativeTo: headerCluster)
            NSLayoutConstraint.activate([
                headerClusterCapsule.leadingAnchor.constraint(equalTo: headerCluster.leadingAnchor, constant: -4),
                headerClusterCapsule.trailingAnchor.constraint(equalTo: headerCluster.trailingAnchor, constant: 4),
                headerClusterCapsule.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
                headerClusterCapsule.heightAnchor.constraint(equalToConstant: FFCardGlassKit.capsuleGroupHeight),
            ])
            headerClusterGlass = headerClusterCapsule.nativeGlassForTesting ?? headerClusterCapsule
        }

        for (button, icon, tip) in [(terminalButton, FFIconName("terminal"), "内置终端 (⌘')"),
                                    (groupByButton, FFIconName.groupBy, "分组依据"),
                                    (viewModeButton, FFIconName("view-grid"), "切换图标 / 列表视图"),
                                    (moreButton, FFIconName("ellipsis"), "更多操作")] {
            button.isBordered = false
            button.bezelStyle = .inline
            button.imagePosition = .imageOnly
            button.setButtonType(.momentaryChange)
            button.image = FFIcon.template(icon, size: 12)
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = tip
            button.target = self
            button.translatesAutoresizingMaskIntoConstraints = false
            button.isHidden = true
            headerCluster.addArrangedSubview(button)
        }
        // H04（Plan 08 · M2）：插件药丸槽挂在四钮**左侧**，与四钮同高同基线。
        // 它的拼图钮是「卡头插件」的唯一收纳入口；固定清单来自 H01 的持久化。
        // M6（Plan 09.1）：操作簇接在插件簇与四钮簇之间，同高同基线。
        folderOpsCluster.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(folderOpsCluster)
        folderOpsCluster.onNewFolder = { [weak self] in self?.onRequestNewFolder?() }
        folderOpsCluster.onShowInfo = { [weak self] in self?.onRequestShowInfo?() }
        folderOpsCluster.onShare = { [weak self] in self?.onRequestShare?() }
        // Plan 09.4 · P0-3：补齐「垂直共线 + 固定高度」两条约束。
        //
        // 缺陷现场（11/12/20–24/29–31 组真机）：每一张中/宽目录卡的面包屑行中右方，
        // 都有一枚 `[📁+]`（或 `[📁+ ⓘ ⬆]`）胶囊压在水平分割线上，与第一行四钮错层。
        // 根因：这里只给了 `trailing` 一条约束，`centerY` / `height` 全靠 Auto Layout
        // 猜 —— 没有垂直锚点就落在 headerBar 底边 y = 0，正好骑在面包屑分割线上。
        NSLayoutConstraint.activate([
            folderOpsCluster.trailingAnchor.constraint(equalTo: headerCluster.leadingAnchor, constant: -6),
            folderOpsCluster.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
            folderOpsCluster.heightAnchor.constraint(equalToConstant: FFCardFolderOpsCluster.Metrics.height),
        ])
        headerTrailingControls.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTrailingControls)
        NSLayoutConstraint.activate([
            // 操作簇存在时，插件簇让位到它的左侧；三者共用同一条中线。
            headerTrailingControls.trailingAnchor.constraint(equalTo: folderOpsCluster.leadingAnchor, constant: -6),
            headerTrailingControls.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
            headerTrailingControls.heightAnchor.constraint(equalToConstant: 28),
            headerTrailingControls.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
        ])
        headerTrailingControls.onPluginAction = { [weak self] pluginID in
            self?.handleHeaderPluginAction(pluginID)
        }
        headerTrailingControls.onManagePlugins = { [weak self] in
            self?.onRequestManagePlugins?()
        }
        headerTrailingControls.onPinnedListChanged = { [weak self] in
            self?.headerTrailingControls.reloadPinnedPlugins()
        }

        // Q01：特殊卡右上角关闭钮。与目录四钮同一套极简图标钮样式，单独 addSubview。
        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.imagePosition = .imageOnly
        closeButton.setButtonType(.momentaryChange)
        closeButton.image = FFIcon.template(.x, size: 12)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "关闭卡片"
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.isHidden = true
        headerBar.addSubview(closeButton)

        updateViewModeIcon()
        updateGroupByIcon()
        terminalButton.action = #selector(handleTerminal)
        groupByButton.action = #selector(handleGroupBy)
        viewModeButton.action = #selector(handleViewMode)
        moreButton.action = #selector(handleMoreMenu)

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.addSubview(contentHost)

        // D02：底部主色光晕必须压在 contentHost 之上 —— 早先它先被 addSubview，
        // 文件列表的不透明底把它整条盖住，真机上「焦点卡有光晕」等于不存在。
        // 由 clipContainer 的圆角裁切收边，hitTest 恒 nil 不吃事件。
        focusGlowView.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.addSubview(focusGlowView, positioned: .above, relativeTo: contentHost)

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.font = FFDesign.Text.caption
        placeholderLabel.textColor = .tertiaryLabelColor
        placeholderLabel.alignment = .center
        placeholderLabel.maximumNumberOfLines = 3
        placeholderLabel.lineBreakMode = .byWordWrapping
        placeholderLabel.stringValue = "点按此卡切到该标签"
        clipContainer.addSubview(placeholderLabel, positioned: .above, relativeTo: contentHost)

        // H03：底部羽化层压在光晕之上、占位文字之下 —— 它只是「卡片底色」的一段渐隐，
        // 不能盖住「点按此卡切到该标签」这类占位提示，也不能吃任何鼠标事件。
        // H07：宿主由 `installBottomFade(in:)` 决定 —— 卡片被面板容器接管后必须插到
        // 底坞**之下**，否则 64pt 羽化层会把态 1/态 3 的整条底坞刷成卡片底色。
        bottomFadeView.translatesAutoresizingMaskIntoConstraints = false
        installBottomFade(in: clipContainer, below: nil)

        // N02 Layer 2：1pt 连续内描边必须压在业务内容之上、底坞之下。
        // 它没有自己的 NSView，直接作为 clipContainer 的顶层 sublayer 存在，
        // 每次 layout 时重新 addSublayer 一次即可保证它始终在最上面。
        specularRimLayer.mask = specularRimMask
        specularRimLayer.startPoint = CGPoint(x: 0, y: 1)
        specularRimLayer.endPoint = CGPoint(x: 1, y: 0)
        specularRimMask.fillColor = nil
        specularRimMask.lineWidth = 1
        specularRimMask.strokeColor = NSColor.white.cgColor
        clipContainer.layer?.addSublayer(specularRimLayer)

        // D05：头高与标题纵向位置都是可切换约束，必须先建好再进 activate。
        headerHeightConstraint = headerBar.heightAnchor.constraint(
            equalToConstant: FFCardHeaderMetrics.expandedHeight)
        titleTopConstraint = titleLabel.topAnchor.constraint(
            equalTo: headerBar.topAnchor, constant: FFCardHeaderMetrics.expandedTitleTop)
        titleCenterConstraint = titleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor)
        // S03（2026-12-04，Plan 06）：6 → 12。
        // 旧值 6 与 subtitlePillLayer 的「向左外扩 6pt」精确抵消，视觉净间距 = 0，
        // 真机上 `Documents空` 直接粘成一串。12 让胶囊左沿距标题右沿留 6pt 呼吸，
        // 同时守住两条既有断言：subtitleGapForTesting > 0 与长标题用例的 gap > 7.4。
        subtitleInlineLeading = subtitleLabel.leadingAnchor.constraint(
            equalTo: titleLabel.trailingAnchor, constant: 12)
        subtitleInlineCenter = subtitleLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor)
        subtitleColumnLeading = subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor)
        subtitleColumnTop = subtitleLabel.topAnchor.constraint(
            equalTo: titleLabel.bottomAnchor, constant: 2)
        // S03：四钮容器的两套右锚（互斥激活，由 applyAppearance 按 isLocked 切换）。
        headerClusterTrailingUnlocked = headerCluster.trailingAnchor.constraint(
            equalTo: headerBar.trailingAnchor, constant: -14)
        headerClusterTrailingLocked = headerCluster.trailingAnchor.constraint(
            equalTo: lockBadge.leadingAnchor, constant: -10)
        // Q01：标题 / 副标题右边界两套 —— 目录卡让位给四钮，特殊卡让位给关闭钮。
        // Q04：右边界锚到四钮容器（不是终端钮）—— 终端插件停用后不留空洞。
        // H04（Plan 08 · M2）：插件药丸挂在四钮**左侧**，标题/副标题的右边界因此再退一格，
        // 锚到整簇的 leading（`headerTrailingControls`）—— 否则长目录名会压到拼图钮上。
        titleTrailingToFolderButtons = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: headerTrailingControls.leadingAnchor, constant: -6)
        titleTrailingToCloseButton = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6)
        subtitleTrailingToFolderButtons = subtitleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: headerTrailingControls.leadingAnchor, constant: -8)
        subtitleTrailingToCloseButton = subtitleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8)
        iconWidthConstraint = iconView.widthAnchor.constraint(
            equalToConstant: FFCardHeaderMetrics.expandedIconSize)
        iconHeightConstraint = iconView.heightAnchor.constraint(
            equalToConstant: FFCardHeaderMetrics.expandedIconSize)

        NSLayoutConstraint.activate([
            clipContainer.topAnchor.constraint(equalTo: topAnchor),
            clipContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            clipContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            clipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            topHighlightLine.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            topHighlightLine.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor, constant: 1),
            topHighlightLine.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor, constant: -1),
            topHighlightLine.heightAnchor.constraint(equalToConstant: FFCardSurface.topHighlightHeight),

            focusGlowView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            focusGlowView.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            focusGlowView.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),
            focusGlowView.heightAnchor.constraint(equalToConstant: FFCardSurface.focusGlowHeight),


            // Plan 09.4 · P0-7：卡头**背景**保持满宽（它要铺满卡片表面、挡住下层面板光晕），
            // 但卡头**内容**必须整体落在四边净空区内 —— 这一条由下面三件事共同保证，
            // 并由 `FFPlan094DefectRemediationTests` 逐条钉死（不许再退回贴边）：
            //   ① 横向：iconView.leading = headerBar.leading + horizontalInset(10)，
            //      四钮 / 关闭钮 / 锁标的 trailing 内缩同为 10（右侧胶囊外扩 4 后恰好齐平）；
            //   ② 纵向顶部：展开态 titleTop = expandedTitleTop = safeVerticalInset(8)；
            //      紧凑 36 / 特殊 42 单行头居中后单侧余量 (36−15.5)/2 ≈ 10.25 / (42−13.5)/2 ≈ 14.25；
            //   ③ 纵向底部：正文容器 `contentHost.bottom = clipContainer.bottom − safeVerticalInset`。
            headerBar.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            // D05：头高在 52（展开）/ 36（紧凑）之间动画，由 setCompactHeader 驱动。
            headerHeightConstraint,

            // E00：图标与三枚右侧控件都对齐「标题中线」，不再各自居中于卡头 ——
            // 58pt 里卡头中线比标题中线低 4pt，旧写法上图标看着比标题沉下去。
            iconView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor,
                                              constant: FFCardHeaderMetrics.horizontalInset),
            iconView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),

            // G03B 真缺陷：副标题（`2 项`）原来锚在 lockBadge 上，长目录名把项数顶进
            // `⊞` 按钮里变成 `2⊞`。改为让位给**最左那枚按钮**（viewModeButton），
            // 并保留 8pt 安全间距 —— 任意超长标题都只截断自己。
            // Q01：右边界两套约束互斥激活（目录卡 → 终端钮，特殊卡 → 关闭钮）。
            titleTrailingToFolderButtons,
            subtitleTrailingToFolderButtons,

            lockBadge.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            lockBadge.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            lockBadge.widthAnchor.constraint(equalToConstant: 12),
            lockBadge.heightAnchor.constraint(equalToConstant: 12),

            // Q04：四钮收进 NSStackView，顺序即计划原文（终端 / 分组依据 / 视图切换 / 更多）。
            // 单枚 24×24 由下面的宽高约束钉死，间距由 stack 的 spacing 统一管。
            // 停用的内置插件让对应钮退出布局，容器宽度自动收缩，标题右边界随之跟上。
            //
            // S03（2026-12-04，Plan 06）：右沿改成**两套互斥约束**。
            // 旧写法死锚 lockBadge.leadingAnchor - 6 = -28pt，即使未锁定（lockBadge 隐藏）
            // 也白空出 18pt —— 真机上四钮胶囊离右沿 28pt，与左侧 10pt 内缩完全不对称。
            // 现在：未锁定 → 贴 headerBar 右沿 -14（胶囊自身外扩 4pt，玻璃右沿恰在 -10，
            // 与 horizontalInset 的 10pt 严格镜像）；锁定 → 让位锁标 -10。
            // **两者不进这张 activate 表**：同时激活就是对同一 anchor 的两条互斥约束，
            // 必触发 unsatisfiable。由 applyAppearance() 按 isLocked 二选一激活
            //（该方法在 init 末尾即被调用，中间无绘制帧）。
            headerCluster.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            headerCluster.heightAnchor.constraint(equalToConstant: 24),

            terminalButton.widthAnchor.constraint(equalToConstant: 24),
            terminalButton.heightAnchor.constraint(equalToConstant: 24),
            groupByButton.widthAnchor.constraint(equalToConstant: 24),
            groupByButton.heightAnchor.constraint(equalToConstant: 24),
            viewModeButton.widthAnchor.constraint(equalToConstant: 24),
            viewModeButton.heightAnchor.constraint(equalToConstant: 24),
            moreButton.widthAnchor.constraint(equalToConstant: 24),
            moreButton.heightAnchor.constraint(equalToConstant: 24),


            // Q01：特殊卡关闭钮 —— 贴卡头右沿，与目录四钮同尺寸，但两者互斥显示。
            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            closeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),

            // E00：路径行是「第二层」，左沿与图标齐平、右沿顶到卡边留 12pt ——
            // 旧写法让位给三枚按钮，长路径被硬截断成「Iris › Use…」。
            breadcrumbBar.leadingAnchor.constraint(equalTo: iconView.leadingAnchor),
            breadcrumbBar.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor,
                                                    constant: -12),
            breadcrumbBar.topAnchor.constraint(equalTo: titleLabel.bottomAnchor,
                                               constant: FFCardHeaderMetrics.breadcrumbTop),
            breadcrumbBar.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.breadcrumbHeight),

            contentHost.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            // M3（Plan 09 · M3）· 四边绝对安全留白：正文容器左右各内缩 10pt。
            //
            // 由卡片壳统一内缩（而不是让每个列表 / 网格 / 工具页自己加 padding）：
            // 后者总有一两处漏掉，真机表现为「斑马纹两头被 14pt 圆角啃掉一块」、
            // 「列表分割线直接顶到卡片边」。统一在这一层内缩后，任何内容都天然落在
            // 留白之内，圆角与描边永远不会被内容盖住。
            // 上下同理留 8pt：顶部由卡头自身占位，底部由底坞的 12pt 浮空量覆盖，
            // 这里再补一层 8pt 让「贴底内容」（如查重卡底部胶囊）不压在圆角上。
            contentHost.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor,
                                                 constant: FFCardStackVisual.safeHorizontalInset),
            contentHost.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor,
                                                  constant: -FFCardStackVisual.safeHorizontalInset),
            contentHost.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor,
                                                constant: -FFCardStackVisual.safeVerticalInset),

            placeholderLabel.centerXAnchor.constraint(equalTo: clipContainer.centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: contentHost.centerYAnchor),
            placeholderLabel.leadingAnchor.constraint(greaterThanOrEqualTo: clipContainer.leadingAnchor, constant: 12),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: clipContainer.trailingAnchor, constant: -12)
        ])
        applyAppearance()
    }

    func apply(model: FFWorkspaceCardModel) {
        cardKind = model.kind
        cardID = model.id
        titleLabel.stringValue = model.title
        subtitleLabel.stringValue = model.subtitle
        iconView.image = FFIcon.template(Self.iconName(for: model.kind),
                                         size: FFCardHeaderMetrics.expandedIconSize)
        iconView.contentTintColor = isFocused ? FFAccent.current : .secondaryLabelColor
        // P4：三枚目录操作只对真实目录卡有意义；工具卡（设置 / 查重 / 插件…）自动隐藏。
        let isFolderCard: Bool
        if case .folder(let url) = model.kind {
            isFolderCard = true
            // E00：卡头路径栏走轻量样式（无根图标 / 11.5pt 灰字 / 当前段不上药丸）。
            breadcrumbBar.isCardHeaderStyle = true
            breadcrumbBar.setPath(url.path)
        } else {
            isFolderCard = false
        }
        showsBreadcrumb = isFolderCard
        // Q01：目录卡 / 特殊卡两套卡头。特殊卡固定 42pt 单行，面包屑与四枚目录钮全隐。
        headerMode = isFolderCard ? .folder : .special
        closeButton.isHidden = isFolderCard
        if !isFolderCard {
            // 特殊卡副状态走 11.5pt 轻量灰字（单行塞得下就塞，塞不下截断）。
            subtitleLabel.font = FFDesign.Font.system(FFCardHeaderMetrics.specialSubtitleSize)
        }
        applyHeaderState(animated: false)
        applyHeaderButtonVisibility(isFolderCard: isFolderCard)
        // M4（Plan 09）：`apply(model:)` 里也要立刻按**当前 bounds 宽**判一次档位。
        // `layout()` 那条路径只在视图真正进入布局周期时才跑（离屏单测 / 首帧前的
        // 程序化构造都不会触发），缺了这一步，卡在「宽度已经知道、按钮却还是全展」
        // 的中间态 —— 真机上是首帧闪一下四钮再收成一枚，一眼可见。
        applyHeaderTier(forWidth: bounds.width)
        refreshContentPlaceholder()
    }

    // MARK: - D05 · 卡头双态

    /// 滚动越过 16pt → 收起；回到顶部自动展开。由内容列表的滚动回调驱动。
    func setCompactHeader(_ compact: Bool) {
        guard isCompactHeader != compact else { return }
        isCompactHeader = compact
        applyHeaderState(animated: window?.isVisible ?? false)
    }

    // MARK: - M4（Plan 09）· 目录卡头三档渐进收纳

    /// 当前卡头档位（宽 / 中 / 窄），由卡片自身宽度决定。
    private(set) var headerTier: FFCardHeaderTier = .wide

    /// 供测试：当前档位。
    var headerTierForTesting: FFCardHeaderTier { headerTier }

    /// 按宽度重算档位并应用。布局阶段调用，纯幂等（同档位直接返回）。
    ///
    /// 真源是设计稿 `setWidth()`：≥ 680 宽卡全展；450…679 中卡把「文件夹操作簇」
    /// 与「插件簇」各收成 1 枚；< 450 窄卡只留「更多 ⋯」。所有阈值只在本层取，
    /// 卡片壳不写任何魔数。
    func applyHeaderTier(forWidth width: CGFloat, animated: Bool = false) {
        let tier = FFCardHeaderTier.tier(forWidth: width)
        // 注意：**不能**在这里 `guard tier != headerTier else { return }`。
        // 踩过的坑（Plan 09 M4 实测）：`apply(model:)` 的顺序是
        //   ① applyHeaderButtonVisibility（把四枚钮全设 visible）
        //   ② applyHeaderTier（按宽度收）
        // 而 layout / setFrameSize 也会调 ②。一旦 ② 因为「档位没变」提前返回，
        // ① 刚设上的 visible 就再也没人纠正 —— 窄卡上四枚钮全亮着，档位显示却是 narrow。
        // 所以判据只用于「是否需要动画」，按钮显隐必须每次都重新对齐。
        let tierChanged = tier != headerTier
        headerTier = tier
        // 窄卡：四枚目录操作钮里只留「更多」，其余三枚退出布局（visibilityPriority，
        // 不是 isHidden —— 后者只是不绘制，约束照算会留三个空洞）。
        // 中卡：四枚全留（终端 / 分组 / 视图 / 更多），插件药丸收成拼图钮。
        let isFolderCard: Bool
        if case .folder = cardKind { isFolderCard = true } else { isFolderCard = false }
        guard isFolderCard else { return }
        let terminalEnabled = FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.terminalID)
        let keepAll = tier.showsFolderOrbs
        headerCluster.setVisibilityPriority(keepAll && terminalEnabled ? .mustHold : .notVisible,
                                            for: terminalButton)
        headerCluster.setVisibilityPriority(keepAll ? .mustHold : .notVisible, for: groupByButton)
        headerCluster.setVisibilityPriority(keepAll ? .mustHold : .notVisible, for: viewModeButton)
        // 「更多」任何时候都在 —— 它是窄卡唯一出口。
        headerCluster.setVisibilityPriority(.mustHold, for: moreButton)
        terminalButton.isHidden = !(keepAll && terminalEnabled)
        groupByButton.isHidden = !keepAll
        viewModeButton.isHidden = !keepAll
        moreButton.isHidden = false
        // 插件药丸：宽卡完整展开，中/窄卡只留拼图钮；窄卡连拼图钮也收进「更多」菜单。
        headerTrailingControls.isHidden = !tier.expandsPluginPill
        headerTrailingControls.setCompact(!tier.expandsPluginPill)
        // M6（Plan 09.1）· 文件夹操作簇：宽卡三钮 / 中卡单钮 / 窄卡整簇退场（功能并进「更多」）。
        // 退场必须走 setSuppressed：isHidden 不传播到子视图，只设本层时胶囊里那 3 枚
        // 按钮仍算「可见」，窄卡的可见按钮计数会从 1 变成 4~5 枚（实测 5 枚）。
        folderOpsCluster.setSuppressed(tier.foldsEverythingIntoMore)
        folderOpsCluster.setExpanded(tier == .wide)
        needsLayout = true
        guard tierChanged else { return }
        if animated, window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FFMotionTokens.headerCompactDuration
                ctx.allowsImplicitAnimation = true
                self.layoutSubtreeIfNeeded()
            }
        } else {
            layoutSubtreeIfNeeded()
        }
    }

    /// 把两种头态的几何一次性写定：头高、标题字号与纵向锚点、面包屑显隐。
    ///
    /// Q01（2026-12-03）：加入 `.special` 分支 —— 特殊卡固定 42pt 单行，
    /// 标题 13.5pt、图标 15pt、副状态 11.5pt 一律内联在标题右侧，面包屑恒隐。
    private func applyHeaderState(animated: Bool) {
        let special = headerMode == .special
        let compact = isCompactHeader
        let height: CGFloat
        let size: CGFloat
        let iconSide: CGFloat
        if special {
            height = FFCardHeaderMetrics.specialHeight
            size = FFCardHeaderMetrics.specialTitleSize
            iconSide = FFCardHeaderMetrics.specialIconSize
        } else {
            height = compact ? FFCardHeaderMetrics.compactHeight : FFCardHeaderMetrics.expandedHeight
            size = compact ? FFCardHeaderMetrics.compactTitleSize : FFCardHeaderMetrics.expandedTitleSize
            iconSide = compact ? FFCardHeaderMetrics.compactIconSize : FFCardHeaderMetrics.expandedIconSize
        }
        // 面包屑只在「目录卡 + 展开态」出现：紧凑态要按计划把空间还给列表；
        // 特殊卡没有路径可走，恒隐。
        let breadcrumbShown = showsBreadcrumb && !compact && !special

        let apply = {
            self.headerHeightConstraint.constant = height
            self.titleLabel.font = FFDesign.Font.system(size, weight: .semibold)
            self.titleTopConstraint.isActive = !compact && !special
            self.iconWidthConstraint.constant = iconSide
            self.iconHeightConstraint.constant = iconSide
            self.titleCenterConstraint.isActive = compact || special
            self.breadcrumbBar.isHidden = !breadcrumbShown
            self.subtitleLabel.isHidden = self.subtitleLabel.stringValue.isEmpty
            // E00：目录卡的项数**恒为内联**（贴标题右侧），只有非目录工具卡在展开态
            // 还允许把副标题放到第二行 —— 真缺陷就是「项数压到面包屑上」。
            // Q01：特殊卡单行，副状态永远内联，不再占第二行。
            let columnLayout = !compact && !special && !self.showsBreadcrumb
            self.subtitleColumnLeading.isActive = columnLayout
            self.subtitleColumnTop.isActive = columnLayout
            self.subtitleInlineLeading.isActive = !columnLayout
            self.subtitleInlineCenter.isActive = !columnLayout
            // Q01：标题 / 副标题的右边界跟着卡头态切换 —— 特殊卡让位给关闭钮，
            // 目录卡让位给最左的终端钮（四钮那一簇）。
            self.titleTrailingToFolderButtons.isActive = !special
            self.subtitleTrailingToFolderButtons.isActive = !special
            self.titleTrailingToCloseButton.isActive = special
            self.subtitleTrailingToCloseButton.isActive = special
            // R02：连体玻璃胶囊只服务目录四钮；特殊卡用关闭钮，胶囊必须退场。
            self.headerClusterGlass?.isHidden = special || self.isCompactHeader
            // H04（Plan 08 · M2）：插件药丸同理 —— 特殊卡、36pt 紧凑态、窄档卡头一律退场，
            // 绝不挤压右侧四钮（否则窄卡上拼图钮会把「更多」顶出右沿）。
            //
            // 注意这里必须把**档位**也并进判据：applyHeaderTier 已经按宽度收过一次，
            // 若 applyHeaderState 只用「特殊 / 紧凑」两个条件重写 isHidden，就会把窄卡
            // 刚刚收掉的药丸又放回屏幕（两处所有权争夺同一属性，后写者赢）。
            let tierFoldsExtras = self.headerTier.foldsEverythingIntoMore
            self.headerTrailingControls.isHidden = special || self.isCompactHeader || tierFoldsExtras
            self.headerTrailingControls.setCompact(self.isCompactHeader || special || tierFoldsExtras)
            // M6（Plan 09.1）：操作簇同样只属于「目录卡 + 展开态」；特殊卡 / 36pt 紧凑态 /
            // 窄档一并退场（功能并进「更多」）。同 applyHeaderTier：退场要贯穿到两枚胶囊内
            // 的按钮（isHidden 不传播），所以走 setSuppressed 而不是写 isHidden。
            self.folderOpsCluster.setSuppressed(special || self.isCompactHeader || tierFoldsExtras)
            // T00c（Plan 07）：几何一改就**当场**重排装饰层，不等下一个 layout 周期。
            // 收起动画是 0.16s 级的隐式动画，期间 layout() 未必被调用（宽度没变、只有高度约束变），
            // 装饰层就会带着 58pt 的旧 frame 停在屏幕上越界露边。
            self.headerBar.layoutSubtreeIfNeeded()
            self.layoutHeaderDecorations()
            self.superview?.layoutSubtreeIfNeeded()
        }
        guard animated else {
            apply()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = FFMotionTokens.headerCompactDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            apply()
        }
    }

    /// Q04：四钮显隐 = 「目录卡」且「对应内置插件已启用」。
    ///
    /// 用 NSStackView 的 visibilityPriority 而不是 isHidden：停用终端插件后终端钮必须
    /// 真正退出布局，否则容器仍留 24pt + 4pt 间距的空洞，标题右边界跟着缩进一格。
    private func applyHeaderButtonVisibility(isFolderCard: Bool) {
        let terminalEnabled = FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.terminalID)
        for button in [terminalButton, groupByButton, viewModeButton, moreButton] {
            button.isHidden = !isFolderCard
        }
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: groupByButton)
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: viewModeButton)
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: moreButton)
        let showTerminal = isFolderCard && terminalEnabled
        headerCluster.setVisibilityPriority(showTerminal ? .mustHold : .notVisible, for: terminalButton)
        if !showTerminal { terminalButton.isHidden = true }
        needsLayout = true
    }

    /// Q04：内置插件开关变化 → 重算卡头四钮（零重启即时生效）。
    @objc private func handlePluginsDidChange(_ note: Notification) {
        let isFolderCard: Bool
        if case .folder = cardKind { isFolderCard = true } else { isFolderCard = false }
        applyHeaderButtonVisibility(isFolderCard: isFolderCard)
        applyHeaderState(animated: false)
    }

    /// H04（Plan 08 · M2）：卡头插件药丸里的图标被点击。
    ///
    /// 内置终端的语义是「开关本卡所属面板的终端抽屉」，与四钮里那枚 `>_` 完全一致，
    /// 因此直接复用同一个回调；其余插件（目录同步 / 查重）上抛给 L1，由它开工具卡。
    private func handleHeaderPluginAction(_ pluginID: String) {
        if pluginID == FFBuiltinPlugins.terminalID {
            onToggleTerminal?()
            return
        }
        onHeaderPluginAction?(pluginID)
    }

    /// 供测试：卡头按钮当前是否可见。
    /// Q01 起卡头为四钮（终端 / 分组依据 / 视图 / 更多），顺序与视觉从左到右一致。
    var headerButtonFramesForTesting: [CGRect] {
        [terminalButton, groupByButton, viewModeButton, moreButton]
            .map { $0.convert($0.bounds, to: headerBar) }
    }
    /// G03B 测试钩子：副标题在 headerBar 坐标系里的 frame。
    var subtitleFrameForTesting: CGRect { subtitleLabel.convert(subtitleLabel.bounds, to: headerBar) }
    /// G03B 测试钩子：四枚按钮各自的 tooltip（语义对齐的判据）。
    var headerButtonToolTipsForTesting: [String] {
        [terminalButton, groupByButton, viewModeButton, moreButton].map { $0.toolTip ?? "" }
    }

    /// M4（Plan 09）：**仅可见**按钮的 tooltip 列表（三档折叠的判别性探针）。
    ///
    /// 上面那个不带过滤的版本会把已折叠的钮也算进来 —— 用它断言窄卡「只剩一枚」
    /// 永远不可能成立（数组恒长 4）。折叠语义必须按 `isHidden` 过滤后才可断言。
    var headerVisibleButtonToolTipsForTesting: [String] {
        [terminalButton, groupByButton, viewModeButton, moreButton]
            .filter { !$0.isHidden }
            .map { $0.toolTip ?? "" }
    }

    /// M6（Plan 09.1）：卡头「文件夹操作簇」的可见性与档位（三档分流的判别性探针）。
    var folderOpsClusterVisibleForTesting: Bool { !folderOpsCluster.isHidden }
    var folderOpsClusterExpandedForTesting: Bool { folderOpsCluster.isExpandedForTesting }
    var folderOpsExpandedButtonCountForTesting: Int { folderOpsCluster.expandedButtonCountForTesting }
    var folderOpsClusterForTesting: FFCardFolderOpsCluster { folderOpsCluster }
    /// Plan 09.4 · P0-3 测试钩子：卡头四钮簇（断言与操作簇共线用）。
    var headerClusterForTesting: NSStackView { headerCluster }

    var headerActionButtonsVisible: Bool {
        !terminalButton.isHidden && !groupByButton.isHidden
            && !viewModeButton.isHidden && !moreButton.isHidden
    }

    /// Q01 测试钩子：特殊卡右上角关闭钮是否可见（目录卡必须为 false）。
    var closeButtonVisibleForTesting: Bool { !closeButton.isHidden }

    /// Q01：分组依据钮的激活态 —— 非「无」时染强调色，一眼看出当前开着分组。
    private func updateGroupByIcon() {
        let active = groupBy != "none"
        groupByButton.contentTintColor = active ? FFAccent.current : .secondaryLabelColor
        let title = PaneToolbar.groupByOptions.first { $0.key == groupBy }?.title ?? "无"
        groupByButton.toolTip = active ? "分组依据：" + title : "分组依据"
        // R02：激活微胶囊的位置/显隐跟着状态走，必须重排一次。
        needsLayout = true
    }

    @objc private func handleGroupBy() { onShowGroupByMenu?(groupByButton) }

    @objc private func handleClose() { onRequestClose?() }

    /// H04：终端钮的激活态（强调色）与常态（次要灰）。
    private func updateTerminalIcon() {
        terminalButton.contentTintColor = isTerminalOpen ? FFAccent.current : .secondaryLabelColor
        terminalButton.toolTip = isTerminalOpen ? "关闭内置终端 (⌘')" : "内置终端 (⌘')"
        // R02：终端开合会改变激活微胶囊的落点。
        needsLayout = true
    }

    @objc private func handleTerminal() {
        // Q04：终端插件被停用时入口已经隐藏；这里再守一道，避免快捷键/旧引用把它叫起来。
        guard FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.terminalID) else { return }
        onToggleTerminal?()
    }

    @objc private func handleViewMode() { onToggleViewMode?() }

    @objc private func handleMoreMenu() { onShowMoreMenu?(moreButton) }

    /// M4（Plan 09）：单击标题 → 原地重命名。
    ///
    /// 拦住两类目录不上抛：① 系统保护目录（`isSystemProtected`，改了也写不进去）；
    /// ② 非目录卡（工具卡没有「文件夹名」这个概念）。两者都只是不动作，不弹任何提示 ——
    /// 标题本身不呈现可编辑态，用户不会误以为能改。
    @objc private func handleTitleClick() {
        guard case .folder(let url) = cardKind else { return }
        let entry = FileEntry(path: url.path,
                              name: url.lastPathComponent,
                              isDirectory: true)
        guard !entry.isSystemProtected else { return }
        onRenameTitle?(url.lastPathComponent)
    }

    /// 供测试：标题是否挂上了「单击即改名」手势。
    var titleHasRenameGestureForTesting: Bool {
        !(titleLabel.gestureRecognizers.isEmpty)
    }

    /// 内容宿主是否已被真实内容接管；没有内容时显示占位说明。
    var hasContent: Bool { !contentHost.subviews.isEmpty }
    var placeholderText: String { placeholderLabel.stringValue }
    var isPlaceholderVisible: Bool { !placeholderLabel.isHidden }

    /// 内容接管 / 让出后必须调用（占位说明跟着显隐）。
    func refreshContentPlaceholder() {
        placeholderLabel.isHidden = hasContent
        syncBottomFadeHost()
    }

    // MARK: - H07 · 底部羽化层宿主同步

    /// 把羽化层挂到 `host` 上；`below` 非 nil 时插到该视图**下面**（底坞之下）。
    ///
    /// 换宿主必须整体重挂约束：旧约束是钉在旧宿主上的，直接留着会同时激活两套
    /// 互相矛盾的锚点（Xcode 会报 unsatisfiable constraints，羽化层位置随即错乱）。
    private func installBottomFade(in host: NSView, below sibling: NSView?) {
        if bottomFadeView.superview !== host {
            bottomFadeView.removeFromSuperview()
            if let sibling, sibling.superview === host {
                host.addSubview(bottomFadeView, positioned: .below, relativeTo: sibling)
            } else {
                host.addSubview(bottomFadeView)
            }
        } else if let sibling, sibling.superview === host,
                  let fadeIndex = host.subviews.firstIndex(of: bottomFadeView),
                  let siblingIndex = host.subviews.firstIndex(of: sibling),
                  fadeIndex > siblingIndex {
            // 已在同一宿主里但压到了锚点之上：挪回下面。
            bottomFadeView.removeFromSuperview()
            host.addSubview(bottomFadeView, positioned: .below, relativeTo: sibling)
        }
        bottomFadeHost = host
        NSLayoutConstraint.deactivate(bottomFadeConstraints)
        // H07 残留①：底边约束存成引用 —— 终端抽屉抬起底坞时它的 constant 要跟着走，
        // 否则羽化层仍贴在卡底，底坞与终端顶栏之间会露出半行日期文字。
        let bottom = bottomFadeView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        bottom.constant = -Self.bottomFadeLift(terminalOpen: isTerminalOpen)
        bottomFadeBottomConstraint = bottom
        bottomFadeConstraints = [
            bottomFadeView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bottomFadeView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bottom,
            bottomFadeView.heightAnchor.constraint(equalToConstant: FFCardSurface.bottomFadeHeight),
        ]
        NSLayoutConstraint.activate(bottomFadeConstraints)
    }

    /// 顺着内容宿主往下找「底坞宿主」锚点；找不到就回落裸卡片的 `clipContainer`。
    private func syncBottomFadeHost() {
        if let anchor = Self.findBottomFadeAnchor(in: contentHost),
           let host = anchor.superview {
            installBottomFade(in: host, below: anchor)
        } else if bottomFadeHost !== clipContainer {
            installBottomFade(in: clipContainer, below: nil)
        }
    }

    private static func findBottomFadeAnchor(in root: NSView) -> NSView? {
        if let provider = root as? FFBottomFadeAnchorProviding,
           let anchor = provider.bottomFadeAnchorView {
            return anchor
        }
        for child in root.subviews {
            if let found = findBottomFadeAnchor(in: child) { return found }
        }
        return nil
    }

    /// 供测试：羽化层当前宿主与层级判定（必须在底坞锚点之下）。
    var bottomFadeHostForTesting: NSView? { bottomFadeView.superview }

    /// 供测试：羽化层底边约束的常量（H07 残留①：终端抽屉打开时必须是 −136）。
    var bottomFadeBottomOffsetForTesting: CGFloat? { bottomFadeBottomConstraint?.constant }
    var bottomFadeIsBelowDockAnchorForTesting: Bool {
        guard let host = bottomFadeView.superview,
              let anchor = Self.findBottomFadeAnchor(in: contentHost),
              anchor.superview === host,
              let fadeIndex = host.subviews.firstIndex(of: bottomFadeView),
              let anchorIndex = host.subviews.firstIndex(of: anchor) else {
            return false
        }
        return fadeIndex < anchorIndex
    }

    static func iconName(for kind: FFWorkspaceCardKind) -> FFIconName {
        switch kind {
        case .folder: return .folder
        case .textEditor: return .pencilAndListClipboard
        case .dedupWorkbench: return .scanSearch
        case .settings: return .settings
        case .folderSync: return .replace
        case .pluginCenter: return .puzzlepieceExtension
        // M01A：三张工具卡不再借文件夹图标。
        case .tagManager: return .tag
        case .taskCenter: return .listChecks
        case .welcome: return .sparkles
        case .newCard: return .plus
        // Q03：搜索卡顶自己的放大镜，不借文件夹图标。
        case .search: return .search
        // P0-3：预览卡顶自己的眼睛图标，不再借编辑器的铅笔剪贴板。
        case .preview: return .eye
        }
        }

    /// 卡头右侧控件命中（headerBar 坐标系，右卡也不会错位）。
    /// 三枚目录钮 + 面包屑：命中即让子控件自己吃事件，绝不启动卡头拖拽。
    /// F07：探针测试直接调它验右卡卡头命中（不再是 private，唯二调用方是本类与测试）。
    func headerControlHit(windowPoint: NSPoint) -> Bool {
        let controls: [NSView] = [terminalButton, groupByButton, viewModeButton, moreButton,
                                  closeButton, breadcrumbBar]
        for control in controls where !control.isHidden {
            // H04：直接用窗口坐标比较。旧实现先把点换算进 headerBar 再比子控件 frame，
            // 一旦卡头尚未完成布局（无窗口/约束首帧）就会把整张卡误判成控件、卡身拖不动。
            let frameInWindow = control.convert(control.bounds, to: nil)
            if frameInWindow.contains(windowPoint) { return true }
        }
        return false
    }

    /// F03：拖拽 1:1 跟手 —— 实时施加位移，禁用隐式动画，并抬到所有卡之上。
    /// 旧实现只在松手时 `setLifted` 一次，拖拽过程中卡片僵在原地、松手瞬移。
    func setDragTranslation(_ translation: CGPoint) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var t = CATransform3DMakeScale(FFMotionTokens.liftScale, FFMotionTokens.liftScale, 1)
        t = CATransform3DRotate(t, CGFloat(FFMotionTokens.liftTiltDeg * Double.pi / 180), 0, 0, 1)
        // F03：位移必须**严格 1:1**。CATransform3DTranslate 会被已有的 scale 缩放
        // （实测 120pt 只走 113.6pt），所以直接把平移写进矩阵的 m41/m42。
        t.m41 = translation.x
        t.m42 = translation.y
        layer.transform = t
        layer.zPosition = 50
        layer.shadowOpacity = 0.28
        CATransaction.commit()
    }

    /// F03：舞台清掉拖拽高亮时调用 —— 把边框恢复成当前焦点态的样子。
    func applySurfaceBorderForCurrentState() {
        applyAppearance()
    }

    /// F03：松手归位（换位/拆窗由舞台后续处理）。
    func resetDragTranslation(animated: Bool) {
        guard let layer else { return }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.24)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        layer.transform = CATransform3DIdentity
        layer.zPosition = 0
        layer.shadowOpacity = FFCardSurface.shadowOpacity(
            focused: isFocused, isDark: FFCardSurface.isDark(effectiveAppearance))
        CATransaction.commit()
    }

    /// 拾起 / 放下：只动 layer，不参与 Auto Layout。
    func setLifted(_ lifted: Bool) {
        guard isLifted != lifted else { return }
        isLifted = lifted
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(FFMotionTokens.liftSpec.response)
        if lifted {
            var t = CATransform3DMakeScale(FFMotionTokens.liftScale, FFMotionTokens.liftScale, 1)
            t = CATransform3DRotate(t, CGFloat(FFMotionTokens.liftTiltDeg * Double.pi / 180), 0, 0, 1)
            layer.transform = t
            layer.shadowOpacity = 0.28
        } else {
            layer.transform = CATransform3DIdentity
            layer.shadowOpacity = FFCardSurface.shadowOpacity(
                focused: isFocused, isDark: FFCardSurface.isDark(effectiveAppearance))
        }
        CATransaction.commit()
    }

    // 卡头是唯一拖拽入口（红线：卡片右上角严禁拆窗按钮）。
    /// 卡身（非卡头）点击：切到这张卡。
    var onSelect: (() -> Void)?
    /// T00b（Plan 07）：紧凑态单击卡头 → 请求唤出路径条（展开回 58pt）。
    /// 由外壳接线到「把该槽位的卡头滚动状态复位为展开」，避免卡片自己持状态机。
    var onExpandHeaderRequested: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        // F03 真缺陷修复：旧实现把**自身坐标**（convert from: nil）喂给 `self.hitTest`，
        // 而 hitTest 要的是**父视图坐标** —— 右卡（frame.minX > 0）命中判定整体错位，
        // 卡头按钮与面包屑被卡头拖拽吞掉。改为按 headerBar 坐标逐个查真实子控件。
        if local.y >= bounds.height - headerHeight, headerControlHit(windowPoint: event.locationInWindow) {
            super.mouseDown(with: event)
            return
        }
        // 兜底：任何真正的 NSButton（含未来新增的）都先自己吃事件。
        if let hit = superview?.hitTest(convert(event.locationInWindow, to: superview)), hit is NSButton {
            super.mouseDown(with: event)
            return
        }
        guard local.y >= bounds.height - headerHeight else {
            onSelect?()
            super.mouseDown(with: event)
            return
        }
        headerDragging = true
        headerDragMoved = false
        headerDragOrigin = event.locationInWindow
        onHeaderDragBegan?(event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        guard headerDragging else { return }
        let p = event.locationInWindow
        if !headerDragMoved {
            let dx = p.x - headerDragOrigin.x
            let dy = p.y - headerDragOrigin.y
            if (dx * dx + dy * dy).squareRoot() >= headerDragClickSlop { headerDragMoved = true }
        }
        onHeaderDragMoved?(p)
    }

    override func mouseUp(with event: NSEvent) {
        guard headerDragging else { return }
        headerDragging = false
        onHeaderDragEnded?(event.locationInWindow)
        // P1：没拖起来就是「点了一下卡头」——必须切到这张卡。
        if !headerDragMoved {
            onSelect?()
            // T00b（Plan 07）：紧凑态单击卡头 = 手动唤出面包屑路径条。
            // 为什么卡片自己先展开再回调：用户点的是「我想看路径」，任何一帧的延迟都是卡顿感；
            // 同时回调外壳复位状态机，否则下一次滚动采样会立刻把它重新收起来。
            if isCompactHeader, headerMode == .folder {
                setCompactHeader(false)
                onExpandHeaderRequested?()
            }
        }
        headerDragMoved = false
    }

    /// R1/T2：layer 是惰性创建的，setupUI 里那次 `layer?.masksToBounds = false` 可能落空
    /// （那时 layer 还是 nil）。这里在每次布局与外观刷新时再兜一次，保证外层永不裁阴影。
    /// M4（Plan 09）：程序化改 frame（离屏单测、首帧前的构造）不经过 `layout()`，
    /// 这里补一条宽度变化即重判档位的路径 —— 否则「宽度已变、按钮档位没跟」会残留一帧。
    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged { applyHeaderTier(forWidth: newSize.width) }
    }

    override func layout() {
        super.layout()
        layer?.masksToBounds = false
        // G03B：卡片宽高随窗口变化，shadowPath 必须跟着重算（否则投影停在旧几何上）。
        layer?.shadowPath = FFContinuousCornerPath.cgPath(in: bounds,
                                                          cornerRadius: FFCardSurface.cornerRadius)
        layoutOpticsLayers()
        layoutHeaderDecorations()
        // M4（Plan 09）：卡头三档渐进收纳由**卡片自身宽度**驱动。
        // 放这里而不是 `apply(model:)`：宽度要等 Auto Layout 求解完才成立；
        // 而卡片在三栏 / 侧栏展开 / 窗口缩放时宽度都在变，必须每次布局都重判。
        applyHeaderTier(forWidth: bounds.width)
        // H07：面板容器搬走时羽化层会跟着离开本卡（它挂在容器里），必须拉回来；
        // 反之容器搬进来时 refreshContentPlaceholder 会把它插到底坞之下。
        if let host = bottomFadeHost, !Self.isDescendant(host, of: contentHost) {
            syncBottomFadeHost()
        }
    }


    /// R02（2026-12-03，Plan 05）：卡头两枚纯装饰层的几何与配色。
    ///
    /// 目的地是「左侧目录图标徽标 + 项数胶囊」这两个设计稿元素，但**不能**新增 NSView：
    /// 卡头是 autolayout + 手绘命中混合的老结构，多两个子视图会同时牵动
    /// `headerButtonFramesForTesting`（四钮 frame）、`subtitleFrameForTesting`、
    /// `subtitleGapForTesting`（与标题的间距）三组既有断言。CALayer 不参与命中也不参与
    /// autolayout，只画像素，几何完全由本函数按已验证的 frame 反推。
    ///
    /// 隐藏条件：特殊卡（42pt 单行没有装饰语义）、紧凑态（36pt 卡头放不下 22pt 徽标）、
    /// 「降低透明度」（徽标是极淡强调色，回退实底后会变成一块脏色）。
    /// M4（Plan 09）· 更新呼吸渐隐分割线与顶部微投影的几何 / 配色。
    ///
    /// - Parameter scrolled: 内容是否已离开顶部（滚动中才浮出微投影，静止在顶部时为 0）。
    ///
    /// 分割线本身**常驻**（卡头与正文之间始终有一条极淡的分界），只是两端渐隐；
    /// 微投影只在滚动时出现，用来表达「下面还有内容正在从卡头下滑过」。
    func updateHeaderDivider(scrolled: Bool) {
        guard bounds.width > 1 else { return }
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        let hairline = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.07)
        let clear = hairline.withAlphaComponent(0)
        // 分割线：中段实、两端透明 —— 两端各占 12% 作为渐隐带。
        headerDividerLayer.colors = [clear.cgColor, hairline.cgColor,
                                     hairline.cgColor, clear.cgColor]
        headerDividerLayer.locations = [0, 0.12, 0.88, 1]
        // 缩进进安全留白：分割线不贴卡边，与正文左沿对齐。
        let inset = FFCardStackVisual.safeHorizontalInset
        let y = headerBar.frame.maxY
        headerDividerLayer.frame = CGRect(x: inset,
                                          y: max(0, y - 0.5),
                                          width: max(0, bounds.width - inset * 2),
                                          height: 1)
        headerDividerLayer.isHidden = headerMode == .special || isCompactHeader
        // 顶部微投影：滚动时从卡头下沿向下 6pt 渐隐（极淡），静止时隐藏。
        let shadowInk = NSColor.black.withAlphaComponent(isDark ? 0.16 : 0.05)
        headerTopShadowLayer.colors = [shadowInk.cgColor,
                                       shadowInk.withAlphaComponent(0).cgColor]
        headerTopShadowLayer.frame = CGRect(x: 0,
                                            y: max(0, y - 0.5),
                                            width: bounds.width,
                                            height: 6)
        // 顶部微投影：滚动时浮出（scrolled 由紧凑态/滚动回调驱动），特殊卡不画。
        headerTopShadowLayer.isHidden = !scrolled || headerMode == .special
        // 呼吸渐隐的「呼吸」在这里：分割线随滚动状态在 0.55…1.0 之间微调，
        // 让它在内容滑动时有极轻的明暗变化，而不是一条死线。
        headerDividerLayer.opacity = scrolled ? 0.55 : 1.0
    }

    /// 测试钩子：分割线是否可见 / 其 frame。
    var headerDividerVisibleForTesting: Bool { !headerDividerLayer.isHidden }
    var headerDividerFrameForTesting: CGRect { headerDividerLayer.frame }
    var headerTopShadowVisibleForTesting: Bool { !headerTopShadowLayer.isHidden }

    private func layoutHeaderDecorations() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused, isLifted: isLifted)
        FFAccessibilityDisplay.apply(to: &traits)
        let hide = headerMode == .special || isCompactHeader || traits.reduceTransparency
        let iconFrame = iconView.frame
        let subtitleFrame = subtitleLabel.frame
        let subtitleShown = !subtitleLabel.isHidden && subtitleFrame.width > 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        updateHeaderDivider(scrolled: isCompactHeader)
        iconBadgeLayer.isHidden = hide || iconFrame.width < 1
        subtitlePillLayer.isHidden = hide || !subtitleShown
        // S03（2026-12-04，Plan 06）：第 3 层（激活态微胶囊）也必须在 hide 时先关掉。
        // 旧代码把它放在 guard !hide 之后，收起态（36pt）/ 特殊卡在这行提前 return，
        // 于是 headerActivePillLayer 保留上一次的 frame 与颜色 —— 真机就是「收起后
        // 卡头右侧还挂着半颗绿色药丸」的残影。三层的显隐必须在同一处、同一判据下统一。
        if hide { headerActivePillLayer.isHidden = true }
        guard !hide else { return }
        // 图标徽标：22×22 居中对齐图标视觉中心（设计稿 2A 的圆角 6pt 连续曲率）。
        let badgeSide: CGFloat = 22
        let badgeRect = CGRect(x: (iconFrame.midX - badgeSide / 2).rounded(),
                               y: (iconFrame.midY - badgeSide / 2).rounded(),
                               width: badgeSide,
                               height: badgeSide)
        iconBadgeLayer.frame = badgeRect
        iconBadgeLayer.ff_applyContinuousCorner(6)
        iconBadgeLayer.backgroundColor = ffResolvedCGColor(
            FFAccent.current.withAlphaComponent(isFocused ? 0.14 : 0.085), in: effectiveAppearance)
        // 项数胶囊：包住副标题文字，左右各 6pt、上下各 2pt，全圆角（高 ≤ 18 时读作胶囊）。
        let pillRect = CGRect(x: subtitleFrame.minX - 6,
                              y: subtitleFrame.minY - 2,
                              width: subtitleFrame.width + 12,
                              height: subtitleFrame.height + 4)
        subtitlePillLayer.frame = pillRect
        subtitlePillLayer.ff_applyContinuousCorner(pillRect.height / 2)
        subtitlePillLayer.backgroundColor = ffResolvedCGColor(
            NSColor.secondaryLabelColor.withAlphaComponent(isDark ? 0.16 : 0.10), in: effectiveAppearance)
        // 激活态微胶囊：终端开着 → 落在终端钮；分组依据非「无」→ 落在分组钮（终端优先）。
        // 与按钮 contentTintColor 的强调色是同一语义的两层表达（底 + 图标），
        // 24×24 的钮塞进 18pt 高的胶囊仍留 3pt 边，不会糊住图标。
        let activeButton: NSButton? = isTerminalOpen ? terminalButton : (groupBy != "none" ? groupByButton : nil)
        if let activeButton, !activeButton.isHidden, activeButton.frame.width > 1 {
            let f = activeButton.convert(activeButton.bounds, to: headerBar)
            let rect = CGRect(x: f.minX - 2, y: f.midY - 11, width: f.width + 4, height: 22)
            headerActivePillLayer.isHidden = false
            headerActivePillLayer.frame = rect
            headerActivePillLayer.ff_applyContinuousCorner(rect.height / 2)
            headerActivePillLayer.backgroundColor = ffResolvedCGColor(
                FFAccent.current.withAlphaComponent(isDark ? 0.26 : 0.18), in: effectiveAppearance)
        } else {
            headerActivePillLayer.isHidden = true
        }
    }

    ///
    /// 和 applyAppearance() 分工：那里管「颜色与不透明度」（随焦点 / 主题 / 无障碍变），
    /// 这里管「尺寸与路径」（随窗口尺寸、卡片宽度变）。两个入口都要调，
    /// 因为调宽时只走 layout()，切主题时只走 applyAppearance()。
    ///
    /// 全程 CATransaction.setDisableActions(true)：调宽拖拽每帧都会调到这里，
    /// 不禁用隐式动画的话四层材质会各自带 0.25s 缓动，视觉上就是「卡片拖着手感发飘」。
    private func layoutOpticsLayers() {
        guard bounds.width > 1, bounds.height > 1 else { return }

        let isDark = FFCardSurface.isDark(effectiveAppearance)
        var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused, isLifted: isLifted)
        traits.isWindowActive = windowIsKey
        FFAccessibilityDisplay.apply(to: &traits)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // R01：无障碍「降低透明度」时磨砂背板必须退场 —— 玻璃/磨砂在半透明语义下是空的，
        // 留着只会让纸面对比度不足；此时纸面梯度经 `sheenColors` 已压回 alpha = 1.0。
        cardFrostedBackdrop.isHidden = traits.reduceTransparency

        let shadowPath = FFCardOptics.shadowPath(in: bounds)
        contactShadowLayer.frame = bounds
        contactShadowLayer.shadowPath = shadowPath
        focusAuraLayer.frame = bounds
        focusAuraLayer.shadowPath = shadowPath

        // Layer 1：纸面梯度。clipContainer 的 bounds 才是卡片真正的纸面矩形。
        surfaceSheenLayer.frame = clipContainer.bounds
        surfaceSheenLayer.colors = FFCardOptics.sheenColors(traits)
            .map { ffResolvedCGColor($0, in: effectiveAppearance) }

        // Layer 2：1pt 连续内描边。蒙版路径内缩半个线宽（见 FFCardOptics.rimPath），
        // 否则描边会被 clipContainer 的 masksToBounds 裁掉外侧一半，看起来只有 0.5pt。
        specularRimLayer.frame = clipContainer.bounds
        let stops = FFCardOptics.rimStops(traits)
        specularRimLayer.colors = stops.map { ffResolvedCGColor($0.1, in: effectiveAppearance) }
        specularRimLayer.locations = stops.map { NSNumber(value: Double($0.0)) }
        specularRimMask.frame = clipContainer.bounds
        specularRimMask.path = FFCardOptics.rimPath(in: clipContainer.bounds)
        specularRimMask.lineWidth = 1

        // z 序铁律：sheen < 业务内容 < rim。重新 addSublayer 是唯一能保证 rim
        // 永远在业务内容（后加的子视图 layer）之上的做法 —— 容器换绑、底坞插入
        // 都会往 clipContainer 里加新 layer，一次性 insert 会被后来者盖住。
        if let host = clipContainer.layer {
            if surfaceSheenLayer.superlayer !== host {
                host.insertSublayer(surfaceSheenLayer, at: 0)
            }
            specularRimLayer.removeFromSuperlayer()
            host.addSublayer(specularRimLayer)
        }
    }

    /// N02：窗口 key 状态监听。失焦时整卡光学衰减约 40%、Aura 关闭，
    /// 这样多窗口并排时才看得出哪一扇是当前在操作的。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        uninstallWindowObservers()
        let center = NotificationCenter.default
        // Q04：内置插件开关广播 —— 卡头 `>_` 钮随终端插件启停即时显隐。
        windowObservers.append(center.addObserver(
            forName: .ffPluginsDidChange, object: nil, queue: .main
        ) { [weak self] note in
            self?.handlePluginsDidChange(note)
        })
        // H04（Plan 08 · M2）：卡头插件固定清单变化 → 全窗口可见卡头即时重画。
        // 任一卡点了 Pin，其余卡头必须同步（否则同一窗口里两张卡的头长得不一样）。
        windowObservers.append(center.addObserver(
            forName: .ffCardHeaderPinnedPluginsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.headerTrailingControls.reloadPinnedPlugins()
        })
        guard let window else {
            windowIsKey = true
            return
        }
        windowIsKey = window.isKeyWindow
        windowObservers.append(center.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self, !self.windowIsKey else { return }
            self.windowIsKey = true
            self.applyAppearance()
        })
        windowObservers.append(center.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard let self, self.windowIsKey else { return }
            self.windowIsKey = false
            self.applyAppearance()
        })
    }

    deinit {
        // block 式观察 token 不会自动摘（selector 式有 FFNoteSelectorToken 兜底）。
        uninstallWindowObservers()
    }

    private func uninstallWindowObservers() {
        let center = NotificationCenter.default
        windowObservers.forEach { center.removeObserver($0) }
        windowObservers.removeAll()
    }

    private static func isDescendant(_ view: NSView, of ancestor: NSView) -> Bool {
        var cursor: NSView? = view
        while let node = cursor {
            if node === ancestor { return true }
            cursor = node.superview
        }
        return false
    }

    /// R1 真机缺陷：`CGColor` 是在赋值的**那一刻**按当时外观解析出来的死值，
    /// 而 `titleLabel.textColor = .labelColor` 是动态色、会随外观变。
    /// 两者混用就会出现「深色外观下卡底仍是浅色、标题已经是白字」→ 真机白底白字。
    /// 因此所有 layer 颜色都必须按**当前 effectiveAppearance** 解析，并在外观切换时重刷。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        refreshContentPlaceholder()
    }

    /// P0：悬浮卡片表面。外层只画阴影+描边，内层 clipContainer 负责底色、圆角与顶部高光。
    ///
    /// 深色与浅色是两套阴影语言：深色靠 0.52 的不透明度把卡片从 #0C1119 画布上托起来，
    /// 浅色只敢用 0.095 的深蓝灰（纯黑在浅色画布上会硬切）。同一份值层逐档可断言。
    private func applyAppearance() {
        wantsLayer = true
        layer?.masksToBounds = false
        guard let layer else { return }
        let isDark = FFCardSurface.isDark(effectiveAppearance)

        // N02（2026-12-02）：描边与三层影统一走 FFCardOptics，焦点 / 失焦 / 拾起 /
        // 增强对比 / 降透明 / 降动效六种状态在纯值层就分好档，视图只负责把值贴上去。
        var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused, isLifted: isLifted)
        traits.isWindowActive = windowIsKey
        FFAccessibilityDisplay.apply(to: &traits)
        let accent = FFAccent.current

        // N02：所有 layer 赋值统一放进一个显式事务 —— 手工 addSublayer 的图层
        // （contact / aura / sheen / rim）默认会带 0.25s 隐式动画，焦点切换时
        // 阴影会「慢慢淡入」，看起来像卡顿。降动效打开时这里时长直接为 0。
        CATransaction.begin()
        CATransaction.setAnimationDuration(FFCardOptics.transitionDuration(traits))
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        defer { CATransaction.commit() }

        let borderSpec = FFCardOptics.border(traits, accent: accent)
        layer.borderWidth = borderSpec.width
        layer.borderColor = ffResolvedCGColor(borderSpec.color, in: effectiveAppearance)

        // 底色落在内层（外层 masksToBounds == false，画不上圆角底色）。
        clipContainer.wantsLayer = true
        clipContainer.layer?.ff_applyContinuousCorner(FFCardSurface.cornerRadius)
        clipContainer.layer?.masksToBounds = true
        // N02：纸面底色与 sheen 梯度同源（取梯度顶端色），否则梯度叠在底色上
        // 会在卡头下沿出现一条肉眼可见的「接缝」。
        let paperTop = FFCardOptics.sheenColors(traits).first
            ?? FFCardSurface.background(focused: isFocused, isDark: isDark)
        clipContainer.layer?.backgroundColor = ffResolvedCGColor(paperTop, in: effectiveAppearance)

        // P03-2（2026-12-03）：直线高光已退役，颜色恒清空 —— 只留 specularRimLayer 一道环。
        topHighlightLine.isHidden = true
        topHighlightLine.layer?.backgroundColor = NSColor.clear.cgColor

        // 阴影画在外层（masksToBounds == false），圆角裁切由内层 clipContainer 负责。
        //
        // N02（2026-12-02）：三层影拆开各管一件事 ——
        //   · layer             → Ambient（定高度，扩散大、偏移深）
        //   · contactShadowLayer → Contact（定边界，扩散小、几乎贴地）
        //   · focusAuraLayer     → Aura（焦点 + 窗口 key 时的主色外散射，非焦点恒关）
        // 三层都必须显式 shadowPath：不给路径时 CoreAnimation 每帧按图层内容算 alpha
        // 通道做投影，卡片里滚动长列表时是明显掉帧源。
        let shadowPath = FFCardOptics.shadowPath(in: bounds)
        let ambient = FFCardOptics.ambient(traits)
        layer.shadowColor = ffResolvedCGColor(ambient.color, in: effectiveAppearance)
        layer.shadowOpacity = ambient.opacity
        layer.shadowRadius = ambient.radius
        layer.shadowOffset = ambient.offset
        layer.shadowPath = shadowPath

        let contact = FFCardOptics.contact(traits)
        contactShadowLayer.shadowColor = ffResolvedCGColor(contact.color, in: effectiveAppearance)
        contactShadowLayer.shadowOpacity = contact.opacity
        contactShadowLayer.shadowRadius = contact.radius
        contactShadowLayer.shadowOffset = contact.offset
        contactShadowLayer.shadowPath = shadowPath
        contactShadowLayer.frame = bounds

        if let aura = FFCardOptics.aura(traits, accent: accent) {
            focusAuraLayer.shadowColor = ffResolvedCGColor(aura.color, in: effectiveAppearance)
            focusAuraLayer.shadowOpacity = aura.opacity
            focusAuraLayer.shadowRadius = aura.radius
            focusAuraLayer.shadowOffset = aura.offset
            focusAuraLayer.shadowPath = shadowPath
        } else {
            focusAuraLayer.shadowOpacity = 0
        }
        focusAuraLayer.frame = bounds

        layoutOpticsLayers()

        // D02：主色光晕只在焦点卡出现 —— 非焦点卡与底层卡同屏时不该再发光。
        focusGlowView.isHidden = !isFocused
        focusGlowView.setGlowColor(
            FFCardSurface.focusGlowColor(isDark: isDark, accent: FFAccent.current),
            in: effectiveAppearance)

        // J02：底部 64pt 实底羽化层已退役（设计稿要求内容直接流经玻璃下方），
        // 每次外观刷新都钉回全透明，防止任何旧路径把它重新染成实色。
        bottomFadeView.disableFade()

        lockBadge.isHidden = !isLocked
        // S03：锁标显隐切换的同时换锚 —— 未锁定贴右沿（-14），锁定让位锁标（-10）。
        // 放在 applyAppearance 里而不是 init：isLocked 的唯一写入口就是它的 didSet。
        //
        // R09（2026-12-07，Plan 05 收口轮·真机崩溃）：只在目标状态真的需要切换时才动约束。
        // 旧写法每次 applyAppearance 都「先全关再开一条」，主题切换 / 卡片回收复用 /
        // 延迟到下一轮主队列的外观刷新叠在一起时，AppKit 会在
        // NSISEngine.removeConstraintWithMarker 里抛断言直接 abort
        //（crash 现场：FFWorkspaceCardView.applyAppearance → refreshAppearance(in:)
        //  → MainWindowController.setupUI 的 async 块，EXC_CRASH/SIGABRT）。
        // 幂等切换：目标已激活就什么都不做；两者都没激活才去激活目标那条。
        if isLocked {
            if !headerClusterTrailingLocked.isActive {
                headerClusterTrailingUnlocked.isActive = false
                headerClusterTrailingLocked.isActive = true
            }
        } else if !headerClusterTrailingUnlocked.isActive {
            headerClusterTrailingLocked.isActive = false
            headerClusterTrailingUnlocked.isActive = true
        }
        iconView.contentTintColor = isFocused ? FFAccent.current : .secondaryLabelColor
        titleLabel.textColor = isFocused ? .labelColor : .secondaryLabelColor

        // H02 执行③（2026-12-01）：卡头恒为纯净纸面底色 —— 焦点区分只靠 1pt 强调描边、
        // 图标着色与底部光晕，卡头本身不得再出现任何浅蓝矩形底。
        //
        // H07 残留②（2026-12-01，真机 lldb 二分坐实）：把卡头钉成 nil 还不够 ——
        // 面板 container 的 `FFPaneGlow` 阴影 shadowPath 会把强调蓝**整块填满**
        // 卡片内矩形（≈sRGB(41,99,194) @0.31），卡片纸面底只有 0.90–0.96 alpha，
        // 于是卡头（卡片里唯一没有不透明子视图的区域）透出一条自上而下加深的淡蓝
        // 渐变带。清掉全窗阴影后同一区域 b−r 从 18 归零，根因确凿。
        // 修法与 `FFPaneContentHostView.surfaceBackground` 同范式：卡头铺**不透明**
        // 卡片表面色，从结构上挡住下层光晕，而不是去关掉面板柔光（那是对画布的预期效果）。
        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = ffResolvedCGColor(
            FFCardOptics.headerColor(traits), in: effectiveAppearance)
        // R02：渐变/描边刷新时同步降透明回退。
        // 「降低透明度」下玻璃按系统语义是空的 → 直接隐藏，避免只剩一圈没有材质的边。
        // 注意：**不能**在这里写 `headerClusterGlass?.appearance = effectiveAppearance`。
        // 显式赋值会覆盖继承链，把胶囊钉死在「赋值当刻」的外观上：浅→深切换时
        // applyAppearance 先于本卡拿到新外观执行，胶囊就被永久钉成 aqua，
        // 真机表现是「窗口深色、卡头胶囊仍是浅色玻璃」。交给视图树继承即可。
        headerClusterGlass?.isHidden = traits.reduceTransparency
            || headerMode == .special || isCompactHeader
    }

    /// 主题切换时由外部显式调用。
    ///
    /// 为什么不能只依赖 `viewDidChangeEffectiveAppearance`：真机实测（26112429）切深色后
    /// **卡片一次回调都没收到**（日志里 0 条 CARD-APPEAR），clipContainer 停在浅色 0.96 白，
    /// 于是卡头 40pt 白带、下面的列表行却是深色（行被 tableView 自己的背景盖住，遮住了问题）。
    /// 舞台是纯代码加进 mainContainer 的，外观传播链在这条路径上并不可靠，
    /// 所以主题回调里直接点名刷新，不赌自动机制。
    /// - Parameter appearance: 由调用方显式给定的外观（通常是 `NSApp.appearance`）。
    ///   必须显式给：卡片自身的 `effectiveAppearance` 在切主题后会滞后一轮
    ///   （真机实测：切回浅色时它仍是 darkAqua，于是卡头被画成深色 —— 与「深色卡头白带」
    ///   是同一个根因的两面）。传进来就顺手把本视图的外观锁定，子树解析才有正确上下文。
    func refreshAppearance(in appearance: NSAppearance? = nil) {
        // Q00 P0-2（2026-12-03 用户裁定·深浅外观分裂）：
        // 旧写法 `if let appearance` 只在「有显式外观」时赋值 —— 从「深色」切回
        // 「跟随系统」时传进来的是 nil，于是卡片永远停在 darkAqua 那一次钉死的外观上，
        // 系统已是浅色、卡片正文却还是深色（实拍即「半边深半边浅」的分裂）。
        // 这里必须无条件覆盖：nil 的语义是「解除锁定、交还给视图树继承」。
        self.appearance = appearance
        applyAppearance()
        refreshContentPlaceholder()
    }

    /// 供测试：顶部高光线是否已挂上并着色。
    var topHighlightForTesting: NSView { topHighlightLine }
    var clipContainerForTestingRadius: CGFloat { clipContainer.layer?.cornerRadius ?? -1 }
    /// 供测试：卡片真实底色落在内层裁切壳上（外层只画阴影，是透明的）。
    var cardBackgroundForTesting: CGColor? { clipContainer.layer?.backgroundColor }
    /// 供测试：底部主色光晕层（D02）。
    var focusGlowForTesting: FFGlowView { focusGlowView }
    /// 供测试（H03）：底部羽化层必须存在、竖直、底实色顶透明，且位于光晕之上。
    var bottomFadeForTesting: FFBottomFadeView { bottomFadeView }
    /// 供测试（H02 执行③ + H07 残留②）：卡头底色必须是不透明的卡片表面色。
    var headerBackgroundForTesting: CGColor? { headerBar.layer?.backgroundColor }
    /// 供测试：红线 3 —— 卡头永远不存在独立拆窗按钮（恒 nil，保留断言入口）。
    var detachButtonForTesting: NSButton? { nil }

    // MARK: - N02 探针（四层光学材质）

    var contactShadowLayerForTesting: CALayer { contactShadowLayer }
    var ambientIsOuterLayerForTesting: Bool { layer?.shadowPath != nil }
    var focusAuraLayerForTesting: CALayer { focusAuraLayer }
    var surfaceSheenLayerForTesting: CAGradientLayer { surfaceSheenLayer }
    var specularRimLayerForTesting: CAGradientLayer { specularRimLayer }
    var specularRimMaskForTesting: CAShapeLayer { specularRimMask }
    var isWindowKeyForTesting: Bool { windowIsKey }
    /// 供测试：三层的 shadowPath 必须一致且非空（设计稿 §二：全部显式 shadowPath）。
    var shadowPathsForTesting: [CGPath?] {
        [layer?.shadowPath, contactShadowLayer.shadowPath, focusAuraLayer.shadowPath]
    }
    /// 供测试：失焦态由窗口 key 状态驱动，外部可直接注入。
    func setWindowKeyForTesting(_ key: Bool) {
        windowIsKey = key
        applyAppearance()
    }
}

// MARK: - D05：卡头面包屑的点击出口

extension FFWorkspaceCardView: BreadcrumbBarDelegate {
    func breadcrumbBar(_ bar: BreadcrumbBar, didSelectPath path: String) {
        onBreadcrumbSelect?(path)
    }
}

/// 底层卡：与可见卡等宽，只向外偏移露边，纵向微缩后垫在可见卡背后。
///
/// 刻意不做命中测试（`hitTest` 恒 nil）：点击落点由上层「单步切换热区」独占，
/// 这样底层卡永远不会抢走可见卡的鼠标事件。
final class FFUnderCardView: NSView {

    let depth: Int
    private let headerLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    /// P0：顶部 1pt 微高光线。
    private let topLine = FFHitTransparentView()
    /// D02：朝顶层卡那一侧的内沿压边阴影（8pt 渐隐）。
    private let innerEdge = CAGradientLayer()
    /// 顶层卡在这一侧：左堆叠卡是 `.right`，右堆叠卡是 `.left`。
    enum FacingEdge { case left, right }
    var facingEdge: FacingEdge = .right { didSet { applySurface(); needsLayout = true } }
    /// 供测试：内沿压边是否已着色、宽度是否为 8pt。
    var innerEdgeColorForTesting: CGColor? { (innerEdge.colors as? [CGColor])?.last }
    var innerEdgeWidthForTesting: CGFloat { innerEdge.frame.width }
    private(set) var isHovering: Bool = false

    var titleText: String { headerLabel.stringValue }

    init(depth: Int) {
        self.depth = depth
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 同可见卡：layer 颜色按当前外观解析，外观切换时重刷。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurface()
    }

    /// 主题切换时由外部点名刷新（底层卡同样不保证收到自动回调）。
    func refreshUnderAppearanceForTheme() { applySurface() }

    /// P0：底层卡的深浅双轨底色 + 递减阴影。
    ///
    /// 底层卡不能只是「同一张卡缩小」——它必须越深越暗（深色）或越深越灰白（浅色），
    /// 否则三层堆叠会糊成一块，看不出「后面还有卡片」。
    private func applySurface() {
        wantsLayer = true
        layer?.masksToBounds = false
        guard let layer else { return }
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        layer.borderColor = ffResolvedCGColor(
            FFCardSurface.underBorderColor(isDark: isDark), in: effectiveAppearance)
        layer.backgroundColor = ffResolvedCGColor(
            FFCardSurface.underBackground(depth: depth, isDark: isDark), in: effectiveAppearance)
        layer.shadowColor = ffResolvedCGColor(FFCardSurface.shadowColor(isDark: isDark), in: effectiveAppearance)
        layer.shadowOpacity = FFCardSurface.underShadowOpacity(depth: depth, isDark: isDark)
        layer.shadowRadius = isDark ? 18 : 10
        layer.shadowOffset = CGSize(width: 0, height: isDark ? -6 : -2)
        topLine.layer?.backgroundColor = ffResolvedCGColor(
            FFCardSurface.underTopHighlight(isDark: isDark), in: effectiveAppearance)

        // D02：朝顶层卡那一侧压一条 8pt 渐隐边。顶层卡阴影半径 18–26pt、边缘发散，
        // 光靠它分不出「压在谁身上」；这条硬渐变才给出接触感。
        wantsLayer = true
        if innerEdge.superlayer == nil { layer.addSublayer(innerEdge) }
        let edge = FFCardSurface.underInnerEdgeColor(isDark: isDark)
        var deep = edge.cgColor
        var clear = edge.withAlphaComponent(0).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            deep = edge.cgColor
            clear = edge.withAlphaComponent(0).cgColor
        }
        // 深端永远贴顶层卡那一侧：左侧堆叠卡深端在右，右侧堆叠卡深端在左。
        if facingEdge == .right {
            innerEdge.startPoint = CGPoint(x: 1, y: 0.5)
            innerEdge.endPoint = CGPoint(x: 0, y: 0.5)
        } else {
            innerEdge.startPoint = CGPoint(x: 0, y: 0.5)
            innerEdge.endPoint = CGPoint(x: 1, y: 0.5)
        }
        innerEdge.colors = [deep, clear]
        innerEdge.locations = [0, 1]
        needsLayout = true
    }

    /// 内沿压边的几何：贴着 facingEdge 那一侧，宽 8pt，上下各留圆角高度避免溢出边角。
    override func layout() {
        super.layout()
        guard innerEdge.superlayer != nil else { return }
        let w = FFCardSurface.underInnerEdgeWidth
        let inset = FFCardStackVisual.cornerRadius
        let x = facingEdge == .right ? bounds.width - w : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        innerEdge.frame = CGRect(x: x, y: inset, width: w, height: max(0, bounds.height - inset * 2))
        CATransaction.commit()
        // R00e：高度变化后居中平移必须重算，否则窗口一拉高底卡又贴回底边（顶部塌陷复现）。
        applyDepth()
    }

    /// 供测试：底层卡顶部微高光线。
    var topHighlightForTesting: NSView { topLine }

    private func setupUI() {
        // R1/T2：底层卡同样不能 masksToBounds（否则阴影被裁光）。
        // 圆角靠 cornerRadius + 不透明的背景色即可，卡片本身没有越界子视图。
        wantsLayer = true
        layer?.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        layer?.masksToBounds = false
        layer?.borderWidth = 0.5
        applySurface()

        topLine.translatesAutoresizingMaskIntoConstraints = false
        topLine.wantsLayer = true
        // B07（Plan 08 · M4）：底层卡的 1pt **直线**顶部高光退役。
        // 它压在 14pt 连续曲率圆角上、两端还会穿出圆角（masksToBounds == false），
        // 真机读作「卡片顶边有几像素没对齐的白边」。层间区分改由
        // underBackground 阶梯 + underInnerEdgeWidth 压边阴影 + 外描边承担。
        topLine.isHidden = true
        topLine.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(topLine)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = FFIcon.template(.folder, size: 12)
        iconView.contentTintColor = .tertiaryLabelColor
        // M8（Plan 09.1）· 露边只有 12 / 18 / 24pt 宽，装不下「12pt 图标 + 6pt 间距 + 文字」。
        // 旧实现把两者都画上去，结果 12pt 露边里只剩图标左半截、文字被顶层卡腰斩成
        // 一条像素 —— 真机上读作「卡片边缘有几颗碎点」。露边卡的职责只是**存在感**
        // （一条渐深的纸边 + 内沿压边阴影），不承担任何信息，因此隐藏这两层。
        // 属性与约束全部保留（既有测试仍读 `headerLabel` / `titleText`），只退出绘制。
        iconView.isHidden = true
        addSubview(iconView)

        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = FFDesign.Text.captionEmphasis
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.lineBreakMode = .byTruncatingTail
        headerLabel.isHidden = true
        addSubview(headerLabel)

        NSLayoutConstraint.activate([
            topLine.topAnchor.constraint(equalTo: topAnchor),
            topLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            topLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            topLine.heightAnchor.constraint(equalToConstant: FFCardSurface.topHighlightHeight),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            headerLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            headerLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10)
        ])
        applyDepth()
    }

    func apply(title: String) {
        headerLabel.stringValue = title
    }

    func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        applyDepth()
    }

    /// 唯一写入 layer 变换的地方：只做 scaleY，rotate 恒 0。
    func applyDepth() {
        wantsLayer = true
        // R1/T2：底层卡同样不得裁阴影（layer 惰性创建，这里兜一次）。
        layer?.masksToBounds = false
        guard let layer else { return }
        // R00e（2026-12-03，Plan 05）：NSView 的 CALayer 默认 anchorPoint 是 (0,0)（左下角），
        // 直接 scaleY 会让底边齐平、顶边塌陷。这里在纯值函数 `FFCardStackVisual.transform`
        // 之上叠加一次垂直居中平移（m42），既保住「只有 y 分量缩放」的既有断言，
        // 又让缩放后的上下留白严格对称。
        var t = FFCardStackVisual.transform(depth: depth, hovering: isHovering)
        t.m42 = bounds.height * (1 - t.m22) * 0.5
        layer.transform = t
        layer.opacity = Float(FFCardStackVisual.opacity(depth: depth))
        layer.borderColor = ffResolvedCGColor(
            isHovering ? FFAccent.current.withAlphaComponent(0.65)
                       : FFCardSurface.underBorderColor(isDark: FFCardSurface.isDark(effectiveAppearance)),
            in: effectiveAppearance)
    }

    /// 供测试：当前 layer 变换是否含 3D 透视 / 旋转。
    var hasPerspective: Bool {
        guard let t = layer?.transform else { return false }
        return FFCardStackVisual.hasPerspective(t)
    }
}