//
//  MainWindowController+MenuActions.swift
//  FlowFinder
//
//  T14: Menu Actions 扩展从 MainWindowController.swift 拆出（约 800 行）。
//  跨文件扩展访问的类成员已改为 fileprivate（activePaneViewModel/ffUndoManager/
//  showError/taskProgressBar/taskProgressBarHeightConstraint）。
//

import Cocoa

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
        // 任务 T12: 统一走 DeleteConfirmDialog.confirmDelete（全应用唯一确认入口）
        DeleteConfirmDialog.confirmDelete(fileCount: selectedFiles.count, window: window) { [weak self] in
            self?.activePaneViewModel.deleteSelected()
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
        let side = activePane
        guard let bar = detailsBar(for: side) else { return }
        if bar.isExpanded {
            bar.collapse()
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
    private func dispatchToTextEditing(action: Selector) -> Bool {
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
        clipboardItems = activePaneViewModel.selectedFiles.map { $0.path }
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
            let captured = receipts.snapshot()
            for pair in pairs {
                guard let receipt = captured[pair.dst] else {
                    FFDebug.log("[UNDO] 缺少复制凭证，跳过移入废纸篓: \(pair.dst)")
                    continue
                }
                do {
                    if try !FFCopyUndoPolicy.undo(receipt, remover: FFTrashMover()) {
                        FFDebug.log("[UNDO] 目标已变化，跳过移入废纸篓: \(pair.dst)")
                    }
                } catch {
                    FFDebug.log("[UNDO] 移到废纸篓失败: \(pair.dst) \(error)")
                }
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
        performCrossPaneOperation(side: side, isMove: false, clickedPath: clickedPath)
    }

    @objc func handleFileListMoveToOther(_ notification: Notification) {
        // Wave2 P0-4（多窗口）：仅响应本窗口面板发出的通知
        guard isOwnPaneNotification(notification) else { return }
        guard let side = notification.userInfo?["side"] as? String else { return }
        // 问题12修复：取出右键点击文件路径，传入操作方法做空选兜底
        let clickedPath = notification.userInfo?["clickedPath"] as? String
        performCrossPaneOperation(side: side, isMove: true, clickedPath: clickedPath)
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
    private func performCrossPaneOperation(side: String, isMove: Bool, clickedPath: String? = nil) {
        let sourceVM: PaneViewModel = side == "left" ? leftPaneViewModel : rightPaneViewModel
        let destVM: PaneViewModel = side == "left" ? rightPaneViewModel : leftPaneViewModel
        // B3 SF-4：目标面板是智能文件夹（只读虚拟目录）时不能复制/移动进去。
        guard SmartFolderActionPolicy.isAllowed(.paste, isSmartFolder: destVM.isSmartFolder) else {
            return
        }
        let destPath = destVM.currentPath

        // 问题12修复：同目录保护——源与目标为同一目录，操作无意义
        if sourceVM.currentPath == destPath {
            let alert = NSAlert()
            alert.messageText = "无法操作"
            alert.informativeText = "目标目录与源目录相同，请先切换对侧面板到其他目录。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "好")
            if let window = window { alert.beginSheetModal(for: window) { _ in } }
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
            let alert = NSAlert()
            alert.messageText = "无选中文件"
            alert.informativeText = "请先选择要\(isMove ? "移动" : "复制")的文件，或在文件上右键选择操作。"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "好")
            if let window = window { alert.beginSheetModal(for: window) { _ in } }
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

    @objc func menuCopyToOther(_ sender: Any?) {
        let side = activePane == .left ? "left" : "right"
        performCrossPaneOperation(side: side, isMove: false)
    }

    @objc func menuMoveToOther(_ sender: Any?) {
        let side = activePane == .left ? "left" : "right"
        performCrossPaneOperation(side: side, isMove: true)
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

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        // Bug 8 修复：先 guard action 非 nil（separator 等无 action 项不会进入此回调，
        // 但仍做防御性检查），避免后续比较中误访问
        guard let action = item.action else { return false }

        let hasSelection = !activePaneViewModel.selectedFiles.isEmpty

        switch action {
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
        // B3 SF-4：新建文件夹同理（⇧⌘N 与菜单）。
        case #selector(menuNewFolder(_:)):
            return !activePaneViewModel.isSmartFolder
        // R4-10：撤销/重做从右键菜单挪回 编辑 菜单后，这里补上状态校验——
        // 否则栈为空时菜单亮着、点了没反应。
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
            item.state = UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.showHiddenFiles) ? .on : .off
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
        let current = UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.showHiddenFiles)
        UserDefaults.standard.set(!current, forKey: FFUserDefaultsKeys.showHiddenFiles)
        NotificationCenter.default.post(name: .refreshHiddenFiles, object: nil)
    }

    @objc func menuRefresh(_ sender: Any?) {
        activePaneViewModel.refresh()
    }

    @objc func menuGoBack(_ sender: Any?) {
        _ = activePaneViewModel.goBack()
    }

    @objc func menuGoForward(_ sender: Any?) {
        _ = activePaneViewModel.goForward()
    }

    @objc func menuGoUp(_ sender: Any?) {
        activePaneViewModel.goUp()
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

    @objc func menuConnectServer(_ sender: Any?) {
        guard let window = window else { return }
        let dialog = ConnectServerDialog { result in
            guard let url = result.smbURL() else { return }
            SMBBridge.shared.mount(url: url.absoluteString) { mountResult in
                DispatchQueue.main.async {
                    switch mountResult {
                    case .success(let mountedPath):
                        // 批次 1 B1-08：勾选「下次自动连接」的连接写入持久列表
                        if result.autoConnect {
                            FFSMBConnectionStore.save(FFSavedSMBConnection(
                                url: url.absoluteString,
                                mountPoint: nil,
                                volumeName: (mountedPath as NSString).lastPathComponent))
                        }
                    case .failure(let error):
                        let alert = NSAlert()
                        alert.messageText = "连接失败"
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .warning
                        alert.addButton(withTitle: "好")
                        alert.runModal()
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
        let alert = NSAlert()
        alert.messageText = "前往文件夹"
        alert.informativeText = "输入文件夹路径（支持 ~ 和绝对路径）。"
        alert.addButton(withTitle: "前往")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "/Users/…"
        field.stringValue = activePaneViewModel.currentPath
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.navigateToFolderInput(field.stringValue)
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
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "无法前往"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: window) { _ in }
    }

    @objc func menuShowWelcome(_ sender: Any?) {
        OnboardingWindowController.shared.show(force: true)
    }

    @objc func menuSearch(_ sender: Any?) {
        let toolbar = activePane == .left ? leftPaneToolbar : rightPaneToolbar
        toolbar?.focusSearchField()
    }

    /// Wave2 P1：全局搜索面板（⌘⇧F，原 ⌘F 行为）
    @objc func menuGlobalSearch(_ sender: Any?) {
        // B3 I6：智能文件夹的 currentPath 是 `.savedSearch` 文件，不是搜索根；
        // 传空路径让搜索面板回到「全部范围」。
        let path = SmartFolderActionPolicy.directoryPath(
            activePaneViewModel.currentPath,
            isSmartFolder: activePaneViewModel.isSmartFolder) ?? ""
        SearchPanelController.shared.onNavigateToPath = { [weak self] resultPath in
            self?.activePaneViewModel.navigate(to: (resultPath as NSString).deletingLastPathComponent,
                                               selecting: resultPath)
        }
        SearchPanelController.shared.showPanel(initialQuery: "", searchPath: path)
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
        // 工具默认作用于当前活动面板目录，而不是把用户丢回主目录。
        DuplicateScanWindowController.shared.showWindow(scanPath: activePaneViewModel.state.path)
    }

    // MARK: - J3-10 批量整理

    /// 工具页「批量整理」入口：作用于当前活动面板目录
    @objc func menuBatchOrganize(_ sender: Any?) {
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: activePaneViewModel.isSmartFolder) else { return }
        presentOrganizeSheet(for: activePaneViewModel)
    }

    /// 弹出整理预览 Sheet；目录为空 / 读取失败 / 无可整理文件时以 sheet alert 提示。
    func presentOrganizeSheet(for viewModel: PaneViewModel) {
        let directory = viewModel.currentPath
        func infoAlert(_ text: String, critical: Bool = false) {
            let alert = NSAlert()
            alert.messageText = "批量整理"
            alert.informativeText = text
            alert.alertStyle = critical ? .critical : .informational
            alert.addButton(withTitle: "好")
            if let window = window { alert.beginSheetModal(for: window) { _ in } }
        }
        // 智能文件夹的 path 是 `.savedSearch` 文件，不是可扫描/整理的目录。
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: viewModel.isSmartFolder) else {
            infoAlert("智能文件夹没有可整理的真实目录。")
            return
        }
        guard !directory.isEmpty else {
            infoAlert("请先进入要整理的文件夹。")
            return
        }
        let entries: [FileEntry]
        do {
            entries = try FFOrganizePlanner.candidates(inDirectory: directory)
        } catch {
            infoAlert("无法读取目录内容：\(error.localizedDescription)", critical: true)
            return
        }
        guard !entries.isEmpty else {
            infoAlert("当前目录没有可整理的文件（子文件夹与隐藏文件不参与）。")
            return
        }
        let sheet = FFOrganizeSheet(directory: directory, entries: entries)
        sheet.onExecute = { [weak viewModel] plan, dir in
            viewModel?.performOrganize(plan: plan, directory: dir)
        }
        if let window = window {
            sheet.beginSheetModal(for: window)
        }
    }

    @objc func menuTaskPanel(_ sender: Any?) {
        TaskPanelWindowController.shared.showWindow()
    }

    @objc func menuSettings(_ sender: Any?) {
        // B1：优先作为工具标签打开；失败再回退旧设置窗口。
        if !openToolTab(.settings) {
            SettingsWindowController.shared.showWindow()
        }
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
                let alert = NSAlert()
                alert.messageText = "文件访问权限已就绪"
                alert.informativeText = "桌面、文稿、下载与外置磁盘均可访问。"
                alert.addButton(withTitle: "好")
                if let window = self.window {
                    alert.beginSheetModal(for: window, completionHandler: nil)
                } else {
                    alert.runModal()
                }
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

    /// Wave2 P1：帮助菜单「键盘快捷键」——打开设置窗口并选中快捷键分区
    @objc func menuKeyboardShortcutsHelp(_ sender: Any?) {
        SettingsWindowController.shared.showShortcutsSection()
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

    /// 展开底部进度栏（高度从 0 动画到 28pt 并显示）
    /// - Parameter animated: 是否使用动画展开
    private func showProgressBar(animated: Bool = true) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.taskProgressBar.isHidden = false
            if animated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = FFMotion.animationDuration(0.2)
                    context.allowsImplicitAnimation = true
                    self.taskProgressBarHeightConstraint.animator().constant = TaskProgressBar.height
                    self.taskProgressBar.layoutSubtreeIfNeeded()
                }, completionHandler: nil)
            } else {
                self.taskProgressBarHeightConstraint.constant = TaskProgressBar.height
            }
        }
    }

    /// 收起底部进度栏（高度从 28 动画回 0 并隐藏）
    /// - Parameter animated: 是否使用动画收起
    private func hideProgressBar(animated: Bool = true) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if animated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = FFMotion.animationDuration(0.2)
                    context.allowsImplicitAnimation = true
                    self.taskProgressBarHeightConstraint.animator().constant = 0
                    self.taskProgressBar.layoutSubtreeIfNeeded()
                }, completionHandler: {
                    self.taskProgressBar.isHidden = true
                })
            } else {
                self.taskProgressBarHeightConstraint.constant = 0
                self.taskProgressBar.isHidden = true
            }
        }
    }

    /// 菜单栏「显示 → 显示列」的点击处理（2026-10-20 #3）。
    ///
    /// 与列头右键、工具栏工具菜单共用同一份状态；`target = nil` 让动作沿响应链
    /// 落到当前窗口控制器，所以不需要额外维护 target。
    @objc func menuToggleListColumn(_ sender: NSMenuItem) {
        FFListColumnMenu.handleSelection(sender)
    }

    func showError(error: Error) {
        let alert = NSAlert()
        alert.messageText = "错误"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .critical
        alert.addButton(withTitle: "好")
        if let window = window { alert.beginSheetModal(for: window) { _ in } }
    }
}

