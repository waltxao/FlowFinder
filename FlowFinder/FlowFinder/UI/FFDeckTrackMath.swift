import Foundation

/// 卡片轨道窗口：当前窗口内可见的卡片区间与左右底层堆叠数量。
public struct FFDeckTrackWindow: Equatable {
    public var trackStart: Int
    public var trackEnd: Int
    public var leftCount: Int
    public var rightCount: Int

    /// 每个可见槽位实际绑定哪一张卡（允许不连续）。
    ///
    /// M10（2026-11-26 用户裁定方案 B）：1400pt 窗口只有 2 个物理槽位，而双栏的
    /// 两侧活动标签可能落在轨道 1 和轨道 3。此时按「连续区间」取窗口永远只能装下其一，
    /// 另一侧的活动卡拿不到内容，屏幕上一句「点按此卡切到该标签」的空壳卡。
    /// 于是把「窗口」与「连续区间」解耦：`slotIndices` 是权威，槽位 i 显示 cards[slotIndices[i]]；
    /// `trackStart/trackEnd` 退化为这批下标的 min/max（供旧断言与日志使用）。
    /// 为空时表示退回「连续区间」语义（单栏、或必需卡数少于槽位数）。
    public var slotIndices: [Int]
    /// 左侧露边堆叠实际代表的卡片下标（由近到远）。
    public var leftHiddenIndices: [Int]
    /// 右侧露边堆叠实际代表的卡片下标（由近到远）。
    public var rightHiddenIndices: [Int]

    public init(trackStart: Int,
                trackEnd: Int,
                leftCount: Int,
                rightCount: Int,
                slotIndices: [Int] = [],
                leftHiddenIndices: [Int] = [],
                rightHiddenIndices: [Int] = []) {
        self.trackStart = trackStart
        self.trackEnd = trackEnd
        self.leftCount = leftCount
        self.rightCount = rightCount
        self.slotIndices = slotIndices
        self.leftHiddenIndices = leftHiddenIndices
        self.rightHiddenIndices = rightHiddenIndices
    }

    public var trackLength: Int { slotIndices.isEmpty ? max(0, trackEnd - trackStart + 1) : slotIndices.count }
    public var isEmpty: Bool { trackEnd < trackStart }

    /// 槽位绑定的卡片下标（`slotIndices` 为空时按连续区间展开）。
    public var slots: [Int] {
        if slotIndices.isEmpty {
            guard trackEnd >= trackStart else { return [] }
            return Array(trackStart...trackEnd)
        }
        return slotIndices
    }

    /// 某个卡片下标当前是否占着可见槽位。
    public func containsSlot(_ index: Int) -> Bool { slots.contains(index) }

    /// 由一组槽位下标重建窗口（M10：槽位可以不连续）。
    ///
    /// 露边堆叠按「不在槽位里但真实存在的卡片」重新编号，左右各自由近到远。
    public static func from(slots rawSlots: [Int], totalCards: Int, lockedCount: Int = 0,
                            leftStackSize: Int? = nil) -> FFDeckTrackWindow {
        // 数组顺序即物理栏位，轨道下标只用于查找卡片。锁定区不再重复计入叠边。
        let lower = max(0, min(lockedCount, totalCards))
        var seen = Set<Int>()
        let slots = rawSlots.filter { $0 >= lower && $0 < totalCards && seen.insert($0).inserted }
        guard let first = slots.min(), let last = slots.max() else {
            return FFDeckTrackWindow(trackStart: 0, trackEnd: -1, leftCount: 0, rightCount: 0)
        }
        let hidden = (lower..<totalCards).filter { !seen.contains($0) }
        let split = min(hidden.count, max(0, leftStackSize ?? (first - lower)))
        let leftHidden = Array(hidden.prefix(split).reversed())
        let rightHidden = Array(hidden.dropFirst(split))
        return FFDeckTrackWindow(trackStart: first,
                                 trackEnd: last,
                                 leftCount: leftHidden.count,
                                 rightCount: rightHidden.count,
                                 slotIndices: slots,
                                 leftHiddenIndices: leftHidden,
                                 rightHiddenIndices: rightHidden)
    }
}

/// v0.8.1 Task 1.2 · 卡片轨道纯数学（对齐设计系统 computeLayoutMetrics / stepTrackBy）。
///
/// 只做整数区间推导，不碰视图，便于 XCTest 直接断言。
public enum FFDeckTrackMath {

    /// 可见卡片数里真正参与轨道滑动的数量（锁定的卡片常驻，不滑动）。
    public static func trackVisibleCount(visibleCount: Int, lockedCount: Int) -> Int {
        max(1, visibleCount - lockedCount)
    }

    /// **W8-4（P0 · FB-012）**：最小滑动距离（Minimal Scroll）求新起点。
    ///
    /// 设计真源的规则（SSOT 规则 2）：
    ///   · 点视口内已可见的卡 → **一个像素都不滑**，只切焦点高亮；
    ///   · 点右侧视口外的卡 → 滑到「刚好让它落进最右槽」；
    ///   · 点左侧视口外的卡 → 滑到「刚好让它落进最左槽」。
    ///
    /// 为什么必须这样：旧实现按「焦点 - 槽位偏移」重算起点，点一枚视口内第 2 张卡
    /// 会把整个窗口推一格 —— 用户看到的是「我点的卡跑了」。最小滑动距离的语义是
    /// 「花最少的位移把目标带进视野」，所以已可见时位移为 0。
    ///
    /// - Parameters:
    ///   - target: 目标卡在轨道中的下标。
    ///   - trackStart: 当前视口起点。
    ///   - freeVisibleSlots: 自由区可见槽位数（不含锁定卡）。
    ///   - lockedCount: 锁定卡数量（视口起点不得低于它）。
    ///   - totalCards: 轨道总卡数。
    /// - Returns: 新的 `trackStart`（已夹紧到 `[lockedCount, maxTrackStart]`）。
    public static func minimalTrackStart(target: Int,
                                         trackStart: Int,
                                         visibleCount: Int,
                                         lockedCount: Int,
                                         totalCards: Int) -> Int {
        let locked = max(0, min(lockedCount, max(0, totalCards - 1)))
        let freeSlots = max(1, trackVisibleCount(visibleCount: visibleCount, lockedCount: locked))
        let maxStart = maxTrackStart(totalCards: totalCards,
                                     visibleCount: visibleCount,
                                     lockedCount: locked)
        let trackEnd = trackStart + freeSlots - 1
        let newStart: Int
        if target >= locked, target >= trackStart, target <= trackEnd {
            // 已可见 → 不动。
            newStart = trackStart
        } else if target > trackEnd {
            // 右侧：滑到刚好落入最右槽。
            newStart = target - (freeSlots - 1)
        } else if target < trackStart {
            // 左侧：滑到刚好落入最左槽。
            newStart = target
        } else {
            // 落在锁定区（target < locked）：锁定卡常驻可见，同样不动。
            newStart = trackStart
        }
        return max(locked, min(maxStart, newStart))
    }

    /// 轨道可滑动的最大起点。
    public static func maxTrackStart(totalCards: Int, visibleCount: Int, lockedCount: Int) -> Int {
        max(lockedCount, totalCards - trackVisibleCount(visibleCount: visibleCount, lockedCount: lockedCount))
    }

    /// M10（方案 B）：在容量内挑出真正占槽位的卡片下标。
    ///
    /// 规则按优先级：① 必需卡（两侧活动标签）无条件在场；② 其余可渲染卡
    /// （工具卡的 SwiftUI 独立宿主、或任何能拿到容器的卡）按轨道顺序补满剩余槽位；
    /// ③ 补不满就少占槽位 —— 卡宽随之变宽，绝不拿空壳卡凑数。
    ///
    /// - Parameters:
    ///   - capacity: 物理槽位上限（= 可见栏数 - 锁定数，通常 2）。
    ///   - required: 必须同时在场的中枢下标（两侧活动标签）。
    ///   - allowed: 可渲染的下标白名单（工具卡 + 活动标签卡）。
    ///   - totalCards / lockedCount: 过滤非法下标。
    public static func planSlots(capacity: Int,
                                 required: [Int],
                                 allowed: [Int],
                                 totalCards: Int,
                                 lockedCount: Int,
                                 anchor: Int = -1) -> [Int] {
        guard capacity > 0, totalCards > 0 else { return [] }
        func valid(_ index: Int) -> Bool { index >= lockedCount && index < totalCards }

        // 2026-11-27 用户裁定（轨道逻辑治本）：轨道是**一维连续滑动窗口**，
        // 严禁再出现「中间夹着不可见卡」的隔空槽位（如 [0, 3]）。
        // 隔空槽位会让顶栏外框把中间的隐藏药丸一并框进去，正是「外框吞入 3+ 枚药丸」的根。
        // 因此这里只产出**连续区间**：在全部长度为 L 的窗口里挑得分最高的那一段。
        let trackCount = max(0, totalCards - lockedCount)
        guard trackCount > 0 else { return [] }
        let requiredSet = Set(required.filter(valid))
        let allowedSet = Set(allowed.filter(valid))

        // 窗口内的每张卡都必须能真正渲染内容（allowed），否则屏幕上的空壳卡又回来了：
        // 连续约束不能成为「用空壳卡凑宽度」的借口。因此从 capacity 往下试长度，
        // 取第一个「存在全 allowed 连续窗口」的长度；都装不满就少占槽位。
        var bestSlots: [Int] = []
        for length in stride(from: min(capacity, trackCount), through: 1, by: -1) {
            var bestStart = -1
            var bestScore = Int.min
            for start in lockedCount...(lockedCount + trackCount - length) {
                let window = start..<(start + length)
                guard window.allSatisfy({ allowedSet.contains($0) }) else { continue }
                let requiredHits = window.filter { requiredSet.contains($0) }.count
                let anchorHit = (anchor >= window.lowerBound && anchor < window.upperBound) ? 1 : 0
                let anchorDistance = anchor >= 0 ? min(abs(anchor - start),
                                                     abs(anchor - (start + length - 1))) : 0
                // 得分优先级：必需卡命中数 > 含锚点 > 更靠近锚点。
                let score = requiredHits * 10000 + anchorHit * 1000 - anchorDistance
                if score > bestScore { bestScore = score; bestStart = start }
            }
            if bestStart >= 0 {
                bestSlots = Array(bestStart..<(bestStart + length))
                break
            }
        }
        return bestSlots
    }

    // M01A（2026-12-02 用户裁定·轨道逻辑治本第三步）：`compactedOrder` 自动重排已彻底删除。
    //
    // 为什么删：它把「较后的活动卡」挪到「较前的活动卡」正后面，等于让一次「点药丸」
    // 就悄悄改写 `cardDeck.cards` 的物理顺序——用户拖出来的顺序被弹回、药丸轨
    // 指示器轨迹与点击位置错位，都是这条自动重排造成的。
    // 现在的规则只有一条：卡片顺序**只由新建位置与 deckOrderOverride 决定**，
    // 点药丸 / 点露边 / 切焦点绝不改顺序；可见槽位永远是严格连续的窗口。

    /// 由聚焦索引推出轨道窗口（连续区间语义，供滑轨与历史断言使用）。
    ///
    /// - Parameter requiredIndices: 必须同时出现在窗口里的轨道下标（双栏时是两侧活动标签）。
    ///   装得下就一起装下；跨度超出槽位数时由 `planSlots` 另行处理（允许不连续）。
    public static func window(totalCards: Int,
                              visibleCount: Int,
                              lockedCount: Int,
                              activeTrackIndex: Int,
                              requiredIndices: [Int] = []) -> FFDeckTrackWindow {
        guard totalCards > 0, visibleCount > 0 else {
            return FFDeckTrackWindow(trackStart: 0, trackEnd: -1, leftCount: 0, rightCount: 0)
        }
        let trackVis = trackVisibleCount(visibleCount: visibleCount, lockedCount: lockedCount)
        let maxStart = maxTrackStart(totalCards: totalCards, visibleCount: visibleCount, lockedCount: lockedCount)
        var start = max(lockedCount, min(maxStart, activeTrackIndex))

        // 必需项：去重、过滤非法；缺省时按连续区间滑。
        var pinned: [Int] = []
        for index in requiredIndices
        where index >= lockedCount && index < totalCards && !pinned.contains(index) {
            pinned.append(index)
        }
        let sortedPinned = Array(pinned.sorted().prefix(trackVis))
        if let first = sortedPinned.first, let last = sortedPinned.last, last - first + 1 <= trackVis {
            // 先把首个必需项摆到窗口最左，再左移足够多让最后一个必需项也进来。
            start = max(lockedCount, min(maxStart, max(first, last - trackVis + 1)))
            start = max(lockedCount, min(maxStart, min(start, first)))
        }
        let end = min(totalCards - 1, start + trackVis - 1)
        // 跨度超过槽位数的多必需卡场景由 `planSlots` 负责（允许不连续），
        // 这里只返回连续区间，保证滑轨手感与历史断言不变。
        return FFDeckTrackWindow.from(slots: Array(start...max(start, end)), totalCards: totalCards)
    }

    /// 保槽位滑动（H02 / 2026-12-01）：焦点切到 `target` 时轨道窗口该从哪一格开始。
    ///
    /// 规则（与 1201 执行计划逐字对齐）：
    /// 1. `target` 已在视口 `[trackStart, trackEnd]` 内 —— 视口不动，只切焦点；
    /// 2. 锁卡（`target < lockedCount`）恒在视口，不动；
    /// 3. 视口外 —— 记住焦点在视口里的偏移 `slotOffset`（焦点不在视口内则取 0），
    ///    新起点 = `target - slotOffset`，再夹到 `[lockedCount, maxTrackStart]`。
    ///
    /// 为什么必须保偏移：否则「焦点在 A、点 C」会把窗口直接跳到 C 开头，
    /// 用户刚点的卡永远贴最左，连续滑动的槽位手感丢失（1201 H02 验收第 2 条）。
    public static func slidTrackStart(target: Int,
                                      trackStart: Int,
                                      trackEnd: Int,
                                      focused: Int,
                                      totalCards: Int,
                                      visibleCount: Int,
                                      lockedCount: Int) -> Int {
        guard totalCards > 0 else { return 0 }
        let safeLocked = max(0, min(lockedCount, totalCards - 1))
        let maxStart = maxTrackStart(totalCards: totalCards,
                                     visibleCount: visibleCount,
                                     lockedCount: safeLocked)
        let clampedTarget = max(0, min(totalCards - 1, target))
        if clampedTarget < safeLocked { return max(safeLocked, min(maxStart, trackStart)) }
        if trackEnd >= trackStart, clampedTarget >= trackStart, clampedTarget <= trackEnd {
            return max(safeLocked, min(maxStart, trackStart))
        }
        let focusedInTrack = focused >= trackStart && focused <= trackEnd
        let slotOffset = focusedInTrack ? max(0, focused - trackStart) : 0
        let raw = clampedTarget - slotOffset
        return max(safeLocked, min(maxStart, raw))
    }

    /// 严格单步：任何 delta 都只移动一张。
    public static func steppedIndex(current: Int,
                                    delta: Int,
                                    totalCards: Int,
                                    visibleCount: Int,
                                    lockedCount: Int) -> Int {
        guard totalCards > 0 else { return 0 }
        let maxStart = maxTrackStart(totalCards: totalCards, visibleCount: visibleCount, lockedCount: lockedCount)
        let step = delta > 0 ? 1 : (delta < 0 ? -1 : 0)
        return max(lockedCount, min(maxStart, current + step))
    }

    /// 单步之后的焦点槽位：前进取轨道最右、后退取轨道最左。
    public static func focusedSlot(afterStep delta: Int,
                                   newStart: Int,
                                   visibleCount: Int,
                                   totalCards: Int) -> Int {
        guard totalCards > 0 else { return 0 }
        if delta < 0 { return max(0, min(totalCards - 1, newStart)) }
        return max(0, min(totalCards - 1, newStart + max(0, visibleCount - 1)))
    }
}