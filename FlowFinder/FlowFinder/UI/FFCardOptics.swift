import AppKit

/// N02（2026-12-02）· 卡片四层光学材质。
///
/// 设计真源：`docs/ssot/FlowFinder-卡片质感阴影与光效设计方案-1202.md` §二/§三/§四。
/// 四层职责严格分离，任何一层都不许越界：
///   Layer 0  阴影（Contact 定边界 + Ambient 定高度 + 仅焦点的 Aura 外散射，全部显式 shadowPath）
///   Layer 1  画布与纸面（surfaceSheen 顶→底梯度）
///   Layer 2  Specular Rim（1pt 连续内描边，替代旧 1px 直线高光）
///   Layer 3  描边（焦点 1pt 强调色 / 非焦点与失焦 0.5pt 中性灰）
///
/// 全部是纯值，视图只负责应用 —— 因此每一档都能在单测里钉死，不依赖真机肉眼。
enum FFCardOptics {

    /// 一层阴影的完整描述。
    struct ShadowSpec: Equatable {
        var color: NSColor
        var opacity: Float
        var radius: CGFloat
        var offset: CGSize
    }

    /// 一次绘制所需的全部状态。
    struct Traits: Equatable {
        var isDark: Bool = false
        var isFocused: Bool = false
        var isLifted: Bool = false
        var isWindowActive: Bool = true
        var increaseContrast: Bool = false
        var reduceTransparency: Bool = false
        var reduceMotion: Bool = false
    }

    // MARK: - Layer 0 · 阴影

    /// Contact：贴地的一层，只负责「卡片落在画布上」这条边界。
    ///
    /// Plan 10B-Fix · T2：参数**全部**改由 4 级海拔阶梯给出（`.panel` = L1 静态面板，
    /// `.focused` = L2 焦点/抬升）。旧实现是六套互相打架的手写值，浅色里还混着纯黑。
    /// 窗口失焦时整卡光学衰减：不透明度 × 0.6，避免失焦卡仍比焦点卡更"重"。
    static func contact(_ t: Traits) -> ShadowSpec {
        let level: Elevation = (t.isFocused || t.isLifted) ? .focused : .panel
        var spec = contact(level, isDark: t.isDark)
        if !t.isWindowActive { spec.opacity *= 0.6 }
        return spec
    }

    /// Ambient：大半径的弥散层，只负责「卡片悬多高」。
    static func ambient(_ t: Traits) -> ShadowSpec {
        let level: Elevation = (t.isFocused || t.isLifted) ? .focused : .panel
        var spec = ambient(level, isDark: t.isDark)
        if !t.isWindowActive { spec.opacity *= 0.6 }
        return spec
    }

    /// Aura：**Plan 10B-Fix · T2 起恒为 nil（整层关闭）**。
    ///
    /// 真机根因：焦点卡在浅色白纸上叠一圈主色外散射，等于在白卡外侧糊一圈脏黄／
    /// 脏蓝光晕（黄色 #FFD60A 强调色下最刺眼，4× 放大看是一圈发灰的雾）。
    /// 计划硬规范：焦点卡改靠 **L2 抬升影 + 1pt 可读强调色描边** 区分，不再发光。
    /// 返回 nil 表示这一层必须整体关掉（shadowOpacity = 0），不是画一层透明影。
    static func aura(_ t: Traits, accent: NSColor) -> ShadowSpec? {
        nil
    }

    // MARK: - Layer 1 · 纸面梯度

    /// 顶 → 底的纸面梯度。reduceTransparency 时两端都取不透明色。
    static func sheenColors(_ t: Traits) -> [NSColor] {
        let colors = baseSheenColors(t)
        // 降透明：纸面必须 100% 不透明（设计稿 §四.3）—— 半透明纸面在「减弱透明度」下
        // 会让桌面内容透上来，正文可读性直接崩掉。
        guard t.reduceTransparency else { return colors }
        return colors.map { $0.withAlphaComponent(1) }
    }

    /// R01（2026-12-03，Plan 05）· 方向 A「清透微磨砂」纸面叠层。
    ///
    /// 变化的只有 alpha：卡壳底部现在垫着一层 `NSVisualEffectView`（微冷磨砂），
    /// 纸面必须让出通透度，磨砂才透得上来；颜色仍是同一组冷调，避免整卡发灰。
    /// 焦点卡：深 #202736 0.80 → #191E2A 0.74 / 浅 #FFFFFF 0.86 → #F7FAFE 0.80；
    /// 非焦点卡：深 0.68 / 浅 0.74。`reduceTransparency` 时 `sheenColors` 统一压回 1.0。
    private static func baseSheenColors(_ t: Traits) -> [NSColor] {
        if t.isFocused {
            if t.isDark {
                return [NSColor(hex: "#202736")?.withAlphaComponent(0.80) ?? .black,
                        NSColor(hex: "#171D27")?.withAlphaComponent(0.74) ?? .black]
            }
            return [NSColor(hex: "#FFFFFF")?.withAlphaComponent(0.86) ?? .white,
                    NSColor(hex: "#F3F6FA")?.withAlphaComponent(0.80) ?? .white]
        }
        if t.isDark {
            return [NSColor(hex: "#171C26")?.withAlphaComponent(0.68) ?? .black,
                    NSColor(hex: "#131720")?.withAlphaComponent(0.68) ?? .black]
        }
        return [NSColor(hex: "#F7F9FC")?.withAlphaComponent(0.74) ?? .white,
                NSColor(hex: "#F2F5FA")?.withAlphaComponent(0.74) ?? .white]
    }

    /// 卡头底色：取梯度顶端的不透明版本，保证 H07 残留②的「挡下层洗染」仍然成立。
    static func headerColor(_ t: Traits) -> NSColor {
        sheenColors(t).first?.withAlphaComponent(1) ?? (t.isDark ? .black : .white)
    }

    // MARK: - Layer 2 · Specular Rim

    /// 1pt 连续内描边的三段梯度（位置 0…1，颜色含 alpha）。
    ///
    /// T00c（Plan 07）· 浅色必须**彻底去掉**全周 0.98 纯白圈。
    ///
    /// 真机缺陷：浅色焦点卡在旧口径下沿羊角螺线画了一圈 alpha 0.98 的纯白 1pt 内描边，
    /// 紧贴着紫色焦点描边的内侧，于是卡片左右两侧各出现一条刺眼的竖白线，
    /// 底层堆叠卡（d1/d2/d3）与白纸面之间也被切出硬边 —— 读起来像「没对齐的 1px 边框」，
    /// 完全破坏液态玻璃该有的柔光过渡。
    ///
    /// 现在的口径：光只在**顶部**一小段出现（模拟天花板光源打在卡片上缘），
    /// 位置 0.35 之后恒为全透明 —— 左右竖边与底边不再有任何描边像素。
    /// 深色模式本来就需要一点边缘定义，保留克制的顶部高光。
    static func rimStops(_ t: Traits) -> [(CGFloat, NSColor)] {
        if t.isDark {
            // B07（Plan 08 · M4）：深色顶部内描边由 0.22 压到 0.08。
            // 旧的 0.22 纯白紧贴外侧紫色/灰色 layer.borderColor，两层错位一叠加，
            // 深色卡顶边就多出一条 1–2px 的白边；现在只留一团极克制的柔光。
            let strong: CGFloat = t.isFocused ? 0.08 : 0.04
            let mid: CGFloat = t.isFocused ? 0.02 : 0.0
            return [(0.0, NSColor.white.withAlphaComponent(strong)),
                    (0.16, NSColor.white.withAlphaComponent(mid)),
                    (0.35, NSColor.white.withAlphaComponent(0))]
        }
        // 浅色：仅顶部极柔微光，0.35 之后全透明（左右竖边与底边 alpha 恒为 0）。
        let strong: CGFloat = t.isFocused ? 0.28 : 0.20
        let mid: CGFloat = t.isFocused ? 0.06 : 0.05
        return [(0.0, NSColor.white.withAlphaComponent(strong)),
                (0.16, NSColor.white.withAlphaComponent(mid)),
                (0.35, NSColor.white.withAlphaComponent(0))]
    }

    /// Rim 路径：向内缩 0.5pt，保证 1pt 线完全落在圆角内部。
    static func rimPath(in bounds: CGRect) -> CGPath {
        FFContinuousCornerPath.cgPath(in: bounds.insetBy(dx: 0.5, dy: 0.5),
                                      cornerRadius: FFCardSurface.cornerRadius)
    }

    // MARK: - Layer 3 · 描边

    /// 描边颜色与线宽。
    static func border(_ t: Traits, accent: NSColor) -> (color: NSColor, width: CGFloat) {
        if t.isFocused, t.isWindowActive {
            if t.increaseContrast {
                return (accent.withAlphaComponent(0.85), 1.5)
            }
            // Plan 10C · T2：焦点描边改用**可读前景**色 + 提亮透明度。
            //
            // 旧实现拿裸 `accent` 乘 0.36 透明度：黄色 `#FFD60A` 在白纸上本就只有
            // 约 1.4:1，再乘 0.36 后约 1.08:1 —— 4× 放大才能看见一条淡黄，
            // 正常观看距离完全读作「没有焦点框」。
            // 现在：可读前景色（预设色表 / 3.0:1 收敛）保证色相清透，
            // 透明度按外观给 0.62 / 0.58，线宽 1.5pt —— 一眼就能看出哪张卡在焦点。
            return (accent.withAlphaComponent(t.isDark ? 0.58 : 0.62),
                    FFCardOptics.focusedBorderWidth)
        }
        // 降透明：非焦点卡也画 1pt 实体边界（设计稿 §四.3），否则无阴影无边界时卡片
        // 与画布糊成一片。
        if t.reduceTransparency {
            let solid = t.isDark
                ? NSColor.white.withAlphaComponent(0.28)
                : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 0.22)
            return (solid, 1.0)
        }
        let color = t.isDark
            ? NSColor.white.withAlphaComponent(0.07)
            : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 0.07)
        return (color, FFGlassMetrics.hairlineWidth)
    }

    /// 焦点描边的线宽（Plan 10C · T2 由 1.0 提到 1.5）。
    ///
    /// 1.0pt 在 Retina 上只有 2 个物理像素，浅色 + 黄/粉强调色下会被纸面的顶光微光
    /// 完全吃掉；1.5pt 是「能看清但不当成选中态粗框」的那一档，与 Finder 侧栏选中环
    /// 的视觉重量对齐。
    static let focusedBorderWidth: CGFloat = 1.5

    /// 状态切换的动画时长：reduceMotion 时 0s（不播过渡，直接落值）。
    static func transitionDuration(_ t: Traits) -> CFTimeInterval { t.reduceMotion ? 0 : 0.18 }

    /// 统一出口：给定 bounds 与状态，返回三层阴影的 shadowPath。
    static func shadowPath(in bounds: CGRect) -> CGPath {
        FFContinuousCornerPath.cgPath(in: bounds, cornerRadius: FFCardSurface.cornerRadius)
    }

    // MARK: - Plan 10B-Fix · T2 · 全仓唯一 4 级海拔阶梯

    /// 全仓唯一阴影色温。
    ///
    /// 浅色 = 冷蓝灰 `srgb(15/255, 23/255, 42/255)`（**零纯黑**：纯黑投在白纸上偏灰脏，
    /// 4× 放大是一块灰斑）；深色 = `.black`（深色画布上纯黑才读作「暗」，带蓝反而发灰）。
    static func inkColor(isDark: Bool) -> NSColor {
        isDark ? .black : FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 1)
    }

    /// 海拔档位。**唯一光源**：正上方 12 点钟柔顶光 —— AppKit `offset.height` 一律为负
    /// （层坐标 y 向上，负偏移才是「影往下」），SwiftUI 侧对应 `y` 为正。
    enum Elevation: Int, CaseIterable {
        /// L0 · 画布（窗口 `.hudWindow`），不投影。
        case canvas
        /// L1 · 静态面板：侧栏悬浮卡、非焦点工作区卡、底层堆叠卡。
        case panel
        /// L2 · 焦点/抬升：焦点工作区卡、顶栏玻璃胶囊。
        case focused
        /// L3 · 悬浮浮层：底坞药丸/展开卡、顶栏搜索下拉、气泡菜单、终端抽屉。
        case floating

        /// 浅色 / 深色下的 (alpha 浅, alpha 深)。
        var contactAlpha: (light: Float, dark: Float) {
            switch self {
            case .canvas: return (0, 0)
            case .panel: return (0.035, 0.22)
            case .focused: return (0.095, 0.42)
            case .floating: return (0.10, 0.46)
            }
        }

        var ambientAlpha: (light: Float, dark: Float) {
            switch self {
            case .canvas: return (0, 0)
            case .panel: return (0.05, 0.24)
            case .focused: return (0.13, 0.46)
            case .floating: return (0.16, 0.54)
            }
        }

        /// Contact：贴地一层（定边界）。半径 / 向下偏移（正数）。
        var contactMetrics: (radius: CGFloat, y: CGFloat) {
            switch self {
            case .canvas: return (0, 0)
            case .panel: return (2, 1)
            case .focused: return (2.5, 1.5)
            case .floating: return (3, 1)
            }
        }

        /// Ambient：弥散一层（定高度）。
        var ambientMetrics: (radius: CGFloat, y: CGFloat) {
            switch self {
            case .canvas: return (0, 0)
            case .panel: return (8, 2)
            case .focused: return (13, 5)
            case .floating: return (16, 6)
            }
        }

        /// 投影在竖直方向的物理伸展（radius + 向下偏移）。
        var reach: CGFloat {
            let a = ambientMetrics
            return a.radius + a.y
        }
    }

    /// 某档海拔的 Contact 影（AppKit 版，offset.height 为负）。
    static func contact(_ e: Elevation, isDark: Bool) -> ShadowSpec {
        let m = e.contactMetrics
        return ShadowSpec(color: inkColor(isDark: isDark),
                          opacity: isDark ? e.contactAlpha.dark : e.contactAlpha.light,
                          radius: m.radius,
                          offset: CGSize(width: 0, height: -m.y))
    }

    /// 某档海拔的 Ambient 影（AppKit 版，offset.height 为负）。
    static func ambient(_ e: Elevation, isDark: Bool) -> ShadowSpec {
        let m = e.ambientMetrics
        return ShadowSpec(color: inkColor(isDark: isDark),
                          opacity: isDark ? e.ambientAlpha.dark : e.ambientAlpha.light,
                          radius: m.radius,
                          offset: CGSize(width: 0, height: -m.y))
    }

    /// SwiftUI 侧的一层投影描述（`y` 为正 = 影往下）。
    struct SwiftUIShadow: Equatable {
        var color: NSColor
        var opacity: Double
        var radius: CGFloat
        var y: CGFloat
    }

    /// SwiftUI 侧同一套海拔（顺序即叠影顺序：Contact 贴地在前，Ambient 弥散在后）。
    static func swiftUIShadows(_ e: Elevation, isDark: Bool) -> [SwiftUIShadow] {
        let c = contact(e, isDark: isDark)
        let a = ambient(e, isDark: isDark)
        return [
            SwiftUIShadow(color: c.color, opacity: Double(c.opacity), radius: c.radius, y: -c.offset.height),
            SwiftUIShadow(color: a.color, opacity: Double(a.opacity), radius: a.radius, y: -a.offset.height),
        ]
    }
}

/// N02 · 系统无障碍显示选项（可被单测覆盖，避免测试依赖真机设置）。
enum FFAccessibilityDisplay {
    static var increaseContrastOverride: Bool?
    static var reduceTransparencyOverride: Bool?
    static var reduceMotionOverride: Bool?

    static var increaseContrast: Bool {
        increaseContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
    static var reduceTransparency: Bool {
        reduceTransparencyOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    static var reduceMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// 把当前系统设置折算成卡片绘制状态。
    static func apply(to traits: inout FFCardOptics.Traits) {
        traits.increaseContrast = increaseContrast
        traits.reduceTransparency = reduceTransparency
        traits.reduceMotion = reduceMotion
    }

    static func resetOverrides() {
        increaseContrastOverride = nil
        reduceTransparencyOverride = nil
        reduceMotionOverride = nil
    }
}

/// Q00 P0-3（2026-12-03 用户裁定·底部灰白断层带）：判断视图是否已经被搬进卡片纸面。
///
/// 卡片流接管后，FileListView / FileGridView 的整个外壳会被 `FFDeckContentHandoff`
/// 搬进 `FFWorkspaceCardView.contentView`，此时真正的底色来源是卡片纸面（浅色纯白 /
/// 深色 #1C212C）。而列表自身仍按「独立面板」铺 `operationAreaBackground`（#F5F5F5），
/// 于是卡片正文比纸面暗一档，底坞背后露出一条水平灰带 —— 实拍即「底部灰白断层」。
/// 判据不用状态位：直接沿 superview 链找卡片，谁在卡片里谁就不铺底色，换绑/退出接管
/// 都自动成立，不会出现「接管标志已改、底色没跟上」的时序漏网。
enum FFCardSurfaceContext {
    /// S02（2026-12-04，Plan 06）· 卡片内列头必须铺的**不透明纸面底**。
    ///
    /// 为什么需要：Q00 让卡片内的 NSTableHeaderView 一律跳过底色填充（避免灰带断层），
    /// 于是列头背景是 100% 透明 —— 列表滚动时行内容从列头文字背后直接透上来，
    /// 名称/大小/修改日期与第一行文件字叠在一起（真机 26120414 最刺眼的穿模）。
    /// 这里用与卡片纸面**同源**的颜色（FFCardOptics.headerColor，取 sheen 顶端的不透明版）
    /// 而不是偏灰的 #F5F5F5：既 100% 物理遮挡滚上来的行，又不会重新长出灰带。
    /// 焦点 / 深色 / 降透明都要跟着变，所以走完整 Traits 解析而不是写死一个色。
    static func cardPaperColor(_ view: NSView?, isFocused: Bool = false) -> NSColor {
        let appearance = view?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = FFCardSurface.isDark(appearance)
        var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused)
        FFAccessibilityDisplay.apply(to: &traits)
        return FFCardOptics.headerColor(traits)
    }

    /// 该视图当前是否位于某张卡片的正文区之内。
    static func isInsideCard(_ view: NSView?) -> Bool {
        var node = view?.superview
        var guardRounds = 0
        while let current = node, guardRounds < 64 {
            if current is FFWorkspaceCardView { return true }
            node = current.superview
            guardRounds += 1
        }
        return false
    }
}

/// N02 / B04 · 中缝调宽把手的度量。
///
/// B04（Plan 08 · M4）真实缺陷：旧热区只有 3pt 宽 × 32pt 高 —— 在 850pt 高的卡片缝里
/// 是一根牙签，实测「手放在缝上拖半天抓不到」。现在把**命中面**与**视觉条**分开：
/// 视觉仍是 4pt × 48pt 连续曲率胶囊（克制、不抢视线），命中面 14pt × 卡片中间 60% 高度，
/// 随手就能按住，又不与顶栏/底坞的可点区域重叠。
enum FFDeckSeamMetrics {
    // MARK: - 拉手本体（Plan 10C · T7：静息 2.5×36 → 悬停/拖拽 4×52）

    /// 静息态拉手宽（2.5pt）。
    ///
    /// Plan 10C · T7 改口径：旧值 4pt 是「一条实心横杆」，在 850pt 高的卡缝里
    /// 读作一根硬木棍。改成 2.5pt 的**柔和磨砂胶囊**后，静息态几乎只是一道微光，
    /// 悬停/拖拽时才亮起并加宽到 4pt（见 `activeWidth`）—— 这就是原版 FF 发光条。
    static let idleWidth: CGFloat = 2.5
    /// 静息态拉手高（36pt）。
    static let idleHeight: CGFloat = 36
    /// 悬停 / 拖拽态拉手宽（4pt）。
    static let activeWidth: CGFloat = 4
    /// 悬停 / 拖拽态拉手高（52pt）。
    static let activeHeight: CGFloat = 52

    // MARK: - **W9-3.2** 1208 流光发光拉手度量

    /// 高亮流光核心宽（3pt，`cornerRadius = 1.5`）。
    static let beamWidth: CGFloat = 3
    /// 柔和外散光晕宽（14pt，`cornerRadius = 7`）。
    static let haloWidth: CGFloat = 14
    /// 光束沿指针 Y 上下各延伸的高度占比（24% 处渐隐至透明）。
    static let beamHalfSpanFraction: CGFloat = 0.24
    /// 悬停光束不透明度（1208 `.seam-zone:hover .seam-glow-beam { opacity: 1 }` 的柔化版）。
    static let beamHoverAlpha: CGFloat = 0.88
    /// 拖拽时光束不透明度（全亮）。
    static let beamDragAlpha: CGFloat = 1.0
    /// 悬停光晕不透明度。
    static let haloHoverAlpha: CGFloat = 0.26
    /// 拖拽时光晕不透明度。
    static let haloDragAlpha: CGFloat = 0.42
    /// 淡入时长（1208 `transition: opacity 0.18s ease`）。
    static let beamFadeDuration: CFTimeInterval = 0.16

    /// 视觉微条宽 —— 拉手在**布局坐标系里的最大占位宽**（= 承载态 4pt）。
    ///
    /// 为什么这个字段必须是 4 而不是静息态的 2.5：
    /// ① 布局阶段要按**最大**宽度预留，否则悬停加宽时相邻卡会被挤动一像素；
    /// ② 既有断言（`FFPlan08DecouplingAndFixesTests` / `FFPlan10BBottomDockAndPolishTests`）
    ///    钉着「视觉微条 4pt、命中面 16pt 宽于中缝」这条契约 —— T7 只在**绘制**层
    ///    让静息态收到 2.5pt（`idleWidth`），不推翻布局契约。
    static let width: CGFloat = 4
    /// 视觉微条高 —— 拉手在布局坐标系里的**占位高**（44pt）。
    ///
    /// Plan 10B · T5 起它是拉杆本身的高度（把手命中区已贯穿整条卡片缝）；
    /// Plan 10C · T7 的静息 36 / 承载 52 两档见 `idleHeight` / `activeHeight`，
    /// 这里是两者的**安全包络**（44 落在 36…52 之间），既有断言因此零改动。
    static let height: CGFloat = 44
    /// 命中面宽度（横向热区）：16pt 居中覆盖 10pt 中缝，向两侧各借 3pt。
    static let hitWidth: CGFloat = 16
    /// Plan 10B · T5：把手高度相对卡片高度的收边量（上下各留 16pt 避让圆角与窗缘）。
    static let verticalInset: CGFloat = 16

    // MARK: - 发光与过渡（T7）

    /// 静息态**填充浓度**（Plan 10C · T7）。
    ///
    /// 旧值 0 让拉手在静息态完全不可见 —— 用户根本不知道那条缝能拖
    ///（「手放在缝上拖半天抓不到」的第二个成因是看不见，不只是抓不住）。
    ///
    /// 语义：本值是**填充色**的 alpha（`updateAlpha()` 里
    /// `accent.withAlphaComponent(target)` 的 target），不是容器透明度 —— 容器恒为 1。
    /// 取值 0.30 是「看得见但不抢焦点」的那一档：静息时它只是一线微光。
    ///
    /// 精确三档配色见 `barColor(engaged:dragging:isDark:accent:)`（静息中性磨砂 /
    /// 悬停强调色柔光 / 拖拽实心）—— 该函数**复用本值**作为静息档浓度，
    /// 因此无论走新路径（中性色）还是旧路径（强调色），静息都是同一档浓度，
    /// 不会出现「两处各写一个数」的漂移。
    static let idleAlpha: CGFloat = 0.30
    /// 悬停态强调色柔光的强度（比静息更亮，但仍是柔光而非实色）。
    static let hoverAlpha: CGFloat = 0.85
    /// 拖拽态：完全不透明地亮起当前强调色。
    static let dragAlpha: CGFloat = 1.0
    /// 悬停/拖拽时强调色柔光的外沿辉光（shadow）不透明度。
    static let glowOpacity: Float = 0.55
    /// 柔光辉光半径（pt）—— 拉手 2.5~4pt 宽，8pt 半径刚好看成一团光晕而不是一片雾。
    static let glowRadius: CGFloat = 8
    /// 加宽 / 亮起 / 收窄的过渡时长。
    static let fadeDuration: CFTimeInterval = 0.12
    /// 拖动时每帧允许的最小/最大卡宽（与 FFDeckLayoutMath 同源）。
    static let minCardWidth: CGFloat = FFDeckLayoutMath.minCardWidth

    // MARK: - 纯几何（T7 · 可单测钉死，不含任何视图状态）

    /// 拉手宽度插值：`engaged == false` → 2.5pt，`true` → 4pt。
    ///
    /// 只做两档切换（不做连续插值）：动画由 `NSAnimationContext` 在 layer 上完成，
    /// 这里给的是**目标值**，因此每次状态变化只写一次 frame，不产生逐帧计算。
    static func barWidth(engaged: Bool) -> CGFloat {
        engaged ? activeWidth : idleWidth
    }

    /// 拉手高度插值：静息 36pt / 承载 52pt。
    static func barHeight(engaged: Bool) -> CGFloat {
        engaged ? activeHeight : idleHeight
    }

    /// 拉手矩形：水平居中于把手宽（`handleWidth`），纵向中心跟指针走并被钳制在把手内。
    ///
    /// - Parameters:
    ///   - handleBounds: 把手（命中区）矩形，宽度 = `FFDeckLayoutMath.handleWidth`。
    ///   - centerY: 期望的纵向中心（通常是鼠标 Y；无指针时传 `handleBounds.midY`）。
    ///   - engaged: 是否处于悬停 / 拖拽态（决定宽高两档）。
    /// - Returns: 拉手矩形，严格落在 `handleBounds` 的纵向范围内。
    static func barFrame(in handleBounds: CGRect,
                         centerY: CGFloat,
                         engaged: Bool) -> CGRect {
        let width = barWidth(engaged: engaged)
        let height = barHeight(engaged: engaged)
        let half = height / 2
        // 把手比拉手还矮时（极端窄高场景）退化为居中 —— 否则钳制区间会翻转。
        guard handleBounds.height >= height else {
            return CGRect(x: handleBounds.midX - width / 2,
                          y: handleBounds.midY - half,
                          width: width,
                          height: height)
        }
        let minCenter = handleBounds.minY + half
        let maxCenter = handleBounds.maxY - half
        let clamped = min(max(centerY, minCenter), maxCenter)
        return CGRect(x: handleBounds.midX - width / 2,
                      y: clamped - half,
                      width: width,
                      height: height)
    }

    /// 拉手端头圆角：恒为宽度的一半（正圆端头），随加宽一起变大。
    static func barCornerRadius(engaged: Bool) -> CGFloat {
        barWidth(engaged: engaged) / 2
    }

    /// 拉手填充色（Plan 10C · T7）。
    ///
    /// 三档语义严格对应「磨砂静息 → 强调色柔光悬停 → 实心强调色拖拽」：
    /// · 静息：**中性磨砂**（labelColor 低温灰，浅色 0.16 / 深色 0.22），不抢强调色；
    /// · 悬停：当前强调色 @ `hoverAlpha`，读作「这条缝被点亮了」；
    /// · 拖拽：当前强调色 @ `dragAlpha`，读作「正在拖动」。
    ///
    /// 为什么静息不用强调色：一屏里有 1–2 条中缝，静息时也用强调色会与顶栏药丸、
    /// 焦点描边、卡头激活胶囊抢同一份视觉预算（「到处都在发光」= 没有焦点）。
    static func barColor(engaged: Bool,
                         dragging: Bool,
                         isDark: Bool,
                         accent: NSColor) -> NSColor {
        if dragging { return accent.withAlphaComponent(dragAlpha) }
        if engaged { return accent.withAlphaComponent(hoverAlpha) }
        // 静息：中性磨砂，浓度与旧绘制路径**同源**（idleAlpha）——
        // 只是色相从中性 labelColor 取代裸强调色，避免「静息也整条染色」。
        // 深色底上中性色要略提一点浓度才读得出来（与全仓 k 值一致的 +0.06）。
        return NSColor.labelColor.withAlphaComponent(isDark ? idleAlpha + 0.06 : idleAlpha)
    }

    /// 拉手辉光（Plan 10C · T7）：只有悬停 / 拖拽才发光，静息无阴影。
    ///
    /// 返回 nil 表示必须把 `shadowOpacity` 归零（不是画一层透明影）——与
    /// `FFCardOptics.aura` 同一套「关掉就返回 nil」的约定。
    static func barGlow(engaged: Bool, accent: NSColor) -> FFCardOptics.ShadowSpec? {
        guard engaged else { return nil }
        return FFCardOptics.ShadowSpec(color: accent,
                                       opacity: glowOpacity,
                                       radius: glowRadius,
                                       offset: .zero)
    }
}
