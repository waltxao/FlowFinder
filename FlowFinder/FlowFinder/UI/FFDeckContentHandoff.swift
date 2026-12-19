import AppKit

/// v0.8.1 · 卡片流接管时的「真内容挪位」工具。
///
/// 舞台上的卡片只是壳（卡头 + 空 contentHost）。要让卡片流真正接管，必须把
/// 真实的操作区容器（`SquircleView`，内含工具栏 / 列表 / 底坞）**临时搬进焦点卡的
/// contentHost**，退出时再原样搬回它原来的包裹视图（`FFCardWrapperView`）。
///
/// 纪律：
/// - 只搬一次，搬之前必须已经 `removeFromSuperview` 干净（AppKit 会自动解开旧约束）。
/// - 搬回时按**已知的四个内缩**重建约束 —— 不缓存 NSLayoutConstraint（那批对象离树即失效）。
/// - `isHandedOff` 为 false 时 `restore()` 是 no-op，重复调用安全。
final class FFDeckContentHandoff {

    /// 内容在包裹视图里的四周内缩（与 `makeCardWrapper` 同源）。
    let inset: CGFloat

    private weak var wrapper: NSView?
    private(set) var container: NSView?
    private(set) var isHandedOff = false

    init(inset: CGFloat = FFActivePaneBorderView.edgeOutset) {
        self.inset = inset
    }

    /// 把容器从原包裹视图挪进卡片内容区（四边贴齐，不留内缩 —— 卡片自己已有圆角与描边）。
    ///
    /// - Returns: 是否真的发生了搬移（容器已在目标宿主里时返回 false）。
    @discardableResult
    func move(into host: NSView, container: NSView) -> Bool {
        if container.superview === host, isHandedOff { return false }
        if !isHandedOff {
            wrapper = container.superview
        }
        self.container = container
        container.removeFromSuperview()
        container.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: host.topAnchor),
            container.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        isHandedOff = true
        return true
    }

    /// 搬回原包裹视图，按 `inset` 重建四周约束。
    ///
    /// **自愈**：只要容器还在外面（哪怕 `isHandedOff` 已经漂成 false），就把它搬回去。
    /// 真机缺陷 H（2026-11-25）的成因之一：容器被搬进某张卡片后，那张卡片随舞台窗口
    /// 收缩被 `removeFromSuperview` 销毁，容器跟着离开视图树；此时若 `isHandedOff` 已被
    /// 别处清成 false，旧的 `guard isHandedOff` 就直接早退并返回 false —— 容器永远留在
    /// 一棵不在窗口里的死树上，调用方以为「已经搬回去了」，那张卡于是永久空白。
    ///
    /// - Returns: 是否真的发生了搬回。
    @discardableResult
    func restore() -> Bool {
        guard let container, let wrapper else {
            isHandedOff = false
            return false
        }
        // 已经在家且状态一致：真正的 no-op。
        if container.superview === wrapper, !isHandedOff { return false }
        container.removeFromSuperview()
        container.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(container)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: wrapper.topAnchor),
            container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: inset),
            container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -inset),
            container.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -inset)
        ])
        isHandedOff = false
        return true
    }
}

