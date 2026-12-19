import SwiftUI
import AppKit

/// Plan 10C-R3 · F4：圆形彩色取色球（替代 macOS 原生 `ColorPicker` 宽药丸）。
///
/// 为什么要自建：SwiftUI 原生 `ColorPicker` 在 macOS 上是固定 ~44pt 宽的圆角药丸，
/// 无论怎么 `.frame` 都压不下去。把它塞进「22pt 色点行」或「14pt 色点行」里，
/// 视觉上像一排圆点后面挂了块砖：外观页直接冲出子卡右边界，标签管理页把 7 枚色点
/// 挤成两截。用户裁定改成**与预设圆点严格等直径**的彩色圆球。
///
/// 交互口径不变：点开弹的仍是 macOS 系统原生 `NSColorPanel`（不是自绘色轮），
/// 因此 `FFSettingsCardSwiftUIView.accentCustomColorUsesNativePicker` 仍为 true。
///
/// 为什么用 `NSColorPanel.shared` + 弱引用代理：
/// ① `NSColorPanel` 是**进程级单例**，一次只能绑一个 target。若按钮自己当 target，
///    桌面上一共有 9 枚彩球时，最后点击的那枚会活到最后、其余全部收不到回调；
/// ② 每次点击新建一枚代理并换绑，旧代理随即失效 —— 点哪枚就回写哪枚，绝不串台；
/// ③ 代理对按钮侧 `weak`，闭包对控制器侧 `[weak owner]`，双向都不留循环引用。
struct FFCircularColorPickerButton: View {

    /// 当前选中色（`#rrggbb`；空串按当前强调色兜底绘制）。
    let selectedHex: String
    /// 用户当前选中的是否就是「自定义色」（决定外缘补不补 2pt 选中环）。
    var isCustomSelected: Bool = true
    /// 直径：外观页 22、标签管理页 14 —— 与相邻预设圆点严格等大。
    let diameter: CGFloat
    /// 悬停提示（`.help` 与无障碍标签共用）。
    var helpText: String = "自定义颜色…"
    /// 取到新色时的回调（sRGB `#rrggbb`，小写带 `#`）。
    let onPickHex: (String) -> Void

    /// 当前打开面板的那枚代理（SwiftUI 结构体不可变，状态挂在引用类型里）。
    @State private var bridge = FFColorPanelBridge()

    /// 彩虹环线宽：22pt 用 2.5，14pt 用 2.0（细了会糊成灰环）。
    private var ringWidth: CGFloat { diameter >= 20 ? 2.5 : 2.0 }
    /// 内芯直径：环内留 1pt 呼吸缝，避免彩虹环与实心球叠成硬边。
    private var coreDiameter: CGFloat { max(2, diameter - (ringWidth + 1.5) * 2) }

    private var swatchColor: Color {
        Color(nsColor: NSColor(hex: selectedHex) ?? FFAccentStore.shared.color)
    }

    var body: some View {
        Button(action: openColorPanel) {
            ZStack {
                // 外圈：彩虹环（红→橙→黄→绿→青→蓝→紫→红）。
                // 用 AngularGradient 而不是自绘弧线：它随直径自动缩放，22/14 两档共用一套代码。
                Circle()
                    .strokeBorder(AngularGradient(
                        gradient: Gradient(colors: [
                            Color(red: 1.00, green: 0.23, blue: 0.19),
                            Color(red: 1.00, green: 0.58, blue: 0.00),
                            Color(red: 1.00, green: 0.84, blue: 0.04),
                            Color(red: 0.19, green: 0.82, blue: 0.35),
                            Color(red: 0.20, green: 0.78, blue: 0.94),
                            Color(red: 0.04, green: 0.52, blue: 1.00),
                            Color(red: 0.75, green: 0.35, blue: 0.95),
                            Color(red: 1.00, green: 0.23, blue: 0.19),
                        ]),
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(270)),
                        lineWidth: ringWidth)
                    .frame(width: diameter, height: diameter)
                // 内芯：当前选中色（解析不出就退回当前强调色，绝不画成透明洞）。
                Circle()
                    .fill(swatchColor)
                    .frame(width: coreDiameter, height: coreDiameter)
                // 选中态外缘：与预设圆点同一套「2pt / 0.9 主色环」语言。
                if isCustomSelected {
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.9), lineWidth: 2)
                        .frame(width: diameter, height: diameter)
                }
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
    }

    /// 呼出系统取色面板，并把当前这枚按钮绑成唯一 target。
    private func openColorPanel() {
        let panel = NSColorPanel.shared
        bridge.attach(panel: panel,
                      initial: NSColor(hex: selectedHex) ?? FFAccentStore.shared.color,
                      onPick: onPickHex)
        panel.showsAlpha = false
        panel.setTarget(bridge)
        panel.setAction(#selector(FFColorPanelBridge.colorChanged(_:)))
        panel.orderFront(nil)
    }
}

// MARK: - 面板绑定代理

/// `NSColorPanel` 的 target 必须是 `@objc` 的引用类型；每次点击换一枚新代理，
/// 于是「最后点击的那枚彩球」永远独占回写权，其余按钮天然失绑。
final class FFColorPanelBridge: NSObject {

    /// 最近一次回写的 hex：面板会连续发多次（拖色环时每帧一次），
    /// 与上一份相同就不再回调，避免无谓重绘。
    private var lastHex: String?
    /// 取色回调（由按钮注入）。
    private var onPick: ((String) -> Void)?

    /// 绑定时先把面板色位设成当前色（否则面板停在上一枚球留下的旧色上）。
    func attach(panel: NSColorPanel, initial: NSColor, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        lastHex = nil
        if let srgb = initial.usingColorSpace(.sRGB) {
            panel.color = srgb
        }
    }

    /// 面板改色：归一成 sRGB 的 `#rrggbb` 小写，再回写调用方。
    @objc func colorChanged(_ sender: NSColorPanel) {
        let srgb = sender.color.usingColorSpace(.sRGB) ?? .controlAccentColor
        let hex = "#" + srgb.ffHexString
        guard hex != lastHex else { return }
        lastHex = hex
        onPick?(hex)
    }
}