import Foundation

/// 双栏 → 单栏合并结果：合并后的标签数组与活动下标。
struct FFTabMergeResult {
    let tabs: [PaneTabSession]
    let activeIndex: Int
}

/// 2026-10-27 B0：双栏收起时的标签合并策略（纯函数，便于单测）。
///
/// 规则（用户锁定）：
/// - 右栏标签并入左栏，不关闭任何真实标签；
/// - 结果按 `lastUsedAt` 倒序（MRU）；
/// - 右栏当前激活标签若仍在结果中，则它就是合并后的激活标签；
///   否则退回左栏原激活标签；
/// - 从未导航过的自动默认标签（`unusedAutoIDs`）被丢弃。
enum FFTabMergePolicy {
    static func merge(
        left: [PaneTabSession],
        leftActive: Int,
        right: [PaneTabSession],
        rightActive: Int,
        unusedAutoIDs: Set<UUID>
    ) -> FFTabMergeResult {
        let keptRight = right.filter { !unusedAutoIDs.contains($0.id) && !$0.isPlaceholder }
        let keptLeft = left.filter { !$0.isPlaceholder }

        // 激活标签必须按**原始数组下标**取 id 后再看它是否被保留：
        // 先过滤再拿 rightActive 会因为下标位移选错标签
        // （未导航的自动标签排在激活标签之前时尤其明显）。
        let rightActiveID = right.indices.contains(rightActive) ? right[rightActive].id : nil
        let leftActiveID = left.indices.contains(leftActive) ? left[leftActive].id : nil
        let keptIDs = Set(keptLeft.map(\.id)).union(keptRight.map(\.id))
        let activeID: UUID? = {
            if let id = rightActiveID, keptIDs.contains(id) { return id }
            if let id = leftActiveID, keptIDs.contains(id) { return id }
            return nil
        }()

        var all = keptLeft + keptRight
        all.sort { $0.lastUsedAt > $1.lastUsedAt }
        let index = activeID.flatMap { id in all.firstIndex { $0.id == id } } ?? 0
        return FFTabMergeResult(tabs: all, activeIndex: index)
    }
}
