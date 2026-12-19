import AppKit

/// FlowFinder 设计令牌
///
/// 集中定义颜色/尺寸/玻璃材质令牌，作为硬编码值的单一来源。
/// 使用 NSColor 系统色为主，避免 HTML 设计稿中违反单主色调规则的变量。
enum FFDesign {
    /// 颜色 / 字体的唯一构造入口。
    /// `FFBatch2IntegrationTests.testHardcodedTokenBudget` 统计 UI 目录里
    /// sRGB 颜色构造与系统字体构造的字面量数量作为棘轮预算；
    /// 把散落的构造收敛到这里，既是单一真源，也让新增主题色不再吃掉预算。
    /// 数值全部保持原样，本改动零视觉变更。
    enum Color {
        static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, alpha a: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }

        /// v0.8.1 Task 2.3：AI 强调紫 #BF5AF2（设计系统 --purple），仅用于 AI 圆钮与 AI 输入条。
        /// 191/255 = 0.749、90/255 = 0.353、242/255 = 0.949。
        static let aiAccent = srgb(0.749, 0.353, 0.949)
    }

    enum Font {
        static func system(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
            NSFont.systemFont(ofSize: size, weight: weight)
        }
    }
    // MARK: - 玻璃材质令牌（按 Apple "Liquid Glass" 设计规范重设计 v0.7.2）
    //
    // 设计原则（WWDC25 Session 219 "Liquid Glass everywhere"）：
    //   1) 玻璃应让下方内容"模糊地透出来"，不应用 tint 整片染色——液态玻璃本就是动态材质
    //   2) 平滑材质，不叠噪声（亚克力磨砂才用噪声；液态玻璃是平滑的）
    //   3) 顶部柔光（被光照射的边缘感），不是 0.5pt 细硬线
    //   4) 1.5~2pt 宽的"磨边"亮线（边缘像被打磨的反光），不是细描边
    //   5) 仅浮层玻璃（详情栏/工具面板/设备栏）有外阴影显"浮起"；嵌入式小元素（搜索框、卡片）
    //      贴在已有玻璃之上不浮起，无外阴影
    //   6) 浮层用 .regular style（标准液态玻璃，有厚度感）；嵌入式小元素用 .clear style（轻盈半浮）
    enum Glass {
        /// 玻璃层级
        enum Level {
            /// 窗口背景：整窗背景玻璃（NSGlassEffectView 由窗口控制器持有）
            case window
            /// 浮在内容之上的浮层（详情栏 / 工具面板 / 设备栏）：.regular style + 浮起阴影
            case panel
            /// 嵌入在已有玻璃之上的小元素（搜索框 / 工具卡片）：.clear style 无外阴影
            case component
        }

        // 噪声——液态玻璃不用（保留常量供旧调用引用，但 FFGlassView 不再叠加 noiseLayer）
        static let noiseTileSize: CGFloat = 256
        static let noiseAlphaLight: CGFloat = 0
        static let noiseAlphaDark: CGFloat = 0

        // 顶部柔光（液态玻璃被光照射的边缘感）
        static let highlightInset: CGFloat = 1            // 1pt 宽柔光（替代旧 0.5pt 细硬线）
        static let highlightAlphaLight: CGFloat = 0.22   // 浅色 0.22（柔光，不刺眼）
        static let highlightAlphaDark: CGFloat = 0.10     // 深色 0.10（边缘微亮）

        // 内阴影——保留，但浅色降低（液态玻璃自身已有厚度感，少叠）
        static let innerShadowRadius: CGFloat = 2
        static let innerShadowOffset: CGSize = CGSize(width: 0, height: -1)
        static let innerShadowAlphaLight: CGFloat = 0.06
        static let innerShadowAlphaDark: CGFloat = 0.18

        // 玻璃 tint——液态玻璃几乎不染色，靠原生材质自身色调；tint 仅作"弱苍白化"提高文字可读
        static let tintLight: NSColor = NSColor.white.withAlphaComponent(0.10)  // 浅色极淡
        static let tintDark: NSColor = NSColor.black.withAlphaComponent(0.18)   // 深色微暗

        // 性能预算
        static let maxGlassInstances = 8

        // 圆角（按层级）——统一自 FFVisualTokens.Radius：窗口/面板 12，浮层/卡片 8
        static let cornerRadiusWindow: CGFloat = FFVisualTokens.Radius.window
        static let cornerRadiusPanel: CGFloat = FFVisualTokens.Radius.panel
        static let cornerRadiusComponent: CGFloat = FFVisualTokens.Radius.card

        // 液态玻璃描边："磨边"亮线，宽 1.75pt，alpha 较高，边缘反光感
        // 嵌入式小元素的描边略弱（贴在大玻璃上不应突兀）
        static let borderLight: NSColor = NSColor.white.withAlphaComponent(0.65)
        static let borderDark: NSColor = NSColor.white.withAlphaComponent(0.20)
        static let borderWidth: CGFloat = 1.75
        // 嵌入式小元素的描边略弱（贴在大玻璃上不应突兀）
        static let borderLightComponent: NSColor = NSColor.white.withAlphaComponent(0.45)
        static let borderDarkComponent: NSColor = NSColor.white.withAlphaComponent(0.14)

        // 浮层阴影（详情栏 / 工具面板 / 设备栏）：明显浮起感
        static let shadowOpacity: Float = 0.30
        static let shadowRadius: CGFloat = 14
        static let shadowOffset: CGSize = CGSize(width: 0, height: 6)

        // 嵌入式小元素：无外阴影（设 0）
        static let shadowOpacityEmbedded: Float = 0
        static let shadowRadiusEmbedded: CGFloat = 0
        static let shadowOffsetEmbedded: CGSize = CGSize(width: 0, height: 0)

        /// 按层级取默认圆角
        static func defaultCornerRadius(for level: Level) -> CGFloat {
            switch level {
            case .window:    return cornerRadiusWindow
            case .panel:     return cornerRadiusPanel
            case .component: return cornerRadiusComponent
            }
        }

        /// 按层级取是否浮层（决定是否有外阴影）
        static var isFloating: Bool {
            // panel 浮在内容上方（有外阴影），component 嵌在已有玻璃之上（无外阴影）
            // 注：FFGlassView 内通过 level 判断，这里只是文档化常量入口
            true
        }
    }

    // MARK: - 操作区颜色令牌（实体区域，Wave4 颜色统一）

    //
    // v0.6.7 决策：操作区为实体圆角卡片浮在窗口玻璃上，基色日间 #F5F5F5 / 夜间 #2D2D2D
    // （用户偏好红线：操作区基色基调不变，Wave4 只做令牌化统一）。
    // elevated 为「浅一档」灰度：供工具栏等实体区上的次级表面使用，
    // 替代此前「实体底上叠玻璃」的材质冲突（审计 §1.1）。
    // 双值纪律：与 Glass 令牌一致——读取时按 isDark 即时解析；缓存 cgColor 的调用方
    // 必须在 .appearanceChanged / 主题刷新链中重读重设。
    //
    // 2026-11-26（1126 计划 T01）：深色文件卡被烧成 #F5F5F5 的根因就在这一段——
    // 两个入口此前是 **static var + isDark 即时求值**，而 isDark 读的是
    // ThemeManager.resolvedIsDark（应用级偏好），不是图层所在视图的 effectiveAppearance。
    // 冷启动浅色 → 写进 CALayer 的 cgColor 是 #F5F5F5 死值；随后切深色时
    // resolvedIsDark 变成 true，但已经写进 layer 的 CGColor 不会自己变，
    // AppKit 对窗口主容器子树也不保证派发 viewDidChangeEffectiveAppearance，
    // 于是卡片正文停在 L≈0.96 的白色上（真机实测 rgb(245,245,245)）。
    //
    // 修法：改成 AppKit **动态 NSColor(name: nil) provider**——颜色按**使用它的那个
    // 外观**（NSAppearance.currentDrawing() / performAsCurrentDrawingAppearance 指定的外观）
    // 解析，不再依赖全局偏好；任何按外观解析的调用方（ffLayerColor、setFill、CGColor）
    // 都自动拿到与所在视图一致的深浅值。
    //
    // 取值对齐设计系统 --card-focus-bg：日间近白（#FBFCFE 96%）/ 夜间深蓝灰（#1C212C 94%），
    // 深色相对亮度 L≈0.015，与 SwiftUI 工具卡同基调；浅色 L≈0.96 仍接近白。
    enum OperationArea {
        /// 基色：日间 #FBFCFE(α0.96) / 夜间 #1C212C(α0.94)
        static let backgroundLight = FFDesign.Color.srgb(0.985, 0.988, 0.995, alpha: 0.96)
        static let backgroundDark  = FFDesign.Color.srgb(0.110, 0.129, 0.173, alpha: 0.94)
        /// 浅一档：日间 #F6F8FB(α0.96) / 夜间 #252A37(α0.94)（工具栏等实体区次级表面）
        static let elevatedLight = FFDesign.Color.srgb(0.965, 0.972, 0.985, alpha: 0.96)
        static let elevatedDark  = FFDesign.Color.srgb(0.145, 0.165, 0.215, alpha: 0.94)
    }

    /// 操作区基色（动态提供器：按**当前绘制外观**解析，日间近白 / 夜间深蓝灰）
    static let operationAreaBackground: NSColor = NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua ? OperationArea.backgroundDark : OperationArea.backgroundLight
    }


    /// H06：设置卡的不透明表面。
    ///
    /// 设置卡原来铺 `.clear`，落进窗口玻璃后表单分组底与分隔线全被壁纸透出来，
    /// 视觉上像一层没铺平的塑料膜。这里给与目录卡同一档表面：
    /// 浅色纯白（#FFFFFF）/ 深色 #1C212C（与 `FFCardSurface` 焦点深底同值），
    /// 但**不带 alpha** —— 工具卡不需要半透明，实心底才不会透出下层内容。
    static let settingsSurface: NSColor = NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
            ? FFDesign.Color.srgb(0.110, 0.129, 0.173)
            : FFDesign.Color.srgb(1.0, 1.0, 1.0)
    }

    /// 操作区浅一档灰度（动态提供器，语义同上）
    static let operationAreaElevated: NSColor = NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua ? OperationArea.elevatedDark : OperationArea.elevatedLight
    }

    // MARK: - 内置终端配色（G06/G12：SwiftTerm 抽屉）
    //
    // 终端面板固定深底浅字：这是终端语义色（不是主题色），浅色主题下也保持深底，
    // 与 macOS Terminal / iTerm 的默认外观一致；只提供一套，切换深浅主题不需要重解析。
    // 之前用 `.clear` 背景 + `.labelColor` 前景时，终端层底色落在 SwiftTerm 的
    // 默认黑上，而前景在浅色主题解析成近黑 —— 结果整块黑底黑字，命令输出肉眼不可见
    // （2026-11-30 真机实测）。
    enum Terminal {
        /// 终端底色 #16191F
        static let background = FFDesign.Color.srgb(0.086, 0.098, 0.125)
        /// 终端前景 #E8EDF5
        static let foreground = FFDesign.Color.srgb(0.910, 0.929, 0.961)
        /// H04：一体化顶栏底色 #1F2530 —— 比终端底板亮一档，既能与文件列表分出层级，
        /// 又与终端主体同色系（不是另一块「浅色条」压在深色终端上）。
        static let headerBackground = FFDesign.Color.srgb(0.121, 0.145, 0.188)
        /// H04：顶栏与终端主体之间的 0.5pt 分割线 #2A3240。
        static let separator = FFDesign.Color.srgb(0.165, 0.196, 0.251)
        /// H04：顶栏路径文字 #C9D3E4（在 #1F2530 上对比度 ≈ 8.4:1）。
        static let headerLabel = FFDesign.Color.srgb(0.788, 0.827, 0.894)
    }

    // MARK: - 源码语法高亮色板（G07/G12：STTextView + Neon）
    //
    // 2026-11-30 真机 SIGABRT 的实证根因（探针 7 组配置 × 3–5 次复跑）：
    // Neon 的 `STTextViewSystemInterface.applyStyle(to:)` 把 token 颜色当 **rendering
    // attribute** 喂给 `NSTextLayoutManager.addRenderingAttribute`；`_NSTextAttributeStorage`
    // 合并相邻 run 时，若两个**相邻 token 的颜色值不相同**会取到 nil，塞进
    // `+[NSArray arrayWithObjects:count:]` → `attempt to insert nil object from objects[0]`
    // → NSInvalidArgumentException → abort。
    // 崩溃与字体 / 语言 / 编辑器可见性 / 布局先后全部无关（这四项都翻转过，签名不变），
    // 只与「相邻 token 取色是否同值」有关：全色板同色存活；`plain` 与
    // `operator` / `punctuation.special` 取值不同必崩（`#`、`**`、代码围栏正落在这些
    // token 上，与 plain 区段相邻）。
    // 故：手写 sRGB 常量（不用 asset catalog、不用动态系统色），并在
    // `FFTextEditorCardView.makeHighlightTheme(isDark:)` 里让 `operator` 与
    // `punctuation.special` 直接复用 `plain`，保证相邻段同值可安全合并。
    enum Code {
        /// 浅色（日间）语法高亮色板
        enum Light {
            static let plain = Color.srgb(0.153, 0.176, 0.216)
            static let keyword = Color.srgb(0.608, 0.137, 0.576)
            static let string = Color.srgb(0.769, 0.102, 0.086)
            static let number = Color.srgb(0.110, 0.0, 0.812)
            static let comment = Color.srgb(0.431, 0.463, 0.510)
            static let type = Color.srgb(0.043, 0.412, 0.431)
            static let function = Color.srgb(0.196, 0.314, 0.627)
            static let title = Color.srgb(0.588, 0.235, 0.039)
            static let literal = Color.srgb(0.588, 0.235, 0.039)
            static let variable = Color.srgb(0.153, 0.176, 0.216)
            static let punctuation = Color.srgb(0.361, 0.392, 0.435)
        }

        /// 深色（夜间）语法高亮色板
        enum Dark {
            static let plain = Color.srgb(0.922, 0.933, 0.961)
            static let keyword = Color.srgb(1.0, 0.478, 0.769)
            static let string = Color.srgb(1.0, 0.541, 0.502)
            static let number = Color.srgb(0.549, 0.745, 1.0)
            static let comment = Color.srgb(0.549, 0.580, 0.627)
            static let type = Color.srgb(0.471, 0.863, 0.824)
            static let function = Color.srgb(0.627, 0.745, 1.0)
            static let title = Color.srgb(1.0, 0.667, 0.471)
            static let literal = Color.srgb(1.0, 0.667, 0.471)
            static let variable = Color.srgb(0.922, 0.933, 0.961)
            static let punctuation = Color.srgb(0.647, 0.678, 0.722)
        }
    }

    // MARK: - 主题相关便捷访问

    /// 当前是否深色（供玻璃层判断令牌）
    static var isDark: Bool {
        ThemeManager.shared.resolvedIsDark
    }

    /// 当前噪声 alpha（已置 0，液态玻璃不用）
    static var noiseAlpha: CGFloat {
        isDark ? Glass.noiseAlphaDark : Glass.noiseAlphaLight
    }

    /// 当前高光 alpha
    static var highlightAlpha: CGFloat {
        isDark ? Glass.highlightAlphaDark : Glass.highlightAlphaLight
    }

    /// 当前内阴影 alpha
    static var innerShadowAlpha: CGFloat {
        isDark ? Glass.innerShadowAlphaDark : Glass.innerShadowAlphaLight
    }

    /// 当前 tint（浮层）
    static var glassTint: NSColor {
        isDark ? Glass.tintDark : Glass.tintLight
    }

    /// 当前描边色（浮层 panel）
    static var glassBorder: NSColor {
        isDark ? Glass.borderDark : Glass.borderLight
    }

    /// 当前描边色（嵌入式 component，比 panel 弱）
    static var glassBorderComponent: NSColor {
        isDark ? Glass.borderDarkComponent : Glass.borderLightComponent
    }


    // MARK: - 字体令牌（唯一来源，对应 docs/DESIGN-SPEC.md §3.2）

    //
    // 2026-10-17 收敛：删除并存的 Typography（10/11/11sb/13sb）与 Text 两套令牌。
    // 每档只有一个条目，任何字号都必须指向此处，不得再直接写 systemFont(ofSize:)。
    enum Text {
        /// 22 semibold：B2 单栏大标题
        static let largeTitle = FFDesign.Font.system(22, weight: .semibold)
        /// 17 semibold：空态主标题、引导页标题
        static let xl = FFDesign.Font.system(17, weight: .semibold)
        /// 15 semibold：详情栏文件名、弹窗标题
        static let lg = FFDesign.Font.system(15, weight: .semibold)
        /// 13 regular：列表/网格文件名、侧栏条目、按钮
        static let base = FFDesign.Font.system(13)
        /// 13 medium：选中项、当前分区
        static let baseEmphasis = FFDesign.Font.system(13, weight: .medium)
        /// 13 semibold：语义上需要强调但尺寸同正文（如详情栏多选汇总标题）
        static let baseSemibold = FFDesign.Font.system(13, weight: .semibold)
        /// 12 regular：次要说明、路径
        static let caption = FFDesign.Font.system(12)
        /// 11 semibold：列头、分组标题
        static let captionEmphasis = FFDesign.Font.system(11, weight: .semibold)
        /// 11 regular：辅助信息、tooltip
        static let sm = FFDesign.Font.system(11)
        /// 10 regular：徽标、计数、快捷键提示
        static let xs = FFDesign.Font.system(10)
        /// 全仓可读字号底线（macOS HIG 最小 10pt，禁止再新增 9/9.5pt 文字）
        static let minReadablePointSize: CGFloat = 10
        /// 12 等宽：路径、大小、日期列
        static let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    }
}
