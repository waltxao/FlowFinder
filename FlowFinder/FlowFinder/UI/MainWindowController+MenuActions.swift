//
//  MainWindowController+MenuActions.swift
//  FlowFinder
//
//  T14: Menu Actions 扩展从 MainWindowController.swift 拆出（约 800 行）。
//  跨文件扩展访问的类成员已改为 fileprivate（activePaneViewModel/ffUndoManager/
//  showError/taskProgressBar/taskProgressBarHeightConstraint）。
//

import Cocoa
import Defaults

// MARK: - Menu Actions

/// 声明 `NSMenuItemValidation` 一致性：AppKit 只通过 Objective-C 的 `validateMenuItem:`
/// 调用校验。此前该方法只是普通 Swift 成员，从未被 AppKit 调用，
/// 导致无选中时剪切/复制/粘贴照样可点（R4-20 的真实根因）。
extension MainWindowController: NSMenuItemValidation {
    @objc func menuNewFolder(_ sender: Any?) {
        // B3 SF-4：智能文件夹是只读虚拟目录，禁止新建文件夹。
        guard SmartFolderActionPolicy.isAllowed(
            .newFolder, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        // R4-18：新建文件夹走「创建 → 选中 → 内联重命名」，由活动面板视图的执行，
        // 与右键菜单同一入口（旧的 createDirectory 只建不管，焦点回不到列表）。
        let isGrid = activePaneViewModel.state.viewMode == .grid
        let listView = activePane == .left ? leftFileListView : rightFileListView
        let gridView = activePane == .left ? leftFileGridView : rightFileGridView
        let ac = isGrid ? gridView?.actionsController : listView?.actionsController
        FFDebug.log("[RENAME-DIAG] menuNewFolder: isGrid=\(isGrid), activePane=\(activePane), actionsController=\(ac == nil ? "nil" : "alive")")
        ac?.createNewFolderAndRename()
    }

    /// Wave2 P0-4：⌘⇧N 新窗口——创建独立的 MainWindowController 实例。
    /// 各实例状态（左右 ViewModel、剪贴板、undoManager）均窗口私有；唯一共享的
    /// static undoRedoQueue 是串行撤销队列，多窗口共用可保证撤销/重做文件操作全局串行，
    /// 属可接受设计。窗口控制器由 AppDelegate.extras 数组强引用（关闭时移除）。
    @objc func menuNewWindow(_ sender: Any?) {
        let controller = MainWindowController()
        // 级联偏移：新窗口相对当前主窗口右下错开，避免完全重叠
        if let referenceWindow = NSApp.mainWindow ?? (NSApp.delegate as? AppDelegate)?.mainWindowController?.window {
            let origin = referenceWindow.frame.origin
            controller.window?.setFrameOrigin(NSPoint(x: origin.x + 28, y: origin.y - 28))
        }
        // 先注册到 extras 强引用数组再 showWindow（审查 Minor 6）：
        // NSWindow 不持有其 windowController，显示前必须先被 AppDelegate 持有防提前释放
        (NSApp.delegate as? AppDelegate)?.registerWindowController(controller)
        controller.showWindow(nil)
    }

    @objc func menuOpen(_ sender: Any?) {
        guard let entry = activePaneViewModel.selectedFiles.first else { return }
        if entry.isDirectory {
            activePaneViewModel.navigate(to: entry.path)
        } else {
            NSWorkspace.shared.openFile(entry.path)
        }
    }

    @objc func menuMoveToTrash(_ sender: Any?) {
        let selectedFiles = activePaneViewModel.selectedFiles
        // 任务 T12: 删除进行中禁用重复触发（后台 I/O 期间拒绝再次删除）
        guard !activePaneViewModel.state.isDeleting else { return }
        // P1-2：删除确认遮罩只作用于当前焦点卡（不再默认整窗 .window，避免删单文件时
        // 侧栏与对侧卡一起变暗）；拿不到焦点卡时才回退窗口级。
        let scope: FFGlassDialogScope = cardDeck.focusedCardIDForQA.map { .card($0) } ?? .window
        // P1-2：单文件删除时直接把该文件名交给确认弹窗（标题 / 正文 / 列表井均可见）。
        let sampleNames = selectedFiles.count == 1 ? selectedFiles.map(\.name) : []
        // 任务 T12: 统一走 DeleteConfirmDialog.confirmDelete（全应用唯一确认入口）
        DeleteConfirmDialog.confirmDelete(fileCount: selectedFiles.count,
                                          window: window,
                                          sampleNames: sampleNames,
                                          scope: scope) { [weak self] in
            self?.activePaneViewModel.deleteSelected()
        }
    }

    /// T07（Plan 07）· 永久删除：跳过废纸篓、**每次**强制 .critical 二次确认。
    ///
    /// 三条安全约束（缺一条都是事故）：
    /// ① 绝不读 `delete_confirm_disabled`：那个开关只对「移到废纸篓」有意义，
    ///    普通删除设了「不再询问」不代表用户同意永久删除；
    /// ② 默认焦点在「取消」：Enter 永远安全退出，破坏性按钮必须显式点；
    /// ③ 不可撤销 —— 所以文案必须写清「无法通过废纸篓或 ⌘Z 撤销」。
    @objc func menuDeleteImmediately(_ sender: Any?) {
        let selectedFiles = activePaneViewModel.selectedFiles
        guard !selectedFiles.isEmpty else { NSSound.beep(); return }
        guard !activePaneViewModel.state.isDeleting else { return }
        // P1-2：永久删除确认同样只遮罩当前焦点卡（不默认整窗 .window）。
        let deleteScope: FFGlassDialogScope = cardDeck.focusedCardIDForQA.map { .card($0) } ?? .window
        DeleteConfirmDialog.confirmImmediateDelete(
            fileCount: selectedFiles.count,
            sampleName: selectedFiles.count == 1 ? selectedFiles[0].name : nil,
            window: window,
            scope: deleteScope) { [weak self] in
            self?.performImmediateDelete(paths: selectedFiles.map { $0.path })
        }
    }

    /// 实际执行永久删除（后台逐项 removeItem，汇总失败项后回主线程提示）。
    private func performImmediateDelete(paths: [String]) {
        guard !paths.isEmpty else { return }
        let dirs = Set(paths.map { ($0 as NSString).deletingLastPathComponent })
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failures: [String] = []
            for path in paths {
                do {
                    try FileManager.default.removeItem(atPath: path)
                } catch {
                    failures.append((path as NSString).lastPathComponent)
                }
            }
            for dir in dirs { try? CoreBridge.shared.invalidateCache(path: dir) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.activePaneViewModel.refresh()
                guard !failures.isEmpty else { return }
                // Wave 4A · W4A-2.2：部分失败是**后台结果回执**，不该弹模态。
                // 保留「查看详情」入口：用户想知道「到底哪几个没删掉」时才展开，
                // 而不是被一屏清单堵住必须点「好」。
                let detail = failures.prefix(10).joined(separator: "\n")
                FFGlassToast.show(
                    kind: .warning,
                    title: "部分项目未能删除（\(failures.count) 项）",
                    message: "因权限不足或正在使用",
                    // W4B-0.5：无焦点卡时必须降级为窗口级，不能生成随机 UUID ——
                    // 随机 UUID 永远匹配不到任何卡片宿主，那条 Toast 会彻底丢失。
                    scope: self.cardDeck.focusedCardIDForQA.map { .card($0) } ?? .window,
                    actionTitle: "查看详情"
                ) {
                    FFGlassDialogPresenter.shared.presentAlert(
                        title: "未能删除的项目",
                        message: detail,
                        iconSymbol: "exclamationmark.triangle.fill",
                        scope: .window)
                }
            }
        }
    }

    @objc func menuAddTag(_ sender: Any?) {
        presentTagEditorForSelection()
    }

    @objc func menuEditTags(_ sender: Any?) {
        presentTagEditorForSelection()
    }

    /// ⌥⌘T / 文件菜单：统一标签选择器。多选时只应用增删差异。
    private func presentTagEditorForSelection() {
        let files = activePaneViewModel.selectedFiles
        guard !files.isEmpty, let window else {
            NSSound.beep()
            return
        }
        let sets = files.map { Set(TagBridge.shared.getTags(path: $0.path).map(\.name)) }
        let commonNames = sets.dropFirst().reduce(sets.first ?? []) { $0.intersection($1) }
        let commonTags = TagCatalog.shared.tags.filter { commonNames.contains($0.name) }
        let dialog = TagSelectorDialog(paths: files.map(\.path),
                                       currentTags: commonTags,
                                       allTags: TagCatalog.shared.tags)
        dialog.beginSheetModal(for: window)
    }

    /// R4-28/R4-29：⌘I 切换活动面板的区内详情栏。
    /// 收起态→展开并填充当前选中；展开态→收起。取代原先挂在文件菜单、
    /// 标签写「显示简介」但实际只展开详情栏的入口（标签与行为不一致）。
    @objc func menuToggleDetailsBar(_ sender: Any?) {
        if windowDockCoordinator.model.state == .expanded {
            dockCollapseInspector()
        } else {
            showDetailsForActiveSelection()
        }
    }

    /// F9-C: 显示独立 FileInfoWindow（仿访达 Get Info）。
    /// 复用已有控制器并切换文件路径；窗口关闭后由 ARC 释放。
    /// - Parameter path: 文件绝对路径
    func showFileInfo(forPath path: String) {
        if let controller = fileInfoWindowController, controller.window != nil {
            controller.showInfoWindow(filePath: path)
        } else {
            let controller = FileInfoWindowController(filePath: path)
            fileInfoWindowController = controller
            controller.showWindow(nil)
        }
    }

    // MARK: - Wave2 P0-2：系统剪贴板互通 + 文本编辑分流

    /// 把选中项以 fileURL 写入系统剪贴板（NSPasteboard.general），实现 Finder 互通：
    /// 本应用 ⌘C/X 后可在 Finder/其他 App ⌘V 粘贴。同时保留内部 clipboardItems 双写
    /// （剪切/移动语义系统剪贴板无对应概念，仅由内部 clipboardOperation 跟踪）。
    private func writeFileURLsToGeneralPasteboard(paths: [String]) {
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(paths.map { NSURL(fileURLWithPath: $0) })
        // 同时提供文本形式路径（审查 Minor 5）：每行一个路径，
        // 提升 Finder 之外目标（终端/编辑器等）的粘贴互通
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    /// 读取系统剪贴板中的文件 URL（Finder 或本应用写入的 fileURL；纯文本等其他内容忽略）
    private func readFileURLsFromGeneralPasteboard() -> [String] {
        guard let urls = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else { return [] }
        return urls.map { $0.path }
    }

    /// Wave2 P0-2：文本编辑分流——firstResponder 处于文本编辑状态时把标准编辑 action
    /// 转发给文本系统（field editor / 可编辑文本框），返回 true 表示已处理。
    /// 覆盖所有可编辑控件：面板搜索框、内联重命名、新建文件夹弹窗、批量重命名、文件说明等。
    func dispatchToTextEditing(action: Selector) -> Bool {
        guard let firstResponder = window?.firstResponder else { return false }
        // NSTextField 编辑中 firstResponder 是其内部 field editor（NSTextView）
        if let textView = firstResponder as? NSTextView {
            NSApp.sendAction(action, to: textView, from: self)
            return true
        }
        // 少数场景 firstResponder 是可编辑 NSTextField 本身（未挂 field editor 时）。
        // 审查 Minor 4：对不可响应目标 action 的对象不转发（如未挂 field editor 的
        // NSTextField 对 paste:/cut: 无有效实现），回退文件操作语义，避免动作被静默吞掉
        if let textField = firstResponder as? NSTextField, textField.isEditable,
           textField.responds(to: action) {
            NSApp.sendAction(action, to: textField, from: self)
            return true
        }
        return false
    }

    /// 标准编辑 selector（编辑菜单 copy:）入口：文本编辑中转发给文本系统，否则文件复制
    @objc func copy(_ sender: Any?) {
        if dispatchToTextEditing(action: #selector(NSText.copy(_:))) { return }
        menuCopy(sender)
    }

    /// 标准编辑 selector（编辑菜单 cut:）入口：文本编辑中转发给文本系统，否则文件剪切
    @objc func cut(_ sender: Any?) {
        if dispatchToTextEditing(action: #selector(NSText.cut(_:))) { return }
        menuCut(sender)
    }

    /// 标准编辑 selector（编辑菜单 paste:）入口：文本编辑中转发给文本系统，否则文件粘贴
    @objc func paste(_ sender: Any?) {
        if dispatchToTextEditing(action: #selector(NSText.paste(_:))) { return }
        menuPaste(sender)
    }

    @objc func menuCopy(_ sender: Any?) {
        copyFilePathsToClipboard(activePaneViewModel.selectedFiles.map { $0.path })
    }

    func copyFilePathsToClipboard(_ paths: [String]) {
        clipboardItems = paths
        clipboardOperation = .copy
        // Wave2 P0-2：同步写入系统剪贴板（fileURL），Finder 可直接粘贴
        writeFileURLsToGeneralPasteboard(paths: clipboardItems)
    }

    @objc func menuCut(_ sender: Any?) {
        clipboardItems = activePaneViewModel.selectedFiles.map { $0.path }
        clipboardOperation = .cut
        // Wave2 P0-2：同步写入系统剪贴板（fileURL）；剪切→移动语义由 clipboardOperation 内部跟踪
        writeFileURLsToGeneralPasteboard(paths: clipboardItems)
    }

    @objc func menuPaste(_ sender: Any?) {
        // Wave2 P0-2：优先消费系统剪贴板的 fileURL（Finder 或其他 App 复制的文件）。
        // 系统剪贴板内容与内部记录一致（即本应用刚 ⌘C/X 写入）时走内部路径，
        // 保证剪切（移动）语义不丢；不一致或内部为空时按外部文件复制进当前目录。
        let generalPaths = readFileURLsFromGeneralPasteboard()
        if !generalPaths.isEmpty && generalPaths != clipboardItems {
            performPasteOperation(srcs: generalPaths, operation: .copy)
            return
        }
        guard !clipboardItems.isEmpty,
              let operation = clipboardOperation else { return }
        performPasteOperation(srcs: clipboardItems, operation: operation)
    }

    /// T03（Plan 07）· ⌥⌘V「将项目移到这里」：把剪贴板里的文件**移动**到当前目录。
    ///
    /// 与 `menuPaste` 的分工：粘贴跟随剪贴板语义（⌘C 复制 / ⌘X 剪切），而移动粘贴**恒为移动** ——
    /// 用户按 ⌥ 就是在说「不管我是怎么复制的，我要它搬过来」，这与 Finder 的 ⌥⌘V 逐字对齐。
    ///
    /// 三条守卫（缺一条都会造成真实事故）：
    /// ① 文本编辑态不劫持：`firstResponder` 是 NSTextView 时 ⌥⌘V 属于输入法/文本粘贴；
    /// ② 智能文件夹无真实目录，直接返回；
    /// ③ 过滤「源已在目标目录内」的自移动：同目录移动会命中冲突预检或产生 0 长度移动，
    ///    真机表现是弹出一个莫名其妙的冲突面板。
    /// 触发后清空内部剪贴板（`clipboardItems` / `clipboardOperation`），防止连按误移动第二批。
    @objc func menuMovePaste(_ sender: Any?) {
        if dispatchToTextEditing(action: #selector(NSText.paste(_:))) { return }
        guard SmartFolderActionPolicy.isAllowed(
            .paste, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        let destPath = activePaneViewModel.currentPath
        var sources = readFileURLsFromGeneralPasteboard()
        if sources.isEmpty { sources = clipboardItems }
        guard !sources.isEmpty else { NSSound.beep(); return }
        // 同目录源过滤：`standardizedFileURL` 收掉 `//` 与 `../`，避免「其实是同一个目录」漏判。
        let destKey = URL(fileURLWithPath: destPath).standardizedFileURL.path
        let movable = sources.filter {
            URL(fileURLWithPath: $0).deletingLastPathComponent().standardizedFileURL.path != destKey
        }
        guard !movable.isEmpty else { NSSound.beep(); return }
        performPasteOperation(srcs: movable, operation: .cut)
        clipboardItems = []
        clipboardOperation = nil
    }

    /// 粘贴落盘共用实现（既有跨面板粘贴的冲突预检 + 进度栏 + 撤销注册路径）：
    /// - srcs: 源路径列表（内部剪贴板项或系统剪贴板 fileURL）
    /// - operation: .copy 复制 / .cut 移动（外部文件一律 .copy）
    private func performPasteOperation(srcs: [String], operation: ClipboardOperation) {
        // B3 SF-4：智能文件夹是只读虚拟目录，没有真实目标目录可粘贴。
        guard SmartFolderActionPolicy.isAllowed(
            .paste, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        let destPath = activePaneViewModel.currentPath

        // 任务 10：冲突预检与解决（替换/保留两者/跳过）
        let conflictPlan = ConflictResolver.resolveConflicts(
            srcPaths: srcs,
            destDir: destPath,
            window: window
        )
        guard !conflictPlan.isEmpty else { return }

        // 批次 1 B1-05：剪切粘贴属于移动，按开关确认
        if case .cut = operation,
           MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: true),
           !MoveConfirmation.confirmSynchronously(count: conflictPlan.count,
                                                  destination: destPath,
                                                  window: window) {
            return
        }

        // 任务 F11-9：粘贴也属于复制/移动操作，展示底部进度栏反馈
        let operationName: String
        switch operation {
        case .copy: operationName = "复制"
        case .cut: operationName = "移动"
        }
        let totalCount = conflictPlan.count
        taskProgressBar.startDirectProgress(operation: operationName,
                                            totalCount: totalCount,
                                            destinationPath: destPath)
        showProgressBar(animated: true)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let total = conflictPlan.count
                let srcs = conflictPlan.normalSrcs
                let allSrcs = srcs + conflictPlan.keepBoth.map { $0.src }
                var success: Int
                let isMove: Bool
                switch operation {
                case .copy:
                    isMove = false
                    // 任务 F11-9：传入 progress 回调，实时更新底部进度栏
                    success = try CoreBridge.shared.parallelCopy(srcs: srcs, dstDir: destPath) { completed, total in
                        let opName = operationName
                        DispatchQueue.main.async { [weak self] in
                            self?.taskProgressBar.updateDirectProgress(
                                operation: opName,
                                currentFileName: nil,
                                completed: completed,
                                total: total
                            )
                        }
                    }
                case .cut:
                    isMove = true
                    success = try CoreBridge.shared.parallelMove(srcs: srcs, dstDir: destPath) { completed, total in
                        let opName = operationName
                        DispatchQueue.main.async { [weak self] in
                            self?.taskProgressBar.updateDirectProgress(
                                operation: opName,
                                currentFileName: nil,
                                completed: completed,
                                total: total
                            )
                        }
                    }
                }

                // 保留两者：逐项以改名后的目标名复制/移动（批量接口目标名取 lastPathComponent，无法表达改名）
                // 仅记录成功项为 (src, dst) 对，保持 src/dst 严格对齐，避免部分失败时 zip 静默截断
                var keepBothPairs: [(src: String, dst: String)] = []
                for pair in conflictPlan.keepBoth {
                    let dstFull = (destPath as NSString).appendingPathComponent(pair.dstName)
                    do {
                        switch operation {
                        case .copy:
                            try CoreBridge.shared.copyFile(src: pair.src, dst: dstFull)
                        case .cut:
                            try CoreBridge.shared.moveFile(src: pair.src, dst: dstFull)
                        }
                        success += 1
                        keepBothPairs.append((src: pair.src, dst: dstFull))
                    } catch {
                        // 单项失败：不计入 success，下方按 partial failure 统一提示
                    }
                }

                // I2: invalidate cache so the refresh sees the new state.
                // Destination always changes; for a move each source parent
                // directory also changes (items left those dirs). Best-effort.
                try? CoreBridge.shared.invalidateCache(path: destPath)
                if isMove {
                    let sourceDirs = Set(allSrcs.map { ($0 as NSString).deletingLastPathComponent })
                    for dir in sourceDirs where !dir.isEmpty {
                        try? CoreBridge.shared.invalidateCache(path: dir)
                    }
                }

                // I3: capture the detailed partial-failure message now
                // (getLastError is read-once) before the async UI refresh -
                // refresh -> listDirectory would otherwise consume it on its
                // own failure path. Appended to the user-facing alert.
                let partialDetail = (success < total) ? CoreBridge.shared.getLastError() : ""

                // 计算 dst 路径用于撤销注册（best-effort：假设都成功）。
                // 保留两者项仅计入成功者，normalDstPaths 与 keepBothPairs 顺序对齐，
                // undoPairs 由 src 列表 + 成功项组成，避免单项失败时 zip 错配 src↔dst
                let normalDstPaths = srcs.map { src -> String in
                    let name = (src as NSString).lastPathComponent
                    return (destPath as NSString).appendingPathComponent(name)
                }
                let undoPairs = zip(srcs, normalDstPaths).map { (src: $0, dst: $1) } + keepBothPairs

                // 复制凭证：在粘贴完成的同一后台批次里读取，随 pairs 一起捕获进撤销闭包。
                // 撤销时只用这份快照校验；目标被修改/替换/删除则跳过（绝不盲删）。
                // 只有整批成功才捕获：部分失败时（"替换"冲突下复制失败）目标位置可能
                // 仍是用户原有文件，捕获它会让 ⌘Z 把这份原有文件移入废纸篓。
                // 移动不需要凭证（撤销是移回源），保持原有移动语义。
                let copyReceipts: FFCopyReceiptBox? = !isMove
                    && FFCopyCaptureGate.shouldCapture(success: success, total: total)
                    ? FFCopyReceiptBox(FFCopyReceipt.readAll(paths: undoPairs.map { $0.dst }))
                    : nil

                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.activePaneViewModel.refresh()

                    // 任务 F11-9：标记粘贴进度完成，2 秒后淡出收起
                    self.taskProgressBar.completeDirectProgress(operation: operationName, count: success)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                        self?.hideProgressBar(animated: true)
                    }

                    // 注册撤销（仅当至少一个成功；best-effort）
                    // 问题 9：粘贴操作注册撤销（复制→删除目标；移动→移回源）
                    if success > 0 {
                        if isMove {
                            let pairs = undoPairs
                            let actionName = "移动 \(success) 个项目"
                            self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                                // undo: 移回原位。undoMoveBack 会同步注册 redo（redoMove），
                                // 而 redoMove 处理器内又会注册反向 undo（= undoMoveBack），
                                // 从而形成无限撤销/重做闭环。
                                ctrl.undoMoveBack(pairs: pairs, actionName: actionName)
                            }
                            self.ffUndoManager.setActionName(actionName)
                        } else {
                            let pairs = undoPairs
                            // 整批未全部成功时 copyReceipts 为 nil：空凭证盒 => 撤销全部跳过。
                            let receipts = copyReceipts ?? FFCopyReceiptBox()
                            let actionName = "复制 \(success) 个项目"
                            self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                                // undo: 校验凭证后把复制项移入废纸篓。undoDeleteCopied 会同步注册 redo（redoCopy），
                                // 而 redoCopy 处理器内又会注册反向 undo（= undoDeleteCopied），
                                // 从而形成无限撤销/重做闭环。
                                ctrl.undoDeleteCopied(pairs: pairs, receipts: receipts, actionName: actionName)
                            }
                            self.ffUndoManager.setActionName(actionName)
                        }
                    }

                    if success < total {
                        self.showError(error: NSError(
                            domain: "FlowFinder", code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "\(total - success) 个项目粘贴失败：\(partialDetail)"])
                        )
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.showError(error: error)
                    // 任务 F11-9：失败时也收起进度栏
                    self?.taskProgressBar.hide()
                    self?.hideProgressBar(animated: true)
                }
            }
        }
    }

    // MARK: - 撤销辅助（问题 9）

    /// 撤销"移动"：把文件移回源位置，并同步注册 redo（redoMove）。
    /// redoMove 处理器内又会注册反向 undo（= undoMoveBack），从而形成无限撤销/重做闭环：
    /// 撤销→重做→撤销→重做…可无限进行。文件操作经 undoRedoQueue 串行化，排队在上一操作之后，避免竞态。
    func undoMoveBack(pairs: [(src: String, dst: String)], actionName: String) {
        // 必须先注册 redo 再排队文件操作：registerUndo 在撤销会话内（isUndoing）会路由到 redo 栈，
        // 而文件操作异步执行，需先建立 redo 栈再排队，否则重做栈可能为空。
        undoManager?.registerUndo(withTarget: self) { ctrl in
            ctrl.redoMove(pairs: pairs, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        Self.undoRedoQueue.async { [weak self] in
            for pair in pairs {
                try? CoreBridge.shared.moveFile(src: pair.dst, dst: pair.src)
            }
            DispatchQueue.main.async {
                self?.refreshPane(.left)
                self?.refreshPane(.right)
            }
        }
    }

    /// 重做"移动"：把文件再次移动到目标位置（与初始移动相同）。
    /// 处理器内同步注册反向 undo（undoMoveBack，路由到 undo 栈，isRedoing == true），
    /// 从而形成无限撤销/重做闭环。
    func redoMove(pairs: [(src: String, dst: String)], actionName: String) {
        // 先注册反向 undo 再排队文件操作：registerUndo 在重做会话内（isRedoing）路由到 undo 栈。
        undoManager?.registerUndo(withTarget: self) { ctrl in
            ctrl.undoMoveBack(pairs: pairs, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        Self.undoRedoQueue.async { [weak self] in
            for (src, dst) in pairs {
                try? CoreBridge.shared.moveFile(src: src, dst: dst)
            }
            DispatchQueue.main.async {
                self?.refreshPane(.left)
                self?.refreshPane(.right)
            }
        }
    }

    /// 撤销"复制"：校验目标仍是复制时那一份文件后移入废纸篓，并同步注册 redo（redoCopy）。
    /// redoCopy 处理器内又会注册反向 undo（= undoDeleteCopied），从而形成无限撤销/重做闭环：
    /// 撤销→重做→撤销→重做…可无限进行。文件操作经 undoRedoQueue 串行化，排队在上一操作之后，避免竞态。
    /// - Parameter receipts: 复制完成时读取的目标凭证；目标被修改/替换/删除时跳过，绝不盲删。
    func undoDeleteCopied(pairs: [(src: String, dst: String)], receipts: FFCopyReceiptBox, actionName: String) {
        // 必须先注册 redo 再排队文件操作：registerUndo 在撤销会话内（isUndoing）会路由到 redo 栈，
        // 而文件操作异步执行，需先建立 redo 栈再排队，否则重做栈可能为空。
        undoManager?.registerUndo(withTarget: self) { ctrl in
            ctrl.redoCopy(pairs: pairs, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        Self.undoRedoQueue.async { [weak self] in
            // v0.8.1 Task 4.1：改走全链原子撤销——预检全部目标凭证，
            // 中途失败就把已删的从废纸篓搬回去，绝不留「删一半」的中间态。
            let result = FFCopyUndoBatch.undo(pairs: pairs,
                                              receipts: receipts.snapshot(),
                                              remover: FFTrashRestoreMover())
            if let failure = result.failure {
                FFDebug.log("[UNDO] 批量撤销失败并已回滚：\(failure)")
            }
            if !result.skipped.isEmpty {
                FFDebug.log("[UNDO] 目标已变化/缺凭证，跳过 \(result.skipped.count) 项")
            }
            DispatchQueue.main.async {
                self?.refreshPane(.left)
                self?.refreshPane(.right)
            }
        }
    }

    /// 重做"复制"：重新复制目标文件（与初始复制相同）。
    /// 处理器内同步注册反向 undo（undoDeleteCopied，路由到 undo 栈，isRedoing == true），
    /// 从而形成无限撤销/重做闭环。
    func redoCopy(pairs: [(src: String, dst: String)], actionName: String) {
        // 重做会新建目标文件，撤销复制时的旧凭证必然失效：给本轮重做一个新的凭证盒，
        // 复制成功后在 undoRedoQueue 上填充（撤销时只用这份快照，绝不在撤销时读文件）。
        let receipts = FFCopyReceiptBox()
        // 先注册反向 undo 再排队文件操作：registerUndo 在重做会话内（isRedoing）路由到 undo 栈。
        undoManager?.registerUndo(withTarget: self) { ctrl in
            ctrl.undoDeleteCopied(pairs: pairs, receipts: receipts, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        Self.undoRedoQueue.async { [weak self] in
            var copied: [String] = []
            for (src, dst) in pairs {
                do {
                    try CoreBridge.shared.copyFile(src: src, dst: dst)
                    copied.append(dst)
                } catch {
                    FFDebug.log("[REDO] 复制失败: \(dst) \(error)")
                }
            }
            receipts.replace(withPaths: copied)
            DispatchQueue.main.async {
                self?.refreshPane(.left)
                self?.refreshPane(.right)
            }
        }
    }

    // MARK: - FileListView 右键菜单通知处理

    @objc func handleFileListCopy(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        let vm = side == "left" ? leftPaneViewModel : rightPaneViewModel
        clipboardItems = vm.selectedFiles.map { $0.path }
        clipboardOperation = .copy
        // Wave2 P0-2：右键菜单复制路径同样写入系统剪贴板（Finder 互通）
        writeFileURLsToGeneralPasteboard(paths: clipboardItems)
        activatePane(side == "left" ? .left : .right)
    }

    @objc func handleFileListCut(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        let vm = side == "left" ? leftPaneViewModel : rightPaneViewModel
        clipboardItems = vm.selectedFiles.map { $0.path }
        clipboardOperation = .cut
        // Wave2 P0-2：右键菜单剪切路径同样写入系统剪贴板（Finder 互通）
        writeFileURLsToGeneralPasteboard(paths: clipboardItems)
        activatePane(side == "left" ? .left : .right)
    }

    @objc func handleFileListPaste(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        activatePane(side == "left" ? .left : .right)
        menuPaste(self)
    }

    @objc func handleFileListAddFavorite(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知，避免收藏重复添加
        guard isOwnPaneNotification(notification) else { return }
        guard let name = notification.userInfo?["name"] as? String,
              let path = notification.userInfo?["path"] as? String else { return }
        sidebarView.addFavorite(name: name, path: path)
    }

    // MARK: - Cross-Pane Operations

    @objc func handleFileListCopyToOther(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        // 问题12修复：取出右键点击文件路径，传入操作方法做空选兜底
        let clickedPath = notification.userInfo?["clickedPath"] as? String
        // N06：右键「复制到 ▸ 某张卡」与「选择其他文件夹…」都走这条通知。
        let destPath = notification.userInfo?["destPath"] as? String
        if (notification.userInfo?["chooseFolder"] as? Bool) == true {
            chooseDestinationFolder(sourceSlot: (notification.userInfo?["slot"] as? Int) ?? activePaneSlot,
                                    isMove: false)
            return
        }
        let slot = (notification.userInfo?["slot"] as? Int) ?? (side == "left" ? 0 : 1)
        performCrossPaneOperation(side: side, isMove: false, clickedPath: clickedPath,
                                  destPath: destPath,
                                  sourceSlot: slot)
    }

    @objc func handleFileListMoveToOther(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        // 问题12修复：取出右键点击文件路径，传入操作方法做空选兜底
        let clickedPath = notification.userInfo?["clickedPath"] as? String
        // N06：右键「移动到 ▸ 某张卡」与「选择其他文件夹…」都走这条通知。
        let destPath = notification.userInfo?["destPath"] as? String
        if (notification.userInfo?["chooseFolder"] as? Bool) == true {
            chooseDestinationFolder(sourceSlot: (notification.userInfo?["slot"] as? Int) ?? activePaneSlot,
                                    isMove: true)
            return
        }
        let slot = (notification.userInfo?["slot"] as? Int) ?? (side == "left" ? 0 : 1)
        performCrossPaneOperation(side: side, isMove: true, clickedPath: clickedPath,
                                  destPath: destPath,
                                  sourceSlot: slot)
    }

    @objc func handleFileListOpenInOther(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String,
              let path = notification.userInfo?["path"] as? String else { return }
        let destVM: PaneViewModel = side == "left" ? rightPaneViewModel : leftPaneViewModel
        destVM.navigate(to: path)
        let destSide: PaneSide = side == "left" ? .right : .left
        activatePane(destSide)
    }

    /// 执行跨面板复制/移动操作
    /// 任务 F11-9（问题1）：增加底部进度栏反馈，避免大文件复制/移动时"无提示"误以为不生效
    /// 问题12修复：
    ///   1. 空选兜底——无选中时使用右键点击的文件（clickedPath）作为操作对象，不再静默返回
    ///   2. 同目录保护——源与目标为同一目录时提示并返回
    ///   3. 改用 parallelMove/parallelCopy 批量接口，解决跨卷 move 失败问题
    ///      （parallelMove 内部对跨卷移动自动回退为复制+删除）
    /// N06（2026-12-02）：支持「指定目标目录」与「指定源槽位」。
    ///
    /// 旧签名只能落到「对侧面板的 currentPath」，于是三件事都做不到：
    /// ① 底坞气泡里选中第三张卡的目标；② 右键「移动到 ▸ 某张卡」；
    /// ③ 面板里「选择其他文件夹…」挑一个不在任何卡里的目录。
    /// 新增两个可选参数后，目标路径由调用方给出，源槽位也不再被压成左右二元
    /// （第三栏 = 槽位 2）。其余链路（同目录保护 / 空选兜底 / 冲突 / 撤销 / 进度）
    /// 一行未动。
    func performCrossPaneOperation(side: String,
                                   isMove: Bool,
                                   clickedPath: String? = nil,
                                   destPath explicitDestPath: String? = nil,
                                   sourceSlot explicitSourceSlot: Int? = nil) {
        let sourceSlot = explicitSourceSlot ?? (side == "left" ? 0 : 1)
        let sourceVM: PaneViewModel = viewModel(slot: sourceSlot)
        let destSlot = explicitDestPath == nil ? (sourceSlot == 0 ? 1 : 0) : sourceSlot
        let destVM: PaneViewModel = viewModel(slot: destSlot)
        // B3 SF-4：目标面板是智能文件夹（只读虚拟目录）时不能复制/移动进去。
        // 用户在 NSOpenPanel 里挑的真实目录不适用这条（那条路径不是虚拟目录）。
        guard explicitDestPath != nil
                || SmartFolderActionPolicy.isAllowed(.paste, isSmartFolder: destVM.isSmartFolder) else {
            return
        }
        let destPath = explicitDestPath ?? destVM.currentPath

        // 问题12修复：同目录保护——源与目标为同一目录，操作无意义
        if sourceVM.currentPath == destPath {
            FFGlassToast.show(kind: .info,
                              title: "无法操作",
                              message: "目标目录与源目录相同，请先切换对侧面板到其他目录。",
                              scope: .window)
            return
        }

        // 问题12修复：空选兜底——无选中文件时使用右键点击的文件作为操作对象
        var selectedFiles = sourceVM.selectedFiles
        if selectedFiles.isEmpty, let path = clickedPath, !path.isEmpty {
            let name = (path as NSString).lastPathComponent
            let isDir = (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
            selectedFiles = [FileEntry(path: path, name: name, isDirectory: isDir, isFile: !isDir)]
        }
        guard !selectedFiles.isEmpty else {
            FFGlassToast.show(
                kind: .info,
                title: "无选中文件",
                message: "请先选择要\(isMove ? "移动" : "复制")的文件，或在文件上右键选择操作。",
                scope: .window)
            return
        }

        // 批次 1 B1-05：移动前确认（复制不拦）
        if MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: isMove),
           !MoveConfirmation.confirmSynchronously(count: selectedFiles.count,
                                                  destination: destPath,
                                                  window: window) {
            return
        }

        // 修复问题4：跨面板移动/复制重名时不再自动"副本N"后缀，改为弹出冲突对话框
        // （替换/保留两者/跳过，与拖拽/粘贴路径一致，走 ConflictResolver）。
        let operationName = isMove ? "移动" : "复制"
        let srcPaths = selectedFiles.map { $0.path }
        let conflictPlan = ConflictResolver.resolveConflicts(
            srcPaths: srcPaths,
            destDir: destPath,
            window: window
        )
        guard !conflictPlan.isEmpty else { return }

        let totalCount = conflictPlan.count
        taskProgressBar.startDirectProgress(operation: operationName,
                                            totalCount: totalCount,
                                            destinationPath: destPath)
        showProgressBar(animated: true)

        // 无冲突/替换项走批量接口；保留两者项逐项改名复制/移动（与 menuPaste 一致）
        let batchSrcs = conflictPlan.normalSrcs
        let keepBothPairs = conflictPlan.keepBoth

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var successCount = 0
            var failedFiles: [(String, Error)] = []
            // 记录每个成功操作的 (src, dst) 用于撤销注册
            var movedOrCopied: [(src: String, dst: String)] = []
            var completed = 0

            // 跨卷安全移动：moveFile 跨卷会失败，失败时回退 copyFile + deleteFile
            func safeMove(src: String, dst: String) throws {
                do {
                    try CoreBridge.shared.moveFile(src: src, dst: dst)
                } catch {
                    try CoreBridge.shared.copyFile(src: src, dst: dst)
                    try CoreBridge.shared.deleteFile(path: src)
                }
            }

            // 1) 批量处理无冲突/替换文件（parallel 接口，跨卷移动自动回退复制+删除）
            if !batchSrcs.isEmpty {
                let batchSrcList = batchSrcs
                let batchCount = batchSrcList.count
                let progressHandler: ((Int, Int) -> Void)? = { done, _ in
                    let displayDone = done
                    DispatchQueue.main.async { [weak self] in
                        self?.taskProgressBar.updateDirectProgress(
                            operation: operationName,
                            currentFileName: "正在\(operationName)…",
                            completed: displayDone,
                            total: totalCount
                        )
                    }
                }
                do {
                    let ok = isMove
                        ? try CoreBridge.shared.parallelMove(srcs: batchSrcList, dstDir: destPath, progress: progressHandler)
                        : try CoreBridge.shared.parallelCopy(srcs: batchSrcList, dstDir: destPath, progress: progressHandler)
                    successCount += ok
                    for src in batchSrcList {
                        movedOrCopied.append((src: src, dst: (destPath as NSString).appendingPathComponent((src as NSString).lastPathComponent)))
                    }
                } catch {
                    // 批量失败：将每个文件记为失败
                    for src in batchSrcList {
                        failedFiles.append(((src as NSString).lastPathComponent, error))
                    }
                }
                completed += batchCount
                let c = completed
                DispatchQueue.main.async { [weak self] in
                    self?.taskProgressBar.updateDirectProgress(
                        operation: operationName,
                        currentFileName: "正在\(operationName)…",
                        completed: min(c, totalCount),
                        total: totalCount
                    )
                }
            }

            // 2) 逐个处理"保留两者"文件（按用户选择的副本名复制/移动）
            for pair in keepBothPairs {
                let dstPath = (destPath as NSString).appendingPathComponent(pair.dstName)
                let preCompleted = completed
                DispatchQueue.main.async { [weak self] in
                    self?.taskProgressBar.updateDirectProgress(
                        operation: operationName,
                        currentFileName: pair.dstName,
                        completed: preCompleted,
                        total: totalCount
                    )
                }
                do {
                    if isMove {
                        try safeMove(src: pair.src, dst: dstPath)
                    } else {
                        try CoreBridge.shared.copyFile(src: pair.src, dst: dstPath)
                    }
                    movedOrCopied.append((src: pair.src, dst: dstPath))
                    successCount += 1
                } catch {
                    failedFiles.append((pair.dstName, error))
                }
                completed += 1
                let c = completed
                DispatchQueue.main.async { [weak self] in
                    self?.taskProgressBar.updateDirectProgress(
                        operation: operationName,
                        currentFileName: pair.dstName,
                        completed: min(c, totalCount),
                        total: totalCount
                    )
                }
            }

            // 失效缓存：跨面板操作改变了源目录和目标目录的文件列表，
            // 必须在 refresh 之前失效缓存，否则 refresh 会命中过期缓存
            try? CoreBridge.shared.invalidateCache(path: destPath)
            if isMove {
                let sourceDir = (selectedFiles.first?.path as NSString?)?.deletingLastPathComponent ?? ""
                if !sourceDir.isEmpty {
                    try? CoreBridge.shared.invalidateCache(path: sourceDir)
                }
            }

            // 复制凭证：在复制完成的同一后台批次里读取，随 pairs 一起捕获进撤销闭包。
            // 撤销时只用这份快照校验；目标被修改/替换/删除则跳过（绝不盲删）。
            // 只有整批成功才捕获：部分失败时（"替换"冲突下复制失败）目标位置可能
            // 仍是用户原有文件，捕获它会让 ⌘Z 把这份原有文件移入废纸篓。
            // 移动不需要凭证（撤销是移回源），保持原有移动语义。
            let copyReceipts: FFCopyReceiptBox? = !isMove
                && FFCopyCaptureGate.shouldCapture(success: successCount, total: totalCount)
                ? FFCopyReceiptBox(FFCopyReceipt.readAll(paths: movedOrCopied.map { $0.dst }))
                : nil

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                // 刷新双方面板
                sourceVM.refresh()
                destVM.refresh()

                // 任务 F11-9：标记进度完成，显示"复制/移动完成：N 个项目"，2 秒后淡出收起
                self.taskProgressBar.completeDirectProgress(operation: operationName, count: successCount)
                // 延迟 2.2 秒收起进度栏（比 TaskProgressBar 内部 2.0s 淡出稍晚，确保淡出动画完成后再收起高度）
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                    self?.hideProgressBar(animated: true)
                }

                // 注册撤销（仅对成功的操作）
                if !movedOrCopied.isEmpty {
                    let undoItems = movedOrCopied
                    if isMove {
                        let actionName = "移动 \(undoItems.count) 个项目"
                        self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                            // undo: 移回原位。undoMoveBack 会同步注册 redo（redoMove），
                            // 而 redoMove 处理器内又会注册反向 undo（= undoMoveBack），
                            // 从而形成无限撤销/重做闭环。
                            ctrl.undoMoveBack(pairs: undoItems, actionName: actionName)
                        }
                        self.ffUndoManager.setActionName(actionName)
                    } else {
                        // 整批未全部成功时 copyReceipts 为 nil：空凭证盒 => 撤销全部跳过。
                        let receipts = copyReceipts ?? FFCopyReceiptBox()
                        let actionName = "复制 \(undoItems.count) 个项目"
                        self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                            // undo: 校验凭证后把复制项移入废纸篓。undoDeleteCopied 会同步注册 redo（redoCopy），
                            // 而 redoCopy 处理器内又会注册反向 undo（= undoDeleteCopied），
                            // 从而形成无限撤销/重做闭环。
                            ctrl.undoDeleteCopied(pairs: undoItems, receipts: receipts, actionName: actionName)
                        }
                        self.ffUndoManager.setActionName(actionName)
                    }
                }

                // 显示错误（如果有）
                if !failedFiles.isEmpty {
                    let fileNames = failedFiles.map { $0.0 }.joined(separator: ", ")
                    self.showError(error: NSError(domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "\(failedFiles.count) 个文件操作失败: \(fileNames)"]))
                }
            }
        }
    }

    // MARK: - Menu Bar Cross-Pane Actions

    /// N06：目标气泡里的一项所携带的上下文。
    /// NSMenuItem.representedObject 要能在 ObjC 侧存活，所以用 NSObject 子类而不是 Swift struct。
    final class FFCrossPaneTargetPayload: NSObject {
        let destPath: String?
        let sourceSlot: Int
        let isMove: Bool
        init(destPath: String?, sourceSlot: Int, isMove: Bool) {
            self.destPath = destPath
            self.sourceSlot = sourceSlot
            self.isMove = isMove
        }
    }

    @objc func menuCopyToOther(_ sender: Any?) {
        routeCrossPaneShortcut(isMove: false)
    }

    @objc func menuMoveToOther(_ sender: Any?) {
        routeCrossPaneShortcut(isMove: true)
    }

    /// N06（2026-12-02）：⌘⇧C / ⌘⇧X 与底坞、右键走同一条路由。
    ///
    /// 为什么不再直接「送对侧」：三栏之后「对侧」不是一个确定目标，同一张源卡可能有
    /// 2–5 个可写目录卡（同屏可见 + 轨道堆叠）。规则收敛成一条——
    /// **目标恰好 1 个就直接执行（保留旧快捷键的零点击手感），否则弹同款目标气泡**。
    /// 单栏时目标数为 0，同样弹气泡（里面只剩「选择其他文件夹…」），不再静默无反应。
    private func routeCrossPaneShortcut(isMove: Bool) {
        let slot = activePaneSlot
        let targets = dockMoveTargets(sourceSlot: slot)
        if targets.count == 1, let only = targets.first {
            performCrossPaneOperation(side: slot == 0 ? "left" : "right",
                                      isMove: isMove,
                                      destPath: only.id,
                                      sourceSlot: slot)
        } else {
            presentCrossPaneTargetPicker(isMove: isMove, sourceSlot: slot)
        }
    }

    /// 弹「移动到 ▸ / 复制到 ▸」同款目标气泡（右键子菜单与 ⌘⇧X/⌘⇧C 共用一份构建逻辑）。
    ///
    /// 用 NSMenu.popUp 而不是 NSPopover：菜单能贴着鼠标点弹出、自带键盘上下选择、
    /// 点外部自动关闭，与右键子菜单完全同一套交互语义（用户不需要学第二种）。
    func presentCrossPaneTargetPicker(isMove: Bool, sourceSlot: Int) {
        let vm = viewModel(slot: sourceSlot)
        guard !vm.selectedFiles.isEmpty else {
            NSSound.beep()
            return
        }
        let targets = dockMoveTargets(sourceSlot: sourceSlot)
        let menu = NSMenu(title: isMove ? "移动到" : "复制到")
        for group in [FFDockMoveTargetGroup.visible, .stacked] {
            let rows = targets.filter { $0.group == group }
            guard !rows.isEmpty else { continue }
            if group == .stacked { menu.addItem(.separator()) }
            // 分组标题不可点：它是分组说明，不是目标（点它没有任何语义）。
            let header = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for target in rows {
                let item = NSMenuItem(title: target.name,
                                      action: #selector(handleCrossPaneTargetItem(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = FFCrossPaneTargetPayload(destPath: target.id,
                                                                 sourceSlot: sourceSlot,
                                                                 isMove: isMove)
                item.toolTip = target.id
                item.image = FFIcon.template(.folder, size: FFIcon.Metrics.menu)
                menu.addItem(item)
            }
        }
        if !targets.isEmpty { menu.addItem(.separator()) }
        let choose = NSMenuItem(title: "选择其他文件夹…",
                                action: #selector(handleCrossPaneChooseFolderItem(_:)),
                                keyEquivalent: "")
        choose.target = self
        choose.representedObject = FFCrossPaneTargetPayload(destPath: nil,
                                                            sourceSlot: sourceSlot,
                                                            isMove: isMove)
        choose.image = FFIcon.template(.folderPlus, size: FFIcon.Metrics.menu)
        menu.addItem(choose)

        guard let window = self.window, let host = window.contentView else { return }
        let screenPoint = NSEvent.mouseLocation
        let inWindow = window.convertPoint(fromScreen: screenPoint)
        let inHost = host.convert(inWindow, from: nil)
        menu.popUp(positioning: nil, at: inHost, in: host)
    }

    /// 气泡里选中某张目标卡：把它的目录当 destPath 走同一条跨面板链。
    @objc func handleCrossPaneTargetItem(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? FFCrossPaneTargetPayload,
              let destPath = payload.destPath else { return }
        performCrossPaneOperation(side: payload.sourceSlot == 0 ? "left" : "right",
                                  isMove: payload.isMove,
                                  destPath: destPath,
                                  sourceSlot: payload.sourceSlot)
    }

    /// 气泡里「选择其他文件夹…」：交回 NSOpenPanel（与底坞同一个出口）。
    @objc func handleCrossPaneChooseFolderItem(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? FFCrossPaneTargetPayload else { return }
        chooseDestinationFolder(sourceSlot: payload.sourceSlot, isMove: payload.isMove)
    }

    /// N06（2026-12-02）：底坞「选择其他文件夹…」→ NSOpenPanel → 同一条跨面板移动链。
    ///
    /// 为什么不新写一条 IO：冲突预检 / 进度 / 撤销注册 / 失败汇总全在
    /// performCrossPaneOperation 里，重写一遍必然与既有行为分叉（尤其撤销）。
    /// 这里只负责「让用户挑一个目录」并把它当 destPath 传进去。
    func chooseDestinationFolderAndMove(sourceSlot: Int) {
        chooseDestinationFolder(sourceSlot: sourceSlot, isMove: true)
    }

    /// 复制版的「选择其他文件夹…」。
    func chooseDestinationFolderAndCopy(sourceSlot: Int) {
        chooseDestinationFolder(sourceSlot: sourceSlot, isMove: false)
    }

    /// N06：挑一个不在任何卡里的目录作为目标（移动 / 复制共用）。
    func chooseDestinationFolder(sourceSlot: Int, isMove: Bool) {
        let vm = viewModel(slot: sourceSlot)
        guard !vm.selectedFiles.isEmpty else {
            NSSound.beep()
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = isMove ? "移动到此" : "复制到此"
        panel.message = "选择要把 \(vm.selectedFiles.count) 个项目\(isMove ? "移动" : "复制")到的文件夹"
        if !vm.currentPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: vm.currentPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        performCrossPaneOperation(side: sourceSlot == 0 ? "left" : "right",
                                  isMove: isMove,
                                  destPath: url.path,
                                  sourceSlot: sourceSlot)
    }

    @objc func menuOpenInOther(_ sender: Any?) {
        guard let entry = activePaneViewModel.selectedFiles.first,
              entry.isDirectory else { return }
        let destVM: PaneViewModel = activePane == .left ? rightPaneViewModel : leftPaneViewModel
        destVM.navigate(to: entry.path)
        activatePane(activePane == .left ? .right : .left)
    }

    @objc func menuSelectAll(_ sender: Any?) {
        // Wave2 P0-2：文本编辑中 ⌘A 必须是文本全选（搜索框/重命名弹窗等），不能劫持为文件全选。
        // 注：全选菜单项保留 menuSelectAll: selector——NSTableView/NSCollectionView 原生实现
        // selectAll:（会拦截并按显示行选中，与分组展示/视图模型选中态不同步），
        // 故文本分流在该方法内部完成，文件列表行为与历史完全一致。
        if dispatchToTextEditing(action: #selector(NSText.selectAll(_:))) { return }
        activePaneViewModel.selectAll()
    }

    @objc func menuRename(_ sender: Any?) {
        // Wave2 P1：改调内联重命名（与 Enter 行为一致，消除弹窗式/内联两套行为——审计 P1-5）。
        // 内联重命名由活动面板视图的 FFPaneActionsController 统一实现（需单选 + cell 已实例化）。
        guard activePaneViewModel.selectedFiles.count == 1 else { return }
        let isGrid = activePaneViewModel.state.viewMode == .grid
        let listView = activePane == .left ? leftFileListView : rightFileListView
        let gridView = activePane == .left ? leftFileGridView : rightFileGridView
        if isGrid {
            gridView?.actionsController.beginInlineRename()
        } else {
            listView?.actionsController.beginInlineRename()
        }
    }

    @objc func menuBatchRename(_ sender: Any?) {
        let selected = activePaneViewModel.selectedFiles
        guard selected.count >= 2 else { return }
        BatchRenameWindowController.shared.showWindow(selectedFiles: selected, paneViewModel: activePaneViewModel)
    }

    // MARK: - v0.8.1 Task 4.4 · 卡片文本编辑（⌘S 原子保存）

    /// 焦点所在的文本编辑卡片：从 firstResponder 沿 superview 链向上找。
    ///
    /// 严格按焦点评判——焦点不在编辑卡时 ⌘S 不响应（PLAN 模块 D 第 3 条）。
    func focusedTextEditorCard() -> FFTextEditorCardView? {
        guard var view = window?.firstResponder as? NSView else { return nil }
        while true {
            if let card = view as? FFTextEditorCardView { return card }
            guard let parent = view.superview else { return nil }
            view = parent
        }
    }

    @objc func menuSaveFocusedCard(_ sender: Any?) {
        guard let card = focusedTextEditorCard() else { return }
        _ = card.saveNow()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // Bug 8 修复：先 guard action 非 nil（separator 等无 action 项不会进入此回调，
        // 但仍做防御性检查），避免后续比较中误访问
        guard let action = item.action else { return false }

        let hasSelection = !activePaneViewModel.selectedFiles.isEmpty

        switch action {
        case #selector(menuSaveFocusedCard(_:)):
            // 只在焦点卡是文本编辑卡时可用；没有编辑卡时菜单项置灰。
            guard let card = focusedTextEditorCard() else { return false }
            return !card.isReadonly
        case #selector(menuBatchRename(_:)):
            // R4-11：禁用时说明阈值，否则用户只知道「点了没反应」
            let enough = activePaneViewModel.selectedFiles.count >= 2
            item.toolTip = enough ? nil : FFNaming.batchRenameRequires
            return enough
        // R4-20：粘贴原先落到 default 恒为 true，空剪贴板也是亮的
        // B3 SF-4：智能文件夹是只读虚拟目录，粘贴必须置灰。
        case #selector(NSText.paste(_:)):
            guard !activePaneViewModel.isSmartFolder else { return false }
            return NSPasteboard.general.availableType(from: [.fileURL, .string]) != nil
        // T03（Plan 07）：⌥⌘V 移动粘贴的可用性与粘贴同源（有文件剪贴板 + 非智能文件夹），
        // 但只认**文件** URL：把一段文字「移动」过来没有是语义的。
        case #selector(menuMovePaste(_:)):
            guard !activePaneViewModel.isSmartFolder else { return false }
            return !readFileURLsFromGeneralPasteboard().isEmpty || !clipboardItems.isEmpty
        // B3 SF-4：新建文件夹同理（⇧⌘N 与菜单）。
        case #selector(menuNewFolder(_:)):
            return !activePaneViewModel.isSmartFolder
        // v0.8.1 Task 4.3：终端抽屉开关态反映在对勾上（菜单项恒可用）。
        case #selector(menuToggleTerminalDrawer(_:)):
            // H04：打勾跟活动面板自己的终端状态走（另一侧开着不代表这一侧开着）。
            item.state = isTerminalOpen(activePane) ? .on : .off
            return true
        // R4-10：撤销/重做从右键菜单挪回 编辑 菜单后，这里补上状态校验——
        // 否则栈为空时菜单亮着、点了没反应。
        // Plan 09.3：`‹` `›` `↑` 三个菜单项的可用态与顶栏同源 —— 焦点卡不支持历史导航
        // （起始页 / 标签管理 / 查重 / 同步 / 预览…）、或已到栈底 / 根目录时置灰，
        // 免得菜单亮着点下去毫无反应。
        case #selector(menuGoBack(_:)):
            return topBarContextDescriptor().canGoBack
        case #selector(menuGoForward(_:)):
            return topBarContextDescriptor().canGoForward
        case #selector(menuGoUp(_:)):
            return topBarContextDescriptor().canGoUp
        case NSSelectorFromString("undo:"):
            return ffUndoManager.canUndo
        case NSSelectorFromString("redo:"):
            return ffUndoManager.canRedo
        // B7 #6 + R4-20：跨面板项要求「双面板 + 有选中」；
        // 「在对侧面板打开」再额外要求选中项是目录。
        // 注意：同一 selector 不能出现在两个 case 分组里——Swift 只会命中第一个，
        // 原先的重复分组让后半条规则成了死代码。
        case #selector(menuCopyToOther(_:)),
             #selector(menuMoveToOther(_:)):
            let otherVM = activePane == .left ? rightPaneViewModel : leftPaneViewModel
            // B3 SF-4：目标面板是智能文件夹时无法写入。
            return !isSinglePaneMode && hasSelection && !otherVM.isSmartFolder
        case #selector(menuOpenInOther(_:)):
            return !isSinglePaneMode && (activePaneViewModel.selectedFiles.first?.isDirectory ?? false)
        // Wave2 P0-4：「显示隐藏文件」菜单项展示当前开关状态（对勾）
        case #selector(menuToggleHiddenFiles(_:)):
            item.state = Defaults[.showHiddenFiles] ? .on : .off
            return true
        // Bug 8 修复：对需要选中文本才能生效的菜单项做防御性校验，避免无选中时误触导致后续 nil 访问
        // Wave2 P0-2：剪切/复制已改标准 selector（copy:/cut:），校验同步跟随；
        // 文本编辑中校验不会走到这里（field editor 在响应链前端优先响应并校验）
        case #selector(menuOpen(_:)),
             #selector(menuMoveToTrash(_:)),
             #selector(NSText.copy(_:)),
             #selector(NSText.cut(_:)),
             #selector(menuCopyPaths(_:)),
             #selector(menuEditTags(_:)):
            return hasSelection
        // B3 SF-4：⌘D 会在「当前目录」写新文件；智能文件夹是虚拟目录，必须禁用。
        case #selector(menuDuplicateSelected(_:)):
            return hasSelection && !activePaneViewModel.isSmartFolder
        // B3 SF-4 review minor：目录范围工具在智能文件夹里没有真实目录可作用
        // （path 是 `.savedSearch` 文件），置灰而不是扫描/预填一个文件路径。
        case #selector(menuDuplicateScan(_:)),
             #selector(menuBatchOrganize(_:)),
             #selector(menuGoToFolder(_:)):
            return SmartFolderActionPolicy.isAllowed(.directoryTool,
                                                     isSmartFolder: activePaneViewModel.isSmartFolder)
        // 内联重命名仅支持单选，多选时菜单项应禁用（审查 Minor 1），
        // 与 menuRename action 内 count == 1 的前置校验保持一致
        // v0.8.1 Task 2.3：AI 输入条常开可点（打开/关闭由它自己判断）。
        case #selector(menuAICommand(_:)):
            return true
        case #selector(menuRename(_:)):
            return activePaneViewModel.selectedFiles.count == 1
        default:
            return true
        }
    }

    @objc func menuListView(_ sender: Any?) {
        activePaneViewModel.setViewMode(.list)
        updateViewMode(side: activePane, mode: .list)
    }

    @objc func menuGridView(_ sender: Any?) {
        activePaneViewModel.setViewMode(.grid)
        updateViewMode(side: activePane, mode: .grid)
    }

    @objc func menuToggleHiddenFiles(_ sender: Any?) {
        // Wave2 P0-4：接通真实状态翻转（与 PaneToolbar.toggleShowHidden 同一路径）：
        // 状态存 UserDefaults + 广播 refreshHiddenFiles（两面板重新过滤刷新）
        Defaults[.showHiddenFiles].toggle()
        NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
    }

    @objc func menuRefresh(_ sender: Any?) {
        activePaneViewModel.refresh()
    }

    // Plan 09.3（2026-12-07）· 菜单导航与顶栏 / 快捷键收口到**同一条**链路。
    //
    // 缺陷：这三个动作原先一律打 `activePaneViewModel`（= `activePane` 那一侧的面板）。
    // 卡片流接管期同侧双卡同屏时，`activePane` 记的是**标签归属槽位**，而用户眼睛盯着的是
    // **渲染焦点卡**（见 `containerSlot(forCardID:)` 的 B01 注释）。两者分叉时，用户按 ⌘↑
    // 会把另一张卡的目录退掉 —— 与 09.2 修掉的顶栏哑按钮是同一类「点错对象」。
    //
    // 现在三个入口共用 `topBarGoBack/Forward/Up`：它们内部按 `focusedFolderNavigationSlot()`
    // 解析目标，工具卡聚焦时自动忽略（不越权去动背后隐藏面板）。
    @objc func menuGoBack(_ sender: Any?) {
        _ = topBarGoBack()
    }

    @objc func menuGoForward(_ sender: Any?) {
        _ = topBarGoForward()
    }

    @objc func menuGoUp(_ sender: Any?) {
        _ = topBarGoUp()
    }

    @objc func menuGoDesktop(_ sender: Any?) {
        let path = (FileManager.default.homeDirectoryForCurrentUser.path as NSString).appendingPathComponent("Desktop")
        activePaneViewModel.navigate(to: path)
    }

    @objc func menuGoDocuments(_ sender: Any?) {
        let path = (FileManager.default.homeDirectoryForCurrentUser.path as NSString).appendingPathComponent("Documents")
        activePaneViewModel.navigate(to: path)
    }

    @objc func menuGoDownloads(_ sender: Any?) {
        let path = (FileManager.default.homeDirectoryForCurrentUser.path as NSString).appendingPathComponent("Downloads")
        activePaneViewModel.navigate(to: path)
    }

    @objc func menuGoHome(_ sender: Any?) {
        activePaneViewModel.navigate(to: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    /// v0.8.1 Task 2.3 / Wave 1：⌘K / 工具菜单 / 底坞 ✦ 圆钮的统一入口。
    @objc func menuAICommand(_ sender: Any?) {
        let model = windowDockCoordinator.model
        if model.state == .aiCommand {
            dockCloseAI()
        } else {
            dockOpenAI()
        }
        syncAIModeAcrossPanes()
    }

    /// Kill Switch：右键底坞 ✦ → 关闭所有后台索引、卸载模型句柄、熄灭 AI 光效。
    @objc func menuToggleLocalAIKillSwitch(_ sender: Any?) {
        let next = !Defaults[.localAIEnabled]
        setLocalAIEnabled(next)
    }

    /// 全窗统一 AI 开关状态（唯一底坞的 ✦ 圆钮 / AI 条图标 / placeholder）。
    func syncAIModeAcrossPanes() {
        windowDockCoordinator.model.localAIEnabled = Defaults[.localAIEnabled]
        refreshWindowDock()
    }

    /// Kill Switch 落地：先关 AI 条，再切状态，最后把焦点还给文件列表。
    func setLocalAIEnabled(_ enabled: Bool) {
        Defaults[.localAIEnabled] = enabled
        let model = windowDockCoordinator.model
        if !enabled, model.state == .aiCommand { dockCloseAI() }
        model.localAIEnabled = enabled
        refreshWindowDock()
        // 架构文档 :167：Kill Switch 熄灭 AI 光效 —— 索引与模型句柄由 Phase 5 接管，
        // 本 Task 只负责状态位与 UI 光效，占位出口在 FFLocalAIKillSwitch。
        FFLocalAIKillSwitch.shared.apply(enabled: enabled)
    }

    @objc func menuConnectServer(_ sender: Any?) {
        guard let window = window else { return }
        let dialog = ConnectServerDialog { result in
            // N07：SMB / FTP / WebDAV 走 NetFS，SFTP 走 sshfs，统一入口在 FFNetworkMountService。
            let request = result.mountRequest()
            guard let url = result.mountURL() else { return }
            FFNetworkMountService.shared.mount(request) { mountResult in
                DispatchQueue.main.async {
                    switch mountResult {
                    case .success(let mountedPath):
                        // 批次 1 B1-08：勾选「下次自动连接」的连接写入持久列表
                        // （持久重连链目前只覆盖 SMB，其余协议按需连接。）
                        if result.autoConnect, result.`protocol` == .smb {
                            FFSMBConnectionStore.save(FFSavedSMBConnection(
                                url: url.absoluteString,
                                mountPoint: nil,
                                volumeName: (mountedPath as NSString).lastPathComponent))
                        }
                    case .failure(let error):
                        FFGlassToast.show(kind: .error,
                                          title: "连接失败",
                                          message: error.localizedDescription,
                                          scope: .window)
                    }
                }
            }
        }
        dialog.beginSheetModal(for: window)
    }

    /// Wave2 P1：⌘F 分流——聚焦活动面板内搜索框（面板内筛选的全键盘可达入口）。
    /// 原行为是打开全局搜索面板，已拆分到 menuGlobalSearch（⌘⇧F）。
    @objc func menuGoToFolder(_ sender: Any?) {
        // 智能文件夹的 currentPath 是 `.savedSearch` 文件，预填它没有意义。
        guard !activePaneViewModel.isSmartFolder, let window else { return }
        // Wave 4A · W4A-3.1：卡片级 L1（路径输入 + 内凹井 + 自动补全走 normalize）。
        _ = window
        let draft = FFGlassDialogDraft(activePaneViewModel.currentPath)
        var model = FFGlassDialogModel(
            title: "前往文件夹",
            message: "输入文件夹路径（支持 ~ 和绝对路径）。",
            iconSymbol: "arrow.right.to.line")
        model.well = .text(draft.textBinding, placeholder: "/Users/…")
        model.buttons = [
            .cancel { },
            .primary("前往") { },
        ]
        let scope: FFGlassDialogScope = cardDeck.focusedCardIDForQA.map { .card($0) } ?? .window
        FFGlassDialogHost.present(model, scope: scope) { [weak self] index in
            guard index == 1, let self else { return }
            self.navigateToFolderInput(draft.text)
        }
    }

    private func navigateToFolderInput(_ raw: String) {
        guard let path = FFGoToFolder.normalize(raw) else {
            presentGoToFolderError("请输入以 / 或 ~ 开头的文件夹路径。")
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            presentGoToFolderError("找不到文件夹：\(path)")
            return
        }
        activePaneViewModel.navigate(to: path)
    }

    private func presentGoToFolderError(_ message: String) {
        // 「路径不存在」是用户敲错路径的即时反馈，弹模态会打断他的下一次输入。
        FFGlassToast.show(kind: .warning,
                                        title: "无法前往",
                                        message: message,
                                        scope: .window)
    }

    @objc func menuShowWelcome(_ sender: Any?) {
        // L1 第三轴批 4：帮助菜单「欢迎使用 FlowFinder」改为工具标签页。
        // 首次启动引导窗口（AppDelegate.showIfNeeded）保留为独立机制。
        _ = AppCoordinator.shared.openTool(.welcome, in: self)
    }

    /// Q03（2026-12-03 用户裁定·搜索重构）：⌘F 不再开居中模态浮层。
    ///
    /// 新语义分两档（与计划逐字一致）：
    /// - 焦点在目录卡上 → 底坞主胶囊原地变成本目录过滤条（实时、零延迟）；
    /// - 焦点不在目录卡上（顶栏 / 总览等）→ 与 ⌘⇧F 同路，顶栏原地展开搜索胶囊。
    @objc func menuSearch(_ sender: Any?) {
        if focusFolderCardFilterIfPossible() { return }
        expandTopBarSearch()
    }

    /// Q03：⌘⇧F = 顶栏原地展开搜索胶囊（264pt / 窄窗 196pt）+ 360pt 玻璃下拉。
    @objc func menuGlobalSearch(_ sender: Any?) {
        expandTopBarSearch()
    }
    /// Wave2 P1：⌥⌘C 拷贝路径——多选时每行一个路径，写入系统剪贴板
    @objc func menuCopyPaths(_ sender: Any?) {
        let paths = activePaneViewModel.selectedFiles.map { $0.path }
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    /// Wave2 P1：⌘D 菜单入口——复制选中项（与 ⌘D 键位一致，键位展示读取 shortcut_duplicate 设置）
    @objc func menuDuplicateSelected(_ sender: Any?) {
        duplicateSelected()
    }

    @objc func menuDuplicateScan(_ sender: Any?) {
        // 智能文件夹没有可扫描的真实目录（path 是 `.savedSearch` 文件）。
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        // L1 第三轴批 1：查重改为工具标签页，走 Coordinator 显式传本窗口。
        // 扫描路径仍预填当前活动面板目录（由工具页从宿主反查后写入）。
        FFDuplicateScanToolPage.shared.pendingScanPath = activePaneViewModel.state.path
        _ = AppCoordinator.shared.openTool(.duplicateScan, in: self)
    }

    // MARK: - J3-10 批量整理

    /// 工具页「批量整理」入口：作用于当前活动面板目录
    @objc func menuBatchOrganize(_ sender: Any?) {
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        presentOrganizeSheet(for: activePaneViewModel)
    }

    /// 弹出整理预览 Sheet；目录为空 / 读取失败 / 无可整理文件时以 sheet alert 提示。
    ///
    /// N01：此入口原先进旧 AppKit `FFOrganizeSheet`（自绘灰底表格，与全站玻璃 Sheet 不一致）。
    /// 现在统一走 `FFQuickOrganizeRouter` + `FFQuickOrganizeSheet`：
    /// 默认动作取「按类型整理」（与旧 Sheet 默认的「按类型」一致），
    /// 用户可在 Sheet 内的规则胶囊里切到「按日期 / 批量重命名 / 清理重复 / 发票归集」，
    /// 切换时通过 `replan` 重算 Plan-Diff——旧 Sheet 的「模式下拉」语义被完整保留。
    func presentOrganizeSheet(for viewModel: PaneViewModel) {
        presentOrganizeSheet(for: viewModel, defaultAction: .byFileType)
    }

    /// 带默认动作的整理入口（右键菜单与工具页可按语义给不同起点）。
    func presentOrganizeSheet(for viewModel: PaneViewModel,
                              defaultAction: FFQuickOrganizeAction) {
        let directory = viewModel.currentPath
        // 智能文件夹的 path 是 `.savedSearch` 文件，不是可扫描/整理的目录。
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: viewModel.isSmartFolder) else {
            presentOrganizeInfo("智能文件夹没有可整理的真实目录。")
            return
        }
        guard !directory.isEmpty else {
            presentOrganizeInfo("请先进入要整理的文件夹。")
            return
        }
        let entries: [FileEntry]
        do {
            entries = try FFOrganizePlanner.candidates(inDirectory: directory)
        } catch {
            presentOrganizeInfo("无法读取目录内容：\(error.localizedDescription)", critical: true)
            return
        }
        guard !entries.isEmpty else {
            presentOrganizeInfo("当前目录没有可整理的文件（子文件夹与隐藏文件不参与）。")
            return
        }

        let router = FFQuickOrganizeRouter(thirdParty: FFThirdPartyOrganizeCompiler())
        let config = FFAISettings.load()
        let url = URL(fileURLWithPath: directory)
        Task { @MainActor [weak self, weak viewModel] in
            guard let self, let viewModel else { return }
            do {
                let (engine, diff) = try await router.buildPlan(action: defaultAction,
                                                                directory: url,
                                                                entries: entries,
                                                                aiConfig: config)
                guard !diff.items.isEmpty || !diff.skipped.isEmpty else {
                    self.presentOrganizeInfo("没有需要整理的文件。")
                    return
                }
                let preview = FFQuickOrganizePreview.make(action: defaultAction, diff: diff)
                let sheet = FFQuickOrganizeSheet(directory: directory,
                                                 action: defaultAction,
                                                 preview: preview,
                                                 diff: diff)
                sheet.replan = { next in
                    let (_, nextDiff) = try await router.buildPlan(action: next,
                                                                   directory: url,
                                                                   entries: entries,
                                                                   aiConfig: config)
                    return nextDiff
                }
                sheet.onExecute = { [weak viewModel] planDiff, dir in
                    // 出口是 Plan-Diff；本地规则产出的 move 项走既有执行器（整批一次 ⌘Z）。
                    viewModel?.performOrganize(plan: planDiff.legacyPlan(), directory: dir)
                }
                if let window = self.window { sheet.beginSheetModal(for: window) }
                FFDebug.log("[ORGANIZE] legacy-entry action=\(defaultAction.rawValue) engine=\(engine.rawValue) items=\(diff.items.count)")
            } catch let error as FFQuickOrganizeError {
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch let error as FFPlanDiffError {
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch let error as FFThirdPartyAIError {
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch {
                self.presentOrganizeInfo("生成整理计划失败：\(error.localizedDescription)", critical: true)
            }
        }
    }

    // MARK: - v0.8.1 Task 5.2 ·「快捷整理」本地规则优先路由器

    /// AI 条「⚡ 快捷整理」与右键快捷整理的统一出口：先本地规则，语义动作才按配置路由 AI。
    /// 计划生成后一律进 FFOrganizeSheet 逐行确认，绝不直接写盘。
    func presentQuickOrganize(action: FFQuickOrganizeAction, for viewModel: PaneViewModel) {
        let directory = viewModel.currentPath
        guard SmartFolderActionPolicy.isAllowed(.directoryTool, isSmartFolder: viewModel.isSmartFolder),
              !directory.isEmpty else { return }
        let entries: [FileEntry]
        do {
            entries = try FFOrganizePlanner.candidates(inDirectory: directory)
        } catch {
            presentOrganizeInfo("无法读取目录内容：\(error.localizedDescription)", critical: true)
            return
        }
        guard !entries.isEmpty else {
            presentOrganizeInfo("当前目录没有可整理的文件（子文件夹与隐藏文件不参与）。")
            return
        }
        // 第三方 API 编译器在 Task 5.3 接上：本地 AI 尚无生成模型，仍走 FFUnavailableAICompiler，
        // 但错误文案会明确说「本地 AI 模型尚未就绪」，不会被当成第三方失败。
        let router = FFQuickOrganizeRouter(thirdParty: FFThirdPartyOrganizeCompiler())
        let config = FFAISettings.load()
        let url = URL(fileURLWithPath: directory)
        Task { @MainActor [weak self, weak viewModel] in
            guard let self, let viewModel else { return }
            do {
                let (engine, diff) = try await router.buildPlan(action: action,
                                                               directory: url,
                                                               entries: entries,
                                                               aiConfig: config)
                guard !diff.items.isEmpty || !diff.skipped.isEmpty else {
                    self.presentOrganizeInfo("没有需要整理的文件。")
                    return
                }
                // E05：整理预览换成 SwiftUI 玻璃 Sheet（FFQuickOrganizeSheet 曾继承旧模态窗，
                // 保持既有的 sheet 圆角 / 遮罩 / Esc 取消语义）。
                let preview = FFQuickOrganizePreview.make(action: action, diff: diff)
                let sheet = FFQuickOrganizeSheet(directory: directory,
                                                 action: action,
                                                 preview: preview,
                                                 diff: diff)
                sheet.replan = { [weak self] next in
                    guard self != nil else { return diff }
                    let (_, nextDiff) = try await router.buildPlan(action: next,
                                                                   directory: url,
                                                                   entries: entries,
                                                                   aiConfig: config)
                    return nextDiff
                }
                sheet.onExecute = { [weak viewModel] planDiff, dir in
                    viewModel?.performOrganize(plan: planDiff.legacyPlan(), directory: dir)
                }
                if let window = self.window { sheet.beginSheetModal(for: window) }
                FFDebug.log("[ORGANIZE] action=\(action.rawValue) engine=\(engine.rawValue) items=\(diff.items.count) aiCalls=\(router.aiCallCount)")
            } catch let error as FFQuickOrganizeError {
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch let error as FFPlanDiffError {
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch let error as FFThirdPartyAIError {
                // 「还没填 Key / Base URL 写错 / 超时」都要原样告诉用户下一步怎么做。
                self.presentOrganizeInfo(error.localizedMessage, critical: true)
            } catch {
                self.presentOrganizeInfo("生成整理计划失败：\(error.localizedDescription)", critical: true)
            }
        }
    }

    /// 统一的 sheet alert（整理相关的提示都走这里，避免每处各写一份 NSAlert）。
    private func presentOrganizeInfo(_ text: String, critical: Bool = false) {
        // 快捷整理的结果是后台回执：成功不必说，失败要能读到具体哪一步。
        FFGlassToast.show(kind: critical ? .error : .info,
                                        title: "快捷整理",
                                        message: text,
                                        scope: .window)
    }

    @objc func menuTaskPanel(_ sender: Any?) {
        // L1 第三轴批 2：任务中心改为工具标签页，窗口显式传参。
        _ = AppCoordinator.shared.openTool(.taskCenter, in: self)
    }

    /// G10：应用菜单「检查更新…」的落点。
    @objc func menuCheckForUpdates(_ sender: Any?) {
        FFUpdater.shared.checkForUpdates(presentingFrom: window)
    }

    @objc func menuSettings(_ sender: Any?) {
        // P02-3（2026-12-03）：设置只保留**一套**（SwiftUI 设置卡）。
        // 原来「失败再回退旧 AppKit 设置窗」的分支已删除：回退路径本身就是
        // 「同一个功能两套 UI」的源头，且旧窗正在被停用。
        _ = AppCoordinator.shared.openTool(.settings, in: self)
    }

    /// 需求 #3：手动复查文件访问权限（拒绝后可在系统设置里勾选，再回来点这个）
    @objc func menuCheckFileAccess(_ sender: Any?) {
        FFPermissionGate.shared.recheck { [weak self] report in
            guard let self = self else { return }
            if report.needsAttention {
                FFPermissionGate.shared.presentGuidanceIfNeeded(report, in: self.window)
            } else {
                // 授权到位：把两侧面板按当前路径重新列一遍
                self.leftPaneViewModel.refresh()
                self.rightPaneViewModel.refresh()
                // 授权成功是「好消息」，弹模态会让用户以为自己还要做什么。
                FFGlassToast.show(kind: .success,
                                                title: "文件访问权限已就绪",
                                                message: "桌面、文稿、下载与外置磁盘均可访问。",
                                                scope: .window)
            }
        }
    }

    /// 需求 #3：完全磁盘访问权限是「一次授权覆盖所有位置」的唯一途径
    @objc func menuOpenFullDiskAccess(_ sender: Any?) {
        FFPermissionGate.openPrivacySettings(pane: "Privacy_AllFiles")
    }

    /// Wave2 P1：帮助菜单「FlowFinder 帮助」——打开项目主页
    @objc func menuHelp(_ sender: Any?) {
        guard let url = URL(string: "https://github.com/waltxao/FlowFinder") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Wave2 P1：帮助菜单「键盘快捷键」——打开设置卡并直达快捷键分区。
    /// P02-3（2026-12-03）：改为「写目标分区 → 开 SwiftUI 设置卡」，不再开旧 AppKit 窗。
    @objc func menuKeyboardShortcutsHelp(_ sender: Any?) {
        FFSettingsNavigationState.shared.requestedCategory = .shortcuts
        _ = AppCoordinator.shared.openTool(.settings, in: self)
    }

    // MARK: - Helpers

    var activePaneViewModel: PaneViewModel {
        activePane == .left ? leftPaneViewModel : rightPaneViewModel
    }

    // MARK: - 底部进度栏（任务 F11-9）

    /// Wave1 P0-2：把进度栏展开/收起钩子注入各 PaneViewModel（setupUI 中注入
    /// UndoManager 时一并调用）。showProgressBar/hideProgressBar 为本扩展私有
    /// 实现，PaneViewModel 无法直接访问容器高度约束，故经闭包中转；
    /// 钩子内部已切主线程（showProgressBar/hideProgressBar 自带 main.async）。
    func wireBatchMoveProgressHooks() {
        leftPaneViewModel.progressBarsExpanded = { [weak self] in self?.showProgressBar() }
        leftPaneViewModel.progressBarsCollapsed = { [weak self] in self?.hideProgressBar() }
        rightPaneViewModel.progressBarsExpanded = { [weak self] in self?.showProgressBar() }
        rightPaneViewModel.progressBarsCollapsed = { [weak self] in self?.hideProgressBar() }
    }

    /// N06（2026-12-02）：底部进度栏退役后的展开钩子 —— 幂等空操作。
    /// `PaneViewModel.progressBarsExpanded/Collapsed` 仍会调用它（批量移动内部时序依赖），
    /// 但进度展示已由顶栏 `FFTaskRingButton` + `FFTaskPopoverSwiftUIView` 承担。
    private func showProgressBar(animated: Bool = true) {}

    /// N06：同上，收起钩子也退役为幂等空操作。
    private func hideProgressBar(animated: Bool = true) {}

    /// 菜单栏「显示 → 显示列」的点击处理（2026-10-20 #3）。
    ///
    /// 与列头右键、工具栏工具菜单共用同一份状态；`target = nil` 让动作沿响应链
    /// 落到当前窗口控制器，所以不需要额外维护 target。
    @objc func menuToggleListColumn(_ sender: NSMenuItem) {
        FFListColumnMenu.handleSelection(sender)
    }



    // MARK: - v0.8.1 Task 4.3 · 内置终端抽屉

    /// ⌘' / 工具菜单「内置终端」：开合活动面板底部的 PTY 抽屉。
    ///
    /// 只做状态翻转，真正的落位（底坞抬到 144pt、列表加 136pt 避让、shell 切目录）
    /// 全部在 `setTerminalDrawerOpen` 里，保证菜单、快捷键、抽屉关闭钮三个入口行为一致。
    @objc func menuToggleTerminalDrawer(_ sender: Any?) {
        setTerminalDrawerOpen(!isTerminalOpen(activePane), for: activePane, animated: true)
    }
    // MARK: - v0.8.1 Task 3.1 · Drop Stack 迁入与撤销

    /// 暂存篮「全部迁入焦点卡」：把篮里每一项移进当前活动面板目录，并注册 ⌘Z 回滚。
    ///
    /// 三条纪律：
    /// 1. 只把**成功**的配对写进撤销闭包——失败项绝不进，否则 ⌘Z 会去移一个没迁成功的路径；
    /// 2. 走与普通移动完全一致的 `undoMoveBack` / `redoMove` 链路，不引入第二套撤销语义；
    /// 3. 迁完刷新两栏 + 暂存篮（失败项留在篮里，由用户处置）。
    func flushDropStack(_ stackView: FFDropStackView) {
        guard !stackView.store.isEmpty else { return }
        let destination = activePaneViewModel.currentPath
        guard !destination.isEmpty else { return }
        let mover: FFDropStackMover = { src, dst in
            do {
                try CoreBridge.shared.moveFile(src: src, dst: dst)
                return nil
            } catch {
                return error.localizedDescription
            }
        }

        Self.undoRedoQueue.async { [weak self, weak stackView] in
            guard let stackView else { return }
            let result = stackView.store.flush(into: destination, mover: mover)
            DispatchQueue.main.async { [weak self, weak stackView] in
                guard let self, let stackView else { return }
                stackView.refresh()
                self.refreshPane(.left)
                self.refreshPane(.right)

                if result.didMoveAnything {
                    let pairs = result.pairs
                    let actionName = "暂存迁入 \(pairs.count) 个项目"
                    self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                        ctrl.undoMoveBack(pairs: pairs, actionName: actionName)
                    }
                    self.ffUndoManager.setActionName(actionName)
                }

                if !result.failures.isEmpty {
                    let detail = result.failures.prefix(3)
                        .map { "\(($0.path as NSString).lastPathComponent)：\($0.reason)" }
                        .joined(separator: "\n")
                    self.showError(error: NSError(
                        domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey:
                                   "\(result.failures.count) 项未能迁入（已留在暂存篮）：\n\(detail)"]))
                }
            }
        }
    }

    // MARK: - v0.8.1 Task 4.2 · Drop Stack 打包为 ZIP

    /// 暂存篮「打包为 ZIP」：把篮里每一项打进焦点卡目录下的 `DropStack-yyyyMMdd-HHmm.zip`。
    ///
    /// 三条纪律：
    /// 1. 目标文件已存在时不覆盖——改名加 `-2` 直到不冲突（打包是用户主动动作，
    ///    但静默覆盖别人的 zip 是不可接受的副作用）；
    /// 2. 打包成功**不清空**暂存篮：文件还在原处，用户可能要继续迁入；清空是「清空」菜单的事；
    /// 3. 失败弹 sheet 说明原因，不留下半成品 zip（Rust 侧失败即不 finish，文件可能残留，
    ///    这里主动清掉空壳）。
    func zipDropStack(_ stackView: FFDropStackView) {
        guard !stackView.store.isEmpty else { return }
        let destinationDirectory = activePaneViewModel.currentPath
        guard !destinationDirectory.isEmpty else { return }
        let sources = stackView.store.items.map { $0.path }

        Self.undoRedoQueue.async { [weak self, weak stackView] in
            var target = (destinationDirectory as NSString)
                .appendingPathComponent(FFArchiveService.suggestedZipName())
            var suffix = 2
            while FileManager.default.fileExists(atPath: target) {
                let base = FFArchiveService.suggestedZipName()
                let ext = (base as NSString).pathExtension
                let stem = (base as NSString).deletingPathExtension
                target = (destinationDirectory as NSString)
                    .appendingPathComponent("\(stem)-\(suffix).\(ext)")
                suffix += 1
                if suffix > 99 { break }
            }

            do {
                let count = try FFArchiveService.create(sources: sources, destination: target)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.refreshPane(.left)
                    self.refreshPane(.right)
                    FFDebug.log("[DROPSTACK] 已打包 \(count) 项 → \(target)")
                }
            } catch {
                // 失败时清掉可能残留的空壳 zip（Rust 在 add_file 中途失败不会 finish）。
                try? FileManager.default.removeItem(atPath: target)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    FFGlassToast.show(kind: .error,
                                                    title: "打包失败",
                                                    message: error.localizedDescription,
                                                    scope: .window)
                }
            }
        }
    }

    /// 自己作为唯一订阅者：暂存篮发意图，本窗口执行。
    @objc func handleDropStackZipRequest(_ note: Notification) {
        guard let stackView = note.object as? FFDropStackView,
              stackView === sidebarView.dropStackView else { return }
        zipDropStack(stackView)
    }
    /// 自己作为唯一订阅者：暂存篮发意图，本窗口执行（多窗口时 object 判等过滤）。
    @objc func handleDropStackFlushRequest(_ note: Notification) {
        guard let stackView = note.object as? FFDropStackView,
              stackView === sidebarView.dropStackView else { return }
        flushDropStack(stackView)
    }
    func showError(error: Error) {
        // 通用错误出口：调用方已经在别的层做过判断，这里只需让用户看见原因。
        FFGlassToast.show(kind: .error,
                                        title: "操作失败",
                                        message: error.localizedDescription,
                                        scope: .window)
    }
}
