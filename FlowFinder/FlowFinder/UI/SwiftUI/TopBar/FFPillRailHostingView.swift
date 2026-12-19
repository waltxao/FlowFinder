import SwiftUI
import AppKit

/// 1126 计划 T10 · 药丸指示条玻璃轨的 AppKit 宿主。
///
/// 只是给通用 `FFGlassHostingView` 起一个语义名，并额外承担两件与药丸有关的事：
/// ① 把滚轮事件交给轨道（横向滚动）；
/// ② 暴露轨道本地 → 屏幕坐标的换算，供拖排 / 拖出拆窗判定用。
///
/// 为什么不直接在 `FFPillRailView.layout()` 里全做：
/// SwiftUI 渲染发生在宿主内部，宿主是唯一能在两套坐标系之间换算出
/// 「肉眼药丸位置」的层；把它单独成文件，是为了让 `UI/SwiftUI/TopBar/` 目录
/// 自带一份完整可读的 T10 实现（视图 / 几何 / 命中层 / 宿主四件套）。
///
/// ## 10C-R2 · 自适应宽度的锁步（为什么必须由宿主做）
///
/// 药丸宽度改成「按可用宽度自适应收缩 + 悬停展开全名」之后，SwiftUI 画出来的
/// 药丸**不再是** `FFPillRailMath.pillWidth` 的自然宽。而命中层（`FFPillHitView`）
/// 的 frame 仍由 `FFPillRailView.layout()` 按自然宽摆放 —— 8 枚药丸各缩 60pt，
/// 误差会累积到几百 pt，表现为「点第 8 枚却选中第 3 枚」。
///
/// 本仓反复踩过「画在这儿、点在那儿」的坑，因此这里不放任两份几何并行：
/// 宿主是唯一同时握有（a）真实可用宽度、（b）即将上屏的 SwiftUI 内容副本的层。
/// 它在 `update(rootView:)` / `layout()` 里把宽度注入内容，用**同一个纯函数**
/// `FFPillRailLayout.compute` 复算出绘制几何，再把这份几何逐个回写到父视图的
/// 命中层 frame 上 —— 于是「看得见」与「点得到」永远来自同一次计算。
/// 绝不在宿主里自算第二套宽度公式。
final class FFPillRailHostingView<Content: View>: FFGlassHostingView<Content> {

    /// SwiftUI 内容最后一次被灌进来时的原值（**未注入宽度**的那份）。
    private var baseContent: Content?
    /// 最近一次注入使用的可用宽度（-1 = 还没注入过）。
    private var injectedWidth: CGFloat = -1
    /// 与 SwiftUI 完全同源、且已经回写到命中层的绘制几何。
    private(set) var drawnLayout = FFPillRailLayout()
    /// 02-A-R2 P2：轨道固定宽度、父视图控制布局，不向 Auto Layout 报告固有尺寸。
    override var reportsIntrinsicSize: Bool { false }
    /// 仅在内容真正改变时推送一次盒子更新；滚动、悬停、无变化 layout 全部短路。
    private var lastGeometrySignature: String = ""

    override init(rootView: Content) {
        super.init(rootView: rootView)
        baseContent = rootView
        syncGeometry(with: rootView)
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("FFPillRailHostingView 不支持 IB 初始化")
    }

    /// P01（2026-12-03）：纯 SwiftUI 视觉画布，点击一律穿透：
    /// 药丸事件由上层 FFPillHitView 承接，+ 按钮由 addButton(NSControl) 承接，
    /// 其余大片空白穿透给父视图 FFPillRailView(.title) 触发原生窗口拖动。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 把轨道本地矩形换算成屏幕矩形（拖文件落点 / 拖出拆窗都用它）。
    func screenRect(for localRect: CGRect) -> CGRect {
        guard let window else { return localRect }
        let inWindow = convert(localRect, to: nil)
        return window.convertToScreen(inWindow)
    }

    /// 换内容：先注入真实可用宽度，再交给基类，最后把几何回写到命中层。
    ///
    /// Plan 10C-R3 · D1：**崩溃点已从根上移除**。本方法会在
    /// `FFPillRailView.layout()` 的同步栈里被调用，旧实现当场写
    /// `NSHostingView.rootView`，整树重建 + `setNeedsUpdateConstraints` →
    /// `_postWindowNeedsUpdateConstraints` SIGTRAP（0.8.1-26120916 铁证）。
    /// 现在只写盒子的 `@Published`（SwiftUI 增量 diff，不重建宿主）；
    /// 唯一会碰约束系统的「固有尺寸失效」由基类推到下一个 runloop 尾执行。
    /// 内容仍**同步**写入：布局方在同一帧里要按新内容算几何，延后一帧会画旧药丸。
    override func update(rootView: Content) {
        baseContent = rootView
        guard bounds.width > 1 else {
            syncGeometry(with: rootView)
            return
        }
        let signature = geometrySignature(for: rootView)
        guard signature != lastGeometrySignature else {
            syncGeometry(with: contentInjectingWidth(into: rootView))
            applyGeometryToHitLayer()
            return
        }
        lastGeometrySignature = signature
        let content = contentInjectingWidth(into: rootView)
        syncGeometry(with: content)
        applyGeometryToHitLayer()
        // 轨道尺寸由父视图显式给定，内容写入不触发 scheduleIntrinsicRefresh。
        super.applyContentWithoutIntrinsicRefresh(content)
    }

    override func layout() {
        super.layout()
        // 宽度变化只在真正超过容差时一次同步计算；无变化不写盒、不触发布局。
        guard bounds.width > 1, abs(bounds.width - injectedWidth) > 0.5,
              let base = baseContent else {
            applyGeometryToHitLayer()
            return
        }
        let signature = geometrySignature(for: base)
        let content = contentInjectingWidth(into: base)
        syncGeometry(with: content)
        applyGeometryToHitLayer()
        guard signature != lastGeometrySignature else { return }
        lastGeometrySignature = signature
        super.applyContentWithoutIntrinsicRefresh(content)
    }

    /// 轻量几何签名（不包含悬停与 draggable 闭包），用于判断是否需要推 SwiftUI 盒。
    private func geometrySignature(for content: Content) -> String {
        guard let rail = content as? FFPillRailSwiftUIView else { return "other" }
        let pills = rail.pills.map { spec -> String in
            "\(spec.id):\(spec.title):\(spec.isFocused ? 1 : 0):\(spec.isLocked ? 1 : 0):\(spec.isVisibleCard ? 1 : 0):\(spec.canClose ? 1 : 0):\(spec.icon.rawValue):\(spec.acceptsFileDrop ? 1 : 0):\(spec.canLock ? 1 : 0):\(spec.lockedSlotCount)"
        }.joined(separator: "|")
        let widths = rail.lockedWidthsSignature
        return "\(Int((bounds.width / 0.5).rounded()))|\(Int((rail.railHeight / 0.5).rounded()))|\(Int((rail.scrollOffset / 0.5).rounded()))|\(rail.compact ? 1 : 0)|\(rail.tightCapsule ? 1 : 0)|\(rail.dotDiameter)|\(rail.dotGap)|\(rail.showsAddButton ? 1 : 0)|\(rail.dropHoverPillID ?? "-")|\(rail.draggedPillID ?? "-")|\(rail.dragInsertionIndex ?? -1)|\(rail.pressedPillID ?? "-")|\(rail.liftedOriginPillID ?? "-")|\(rail.pillGhostIndex ?? -1)|\(rail.linkedDragPillID ?? "-")|\(Int((rail.linkedDragOffsetX * 2).rounded()))|\(rail.linkedPillTargetIndex ?? -1)|\(rail.linkedInsertionIndex ?? -1)|\(widths)|\(pills)"
    }

    // MARK: - 宽度注入

    /// 把 `bounds.width` 写进内容的 `availableWidth`。
    ///
    /// 生产里 `Content` 恒为 `FFPillRailSwiftUIView`（泛型只为与 `FFGlassHostingView`
    /// 共用）；装到别的视图上时原样返回，不做任何假设。
    private func contentInjectingWidth(into content: Content) -> Content {
        guard bounds.width > 1,
              var rail = content as? FFPillRailSwiftUIView else { return content }
        rail.availableWidth = bounds.width
        injectedWidth = bounds.width
        guard let typed = rail as? Content else { return content }
        return typed
    }

    /// 记录绘制几何（内容非药丸轨道时清空，避免残留旧框）。
    private func syncGeometry(with content: Content) {
        guard let rail = content as? FFPillRailSwiftUIView else {
            drawnLayout = FFPillRailLayout()
            return
        }
        drawnLayout = rail.resolvedLayout
    }

    /// 把绘制几何回写到父轨道的命中层 —— 「看得见 = 点得到」的落点。
    ///
    /// 为什么写父视图而不是自己持有一层：命中层（`FFPillHitView`）是父视图
    /// `FFPillRailView` 的子视图，`pillViews` 的 setter 是 fileprivate 级的
    /// `private(set)`，同模块只能读不能改；但**视图自己的 frame 是可写的**，
    ///  ⚠ 这里改的是 NSView 的 frame 属性，不动对方的内部状态，
    /// 也不引入第二份真源：这些 frame 本来就是 `FFPillRailView.layout()`
    /// 用同一份布局写的，只是当时缺了可用宽度这一项输入。
    private func applyGeometryToHitLayer() {
        guard let rail = superview as? FFPillRailView,
              !drawnLayout.pillFrames.isEmpty else { return }
        // **不动就等于不介入**：只有当绘制几何真的偏离了父轨道自己算出的那份
        // （即发生了压缩或悬停展开）才接管命中层；否则原样交回给父视图。
        //
        // 这一条是给单测留的保险：无窗口 / 无悬停时两者逐点相同，命中层 frame 与
        // `pillFramesForTesting` 必须严格一致，绝不能被这里改出零点几的偏差。
        guard !Self.framesMatch(drawnLayout, rail.layoutModel) else { return }
        for (index, hit) in rail.pillViews.enumerated() {
            guard drawnLayout.pillFrames.indices.contains(index) else { continue }
            let frame = drawnLayout.pillFrames[index]
            // 只在真的不同才写：无谓赋值会让 AppKit 反复重排（并且打断悬停动画）。
            guard !hit.frame.equalTo(frame) else { continue }
            hit.frame = frame
        }
        // ⊕ 新建钮跟着收缩后的内容右移，否则「画在最右的药丸旁、点在更右边」。
        let addFrame = drawnLayout.addFrame
        if addFrame.width > 0, !rail.addButton.frame.equalTo(addFrame) {
            rail.addButton.frame = addFrame
        }
    }

    /// 两份布局是否逐点相同（容差 0.5pt，避免浮点尾差把「没变」判成「变了」）。
    private static func framesMatch(_ lhs: FFPillRailLayout, _ rhs: FFPillRailLayout) -> Bool {
        guard lhs.pillFrames.count == rhs.pillFrames.count,
              lhs.addFrame == rhs.addFrame else { return false }
        for (a, b) in zip(lhs.pillFrames, rhs.pillFrames) where abs(a.minX - b.minX) > 0.5
            || abs(a.width - b.width) > 0.5 {
            return false
        }
        return true
    }
}
