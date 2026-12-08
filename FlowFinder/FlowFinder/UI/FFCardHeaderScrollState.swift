import Foundation

/// E00（2026-11-27）· 卡头双态的滚动**方向驱动**状态机（纯值类型，可脱离 AppKit 单测）。
///
/// 为什么不是「offset > 16 一律收起」：那个口径只能表达「滚远了」。
/// 真实手感是——**向下看更多内容**才收起，**向上回看**立刻还给用户大标题；
/// 而切换头高本身会改 NSScrollView 视口 22pt，系统随即回调一次反向增量，
/// 若不做冷却，就会「一收起就被那次回调弹回来」，肉眼看到卡头抖动。
///
/// 三条护栏（均由本类型承担，调用方只管把 offset 喂进来）：
/// 1. 收起：累计向下 ≥16pt 且 offset > 16pt；
/// 2. 展开：累计向上 ≥12pt，或 offset ≤4pt（回顶必展开）；
/// 3. 冷却：每次切换后 0.28s 内的回调一律忽略并重设基准；
///    底部橡皮筋（maxOffset 附近 ≤4pt 的微小回弹）不计入向上累计。
struct FFCardHeaderScrollState: Equatable {

    /// 是否处于紧凑态。
    private(set) var isCompact: Bool = false
    /// 上一次采样的偏移（基准）。
    private(set) var lastOffset: CGFloat = 0
    /// 向下累计位移（收起判据）。
    private(set) var accumulatedDown: CGFloat = 0
    /// 向上累计位移（展开判据）。
    private(set) var accumulatedUp: CGFloat = 0
    /// 冷却截止时刻（systemUptime 口径）。
    private(set) var cooldownUntil: TimeInterval = 0

    /// 复位：切目录 / 切卡 / 首帧都回到展开态并清零累计。
    mutating func reset(at time: TimeInterval) {
        isCompact = false
        lastOffset = 0
        accumulatedDown = 0
        accumulatedUp = 0
        // 复位也进冷却：新内容首帧的布局回调不应立刻把刚展开的头收起来。
        cooldownUntil = time + FFMotionTokens.headerCompactCooldown
    }

    /// 是否处于切换后的冷却窗口。
    func isCoolingDown(at time: TimeInterval) -> Bool { time < cooldownUntil }

    /// T00b（Plan 07）· 由用户动作（单击紧凑态卡头）触发的强制展开。
    ///
    /// 与 `update(offset:...)` 的差别：这里**不看 offset 也不累计**——用户点的是「把路径条还给我」，
    /// 那一刻 offset 很可能还停在上一次滚动的位置。所以只做三件事：清紧凑、清累计、进冷却
    /// （冷却的作用是让紧随其后的那次布局回调不会把它立刻重新收起）。
    mutating func forceExpand(at time: TimeInterval) {
        isCompact = false
        accumulatedDown = 0
        accumulatedUp = 0
        cooldownUntil = time + FFMotionTokens.headerCompactCooldown
    }

    /// 喂一次滚动采样。
    /// - Parameters:
    ///   - offset: 当前滚动距离（取绝对值，向下为正）。
    ///   - maxOffset: 该滚动视图的最大偏移（用于识别底部橡皮筋；未知传 .greatestFiniteMagnitude）。
    ///   - time: 采样时刻（默认 systemUptime，测试可注入）。
    /// - Returns: 本次是否发生了态切换（true 时调用方需要更新卡头）。
    @discardableResult
    mutating func update(offset: CGFloat,
                         maxOffset: CGFloat = .greatestFiniteMagnitude,
                         at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let clamped = max(0, offset)
        // T00b（Plan 07）· 无有效滚动空间的前置判定，**必须排在冷却判断之前**。
        //
        // 真机症状：在长目录下滚把卡头收成 36pt 后，同一张卡切到只有 7 个文件、
        // 根本不能滚动的目录，卡头永久卡死在紧凑态、面包屑路径条再也唤不回来 ——
        // 因为此时 offset 恒为 0，delta 恒为 0，状态机没有任何「向上回看」可累计。
        // 判据：maxOffset ≤ 收起阈值即视为「这条列表没有滚动空间」，那么紧凑态必须
        // 立刻展开（无色冷即无视 0.28s 冷却，否则切目录首帧会被自己的布局回调吃掉），
        // 展开态则清零累计并禁止误收起。
        //
        // 未知 maxOffset 的调用方传 .greatestFiniteMagnitude，此分支不会命中。
        if maxOffset <= FFMotionTokens.headerCompactThresholdPt {
            if isCompact { return expand(at: time) }
            lastOffset = clamped
            accumulatedDown = 0
            accumulatedUp = 0
            return false
        }
        // 冷却期内：只重设基准，不判态（否则会被自己引发的布局回调弹回去）。
        if isCoolingDown(at: time) {
            lastOffset = clamped
            accumulatedDown = 0
            accumulatedUp = 0
            return false
        }

        let delta = clamped - lastOffset
        lastOffset = clamped

        if isCompact {
            // 回顶必展开（不受累计位移与橡皮筋影响）。
            if clamped <= FFMotionTokens.headerExpandTopOffsetPt {
                return expand(at: time)
            }
            // 底部橡皮筋：在最大偏移 4pt 内的微小回弹不算「向上回看」。
            let atBottom = maxOffset - clamped <= 4;
            if delta < 0 && !(atBottom && -delta <= FFMotionTokens.headerExpandUpThresholdPt) {
                accumulatedUp += -delta
            }
            if accumulatedUp >= FFMotionTokens.headerExpandUpThresholdPt {
                return expand(at: time)
            }
            return false
        }

        if delta > 0 {
            accumulatedDown += delta
        }
        if accumulatedDown >= FFMotionTokens.headerCompactThresholdPt,
           clamped > FFMotionTokens.headerCompactThresholdPt {
            return compact(at: time)
        }
        return false
    }

    private mutating func compact(at time: TimeInterval) -> Bool {
        isCompact = true
        accumulatedDown = 0
        accumulatedUp = 0
        cooldownUntil = time + FFMotionTokens.headerCompactCooldown
        return true
    }

    private mutating func expand(at time: TimeInterval) -> Bool {
        isCompact = false
        accumulatedDown = 0
        accumulatedUp = 0
        cooldownUntil = time + FFMotionTokens.headerCompactCooldown
        return true
    }
}
