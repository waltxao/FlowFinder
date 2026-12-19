import Foundation

/// **W8-1**：统一线性卡片轨道真源。
///
/// 为什么必须收敛成一个数组：旧架构是三仓拼接（`leftTabsStore` / `rightTabsStore` /
/// `thirdTabsStore`），卡片的「物理顺序」要在三处各自维护、再靠 `deckOrderOverride`
/// 缝合 —— 任何一处漏同步就会出现「药丸顺序与舞台不一致」「关一张卡另一侧跳位」这类
/// 无法收敛的时序缺陷。
///
/// 这里的契约只有一句话：**卡片顺序、焦点、锁区全部只在这一处**。
/// 关闭判断（全窗口 `cards.count <= 1` 才关窗）、插入位置、切栏补卡都由它回答。
@MainActor
final class FFDeckTrackStore {

    /// 唯一线性卡片序列（顺序即舞台顺序，也即顶栏药丸顺序）。
    private(set) var cards: [PaneTabSession] = []

    /// 当前焦点卡 id（`nil` 仅在空轨道时出现）。
    private(set) var focusedCardID: UUID?

    /// 锁区长度：锁定卡恒定位居数组头部 `0..<pinnedCount`。
    private(set) var pinnedCount: Int = 0

    /// 临时降为 1 栏时被挂起的锁区长度（恢复栏数时归还）。
    ///
    /// 语义：降到 1 栏时锁区在视觉上无意义（只显示一张卡），但不该**丢**用户的锁定意图；
    /// 挂起它、恢复时还回去，才能做到「拖窄再拖宽，锁定卡还在原位」。
    private(set) var suspendedPinnedCount: Int?

    init() {}

    init(cards: [PaneTabSession], focusedCardID: UUID? = nil, pinnedCount: Int = 0) {
        self.cards = cards
        self.focusedCardID = focusedCardID ?? cards.first?.id
        self.pinnedCount = max(0, min(pinnedCount, max(0, cards.count - 1)))
    }

    // MARK: - 查询

    var count: Int { cards.count }
    var isEmpty: Bool { cards.isEmpty }

    /// 全窗口是否只剩最后一张卡（**唯一**的关窗判据）。
    var isLastCard: Bool { cards.count <= 1 }

    func index(of id: UUID) -> Int? {
        cards.firstIndex { $0.id == id }
    }

    func card(id: UUID) -> PaneTabSession? {
        guard let index = index(of: id) else { return nil }
        return cards[index]
    }

    func isPinned(_ id: UUID) -> Bool {
        guard let index = index(of: id) else { return false }
        return index < pinnedCount
    }

    // MARK: - 原子操作

    /// 插入到指定下标（越界夹紧）。
    ///
    /// 锁区不变量：若插入点落在锁区内，`pinnedCount` 同步 +1 以保持「锁定卡连续在头部」；
    /// 否则插到锁区之后的第一位（锁区永不被新卡插断）。
    func insert(_ card: PaneTabSession, at index: Int) {
        var target = max(0, min(index, cards.count))
        if pinnedCount > 0, target < pinnedCount {
            target = pinnedCount
        }
        cards.insert(card, at: target)
        if focusedCardID == nil { focusedCardID = card.id }
    }

    /// 移除一张卡。
    ///
    /// 返回 `true` 表示移除成功。焦点若被移除，自动落到「原位置的下一张」（没有则上一张）——
    /// 这正是用户关闭当前卡时的直觉：视口停在原地，只是那张卡没了。
    @discardableResult
    func remove(id: UUID) -> Bool {
        guard let index = index(of: id) else { return false }
        cards.remove(at: index)
        if index < pinnedCount { pinnedCount = max(0, pinnedCount - 1) }
        if focusedCardID == id {
            if cards.isEmpty {
                focusedCardID = nil
            } else {
                focusedCardID = cards[min(index, cards.count - 1)].id
            }
        }
        // 移除后锁区不得超过「除最后一张外的可锁范围」。
        pinnedCount = max(0, min(pinnedCount, max(0, cards.count - 1)))
        return true
    }

    /// 移动一张卡到新下标（顶栏药丸拖拽重排）。
    func move(from source: Int, to destination: Int) {
        guard cards.indices.contains(source) else { return }
        var target = max(0, min(destination, cards.count - 1))
        // 锁区与自由区不得互穿：任一端在锁区内则两端都夹到同一侧。
        if source < pinnedCount, target >= pinnedCount { target = pinnedCount - 1 }
        if source >= pinnedCount, target < pinnedCount { target = pinnedCount }
        guard source != target else { return }
        let card = cards.remove(at: source)
        cards.insert(card, at: target)
    }

    /// 切焦点。
    @discardableResult
    func focus(id: UUID) -> Bool {
        guard index(of: id) != nil else { return false }
        guard focusedCardID != id else { return false }
        focusedCardID = id
        return true
    }

    /// 设置锁区长度（钳在 `0...count-1`：至少留一张自由卡）。
    func setPinnedCount(_ value: Int) {
        pinnedCount = max(0, min(value, max(0, cards.count - 1)))
        suspendedPinnedCount = nil
    }

    // MARK: - 栏数变化时的锁区挂起 / 归还

    /// 降到 1 栏：把锁区挂起（不丢锁定意图）。
    func suspendPinnedRegion() {
        guard suspendedPinnedCount == nil, pinnedCount > 0 else { return }
        suspendedPinnedCount = pinnedCount
        pinnedCount = 0
    }

    /// 恢复栏数：归还被挂起的锁区。
    func restorePinnedRegion() {
        guard let suspended = suspendedPinnedCount else { return }
        suspendedPinnedCount = nil
        pinnedCount = max(0, min(suspended, max(0, cards.count - 1)))
    }

    /// 正式放弃挂起（60 秒过期 / 主动操作取消记忆时调用）。
    func dropSuspendedPinnedRegion() {
        suspendedPinnedCount = nil
    }

    /// 整体替换（测试与拆窗合并用）。
    func replaceAll(_ newCards: [PaneTabSession], focus: UUID? = nil) {
        cards = newCards
        pinnedCount = max(0, min(pinnedCount, max(0, cards.count - 1)))
        if let focus, index(of: focus) != nil {
            focusedCardID = focus
        } else if let current = focusedCardID, index(of: current) != nil {
            // 保持原焦点（它还在）。
        } else {
            focusedCardID = cards.first?.id
        }
    }
}