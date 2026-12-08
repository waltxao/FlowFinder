import AppKit
import Defaults

/// H01（Plan 08 · M2）：L3 复合组件层 —— 卡头插件槽的固定清单与持久化。
///
/// 卡头右侧那枚「插件药丸」要回答三个问题：
/// 1. 哪些插件允许出现在卡头？（只有挂载位在卡片内的内置插件）
/// 2. 用户固定了哪几枚、顺序如何？（持久化，重启后保持）
/// 3. 插件被停用后怎么办？（立即从卡头消失，但固定记录保留，重新启用即回来）
///
/// 依赖铁律：本层只读 `FFPluginRegistry`（纯模型单例）与 `Defaults`，
/// 不引用 `MainWindowController` / `AppCoordinator` / 任何窗口级对象。
enum FFCardHeaderPluginSlotStore {

    /// 卡头最多固定 3 枚（再多会挤压右侧三颗圆钮，窄卡直接溢出）。
    static let maxPinnedCount = 3

    /// 允许出现在卡头的内置插件（挂载位含「卡片头」语义的三个）。
    /// 暂存篮挂侧栏、标签规则挂工具卡，都不在卡头候选里。
    static let eligiblePluginIDs: [String] = [
        FFBuiltinPlugins.terminalID,
        FFBuiltinPlugins.folderSyncID,
        FFBuiltinPlugins.dedupID,
    ]

    /// 默认固定清单：只固定内置终端（历史行为：卡头 `>_` 是唯一常驻入口）。
    static var defaultPinnedIDs: [String] { [FFBuiltinPlugins.terminalID] }

    // MARK: - 读

    /// 当前固定清单（已按「候选内 + 去重 + 上限 3」清洗）。
    static func pinnedIDs(defaults: UserDefaults = .standard) -> [String] {
        let raw = loadRaw(defaults: defaults)
        return sanitize(raw)
    }

    /// 清洗：只留候选内的、去重、截断到上限；空清单回落到默认值。
    static func sanitize(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in raw where eligiblePluginIDs.contains(id) {
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            result.append(id)
            if result.count >= maxPinnedCount { break }
        }
        return result.isEmpty ? defaultPinnedIDs : result
    }

    /// 当前固定清单里**已启用**的那些（插件停用即刻从卡头消失）。
    @MainActor
    static func visiblePinnedIDs(defaults: UserDefaults = .standard) -> [String] {
        pinnedIDs(defaults: defaults).filter { FFPluginRegistry.shared.isEnabled($0) }
    }

    /// 是否已固定某插件。
    static func isPinned(_ pluginID: String, defaults: UserDefaults = .standard) -> Bool {
        pinnedIDs(defaults: defaults).contains(pluginID)
    }

    // MARK: - 写

    /// 固定 / 取消固定。固定时超上限则丢掉最旧的一枚（FIFO），并广播刷新。
    /// - Returns: 变更后的清单（供调用方直接刷新 UI，不必再读一次）。
    @discardableResult
    static func togglePin(pluginID: String, defaults: UserDefaults = .standard) -> [String] {
        guard eligiblePluginIDs.contains(pluginID) else { return pinnedIDs(defaults: defaults) }
        var current = pinnedIDs(defaults: defaults)
        if let index = current.firstIndex(of: pluginID) {
            current.remove(at: index)
        } else {
            current.append(pluginID)
            if current.count > maxPinnedCount { current.removeFirst(current.count - maxPinnedCount) }
        }
        let cleaned = current.isEmpty ? [String]() : sanitizeKeepingEmpty(current)
        saveRaw(cleaned, defaults: defaults)
        notifyChange()
        return cleaned
    }

    /// 药丸内拖拽排序：把 `from` 处的插件挪到 `to` 处（越界自动夹紧）。
    @discardableResult
    static func movePinnedPlugin(from: Int, to: Int, defaults: UserDefaults = .standard) -> [String] {
        var current = pinnedIDs(defaults: defaults)
        guard current.indices.contains(from) else { return current }
        let target = max(0, min(current.count - 1, to))
        guard target != from else { return current }
        let moved = current.remove(at: from)
        current.insert(moved, at: target)
        saveRaw(current, defaults: defaults)
        notifyChange()
        return current
    }

    /// 恢复默认固定清单（供插件中心「恢复默认」使用）。
    static func resetToDefault(defaults: UserDefaults = .standard) {
        saveRaw(defaultPinnedIDs, defaults: defaults)
        notifyChange()
    }

    // MARK: - 存储

    private static func loadRaw(defaults: UserDefaults) -> [String] {
        Defaults[.pinnedCardHeaderPluginIDs]
    }

    private static func saveRaw(_ ids: [String], defaults: UserDefaults) {
        Defaults[.pinnedCardHeaderPluginIDs] = ids
    }

    /// 允许空清单（用户可能主动把三枚都取消固定，只留拼图收纳钮）。
    private static func sanitizeKeepingEmpty(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in raw where eligiblePluginIDs.contains(id) {
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            result.append(id)
            if result.count >= maxPinnedCount { break }
        }
        return result
    }

    private static func notifyChange() {
        NotificationCenter.default.post(name: .ffCardHeaderPinnedPluginsDidChange, object: nil)
    }
}

extension Notification.Name {
    /// 卡头插件固定清单变化（Pin / 拖拽排序 / 恢复默认）。
    static let ffCardHeaderPinnedPluginsDidChange = Notification.Name("ffCardHeaderPinnedPluginsDidChange")
}
