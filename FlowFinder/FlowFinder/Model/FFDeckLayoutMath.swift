import Foundation
import CoreGraphics

/// v0.8.1 Task 0.2 · 无限卡片流视口锁定与拖回替换纯函数契约（架构文档 §7.2 :320-368）。
///
/// 本文件只做纯计算：不持有视图、不读全局状态。
/// 栏数、卡宽、堆叠露边全部由输入决定，便于单测逐档钉死。

/// 一次布局计算的结果（字段与架构 §7.2 一一对应）。
public struct FFDeckLayoutMetrics: Equatable {
    /// 1 = 单栏，2 = 双栏，3 = 三栏。
    public let visibleCount: Int
    /// 默认 0（用户手动加锁上限 visibleCount - 1）；单栏时强制 = 0。
    public let lockedCount: Int
    /// 全部可见卡片强制等宽，>= minCardWidth。
    public let cardWidth: CGFloat
    /// 左右溢出堆叠卡片总数 = leftCount + rightCount。
    public let stackCount: Int
    /// 左侧平面阴影分层露边宽：0 / 12 / 18 / 24pt。
    public let leftWingWidth: CGFloat
    /// 右侧平面阴影分层露边宽：0 / 12 / 18 / 24pt。
    public let rightWingWidth: CGFloat
}

public enum FFDeckLayoutMath {
    // MARK: - 图 A · 侧边薄纸叠边（2026-12-18 定案）
    /// 叠边最外层的露边宽度：d1 = 12 / d2 = 18 / d3 = 24pt（越深越宽）。
    /// 与 `stackPeekWidth` 同源；这里额外提供「三层叠边在最宽一侧的占位」给布局预留。
    public static let underStackMaxDepth: Int = 3
    /// 三层叠边在**单侧**的占位 = 最外层露边宽 24pt（P0-7）。
    ///
    /// `stackPeekWidth(depth)` 返回的已经是叠边合计露边宽（d1=12 / d2=18 / d3=24）；
    /// 旧实现误把三层各自的露边再相加成 54pt，等于每侧多预留 30pt、白白挤掉可放卡宽。
    public static var underStackMaxSpan: CGFloat {
        stackPeekWidth(underStackMaxDepth)
    }

    /// 图 A 的完整卡窗口容量：只按「每卡 380 + 中缝 10 + 两侧叠边」求解，
    /// 永远不返回「被窗口裁掉半张」的方案 —— 装不下就少给一栏，卡片反而更宽。
    public static func foregroundCapacity(stageWidth: CGFloat,
                                          totalCards: Int,
                                          lockedCount: Int = 0,
                                          singlePane: Bool = false) -> Int {
        guard stageWidth > 1, totalCards > 0 else { return 0 }
        if singlePane { return 1 }
        var capacity = min(maxVisibleCount, max(1, totalCards - lockedCount))
        while capacity > 1 {
            let slots = capacity + lockedCount
            let hidden = max(0, totalCards - slots)
            // 最坏情况：左右两侧都有叠边（总数按 hidden 分配，但预留两侧最宽）。
            let wing = hidden > 0 ? underStackMaxSpan : 0
            let handles = CGFloat(max(0, slots - 1)) * handleWidth
            let raw = (stageWidth - wing * 2 - handles) / CGFloat(slots)
            if raw >= minCardWidth { break }
            capacity -= 1
        }
        return capacity
    }

    /// 三卡门槛（每卡至少卡头中档 450 + 两条 10pt 中缝 = 1370pt）。
    /// 低于它宁可只给两栏，也不让三张卡同时落进「窄档卡头」。
    public static func clampedForegroundCapacity(_ raw: Int, stageWidth: CGFloat) -> Int {
        var fit = max(1, min(maxVisibleCount, raw))
        if fit >= 3, stageWidth < threeColumnMinAvailableWidth { fit = 2 }
        return fit
    }

    /// 主窗口最小宽度硬限（顶栏全图标可见）。
    public static let minWindowWidth: CGFloat = 540
    /// 单卡在极窄舞台上的最小宽度口径（窗口边框与堆叠翼另计）。
    public static let singleCardMinWindowWidth: CGFloat = 460
    /// 主窗口 < 680pt 自动折叠侧边栏。
    public static let sidebarAutoCollapseWidth: CGFloat = 680
    /// 主窗口 <= 860pt 药丸缩回 24×24pt 圆形纯图标。
    public static let pillCompactWindowWidth: CGFloat = 860
    /// 单张卡片 < 520pt 时列表缩减为紧凑列（仅作用于单卡，与窗宽无关）。
    public static let narrowListCardWidth: CGFloat = 520
    /// 单卡宽度硬下限：任何情况下可见卡片都不得窄于此值。
    ///
    /// Plan 10C-R2 · T2（2026-12-09 用户裁定）：300 → **380**。
    /// 300pt 下卡片正文只剩「名称 + 一列截断元信息」，目录卡的文件名被压到十来个字；
    /// 380pt 是「名称 / 大小 / 修改日期」三列都还读得清的下限，也是三栏推导的基数
    /// （见 `threeColumnMinAvailableWidth`）。
    public static let minCardWidth: CGFloat = 380
    /// 相邻卡片之间的宽度拖拽柄（= 中缝宽，也是「卡 ↔ 卡」的目标间距 10pt）。
    public static let handleWidth: CGFloat = 10

    /// 用户可选的卡宽吸附档位（Plan 10C-R2 · T4.1）。
    ///
    /// 中缝拖拽结束（`FFCardDeckStageController.endSeamDrag`）时把结果吸到最近的档位，
    /// 避免用户随手拖出 437.6pt 这种「既不好看也记不住」的宽度。
    /// 三档分别对应：紧凑（380 = 下限）/ 标准（480）/ 宽松（600）。
    public static let preferredCardWidths: [CGFloat] = [380, 480, 600]

    /// 把任意宽度吸附到最近的合法档位；越界钳到 380…600。
    ///
    /// 等距（如 430 距 380 / 480 各 50）时**取较小档**：宁可靠紧凑一档，
    /// 也不要把相邻卡片无谓地压窄 —— 压窄比留白更容易触发列截断。
    public static func snappedCardWidth(_ raw: CGFloat) -> CGFloat {
        guard raw.isFinite else { return minCardWidth }
        let lower = preferredCardWidths.first ?? minCardWidth
        let upper = preferredCardWidths.last ?? minCardWidth
        let clamped = min(max(raw, lower), upper)
        return preferredCardWidths.min { abs($0 - clamped) < abs($1 - clamped) } ?? clamped
    }

    /// 给定可用宽度能放下几个可见槽位（Plan 10C-R2 · T4.2）。
    ///
    /// 公式：`max(1, Int((available + handleWidth) / (minCardWidth + handleWidth)))`。
    /// 推导：n 张卡占 `n × cardW + (n-1) × handle`，要求 `cardW ≥ minCardWidth`，
    /// 解得 `n ≤ (available + handle) / (minCardWidth + handle)`。加 handle 是
    /// 「把最后一个柄也摊进分子」，否则 n=1 的边界会被少算一档。
    ///
    /// 硬上限 `maxVisibleCount`（6）：极端宽屏（如 5K 横屏）不该一口气挂十几个
    /// 真实容器 —— 每槽一位都带一棵完整的 PaneViewModel + FileListView + 底坞，
    /// 再多就不是「看得见」而是「卡顿」。超出上限的卡片照旧进入左右露边堆叠。
    public static func visibleCapacity(available: CGFloat) -> Int {
        guard available.isFinite, available > 0 else { return 1 }
        let raw = Int(((available + handleWidth) / (minCardWidth + handleWidth)).rounded(.down))
        return max(1, min(maxVisibleCount, raw))
    }
    /// 侧边栏宽度（v0.8.1 Task 3.1：220 → 192pt，min 180 / max 280）。
    public static let sidebarWidth: CGFloat = 192
    /// 栏数硬上限（两栏）。
    ///
    /// P2 定稿：主窗真实只有 `leftPaneContainer` + `rightPaneContainer` 两个内容容器，
    /// 3 栏时第 3 张卡没有任何真实内容可接管，只能挂「点按此卡切到该标签」的空壳，
    /// 且 3 卡时露边堆叠完全看不到。上限收到 2 之后：屏幕正中恒为 2 张真内容卡，
    /// 多余卡片自然进入左右 12/18/24pt 平面阴影堆叠露边。
    /// 栏数硬上限（三栏）。
    ///
    /// N03（2026-12-02）取消 P2 的「上限 2」定稿：P2 之所以只给 2 栏，是因为当时主窗
    /// 真实只有 leftPaneContainer + rightPaneContainer 两个内容容器，第 3 张卡只能挂
    /// 「点按此卡切到该标签」的空壳。N03 建了 3 槽动态容器池 panePool，每个槽位都有
    /// 独立的 PaneViewModel / FileListView / FileGridView / ExpandableDetailsBar 与终端
    /// 抽屉，第 3 栏因此能挂真内容会话，上限随之上调到 3。
    ///
    /// 图 A 定案（P0-8）：前景最多同时完整显示 3 张卡片（窄窗 1、标准 2、宽屏 3）。
    ///
    /// 旧实现写死 6 槽：宽屏（≥1700pt）会挂出第 4～6 张前景卡，其中第三～四槽容器在
    /// 深色模式下仍是创建当刻的浅色底快照（整块惨白）。现在 `visibleCapacity` /
    /// `columnCount` / `foregroundCapacity` 等一律以本值为硬上限，超出的卡片进入左右薄纸叠边。
    public static let maxVisibleCount: Int = 4

    // MARK: - W8-2（P0 · 栏数引擎）：显式栏数模式

    /// 窗口宽度允许的**最大栏数**（纯几何容量，与用户意图无关）。
    ///
    /// **W8-2 口径**：`clamp(floor((available + handle) / (380 + handle)), 1, 4)`。
    ///
    /// 为什么加 `handle` 再除：n 栏共占 `n*card + (n-1)*handle`，它等价于
    /// `(available + handle) >= n*(card+handle)`，一次除法就能解出容量且不会因
    /// 「少扣一个柄」把最后一栏顶到窗口外（旧 `threeColumnMinAvailableWidth` 就是为
    /// 了掩盖这个偏差才把门槛抬到 1370）。
    ///
    /// 上限硬钳 **4**（W8-1 的物理容器池也只有 4 槽）。
    public static func maxAllowedColumns(availableWidth: CGFloat) -> Int {
        guard availableWidth > 0 else { return 1 }
        let raw = Int(floor((availableWidth + handleWidth) / (minCardWidth + handleWidth)))
        return max(1, min(4, raw))
    }

    /// 由「用户意图栏数」与「几何容量」共同决定**实际可见栏数**。
    ///
    /// **W8-2**：不再按窗宽自动升栏 —— `targetColumns` 是用户显式选择（默认 1），
    /// 系统只负责把它夹到「装得下」与「卡够用」两个约束里。
    public static func effectiveVisibleColumns(targetColumns: Int,
                                               availableWidth: CGFloat,
                                               totalCards: Int) -> Int {
        let capacity = maxAllowedColumns(availableWidth: availableWidth)
        let byCards = max(1, totalCards)
        return max(1, min(targetColumns, capacity, byCards, 4))
    }

    /// 全卡**绝对等宽**的卡宽（W8-2 第 4 条与 W8-3 同步缩窗共用同一公式）。
    public static func equalCardWidth(stageWidth: CGFloat,
                                      visibleCount: Int,
                                      leftWing: CGFloat = 0,
                                      rightWing: CGFloat = 0) -> CGFloat {
        let n = max(1, visibleCount)
        let usable = stageWidth - leftWing - rightWing - CGFloat(n - 1) * handleWidth
        return max(minCardWidth, usable / CGFloat(n))
    }

    /// 进入三栏所需的可用宽度下限（不含侧栏）。
    ///
    /// Plan 10C-R2 · T2.2 修正（首版按 `minCardWidth` 推导成 1160，实测有行为回归）：
    ///
    /// **推导必须用「卡头中档下限」，不是「卡宽硬下限」**：
    ///   三栏 = 3 × `FFCardHeaderTier.midThreshold`(450) + 2 × 柄(10) = **1370pt**。
    ///
    /// 为什么不能用 380 推：`FFCardHeaderTier` 的窄档是 < 450pt，落进窄档后卡头只留
    /// 一枚「更多」、文件夹操作簇整簇退场、列表三列压缩 —— 那正是本轮 T2 要杜绝的
    /// 「窄卡下列表列头、卡头按钮挤压错位」。
    /// 用 1160 时：1400pt 窗 + 侧栏 → 舞台 1184 → 判成三栏 → 每卡 388pt → **全部落进窄档**，
    /// 四钮折叠（实测 `FFSpecialCardsAndPluginsSmokeTests` 三条断言当场红）。
    ///
    /// 380 仍是「卡宽硬下限」：双栏 / 单栏在窄窗下允许降到 380（那时是用户主动缩窗，
    /// 且双栏每卡 380 只出现在 790pt 可用宽，属于物理极限），但它不该被用来**制造**窄卡。
    /// 显示 192pt 侧栏时对应窗宽门槛 1562pt。
    public static let threeColumnMinAvailableWidth: CGFloat = 1370

    /// 0/1/2/3+ 张堆叠时的纤细露边宽。
    public static func stackPeekWidth(_ count: Int) -> CGFloat {
        switch count {
        case ...0: return 0
        case 1: return 12
        case 2: return 18
        default: return 24
        }
    }

    /// 可用画布宽度：侧边栏可见时扣掉 192pt。
    public static func availableWidth(windowWidth: CGFloat, sidebarVisible: Bool) -> CGFloat {
        max(0, windowWidth - (sidebarVisible ? sidebarWidth : 0))
    }

    /// 由窗宽推导栏数：可用宽度 / 最小卡宽向下取整，钳在 1…maxVisibleCount。
    ///
    /// 必须把相邻卡之间的拖拽柄（`handleWidth`）先扣掉：n 张卡共占 `n * cardWidth + (n-1) * handle`，
    /// 只按 `available / minCardWidth` 取整会算出「看着放得下、实际多出 (n-1) 个柄」的栏数，
    /// 最后一张卡便被顶到窗口右沿之外（1400pt 三栏实测溢出 20pt，设置卡输入框右端被切）。
    public static func columnCount(windowWidth: CGFloat,
                                   sidebarVisible: Bool,
                                   preferredCardW: CGFloat = 0) -> Int {
        let available = availableWidth(windowWidth: windowWidth, sidebarVisible: sidebarVisible)
        guard available > 0 else { return 1 }
        // Wave 3 · W3-2.3：偏好宽度优先决定期望栏数。
        //
        // 推导：n 栏时每卡宽 = (available - (n-1)*柄) / n，取其 ≥ 偏好宽度的最大 n。
        // 这三道闸任一不满足都会退栏 —— 偏好值只表达「用户想多宽」，不能越权压窄。
        //   · `minCardWidth`（380）硬下限：退到跌破它时再退一栏；
        //   · `maxVisibleCount`（6）硬上限；
        //   · 三栏另有的 1370pt 门槛（卡头中档推导，见 `threeColumnMinAvailableWidth`）。
        if preferredCardW > 0 {
            var want = 1
            var n = 1
            while n < maxVisibleCount {
                let candidate = cardWidth(available: available, visibleCount: n + 1)
                if candidate >= preferredCardW - 0.5 { want = n + 1 } else { break }
                n += 1
            }
            // 偏好可能把栏数推到「每卡跌破下限」的位置，这里统一走下面那条钳位循环。
            return Self.clampedColumns(fit: want, available: available)
        }
        // Plan 10C-R2 · T4.2：栏数不再写死上限 3，改由 `visibleCapacity` 按
        // 「每卡 minCardWidth + 柄」动态解（内部已含 6 槽硬上限）。
        var fit = visibleCapacity(available: available)
        return Self.clampedColumns(fit: fit, available: available)
    }

    /// 栏数钳位（两条路径共用，避免口径漂移）。
    ///
    /// 依次执行：三栏门槛 → 逐栏回退到「每卡宽 ≥ `minCardWidth`」→ 收进 1…`maxVisibleCount`。
    static func clampedColumns(fit rawFit: Int, available: CGFloat) -> Int {
        var fit = max(1, min(maxVisibleCount, rawFit))
        // 三栏另有更严的可用宽度门槛（每卡 ≥450 卡头中档 + 2 条柄 = 1370）。
        if fit >= 3, available < threeColumnMinAvailableWidth { fit = 2 }
        // 扣掉柄之后若卡宽仍跌破 minCardWidth，就少给一栏，而不是让卡片越界。
        while fit > 1 {
            let width = (available - CGFloat(fit - 1) * handleWidth) / CGFloat(fit)
            if width >= minCardWidth { break }
            fit -= 1
        }
        return fit
    }

    /// 栏数与卡宽的联合解：卡宽 = (可用宽度 - 拖拽柄总宽) / 栏数。
    ///
    /// `compute` 与测试共用这一条，避免「栏数按不含柄算、卡宽按含柄算」两处口径漂移。
    public static func cardWidth(available: CGFloat, visibleCount: Int) -> CGFloat {
        guard visibleCount > 0 else { return max(0, available) }
        let handles = CGFloat(visibleCount - 1) * handleWidth
        return max(0, (available - handles) / CGFloat(visibleCount))
    }

    /// 主计算入口。
    ///
    /// - Parameters:
    ///   - windowWidth: 主窗口内容宽度（不含标题栏）。
    ///   - sidebarVisible: 侧边栏是否可见；可见时可用宽度扣掉 192pt。
    ///   - preferredCardW: 用户偏好的卡宽。架构 §7.2 的签名保留该形参，
    ///     但栏数只由「可用宽度 / 300pt 下限」决定——偏好值不得把卡片压到 300pt 以下，
    ///     也不得因为偏好值大就强行少给一栏（否则 820pt 窗宽会被压成单栏）。
    ///     它留给上层做「用户手拖后的宽度记忆」，不参与本纯函数的栏数判定。
    ///   - totalCards: 卡片总数；不足栏数时 visibleCount 随之收缩。
    ///   - userPinnedCount: 用户手动加锁的卡片数；钳到 visibleCount - 1，单栏强制 0。
    ///   - singlePane: 专注单栏模式（Plan 10C-R2 · T3）。
    ///
    /// Plan 10C-R2 · T3.1：`singlePane == true` 时**强制** visibleCount = 1、
    /// lockedCount = 0，卡宽 = 全部可用宽度（单卡没有中缝，不扣柄）。
    /// 这是「专注单栏」的唯一几何真源 —— 旧实现只是把双栏窗口缩窄，
    /// 单卡永远只占一半舞台，右侧留出一块空台。
    /// - Parameter targetColumns: **W9-2**：用户显式选择的栏数（`nil` 时退回旧的按宽推导）。
    ///   传入后一律走 `effectiveVisibleColumns`（意图 ∩ 容量 ∩ 卡数），**彻底禁止**
    ///   按窗宽自动升栏超过它 —— 那是「我只想单栏，窗口一变宽就自己拆成三栏」的根源。
    public static func compute(windowWidth: CGFloat,
                               sidebarVisible: Bool,
                               preferredCardW: CGFloat,
                               totalCards: Int,
                               userPinnedCount: Int = 0,
                               singlePane: Bool = false,
                               targetColumns: Int? = nil) -> FFDeckLayoutMetrics {
        let available = availableWidth(windowWidth: windowWidth, sidebarVisible: sidebarVisible)
        // Wave 3 · W3-2.3（Mode 1 尺寸体系）：`preferredCardW` 正式生效。
        //
        // 旧实现把它 `_ =` 掉了（架构 §7.2 的形参保留但不用），于是用户拖中缝
        // 得到的宽度记不住、下次布局又被按「可用宽度均分」算回去 ——
        // 真机表现就是「拖完松手，宽度弹回」。
        //
        // 现在的口径：偏好宽度决定**期望栏数**，最终仍需过三道闸
        // （`minCardWidth` 硬下限 / `maxVisibleCount` 硬上限 / 真实卡片数）。
        // 单栏态忽略偏好（单卡恒铺满，没有「几栏」可言）。
        // **W9-2.1**：显式栏数优先。传入 `targetColumns` 时不再让窗宽扩大栏数。
        let columns: Int
        if singlePane {
            columns = 1
        } else if let targetColumns {
            columns = effectiveVisibleColumns(targetColumns: targetColumns,
                                              availableWidth: available,
                                              totalCards: totalCards)
        } else {
            columns = columnCount(windowWidth: windowWidth,
                                  sidebarVisible: sidebarVisible,
                                  preferredCardW: preferredCardW)
        }

        let visibleCount = max(0, min(columns, max(0, totalCards)))
        let cardWidth = Self.cardWidth(available: available, visibleCount: visibleCount)
        // 单栏（含专注单栏）没有「左侧可固定」的位置，锁区恒为空。
        let lockedCap = max(0, visibleCount - 1)
        let lockedCount = (singlePane || visibleCount <= 1)
            ? 0
            : min(max(0, userPinnedCount), lockedCap)
        let stackCount = max(0, totalCards - visibleCount)
        let wing = stackPeekWidth(stackCount)

        return FFDeckLayoutMetrics(visibleCount: visibleCount,
                                   lockedCount: lockedCount,
                                   cardWidth: cardWidth,
                                   stackCount: stackCount,
                                   leftWingWidth: wing,
                                   rightWingWidth: wing)
    }

    // MARK: - Wave 3 · W3-2.3：比例吸附（Mode 1 尺寸体系）

    /// 吸附目标档位：1 / 2 / 3 / 4 等分。
    ///
    /// 为什么是这四个：它们正好对应「铺满 / 对半 / 三栏 / 四栏」这四种用户真的会想要的排布。
    /// 5 等分以上每卡已逼近 380pt 下限，再细分就落进卡头窄档，吸附过去反而更难用。
    public static let snapRatioColumns: [Int] = [1, 2, 3, 4]

    /// 把用户拖出来的原始卡宽吸附到最近的等分档。
    ///
    /// - Parameters:
    ///   - rawWidth: 拖拽过程中算出的卡宽（未吸附）。
    ///   - available: 舞台可用宽度（不含侧栏）。
    ///   - tolerance: 吸附容差（pt）。进入某个档位的 ±tolerance 区间即吸附。
    /// - Returns: 吸附后的宽度，以及命中的栏数（未命中任何档位时为 nil）。
    ///
    /// 三条纪律：
    ///   1. **容差只在「接近等分」时生效**：一旦命中就返回该档的精确卡宽，
    ///      拖出来的 437.6 这种值不会落进布局；
    ///   2. **越界钳到 `minCardWidth`**：吸附目标本身若小于硬下限（如超窄舞台下的 4 等分），
    ///      返回下限宽度并报告 nil —— 宁可让卡片宽一点，也不让它跌破可用阈值；
    ///   3. **容差判定用「与目标卡宽的差」**，不是「与目标栏数的差」——
    ///      栏数是离散量，直接用宽度差才与用户手感一致。
    public static func snappedRatioCardWidth(rawWidth: CGFloat,
                                             available: CGFloat,
                                             tolerance: CGFloat = 14) -> (width: CGFloat, snappedColumns: Int?) {
        guard available.isFinite, available > 0, rawWidth.isFinite, rawWidth > 0 else {
            return (max(0, rawWidth.isFinite ? rawWidth : 0), nil)
        }
        // 逐档算目标宽度，取「宽度差最小且落在容差内」的那一档。
        var best: (width: CGFloat, columns: Int, delta: CGFloat)?
        for columns in snapRatioColumns {
            // 该档放不下（每卡跌破硬下限）就不作为吸附目标。
            let target = cardWidth(available: available, visibleCount: columns)
            guard target >= minCardWidth - 0.5 else { continue }
            let delta = abs(rawWidth - target)
            if delta <= tolerance, best == nil || delta < best!.delta {
                best = (target, columns, delta)
            }
        }
        if let best {
            return (best.width, best.columns)
        }
        // 未命中任何档位：原样返回，但仍钳到硬下限之上。
        return (max(rawWidth, minCardWidth), nil)
    }

    /// 独立窗口拖回主窗口时的唯一合法数组变换：
    /// 自动替换首个非锁状态的可见卡片（index = lockedCount），
    /// 原卡片退入堆叠首层（index = visibleCount）。
    ///
    /// 卡片数不足以填满可见位时直接追加（返回追加后的下标）。
    @discardableResult
    public static func redock<T>(incoming card: T,
                                 into cards: inout [T],
                                 metrics: FFDeckLayoutMetrics) -> Int {
        guard cards.count > metrics.visibleCount else {
            cards.append(card)
            return cards.count - 1
        }
        let targetSlot = min(max(0, metrics.lockedCount), cards.count - 1)
        let displaced = cards[targetSlot]
        cards[targetSlot] = card
        cards.insert(displaced, at: min(metrics.visibleCount, cards.count))
        return targetSlot
    }
}
