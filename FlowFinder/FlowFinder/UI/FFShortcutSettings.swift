import Foundation

/// 快捷键设置的真值桥：默认键位来自 FFKeyboardContract，冲突检测覆盖所有可自定义项。
enum FFShortcutSettings {

    /// 设置页存储键 → 键盘契约动作（仅映射契约中存在的动作）。
    static let contractActions: [String: FFShortcutAction] = [
        FFUserDefaultsKeys.shortcutNewFolder: .newFolder,
        FFUserDefaultsKeys.shortcutCloseWindow: .closeWindow,
        FFUserDefaultsKeys.shortcutTrash: .moveToTrash,
        FFUserDefaultsKeys.shortcutRename: .rename,
        FFUserDefaultsKeys.shortcutQuicklook: .quickLook,
        FFUserDefaultsKeys.shortcutDuplicate: .duplicate,
        FFUserDefaultsKeys.shortcutSearch: .search,
        FFUserDefaultsKeys.shortcutDuplicateScan: .duplicateScan,
        FFUserDefaultsKeys.shortcutPreferences: .settings,
        FFUserDefaultsKeys.shortcutGoUp: .up,
        // v0.8.1 Task 2.3：⌘K → AI 输入条（底坞 ✦ 圆钮同入口）。
        FFUserDefaultsKeys.shortcutAICommand: .aiCommand,
        // v0.8.1 Task 4.3：⌘' → 内置终端抽屉。
        FFUserDefaultsKeys.shortcutTerminalDrawer: .terminalDrawer,
    ]

    /// 契约之外的默认展示（与 MainMenu 的默认键位一致）。
    static let fallbackDefaults: [String: String] = [
        FFUserDefaultsKeys.shortcutOpenFile: "⌘O",
        FFUserDefaultsKeys.shortcutCopy: "⌘C",
        FFUserDefaultsKeys.shortcutCut: "⌘X",
        FFUserDefaultsKeys.shortcutPaste: "⌘V",
        FFUserDefaultsKeys.shortcutSelectAll: "⌘A",
        FFUserDefaultsKeys.shortcutUndo: "⌘Z",
        FFUserDefaultsKeys.shortcutRedo: "⌘⇧Z",
        FFUserDefaultsKeys.shortcutListView: "⌥⌘1",
        FFUserDefaultsKeys.shortcutGridView: "⌥⌘2",
        FFUserDefaultsKeys.shortcutRefresh: "⌘R",
        FFUserDefaultsKeys.shortcutTaskPanel: "⌘0",
        // v0.8.1 Task 2.3：⌘K 归 AI 输入条（FFKeyboardContract.aiCommand），连接服务器让位到 ⌘⇧K。
        FFUserDefaultsKeys.shortcutConnectServer: "⌘⇧K",
        FFUserDefaultsKeys.shortcutDelete: "⌘⌫",
    ]

    static let titles: [String: String] = [
        FFUserDefaultsKeys.shortcutNewFolder: "新建文件夹",
        FFUserDefaultsKeys.shortcutOpenFile: "打开文件",
        FFUserDefaultsKeys.shortcutCloseWindow: "关闭窗口",
        FFUserDefaultsKeys.shortcutCopy: "复制",
        FFUserDefaultsKeys.shortcutCut: "剪切",
        FFUserDefaultsKeys.shortcutPaste: "粘贴",
        FFUserDefaultsKeys.shortcutSelectAll: "全选",
        FFUserDefaultsKeys.shortcutTrash: FFNaming.moveToTrashBase,
        FFUserDefaultsKeys.shortcutUndo: "撤销",
        FFUserDefaultsKeys.shortcutRedo: "重做",
        FFUserDefaultsKeys.shortcutListView: "列表视图",
        FFUserDefaultsKeys.shortcutGridView: "图标视图",
        FFUserDefaultsKeys.shortcutRefresh: "刷新",
        FFUserDefaultsKeys.shortcutSearch: "搜索",
        FFUserDefaultsKeys.shortcutDuplicateScan: "重复文件扫描",
        FFUserDefaultsKeys.shortcutTaskPanel: "任务中心",
        FFUserDefaultsKeys.shortcutQuicklook: "Quick Look 预览",
        FFUserDefaultsKeys.shortcutDuplicate: FFNaming.makeDuplicateTitle,
        FFUserDefaultsKeys.shortcutConnectServer: "连接服务器",
        FFUserDefaultsKeys.shortcutTerminalDrawer: "内置终端",
        FFUserDefaultsKeys.shortcutPreferences: "设置",
        FFUserDefaultsKeys.shortcutRename: "重命名",
        FFUserDefaultsKeys.shortcutDelete: "删除",
        FFUserDefaultsKeys.shortcutGoUp: "上一级",
        FFUserDefaultsKeys.shortcutAICommand: "AI 输入条",
    ]

    static func defaultDisplay(for storageKey: String) -> String? {
        if let action = contractActions[storageKey] {
            return FFKeyboardContract.shortcut(for: action).display
        }
        return fallbackDefaults[storageKey]
    }

    static func effectiveDisplay(for storageKey: String,
                                 stored: [String: String]) -> String? {
        stored[storageKey] ?? defaultDisplay(for: storageKey)
    }

    /// 返回与 display 冲突的另一项存储键；无冲突返回 nil。
    static func conflict(for display: String,
                         storageKey: String,
                         stored: [String: String]) -> String? {
        let trimmed = display.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return FFUserDefaultsKeys.allShortcutKeys.first { key in
            key != storageKey && effectiveDisplay(for: key, stored: stored) == trimmed
        }
    }

    static func title(for storageKey: String) -> String {
        titles[storageKey] ?? storageKey
    }

    static func storedShortcuts(_ defaults: UserDefaults = .standard) -> [String: String] {
        var result: [String: String] = [:]
        for key in FFUserDefaultsKeys.allShortcutKeys {
            if let value = defaults.string(forKey: key) {
                result[key] = value
            }
        }
        return result
    }

    // MARK: - Plan 10A · T6：快捷键目录真源（从已退役的 AppKit 设置窗迁出）

    /// 设置页「快捷键」分区实际渲染的存储键（顺序即界面顺序）。
    ///
    /// 旧实现在 `SettingsWindowController.shortcutCatalog` 里内联了 22 条三元组，
    /// 而 SwiftUI 设置卡又自己 `ForEach(FFUserDefaultsKeys.allShortcutKeys)` 另排一遍 ——
    /// 两套列表只靠一条测试勉强对齐。现在目录收口到这里：`allShortcutKeys` 是**能改的键**，
    /// 本目录是**页面上列出来的键**，两者的差集由 `FFPlan10AFoundationTests` 钉死为空。
    static let catalogStorageKeys: [String] = [
        FFUserDefaultsKeys.shortcutNewFolder,
        FFUserDefaultsKeys.shortcutOpenFile,
        FFUserDefaultsKeys.shortcutCloseWindow,
        FFUserDefaultsKeys.shortcutCopy,
        FFUserDefaultsKeys.shortcutCut,
        FFUserDefaultsKeys.shortcutPaste,
        FFUserDefaultsKeys.shortcutSelectAll,
        FFUserDefaultsKeys.shortcutTrash,
        FFUserDefaultsKeys.shortcutUndo,
        FFUserDefaultsKeys.shortcutRedo,
        FFUserDefaultsKeys.shortcutListView,
        FFUserDefaultsKeys.shortcutGridView,
        FFUserDefaultsKeys.shortcutRefresh,
        FFUserDefaultsKeys.shortcutSearch,
        FFUserDefaultsKeys.shortcutDuplicateScan,
        FFUserDefaultsKeys.shortcutTaskPanel,
        FFUserDefaultsKeys.shortcutQuicklook,
        FFUserDefaultsKeys.shortcutDuplicate,
        FFUserDefaultsKeys.shortcutConnectServer,
        FFUserDefaultsKeys.shortcutPreferences,
        // v0.8.1 Task 2.3 / 4.3：这两条早已在 FFUserDefaultsKeys 与 FFShortcutSettings 注册，
        // 但设置页的列表没收录 —— 用户在界面上既看不到、也改不了，只能靠 defaults write。
        FFUserDefaultsKeys.shortcutAICommand,
        FFUserDefaultsKeys.shortcutTerminalDrawer,
        // Plan 10A：迁移时发现旧 AppKit 目录（22 条）比「可改键位」表少了这三条 ——
        // 也就是说重命名 / 删除 / 上一层在旧设置页里同样看不见、改不了。
        // 补齐后本目录与 `FFUserDefaultsKeys.allShortcutKeys` 逐条对齐（顺序也一致），
        // 由 `FFPlan10AFoundationTests` 钉死「两侧集合相等」。
        FFUserDefaultsKeys.shortcutRename,
        FFUserDefaultsKeys.shortcutDelete,
        FFUserDefaultsKeys.shortcutGoUp,
    ]

    /// 供测试断言：目录每一行的展示串（必须与键位默认值一致）。
    static var catalogDisplayTexts: [String] {
        catalogStorageKeys.compactMap { effectiveDisplay(for: $0, stored: storedShortcuts()) }
    }
}
