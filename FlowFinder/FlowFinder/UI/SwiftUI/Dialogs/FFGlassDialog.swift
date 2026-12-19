import SwiftUI
import AppKit

/// 可选快捷键的承载者：有 key 才挂 `.keyboardShortcut`，没有就原样返回。
///
/// 为什么需要它：`View.keyboardShortcut(_:modifiers:)` 的参数是非可选的，
/// 而按钮模型里快捷键本来就该允许为空（次要按钮不需要）。
private struct FFOptionalKeyboardShortcut: ViewModifier {
    let key: KeyEquivalent?
    let modifiers: EventModifiers

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: modifiers)
        } else {
            content
        }
    }
}

/// Wave 4A · W4A-1.1：**L1 核心模态窗**（`20pt` 连续圆角原生液态玻璃）。
///
/// 这一层要替代的是全仓 43 处 `NSAlert`：它们的问题不只是「长得不像 macOS 26」，
/// 更在于 **`NSAlert.runModal()` 会在主线程开一个独立 run loop** ——
/// 单测里必须靠「测试模式拦截」绕开，否则直接阻塞 `xctest`。
/// 本实现从设计上就不进独立循环：它是普通 SwiftUI 视图，活在卡片/窗口的视图树里。
///
/// 结构（自上而下）：图标徽标 → 标题 → 副标题/正文 → 可选内凹井 → Footer 按钮。
/// 交互：`Return` 主按钮、`Esc` 取消、非破坏性模态点 Scrim 关闭。
struct FFGlassDialog: View {

    /// 强调色响应式真源：订阅 store 才能在切色时 1 帧内同步（静态快照值做不到）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme

    let model: FFGlassDialogModel
    /// 关闭出口：参数是按钮下标（0 起），`nil` 表示被 Scrim / Esc 取消。
    ///
    /// 由呈现器注入（`FFGlassDialogPresenter`）或独立面板注入（`FFGlassModalPanel`）。
    var onFinish: ((Int?) -> Void)?

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { Color(nsColor: accentStore.color) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let well = model.well {
                wellView(well)
                    .padding(.top, 12)
            }
            if let secondary = model.secondaryWell {
                wellView(secondary)
                    .padding(.top, 8)
            }
            if let (binding, label) = model.accessoryToggle {
                Toggle(isOn: binding) {
                    Text(label)
                        .font(.system(size: FFGlassDialogMetrics.bodyFontSize))
                        // **W7-2**：checkbox 文案外观感知，深色下不得黑字。
                        .foregroundStyle(Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)))
                }
                // P1-2：旧系统 .checkbox 在玻璃浅底上未勾选态只剩一个几乎看不见的灰块；
                // 改用设置页同款高对比度自定义复选框（透明底 + primary@0.5 描边 + 强调色勾选）。
                .toggleStyle(FFSettingsCheckboxToggleStyle())
                .padding(.top, 10)
            }
            if let (chips, onPick) = model.accessoryChips {
                suffixChipRow(chips, onPick: onPick)
                    .padding(.top, model.well == nil ? 12 : 8)
            }
            footer
                .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .frame(width: model.width)
        .background(
            // 原生液态玻璃 + 顶部 0.5pt 镜面内描边（玻璃边缘的实感来源）。
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.modalCornerRadius,
                             style: .continuous)
                .fill(Color.clear)
        )
        // Wave 4C · W4C-9 #16：玻璃下补一层**极轻语义背衬**。
        //
        // 纯 `.glassEffect` 在「浅色画布 + 深色列表文字」这类混合背景上，
        // 标题/正文对比度会被压到 4:1 以下（SSOT 要求 ≥ 7:1）。
        // 0.55 / 0.55 的背衬只是把背景「稳」住，不改变玻璃的折射观感。
        .background(
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.modalCornerRadius,
                             style: .continuous)
                .fill(isDark
                      ? Color(nsColor: FFDesign.Color.srgb(28/255, 32/255, 42/255, alpha: 0.55))
                      : Color.white.opacity(0.55))
        )
        .glassEffect(.regular,
                     in: RoundedRectangle(cornerRadius: FFGlassDialogMetrics.modalCornerRadius,
                                          style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.modalCornerRadius,
                             style: .continuous)
                .strokeBorder(FFGlassDialogMetrics.topRim(isDark: isDark),
                              lineWidth: FFGlassDialogMetrics.topRimWidth)
        )
        .ffElevationShadow(.floating, isDark: isDark)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            badge
            VStack(alignment: .leading, spacing: 4) {
                // **W7-2**：标题/正文必须用**外观感知**前景色。
                //
                // 旧实现依赖 `.primary` / `.secondary` —— 它们在 `NSHostingView` 未同步
                // `appearance`/`colorScheme` 时会被解析到浅色语义（近黑），深色玻璃底上
                // 就是**黑底黑字**。这里显式走 `FFUnifiedDockSurface` 的双档色。
                Text(model.title)
                    .font(.system(size: FFGlassDialogMetrics.titleFontSize,
                                  weight: FFGlassDialogMetrics.titleWeight))
                    .foregroundStyle(Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)))
                    .lineLimit(2)
                if let message = model.message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: FFGlassDialogMetrics.bodyFontSize))
                        .foregroundStyle(Color(nsColor: FFUnifiedDockSurface.secondaryLabelColor(isDark: isDark)))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// 图标徽标：普通操作走强调色，危险操作走红色晕圈。
    ///
    /// 晕圈而不是实心块：`NSAlert` 那种实心图标在玻璃上会读成「一块贴纸」，
    /// 圈一层淡晕既保住语义色，又让玻璃的折射透出来。
    private var badge: some View {
        // Wave 4C · W4C-9 #16：危险徽标用**固定 sRGB #FF3B30**（语义 `.red` 在离屏渲染 /
        // 强调色切换下会被解析成别的颜色），底晕从 0.16 提到 0.20 让它在浅色玻璃上立得住。
        let tint: Color = model.isDestructive
            ? Color(nsColor: FFDesign.Color.srgb(1, 59/255, 48/255))
            : accent
        return ZStack {
            Circle()
                // W4C-9 #16：底晕 0.16 → 0.20（浅色玻璃上 0.16 读作「没有底色」）。
                .fill(tint.opacity(0.20))
                .frame(width: FFGlassDialogMetrics.badgeSide,
                       height: FFGlassDialogMetrics.badgeSide)
            // 15pt 属于图标档（≤16），按全仓契约该档只认 `.medium`。
            Image(systemName: model.iconSymbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
        }
    }

    // MARK: - 内凹井

    @ViewBuilder
    private func wellView(_ well: FFGlassDialogWell) -> some View {
        Group {
            switch well {
            case .text(let binding, let placeholder):
                TextField(placeholder, text: binding)
                    .textFieldStyle(.plain)
                    .font(.system(size: FFGlassDialogMetrics.bodyFontSize))
                    // **W7-2**：输入框文字同样必须外观感知（深色下不得是黑字）。
                    .foregroundStyle(Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
            case .list(let lines):
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                }
                .frame(maxHeight: 120)
            case .checkbox(let binding, let label):
                Toggle(isOn: binding) {
                    Text(label)
                        .font(.system(size: FFGlassDialogMetrics.bodyFontSize))
                        // **W7-2**：checkbox 文案外观感知，深色下不得黑字。
                        .foregroundStyle(Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)))
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            case .colorRow(let colors, let selected):
                HStack(spacing: 8) {
                    ForEach(colors, id: \.self) { tagColor in
                        let isSelected = selected.wrappedValue == tagColor
                        Button(action: { selected.wrappedValue = tagColor }) {
                            ZStack {
                                Circle()
                                    .fill(tagColor == .none
                                          ? Color.secondary.opacity(0.10)
                                          : Color(nsColor: FFTagColorPalette.resolvedNSColor(forHex: tagColor.hex ?? "") ?? .secondaryLabelColor))
                                    .frame(width: 20, height: 20)
                                if tagColor == .none {
                                    // ≤12pt 图标档：全仓契约要求 `.semibold`。
                                    Image(systemName: "slash")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                if isSelected {
                                    Circle()
                                        .strokeBorder(accent, lineWidth: 1.5)
                                        .frame(width: 26, height: 26)
                                }
                            }
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            case .selectableList(let options, let selectedIndex):
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                        Button(action: { selectedIndex.wrappedValue = index }) {
                            HStack(spacing: 6) {
                                // ≤12pt 图标档：全仓契约要求 `.semibold`（14–16pt 才是 `.medium`）。
                                Image(systemName: selectedIndex.wrappedValue == index
                                      ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(selectedIndex.wrappedValue == index
                                                     ? accent : Color.secondary)
                                Text(option)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 22)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            case .suffixChips(let options, let onPick):
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { suffix in
                        Button(action: { onPick(suffix) }) {
                            Text(suffix)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(Capsule(style: .continuous)
                                    .fill(accent.opacity(0.14)))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.wellCornerRadius,
                             style: .continuous)
                .fill(FFGlassDialogMetrics.wellFill(isDark: isDark))
        )
        .overlay(
            RoundedRectangle(cornerRadius: FFGlassDialogMetrics.wellCornerRadius,
                             style: .continuous)
                .strokeBorder(FFGlassDialogMetrics.wellBorder(isDark: isDark),
                              lineWidth: FFGlassDialogMetrics.wellBorderWidth)
        )
    }

    /// 辅助行：常用后缀快选胶囊。
    ///
    /// 独立于 `well` 渲染（不坐进井里）：胶囊本身就是「可点的东西」，
    /// 放进井会与井内输入区抢视觉层级；贴在井下方读作「这个输入框的快捷选项」。
    private func suffixChipRow(_ chips: [String],
                               onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(chips, id: \.self) { suffix in
                Button(action: { onPick(suffix) }) {
                    Text(suffix)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Capsule(style: .continuous)
                            .fill(accent.opacity(0.14)))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: FFGlassDialogMetrics.buttonSpacing) {
            Spacer(minLength: 0)
            ForEach(Array(model.buttons.enumerated()), id: \.element.id) { index, button in
                dialogButton(button, index: index)
            }
        }
    }

    private func dialogButton(_ button: FFGlassDialogButton, index: Int) -> some View {
        let isPrimary = button.role == .primary
        let isDestructive = button.role == .destructive
        let tint: Color = isDestructive ? .red : (isPrimary ? accent : .secondary)
        // 点击：先跑按钮自身的业务闭包，再把下标交给呈现器（由它关窗 + 回调调用方）。
        return Button(action: {
            button.action()
            onFinish?(index)
        }) {
            Text(button.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, FFGlassDialogMetrics.buttonHorizontalPadding)
                .frame(minWidth: FFGlassDialogMetrics.buttonMinWidth,
                       minHeight: FFGlassDialogMetrics.buttonHeight)
                // Wave 4C · W4C-9 #16：**次按钮必须有真实对比度**。
                //
                // 旧实现 `.fill(Color.primary.opacity(0.06))` + `.foregroundStyle(.primary)`：
                // 浅色下「接近白底 + 近白文字」、深色下「近黑底 + 近黑文字」，
                // 而且没有描边 —— 真机上「取消」几乎读不出来。
                // 现在：填充提高到 0.08/0.14，补 0.14/0.22 描边，文字走可读前景色。
                .background(
                    Capsule(style: .continuous)
                        .fill(isPrimary || isDestructive
                              ? tint.opacity(0.92)
                              : Color.primary.opacity(isDark ? 0.14 : 0.08))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(isPrimary || isDestructive
                                      ? Color.clear
                                      : Color.primary.opacity(isDark ? 0.22 : 0.14),
                                      lineWidth: 0.5)
                )
                .foregroundStyle(isPrimary || isDestructive
                                 ? Color.white
                                 : Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        // `keyboardShortcut` 只接受非可选值 —— 用 ViewBuilder 分支而不是强制解包。
        // 没有快捷键的次按钮（例如第三枚「保存」）不该硬塞一个默认键。
        .modifier(FFOptionalKeyboardShortcut(key: button.keyboardShortcut,
                                             modifiers: button.keyboardShortcutModifiers))
    }
}