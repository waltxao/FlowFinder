import XCTest
@testable import FlowFinder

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
        XCTAssertEqual(parsed.credentialAccount, "v2:" + parsed.sanitizedURL)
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
        XCTAssertEqual(fake.saved["v2:" + stored[0].url], "TopSecret123", "密码应存入独立凭据存储")

        // 只在真正挂载时临时取回密码并拼进本次挂载 URL
        XCTAssertEqual(FFSMBConnectionStore.mountURLString(for: stored[0], credentials: fake), rawURL)

        // 移除保存的连接时同步清理钥匙串条目
        FFSMBConnectionStore.remove(url: stored[0].url, defaults: defaults, credentials: fake)
        XCTAssertNil(fake.saved["v2:" + stored[0].url])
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
        XCTAssertEqual(fake.saved["v2:" + loaded[0].url], "LegacySecret", "遗留明文密码应迁移进钥匙串")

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

@MainActor
final class FFAuditRegressionTests: XCTestCase {
    private func temporary() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testNoOverwriteAfterExternalSave() throws {
        let path = try temporary().appendingPathComponent("file.txt")
        try Data("a".utf8).write(to: path)
        let original = try XCTUnwrap(FFDocumentVersion(path))
        let next = try original.save("b", to: path)
        try Data("c".utf8).write(to: path)
        XCTAssertThrowsError(try next.save("draft", to: path))
        XCTAssertEqual(try Data(contentsOf: path), Data("c".utf8))
    }

    func testReplacedDropSourceAndConcurrentAdd() throws {
        let dir = try temporary()
        let file = dir.appendingPathComponent("test")
        try Data([1]).write(to: file)
        let store = FFDropStackStore(items: [FFDropStackItem(path: file.path)])
        let snapshot = try XCTUnwrap(store.beginTransfer())
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("old"))
        try Data([2]).write(to: file)
        let result = store.flush(into: dir.appendingPathComponent("dst").path, mover: { _,_ in
            XCTFail("must not move replacement")
            return nil
        })
        XCTAssertEqual(result.failures.count, 1)
        _ = store.add(FFDropStackItem(path: file.path))
        store.finishTransfer(snapshot, result: result)
        XCTAssertNotEqual(store.items.first?.id, snapshot.first?.id)
    }

    func testCorruptCardSetsAreProtected() throws {
        let path = try temporary().appendingPathComponent("sets.json")
        let original = Data("invalid".utf8)
        try original.write(to: path)
        let store = FFSavedCardSetStore(fileURL: path)
        XCTAssertNil(store.add(name: "test", cards: [.init(kind: "folder", path: "/tmp")]))
        XCTAssertTrue(store.sets.isEmpty)
        XCTAssertEqual(try Data(contentsOf: path), original)
    }

    func testReleaseNotesCannotUpgradeApp() {
        XCTAssertEqual(FFUpdateDecision.evaluate(localMarketing: "0.8.1", localBuild: "1",
            releaseText: "依赖 2.4.1", releaseTag: "v0.8.1"), .upToDate)
    }

    func testSMBAccountsAndRenamePlan() {
        let ids = ["A;u@host:445", "B;u@host:445", "B;u@host:446"].compactMap {
            FFSMBURL.parse("smb://" + $0 + "/share")?.credentialAccount
        }
        XCTAssertEqual(Set(ids).count, 3)
        let diff = FFOrganizePlanDiff(items: [.init(operation: .rename, sourcePath: "/tmp/a", targetPath: "/tmp/b")])
        XCTAssertEqual(diff.legacyPlan().moves.first?.targetPath, "/tmp/b")
    }

    func testBoundaryAndMalformedResponse() throws {
        let dir = try temporary()
        let path = dir.appendingPathComponent("text.txt")
        try Data(String(repeating: "汉", count: 700_000).utf8).write(to: path)
        guard case let .readonlyPreview(text, _) = FFTextFilePolicy.load(url: path) else {
            return XCTFail("Expected a bounded preview")
        }
        XCTAssertEqual(text, String(repeating: "汉", count: FFTextFilePolicy.readonlyPrefixBytes / 3))
        XCTAssertThrowsError(try FFThirdPartyOrganizeCompiler.checkedPlan(reply: "invalid", directory: dir, entries: []))
        XCTAssertTrue(try FFThirdPartyOrganizeCompiler.checkedPlan(reply: #"{"renames":[]}"#, directory: dir, entries: []).isEmpty)
    }

    func testCardWriteRollback() throws {
        let dir = try temporary()
        let path = dir.appendingPathComponent("sets.json")
        let store = FFSavedCardSetStore(fileURL: path)
        let entry = FFSavedCardSet.Entry(kind: "folder", path: "/tmp")
        let group = try XCTUnwrap(store.add(name: "before", cards: [entry]))
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        XCTAssertFalse(store.rename(group.id, to: "after"))
        XCTAssertEqual(store.sets.first?.name, "before")
        XCTAssertFalse(store.remove(group.id))
        XCTAssertEqual(store.sets.count, 1)
    }

    func testEmptyDirectorySyncAndOverlappingRoots() throws {
        let left = try temporary(), right = try temporary()
        let child = left.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let diff = try FFFolderSyncService.diff(left: left.path, right: right.path)
        let result = FFFolderSyncService.execute(diff, left: left.path, right: right.path, direction: .leftToRight)
        XCTAssertEqual(result.applied, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: right.appendingPathComponent("empty").path))
        XCTAssertThrowsError(try FFFolderSyncService.diff(left: left.path, right: child.path))
    }
}
