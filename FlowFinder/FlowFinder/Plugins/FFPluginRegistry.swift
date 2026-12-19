import Foundation
import Combine
import Defaults

/// Q04（2026-12-03 用户裁定·插件架构落地）：内置插件的统一生命周期注册中心。
///
/// 为什么需要这一层：此前五个非 AI 能力（终端、暂存篮、查重、目录同步、标签规则）
/// 是直接焊死在主程序里的 —— 卡头的 `>_` 按钮、侧栏底部的暂存篮、起始页的三个工具胶囊、
/// 顶栏的同步入口，全部写死在某段 AppKit 代码里。用户想「把不用的功能收起来」时没有任何开关，
/// 只能忍着一排永远不点的按钮。
///
/// 本层只做三件事：
/// 1. 把「有哪些内置插件、开没开」变成一份可观察的数据；
/// 2. 开关写入 `Defaults`（`disabled_builtin_plugin_ids`，默认空 = 全部启用），重启后保持；
/// 3. 切换时**零重启即时生效** —— 先摘掉它在搜索卡上的接缝，再广播 `ffPluginsDidChange`，
///    各宿主收到通知后自行显隐自己的入口。
///
/// 铁律（计划原文）：AI 相关插件本轮全面暂停，这里绝不允许出现 `builtin.localAI`。

/// 内置插件在 UI 上的统一描述。
///
/// `tintToken` 用字符串而不是 `NSColor`：插件层不该 import AppKit，
/// 颜色映射留给渲染层（插件中心按 token 取色，深色模式自动适配）。
struct FFManagedPluginItem: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    /// 挂载位的人话描述（如「卡片头 · 底部抽屉」），插件中心直接上屏。
    let mountHint: String
    let iconSymbol: String
    let tintToken: String
    let isBuiltin: Bool
    /// 内置插件一律不可删除（只能停用）；第三方扩展才允许卸载。
    let removable: Bool
    var isEnabled: Bool
}

extension Notification.Name {
    /// 内置插件开关变化。宿主收到后只做「显隐自己的入口」这一件事，不重建窗口。
    static let ffPluginsDidChange = Notification.Name("ffPluginsDidChange")
}

@MainActor
final class FFPluginRegistry: ObservableObject {
    static let shared = FFPluginRegistry()

    /// 官方内置插件清单（顺序即插件中心的展示顺序）。
    @Published private(set) var builtinItems: [FFManagedPluginItem]

    private init() {
        builtinItems = FFBuiltinPlugins.definitions.map { definition in
            FFManagedPluginItem(id: definition.id,
                                name: definition.name,
                                summary: definition.summary,
                                mountHint: definition.mountHint,
                                iconSymbol: definition.iconSymbol,
                                tintToken: definition.tintToken,
                                isBuiltin: true,
                                removable: false,
                                isEnabled: !FFPluginRegistry.disabledIDs.contains(definition.id))
        }
    }

    /// 停用的内置插件 id（持久化）。
    static var disabledIDs: [String] { Defaults[.disabledBuiltinPluginIDs] }

    // MARK: - 查询

    func isEnabled(_ pluginID: String) -> Bool {
        builtinItems.first(where: { $0.id == pluginID })?.isEnabled ?? true
    }

    /// 供 SwiftUI 起始页 / 插件中心使用的闸门闭包。
    var isEnabledProvider: (String) -> Bool {
        { [weak self] id in self?.isEnabled(id) ?? true }
    }

    // MARK: - 开关

    /// 切换某个内置插件的启用状态，零重启即时生效。
    ///
    /// 顺序有讲究：先摘接缝（搜索卡上的筛选片要立刻消失），再落盘，最后广播。
    /// 反过来会出现「UI 已经隐藏、筛选片还挂在搜索卡上」的一帧错位。
    func setEnabled(_ enabled: Bool, for pluginID: String) {
        guard let index = builtinItems.firstIndex(where: { $0.id == pluginID }) else { return }
        guard builtinItems[index].isEnabled != enabled else { return }

        if pluginID == FFBuiltinPlugins.tagRulesID {
            TagRuleService.shared.setAutomationEnabled(enabled)
        }
        builtinItems[index].isEnabled = enabled
        var disabled = Self.disabledIDs
        if enabled {
            disabled.removeAll { $0 == pluginID }
            FFBuiltinPlugins.activate(pluginID: pluginID)
        } else {
            if !disabled.contains(pluginID) { disabled.append(pluginID) }
            FFBuiltinPlugins.deactivate(pluginID: pluginID)
        }
        Defaults[.disabledBuiltinPluginIDs] = disabled
        objectWillChange.send()
        NotificationCenter.default.post(name: .ffPluginsDidChange, object: pluginID)
    }

    /// 启动时把「已启用」的插件接缝装好（被停用的不装）。
    func installEnabledBuiltins() {
        TagRuleService.shared.setAutomationEnabled(isEnabled(FFBuiltinPlugins.tagRulesID))
        for item in builtinItems where item.isEnabled {
            FFBuiltinPlugins.activate(pluginID: item.id)
        }
    }

    /// 测试隔离：恢复成「全部启用」并清空搜索接缝（不写盘）。
    func resetForTesting() {
        TagRuleService.shared.setAutomationEnabled(true)
        for index in builtinItems.indices { builtinItems[index].isEnabled = true }
        Defaults[.disabledBuiltinPluginIDs] = []
        FFSearchExtensionRegistry.shared.removeAllForTesting()
        FFSearchExtensionRegistry.shared.installBuiltinDefaults()
        objectWillChange.send()
        NotificationCenter.default.post(name: .ffPluginsDidChange, object: nil)
    }
}
