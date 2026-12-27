import AppKit
import Darwin

// MARK: - ConflictResolver

/// 复制/移动冲突解决器（任务 10）
/// 目标目录存在同名文件时弹窗询问：替换 / 保留两者 / 跳过。
/// 批量时支持"应用于所有冲突"。
enum ConflictResolution: Equatable {
    case replace      // 替换：覆盖同名目标
    case keepBoth     // 保留两者：源自动改名"名称 副本.扩展名"
    case skip         // 跳过：不处理该文件
}

enum ConflictResolver {

    /// 一次批量操作的冲突处理结果。
    ///
    /// - `normalSrcs`: 无冲突 / 选择"替换"的源路径，保留原名，交给批量 parallelCopy/parallelMove。
    /// - `keepBoth`: 选择"保留两者"的 (源路径, 新目标文件名) 对。由于批量接口的目标名
    ///   固定取源文件的 lastPathComponent，无法表达改名，因此这些文件需要逐项
    ///   以 `destDir + "/" + dstName` 作为目标调用 copyFile/moveFile。
    struct Plan {
        let normalSrcs: [String]
        let keepBoth: [(src: String, dstName: String)]

        var isEmpty: Bool { normalSrcs.isEmpty && keepBoth.isEmpty }
        var count: Int { normalSrcs.count + keepBoth.count }
    }

    /// 检查冲突并弹窗询问，返回处理计划。
    /// - Parameters:
    ///   - srcPaths: 待复制/移动的源绝对路径
    ///   - destDir: 目标目录绝对路径
    ///   - window: 弹窗依附窗口（当前 runModal 为 app-modal，暂不使用，保留参数便于后续改为 sheet）
    /// - Returns: 冲突处理计划（替换/无冲突进 normalSrcs；保留两者进 keepBoth；跳过直接剔除）
    /// 解析冲突并返回处理计划。
    ///
    /// **非** `@MainActor`：调用方（`PaneState` 的后台复制队列等）在全局队列上跑，
    /// 加隔离会把整条复制/移动链拖进主线程。弹窗呈现由 `FFGlassModalPanel`
    /// 在内部保证主线程（`NSApp.runModal` 本身要求主线程，调用方已在主线程路径上）。
    static func resolveConflicts(srcPaths: [String], destDir: String, window: NSWindow?,
                                 allowReplace: Bool = true) -> Plan {
        var normal: [String] = []
        var keepBoth: [(src: String, dstName: String)] = []
        // 本批次内已占用的目标文件名（含其它源的原名与已生成的"副本"名），
        // 避免两个同名源在"保留两者"时生成相同的副本名。
        var takenNames = Set(srcPaths.map { ($0 as NSString).lastPathComponent.lowercased() })
        var claimed = Set<String>()
        var seenPaths = Set<String>()
        var applyToAll = false
        var globalChoice: ConflictResolution?

        for src in srcPaths {
            guard seenPaths.insert(src).inserted else { continue }
            let name = (src as NSString).lastPathComponent
            let dst = (destDir as NSString).appendingPathComponent(name)
            let key = name.lowercased()
            if claimed.contains(key) {
                if let newName = uniqueDestinationName(srcPath: src, destDir: destDir, taken: &takenNames) {
                    keepBoth.append((src, newName))
                    takenNames.insert(newName.lowercased())
                }
                continue
            }

            // 无冲突：直接放行
            if !FileManager.default.fileExists(atPath: dst) {
                claimed.insert(key)
                normal.append(src)
                continue
            }

            // 冲突：决定策略（勾选"应用于所有冲突"后沿用首个选择）
            let choice: ConflictResolution
            if applyToAll, let g = globalChoice {
                choice = g
            } else {
                choice = presentConflictDialog(name: name, window: window, allowReplace: allowReplace,
                                               applyToAll: &applyToAll)
                if applyToAll {
                    globalChoice = choice
                }
            }

            switch choice {
            case .replace:
                claimed.insert(key)
                normal.append(src)
            case .skip:
                break
            case .keepBoth:
                if let newName = uniqueDestinationName(srcPath: src, destDir: destDir, taken: &takenNames) {
                    keepBoth.append((src: src, dstName: newName))
                    takenNames.insert(newName.lowercased())
                }
            }
        }
        return Plan(normalSrcs: normal, keepBoth: keepBoth)
    }

    /// 生成不冲突的目标文件名（"名称 副本.扩展名"，重名加序号）。
    /// 同时避开本批次内其它文件已占用的名字（`taken`）。
    private static func uniqueDestinationName(srcPath: String, destDir: String, taken: inout Set<String>) -> String? {
        let name = (srcPath as NSString).lastPathComponent
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension

        var index = 1
        while true {
            let suffix = index == 1 ? "副本" : "副本 \(index)"
            let candidate = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            let dst = (destDir as NSString).appendingPathComponent(candidate)
            if !taken.contains(candidate.lowercased()) && !FileManager.default.fileExists(atPath: dst) {
                return candidate
            }
            index += 1
        }
    }

    /// 冲突弹窗（三按钮 + 「应用于所有冲突」复选框）。
    ///
    /// Wave 4B · W4B-1.1：从旧的选择表壳（实心圆角）迁入 L1 `FFGlassDialog`。
    ///
    /// **仍是同步 `runModal`**：`resolveConflicts` 的 6 个调用点
    /// （FileListView / FileGridView / PaneState / PillDrop / MenuActions ×2）
    /// 全部依赖同步返回，改异步会连带把整条复制/移动链改成回调式。
    /// 因此这里与 `MoveConfirmation` 同一方案：`FFGlassModalPanel` 承载自绘玻璃面板，
    /// 借 `NSApp.runModal(for:)` 提供同步等待语义，但**外观完全由我们的视图决定**。
    ///
    /// 作用域说明：冲突发生在「目标目录卡」里，但同步模态面板没有卡片级宿主可用
    /// （面板是独立 window）。因此这里走独立面板而非 `.card(...)` ——
    /// 这是同步签名的必然代价，已在汇报中列为已知取舍。
    private static func presentConflictDialog(name: String,
                                              window: NSWindow?,
                                              allowReplace: Bool,
                                              applyToAll: inout Bool) -> ConflictResolution {
        let titles: [ConflictResolution: String] = [
            .skip: "跳过",
            .keepBoth: "保留两者",
            .replace: "替换…",
        ]
        // 按钮顺序沿用 `FFConflictPolicy.buttonOrder`：首个 = 默认 = 跳过、末个 = 危险 = 替换。
        let resolutionList = FFConflictPolicy.buttonOrder.filter { allowReplace || $0 != .replace }
        let applyDraft = FFGlassToggleDraft(false)

        var model = FFGlassDialogModel(
            title: "「\(name)」已存在",
            message: "目标位置已存在同名文件。您想要如何处理？",
            iconSymbol: "doc.on.doc.fill")
        model.accessoryToggle = (applyDraft.binding, label: "应用于所有冲突")
        model.buttons = resolutionList.map { resolution in
            let title = titles[resolution] ?? "继续"
            switch resolution {
            case .replace: return .destructive(title) { }
            default: return FFGlassDialogButton(title: title, role: .secondary) { }
            }
        }

        // 测试模式：拦截器直接给按钮下标，不进模态循环（否则 xctest 卡死）。
        // `presenter.testInterceptor` 是 `@MainActor` 属性；本方法的调用方若已在主线程
        // （AppKit 事件 / 拖放回调都是），`assumeIsolated` 直接通过；若有后台调用方，
        // 说明它在不该弹窗的线程上，此时跳过拦截、走下面的真实模态（仍要求主线程）。
        let intercepted: Int?? = Thread.isMainThread
            ? MainActor.assumeIsolated {
                guard let interceptor = FFGlassDialogPresenter.shared.testInterceptor else { return nil }
                return .some(interceptor(model, resolvedConflictScope()))
              }
            : nil
        if let index = intercepted {
            applyToAll = applyDraft.value
            guard let index, resolutionList.indices.contains(index) else {
                return FFConflictPolicy.defaultDecision
            }
            return resolutionList[index]
        }

        let panel = FFGlassModalPanel(model: model)
        if let window {
            let frame = window.frame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                         y: frame.midY - size.height / 2))
        }
        let index = FFGlassModalResult.buttonIndex(from: NSApp.runModal(for: panel))
        applyToAll = applyDraft.value
        guard let index, resolutionList.indices.contains(index) else {
            // Esc / 关闭 = 取消，回落到策略默认值（跳过）。
            return FFConflictPolicy.defaultDecision
        }
        return resolutionList[index]
    }

    /// 冲突弹窗的作用域（同步面板没有卡片宿主，恒为窗口级）。
    static func resolvedConflictScope() -> FFGlassDialogScope { .window }
}

/// 侧栏只允许跳过或保留两者；计划生成后，落盘仍必须拒绝新出现的目标。
enum FFSidebarTransfer {
    struct Result {
        var moves: [FFMoveReplay.Pair] = []
        var copies: [FFMoveReplay.Pair] = []
        var errors: [String] = []
    }

    static func accepts(_ directory: String) -> Bool {
        !directory.isEmpty && !FFAliasHelper.isTrash(directory)
            && (directory as NSString).pathExtension.lowercased() != "savedsearch"
    }

    static func operations(_ urls: [URL], into directory: String,
                           sourceMask: NSDragOperation, command: Bool) -> FFDragOperationPlan {
        let paths = FFFileDropPolicy.validSources(urls.map(\.path), destination: directory)
        let empty = FFDragOperationPlan(movePaths: [], copyPaths: [])
        guard accepts(directory) else { return empty }
        if command || !sourceMask.contains(.move) || FFAppSettings.dragBehavior() == .alwaysCopy {
            return sourceMask.contains(.copy) ? FFDragOperationPlan(movePaths: [], copyPaths: paths) : empty
        }
        let plan = FFDragBehaviorPolicy.plan(paths: paths, destPath: directory,
                                             behavior: .finder, commandPressed: false)
        return plan.hasCopy && !sourceMask.contains(.copy) ? empty : plan
    }

    static func execute(_ plan: ConflictResolver.Plan, into directory: String,
                        moving: Set<String>) -> Result {
        let dest = URL(fileURLWithPath: directory, isDirectory: true).resolvingSymlinksInPath()
        guard accepts(directory), accepts(dest.path) else {
            return Result(errors: ["不能投放到此位置"])
        }
        var result = Result()
        let entries = plan.normalSrcs.map { (src: $0, dstName: ($0 as NSString).lastPathComponent) }
        for entry in entries + plan.keepBoth {
            let source = URL(fileURLWithPath: entry.src)
            let target = dest.appendingPathComponent(entry.dstName)
            do {
                guard !FFFileDropPolicy.isNoOp(source: source.resolvingSymlinksInPath().path,
                                               destination: dest.path) else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                if moving.contains(entry.src) {
                    try publish(source, to: target)
                    result.moves.append((src: entry.src, dst: target.path))
                } else {
                    // 复制目录时也不向已有目录合并；只清理由本次调用成功创建的暂存区。
                    let staging = dest.appendingPathComponent(".ff-copy-" + UUID().uuidString)
                    let fm = FileManager.default
                    try fm.createDirectory(at: staging, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: 0o700])
                    defer { try? fm.removeItem(at: staging) }
                    let temporary = staging.appendingPathComponent("item")
                    try fm.copyItem(at: source, to: temporary)
                    try publish(temporary, to: target)
                    result.copies.append((src: entry.src, dst: target.path))
                }
            } catch {
                result.errors.append("\(entry.dstName)：\(error.localizedDescription)")
            }
        }
        return result
    }

    private static func publish(_ source: URL, to destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
