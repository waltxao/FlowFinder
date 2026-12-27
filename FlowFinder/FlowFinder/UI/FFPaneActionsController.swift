import AppKit
import Defaults

// MARK: - FFPaneViewHost 协议

/// 文件面板视图协议：列表视图、网格视图及未来新增视图均实现此协议，
/// 将视图特有的信息（选中项、右键点击项、重命名文本框等）提供给 FFPaneActionsController。
/// 控制器通过此协议访问视图上下文，所有操作逻辑（删除、重命名、复制粘贴、键盘处理等）
/// 由控制器统一实现，视图只需实现协议方法即可获得完整的操作能力，新增视图零重复、零重测。
protocol FFPaneViewHost: AnyObject {

    /// 当前面板的 ViewModel（提供文件列表、选中状态、路径等）
    var viewModel: PaneViewModel? { get }

    /// 宿主窗口（用于弹窗、sheet 等）
    var hostWindow: NSWindow? { get }

    /// 面板方向（左/右），可能为 nil（初始化阶段尚未注入）
    var panelSide: PaneSide? { get }

    /// 双击回调（打开文件/文件夹）
    var doubleClickHandler: ((FileEntry) -> Void)? { get }

    /// 当前选中的文件列表（来自 viewModel.selectedFiles）
    var selectedEntries: [FileEntry] { get }

    /// 右键点击的文件（nil 表示无右键点击或点击在空白处）
    var clickedEntry: FileEntry? { get }

    /// 获取当前单选项的重命名文本框（用于内联重命名）。
    /// 返回 nil 表示无法获取（如 cell 尚未实例化）。
    func renameTextFieldForSelection() -> NSTextField?

    /// 选中右键点击的项（用于右键菜单"重命名"——需单选后进入编辑模式）
    func selectClickedItemForRename()

    /// 把当前选中项滚入可视区（R4-18：新建文件夹后紧跟内联重命名，
    /// 行还在视口外就拿不到 cell 的 textField，重命名会静默失败）
    func revealSelection()

    /// 重命名结束后的焦点恢复目标（列表视图为 tableView，网格视图为 collectionView）
    var focusRestoreTarget: NSResponder? { get }

    /// 刷新面板数据（标签变更、AI 标签生成后调用）
    func reloadPaneData()

    /// 标签二级菜单（动态构建，由控制器在 menuNeedsUpdate 中重建内容）
    var tagsSubmenu: NSMenu { get }
}

// MARK: - FFPaneActionsController

/// 文件面板统一操作控制器。
///
/// 架构目的：将 FileListView 与 FileGridView 中完全重复的操作逻辑提取到单一控制器，
/// 视图只需实现 `FFPaneViewHost` 协议即可获得完整的右键菜单操作、键盘操作、内联重命名、
/// AI 标签生成等能力。新增视图类型时无需复制任何操作代码，只需实现协议。
///
/// 控制器同时充当：
/// - 右键菜单 action 的 target（所有 @objc 方法）
/// - NSMenuDelegate（动态更新菜单项图标/可见性/标签子菜单）
/// - NSTextFieldDelegate（内联重命名编辑事件）
final class FFPaneActionsController: NSObject {

    weak var host: FFPaneViewHost?

    // MARK: - 内联重命名状态

    /// 是否正在进行内联重命名（C3 修复：视图层 Combine sink 据此跳过 reloadData，
    /// 防止编辑中的 cell 被重建导致 firstResponder 丢失）。
    var isRenaming = false
    private var renamingOriginalName: String = ""
    private var renamingPath: String = ""
    private weak var renamingTextField: NSTextField?
    private var renameCancelled = false

    // MARK: - 初始化

    init(host: FFPaneViewHost) {
        self.host = host
        super.init()
    }

    // MARK: - 辅助方法

    /// 获取面板方向字符串（"left" / "right"），用于通知 userInfo
    private func sideString() -> String {
        if let side = host?.panelSide {
            return side == .right ? "right" : "left"
        }
        return "left"
    }

    /// 当前面板是否为左面板（用于菜单箭头方向）
    private var isLeftPane: Bool {
        host?.panelSide != .right
    }

    /// N06（2026-12-02）：反查本视图所在槽位。
    ///
    /// panelSide 只有左右二元，第三栏也报 .right——「移动到 ▸」如果继续按
    /// panelSide 推目标，第三张卡会被告知「目标在对侧」，指回第二张卡。
    /// 视图实例是唯一可靠的身份，按实例比对三个槽位的列表/网格。
    private func resolvedSlot() -> Int? {
        guard let wc = host?.hostWindow?.windowController as? MainWindowController,
              let hostView = host as? NSView else { return nil }
        for slot in [0, 1, 2]
        where wc.fileListView(slot: slot) === hostView || wc.fileGridView(slot: slot) === hostView {
            return slot
        }
        return nil
    }

    // MARK: - 右键菜单 Action 方法

    /// 右键点击未选中项时先选中它；点击已选中项则保留多选。
    private func ensureClickedItemSelected() {
        guard let clicked = host?.clickedEntry else { return }
        let selected = host?.selectedEntries ?? []
        guard !selected.contains(where: { $0.path == clicked.path }) else { return }
        host?.selectClickedItemForRename()
    }

    @objc func openSelected(_ sender: Any?) {
        guard let entry = host?.clickedEntry else { return }
        if entry.isDirectory && !NSWorkspace.shared.isFilePackage(atPath: entry.path) {
            host?.doubleClickHandler?(entry)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: entry.path))
        }
    }

    @objc func copySelected(_ sender: Any?) {
        ensureClickedItemSelected()
        // Wave2 P0-4（多窗口）：object 携带 host 视图身份，接收方据此过滤本窗口通知
        NotificationCenter.default.post(name: .fileListDidCopy, object: host, userInfo: ["side": sideString()])
    }

    @objc func cutSelected(_ sender: Any?) {
        ensureClickedItemSelected()
        NotificationCenter.default.post(name: .fileListDidCut, object: host, userInfo: ["side": sideString()])
    }

    @objc func pasteSelected(_ sender: Any?) {
        // B3 SF-4：智能文件夹是只读虚拟目录，不能把剪贴板内容粘贴进去。
        guard SmartFolderActionPolicy.isAllowed(.paste,
                                                isSmartFolder: host?.viewModel?.isSmartFolder == true)
        else { return }
        NotificationCenter.default.post(name: .fileListDidPaste, object: host, userInfo: ["side": sideString()])
    }

    /// T03（Plan 07）：右键菜单里按住 ⌥ 原地替换「粘贴」的**移动粘贴**（等同于 ⌥⌘V）。
    ///
    /// 出口直接转到 `MainWindowController.menuMovePaste`：那条链已经处理好
    /// 「源在目标目录内的自移动过滤、冲突解决、任务进度、缓存失效、`undoMoveBack` 撤销」。
    /// 这里只做两件本层才有的事：智能文件夹守卫、把右键点击项并入选中（右键未选中项时，
    /// 用户语义是「移到这里」，与「粘贴到这里」一致 —— 都不作用于某个具体文件）。
    @objc func movePasteSelected(_ sender: Any?) {
        guard SmartFolderActionPolicy.isAllowed(.paste,
                                                isSmartFolder: host?.viewModel?.isSmartFolder == true)
        else { return }
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        windowController.menuMovePaste(sender)
    }

    /// T02（Plan 07）：右键「制作副本」—— 直接复用 ⌘D 的 `duplicateSelected`，
    /// 命名递增、撤销闭环、缓存失效全在同一条链上，不新增第二套实现。
    @objc func duplicateSelected(_ sender: Any?) {
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        windowController.menuDuplicateSelected(sender)
    }

    /// Wave2 P1：右键菜单「拷贝路径」——多选时每行一个路径；无选中时回退右键点击项
    @objc func copyPathsSelected(_ sender: Any?) {
        ensureClickedItemSelected()
        var paths = host?.selectedEntries.map { $0.path } ?? []
        if paths.isEmpty, let clickedPath = host?.clickedEntry?.path {
            paths = [clickedPath]
        }
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    @objc func renameSelected(_ sender: Any?) {
        guard host?.clickedEntry != nil else { return }
        host?.selectClickedItemForRename()
        beginInlineRename()
    }

    @objc func deleteSelected(_ sender: Any?) {
        ensureClickedItemSelected()
        guard let entries = host?.selectedEntries, !entries.isEmpty else { return }
        guard let viewModel = host?.viewModel else { return }
        // 任务 T12: 删除进行中禁用重复触发（后台 I/O 期间拒绝再次删除，避免冲突操作）
        guard !viewModel.state.isDeleting else { return }
        // 任务 T12: 统一走 DeleteConfirmDialog.confirmDelete（全应用唯一确认入口），
        // 替换原 NSAlert 确认（第二套确认流程），"不再询问"语义与主菜单/重复扫描一致。
        DeleteConfirmDialog.confirmDelete(fileCount: entries.count, window: host?.hostWindow) { [weak self] in
            self?.host?.viewModel?.deleteSelected()
        }
    }

    /// 新建文件夹：创建 → 选中新项 → 进入内联重命名（R4-18，与访达一致）。
    ///
    /// 此前有两套流程：⇧⌘N 静默创建（不选中、不改名），右键菜单弹名称输入框。
    /// 现在两个入口都走这一条——同一功能只有一种交互，且创建后立刻可改名。
    func createNewFolderAndRename() {
        guard let viewModel = host?.viewModel else {
            FFDebug.log("[RENAME-DIAG] createNewFolderAndRename: 跳过（无 viewModel, host=\(host == nil ? "nil" : "alive")）")
            return
        }
        // B3 SF-4：智能文件夹是只读虚拟目录，禁止新建文件夹。
        guard SmartFolderActionPolicy.isAllowed(.newFolder, isSmartFolder: viewModel.isSmartFolder) else {
            return
        }
        FFDebug.log("[RENAME-DIAG] createNewFolderAndRename: 调用 createDirectoryThenRenaming, path=\(viewModel.state.path)")
        viewModel.createDirectoryThenRenaming { [weak self] newPath in
            FFDebug.log("[RENAME-DIAG] createNewFolderAndRename 回调: newPath=\(newPath), self=\(self == nil ? "nil" : "alive"), host=\(self?.host == nil ? "nil" : "alive")")
            guard let self, let host = self.host else {
                FFDebug.log("[RENAME-DIAG] createNewFolderAndRename 回调: guard 失败（self=\(self == nil ? "nil" : "alive"), host=\(self?.host == nil ? "nil" : "alive")）")
                return
            }
            let selectedCount = host.viewModel?.selectedFiles.count ?? -1
            FFDebug.log("[RENAME-DIAG] createNewFolderAndRename 回调: revealSelection + beginInlineRename, selectedFiles.count=\(selectedCount)")
            host.revealSelection()
            self.beginInlineRename()
        }
    }

    @objc func createDirectory(_ sender: Any?) {
        createNewFolderAndRename()
    }

    /// v0.7.4 项 6：用所选项目新建文件夹（创建新文件夹并把选中项移入，冲突弹窗询问）
    @objc func createFolderFromSelection(_ sender: Any?) {
        guard let window = host?.hostWindow,
              SmartFolderActionPolicy.isAllowed(.newFolder,
                                                isSmartFolder: host?.viewModel?.isSmartFolder == true)
        else { return }
        host?.viewModel?.createFolderFromSelection(window: window)
    }

    /// 右键菜单"批量重命名…"：转发到 MainWindowController.menuBatchRename，
    /// 选中不足 2 个文件时由 updateMainMenu 禁用并给 tooltip。
    @objc func batchRenameSelected(_ sender: Any?) {
        guard let window = host?.hostWindow else { return }
        (window.windowController as? MainWindowController)?.menuBatchRename(sender)
    }

    @objc func addToFavorites(_ sender: Any?) {
        guard let entry = host?.clickedEntry else { return }
        // Wave2 P0-4（多窗口）：object 携带 host 视图身份，接收方据此过滤本窗口通知
        NotificationCenter.default.post(name: .fileListDidAddFavorite, object: host,
                                        userInfo: ["name": entry.name, "path": entry.path])
    }

    /// T07（Plan 07）：右键「立即删除…」—— 转窗口控制器的同一出口，保证两条入口
    /// 走完全相同的二次确认与执行链（绝不在视图层再写一套删除）。
    @objc func deleteImmediately(_ sender: Any?) {
        ensureClickedItemSelected()
        guard let wc = host?.hostWindow?.windowController as? MainWindowController else { return }
        wc.menuDeleteImmediately(sender)
    }

    // MARK: - T04–T10（Plan 07）新增右键动作

    /// 统一的错误提示（中文 sheet）。所有新动作共用，避免各处手搓 NSAlert。
    private func presentError(_ message: String) {
        guard let window = host?.hostWindow else {
            NSSound.beep()
            return
        }
        _ = window
        FFGlassToast.show(kind: .warning,
                                        title: "操作未完成",
                                        message: message,
                                        scope: .window)
    }

    /// 当前右键目标（多选时取全部选中项；右键未选中项时只取该项）。
    private func actionTargets() -> [FileEntry] {
        let selected = host?.selectedEntries ?? []
        if !selected.isEmpty { return selected }
        if let clicked = host?.clickedEntry { return [clicked] }
        return []
    }

    // MARK: T04 压缩 / 解压

    /// 压缩为 ZIP：单选取源名、多选固定「归档」，冲突递增 2 / 3。
    @objc func compressToZip(_ sender: Any?) {
        guard !(host?.viewModel?.isSmartFolder ?? false) else { return }
        let entries = actionTargets()
        guard !entries.isEmpty else { return }
        guard let destDir = host?.viewModel?.currentPath else { return }
        let sources = entries.map { $0.path }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let existing = Set(try FileManager.default.contentsOfDirectory(atPath: destDir))
                let zipName = FFArchiveService.suggestedCompressTarget(sources: sources,
                                                                       inDirectory: destDir,
                                                                       existingNames: existing)
                let zipPath = (destDir as NSString).appendingPathComponent(zipName)
                let count = try FFArchiveService.create(sources: sources, destination: zipPath)
                try? CoreBridge.shared.invalidateCache(path: zipPath)
                try? CoreBridge.shared.invalidateCache(path: destDir)
                DispatchQueue.main.async {
                    self?.host?.reloadPaneData()
                    FFLog.debug("[T04] 压缩完成 \(count) 项 -> \(zipPath)", log: FFLog.ui)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.presentError("压缩失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// 解压到此处（zip 同级目录）。
    @objc func extractZipHere(_ sender: Any?) {
        extractSelectedZip(intoSelfNamedFolder: false)
    }

    /// 解压到文件夹（新建同名文件夹再解进去）。
    @objc func extractZipToFolder(_ sender: Any?) {
        extractSelectedZip(intoSelfNamedFolder: true)
    }

    private func extractSelectedZip(intoSelfNamedFolder: Bool) {
        guard !(host?.viewModel?.isSmartFolder ?? false) else { return }
        let entries = actionTargets()
        guard entries.count == 1, let zip = entries.first else { return }
        guard zip.path.lowercased().hasSuffix(".zip") else { return }
        guard let parent = host?.viewModel?.currentPath else { return }
        let zipPath = zip.path
        let zipName = zip.name
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let destDir: String
                if intoSelfNamedFolder {
                    let existing = Set(try FileManager.default.contentsOfDirectory(atPath: parent))
                    let name = FFArchiveService.suggestedExtractFolderName(forZipName: zipName, existingNames: existing)
                    destDir = (parent as NSString).appendingPathComponent(name)
                } else {
                    destDir = parent
                }
                let count = try FFArchiveService.extract(zipPath: zipPath,
                                                         destinationDirectory: destDir)
                try? CoreBridge.shared.invalidateCache(path: destDir)
                try? CoreBridge.shared.invalidateCache(path: parent)
                DispatchQueue.main.async {
                    self?.host?.reloadPaneData()
                    FFLog.debug("[T04] 解压完成 \(count) 个文件 -> \(destDir)", log: FFLog.ui)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.presentError("解压失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: T05 共享

    /// 共享…：系统 NSSharingServicePicker（含隔空投送 / 信息 / 邮件 / 备忘录等扩展）。
    @objc func shareSelected(_ sender: Any?) {
        let entries = actionTargets()
        let urls = entries.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        guard let anchorView = host as? NSView else { return }
        let mouse = anchorView.window?.mouseLocationOutsideOfEventStream ?? .zero
        let localPoint = anchorView.convert(mouse, from: nil)
        let rect = NSRect(x: localPoint.x, y: localPoint.y, width: 1, height: 1)
        let picker = NSSharingServicePicker(items: urls)
        picker.show(relativeTo: rect, of: anchorView, preferredEdge: .minY)
    }

    // MARK: T06 新建空白文件

    /// 新建空白文件（子菜单三项分别带 representedObject：扩展名 / nil = 自定义）。
    @objc func createBlankFile(_ sender: Any?) {
        guard !(host?.viewModel?.isSmartFolder ?? false) else { return }
        guard let dir = host?.viewModel?.currentPath else { return }
        let ext = (sender as? NSMenuItem)?.representedObject as? String
        if let ext {
            createBlankFile(in: dir, defaultExtension: ext)
        } else {
            promptCustomBlankFileName(in: dir)
        }
    }

    private func createBlankFile(in dir: String, defaultExtension: String) {
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
        let base = FFNaming.untitledFileBase
        let seed = defaultExtension.isEmpty ? base : "\(base).\(defaultExtension)"
        // R07（2026-12-04，Plan 07 真机取证）：直接套 nextAvailableName 会让**第一个**
        // 空白文件就叫「未命名 副本.txt」—— 那个函数语义是「造副本」，恒加副本后缀。
        // 取名口径抽到 FFDuplicateNaming.availableNewFileName，真机回归可断言。
        let desired = FFDuplicateNaming.availableNewFileName(seed: seed, existingNames: existing)
        let path = (dir as NSString).appendingPathComponent(desired)
        do {
            try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            try? CoreBridge.shared.invalidateCache(path: dir)
            // 与 createNewFolderAndRename 保持一致体验：创建后立刻进内联重命名。
            host?.viewModel?.refresh()
            host?.reloadPaneData()
            registerBlankFileUndo(path: path)
        } catch {
            presentError("无法创建文件：\(error.localizedDescription)")
        }
    }

    private func promptCustomBlankFileName(in dir: String) {
        guard host?.hostWindow != nil else { return }
        // Wave 4A · W4A-3.1：卡片级 L1 液态玻璃弹窗 + 内凹输入井 + 常用后缀快选胶囊。
        //
        // 旧实现是 `NSAlert` + `accessoryView` 塞裸 `NSTextField`：
        // ① 输入框没有井、没有细边，浮在玻璃上读作「一个孤零零的白条」；
        // ② 用户得自己敲 `.md` 这类后缀，而绝大多数新建文件就是那四五种；
        // ③ `beginSheetModal` 挂在窗口层，不是「就在这张卡里」。
        let draft = FFGlassDialogDraft("\(FFNaming.untitledFileBase).txt")
        let suffixes = [".txt", ".md", ".json", ".swift"]
        let finish: (Bool) -> Void = { [weak self] confirmed in
            guard let self, confirmed else { return }
            let raw = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // 三条硬校验：不得含路径分隔符 / 冒号，不得是 . 或 ..，不得为空。
            guard !raw.isEmpty, !raw.contains("/"), !raw.contains(":"),
                  raw != ".", raw != ".." else {
                self.presentError("文件名不合法：不得包含 / 或 :，也不能是 . 或 ..")
                return
            }
            let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            let name = existing.contains(raw)
                ? FFDuplicateNaming.nextAvailableName(for: raw,
                                                     isDirectory: false,
                                                     existingNames: existing)
                : raw
            let path = (dir as NSString).appendingPathComponent(name)
            do {
                try Data().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
                try? CoreBridge.shared.invalidateCache(path: dir)
                self.host?.viewModel?.refresh()
                self.host?.reloadPaneData()
                self.registerBlankFileUndo(path: path)
            } catch {
                self.presentError("无法创建文件：\(error.localizedDescription)")
            }
        }
        // 后缀胶囊点一下：替换掉当前草稿的扩展名（保留用户已输入的主名）。
        let pick: (String) -> Void = { suffix in
            let current = draft.text as NSString
            let stem = current.pathExtension.isEmpty
                ? draft.text
                : current.deletingPathExtension
            draft.text = stem + suffix
        }
        var model = FFGlassDialogModel(
            title: "新建空白文件",
            message: "输入文件名，或点一个常用后缀。",
            iconSymbol: "doc.badge.plus")
        model.well = .text(draft.textBinding, placeholder: "文件名")
        model.accessoryChips = (suffixes, onPick: pick)
        model.buttons = [
            .cancel { },
            .primary("创建") { },
        ]
        FFGlassDialogHost.present(model, scope: cardScopeForDialog()) { index in
            finish(index == 1)
        }
    }

    /// 当前卡片的弹窗作用域：能定位到卡片就用卡片级，否则退窗口级。
    private func cardScopeForDialog() -> FFGlassDialogScope {
        if let wc = host?.hostWindow?.windowController as? MainWindowController,
           let cardID = wc.cardDeck.focusedCardIDForQA {
            return .card(cardID)
        }
        return .window
    }

    /// 新建空文件的撤销：把刚建的空文件移入废纸篓。
    private func registerBlankFileUndo(path: String) {
        guard let wc = host?.hostWindow?.windowController as? MainWindowController else { return }
        wc.registerBlankFileCreationUndo(path: path)
    }

    // MARK: T08 在访达中显示 / 内置终端

    /// 在访达中显示：把这一批选中项交给 Finder 并选中它们。
    @objc func revealInFinderSelecting(_ sender: Any?) {
        let urls = actionTargets().map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// 在内置终端中打开：仅单选文件夹且终端插件启用时可见。
    @objc func openInBuiltInTerminal(_ sender: Any?) {
        guard let entry = actionTargets().first, entry.isDirectory else { return }
        guard let wc = host?.hostWindow?.windowController as? MainWindowController else { return }
        wc.openBuiltInTerminal(atPath: entry.path)
    }

    // MARK: T10 替身 / 显示原身

    /// 制作替身：在当前目录建软链接（命名走「name 替身」递增），注册撤销。
    @objc func makeAliasSelected(_ sender: Any?) {
        guard !(host?.viewModel?.isSmartFolder ?? false) else { return }
        guard let dir = host?.viewModel?.currentPath else { return }
        let entries = actionTargets()
        guard !entries.isEmpty else { return }
        var made: [String] = []
        for entry in entries {
            do {
                let link = try FFAliasHelper.makeSymlink(for: entry.path, inDirectory: dir)
                made.append(link)
            } catch {
                presentError("制作替身失败：\(error.localizedDescription)")
                break
            }
        }
        guard !made.isEmpty else { return }
        try? CoreBridge.shared.invalidateCache(path: dir)
        host?.viewModel?.refresh()
        host?.reloadPaneData()
        if let wc = host?.hostWindow?.windowController as? MainWindowController {
            wc.registerSymlinkCreationUndo(paths: made)
        }
    }

    /// 显示原身：解析软链接 / Alias 目标，导航到其父目录并选中它。
    @objc func showOriginalSelected(_ sender: Any?) {
        let entries = actionTargets()
        guard entries.count == 1, let link = entries.first else { return }
        guard let original = FFAliasHelper.resolveOriginalURL(at: URL(fileURLWithPath: link.path)) else {
            presentError("原身不存在或已被移动。")
            return
        }
        guard let hostView = host as? NSView,
              let wc = host?.hostWindow?.windowController as? MainWindowController,
              let slot = wc.slot(forPaneView: hostView) else { return }
        wc.viewModel(slot: slot).navigate(to: original.deletingLastPathComponent().path,
                                          selecting: original.path)
    }

    @objc func showInfoMenu(_ sender: Any?) {
        let targetPath = host?.clickedEntry?.path ?? host?.viewModel?.selectedFiles.first?.path
        FFLog.debug("[F10-10] showInfoMenu clicked, clickedEntry=\(host?.clickedEntry?.path ?? "nil"), fallback selectedFirst=\(host?.viewModel?.selectedFiles.first?.path ?? "nil"), final=\(targetPath ?? "nil")", log: FFLog.ui)
        if targetPath == nil || (targetPath?.isEmpty ?? true) {
            guard let window = host?.hostWindow else { return }
            FFGlassToast.show(kind: .info,
                                            title: "显示简介",
                                            message: "请先选择一个文件后再查看简介。",
                                            scope: .window)
            return
        }
        // Wave2 P0-4（多窗口）：object 携带 host 视图身份，接收方据此过滤本窗口通知
        NotificationCenter.default.post(name: .fileListShowInfo, object: host, userInfo: ["path": targetPath ?? ""])
    }

    @objc func duplicateScan(_ sender: Any?) {
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: host?.viewModel?.isSmartFolder == true) else { return }
        DuplicateScanWindowController.shared.showWindow()
    }

    /// J3-10: 右键菜单「整理当前目录…」→ 通知主窗口弹出整理预览 Sheet
    @objc func organizeCurrentDirectory(_ sender: Any?) {
        guard SmartFolderActionPolicy.isAllowed(
            .directoryTool, isSmartFolder: host?.viewModel?.isSmartFolder == true) else { return }
        // Wave2 P0-4（多窗口）：object 携带 host 视图身份，接收方据此过滤本窗口通知
        NotificationCenter.default.post(name: .fileListBatchOrganize, object: host,
                                        userInfo: ["path": host?.viewModel?.currentPath ?? ""])
    }

    @objc func generateAITags(_ sender: Any?) {
        triggerAITagGeneration()
    }

    // MARK: - 跨面板操作

    @objc func copyToOtherPane(_ sender: Any?) {
        ensureClickedItemSelected()
        FFLog.debug("[F10-10] copyToOtherPane clicked, side=\(sideString()), clickedEntry=\(host?.clickedEntry?.path ?? "nil"), selectedCount=\(host?.selectedEntries.count ?? 0)", log: FFLog.ui)
        // Wave2 P0-4（多窗口）：object 携带 host 视图身份，接收方据此过滤本窗口通知
        NotificationCenter.default.post(name: .fileListDidCopyToOther, object: host,
                                        userInfo: ["side": sideString(), "clickedPath": host?.clickedEntry?.path])
    }

    @objc func moveToOtherPane(_ sender: Any?) {
        ensureClickedItemSelected()
        FFLog.debug("[F10-10] moveToOtherPane clicked, side=\(sideString()), clickedEntry=\(host?.clickedEntry?.path ?? "nil"), selectedCount=\(host?.selectedEntries.count ?? 0)", log: FFLog.ui)
        NotificationCenter.default.post(name: .fileListDidMoveToOther, object: host,
                                        userInfo: ["side": sideString(), "clickedPath": host?.clickedEntry?.path])
    }

    @objc func openInOtherPane(_ sender: Any?) {
        guard let entry = host?.clickedEntry else { return }
        NotificationCenter.default.post(name: .fileListDidOpenInOther, object: host,
                                        userInfo: ["side": sideString(), "path": entry.path])
    }

    // MARK: - N06（2026-12-02）「移动到 ▸ / 复制到 ▸」二级子菜单动作

    /// 子项携带的目标目录（NSMenuItem.representedObject = 路径字符串）。
    private func targetPath(from sender: Any?) -> String? {
        (sender as? NSMenuItem)?.representedObject as? String
    }

    @objc func moveToTargetPane(_ sender: Any?) {
        postCrossPane(destPath: targetPath(from: sender), isMove: true, chooseFolder: false)
    }

    @objc func copyToTargetPane(_ sender: Any?) {
        postCrossPane(destPath: targetPath(from: sender), isMove: false, chooseFolder: false)
    }

    /// N06：按卡池重建「移动到 ▸ / 复制到 ▸」的子项。
    ///
    /// 目标来自 `dockMoveTargets(sourceSlot:)`——与底坞气泡完全同源，避免
    /// 「右键能选到、底坞选不到」这类两套口径的漂移。子项用 representedObject
    /// 携带目标路径，动作统一走 moveToTargetPane / copyToTargetPane。
    private func rebuildCrossPaneSubmenu(_ item: NSMenuItem, isMove: Bool) {
        guard let submenu = item.submenu else { return }
        submenu.removeAllItems()
        guard let wc = host?.hostWindow?.windowController as? MainWindowController else { return }
        let slot = resolvedSlot() ?? wc.activePaneSlot
        let targets = wc.dockMoveTargets(sourceSlot: slot)

        let action = isMove
            ? #selector(FFPaneActionsController.moveToTargetPane(_:))
            : #selector(FFPaneActionsController.copyToTargetPane(_:))
        for group in [FFDockMoveTargetGroup.visible, .stacked] {
            let items = targets.filter { $0.group == group }
            guard !items.isEmpty else { continue }
            if group == .stacked {
                submenu.addItem(.separator())
                let header = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
                header.isEnabled = false
                submenu.addItem(header)
            }
            for target in items {
                let row = NSMenuItem(title: target.name, action: action, keyEquivalent: "")
                row.target = self
                row.representedObject = target.id
                row.image = FFIcon.template(.folder, size: FFIcon.Metrics.menu)
                row.toolTip = target.id
                submenu.addItem(row)
            }
        }
        submenu.addItem(.separator())
        let choose = NSMenuItem(
            title: "选择其他文件夹…",
            action: isMove
                ? #selector(FFPaneActionsController.moveToChosenFolder(_:))
                : #selector(FFPaneActionsController.copyToChosenFolder(_:)),
            keyEquivalent: ""
        )
        choose.target = self
        choose.image = FFIcon.template(.folderPlus, size: FFIcon.Metrics.menu)
        submenu.addItem(choose)
    }
    @objc func moveToChosenFolder(_ sender: Any?) {
        postCrossPane(destPath: nil, isMove: true, chooseFolder: true)
    }

    @objc func copyToChosenFolder(_ sender: Any?) {
        postCrossPane(destPath: nil, isMove: false, chooseFolder: true)
    }

    /// 统一出口：把「目标目录 / 是否移动 / 是否让用户挑目录」塞进通知 userInfo。
    /// 外壳侧（MainWindowController）据此直调 performCrossPaneOperation(destPath:)。
    private func postCrossPane(destPath: String?, isMove: Bool, chooseFolder: Bool) {
        ensureClickedItemSelected()
        var info: [String: Any] = [
            "side": sideString(),
            "clickedPath": host?.clickedEntry?.path as Any,
        ]
        if let destPath { info["destPath"] = destPath }
        if chooseFolder { info["chooseFolder"] = true }
        // N06：第三栏的 panelSide 也是 .right，必须把真实槽位带出去，
        // 否则「第三张卡右键移动」会被当成右栏（= 第二张卡）发起的操作。
        if let slot = resolvedSlot() { info["slot"] = slot }
        NotificationCenter.default.post(
            name: isMove ? .fileListDidMoveToOther : .fileListDidCopyToOther,
            object: host,
            userInfo: info
        )
    }

    /// B7 #4：文件夹右键「在新标签页中打开」——当前面板组末尾新建并激活

    // MARK: - v0.8.1 Task 3.1 / 3.2 新增入口

    /// 右键「放入 Drop Stack 暂存篮」：把选中项（或右键点击项）入栈，不动磁盘。
    @objc func addToDropStack(_ sender: Any?) {
        let urls = menuTargetURLs()
        guard !urls.isEmpty else { return }
        guard let stackView = hostDropStackView() else { return }
        stackView.store.add(urls: urls)
        stackView.refresh()
    }

    /// 右键「在卡片中预览与编辑」：把单个文本文件送进预览工具页（Task 4.4 再加编辑）。
    @MainActor
    @objc func previewInCard(_ sender: Any?) {
        let urls = menuTargetURLs()
        guard FFDynamicContextMenuBuilder.showsPreviewInCard(for: urls), let url = urls.first else { return }
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        FFPreviewToolPage.shared.pendingFiles = [url.path]
        FFPreviewToolPage.shared.pendingIndex = 0
        _ = AppCoordinator.shared.openTool(.preview, in: windowController)
    }

    /// 右键「⚡ 快捷整理」：走与 AI 条药丸同一个出口（整理预览 Sheet）。
    @objc func quickOrganize(_ sender: Any?) {
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        windowController.menuBatchOrganize(sender)
    }

    /// 空白画布右键「在此打开内置终端」：用系统「终端」打开当前目录（内置 PTY 抽屉在 Task 4.3）。
    /// 右键「在内置终端中打开」。
    ///
    /// B01（Plan 08 · M4）真实缺陷修复：旧实现是 Phase 3 遗留占位 —— 菜单写着
    /// 「在此打开内置终端」，实际却硬编码启动 `/System/Applications/Utilities/Terminal.app`，
    /// 把用户丢给系统终端、内置终端抽屉一次都没被用过。现在改为走
    /// `MainWindowController.openBuiltInTerminal(atPath:)`（B01 已在该出口补上真实 PTY 拉起），
    /// 并在终端插件被停用时给出可读提示而不是静默无反应。
    @objc func openTerminalHere(_ sender: Any?) {
        guard let path = host?.viewModel?.currentPath, !path.isEmpty else { return }
        guard Defaults[.disabledBuiltinPluginIDs].contains(FFBuiltinPlugins.terminalID) == false else {
            presentError("内置终端插件已停用，可在插件中心重新启用后再试。")
            return
        }
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        windowController.openBuiltInTerminal(atPath: path)
    }

    /// 空白画布右键「显示/隐藏点文件」：转交窗口级开关（与「显示」菜单同一状态）。
    @objc func toggleHiddenFilesFromMenu(_ sender: Any?) {
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return }
        windowController.menuToggleHiddenFiles(sender)
    }

    /// 菜单目标：右键点击项若在多选内取全部选中项，否则只取点击项。
    private func menuTargetURLs() -> [URL] {
        if let clicked = host?.clickedEntry {
            let selected = host?.selectedEntries ?? []
            let inSelection = selected.contains { $0.path == clicked.path }
            let entries = inSelection ? selected : [clicked]
            return entries.map { URL(fileURLWithPath: $0.path) }
        }
        return (host?.selectedEntries ?? []).map { URL(fileURLWithPath: $0.path) }
    }

    /// 本面板所在窗口的暂存篮（侧栏底部的唯一那一只）。
    private func hostDropStackView() -> FFDropStackView? {
        guard let windowController = host?.hostWindow?.windowController as? MainWindowController else { return nil }
        return windowController.sidebarView.dropStackView
    }
    @objc func openInNewTab(_ sender: Any?) {
        guard let entry = host?.clickedEntry else { return }
        NotificationCenter.default.post(name: .fileListDidOpenInNewTab, object: host,
                                        userInfo: ["side": sideString(), "path": entry.path])
    }

    // MARK: - 键盘操作

    /// 统一键盘入口（MainWindowController 全局 keyDown monitor / 面板视图 keyDown 调用）：
    /// 快捷键 → QuickLook，Return → 内联重命名，Del → 移到废纸篓。
    /// Wave2 P0-3：键位经 ShortcutCenter 读取设置（默认 空格/Return/Del = 原硬编码行为，
    /// 设置页改键立即生效，旧键自动失效）。
    @discardableResult
    func handlePaneKey(_ event: NSEvent) -> Bool {
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            NotificationCenter.default.post(name: .fileListRequestQuickLook, object: host, userInfo: ["side": sideString()])
            return true
        }
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutRename, event: event) {
            FFDebug.log("[RENAME-DIAG] handlePaneKey: 命中重命名键(keyCode=\(event.keyCode)), isRenaming=\(isRenaming), 将调用 beginInlineRename")
            beginInlineRename()
            return true
        }
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutDelete, event: event) {
            deleteSelected(nil)
            return true
        }
        return false
    }

    /// 打开当前选中的条目（Cmd+O / Cmd+Down 触发，与双击行为一致）
    func openSelectedEntry() {
        guard let entry = host?.viewModel?.selectedFiles.first else { return }
        FFDebug.log("[OPEN] openSelectedEntry side=\(sideString()) selectedCount=\(host?.viewModel?.selectedFiles.count ?? 0) entry=\(entry.name) path=\(entry.path) isDir=\(entry.isDirectory)")
        host?.doubleClickHandler?(entry)
    }

    // MARK: - 内联重命名

    /// 开始内联重命名：选中单个文件时按 Enter 或右键"重命名"触发。
    /// 视图特有的操作（获取文本框、选中项）通过协议委托给视图实现。
    func beginInlineRename() {
        guard !isRenaming else {
            FFDebug.log("[RENAME-DIAG] beginInlineRename: 跳过（已在重命名中）")
            return
        }
        guard let viewModel = host?.viewModel else {
            FFDebug.log("[RENAME-DIAG] beginInlineRename: 跳过（无 viewModel）")
            return
        }
        guard let textField = host?.renameTextFieldForSelection() else {
            FFDebug.log("[RENAME-DIAG] beginInlineRename: 跳过（无法获取 textField）")
            return
        }

        // 获取单选文件
        guard viewModel.selectedFiles.count == 1 else {
            FFDebug.log("[RENAME-DIAG] beginInlineRename: 跳过（选中数量=\(viewModel.selectedFiles.count)，需单选）")
            return
        }
        let entry = viewModel.selectedFiles[0]
        FFDebug.log("[RENAME-DIAG] beginInlineRename: 开始编辑 path=\(entry.path) originalName=\(entry.name)")

        // 记录重命名上下文
        isRenaming = true
        renamingOriginalName = entry.name
        renamingPath = entry.path
        renamingTextField = textField
        renameCancelled = false

        // 进入编辑模式：先用完整文件名（含后缀）填充编辑框--
        // cell 显示名可能不含后缀（showFileExtensions=false 时），直接用显示名编辑
        // 会在提交时丢失后缀。与 Finder 一致：编辑框显示完整名，仅默认选中不含后缀部分。
        textField.stringValue = entry.name
        textField.isEditable = true
        textField.isSelectable = true
        textField.delegate = self

        guard host?.hostWindow?.makeFirstResponder(textField) == true else {
            FFDebug.log("[RENAME-DIAG] beginInlineRename: makeFirstResponder 失败，清理状态返回")
            // 无法进入编辑模式，清理状态
            textField.isEditable = false
            textField.delegate = nil
            isRenaming = false
            renamingOriginalName = ""
            renamingPath = ""
            renamingTextField = nil
            renameCancelled = false
            return
        }
        FFDebug.log("[RENAME-DIAG] beginInlineRename: 已进入编辑模式，textField 成为 firstResponder")

        // 选中文件名（不含扩展名），与访达行为一致
        if let editor = textField.currentEditor() {
            let name = entry.name as NSString
            let extRange = name.range(of: ".", options: .backwards)
            if entry.isDirectory || extRange.location == NSNotFound || extRange.location == 0 {
                editor.selectAll(nil)
            } else {
                editor.selectedRange = NSRange(location: 0, length: extRange.location)
            }
        }
    }

    /// 结束内联重命名，根据取消标志决定是否提交。
    ///
    /// 修复历史 Bug：此前从 `control(_:textView:doCommandBy:)` 的 `insertNewline:` 分支
    /// 直接调用本方法时，NSTextField 的 field editor 尚未将最新文本同步到 `stringValue`，
    /// 导致读到旧值、"输入框消失但名字没变"。
    /// 修复方案：优先从 field editor（`currentEditor()`）读取最新文本。
    func endInlineRename() {
        guard isRenaming else {
            FFDebug.log("[RENAME-DIAG] endInlineRename: 跳过（isRenaming=false，可能已被处理）")
            return
        }
        let textField = renamingTextField
        let originalName = renamingOriginalName
        let path = renamingPath
        let cancelled = renameCancelled
        FFDebug.log("[RENAME-DIAG] endInlineRename: 进入 path=\(path) originalName=\(originalName) cancelled=\(cancelled)")

        // 清理状态
        isRenaming = false
        renamingOriginalName = ""
        renamingPath = ""
        renamingTextField = nil
        renameCancelled = false

        // 恢复 textField 为非编辑状态
        textField?.delegate = nil
        if let tf = textField {
            tf.isEditable = false
            if cancelled {
                tf.stringValue = originalName
            }
        }

        // 取消则不重命名
        guard !cancelled else {
            FFDebug.log("[RENAME-DIAG] endInlineRename: 已取消，不重命名")
            restoreFocus()
            return
        }

        // 提交重命名
        guard let tf = textField else {
            FFDebug.log("[RENAME-DIAG] endInlineRename: textField 为 nil，无法重命名")
            restoreFocus()
            return
        }

        // 关键诊断：在清理状态/关闭编辑框之前，先记录此时 field editor 和 stringValue 的原始值
        let editorBefore = tf.currentEditor()?.string
        let stringValueBefore = tf.stringValue
        FFDebug.log("[RENAME-DIAG] endInlineRename: 读取时刻 [清理状态后/关闭编辑框前] hasEditor=\(tf.currentEditor() != nil) editor.string=\(editorBefore ?? "nil") tf.stringValue=\(stringValueBefore)")

        // Bug 修复：优先从 field editor 读取最新文本。
        // control(_:doCommandBy:) 调用本方法时 field editor 仍活跃，
        // tf.stringValue 尚未同步为用户输入的最新值。
        let newName: String
        if let editor = tf.currentEditor() {
            newName = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            newName = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        FFDebug.log("[RENAME-DIAG] endInlineRename: 最终 newName=\(newName) (trimmed) 是否与原名相同=\(newName == originalName)")
        guard !newName.isEmpty, newName != originalName else {
            FFDebug.log("[RENAME-DIAG] endInlineRename: 名字为空或未变，不重命名 -> 这就是'名字变回旧值'的断点")
            restoreFocus()
            return
        }

        // 后缀变更提醒（与 Finder 一致）：原文件有后缀且新名后缀不同 -> 弹确认框
        let oldExt = (originalName as NSString).pathExtension
        let newExt = (newName as NSString).pathExtension
        if !oldExt.isEmpty && oldExt != newExt {
            // Wave 4A · W4A-3.1：卡片级 L1。
            //
            // 旧实现 `runModal()` 是同步阻塞：重命名动作会卡在这个模态循环里，
            // 而且无法玻璃化。改成异步回调后，取消路径同样回滚输入框并还原焦点。
            var model = FFGlassDialogModel(
                title: "是否保留扩展名",
                message: "原文件名以 \".\(oldExt)\" 结尾，新文件名没有该扩展名。是否仍要使用 \"\(newName)\"？",
                iconSymbol: "questionmark.circle.fill")
            model.buttons = [
                .cancel { },
                .primary("使用新名称") { },
            ]
            let scope: FFGlassDialogScope = {
                if let wc = host?.hostWindow?.windowController as? MainWindowController,
                   let cardID = wc.cardDeck.focusedCardIDForQA {
                    return .card(cardID)
                }
                return .window
            }()
            // 两条分支都在回调里收口：
            //   确认 → 执行重命名 + 还原焦点；
            //   取消 → 把输入框还原成原名 + 还原焦点（与 Finder 行为一致）。
            // 这里显式 `return`：结果尚未产生，绝不能落到下面那句「继续重命名」。
            let backupName = originalName
            FFGlassDialogHost.present(model, scope: scope) { [weak self] ok in
                guard let self else { return }
                if ok == 1 {
                    FFDebug.log("[RENAME-DIAG] endInlineRename: 用户确认使用新名称")
                    self.host?.viewModel?.renameFile(path, to: newName)
                } else {
                    FFDebug.log("[RENAME-DIAG] endInlineRename: 用户在扩展名确认框点了取消")
                    tf.stringValue = backupName
                }
                self.restoreFocus()
            }
            return
        }

        FFDebug.log("[RENAME-DIAG] endInlineRename: 调用 renameFile path=\(path) newName=\(newName)")
        host?.viewModel?.renameFile(path, to: newName)
        restoreFocus()
    }

    /// 恢复焦点到面板视图（tableView / collectionView）
    private func restoreFocus() {
        guard let target = host?.focusRestoreTarget else { return }
        host?.hostWindow?.makeFirstResponder(target)
    }

    // MARK: - AI 自动打标签

    /// AI 自动打标签公共入口（供侧边栏工具面板 AI 工具入口调用）。
    /// 优先使用当前选中文件列表，无选中时回退到右键点击的文件；两者皆无则不执行。
    func triggerAITagGeneration() {
        var entries = host?.selectedEntries ?? []
        if entries.isEmpty {
            if let entry = host?.clickedEntry {
                entries = [entry]
            } else {
                return
            }
        }

        let paths = entries.map { $0.path }
        let totalCount = paths.count

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var successCount = 0
            var totalTagsAdded = 0
            var xattrFailCount = 0
            var firstError: String?

            for path in paths {
                do {
                    let generatedTags = try CoreBridge.shared.generateAITags(path: path)
                    for genTag in generatedTags {
                        let tag = Tag(name: genTag.name, color: genTag.color)
                        if TagBridge.shared.addTag(tag, path: path) {
                            totalTagsAdded += 1
                        } else {
                            xattrFailCount += 1
                        }
                    }
                    successCount += 1
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }

            DispatchQueue.main.async {
                guard let self = self, let window = self.host?.hostWindow else { return }

                if successCount == 0 {
                    FFGlassToast.show(kind: .error,
                                                    title: "AI 标签生成失败",
                                                    message: firstError ?? "未知错误",
                                                    scope: .window)
                    return
                }

                // AI 标签批处理的回执：成功只是「后台做完了」，不该弹模态。
                if successCount == totalCount {
                    var info = "共添加 \(totalTagsAdded) 个标签。"
                    if totalTagsAdded == 0 && xattrFailCount > 0 {
                        info = "无法保存标签。请检查写入权限和磁盘是否支持标签。"
                    } else if totalTagsAdded == 0 {
                        info = "未识别到可分类的文件类型。"
                    } else if xattrFailCount > 0 {
                        info += " \(xattrFailCount) 个标签写入失败。"
                    }
                    FFGlassToast.show(kind: .success,
                                                    title: "已为 \(successCount) 个文件生成 AI 标签",
                                                    message: info,
                                                    scope: .window)
                } else {
                    FFGlassToast.show(kind: .warning,
                                                    title: "部分文件标签生成失败",
                                                    message: "成功 \(successCount) / 总计 \(totalCount)。\(firstError ?? "")",
                                                    scope: .window)
                }

                self.host?.reloadPaneData()
            }
        }
    }
}

// MARK: - NSTextFieldDelegate（内联重命名编辑事件）

extension FFPaneActionsController: NSTextFieldDelegate {

    /// 处理编辑中的特殊按键（Enter 确认 / Esc 取消）
    public func control(_ control: NSControl, textView: NSTextView,
                        doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            // Esc：取消重命名
            FFDebug.log("[RENAME-DIAG] control:doCommandBy cancelOperation(Esc): 触发，设 cancelled=true 调 endInlineRename")
            renameCancelled = true
            endInlineRename()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Enter/Return：直接提交重命名。
            // 不依赖 makeFirstResponder 转移焦点触发 controlTextDidEndEditing--
            // 焦点转移失败时编辑不结束、无法提交（历史 Bug 根因）。
            // endInlineRename 内部会从 field editor 读取最新文本并恢复焦点。
            FFDebug.log("[RENAME-DIAG] control:doCommandBy insertNewline(Enter确认): 触发，调 endInlineRename (isRenaming=\(isRenaming))")
            endInlineRename()
            return true
        default:
            return false
        }
    }

    /// 编辑结束（失焦自动确认 / Esc 取消）
    public func controlTextDidEndEditing(_ obj: Notification) {
        FFDebug.log("[RENAME-DIAG] controlTextDidEndEditing: 触发 (isRenaming=\(isRenaming))")
        guard isRenaming else {
            FFDebug.log("[RENAME-DIAG] controlTextDidEndEditing: isRenaming=false，跳过（防止双重调用）")
            return
        }
        endInlineRename()
    }
}

// MARK: - NSMenuDelegate（动态更新右键菜单）

extension FFPaneActionsController: NSMenuDelegate {

    /// 菜单即将显示时更新：
    /// - 主菜单："打开"项图标根据选中项是文件夹还是文件动态切换
    ///           "标签"项仅当选中单个文件或右键单击时显示
    ///           "移动/复制到另一面板"箭头方向随面板方向同步
    ///           "在对侧面板打开"仅当右键点击项为文件夹时显示
    /// - 标签子菜单：每次显示前重建
    public func menuNeedsUpdate(_ menu: NSMenu) {
        let isMainMenu = (menu !== host?.tagsSubmenu)
        if isMainMenu {
            updateMainMenu(menu)
        } else {
            rebuildTagsSubmenu(menu)
        }
    }

    /// 更新主右键菜单的动态项
    private func updateMainMenu(_ menu: NSMenu) {
        if let old = menu.item(withTitle: "自定义文件夹") { menu.removeItem(old) }
        // v0.7.4 修订 3：判断是否"空白处右键"（未点击任何文件且无选中项）
        let isBlankArea = host?.clickedEntry == nil && (host?.selectedEntries.isEmpty ?? true)
        // B3 SF-4：智能文件夹是只读虚拟目录：粘贴/新建文件夹/用所选新建文件夹均不可用。
        let isSmartFolder = host?.viewModel?.isSmartFolder == true

        // 空白处右键：精简菜单，只保留不需要选中文件的操作
        // 保留：粘贴 / 新建文件夹 / 重复文件扫描
        // 隐藏：打开 / 复制 / 剪切 / 移动与复制到另一面板 / 重命名 / 移动到废纸篓 /
        //       添加到收藏 / 标签 / AI打标 / 显示简介 / 用所选新建文件夹
        if isBlankArea {
            // v0.8.1 Task 3.2：空白画布按设计系统的「隐藏文件专属组」给项——
            // 粘贴 / 新建文件夹 / 在此打开内置终端 / 显示隐藏点文件 / 自动打标签 /
            // 查重 / 批量整理 / 快捷整理 / 显示简介。
            // 绝不出现删除 / 重命名 / 跨栏搬运单文件项（那些依赖选中）。
            var keepTitles: Set<String> = [
                "粘贴", "新建文件夹", FFNaming.duplicateScanBase,
                FFDynamicContextMenuBuilder.Titles.openTerminalHere,
                FFDynamicContextMenuBuilder.Titles.toggleHiddenFiles,
                FFDynamicContextMenuBuilder.Titles.autoTag,
                FFNaming.batchOrganizeBase,
                FFDynamicContextMenuBuilder.Titles.quickOrganize,
                FFDynamicContextMenuBuilder.Titles.showInfo,
            ]
            if isSmartFolder {
                keepTitles.remove("粘贴")
                keepTitles.remove("新建文件夹")
                // 目录范围工具在虚拟源里没有可扫描/整理的目录。
                keepTitles.remove(FFNaming.duplicateScanBase)
                keepTitles.remove(FFNaming.batchOrganizeBase)
                keepTitles.remove(FFDynamicContextMenuBuilder.Titles.quickOrganize)
            }
            for item in menu.items {
                if item.isSeparatorItem { continue }
                item.isHidden = !keepTitles.contains(item.title)
            }
            // R07（2026-12-04，Plan 07 真机取证）：空白画布的 T06「新建空白文件 ▸」
            // 由 applyPlan07DynamicItems 按 isBlankArea 显隐，而这一段提前 return 会把它跳过 ——
            // 真机右键空白处实测该项恒 hidden，等于入口不存在。这里补上同一次调用。
            applyPlan07DynamicItems(to: menu, isBlankArea: isBlankArea, isSmartFolder: isSmartFolder)
            return
        }

        // 非空白处（点击了文件或有选中）：恢复可见，再按需动态调整。
        // 空白画布专属项（在此打开内置终端 / 显示隐藏点文件）在选中态必须保持隐藏——
        // 它们描述的是「这个目录」，不是「这几个文件」。
        let blankCanvasOnly: Set<String> = [
            FFDynamicContextMenuBuilder.Titles.openTerminalHere,
            FFDynamicContextMenuBuilder.Titles.toggleHiddenFiles,
        ]
        for item in menu.items {
            if item.isSeparatorItem { continue }
            item.isHidden = blankCanvasOnly.contains(item.title)
        }
        if isSmartFolder {
            // 写入型入口（粘贴 / 新建文件夹 / 用所选新建文件夹）在虚拟目录里隐藏。
            // 目录范围工具（查重 / 批量整理）同样没有真实目录可作用。
            for title in ["粘贴", "新建文件夹",
                          FFNaming.duplicateScanBase, FFNaming.batchOrganizeBase] {
                menu.items.first(where: { $0.title == title })?.isHidden = true
            }
            menu.items.first(where: { $0.title.contains("用所选") })?.isHidden = true
        }

        // "打开"项图标：文件夹用 folder，文件用 doc
        if let openItem = menu.items.first(where: { $0.title == "打开" }) {
            let isOpenFolder = host?.clickedEntry?.isDirectory == true
            openItem.image = FFIcon.template(isOpenFolder ? .folder : .file,
                                            size: FFIcon.Metrics.menu)
        }

        // "标签"项：仅当选中单个文件或右键单击时显示
        if let tagsItem = menu.items.first(where: { $0.title == "标签" }) {
            let selectedCount = host?.selectedEntries.count ?? 0
            let singleSelected = selectedCount == 1
            let hasClickedSingle = selectedCount == 0 && host?.clickedEntry != nil
            tagsItem.isHidden = !(singleSelected || hasClickedSingle)
        }

        // "移动到 ▸ / 复制到 ▸"：图标方向 + 子菜单重建
        let left = isLeftPane
        if let moveItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.moveToOtherPane
        }) {
            moveItem.image = FFIcon.template(left ? .arrowRight : .arrowLeft,
                                             size: FFIcon.Metrics.menu)
            rebuildCrossPaneSubmenu(moveItem, isMove: true)
        }
        if let copyOtherItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.copyToOtherPane
        }) {
            copyOtherItem.image = FFIcon.template(.copy, size: FFIcon.Metrics.menu)
            rebuildCrossPaneSubmenu(copyOtherItem, isMove: false)
        }

        // "在对侧面板打开"仅当右键点击项为文件夹时显示
        if let openOtherItem = menu.items.first(where: { $0.title == "在对侧面板打开" }) {
            openOtherItem.isHidden = !(host?.clickedEntry?.isDirectory ?? false)
        }

        // B7 #6：单面板（另一面板收起）时隐藏全部跨面板项。
        // B3 SF-4：对侧面板是智能文件夹（只读虚拟目录）时，写入型项也隐藏。
        let windowController = host?.hostWindow?.windowController as? MainWindowController
        let isSinglePane = windowController?.isSinglePaneMode ?? false
        let otherIsSmartFolder: Bool
        if host?.panelSide == .right {
            otherIsSmartFolder = windowController?.leftPaneViewModel.isSmartFolder ?? false
        } else {
            otherIsSmartFolder = windowController?.rightPaneViewModel.isSmartFolder ?? false
        }
        // N06：三栏 + 轨道堆叠后，「另一面板」不再是唯一目标——
        // 单栏时只要卡池里还有别的目录卡，「移动到 ▸」仍有意义，所以不再整项隐藏，
        // 只隐藏其中指向「对侧面板」的那一项（子菜单重建时按单栏过滤）。
        if isSinglePane || otherIsSmartFolder {
            for item in menu.items where item.submenu != nil {
                guard item.title == FFDynamicContextMenuBuilder.Titles.moveToOtherPane
                        || item.title == FFDynamicContextMenuBuilder.Titles.copyToOtherPane else { continue }
                if let submenu = item.submenu {
                    let hasRealTarget = submenu.items.contains {
                        !$0.isSeparatorItem && $0.isEnabled && $0.representedObject != nil
                    }
                    item.isHidden = !hasRealTarget
                }
            }
        }
        if isSinglePane {
            menu.items.first(where: { $0.title == "在对侧面板打开" })?.isHidden = true
        }

        // v0.8.1 Task 3.2：「在卡片中预览与编辑」仅对单个文本类文件显示
        if let previewItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.previewInCard
        }) {
            let urls = (host?.selectedEntries ?? []).map { URL(fileURLWithPath: $0.path) }
            let clicked = host?.clickedEntry.map { [URL(fileURLWithPath: $0.path)] } ?? []
            previewItem.isHidden = !FFDynamicContextMenuBuilder.showsPreviewInCard(
                for: urls.isEmpty ? clicked : urls)
        }

        // B7 #4：「在新卡片中打开」仅对单个文件夹显示
        if let newTabItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.openInNewCard
        }) {
            let single = (host?.selectedEntries.count ?? 0) <= 1
            newTabItem.isHidden = !(single && (host?.clickedEntry?.isDirectory ?? false))
            if #available(macOS 26, *), !isSmartFolder, single,
               let entry = host?.clickedEntry ?? host?.selectedEntries.first, entry.isDirectory {
                menu.insertItem(folderMenu(URL(fileURLWithPath: entry.path)), at: menu.index(of: newTabItem) + 1)
            }
        }

        // v0.7.4 项 6："用所选 X 个项目新建文件夹" 动态标题与显隐
        // 选中 1 个及以上项目时显示（spec: hidden unless items selected）；
        // 智能文件夹（只读虚拟目录）里始终隐藏。
        if let folderFromSelItem = menu.items.first(where: { $0.title.contains("用所选") }) {
            let selectedCount = host?.selectedEntries.count ?? 0
            if selectedCount >= 1 && !isSmartFolder {
                folderFromSelItem.title = selectedCount >= 2
                    ? "用所选 \(selectedCount) 个项目新建文件夹"
                    : "用所选项目新建文件夹"
                folderFromSelItem.isHidden = false
            } else {
                folderFromSelItem.isHidden = true
            }
        }

        // R4-11：批量重命名… 选中 >= 2 文件时可用，否则禁用并给 tooltip
        if let batchItem = menu.items.first(where: { $0.title == FFNaming.batchRenameTitle }) {
            let fileCount = (host?.selectedEntries ?? []).filter { !$0.isDirectory }.count
            let enough = fileCount >= 2
            batchItem.isEnabled = enough
            batchItem.toolTip = enough ? nil : FFNaming.batchRenameRequires
        }

        applyPlan07DynamicItems(to: menu, isBlankArea: isBlankArea, isSmartFolder: isSmartFolder)
    }

    /// T04–T10（Plan 07）· 右键菜单新增项的显隐判定，集中一处。
    ///
    /// 为什么单独抽出来：`updateMainMenu` 已有 50+ 行显隐逻辑，再插 8 组条件会让
    /// 「这一项到底什么时候出现」彻底不可读。这里按「数据前提 → 显隐」两段写，
    /// 每一组都有一行注释说明它依赖什么。
    private func applyPlan07DynamicItems(to menu: NSMenu,
                                         isBlankArea: Bool,
                                         isSmartFolder: Bool) {
        let selected = host?.selectedEntries ?? []
        let targets = selected.isEmpty ? (host?.clickedEntry.map { [$0] } ?? []) : selected
        let clicked = host?.clickedEntry

        // T01：打开方式 ▸ —— 仅单选普通文件（目录有 Finder 自己的「打开方式」，这里不重复）。
        if let openWithItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.openWith
        }) {
            let isSingleFile = targets.count == 1 && !targets[0].isDirectory
            openWithItem.isHidden = !isSingleFile
            if isSingleFile {
                rebuildOpenWithSubmenu(openWithItem, fileURL: URL(fileURLWithPath: targets[0].path))
            }
        }

        // T02：制作副本 —— 有选中、非只读虚拟目录。
        if let dupItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.duplicate
        }) {
            dupItem.isHidden = targets.isEmpty || isSmartFolder
            dupItem.isEnabled = !targets.isEmpty && !isSmartFolder
        }

        // T04：压缩为 ZIP —— 有选中即可（目录也能打包）。
        if let zipItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.compressToZip
        }) {
            zipItem.isHidden = targets.isEmpty || isSmartFolder
        }

        // T04：解压两项 —— 仅「单选 + .zip」。
        let isSingleZip = targets.count == 1
            && targets[0].path.lowercased().hasSuffix(".zip")
        for title in [FFDynamicContextMenuBuilder.Titles.extractHere,
                      FFDynamicContextMenuBuilder.Titles.extractToFolder] {
            menu.items.first(where: { $0.title == title })?.isHidden = !isSingleZip
        }

        // T08：在访达中显示 —— 有选中即可。
        if let revealItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.revealInFinderSelecting
        }) {
            revealItem.isHidden = targets.isEmpty
        }

        // T08：在内置终端中打开 —— 单选文件夹 **且** 终端插件启用。
        if let terminalItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.openInBuiltInTerminal
        }) {
            let isSingleFolder = targets.count == 1 && targets[0].isDirectory
            // 直读持久化的停用清单，不碰 @MainActor 的注册表单例 ——
            // 菜单构造这条路径是 nonisolated 的，跨隔离访问会在 Swift 6 严格并发下编译失败。
            // `disabled_builtin_plugin_ids` 本身就是 isEnabled 的唯一数据源，读它等价、且无隔离问题。
            let terminalEnabled = !Defaults[.disabledBuiltinPluginIDs]
                .contains(FFBuiltinPlugins.terminalID)
            terminalItem.isHidden = !(isSingleFolder && terminalEnabled && !isSmartFolder)
        }

        // T10：制作替身 —— 有选中、非只读虚拟目录。
        if let aliasItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.makeAlias
        }) {
            aliasItem.isHidden = targets.isEmpty || isSmartFolder
        }

        // T10：显示原身 —— 仅单选且该项确实是软链接 / Alias。
        if let originalItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.showOriginal
        }) {
            let isLink = targets.count == 1 && FFAliasHelper.isAliasOrSymlink(at: targets[0].path)
            originalItem.isHidden = !isLink
            originalItem.toolTip = isLink ? nil : "仅对替身 / 符号链接可用"
        }

        // T06：新建空白文件 ▸ —— 仅空白画布右键（目录区），且非只读虚拟目录。
        if let blankItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.newBlankFile
        }) {
            blankItem.isHidden = !isBlankArea || isSmartFolder
            if !blankItem.isHidden { rebuildNewBlankFileSubmenu(blankItem) }
        }

        // T05：共享… —— 有选中即可（目录也能共享）。
        if let shareItem = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.share
        }) {
            shareItem.isHidden = targets.isEmpty
        }

        // 点击项缺失时兜底：右键点在空白处且没有选中，所有指向「具体文件」的项一律隐藏。
        if clicked == nil && selected.isEmpty {
            for title in [FFDynamicContextMenuBuilder.Titles.makeAlias,
                          FFDynamicContextMenuBuilder.Titles.showOriginal,
                          FFDynamicContextMenuBuilder.Titles.share] {
                menu.items.first(where: { $0.title == title })?.isHidden = true
            }
        }
    }

    // MARK: T01 打开方式

    /// 「打开方式 ▸」里每个应用项的 representedObject 携带应用 URL 与文件 URL。
    private struct OpenWithPayload {
        let appURL: URL
        let fileURL: URL
    }

    /// T01：重建「打开方式 ▸」子菜单。
    ///
    /// 每次显示菜单时重建而不是构建时写死：候选应用列表随 LaunchServices 数据库变化
    /// （刚安装/卸载过 app），构建时缓存会让菜单长期显示已不存在的应用。
    private func rebuildOpenWithSubmenu(_ item: NSMenuItem, fileURL: URL) {
        let submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.openWith)
        let apps = FFOpenWithHelper.candidateApps(for: fileURL)
        for app in apps {
            let title = FFOpenWithHelper.menuTitle(for: app)
            let child = NSMenuItem(title: title,
                                   action: #selector(openWithApplication(_:)),
                                   keyEquivalent: "")
            child.target = self
            child.image = FFOpenWithHelper.menuIcon(for: app.url)
            child.representedObject = OpenWithPayload(appURL: app.url, fileURL: fileURL)
            submenu.addItem(child)
            // 默认应用之后断开一条分隔线：置顶项与「其余候选」在语义上是两类。
            if app.isDefault { submenu.addItem(.separator()) }
        }
        if apps.isEmpty {
            let placeholder = NSMenuItem(title: FFOpenWithHelper.noApplicationTitle,
                                         action: nil,
                                         keyEquivalent: "")
            placeholder.isEnabled = false
            submenu.addItem(placeholder)
        }
        submenu.addItem(.separator())
        let other = NSMenuItem(title: FFOpenWithHelper.otherApplicationTitle,
                               action: #selector(openWithOtherApplication(_:)),
                               keyEquivalent: "")
        other.target = self
        other.representedObject = fileURL
        submenu.addItem(other)
        item.submenu = submenu
    }

    /// T01：用指定应用打开文件。
    @objc private func openWithApplication(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? OpenWithPayload else { return }
        NSWorkspace.shared.open([payload.fileURL],
                                withApplicationAt: payload.appURL,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { [weak self] in
                self?.presentError("无法用该应用打开：\(error.localizedDescription)")
            }
        }
    }

    /// T01：「其他…」—— 手动挑一个 .app。
    @objc private func openWithOtherApplication(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "打开"
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let appURL = panel.url else { return }
            NSWorkspace.shared.open([fileURL],
                                    withApplicationAt: appURL,
                                    configuration: NSWorkspace.OpenConfiguration()) { _, error in
                guard let error else { return }
                DispatchQueue.main.async {
                    self?.presentError("无法用该应用打开：\(error.localizedDescription)")
                }
            }
        }
        if let window = host?.hostWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    /// T06：重建「新建空白文件 ▸」三项（TXT / Markdown / 自定义）。
    ///
    /// 每次显示菜单时重建而不是构建时写死：`representedObject` 里带扩展名，
    /// 菜单对象在多次右键之间会被复用，写死会让「自定义」也带上上一次的扩展名。
    private func rebuildNewBlankFileSubmenu(_ item: NSMenuItem) {
        let submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.newBlankFile)
        let specs: [(String, String)] = [("纯文本文档 (.txt)", "txt"),
                                         ("Markdown 文档 (.md)", "md")]
        for (title, ext) in specs {
            let child = NSMenuItem(title: title,
                                   action: #selector(createBlankFile(_:)),
                                   keyEquivalent: "")
            child.target = self
            child.representedObject = ext
            submenu.addItem(child)
        }
        submenu.addItem(.separator())
        let custom = NSMenuItem(title: "自定义文件…",
                                action: #selector(createBlankFile(_:)),
                                keyEquivalent: "")
        custom.target = self
        submenu.addItem(custom)
        item.submenu = submenu
    }

    // MARK: - 标签子菜单

    /// 重建标签二级子菜单
    /// - 顶部：列出现有所有标签（彩色圆点 + 名称，当前文件已有的显示 ✓）
    /// - 分隔线
    /// - "新建标签…" 项
    private func rebuildTagsSubmenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let targets = tagTargets()
        guard !targets.isEmpty else {
            addCreateTagItem(to: menu, paths: [])
            return
        }
        let paths = targets.map(\.path)
        let targetTags = targets.map { TagBridge.shared.cachedTags(path: $0.path) }
        let allTags = TagCatalog.shared.tags

        for tag in allTags {
            let matched = targetTags.filter { tags in
                tags.contains { $0.id == tag.id || $0.name == tag.name }
            }.count
            let item = NSMenuItem(title: tag.name, action: #selector(toggleTagOnFile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["tagId": tag.id, "tagName": tag.name,
                                      "tagColor": tag.color, "paths": paths]
            item.image = makeDotImage(colorHex: tag.color)
            item.state = matched == 0 ? .off : (matched == targets.count ? .on : .mixed)
            menu.addItem(item)
        }

        if !allTags.isEmpty {
            menu.addItem(.separator())
        }
        if targetTags.contains(where: { !$0.isEmpty }) {
            let clear = NSMenuItem(title: "清除所有标签", action: #selector(clearTagsOnTargets(_:)), keyEquivalent: "")
            clear.target = self
            clear.representedObject = paths
            menu.addItem(clear)
        }
        let manage = NSMenuItem(title: "管理标签…", action: #selector(manageTags(_:)), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        addCreateTagItem(to: menu, paths: paths)
    }

    private func addCreateTagItem(to menu: NSMenu, paths: [String]) {
        let createItem = NSMenuItem(title: "新建标签…", action: #selector(showCreateTagDialog(_:)), keyEquivalent: "")
        createItem.target = self
        createItem.representedObject = paths
        createItem.image = FFIcon.template(.plus, size: FFIcon.Metrics.menu)
        menu.addItem(createItem)
    }

    /// 右键目标：若点击项在多选内 → 全部选中项；否则只作用于点击项。
    private func tagTargets() -> [FileEntry] {
        let selected = host?.viewModel?.selectedFiles ?? []
        if let clicked = host?.clickedEntry {
            if selected.contains(where: { $0.path == clicked.path }) { return selected }
            return [clicked]
        }
        return selected
    }

    /// 创建带颜色的圆点 NSImage（用于标签子菜单项图标）；无色返回 nil（不画点）。
    private func makeDotImage(colorHex: String) -> NSImage? {
        guard let color = FFTagColorPalette.resolvedNSColor(forHex: colorHex) else { return nil }
        let size = NSSize(width: 12, height: 12)
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 8, height: 8)).fill()
        image.unlockFocus()
        return image
    }
}

// MARK: - 标签数据读写 + 对话框

extension FFPaneActionsController {

    /// 批量切换标签：全部已有则移除，否则补到所有目标。
    @objc private func toggleTagOnFile(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: Any],
              let tagId = info["tagId"] as? String,
              let tagName = info["tagName"] as? String,
              let paths = info["paths"] as? [String] else { return }
        let tagColor = info["tagColor"] as? String ?? FFTagColorPalette.defaultHex
        let shouldRemove = sender.state == .on

        for path in paths {
            if shouldRemove {
                let existing = TagBridge.shared.getTags(path: path)
                    .first(where: { $0.id == tagId || $0.name == tagName })
                _ = TagBridge.shared.removeTag(tagId, path: path)
                if let existing { host?.viewModel?.registerUndoRemoveTag(tag: existing, path: path) }
            } else {
                let tag = TagCatalog.shared.tag(named: tagName)
                    ?? Tag(id: tagId, name: tagName, color: tagColor)
                _ = TagBridge.shared.addTag(tag, path: path)
                host?.viewModel?.registerUndoAddTag(tag: tag, path: path)
            }
        }

        host?.reloadPaneData()
        NotificationCenter.default.post(name: .fileTagsDidChange, object: nil,
                                        userInfo: ["tags": TagCatalog.shared.tags])
    }

    @objc private func clearTagsOnTargets(_ sender: NSMenuItem) {
        guard let paths = sender.representedObject as? [String], !paths.isEmpty else { return }
        TagCatalog.shared.clearTags(on: paths) { [weak self] in
            self?.host?.reloadPaneData()
        }
    }

    @objc private func manageTags(_ sender: Any?) {
        NotificationCenter.default.post(name: .openSettings, object: nil,
                                        userInfo: ["section": "tagManage"])
    }

    /// 新建标签对话框（创建后批量应用到当前目标）
    @objc private func showCreateTagDialog(_ sender: Any?) {
        guard let window = host?.hostWindow else { return }
        let paths: [String]
        if let sender = sender as? NSMenuItem, let represented = sender.representedObject as? [String] {
            paths = represented
        } else {
            paths = tagTargets().map(\.path)
        }

        FFCreateTagDialog.showCreateTagDialogAndSave(on: window) { [weak self] tag in
            guard let self else { return }
            let saved = TagCatalog.shared.add(name: tag.name, color: tag.color) ?? tag
            TagCatalog.shared.addTag(saved, to: paths) { [weak self] in
                self?.host?.reloadPaneData()
            }
        }
    }

}

extension FFPaneActionsController {
    private struct FolderChoice {
        let url: URL
        let edit: FFFolderCustomization.Edit?
    }

    private func folderMenu(_ url: URL) -> NSMenuItem {
        let root = NSMenuItem(title: "自定义文件夹", action: nil, keyEquivalent: "")
        root.image = FFIcon.template(.palette, size: FFIcon.Metrics.menu)
        let menu = NSMenu()
        root.submenu = menu
        func row(_ parent: NSMenu, _ title: String, _ edit: FFFolderCustomization.Edit?, _ image: NSImage? = nil) {
            let item = parent.addItem(withTitle: title, action: #selector(changeFolderAppearance(_:)), keyEquivalent: "")
            item.target = self
            item.image = image
            item.representedObject = FolderChoice(url: url, edit: edit)
        }
        func group(_ title: String, _ icon: FFIconName) -> NSMenu {
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.image = FFIcon.template(icon, size: FFIcon.Metrics.menu)
            let submenu = NSMenu()
            item.submenu = submenu
            return submenu
        }
        let colors = group("颜色与标签", .tag)
        for tag in TagCatalog.shared.tags where tag.colorIndex != .none {
            row(colors, tag.name, .color(tag.name, tag.colorIndex), makeDotImage(colorHex: tag.color))
        }
        for color in TagColor.allCases where color != .none && !TagCatalog.shared.tags.contains(where: { $0.colorIndex == color }) {
            let name = color.displayName + "色"
            row(colors, name, .color(name, color), makeDotImage(colorHex: color.hex ?? ""))
        }
        let symbols = group("符号", .star)
        for (name, title) in [("star.fill","星标"),("heart.fill","喜爱"),("music.note","音乐"),("film","影片"),
                              ("photo","照片"),("briefcase.fill","工作"),("book.fill","阅读"),("person.fill","个人")] {
            row(symbols, title, .symbol(name), FFIcon.finderFolderSymbol(name))
        }
        let emoji = group("Emoji", .sparkles)
        for text in FFFolderCustomization.emojiChoices { row(emoji, text, .emoji(text)) }
        row(menu, "输入 Emoji 或符号名称…", nil, FFIcon.template(.pencil, size: FFIcon.Metrics.menu))
        row(menu, "恢复默认图标（保留标签）", .reset, FFIcon.template(.refreshCw, size: FFIcon.Metrics.menu))
        menu.addItem(.separator())
        let about = menu.addItem(withTitle: "关于访达同步…", action: #selector(aboutFolderSync), keyEquivalent: "")
        about.target = self
        return root
    }

    @objc private func aboutFolderSync() { FFFolderCustomization.about() }

    @objc private func changeFolderAppearance(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? FolderChoice else { return }
        if let edit = choice.edit { saveFolderAppearance(edit, url: choice.url); return }
        let draft = FFGlassDialogDraft()
        var dialog = FFGlassDialogModel(title: "自定义文件夹", message: "将同步到访达。按 Control + Command + 空格选取 Emoji，或输入 SF Symbols 名称。", iconSymbol: "folder")
        dialog.well = .text(draft.textBinding, placeholder: "单个 Emoji 或 star.fill")
        dialog.buttons = [.cancel {}, .primary("应用") {}]
        FFGlassDialogHost.present(dialog, scope: cardScopeForDialog()) { [weak self] index in
            guard index == 1 else { return }
            let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.saveFolderAppearance(text.count == 1 ? .emoji(text) : .symbol(text), url: choice.url)
        }
    }

    private func saveFolderAppearance(_ edit: FFFolderCustomization.Edit, url: URL) {
        FFFolderCustomization.queue.async { [weak self] in
            let result = Result { try FFFolderCustomization.apply(edit, to: url) }
            DispatchQueue.main.async {
                if case .failure(let error) = result { self?.presentError(error.localizedDescription); return }
                NSWorkspace.shared.noteFileSystemChanged(url.path)
                if case .color = edit {
                    TagService.shared.invalidate(path: url.path)
                    TagService.shared.syncExternalChanges(paths: [url.path], folder: url.deletingLastPathComponent().path)
                }
                ThumbnailManager.shared.refreshWorkspaceIcons()
                self?.host?.reloadPaneData()
            }
        }
    }
}
