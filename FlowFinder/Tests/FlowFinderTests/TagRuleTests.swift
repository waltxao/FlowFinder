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
        XCTAssertEqual(service.undo(runID: run.id), .undone)
        XCTAssertEqual(current["/tmp/a.txt"], [])

        log.append(run)
        current["/tmp/a.txt"] = []
        if case .partial(let skipped) = service.undo(runID: run.id) {
            XCTAssertEqual(skipped.map(\.path), ["/tmp/a.txt"])
        } else {
            XCTFail("应部分撤销")
        }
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
}
