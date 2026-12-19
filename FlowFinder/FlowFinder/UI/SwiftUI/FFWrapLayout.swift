import SwiftUI

/// Plan 10A · T6：自动换行容器（**替代横向滚动条**的唯一手段）。
///
/// 背景：全仓铁笼第 11 项禁止 `ScrollView(.horizontal`。旧的两处违例
/// （搜索卡筛选胶囊、总览常用卡组）都用横向滚动「兜住」放不下的内容，
/// 而横向滚动条在卡片里几乎不可发现 —— 用户只会看到右侧被裁掉一半的胶囊。
///
/// 这里给出确定性的折行语义：按 `Layout` 协议逐行排布，超出可用宽度就换行，
/// 行内垂直居中、行间 `spacing`。高度由内容决定，天然适配 `ViewThatFits`。
struct FFWrapLayout: Layout {
    /// 行内与行间的统一间距。
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, maxWidth: maxWidth)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: min(width, maxWidth == .infinity ? width : maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(subviews: subviews, maxWidth: bounds.width)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// 纯函数版折行计算（可单测，不需要 SwiftUI 渲染环境）。
    ///
    /// 为什么单独抽出来：`LayoutSubviews` 无法在 XCTest 里构造，而「窄宽度必须折行」
    /// 正是这一项铁笼的语义核心。把几何算法收成「(宽, 高) 数组 → 行数组」，
    /// 断言就能直接钉在算法上，而不是钉在某个渲染快照上。
    static func rows(itemSizes: [CGSize], maxWidth: CGFloat,
                     spacing: CGFloat) -> [(count: Int, height: CGFloat)] {
        var result: [(count: Int, height: CGFloat)] = []
        var count = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
        for size in itemSizes {
            let needed = count == 0 ? size.width : width + spacing + size.width
            if count > 0, needed > maxWidth {
                result.append((count, height))
                count = 1
                width = size.width
                height = size.height
            } else {
                width = needed
                height = max(height, size.height)
                count += 1
            }
        }
        if count > 0 { result.append((count, height)) }
        return result
    }

    /// 贪心折行：逐个子视图累加宽度，超过 `maxWidth` 就开新行。
    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, needed > maxWidth {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.width = needed
                current.height = max(current.height, size.height)
                current.indices.append(index)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
