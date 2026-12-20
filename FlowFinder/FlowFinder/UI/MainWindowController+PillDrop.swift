import AppKit

// MARK: - N04：药丸接收文件拖放

/// 把「文件拖到顶栏药丸」接进与列表 / 网格完全同一条搬运管线。
///
/// 为什么不能各写一套：冲突弹窗（ConflictResolver）、移动前确认（MoveConfirmation）、
/// 底部直连进度栏、⌘Z 撤销凭证（FFCopyReceipt）四件事任何一件漏掉，
/// 用户从药丸放进去的文件就成了「无记录的黑户」——撤不回、进度看不到、重名被静默覆盖。
extension MainWindowController {

    /// 文件落到某张卡片的药丸上。返回 true 表示已接管这次拖放。
    /// - Parameters:
    ///   - cardID: 目标卡片（药丸 id 即标签 UUID）。
    ///   - urls: 拖进来的文件。
    ///   - forceCopy: 拖拽时按住了 Option（与访达同义：强制复制）。
    @discardableResult
    func handlePillFileDrop(cardID: UUID, urls: [URL], forceCopy: Bool) -> Bool {
        guard let destPath = cardDirectoryPath(cardID), !destPath.isEmpty else { return false }
        guard let slot = slotFor(tabID: cardID) else { return false }
        let destVM = viewModel(slot: slot)
        // 智能文件夹是只读虚拟目录，落进去无处安放。
        guard SmartFolderActionPolicy.isAllowed(.dropIn, isSmartFolder: destVM.isSmartFolder) else {
            NSSound.beep()
            return false
        }

        let validPaths = urls.map(\.path).filter { !FFFileDropPolicy.isNoOp(source: $0, destination: destPath) }
        guard !validPaths.isEmpty else { return false }

        // 移动 / 复制判定与列表拖放同源：Option 一律复制，其余看「同卷 + 用户偏好」。
        let sameVolume = FFVolumeIdentity.isSameVolume(validPaths[0], destPath)
        let isMove = forceCopy
            ? false
            : FFDragBehaviorPolicy.shouldMove(behavior: FFAppSettings.dragBehavior(),
                                              commandPressed: false,
                                              sameVolume: sameVolume)

        let conflictPlan = ConflictResolver.resolveConflicts(srcPaths: validPaths,
                                                             destDir: destPath,
                                                             window: window)
        guard !conflictPlan.isEmpty else { return true }

        if MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: isMove),
           !MoveConfirmation.confirmSynchronously(count: validPaths.count,
                                                 destination: destPath,
                                                 window: window) {
            return true
        }

        let operationName = isMove ? "移动" : "复制"
        let progressBar = taskProgressBar
        progressBar?.startDirectProgress(operation: operationName,
                                         totalCount: conflictPlan.count,
                                         destinationPath: destPath)
        showTaskProgressBar()

        let normalSrcs = conflictPlan.normalSrcs
        let keepBoth = conflictPlan.keepBoth
        let total = conflictPlan.count

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var success = 0
            let report = FFTransferReport()
            var keepBothPairs: [(src: String, dst: String)] = []
            if !normalSrcs.isEmpty {
                let progress: (Int, Int) -> Void = { completed, count in
                    DispatchQueue.main.async {
                        progressBar?.updateDirectProgress(operation: operationName,
                                                          currentFileName: nil,
                                                          completed: completed,
                                                          total: count)
                    }
                }
                do {
                    success = isMove
                        ? try CoreBridge.shared.parallelMove(srcs: normalSrcs, dstDir: destPath, report: report, progress: progress)
                        : try CoreBridge.shared.parallelCopy(srcs: normalSrcs, dstDir: destPath, report: report, progress: progress)
                } catch {
                    FFDebug.log("[PILLDROP] 批量\(operationName)失败: \(error)")
                }
            }
            // 保留两者：目标名已唯一，只能逐项搬（批量接口按 lastPathComponent 取名，表达不了改名）。
            for pair in keepBoth {
                let dst = (destPath as NSString).appendingPathComponent(pair.dstName)
                do {
                    if isMove {
                        try CoreBridge.shared.moveFile(src: pair.src, dst: dst)
                    } else {
                        try CoreBridge.shared.copyFile(src: pair.src, dst: dst)
                    }
                    success += 1
                    keepBothPairs.append((src: pair.src, dst: dst))
                } catch {
                    FFDebug.log("[PILLDROP] 保留两者失败: \(pair.src) -> \(dst) \(error)")
                }
            }

            let normalPairs = report.completed.map { src -> (src: String, dst: String) in
                (src: src, dst: (destPath as NSString).appendingPathComponent((src as NSString).lastPathComponent))
            }
            let pairs = normalPairs + keepBothPairs
            try? CoreBridge.shared.invalidateCache(path: destPath)
            if isMove {
                for dir in Set(validPaths.map { ($0 as NSString).deletingLastPathComponent }) where !dir.isEmpty {
                    try? CoreBridge.shared.invalidateCache(path: dir)
                }
            }
            // 复制凭证必须在后台这一批里读（目标刚写完，读到的就是最终状态）。
            let receipts: FFCopyReceiptBox? = (!isMove && FFCopyCaptureGate.shouldCapture(success: success, total: pairs.count))
                ? FFCopyReceiptBox(FFCopyReceipt.readAll(paths: pairs.map { $0.dst }))
                : nil

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                destVM.refresh()
                progressBar?.completeDirectProgress(operation: operationName, count: success)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                    self?.hideTaskProgressBar()
                }
                guard success > 0 else {
                    self.showError(error: NSError(domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "\(operationName)失败：\(total) 个项目未能处理"]))
                    return
                }
                let actionName = "\(operationName) \(success) 个项目"
                if isMove {
                    let undoPairs = pairs
                    self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                        ctrl.undoMoveBack(pairs: undoPairs, actionName: actionName)
                    }
                } else {
                    let undoPairs = pairs
                    let box = receipts ?? FFCopyReceiptBox()
                    self.ffUndoManager.registerUndo(withTarget: self) { ctrl in
                        ctrl.undoDeleteCopied(pairs: undoPairs, receipts: box, actionName: actionName)
                    }
                }
                self.ffUndoManager.setActionName(actionName)
                if success < total {
                    self.showError(error: NSError(domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "\(total - success) 个项目\(operationName)失败"]))
                }
            }
        }
        return true
    }

    /// N06（2026-12-02）：底部进度栏已退役，进度改由顶栏任务环展示。
    /// 这两个入口保留为幂等空操作 —— 药丸拖放链路上有 3 处调用，删掉会牵连时序；
    /// 但**不再改任何高度约束**（视图已不在布局链里，改它没有意义且会误导后来者）。
    func showTaskProgressBar() {}

    /// N06：同上。
    func hideTaskProgressBar() {}
}
