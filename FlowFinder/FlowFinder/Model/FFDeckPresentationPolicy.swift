import Foundation
import CoreGraphics

/// v0.8.1 · 卡片流舞台接管策略（架构 §7.2 / PLAN Phase 1）。
///
/// Task 1.2/1.3 已把舞台、卡片、拖拽、总览都建完，但 `MainWindowController.setupUI` 里
/// 只有一句 `deck.isHidden = true`，全仓没有置 false 的地方 —— 于是这套特性在生产里是死代码。
/// 本文件是「什么时候显示舞台」的**唯一判定真源**：把开关、窗宽、卡片数三个输入收敛成一个纯值，
/// 让调用方只读结论，不各自散落 if。
public enum FFDeckPresentationPolicy {

    /// 用户开关的持久化键。
    ///
    /// R1/T1：**默认开启**——卡片流是 v0.8.1 的主舞台，不是可选实验。旧实现用
    /// `defaults.bool(forKey:)`，键未写入时返回 false，导致主界面永远停在旧双栏。
    /// 现在只有用户显式关掉（`setEnabled(false)`）才不进卡片流。
    public static let preferenceKey = "card_deck_enabled"

    /// 判定结果。`reason` 只供日志与测试读，不参与 UI 文案。
    public struct Decision: Equatable {
        public let showsDeck: Bool
        public let reason: String

        public init(showsDeck: Bool, reason: String) {
            self.showsDeck = showsDeck
            self.reason = reason
        }
    }

    /// 舞台接管所需的最小窗口宽度。
    ///
    /// R1/T1：对齐主窗最小宽度 540pt。此前取 `sidebarAutoCollapseWidth`（680pt），
    /// 540–679pt 的合法窗口会被强行退回旧分栏，与「卡片流是主舞台」矛盾。
    public static var minimumWindowWidth: CGFloat { FFDeckLayoutMath.minWindowWidth }

    /// 舞台接管判定。
    ///
    /// - Parameters:
    ///   - userEnabled: 用户在「显示」菜单里的开关（`preferenceKey`）。
    ///   - cardCount: 当前标签折算出的卡片总数。
    ///   - windowWidth: 主窗口内容宽度。
    public static func resolve(userEnabled: Bool,
                               cardCount: Int,
                               windowWidth: CGFloat) -> Decision {
        guard userEnabled else {
            return Decision(showsDeck: false, reason: "用户开关关闭")
        }
        guard cardCount > 0 else {
            return Decision(showsDeck: false, reason: "没有卡片可展示")
        }
        guard windowWidth >= minimumWindowWidth else {
            return Decision(showsDeck: false, reason: "窗口宽度 \(Int(windowWidth))pt < \(Int(minimumWindowWidth))pt")
        }
        return Decision(showsDeck: true, reason: "\(cardCount) 张卡片 · 宽 \(Int(windowWidth))pt")
    }

    /// 方便调用方的布尔捷径。
    public static func showsDeck(userEnabled: Bool, cardCount: Int, windowWidth: CGFloat) -> Bool {
        resolve(userEnabled: userEnabled, cardCount: cardCount, windowWidth: windowWidth).showsDeck
    }

    // MARK: - 持久化（薄封装，测试可注入自定义 UserDefaults）

    /// 键未写入时返回 true（默认开启）；显式写过 false 才关闭。
    public static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: preferenceKey) == nil { return true }
        return defaults.bool(forKey: preferenceKey)
    }

    public static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: preferenceKey)
    }
}