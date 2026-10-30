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
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 让宿主接管这些文件 UI 视图的显隐。必须在它们完成初始隐藏状态设置后调用。
    func adoptFileViews(_ views: [NSView]) {
        adopted = views.map { ($0, $0.isHidden) }
    }

    /// 装入工具页内容（已由调用方建好并设好约束或 frame）。
    func setToolContentView(_ view: NSView) {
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
        guard isShowingTool else { return }
        isShowingTool = false
        toolContentView?.isHidden = true
        adopted.forEach { $0.view.isHidden = $0.wasHidden }
        isHidden = true
    }
}
