import XCTest
@testable import FlowFinder

final class FFCopyUndoTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private final class FakeTrash: FFMovingToTrash {
        var trashed: [URL] = []
        func trash(_ url: URL) throws { trashed.append(url) }
    }

    func testUndoTrashesUnchangedDestination() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        let trash = FakeTrash()
        XCTAssertTrue(try FFCopyUndoPolicy.undo(receipt, remover: trash))
        XCTAssertEqual(trash.trashed, [dst])
    }

    func testUndoSkipsWhenDestinationChanged() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        try Data("changed!".utf8).write(to: dst)
        let trash = FakeTrash()
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: trash))
        XCTAssertTrue(trash.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.path))
    }

    func testUndoSkipsWhenDestinationMissing() throws {
        let dst = root.appendingPathComponent("gone.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        try FileManager.default.removeItem(at: dst)
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: FakeTrash()))
    }

    // MARK: - Batch capture used by every call site

    /// 批量捕获只为存在的目标生成凭证（复制失败/目标缺失 => 没有凭证 => 撤销跳过）。
    func testBatchCaptureSkipsMissingDestinations() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let missing = root.appendingPathComponent("missing.txt").path
        let receipts = FFCopyReceipt.readAll(paths: [dst.path, missing])
        XCTAssertEqual(Set(receipts.keys), [dst.path])
    }

    /// 重做会新建目标文件，旧凭证必须失效；刷新后的凭证才允许撤销。
    func testReceiptBoxRefreshedAfterRecopyCanBeUndone() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let box = FFCopyReceiptBox(FFCopyReceipt.readAll(paths: [dst.path]))
        let trash = FakeTrash()

        // 模拟重做：目标被重新生成为不同内容，旧凭证不再匹配。
        try Data("new content".utf8).write(to: dst)
        XCTAssertFalse(try FFCopyUndoPolicy.undo(box.snapshot()[dst.path]!, remover: trash))
        XCTAssertTrue(trash.trashed.isEmpty)

        // 重做完成时（仍在 undoRedoQueue 上）刷新凭证，撤销才会删除。
        box.replace(withPaths: [dst.path])
        XCTAssertTrue(try FFCopyUndoPolicy.undo(box.snapshot()[dst.path]!, remover: trash))
        XCTAssertEqual(trash.trashed, [dst])
    }
}
