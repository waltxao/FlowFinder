//
//  MainWindowController+DockOverlays.swift
//  FlowFinder
//
//  L1-A 方案一第一批：域4（底坞动作/设备浮层/SMB状态/工具浮板/Actions/收藏右键/调宽把手·跨窗口）
//  从 MainWindowController.swift 纯搬移（§5.16 冻结拆分纪律：签名/selector 不变，行为零变化）。
//

import AppKit
import Defaults

// MARK: - 域4：底坞 + 浮层 + 杂项动作（从 MainWindowController.swift 搬入）
extension MainWindowController {

    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 1569-1688 行
    // MARK: - 调宽把手判定（2026-10-20 第五轮）

    /// 窗口坐标点是否命中调宽把手（中缝 / 侧栏缝的卡片外沿热区）。
    ///
    /// B03（Plan 08 · M4）：把**卡片流接管期的侧栏独立把手**与舞台中缝拉杆一并纳入判定。
    /// 旧实现只问两个 splitView 的卡片外沿热区 —— 接管期侧栏那条缝由 `FFSidebarResizeHandle`
    /// 接管、分栏被隐藏，于是同一个点会被判成「不是把手」→ 落到 `.window` → 拖走整窗。
    func isPointOnResizeHandle(windowPoint point: NSPoint) -> Bool {
        if mainSplitView?.handleHit(windowPoint: point) == true { return true }
        if paneSplitView?.handleHit(windowPoint: point) == true { return true }
        if let handle = sidebarResizeHandle, !handle.isHidden, handle.window != nil {
            let frameInWindow = handle.convert(handle.bounds, to: nil)
            if frameInWindow.insetBy(dx: -6, dy: 0).contains(point) { return true }
        }
        // 舞台中缝拉杆（B04 起最多两条）：命中即放行，交给拉杆自己调卡宽。
        if cardDeck.seamHandles.contains(where: { handle in
            guard !handle.isHidden, handle.window != nil else { return false }
            return handle.convert(handle.bounds, to: nil).contains(point)
        }) { return true }
        return false
    }

    /// B03：按拖动增量调整侧栏宽度（钳制 180…280，同步舞台几何）。
    ///
    /// 一条出口做三件事，缺一真机就会错位：
    /// ① `setPosition` 改分栏；② 立即重算舞台尺寸（卡片按新宽度重排，不等下一次 layout）；
    /// ③ 记住偏好（松手时由 `saveSidebarWidthOnly` 落盘）。
    func applySidebarWidthDelta(_ delta: CGFloat) {
        guard let split = mainSplitView, isSidebarVisible else { return }
        // 本轮真缺陷（Q01 取证实测）：窗口首轮布局还没落地时，`sidebarView.frame` 是
        // 「内容区整宽」（实测 1400pt 窗口读到 1290pt）。此时按它算 target 会落到
        // max(180, 1290-12)=278，`setPosition(278)` + `adjustSubviews()` 在未完成布局的
        // 分栏上不生效，宽度停在 1290 —— 侧栏吃满整窗。真机手拖永远在布局完成后发生，
        // 踩不到；但任何程序化路径都可能。所以先把布局推到位，读到合法值再动手。
        split.layoutSubtreeIfNeeded()
        window?.contentView?.layoutSubtreeIfNeeded()
        let current = sidebarView.frame.width
        guard current >= MainWindowController.sidebarMinWidth,
              current <= MainWindowController.sidebarMaxWidth else {
            FFDebug.log("[SIDEBAR] applySidebarWidthDelta 跳过：当前宽度 \\(current) 不在 [180,280]，布局未就绪")
            return
        }
        let target = max(MainWindowController.sidebarMinWidth,
                         min(MainWindowController.sidebarMaxWidth, current + delta))
        guard abs(target - current) > 0.5 else { return }
        isAdjustingPaneMode = true
        split.setPosition(target, ofDividerAt: 0)
        // 本轮真缺陷修复（Q01 取证实测）：只调 `setPosition` 不落地 ——
        // `sidebarView.translatesAutoresizingMaskIntoConstraints = false`，分栏子视图的
        // frame 由 Auto Layout 决定，`setPosition` 只是记下分隔线目标值，下一次布局
        // 又按约束重新分摊（实测：setPosition(192) 后立刻回读仍是 180，转一拍 runloop
        // 也仍是 180）。`applyProportionalPaneWidths` 早就靠 `adjustSubviews()` 落地，
        // 这里漏了同一步：真机手拖之所以看起来正常，是鼠标每一帧都在重推。
        split.adjustSubviews()
        // 本轮真缺陷补强（Q01 取证实测）：`adjustSubviews()` 在窗口尚未完成首轮布局时
        // 会把子视图按「当前 bounds」重新分摊，实测出现过 192 → 1290pt（侧栏吃满整宽）。
        // 落位后再钳一次：超出 [min,max] 说明这轮布局不可信，重推一次目标位置。
        if abs(sidebarView.frame.width - target) > 1 || sidebarView.frame.width < MainWindowController.sidebarMinWidth - 1 {
            split.setPosition(target, ofDividerAt: 0)
            split.adjustSubviews()
            window?.contentView?.layoutSubtreeIfNeeded()
        }
        isAdjustingPaneMode = false
        sidebarWidthPreference = target
        mainContainerView?.layoutSubtreeIfNeeded()
        updateDeckLeadingConstraint()
        let size = expectedStageSize()
        if size.width > 1, size.height > 1 { cardDeck.layout(in: size) }
    }

    // MARK: - 跨窗口落点判定（2026-10-20 #4）

    /// 找到包含某窗口坐标点的标签条
    func tabStrip(near point: NSPoint) -> PaneTabStripView? {
        for side in [PaneSide.left, .right] {
            guard let strip = tabStrip(for: side) else { continue }
            let frame = strip.convert(strip.bounds, to: nil)
            if frame.contains(point) { return strip }
        }
        return nil
    }

    /// 面板卡片包裹视图（落点高亮用）
    func paneWrapper(for side: PaneSide) -> NSView? {
        side == .left ? leftPaneWrapper : rightPaneWrapper
    }

    /// 命中视图属于哪一侧面板（按压反馈用）
    func paneSide(containing view: NSView) -> PaneSide? {
        if let left = leftPaneWrapper, view === left || view.isDescendant(of: left) {
            return .left
        }
        if let right = rightPaneWrapper, view === right || view.isDescendant(of: right) {
            return .right
        }
        return nil
    }

    /// 当前窗口参与标签落点判定的几何（屏幕坐标）。
    /// 拖动开始时缓存一次，拖动中只做矩形判定。
    func dragGeometry() -> FFWindowDropGeometry? {
        guard let window, let contentView = window.contentView else { return nil }

        func screenRect(_ view: NSView) -> CGRect {
            let inWindow = view.convert(view.bounds, to: nil)
            return window.convertToScreen(inWindow)
        }
        func screenRect(_ rect: NSRect, in view: NSView) -> CGRect {
            let inWindow = view.convert(rect, to: nil)
            return window.convertToScreen(inWindow)
        }

        var tabStrips: [PaneSide: FFTabStripGeometry] = [:]
        var paneContents: [PaneSide: FFPaneGeometry] = [:]
        var invalidRects: [CGRect] = []

        if isSidebarVisible {
            invalidRects.append(screenRect(sidebarView))
        }
        // 侧栏隐藏时红绿灯浮在内容上；无论侧栏是否可见都加一条交通灯无效带。
        let traffic = NSRect(x: 0, y: contentView.bounds.height - 36, width: 90, height: 36)
        invalidRects.append(screenRect(traffic, in: contentView))

        // v0.8.1 Task 1.1：标签组默认隐藏，中部导航交给药丸轨道。
        // 落点几何因此有两条来源：可见标签条优先，否则退到药丸轨道。
        let rail = globalTopBar?.pillRail
        let railUsable = (rail?.isHidden == false)
        for side in PaneSide.allCases {
            if let strip = tabStrip(for: side), !strip.isHidden {
                tabStrips[side] = FFTabStripGeometry(
                    rect: screenRect(strip),
                    tabRects: strip.allTabItems().map(screenRect)
                )
                if let addButtonRect = strip.addButtonFrame {
                    invalidRects.append(screenRect(addButtonRect, in: strip))
                }
            } else if let rail, railUsable {
                // 单栏只登记活动面板：被收起那一栏不参与落点判定（R4-19）。
                guard !isSinglePaneMode || side == activePane else { continue }
                let full = screenRect(rail)
                // 双栏时把轨道按中线劈成左右两个落点区，各自收自己半边的药丸；
                // 单栏时整条轨道都归活动面板。
                let zone = isSinglePaneMode
                    ? full
                    : (side == .left
                       ? CGRect(x: full.minX, y: full.minY,
                                width: full.width / 2, height: full.height)
                       : CGRect(x: full.midX, y: full.minY,
                                width: full.width / 2, height: full.height))
                let pillRects = rail.pillViews
                    .filter { !$0.isHidden }
                    .map { screenRect($0) }
                    .filter { zone.contains(CGPoint(x: $0.midX, y: $0.midY)) }
                tabStrips[side] = FFTabStripGeometry(rect: zone, tabRects: pillRects)
            } else {
                continue
            }
            guard let wrapper = paneWrapper(for: side), !wrapper.isHidden else { continue }
            let realCount = tabsStore(for: side)?.tabs.filter { !$0.isPlaceholder }.count ?? 0
            paneContents[side] = FFPaneGeometry(rect: screenRect(wrapper), realTabCount: realCount)
        }

        return FFWindowDropGeometry(
            windowID: ObjectIdentifier(self),
            frame: window.frame,
            isSinglePane: isSinglePaneMode,
            activePane: activePane,
            tabStrips: tabStrips,
            paneContents: paneContents,
            invalidRects: invalidRects
        )
    }

    /// 窗口坐标点落在操作区的哪一侧。
    ///
    /// 双栏：按操作区中线分左右面板。
    /// 单栏：同样按中线分左右半区——返回的是**落点半区**（新面板将出现的一侧），
    /// 不是活动面板。旧实现单栏直接返回 `activePane`，导致拖到右半区仍出在左边。
    func operationSide(near point: NSPoint) -> PaneSide? {
        guard let cv = window?.contentView else { return nil }
        let localX = cv.convert(NSPoint(x: point.x, y: 0), from: nil).x
        let sidebarRight = sidebarView.superview.map {
            cv.convert(sidebarView.frame, from: $0).maxX
        } ?? 0
        let midX = (sidebarRight + cv.bounds.maxX) / 2
        return localX < midX ? .left : .right
    }

    /// 取某个槽位的面板卡片（拖影快照用）
    func paneCard(for side: PaneSide) -> NSView? {
        switch side {
        case .left: return leftPaneContainer
        case .right: return rightPaneContainer
        }
    }

    /// 吐出关键面板几何（窗口坐标），供自动化拖拽测试定位起手点
    func logPaneGeometry(_ tag: String = "") {
        guard let cv = window?.contentView else { return }
        func frame(_ v: NSView?) -> String {
            guard let v, let sp = v.superview else { return "nil" }
            let r = cv.convert(v.frame, from: sp)
            return "x=\(Int(r.minX))..\(Int(r.maxX)) y=\(Int(r.minY))..\(Int(r.maxY))"
        }
        FFDebug.log("[GEO]\(tag) 窗口=\(Int(window?.frame.width ?? 0))x\(Int(window?.frame.height ?? 0)) 侧栏=\(frame(sidebarView)) 左卡片=\(frame(leftPaneToolbar?.superview)) 左工具栏=\(frame(leftPaneToolbar)) 右工具栏=\(frame(rightPaneToolbar)) 左标签条=\(frame(leftTabStrip)) 右标签条=\(frame(rightTabStrip))")
    }


    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 1689-1766 行
    // MARK: - 任务 F10-3: 设备浮层（浮动在窗口左下角独立区域，v0.6.6）

    /// 任务 F11-1: 操作区实体背景色（v0.6.7）
    /// Wave4 Task 3：改读 FFDesign.operationAreaBackground 统一令牌
    /// （日间 #F5F5F5，夜间 #2D2D2D，v0.6.7 基调不变），供 createPaneContainer
    /// 初始设置与主题切换刷新共用
    func operationAreaBackgroundColor() -> NSColor {
        FFDesign.operationAreaBackground
    }

    /// v0.6.9: 刷新左右操作区容器背景色（主题切换时调用）
    /// Wave4 Task 6：1px 边框已删除，仅剩背景色刷新
    func refreshOperationAreaBackgrounds() {
        // Step 3（P0 视觉）：卡片流接管时操作区容器必须透明，否则它那层不透明底色会
        // 糊在卡片下层，把卡片内容区盖成一块纯色（真机深色下 c0_body 实测 rgb(245,245,245)）。
        if isCardDeckTakeoverOn {
            leftPaneContainer?.layer?.backgroundColor = NSColor.clear.cgColor
            rightPaneContainer?.layer?.backgroundColor = NSColor.clear.cgColor
            return
        }
        // `operationAreaBackgroundColor()` 返回动态色（日间 #F5F5F5 / 夜间 #2D2D2D）。
        // 直接 `.cgColor` 拿到的是赋值当刻解析出的死值：浅色启动时取到 #F5F5F5，
        // 之后切深色这一层仍是 245/245/245（L=0.96），把整块操作区烧成白底。
        // 必须按当前有效外观解析后再写进 layer。
        // 解析外观必须取「这个 layer 所属视图」的有效外观：window 在构造期/测试里可能还没上屏，
        // 甚至 NSApp.appearance 与窗口锁定外观不一致（ThemeManager 会给窗口单独锁外观）。
        let app = leftPaneContainer?.effectiveAppearance
            ?? window?.effectiveAppearance
            ?? NSApp.effectiveAppearance
        let bgColor = ffLayerColor(operationAreaBackgroundColor(), in: app)
        leftPaneContainer?.layer?.backgroundColor = bgColor
        rightPaneContainer?.layer?.backgroundColor = bgColor
        // 2026-10-20 #4：标签焊接背板必须与卡片同色，主题切换时一起刷新，
        // 否则接缝处会露出上一套主题的底色。
        let color = operationAreaBackgroundColor()
        leftTabStrip?.setBackdropColor(color)
        rightTabStrip?.setBackdropColor(color)
    }


    func setupBindings() {
        leftPaneViewModel.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.leftPaneStore.apply(state: state)
                self.leftPaneStore.syncSelection(from: state.selectedFiles)
                self.updatePaneUI(side: .left, state: state)
            }
            .store(in: &cancellables)

        rightPaneViewModel.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.rightPaneStore.apply(state: state)
                self.rightPaneStore.syncSelection(from: state.selectedFiles)
                self.updatePaneUI(side: .right, state: state)
            }
            .store(in: &cancellables)

        // N03：第三栏独立的状态订阅。第三栏不参与 [PaneSide: X] 记账，
        // 全部走槽位访问器；updatePaneUI(slot:) 内部按 activePaneSlot 判活动。
        thirdPaneViewModel.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                self.paneCoordinator.thirdStore.apply(state: state)
                self.paneCoordinator.thirdStore.syncSelection(from: state.selectedFiles)
                self.updatePaneUI(slot: 2, state: state)
            }
            .store(in: &cancellables)

        focus.$activePane
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateActivePaneVisual()
                // 切换活动面板时强制统计一次；此前该面板可能在后台加载完成。
                let slot = self.activePaneSlot
                let state = self.viewModel(slot: slot).state
                self.setTagCountSignature(FFPerformancePolicy.tagCountSignature(state), slot: slot)
                self.scheduleTagCountRefresh(slot: slot)
            }
            .store(in: &cancellables)
    }


    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 1767-1861 行
    // MARK: - 批次 1 B1-07：SMB 状态提示

    @objc func handleSortPreferencesChanged() {
        leftPaneViewModel.refresh()
        rightPaneViewModel.refresh()
    }

    /// C12（§5.37）：SMB 断线状态同时写入两个面板的 PaneState，由 FFPaneStateOverlayView
    /// 呈现「网络卷已断开」全屏态；底部 32pt 动态 toast 保留（不新增回归）。
    private func setNetworkVolumeDisconnected(_ volume: String?) {
        leftPaneViewModel.state.networkVolumeDisconnected = volume
        rightPaneViewModel.state.networkVolumeDisconnected = volume
    }

    @objc func handleSMBDisconnected(_ note: Notification) {
        let volume = note.userInfo?["volumeName"] as? String ?? "网络卷"
        setNetworkVolumeDisconnected(volume)
        showSMBStatus(FFSMBStatusText.reconnecting(volume: volume, attempt: 1, max: 3))
    }

    @objc func handleSMBReconnected(_ note: Notification) {
        let volume = note.userInfo?["volumeName"] as? String ?? "网络卷"
        setNetworkVolumeDisconnected(nil)
        showSMBStatus(FFSMBStatusText.reconnected(volume: volume))
    }

    @objc func handleSMBReconnectFailed(_ note: Notification) {
        let volume = note.userInfo?["volumeName"] as? String ?? "网络卷"
        setNetworkVolumeDisconnected(volume)
        showSMBStatus(FFSMBStatusText.failed(volume: volume), showsRetry: true)
    }

    @objc func retrySMBReconnect() {
        SMBBridge.shared.reconnectSavedConnections()
    }

    private func showSMBStatus(_ text: String, showsRetry: Bool = false) {
        guard let content = window?.contentView else { return }
        smbStatusHideWork?.cancel()

        let toast: NSView
        if let existing = smbStatusToast {
            toast = existing
        } else {
            // R4-32: 这个 toast 容器建一次就长期复用，动态色必须随外观重新解析。
            let container = FFDynamicBackgroundView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.backgroundFillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.97)
            container.fillCornerRadius = 10
            container.borderStrokeWidth = 0.5
            container.borderStrokeColor = .separatorColor

            let label = NSTextField(labelWithString: "")
            label.font = FFDesign.Text.caption
            label.textColor = .labelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(label)

            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                container.heightAnchor.constraint(equalToConstant: 32),
            ])
            content.addSubview(container)
            NSLayoutConstraint.activate([
                container.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                container.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -56),
            ])
            smbStatusToast = container
            smbStatusLabel = label
            toast = container
        }

        if let label = smbStatusLabel {
            label.stringValue = text
        }
        // 重试按钮：复用右侧约束，仅失败时添加
        if showsRetry, let container = toast as? NSView,
           let label = smbStatusLabel {
            if container.viewWithTag(8801) == nil {
                let button = NSButton(title: "重试", target: self, action: #selector(retrySMBReconnect))
                button.bezelStyle = .inline
                button.controlSize = .small
                button.tag = 8801
                button.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(button)
                NSLayoutConstraint.activate([
                    button.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 10),
                    button.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                ])
            }
        } else {
            toast.viewWithTag(8801)?.removeFromSuperview()
        }
        toast.isHidden = false
        toast.alphaValue = 1

        let work = DispatchWorkItem { [weak self] in
            self?.smbStatusToast?.isHidden = true
        }
        smbStatusHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }


    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 2489-2600 行
    // MARK: - v0.7.0: 工具浮动面板

    // MARK: - v0.6.9: 文件夹显示配置变更处理

    /// 隐藏文件显示/隐藏切换：重新过滤文件列表（数据层）
    @objc func handleRefreshHiddenFiles() {
        refreshPane(.left)
        refreshPane(.right)
    }

    /// 系统文件显示/隐藏切换：重新过滤文件列表（数据层）
    @objc func handleRefreshSystemFiles() {
        refreshPane(.left)
        refreshPane(.right)
    }

    /// P02-3（2026-12-03）：文件夹优先排序切换 —— 排序规则在数据层，必须重排而不是只重绘。
    @objc func handleFolderFirstSortChanged() {
        refreshPane(.left)
        refreshPane(.right)
    }

    /// 文件标签显示/隐藏切换：刷新视图（展示层）
    @objc func handleRefreshFileTagsDisplay() {
        leftFileListView?.reloadData()
        rightFileListView?.reloadData()
        leftFileGridView?.reloadData()
        rightFileGridView?.reloadData()
    }

    /// 文件后缀显示/隐藏切换：刷新视图（展示层）
    @objc func handleRefreshFileExtensionsDisplay() {
        leftFileListView?.reloadData()
        rightFileListView?.reloadData()
        leftFileGridView?.reloadData()
        rightFileGridView?.reloadData()
    }

    // MARK: - 任务 F11-11: 侧边栏工具面板入口通知处理（C1）

    /// 查重扫描入口：打开 DuplicateScanWindowController
    @objc func handleFileListAddTag(_ notification: Notification) {
        guard let path = notification.userInfo?["path"] as? String else { return }
        let currentTags = TagBridge.shared.getTags(path: path)
        let allTags = sidebarView.allSidebarTags()
        let dialog = TagSelectorDialog(filePath: path, currentTags: currentTags, allTags: allTags)
        if let window = window {
            dialog.beginSheetModal(for: window)
        }
    }

    /// F9-C: 处理「显示简介」请求，弹出独立 FileInfoWindow（仿访达 Get Info）。
    /// 若通知携带有效路径则显示该文件信息；否则回退到当前活动面板选中项的第一项。
    @objc func handleFileListShowInfo(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的请求，简介弹窗只落在发起窗口
        guard isOwnPaneNotification(notification) else { return }
        var path = (notification.userInfo?["path"] as? String) ?? ""
        if path.isEmpty {
            path = activePaneViewModel.selectedFiles.first?.path ?? ""
        }
        guard !path.isEmpty else { return }
        showFileInfo(forPath: path)
    }

    /// J3-10: 处理右键菜单「整理当前目录…」请求，弹出整理预览 Sheet。
    /// Wave2 P0-4（多窗口）：仅响应本窗口面板发出的请求，Sheet 只落在发起窗口。
    @objc func handleFileListBatchOrganize(_ notification: Notification) {
        guard isOwnPaneNotification(notification) else { return }
        let target: PaneViewModel
        if let source = notification.object as? NSView {
            if source === leftFileListView || source === leftFileGridView {
                target = leftPaneViewModel
            } else if source === rightFileListView || source === rightFileGridView {
                target = rightPaneViewModel
            } else {
                target = activePaneViewModel
            }
        } else {
            target = activePaneViewModel
        }
        presentOrganizeSheet(for: target)
    }

    /// 沿视图层级向上查找 firstResponder 归属的 FileListView / FileGridView。
    /// 全局键盘 monitor 用它把按键分派到正确的面板视图（不依赖 activePane）。
    func filePaneView(for view: NSView) -> NSView? {
        var v: NSView? = view
        while let current = v {
            if current is FileListView || current is FileGridView {
                return current
            }
            v = current.superview
        }
        return nil
    }

    /// Wave2 P0-4（多窗口）：面板级通知只接受本窗口两个面板视图发出的
    /// （FFPaneActionsController 以 host 视图为 object post）。object 为 nil 时兼容旧 poster。
    /// 防止 A 窗口右键复制/QuickLook/收藏等触发 B 窗口同名处理
    /// （剪贴板双写、QuickLook 双开、收藏/标签重复添加、错误面板激活等）。
    func isOwnPaneNotification(_ notification: Notification) -> Bool {
        guard let source = notification.object as? AnyObject else { return true }
        // Q00 P0-1（2026-12-03）：第三栏的列表/网格此前不在白名单里 —— 第三张卡按空格
        // 发出的 QuickLook 请求会被当成「别的窗口的」，直接静默丢弃。
        return source === leftFileListView || source === rightFileListView
            || source === leftFileGridView || source === rightFileGridView
            || source === thirdFileListView || source === thirdFileGridView
    }

    /// Q00 P0-1：通知来源视图 → 槽位。
    ///
    /// 旧实现靠 `userInfo["side"]` 反推，而 side 只有 left/right 两个值：第三张卡的
    /// 列表发出来的是 "right"，会把 activePane 抢到右栏，再读 activePaneViewModel
    /// 得到的是另一张卡的选中集（实测日志 `side=right / selectedCount=0`）。
    /// 卡片流接管后「哪一栏」已经不足以定位面板，必须按视图实例反查槽位。
    func slot(forPaneSource object: Any?) -> Int? {
        guard let source = object as? AnyObject else { return nil }
        if source === leftFileListView || source === leftFileGridView { return 0 }
        if source === rightFileListView || source === rightFileGridView { return 1 }
        if source === thirdFileListView || source === thirdFileGridView { return 2 }
        return nil
    }

    @objc func handleQuickLookRequest(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的请求
        guard isOwnPaneNotification(notification) else { return }
        // Q00 P0-1：先按来源视图定位槽位（第三栏也能正确落位），
        // 没有来源实例（详情栏 requestInspectorQuickLook 只传 path）时才退回旧 side 逻辑。
        if let sourceSlot = slot(forPaneSource: notification.object) {
            activePaneSlot = sourceSlot
            FFDebug.log("handleQuickLookRequest slot=\(sourceSlot)")
        } else if let side = notification.userInfo?["side"] as? String {
            FFDebug.log("handleQuickLookRequest side=\(side)")
            if side == "left" { activePane = .left } else { activePane = .right }
        }
        // 调用已有的 QuickLook 逻辑
        handleQuickLook()
    }


    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 3625-3878 行

    /// B2 §3.6：双栏时底坞只在焦点栏显示；工具标签不显示文件底坞。
    // MARK: - 底坞动作

    func dockOpen(_ side: PaneSide) {
        activatePane(side)
        guard let entry = viewModel(for: side).selectedFiles.first else { return }
        if entry.isDirectory {
            viewModel(for: side).navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    func dockCopy(_ side: PaneSide) {
        activatePane(side)
        menuCopy(nil)
    }

    func dockMove(_ side: PaneSide) {
        activatePane(side)
        menuMoveToOther(nil)
    }

    func dockMore(_ side: PaneSide, anchor: NSView) {
        activatePane(side)
        let menu = NSMenu()
        let trash = NSMenuItem(title: "移到废纸篓", action: #selector(menuMoveToTrash(_:)), keyEquivalent: "")
        trash.target = self
        menu.addItem(trash)
        let copyPaths = NSMenuItem(title: "拷贝路径", action: #selector(menuCopyPaths(_:)), keyEquivalent: "")
        copyPaths.target = self
        menu.addItem(copyPaths)
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: anchor.bounds.maxY + 4),
                   in: anchor)
    }

    /// B2 §3.6：双栏底坞收起高度 44，单栏 54。
    func applyDockCompactMode() {
        leftDetailsBar?.setCompactDock(!isSinglePaneMode)
        rightDetailsBar?.setCompactDock(!isSinglePaneMode)
        leftToolsModule?.updateDockBarWidth()
        rightToolsModule?.updateDockBarWidth()
        applyDockNarrowMode()
    }

    /// B2 §3.6：焦点栏窄于 380 时动作条只留打开/复制/更多。
    /// 宿主宽度未落定（0/1pt，启动早期）时跳过——否则 narrow=true 会卡死到下一次 resize
    /// （2026-11-01 真机：窗口打开后无 resize 事件，「移动」钮一直缺失）。
    func applyDockNarrowMode() {
        let threshold = FFMainWindowMetrics.Dock.narrowPaneThreshold
        let leftWidth = leftContentHost?.bounds.width ?? 0
        let rightWidth = rightContentHost?.bounds.width ?? 0
        if leftWidth > 1 {
            leftDetailsBar?.setDockNarrow(leftWidth < threshold)
        }
        if rightWidth > 1 {
            rightDetailsBar?.setDockNarrow(rightWidth < threshold)
        }
    }

    // MARK: - Plan 09.4 · P0-4 · 底坞「焦点态」的唯一判据

    /// 某一槽位的目录卡底坞此刻是否该显示**焦点态**（44pt 主药丸 + ✦）。
    ///
    /// 缺陷现场（02/03/05/10–13 组真机）：焦点明明在新建卡 / 搜索卡 / 插件中心 / 预览卡上，
    /// 相邻目录卡却渲染着 44pt 完整焦点底坞 + 紫色 ✦。
    /// 根因：旧判据直接用 `each == activePaneSlot`，而工具卡聚焦时 `activePaneSlot`
    /// 仍残留某个文件容器槽位 —— 于是那张**并不在焦点**的目录卡误判为焦点，出现双焦点底坞。
    ///
    /// 正确判据（两条同时成立才聚焦）：
    ///   ① 当前窗口的焦点卡本身是**目录卡**（起始页 / 工具卡 / 预览卡都不是）；
    ///   ② 这个槽位正在渲染那张焦点卡（`containerSlot(forCardID:)` 精确匹配）。
    /// 任一条不成立 → 该槽位底坞一律态 1（28pt 非焦点小药丸）。
    func isDockSlotFocused(_ slot: Int) -> Bool {
        guard isCardDeckTakeoverOn else {
            // 非卡片流接管期（传统双栏）：焦点落在活动栏，行为与旧口径等价。
            return slot == activePaneSlot
        }
        guard let focusedCardID = cardDeck.focusedCardIDForQA else {
            return slot == activePaneSlot
        }
        // 焦点卡种类取**卡片模型**（权威且恒可用）—— 卡片视图的 cardKindForQA
        // 在首帧 / 刚切卡的瞬间可能还没 apply(model:) 完成，读它会误判成非目录卡。
        let focusedKind = cardDeck.cards.first(where: { $0.id == focusedCardID })?.kind
            ?? cardDeck.cardView(for: focusedCardID)?.cardKindForQA
        guard case .folder? = focusedKind else {
            // 焦点是起始页 / 设置 / 插件 / 查重 / 同步 / 任务 / 预览等工具卡 → 全部降级。
            return false
        }
        // 目录卡聚焦：焦点落在**它所属的那个面板**上。
        //
        // 这里刻意用「归属槽位」（slotFor）而不是「物理渲染槽位」（containerSlot）：
        //
        // · 底坞是**面板级**表面（leftDetailsBar / rightDetailsBar），D07 契约
        //   「焦点侧 44pt / 非焦点侧 28pt」与 FFShellLayoutTests / FFCardDeckV081Tests
        //   都按面板身份（side）断言；
        // · 物理容器会按可见顺序动态复用（handOffPaneContainers：第 i 张可见文件卡 →
        //   槽位 i），同屏多卡时「归属左栏的卡渲染在 1 号容器」是常态 —— 用 containerSlot
        //   会把焦点底坞亮到另一侧，真机上就是「点了左边卡、亮的却是右边底坞」。
        //
        // P0-4 要治的缺陷（工具卡聚焦时目录卡错显焦点态）由上面的「焦点卡必须是目录卡」
        // 守卫覆盖，与槽位寻址方式无关。
        let ownershipSlot = slotFor(tabID: focusedCardID) ?? activePaneSlot
        return ownershipSlot == slot
    }

    /// 底坞显隐（R1/T3 修）：判断依据是**这一侧的活动标签是不是文件**，不是「这一侧是不是焦点」。
    ///
    /// 旧实现用 `side == activePane && content.isFiles`：用户点右侧「设置」卡时，
    /// 左边文件卡因为不是焦点被藏掉、右边设置卡因为不是文件也被藏掉，于是整窗口底部空白。
    /// 现在非焦点的文件卡照样保留 40pt 药丸底坞，只做轻度视觉降权（alpha 0.88）。
    func updateDockVisibility() {
        // N03：三槽都刷（第三槽只在参与渲染时可见；未参与时它的底坞随容器一起隐藏）。
        let slot = activePaneSlot
        for each in [0, 1, 2] {
            // N08（2026-12-03）：底坞随容器走，而容器按可见槽位动态复用 —— 槽位 2 的容器
            // 可能正渲染左栏的标签。此时若按 tabsStore(slot: 2).active 判断，底坞会与
            // 它上方真正显示的卡片内容不符（工具卡却显示文件底坞，或反之）。
            // 先解析槽位当前绑定的标签，再取它的内容类型。
            let boundTab = (isCardDeckTakeoverOn ? boundTabID(slot: each) : nil)
                .flatMap { tabSession(for: $0) }
            let content = boundTab?.content ?? tabsStore(slot: each)?.active.content ?? .files
            let isFileCard = content.isFiles
            toolsHost(slot: each)?.isHidden = !isFileCard
            let details = detailsBar(slot: each)
            details?.isHidden = !isFileCard
            details?.alphaValue = isDockSlotFocused(each) ? 1.0 : 0.88
            // D07：非焦点侧底坞降到态 1（28pt 小药丸），焦点侧走态 2/3。
            // Plan 09.4 · P0-4：判据收口到 `isDockSlotFocused(_:)` —— 只看
            // 「焦点卡是不是目录卡、且这个槽位正在渲染它」，不再直接用 activePaneSlot。
            details?.setDockFocused(isDockSlotFocused(each))
        }
        syncDockMoveTargets()
    }

    /// N06（2026-12-02）：把「卡池里除自己以外的可写目录卡」推给每一槽的底坞。
    ///
    /// 旧实现只推左右两槽、且只给对侧一张卡；三栏 + 轨道堆叠后第三槽的
    /// 「移动到」永远是空的（`thirdDetailsBar` 从未被推送过），且同屏 5 张卡时
    /// 用户只能看到 1 个目标。现在按槽位遍历，目标来自卡池全量。
    /// setMoveTargets 内部做等值早退，可以放心高频调用。
    func syncDockMoveTargets() {
        for slot in [0, 1, 2] {
            detailsBar(slot: slot)?.setMoveTargets(dockMoveTargets(sourceSlot: slot))
        }
    }

    func updateActivePaneVisual() {
        // J01（2026-12-01）：彻底移除 FFPaneGlow 彩色阴影洗染。
        // 旧实现给活动面板容器挂一层强调色 layer 阴影，会把整张卡（含卡头与纸面）
        // 染成一层脏蓝灰，用户看到的「红框 / 脏边」即由此而来。
        // 焦点区分自此完全由 FFWorkspaceCardView 的 1pt 强调色描边 + 柔和外投影承担，
        // 卡头底色与纸面恒一致。FFPaneGlow 类型本身保留（apply 已是 no-op），
        // 但本函数不再调用它。
        // N03：第三栏不接管左右焦点描边（它在卡片流里靠卡壳描边表达焦点）。
        leftActiveBorder?.isHidden = activePaneSlot != 0
        rightActiveBorder?.isHidden = activePaneSlot != 1
        // D07：焦点切换必须立刻同步底坞态 —— 焦点侧 40pt 胶囊、非焦点侧 28pt 小药丸。
        // Plan 09.4 · P0-4：焦点是工具卡 / 起始页 / 预览卡时，visible 目录卡一律降到态 1。
        for each in [0, 1, 2] { detailsBar(slot: each)?.setDockFocused(isDockSlotFocused(each)) }
    }

    /// 单窗模式下真正「关掉」一个操作区：把它从分栏里移除（而不是只 isHidden）。
    ///
    /// 2026-10-18 #5：NSSplitView 的 arranged subview 只设 isHidden 时，本工程里
    /// 并没有被折叠——用户看到的是「两个操作区都在，窗口也没变小」。
    /// 移除 subview 是确定性的做法：不在分栏里就不可能占宽度。
    /// 重新显示时按左右顺序插回，并重建 holding priority。
    func setPaneVisible(_ visible: Bool, wrapper: NSView?) {
        guard let wrapper = wrapper, let split = paneSplitView else { return }
        if visible {
            wrapper.isHidden = false
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            if !split.arrangedSubviews.contains(wrapper) {
                // 可能残留在 split.subviews 但不参与排列；先彻底摘掉再按左右序插回。
                if wrapper.superview != nil {
                    split.removeArrangedSubview(wrapper)
                    wrapper.removeFromSuperview()
                }
                if wrapper === leftPaneWrapper {
                    split.insertArrangedSubview(wrapper, at: 0)
                } else {
                    split.addArrangedSubview(wrapper)
                }
            }
            // holding priority 按 subview 序号保存，重排后需重新设置
            for (index, subview) in split.arrangedSubviews.enumerated() {
                split.setHoldingPriority(index == 0 && split.arrangedSubviews.count > 1 ? .defaultLow : .defaultHigh,
                                         forSubviewAt: index)
            }
        } else {
            guard wrapper.superview != nil else { return }
            split.removeArrangedSubview(wrapper)
            wrapper.removeFromSuperview()
        }
    }

    func updateViewMode(side: PaneSide, mode: ViewMode) {
        let listView = side == .left ? leftFileListView : rightFileListView
        let gridView = side == .left ? leftFileGridView : rightFileGridView

        switch mode {
        case .list:
            // 活体验收缺陷修复（⌘2 焦点漂移）：先显示新视图，再把焦点从旧视图移出，
            // 最后才隐藏旧视图——顺序不可颠倒。若直接隐藏 firstResponder 所在的旧视图，
            // AppKit 会沿 keyViewLoop 把焦点漂移到「下一个」可见控件：左面板列表的
            // nextKeyView 是右面板搜索框（buildKeyViewLoops 链序），⌘2 切网格后焦点
            // 即落到右面板搜索框（蓝圈），键盘/视图操作从此打到另一面板。
            listView?.isHidden = false
            Self.moveFocusOff(window: window, from: gridView, to: listView?.keyFocusTarget)
            gridView?.isHidden = true
            listView?.reloadData()
        case .grid:
            gridView?.isHidden = false
            Self.moveFocusOff(window: window, from: listView, to: gridView?.keyFocusTarget)
            listView?.isHidden = true
            gridView?.reloadData()
        }
        // Wave2 P0-1：视图模式切换后重建 keyViewLoop（链尾落点在列表/网格间切换）
        buildKeyViewLoops()
        // 网格默认用户首启焦点须落在当前可见视图（审查 Important 1）
        refreshInitialFirstResponder()
    }

    /// 活体验收缺陷修复（⌘2 焦点漂移）：视图模式切换时把键盘焦点保持在原面板。
    /// 若键盘焦点在即将隐藏的旧文件视图（或其子视图）内，先转移到同面板新视图的
    /// 焦点落点，避免 AppKit 因 firstResponder 被隐藏而沿 keyViewLoop 漂移到另一面板
    /// 的首控件（右面板搜索框）。文本编辑中（field editor NSTextView）不打断。
    static func moveFocusOff(window: NSWindow?, from oldView: NSView?, to newTarget: NSView?) {
        guard let window = window, let oldView = oldView, let newTarget = newTarget else { return }
        guard shouldTransferFocus(firstResponder: window.firstResponder, from: oldView) else { return }
        window.makeFirstResponder(newTarget)
    }

    /// 焦点转移判定（纯函数，internal 供单元测试）：firstResponder 在旧视图（或其子视图）
    /// 内且非文本编辑中（field editor NSTextView）时需要转移。
    static func shouldTransferFocus(firstResponder: Any?, from oldView: NSView?) -> Bool {
        guard let oldView = oldView, let frView = firstResponder as? NSView else { return false }
        if firstResponder is NSTextView { return false }  // 文本编辑中（field editor）不转移
        return frView === oldView || frView.isDescendant(of: oldView)
    }

    func loadInitialDirectories() {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path

        // 接线设置项「启动时打开」（UserDefaults key "startup_location"）：
        // 0 = 上次打开的位置（已实现持久化）/ 1 = 主目录 / 2 = 桌面
        //
        // J1 兜底：路径必须真实存在才交给面板，否则首开是一屏「无法加载此文件夹」。
        // 原实现把 ~/Desktop 硬编码进去且不校验，设置项「上次位置」也只是注释里的
        // 「暂回退到桌面」。现在候选序列 = 设置 → 上次位置 → 桌面 → 主目录。
        let startupChoice = Defaults[.startupLocation]
        var leftStart = FFStartupPath.resolve(
            choice: startupChoice,
            lastLocation: Defaults[.lastLeftPath],
            home: homePath,
            isDirectory: FFStartupPath.isDirectoryOnDisk
        )
        var rightStart = FFStartupPath.resolveSecondary(
            lastLocation: Defaults[.lastRightPath],
            home: homePath,
            subdirectory: "Documents",
            isDirectory: FFStartupPath.isDirectoryOnDisk
        )
        // 测试宿主固定 /tmp：TCC 在每次重签后失效，若按用户上次路径（桌面/外置卷）
        // 加载，系统提示会阻塞 contentsOfDirectory 并楔死共享枚举队列。
        if MainWindowController.isRunningTests {
            leftStart = "/tmp"
            rightStart = "/tmp"
        }

        leftPaneViewModel.state.path = leftStart
        leftPaneViewModel.state.history = [leftStart]
        leftPaneViewModel.state.historyIndex = 0

        rightPaneViewModel.state.path = rightStart
        rightPaneViewModel.state.history = [rightStart]
        rightPaneViewModel.state.historyIndex = 0

        // 记住两侧当前目录，供下次启动还原。
        // XCTest 会创建真实 MainWindowController，测试专用环境不得污染用户的首启路径。
        if !MainWindowController.isRunningTests {
            // M03：写回改走强类型 Defaults（键名 last_left_path / last_right_path 与旧 UserDefaults 逐字相同）。
            let persisters: [(PaneViewModel, (String) -> Void)] = [
                (leftPaneViewModel, { Defaults[.lastLeftPath] = $0 }),
                (rightPaneViewModel, { Defaults[.lastRightPath] = $0 }),
            ]
            for (vm, persist) in persisters {
                // B3 I6：智能文件夹的 `path` 是 `.savedSearch` 文件，记住它会在下次启动时
                // 直接打开一个「目录不存在」的文件路径；只持久化真实目录。
                vm.$state
                    .removeDuplicates { lhs, rhs in
                        lhs.path == rhs.path && lhs.isSmartFolder == rhs.isSmartFolder
                    }
                    .sink { state in
                        guard let path = SmartFolderActionPolicy.directoryPath(
                            state.path, isSmartFolder: state.isSmartFolder),
                            !path.isEmpty else { return }
                        persist(path)
                    }
                    .store(in: &cancellables)
            }
        }

        // 接线设置项「默认视图」（UserDefaults key "default_view_mode"）：
        // "list"（默认）= 列表；"grid" = 网格。启动时按设置初始化左右面板视图模式。
        let viewModeStr = Defaults[.defaultViewMode]
        let initialMode: ViewMode = (viewModeStr == "grid") ? .grid : .list
        leftPaneViewModel.setViewMode(initialMode)
        rightPaneViewModel.setViewMode(initialMode)
        updateViewMode(side: .left, mode: initialMode)
        updateViewMode(side: .right, mode: initialMode)
        // 网格默认用户首启焦点须落在当前可见视图（审查 Important 1）：
        // 首启按「默认视图」设置切到网格时，初始焦点改挂当前可见视图的落点
        refreshInitialFirstResponder()

        // 权限集中请求完成后再刷新两侧面板：
        // 直接 refresh 会让目录列举撞上 TCC 授权对话框（系统调用阻塞 → 10s 后误报超时），
        // 而且用户体感是「每打开一个文件夹被问一次」。
        // 先立即加载：未受 TCC 保护的目录（如 /tmp）不必等权限门。
        // 权限门并行进行；若初始加载因权限失败或目录为空，授权完成后再重试一次。
        leftPaneViewModel.refresh()
        rightPaneViewModel.refresh()
        // 测试宿主不触发权限门：系统 TCC 弹窗无法自动应答，会阻塞枚举。
        if !MainWindowController.isRunningTests {
            FFPermissionGate.shared.prepareBeforeInitialLoad(window: window) { [weak self] in
                guard let self = self else { return }
                func needsRetry(_ vm: PaneViewModel) -> Bool {
                    !vm.state.isLoading && (vm.state.error != nil || vm.state.files.isEmpty)
                }
                if needsRetry(self.leftPaneViewModel) {
                    self.leftPaneViewModel.refresh()
                }
                if needsRetry(self.rightPaneViewModel) {
                    self.rightPaneViewModel.refresh()
                }
            }
        }
    }


    // MARK-BRIDGE: 以下来自原 MainWindowController.swift 3879-4129 行
    // MARK: - Actions

    func handleDoubleClick(_ entry: FileEntry, side: PaneSide) {
        if entry.isDirectory {
            let vm = side == .left ? leftPaneViewModel : rightPaneViewModel
            vm.navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    /// v0.7.4 修复 4：文件内容变更（重命名等）后刷新详情栏。
    /// 详情栏显示选中文件的名称/路径，重命名后若不刷新会残留旧名字。
    /// 通知携带目录路径，据此确定受影响的面板，用其 viewModel.selectedFiles 首项刷新详情栏。
    @objc func handleFileContentChanged(_ notification: Notification) {
        let changedPath = (notification.userInfo?["path"] as? String) ?? ""
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // 更新受影响面板（左/右）的详情栏。目录匹配的面板数据已刷新（refresh 或重载），
            // selectedFiles 中旧路径条目已在 renameFile 中更新为新路径（修复 2）。
            // N03：按槽位刷新（第三栏的详情栏也要跟上，此前只处理左右两槽）。
            for slot in [0, 1, 2] {
                let vm = self.viewModel(slot: slot)
                if changedPath == vm.currentPath {
                    self.detailsBar(slot: slot)?.update(with: vm.selectedFiles)
                }
            }
        }
    }

    /// 详情栏跟随模型层选中态：移动/删除等程序化变更不会走视图选择回调，
    /// 只有订阅 $state 才能保证选中项消失时详情栏同步清空。
    func bindDetailsBarsToSelection() {
        // N03：三槽统一接线（第三栏的详情栏与预览联动此前完全没接）。
        for slot in [0, 1, 2] {
            viewModel(slot: slot).$state.map(\.selectedFiles).removeDuplicates()
                .sink { [weak self] files in
                    self?.detailsBar(slot: slot)?.update(with: files)
                    // J03②：程序化选中（←→ 切图 / 胶片条点击反向同步）也要带动预览换图。
                    self?.refreshPreviewForSelection(slot: slot, files: files)
                }
                .store(in: &cancellables)
        }
    }

    /// J03③：胶片条 / ←→ 换图后反向同步源列表选中行。
    /// 预览标签可能落在任一栏，按「哪一栏有预览工具标签」定位源面板。
    func bindPreviewFilmstripSelection() {
        FFPreviewToolPage.shared.onRequestSelectPath = { [weak self] path in
            guard let self else { return }
            // 源面板 = 发起预览的那一栏（预览标签本身落在另一栏，不能拿它当依据）。
            let side: PaneSide
            if let source = self.previewSourceSide {
                side = source
            } else if let right = self.rightTabsStore,
                      right.tabs.contains(where: { $0.toolID == .preview }) {
                side = .right
            } else if let left = self.leftTabsStore,
                      left.tabs.contains(where: { $0.toolID == .preview }) {
                side = .left
            } else {
                return
            }
            // J03③ 治本：selectByPath 只在该 VM 的 state.files 里找条目，而接管期容器
            // 换绑会把 VM 换成另一张卡的会话（files 为空/整个换掉），于是合法路径查不到、
            // 静默 return —— 实测「点胶片条换了图，源列表选中不动」。改为先用发起预览时
            // 钉住的快照定位条目，再退到当前 VM；拿到条目就直接 selectFile。
            let entry = self.previewPlaylist.first { $0.path == path }
                ?? self.viewModel(for: side).files.first { $0.path == path }
            if let entry {
                self.viewModel(for: side).selectFile(entry)
            } else {
                self.viewModel(for: side).selectByPath(path)
            }
            let isGrid = self.viewModel(for: side).state.viewMode == .grid
            if isGrid {
                _ = (side == .left ? self.leftFileGridView : self.rightFileGridView)?.selectPath(path)
            } else {
                _ = (side == .left ? self.leftFileListView : self.rightFileListView)?.selectPath(path)
            }
        }
    }

    func handleSelectionChanged(side: PaneSide, files: [FileEntry]) {
        // 防抖: 取消上一次未完成的选中变更 UI 更新，防止快速连续点击不同文件时
        // 多次 layout 触发窗口跳动。将详情栏更新推迟到下一个 runloop，确保
        // NSTableView 的选中态渲染完成后再更新详情栏，避免布局冲突。
        selectionChangeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // J03②：预览卡片开着时不关它，就地换成新选中的文件（无闪烁）。
            // 放在详情栏之前 —— 换图比详情栏刷新更该抢先，避免大图加载把选中反馈拖慢。
            self.refreshPreviewForSelection(side: side, files: files)
            guard let detailsBar = side == .left ? self.leftDetailsBar : self.rightDetailsBar else { return }
            // v0.7.4 修订: 传入完整选中数组，详情栏自行区分单选/多选/未选
            detailsBar.update(with: files)
        }
        selectionChangeWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    // MARK: - J03 预览联动

    /// J03②：源列表选中变化时，若预览卡片正开着就就地换文件。
    /// 只换内容不重开标签、不动焦点，所以可以在列表里连续 ↑↓ 一路看下去。
    func refreshPreviewForSelection(side: PaneSide, files: [FileEntry]) {
        let page = FFPreviewToolPage.shared
        guard page.isAttached else { return }
        guard let target = files.first(where: { !$0.isDirectory }) else { return }
        // M01A 治本：可切换集合优先取「调用方给的这次选中所在列表」。
        // 接管期左右容器会按可见槽位动态换绑，`viewModel(for: side)` 可能刚被
        // `restoreSession` 换成另一张卡的会话（异步目录加载尚未回填，files 为空），
        // 旧实现拿它当唯一真源会把合法选中判成「不在当前目录」而整段跳过，
        // 表现为「预览开着却怎么切选中都不换图」。
        let injected = files.filter { !$0.isDirectory }.map { $0.path }
        let vmPaths = viewModel(for: side).files.filter { !$0.isDirectory }.map { $0.path }
        // 优先级：① 调用方给了多项（多选/整目录快照）→ 直接用；
        // ② 面板 VM 里有这个文件 → 用 VM 的整目录（胶片条顺序与列表一致）；
        // ③ VM 被换绑清空时，退回预览页自己上一次的全集 —— 保住已挂出的胶片条，
        //    否则每次单选都会把胶片条拆掉（实测 XCTUnwrap 胶片条为 nil）。
        let paths: [String]
        if injected.count > 1 {
            paths = injected
        } else if vmPaths.contains(target.path) {
            paths = vmPaths
        } else if page.currentFiles.contains(target.path) {
            paths = page.currentFiles
        } else {
            paths = injected
        }
        guard paths.contains(target.path) else { return }
        page.display(path: target.path, files: paths)
    }

    /// J03①：预览卡片打开时，空格 / Esc 关闭它并把 firstResponder 还给源文件夹列表。
    /// 返回 true 表示事件已被消费（调用方 return nil，不再往下发）。
    func handlePreviewDismissKey(_ event: NSEvent) -> Bool {
        let page = FFPreviewToolPage.shared
        guard page.isAttached else { return false }
        // Esc 恒可关闭；空格只在「焦点不在可编辑文本里」时才当关闭键 ——
        // 上面的 NSTextView / editable NSTextField 已提前放行，这里再挡一次
        // 编辑器卡片里的 NSTextView 子类（STTextView）以外的输入控件。
        let isEscape = event.keyCode == 53
        let isSpace = ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event)
        guard isEscape || isSpace else { return false }
        // 焦点在预览卡片内部的文本输入（编辑器正文 / 卡片里的输入框）时不拦。
        if let fr = window?.firstResponder as? NSView, let previewView = page.view,
           fr.isDescendant(of: previewView) {
            if fr is NSTextView { return false }
            if let tf = fr as? NSTextField, tf.isEditable { return false }
        }
        let side = activePane
        page.closeAndDetach()
        closePreviewTabIfPresent(side: side)
        restoreFilePaneFocus(side: side)
        return true
    }

    // MARK: - M02 预览卡片方向键接管

    /// M02：预览卡片打开时接管方向键。
    /// ←/→ 在胶片条里前后换图；↑/↓ 驱动源文件夹列表上下换选中（预览就地跟随）。
    /// 返回 true 表示事件已被消费（调用方 return nil，不再往下发）。
    func handlePreviewNavigationKey(_ event: NSEvent) -> Bool {
        let page = FFPreviewToolPage.shared
        guard page.isAttached else { return false }
        // 带任何修饰键一律放行：⌘↑ / ⇧↓ 之类的系统或应用快捷键不该被预览吞掉。
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard modifiers.isEmpty else { return false }
        // 焦点在预览卡片内部的文本输入（编辑器正文 / 卡片里的输入框）时不拦。
        if let fr = window?.firstResponder as? NSView, let previewView = page.view,
           fr.isDescendant(of: previewView) {
            if fr is NSTextView { return false }
            if let tf = fr as? NSTextField, tf.isEditable { return false }
        }
        switch event.keyCode {
        case 123:  // ←
            return page.stepImage(-1)
        case 124:  // →
            return page.stepImage(1)
        case 126:  // ↑
            return stepPreviewSourceSelection(delta: -1)
        case 125:  // ↓
            return stepPreviewSourceSelection(delta: 1)
        default:
            return false
        }
    }

    /// ↑/↓ 的落点：把源面板（发起预览的那一栏）的选中往前/往后挪一项，预览就地跟随。
    /// 只挪选中不重开标签、不动焦点，所以可以一路 ↑↓ 连续看下去。
    private func stepPreviewSourceSelection(delta: Int) -> Bool {
        let side = previewSourceSide ?? activePane
        let vm = viewModel(for: side)
        // 接管期 viewModel(for: side) 会被 handOff 换绑到别的卡（files 为空），
        // 此时退回发起预览那一刻固定下来的 playlist —— 它与胶片条同源，
        // 也正是用户眼里「我刚在看的那批文件」。
        let files = vm.files.isEmpty ? previewPlaylist : vm.files
        guard !files.isEmpty else { return false }
        // 以面板当前选中为锚；没有选中（或选中已不在当前目录）时从预览当前图反查。
        let anchorPath = vm.selectedFiles.first?.path ?? FFPreviewToolPage.shared.currentPath
        let currentIndex = files.firstIndex(where: { $0.path == anchorPath }) ?? -1
        let next: Int
        if currentIndex < 0 {
            next = delta > 0 ? 0 : files.count - 1
        } else {
            next = currentIndex + delta
        }
        // 到顶/到底：仍然消费事件 —— 预览卡片正开着时方向键归它管辖，
        // 放行会让事件漏给响应链去动别的列表，出现「按 ↑ 预览不动、别处却动了」。
        guard files.indices.contains(next) else { return true }
        let entry = files[next]
        vm.selectFile(entry)
        // VM 的选中变化不会自动回写列表选中行（updatePaneUI 只在 state 变化时 reload），
        // 所以这里显式把视图层选中跟上，否则列表高亮会停在旧行。
        if vm.state.viewMode == .grid {
            _ = (side == .left ? leftFileGridView : rightFileGridView)?.selectPath(entry.path)
        } else {
            _ = (side == .left ? leftFileListView : rightFileListView)?.selectPath(entry.path)
        }
        // 直接就地刷新预览：handleSelectionChanged 走防抖 + 详情栏刷新，
        // 连按 ↑↓ 时会把换图拖到下一轮 runloop，手感发滞。
        refreshPreviewForSelection(side: side, files: [entry])
        return true
    }

    /// 关掉承载预览的工具标签（没有就什么都不做）。
    private func closePreviewTabIfPresent(side: PaneSide) {
        guard let store = tabsStore(for: side),
              let index = store.tabs.firstIndex(where: { $0.toolID == .preview }) else { return }
        if store.count <= 1 {
            // 只剩预览这一个标签时 PaneTabsStore 拒绝关闭，退回一个文件标签更合理。
            let path = viewModel(for: side).currentPath
            var state = PaneState()
            state.path = path.isEmpty ? NSHomeDirectory() : path
            state.history = [state.path]
            state.historyIndex = 0
            var session = PaneTabSession(state: state)
            session.content = .files
            store.replaceAll([session], activeIndex: 0)
            loadActiveTab(side: side)
        } else {
            closeTab(side: side, index: index)
        }
    }

    /// 把焦点还给源文件夹列表 / 网格（跟随该面板当前的视图模式）。
    private func restoreFilePaneFocus(side: PaneSide) {
        let isGrid = viewModel(for: side).state.viewMode == .grid
        let target: NSView? = isGrid
            ? (side == .left ? leftFileGridView : rightFileGridView)?.keyFocusTarget
            : (side == .left ? leftFileListView : rightFileListView)?.keyFocusTarget
        if let target { window?.makeFirstResponder(target) }
    }

    func activatePane(_ side: PaneSide) {
        let previous = activePane
        activePane = side
        // 2026-10-24 工具模块：切换活动面板自动回详情
        if previous != side {
            leftToolsModule?.closeIfActivePaneChanged()
            rightToolsModule?.closeIfActivePaneChanged()
        }
        updateActivePaneVisual()
        updateDockVisibility()
        // 单窗模式下切换活动面板 = 切换可见侧（applyPaneMode 会暂停被隐藏侧的查询）。
        if isSinglePaneMode {
            applyPaneMode()
            resumeSmartFolderQueryIfVisible(side: side)
        }
        // Wave2 P0-2：激活面板时同步键盘焦点到对应面板的列表/网格，消除
        // 「焦点面板 ≠ activePane」双真值源（menu 审计 §15：菜单操作按 activePane 执行，
        // 键盘按 firstResponder 分派，二者不一致时操作打到另一面板）
        syncKeyboardFocusWithActivePane(side)
        // Wave2 P0-4（多窗口）：通知携带本窗口身份（object），其他窗口的侧边栏据此忽略
        NotificationCenter.default.post(name: .paneDidActivate, object: window, userInfo: ["side": side == .left ? "left" : "right"])
        // 任务 F11-8: 切换活动面板时同步侧边栏标签高亮（显示新活动面板的 tagFilter）
        let vm = side == .left ? leftPaneViewModel : rightPaneViewModel
        NotificationCenter.default.post(
            name: .paneTagFilterChanged, object: window,
            userInfo: ["tagFilter": vm.state.tagFilter as Any,
                       "tagFilters": vm.state.tagFilters]
        )
        sidebarView.refreshToolPageContext()
    }

    /// Wave2 P0-2：把键盘焦点同步到指定面板的列表/网格（按当前视图模式）。
    /// - 文本编辑中（field editor / 可编辑文本框）不打断——搜索框输入、内联重命名不受点击影响；
    /// - 焦点已属于目标面板的文件视图时不动（避免无谓的 firstResponder 抖动）；
    /// - 其余情况（焦点在另一面板/侧边栏/窗口本身）转移到目标面板，保证「点哪面板，⌘C 等文件
    ///   操作作用于哪面板」。
    /// H02：单一焦点真源的第 ⑤ 步（键盘焦点），供 `applyCardFocus` 复用，故去掉 private。
    func syncKeyboardFocusWithActivePane(_ side: PaneSide) {
        guard let window = window else { return }
        let fr = window.firstResponder
        if fr is NSTextView { return }  // 文本编辑中（field editor）
        if let tf = fr as? NSTextField, tf.isEditable { return }
        // 目标面板当前视图模式的焦点落点（分支取值避免可选类型提升后成员解析失败）
        let isGrid = (side == .left ? leftPaneViewModel : rightPaneViewModel).state.viewMode == .grid
        let target: NSView?
        let currentPane: NSView?
        if isGrid {
            target = (side == .left ? leftFileGridView : rightFileGridView)?.keyFocusTarget
            currentPane = side == .left ? leftFileGridView : rightFileGridView
        } else {
            target = (side == .left ? leftFileListView : rightFileListView)?.keyFocusTarget
            currentPane = side == .left ? leftFileListView : rightFileListView
        }
        guard let target = target else { return }
        // 焦点已在目标面板的文件视图（或其子视图）内则无需转移
        if let frView = fr as? NSView,
           let focusedPane = filePaneView(for: frView),
           focusedPane === currentPane {
            return
        }
        window.makeFirstResponder(target)
    }

    /// 判断侧边栏通知发送者是否属于本窗口（活体缺陷：发送者是侧边栏内部
    /// 数据源/outlineView 视图——数据源对象非 NSView 无法走视图树判定；
    /// 设备浮层 outlineView 挂在 mainContainer 也不在 sidebarView 子树内。
    /// 归属判定以「发送者所属 NSWindow === 本窗口」为准，未挂窗时退回视图树判定）
    private func isOwnSidebarNotification(_ notification: Notification) -> Bool {
        guard let source = notification.object as? NSView else {
            return notification.object == nil // 旧 poster 兼容
        }
        if source === sidebarView { return true }
        if let sourceWindow = source.window {
            return sourceWindow === window
        }
        var current: NSView? = source
        while let view = current {
            if view === sidebarView { return true }
            current = view.superview
        }
        return false
    }

    /// 强调色变更 → 三处选中态即时重绘（列表 / 网格 / 侧栏统一取 FFAccent）
    @objc func handleAccentColorChanged(_ notification: Notification) {
        sidebarView.needsDisplay = true
        sidebarView.refreshSelectionAppearance()
        leftFileListView?.refreshAppearance()
        rightFileListView?.refreshAppearance()
        leftFileGridView?.refreshAppearance()
        rightFileGridView?.refreshAppearance()
        // 活动面板微光跟随统一强调色。
        leftActiveBorder?.ringColor = FFAccent.current
        rightActiveBorder?.ringColor = FFAccent.current
        updateActivePaneVisual()
    }

    /// N06：Liquid Glass 档位切换后的全应用重绘。
    ///
    /// 为什么必须显式重建：玻璃全部挂在 SwiftUI 宿主（`NSHostingView`）里，rootView 是
    /// 每次重建的**值**，档位存在 UserDefaults 时 SwiftUI 不会自己重新求值。
    /// 只重建「顶栏簇 + 三槽底坞」这一批真正持有玻璃的宿主即可，
    /// 其余 AppKit 视图（列表、侧栏）没有玻璃，重绘它们纯属浪费。
    @objc func handleLiquidGlassStyleChanged(_ notification: Notification) {
        globalTopBar?.refreshGlassTone()
        for slot in 0..<3 {
            detailsBar(slot: slot)?.syncUnifiedModel()
        }
        refreshPillRail()
    }

    @objc func handleSidebarDirectorySelected(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口侧边栏发出的选择。发送者可能是
        // SidebarView 自身或其内部数据源（收藏/设备 outlineView 的 dataSource），
        // 用视图树归属判定（isOwnSidebarNotification），避免误杀本窗口导航
        guard isOwnSidebarNotification(notification) else { return }
        guard let entry = (notification.userInfo?["entry"] as? FileEntry) ?? (notification.object as? FileEntry) else { return }
        navigateFromSidebar(to: entry)
    }

    /// B05（Plan 08 · M4 · P0 事故）：侧栏点收藏夹 / 磁盘卷 / 废纸篓的唯一落点。
    ///
    /// 旧实现无条件 `activePaneViewModel.navigate(to:)`。当焦点卡是工具卡（设置 / 插件中心 /
    /// 目录同步 / 独立搜索 / 标签管理 / 起始页）时，那只是一个隐藏的 PaneViewModel ——
    /// 屏幕上什么都不变，用户看到的就是「点了毫无反应」。
    /// 现在按焦点卡种类分流，保证任何状态下点侧栏都能立刻看到对应目录：
    ///   1) 焦点是目录卡 → 按**渲染容器槽位**导航它（不再按 activePane 猜）；
    ///   2) 焦点是起始页 → 就地换成该目录卡；
    ///   3) 焦点是别的工具卡 → 已有同路径目录卡就聚焦它，否则在活动槽位新开一张。
    /// 卡片接管关闭（传统双栏）时行为完全不变。
    private func navigateFromSidebar(to entry: FileEntry) {
        guard isCardDeckTakeoverOn else {
            let vm = activePane == .left ? leftPaneViewModel : rightPaneViewModel
            vm.navigate(to: entry.path)
            return
        }
        let content = focusedCardContent()
        if content?.isNewCard == true {
            // 起始页：就地换成这个目录的目录卡（与「新建卡片」里选中「常用位置」同一条路径）。
            openNewCardTarget(folderURL: URL(fileURLWithPath: entry.path))
            return
        }
        if content?.isFiles == true {
            // 目录卡：导航它此刻**真正占据**的那个容器槽位（不再按 activePane 猜）。
            if let cardID = boundTabID(slot: activePaneSlot),
               let slot = containerSlot(forCardID: cardID) {
                viewModel(slot: slot).navigate(to: entry.path)
                refreshAllTitleHeaders()
                refreshPillRail()
                syncSidebarFocus()
                return
            }
        }
        // 工具卡 / 搜索卡挡在焦点上，或目录卡解析不到容器：先找同路径目录卡，否则新开一张。
        fallthroughToOpenFolder(entry)
    }

    /// 工具卡 / 搜索卡挡在焦点上时的兜底：先找同路径目录卡，找不到就新开一张。
    private func fallthroughToOpenFolder(_ entry: FileEntry) {
        if focusFolderCard(path: entry.path) { return }
        openFolderCard(focusing: entry.path)
    }

    /// 任务中心「定位」的落点（R4-24）：把活动面板带到任务对象上——
    /// 目录直接进入，文件进入父目录并选中它。
    func revealTaskLocation(path: String) {
        window?.makeKeyAndOrderFront(nil)
        var isDir = ObjCBool(false)
        let isDirectory = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            && isDir.boolValue
        if isDirectory {
            activePaneViewModel.navigate(to: path)
        } else {
            activePaneViewModel.navigate(to: (path as NSString).deletingLastPathComponent,
                                         selecting: path)
        }
    }

    // MARK: - v0.8.0 P1：收藏右键菜单的窗口级动作

    /// 在新标签页中打开收藏目录
    @objc func handleSidebarOpenInNewTab(_ notification: Notification) {
        guard isOwnSidebarNotification(notification),
              let path = notification.userInfo?["path"] as? String else { return }
        openDirectoryInNewWindow(path: path, asTab: true)
    }

    /// 在新窗口中打开收藏目录
    @objc func handleSidebarOpenInNewWindow(_ notification: Notification) {
        guard isOwnSidebarNotification(notification),
              let path = notification.userInfo?["path"] as? String else { return }
        openDirectoryInNewWindow(path: path, asTab: false)
    }

    /// 显示收藏目录的「简介」窗口
    @objc func handleSidebarShowFavoriteInfo(_ notification: Notification) {
        guard isOwnSidebarNotification(notification),
              let path = notification.userInfo?["path"] as? String else { return }
        showFileInfo(forPath: path)
    }

    /// 新建窗口并在左面板导航到指定目录；`asTab` 为真时并入当前窗口的标签页。
    ///
    /// 窗口创建/持有归 MainWindowController（AppDelegate.extras 强引用），
    /// SidebarView 仅发意图通知，不直接建窗——保持多窗口簿记单点。
    private func openDirectoryInNewWindow(path: String, asTab: Bool) {
        // #7：新标签页 = 当前活动面板新增一个标签，不再使用系统窗口标签
        if asTab {
            newTab(in: activePane, path: path)
            return
        }
        let controller = MainWindowController()
        if let reference = window {
            let origin = reference.frame.origin
            controller.window?.setFrameOrigin(NSPoint(x: origin.x + 28, y: origin.y - 28))
        }
        (NSApp.delegate as? AppDelegate)?.registerWindowController(controller)
        controller.showWindow(nil)
        controller.leftPaneViewModel.navigate(to: path)

        guard asTab, let host = window, host.tabbingMode != .disallowed,
              let newWindow = controller.window else { return }
        // 标签页合并要求两窗口 tabbingIdentifier 一致
        if host.tabbingIdentifier.isEmpty {
            host.tabbingIdentifier = "FlowFinderMain"
        }
        newWindow.tabbingIdentifier = host.tabbingIdentifier
        host.addTabbedWindow(newWindow, ordered: .above)
        newWindow.makeKeyAndOrderFront(nil)
    }

    /// 任务 F11-8: 处理侧边栏标签点击，设置当前活动面板的标签筛选（问题3）。
    /// - 点击标签 -> 筛选当前面板，仅显示含该标签的文件
    /// - 再次点击同一标签 -> 取消筛选（setTagFilter 内部判断）
    /// 筛选状态变化后发布 paneTagFilterChanged 通知，侧边栏据此高亮对应标签
    @objc func handleSidebarTagSelected(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口侧边栏发出的标签点击（object=SidebarView 实例；
        // object 为 nil 时兼容旧 poster）。避免 A 窗口点击标签筛选 B 窗口面板。
        guard isOwnSidebarNotification(notification) || (notification.object is Tag) else { return }
        guard let tag = (notification.userInfo?["tag"] as? Tag) ?? (notification.object as? Tag) else { return }
        let additive = notification.userInfo?["additive"] as? Bool ?? false
        let vm = activePane == .left ? leftPaneViewModel : rightPaneViewModel
        vm.toggleTagFilter(tag, additive: additive)
        // 发布通知让侧边栏更新标签高亮。观察方（SidebarView）按 object as? NSWindow
        // 过滤他窗口，必须携带本窗口对象（round-2 复核：object: self 对 NSWindow
        // 转型失败会被观察方跳过过滤，跨窗口高亮串扰依旧）
        NotificationCenter.default.post(
            name: .paneTagFilterChanged, object: window,
            userInfo: ["tagFilter": vm.state.tagFilter as Any,
                       "tagFilters": vm.state.tagFilters]
        )
    }
}
