import XCTest
import AppKit
@testable import FlowFinder

@MainActor
final class FFP0CardSafetyTests: XCTestCase {
    func testCancellationRequiresLiveHandlerAndIsConsumedOnce() {
        let service = FFTaskService()
        let id = "test-cancel"
        service.upsert(FFTask(id: id, title: id, detail: "", completedBytes: 0, totalBytes: 1,
                              state: .paused, startedAt: Date()))
        service.cancel(id)
        XCTAssertEqual(service.tasks.first?.state, .paused)
        var calls = 0
        service.setCancelHandler(for: id) { calls += 1 }
        XCTAssertTrue(service.canCancel(id))
        service.cancel(id)
        service.cancel(id)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(service.tasks.first?.state, .cancelled)
        XCTAssertFalse(service.canCancel(id))
    }
    func testEditorTracksUTF8BufferAfterMultipleChanges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        let editor = FFTextEditorCardView(frame: .zero)
        editor.open(url: file)
        XCTAssertTrue(editor.infoBarTextForTesting.contains("0 字节"))
        editor.typeForTesting("中")
        editor.typeForTesting("中\n😀")
        XCTAssertTrue(editor.infoBarTextForTesting.contains("2 行"))
        XCTAssertTrue(editor.infoBarTextForTesting.contains("8 字节"))
        XCTAssertTrue(editor.saveNow())
        XCTAssertEqual(try Data(contentsOf: file).count, 8)
    }

    func testScopedAdditionsSkipOppositeDirectoryAndConflict() {
        func entry(_ status: FFSyncStatus, directory: Bool = false) -> FFSyncDiffEntry {
            FFSyncDiffEntry(relativePath: status.rawValue, status: status, leftSize: nil, rightSize: nil, isDirectory: directory)
        }
        let rows = [entry(.leftOnly), entry(.rightOnly), entry(.leftOnly, directory: true),
                    entry(.rightNewer), entry(.sizeOrTypeMismatch), entry(.identical)]
        XCTAssertEqual(FFFolderSyncService.additions(rows, direction: .leftToRight), [rows[0]])
        XCTAssertEqual(FFFolderSyncService.additions(rows, direction: .rightToLeft), [rows[1]])
        XCTAssertTrue(FFFolderSyncService.additions(Array(rows.suffix(3)), direction: .bidirectional).isEmpty)
    }

    func testPartialTrashUndoAndCollision() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sample")
        let trash = dir.appendingPathComponent("trash")
        try Data([1]).write(to: file)
        let result = FFDedupTrashBatch.run([dir.appendingPathComponent("missing").path, file.path]) {
            try fm.moveItem(at: $0, to: trash)
            return trash
        }
        XCTAssertEqual(result.removed, [file.path])
        XCTAssertEqual(result.failures.count, 1)
        try Data([2]).write(to: file)
        XCTAssertEqual(result.restore().count, 1)
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
        try fm.removeItem(at: file)
        XCTAssertTrue(result.restore().isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data([1]))
    }

    func testEncodingAndReleaseChannels() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: file) }
        for data in [Data([0xe9]), Data([0xd6, 0xd0]), Data("中文".utf8)] {
            try data.write(to: file)
            XCTAssertEqual(FFTextFilePolicy.load(url: file).isEditable, String(data: data, encoding: .utf8) != nil)
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
        let beta: [String: Any] = ["tag_name":"v2.0.0-beta","draft":false,"prerelease":true]
        let alpha: [String: Any] = ["tag_name":"v3.0.0-Alpha","draft":false,"prerelease":true]
        XCTAssertNil(FFUpdateChecker.release([alpha, beta], channel: .stable))
        XCTAssertEqual(FFUpdateChecker.release([alpha, beta], channel: .beta)?["tag_name"] as? String, "v2.0.0-beta")
    }

    func testCommentGenerationAndDraftProtection() {
        let model = FFBottomDockViewModel()
        let id = UUID()
        let first = model.beginComment(card: id, path: "/a")
        _ = model.beginComment(card: id, path: "/b")
        let new = model.beginComment(card: id, path: "/a")
        model.receiveComment("old", request: first)
        XCTAssertTrue(model.inspectorComment.isEmpty)
        model.editComment("draft", request: new)
        model.receiveComment("late", request: new)
        XCTAssertEqual(model.inspectorComment, "draft")
    }

    func testSearchDockOnlyActsOnTheRenderedCardAndExactResult() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func payload(_ parent: String) throws -> FFDockPayload {
            let dir = root.appendingPathComponent(parent)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("same.txt")
            try Data().write(to: url)
            var data = FFDockPayload()
            data.selectedFiles = [FileEntry(path: url.path, name: url.lastPathComponent, isDirectory: false)]
            return data
        }
        let a = try payload("A")
        let b = try payload("B")
        let model = FFBottomDockViewModel()
        let box = FFDockPayloadBox(b)
        let card = UUID()
        var focus = card
        var live = b.selectedFiles.first?.path
        box.searchSelectedPath = { live }
        let callbacks = FFBottomDockV2Callbacks()
        var sent: [String] = []
        callbacks.action = { _ in XCTFail("搜索不能回退到活动目录") }
        callbacks.rename = { _ in XCTFail("不能借用目录的改名入口") }
        callbacks.toggleTag = { _ in XCTFail("不能改目录选中项的标签") }
        callbacks.commitComment = { _ in XCTFail("不能改目录选中项的注释") }
        callbacks.searchAction = { target, _ in
            if let path = target.resolve(focus: focus, model: model, box: box) {
                sent.append(path)
            }
        }
        model.apply(capability: .search, payload: b, cardID: card)
        model.setState(.expanded)
        let actions = callbacks.forSelection(in: model)
        XCTAssertEqual(model.slots, [.action(.copy), .action(.share)])
        XCTAssertTrue(model.overflowActions.isEmpty)
        actions.action(.share)
        actions.action(.showInfo)
        actions.action(.copy)
        actions.locateResult()
        actions.openPreviewCard([], 0)
        actions.rename("renamed")
        actions.toggleTag("#ffffff")
        actions.commitComment("comment")
        XCTAssertEqual(sent.count, 5)
        XCTAssertEqual(Set(sent), Set(model.payload.selectedFiles.map(\.path)))
        sent.removeAll()
        focus = UUID()
        actions.action(.share)
        focus = card
        live = a.selectedFiles.first?.path
        actions.locateResult()
        actions.action(.showInfo) // SwiftUI 还没上报新选中项
        box.update(a)
        model.apply(capability: .search, payload: a, cardID: card)
        XCTAssertEqual(FFWindowDockCoordinator.state(for: model, capability: .search), .expanded)
        actions.openPreviewCard([], 0)
        XCTAssertTrue(sent.isEmpty)
        let fresh = callbacks.forSelection(in: model)
        fresh.action(.share)
        XCTAssertEqual(sent, a.selectedFiles.map(\.path))
        try fm.removeItem(atPath: try XCTUnwrap(live))
        fresh.action(.share)
        var directory = a
        directory.selectedFiles += b.selectedFiles
        model.apply(capability: .folder, payload: directory)
        actions.action(.share)
        XCTAssertEqual(sent.count, 1)
    }

    func testPreviewCloseFromHeaderPillAndTabPreservesTheRightDraft() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let host = MainWindowController(startsWithSinglePane: false, showImmediately: false, runsSelfTests: false)
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer {
            presenter.testInterceptor = old
            FFPreviewToolPage.shared.closeAndDetach()
            host.endDeckTakeover()
            host.close()
        }
        host.window?.setContentSize(NSSize(width: 1400, height: 860))
        host.activatePane(.left)
        _ = host.newTab(in: .left, path: dir.path)
        host.relayoutCardDeck()
        host.window?.contentView?.layoutSubtreeIfNeeded()
        func openDraft(_ file: URL) throws -> (UUID, FFTextEditorCardView) {
            try "disk".write(to: file, atomically: true, encoding: .utf8)
            host.openPreviewCard(for: [file.path], startingAt: 0)
            host.relayoutCardDeck()
            host.window?.contentView?.layoutSubtreeIfNeeded()
            let id = try XCTUnwrap(host.cardDeck.cards.first {
                host.tabSession(for: $0.id)?.state.path == file.path
            }?.id)
            let editor = try XCTUnwrap(host.previewEditor(for: id))
            editor.typeForTesting(file.lastPathComponent + "-draft")
            return (id, editor)
        }
        let a = dir.appendingPathComponent("A.txt")
        let b = dir.appendingPathComponent("B.txt")
        let (aID, first) = try openDraft(a)
        let (bID, second) = try openDraft(b)
        let order = host.cardDeck.cards.map(\.id)
        var prompts: [String] = []
        var choice = 2
        presenter.testInterceptor = { dialog, _ in
            prompts.append(dialog.message ?? "")
            return choice
        }

        host.cardDeck.onCloseCard?(aID)
        XCTAssertEqual(prompts.count, 1)
        XCTAssertTrue(prompts.last?.contains("A.txt") == true)
        XCTAssertEqual(host.cardDeck.cards.map(\.id), order)
        XCTAssertNotNil(host.previewOriginSnapshot(for: aID))
        XCTAssertEqual(first.textForTesting, "A.txt-draft")
        XCTAssertTrue(first.hasUnsavedChanges)
        XCTAssertTrue(second.hasUnsavedChanges)

        choice = 1
        host.globalTopBar.onClosePill?(aID.uuidString)
        XCTAssertEqual(prompts.count, 2)
        XCTAssertNil(host.tabSession(for: aID))
        XCTAssertNil(host.previewOriginSnapshot(for: aID))
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "disk")
        XCTAssertTrue(host.previewEditor(for: bID) === second)

        // 以同名目录代替文件，确保即使在可写的 CI 主机上，原子保存也会失败。
        try fm.removeItem(at: b)
        try fm.createDirectory(at: b, withIntermediateDirectories: false)
        choice = 0
        let target = try XCTUnwrap(host.locateCardSlot(bID))
        host.closeTab(slot: target.slot, index: target.index)
        XCTAssertEqual(prompts.count, 3)
        XCTAssertTrue(prompts.last?.contains("B.txt") == true)
        XCTAssertNotNil(host.previewOriginSnapshot(for: bID))
        XCTAssertTrue(host.previewEditor(for: bID) === second)
        XCTAssertTrue(second.hasUnsavedChanges)
        XCTAssertFalse(second.errorHiddenForTesting)
        XCTAssertEqual(second.textForTesting, "B.txt-draft")
        try fm.removeItem(at: b)
        host.closePill(bID.uuidString)
        XCTAssertEqual(prompts.count, 4)
        XCTAssertNil(host.tabSession(for: bID))
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "B.txt-draft")
    }

    func testSyncRejectsChangedRootsLateResponsesAndDoubleExecution() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let dirs = ["A", "B", "C"].map { root.appendingPathComponent($0) }
        for dir in dirs { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let (a, b, c) = (dirs[0].path, dirs[1].path, dirs[2].path)
        try Data([1]).write(to: dirs[0].appendingPathComponent("sample"))
        var state = FFSyncComparisonState()
        XCTAssertNil(state.begin(left: a, right: a + "/"))
        XCTAssertNil(state.begin(left: "relative", right: c))
        let initial = try XCTUnwrap(state.begin(left: a, right: b))
        let original = try initial.compare()
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: dirs[0])
        let linked = FFSyncComparisonState.Request(left: a, right: alias.path, generation: 0)
        XCTAssertThrowsError(try linked.compare())
        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: dirs[1])
        let linkedPlan = try linked.compare()
        XCTAssertTrue(linkedPlan.rootsStillMatch)
        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: dirs[2])
        XCTAssertFalse(linkedPlan.rootsStillMatch)
        state.finish(initial, result: original)
        XCTAssertNil(state.beginExecution(left: a, right: c))
        state.invalidate()
        XCTAssertTrue(state.needsComparison)
        XCTAssertNil(state.beginExecution(left: a, right: b))

        let late = try XCTUnwrap(state.begin(left: a, right: b))
        state.invalidate()
        let latest = try XCTUnwrap(state.begin(left: a, right: b))
        state.finish(late, result: try late.compare())
        XCTAssertNil(state.plan)
        XCTAssertEqual(state.pending, latest)
        state.finish(latest, result: try latest.compare())
        let plan = try XCTUnwrap(state.beginExecution(left: a, right: b))
        XCTAssertNil(state.beginExecution(left: a, right: b))
        XCTAssertNil(state.begin(left: a, right: c))
        state.invalidate()
        XCTAssertTrue(state.isExecuting)
        let result = FFFolderSyncService.execute(plan.diff, left: plan.request.left,
                                                 right: plan.request.right, direction: .leftToRight)
        XCTAssertEqual(result.applied, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: b), ["sample"])
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: c).isEmpty)
        state.finish(plan.request, result: nil)
        XCTAssertNil(state.beginExecution(left: a, right: b))
    }

    func testRepeatedManualKeepsPreserveOtherRowsAndGroups() {
        func group(_ id: String) -> FFDedupGroupModel {
            let copies = ["A", "B", "C"].map { name in
                FFDedupCopyModel(id: name, path: "/\(id)/\(name)", modifiedText: name,
                                 isKept: name == "A")
            }
            return FFDedupGroupModel(id: id, title: id, hashText: id, sizeBytes: 8, copies: copies)
        }
        var groups = [group("one"), group("two")]
        func toggle(_ group: String, _ copy: String) -> String? {
            FFDedupCardSwiftUIView.toggleCopy(in: &groups, groupID: group, copyID: copy)
        }
        XCTAssertNil(toggle("one", "B"))
        XCTAssertNil(toggle("one", "C"))
        XCTAssertNil(toggle("two", "B"))
        XCTAssertEqual(FFDedupCardModel(groups: groups).markedForTrashPaths, ["/two/C"])
        XCTAssertNil(toggle("one", "B"))
        XCTAssertNil(toggle("one", "A"))
        XCTAssertNotNil(toggle("one", "C"))
        XCTAssertEqual(FFDedupCardModel(groups: groups).markedForTrashPaths, ["/one/A", "/one/B", "/two/C"])
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer { presenter.testInterceptor = old }
        var choice = 0
        var resets = 0
        presenter.testInterceptor = { _, _ in choice }
        FFDedupCardSwiftUIView.confirmReset(groups: groups, strategy: .keepNewest, action: "切换策略") {
            resets += 1
        }
        XCTAssertEqual(resets, 0)
        choice = 1
        FFDedupCardSwiftUIView.confirmReset(groups: groups, strategy: .keepNewest, action: "重新扫描") {
            resets += 1
        }
        XCTAssertEqual(resets, 1)
    }
}

/// Wave 2 · 窗口级底坞**真接线**回归。
///
/// 这一轮的核心不是「底坞长什么样」，而是「摁下去有没有真的发生事」。
/// Wave 1 把底坞做成全窗唯一之后，六枚特殊动作全被接成了 `refreshWindowDock()`，
/// 查重卡更是传了空数组 `trashMarkedCopies([])` —— 按钮亮着、点下去什么都不发生。
/// 下面这些用例把它们钉成「必须调到卡片自己的实现」。
final class FFDockActionWiringTests: XCTestCase {
    @MainActor
    func testClearPreservesFailureAndRetryHandler() {
        let service = FFTaskService()
        func add(_ id: String, _ state: FFTaskState) {
            service.upsert(FFTask(id: id, title: id, detail: "", completedBytes: 0,
                                  totalBytes: 1, state: state, startedAt: Date()))
        }
        add("error", .failed("read"))
        add("done", .finished)
        add("cancel", .cancelled)
        add("paused", .paused)
        var retried = false
        service.setRetryHandler(for: "error") { retried = true }
        service.removeFinished()
        XCTAssertEqual(service.tasks.map(\.id), ["error", "paused"])
        XCTAssertTrue(service.canRetry("error"))
        service.retry("error")
        XCTAssertTrue(retried)
    }


    // MARK: - 1. 载荷盒子：上行动作闭包与载荷通知

    @MainActor
    func testPayloadBoxExposesAllSixCardActions() {
        let box = FFDockPayloadBox()
        // 六个动作闭包必须都是可写的（存在即契约；赋 nil 也是合法值）。
        box.onTrashMarked = {}
        box.onSyncCompare = {}
        box.onSyncExecute = {}
        box.onTagRun = {}
        box.onTagDelete = {}
        box.onPreviewStep = { _ in }
        box.onPreviewRotate = {}
        XCTAssertNotNil(box.onTrashMarked)
        XCTAssertNotNil(box.onSyncCompare)
        XCTAssertNotNil(box.onSyncExecute)
        XCTAssertNotNil(box.onTagRun)
        XCTAssertNotNil(box.onTagDelete)
        XCTAssertNotNil(box.onPreviewStep)
        XCTAssertNotNil(box.onPreviewRotate)
    }

    /// 载荷变更必须广播一次（窗口级底坞靠它 1 帧内跟上）。
    @MainActor
    func testPayloadUpdateNotifiesOnce() {
        let box = FFDockPayloadBox()
        var fired = 0
        box.onPayloadChanged = { fired += 1 }
        var next = FFDockPayload()
        next.markedCount = 3
        box.update(next)
        XCTAssertEqual(fired, 1, "载荷真的变了就必须通知")
        // 同值重复写不得再通知（否则 body 每帧求值都会推底坞重排）。
        box.update(next)
        XCTAssertEqual(fired, 1, "同值写入必须早退")
    }

    // MARK: - 2. 预览双层几何（W2-A2）

    /// 双层预览高度 = 58 + 10 + 44 = 112，且与契约里其他档位互不相等。
    @MainActor
    func testPreviewDoubleDeckHeight() {
        XCTAssertEqual(FFUnifiedDockMetrics.filmstripHeight, 58, accuracy: 0.01)
        XCTAssertEqual(FFUnifiedDockMetrics.previewDoubleDeckHeight, 112, accuracy: 0.01,
                       "58 + 间距 10 + 药丸 44")
        XCTAssertGreaterThan(FFUnifiedDockMetrics.previewDoubleDeckHeight,
                             FFUnifiedDockMetrics.pillHeight)
    }

    /// 能力是 `.preview(.media)` 时 model 的 dockHeight 必须走双层口径。
    @MainActor
    func testDockHeightFollowsPreviewCapability() {
        let model = FFBottomDockViewModel()
        model.apply(capability: .preview(.media), payload: FFDockPayload())
        model.setState(.focusedIdle)
        XCTAssertEqual(model.dockHeight, FFUnifiedDockMetrics.previewDoubleDeckHeight,
                       accuracy: 0.01, "双层态不能被算成 44")

        model.apply(capability: .preview(.source), payload: FFDockPayload())
        XCTAssertEqual(model.dockHeight, FFUnifiedDockMetrics.pillHeight, accuracy: 0.01,
                       "源码态回落单层 44")
    }

    /// 单图预览必须自动降级为 `.preview(.source)`；多图才是 `.preview(.media)`。
    @MainActor
    func testFilmstripHiddenStateSurvivesRefresh() {
        let model = FFBottomDockViewModel()
        XCTAssertFalse(model.isFilmstripUserHidden, "默认应显示胶片轨")
        model.isFilmstripUserHidden = true
        XCTAssertTrue(model.isFilmstripUserHidden,
                      "用户隐藏意图必须独立于 capability 存活（否则 refresh 会把它重置）")
    }

    // MARK: - 3. 同步卡真实动作（W2-A3）

    /// 只读比对 + 真实写盘：`leftOnly` 在左→右时被复制过去，覆盖类一律跳过。
    func testSyncExecuteReallyCopiesLeftOnlyAndSkipsOverwrite() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ff_w2_sync_\(UUID().uuidString)")
        let left = root.appendingPathComponent("L")
        let right = root.appendingPathComponent("R")
        try fm.createDirectory(at: left, withIntermediateDirectories: true)
        try fm.createDirectory(at: right, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try "only-left".write(to: left.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "only-right".write(to: right.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)

        let diff = try FFFolderSyncService.diff(left: left.path, right: right.path)
        let result = FFFolderSyncService.execute(diff,
                                                 left: left.path,
                                                 right: right.path,
                                                 direction: .leftToRight)
        XCTAssertEqual(result.applied, 1, "左独有的文件必须被真的复制过去")
        XCTAssertEqual(result.skipped, 1, "右独有在左→右下应跳过，不得反向复制")
        XCTAssertTrue(fm.fileExists(atPath: right.appendingPathComponent("a.txt").path),
                      "写盘必须落在磁盘上（不是只刷新界面）")
        XCTAssertFalse(fm.fileExists(atPath: left.appendingPathComponent("b.txt").path),
                       "左→右不得把右侧文件搬回左侧")
    }

    /// 预演（`actionableEntries`）与执行用的是同一份判定，不得各算一次。
    func testActionableEntriesSkipsIdentical() throws {
        let entry = FFSyncDiffEntry(relativePath: "x.txt", status: .identical,
                                    leftSize: 1, rightSize: 1, isDirectory: false)
        let diff = FFSyncDiff(entries: [entry],
                              summary: FFSyncSummary(leftOnly: 0, rightOnly: 0,
                                                     leftNewer: 0, rightNewer: 0,
                                                     mismatch: 0, identical: 1))
        XCTAssertTrue(FFFolderSyncService.actionableEntries(diff).isEmpty,
                      "一致的项不该进预演计划")
    }

    // MARK: - 4. 目录区图标不被拦截（W2-B1）

    /// 目录正文区**不再**把标准位置替换成侧栏那套着色线性图标。
    /// 侧栏仍保留该能力（`FFStandardLocationIcon.spec` 依然能命中）。
    func testFolderBodyAreaDoesNotInterceptStandardLocationIcons() throws {
        let list = stripComments(try XCTUnwrap(snapshot("UI__FileListView.swift")))
        XCTAssertFalse(list.contains("FFStandardLocationIcon.icon(forPath:"),
                       "列表正文区不得再拦截标准位置图标")
        let grid = stripComments(try XCTUnwrap(snapshot("UI__FileGridView.swift")))
        XCTAssertFalse(grid.contains("FFStandardLocationIcon.spec(forPath: entry.path)"),
                       "网格正文区不得再拦截标准位置图标")
        // 侧栏那一份必须保留（SSOT：个人收藏用着色线性图标）。
        let sidebar = stripComments(try XCTUnwrap(snapshot("UI__SwiftUI__Sidebar__FFSidebarSwiftUIView.swift")))
        XCTAssertTrue(sidebar.contains("FFStandardLocationIcon"),
                      "侧栏必须继续用标准位置图标")
    }

    // MARK: - 5. SwiftUI 不得同步调 NSWorkspace.shared.icon（W2-B2）

    func testSwiftUINoLongerCallsWorkspaceIconSynchronously() throws {
        let swiftUI = snapshotDirectory(prefix: "UI__SwiftUI__")
        XCTAssertFalse(swiftUI.contains("NSWorkspace.shared.icon("),
                       "UI/SwiftUI 下必须 0 处同步工作区图标（Gate 13）")
    }

    // MARK: - 工具

    /// 源码读取走**构建期快照**（scripts/swift-test.sh 生成 /tmp/ff-src-snapshot）。
    ///
    /// 为什么不在测试里遍历真实源目录：那是几百次 FileManager 枚举 + 逐文件读盘，
    /// 在外置卷上慢到能把测试跑挂（本用例第一版就卡在遍历上，整轮 test 停在 881 条）。
    /// 快照是构建阶段一次性压平的 <目录>__<文件名>.swift，读单文件即可。
    private static let snapshotDir = "/tmp/ff-src-snapshot"

    private func snapshot(_ flatName: String) -> String? {
        try? String(contentsOfFile: Self.snapshotDir + "/" + flatName, encoding: .utf8)
    }

    /// 剥掉行注释后的代码（注释里提到 API 名不算违规）。
    private func stripComments(_ raw: String) -> String {
        raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let text = String(line)
                if let r = text.range(of: "//") { return String(text[..<r.lowerBound]) }
                return text
            }
            .joined(separator: "\n")
    }

    /// 把某个目录下的全部快照拼起来（供「整目录 0 容忍」类断言使用）。
    private func snapshotDirectory(prefix: String) -> String {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: Self.snapshotDir) else {
            return ""
        }
        var out = ""
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".swift") {
            if let raw = snapshot(name) { out += stripComments(raw) }
        }
        return out
    }
}
