import SwiftUI
import AppKit

/// 1126 计划 T10 · 药丸指示条的 SwiftUI 液态玻璃实现。
///
/// 为什么重做：AppKit 版每枚药丸是独立的 `NSView` + 手绘圆角底 + 手绘视口外框，
/// 相邻药丸之间永远有缝、玻璃不会融合、焦点高亮是一块硬描边。
/// macOS 26 的 `GlassEffectContainer` 让相邻玻璃自动融成一体，这才是 Finder 顶栏的观感。
///
/// 分工（P4 绞杀者薄壳）：
/// - **本文件**：纯几何 `FFPillRailLayout` + 自适应宽度 + 锁区分段 + SwiftUI 渲染 + 手势。
/// - `FFPillRailHostingView`：AppKit 壳，负责把手势的轨道本地坐标换成屏幕坐标、
///   把滚轮事件喂回来，并把「当前布局」吐给落点几何（`MainWindowController+DockOverlays`）。
/// - `FFPillRailView`：对外保留全部旧 API（回调 / 测试钩子），内部只做转发。

// MARK: - 纯几何

/// 药丸轨道的唯一几何真源。
///
/// SwiftUI 用它排布，AppKit 壳用同一份结果回答「某枚药丸在哪」（拖文件落点判定），
/// 两条路径绝不各算一套——否则拖放落点会和肉眼看到的药丸错开。
struct FFPillRailLayout: Equatable {
    /// 每枚药丸在轨道坐标系里的矩形（顺序与传入的 pills 一致）。
    var pillFrames: [CGRect] = []
    /// 每枚药丸的最终宽度（自适应收缩后的真值，SwiftUI 与命中层共用）。
    var pillWidths: [CGFloat] = []
    /// 共享视口外框**分段**：每段只包住连续的一段 `isVisibleCard == true` 药丸。
    ///
    /// 为什么必须分段：2026-11-27 用户指出「外框吞入 3+ 枚药丸」。原实现
    /// 对全部可见药丸无脑 `union`，只要序列里出现 [可见, 隐藏, 隐藏, 可见]，
    /// 两个可见药丸之间的隐藏药丸就被外框一并框了进去（外框把不可见卡也框在内，
    /// 视觉上等于宣称它们正在屏幕上）。设计稿 renderTopbar() 的 inFrame 逻辑本来就是
    /// 「遇到不可见就封口当前框」，这里与它 100% 对齐。
    var viewportFrames: [CGRect] = []
    /// 锁定卡（`isLocked`）连续段的分框：锁定卡靠左且单独一枚 `Capsule` 描边框。
    var lockedGroupFrames: [CGRect] = []

    /// 兼容旧调用：无可见段时 nil。**只用于单段场景**（旧测试/日志）。
    var viewportFrame: CGRect? { viewportFrames.first }
    /// 末尾 ⊕ 新建钮的矩形。
    var addFrame: CGRect = .zero
    /// 内容总宽（含内边距与 ⊕），用于判定是否需要横向滚动。
    var contentWidth: CGFloat = FFPillRailMath.railPaddingH * 2


    /// 锁区分框相对药丸的外扩量。比视口外框（3/2）再大一档，两层框同时出现时不会重合。
    static let lockGroupPaddingH: CGFloat = 4
    static let lockGroupPaddingV: CGFloat = 3

    /// 计算轨道布局。
    ///
    /// - Parameters:
    ///   - availableWidth: 轨道可用宽度（`FFPillRailView.bounds.width`）。**默认 0 = 不收缩**，
    ///     与旧行为逐点一致；传入真实宽度后按 Chrome 式「可用宽度 / 卡数」自适应收缩。
    ///   - expandedPillID: 悬停展开的那枚药丸（临时占 `maxPillWidth`，其余等量收缩）。
    static func compute(pills: [FFPillSpec],
                        compact: Bool,
                        railHeight: CGFloat,
                        scrollOffset: CGFloat = 0,
                        availableWidth: CGFloat = 0,
                        expandedPillID: String? = nil,
                        lockedPillWidths: [String: CGFloat]? = nil,
                        dotDiameter: CGFloat = FFPillRailMath.compactDiameter,
                        dotGap: CGFloat = FFPillRailMath.pillGap,
                        showsAddButton: Bool = true) -> FFPillRailLayout {
        var layout = FFPillRailLayout()
        let effectiveGap = compact ? dotGap : FFPillRailMath.pillGap
        let pillHeight = compact ? dotDiameter : FFPillRailMath.pillHeight
        let y = (railHeight - pillHeight) / 2
        var x = FFPillRailMath.railPaddingH - scrollOffset
        // 当前正在累积的那一段外框；遇到不可见药丸立刻封口进 viewportFrames。
        var openSegment: CGRect?
        // 锁定卡连续段（同样按「连续」封口，离散的锁卡各自成框）。
        var openLockedSegment: CGRect?

        var widths = FFPillRailAdaptiveWidth.widths(pills: pills,
                                                    compact: compact,
                                                    availableWidth: availableWidth,
                                                    expandedPillID: expandedPillID,
                                                    lockedPillWidths: lockedPillWidths,
                                                    dotDiameter: dotDiameter,
                                                    dotGap: dotGap,
                                                    showsAddButton: showsAddButton)
        // 兜底约束：任何阶段每枚宽 + 间距 + 新建钮 + 左右内边距都不得超过轨道可用宽，
        // 避免极端过渡帧把最后一个按钮或 ⊕ 挤出轨道，引发按钮与邻卡重叠。
        // 非紧凑布局且总自然/响应宽超出可用预算时，仅对「响应式且非强迫点态」收口；
        // 紧凑态必须保留圆点直径（14pt~24pt），由宿主滚动窗口承载，不能反压成 0 宽。
        if availableWidth > 1, !pills.isEmpty, !compact {
            let gap = effectiveGap
            let addReserve = showsAddButton ? FFPillRailMath.compactDiameter + 12 : 0
            let fixed = FFPillRailMath.railPaddingH * 2 + addReserve + gap * CGFloat(max(0, pills.count - 1))
            let totalPills = widths.reduce(0, +)
            let budget = max(0, availableWidth - fixed)
            if totalPills > budget + 0.01, totalPills > 0, availableWidth >= fixed {
                let ratio = max(0, budget) / totalPills
                // 021：连续曲线不再设 56pt 硬下限；按预算等比例平滑收口，绝不制造 56→24 断崖。
                widths = widths.map { $0 * ratio }
            }
        }
        for (index, spec) in pills.enumerated() {
            let width = widths.indices.contains(index) ? widths[index] : FFPillRailMath.pillWidth(for: spec, compact: compact)
            // Wave 4C · W4C-9 #2：**蓝框（视口）只包未锁的可见卡**。
            //
            // 旧实现把已锁的可见卡同时算进 `viewportFrames` 与 `lockedGroupFrames`，
            // 两条圆角胶囊描边叠在一起 —— 真机上就是一枚橙框与一枚蓝框互相咬边。
            // 现在：锁卡与不可见卡一样**封口当前蓝段**，橙框只包锁卡，两者完全不重叠。
            let belongsToViewport = spec.isVisibleCard && !spec.isLocked
            if belongsToViewport {
                let piece = CGRect(x: x - FFPillRailMath.framePaddingH,
                                    y: y - FFPillRailMath.framePaddingV,
                                    width: width + FFPillRailMath.framePaddingH * 2,
                                    height: pillHeight + FFPillRailMath.framePaddingV * 2)
                openSegment = openSegment.map { $0.union(piece) } ?? piece
            } else if let segment = openSegment {
                // 不可见卡 / 已锁卡都是段边界：绝不允许外框跨过它去合并后面的可见卡。
                layout.viewportFrames.append(segment)
                openSegment = nil
            }
            // 锁定卡左置独立分框：`[锁, 锁, 未锁, 锁]` 会得到两段（0-1 与 3）。
            if spec.isLocked, !compact {
                let piece = CGRect(x: x - FFPillRailLayout.lockGroupPaddingH,
                                    y: y - FFPillRailLayout.lockGroupPaddingV,
                                    width: width + FFPillRailLayout.lockGroupPaddingH * 2,
                                    height: pillHeight + FFPillRailLayout.lockGroupPaddingV * 2)
                openLockedSegment = openLockedSegment.map { $0.union(piece) } ?? piece
            } else if let segment = openLockedSegment {
                layout.lockedGroupFrames.append(segment)
                openLockedSegment = nil
            }
            layout.pillFrames.append(CGRect(x: x, y: y, width: width, height: pillHeight))
            layout.pillWidths.append(width)
            x += width + effectiveGap
        }

        if let last = openSegment { layout.viewportFrames.append(last) }
        if let lastLocked = openLockedSegment { layout.lockedGroupFrames.append(lastLocked) }

        let addDiameter = FFPillRailMath.compactDiameter
        if showsAddButton {
            let preferredAddX = pills.isEmpty ? FFPillRailMath.railPaddingH : x + 6 - effectiveGap
            let addX: CGFloat = availableWidth > 1
                ? min(preferredAddX, max(FFPillRailMath.railPaddingH, availableWidth - FFPillRailMath.railPaddingH - addDiameter))
                : preferredAddX
            layout.addFrame = CGRect(x: addX,
                                     y: (railHeight - addDiameter) / 2,
                                     width: addDiameter,
                                     height: addDiameter)
        } else {
            layout.addFrame = .zero
        }

        var total = FFPillRailMath.railPaddingH * 2
        total += layout.pillFrames.reduce(0) { $0 + $1.width }
        total += effectiveGap * CGFloat(max(0, pills.count - 1))
        if showsAddButton { total += addDiameter + 12 }
        layout.contentWidth = total
        return layout
    }
}

// MARK: - Chrome 式自适应药丸宽度

/// 药丸宽度随卡数平滑收缩的唯一算法（纯函数，可单测）。
///
/// 为什么需要它：旧实现每枚药丸恒按「标题真实宽」定宽，卡片一多总宽就超过轨道，
/// 于是只能整条退回 24pt 圆形图标（`shouldCompact`）——用户失去了全部标题，
/// 而 Chrome 的做法是「先压缩，不够才退化成图标」。
///
/// 口径：
/// - 目标宽 = clamp((可用宽度 - 固定占用 - 间隙) / 卡数, minPillWidth, maxPillWidth)；
/// - 每枚最终宽 = `min(自然宽, 目标宽)`：**短标题不被拉长**（避免大片空白），
///   长标题则被压缩到目标宽并截断成「…」；
/// - 悬停展开的那枚临时占 `maxPillWidth`，其余按剩余空间等量收缩；
/// - 紧凑态 / 未传可用宽度时一律返回自然宽 —— 与旧行为逐点一致。
enum FFPillRailAdaptiveWidth {

    /// 最小药丸宽（图标槽 18 + 内边距 16 + 两个汉字 ≈ 56）。再窄就无法辨认。
    /// 药丸最小宽（Wave 4C · W4C-9 #1：**56 → 84**）。
    ///
    /// 56pt 时固定装饰已占 `iconSlot(18) + horizontalPadding(8) + titleGap(5) + lock/close(20)`
    /// = 51pt，只剩 5pt 给标题 —— 2 个汉字的「桌面」直接被截成 `…`。
    /// 84pt 留出 33pt 给 2–3 个汉字，彻底杜绝两字目录被压成省略号。
    static let minPillWidth: CGFloat = 84
    /// 最大药丸宽（悬停展开上限）。超过它就只是拖长的空白。
    static let maxPillWidth: CGFloat = 180
    /// 宽度变化的平滑时长（SwiftUI `.smooth(duration:)`）。
    static let widthAnimationDuration: Double = 0.22

    /// 单枚目标宽（未考虑「短标题不拉长」）。
    static func targetWidth(availableWidth: CGFloat, pillCount: Int) -> CGFloat {
        guard pillCount > 0, availableWidth > 1 else { return maxPillWidth }
        let reserved = FFPillRailMath.railPaddingH * 2
            + FFPillRailMath.compactDiameter + FFPillRailMath.pillGap * 2
            + FFPillRailMath.pillGap * CGFloat(max(0, pillCount - 1))
        let room = max(0, availableWidth - reserved)
        let perPill = room / CGFloat(pillCount)
        return min(maxPillWidth, max(minPillWidth, perPill))
    }

    /// 每枚药丸的最终宽度（顺序与 pills 一致）。
    static func widths(pills: [FFPillSpec],
                       compact: Bool,
                       availableWidth: CGFloat,
                       expandedPillID: String?,
                       lockedPillWidths: [String: CGFloat]? = nil,
                       dotDiameter: CGFloat = FFPillRailMath.compactDiameter,
                       dotGap: CGFloat = FFPillRailMath.pillGap,
                       showsAddButton: Bool = true) -> [CGFloat] {
        let natural = pills.map { FFPillRailMath.pillWidth(for: $0, compact: compact) }
        if compact { return Array(repeating: dotDiameter, count: pills.count) }
        guard availableWidth > 1, !pills.isEmpty else { return natural }
        // Chrome 式关闭锁宽：仅非紧凑态生效，已锁定药丸绝不比当下自然宽更宽。
        // 无 `×` 的短标题与未命中 id 保持原样，不为了填满预算而拉长。
        if let lockedPillWidths, !lockedPillWidths.isEmpty {
            let frozenWidths = pills.enumerated().map { index, spec in
                if let frozen = lockedPillWidths[spec.id] {
                    return min(frozen, min(natural[index], maxPillWidth))
                }
                return min(natural[index], maxPillWidth)
            }
            // 关闭后剩余胶囊也不得越出轨道；R3 胶囊下限 56pt。
            let gap = FFPillRailMath.pillGap
            let addReserve = showsAddButton ? FFPillRailMath.compactDiameter + FFPillRailMath.pillGap * 2 : 0
            let room = max(0, availableWidth - FFPillRailMath.railPaddingH * 2 - addReserve - gap * CGFloat(max(0, pills.count - 1)))
            let total = frozenWidths.reduce(0, +)
            if total > room + 0.01, total > 0 {
                // 连续收缩：按实际预算收口，绝不溢出。
                let per = max(0, min(maxPillWidth, room / CGFloat(pills.count)))
                return frozenWidths.map { min($0, per) }
            }
            return frozenWidths
        }
        // **W5-0.3**：悬停药丸的真实所需宽 = 自然宽 + （若会临时出现 `×`）22pt 槽位。
        //
        // 旧实现漏算这 22pt：悬停一枚**非焦点、未锁、可关**的药丸时，SwiftUI 会在它
        // 尾部临时画一个 `×`，但预算里没给这块空间，于是把邻居挤到省略号，
        // 同时自己也可能被压成 `...`。
        let expandedIndexEarly = expandedPillID.flatMap { id in pills.firstIndex { $0.id == id } }
        let expandedWidth: CGFloat? = expandedIndexEarly.map { idx in
            let spec = pills[idx]
            let extraClose: CGFloat = (!spec.isFocused && !spec.isLocked && spec.canClose) ? 22 : 0
            return min(maxPillWidth, max(minPillWidth, natural[idx] + extraClose))
        }
        let reserved = FFPillRailMath.railPaddingH * 2
            + (showsAddButton ? FFPillRailMath.compactDiameter + FFPillRailMath.pillGap * 2 : 0)
            + FFPillRailMath.pillGap * CGFloat(max(0, pills.count - 1))
        let room = max(0, availableWidth - reserved)
        let expandedIndex = expandedIndexEarly
        let capped = natural.map { min($0, maxPillWidth) }
        // 运行时恒走这里（expandedPillID == nil）：胶囊可在 180 → 68 → 56pt
        // 连续收缩，短标题不拉长；显式展开分支原样保留，供既有纯函数契约使用。
        if expandedIndex == nil {
            // 唯一宽度求解器：180 → 68 → 48 → 28 → 24 → 14 连续单调曲线。
            let perPill = max(0, min(maxPillWidth, room / CGFloat(pills.count)))
            if perPill >= FFPillRailResponsivePlan.readableCapsuleFloor {
                guard capped.reduce(0, +) > room + 0.5 else { return capped }
                return capped.map { min(max($0, FFPillRailResponsivePlan.readableCapsuleFloor), perPill) }
            }
            return capped.map { min($0, perPill) }
        }
        let budget: CGFloat = {
            guard let expandedWidth else {
                return min(maxPillWidth, max(minPillWidth, room / CGFloat(pills.count)))
            }
            let restCount = CGFloat(max(1, pills.count - 1))
            // **W5-0.3**：扣的是**真实** `expandedWidth`，不是硬编码 180。
            //
            // 旧实现从 `room` 直接减 `maxPillWidth`(180)：即便 `docs` 只需要 ~90pt，
            // 也白白饿死其余四枚药丸 —— 实测 520pt 轨道下 `"工作区"` 被压成 `"工..."`。
            return min(maxPillWidth, max(minPillWidth, max(0, room - expandedWidth) / restCount))
        }()
        // 是否真的需要压缩：所有药丸都取自然宽（并封顶 maxPillWidth）后仍装不下时才算。
        // 装得下就保持自然宽 —— 短标题被拉长只会换出一片空白，反而更难扫视。
        let needsShrink = capped.reduce(0, +) > room + 0.5 || expandedIndex != nil
        let floor = needsShrink ? minPillWidth : 0
        return natural.enumerated().map { index, naturalWidth in
            if index == expandedIndex {
                // 展开：取**含 `×` 槽位**的真实所需宽（`expandedWidth` 已夹在 [min, max] 内）。
                // 不再无条件撑到 180 —— 悬停本该「让我看清标题」，而不是「制造留白」。
                return expandedWidth ?? min(naturalWidth, maxPillWidth)
            }
            let capped = min(naturalWidth, maxPillWidth)
            guard needsShrink else { return capped }
            return min(max(capped, floor), max(budget, floor))
        }
    }

    /// 全部药丸按 `minPillWidth` 收缩后是否仍装得下。
    ///
    /// 用途：紧凑判定。旧口径「装不下自然宽 → 整条退回 24pt 圆形图标」在卡片一多时
    /// 直接把所有标题抹掉；Chrome 的做法是先压到下限，只有连下限都装不下才退化。
    /// 这个函数就是「下限是否装得下」的唯一判据。
    static func fitsAtMinimumWidth(availableWidth: CGFloat, pillCount: Int) -> Bool {
        guard availableWidth > 1, pillCount > 0 else { return true }
        let reserved = FFPillRailMath.railPaddingH * 2
            + FFPillRailMath.compactDiameter + FFPillRailMath.pillGap * 2
            + FFPillRailMath.pillGap * CGFloat(max(0, pillCount - 1))
        return minPillWidth * CGFloat(pillCount) + reserved <= availableWidth + 0.5
    }
    /// 悬停展开时每枚药丸的宽度数组（供测试与诊断）。
    static func expandedWidths(pills: [FFPillSpec], expandedPillID: String) -> [CGFloat] {
        widths(pills: pills, compact: false, availableWidth: 0, expandedPillID: expandedPillID)
    }
}

// MARK: - 单栏视口 / 锁卡左置的规格归一

/// 药丸规格的归一化（单栏只框一张卡、锁卡靠左连续）。
///
/// 为什么在规格层做而不是在几何层做：几何必须与命中层逐点一致，
/// 命中层按 `pills` 的**下标**取 frame（`FFPillRailView.layout`），
/// 几何侧重排会让「第 i 个命中视图」拿到别的药丸的框。所以顺序与可见性
/// 一律在灌入前改好，几何只负责排布。
enum FFPillRailVisibility {

    /// 锁卡稳定前置：已锁的卡连续排在左侧，未锁卡保持原相对次序紧随其后。
    static func lockedFirst(_ pills: [FFPillSpec]) -> [FFPillSpec] {
        guard pills.contains(where: { $0.isLocked }) else { return pills }
        let locked = pills.filter { $0.isLocked }
        let unlocked = pills.filter { !$0.isLocked }
        // 已经合规就不动（避免无谓的重排与 SwiftUI 重灌）。
        if locked.count + unlocked.count == pills.count,
           zip(pills, locked + unlocked).allSatisfy({ $0.id == $1.id }) {
            return pills
        }
        return locked + unlocked
    }

    /// 单栏模式：视口外框只框当前这一张卡（焦点卡），其余药丸全部取消可见标记。
    static func limitedToFocusedCard(_ pills: [FFPillSpec]) -> [FFPillSpec] {
        guard !pills.isEmpty else { return pills }
        // 焦点优先；焦点缺失（首帧 / 装配期）时退回第一枚已标记可见的卡，再退回第一枚。
        let targetID = pills.first(where: { $0.isFocused && $0.isVisibleCard })?.id
            ?? pills.first(where: { $0.isFocused })?.id
            ?? pills.first(where: { $0.isVisibleCard })?.id
            ?? pills.first?.id
        guard let targetID else { return pills }
        return pills.map { spec in
            var copy = spec
            copy.isVisibleCard = (spec.id == targetID)
            return copy
        }
    }

    /// 归一化入口：先锁卡左置，再按单双栏决定可见段。
    ///
    /// 注意 `isVisibleCard` 只影响**外框画在哪**，不影响药丸是否需要显示 ——
    /// 所有卡片始终各有一枚药丸（那是切卡的唯一入口）。单栏模式只是把外框收成
    /// 一段，框住当前这一张卡。
    static func normalize(_ pills: [FFPillSpec], singlePane: Bool) -> [FFPillSpec] {
        let ordered = lockedFirst(pills)
        return singlePane ? limitedToFocusedCard(ordered) : ordered
    }

    /// 当前焦点卡在药丸序列里的下标（`nil` = 没有焦点）。
    static func focusedIndex(in pills: [FFPillSpec]) -> Int? {
        pills.firstIndex { $0.isFocused }
    }
}

// MARK: - 02-A · 单调五阶窄窗自适应（纯函数）

/// 021：胶囊密度态。tightCapsule 是 28..<48pt 的连续中间态（零跳变）。
enum FFPillCapsuleStyle: Equatable {
    case standard
    case tightCapsule
    case dot
}

/// 从宽裕到极窄只沿一个方向退化，先收右侧、再收左簇、最后才把胶囊缩成圆点并隐藏 `+`。
/// 所有宽度都是布局输入；本求解器不读窗口、不读偏好、不建视图。
struct FFPillRailResponsivePlan: Equatable {
    static let readableCapsuleFloor: CGFloat = 68
    static let standardDotDiameter: CGFloat = 24
    static let minDotDiameter: CGFloat = 14
    static let minDotGap: CGFloat = 1
    static let minIconSize: CGFloat = 9
    /// 021：连续五阶曲线阈值（68 → 48 → 28 → 24 → 14），禁止 56→24 断崖。
    static let tightCapsuleFloor: CGFloat = 28
    static let standardCapsuleFloor: CGFloat = 48
    /// 右侧按钮从右向左最先被收纳的顺序；与 `FFTopBarClusterMetrics` 的目视位置一致。
    static let foldOrder = ["plugins", "overview", "search"]

    var foldedRightIDs: [String]
    var leftBackOnlyCompact: Bool
    var isCompact: Bool
    var dotDiameter: CGFloat
    var dotGap: CGFloat
    var showsAddButton: Bool
    var capsuleStyle: FFPillCapsuleStyle
    var capsuleWidth: CGFloat
    var minWindowWidthFloor: CGFloat

    static func solve(windowWidth: CGFloat,
                      pillCount: Int,
                      chromeBaseWidth: CGFloat,
                      leftFullWidth: CGFloat,
                      leftBackOnlyWidth: CGFloat,
                      rightItems: [(id: String, width: CGFloat)],
                      moreWidth: CGFloat,
                      hasLockedGroup: Bool) -> FFPillRailResponsivePlan {
        let n = max(1, pillCount)
        let count = CGFloat(n)
        let regularGap = FFPillRailMath.pillGap
        let gaps = CGFloat(max(0, n - 1)) * regularGap
        let chrome = max(0, chromeBaseWidth)
        let readableChrome: CGFloat = hasLockedGroup ? 20 : 12
        let accessorySpace: CGFloat = 28
        let readableNeed: CGFloat = count * Self.readableCapsuleFloor + gaps + readableChrome + accessorySpace
        let standardNeed: CGFloat = count * Self.standardDotDiameter + gaps + readableChrome + accessorySpace

        func rightWidth() -> CGFloat {
            rightItems.reduce(moreWidth) { $0 + $1.width }
        }
        var folded: [String] = []
        var leftWidth = max(0, leftFullWidth)
        var rightW = rightWidth()
        func railWidth() -> CGFloat { max(0, windowWidth - chrome - leftWidth - rightW) }

        // Stage 1：优先保留可读胶囊，每收一枚右簇按钮只重算一次剩余轨道宽度。
        if railWidth() < readableNeed {
            for id in foldOrder {
                guard railWidth() < readableNeed,
                      let index = rightItems.firstIndex(where: { $0.id == id }),
                      !folded.contains(id) else { continue }
                folded.append(id)
                rightW -= rightItems[index].width
            }
        }
        // Stage 2：右簇所有可收纳项均已退出，依然不足可读下限，才允许精简左簇。
        let allFoldableFolded = rightItems.allSatisfy { !foldOrder.contains($0.id) || folded.contains($0.id) }
        var backOnly = false
        if allFoldableFolded, railWidth() < readableNeed {
            backOnly = true
            leftWidth = max(0, leftBackOnlyWidth)
            rightW = max(0, moreWidth)
        }
        let rail = railWidth()

        // Stage 3：连续收缩 68→48→28→24；不再在 56pt 跳变到圆点。
        if rail >= standardNeed {
            let perPill = max(0, (rail - 28 - readableChrome - gaps) / count)
            let continuous = min(FFPillRailAdaptiveWidth.maxPillWidth, perPill)
            let isDot = continuous < Self.tightCapsuleFloor
            let style: FFPillCapsuleStyle = isDot
                ? .dot
                : (continuous < Self.standardCapsuleFloor ? .tightCapsule : .standard)
            return FFPillRailResponsivePlan(foldedRightIDs: folded,
                                           leftBackOnlyCompact: backOnly,
                                           isCompact: isDot,
                                           dotDiameter: standardDotDiameter,
                                           dotGap: regularGap,
                                           showsAddButton: true,
                                           capsuleStyle: style,
                                           capsuleWidth: isDot ? standardDotDiameter : continuous,
                                           minWindowWidthFloor: minWindowWidthFloor(pillCount: n,
                                                                       maxLeftWidth: leftBackOnlyWidth,
                                                                       hasLockedGroup: hasLockedGroup))
        }

        // Stage 4：先以 0.5pt 递减同步缩圆点与间距；隐藏 + 后按同一预算求最小窗宽。
        let dotDiameters: [CGFloat] = stride(from: 23.5, through: minDotDiameter, by: -0.5).map { $0 }
        var diameter = minDotDiameter
        var gap = minDotGap
        for candidate in dotDiameters {
            let t = (candidate - minDotDiameter) / (standardDotDiameter - minDotDiameter)
            let candidateGap = minDotGap + t * 2.5
            let dotsWidth: CGFloat = count * candidate
            let gapsWidth: CGFloat = CGFloat(max(0, n - 1)) * candidateGap
            let needed: CGFloat = dotsWidth + gapsWidth + readableChrome
            if needed <= rail + 0.001 {
                diameter = candidate
                gap = candidateGap
                break
            }
        }
        return FFPillRailResponsivePlan(foldedRightIDs: folded,
                                       leftBackOnlyCompact: backOnly,
                                       isCompact: true,
                                       dotDiameter: diameter,
                                       dotGap: gap,
                                       showsAddButton: false,
                                       capsuleStyle: .dot,
                                       capsuleWidth: diameter,
                                       minWindowWidthFloor: minWindowWidthFloor(pillCount: n,
                                                                   maxLeftWidth: leftBackOnlyWidth,
                                                                   hasLockedGroup: hasLockedGroup))
    }

    /// 14pt 轨道底限下的窗宽下限：左簇按目录卡的后退圆钮（26＋6）预留，
    /// 右簇恒定保留 `•••`；窗框采用本项目 12pt 左右留白与 18pt 单侧堆叠翼。
    private static func minWindowWidthFloor(pillCount: Int,
                                            maxLeftWidth: CGFloat,
                                            hasLockedGroup: Bool) -> CGFloat {
        let n = CGFloat(max(1, pillCount))
        let gaps = CGFloat(max(1, pillCount) - 1) * minDotGap
        let lockedOverhead: CGFloat = hasLockedGroup ? 10 : 6
        let railFloor = n * minDotDiameter + gaps + lockedOverhead + 10
        let chromeBase: CGFloat = 103
        let leftFloor = max(26 + 6, maxLeftWidth)
        let rightFloor: CGFloat = 30
        let railWindow: CGFloat = chromeBase + leftFloor + rightFloor + railFloor
        let deckFloor = FFDeckLayoutMath.singleCardMinWindowWidth + 24 + 36
        // 下限只由几何需求决定，绝不能把当前窗宽带入，否则拉宽会反过来不断抬高 minSize。
        return ceil(max(deckFloor, railWindow))
    }
}
