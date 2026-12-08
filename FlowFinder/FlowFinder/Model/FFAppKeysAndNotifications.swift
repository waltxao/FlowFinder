import Foundation

// W03（Plan 08 · M3）：从 `UI/FFCommon.swift`（1808 行）迁出的无 UI 依赖常量。
//
// 为什么单独一个文件：`FFUserDefaultsKeys` 是纯字符串常量表，被 Model / Service /
// AppDelegate 各自 import 使用，却一直挂在 1800 行的 UI 汇聚文件里 —— 任何模型层
// 想读一个键名，都要顺带把整个 UI 层拖进依赖。搬到 Model 后，键名成为真正的中立契约。
//
// 迁出方式：整块原样搬迁，键名与取值一字未改（既有配置零迁移）。

// MARK: - FFUserDefaultsKeys

/// 统一管理所有 UserDefaults key 常量
/// 消除散布在各文件中的字符串字面量
enum FFUserDefaultsKeys {
    static let showHiddenFiles = "show_hidden_files"
    static let themeMode = "appearance_mode"
    // v0.6.9: 文件夹显示配置
    static let showFileTags = "show_file_tags"
    static let showFileExtensions = "show_file_extensions"
    static let showSystemFiles = "show_system_files"

    // 设置页：通用
    static let startupLocation = "startup_location"
    static let checkUpdateOnStartup = "check_update_on_startup"
    static let defaultViewMode = "default_view_mode"
    static let confirmFileOperations = "confirm_file_operations"
    static let defaultFileBehavior = "default_file_behavior"
    // 设置页：文件管理
    static let folderFirstSort = "folder_first_sort"
    /// T09（Plan 07）· 列表视图「计算文件夹大小」开关（默认关）。
    /// 键名与 `Defaults.Keys.calculateFolderSize` 逐字相同，老用户配置零迁移。
    static let calculateFolderSize = "calculate_folder_size"
    static let keepSelectionPosition = "keep_selection_position"
    // 设置页：SMB
    static let smbDefaultDomain = "smb_default_domain"
    static let smbAutoReconnect = "smb_auto_reconnect"
    // 设置页：快捷键（MainMenu 读取并应用到菜单项）
    static let shortcutNewFolder = "shortcut_new_folder"
    static let shortcutOpenFile = "shortcut_open_file"
    static let shortcutCloseWindow = "shortcut_close_window"
    static let shortcutCopy = "shortcut_copy"
    static let shortcutCut = "shortcut_cut"
    static let shortcutPaste = "shortcut_paste"
    static let shortcutSelectAll = "shortcut_select_all"
    static let shortcutTrash = "shortcut_trash"
    static let shortcutUndo = "shortcut_undo"
    static let shortcutRedo = "shortcut_redo"
    static let shortcutListView = "shortcut_list_view"
    static let shortcutGridView = "shortcut_grid_view"
    static let shortcutRefresh = "shortcut_refresh"
    static let shortcutSearch = "shortcut_search"
    static let shortcutDuplicateScan = "shortcut_duplicate_scan"
    static let shortcutTaskPanel = "shortcut_task_panel"
    static let shortcutQuicklook = "shortcut_quicklook"
    static let shortcutDuplicate = "shortcut_duplicate"
    static let shortcutConnectServer = "shortcut_connect_server"
    static let shortcutPreferences = "shortcut_preferences"
    // 标签（侧边栏/设置页/标签弹窗共享存储）
    static let sidebarTags = "SidebarTags"

    // v0.8.1 Task 2.3：AI 输入条 ⌘K（从「连接服务器…」让位，后者改 ⌘⇧K）
    static let shortcutAICommand = "shortcut_ai_command"

    // Wave2 P0-3：运行时键位设置键（暂无录制器 UI，由 ShortcutCenter 读取，缺省回退内置默认值）
    static let shortcutRename = "shortcut_rename"
    static let shortcutDelete = "shortcut_delete"
    static let shortcutGoUp = "shortcut_go_up"

    /// 全部快捷键设置键（设置页「恢复默认」统一清空）
    static let allShortcutKeys: [String] = [
        shortcutNewFolder, shortcutOpenFile, shortcutCloseWindow, shortcutCopy,
        shortcutCut, shortcutPaste, shortcutSelectAll, shortcutTrash,
        shortcutUndo, shortcutRedo, shortcutListView, shortcutGridView,
        shortcutRefresh, shortcutSearch, shortcutDuplicateScan, shortcutTaskPanel,
        shortcutQuicklook, shortcutDuplicate, shortcutConnectServer, shortcutPreferences,
        shortcutAICommand, shortcutTerminalDrawer,
        shortcutRename, shortcutDelete, shortcutGoUp,
    ]

    // v0.8.1 Task 2.3：AI 物理 Kill Switch（右键底坞 ✦ 圆钮切换；关闭后降级为极速搜索）
    static let localAIEnabled = "local_ai_enabled"

    // v0.8.1 Task 4.3：内置终端抽屉键位（⌘'）
    static let shortcutTerminalDrawer = "shortcut_terminal_drawer"

    // 任务 T12: 删除确认"不再询问"开关（全入口统一读取；勾选后跳过确认弹窗直接执行）
    static let deleteConfirmDisabled = "delete_confirm_disabled"

    // Wave4 Task 4: 视图密度与缩放（列表密度三档 + 网格图标大小，跨会话记忆）
    static let listDensity = "list_density"
    static let gridIconSize = "grid_icon_size"
    // 2026-10-21 UI/UX 精修：详情检查器预览图标大小（48–96，默认 64）
    static let detailsPreviewSize = "details_preview_size"
    /// F05：底坞 245pt 展开卡缩略图边长（64–156pt）。
    static let inspectorThumbEdge = "dock_inspector_thumb_edge"

    /// N06（2026-12-02）：Liquid Glass 样式档位（`FFLiquidGlassStyle` 的 rawValue）。
    /// 缺省 `clear`（标准透明），用户可在设置卡外观分区切到 `tinted`。
    static let liquidGlassStyle = "liquid_glass_style"
}

