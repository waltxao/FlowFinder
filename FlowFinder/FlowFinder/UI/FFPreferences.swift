import AppKit
import Defaults

// FFPreferences.swift — G08：用 Defaults 集中声明核心偏好，替代手写胶水。
//
// 关键约束（计划原文）：**必须兼容既有 UserDefaults key 名，不丢用户旧配置**。
// 因此这里每一个 Key 的字符串都与 FFUserDefaultsKeys 里那一条逐字相同 ——
// Defaults 只是给这些键加了类型、默认值与变更观察，键名本身零变化，
// 已经装过旧版的用户 Preferences 原样生效。
//
// 为什么值得换：旧写法每个设置项都要「读时自己兜默认值 + 写时自己 post 通知」，
// 兜默认值的地方一多就漂（例如 grid_icon_size 未存过时是 0，要靠 clamp 里判 >0 回退 112）。
// 现在默认值只在 Key 声明里出现一次，改完自动广播，消费方不必各自维护 posting。
extension Defaults.Keys {

    // MARK: - 外观

    /// 外观模式（1 浅 / 2 深 / 3 跟随系统）。真源仍在 Rust 设置里，
    /// 本键是 App 侧快速读取的镜像（ThemeManager.saveMode 同时写两处）。
    static let appearanceMode = Key<Int>(FFUserDefaultsKeys.themeMode) { 3 }

    // MARK: - 顶栏自定义（Plan 14+ · 第四批清理）

    // B4-1：已退役的 `pinnedTopBarSettings`（Wave 5 旧顶栏 Pin 列表）与
    // FFTopBarCoreItem.columnCount / ""columns"" 旧默认项已清理；现行真源只有下方
    // topBarCustomOrder / topBarMoreOrder（FFTopBarCustomItem）。

    /// 用户手动收进「更多」面板的顶栏内置按钮（旧 Plan 14 兼容键，默认空 = 全常驻）。
    static let hiddenTopBarCoreItems = Key<[String]>("hiddenTopBarCoreItems") { [] }

    /// 01 顶栏右侧统一自定义有序列表（`FFTopBarCustomItem.rawValue` 数组，方案 1 默认：总览 + 插件）。
    static let topBarCustomOrder = Key<[String]>("topbar_custom_order") {
        FFTopBarCustomItem.defaultTopBarOrder
    }

    /// 01 「更多 (⋯)」面板统一自定义有序列表（与 `topBarCustomOrder` 严格互斥，选项 A 仅含全局项与收纳工具）。
    static let topBarMoreOrder = Key<[String]>("topbar_more_order") {
        FFTopBarCustomItem.defaultMoreOrder
    }

    /// 02 专项：顶栏右侧 1/2/3 栏切换胶囊是否被用户手动收进「更多 (⋯)」面板（默认 false = 常驻顶栏）。
    static let topBarColumnSwitcherStashed = Key<Bool>("topbar_column_switcher_stashed") { false }

    // MARK: - 侧栏分区（Wave 5 · W5-2）

    /// 已折叠的侧栏分区（`favorites` / `places` / `tags` / `smartFolders`）。
    static let sidebarCollapsedSections = Key<[String]>("sidebarCollapsedSections") { [] }
    /// 已隐藏的侧栏分区（设置页可开关）。
    static let sidebarHiddenSections = Key<[String]>("sidebarHiddenSections") { [] }

    // MARK: - 04 · 暂存篮与顶部菜单栏浮窗

    /// 04-4：是否启用顶部菜单栏快捷浮窗图标（默认开）。
    static let menuBarShelfEnabled = Key<Bool>("menubar_shelf_enabled") { true }
    /// 04-4：菜单栏图标是否支持悬停 250ms 自动展开（关 = 仅点击展开，拖入文件仍 0ms 展开）。
    static let menuBarShelfHoverEnabled = Key<Bool>("menubar_shelf_hover_enabled") { true }
    /// 04-4：关闭最后一个主窗口后是否继续保留菜单栏常驻（默认开）。
    static let menuBarKeepRunningOnClose = Key<Bool>("menubar_keep_running_on_close") { true }

    // MARK: - 卡片轨道（Wave 8 · W8-2）

    /// 用户显式选择的栏数（1…4，默认 1 = 单栏）。
    ///
    /// **W8-2**：取代旧的 `singlePaneMode` 布尔 —— 布尔只能表达「1 栏 / 2 栏」，
    /// 而 W8-1 的 4 槽容器池要求 1/2/3/4 都能表达且可持久化。
    static let deckTargetColumns = Key<Int>("deckTargetColumns") { 1 }
    /// 侧边栏选中态风格："neutral"（默认，现代 Finder 中性灰）或 "accent"（系统强调色）。
    static let sidebarHighlightStyle = Key<String>("sidebarHighlightStyle") { "neutral" }

    // MARK: - 文件显示

    static let showHiddenFiles = Key<Bool>(FFUserDefaultsKeys.showHiddenFiles) { false }
    static let showSystemFiles = Key<Bool>(FFUserDefaultsKeys.showSystemFiles) { false }
    static let showFileTags = Key<Bool>(FFUserDefaultsKeys.showFileTags) { true }
    static let showFileExtensions = Key<Bool>(FFUserDefaultsKeys.showFileExtensions) { true }

    // MARK: - 密度与缩放

    /// 列表密度（compact / standard / relaxed 的 rawValue）。
    static let listDensity = Key<String>(FFUserDefaultsKeys.listDensity) { "standard" }
    /// 网格图标边长（pt）。旧实现的出厂值 112 是在读取处用 clamp(0) 兜出来的，
    /// 这里把它变成声明里的默认值，读取方直接取值即可。
    static let gridIconSize = Key<Double>(FFUserDefaultsKeys.gridIconSize) { 112 }
    /// 详情栏预览图标边长。真源默认值是 `FFDetailsLayoutPolicy.defaultIconSize` = 96，
    /// 这里必须同值 —— 两处口径不一致会让「没存过偏好」的用户看到两个尺寸。
    static let detailsPreviewSize = Key<Double>(FFUserDefaultsKeys.detailsPreviewSize) { 96 }
    /// 底坞展开卡缩略图边长（64–156pt）。
    static let inspectorThumbEdge = Key<Double>(FFUserDefaultsKeys.inspectorThumbEdge) { 84 }

    // MARK: - AI

    /// 本地 AI 物理开关（Kill Switch）。默认开。
    static let localAIEnabled = Key<Bool>(FFUserDefaultsKeys.localAIEnabled) { true }

    // MARK: - 启动与确认

    static let checkUpdateOnStartup = Key<Bool>(FFUserDefaultsKeys.checkUpdateOnStartup) { true }
    static let confirmFileOperations = Key<Bool>(FFUserDefaultsKeys.confirmFileOperations) { true }
    static let folderFirstSort = Key<Bool>(FFUserDefaultsKeys.folderFirstSort) { true }

    /// T09（Plan 07）· 列表视图显示目录占用空间。
    ///
    /// **默认关**：递归统计十万级文件的目录会让列表翻页卡顿，这个代价必须是用户显式选择的。
    /// 开启后由 `FFFolderSizeCalculator` 在 `.utility` 队列限流 2 并发异步计算，切目录即取消。
    static let calculateFolderSize = Key<Bool>(FFUserDefaultsKeys.calculateFolderSize) { false }

    // MARK: - M03 收口：计划点名的布局 / 主题 / 安全键

    /// 用户显式选过的强调色 hex（如 "#bf5af2"）。
    /// nil 表示「没选过」—— FFAccent.resolvedHex 据此回退到浅色 #0066CC / 深色 #0A84FF；
    /// 若这里给空串默认值，颜色选择器会读到一个非法 hex 而高亮丢失。
    static let accentHex = Key<String?>(FFAccent.storageKey) { nil }

    /// 侧栏宽度记忆（pt）。0 = 没记忆过，由 restoredSidebarWidth 回退出厂值。
    static let sidebarWidth = Key<Double>("sidebar_width") { 0 }
    /// 双面板中缝拖动后的左栏宽度记忆（pt）。0 = 没记忆过。
    static let paneLeftWidth = Key<Double>("pane_left_width") { 0 }
    /// 侧栏是否隐藏。
    static let sidebarHidden = Key<Bool>("sidebar_hidden") { false }
    /// 单/双面板模式记忆（true = 单栏）。
    static let singlePaneMode = Key<Bool>("single_pane_mode") { false }

    // MARK: - 启动与视图（M03：从裸 UserDefaults 收口）

    /// 「启动时打开」：0 上次位置 / 1 主目录 / 2 桌面（FFStartupPath.Choice）。
    static let startupLocation = Key<Int>(FFUserDefaultsKeys.startupLocation) { 0 }
    /// 新窗口默认视图（"list" / "grid"）。
    static let defaultViewMode = Key<String>(FFUserDefaultsKeys.defaultViewMode) { "list" }
    /// 拖拽默认行为（FFDragBehavior 的 rawValue）。
    static let defaultFileBehavior = Key<String>(FFUserDefaultsKeys.defaultFileBehavior) { "finder" }
    /// 刷新后保持选中。
    static let keepSelectionPosition = Key<Bool>(FFUserDefaultsKeys.keepSelectionPosition) { false }
    /// 删除确认的「不再询问」开关。
    static let deleteConfirmDisabled = Key<Bool>(FFUserDefaultsKeys.deleteConfirmDisabled) { false }
    /// 计划点名的 confirmDelete —— 与 confirmFileOperations 是**同一个底层键**，
    /// 语义为「删除/移动前确认」；两个名字并存只是为了让调用点读起来贴合语义。
    static let confirmDelete = Key<Bool>(FFUserDefaultsKeys.confirmFileOperations) { true }
    /// SMB 默认域 / 自动重连。
    static let smbDefaultDomain = Key<String>(FFUserDefaultsKeys.smbDefaultDomain) { "" }
    static let smbAutoReconnect = Key<Bool>(FFUserDefaultsKeys.smbAutoReconnect) { false }

    // MARK: - 会话恢复（M03：接管期 handOff 频繁读写，必须强类型）

    static let lastLeftPath = Key<String?>(FFStartupPath.lastLeftKey) { nil }
    static let lastRightPath = Key<String?>(FFStartupPath.lastRightKey) { nil }
    static let lastActivePane = Key<String?>(FFStartupPath.lastActivePaneKey) { nil }

    // MARK: - N06 玻璃材质

    /// Liquid Glass 样式档位（`FFLiquidGlassStyle` 的 rawValue：clear / tinted）。
    /// 缺省 clear —— 与设计稿「标准透明」一致，着色增强是用户显式选择。
    static let liquidGlassStyle = Key<String>(FFUserDefaultsKeys.liquidGlassStyle) { "clear" }

    // MARK: - 字号档位

    /// 全局 UI 字号档位（FFSizeLevel 的 rawValue）。
    static let uiSizeLevel = Key<String>(FFSizePreference.storageKey) { "comfortable" }

    // MARK: - P02-4（2026-12-03）顶栏 ⚙️ 快捷菜单可自定义项

    /// 顶栏 ⚙️ 快捷 Popover 里显示哪些项（`FFQuickPopoverItem` 的 rawValue 数组）。
    /// 默认 6 项 = 最常改的六件事；顺序始终按 `allCases` 走，不按这里的顺序。
    static let quickPopoverItems = Key<[String]>("quick_popover_items") { FFQuickPopoverItem.defaultRawValues }

    // MARK: - Q02（2026-12-03）起始页最近访问

    /// 起始页「最近访问」记下的目录（最多 8 条，最新在前）。
    ///
    /// 只存路径字符串：起始页只在真正打开目录时才写一条，读的时候再剔除已不存在的
    /// 路径（外置卷拔掉后不该留一条死路）。
    static let recentFolders = Key<[String]>("recent_folders") { [] }

    // MARK: - Q04（2026-12-03）内置插件开关

    /// 被停用的官方内置插件 id（默认空 = 全部启用）。
    ///
    /// 只存「停用」而不是「启用」：新增内置插件时老用户自动获得，不需要迁移。
    static let disabledBuiltinPluginIDs = Key<[String]>("disabled_builtin_plugin_ids") { [] }

    // MARK: - H01（Plan 08 · M2）卡头插件固定清单

    /// 卡头插件药丸里固定的插件 id，顺序即药丸内顺序（药丸内拖拽可调）。
    ///
    /// 默认只固定内置终端：卡头终端钮是历史唯一常驻入口，行为零变化。
    /// 上限 3 由 `FFCardHeaderPluginSlotStore.maxPinnedCount` 守护。
    static let pinnedCardHeaderPluginIDs = Key<[String]>("pinned_card_header_plugin_ids") {
        [FFBuiltinPlugins.terminalID]
    }
}

// MARK: - Plan 14+：可收进「更多」与拖回顶栏的内置按钮

/// 顶栏右侧允许收进「更多」或从「更多」拖回的内置按钮。
enum FFTopBarCoreItem: String, CaseIterable, Identifiable {
    case overview
    case plugins
    // B4-1：已退役的 `columnCount`（分栏数切换由现行 FFTopBarCustomItem 体系接管）已移除。

    var id: String { rawValue }

    /// 带前缀的拖拽令牌，避免与 `FFQuickPopoverItem.rawValue` 冲突。
    var dragToken: String { "core:\(rawValue)" }

    static func fromDragToken(_ token: String) -> FFTopBarCoreItem? {
        guard token.hasPrefix("core:") else { return nil }
        return FFTopBarCoreItem(rawValue: String(token.dropFirst(5)))
    }

    var title: String {
        switch self {
        case .overview: return "全部卡片总览"
        case .plugins: return "插件中心"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "macwindow.on.rectangle"
        case .plugins: return "puzzlepiece.extension"
        }
    }
}

// MARK: - 01 顶栏右侧与「更多 (⋯)」统一互斥自定义模型

/// 顶栏右侧与「更多 (⋯)」面板共享的唯一可自定义项集合（与锚点 任务环 / 更多 分离）。
///
/// 硬规则：
/// 1. 互斥单处存在：一项要么在 `topBarCustomOrder`，要么在 `topBarMoreOrder`，绝不两处重复；
/// 2. 彻底解耦（选项 A）：仅收录全局工具与全局设置，不包含目录专属视图设置；
/// 3. 默认：顶栏常驻 `[columns, search, overview, plugins]`，「更多」内 `[appearance, uiSizeLevel]`。
enum FFTopBarCustomItem: String, CaseIterable, Identifiable {
    case columns
    case overview
    case plugins
    /// P2-3：全局搜索（⌘⇧F）补入顶栏 / 「更多」可自定义列表与设置页清单。
    case search
    case tasks
    case appearance
    case uiSizeLevel

    var id: String { rawValue }

    /// 统一拖拽令牌（前缀 `tb01:` 防与其它拖拽类型冲突）。
    var dragToken: String { "tb01:\(rawValue)" }

    static func fromDragToken(_ token: String) -> FFTopBarCustomItem? {
        guard token.hasPrefix("tb01:") else { return nil }
        return FFTopBarCustomItem(rawValue: String(token.dropFirst(5)))
    }

    var title: String {
        switch self {
        case .columns: return "视图栏数"
        case .overview: return "全部卡片总览"
        case .plugins: return "插件中心"
        case .search: return "全局搜索"
        case .tasks: return "文件任务"
        case .appearance: return "外观"
        case .uiSizeLevel: return "字号"
        }
    }

    var symbol: String {
        switch self {
        case .columns: return "rectangle.split.2x1"
        case .overview: return "macwindow.on.rectangle"
        case .plugins: return "puzzlepiece.extension"
        case .search: return "magnifyingglass"
        case .tasks: return "arrow.down.circle"
        case .appearance: return "circle.lefthalf.filled"
        case .uiSizeLevel: return "textformat.size"
        }
    }

    /// 出厂默认顶栏常驻项（更多为固定锚点，不在此表）。
    static let defaultTopBarOrder: [String] = [
        Self.columns.rawValue,
        Self.search.rawValue,
        Self.overview.rawValue,
        Self.plugins.rawValue,
    ]

    /// 出厂默认「更多」面板项（文件任务收进「更多」后仅在有进行中任务时自动出现在顶栏；拖出到顶栏则常显）。
    static let defaultMoreOrder: [String] = [
        Self.tasks.rawValue,
        Self.appearance.rawValue,
        Self.uiSizeLevel.rawValue,
    ]

    /// 规范化两个列表：去重、过滤非法值、保证严格互斥且全集无遗漏。
    static func normalized(topBar: [String], more: [String]) -> (topBar: [String], more: [String]) {
        var seen = Set<String>()
        var cleanTop: [String] = []
        for raw in topBar where Self(rawValue: raw) != nil && !seen.contains(raw) {
            seen.insert(raw)
            cleanTop.append(raw)
        }
        var cleanMore: [String] = []
        for raw in more where Self(rawValue: raw) != nil && !seen.contains(raw) {
            seen.insert(raw)
            cleanMore.append(raw)
        }
        for item in Self.allCases where !seen.contains(item.rawValue) {
            seen.insert(item.rawValue)
            cleanMore.append(item.rawValue)
        }
        return (cleanTop, cleanMore)
    }

    /// 移至顶栏（或顶栏内重排）：严格互斥，先从两侧移除再插入目标位置。
    static func moveToTopBar(
        _ id: String,
        before target: String?,
        topBar: [String],
        more: [String]
    ) -> (topBar: [String], more: [String]) {
        guard Self(rawValue: id) != nil else { return normalized(topBar: topBar, more: more) }
        var state = normalized(topBar: topBar, more: more)
        state.topBar.removeAll { $0 == id }
        state.more.removeAll { $0 == id }
        if let target, let idx = state.topBar.firstIndex(of: target) {
            state.topBar.insert(id, at: idx)
        } else {
            state.topBar.append(id)
        }
        return state
    }

    /// 移至「更多」（或「更多」内重排）：严格互斥，先从两侧移除再插入目标位置。
    static func moveToMore(
        _ id: String,
        before target: String?,
        topBar: [String],
        more: [String]
    ) -> (topBar: [String], more: [String]) {
        guard Self(rawValue: id) != nil else { return normalized(topBar: topBar, more: more) }
        var state = normalized(topBar: topBar, more: more)
        state.topBar.removeAll { $0 == id }
        state.more.removeAll { $0 == id }
        if let target, let idx = state.more.firstIndex(of: target) {
            state.more.insert(id, at: idx)
        } else {
            state.more.append(id)
        }
        return state
    }

    /// 恢复方案 1 出厂默认布局。
    static func resetToDefaults() -> (topBar: [String], more: [String]) {
        (defaultTopBarOrder, defaultMoreOrder)
    }
}

// MARK: - P02-4：顶栏 ⚙️ 快捷菜单的可配置项

/// 顶栏齿轮弹出的快捷 Popover 里能放哪些开关。
///
/// 为什么做成可配置：8 个分区 60+ 个开关里，每个人天天动的就那么三五个；
/// 固定清单一定会有人嫌「想改的那个不在里面」。用户自己勾选，才是唯一不会错的默认。
enum FFQuickPopoverItem: String, CaseIterable, Identifiable {
    case appearance
    case paneMode
    case showHiddenFiles
    case showFileExtensions
    case folderFirstSort
    case listDensity
    case showFileTags
    case showSystemFiles
    case gridIconSize
    case uiSizeLevel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外观模式（浅色 / 深色 / 自动）"
        case .paneMode: return "单栏专注模式"
        case .showHiddenFiles: return "显示隐藏文件"
        case .showFileExtensions: return "显示文件后缀"
        case .folderFirstSort: return "文件夹优先排序"
        case .listDensity: return "列表行距密度"
        case .showFileTags: return "显示文件标签"
        case .showSystemFiles: return "显示系统文件"
        case .gridIconSize: return "网格图标大小"
        case .uiSizeLevel: return "全局字号档位"
        }
    }

    /// 该项的 SF Symbol（快捷面板 / 顶栏常驻圆钮共用）。
    var symbol: String {
        switch self {
        case .appearance: return "circle.lefthalf.filled"
        case .paneMode: return "rectangle.split.2x1"
        case .showHiddenFiles: return "eye"
        case .showFileExtensions: return "doc.badge.gearshape"
        case .folderFirstSort: return "folder.badge.minus"
        case .listDensity: return "line.3.horizontal.decrease"
        case .showFileTags: return "tag"
        case .showSystemFiles: return "gearshape.2"
        case .gridIconSize: return "square.grid.2x2"
        case .uiSizeLevel: return "textformat.size"
        }
    }

    /// 默认勾选：外观 / 单栏 / 隐藏文件 / 后缀 / 文件夹优先 / 行距 —— 日常最高频的六项。
    static let defaultRawValues: [String] = [
        Self.appearance.rawValue,
        Self.paneMode.rawValue,
        Self.showHiddenFiles.rawValue,
        Self.showFileExtensions.rawValue,
        Self.folderFirstSort.rawValue,
        Self.listDensity.rawValue,
    ]
}

// MARK: - 兼容层：补上「写入口忘了发通知」的缺口

/// FFPrefs 的职责只有一个：让**任何**写入口都能驱动既有通知消费方。
///
/// 旧代码里每个写入口都自己 `NotificationCenter.default.post(...)`，漏一处就出现
/// 「滑杆动了、网格没跟」这类不同步（SwiftUI 设置卡的 boolBinding 就是只写值、
/// 一个通知都不发，于是「显示隐藏文件」开关拨完两栏不刷新）。
/// 现在这些键统一在这里被观察，写入口只需写值即可。
///
/// 刻意**不**删除既有调用点里的 post：那些通知消费方做的是「重读 + reload」，
/// 重复触发只是多刷一次；漏触发才是用户可见的故障。这里只补缺口，不动既有链路。
enum FFPrefs {

    /// 观察令牌（App 生命周期内常驻，不主动释放）。
    private static var observations: [Defaults.Observation] = []
    private static var isStarted = false

    /// 在 App 启动早期调用一次（幂等）。
    static func start() {
        guard !isStarted else { return }
        isStarted = true

        observations.append(
            Defaults.observe(.listDensity, options: []) { _ in
                NotificationCenter.default.post(name: .listDensityChanged, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.gridIconSize, options: []) { _ in
                NotificationCenter.default.post(name: .gridIconSizeChanged, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.detailsPreviewSize, options: []) { _ in
                NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.showHiddenFiles, options: []) { _ in
                NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.showFileTags, options: []) { _ in
                NotificationCenter.default.post(name: .refreshFileTags, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.showFileExtensions, options: []) { _ in
                NotificationCenter.default.post(name: .refreshFileExtensions, object: nil)
            }
        )
        // P02-3（2026-12-03）：⚙️ 快捷 Popover 里也能拨「显示系统文件」与「文件夹优先排序」，
        // 这两项原来只有旧设置窗在写、写完自己 post，收口到 SwiftUI 卡 + Popover 之后
        // 必须由这里统一补广播，否则拨完两栏不刷新（用户看到「开关动了但列表没变」）。
        observations.append(
            Defaults.observe(.showSystemFiles, options: []) { _ in
                NotificationCenter.default.post(name: .refreshSystemFiles, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.folderFirstSort, options: []) { _ in
                NotificationCenter.default.post(name: .folderFirstSortChanged, object: nil)
            }
        )
        // T09（Plan 07）：计算文件夹大小开关的广播。任何写入口（设置卡 / 快捷 Popover /
        // defaults 命令行）都经由这条观察驱动列表刷新，写入口不必各自 post。
        observations.append(
            Defaults.observe(.calculateFolderSize, options: []) { _ in
                NotificationCenter.default.post(name: .calculateFolderSizeChanged, object: nil)
            }
        )
        observations.append(
            Defaults.observe(.localAIEnabled, options: []) { _ in
                NotificationCenter.default.post(name: .ffLocalAIEnabledChanged, object: nil)
            }
        )
    }
}
