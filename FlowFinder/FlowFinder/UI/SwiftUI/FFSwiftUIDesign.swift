import SwiftUI
import AppKit

/// 1126 计划 T05 · 统一 SwiftUI 液态玻璃组件库。
///
/// 为什么集中一处：AppKit 那套圆钮/胶囊是手搓 NSBezierPath + 渐变 + 描边拼出来的，
/// 每改一处都要重新对齐半径、描边、辉光，最后仍然「像玻璃但不像 Finder」。
/// macOS 26 原生给了 `glassEffect(_:in:)` 与 `GlassEffectContainer`，
/// 相邻玻璃会自动融合、边缘自带真实折射与柔光，这是手搓永远追不上的。
///
/// 本文件只做三件事：① 同心圆角/描边度量；② 顶栏 Finder 级圆钮与连体胶囊；
/// ③ 卡片页头、指标徽章、操作胶囊、空态等通用件。所有组件都不持有业务状态。
enum FFGlassMetrics {
    /// 整窗圆角：最外层，容纳一切。
    /// P03（2026-12-03）：18 → 20，与 AppKit 侧窗口圆角同一档。
    static let windowRadius: CGFloat = 20
    /// 主卡 / 悬浮侧栏圆角。
    static let cardRadius: CGFloat = 14
    /// 卡内分组子卡圆角。
    static let sectionRadius: CGFloat = 11
    /// 行高亮圆角。
    static let rowRadius: CGFloat = 7
    /// 极细高光边（单层，不叠套娃）。
    static let hairlineWidth: CGFloat = 0.5
    /// 焦点卡描边（比 hairline 略粗一档，用于表达「这张在编辑」）。
    /// 与 AppKit 焦点边同源，增强对比由 FFCardOptics 单独加粗。
    static let focusBorderWidth: CGFloat = FFCardOptics.focusedBorderWidth
    /// 顶栏控件统一高度（Finder 顶栏胶囊/圆钮就是 30pt 档）。
    static let toolbarControlHeight: CGFloat = 30
    /// 顶栏控件内图标基准尺寸（14pt .medium，清晰不闷）。
    static let toolbarGlyphSize: CGFloat = 13.5
}

// MARK: - 玻璃分组卡

extension View {
    /// 卡内分组子卡：`.regularMaterial` + 单层 0.5pt 极细描边。
    ///
    /// 用它替代此前「实心底 + 1pt 灰框 + 内阴影」的三层套娃。
    func ffGlassSectionCard(padding: CGFloat = 12,
                            cornerRadius: CGFloat = FFGlassMetrics.sectionRadius) -> some View {
        self
            .padding(padding)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: FFGlassMetrics.hairlineWidth)
            )
    }
}

// MARK: - Finder 顶栏圆钮

/// macOS 26 Finder 顶栏的独立玻璃圆钮（轻拟物高光边 + 液态玻璃 + 柔和微交互）。
struct FFFinderGlassCircleButton: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceIconMotion
    @State private var isHovered = false
    let systemName: String
    let tooltip: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    var diameter: CGFloat = FFGlassMetrics.toolbarControlHeight
    let action: () -> Void

    private var bevelGradient: LinearGradient {
        let isDark = colorScheme == .dark
        return LinearGradient(
            colors: [
                Color.white.opacity(isDark ? 0.28 : 0.72),
                Color.white.opacity(isDark ? 0.06 : 0.14),
                Color.black.opacity(isDark ? 0.24 : 0.09),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        let animateGlyph = isHovered && !isDisabled && !reduceIconMotion
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: FFGlassMetrics.toolbarGlyphSize, weight: .medium))
                .foregroundStyle(isActive ? Color(nsColor: accentStore.color) : Color.primary)
                .offset(y: animateGlyph && systemName == "arrow.up" ? -1.4 : 0)
                .scaleEffect(animateGlyph && systemName == "magnifyingglass" ? 1.10 : 1)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle()
                        .fill(isActive
                              ? Color(nsColor: accentStore.color).opacity(colorScheme == .dark ? 0.18 : 0.12)
                              : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045) : Color.clear))
                )
                .contentShape(Circle())
        }
        .help(tooltip)
        .accessibilityLabel(tooltip)
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
        .glassEffect(FFGlassTone.interactive(), in: .circle)
        .overlay(
            Circle()
                .strokeBorder(bevelGradient, lineWidth: FFGlassMetrics.hairlineWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                radius: isHovered && !isDisabled ? 3.5 : 2,
                x: 0,
                y: isHovered && !isDisabled ? 1.5 : 1)
        .scaleEffect(animateGlyph ? 1.03 : 1.0)
        .animation(reduceIconMotion ? nil : .easeOut(duration: 0.13), value: isHovered)
        .onHover { isHovered = $0 }
    }
}

/// 全局字号图标：一大一小两个拉丁字母 `A`，避免中文系统下 `textformat.size` 渲染为汉字。
struct FFFontSizeGlyph: View {
    var baseSize: CGFloat = FFGlassMetrics.toolbarGlyphSize
    var weight: Font.Weight = .medium

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 0.5) {
            Text("A")
                .font(.system(size: max(8.5, baseSize * 0.68), weight: weight))
            Text("A")
                .font(.system(size: baseSize * 0.98, weight: weight))
        }
        .accessibilityHidden(true)
    }
}

/// 顶栏字号玻璃圆钮：视觉风格与 `FFFinderGlassCircleButton` 完全同源，图标为一大一小两个 `A`。
struct FFTopBarFontSizeCircleButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    let tooltip: String
    var diameter: CGFloat = FFGlassMetrics.toolbarControlHeight
    let action: () -> Void

    private var bevelGradient: LinearGradient {
        let isDark = colorScheme == .dark
        return LinearGradient(
            colors: [
                Color.white.opacity(isDark ? 0.28 : 0.72),
                Color.white.opacity(isDark ? 0.06 : 0.14),
                Color.black.opacity(isDark ? 0.24 : 0.09),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        Button(action: action) {
            FFFontSizeGlyph(baseSize: FFGlassMetrics.toolbarGlyphSize, weight: .medium)
                .foregroundStyle(Color.primary)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle()
                        .fill(isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045) : Color.clear)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: .circle)
        .overlay(
            Circle()
                .strokeBorder(bevelGradient, lineWidth: FFGlassMetrics.hairlineWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.08),
                radius: isHovered ? 3.5 : 2,
                x: 0,
                y: isHovered ? 1.5 : 1)
        .scaleEffect(isHovered ? 1.03 : 1.0)
        .animation(.easeOut(duration: 0.13), value: isHovered)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

/// Finder 顶栏的连体玻璃胶囊（`[ ‹ | › ]`、`[ ⊞ | 🔧 ]` 都是这一款；轻拟物顶缘高光 + 接触阴影）。
///
/// 内部相邻项之间由调用方放 `FFGlassCapsuleDivider`，与 Finder 那根极细竖线一致。
struct FFFinderGlassCapsuleGroup<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    private var bevelGradient: LinearGradient {
        let isDark = colorScheme == .dark
        return LinearGradient(
            colors: [
                Color.white.opacity(isDark ? 0.26 : 0.70),
                Color.white.opacity(isDark ? 0.06 : 0.14),
                Color.black.opacity(isDark ? 0.24 : 0.09),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .frame(height: FFGlassMetrics.toolbarControlHeight)
        .padding(.horizontal, 4)
        .glassEffect(FFGlassTone.interactive(), in: .capsule)
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(bevelGradient, lineWidth: FFGlassMetrics.hairlineWidth)
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.07),
                radius: 2, x: 0, y: 1)
    }
}

/// 连体胶囊内部的分隔竖线（0.5pt 宽、14pt 高、35% 不透明）。
struct FFGlassCapsuleDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.28))
            .frame(width: 0.5, height: 14)
    }
}

/// 连体胶囊内部的无底色按钮（不叠第二层玻璃，靠外层胶囊提供材质）。
struct FFGlassCapsuleItemButton: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let systemName: String
    let tooltip: String
    var isActive: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: FFGlassMetrics.toolbarGlyphSize, weight: .medium))
                .foregroundStyle(isActive ? Color(nsColor: accentStore.color) : Color.primary)
                .frame(width: 32, height: FFGlassMetrics.toolbarControlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1.0)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

// MARK: - 通用件

/// 卡片页头：类型图标 + 标题 + 可选计数 + 右侧动作区。
struct FFCardPageHeader<Accessory: View>: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let iconName: String
    let title: String
    var subtitle: String = ""
    var countText: String = ""
    @ViewBuilder var accessory: () -> Accessory

    init(iconName: String,
         title: String,
         subtitle: String = "",
         countText: String = "",
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.iconName = iconName
        self.title = title
        self.subtitle = subtitle
        self.countText = countText
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: accentStore.color))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if !countText.isEmpty {
                        Text(countText)
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            accessory()
        }
    }
}

/// 指标徽章：一个数字 + 一行标签（设置/插件/同步/查重四张卡顶部的 3 格统一走它）。
struct FFMetricContent: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let value: String
    let label: String
    /// 可选的显式色（查重卡等场景给固定语义色）。nil = 跟随响应式强调色。
    var explicitTint: Color? = nil

    /// 最终色：显式优先，否则读 `accentStore` —— 属性初始化器里不能读实例属性，
    /// 因此改在这里解析（`body` 里读它会自然建立 `@ObservedObject` 依赖）。
    private var resolvedTint: Color { explicitTint ?? Color(nsColor: accentStore.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(resolvedTint)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FFMetricBadge: View {
    let value: String
    let label: String
    var explicitTint: Color? = nil

    var body: some View {
        FFMetricContent(value: value, label: label, explicitTint: explicitTint)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: FFGlassMetrics.sectionRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FFGlassMetrics.sectionRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: FFGlassMetrics.hairlineWidth)
        )
    }
}

/// 操作胶囊按钮（ArcZip 底部操作条那种饱满胶囊）。
struct FFCapsuleActionButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var large: Bool = false

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @State private var isHovered = false
    let title: String
    var systemImage: String? = nil
    var isProminent: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: large ? 13 : 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: large ? 13 : 11.5, weight: large ? .semibold : .medium))
            }
            .foregroundStyle(isProminent
                             ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                             : Color.primary)
            .padding(.horizontal, large ? 15 : 12)
            .frame(height: large ? 32 : 26)
            .background(
                Capsule(style: .continuous)
                    .fill(isProminent
                          ? AnyShapeStyle(Color(nsColor: accentStore.color))
                          : AnyShapeStyle(.regularMaterial))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(isProminent ? 0 : (isHovered ? 0.18 : 0.10)),
                                  lineWidth: FFGlassMetrics.hairlineWidth)
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .scaleEffect(!reduceMotion && isHovered && !isDisabled ? 1.02 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
        .onHover { isHovered = $0 }
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
    }
}

/// 空态：图标 + 清晰标题 + 可读下一步提示 + 可选主动作按钮（中性，不用感叹号）。
struct FFEmptyStateView: View {
    let systemImage: String
    let title: String
    var nextStep: String = ""
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            if !nextStep.isEmpty {
                Text(nextStep)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }
            if let actionTitle, let action {
                FFCapsuleActionButton(title: actionTitle, isProminent: true, action: action)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

/// 顶栏和目录工具栏共用的唯一拖动入口，行内其他控件保留点击语义。
struct FFClusterDragHandle: View {
    let token: String
    let title: String
    let symbol: String
    let hovered: Bool
    var fontGlyph = false
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FFSettingsQuickPopover.readableIconColor(isDark: colorScheme == .dark).opacity(hovered ? 0.95 : 0.55))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .draggable(token) {
                HStack(spacing: 6) {
                    if fontGlyph { FFFontSizeGlyph(baseSize: 11, weight: .semibold) }
                    else { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
                    Text(title).font(.system(size: 12, weight: .medium))
                }.padding(.horizontal, 10).padding(.vertical, 6)
                 .background(Capsule(style: .continuous).fill(.regularMaterial))
            }
            .help("按住把手调整顺序，或拖入另一组")
            .accessibilityLabel("拖动 " + title)
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
}

struct FFClusterDropPlaceholder: View {
    @ObservedObject private var accentStore = FFAccentStore.shared
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    Color(nsColor: accentStore.color).opacity(0.75),
                    style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                )
                .background(Circle().fill(Color(nsColor: accentStore.color).opacity(0.10)))
                .frame(width: 28, height: 28)
            Capsule(style: .continuous)
                .fill(Color(nsColor: accentStore.color))
                .frame(width: 2.5, height: 18)
        }
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
}
