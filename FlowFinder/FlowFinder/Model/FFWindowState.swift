import Foundation
import Observation

/// 窗口级**唯一状态真源**（轻量，不重写 `MainWindowController`）。
///
/// 为什么需要它：卡片数、焦点卡、可见区间、单双栏、侧栏显隐这五件事，
/// 现在分散在 `MainWindowController` 的十几个纯字段 + `FFCardDeckStageController`
/// 的内部记账里。Plan 10C-R3 批 B/C、Plan 10D 弹窗系统、Plan 11+ 都要读它们，
/// 继续各读各的必然会再次出现「两处记不同值」的老问题。
///
/// 设计边界（刻意收窄）：
///   · 这里**只存状态**，不做布局、不发通知、不碰视图；
///   · 写入点只有 5 个边界（见 `MainWindowController+WindowState.swift`），
///     不允许任何视图代码直接改；
///   · 用 `@Observable` 而不是 `ObservableObject`：SwiftUI 侧只需读它就能自动重算，
///     不需要再包一层 `@ObservedObject` 增加刷新噪音。
@MainActor
@Observable
public final class FFWindowState {

    // MARK: - 五件真源

    /// 当前窗口里的全部卡片（顺序即轨道顺序）。
    public var cards: [FFWorkspaceCardModel] = []

    /// 焦点卡 id（全窗任意时刻最多一个）。
    public var focusedCardID: UUID?

    /// 轨道上当前可见的卡片区间（`Range<Int>`，按 `cards` 的下标）。
    public var visibleRange: Range<Int> = 0..<0

    /// 物理显示顺序，含左侧锁定卡。旧的 visibleRange 只表示包围区间。
    public var visibleIndices: [Int]?

    /// 单栏专注模式。
    public var isSinglePaneMode: Bool = false

    /// 侧边栏是否展开。
    public var sidebarVisible: Bool = true

    /// 当前活动的模态层（Wave 4 · Plan 10D 预留，本轮只做占位）。
    /// 当前活动模态（Wave 4A · W4A-1.2）。
    ///
    /// 用**非可选**：`.none` 已经表达了「没有模态」，再来一层 `Optional.none`
    /// 就出现了两种「没有」——调用方每次都得同时判 `nil` 和 `.none`，
    /// 而那正是「模态态判断写错」的温床。
    public var activeDialog: FFActiveDialogToken = .none

    public init() {}

    // MARK: - 衍生只读

    /// 焦点卡（按 `focusedCardID` 查）。
    public var focusedCard: FFWorkspaceCardModel? {
        guard let focusedCardID else { return nil }
        return cards.first { $0.id == focusedCardID }
    }

    /// 焦点卡能否加锁。
    ///
    /// 两条同时成立才行：
    ///   ① 不是单栏 —— 单栏只有一张卡，锁它没有语义（也锁不出第二张来对比）；
    ///   ② 可见区间里不止一张 —— 视口只有一张时同样没有可锁的目标。
    public var canLockFocusedCard: Bool {
        !isSinglePaneMode && (visibleIndices?.count ?? visibleRange.count) > 1
    }

    /// 可见的那批卡片（越界自动夹紧，不返回半截）。
    public var visibleCards: [FFWorkspaceCardModel] {
        if let visibleIndices { return visibleIndices.compactMap { cards.indices.contains($0) ? cards[$0] : nil } }
        let lower = max(0, min(visibleRange.lowerBound, cards.count))
        let upper = max(lower, min(visibleRange.upperBound, cards.count))
        return Array(cards[lower..<upper])
    }
}

/// 当前活动模态层的轻量占位。
///
/// Wave 3 只建立类型，不实现任何 Plan 10D 的弹窗 UI ——
/// 提前把「窗口级只有一个活动模态」这件事写进类型，
/// 等 Wave 4 接真实现时就不必再回头改调用方。
/// Wave 4A · W4A-1.2：从「只有 `.none` 的占位」扩展成**真正记录作用域**的令牌。
///
/// 为什么要把 `id` 也带上：同一时刻只该有一个活动模态，但「谁在什么时候把它关掉了」
/// 需要能对上号。只记作用域的话，A 弹窗的迟到回调会把 B 弹窗的状态置回 `.none` ——
/// 表现就是「后开的那个弹窗，标题栏忽然不再显示模态态」。
public enum FFActiveDialogToken: Equatable {
    case none
    /// 卡片级模态：哪张卡 + 哪一次弹窗。
    case card(cardID: UUID, id: UUID)
    /// 窗口级模态。
    case window(id: UUID)

    /// 是否真的有模态在显示。
    public var isPresenting: Bool { self != .none }
}