import Foundation

/// 双栏 → 单栏合并结果：合并后的标签数组与活动下标。
struct FFTabMergeResult {
    let tabs: [PaneTabSession]
    let activeIndex: Int
}

/// 2026-10-27 B0：双栏收起时的标签合并策略（纯函数，便于单测）。
///
/// 参数用 `survivor` / `incoming` 命名，避免 left/right 与「哪一侧还看得见」混淆：
/// - `survivor`：收起后**仍然可见**的面板（活动面板）的标签；
/// - `incoming`：**即将被隐藏**的面板的标签，并入 survivor。
///
/// 规则（用户锁定）：
/// - 不关闭任何真实标签，两侧标签全部保留；
/// - 结果按 `lastUsedAt` 倒序（MRU）；
/// - 活动标签 = **survivor 侧的当前标签**（用户本来就在这一栏，不能被隐藏侧顶走）；
/// - 从未导航过的自动默认标签（`unusedAutoIDs`，两侧共用同一个集合）被丢弃；
/// - 过滤后若一个标签都不剩，仍保留 survivor 侧那一个，结果绝不为空。
enum FFTabMergePolicy {
    static func merge(
        survivor: [PaneTabSession],
        survivorActive: Int,
        incoming: [PaneTabSession],
        incomingActive: Int,
        unusedAutoIDs: Set<UUID>
    ) -> FFTabMergeResult {
        func keeps(_ tab: PaneTabSession) -> Bool {
            !tab.isPlaceholder && !unusedAutoIDs.contains(tab.id)
        }
        let keptSurvivor = survivor.filter(keeps)
        let keptIncoming = incoming.filter(keeps)

        // 活动标签按**原始数组下标**取 id 后再看它是否被保留：
        // 先过滤再拿下标会因为位移选错标签。
        let survivorActiveID = survivor.indices.contains(survivorActive)
            ? survivor[survivorActive].id : nil
        let incomingActiveID = incoming.indices.contains(incomingActive)
            ? incoming[incomingActive].id : nil

        var all = keptSurvivor + keptIncoming
        all.sort { $0.lastUsedAt > $1.lastUsedAt }

        // survivor 的当前标签恰好是被过滤掉的自动默认标签时，按固定顺序退让，
        // 保证选择确定：survivor 首标签 → incoming 当前标签 → incoming 首标签。
        let candidates = [survivorActiveID, keptSurvivor.first?.id,
                          incomingActiveID, keptIncoming.first?.id]
        let activeID = candidates.compactMap { $0 }.first { id in
            all.contains { $0.id == id }
        }

        guard !all.isEmpty else {
            // 两侧都只剩未导航的自动默认标签：绝不能返回空集合，
            // 保留 survivor 侧那一个（用户眼前那一栏）。
            let fallback = survivor.indices.contains(survivorActive)
                ? survivor[survivorActive]
                : (survivor.first ?? incoming.first)
            if let fallback {
                return FFTabMergeResult(tabs: [fallback], activeIndex: 0)
            }
            return FFTabMergeResult(tabs: [], activeIndex: 0)
        }

        let index = activeID.flatMap { id in all.firstIndex { $0.id == id } } ?? 0
        return FFTabMergeResult(tabs: all, activeIndex: index)
    }
}
