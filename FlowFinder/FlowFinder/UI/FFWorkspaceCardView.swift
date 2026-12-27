import AppKit
import Combine
import SwiftUI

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
    ///
    /// Wave 3 · W3-2.1（SSOT `v0.8.1-folder-card-final-ssot-1209`）：14 → **16**。
    /// 终稿把卡片壳再放大 2pt，与内部纸面（14）拉开一层同心差；两处同族曲线叠放时，
    /// 差值为 0 会让内层描边贴着外层圆角走，真机上读作「一条叠影」。
    public static let cornerRadius: CGFloat = 16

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

    /// 圆角（Wave 3 · W3-2.1 起设计系统 `--card-*` 统一 **16**，见卡片终稿 SSOT）。
    static let cornerRadius: CGFloat = 16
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
    static func focusBorderAlpha(isDark: Bool) -> CGFloat { FFDesignTokens.Light.outline(isDark) }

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

/// Plan 10B-Fix · T3：卡片顶层的**无裁切浮层**。
///
/// 与 `FFHitTransparentView` 的区别就是一行：它不是恒 nil —— 空白处穿透（事件落到
/// 下面的文件列表），但只要点在真实子视图（底坞药丸 / AI 球 / 展开大卡）上就正常派发。
/// 这正是「底坞能拖出卡片边缘、又不挡住整片列表」的唯一自洽解。
final class FFOverlayPassThroughView: NSView {
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 硬不变量：浮层绝不裁切自己的子视图 —— 投影是画在子视图矩形之外的像素。
        layer?.masksToBounds = false
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFOverlayPassThroughView 不支持 IB 初始化") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // 只命中自己 = 点在空白处 → 穿透到下层列表。
        return hit === self ? nil : hit
    }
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
func ffResolvedCGColor(_ color: NSColor, in appearance: NSAppearance?) -> CGColor {
    var out = color.cgColor
    guard let appearance else { return out }
    appearance.performAsCurrentDrawingAppearance {
        out = color.cgColor
    }
    return out
}

/// D05（2026-11-27）· 卡头双态度量（计划原文：展开 52pt，滚动过 16pt 收起为 36pt）。
enum FFCardHeaderMetrics {
    /// 06-2 单行标题区，54pt 内容和 8pt 顶部留白。
    static let expandedHeight: CGFloat = 62
    static let compactHeight: CGFloat = 42
    static let expandedTitleSize: CGFloat = 20
    static let compactTitleSize: CGFloat = 16
    static let breadcrumbHeight: CGFloat = 20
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
    /// 卡头左右内边距。
    /// **W7-5（SSOT `.card-header padding: 10px 12px 9px`）**：10 → **12**。
    static let horizontalInset: CGFloat = 12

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

    // MARK: - Plan 10C · T6 · 卡头三玻璃簇的统一度量

    /// 卡头右上角**三组玻璃簇**的统一尺寸（Plan 10C · T6 方案 B）。
    ///
    /// 三簇的语义边界（保持既有按钮实例与顺序不变 —— 7 个测试类逐条钉着它们）：
    /// ① 簇 A「新建 / 终端」：文件夹操作簇（新建 / 详细信息 / 分享）+ 终端钮；
    /// ② 簇 B「视图切换」：视图切换钮（分组依据钮同行）；
    /// ③ 簇 C「更多」：更多钮 + 插件拼图钮。
    ///
    /// 为什么把度量单列一份：这三簇此前各自写了 24 / 28 / 22 三个高度与 12 / 15 两个
    /// 图标字号，同一行里图标大小不一、玻璃胶囊高度不一，真机读作「一堆大小不一的圆片
    /// 拼在一起」。T6 只做**收敛**：一组图标字号、一组簇高、一组内距。
    enum Cluster {
        /// 三簇内图标统一 13pt（旧实现 12 / 15 混用）。
        static let iconPointSize: CGFloat = 14
        static let iconWeight: NSFont.Weight = .semibold
        static let ink = NSColor.labelColor.withAlphaComponent(0.82)

        static func clusterIcon(_ name: FFIconName) -> NSImage {
            if name == .arrowUpDown { return FFIcon.headerSort(size: iconPointSize + 3) }
            let base = FFIcon.template(name, size: iconPointSize)
            let config = NSImage.SymbolConfiguration(pointSize: iconPointSize, weight: iconWeight)
            guard name != .groupBy, let weighted = base.withSymbolConfiguration(config) else { return base }
            weighted.isTemplate = true
            return weighted
        }
        /// 玻璃簇高 26pt（旧：四钮簇 24 / 插件簇 28）。
        static let height: CGFloat = 26
        /// 簇内按钮边长（= 簇高，图标在正圆钮里居中）。
        static let buttonSide: CGFloat = 26
        /// 簇内按钮间距。
        static let spacing: CGFloat = 4
        /// 玻璃胶囊相对按钮组左右各外扩的量（胶囊端头留出呼吸）。
        ///
        /// 必须保持 4：簇的右锚是 `headerBar.trailing − 14`，减掉这 4pt 后玻璃右沿
        /// 恰好落在 −10，与左侧 `horizontalInset`(10) 严格镜像 —— 这是 S03 定下的
        /// 对称契约（`FFLiquidGlassCardsSmokeTests` 逐点断言）。改成 2 会让胶囊右沿
        /// 退到 −12，与左侧内缩不再镜像。
        static let capsuleBleed: CGFloat = 4
        /// 簇与簇之间的间距（四钮簇 ↔ 操作簇 ↔ 插件簇）。
        static let interClusterSpacing: CGFloat = 6
    }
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

/// **W6-0A.7**：卡头容器子类 —— 在 `layout()` **之后**驱动装饰层重排。
///
/// 为什么必须在这一层：`layoutHeaderDecorations()` 要读 `iconView.frame` 与
/// `subtitleLabel.frame`，而这两个 frame 由 `headerBar` 内部的 Auto Layout 决定。
/// 只有在 `headerBar.layout()` 返回之后，它们才是这一帧的最终值。
/// 在外部 `applyHeaderState` 里调用时 Auto Layout 尚未收敛，读到的永远是旧值 ——
/// 这正是「面包屑背后漂着两块幽灵色块」的根因。
final class FFCardHeaderBarView: NSView {
    /// 布局收敛回调（由卡片绑定到 `layoutHeaderDecorations`）。
    var onDidLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onDidLayout?()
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
    /// Plan 10B-Fix · T3：**无裁切浮层**（与 `clipContainer` 同帧、尺寸一致，但 `masksToBounds = false`）。
    ///
    /// 为什么必须多这一层：`clipContainer` 的 `masksToBounds = true` 是圆角纸面的唯一实现，
    /// 但它同时会把**任何伸出卡片矩形的像素**一刀切平 —— 底坞药丸的 L3 投影、AI 球的上浮、
    /// 展开大卡的外沿阴影全部首当其冲（真机 4× 放大就是一条笔直硬线）。
    /// 圆角裁切只应约束「滚动内容」，不该约束「浮在纸面上的悬浮件」。
    ///
    /// 硬不变量：
    /// ① `masksToBounds = false`，且**空白处不吃事件**（`FFOverlayPassThroughView.hitTest`
    ///    只返回真正的子视图）；
    /// ② 铺满整张卡（与 `clipContainer` 同四边约束），因此底坞的 AppKit 约束坐标完全不变；
    /// ③ 挂载顺序在 `clipContainer` 之上，但**在卡头之下**不需要 —— 卡头本身在 clipContainer 里，
    ///    浮层只有底坞与终端抽屉这类「必须溢出」的件。
    let overlayLayer = FFOverlayPassThroughView()

    /// Wave 4A · W4A-1.2：**卡片级弹窗叠加层**。
    ///
    /// 与 `overlayLayer` 的关键差别：这一层**必须被卡片圆角裁切**。
    /// 卡片级弹窗的作用域铁律是「Scrim 只覆盖本卡 16pt 圆角内、对侧卡片与侧栏 100% 清晰」，
    /// 一旦 Scrim 能溢出卡片矩形，那条边界就没了 —— 用户会以为整个窗口都被模态锁住。
    /// 因此它挂在 `clipContainer`（`masksToBounds = true`）里，而不是 `overlayLayer` 里。
    ///
    /// 层级：`clipContainer` 的最后一个 subview（高于 `contentHost` / 卡头 / 占位标签）。
    /// 空白穿透：`FFOverlayPassThroughView.hitTest` 只返回真正的子视图 ——
    /// 没有弹窗时这一层是空的，点击必须照常落到列表上。
    let cardDialogOverlayView = FFOverlayPassThroughView()
    /// 浮层里的内容宿主：与 `contentHost` 四边同帧，但**外层浮层不裁切**。
    ///
    /// 底坞 / 终端抽屉由 `FFDeckContentHandoff` 搬进这里，投影因此可以溢出卡片矩形。
    /// 它同样是穿透型：工具卡（SwiftUI 页挂在 `contentHost` 上）时这里是空的，
    /// 空白命中必须返回 nil，否则整张工具卡都会被这层空壳挡住（点了没反应）。
    private let overlayContentView = FFOverlayPassThroughView()
    /// **W6-0A.7**：卡头容器改为会「布局收敛后回调」的子类。
    ///
    /// 旧实现在 `applyHeaderState` / `layout()` 里调 `layoutHeaderDecorations()`，此时
    /// `headerBar` 内部的 Auto Layout **尚未收敛** —— `iconView.frame.minY` 读到的是旧高度，
    /// 两枚裸 `CALayer`（淡紫徽标 + 淡灰胶囊）就被摆到错误位置，
    /// 真机上表现为「面包屑 Iris-Data / > Download 背后漂着两块幽灵色块」。
    private let headerBar = FFCardHeaderBarView()
    /// M4（Plan 09）· 卡头与正文之间的**呼吸感微渐隐分割线**。
    ///
    /// 设计稿要求：分割线两端渐隐（不是一条等宽的实线），且列表滚动时自然浮出
    /// 一层极轻的顶部微投影，表达「内容从卡头下方滑过」。这里用 CAGradientLayer
    /// 从中段不透明渐变到两端透明，再叠一条 2pt 高的极淡顶部阴影层。
    private let headerLight = CAGradientLayer()
    private let headerDividerLayer = CAGradientLayer()
    private let headerTopShadowLayer = CAGradientLayer()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let pathViewport = NSScrollView()
    private let directoryArrow = NSButton()
    private var directoryOrder = FFDirectoryToolOrder.load()
    private var editorPopover: FFGlassPopoverPanel?
    private var editHost: NSHostingView<FFDirectoryEditingStrip>?
    private var editSession: FFDirectoryEditSession?
    private var extraTools = [String:NSButton]()
    private var toolSequence = [String]()
    private var directoryButtonMap: [String:NSView] {
        var map: [String:NSView] = ["view":viewSelector, "sort":sortTool, "group":groupByButton,
            "display":displayTool, "inspect":inspectTool, "terminal":terminalButton]
        for (key, button) in extraTools { map[key] = button }
        return map
    }
    private var toolTitles: [String:String] {
        var result = FFDirectoryToolOrder.titles
        for (key, id) in FFDirectoryToolOrder.plugins where !FFPluginRegistry.shared.isEnabled(id) {
            result[key] = nil
        }
        for (key, button) in extraTools where FFDirectoryToolOrder.titles[key] == nil { result[key] = button.toolTip }
        return result
    }

    private func addToolPress(_ view: NSView) {
        let press = NSPressGestureRecognizer(target: self, action: #selector(beginToolEditing(_:)))
        press.minimumPressDuration = 0.5
        press.allowableMovement = 5
        view.addGestureRecognizer(press)
    }

    private func addExtraTool(_ key: String, title: String, icon: FFIconName) {
        let button = FFCapsuleIconButton(frame: .zero)
        button.identifier = NSUserInterfaceItemIdentifier(key)
        button.toolTip = title
        button.image = FFCardHeaderMetrics.Cluster.clusterIcon(icon)
        button.target = self
        button.action = #selector(extraToolPressed(_:))
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = FFCardHeaderMetrics.Cluster.ink
        button.translatesAutoresizingMaskIntoConstraints = false
        let side = FFCardHeaderMetrics.Cluster.buttonSide
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: side),
                                     button.heightAnchor.constraint(equalToConstant: side)])
        extraTools[key] = button
        button.isHidden = true
        headerCluster.addArrangedSubview(button)
        addToolPress(button)
    }

    @objc private func extraToolPressed(_ button: NSButton) {
        guard let key = button.identifier?.rawValue else { return }
        runExtraTool(key)
    }

    func runExtraTool(_ key: String) {
        if let id = FFDirectoryToolOrder.plugins[key], FFPluginRegistry.shared.isEnabled(id) {
            handleHeaderPluginAction(id)
        } else { onHeaderPluginAction?(key) }
    }

    @objc private func beginToolEditing(_ sender: NSPressGestureRecognizer) {
        guard sender.state == .began else { return }
        presentToolEditor()
    }

    func presentToolEditor() { beginDirectoryEditing(showPanel: true) }

    func endDirectoryEditing() { editorPopover?.dismiss() }

    func beginDirectoryEditing(showPanel: Bool) {
        guard editorPopover == nil, let window, case .folder = cardKind else { return }
        let model = FFDirectoryEditSession(order: directoryOrder, titles: toolTitles,
            images: directoryButtonMap.compactMapValues { ($0 as? NSButton)?.image },
            segments: (0..<viewSelector.segmentCount).compactMap { viewSelector.image(forSegment: $0) })
        titlePathOpen = false
        setOptionPathPreviewVisible(false, animated: false)
        editSession = model
        let host = NSHostingView(rootView: FFDirectoryEditingStrip(session: model))
        editHost = host
        host.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(host, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            host.trailingAnchor.constraint(equalTo: headerCluster.trailingAnchor, constant: -30),
            host.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
            host.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
            host.heightAnchor.constraint(equalToConstant: 40)
        ])
        for v in [titleLabel, subtitleLabel, directoryArrow, iconView] as [NSView] { v.alphaValue = 0 }
        for v in directoryButtonMap.values { v.alphaValue = 0 }
        headerBar.layoutSubtreeIfNeeded()
        let panel = FFGlassPopoverPanel(content: FFDirectoryToolEditor(session: model) { [weak self] in
            self?.editorPopover?.dismiss()
        }, size: NSSize(width: 316, height: 342))
        editorPopover = panel
        panel.onDismiss = { [weak self] in
            guard let self else { return }
            self.editorPopover = nil
            self.editHost?.removeFromSuperview()
            self.editHost = nil
            self.editSession = nil
            for v in [self.titleLabel, self.subtitleLabel, self.directoryArrow, self.iconView] as [NSView] { v.alphaValue = 1 }
            for v in self.directoryButtonMap.values { v.alphaValue = 1 }
            self.applyHeaderTier(forWidth: self.bounds.width)
        }
        panel.dismissExclusionRect = window.convertToScreen(headerBar.convert(headerBar.bounds, to: nil))
        guard showPanel else { return }
        panel.show(anchoredTo: window.convertToScreen(moreButton.convert(moreButton.bounds, to: nil)),
                   side: .below, gap: FFGlassPopoverGeometry.gap(overDock: false))
    }

    private func syncDirectoryTools() {
        let tools = FFPluginHostManager.shared.directoryTools
        let keys = Set(tools.map(\.stableID))
        for key in Array(extraTools.keys) where FFDirectoryToolOrder.titles[key] == nil && !keys.contains(key) {
            if let button = extraTools.removeValue(forKey: key) {
                headerCluster.removeArrangedSubview(button)
                button.removeFromSuperview()
            }
        }
        for action in tools {
            let key = action.stableID
            if extraTools[key] == nil { addExtraTool(key, title: action.title, icon: .copy) }
            extraTools[key]?.toolTip = action.title
            extraTools[key]?.image = FFIcon.directoryPluginSymbol(action.symbolName)
            if !(directoryOrder.bar + directoryOrder.more).contains(key) { directoryOrder.more.append(key) }
        }
    }

    @objc private func directoryOrderChanged() {
        applyDirectoryToolOrder(FFDirectoryToolOrder.load())
    }

    func applyDirectoryToolOrder(_ order: FFDirectoryToolOrder) {
        directoryOrder = order
        syncDirectoryTools()
        applyHeaderTier(forWidth: bounds.width)
    }

    func directoryTitle(for key: String) -> String? { toolTitles[key] }
    var overflowDirectoryTools: [String] {
        let map = directoryButtonMap
        let titles = toolTitles
        return (directoryOrder.bar + directoryOrder.more).filter { titles[$0] != nil && map[$0]?.isHidden == true }
    }

    private func arrangeDirectoryTools(width: CGFloat, allow: Bool) {
        let map = directoryButtonMap
        let titles = toolTitles
        let sequence = (directoryOrder.bar + directoryOrder.more).filter { map[$0] != nil }
        if sequence != toolSequence {
            toolSequence = sequence
            for view in headerCluster.arrangedSubviews { headerCluster.removeArrangedSubview(view); view.removeFromSuperview() }
            for key in sequence { if let view = map[key] { headerCluster.addArrangedSubview(view) } }
            headerCluster.addArrangedSubview(moreButton)
        }
        var remaining = max(0, width - 210)
        for key in sequence {
            guard let view = map[key] else { continue }
            let cost = (key == "view" ? selectorWidth.constant : FFCardHeaderMetrics.Cluster.buttonSide) + headerCluster.spacing
            let show = allow && directoryOrder.bar.contains(key) && titles[key] != nil && cost <= remaining && (key != "inspect" || width >= 530)
            if show { remaining -= cost }
            headerCluster.setVisibilityPriority(show ? .mustHold : .notVisible, for: view)
            view.isHidden = !show
        }
        headerCluster.setVisibilityPriority(.mustHold, for: moreButton)
        moreButton.isHidden = false
    }

    private let viewSelector = FFCardViewSelector()
    private lazy var selectorWidth = viewSelector.widthAnchor.constraint(equalToConstant: 66)
    var onChooseDirectoryView: ((FFDirectoryViewMode) -> Void)?
    private var showingColumns = false
    func setColumnChoice(allowed: Bool, selected: Bool) {
        showingColumns = allowed && selected
        let count = allowed ? 3 : 2
        if viewSelector.segmentCount != count {
            viewSelector.segmentCount = count
            selectorWidth.constant = allowed ? 95 : 66
            if allowed {
                viewSelector.setImage(FFCardHeaderMetrics.Cluster.clusterIcon(.columns3), forSegment: 2)
                viewSelector.setWidth(29, forSegment: 2)
                viewSelector.setToolTip("分栏视图", forSegment: 2)
            }
        }
        updateViewModeIcon()
    }
    private var titleStart: NSLayoutConstraint!
    private var directoryArrowWidth: NSLayoutConstraint!
    private let paperEdge = CALayer()

    private var iconLeading: NSLayoutConstraint!
    private var pathTitleLimit: NSLayoutConstraint!
    var revealedAncestors: [String] {
        guard pathVisible else { return [] }
        return pathViewport.documentView?.subviews.compactMap { ($0 as? FFAncestorButton)?.path } ?? []
    }
    var ancestorButtonsForTesting: [NSButton] {
        pathViewport.documentView?.subviews.compactMap { $0 as? FFAncestorButton } ?? []
    }
    var titleOriginForTesting: CGFloat { titleLabel.frame.minX }
    private var pathVisible = false
    private var draggingFiles = false
    private var titlePathOpen = false
    private var optionHeld = false
    var onPathDrop: (([URL], String, Bool) -> Bool)?
    var onHeaderTool: ((NSView, Bool) -> Void)?
    private let sortTool = FFCapsuleIconButton(frame: .zero)
    private let displayTool = FFCapsuleIconButton(frame: .zero)
    private let inspectTool = FFCapsuleIconButton(frame: .zero)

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

    // MARK: - N02 · 四层光学材质（2026-12-02）

    /// Layer 0-a：贴地 Contact 影（定边界）。外层 layer 画 Ambient（定高度），
    /// 这一层补「卡片真的落在画布上」的那条硬边；两者都显式 shadowPath。
    private let contactShadowLayer = CALayer()
    /// Layer 0-b：焦点外散射主色 Aura。
    ///
    /// **Plan 10B-Fix · T2 起恒为关闭**（`FFCardOptics.aura` 返回 nil）：浅色白纸上那圈
    /// 主色外散射读作「脏黄 / 脏蓝雾」。图层保留是因为 `shadowPathsForTesting` 仍按三层
    /// 仅活动焦点卡显示，辅助功能降级时关闭。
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
    /// 预览卡卡头：一键交给系统默认软件打开（不关闭预览卡）。
    private var previewDefaultAppButton: NSButton?
    var onOpenPreviewWithDefaultApp: (() -> Void)?
    var previewDefaultAppButtonForTesting: NSButton? { previewDefaultAppButton }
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
    /// 06-T05：B 厚卡纸底缘切边厚度层（空卡也能看出厚度、重量与可拿起感）。
    private let cardstockBottomEdgeLayer = CAGradientLayer()
    private var cachedShadowPath: CGPath?
    private var cachedRimPath: CGPath?
    private var lastOpticsBounds: NSRect = .zero
    private var lastOpticsCornerRadius: CGFloat = -1
    private var lastRimBounds: NSRect = .zero
    /// 窗口是否处于 key 状态（失焦时整卡光学衰减 ~40%，Aura 关闭）。
    private var windowIsKey = true
    private var windowObservers: [NSObjectProtocol] = []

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
    let terminalButton: NSButton = FFCapsuleIconButton(frame: .zero)
    /// 列表 / 网格切换（square.grid.2x2 ↔ list.bullet）。
    let viewModeButton: NSButton = FFCapsuleIconButton(frame: .zero)
    /// 更多目录操作菜单（ellipsis）。
    let moreButton: NSButton = FFCapsuleIconButton(frame: .zero)
    /// Q01（2026-12-03）：分组依据重新独立成钮（插在终端与视图切换之间）。
    ///
    /// J01 曾把它塞进「更多」子菜单，代价是「当前按什么分组」在卡头上完全不可见 ——
    /// 用户看到分组标题却找不到开关，还得先点开菜单才知道自己开过。计划 Q01 把它恢复为
    /// 常驻钮：非「无」时整枚钮染强调色，一眼可读当前状态。
    let groupByButton: NSButton = FFCapsuleIconButton(frame: .zero)
    /// Q01：特殊卡（非目录卡）的单行卡头右上角关闭钮。目录卡沿用顶栏药丸关闭，不重复。
    private let closeButton: NSButton = FFCapsuleIconButton(frame: .zero)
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

    /// Plan 10C · T8：当前工具卡正文已完成边饰归一的 `tagID`（幂等键）。
    private var normalizedChromeTag: String?
    /// Plan 10C · T8：是否已排入一次异步补扫（合并同一轮里的多次挂载）。
    private var chromeWalkScheduled = false

    /// 内容宿主：调用方把真实内容视图加进来。
    ///
    /// Plan 10C · T3：**回到受圆角裁切的 `contentHost`**。
    ///
    /// 旧实现（10B-Fix）把它指向无裁切浮层里的 `overlayContentView`，好让底坞投影溢出 ——
    /// 代价是整个操作区容器（工具栏 + 文件列表）一起脱出圆角裁切，列表行从卡片圆角外面
    /// 透出来（真机 4× 放大就是「列表戳出卡角」）。
    ///
    /// 现在的分层（与 AGENTS.md §2.3 一致）：
    ///   · **内容**（文件列表 / 工具页 / 工具栏）→ 本属性 → `contentHost`（在 `clipContainer` 内，受裁切）；
    ///   · **悬浮底坞宿主** → `dockOverlayContentView`（无裁切，投影自由溢出），
    ///     由 `FFDockOverlayRelocation` 单独搬过去；左右卡与新建目录卡走 100% 同一套链路。
    var contentView: NSView { contentHost }

    /// 真正被圆角裁切壳约束的内容宿主（工具卡 / 列表内容都走这里）。
    var clippedContentView: NSView { contentHost }

    /// 卡片顶层的**无裁切浮层**内容宿主 —— **只挂载悬浮底坞宿主**（Plan 10C · T3）。
    ///
    /// 为什么不能把内容也放进来：浮层铺满整卡，内容一旦进来就不再受圆角裁切；
    /// 而底坞的投影画在子视图矩形之外，只有它在无裁切层里才不会被切成硬直线。
    var dockOverlayContentView: NSView { overlayContentView }

    var isFocused: Bool = false { didSet {
        if !isFocused && (optionHeld || titlePathOpen) {
            titlePathOpen = false
            setOptionPathPreviewVisible(false, animated: false)
        }
        applyAppearance()
    } }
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
            needsLayout = true
        }
    }

    private func updateViewModeIcon() {
        viewSelector.selectedSegment = showingColumns ? 2 : (viewMode == .list ? 0 : 1)
        let name: FFIconName = viewMode == .list ? .grid2x2 : .list
        // Plan 10C · T6：视图切换钮与同簇其它钮同字号、同字重（13pt / .semibold）。
        viewModeButton.image = FFCardHeaderMetrics.Cluster.clusterIcon(name)
        viewModeButton.toolTip = viewMode == .list ? "切换到图标视图" : "切换到列表视图"
    }

    /// N00（2026-12-02）：卡头项数改由**实时面板状态**驱动。
    ///
    /// 卡头副标题此前只读 `tab.state.files.count`（标签快照），而底坞读的是
    /// `PaneViewModel.state.files.count`（活状态）。两者在「换绑容器 / 正在加载 /
    /// 刚导航完还没写回快照」的窗口里会分叉 —— 真机实测同一张卡左边写「6 项」、
    /// 底坞写「46 项」。这里给舞台一个直接改副标题的入口，由 `handOffPaneContainers`
    /// 在绑定时按活状态回填，保证卡头与底坞同源。
    private var directoryHint = ""
    private var liveSubtitle = ""
    func setDirectoryHint(_ hint: String) {
        directoryHint = hint
        applyLiveSubtitle(liveSubtitle)
    }

    func applyLiveSubtitle(_ value: String) {
        liveSubtitle = value
        let subtitle = [directoryHint, value].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        guard subtitleLabel.stringValue != subtitle else { return }
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        superview?.needsLayout = true
    }

    /// P1-11：异步加载完成后回写卡头最新主标题（不重建整张卡、不动正文容器）。
    /// 与 `applyLiveSubtitle` 配对：内容属于哪个活会话，卡头就写哪个会话的标题与项数。
    func applyLiveTitle(_ title: String) {
        guard titleLabel.stringValue != title else { return }
        titleLabel.stringValue = title
        superview?.needsLayout = true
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
    /// Plan 10B-Fix · T3 测试钩子：顶层无裁切浮层（底坞宿主挂这里）。
    var overlayLayerForTesting: NSView { overlayLayer }
    /// Plan 10B-Fix · T3 测试钩子：浮层里的内容宿主（接管容器的真实父视图）。
    var overlayContentViewForTesting: NSView { overlayContentView }
    /// Plan 10B-Fix · T3 测试钩子：浮层绝不裁切（底缘投影的唯一边界条件）。
    var overlayClipsForTesting: Bool { overlayLayer.layer?.masksToBounds ?? true }
    /// Plan 10B-Fix · T3 测试钩子：浮层空白处必须穿透（`nil` = 事件落到下层列表）。
    func overlayHitTestAtBlankPointForTesting() -> NSView? {
        overlayLayer.hitTest(NSPoint(x: overlayLayer.bounds.midX, y: overlayLayer.bounds.midY))
    }

    // MARK: - 卡头拖拽（v0.8.1 Task 1.3）

    /// 拾起态（0.95 缩放 + -0.6 度倾斜），由卡片栈控制器驱动。
    private(set) var isLifted = false
    var onHeaderDragBegan: ((NSPoint) -> Void)?
    var onHeaderDragMoved: ((NSPoint) -> Void)?
    var onHeaderDragEnded: ((NSPoint) -> Void)?
    /// 023：卡片悬停双向呼应 / 跨窗 lifted-origin。
    var onHoverChanged: ((UUID, Bool) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?
    private(set) var isLinkedLiftOrigin = false
    private(set) var isExternalHovered = false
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
        layer?.insertSublayer(paperEdge, above: contactShadowLayer)
        paperEdge.ff_applyContinuousCorner(FFCardSurface.cornerRadius)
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
        // **W6-0A.7**：把「布局收敛后」的回调接到装饰层重排 —— 这才是正确时机。
        headerBar.onDidLayout = { [weak self] in self?.layoutHeaderDecorations() }
        // T00c（Plan 07）· 卡头必须自己裁切。
        //
        // 真机缺陷：标题缩小到 36pt 的过渡期里，按 58pt 坐标摆放的图标徽标 / 项数胶囊 /
        // 四钮会在动画若干帧内越出卡头下沿，肉眼就是「卡头上面露出一条组件边缘」。
        // 显隐虽然由 layoutHeaderDecorations 的 hide 分支管，但 CALayer 的隐式动画、
        // 以及 headerBar 高度约束先变、布局后到的中间帧，都会漏出去。从容器处裁掉最稳。
        headerBar.layer?.masksToBounds = true
        // R02：两枚装饰层压到 headerBar 最底层（at: 0），永远在图标 / 标题 / 按钮之下。
        headerLight.startPoint = CGPoint(x: 0.5, y: 1)
        headerLight.endPoint = CGPoint(x: 0.5, y: 0)
        headerBar.layer?.insertSublayer(headerLight, at: 0)
        headerBar.layer?.insertSublayer(iconBadgeLayer, at: 0)
        headerBar.layer?.insertSublayer(subtitlePillLayer, at: 0)
        headerBar.layer?.insertSublayer(headerActivePillLayer, at: 0)
        clipContainer.addSubview(headerBar)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        headerBar.addSubview(iconView)
        iconLeading = iconView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor,
                                                        constant: FFCardHeaderMetrics.horizontalInset)
        pathViewport.drawsBackground = false
        pathViewport.isHidden = true
        pathViewport.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(pathViewport)
        NSLayoutConstraint.activate([
            pathViewport.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: FFCardHeaderMetrics.horizontalInset),
            pathViewport.trailingAnchor.constraint(equalTo: iconView.leadingAnchor),
            pathViewport.heightAnchor.constraint(equalToConstant: 30),
            pathViewport.centerYAnchor.constraint(equalTo: iconView.centerYAnchor)
        ])

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        // **W9-5.7**：展开态标题 18pt **Bold**（1209 SSOT `.f-title` 700）。
        // 旧 `semibold` 与正文层级拉不开，卡头读不出「这是一张卡的标题」。
        titleLabel.font = FFDesign.Font.system(FFCardHeaderMetrics.expandedTitleSize, weight: .bold)
        titleLabel.lineBreakMode = .byTruncatingTail
        // M4（Plan 09）：单击标题 → 原地重命名（与访达一致）。
        // 用 gesture 而不是可编辑 NSTextField：标题在 99% 时间里必须是「标签」，
        // 常驻可编辑会让整张卡吃掉键盘焦点（空格 QuickLook / 方向键全失效）。
        titleLabel.isSelectable = false
        let titleClick = NSClickGestureRecognizer(target: self, action: #selector(handleTitleClick))
        titleLabel.addGestureRecognizer(titleClick)
        headerBar.addSubview(titleLabel)
        titleStart = titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6)
        directoryArrow.translatesAutoresizingMaskIntoConstraints = false
        directoryArrow.isBordered = false
        directoryArrow.title = ""
        directoryArrow.image = FFIcon.template(.chevronDown, size: 12)
        directoryArrow.contentTintColor = FFCardHeaderMetrics.Cluster.ink
        directoryArrow.toolTip = "上级目录"
        directoryArrow.target = self
        directoryArrow.action = #selector(showAncestors)
        headerBar.addSubview(directoryArrow)
        directoryArrowWidth = directoryArrow.widthAnchor.constraint(equalToConstant: 20)
        NSLayoutConstraint.activate([
            directoryArrow.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 4),
            directoryArrow.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            directoryArrow.heightAnchor.constraint(equalToConstant: 26),
            directoryArrowWidth
        ])


        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = FFDesign.Text.xs
        subtitleLabel.textColor = .secondaryLabelColor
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

        // P4：卡头无边框 SF Symbol 图标钮，24×24，间距 4。
        // H04：最左补一枚「内置终端」——此前终端只能靠 ⌘' 或菜单唤起，界面上没有入口。
        // Q01（2026-12-03）：恢复为四钮（>_ 终端 / 分组依据 / ⊞≣ 视图 / … 更多）。
        // Q04：四钮容器用原生 NSStackView —— 停用某个插件时调 setVisibilityPriority(.notVisible)
        // 就能让该钮真正退出布局（isHidden 只是不绘制，约束照算，会留一整枚空洞）。
        // Plan 10C · T6：三组玻璃簇的统一内距（旧值 4 会让 26pt 的钮互相贴死，
        // 玻璃胶囊里读作一整条无分隔的灰带）。
        headerCluster.orientation = .horizontal
        headerCluster.alignment = .centerY
        headerCluster.spacing = FFCardHeaderMetrics.Cluster.spacing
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
        // **P14-B2（新需求 #2）**：移除卡片右上角按钮的液态玻璃壳，改为无底粗线性图标按钮。
        headerClusterCapsule.showsBackdrop = false
        headerClusterCapsule.showsGlass = false
        headerClusterCapsule.isHidden = true
        headerClusterGlass = nil

        viewSelector.segmentCount = 2
        viewSelector.trackingMode = .selectOne
        viewSelector.translatesAutoresizingMaskIntoConstraints = false
        for (index, icon) in [FFIconName.list, .grid2x2].enumerated() {
            viewSelector.setImage(FFCardHeaderMetrics.Cluster.clusterIcon(icon), forSegment: index)
            viewSelector.setWidth(29, forSegment: index)
            viewSelector.setToolTip(index == 0 ? "列表视图" : "图标视图", forSegment: index)
        }
        viewSelector.toolTip = "列表 / 图标视图"
        viewSelector.target = self
        viewSelector.action = #selector(selectDirectoryView)
        headerCluster.addArrangedSubview(viewSelector)
        for (button, icon, tip) in [
                                    (sortTool, FFIconName.arrowUpDown, "排序方式"),
                                    (groupByButton, FFIconName.groupBy, "分组依据"),
                                    (displayTool, FFIconName.displaySettings, "显示选项"),
                                    (inspectTool, FFIconName.info, "显示简介"),
                                    (terminalButton, FFIconName.terminal, "内置终端 (⌘')"),
                                    (moreButton, FFIconName("ellipsis"), "更多操作")] {
            button.isBordered = false
            button.bezelStyle = .inline
            button.imagePosition = .imageOnly
            button.setButtonType(.momentaryPushIn)
            // Plan 10C · T6：三簇图标统一 13pt + .semibold（旧值 12 与操作簇 / 插件簇
            // 的 15 混用，同一行里图标大小不一）。字重只在**这三簇**局部覆盖，
            // 全局唯一真源 FFIcon.defaultSymbolWeight 不动。
            button.image = FFCardHeaderMetrics.Cluster.clusterIcon(icon)
            button.contentTintColor = FFCardHeaderMetrics.Cluster.ink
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
            // Plan 10C · T6：簇与簇间距统一走 Cluster.interClusterSpacing（6pt）。
            folderOpsCluster.trailingAnchor.constraint(
                equalTo: headerCluster.leadingAnchor,
                constant: -FFCardHeaderMetrics.Cluster.interClusterSpacing),
            folderOpsCluster.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
            folderOpsCluster.heightAnchor.constraint(equalToConstant: FFCardFolderOpsCluster.Metrics.height),
        ])
        headerTrailingControls.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTrailingControls)
        NSLayoutConstraint.activate([
            // 操作簇存在时，插件簇让位到它的左侧；三者共用同一条中线。
            //
            // Plan 10C · T6：簇间距收敛到唯一 token（旧值 6 与上面那条各写一份）。
            // Wave 4A · W4A-0.1：外框高度 28 → **引用 `Cluster.height`（26）**。
            //
            // 旧值 28 与 `FFCardPluginPillSlot.Metrics.slotHeight`（26）不一致：
            // 插件槽自己已经钉到 26，外框还给 28 就等于「槽 26、容器 28」——
            // 药丸在宿主里垂直居中后上下多出 1pt，与同排的文件夹操作簇、视图簇
            // （都是 26）顶线错开，真机可见「插件药丸比旁边圆钮高出/低进一截」。
            // 现在两处都从 `Cluster.height` 取值，单源、不可能再漂移。
            headerTrailingControls.trailingAnchor.constraint(
                equalTo: folderOpsCluster.leadingAnchor,
                constant: -FFCardHeaderMetrics.Cluster.interClusterSpacing),
            headerTrailingControls.centerYAnchor.constraint(equalTo: headerCluster.centerYAnchor),
            headerTrailingControls.heightAnchor.constraint(
                equalToConstant: FFCardHeaderMetrics.Cluster.height),
            headerTrailingControls.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
        ])
        headerTrailingControls.onPluginAction = { [weak self] pluginID in
            self?.handleHeaderPluginAction(pluginID)
        }
        headerTrailingControls.onManagePlugins = { [weak self] in
            self?.onRequestManagePlugins?()
        }
        headerTrailingControls.onPinnedListChanged = { [weak self] in
            guard let self else { return }
            self.reloadHeaderPluginSlotDeduplicatingNativeTerminal()
        }
        deduplicateNativeTerminalInHeaderPluginSlot()

        // Q01：特殊卡右上角关闭钮。与目录四钮同一套极简图标钮样式，单独 addSubview。
        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.imagePosition = .imageOnly
        closeButton.setButtonType(.momentaryPushIn)
        // Plan 10C · T6：特殊卡关闭钮与目录卡三簇同字号、同字重（13pt / .semibold）。
        closeButton.image = FFCardHeaderMetrics.Cluster.clusterIcon(.x)
        closeButton.contentTintColor = FFCardHeaderMetrics.Cluster.ink
        closeButton.toolTip = "关闭卡片"
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.isHidden = true
        headerBar.addSubview(closeButton)

        updateViewModeIcon()
        updateGroupByIcon()
        for tool in [sortTool, displayTool, inspectTool] {
            tool.widthAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide).isActive = true
            tool.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide).isActive = true
            tool.action = #selector(openHeaderTool(_:))
        }
        headerCluster.arrangedSubviews.forEach { addToolPress($0) }
        addExtraTool("sync", title: "文件夹同步", icon: .refreshCw)
        addExtraTool("duplicates", title: "文件查重", icon: .copy)
        NotificationCenter.default.addObserver(self, selector: #selector(directoryOrderChanged),
                                               name: FFDirectoryToolOrder.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(directoryOrderChanged),
                                               name: FFPluginHostManager.toolbarChanged, object: nil)
        syncDirectoryTools()
        terminalButton.action = #selector(handleTerminal)
        groupByButton.action = #selector(handleGroupBy)
        viewModeButton.action = #selector(handleViewMode)
        moreButton.action = #selector(handleMoreMenu)

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.addSubview(contentHost)

        // Plan 10B-Fix · T3：浮层在裁切壳**之后**加入（视觉上盖住它），四边与其同帧。
        overlayLayer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlayLayer)
        overlayContentView.translatesAutoresizingMaskIntoConstraints = false
        overlayLayer.addSubview(overlayContentView)
        NSLayoutConstraint.activate([
            overlayLayer.topAnchor.constraint(equalTo: topAnchor),
            overlayLayer.leadingAnchor.constraint(equalTo: leadingAnchor),
            overlayLayer.trailingAnchor.constraint(equalTo: trailingAnchor),
            overlayLayer.bottomAnchor.constraint(equalTo: bottomAnchor),
            // 与 `contentHost` 严格同帧（卡头下沿 → 卡底 −8 / 左右各 10）：
            // 接管容器搬进来后，工具栏与列表的位置与 10B 之前逐点一致。
            overlayContentView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            overlayContentView.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                        constant: FFCardStackVisual.safeHorizontalInset),
            overlayContentView.trailingAnchor.constraint(equalTo: trailingAnchor,
                                                         constant: -FFCardStackVisual.safeHorizontalInset),
            overlayContentView.bottomAnchor.constraint(equalTo: bottomAnchor,
                                                       constant: -FFCardStackVisual.safeVerticalInset),
        ])

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.font = FFDesign.Text.caption
        placeholderLabel.textColor = .tertiaryLabelColor
        placeholderLabel.alignment = .center
        placeholderLabel.maximumNumberOfLines = 3
        placeholderLabel.lineBreakMode = .byWordWrapping
        placeholderLabel.stringValue = "点按此卡切到该标签"
        clipContainer.addSubview(placeholderLabel, positioned: .above, relativeTo: contentHost)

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

        // Wave 4A · W4A-1.2：卡片级弹窗叠加层 —— `clipContainer` 的最后一层，
        // 铺满整张卡并**继承圆角裁切**（这是作用域隔离的物理保证）。
        cardDialogOverlayView.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.addSubview(cardDialogOverlayView)
        NSLayoutConstraint.activate([
            cardDialogOverlayView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            cardDialogOverlayView.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            cardDialogOverlayView.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            cardDialogOverlayView.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),
        ])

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
            equalTo: directoryArrow.trailingAnchor, constant: 12)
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
        pathTitleLimit = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerBar.trailingAnchor, constant: -42)
        titleTrailingToFolderButtons = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: headerCluster.leadingAnchor, constant: -6)
        titleTrailingToCloseButton = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6)
        subtitleTrailingToFolderButtons = subtitleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: headerCluster.leadingAnchor, constant: -12)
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
            iconLeading,
            iconView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,

            titleStart,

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
            // Plan 10C · T6：四钮簇与三玻璃簇统一 26pt 高（旧值 24 比相邻的操作簇
            // 24 / 插件簇 28 各差一档，一行里三个玻璃高度肉眼可辨）。
            headerCluster.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            headerCluster.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.height),

            terminalButton.widthAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),
            terminalButton.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),
            groupByButton.widthAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),
            groupByButton.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),
            selectorWidth,
            moreButton.widthAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),
            moreButton.heightAnchor.constraint(equalToConstant: FFCardHeaderMetrics.Cluster.buttonSide),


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
        if cardID != model.id, cardDialogHostedCardID != nil, cardDialogHostedCardID != model.id {
            cardDialogHosting?.removeFromSuperview()
            cardDialogHosting = nil
            cardDialogHostedCardID = nil
        }
        if cardID != model.id || cardKind != model.kind {
            endDirectoryEditing()
            draggingFiles = false
            titlePathOpen = false
            setOptionPathPreviewVisible(false, animated: false)
        }
        cardKind = model.kind
        cardID = model.id
        // 02 终局：弹框宿主首次真正需要时懒加载，不在每张卡 apply 时急切建 SwiftUI 树。
        ensureCardDialogHostingIfNeeded()
        titleLabel.stringValue = model.title
        directoryHint = ""
        applyLiveSubtitle(model.subtitle)
        iconView.image = FFIcon.template(Self.iconName(for: model.kind),
                                         size: FFCardHeaderMetrics.expandedIconSize)
        // Plan 10B · T4：卡头图标走强调色的可读前景版本（黄 `#FFD60A` 在白卡头上
        // 只有约 1.4:1，图标会糊成一块亮黄）。底色填充仍用 `FFAccent.current`。
        iconView.contentTintColor = isFocused ? FFAccent.readableForeground() : .secondaryLabelColor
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
        titleLabel.menu = nil
        if isFolderCard {
            let menu = NSMenu()
            appendDirectoryPathActions(to: menu)
            menu.addItem(withTitle: "重命名…", action: #selector(renameCurrentDirectory), keyEquivalent: "").target = self
            titleLabel.menu = menu
        }
        if case .preview = model.kind {
            if previewDefaultAppButton == nil {
                let b = NSButton(title: "用默认软件打开", target: self,
                                 action: #selector(handleOpenPreviewWithDefaultApp))
                b.bezelStyle = .rounded
                b.controlSize = .small
                b.font = .systemFont(ofSize: 11, weight: .medium)
                b.translatesAutoresizingMaskIntoConstraints = false
                headerBar.addSubview(b)
                NSLayoutConstraint.activate([
                    b.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
                    b.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
                ])
                previewDefaultAppButton = b
            }
            previewDefaultAppButton?.isHidden = false
        } else {
            previewDefaultAppButton?.isHidden = true
        }
        // Q01：目录卡 / 特殊卡两套卡头。特殊卡固定 42pt 单行，面包屑与四枚目录钮全隐。
        headerMode = isFolderCard ? .folder : .special
        closeButton.isHidden = isFolderCard
        subtitleLabel.font = FFDesign.Font.system(11, weight: .regular)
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

    @objc private func handleOpenPreviewWithDefaultApp() {
        onOpenPreviewWithDefaultApp?()
    }

    /// 滚动越过 16pt → 收起；回到顶部自动展开。由内容列表的滚动回调驱动。
    func setCompactHeader(_ compact: Bool) {
        guard isCompactHeader != compact else { return }
        isCompactHeader = compact
        applyHeaderState(animated: window?.isVisible ?? false)
    }

    // MARK: - M4（Plan 09）· 目录卡头三档渐进收纳

    /// 当前卡头档位（宽 / 中 / 窄），由卡片自身宽度决定。
    private(set) var headerTier: FFCardHeaderTier = .wide

    // MARK: - 卡片级弹窗宿主（Wave 4B · W4B-0.1）

    /// 卡片级弹窗 / Toast 的 SwiftUI 宿主（懒建，随卡片存活）。
    private var cardDialogHosting: FFPassThroughHostingView<FFCardDialogOverlayView>?

    /// 当前承载的 cardID（幂等：同一张卡反复 `apply` 不重建宿主）。
    private var cardDialogHostedCardID: UUID?
    private var dialogDemandCancellables: Set<AnyCancellable> = []
    private var hasObservedDialogDemand = false

    private func observeCardDialogDemandIfNeeded() {
        guard !hasObservedDialogDemand else { return }
        hasObservedDialogDemand = true
        FFGlassDialogPresenter.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.ensureCardDialogHostingIfNeeded() }
            }
            .store(in: &dialogDemandCancellables)
        FFGlassToastManager.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.ensureCardDialogHostingIfNeeded() }
            }
            .store(in: &dialogDemandCancellables)
    }

    /// 首次出现本卡作用域的弹窗 / Toast 时才挂载 SwiftUI 宿主。
    private func ensureCardDialogHostingIfNeeded() {
        observeCardDialogDemandIfNeeded()
        guard let cardID else { return }
        let presenter = FFGlassDialogPresenter.shared
        let hasDialog = presenter.activeDialog != nil && presenter.activeScope == .card(cardID)
        let hasCardToast = FFGlassToastManager.shared.visible.contains { $0.scope == .card(cardID) }
        guard hasDialog || hasCardToast else { return }
        guard clipContainer.bounds.width > 1, clipContainer.bounds.height > 1 else {
            pendingCardDialogCardID = cardID
            return
        }
        installCardDialogOverlayIfNeeded(cardID: cardID)
        pendingCardDialogCardID = nil
    }

    /// 把 `FFCardDialogOverlayView` 挂进 `cardDialogOverlayView`（裁切容器内，继承 16pt 圆角）。
    ///
    /// **穿透铁律**：宿主是 `FFPassThroughHostingView`，空白处 `hitTest` 返回 nil，
    /// 所以这张卡平时照常可点、可拖、可选文件；只有真正弹出时才吃掉那块区域。
    private func installCardDialogOverlayIfNeeded(cardID: UUID) {
        if let hosting = cardDialogHosting, cardDialogHostedCardID == cardID {
            // 已挂载：**不再**重建 `rootView`。
            //
            // 弹体宽度夹紧读的是 `FFCardDialogOverlayView` 内部的 `GeometryReader`
            // （真实布局宽度），不是建视图时传进来的那个快照 —— 所以卡片宽度变化
            // 会被 SwiftUI 自己感知并重算，无需整树重建。
            // 每次 `apply(model:)` 都赋一次 `rootView` 反而会丢掉视图状态（弹窗动画断帧）。
            return
        }
        cardDialogHosting?.removeFromSuperview()
        let hosting = FFPassThroughHostingView(rootView: makeCardDialogRoot(cardID: cardID))
        // W4C-2：卡片级宿主按「本卡有无弹窗 / Toast」判定是否吞掉点击。
        hosting.shouldInterceptHitTest = { [weak hosting] point in
            guard let hosting else { return false }
            return FFCardDialogOverlayView.shouldIntercept(
                point: point,
                hostBounds: hosting.bounds,
                cardID: cardID,
                dockHeight: 0,
                presenter: .shared,
                toastManager: .shared)
        }
        hosting.translatesAutoresizingMaskIntoConstraints = false
        cardDialogOverlayView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: cardDialogOverlayView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: cardDialogOverlayView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: cardDialogOverlayView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: cardDialogOverlayView.bottomAnchor),
        ])
        cardDialogHosting = hosting
        cardDialogHostedCardID = cardID
    }

    /// 卡片有实际尺寸后才挂载弹窗宿主（含 `layout()` 里的补挂）。
    ///
    /// 为什么必须延后：`apply(model:)` 发生在卡片尚未布局时（宽高都是 0）。
    /// 此时把 `NSHostingView` 挂进零尺寸容器，SwiftUI 内部的文本/图标约束
    /// 会与 `NSAutoresizingMaskLayoutConstraint(width == 0)` 直接冲突 ——
    /// 真机表现为控制台每帧刷屏，界面表现为弹窗内容被压成 0 宽不可见。
    /// 这里把「要挂的那张卡」记下来，等 `layout()` 拿到真实尺寸再补。
    private var pendingCardDialogCardID: UUID?

    private func installCardDialogOverlayDeferred(cardID: UUID) {
        _ = cardID
        ensureCardDialogHostingIfNeeded()
    }

    /// 构造卡片级叠加视图的根。
    ///
    /// W4C-2：**不再传静态 `cardWidth`** —— 弹体夹紧改由视图内部 `GeometryReader` 实时读取，
    /// 卡片拖中缝 / 单双栏切换后立即生效。
    private func makeCardDialogRoot(cardID: UUID) -> FFCardDialogOverlayView {
        FFCardDialogOverlayView(presenter: .shared,
                                toastManager: .shared,
                                cardID: cardID,
                                dockHeight: 0)
    }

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
        // 中卡先收检查，窄卡收进更多。
        let isFolderCard: Bool
        if case .folder = cardKind { isFolderCard = true } else { isFolderCard = false }
        guard isFolderCard else { return }
        let fontSize: CGFloat = isCompactHeader || width <= 400 ? 16 : (width <= 530 ? 18 : 20)
        if titleLabel.font?.pointSize != fontSize { titleLabel.font = FFDesign.Font.system(fontSize, weight: .bold) }
        let hideCount = width <= 530 || subtitleLabel.stringValue.isEmpty
        if subtitleLabel.isHidden != hideCount { subtitleLabel.isHidden = hideCount }
        let keepAll = tier.showsFolderOrbs
        arrangeDirectoryTools(width: width, allow: keepAll)
        headerTrailingControls.isHidden = true
        headerTrailingControls.setCompact(!tier.expandsPluginPill)
        // **W9-5.1（P0）**：把**整卡真实宽度**注入插件槽。
        //
        // 插件槽内部旧判据用 `bounds.width`（它自己的 ~70pt 宽）跟 450 比 —— 永远小于，
        // 于是所有常驻插件图标被永久隐藏。宽度档位必须由宿主卡片决定，这里就是唯一真源。
        headerTrailingControls.pluginSlot.hostCardWidth = width
        // P11：原生终端钮在中/宽目录卡头可见时，插件槽不重复渲染同一枚终端。
        // 只调轻量的显隐过滤，不在这里重建按钮（每帧 layout 都调用本函数）。
        deduplicateNativeTerminalInHeaderPluginSlot()
        // M6（Plan 09.1）· 文件夹操作簇：宽卡三钮 / 中卡单钮 / 窄卡整簇退场（功能并进「更多」）。
        // 退场必须走 setSuppressed：isHidden 不传播到子视图，只设本层时胶囊里那 3 枚
        // 按钮仍算「可见」，窄卡的可见按钮计数会从 1 变成 4~5 枚（实测 5 枚）。
        folderOpsCluster.setSuppressed(true)
        needsLayout = true
        guard tierChanged else { return }
        if animated, window?.isVisible == true {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FFMotionTokens.headerCompactDuration
                ctx.allowsImplicitAnimation = true
                self.needsLayout = true
            }
        } else {
            self.needsLayout = true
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
            iconSide = 0
        }
        // 面包屑只在「目录卡 + 展开态」出现：紧凑态要按计划把空间还给列表；
        // 特殊卡没有路径可走，恒隐。

        let apply = {
            self.headerHeightConstraint.constant = height
            // **W9B-5.2**：展开态 `.bold`、紧凑态 `.semibold`（1209：18pt Bold / 13.5pt Semibold）。
            let titleWeight: NSFont.Weight = (!special && !compact) ? .bold : .semibold
            self.titleLabel.font = FFDesign.Font.system(size, weight: titleWeight)
            self.titleTopConstraint.isActive = false
            self.iconView.isHidden = !special
            self.directoryArrow.isHidden = special
            self.directoryArrowWidth.constant = special ? 0 : 20
            self.titleStart.constant = special ? 6 : 0
            self.iconLeading.constant = self.pathVisible ? self.iconLeading.constant : (special ? 12 : 16)
            self.titleCenterConstraint.constant = special || compact ? 0 : 3
            self.iconWidthConstraint.constant = iconSide
            self.iconHeightConstraint.constant = iconSide
            self.titleCenterConstraint.isActive = true
            self.breadcrumbBar.isHidden = true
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
            self.titleTrailingToFolderButtons.isActive = !special && !self.pathVisible
            self.subtitleTrailingToFolderButtons.isActive = !special && !self.pathVisible
            self.titleTrailingToCloseButton.isActive = special
            self.subtitleTrailingToCloseButton.isActive = special
            // R02：连体玻璃胶囊只服务目录四钮；特殊卡用关闭钮，胶囊必须退场。
            //
            // Plan 10C · T6 改口径：**紧凑态不再隐藏胶囊**。旧实现隐藏它是因为
            // 36pt 头里放不下 28pt 的胶囊（上下各只剩 4pt，比净空区 8pt 还小）；
            // 现在紧凑头 42pt、簇高 26pt，(42−26)/2 = 8pt 恰好落在净空线上，
            // 三簇玻璃在收起态仍然完整可读 —— 这正是「平滑收敛为 42pt 紧凑头」的观感。
            self.headerClusterGlass?.isHidden = special
            // H04（Plan 08 · M2）：插件药丸同理 —— 特殊卡、36pt 紧凑态、窄档卡头一律退场，
            // 绝不挤压右侧四钮（否则窄卡上拼图钮会把「更多」顶出右沿）。
            //
            // 注意这里必须把**档位**也并进判据：applyHeaderTier 已经按宽度收过一次，
            // 若 applyHeaderState 只用「特殊 / 紧凑」两个条件重写 isHidden，就会把窄卡
            // 刚刚收掉的药丸又放回屏幕（两处所有权争夺同一属性，后写者赢）。
            let tierFoldsExtras = true
            // Plan 10C · T6：同上 —— 紧凑态 42pt 里插件拼图钮（26pt）仍有 8pt 净空，
            // 不再整簇退场；折叠成「只留拼图钮」仍由 setCompact 表达。
            self.headerTrailingControls.isHidden = special || tierFoldsExtras
            self.headerTrailingControls.setCompact(special || !self.headerTier.expandsPluginPill)
            // M6（Plan 09.1）：操作簇同样只属于「目录卡 + 展开态」；特殊卡 / 36pt 紧凑态 /
            // 窄档一并退场（功能并进「更多」）。同 applyHeaderTier：退场要贯穿到两枚胶囊内
            // 的按钮（isHidden 不传播），所以走 setSuppressed 而不是写 isHidden。
            // **W9B-5.2**：42pt 紧凑态**不再**隐藏操作簇（旧值含 `isCompactHeader`）。
            //
            // 42pt 头里 26pt 按钮组上下仍有 8pt 净空，完全放得下；而旧写法在滚动收起后
            // 把「新建/详情/分享」整簇抹掉，用户滚一下列表就发现卡头按钮凭空消失。
            // 按钮形态唯一由**卡片宽度档位**决定（`tierFoldsExtras`）。
            self.folderOpsCluster.setSuppressed(true)
            // T00c（Plan 07）：几何一改就**当场**重排装饰层，不等下一个 layout 周期。
            // 收起动画是 0.16s 级的隐式动画，期间 layout() 未必被调用（宽度没变、只有高度约束变），
            // 装饰层就会带着 58pt 的旧 frame 停在屏幕上越界露边。
            self.headerBar.needsLayout = true
            self.layoutHeaderDecorations()
            self.superview?.needsLayout = true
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
        viewSelector.isHidden = !isFolderCard
        for button in [terminalButton, groupByButton, moreButton] {
            button.isHidden = !isFolderCard
        }
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: groupByButton)
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: viewSelector)
        headerCluster.setVisibilityPriority(isFolderCard ? .mustHold : .notVisible, for: moreButton)
        if !isFolderCard {
            for tool in extraTools.values { tool.isHidden = true }
            for tool in [sortTool, displayTool, inspectTool] {
                headerCluster.setVisibilityPriority(.notVisible, for: tool)
                tool.isHidden = true
            }
        }
        headerCluster.setVisibilityPriority(.notVisible, for: terminalButton)
        terminalButton.isHidden = true
        needsLayout = true
    }

    /// Q04：内置插件开关变化 → 重算卡头四钮（零重启即时生效）。
    @objc private func handlePluginsDidChange(_ note: Notification) {
        let isFolderCard: Bool
        if case .folder = cardKind { isFolderCard = true } else { isFolderCard = false }
        applyHeaderButtonVisibility(isFolderCard: isFolderCard)
        applyHeaderState(animated: false)
        // P11：终端启停会改变原生 terminalButton 是否可见，需同步重画插件槽去重结果。
        reloadHeaderPluginSlotDeduplicatingNativeTerminal()
    }

    /// P11：当原生卡头 `terminalButton` 可见时，插件槽隐藏自己重复的终端快捷图标，
    /// 保留其余已固定插件（及拼图收纳钮）。只影响卡头展示，不改写固定清单存储。
    /// 在目录卡头配置 / 档位变化 / 插件启停及 Pin 列表变化时调用。
    private func reloadHeaderPluginSlotDeduplicatingNativeTerminal() {
        headerTrailingControls.reloadPinnedPlugins()
        deduplicateNativeTerminalInHeaderPluginSlot()
    }

    /// 仅做过重复项过滤（不重建插件按钮）；档位/布局每帧重算时不会销毁重建正在
    /// 响应悬停/拖拽的插件钮。
    private func deduplicateNativeTerminalInHeaderPluginSlot() {
        // 白名单只允许改本卡 UI 文件：不改插件槽存储/组件，直接在卡头配置/刷新后
        // 把重复的终端副本设为 hidden + 从 NSStackView 布局中排除（notVisible）。
        // 注意：不能把按钮从 superview/arrangedSubviews 里摘掉 —— 插件槽的私有
        // pluginButtons 仍持有它，下一次 reloadPinnedPlugins 会对已摘除项调用
        // removeArrangedSubview 触发 NSStackView 断言（实测崩溃）。
        guard terminalButtonVisibleInHeader else { return }
        let slot = headerTrailingControls.pluginSlot
        let duplicateID = FFBuiltinPlugins.terminalID
        func suppressDuplicate(in root: NSView) {
            if let button = root as? FFPillPluginButton, button.pluginID == duplicateID {
                // NSStackView 的 .notVisible + alpha 0 让按钮退出布局与绘制，但实例仍在
                // 私有 pluginButtons 中；插件槽下一次 reload / 折叠仍可安全操作它。
                (button.superview as? NSStackView)?.setVisibilityPriority(.notVisible, for: button)
                button.alphaValue = 0
                button.isHidden = true
                button.isEnabled = false
                return
            }
            for child in root.subviews { suppressDuplicate(in: child) }
        }
        suppressDuplicate(in: slot)
    }

    /// 原生终端钮当前可见 = 目录卡头且终端插件启用且档位显示操作钮且显式未隐藏。
    private var terminalButtonVisibleInHeader: Bool {
        guard !terminalButton.isHidden else { return false }
        guard case .folder = cardKind else { return false }
        return headerMode == .folder && headerTier.showsFolderOrbs
            && FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.terminalID)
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
        [viewSelector, sortTool, groupByButton, displayTool, inspectTool, moreButton]
            .map { $0.convert($0.bounds, to: headerBar) }
    }
    /// G03B 测试钩子：副标题在 headerBar 坐标系里的 frame。
    var subtitleFrameForTesting: CGRect { subtitleLabel.convert(subtitleLabel.bounds, to: headerBar) }
    /// G03B 测试钩子：四枚按钮各自的 tooltip（语义对齐的判据）。
    var headerButtonToolTipsForTesting: [String] {
        [viewSelector, sortTool, groupByButton, displayTool, inspectTool, moreButton].map { $0.toolTip ?? "" }
    }

    /// M4（Plan 09）：**仅可见**按钮的 tooltip 列表（三档折叠的判别性探针）。
    ///
    /// 上面那个不带过滤的版本会把已折叠的钮也算进来 —— 用它断言窄卡「只剩一枚」
    /// 永远不可能成立（数组恒长 4）。折叠语义必须按 `isHidden` 过滤后才可断言。
    var headerVisibleButtonToolTipsForTesting: [String] {
        [viewSelector, sortTool, groupByButton, displayTool, inspectTool, moreButton]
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
        !groupByButton.isHidden && !viewSelector.isHidden && !moreButton.isHidden
    }

    /// Q01 测试钩子：特殊卡右上角关闭钮是否可见（目录卡必须为 false）。
    var closeButtonVisibleForTesting: Bool { !closeButton.isHidden }

    /// Q01：分组依据钮的激活态 —— 非「无」时染强调色，一眼看出当前开着分组。
    private func updateGroupByIcon() {
        let active = groupBy != "none"
        groupByButton.contentTintColor = active ? FFAccent.current : FFCardHeaderMetrics.Cluster.ink
        let title = PaneToolbar.groupByOptions.first { $0.key == groupBy }?.title ?? "无"
        groupByButton.toolTip = active ? "分组依据：" + title : "分组依据"
        // R02：激活微胶囊的位置/显隐跟着状态走，必须重排一次。
        needsLayout = true
    }

    @objc private func handleGroupBy() { onShowGroupByMenu?(groupByButton) }

    @objc private func handleClose() { onRequestClose?() }

    /// H04：终端钮的激活态（强调色）与常态（次要灰）。
    private func updateTerminalIcon() {
        terminalButton.contentTintColor = isTerminalOpen ? FFAccent.current : FFCardHeaderMetrics.Cluster.ink
        terminalButton.toolTip = isTerminalOpen ? "关闭内置终端 (⌘')" : "内置终端 (⌘')"
        // R02：终端开合会改变激活微胶囊的落点。
        needsLayout = true
    }

    @objc private func handleTerminal() {
        // Q04：终端插件被停用时入口已经隐藏；这里再守一道，避免快捷键/旧引用把它叫起来。
        guard FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.terminalID) else { return }
        onToggleTerminal?()
    }

    @objc private func selectDirectoryView() {
        if let onChooseDirectoryView {
            let index = viewSelector.selectedSegment
            guard (0..<viewSelector.segmentCount).contains(index) else { return }
            showingColumns = index == 2
            onChooseDirectoryView(index == 2 ? .columns : (index == 1 ? .grid : .list))
            return
        }
        let requested: ViewMode = viewSelector.selectedSegment == 0 ? .list : .grid
        if requested != viewMode { onToggleViewMode?() }
        updateViewModeIcon()
    }

    @objc private func showAncestors() {
        makeAncestorMenu()?.popUp(positioning: nil, at: .zero, in: directoryArrow)
    }

    func makeAncestorMenu() -> NSMenu? {
        guard case .folder(let url) = cardKind else { return nil }
        let menu = NSMenu()
        let volume = FFBreadcrumbSegments.volumeRoot(of: url.path)
        for part in FFBreadcrumbSegments.make(for: url.path, volumeName: { FileManager.default.displayName(atPath: $0) }).dropLast().reversed() {
            let item = menu.addItem(withTitle: part.name, action: #selector(openAncestor(_:)), keyEquivalent: "")
            item.target = self
            // Keep the icon in the title even when AppKit omits the menu image column.
            let icon: NSImage
            if part.path == volume {
                icon = FFIcon.image(.hardDrive, size: 16, color: .labelColor)
            } else {
                icon = FFStandardLocationIcon.tintedIcon(forPath: part.path, side: 16, tint: .labelColor)
                    ?? FFIcon.image(.folder, size: 16, color: .labelColor)
            }
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = NSRect(x: 0, y: -3, width: 16, height: 16)
            let label = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
            label.append(NSAttributedString(string: "  " + part.name))
            item.attributedTitle = label
            item.setAccessibilityLabel(part.name)
            item.representedObject = part.path
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        appendDirectoryPathActions(to: menu)
        return menu
    }

    private func appendDirectoryPathActions(to menu: NSMenu) {
        let go = menu.addItem(withTitle: "前往文件夹…", action: #selector(requestDirectoryPath), keyEquivalent: "g")
        go.keyEquivalentModifierMask = [.command, .shift]
        go.target = self
        menu.addItem(withTitle: "复制当前路径", action: #selector(copyDirectoryPath), keyEquivalent: "").target = self
    }

    @objc private func requestDirectoryPath() { onRequestPathEdit?() }

    @objc private func openAncestor(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { onBreadcrumbSelect?(path) }
    }

    @objc private func handleViewMode() { onToggleViewMode?() }

    @objc private func handleMoreMenu() { onShowMoreMenu?(moreButton) }

    /// 06-T05 / 06-2：按住 Option 或起拖时，右侧工具按钮平稳退场为祖先路径让位，
    /// 保持卡头高度严格不变（不挤压列表或底坞）。
    func setOptionPathPreviewVisible(_ visible: Bool, animated: Bool = true) {
        optionHeld = visible
        updatePathReveal(animated: animated)
    }

    static func fileDrag(in window: NSWindow?, active: Bool) {
        func visit(_ view: NSView) {
            if let card = view as? FFWorkspaceCardView {
                guard !card.isHiddenOrHasHiddenAncestor || !active else { return }
                card.draggingFiles = active
                card.updatePathReveal(animated: true)
                return
            }
            view.subviews.forEach(visit)
        }
        if let content = window?.contentView { visit(content) }
    }

    @objc private func copyDirectoryPath() {
        guard case .folder(let url) = cardKind else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc private func openHeaderTool(_ sender: NSButton) {
        if sender === inspectTool { onRequestShowInfo?() }
        else { onHeaderTool?(sender, sender === sortTool) }
    }

    private func updatePathReveal(animated: Bool) {
        guard case .folder(let url) = cardKind else { return }
        let show = draggingFiles || optionHeld || titlePathOpen
        guard pathVisible != show else { return }
        let segments = FFBreadcrumbSegments.make(for: url.path) {
            FileManager.default.displayName(atPath: $0)
        }.dropLast()
        guard !show || !segments.isEmpty else { return }
        pathVisible = show
        if show {
            let row = NSView()
            var x: CGFloat = 0
            for segment in segments {
                let button = FFAncestorButton(frame: .zero)
                button.path = segment.path
                button.toolTip = segment.path
                button.title = segment.name + "  ›"
                button.imagePosition = .noImage
                button.isBordered = false
                button.font = FFDesign.Font.system(13, weight: .medium)
                button.contentTintColor = .secondaryLabelColor
                button.cell?.lineBreakMode = .byTruncatingMiddle
                button.onOpen = { [weak self] path in self?.onBreadcrumbSelect?(path) }
                button.onDrop = { [weak self] urls, path, command in
                    self?.onPathDrop?(urls, path, command) ?? false
                }
                button.frame = NSRect(x: x, y: 0, width: min(152, max(34, button.fittingSize.width + 8)), height: 30)
                row.addSubview(button)
                x = button.frame.maxX
            }
            row.frame = NSRect(x: 0, y: 0, width: x, height: 30)
            pathViewport.documentView = row
            pathViewport.isHidden = false
        }
        let available = max(0, bounds.width - min(bounds.width * 0.38, 180, max(72, titleLabel.intrinsicContentSize.width)) - 84)
        let reveal = show ? min(available, pathViewport.documentView?.frame.width ?? 0) : 0
        layoutHeaderDecorations()
        titleTrailingToFolderButtons.isActive = !show
        subtitleTrailingToFolderButtons.isActive = !show
        pathTitleLimit.isActive = show
        headerBar.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.21 : 0
            context.allowsImplicitAnimation = context.duration > 0
            iconLeading.constant = 16 + reveal
            directoryArrow.alphaValue = show ? 0 : 1
            headerCluster.alphaValue = show ? 0 : 1
            subtitleLabel.alphaValue = show ? 0 : 1
            pathViewport.alphaValue = show ? 1 : 0
            headerBar.layoutSubtreeIfNeeded()
            if show, let row = pathViewport.documentView {
                row.scroll(NSPoint(x: max(0, row.frame.width - reveal), y: 0))
            }
        } completionHandler: { [weak self] in
            guard let self, !self.pathVisible else { return }
            self.pathViewport.isHidden = true
            self.pathViewport.documentView = nil
        }
    }

    @objc func handleTitleClick() {
        guard case .folder = cardKind else { return }
        titlePathOpen.toggle()
        updatePathReveal(animated: true)
    }

    @objc private func renameCurrentDirectory() {
        guard case .folder(let url) = cardKind, url.path != "/" else { return }
        onRenameTitle?(url.lastPathComponent)
    }

    /// 供测试：标题是否挂上了「单击即改名」手势。
    var titleHasRenameGestureForTesting: Bool {
        !(titleLabel.gestureRecognizers.isEmpty)
    }

    /// 内容宿主是否已被真实内容接管；没有内容时显示占位说明。
    ///
    /// Plan 10B-Fix · T3：接管宿主分成两处 —— 工具卡仍挂被裁切的 `contentHost`，
    /// 文件容器（含底坞）挂无裁切浮层里的 `overlayContentView`。两处任一非空都算
    /// 「有内容」，否则文件卡会被误判成空壳、盖上「点按此卡切到该标签」。
    var hasContent: Bool {
        !contentHost.subviews.isEmpty || !overlayContentView.subviews.isEmpty
    }
    var placeholderText: String { placeholderLabel.stringValue }
    var isPlaceholderVisible: Bool { !placeholderLabel.isHidden }

    /// 内容接管 / 让出后必须调用（占位说明跟着显隐）。
    ///
    /// Plan 10B-Fix · T2：`syncBottomFadeHost()` 已随羽化层一起拆除 —— 那一层自 J02 起
    /// 就恒为全透明，保留「换宿主」链路只是每次布局多做一轮视图树搜索。
    ///
    /// Plan 10C · T8：这里同时是**工具卡卡内边饰归一**的唯一挂点 —— 见
    /// `normalizeToolCardChrome()`。所有 mount 路径（`mountSwiftUIContent` /
    /// `mountOwnedContent` / `apply(model:)`）末尾都会走到这里，因此不需要在
    /// 那几个文件的调用点各加一行（它们也不在本批文件边界内）。
    func refreshContentPlaceholder() {
        placeholderLabel.isHidden = hasContent
        normalizeToolCardChrome()
    }

    /// Plan 10C · T8 · 工具卡卡内边饰归一：把「纯白底框」压回卡片纸面。
    ///
    /// 缺陷现场（预览 / 文本编辑卡）：源码区左侧的行号槽是一整条 **纯白竖框**，
    /// 与卡片的冷调磨砂纸面 + 透明滚动区完全脱节，4× 放大就是「卡片里嵌了一块白板」。
    ///
    /// 根因不在预览页自己：`STTextView` 把主文本视图的 `backgroundColor`（默认 nil）
    /// 回灌给 `gutterView.backgroundColor`，而 `STGutterView` 的 `didSet` 在收到 nil
    /// 时会**自己塞一个 `NSVisualEffectView(material: .contentBackground)`** 当底层 ——
    /// `.contentBackground` 在卡片里解析成近白，于是行号槽永远比纸面亮一档。
    ///
    /// 修法（只动绘制，不动任何视图的结构与约束）：把卡片内这一层退回透明，
    /// 由卡片壳自己的磨砂纸面承担底色（见 `normalizeGutterMaterials`）。
    /// 行号数字仍在（`STGutterView` 只丢背景，不丢文本），只是不再托在一块白板上。
    ///
    /// 边界与幂等：
    /// · 只遍历 `clippedContentView`（工具卡正文）子树，绝不碰卡头 / 底坞 / 其它卡；
    /// · 只改 material == .contentBackground 的那一类，其它材质一律不动；
    /// · 按当前 `tagID` 记忆一次，同一份内容重复调用时不做第二轮遍历。
    private func normalizeToolCardChrome() {
        // 目录卡走 AppKit 列表，没有这条问题；跳过可以省掉每次 apply(model:) 的一次遍历。
        guard headerMode == .special else {
            normalizedChromeTag = nil
            return
        }
        // ① 同步一遍：内容已经装好的情形（重复挂载、换文件后重建编辑器）当场就干净。
        let tag = clippedContentView.identifier?.rawValue
        if tag != normalizedChromeTag {
            normalizedChromeTag = tag
            Self.normalizeGutterMaterials(in: clippedContentView)
        }
        // ② 异步再补一遍：STTextView 的 gutter 是在**第一次布局**时才把内部的
        // `NSVisualEffectView` 插进子树的，挂载那一刻还不存在。这里用
        // `chromeWalkScheduled` 合并同一轮里的多次调用，避免重复遍历。
        guard !chromeWalkScheduled else { return }
        chromeWalkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.chromeWalkScheduled = false
            guard self.headerMode == .special else { return }
            Self.normalizeGutterMaterials(in: self.clippedContentView)
        }
    }

    /// 把子树里那个「纯白底框」直接退场，让卡片纸面自己当底。
    ///
    /// 为什么是**隐藏**而不是换材质：卡片壳本身已经是一层 `NSVisualEffectView`
    /// 磨砂（`cardFrostedBackdrop`），再在行号槽里挂第二层材质就是 Apple HIG 明令
    /// 禁止的「磨砂叠磨砂」——采两次会把行号槽压成一团比纸面更灰的雾。
    /// 直接把这一层退场，行号槽 100% 透明，透上来的正是卡片那层磨砂纸面 ——
    /// 这才是 T8 要求的「统一透明磨砂」。
    ///
    /// 静态实现便于单测直接构造一棵假子树调用，不依赖 `FFWorkspaceCardView` 的生命周期。
    static func normalizeGutterMaterials(in root: NSView) {
        if let effect = root as? NSVisualEffectView, effect.material == .contentBackground {
            effect.isHidden = true
            effect.layer?.backgroundColor = NSColor.clear.cgColor
        }
        for subview in root.subviews {
            normalizeGutterMaterials(in: subview)
        }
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
        if let editHost, editHost.bounds.contains(editHost.convert(windowPoint, from: nil)) { return true }
        // **W8-5**：白名单必须覆盖**全部**卡头可点控件，否则点它们会误触发卡头拖拽。
        //
        // 旧清单漏了两簇：`folderOpsCluster`（新建 / 简介 / 分享）与
        // `headerTrailingControls`（视图切换 / 分组 / 更多）—— 点击这些按钮时
        // `mouseDown` 判不出「这是控件」，于是进了拖拽分支，按钮既没响应、卡还被抬起。
        let controls: [NSView] = [titleLabel, directoryArrow, pathViewport, headerCluster,
                                  closeButton, breadcrumbBar,
                                  folderOpsCluster, headerTrailingControls]
        for control in controls where !control.isHidden {
            // H04：直接用窗口坐标比较。旧实现先把点换算进 headerBar 再比子控件 frame，
            // 一旦卡头尚未完成布局（无窗口/约束首帧）就会把整张卡误判成控件、卡身拖不动。
            let frameInWindow = control.convert(control.bounds, to: nil)
            if frameInWindow.contains(windowPoint) { return true }
        }
        if let button = previewDefaultAppButton, !button.isHidden,
           button.convert(button.bounds, to: nil).contains(windowPoint) { return true }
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
        // **W5-0B.1**：**只要本卡不是焦点卡，任何鼠标按下都先切焦点**。
        //
        // 旧实现只在「点卡身空白区」那条分支调 `onSelect?()`：点卡头按钮、点面包屑、
        // 开始拖卡头时直接 `return`，焦点纹丝不动。于是用户在 B 卡头上点齿轮，
        // 打开的却是 A 卡的设置——因为焦点还在 A。
        //
        // 这里在方法**最开头**统一处理（先于任何分支判定），并且不改变原有事件流向：
        // 切焦点只是状态更新，按钮点击 / 拖拽 / 右键菜单照常继续。
        if !isFocused { onSelect?() }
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
            // 焦点已在方法开头统一处理，这里不再重复调 `onSelect?()`。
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
        //
        // **W5-0B.1**：`mouseDown` 已对「非焦点卡」统一调过一次 `onSelect?()`；
        // 这里只在**已聚焦**时补（否则同一次点击会切两次焦点，等值但会触发两轮重排）。
        if !headerDragMoved {
            if isFocused { onSelect?() }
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
        let paths = refreshOpticsPathsIfNeeded()
        layer?.shadowPath = paths.shadow
        layoutOpticsLayers()
        layoutHeaderDecorations()
        // M4（Plan 09）：卡头三档渐进收纳由**卡片自身宽度**驱动。
        // 放这里而不是 `apply(model:)`：宽度要等 Auto Layout 求解完才成立；
        // 而卡片在三栏 / 侧栏展开 / 窗口缩放时宽度都在变，必须每次布局都重判。
        applyHeaderTier(forWidth: bounds.width)

        // W4B-0.1：卡片拿到真实尺寸后补挂弹窗宿主（`apply(model:)` 时宽高通常还是 0）。
        if let pending = pendingCardDialogCardID, bounds.width > 1, bounds.height > 1 {
            ensureCardDialogHostingIfNeeded()
            pendingCardDialogCardID = nil
            _ = pending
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
        // **W6-0A.7**：帧内收敛校验 —— 任何一层没收敛就直接返回，
        // 宁可这一帧不画装饰，也绝不让色块飘在错误坐标上（一次错位就是一次幽灵）。
        let iconFrameRaw = iconView.frame
        let subtitleFrameRaw = subtitleLabel.frame
        guard iconFrameRaw.width > 1, iconFrameRaw.maxY <= headerBar.bounds.height + 0.5,
              subtitleFrameRaw.width > 1 || subtitleLabel.isHidden else {
            iconBadgeLayer.isHidden = true
            subtitlePillLayer.isHidden = true
            headerActivePillLayer.isHidden = true
            return
        }
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused, isLifted: isLifted)
        FFAccessibilityDisplay.apply(to: &traits)
        let hide = headerMode == .special || isCompactHeader || traits.reduceTransparency
        let iconFrame = iconView.frame
        let subtitleFrame = subtitleLabel.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        updateHeaderDivider(scrolled: isCompactHeader)
        iconBadgeLayer.isHidden = true
        subtitlePillLayer.isHidden = true
        // S03（2026-12-04，Plan 06）：第 3 层（激活态微胶囊）也必须在 hide 时先关掉。
        // 旧代码把它放在 guard !hide 之后，收起态（36pt）/ 特殊卡在这行提前 return，
        // 于是 headerActivePillLayer 保留上一次的 frame 与颜色 —— 真机就是「收起后
        // 卡头右侧还挂着半颗绿色药丸」的残影。三层的显隐必须在同一处、同一判据下统一。
        if hide { headerActivePillLayer.isHidden = true }
        guard !hide else { return }
        // 图标徽标：22×22 居中对齐图标视觉中心（设计稿 2A 的圆角 6pt 连续曲率）。
        // **W9-5.7**：图标徽章 22 → **24**（1209 SSOT 展开态 `24×24 r=7`）。
        let badgeSide: CGFloat = 24
        let badgeRect = CGRect(x: (iconFrame.midX - badgeSide / 2).rounded(),
                               y: (iconFrame.midY - badgeSide / 2).rounded(),
                               width: badgeSide,
                               height: badgeSide)
        iconBadgeLayer.frame = badgeRect
        // **W9-5.7**：徽章圆角 6 → 7（随 24×24 同步）。
        iconBadgeLayer.ff_applyContinuousCorner(7)
        iconBadgeLayer.backgroundColor = ffResolvedCGColor(
            FFAccent.current.withAlphaComponent(isFocused ? 0.10 : 0.055), in: effectiveAppearance)
        // 项数胶囊：包住副标题文字，左 6pt、右 8pt、上下各 2pt，全圆角（避免中文末字贴右缘）。
        let pillRect = CGRect(x: subtitleFrame.minX - 6,
                              y: subtitleFrame.minY - 2,
                              width: subtitleFrame.width + 14,
                              height: subtitleFrame.height + 4)
        subtitlePillLayer.frame = pillRect
        subtitlePillLayer.ff_applyContinuousCorner(pillRect.height / 2)
        subtitlePillLayer.backgroundColor = ffResolvedCGColor(
            NSColor.secondaryLabelColor.withAlphaComponent(isDark ? 0.12 : 0.06), in: effectiveAppearance)
        // 激活态微胶囊：终端开着 → 落在终端钮；分组依据非「无」→ 落在分组钮（终端优先）。
        // 与按钮 contentTintColor 的强调色是同一语义的两层表达（底 + 图标），
        // 24×24 的钮塞进 18pt 高的胶囊仍留 3pt 边，不会糊住图标。
        let activeButton: NSButton? = groupBy != "none" ? groupByButton : nil
        if !pathVisible, let activeButton, !activeButton.isHidden, activeButton.frame.width > 1 {
            let f = activeButton.convert(activeButton.bounds, to: headerBar)
            let rect = CGRect(x: f.midX - 13, y: f.midY - 13, width: 26, height: 26)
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
        headerLight.frame = headerBar.bounds
        headerLight.isHidden = !FFCardOptics.allowsLight(traits)
        let light = FFAccent.current
        headerLight.colors = [FFDesignTokens.Light.cardHeader.alpha(isDark), 0].map {
            ffResolvedCGColor(light.withAlphaComponent($0), in: effectiveAppearance)
        }
        defer { CATransaction.commit() }

        // R01：无障碍「降低透明度」时磨砂背板必须退场 —— 玻璃/磨砂在半透明语义下是空的，
        // 留着只会让纸面对比度不足；此时纸面梯度经 `sheenColors` 已压回 alpha = 1.0。
        cardFrostedBackdrop.isHidden = traits.reduceTransparency

        let paths = refreshOpticsPathsIfNeeded()
        let shadowPath = paths.shadow
        let thickness: CGFloat = headerMode == .folder ? 4 : 0
        paperEdge.isHidden = thickness == 0
        paperEdge.frame = bounds.insetBy(dx: 0.5, dy: 0.5).offsetBy(dx: 0, dy: -thickness)
        paperEdge.backgroundColor = ffResolvedCGColor(NSColor(white: traits.isDark ? 0.08 : 0.72, alpha: 1), in: effectiveAppearance)
        contactShadowLayer.frame = bounds.offsetBy(dx: 0, dy: -thickness)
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
        specularRimMask.path = paths.rim
        specularRimMask.lineWidth = 1

        // z 序铁律：sheen < 业务内容 < cardstockBottomEdge < rim。
        // clipContainer.isFlipped == false，y=0 才是视觉底缘。
        let edgeHeight: CGFloat = headerMode == .folder ? 1.5 : 3
        cardstockBottomEdgeLayer.frame = CGRect(
            x: 0,
            y: 0,
            width: clipContainer.bounds.width,
            height: edgeHeight
        )
        cardstockBottomEdgeLayer.startPoint = CGPoint(x: 0.5, y: 1)
        cardstockBottomEdgeLayer.endPoint = CGPoint(x: 0.5, y: 0)
        // 给描边内侧留出可见的纸芯，靠近纸面的一线反光与底部暗边分开。
        let ink = traits.isDark ? NSColor.black : FFCardOptics.inkColor(isDark: false)
        cardstockBottomEdgeLayer.locations = [0, 0.16, 0.32, 1]
        cardstockBottomEdgeLayer.colors = [
            NSColor.clear, NSColor.white.withAlphaComponent(traits.isDark ? 0.09 : 0.38),
            ink.withAlphaComponent(traits.isDark ? 0.28 : 0.10),
            ink.withAlphaComponent(traits.isDark ? 0.48 : 0.23)
        ].map { ffResolvedCGColor($0, in: effectiveAppearance) }

        if let host = clipContainer.layer {
            if surfaceSheenLayer.superlayer !== host {
                host.insertSublayer(surfaceSheenLayer, at: 0)
            }
            if cardstockBottomEdgeLayer.superlayer !== host {
                host.addSublayer(cardstockBottomEdgeLayer)
            }
            if specularRimLayer.superlayer !== host || host.sublayers?.last !== specularRimLayer {
                host.addSublayer(specularRimLayer)
            }
        }
    }

    /// 尺寸与圆角未变时复用缓存 CGPath，零重建、零 removeFromSuperlayer()。
    private func refreshOpticsPathsIfNeeded() -> (shadow: CGPath, rim: CGPath) {
        let radius = FFCardSurface.cornerRadius
        let boundsChanged = abs(bounds.width - lastOpticsBounds.width) > 0.01
            || abs(bounds.height - lastOpticsBounds.height) > 0.01
            || abs(bounds.minX - lastOpticsBounds.minX) > 0.01
            || abs(bounds.minY - lastOpticsBounds.minY) > 0.01
            || abs(radius - lastOpticsCornerRadius) > 0.01
        if boundsChanged || cachedShadowPath == nil {
            cachedShadowPath = FFCardOptics.shadowPath(in: bounds)
            lastOpticsBounds = bounds
            lastOpticsCornerRadius = radius
        }
        let rimBounds = clipContainer.bounds
        let rimChanged = abs(rimBounds.width - lastRimBounds.width) > 0.01
            || abs(rimBounds.height - lastRimBounds.height) > 0.01
            || cachedRimPath == nil
        if rimChanged {
            cachedRimPath = FFCardOptics.rimPath(in: rimBounds)
            lastRimBounds = rimBounds
        }
        let shadow = cachedShadowPath ?? FFCardOptics.shadowPath(in: bounds)
        let rim = cachedRimPath ?? FFCardOptics.rimPath(in: rimBounds)
        return (shadow, rim)
    }

    /// N02：窗口 key 状态监听。失焦时整卡光学衰减约 40%、Aura 关闭，
    /// 这样多窗口并排时才看得出哪一扇是当前在操作的。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { editorPopover?.dismiss() }
        if hoverTrackingArea == nil {
            let area = NSTrackingArea(rect: .zero,
                                      options: [.inVisibleRect, .activeInActiveApp,
                                                .mouseEnteredAndExited],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverTrackingArea = area
        }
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
            self?.reloadHeaderPluginSlotDeduplicatingNativeTerminal()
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

    override func mouseEntered(with event: NSEvent) {
        if let cardID { onHoverChanged?(cardID, true) }
    }
    override func mouseExited(with event: NSEvent) {
        if let cardID { onHoverChanged?(cardID, false) }
    }

    /// 拖起瞬间进入虚线低透明占位（023）。
    func setLinkedLiftOrigin(_ lifted: Bool) {
        guard isLinkedLiftOrigin != lifted else { return }
        isLinkedLiftOrigin = lifted
        alphaValue = lifted ? 0.28 : 1
        let actions = ScopedCAActionDisabler()
        if lifted {
            layer?.borderWidth = 1
            layer?.borderColor = ffResolvedCGColor(
                FFAccent.current.withAlphaComponent(0.55), in: effectiveAppearance)
        } else {
            layer?.borderWidth = 1
            layer?.borderColor = ffResolvedCGColor(
                FFCardOptics.border(FFCardOptics.Traits(isDark: FFCardSurface.isDark(effectiveAppearance),
                                                         isFocused: isFocused),
                                    accent: FFAccent.current).color,
                in: effectiveAppearance)
        }
        actions.commit()
    }

    func setExternalHoverHighlight(_ hovered: Bool) {
        guard isExternalHovered != hovered else { return }
        isExternalHovered = hovered
        if !isLinkedLiftOrigin {
            layer?.borderWidth = hovered ? 1.5 : 1
            if hovered {
                layer?.borderColor = ffResolvedCGColor(
                    FFAccent.current.withAlphaComponent(0.70), in: effectiveAppearance)
            } else {
                applyAppearance()
            }
        }
    }

    var isLinkedLiftOriginForTesting: Bool { isLinkedLiftOrigin }
    var isExternalHoveredForTesting: Bool { isExternalHovered }

    private func uninstallWindowObservers() {
        let center = NotificationCenter.default
        windowObservers.forEach { center.removeObserver($0) }
        windowObservers.removeAll()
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

        // Plan 10C · T2：焦点描边必须走**可读前景**色 —— 裸 `accent` 在黄/粉下
        // 对比度不足（黄在白纸上裸色只有 1.4:1），焦点框会读作「没有框」。
        let borderSpec = FFCardOptics.border(traits,
                                             accent: FFAccent.readableForeground(
                                                from: accent,
                                                for: effectiveAppearance,
                                                minContrast: 3.0))
        layer.borderWidth = headerMode == .folder && !traits.increaseContrast ? min(1, borderSpec.width) : borderSpec.width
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

        // 阴影画在外层（masksToBounds == false），圆角裁切由内层 clipContainer 负责。
        //
        // N02（2026-12-02）：三层影拆开各管一件事 ——
        //   · layer             → Ambient（定高度，扩散大、偏移深）
        //   · contactShadowLayer → Contact（定边界，扩散小、几乎贴地）
        //   · focusAuraLayer     → Aura（焦点 + 窗口 key 时的主色外散射，非焦点恒关）
        // 三层都必须显式 shadowPath：不给路径时 CoreAnimation 每帧按图层内容算 alpha
        // 通道做投影，卡片里滚动长列表时是明显掉帧源。
        let shadowPath = refreshOpticsPathsIfNeeded().shadow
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
        let thickness: CGFloat = headerMode == .folder ? 4 : 0
        paperEdge.isHidden = thickness == 0
        paperEdge.frame = bounds.insetBy(dx: 0.5, dy: 0.5).offsetBy(dx: 0, dy: -thickness)
        paperEdge.backgroundColor = ffResolvedCGColor(NSColor(white: traits.isDark ? 0.08 : 0.72, alpha: 1), in: effectiveAppearance)
        contactShadowLayer.frame = bounds.offsetBy(dx: 0, dy: -thickness)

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
        // Plan 10B · T4：同上 —— 卡头图标一律走可读前景版本。
        iconView.contentTintColor = isFocused ? FFAccent.readableForeground() : .secondaryLabelColor
        titleLabel.textColor = .labelColor

        // Opaque paper isolates the header gradient from the external shadow.
        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = ffResolvedCGColor(
            FFCardOptics.headerColor(traits), in: effectiveAppearance)
        // R02：渐变/描边刷新时同步降透明回退。
        // 「降低透明度」下玻璃按系统语义是空的 → 直接隐藏，避免只剩一圈没有材质的边。
        // 注意：**不能**在这里写 `headerClusterGlass?.appearance = effectiveAppearance`。
        // 显式赋值会覆盖继承链，把胶囊钉死在「赋值当刻」的外观上：浅→深切换时
        // applyAppearance 先于本卡拿到新外观执行，胶囊就被永久钉成 aqua，
        // 真机表现是「窗口深色、卡头胶囊仍是浅色玻璃」。交给视图树继承即可。
        // Plan 10C · T6：紧凑态保留胶囊（42pt 头 + 26pt 簇，上下各 8pt 净空），
        // 只剩「降透明」与「特殊卡」两个退场条件。
        headerClusterGlass?.isHidden = traits.reduceTransparency || headerMode == .special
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
    var clipContainerForTestingRadius: CGFloat { clipContainer.layer?.cornerRadius ?? -1 }
    /// 供测试：卡片真实底色落在内层裁切壳上（外层只画阴影，是透明的）。
    var cardBackgroundForTesting: CGColor? { clipContainer.layer?.backgroundColor }
    /// 供测试：底部主色光晕层（D02）。
    /// 供测试（H03）：底部羽化层必须存在、竖直、底实色顶透明，且位于光晕之上。
    /// 供测试（H02 执行③ + H07 残留②）：卡头底色必须是不透明的卡片表面色。
    var headerBackgroundForTesting: CGColor? { headerBar.layer?.backgroundColor }
    /// 供测试：红线 3 —— 卡头永远不存在独立拆窗按钮（恒 nil，保留断言入口）。
    var detachButtonForTesting: NSButton? { nil }

    // MARK: - N02 探针（四层光学材质）

    var contactShadowLayerForTesting: CALayer { contactShadowLayer }
    var ambientIsOuterLayerForTesting: Bool { layer?.shadowPath != nil }
    var focusAuraLayerForTesting: CALayer { focusAuraLayer }
    /// 供测试：外层 Ambient 影不透明度（Plan 10B-Fix · T2 起它是唯一的「高度」语言）。
    var ambientShadowOpacityForTesting: Float { layer?.shadowOpacity ?? 0 }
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
    enum FacingEdge { case left, right }
    var facingEdge: FacingEdge = .right { didSet { applySurface(); needsLayout = true } }
    private let innerEdge = CAGradientLayer()
    private let topHighlightStub = NSView()
    private var storedTitle: String = ""
    private(set) var isHovering: Bool = false
    private(set) var isPressed: Bool = false

    var innerEdgeColorForTesting: CGColor? { (innerEdge.colors as? [CGColor])?.last }
    var innerEdgeWidthForTesting: CGFloat { innerEdge.frame.width }
    var hasSnapshotImageForTesting: Bool { false }
    var isShowingColdPreviewForTesting: Bool { false }
    var titleText: String { storedTitle }
    var topHighlightForTesting: NSView { topHighlightStub }

    init(depth: Int) {
        self.depth = depth
        super.init(frame: .zero)
        topHighlightStub.wantsLayer = true
        topHighlightStub.isHidden = true
        topHighlightStub.layer?.backgroundColor = NSColor.clear.cgColor
        setupPureLayers()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurface()
    }

    func refreshUnderAppearanceForTheme() { applySurface() }

    /// 仅保留极简 layer-backed 壳层 API；快照/冷预览均已退役。
    func apply(model: FFWorkspaceCardModel,
               snapshot: CGImage?,
               coldEntries: [FFCardSnapshotCache.ColdEntry]?) {
        _ = snapshot; _ = coldEntries
        storedTitle = model.title
    }

    func apply(title: String) { storedTitle = title }

    private func setupPureLayers() {
        wantsLayer = true
        layer?.ff_applyContinuousCorner(FFCardStackVisual.cornerRadius)
        layer?.masksToBounds = false
        layer?.borderWidth = 0.5
        applySurface()
        applyDepth()
    }

    private func applySurface() {
        wantsLayer = true
        layer?.masksToBounds = false
        guard let layer else { return }
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        layer.backgroundColor = ffResolvedCGColor(
            FFCardSurface.underBackground(depth: depth, isDark: isDark), in: effectiveAppearance)
        layer.shadowColor = ffResolvedCGColor(FFCardSurface.shadowColor(isDark: isDark), in: effectiveAppearance)
        layer.shadowOpacity = FFCardSurface.underShadowOpacity(depth: depth, isDark: isDark)
        layer.shadowRadius = isDark ? 18 : 10
        layer.shadowOffset = CGSize(width: 0, height: isDark ? -6 : -2)
        if innerEdge.superlayer == nil { layer.addSublayer(innerEdge) }
        let actions = ScopedCAActionDisabler()
        let edge = FFCardSurface.underInnerEdgeColor(isDark: isDark)
        var deep = edge.cgColor
        var clear = edge.withAlphaComponent(0).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            deep = edge.cgColor
            clear = edge.withAlphaComponent(0).cgColor
        }
        if facingEdge == .right {
            innerEdge.startPoint = CGPoint(x: 1, y: 0.5)
            innerEdge.endPoint = CGPoint(x: 0, y: 0.5)
        } else {
            innerEdge.startPoint = CGPoint(x: 0, y: 0.5)
            innerEdge.endPoint = CGPoint(x: 1, y: 0.5)
        }
        innerEdge.colors = [deep, clear]
        innerEdge.locations = [0, 1]
        actions.commit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard innerEdge.superlayer != nil else { return }
        let actions = ScopedCAActionDisabler()
        let w = FFCardSurface.underInnerEdgeWidth
        let inset = FFCardStackVisual.cornerRadius
        let x = facingEdge == .right ? bounds.width - w : 0
        innerEdge.frame = CGRect(x: x, y: inset, width: w, height: max(0, bounds.height - inset * 2))
        actions.commit()
        applyDepth()
    }

    func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        applyDepth(animated: true)
    }

    func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        applyDepth(animated: true)
    }

    /// 单一 8*depth 内缩由舞台 frame 表达；首层纸片悬停/按下做纯 2D 水平位移，零透视。
    func applyDepth(animated: Bool = false) {
        wantsLayer = true
        layer?.masksToBounds = false
        let tx: CGFloat
        if depth == 1 {
            if isPressed {
                tx = facingEdge == .right ? FFDeckPeekMetrics.pressInsetOffset : -FFDeckPeekMetrics.pressInsetOffset
            } else if isHovering {
                tx = facingEdge == .right ? -FFDeckPeekMetrics.hoverPeekOffset : FFDeckPeekMetrics.hoverPeekOffset
            } else {
                tx = 0
            }
        } else {
            tx = 0
        }
        let targetTransform = CATransform3DMakeTranslation(tx, 0, 0)
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        let borderColor: NSColor = (isHovering || isPressed)
            ? (isDark ? NSColor.white.withAlphaComponent(0.24) : NSColor.white.withAlphaComponent(0.72))
            : FFCardSurface.underBorderColor(isDark: isDark)
        let resolvedBorder = ffResolvedCGColor(borderColor, in: effectiveAppearance)
        if animated && !FFAccessibilityDisplay.reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FFDeckPeekMetrics.fadeDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                layer?.transform = targetTransform
                layer?.borderColor = resolvedBorder
            }
        } else {
            let actions = ScopedCAActionDisabler()
            layer?.transform = targetTransform
            layer?.borderColor = resolvedBorder
            actions.commit()
        }
    }

    var hasPerspective: Bool {
        guard let t = layer?.transform else { return false }
        return FFCardStackVisual.hasPerspective(t)
    }
}

private final class FFAncestorButton: NSButton {
    var path = ""
    var onOpen: ((String) -> Void)?
    var onDrop: (([URL], String, Bool) -> Bool)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(openFolder)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }
    @objc private func openFolder() { onOpen?(path) }
    private func sources(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { !FFFileDropPolicy.isNoOp(source: $0.path, destination: path) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let plan = FFDragBehaviorPolicy.plan(paths: sources(sender).map(\.path), destPath: path,
            behavior: FFAppSettings.dragBehavior(), commandPressed: NSEvent.modifierFlags.contains(.command))
        let operation = plan.dragOperation.intersection(sender.draggingSourceOperationMask)
        highlight(!operation.isEmpty)
        return operation
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlight(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { highlight(false) }
        guard !draggingUpdated(sender).isEmpty else { return false }
        return onDrop?(sources(sender), path, NSEvent.modifierFlags.contains(.command)) ?? false
    }
}

struct FFDirectoryToolOrder: Codable, Equatable {
    static let key = "directory.tools.order.v1"
    static let changed = Notification.Name("FFDirectoryToolOrderChanged")
    static let defaults = ["view", "sort", "group", "display", "inspect"]
    static let titles = ["view":"视图模式", "sort":"排序方式", "group":"分组依据", "display":"显示选项",
                         "inspect":"显示简介", "terminal":"内置终端", "sync":"文件夹同步", "duplicates":"文件查重"]
    static let plugins = ["terminal":FFBuiltinPlugins.terminalID, "sync":FFBuiltinPlugins.folderSyncID, "duplicates":FFBuiltinPlugins.dedupID]
    var bar = defaults
    var more = ["terminal", "sync", "duplicates"]
    static func load(_ store: UserDefaults = .standard) -> Self {
        guard let data = store.data(forKey: key), let result = try? JSONDecoder().decode(Self.self, from: data),
              Set(result.bar + result.more).count == result.bar.count + result.more.count,
              Set(defaults).isSubset(of: result.bar + result.more) else { return Self() }
        return result
    }
    mutating func move(_ item: String, toBar: Bool, before target: String?) {
        guard (bar + more).contains(item), target != item else { return }
        bar.removeAll { $0 == item }
        more.removeAll { $0 == item }
        var list = toBar ? bar : more
        list.insert(item, at: target.flatMap { list.firstIndex(of: $0) } ?? list.count)
        if toBar { bar = list } else { more = list }
    }
    func save(_ store: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            store.set(data, forKey: Self.key)
            if store === UserDefaults.standard { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
    }
}

@MainActor
final class FFDirectoryEditSession: ObservableObject {
    @Published var order: FFDirectoryToolOrder
    @Published var width: CGFloat = 0
    let titles: [String:String]
    let images: [String:NSImage]
    let segments: [NSImage]
    let store: UserDefaults
    let prefix = "ff-directory-tool:" + UUID().uuidString + ":"

    init(order: FFDirectoryToolOrder, titles: [String:String], images: [String:NSImage], segments: [NSImage], store: UserDefaults = .standard) {
        self.store = store
        self.order = order
        self.titles = titles
        self.images = images
        self.segments = segments
    }

    var visible: [String] {
        var available = width - 70
        return order.bar.filter { key in
            let cost: CGFloat = key == "view" ? CGFloat(segments.count * 26 + 10) : 36
            guard titles[key] != nil, available >= cost else { return false }
            available -= cost
            return true
        }
    }
    var overflow: [String] { order.bar.filter { titles[$0] != nil && !visible.contains($0) } }
    func move(_ key: String, bar: Bool, before: String? = nil) {
        guard titles[key] != nil else { return }
        var next = order
        next.move(key, toBar: bar, before: before)
        guard next != order else { return }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) { order = next }
        next.save(store)
    }
    func drop(_ tokens: [String], bar: Bool, before: String?) -> Bool {
        guard let token = tokens.first, token.hasPrefix(prefix) else { return false }
        let key = String(token.dropFirst(prefix.count))
        guard titles[key] != nil, key != before else { return false }
        move(key, bar: bar, before: before)
        return true
    }
}

private struct FFDirectoryEditingStrip: View {
    @ObservedObject var session: FFDirectoryEditSession
    @State private var target: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func slot(_ key: String, index: Int) -> some View {
        let title = session.titles[key] ?? key
        return HStack(spacing: 6) {
            if target == key { FFClusterDropPlaceholder() }
            HStack(spacing: 0) {
                if key == "view" {
                    ForEach(session.segments.indices, id: \.self) { i in
                        Image(nsImage: session.segments[i]).frame(width: 26, height: 26)
                    }
                } else if let image = session.images[key] {
                    Image(nsImage: image).frame(width: 30, height: 26)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, key == "view" ? 2 : 0)
            .background(.primary.opacity(0.055), in: Capsule())
            .contentShape(Rectangle())
            .draggable(session.prefix + key)
            .overlay(alignment: .topTrailing) {
                FFTopBarStashBadgeButton(title: title) { session.move(key, bar: false) }
                    .offset(x: 3, y: -5)
            }
            .modifier(FFIOSJiggleModifier(isActive: !reduceMotion, index: index, isWideCapsule: key == "view"))
            .help(title)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { values, _ in
            target = nil
            return session.drop(values, bar: true, before: key)
        } isTargeted: { on in
            withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                if on { target = key } else if target == key { target = nil }
            }
        }
    }
    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 6) {
                if proxy.size.width > 380 {
                    Text("自定义工具栏").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .frame(minWidth: 0).clipped()
                }
                Spacer(minLength: 0)
                ForEach(Array(session.visible.enumerated()), id: \.element) { i, key in slot(key, index: i) }
                FFClusterDropPlaceholder()
                    .opacity(target == "" ? 1 : 0.38)
                    .frame(width: 30, height: 34)
                    .contentShape(Rectangle())
                    .dropDestination(for: String.self) { items, _ in
                        target = nil
                        return session.drop(items, bar: true, before: session.overflow.first)
                    } isTargeted: { on in
                        if on { target = "" } else if target == "" { target = nil }
                    }
                    .help("拖到卡头末尾")
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { session.width = proxy.size.width }
            .onChange(of: proxy.size.width) { _, width in session.width = width }
        }
    }
}

private struct FFDirectoryToolEditor: View {
    @ObservedObject var session: FFDirectoryEditSession
    let done: () -> Void
    @State private var hovered: String?
    @State private var target: String?
    private func row(_ key: String, overflow: Bool) -> some View {
        let title = session.titles[key] ?? key
        return VStack(spacing: 0) {
            if target == key {
                Capsule().fill(Color(nsColor: FFAccent.current)).frame(height: 2).padding(.vertical, 5)
            }
            HStack(spacing: 8) {
                if let icon = session.images[key] { Image(nsImage: icon).frame(width: 20) }
                else { Image(systemName: "square.grid.2x2").font(.system(size: 13, weight: .medium)) }
                Text(title).lineLimit(1)
                Spacer()
                Button {
                    session.move(key, bar: !overflow, before: overflow ? nil : session.overflow.first)
                } label: {
                    Image(systemName: overflow ? "minus.circle" : "plus.circle").font(.system(size: 14, weight: .medium))
                }.buttonStyle(.plain).help(overflow ? "收进更多" : "放到卡头")
                FFClusterDragHandle(token: session.prefix + key, title: title, symbol: "line.3.horizontal", hovered: hovered == key)
            }
            .padding(.horizontal, 6).frame(height: 34)
            .background(.primary.opacity(hovered == key ? 0.055 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { on in hovered = on ? key : nil }
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { values, _ in
            target = nil
            return session.drop(values, bar: overflow, before: key)
        } isTargeted: { on in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                if on { target = key } else if target == key { target = nil }
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("自定义目录工具栏").font(.headline); Spacer(); Button("完成", action: done).buttonStyle(.link) }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !session.overflow.isEmpty {
                        Text("卡头空间不足").font(.caption).foregroundStyle(.secondary)
                        ForEach(session.overflow, id: \.self) { row($0, overflow: true) }
                    }
                    Text("更多").font(.caption).foregroundStyle(.secondary)
                    ForEach(session.order.more.filter { session.titles[$0] != nil }, id: \.self) { row($0, overflow: false) }
                    Text("拖到这里收进更多").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(Color(nsColor: FFAccent.current).opacity(target == "" ? 0.14 : 0.04), in: Capsule())
                        .contentShape(Rectangle())
                        .dropDestination(for: String.self) { values, _ in
                            target = nil
                            return session.drop(values, bar: false, before: nil)
                        } isTargeted: { on in
                            if on { target = "" } else if target == "" { target = nil }
                        }
                }
            }
            Divider()
            Button("恢复默认") {
                var next = FFDirectoryToolOrder()
                next.more += session.order.more.filter { FFDirectoryToolOrder.titles[$0] == nil }
                next.more += session.order.bar.filter { FFDirectoryToolOrder.titles[$0] == nil }
                session.order = next
                next.save(session.store)
            }.buttonStyle(.plain)
        }.padding(8)
    }
}


/// Keep native segment tracking, keyboard navigation and accessibility.
private final class FFCardViewSelector: NSSegmentedControl {
    override func draw(_ dirtyRect: NSRect) {
        guard segmentCount > 0 else { return }
        let track = bounds.insetBy(dx: 1, dy: 1)
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        let trackPath = FFContinuousCornerPath.roundedRectPath(in: track, cornerRadius: track.height / 2)
        (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.095)).setFill()
        trackPath.fill()
        (isDark ? NSColor.white.withAlphaComponent(0.20) : NSColor.black.withAlphaComponent(0.14)).setStroke()
        trackPath.lineWidth = 0.5
        trackPath.stroke()
        let width = track.width / CGFloat(segmentCount)
        for index in 0..<segmentCount {
            let slot = NSRect(x: track.minX + CGFloat(index)*width, y: track.minY, width: width, height: track.height)
            let selected = index == selectedSegment
            if selected {
                FFAccent.current.setFill()
                FFContinuousCornerPath.roundedRectPath(in: slot, cornerRadius: slot.height/2).fill()
            }
            guard let icon = image(forSegment: index) else { continue }
            let color = selected ? FFAccent.onAccentForeground() : FFCardHeaderMetrics.Cluster.ink
            let tinted = NSImage(size: icon.size, flipped: false) { rect in
                icon.draw(in: rect)
                color.setFill()
                rect.fill(using: .sourceIn)
                return true
            }
            let size = tinted.size
            tinted.draw(in: NSRect(x: slot.midX-size.width/2, y: slot.midY-size.height/2, width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.45, respectFlipped: true, hints: nil)
        }
    }
}
