import SwiftUI
import AppKit
import Defaults

/// N06（2026-12-02）· Liquid Glass 样式：标准透明 / 着色增强可读。
///
/// 为什么需要两档而不是只有一套：macOS 26 的 `.glassEffect(.regular)` 只提供模糊与折射，
/// 底色完全由背后内容决定。在「深色底 + 彩色缩略图」这种组合下，纯玻璃上的 11pt 副文本
/// 会掉到 3:1 以下；而「着色增强」用一层极薄的强调色 tint 给玻璃一个稳定的合成基面，
/// 既保留折射，又把对比度抬回 AA。用户能自己选，是因为有人就爱最通透的那一档。
enum FFLiquidGlassStyle: String, CaseIterable, Identifiable {
    case clear
    case tinted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clear: return "标准透明"
        case .tinted: return "着色增强可读"
        }
    }

    var subtitle: String {
        switch self {
        case .clear: return "完全透出背后内容，折射最强"
        case .tinted: return "玻璃带一层极薄强调色，文字更稳"
        }
    }

    /// 玻璃 tint 的强调色浓度。0 = 不 tint（纯原生玻璃）。
    var tintAlpha: CGFloat {
        switch self {
        case .clear: return 0
        case .tinted: return 0.22
        }
    }

    /// 当前生效档位（每次读取都从偏好取，保证设置改动即时生效）。
    static var current: FFLiquidGlassStyle {
        FFLiquidGlassStyle(rawValue: Defaults[.liquidGlassStyle]) ?? .clear
    }

    /// 档位变更广播（`FFLiquidGlassStyle.changed`）。
    ///
    /// 为什么要一条专门的通知，而不是让各玻璃宿主去 `@Default` 观察：玻璃宿主全是
    /// `NSHostingView`，rootView 是每次重建的**值**，SwiftUI 的 `@Default` 属性包装器
    /// 只在视图 body 求值期间生效，宿主不重建就永远不会重新求值。所以写偏好之后必须
    /// 显式广播一次，宿主收到后 `refreshRoot()`，这是唯一可靠的刷新路径。
    static let changed = Notification.Name.liquidGlassStyleChanged

    /// 写入档位并广播。非法 rawValue 一律夹回 `.clear`，避免脏值让玻璃整片消失。
    static func commit(_ rawValue: String) {
        let style = FFLiquidGlassStyle(rawValue: rawValue) ?? .clear
        Defaults[.liquidGlassStyle] = style.rawValue
        NotificationCenter.default.post(name: changed, object: nil,
                                        userInfo: ["style": style.rawValue])
    }
}

// MARK: - 玻璃统一入口

/// 全应用玻璃的唯一构造入口。
///
/// P02-2（2026-12-03）：**不再叠任何强调色 tint**。
///
/// 历史包袱：N06 曾加过一档「着色增强」（0.22 强调色 tint）给玻璃找一层稳定基面，
/// 但那层 tint 是**未经用户确认**的自作主张，且真机观感上把原生折射压成了彩色磨砂片。
/// 现在 `regular` / `interactive` 一律返回 macOS 原生 `.regular` / `.regular.interactive()`：
/// 折射、边缘高光、深浅色自适应全部交回系统，调用点只描述形状。
enum FFGlassTone {
    /// 普通（非交互）玻璃 —— 恒为原生 `.regular`。
    static func regular() -> Glass { .regular }

    /// 可交互玻璃（圆钮 / 胶囊 / 药丸）—— 恒为原生 `.regular.interactive()`。
    static func interactive() -> Glass { .regular.interactive() }
}
