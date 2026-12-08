import AppKit
/// L1 第三轴批 2：任务中心工具页。
///
/// 复用 `TaskPanelWindowController.shared` 的内容视图：标签页激活时 reparent 进面板宿主，
/// 关闭最后一个标签时还回独立窗；独立窗 `showWindow*` 开头会先 `detach()`。
final class FFTaskCenterToolPage {
    static let shared = FFTaskCenterToolPage()
    private let controller = TaskPanelWindowController.shared
    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?
    private init() {}
    @discardableResult
    func ensureLoaded() -> NSView {
        if let view { return view }
        _ = controller.window
        let content = controller.window?.contentView ?? NSView()
        view = content
        return content
    }
    func attach(to host: FFPaneContentHostView) {
        let content = ensureLoaded()
        self.host = host
        isAttached = true
        host.setToolContentView(content)
    }
    func detach() {
        guard isAttached, let view else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
        controller.window?.contentView = view
    }
}