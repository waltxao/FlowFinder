//
//  MainWindowController+FileOps.swift
//  FlowFinder — L1-A 第二批拆分：域3 文件操作+事件（§5.16 批次2）
//

import AppKit
import QuickLook
import Quartz
import Foundation

// MARK: - 域3 · 文件操作与事件（自 MainWindowController.swift 渐进搬移，纪律同 §5.16a）
extension MainWindowController {

    // MARK: - B3 Task 8：规则运行提示与撤销

    /// C2：标签管理「全部规则 → 立即运行」的上下文（当前栏路径 + 未过滤文件）。
    /// 上下文只在这里组装，规则视图通过注入的 provider 取用，不自行反查窗口。
    func tagRulesRunContext(for side: PaneSide) -> TagRulesRunContext? {
        tagRulesRunContext(slot: slot(for: side))
    }

    /// 槽位版：第三栏与卡片自带宿主都按槽位取上下文（P01）。
    func tagRulesRunContext(slot: Int) -> TagRulesRunContext? {
        let viewModel = viewModel(slot: slot)
        let path = viewModel.currentPath
        guard !path.isEmpty else { return nil }
        return TagRulesRunContext(folder: path, entries: viewModel.unfilteredFiles)
    }

    @objc private func handleTagRulesDidApply(_ note: Notification) {
        guard let runID = note.userInfo?["runID"] as? UUID,
              let count = note.userInfo?["count"] as? Int else { return }
        // 多窗口：只提示与当前打开目录相关的运行（手动运行不相关目录时不打扰）。
        let folder = note.userInfo?["folder"] as? String ?? ""
        let leftMatches = !folder.isEmpty && leftPaneViewModel.currentPath == folder
        let rightMatches = !folder.isEmpty && rightPaneViewModel.currentPath == folder
        guard folder.isEmpty || leftMatches || rightMatches else { return }
        let side: PaneSide
        if leftMatches && rightMatches {
            side = activePane
        } else if leftMatches {
            side = .left
        } else if rightMatches {
            side = .right
        } else {
            side = activePane
        }
        // 规则写入了标签缓存，但文件视图不会因 FileTagsDidChange 自动重绘：显式刷新。
        if leftMatches {
            leftFileListView?.reloadData()
            leftFileGridView?.reloadData()
        }
        if rightMatches {
            rightFileListView?.reloadData()
            rightFileGridView?.reloadData()
        }
        showTagRuleToast(runID: runID, count: count, side: side)
    }

    /// C1：目录过大跳过自动运行。仅当本窗口正打开该目录时提示；
    /// 通知已由服务端按目录 ~10s 去重。
    /// Task 9 残留 1：可撤销 toast 正在显示时排队，绝不顶掉「撤销」入口。
    @objc private func handleTagRulesDidSkip(_ note: Notification) {
        guard let folder = note.userInfo?["folder"] as? String,
              let count = note.userInfo?["count"] as? Int, !folder.isEmpty else { return }
        let leftMatches = leftPaneViewModel.currentPath == folder
        let rightMatches = rightPaneViewModel.currentPath == folder
        guard leftMatches || rightMatches else { return }
        let side: PaneSide
        if leftMatches && rightMatches {
            side = activePane
        } else if leftMatches {
            side = .left
        } else {
            side = .right
        }
        guard skipNoticeGate.receive(count: count, applyToastVisible: isTagRuleApplyToastVisible) else {
            pendingSkipToastSide = side
            return
        }
        showTagRuleSkipToast(count: count, side: side)
    }

    /// 当前是否有「已按规则更新 N 项 · 撤销」toast 正在显示。
    private var isTagRuleApplyToastVisible: Bool {
        guard let toast = tagRuleToast, !toast.isHidden, toast.mode == .applied,
              tagRuleToastRunID != nil else { return false }
        return true
    }

    private func flushPendingSkipToastIfNeeded() {
        guard let count = skipNoticeGate.takePending() else { return }
        let side = pendingSkipToastSide ?? activePane
        pendingSkipToastSide = nil
        showTagRuleSkipToast(count: count, side: side)
    }

    private func showTagRuleToast(runID: UUID, count: Int, side: PaneSide) {
        guard let toast = prepareTagRuleToast(side: side) else { return }
        tagRuleToastRunID = runID
        toast.configure(count: count)
        scheduleTagRuleToastHide()
    }

    private func showTagRuleSkipToast(count: Int, side: PaneSide) {
        guard let toast = prepareTagRuleToast(side: side) else { return }
        tagRuleToastRunID = nil
        toast.configureSkipped(count: count)
        scheduleTagRuleToastHide()
    }

    /// 复用/创建 toast 并挂到对应栏顶部；调用方负责配置内容。
    private func prepareTagRuleToast(side: PaneSide) -> FFTagRuleToast? {
        let wrapper = paneWrapper(for: side)
        guard let host = (wrapper?.isHidden == false ? wrapper : nil) ?? window?.contentView else {
            return nil
        }
        tagRuleToastHideWork?.cancel()

        let toast: FFTagRuleToast
        if let existing = tagRuleToast {
            toast = existing
            if toast.superview !== host {
                toast.removeFromSuperview()
                host.addSubview(toast)
                installTagRuleToastConstraints(toast, in: host)
            }
        } else {
            let created = FFTagRuleToast()
            created.onUndo = { [weak self] in self?.undoTagRuleRunFromToast() }
            created.onOpenRules = { [weak self] in self?.openTagRulesForManualRun() }
            host.addSubview(created)
            installTagRuleToastConstraints(created, in: host)
            tagRuleToast = created
            toast = created
        }
        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.isHidden = false
        toast.alphaValue = 1
        return toast
    }

    private func scheduleTagRuleToastHide() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.tagRuleToast?.isHidden = true
            self.tagRuleToastHideWork = nil
            // 排队中的超限提示在可撤销 toast 消失后再显示。
            self.flushPendingSkipToastIfNeeded()
        }
        tagRuleToastHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    /// 立即收起 toast（撤销/跳转时），并把排队中的超限提示放出来。
    private func hideTagRuleToastAndFlushPending() {
        tagRuleToastHideWork?.cancel()
        tagRuleToastHideWork = nil
        tagRuleToast?.isHidden = true
        flushPendingSkipToastIfNeeded()
    }

    /// 超限 toast 的「查看规则」：跳到标签管理 → 全部规则，用户可在那里立即运行。
    private func openTagRulesForManualRun() {
        hideTagRuleToastAndFlushPending()
        FFTagManagerToolPage.shared.pendingSection = .rules
        _ = AppCoordinator.shared.openTool(.tagManager, in: self)
    }

    private func installTagRuleToastConstraints(_ toast: FFTagRuleToast, in host: NSView) {
        toast.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            toast.topAnchor.constraint(equalTo: host.topAnchor, constant: 12),
            toast.heightAnchor.constraint(equalToConstant: FFTagRuleToast.preferredHeight),
            toast.widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -24),
        ])
    }

    private func undoTagRuleRunFromToast() {
        guard let runID = tagRuleToastRunID else { return }
        hideTagRuleToastAndFlushPending()
        // 撤销逐项写 xattr，不能卡主线程。
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = TagRuleService.shared.undo(runID: runID)
            DispatchQueue.main.async {
                self?.presentTagRuleUndoResult(result)
            }
        }
    }

    private func presentTagRuleUndoResult(_ result: TagUndoResult) {
        // 撤销改写了 xattr；文件视图不监听 FileTagsDidChange，统一按展示刷新。
        NotificationCenter.default.post(name: .refreshFileTags, object: nil)
        switch TagRuleUndoPresentation.action(for: result) {
        case .dismiss:
            break
        case .showConflicts(let skips):
            FFTagUndoConflictSheet.present(skips: skips, from: window)
        case .showError(let message):
            let alert = NSAlert()
            alert.messageText = "无法撤销"
            alert.informativeText = message
            if let window {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }
    }

    // MARK: - B3 Task 9：外部改名提示 / SMB 会话提示 / 标签变更刷新

    /// FSEvents 批次检测到「一个库标签消失 + 一个库外新名出现」。
    /// 只有本窗口正显示该目录时才提示，避免多窗口/无关目录被打扰。
    @objc private func handleTagRenameCandidateDetected(_ note: Notification) {
        guard let candidate = note.userInfo?["candidate"] as? TagRenameCandidate,
              let folder = note.userInfo?["folder"] as? String, !folder.isEmpty else { return }
        let leftMatches = leftPaneViewModel.currentPath == folder
        let rightMatches = rightPaneViewModel.currentPath == folder
        guard leftMatches || rightMatches else { return }

        let excluded = Set([candidate.oldName, candidate.newName].map(TagIndexStore.normalize))
        let mergeTargets = TagLibraryStore.shared.entries
            .map(\.name)
            .filter { !excluded.contains(TagIndexStore.normalize($0)) }
        tagSyncPrompt.present(candidate: candidate,
                              folder: folder,
                              mergeTargets: mergeTargets,
                              in: window,
                              onRename: { [weak self] in
                                  self?.applyExternalTagRename(candidate)
                              },
                              onMerge: { [weak self] target in
                                  self?.applyExternalTagMerge(candidate, into: target)
                              },
                              onIgnore: {
                                  // 忽略：新名进库，旧标签保留为 0 文件（文件保持新名）。
                                  _ = TagLibraryStore.shared.add(name: candidate.newName, color: .none)
                              })
    }

    /// 「改名为」：标签库改名 + 规则迁移 + 文件上的旧标签名批量改写。
    /// 走 `TagManagerCoordinator` 复用合并语义与规则去重，不另写一套。
    private func applyExternalTagRename(_ candidate: TagRenameCandidate) {
        let library = TagLibraryStore.shared
        let oldDisplay = library.tag(named: candidate.oldName)?.name ?? candidate.oldName
        let result = TagManagerCoordinator().rename(oldDisplay, to: candidate.newName)
        switch result {
        case .renamed, .merged:
            refreshFileViewsAfterTagChange()
        case .added, .rejected:
            NSSound.beep()
        }
    }

    /// 「合并到…」：外部新名先临时进库（coordinator 要求来源存在），
    /// 再合并到用户选择的目标标签（文件改用目标名 + 目标色）。
    private func applyExternalTagMerge(_ candidate: TagRenameCandidate, into target: String) {
        let library = TagLibraryStore.shared
        if library.tag(named: candidate.newName) == nil {
            _ = library.add(name: candidate.newName, color: .none)
        }
        switch TagManagerCoordinator().merge(source: candidate.newName, into: target) {
        case .merged:
            refreshFileViewsAfterTagChange()
        case .rejected:
            NSSound.beep()
        }
    }

    /// SMB/只读卷写入降级：每卷每会话只提示一次，文案区分原因。
    /// 窗口被 sheet 占用时先排队，等 sheet 结束再提示；gate 只在真正展示时消耗。
    @objc private func handleTagSessionOnlyDetected(_ note: Notification) {
        guard let volume = note.userInfo?["volume"] as? String,
              let raw = note.userInfo?["reason"] as? String,
              let reason = TagSessionReason(rawValue: raw) else { return }
        enqueueSessionPrompt(volume: volume, reason: reason)
    }

    /// 已提示 / 已在排队的卷先去重（不消耗 gate）；真正展示时才 insert。
    private func enqueueSessionPrompt(volume: String, reason: TagSessionReason) {
        guard !volume.isEmpty, !sessionPromptGate.hasPrompted(for: volume) else { return }
        guard !pendingSessionPrompts.contains(where: { $0.volume == volume }) else { return }
        pendingSessionPrompts.append((volume: volume, reason: reason))
        drainPendingSessionPrompts()
    }

    /// 依次展示排队的会话提示：有 sheet 时保留队列，等 didEndSheet 再继续。
    private func drainPendingSessionPrompts() {
        guard !pendingSessionPrompts.isEmpty else { return }
        guard let window else {
            let prompt = pendingSessionPrompts.removeFirst()
            guard sessionPromptGate.shouldPrompt(for: prompt.volume) else {
                drainPendingSessionPrompts()
                return
            }
            presentSessionPrompt(prompt, in: nil)
            drainPendingSessionPrompts()
            return
        }
        guard window.attachedSheet == nil else { return }
        let prompt = pendingSessionPrompts.removeFirst()
        guard sessionPromptGate.shouldPrompt(for: prompt.volume) else {
            drainPendingSessionPrompts()
            return
        }
        presentSessionPrompt(prompt, in: window)
    }

    private func presentSessionPrompt(_ prompt: (volume: String, reason: TagSessionReason),
                                      in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = TagSessionPromptPolicy.title(for: prompt.reason)
        alert.informativeText = "\(TagSessionPromptPolicy.message(for: prompt.reason))\n卷：\(prompt.volume)"
        alert.addButton(withTitle: "好")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    /// 当前 sheet 结束：继续展示排队中的会话提示（每次只弹一个，下一个等它结束）。
    @objc private func handleWindowDidEndSheet(_ note: Notification) {
        guard note.object as? NSWindow === window else { return }
        // 等 sheet 完全结束（didEndSheet 回调期间再 beginSheet 可能被 AppKit 拒绝）。
        DispatchQueue.main.async { [weak self] in
            self?.drainPendingSessionPrompts()
        }
    }

    /// 任一标签写入后合并刷新（0.25s 防抖）：外部改名/合并与规则批量写入
    /// 会连续广播 `.fileTagsDidChange`，逐个重载会把主线程打爆。
    @objc private func handleFileTagsDidChange(_ note: Notification) {
        fileTagsReloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshFileViewsAfterTagChange()
        }
        fileTagsReloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func refreshFileViewsAfterTagChange() {
        leftFileListView?.reloadData()
        leftFileGridView?.reloadData()
        rightFileListView?.reloadData()
        rightFileGridView?.reloadData()
    }

    func setupNotifications() {
        noteTokens.append(ffObserveSelector(.sortPreferencesChanged, selector: #selector(handleSortPreferencesChanged)))
        noteTokens.append(ffObserveSelector(.smbVolumeDisconnected, selector: #selector(handleSMBDisconnected(_:))))
        noteTokens.append(ffObserveSelector(.smbVolumeReconnected, selector: #selector(handleSMBReconnected(_:))))
        noteTokens.append(ffObserveSelector(.smbVolumeReconnectFailed, selector: #selector(handleSMBReconnectFailed(_:))))
        // 强调色变更即时生效（DESIGN-SPEC C-04）。
        // 此前 FFAccent 注释声称「设置改动即可全应用即时生效」，但全仓无人订阅
        // .accentColorChanged——用户改完颜色要等下一次重绘才看得到。
        noteTokens.append(ffObserveSelector(.accentColorChanged, selector: #selector(handleAccentColorChanged(_:))))
        // N06：玻璃档位切换 —— 宿主全是 NSHostingView，必须显式重建 rootView。
        noteTokens.append(ffObserveSelector(.liquidGlassStyleChanged, selector: #selector(handleLiquidGlassStyleChanged(_:))))
        noteTokens.append(ffObserveSelector(.sidebarDidSelectDirectory, selector: #selector(handleSidebarDirectorySelected(_:))))
        // #3：侧栏顶部单/双窗口切换按钮
        noteTokens.append(ffObserveSelector(.sidebarDidTogglePaneMode, selector: #selector(handlePaneModeToggle(_:))))
        // 2026-10-19 #10：侧栏显隐（侧栏顶部按钮发出）
        noteTokens.append(ffObserveSelector(.sidebarDidToggleVisibility, selector: #selector(handleSidebarToggleVisibility(_:))))
        // v0.8.0 P1: 收藏右键菜单的窗口级动作（新标签页 / 新窗口 / 显示简介）
        noteTokens.append(ffObserveSelector(.sidebarDidRequestOpenInNewTab, selector: #selector(handleSidebarOpenInNewTab(_:))))
        noteTokens.append(ffObserveSelector(.sidebarDidRequestOpenInNewWindow, selector: #selector(handleSidebarOpenInNewWindow(_:))))
        noteTokens.append(ffObserveSelector(.sidebarDidRequestShowFavoriteInfo, selector: #selector(handleSidebarShowFavoriteInfo(_:))))
        // 任务 F11-8: 订阅侧边栏标签点击筛选通知（问题3）
        noteTokens.append(ffObserveSelector(.sidebarDidSelectTag, selector: #selector(handleSidebarTagSelected(_:))))
        // 订阅 FileListView 右键菜单通知
        noteTokens.append(ffObserveSelector(.fileListDidCopy, selector: #selector(handleFileListCopy(_:))))
        noteTokens.append(ffObserveSelector(.fileListDidCut, selector: #selector(handleFileListCut(_:))))
        noteTokens.append(ffObserveSelector(.fileListDidPaste, selector: #selector(handleFileListPaste(_:))))
        noteTokens.append(ffObserveSelector(.fileListDidCopyToOther, selector: #selector(handleFileListCopyToOther(_:))))
        noteTokens.append(ffObserveSelector(.fileListDidMoveToOther, selector: #selector(handleFileListMoveToOther(_:))))
        noteTokens.append(ffObserveSelector(.fileListDidOpenInOther, selector: #selector(handleFileListOpenInOther(_:))))
        // 订阅 QuickLook 请求
        noteTokens.append(ffObserveSelector(.fileListRequestQuickLook, selector: #selector(handleQuickLookRequest(_:))))
        // 订阅「添加到收藏夹」请求
        noteTokens.append(ffObserveSelector(.fileListDidAddFavorite, selector: #selector(handleFileListAddFavorite(_:))))
        noteTokens.append(ffObserveSelector(.fileListAddTag, selector: #selector(handleFileListAddTag(_:))))
        // F9-C: 订阅「显示简介」请求，弹出独立 FileInfoWindow
        noteTokens.append(ffObserveSelector(.fileListShowInfo, selector: #selector(handleFileListShowInfo(_:))))
        // J3-10: 订阅「整理当前目录…」请求，弹出整理预览 Sheet
        noteTokens.append(ffObserveSelector(.fileListBatchOrganize, selector: #selector(handleFileListBatchOrganize(_:))))
        // 任务 F10-10: 注册 OpenSettings 通知（v0.6.6）
        // 修复问题3：侧边栏齿轮按钮发的 "OpenSettings" 通知无观察者，导致设置窗口打不开
        noteTokens.append(ffObserveSelector(.openSettings, selector: #selector(handleOpenSettings(_:))))
        // B3 Task 6：侧栏标签区「管理标签…」→ 打开/聚焦标签管理工具标签页
        noteTokens.append(ffObserveSelector(.openTagManagerRequested, selector: #selector(handleOpenTagManager(_:))))
        // B3 SF-3：侧栏「+」→ 打开智能文件夹编辑器（只响应来源窗口自己的请求）。
        noteTokens.append(ffObserveSelector(.createSmartFolderRequested, selector: #selector(handleCreateSmartFolderRequested(_:))))
        // B3 SF-4：侧栏智能文件夹行/「打开」→ 在当前活动栏打开虚拟源文件标签。
        noteTokens.append(ffObserveSelector(.openSmartFolderRequested, selector: #selector(handleOpenSmartFolderRequested(_:))))
        // B3 I2：侧栏右键「编辑条件…」→ 打开同一个编辑器（编辑已有条件）。
        noteTokens.append(ffObserveSelector(.editSmartFolderRequested, selector: #selector(handleEditSmartFolderRequested(_:))))
        // B7 #4：文件夹右键「在新标签页中打开」（当前面板组末尾新建并激活）
        noteTokens.append(ffObserveSelector(.fileListDidOpenInNewTab, selector: #selector(handleFileListOpenInNewTab(_:))))
        // 任务 F11-11: 注册侧边栏工具面板入口通知（C1）
        // 查重 -> 打开 DuplicateScanWindowController；批量重命名 -> 转发 menuBatchRename；
        // AI 工具 -> 调用活动面板视图 triggerAITagGeneration
        // v0.6.9: 文件夹显示配置变更通知
        // 隐藏文件 / 系统文件切换需重新过滤文件列表（数据层）
        noteTokens.append(ffObserveSelector(.refreshHiddenFiles, selector: #selector(handleRefreshHiddenFiles)))
        // v0.7.4 修复 4：监听文件内容变更（重命名等），刷新详情栏显示新名字。
        // 底层审查 FINDING：renameFile 后 state.selectedFiles 已更新（修复 2），
        // 但详情栏（ExpandableDetailsBar）仅在 selectionDidChange 触发时刷新，
        // 重命名后选中恢复可能被 isReloading 抑制，详情栏残留旧名字。此处主动刷新。
        noteTokens.append(ffObserveSelector(.fileListContentChanged, selector: #selector(handleFileContentChanged(_:))))
        noteTokens.append(ffObserveSelector(.refreshSystemFiles, selector: #selector(handleRefreshSystemFiles)))
        // P02-3：SwiftUI 设置卡 / ⚙️ Popover 拨「文件夹优先排序」后重排两栏。
        noteTokens.append(ffObserveSelector(.folderFirstSortChanged, selector: #selector(handleFolderFirstSortChanged)))
        // 文件标签 / 文件后缀切换仅需刷新视图显示（展示层）
        noteTokens.append(ffObserveSelector(.refreshFileTags, selector: #selector(handleRefreshFileTagsDisplay)))
        noteTokens.append(ffObserveSelector(.refreshFileExtensions, selector: #selector(handleRefreshFileExtensionsDisplay)))
        // Wave2 P0-4（多窗口）：FSEvents 变更由 AppDelegate 进程级 watcher 广播到各窗口，
        // 本窗口仅刷新自身受影响的面板
        noteTokens.append(ffObserveSelector(.fileSystemDidChange, selector: #selector(handleFileSystemDidChangeNotification(_:))))
        // B3 Task 8：规则批量执行完成 → 相关面板顶部显示「已按规则更新 N 项 · 撤销」。
        noteTokens.append(ffObserveSelector(.tagRulesDidApply, selector: #selector(handleTagRulesDidApply(_:))))
        // C1：超大目录跳过自动运行 → 非撤销 toast 指向「全部规则 → 立即运行」。
        noteTokens.append(ffObserveSelector(.tagRulesDidSkip, selector: #selector(handleTagRulesDidSkip(_:))))
        // B3 Task 9：FSEvents 检测到外部标签改名 → 弹「改名为/合并到/忽略」。
        noteTokens.append(ffObserveSelector(.tagRenameCandidateDetected, selector: #selector(handleTagRenameCandidateDetected(_:))))
        // B3 Task 9：SMB/只读卷写入降级 → 每卷每会话提示一次。
        noteTokens.append(ffObserveSelector(.tagSessionOnlyDetected, selector: #selector(handleTagSessionOnlyDetected(_:))))
        // B3 Task 9：sheet 结束 → 继续展示排队中的 SMB/只读提示（不丢一次会话提示）。
        noteTokens.append(ffObserveSelector(NSWindow.didEndSheetNotification, selector: #selector(handleWindowDidEndSheet(_:)), object: window))
        // B3 Task 9：外部改名/批量写入后提示文件视图重绘标签点（合并 0.25s）。
        noteTokens.append(ffObserveSelector(.fileTagsDidChange, selector: #selector(handleFileTagsDidChange(_:))))
    }

    /// 任务 F10-10: 处理 OpenSettings 通知（修复问题3）。
    ///
    /// P02-3（2026-12-03）：全仓设置收口成**单套** SwiftUI 设置卡 —— 这里不再打开旧的
    /// AppKit 独立窗（`SettingsWindowController`），而是先写目标分区再开设置工具卡。
    /// 留着旧窗的后果是「⌘, 打开的是这一套、菜单里打开的是另一套」，两份 UI 各写同一批键，
    /// 用户改完一处、另一处仍显示旧值。
    @objc private func handleOpenSettings(_ notification: Notification) {
        switch notification.userInfo?["section"] as? String {
        case "about":
            FFSettingsNavigationState.shared.requestedCategory = .about
        case "tagManage":
            FFSettingsNavigationState.shared.requestedCategory = .tags
        case "shortcuts":
            FFSettingsNavigationState.shared.requestedCategory = .shortcuts
        default:
            FFSettingsNavigationState.shared.requestedCategory = nil
        }
        _ = AppCoordinator.shared.openTool(.settings, in: self)
    }

    /// B3 Task 6：侧栏标签区「管理标签…」请求。
    @objc private func handleOpenTagManager(_ notification: Notification) {
        // 通知是广播：只处理来源窗口自己的请求，避免每个窗口都打开一份标签管理标签。
        guard let source = notification.object as? NSWindow, source === window else { return }
        FFTagManagerToolPage.shared.pendingSection = .tags
        _ = AppCoordinator.shared.openTool(.tagManager, in: self)
    }

    /// B3 SF-3：侧栏「+」新建智能文件夹。编辑器自行以 sheet 形式挂在当前窗口上。
    @objc private func handleCreateSmartFolderRequested(_ notification: Notification) {
        guard let source = notification.object as? NSWindow, source === window else { return }
        presentSmartFolderEditor(folder: nil, initialCriteria: nil)
    }

    /// B3 SF-4：侧栏智能文件夹行/「打开」菜单 → 在当前活动栏打开结果页。
    @objc private func handleOpenSmartFolderRequested(_ notification: Notification) {
        guard let source = notification.object as? NSWindow, source === window,
              let folder = notification.userInfo?["folder"] as? SmartFolder else { return }
        openSmartFolder(folder)
    }

    /// B3 I2：侧栏右键「编辑条件…」→ 用同一个编辑器打开已有条件。
    /// 只接受无损文件夹（非无损条件的重写在服务层被拒绝，这里提前拦下）。
    @objc private func handleEditSmartFolderRequested(_ notification: Notification) {
        guard let source = notification.object as? NSWindow, source === window,
              let folder = notification.userInfo?["folder"] as? SmartFolder,
              folder.isLossless else { return }
        presentSmartFolderEditor(folder: folder, initialCriteria: nil)
    }

    /// 在当前活动面板新建（或复用同文件夹的）文件标签，内容为智能文件夹虚拟源。
    /// 不新增 tab-content 枚举：仍走 `PaneTabSession` + `loadActiveTab` 的文件路径。
    func openSmartFolder(_ folder: SmartFolder) {
        let side = activePane
        guard let store = tabsStore(for: side) else { return }
        // B3 SF-4 review I3：工具标签不承载文件会话，不能把文件 VM 状态写进去。
        if store.active.isFileTab {
            store.updateActiveState(viewModel(for: side).captureSession())
        }

        // 同一栏已有该智能文件夹「文件」标签：选中并刷新（编辑器改名/改条件后复用最新对象）。
        if let index = store.firstFileTabIndex(matchingSmartFolder: folder) {
            var session = store.tabs[index]
            session.state.smartFolder = folder
            store.updateState(at: index, session.state)
            if store.select(index) || store.activeIndex == index {
                loadActiveTab(side: side)
                return
            }
        }

        var state = PaneState()
        state.smartFolder = folder
        state.path = folder.url.path
        state.history = [folder.url.path]
        state.historyIndex = 0
        state.isLoading = true
        store.add(PaneTabSession(state: state))
        loadActiveTab(side: side)
    }

    /// 打开智能文件夹编辑器（新建/编辑共用）。空条件由编辑器拒绝保存（I7）。
    func presentSmartFolderEditor(folder: SmartFolder?, initialCriteria: SmartFolderCriteria?) {
        guard let window, window.attachedSheet == nil,
              activeSmartFolderEditor == nil else { return }
        let editor = FFSmartFolderEditorSheetController(
            folder: folder, initialCriteria: initialCriteria)
        activeSmartFolderEditor = editor
        editor.onDismiss = { [weak self, weak editor] in
            guard let self, let editor, self.activeSmartFolderEditor === editor else { return }
            self.activeSmartFolderEditor = nil
        }
        guard editor.present(asSheetFor: window) else {
            activeSmartFolderEditor = nil
            return
        }
    }

    /// B7 #4：文件夹「在新标签页中打开」→ 当前面板组末尾新建并激活
    @objc private func handleFileListOpenInNewTab(_ notification: Notification) {
        guard let sideName = notification.userInfo?["side"] as? String,
              let path = notification.userInfo?["path"] as? String else { return }
        let side: PaneSide = sideName == "left" ? .left : .right
        newTab(in: side, path: path)
    }

    // MARK: - Undo / Redo

    @objc func undo(_ sender: Any?) {
        // v0.8.1 Task 2.3：AI 输入条 / 内联改名等文本编辑中，⌘Z 必须撤销文字而不是文件操作。
        if dispatchToTextEditing(action: NSSelectorFromString("undo:")) { return }
        ffUndoManager.undo()
    }

    @objc func redo(_ sender: Any?) {
        if dispatchToTextEditing(action: NSSelectorFromString("redo:")) { return }
        ffUndoManager.redo()
    }

    /// 刷新指定面板（用于 undo/redo 闭包执行后）
    func refreshPane(_ side: PaneSide) {
        let vm = side == .left ? leftPaneViewModel : rightPaneViewModel
        vm.refresh()
    }

    // MARK: - FSEvents 文件系统监控

    /// Wave2 P0-4（多窗口）：处理 AppDelegate 进程级 FSEvents 监控广播的文件系统变更通知：
    /// 失效缓存 + 刷新受影响的面板（原 startFileSystemWatcher/handleFileSystemChange 链路，
    /// watcher 上移 AppDelegate 后经通知分发到各窗口）
    @objc private func handleFileSystemDidChangeNotification(_ notification: Notification) {
        let changedPath = (notification.userInfo?["path"] as? String) ?? ""
        guard !changedPath.isEmpty else { return }
        handleFileSystemChange(changedPath: changedPath)
    }

    /// 处理文件系统变更通知：失效缓存 + 刷新受影响的面板
    /// Wave1 P0-1/P1-5：旧实现每个事件在主线程做 2 次 invalidateCache 的
    /// semaphore 往返；现将缓存失效批量移到后台队列，失效完成后回主线程刷新
    /// 受影响面板（保持「先失效、后刷新」的顺序，刷新读到的是已失效缓存）。
    /// watcher 仅在 active 状态回调，启动握手期间不会有事件，事件不丢失。
    /// Wave3 Task 6（P1-5 风暴合帧）：git checkout/解压/网盘同步等风暴期间每秒数百事件，
    /// 逐事件失效+刷新会导致主线程反复往返与重复 loadDirectory——现改为 0.3s 合帧：
    /// 事件路径进去重 Set，到点一次性批量失效 + 每面板至多一次刷新。
    private func handleFileSystemChange(changedPath: String) {
        // 事件路径进去重集合（通知主线程串行回调，集合无需加锁）
        pendingChangedPaths.insert(changedPath)
        // 首个事件起算 0.3s 定时器；窗口期间后续事件只入集合不重置定时器
        // （固定节拍：风暴期间每 0.3s flush 一批，单事件延迟有界、目录扫描频率受控）
        guard fsChangeFlushWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.flushFileSystemChanges()
        }
        fsChangeFlushWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fsChangeFlushInterval, execute: item)
    }

    /// Wave3 Task 6: flush 累积的变更事件（主线程）：批量失效 + 每面板至多一次刷新
    /// B3 Task 9：同一批次先同步标签（外部改名检测 + 标签缓存失效），再做目录刷新。
    private func flushFileSystemChanges() {
        fsChangeFlushWorkItem = nil
        guard !pendingChangedPaths.isEmpty else { return }
        let paths = pendingChangedPaths
        pendingChangedPaths = []

        // 转发去重后的变更路径到内容索引（O(1) 内存 dirty 集合 + 异步 ffiQueue，主线程零等待）
        for path in paths {
            ContentIndexBridge.shared.markDirty(path: path)
        }

        // 检查变更路径是否影响当前面板显示的目录（主线程快照，后台不读 UI 状态）：
        // 变更 = 面板当前目录本身，或其父目录 = 面板当前目录（目录内容变化）
        let leftPath = leftPaneViewModel.currentPath
        let rightPath = rightPaneViewModel.currentPath
        func affects(_ panelPath: String) -> Bool {
            paths.contains { path in
                path == panelPath || (path as NSString).deletingLastPathComponent == panelPath
            }
        }
        let affectsLeft = affects(leftPath)
        let affectsRight = affects(rightPath)
        // 外部改名检测必须在任何失效/刷新之前抓取「上次观察到的标签名」，
        // 否则本批次的目录刷新会先把观察值更新成当前值，检测永远为空。
        let folderBatches = changedPathsByVisibleFolder(paths, folders: [leftPath, rightPath])
        for (folder, folderPaths) in folderBatches {
            TagService.shared.syncExternalChanges(paths: folderPaths, folder: folder)
        }
        // syncExternalChanges 已在读取前自行失效这些路径的标签缓存；
        // 此处只失效其余路径，避免 sync 重读后又被清空导致行渲染旧值/空值。
        let syncedTagPaths = Set(folderBatches.values.joined())

        // 一次后台调用批量失效全部去重路径及其父目录（Wave1 P0-1：主线程无 semaphore 往返）
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for path in paths {
                try? CoreBridge.shared.invalidateCache(path: path)
                let parentDir = (path as NSString).deletingLastPathComponent
                if !parentDir.isEmpty && parentDir != path {
                    try? CoreBridge.shared.invalidateCache(path: parentDir)
                }
                // 未交给 sync 的路径仍需失效，刷新后才能读到 Finder 刚写入的新标签。
                if !syncedTagPaths.contains(path) {
                    TagService.shared.invalidate(path: path)
                }
            }
            // 文件移动/删除自愈：旧路径已不存在时清掉索引关系；
            // 新路径由下次浏览（TagCountService 记录）自然补回，不做全盘配对迁移。
            for path in paths where !FileManager.default.fileExists(atPath: path) {
                TagIndexStore.shared.forget(path: path)
            }
            // 缓存失效完成后回主线程刷新受影响的面板（每面板至多一次）
            DispatchQueue.main.async { [weak self] in
                if affectsLeft {
                    self?.leftPaneViewModel.refresh()
                }
                if affectsRight {
                    self?.rightPaneViewModel.refresh()
                }
            }
        }
    }

    /// 按当前可见目录归类变更路径（只取直接子项；同名目录只算一次）。
    private func changedPathsByVisibleFolder(_ paths: Set<String>,
                                             folders: [String]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for folder in Set(folders) where !folder.isEmpty {
            let matching = paths.filter { ($0 as NSString).deletingLastPathComponent == folder }
            if !matching.isEmpty { result[folder] = Array(matching) }
        }
        return result
    }

    // MARK: - Keyboard Events

    public override func keyDown(with event: NSEvent) {
        // v0.7.0: Escape 关闭工具浮动面板
        // Wave2 P0-3：以下键位统一经 ShortcutCenter 读取设置（默认值 = 原硬编码行为）。
        // 修饰键判定为「精确匹配」——替换原 contains(.command) 的过松判定（⌘⇧1 不再误触 ⌘1）。

        // N04 Stage 5：⌥⇧←/→ 卡片重排（受锁区约束，接管期才有意义）。
        if handleDeckReorderKey(event) { return }

        // QuickLook 预览（默认空格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            handleQuickLook()
            return
        }

        // Bug 5 修复：⌘O / ⌘↓（shortcut_open_file，默认 ⌘O）打开选中项
        // 兜底处理（FileListView 已自行处理，此处主要服务网格视图等无 keyDown 实现的场景）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutOpenFile, event: event) {
            handleOpenKey()
            return
        }

        // Bug 5 修复：⌘↑（shortcut_go_up）上级目录（Finder 风格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutGoUp, event: event) {
            activePaneViewModel.goUp()
            return
        }

        // ⌘1（shortcut_list_view）: 列表视图
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutListView, event: event) {
            activePaneViewModel.setViewMode(.list)
            updateViewMode(side: activePane, mode: .list)
            return
        }

        // ⌘2（shortcut_grid_view）: 网格视图
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutGridView, event: event) {
            activePaneViewModel.setViewMode(.grid)
            updateViewMode(side: activePane, mode: .grid)
            return
        }

        // ⌘D（shortcut_duplicate）: 复制选中项
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutDuplicate, event: event) {
            duplicateSelected()
            return
        }

        super.keyDown(with: event)
    }

    // MARK: - Quick Look

    func handleQuickLook() {
        // Q00 P0-1（2026-12-03）：必须读「当前活动槽位」的视图模型，不能用 activePaneViewModel。
        // activePaneViewModel 只认 PaneSide 二元（left/right），卡片流接管后第三张卡 / 换绑中的
        // 容器都读不到正确面板 —— 实测日志里出现 `side=right / selectedCount=0`，空格预览直接不弹。
        let slot = activePaneSlot
        let selected = viewModel(slot: slot).selectedFiles
        FFDebug.log("handleQuickLook slot=\(slot) selectedCount=\(selected.count)")
        guard !selected.isEmpty else { return }

        // 获取当前面板所有可预览的文件（排除文件夹）
        let previewableFiles = viewModel(slot: slot).files.filter { !$0.isDirectory }
        let paths = previewableFiles.map { $0.path }
        FFDebug.log("handleQuickLook previewableCount=\(previewableFiles.count) firstSelected=\(selected.first?.path ?? "nil")")

        // 找到当前选中文件的索引
        let currentPath = selected.first?.path
        let currentIndex = paths.firstIndex(of: currentPath ?? "") ?? 0

        FFDebug.log("handleQuickLook -> preview tab files=\(paths.count) idx=\(currentIndex)")
        // L1 第三轴批 3：预览改为工具标签页（QLPreviewView），窗口显式传参。
        FFPreviewToolPage.shared.pendingFiles = paths
        FFPreviewToolPage.shared.pendingIndex = currentIndex
        // 预览标签会被 placement policy 放到另一栏；记住发起预览的这一栏，
        // 胶片条 / ←→ 换图才有地方反向同步选中行。
        previewSourceSide = activePane
        // J03③：把这次可预览集合钉成快照。接管期容器会按可见槽位换绑，源 VM 随时
        // 可能被 restoreSession 换成别的卡的会话，反向同步只能靠这份快照定位。
        previewPlaylist = previewableFiles
        _ = AppCoordinator.shared.openTool(.preview, in: self)
    }

    /// L04（Plan 09 · M2）：从底坞展开卡 / 任何内部入口开一张**预览卡**。
    ///
    /// 与空格预览（handleQuickLook）共用 FFPreviewToolPage 的 pending 收件箱与
    /// `.tool(.preview)` 标签链路，只是把「再开一张」变成一等操作：预览卡的
    /// `sameSingleton` 已按文件 URL 区分，所以锁住一张看 A 后，再对 B 调本方法
    /// 会真的并排多出第二张（而不是把第一张换掉）。
    ///
    /// - Parameters:
    ///   - paths: 可预览文件全集（胶片条 ←/→ 就在这个集合里走）。
    ///   - index: 起始索引（越界会被夹到合法范围）。
    func openPreviewCard(for paths: [String], startingAt index: Int) {
        guard !paths.isEmpty else { return }
        let clamped = max(0, min(index, paths.count - 1))
        FFPreviewToolPage.shared.pendingFiles = paths
        FFPreviewToolPage.shared.pendingIndex = clamped
        previewSourceSide = activePane
        let selected = viewModel(slot: activePaneSlot).files.filter { !$0.isDirectory }
        previewPlaylist = selected.isEmpty
            ? paths.map { FileEntry(path: $0, name: ($0 as NSString).lastPathComponent, isDirectory: false) }
            : selected
        _ = AppCoordinator.shared.openTool(.preview, in: self)
    }

    // MARK: - M4（Plan 09）· 目录卡原地改名 / 原地路径输入

    /// 单击卡头标题 → 原地重命名**该目录**。
    ///
    /// 复用列表内联改名的整条链路：先在父目录里把该条目塞进 selectedFiles，再调
    /// `FFPaneActionsController.beginInlineRename()`。这样「改目录名」享有与「改文件名」
    /// 完全相同的撤销、冲突提示与失败回滚，不新造第二条写盘路径。
    /// - Parameters:
    ///   - slot: 该目录卡所在的渲染容器槽位。
    ///   - fallbackName: 兜底名（拿不到父目录条目时用它定位目标）。
    func beginDirectoryRename(slot: Int, fallbackName: String) {
        let vm = viewModel(slot: slot)
        let path = vm.state.path
        guard !path.isEmpty else { return }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        // 关键：改名发生在**父目录**里，所以先把该面板导航到父目录并选中目标条目。
        // 否则 beginInlineRename 拿到的是「当前目录里的文件」，改的是别的对象。
        if vm.state.path != parent {
            vm.navigate(to: parent)
        }
        // 父目录列表可能仍在异步加载：轮询到目标条目出现再进入改名（最多 1.2s）。
        // 不轮询就会在刚导航过去时静默失败（列表还没回来，选中集为空）。
        let deadline = Date().addingTimeInterval(1.2)
        var attempts = 0
        func tryBegin() {
            attempts += 1
            if let entry = vm.state.files.first(where: { $0.name == name || $0.name == fallbackName }) {
                vm.selectFile(entry)
                // 按槽位取那一栏真正的 actionsController（列表 / 网格各有自己的），
                // 拿控制器级的会改到别的面板。
                let vmViewMode = vm.state.viewMode
                if vmViewMode == .grid {
                    self.fileGridView(slot: slot)?.actionsController.beginInlineRename()
                } else {
                    self.fileListView(slot: slot)?.actionsController.beginInlineRename()
                }
                return
            }
            guard Date() < deadline, attempts < 60 else {
                FFDebug.log("[RENAME-TITLE] 放弃：父目录 \(parent) 里找不到 \(name)")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { tryBegin() }
        }
        tryBegin()
    }

    /// 双击面包屑空白处 / ⌘⇧G → 把该卡的面包屑原地换成路径输入框。
    ///
    /// 复用既有的「前往文件夹」入口（`menuGoToFolder`），不新造输入控件：
    /// 那条链路已经处理了 `~` 展开、相对路径、不存在目录提示与历史写入。
    func beginPathEdit(slot: Int) {
        activatePane(slot: slot)
        menuGoToFolder(nil)
    }

    // MARK: - Open Key (Cmd+O / Cmd+Down)

    /// Bug 5 修复：Cmd+O / Cmd+Down 打开选中项（替代原 Enter 打开行为，对齐 macOS Finder）
    private func handleOpenKey() {
        guard let entry = activePaneViewModel.selectedFiles.first else { return }
        if entry.isDirectory {
            activePaneViewModel.navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    // MARK: - Duplicate

    /// Wave2 P1：改 internal——⌘D 菜单入口 menuDuplicateSelected（MenuActions 扩展）调用
    func duplicateSelected() {
        let selected = activePaneViewModel.selectedFiles
        guard !selected.isEmpty else { return }
        // B3 SF-4：副本会写进「当前目录」；智能文件夹是只读虚拟目录，拒绝。
        guard SmartFolderActionPolicy.isAllowed(
            .duplicate, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }

        // T02（Plan 07）· 命名改走 `FFDuplicateNaming` 的递增序列。
        //
        // 旧实现把「名字 + 副本」硬拼：连按两次 ⌘D，第二次拿到的还是 `foo 副本.txt`，
        // `copyFile` 直接抛「目标已存在」，真机表现为「⌘D 按第二下就报错」。
        // Finder 的口径是 `副本` → `副本 2` → `副本 3`。同时把目标目录的现有名字集合
        // 一次读出来，每生成一个副本就 insert 回去 —— 多选同批次也不会互相撞名。
        // 读槽位版 viewModel（三栏卡片流下 `activePaneViewModel` 会失准）。
        let vm = viewModel(slot: activePaneSlot)
        let destPath = vm.currentPath
        let existingNames = Set((try? FileManager.default.contentsOfDirectory(atPath: destPath)) ?? [])

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var copiedPairs: [(src: String, dst: String)] = []
            var taken = existingNames
            for entry in selected {
                let copyName = FFDuplicateNaming.nextAvailableName(for: entry.name,
                                                                  isDirectory: entry.isDirectory,
                                                                  existingNames: taken)
                let dstPath = (destPath as NSString).appendingPathComponent(copyName)

                do {
                    try CoreBridge.shared.copyFile(src: entry.path, dst: dstPath)
                    taken.insert(copyName)
                    copiedPairs.append((src: entry.path, dst: dstPath))
                    // 让 Rust 目录缓存立刻失效：不做这一步，紧随其后的 refresh() 会命中旧缓存，
                    // 真机上表现为「⌘D 之后副本要等一下才出现」。
                    try? CoreBridge.shared.invalidateCache(path: dstPath)
                } catch {
                    DispatchQueue.main.async {
                        self?.showError(error: error)
                    }
                    return
                }
            }

            // 复制凭证：在复制完成的同一后台批次里读取，随 pairs 一起捕获进撤销闭包。
            // 撤销时只用这份快照校验；目标被修改/替换/删除则跳过（绝不盲删）。
            let copyReceipts = FFCopyReceiptBox(FFCopyReceipt.readAll(paths: copiedPairs.map { $0.dst }))

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.viewModel(slot: self.activePaneSlot).refresh()

                // 注册撤销：校验凭证后把复制的文件移入废纸篓。undoDeleteCopied 会同步注册 redo（redoCopy），
                // 而 redoCopy 处理器内又会注册反向 undo（= undoDeleteCopied），
                // 从而形成无限撤销/重做闭环。
                if !copiedPairs.isEmpty {
                    let pairs = copiedPairs
                    let receipts = copyReceipts
                    let actionName = "复制 \(pairs.count) 个项目"
                    self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                        ctrl.undoDeleteCopied(pairs: pairs, receipts: receipts, actionName: actionName)
                    }
                    self.ffUndoManager.setActionName(actionName)
                }
            }
        }
    }

}


// MARK: - QLPreviewPanelController（常驻 responder，问题 8 修复）

/// 常驻实现 QLPreviewPanelController informal protocol：
/// MainWindowController 位于 window 的 responder chain（window → windowController），
/// QLPreviewPanel 显示时沿链自动找到本控制器，无需临时插入/移除 responder。
extension MainWindowController {
    public override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        return true
    }

    public override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = QuickLookPreviewPanel.shared
        panel.delegate = QuickLookPreviewPanel.shared
        panel.currentPreviewItemIndex = QuickLookPreviewPanel.shared.currentIndex
    }

    public override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

// MARK: - B3 Task 9：外部标签改名提示

/// FSEvents 外部改名候选的提示（非模态 sheet）：
/// 「改名为「新名」」/「合并到…」/「忽略」。
/// 单飞行：同一时刻只展示一个提示，显示期间的重复候选丢弃（同批次不会产生第二个不同候选）。
/// 动作闭包由 MainWindowController 注入，本类只负责取值与按钮语义。
final class TagSyncPromptController {
    weak var alert: NSAlert?
    private var isPresenting = false

    func present(candidate: TagRenameCandidate,
                 folder: String,
                 mergeTargets: [String],
                 in window: NSWindow?,
                 onRename: @escaping () -> Void,
                 onMerge: @escaping (String) -> Void,
                 onIgnore: @escaping () -> Void) {
        guard !isPresenting else { return }
        isPresenting = true

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "检测到外部标签改名"
        alert.informativeText = TagSyncPromptText.informativeText(candidate) + "\n目录：\(folder)"
        alert.addButton(withTitle: TagSyncPromptText.renameTitle(candidate))

        var targetPopup: NSPopUpButton?
        if !mergeTargets.isEmpty {
            alert.addButton(withTitle: TagSyncPromptText.mergeTitle)
            let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26),
                                      pullsDown: false)
            popup.addItems(withTitles: mergeTargets)
            popup.setAccessibilityLabel("选择要合并到的标签")
            alert.accessoryView = popup
            targetPopup = popup
        }
        alert.addButton(withTitle: TagSyncPromptText.ignoreTitle)
        self.alert = alert

        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.isPresenting = false
            self.alert = nil
            switch TagSyncPromptText.action(for: response, hasMergeTargets: !mergeTargets.isEmpty) {
            case .rename:
                onRename()
            case .merge:
                onMerge(targetPopup?.titleOfSelectedItem ?? mergeTargets[0])
            case .ignore:
                onIgnore()
            case .cancel:
                // Esc / 取消 / 关闭窗口：不写标签库、不改标签，等下一次外部事件。
                break
            }
        }

        if let window, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            // 已有 sheet 占用窗口时用应用级 modal，避免 beginSheet 冲突。
            handle(alert.runModal())
        }
    }
}

