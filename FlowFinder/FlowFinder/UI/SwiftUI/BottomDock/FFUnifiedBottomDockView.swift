import SwiftUI
import AppKit

/// G02（2026-11-29 · 1129 计划）· 底坞五态的**唯一视觉与交互真源**。
///
/// 为什么推倒重写而不是继续打补丁：旧底坞是「AppKit 外壳 + `hitTest` 恒 nil 的 SwiftUI 假画皮」
/// 双层拼装，26112902 进程内真渲染实测出五类硬缺陷 —— 态 1 撑成 624pt 全宽且有外挂 40pt AI
/// 圆钮戳出 28pt 药丸；态 2 因 `if false` 短路液态玻璃成死灰实底；态 3 右侧圆钮群整块消失
/// 只剩旧蓝 →|；态 4 表面比列表更暗且透字；态 5 的 5 枚规则药丸锚在 `topAnchor - 6`
/// （宿主 bounds 之外）被裁切且点不到，右下角旧 →| 还盖死在 ✕ 上。
///
/// 这里的分工是**单层**：SwiftUI 直接持有真实 Button / TextField / DragGesture / popover，
/// 宿主不再短路命中测试；外壳 `ExpandableDetailsBar` 只保留高度真值、避让回调与业务出口闭包。
/// 严禁再出现 `hitTest == nil` 的双层假画皮。
///
/// 与计划的一处如实偏差：态 5 的输入框用 SwiftUI `TextField`（真实焦点、真实 Esc），
/// 旧 `aiTextField`（NSTextField）退出生产路径；placeholder / 规则药丸文案收敛成纯函数，
/// 视图与单测读同一份真源，不做两套。

// MARK: - 尺寸真源（纯值，可单测）

enum FFUnifiedDockMetrics {
    /// 态 1 小药丸高度。
    static let unfocusedHeight: CGFloat = 28
    /// 态 2 / 3 主药丸高度。
    static let pillHeight: CGFloat = 44
    /// 态 4 展开卡总高（与 FFDockLayoutContract.expandedHeight 同源，禁止另写常数）。
    static var expandedHeight: CGFloat { FFDockLayoutContract.expandedHeight }
    /// 态 5 规则药丸条高度。
    static let ruleStripHeight: CGFloat = 26
    /// 态 5 规则条与 AI 输入条之间的间距。
    static let ruleStripGap: CGFloat = 6
    /// 态 5 AI 输入条高度。
    static let aiBarHeight: CGFloat = 44
    /// 态 5 总高 = 26 + 6 + 44 = 76：全部包在宿主 bounds 内，绝不裁切。
    static var aiModeHeight: CGFloat { ruleStripHeight + ruleStripGap + aiBarHeight }

    // Plan 09.4 · P0-1：`ruleStripBleed` / `ruleStripFadeWidth` 已随横向 ScrollView 一并删除。
    // 规则条的上下玻璃光晕现在由统一的容器内画布（`canvasTopInset` / `canvasBottomInset`）
    // 承担；右沿渐隐是「内容被切」的遮羞布，改收纳成「更多规则」后不再需要。

    // MARK: - Plan 09.4 · P0-1 四边透明画布（**必须画在 GlassEffectContainer 内部**）

    /// 玻璃画布的左/右透明内衬（与外壳宿主外扩量同源，不写死 16）。
    ///
    /// 为什么必须在容器**内部**：macOS 26 的 `GlassEffectContainer` 是独立 Metal
    /// 合成层，严格按自身 bounds 裁切内部所有玻璃折射、融合桥与 `.shadow()`。
    /// 旧实现把 `.padding(.top/.bottom)` 挂在容器外面、又在各态容器外套死
    /// `.frame(height: 28/44/76)`，radius 20 / y 8 的向下投影与融合桥在容器内就被
    /// 一刀切平 —— 外层扩再多 buffer 也救不回来（这就是「几十轮未根治」的真元凶）。
    static var canvasHorizontalInset: CGFloat { ExpandableDetailsBar.dockRenderBuffer }

    /// 玻璃画布的顶部透明内衬：覆盖 `.shadow(radius: 12, y: 5)` 向上约 12pt 的扩散。
    static var canvasTopInset: CGFloat { ExpandableDetailsBar.dockRenderBuffer }

    /// 玻璃画布的底部透明内衬：完整覆盖 radius 20 / y 8 的 28pt 向下投影。
    static var canvasBottomInset: CGFloat { ExpandableDetailsBar.dockBottomShadowBuffer }

    /// 各态 `GlassEffectContainer` 的**真实高度** = 内容高度 + 上下画布。
    ///
    /// 与宿主高度严格相等（宿主 = currentHeight + dockRenderBuffer + dockBottomShadowBuffer），
    /// 因此容器不再被压扁，裁切从根上消失；而 `currentHeight` 仍上报 28/44/245/76，
    /// 列表避让公式零变化。
    static func canvasHeight(for state: FFBottomDockState) -> CGFloat {
        height(for: state) + canvasTopInset + canvasBottomInset
    }

    /// 态 1 小药丸宽度区间（计划：按内容自适应，约 160–220pt）。
    static let miniPillMinWidth: CGFloat = 160
    static let miniPillMaxWidth: CGFloat = 220
    /// 主药丸最小保底宽度（与 SlotMath 同源，禁止两处漂移）。
    static var minPillWidth: CGFloat { FFBottomDockSlotMetrics.minPillWidth }

    /// 态 1 宽度：按字形数估算内容宽，再夹进 160–220。
    /// 纯函数 —— 单测据此钉死「小药丸绝不会撑成整条卡宽」。
    static func miniPillWidth(text: String) -> CGFloat {
        // 11.5pt medium：中文约 11.5pt/字、ASCII 约 6.6pt/字，取偏大的保守值。
        let glyphs = text.reduce(CGFloat(0)) { partial, ch in
            partial + (ch.isASCII ? 6.6 : 11.5)
        }
        let content = glyphs + 14 * 2 + 12 + 8   // 左右内边距 + 图标 + 间距
        return min(miniPillMaxWidth, max(miniPillMinWidth, content))
    }

    /// 主药丸左内边距（计划：统一 12pt，消除旧的 48pt 死边距）。
    static let pillLeadingInset: CGFloat = 12
    /// 圆钮直径（态 2/3）。
    static var orbSize: CGFloat { FFBottomDockSlotMetrics.buttonSize }
    /// ✦ AI 圆钮直径（态 2/3）：设计稿 `.glass-orb.ai-orb` 是 **40px**，比普通圆钮 38px 大一档，
    /// 让它在槽位群最右更容易被认出。旧实现两种都用 38，属 1:1 复刻的尺寸偏差。
    static let aiOrbSize: CGFloat = 40
    /// S01（2026-12-04，Plan 06）测试钩子：右侧圆钮群在卡宽内所需的总宽度。
    /// 判据：contentWidth + 左右各 16pt 缓冲 ≤ 卡宽，否则就是「最右 ✨ 被裁」的形态。
    /// 纯函数，直接由槽位数推出来（与 SlotMath 同源，不引入第二套算术）。
    static func orbClusterWidth(slotCount: Int) -> CGFloat {
        guard slotCount > 0 else { return 0 }
        let orbTotal = CGFloat(slotCount - 1) * orbSize + aiOrbSize
        let gaps = CGFloat(max(0, slotCount - 1)) * orbGap
        return orbTotal + gaps
    }

    /// S01（2026-12-04，Plan 06）· 圆钮在 HStack 里的布局优先级。
    ///
    /// 主药丸挂 0、圆钮挂 1：HStack 先满足圆钮的固有尺寸，主药丸只吃剩下的余量。
    /// 旧实现三者都是默认 0，宽/窄切换时 SwiftUI 会把圆钮和药丸「按比例一起缩」，
    /// 于是圆钮被压扁、最右 ✦ 球拱进缓冲区内被裁。
    static let orbLayoutPriority: Double = 1
    /// 圆钮间距。
    ///
    /// N00（2026-12-02）：态 2/3 的「球距粘连」治本。
    /// 旧值沿用 FFBottomDockSlotMetrics.buttonGap = 6pt，而 44pt 主药丸是胶囊形、
    /// 右侧圆弧向内收，6pt 净距在真机上会让胶囊右弧与 ✦ AI 球（40pt 圆）视觉相切，
    /// 玻璃互相折射后读作一整块。计划要求 8pt 净间距，这里独立定值，
    /// 不再跟随槽位数学的 6pt（那个 6pt 是药丸指示器内部圆钮步距用的，语义不同）。
    static let orbGap: CGFloat = 8
    /// 态 3 缩略图边长。
    static let thumbSize: CGFloat = 28
    /// 态 4 顶部行高度。
    static let inspectorTopRowHeight: CGFloat = 32
    /// 态 4 顶部圆钮直径（比收起态小一档）。
    static let inspectorOrbSize: CGFloat = 30
    /// 态 4 AI 圆钮直径。
    static let inspectorAISize: CGFloat = 32
    /// 各态圆角（真值；外壳与 SwiftUI 同一份，单测钉死）。
    static let pillRadius: CGFloat = pillHeight / 2
    static let cardRadius: CGFloat = 18

    /// 给定态下宿主应上报的高度（外壳唯一出口）。
    /// 判别性：态 1 28 / 态 2-3 44 / 态 4 245 / 态 5 76，四档互不相等。
    static func height(for state: FFBottomDockState) -> CGFloat {
        switch state {
        case .unfocused: return unfocusedHeight
        // Q03：原地过滤条与主药丸同高（原地变形，不改变底坞占位 → 列表不跳）。
        case .focusedIdle, .focusedSelected, .filtering: return pillHeight
        case .expanded: return expandedHeight
        case .aiCommand: return aiModeHeight
        }
    }

    /// 给定态的圆角。
    static func radius(for state: FFBottomDockState) -> CGFloat {
        state == .expanded ? cardRadius : pillRadius
    }
}

// MARK: - Plan 09.4 · P0-1 · 规则条收纳规划（纯函数，可单测）

/// 态 5 规则条的**收纳规划**：给定卡宽，算出能单行放下几条、要收几条进「更多规则」。
///
/// 为什么必须是纯函数：这条规则直接决定「会不会退化成横向滚动」。旧实现靠
/// `ScrollView(.horizontal)` 硬兜，永远不裁但永远滚 —— 违反全仓红线。
/// 现在宽度不够就收纳成「更多规则」胶囊，判定逻辑可被 XCTest 毫秒级钉死：
/// 窄卡必须收纳、宽卡必须全显、任何场景下 `visibleCount + overflowCount == 总数`。
enum FFRuleStripPlanner {
    struct Plan: Equatable {
        /// 单行直接铺开的规则数（至少 1，否则一行全空）。
        var visibleCount: Int
        /// 收进「更多规则」popover 的规则数。
        var overflowCount: Int
        /// 估算占用的横向宽度（诊断用）。
        var usedWidth: CGFloat
    }

    /// 「更多规则」胶囊自身的宽度估算（图标 10 + 间距 5 + 4 个汉字 46 + 左右内边距 22）。
    static let morePillWidth: CGFloat = 88
    /// 相邻胶囊净间距（与视图里的 HStack(spacing:) 同源）。
    static let pillGap: CGFloat = 6

    /// 单枚胶囊的宽度估算：图标 10 + 间距 5 + 文字（中文 11.5/字、ASCII 6.6/字）+ 左右 22。
    /// 偏保守（宁可早收纳，也不让最后一枚被卡边切半）。
    static func pillWidth(_ title: String) -> CGFloat {
        let glyphs = title.reduce(CGFloat(0)) { partial, ch in
            partial + (ch.isASCII ? 6.6 : 11.5)
        }
        return ceil(10 + 5 + glyphs + 22)
    }

    /// 规划：能放几条、收几条。
    ///
    /// - Parameters:
    ///   - titles: 全部规则标题（顺序即绘制顺序）。
    ///   - availableWidth: 规则条可用宽度（已扣掉左右画布内衬）。
    static func plan(titles: [String], availableWidth: CGFloat) -> Plan {
        guard !titles.isEmpty else { return Plan(visibleCount: 0, overflowCount: 0, usedWidth: 0) }
        // 逐条累加，直到再加一条就超出可用宽度。
        var used: CGFloat = 0
        var fit = 0
        for title in titles {
            let need = (fit == 0 ? 0 : pillGap) + pillWidth(title)
            if used + need > availableWidth { break }
            used += need
            fit += 1
        }
        // 一条都放不下时也必须显示第一条（宁可轻微溢出，也不出现空条）。
        if fit == 0 { fit = 1; used = pillWidth(titles[0]) }
        let overflow = titles.count - fit
        guard overflow > 0 else {
            return Plan(visibleCount: fit, overflowCount: 0, usedWidth: used)
        }
        // 收纳后还要给「更多规则」胶囊腾位置：若放不下，就再让出一条。
        var visible = fit
        while visible > 1,
              used + pillGap + morePillWidth > availableWidth {
            visible -= 1
            used -= pillGap + pillWidth(titles[visible])
        }
        return Plan(visibleCount: visible,
                    overflowCount: titles.count - visible,
                    usedWidth: used + pillGap + morePillWidth)
    }
}

// MARK: - 表面材质（D-1129-01 拍板 B）

/// 浅色 95% 亮白 / 深色 94% 暗底 + macOS 26 Liquid Glass 模糊。
///
/// 为什么必须叠一层近乎不透明的实底：玻璃只提供模糊、不提供底色不透明度 —— 真机上 245pt
/// 展开卡因此「比列表更暗且透字」。B 档先用实底压住透字，再让玻璃负责边缘折射与高光。
enum FFUnifiedDockSurface {
    /// J02：底坞表面回归**真·Liquid Glass** —— 实底取设计稿 `--glass-bg`：
    /// 浅 rgba(255,255,255,0.68) / 深 rgba(34,40,54,0.68)。
    ///
    /// 旧 B 档用 0.95 / 0.94 的近不透明实底「压住透字」，代价是把 `.glassEffect` 的原生
    /// 折射与边缘高光整片盖死，并在右侧圆弧上留下双层灰边错位重影（真机 26120115 目检）。
    /// 0.68 是设计稿自己的玻璃底：既让玻璃真的透出背后的文件列表，又给文字一个稳定的
    /// 合成基面（浅色主文字对比度实测 13.2:1、深色 13.0:1，远高于 AA 4.5:1）。
    static let glassAlpha: CGFloat = 0.68
    /// 兼容旧断言名：浅/深实底现在同取 `--glass-bg` 的 0.68。
    static let lightAlpha: CGFloat = glassAlpha
    static let darkAlpha: CGFloat = glassAlpha
    /// J02：`GlassEffectContainer` 的统一间距（主药丸 / 动作圆钮 / ✦ 之间 8pt）。
    static let glassContainerSpacing: CGFloat = 8
    /// J02：态 4 展开卡的原生玻璃 tint 强度（浅 0.72 白 / 深 0.78 深底）。
    /// R00c（2026-12-03，Plan 05）：展开卡改用「清透亮白」tint（浅 0.84 / 深 0.88），
    /// 旧 0.72 在浅色下透出过多底层列表，245pt 大卡读作一块浑浊灰板。
    static let expandedTintAlphaLight: CGFloat = 0.84
    static let expandedTintAlphaDark: CGFloat = 0.88
    /// J02：✦ 圆钮的原生玻璃 tint 强度（设计稿 `--glass-ai-bg` 的 22%）。
    static let aiOrbTintAlpha: CGFloat = 0.22

    /// T00f（Plan 07）· 态 4 展开卡的**高可读清透实底**不透明度。
    ///
    /// 为什么需要它：tint 玻璃只提供模糊与边缘光，不保证合成基面的不透明度。
    /// 深色下底层列表的白色文件名会直接透穿叠在元数据上（真机 02 图重影），
    /// 浅色下 0.84 白 tint 与冷灰背景混成脏灰（详情卡比它上面的白卡还暗）。
    /// 0.94 是「清亮纯白 / 彻底压住白字」与「仍读得出是一层玻璃」的交点：
    /// 剩 6% 通透留给边缘折射，主体不再受底层内容干扰。
    static let expandedSurfaceAlpha: CGFloat = 0.94

    /// 态 4 展开卡实底：浅色 #FFFFFF@0.94 / 深色 #1B212E@0.94。
    static func expandedSurfaceColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(27.0 / 255.0, 33.0 / 255.0, 46.0 / 255.0,
                                        alpha: expandedSurfaceAlpha)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: expandedSurfaceAlpha)
    }

    /// B06（Plan 08 · M4）：底坞药丸/胶囊的**物理投影承载底**。
    ///
    /// 真机缺陷：`.dockShadow` 直接挂在透明底的 `.glassEffect` 上，SwiftUI 的 `.shadow()`
    /// 没有不透明像素可以投射，三层柔影在浅色白卡上几乎全被吃掉 —— 44pt 主药丸读作
    /// 「贴在纸面上的一张白贴纸」。这里在玻璃**之下**垫一层高实底胶囊，让投影有实体可投。
    static func dockBackingColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(30.0 / 255.0, 36.0 / 255.0, 50.0 / 255.0, alpha: 0.65)
        }
        return NSColor.white.withAlphaComponent(0.90)
    }

    /// 承载底的 0.5pt 轮廓：浅色 rgba(15,23,42,0.09) / 深色 white@0.12。
    static func dockBackingEdgeColor(isDark: Bool) -> NSColor {
        if isDark { return NSColor.white.withAlphaComponent(0.12) }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.09)
    }
    /// B06（Plan 08 · M4）：展开卡的单层实底描边色。
    /// 浅色 rgba(15,23,42,0.09)（与卡头暗环同源）、深色 white@0.10。
    /// 撤掉玻璃层之后，卡面与底层列表的唯一分界就靠这道 0.5pt 细描边 + 外投影。
    static func expandedEdgeColor(isDark: Bool) -> NSColor {
        if isDark { return NSColor.white.withAlphaComponent(0.10) }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.09)
    }
    /// 态 4 展开卡的玻璃 tint 底色：浅色白 0.72 / 深色 #171C26 0.78。
    ///
    /// 为什么展开卡还要 tint 而不是纯玻璃：245pt 卡里是多行元数据 + 7 色标签 + 注释框，
    /// 纯玻璃在彩色缩略图滚过时对比度会掉到 3:1 以下；tint 把它压回 AA 以上。
    static func expandedTintColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(23.0 / 255.0, 28.0 / 255.0, 38.0 / 255.0,
                                        alpha: expandedTintAlphaDark)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: expandedTintAlphaLight)
    }

    static func baseColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(23.0 / 255.0, 28.0 / 255.0, 38.0 / 255.0, alpha: darkAlpha)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: lightAlpha)
    }

    /// 主文字色：浅色 #0F172A / 深色 #F8FAFC（设计稿 --text-1）。
    static func labelColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(248.0 / 255.0, 250.0 / 255.0, 252.0 / 255.0, alpha: 0.94)
        }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.92)
    }

    /// 次文字色（设计稿 --text-2）。
    static func secondaryLabelColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(203.0 / 255.0, 213.0 / 255.0, 225.0 / 255.0, alpha: 0.74)
        }
        return FFDesign.Color.srgb(51.0 / 255.0, 65.0 / 255.0, 85.0 / 255.0, alpha: 0.72)
    }

    /// WCAG 2.1 相对亮度。
    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func channel(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
            + 0.7152 * channel(rgb.greenComponent)
            + 0.0722 * channel(rgb.blueComponent)
    }

    /// 把带 alpha 的底色合成到给定背景上。
    static func composited(_ color: NSColor, over backdrop: NSColor) -> NSColor {
        let fg = color.usingColorSpace(.sRGB) ?? color
        let bg = backdrop.usingColorSpace(.sRGB) ?? backdrop
        let a = max(0, min(1, fg.alphaComponent))
        return FFDesign.Color.srgb(fg.redComponent * a + bg.redComponent * (1 - a),
                                   fg.greenComponent * a + bg.greenComponent * (1 - a),
                                   fg.blueComponent * a + bg.blueComponent * (1 - a),
                                   alpha: 1)
    }

    /// 底坞底色压在「上下文」之上的实际观感色（浅色窗口≈#F2F5FA / 深色窗口≈#0B0F16）。
    static func effectiveBase(isDark: Bool) -> NSColor {
        let backdrop = isDark
            ? FFDesign.Color.srgb(11.0 / 255.0, 15.0 / 255.0, 22.0 / 255.0, alpha: 1)
            : FFDesign.Color.srgb(0.95, 0.96, 0.98, alpha: 1)
        return composited(baseColor(isDark: isDark), over: backdrop)
    }

    /// 主文字与底色的对比度（计划要求深浅双态均 ≥ 4.5:1）。
    static func contrastRatio(isDark: Bool) -> CGFloat {
        let l1 = relativeLuminance(effectiveBase(isDark: isDark))
        let l2 = relativeLuminance(labelColor(isDark: isDark))
        let hi = max(l1, l2), lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: - 圆钮材质（设计稿 .glass-orb 的三个 token）

    /// 圆钮走哪种材质：正常态一律原生玻璃，只有「降低透明度」时才回退实底。
    ///
    /// 抽成纯函数是为了让单测能钉住这条语义 —— SwiftUI 的 `.glassEffect` 无法离屏内省，
    /// 但「什么时候该用玻璃、什么时候该回退」是可以用一个 `Equatable` 值判定的。
    enum OrbMaterial: Equatable {
        case nativeGlass
        case solidFallback
    }

    static func orbMaterial(reduceTransparency: Bool) -> OrbMaterial {
        reduceTransparency ? .solidFallback : .nativeGlass
    }

    /// 圆钮实底（设计稿 `--glass-bg`）：浅 rgba(255,255,255,0.68) / 深 rgba(34,40,54,0.68)。
    ///
    /// 为什么不是直接复用卡面 `baseColor`（浅 0.95 白）：圆钮若与白卡同色同亮度，
    /// 它和纸面之间就只剩那圈 0.5pt 描边可分辨；而浅色描边是白色 0.72，压在白卡上
    /// 对比度 1.00:1 —— 真机上五枚动作圆钮整片读作「白纸上的白圆片」，图标像浮在卡上。
    /// 按设计稿降到 0.68 并配一圈暗环 + 两层投影，圆钮才有真实的凸起边界。
    static func orbBaseColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(34.0 / 255.0, 40.0 / 255.0, 54.0 / 255.0, alpha: 0.68)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: 0.68)
    }

    /// 圆钮外环（设计稿 `--glass-outer-ring`）：浅 rgba(15,23,42,0.14) / 深 rgba(0,0,0,0.35)。
    ///
    /// 这是浅色态圆钮唯一的分界线：白色描边在白卡上没有对比，暗环把圆从纸面上「切」出来。
    /// 深色态反过来——白描边（`--glass-border` 0.16）负责边界，暗环负责压在暗底上的接触感。
    ///
    /// P03-3（2026-12-03）：浅色 0.09 → 0.14。纯白空白卡上底坞正常态只挂原生玻璃，
    /// 0.09 的暗环在 #FFFFFF 上约 1.14:1，真机读作「圆钮边缘若有若无」；0.14 提到约 1.22:1，
    /// 仍在「不变成一圈描边」的上限内（单测钉 < 0.2），但轮廓能立住。
    static func orbRingColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(0, 0, 0, alpha: 0.35)
        }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.14)
    }

    /// 圆钮顶部 inset 高光（设计稿 `inset 0 1px 0.5px rgba(255,255,255,0.96)`）。
    static func orbHighlightAlpha(isDark: Bool) -> CGFloat { isDark ? 0.22 : 0.96 }

    /// 圆钮外投影（设计稿 `--glass-btn-shadow`）：贴近层 + 扩散层。
    ///
    /// 返回 (颜色, 半径, y 位移) 三元组。投影是圆钮在浅色纸上「浮起来」
    /// 的主要依据：0.5pt 描边的对比只有 1.2:1，靠它单独撑不起边界。
    ///
    /// T00f（Plan 07）：浅色与底坞本体同步升到三层 —— 8 枚圆钮一排放着，
    /// 若它们只有两层薄影而整条底坞是三层柔影，圆钮会读作「贴在玻璃上的平面图标」，
    /// 与「浮在玻璃上的一颗珠子」正好相反。
    static func orbShadowSpecs(isDark: Bool) -> [(color: NSColor, radius: CGFloat, y: CGFloat)] {
        if isDark {
            return [
                (FFDesign.Color.srgb(0, 0, 0, alpha: 0.48), 24, 10),
                (FFDesign.Color.srgb(0, 0, 0, alpha: 0.24), 6, 2)
            ]
        }
        // 顺序与既有断言一致：**扩散层在前、贴近层在后**（半径与 y 递减）。
        // 这是 N02 就定下的数组契约（`FFUnifiedBottomDockTests` 逐层断言 specs[0] 最大），
        // 视觉上叠影子顺序无关（.shadow 是叠加而非覆盖），但数组顺序被测试锁死。
        let ink = FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 1)
        return [
            (ink.withAlphaComponent(0.08), 28, 10),
            (ink.withAlphaComponent(0.15), 18, 6),
            (ink.withAlphaComponent(0.08), 4, 2)
        ]
    }

    /// AI 圆钮外投影（设计稿 `--glass-ai-shadow`）：紫光 + 环境遮蔽。
    static func aiOrbShadowSpecs(isDark: Bool) -> [(color: NSColor, radius: CGFloat, y: CGFloat)] {
        let purple = FFDesign.Color.aiAccent
        if isDark {
            return [
                (FFDesign.Color.srgb(0, 0, 0, alpha: 0.48), 28, 12),
                (purple.withAlphaComponent(0.30), 20, 0)
            ]
        }
        return [
            (purple.withAlphaComponent(0.20), 22, 8),
            (FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.07), 6, 2)
        ]
    }
}
// MARK: - 移动到… 的目标卡

/// 「移动到…」目标卡的分组。
///
/// N06（2026-12-02）：三栏 + 轨道堆叠后，可移动目标不再只有「对侧那一张」——
/// 同屏可见的卡和滚出窗口的卡对用户的代价完全不同（前者一眼能看见，后者要先滑回去）。
/// 气泡按这两组分节列出，避免把 6 张卡平铺成一串同名目录。
enum FFDockMoveTargetGroup: String, Equatable {
    /// 当前舞台窗口里可见的卡。
    case visible
    /// 在轨道里但已滚出窗口的卡。
    case stacked

    var title: String {
        switch self {
        case .visible: return "同屏可见"
        case .stacked: return "轨道堆叠"
        }
    }
}

/// 「移动到…」popover 的一行：目标目录 + 副文本。由外壳从另一侧面板真实状态生成，视图不编造。
struct FFDockMoveTarget: Identifiable, Equatable {
    /// 目标目录路径（同时作为 `Identifiable` 的 id）。
    let id: String
    /// 目标卡显示名（目录名）。
    let name: String
    /// 副文本（可用空间 / 只读提示）。
    let detail: String
    /// N06：目标卡此刻是否在同屏窗口里（决定气泡分节）。
    let group: FFDockMoveTargetGroup

    init(path: String, name: String, detail: String = "",
         group: FFDockMoveTargetGroup = .visible) {
        self.id = path
        self.name = name
        self.detail = detail
        self.group = group
    }
}

/// AI 条上方的一枚快速整理规则药丸（文案与动作来自 `ExpandableDetailsBar.quickOrganizeRules`）。
struct FFDockAIRule: Identifiable, Equatable {
    var id: String { action.rawValue }
    let title: String
    let action: FFQuickOrganizeAction
    let isAI: Bool
}

// MARK: - 统一底坞视图

/// 五态统一底坞。所有交互都是真实的 SwiftUI 控件，没有任何命中测试短路。
struct FFUnifiedBottomDockView: View {
    @ObservedObject var model: FFBottomDockViewModel
    /// M01B（2026-12-02）：系统「降低透明度」开关。正常态一律走原生 `.glassEffect`，
    /// 只有它为 true 时圆钮才回退高对比实底（玻璃在降透明态下是空的）。
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    // MARK: 出口（由 ExpandableDetailsBar 注入；视图自身不持有业务状态）

    var onFocusRequest: () -> Void = {}
    var onOpenAI: () -> Void = {}
    var onCloseAI: () -> Void = {}
    var onAIQueryChange: (String) -> Void = { _ in }
    var onAISubmit: (String) -> Void = { _ in }
    var onAIRule: (FFQuickOrganizeAction) -> Void = { _ in }
    var onAction: (FFBottomDockAction) -> Void = { _ in }
    var onExpand: () -> Void = {}
    var onCollapse: () -> Void = {}
    var onQuickLook: () -> Void = {}
    var onRename: (String) -> Void = { _ in }
    var onToggleTag: (String) -> Void = { _ in }
    var onCommitComment: (String) -> Void = { _ in }
    var onMoveTo: (String) -> Void = { _ in }
    /// N06：气泡底部「选择其他文件夹…」→ 宿主弹 NSOpenPanel 挑真实目录。
    var onChooseFolder: () -> Void = {}
    var onKillSwitch: () -> Void = {}
    var onThumbEdgeChange: (CGFloat) -> Void = { _ in }
    /// Q03：卡内 ⌘F 原地过滤。三个出口 —— 实时过滤、转为独立搜索卡、Esc 退出。
    var onFilterChange: (String) -> Void = { _ in }
    var onFilterPromote: () -> Void = {}
    var onFilterDismiss: () -> Void = {}

    @State private var overflowOpen = false
    @State private var moveToOpen = false
    /// Plan 09.4 · P0-1：窄卡「更多规则」popover 的开合态。
    @State private var overflowRulesOpen = false
    @State private var aiDraft = ""
    @FocusState private var aiFocused: Bool
    @FocusState private var filterFocused: Bool

    private var isDark: Bool { model.isDark }
    private var labelColor: Color { Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)) }
    private var secondaryColor: Color { Color(nsColor: FFUnifiedDockSurface.secondaryLabelColor(isDark: isDark)) }
    private var accentColor: Color { Color(nsColor: FFAccent.current) }
    private var aiPurple: Color { Color(nsColor: FFDesign.Color.aiAccent) }
    /// 删除红：显式 sRGB（设计稿 --red = #FF3B30），不用语义 `Color.red`。
    ///
    /// 真机 + 离屏双重实测：语义 `Color.red` 在离屏渲染 / 部分合成路径下会被解析成当次
    /// 上下文的强调色，浅色态下表现为「白底白图标」——正是计划点名「删除图标绝不白色隐身」
    /// 那一条。改成显式色值后深浅两态都是可辨识的红。
    private var dangerColor: Color {
        Color(nsColor: FFDesign.Color.srgb(1.0, 59.0 / 255.0, 48.0 / 255.0, alpha: 1))
    }
    /// 设计稿 --glass-ai-bg 的蓝色端点（10,132,255）。
    private var aiBlue: Color { Color(nsColor: FFDesign.Color.srgb(10.0 / 255.0, 132.0 / 255.0, 1.0, alpha: 1)) }
    private var surfaceColor: Color { Color(nsColor: FFUnifiedDockSurface.baseColor(isDark: isDark)) }
    /// J02：设计稿 `--glass-outer-ring`（浅 rgba(15,23,42,0.09) / 深 rgba(0,0,0,0.35)）。
    /// 旧实现用的是 `Color.white.opacity(isDark ? 0.16 : 0.70)` 白 hairline —— 浅色叠在白卡上
    /// 等于没有边界，真机上药丸读作「一片白」。原生 Liquid Glass 自己只给高光不给暗环，
    /// 所以边界必须由这一道 0.5pt 暗环补上（与设计稿 `.liquid-glass` 的 `border` 同义）。
    private var outerRingColor: Color { Color(nsColor: FFUnifiedDockSurface.orbRingColor(isDark: isDark)) }

    var body: some View {
        Group {
            switch model.state {
            case .unfocused: unfocusedPill
            case .focusedIdle: focusedIdleRow
            case .focusedSelected: focusedSelectedRow
            case .expanded: expandedCard
            case .aiCommand: aiCommandStack
            case .filtering: filteringRow
            }
        }
        // S01（2026-12-04，Plan 06）：把 ExpandableDetailsBar 外扩出来的 16pt 渲染缓冲
        // 原数内缩回来。ExpandableDetailsBar.installUnifiedDockIfNeeded() 把宿主向左/右/上
        // 各外扩 dockRenderBuffer（16pt），好让 .glassEffect 的边缘折射光晕有地方画；
        // 但本视图的根内容铺的是 .frame(maxWidth: .infinity) —— 不内缩就会一路画到
        // +16pt 缓冲里，最右 ✦ AI 圆钮被卡片 clipContainer 右沿硬切掉一半。
        // 三条不变量：① 内缩量与 buffer 同源（不写死 16，杜绝两处漂移）；
        // ② 只让内容区落在宿主原 bounds 内，缓冲仍是纯透明边距；
        // ③ 根对齐保持 .bottom，28/44/245/76 四档高度与避让公式零变化。
        // M1（Plan 09.1）· 水平缓冲**移进各态玻璃容器内部**（见每个态里的
        // `.padding(.horizontal, ExpandableDetailsBar.dockRenderBuffer)`）。
        // 宿主比药丸内容宽 32pt，容器铺满宿主后玻璃的融合桥与边缘折射才有完整画布；
        // 旧写法在根节点内缩，容器自己仍只有内容宽，相邻玻璃的融合桥被压成一条竖切线。
        // R00（Plan 09.4 · P0-1）· **根因**：macOS 26 的 GlassEffectContainer 是独立
        // Metal 合成层，严格按自身 bounds 裁切内部所有玻璃折射、融合桥与 .shadow。
        // 旧实现把 .padding(.top/.bottom) 挂在容器**外面**、又在各态容器外套死
        // .frame(height: 28/44/76)，于是 radius 20 / y 8 的向下投影与融合桥在容器内
        // 就被一刀切平，外层扩再多 buffer 也救不回来。
        // 现在四边透明画布**全部移进容器内部**（见 FFDockCanvasInsetModifier），
        // 容器真实撑满整个宿主（高度 = currentHeight + 16 + 28），裁切彻底消失。
        // currentHeight 仍上报 28 / 44 / 245 / 76，列表避让公式零变化。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    // MARK: - 态 1 · 非焦点卡片：28pt 居中极简小药丸（绝不出现 AI 圆钮）

    private var unfocusedPill: some View {
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button(action: onFocusRequest) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(secondaryColor)
                        Text(model.unfocusedText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(labelColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: FFUnifiedDockMetrics.unfocusedHeight)
                    .frame(width: FFUnifiedDockMetrics.miniPillWidth(text: model.unfocusedText))
                    // J02：撤销不透明实底与白色 hairline。
                    // R00c（2026-12-03，Plan 05）：正常态连 0.5pt 暗环也一并撤掉 ——
                    // 手绘描边会把原生玻璃的边缘折射压成一条 2D 灰线（浅色实拍最明显）。
                    // 边界改由玻璃自身的边缘高光 + 双层浮空影表达。
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                // B06（Plan 08 · M4）：阴影必须有实体可投 —— 在玻璃**之下**垫高实底胶囊，
                // 再叠三层柔影。旧实现把 .shadow 挂在透明底的玻璃上，浅色白卡上几乎全被吃掉。
                .dockBacking(Capsule(style: .continuous), isDark: isDark)
                // P03-3（2026-12-03）：正常态原生玻璃之后补一层贴合胶囊轮廓的浮空投影。
                // 玻璃本身不投影，纯白卡上 28pt 小药丸只剩一道 0.14 暗环，读作「贴纸」。
                .dockShadow(isDark: isDark)
                .help("切换到这张卡片")
                .accessibilityIdentifier("unifiedDock.miniPill")
                Spacer(minLength: 0)
            }
            // Plan 09.4 · P0-1：四边透明画布在容器**内部**撑开，容器真实高度 =
            // 28 + 16 + 28，与宿主严格等高 —— Metal 合成层不再有可裁的矩形外沿。
            .dockCanvas()
        }
        .frame(height: FFUnifiedDockMetrics.canvasHeight(for: .unfocused))
    }

    // MARK: - 态 2 · 焦点卡片无选中：44pt 主药丸 +（粘贴?）+ AI

    private var focusedIdleRow: some View {
        // J02：主药丸 / 粘贴圆钮 / ✦ 圆钮放进同一个 GlassEffectContainer ——
        // macOS 26 的容器会让相邻玻璃自动「融」成一体（Apple Music 底栏那种液态融合感）。
        // 各视图各自挂 .glassEffect 时，玻璃之间只会并排，不会互相折射。
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            HStack(spacing: FFUnifiedDockMetrics.orbGap) {
                // G03C 第 2 项：态 2 保持**单行精炼**「N 项 · X GB 可用」。
                // 旧实现这里还有第二行「目录名 · 点击文件查看操作，或点右侧 AI 整理」，
                // 真机上被截成 `ff_b2_move_dst_5A2…` 这种半截路径，纯噪声 ——
                // 提示语该出现在首次打开的欢迎卡里，不该常驻占掉药丸的第二行。
                mainPill(tap: nil) {
                    HStack(spacing: 10) {
                        directoryGlyph
                        Text(model.nameText)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(labelColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                }
                if model.hasClipboardFiles {
                    orbButton(symbol: FFBottomDockSwiftUIView.symbol(for: .paste),
                              help: "粘贴到当前目录 (⌘V)",
                              tint: accentColor,
                              size: FFUnifiedDockMetrics.orbSize,
                              identifier: "unifiedDock.orb.paste") { onAction(.paste) }
                }
                // 圆钮的 fixedSize + layoutPriority 已在 orbButton / aiOrb 内部统一挂载，
                // 行级不再重复 —— 一处定义，态 2/态 3/展开卡三处共用同一份约束语义。
                aiOrb(size: FFUnifiedDockMetrics.aiOrbSize)
            }
            // Plan 09.4 · P0-1：融合桥与三段柔影都画在容器内部这块画布里。
            .dockCanvas()
        }
        .frame(height: FFUnifiedDockMetrics.canvasHeight(for: .focusedIdle))
    }

    // MARK: - 态 3 · 焦点卡片选中态：缩略图主药丸（左压）+ 动态圆钮群

    private var focusedSelectedRow: some View {
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            HStack(spacing: FFUnifiedDockMetrics.orbGap) {
                mainPill(tap: onExpand) {
                    HStack(spacing: 10) {
                        thumbnailStack
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.nameText)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(labelColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(model.subText)
                                .font(.system(size: 10.5))
                                .foregroundStyle(secondaryColor)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                    }
                }
                slotOrbs(orbSize: FFUnifiedDockMetrics.orbSize, isInspector: false)
            }
            .dockCanvas()
        }
        .frame(height: FFUnifiedDockMetrics.canvasHeight(for: .focusedSelected))
    }

    // MARK: - 槽位圆钮群（态 3 与态 4 共用同一份 SlotMath 结果）

    @ViewBuilder
    private func slotOrbs(orbSize: CGFloat, isInspector: Bool) -> some View {
        ForEach(Array(model.slots.enumerated()), id: \.offset) { _, slot in
            switch slot {
            case .action(let action):
                if action == .moveTo {
                    moveToOrb(size: orbSize)
                } else {
                    orbButton(symbol: FFBottomDockSwiftUIView.symbol(for: action),
                              help: FFBottomDockSwiftUIView.title(for: action),
                              tint: action == .trash ? dangerColor : labelColor,
                              size: orbSize,
                              identifier: "unifiedDock.orb.\(action.rawValue)") {
                        onAction(action)
                    }
                }
            case .overflow:
                overflowOrb(size: orbSize)
            case .ai:
                aiOrb(size: isInspector ? FFUnifiedDockMetrics.inspectorAISize : FFUnifiedDockMetrics.aiOrbSize)
            }
        }
    }

    private func overflowOrb(size: CGFloat) -> some View {
        Button { overflowOpen.toggle() } label: {
            orbGlyph(symbol: "ellipsis", tint: labelColor, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency)
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help("更多操作")
        .accessibilityIdentifier("unifiedDock.orb.overflow")
        .popover(isPresented: $overflowOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("更多操作与工具")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.top, 4)
                ForEach(Array(model.overflowActions.enumerated()), id: \.offset) { _, action in
                    Button {
                        overflowOpen = false
                        onAction(action)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: FFBottomDockSwiftUIView.symbol(for: action))
                                .font(.system(size: 11))
                                .frame(width: 14)
                            Text(FFBottomDockSwiftUIView.title(for: action))
                                .font(.system(size: 12))
                            Spacer(minLength: 12)
                        }
                        .foregroundStyle(action == .trash ? dangerColor : labelColor)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .frame(minWidth: 190, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
        }
    }

    /// N06（2026-12-02）：**不再有「唯一目标就静默直移」这条捷径。**
    ///
    /// 旧实现（H03）在 `moveTargets.count == 1` 时点一下就真的把文件搬走——
    /// 双栏时代只有一张对侧卡，误触代价是「文件跑到了另一个目录」；
    /// 三栏 + 轨道堆叠之后，点一下圆钮和点一下「删除」在视觉上同样轻，
    /// 而真实后果是跨目录移动（撤销还得靠 ⌘Z）。现在一律先弹气泡确认，
    /// 气泡底部再给一条「选择其他文件夹…」兜住「目标不在任何卡里」的情形。
    private func moveToOrb(size: CGFloat) -> some View {
        Button {
            moveToOpen.toggle()
        } label: {
            orbGlyph(symbol: FFBottomDockSwiftUIView.symbol(for: .moveTo), tint: labelColor, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency)
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help("移动到另一张卡片或文件夹…")
        .accessibilityLabel("移动到另一张卡片或文件夹")
        .accessibilityIdentifier("unifiedDock.orb.moveTo")
        .popover(isPresented: $moveToOpen, arrowEdge: .bottom) {
            moveToPopover
        }
    }

    /// 「移动到…」气泡：按「同屏可见 / 轨道堆叠」分节，底部固定一条挑文件夹入口。
    private var moveToPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("确认移动 \(model.selectedCount) 项")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.top, 4)
            if model.moveTargets.isEmpty {
                Text("没有可移动的目标卡片")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 4)
            } else {
                ForEach([FFDockMoveTargetGroup.visible, .stacked], id: \.rawValue) { group in
                    let items = model.moveTargets.filter { $0.group == group }
                    if !items.isEmpty {
                        if group == .stacked || model.moveTargets.contains(where: { $0.group == .visible }) {
                            Text(group.title)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 9)
                                .padding(.top, 4)
                        }
                        ForEach(items) { target in
                            Button {
                                moveToOpen = false
                                onMoveTo(target.id)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11))
                                    Text(target.name)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 12)
                                    Text(target.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .frame(minWidth: 200, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(target.id)
                        }
                    }
                }
            }
            Divider().padding(.vertical, 3)
            Button {
                moveToOpen = false
                onChooseFolder()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                    Text("选择其他文件夹…")
                        .font(.system(size: 12))
                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .frame(minWidth: 200, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在磁盘上挑一个目标文件夹")
            .accessibilityIdentifier("unifiedDock.orb.moveTo.chooseFolder")
        }
        .padding(6)
    }

    // MARK: - 态 4 · 展开详情大卡（复用 FFBottomDockInspectorView 与同一份内容模型）

    private var expandedCard: some View {
        FFBottomDockInspectorView(
            model: model,
            content: model.inspectorContent,
            thumbnail: model.inspectorThumbnail,
            thumbEdge: Binding(
                get: { model.inspectorThumbEdge },
                set: { onThumbEdgeChange($0) }
            ),
            cardWidth: model.cardWidth,
            activeTagColors: model.inspectorActiveTags,
            comment: model.inspectorComment,
            onCollapse: onCollapse,
            onToggleTag: onToggleTag,
            onCommitComment: onCommitComment,
            onQuickLook: onQuickLook,
            onRename: onRename,
            onAction: onAction,
            onAI: onOpenAI,
            onKillSwitch: onKillSwitch,
            onMoveTarget: onMoveTo,
            onChooseFolder: onChooseFolder
        )
        // T00f（Plan 07）· 根治态 4 的两处真机缺陷。
        //
        // ① 深色透字：旧 tint 玻璃的合成基面太薄，底层列表的白色文件名会直接透穿，
        //    叠在元数据上形成重影（真机 02 图）。
        // ② 浅色发灰：纯白 0.72 tint 在暖白卡片纸面上与背景的冷灰混成一片脏灰，
        //    245pt 大卡读起来比它上面的白卡还暗，恰好与「详情卡应该更清亮」相反。
        //
        // 现在的口径：高可读清透**实底** + 极轻磨砂 —— 浅色 #FFFFFF@0.94（清亮纯白不发灰），
        // 深色 #1B212E@0.94（彻底压住底层白字透穿）。0.94 而非 1.0 是为了留住一丝
        // 「玻璃浮在内容之上」的通透暗示，同时把合成对比度提到 AA 以上。
        // B06（Plan 08 · M4）· 撤掉「tint 玻璃 + 外置实底 + 底部渐隐」三层 18pt 圆角叠罗汉。
        // 真机缺陷：玻璃折射透镜在**四个圆角**把下面那层实底的边缘折成 4 块灰斑，
        // 底部渐隐遮罩又在卡底反射出一道横向灰带 —— 245pt 大卡的边角读作「脏了」。
        // 现在只留**单一清透实底卡片**：无玻璃折射灰角，投影与描边负责浮起感。
        .background(
            RoundedRectangle(cornerRadius: FFUnifiedDockMetrics.cardRadius, style: .continuous)
                .fill(Color(nsColor: FFUnifiedDockSurface.expandedSurfaceColor(isDark: isDark)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: FFUnifiedDockMetrics.cardRadius, style: .continuous)
                .strokeBorder(Color(nsColor: FFUnifiedDockSurface.expandedEdgeColor(isDark: isDark)),
                              lineWidth: 0.5)
        )
        // T00f：展开卡是底坞里面积最大的一块，必须与主药丸共用同一套浮空影，
        // 否则 245pt 大卡读作「贴在列表上的一层膜」（旧实现这里完全没有影）。
        .dockShadow(isDark: isDark)
        // B06：底部 14pt 渐隐遮罩一并撤掉。它原本用来「淡出」被圆角切半的最后一行，
        // 但叠在玻璃上时会在卡底反射出一条横向灰带；零截断改由「显示更多… 进 ScrollView +
        // 底部 16pt 呼吸带」保证（见 FFBottomDockInspectorView.fieldsColumn）。
        //
        // Plan 09.4 · P0-1：展开卡也必须走同一块容器内画布 —— 若只删外层 padding
        // 而不补画布，245pt 卡会被 bottom 对齐压到宿主最底、整体下沉 28pt。
        .dockCanvas()
        // 展开卡的高度是**面板自适应**的（`FFDetailsLayoutPolicy.expandedHeight(forPaneHeight:)`
        // 在矮面板里会把 245 收敛下来），因此这里不锁死固定高度，而是吃满宿主：
        // 宿主高 = currentHeight + 16 + 28，画布吃掉 44 后剩下的正是卡片高度。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    // MARK: - 态 5 · 规则药丸条（26）+ 6 + AI 输入条（44）= 76，全在 bounds 内

    private var aiCommandStack: some View {
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            VStack(spacing: FFUnifiedDockMetrics.ruleStripGap) {
                ruleStrip
                aiBar
            }
            // Plan 09.4 · P0-1：态 5 的玻璃画布同样在容器内部撑开 ——
            // 规则条 26 + 6 + 输入条 44 = 76 是**内容高度**，容器真实高度 76+16+28。
            .dockCanvas()
        }
        .frame(height: FFUnifiedDockMetrics.canvasHeight(for: .aiCommand))
    }

    /// G03C 第 3 项：药丸里那枚「本地 / AI」文字徽标（11pt 字 + 5pt 内衬 + 胶囊底）
    /// 每枚吃掉约 34pt 横向，五枚合计 170pt —— 标准卡宽下正好把五个标题全逼成
    /// `按类型…` / `按日期…` / `批量重…`。改成一枚 11pt 前置图标（闪电=本地 / 星芒=AI），
    /// 语义不变、宽度收一半；外层再套横向 ScrollView 兜住极窄卡宽，永不出现省略号。
    private var ruleStrip: some View {
        // Plan 09.4 · P0-1 第 3 项：**彻底移除 `ScrollView(.horizontal)` 与 -6pt 负 padding**。
        //
        // 旧实现把 5 枚规则胶囊塞进横向 ScrollView：既违反「全仓禁用横向滚动药丸条」
        // 红线（与卡片流横向快切手势冲突），又必须靠 `-6pt` 负 padding 把 38pt 的
        // 绘制高硬塞回 26pt 契约 —— 窄卡时第 5 枚胶囊永远贴边或被渐隐遮罩劈半。
        //
        // 现在走计划的第二分支「窄卡收纳为『更多规则』」：宽卡单行铺开全部规则，
        // 卡宽不够时把放不下的收进一枚「更多规则」胶囊（popover 列全），
        // 单行 26pt 高度恒定 —— 没有横向滚动、没有渐隐遮罩、没有负 padding，
        // 态 5 的 76pt 契约与列表避让公式也零变化（不引入高度抖动）。
        // 判定逻辑收口在纯函数 `FFRuleStripPlanner.plan`，单测直接钉死。
        let plan = FFRuleStripPlanner.plan(
            titles: model.aiRules.map(\.title),
            availableWidth: max(160, model.cardWidth - FFUnifiedDockMetrics.canvasHorizontalInset * 2)
        )
        return HStack(spacing: 6) {
            ForEach(Array(model.aiRules.prefix(plan.visibleCount))) { rule in
                rulePill(rule)
            }
            if plan.overflowCount > 0 {
                moreRulesPill(Array(model.aiRules.suffix(plan.overflowCount)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
    }

    /// 一枚规则胶囊（宽卡与「更多规则」列表共用同一套外观）。
    private func rulePill(_ rule: FFDockAIRule) -> some View {
        Button {
            onAIRule(rule.action)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: rule.isAI ? "sparkles" : "bolt.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(rule.isAI ? aiPurple : secondaryColor)
                Text(rule.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 11)
            .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
            // J02：规则药丸去掉不透明实底。
            // R00c：连暗环一并撤掉（正常态手绘描边会盖住玻璃边缘折射）。
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .help(rule.isAI ? "\(rule.title)（AI）" : "\(rule.title)（本地）")
        .accessibilityIdentifier("unifiedDock.rule.\(rule.action.rawValue)")
    }

    /// 窄卡收纳：把放不下的规则收进一枚「更多规则」胶囊，popover 里逐条列全。
    private func moreRulesPill(_ hidden: [FFDockAIRule]) -> some View {
        Button { overflowRulesOpen.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                Text("更多规则")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 11)
            .frame(height: FFUnifiedDockMetrics.ruleStripHeight)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .help("还有 \(hidden.count) 条整理规则")
        .accessibilityIdentifier("unifiedDock.rule.more")
        .popover(isPresented: $overflowRulesOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("更多整理规则")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.top, 4)
                ForEach(hidden) { rule in
                    Button {
                        overflowRulesOpen = false
                        onAIRule(rule.action)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: rule.isAI ? "sparkles" : "bolt.fill")
                                .font(.system(size: 10.5))
                                .frame(width: 14)
                                .foregroundStyle(rule.isAI ? aiPurple : secondaryColor)
                            Text(rule.title)
                                .font(.system(size: 12))
                                .foregroundStyle(labelColor)
                            Spacer(minLength: 12)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .frame(minWidth: 170, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("unifiedDock.ruleMore.\(rule.action.rawValue)")
                }
            }
            .padding(6)
        }
    }

    private var aiBar: some View {
        HStack(spacing: 9) {
            Image(systemName: model.localAIEnabled ? "sparkles" : "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.localAIEnabled ? aiPurple : secondaryColor)
            TextField(model.aiPlaceholder, text: $aiDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(labelColor)
                .focused($aiFocused)
                .onSubmit { submitAI() }
                .onExitCommand { onCloseAI() }
                .onChange(of: aiDraft) { _, newValue in onAIQueryChange(newValue) }
                .accessibilityIdentifier("unifiedDock.aiField")
            Button(action: onCloseAI) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("退出输入条 (Esc)")
            .accessibilityIdentifier("unifiedDock.aiClose")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: FFUnifiedDockMetrics.aiBarHeight)
        // J02：AI 输入条按设计稿 `--glass-ai-bg` 走原生 tint 玻璃（紫 → 蓝 → 底色），
        // 不再手搓 RadialGradient 实底 + 二次描边 —— 那两层叠在玻璃上会把紫光糊成一块死色。
        .glassEffect(.regular.tint(aiPurple.opacity(FFUnifiedDockSurface.aiOrbTintAlpha)).interactive(),
                     in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(aiPurple.opacity(model.localAIEnabled ? 0.44 : 0.10), lineWidth: 0.8)
        )
        .onAppear { aiFocused = true }
    }

    // MARK: - 态 6 · 卡内 ⌘F 原地过滤（Q03）

    /// 主胶囊**原地**变成本目录过滤条：左目录图标 + 输入框 + 命中数 + 「升格」+ ✕。
    ///
    /// 刻意不弹居中浮层、不新开窗口：用户按 ⌘F 时眼睛停在当前列表上，
    /// 输入即过滤（纯内存、零延迟），要更多能力才按 ⇧↵ 升格成独立搜索卡。
    private var filteringRow: some View {
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            HStack(spacing: 9) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                TextField(model.filterPlaceholder, text: $model.filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(labelColor)
                    .focused($filterFocused)
                    // 回车 = 升格（用户打完词想看全部与筛选时，最自然的动作是回车）。
                    .onSubmit { onFilterPromote() }
                    .onExitCommand { onFilterDismiss() }
                    .onChange(of: model.filterText) { _, newValue in onFilterChange(newValue) }
                    .accessibilityIdentifier("unifiedDock.filterField")
                if !model.filterText.isEmpty {
                    Text("\(model.filterMatchCount) 项")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .monospacedDigit()
                        .accessibilityIdentifier("unifiedDock.filterCount")
                }
                Button(action: onFilterPromote) {
                    HStack(spacing: 4) {
                        Text("搜索卡片")
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help("在独立搜索卡片中打开（⇧↵）")
                .accessibilityIdentifier("unifiedDock.filterPromote")
                Button(action: onFilterDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(secondaryColor)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("退出筛选 (Esc)")
                .accessibilityIdentifier("unifiedDock.filterClose")
            }
            .padding(.leading, FFUnifiedDockMetrics.pillLeadingInset)
            .padding(.trailing, 8)
            .frame(height: FFUnifiedDockMetrics.pillHeight)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
            .dockBacking(Capsule(style: .continuous), isDark: isDark)
            .overlay(Capsule(style: .continuous).strokeBorder(accentColor.opacity(0.42), lineWidth: 0.8))
            .dockShadow(isDark: isDark)
            .onAppear { filterFocused = true }
            .dockCanvas()
        }
        .frame(height: FFUnifiedDockMetrics.canvasHeight(for: .filtering))
    }

    private func submitAI() {
        let trimmed = aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAISubmit(trimmed)
    }

    // MARK: - 通用件

    @ViewBuilder
    private func mainPill<Content: View>(tap: (() -> Void)?,
                                         @ViewBuilder content: () -> Content) -> some View {
        let body = content()
            .padding(.leading, FFUnifiedDockMetrics.pillLeadingInset)
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity,
                   minHeight: FFUnifiedDockMetrics.pillHeight,
                   maxHeight: FFUnifiedDockMetrics.pillHeight,
                   alignment: .leading)
            .contentShape(Capsule(style: .continuous))
        Group {
            if let tap {
                Button(action: tap) { body }
                    .buttonStyle(.plain)
                    .help("点击展开文件详细信息")
            } else {
                body
            }
        }
        .frame(minWidth: FFUnifiedDockMetrics.minPillWidth,
               maxWidth: .infinity,
               minHeight: FFUnifiedDockMetrics.pillHeight,
               maxHeight: FFUnifiedDockMetrics.pillHeight)
        // J02：主药丸回归真·Liquid Glass —— 旧实现先铺 0.95 不透明白底再挂玻璃，
        // 玻璃只剩一层「被盖死的模糊」，右侧圆弧还留下双层灰边错位重影。
        // 现在只留原生玻璃（自带折射/高光/边缘光）+ 一道 --glass-outer-ring 暗环。
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        // B06（Plan 08 · M4）：44pt 主药丸是全底坞面积最大的一块，同样需要实体承载投影。
        .dockBacking(Capsule(style: .continuous), isDark: isDark)
        // R00c：正常态不再叠 0.5pt 手绘暗环（会读成一条 2D 灰线），只留原生玻璃 + 双层浮空影。
        // P03-3（2026-12-03）：主药丸同样需要浮空投影 —— 它是底坞里面积最大的一块，
        // 没有投影时整条底坞读作「贴在卡片纸面的一层膜」，而不是浮在纸面之上的控件。
        .dockShadow(isDark: isDark)
        .accessibilityIdentifier("unifiedDock.mainPill")
    }

    @ViewBuilder
    private var directoryGlyph: some View {
        if let image = model.iconImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 26, height: 26)
        } else {
            Image(systemName: FFIconResolver.symbol(for: model.iconName))
                .font(.system(size: 17))
                .foregroundStyle(secondaryColor)
                .frame(width: 26, height: 26)
        }
    }

    /// 多选叠图：最多 3 张错位叠放，右下角计数徽标（>= 2 才出）。
    private var thumbnailStack: some View {
        ZStack(alignment: .bottomTrailing) {
            if model.selectedThumbnails.isEmpty {
                Image(systemName: model.selectedCount > 1 ? "square.on.square"
                      : FFIconResolver.symbol(for: model.iconName))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
                    .background(accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            ForEach(Array(model.selectedThumbnails.prefix(3).enumerated().reversed()), id: \.offset) { index, image in
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .offset(x: CGFloat(index) * 4, y: CGFloat(index) * -2)
            }
            if model.selectedCount > 1 {
                Text("\(model.selectedCount)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Capsule().fill(accentColor))
                    .offset(x: 5, y: 4)
            }
        }
        .frame(width: FFUnifiedDockMetrics.thumbSize, height: FFUnifiedDockMetrics.thumbSize)
    }

    private func orbButton(symbol: String,
                           help: String,
                           tint: Color,
                           size: CGFloat,
                           identifier: String,
                           action tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            orbGlyph(symbol: symbol, tint: tint, size: size)
        }
        .buttonStyle(.plain)
        .orbSurface(isDark: isDark, reduceTransparency: reduceTransparency)
        // S01：圆钮是固定 38/40pt 的实体，绝不能参与主药丸的宽度压缩 ——
        // fixedSize 钉死固有尺寸，layoutPriority 1 让 HStack 先满足圆钮再给主药丸分配余量。
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help(help)
        .accessibilityIdentifier(identifier)
    }

    private func orbGlyph(symbol: String, tint: Color, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.31, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .contentShape(Circle())
    }

    /// AI 圆钮：本地 AI 开 = 紫蓝微光 sparkles；Kill Switch 关闭 = 中性 magnifyingglass。
    /// 右键菜单 = Kill Switch 开关，与旧外挂 40pt 圆钮的右键语义一致。
    ///
    /// M01B（2026-12-02）：正常态**只挂原生 tint 玻璃**，不再铺 RadialGradient 实底、
    /// 不再二次描边、不再叠 `FFAIOrbShadowModifier` —— 那三层都在玻璃之下/之上手绘，
    /// 真机上把紫光糊成一块死色，液态玻璃的折射一点不剩。紫调交给
    /// `.glassEffect(.regular.tint(...))` 自己合成；只有「降低透明度」时才回退实底。
    private func aiOrb(size: CGFloat) -> some View {
        Button(action: onOpenAI) {
            Image(systemName: model.localAIEnabled ? "sparkles" : "magnifyingglass")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(model.localAIEnabled ? aiPurple : secondaryColor)
                .frame(width: size, height: size)
                .modifier(FFAIOrbFallbackSurface(isDark: isDark,
                                                 enabled: model.localAIEnabled,
                                                 size: size,
                                                 reduceTransparency: reduceTransparency))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(FFAIOrbGlassSurface(isDark: isDark,
                                      enabled: model.localAIEnabled,
                                      reduceTransparency: reduceTransparency))
        .fixedSize()
        .layoutPriority(FFUnifiedDockMetrics.orbLayoutPriority)
        .help(model.localAIEnabled
              ? "AI 整理与语义搜索 (⌘K) · 右键切换本地 AI"
              : "本地搜索 (⌘K)")
        .contextMenu {
            Button(model.localAIEnabled ? "关闭本地 AI（仅本地规则）" : "开启本地 AI") {
                onKillSwitch()
            }
        }
        .accessibilityIdentifier("unifiedDock.aiOrb")
    }
}
// MARK: - 宿主（唯一宿主，不短路命中测试）

/// 底坞的统一宿主：真的把 SwiftUI 画进 AppKit 视图树，并**允许事件落到 SwiftUI 控件**。
///
/// 与旧 `FFBottomDockHostingView`（`hitTest` 恒 nil、圆钮只能靠 AppKit 转发命中）的根本区别：
/// 这里返回正常的命中结果，圆钮 / 输入框 / 拖拽手势都是真的可点的。宿主由外壳按当前态的高度
/// 精确摆放（28 / 44 / 245 / 76），因此不会挡住上面的文件列表。
final class FFUnifiedBottomDockHostingView: NSHostingView<AnyView> {
    /// 重建根视图的出口（外壳在出口闭包变化时调用）。
    private let rebuild: () -> AnyView

    init(rebuild: @escaping () -> AnyView) {
        self.rebuild = rebuild
        super.init(rootView: rebuild())
        sizingOptions = []
        safeAreaRegions = []
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // P03-3（2026-12-03）：宿主层绝不能裁切 —— 底坞的浮空投影是画在 SwiftUI
        // 表面之外的（胶囊下方 5pt 处），宿主一旦 masksToBounds 就把阴影切成一条硬边。
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init(rootView: AnyView) { fatalError("请使用 init(rebuild:)") }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFUnifiedBottomDockHostingView 不支持 IB 初始化") }

    /// 出口闭包或强引用对象变化后重建根视图。
    func refreshRoot() { rootView = rebuild() }
}

// MARK: - Plan 09.4 · P0-1 底坞四边透明画布

extension View {
    /// 把四边透明画布**画在 `GlassEffectContainer` 内部**。
    ///
    /// 唯一正确位置：容器是独立 Metal 合成层，严格按自身 bounds 裁切内部所有玻璃折射、
    /// 融合桥与 `.shadow()`。画布挂在容器外面时，容器自己仍只有药丸内容那么大，
    /// radius 20 / y 8 的投影在容器边界就被一刀切平 —— 外层扩再多 buffer 也没用
    /// （这就是底坞「几十轮未根治」的真元凶）。
    ///
    /// 左右 16 = 外壳宿主外扩量（同源常量，杜绝漂移）；上 16 覆盖向上约 12pt 的扩散；
    /// 下 28 完整覆盖 radius 20 / y 8 的 28pt 向下投影。
    func dockCanvas() -> some View {
        self
            .padding(.leading, FFUnifiedDockMetrics.canvasHorizontalInset)
            .padding(.trailing, FFUnifiedDockMetrics.canvasHorizontalInset)
            .padding(.top, FFUnifiedDockMetrics.canvasTopInset)
            .padding(.bottom, FFUnifiedDockMetrics.canvasBottomInset)
    }
}

// MARK: - 圆钮表面（原生液态玻璃；仅在「降低透明度」时回退实底）

extension View {
    /// 圆钮底：**正常态直走 macOS 26 原生 `.glassEffect`**，只有无障碍「降低透明度」
    /// 打开时才回退到高对比实底（68% 底色 + 暗环 + 双层投影）。
    ///
    /// 为什么正常态必须清空手绘层（M01B，2026-12-02）：上一版为了迁就离屏渲染，在
    /// `.glassEffect()` **之下**又铺了一层 68% 实底 + 描边 + 顶高光 + 投影。玻璃是叠加
    /// 在实底**之上**合成的，实底把折射与边缘高光整片盖死，圆钮在真机上读作「一块磨砂白
    /// 片」，与设计稿的液态玻璃质感相差一整档。原生框架本身已经负责玻璃的边缘高光与折射，
    /// 再手绘一遍等于用假高光覆盖真高光。
    ///
    /// 那为什么还留实底分支：玻璃在 `accessibilityReduceTransparency == true` 时按系统
    /// 语义是**空**的，此时圆钮会整个消失（26112902 真机「右上角圆钮缩成裸黑…几乎隐身」）。
    /// 这是系统明确要求「提高对比度」的场景，回退实底既符合无障碍规范，也不会污染正常态。
    /// - Parameters:
    ///   - isDark: 当前外观。
    ///   - reduceTransparency: `@Environment(\.accessibilityReduceTransparency)` 的值。
    @ViewBuilder
    func orbSurface(isDark: Bool, reduceTransparency: Bool) -> some View {
        switch FFUnifiedDockSurface.orbMaterial(reduceTransparency: reduceTransparency) {
        case .solidFallback:
            self.background(Circle().fill(Color(nsColor: FFUnifiedDockSurface.orbBaseColor(isDark: isDark))))
                .overlay(Circle().strokeBorder(Color(nsColor: FFUnifiedDockSurface.orbRingColor(isDark: isDark)),
                                               lineWidth: 0.5))
                .overlay(alignment: .top) {
                    // 设计稿 inset 0 1px 0.5px rgba(255,255,255,0.96)：只在上半圈画一道高光，
                    // 让圆面读作「球顶受光」，而不是均匀平涂的白片。
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(FFUnifiedDockSurface.orbHighlightAlpha(isDark: isDark)),
                                         Color.white.opacity(0)],
                                startPoint: .top, endPoint: .center),
                            lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .orbShadow(isDark: isDark)
        case .nativeGlass:
            // P03-3（2026-12-03）：正常态玻璃 + 一圈 0.5pt 暗环 + 双层外投影。
            // 玻璃负责折射与边缘光，但**不投影**；没有投影的圆钮在纯白卡上
            // 只剩「一圈若有若无的暗环」，看不出凸起。
            // R00c：正常态圆钮只留原生玻璃 + 投影，手绘 0.5pt 暗环降透明回退分支才要。
            self.glassEffect(FFGlassTone.interactive(), in: Circle())
                .orbShadow(isDark: isDark)
        }
    }

    /// AI 圆钮的外投影（设计稿 `--glass-ai-shadow`：紫光 + 环境遮蔽）。
    func orbShadow(isDark: Bool) -> some View {
        modifier(FFOrbShadowModifier(isDark: isDark))
    }

    /// H03：底坞五态统一的**双层**外投影 —— 让坞本体浮在卡片纸面上，
    /// 而不是贴死在底边被裁成一条硬边。
    ///
    /// 为什么必须两层：单层要么太糊（大半径小透明度看着像脏污），要么太硬
    /// （小半径高透明度像描边）。贴近层负责落在纸面上的接触感（r3/y1），
    /// 扩散层负责环境遮蔽（r16/y6）。深色态只留一层，但半径/位移都放大，
    /// 因为深底本来就吃掉细节，再叠两层只会糊成一团灰。
    /// B06：把「高实底 + 0.5pt 轮廓」垫在原生玻璃**之下**，给 `.dockShadow` 一块可投射的实体。
    ///
    /// 顺序不能反：`.glassEffect(...)` 之后接 `.background(...)` 才是「玻璃在实底之上」，
    /// 玻璃的折射与边缘高光仍在最外层；反过来（实底压在玻璃上）会把玻璃整片盖死。
    func dockBacking<S: InsettableShape>(_ shape: S, isDark: Bool) -> some View {
        self.background(
            shape.fill(Color(nsColor: FFUnifiedDockSurface.dockBackingColor(isDark: isDark)))
                .overlay(shape.strokeBorder(
                    Color(nsColor: FFUnifiedDockSurface.dockBackingEdgeColor(isDark: isDark)),
                    lineWidth: 0.5))
        )
    }
    func dockShadow(isDark: Bool) -> some View {
        modifier(FFDockShadowModifier(isDark: isDark))
    }
}

/// 圆钮外投影：按设计稿 `--glass-btn-shadow` 逐层叠加（深 2 层 / 浅 2 层）。
///
/// 为什么用 ViewModifier 而不是在 `orbSurface` 里连写两个 `.shadow`：
/// 三处圆钮调用（overflow / moveTo / orbButton）必须与设计稿的层序完全一致，
/// 一旦哪天有人只改其中一处，圆钮之间的浮起高度就会对不齐。
struct FFOrbShadowModifier: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        var view = AnyView(content)
        for spec in FFUnifiedDockSurface.orbShadowSpecs(isDark: isDark) {
            view = AnyView(view.shadow(color: Color(nsColor: spec.color),
                                       radius: spec.radius,
                                       y: spec.y))
        }
        return view
    }
}

/// M01B：AI 圆钮的**降透明回退底**。
///
/// 只在 `accessibilityReduceTransparency == true` 时铺 RadialGradient 实底 + 紫描边 + 紫光晕；
/// 正常态它是**空的** —— 玻璃负责全部质感，手绘层一律不进正常态合成。
struct FFAIOrbFallbackSurface: ViewModifier {
    let isDark: Bool
    let enabled: Bool
    let size: CGFloat
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            let purple = Color(nsColor: FFDesign.Color.aiAccent)
            let blue = Color(nsColor: FFDesign.Color.srgb(10.0 / 255.0, 132.0 / 255.0, 1.0, alpha: 1))
            let base = Color(nsColor: FFUnifiedDockSurface.baseColor(isDark: isDark))
            content
                .background(
                    Circle().fill(RadialGradient(
                        stops: enabled
                            ? [.init(color: purple.opacity(isDark ? 0.36 : 0.22), location: 0),
                               .init(color: blue.opacity(isDark ? 0.18 : 0.12), location: 0.55),
                               .init(color: base, location: 1)]
                            : [.init(color: base, location: 0),
                               .init(color: base, location: 1)],
                        center: UnitPoint(x: 0.28, y: 0.22),
                        startRadius: 0,
                        endRadius: size * 1.1))
                )
                .overlay(Circle().strokeBorder(purple.opacity(enabled ? 0.38 : 0), lineWidth: 0.5))
                .modifier(FFAIOrbShadowModifier(isDark: isDark))
        } else {
            content
        }
    }
}

/// M01B：AI 圆钮的**原生玻璃层**。
///
/// 正常态只挂 `.glassEffect`（开态带紫 tint），降透明态不挂玻璃、只留描边，
/// 因为降透明态下玻璃按系统语义是空的，挂上去等于什么也没有。
struct FFAIOrbGlassSurface: ViewModifier {
    let isDark: Bool
    let enabled: Bool
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let purple = Color(nsColor: FFDesign.Color.aiAccent)
        if reduceTransparency {
            content.overlay(Circle().strokeBorder(purple.opacity(enabled ? 0.44 : 0.10), lineWidth: 0.8))
        } else if enabled {
            // P03-3（2026-12-03）：正常态（含开态紫 tint）在玻璃之后补 AI 紫光投影。
            // 紫光不是装饰：AI 圆钮与普通圆钮同尺寸，只有这层带蓝紫的散射光
            // 才能在纯白卡上把「这是 AI 入口」与「这是普通动作钮」区分开。
            content.glassEffect(.regular.tint(purple.opacity(FFUnifiedDockSurface.aiOrbTintAlpha)).interactive(),
                                in: Circle())
                .modifier(FFAIOrbShadowModifier(isDark: isDark))
        } else {
            content.glassEffect(FFGlassTone.interactive(), in: Circle())
                .modifier(FFAIOrbShadowModifier(isDark: isDark))
        }
    }
}

/// AI 圆钮外投影：设计稿 `--glass-ai-shadow`（紫光 + 环境遮蔽）。
struct FFAIOrbShadowModifier: ViewModifier {
    let isDark: Bool

    func body(content: Content) -> some View {
        var view = AnyView(content)
        for spec in FFUnifiedDockSurface.aiOrbShadowSpecs(isDark: isDark) {
            view = AnyView(view.shadow(color: Color(nsColor: spec.color),
                                       radius: spec.radius,
                                       y: spec.y))
        }
        return view
    }
}

/// H03：把双层阴影封成 ViewModifier，避免五处调用各自写两份 shadow。
struct FFDockShadowModifier: ViewModifier {
    let isDark: Bool

    /// P03-3（2026-12-03）：浅色投影用**带蓝调的中性色**（15,23,42）而不是纯黑 ——
    /// 纯黑投在 #FFFFFF 纸面上偏灰脏，而同一张卡上 N02 的卡片投影用的就是 (15,23,42)。
    ///
    /// T00f（Plan 07）· 浅色升级为**三层渐进柔影**（对齐 Gemini 对话框的空气感）。
    ///
    /// 旧口径只有两层（0.08/r3 + 0.13/r14）：接触影够，但缺大半径弥散层，
    /// 于是 44pt 主药丸在纯白卡面上仍然「贴纸感」偏重 —— 玻璃边缘的高光只有 1pt，
    /// 没有 30pt 级的大半径氛围影托住，亮度断层全压在那一圈像素上。
    /// 三层分工：① 近地接触影咬住纸面；② 中距主力悬浮影给出「离地 6pt」；
    /// ③ 大半径弥散影负责环境遮蔽与「浮在空气里」的体积感。
    /// 深色保持双层（深底上第三层会糊成一片黑雾，反而压掉玻璃的透光）。
    @ViewBuilder
    func body(content: Content) -> some View {
        if isDark {
            // M1（Plan 09.1）：深色同理收敛（24/10 → 18/8），20pt 缓冲内完整衰减。
            let ink = Color.black
            content
                .shadow(color: ink.opacity(0.46), radius: 18, y: 8)
                .shadow(color: ink.opacity(0.24), radius: 5, y: 2)
        } else {
            // M1（Plan 09.1）：三层柔影的**最外半径收敛到 20pt**。
            // 缓冲从 12pt 扩到 20pt 后，若最外层仍是 radius 32 / y 12，
            // 20pt 处仍有约 0.04 的可见不透明度，会被宿主底边切出一条淡直线。
            // 现在 20pt 处衰减到 0.006 以下（肉眼为零），同时把中层 alpha 0.16→0.17
            // 补回「浮起 6pt」的体积感 —— 层次仍严格 radius/y 递减。
            let ink = Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0)
            content
                .shadow(color: ink.opacity(0.10), radius: 5, y: 2)
                .shadow(color: ink.opacity(0.17), radius: 12, y: 5)
                .shadow(color: ink.opacity(0.10), radius: 20, y: 8)
        }
    }
}
