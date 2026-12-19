import SwiftUI
import AppKit
import Combine

/// Toast 的语义色。
enum FFGlassToastKind {
    case success
    case error
    case warning
    case info

    var tint: Color {
        switch self {
        case .success: return Color(nsColor: .systemGreen)
        case .error: return Color(nsColor: .systemRed)
        case .warning: return Color(nsColor: .systemOrange)
        case .info: return Color(nsColor: .systemBlue)
        }
    }

    /// 语义圆点用的 SF Symbol —— 圆点本身太抽象，加一个图标才知道「这是成功还是警告」。
    var symbol: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

/// 一条 Toast 的不可变描述。
struct FFGlassToastItem: Identifiable, Equatable {
    let id: UUID
    let kind: FFGlassToastKind
    let title: String
    let message: String?
    /// 右侧胶囊小按钮（「撤销」「查看详情」…）；没有就按普通时长消散。
    let actionTitle: String?
    let scope: FFGlassDialogScope
    /// 倒计时秒数：带动作 5.5s、普通 3.2s（由 manager 按 actionTitle 决定）。
    let duration: TimeInterval

    static func == (lhs: FFGlassToastItem, rhs: FFGlassToastItem) -> Bool {
        lhs.id == rhs.id
    }
}

/// Wave 4A · W4A-1.1：**L4 液态玻璃胶囊 Toast**。
///
/// 替代的不只是 `FFTagRuleToast`（那条实心块锚在卡头、直接遮挡标题），
/// 还有 26 处「纯提示、无需用户决策」的 `NSAlert` —— 它们原本会弹一个必须点「好」的模态，
/// 把「后台跑完一件事」变成「用户必须打断手上的活去确认」。
///
/// 三条硬约束（都在 SSOT 里写明）：
///   1. 卡片级锚在**底坞上方 12pt**，绝不遮挡卡头；
///   2. 最多同屏 2 条 —— 再多就读成「一堵提示墙」，用户会全部忽略；
///   3. 鼠标悬停暂停倒计时 —— 用户正在读的时候不能让它消失。
struct FFGlassToastBanner: View {

    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    let item: FFGlassToastItem
    var onAction: (() -> Void)?

    private var tint: Color { item.kind.tint }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let message = item.message, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if let actionTitle = item.actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Capsule(style: .continuous)
                            .fill(Color(nsColor: accentStore.color).opacity(0.16)))
                        .foregroundStyle(Color(nsColor: accentStore.color))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        // Wave 4C · W4C-9 #18：**去掉固定高度**，改内衬 + 最小高。
        //
        // 旧实现 `.frame(height: 38)` 写死：单行标题 + 单行说明加起来需要 8+15+13+8 = 44pt，
        // 于是双行 Toast 的内容被上下各切一刀、贴边挤压。
        // 现在竖向内衬 8 + 最小高 36：单行仍是 36，双行自然长到 ~44，永不被裁。
        .padding(.vertical, 8)
        .frame(minHeight: FFGlassDialogMetrics.toastHeightMin)
        .glassEffect(.regular,
                     in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(colorScheme == .dark
                              ? Color.white.opacity(0.18)
                              : Color.black.opacity(0.10), lineWidth: 0.5)
        )
    }
}