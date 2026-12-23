//
//  FFCardLockPolicy.swift
//  FlowFinder
//
//  N03（2026-12-02 用户裁定·真·三栏）：卡片锁定动作的纯逻辑策略。
//
//  为什么单独抽一个纯函数文件：锁卡在 3 栏下不再只有「锁 / 不锁」两态 ——
//  双栏满锁时是「替换 1 号锁位」，三栏双锁时是「替换 1 号 / 2 号锁位」的二级菜单，
//  降栏时还要自动释放超出 maxLocks 的靠右锁位。这些判定与数组变换全部与 AppKit 无关，
//  抽成纯函数后可以用单元测试把「ABCDE 锁 A 点 D → ADEBC」这类语义钉死，
//  不必起窗口。
//
//  与 FFDeckTrackMath 的分工：那边负责「视口窗口怎么滑」，这边负责「锁区怎么变」。
//  两边都只吃 `lockedCount`，不持有任何状态。

import Foundation

/// 锁定菜单的四种语义（对应计划 §N03 的四态判定）。
enum FFCardLockAction: Equatable {
    /// 该卡已在锁区 → 取消锁定（其余锁卡左移补位，被解锁卡退入未锁区首部）。
    case unlock
    /// 锁区还有空位 → 锁定并固定到锁区末尾。
    case lockToLeft
    /// 双栏满锁（visCount 2 / locked 1）→ 「切换锁定此卡片」，替换 1 号锁位。
    case toggleReplace
    /// 三栏双锁（visCount 3 / locked 2）→ 二级菜单，逐项替换对应锁位。
    case replaceLockedSlot
    /// 单栏（没有左侧可固定）或下标越界 → 菜单项隐藏。
    case none
}

enum FFCardLockPolicy {
    static let maxPinnedCount = 3
    static let holdDuration: TimeInterval = 0.85
    static let releaseDistance: CGFloat = 96

    static func canRelease(held: TimeInterval, distance: CGFloat) -> Bool {
        held >= holdDuration && distance >= releaseDistance
    }

    static func maxLocks(visibleCount: Int) -> Int {
        min(maxPinnedCount, max(0, visibleCount - 1))
    }

    /// 判定某张卡此刻该给出哪个锁定动作。
    ///
    /// - Parameters:
    ///   - index: 目标卡片在 `cards` 里的下标。
    ///   - lockedCount: 当前锁卡数。
    ///   - visibleCount: 当前可见栏数。
    static func action(index: Int, lockedCount: Int, visibleCount: Int) -> FFCardLockAction {
        guard index >= 0, visibleCount > 1 else { return .none }
        if index < lockedCount { return .unlock }
        if lockedCount < maxLocks(visibleCount: visibleCount) { return .lockToLeft }
        return lockedCount == 1 ? .toggleReplace : .replaceLockedSlot
    }

    /// 视口外未锁卡的循环左旋（计划 §N03 第 3 条）。
    ///
    /// 锁区固定不动，只对 `cards[lockedCount...]` 做循环左移，使目标卡落进视口：
    /// `k = targetIndex - lockedCount`、`rotated = tail[k...] + tail[..<k]`。
    /// 例：`ABCDE` 锁 A 点 D → `ADEBC`；`ABCDE` 锁 AB 点 E → `ABECD`。
    static func rotateUnlockedTail<T>(_ cards: [T], lockedCount: Int, targetIndex: Int) -> [T] {
        let locked = max(0, min(lockedCount, cards.count))
        guard cards.count - locked > 1, targetIndex >= locked, targetIndex < cards.count else {
            return cards
        }
        let tail = Array(cards[locked...])
        let k = targetIndex - locked
        guard k > 0, k < tail.count else { return cards }
        return Array(cards[..<locked]) + Array(tail[k...]) + Array(tail[..<k])
    }

    /// 锁定：把目标卡移到锁区末尾并让锁卡数 +1。返回新的锁卡数。
    static func applyLock<T>(_ cards: inout [T], index: Int, lockedCount: Int, visibleCount: Int) -> Int {
        guard lockedCount < maxLocks(visibleCount: visibleCount), cards.indices.contains(index), index >= lockedCount else {
            return lockedCount
        }
        let card = cards.remove(at: index)
        cards.insert(card, at: 0)
        return lockedCount + 1
    }

    /// 解锁：被解锁卡退到未锁区首部（原锁区末尾），其余锁卡自动左移补位。
    static func applyUnlock<T>(_ cards: inout [T], index: Int, lockedCount: Int) -> Int {
        guard index >= 0, index < lockedCount, cards.indices.contains(index) else { return lockedCount }
        let card = cards.remove(at: index)
        // remove 之后锁区长度变成 lockedCount - 1，插到该位置正好是未锁区首部。
        cards.insert(card, at: lockedCount - 1)
        return lockedCount - 1
    }

    /// 替换某个锁位（双栏满锁替换 1 号、三栏双锁替换 1/2 号）。
    ///
    /// 新锁卡置首，原锁卡回到自由区首位，其他锁卡相对顺序不变。
    static func applyReplace<T>(_ cards: inout [T], slot: Int, index: Int, lockedCount: Int) {
        guard (0..<lockedCount).contains(slot), index >= lockedCount,
              cards.indices.contains(index) else { return }
        let incoming = cards.remove(at: index)
        let outgoing = cards.remove(at: slot)
        cards.insert(incoming, at: 0)
        cards.insert(outgoing, at: lockedCount)
    }

    /// N04 Stage 5：⌥⇧←/→ 键盘重排的落点判定。
    ///
    /// 与鼠标拖拽共用同一条「锁区不可穿越」规则：源卡在锁区里不许动，
    /// 目标落进锁区也不许 —— 否则键盘成了绕过锁定的后门。
    /// 返回 nil 表示这次按键应被吞掉（并给一次「不许」触觉），不产生位移。
    static func keyboardReorderTarget(from source: Int, delta: Int, cardCount: Int, lockedCount: Int) -> Int? {
        guard cardCount > 0, source >= 0, source < cardCount, delta != 0 else { return nil }
        let target = source + delta
        guard target >= 0, target < cardCount else { return nil }
        guard source >= lockedCount, target >= lockedCount else { return nil }
        return target
    }

    /// 降栏时释放靠右的多余锁位。
    ///
    /// 数组不需要动：锁区长度缩短后，原本第 2 号锁位的卡自然落在「未锁区首部」，
    /// 正是计划要求的语义（三栏双锁降双栏 → 保留 1 号锁，2 号回未锁区首部）。
    static func clampLockedCount(_ lockedCount: Int, visibleCount: Int) -> Int {
        return max(0, min(lockedCount, maxLocks(visibleCount: visibleCount)))
    }
}
