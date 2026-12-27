import XCTest
@testable import FlowFinder

extension FFAppSettingsTests {
    // MARK: - 06-T01 混卷逐项拖放计划

    func testMixedVolumePlanSplitsPerItemAndInvertsWithCommand() {
        let sameSrc = "/volA/src/same.txt"
        let crossSrc = "/volB/src/cross.txt"
        let dest = "/volA/dest"
        let sameVolCheck: (String, String) -> Bool = { src, dst in
            src.hasPrefix("/volA/") && dst.hasPrefix("/volA/")
        }

        // 默认（跟随访达）：同卷移动、跨卷复制
        let defaultPlan = FFDragBehaviorPolicy.plan(
            paths: [sameSrc, crossSrc],
            destPath: dest,
            behavior: .finder,
            commandPressed: false,
            isSameVolume: sameVolCheck
        )
        XCTAssertEqual(defaultPlan.movePaths, [sameSrc])
        XCTAssertEqual(defaultPlan.copyPaths, [crossSrc])
        XCTAssertTrue(defaultPlan.isMixed)
        XCTAssertEqual(defaultPlan.dragOperation, .copy)
        XCTAssertEqual(defaultPlan.operationLabel, "移动 1、复制 1")
        XCTAssertEqual(FFDragOperationPlan.undoActionName(movedCount: 1, copiedCount: 1), "移动 1 个、复制 1 个项目")

        // 按下 ⌘：逐项反转（同卷变复制、跨卷变移动）
        let invertedPlan = FFDragBehaviorPolicy.plan(
            paths: [sameSrc, crossSrc],
            destPath: dest,
            behavior: .finder,
            commandPressed: true,
            isSameVolume: sameVolCheck
        )
        XCTAssertEqual(invertedPlan.movePaths, [crossSrc])
        XCTAssertEqual(invertedPlan.copyPaths, [sameSrc])
        XCTAssertTrue(invertedPlan.isMixed)
        XCTAssertEqual(invertedPlan.dragOperation, .copy)

        // 纯同卷默认 → 全移动，光标 .move
        let sameOnly = FFDragBehaviorPolicy.plan(
            paths: [sameSrc],
            destPath: dest,
            behavior: .finder,
            commandPressed: false,
            isSameVolume: sameVolCheck
        )
        XCTAssertEqual(sameOnly.movePaths, [sameSrc])
        XCTAssertTrue(sameOnly.copyPaths.isEmpty)
        XCTAssertEqual(sameOnly.dragOperation, .move)
        XCTAssertEqual(sameOnly.operationLabel, "移动")

        // 显式旧偏好 .alwaysCopy / .alwaysMove 在混卷下依然生效并受 ⌘ 反转
        let forceCopy = FFDragBehaviorPolicy.plan(
            paths: [sameSrc, crossSrc],
            destPath: dest,
            behavior: .alwaysCopy,
            commandPressed: false,
            isSameVolume: sameVolCheck
        )
        XCTAssertTrue(forceCopy.movePaths.isEmpty)
        XCTAssertEqual(forceCopy.copyPaths, [sameSrc, crossSrc])

        let forceMoveInverted = FFDragBehaviorPolicy.plan(
            paths: [sameSrc, crossSrc],
            destPath: dest,
            behavior: .alwaysMove,
            commandPressed: true,
            isSameVolume: sameVolCheck
        )
        XCTAssertTrue(forceMoveInverted.movePaths.isEmpty)
        XCTAssertEqual(forceMoveInverted.copyPaths, [sameSrc, crossSrc])

        // 自身 / 后代 / 同父目录过滤
        let valid = FFFileDropPolicy.validSources(
            ["/volA/dest", "/volA/dest/sub", "/volA/dest/sub/sibling.txt", "/volA/parent/item.txt"],
            destination: "/volA/dest/sub"
        )
        XCTAssertEqual(valid, ["/volA/parent/item.txt"])

        // 空目标返回空计划
        let emptyDest = FFDragBehaviorPolicy.plan(
            paths: [sameSrc],
            destPath: "",
            behavior: .finder,
            commandPressed: false,
            isSameVolume: sameVolCheck
        )
        XCTAssertTrue(emptyDest.isEmpty)
        XCTAssertEqual(emptyDest.dragOperation, [])
    }

    // MARK: - 06-T02 Finder 标签合法空集 vs 读取失败

    func testFinderTagSyncRespectsValidEmptyAndPreservesOnUnavailable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ff-t02-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = TagLibraryStore(fileURL: dir.appendingPathComponent("tags.json"))
        // 初始写入一条可见标签
        let initialPlist: [String: Any] = [
            "FinderTags": [
                ["n": "工作", "l": 6, "v": true]
            ]
        ]
        let initialData = try PropertyListSerialization.data(fromPropertyList: initialPlist, format: .binary, options: 0)
        guard case .valid(let initialRecords) = FinderTagSyncService.parseFinderTagsResult(from: initialData) else {
            return XCTFail("Expected valid parse result")
        }
        store.syncFromFinder(initialRecords, allowEmpty: true)
        XCTAssertEqual(store.entries.map(\.name), ["工作"])

        // 合法空集（全部隐藏 v: false）→ 必须清空展示，不可保留旧清单
        let hiddenAllPlist: [String: Any] = [
            "FinderTags": [
                ["n": "工作", "l": 6, "v": false]
            ]
        ]
        let hiddenData = try PropertyListSerialization.data(fromPropertyList: hiddenAllPlist, format: .binary, options: 0)
        guard case .valid(let hiddenRecords) = FinderTagSyncService.parseFinderTagsResult(from: hiddenData) else {
            return XCTFail("Expected valid empty result")
        }
        XCTAssertTrue(hiddenRecords.filter(\.isVisibleInSidebar).isEmpty)
        store.syncFromFinder(hiddenRecords, allowEmpty: true)
        XCTAssertTrue(store.entries.isEmpty)

        // 再恢复一项
        store.syncFromFinder(initialRecords, allowEmpty: true)
        XCTAssertEqual(store.entries.map(\.name), ["工作"])

        // 损坏数据 / 缺失 FinderTags 键 → .unavailable，且默认调用不清空现有库
        let corruptData = Data("not a plist".utf8)
        XCTAssertEqual(FinderTagSyncService.parseFinderTagsResult(from: corruptData), .unavailable)
        let missingKeyData = try PropertyListSerialization.data(fromPropertyList: ["OtherKey": 1], format: .binary, options: 0)
        XCTAssertEqual(FinderTagSyncService.parseFinderTagsResult(from: missingKeyData), .unavailable)
        store.syncFromFinder([])
        XCTAssertEqual(store.entries.map(\.name), ["工作"])
    }

    // MARK: - 06-T03 目录视图三层状态与持久化

    func testDirectoryViewPreferencesDualCardIndependenceAndColumnsRule() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ff-t03-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let prefsURL = dir.appendingPathComponent("prefs.json")
        let store = FFDirectoryViewPreferenceStore(fileURL: prefsURL)

        let pathA = "/tmp/dirA"
        let pathB = "/tmp/dirB"

        // A 改视图为 grid，B 改排序为 size（稀疏补丁互不覆盖）
        store.recordChange(for: pathA, patch: FFDirectoryViewPatch(viewMode: .grid))
        store.recordChange(for: pathA, patch: FFDirectoryViewPatch(sortFieldKey: "size", sortAscending: false))

        // 重新打开 C（模拟重启持久化）应读取到两项叠加
        let reloaded = FFDirectoryViewPreferenceStore(fileURL: prefsURL)
        let resolvedC = reloaded.resolvedConfig(for: pathA)
        XCTAssertEqual(resolvedC.viewMode, .grid)
        XCTAssertEqual(resolvedC.sortFieldKey, "size")
        XCTAssertEqual(resolvedC.sortAscending, false)

        // 应用为全局默认：只更新 globalDefault，绝不覆盖已有目录覆盖
        var customDefault = FFDirectoryViewConfig()
        customDefault.rowDensity = .compact
        customDefault.viewMode = .columns
        reloaded.applyAsGlobalDefault(customDefault)
        XCTAssertEqual(reloaded.resolvedConfig(for: pathB).viewMode, .columns)
        XCTAssertEqual(reloaded.resolvedConfig(for: pathA).viewMode, .grid)

        // 分栏规则：单栏允许 .columns，多栏临时回 .list 且不污染偏好
        XCTAssertEqual(FFDirectoryViewMode.columns.effectiveMode(windowColumnCount: 1), .columns)
        XCTAssertEqual(FFDirectoryViewMode.columns.effectiveMode(windowColumnCount: 2), .list)
        XCTAssertEqual(FFDirectoryViewMode.columns.effectiveMode(windowColumnCount: 4), .list)

        // 恢复默认仅清除目标目录
        reloaded.resetDirectoryToDefault(path: pathA)
        XCTAssertEqual(reloaded.resolvedConfig(for: pathA).viewMode, .columns)

        // 分组折叠记忆按 目录+分组依据 隔离
        reloaded.setGroupCollapsed(true, groupID: "图片", for: pathA, groupBy: "kind")
        XCTAssertEqual(reloaded.collapsedGroupIDs(for: pathA, groupBy: "kind"), ["图片"])
        XCTAssertTrue(reloaded.collapsedGroupIDs(for: pathA, groupBy: "date").isEmpty)
        XCTAssertTrue(reloaded.collapsedGroupIDs(for: pathB, groupBy: "kind").isEmpty)
    }

    // MARK: - 06-T04 插件目录工具栏契约

    func testDirectoryToolbarPluginSlotAndPermissionGating() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ff-t04-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let manifest = FFPluginManifest(
            id: "com.flowfinder.test-tool",
            name: "测试工具",
            entry: "main.wasm",
            slots: [FFPluginSlot.directoryToolbar.rawValue],
            triggers: FFPluginTriggers(uti: [], minSelection: 0),
            permissions: [FFPluginPermission.networkNone.rawValue] // 无 readSelected 权限
        )
        let plugin = try FFPluginValidator.validate(manifest, directory: dir)
        XCTAssertEqual(plugin.slots, [.directoryToolbar])

        let dirAction = FFDirectoryToolbarActionDescriptor(
            pluginID: plugin.manifest.id,
            actionID: "open-terminal",
            title: "打开终端",
            symbolName: "terminal",
            scope: .currentDirectory
        )
        XCTAssertEqual(dirAction.stableID, "com.flowfinder.test-tool.open-terminal")
        XCTAssertTrue(dirAction.defaultInOverflow)
        XCTAssertTrue(FFPluginHostManager.isActionAuthorized(dirAction, plugin: plugin, selectionCount: 0))

        // 无 readSelected 权限的插件禁止访问 .selectedItems
        let selectedAction = FFDirectoryToolbarActionDescriptor(
            pluginID: plugin.manifest.id,
            actionID: "compare-selected",
            title: "对比选中",
            symbolName: "rectangle.split.2x1",
            scope: .selectedItems,
            minSelection: 2
        )
        XCTAssertFalse(FFPluginHostManager.isActionAuthorized(selectedAction, plugin: plugin, selectionCount: 2))
    }

    // MARK: - 06-T01 复核修复：冲突后重算与部分失败保留已成功项

    @MainActor func testCollapsedGroupDragUsesAllThirteenURLs() throws {
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 1...13 {
            try Data([0]).write(to: root.appendingPathComponent("Sample-\(index).txt"))
        }
        let vm = PaneViewModel()
        vm.directoryPreferenceStore = nil
        vm.navigate(to: root.path)
        let deadline = Date().addingTimeInterval(4)
        while vm.files.count != 13 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(vm.files.count, 13)
        vm.state.groupBy = "kind"
        let key = try XCTUnwrap(vm.groupedFiles.first?.key)
        let list = FileListView(frame: NSRect(x: 0, y: 0, width: 400, height: 280))
        list.viewModel = vm
        let header = NSView(frame: list.bounds)
        FFGroupHitView.attach(to: header, model: vm, key: key, toggle: {
            list.toggleGroupCollapseForTesting(key: key)
        }, select: { vm.state.selectedFiles = $0 })
        let hit = try XCTUnwrap(header.subviews.first as? FFGroupHitView)
        hit.toggle()
        XCTAssertTrue(list.collapsedGroupsForTesting.contains(key))
        hit.select(hit.entries())
        XCTAssertEqual(vm.state.selectedFiles.count, 13)
        let items = FFGroupHitView.dragItems(FFDirectoryDrag.roots(hit.entries()), at: .zero)
        XCTAssertEqual(items.count, 13)
        XCTAssertEqual(Set(items.compactMap { ($0.item as? NSURL)?.path }), Set(vm.state.files.map(\.path)))
    }

    @MainActor func testToolbarMovesAndRestoresAcrossWidths() throws {
        let suite = "ff06-" + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var order = FFDirectoryToolOrder()
        order.move("group", toBar: false, before: "terminal")
        order.move("duplicates", toBar: true, before: "view")
        order.save(store)
        let restored = FFDirectoryToolOrder.load(store)
        XCTAssertEqual(restored.more.first, "group")
        XCTAssertEqual(restored.bar.first, "duplicates")
        XCTAssertEqual(restored, order)
        let session = FFDirectoryEditSession(order: restored, titles: FFDirectoryToolOrder.titles,
                                             images: [:], segments: [], store: store)
        session.width = 450
        XCTAssertTrue(session.drop([session.prefix + "group"], bar: true, before: "duplicates"))
        XCTAssertEqual(session.visible.first, "group")
        XCTAssertFalse(session.drop(["other:sort"], bar: false, before: nil))
        XCTAssertTrue(session.drop([session.prefix + "group"], bar: false, before: nil))
        XCTAssertEqual(FFDirectoryToolOrder.load(store).more.last, "group")
        session.width = 110
        XCTAssertEqual(session.visible.count, 1)
        XCTAssertFalse(session.overflow.isEmpty)
    }

    @MainActor func testDirectoryInfoSectionsAndFolderStates() throws {
        let empty = FFIcon.directoryArtwork(folder: true, side: 80, filled: false)
        let full = FFIcon.directoryArtwork(folder: true, side: 80, filled: true)
        XCTAssertNotEqual(empty.tiffRepresentation, full.tiffRepresentation)
        XCTAssertNotEqual(full.tiffRepresentation, FFIcon.directoryArtwork(folder: true, side: 80, filled: true, lift: 1).tiffRepresentation)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("示例.txt")
        try Data("Example".utf8).write(to: file)
        let controller = FileInfoWindowController(filePath: file.path)
        let view = try XCTUnwrap(controller.window?.contentView)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        view.layoutSubtreeIfNeeded()
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        let buttons = descendants(view).compactMap { $0 as? NSButton }
        for title in ["通用","名称与扩展名","注释","打开方式","预览","共享与权限"] {
            let button = try XCTUnwrap(buttons.first { $0.title == title })
            XCTAssertGreaterThan(button.frame.width, 0)
        }
        if FileManager.default.fileExists(atPath: "/tmp/ff06-capture-enabled") {
            for field in descendants(view).compactMap({ $0 as? NSTextField }) {
                if field.stringValue.contains("›") || field.stringValue.contains("/") || field.stringValue.contains(NSUserName()) || field.stringValue.contains(NSFullUserName()) {
                    field.stringValue = "示例"
                }
            }
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/ff06-info-private.png"))
        }
    }

    @MainActor func testInfoActionsOnDisposableFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("item.txt")
        try Data("demo".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o744], ofItemAtPath: url.path)
        let controller = FileInfoWindowController(filePath: url.path)
        defer { controller.close() }
        let view = try XCTUnwrap(controller.window?.contentView)
        view.layoutSubtreeIfNeeded()
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        let controls = all(view).compactMap { $0 as? NSControl }
        let token = try XCTUnwrap(controls.compactMap { $0 as? NSTokenField }.first)
        token.objectValue = ["示例标签"]
        XCTAssertTrue(token.sendAction(token.action, to: token.target))
        TagBridge.shared.invalidateCache(path: url.path)
        XCTAssertEqual(TagBridge.shared.getTags(path: url.path).map { $0.name }, ["示例标签"])
        token.objectValue = [String]()
        XCTAssertTrue(token.sendAction(token.action, to: token.target))
        TagBridge.shared.invalidateCache(path: url.path)
        XCTAssertTrue(TagBridge.shared.getTags(path: url.path).isEmpty)
        let lock = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "已锁定" })
        for state in [NSControl.StateValue.on, .off] {
            lock.state = state
            XCTAssertTrue(lock.sendAction(lock.action, to: lock.target))
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.immutable] as? Bool, state == .on)
        }
        let comment = try XCTUnwrap(controls.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "添加注释…" })
        comment.stringValue = "备注"
        XCTAssertTrue(comment.sendAction(comment.action, to: comment.target))
        XCTAssertEqual(FFFinderCommentStore.read(path: url.path), "备注")
        let suffix = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "隐藏扩展名" })
        suffix.state = .on
        XCTAssertTrue(suffix.sendAction(suffix.action, to: suffix.target))
        XCTAssertTrue(try url.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension == true)
        let section = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == "共享与权限" })
        section.performClick(nil)
        view.layoutSubtreeIfNeeded()
        let rights = try XCTUnwrap(all(view).compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains("只写") })
        rights.selectItem(at: 2)
        XCTAssertTrue(rights.sendAction(rights.action, to: rights.target))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue, 0o544)
        rights.selectItem(at: 3)
        _ = rights.sendAction(rights.action, to: rights.target)
        let name = try XCTUnwrap(controls.compactMap { $0 as? NSTextField }.first { $0.isEditable && $0.stringValue == "item.txt" })
        name.stringValue = "renamed.txt"
        XCTAssertTrue(name.sendAction(name.action, to: name.target))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("renamed.txt")), Data("demo".utf8))
    }

    @MainActor func testFolderAndTextPaperAreSharedAcrossSurfaces() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let doc = root.appendingPathComponent("Sample.txt")
        try Data([65]).write(to: doc)
        let manager = ThumbnailManager.shared
        let done = expectation(description: "directory artwork")
        done.expectedFulfillmentCount = 4
        for url in [root, doc] {
            for side: CGFloat in [16, 80] {
                manager.fetchWorkspaceIcon(for: url.path, pointSize: side, directoryCard: true) { image in
                    let expected = FFIcon.directoryArtwork(folder: url == root, side: side)
                    XCTAssertNotNil(image)
                    XCTAssertEqual(image?.tiffRepresentation, expected.tiffRepresentation)
                    XCTAssertTrue(manager.cachedWorkspaceIcon(for: url.path, pointSize: side) === image)
                    XCTAssertNil(manager.cachedWorkspaceIcon(for: url.path, pointSize: side, directoryCard: false))
                    done.fulfill()
                }
            }
        }
        await fulfillment(of: [done], timeout: 5)
    }

    func testConcurrentWorkspaceIconsPreserveSizeAndRefresh() async throws {
        let manager = ThumbnailManager.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let both = expectation(description: "two icon sizes")
        both.expectedFulfillmentCount = 2
        for size: CGFloat in [18, 96] {
            manager.fetchWorkspaceIcon(for: root.path, pointSize: size) { image in
                XCTAssertEqual(image?.size.width, size)
                both.fulfill()
            }
        }
        await fulfillment(of: [both], timeout: 6)
        XCTAssertNotNil(manager.cachedWorkspaceIcon(for: root.path, pointSize: 96))
        manager.refreshWorkspaceIcons()
        XCTAssertNil(manager.cachedWorkspaceIcon(for: root.path, pointSize: 96))
    }

    func testRealMixedVolumesAndCommand() throws {
        let fm = FileManager.default
        let external = ProcessInfo.processInfo.environment["FF06_TEST_VOLUME"] ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
        guard !FFVolumeIdentity.isSameVolume(fm.temporaryDirectory.path, external), fm.isWritableFile(atPath: external) else { throw XCTSkip("需要隔离的第二卷") }
        let id = "ff06-" + UUID().uuidString
        let a = fm.temporaryDirectory.appendingPathComponent(id)
        let b = URL(fileURLWithPath: external).appendingPathComponent(id)
        try fm.createDirectory(at: a, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: a) }
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: b) }
        let dest = a.appendingPathComponent("target")
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)
        for inverse in [false, true] {
            let local = a.appendingPathComponent("local-\(inverse)")
            let remote = b.appendingPathComponent("remote-\(inverse)")
            for item in [local,remote] { try Data([1,2]).write(to: item) }
            let plan = FFDragBehaviorPolicy.plan(paths: [remote.path,local.path], destPath: dest.path,
                                                  behavior: .finder, commandPressed: inverse)
            XCTAssertEqual(plan.movePaths, [inverse ? remote.path : local.path])
            XCTAssertEqual(plan.copyPaths, [inverse ? local.path : remote.path])
            _ = FFDragTransferExecutor.execute(moveNormalSrcs: plan.movePaths, copyNormalSrcs: plan.copyPaths,
                keepBoth: [], movePathSet: Set(plan.movePaths), destPath: dest.path,
                moveBatch: { paths, _ in
                    for p in paths { try fm.moveItem(atPath: p, toPath: dest.appendingPathComponent((p as NSString).lastPathComponent).path) }
                    return paths
                }, copyBatch: { paths, _ in
                    for p in paths { try fm.copyItem(atPath: p, toPath: dest.appendingPathComponent((p as NSString).lastPathComponent).path) }
                    return paths
                }, moveSingle: { _,_ in XCTFail() }, copySingle: { _,_ in XCTFail() })
            XCTAssertEqual(fm.fileExists(atPath: local.path), inverse)
            XCTAssertEqual(fm.fileExists(atPath: remote.path), !inverse)
            for item in [local,remote] { XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent(item.lastPathComponent)), Data([1,2])) }
        }
    }

    func testConflictSkipRecalculatesPlanAndPartialFailurePreservesMovedItems() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ff-t01-exec-\(UUID().uuidString)")
        let srcDirA = root.appendingPathComponent("volA")
        let srcDirB = root.appendingPathComponent("volB")
        let destDir = root.appendingPathComponent("dest")
        try fm.createDirectory(at: srcDirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: srcDirB, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let moveFile = srcDirA.appendingPathComponent("move.txt")
        let copyFile = srcDirB.appendingPathComponent("copy.txt")
        try Data("move".utf8).write(to: moveFile)
        try Data("copy".utf8).write(to: copyFile)

        // ① 冲突跳过同卷移动项后，有效计划必须只剩跨卷复制
        let initialPlan = FFDragBehaviorPolicy.plan(
            paths: [moveFile.path, copyFile.path],
            destPath: destDir.path,
            behavior: .finder,
            commandPressed: false,
            isSameVolume: { src, _ in src.hasPrefix(srcDirA.path) }
        )
        XCTAssertTrue(initialPlan.isMixed)
        let afterSkipPlan = initialPlan.filtered(to: [copyFile.path])
        XCTAssertFalse(afterSkipPlan.hasMove)
        XCTAssertEqual(afterSkipPlan.copyPaths, [copyFile.path])
        XCTAssertEqual(afterSkipPlan.operationLabel, "复制")

        // ② 混卷执行：移动成功、复制抛出异常 → 已移动项仍完整保留在结果中且可回滚
        let partial = FFDragTransferExecutor.execute(
            moveNormalSrcs: [moveFile.path],
            copyNormalSrcs: [copyFile.path],
            keepBoth: [],
            movePathSet: [moveFile.path],
            destPath: destDir.path,
            moveBatch: { srcs, dst in
                for s in srcs {
                    let name = (s as NSString).lastPathComponent
                    try fm.moveItem(atPath: s, toPath: (dst as NSString).appendingPathComponent(name))
                }
                return srcs
            },
            copyBatch: { _, _ in
                throw NSError(domain: "FFTest", code: 42, userInfo: [NSLocalizedDescriptionKey: "simulated disk full"])
            },
            moveSingle: { _, _ in },
            copySingle: { _, _ in }
        )
        let movedDest = destDir.appendingPathComponent("move.txt").path
        XCTAssertEqual(partial.successCount, 1)
        XCTAssertEqual(partial.totalCount, 2)
        XCTAssertEqual(partial.movedUndoPairs.count, 1)
        XCTAssertEqual(partial.movedUndoPairs.first?.src, moveFile.path)
        XCTAssertEqual(partial.movedUndoPairs.first?.dst, movedDest)
        XCTAssertNotNil(partial.fatalError)
        XCTAssertFalse(partial.failureMessages.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: moveFile.path))
        XCTAssertTrue(fm.fileExists(atPath: movedDest))

        // 验证可撤销（移回原位）与重做（再移回目标）
        try fm.moveItem(atPath: movedDest, toPath: moveFile.path)
        XCTAssertTrue(fm.fileExists(atPath: moveFile.path))
        try fm.moveItem(atPath: moveFile.path, toPath: movedDest)
        XCTAssertTrue(fm.fileExists(atPath: movedDest))
    }

    // MARK: - 06-T02 复核修复：真实 syncNow 后台同步与损坏保护

    func testFinderTagSyncNowProtectsExistingOnCorruptAndMalformedPrimary() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ff-t02-syncnow-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let store = TagLibraryStore(fileURL: dir.appendingPathComponent("tags.json"))
        let primaryURL = dir.appendingPathComponent("synced.plist")
        let fallbackURL = dir.appendingPathComponent("local.plist")

        // 写入非空备用 Preferences/FavoriteTagNames
        let fallbackPlist: [String: Any] = ["FavoriteTagNames": ["错误回退标签"]]
        try PropertyListSerialization.data(fromPropertyList: fallbackPlist, format: .binary, options: 0)
            .write(to: fallbackURL)

        // 先建立合法可见清单
        let validPlist: [String: Any] = ["FinderTags": [["n": "原标签", "l": 6, "v": true]]]
        try PropertyListSerialization.data(fromPropertyList: validPlist, format: .binary, options: 0)
            .write(to: primaryURL)
        let exp1 = expectation(description: "valid syncNow")
        FinderTagSyncService.shared.syncNow(into: store, plistURL: primaryURL, localPrefsURL: fallbackURL) {
            exp1.fulfill()
        }
        wait(for: [exp1], timeout: 5)
        XCTAssertEqual(store.entries.map(\.name), ["原标签"])

        // 损坏主源 + 非空备用源 → 必须保护现有清单，不被备用源覆盖
        try Data("<<<corrupt>>>".utf8).write(to: primaryURL)
        let exp2 = expectation(description: "corrupt syncNow")
        FinderTagSyncService.shared.syncNow(into: store, plistURL: primaryURL, localPrefsURL: fallbackURL) {
            exp2.fulfill()
        }
        wait(for: [exp2], timeout: 5)
        XCTAssertEqual(store.entries.map(\.name), ["原标签"])

        // FinderTags 含无名称字典 → 整份判为损坏，保护现有清单
        let malformedPlist: [String: Any] = ["FinderTags": [["l": 6, "v": true]]]
        try PropertyListSerialization.data(fromPropertyList: malformedPlist, format: .binary, options: 0)
            .write(to: primaryURL)
        let exp3 = expectation(description: "malformed syncNow")
        FinderTagSyncService.shared.syncNow(into: store, plistURL: primaryURL, localPrefsURL: fallbackURL) {
            exp3.fulfill()
        }
        wait(for: [exp3], timeout: 5)
        XCTAssertEqual(store.entries.map(\.name), ["原标签"])

        // 合法全部隐藏 → 必须清空展示
        let hiddenAllPlist: [String: Any] = ["FinderTags": [["n": "原标签", "l": 6, "v": false]]]
        try PropertyListSerialization.data(fromPropertyList: hiddenAllPlist, format: .binary, options: 0)
            .write(to: primaryURL)
        let exp4 = expectation(description: "hiddenAll syncNow")
        FinderTagSyncService.shared.syncNow(into: store, plistURL: primaryURL, localPrefsURL: fallbackURL) {
            exp4.fulfill()
        }
        wait(for: [exp4], timeout: 5)
        XCTAssertTrue(store.entries.isEmpty)
    }

    // MARK: - 06-T03/T04 生产接线验证

    @MainActor func testPaneViewModelDualCardIndependenceAndMenuWiring() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ff-t03t04-wire-\(UUID().uuidString)")
        let dirA = root.appendingPathComponent("dirA")
        let pluginsRoot = root.appendingPathComponent("Plugins")
        let samplePluginDir = pluginsRoot.appendingPathComponent("demo")
        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: samplePluginDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let prefsURL = root.appendingPathComponent("prefs.json")
        let store = FFDirectoryViewPreferenceStore(fileURL: prefsURL)

        let vmA = PaneViewModel(path: dirA.path)
        vmA.directoryPreferenceStore = store
        let vmB = PaneViewModel(path: dirA.path)
        vmB.directoryPreferenceStore = store

        // A 改图标视图，B 改按大小降序：已打开的两张卡互不影响
        let toolbar = PaneToolbar(frame: .zero)
        let density = try XCTUnwrap(toolbar.makeDisplaySettingsMenu(directory: vmA).item(withTitle: "列表行距")?.submenu)
        XCTAssertEqual(density.items.map(\.title), ["紧凑", "标准", "宽松"])
        XCTAssertEqual(FFDirectoryRowDensity.allCases.map(\.rowHeight), [29, 37, 46])
        density.performActionForItem(at: 2)
        XCTAssertEqual(vmA.state.rowDensity, .comfortable)
        XCTAssertEqual(vmB.state.rowDensity, .standard)
        vmA.setViewMode(.grid)
        XCTAssertEqual(vmB.state.viewMode, .list)
        vmB.setSortField(.size, ascending: false)
        XCTAssertEqual(vmA.state.sortField, .name)

        // 新建 C（重启后的存储）应读取到两项叠加
        let reloadedStore = FFDirectoryViewPreferenceStore(fileURL: prefsURL)
        let vmC = PaneViewModel(path: dirA.path)
        vmC.directoryPreferenceStore = reloadedStore
        vmC.applySavedDirectoryPreferences(for: dirA.path)
        XCTAssertEqual(vmC.state.viewMode, .grid)
        XCTAssertEqual(vmC.state.sortField, .size)
        XCTAssertEqual(vmC.state.sortAscending, false)
        XCTAssertEqual(vmC.state.rowDensity, .comfortable)

        // 构造真实插件并挂载到菜单
        let manifest = FFPluginManifest(
            id: "com.flowfinder.wire-demo",
            name: "演示目录工具",
            entry: "main.wasm",
            slots: [FFPluginSlot.directoryToolbar.rawValue],
            triggers: FFPluginTriggers(uti: [], minSelection: 0),
            permissions: [FFPluginPermission.networkNone.rawValue]
        )
        try JSONEncoder().encode(manifest).write(to: samplePluginDir.appendingPathComponent("plugin.json"))
        try Data([0x00, 0x61, 0x73, 0x6d]).write(to: samplePluginDir.appendingPathComponent("main.wasm"))
        let host = FFPluginHostManager(root: pluginsRoot)
        host.scan()

        let menu = NSMenu(title: "更多")
        MainWindowController.appendDirectoryPrefsAndPlugins(to: menu, viewModel: vmC, pluginHost: host)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("应用当前视图为默认"))
        XCTAssertTrue(titles.contains("恢复此目录默认视图"))
        XCTAssertTrue(titles.contains("演示目录工具"))
        XCTAssertFalse(try XCTUnwrap(menu.item(withTitle: "演示目录工具")).isEnabled)
        let tool = FFDirectoryToolbarActionDescriptor(pluginID: manifest.id, actionID: "test", title: "Test", symbolName: "star")
        var calls = 0
        host.registerDirectoryTool(tool) { path, selected in
            calls += 1
            XCTAssertEqual(path, vmC.state.path)
            XCTAssertTrue(selected.isEmpty)
        }
        XCTAssertTrue(host.runDirectoryTool(tool.stableID, in: vmC))
        try FileManager.default.removeItem(at: samplePluginDir.appendingPathComponent("main.wasm"))
        XCTAssertFalse(host.runDirectoryTool(tool.stableID, in: vmC))
        XCTAssertEqual(calls, 1)
    }

    // MARK: - 06-T06/T07 新增分组维度与网格名称位置解析

    func testNewGroupingModesAndGridLabelAutoResolution() {
        let now = Date()
        let old = Calendar.current.date(byAdding: .month, value: -3, to: now) ?? now
        let vm = PaneViewModel(path: "")
        vm.state.files = [
            FileEntry(path: "/tmp/alpha.txt", name: "alpha.txt", isDirectory: false, size: 10, modificationDate: now, creationDate: now),
            FileEntry(path: "/tmp/Beta.pdf", name: "Beta.pdf", isDirectory: false, size: 20, modificationDate: now, creationDate: old),
            FileEntry(path: "/tmp/123.png", name: "123.png", isDirectory: false, size: 30, modificationDate: now, creationDate: now),
            FileEntry(path: "/tmp/folder", name: "folder", isDirectory: true, size: 0, modificationDate: now, creationDate: now),
        ]

        // 按名称分组
        vm.state.groupBy = "name"
        let nameKeys = vm.groupedFiles.map(\.key)
        XCTAssertEqual(nameKeys, ["0–9", "A", "B", "F"])

        // 按创建日期分组
        vm.state.groupBy = "created"
        let createdKeys = vm.groupedFiles.map(\.key)
        XCTAssertTrue(createdKeys.contains("今天"))
        XCTAssertTrue(createdKeys.contains("更早"))

        // 按应用分组（文件夹独立成组）
        vm.state.groupBy = "app"
        XCTAssertEqual(vm.groupedFiles.first?.key, "文件夹")

        // 06-7 网格名称位置自动切换与手动优先
        XCTAssertEqual(FFDirectoryLabelPosition.auto.resolved(cardWidth: 640, iconSize: 48), .right)
        XCTAssertEqual(FFDirectoryLabelPosition.auto.resolved(cardWidth: 380, iconSize: 64), .bottom)
        XCTAssertEqual(FFDirectoryLabelPosition.auto.resolved(cardWidth: 720, iconSize: 96), .bottom)
        XCTAssertEqual(FFDirectoryLabelPosition.bottom.resolved(cardWidth: 720, iconSize: 48), .bottom)
        XCTAssertEqual(FFDirectoryLabelPosition.right.resolved(cardWidth: 380, iconSize: 96), .right)
    }

}
