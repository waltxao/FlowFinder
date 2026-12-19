import AppKit
import Foundation

/// D07（2026-11-27）· 底坞动作候选与自适应收纳的**纯函数真源**。
///
/// 为什么单独成文件：收纳逻辑（K 档、外露序列、AI 恒定最右）是这套底坞最容易
/// 悄悄退化的地方 —— 用 SwiftUI 画出来才看得出错，而单测必须能在毫秒级钉死它。
/// 所以这里只有结构体与算术，零 AppKit 视图依赖（只 import 拿 CGFloat）。

/// 底坞可出现的动作。顺序即外露优先级（计划 D07 第 1 条的枚举顺序）。
public enum FFBottomDockAction: String, CaseIterable, Equatable {
    case copy
    case cut
    case moveTo
    case trash
    case share
    /// N01（2026-12-02）态 3 补「显示简介」：底坞此前只能靠 ⌘I 或右键才能看简介，
    /// 而 ⌘I 已归底坞展开，用户在这条路径上无处可去。
    case showInfo
    case rename
    /// 剪贴板有文件时才动态滑出的「粘贴」。不参与候选过滤，由 hasClipboardFiles 决定。
    case paste
}

/// 底坞右侧圆钮区的一个槽位。
public enum FFBottomDockSlot: Equatable {
    case action(FFBottomDockAction)
    /// 收纳溢出菜单「…」。
    case overflow
    /// 「✦ AI」圆钮 —— 只要 K >= 2 就恒定最右。
    case ai
}

/// 尺寸真源（计划 D07 第 2 条硬规格）。
public enum FFBottomDockSlotMetrics {
    /// 主药丸最小保底宽度：再挤也要保住缩略图 + 精简信息。
    public static let minPillWidth: CGFloat = 176
    /// 左右外边距。
    public static let sideInset: CGFloat = 24
    /// 单枚圆钮直径。
    public static let buttonSize: CGFloat = 38
    /// 圆钮间距。
    public static let buttonGap: CGFloat = 6
    /// 单枚圆钮步距 = 直径 + 间距。
    public static let step: CGFloat = buttonSize + buttonGap
}

/// 五态高度真源（D08）。态 1 是 28pt 小药丸，其余填满 40pt 底坞带。
public enum FFBottomDockMetrics {
    /// 态 1 · 非焦点卡片的小药丸高度。
    public static let unfocusedHeight: CGFloat = 28
    /// 态 2/3/5 的胶囊高度（= FFDockLayoutContract.collapsedHeight，避让链同源）。
    public static let focusedHeight: CGFloat = 44
}

/// 候选过滤的输入：全部是调用方从真实状态算好的布尔/整数，纯函数不碰文件系统。
public struct FFBottomDockSelectionContext {
    public var selectedCount: Int
    /// 所选项目是否**全部**可写（可剪切）。
    public var allWritable: Bool
    /// 所选项目是否**全部**可删除（进废纸篓）。
    public var allDeletable: Bool
    /// 窗口当前可见卡片数。
    public var visibleCardCount: Int
    /// 是否存在「其他可写目录卡」作为移动目标。
    public var hasOtherWritableTarget: Bool
    /// 插件注册的额外动作（已按设置页优先级排序）。
    public var pluginActions: [FFBottomDockAction]

    public init(selectedCount: Int = 0,
                allWritable: Bool = true,
                allDeletable: Bool = true,
                visibleCardCount: Int = 2,
                hasOtherWritableTarget: Bool = true,
                pluginActions: [FFBottomDockAction] = []) {
        self.selectedCount = selectedCount
        self.allWritable = allWritable
        self.allDeletable = allDeletable
        self.visibleCardCount = visibleCardCount
        self.hasOtherWritableTarget = hasOtherWritableTarget
        self.pluginActions = pluginActions
    }
}

public enum FFBottomDockSlotMath {
    /// 动作候选过滤（计划 D07 第 1 条）。
    ///
    /// 规则逐条对应计划，不做「顺手多给一个」：
    /// - copy：恒可用；
    /// - cut：仅当所选**全部**可写；
    /// - moveTo：仅当窗口可见卡片 >= 2 且存在其他可写目录卡（单卡模式自动隐藏）；
    /// - trash：仅可删除项；
    /// - share：恒可用（系统 NSSharingServicePicker）；
    /// - rename：多选 >= 2 项才出现。
    ///
    /// T00e（Plan 07）· 底坞**不再外露「显示简介 (i)」**。
    ///
    /// 设计裁定（用户明确）：底坞的核心定位本身就是快速查看文件详情，点主药丸就展开详情大卡；
    /// 再挂一枚 (i) 圆钮是同一件事的两个入口，既占 K 档宽度又让右侧动作簇读起来「多一个不明所以的按钮」。
    /// 完整简介窗的入口改为展开详情大卡底部的「显示更多…」轻量按钮（见 FFBottomDockInspectorView）。
    /// `FFBottomDockAction.showInfo` 枚举保留 —— 展开卡底部按钮与动作映射测试仍在用它。
    public static func candidates(for context: FFBottomDockSelectionContext) -> [FFBottomDockAction] {
        var result: [FFBottomDockAction] = [.copy]
        if context.allWritable { result.append(.cut) }
        if context.visibleCardCount >= 2 && context.hasOtherWritableTarget { result.append(.moveTo) }
        if context.allDeletable { result.append(.trash) }
        result.append(.share)
        if context.selectedCount >= 2 { result.append(.rename) }
        result.append(contentsOf: context.pluginActions)
        return result
    }

    /// K 档：卡宽能放下几枚圆钮（含最右 AI）。
    ///
    /// 公式与计划逐字一致：`K = max(1, floor((max(40, cardWidth - 24 - 176 - 6) + 6) / 44))`。
    /// 中间那个 max(40, …) 是防呆：卡宽被压到极限时仍保留 1 枚的位置，
    /// 不要出现负宽度再被 floor 成 0 导致右侧整块消失。
    public static func capacity(cardWidth: CGFloat) -> Int {
        // **W6-0A.5**：计入真正的 orb 直径与外边距。
        //
        // 旧公式用硬编码 `minPillWidth(176)` + 24 内衬，但 `aiOrb` 实测 40–42pt（比
        // `buttonSize(38)` 大一圈），且 `FFDockLayoutContract.outerInset * 2` 是真实外边距。
        // 窄卡（380–430pt）下这两处累加误差正好把主药丸 + 动作钮群 + aiOrb 顶出 slotWidth，
        // 表现为紫球穿出卡片边框压到右卡上。
        // 关键：**不能重复扣圆钮宽度** —— 下面的除法已经按 `step`（直径 + 间距）算过了，
        // 再单独减一次 `orbDiameter` 会把 K 系统性低估一档（300pt 原本 2 档被算成 1 档）。
        //
        // 真正需要额外扣的只有两部分：
        //   ① `outerInset * 2` 大于 `sideInset` 的那一段（当前 8*2=16 < 24，为 0）；
        //   ② `aiOrb` 比 `buttonSize` **多出来的**宽度（40 - 38 = 2pt）。
        let orbExcess = max(0, max(FFUnifiedDockMetrics.orbSize, FFUnifiedDockMetrics.aiOrbSize)
                            - FFBottomDockSlotMetrics.buttonSize)
        let outerExcess = max(0, FFDockLayoutContract.outerInset * 2
                              - FFBottomDockSlotMetrics.sideInset)
        let available = cardWidth - FFBottomDockSlotMetrics.sideInset
            - FFBottomDockSlotMetrics.minPillWidth - FFBottomDockSlotMetrics.buttonGap
            - orbExcess - outerExcess
        let raw = (max(40, available) + FFBottomDockSlotMetrics.buttonGap)
            / FFBottomDockSlotMetrics.step
        return max(1, Int(floor(raw)))
    }

    /// 外露槽位序列（计划 D07 第 2 条 K 档规则）。
    ///
    /// 三条不变量，全部由单测钉死：
    /// 1. K >= 2 时最后一位必须是 `.ai`；
    /// 2. 收纳时 `.overflow` 必须紧贴 `.ai` 左侧；
    /// 3. 全部装得下时**不出现** `.overflow`（不要画一个空菜单）。
    public static func slots(cardWidth: CGFloat,
                             candidates: [FFBottomDockAction],
                             hasClipboardFiles: Bool = false) -> [FFBottomDockSlot] {
        let k = capacity(cardWidth: cardWidth)
        // K == 1：AI 与全部操作都收进「…」，外露只有一枚溢出钮。
        if k <= 1 { return [.overflow] }
        // K == 2：[…, AI]。
        if k == 2 { return [.overflow, .ai] }

        // 粘贴优先占位（在动作末尾、AI 左侧），装不下就退回溢出菜单。
        var actions = candidates
        if hasClipboardFiles { actions.append(.paste) }

        // K >= 4：足够宽时全部外露，此时不该再有溢出钮。
        if k >= 4 && actions.count + 1 <= k {
            return actions.map { FFBottomDockSlot.action($0) } + [.ai]
        }

        // K == 3 或装不下：外露前若干枚 + 溢出 + AI。
        let lead = max(1, k - 2)
        var result = actions.prefix(lead).map { FFBottomDockSlot.action($0) }
        result.append(.overflow)
        result.append(.ai)
        return result
    }

    /// 被收纳进「…」菜单的动作（保持原相对顺序）。
    public static func overflowActions(cardWidth: CGFloat,
                                       candidates: [FFBottomDockAction],
                                       hasClipboardFiles: Bool = false) -> [FFBottomDockAction] {
        var actions = candidates
        if hasClipboardFiles { actions.append(.paste) }
        let visible = slots(cardWidth: cardWidth, candidates: candidates, hasClipboardFiles: hasClipboardFiles)
        var shown: [FFBottomDockAction] = []
        for slot in visible {
            if case .action(let action) = slot { shown.append(action) }
        }
        return actions.filter { !shown.contains($0) }
    }
}
