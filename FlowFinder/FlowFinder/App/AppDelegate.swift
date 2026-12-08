import Cocoa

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

    func applicationDidFinishLaunching(_ notification: Notification) {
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
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "应用遇到错误"
                alert.informativeText = "错误：\(exception.name.rawValue)\n\n\(exception.reason ?? "未知错误")\n\n请重启应用。"
                alert.addButton(withTitle: "重启")
                alert.addButton(withTitle: "退出")
                let response = alert.runModal()
                if response == .alertFirstButtonReturn {
                    AppDelegate.relaunchAndTerminate()
                } else {
                    NSApp.terminate(nil)
                }
            }
        }

        // 任务 S1: 滚动条样式已改为自定义 FFScroller 子类，不再依赖 UserDefaults
        // 激活应用，确保窗口显示在前台
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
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
        // 注意用启动环境变量判定：XCTestBundle 在宿主 app 启动后才注入，
        // NSClassFromString("XCTestCase") 在本时刻尚不可靠
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil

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
            if FFQATourRunner.shouldRun() {
                FFQATourRunner.run(controller: controller,
                                   options: FFQATourRunner.options())
            }
            #endif

            // 确保窗口可见并置前
            if let window = controller.window {
                window.makeKeyAndOrderFront(nil)
                // macOS 14+: 使用新的 activate() API（旧的 ignoringOtherApps 已废弃且在 macOS 27 上不可靠）
                if #available(macOS 14.0, *) {
                    NSApp.activate()
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }

            // 启动后再提示，避免挡住首屏；自检/测试宿主不弹。
            if ProcessInfo.processInfo.environment["FF_SELFTEST"] != "1" {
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
        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
        guard !isRunningTests else { return }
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

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "检测到另一个 FlowFinder 正在运行"
        alert.informativeText = FFInstanceGuard.warningText(for: instances)
        alert.addButton(withTitle: "继续打开")
        alert.addButton(withTitle: "退出这个实例")
        let response = alert.runModal()
        FFDebug.log("[INSTANCE] 提示框返回 \(response.rawValue)")
        if response == .alertSecondButtonReturn {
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

    /// 主目录 watcher 与 `/Volumes` watcher 的共用投递口：窗口内重复路径只广播一次。
    /// 两个 watcher 回调线程不同（Rust worker / FSEvents 队列），这里统一切主线程。
    private func deliverFileSystemChange(_ changedPath: String) {
        guard !changedPath.isEmpty else { return }
        guard fsEventDeduplicator.accept(path: changedPath) else {
            FFDebug.log("FSEvents 重复事件已合并: \(changedPath)")
            return
        }
        DispatchQueue.main.async {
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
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
        if let existing = existingMainWindow() {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
        } else {
            let controller = MainWindowController()
            registerWindowController(controller)
            controller.showWindow(nil)
            mainWindowController = controller
        }
        return true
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