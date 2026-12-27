import SwiftUI
import AppKit

/// R01（2026-12-03，Plan 05）· 卡片液态玻璃组件库。
///
/// 为什么要有这一层：`FFSettingsCardSwiftUIView` / `FFPluginCenterSwiftUIView` /
/// `FFSearchCardSwiftUIView` / `FFDedupCardSwiftUIView` / `FFFolderSyncSwiftUIView`
/// 各自手写了灰框、`Divider()`、`.pickerStyle(.segmented)` 与 `.bezelStyle = .rounded`，
/// 结果是同一套「卡片内分组」在不同卡里长得不一样。这里给出 6 个唯一出口，
/// 全部走白名单原生液态玻璃，**且绝不嵌套双层 `.glassEffect`**（Apple HIG：玻璃叠玻璃会糊）。
///
/// 材质分工（不可混）：
/// · 卡片本体壳 = `NSVisualEffectView` 微冷磨砂（见 `FFWorkspaceCardView.cardFrostedBackdrop`）；
/// · 卡头胶囊 / 卡内悬浮底坞 / 工具胶囊 = 真 `.glassEffect`（本文件）；
/// · 卡内分组子卡 = 半透材质底 + 0.5pt 顶部柔光（**不挂 glassEffect**）。
enum FFCardGlassKit {
    /// 卡内子卡圆角（与卡片 14pt 同心、向内收一档）。
    static let subcardRadius: CGFloat = 12
    /// 子卡内边距。
    static let subcardPadding: CGFloat = 10
    /// 卡头连体胶囊高度（含 4pt 上下呼吸）。
    static let capsuleGroupHeight: CGFloat = 28
    /// 卡内搜索/直达胶囊高度。
    static let searchCapsuleHeight: CGFloat = 42
    /// Wave 1：`bottomDockHeight` / `bottomDockBuffer` 随 `FFCardGlassBottomDock`
    /// 一起物理删除。卡内不再有任何底坞几何 —— 底坞高度真源只有
    /// `FFUnifiedDockMetrics`（44 / 76 / 245），透明缓冲只有 `FFDockCanvasBuffer`（16）。
}

// MARK: - 1 · 卡内分组子卡

/// 卡内分组容器：圆角 12pt 连续曲率 + 极淡材质底 + 顶部 0.5pt 柔光边。
///
/// **不挂 `.glassEffect`**：它坐在卡片磨砂壳内部，再叠玻璃就是玻璃叠玻璃。
/// `isMuted` 给插件停用态用（整块降透明 + 去高光），不改变布局。
struct FFCardGlassSubcard<Content: View>: View {
    var isMuted: Bool = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    init(isMuted: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.isMuted = isMuted
        self.content = content
    }

    private var isDark: Bool { colorScheme == .dark }

    /// B09（Plan 08 · M4）：子卡底不再是「primary 半透明」那一档死灰。
    /// 浅色里 `primary@0.045` 叠在白卡上读作一块脏灰纸（真机 a8798f4a 铁证），
    /// 现在浅色给清亮微浮白 + 极细描边 + 一层轻投影，深色仍走 white@0.06 的提亮。
    private var fill: Color {
        if isDark { return Color.white.opacity(isMuted ? 0.03 : 0.06) }
        return Color.white.opacity(isMuted ? 0.45 : 0.86)
    }

    private var borderColor: Color {
        if isDark { return Color.white.opacity(isMuted ? 0.06 : 0.12) }
        // 走统一色彩真源（`FFDesign.Color.srgb`），不再就地写裸 NSColor 字面量。
        return Color(nsColor: FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.09))
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
    }

    var body: some View {
        content()
            .padding(FFCardGlassKit.subcardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.5))
            // Plan 10B-Fix · T2：子卡属于 L1 静态面板，投影收口到统一海拔
            // （旧值 `black@0.04 / r6 / y4` 是纯黑硬编码，与全仓冷蓝灰色温不一致）。
            .ffElevationShadow(.panel, isDark: isDark)
            .opacity(isMuted ? 0.62 : 1.0)
    }
}

// MARK: - 2 · 卡头连体玻璃胶囊

/// 卡头右侧的连体玻璃胶囊（`[ >_ | 分组 | 视图 | … ]` 收进这一枚）。
///
/// 内层按钮不带自己的玻璃（由外层胶囊统一提供材质），否则相邻玻璃会各画一层边缘，
/// 真机上读作「三枚贴在一起的圆片」而不是 Finder 那种一体胶囊。
struct FFCardGlassCapsuleGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) { content() }
                .frame(height: FFCardGlassKit.capsuleGroupHeight)
                .padding(.horizontal, 3)
                .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        }
    }
}

// MARK: - 3 · 卡头圆形玻璃钮

/// 卡头关闭钮 / 快捷圆钮（26×26pt）。`tooltip` 强制必填 —— static-scan 第 10 项
/// 要求每个纯图标按钮都有 `.help`，把参数做成必填就不可能在调用点漏掉。
struct FFCardGlassCircleButton: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let systemName: String
    let tooltip: String
    var size: CGFloat = 26
    var isActive: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(isActive ? Color(nsColor: accentStore.color) : Color.primary)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
        .glassEffect(FFGlassTone.interactive(), in: .circle)
        .help(tooltip)
    }
}

// MARK: - 4 · 液态玻璃分段胶囊

/// 替代老式 `.pickerStyle(.segmented)`（AppKit 灰底分段控件在玻璃卡里读作一块硬塑料）。
/// 选中段用强调色胶囊，外框是原生液态玻璃胶囊。
struct FFCardGlassSegmentedControl<Item: Hashable>: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item

    var body: some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let selected = item == selection
                    Button {
                        selection = item
                    } label: {
                        Text(title(item))
                            .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .lineLimit(1)
                            // 本轮真机自审修复：7 寸卡宽下 4 段胶囊被 HStack 挤压，
                            // 「进行中」只剩「进...」——分段标题被截断属可见缺陷。
                            // 标题是固定短词，必须按固有宽度排版，压缩只能发生在
                            // 允许取舍的外层（由调用方决定不再塞更多段）。
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? Color(nsColor: accentStore.color)
                                                    : Color.clear)
                            )
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(title(item))
                }
            }
            .padding(2)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        }
    }
}

// MARK: - 5 · 统一搜索 / 直达胶囊

/// 文字焦点与提交逻辑由调用者绑定，工具页与总览共用输入行。
struct FFSearchInputRow<Field: View, Accessory: View>: View {
    let systemName: String
    @ViewBuilder var field: () -> Field
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            field()
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
            // 徽标组优先保住自身完整宽度（内部文字均为 .fixedSize()），被压缩时只压输入框。
            accessory()
                .layoutPriority(1)
        }
    }
}

/// 卡内搜索或路径直达胶囊（高 38–42pt），右侧可内嵌模式徽标或范围下拉。
struct FFCardGlassSearchCapsule<Accessory: View>: View {
    let placeholder: String
    @Binding var text: String
    var systemName: String = "magnifyingglass"
    /// 真实 TextField 的 AX 标识符（Q02/Q03 起的测试钩子仍按它取字段，必须能挂在字段本身）。
    var fieldIdentifier: String? = nil
    var onSubmit: () -> Void = {}
    @ViewBuilder var accessory: () -> Accessory

    init(placeholder: String,
         text: Binding<String>,
         systemName: String = "magnifyingglass",
         fieldIdentifier: String? = nil,
         onSubmit: @escaping () -> Void = {},
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.placeholder = placeholder
        self._text = text
        self.systemName = systemName
        self.fieldIdentifier = fieldIdentifier
        self.onSubmit = onSubmit
        self.accessory = accessory
    }

    var body: some View {
        FFSearchInputRow(systemName: systemName) {
            TextField(placeholder, text: $text)
                .onSubmit(onSubmit)
                .modifier(FFOptionalAccessibilityIdentifier(identifier: fieldIdentifier))
        } accessory: {
            accessory()
        }
        .padding(.horizontal, 14)
        .frame(height: FFCardGlassKit.searchCapsuleHeight)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
    }
}

/// 可选 AX 标识符（`accessibilityIdentifier` 不能传 nil，用 modifier 兜住条件）。
private struct FFOptionalAccessibilityIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

// MARK: - 6 · 卡内悬浮底坞（Wave 1 已物理删除）

/// **`FFCardGlassBottomDock` 已按 Wave 1 执行单物理删除，禁止以任何形式复活。**
///
/// 删除理由（不是「换成更好的实现」，而是**结构上不该存在**）：
///   ① 全仓底坞从此只有一层 —— 窗口级 `FFWindowDockOverlayHost`。卡片内部再画一条
///      就是第二套位置/圆角/玻璃/命中区，两条必然漂移（SSOT 第 2 节逐卡点名的旧债）；
///   ② 卡内底坞活在卡片圆角裁切层内，玻璃弥散环与投影必被切成硬直线，
///      只能靠负边距外扩这类黑客续命；
///   ③ 「0 勾选时灰着占底」这种形态在窗口级底坞里由 `FFDockPayload.shouldReveal`
///      直接归零，根本不需要一条占位栏。
///
/// 搜索卡的 `.overlay(alignment: .bottom)` 检视底坞、查重卡与同步卡的常驻底栏，
/// 三处调用点已同步删除，改上报 `FFDockPayload`。
// MARK: - Plan 10B-Fix · T2 · SwiftUI 侧的唯一海拔投影出口

extension View {
    /// 把视图的投影统一挂到全仓 **4 级海拔阶梯** 上（`FFCardOptics.Elevation`）。
    ///
    /// 为什么必须收口：本轮之前全仓有 6 套互相冲突的手写阴影（侧栏 0.46 / 下拉 0.18 /
    /// 终端 0.30 / 底坞 0.42 / 卡片 0.62 / 圆钮 0.40），色温一半是纯黑、半径从 6 到 22 乱跳。
    /// 结果是同一屏里卡片、底坞、下拉的「光源方向」与「影子软硬」各不相同，读起来像
    /// 三套不同年代的界面拼在一起。
    ///
    /// 现在只有这一条路径：色温取 `inkColor(isDark:)`（浅色冷蓝灰、深色纯黑），
    /// 半径与向下偏移取 `Elevation` 的 Contact + Ambient 两层，**永远向下投**
    /// （SwiftUI `y > 0`，AppKit 侧对应 `offset.height < 0`）。
    func ffElevationShadow(_ elevation: FFCardOptics.Elevation, isDark: Bool) -> some View {
        let specs = FFCardOptics.swiftUIShadows(elevation, isDark: isDark)
        var view = AnyView(self)
        for spec in specs {
            view = AnyView(view.shadow(color: Color(nsColor: spec.color).opacity(spec.opacity),
                                       radius: spec.radius,
                                       x: 0,
                                       y: spec.y))
        }
        return view
    }
}
