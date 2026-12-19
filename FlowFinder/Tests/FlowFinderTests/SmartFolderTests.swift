import CoreServices
import Darwin
import XCTest
@testable import FlowFinder

/// B3 Task 1：智能文件夹条件模型、NSPredicate 与 `.savedSearch` 编解码。
final class SmartFolderTests: XCTestCase {
    private func makeTempURL(_ suffix: String = ".savedSearch") -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("smartfolder-\(UUID())")
            .appendingPathExtension(String(suffix.dropFirst()))
    }

    /// 自旋 RunLoop 直到条件成立（异步加载 / Combine sink 落地）。
    private func waitUntil(timeout: TimeInterval = 5,
                           _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    // MARK: - Predicate

    func testPredicateBuildsAllConditions() {
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["png", "pdf"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作", "重要"])
        let predicate = SmartFolderQuery.predicate(for: criteria)
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("kMDItemFSName"))
        XCTAssertTrue(format.contains("报表"))
        XCTAssertTrue(format.contains("kMDItemContentType"))
        XCTAssertTrue(format.contains("kMDItemFSSize"))
        XCTAssertTrue(format.contains("kMDItemFSContentChangeDate"))
        XCTAssertTrue(format.contains("kMDItemUserTags"))
        XCTAssertTrue(format.contains("png"))
        XCTAssertTrue(format.contains("pdf"))
    }

    func testPredicateExtensionMatchIsCaseInsensitiveSuffix() {
        let predicate = SmartFolderQuery.predicate(for: SmartFolderCriteria(extensions: ["PNG"]))
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("ENDSWITH[cd]"))
        XCTAssertTrue(format.contains(".png"))
        XCTAssertFalse(format.contains(".PNG"))
    }

    /// I7：空条件 = 匹配不到任何文件（两个出口一致），不会把整个卷列出来。
    /// 谓词必须是 Spotlight 格式谓词（非 NSPredicate(value: false) 常量谓词），
    /// 否则 NSMetadataQuery 赋值时会抛 NSInvalidArgumentException (D0 修复)。
    func testEmptyCriteriaPredicateAndRawQueryMatchNothing() {
        let criteria = SmartFolderCriteria()
        let predicate = SmartFolderQuery.predicate(for: criteria)
        // 不能是常量谓词 FALSEPREDICATE——NSMetadataQuery 不接受。
        XCTAssertNotEqual(predicate.predicateFormat, "FALSEPREDICATE")
        XCTAssertTrue(predicate.predicateFormat.contains("kMDItemFSName"))
        // 对任意文件求值为 false（永不匹配）。
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemFSName": "任意.pdf"]))
        XCTAssertEqual(SmartFolderQuery.rawQuery(for: criteria), "false")
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: "false"), criteria)
    }

    /// D0 回归（2026-11-01 补）：NSMetadataQuery 必须真正**接受**空条件谓词。
    ///
    /// 这是锁住 D0 的端到端判据——原来那条测试（FALSEPREDICATE 断言）验证的只是
    /// 「对象是合法 NSPredicate 且求值为 false」，从未验证「NSMetadataQuery 接受它」，
    /// 而 `NSPredicate(value: false)` 常量谓词正是在赋值 `query.predicate` 时抛
    /// `NSInvalidArgumentException (Unknown kind of NSPredicate … FALSEPREDICATE)`。
    ///
    /// 若有人改回常量谓词，本测试的下述赋值会抛 ObjC 异常使测试 runner 崩溃——
    /// 全量必红且 xcresult 记录 crash，不会被静默放过（Swift 无法 catch ObjC 异常，
    /// 崩溃本身就是失败信号；类名断言则保证在崩溃前先给出可读的失败说明）。
    func testEmptyCriteriaPredicateIsAcceptedByNSMetadataQuery() {
        let predicate = SmartFolderQuery.predicate(for: SmartFolderCriteria())
        // 可读性前置断言：不能是常量谓词（NSConstantPredicate）。
        let className = String(cString: object_getClassName(predicate))
        XCTAssertFalse(className.contains("Constant"),
                       "空条件谓词是常量谓词（\(className)），NSMetadataQuery 赋值时会抛异常")
        // 端到端判据：赋值不抛异常即通过。不调 start()，无真实搜索活动。
        // ⚠️ 必须先设 searchScopes 再赋 predicate——与 SmartFolderQueryController.start
        // 的真实顺序一致（SmartFolder.swift:1235-1240）。实测：未设 scope 时 setter 的
        // kind 检查可能不触发，赋值静默通过，测试会漏掉回归（与 crash.log 复现实验一致）。
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.predicate = predicate
        XCTAssertNotNil(query.predicate)
    }

    /// I6：标签必须精确相等；「工作台」不能命中「工作」。
    func testPredicateTagMatchIsExactNotSubstring() {
        let predicate = SmartFolderQuery.predicate(for: SmartFolderCriteria(tags: ["工作"]))
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("kMDItemUserTags == "))
        XCTAssertFalse(format.contains("CONTAINS"))
        XCTAssertTrue(predicate.evaluate(with: ["kMDItemUserTags": ["工作"]]))
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemUserTags": ["工作台"]]))
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemUserTags": ["重要", "工作台"]]))

        let raw = SmartFolderQuery.rawQuery(for: SmartFolderCriteria(tags: ["工作"]))
        // I4：文件夹排除子句无条件存在；标签仍是精确等值。
        XCTAssertEqual(raw, "kMDItemContentType != \"public.folder\" && kMDItemUserTags == \"工作\"")
        XCTAssertFalse(raw.contains("CONTAINS"))
    }

    // MARK: - rawQuery

    func testRawQueryReflectsAllConditions() {
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["PNG", "pdf"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作"])
        let raw = SmartFolderQuery.rawQuery(for: criteria)
        XCTAssertTrue(raw.contains("kMDItemFSName == \"*报表*\""))
        XCTAssertTrue(raw.contains("(kMDItemFSName == \"*.png\"cd || kMDItemFSName == \"*.pdf\"cd)"))
        XCTAssertTrue(raw.contains("kMDItemFSSize >= 100"))
        XCTAssertTrue(raw.contains("kMDItemFSSize <= 10000"))
        XCTAssertTrue(raw.contains("kMDItemFSContentChangeDate >= $time.iso("))
        XCTAssertTrue(raw.contains("kMDItemFSContentChangeDate <= $time.iso("))
        XCTAssertTrue(raw.contains("kMDItemUserTags == \"工作\""))
    }

    func testRawQueryEmptyCriteriaIsFalse() {
        XCTAssertEqual(SmartFolderQuery.rawQuery(for: SmartFolderCriteria()), "false")
    }

    /// C1：扩展名必须用 OR 分组；`*.png && *.pdf` 这种互斥后缀会返回 0 项。
    func testRawQueryGroupsExtensionsWithOr() {
        let criteria = SmartFolderCriteria(extensions: ["png", "pdf"])
        let raw = SmartFolderQuery.rawQuery(for: criteria)
        XCTAssertEqual(raw, "kMDItemContentType != \"public.folder\" "
            + "&& (kMDItemFSName == \"*.png\"cd || kMDItemFSName == \"*.pdf\"cd)")
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: raw), criteria)
    }

    /// I4：两个扩展名 + 两个标签：predicate 与 RawQuery 语义一致，RawQuery 可解析回原条件。
    func testMultiExtensionMultiTagRawQueryAgreesWithCriteria() {
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["png", "pdf"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作", "重要"])
        let raw = SmartFolderQuery.rawQuery(for: criteria)
        XCTAssertTrue(raw.contains("(kMDItemFSName == \"*.png\"cd || kMDItemFSName == \"*.pdf\"cd)"))
        XCTAssertFalse(raw.contains("\"*.png\"cd && kMDItemFSName == \"*.pdf\""))
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: raw), criteria)
    }

    /// I5：名称里的引号、标签里的 ` && ` 与反斜杠必须转义，且能无损解析回来。
    func testRawQueryEscapesQuotesBackslashesAndAmpersands() {
        let criteria = SmartFolderCriteria(
            nameContains: "报告\"终版\"",
            extensions: ["png"],
            tags: ["a && b", "back\\slash"])
        let raw = SmartFolderQuery.rawQuery(for: criteria)
        XCTAssertTrue(raw.contains("报告\\\"终版\\\""))
        XCTAssertTrue(raw.contains("\"a && b\""))
        XCTAssertTrue(raw.contains("back\\\\slash"))

        let parsed = SmartFolderQuery.criteria(fromRawQuery: raw)
        XCTAssertEqual(parsed?.nameContains, "报告\"终版\"")
        XCTAssertEqual(parsed?.tags, ["a && b", "back\\slash"])
        XCTAssertEqual(parsed, criteria)
    }

    /// I3：外部 RawQuery 的空白与整层括号应被容忍。
    func testRawQueryToleratesWhitespaceAndOuterParentheses() {
        let raw = "  ( ( kMDItemFSName == \"*报表*\"cd )   &&   kMDItemUserTags == \"工作\" )  "
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: raw),
                       SmartFolderCriteria(nameContains: "报表", tags: ["工作"]))
    }

    /// I3：非空但完全无法识别的 RawQuery 返回 nil（不支持），不能退化成空条件。
    func testUnrecognizedRawQueryIsUnsupportedNotMatchAll() {
        XCTAssertNil(SmartFolderQuery.criteria(fromRawQuery: "kMDItemContentType == \"public.png\""))
        XCTAssertNil(SmartFolderQuery.criteria(fromRawQuery: "kMDItemFSName BEGINSWITH \"report\""))
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: ""), SmartFolderCriteria())
    }

    /// 外部 Finder 文件只有 RawQuery 时，按 best-effort 解析回来（无损往返仅限本 App 写出的
    /// `FlowFinderCriteria`；这里验证 rawQuery 字符串本身可逆）。
    func testRawQueryRoundTripsThroughExternalStylePlist() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["png"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作", "重要"])
        let raw = SmartFolderQuery.rawQuery(for: criteria)
        let external: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": raw,
            "RawQueryDict": [
                "FinderFilesOnly": true,
                "RawQuery": raw,
                "SearchScopes": ["kMDQueryScopeComputer"],
                "UserFilesOnly": true,
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: external, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)

        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.name, url.deletingPathExtension().lastPathComponent)
        XCTAssertEqual(read.criteria.nameContains, "报表")
        XCTAssertEqual(read.criteria.extensions, ["png"])
        XCTAssertEqual(read.criteria.minSize, 100)
        XCTAssertEqual(read.criteria.maxSize, 10_000)
        XCTAssertEqual(read.criteria.modifiedAfter?.timeIntervalSince1970, 1_700_000_000)
        XCTAssertEqual(read.criteria.modifiedBefore?.timeIntervalSince1970, 1_800_000_000)
        XCTAssertEqual(read.criteria.tags, ["工作", "重要"])
    }

    // MARK: - Codec

    /// Finder 真机验证过的组合：XML plist + 32 字节 FinderInfo（byte[9] = 0x10）。
    func testSavedSearchUsesXMLAndFinderInfo() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let folder = SmartFolder(url: url, name: "报表",
                                 criteria: SmartFolderCriteria(nameContains: "报表"))
        try SavedSearchCodec.write(folder, to: url)

        let head = try Data(contentsOf: url).prefix(5)
        XCTAssertEqual(String(data: head, encoding: .utf8), "<?xml")

        var info = [UInt8](repeating: 0, count: 32)
        let length = getxattr(url.path, "com.apple.FinderInfo", &info, 32, 0, 0)
        XCTAssertEqual(length, 32)
        XCTAssertEqual(info[9], 0x10)
    }

    func testSavedSearchRoundTrip() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let criteria = SmartFolderCriteria(nameContains: "报表", extensions: ["png"],
                                          minSize: 100, maxSize: nil, modifiedAfter: nil,
                                          modifiedBefore: nil, tags: ["工作"])
        let folder = SmartFolder(url: url, name: "报表", criteria: criteria)
        try SavedSearchCodec.write(folder, to: url)

        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.name, "报表")
        XCTAssertEqual(read.criteria.nameContains, "报表")
        XCTAssertEqual(read.criteria.extensions, ["png"])
        XCTAssertEqual(read.criteria.minSize, 100)
        XCTAssertEqual(read.criteria.tags, ["工作"])
    }

    func testSavedSearchRoundTripPreservesEveryCondition() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["png", "pdf"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作", "重要"])
        let folder = SmartFolder(url: url, name: "全部条件", criteria: criteria)
        try SavedSearchCodec.write(folder, to: url)

        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.criteria, criteria)
    }

    func testSavedSearchWriteUsesVerifiedFinderShape() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let criteria = SmartFolderCriteria(nameContains: "报表", tags: ["工作"])
        try SavedSearchCodec.write(SmartFolder(url: url, name: "报表", criteria: criteria), to: url)

        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.binary
        let plist = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                as? [String: Any])
        // Finder 真机验证：必须是 XML plist；binary 会被当作普通文件。
        XCTAssertEqual(format, .xml)
        XCTAssertEqual(plist["CompatibleVersion"] as? Int, 1)
        // 真机 Finder 样本：RawQuery 是字符串，不是字典数组。
        let rawQuery = try XCTUnwrap(plist["RawQuery"] as? String)
        XCTAssertTrue(rawQuery.contains("kMDItemFSName == \"*报表*\""))
        let rawQueryDict = try XCTUnwrap(plist["RawQueryDict"] as? [String: Any])
        XCTAssertEqual(rawQueryDict["RawQuery"] as? String, rawQuery)
        XCTAssertEqual(rawQueryDict["FinderFilesOnly"] as? Bool, true)
        XCTAssertEqual(rawQueryDict["SearchScopes"] as? [String], ["kMDQueryScopeComputer"])
        let searchCriteria = try XCTUnwrap(plist["SearchCriteria"] as? [String: Any])
        XCTAssertNotNil(searchCriteria["FXScope"])
        XCTAssertNotNil(searchCriteria["FXScopeArrayOfPaths"])
        let viewSettings = try XCTUnwrap(plist["ViewSettings"] as? [String: Any])
        XCTAssertNotNil(viewSettings["WindowState"] as? [String: Any])
        // 自有 sidecar 键，保证无损回读；Finder 会忽略未知键。
        let sidecar = try XCTUnwrap(plist[SavedSearchCodec.flowFinderCriteriaKey] as? [String: Any])
        XCTAssertEqual(sidecar["nameContains"] as? String, "报表")
        XCTAssertEqual(sidecar["tags"] as? [String], ["工作"])
        // I2：sidecar 记录写入时的 RawQuery，读取时据此判断 sidecar 是否仍然可信。
        XCTAssertEqual(sidecar["rawQuery"] as? String, rawQuery)
    }

    /// I2：Finder 改写 RawQuery 后，sidecar 里的旧条件必须被忽略，改为解析 RawQuery。
    func testSidecarIsIgnoredWhenRawQueryChangedExternally() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let stale = SmartFolderCriteria(nameContains: "旧报表", extensions: ["png"], tags: ["旧标签"])
        try SavedSearchCodec.write(SmartFolder(url: url, name: "旧名字", criteria: stale), to: url)

        let data = try Data(contentsOf: url)
        var format = PropertyListSerialization.PropertyListFormat.xml
        var plist = try XCTUnwrap(
            try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
                as? [String: Any])
        let fresh = SmartFolderCriteria(nameContains: "新报表", extensions: ["pdf"], tags: ["新标签"])
        plist["RawQuery"] = SmartFolderQuery.rawQuery(for: fresh)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url, options: .atomic)

        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.criteria, fresh)
        XCTAssertEqual(read.name, url.deletingPathExtension().lastPathComponent)
    }

    /// 外部 RawQuery 无法识别时 read 返回 nil（不支持），而不是一个「匹配所有」的空条件。
    func testSavedSearchWithUnsupportedRawQueryReadsNil() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let plist: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": "kMDItemContentType == \"public.png\"",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url, options: .atomic)
        XCTAssertNil(SavedSearchCodec.read(url: url))
    }

    /// I1：FinderInfo 写失败必须抛类型化错误（只读文件 → EACCES）。
    func testApplyFinderInfoThrowsOnReadOnlyTarget() throws {
        let url = makeTempURL()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        try Data("xml".utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)

        XCTAssertThrowsError(try SavedSearchCodec.applyFinderInfo(to: url)) { error in
            guard case let SavedSearchCodecError.finderInfoFailed(failedURL, code) = error else {
                return XCTFail("unexpected error: \(error)")
            }
            XCTAssertEqual(failedURL, url)
            XCTAssertTrue(code == EACCES || code == EPERM, "errno = \(code)")
        }
    }

    /// I1：write 必须把 FinderInfo 失败传播给调用方，不能静默报告成功。
    func testWritePropagatesFinderInfoFailure() throws {
        struct InjectedFailure: Error {}
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let folder = SmartFolder(url: url, name: "报表", criteria: SmartFolderCriteria(nameContains: "报表"))
        XCTAssertThrowsError(
            try SavedSearchCodec.write(folder, to: url, finderInfoWriter: { _ in throw InjectedFailure() })
        ) { error in
            XCTAssertTrue(error is InjectedFailure)
        }
        // plist 已落盘，但 FinderInfo 未写入；调用方已收到错误。
        var info = [UInt8](repeating: 0, count: 32)
        XCTAssertEqual(getxattr(url.path, "com.apple.FinderInfo", &info, 32, 0, 0), -1)
    }

    func testMalformedSavedSearchReturnsNil() throws {
        let url = makeTempURL()
        try Data("not a plist".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(SavedSearchCodec.read(url: url))
    }

    func testMissingSavedSearchReturnsNil() {
        XCTAssertNil(SavedSearchCodec.read(url: makeTempURL()))
    }

    /// 终审修复：没有字符串 `RawQuery` 的 plist 不是「空条件、无损」的智能文件夹，
    /// 而是无法读取——否则侧栏会把它当正常空文件夹，用户看不到「无法读取」。
    func testPlistWithoutStringRawQueryIsUnreadable() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let plists: [[String: Any]] = [
            ["CompatibleVersion": 1],
            ["CompatibleVersion": 1, "RawQuery": 42],
            ["CompatibleVersion": 1, "RawQueryDict": ["FinderFilesOnly": true]],
        ]
        for (index, plist) in plists.enumerated() {
            let url = dir.appendingPathComponent("无查询\(index).savedSearch")
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: url, options: .atomic)
            XCTAssertNil(SavedSearchCodec.read(url: url), "缺少字符串 RawQuery 必须不可读：\(plist)")
        }

        // 服务层：进入 unreadable 列表（侧栏「无法读取」），而不是 folders 里的空条件项。
        let service = SmartFolderService(directory: dir)
        XCTAssertTrue(service.folders.isEmpty)
        XCTAssertEqual(service.unreadableFolders.count, plists.count)
    }

    /// 幂等：write → read → write 后 sidecar 与条件一致（避免读回后丢键）。
    func testReencodingPreservesCriteria() throws {
        let first = makeTempURL()
        let second = makeTempURL()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let criteria = SmartFolderCriteria(nameContains: "报表", extensions: ["pdf"],
                                          maxSize: 42, tags: ["重要"])
        try SavedSearchCodec.write(SmartFolder(url: first, name: "a", criteria: criteria), to: first)
        let reread = try XCTUnwrap(SavedSearchCodec.read(url: first))
        try SavedSearchCodec.write(SmartFolder(url: second, name: reread.name, criteria: reread.criteria), to: second)
        let final = try XCTUnwrap(SavedSearchCodec.read(url: second))
        XCTAssertEqual(final.criteria, criteria)
    }

    // MARK: - Service（Task 2）

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("smarts-\(UUID())", isDirectory: true)
    }

    func testServiceCreatesRenamesAndDeletesSavedSearch() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertEqual(service.folders.map(\.name), ["报表"])

        let renamed = try XCTUnwrap(service.rename(folder, to: "月度报表"))
        XCTAssertEqual(renamed.name, "月度报表")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.url.path))

        service.delete(renamed)
        XCTAssertTrue(service.folders.isEmpty)
    }

    /// 规格：服务写入 `~/Library/Saved Searches`，目录缺失时必须先创建。
    /// 判据：目录不存在时 `create` 必须落盘；只 `write` 不建目录的实现会抛错。
    func testServiceCreatesSavedSearchesDirectoryWhenMissing() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertEqual(service.folders.map(\.name), ["报表"])
    }

    /// 判据：重命名为原名必须是无操作。把自身文件当作重名冲突的实现会生成「报表 2.savedSearch」。
    func testServiceRenameToSameNameKeepsSingleFile() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        let renamed = try XCTUnwrap(service.rename(folder, to: "报表"))
        // 临时目录在 /var 下，目录枚举返回 /private/var：同一文件按标准化路径比较。
        XCTAssertEqual(renamed.url.standardizedFileURL, folder.url.standardizedFileURL)
        XCTAssertEqual(service.folders.map { $0.url.standardizedFileURL },
                       [folder.url.standardizedFileURL])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["报表.savedSearch"])
    }

    /// 判据：每次增删改都必须发 `.smartFoldersDidChange`（侧栏据此重建行）。
    func testServicePostsSmartFoldersDidChangeOnMutations() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        var posts = 0
        let token = NotificationCenter.default.addObserver(
            forName: .smartFoldersDidChange, object: nil, queue: nil
        ) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        XCTAssertEqual(posts, 1, "create 后应发一次变更通知")
        let renamed = try XCTUnwrap(service.rename(folder, to: "月度报表"))
        XCTAssertEqual(posts, 2, "rename 后应发一次变更通知")
        service.delete(renamed)
        XCTAssertEqual(posts, 3, "delete 后应发一次变更通知")
    }

    /// 判据：构造服务只加载、不广播。计划代码在 `init` 里 `reload()`（会 post）；
    /// 观察者若在回调里访问 `SmartFolderService.shared`，会重入 `dispatch_once` 静态初始化
    /// （独立探针实测：`_dispatch_once_wait` 后 SIGTRAP，exit 133）。
    func testServiceInitialLoadDoesNotPostChangeNotification() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var posts = 0
        let token = NotificationCenter.default.addObserver(
            forName: .smartFoldersDidChange, object: nil, queue: nil
        ) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        _ = SmartFolderService(directory: dir)
        XCTAssertEqual(posts, 0, "构造时只加载，不应广播变更通知")
    }

    // MARK: - Service 名称包含 / 源 URL 守卫（review fix）

    /// 判据：名称必须落在服务目录内。`../escaped` 会写到 Saved Searches 之外，
    /// `/` 会构造子路径，`..` 是保留路径片段——三者都必须在落盘前被拒绝。
    func testServiceRejectsTraversalAndPathSeparatorNames() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let escapedName = "../escaped-\(UUID().uuidString)"
        let escapedURL = dir.deletingLastPathComponent()
            .appendingPathComponent("\(escapedName.dropFirst(3)).savedSearch")
        defer { try? FileManager.default.removeItem(at: escapedURL) }

        let service = SmartFolderService(directory: dir)
        let criteria = SmartFolderCriteria(nameContains: "报表")
        for name in [escapedName, "子目录/报表", ".."] {
            XCTAssertThrowsError(try service.create(name: name, criteria: criteria),
                                 "名称「\(name)」应被拒绝") { error in
                guard case SmartFolderServiceError.invalidName = error else {
                    return XCTFail("unexpected error: \(error)")
                }
            }
        }
        XCTAssertNil(try service.create(name: "   ", criteria: criteria), "空名称仍返回 nil")
        XCTAssertTrue(service.folders.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: escapedURL.path),
                       "不得在服务目录之外落盘")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    /// 判据：重命名同样不能把文件写出服务目录；失败后原文件保持不变。
    func testServiceRenameRejectsTraversalAndPathSeparatorNames() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        for name in ["../escaped-\(UUID().uuidString)", "a/b", ".."] {
            XCTAssertThrowsError(try service.rename(folder, to: name),
                                 "新名称「\(name)」应被拒绝") { error in
                guard case SmartFolderServiceError.invalidName = error else {
                    return XCTFail("unexpected error: \(error)")
                }
            }
        }
        XCTAssertEqual(service.folders.map(\.name), ["报表"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["报表.savedSearch"])
    }

    /// 判据：delete/rename 的源 URL 必须在服务目录内；目录外的 `.savedSearch` 不得被删除或搬走。
    func testServiceDeleteAndRenameIgnoreSourceOutsideDirectory() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let outsideURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("outside-\(UUID().uuidString).savedSearch")
        let foreign = SmartFolder(url: outsideURL, name: "外部",
                                  criteria: SmartFolderCriteria(nameContains: "外部"))
        try SavedSearchCodec.write(foreign, to: outsideURL)
        defer { try? FileManager.default.removeItem(at: outsideURL) }

        let service = SmartFolderService(directory: dir)
        service.delete(foreign)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideURL.path),
                      "delete 不得删除服务目录之外的 .savedSearch")

        XCTAssertThrowsError(try service.rename(foreign, to: "改名")) { error in
            guard case SmartFolderServiceError.folderOutsideDirectory = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideURL.path),
                      "rename 不得搬走服务目录之外的 .savedSearch")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    /// 判据：增删改只影响自己的 `.savedSearch`；同目录的普通文件与其他智能文件夹必须保留。
    func testServicePreservesUnrelatedFilesInDirectory() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let notesURL = dir.appendingPathComponent("notes.txt")
        try Data("keep".utf8).write(to: notesURL)
        let otherURL = dir.appendingPathComponent("other.savedSearch")
        try SavedSearchCodec.write(SmartFolder(url: otherURL, name: "other",
                                               criteria: SmartFolderCriteria(nameContains: "other")),
                                   to: otherURL)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        XCTAssertEqual(Set(service.folders.map(\.name)), ["other", "报表"])

        service.delete(folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: notesURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherURL.path))
        XCTAssertEqual(service.folders.map(\.name), ["other"])
    }

    /// 判据：FinderInfo 写失败（plist 已落盘）时，服务必须删除半成品 `.savedSearch` 并抛错。
    func testServiceRemovesPartialFileWhenCodecWriteFails() throws {
        struct InjectedFailure: Error {}
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir) { folder, url in
            try SavedSearchCodec.write(folder, to: url, finderInfoWriter: { _ in throw InjectedFailure() })
        }
        XCTAssertThrowsError(try service.create(name: "报表",
                                                criteria: SmartFolderCriteria(nameContains: "报表"))) { error in
            XCTAssertTrue(error is InjectedFailure)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [],
                       "写失败后不得留下半成品 .savedSearch")
        XCTAssertTrue(service.folders.isEmpty)
    }

    /// 判据：重命名写失败时原文件必须保留，目标位置的半成品必须删除。
    func testServiceRenameFailureKeepsOriginalAndRemovesPartial() throws {
        struct InjectedFailure: Error {}
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var failWrites = false
        let service = SmartFolderService(directory: dir) { folder, url in
            try SavedSearchCodec.write(folder, to: url, finderInfoWriter: { _ in
                if failWrites { throw InjectedFailure() }
            })
        }
        let folder = try XCTUnwrap(service.create(name: "报表",
                                                  criteria: SmartFolderCriteria(nameContains: "报表")))
        failWrites = true
        XCTAssertThrowsError(try service.rename(folder, to: "月度报表")) { error in
            XCTAssertTrue(error is InjectedFailure)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path), "原文件必须保留")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["报表.savedSearch"])
        XCTAssertEqual(service.folders.map(\.name), ["报表"])
    }

    /// 判据（大小写不敏感卷）：`Report` → `report` 必须原地改名，不得生成
    /// `report 2.savedSearch`，sidecar 与显示名都应是新的大小写。
    func testServiceCaseOnlyRenameKeepsSingleFile() throws {
        let dir = makeTempDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "Report",
                                                  criteria: SmartFolderCriteria(nameContains: "report")))
        let renamed = try XCTUnwrap(service.rename(folder, to: "report"))

        XCTAssertEqual(renamed.name, "report")
        XCTAssertEqual(renamed.url.lastPathComponent, "report.savedSearch")
        XCTAssertEqual(service.folders.map(\.name), ["report"])

        // APFS 大小写不敏感卷可能保留原文件名大小写（同一文件），因此只断言「只有一个文件」。
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.map { $0.lowercased() }, ["report.savedsearch"])

        let caseSensitive = try XCTUnwrap(
            try dir.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                .volumeSupportsCaseSensitiveNames)
        if !caseSensitive {
            // 大小写不敏感卷上 `report.savedSearch` 在写入前就是源文件本身；
            // 不排除源 URL 的实现会把它当作重名冲突，产生「report 2.savedSearch」。
            XCTAssertFalse(files.contains("report 2.savedSearch"))
            XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: renamed.url)).name, "report")
        }
    }

    /// 人工 Finder 探针夹具：固定路径，供 Step 6 用 `open` 打开（不弹任何授权对话框）。
    func testWritesProbeFixtureForFinderGate() throws {
        let url = URL(fileURLWithPath: "/tmp/ff-smartfolder-probe.savedSearch")
        let criteria = SmartFolderCriteria(nameContains: "report", extensions: ["txt"])
        try SavedSearchCodec.write(SmartFolder(url: url, name: "report", criteria: criteria), to: url)
        XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: url)).criteria, criteria)
    }

    // MARK: - Task 3：搜索结果 → 智能文件夹条件

    func testCriteriaFromSearchKeywords() {
        let criteria = SmartFolderCriteria.fromSearch(query: "报表 png", tags: ["工作"])
        XCTAssertEqual(criteria.nameContains, "报表 png")
        XCTAssertEqual(criteria.tags, ["工作"])
        XCTAssertNil(criteria.extensions)
        XCTAssertNil(criteria.minSize)
        XCTAssertNil(criteria.modifiedAfter)
    }

    /// 空白查询不得变成「名称包含空串」这种伪条件；标签单独也能构成条件。
    func testCriteriaFromSearchTrimsQueryAndDropsBlankName() {
        XCTAssertEqual(SmartFolderCriteria.fromSearch(query: "  报表  ", tags: []).nameContains, "报表")
        XCTAssertNil(SmartFolderCriteria.fromSearch(query: "  \n ", tags: ["工作"]).nameContains)
        XCTAssertEqual(SmartFolderCriteria.fromSearch(query: "", tags: ["工作"]).tags, ["工作"])
    }

    // MARK: - Task 3：编辑器草稿（纯状态与校验）

    private func makeDraft(_ mutate: (inout SmartFolderEditorDraft) -> Void) -> SmartFolderEditorDraft {
        var draft = SmartFolderEditorDraft()
        mutate(&draft)
        return draft
    }

    func testEditorDraftRequiresName() {
        let draft = makeDraft {
            $0.name = "  "
            $0.nameContains = "报表"
        }
        XCTAssertEqual(draft.validationMessage(), "请输入智能文件夹名称")
    }

    /// I7：空条件 = 匹配不到任何文件，编辑器必须拒绝保存（不是「匹配全部」）。
    func testEditorDraftRequiresCriteriaBecauseEmptyMatchesNothing() {
        let draft = makeDraft { $0.name = "空条件" }
        XCTAssertEqual(draft.validationMessage(),
                       "请至少设置一个条件（空条件不会匹配任何文件）")
        XCTAssertTrue(SmartFolderEditorDraft.isEffectivelyEmpty(draft.criteria))
    }

    func testEditorDraftBuildsCriteriaFromFields() {
        let draft = makeDraft {
            $0.name = "报表"
            $0.nameContains = " 报表 "
            $0.extensionsText = "PNG, .pdf,, jpg"
            $0.minSizeText = "100"
            $0.maxSizeText = "10000"
            $0.tags = ["工作", " ", "重要", "工作"]
        }
        XCTAssertNil(draft.validationMessage())
        let criteria = draft.criteria
        XCTAssertEqual(criteria.nameContains, "报表")
        XCTAssertEqual(criteria.extensions, ["png", "pdf", "jpg"])
        XCTAssertEqual(criteria.minSize, 100)
        XCTAssertEqual(criteria.maxSize, 10_000)
        XCTAssertNil(criteria.modifiedAfter)
        XCTAssertNil(criteria.modifiedBefore)
        XCTAssertEqual(criteria.tags, ["工作", "重要"])
    }

    func testEditorDraftRejectsInvalidSizesAndInvertedRange() {
        let invalidText = makeDraft {
            $0.name = "报表"
            $0.minSizeText = "12abc"
        }
        XCTAssertEqual(invalidText.validationMessage(), "大小必须是数字（字节），留空表示不限")

        let inverted = makeDraft {
            $0.name = "报表"
            $0.minSizeText = "100"
            $0.maxSizeText = "10"
        }
        XCTAssertEqual(inverted.validationMessage(), "最小大小不能大于最大大小")

        let overflow = makeDraft {
            $0.name = "报表"
            $0.maxSizeText = "999999999999999999999999999"
        }
        XCTAssertEqual(overflow.validationMessage(), "大小必须是数字（字节），留空表示不限")
    }

    /// 服务会拒绝含 `/` 或 `..` 的名称；编辑器应在落盘前以内联消息拦下同一输入。
    func testEditorDraftRejectsInvalidNameCharacters() {
        for name in ["a/b", "../报表"] {
            let draft = makeDraft {
                $0.name = name
                $0.nameContains = "报表"
            }
            XCTAssertEqual(draft.validationMessage(), "名称不能包含「/」或「..」",
                           "名称「\(name)」应被拒绝")
        }
    }

    /// 日期条件按「整天」：起始日 00:00、结束日 23:59:59；「不限」时不产生日期条件。
    func testEditorDraftDateRangeCoversWholeDays() throws {
        let calendar = Calendar.current
        let after = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1, hour: 15)))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 10, hour: 9)))
        let draft = makeDraft {
            $0.name = "报表"
            $0.isDateUnlimited = false
            $0.modifiedAfter = after
            $0.modifiedBefore = before
        }
        XCTAssertNil(draft.validationMessage())
        let criteria = draft.criteria
        XCTAssertEqual(criteria.modifiedAfter, calendar.startOfDay(for: after))
        XCTAssertEqual(criteria.modifiedBefore,
                       calendar.date(byAdding: DateComponents(day: 1, second: -1),
                                     to: calendar.startOfDay(for: before)))

        let unlimited = makeDraft {
            $0.name = "报表"
            $0.nameContains = "报表"
            $0.isDateUnlimited = true
            $0.modifiedAfter = after
            $0.modifiedBefore = before
        }
        XCTAssertNil(unlimited.criteria.modifiedAfter)
        XCTAssertNil(unlimited.criteria.modifiedBefore)
    }

    func testEditorDraftRejectsInvertedDateRange() throws {
        let calendar = Calendar.current
        let later = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 10)))
        let earlier = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1)))
        let draft = makeDraft {
            $0.name = "报表"
            $0.isDateUnlimited = false
            $0.modifiedAfter = later
            $0.modifiedBefore = earlier
        }
        XCTAssertEqual(draft.validationMessage(), "起始日期不能晚于结束日期")
    }

    /// 编辑已有文件夹时，草稿 → criteria 必须无损往返（含日期、空字段）。
    func testEditorDraftRoundTripsExistingCriteria() throws {
        let calendar = Calendar.current
        let after = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let before = calendar.date(byAdding: DateComponents(day: 1, second: -1),
                                   to: calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)))!
        let criteria = SmartFolderCriteria(nameContains: "报表", extensions: ["png", "pdf"],
                                           minSize: 100, maxSize: 10_000,
                                           modifiedAfter: after, modifiedBefore: before,
                                           tags: ["工作", "重要"])
        var draft = SmartFolderEditorDraft(criteria: criteria)
        draft.name = "报表"
        XCTAssertFalse(draft.isDateUnlimited)
        XCTAssertEqual(draft.criteria, criteria)
        XCTAssertNil(draft.validationMessage())

        let empty = SmartFolderEditorDraft(criteria: SmartFolderCriteria())
        XCTAssertTrue(empty.isDateUnlimited)
        XCTAssertEqual(empty.criteria, SmartFolderCriteria())
    }

    func testSaveActionTitles() {
        XCTAssertEqual(SmartFolderSaveAction.create.title, "创建")
        XCTAssertEqual(SmartFolderSaveAction.update.title, "保存")
    }

    // MARK: - Task 3：编辑器保存（temp-backed service）

    private func makeTempServiceDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("editor-smarts-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testEditorRefusesEmptyNameAndEmptyCriteria() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = SmartFolderService(directory: dir)
        let editor = FFSmartFolderEditorSheetController(
            folder: nil, initialCriteria: SmartFolderCriteria(), service: service)

        XCTAssertEqual(editor.save(), .invalid("请输入智能文件夹名称"))
        editor.draft.name = "报表"
        XCTAssertEqual(editor.save(),
                       .invalid("请至少设置一个条件（空条件不会匹配任何文件）"))
        XCTAssertTrue(service.folders.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    func testEditorCreatesFolderFromSearchCriteria() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = SmartFolderService(directory: dir)
        let initial = SmartFolderCriteria.fromSearch(query: "报表", tags: ["工作"])
        let editor = FFSmartFolderEditorSheetController(
            folder: nil, initialCriteria: initial, service: service)
        XCTAssertEqual(editor.action, .create)
        XCTAssertEqual(editor.draft.criteria, initial)

        editor.draft.name = "报表智能夹"
        var savedCallback: SmartFolder?
        editor.onSave = { savedCallback = $0 }
        guard case .saved(let folder) = editor.save() else {
            return XCTFail("保存应成功")
        }
        XCTAssertEqual(folder.name, "报表智能夹")
        XCTAssertEqual(folder.criteria, initial)
        XCTAssertEqual(savedCallback, folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertEqual(service.folders.map(\.name), ["报表智能夹"])
        XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: folder.url)).criteria, initial)
    }

    func testEditorUpdatesExistingFolderCriteriaAndName() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = SmartFolderService(directory: dir)
        let original = try XCTUnwrap(service.create(name: "旧报表",
                                                    criteria: SmartFolderCriteria(nameContains: "旧")))
        let editor = FFSmartFolderEditorSheetController(
            folder: original, initialCriteria: nil, service: service)
        XCTAssertEqual(editor.action, .update)
        XCTAssertEqual(editor.draft.name, "旧报表")
        XCTAssertEqual(editor.draft.criteria, original.criteria)

        editor.draft.name = "新报表"
        editor.draft.nameContains = "新"
        guard case .saved(let updated) = editor.save() else {
            return XCTFail("更新应成功")
        }
        XCTAssertEqual(updated.name, "新报表")
        XCTAssertEqual(updated.criteria, SmartFolderCriteria(nameContains: "新"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.url.path))
        XCTAssertEqual(service.folders.map(\.name), ["新报表"])
        XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: updated.url)).criteria,
                       SmartFolderCriteria(nameContains: "新"))
    }

    /// 服务缺少「只改条件」的入口：update 必须原地重写 sidecar，且不产生第二个文件。
    func testServiceUpdateRewritesCriteriaInPlace() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表",
                                                  criteria: SmartFolderCriteria(nameContains: "旧")))
        let updated = try XCTUnwrap(service.update(folder, name: "报表",
                                                   criteria: SmartFolderCriteria(tags: ["工作"])))
        XCTAssertEqual(updated.url.standardizedFileURL, folder.url.standardizedFileURL)
        XCTAssertEqual(updated.criteria.tags, ["工作"])
        XCTAssertEqual(service.folders.map(\.criteria), [SmartFolderCriteria(tags: ["工作"])])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["报表.savedSearch"])
    }

    /// 无宿主的 headless 冒烟：编辑器窗口能按内容撑开，且命中数走注入的计数器。
    func testEditorSheetBuildsAtUsableSize() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let counter = FakeHitCounter()
        counter.autoComplete = .count(3)
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: counter,
            availableTags: { ["工作"] },
            debounce: 0)
        editor.loadWindow()
        let window = try XCTUnwrap(editor.window)
        defer { window.orderOut(nil) }

        XCTAssertEqual(window.title, "新建智能文件夹")
        let size = try XCTUnwrap(window.contentView?.frame.size)
        XCTAssertEqual(size.width, 560)
        XCTAssertGreaterThanOrEqual(size.height, 300)
        XCTAssertLessThanOrEqual(size.height, 900)

        // 命中数是 300ms 防抖后的异步回调；测试用 debounce 0 并等它落地。
        let deadline = Date().addingTimeInterval(1)
        while editor.hitCountState != .count(3), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(editor.hitCountState, .count(3))
    }

    // MARK: - Task 3：命中数状态与防抖

    func testHitCountStateDisplayDoesNotFakeLargeOrUnindexedCounts() {
        XCTAssertEqual(SmartFolderHitCountState.idle.displayText,
                       "设置条件后显示预计命中数")
        XCTAssertEqual(SmartFolderHitCountState.counting.displayText, "正在统计命中数…")
        XCTAssertEqual(SmartFolderHitCountState.count(12).displayText, "预计命中 12 个文件")

        let tooMany = SmartFolderHitCountState.tooMany(5000).displayText
        XCTAssertTrue(tooMany.contains("超过 5000"), tooMany)
        XCTAssertFalse(tooMany.contains("预计命中"), "超过上限时不得给出伪精确数：\(tooMany)")

        let unindexed = SmartFolderHitCountState.unavailable("Spotlight 未对卷「数据」建立索引").displayText
        XCTAssertTrue(unindexed.contains("Spotlight"), unindexed)
        XCTAssertFalse(unindexed.contains("预计命中"), "未索引时不得给出数字：\(unindexed)")
    }

    /// 防抖：连续输入只统计最后一次条件（300ms 由默认值保证，测试用短延迟）。
    func testHitCountModelDebouncesToLatestCriteria() {
        let counter = FakeHitCounter()
        counter.autoComplete = .count(0)
        let model = SmartFolderHitCountModel(counter: counter, debounce: 0.05)
        var states: [SmartFolderHitCountState] = []
        let counted = expectation(description: "统计最后一次条件")
        model.onChange = { state in
            states.append(state)
            if case .count = state { counted.fulfill() }
        }
        let first = SmartFolderCriteria(nameContains: "a")
        let second = SmartFolderCriteria(nameContains: "b")
        model.update(criteria: first)
        model.update(criteria: second)
        wait(for: [counted], timeout: 1)

        XCTAssertEqual(counter.counted, [second], "只应统计最后一次输入")
        XCTAssertEqual(states.first, .counting)
        XCTAssertEqual(states.last, .count(0))

        // 空条件不进入统计，直接回到 idle。
        model.update(criteria: SmartFolderCriteria())
        XCTAssertEqual(states.last, .idle)
        XCTAssertEqual(counter.counted, [second])
    }

    /// 结果乱序：旧查询的迟到回调必须被丢弃，不能覆盖新条件的命中数。
    func testHitCountModelIgnoresStaleCompletion() {
        let counter = FakeHitCounter()
        let model = SmartFolderHitCountModel(counter: counter, debounce: 0)
        var counts: [Int] = []
        let latest = expectation(description: "只接受最新条件的结果")
        model.onChange = { state in
            if case .count(let value) = state {
                counts.append(value)
                if value == 2 { latest.fulfill() }
            }
        }
        let first = SmartFolderCriteria(nameContains: "a")
        let second = SmartFolderCriteria(nameContains: "b")
        let countedFirst = expectation(description: "首个条件已进入统计")
        counter.onCount = { criteria in
            if criteria == first { countedFirst.fulfill() }
        }
        model.update(criteria: first)
        wait(for: [countedFirst], timeout: 1)

        // 第二个条件让代次前进；随后再完成第一个条件的迟到回调。
        let countedSecond = expectation(description: "第二个条件已进入统计")
        counter.onCount = { criteria in
            if criteria == second { countedSecond.fulfill() }
        }
        model.update(criteria: second)
        wait(for: [countedSecond], timeout: 1)
        counter.completion(for: first)?(.count(99))
        counter.completion(for: second)?(.count(2))
        wait(for: [latest], timeout: 1)
        XCTAssertEqual(counts, [2], "旧条件的 99 不得覆盖新结果")
    }

    // MARK: - Task 3 评审修复：条件缓存、非法大小、部分索引、生命周期

    /// 只改名（或任何不影响 criteria 的编辑）不得取消/重发 Spotlight 查询。
    func testHitCountModelSkipsUnchangedCriteria() {
        let counter = FakeHitCounter()
        counter.autoComplete = .count(7)
        let model = SmartFolderHitCountModel(counter: counter, debounce: 0)
        var states: [SmartFolderHitCountState] = []
        let counted = expectation(description: "首次统计完成")
        model.onChange = { state in
            states.append(state)
            if state == .count(7) { counted.fulfill() }
        }
        let criteria = SmartFolderCriteria(nameContains: "报表")
        model.update(criteria: criteria)
        wait(for: [counted], timeout: 1)
        XCTAssertEqual(counter.counted, [criteria])

        model.update(criteria: criteria)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(counter.counted, [criteria], "相同条件不得重启统计")
        XCTAssertEqual(states, [.counting, .count(7)])
    }

    /// 编辑器里改名称也会触发 `draftDidChange`；命中数条件未变时不得重新查询。
    func testEditorRenameKeepsExistingHitCount() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let counter = FakeHitCounter()
        counter.autoComplete = .count(4)
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: counter,
            availableTags: { [] },
            debounce: 0)
        editor.loadWindow()
        defer { editor.window?.orderOut(nil) }

        let deadline = Date().addingTimeInterval(1)
        while editor.hitCountState != .count(4), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(editor.hitCountState, .count(4))
        XCTAssertEqual(counter.counted.count, 1)

        editor.draft.name = "报表（改名）"
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(counter.counted.count, 1, "改名不应重新查询 Spotlight")
        XCTAssertEqual(editor.hitCountState, .count(4))
    }

    /// 非法大小不得在计数时被悄悄丢弃（否则会把「非法」当成「不限」）。
    func testEditorDraftBlocksHitCountForInvalidOrInvertedSize() {
        let invalid = makeDraft {
            $0.name = "报表"
            $0.nameContains = "报表"
            $0.minSizeText = "12abc"
        }
        XCTAssertEqual(invalid.hitCountIssue(), "大小必须是数字（字节），留空表示不限")
        XCTAssertEqual(invalid.validationMessage(), invalid.hitCountIssue())

        let inverted = makeDraft {
            $0.name = "报表"
            $0.nameContains = "报表"
            $0.minSizeText = "100"
            $0.maxSizeText = "10"
        }
        XCTAssertEqual(inverted.hitCountIssue(), "最小大小不能大于最大大小")
        XCTAssertEqual(inverted.validationMessage(), inverted.hitCountIssue())

        let valid = makeDraft {
            $0.nameContains = "报表"
            $0.minSizeText = "100"
        }
        XCTAssertNil(valid.hitCountIssue())
    }

    /// 输入非法大小时停止计数并给出与保存校验一致的原因；修好后恢复统计。
    func testEditorStopsHitCountForInvalidSize() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let counter = FakeHitCounter()
        counter.autoComplete = .count(2)
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: counter,
            availableTags: { [] },
            debounce: 0)
        editor.loadWindow()
        defer { editor.window?.orderOut(nil) }

        let deadline = Date().addingTimeInterval(1)
        while editor.hitCountState != .count(2), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(editor.hitCountState, .count(2))
        XCTAssertEqual(counter.counted.count, 1)

        editor.draft.minSizeText = "oops"
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(counter.counted.count, 1, "非法大小不得当作「不限」继续统计")
        XCTAssertEqual(editor.hitCountState,
                       .unavailable("大小必须是数字（字节），留空表示不限"))

        editor.draft.minSizeText = "100"
        let requeryDeadline = Date().addingTimeInterval(1)
        while counter.counted.count < 2, Date() < requeryDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(counter.counted.count, 2)
        XCTAssertEqual(editor.hitCountState, .count(2))
    }

    /// 部分卷未索引：继续统计已索引卷，并用说明代替「禁用计数」。
    func testSpotlightIndexStatusNotesPartialCoverage() {
        let status = SpotlightIndexStatus(
            indexedScopes: [URL(fileURLWithPath: "/")],
            unindexedVolumes: ["数据"])
        XCTAssertEqual(status.partialNote, "部分卷未索引：数据")
        XCTAssertFalse(status.isFullyUnindexed)
        XCTAssertEqual(status.searchScopes.count, 1)
        XCTAssertEqual((status.searchScopes.first as? URL)?.path, "/")

        let full = SpotlightIndexStatus(
            indexedScopes: [URL(fileURLWithPath: "/")], unindexedVolumes: [])
        XCTAssertNil(full.partialNote)
        XCTAssertFalse(full.isFullyUnindexed)

        let none = SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: ["数据"])
        XCTAssertTrue(none.isFullyUnindexed)
        XCTAssertNil(none.partialNote, "全部未索引时应走 unavailable，而不是部分说明")
    }

    func testHitCountStateShowsPartialCoverageNote() {
        let text = SmartFolderHitCountState.partialCount(9, note: "部分卷未索引：数据").displayText
        XCTAssertTrue(text.contains("预计命中 9"), text)
        XCTAssertTrue(text.contains("部分卷未索引"), text)
        XCTAssertFalse(text.contains("无法统计"), "部分索引不应禁用计数：\(text)")
    }

    /// 显示校验消息后窗口必须变高，不能再用隐藏标签测出的高度裁切消息。
    func testValidationMessageGrowsSheetInsteadOfClipping() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: FakeHitCounter(),
            availableTags: { [] },
            debounce: 0)
        editor.loadWindow()
        let window = try XCTUnwrap(editor.window)
        defer { window.orderOut(nil) }
        let initialHeight = try XCTUnwrap(window.contentView).frame.height

        XCTAssertEqual(editor.save(), .invalid("请输入智能文件夹名称"))
        let expanded = try XCTUnwrap(window.contentView).frame.height
        XCTAssertGreaterThan(expanded, initialHeight,
                             "显示校验消息后窗口必须变高，而不是裁切文本")
    }

    /// 编辑器不自持：结束回调恰好一次，重复的 didEndSheet / willClose 不得再触发。
    func testEditorDismissCallbackFiresExactlyOnce() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: FakeHitCounter(),
            availableTags: { [] },
            debounce: 0)
        editor.loadWindow()
        let window = try XCTUnwrap(editor.window)
        defer { window.orderOut(nil) }
        editor.draft.name = "报表"
        var dismissals = 0
        editor.onDismiss = { dismissals += 1 }

        guard case .saved = editor.save() else { return XCTFail("保存应成功") }
        let deadline = Date().addingTimeInterval(1)
        while dismissals == 0, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(dismissals, 1)

        editor.windowDidEndSheet(Notification(name: NSWindow.didEndSheetNotification,
                                              object: window))
        editor.windowWillClose(Notification(name: NSWindow.willCloseNotification,
                                            object: window))
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(dismissals, 1, "完成回调必须恰好一次")
    }

    // MARK: - Task 4：结果页（Spotlight 路径 → FileEntry）

    func testEntriesBuiltFromSpotlightPaths() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smartq-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("报表.png")
        try Data().write(to: url)

        let entries = SmartFolderQueryController.entries(from: [url.path])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "报表.png")
        XCTAssertFalse(entries[0].isDirectory)
    }

    /// 查询结果里可能有已被删除/移走的 stale 路径：必须跳过，且保持 Spotlight 顺序。
    func testEntriesSkipMissingPathsAndKeepSpotlightOrder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smartq-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("b.pdf")
        try Data(repeating: 0x41, count: 12).write(to: file)
        let subdir = dir.appendingPathComponent("子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: true)
        let missing = dir.appendingPathComponent("missing.txt")

        let entries = SmartFolderQueryController.entries(
            from: [subdir.path, missing.path, file.path])
        XCTAssertEqual(entries.map(\.name), ["子目录", "b.pdf"])
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertFalse(entries[0].isFile)
        XCTAssertFalse(entries[1].isDirectory)
        XCTAssertTrue(entries[1].isFile)
        XCTAssertEqual(entries[1].size, 12)
        XCTAssertLessThan(abs(entries[1].modificationDate.timeIntervalSinceNow), 60)
    }

    /// 智能文件夹是虚拟目录：新建/粘贴/拖入都必须被纯策略拒绝；普通目录全部放行。
    func testReadOnlyPolicyBlocksOnlyWriteActionsInSmartFolder() {
        let changes: [SmartFolderActionPolicy.Change] = [
            .newFolder, .paste, .dropIn, .duplicate, .directoryTool,
        ]
        for change in changes {
            XCTAssertFalse(SmartFolderActionPolicy.isAllowed(change, isSmartFolder: true),
                           "\(change) 不应写入智能文件夹")
            XCTAssertTrue(SmartFolderActionPolicy.isAllowed(change, isSmartFolder: false))
        }
    }

    func testSmartFolderTabSessionTitleUsesSmartFolderName() {
        let folder = SmartFolder(url: URL(fileURLWithPath: "/tmp/报表.savedSearch"),
                                 name: "报表",
                                 criteria: SmartFolderCriteria(nameContains: "报表"))
        var state = PaneState()
        state.path = folder.url.path
        state.smartFolder = folder

        XCTAssertTrue(state.isSmartFolder)
        XCTAssertEqual(PaneTabSession(state: state).title, "报表")

        state.smartFolder = nil
        XCTAssertFalse(state.isSmartFolder)
    }

    // MARK: - Task 4 评审修复：C1 未索引不可用 / I2 生命周期 / I3 复用 / I4 选中 / I5 重载 / I6 元数据

    private func makeQueryFolder(_ name: String = "报表") -> SmartFolder {
        SmartFolder(url: URL(fileURLWithPath: "/tmp/\(name)-\(UUID()).savedSearch"),
                    name: name,
                    criteria: SmartFolderCriteria(nameContains: name))
    }

    private func makeQueryEntry(_ name: String, size: UInt64 = 1) -> FileEntry {
        FileEntry(path: "/tmp/smartq-\(UUID())/\(name)", name: name,
                  isDirectory: false, isFile: true, size: size)
    }

    /// C1 纯决策：全部未索引 → 不可用（规格 §5.5 文案），不得回退成全本机查询。
    func testSpotlightAvailabilityDecisionRejectsFullyUnindexed() {
        let none = SmartFolderAvailability.resolve(
            SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: ["数据"]))
        XCTAssertFalse(none.isAvailable)
        XCTAssertEqual(none.unavailableMessage,
                       "该卷未建立 Spotlight 索引，智能文件夹结果不可用")
        XCTAssertTrue(none.searchScopes.isEmpty)
        XCTAssertNil(none.partialNote)

        let scope = URL(fileURLWithPath: "/")
        let partial = SmartFolderAvailability.resolve(
            SpotlightIndexStatus(indexedScopes: [scope], unindexedVolumes: ["数据"]))
        XCTAssertTrue(partial.isAvailable)
        XCTAssertNil(partial.unavailableMessage)
        XCTAssertEqual(partial.partialNote, "部分卷未索引：数据")
        XCTAssertEqual((partial.searchScopes.first as? URL)?.path, "/")

        let full = SmartFolderAvailability.resolve(
            SpotlightIndexStatus(indexedScopes: [scope], unindexedVolumes: []))
        XCTAssertTrue(full.isAvailable)
        XCTAssertNil(full.partialNote)
    }

    /// C1：全部未索引时不得启动查询，并在 PaneState 落下显式不可用状态；
    /// 列表的浮层/描述必须显示规格 §5.5 的中文文案。
    func testSmartFolderLoadShowsUnavailableWhenFullyUnindexed() {
        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { completion in
            completion(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: ["数据"]))
        }

        vm.loadSmartFolder(folder)

        XCTAssertEqual(driver.startCount, 0, "完全未索引时不得启动 Spotlight 查询")
        XCTAssertEqual(vm.state.smartFolderUnavailableMessage,
                       "该卷未建立 Spotlight 索引，智能文件夹结果不可用")
        XCTAssertFalse(vm.state.isLoading)
        XCTAssertTrue(vm.state.files.isEmpty)
        XCTAssertNotNil(vm.state.smartFolder)

        let descriptor = FFPaneStateDescriptor.make(from: vm.state)
        XCTAssertEqual(descriptor.title, "智能文件夹不可用")
        XCTAssertEqual(descriptor.subtitle,
                       "该卷未建立 Spotlight 索引，智能文件夹结果不可用")
        XCTAssertFalse(descriptor.showsRetry)
    }

    /// C1：部分卷未索引时用探测到的 searchScopes 继续查询，并显示非阻塞说明。
    func testPartialSpotlightIndexUsesScopesAndShowsPartialNote() {
        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        let scope = URL(fileURLWithPath: "/")
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { completion in
            completion(SpotlightIndexStatus(indexedScopes: [scope],
                                            unindexedVolumes: ["数据"]))
        }

        vm.loadSmartFolder(folder)

        XCTAssertEqual(driver.startCount, 1)
        XCTAssertEqual(driver.lastSearchScopes.count, 1)
        XCTAssertEqual((driver.lastSearchScopes.first as? URL)?.path, "/")
        XCTAssertEqual(vm.state.smartFolderStatusNote, "部分卷未索引：数据")

        driver.emit([makeQueryEntry("报表.png")])
        XCTAssertEqual(vm.state.files.count, 1)
        XCTAssertEqual(vm.state.smartFolderStatusNote, "部分卷未索引：数据")
    }

    /// I2：隐藏/切走时停查询但保留虚拟源；再次刷新（标签激活路径）重新启动。
    func testSmartFolderQuerySuspendsAndResumes() {
        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { $0(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: [])) }
        vm.loadSmartFolder(folder)
        driver.emit([makeQueryEntry("报表.png")])

        vm.suspendSmartFolderQuery()

        XCTAssertEqual(driver.stopCount, 1)
        XCTAssertEqual(vm.state.smartFolder?.url, folder.url, "暂停不得丢失虚拟源")
        XCTAssertEqual(vm.state.files.count, 1, "暂停不得清空已显示结果")

        vm.refresh()

        XCTAssertEqual(driver.startCount, 2, "文件标签重新激活/刷新后必须重启查询")
        XCTAssertEqual(vm.state.smartFolder?.url, folder.url)
    }

    func testSuspendIsNoOpOutsideSmartFolder() {
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }

        vm.suspendSmartFolderQuery()

        XCTAssertEqual(driver.stopCount, 0)
    }

    /// I3：复用只匹配文件标签；工具标签即使带着同 URL 状态也不参与，
    /// 且 `updateActiveState` 不得把文件会话写进工具标签；URL 先标准化。
    func testSmartFolderReuseSkipsToolTabsAndNormalizesURLs() {
        let folder = makeQueryFolder()
        var toolState = PaneState()
        toolState.smartFolder = folder
        var toolSession = PaneTabSession(state: toolState)
        toolSession.content = .tool(.settings)
        let store = PaneTabsStore(initial: toolSession)

        XCTAssertNil(store.firstFileTabIndex(matchingSmartFolder: folder))

        var fileState = PaneState()
        fileState.path = "/tmp"
        store.updateActiveState(fileState)
        XCTAssertEqual(store.active.state.path, "", "工具标签的会话不得被文件状态覆盖")
        XCTAssertNotNil(store.active.state.smartFolder)

        // `/tmp/子目录/../报表.savedSearch` 与 `/tmp/报表.savedSearch` 是同一文件。
        let aliasURL = URL(fileURLWithPath: "/tmp/子目录/../" + folder.url.lastPathComponent)
        var aliasState = PaneState()
        aliasState.smartFolder = SmartFolder(url: aliasURL, name: folder.name,
                                             criteria: folder.criteria)
        store.add(PaneTabSession(state: aliasState))

        XCTAssertEqual(store.firstFileTabIndex(matchingSmartFolder: folder), 1)
    }

    /// I4：实时更新时按「当前选中」保留，而不是加载时快照。
    func testLiveQueryUpdateKeepsCurrentSelection() {
        let folder = makeQueryFolder()
        let a = makeQueryEntry("a.png")
        let b = makeQueryEntry("b.png")
        let c = makeQueryEntry("c.png")
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { $0(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: [])) }

        vm.loadSmartFolder(folder)
        driver.emit([a, b])
        vm.state.selectedFiles = [a]
        driver.emit([a, b, c])

        XCTAssertEqual(vm.state.selectedFiles.map(\.path), [a.path],
                       "实时更新不得用加载时快照覆盖用户当前选中")

        vm.state.selectedFiles = [b]
        driver.emit([b, c])
        XCTAssertEqual(vm.state.selectedFiles.map(\.path), [b.path])
    }

    /// I5：重载保留面板搜索/标签筛选，已有数据时不闪 loading。
    func testSmartFolderReloadPreservesFiltersAndDoesNotFlashLoading() {
        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { $0(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: [])) }

        vm.loadSmartFolder(folder)
        XCTAssertTrue(vm.state.isLoading, "首次进入应显示加载")
        driver.emit([makeQueryEntry("报表.png"), makeQueryEntry("明细.pdf")])
        XCTAssertFalse(vm.state.isLoading)

        vm.state.searchQuery = "报表"
        vm.state.tagFilters = [Tag(name: "工作", color: "#0a84ff")]
        vm.reloadSmartFolder()

        XCTAssertEqual(vm.state.searchQuery, "报表")
        XCTAssertEqual(vm.state.tagFilters.map(\.name), ["工作"])
        XCTAssertFalse(vm.state.isLoading, "已有数据时重载不得清空列表或闪 loading")
        XCTAssertEqual(vm.state.files.count, 2, "重载期间旧结果必须保持可见")
        XCTAssertEqual(driver.startCount, 2)
    }

    /// I6：FileEntry 的 size/date 直接来自 Spotlight 元数据，不再对每条路径 stat。
    func testSmartFolderEntriesUseMetadataWithoutDiskStat() {
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        let created = Date(timeIntervalSince1970: 1_600_000_000)
        let item = SmartFolderQueryItem(
            path: "/definitely/missing/报表.png", name: "报表.png",
            isDirectory: false, isSymlink: false, isHidden: false,
            size: 4096, modificationDate: modified, creationDate: created)

        let result = SmartFolderQueryController.entries(fromItems: [item])

        XCTAssertEqual(result.entries.count, 1)
        XCTAssertEqual(result.entries[0].size, 4096)
        XCTAssertEqual(result.entries[0].modificationDate, modified)
        XCTAssertEqual(result.entries[0].creationDate, created)
        XCTAssertNil(result.truncationMessage)
    }

    func testVeryLargeSmartFolderResultIsCappedWithMessage() {
        let count = SmartFolderQueryController.maxResults + 1
        let items = (0..<count).map { index in
            SmartFolderQueryItem(path: "/tmp/f\(index).png", name: "f\(index).png",
                                 isDirectory: false, isSymlink: false, isHidden: false,
                                 size: 1, modificationDate: Date(), creationDate: Date())
        }

        let result = SmartFolderQueryController.entries(fromItems: items)

        XCTAssertEqual(result.entries.count, SmartFolderQueryController.maxResults)
        XCTAssertEqual(result.truncationMessage,
                       "结果超过 5000 项，仅显示前 5000 项，可用更精确的条件缩小范围")
    }

    /// Minor：智能文件夹结果不是真实目录，不得触发标签规则自动运行。
    func testSmartFolderLoadCompletionDoesNotScheduleTagRules() {
        let entry = makeQueryEntry("报表.png")
        XCTAssertFalse(TagRuleService.shouldScheduleAutoRun(
            userInfo: ["path": "/tmp/x", "entries": [entry], "isSmartFolder": true]))
        XCTAssertTrue(TagRuleService.shouldScheduleAutoRun(
            userInfo: ["path": "/tmp/x", "entries": [entry]]))
        XCTAssertFalse(TagRuleService.shouldScheduleAutoRun(userInfo: nil))

        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { $0(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: [])) }
        let observed = expectation(description: "paneDidFinishLoading 携带 isSmartFolder")
        observed.assertForOverFulfill = false
        let token = NotificationCenter.default.addObserver(
            forName: .paneDidFinishLoading, object: nil, queue: .main) { note in
                if note.userInfo?["isSmartFolder"] as? Bool == true {
                    observed.fulfill()
                }
            }
        defer { NotificationCenter.default.removeObserver(token) }

        vm.loadSmartFolder(folder)
        driver.emit([entry])
        wait(for: [observed], timeout: 1)
    }

    /// SF-3 遗留：父窗口关闭时，sheet 代理的 willClose 不会送达编辑器；
    /// 必须观察宿主窗口的 willCloseNotification 才能释放编辑器（否则发起方永远持有它）。
    func testEditorDismissesWhenPresentingWindowCloses() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: FakeHitCounter(),
            availableTags: { [] },
            debounce: 0)
        editor.loadWindow()
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        defer {
            parent.orderOut(nil)
            editor.window?.orderOut(nil)
        }
        var dismissals = 0
        editor.onDismiss = { dismissals += 1 }

        XCTAssertTrue(editor.present(asSheetFor: parent))
        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: parent)
        let deadline = Date().addingTimeInterval(1)
        while dismissals == 0, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(dismissals, 1, "父窗口关闭后必须释放编辑器")

        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: parent)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(dismissals, 1, "完成回调必须恰好一次")
    }

    // MARK: - 整个分支评审修复（C1 / I1–I7）

    /// I4：predicate 与 RawQuery 都无条件排除文件夹（对齐 FinderFilesOnly），
    /// 不只扩展名条件；`RawQuery` 的排除子句可被解析器识别并忽略（不破坏无损判定）。
    func testPredicateAlwaysExcludesFoldersAndRawQueryAgrees() {
        let criteria = SmartFolderCriteria(nameContains: "报表")
        let predicate = SmartFolderQuery.predicate(for: criteria)
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("kMDItemContentType"))
        XCTAssertTrue(format.contains("public.folder"))

        XCTAssertFalse(predicate.evaluate(with: [
            "kMDItemFSName": "报表文件夹", "kMDItemContentType": "public.folder",
        ]), "名称条件命中的文件夹也必须被排除")
        XCTAssertTrue(predicate.evaluate(with: [
            "kMDItemFSName": "报表.pdf", "kMDItemContentType": "public.pdf",
        ]))

        let raw = SmartFolderQuery.rawQuery(for: criteria)
        XCTAssertTrue(raw.hasPrefix("kMDItemContentType != \"public.folder\""),
                      "RawQuery 必须带上与 FinderFilesOnly 等价的文件夹排除：\(raw)")
        let parsed = SmartFolderQuery.parse(rawQuery: raw)
        XCTAssertEqual(parsed?.criteria, criteria)
        XCTAssertEqual(parsed?.isLossless, true, "自写 RawQuery 的排除子句不得被当成未识别条件")
    }

    /// C1：外部 `.savedSearch` 的 RawQuery 混合可识别/不可识别子句时标为非无损；
    /// 改名必须字节级搬动文件（条件不丢），编辑器 update 必须拒绝。
    func testNonLosslessRenameMovesBytesVerbatimAndRefusesUpdate() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("外部.savedSearch")
        let raw = "kMDItemFSName == \"*报表*\"cd && kMDItemUserTags == \"工作\" "
            + "&& kMDItemContentType == \"com.adobe.pdf\""
        let plist: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": raw,
            "RawQueryDict": ["FinderFilesOnly": true, "RawQuery": raw],
        ]
        try PropertyListSerialization
            .data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless, "混有无法识别子句的外部文件必须标为非无损")
        XCTAssertEqual(folder.criteria.nameContains, "报表")
        XCTAssertEqual(folder.criteria.tags, ["工作"])

        let renamed = try XCTUnwrap(service.rename(folder, to: "外部改名"))
        XCTAssertEqual(renamed.name, "外部改名")
        XCTAssertFalse(renamed.isLossless, "改名不是「条件已完整识别」")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得重新序列化")
        let reread = try XCTUnwrap(SavedSearchCodec.read(url: renamed.url))
        XCTAssertFalse(reread.isLossless)
        XCTAssertEqual(reread.criteria.nameContains, "报表")
        XCTAssertEqual(reread.criteria.tags, ["工作"])

        XCTAssertThrowsError(
            try service.update(renamed, name: "外部改名",
                               criteria: SmartFolderCriteria(nameContains: "新条件"))
        ) { error in
            guard case SmartFolderServiceError.notEditable = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        // 编辑器保存路径同样拒绝，并给出明确中文文案。
        let editor = FFSmartFolderEditorSheetController(
            folder: renamed, initialCriteria: nil, service: service)
        editor.draft.name = "外部改名"
        editor.draft.nameContains = "新条件"
        guard case .failed(let message) = editor.save() else {
            return XCTFail("非无损文件夹的编辑器保存必须失败")
        }
        XCTAssertTrue(message.contains("无法识别的条件"), message)
    }

    /// C1 终审加固：非扩展名的 OR 组（例如两个名称子串）不是本 App 能无损重写的条件。
    /// 旧实现会把它误读成一个 nameContains 子句并当作已识别。
    func testNonExtensionOrGroupIsNonLosslessAndRenamePreservesBytes() throws {
        let raw = "kMDItemUserTags == \"工作\" "
            + "&& (kMDItemFSName == \"*报表*\"cd || kMDItemFSName == \"*账单*\"cd)"
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertFalse(parsed.isLossless, "非扩展名 OR 组不能被当作完整识别")
        XCTAssertEqual(parsed.criteria.tags, ["工作"])
        XCTAssertNil(parsed.criteria.nameContains, "OR 组不得被截断成单个名称条件")

        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("名称或.savedSearch")
        try writeExternalSavedSearch(rawQuery: raw, to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)
        let renamed = try XCTUnwrap(service.rename(folder, to: "名称或改名"))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得重写掉 OR 组")
    }

    /// C1 终审加固：重复的已识别条件键（两条 `kMDItemFSName`）会互相覆盖，
    /// 必须标为非无损；改名同样保留原始字节。
    func testDuplicateFSNameClausesAreNonLosslessAndRenamePreservesBytes() throws {
        let raw = "kMDItemFSName == \"*报表*\"cd && kMDItemFSName == \"*账单*\"cd "
            + "&& kMDItemUserTags == \"工作\""
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertFalse(parsed.isLossless, "重复条件键必须标为非无损")
        XCTAssertEqual(parsed.criteria.nameContains, "报表", "第一条仍然可读，但不完整")
        XCTAssertEqual(parsed.criteria.tags, ["工作"])

        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("重复名称.savedSearch")
        try writeExternalSavedSearch(rawQuery: raw, to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)
        let renamed = try XCTUnwrap(service.rename(folder, to: "重复名称改名"))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得丢掉重复条件")
    }

    /// C1 残留：括号内的 AND（名称组）整体不是本 App 能重写的条件。
    /// 旧实现去掉外层括号后把组内 `&& ...` 留在同一个子句里，`stringValue` 把剩余内容
    /// 吞进名称值（垃圾条件）却仍判为无损。必须是：名称条件为空、非无损、改名保留字节。
    func testParenthesizedAndNameGroupIsNonLosslessAndRenamePreservesBytes() throws {
        let raw = "kMDItemUserTags == \"工作\" "
            + "&& (kMDItemFSName == \"*报表*\"cd && kMDItemFSName == \"*账单*\"cd)"
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertFalse(parsed.isLossless, "括号内 AND 组不能被当作完整识别")
        XCTAssertEqual(parsed.criteria.tags, ["工作"])
        XCTAssertNil(parsed.criteria.nameContains, "组内剩余内容不得被吞进名称值")

        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("括号名称与.savedSearch")
        try writeExternalSavedSearch(rawQuery: raw, to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)
        let renamed = try XCTUnwrap(service.rename(folder, to: "括号名称与改名"))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得重写掉括号内 AND 组")
    }

    /// C1 残留：括号内的 AND（标签组）同样非无损，且不得产出拼接了组内文本的垃圾标签。
    func testParenthesizedAndTagGroupIsNonLosslessAndRenamePreservesBytes() throws {
        let raw = "(kMDItemFSName == \"*报表*\"cd "
            + "&& (kMDItemUserTags == \"工作\" && kMDItemUserTags == \"账单\"))"
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertFalse(parsed.isLossless, "括号内标签 AND 组不能被当作完整识别")
        XCTAssertEqual(parsed.criteria.nameContains, "报表")
        XCTAssertTrue(parsed.criteria.tags.isEmpty,
                      "组内剩余内容不得被吞进标签值：\(parsed.criteria.tags)")

        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("括号标签与.savedSearch")
        try writeExternalSavedSearch(rawQuery: raw, to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)
        let renamed = try XCTUnwrap(service.rename(folder, to: "括号标签与改名"))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得重写掉括号内 AND 组")
    }

    /// C1 残留：`$time.iso(...)` 内部的嵌套 `&&` 不是日期的一部分。
    /// `ISO8601DateFormatter` 会解析前缀、忽略尾随垃圾，旧实现把整条日期子句判为无损，
    /// 重写时静默丢掉 `iso(...)` 内的名称条件。必须是：非无损、日期为空、改名保留字节。
    func testNestedConnectorInsideISODateIsNonLosslessAndRenamePreservesBytes() throws {
        let raw = "kMDItemUserTags == \"工作\" "
            + "&& kMDItemFSContentChangeDate >= $time.iso(2026-10-31T10:00:00Z "
            + "&& kMDItemFSName == \"*报表*\"cd)"
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertFalse(parsed.isLossless, "iso(...) 内的嵌套条件不能被当作合法日期")
        XCTAssertEqual(parsed.criteria.tags, ["工作"])
        XCTAssertNil(parsed.criteria.modifiedAfter,
                     "尾随内容不得被 ISO8601DateFormatter 静默忽略")

        // 无连接符的尾随垃圾同样不是合法日期。
        let trailing = "kMDItemUserTags == \"工作\" "
            + "&& kMDItemFSContentChangeDate >= $time.iso(2026-10-31T10:00:00Zx)"
        let trailingParsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: trailing))
        XCTAssertFalse(trailingParsed.isLossless, "iso(...) 后的任意尾随文本都必须非无损")
        XCTAssertNil(trailingParsed.criteria.modifiedAfter)

        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("嵌套日期.savedSearch")
        try writeExternalSavedSearch(rawQuery: raw, to: url)
        let originalBytes = try Data(contentsOf: url)

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)
        let renamed = try XCTUnwrap(service.rename(folder, to: "嵌套日期改名"))
        XCTAssertEqual(try Data(contentsOf: renamed.url), originalBytes,
                       "非无损改名必须字节级移动，不得丢弃 iso(...) 内的条件")
    }

    /// 日期锚定的对照：规范的 `$time.iso(...)` 仍是无损条件，日期精确恢复。
    func testWellFormedISODateQueryRemainsLossless() throws {
        let expected = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-10-31T10:00:00Z"))
        let raw = "kMDItemUserTags == \"工作\" "
            + "&& kMDItemFSContentChangeDate >= $time.iso(2026-10-31T10:00:00Z)"
        let parsed = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: raw))
        XCTAssertTrue(parsed.isLossless)
        XCTAssertEqual(parsed.criteria.tags, ["工作"])
        XCTAssertEqual(parsed.criteria.modifiedAfter, expected)

        // 本 App 自己写出的日期条件也必须逐字符往返（含双日期上下界）。
        let criteria = SmartFolderCriteria(
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作"])
        let generated = SmartFolderQuery.rawQuery(for: criteria)
        let roundTripped = try XCTUnwrap(SmartFolderQuery.parse(rawQuery: generated))
        XCTAssertTrue(roundTripped.isLossless)
        XCTAssertEqual(roundTripped.criteria, criteria)
    }

    /// 控制级回归（I5）：设置智能文件夹状态后，大标题必须显示「名称 · 智能」；
    /// 旧实现按 `state.path.lastPathComponent` 会显示「报表.savedSearch」。
    /// 详情栏的当前目录必须是 `.savedSearch` 所在目录，而不是文件本身。
    @MainActor
    func testControllerTitleHeaderUsesSmartFolderNameNotSavedSearch() throws {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        controller.leftPaneViewModel.navigate(to: dir.path)
        XCTAssertTrue(waitUntil(timeout: 10) {
            !controller.leftPaneViewModel.state.isLoading
                && controller.leftPaneViewModel.state.path == dir.path
        }, "初始目录未加载完成")

        let folder = SmartFolder(url: dir.appendingPathComponent("报表.savedSearch"),
                                 name: "报表",
                                 criteria: SmartFolderCriteria(nameContains: "报表"))
        var state = controller.leftPaneViewModel.state
        state.smartFolder = folder
        state.path = folder.url.path
        state.files = []
        controller.leftPaneViewModel.state = state

        XCTAssertTrue(waitUntil(timeout: 5) {
            controller.titleHeader(for: .left)?.titleForTesting == "报表 · 智能"
        }, "大标题仍是路径式标题：\(controller.titleHeader(for: .left)?.titleForTesting ?? "nil")")
        XCTAssertFalse(controller.titleHeader(for: .left)?.titleForTesting.contains("savedSearch") ?? true)
        // Wave 1：底坞读取的目录由窗口级 model 的载荷给出（不再有每面板一份的 bar）。
        // 载荷里的目录必须是智能文件夹**所在目录**，而不是那个 `.savedSearch` 文件。
        controller.refreshWindowDock()
        let dockDirectory = controller.windowDockCoordinator.model.payload.directoryPath
        XCTAssertEqual(dockDirectory, dir.standardizedFileURL.path)
    }

    private func writeExternalSavedSearch(rawQuery: String, to url: URL) throws {
        let plist: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": rawQuery,
            "RawQueryDict": ["FinderFilesOnly": true, "RawQuery": rawQuery],
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url, options: .atomic)
    }

    /// I1：后退/前进经过 `.savedSearch` 路径时重新进入虚拟源，而不是当目录打开报错。
    func testBackAndForwardReenterSmartFolderInsteadOfDirectory() {
        let folder = makeQueryFolder()
        let vm = PaneViewModel()
        let driver = FakeSmartFolderQueryDriver()
        vm.makeSmartFolderQueryDriver = { driver }
        vm.smartFolderIndexProbe = { $0(SpotlightIndexStatus(indexedScopes: [], unindexedVolumes: [])) }

        vm.loadSmartFolder(folder)
        XCTAssertEqual(driver.startCount, 1)
        driver.emit([makeQueryEntry("报表.png")])

        vm.navigate(to: "/tmp")
        XCTAssertFalse(vm.isSmartFolder)
        XCTAssertEqual(vm.state.path, "/tmp")

        XCTAssertTrue(vm.goBack())
        XCTAssertTrue(vm.isSmartFolder, "后退到 `.savedSearch` 路径必须重新进入虚拟源")
        XCTAssertEqual(vm.state.smartFolder?.url, folder.url)
        XCTAssertEqual(vm.state.path, folder.url.path)
        XCTAssertEqual(driver.startCount, 2)

        XCTAssertTrue(vm.goForward())
        XCTAssertFalse(vm.isSmartFolder)
        XCTAssertEqual(vm.state.path, "/tmp")
    }

    /// I3：解析失败的 `.savedSearch` 进入 unreadable 列表，不被静默丢弃；目录变化触发 reload。
    func testServiceListsUnreadableSavedSearchesAndReloadsOnChange() throws {
        let dir = try makeTempServiceDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("坏.savedSearch")
        try Data("not a plist".utf8).write(to: bad)

        let source = FakeSmartFolderChangeSource()
        let service = SmartFolderService(directory: dir, changeSource: source)
        XCTAssertEqual(source.starts, 1)

        let good = try XCTUnwrap(service.create(name: "报表",
                                                criteria: SmartFolderCriteria(nameContains: "报表")))
        XCTAssertEqual(service.folders.map(\.name), ["报表"])
        XCTAssertEqual(service.unreadableFolders.map(\.standardizedFileURL),
                       [bad.standardizedFileURL])
        _ = good

        var posts = 0
        let token = NotificationCenter.default.addObserver(
            forName: .smartFoldersDidChange, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        // 模拟 Finder 新建一个智能文件夹，随后 watcher 触发 reload。
        let externalURL = dir.appendingPathComponent("Finder 新建.savedSearch")
        try SavedSearchCodec.write(
            SmartFolder(url: externalURL, name: "Finder 新建",
                        criteria: SmartFolderCriteria(nameContains: "Finder")),
            to: externalURL)
        source.fire()

        let deadline = Date().addingTimeInterval(1)
        while service.folders.count < 2, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(Set(service.folders.map(\.name)), ["报表", "Finder 新建"])
        XCTAssertEqual(posts, 1, "外部变化触发一次变更通知")

        // 内容未变时激活/重复 reload 不广播（避免每次激活重建侧栏）。
        service.reload()
        XCTAssertEqual(posts, 1)
    }

    /// I5：大标题/面包屑显示「名称 · 智能」，不是 `.savedSearch` 文件名。
    func testHeaderTitleShowsSmartFolderNameAndMarker() {
        let folder = SmartFolder(url: URL(fileURLWithPath: "/tmp/报表.savedSearch"),
                                 name: "报表",
                                 criteria: SmartFolderCriteria(nameContains: "报表"))
        XCTAssertEqual(SmartFolderDisplay.headerTitle(folder), "报表 · 智能")
        XCTAssertFalse(SmartFolderDisplay.headerTitle(folder).contains("savedSearch"))

        let segments = FFBreadcrumbSegments.makeSmartFolder(name: folder.name,
                                                            path: folder.url.path)
        XCTAssertEqual(segments.map(\.name), ["报表 · 智能"])
        XCTAssertFalse(segments.map(\.name).joined().contains(".savedSearch"))
        XCTAssertEqual(segments.first?.path, folder.url.path)

        // 面板大标题走同一个纯函数：智能文件夹 → 「名称 · 智能」；普通路径沿用旧逻辑。
        XCTAssertEqual(SmartFolderDisplay.paneTitle(path: folder.url.path, smartFolder: folder),
                       "报表 · 智能")
        XCTAssertEqual(SmartFolderDisplay.paneTitle(path: "/Users/me/文档", smartFolder: nil), "文档")
        // N00（2026-12-02）：根目录标题统一走 `FileManager.displayName(atPath: "/")`，
        // 不再硬编码 "Macintosh HD"（本机卷名是 Iris，硬编码会让侧栏与卡片头不同源）。
        XCTAssertEqual(SmartFolderDisplay.paneTitle(path: "/", smartFolder: nil),
                       FFVolumeDisplayName.root)
        XCTAssertFalse(FFVolumeDisplayName.root.isEmpty, "根卷显示名不得为空")

        // 详情栏只接受目录安全路径：智能文件夹给 `.savedSearch` 所在目录。
        XCTAssertEqual(SmartFolderDisplay.detailsDirectoryPath(path: folder.url.path,
                                                                smartFolder: folder),
                       "/tmp")
        XCTAssertEqual(SmartFolderDisplay.detailsDirectoryPath(path: "/Users/me/文档",
                                                                smartFolder: nil),
                       "/Users/me/文档")
    }

    /// I6：目录消费者（上次路径持久化 / 全局搜索根 / 目录工具）不得使用虚拟路径。
    func testDirectoryConsumersIgnoreSmartFolderIdentityPath() {
        let path = "/tmp/报表.savedSearch"
        XCTAssertEqual(SmartFolderActionPolicy.directoryPath(path, isSmartFolder: false), path)
        XCTAssertNil(SmartFolderActionPolicy.directoryPath(path, isSmartFolder: true))

        for change in [SmartFolderActionPolicy.Change.lastPathPersistence,
                       .globalSearchRoot, .directoryTool] {
            XCTAssertFalse(SmartFolderActionPolicy.isAllowed(change, isSmartFolder: true))
            XCTAssertTrue(SmartFolderActionPolicy.isAllowed(change, isSmartFolder: false))
        }

        // 工具可用性决策：智能文件夹 → 空目录路径 → 目录类工具「先进入文件夹」。
        FFToolRegistry.registerBuiltInsIfNeeded()
        let smartContext = FFToolContext(
            activePane: .left,
            currentPath: SmartFolderActionPolicy.directoryPath(path, isSmartFolder: true) ?? "",
            selection: [], window: nil)
        let realContext = FFToolContext(activePane: .left, currentPath: path,
                                        selection: [], window: nil)
        let duplicateAvailability: (FFToolContext) -> FFToolAvailability? = { context in
            FFToolRegistry.shared.availableTools(for: context)
                .first { $0.0.id == "duplicate-scan" }?.1
        }
        XCTAssertEqual(duplicateAvailability(smartContext), .needsFolder)
        XCTAssertEqual(duplicateAvailability(realContext), .available)
    }

    /// I7：提取阶段达到上限后停止，截断标记单独携带（items 已被截到上限）。
    func testMetadataExtractionTruncationFlagProducesMessage() {
        let items = (0..<3).map { index in
            SmartFolderQueryItem(path: "/tmp/f\(index).png", name: "f\(index).png",
                                 isDirectory: false, isSymlink: false, isHidden: false,
                                 size: 1, modificationDate: Date(), creationDate: Date())
        }
        let truncated = SmartFolderQueryController.entries(fromItems: items, truncated: true)
        XCTAssertEqual(truncated.entries.count, 3)
        XCTAssertEqual(truncated.truncationMessage, SmartFolderQueryController.truncationText)
        XCTAssertNil(SmartFolderQueryController.entries(fromItems: items).truncationMessage)
    }
}

/// 目录变化来源替身：记录 start 并在测试里手动触发（避免真实 FSEvents）。
final class FakeSmartFolderChangeSource: SmartFolderChangeSource {
    var onChange: (() -> Void)?
    private(set) var starts = 0
    private(set) var stops = 0

    func start() { starts += 1 }
    func stop() { stops += 1 }
    func fire() { onChange?() }
}

/// 查询驱动替身：记录 start/stop 次数，允许测试逐次推送结果（模拟实时更新）。
final class FakeSmartFolderQueryDriver: SmartFolderQueryDriving {
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var lastCriteria: SmartFolderCriteria?
    private(set) var lastSearchScopes: [Any] = []
    private var handler: ((SmartFolderQueryResult) -> Void)?

    func start(criteria: SmartFolderCriteria,
               searchScopes: [Any],
               handler: @escaping (SmartFolderQueryResult) -> Void) {
        startCount += 1
        lastCriteria = criteria
        lastSearchScopes = searchScopes
        self.handler = handler
    }

    func stop() {
        stopCount += 1
        handler = nil
    }

    func emit(_ entries: [FileEntry], truncationMessage: String? = nil) {
        handler?(SmartFolderQueryResult(entries: entries,
                                        truncationMessage: truncationMessage))
    }
}

/// 命中数计数器替身：记录调用并允许测试手动完成。
private final class FakeHitCounter: SmartFolderHitCounting {
    private(set) var counted: [SmartFolderCriteria] = []
    private var completions: [(criteria: SmartFolderCriteria,
                               completion: (SmartFolderHitCountState) -> Void)] = []
    var onCount: ((SmartFolderCriteria) -> Void)?
    /// 非 nil 时在 count 调用内同步完成（用于只验证调度/防抖的用例）。
    var autoComplete: SmartFolderHitCountState?

    func count(criteria: SmartFolderCriteria,
               completion: @escaping (SmartFolderHitCountState) -> Void) {
        counted.append(criteria)
        completions.append((criteria, completion))
        onCount?(criteria)
        if let autoComplete {
            completion(autoComplete)
        }
    }

    func cancel() {}

    func completion(for criteria: SmartFolderCriteria) -> ((SmartFolderHitCountState) -> Void)? {
        completions.last { $0.criteria == criteria }?.completion
    }
}
