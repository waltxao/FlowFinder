import AppKit

/// 底坞/详情栏的玻璃容器（B1）。
///
/// macOS 26+ 用 `NSGlassEffectContainerView` 把相邻玻璃（工具圆钮、工具簇、详情栏）
/// 合并批处理；旧系统退化为普通容器，调用方不需要分支。
/// 侧栏/顶栏当前没有独立玻璃层（依赖窗口级背景玻璃），统一收口留到 B2 主窗口重做。
final class FFGlassShell {
    let view: NSView
    /// 放工具圆钮/工具簇/详情栏的容器；约束与 addSubview 都用它。
    let content: NSView
    private(set) var usesGlassContainer = false

    init(spacing: CGFloat = 8) {
        if #available(macOS 26.0, *) {
            let container = FFGlassShellContainerView()
            container.spacing = spacing
            container.translatesAutoresizingMaskIntoConstraints = false
            let inner = FFGlassShellContentView()
            inner.translatesAutoresizingMaskIntoConstraints = false
            container.contentView = inner
            container.contentHitTarget = inner
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                inner.topAnchor.constraint(equalTo: container.topAnchor),
                inner.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            view = container
            content = inner
            usesGlassContainer = true
        } else {
            let plain = FFGlassShellContentView()
            plain.translatesAutoresizingMaskIntoConstraints = false
            view = plain
            content = plain
        }
    }
}

/// 容器背景本身不吃点击：只有放在 content 里的控件可交互，文件列表点击不被挡住。
private final class FFGlassShellContainerView: NSGlassEffectContainerView {
    weak var contentHitTarget: NSView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit === self || hit === contentHitTarget { return nil }
        return hit
    }
}

/// 详情栏宿主：容器合成会盖住复杂内容，详情栏放到容器之上的穿透层。
///
/// H07（2026-12-01）：它同时是「卡片底部羽化层」的锚点 —— 羽化层必须插在它**下面**。
/// 旧实现把羽化层挂在卡片 `clipContainer` 顶层，结果 64pt 实色渐变把整条底坞
/// （态 1 小药丸 / 态 3 主药丸）刷成了卡片底色，真机上底坞「完全消失」。
final class FFDockDetailsHostView: NSView, FFBottomFadeAnchorProviding {
    var bottomFadeAnchorView: NSView? { self }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

private final class FFGlassShellContentView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}
