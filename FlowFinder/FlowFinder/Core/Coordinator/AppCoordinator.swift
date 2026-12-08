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
        let registry = FeatureCoordinatorRegistry.shared
        registry.register(SettingsFeatureCoordinator())
        registry.register(ToolRoutingFeatureCoordinator(toolID: .tagManager))
        registry.register(ToolRoutingFeatureCoordinator(toolID: .duplicateScan))
        registry.register(ToolRoutingFeatureCoordinator(toolID: .taskCenter))
        registry.register(ToolRoutingFeatureCoordinator(toolID: .preview))
        registry.register(ToolRoutingFeatureCoordinator(toolID: .welcome))
        registry.register(ToolRoutingFeatureCoordinator(toolID: .folderSync))
        // v0.8.1 Task 6.1：插件中心也走工具标签路由。
        registry.register(ToolRoutingFeatureCoordinator(toolID: .pluginCenter))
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

    /// 三层路由：App → Feature（有实现时）→ Window；默认取活动窗口。
    @discardableResult
    func openTool(_ tool: FFToolTabID) -> Bool {
        guard let controller = activeWindow else { return false }
        return openTool(tool, in: controller)
    }

    /// 窗口显式传参重载（§5.21 口径 w1）：入口自己决定目标窗口，
    /// 保留跨窗口遍历与来源窗口守卫语义，不让 activeWindow 猜测。
    @discardableResult
    func openTool(_ tool: FFToolTabID, in controller: MainWindowController) -> Bool {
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
