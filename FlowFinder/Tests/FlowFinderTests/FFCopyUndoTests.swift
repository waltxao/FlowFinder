import XCTest
@testable import FlowFinder

final class FFCopyUndoTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private struct StagedTrash: FFTrashRestoring {
        func trashReturningLocation(_ url: URL) throws -> URL {
            let trash = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: trash)
            return trash
        }
        func restore(from trashURL: URL, to original: URL) throws {
            try FileManager.default.moveItem(at: trashURL, to: original)
        }
    }

    func testRedoCopySkipsChangedOrReoccupiedDestination() throws {
        let src = root.appendingPathComponent("src")
        try Data([1]).write(to: src)
        for scenario in ["modified", "replaced", "normal"] {
            let dst = root.appendingPathComponent(scenario)
            try FileManager.default.copyItem(at: src, to: dst)
            let receipts = FFCopyReceiptBox(FFCopyReceipt.readAll(paths: [dst.path]))
            let replay = FFCopyReplay([(src.path, dst.path)], receipts: receipts, remover: StagedTrash())
            if scenario == "modified" { try Data([2, 3]).write(to: dst) }
            XCTAssertEqual(replay.perform(undo: true).isEmpty, scenario != "modified")
            if scenario == "replaced" { try Data([2, 3]).write(to: dst) }
            XCTAssertEqual(replay.perform(undo: false).isEmpty, scenario != "replaced")
            XCTAssertEqual(try Data(contentsOf: dst), scenario == "normal" ? Data([1]) : Data([2, 3]))
            _ = replay.perform(undo: true)
            XCTAssertEqual(FileManager.default.fileExists(atPath: dst.path), scenario != "normal")
        }
    }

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

    // MARK: - I1: receipts are captured only for a fully successful batch

    func testCaptureGateAllowsFullSuccess() {
        XCTAssertTrue(FFCopyCaptureGate.shouldCapture(success: 1, total: 1))
        XCTAssertTrue(FFCopyCaptureGate.shouldCapture(success: 3, total: 3))
    }

    /// 部分失败时不能捕获凭证：替换冲突下失败的目标仍是用户原有文件，
    /// 按存在性捕获会让 ⌘Z 把这份原有文件移入废纸篓。
    func testCaptureGateRejectsPartialSuccess() {
        XCTAssertFalse(FFCopyCaptureGate.shouldCapture(success: 2, total: 3))
        XCTAssertFalse(FFCopyCaptureGate.shouldCapture(success: 0, total: 3))
    }

    func testCaptureGateRejectsEmptyBatch() {
        XCTAssertFalse(FFCopyCaptureGate.shouldCapture(success: 0, total: 0))
    }

    // MARK: - M1: identifier comparison fails closed

    /// 凭证里存了资源标识、当前读取却拿不到标识时必须判为不匹配（不能退化成 size+mtime）。
    func testIdentifierMatchFailsClosedWhenStoredPresentCurrentMissing() {
        XCTAssertFalse(FFCopyReceipt.identifiersMatch(NSObject(), nil))
    }

    /// 当前有标识、凭证没有：同样无法证明是同一份文件，不匹配。
    func testIdentifierMatchFailsClosedWhenStoredMissingCurrentPresent() {
        XCTAssertFalse(FFCopyReceipt.identifiersMatch(nil, NSObject()))
    }

    /// 双方都没有资源标识（部分网络卷）时才退化为 size+mtime 判定。
    func testIdentifierMatchAcceptsBothMissing() {
        XCTAssertTrue(FFCopyReceipt.identifiersMatch(nil, nil))
    }

    func testIdentifierMatchAcceptsEqualIdentifier() {
        let identifier = NSObject()
        XCTAssertTrue(FFCopyReceipt.identifiersMatch(identifier, identifier))
        XCTAssertFalse(FFCopyReceipt.identifiersMatch(identifier, NSObject()))
    }

    func testMatchesRejectsDifferentIdentifierWhenBothPresent() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let read = try FFCopyReceipt.read(dst)
        let receipt = FFCopyReceipt(
            destination: read.destination,
            fileSize: read.fileSize,
            modified: read.modified,
            identifier: NSObject(),
            isDirectory: read.isDirectory,
            capturedAt: read.capturedAt)
        XCTAssertFalse(receipt.matchesCurrentFile())
    }

    /// 凭证没有标识、当前能读到标识时同样无法证明是同一份文件：fail closed。
    func testMatchesRejectsWhenReceiptHasNoIdentifierButCurrentDoes() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let read = try FFCopyReceipt.read(dst)
        let receipt = FFCopyReceipt(
            destination: read.destination,
            fileSize: read.fileSize,
            modified: read.modified,
            identifier: nil,
            isDirectory: read.isDirectory,
            capturedAt: read.capturedAt)
        XCTAssertFalse(receipt.matchesCurrentFile())
    }

    // MARK: - 目录凭证：子项内容变化时不得撤销删除

    func testUndoTrashesUnchangedDirectory() throws {
        let dir = root.appendingPathComponent("copied-folder")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: dir.appendingPathComponent("a.txt"))
        let receipt = try FFCopyReceipt.read(dir)
        XCTAssertTrue(receipt.isDirectory)
        let trash = FakeTrash()
        XCTAssertTrue(try FFCopyUndoPolicy.undo(receipt, remover: trash))
        // URL 对目录可能带尾部斜杠，按最后路径组件比对，避免表示差异。
        XCTAssertEqual(trash.trashed.count, 1)
        XCTAssertEqual(trash.trashed.first?.lastPathComponent, "copied-folder")
    }

    func testUndoSkipsWhenChildContentChanged() throws {
        let dir = root.appendingPathComponent("copied-folder")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let child = dir.appendingPathComponent("a.txt")
        try Data("hello".utf8).write(to: child)
        let receipt = try FFCopyReceipt.read(dir)
        // 目录自身 size/mtime/身份不变，只有子文件 mtime 变化。
        Thread.sleep(forTimeInterval: 0.02)
        try Data("changed-inside".utf8).write(to: child)
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: FakeTrash()))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testUndoSkipsWhenChildAddedAfterCapture() throws {
        let dir = root.appendingPathComponent("copied-folder")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let receipt = try FFCopyReceipt.read(dir)
        Thread.sleep(forTimeInterval: 0.02)
        try Data("new".utf8).write(to: dir.appendingPathComponent("new.txt"))
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: FakeTrash()))
    }

    func testUndoSkipsWhenNestedChildChanged() throws {
        let dir = root.appendingPathComponent("copied-folder")
        let nested = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let child = nested.appendingPathComponent("deep.txt")
        try Data("hello".utf8).write(to: child)
        let receipt = try FFCopyReceipt.read(dir)
        Thread.sleep(forTimeInterval: 0.02)
        try Data("changed-deep".utf8).write(to: child)
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: FakeTrash()))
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
