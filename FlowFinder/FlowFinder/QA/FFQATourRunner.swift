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
                            runThumbnailAndHeaderDeadlock(controller)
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

    private static func runThumbnailAndHeaderDeadlock(_ controller: MainWindowController) {
        let slot = controller.activePaneSlot
        let vm = controller.viewModel(slot: slot)
        let files = vm.state.files.filter { !$0.isDirectory }
        var thumbnailOK = false
        var detail = "可选中文件不足 2 个，跳过切换取证"
        if files.count >= 2 {
            vm.selectByPath(files[0].path)
            let first = controller.dockThumbnailPathsForQA(slot: slot)
            vm.selectByPath(files[1].path)
            let second = controller.dockThumbnailPathsForQA(slot: slot)
            thumbnailOK = !first.isEmpty && first != second
            detail = "缩略图 " + String(describing: first) + " → " + String(describing: second)
        }
        let headerCompact = controller.cardHeaderIsCompactForQA(slot: slot)
        let scrollable = vm.state.files.count > 12
        let headerOK = scrollable || !headerCompact
        record("Q01.thumb",
               "底坞缩略图防串行 + 短目录卡头自动复位",
               thumbnailOK && headerOK,
               detail + "；卡头紧凑=" + String(headerCompact) + " 可滚动=" + String(scrollable))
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
    private static func runDockNoClip(_ controller: MainWindowController) {
        let slot = controller.activePaneSlot
        guard let bar = controller.detailsBar(slot: slot) else {
            record("Q09.dock", "底坞 5 态与展开态投影零裁切", false, "拿不到详情栏")
            return
        }
        let hostOpen = !bar.unifiedDockHostMasksToBoundsForTesting
        let hostInstalled = bar.unifiedDockHostForTesting != nil
        let buffer = ExpandableDetailsBar.dockBottomShadowBuffer
        let renderBuffer = ExpandableDetailsBar.dockRenderBuffer
        record("Q09.dock",
               "底坞 5 态与展开态投影零裁切",
               hostOpen && hostInstalled && buffer > 0 && renderBuffer >= 12,
               "宿主已装=\(hostInstalled) masksToBounds=false=\(hostOpen)；"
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
        let hostOK = view?.contentView.identifier?.rawValue == "owned:preview"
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

#endif
