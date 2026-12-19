import XCTest
@testable import FlowFinder

final class TagRuleTests: XCTestCase {
    private func input(name: String = "报表.png", path: String = "/tmp/报表.png",
                       size: UInt64 = 100, tags: Set<String> = []) -> TagRuleInput {
        TagRuleInput(path: path, name: name, isDirectory: false, size: size,
                     modified: Date(timeIntervalSince1970: 1_700_000_000), tags: tags)
    }

    private func rule(name: String = "PNG", tag: String = "工作", action: TagRuleAction = .add,
                      order: Int = 0, conditions: TagRuleConditions = TagRuleConditions(extensions: ["png"]),
                      targets: [String] = []) -> TagRule {
        TagRule(id: UUID(), name: name, isEnabled: true, tagName: tag, action: action,
                targetFolders: targets, conditions: conditions, order: order)
    }

    func testConditionMatching() {
        XCTAssertTrue(TagRuleEngine.matches(rule(), input: input(), tags: []))
        XCTAssertFalse(TagRuleEngine.matches(rule(conditions: TagRuleConditions(extensions: ["jpg"])), input: input(), tags: []))
        XCTAssertTrue(TagRuleEngine.matches(rule(conditions: TagRuleConditions(nameContains: "报表")), input: input(), tags: []))
        XCTAssertTrue(TagRuleEngine.matches(rule(conditions: TagRuleConditions(minSize: 50, maxSize: 200)), input: input(), tags: []))
        XCTAssertTrue(TagRuleEngine.matches(rule(conditions: TagRuleConditions(hasTag: "重要")), input: input(), tags: ["重要"]))
        XCTAssertTrue(TagRuleEngine.matches(rule(conditions: TagRuleConditions(missingTag: "重要")), input: input(), tags: []))
        XCTAssertTrue(TagRuleEngine.matches(rule(conditions: TagRuleConditions(pathContains: "/tmp")), input: input(), tags: []))
    }

    func testTargetFolderPrefixAndEmptyMeansAll() {
        XCTAssertTrue(TagRuleEngine.targets(rule(targets: []), folder: "/tmp"))
        XCTAssertTrue(TagRuleEngine.targets(rule(targets: ["/tmp"]), folder: "/tmp/a"))
        XCTAssertFalse(TagRuleEngine.targets(rule(targets: ["/tmp"]), folder: "/private/tmp/a"))
    }

    func testLastRuleWinsAndFinalStateCollapses() {
        let add = rule(name: "add", tag: "工作", action: .add, order: 0)
        let remove = rule(name: "remove", tag: "工作", action: .remove, order: 1)
        let changes = TagRuleEngine.evaluate(input: input(tags: []), rules: [add, remove])
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes[0].before, false)
        XCTAssertEqual(changes[0].after, false)
        XCTAssertEqual(changes[0].ruleID, remove.id)
    }

    func testRunUndoAndConflictSkip() throws {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID()).json")
        let log = TagRunLogStore(fileURL: logURL)
        let change = TagRuleChange(path: "/tmp/a.txt", tag: "工作", before: false, after: true, ruleID: nil)
        let run = TagRunRecord(id: UUID(), startedAt: Date(), folder: "/tmp",
                               trigger: .manual, changes: [change], status: .applied, conflicts: 0)
        log.append(run)
        XCTAssertEqual(log.records.count, 1)

        var current: [String: Set<String>] = ["/tmp/a.txt": ["工作"]]
        let service = TagRuleService(runLog: log,
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in current[path] = Set(tags); return .native })
        let changed = expectation(forNotification: .tagRulesDidChange, object: nil)
        XCTAssertEqual(service.undo(runID: run.id), .undone)
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(current["/tmp/a.txt"], [])
        XCTAssertEqual(log.records.first?.status, .undone)
        XCTAssertEqual(log.records.first?.conflicts, 0)

        log.append(run)
        current["/tmp/a.txt"] = []
        if case .partial(let skipped) = service.undo(runID: run.id) {
            XCTAssertEqual(skipped.map(\.path), ["/tmp/a.txt"])
        } else {
            XCTFail("应部分撤销")
        }
        // I7：全部条目都冲突时一个也没回滚，必须保持「部分成功」并记录冲突数，
        // 让用户在修正冲突后还能重试，而不是把入口关死。
        XCTAssertEqual(log.records.first?.status, .partial)
        XCTAssertEqual(log.records.first?.conflicts, 1)
        XCTAssertEqual(service.undo(runID: run.id), .partial([
            TagUndoSkip(path: "/tmp/a.txt", tag: "工作", reason: "值已被后续修改")
        ]), "全冲突的运行不得被标成已撤销，必须可重试")
    }

    func testRunLogKeepsTwenty() {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID()).json")
        let log = TagRunLogStore(fileURL: logURL)
        for index in 0..<25 {
            log.append(TagRunRecord(id: UUID(), startedAt: Date(), folder: "/tmp/\(index)",
                                    trigger: .manual, changes: [], status: .applied, conflicts: 0))
        }
        XCTAssertEqual(log.records.count, 20)
        XCTAssertEqual(log.records.first?.folder, "/tmp/24")
    }

    /// 规则落盘往返：order 归一、改名迁移、删除联动、重复规则识别。
    func testRuleStorePersistsMigratesAndDetectsDuplicates() {
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID()).json")
        let store = TagRuleStore(fileURL: storeURL)
        let first = rule(name: "one", tag: "工作")
        store.add(first)
        store.add(rule(name: "two", tag: "重要", action: .remove,
                       conditions: TagRuleConditions(minSize: 10)))
        XCTAssertEqual(store.rules.map(\.order), [0, 1])
        XCTAssertTrue(store.duplicateExists(rule(name: "dup", tag: "工作")))
        XCTAssertFalse(store.duplicateExists(first))

        store.migrateRules(from: "工作", to: "工作2")
        let reloaded = TagRuleStore(fileURL: storeURL)
        XCTAssertEqual(reloaded.rules.count, 2)
        XCTAssertEqual(reloaded.rules.first?.id, first.id)
        XCTAssertEqual(reloaded.rules.first?.tagName, "工作2")

        reloaded.removeRules(forTag: "工作2")
        XCTAssertEqual(TagRuleStore(fileURL: storeURL).rules.count, 1)
    }

    /// 覆盖 `preview` / `run` 的真实写入路径（注入 read/write，不触碰磁盘 xattr）。
    func testPreviewAndRunApplyChanges() {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID()).json")
        let log = TagRunLogStore(fileURL: logURL)
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID()).json")
        let store = TagRuleStore(fileURL: storeURL)
        var current: [String: Set<String>] = [:]
        let service = TagRuleService(runLog: log, store: store,
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in current[path] = Set(tags); return .native })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        let changes = service.preview(folder: "/tmp", entries: [entry], rules: [rule()])
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes[0].tag, "工作")
        XCTAssertFalse(changes[0].before)
        XCTAssertTrue(changes[0].after)

        let record = service.run(folder: "/tmp", entries: [entry], trigger: .manual, rules: [rule()])
        XCTAssertEqual(record?.changes.count, 1)
        XCTAssertEqual(record?.status, .applied)
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])
        XCTAssertEqual(service.recentRuns.count, 1)
    }

    /// add+remove 净零变更（before == after）不写 xattr、不产生运行记录，
    /// 否则每次运行都会把真实的撤销历史挤掉。
    func testNetZeroChangeWritesNothingAndLogsNothing() {
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        var current: [String: Set<String>] = [:]
        var writes = 0
        let service = TagRuleService(runLog: log, store: store,
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         writes += 1
                                         current[path] = Set(tags)
                                         return .native
                                     })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))
        let add = rule(name: "add", tag: "工作", action: .add, order: 0)
        let remove = rule(name: "remove", tag: "工作", action: .remove, order: 1)

        let preview = service.preview(folder: "/tmp", entries: [entry], rules: [add, remove])
        XCTAssertEqual(preview.count, 1)
        XCTAssertEqual(preview[0].before, false)
        XCTAssertEqual(preview[0].after, false)

        let record = service.run(folder: "/tmp", entries: [entry], trigger: .auto, rules: [add, remove])
        XCTAssertNil(record)
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(service.recentRuns.isEmpty)
    }

    /// 预览之后、写入之前被加上的标签不能被规则删掉：写前重读，值已等于目标就跳过。
    func testWriteTimeReadSkipsTagAddedAfterPreview() {
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        var reads = 0
        var writes = 0
        // 第 1 次读（预览）看不到「工作」，之后（写入时）已经存在。
        let service = TagRuleService(runLog: log, store: store,
                                     readTags: { _ in
                                         reads += 1
                                         return reads == 1 ? [] : ["工作"]
                                     },
                                     writeTags: { _, _ in
                                         writes += 1
                                         return .native
                                     })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        let record = service.run(folder: "/tmp", entries: [entry], trigger: .auto, rules: [rule()])
        XCTAssertNil(record)
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(service.recentRuns.isEmpty)
    }

    /// 并发冒烟：多个 auto-run 同时打进来不能崩、不能把运行记录写爆。
    func testConcurrentRunsAreSerialized() {
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", action: .add))

        let dataLock = NSLock()
        var current: [String: Set<String>] = [:]
        var writes = 0
        let service = TagRuleService(runLog: log, store: store,
                                     readTags: { path in
                                         dataLock.lock()
                                         defer { dataLock.unlock() }
                                         return current[path] ?? []
                                     },
                                     writeTags: { tags, path in
                                         dataLock.lock()
                                         current[path] = Set(tags)
                                         writes += 1
                                         dataLock.unlock()
                                         return .native
                                     })

        let group = DispatchGroup()
        for index in 0..<10 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let entry = FileEntry(path: "/tmp/\(index).png", name: "\(index).png",
                                      isDirectory: false, size: 100,
                                      modificationDate: Date(timeIntervalSince1970: 1_700_000_000))
                _ = service.run(folder: "/tmp", entries: [entry], trigger: .auto)
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(writes, 10)
        XCTAssertLessThanOrEqual(service.recentRuns.count, 20)
        XCTAssertEqual(service.recentRuns.count, 10)
        XCTAssertEqual(log.records.count, 10)
        XCTAssertEqual(store.rules.count, 1)
    }

    private static func tempURL(_ prefix: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID()).json")
    }

    // MARK: - Task 8: 自动运行门控 / 规则可用性 / 编辑草稿 / 撤销结果

    /// 单次运行超过 5000 项必须直接放弃（auto 与 manual 同一条上限）。
    func testAutoRunSkipsOversizedFolder() {
        let logURL = FileManager.default.temporaryDirectory.appendingPathComponent("runs-\(UUID()).json")
        let service = TagRuleService(runLog: TagRunLogStore(fileURL: logURL))
        let entries = (0...5000).map { FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false) }
        XCTAssertNil(service.run(folder: "/tmp", entries: entries, trigger: .auto))
    }

    /// 自动运行门控：上限、目录命中、启用状态、引用标签可用性。
    func testAutoRunPolicyGatesSizeTargetEnablementAndAvailability() {
        let enabled = rule(targets: ["/tmp"])
        XCTAssertTrue(TagRuleAutoRunPolicy.shouldRun(rules: [enabled], availableTags: ["工作"],
                                                     folder: "/tmp/a", entryCount: 5000))
        XCTAssertFalse(TagRuleAutoRunPolicy.shouldRun(rules: [enabled], availableTags: ["工作"],
                                                      folder: "/tmp/a", entryCount: 5001))
        XCTAssertFalse(TagRuleAutoRunPolicy.shouldRun(rules: [enabled], availableTags: ["工作"],
                                                      folder: "/Users/a", entryCount: 1))

        var disabled = enabled
        disabled.isEnabled = false
        XCTAssertFalse(TagRuleAutoRunPolicy.shouldRun(rules: [disabled], availableTags: ["工作"],
                                                      folder: "/tmp/a", entryCount: 1))

        let stale = rule(name: "stale", tag: "工作", action: .remove,
                         conditions: TagRuleConditions(missingTag: "已删"), targets: ["/tmp"])
        XCTAssertFalse(TagRuleAutoRunPolicy.shouldRun(rules: [stale], availableTags: ["工作"],
                                                      folder: "/tmp/a", entryCount: 1))
        XCTAssertTrue(TagRuleAutoRunPolicy.shouldRun(rules: [stale], availableTags: ["工作", "已删"],
                                                     folder: "/tmp/a", entryCount: 1))
    }

    /// R8：hasTag/missingTag 引用标签库中不存在的标签 → 规则不可用并给出警告文案。
    func testRuleAvailabilitySurfacesMissingConditionTags() {
        let stale = rule(name: "stale", tag: "工作", action: .remove,
                         conditions: TagRuleConditions(hasTag: "已删", missingTag: "也没了"))
        let healthy = rule(name: "ok", tag: "工作",
                           conditions: TagRuleConditions(hasTag: " 工作 "))
        let available: Set<String> = ["工作"]

        XCTAssertNil(TagRuleAvailability.warning(for: healthy, available: available))
        XCTAssertEqual(TagRuleAvailability.warning(for: stale, available: available),
                       "引用的标签「已删、也没了」不存在，规则已停用")
        XCTAssertEqual(TagRuleAvailability.usable([stale, healthy], available: available).map(\.id),
                       [healthy.id])
    }

    /// R8 的执行侧：停用规则不得在自动运行/预览中命中（否则 missingTag 会删掉所有文件）。
    func testStoredRulesWithMissingConditionTagsAreDisabledWhenRunning() {
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "stale", tag: "工作", action: .remove,
                       conditions: TagRuleConditions(missingTag: "已删")))
        var current: [String: Set<String>] = ["/tmp/报表.png": ["工作"]]
        let service = TagRuleService(runLog: log, store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         current[path] = Set(tags)
                                         return .native
                                     })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        XCTAssertTrue(service.preview(folder: "/tmp", entries: [entry]).isEmpty)
        XCTAssertNil(service.run(folder: "/tmp", entries: [entry], trigger: .auto))
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])
    }

    /// R8 UI 侧：引用标签缺失时，详情规则行的开关必须呈现为关闭且不可点，
    /// 同时给出橙色警告文案；汇总页行把警告并入无障碍标签。
    func testRuleViewsDisableAndWarnOnMissingReference() {
        let stale = rule(name: "stale", tag: "工作", action: .remove,
                         conditions: TagRuleConditions(missingTag: "已删"))
        let warning = "引用的标签「已删」不存在，规则已停用"

        let row = FFTagRuleRowView(rule: stale, availableTags: ["工作"])
        var buttons: [NSButton] = []
        var labels: [NSTextField] = []
        func walk(_ view: NSView) {
            if let button = view as? NSButton { buttons.append(button) }
            if let label = view as? NSTextField { labels.append(label) }
            view.subviews.forEach(walk)
        }
        walk(row)
        let toggle = buttons.first { $0.title.isEmpty && $0.allowsMixedState == false }
        XCTAssertEqual(toggle?.state, .off)
        XCTAssertEqual(toggle?.isEnabled, false)
        XCTAssertTrue(labels.contains { $0.stringValue == warning },
                      "详情规则行缺少 R8 警告文案")

        let cell = FFTagRuleSummaryCellView()
        cell.configure(rule: stale, availableTags: ["工作"])
        XCTAssertTrue(cell.accessibilityLabel()?.contains(warning) == true,
                      "汇总页行未把 R8 警告并入无障碍标签")
    }

    /// 编辑 sheet 的草稿字段与 TagRule 往返：文本解析、空值归一、id/order 保留。
    func testRuleDraftRoundTripsEditorFields() {
        let after = Date(timeIntervalSince1970: 1_690_000_000)
        let before = Date(timeIntervalSince1970: 1_700_000_000)
        let original = TagRule(
            id: UUID(), name: "报表 PNG", isEnabled: false, tagName: "工作", action: .remove,
            targetFolders: ["/tmp/a", "/tmp/b"],
            conditions: TagRuleConditions(extensions: ["png", "jpg"], nameContains: "报表",
                                          minSize: 10, maxSize: 20,
                                          modifiedAfter: after, modifiedBefore: before,
                                          pathContains: "/tmp", hasTag: "重要",
                                          missingTag: "已删"),
            order: 3)
        let draft = TagRuleDraft(rule: original)
        XCTAssertEqual(draft.extensions, "png, jpg")
        XCTAssertEqual(draft.minSize, "10")
        XCTAssertEqual(draft.maxSize, "20")
        XCTAssertEqual(draft.modifiedAfter, after)
        XCTAssertEqual(draft.modifiedBefore, before)

        let restored = draft.makeRule(id: original.id, order: original.order)
        XCTAssertEqual(restored, original)

        let fresh = TagRuleDraft(rule: nil)
        XCTAssertTrue(fresh.isEnabled)
        XCTAssertEqual(fresh.action, .add)
    }

    /// 宽松输入：扩展名去空白/小写/去空项，非法大小与空白标签归一为 nil。
    func testRuleDraftParsesLooseInputAndValidates() {
        var draft = TagRuleDraft(rule: nil)
        draft.name = "  报表  "
        draft.tagName = "工作"
        draft.extensions = " PNG, , JPG "
        draft.minSize = " 42 "
        draft.maxSize = "abc"
        draft.hasTag = "   "
        draft.missingTag = "已删"

        let rule = draft.makeRule(id: UUID(), order: 0)
        XCTAssertEqual(rule.name, "报表")
        XCTAssertEqual(rule.conditions.extensions, ["png", "jpg"])
        XCTAssertEqual(rule.conditions.minSize, 42)
        XCTAssertNil(rule.conditions.maxSize)
        XCTAssertNil(rule.conditions.hasTag)
        XCTAssertEqual(rule.conditions.missingTag, "已删")

        draft.name = "  "
        XCTAssertEqual(draft.validationError, "规则名称不能为空")
        draft.name = "报表"
        draft.tagName = ""
        XCTAssertEqual(draft.validationError, "请选择要操作的标签")
    }

    /// 撤销结果 → 展示动作：成功关闭、冲突列清单、失败报错。
    func testUndoResultPresentationRoutesConflictsAndFailures() {
        XCTAssertEqual(TagRuleUndoPresentation.action(for: .undone), .dismiss)

        let skip = TagUndoSkip(path: "/tmp/a.txt", tag: "工作", reason: "值已被后续修改")
        XCTAssertEqual(TagRuleUndoPresentation.action(for: .partial([skip])),
                       .showConflicts([skip]))
        XCTAssertEqual(TagRuleUndoPresentation.action(for: .failed("找不到该次运行")),
                       .showError("找不到该次运行"))
        XCTAssertEqual(TagRuleUndoPresentation.conflictLines([skip]),
                       ["/tmp/a.txt · 工作 · 值已被后续修改"])
    }

    // MARK: - Task 8 fix C1：门控原因与超限提示

    /// C1：门控要区分「运行 / 超限 / 无规则」；只有确有规则命中超大目录才提示。
    func testAutoRunPolicyReportsReasonForOversizedAndUnrelatedFolders() {
        let targeted = rule(targets: ["/tmp"])
        XCTAssertEqual(TagRuleAutoRunPolicy.decision(rules: [targeted], availableTags: ["工作"],
                                                     folder: "/tmp/a", entryCount: 10), .run)
        XCTAssertEqual(TagRuleAutoRunPolicy.decision(rules: [targeted], availableTags: ["工作"],
                                                     folder: "/tmp/a", entryCount: 5001),
                       .skipTooLarge)
        XCTAssertEqual(TagRuleAutoRunPolicy.decision(rules: [], availableTags: ["工作"],
                                                     folder: "/tmp/a", entryCount: 5001),
                       .skipNoRules)
        XCTAssertEqual(TagRuleAutoRunPolicy.decision(rules: [targeted], availableTags: ["工作"],
                                                     folder: "/Users/a", entryCount: 1),
                       .skipNoRules)
        var disabled = targeted
        disabled.isEnabled = false
        XCTAssertEqual(TagRuleAutoRunPolicy.decision(rules: [disabled], availableTags: ["工作"],
                                                     folder: "/tmp/a", entryCount: 5001),
                       .skipNoRules)
    }

    /// C1：超限提示按目录 ~10s 去重，count 是目录条目数，由注入 handler 接收。
    func testOversizedSkipNotifiesOncePerFolderWithinDedupeWindow() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var skipped: [(folder: String, count: Int)] = []
        let service = TagRuleService(runLog: TagRunLogStore(fileURL: Self.tempURL("runs")),
                                     store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { _ in [] },
                                     writeTags: { _, _ in .native },
                                     clock: { clock },
                                     skipNoticeInterval: 10,
                                     didSkip: { folder, count in skipped.append((folder, count)) })
        let entries = (0...5000).map {
            FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false)
        }

        service.handlePaneDidFinishLoading(path: "/tmp", entries: entries)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: entries)
        XCTAssertEqual(skipped.count, 1, "同目录 10s 内只能提示一次")
        XCTAssertEqual(skipped.first?.folder, "/tmp")
        XCTAssertEqual(skipped.first?.count, 5001)

        clock = clock.addingTimeInterval(11)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: entries)
        XCTAssertEqual(skipped.count, 2, "超过去重窗口应再次提示")
    }

    /// C1 默认出口：不注入 handler 时必须真正发 `.tagRulesDidSkip`（folder + count）。
    func testOversizedSkipPostsNotificationWithFolderAndCount() {
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        let service = TagRuleService(runLog: TagRunLogStore(fileURL: Self.tempURL("runs")),
                                     store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { _ in [] },
                                     writeTags: { _, _ in .native })
        let entries = (0...5000).map {
            FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false)
        }
        let notified = expectation(forNotification: .tagRulesDidSkip, object: nil) { note in
            note.userInfo?["folder"] as? String == "/tmp"
                && note.userInfo?["count"] as? Int == 5001
        }
        service.handlePaneDidFinishLoading(path: "/tmp", entries: entries)
        wait(for: [notified], timeout: 2)
    }

    // MARK: - Task 8 fix I3：运行/撤销后抑制自动运行

    func testAutoRunSuppressionPolicyWindow() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(TagRuleAutoRunPolicy.isSuppressed(lastActivity: nil, now: now))
        XCTAssertTrue(TagRuleAutoRunPolicy.isSuppressed(
            lastActivity: now.addingTimeInterval(-4.9), now: now))
        XCTAssertFalse(TagRuleAutoRunPolicy.isSuppressed(
            lastActivity: now.addingTimeInterval(-5), now: now))
    }

    /// 运行后 5s 内同目录再加载不得再跑；窗口过后恢复。
    func testAutoRunIsSuppressedAfterRunForSameFolder() {
        var clock = Date(timeIntervalSince1970: 2_000)
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var current: [String: Set<String>] = [:]
        var writes = 0
        let service = TagRuleService(runLog: log, store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         writes += 1
                                         current[path] = Set(tags)
                                         return .native
                                     },
                                     clock: { clock })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(writes, 1)
        current["/tmp/报表.png"] = []   // 让规则再次有活可干，才能暴露抑制是否生效
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(writes, 1, "运行后 5s 内不得再次自动运行")

        clock = clock.addingTimeInterval(6)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(writes, 2, "抑制窗口过后应恢复自动运行")
    }

    /// 撤销后同样要抑制：目录重载不得把用户刚撤销的标签贴回去。
    func testUndoSuppressesAutoRunForFolder() throws {
        var clock = Date(timeIntervalSince1970: 3_000)
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var current: [String: Set<String>] = [:]
        let service = TagRuleService(runLog: log, store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         current[path] = Set(tags)
                                         return .native
                                     },
                                     clock: { clock })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        let record = try XCTUnwrap(service.run(folder: "/tmp", entries: [entry], trigger: .manual))
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])

        clock = clock.addingTimeInterval(6)  // 已超出运行本身的抑制窗口
        XCTAssertEqual(service.undo(runID: record.id), .undone)
        XCTAssertEqual(current["/tmp/报表.png"], [])

        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(current["/tmp/报表.png"], [],
                       "撤销后 5s 内目录重载不得把标签贴回")
        XCTAssertEqual(log.records.count, 1)

        clock = clock.addingTimeInterval(6)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"], "抑制窗口过后应恢复自动运行")
        XCTAssertEqual(log.records.count, 2)
    }

    // MARK: - Task 9：超限提示抑制 / 在途撤销竞态

    /// 残留 1：运行/撤销后的抑制窗口内不得弹超限提示，
    /// 否则「已按规则更新 N 项 · 撤销」会被「目录过大」抢走。
    func testOversizedSkipHonorsSuppressionWindow() {
        var clock = Date(timeIntervalSince1970: 6_000)
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var current: [String: Set<String>] = [:]
        var skipped: [(folder: String, count: Int)] = []
        let service = TagRuleService(runLog: TagRunLogStore(fileURL: Self.tempURL("runs")),
                                     store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         current[path] = Set(tags)
                                         return .native
                                     },
                                     clock: { clock },
                                     didSkip: { folder, count in skipped.append((folder, count)) })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))
        let oversized = (0...5000).map {
            FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false)
        }

        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])

        clock = clock.addingTimeInterval(1)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: oversized)
        XCTAssertEqual(skipped.count, 0, "运行后的抑制窗口内不得提示超限")

        clock = clock.addingTimeInterval(6)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: oversized)
        XCTAssertEqual(skipped.count, 1, "抑制窗口过后超限提示应恢复")
    }

    /// 残留 1 的 UI 半边：已有可撤销 toast 时，超限提示必须排队，
    /// 不能覆盖正在显示的「已按规则更新 N 项 · 撤销」。
    func testSkipNoticeQueuesBehindActiveApplyToast() {
        var gate = TagRuleSkipNoticeGate()
        XCTAssertTrue(gate.receive(count: 6001, applyToastVisible: false))
        XCTAssertNil(gate.takePending())

        XCTAssertFalse(gate.receive(count: 7001, applyToastVisible: true))
        XCTAssertEqual(gate.pendingCount, 7001)
        XCTAssertFalse(gate.receive(count: 8001, applyToastVisible: true))
        XCTAssertEqual(gate.pendingCount, 8001, "连续超限事件只保留最新一条")

        XCTAssertEqual(gate.takePending(), 8001)
        XCTAssertNil(gate.pendingCount)
    }

    /// 残留 2：目录加载在撤销进行中通过预检、阻塞在运行锁上；
    /// 撤销结束记录活动后，锁内复查必须拦下这次自动运行。
    func testAutoRunRechecksSuppressionUnderLockWhileUndoIsInFlight() throws {
        var clock = Date(timeIntervalSince1970: 4_000)
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var current: [String: Set<String>] = [:]
        let dataLock = NSLock()
        let undoEnteredWrite = DispatchSemaphore(value: 0)
        let releaseUndo = DispatchSemaphore(value: 0)
        var blockNextWrite = false
        let service = TagRuleService(
            runLog: log, store: store,
            availableTags: { ["工作"] },
            readTags: { path in
                dataLock.lock(); defer { dataLock.unlock() }
                return current[path] ?? []
            },
            writeTags: { tags, path in
                var shouldBlock = false
                dataLock.lock()
                if blockNextWrite {
                    blockNextWrite = false
                    shouldBlock = true
                }
                dataLock.unlock()
                if shouldBlock {
                    undoEnteredWrite.signal()
                    releaseUndo.wait()
                }
                dataLock.lock()
                current[path] = Set(tags)
                dataLock.unlock()
                return .native
            },
            clock: { clock })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))
        let record = try XCTUnwrap(service.run(folder: "/tmp", entries: [entry], trigger: .manual))
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])
        clock = clock.addingTimeInterval(6)  // 手动运行自身的抑制窗口已过

        blockNextWrite = true
        let undoDone = expectation(description: "undo done")
        DispatchQueue.global(qos: .userInitiated).async {
            _ = service.undo(runID: record.id)
            undoDone.fulfill()
        }
        XCTAssertEqual(undoEnteredWrite.wait(timeout: .now() + 5), .success)

        let autoDone = expectation(description: "queued auto-run done")
        DispatchQueue.global(qos: .userInitiated).async {
            service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
            autoDone.fulfill()
        }
        // 让加载先通过锁外预检并排在锁上，再放行撤销。
        usleep(150_000)
        releaseUndo.signal()

        wait(for: [undoDone, autoDone], timeout: 5)
        XCTAssertEqual(current["/tmp/报表.png"], [], "撤销后在途加载不得把规则贴回")
        XCTAssertEqual(log.records.count, 1)
        XCTAssertEqual(log.records.first?.status, .undone)
    }



    @MainActor
    func testPluginSwitchAndStartupInstallationRespectDisabledTagRules() {
        let registry = FFPluginRegistry.shared
        let id = FFBuiltinPlugins.tagRulesID
        let previous = registry.isEnabled(id)
        defer { registry.setEnabled(previous, for: id) }
        registry.setEnabled(true, for: id)
        registry.setEnabled(false, for: id)
        XCTAssertFalse(TagRuleService.shared.isAutomationEnabled)
        XCTAssertTrue(FFPluginRegistry.disabledIDs.contains(id))
        // 模拟下次启动时尚未安装插件的服务初态。
        TagRuleService.shared.setAutomationEnabled(true)
        registry.installEnabledBuiltins()
        XCTAssertFalse(TagRuleService.shared.isAutomationEnabled)
        registry.setEnabled(true, for: id)
        XCTAssertTrue(TagRuleService.shared.isAutomationEnabled)
    }

    func testDisableCancelsQueueAndBlocksOnlyAutomaticTagging() throws {
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule())
        let png = FileEntry(path: "/tmp/A.png", name: "A.png", isDirectory: false,
                            size: 1, modificationDate: Date())
        var current: [String: Set<String>] = [:]
        var writes: [String] = []
        let service = TagRuleService(
            runLog: TagRunLogStore(fileURL: Self.tempURL("runs")), store: store,
            availableTags: { ["工作"] }, readTags: { current[$0] ?? [] },
            writeTags: { tags, path in
                writes.append(path)
                current[path] = Set(tags)
                return .native
            }, suppressionWindow: 0, autoRunDebounce: 30, beginWriteBatch: {}, endWriteBatch: {})

        service.scheduleAutoRun(path: "/tmp", entries: [png])
        XCTAssertEqual(service.pendingAutoRunCount, 1)
        service.setAutomationEnabled(false)
        service.scheduleAutoRun(path: "/tmp", entries: [png])
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [png])
        XCTAssertNil(service.run(folder: "/tmp", entries: [png], trigger: .auto))
        XCTAssertEqual(service.pendingAutoRunCount, 0)
        XCTAssertTrue(service.recentRuns.isEmpty)
        XCTAssertTrue(writes.isEmpty)

        let manual = try XCTUnwrap(service.run(folder: "/tmp", entries: [png], trigger: .manual))
        XCTAssertEqual(service.undo(runID: manual.id), .undone)
        XCTAssertEqual(writes, [png.path, png.path])
        service.setAutomationEnabled(true)
        let txt = FileEntry(path: "/tmp/B.txt", name: "B.txt", isDirectory: false,
                            size: 1, modificationDate: Date())
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [png, txt])
        XCTAssertEqual(writes, [png.path, png.path, png.path])
    }

    func testAutoRunCannotResumeOldBatchAfterDisableAndReenable() throws {
        var current: [String: Set<String>] = [:]
        var onWrite: (() -> Void)?
        let entries = ["A.png", "B.png"].map {
            FileEntry(path: "/tmp/" + $0, name: $0, isDirectory: false, size: 1, modificationDate: Date())
        }
        let service = TagRuleService(
            runLog: TagRunLogStore(fileURL: Self.tempURL("runs")),
            store: TagRuleStore(fileURL: Self.tempURL("rules")),
            availableTags: { ["工作"] }, readTags: { current[$0] ?? [] },
            writeTags: { tags, path in
                current[path] = Set(tags)
                onWrite?()
                return .native
            }, beginWriteBatch: {}, endWriteBatch: {})
        onWrite = { [weak service] in
            service?.setAutomationEnabled(false)
            service?.setAutomationEnabled(true)
        }
        let run = try XCTUnwrap(service.run(folder: "/tmp", entries: entries, trigger: .auto, rules: [rule()]))
        XCTAssertEqual(current.count, 1)
        XCTAssertEqual(run.changes.count, 1)
        XCTAssertEqual(run.status, .partial)
        onWrite = nil
        service.setAutomationEnabled(false)
        XCTAssertEqual(service.undo(runID: run.id), .undone)
        XCTAssertTrue(current.values.allSatisfy { $0.isEmpty })
    }

    func testHandlePaneDidFinishLoadingAppliesMatchingRulesOnly() {
        var clock = Date(timeIntervalSince1970: 7_000)
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        var current: [String: Set<String>] = [:]
        var skipped: [(folder: String, count: Int)] = []
        let service = TagRuleService(runLog: log, store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { current[$0] ?? [] },
                                     writeTags: { tags, path in
                                         current[path] = Set(tags)
                                         return .native
                                     },
                                     clock: { clock },
                                     didSkip: { folder, count in skipped.append((folder, count)) })
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        let applied = expectation(forNotification: .tagRulesDidApply, object: nil) { note in
            note.userInfo?["folder"] as? String == "/tmp"
        }
        service.handlePaneDidFinishLoading(path: "/tmp", entries: [entry])
        wait(for: [applied], timeout: 2)
        XCTAssertEqual(log.records.count, 1)
        XCTAssertEqual(current["/tmp/报表.png"], ["工作"])

        var applyCount = 0
        let token = NotificationCenter.default.addObserver(
            forName: .tagRulesDidApply, object: nil, queue: nil) { _ in applyCount += 1 }
        service.handlePaneDidFinishLoading(path: "/Users/a", entries: [entry])
        XCTAssertEqual(applyCount, 0, "无关目录不得运行规则")
        XCTAssertEqual(log.records.count, 1)
        NotificationCenter.default.removeObserver(token)

        let oversized = (0...5000).map {
            FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false)
        }
        // 运行后的抑制窗口内超限提示被抑制，窗口过后才允许提示。
        clock = clock.addingTimeInterval(6)
        service.handlePaneDidFinishLoading(path: "/tmp", entries: oversized)
        XCTAssertEqual(skipped.count, 1)
        XCTAssertEqual(skipped.first?.count, 5001)
        XCTAssertEqual(log.records.count, 1, "超限目录不得写入运行记录")
    }

    /// C2 逃生口：手动运行不受自动运行的 5000 项上限约束。
    func testManualRunBypassesAutoEntryCap() {
        let log = TagRunLogStore(fileURL: Self.tempURL("runs"))
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作"))
        let service = TagRuleService(runLog: log, store: store,
                                     availableTags: { ["工作"] },
                                     readTags: { _ in [] },
                                     writeTags: { _, _ in .native })
        let entries = (0...5000).map {
            FileEntry(path: "/tmp/f\($0).png", name: "f\($0).png", isDirectory: false)
        }
        let record = service.run(folder: "/tmp", entries: entries, trigger: .manual)
        XCTAssertEqual(record?.changes.count, 5001)
        XCTAssertEqual(record?.trigger, .manual)
    }

    // MARK: - Task 8 fix I4：新建规则预选当前标签

    func testNewRuleDraftPreselectsCurrentTagOnlyForNewRules() {
        XCTAssertEqual(TagRuleDraft(rule: nil, preselectedTag: "重要").tagName, "重要")
        XCTAssertEqual(TagRuleDraft(rule: nil).tagName, "")
        XCTAssertEqual(TagRuleDraft.tagIndex(for: "重要", in: ["工作", "重要"]), 1)
        XCTAssertNil(TagRuleDraft.tagIndex(for: "工作", in: ["重要"]))

        // 编辑既有规则时保留规则自己的标签，不能被当前标签覆盖。
        let existing = rule(tag: "工作")
        XCTAssertEqual(TagRuleDraft(rule: existing, preselectedTag: "重要").tagName, "工作")
    }

    // MARK: - Task 8 fix I6 / I7：预览上限文案 / 撤销终态

    func testOversizedPreviewNoticeReusesCapWording() {
        XCTAssertEqual(TagRuleAutoRunText.skipNotice(6000),
                       "目录过大（6000 项），已跳过自动规则")
        XCTAssertEqual(TagRulePreviewText.tooLargeNotice(count: 6000),
                       "目录过大（6000 项），预览已跳过（上限 5000 项）")
    }

    func testUndoneStatusKeepsSkippedCountAndDisablesUndo() {
        let skipped = TagRunRecord(id: UUID(), startedAt: Date(), folder: "/tmp",
                                   trigger: .manual, changes: [], status: .undone, conflicts: 2)
        XCTAssertEqual(FFTagRunRowView.statusText(skipped), "已撤销（跳过 2 项）")
        XCTAssertEqual(FFTagRunRowView.statusText(TagRunRecord(
            id: UUID(), startedAt: Date(), folder: "/tmp", trigger: .manual,
            changes: [], status: .undone, conflicts: 0)), "已撤销")
        XCTAssertEqual(FFTagRunRowView.statusText(TagRunRecord(
            id: UUID(), startedAt: Date(), folder: "/tmp", trigger: .manual,
            changes: [], status: .partial, conflicts: 1)), "部分成功")

        let row = FFTagRunRowView(run: skipped)
        var buttons: [NSButton] = []
        func walk(_ view: NSView) {
            if let button = view as? NSButton { buttons.append(button) }
            view.subviews.forEach(walk)
        }
        walk(row)
        let undo = buttons.first { $0.title == "撤销" }
        XCTAssertEqual(undo?.isEnabled, false, "已撤销的运行不得再次撤销")
    }

    // MARK: - Task 8 fix C2：立即运行按钮

    func testRulesSummaryRunButtonRequiresInjectedContext() {
        let summary = FFTagRulesSummaryView()
        XCTAssertFalse(summary.isRunNowEnabledForTesting, "无上下文时按钮必须置灰")

        summary.runContextProvider = {
            TagRulesRunContext(folder: "/tmp", entries: [])
        }
        XCTAssertTrue(summary.isRunNowEnabledForTesting)

        summary.runContextProvider = { nil }
        XCTAssertFalse(summary.isRunNowEnabledForTesting)
    }

    // MARK: - B3 final review fixes（I2 / I7）

    /// I2：在途合并状态机——同目录运行中再来事件只记 trailing，
    /// 结束补跑一次；没有 trailing 时不重复运行。
    func testAutoRunCoalescerQueuesTrailingRunWhileInFlight() {
        var coalescer = TagRuleAutoRunCoalescer()
        XCTAssertEqual(coalescer.begin(folder: "/tmp"), .start)
        XCTAssertEqual(coalescer.begin(folder: "/tmp"), .queued)
        XCTAssertEqual(coalescer.begin(folder: "/other"), .start, "不同目录互不阻塞")
        XCTAssertTrue(coalescer.finish(folder: "/tmp"), "在途期间的新事件应补跑一次")
        XCTAssertFalse(coalescer.finish(folder: "/tmp"))
        XCTAssertEqual(coalescer.begin(folder: "/tmp"), .start, "补跑后恢复可运行")
    }

    /// I2：观察者入口按目录 trailing 防抖——连续加载只保留最新一条，
    /// 1 个防抖窗口后只真正运行一次。
    func testScheduleAutoRunDebouncesRapidPaneLoads() {
        let store = TagRuleStore(fileURL: Self.tempURL("rules"))
        store.add(rule(name: "PNG", tag: "工作", targets: ["/tmp"]))
        let dataLock = NSLock()
        var writes = 0
        let service = TagRuleService(
            runLog: TagRunLogStore(fileURL: Self.tempURL("runs")),
            store: store,
            availableTags: { ["工作"] },
            readTags: { _ in [] },
            writeTags: { _, _ in
                dataLock.lock(); writes += 1; dataLock.unlock()
                return .native
            },
            autoRunDebounce: 0.05)
        let entry = FileEntry(path: "/tmp/报表.png", name: "报表.png", isDirectory: false,
                              size: 100, modificationDate: Date(timeIntervalSince1970: 1_700_000_000))

        let applied = expectation(forNotification: .tagRulesDidApply, object: nil)
        service.scheduleAutoRun(path: "/tmp", entries: [entry],
                                rules: store.rules, availableTags: ["工作"])
        service.scheduleAutoRun(path: "/tmp", entries: [entry],
                                rules: store.rules, availableTags: ["工作"])
        XCTAssertEqual(service.pendingAutoRunCount, 1, "同目录连续加载只保留一条待运行")
        wait(for: [applied], timeout: 2)
        usleep(150_000)
        dataLock.lock()
        let count = writes
        dataLock.unlock()
        XCTAssertEqual(count, 1, "防抖后只运行一次")
        XCTAssertEqual(service.pendingAutoRunCount, 0)
    }
}
