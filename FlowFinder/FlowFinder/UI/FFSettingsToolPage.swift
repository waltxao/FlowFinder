import AppKit

/// B1 设置工具页：把现有 `SettingsWindowController` 的内容视图借给工具标签宿主。
///
/// B5 会用真正的设置页视图替换本适配器；B1 只证明异构标签链路可用。
/// 设置内部只用 app-modal `runModal`，不依赖父窗口 sheet，因此 reparent 安全。
final class FFSettingsToolPage {
    static let shared = FFSettingsToolPage()

    private let controller = SettingsWindowController.shared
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

    /// 把设置内容装进指定面板的工具宿主；重复调用/换宿主时自动 reparent。
    func attach(to host: FFPaneContentHostView) {
        let content = ensureLoaded()
        self.host = host
        isAttached = true
        host.setToolContentView(content)
    }

    /// 关闭最后一个设置标签时把内容还给设置窗口，旧的「设置窗口」入口仍可用。
    func detach() {
        guard isAttached, let view else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
        controller.window?.contentView = view
    }
}
