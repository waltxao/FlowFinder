import Cocoa
import Defaults

/// FSEvents 前置过滤（纯函数，供投递口与单测共用）。
enum FFFileEventFilter {
    static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    static func isNoise(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let p = normalized(path)
        let h = normalized(home)
        if p == h + "/Library" || p.hasPrefix(h + "/Library/") { return true }
        if p == h + "/.Trash" || p.hasPrefix(h + "/.Trash/") { return true }
        if p.contains("/Library/Caches/") || p.contains("/Caches/") { return true }
        if p.contains("/.git/objects/") { return true }
        return false
    }

    static func matches(_ path: String, roots: [String]) -> Bool {
        let p = normalized(path)
        return roots.contains { raw in
            let r = normalized(raw)
            return p == r || p.hasPrefix(r.hasSuffix("/") ? r : r + "/")
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var mainWindowController: MainWindowController?

    /// Wave2 P0-4（多窗口）：⌘⇧N 新开的窗口控制器强引用数组。
    /// NSWindow 不持有其 windowController，新窗口若无外部强引用会在创建后立即释放；
    /// 窗口关闭时（windowWillClose）由 MainWindowController 通知移除，避免数组无界增长。
    private var extraWindowControllers: [MainWindowController] = []

    /// B3 Task 10：主目录 + `/Volumes` 双 watcher 的路径投递去重（线程安全）。
    private let fsEventDeduplicator = FFPathDeliveryDeduplicator()

    /// Wave2 P0-4（多窗口）：注册新窗口控制器（强引用，防释放）
    func registerWindowController(_ controller: MainWindowController) {
        extraWindowControllers.append(controller)
        AppCoordinator.shared.register(controller)
    }

    /// Wave2 P0-4（多窗口）：窗口关闭后移除对应控制器引用
    func unregisterWindowController(_ controller: MainWindowController) {
        extraWindowControllers.removeAll { $0 === controller }
        AppCoordinator.shared.unregister(controller)
    }

    /// **W9-0**：测试宿主的统一判定（避免多判断条件漂移）。
    ///
    /// 三条来源任一命中即视为测试宿主：显式 `FF_TESTING=1`、XCTest 配置路径、XCTest bundle 路径。
    /// 旧实现散落两处各自的判定，且都晚于 `NSApp.activate()` —— 那正是「测试期抢桌面焦点」的根。
    private static var isRunningTestHost: Bool {
        ProcessInfo.processInfo.environment["FF_TESTING"] == "1"
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // **W9-0.1**：离屏测试核心闸门必须放在**最顶部**。
        //
        // 旧实现把 `isRunningTests` 的判定放在 `NSApp.activate()` **之后**，于是测试宿主
        // 启动时先把整个 App 抢到前台（Dock 跳动、菜单栏切换、桌面焦点被夺），
        // 再「决定不建窗口」—— 用户看到的是「跑个测试把我的桌面踹了一脚」。
        // `.prohibited` 策略下 App 不出现在 Dock、不接管菜单栏、永不抢焦点。
        let isRunningTests = Self.isRunningTestHost
        if isRunningTests {
            NSApp.setActivationPolicy(.prohibited)
        }
        #if DEBUG
        // 02 终局：开发期主线程卡顿看门狗（测试宿主不启动，Release 为空实现）。
        if !isRunningTests,
           ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            FFMainThreadHitchWatchdog.shared.start()
        }
        #endif
        // N00（2026-12-02）：悬停提示统一 0.35s 延迟。
        // 系统默认 tooltip 延迟约 1.0–1.5s，全仓一百多个 .help/.toolTip 读起来像「不响应」；
        // 计划要求 350ms。这里必须在任何视图挂 toolTip 之前注册（register 只对尚未取值的键生效，
        // 所以放在启动最前面，且用 register 而非 set —— 不覆盖用户自己改过的系统偏好）。
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 350])
        FFDebug.clear()
        FFDebug.log("AppDelegate: applicationDidFinishLaunching")
        // 2026-10-21：强调色收敛到单一来源；首次运行清除旧粉色自定义值。
        FFAccent.migrateToUnifiedAccent()

        // G08：偏好升级到 Defaults 声明的强类型键（键名与旧版逐字相同，故旧配置原样生效），
        // 并常驻观察把变更翻译成既有通知；快捷键旧字符串一次性迁移到 KeyboardShortcuts 存储。
        FFPrefs.start()
        FFShortcutBridge.migrateLegacyShortcutsIfNeeded()

        // Q04：官方内置插件默认全开；用户停用过的按其开关恢复到插件注册表，
        // 并把已启用的接缝（搜索筛选 chip / 结果徽标等）重新装回。
        FFPluginRegistry.shared.installEnabledBuiltins()

        // G11：本地语义引擎（mlx-swift）与既有 Kill Switch 同一条出口。
        // 关闭「本地 AI」时立刻卸载模型并清 GPU 缓存；重新打开时清加载闸门以便按需懒加载。
        FFLocalAIKillSwitch.shared.onDisable = {
            FFEmbeddingRuntime.shared.applyEnabled(false)
        }
        FFLocalAIKillSwitch.shared.onEnable = {
            FFEmbeddingRuntime.shared.applyEnabled(true)
        }

        // 任务 F11-3: 全局 ErrorBoundary（v0.6.7）
        // 捕获未处理异常，弹窗提示而非崩溃。轻量进程重启依赖 terminate 后由
        // launch agent / 用户再次打开；此处“重启”按钮通过 relaunch 触发再终止。
        NSSetUncaughtExceptionHandler { exception in
            FFCrashLog.append(name: exception.name.rawValue, reason: exception.reason)
            DispatchQueue.main.async {
                // Wave 4A · W4A-3.2：启动/崩溃期没有主窗，走独立液态玻璃模态面板。
                var model = FFGlassDialogModel(
                    title: "应用遇到错误",
                    message: "错误：\(exception.name.rawValue)\n\n\(exception.reason ?? "未知错误")\n\n请重启应用。",
                    iconSymbol: "exclamationmark.octagon.fill",
                    isDestructive: true)
                model.buttons = [
                    .primary("重启") { },
                    .destructive("退出") { },
                ]
                let panel = FFGlassModalPanel(model: model)
                // W4B-0.2：按按钮下标判断（0 = 重启，1 = 退出）。
                // 旧实现用 `.alertFirstButtonReturn` 与面板写入侧的映射互相错位，
                // 会变成「点重启反而退出」。
                let index = FFGlassModalResult.buttonIndex(from: NSApp.runModal(for: panel))
                if index == 0 {
                    AppDelegate.relaunchAndTerminate()
                } else {
                    NSApp.terminate(nil)
                }
            }
        }

        // 任务 S1: 滚动条样式已改为自定义 FFScroller 子类，不再依赖 UserDefaults
        // **W9-0.1**：激活应用只在非测试宿主下执行 —— 测试期绝不抢桌面焦点。
        if !isRunningTests {
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }

        // 应用保存的主题
        ThemeManager.shared.startObservingSystemChanges()
        ThemeManager.shared.applyMode(ThemeManager.shared.currentMode)

        // 设置菜单栏
        MainMenu.setupMainMenu()

        // 初始化 L2 持久化目录缓存（SQLite）。db 路径位于
        // ~/Library/Application Support/FlowFinder/dir_cache.db。
        // 失败时仅记录日志，不阻断启动 —— L1 内存缓存仍然可用。
        initPersistentDirectoryCache()

        // 测试宿主（XCTest）模式跳过主窗口创建：单元测试自建所需窗口。宿主应用的
        // 真实主窗口在测试进程里与用例的窗口/主队列异步块竞态，曾引发窗口释放后
        // AppKit 延迟簿记块悬空访问（NSZombie 实证 _endLiveResize SIGSEGV，运行器崩溃）。
        // **W9-0.1**：复用文件顶部的 `Self.isRunningTestHost`（含 FF_TESTING 标记），
        // 删除此处重复的局部声明 —— 两处判定条件必然漂移，且旧判定漏掉 `FF_TESTING=1`
        // 这条由 `swift-test.sh` 注入的显式标记。

        // 创建主窗口
        if !isRunningTests {
            // 初始化独立内容索引（FTS5）。db 路径位于
            // ~/Library/Application Support/FlowFinder/content_index.sqlite。
            // 放在 !isRunningTests 分支里是必须的：Rust 侧 DB 路径是进程级 OnceLock，
            // 测试宿主一旦抢先 init 用户库，端到端用例就只能读写用户索引。
            // 失败仅记录日志，不阻断启动 —— 搜索面板会展示状态并提供重建入口。
            initContentIndex()

            // 标签库启动引导：仅在 TagLibrary.json 不存在时迁移旧 UserDefaults /
            // 补种默认标签。测试宿主不执行，避免任何用例写入真实标签库。
            TagCatalog.shared.reload()

            // B3 Task 8：目录加载完成后自动运行标签规则。只在真实应用启动时订阅，
            // 测试宿主不注册——否则用例加载临时目录会按用户规则改写真实文件标签。
            TagRuleService.shared.start()

            // B3 I3：监听 `~/Library/Saved Searches`，Finder 新建/改名/删除智能文件夹后
            // 侧栏无需重启即可刷新（应用激活时还会再兜底 reload 一次）。
            SmartFolderService.shared.startWatching()

            let controller = MainWindowController()
            self.restoreOverviewWindows(main: controller)
            controller.showWindow(nil)
            self.mainWindowController = controller
            AppCoordinator.shared.register(controller)

            // Wave2 P0-4（多窗口）：FSEvents watcher 是 CoreBridge 进程级单例（重复 start
            // 会先 stop 旧 watcher 再启动新的），不能挂在单个 MainWindowController 上——
            // 第二窗口启动会顶掉首窗口的 watcher，窗口关闭后无人重启导致自动刷新失效。
            // 改挂 AppDelegate 生命周期，变更经 .fileSystemDidChange 广播给所有窗口。
            startGlobalFileSystemWatcher()
            // 控制器裁定 R9：主目录 watcher 覆盖不到 /Volumes 上的外部标签改名，
            // 补一个同语义的自包含 watcher（不改 Rust；事件去重见 deliverFileSystemChange）。
            startVolumesFileSystemWatcher()

            // Q01（Plan 08 · M5）：`--qa-tour` 启动参数进内建巡检器。
            // 巡检进程与正常启动共用一条启动链（这样断言的是**真实**窗口与真实事件循环），
            // 唯一区别是最后跑完一轮断言后自己退出。仅 DEBUG 编译进包。
            #if DEBUG
            if FFQA02Runner.shouldRun() {
                FFQA02Runner.run(controller: controller,
                                 options: FFQA02Runner.options())
            } else
            if FFQATourRunner.shouldRun() {
                FFQATourRunner.run(controller: controller,
                                   options: FFQATourRunner.options())
            }
            #endif

            // 确保窗口可见并置前 —— **W9-0**：统一走离屏收口，测试宿主下零像素入屏。
            if let window = controller.window {
                MainWindowController.presentWindowRespectingTestMode(window)
                if !isRunningTests {
                    if #available(macOS 14.0, *) {
                        NSApp.activate()
                    } else {
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            }

            // 启动后再提示，避免挡住首屏；自检/测试宿主不弹。
            let isAutomationRun = ProcessInfo.processInfo.environment["FF_SELFTEST"] == "1"
                || CommandLine.arguments.contains("--qa-02")
                || CommandLine.arguments.contains("--qa-tour")
            if !isAutomationRun {
                // 04-4：顶部菜单栏快捷浮窗（非测试宿主与非自动化巡检下按偏好启动）。
                FFMenuBarShelfController.shared.startIfEnabled()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.warnIfAnotherInstanceIsRunning()
                }
                // 批次 4：首次启动欢迎窗口
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    OnboardingWindowController.shared.showIfNeeded()
                }
                // G10：Sparkle 2 自动更新的启动点。Info.plist 里是占位配置 / 测试宿主时
                // startIfAvailable() 直接返回，不建 updater、不联网、不弹窗。
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    FFUpdater.shared.startIfAvailable()
                    // 未接 Sparkle 的构建仍走既有 GitHub Releases 检查（开关 + 24h 节流在 checker 内）。
                    if !FFUpdater.shared.isAvailable {
                        FFUpdateChecker.shared.checkOnLaunchIfNeeded()
                    }
                }
                // 批次 1 B1-08：启动重连已保存的 SMB 服务器
                if FFAppSettings.smbAutoReconnect() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        SMBBridge.shared.reconnectSavedConnections()
                    }
                }
                // J3-11：旧文件说明（绝对路径 key）一次性迁移到 Finder 注释。
                // 等权限门与首屏稳定后再跑，避免和 TCC 授权抢 I/O。
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    DispatchQueue.global(qos: .utility).async {
                        let report = FFFinderCommentStore.migrateLegacyDescriptionsIfNeeded()
                        guard report.migrated > 0 else { return }
                        DispatchQueue.main.async {
                            FFFinderCommentCache.shared.removeAll()
                            NotificationCenter.default.post(name: .fileListContentChanged, object: nil)
                        }
                    }
                }
            }
        }
    }

    /// B3 I3：切回应用时重新扫描 Saved Searches（FSEvents 不可用/测试沙箱时的兜底）。
    /// `reload()` 只在内容变化时广播，不会每次激活都重建侧栏。
    func applicationDidBecomeActive(_ notification: Notification) {
        // **W9-0.1**：统一判定。测试宿主里「被激活」本身就是不该发生的事，
        // 因此这里连权限预探与 SmartFolder 重载都跳过 —— 那些都会触碰磁盘、拖慢测试。
        guard !Self.isRunningTestHost else { return }
        // K02①：用户可能刚从「系统设置 › 隐私与安全性」授权回来，
        // 权限预探结论必须整体失效，否则会一直用旧的 denied 挡住枚举。
        FFDirectoryPermissionPreflight.forgetAll()
        SmartFolderService.shared.reload()
    }

    /// 同 Bundle ID 的另一个进程还在跑时，明确告诉用户“你打开的是哪一份”，
    /// 避免 0.7.9 与 0.8.0 两个窗口同时出现却无法分辨。
    private func warnIfAnotherInstanceIsRunning() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.flowfinder.native"
        let instances = FFInstanceGuard.runningInstances(
            bundleID: bundleID,
            currentPID: ProcessInfo.processInfo.processIdentifier
        )
        guard !instances.isEmpty else { return }
        FFDebug.log("[INSTANCE] 检测到其它实例：\(instances.map { "\($0.path) [\($0.version)]" }.joined(separator: " | "))")

        // Wave 4A · W4A-3.2：多实例检测发生在启动早期，无主窗 → 独立玻璃面板。
        var model = FFGlassDialogModel(
            title: "检测到另一个 FlowFinder 正在运行",
            message: FFInstanceGuard.warningText(for: instances),
            iconSymbol: "exclamationmark.triangle.fill")
        model.buttons = [
            .primary("继续打开") { },
            .destructive("退出这个实例") { },
        ]
        let panel = FFGlassModalPanel(model: model)
        let response = NSApp.runModal(for: panel)
        FFDebug.log("[INSTANCE] 提示框返回 \(response.rawValue)")
        // W4B-0.2：按按钮下标判断（0 = 继续打开，1 = 退出这个实例）。
        if FFGlassModalResult.buttonIndex(from: response) == 1 {
            NSApp.terminate(nil)
        }
    }

    /// Wave2 P0-4（多窗口）：进程级 FSEvents 监控（监控用户主目录）。
    /// 变更经 .fileSystemDidChange 主线程广播，各 MainWindowController 自行判断
    /// 变更是否影响本窗口面板并刷新（原逻辑在 MainWindowController 内，随多窗口上移）。
    private func startGlobalFileSystemWatcher() {
        let homeDir = NSHomeDirectory()
        CoreBridge.shared.startFSEventsWatcher(path: homeDir) { changedPath in
            self.deliverFileSystemChange(changedPath)
        } completion: { result in
            switch result {
            case .success:
                FFDebug.log("FSEvents 文件系统监控已启动，监控路径: \(homeDir)")
            case .failure(let error):
                // 失败保持可观察：与旧实现的错误日志链路一致（状态机 failed）
                FFLog.error("FSEvents 监控启动失败: \(error.localizedDescription)", log: FFLog.bridge)
            }
        }
    }

    /// FSEvents 前置过滤：噪声路径永不广播；非噪声路径按当前打开卡片的活跃目录/卷根匹配。
    private func activeOpenRoots() -> [String] {
        var roots = Set<String>()
        let controllers = AppCoordinator.shared.registeredWindows
            + [mainWindowController].compactMap { $0 }
        for controller in controllers {
            for slot in 0..<3 {
                guard let store = controller.tabsStore(slot: slot) else { continue }
                for tab in store.tabs where !tab.isPlaceholder {
                    let path = tab.state.path
                    guard !path.isEmpty else { continue }
                    roots.insert(path)
                    if path.hasPrefix("/Volumes/") {
                        let parts = path.split(separator: "/")
                        if parts.count >= 2 { roots.insert("/" + parts[0] + "/" + parts[1]) }
                    }
                }
            }
        }
        return Array(roots)
    }

    /// 主目录 watcher 与 `/Volumes` watcher 的共用投递口：窗口内重复路径只广播一次。
    /// 两个 watcher 回调线程不同（Rust worker / FSEvents 队列），这里统一切主线程。
    func deliverFileSystemChange(_ changedPath: String) {
        guard !changedPath.isEmpty else { return }
        guard !FFFileEventFilter.isNoise(changedPath) else { return }
        guard fsEventDeduplicator.accept(path: changedPath) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let roots = self.activeOpenRoots()
            if !roots.isEmpty, !FFFileEventFilter.matches(changedPath, roots: roots) { return }
            NotificationCenter.default.post(
                name: .fileSystemDidChange, object: nil,
                userInfo: ["path": changedPath]
            )
        }
    }

    /// B3 Task 10（裁定 R9）：监听 `/Volumes`，把外部卷上的变更并入同一条
    /// `.fileSystemDidChange` 链路。`/Volumes` 不存在（受限环境）时只记日志。
    private func startVolumesFileSystemWatcher() {
        let root = FFVolumeWatchPolicy.defaultVolumeRoot
        guard FileManager.default.fileExists(atPath: root) else {
            FFLog.error("FSEvents /Volumes 监控跳过：目录不存在", log: FFLog.bridge)
            return
        }
        let started = FFVolumesFSEventsWatcher.shared.start(root: root) { [weak self] changedPath in
            // K02②：卷挂载/卸载后拖放用的卷身份缓存必须失效，否则拔盘再插会沿用旧身份。
            FFVolumeIdentity.invalidateAll()
            self?.deliverFileSystemChange(changedPath)
        }
        if started {
            FFDebug.log("FSEvents 文件系统监控已启动，监控路径: \(root)")
        } else {
            FFLog.error("FSEvents /Volumes 监控启动失败: \(FFVolumesFSEventsWatcher.shared.lastError ?? "unknown")",
                        log: FFLog.bridge)
        }
    }

    /// 初始化 L2 持久化目录缓存。
    ///
    /// 在 `~/Library/Application Support/FlowFinder/` 下创建（如不存在）
    /// `dir_cache.db` 文件，并调用 `CoreBridge.shared.initCache(dbPath:)`
    /// 让 FFI 层启用 L1+L2 两级缓存。失败仅打印日志，不抛错。
    private func initPersistentDirectoryCache() {
        let fm = FileManager.default
        let appSupportURL: URL
        do {
            appSupportURL = try fm.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        } catch {
            NSLog("[FlowFinder] Failed to locate Application Support directory: \(error)")
            return
        }

        let appDir = appSupportURL.appendingPathComponent("FlowFinder", isDirectory: true)
        let dbURL = appDir.appendingPathComponent("dir_cache.db", isDirectory: false)

        do {
            try fm.createDirectory(
                at: appDir,
                withIntermediateDirectories: true
            )
        } catch {
            NSLog("[FlowFinder] Failed to create cache directory at \(appDir.path): \(error)")
            return
        }

        do {
            try CoreBridge.shared.initCache(dbPath: dbURL.path)
            NSLog("[FlowFinder] L2 directory cache initialized at \(dbURL.path)")
        } catch {
            NSLog("[FlowFinder] Failed to initialize L2 directory cache at \(dbURL.path): \(error)")
        }
    }

    /// 初始化独立内容索引（FTS5）。
    ///
    /// 在 `~/Library/Application Support/FlowFinder/` 下解析 `content_index.sqlite`
    /// 路径并调用 `ContentIndexBridge.shared.initialize(dbPath:)`。目录创建复用
    /// `initPersistentDirectoryCache` 已有的 appDir 逻辑。失败仅打印日志，不抛错、
    /// 不阻断主界面 —— 搜索面板会通过状态机展示 error/empty 并提供重建入口。
    private func initContentIndex() {
        let fm = FileManager.default
        let appSupportURL: URL
        do {
            appSupportURL = try fm.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        } catch {
            NSLog("[FlowFinder] Failed to locate Application Support directory: \(error)")
            return
        }

        let appDir = appSupportURL.appendingPathComponent("FlowFinder", isDirectory: true)
        let dbURL = appDir.appendingPathComponent("content_index.sqlite", isDirectory: false)

        do {
            try fm.createDirectory(
                at: appDir,
                withIntermediateDirectories: true
            )
        } catch {
            NSLog("[FlowFinder] Failed to create cache directory at \(appDir.path): \(error)")
            return
        }

        do {
            try ContentIndexBridge.shared.initialize(dbPath: dbURL.path)
            NSLog("[FlowFinder] Content index initialized at \(dbURL.path)")
        } catch {
            NSLog("[FlowFinder] Failed to initialize content index at \(dbURL.path): \(error)")
        }
    }

    private var checkingQuit = false

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let editors = MainWindowController.previewEditorsForQuit
        guard quitDecision(editors: editors) == .terminateNow else { return .terminateCancel }
        // 独立面板的模态循环可能交付其他事件；不能放行检查期间新出现的编辑器。
        let checked = Set(editors.map { ObjectIdentifier($0) })
        let unchecked = MainWindowController.previewEditorsForQuit.contains {
            $0.hasUnsavedChanges && !checked.contains(ObjectIdentifier($0))
        }
        return unchecked ? .terminateCancel : .terminateNow
    }

    /// 菜单栏常驻时可能没有可见主窗，不能依赖窗口内的浮层收到点击。
    /// 和移动确认一样使用独立玻璃面板；绝不在回答系统之前关闭卡片或清除草稿。
    @MainActor
    func quitDecision(editors: [FFTextEditorCardView]) -> NSApplication.TerminateReply {
        guard !checkingQuit else { return .terminateCancel }
        checkingQuit = true
        defer { checkingQuit = false }
        var discarded: [ObjectIdentifier: UInt64] = [:]
        for editor in editors where editor.hasUnsavedChanges {
            let id = ObjectIdentifier(editor)
            if discarded[id] != nil { continue }
            let revision = editor.editRevision
            let target = editor.url
            var model = FFGlassDialogModel(
                title: "退出前保存修改？",
                message: target?.path ?? "当前文件有未保存的修改。",
                iconSymbol: "exclamationmark.triangle.fill")
            model.buttons = [.primary("保存") { }, .destructive("不保存") { }, .cancel { }]
            let selection: Int?
            if let interceptor = FFGlassDialogPresenter.shared.testInterceptor {
                selection = interceptor(model, .window)
            } else {
                NSApp.activate()
                let panel = FFGlassModalPanel(model: model)
                selection = FFGlassModalResult.buttonIndex(from: NSApp.runModal(for: panel))
            }
            guard target == editor.url, revision == editor.editRevision else { return .terminateCancel }
            switch selection {
            case 0:
                guard editor.saveNow() else {
                    editor.window?.makeKeyAndOrderFront(nil)
                    return .terminateCancel
                }
            case 1:
                discarded[id] = revision
            default:
                return .terminateCancel
            }
        }
        // 后一份草稿确认期间前一份再次变更，也必须保留现场。
        for editor in editors where editor.hasUnsavedChanges {
            guard discarded[ObjectIdentifier(editor)] == editor.editRevision else { return .terminateCancel }
        }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 04-4：默认关闭最后一个主窗后菜单栏常驻；若用户关闭了「关窗常驻」则随主窗退出。
        if Self.isRunningTestHost { return false }
        return !Defaults[.menuBarKeepRunningOnClose]
    }

    private static let overviewKey = "FlowFinder.Overview.Windows.v1"

    private func restoreOverviewWindows(main: MainWindowController) {
        guard let data = UserDefaults.standard.data(forKey: Self.overviewKey),
              let windows = try? JSONDecoder().decode([FFOverviewWindowRecord].self, from: data) else { return }
        for record in windows {
            let host = record.main ? main : MainWindowController(showImmediately: false, runsSelfTests: false)
            host.resumeOverviewWindow(record)
            if !record.main {
                registerWindowController(host)
                host.showWindow(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !Self.isRunningTestHost {
            let hosts = [mainWindowController].compactMap { $0 } + extraWindowControllers
            var seen = Set<ObjectIdentifier>()
            let records = hosts.compactMap { host -> FFOverviewWindowRecord? in
                guard seen.insert(ObjectIdentifier(host)).inserted,
                      host.window?.isVisible == true || host.window?.isMiniaturized == true else { return nil }
                return host.overviewWindowRecord(main: host === mainWindowController)
            }
            if records.isEmpty { UserDefaults.standard.removeObject(forKey: Self.overviewKey) }
            else if let data = try? JSONEncoder().encode(records) {
                UserDefaults.standard.set(data, forKey: Self.overviewKey)
            }
        }
        FFMainThreadHitchWatchdog.shared.stop()
    }

    /// 主窗关掉或最小化后，点 Dock 图标必须能把主窗找回来（GitHub Issue #2）。
    ///
    /// 判据踩过两个坑，都记在这里免得再犯：
    ///
    /// ① 旧实现用 AppKit 传进来的 hasVisibleWindows：只要还剩任何一个可见窗口
    ///   （关于面板、显示简介、查重窗口…），主窗就不重建，用户看到「点了 Dock 没反应」。
    /// ② 第一版修复改成「有没有*可见*主窗」：主窗最小化时 isVisible 变成 false，
    ///   于是被判成「没有主窗」→ 新开第二个窗口。
    ///   （Issue #2 追加报告里「最小化约十秒后点 Dock 有概率点不开」正是这条路径。）
    ///
    /// 正确语义只有一条：**有没有主窗**。有就把它找回来（取消最小化 + 前置），
    /// 没有才新建。不要用 isVisible 判活——窗口存在但暂时不可见（未激活、
    /// 刚创建、隐藏）都是正常的，不该导致重复开窗。
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        // **W9-0.1**：`makeVisibleOffscreen: true` 同时满足两件事 ——
        //   · 测试期 `FFDragIntegrationTests:341` 强断言 `reopen` 后 `window.isVisible == true`；
        //   · 靠 `alphaValue = 0` + 离屏 `(-16000, -16000)` + `.prohibited` 策略，屏幕 100% 不可见。
        if let existing = existingMainWindow() {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            MainWindowController.presentWindowRespectingTestMode(
                existing, makeVisibleOffscreen: true)
        } else {
            let controller = MainWindowController(showImmediately: false)
            registerWindowController(controller)
            mainWindowController = controller
            if let win = controller.window {
                MainWindowController.presentWindowRespectingTestMode(
                    win, makeVisibleOffscreen: true)
            }
        }
        return true
    }

    /// 04-4：菜单栏快捷浮窗「在主窗打开」入口（唤醒或重建主窗并按需导航到目录）。
    func showOrCreateMainWindow(openingPath: String? = nil) {
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        if !Self.isRunningTestHost {
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        guard let path = openingPath, !path.isEmpty else { return }
        let name = (path as NSString).lastPathComponent
        let entry = FileEntry(path: path, name: name.isEmpty ? path : name, isDirectory: true)
        NotificationCenter.default.post(
            name: .sidebarDidSelectDirectory,
            object: nil,
            userInfo: ["entry": entry, "path": path]
        )
    }

    /// 现存的主窗（含最小化的那些）；没有则为 nil。
    ///
    /// 判活用「是否还在 NSApp.windows 里」，不要用 isVisible——
    /// 独立探针实测三种状态的真实取值：
    ///
    /// | 状态 | isVisible | isMiniaturized | 在 NSApp.windows |
    /// |---|---|---|---|
    /// | 正常显示 | true | false | 是 |
    /// | 最小化（收进 Dock） | **false** | true | 是 |
    /// | 已关闭 | false | false | **否** |
    ///
    /// 所以 isVisible 把「最小化」和「已关闭」混为一谈：用它判活会把最小化窗口
    /// 当成不存在，于是点 Dock 时多开一个（Issue #2 追加报告那条路径）。
    private func existingMainWindow() -> NSWindow? {
        if let tracked = mainWindowController?.window,
           NSApp.windows.contains(where: { $0 === tracked }) {
            return tracked
        }
        return NSApp.windows.first { $0.windowController is MainWindowController }
    }

    // MARK: - ErrorBoundary 辅助

    /// 任务 F11-3: 异常恢复后重新启动应用并终止当前进程。
    /// 通过 `open` 命令重新打开主 bundle（会启动一个新实例），
    /// 再调用 NSApp.terminate 让当前崩溃实例干净退出。
    /// 若重启动失败则仅终止，避免卡死。
    static func relaunchAndTerminate() {
        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = ["-n", bundleURL.path]
        do {
            try task.run()
        } catch {
            NSLog("[FlowFinder] ErrorBoundary relaunch failed: \(error)")
        }
        // 给 open 一点时间派生新进程后再终止当前实例
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApp.terminate(nil)
        }
    }

}
