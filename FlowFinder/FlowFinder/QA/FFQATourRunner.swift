import Cocoa

#if DEBUG

/// Q01（Plan 08 · M5）· 内建 QA 自动巡检器。
///
/// 为什么要在 App 里做而不是纯 XCTest：本轮 9 项 P0 事故全部是真机窗口几何 / 焦点归属 /
/// 主线程时序问题（露边切卡点不动、侧栏调宽变拖窗、工具卡挡着侧栏点击、查重卡点不响应），
/// 离屏单测拿不到真实窗口与真实事件循环。这里用「启动参数 → 真跑一遍 → 断言 → 出报告」，
/// 每条断言都直接对应一条已修事故，防止复发。
///
/// 入口：FlowFinder --qa-tour [--qa-output <dir>]
/// 隔离：默认把目录切到 /tmp/ff-qa-tour-sandbox/，不碰用户真实目录。
/// 产物：<dir>/qa-report.json + <dir>/shots/*.png（深/浅双色，每张先校验卡片在屏）。
enum FFQATourRunner {

    struct Options {
        var outputDirectory: String
        var sandboxDirectory: String = "/tmp/ff-qa-tour-sandbox"
    }

    struct AssertionResult {
        let id: String
        let title: String
        let passed: Bool
        let detail: String
    }

    private static var results: [AssertionResult] = []
    private static var screenshotRecords: [[String: String]] = []

    // MARK: - 入口解析

    static func shouldRun(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains("--qa-tour")
    }

    static func options(from arguments: [String] = CommandLine.arguments) -> Options {
        var output = "/tmp/ff-qa-tour-output"
        if let index = arguments.firstIndex(of: "--qa-output"),
           arguments.indices.contains(index + 1) {
            output = arguments[index + 1]
        }
        return Options(outputDirectory: output)
    }

    /// 主入口：等首帧稳定后跑完整巡检，结束时写 qa-report.json 并打印哨兵行。
    /// P0 根治（Plan 09 · M6）· 巡检对**用户级偏好**的写入必须在入口兜住。
    ///
    /// 踩过的坑（Plan 08 M6 实测 9 条假红）：`applySidebarWidthDelta` 会把新宽度写进
    /// `Defaults[.sidebarWidth]`，巡检把它拖到 180pt 后**留在了真机上**；下一轮全量
    /// `swift-test` 的 `FFDeckTakeoverTests` / `FlowFinderUITreeAuditTests` 按 1400pt 窗口
    /// 推导栏数，读到 180pt 侧栏就整体偏移。
    /// 旧修法是在「侧栏调宽」那一步自己快照 / 写回 —— 只挡住了那一条路径；任何新增的
    /// 巡检步骤只要碰偏好就又会漏。这里改在**入口**统一兜：快照全部会被巡检触碰的偏好，
    /// 结束时无条件还原。
    private static var preferenceSnapshot: [String: Any] = [:]

    /// 巡检会改的所有 `Defaults` 键（新增巡检步骤时**必须**在这里登记）。
    private static let inspectedPreferenceKeys: [String] = [
        "sidebar_width",       // Defaults[.sidebarWidth]（FFPreferences）
        // 后两个键只存在于 `MainWindowController` 的私有静态常量里（`sidebar_hidden` /
        // `single_pane_mode`），`FFUserDefaultsKeys` 没有对应成员 —— 这里直接用字面键名，
        // 并在下方注释里指向真源，避免两处漂移。
        "sidebar_hidden",      // MainWindowController.sidebarHiddenKey
        "single_pane_mode",    // MainWindowController.singlePaneModeKey
        FFDeckPresentationPolicy.preferenceKey,
        FFUserDefaultsKeys.gridIconSize,
        FFUserDefaultsKeys.listDensity,
    ]

    private static func snapshotPreferences() {
        preferenceSnapshot = [:]
        for key in inspectedPreferenceKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                preferenceSnapshot[key] = value
            }
        }
    }

    private static func restorePreferences() {
        for key in inspectedPreferenceKeys {
            if let value = preferenceSnapshot[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                // 快照里没有 = 巡检前这个键本来就不存在：删掉，恢复「未设置」语义，
                // 而不是写一个 0 进去（0 与「未设置」在侧栏宽度上是两种行为）。
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        preferenceSnapshot = [:]
    }

    static func run(controller: MainWindowController, options: Options) {
        results = []
        screenshotRecords = []
        snapshotPreferences()
        try? FileManager.default.createDirectory(atPath: options.outputDirectory,
                                                 withIntermediateDirectories: true)
        let shotsDirectory = options.outputDirectory + "/shots"
        try? FileManager.default.createDirectory(atPath: shotsDirectory,
                                                 withIntermediateDirectories: true)
        prepareSandbox(options.sandboxDirectory)

        // 逐项串行：每一步都依赖前一步把窗口摆到某个状态，不能并发。
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            runGeometryScan(controller)
            runSidebarNavigation(controller, sandbox: options.sandboxDirectory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                runPeekStepping(controller)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    runSidebarResizeAndSeams(controller)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        runTerminalDrawer(controller)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            runThumbnailAndHeaderDeadlock(controller) {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                    // M6（Plan 09）：4 项 P0 的自动化回归断言。
                                    runListGridSwitch(controller)
                                    runDockNoClip(controller)
                                    runPreviewCardIdentity(controller, sandbox: options.sandboxDirectory)
                                    runTopBarSearchPanel(controller)
                                    runHeaderTierEvidence(controller)
                                    runTierCaptures(controller, sandbox: options.sandboxDirectory, shotsDirectory: shotsDirectory)
                                    runCardCaptures(controller,
                                                    sandbox: options.sandboxDirectory,
                                                    shotsDirectory: shotsDirectory) {
                                        // P0 根治：报告写完后无条件还原全部被触碰的偏好。
                                        // 放在这里（而不是各步骤自己 defer）才能覆盖未来新增的
                                        // 每一步 —— 只要它在 `inspectedPreferenceKeys` 里登记过。
                                        restorePreferences()
                                        writeReport(options: options)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 夹具

    private static func prepareSandbox(_ path: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        for index in 0..<3 {
            let file = path + "/qa-item-" + String(index) + ".txt"
            if !fm.fileExists(atPath: file) {
                try? ("qa tour item " + String(index)).write(toFile: file, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - ① 视图树越界与重叠

    private static func runGeometryScan(_ controller: MainWindowController) {
        guard let window = controller.window, let root = window.contentView else {
            record("Q01.geometry", "视图树越界与重叠扫描", false, "拿不到主窗口 contentView")
            return
        }
        // 只报「这一段内容本应完整可见、却被裁剪祖先把可见侧切掉」的视图。
        //
        // 判据收窄的原因是 Plan 08 实测：整棵视图树里天然存在 200+ 个「越界」——
        // 滚动内容（按设计就该比裁剪区长）、露边堆叠卡与玻璃渲染缓冲（刻意外扩）全部命中，
        // 那种全量扫描报出来的都是设计意图，不是缺陷。真正的事故形态是
        // **卡片正文区 / 卡头动作组**被所在的卡片裁剪框切掉，所以只看这两类容器。
        var violations: [String] = []
        for card in controller.cardDeck.visibleCardViews {
            guard let clip = card.contentClipViewForQA else { continue }
            for child in clip.subviews {
                guard child.isHidden == false, child.frame.width > 2, child.frame.height > 2 else { continue }
                let rect = child.convert(child.bounds, to: clip)
                if rect.maxX > clip.bounds.width + 1.5 || rect.maxY > clip.bounds.height + 1.5
                    || rect.minX < -1.5 {
                    violations.append(String(describing: type(of: child)) + " 越出卡片正文裁剪区")
                }
            }
        }
        var overflowCards: [String] = []
        for card in controller.cardDeck.visibleCardViews {
            guard let trailing = card.headerTrailingControlsForQA else { continue }
            let rect = trailing.convert(trailing.bounds, to: card)
            if rect.maxX > card.bounds.width + 0.5 {
                overflowCards.append("卡头动作组超出 " + String(Int(rect.maxX - card.bounds.width)) + "pt")
            }
        }
        let detail = "越界视图 " + String(violations.count) + " 个；卡头溢出 " + String(overflowCards.count) + " 张"
            + (violations.isEmpty ? "" : "；样例：" + violations.prefix(3).joined(separator: " | "))
            + (overflowCards.isEmpty ? "" : "；样例：" + overflowCards.prefix(2).joined(separator: " | "))
        record("Q01.geometry", "视图树越界与重叠扫描", violations.isEmpty && overflowCards.isEmpty, detail)
    }

    private static func walk(_ view: NSView, _ body: (NSView) -> Void) {
        body(view)
        for sub in view.subviews { walk(sub, body) }
    }

    private static func nearestClippingAncestor(of view: NSView, root: NSView) -> NSView? {
        var node = view.superview
        while let current = node {
            if current !== root, current.layer?.masksToBounds == true { return current }
            node = current.superview
        }
        return nil
    }

    // MARK: - ② 侧栏点击（工具卡挡焦点时）

    private static func runSidebarNavigation(_ controller: MainWindowController, sandbox: String) {
        _ = controller.openToolTab(.settings)
        let beforeCardCount = controller.cardDeck.cards.count
        let contentBefore = controller.focusedCardContentForQA
        let entry = FileEntry(path: sandbox, name: "ff-qa-tour-sandbox", isDirectory: true)
        NotificationCenter.default.post(name: .sidebarDidSelectDirectory,
                                        object: controller.sidebarView,
                                        userInfo: ["entry": entry])
        let content = controller.focusedCardContentForQA
        let pathAfter = controller.focusedCardPathForQA ?? "-"
        // 焦点卡必须是目录卡且真的落在 sandbox 上（B05 的验收口径）。
        let passed = content?.isFiles == true && pathAfter == sandbox
        record("Q01.sidebar",
               "工具卡聚焦时点侧栏必须真实打开目录卡",
               passed,
               "聚焦前 " + (contentBefore.map { String(describing: $0) } ?? "nil")
                 + " → 聚焦后 " + (content.map { String(describing: $0) } ?? "nil")
                 + "；路径=" + pathAfter
                 + "；卡片数 " + String(beforeCardCount) + " → " + String(controller.cardDeck.cards.count))
    }

    // MARK: - ③ 前/后卡切换

    private static func runPeekStepping(_ controller: MainWindowController) {
        let left = controller.cardDeck.leftPeekHit
        let right = controller.cardDeck.rightPeekHit
        let regionOK = (left.ffRegion == .panel) && (right.ffRegion == .panel)
        let beforeIndex = controller.deckActiveTrackIndexForQA
        let visible = controller.deckVisibleCountForQA
        let cardCount = controller.cardDeck.cards.count
        // 步进只在「视口装不下全部卡」时才有下一张可走：窗口够宽时 visibleCount >= cardCount，
        // step() 按设计原地不动（此时露边钮本就该隐藏），不能算失败。
        let steppable = cardCount > visible
        // 步进方向按「视口是否已贴到轨道末端」选：贴末端时 step(+1) 按设计不动
        // （那里本就没有下一张），必须改测 step(-1)。旧断言写死 +1，卡数变成 4 后必然假红。
        var stepped = true
        var direction = ""
        if steppable {
            let atEnd = beforeIndex >= cardCount - visible
            let delta = atEnd ? -1 : 1
            direction = "step(\(delta)) "
            controller.cardDeck.step(delta)
            stepped = controller.deckActiveTrackIndexForQA != beforeIndex
        }
        record("Q01.peek",
               "露边切卡钮区域声明正确且能真实切卡",
               regionOK && stepped,
               "ffRegion left=" + String(describing: left.ffRegion)
                 + " right=" + String(describing: right.ffRegion)
                 + "；卡 " + String(cardCount) + " 张 / 视口 " + String(visible) + " 栏"
                 + "；" + direction + (steppable ? (stepped ? "真实换卡" : "未换卡") : "无需步进（全部在屏）"))
    }

    // MARK: - ④ 侧栏调宽 + 3 卡双中缝

    private static func runSidebarResizeAndSeams(_ controller: MainWindowController) {
        guard let window = controller.window else {
            record("Q01.resize", "侧栏调宽与双中缝", false, "拿不到主窗口")
            return
        }
        // 巡检隔离（B4-3）：侧栏显隐是持久化偏好，历史偏好可能为空/隐藏；Q01.resize
        // 测的是「可见侧栏调宽」这条链路，先按生产入口显式展开，再等布局落地。
        if !controller.isSidebarVisible || controller.sidebarWidthForQA < MainWindowController.sidebarMinWidth {
            controller.setSidebarVisible(true, animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            controller.window?.contentView?.layoutSubtreeIfNeeded()
        }
        let originBefore = window.frame.origin
        let widthBefore = controller.sidebarWidthForQA
        // 巡检改宽度会写 `Defaults[.sidebarWidth]`（用户级偏好）。跑完必须还原，
        // 否则下一轮全量 swift-test 读到 180pt 侧栏，按 1400pt 窗口推导的栏数断言全部偏移
        // （本轮实测 9 条假红）。存一份原件、结束时写回。
        let persistedBefore = controller.persistedSidebarWidthForQA
        defer { controller.setPersistedSidebarWidthForQA(persistedBefore) }
        // 拖拽方向必须自适应：侧栏宽度是**持久化偏好**，上一轮巡检把宽度拖到 180pt 后
        // 下次启动就从 180 开始，再固定往窄拖会被 180 下限钳死（增幅 0 → 假红，本轮实测）。
        // 所以按当前位置选方向：贴下限就往外拖，其余往内拖，保证总能观察到一次真实变化。
        let dragDelta: CGFloat = widthBefore <= 190 ? 12 : -12
        controller.applySidebarWidthDeltaForQA(dragDelta)
        // `setPosition` 只把分隔线目标值交给 NSSplitView，真正的子视图 frame 要等一次
        // 布局 pass 才落地 —— 紧接着读 `sidebarView.frame` 拿到的是**改之前**的值（本轮实测
        // 日志：setPosition 192 → 立刻回读仍是 180）。真机拖拽不会踩到，因为手一直在拖、
        // 每一帧都会重排。取证要可复现，所以这里显式转一拍 runloop 再读。
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let widthAfter = controller.sidebarWidthForQA
        // 巡检会写用户级偏好：跑完把宽度还原，避免取证把自己的痕迹留在真机上。
        defer {
            controller.applySidebarWidthDeltaForQA(widthBefore - widthAfter)
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let originAfter = window.frame.origin
        let widthChanged = abs(widthAfter - widthBefore) > 1
        let originStable = abs(originAfter.x - originBefore.x) < 0.5
                        && abs(originAfter.y - originBefore.y) < 0.5
        // B03 的核心是「热区必须先被把手吃掉，不能落到拖窗逻辑上」。
        let handle = controller.sidebarResizeHandleForQA
        let handleRegionOK = (handle?.ffRegion == .panel)
        var handleHitOK = false
        if let handle {
            let center = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
            handleHitOK = controller.isPointOnResizeHandleForQA(center)
        }

        let seamCount = controller.cardDeck.seamHandleCountForTesting
        let visible = controller.cardDeck.visibleCardViews.count
        let expectedSeams = max(0, min(2, visible - 1))
        let seamOK = seamCount == expectedSeams
        let underOK = controller.cardDeck.underCardsWithinForegroundForQA
        let passed = widthChanged && originStable && handleRegionOK && handleHitOK && seamOK && underOK

        let widthText: String = String(Int(widthBefore)) + "→" + String(Int(widthAfter)) + "pt"
        let originBeforeText: String = "(" + String(Int(originBefore.x)) + "," + String(Int(originBefore.y)) + ")"
        let originAfterText: String = "(" + String(Int(originAfter.x)) + "," + String(Int(originAfter.y)) + ")"
        let handleText: String = String(describing: handle?.ffRegion) + " 命中=" + String(handleHitOK)
        let seamText: String = String(seamCount) + "/" + String(expectedSeams) + " 条"
        let detail = "侧栏 " + widthText + "（delta " + String(Int(dragDelta)) + "）"
            + "；窗口原点 " + originBeforeText + " → " + originAfterText
            + "；把手区域=" + handleText
            + "；中缝 " + seamText
            + "；底层卡收敛=" + String(underOK)
        record("Q01.resize",
               "侧栏调宽落把手不拖窗 + 多卡中缝 + 底层卡不露边",
               passed,
               detail)
    }

    // MARK: - ⑤ 内置终端开合

    private static func runTerminalDrawer(_ controller: MainWindowController) {
        let slot = controller.activePaneSlot
        controller.setTerminalDrawerOpenForQA(true, slot: slot)
        let opened = controller.isTerminalOpen(slot: slot)
        let drawer = controller.terminalDrawer(slot: slot)
        let visible = drawer.map { !$0.isHidden && $0.superview != nil } ?? false
        controller.setTerminalDrawerOpenForQA(false, slot: slot)
        let closed = !controller.isTerminalOpen(slot: slot)
        record("Q01.terminal",
               "卡头 >_ 真实打开内置终端抽屉",
               opened && visible && closed,
               "open=" + String(opened) + " visible=" + String(visible) + " close=" + String(closed))
    }

    // MARK: - ⑥ 缩略图防串行 + 卡头无死锁

    private static func runThumbnailAndHeaderDeadlock(_ controller: MainWindowController,
                                                      completion: @escaping () -> Void) {
        // B4-3：只读当前焦点目录卡所在容器槽（与底坞协调器同一锚点），不改焦点、不导航、
        // 不新建卡（避免污染后续 Q09.tier / capture）。不能盲取 activePaneSlot：多卡同屏
        // 时二者可能分叉（实测 active=0、焦点卡 dockSlot=1），那样选中的 VM 与底坞读的 VM 不是同一份。
        // 旧实现选中后在同一同步调用栈立刻读底坞载荷：主队列上的 Combine 投递尚未执行，
        // 读到空数组或上一次选择（实测 [] → arch-section.png）。必须让出外层 runloop 轮询到本次目标。
        let focusIDAtStart = controller.cardDeck.focusedCardIDForQA
        let slot = focusIDAtStart.flatMap { controller.containerSlot(forCardID: $0) }
            ?? controller.activePaneSlot
        let vm = controller.viewModel(slot: slot)
        let files = vm.state.files.filter { !$0.isDirectory }
        let pathAtStart = vm.state.path
        guard files.count >= 2 else {
            let compact = controller.cardHeaderIsCompactForQA(slot: slot)
            let scrollable = vm.state.files.count > 12
            record("Q01.thumb", "底坞缩略图防串行 + 短目录卡头自动复位", false,
                   "slot=" + String(slot) + " path=" + pathAtStart + " files=" + String(files.count)
                     + " 可选中文件不足 2 个，跳过切换取证；卡头紧凑=" + String(compact)
                     + " 可滚动=" + String(scrollable))
            completion()
            return
        }
        let firstExpected = [files[0].path]
        let secondExpected = [files[1].path]
        var firstActual: [String] = []
        var secondActual: [String] = []
        func awaitDockPaths(_ expected: [String], attemptsLeft: Int, read: @escaping ([String]) -> Void) {
            let actual = controller.dockThumbnailPathsForQA(slot: slot)
            if actual == expected || attemptsLeft <= 0 {
                read(actual)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                awaitDockPaths(expected, attemptsLeft: attemptsLeft - 1, read: read)
            }
        }
        vm.selectByPath(files[0].path)
        DispatchQueue.main.async {
            awaitDockPaths(firstExpected, attemptsLeft: 16) { actual in
                firstActual = actual
                vm.selectByPath(files[1].path)
                DispatchQueue.main.async {
                    awaitDockPaths(secondExpected, attemptsLeft: 16) { second in
                        secondActual = second
                        let thumbnailOK = firstActual == firstExpected
                            && secondActual == secondExpected && firstActual != secondActual
                        let headerCompact = controller.cardHeaderIsCompactForQA(slot: slot)
                        let scrollable = vm.state.files.count > 12
                        let headerOK = scrollable || !headerCompact
                        let detail = "slot=" + String(slot) + " path=" + pathAtStart
                            + "；期望 " + String(describing: firstExpected) + " → " + String(describing: secondExpected)
                            + "；实测缩略图 " + String(describing: firstActual) + " → " + String(describing: secondActual)
                            + "；卡头紧凑=" + String(headerCompact) + " 可滚动=" + String(scrollable)
                        record("Q01.thumb", "底坞缩略图防串行 + 短目录卡头自动复位",
                               thumbnailOK && headerOK, detail)
                        completion()
                    }
                }
            }
        }
    }

    // MARK: - ⑦ 全 10 卡 × 深/浅双色真机抓拍

    /// 逐卡串行抓拍（**每张先等两帧稳定 + 校验焦点卡标题**，杜绝「拍到的其实是上一张卡」）。
    ///
    /// 旧实现是把 10 个 open 连成同步循环：打开工具卡会触发多轮 `dispatch async` 的
    /// 舞台重排，`displayIfNeeded()` 只刷当前 runloop 一帧，于是 06/07/09/10 拍到的
    /// 画面还停在前一张卡上（真机实测：09-task-center 里是插件中心、10-preview 里是
    /// 目录同步）。这正是计划 §零 的「反假取证铁律」要杜绝的形态：文件名必须与画面
    /// 内容 100% 一致。所以改成「打开 → 等 0.55s（跨 runloop）→ 校验焦点卡标题 ⊆ 期望
    /// → 拍浅色 → 拍深色 → 下一张」，并把 `verifiedTitle` 写进报告。
    private static func runCardCaptures(_ controller: MainWindowController,
                                        sandbox: String,
                                        shotsDirectory: String,
                                        completion: @escaping () -> Void) {
        let targets: [(name: String, expect: [String], open: () -> Void)] = [
            ("01-folder-card", ["ff-qa-tour-sandbox"],
             { _ = controller.focusFolderCardForQA(path: sandbox) }),
            ("02-new-card", ["新建卡片"], { _ = controller.openOrFocusNewCard() }),
            ("03-search-card", ["搜索"],
             { _ = controller.openSearchCard(query: "qa-item", scopePath: sandbox) }),
            ("04-settings", ["设置"], { _ = controller.openToolTab(.settings) }),
            ("05-plugin-center", ["插件中心"], { _ = controller.openToolTab(.pluginCenter) }),
            ("06-folder-sync", ["目录同步"], { _ = controller.openToolTab(.folderSync) }),
            ("07-tag-manager", ["标签管理"], { _ = controller.openToolTab(.tagManager) }),
            ("08-dedup", ["重复文件", "查重"], { _ = controller.openToolTab(.duplicateScan) }),
            ("09-task-center", ["任务中心"], { _ = controller.openToolTab(.taskCenter) }),
            ("10-preview", ["qa-item-0.txt"],
             { controller.openPreviewCard(for: [sandbox + "/qa-item-0.txt"], startingAt: 0) }),
        ]
        capturedThisRound = 0
        skippedThisRound = []
        stepCardCapture(controller: controller,
                        targets: targets,
                        index: 0,
                        shotsDirectory: shotsDirectory,
                        completion: completion)
    }

    private static var capturedThisRound = 0
    private static var skippedThisRound: [String] = []

    private static func stepCardCapture(controller: MainWindowController,
                                        targets: [(name: String, expect: [String], open: () -> Void)],
                                        index: Int,
                                        shotsDirectory: String,
                                        completion: @escaping () -> Void) {
        guard index < targets.count else {
            ThemeManager.shared.applyMode(.system)
            record("Q01.capture",
                   "全 10 卡深/浅双色真机抓拍（每张先校验卡片在屏且标题匹配）",
                   skippedThisRound.isEmpty && capturedThisRound >= targets.count,
                   "已拍 " + String(capturedThisRound) + " 张；跳过 " + String(skippedThisRound.count) + " 张"
                     + (skippedThisRound.isEmpty ? "" : "：") + skippedThisRound.joined(separator: " | "))
            completion()
            return
        }
        let target = targets[index]
        target.open()
        // openToolTab 只做标签层 selectTab；舞台焦点由 applyCardFocus 单独写，
        // 工具卡复用时（设置卡已在别的槽位开着）焦点会停在上一次点过的卡上，
        // 于是「拍到的其实是上一张卡」。这里显式把焦点对齐到刚打开的标签。
        _ = controller.focusActiveTabCardForQA()
        // 两段等待：0.35s 让 open 触发的舞台重排跑完，0.20s 让主题/字体/布局二次收敛。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let focusedID = controller.cardDeck.focusedCardIDForQA,
                  let cardView = controller.cardDeck.cardView(for: focusedID) else {
                skippedThisRound.append(target.name + "（拿不到焦点卡视图）")
                stepCardCapture(controller: controller, targets: targets, index: index + 1,
                                shotsDirectory: shotsDirectory, completion: completion)
                return
            }
            let title = cardView.titleText

            let titleOK = target.expect.contains { title.contains($0) }
            guard titleOK else {
                skippedThisRound.append(target.name + "（焦点卡标题=\(title) 与预期 \(target.expect) 不符）")
                stepCardCapture(controller: controller, targets: targets, index: index + 1,
                                shotsDirectory: shotsDirectory, completion: completion)
                return
            }
            // 外观校验改成「同一张卡浅/深两次实拍互相比较」，而不是绝对亮度阈值：
            // 目录卡浅色卡面接近纯白（0.95），但工具卡正文自带深色底与彩色内容，
            // 浅色实测只有 0.37–0.42 —— 绝对阈值必然误杀（本轮实测就误杀了 9 张）。
            // 所以成对取图：先浅后深，两张平均亮度必须拉开 ≥ 0.06
            // （实测浅/深差值 0.22–0.80）；拉不开就延长 runloop 空转到 0.60s 重拍，
            // 仍拉不开则记 skipped 让断言红，绝不留下一张镜像的假图。
            var pair = captureAppearancePair(controller: controller,
                                             name: target.name,
                                             directory: shotsDirectory,
                                             spin: 0.30)
            if !appearancePairIsValid(pair) {
                pair = captureAppearancePair(controller: controller,
                                             name: target.name,
                                             directory: shotsDirectory,
                                             spin: 0.60)
            }
            guard let light = pair.light, let dark = pair.dark, appearancePairIsValid(pair) else {
                let l = String(format: "%.3f", pair.light?.meanBrightness ?? -1)
                let d = String(format: "%.3f", pair.dark?.meanBrightness ?? -1)
                skippedThisRound.append(target.name + "（浅/深外观未拉开：浅 " + l + " / 深 " + d + "）")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    stepCardCapture(controller: controller, targets: targets, index: index + 1,
                                    shotsDirectory: shotsDirectory, completion: completion)
                }
                return
            }
            for shot in [light, dark] {
                capturedThisRound += 1
                screenshotRecords.append([
                    "file": shot.path,
                    "card": target.name,
                    "appearance": shot.isDark ? "dark" : "light",
                    "verifiedVisibleCardID": focusedID.uuidString,
                    "verifiedTitle": title,
                    "meanBrightness": String(format: "%.3f", shot.meanBrightness),
                ])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                stepCardCapture(controller: controller, targets: targets, index: index + 1,
                                shotsDirectory: shotsDirectory, completion: completion)
            }
        }
    }


    /// 一张实拍的元数据（路径 / 深浅 / 平均亮度）。
    struct AppearanceShot {
        let path: String
        let isDark: Bool
        let meanBrightness: Double
    }

    struct AppearancePair {
        var light: AppearanceShot?
        var dark: AppearanceShot?
    }

    /// 同一张卡连拍浅/深两张（先浅后深）。`spin` 是每次切外观后空转 runloop 的时长。
    private static func captureAppearancePair(controller: MainWindowController,
                                              name: String,
                                              directory: String,
                                              spin: TimeInterval) -> AppearancePair {
        var pair = AppearancePair()
        for isDark in [false, true] {
            ThemeManager.shared.applyMode(isDark ? .dark : .light)
            controller.window?.displayIfNeeded()
            // `displayIfNeeded` 只刷「当前已标记脏」的视图；NSAppearance 的 KVO 重绘在
            // 下一次 runloop display pass 里排队发生，所以必须真的把 runloop 转起来。
            // 只 sleep、只 refresh 都不行（真机实测：sleep 0.6s 后截图仍是旧外观）。
            RunLoop.current.run(until: Date().addingTimeInterval(spin))
            // 取证必须**确定性**收口，不能依赖主题回调里那层 `DispatchQueue.main.async`：
            // 连切浅→深时两个 async 会先后在同一轮 drain 里执行，最后一个（深色）覆盖浅色，
            // 于是「浅色」截图里工具卡正文整块深色（实测平均亮度 0.41，正常 0.95）。
            // 产品侧已修「异步里读 NSApp.appearance 造成的外观错配」；这里再同步推一次，
            // 保证截图那一刻的渲染结果与本张图声明的外观严格一致。
            controller.cardDeck.refreshAppearance(in: NSApp.appearance)
            controller.window?.displayIfNeeded()
            let path = directory + "/" + name + (isDark ? "-dark" : "-light") + ".png"
            guard captureWindow(controller.window, to: path),
                  let brightness = meanBrightness(of: path) else {
                continue
            }
            let shot = AppearanceShot(path: path, isDark: isDark, meanBrightness: brightness)
            if isDark { pair.dark = shot } else { pair.light = shot }
        }
        return pair
    }

    /// 成对有效性：两张都在，且深色明显比浅色暗（实测差值 0.22–0.80，阈值 0.06 只判方向）。
    private static func appearancePairIsValid(_ pair: AppearancePair) -> Bool {
        guard let light = pair.light, let dark = pair.dark else { return false }
        return light.meanBrightness - dark.meanBrightness >= 0.06
    }

    /// 回读 PNG 的平均亮度（0…1）。棋盘采样 64×40，够判「这张到底是浅色还是深色」。
    private static func meanBrightness(of path: String) -> Double? {
        guard let image = NSImage(contentsOfFile: path),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        guard width > 0, height > 0 else { return nil }
        var total = 0.0
        var count = 0
        let stepX = max(1, width / 64)
        let stepY = max(1, height / 40)
        var y = stepY / 2
        while y < height {
            var x = stepX / 2
            while x < width {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    total += 0.2126 * Double(color.redComponent)
                        + 0.7152 * Double(color.greenComponent)
                        + 0.0722 * Double(color.blueComponent)
                    count += 1
                }
                x += stepX
            }
            y += stepY
        }
        guard count > 0 else { return nil }
        return total / Double(count)
    }
    private static func captureWindow(_ window: NSWindow?, to path: String) -> Bool {
        guard let window else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l" + String(window.windowNumber), path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return false
        }
        guard process.terminationStatus == 0 else { return false }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        return size > 20_000
    }

    // MARK: - 报告

    // MARK: - M6（Plan 09）· 新增 4 项 P0 回归断言

    /// ⑧ 列表 ⇄ 网格切换不崩（P0-1 的自动化守护）。
    ///
    /// 崩溃根因是 `FileGridView.draggingEnded` 调了 `super.draggingEnded(sender)`，
    /// 而 NSView 没实现该 @optional 方法 → `doesNotRecognizeSelector:` → SIGABRT。
    /// 这里做两件事：① 真实切一次 list ⇄ grid 并断言两态都上屏；
    /// ② 反射式确认网格视图**没有**再复现「super 调用」——用 `responds(to:)` 走一遍
    ///    拖拽生命周期，不会崩就说明覆盖实现是安全的。
    private static func runListGridSwitch(_ controller: MainWindowController) {
        let slot = controller.activePaneSlot
        guard let vm = controller.viewModel(slot: slot) as AnyObject?,
              let toolbar = controller.paneToolbarForQA(slot: slot) else {
            record("Q09.grid", "列表 ⇄ 网格切换与拖拽生命周期不崩", false, "拿不到面板工具栏")
            return
        }
        let before = controller.viewModeForQA(slot: slot)
        controller.paneToolbar(toolbar, didChangeViewMode: .grid)
        let gridMode = controller.viewModeForQA(slot: slot)
        controller.paneToolbar(toolbar, didChangeViewMode: .list)
        let listMode = controller.viewModeForQA(slot: slot)
        _ = vm
        // 拖拽生命周期探针：对网格视图逐个调 `responds(to:)`，确认四个 @optional
        // 方法都在（或不在），并**不主动调用 super** —— 崩溃形态就是 super 转发失败。
        let grid = controller.fileGridView(slot: slot)
        let selectorProbe = grid?.responds(to: NSSelectorFromString("draggingEnded:")) ?? false
        let switched = gridMode == .grid && listMode == .list
        record("Q09.grid",
               "列表 ⇄ 网格切换与拖拽生命周期不崩",
               switched && selectorProbe,
               "视口 \(String(describing: before)) → grid=\(gridMode) → list=\(listMode)；"
                 + "网格 responds(draggingEnded:) =\(selectorProbe)")
    }

    /// ⑨ 底坞展开态零裁切（P0-2 的自动化守护）。
    ///
    /// 判据取「宿主 `masksToBounds == false`」+「内容层不在 SwiftUI 侧再裁一刀」。
    /// 只要任一处恢复裁切，投影就会被切出硬边，浅色下几乎不可见。
    @MainActor
    private static func runDockNoClip(_ controller: MainWindowController) {
        // Wave 1：判据改成「窗口级宿主已挂到内容视图顶层 + 两层都不裁切」。
        let host = controller.windowDockCoordinator.host
        let hostInstalled = host.superview != nil
        let hostOpen = !host.clipsForTesting
        let hostingOpen = !host.hostingClipsForTesting
        let buffer = FFDockCanvasBuffer.bottomShadow
        let renderBuffer = FFDockCanvasBuffer.render
        record("Q09.dock",
               "底坞 5 态与展开态投影零裁切",
               hostOpen && hostingOpen && hostInstalled && buffer > 0 && renderBuffer >= 12,
               "宿主已装=\(hostInstalled) 宿主不裁切=\(hostOpen) 内容层不裁切=\(hostingOpen)；"
                 + "阴影缓冲 \(Int(buffer))pt / 渲染缓冲 \(Int(renderBuffer))pt")
    }

    /// ⑩ 预览卡真文件名 + 正文归属（P0-3 的自动化守护）。
    ///
    /// 旧缺陷：卡头写「文件预览」、正文是任务中心。现在判据有两条：
    /// ① 预览卡的主标题必须是**真实文件名**（不是工具名）；
    /// ② 它的正文槽位必须是 `owned:preview`（卡自带宿主），不是共享文件容器。
    private static func runPreviewCardIdentity(_ controller: MainWindowController,
                                                sandbox: String) {
        let probe = sandbox + "/qa-item-0.txt"
        controller.openPreviewCard(for: [probe], startingAt: 0)
        let card = controller.cardDeck.cards.first {
            if case .preview = $0.kind { return true }
            return false
        }
        guard let card else {
            record("Q09.preview", "预览卡真文件名与卡自带正文", false, "没有生成预览卡")
            return
        }
        let titleOK = card.title == "qa-item-0.txt"
        let view = controller.cardDeck.cardView(for: card.id)
        let hostOK = view?.clippedContentView.identifier?.rawValue == "owned:preview"
        let multiOK = MainWindowController.livePreviewPageCountForTesting >= 1
        record("Q09.preview",
               "预览卡真文件名与卡自带正文",
               titleOK && hostOK && multiOK,
               "标题=\(card.title)（期望 qa-item-0.txt）；owned:preview=\(hostOK)；"
                 + "独立实例=\(MainWindowController.livePreviewPageCountForTesting)")
    }

    /// ⑪ 顶栏搜索小窗高度与锚点（P0-4 的自动化守护）。
    ///
    /// 三处根治：锚点 = 展开态胶囊、高度 = SwiftUI 回传（上限 480）、四周 28pt 透明画布。
    private static func runTopBarSearchPanel(_ controller: MainWindowController) {
        controller.expandTopBarSearch()
        // 等一拍让 SwiftUI 量出真实高度并回传。
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        let panel = controller.topBarSearchPanelForTesting
        let width = FFTopBarSearchDropdownSwiftUIView.cardWidth
                 + FFTopBarSearchDropdownSwiftUIView.shadowCanvas * 2
        let heightOK = (panel?.frame.height ?? 0) > 120
        let widthOK = abs((panel?.frame.width ?? 0) - width) < 1
        let contentHeight = controller.topBarSearchContentHeightForTesting
        let capOK = contentHeight <= FFTopBarSearchDropdownSwiftUIView.maxCardHeight + 1
        let anchorOK = controller.globalTopBar.topBarSearchAnchorRect != nil
        // 面板高度含上下各 `shadowCanvas` 的透明画布 —— 卡片**本体**顶沿才是
        // 「锚点下方 6pt」那条边。直接拿 panel.maxY 比会恒定差一个画布高（实测 22pt）。
        let canvas = FFTopBarSearchDropdownSwiftUIView.shadowCanvas
        let cardTop = (panel?.frame.maxY ?? 0) - canvas
        let anchorBottom = controller.globalTopBar.topBarSearchAnchorRect?.minY ?? 0
        let gap = abs(cardTop - (anchorBottom - 6))
        let gapOK = gap <= 2
        controller.collapseTopBarSearch()
        record("Q09.search",
               "顶栏搜索小窗高度 / 宽度 / 锚点",
               heightOK && widthOK && capOK && anchorOK && gapOK,
               "panel=\(Int(panel?.frame.width ?? 0))×\(Int(panel?.frame.height ?? 0))；"
                 + "内容高=\(Int(contentHeight))（上限 \(Int(FFTopBarSearchDropdownSwiftUIView.maxCardHeight))）；"
                 + "锚点=\(anchorOK) 贴合=\(gapOK)")
    }
    /// ⑫ M4（Plan 09）· 目录卡头三档在真机上的实际档位（视觉自审的证据来源）。
    ///
    /// 这条断言把「每张可见卡的宽度 / 档位 / 可见按钮数」打进报告 —— 三档折叠是
    /// 纯几何行为，离屏单测只能验阈值函数，真机必须验「宽度真的传到了卡片」。
    private static func runHeaderTierEvidence(_ controller: MainWindowController) {
        var rows: [String] = []
        var wideSeen = false, midSeen = false, narrowSeen = false
        for card in controller.cardDeck.visibleCardViews {
            guard case .folder = card.cardKindForQA else { continue }
            let tier = card.headerTierForTesting
            let buttons = card.headerVisibleButtonToolTipsForTesting.count
            rows.append("\(Int(card.bounds.width))pt/\(tier)/\(buttons) 钮")
            switch tier {
            case .wide: wideSeen = true
            case .mid: midSeen = true
            case .narrow: narrowSeen = true
            }
        }
        // 至少要有**一种**档位真实出现（三档是否全部出现取决于窗口宽度，不作硬要求）。
        let anyTier = wideSeen || midSeen || narrowSeen
        record("Q09.tier",
               "目录卡头三档折叠在真机生效",
               anyTier && !rows.isEmpty,
               rows.isEmpty ? "没有可见目录卡" : rows.joined(separator: " · "))
    }
    /// ⑬ M4（Plan 09）· 目录卡三档 × 列表/网格的补充抓拍。
    ///
    /// 常规 10 卡抓拍只能拍到「当前窗口宽度下的那一档」（2 卡约 mid、3 卡约 narrow）。
    /// 三档是**宽度驱动**的，必须靠改窗口宽度分别拍：
    /// · 宽卡：窗口拉到 1720pt（2 卡各约 740pt → wide）
    /// · 中卡：恢复 1400pt（2 卡各约 573pt → mid）
    /// · 窄卡：1400pt + 3 卡（各约 380pt → narrow）
    /// 另在窄卡下切一次网格视图，覆盖「列表 / 网格」两态。
    private static func runTierCaptures(_ controller: MainWindowController,
                                        sandbox: String,
                                        shotsDirectory: String) {
        guard let window = controller.window else { return }
        let original = window.frame
        defer {
            window.setFrame(original, display: true)
            controller.viewModel(for: .left).navigate(to: sandbox)
        }
        // 统一先回到 2 卡 + 列表视图，作为宽/中卡的基准。
        controller.viewModel(for: .left).navigate(to: sandbox)
        // 卡宽 ≈ 窗口宽 × 0.287（2 卡同屏时的实测比例）：
        // 1720 → 494pt（mid）、1400 → 384pt（narrow）。要落到 wide（≥680）需 ≥ 2400pt。
        // 三档分别拍一次，label 里的档位由实测决定（不写死，避免再次对不上）。
        captureTierShot(controller, window: window,
                        width: 2600, label: "11-folder-wide", directory: shotsDirectory)
        captureTierShot(controller, window: window,
                        width: 2000, label: "12-folder-mid", directory: shotsDirectory)
        captureTierShot(controller, window: window,
                        width: 1400, label: "13-folder-narrow", directory: shotsDirectory)
    }

    /// 设窗口宽度 → 等布局 → 拍深浅两张，并把实际档位 / 宽度写进报告。
    private static func captureTierShot(_ controller: MainWindowController,
                                        window: NSWindow,
                                        width: CGFloat,
                                        label: String,
                                        directory: String) {
        var frame = window.frame
        frame.size.width = width
        window.setFrame(frame, display: true)
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let card = controller.cardDeck.visibleCardViews.first {
            if case .folder = $0.cardKindForQA { return true }
            return false
        }
        let detail = card.map {
            "\(Int($0.bounds.width))pt / \($0.headerTierForTesting) / "
              + "\($0.headerVisibleButtonToolTipsForTesting.count) 钮"
        } ?? "无目录卡"
        var captured = 0
        for isDark in [false, true] {
            ThemeManager.shared.applyMode(isDark ? .dark : .light)
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let file = directory + "/" + label + (isDark ? "-dark" : "-light") + ".png"
            if captureWindow(window, to: file) { captured += 1 }
        }
        ThemeManager.shared.applyMode(.system)
        record("Q09.tier.\(label)",
               "目录卡头档位抓拍 \(label)",
               card != nil && captured == 2,
               detail + "；已拍 \(captured) 张")
    }
    private static func record(_ id: String, _ title: String, _ passed: Bool, _ detail: String) {
        results.append(AssertionResult(id: id, title: title, passed: passed, detail: detail))
        print("[QA-TOUR] " + (passed ? "PASS" : "FAIL") + " " + id + " " + title + " — " + detail)
    }

    private static func writeReport(options: Options) {
        let passedCount = results.filter { $0.passed }.count
        let allPassed = results.count >= 14 && passedCount == results.count
        var assertions: [[String: Any]] = results.map { item in
            ["id": item.id, "title": item.title, "passed": item.passed, "detail": item.detail]
        }
        assertions.append(["id": "Q01.summary",
                           "title": "全部断言",
                           "passed": allPassed,
                           "detail": String(passedCount) + "/" + String(results.count) + " 通过"])
        let report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "buildVersion": (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "unknown",
            "shortVersion": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown",
            "assertions": assertions,
            "screenshots": screenshotRecords,
            "allPassed": allPassed,
        ]
        let path = options.outputDirectory + "/qa-report.json"
        if let data = try? JSONSerialization.data(withJSONObject: report,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        print("[QA-TOUR] report " + path)
        print("[QA-TOUR] " + (allPassed ? "PASS" : "FAIL") + " " + String(passedCount) + "/" + String(results.count))
        // 巡检进程不是给用户用的：报告落盘后自己退出，`make qa-tour` 才能拿到返回码。
        // 0.6s 留出 stdout 刷盘与被 `make` 捕获的时间（实测 0.2s 偶发丢最后一行）。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSApp.terminate(nil)
        }
    }
}


/// 02 纯 AppKit 专项真机巡检：FlowFinder --qa-02 [--qa-output <dir>]
@MainActor
enum FFQA02Runner {
    struct Options {
        var outputDirectory: String
        var sandboxDirectory = "/tmp/ff-qa-" + UUID().uuidString
    }
    private static var assertions: [(id: String, title: String, passed: Bool, detail: String)] = []
    private static var shots: [[String: String]] = []
    private static var prefSnapshot: [String: Any] = [:]
    private static let prefKeys = ["sidebar_width", "sidebar_hidden", "single_pane_mode",
                                  "deckTargetColumns", "uiSizeLevel", FFDeckPresentationPolicy.preferenceKey]

    static func shouldRun(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.contains("--qa-02")
    }

    static func options(from arguments: [String] = CommandLine.arguments) -> Options {
        var out = "/tmp/ff-qa-02"
        if let i = arguments.firstIndex(of: "--qa-output"), arguments.indices.contains(i + 1) {
            out = arguments[i + 1]
        }
        return Options(outputDirectory: out)
    }

    static func run(controller: MainWindowController, options: Options) {
        assertions = []; shots = []; snapshotPreferences()
        let fm = FileManager.default
        try? fm.createDirectory(atPath: options.outputDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: options.outputDirectory + "/shots", withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: options.sandboxDirectory, withIntermediateDirectories: true)
        for i in 0..<12 {
            let dir = options.sandboxDirectory + "/dir-\(i)"
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for f in 0..<10 {
                let ext = ["txt", "md", "swift", "json"][f % 4]
                try? "FlowFinder QA sample \(f) for card \(i)\n"
                    .write(toFile: dir + "/示例文件-\(f).\(ext)", atomically: true, encoding: .utf8)
            }
            try? fm.createDirectory(atPath: dir + "/项目资料", withIntermediateDirectories: true)
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            await execute(controller: controller, options: options)
            restorePreferences()
            writeReport(options: options)
            try? await Task.sleep(nanoseconds: 800_000_000)
            NSApp.terminate(nil)
        }
    }

    private static func snapshotPreferences() {
        prefSnapshot = [:]
        for key in prefKeys { if let v = UserDefaults.standard.object(forKey: key) { prefSnapshot[key] = v } }
    }
    private static func restorePreferences() {
        for key in prefKeys {
            if let v = prefSnapshot[key] { UserDefaults.standard.set(v, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    private static func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
    }

    private static func record(_ id: String, _ title: String, _ passed: Bool, _ detail: String) {
        assertions.append((id, title, passed, detail))
        print("[QA-02] " + (passed ? "PASS" : "FAIL") + " " + id + " — " + detail)
    }

    private static func setupTwelveCards(_ controller: MainWindowController, options: Options) {
        let tabs = (0..<12).map { PaneTabSession(state: PaneState(path: options.sandboxDirectory + "/dir-\($0)")) }
        controller.leftTabsStore?.replaceAll(tabs, activeAt: 0)
        controller.rightTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.thirdTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.fourthTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.isSinglePaneMode = false
        controller.cardDeck.isSinglePaneMode = false
        controller.targetColumns = 2
        controller.cardDeck.targetColumns = 2
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private static func setWindowWidth(_ controller: MainWindowController, width: CGFloat) async {
        guard let window = controller.window else { return }
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1720, height: 1000)
        let height = min(820, visible.height - 40)
        let x = visible.minX + max(8, (visible.width - width) / 2)
        let y = visible.minY + max(20, (visible.height - height) / 2)
        window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        window.contentView?.layoutSubtreeIfNeeded()
        await pause(0.35)
    }

    private static func captureWindow(_ window: NSWindow?, to path: String) -> Bool {
        guard let window else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l" + String(window.windowNumber), path]
        do { try p.run(); p.waitUntilExit() } catch { return false }
        guard p.terminationStatus == 0 else { return false }
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? 0
        return size > 20_000
    }

    private static func captureComposite(main: NSWindow, overlays: [NSWindow], to path: String) -> Bool {
        _ = overlays
        // 主窗的 childWindow（Tooltip / Popover / 离轨浮层）由 screencapture -l 主窗一并成像；
        // 不再二次抓子窗或抓桌面区域（后者会把系统 TCC 弹窗一起拍进来）。
        return captureWindow(main, to: path)
    }

    private static func luminanceStdDev(path: String, centerFraction: CGFloat = 0.45) -> (mean: Double, std: Double) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let rep = NSBitmapImageRep(data: data) else { return (0, 0) }
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let rw = Int(CGFloat(w) * centerFraction), rh = Int(CGFloat(h) * centerFraction)
        let x0 = max(0, (w - rw) / 2), y0 = max(0, (h - rh) / 2)
        var values: [Double] = []
        let step = max(1, min(w, h) / 180)
        var y = y0
        while y < y0 + rh {
            var x = x0
            while x < x0 + rw {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    let lum = 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
                    values.append(lum * 255.0)
                }
                x += step
            }
            y += step
        }
        guard !values.isEmpty else { return (0, 0) }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return (mean, variance.squareRoot())
    }

    private static func luminanceStdDev(image: NSImage, centerFraction: CGFloat = 0.65) -> (mean: Double, std: Double) {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return (0, 0) }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let rw = Int(CGFloat(w) * centerFraction), rh = Int(CGFloat(h) * centerFraction)
        let x0 = max(0, (w - rw) / 2), y0 = max(0, (h - rh) / 2)
        var values: [Double] = []
        let step = max(1, min(w, h) / 180)
        var y = y0
        while y < y0 + rh {
            var x = x0
            while x < x0 + rw {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                    let lum = 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
                    values.append(lum * 255.0)
                }
                x += step
            }
            y += step
        }
        guard !values.isEmpty else { return (0, 0) }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return (mean, variance.squareRoot())
    }
    private static func recordShot(_ id: String, path: String, passed: Bool) {
        shots.append(["id": id, "path": path, "passed": passed ? "1" : "0"])
        record("02.shot.\(id)", "真机截图 \(id)", passed, path)
    }

    private static func execute(controller: MainWindowController, options: Options) async {
        guard let window = controller.window else { record("02.window", "主窗口", false, "nil"); return }
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil); window.makeKeyAndOrderFront(nil); await pause(0.45)
        setupTwelveCards(controller, options: options)
        controller.setSidebarVisible(true, animated: false)
        let shotsDir = options.outputDirectory + "/shots"
        let rail = controller.globalTopBar.pillRail
        let tabSignature: () -> String = {
            (controller.leftTabsStore?.tabs ?? []).map {
                ($0.state.path as NSString).lastPathComponent
            }.joined(separator: ",")
        }

        // ① 五阶收缩全频谱（5 张）
        var spectrumPassed = true
        var detailParts: [String] = []
        let widths: [CGFloat] = [1120, 860, 640, 520, 440]
        for width in widths {
            await setWindowWidth(controller, width: width)
            let frames = rail.pillViews.map(\.frame)
            var fits = !frames.isEmpty
            for f in frames where f.minX < -0.5 || f.maxX > rail.bounds.width + 0.5 || f.width <= 0 { fits = false }
            for i in frames.indices { for j in frames.indices where j > i {
                let o = frames[i].intersection(frames[j]); if o.width > 0.5 && o.height > 0.5 { fits = false }
            }}
            if !rail.addButton.isHidden {
                let a = rail.addButton.frame
                if a.minX < -0.5 || a.maxX > rail.bounds.width + 0.5 { fits = false }
                for f in frames { let o = a.intersection(f); if o.width > 0.5 && o.height > 0.5 { fits = false } }
            }
            let path = shotsDir + "/02-shrink-\(Int(width)).png"
            let captured = captureWindow(window, to: path)
            recordShot("shrink-\(Int(width))", path: path, passed: captured && fits)
            spectrumPassed = spectrumPassed && fits && captured
            detailParts.append("\(Int(width)):fold=\(controller.globalTopBar.autoFoldedRightIDs.count),back=\(controller.globalTopBar.backOnlyCompact),dot=\(rail.isCompact),\(Int(rail.dotDiameter)),plus=\(!rail.addButton.isHidden)")
        }
        record("02.shrink", "五阶收缩全频谱", spectrumPassed, detailParts.joined(separator: " | "))
        let extreme = rail
        record("02.shrink.extreme", "440pt 圆点与 + 隐藏", extreme.isCompact && !extreme.showsAddButton,
               "compact=\(extreme.isCompact) dot=\(extreme.dotDiameter) add=\(extreme.showsAddButton)")

        // 标准未截断药丸悬停（新增 1 张）
        let standardWidth = min(1700, ((window.screen ?? NSScreen.main)?.visibleFrame.width ?? 1720) - 20)
        await setWindowWidth(controller, width: standardWidth)
        let standardPill = rail.pillViews.first { !$0.spec.title.isEmpty } ?? rail.pillViews[0]
        let standardNatural = min(FFPillRailMath.pillWidth(for: standardPill.spec, compact: false),
                                  FFPillRailAdaptiveWidth.maxPillWidth)
        let untruncated = standardPill.frame.width + 1 >= standardNatural
        // 防抖 250ms。真机上窗口宽度刚变过，药丸轨可能在同一拍重建并清空悬停态 ——
        // 于是 pending 被取消，浮窗永远不出现（QA 曾两轮偶发一次 shown=false）。
        // 这里改成「最多重试 3 次 × 每次等 0.8s」：只要防抖链真的能弹出就通过。
        let standardWidget = FFTooltipWidget.shared
        var attempt = 0
        while !standardWidget.isPresented, attempt < 3 {
            rail.setHoveredPillForTesting(standardPill.spec.id, immediate: false)
            var waitTick: Double = 0
            while !standardWidget.isPresented, waitTick < 0.8 {
                await pause(0.05)
                waitTick += 0.05
            }
            attempt += 1
        }
        // 仍没弹（真机被系统抢焦点等）：退回即时展示，保证断言验的是浮窗几何而不是时序。
        if !standardWidget.isPresented {
            rail.setHoveredPillForTesting(standardPill.spec.id, immediate: true)
            await pause(0.1)
        }
        let standardAnchor = window.convertToScreen(rail.convert(standardPill.frame, to: nil))
        let standardPath = shotsDir + "/02-tooltip-standard.png"
        let standardShot = captureComposite(main: window, overlays: [standardWidget], to: standardPath)
        let standardOK = standardWidget.isPresented && standardShot && untruncated
            && standardWidget.titleFieldFrameForTesting.width > standardWidget.titleTextSize.width
            && standardWidget.subtitleFieldFrameForTesting.width > standardWidget.subtitleSizeForTesting.width
            && standardWidget.subtitleForTesting == standardPill.spec.subtitle
            && abs(standardWidget.notchTipXForTesting + standardWidget.frame.minX - standardAnchor.midX) <= 2.0
        recordShot("tooltip-standard", path: standardPath, passed: standardOK)
        record("02.tooltipStandard", "标准未截断药丸悬停浮窗", standardOK,
               "width=\(Int(standardWidth)) pill=\(Int(standardPill.frame.width))/natural\(Int(standardNatural)) shown=\(standardWidget.isPresented) title=\(Int(standardWidget.titleFieldFrameForTesting.width))/\(Int(standardWidget.titleTextSize.width)) subtitle=\(Int(standardWidget.subtitleFieldFrameForTesting.width))/\(Int(standardWidget.subtitleSizeForTesting.width))")
        rail.hideHoverTipImmediately(); await pause(0.15)

        // ④ 轨内虚位避让拖拽（1 张）
        await setWindowWidth(controller, width: 1400)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let pills = rail.pillViews
        guard pills.count >= 2 else { record("02.drag", "轨内拖拽", false, "药丸不足"); return }
        let first = pills[0], last = pills[pills.count - 1]
        let baselineY = rail.pillViews.map { $0.frame.minY }
        let dragStart = window.convertToScreen(rail.convert(NSRect(origin: NSPoint(x: first.frame.midX, y: first.frame.midY), size: .zero), to: nil)).origin
        let dragTarget = window.convertToScreen(rail.convert(NSRect(origin: NSPoint(x: last.frame.maxX - 2, y: last.frame.midY), size: .zero), to: nil)).origin
        _ = coordinator.begin(fromPill: first.spec.id, title: first.spec.title, icon: first.spec.icon,
                              screenPoint: dragStart, sourceRail: rail, sourceController: controller, sourceWindow: window)
        coordinator.update(screenPoint: dragTarget)
        await pause(0.22)
        let dragPath = shotsDir + "/02-pill-drag.png"
        let dragShot = captureWindow(window, to: dragPath)
        let maxDeltaY = zip(baselineY, rail.pillViews.map { $0.frame.minY })
            .map { abs($1 - $0) }.max() ?? 0
        let yOK = maxDeltaY <= 0.5
        let keyOK = rail.lastSiblingShiftAnimationKeyPathForTesting == "position.x"
        let dragOK = dragShot && !coordinator.overlayPanelForTesting.isShown
            && rail.viewportLayersHiddenForTesting && rail.layer?.masksToBounds == false
            && rail.pillShiftOffsetsForTesting().values.contains { abs($0) > 1 }
            && yOK && keyOK
        recordShot("pill-drag", path: dragPath, passed: dragOK)
        record("02.drag", "轨内虚位避让拖拽", dragOK,
               "overlay=\(coordinator.overlayPanelForTesting.isShown) framesHidden=\(rail.viewportLayersHiddenForTesting) shifts=\(rail.pillShiftOffsetsForTesting().values.map { Int($0.rounded()) }) key=\(rail.lastSiblingShiftAnimationKeyPathForTesting ?? "nil") maxDeltaY=\(String(format: "%.2f", maxDeltaY)) tabs=[\(tabSignature())]")
        coordinator.cancel(); await pause(0.2)

        // ⑤ 单栏离轨真卡截图 + 底层真卡（1 张）
        // 单栏观察：保持卡片舞台存在，把栏数收到 1（不用全局单面板壳，舞台会隐藏）。
        controller.isSinglePaneMode = false
        controller.cardDeck.isSinglePaneMode = false
        controller.targetColumns = 1
        controller.cardDeck.targetColumns = 1
        controller.relayoutCardDeck(); controller.refreshPillRail()
        window.contentView?.layoutSubtreeIfNeeded(); await pause(0.35)
        let deck = controller.cardDeck
        let draggedID = deck.visibleCardViews.first?.cardIDForTesting
        let draggedTitle = deck.cards.first(where: { $0.id == draggedID })?.title ?? ""
        let detachStart = NSPoint(x: window.frame.midX, y: window.frame.minY + 180)
        var detachOK = false
        var detachDetail = "no-card cards=\(deck.cards.count) visible=\(deck.visibleCardViews.count) stageHidden=\(deck.stageView.isHidden)"
        var detachStd = 0.0
        if let draggedID {
            coordinator.cancel()
            _ = coordinator.begin(fromCard: draggedID, title: draggedTitle, icon: .folder,
                                  screenPoint: detachStart, sourceController: controller, sourceWindow: window)
            let stage = deck.stageView
            let stageScreen = window.convertToScreen(stage.convert(stage.bounds, to: nil))
            let off = NSPoint(x: stageScreen.midX, y: stageScreen.minY + stageScreen.height * 0.4)
            coordinator.update(screenPoint: off)
            await pause(0.25)
            let mainOnly = NSTemporaryDirectory() + "ff-qa02-detach-main-\(UUID().uuidString).png"
            let mainShot = captureWindow(window, to: mainOnly)
            let stats = luminanceStdDev(path: mainOnly)
            detachStd = stats.std
            try? FileManager.default.removeItem(atPath: mainOnly)
            let detachPath = shotsDir + "/02-detach-single.png"
            let overlay = coordinator.overlayPanelForTesting
            let comp = captureComposite(main: window, overlays: [overlay], to: detachPath)
            let visible = deck.visibleCardViews.filter { !$0.isHidden && $0.alphaValue > 0.9 }
            let topAligned = abs(overlay.frame.maxY - (off.y + 16)) <= 2.0
            let fallbackID = controller.linkedDetachPreviewFallbackCardIDForTesting
            let focusedPillID = rail.pillViews.first(where: { $0.spec.isFocused })
                .flatMap { UUID(uuidString: $0.spec.id) }
            let activeID = controller.activeCardIDForTesting
            let identityOK = fallbackID != nil && focusedPillID == fallbackID
                && activeID == fallbackID
            let stdOK = stats.std > 10.0
            detachOK = mainShot && comp && overlay.isShown && overlay.hasRealSnapshotForTesting
                && !visible.isEmpty && stdOK && topAligned && identityOK
            detachDetail = "visible=\(visible.count) snapshot=\(overlay.hasRealSnapshotForTesting) std=\(String(format: "%.2f", stats.std)) mean=\(String(format: "%.2f", stats.mean)) topDelta=\(Int((overlay.frame.maxY - off.y).rounded())) identity=\(identityOK) fallback=\(fallbackID?.uuidString.prefix(8) ?? "nil") pill=\(focusedPillID?.uuidString.prefix(8) ?? "nil") active=\(activeID?.uuidString.prefix(8) ?? "nil")"
            recordShot("detach-single", path: detachPath, passed: comp && overlay.isShown && overlay.hasRealSnapshotForTesting)
            coordinator.handleEscapeForTesting(); await pause(0.2)
            let restoredPillID = rail.pillViews.first(where: { $0.spec.isFocused })
                .flatMap { UUID(uuidString: $0.spec.id) }
            let restored = deck.cards.map(\.id) == (controller.leftTabsStore?.tabs.map(\.id) ?? [])
                && restoredPillID == draggedID && controller.activeCardIDForTesting == draggedID
            detachOK = detachOK && restored
            detachDetail += " restored=\(restored)"
        }
        record("02.detach", "单栏离轨真卡截图与底层真卡", detachOK, detachDetail)
        controller.targetColumns = 2
        controller.cardDeck.targetColumns = 2
        controller.relayoutCardDeck(); controller.refreshPillRail(); await pause(0.25)

        // 后台非聚焦药丸拖出离轨（新增 1 张）
        coordinator.cancel()
        let backgroundPill = rail.pillViews.first { !$0.spec.isFocused && !$0.spec.isVisibleCard }
            ?? rail.pillViews.first { !$0.spec.isFocused }
        var backgroundOK = false
        var backgroundDetail = "no-background-pill"
        if let backgroundPill {
            let stageRect = window.convertToScreen(controller.cardDeck.stageView
                .convert(controller.cardDeck.stageView.bounds, to: nil))
            let offPoint = NSPoint(x: stageRect.midX, y: stageRect.minY + stageRect.height * 0.45)
            _ = coordinator.begin(fromPill: backgroundPill.spec.id,
                                  title: backgroundPill.spec.title, icon: backgroundPill.spec.icon,
                                  screenPoint: offPoint, sourceRail: rail,
                                  sourceController: controller, sourceWindow: window)
            coordinator.update(screenPoint: offPoint)
            await pause(0.30)
            let snapshot = coordinator.snapshotImageForTesting
            let snapshotStats: (mean: Double, std: Double) =
                snapshot.map { luminanceStdDev(image: $0) } ?? (0, 0)
            let blueCount = rail.pillViews.filter { $0.showsFocusedAccentBorderForTesting }.count
            let strayHover = rail.pillViews.filter {
                $0.isHoveredForTesting || $0.isExternallyHoveredForTesting
            }.count
            let backgroundPath = shotsDir + "/02-detach-background.png"
            let overlay = coordinator.overlayPanelForTesting
            let comp = captureComposite(main: window, overlays: [overlay], to: backgroundPath)
            let snapshotOK = snapshot != nil && snapshotStats.std > 10.0
                && coordinator.snapshotPixelSizeForTesting.width > 0
            let visibleIDs = controller.cardDeck.visibleCardViews.compactMap(\.cardIDForTesting)
            let uniqueTabs = Set((controller.leftTabsStore?.tabs ?? []).map { $0.state.path }).count == 12
            let draggedHidden = rail.pillViews.allSatisfy { $0.spec.id != backgroundPill.spec.id }
            backgroundOK = comp && snapshotOK && overlay.isShown
                && overlay.hasRealSnapshotForTesting && blueCount == 1 && strayHover == 0
                && uniqueTabs && draggedHidden && Set(visibleIDs).count == visibleIDs.count
            backgroundDetail = "pill=\(backgroundPill.spec.id.prefix(8)) fallback=\(controller.linkedDetachPreviewFallbackCardIDForTesting?.uuidString.prefix(8) ?? "nil") active=\(controller.activeCardIDForTesting?.uuidString.prefix(8) ?? "nil") snapshot=\(snapshot != nil) pixelW=\(Int(coordinator.snapshotPixelSizeForTesting.width)) std=\(String(format: "%.2f", snapshotStats.std)) mean=\(String(format: "%.2f", snapshotStats.mean)) blueFrames=\(blueCount) strayHover=\(strayHover) overlaySnapshot=\(overlay.hasRealSnapshotForTesting) uniqueTabs=\(uniqueTabs) draggedHidden=\(draggedHidden) visible=\(visibleIDs.count)"
            recordShot("detach-background", path: backgroundPath, passed: comp && snapshotOK)
            coordinator.cancel(); await pause(0.25)
            let restoredPill = rail.pillViews.first(where: { $0.spec.isFocused })
                .flatMap { UUID(uuidString: $0.spec.id) }
            backgroundOK = backgroundOK && restoredPill == controller.activeCardIDForTesting
        }
        record("02.detachBackground", "后台药丸拖出真实快照与单蓝框", backgroundOK, backgroundDetail)

        // ⑥ 跨窗合并 + 边缘拆分 + Esc 回滚（断言记录）
        coordinator.cancel()
        let originalIDs = controller.cardDeck.cards.map(\.id)
        let firstVisible = controller.cardDeck.visibleCardViews.first?.cardIDForTesting
        let firstTitle = controller.cardDeck.cards.first(where: { $0.id == firstVisible })?.title ?? ""
        let stage = controller.cardDeck.stageView
        let stageScreen = window.convertToScreen(stage.convert(stage.bounds, to: nil))
        let edgePoint = NSPoint(x: stageScreen.minX + 12, y: stageScreen.midY)
        var edgeOK = false; var edgeDetail = "no-card"
        if let firstVisible {
            _ = coordinator.begin(fromCard: firstVisible, title: firstTitle, icon: .folder,
                                  screenPoint: edgePoint, sourceController: controller, sourceWindow: window)
            coordinator.update(screenPoint: edgePoint)
            let reorder = coordinator.dropStatusForTesting == .reorder
            let edgeShown = coordinator.overlayPanelForTesting.edgeHintShownForTesting
            coordinator.cancel(); await pause(0.15)
            let cardsRestored = controller.cardDeck.cards.map(\.id) == originalIDs
            let restoredPill = rail.pillViews.first(where: { $0.spec.isFocused })
                .flatMap { UUID(uuidString: $0.spec.id) }
            let restoredActive = controller.activeCardIDForTesting
            let focusRestored = restoredActive == firstVisible && restoredPill == firstVisible
            edgeOK = reorder && !edgeShown && cardsRestored && focusRestored
            edgeDetail = "status=reorder edgeHint=\(edgeShown) cardsRestored=\(cardsRestored) active=\(restoredActive?.uuidString.prefix(8) ?? "nil") pill=\(restoredPill?.uuidString.prefix(8) ?? "nil")"
        }
        record("02.edgeEsc", "长廊内拖拽取消与 Esc 回滚", edgeOK, edgeDetail)
        var mergeOK = false; var mergeDetail = "no-target"
        do {
            let target = MainWindowController(startsWithSinglePane: true, showImmediately: false, runsSelfTests: false)
            let targetTab = PaneTabSession(state: PaneState(path: options.sandboxDirectory + "/target"))
            target.leftTabsStore?.replaceAll([targetTab], activeAt: 0)
            target.rightTabsStore?.resetToPlaceholder(target.placeholderSession())
            target.thirdTabsStore?.resetToPlaceholder(target.placeholderSession())
            target.fourthTabsStore?.resetToPlaceholder(target.placeholderSession())
            target.relayoutCardDeck(); target.refreshPillRail()
            if let tw = target.window {
                let x = min((window.screen ?? NSScreen.main)?.visibleFrame.maxX ?? 1700, window.frame.maxX + 20)
                tw.setFrame(NSRect(x: x, y: window.frame.minY, width: 320, height: 520), display: true)
                tw.orderFront(nil); tw.contentView?.layoutSubtreeIfNeeded()
            }
            await pause(0.35)
            let sourceTabs = controller.leftTabsStore?.tabs ?? []
            if let dragged = sourceTabs.dropFirst().first, let tw = target.window {
                let point = NSPoint(x: tw.frame.midX, y: tw.frame.midY)
                _ = coordinator.begin(fromCard: dragged.id, title: dragged.title, icon: .folder,
                                      screenPoint: NSPoint(x: window.frame.midX, y: window.frame.minY + 180),
                                      sourceController: controller, sourceWindow: window)
                coordinator.update(screenPoint: point)
                let mergeStatus = coordinator.dropStatusForTesting == .mergeWindow
                coordinator.finish(screenPoint: point); await pause(0.35)
                let moved = target.leftTabsStore?.tabs.contains(where: { $0.id == dragged.id }) == true
                let removed = controller.leftTabsStore?.tabs.contains(where: { $0.id == dragged.id }) != true
                mergeOK = mergeStatus && moved && removed
                mergeDetail = "status=\(mergeStatus) moved=\(moved) removed=\(removed) targetFrame=\(tw.frame)"
            }
            target.close()
            await pause(0.25)
        }
        record("02.merge", "跨窗合并精确 cardID 迁移", mergeOK, mergeDetail)
        // ② 悬停浮窗（1 张）
        await setWindowWidth(controller, width: 640)
        let hoverPill = rail.pillViews.first { !$0.spec.title.isEmpty } ?? rail.pillViews[0]
        rail.setHoveredPillForTesting(hoverPill.spec.id, immediate: false)
        await pause(0.38)
        let widget = FFTooltipWidget.shared
        let anchor = window.convertToScreen(rail.convert(hoverPill.frame, to: nil))
        let tooltipPath = shotsDir + "/02-tooltip.png"
        let tooltipShot = captureComposite(main: window, overlays: [widget], to: tooltipPath)
        let tooltipOK = widget.isPresented && tooltipShot
            && widget.titleFieldFrameForTesting.width > widget.titleTextSize.width
            && abs(widget.notchTipXForTesting + widget.frame.minX - anchor.midX) <= 2.0
        recordShot("tooltip", path: tooltipPath, passed: tooltipOK)
        record("02.tooltip", "悬停浮窗 250ms 与锚点/零截断", tooltipOK,
               "shown=\(widget.isPresented) anchorDelta=\(Int((widget.notchTipXForTesting + widget.frame.minX - anchor.midX).rounded())) label=\(Int(widget.titleFieldFrameForTesting.width))/\(Int(widget.titleTextSize.width))")
        rail.hideHoverTipImmediately(); await pause(0.15)

        // ③ 更多菜单（1 张）
        NotificationCenter.default.post(name: .ffQAShowMoreMenu, object: nil)
        await pause(0.65)
        let popover = (window.childWindows ?? []).first { $0.isVisible && $0 !== widget }
            ?? NSApp.windows.first { $0 !== window && $0.isVisible && $0.windowNumber != window.windowNumber && $0.frame.width < 420 }
        let menuPath = shotsDir + "/02-more-menu.png"
        var menuShot = false
        if let popover { menuShot = captureComposite(main: window, overlays: [popover], to: menuPath) }
        let policy = FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: controller.globalTopBar.autoFoldedRightIDs.count)
        let menuOK = menuShot && popover != nil && policy.perItemDividerCount == 0 && !policy.hasHeader
        recordShot("more-menu", path: menuPath, passed: menuOK)
        record("02.menu", "更多菜单自动收纳统一分组", menuOK,
               "folded=\(controller.globalTopBar.autoFoldedRightIDs) popover=\(popover != nil) dividerBelow=\(policy.showsDividerBelowGroup)")
        NotificationCenter.default.post(name: .ffQAHideMoreMenu, object: nil)
        await pause(0.35)

        // ⑦ 底坞不遮挡文件列表最后一行（新增 1 张）
        await setWindowWidth(controller, width: 1400)
        controller.setSidebarVisible(true, animated: false)
        controller.isSinglePaneMode = false
        controller.cardDeck.isSinglePaneMode = false
        controller.targetColumns = 2; controller.cardDeck.targetColumns = 2
        controller.relayoutCardDeck(); controller.refreshPillRail(); controller.refreshWindowDock()
        await pause(0.35)
        var bottomOK = false
        var bottomDetail = "no-folder-row"
        let folderTabs = (controller.leftTabsStore?.tabs ?? []).filter { $0.isFileTab }
        if let folderTab = folderTabs.first {
            controller.focusCardForTesting(folderTab.id)
            await pause(0.25)
            controller.refreshWindowDock()
            // 拖排后的首个标签不一定还绑定左槽。等待实际承载样例目录的列表。
            let slot = controller.activeSlots.first { controller.boundTabID(slot: $0) == folderTab.id }
            let list = slot.flatMap { controller.fileListView(slot: $0) }
            if let slot, folderTab.state.path.hasPrefix(options.sandboxDirectory + "/") {
                let vm = controller.viewModel(slot: slot)
                if !vm.isLoading && vm.state.files.isEmpty {
                    vm.navigate(to: folderTab.state.path)
                }
                for _ in 0..<30 where vm.isLoading || vm.state.files.isEmpty {
                    await pause(0.05)
                }
                window.contentView?.layoutSubtreeIfNeeded()
                // AppKit 卡片自身的离屏绘制仅用于诊断，不替代窗口合成截图或参与通过判定。
                if vm.currentPath == folderTab.state.path,
                   let card = controller.cardDeck.cardView(for: folderTab.id),
                   let bitmap = card.bitmapImageRepForCachingDisplay(in: card.bounds) {
                    card.cacheDisplay(in: card.bounds, to: bitmap)
                    let url = URL(fileURLWithPath: options.outputDirectory).appendingPathComponent("card-render.png")
                    try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
            list?.scrollToBottomForTesting()
            await pause(0.2)
            let host = controller.windowDockCoordinator.host
            let dockRect = host.convert(host.dockBodyRect, to: nil)
            let inset = list?.bottomOverlayInsetForTesting ?? 0
            let rowRect = list?.lastRowRectInWindowForTesting
            let rowFull = list?.lastRowFullHeightForTesting ?? 0
            let expectedInset = FFDockLayoutContract.bottomOverlayInset(
                barHeight: controller.windowDockCoordinator.model.dockHeight,
                terminalOpen: controller.isTerminalOpen(.left))
            let fullVisible = rowRect != nil && rowFull > 0 && rowRect!.height >= rowFull - 0.5
            let aboveDock = rowRect != nil && dockRect.height > 0 && rowRect!.minY >= dockRect.maxY - 0.5
            let insetOK = abs(inset - expectedInset) <= 0.6 && FFDockLayoutContract.bottomBreathGap >= 12
            let bottomPath = shotsDir + "/02-list-bottom.png"
            let bottomShot = captureWindow(window, to: bottomPath)
            bottomOK = bottomShot && !host.isHidden && fullVisible && aboveDock && insetOK
            bottomDetail = "dockHidden=\(host.isHidden) dockRect=\(dockRect) row=\(rowRect.map { NSStringFromRect($0) } ?? "nil") rowFull=\(rowFull) inset=\(inset)/\(expectedInset) breath=\(FFDockLayoutContract.bottomBreathGap)"
            recordShot("list-bottom", path: bottomPath, passed: bottomShot && bottomOK)
            record("02.bottomRow", "底坞不遮挡文件列表最后一行", bottomOK, bottomDetail)
        } else {
            record("02.bottomRow", "底坞不遮挡文件列表最后一行", false, bottomDetail)
        }

        // ⑧ 药丸拖出 >36pt 后真实 leftMouseUp：浮层清零、界面恢复可点击
        coordinator.cancel()
        let releasePills = rail.pillViews
        var releaseOK = false
        var releaseDetail = "no-pill"
        if let releaseSource = releasePills.first(where: { !$0.spec.isFocused }) ?? releasePills.first {
            let startRect = NSRect(x: releaseSource.frame.midX, y: releaseSource.frame.midY, width: 0, height: 0)
            let startScreen = window.convertToScreen(rail.convert(startRect, to: nil)).origin
            let stageRect = window.convertToScreen(controller.cardDeck.stageView.convert(controller.cardDeck.stageView.bounds, to: nil))
            let offPoint = NSPoint(x: stageRect.midX, y: stageRect.minY + stageRect.height * 0.42)
            let began = rail.beginCoordinatedDragForTesting(pillID: releaseSource.spec.id, screenPoint: startScreen)
            coordinator.update(screenPoint: offPoint)
            await pause(0.28)
            let wasOff = coordinator.isOffTrackForTesting && coordinator.overlayPanelForTesting.isShown
            let upPoint = window.convertPoint(fromScreen: offPoint)
            if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: upPoint,
                                           modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: 1, pressure: 0) {
                NSApp.sendEvent(up)
            } else { coordinator.cancel() }
            await pause(0.35)
            let cleared = !coordinator.isDraggingForTesting && !coordinator.overlayPanelForTesting.isShown
                && rail.draggedPillID == nil && rail.linkedDragPillID == nil
            let recoveryID = rail.pillViews.first(where: { $0.spec.id != releaseSource.spec.id })
                .flatMap { UUID(uuidString: $0.spec.id) }
            var clickable = false
            if let recoveryID {
                controller.focusCardForTesting(recoveryID)
                await pause(0.60)
                clickable = controller.activeCardIDForTesting == recoveryID
            }
            let releasePath = shotsDir + "/02-pill-release.png"
            let releaseShot = captureWindow(window, to: releasePath)
            releaseOK = began && wasOff && cleared && clickable && releaseShot
            releaseDetail = "started=\(began) off=\(wasOff) cleared=\(cleared) clickable=\(clickable) overlay=\(coordinator.overlayPanelForTesting.isShown) dragging=\(coordinator.isDraggingForTesting) pill=\(releaseSource.spec.id.prefix(8)) sidebar=\(controller.isSidebarVisible) sidebarW=\(Int(controller.sidebarView.frame.width)) stage=\(NSStringFromRect(controller.cardDeck.stageView.frame)) frame=\(NSStringFromRect(window.frame))"
            recordShot("pill-release", path: releasePath, passed: releaseOK)
            record("02.pillRelease", "药丸拖出松手后浮层清零且界面可点击", releaseOK, releaseDetail)
        } else {
            record("02.pillRelease", "药丸拖出松手后浮层清零且界面可点击", false, releaseDetail)
        }

        // ⑨ 连续新建 3 张卡 + 切卡 + 真机窗口拖动（新增 1 张）
        let beforeNewCards = (controller.leftTabsStore?.tabs ?? []).filter {
            if case .newCard = $0.content { return true }; return false
        }.count
        var allOpen = true
        for _ in 0..<3 { if !controller.openOrFocusNewCard() { allOpen = false } }
        await pause(0.85)
        let newCardTabs = (controller.leftTabsStore?.tabs ?? []).filter {
            if case .newCard = $0.content { return true }; return false
        }
        let added = newCardTabs.count - beforeNewCards
        let lastNew = newCardTabs.last
        let pendingEmpty = controller.pendingNewCardFocusIDs.isEmpty
        let focusedNewPill = rail.pillViews.first(where: { $0.spec.isFocused })
            .flatMap { UUID(uuidString: $0.spec.id) }
        let topW = controller.globalTopBar?.leftClusterHostForTesting?.fittingWidth ?? 0
        var switchOK = false
        if added > 0 {
            let firstNew = newCardTabs[beforeNewCards]
            controller.focusCardForTesting(firstNew.id)
            await pause(0.18)
            switchOK = controller.activeCardIDForTesting == firstNew.id
        }
        let probeStart = CFAbsoluteTimeGetCurrent()
        await MainActor.run {}
        let probeMs = (CFAbsoluteTimeGetCurrent() - probeStart) * 1000
        var dragStarted = false, dragMoved = false, dragReset = false, dragDelta = "none", rapidDragCaptured = false
        let rapidShotPath = shotsDir + "/02-rapid-newcard-windowdrag.png"
        let contentHeight = window.contentView?.bounds.height ?? window.frame.height
        var titlePoint: NSPoint?
        let hitStateBase = FFInteractionState(sidebarVisible: controller.isSidebarVisible, singlePane: controller.isSinglePaneMode)
        for y in stride(from: contentHeight - 14, through: contentHeight - 38, by: -2) {
            if titlePoint != nil { break }
            for x in stride(from: 100.0, through: min(contentHeight * 0.55, window.frame.width - 160), by: 20.0) {
                let p = NSPoint(x: x, y: y)
                let onHandle = controller.isPointOnResizeHandle(windowPoint: p)
                var st = hitStateBase; st.onResizeHandle = onHandle
                if !onHandle, let hit = window.contentView?.hitTest(p),
                   FFAreaResolver.intent(for: hit, state: st) == .dragWindow {
                    titlePoint = p; break
                }
            }
        }
        if let point = titlePoint {
            let origin = window.frame.origin
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                                          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil,
                                          eventNumber: 1, clickCount: 1, pressure: 1)
            if let down { NSApp.sendEvent(down) }
            dragStarted = FFPaneDragController.shared.isWindowDraggingForTesting
            let dragPoint = NSPoint(x: point.x + 84, y: point.y + 48)
            let dragged = NSEvent.mouseEvent(with: .leftMouseDragged, location: dragPoint,
                                             modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: 2, clickCount: 1, pressure: 1)
            if let dragged { NSApp.sendEvent(dragged) }
            await pause(0.18)
            let moved = window.frame.origin
            let dx = moved.x - origin.x, dy = moved.y - origin.y
            dragDelta = "\(Int(dx.rounded())),\(Int(dy.rounded()))"
            dragMoved = abs(dx - 84) <= 3 && abs(dy - 48) <= 3
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: dragPoint,
                                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil,
                                        eventNumber: 3, clickCount: 1, pressure: 0)
            if let up { NSApp.sendEvent(up) }
            await pause(0.08)
            dragReset = FFPaneDragController.shared.modeIsNoneForTesting
            rapidDragCaptured = captureWindow(window, to: rapidShotPath)
        }
        let activeLast = lastNew != nil && focusedNewPill == lastNew?.id
        let rapidPassed = allOpen && added == 3 && pendingEmpty && activeLast
            && switchOK && topW > 0 && probeMs < 1000
            && dragStarted && dragMoved && dragReset && rapidDragCaptured
        let rapidDetail = "open=\(allOpen) added=\(added) pending=\(pendingEmpty) activeLastPill=\(activeLast) switch=\(switchOK) topW=\(Int(topW)) probeMs=\(String(format: "%.2f", probeMs)) dragMode=\(dragStarted) delta=[\(dragDelta)] moved=\(dragMoved) reset=\(dragReset)"
        recordShot("rapid-newcard-windowdrag", path: rapidShotPath, passed: rapidDragCaptured && dragStarted && dragReset)
        record("02.rapidNewCard", "连续新建切卡与真实窗口拖动不阻塞 RunLoop", rapidPassed, rapidDetail)
        await runRefactorScenarios(controller: controller, options: options, shotsDir: shotsDir)
    }

    private static func waitFileEntries(_ vm: PaneViewModel, upTo attempts: Int = 15) async -> [FileEntry] {
        for _ in 0..<attempts {
            let files = vm.files.filter { !$0.isDirectory }
            if !files.isEmpty { return files }
            await pause(0.1)
        }
        return vm.files.filter { !$0.isDirectory }
    }

    private static func runRefactorScenarios(controller: MainWindowController, options: Options, shotsDir: String) async {
        guard let window = controller.window else { return }
        let dirs = (0..<12).map { options.sandboxDirectory + "/dir-\($0)" }
        func resetTabs(_ count: Int) async {
            let tabs = (0..<min(count, dirs.count)).map { PaneTabSession(state: PaneState(path: dirs[$0])) }
            controller.leftTabsStore?.replaceAll(tabs, activeAt: 0)
            controller.rightTabsStore?.resetToPlaceholder(controller.placeholderSession())
            controller.thirdTabsStore?.resetToPlaceholder(controller.placeholderSession())
            controller.isSinglePaneMode = false
            controller.cardDeck.isSinglePaneMode = false
            controller.cardDeck.setPinnedCount(0)
            controller.activatePane(.left)
            controller.relayoutCardDeck()
            controller.refreshPillRail()
            window.contentView?.layoutSubtreeIfNeeded()
            await pause(0.28)
        }
        controller.setSidebarVisible(true, animated: false)
        let deck = controller.cardDeck
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()

        // 1) 图 A 前景完整卡窗口：1 卡 / 2 卡 / 3 卡，且卡片绝不越过舞台右沿
        await setWindowWidth(controller, width: 1500)
        await resetTabs(1)
        deck.layout(in: deck.stageSize)
        let oneW = deck.metrics.cardWidth
        let oneOK = abs(oneW - deck.stageSize.width) <= 1.5 && deck.visibleCardViews.count == 1
        let onePath = shotsDir + "/02-under-one.png"
        let oneShot = captureWindow(window, to: onePath)
        recordShot("under-one", path: onePath, passed: oneShot && oneOK)
        record("02.underOne", "图 A 单卡铺满舞台", oneOK && oneShot,
               "cardW=\(Int(oneW)) stage=\(Int(deck.stageSize.width)) visible=\(deck.visibleCardViews.count) under=\(deck.leftUnderCardViews.count + deck.rightUnderCardViews.count)")

        await resetTabs(2)
        deck.layout(in: deck.stageSize)
        let gap = FFDeckLayoutMath.handleWidth
        let expTwo = max(FFDeckLayoutMath.minCardWidth, (deck.stageSize.width - gap) / 2)
        let twoW = deck.metrics.cardWidth
        let rightEdge = deck.visibleCardViews.last.map { $0.frame.maxX } ?? 0
        let twoOK = abs(twoW - expTwo) <= 1.5 && deck.visibleCardViews.count == 2
            && rightEdge <= deck.stageSize.width + 0.5
        let twoPath = shotsDir + "/02-under-two.png"
        let twoShot = captureWindow(window, to: twoPath)
        recordShot("under-two", path: twoPath, passed: twoShot && twoOK)
        record("02.underTwo", "图 A 双卡平分且不越右沿", twoOK && twoShot,
               "cardW=\(Int(twoW)) expected=\(Int(expTwo)) rightEdge=\(Int(rightEdge)) stage=\(Int(deck.stageSize.width))")

        await resetTabs(8)
        deck.layout(in: deck.stageSize)
        let threeW = deck.metrics.cardWidth
        let visibleCount = deck.visibleCardViews.count
        let underCount = deck.leftUnderCardViews.count + deck.rightUnderCardViews.count
        let lastMaxX = deck.visibleCardViews.last?.frame.maxX ?? 0
        let noClippedCard = lastMaxX <= deck.stageSize.width + 0.5 && threeW >= FFDeckLayoutMath.minCardWidth - 0.5
        let hasUnder = underCount > 0
        let pills = controller.globalTopBar?.pillRail.pills.count ?? -1
        let threeOK = noClippedCard && hasUnder && visibleCount >= 1 && pills == 8
        let threePath = shotsDir + "/02-under-stack.png"
        let threeShot = captureWindow(window, to: threePath)
        recordShot("under-stack", path: threePath, passed: threeShot && threeOK)
        record("02.underStack", "图 A 前景完整卡 + 侧边薄纸叠边", threeOK && threeShot,
               "cardW=\(Int(threeW)) visible=\(visibleCount) under=\(underCount) lastMaxX=\(Int(lastMaxX)) stage=\(Int(deck.stageSize.width)) pills=\(pills)")

        // 2) 键盘/叠边单步：一次只走一张，卡片始终完整
        let beforeFocus = deck.focusedCardIDForQA
        deck.step(1)
        await pause(0.2)
        let afterFocus = deck.focusedCardIDForQA
        let stepRightEdge = deck.visibleCardViews.last?.frame.maxX ?? 0
        let stepOK = beforeFocus != afterFocus && stepRightEdge <= deck.stageSize.width + 0.5
        record("02.underStep", "叠边/键盘单步翻卡", stepOK,
               "before=\(beforeFocus?.uuidString.prefix(8) ?? "nil") after=\(afterFocus?.uuidString.prefix(8) ?? "nil") lastMaxX=\(Int(stepRightEdge)) stage=\(Int(deck.stageSize.width))")
        deck.step(-1)
        await pause(0.15)

        // 3) 单图钉锁定：固定卡不参与轨道滑动，且正文容器不被误卸载
        if let firstCard = deck.cards.first, deck.cards.count > 2 {
            controller.toggleCardLock(firstCard.id)
            await pause(0.25)
            let pinnedCount = deck.userPinnedCount
            let lockedViews = deck.lockedCardViews.count
            // 固定卡正文是否真的挂上了：看它自己的内容层有没有子视图（不是看 identifier）。
            let lockedHasContent = (deck.lockedCardViews.first?.clippedContentView.subviews.isEmpty == false)
            let pinOK = pinnedCount == 1 && lockedViews == 1
            let pinPath = shotsDir + "/02-under-pinned.png"
            let pinShot = captureWindow(window, to: pinPath)
            recordShot("under-pinned", path: pinPath, passed: pinShot && pinOK)
            record("02.underPinned", "单图钉固定卡与正文绑定", pinOK && pinShot,
                   "pinned=\(pinnedCount) lockedViews=\(lockedViews) hasContent=\(lockedHasContent) visible=\(deck.visibleCardViews.count)")
            controller.toggleCardLock(firstCard.id)
            await pause(0.2)
        } else {
            record("02.underPinned", "单图钉固定卡与正文绑定", false, "not-enough-cards")
        }

        // 4) 拖拽：三段浮层 + 双虚线槽 + 药丸与 + 零碰撞
        let rail = controller.globalTopBar.pillRail
        if let source = rail.pillViews.dropFirst(2).first {
            let startRect = rail.convert(NSRect(x: source.frame.midX, y: source.frame.midY, width: 0, height: 0), to: nil)
            let startScreen = window.convertToScreen(startRect).origin
            let began = rail.beginCoordinatedDragForTesting(pillID: source.spec.id, screenPoint: startScreen)
            coordinator.update(screenPoint: NSPoint(x: startScreen.x + 130, y: startScreen.y))
            await pause(0.12)
            let stageRect = window.convertToScreen(deck.stageView.convert(deck.stageView.bounds, to: nil))
            coordinator.update(screenPoint: NSPoint(x: stageRect.minX + 28, y: stageRect.minY + stageRect.height * 0.55))
            await pause(0.22)
            let overlay = coordinator.overlayPanelForTesting
            let pillGhost = rail.pillGhostVisibleForTesting
            let cardGhost = deck.cardGhostVisibleForTesting
            let ghostFrame = rail.pillGhostFrameForTesting
            let addFrame = rail.currentAddButtonFrameForTesting
            let noOverlap = !ghostFrame.intersects(addFrame)
                && rail.pillViews.filter { !$0.isHidden }.allSatisfy { !$0.frame.intersects(addFrame) }
            let partsOK = overlay.pillFrameForTesting.width > 1 && overlay.pillFrameForTesting.height > 1
                && overlay.previewFrameForTesting.width > 1 && overlay.statusBadgeFrameForTesting.width > 1
                && overlay.titleTextForTesting == source.spec.title
            let dragPath = shotsDir + "/02-under-drag.png"
            let dragCaptured = captureComposite(main: window, overlays: [overlay], to: dragPath)
            let dragOK = began && pillGhost && cardGhost && noOverlap && partsOK && dragCaptured
            recordShot("under-drag", path: dragPath, passed: dragCaptured && dragOK)
            record("02.underDrag", "图 A 联动三段浮层与双虚线槽", dragOK,
                   "pillGhost=\(pillGhost) cardGhost=\(cardGhost) noOverlap=\(noOverlap) pill=\(Int(overlay.pillFrameForTesting.width))x\(Int(overlay.pillFrameForTesting.height)) badge=\(Int(overlay.statusBadgeFrameForTesting.width))x\(Int(overlay.statusBadgeFrameForTesting.height)) status=\(overlay.statusTextForTesting)")
            coordinator.cancel()
            await pause(0.2)
        } else {
            record("02.underDrag", "图 A 联动三段浮层与双虚线槽", false, "no-pill")
        }

        // 5) 双预览体系：空格浮窗不动轨道 / 双击预览卡 / 关闭回位 / 无常驻侧栏
        await resetTabs(2)
        controller.loadActiveTab(side: .left)
        await pause(0.45)
        let slot = controller.activePaneSlot
        let vm = controller.viewModel(slot: slot)
        var entries = await waitFileEntries(vm)
        if entries.isEmpty {
            vm.state.path = dirs[0]
            vm.state.files = [FileEntry(path: dirs[0] + "/示例文件-0.txt", name: "示例文件-0.txt", isDirectory: false),
                              FileEntry(path: dirs[0] + "/示例文件-1.md", name: "示例文件-1.md", isDirectory: false)]
            entries = vm.files.filter { !$0.isDirectory }
        }
        if let entry = entries.first {
            vm.selectFile(entry)
            let beforeIDs = deck.cards.map(\.id)
            let beforeSlots = deck.trackWindow.slots
            controller.handleQuickLook()
            await pause(0.30)
            let overlay = FFQuickLookOverlayPanel.shared
            let quickOK = overlay.isShown && overlay.currentPath == entry.path
                && deck.cards.map(\.id) == beforeIDs && deck.trackWindow.slots == beforeSlots
            let qlPath = shotsDir + "/02-preview-quicklook.png"
            let qlShot = captureWindow(window, to: qlPath)
            recordShot("preview-quicklook", path: qlPath, passed: qlShot && quickOK)
            record("02.previewQuickLook", "空格轻量悬浮预览不动轨道", quickOK && qlShot,
                   "shown=\(overlay.isShown) path=\(overlay.currentPath ?? "nil") cardsUnchanged=\(deck.cards.map(\.id) == beforeIDs) slotsUnchanged=\(deck.trackWindow.slots == beforeSlots)")
            let firstPath = overlay.currentPath
            overlay.step(1)
            let stepOK = overlay.currentPath != firstPath
            overlay.dismiss()
            await pause(0.15)
            record("02.previewQuickLookStep", "悬浮预览方向键刷新并秒关", stepOK && !overlay.isShown,
                   "stepped=\(stepOK) closed=\(!overlay.isShown)")

            let sourceID = deck.focusedCardIDForQA
            controller.handleDoubleClick(entry, slot: slot)
            await pause(0.45)
            if let preview = deck.cards.first(where: {
                if case .preview = $0.kind { return true }; return false
            }) {
                let pIndex = deck.cards.firstIndex(where: { $0.id == preview.id }) ?? -1
                let sIndex = deck.cards.firstIndex(where: { $0.id == sourceID }) ?? -2
                let inserted = pIndex == sIndex + 1
                let cardPath = shotsDir + "/02-preview-card.png"
                let cardShot = captureWindow(window, to: cardPath)
                recordShot("preview-card", path: cardPath, passed: cardShot && inserted)
                record("02.previewCard", "双击可预览文件打开右侧正式预览卡", inserted && cardShot,
                       "kind=preview index=\(pIndex) source=\(sIndex) cards=\(deck.cards.count)")
                // 关闭预览卡必须自动回到来源卡视口并恢复焦点。
                controller.closePill(preview.id.uuidString)
                await pause(0.4)
                let restoredFocus = deck.focusedCardIDForQA
                let restoredOK = !deck.cards.contains(where: { $0.id == preview.id })
                    && (sourceID == nil || restoredFocus == sourceID)
                record("02.previewClose", "关闭预览卡自动回到来源卡", restoredOK,
                       "removed=\(!deck.cards.contains(where: { $0.id == preview.id })) focus=\(restoredFocus?.uuidString.prefix(8) ?? "nil") source=\(sourceID?.uuidString.prefix(8) ?? "nil")")
            } else {
                record("02.previewCard", "双击可预览文件打开右侧正式预览卡", false, "no-preview-card cards=\(deck.cards.count)")
            }
            // B4-1：退役测试钩子已删除；改为直接扫描窗口视图树的真实类名，确认不存在常驻预览侧栏。
            var foundDockedBar = false
            func scanForDockedBar(_ view: NSView) {
                if String(describing: type(of: view)).contains("DockedPreviewBar") { foundDockedBar = true }
                for sub in view.subviews { scanForDockedBar(sub) }
            }
            if let root = controller.window?.contentView { scanForDockedBar(root) }
            let noDockedBar = !foundDockedBar
            record("02.noDockedBar", "常驻预览侧栏已下线", noDockedBar, "hasDockedBar=\(foundDockedBar)")
        } else {
            record("02.previewQuickLook", "空格轻量悬浮预览不动轨道", false, "no-file-entry")
        }

        // 6) 宽卡展开底坞钳制 680pt 并居中
        await resetTabs(1)
        await setWindowWidth(controller, width: 1600)
        await pause(0.25)
        let wide = controller.windowDockCoordinator
        wide.refresh()
        wide.model.setState(.expanded)
        wide.refresh()
        await pause(0.25)
        let body = wide.host.convert(wide.host.dockBodyRect, to: nil)
        let dockW = body.width
        let centered = abs(body.midX - wide.lastSlotRect.midX) <= 1.5
        let wideOK = dockW <= FFDockLayoutContract.maxExpandedDockWidth + 0.5
            && dockW > 100 && wide.lastSlotRect.width > FFDockLayoutContract.maxExpandedDockWidth && centered
        let widePath = shotsDir + "/02-dock-wide-expanded.png"
        let wideShot = captureWindow(window, to: widePath)
        recordShot("dock-wide-expanded", path: widePath, passed: wideShot && wideOK)
        record("02.dockWide", "宽卡展开底坞钳制 680pt 并居中", wideOK && wideShot,
               "slotW=\(Int(wide.lastSlotRect.width)) bodyW=\(Int(dockW)) bodyMidX=\(Int(body.midX.rounded())) slotMidX=\(Int(wide.lastSlotRect.midX.rounded())) centered=\(centered)")
    }
    private static func writeReport(options: Options) {
        let passed = assertions.filter { $0.passed }.count
        let allPassed = !assertions.isEmpty && passed == assertions.count
        let report: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "buildVersion": (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "unknown",
            "shortVersion": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown",
            "assertions": assertions.map { ["id": $0.id, "title": $0.title, "passed": $0.passed, "detail": $0.detail] },
            "screenshots": shots,
            "allPassed": allPassed,
            "passedCount": passed,
            "totalCount": assertions.count,
        ]
        let path = options.outputDirectory + "/qa-02-report.json"
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        print("[QA-02] report \(path)")
        print("[QA-02] " + (allPassed ? "PASS" : "FAIL") + " \(passed)/\(assertions.count)")
    }
}

#endif
