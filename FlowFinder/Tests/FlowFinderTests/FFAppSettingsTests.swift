import XCTest
@testable import FlowFinder

@MainActor
final class FFCoreReliabilityTests: XCTestCase {
    func testFolderUndoNeverDeletesNewChildrenOrReplacement() throws {
        let root = try scratch()
        let directory = root.appendingPathComponent("folder")
        let folder = try FFCreatedFolder(path: directory.path)
        let replay = FFMoveReplay([])
        let later = directory.appendingPathComponent("created-later")
        try Data([9]).write(to: later)
        XCTAssertFalse(folder.replay(replay, undo: true).isEmpty)
        XCTAssertEqual(try Data(contentsOf: later), Data([9]))
        try FileManager.default.removeItem(at: later)
        XCTAssertTrue(folder.replay(replay, undo: true).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertTrue(folder.replay(replay, undo: false).isEmpty)
        try FileManager.default.moveItem(at: directory, to: root.appendingPathComponent("old"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertFalse(folder.replay(replay, undo: true).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }

    func testPartialMoveReceiptAndUndoCollision() throws {
        let root = try scratch()
        let folder = root.appendingPathComponent("moved")
        let input = root.appendingPathComponent("input")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data([1]).write(to: input)
        let missing = root.appendingPathComponent("missing")
        let receipt = FFTransferReport()
        let count = try CoreBridge.shared.parallelMove(srcs: [missing.path, input.path],
                                                       dstDir: folder.path, report: receipt)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(receipt.completed, [input.path])
        XCTAssertTrue(receipt.failure.contains("missing"))
        let moved = folder.appendingPathComponent("input")
        let replay = FFMoveReplay([(src: input.path, dst: moved.path)])
        try Data([2]).write(to: input)
        XCTAssertEqual(replay.perform(undo: true).count, 1)
        XCTAssertTrue(replay.pairs.isEmpty)
        XCTAssertTrue(replay.perform(undo: false).isEmpty)
        XCTAssertEqual(try Data(contentsOf: input), Data([2]))
        XCTAssertEqual(try Data(contentsOf: moved), Data([1]))
        XCTAssertThrowsError(try CoreBridge.shared.copyFile(src: missing.path, dst: input.path)) {
            XCTAssertTrue($0.localizedDescription.contains("copy_file failed"))
        }
        XCTAssertEqual(try CoreBridge.shared.parallelCopy(srcs: [], dstDir: folder.path, report: receipt), 0)
        XCTAssertTrue(receipt.failure.isEmpty && receipt.completed.isEmpty)
    }

    func testSameBatchNamesAreReservedBeforeAnyWrites() throws {
        let root = try scratch()
        let paths = ["/one/a.txt", "/two/a.txt", "/three/a 副本.txt"]
        let plan = ConflictResolver.resolveConflicts(srcPaths: paths, destDir: root.path, window: nil)
        XCTAssertEqual(plan.normalSrcs, [paths[0], paths[2]])
        XCTAssertEqual(plan.keepBoth.first?.dstName, "a 副本 2.txt")
    }

    func testRecursiveSearchFollowedBySameTermInOtherRoot() throws {
        let a = try scratch(), b = try scratch()
        for dir in [a, b] {
            let child = dir.appendingPathComponent("sub")
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
            try Data([1]).write(to: child.appendingPathComponent("needle"))
        }
        let vm = PaneViewModel(path: a.path)
        vm.setSearchScope(.recursive)
        vm.setSearchQuery("needle")
        vm.navigate(to: b.path)
        vm.setSearchQuery("needle")
        let expected = b.appendingPathComponent("sub/needle").path
        XCTAssertTrue(waitFor { vm.files.contains { $0.path == expected } })
        XCTAssertEqual(vm.files.map(\.path), [expected])
        vm.setSearchQuery("")
        XCTAssertTrue(vm.files.allSatisfy { $0.isDirectory })
    }

    private func scratch() throws -> URL {
        let url = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func waitFor(_ check: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(8)
        while !check() && Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return check()
    }

    func testConcurrentReportsKeepTheirOwnErrorPaths() throws {
        let dir = try scratch()
        DispatchQueue.concurrentPerform(iterations: 8) { i in
            let missing = dir.appendingPathComponent("missing-\(i).txt").path
            let report = FFTransferReport()
            do {
                let count = try CoreBridge.shared.parallelCopy(srcs: [missing], dstDir: dir.path, report: report)
                XCTAssertEqual(count, 0)
                XCTAssertTrue(report.completed.isEmpty)
                XCTAssertTrue(report.failure.contains(missing), report.failure)
            } catch {
                XCTFail("Expected a per-source error, got \(error)")
            }
        }
    }

    func testChangedSortDuringLoadWins() throws {
        let dir = try scratch()
        for n in 0..<100 {
            try Data(repeating: 1, count: n).write(to: dir.appendingPathComponent(String(format: "%04d", n)))
        }
        let vm = PaneViewModel(path: dir.path)
        vm.setSortField(.size, ascending: false)
        XCTAssertTrue(waitFor { !vm.isLoading && vm.files.count == 100 })
        XCTAssertEqual(vm.files.map(\.size), (0..<100).reversed().map { UInt64($0) })
    }

    func testEqualSortKeysKeepOrderInBothDirections() {
        let files = ["a", "b", "c"].map {
            FileEntry(path: "/\($0)/same.txt", name: "same.txt", isDirectory: false, size: 12, modificationDate: .distantPast)
        }
        for field in SortField.allCases {
            for ascending in [false, true] {
                XCTAssertFalse(FFSortPolicy.isOrderedBefore(files[0], files[1], field: field,
                                                           ascending: ascending, folderFirst: true))
                XCTAssertEqual(FFSortPolicy.sorted(files, field: field, ascending: ascending,
                                                   folderFirst: true).map(\.path), files.map(\.path))
            }
        }
    }

    func testSelectionBeyondFirstPage() throws {
        let root = try scratch()
        for n in 0...512 {
            try Data().write(to: root.appendingPathComponent(String(format: "item%04d", n)))
        }
        let vm = PaneViewModel()
        let target = root.appendingPathComponent("item0512").path
        vm.navigate(to: root.path, selecting: target)
        XCTAssertTrue(waitFor { !vm.isLoading && vm.files.count == 513 })
        XCTAssertEqual(vm.selectedFiles.map(\.path), [target])
    }

    func testSameDirectoryResetsFilterAndFailedNavigationClearsPreviousRows() throws {
        let root = try scratch()
        for name in ["one", "two"] { try Data().write(to: root.appendingPathComponent(name)) }
        let vm = PaneViewModel(path: root.path)
        XCTAssertTrue(waitFor { !vm.isLoading && vm.files.count == 2 })
        vm.setSearchQuery("one")
        XCTAssertEqual(vm.files.count, 1)
        vm.navigate(to: root.path)
        XCTAssertEqual(vm.files.count, 2)
        vm.navigate(to: root.appendingPathComponent("missing").path)
        XCTAssertTrue(waitFor { !vm.isLoading && vm.error != nil })
        vm.setSearchQuery("")
        XCTAssertTrue(vm.files.isEmpty)
        XCTAssertTrue(vm.unfilteredFiles.isEmpty)
    }
}


/// 批次 1：设置读取与策略纯函数。
/// 每个设置都用注入的 UserDefaults 断言默认值与生效值，避免污染真实偏好。
final class FFAppSettingsTests: XCTestCase {

    private let suiteName = "FFAppSettingsTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: - 拖拽默认行为

    func testDragBehaviorDefaultsToFinder() {
        XCTAssertEqual(FFAppSettings.dragBehavior(defaults: defaults), .finder)
        // 访达语义：同盘移动、跨盘复制，⌘ 反转
        XCTAssertTrue(FFDragBehaviorPolicy.shouldMove(behavior: .finder, commandPressed: false, sameVolume: true))
        XCTAssertFalse(FFDragBehaviorPolicy.shouldMove(behavior: .finder, commandPressed: false, sameVolume: false))
        XCTAssertFalse(FFDragBehaviorPolicy.shouldMove(behavior: .finder, commandPressed: true, sameVolume: true))
        XCTAssertTrue(FFDragBehaviorPolicy.shouldMove(behavior: .finder, commandPressed: true, sameVolume: false))
    }

    func testDragBehaviorAlwaysCopyAndAlwaysMoveInvertWithCommand() {
        XCTAssertFalse(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysCopy, commandPressed: false, sameVolume: true))
        XCTAssertFalse(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysCopy, commandPressed: false, sameVolume: false))
        XCTAssertTrue(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysCopy, commandPressed: true, sameVolume: true))

        XCTAssertTrue(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysMove, commandPressed: false, sameVolume: true))
        XCTAssertTrue(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysMove, commandPressed: false, sameVolume: false))
        XCTAssertFalse(FFDragBehaviorPolicy.shouldMove(behavior: .alwaysMove, commandPressed: true, sameVolume: true))
    }

    /// 旧版把「默认操作行为」存成 Int（0/1），必须安全回退到跟随访达
    func testLegacyIntegerBehaviorFallsBackToFinder() {
        defaults.set(1, forKey: FFUserDefaultsKeys.defaultFileBehavior)
        XCTAssertEqual(FFAppSettings.dragBehavior(defaults: defaults), .finder)

        defaults.set("alwaysMove", forKey: FFUserDefaultsKeys.defaultFileBehavior)
        XCTAssertEqual(FFAppSettings.dragBehavior(defaults: defaults), .alwaysMove)
    }

    // MARK: - 排序与选中

    func testFolderFirstSortDefaultsOnAndCanBeDisabled() {
        XCTAssertTrue(FFAppSettings.folderFirstSort(defaults: defaults))
        defaults.set(false, forKey: FFUserDefaultsKeys.folderFirstSort)
        XCTAssertFalse(FFAppSettings.folderFirstSort(defaults: defaults))
    }

    /// 批量入口 `FFSortPolicy.sorted` 必须与逐条 `isOrderedBefore` 的结果逐位相同。
    /// 批量入口只是把比较键预计算一次（5,000 项 65ms → 25ms），排序语义不能有任何偏移。
    func testBatchSortedMatchesSingleComparisonForEveryField() {
        let entries = [
            FileEntry(path: "/tmp/b", name: "b", isDirectory: false, size: 30, modificationDate: Date(timeIntervalSince1970: 300)),
            FileEntry(path: "/tmp/A", name: "A", isDirectory: false, size: 10, modificationDate: Date(timeIntervalSince1970: 100)),
            FileEntry(path: "/tmp/dir", name: "dir", isDirectory: true, size: 0, modificationDate: Date(timeIntervalSince1970: 200)),
            FileEntry(path: "/tmp/c.txt", name: "c.txt", isDirectory: false, size: 20, modificationDate: Date(timeIntervalSince1970: 400)),
            FileEntry(path: "/tmp/a.md", name: "a.md", isDirectory: false, size: 10, modificationDate: Date(timeIntervalSince1970: 50)),
        ]
        for field in [SortField.name, .modifiedAt, .type, .size] {
            for ascending in [true, false] {
                for folderFirst in [true, false] {
                    let legacy = entries.sorted {
                        FFSortPolicy.isOrderedBefore($0, $1, field: field,
                                                     ascending: ascending, folderFirst: folderFirst)
                    }
                    let batched = FFSortPolicy.sorted(entries, field: field,
                                                      ascending: ascending, folderFirst: folderFirst)
                    XCTAssertEqual(batched.map { $0.path }, legacy.map { $0.path },
                                   "field=\(field) ascending=\(ascending) folderFirst=\(folderFirst) 批量入口必须与逐条比较等价")
                }
            }
        }
    }

    /// 批量入口在小样本上不得改变元素个数（空数组 / 单元素直通）。
    func testBatchSortedHandlesDegenerateInput() {
        XCTAssertTrue(FFSortPolicy.sorted([], field: .name, ascending: true, folderFirst: true).isEmpty)
        let one = [FileEntry(path: "/tmp/only", name: "only", isDirectory: false)]
        XCTAssertEqual(FFSortPolicy.sorted(one, field: .name, ascending: false, folderFirst: true).map { $0.path },
                       ["/tmp/only"])
    }

    /// 批量排序入口在 5,000 项量级不得出现「每次比较都重新分配键」的退化。
    /// 阈值取 1,500ms 是刻意放宽的（实测 ~23ms，逐条比较 ~65ms）：本断言只拦
    /// 数量级回退（例如有人把预计算键改回闭包里现算），不做微秒级计时比对。
    func testBatchSortedHandlesFiveThousandEntriesInLinearishTime() {
        let entries = (0..<5000).map { index in
            FileEntry(path: "/tmp/item_\(index).txt",
                      name: String(format: "item_%05d.txt", index),
                      isDirectory: index % 7 == 0,
                      size: UInt64(index),
                      modificationDate: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        let started = Date()
        let sorted = FFSortPolicy.sorted(entries, field: .name, ascending: true, folderFirst: true)
        let elapsedMs = Date().timeIntervalSince(started) * 1000
        XCTAssertEqual(sorted.count, entries.count)
        XCTAssertLessThan(elapsedMs, 1500, "5,000 项批量排序实测约 23ms，出现数量级回退必须拦下（实测 \(elapsedMs)ms）")
        // 文件夹优先：前 715 项（5000/7 向上取整）必须是目录。
        XCTAssertTrue(sorted.prefix(715).allSatisfy { $0.isDirectory })
        XCTAssertFalse(sorted.dropFirst(715).contains { $0.isDirectory })
    }

    func testSortPolicyRespectsFolderFirstToggle() {
        let folder = FileEntry(path: "/tmp/z", name: "z", isDirectory: true)
        let file = FileEntry(path: "/tmp/a", name: "a", isDirectory: false)
        XCTAssertTrue(FFSortPolicy.isOrderedBefore(folder, file, field: .name,
                                                   ascending: true, folderFirst: true))
        XCTAssertFalse(FFSortPolicy.isOrderedBefore(folder, file, field: .name,
                                                    ascending: true, folderFirst: false))
    }

    func testSelectionRestoreKeepsExistingPathsInPreviousOrder() {
        XCTAssertEqual(FFSelectionRestore.pathsToRestore(previous: ["/a", "/b", "/c"],
                                                         available: ["/c", "/a"]),
                       ["/a", "/c"])
        XCTAssertEqual(FFSelectionRestore.pathsToRestore(previous: ["/a"], available: []), [])
    }

    func testKeepSelectionPositionDefaultsOff() {
        XCTAssertFalse(FFAppSettings.keepSelectionPosition(defaults: defaults))
        defaults.set(true, forKey: FFUserDefaultsKeys.keepSelectionPosition)
        XCTAssertTrue(FFAppSettings.keepSelectionPosition(defaults: defaults))
    }

    // MARK: - 移动确认 / 更新 / SMB

    func testMoveConfirmationDefaultsOffAndReadsSwitch() {
        XCTAssertFalse(FFAppSettings.confirmMove(defaults: defaults))
        defaults.set(true, forKey: FFUserDefaultsKeys.confirmFileOperations)
        XCTAssertTrue(FFAppSettings.confirmMove(defaults: defaults))
    }

    func testUpdateCheckDefaultsOnAndSMBDefaults() {
        XCTAssertTrue(FFAppSettings.checkUpdateOnStartup(defaults: defaults))
        XCTAssertEqual(FFAppSettings.smbDomain(defaults: defaults), "")
        XCTAssertFalse(FFAppSettings.smbAutoReconnect(defaults: defaults))
    }

    /// 移动确认只拦移动，不拦复制；文案带项目数与目标目录名
    func testMoveConfirmationGateAndMessage() {
        XCTAssertFalse(MoveConfirmation.shouldAsk(enabled: false, isMove: true))
        XCTAssertFalse(MoveConfirmation.shouldAsk(enabled: true, isMove: false))
        XCTAssertTrue(MoveConfirmation.shouldAsk(enabled: true, isMove: true))
        XCTAssertEqual(MoveConfirmation.message(count: 3, destinationName: "归档"),
                       "将 3 个项目移动到「归档」？可用 ⌘Z 撤销。")
    }

    // MARK: - 更新判定（B1-04）

    func testUpdateDecisionPrefersFullVersionStamp() {
        // 完整版本戳：只比较构建号
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "v0.8.0-26102301", releaseTag: "v0.8.0"),
                       .updateAvailable(remoteVersion: "0.8.0-26102301"))
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "v0.8.0-26102202", releaseTag: "v0.8.0"),
                       .upToDate)
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "v0.8.0-26102101", releaseTag: "v0.8.0"),
                       .upToDate)
    }

    func testUpdateDecisionFallsBackToMarketingVersion() {
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "v0.8.1 稳定性更新", releaseTag: "v0.8.1"),
                       .updateAvailable(remoteVersion: "0.8.1"))
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "v0.7.9-b1", releaseTag: "v0.7.9-b1"),
                       .upToDate)
    }

    func testUpdateDecisionUnknownWhenNoVersionFound() {
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.0", localBuild: "26102202",
                                                 releaseText: "Nightly build", releaseTag: "nightly"),
                       .unknown)
    }

    // MARK: - SMB（B1-07 / B1-08）

    func testSMBURLIncludesDomainAndCredentials() {
        XCTAssertEqual(FFSMBURL.build(server: "server.local", port: "445", share: "Team",
                                      user: "alice", password: "secret", domain: "WORKGROUP")?.absoluteString,
                       "smb://WORKGROUP;alice:secret@server.local:445/Team")
        XCTAssertEqual(FFSMBURL.build(server: "server.local", user: "alice")?.absoluteString,
                       "smb://alice@server.local")
        XCTAssertNil(FFSMBURL.build(server: ""))
    }

    func testSMBConnectionStoreRoundTripAndDedupe() {
        let d = defaults!
        let a = FFSavedSMBConnection(url: "smb://a", mountPoint: "/Volumes/A", volumeName: "A")
        let b = FFSavedSMBConnection(url: "smb://b", mountPoint: "/Volumes/B", volumeName: "B")
        FFSMBConnectionStore.save(a, defaults: d)
        FFSMBConnectionStore.save(b, defaults: d)
        FFSMBConnectionStore.save(a, defaults: d)
        XCTAssertEqual(FFSMBConnectionStore.load(defaults: d), [b, a])

        FFSMBConnectionStore.remove(url: "smb://b", defaults: d)
        XCTAssertEqual(FFSMBConnectionStore.load(defaults: d), [a])
    }

    func testActivePaneRestoreHonorsSinglePane() {
        XCTAssertEqual(FFStartupPath.activePane(from: "right", singlePane: false), .right)
        XCTAssertEqual(FFStartupPath.activePane(from: "left", singlePane: false), .left)
        XCTAssertNil(FFStartupPath.activePane(from: "right", singlePane: true))
        XCTAssertNil(FFStartupPath.activePane(from: "bogus", singlePane: false))
    }

    func testSMBStatusTexts() {
        XCTAssertEqual(FFSMBStatusText.reconnecting(volume: "Team", attempt: 2, max: 3),
                       "正在重连「Team」（2/3）")
        XCTAssertEqual(FFSMBStatusText.reconnected(volume: "Team"), "「Team」已重新连接")
        XCTAssertEqual(FFSMBStatusText.failed(volume: "Team"), "「Team」重连失败")
    }

    // MARK: - P0-4：SMB 密码只进钥匙串

    func testSMBURLCredentialParsingAndSanitizing() {
        guard let url = FFSMBURL.build(server: "server.local", port: "445", share: "Team Docs",
                                       user: "alice", password: "p@ss:word/密", domain: "WORKGROUP"),
              let parsed = FFSMBURL.parse(url.absoluteString) else {
            return XCTFail("SMB URL 应可构造并解析")
        }
        XCTAssertEqual(parsed.user, "alice")
        XCTAssertEqual(parsed.password, "p@ss:word/密")
        XCTAssertEqual(parsed.host, "server.local")
        XCTAssertEqual(parsed.share, "Team Docs")
        XCTAssertEqual(parsed.credentialAccount, "alice@server.local/Team Docs")
        let expectedSanitized = FFSMBURL.build(server: "server.local", port: "445", share: "Team Docs",
                                               user: "alice", password: "", domain: "WORKGROUP")?.absoluteString
        XCTAssertEqual(parsed.sanitizedURL, expectedSanitized)
        XCTAssertFalse(parsed.sanitizedURL.contains("p@ss"))
        XCTAssertFalse(parsed.sanitizedURL.contains("p%40ss"))
        // 挂载时临时把钥匙串密码编码回 URL，可与原始带密码串完全还原
        XCTAssertEqual(FFSMBURL.injecting(password: "p@ss:word/密", into: parsed.sanitizedURL), url.absoluteString)
        // 无 userinfo 的普通 SMB URL 不误判
        let plain = FFSMBURL.parse("smb://192.168.1.20:445/Public")
        XCTAssertEqual(plain?.user, "")
        XCTAssertNil(plain?.password)
        XCTAssertEqual(plain?.host, "192.168.1.20")
        XCTAssertEqual(plain?.share, "Public")
        XCTAssertEqual(plain?.sanitizedURL, "smb://192.168.1.20:445/Public")
    }

    func testSMBConnectionStoreNeverPersistsPassword() {
        let fake = FFSMBTestCredentialStore()
        guard let rawURL = FFSMBURL.build(server: "nas.local", port: "445", share: "Team",
                                          user: "alice", password: "TopSecret123", domain: "WORKGROUP")?.absoluteString else {
            return XCTFail("SMB URL 应可构造")
        }
        let conn = FFSavedSMBConnection(url: rawURL, mountPoint: "/Volumes/Team", volumeName: "Team")
        FFSMBConnectionStore.save(conn, defaults: defaults, credentials: fake)

        let stored = FFSMBConnectionStore.load(defaults: defaults, credentials: fake)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].url, "smb://WORKGROUP;alice@nas.local:445/Team")
        XCTAssertFalse(stored[0].url.contains("TopSecret123"))

        // UserDefaults 里序列化后的原始字节不得出现明文密码，也不得有 password 字段
        guard let data = defaults.data(forKey: FFSMBConnectionStore.storageKey),
              let json = String(data: data, encoding: .utf8) else {
            return XCTFail("UserDefaults 应存在序列化列表")
        }
        XCTAssertFalse(json.contains("TopSecret123"), "UserDefaults 序列化输出不得包含明文密码")
        XCTAssertFalse(json.contains("password"), "持久化结构不得包含密码字段")
        XCTAssertEqual(fake.saved["alice@nas.local/Team"], "TopSecret123", "密码应存入独立凭据存储")

        // 只在真正挂载时临时取回密码并拼进本次挂载 URL
        XCTAssertEqual(FFSMBConnectionStore.mountURLString(for: stored[0], credentials: fake), rawURL)

        // 移除保存的连接时同步清理钥匙串条目
        FFSMBConnectionStore.remove(url: stored[0].url, defaults: defaults, credentials: fake)
        XCTAssertNil(fake.saved["alice@nas.local/Team"])
        XCTAssertTrue(FFSMBConnectionStore.load(defaults: defaults, credentials: fake).isEmpty)
    }

    func testSMBLegacyPlaintextPreferencesAreMigratedToKeychainAndCleared() {
        let fake = FFSMBTestCredentialStore()
        let legacyURL = "smb://WORKGROUP;alice:LegacySecret@nas.local:445/Team"
        let legacy = [FFSavedSMBConnection(url: legacyURL, mountPoint: "/Volumes/Team", volumeName: "Team")]
        guard let legacyData = try? JSONEncoder().encode(legacy) else { return XCTFail("编码失败") }
        defaults.set(legacyData, forKey: FFSMBConnectionStore.storageKey)
        XCTAssertTrue((String(data: legacyData, encoding: .utf8) ?? "").contains("LegacySecret"))

        let loaded = FFSMBConnectionStore.load(defaults: defaults, credentials: fake)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].url, "smb://WORKGROUP;alice@nas.local:445/Team")
        XCTAssertEqual(loaded[0].mountPoint, "/Volumes/Team")
        XCTAssertEqual(fake.saved["alice@nas.local/Team"], "LegacySecret", "遗留明文密码应迁移进钥匙串")

        guard let afterData = defaults.data(forKey: FFSMBConnectionStore.storageKey),
              let afterJSON = String(data: afterData, encoding: .utf8) else {
            return XCTFail("迁移后 UserDefaults 应有列表")
        }
        XCTAssertFalse(afterJSON.contains("LegacySecret"), "遗留明文密码必须从 UserDefaults 清除")
        // 再次加载保持幂等、不再重复写凭据
        fake.saved.removeAll()
        let second = FFSMBConnectionStore.load(defaults: defaults, credentials: fake)
        XCTAssertEqual(second, loaded)
        XCTAssertTrue(fake.saved.isEmpty)
    }
}

/// P0-4 单测用内存凭据存储：不触碰真实登录钥匙串。
private final class FFSMBTestCredentialStore: FFSMBCredentialStoring {
    var saved: [String: String] = [:]
    func save(password: String, account: String) -> Bool {
        saved[account] = password
        return true
    }
    func load(account: String) -> String? { saved[account] }
    func delete(account: String) { saved.removeValue(forKey: account) }
}
