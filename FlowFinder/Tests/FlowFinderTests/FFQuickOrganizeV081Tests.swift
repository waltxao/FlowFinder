import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Phase 5 · Task 5.2「快捷整理」本地规则优先路由器 + Plan-Diff 安全门

/// 计数桩：任何一次 compile 调用都会被记下（验收要求本地规则动作必须为 0）。
final class FFAICompilerStub: FFOrganizeAICompiler {
    let engine: FFOrganizeExecutionEngine
    private(set) var callCount = 0
    var nextResult: FFOrganizePlanDiff

    init(engine: FFOrganizeExecutionEngine, nextResult: FFOrganizePlanDiff = FFOrganizePlanDiff()) {
        self.engine = engine
        self.nextResult = nextResult
    }

    func compile(action: FFQuickOrganizeAction,
                 directory: URL,
                 entries: [FileEntry],
                 config: FFAIEngineConfig) async throws -> FFOrganizePlanDiff {
        callCount += 1
        return nextResult
    }
}

private enum FFOrganizeTestError: Error { case replanFailed }

final class FFQuickOrganizeV081Tests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff_router_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    private func makeFile(_ name: String, contents: String = "x") throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return FileEntry(path: url.path, name: name, isDirectory: false, modificationDate: Date())
    }

    private func config(_ mode: FFAIEngineConfig.Mode) -> FFAIEngineConfig {
        FFAIEngineConfig(mode: mode)
    }

    // MARK: 1. 本地规则动作必须 0 次 AI 调用

    func testLocalRuleActionsNeverCallAI() async throws {
        let entries = [try makeFile("a.txt"), try makeFile("b.jpg")]
        let local = FFAICompilerStub(engine: .localAI)
        let third = FFAICompilerStub(engine: .thirdPartyAPI)
        let router = FFQuickOrganizeRouter(localAI: local, thirdParty: third)

        // 即使设置里选了第三方 API，本地规则动作也不许碰 AI。
        for action in [FFQuickOrganizeAction.byFileType, .byYearMonth, .cleanDuplicatesAndJunk] {
            let (engine, _) = try await router.buildPlan(action: action,
                                                        directory: root,
                                                        entries: entries,
                                                        aiConfig: config(.thirdPartyAPI),
                                                        fileExists: { _ in false })
            XCTAssertEqual(engine, .localRule, "\(action.rawValue) 必须是本地规则引擎")
        }
        XCTAssertEqual(local.callCount, 0, "本地规则动作严禁调用本地 AI")
        XCTAssertEqual(third.callCount, 0, "本地规则动作严禁调用第三方 AI")
        XCTAssertEqual(router.aiCallCount, 0, "路由器自报的 AI 调用次数必须是 0")
    }

    func testByFileTypePlanMapsChineseCategoryFolders() async throws {
        let entries = [try makeFile("照片.jpg"), try makeFile("报告.pdf")]
        let router = FFQuickOrganizeRouter()
        let (_, diff) = try await router.buildPlan(action: .byFileType,
                                                   directory: root,
                                                   entries: entries,
                                                   aiConfig: config(.disabledLocalRulesOnly),
                                                   fileExists: { _ in false })
        let targets = Set(diff.items.map { ($0.targetPath as NSString).deletingLastPathComponent })
        XCTAssertEqual(targets, Set([root.appendingPathComponent("图片").path,
                                     root.appendingPathComponent("文档").path]))
        XCTAssertEqual(diff.engine, .localRule)
    }

    func testCleanDuplicatesAndJunkMovesNothingDestructive() async throws {
        _ = try makeFile("dup-a.txt", contents: "same")
        _ = try makeFile("dup-b.txt", contents: "same")
        _ = try makeFile("unique.txt", contents: "different")
        let junkURL = root.appendingPathComponent(".DS_Store")
        try "junk".write(to: junkURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(FileManager.default.fileExists(atPath: junkURL.path), "前置条件：残留文件确实落盘")
        // candidates 有意排除点号文件；路由器必须自己补一轮残留枚举，
        // 否则「清理系统残留」永远拿不到候选（真机实测只有 1 项操作时发现的缺陷）。
        let entries = try FFOrganizePlanner.candidates(inDirectory: root.path)
        XCTAssertFalse(entries.contains { $0.name == ".DS_Store" }, "前置条件：candidates 不含点号文件")
        let router = FFQuickOrganizeRouter()
        let (_, diff) = try await router.buildPlan(action: .cleanDuplicatesAndJunk,
                                                   directory: root,
                                                   entries: entries,
                                                   aiConfig: config(.disabledLocalRulesOnly),
                                                   fileExists: { _ in false })
        XCTAssertTrue(diff.items.allSatisfy { $0.operation == .move },
                      "查重与残留只允许移动，绝不能出现删除")
        let targets = diff.items.map { ($0.targetPath as NSString).deletingLastPathComponent }
        XCTAssertTrue(targets.contains(root.appendingPathComponent(FFLocalDupJunkPlanner.duplicateFolderName).path))
        XCTAssertTrue(targets.contains(root.appendingPathComponent(FFLocalDupJunkPlanner.junkFolderName).path))
        XCTAssertFalse(diff.items.contains { $0.displayName == "dup-a.txt" }, "同组保留第一份不动")
        XCTAssertTrue(diff.items.contains { $0.displayName == "dup-b.txt" })
        XCTAssertTrue(diff.items.contains { $0.displayName == ".DS_Store" },
                      "残留枚举必须绕过 candidates 的点号过滤")
    }

    // MARK: 2. 语义动作按配置路由

    func testSemanticActionRoutesToLocalAIWhenConfigured() async throws {
        let entries = [try makeFile("a.txt")]
        let local = FFAICompilerStub(engine: .localAI,
                                     nextResult: FFOrganizePlanDiff(
                                        engine: .localAI,
                                        items: [FFPlanOperationItem(operation: .rename,
                                                                    sourcePath: root.appendingPathComponent("a.txt").path,
                                                                    targetPath: root.appendingPathComponent("2025-发票.txt").path)]))
        let router = FFQuickOrganizeRouter(localAI: local)
        let (engine, diff) = try await router.buildPlan(action: .smartBatchRename,
                                                       directory: root,
                                                       entries: entries,
                                                       aiConfig: config(.localAIOnly),
                                                       fileExists: { _ in false })
        XCTAssertEqual(engine, .localAI)
        XCTAssertEqual(local.callCount, 1)
        XCTAssertEqual(diff.items.count, 1)
    }

    func testSemanticActionRoutesToThirdPartyWhenConfigured() async throws {
        let entries = [try makeFile("a.txt")]
        let third = FFAICompilerStub(engine: .thirdPartyAPI)
        let router = FFQuickOrganizeRouter(thirdParty: third)
        let (engine, _) = try await router.buildPlan(action: .invoicesAndScreenshots,
                                                    directory: root,
                                                    entries: entries,
                                                    aiConfig: config(.thirdPartyAPI),
                                                    fileExists: { _ in false })
        XCTAssertEqual(engine, .thirdPartyAPI)
        XCTAssertEqual(third.callCount, 1)
    }

    func testSemanticActionRejectedWhenAIDisabled() async throws {
        let entries = [try makeFile("a.txt")]
        let router = FFQuickOrganizeRouter()
        do {
            _ = try await router.buildPlan(action: .invoicesAndScreenshots,
                                           directory: root,
                                           entries: entries,
                                           aiConfig: config(.disabledLocalRulesOnly),
                                           fileExists: { _ in false })
            XCTFail("仅本地规则模式下语义动作必须抛错")
        } catch let error as FFQuickOrganizeError {
            XCTAssertEqual(error, .aiRequiredButDisabled(action: .invoicesAndScreenshots))
            XCTAssertTrue(error.localizedMessage.contains("仅本地规则"))
        }
    }

    // MARK: 3. Plan-Diff 安全门

    func testDeleteOperationIsRejectedForWholePlan() {
        let diff = FFOrganizePlanDiff(engine: .localAI, items: [
            FFPlanOperationItem(operation: .move,
                                sourcePath: root.appendingPathComponent("a.txt").path,
                                targetPath: root.appendingPathComponent("子/a.txt").path),
            FFPlanOperationItem(operation: .delete,
                                sourcePath: root.appendingPathComponent("b.txt").path,
                                targetPath: ""),
        ])
        XCTAssertThrowsError(try FFPlanDiffCompiler.validate(diff, allowedRoot: root)) { error in
            guard case .disallowedOperation(let op, _)? = error as? FFPlanDiffError else {
                return XCTFail("应报 disallowedOperation，实际 \(error)")
            }
            XCTAssertEqual(op, .delete)
        }
    }

    func testPermanentDeleteAndShellAreRejected() {
        for op in [FFPlanOperation.permanentDelete, .shell] {
            let diff = FFOrganizePlanDiff(items: [
                FFPlanOperationItem(operation: op,
                                    sourcePath: root.appendingPathComponent("a.txt").path,
                                    targetPath: ""),
            ])
            XCTAssertThrowsError(try FFPlanDiffCompiler.validate(diff, allowedRoot: root))
        }
    }

    func testPathEscapingRootIsRejected() {
        let diff = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move,
                                sourcePath: root.appendingPathComponent("a.txt").path,
                                targetPath: "/tmp/elsewhere/a.txt"),
        ])
        XCTAssertThrowsError(try FFPlanDiffCompiler.validate(diff, allowedRoot: root)) { error in
            guard case .pathEscapesRoot? = error as? FFPlanDiffError else {
                return XCTFail("应报 pathEscapesRoot，实际 \(error)")
            }
        }
    }

    func testParentTraversalIsRejected() {
        let diff = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move,
                                sourcePath: root.appendingPathComponent("a.txt").path,
                                targetPath: root.path + "/../escape.txt"),
        ])
        XCTAssertThrowsError(try FFPlanDiffCompiler.validate(diff, allowedRoot: root)) { error in
            guard case .pathTraversal? = error as? FFPlanDiffError else {
                return XCTFail("应报 pathTraversal，实际 \(error)")
            }
        }
    }

    func testPrefixSiblingDirectoryIsNotContained() {
        // /root 不应把 /root2 当成自己的子路径。
        let rootA = URL(fileURLWithPath: "/tmp/ffa")
        let sibling = URL(fileURLWithPath: "/tmp/ffa2/x.txt")
        XCTAssertFalse(FFPlanDiffCompiler.isContained(sibling, in: rootA))
        XCTAssertTrue(FFPlanDiffCompiler.isContained(URL(fileURLWithPath: "/tmp/ffa/x.txt"), in: rootA))
    }

    func testWhitelistedOperationsPass() throws {
        let base = root!
        let diff = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move,
                                sourcePath: base.appendingPathComponent("a.txt").path,
                                targetPath: base.appendingPathComponent("子/a.txt").path),
            FFPlanOperationItem(operation: .mkdir,
                                sourcePath: "",
                                targetPath: base.appendingPathComponent("子").path),
        ])
        XCTAssertNoThrow(try FFPlanDiffCompiler.validate(diff, allowedRoot: base))
    }

    func testNormalizeRejectsRelativeAndEmptyPaths() {
        XCTAssertThrowsError(try FFPlanDiffCompiler.normalize("relative/dir")) { error in
            guard case .relativePath? = error as? FFPlanDiffError else {
                return XCTFail("应报 relativePath，实际 \(error)")
            }
        }
        XCTAssertThrowsError(try FFPlanDiffCompiler.normalize("   ")) { error in
            guard case .emptyPath? = error as? FFPlanDiffError else {
                return XCTFail("应报 emptyPath，实际 \(error)")
            }
        }
    }

    // MARK: 4. 执行后 ⌘Z 100% 恢复

    func testExecutedLocalPlanRestoresFullyOnSingleUndo() async throws {
        _ = try makeFile("a.txt")
        _ = try makeFile("b.txt")
        let entries = try FFOrganizePlanner.candidates(inDirectory: root.path)
        let router = FFQuickOrganizeRouter()
        let (_, diff) = try await router.buildPlan(action: .byFileType,
                                                   directory: root,
                                                   entries: entries,
                                                   aiConfig: config(.disabledLocalRulesOnly))
        XCTAssertEqual(diff.items.count, 2)

        let vm = PaneViewModel()
        let undo = UndoManager()
        vm.undoManager = undo

        let moved = expectation(forNotification: .paneFileOperationChanged, object: nil) { _ in true }
        vm.performOrganize(plan: diff.legacyPlan(), directory: root.path)
        await fulfillment(of: [moved], timeout: 10)

        for item in diff.items {
            XCTAssertFalse(FileManager.default.fileExists(atPath: item.sourcePath), "源应已移走")
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.targetPath), "目标应存在")
        }

        let undone = expectation(forNotification: .paneFileOperationChanged, object: nil) { _ in true }
        undo.undo()
        await fulfillment(of: [undone], timeout: 10)

        for item in diff.items {
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.sourcePath),
                          "一次 ⌘Z 必须全部恢复：\(item.sourcePath)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: item.targetPath),
                           "恢复后目标路径不应残留：\(item.targetPath)")
        }
    }

    // MARK: 5. 命令词解析

    func testCommandParsingMapsChineseWordsToActions() {
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "归档"), .byFileType)
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "按类型整理"), .byFileType)
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "按年月"), .byYearMonth)
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "查重"), .cleanDuplicatesAndJunk)
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "批量改名"), .smartBatchRename)
        XCTAssertEqual(FFQuickOrganizeRouter.action(forCommand: "整理发票和截图"), .invoicesAndScreenshots)
        XCTAssertNil(FFQuickOrganizeRouter.action(forCommand: "发票报销流程是什么"),
                     "含动作词的普通提问不应被误判成整理指令")
        XCTAssertNil(FFQuickOrganizeRouter.action(forCommand: "   "))
    }

    func testLocalRuleOnlyFlags() {
        for action in FFQuickOrganizeAction.allCases {
            if [.byFileType, .byYearMonth, .cleanDuplicatesAndJunk].contains(action) {
                XCTAssertTrue(action.isLocalRuleOnly)
                XCTAssertEqual(action.preferredEngine, .localRule)
            } else {
                XCTAssertFalse(action.isLocalRuleOnly)
            }
        }
    }

    // MARK: - P0 #88：旧整理计划必须立即失效

    @MainActor
    func testOrganizeSwitchRevokesOldPlanAndIgnoresFailedReplan() async throws {
        let plan = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move, sourcePath: root.appendingPathComponent("a.txt").path,
                                targetPath: root.appendingPathComponent("TXTs/a.txt").path)
        ])
        let initial = FFQuickOrganizeAction.byFileType
        let sheet = FFQuickOrganizeSheet(directory: root.path, action: initial,
                                         preview: FFQuickOrganizePreview.make(action: initial, diff: plan),
                                         diff: plan)
        var submitted: [FFOrganizePlanDiff] = []
        sheet.onExecute = { diff, _ in submitted.append(diff) }
        sheet.replan = { _ in
            try await Task.sleep(nanoseconds: 60_000_000)
            throw FFOrganizeTestError.replanFailed
        }

        sheet.switchAction(to: .byYearMonth)
        sheet.execute()
        XCTAssertTrue(submitted.isEmpty, "等待新计划期间不得执行旧计划")
        try await Task.sleep(nanoseconds: 120_000_000)
        sheet.execute()
        XCTAssertTrue(submitted.isEmpty, "规划失败后旧计划也不得执行")

        sheet.replan = { action in
            try await Task.sleep(nanoseconds: 60_000_000)
            return action == .smartBatchRename ? plan : FFOrganizePlanDiff()
        }
        sheet.switchAction(to: .smartBatchRename)
        try await Task.sleep(nanoseconds: 130_000_000)
        sheet.execute()
        sheet.execute()
        XCTAssertEqual(submitted, [plan], "快速连续确认只能提交当前规则的计划一次")
    }

    @MainActor
    func testOrganizeOutOfOrderReplanOnlyPublishesLatestRequest() async throws {
        let oldPlan = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move, sourcePath: root.appendingPathComponent("old.txt").path,
                                targetPath: root.appendingPathComponent("OLD/old.txt").path)
        ])
        let latestPlan = FFOrganizePlanDiff(items: [
            FFPlanOperationItem(operation: .move, sourcePath: root.appendingPathComponent("new.txt").path,
                                targetPath: root.appendingPathComponent("NEW/new.txt").path)
        ])
        let initial = FFQuickOrganizeAction.byFileType
        let sheet = FFQuickOrganizeSheet(directory: root.path, action: initial,
                                         preview: FFQuickOrganizePreview.make(action: initial, diff: oldPlan),
                                         diff: oldPlan)
        var submitted: [FFOrganizePlanDiff] = []
        sheet.onExecute = { diff, _ in submitted.append(diff) }
        sheet.replan = { action in
            if action == .byYearMonth {
                try await Task.sleep(nanoseconds: 220_000_000)
                return oldPlan
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            return latestPlan
        }

        sheet.switchAction(to: .byYearMonth)
        sheet.switchAction(to: .smartBatchRename)
        try await Task.sleep(nanoseconds: 320_000_000)
        sheet.execute()
        XCTAssertEqual(submitted, [latestPlan], "迟到的旧规则结果不得覆盖最后一次选择")
    }
}
