import AppKit

/// B2 / L0 §5.11 标题区（每栏独立）：单栏与双栏文件标签同构，大标题随各自滚动收起；工具标签隐藏。
extension MainWindowController {
    func titleHeader(for side: PaneSide) -> FFPaneTitleHeaderView? {
        side == .left ? leftTitleHeader : rightTitleHeader
    }

    func titleHeaderHeightConstraint(for side: PaneSide) -> NSLayoutConstraint? {
        side == .left ? leftTitleHeaderHeight : rightTitleHeaderHeight
    }

    func paneToolbar(for side: PaneSide) -> PaneToolbar? {
        side == .left ? leftPaneToolbar : rightPaneToolbar
    }

    /// 列表/网格滚动回调：更新偏移并刷新标题区模式。
    ///
    /// W01（Plan 08 · M3）：全部记账改走槽位。side 版保留为薄包装（200+ 调用点零改动），
    /// 但它已经**不再持有第二份状态** —— 写进 `titleScrollOffsetsBySlot` / 卡头状态机字典。
    func updateTitleScroll(side: PaneSide, offset: CGFloat) {
        updateTitleScroll(slot: slot(for: side), offset: offset)
    }

    /// E00：带最大偏移的滚动入口（列表 / 网格都走这条）——最大偏移用来识别底部橡皮筋。
    func updateTitleScroll(side: PaneSide, offset: CGFloat, maxOffset: CGFloat) {
        updateTitleScroll(slot: slot(for: side), offset: offset, maxOffset: maxOffset)
    }

    /// E00：把本侧活动标签的卡头在 58 / 36 两态间切换。
    ///
    /// 只切「本侧活动标签占的那个槽位」：双栏时两侧各滚各的，
    /// 若按全部可见卡一起切，右栏滚动会把左栏卡头也收起来。
    ///
    /// 判态交给 `FFCardHeaderScrollState`（纯值类型，可单测）——它负责三件事：
    /// 向下累计 16pt 才收、向上累计 12pt 或回顶 4pt 就展、切完进 0.28s 冷却防止
    /// 「收起后视口变高 → 系统回一次反向增量 → 又判成向上回看」的抖动闭环。
    /// - Parameter now: 采样时刻（默认 systemUptime）。单测注入假时钟即可跨过 0.28s 冷却窗口。
    func updateCardHeaderCompaction(side: PaneSide,
                                    offset: CGFloat,
                                    maxOffset: CGFloat?,
                                    now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // W01（Plan 08 · M3）：side 版退化为薄包装，状态一律落在统一槽位字典里。
        updateCardHeaderCompaction(slot: slot(for: side), offset: offset, maxOffset: maxOffset, now: now)
    }


    /// E00 测试入口：把状态机复位到「已认领当前活动卡 + 冷却已过」，
    /// 让单测能直接验证判态，不必真等 0.28s，也不会被 owner 变更触发的复位吃掉。
    func resetCardHeaderScrollStateForTesting(side: PaneSide, at now: TimeInterval) {
        resetCardHeaderScrollStateForTesting(slot: slot(for: side), at: now)
    }

    func refreshTitleHeaderMode(side: PaneSide) {
        guard let header = titleHeader(for: side),
              let height = titleHeaderHeightConstraint(for: side) else { return }
        // v0.8.1 卡片流接管：卡头已经承担「图标 + 标题 + 项数」，面板内的 hero 标题区
        // 会变成第二份同名标题（实测真机上「Desktop」上下各印一次）。接管期间整段收起。
        if deckTakeoverApplied {
            height.constant = 0
            header.setCollapsed(true)
            header.isHidden = true
            return
        }
        let content = tabsStore(for: side)?.active.content ?? .files
        let mode = FFTitleHeaderPolicy.mode(
            content: content,
            isSinglePane: isSinglePaneMode,
            scrollOffset: titleScrollOffsets[side] ?? 0)
        let target = FFTitleHeaderPolicy.height(for: mode)

        // 任务 9：滚动驱动 hero 两态（下滚收起 32 / 回顶展开 56），
        // 动画时长取唯一真源 FFR1HeroMetrics.transitionDuration，不写 0.2 字面量。
        header.setCollapsed(mode == .collapsed)
        // 窗口未上屏（首帧 prepare / 测试构造 showImmediately:false）时，PaneTabStripView、
        // SidebarCell 等仍是 0 宽；此时在动画组里强制 layoutSubtreeIfNeeded() 会炸出
        // 一串 NSAutoresizingMaskLayoutConstraint 冲突，把导航按钮 NSButton.width == 22
        // 压成 0（§5.46 的 894/4）。判别性探针 /tmp/b4_probe2.py 已坐实此分支为根因。
        // 仅窗口可见时走隐式动画；未上屏直接赋值，由系统 layout 周期自然生效。
        let canAnimate = header.window?.isVisible ?? false
        if canAnimate && abs(height.constant - target) > 0.5 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FFR1HeroMetrics.transitionDuration
                context.allowsImplicitAnimation = true
                height.constant = target
                header.superview?.layoutSubtreeIfNeeded()
            }
        } else {
            height.constant = target
        }
        header.isHidden = (mode == .hidden)
    }

    /// 任务 9：把 hero 动作簇三枚接到本栏工具栏的既有入口，避免死按钮。
    /// C1-v2：视图切换走既有 delegate；显示设置 / 更多改接 PaneToolbar 内不依赖 26pt 行的
    /// 静态菜单（四勾选 + 搜索范围 + 显示列，§5.14；菜单项 target 仍指向 toolbar 自身）。
    /// N06（2026-12-02）：加 slot 参数。槽位 2 的 side 也是 .right，
    /// 只按 side 取 viewModel 会让第三张卡上的「视图切换」读错面板的 viewMode。
    func wireHeroActions(titleHeader: FFPaneTitleHeaderView,
                         toolbar: PaneToolbar,
                         side: PaneSide,
                         slot: Int? = nil) {
        let resolvedSlot = slot ?? (side == .left ? 0 : 1)
        titleHeader.onHeroAction = { [weak self, weak toolbar] item, button in
            guard let self, let toolbar else { return }
            switch item {
            case .viewToggle:
                let vm = self.viewModel(slot: resolvedSlot)
                let next: ViewMode = vm.state.viewMode == .list ? .grid : .list
                self.paneToolbar(toolbar, didChangeViewMode: next)
            case .displaySettings:
                let menu = toolbar.makeDisplaySettingsMenu()
                menu.popUp(positioning: nil,
                           at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
            case .overflowMenu:
                let menu = toolbar.makeRow2OverflowMenu()
                menu.popUp(positioning: nil,
                           at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
            }
        }
    }

    func refreshAllTitleHeaders() {
        // N03：三槽都刷（第三槽的标题区在接管期恒为收起，非接管期它被容器遮住）。
        for slot in 0..<3 { refreshTitleHeaderMode(slot: slot) }
    }
}