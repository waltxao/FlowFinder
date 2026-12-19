import AppKit
import Defaults

/// Wave 1 · 窗口级底坞在控制器侧的全部出口。
///
/// 为什么集中在一个 extension 文件：这些方法的调用方只有一处
/// （`FFWindowDockCoordinator.wire()` 里的回调），它们在语义上属于同一层
/// 「底坞要业务做什么」。散进 5 个既有文件会让「谁还能改底坞状态」再次变成谜。
extension MainWindowController {

    // MARK: - 安装

    /// 建窗时把唯一宿主装到内容视图顶层（舞台之上、无裁切）。
    func installWindowDockOverlay() {
        guard let contentView = window?.contentView else { return }
        windowDockCoordinator.install(in: contentView, above: cardDeck.stageView)
    }

    /// W4B-0.1：安装**全窗唯一的窗口级弹窗 / Toast 叠加宿主**。
    ///
    /// 为什么必须在 `installWindowDockOverlay()` 之后：
    ///   · 底坞宿主已经是最上层的一个 AppKit 子视图，弹窗必须压在它之上
    ///     （弹窗打开时底坞不该还能点）；
    ///   · `FFWindowShape.install` 已改过 contentView 的形状/裁切，
    ///     在它之后再挂可以确保不被重新包裹掉。
    ///
    /// 穿透：宿主是 `FFPassThroughHostingView`，没有弹窗/Toast 时空白处返回 nil，
    /// 否则整个窗口都点不动（那正是「加一层全屏 SwiftUI 就废掉交互」的经典事故）。
    func installWindowDialogOverlay() {
        guard let contentView = window?.contentView else { return }
        if windowDialogOverlay.superview === contentView {
            // 已挂载：只把它提到最上层（底坞可能在之后又加过子视图）。
            // **不重建 `rootView`** —— 宿主已经订阅了 presenter / toastManager，
            // 重新赋值只会丢掉 SwiftUI 视图状态（弹窗淡入动画断帧）。
            contentView.addSubview(windowDialogOverlay, positioned: .above, relativeTo: nil)
            return
        }
        windowDialogOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(windowDialogOverlay, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            windowDialogOverlay.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            windowDialogOverlay.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            windowDialogOverlay.topAnchor.constraint(equalTo: contentView.topAnchor),
            windowDialogOverlay.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    /// 全窗唯一的底坞刷新入口（选中 / 焦点 / 切卡 / 终端 / 缩放都调它）。
    ///
    /// 顺序纪律：先让协调器算完底坞的态与高度，再按**新高度**下发列表避让。
    /// 反过来（先避让、后换态）会让展开态的末行被 245pt 卡压住 —— 那正是老缺陷的样子。
    func refreshWindowDock() {
        windowDockCoordinator.refresh()
        applyDockAvoidanceToAllPanes()
    }

    /// 把当前底坞高度下发到三槽的列表/网格底部避让。
    ///
    /// 底坞已上提到窗口层，但**避让仍然是面板级的** —— 列表要给自己那一槽的底坞留出空白。
    /// 高度真源只有一份（`windowDockCoordinator.model.dockHeight`），三槽读同一个值，
    /// 不允许任何一侧自己算第二份。
    func applyDockAvoidanceToAllPanes() {
        let height = windowDockCoordinator.model.dockHeight
        for slot in [0, 1, 2, 3] {
            let terminalOpen = isTerminalOpen(slot: slot)
            let terminalHeight = terminalDrawerHeight(slot: slot)
            fileListView(slot: slot)?.applyDockBottomAvoidance(barHeight: height,
                                                              terminalOpen: terminalOpen,
                                                              terminalHeight: terminalHeight)
            fileGridView(slot: slot)?.applyDockBottomAvoidance(barHeight: height,
                                                              terminalOpen: terminalOpen,
                                                              terminalHeight: terminalHeight)
        }
    }

    /// 工具卡挂载时取它的载荷盒子（同一张卡复用时返回同一实例）。
    func windowDockBox(for cardID: UUID) -> FFDockPayloadBox {
        windowDockCoordinator.box(for: cardID)
    }

    /// 该槽位的磁盘可用文案（底坞态 1 的「N 项 · X GB 可用」）。
    func dockDiskFreeText(slot: Int) -> String {
        let vm = viewModel(slot: slot)
        let path = SmartFolderDisplay.detailsDirectoryPath(path: vm.state.path,
                                                          smartFolder: vm.state.smartFolder)
        return diskFreeText(for: path) ?? ""
    }

    // MARK: - 展开 / 收起

    func dockExpandInspector() {
        let payload = windowDockCoordinator.model.payload
        guard payload.hasSelection || !payload.directoryPath.isEmpty else { return }
        refreshDockInspectorContent()
        windowDockCoordinator.model.setState(.expanded)
        refreshWindowDock()
    }

    func dockCollapseInspector() {
        let model = windowDockCoordinator.model
        model.setState(model.payload.hasSelection ? .focusedSelected : .focusedIdle)
        refreshWindowDock()
    }

    /// 按当前选中（或当前目录）重算展开卡内容。
    func refreshDockInspectorContent() {
        let model = windowDockCoordinator.model
        let payload = model.payload
        if payload.selectedFiles.isEmpty {
            model.inspectorContent = FFBottomDockInspectorContent.makeForDirectory(
                path: payload.directoryPath,
                itemCount: payload.itemCount > 0 ? payload.itemCount : nil,
                diskFreeText: payload.diskFreeText.isEmpty ? nil : payload.diskFreeText)
            setInspectorThumbnail(for: payload.directoryPath.isEmpty ? nil : payload.directoryPath,
                                  expectedCardID: windowDockCoordinator.focusedCardID)
            model.inspectorActiveTags = []
            _ = model.beginComment(card: nil, path: nil)
            return
        }
        let perms: String? = {
            guard payload.selectedFiles.count == 1, let first = payload.selectedFiles.first else { return nil }
            if first.isSystemProtected { return "只读保护" }
            return FileManager.default.isWritableFile(atPath: first.path) ? "可读写" : "只读"
        }()
        model.inspectorContent = FFBottomDockInspectorContent.make(entries: payload.selectedFiles,
                                                                   permissions: perms)
        setInspectorThumbnail(for: payload.selectedFiles.first?.path,
                              expectedCardID: windowDockCoordinator.focusedCardID)
        model.inspectorActiveTags = Set(payload.selectedFiles.flatMap { $0.tags.map(\.color) })
        // W4B-0.14：备注走异步真读 —— 同步 `getxattr` 在慢盘上会卡主线程。
        let commentPath = payload.selectedFiles.count == 1 ? payload.selectedFiles.first?.path : nil
        let expectedCard = windowDockCoordinator.focusedCardID
        // W4C-6：**不再**在主线程跑任何 `getxattr`。先置空，真值由后台读回。
        // 置空而不是保留旧值：换选后旧备注属于上一个文件，留着就是「张冠李戴」。
        let request = model.beginComment(card: expectedCard, path: commentPath)
        if model.capability == .search, let path = commentPath {
            DispatchQueue.global(qos: .utility).async {
                let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.creationDateKey])
                guard let date = values?.creationDate else { return }
                DispatchQueue.main.async {
                    guard model.commentRequest == request,
                          let file = model.payload.selectedFiles.first, file.path == path else { return }
                    let entry = FileEntry(path: path, name: file.name, isDirectory: file.isDirectory,
                                          size: file.size, modificationDate: file.modificationDate, creationDate: date)
                    model.inspectorContent = FFBottomDockInspectorContent.make(entries: [entry], permissions: perms)
                }
            }
        }
        if let commentPath {
            Self.loadDockInspectorComment(for: commentPath, expectedCardID: expectedCard) { [weak self] text in
                guard let self,
                      self.windowDockCoordinator.focusedCardID == expectedCard,
                      self.windowDockCoordinator.model.payload.selectedFiles.first?.path == commentPath else { return }
                self.windowDockCoordinator.model.receiveComment(text, request: request)
            }
        }
    }

    /// 展开卡缩略图：**缓存同步 + 后台异步回填**，绝不在主线程查 LaunchServices。
    ///
    /// 为什么必须这样：`refreshDockInspectorContent()` 在每次选中变化时都会跑（主线程），
    /// 而 `NSWorkspace.icon(forFile:)` 在外置卷 / 网络卷 / TCC 未授权路径上单次可达数十毫秒。
    /// 旧实现在这里同步取两张图（目录态一张、选中态一张），连续点选就能把主线程拖出可见卡顿。
    ///
    /// 回调里必须同时校验「焦点卡没换」与「选中路径没变」——
    /// 慢盘上取图可能耗时数秒，期间用户完全可能换卡或改选中，
    /// 迟到的图标若直接写回，就会在 A 的详情卡上显示 B 的缩略图。
    ///
    /// - Parameters:
    ///   - path: 要取图标的路径（nil 表示清空）。
    ///   - expectedCardID: 发起这次取图时的焦点卡 id（用于丢弃过期回填）。
    private func setInspectorThumbnail(for path: String?, expectedCardID: UUID?) {
        let model = windowDockCoordinator.model
        guard let path, !path.isEmpty else {
            model.inspectorThumbnailPath = nil
            model.inspectorThumbnail = nil
            return
        }
        let edge = model.inspectorThumbEdge
        model.inspectorThumbnailPath = path
        // ① 缓存命中：纯内存查表，同步赋值即可（这是常态，绝大多数路径都已缓存）。
        if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: edge) {
            model.inspectorThumbnail = cached
            return
        }
        // ② 未命中：先给占位，避免展开卡出现一块空白；再后台取真图。
        model.inspectorThumbnail = FFDockPlaceholderIcon.image(pointSize: edge)
        ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: edge) { [weak self] image in
            guard let self, let image else { return }
            MainActor.assumeIsolated {
                let current = self.windowDockCoordinator
                guard current.focusedCardID == expectedCardID else { return }
                guard current.model.inspectorThumbnailPath == path else { return }
                current.model.inspectorThumbnail = image
            }
        }
    }

    /// 读回 Finder 注释（读不到就空串，绝不伪造）。
    /// 经典模式（卡片流未接管）下的底坞定位锚点。
    ///
    /// **W4B-0.14**：旧实现在经典模式仍去问 `cardDeck.cardView(for:)`，必然 nil，
    /// 直接把底坞隐藏 —— 于是「经典模式没有底坞」这个现象从 Wave 1 一直存在。
    /// 这里返回当前活动面板的容器视图（底坞就该停在这张卡的底部内沿）。
    ///
    /// 兜底顺序：活动槽位容器 → 左槽容器 → 窗口内容视图（最后手段，绝不再返回 nil）。
    func classicDockAnchorView() -> NSView? {
        if let view = paneContainer(slot: activePaneSlot) { return view }
        if let view = paneContainer(slot: 0) { return view }
        return window?.contentView
    }

    /// 读 Finder 备注（`kMDItemFinderComment`）。
    ///
    /// **W4B-0.14 修复的主线程阻塞**：本方法是 `@MainActor`（整个控制器都是），
    /// 而 `getxattr` 在慢外置盘 / SMB / TCC 未授权路径上单次可达数十毫秒；
    /// 展开卡每次换选都会调它一次，连续点选就把主线程拖出可见卡顿。
    ///
    /// 现在拆成「同步取一个空的快路径 + 异步真读」：
    ///   · `dockInspectorComment` 保留原签名，仅用于**已在缓存里**的即时显示；
    ///   · 真值走 `loadDockInspectorComment(for:completion:)`（后台队列）。
    /// **W4C-6**：这个同步函数已删除。
    ///
    /// 它原本在主线程调 `getxattr` 探测长度，然后**无条件 `return ""`** ——
    /// 也就是说：真值完全由后台的 `loadDockInspectorComment` 提供，
    /// 而这一次同步 `getxattr` 纯粹是白付的阻塞成本（慢盘 / SMB 上单次数十毫秒，
    /// 展开卡每次换选都要付）。现在 `refreshDockInspectorContent()` 直接置空串，
    /// 只留后台异步读回。
    ///
    /// 判据（W4C-2 计数门禁 #7）：`getxattr(` 在本文件**只允许**出现在
    /// `nonisolated` 的 `loadDockInspectorComment` 内。

    /// 后台真读 Finder 备注，回主线程写入。
    ///
    /// - Parameters:
    ///   - path: 目标文件。
    ///   - expectedCardID: 发起时的焦点卡（用于丢弃过期回填）。
    ///   - completion: 主线程回调；`nil` 表示这条回填已过期，调用方应忽略。
    nonisolated static func loadDockInspectorComment(for path: String,
                                                     expectedCardID: UUID?,
                                                     completion: @escaping @MainActor (String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let key = "com.apple.metadata:kMDItemFinderComment"
            let size = getxattr(path, key, nil, 0, 0, 0)
            var text = ""
            if size > 0 {
                var data = Data(count: size)
                let read = data.withUnsafeMutableBytes { getxattr(path, key, $0.baseAddress, size, 0, 0) }
                if read > 0,
                   let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
                   let parsed = plist as? String {
                    text = parsed
                }
            }
            _ = expectedCardID
            let value = text
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(value) }
            }
        }
    }

    // MARK: - 动作

    /// 底坞动作圆钮 → 既有菜单/文件操作路径（不新造任何 IO）。
    /// 搜索结果不是某一栏目录的选区。卡片、载荷和实时行任一变化都应中止，绝不回退到目录。
    func performSearchDockAction(_ action: FFSearchDockAction, target: FFSearchDockTarget) {
        let dock = windowDockCoordinator
        let focus = isCardDeckTakeoverOn
            ? cardDeck.focusedCardIDForQA
            : FFWindowDockCoordinator.classicFocusTab(controller: self)?.id
        guard dock.focusedCardID == focus,
              let path = target.resolve(focus: focus, model: dock.model, box: focusedDockBox()) else {
            refreshWindowDock()
            FFGlassDialogHost.presentAlert(title: "搜索结果已变化或文件不可用", message: "请重新选择文件后再试。")
            return
        }
        switch action {
        case .expand: dockExpandInspector()
        case .locate:
            locateSearchResult(in: (path as NSString).deletingLastPathComponent, selecting: path)
        case .preview: openPreviewCard(for: [path], startingAt: 0)
        case .file(.copy): copyFilePathsToClipboard([path])
        case .file(.showInfo): showFileInfo(forPath: path)
        case .file(.share):
            NSSharingServicePicker(items: [URL(fileURLWithPath: path)])
                .show(relativeTo: dock.host.bounds, of: dock.host, preferredEdge: .minY)
        case .file:
            FFGlassDialogHost.presentAlert(title: "请在文件所在的目录卡中执行此操作")
        }
    }

    func dockPerform(action: FFBottomDockAction) {
        guard windowDockCoordinator.model.capability != .search else { return }
        activatePane(slot: activePaneSlot)
        switch action {
        case .copy: menuCopy(nil)
        case .cut: menuCut(nil)
        case .paste: menuPaste(nil)
        case .moveTo: menuMoveToOther(nil)
        case .trash: fileListView(slot: activePaneSlot)?.actionsController.deleteSelected(nil)
        case .share:
            let files = viewModel(slot: activePaneSlot).selectedFiles
            guard !files.isEmpty else { return }
            let urls = files.map { URL(fileURLWithPath: $0.path) }
            let anchor = windowDockCoordinator.host
            NSSharingServicePicker(items: urls)
                .show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        case .showInfo:
            guard let path = viewModel(slot: activePaneSlot).selectedFiles.first?.path else { return }
            showFileInfo(forPath: path)
        case .rename:
            let files = viewModel(slot: activePaneSlot).selectedFiles
            guard !files.isEmpty else { return }
            menuBatchRename(nil)
        }
    }

    func dockMoveTo(_ targetPath: String) {
        guard windowDockCoordinator.model.capability != .search else { return }
        // W4B-0.14：`side` 只是 `explicitSourceSlot` 缺失时的兜底字符串，
        // 真正的源槽位由显式参数决定 —— 因此这里必须把 `activePaneSlot` 原样传下去，
        // 不能让「槽 2 被压成 right」的旧映射生效（第三栏的「移动到」会搬错源）。
        performCrossPaneOperation(side: activePaneSlot == 0 ? "left" : "right",
                                  isMove: true,
                                  destPath: targetPath,
                                  sourceSlot: activePaneSlot)
    }

    func dockChooseFolder() {
        guard windowDockCoordinator.model.capability != .search else { return }
        chooseDestinationFolderAndMove(sourceSlot: activePaneSlot)
    }

    func dockOpenPreviewCard(paths: [String], index: Int) {
        guard windowDockCoordinator.model.capability != .search else { return }
        guard !paths.isEmpty else {
            // 展开卡缩略图点击：用当前选中（或当前目录里的可预览项）开预览卡。
            let files = viewModel(slot: activePaneSlot).selectedFiles
            guard !files.isEmpty else { return }
            openPreviewCard(for: files.map(\.path), startingAt: 0)
            return
        }
        openPreviewCard(for: paths, startingAt: index)
    }

    private var editableDockItem: FileEntry? {
        let model = windowDockCoordinator.model
        let files = viewModel(slot: activePaneSlot).selectedFiles
        guard model.capability == .folder, files.count == 1,
              model.payload.selectedFiles.map(\.path) == files.map(\.path) else { return nil }
        return files.first
    }

    func dockRenameSelected(to newName: String) {
        guard let first = editableDockItem else { return }
        viewModel(slot: activePaneSlot).renameFile(first.path, to: newName)
    }

    func dockToggleTag(_ hex: String) {
        guard let first = editableDockItem else { return }
        let name = TagColor.fromHex(hex).displayName
        let has = first.tags.contains {
            FFTagColorPalette.normalizedHex($0.color).caseInsensitiveCompare(
                FFTagColorPalette.normalizedHex(hex)) == .orderedSame
        }
        if has {
            _ = TagBridge.shared.removeTagByName(name, path: first.path)
        } else if let tag = TagCatalog.shared.tags.first(where: { $0.name == name }) {
            _ = TagBridge.shared.addTag(tag, path: first.path)
        }
        refreshDockInspectorContent()
        refreshWindowDock()
    }

    func dockCommitComment(_ text: String) {
        let model = windowDockCoordinator.model
        guard let path = editableDockItem?.path, model.inspectorComment == text else {
            model.commentFeedback = "选区已变化，未保存"
            return
        }
        let key = "com.apple.metadata:kMDItemFinderComment"
        let success: Bool
        if text.isEmpty {
            success = removexattr(path, key, 0) == 0 || errno == ENOATTR
        } else if let data = try? PropertyListSerialization.data(fromPropertyList: text, format: .binary, options: 0) {
            success = data.withUnsafeBytes { setxattr(path, key, $0.baseAddress!, data.count, 0, 0) == 0 }
        } else { success = false }
        if success { model.commentSaved() }
        else { model.commentFeedback = "保存失败，请检查写入权限后重试" }
    }

    // MARK: - AI / 过滤

    func dockOpenAI() {
        guard windowDockCoordinator.model.capability != .search else { return }
        windowDockCoordinator.model.setState(.aiCommand)
        refreshWindowDock()
    }

    func dockCloseAI() {
        let vm = viewModel(slot: activePaneSlot)
        windowDockCoordinator.model.setState(vm.selectedFiles.isEmpty ? .focusedIdle : .focusedSelected)
        applySearchQuery(slot: activePaneSlot, query: "")
        if let target = fileListView(slot: activePaneSlot)?.keyFocusTarget {
            window?.makeFirstResponder(target)
        }
        refreshWindowDock()
    }

    func dockAIQueryChange(_ query: String) {
        applySearchQuery(slot: activePaneSlot, query: query)
    }

    func dockAISubmit(_ query: String) {
        let vm = viewModel(slot: activePaneSlot)
        if let action = FFQuickOrganizeRouter.action(forCommand: query) {
            applySearchQuery(slot: activePaneSlot, query: "")
            dockCloseAI()
            presentQuickOrganize(action: action, for: vm)
        } else {
            applySearchQuery(slot: activePaneSlot, query: query)
        }
    }

    func dockRunQuickOrganize(_ action: FFQuickOrganizeAction) {
        guard windowDockCoordinator.model.capability != .search else { return }
        dockCloseAI()
        presentQuickOrganize(action: action, for: viewModel(slot: activePaneSlot))
    }

    func dockFilterChange(_ query: String) {
        applySearchQuery(slot: activePaneSlot, query: query)
        windowDockCoordinator.model.filterMatchCount = viewModel(slot: activePaneSlot).files.count
    }

    func dockFilterPromote() {
        let model = windowDockCoordinator.model
        let query = model.filterText
        let path = viewModel(slot: activePaneSlot).currentPath
        model.setState(.focusedIdle)
        _ = openSearchCard(query: query, scopePath: path)
    }

    func dockFilterDismiss() {
        applySearchQuery(slot: activePaneSlot, query: "")
        let vm = viewModel(slot: activePaneSlot)
        windowDockCoordinator.model.setState(vm.selectedFiles.isEmpty ? .focusedIdle : .focusedSelected)
        if let target = fileListView(slot: activePaneSlot)?.keyFocusTarget {
            window?.makeFirstResponder(target)
        }
        refreshWindowDock()
    }

    func dockKillSwitch() { menuToggleLocalAIKillSwitch(nil) }

    // MARK: - 特殊卡动作（查重 / 同步 / 标签 / 预览）

    /// 底坞「待清理 N 项」→ 触发**焦点卡自己**的移入废纸篓逻辑。
    ///
    /// 存在意义只有一条：真正删东西。绝不能退化成 `trashMarkedCopies([])`（空数组 = 什么都不删，
    /// 用户却以为清理完成了）或 `refreshWindowDock()`（纯刷新 = 按钮变装饰品）。
    func dockTrashMarked() {
        focusedDockBox()?.onTrashMarked?()
        refreshWindowDock()
    }

    /// 同步卡「预演」→ 触发卡片自己的只读比对。
    func dockSyncCompare() {
        focusedDockBox()?.onSyncCompare?()
        refreshWindowDock()
    }

    /// 同步卡「执行同步」→ 触发卡片自己的写盘同步。
    func dockSyncExecute() {
        focusedDockBox()?.onSyncExecute?()
        refreshWindowDock()
    }

    /// 标签卡「运行规则」→ 触发卡片自己的批处理。
    func dockTagRun() {
        focusedDockBox()?.onTagRun?()
        refreshWindowDock()
    }

    /// 标签卡「删除规则」→ 触发卡片自己的删除逻辑。
    func dockTagDelete() {
        focusedDockBox()?.onTagDelete?()
        refreshWindowDock()
    }

    /// 当前焦点卡的载荷盒子（没有焦点卡时返回 nil，所有动作安全地变成 no-op）。
    func focusedDockBox() -> FFDockPayloadBox? {
        guard let id = windowDockCoordinator.focusedCardID else { return nil }
        return windowDockCoordinator.box(for: id)
    }

    /// 预览卡 ‹ › / ←→：优先交给**卡片自己**（它知道当前帧、能同步自身图像与源列表）。
    ///
    /// 只有卡片没注册闭包时（例如纯源码态、尚未接线的旧预览页）才退回控制器的
    /// `stepPreviewSourceSelection` —— 那是「按源列表选中项前进一格」的旧路径，
    /// 在媒体态下未必等于「预览队列的下一帧」，所以只能当兜底。
    func dockPreviewStep(_ delta: Int) {
        if let step = focusedDockBox()?.onPreviewStep {
            step(delta)
        } else {
            stepPreviewSourceSelection(delta: delta)
        }
        refreshWindowDock()
    }

    func dockToggleFilmstrip() {
        // 只翻用户意图位，不直接改 capability ——
        // capability 的唯一写入点在 `refresh()`（按卡片 kind 重算），
        // 这里若自己写一份，下一次 refresh 立刻覆盖回去，按钮就点不动了。
        windowDockCoordinator.model.isFilmstripUserHidden.toggle()
        refreshWindowDock()
    }

    /// 预览卡「顺时针旋转 90°」→ 交给卡片自己的图像旋转状态。
    ///
    /// 卡片未接线时明确 no-op（旋转是纯视图态，没有「控制器侧等价操作」可以兜底 ——
    /// 硬编一个写盘旋转反而会改用户的原始文件）。
    func dockRotatePreview() {
        focusedDockBox()?.onPreviewRotate?()
        refreshWindowDock()
    }

    /// 「用默认应用打开」→ **当前预览的那个文件**，不是目录里的第一个选中项。
    ///
    /// 旧实现的错位：预览卡正在看第 5 张，点「外部打开」却打开了列表里选中的第 1 项。
    func dockOpenPreviewExternal() {
        let payload = windowDockCoordinator.model.payload
        let playlist = payload.previewPlaylist
        let path: String? = {
            if playlist.indices.contains(payload.previewIndex) {
                return playlist[payload.previewIndex].path
            }
            return playlist.first?.path
        }() ?? viewModel(slot: activePaneSlot).selectedFiles.first?.path
        guard let path else { return }
        NSWorkspace.shared.openFile(path)
    }
}
