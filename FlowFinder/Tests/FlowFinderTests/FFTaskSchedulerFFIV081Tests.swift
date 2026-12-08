import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 4.1：task_scheduler FFI 接线 + 全链原子 FFCopyUndo

/// 两部分：
/// 1. `CoreBridge.submitTask` / `TaskSchedulerManager.submitTask` 真的能打通 Rust 调度器
///    （提交 → 列表里出现 → 取消 → 状态变 Cancelled）；
/// 2. `FFCopyUndoBatch` 的全有或全无：预检跳过、失败回滚、三类结果分开报。
final class FFTaskSchedulerFFIV081Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        // 每个用例从干净历史开始，避免上一个用例的任务干扰断言。
        try? CoreBridge.shared.clearCompletedTasks()
    }

    // MARK: - 1. FFI 提交链路

    func testSubmitTaskReturnsNumericID() throws {
        let id = try CoreBridge.shared.submitTask(name: "scan", description: "单元测试扫描", priority: 1)
        XCTAssertFalse(id.isEmpty, "提交成功必须返回任务 id")
        XCTAssertNotNil(Int(id), "Rust 侧 id 是十进制数字字符串，Swift 侧必须能解析；实际 \(id)")
    }

    func testSubmittedTaskAppearsInList() throws {
        let id = try CoreBridge.shared.submitTask(name: "index", description: "出现在列表里", priority: 0)
        let tasks = CoreBridge.shared.listTasks()
        XCTAssertTrue(tasks.contains { $0.id == id }, "刚提交的任务必须能在 listTasks 里找到（id=\(id)）")
    }

    func testSubmitRejectsUnknownTaskType() {
        // Rust `TaskType::from_str` 不认这个名字 → ff_task_submit 返回 FF_ERR_GENERIC。
        XCTAssertThrowsError(try CoreBridge.shared.submitTask(name: "not-a-real-task"))
    }

    func testCancelSubmittedTask() throws {
        let id = try CoreBridge.shared.submitTask(name: "scan", priority: 1)
        try CoreBridge.shared.cancelTask(taskId: id)
        let tasks = CoreBridge.shared.listTasks()
        if let task = tasks.first(where: { $0.id == id }) {
            // 任务可能在 cancel 之前就跑完了（scan 很快）；两种终态都算取消生效。
            XCTAssertTrue(task.status == .cancelled || task.status == .completed,
                          "取消后退不到 Cancelled 也至少应是 Completed，实际 \(task.status)")
        }
    }

    func testManagerSubmitForwardsToBridge() throws {
        // 管理器是唯一调用方入口：成功时刷新列表并返回 id。
        let id = TaskSchedulerManager.shared.submitTask(type: "scan", description: "管理器转发", priority: 1)
        let unwrapped = try XCTUnwrap(id, "管理器必须把 id 透传出来")
        // refreshTasks() 内部把 @Published 赋值 hop 到主队列（避免在轮询队列改 UI 状态），
        // 单测里主队列不会自己跑——必须显式把 runloop 转一会儿，再断言。
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        XCTAssertTrue(TaskSchedulerManager.shared.allTasks.contains { $0.id == unwrapped },
                      "管理器提交后必须刷新任务列表并包含该 id（实际 \(TaskSchedulerManager.shared.allTasks.map(\.id))）")
    }

    func testManagerSubmitReturnsNilForBadType() {
        // 失败不抛给 UI，只写日志并返回 nil（调用方据此保持界面稳定）。
        XCTAssertNil(TaskSchedulerManager.shared.submitTask(type: "definitely-not-a-type"))
    }

    // MARK: - 2. 全链原子撤销

    private var root: URL!
    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff41-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        root = url
        return url
    }

    /// 假废纸篓：把文件真的搬到 `<root>/.trash/` 下，restore 再搬回。
    /// 用真实文件系统而不是只记调用次数——回滚是否真的把文件搬回去必须验。
    private final class FakeTrash: FFTrashRestoring {
        let bin: URL
        var failOnIndex: Int?
        private var callCount = 0
        init(bin: URL) { self.bin = bin }

        func trashReturningLocation(_ url: URL) throws -> URL {
            if let failOnIndex, callCount == failOnIndex {
                callCount += 1
                throw NSError(domain: "FakeTrash", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "模拟第 \(callCount) 条失败"])
            }
            callCount += 1
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let dest = bin.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: dest)
            return dest
        }

        func restore(from trashURL: URL, to original: URL) throws {
            try FileManager.default.moveItem(at: trashURL, to: original)
        }
    }


    func testBatchUndoTrashesAllUnchanged() throws {
        let dir = try makeRoot()
        var pairs: [(src: String, dst: String)] = []
        var receipts: [String: FFCopyReceipt] = [:]
        for name in ["a.txt", "b.txt", "c.txt"] {
            let dst = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: dst)
            pairs.append((src: "/src/\(name)", dst: dst.path))
            receipts[dst.path] = try FFCopyReceipt.read(dst)
        }
        let trash = FakeTrash(bin: dir.appendingPathComponent(".trash"))
        let result = FFCopyUndoBatch.undo(pairs: pairs, receipts: receipts, remover: trash)

        XCTAssertEqual(result.trashed.count, 3)
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertTrue(result.rolledBack.isEmpty)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.isAtomicSuccess)
        for pair in pairs {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pair.dst), "应已移入废纸篓：\(pair.dst)")
        }
    }

    /// 预检：目标被改过的一条必须跳过，且**其余照常撤**——但整体不报原子成功。
    func testBatchUndoSkipsChangedAndKeepsOthers() throws {
        let dir = try makeRoot()
        let changed = dir.appendingPathComponent("changed.txt")
        let intact = dir.appendingPathComponent("intact.txt")
        try Data("v1".utf8).write(to: changed)
        try Data("v1".utf8).write(to: intact)
        var receipts: [String: FFCopyReceipt] = [:]
        receipts[changed.path] = try FFCopyReceipt.read(changed)
        receipts[intact.path] = try FFCopyReceipt.read(intact)
        // 改动 changed：写更长内容，确保 size 变化
        try Data("v2-changed".utf8).write(to: changed)

        let trash = FakeTrash(bin: dir.appendingPathComponent(".trash"))
        let result = FFCopyUndoBatch.undo(
            pairs: [(src: "/src/c.txt", dst: changed.path), (src: "/src/i.txt", dst: intact.path)],
            receipts: receipts, remover: trash)

        XCTAssertEqual(result.skipped, [changed.path], "被改动的一条必须跳过")
        XCTAssertEqual(result.trashed, [intact.path], "未改动的一条照常撤")
        XCTAssertTrue(FileManager.default.fileExists(atPath: changed.path), "被改动的文件绝不能删")
        XCTAssertFalse(result.isAtomicSuccess, "有跳过就不是原子成功")
    }

    /// 全有或全无：第 2 条 trash 失败 → 第 1 条必须被搬回原位。
    func testBatchUndoRollsBackWhenMidwayFailure() throws {
        let dir = try makeRoot()
        var pairs: [(src: String, dst: String)] = []
        var receipts: [String: FFCopyReceipt] = [:]
        for name in ["one.txt", "two.txt"] {
            let dst = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: dst)
            pairs.append((src: "/src/\(name)", dst: dst.path))
            receipts[dst.path] = try FFCopyReceipt.read(dst)
        }
        let trash = FakeTrash(bin: dir.appendingPathComponent(".trash"))
        trash.failOnIndex = 1   // 第二条失败
        let result = FFCopyUndoBatch.undo(pairs: pairs, receipts: receipts, remover: trash)

        XCTAssertNotNil(result.failure)
        XCTAssertTrue(result.trashed.isEmpty, "失败时不能报「已撤销」")
        XCTAssertEqual(result.rolledBack, [pairs[0].dst], "第一条必须被搬回原位")
        for pair in pairs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: pair.dst),
                          "回滚后两份都必须还在原位：\(pair.dst)")
        }
    }

    /// 没有凭证（复制失败）一律跳过，绝不盲删。
    func testBatchUndoWithoutReceiptSkipsEverything() throws {
        let dir = try makeRoot()
        let dst = dir.appendingPathComponent("noreceipt.txt")
        try Data("x".utf8).write(to: dst)
        let result = FFCopyUndoBatch.undo(
            pairs: [(src: "/src/x.txt", dst: dst.path)],
            receipts: [:],
            remover: FakeTrash(bin: dir.appendingPathComponent(".trash")))

        XCTAssertEqual(result.skipped, [dst.path])
        XCTAssertTrue(result.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.path))
    }
}