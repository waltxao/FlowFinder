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
final class FFPillRailHostingView<Content: View>: FFGlassHostingView<Content> {

    override init(rootView: Content) {
        super.init(rootView: rootView)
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
}