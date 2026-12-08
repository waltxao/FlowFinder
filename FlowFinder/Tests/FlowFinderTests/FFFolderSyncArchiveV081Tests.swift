import AppKit
import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 4.2：folder_sync + archive_ops

/// 三层覆盖：
/// 1. Swift 解码（喂固定 JSON，不依赖 FFI）；
/// 2. 真实 FFI 往返（临时目录比对 / 打包 / 零解压列出）；
/// 3. 卡片视图（结果灌入、摘要文案、空态）。
final class FFFolderSyncArchiveV081Tests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff42-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func write(_ name: String, _ body: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(body.utf8).write(to: url)
        return url
    }

    // MARK: - 1. 解码

    func testDecodeSyncDiffJSON() throws {
        let json = """
        {"entries":[
          {"relative_path":"a.txt","status":"left_only","left_size":3,"right_size":null,"is_directory":false},
          {"relative_path":"b/c.txt","status":"identical","left_size":10,"right_size":10,"is_directory":false}
        ],"summary":{"left_only":1,"right_only":0,"left_newer":0,"right_newer":0,"mismatch":0,"identical":1},"actionable":1}
        """
        let diff = try FFFolderSyncService.decode(json)
        XCTAssertEqual(diff.entries.count, 2)
        XCTAssertEqual(diff.entries[0].status, .leftOnly)
        XCTAssertEqual(diff.entries[0].leftSize, 3)
        XCTAssertNil(diff.entries[0].rightSize)
        XCTAssertEqual(diff.entries[1].relativePath, "b/c.txt")
        XCTAssertEqual(diff.summary.actionableCount, 1)
        XCTAssertEqual(diff.summary.summaryText, "1 仅左侧")
    }

    /// Rust 的 `actionable` 与摘要合计不一致时必须报错，而不是悄悄用错值。
    func testDecodeRejectsInconsistentActionable() {
        let json = """
        {"entries":[],"summary":{"left_only":2,"right_only":0,"left_newer":0,"right_newer":0,"mismatch":0,"identical":0},"actionable":7}
        """
        XCTAssertThrowsError(try FFFolderSyncService.decode(json))
    }

    func testDecodeRejectsUnknownStatus() {
        let json = """
        {"entries":[{"relative_path":"x","status":"bogus","left_size":1,"right_size":null,"is_directory":false}],
         "summary":{"left_only":1,"right_only":0,"left_newer":0,"right_newer":0,"mismatch":0,"identical":0},"actionable":1}
        """
        XCTAssertThrowsError(try FFFolderSyncService.decode(json))
    }

    // MARK: - 2. 真实 FFI

    func testRealDiffFindsBothSides() throws {
        let left = root.appendingPathComponent("L")
        let right = root.appendingPathComponent("R")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: right, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: left.appendingPathComponent("only-left.txt"))
        try Data("abcd".utf8).write(to: right.appendingPathComponent("only-right.txt"))

        let diff = try FFFolderSyncService.diff(left: left.path, right: right.path)
        XCTAssertEqual(diff.summary.leftOnly, 1)
        XCTAssertEqual(diff.summary.rightOnly, 1)
        XCTAssertEqual(diff.summary.actionableCount, 2)
        let actionable = FFFolderSyncService.actionableEntries(diff)
        XCTAssertEqual(actionable.count, 2)
    }

    func testRealDiffFailsOnMissingRoot() {
        let left = root.appendingPathComponent("exists")
        try? FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        XCTAssertThrowsError(try FFFolderSyncService.diff(
            left: left.path,
            right: root.appendingPathComponent("missing").path))
    }

    func testArchiveCreateAndListRoundtrip() throws {
        let a = try write("a.txt", "hello")
        let zip = root.appendingPathComponent("out.zip")
        let count = try FFArchiveService.create(sources: [a.path], destination: zip.path)
        XCTAssertEqual(count, 1)

        let entries = try FFArchiveService.list(zipPath: zip.path)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "a.txt")
        XCTAssertEqual(entries[0].size, 5)
        XCTAssertEqual(entries[0].displayName, "a.txt")
    }

    func testArchiveDirectoryKeepsStructure() throws {
        _ = try write("folder/inner/x.txt", "x")
        let dir = root.appendingPathComponent("folder")
        let zip = root.appendingPathComponent("folder.zip")
        try FFArchiveService.create(sources: [dir.path], destination: zip.path)
        let names = try FFArchiveService.list(zipPath: zip.path).map(\.name)
        XCTAssertTrue(names.contains { $0.hasSuffix("inner/x.txt") },
                      "目录递归必须保留结构：\(names)")
    }

    func testArchiveEmptySourcesThrows() {
        XCTAssertThrowsError(try FFArchiveService.create(sources: [],
                                                        destination: root.appendingPathComponent("x.zip").path))
    }

    func testArchiveListRejectsNonZip() throws {
        let bogus = try write("notzip.txt", "definitely not a zip")
        XCTAssertThrowsError(try FFArchiveService.list(zipPath: bogus.path))
    }

    func testDecodeArchiveListJSON() throws {
        let json = """
        [{"name":"a.txt","size":5,"is_directory":false},
         {"name":"dir/","size":0,"is_directory":true}]
        """
        let entries = try FFArchiveService.decodeList(json)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries[1].isDirectory)
    }

    func testSuggestedZipNameShape() {
        let name = FFArchiveService.suggestedZipName(
            date: Date(timeIntervalSince1970: 1_765_000_000))
        XCTAssertTrue(name.hasPrefix("DropStack-"), name)
        XCTAssertTrue(name.hasSuffix(".zip"), name)
        XCTAssertEqual(name.count, "DropStack-".count + 13 + ".zip".count,
                       "yyyyMMdd-HHmm 是 13 个字符：\(name)")
    }

    // MARK: - 3. 卡片视图

    @MainActor
    func testCardShowsOnlyActionableEntries() {
        let card = FFFolderSyncCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        let diff = FFSyncDiff(
            entries: [
                FFSyncDiffEntry(relativePath: "only.txt", status: .leftOnly,
                                leftSize: 3, rightSize: nil, isDirectory: false),
                FFSyncDiffEntry(relativePath: "same.txt", status: .identical,
                                leftSize: 10, rightSize: 10, isDirectory: false),
            ],
            summary: FFSyncSummary(leftOnly: 1, rightOnly: 0, leftNewer: 0,
                                   rightNewer: 0, mismatch: 0, identical: 1))
        card.apply(diff)
        XCTAssertEqual(card.entryCountForTesting, 1, "identical 项不进列表")
        XCTAssertEqual(card.summaryTextForTesting, "1 仅左侧")
    }

    @MainActor
    func testCardCompareRequiresBothPaths() {
        let card = FFFolderSyncCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        var fired = 0
        card.onCompare = { _, _ in fired += 1 }
        card.triggerCompareForTesting()
        XCTAssertEqual(fired, 0, "两侧为空不得触发比对")
        XCTAssertEqual(card.summaryTextForTesting, "两侧目录都要填")

        card.setPathsForTesting(left: "/tmp/l", right: "/tmp/r")
        card.triggerCompareForTesting()
        XCTAssertEqual(fired, 1)
    }

    @MainActor
    func testCardClearResetsState() {
        let card = FFFolderSyncCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        let diff = FFSyncDiff(
            entries: [FFSyncDiffEntry(relativePath: "a", status: .rightOnly,
                                      leftSize: nil, rightSize: 1, isDirectory: false)],
            summary: FFSyncSummary(leftOnly: 0, rightOnly: 1, leftNewer: 0,
                                   rightNewer: 0, mismatch: 0, identical: 0))
        card.apply(diff)
        XCTAssertEqual(card.entryCountForTesting, 1)
        card.clear()
        XCTAssertEqual(card.entryCountForTesting, 0)
        XCTAssertEqual(card.summaryTextForTesting, "选择两个目录后开始比对")
    }
}