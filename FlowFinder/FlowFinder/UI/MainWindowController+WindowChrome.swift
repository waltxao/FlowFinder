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
        // P2-10：按当前参与渲染的槽位逐槽建链（含第 3/4 槽与非目录工具卡）。
        for slot in keyboardLoopSlots() {
            loop.append(contentsOf: keyViewChain(forSlot: slot))
        }
        return loop
    }

    /// P2-10：参与窗口 keyViewLoop 的槽位：左/右必含；第三槽在用或第四槽已创建时一并纳入。
    private func keyboardLoopSlots() -> [Int] {
        if isSinglePaneMode { return [slot(for: activePane)] }
        var slots = [0, 1]
        if deckPhysicalContainerCount >= 3,
           isThirdSlotEngaged || activePaneSlot == 2 || paneContainer(slot: 3) != nil {
            slots.append(2)
        }
        if paneContainer(slot: 3) != nil { slots.append(3) }
        return slots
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
        // P2-10：逐槽纳入（旧实现只拼 left/right，第三/四槽控件永远进不了 Tab 环）。
        for slot in keyboardLoopSlots() {
            loop.append(contentsOf: keyViewChain(forSlot: slot))
        }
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

    /// P2-10：槽位版 keyView 链。
    ///
    /// - 非目录工具卡（设置 / 插件中心 / 标签管理 / 查重 / 同步 / 预览 / 任务中心…）：
    ///   卡内已挂真实宿主时，焦点落点是该卡的 `keyViewFocusTarget`（SwiftUI 宿主或自带 AppKit 宿主），
    ///   不再错误地把背后隐藏的文件列表塞进 Tab 环；
    /// - 目录卡 / 普通文件槽位：工具栏导航按钮 + 当前视图模式的列表或网格焦点落点。
    private func keyViewChain(forSlot slot: Int) -> [NSView] {
        let activeTab = tabsStore(slot: slot)?.active
        if let tab = activeTab, !tab.content.isFiles,
           let card = cardDeck.cardView(for: tab.id),
           card.isSwiftUIContentMounted || card.isOwnedContentMounted {
            if let target = card.keyViewFocusTarget { return [target] }
            return []
        }
        var chain = paneToolbar(slot: slot)?.keyViewControls() ?? []
        let isGrid = viewModel(slot: slot).state.viewMode == .grid
        let focusTarget: NSView? = isGrid
            ? fileGridView(slot: slot)?.keyFocusTarget
            : fileListView(slot: slot)?.keyFocusTarget
        if let focusTarget = focusTarget { chain.append(focusTarget) }
        return chain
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
        applyWindowLayoutGeometry()
    }

    // MARK: - 02 终局 · 单源窗口几何（FFWindowLayoutEngine）

    /// 当前侧栏逻辑宽度：优先取已布局的真实分栏宽度（保证顶栏图标与侧栏右沿严格对齐），
    /// 尚未布局完成时退回拖动偏好与持久化默认值。
    var layoutSidebarWidth: CGFloat {
        guard isSidebarVisible else { return 0 }
        let measured = mainSplitView?.arrangedSubviews.first?.frame.width ?? sidebarView.frame.width
        if measured >= MainWindowController.sidebarMinWidth,
           measured <= MainWindowController.sidebarMaxWidth {
            return measured
        }
        if let pref = sidebarWidthPreference,
           pref >= MainWindowController.sidebarMinWidth,
           pref <= MainWindowController.sidebarMaxWidth {
            return pref
        }
        return MainWindowController.restoredSidebarWidth()
    }

    /// 全窗唯一几何输出：所有布局入口只读这里，禁止各自二次覆盖。
    func currentWindowLayoutOutput() -> FFWindowLayoutEngine.Output {
        let bounds = mainContainerView?.bounds ?? window?.contentView?.bounds ?? .zero
        return FFWindowLayoutEngine.compute(.init(
            windowContentBounds: bounds,
            sidebarVisible: isSidebarVisible,
            sidebarWidth: layoutSidebarWidth,
            topBarHeight: FFTopBarMetrics.height,
            dockVisible: windowDockCoordinator.isDockVisible,
            dockHeight: windowDockCoordinator.model.dockHeight))
    }

    /// 把引擎输出一次性落到 sidebarWidthConstraint / sidebarView / stageView 上。
    /// 热路径禁用隐式动画；不调用 layoutSubtreeIfNeeded / layoutIfNeeded。
    /// 卡片接管期间锁死旧分栏骨架可见性：AppKit `NSSplitView` 在折叠首个 arrangedSubview
    /// (`sidebarView.isHidden = true`) 时会自动把其余 arrangedSubview (`paneSplitView`) 取消隐藏，
    /// 导致退回包裹视图的未用面板从 `y = 0` 漏到顶栏 `< | > / ↑` 后方与卡片底部下方。
    func enforceDeckTakeoverSplitVisibility() {
        guard deckTakeoverApplied else { return }
        if paneSplitView?.isHidden == false { paneSplitView?.isHidden = true }
        if leftActiveBorder?.isHidden == false { leftActiveBorder?.isHidden = true }
        if rightActiveBorder?.isHidden == false { rightActiveBorder?.isHidden = true }
    }

    /// 同步右侧 99% 不透明背板 frame：侧栏区域（`0 ... sidebarWidth`）保持原生液态玻璃透明，
    /// 右侧区域（以及侧栏收起后的全窗）由 `rightOpaqueBackingView` 铺设 99% 不透明底色。
    func syncRightOpaqueBackingFrame() {
        guard let backing = rightOpaqueBackingView,
              let host = backing.superview,
              host.bounds.width > 1,
              host.bounds.height > 1 else {
            return
        }
        let sidebarCollapsed = !isSidebarVisible || (sidebarSplitViewItem?.isCollapsed == true)
        let rightOriginX: CGFloat
        if sidebarCollapsed {
            rightOriginX = 0
        } else {
            let measuredWidth = mainSplitView?.arrangedSubviews.first?.frame.width ?? sidebarView.frame.width
            rightOriginX = max(0, measuredWidth > 1 ? measuredWidth : layoutSidebarWidth)
            let targetDeckLeading = rightOriginX + FFSidebarMetrics.cardGap
            if let constraint = deckLeadingToSidebar, abs(constraint.constant - targetDeckLeading) > 0.25 {
                constraint.constant = targetDeckLeading
            }
            let targetHandleCenterX = rightOriginX + FFSidebarResizeHandle.Metrics.seamCenterOffset
            if let constraint = sidebarResizeHandleCenterX, abs(constraint.constant - targetHandleCenterX) > 0.25 {
                constraint.constant = targetHandleCenterX
            }
        }
        let clampedX = min(rightOriginX, host.bounds.width)
        let targetFrame = NSRect(x: clampedX,
                                 y: 0,
                                 width: max(0, host.bounds.width - clampedX),
                                 height: host.bounds.height)
        let leftFrame = NSRect(x: 0, y: 0, width: clampedX, height: host.bounds.height)
        let shouldHideLeftBlur = clampedX <= 0.5
        let current = backing.frame
        let needsRightUpdate = abs(current.origin.x - targetFrame.origin.x) > 0.25
            || abs(current.origin.y - targetFrame.origin.y) > 0.25
            || abs(current.width - targetFrame.width) > 0.25
            || abs(current.height - targetFrame.height) > 0.25
        let needsLeftUpdate: Bool = {
            guard let leftBlur = leftSidebarBlurView else { return false }
            if leftBlur.isHidden != shouldHideLeftBlur { return true }
            let cur = leftBlur.frame
            return abs(cur.origin.x - leftFrame.origin.x) > 0.25
                || abs(cur.origin.y - leftFrame.origin.y) > 0.25
                || abs(cur.width - leftFrame.width) > 0.25
                || abs(cur.height - leftFrame.height) > 0.25
        }()
        if needsRightUpdate || needsLeftUpdate {
            let actions = ScopedCAActionDisabler()
            if needsRightUpdate {
                backing.frame = targetFrame
            }
            if needsLeftUpdate, let leftBlur = leftSidebarBlurView {
                leftBlur.isHidden = shouldHideLeftBlur
                leftBlur.frame = shouldHideLeftBlur ? .zero : leftFrame
            }
            actions.commit()
        }
    }

    func applyWindowLayoutGeometry(updateConstraint: Bool = true) {
        guard let container = mainContainerView, container.bounds.width > 1, container.bounds.height > 1 else {
            return
        }
        _ = updateConstraint
        let actions = ScopedCAActionDisabler()
        defer { actions.commit() }
        sidebarResizeHandle?.isHidden = !isSidebarVisible
        enforceDeckTakeoverSplitVisibility()
        syncRightOpaqueBackingFrame()
        // 几何唯一真源（2026-12-18 批次 4）：舞台 frame 完全由 Auto Layout 约束决定，
        // 这里绝不再写 `stage.frame`。旧实现同时用约束与手写 frame 两套真源，
        // 窗口缩放时两者互相覆盖 —— 卡片会在拖动过程中来回抖一下。
        //
        // 注意：这里也**不再**主动调 `cardDeck.layout(in:)`。舞台内部的排布只由
        // `FFCardDeckStageView.layout()` → `onBoundsSizeChanged` 这一条真实布局链驱动，
        // 否则同一拍会重复触发 handOffPaneContainers，把经典分栏骨架的正文容器搬走。
        cardDeck.sidebarVisible = isSidebarVisible
    }

    /// 显隐侧栏（走官方 `NSSplitViewItem(sidebarWithViewController:).isCollapsed`）。
    func setSidebarVisible(_ visible: Bool, animated: Bool) {
        guard visible != isSidebarVisible,
              let split = mainSplitView,
              let sidebarItem = sidebarSplitViewItem else { return }
        let currentWidth = split.arrangedSubviews.first?.frame.width ?? sidebarView.frame.width

        // 收起前先记住真实宽度（钳制在合法区间内），展开时还原。
        if !visible, currentWidth >= MainWindowController.sidebarMinWidth {
            savedSidebarWidthWhileHidden = min(MainWindowController.sidebarMaxWidth,
                                               max(MainWindowController.sidebarMinWidth, currentWidth))
        }

        isSidebarVisible = visible
        sidebarResizeHandle?.isHidden = !visible
        // Wave 3 · W3-1.1：侧栏展开/收起是窗口级真源的 5 个写入边界之一。
        syncWindowStateSidebar()
        updateDeckLeadingConstraint()
        Defaults[.sidebarHidden] = !visible
        // 顶栏侧栏键常驻；旧的浮动开关退役，避免与顶栏按钮重叠。
        sidebarRevealHost?.isHidden = true
        globalTopBar?.setSidebarVisible(visible)
        applySidebarHiddenToolbarInset()

        let target = visible
            ? min(MainWindowController.sidebarMaxWidth,
                  max(MainWindowController.sidebarMinWidth,
                      savedSidebarWidthWhileHidden ?? sidebarWidthPreference ?? MainWindowController.restoredSidebarWidth()))
            : 0
        if visible {
            sidebarWidthPreference = target
        }

        let duration = (animated && !MainWindowController.isRunningTests)
            ? FFMotion.animationDuration(MainWindowController.sidebarAnimationDuration)
            : 0
        isAdjustingPaneMode = true
        if !visible {
            sidebarWidthConstraint?.isActive = false
        } else {
            sidebarWidthConstraint?.constant = target
            sidebarWidthConstraint?.isActive = true
        }
        if duration > 0 {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.allowsImplicitAnimation = true
                sidebarItem.animator().isCollapsed = !visible
            }, completionHandler: { [weak self] in
                guard let self else { return }
                if visible {
                    self.sidebarWidthConstraint?.constant = target
                    self.sidebarWidthConstraint?.isActive = true
                    self.mainSplitView?.setPosition(target, ofDividerAt: 0)
                }
                self.isAdjustingPaneMode = false
                self.finishSidebarVisibilityTransition(visible: visible)
            })
        } else {
            sidebarItem.isCollapsed = !visible
            if visible {
                split.setPosition(target, ofDividerAt: 0)
            }
            mainContainerView?.layoutSubtreeIfNeeded()
            isAdjustingPaneMode = false
            finishSidebarVisibilityTransition(visible: visible)
        }
    }

    private func finishSidebarVisibilityTransition(visible: Bool) {
        enforceDeckTakeoverSplitVisibility()
        syncRightOpaqueBackingFrame()
        sidebarResizeHandle?.isHidden = !visible
        applyWindowLayoutGeometry()
        updateTabStripFrames()
        alignTrafficLightsToTopBar()
        DispatchQueue.main.async { [weak self] in
            self?.alignTrafficLightsToTopBar()
        }
        FFLayoutDiagnostics.logTransition("侧栏\(visible ? "显示" : "隐藏")完成", self)
        FFLayoutDiagnostics.logNextRunLoop("侧栏\(visible ? "显示" : "隐藏")下一拍", self)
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
        // 测试宿主兼容：XCTest 的离屏 readFrame 没有真实事件循环的下一拍，且原实现依赖同步提交。
        // 仅 isRunningTests 分支复现该测试时序；R2 生产路径 isRunningTests == false，不调用下面
        // 任何同步整窗布局，只走 enforce 的等值守卫 / 至多一次 setPosition。
        if MainWindowController.isRunningTests, window?.inLiveResize == false {
            if let window, let main = mainSplitView, !isAdjustingPaneMode, !isAnimatingPaneMode {
                let isMainDragging = (main as? FFSplitView)?.isDragging ?? false
                window.contentView?.layoutSubtreeIfNeeded()
                if isSidebarVisible, let preferred = sidebarWidthPreference, !isMainDragging {
                    main.setPosition(preferred, ofDividerAt: 0)
                }
                window.contentView?.layoutSubtreeIfNeeded()
                applyProportionalPaneWidths()
            }
        } else {
            enforceWindowResizeLayout()
        }
        applyWindowLayoutGeometry()
        updateTabStripFrames()
        alignTrafficLightsToTopBar()
        refreshWindowDock()
        // v0.8.1 Task 1.2：窗口尺寸变化后重排卡片栈（舞台隐藏时也保持几何最新）。
        relayoutCardDeck()
        // 窗口尺寸变了，超椭圆遮罩要跟着重算（否则圆角会被拉伸）
        if let window { FFWindowShape.update(on: window) }
        // **W9-3.3**：每次窗口几何变化都过一遍降栏状态机。
        evaluateColumnDemotion()
    }

    /// **W9-3.3**：降栏状态机的唯一求值点。
    ///
    /// 两条规则：
    ///   1. 窗宽装不下当前意图栏数 → 立刻降到 `maxAllowedColumns`（保可读性），并记下「从几栏降下来的」；
    ///   2. 窗宽重新装得下 → 若恢复记忆仍在 9 秒窗口内，立刻恢复原栏数（含归还被挂起的锁卡）。
    ///
    /// 注意：**只降栏、不补卡**（补卡只在用户主动点 `N 栏` 时发生）。
    func evaluateColumnDemotion() {
        // 横向长廊模型下窗口缩窄只改变可见卡数量与滚动范围，不再降栏或自动恢复。
        demotionFinalizeWork?.cancel()
        demotionFinalizeWork = nil
    }

    /// **W9-3.3**：`windowDidEndLiveResize` 的独立入口 —— 只负责起 9 秒计时。
    @objc func handleWindowDidEndLiveResize() {
        defer { refreshCardOverviewIfVisible() }
        demotionFinalizeWork?.cancel()
        demotionFinalizeWork = nil
    }

    /// **W9-3.3**：归还被挂起的锁卡。
    func restoreSuspendedPinnedCards() {
        guard !suspendedPinnedCardIDs.isEmpty else { return }
        trackStore.restorePinnedRegion()
        suspendedPinnedCardIDs = []
    }

    /// **W9-3.3**：用户松手（`windowDidEndLiveResize`）后启动 9 秒结算计时。
    ///
    /// 到期仍在降栏态且 `shouldFinalize()` 为真 → 正式把意图降到当前容量，
    /// 并清空挂起锁卡（记忆过期，不再回弹）。
    func scheduleDemotionFinalize() {
        demotionFinalizeWork?.cancel()
        demotionFinalizeWork = nil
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
            let savedWidth = sidebarView.frame.width > 1
                ? sidebarView.frame.width
                : (sidebarWidthPreference ?? MainWindowController.restoredSidebarWidth())
            sidebarWidthBeforeAutoCollapse = min(MainWindowController.sidebarMaxWidth,
                                                  max(MainWindowController.sidebarMinWidth, savedWidth))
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
        window.contentView?.needsLayout = true
        let preferredSidebar = max(MainWindowController.sidebarMinWidth,
                                   MainWindowController.restoredSidebarWidth())
        sidebarWidthPreference = preferredSidebar
        let sidebarWidth = Defaults[.sidebarHidden]
            ? 0
            : preferredSidebar
        sidebarWidthConstraint?.constant = preferredSidebar
        sidebarWidthConstraint?.isActive = !Defaults[.sidebarHidden]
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
        applyWindowLayoutGeometry()
    }

    /// 拖标签生成的新窗口在显示前调用。
    func prepareForInitialDisplay() {
        applyInitialSplitPositions()
        // R1/T1：卡片流是默认主舞台。首帧布局完成后必须立刻算一次卡片并把接管应用上，
        // 否则冷启动第一眼仍是旧双栏，要等下一次 resize 才切过来。
        guard cardDeck.stageView.superview != nil else { return }
        cardDeck.stageView.superview?.needsLayout = true
        syncDeckCards()
        applyDeckTakeover()
    }

    /// 应用单/双窗口布局：
    /// - 单窗：收起非活动面板，**窗口宽度一律不动**；卡片流进入专注单栏
    ///   （`cardDeck.isSinglePaneMode = true` → 单卡铺满整个舞台）。
    /// - 双窗：两栏可见，分隔线回记忆位置；卡片流退出专注单栏。
    /// 侧栏切换按钮图标同步更新。
    ///
    /// Plan 10C-R2 · T3.2（2026-12-09 用户裁定）：旧实现「单窗 = 把窗口收窄一栏」，
    /// 真机上单卡只占半宽、右侧一整块空台。现在窗口尺寸是用户的东西，单双栏只改
    /// 「哪些面板参与排列」+「舞台几栏」，两者解耦。
    func applyPaneMode() {
        let single = isSinglePaneMode
        let showLeft = !single || activePane == .left
        let showRight = !single || activePane == .right

        // review I2：单栏时被隐藏的一侧不再可见 → 停止其智能文件夹查询。
        if single {
            viewModel(for: showLeft ? .right : .left).suspendSmartFolderQuery()
        }

        // Plan 10C-R2 · T3.2（2026-12-09 用户裁定）：单栏切换**不得改窗口宽度**。
        //
        // 旧实现把「双 → 单」当成「窗口收窄一栏」，于是单卡永远只有半宽，右半边
        // 是一块空台 —— 用户要的是「单卡铺满整个舞台」。现在两侧面板的显隐只影响
        // paneSplitView 的 arranged subviews（被接管期本来就 isHidden），窗口尺寸
        // 完全交给用户，单卡宽度由 `FFCardDeckStageController` 按舞台宽度自己解。
        //
        // 随之删除的死状态：`widthBeforeSinglePane` / `appliedSinglePaneMode`
        // （两者只在「收窄窗口 / 还原宽度」这条链上被读写）。
        setPaneVisible(showLeft, wrapper: leftPaneWrapper)
        setPaneVisible(showRight, wrapper: rightPaneWrapper)
        // Plan 10C-R3 · A1（2026-12-09 用户裁定）：把此前的 Debug 硬 `assert` 换成
        // **防御性自动修正**。
        //
        // 原由：根因（`setPaneVisible` 把分栏子视图从 Auto Layout 交回 frame 驱动）已在上游
        // 收口，这里当时加了一条只读核验。但 `assert` 在 Debug 构建下会**直接闪退** ——
        // 任何一条旁路（拆分窗、容错恢复、第三方视图插入 arrangedSubviews）把某个 wrapper
        // 的 `translates` 写成 `false`，用户看到的就是应用当场崩掉，而不是布局错位。
        // 现在改成「发现即复位 + 打日志」：仍然是同一份不变量（arranged subview 必须
        // frame 驱动，否则 `adjustSubviews()` 的 frame 会被内容固有尺寸覆盖 —— 实测
        // 207×130 vs 1167×838），但失效时自动修复并留痕，不再中断用户会话。
        for wrapper in paneSplitView?.arrangedSubviews ?? []
        where !wrapper.translatesAutoresizingMaskIntoConstraints {
            wrapper.translatesAutoresizingMaskIntoConstraints = true
            FFDebug.log("[LAYOUT] 自动复位 arrangedSubview autoresizing: \(wrapper)")
        }
        window?.minSize = NSSize(width: FFDeckLayoutMath.minWindowWidth, height: 420)

        if !single {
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
        // Plan 10C-R2 · T3.2：舞台进入/退出专注单栏，并**立即**重排一次。
        //
        // 顺序纪律：先写状态再重排（`relayoutCardDeck` 内部 syncDeckCards →
        // cardDeck.layout 会读这个状态）；紧接着刷新药丸轨视口框，让「可见卡片」
        // 的外框跟着从 2 格收缩成 1 格，否则顶栏会框住两张卡的药丸。
        // 只有「模式真的变了」才重排舞台与复刻副作用；
        // 启动期那次 `applyPaneMode`（startsWithSinglePane）此时窗口还没有真实 bounds，
        // 若在这里 adjustSubviews / resize，会把 paneSplitView 的分摊比例写坏
        // （实测 wrapper 停在 207×130，双栏面板只占左上角一小块）。
        let modeChanged = (cardDeck.isSinglePaneMode != single)
        cardDeck.isSinglePaneMode = single
        relayoutCardDeck()
        refreshPillRail()
        // Plan 10C-R2 · T3.2 补：单双栏切换**不再改窗口尺寸**，但旧实现那次
        // `resizeWindowKeepingSidebar` 的**重排副作用**必须原样复刻 ——
        // 它真正干的活是：contentView 重排 → mainSplitView 侧栏位置复位 → 再重排。
        // 少了这三步，`paneSplitView` 的 arranged wrapper 会停在切换前的残帧
        // （实测 wrapper 207×130 vs split 1167×838：面板只占左上角一小块、列表塌陷）。
        // 现在只复刻副作用、**不动 window.frame**，单卡仍铺满整个舞台。
        // 复刻旧实现的**重排副作用**（不动 window.frame）：
        // 旧代码靠 `resizeWindowKeepingSidebar` 里的 setFrame(display:) 顺带逼一次
        // 完整布局，paneSplitView 的 arranged wrapper 才会重新分摊。
        // 现在窗口尺寸不变，因此必须显式把那一趟「重排」做掉；但**只在模式真变时**做，
        // 否则启动期（窗口还没真实 bounds）调用会把分摊比例写坏。
        if modeChanged {
            window?.contentView?.needsLayout = true
            paneSplitView?.adjustSubviews()
            paneSplitView?.needsLayout = true
            enforceDeckTakeoverSplitVisibility()
        }
        // Wave 3 · W3-1.1：单双栏是窗口级真源的 5 个写入边界之一。
        // 写在这里而不是开头：上面的 `modeChanged` 分支可能已经驱动舞台重排，
        // 真源要与**最终**生效的模式一致。
        syncWindowStatePaneMode()
        // 单双栏切换后标签组/工具栏位置重算
        applySidebarHiddenToolbarInset()
        refreshAllTitleHeaders()
        refreshWindowDock()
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
        window.contentView?.needsLayout = true
        mainSplitView?.setPosition(sidebarWidth, ofDividerAt: 0)
        isAdjustingPaneMode = false
    }


    // MARK: - NSWindowDelegate (窗口状态跟踪)

    /// 窗口成为 key window（可接收键盘+鼠标事件）时触发。
    /// 修复验证：此前日志显示 isKey=false，导致鼠标事件无法到达。
    public func windowDidBecomeKey(_ notification: Notification) {
        FFDebug.log("windowDidBecomeKey: window is now key window")
        alignTrafficLightsToTopBar()
        // AppKit 可能在激活或首显后重排标题栏按钮；下一拍及短暂稳定后再对齐一次。
        DispatchQueue.main.async { [weak self] in
            self?.alignTrafficLightsToTopBar()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.alignTrafficLightsToTopBar()
        }
    }

    /// 返回自定义 UndoManager，确保 Edit 菜单的 撤销/重做 使用 ffUndoManager。
    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        ffUndoManager
    }

    public func windowDidResignKey(_ notification: Notification) {
        cardDeck.focusedCardViewForHandoff?.setOptionPathPreviewVisible(false, animated: false)
        FFDebug.log("windowDidResignKey: window lost key status")
        // N04 Stage 5：失焦同样必须回滚进行中的卡片拖拽 —— 切到别的 App 再回来时
        // 那张卡会永远停在抬起态（zPosition 50 + 0.95 缩放 + Ghost 槽留在原地）。
        cardDeck.cancelDrag()
    }

    public func windowDidBecomeMain(_ notification: Notification) {
        FFDebug.log("windowDidBecomeMain: window is now main window")
        alignTrafficLightsToTopBar()
        DispatchQueue.main.async { [weak self] in
            self?.alignTrafficLightsToTopBar()
        }
    }

    public func windowDidResignMain(_ notification: Notification) {
        FFDebug.log("windowDidResignMain: window lost main status")
    }

    /// Wave2 P0-4（多窗口）：窗口关闭时通知 AppDelegate 移除强引用（仅新窗口在 extras 数组，
    /// 首窗口不在数组内移除为空操作），避免已关闭窗口的控制器残留
    public func windowWillClose(_ notification: Notification) {
        _stageCommitCoalescer?.invalidate()
        // 批次 1 B1-03：完整浏览会话——记录最后关闭窗口的活动面板
        if !MainWindowController.isRunningTests {
            Defaults[.lastActivePane] = activePane == .right ? "right" : "left"
        }
        // review I2：窗口关闭后不可见，停止仍在运行的智能文件夹 Spotlight 查询。
        leftPaneViewModel.suspendSmartFolderQuery()
        rightPaneViewModel.suspendSmartFolderQuery()
        (NSApp.delegate as? AppDelegate)?.unregisterWindowController(self)
        // W4C-1：注销弹窗注册表条目。弱引用已能自然失效，这里显式注销是双保险 ——
        // 关闭时立刻出表，不必等下一次 `pruneDeadEntries()`。
        FFWindowStateRegistry.shared.unregister(window: window)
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
        // 025：彻底拆除窗口拖动碰撞合并；本回调不再驱动任何候选、高亮或提交。
        // 既有测试符号保留供单测引用。
        alignTrafficLightsToTopBar()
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
