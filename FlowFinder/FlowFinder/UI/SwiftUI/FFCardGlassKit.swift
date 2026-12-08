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
    /// 卡内悬浮底坞高度。
    static let bottomDockHeight: CGFloat = 44
    /// 悬浮底坞四周的透明阴影缓冲（左右上下都留，避免投影被裁）。
    ///
    /// M4（Plan 09.1）· 12 → 16：卡内底坞的投影是 `.shadow(radius: 10, y: 4)`，
    /// 半径 10 + 下移 4 = 14pt 的可见衰减距离，12pt 缓冲会把最外一层切在卡沿上
    /// （查重卡 / 搜索卡底部最明显）。16pt 覆盖完整衰减，同时与底坞本体 44pt 的
    /// 避让公式解耦（缓冲只是外边距，不改高度契约）。
    static let bottomDockBuffer: CGFloat = 16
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
        return Color(nsColor: NSColor(srgbRed: 15.0 / 255.0, green: 23.0 / 255.0,
                                          blue: 42.0 / 255.0, alpha: 0.09))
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
            .shadow(color: .black.opacity(isDark || isMuted ? 0 : 0.04), radius: 6, y: 2)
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
                .foregroundStyle(isActive ? Color(nsColor: FFAccent.current) : Color.primary)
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
                                    .fill(selected ? Color(nsColor: FFAccent.current)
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
        HStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit(onSubmit)
                .modifier(FFOptionalAccessibilityIdentifier(identifier: fieldIdentifier))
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

// MARK: - 6 · 卡内悬浮底坞

/// 卡片底部的悬浮液态玻璃底坞（高 44pt，四周 12pt 透明缓冲）。
/// 搜索 3A / 查重 7D / 同步 8B 三张卡统一复用，避免各自再手写一层胶囊。
struct FFCardGlassBottomDock<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing
    /// 深浅判定必须从环境取（卡内底坞被卡片壳以任意外观挂载，不能靠外部注入）。
    @Environment(\.colorScheme) private var colorScheme

    init(@ViewBuilder leading: @escaping () -> Leading,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 12)
        .frame(height: FFCardGlassKit.bottomDockHeight)
        // M4（Plan 09.1）· 浅色投影发淡根治：`.shadow` 挂在**全透明**的玻璃表面时
        // 没有不透明像素可投，浅色卡面上三层影几乎全被吃掉（底坞读作「贴纸」）。
        // 在玻璃之下垫一层贴近纸色的实体胶囊（浅色白 0.90 / 深色 #1E2432 0.65），
        // 投影才有承载面；玻璃仍在其上，折射与边缘高光不被盖住。
        .background(
            Capsule(style: .continuous)
                .fill(colorScheme == .dark
                      ? Color(nsColor: FFDesign.Color.srgb(30.0 / 255.0, 36.0 / 255.0, 50.0 / 255.0, alpha: 0.65))
                      : Color.white.opacity(0.90))
        )
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.10), radius: 10, y: 4)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.05), radius: 3, y: 1)
        .padding(FFCardGlassKit.bottomDockBuffer)
    }
}
