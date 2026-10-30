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
    func testEmptyCriteriaPredicateAndRawQueryMatchNothing() {
        let criteria = SmartFolderCriteria()
        let predicate = SmartFolderQuery.predicate(for: criteria)
        XCTAssertEqual(predicate.predicateFormat, "FALSEPREDICATE")
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemFSName": "任意.pdf"]))
        XCTAssertEqual(SmartFolderQuery.rawQuery(for: criteria), "false")
        XCTAssertEqual(SmartFolderQuery.criteria(fromRawQuery: "false"), criteria)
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
        XCTAssertEqual(raw, "kMDItemUserTags == \"工作\"")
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
        XCTAssertEqual(raw, "(kMDItemFSName == \"*.png\"cd || kMDItemFSName == \"*.pdf\"cd)")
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

    func testPlistWithoutAnyCriteriaReadsAsEmptyCriteria() throws {
        let url = makeTempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CompatibleVersion": 1], format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.criteria, SmartFolderCriteria())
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

    /// 人工 Finder 探针夹具：固定路径，供 Step 6 用 `open` 打开（不弹任何授权对话框）。
    func testWritesProbeFixtureForFinderGate() throws {
        let url = URL(fileURLWithPath: "/tmp/ff-smartfolder-probe.savedSearch")
        let criteria = SmartFolderCriteria(nameContains: "report", extensions: ["txt"])
        try SavedSearchCodec.write(SmartFolder(url: url, name: "report", criteria: criteria), to: url)
        XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: url)).criteria, criteria)
    }
}
