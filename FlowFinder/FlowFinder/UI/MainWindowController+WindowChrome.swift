import AppKit
import Defaults

// MARK: - 域1：窗口 chrome + 布局（L1-A 第三批，自 MainWindowController.swift 搬入，§5.16 批次表）
// 段：B6 全屏进出(28) / UI Setup(758) / keyViewLoop(74) / 侧栏显隐(194) / 单双窗口模式(260)
extension MainWindowController {
    // MARK: B6 #3 全屏进出（侧栏宽度固定 + 顶部重排 + 退出恢复宽度）

    /// 进入全屏：侧栏宽度由 holdingPriority 锁定（260 > 240），增量全进操作区；
    /// 顶部三图标与名称区的对齐在 SidebarView.layout() 里按红绿灯反算，随重排自动生效。
    public func windowDidEnterFullScreen(_ notification: Notification) {
        guard sidebarView != nil else { return }
        sidebarView.needsLayout = true
        sidebarView.layoutSubtreeIfNeeded()
        updateGlobalTopBarLayout()
    }

    /// 退出全屏：窗口回到原 frame。保险起见把侧栏位置钉回记忆宽度，
    /// 防止某些系统版本 divider 漂移把侧栏带歪；动画期间不写 sidebar_width。
    /// 侧栏处于隐藏态时不动作（divider 应保持 0）。
    public func windowDidExitFullScreen(_ notification: Notification) {
        guard let split = mainSplitView, sidebarView != nil else { return }
        if isSidebarVisible {
            let remembered = max(MainWindowController.sidebarMinWidth,
                                 MainWindowController.restoredSidebarWidth())
            isAdjustingPaneMode = true
            split.setPosition(remembered, ofDividerAt: 0)
            isAdjustingPaneMode = false
        }
        sidebarView.needsLayout = true
        sidebarView.layoutSubtreeIfNeeded()
        updateGlobalTopBarLayout()
    }

    // MARK: - Wave2 P0-1：keyViewLoop（Tab/⇧Tab 焦点流转）

    /// 构建窗口级 keyViewLoop：
    /// 左面板（搜索框 → 排序 → 分组 → 视图切换 → 当前视图的列表/网格）
    /// → 右面板（同序）→ 回绕到左面板首控件，首尾相接成环。
    /// Tab 沿 nextKeyView 正向流转，⇧Tab 沿 previousKeyView 反向流转；
    /// 列表/网格切换（updateViewMode）后需重建以切换链尾落点。
    /// 测试用：返回当前窗口的 keyViewLoop 组成（顺序与 Tab 一致）。
    func keyViewLoopForTesting() -> [NSView] {
        buildKeyViewLoops()
        var loop: [NSView] = []
        if isSidebarVisible {
            let sidebar = sidebarView
            loop.append(sidebar.sidebarFocusableView)
            loop.append(sidebar.toolPillFocusView)
            if let page = sidebar.toolPageForTesting {
                loop.append(contentsOf: page.focusableViewsForTesting())
            }
        }
        loop.append(contentsOf: keyViewChain(for: .left))
        loop.append(contentsOf: keyViewChain(for: .right))
        return loop
    }

    func buildKeyViewLoops() {
        var loop: [NSView] = []
        // 批次 1 B1-10：侧栏工具胶囊与工具页行排在面板之前
        if isSidebarVisible {
            let sidebar = sidebarView
            loop.append(sidebar.sidebarFocusableView)
            loop.append(sidebar.toolPillFocusView)
            if let page = sidebar.toolPageForTesting {
                loop.append(contentsOf: page.focusableViewsForTesting())
            }
        }
        loop.append(contentsOf: keyViewChain(for: .left))
        loop.append(contentsOf: keyViewChain(for: .right))
        guard loop.count > 1 else { return }
        for (index, view) in loop.enumerated() {
            // 成环：每个视图的 nextKeyView 指向下一个，尾节点指回首节点。
            // previousKeyView 由 AppKit 沿 nextKeyView 环自动推导（只读属性）。
            view.nextKeyView = loop[(index + 1) % loop.count]
        }
    }

    /// 网格默认用户首启焦点须落在当前可见视图（审查 Important 1）。
    /// setupUI 阶段 initialFirstResponder 固定挂在左列表；若「默认视图」设置为 grid，
    /// loadInitialDirectories 切到网格后 initialFirstResponder 仍指向隐藏的列表 tableView，
    /// 键盘焦点会落在不可见视图。keyViewChain 尾节点即当前视图模式对应的焦点落点，
    /// 视图模式初始应用/切换后调用本方法重挂初始焦点。
    func refreshInitialFirstResponder() {
        window?.initialFirstResponder = keyViewChain(for: .left).last
    }

    /// 单面板的 keyView 链：C1-v2 起工具栏只含 Row1 导航 4 按钮 + 当前视图模式的文件视图焦点落点
    private func keyViewChain(for side: PaneSide) -> [NSView] {
        let toolbar = side == .left ? leftPaneToolbar : rightPaneToolbar
        let list = side == .left ? leftFileListView : rightFileListView
        let grid = side == .left ? leftFileGridView : rightFileGridView
        let isGrid = (side == .left ? leftPaneViewModel : rightPaneViewModel).state.viewMode == .grid
        var chain = toolbar?.keyViewControls() ?? []
        // 按当前视图模式取列表/网格的焦点落点（分支取值避免可选类型提升后成员解析失败）
        let focusTarget: NSView?
        if isGrid {
            focusTarget = grid?.keyFocusTarget
        } else {
            focusTarget = list?.keyFocusTarget
        }
        if let focusTarget = focusTarget {
            chain.append(focusTarget)
        }
        return chain
    }

    // MARK: - 侧栏显隐（2026-10-19 #10）

    /// 侧栏显隐的窗口级入口：侧栏顶部按钮、⌥⌘S 菜单项、左上角浮层开关都走这里。
    /// R4-07：方法名刻意避开 AppKit 保留的 `toggleSidebar:`——NSWindow 自带同名方法，
    /// 在响应链里排在窗口控制器之前，其 validateMenuItem 结果为 false，菜单项会永久置灰。
    @objc func ffToggleSidebar(_ sender: Any?) {
        setSidebarVisible(!isSidebarVisible, animated: true)
    }

    @objc func handleSidebarToggleVisibility(_ notification: Notification) {
        // 多窗口：只响应本窗口侧边栏发出
        if let source = notification.object as? AnyObject,
           !(source === sidebarView), !(source === window) { return }
        ffToggleSidebar(notification.object)
    }

    /// P0：舞台左沿在两条互斥约束间切换。
    /// 侧栏可见 → 跟侧栏右沿 +10（卡片不压在侧栏上）；侧栏折叠 → 距容器 +12。
    func updateDeckLeadingConstraint() {
        guard let toSidebar = deckLeadingToSidebar,
              let toContainer = deckLeadingToContainer else { return }
        let useSidebar = isSidebarVisible
        if useSidebar {
            toContainer.isActive = false
            toSidebar.isActive = true
        } else {
            toSidebar.isActive = false
            toContainer.isActive = true
        }
    }

    /// 显隐侧栏。
    ///
    /// 收起 = 把主分栏分隔线推到 0（不是 removeFromSuperview）：侧栏上挂着工具面板等
    /// 一批跨视图约束，从层级里摘掉会让它们全部失效。动画结束后才 `isHidden = true`，
    /// 免得动画期间侧栏内容被压到 0 宽反复重排。
    func setSidebarVisible(_ visible: Bool, animated: Bool) {
        guard visible != isSidebarVisible,
              let split = mainSplitView else { return }
        let sidebar = sidebarView

        // 分隔线归零后 frame 宽度就取不到了，隐藏前先记下来
        if !visible, sidebar.frame.width >= MainWindowController.sidebarMinWidth {
            savedSidebarWidthWhileHidden = sidebar.frame.width
        }

        isSidebarVisible = visible
        updateDeckLeadingConstraint()
        Defaults[.sidebarHidden] = !visible
        // 顶栏侧栏键常驻；旧的浮动开关退役，避免与顶栏按钮重叠。
        sidebarRevealHost?.isHidden = true
        globalTopBar?.setSidebarVisible(visible)
        applySidebarHiddenToolbarInset()

        // 动画期间放开最小宽度：0 宽是「收起」的合法状态
        sidebarMinWidthOverride = 0
        (mainSplitView as? FFSplitView)?.leadingMinWidth = 0
        if visible { sidebar.isHidden = false }

        let target = visible
            ? max(MainWindowController.sidebarMinWidth,
                  savedSidebarWidthWhileHidden ?? sidebarWidthPreference ?? MainWindowController.restoredSidebarWidth())
            : 0
        if visible {
            sidebarWidthPreference = target
        }

        animateMainDivider(to: target, animated: animated) { [weak self] in
            guard let self else { return }
            if visible {
                self.sidebarMinWidthOverride = nil
                (self.mainSplitView as? FFSplitView)?.leadingMinWidth = MainWindowController.sidebarMinWidth
            } else {
                self.sidebarView.isHidden = true
                self.mainSplitView?.setPosition(0, ofDividerAt: 0)
                (self.mainSplitView as? FFSplitView)?.leadingMinWidth = 0
            }
            // 侧栏动画结束后 wrapperLeading 才变成最终值；必须再算一次标签条左缘，
            // 否则 offset 仍停留在动画前的 0，标签条会压在红绿灯上。
            self.updateTabStripFrames()
            FFLayoutDiagnostics.logTransition("侧栏\(visible ? "显示" : "隐藏")完成", self)
            FFLayoutDiagnostics.logNextRunLoop("侧栏\(visible ? "显示" : "隐藏")下一拍", self)
        }
    }

    /// 主分栏分隔线动画：60fps 定时器按 ease-in-out 插值，0.18s 收放。
    /// `isAdjustingPaneMode` 全程为真，禁止把动画中间的宽度写进 `sidebar_width`。
    private func animateMainDivider(to target: CGFloat, animated: Bool, completion: @escaping () -> Void) {
        guard let split = mainSplitView else { completion(); return }
        sidebarAnimationTimer?.invalidate()
        sidebarAnimationTimer = nil

        let start = split.arrangedSubviews.first?.frame.width ?? 0
        let duration = animated ? FFMotion.animationDuration(MainWindowController.sidebarAnimationDuration) : 0
        guard duration > 0, abs(target - start) > 0.5 else {
            isAdjustingPaneMode = true
            split.setPosition(target, ofDividerAt: 0)
            isAdjustingPaneMode = false
            completion()
            return
        }

        isAdjustingPaneMode = true
        let startTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self, let split = self.mainSplitView else { timer.invalidate(); return }
            let progress = min(1, (CACurrentMediaTime() - startTime) / duration)
            // easeInOutQuad：两端慢、中间快，和系统侧栏动画的手感一致
            let eased = progress < 0.5
                ? 2 * progress * progress
                : 1 - pow(-2 * progress + 2, 2) / 2
            split.setPosition(start + (target - start) * CGFloat(eased), ofDividerAt: 0)
            if progress >= 1 {
                timer.invalidate()
                self.sidebarAnimationTimer = nil
                split.setPosition(target, ofDividerAt: 0)
                self.isAdjustingPaneMode = false
                completion()
            }
        }
        sidebarAnimationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// 标签条按分栏实际位置逐帧对齐。
    ///
    /// 标签条是浮在窗口顶的**窗口级**视图，而分栏（NSSplitView）在下面，
    /// Auto Layout 无法表达「贴着某个 arranged subview 的边缘但浮在它上方」，
    /// 因此这里手动算 frame。
    ///
    /// 2026-10-20 #3：标签条与工具栏**共用同一个避让量**
    /// （`FFInteractionPolicy.titleContentInset`）——侧栏可见时从卡片左缘起，
    /// 侧栏隐藏时从 x=106 起（红绿灯 70 + 浮动开关 96 + 10）。
    /// 以前只有工具栏有避让、标签条没有，隐藏侧栏后第一个标签被红绿灯压住。
    /// 窗口尺寸变化 → 重新对齐标签条
    @objc func handleWindowLayout() {
        applySidebarAutoCollapseIfNeeded()
        enforceWindowResizeLayout()
        updateTabStripFrames()
        alignTrafficLightsToTopBar()
        applyDockNarrowMode()
        // v0.8.1 Task 1.2：窗口尺寸变化后重排卡片栈（舞台隐藏时也保持几何最新）。
        relayoutCardDeck()
        // 窗口尺寸变了，超椭圆遮罩要跟着重算（否则圆角会被拉伸）
        if let window { FFWindowShape.update(on: window) }
    }


    /// v0.8.1 Task 3.1：主窗 < 680pt 自动折叠侧栏，回到 >= 680pt 恢复。
    ///
    /// 只在「跨过阈值」那一次动作：用户手动收起侧栏后不会再被自动展开，
    /// 手动展开后在窄窗里也不会被立刻收回去——否则会和用户抢控制权。
    func applySidebarAutoCollapseIfNeeded() {
        guard let window else { return }
        let width = window.frame.width
        let threshold = FFDeckLayoutMath.sidebarAutoCollapseWidth
        let shouldCollapse = width < threshold
        guard shouldCollapse != hasAppliedSidebarAutoCollapse else { return }
        hasAppliedSidebarAutoCollapse = shouldCollapse
        if shouldCollapse {
            guard isSidebarVisible else { return }
            sidebarWidthBeforeAutoCollapse = sidebarView.frame.width > 1
                ? sidebarView.frame.width
                : sidebarWidthPreference
            // T03（2026-11-26）：自动折叠必须**同步**生效。
            // animated: true 时 sidebarView.isHidden 要等动画完成回调才置位，
            // 那一段中间态里舞台仍按「侧栏占 192pt」之外的宽度布局，
            // 窄窗首帧就把卡片排到窗外。这里改成不带动画，几何立即一致。
            setSidebarVisible(false, animated: false)
        } else {
            // 只有「之前是自动折叠掉的」才自动恢复；用户自己收起的不动。
            guard sidebarWidthBeforeAutoCollapse != nil else { return }
            if let saved = sidebarWidthBeforeAutoCollapse {
                sidebarWidthPreference = max(MainWindowController.sidebarMinWidth, saved)
            }
            sidebarWidthBeforeAutoCollapse = nil
            setSidebarVisible(true, animated: true)
        }
    }
    /// 进出全屏时增减遮罩（全屏带遮罩会露黑边）
    @objc func handleWindowShapeChange() {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window else { return }
            FFWindowShape.update(on: window)
        }
    }

    /// 刷新全局顶栏：面板矩形、标签组可见性、卡片同色背板、发光轮廓。
    ///
    /// 标签组挂在窗口级顶栏里，不在分栏层级内；跨 NSSplitView 的 Auto Layout
    /// 不可靠（实测 width 恒为 0），因此按 wrapper 的实际 frame 手动换算。
    func updateTabStripFrames() {
        guard let bar = globalTopBar else { return }
        let barHeight = bar.bounds.height > 1 ? bar.bounds.height : FFTopBarMetrics.height

        func paneRect(_ wrapper: NSView?) -> NSRect? {
            guard let wrapper, let superview = wrapper.superview,
                  wrapper.frame.width > 1 else { return nil }
            let rect = bar.convert(wrapper.frame, from: superview)
            return NSRect(x: rect.minX, y: 0, width: rect.width, height: barHeight)
        }

        bar.update(paneFrames: (paneRect(leftPaneWrapper), paneRect(rightPaneWrapper)),
                   isSinglePane: isSinglePaneMode,
                   activePane: activePane,
                   sidebarVisible: isSidebarVisible)
        // v0.8.1 Task 1.1：药丸轨道是中部导航的唯一真源，任何顶栏重排都同步一次。
        // 单双栏切换走 applyPaneMode → updateGlobalTopBarLayout → 这里，因此
        // 只在这一处刷新即可覆盖所有入口，避免各处漏调导致药丸与面板不同步。
        refreshPillRail()
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()

        // 背板颜色 = 面板卡片背景色（两者必须一致，否则接缝处会露出色差）
        let cardColor = operationAreaBackgroundColor()
        leftTabStrip?.setBackdropColor(cardColor)
        rightTabStrip?.setBackdropColor(cardColor)

        // 发光沿「面板 + 活动标签」合并轮廓
        syncGlowTabRects()
    }

    /// 把活动标签的矩形喂给两侧发光视图。
    ///
    /// 标签在标签条坐标系里，发光在包裹视图坐标系里（发光铺满 wrapper）。
    /// 两级坐标系都是左下原点，直接 convert 即可。
    func syncGlowTabRects() {
        for (strip, glow, wrapper) in [(leftTabStrip, leftActiveBorder, leftPaneWrapper),
                                       (rightTabStrip, rightActiveBorder, rightPaneWrapper)] {
            guard let glow, let wrapper else { continue }
            guard let strip, !strip.isHidden, let tabInStrip = strip.activeTabFrame else {
                glow.tabRect = nil
                continue
            }
            let inWrapper = wrapper.convert(tabInStrip, from: strip)
            glow.tabRect = glow.convert(inWrapper, from: wrapper)
        }
    }

    /// 侧栏收起后，最左那一栏顶到窗口最左边，工具栏要让开红绿灯与「显示侧栏」开关。
    /// 双栏时最左恒为左栏；单栏时要看当前留在哪一侧。
    private func applySidebarHiddenToolbarInset() {
        // 2026-10-21 C2：顶栏独立占 44pt，红绿灯/侧栏开关不再压住面板工具栏；
        // 两侧工具栏始终保留 8pt 缩进（修复隐藏侧栏后面包屑/搜索被推到 112）。
        leftPaneToolbar?.leadingInset = 8
        rightPaneToolbar?.leadingInset = 8
        updateTabStripFrames()
    }

    // MARK: - 单/双窗口模式（2026-10-18 #3）

    @objc func handlePaneModeToggle(_ notification: Notification) {
        // 多窗口：只响应本窗口侧边栏/窗口发出
        if let source = notification.object as? AnyObject,
           !(source === sidebarView), !(source === window) { return }
        togglePaneMode()
    }

    /// 顶栏单双栏键入口。
    func togglePaneMode() {
        isSinglePaneMode.toggle()
        Defaults[.singlePaneMode] = isSinglePaneMode
        // 2026-10-20 #2：0.36s 弹性过渡（窗口宽度同曲线、contentView 叠淡入淡出）
        let single = isSinglePaneMode
        isAnimatingPaneMode = true
        FFPaneModeAnimator.animate(toSingle: single, window: window) { [weak self] in
            guard let self else { return }
            // 2026-10-27 B0：双 → 单收起后合并标签（隐藏侧并入可见侧、MRU、不关标签）。
            // 注意 `FFPaneModeAnimator.animate` 会**同步**执行本闭包（结构变更先落地，
            // 动画只负责淡入淡出观感），所以合并在调用 togglePaneMode 的当次调用里就完成。
            if single {
                self.mergePanesForCollapse()
            }
            self.applyPaneMode()
        }
        isAnimatingPaneMode = false
    }

    /// 顶栏主题键入口。
    func toggleThemeFromTopBar() {
        let newMode = ThemeManager.shared.currentMode.toggled
        ThemeManager.shared.applyMode(newMode)
        globalTopBar?.setThemeIcon(for: newMode)
    }

    func updateDividerWidthBadge(text: String?, rect: NSRect?, in split: FFSplitView?) {
        guard let badge = dividerWidthBadge, let container = mainContainerView else { return }
        guard let text, let rect, let split, split.window != nil else {
            badge.isHidden = true
            return
        }
        badge.stringValue = text
        let content = badge.intrinsicContentSize
        let size = NSSize(width: max(52, content.width + 16), height: 22)
        let converted = container.convert(rect, from: split)
        let x = min(max(converted.midX - size.width / 2, 4),
                    max(4, container.bounds.width - size.width - 4))
        let y = min(max(converted.minY, 4),
                    max(4, container.bounds.height - size.height - 4))
        badge.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        container.addSubview(badge, positioned: .above, relativeTo: nil)
        badge.isHidden = false
    }

    /// 供布局测试/窗口事件调用的统一入口。
    func updateGlobalTopBarLayout() {
        updateTabStripFrames()
        globalTopBar?.needsLayout = true
        globalTopBar?.layoutSubtreeIfNeeded()
        alignTrafficLightsToTopBar()
    }

    /// 把系统红绿灯的垂直中心移到顶栏共用中线（水平位置保持系统默认）。
    func alignTrafficLightsToTopBar() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let content = window.contentView else { return }
        let contentTopInWindow = content.convert(
            NSPoint(x: 0, y: content.bounds.height), to: nil).y
        let targetCenterY = contentTopInWindow - FFTopBarMetrics.centerline
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type),
                  let superview = button.superview else { continue }
            var frame = button.frame
            let targetCenter = superview.convert(
                NSPoint(x: frame.midX, y: targetCenterY), from: nil)
            let newY = targetCenter.y - frame.height / 2
            guard abs(frame.origin.y - newY) > 0.5 else { continue }
            frame.origin.y = newY
            button.frame = frame
        }
    }

    /// 显示前完成侧栏/分栏初始定位（主窗口与拖出的新窗口共用）。
    func applyInitialSplitPositions() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let preferredSidebar = max(MainWindowController.sidebarMinWidth,
                                   MainWindowController.restoredSidebarWidth())
        sidebarWidthPreference = preferredSidebar
        let sidebarWidth = Defaults[.sidebarHidden]
            ? 0
            : preferredSidebar
        mainSplitView?.setPosition(sidebarWidth, ofDividerAt: 0)
        if let split = paneSplitView, split.bounds.width > 1, !isSinglePaneMode {
            split.adjustSubviews()
            split.layoutSubtreeIfNeeded()
            let saved = MainWindowController.restoredPaneLeftWidth()
            let target = saved > 0 ? saved : split.bounds.width / 2
            let minWidth = FFPaneWidthMath.effectiveMin(total: split.bounds.width)
            let maxPos = max(minWidth, split.bounds.width - minWidth)
            split.setPosition(min(max(target, minWidth), maxPos), ofDividerAt: 0)
            split.adjustSubviews()
            split.layoutSubtreeIfNeeded()
            updatePaneWidthRatioFromSplit()
        }
        if Defaults[.sidebarHidden] {
            setSidebarVisible(false, animated: false)
        }
        updateGlobalTopBarLayout()
    }

    /// 拖标签生成的新窗口在显示前调用。
    func prepareForInitialDisplay() {
        applyInitialSplitPositions()
        // R1/T1：卡片流是默认主舞台。首帧布局完成后必须立刻算一次卡片并把接管应用上，
        // 否则冷启动第一眼仍是旧双栏，要等下一次 resize 才切过来。
        guard cardDeck.stageView.superview != nil else { return }
        cardDeck.stageView.superview?.layoutSubtreeIfNeeded()
        syncDeckCards()
        applyDeckTakeover()
    }

    /// 应用单/双窗口布局：
    /// - 单窗：收起非活动面板（只留活动面板占满操作区），窗口同步收窄被收起那一侧的宽度；
    ///   最小宽度 760（侧栏 180 + 操作区 400 + 两侧留白）
    /// - 双窗：两栏可见，窗口还原到进入单窗前的宽度（不低于 1060，W-07），分隔线回中线
    /// 侧栏切换按钮图标同步更新。
    func applyPaneMode() {
        let single = isSinglePaneMode
        let showLeft = !single || activePane == .left
        let showRight = !single || activePane == .right

        // review I2：单栏时被隐藏的一侧不再可见 → 停止其智能文件夹查询。
        if single {
            viewModel(for: showLeft ? .right : .left).suspendSmartFolderQuery()
        }

        if single {
            // 只有「双 → 单」这次切换才动窗口宽度；单窗内切换活动面板不再重复缩放
            let enteringSingle = (appliedSinglePaneMode != true)
            let hidingWrapper = showLeft ? rightPaneWrapper : leftPaneWrapper
            var hiddenWidth: CGFloat = 0
            if enteringSingle {
                hiddenWidth = max(0, hidingWrapper?.frame.width ?? 0)
                if hiddenWidth < 1 {
                    // 启动即单窗 / 尚未完成布局：按操作区中线估一栏宽度
                    hiddenWidth = max(0, (paneSplitView?.bounds.width ?? 0) / 2)
                }
                if hiddenWidth > 1 { widthBeforeSinglePane = window?.frame.width }
            }

            setPaneVisible(showLeft, wrapper: leftPaneWrapper)
            setPaneVisible(showRight, wrapper: rightPaneWrapper)
            window?.minSize = NSSize(width: FFDeckLayoutMath.minWindowWidth, height: 420)

            if hiddenWidth > 1, let window = window {
                var frame = window.frame
                // origin 为左下角，X 不变即保持左边缘、向右收窄
                frame.size.width = max(FFDeckLayoutMath.minWindowWidth, frame.width - hiddenWidth)
                resizeWindowKeepingSidebar(frame)
                appliedSinglePaneMode = true
            }
        } else {
            setPaneVisible(true, wrapper: leftPaneWrapper)
            setPaneVisible(true, wrapper: rightPaneWrapper)
            window?.minSize = NSSize(width: FFDeckLayoutMath.minWindowWidth, height: 420)
            if let window = window, let saved = widthBeforeSinglePane {
                let target = max(FFDeckLayoutMath.minWindowWidth, saved)
                if abs(window.frame.width - target) > 1 {
                    var frame = window.frame
                    frame.size.width = target
                    resizeWindowKeepingSidebar(frame)
                }
            }
            widthBeforeSinglePane = nil
            appliedSinglePaneMode = false
            if let split = paneSplitView, split.bounds.width > 0 {
                // 从单窗恢复时先强制布局，再把分隔线放回记忆中的左面板宽度。
                // 仅靠异步 setPosition 在「刚插回第二个 arranged subview」时会被
                // NSSplitView 的旧布局覆盖，表现是另一侧宽度恒为 0（看起来仍像单栏）。
                split.adjustSubviews()
                split.layoutSubtreeIfNeeded()
                let saved = MainWindowController.restoredPaneLeftWidth()
                let target = saved > 0 ? saved : split.bounds.width / 2
                let maxPos = max(FFDividerGlowMath.minPaneWidth,
                                 split.bounds.width - FFDividerGlowMath.minPaneWidth)
                split.setPosition(min(target, maxPos), ofDividerAt: 0)
                split.adjustSubviews()
                split.layoutSubtreeIfNeeded()
                updatePaneWidthRatioFromSplit()
                FFDebug.log("[PANEMODE] dual split=\(split.bounds) frames=\(split.arrangedSubviews.map { $0.frame })")
            }
        }
        if let screen = window?.screen ?? NSScreen.main, let window = window {
            let clamped = FFWindowGeometry.clamped(window.frame, visible: screen.visibleFrame)
            if clamped != window.frame {
                window.setFrame(clamped, display: true, animate: false)
            }
        }
        // review I2：恢复双栏后两侧重新可见，重启被暂停的智能文件夹查询（仅文件标签）。
        if !single {
            resumeSmartFolderQueryIfVisible(side: .left)
            resumeSmartFolderQueryIfVisible(side: .right)
        }
        globalTopBar?.setSinglePaneMode(single)
        leftFileListView?.setSinglePaneMode(single)
        rightFileListView?.setSinglePaneMode(single)
        // 单双栏切换后标签组/工具栏位置重算
        applySidebarHiddenToolbarInset()
        refreshAllTitleHeaders()
        updateDockVisibility()
        applyDockCompactMode()
        // 2026-10-20 #3：不再有「单栏单标签 → 拖面板退化成拖窗口」这层状态分支。
        // 拖面板只从标签起手，拖窗口只认区域白名单——行为不再随状态变化。
        updateActivePaneVisual()
        FFLayoutDiagnostics.logTransition("单双栏应用 single=\(single) active=\(activePane)", self)
        FFLayoutDiagnostics.logNextRunLoop("单双栏下一拍 single=\(single) active=\(activePane)", self)
    }

    /// 切模式时改窗口宽度：**保持侧栏宽度不变**，且不污染 `sidebar_width` 记忆。
    ///
    /// NSSplitView 在窗口变窄时会先挤压持有优先级低的一侧；即便侧栏已设为
    /// .defaultHigh，窗口宽度突变的瞬间仍可能先把侧栏压小，并被
    /// `splitViewDidResizeSubviews` 记进 `sidebar_width`（实测单窗切一次，
    /// 侧栏宽度就从 220 掉到 165）。这里改为：记下切换前的侧栏宽度 →
    /// 改窗口尺寸 → 下一拍把分隔线放回原宽度，全程不写记忆。
    func resizeWindowKeepingSidebar(_ frame: NSRect) {
        guard let window = window else { return }
        // 2026-10-27 B0：动画期间 `window.frame` 要到动画结束才更新（实测 animator 后
        // 立即读取仍是旧 frame），所以目标 frame 必须在交给 animator 之前就夹进可见屏幕，
        // 否则单→双恢复宽窗时会停在右缘出屏的位置。
        let clampedFrame = (window.screen ?? NSScreen.main).map {
            FFWindowGeometry.clamped(frame, visible: $0.visibleFrame)
        } ?? frame
        // 2026-10-20 #2：切换动画期间走 animator（同一条弹性曲线），否则瞬时跳变
        if isAnimatingPaneMode {
            isAdjustingPaneMode = true
            window.animator().setFrame(clampedFrame, display: true)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let saved = self.sidebarWidthPreference
                    ?? max(MainWindowController.sidebarMinWidth, self.sidebarView.frame.width)
                self.mainSplitView?.setPosition(saved, ofDividerAt: 0)
                self.isAdjustingPaneMode = false
            }
            return
        }
        let sidebarWidth = sidebarWidthPreference
            ?? max(MainWindowController.sidebarMinWidth, sidebarView.frame.width)
        isAdjustingPaneMode = true
        window.setFrame(clampedFrame, display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        mainSplitView?.setPosition(sidebarWidth, ofDividerAt: 0)
        isAdjustingPaneMode = false
    }


    // MARK: - NSWindowDelegate (窗口状态跟踪)

    /// 窗口成为 key window（可接收键盘+鼠标事件）时触发。
    /// 修复验证：此前日志显示 isKey=false，导致鼠标事件无法到达。
    public func windowDidBecomeKey(_ notification: Notification) {
        FFDebug.log("windowDidBecomeKey: window is now key window")
        // AppKit 可能在激活时重排标题栏按钮；下一拍再对齐一次。
        DispatchQueue.main.async { [weak self] in
            self?.alignTrafficLightsToTopBar()
        }
    }

    /// 返回自定义 UndoManager，确保 Edit 菜单的 撤销/重做 使用 ffUndoManager。
    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        ffUndoManager
    }

    public func windowDidResignKey(_ notification: Notification) {
        FFDebug.log("windowDidResignKey: window lost key status")
        // N04 Stage 5：失焦同样必须回滚进行中的卡片拖拽 —— 切到别的 App 再回来时
        // 那张卡会永远停在抬起态（zPosition 50 + 0.95 缩放 + Ghost 槽留在原地）。
        cardDeck.cancelDrag()
    }

    public func windowDidBecomeMain(_ notification: Notification) {
        FFDebug.log("windowDidBecomeMain: window is now main window")
    }

    public func windowDidResignMain(_ notification: Notification) {
        FFDebug.log("windowDidResignMain: window lost main status")
    }

    /// Wave2 P0-4（多窗口）：窗口关闭时通知 AppDelegate 移除强引用（仅新窗口在 extras 数组，
    /// 首窗口不在数组内移除为空操作），避免已关闭窗口的控制器残留
    public func windowWillClose(_ notification: Notification) {
        // 批次 1 B1-03：完整浏览会话——记录最后关闭窗口的活动面板
        if !MainWindowController.isRunningTests {
            Defaults[.lastActivePane] = activePane == .right ? "right" : "left"
        }
        // review I2：窗口关闭后不可见，停止仍在运行的智能文件夹 Spotlight 查询。
        leftPaneViewModel.suspendSmartFolderQuery()
        rightPaneViewModel.suspendSmartFolderQuery()
        (NSApp.delegate as? AppDelegate)?.unregisterWindowController(self)
        sidebarAnimationTimer?.invalidate()
        sidebarAnimationTimer = nil
        // D04：窗口关了就别再提交并入（去抖任务可能还在排队）。
        redockCommitWork?.cancel()
        redockCommitWork = nil
        // K02③：预览工具页是进程级单例，这里必须主动断链 —— 否则它的
        // onRequestSelectPath 仍强引用本控制器（闭包捕获），胶片条回调会打到
        // 已关闭的窗口上，currentFiles 也会把旧目录带进下一个窗口。
        FFPreviewToolPage.shared.releaseForWindowClose()
    }

    // MARK: - D04 拖回并入（独立单栏窗 → 主窗）

    /// 拆出来的独立窗被拖动：每次移动都重新判定是否落进别的窗口的吸附命中区。
    ///
    /// 为什么用 windowDidMove 而不是自己接鼠标：窗口拖动由系统标题栏/整窗拖动接管，
    /// 内容视图收不到 mouseDragged；只有窗口位移回调是可靠的观测点。
    ///
    /// 为什么还要去抖：拖动过程中每帧都会命中，只有在**停稳**之后才提交并入，
    /// 否则指针擦过主窗边缘就会把窗口吞掉。
    public func windowDidMove(_ notification: Notification) {
        guard isDetachedWindow, let window, window.isVisible, !window.isMiniaturized else { return }
        updateRedockCandidate()
    }

    /// 当前应并入的目标主窗（中心点落在内缩 20pt 命中区内，且不是自己）。
    func redockTargetWindow() -> MainWindowController? {
        guard let window else { return nil }
        let center = NSPoint(x: window.frame.midX, y: window.frame.midY)
        for candidate in AppCoordinator.shared.registeredWindows {
            guard candidate !== self else { continue }
            // 只并进主窗：两个拆出窗互相重叠时不该彼此吞并。
            guard !candidate.isDetachedWindow, let frame = candidate.window?.frame else { continue }
            if FFRedockHitTest.contains(center: center, frame: frame) { return candidate }
        }
        return nil
    }

    private func updateRedockCandidate() {
        guard let target = redockTargetWindow() else {
            hideRedockAffordance()
            cancelRedockCommit()
            return
        }
        showRedockAffordance(on: target)
        scheduleRedockCommit(into: target)
    }

    /// 在目标主窗叠加吸附边框（同一时刻只可能有一个目标）。
    private func showRedockAffordance(on target: MainWindowController) {
        guard let host = target.mainContainerView else { return }
        let view: FFRedockAffordanceView
        if let existing = target.redockAffordance {
            view = existing
        } else {
            view = FFRedockAffordanceView()
            view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(view, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: host.leadingAnchor,
                                               constant: FFRedockAffordanceView.Metrics.edgeInset),
                view.trailingAnchor.constraint(equalTo: host.trailingAnchor,
                                                constant: -FFRedockAffordanceView.Metrics.edgeInset),
                view.topAnchor.constraint(equalTo: host.topAnchor,
                                          constant: FFRedockAffordanceView.Metrics.edgeInset),
                view.bottomAnchor.constraint(equalTo: host.bottomAnchor,
                                             constant: -FFRedockAffordanceView.Metrics.edgeInset)
            ])
            target.redockAffordance = view
        }
        view.updateAccent(FFAccent.current, in: target.window?.effectiveAppearance)
        view.isHidden = false
    }

    private func hideRedockAffordance() {
        for candidate in AppCoordinator.shared.registeredWindows {
            candidate.redockAffordance?.isHidden = true
        }
    }

    /// 松手才提交：窗口拖动没有 mouseUp 可接，用「鼠标键是否仍按下」轮询代替。
    ///
    /// 为什么不能只靠去抖：0.45s 的固定延时会在拖动中途就把窗口并掉（用户手还按着），
    /// 也会让吸附边框一闪即逝看不到。改成每 0.1s 检查 `NSEvent.pressedMouseButtons`：
    /// 键还按着 → 继续显示边框并重新排队；键抬起且仍命中 → 立即并入。
    private func scheduleRedockCommit(into target: MainWindowController) {
        guard redockCommitWork == nil else { return }
        let work = DispatchWorkItem { [weak self, weak target] in
            guard let self, let target else { return }
            self.redockCommitWork = nil
            guard self.redockTargetWindow() === target else {
                self.hideRedockAffordance()
                return
            }
            if NSEvent.pressedMouseButtons != 0 {
                // 还按着：保持反馈，继续等松手。
                self.scheduleRedockCommit(into: target)
                return
            }
            self.commitRedock(into: target)
        }
        redockCommitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func cancelRedockCommit() {
        redockCommitWork?.cancel()
        redockCommitWork = nil
    }

    /// 测试钩子：不经过真实拖动，直接在目标主窗上叠加 / 收起吸附边框。
    func showRedockAffordanceForTesting(on target: MainWindowController) {
        showRedockAffordance(on: target)
    }

    /// 松手并入：把本窗的会话交给目标主窗，然后关掉自己。
    ///
    /// 顺序纪律：先把源面板换成占位（否则窗口关闭时 `windowWillClose` 会按
    /// 「最后可见窗口」写回路径，把占位页当成用户真实目录记住），再交给目标窗。
    private func commitRedock(into target: MainWindowController) {
        guard isDetachedWindow,
              let session = leftTabsStore?.tabs.first(where: { !$0.isPlaceholder }) else { return }
        hideRedockAffordance()
        cancelRedockCommit()
        leftTabsStore?.replaceAll([placeholderSession()])
        target.adoptDetachedSession(session)
        FFDebug.log("[REDOCK] 独立窗卡片并入 \(session.title) → 目标主窗")
        window?.close()
    }


}
