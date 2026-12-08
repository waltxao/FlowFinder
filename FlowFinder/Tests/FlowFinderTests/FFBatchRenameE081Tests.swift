import XCTest
import AppKit
@testable import FlowFinder

/// E05（2026-11-27）· 批量重命名的纯数据层：改名规则、预览、冲突判定、图例。
///
/// 这套断言直接替代旧窗口里「靠 NSTableView 数行数」的验证方式：
/// 冲突判定是唯一会毁数据的逻辑，必须在毫秒级钉死，而不是靠跑窗口看红字。
final class FFBatchRenameE081Tests: XCTestCase {

    private func file(_ name: String, dir: String = "/tmp/ff-e05-a") -> FileEntry {
        FileEntry(path: dir + "/" + name, name: name, isDirectory: false)
    }

    // MARK: - 三种改名模式

    func testPatternModeKeepsNameExtAndPadsIndex() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "{index:3}-{name}.{ext}"
        XCTAssertEqual(draft.newName(for: file("a.png"), index: 0), "001-a.png")
        XCTAssertEqual(draft.newName(for: file("b.jpg"), index: 11), "012-b.jpg")

        // 无扩展名时不得生成尾点（旧实现踩过）。
        draft.pattern = "{name}.{ext}"
        XCTAssertEqual(draft.newName(for: file("README"), index: 0), "README")
    }

    func testSequenceModeKeepsOriginalExtensionCase() {
        var draft = FFBatchRenameDraft()
        draft.mode = .sequence
        draft.prefix = "IMG_"
        draft.suffix = ""
        draft.startIndex = 1
        draft.step = 2
        XCTAssertEqual(draft.newName(for: file("a.JPG"), index: 0), "IMG_1.JPG",
                       "扩展名大小写必须原样保留")
        XCTAssertEqual(draft.newName(for: file("b.heic"), index: 3), "IMG_7.heic")

        // 空前缀 + 空后缀是合法的（不得凭空冒出 IMG_）。
        draft.prefix = ""
        XCTAssertEqual(draft.newName(for: file("a.txt"), index: 0), "1.txt")
    }

    func testCaseChangeOnlyTouchesStem() {
        var draft = FFBatchRenameDraft()
        draft.mode = .caseChange
        draft.caseOption = .upper
        XCTAssertEqual(draft.newName(for: file("readme.md"), index: 0), "README.md",
                       "只转主体，扩展名不动")
        draft.caseOption = .lower
        XCTAssertEqual(draft.newName(for: file("README.MD"), index: 0), "readme.MD")
    }

    // MARK: - 冲突判定

    func testSameDirectoryCollisionIsBlockingAndExplainsWho() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "same"
        let rows = draft.preview(entries: [file("one.txt"), file("two.txt")],
                                 existingNames: [:])
        XCTAssertEqual(rows.count, 2)
        XCTAssertNotNil(rows[0].conflict, "两行改成同名必须报冲突")
        XCTAssertEqual(rows[0].conflict, rows[1].conflict,
                       "同一场冲突的两行要给出一致原因")
        XCTAssertTrue(rows[0].conflict?.contains("one.txt") ?? false,
                      "原因里必须点名撞了谁，实测 \(rows[0].conflict ?? "nil")")
        XCTAssertFalse(FFBatchRenameDraft.canRename(rows), "有冲突不得执行")
    }

    func testCrossDirectorySelectionIsJudgedPerDirectory() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "blocker.txt"
        let rows = draft.preview(entries: [file("one.txt", dir: "/tmp/a"),
                                         file("one.txt", dir: "/tmp/b")],
                                  existingNames: ["/tmp/a": ["blocker.txt"]])
        XCTAssertNotNil(rows[0].conflict, "a 目录里已有 blocker.txt，必须报冲突")
        XCTAssertNil(rows[1].conflict, "b 目录不该被 a 目录的判定连坐")
    }

    func testEmptyNameIsConflict() {
        var draft = FFBatchRenameDraft()
        draft.pattern = ""
        let rows = draft.preview(entries: [file("one.txt")], existingNames: [:])
        XCTAssertEqual(rows[0].conflict, "新名称为空")
        XCTAssertFalse(FFBatchRenameDraft.canRename(rows))
    }

    // MARK: - 扩展名提示

    func testExtensionRewriteIsWarnedButNotBlocking() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "{name}.{ext}areadme"
        let rows = draft.preview(entries: [file("script.py")], existingNames: [:])
        XCTAssertTrue(rows[0].extensionWarning?.contains("pyareadme") ?? false,
                      "提示要写明会变成什么扩展名，实测 \(rows[0].extensionWarning ?? "nil")")
        XCTAssertNil(rows[0].conflict, "改扩展名只提示，不拦下")
        XCTAssertTrue(FFBatchRenameDraft.canRename(rows), "只有警告时仍允许执行")
    }

    // MARK: - 图例与执行门槛

    func testLegendStatesConflictCount() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "{name}"
        let clean = draft.preview(entries: [file("a.txt")], existingNames: [:])
        XCTAssertTrue(FFBatchRenameDraft.legend(clean).contains("无冲突"))

        draft.pattern = "same"
        let dirty = draft.preview(entries: [file("a.txt"), file("b.txt")],
                                  existingNames: [:])
        XCTAssertTrue(FFBatchRenameDraft.legend(dirty).contains("2 处冲突"),
                      "图例必须报出数量，实测 \(FFBatchRenameDraft.legend(dirty))")
    }

    func testNoChangeMeansNoRename() {
        var draft = FFBatchRenameDraft()
        draft.pattern = "{name}.{ext}"
        let rows = draft.preview(entries: [file("a.txt")], existingNames: [:])
        XCTAssertEqual(rows[0].oldName, rows[0].newName)
        XCTAssertFalse(rows[0].isChanged)
        XCTAssertFalse(FFBatchRenameDraft.canRename(rows), "没有任何改动时不得执行")
    }

    func testSequenceStepAndStartAreHonoured() {
        var draft = FFBatchRenameDraft()
        draft.mode = .sequence
        draft.prefix = "p"
        draft.startIndex = 10
        draft.step = 5
        let rows = draft.preview(entries: [file("a.txt"), file("b.txt"), file("c.txt")],
                                 existingNames: [:])
        XCTAssertEqual(rows.map(\.newName), ["p10.txt", "p15.txt", "p20.txt"],
                       "起始 10 / 步长 5 必须逐行递增")
    }
}
