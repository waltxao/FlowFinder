import SwiftUI
import AppKit

/// N06（2026-12-02）· 外观设置页顶部的三张矢量微缩桌面选项卡。
///
/// 为什么不再用分段控件：`.segmented` 只能表达「三个词」，用户要在脑子里把「浅色」
/// 翻译成画面。macOS 26 系统设置的「外观」给的是三张带壁纸与窗口的缩略图，看一眼
/// 就知道选哪个——这里对齐同一套表达，但**全部用 SwiftUI 矢量绘制**，不引入任何位图资源。
///
/// 三张卡各自的构成：渐变壁纸（浅/深/对半）+ 一枚带红黄绿灯的迷你窗口 + 选中态 2pt
/// 强调色描边。圆角一律 `.continuous`（羊角螺线），与全仓 K01 口径一致。
struct FFAppearancePreviewPicker: View {
    /// Plan 10C · T1：强调色响应式真源。切换主题色时本视图必须重算 ——
    /// 只读静态 `FFAccent.current` 的话，选中卡的 2pt 描边与文字会停在旧色（真机缺陷 A）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    /// 当前选中项。由宿主以 `@State` 持有，改动即写 `ThemeManager`。
    @Binding var selection: AppearanceMode

    /// 卡片尺寸。96×62 是「能看清红黄绿灯但三张并排不换行」的下限（3×96 + 2×10 间距 = 308）。
    static let cardSize = CGSize(width: 96, height: 62)
    static let cardSpacing: CGFloat = 10
    static let cornerRadius: CGFloat = 8
    /// 未选中 1pt 细描边、选中 2pt 强调色描边（设计稿「选中态 2pt 强调色描边」）。
    static let borderWidth: CGFloat = 1
    static let selectedBorderWidth: CGFloat = 2
    /// 红黄绿灯直径与间距：4pt / 3pt，62pt 高的卡里刚好不糊成一团。
    static let trafficLightDiameter: CGFloat = 4
    static let trafficLightSpacing: CGFloat = 3
    /// 迷你窗口占卡片的内缩比例（左右 18%、顶部 26%、底部 12%）。
    static let windowInsetXRatio: CGFloat = 0.18
    static let windowInsetTopRatio: CGFloat = 0.26
    static let windowInsetBottomRatio: CGFloat = 0.12
    /// 无障碍 / 自动化标识前缀，测试按此枚举三张卡。
    static let identifierPrefix = "settings-appearance-card-"

    var body: some View {
        HStack(spacing: Self.cardSpacing) {
            ForEach(AppearanceMode.allCases, id: \.rawValue) { mode in
                card(for: mode)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("外观")
    }

    // MARK: - 单张卡

    private func card(for mode: AppearanceMode) -> some View {
        let isSelected = mode == selection
        return Button {
            guard selection != mode else { return }
            selection = mode
            ThemeManager.shared.applyMode(mode)
        } label: {
            VStack(spacing: 4) {
                miniature(for: mode)
                Text(mode.title)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    // 选中文字用**可读前景**：黄 / 橙 / 绿在浅色纸面上靠 3.0:1 清透档，
                    // 既不发脏也不丢掉「我选的是黄色」这条语义。
                    .foregroundStyle(isSelected ? Color(nsColor: accentStore.readableForeground())
                                                : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Self.helpText(for: mode))
        .accessibilityLabel(Self.helpText(for: mode))
        .accessibilityIdentifier(Self.identifierPrefix + mode.identifierSuffix)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// 壁纸 + 迷你窗口 + 描边。描边画在 `overlay` 而不是 `stroke` 上，
    /// 这样它压住壁纸边缘但不改变内容布局（选中切换时不会跳 1pt）。
    private func miniature(for mode: AppearanceMode) -> some View {
        let isSelected = mode == selection
        let radius = Self.cornerRadius
        return ZStack {
            Self.wallpaper(for: mode)
            miniWindow(for: mode)
        }
        .frame(width: Self.cardSize.width, height: Self.cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(isSelected ? Color(nsColor: accentStore.readableForeground()) : Color.primary.opacity(0.12),
                              lineWidth: isSelected ? Self.selectedBorderWidth : Self.borderWidth)
        )
    }

    /// 壁纸。浅色走 macOS 26 默认亮壁纸的冷调蓝紫，深色走同一支的夜版，
    /// 「自动」用对角线切一半——一半亮一半暗，比画个小太阳更直观。
    @ViewBuilder
    static func wallpaper(for mode: AppearanceMode) -> some View {
        switch mode {
        case .light:
            gradient(Self.wallpaperTop(for: .light), Self.wallpaperBottom(for: .light))
        case .dark:
            gradient(Self.wallpaperTop(for: .dark), Self.wallpaperBottom(for: .dark))
        case .system:
            ZStack {
                gradient(Self.wallpaperTop(for: .light), Self.wallpaperBottom(for: .light))
                gradient(Self.wallpaperTop(for: .dark), Self.wallpaperBottom(for: .dark))
                    .mask(FFDiagonalHalf())
            }
        }
    }

    private static func gradient(_ top: NSColor, _ bottom: NSColor) -> some View {
        LinearGradient(colors: [Color(nsColor: top), Color(nsColor: bottom)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 迷你窗口：顶栏一枚红黄绿灯 + 两条内容线。全部按卡片比例定位，
    /// 不写死绝对坐标，卡片尺寸调整时窗口跟着缩放。
    private func miniWindow(for mode: AppearanceMode) -> some View {
        GeometryReader { geo in
            let insetX = geo.size.width * Self.windowInsetXRatio
            let insetTop = geo.size.height * Self.windowInsetTopRatio
            let insetBottom = geo.size.height * Self.windowInsetBottomRatio
            let width = geo.size.width - insetX * 2
            let height = geo.size.height - insetTop - insetBottom
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Self.trafficLightSpacing) {
                    ForEach(Array(Self.trafficLightColors.enumerated()), id: \.offset) { entry in
                        Circle()
                            .fill(Color(nsColor: entry.element))
                            .frame(width: Self.trafficLightDiameter, height: Self.trafficLightDiameter)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .frame(height: Self.trafficLightDiameter + 5)
                .background(Color(nsColor: Self.titlebarFill(for: mode)))
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<2, id: \.self) { row in
                        Capsule()
                            .fill(Color(nsColor: Self.contentLineColor(for: mode)))
                            .frame(width: row == 0 ? width * 0.62 : width * 0.44, height: 2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: Self.windowBodyFill(for: mode)))
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
            .position(x: geo.size.width / 2, y: insetTop + height / 2)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 颜色令牌（矢量，全部走 FFDesign.Color.srgb）

    /// 红黄绿灯：macOS 原生 #FF5F57 / #FEBC2E / #28C840。
    static let trafficLightColors: [NSColor] = [
        FFDesign.Color.srgb(1.000, 0.373, 0.341),
        FFDesign.Color.srgb(0.996, 0.737, 0.180),
        FFDesign.Color.srgb(0.157, 0.784, 0.251),
    ]

    static func wallpaperTop(for mode: AppearanceMode) -> NSColor {
        mode == .dark ? FFDesign.Color.srgb(0.153, 0.180, 0.267) : FFDesign.Color.srgb(0.639, 0.769, 0.937)
    }

    static func wallpaperBottom(for mode: AppearanceMode) -> NSColor {
        mode == .dark ? FFDesign.Color.srgb(0.078, 0.094, 0.157) : FFDesign.Color.srgb(0.898, 0.839, 0.949)
    }

    /// 迷你窗口顶栏底色：浅色近白、深色比窗口主体略亮一档（真实窗口的层次感）。
    static func titlebarFill(for mode: AppearanceMode) -> NSColor {
        mode == .dark ? FFDesign.Color.srgb(0.208, 0.220, 0.251) : FFDesign.Color.srgb(0.965, 0.969, 0.976)
    }

    /// 迷你窗口主体底色。
    static func windowBodyFill(for mode: AppearanceMode) -> NSColor {
        mode == .dark ? FFDesign.Color.srgb(0.137, 0.149, 0.176) : FFDesign.Color.srgb(1.000, 1.000, 1.000)
    }

    /// 窗口里的两条占位内容线：深色用亮灰、浅色用中性灰，保证两种壁纸上都看得见。
    static func contentLineColor(for mode: AppearanceMode) -> NSColor {
        mode == .dark ? NSColor.white.withAlphaComponent(0.26) : NSColor.black.withAlphaComponent(0.16)
    }

    /// 悬停 / 无障碍文案。带上快捷键提示之外的语义（选完立刻生效）。
    static func helpText(for mode: AppearanceMode) -> String {
        switch mode {
        case .light: return "浅色外观（立即生效）"
        case .dark: return "深色外观（立即生效）"
        case .system: return "跟随系统外观（立即生效）"
        }
    }

    /// 三张卡都画出来供测试枚举（`AppearanceMode.allCases` 的顺序即视觉顺序）。
    static var previewModes: [AppearanceMode] { AppearanceMode.allCases }
}

/// 「自动」卡的对角切分：右下半个三角。用形状而不是旋转矩形，
/// 是为了切边始终严格沿卡片对角线（旋转矩形在非正方形里会歪）。
struct FFDiagonalHalf: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension AppearanceMode {
    /// 无障碍标识后缀。用英文短名而不是中文标题：标识符要能进测试选择器，
    /// 中文标题将来若改口径不该连带改测试。
    var identifierSuffix: String {
        switch self {
        case .light: return "light"
        case .dark: return "dark"
        case .system: return "auto"
        }
    }
}
