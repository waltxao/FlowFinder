import AppKit

/// 每侧面板的内容宿主（B1）：在「文件浏览 UI」与「工具标签页」之间切换。
///
/// 文件 UI 的视图仍由 MainWindowController 创建并布局（不重排）；宿主只负责
/// 记住它们各自的隐藏状态并在工具标签激活时整体让位，切回文件标签时原样恢复。
final class FFPaneContentHostView: NSView {
    private var adopted: [(view: NSView, wasHidden: Bool)] = []
    private(set) var toolContentView: NSView?
    private(set) var isShowingTool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true
        wantsLayer = true
        applySurfaceBackground()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - 工具页表面（H07 真机缺陷）
    //
    // 真机实测：切到「文件预览」等工具标签后，整片内容区是淡蓝 (188,206,236)，
    // 而同窗口的文件列表卡是 (251,252,254)。lldb 活进程染色二分定位到根因：
    // 面板 container 的 layer 挂着 `FFPaneGlow` 的强调色阴影，其 shadowPath 是
    // `bounds.insetBy(8, 8)` —— CoreAnimation 会把这个 inset 矩形**整块填满**
    // 强调色（实测 ≈ sRGB(41,99,194) @ 0.314），而 container 的纸面底是 0.96 alpha
    // 的半透明色，强调蓝于是整片透出来。
    //
    // 文件列表卡因为 `tableView.backgroundColor` 自己铺了实底而看不见这层蓝；
    // 工具页（预览 / 设置 / 标签管理 / 查重 / 同步 / 插件中心 / 欢迎页）全部挂在
    // 这个宿主上、宿主原本是 `.clear`，于是把光晕泄漏整片暴露出来。
    //
    // 修法：宿主在工具模式下铺**不透明**表面（与列表卡同源色去掉 alpha），
    // 从结构上挡住下层光晕；`showFiles()` 时宿主整体 `isHidden`，不影响文件路径。
    static func surfaceBackground(in appearance: NSAppearance?) -> CGColor {
        ffLayerColor(FFDesign.operationAreaBackground.withAlphaComponent(1), in: appearance)
    }

    private func applySurfaceBackground() {
        layer?.backgroundColor = Self.surfaceBackground(in: effectiveAppearance)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // layer 上的 CGColor 是赋值那一刻解析的死值，切主题后必须按新外观重解析。
        applySurfaceBackground()
    }

    /// 测试钩子：当前宿主表面的实际 CGColor（应不透明且等于操作区基色）。
    var surfaceBackgroundForTesting: CGColor? { layer?.backgroundColor }

    /// 测试钩子：按指定外观名解析表面色，不依赖视图是否在窗口里。
    static func surfaceBackgroundForTesting(_ name: NSAppearance.Name) -> CGColor? {
        surfaceBackground(in: NSAppearance(named: name))
    }

    /// 让宿主接管这些文件 UI 视图的显隐。必须在它们完成初始隐藏状态设置后调用。
    func adoptFileViews(_ views: [NSView]) {
        adopted = views.map { ($0, $0.isHidden) }
    }

    /// 把共享工具页视图从本宿主上彻底摘下（被别的面板接手时调用）。
    ///
    /// 与 `showFiles()` 的区别：这里连 `toolContentView` 引用一起清掉，
    /// 避免下一次 `showTool()` 把已经搬去别处的视图再显示一次。
    func detachToolContentView() {
        toolContentView?.removeFromSuperview()
        toolContentView = nil
        isShowingTool = false
        adopted.forEach { $0.view.isHidden = $0.wasHidden }
        isHidden = true
    }

    /// 装入工具页内容（已由调用方建好并设好约束或 frame）。
    func setToolContentView(_ view: NSView) {
        // R1 真机缺陷：设置 / 查重 / 同步 / 插件中心 / 预览都是**共享单例视图**，
        // 同一个 NSView 会被不同面板轮流 attach。搬走时旧宿主若仍把
        // `toolContentView` 指向它、且 `isShowingTool` 还是 true，
        // 旧面板切回文件标签时 `showFiles()` 的 guard 直接返回，
        // 工具页就"滞留"在文件标签底下 —— 真机表现是左卡卡头写着「AI 生图 62 项」，
        // 内容区却是设置页，而设置卡自己变空白。
        // 因此：搬走前先把旧宿主的引用与状态清干净。
        if let old = view.superview as? FFPaneContentHostView, old !== self {
            old.detachToolContentView()
        }
        toolContentView?.removeFromSuperview()
        toolContentView = view
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // 宿主可能已处于工具模式（例如换显示另一工具页）；此时新内容必须立即可见。
        view.isHidden = !isShowingTool
    }

    /// 工具标签激活：隐藏文件 UI，显示工具页。
    func showTool() {
        guard !isShowingTool else { return }
        isShowingTool = true
        adopted.forEach { $0.view.isHidden = true }
        isHidden = false
        toolContentView?.isHidden = false
    }

    /// 文件标签激活：恢复文件 UI 的原始显隐状态，隐藏工具页。
    func showFiles() {
        // 不再用 `guard isShowingTool` 早退：宿主可能在 `isShowingTool` 已被重置的情况下
        // 仍挂着工具页内容（单例视图被别的面板搬走后旧引用残留），此时也必须把
        // 文件 UI 还原回来，否则面板会一直停在工具页上。
        isShowingTool = false
        toolContentView?.isHidden = true
        adopted.forEach { $0.view.isHidden = $0.wasHidden }
        isHidden = true
    }
}