import AppKit

/// App 层协调器（B1 接缝）：窗口注册、活动窗口解析、工具路由。
///
/// 本批只做接缝与测试，不迁移菜单/标签真实逻辑；B2 再逐步把窗口级装配搬进来。
final class AppCoordinator {
    static let shared = AppCoordinator()

    private struct WeakWindow {
        weak var controller: MainWindowController?
    }

    private var windows: [WeakWindow] = []

    private init() {
        FeatureCoordinatorRegistry.shared.register(SettingsFeatureCoordinator())
    }

    func register(_ controller: MainWindowController) {
        compact()
        guard !windows.contains(where: { $0.controller === controller }) else { return }
        windows.append(WeakWindow(controller: controller))
    }

    func unregister(_ controller: MainWindowController) {
        windows.removeAll { $0.controller === controller || $0.controller == nil }
    }

    var registeredWindows: [MainWindowController] {
        compact()
        return windows.compactMap(\.controller)
    }

    /// 活动窗口：系统 key window 优先，否则最近注册的窗口。
    var activeWindow: MainWindowController? {
        if let key = NSApp.keyWindow?.windowController as? MainWindowController,
           registeredWindows.contains(where: { $0 === key }) {
            return key
        }
        return registeredWindows.last
    }

    /// 三层路由：App → Feature（有实现时）→ Window。
    @discardableResult
    func openTool(_ tool: FFToolTabID) -> Bool {
        guard let controller = activeWindow else { return false }
        let window = WindowCoordinator(controller: controller)
        if let feature = FeatureCoordinatorRegistry.shared.feature(for: tool) {
            return feature.open(in: window)
        }
        return window.openToolTab(tool)
    }

    private func compact() {
        windows.removeAll { $0.controller == nil }
    }
}
