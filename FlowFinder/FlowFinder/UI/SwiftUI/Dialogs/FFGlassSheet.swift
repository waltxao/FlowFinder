import SwiftUI
import AppKit

/// Wave 4A · W4A-1.1：**L2 复杂工作表壳**（`20pt` 连续圆角），供 Wave 4B 直接复用。
///
/// 结构固定三段：`48pt` 玻璃顶栏（图标 + 15pt 标题 + 26pt 圆形关闭钮）
/// → 可滚动 Body → `56pt` Footer。
///
/// 为什么顶栏与页脚**定高**：Body 是唯一可滚动区。
/// 三段都弹性的话，内容一多顶栏就会跟着被压缩，关闭钮被挤到看不见的地方 ——
/// 那是模态窗最典型的「关不掉」体验。
struct FFGlassSheet<Body: View, Footer: View>: View {

    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let iconSymbol: String
    var onClose: (() -> Void)?
    @ViewBuilder let bodyContent: () -> Body
    @ViewBuilder let footerContent: () -> Footer

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            // **W5-0.6**：`ViewThatFits(in: .vertical)` —— 短内容贴合实际高度，超限才滚动。
            //
            // 旧实现 `ScrollView { ... }.frame(minHeight: 80, maxHeight: 420)` 在 SwiftUI 里
            // 会**贪婪占满** 420pt：只有两行规则的表单，下方空出近 300pt 白板（实拍图可见）。
            // `ViewThatFits` 先试「不滚动直接放」，放得下就用它（高度即内容高度）；
            // 放不下再退回滚动容器，并把上限锁在 420。
            ViewThatFits(in: .vertical) {
                bodyContent()
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ScrollView {
                    bodyContent()
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 420)
            }
            .frame(minHeight: 80)
            Divider().opacity(0.35)
            HStack(spacing: FFGlassDialogMetrics.buttonSpacing) {
                Spacer(minLength: 0)
                footerContent()
            }
            .padding(.horizontal, 20)
            .frame(height: FFGlassDialogMetrics.sheetFooterHeight)
        }
        .frame(width: FFGlassDialogMetrics.modalStandardWidth)
        .ffAccentAmbientWash(cornerRadius: FFGlassDialogMetrics.modalCornerRadius)
        .background(FFUnifiedFloatingSurface(cornerRadius: FFGlassDialogMetrics.modalCornerRadius))
        .ffAccentAmbientRimAndGlow(cornerRadius: FFGlassDialogMetrics.modalCornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.modalCornerRadius,
                             style: .continuous)
                .strokeBorder(FFGlassDialogMetrics.topRim(isDark: isDark),
                              lineWidth: FFGlassDialogMetrics.topRimWidth)
        )
        .ffElevationShadow(.floating, isDark: isDark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: iconSymbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: accentStore.color))
            Text(title)
                .font(.system(size: FFGlassDialogMetrics.titleFontSize,
                              weight: FFGlassDialogMetrics.titleWeight))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: FFGlassDialogMetrics.sheetCloseButtonSide,
                               height: FFGlassDialogMetrics.sheetCloseButtonSide)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
        }
        .padding(.horizontal, 20)
        .frame(height: FFGlassDialogMetrics.sheetHeaderHeight)
    }
}

/// 统一强调色环境面光（极轻单层微染，淡化版）。
///
/// 挂在 `.glassEffect(...)` 之前，确保面光位于文字下方、玻璃/背衬上方：
/// 浅色模式顶部 3.5% → 中段 1.2% → 底部 0%；深色模式 5.0% → 1.8% → 0%。
struct FFAccentAmbientWashModifier: ViewModifier {
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let topAlpha: Double = FFDesignTokens.Light.ambient.alpha(isDark)
        let midAlpha: Double = topAlpha * 0.35
        let botAlpha: Double = 0.0

        content
            .background(
                RadialGradient(
                    stops: [
                        .init(color: accent.opacity(topAlpha), location: 0.0),
                        .init(color: accent.opacity(midAlpha), location: 0.48),
                        .init(color: accent.opacity(botAlpha), location: 1.0),
                    ],
                    center: UnitPoint(x: 0.22, y: 0.0),
                    startRadius: 4,
                    endRadius: 320
                )
                .clipShape(shape)
                .allowsHitTesting(false)
            )
    }
}

/// 统一强调色外轮廓细边 + 极轻环境底晕（挂在底板之后）。
struct FFAccentAmbientRimAndGlowModifier: ViewModifier {
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let rimTopAlpha: Double = isDark ? 0.17 : 0.13
        let rimBotAlpha: Double = isDark ? 0.06 : 0.05
        let glowAlpha: Double = FFDesignTokens.Light.header.alpha(isDark)

        content
            .overlay(
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [accent.opacity(rimTopAlpha), accent.opacity(rimBotAlpha)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
            )
            .shadow(color: accent.opacity(glowAlpha), radius: isDark ? 14 : 11, x: 0, y: 4)
    }
}

/// 常亮磨砂底板：强制 `state = .active`，避免非 key 状态与点击后 key 状态之间出现明暗跳变。
struct FFAlwaysActivePopoverSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != .popover { nsView.material = .popover }
        if nsView.blendingMode != .behindWindow { nsView.blendingMode = .behindWindow }
        if nsView.state != .active { nsView.state = .active }
        if nsView.isEmphasized { nsView.isEmphasized = false }
    }
}

/// 统一浮窗清亮乳白/深色常亮底板：弹出即与点击后一致，并叠加极淡的主题色环境光照。
struct FFUnifiedFloatingSurface: View {
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            FFAlwaysActivePopoverSurface()
            (isDark
                ? Color(nsColor: FFDesign.Color.srgb(36/255, 38/255, 44/255, alpha: 0.72))
                : Color.white.opacity(0.72))
            RadialGradient(
                stops: [
                    .init(color: accent.opacity(FFDesignTokens.Light.header.alpha(isDark)), location: 0.0),
                    .init(color: accent.opacity(isDark ? 0.032 : 0.024), location: 0.50),
                    .init(color: accent.opacity(isDark ? 0.01 : 0.008), location: 1.0),
                ],
                center: UnitPoint(x: 0.22, y: 0.0),
                startRadius: 4,
                endRadius: 320
            )
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

extension View {
    func ffAccentAmbientWash(cornerRadius: CGFloat) -> some View {
        modifier(FFAccentAmbientWashModifier(cornerRadius: cornerRadius))
    }

    func ffAccentAmbientRimAndGlow(cornerRadius: CGFloat) -> some View {
        modifier(FFAccentAmbientRimAndGlowModifier(cornerRadius: cornerRadius))
    }
}

/// Wave 4A · W4A-1.1：**L3 无箭角液态玻璃锚点浮层**（`16pt` 连续圆角），供 Wave 4B 复用。
///
/// 「无硬三角箭角」不是审美偏好：手搓的三角箭角必须与浮层拼成一体，
/// 一旦锚点位置或圆角半径变化，接缝处就会露出一条硬边。
/// 现在用「紧贴锚点 + 16pt 连续圆角」表达归属，靠距离而不是靠箭头。
struct FFGlassPopover<Content: View>: View {

    @Environment(\.colorScheme) private var colorScheme
    let anchorSide: FFGlassPopoverAnchorSide
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(8)
            .ffAccentAmbientWash(cornerRadius: FFGlassDialogMetrics.popoverCornerRadius)
            .background(FFUnifiedFloatingSurface(cornerRadius: FFGlassDialogMetrics.popoverCornerRadius))
            .ffAccentAmbientRimAndGlow(cornerRadius: FFGlassDialogMetrics.popoverCornerRadius)
            .overlay(
                RoundedRectangle(cornerRadius: FFGlassDialogMetrics.popoverCornerRadius,
                                 style: .continuous)
                    .strokeBorder(FFGlassDialogMetrics.topRim(isDark: colorScheme == .dark),
                                  lineWidth: FFGlassDialogMetrics.topRimWidth)
            )
            .ffElevationShadow(.floating, isDark: colorScheme == .dark)
    }
}

/// SwiftUI 侧的无箭角浮层修饰符（替代系统原生 popover 声明式 API）。
///
/// **Wave 4C · W4C-9 #4/#17 为什么要它**：系统原生 popover 底层是 AppKit 的浮层类，
/// 必然画一个硬三角箭角 —— Plan 10D 的 L3 定稿是「用距离表达归属，不画箭头」。
/// 这个修饰符把内容放进 `FFGlassPopover`（16pt 连续圆角 + 玻璃 + 单源柔影），
/// 用 `.overlay(alignment:)` 贴在锚点旁边，间隙取自 `FFGlassPopoverGeometry.gap(...)`。
struct FFGlassPopoverModifier<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let anchorSide: FFGlassPopoverAnchorSide
    let overDock: Bool
    let keepOpenInHostTopBar: Bool
    @ViewBuilder let content: () -> PopoverContent

    func body(content base: Content) -> some View {
        // **W5-0B.4**：**废除 `.overlay` 假浮层，改由真实 `FFGlassPopoverPanel` 承载**。
        //
        // `.overlay` 版本的四个致命缺陷（真机实测）：
        //   ① 内容盖在锚点按钮**正上方**而不是贴在旁边 —— 按钮被自己的浮层压住；
        //   ② 在 30pt 顶栏 / 60pt 底坞这种小宿主里，超出 `NSHostingView.bounds` 的部分
        //      既收不到点击也会被裁切；
        //   ③ 靠窗边时无防溢出翻转，顶栏最右侧的任务/设置浮层直接冲出窗口右沿；
        //   ④ 点外部或按 Esc **根本关不掉**（overlay 不参与事件路由）。
        //
        // 现在：零尺寸 `NSViewRepresentable`（锚点桥）拿到锚点在屏幕坐标里的真实矩形，
        // 交给 `FFGlassPopoverPanel`（无边框透明 NSPanel）弹出；它自带 localMonitor +
        // globalMonitor（点外关闭）、Esc 关闭与 `FFGlassPopoverGeometry` 防溢出翻转。
        base.background {
            // **W6-0A.3**：**删掉把探针钉成零尺寸的那行 frame 修饰符**。
            //
            // 那一行把探针硬钉成零尺寸，于是 `probe.bounds` 永远是 `(0,0,0,0)`，
            // 锚点被代码硬造成 `(midX, midY, 0, 22)` —— 宽度丢失、纵向偏移半个按钮高度，
            // 浮层看起来「没贴着按钮」。现在探针作为 `.background` 自动继承锚点视图的
            // 真实 bounds（`.background` 不改 `base` 尺寸，所以不会撑大布局）。
            FFGlassPopoverAnchorBridge(isPresented: $isPresented,
                                       anchorSide: anchorSide,
                                       overDock: overDock,
                                       keepOpenInHostTopBar: keepOpenInHostTopBar,
                                       content: content)
        }
    }

    private var alignment: Alignment {
        switch anchorSide {
        case .below: return .bottomLeading
        case .above: return .topLeading
        case .trailing: return .topTrailing
        }
    }

    private var unitAnchor: UnitPoint {
        switch anchorSide {
        case .below: return .top
        case .above: return .bottom
        case .trailing: return .leading
        }
    }

    /// 间隙：普通 6pt / 底坞 8pt（`FFGlassPopoverGeometry.gap` 单一真源）。
    private var offset: CGFloat { FFGlassPopoverGeometry.gap(overDock: overDock) }

    private var edgePadding: Edge.Set {
        switch anchorSide {
        case .below: return .bottom
        case .above: return .top
        case .trailing: return .trailing
        }
    }
}

extension View {
    /// 无箭角液态玻璃浮层（Plan 10D L3）。
    func ffGlassPopover<C: View>(isPresented: Binding<Bool>,
                                 anchorSide: FFGlassPopoverAnchorSide,
                                 overDock: Bool = false,
                                 keepOpenInHostTopBar: Bool = false,
                                 @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(FFGlassPopoverModifier(isPresented: isPresented,
                                        anchorSide: anchorSide,
                                        overDock: overDock,
                                        keepOpenInHostTopBar: keepOpenInHostTopBar,
                                        content: content))
    }
}

/// 浮层相对锚点的方位（决定防溢出翻转的方向）。
enum FFGlassPopoverAnchorSide {
    case below
    case above
    case trailing
}