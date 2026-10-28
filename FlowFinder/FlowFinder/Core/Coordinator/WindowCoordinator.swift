import AppKit

/// Window 层协调器（B1 接缝）：把一个 MainWindowController 的标签能力包成稳定接口。
final class WindowCoordinator {
    private weak var controller: MainWindowController?

    init(controller: MainWindowController) {
        self.controller = controller
    }

    var isAvailable: Bool { controller != nil }

    @discardableResult
    func openToolTab(_ tool: FFToolTabID) -> Bool {
        controller?.openToolTab(tool) ?? false
    }

    func activateExistingSettingsTab() -> Bool {
        controller?.activateExistingSettingsTab() ?? false
    }
}
