import XCTest
@testable import FlowFinder

final class FFTaskServiceTests: XCTestCase {

    private func task(id: String = "1",
                      completed: Int64 = 0,
                      total: Int64 = 100,
                      state: FFTaskState = .running) -> FFTask {
        FFTask(id: id, title: "Copy", detail: "a.txt",
               completedBytes: completed, totalBytes: total,
               state: state, startedAt: Date())
    }

    func testProgressPublishesAndCompletes() {
        let service = FFTaskService()
        var item = task()
        service.upsert(item)
        XCTAssertEqual(service.tasks.count, 1)

        item.completedBytes = 100
        item.state = .finished
        service.upsert(item)
        XCTAssertEqual(service.tasks.count, 1)
        XCTAssertEqual(service.tasks.first?.state, .finished)
        XCTAssertEqual(service.tasks.first?.progress, 1)
    }

    func testCancelMarksStateAndInvokesHandler() {
        let service = FFTaskService()
        service.upsert(task())
        var cancelled = false
        service.setCancelHandler(for: "1") { cancelled = true }

        service.cancel("1")

        XCTAssertEqual(service.tasks.first?.state, .cancelled)
        XCTAssertTrue(cancelled)
    }

    func testRetryResetsProgressAndInvokesHandler() {
        let service = FFTaskService()
        service.upsert(task(completed: 100, state: .failed("disk full")))
        var retried = false
        service.setRetryHandler(for: "1") { retried = true }

        service.retry("1")

        XCTAssertEqual(service.tasks.first?.state, .queued)
        XCTAssertEqual(service.tasks.first?.completedBytes, 0)
        XCTAssertTrue(retried)
    }

    func testRemoveFinishedKeepsActiveTasks() {
        let service = FFTaskService()
        service.upsert(task(id: "done", state: .finished))
        service.upsert(task(id: "run", state: .running))
        service.removeFinished()
        XCTAssertEqual(service.tasks.map(\.id), ["run"])
    }

    func testLateProgressCannotReviveFinishedTask() {
        let service = FFTaskService()
        var item = task(completed: 100, state: .finished)
        service.upsert(item)

        item.state = .running
        item.completedBytes = 40
        service.upsert(item)

        XCTAssertEqual(service.tasks.first?.state, .finished)
        XCTAssertEqual(service.tasks.first?.completedBytes, 100)
    }

    // MARK: - N06（2026-12-02）任务面板收口

    /// 历史条数上限：只淘汰最旧的**已完成**条目，进行中的任务永远不被挤掉。
    ///
    /// 顶栏任务环 + 任务面板会把每一批复制的记录都留在列表里，没有上限时
    /// 一次上万文件的大批量操作就能让面板堆出几千行，滚动与 @Published 刷新一起变卡。
    func testHistoryIsTrimmedToLimitWithoutDroppingActiveTasks() {
        let service = FFTaskService()
        for index in 0..<60 {
            service.upsert(task(id: "done-\(index)", completed: 100, state: .finished))
        }
        XCTAssertEqual(service.tasks.count, FFTaskService.historyLimit,
                       "已完成历史必须夹到 \(FFTaskService.historyLimit) 条（实测 \(service.tasks.count)）")
        XCTAssertEqual(service.tasks.first?.id, "done-10", "淘汰的必须是最旧那批")
        XCTAssertEqual(service.tasks.last?.id, "done-59", "新条目必须保留")

        // 进行中的任务不占淘汰额度：挤掉的是更旧的历史，而不是它们。
        for index in 0..<3 {
            service.upsert(task(id: "run-\(index)", state: .running))
        }
        XCTAssertEqual(service.tasks.count, FFTaskService.historyLimit,
                       "总数仍须夹在 \(FFTaskService.historyLimit) 条（实测 \(service.tasks.count)）")
        for index in 0..<3 {
            XCTAssertTrue(service.tasks.contains { $0.id == "run-\(index)" },
                          "进行中的任务不得被历史淘汰（run-\(index)）")
        }
        XCTAssertEqual(service.tasks.filter { !$0.isActive }.count, FFTaskService.historyLimit - 3,
                       "腾出的名额只能从已完成历史里扣")
    }

    /// 撤销一次性 + 幂等：连点两下只回滚一次；不可撤销的类型永远不给撤销入口。
    func testUndoIsIdempotentAndLimitedToUndoableKinds() {
        let service = FFTaskService()
        var movable = task(id: "mv", completed: 100, state: .finished)
        movable.operationKind = .move
        service.upsert(movable)
        var undoCount = 0
        service.setUndoHandler(for: "mv") { undoCount += 1 }

        XCTAssertTrue(service.canUndo("mv"), "已进终态 + 可撤销类型 + 有闭包 → 可撤销")
        service.undo("mv")
        XCTAssertTrue(service.tasks.first?.isUndone ?? false)
        XCTAssertFalse(service.canUndo("mv"), "撤销后不得再可撤销")
        service.undo("mv")
        XCTAssertEqual(undoCount, 1, "连点两下只能回滚一次（实测 \(undoCount) 次）")

        // 移到废纸篓不可凭「源 + 目标」回滚：即便注入了闭包也不该给撤销入口。
        var trashed = task(id: "tr", completed: 100, state: .finished)
        trashed.operationKind = .trash
        service.upsert(trashed)
        service.setUndoHandler(for: "tr") { undoCount += 1 }
        XCTAssertFalse(service.canUndo("tr"), "不可撤销类型不得给撤销入口")
        service.undo("tr")
        XCTAssertEqual(undoCount, 1, "不可撤销类型调 undo 必须是空操作")
    }
}
