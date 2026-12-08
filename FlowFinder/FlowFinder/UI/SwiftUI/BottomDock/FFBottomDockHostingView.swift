import SwiftUI
import AppKit

/// 底坞收起态内容层的 SwiftUI 宿主（绞杀者薄壳的「壳」这一半）。
///
/// 只把内容画进 AppKit 视图树；`hitTest` 恒 nil，鼠标事件继续落到
/// 外壳的 `FFMouseInterceptorView`（点击折叠/展开）与既有圆钮。
final class FFBottomDockHostingView: NSView {
    private let hosting: NSHostingView<FFBottomDockSwiftUIView>

    init(model: FFBottomDockViewModel) {
        hosting = NSHostingView(rootView: FFBottomDockSwiftUIView(model: model))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // P0-2（Plan 09 · M1）裁切根治：这里原本 `masksToBounds = true`，理由是
        // 「SwiftUI 文本超出宿主宽度时尾巴会画到药丸右侧的空白区」。那个问题的正解是
        // **约束文本本身**（各处已 `lineLimit(1)` + `truncationMode(.tail)`），而不是
        // 把整个内容层硬裁 —— 宿主一旦裁切，底坞 5 态与展开态的外部投影会被 CoreAnimation
        // 沿宿主矩形切出一条硬直边，浅色模式下几乎看不见投影（B06 复发的直接原因）。
        // 阴影是画在视图矩形**之外**的像素，任何 `masksToBounds` 都必然吃掉它。
        layer?.masksToBounds = false
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = [.intrinsicContentSize]
        // 底坞贴在面板底部且被裁剪，safeArea 会让内容整体上移/下移。
        hosting.safeAreaRegions = []
        addSubview(hosting)
    }

    required init?(coder: NSCoder) { fatalError("FFBottomDockHostingView 不支持 IB 初始化") }

    override func layout() {
        super.layout()
        hosting.frame = bounds
    }

    /// 内容层不吃事件：点击 / 拖拽仍归外壳的拦截层与拉手。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(model: FFBottomDockViewModel) {
        hosting.rootView = FFBottomDockSwiftUIView(model: model)
    }
}