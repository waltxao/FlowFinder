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

    func testPredicateEmptyCriteriaMatchesEverything() {
        let predicate = SmartFolderQuery.predicate(for: SmartFolderCriteria())
        XCTAssertEqual(predicate.predicateFormat, "TRUEPREDICATE")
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
        XCTAssertTrue(raw.contains("kMDItemFSName == \"*.png\""))
        XCTAssertTrue(raw.contains("kMDItemFSName == \"*.pdf\""))
        XCTAssertTrue(raw.contains("kMDItemFSSize >= 100"))
        XCTAssertTrue(raw.contains("kMDItemFSSize <= 10000"))
        XCTAssertTrue(raw.contains("kMDItemFSContentChangeDate >= $time.iso("))
        XCTAssertTrue(raw.contains("kMDItemFSContentChangeDate <= $time.iso("))
        XCTAssertTrue(raw.contains("kMDItemUserTags == \"工作\""))
    }

    func testRawQueryEmptyCriteriaIsFalse() {
        XCTAssertEqual(SmartFolderQuery.rawQuery(for: SmartFolderCriteria()), "false")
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

    /// 人工 Finder 探针夹具：固定路径，供 Step 6 用 `open` 打开（不弹任何授权对话框）。
    func testWritesProbeFixtureForFinderGate() throws {
        let url = URL(fileURLWithPath: "/tmp/ff-smartfolder-probe.savedSearch")
        let criteria = SmartFolderCriteria(nameContains: "report", extensions: ["txt"])
        try SavedSearchCodec.write(SmartFolder(url: url, name: "report", criteria: criteria), to: url)
        XCTAssertEqual(try XCTUnwrap(SavedSearchCodec.read(url: url)).criteria, criteria)
    }
}
