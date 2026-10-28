import AppKit

/// B2 标题区（每栏独立）：单栏大标题随滚动收起，双栏由工具栏路径行承担。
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
    func updateTitleScroll(side: PaneSide, offset: CGFloat) {
        // 列表在非翻转坐标下向下滚动时 origin.y 为负，取绝对值作为滚动距离。
        titleScrollOffsets[side] = abs(offset)
        refreshTitleHeaderMode(side: side)
    }

    func refreshTitleHeaderMode(side: PaneSide) {
        guard let header = titleHeader(for: side),
              let height = titleHeaderHeightConstraint(for: side) else { return }
        let content = tabsStore(for: side)?.active.content ?? .files
        let mode = FFTitleHeaderPolicy.mode(
            content: content,
            isSinglePane: isSinglePaneMode,
            scrollOffset: titleScrollOffsets[side] ?? 0)
        let target = FFTitleHeaderPolicy.height(for: mode)

        if abs(height.constant - target) > 0.5 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.allowsImplicitAnimation = true
                height.constant = target
                header.superview?.layoutSubtreeIfNeeded()
            }
        } else {
            height.constant = target
        }
        header.isHidden = (mode == .hidden)
        // 单栏搜索由大标题区承担；双栏保留工具栏搜索。
        paneToolbar(for: side)?.setSearchContainerVisible(!isSinglePaneMode)
    }

    func refreshAllTitleHeaders() {
        refreshTitleHeaderMode(side: .left)
        refreshTitleHeaderMode(side: .right)
    }
}
