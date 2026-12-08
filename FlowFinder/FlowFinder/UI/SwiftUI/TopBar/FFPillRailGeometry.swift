import SwiftUI
import AppKit

/// 1126 计划 T10 · 药丸指示条的 SwiftUI 液态玻璃实现。
///
/// 为什么重做：AppKit 版每枚药丸是独立的 `NSView` + 手绘圆角底 + 手绘视口外框，
/// 相邻药丸之间永远有缝、玻璃不会融合、焦点高亮是一块硬描边。
/// macOS 26 的 `GlassEffectContainer` 让相邻玻璃自动融成一体，这才是 Finder 顶栏的观感。
///
/// 分工（P4 绞杀者薄壳）：
/// - **本文件**：纯几何 `FFPillRailLayout` + SwiftUI 渲染 + 手势。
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
    /// 共享视口外框**分段**：每段只包住连续的一段 `isVisibleCard == true` 药丸。
    ///
    /// 为什么必须分段：2026-11-27 用户指出「外框吞入 3+ 枚药丸」。原实现
    /// 对全部可见药丸无脑 `union`，只要序列里出现 [可见, 隐藏, 隐藏, 可见]，
    /// 两个可见药丸之间的隐藏药丸就被外框一并框了进去（外框把不可见卡也框在内，
    /// 视觉上等于宣称它们正在屏幕上）。设计稿 renderTopbar() 的 inFrame 逻辑本来就是
    /// 「遇到不可见就封口当前框」，这里与它 100% 对齐。
    var viewportFrames: [CGRect] = []

    /// 兼容旧调用：无可见段时 nil。**只用于单段场景**（旧测试/日志）。
    var viewportFrame: CGRect? { viewportFrames.first }
    /// 末尾 ⊕ 新建钮的矩形。
    var addFrame: CGRect = .zero
    /// 内容总宽（含内边距与 ⊕），用于判定是否需要横向滚动。
    var contentWidth: CGFloat = FFPillRailMath.railPaddingH * 2

    static func compute(pills: [FFPillSpec],
                        compact: Bool,
                        railHeight: CGFloat,
                        scrollOffset: CGFloat = 0) -> FFPillRailLayout {
        var layout = FFPillRailLayout()
        let pillHeight = compact ? FFPillRailMath.compactDiameter : FFPillRailMath.pillHeight
        let y = (railHeight - pillHeight) / 2
        var x = FFPillRailMath.railPaddingH - scrollOffset
        // 当前正在累积的那一段外框；遇到不可见药丸立刻封口进 viewportFrames。
        var openSegment: CGRect?

        for spec in pills {
            let width = FFPillRailMath.pillWidth(for: spec, compact: compact)
            if spec.isVisibleCard {
                let piece = CGRect(x: x - FFPillRailMath.framePaddingH,
                                    y: y - FFPillRailMath.framePaddingV,
                                    width: width + FFPillRailMath.framePaddingH * 2,
                                    height: pillHeight + FFPillRailMath.framePaddingV * 2)
                openSegment = openSegment.map { $0.union(piece) } ?? piece
            } else if let segment = openSegment {
                // 不可见药丸是段边界：绝不允许外框跨过它去合并后面的可见药丸。
                layout.viewportFrames.append(segment)
                openSegment = nil
            }
            layout.pillFrames.append(CGRect(x: x, y: y, width: width, height: pillHeight))
            x += width + FFPillRailMath.pillGap
        }

        if let last = openSegment { layout.viewportFrames.append(last) }

        let addDiameter = FFPillRailMath.compactDiameter
        let addX = pills.isEmpty ? FFPillRailMath.railPaddingH : x + 6 - FFPillRailMath.pillGap
        layout.addFrame = CGRect(x: addX,
                                 y: (railHeight - addDiameter) / 2,
                                 width: addDiameter,
                                 height: addDiameter)

        var total = FFPillRailMath.railPaddingH * 2
        total += layout.pillFrames.reduce(0) { $0 + $1.width }
        total += FFPillRailMath.pillGap * CGFloat(max(0, pills.count - 1))
        total += addDiameter + 12
        layout.contentWidth = total
        return layout
    }
}