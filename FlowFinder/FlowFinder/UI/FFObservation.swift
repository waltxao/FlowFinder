import AppKit
import Foundation

// FFObservation.swift — L1 第二轴「数据流统一」（§5.17 通知注册中心）第一批：
// ① 全部自定义 Notification.Name 集中定义（原 11 处 extension Notification.Name 块，
//    自 8 文件收拢，注释与字符串值原样保留——使用方 .ffTagCacheWarmed 等调用零改动）。
// ② observe/post helper（token 式自动清理，替代手工 addObserver/removeObserver 配对）——
//    第二批接线时逐点替换，本文件先提供能力。

extension Notification.Name {
    // —— 原 UI/FFCommon.swift ——
    /// 标签缓存预热完成（2026-10-20 #4）——列表据此刷新标签色点
    static let ffTagCacheWarmed = Notification.Name("FFTagCacheWarmed")
    // 窗口/视图相关
    static let openSettings = Notification.Name("OpenSettings")

    /// v0.8.1 Task 4.4：设置卡片切换 AI 路由 / Kill Switch 后广播，AI 条据此换图标。
    static let ffLocalAIEnabledChanged = Notification.Name("FFLocalAIEnabledChanged")
    /// 2026-10-19 #10：侧栏显隐（侧栏按钮或 ⌥⌘S 发出，窗口统一执行动画）
    static let sidebarDidToggleVisibility = Notification.Name("FFSidebarDidToggleVisibility")
    static let refreshHiddenFiles = Notification.Name("refreshHiddenFiles")
    static let appearanceChanged = Notification.Name("AppearanceChanged")
    // v0.6.9: 文件夹显示配置变更通知
    static let refreshFileTags = Notification.Name("refreshFileTags")
    static let refreshFileExtensions = Notification.Name("refreshFileExtensions")
    static let refreshSystemFiles = Notification.Name("refreshSystemFiles")
    /// P02-3（2026-12-03）：文件夹优先排序变更（SwiftUI 设置卡 / ⚙️ Popover 写入口）。
    static let folderFirstSortChanged = Notification.Name("folderFirstSortChanged")
    /// T09（Plan 07）：列表「计算文件夹大小」开关变更。消费方据此刷新大小列。
    static let calculateFolderSizeChanged = Notification.Name("calculateFolderSizeChanged")

    // 任务相关
    static let taskProgressUpdated = Notification.Name("TaskProgressUpdated")
    static let taskCompleted = Notification.Name("TaskCompleted")

    // 标签相关
    static let fileListAddTag = Notification.Name("FileListAddTag")
    /// B3 Task 6：侧栏标签区「管理标签…」→ 打开标签管理工具标签页
    static let openTagManagerRequested = Notification.Name("FFOpenTagManagerRequested")
    // 文件内容变更（重命名等数量不变的操作）→ 列表/网格强制刷新
    static let fileListContentChanged = Notification.Name("FileListContentChanged")

    // SMB 网络卷断连重连
    static let smbVolumeDisconnected = Notification.Name("SMBVolumeDisconnected")
    static let smbVolumeReconnected = Notification.Name("SMBVolumeReconnected")
    static let smbVolumeReconnectFailed = Notification.Name("SMBVolumeReconnectFailed")

    // 快捷键设置变更（设置页录制保存后广播；MainMenu 监听后刷新菜单快捷键）
    static let shortcutsChanged = Notification.Name("FFShortcutsChanged")

    // Wave2 P0-4（多窗口）：FSEvents 文件系统变更广播。FSEvents watcher 是 CoreBridge
    // 进程级单例（重复 start 会先 stop 旧 watcher），故挂在 AppDelegate 生命周期上，
    // 变更经此通知广播，各 MainWindowController 自行判断影响并刷新本窗口面板。
    static let fileSystemDidChange = Notification.Name("FFFileSystemDidChange")

    // Wave4 Task 4: 列表密度 / 网格图标大小变更广播（设置页与手势双入口共用，
    // 所有 FileListView / FileGridView / 设置滑杆监听后同步刷新）
    static let listDensityChanged = Notification.Name("FFListDensityChanged")
    /// 批次 1：文件夹优先排序偏好变化，窗口收到后刷新两侧面板
    static let sortPreferencesChanged = Notification.Name("FFSortPreferencesChanged")
    static let gridIconSizeChanged = Notification.Name("FFGridIconSizeChanged")

    // —— 原 UI/FFCommon.swift ——
    /// 强调色变更通知（由 FFAccent.set 广播，监听者收到后刷新 UI）
    static let accentColorChanged = Notification.Name("FFAccentColorChanged")
    /// N06：Liquid Glass 样式档位变更（由 `FFLiquidGlassStyle.commit` 广播）。
    /// 玻璃宿主全是 NSHostingView，只能靠这条通知重建 rootView 才能看到新档位。
    static let liquidGlassStyleChanged = Notification.Name("FFLiquidGlassStyleChanged")
    /// 详情栏布局尺寸（高度/图标区宽/列宽）变更广播：左右两个面板的详情栏互相同步
    static let FFDetailsBarLayoutChanged = Notification.Name("FFDetailsBarLayoutChanged")
    /// 详情预览图标大小变更广播（应用级设置，两个详情栏同步）
    static let detailsPreviewSizeChanged = Notification.Name("FFDetailsPreviewSizeChanged")

    // —— 原 UI/FFCommon.swift ——
    static let fileListDidOpenInNewTab = Notification.Name("fileListDidOpenInNewTab")

    // —— 原 UI/FFVisualTokens.swift ——
    static let ffSizePreferenceChanged = Notification.Name("ffSizePreferenceChanged")

    // —— 原 UI/FileListView.swift ——
    static let fileListDidCopy = Notification.Name("fileListDidCopy")
    static let fileListDidCut = Notification.Name("fileListDidCut")
    static let fileListDidPaste = Notification.Name("fileListDidPaste")
    static let fileListDidCopyToOther = Notification.Name("fileListDidCopyToOther")
    static let fileListDidMoveToOther = Notification.Name("fileListDidMoveToOther")
    static let fileListDidOpenInOther = Notification.Name("fileListDidOpenInOther")
    static let fileListRequestQuickLook = Notification.Name("fileListRequestQuickLook")
    static let fileListDidAddFavorite = Notification.Name("fileListDidAddFavorite")
    /// C13: 标签变更通知（新建/切换标签后通知侧边栏刷新）
    static let fileListTagsChanged = Notification.Name("FileListTagsChanged")
    /// F9-C: 请求显示"显示简介"独立窗口（仿访达 Get Info）
    static let fileListShowInfo = Notification.Name("FileListShowInfo")
    /// J3-10: 请求弹出「批量整理」预览 Sheet
    static let fileListBatchOrganize = Notification.Name("fileListBatchOrganize")

    // —— 原 UI/SidebarView.swift ——
    static let sidebarDidSelectDirectory = Notification.Name("sidebarDidSelectDirectory")
    static let paneDidActivate = Notification.Name("paneDidActivate")
    /// 任务 F11-8: 侧边栏标签点击筛选通知（问题3）。
    /// object 携带被点击的 Tag，MainWindowController 据此设置当前活动面板的 tagFilter
    static let sidebarDidSelectTag = Notification.Name("sidebarDidSelectTag")
    /// 任务 F11-8: 活动面板/标签筛选变化通知，侧边栏据此更新标签高亮
    static let paneTagFilterChanged = Notification.Name("paneTagFilterChanged")
    /// v0.8.0 P1: 收藏右键菜单三项窗口级动作（object 携带发起方 outlineView，userInfo["path"]）
    /// 窗口的创建/持有归 MainWindowController，SidebarView 只发意图，不直接建窗
    static let sidebarDidRequestOpenInNewTab = Notification.Name("sidebarDidRequestOpenInNewTab")
    static let sidebarDidRequestOpenInNewWindow = Notification.Name("sidebarDidRequestOpenInNewWindow")
    static let sidebarDidRequestShowFavoriteInfo = Notification.Name("sidebarDidRequestShowFavoriteInfo")
    /// 2026-10-18 #3：侧栏顶部单/双窗口切换按钮
    static let sidebarDidTogglePaneMode = Notification.Name("sidebarDidTogglePaneMode")

    // —— 原 Model/TagRules.swift ——
    /// 规则批量执行完成（userInfo: runID / count / folder），由规则 UI 与浏览器刷新消费。
    static let tagRulesDidApply = Notification.Name("TagRulesDidApply")
    /// 分栏一次目录加载结束（Task 8 自动运行规则的触发点）。
    static let paneDidFinishLoading = Notification.Name("PaneDidFinishLoading")
    /// 目录过大跳过自动运行（userInfo: folder / count），toast 指向「全部规则 → 立即运行」。
    static let tagRulesDidSkip = Notification.Name("TagRulesDidSkip")
    /// 规则状态已变（撤销完成等），供汇总页就地刷新。
    static let tagRulesDidChange = Notification.Name("TagRulesDidChange")

    // —— 原 Model/SmartFolder.swift ——
    static let smartFoldersDidChange = Notification.Name("SmartFoldersDidChange")
    static let openSmartFolderRequested = Notification.Name("OpenSmartFolderRequested")
    static let createSmartFolderRequested = Notification.Name("CreateSmartFolderRequested")
    /// 侧栏右键「编辑条件…」：object = 发起窗口，userInfo["folder"] = SmartFolder（I2）。
    static let editSmartFolderRequested = Notification.Name("EditSmartFolderRequested")

    // —— 原 Model/TagIndexStore.swift ——
    /// 侧栏标签列表变化（新增/改名/删除后广播，供侧栏与详情栏重建）
    static let sidebarTagsDidRefresh = Notification.Name("SidebarTagsDidRefresh")
    /// 某个标签被删除（携带 name），用于解除正在生效的标签筛选
    static let sidebarTagsDidRemoveTag = Notification.Name("SidebarTagsDidRemoveTag")
    /// 文件标签变化（取消/打上标签后广播）
    static let fileTagsDidChange = Notification.Name("FileTagsDidChange")

    // —— v0.8.1 Task 3.1 · Drop Stack ——
    /// 暂存篮请求「全部迁入焦点卡」（object = FFDropStackView）。
    static let dropStackRequestFlush = Notification.Name("DropStackRequestFlush")
    /// 暂存篮请求「打包为 ZIP」（object = FFDropStackView）。
    static let dropStackRequestZip = Notification.Name("DropStackRequestZip")

    // —— 原 Model/TagSystem.swift ——
    /// 外部改名候选（userInfo: candidate + folder），由窗口层弹「改名为/合并到/忽略」。
    static let tagRenameCandidateDetected = Notification.Name("TagRenameCandidateDetected")
    /// 卷写入降级为会话覆盖层（userInfo: path + volume + reason），每卷每会话提示一次。
    static let tagSessionOnlyDetected = Notification.Name("TagSessionOnlyDetected")

    // —— 原 Model/PaneState.swift ——
    /// 任务 T10: 删除/撤销/重做文件系统操作状态变更通知。
    /// 后台 I/O 完成回主线程更新 state 后发出；当前消费者为 XCTest 异步屏障
    /// （FFOrganizeTests / PaneStateDeleteFilterTests 共 4 处 expectation），无 UI 订阅者。
    ///
    /// userInfo 键（均可选，按操作类型填充）:
    /// - "path": String，操作发生的目录路径
    /// - "deletedCount": Int，成功移入废纸篓/删除的条目数
    /// - "restoredCount": Int，成功恢复的条目数
    /// - "failedPaths": [String]，失败的路径列表（typed）
    static let paneFileOperationChanged = Notification.Name("PaneFileOperationChanged")

}

// MARK: - 通知 helper（token 式自动清理）
/// 封装 NotificationCenter 观察者生命周期：返回 token，释放时自动 removeObserver。
/// 用法：`self.noteToken = observe(.fileSystemDidChange, object: nil) { note in ... }`
/// 实施批次（§5.17）：主家族 47 处手工 addObserver/removeObserver 逐点替换。
final class FFNoteToken {
    private let center: NotificationCenter
    private var observer: (any NSObjectProtocol)?
    private var removed = false
    init(center: NotificationCenter, observer: any NSObjectProtocol) {
        self.center = center; self.observer = observer
    }
    deinit { remove() }
    func remove() {
        guard !removed, let o = observer else { return }
        center.removeObserver(o); removed = true; observer = nil
    }
}

/// selector 式观察 token：持有目标对象（self），deinit 时自动 removeObserver(target)。
final class FFNoteSelectorToken {
    private let center: NotificationCenter
    private weak var target: AnyObject?
    private var removed = false
    init(center: NotificationCenter, target: AnyObject) {
        self.center = center; self.target = target
    }
    deinit { remove() }
    func remove() {
        guard !removed, let t = target else { return }
        center.removeObserver(t); removed = true; target = nil
    }
}

extension NSObjectProtocol {
/// selector 变体：token 持有 selector 式观察者（self），释放时自动 removeObserver(self)。
/// 用法：`noteTokens.append(ffObserveSelector(.smbVolumeDisconnected, selector: #selector(handleSMBDisconnected(_:))))`
func ffObserveSelector(_ name: Notification.Name, selector: Selector, object: Any? = nil) -> FFNoteSelectorToken {
    let center = NotificationCenter.default
    center.addObserver(self, selector: selector, name: name, object: object)
    return FFNoteSelectorToken(center: center, target: self)
}

    /// 观察通知并返回自动清理 token（默认 default center）。
    func ffObserve(_ name: Notification.Name, object: Any? = nil, queue: OperationQueue? = nil,
                   using block: @escaping (Notification) -> Void) -> FFNoteToken {
        let center = NotificationCenter.default
        let obs = center.addObserver(forName: name, object: object, queue: queue, using: block)
        return FFNoteToken(center: center, observer: obs)
    }
}

// MARK: - 通知发送 helper（§5.17 第三批：Model 层 post 单一出口）
/// 所有 Model 层广播统一经此函数发出；行为等价于 `NotificationCenter.default.post`，
/// 但把「发送点」收敛到一处，将来要替换广播通道（Store 回调 / async stream）只需改这里。
func ffNotify(name: Notification.Name, object: Any? = nil,
              userInfo: [AnyHashable: Any]? = nil) {
    NotificationCenter.default.post(name: name, object: object, userInfo: userInfo)
}