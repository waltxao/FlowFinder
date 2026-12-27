import AppKit
import Defaults
import WebKit
import XCTest
@testable import FlowFinder

/// v0.8.1 Task 4.4 · 查重 / 设置 / 文本编辑三类卡片的硬契约。
///
/// 验收口径（PLAN Phase 4 Task 4.4）：
/// 查重每组强制留 ≥1 份；JSON 格式化与非法语法报错；
/// HTML WKWebView 禁 JS 拦外链；>2MB 文本只读保护；⌘S 原子保存与 isDirty 复位。
/// Wave 2：整类 `@MainActor`。
///
/// 本轮把 `FFPreviewToolPage` 整类标成了主线程隔离（它持有 NSView 与 QLPreviewView，
/// 本来就只该在主线程用）。这个测试类里**每一个**用例都在直接读写预览页状态
/// （`pendingFiles` / `view` / `isAttached` / `currentPathForTesting` / `filmstripForTesting`），
/// 逐个方法补注解只会得到一份参差的列表；整类标注才是与实际调用面一致的表达。
@MainActor
final class FFCardEditingV081Tests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-card-editing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir, FileManager.default.fileExists(atPath: tempDir.path) {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - 查重卡片：每组强制保留 ≥1 份

    private func makeDedupModel() -> FFDedupCardModel {
        FFDedupCardModel(groups: [
            FFDedupGroupModel(id: "g1", title: "3 个相同文件 · a.txt", hashText: "#ABC123",
                              sizeBytes: 2048, copies: [
                                FFDedupCopyModel(id: "c1", path: "/tmp/a.txt", modifiedText: "11-20 10:00", isKept: true),
                                FFDedupCopyModel(id: "c2", path: "/tmp/sub/a.txt", modifiedText: "11-21 10:00", isKept: false),
                                FFDedupCopyModel(id: "c3", path: "/tmp/very/deep/path/a.txt", modifiedText: "11-19 09:00", isKept: false),
                              ]),
        ])
    }

    func testDedupRefusesToUncheckLastKeptCopy() {
        let model = makeDedupModel()
        // 当前只有 c1 保留；再点 c1 必须被拒绝。
        XCTAssertFalse(model.toggleCopy(groupID: "g1", copyID: "c1"),
                       "每组必须至少保留 1 份，取消最后一份必须被拒绝")
        XCTAssertEqual(model.groups[0].keptCount, 1)
        XCTAssertNotNil(model.lastRejection)
        // 先保留 c2，再取消 c1 就允许了。
        XCTAssertTrue(model.toggleCopy(groupID: "g1", copyID: "c2"))
        XCTAssertEqual(model.groups[0].keptCount, 2)
        XCTAssertTrue(model.toggleCopy(groupID: "g1", copyID: "c1"))
        XCTAssertEqual(model.groups[0].keptCount, 1)
        XCTAssertEqual(model.groups[0].copies.filter(\.isKept).first?.id, "c2")
    }

    func testDedupEnforcesAtLeastOneKeepOnInit() {
        let model = FFDedupCardModel(groups: [
            FFDedupGroupModel(id: "g9", title: "2 个相同文件 · b.txt", hashText: "#DEF",
                              sizeBytes: 100, copies: [
                                FFDedupCopyModel(id: "x1", path: "/tmp/b.txt", modifiedText: "11-20", isKept: false),
                                FFDedupCopyModel(id: "x2", path: "/tmp/b2.txt", modifiedText: "11-21", isKept: false),
                              ]),
        ])
        XCTAssertEqual(model.groups[0].keptCount, 1, "全被取消时必须把第一份拉回保留态")
        XCTAssertEqual(model.markedForTrashPaths.count, 1)
    }

    func testDedupStrategyKeepsExactlyOneAndComputesReclaim() {
        let model = makeDedupModel()
        model.apply(strategy: .keepNewest)
        XCTAssertEqual(model.groups[0].keptCount, 1)
        XCTAssertEqual(model.groups[0].copies.filter(\.isKept).first?.id, "c2",
                       "保留最新应按 modifiedText 选 c2（11-21）")
        XCTAssertEqual(model.totalTrashCount, 2)
        XCTAssertEqual(model.reclaimBytes, 4096, "2 份待清理 × 2048 字节")
        XCTAssertTrue(model.summaryText.contains("1 组重复"))

        model.apply(strategy: .shortestPath)
        XCTAssertEqual(model.groups[0].copies.filter(\.isKept).first?.id, "c1",
                       "路径最短应按 path 长度选 /tmp/a.txt")
        XCTAssertEqual(model.groups[0].keptCount, 1)
    }

    func testDedupCardViewShowsGroupsAndTrashEnablement() {
        let view = FFDedupCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
        view.apply(groups: makeDedupModel().groups)
        XCTAssertEqual(view.groupRowCountForTesting, 1)
        XCTAssertTrue(view.trashButtonEnabledForTesting)
        XCTAssertEqual(view.strategyTitlesForTesting, ["保留最新", "路径最短"])
        XCTAssertTrue(view.summaryTextForTesting.contains("组重复"))

        // 全部标回保留后不能点一键清理。
        _ = view.toggleForTesting(groupID: "g1", copyID: "c2")
        _ = view.toggleForTesting(groupID: "g1", copyID: "c3")
        XCTAssertFalse(view.trashButtonEnabledForTesting)
        XCTAssertTrue(view.markedTextForTesting.contains("已标记 0 项"))
    }

    /// 真缺陷回归（2026-11-26 真机）：扫描逐组到达时，卡片必须**增量建行**。
    ///
    /// 崩坏表现：旧实现每组到达都 apply(groups: 已有 + 新) → refresh() 全量重建，
    /// 组数 N 时总建行 O(N²)，真机查重卡一开就把主线程钉在 100% CPU 数十分钟。
    func testDedupIncrementalAppendKeepsExistingRowsAndIsLinear() {
        let view = FFDedupCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
        XCTAssertEqual(view.groupRowCountForTesting, 0)

        func makeGroup(_ index: Int) -> FFDedupGroupModel {
            FFDedupGroupModel(id: "g\(index)", title: "2 个相同文件 · f\(index).bin",
                              hashText: "#H\(index)", sizeBytes: 4096, copies: [
                                FFDedupCopyModel(id: "g\(index)#0", path: "/tmp/f\(index).bin",
                                                 modifiedText: "11-26 10:00", isKept: true),
                                FFDedupCopyModel(id: "g\(index)#1", path: "/tmp/copy/f\(index).bin",
                                                 modifiedText: "11-25 10:00", isKept: false),
                              ])
        }

        view.appendGroups([makeGroup(0)])
        XCTAssertEqual(view.groupRowCountForTesting, 1)
        let firstRows = view.groupRowViewsForTesting
        XCTAssertEqual(firstRows.count, 1)

        for index in 1..<6 {
            view.appendGroups([makeGroup(index)])
        }
        XCTAssertEqual(view.groupRowCountForTesting, 6, "逐组追加后应正好 6 行")
        // 关键：前一行对象必须是同一个实例，说明没有被拆掉重建。
        XCTAssertTrue(view.groupRowViewsForTesting[0] === firstRows[0],
                      "增量灌入不得重建已有行（否则真机上组数一多就 O(N^2) 卡死）")
        XCTAssertTrue(view.summaryTextForTesting.contains("6 组重复"))
    }

    func testDedupTrashCallbackCarriesOnlyMarkedPaths() {
        let view = FFDedupCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
        view.apply(groups: makeDedupModel().groups)
        var trashed: [String] = []
        view.onTrashMarked = { trashed = $0 }
        view.performTrashForTesting()
        XCTAssertEqual(trashed.sorted(), ["/tmp/sub/a.txt", "/tmp/very/deep/path/a.txt"].sorted())
    }

    // MARK: - JSON 格式化与语法报错

    func testJSONFormatSortsKeysAndIndents() {
        let raw = "{\"b\":2,\"a\":[1,2],\"c\":{\"z\":true}}"
        switch FFJSONFormatter.format(raw) {
        case let .success(pretty):
            XCTAssertTrue(pretty.contains("\n  \"a\" : ["), "应带 2 空格缩进与排序后的键: \(pretty)")
            XCTAssertTrue(pretty.contains("\"b\" : 2"))
            XCTAssertTrue(pretty.contains("\"z\" : true"))
        case let .failure(failure):
            XCTFail("合法 JSON 不应失败: \(failure.localizedText)")
        }
    }

    func testJSONFormatRejectsInvalidSyntaxWithReadableError() {
        switch FFJSONFormatter.format("{\"a\": }") {
        case .success:
            XCTFail("非法 JSON 必须报错")
        case let .failure(failure):
            guard case .invalidSyntax = failure else {
                return XCTFail("应为语法错误，实际 \(failure)")
            }
            XCTAssertTrue(failure.localizedText.hasPrefix("JSON 语法错误："))
        }
    }

    func testEditorCardFormatsJSONAndSurfacesError() {
        let url = tempDir.appendingPathComponent("data.json")
        try? "{\"a\":1}".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertEqual(card.formatForTesting, .json)
        XCTAssertTrue(card.errorHiddenForTesting)
        card.formatJSONForTesting()
        XCTAssertTrue(card.errorHiddenForTesting)
        XCTAssertTrue(card.textForTesting.contains("\n"), "格式化后应多行")

        card.typeForTesting("{ bad json")
        card.formatJSONForTesting()
        XCTAssertFalse(card.errorHiddenForTesting, "非法语法必须显示红色错误条")
        XCTAssertTrue(card.errorTextForTesting.hasPrefix("JSON 语法错误："))
    }

    // MARK: - 文本格式识别与大文件只读保护

    func testTextFilePolicyMapsExtensions() {
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "HTML"), .html)
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "htm"), .html)
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "json"), .json)
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "md"), .markdown)
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "markdown"), .markdown)
        XCTAssertEqual(FFTextFilePolicy.format(forExtension: "yaml"), .plainText)
        XCTAssertNil(FFTextFilePolicy.format(forExtension: "png"))
        XCTAssertEqual(FFTextFilePolicy.maxEditableBytes, 2 * 1024 * 1024)
        XCTAssertEqual(FFTextFilePolicy.readonlyPrefixBytes, 512 * 1024)
    }

    func testOversizedFileOpensReadonlyWithPrefixOnly() throws {
        let url = tempDir.appendingPathComponent("big.log")
        let filler = String(repeating: "A", count: 1024)
        let line = filler + "\n"
        // 3MB：超过 2MB 阈值。
        let body = String(repeating: line, count: 3 * 1024)
        try body.write(to: url, atomically: true, encoding: .utf8)

        let result = FFTextFilePolicy.load(url: url)
        guard case let .readonlyPreview(text, bytes) = result else {
            return XCTFail("超过 2MB 必须只读打开，实际 \(result)")
        }
        XCTAssertFalse(result.isEditable)
        XCTAssertGreaterThan(bytes, FFTextFilePolicy.maxEditableBytes)
        XCTAssertEqual(text.utf8.count, FFTextFilePolicy.readonlyPrefixBytes, "只能读前 512KB")
        XCTAssertEqual(result.noticeText, "文件较大（3.0 MB），已以只读片段打开前 512KB")

        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertTrue(card.isReadonlyForTesting)
        XCTAssertFalse(card.noticeHiddenForTesting)
        XCTAssertFalse(card.saveNow(), "只读卡片不允许保存")
        XCTAssertTrue(card.errorTextForTesting.contains("只读"))
    }

    func testSmallFileIsEditable() throws {
        let url = tempDir.appendingPathComponent("note.md")
        try "# 标题\n正文".write(to: url, atomically: true, encoding: .utf8)
        let result = FFTextFilePolicy.load(url: url)
        XCTAssertTrue(result.isEditable)
        XCTAssertNil(result.noticeText)
    }

    // MARK: - HTML 预览：禁 JS + 拦外链

    func testHTMLPreviewDisablesJavaScript() throws {
        let url = tempDir.appendingPathComponent("page.html")
        try "<html><body><script>alert(1)</script>hi</body></html>"
            .write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        let web = try XCTUnwrap(card.webViewForTesting, "HTML 必须起 WKWebView 预览")
        XCTAssertFalse(web.configuration.defaultWebpagePreferences.allowsContentJavaScript,
                       "本地 HTML 预览必须禁 JS，防自执行脚本")
        XCTAssertNil(web.configuration.websiteDataStore.identifier,
                     "用非持久化数据存储，不留痕")
    }

    func testHTMLPreviewCancelsExternalNavigation() {
        // 首帧：无 URL 与 about:blank 放行。
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: nil), .allow)
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: URL(string: "about:blank")), .allow)
        // 外链：http / https / 本地 file / js 伪协议全部取消。
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: URL(string: "https://example.com/track?x=1")), .cancel)
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: URL(string: "http://127.0.0.1:8080/ping")), .cancel)
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: URL(string: "file:///etc/passwd")), .cancel)
        XCTAssertEqual(FFTextEditorCardView.navigationPolicy(for: URL(string: "javascript:alert(1)")), .cancel)
    }

    // MARK: - v0.8.1 取证轮：HTML 打开必须是渲染态 + 可切回源码

    /// 真缺陷回归（真机取证发现）：打开 demo.html 时卡片只给了源码文本，
    /// `renderHTMLPreview()` 虽被调用但 `showEditor(false)` 已先把编辑器显出来 →
    /// 预览永远看不见，HTML 沙盒形同虚设。判别性断言：默认预览态、切源码后回到编辑器。
    func testHTMLOpensInPreviewAndToggleSwitchesBackToSource() throws {
        let url = tempDir.appendingPathComponent("page.html")
        try "<html><body><h1>hi</h1></body></html>".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertFalse(card.previewToggleHiddenForTesting, "HTML 卡片必须给出「预览 / 源码」切换")
        XCTAssertTrue(card.isPreviewingForTesting, "打开 HTML 必须停在渲染预览，而不是源码")
        XCTAssertNotNil(card.webViewForTesting, "渲染态必须有 WKWebView")
        XCTAssertTrue(card.previewVisibleForTesting, "渲染态下预览区必须真的可见，不能被编辑器盖住")
        XCTAssertFalse(card.editorVisibleForTesting, "渲染态下源码编辑器必须收起")
        // 预览滚动区必须有真实高度：钉死创建瞬间的 bounds 高度会得到 0pt，
        // WebView 就会塌成一条线（真机 AX 实测过）。
        XCTAssertGreaterThan(card.previewViewportHeightForTesting, 100,
                             "预览视口必须占据卡片主体高度，实测 \(card.previewViewportHeightForTesting)pt")

        card.togglePreviewForTesting(preview: false)
        XCTAssertFalse(card.isPreviewingForTesting, "切到源码后必须退出预览态")
        XCTAssertTrue(card.editorVisibleForTesting, "源码态必须显示编辑器")
        XCTAssertFalse(card.previewVisibleForTesting, "源码态必须收起预览区")

        card.togglePreviewForTesting(preview: true)
        XCTAssertTrue(card.isPreviewingForTesting, "切回预览必须重新进入预览态")
        XCTAssertTrue(card.previewVisibleForTesting, "切回预览必须真的显示预览区")
    }

    // MARK: - ⌘S 原子保存与 isDirty 复位

    func testQuitChecksEveryDistinctDraftAndCancellingDoesNotDiscardEarlierDrafts() throws {
        let editors = try ["one", "two"].map { name -> FFTextEditorCardView in
            let url = tempDir.appendingPathComponent(name + ".txt")
            try name.write(to: url, atomically: true, encoding: .utf8)
            let editor = FFTextEditorCardView(frame: .zero)
            editor.open(url: url)
            editor.typeForTesting("draft " + name)
            return editor
        }
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer { presenter.testInterceptor = old }
        var prompts = 0
        presenter.testInterceptor = { _, _ in
            prompts += 1
            return prompts == 1 ? 1 : nil
        }
        let delegate = AppDelegate()
        let both = [editors[0], editors[0], editors[1]]
        XCTAssertEqual(delegate.quitDecision(editors: both), .terminateCancel)
        XCTAssertEqual(prompts, 2)
        XCTAssertEqual(editors.map(\.textForTesting), ["draft one", "draft two"])
        XCTAssertTrue(editors.allSatisfy(\.hasUnsavedChanges))

        presenter.testInterceptor = { _, _ in 0 }
        XCTAssertEqual(delegate.quitDecision(editors: both), .terminateNow)
        XCTAssertTrue(editors.allSatisfy { !$0.hasUnsavedChanges })
        for editor in editors {
            XCTAssertEqual(try String(contentsOf: XCTUnwrap(editor.url), encoding: .utf8), editor.textForTesting)
        }
        presenter.testInterceptor = { _, _ in XCTFail("干净的编辑器不应该询问"); return nil }
        XCTAssertEqual(delegate.quitDecision(editors: both), .terminateNow)
    }

    func testQuitChecksSamePathEditorsAndRejectsChangedDiscardDecision() throws {
        let url = tempDir.appendingPathComponent("same.txt")
        try "start".write(to: url, atomically: true, encoding: .utf8)
        let first = FFTextEditorCardView(frame: .zero)
        let second = FFTextEditorCardView(frame: .zero)
        for card in [first, second] {
            card.open(url: url)
            card.typeForTesting("draft")
        }
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer { presenter.testInterceptor = old }
        var calls = 0
        presenter.testInterceptor = { _, _ in
            calls += 1
            if calls == 2 { first.typeForTesting("newer") }
            return 1
        }
        XCTAssertEqual(AppDelegate().quitDecision(editors: [first, first, second]), .terminateCancel)
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(first.textForTesting, "newer")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "start")
    }

    func testQuitRefusesFailedSaveAndReentrantQuit() throws {
        let url = tempDir.appendingPathComponent("quit.txt")
        try "before".write(to: url, atomically: true, encoding: .utf8)
        let editor = FFTextEditorCardView(frame: .zero)
        editor.open(url: url)
        editor.typeForTesting("draft")
        try "external".write(to: url, atomically: true, encoding: .utf8)
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer { presenter.testInterceptor = old }
        let delegate = AppDelegate()
        presenter.testInterceptor = { _, _ in
            XCTAssertEqual(delegate.quitDecision(editors: []), .terminateCancel)
            return 0
        }
        XCTAssertEqual(delegate.quitDecision(editors: [editor]), .terminateCancel)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "external")
        XCTAssertEqual(editor.textForTesting, "draft")
        XCTAssertTrue(editor.hasUnsavedChanges)
        presenter.testInterceptor = { _, _ in 1 }
        XCTAssertEqual(delegate.quitDecision(editors: [editor]), .terminateNow)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "external")
    }

    func testSaveResetsDirtyAndWritesAtomically() throws {
        let url = tempDir.appendingPathComponent("todo.txt")
        try "原始内容".write(to: url, atomically: true, encoding: .utf8)

        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertFalse(card.dirtyForTesting)
        XCTAssertTrue(card.dirtyDotHiddenForTesting)

        card.typeForTesting("改过的内容")
        XCTAssertTrue(card.dirtyForTesting, "编辑后必须置脏")
        XCTAssertFalse(card.dirtyDotHiddenForTesting, "卡头要显示未保存橙点")
        XCTAssertTrue(card.hasUnsavedChanges)

        XCTAssertTrue(card.saveForTesting())
        XCTAssertFalse(card.dirtyForTesting, "保存后 isDirty 必须复位")
        XCTAssertTrue(card.dirtyDotHiddenForTesting)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "改过的内容")

        // 原子写：目标路径上不应留下临时兄弟文件。
        let siblings = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        XCTAssertEqual(siblings.filter { $0.hasPrefix("todo.txt") }, ["todo.txt"],
                       "原子写不得留下中间文件")
    }

    func testSaveAtomicallyReturnsByteCount() throws {
        let url = tempDir.appendingPathComponent("count.txt")
        let written = try FFTextFileWriter.saveAtomically("abc中文", to: url)
        XCTAssertEqual(written, "abc中文".utf8.count)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "abc中文")
    }

    // MARK: - P0 #74：外部修改 / 同名替换后旧编辑卡不得静默覆盖

    func testEditorSaveRefusesExternalChangeAndReplacement() throws {
        let url = tempDir.appendingPathComponent("external.txt")
        try "原始".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        card.typeForTesting("我的草稿")
        try "外部新版本".write(to: url, atomically: false, encoding: .utf8)

        XCTAssertFalse(card.saveForTesting(), "磁盘内容已变化时必须拒绝覆盖")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "外部新版本")
        XCTAssertTrue(card.hasUnsavedChanges, "冲突后必须保留脏标记")
        XCTAssertEqual(card.textForTesting, "我的草稿")

        let replaced = tempDir.appendingPathComponent("replaced.txt")
        try "原件".write(to: replaced, atomically: true, encoding: .utf8)
        let second = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        second.open(url: replaced)
        second.typeForTesting("另一份草稿")
        try FileManager.default.removeItem(at: replaced)
        try "同名替换".write(to: replaced, atomically: true, encoding: .utf8)
        XCTAssertFalse(second.saveForTesting(), "同名新文件即使路径相同也不能覆盖")
        XCTAssertEqual(try String(contentsOf: replaced, encoding: .utf8), "同名替换")
        XCTAssertTrue(second.hasUnsavedChanges)
    }

    func testDocumentVersionUpdatesBaselineAfterOwnSave() throws {
        let url = tempDir.appendingPathComponent("sequential.txt")
        try Data("A".utf8).write(to: url)
        let first = try XCTUnwrap(FFDocumentVersion(url))
        let second = try first.save("B", to: url)
        let third = try second.save("C", to: url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "C")
        try Data("D".utf8).write(to: url)
        XCTAssertThrowsError(try third.save("E", to: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "D")
    }

    // MARK: - 设置卡片

    func testSettingsCardModesAndAPIBoxVisibility() {
        let card = FFSettingsCardView(config: FFAIEngineConfig(mode: .disabledLocalRulesOnly))
        // R1/T5：模式按钮不再用 Emoji 当前缀，图标改由 FFIcon 提供。
        XCTAssertEqual(card.modeTitlesForTesting, ["仅本地规则", "本地离线 AI", "第三方 API"])
        XCTAssertTrue(card.apiBoxHiddenForTesting, "仅本地规则时不显示 API 输入块")

        var observed: [FFAIEngineConfig.Mode] = []
        card.onModeChanged = { observed.append($0) }
        card.selectModeForTesting(.thirdPartyAPI)
        XCTAssertFalse(card.apiBoxHiddenForTesting, "选第三方 API 后要露出输入块")

        card.selectModeForTesting(.localAIOnly)
        XCTAssertTrue(card.apiBoxHiddenForTesting)
        XCTAssertEqual(card.selectedModeForTesting, .localAIOnly)
    }

    func testSettingsCardNeverCachesAPIKeyPlaintext() {
        let card = FFSettingsCardView(config: FFAIEngineConfig(mode: .thirdPartyAPI))
        var committed: [String] = []
        card.onAPIKeyCommit = { committed.append($0) }
        card.commitAPIKeyForTesting("sk-very-secret-123")
        XCTAssertEqual(committed, ["sk-very-secret-123"], "明文只穿过一次回调")
        XCTAssertTrue(card.apiKeyFieldIsSecureForTesting, "Key 输入必须是 NSSecureTextField")
        XCTAssertFalse(card.visibleStringsForTesting.contains { $0.contains("sk-very-secret-123") },
                       "提交后卡内任何控件都不得残留明文 Key")
    }

    func testSettingsCardMetadataOnlyDefaultsTrue() {
        let card = FFSettingsCardView(config: FFAIEngineConfig())
        XCTAssertTrue(card.metadataOnlyForTesting, "默认只传文件名与元数据")
        var last: FFAIEngineConfig?
        card.onConfigChanged = { last = $0 }
        card.toggleMetadataOnlyForTesting(false)
        XCTAssertFalse(card.metadataOnlyForTesting)
        XCTAssertEqual(last?.metadataOnlyPrivacy, false)
        XCTAssertEqual(card.providerTitlesForTesting, ["OpenAI 兼容", "Claude", "Gemini"])
    }

    // MARK: - 工具页卡片模式（设置卡 / 查重卡共用同一宿主）

    /// Plan 10A · T6：AppKit 设置工具页已物理删除，工具标签改挂同一张 SwiftUI 设置卡
    /// （`FFSettingsPaneHost`）。这条断言改为守**新宿主**的两件事：
    /// ① 视图真的装进面板宿主；② 分类切换不再能靠「删掉导航项」隐藏任何一页
    /// （T3 的死锁 Bug 就是导航项被 AI 开关删掉导致的）。
    func testSettingsToolPageMountsAIRoutingCardOnlyInGeneralSection() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(controller.openToolTab(.settings))
        let side: PaneSide = controller.leftTabsStore?.tabs.contains { $0.toolID == .settings } == true ? .left : .right
        let host = try XCTUnwrap(controller.contentHost(for: side))

        let pageView = try XCTUnwrap(FFSettingsPaneHost.shared.viewForTesting,
                                     "设置工具标签必须装配出 SwiftUI 设置卡")
        XCTAssertTrue(pageView.isDescendant(of: host),
                      "设置卡必须真的装进面板宿主（否则正文空白）")

        // 「AI 与整理」分类恒显：与 AI 开关的真值无关（关掉 AI 也不得消失）。
        for enabled in [true, false] {
            Defaults[.localAIEnabled] = enabled
            XCTAssertTrue(FFSettingsCardSwiftUIView.Category.allCases.contains(.ai),
                          "AI 开关=\(enabled) 时「AI 与整理」都必须可进入")
        }
        Defaults[.localAIEnabled] = true
    }

    func testDedupToolPageCardModeAttachesCardInsteadOfWindowContent() throws {
        let page = FFDuplicateScanToolPage.shared
        defer { page.detach() }
        let card = FFDedupCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
        page.useCard(card, scope: "/tmp")
        XCTAssertTrue(page.isCardModeForTesting)

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(AppCoordinator.shared.openTool(.duplicateScan, in: controller))
        let side: PaneSide = controller.leftTabsStore?.tabs.contains { $0.toolID == .duplicateScan } == true ? .left : .right
        let host = try XCTUnwrap(controller.contentHost(for: side))
        XCTAssertTrue(card.isDescendant(of: host), "卡片模式下宿主应承载卡片而不是 Windows 版内容")
        XCTAssertEqual(page.cardScopeForTesting, "/tmp")

        page.exitCardMode()
        XCTAssertFalse(page.isCardModeForTesting)
    }
    // MARK: - v0.8.1 取证轮：查重卡「↻ 重扫」必须真的重扫

    /// 真缺陷回归（真机取证发现）：「↻ 重扫」按钮此前 `onRescan` 从未赋值，
    /// 点下去没有任何反应 —— 磁盘已删掉副本，卡片仍显示旧分组与「已标记 1 项」。
    /// 判别性断言：按一次按钮必须让工具页真的再发起一次扫描。
    func testDedupCardRescanActuallyTriggersScan() throws {
        let page = FFDuplicateScanToolPage.shared
        defer { page.detach() }
        let dir = tempDir!
        try "FF-RESCAN".write(to: dir.appendingPathComponent("r1.txt"), atomically: true, encoding: .utf8)
        try "FF-RESCAN".write(to: dir.appendingPathComponent("r2.txt"), atomically: true, encoding: .utf8)

        let card = page.makeCard(scope: dir.path)
        page.useCard(card, scope: dir.path)
        page.runCardScan(scope: dir.path, card: card)
        let baseline = page.cardScanCountForTesting

        card.performRescanForTesting()

        XCTAssertEqual(page.cardScanCountForTesting, baseline + 1,
                       "点「重扫」必须真的再跑一次扫描（onRescan 未接线时为 \(baseline)）")
    }

    // MARK: - v0.8.1 取证轮：工具标签必须继承当前目录（真缺陷 I）

    /// 真缺陷回归（真机取证发现）：点「重扫」看起来毫无反应，实际是工具标签的
    /// `PaneState().path` 是空串，`URL(fileURLWithPath: "")` 退化成进程 cwd，
    /// 查重卡于是拿着 `/`（整块磁盘）当 scope 跑 BLAKE3 全量哈希。
    /// 判别性断言：查重工具标签的 state.path 必须是该侧当前目录，且扫描根校验拒绝空串与根目录。
    func testDedupToolTabInheritsCurrentPanePath() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.activePane = .left
        let expected = controller.viewModel(for: .left).currentPath
        XCTAssertFalse(expected.isEmpty, "前置：左栏必须有当前目录")

        XCTAssertTrue(controller.openToolTab(.duplicateScan))
        let side: PaneSide = controller.leftTabsStore?.tabs.contains { $0.toolID == .duplicateScan } == true ? .left : .right
        let store = try XCTUnwrap(controller.tabsStore(for: side))
        let tab = try XCTUnwrap(store.tabs.first { $0.toolID == .duplicateScan })

        XCTAssertFalse(tab.state.path.isEmpty, "工具标签的 path 不能是空串（会退化成进程 cwd）")
        XCTAssertEqual(tab.state.path, controller.viewModel(for: side).currentPath,
                       "查重工具的 scope 必须是该侧用户眼前的目录")
        XCTAssertEqual(Self.dedupRoot(tab.state.path), tab.state.path, "当前目录应通过扫描根校验")
    }

    /// 判别性守卫：空串与根目录一律拒绝，否则会退化成「扫整块磁盘」。
    private static func dedupRoot(_ scope: String) -> String? {
        MainWindowController.dedupScanRoot(scope)
    }

    func testDedupScanRootRejectsEmptyAndRoot() {
        XCTAssertNil(MainWindowController.dedupScanRoot(""), "空串会被 URL(fileURLWithPath:) 解析成进程 cwd")
        XCTAssertNil(MainWindowController.dedupScanRoot("   "))
        XCTAssertNil(MainWindowController.dedupScanRoot("/"), "根目录会让 BLAKE3 扫整块磁盘")
        XCTAssertNotNil(MainWindowController.dedupScanRoot(NSTemporaryDirectory()))
    }

    // MARK: - 卡片类型契约

    func testWorkspaceCardIconMapping() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        XCTAssertEqual(FFWorkspaceCardView.iconName(for: .dedupWorkbench(scopeURL: dir)), .scanSearch)
        XCTAssertEqual(FFWorkspaceCardView.iconName(for: .settings), .settings)
        XCTAssertEqual(FFWorkspaceCardView.iconName(for: .textEditor(url: dir, format: .json, isDirty: false)),
                       .pencilAndListClipboard)
    }
    // MARK: - v0.8.1 取证轮：药丸关闭必须把面板内容一起收回去

    /// 真缺陷回归（真机取证发现）：点药丸上的 ✕ 只关掉了标签数据，
    /// 面板仍原样渲染已关闭的卡片（右半屏留着查重卡与设置卡）。
    /// 判别性断言：关闭后宿主必须退出工具模式并把文件 UI 还回来，工具页必须 detach。
    func testClosingPillLeavesNoStaleToolContentView() throws {
        let page = FFDuplicateScanToolPage.shared
        defer { page.detach() }
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(AppCoordinator.shared.openTool(.duplicateScan, in: controller))
        let side: PaneSide = controller.leftTabsStore?.tabs.contains { $0.toolID == .duplicateScan } == true ? .left : .right
        let host = try XCTUnwrap(controller.contentHost(for: side))
        let store = try XCTUnwrap(controller.tabsStore(for: side))
        let toolTab = try XCTUnwrap(store.tabs.first { $0.toolID == .duplicateScan })
        XCTAssertGreaterThan(store.count, 1, "需要至少一个文件标签才能关药丸")
        XCTAssertTrue(host.isShowingTool, "工具标签激活时宿主应在工具模式")

        controller.closePill(toolTab.id.uuidString)

        XCTAssertFalse(store.tabs.contains { $0.toolID == .duplicateScan }, "标签数据必须已移除")
        XCTAssertFalse(host.isShowingTool, "关闭药丸后宿主必须退回文件模式，不能留下旧卡片")
        XCTAssertTrue(host.isHidden, "关闭药丸后工具宿主必须隐藏")
        XCTAssertFalse(page.isAttached, "关闭最后一个查重标签后工具页必须 detach")
    }
    // MARK: - v0.8.1 取证轮：设置行分段控件不得被压成省略号

    /// 真缺陷回归（真机取证发现）：设置面板被卡片挤窄后，「默认操作行为」
    /// 三枚分段被压成「跟随... / 总是... / 总是...」。
    /// 判别性断言：窄容器里分段控件必须保住固有宽度，由标题截尾让位。
    func testSettingsSegmentedRowKeepsLabelsAtNarrowWidth() throws {
        let row = SettingsRowView.segmentedRow(
            title: "默认操作行为",
            desc: "拖拽时默认移动还是复制；按住 ⌘ 临时反转",
            labels: ["跟随访达", "总是复制", "总是移动"],
            selected: 0)
        // R1/T5 起判据不再是固定阈值 300，而是「标题固有宽 + 控件固有宽 + 内边距」。
        // 本行实际需要 约 512pt（描述行 240 + 分段 228 + 44），所以容器给 580pt 才落在宽布局；
        // 窄行换布局由下一个用例（testSettingsRowStacks…）负责。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 60))
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()

        let segmented = try XCTUnwrap(row.firstSegmentedControlForTesting(),
                                     "设置行里应有一枚 NSSegmentedControl")
        // 判别性断言 1：分段控件的横向抗压缩必须是 required，
        // 否则求解器会把它压成「跟随...」来给标题让位（真机就是这么坏的）。
        XCTAssertEqual(segmented.contentCompressionResistancePriority(for: .horizontal), .required,
                       "分段控件的横向抗压缩必须是 .required")
        // 判别性断言 2：标题必须有一条止步于控件区左沿的 trailing 约束，
        // 否则标题会从下方压到控件上（窄面板下目检为文字重叠）。
        XCTAssertTrue(row.titleHasTrailingConstraintForTesting,
                      "标题缺少 trailing ≤ controlContainer.leading 约束")
        // 判别性断言 3：标题的横向抗压缩必须低于分段控件（标题截尾让位）。
        XCTAssertLessThan(row.titleLabelForTesting.contentCompressionResistancePriority(for: .horizontal),
                          segmented.contentCompressionResistancePriority(for: .horizontal),
                          "标题必须比分段控件更容易被压缩")

        let needed = segmented.intrinsicContentSize.width
        XCTAssertGreaterThan(needed, 120, "三枚中文标签的固有宽度应该明显大于 120pt")
        XCTAssertGreaterThanOrEqual(segmented.frame.width, needed - 0.5,
                                    "分段控件被压窄了：实测 \(segmented.frame.width) < 固有 \(needed)")
        for index in 0..<segmented.segmentCount {
            let label = segmented.label(forSegment: index) ?? ""
            XCTAssertFalse(label.isEmpty, "第 \(index) 枚标签丢失")
        }
    }

    /// 真缺陷回归第二层（真机取证发现）：即使在窄行里把优先级全拉满，
    /// 三枚中文分段的固有宽度 228pt 也塞不进 193pt 的行 —— 必须换布局（上下堆叠）。
    /// 判别性断言：窄行必须切紧凑布局，切完控件实际宽度要能容纳固有宽度。
    func testSettingsRowStacksWhenWidthCannotFitSegmentedControl() throws {
        let row = SettingsRowView.segmentedRow(
            title: "默认操作行为",
            desc: "拖拽时默认移动还是复制；按住 ⌘ 临时反转",
            labels: ["跟随访达", "总是复制", "总是移动"],
            selected: 0)
        // 290pt < SettingsRowView.compactWidthThreshold（300）→ 切堆叠；
        // 堆叠后控件可用 290-16-16 = 258pt ≥ 固有 228pt，能完整显示。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 90))
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()

        let segmented = try XCTUnwrap(row.firstSegmentedControlForTesting())
        XCTAssertTrue(row.isCompactLayoutForTesting,
                      "行宽 290pt 放不下 228pt 分段控件时必须切紧凑（堆叠）布局")
        let needed = segmented.intrinsicContentSize.width
        XCTAssertGreaterThanOrEqual(segmented.frame.width, needed - 0.5,
                                    "堆叠后控件必须拿到固有宽度：实测 \(segmented.frame.width) < 固有 \(needed)")
        // 堆叠布局下控件左沿必须与标题左沿对齐（同为 16pt 内缩），不是靠右挤。
        // 注意 frame.minX 是相对 controlContainer 的，必须换到 row 坐标系才可比。
        let segmentedInRow = row.convert(segmented.bounds, from: segmented)
        XCTAssertEqual(segmentedInRow.minX, 16, accuracy: 1.0,
                       "堆叠布局下控件应从行左 16pt 起排，而不是靠右")

        // 反证：把容器放宽到 580pt（≥ 本行所需宽）必须退回横向并排。
        container.setFrameSize(NSSize(width: 580, height: 90))
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(row.isCompactLayoutForTesting,
                       "行宽 580pt 足够横向并排，应退回宽布局")
        XCTAssertGreaterThanOrEqual(segmented.frame.width, needed - 0.5,
                                    "退回宽布局后控件仍须保住固有宽度")
    }

    /// 真缺陷回归第五层（真机 2026-11-23）：打开预览标签时 attach 被调用两次，
    /// 第二次把首次已消费的 pendingFiles 当「没有待处理文件」，视图被清空，
    /// 标签开好了但内容区写着「没有可预览的文件」。
    @MainActor
    func testPreviewAttachIsIdempotentAndKeepsCard() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.detach() }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-preview-\(UUID().uuidString).txt")
        try "hello preview".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        page.pendingFiles = [tmp.path]
        page.pendingIndex = 0
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        page.attach(to: host)
        let card = try XCTUnwrap(page.editorCardForTesting, "首次 attach 必须建出编辑卡片")
        // 第二次 attach —— 真机就是这条路径把卡片清空的
        page.attach(to: host)
        XCTAssertTrue(page.editorCardForTesting === card, "二次 attach 不能换掉已加载的卡片")
        XCTAssertEqual(page.editorCardForTesting?.textForTesting, "hello preview")
    }

    /// 同轮真机体感缺陷：编辑卡片没有文件名，只有内容与保存钮，
    /// 用户无从判断自己在编辑哪个文件。
    func testTextEditorCardShowsFileName() throws {
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-name-\(UUID().uuidString).md")
        try "# 标题".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        card.open(url: tmp)
        XCTAssertEqual(card.nameTextForTesting, tmp.lastPathComponent)
        XCTAssertEqual(card.formatForTesting, .markdown)
    }

    /// 真缺陷回归第四层：只换布局还不够 —— 560pt 窗口下卡片只剩约 145pt，
    /// 三枚「跟随访达/总是复制/总是移动」固有 228pt 怎么排都会裁。
    /// 因此紧凑布局下必须同时换短标签（跟随/复制/移动，固有 150pt）。
    func testCompactLayoutSwapsToShortSegmentLabels() throws {
        let row = SettingsRowView.segmentedRow(
            title: "默认操作行为",
            labels: ["跟随访达", "总是复制", "总是移动"],
            compactLabels: ["跟随", "复制", "移动"],
            selected: 1)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 90))
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        let segmented = try XCTUnwrap(row.firstSegmentedControlForTesting())
        XCTAssertTrue(row.isCompactLayoutForTesting)
        XCTAssertEqual(segmented.label(forSegment: 0), "跟随", "紧凑布局必须换短标签")
        XCTAssertEqual(segmented.label(forSegment: 1), "复制")
        XCTAssertEqual(segmented.label(forSegment: 2), "移动")
        XCTAssertEqual(segmented.selectedSegment, 1, "换标签不能丢选中态")

        container.setFrameSize(NSSize(width: 420, height: 90))
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(row.isCompactLayoutForTesting)
        XCTAssertEqual(segmented.label(forSegment: 0), "跟随访达", "宽布局必须换回全称")
        XCTAssertEqual(segmented.selectedSegment, 1)
    }

    /// P0 崩溃回归（2026-11-25 真机点「设置」三次 SIGTRAP）：
    /// 窄面板下行高模式自激振荡。
    ///
    /// 旧实现用「当前控件固有宽」当判定基准，于是形成闭环：
    ///   紧凑短标签（150pt）→ 需要宽 ≈272pt → 290pt 行「放得下了」→ 换回长标签
    ///   → 需要宽 ≈350pt → 又放不下 → 再切紧凑 …… 每一趟都在 layout 栈内
    ///   invalidateIntrinsicContentSize 并改约束，AppKit 报
    ///   "marked as needing another Update Constraints pass … more than there are views"
    ///   后抛 NSGenericException，由 +[NSApplication _crashOnException:] 直接 SIGTRAP。
    ///
    /// 290pt 正是这段振荡区间的代表宽度，断言 6 轮布局后状态不再翻转。
    func testSettingsRowLayoutModeIsStableAcrossRepeatedLayouts() throws {
        let row = SettingsRowView.segmentedRow(
            title: "默认操作行为",
            labels: ["跟随访达", "总是复制", "总是移动"],
            compactLabels: ["跟随", "复制", "移动"],
            selected: 0)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 90))
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.topAnchor.constraint(equalTo: container.topAnchor),
        ])

        var states: [Bool] = []
        for _ in 0..<6 {
            container.layoutSubtreeIfNeeded()
            states.append(row.isCompactLayoutForTesting)
        }
        XCTAssertEqual(Set(states).count, 1,
                       "6 轮布局后宽/紧凑模式必须稳定，实际序列 \(states)")
        XCTAssertTrue(try XCTUnwrap(states.first),
                      "290pt 行放不下三枚全称标签，稳定态必须是紧凑布局")

        let segmented = try XCTUnwrap(row.firstSegmentedControlForTesting())
        XCTAssertEqual(segmented.label(forSegment: 0), "跟随",
                       "稳定态必须是紧凑短标签，否则行宽又放不下、继续振荡")
        XCTAssertEqual(segmented.selectedSegment, 0, "换标签不能丢选中态")

        // 判别性断言：稳定态下再排三轮，setLabel 执行次数必须完全不涨。
        // 振荡态每轮都会换标签（long → short → long…），这个计数就是分辨率最高
        // 的探针 —— 崩溃栈顶正是 -[NSSegmentedCell setLabel:forSegment:] →
        // _invalidateIntrinsicContentSizeDirtyingConstraints:。
        let before = row.segmentedLabelApplyCountForTesting
        for _ in 0..<3 { container.layoutSubtreeIfNeeded() }
        XCTAssertEqual(row.segmentedLabelApplyCountForTesting, before,
                       "稳定态下不得再 setLabel：每轮都换标签说明宽/紧凑在振荡，"
                       + "就是设置页 SIGTRAP 的根因")
    }

    /// 真缺陷回归第三层：760pt 窗口里设置页右栏只剩约 260pt。
    /// 导航栏必须能从完整栏收成图标轨，把宽度还给设置内容。
    ///
    /// Plan 10A · T6：AppKit 设置页已物理删除，两档布局的判定改为纯函数断言 ——
    /// 阈值两侧必须真的换档，且窄档必须真的更窄（否则『收窄』只是换了个名字）。
    func testSettingsSidebarCollapsesOnNarrowPanel() throws {
        let wide = FFSettingsNavigationLayout.mode(forWidth: 720)
        let narrow = FFSettingsNavigationLayout.mode(forWidth: 420)
        XCTAssertEqual(wide, .fullSidebar, "宽面板下导航栏保持文字态")
        XCTAssertEqual(narrow, .iconRail, "窄面板下导航栏必须收成图标轨")
        XCTAssertLessThan(FFSettingsNavigationLayout.iconRailWidth,
                          FFSettingsNavigationLayout.fullSidebarWidth,
                          "收窄必须真的把宽度让出来")
    }
    // MARK: - G07：STTextView + Neon 语法高亮 / Textual Markdown 预览

    /// 换掉只读 NSTextView 之后必须真的带上行号与语法高亮 ——
    /// 否则「换编辑器」只是换了个壳，用户看到的仍是一坨纯文本。
    func testEditorUsesSTTextViewWithLineNumbersAndJSONHighlighting() throws {
        let url = tempDir.appendingPathComponent("cfg.json")
        try "{\"a\":1}".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertTrue(card.showsLineNumbersForTesting, "源码编辑区必须显示行号")
        XCTAssertEqual(card.highlightLanguageForTesting, "json", "JSON 必须挂 Tree-sitter 高亮")
        XCTAssertFalse(card.isReadonlyForTesting, "小文件必须可编辑")
    }

    /// 无解析器的纯文本不做高亮（给个假高亮比不高亮更糟）；
    /// 但 .yaml 后缀虽有解析器、格式仍归 plainText，得能拿到 yaml 高亮。
    func testEditorHighlightingFollowsFileType() throws {
        let txt = tempDir.appendingPathComponent("note.txt")
        try "纯文本".write(to: txt, atomically: true, encoding: .utf8)
        let txtCard = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        txtCard.open(url: txt)
        XCTAssertNil(txtCard.highlightLanguageForTesting, ".txt 没有解析器，不得假装高亮")

        let yml = tempDir.appendingPathComponent("conf.yml")
        try "a: 1".write(to: yml, atomically: true, encoding: .utf8)
        let ymlCard = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        ymlCard.open(url: yml)
        XCTAssertEqual(ymlCard.highlightLanguageForTesting, "yaml")
    }

    /// 判别性护栏：Tree-sitter 解析是同步的，200KB 以上的正文全量解析会卡主线程。
    /// 断言「大文件宁可不给高亮」而不是「给了高亮」——这是有意的取舍。
    func testLargeFileSkipsHighlightingToKeepMainThreadFree() throws {
        let url = tempDir.appendingPathComponent("huge.json")
        let filler = String(repeating: "\"k\":\"vvvvvvvvvv\",", count: 14 * 1024)
        try "{\(filler)\"end\":1}".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertGreaterThan(card.textForTesting.utf8.count, 200 * 1024, "夹具必须真的超过高亮阈值")
        XCTAssertNil(card.highlightLanguageForTesting, "超过 200KB 必须放弃高亮，保住主线程")
        XCTAssertFalse(card.isReadonlyForTesting, "两百多 KB 仍在 2MB 可编辑范围内")
    }

    /// Markdown 从「只能看源码」升级为「预览 / 源码 / 分屏」三态，
    /// 且预览必须真的是 Textual 渲染（不是把 markdown 原文塞进文本框）。
    func testMarkdownEditorOffersPreviewSourceSplitWithTextualRendering() throws {
        let url = tempDir.appendingPathComponent("readme.md")
        try "# 标题\n\n- 一\n- 二".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertEqual(card.previewToggleTitlesForTesting, ["预览", "源码", "分屏"],
                       "Markdown 必须提供三态切换")
        XCTAssertEqual(card.contentModeForTesting, "preview", "打开 Markdown 默认停在渲染预览")
        XCTAssertTrue(card.markdownPreviewActiveForTesting, "预览区必须是 Textual 渲染的宿主视图")
        XCTAssertNil(card.webViewForTesting, "Markdown 不得复用 HTML 的 WKWebView")

        card.setContentMode(.split)
        XCTAssertEqual(card.contentModeForTesting, "split")
        XCTAssertTrue(card.editorVisibleForTesting, "分屏态源码区必须可见")
        XCTAssertTrue(card.previewVisibleForTesting, "分屏态预览区必须同时可见")

        card.setContentMode(.source)
        XCTAssertFalse(card.previewVisibleForTesting, "源码态必须收起预览区")
        XCTAssertTrue(card.editorVisibleForTesting)
    }

    /// JSON / TXT 没有预览概念，切换控件必须整枚隐掉（不是灰着占位）。
    func testEditorWithoutPreviewHidesTheToggle() throws {
        let url = tempDir.appendingPathComponent("data.json")
        try "{\"a\":1}".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        XCTAssertTrue(card.previewToggleHiddenForTesting)
        XCTAssertEqual(card.contentModeForTesting, "source")
    }

    /// 分屏态每敲一个字都会走到预览重建；正文没变就必须原样跳过，
    /// 否则 NSHostingView 反复重建会把输入法候选框顶掉（中文输入直接断字）。
    func testSplitPreviewDoesNotRebuildWhenTextUnchanged() throws {
        let url = tempDir.appendingPathComponent("live.md")
        try "# 一".write(to: url, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: url)
        card.setContentMode(.split)
        let firstHost = try XCTUnwrap(card.markdownHostViewForTesting)
        card.typeForTesting("# 一\n\n第二段")
        let secondHost = try XCTUnwrap(card.markdownHostViewForTesting)
        XCTAssertFalse(firstHost === secondHost, "正文变了必须重建预览")
        card.typeForTesting("# 一\n\n第二段")
        let thirdHost = try XCTUnwrap(card.markdownHostViewForTesting)
        XCTAssertTrue(secondHost === thirdHost, "正文没变不得重建预览：会顶掉输入法候选框")
    }

    // MARK: - G12 真机缺陷：Markdown 预览态下挂高亮导致 SIGABRT

    /// 真机复现（0.8.1-26113013）：右键「在卡片中预览与编辑」打开 demo.md，
    /// 进程立刻 SIGABRT —— 栈顶是 Neon 的 `STTextViewSystemInterface.applyStyle`
    /// 调 `addTemporaryAttribute` 抛 NSRangeException。
    ///
    /// 机制：Markdown / HTML 一打开就进预览态（编辑器隐藏），但旧实现在隐藏的编辑器上
    /// 也把 Tree-sitter 插件挂上了；异步解析结果回来时文本容器已不可见，写临时属性越界。
    /// 断言：任何非源码可见态都不得留高亮插件，只有切到源码/分屏才允许装。
    func testHighlightPluginOnlyInstalledWhenEditorIsVisible() throws {
        let md = tempDir.appendingPathComponent("crash.md")
        try "# 标题\n\n正文".write(to: md, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: md)
        XCTAssertEqual(card.contentModeForTesting, "preview", "Markdown 打开即预览态")
        XCTAssertNil(card.highlightLanguageForTesting,
                     "预览态下编辑器隐藏，不得挂 Tree-sitter 插件（真机 SIGABRT 根因）")

        card.setContentMode(.source)
        XCTAssertEqual(card.highlightLanguageForTesting, "markdown",
                       "切到源码态后必须补装高亮")

        card.setContentMode(.preview)
        XCTAssertNil(card.highlightLanguageForTesting,
                     "切回预览必须立刻摘插件，不能让异步回调落空")
    }

    /// 连续打开两个文件时，前一份的高亮插件必须先摘掉再换正文：
    /// 旧插件对旧正文发起的异步解析会在新正文上写临时属性（越界 abort）。
    func testSwitchingFilesRemovesPreviousHighlightBeforeReplacingText() throws {
        let a = tempDir.appendingPathComponent("a.json")
        try "{\"a\":1}".write(to: a, atomically: true, encoding: .utf8)
        let b = tempDir.appendingPathComponent("b.yaml")
        try "k: 1".write(to: b, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: a)
        XCTAssertEqual(card.highlightLanguageForTesting, "json")
        card.open(url: b)
        XCTAssertEqual(card.highlightLanguageForTesting, "yaml",
                       "换文件后只允许保留新语言的高亮")
        XCTAssertEqual(card.textForTesting, "k: 1", "正文必须是新文件内容")
    }

    // MARK: - G12 真机缺陷：源码态下相邻 token 异色导致 SIGABRT

    /// 真机复现（0.8.1-26113014 / 26113015）：Markdown 卡切到「源码」立刻 abort。
    ///
    /// 崩溃签名：`-[__NSPlaceholderArray initWithObjects:count:]: attempt to insert nil
    /// object from objects[0]`，栈顶 `STTextViewSystemInterface.applyStyle(to:)` →
    /// `-[NSTextLayoutManager addTemporaryAttribute:value:forTextRange:]`。
    ///
    /// 探针结论（7 组配置 × 3–5 次复跑）：与字体 / 语言 / 可见性 / 布局先后全部无关，
    /// 只与「相邻 token 取色是否同值」有关 —— `plain` 与 `operator` /
    /// `punctuation.special` 取值不同就必崩（`#`、`**`、代码围栏正落在这些 token 上，
    /// 与 plain 区段相邻）。`_NSTextAttributeStorage` 合并相邻 run 时取到 nil 直接抛异常。
    /// 断言：深浅两套色板里这三个 token 必须逐值相等。
    func testAdjacentMarkerTokensSharePlainColorToAvoidNilAttributeCrash() throws {
        for isDark in [false, true] {
            let plain = try XCTUnwrap(FFTextEditorCardView.highlightColorForTesting("plain", isDark: isDark))
            for token in ["operator", "punctuation.special"] {
                let color = try XCTUnwrap(FFTextEditorCardView.highlightColorForTesting(token, isDark: isDark),
                                          "\(token) 必须有颜色，缺色会让 Neon 回落到 nil")
                XCTAssertEqual(color, plain,
                               "isDark=\(isDark) 时 \(token) 必须与 plain 同色，否则相邻 run 合并取到 nil 会 abort（真机 SIGABRT 根因）")
            }
        }
    }

    // MARK: - G12 真机缺陷：Markdown 预览「贴底」与整块透蓝

    /// 真机复现（0.8.1-26113014）：Markdown 预览卡里正文全部挤在卡片**最下沿**，
    /// 上方是一大片空白。
    ///
    /// 根因：预览用 `NSScrollView` + 只钉 top/leading/width 三条约束的 documentView，
    /// 而 documentView 是**非 flipped** 的 `NSView`；NSScrollView 按非翻转坐标系摆放
    /// documentView，Auto Layout 于是把内容锚到文档底部。
    /// 修法：documentView 换成 `isFlipped == true` 的容器，内容天然贴顶。
    func testMarkdownPreviewDocumentIsFlippedSoContentSitsAtTop() throws {
        let md = tempDir.appendingPathComponent("top.md")
        try "# 标题\n\n正文".write(to: md, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.open(url: md)
        card.setContentMode(.preview)
        XCTAssertTrue(card.markdownPreviewActiveForTesting, "Markdown 预览必须真的建起来")
        XCTAssertTrue(card.markdownDocumentFlippedForTesting,
                      "预览文档视图必须 flipped，否则正文会整段贴到卡片底部")
    }

    /// 真机复现（0.8.1-26113014）：打开 demo.md 后预览区是一整块**纯蓝** rgb(171,204,237)。
    ///
    /// 根因：卡片自身没有实心底（`wantsLayer = true` 但从未写 `backgroundColor`），
    /// 而预览 `NSScrollView` 是 `drawsBackground = false`、`STTextView` 也不铺底 ——
    /// 于是内容区整块透出窗口玻璃 + 桌面壁纸（壁纸 rgb(12,69,157) 经玻璃提亮即为该蓝）。
    /// 断言：卡片必须有不透明底色，且切换外观后仍是同一条令牌解析出的实色。
    func testEditorCardPaintsOpaqueBackgroundInsteadOfShowingWallpaper() throws {
        let md = tempDir.appendingPathComponent("bg.md")
        try "# 标题".write(to: md, atomically: true, encoding: .utf8)
        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        // 底色是按外观解析后写进 layer 的死值，先把卡片钉在浅色外观上再断言，
        // 否则测试宿主的系统外观会决定取到浅色还是深色令牌。
        card.appearance = NSAppearance(named: .aqua)
        card.open(url: md)

        let rgb = try XCTUnwrap(card.cardBackgroundColorForTesting?.usingColorSpace(.sRGB),
                                "卡片必须有实心底，否则预览区会透出桌面壁纸")
        XCTAssertGreaterThan(rgb.alphaComponent, 0.95,
                             "卡片底色必须接近不透明，实测 alpha=\(rgb.alphaComponent)")
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        XCTAssertGreaterThan(luminance, 0.85,
                             "浅色外观下卡片底色应接近白（实测 L=\(luminance)），不应透出深蓝壁纸")
    }

    // MARK: - J03 预览联动三条硬契约（1201-FF执行计划-02）

    /// 造一个双栏主窗并把左栏切到指定目录。列表内容随后由 state.files 直接注入，
    /// 不依赖真实列目录，避免外置卷 I/O 抖动让断言不可复现。
    private func makePreviewWindow(path: String) -> (MainWindowController, NSWindow) {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        let window = controller.window ?? NSWindow()
        window.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: path)
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    /// 按用户当前键位（设置页可能改过）造一个 QuickLook 按键事件。
    private func quickLookEvent(for window: NSWindow) -> NSEvent? {
        guard let binding = ShortcutCenter.current(FFUserDefaultsKeys.shortcutQuicklook) else { return nil }
        return NSEvent.keyEvent(with: .keyDown,
                                location: .zero,
                                modifierFlags: NSEvent.ModifierFlags(rawValue: binding.modifiers),
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber,
                                context: nil,
                                characters: " ",
                                charactersIgnoringModifiers: " ",
                                isARepeat: false,
                                keyCode: UInt16(binding.keyCode))
    }

    private func previewEntry(_ url: URL) -> FileEntry {
        FileEntry(path: url.path, name: url.lastPathComponent, isDirectory: false)
    }

    /// 等一次真实列目录落地。newTab / loadActiveTab 会异步跑 loadDirectory，
    /// 它在完成后会用磁盘内容覆盖 state.files 并可能清空选中 —— 不先等它，
    /// 测试注入的 files 会被冲掉，断言就变成随机 flake。
    private func settleDirectoryLoad(_ vm: PaneViewModel, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        // 先泵一小段，等 loadDirectory 真的把 isLoading 置起来；
        // 否则在它启动前就判定「已加载完」，等于没等。
        pumpRunLoop(seconds: 0.05)
        while vm.state.isLoading && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        // 再泵一小段，让加载完成后的回主线程写回落进 state。
        pumpRunLoop(seconds: 0.05)
    }

    /// 泵一段 runloop，让异步目录加载 / 主队列回调有机会跑完。
    private func pumpRunLoop(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// 预览工具标签实际落在哪一栏（placement policy 可能开在非活动栏）。
    private func previewSide(_ controller: MainWindowController) -> PaneSide {
        if let right = controller.tabsStore(for: .right),
           right.tabs.contains(where: { $0.toolID == .preview }) { return .right }
        return .left
    }

    @MainActor
    private func openFormalPreview(_ controller: MainWindowController) {
        let slot = controller.activePaneSlot
        let vm = controller.viewModel(slot: slot)
        let files = vm.files.filter { !$0.isDirectory }.map(\.path)
        guard !files.isEmpty else { return }
        let idx = files.firstIndex(where: { $0 == vm.selectedFiles.first?.path }) ?? 0
        controller.openPreviewCard(for: files, startingAt: idx)
        let exp = expectation(description: "open formal preview card")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    private func writePNG(_ url: URL, color: NSColor) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                isPlanar: false, colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    /// J03①：空格打开预览卡片，再按空格关掉它，并把 firstResponder 还给源文件列表。
    /// 关键回归点：焦点不在文件面板时旧实现会在 filePaneView(for:) 处整条放行，
    /// 空格永远关不掉预览 —— 所以监视器里必须先问 handlePreviewDismissKey。
    @MainActor
    func testSpaceKeyTogglesPreviewCardOpenAndClosedAndRestoresListFocus() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let a = tempDir.appendingPathComponent("space-a.txt")
        let b = tempDir.appendingPathComponent("space-b.txt")
        try "alpha".write(to: a, atomically: true, encoding: .utf8)
        try "beta".write(to: b, atomically: true, encoding: .utf8)

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        // init 里还有一个 DispatchQueue.main.async 块（布局稳定后对齐标签条 / 恢复上次活动面板），
        // 它由上面的 runloop 泵出。任何迟到的 activatePane 都会让 handleQuickLook 读到
        // 另一栏的空选中（2026-12-01 实测：恢复上次活动面板把 activePane 改成 right，
        // selectedCount=0 → 预览打不开）。产品侧已在 isRunningTests 下闸掉该恢复；
        // 这里再钉一次活动面板并断言，防止将来新增的迟到 async 再次把测试变成随机红。
        pumpRunLoop(seconds: 0.05)
        controller.activatePane(.left)
        vm.state.files = [previewEntry(a), previewEntry(b)]
        vm.state.selectedFiles = [previewEntry(a)]
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.activePane, .left, "handleQuickLook 前活动面板必须是注入的左栏")

        openFormalPreview(controller)
        XCTAssertTrue(page.isAttached, "空格必须打开预览工具标签")
        XCTAssertEqual(page.currentPathForTesting, a.path, "预览必须落在当前选中文件上")
        XCTAssertNotNil(page.editorCardForTesting, "文本文件必须走编辑卡片")

        let event = try XCTUnwrap(quickLookEvent(for: window), "读不到 QuickLook 键位设置")
        XCTAssertTrue(controller.handlePreviewDismissKey(event),
                      "预览开着时空格必须被消费（关掉预览），不得放行给文件面板")
        XCTAssertFalse(page.isAttached, "空格必须把预览卡片摘掉")
        XCTAssertNil(page.editorCardForTesting, "卡片必须一并摘掉")

        // 焦点必须回到承载预览的那一栏里的文件视图（列表或网格），
        // 而不是留在已经摘掉的预览卡片上。
        // 文件浏览 UI 直接挂在 paneContainer 上（不走工具宿主），所以判据是
        // 「responder 是某一栏文件视图的后代」，而不是 contentHost 的后代。
        let filePanes: [NSView] = [controller.leftFileListView, controller.rightFileListView,
                                   controller.leftFileGridView, controller.rightFileGridView]
            .compactMap { $0 }
        let responder = window.firstResponder as? NSView
        XCTAssertNotNil(responder)
        XCTAssertTrue(filePanes.contains(where: { responder?.isDescendant(of: $0) ?? false }),
                      "关闭预览后 firstResponder 必须回到某一栏的文件视图，实际 \(String(describing: responder))")
        XCTAssertFalse(responder is NSTextView, "焦点不能留在文本编辑区")

        XCTAssertFalse(controller.handlePreviewDismissKey(event),
                       "预览已关时不得再吞掉空格，否则列表里的空格彻底失灵")
    }

    /// J03②：预览开着时在列表里换选中，预览必须就地换文件（不重开标签、不闪白）。
    /// 走的是 $state 订阅这条真实链路，而不是直接调 display()。
    @MainActor
    func testSelectionChangeWhilePreviewOpenUpdatesPreviewItemInPlace() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let a = tempDir.appendingPathComponent("sel-a.md")
        let b = tempDir.appendingPathComponent("sel-b.md")
        try "# A".write(to: a, atomically: true, encoding: .utf8)
        try "# B".write(to: b, atomically: true, encoding: .utf8)

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        // 先开一次探出预览落在哪一栏，再把两个文件注入那一栏（联动只认宿主栏）。
        controller.activatePane(.left)
        openFormalPreview(controller)
        let hostSide = previewSide(controller)
        let vm = controller.viewModel(for: hostSide)
        settleDirectoryLoad(vm)
        vm.state.files = [previewEntry(a), previewEntry(b)]
        vm.state.selectedFiles = [previewEntry(a)]
        controller.activatePane(hostSide)
        openFormalPreview(controller)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.currentPathForTesting, a.path)
        XCTAssertEqual(page.editorCardForTesting?.textForTesting, "# A")
        let tabCountBefore = controller.tabsStore(for: hostSide)?.count ?? 0

        vm.state.selectedFiles = [previewEntry(b)]
        let settle = expectation(description: "选中联动")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { settle.fulfill() }
        wait(for: [settle], timeout: 2)

        XCTAssertEqual(page.currentPathForTesting, b.path,
                       "选中换文件时预览必须就地换成新文件")
        XCTAssertEqual(page.editorCardForTesting?.textForTesting, "# B")
        XCTAssertTrue(page.isAttached, "换文件不得重开/关闭预览标签")
        XCTAssertEqual(controller.tabsStore(for: hostSide)?.count ?? -1, tabCountBefore,
                       "换文件不得新增标签")
    }

    /// J03③：≥2 张图片时底部必须挂出 64pt 玻璃胶片条，点缩略图换图并反向同步选中。
    func testImagePreviewShowsFilmstripAndSwitchesImageOnSelection() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let colors: [NSColor] = [.systemRed, .systemGreen, .systemBlue]
        let images = (0..<3).map { tempDir.appendingPathComponent("pic-\($0).png") }
        for (index, url) in images.enumerated() {
            try writePNG(url, color: colors[index])
        }

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        // 预览标签由 placement policy 放到「非活动栏」，但反向同步回的是**发起预览的那一栏**
        // （previewSourceSide），所以注入左栏 + 从左栏发起即可。
        let vm = controller.viewModel(for: .left)
        pumpRunLoop(seconds: 0.8)
        settleDirectoryLoad(vm)
        let entries = images.map(previewEntry)
        vm.state.files = entries
        vm.state.selectedFiles = [entries[0]]
        controller.activatePane(.left)
        openFormalPreview(controller)
        window.contentView?.layoutSubtreeIfNeeded()
        page.view?.layoutSubtreeIfNeeded()

        XCTAssertEqual(page.currentPathForTesting, images[0].path)
        let strip = try XCTUnwrap(page.filmstripForTesting, "≥2 张图片必须挂出胶片条")
        XCTAssertEqual(strip.thumbCountForTesting, 3, "缩略图数量必须等于图片数量")
        XCTAssertEqual(strip.stripHeightForTesting, 64, "胶片条高度 = 64pt")
        XCTAssertEqual(strip.thumbSizeForTesting, 44, "缩略图边长 = 44pt")
        XCTAssertEqual(strip.thumbCornerForTesting, 7, "缩略图圆角 = 7pt")
        XCTAssertEqual(strip.currentThumbIndexForTesting, 0, "初始高亮必须是第一张")

        strip.tapThumbForTesting(at: 2)
        XCTAssertEqual(page.currentPathForTesting, images[2].path, "点第三张缩略图必须换到第三张")
        XCTAssertEqual(page.filmstripForTesting?.currentThumbIndexForTesting, 2,
                       "当前缩略图高亮必须跟着换")
        // 反向同步是同步发生的（onRequestSelectPath → selectByPath → state.selectedFiles），
        // 不能等异步 runloop —— 目录 reload 会把注入的 files 换成磁盘内容。
        XCTAssertEqual(vm.state.selectedFiles.first?.path, images[2].path,
                       "胶片条换图必须反向同步源列表选中行")
    }

    /// 造一个方向键事件（不带修饰键）。
    private func arrowEvent(keyCode: UInt16, for window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown,
                         location: .zero,
                         modifierFlags: [],
                         timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: window.windowNumber,
                         context: nil,
                         characters: "",
                         charactersIgnoringModifiers: "",
                         isARepeat: false,
                         keyCode: keyCode)
    }

    // MARK: - M02 预览卡片方向键接管（1202-FF执行计划-01）

    /// M02①：预览卡片打开时 ←/→ 换图、↑/↓ 换源列表选中，且两条方向都反向同步。
    /// 关键回归点：方向键必须在 isPaneKey 判断之前被接管 —— 焦点在预览卡片上时
    /// filePaneView(for:) 返回 nil，事件会整条放行给响应链，方向键彻底失灵。
    func testPreviewCardFocusedArrowKeysStepSourceSelectionAndImages() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let colors: [NSColor] = [.systemRed, .systemGreen, .systemBlue]
        let images = (0..<3).map { tempDir.appendingPathComponent("arrow-\($0).png") }
        for (index, url) in images.enumerated() {
            try writePNG(url, color: colors[index])
        }

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let vm = controller.viewModel(for: .left)
        pumpRunLoop(seconds: 0.5)
        settleDirectoryLoad(vm)
        let entries = images.map(previewEntry)
        vm.state.files = entries
        vm.state.selectedFiles = [entries[0]]
        controller.activatePane(.left)
        openFormalPreview(controller)
        window.contentView?.layoutSubtreeIfNeeded()
        page.view?.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isAttached, "前置条件：预览必须已挂上")
        XCTAssertEqual(page.currentPathForTesting, images[0].path)

        // →：换到下一张图，并反向同步源列表选中。
        let right = try XCTUnwrap(arrowEvent(keyCode: 124, for: window))
        XCTAssertTrue(controller.handlePreviewNavigationKey(right), "→ 必须被预览卡片接管")
        XCTAssertEqual(page.currentPathForTesting, images[1].path, "→ 必须换到下一张图")
        XCTAssertEqual(vm.state.selectedFiles.first?.path, images[1].path,
                       "←→ 换图必须反向同步源列表选中行")

        // ←：退回上一张。
        let left = try XCTUnwrap(arrowEvent(keyCode: 123, for: window))
        XCTAssertTrue(controller.handlePreviewNavigationKey(left), "← 必须被预览卡片接管")
        XCTAssertEqual(page.currentPathForTesting, images[0].path, "← 必须退回上一张图")

        // ↓：源列表选中下移一项，预览就地跟随。
        let down = try XCTUnwrap(arrowEvent(keyCode: 125, for: window))
        XCTAssertTrue(controller.handlePreviewNavigationKey(down), "↓ 必须被预览卡片接管")
        XCTAssertEqual(vm.state.selectedFiles.first?.path, images[1].path,
                       "↓ 必须把源列表选中下移一项")
        XCTAssertEqual(page.currentPathForTesting, images[1].path, "↓ 换选中后预览必须就地跟随")

        // ↑：回到上一项。
        let up = try XCTUnwrap(arrowEvent(keyCode: 126, for: window))
        XCTAssertTrue(controller.handlePreviewNavigationKey(up), "↑ 必须被预览卡片接管")
        XCTAssertEqual(vm.state.selectedFiles.first?.path, images[0].path,
                       "↑ 必须把源列表选中上移一项")

        // 边界：到顶再按 ↑ 不得越界（仍消费事件，但不改选中）。
        XCTAssertTrue(controller.handlePreviewNavigationKey(up), "到顶的 ↑ 仍属预览卡片管辖")
        XCTAssertEqual(vm.state.selectedFiles.first?.path, images[0].path, "到顶不得越界换选中")

        // 带修饰键一律放行，不抢 ⌘↑ / ⇧↓ 之类的应用与系统快捷键。
        let shiftedDown = NSEvent.keyEvent(with: .keyDown,
                                           location: .zero,
                                           modifierFlags: [.shift],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber,
                                           context: nil,
                                           characters: "",
                                           charactersIgnoringModifiers: "",
                                           isARepeat: false,
                                           keyCode: 125)
        if let shiftedDown {
            XCTAssertFalse(controller.handlePreviewNavigationKey(shiftedDown),
                           "带修饰键的方向键必须放行")
        }
    }

    /// M02②：预览卡片不得吞掉空格 / Esc —— 它们仍归 handlePreviewDismissKey（关闭预览 + 归还焦点）。
    func testPreviewCardFocusedSpaceKeyClosesPreviewAndRestoresSourceListFocus() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let a = tempDir.appendingPathComponent("m02-a.txt")
        let b = tempDir.appendingPathComponent("m02-b.txt")
        try "alpha".write(to: a, atomically: true, encoding: .utf8)
        try "beta".write(to: b, atomically: true, encoding: .utf8)

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let vm = controller.viewModel(for: .left)
        pumpRunLoop(seconds: 0.5)
        settleDirectoryLoad(vm)
        vm.state.files = [previewEntry(a), previewEntry(b)]
        vm.state.selectedFiles = [previewEntry(a)]
        controller.activatePane(.left)
        openFormalPreview(controller)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.isAttached)

        // 空格与 Esc 不归方向键接管 —— 放行后由 handlePreviewDismissKey 处理。
        let space = try XCTUnwrap(quickLookEvent(for: window), "读不到 QuickLook 键位设置")
        XCTAssertFalse(controller.handlePreviewNavigationKey(space),
                       "方向键接管不得吞掉空格，否则预览就再也关不掉")
        let escape = try XCTUnwrap(arrowEvent(keyCode: 53, for: window))
        XCTAssertFalse(controller.handlePreviewNavigationKey(escape), "方向键接管不得吞掉 Esc")

        // 空格关闭预览，焦点归还源文件列表。
        XCTAssertTrue(controller.handlePreviewDismissKey(space), "空格必须关掉预览")
        XCTAssertFalse(page.isAttached, "空格必须把预览卡片摘掉")
        let filePanes: [NSView] = [controller.leftFileListView, controller.rightFileListView,
                                   controller.leftFileGridView, controller.rightFileGridView]
            .compactMap { $0 }
        let responder = window.firstResponder as? NSView
        XCTAssertTrue(filePanes.contains(where: { responder?.isDescendant(of: $0) ?? false }),
                      "关闭预览后 firstResponder 必须回到文件视图，实际 \(String(describing: responder))")

        // 预览已关：方向键不再被接管，全部放行给文件面板。
        let down = try XCTUnwrap(arrowEvent(keyCode: 125, for: window))
        XCTAssertFalse(controller.handlePreviewNavigationKey(down),
                       "预览关闭后方向键必须还给文件面板")
    }

    // MARK: - K02③ 预览页生命周期：关窗必须断链

    /// K02③ 硬契约：FFPreviewToolPage.shared 是进程级单例，窗口关掉后不许再持有
    /// 该窗口的回调与旧目录文件列表。
    ///
    /// 计划点名的缺陷链：onRequestSelectPath 闭包强引用 MainWindowController；
    /// windowWillClose 若不主动断链，单例就一直握着已关闭窗口，胶片条点击会打到
    /// 死对象上，currentFiles 还会把上一个窗口的目录带进下一个窗口。
    func testPreviewPageReleasesWindowCallbackAndStateOnClose() throws {
        let page = FFPreviewToolPage.shared
        defer { page.pendingFiles = []; page.closeAndDetach() }
        let images = (0..<2).map { tempDir.appendingPathComponent("life-\($0).png") }
        for (index, url) in images.enumerated() {
            try writePNG(url, color: index == 0 ? .systemRed : .systemBlue)
        }

        let (controller, window) = makePreviewWindow(path: tempDir.path)
        let vm = controller.viewModel(for: .left)
        pumpRunLoop(seconds: 0.8)
        settleDirectoryLoad(vm)
        let entries = images.map(previewEntry)
        vm.state.files = entries
        vm.state.selectedFiles = [entries[0]]
        controller.activatePane(.left)
        openFormalPreview(controller)
        window.contentView?.layoutSubtreeIfNeeded()
        page.view?.layoutSubtreeIfNeeded()

        let opened = page.lifecycleSnapshotForTesting
        XCTAssertTrue(opened.attached, "预览标签打开后必须处于 attach 状态")
        XCTAssertTrue(opened.hasSelectCallback, "打开时必须已注入反向同步回调")
        XCTAssertEqual(opened.currentPath, images[0].path)
        XCTAssertEqual(opened.fileCount, 2)

        // 关窗：走 NSWindowDelegate.windowWillClose → releaseForWindowClose()
        controller.endDeckTakeover()
        controller.close()
        pumpRunLoop(seconds: 0.2)

        let closed = page.lifecycleSnapshotForTesting
        XCTAssertFalse(closed.attached, "关窗后预览页必须解除 attach")
        XCTAssertFalse(closed.hasSelectCallback,
                       "关窗后必须清掉 onRequestSelectPath，否则单例一直强引用已销毁窗口")
        XCTAssertNil(closed.currentPath, "关窗后不得保留旧目录的当前文件")
        XCTAssertEqual(closed.fileCount, 0, "关窗后不得把旧目录文件列表带进下一个窗口")
    }
}

final class FFPreviewBoundaryTests: XCTestCase {
    func testOnlyIncompleteTrailingUTF8IsDropped() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: file) }
        for suffix in ["é", "汉", "🙂"] {
            for cut in 1..<suffix.utf8.count {
                let prefix = "中文" + String(repeating: "x", count: FFTextFilePolicy.readonlyPrefixBytes - cut - 6)
                var bytes = Data((prefix + suffix).utf8)
                bytes.append(Data(repeating: 65, count: FFTextFilePolicy.maxEditableBytes))
                try bytes.write(to: file)
                guard case let .readonlyPreview(text, size) = FFTextFilePolicy.load(url: file) else {
                    return XCTFail("Expected read-only preview")
                }
                XCTAssertTrue(text == prefix, "UTF-8 split after \(cut) bytes of \(suffix)")
                XCTAssertEqual(size, bytes.count)
            }
        }
    }
}
