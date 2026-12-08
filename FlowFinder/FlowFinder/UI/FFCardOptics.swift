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
    static func contact(_ t: Traits) -> ShadowSpec {
        let color = t.isDark ? NSColor.black : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 1)
        if !t.isWindowActive {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.34 : 0.05,
                              radius: t.isDark ? 3 : 2, offset: CGSize(width: 0, height: -1))
        }
        if t.isLifted {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.65 : 0.12,
                              radius: t.isDark ? 6 : 5, offset: CGSize(width: 0, height: t.isDark ? -3 : -2))
        }
        if t.isFocused {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.55 : 0.10,
                              radius: t.isDark ? 4 : 3, offset: CGSize(width: 0, height: t.isDark ? -1.5 : -1))
        }
        return ShadowSpec(color: color, opacity: t.isDark ? 0.36 : 0.06,
                          radius: t.isDark ? 3 : 2, offset: CGSize(width: 0, height: t.isDark ? -1 : -0.5))
    }

    /// Ambient：大半径的弥散层，只负责「卡片悬多高」。
    static func ambient(_ t: Traits) -> ShadowSpec {
        let color = t.isDark ? NSColor.black : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 1)
        if !t.isWindowActive {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.35 : 0.08,
                              radius: t.isDark ? 18 : 14, offset: CGSize(width: 0, height: t.isDark ? -7 : -5))
        }
        if t.isLifted {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.72 : 0.22,
                              radius: t.isDark ? 38 : 32, offset: CGSize(width: 0, height: t.isDark ? -20 : -16))
        }
        if t.isFocused {
            return ShadowSpec(color: color, opacity: t.isDark ? 0.58 : 0.14,
                              radius: t.isDark ? 28 : 20, offset: CGSize(width: 0, height: t.isDark ? -12 : -8))
        }
        return ShadowSpec(color: color, opacity: t.isDark ? 0.34 : 0.07,
                          radius: t.isDark ? 14 : 11, offset: CGSize(width: 0, height: t.isDark ? -6 : -4))
    }

    /// Aura：只有「焦点 + 窗口是 key + 没开增强对比」才外散射主色。
    /// 返回 nil 表示这一层必须整体关掉（shadowOpacity = 0），不是画一层透明影。
    static func aura(_ t: Traits, accent: NSColor) -> ShadowSpec? {
        guard t.isFocused, t.isWindowActive, !t.increaseContrast else { return nil }
        let opacity: Float = t.isLifted ? (t.isDark ? 0.34 : 0.22) : (t.isDark ? 0.24 : 0.14)
        let radius: CGFloat = t.isLifted ? (t.isDark ? 22 : 18) : (t.isDark ? 18 : 14)
        return ShadowSpec(color: accent, opacity: opacity, radius: radius, offset: .zero)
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
                        NSColor(hex: "#191E2A")?.withAlphaComponent(0.74) ?? .black]
            }
            return [NSColor(hex: "#FFFFFF")?.withAlphaComponent(0.86) ?? .white,
                    NSColor(hex: "#F7FAFE")?.withAlphaComponent(0.80) ?? .white]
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
            return (accent.withAlphaComponent(t.isDark ? 0.46 : 0.36),
                    FFGlassMetrics.focusBorderWidth)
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
            ? NSColor.white.withAlphaComponent(0.09)
            : FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 0.10)
        return (color, FFGlassMetrics.hairlineWidth)
    }

    /// 状态切换的动画时长：reduceMotion 时 0s（不播过渡，直接落值）。
    static func transitionDuration(_ t: Traits) -> CFTimeInterval { t.reduceMotion ? 0 : 0.18 }

    /// 统一出口：给定 bounds 与状态，返回三层阴影的 shadowPath。
    static func shadowPath(in bounds: CGRect) -> CGPath {
        FFContinuousCornerPath.cgPath(in: bounds, cornerRadius: FFCardSurface.cornerRadius)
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
    /// 视觉微条宽（旧值 3，B04 提到 4）。
    static let width: CGFloat = 4
    /// 视觉微条高（旧值 32，B04 提到 48）。
    static let height: CGFloat = 48
    /// 命中面宽度（横向热区）。
    static let hitWidth: CGFloat = 14
    /// 命中面高度占卡片高度的比例（居中 60%）。
    static let hitHeightRatio: CGFloat = 0.60
    static let idleAlpha: CGFloat = 0
    static let hoverAlpha: CGFloat = 0.60
    static let dragAlpha: CGFloat = 0.92
    static let fadeDuration: CFTimeInterval = 0.12
    /// 拖动时每帧允许的最小/最大卡宽（与 FFDeckLayoutMath 同源）。
    static let minCardWidth: CGFloat = FFDeckLayoutMath.minCardWidth
}
