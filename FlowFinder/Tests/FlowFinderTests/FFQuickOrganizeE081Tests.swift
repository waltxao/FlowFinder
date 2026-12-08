import XCTest
import AppKit
@testable import FlowFinder

/// E05（2026-11-27）· 快捷整理 Sheet 的纯数据层：引擎→结论、Diff 投影、执行门槛。
final class FFQuickOrganizeE081Tests: XCTestCase {

    private func item(_ src: String, _ dst: String, op: FFPlanOperation = .move) -> FFPlanOperationItem {
        FFPlanOperationItem(operation: op, sourcePath: src, targetPath: dst)
    }

    func testLocalRuleEngineShowsZeroTokenBanner() {
        let diff = FFOrganizePlanDiff(engine: .localRule,
                                      items: [item("/tmp/a.txt", "/tmp/图片/a.txt")],
                                      skipped: [])
        let preview = FFQuickOrganizePreview.make(action: .byFileType, diff: diff)
        XCTAssertEqual(preview.outcome, .local)
        XCTAssertTrue(preview.outcome.banner.contains("0 Token"),
                      "本地规则必须明说 0 Token，实测 \(preview.outcome.banner)")
        XCTAssertEqual(preview.rows.count, 1)
        XCTAssertEqual(preview.rows[0].source, "a.txt")
        XCTAssertEqual(preview.rows[0].target, "图片")
        XCTAssertTrue(preview.canExecute)
        XCTAssertEqual(preview.summary, "1 项操作")
    }

    func testSemanticEnginesCarryDistinctBanners() {
        let diff = FFOrganizePlanDiff(engine: .localAI,
                                      items: [item("/tmp/b.png", "/tmp/截图/b.png")],
                                      skipped: [])
        XCTAssertEqual(FFQuickOrganizePreview.make(action: .invoicesAndScreenshots, diff: diff).outcome, .localAI)

        let third = FFOrganizePlanDiff(engine: .thirdPartyAPI,
                                       items: [item("/tmp/c.png", "/tmp/截图/c.png")],
                                       skipped: [])
        let preview = FFQuickOrganizePreview.make(action: .invoicesAndScreenshots, diff: third)
        XCTAssertEqual(preview.outcome, .thirdParty)
        XCTAssertTrue(preview.outcome.banner.contains("不发送文件内容"),
                      "第三方必须在界面上说清只发元数据，实测 \(preview.outcome.banner)")
    }

    func testAIUnavailableBlocksExecutionWithoutPretending() {
        let diff = FFOrganizePlanDiff(engine: .localRule, items: [], skipped: [])
        let preview = FFQuickOrganizePreview.make(action: .invoicesAndScreenshots,
                                                  diff: diff,
                                                  aiUnavailableReason: "本地 AI 模型尚未就绪")
        XCTAssertTrue(preview.outcome.isBlocked)
        XCTAssertFalse(preview.canExecute, "AI 不可用时不得允许执行")
        XCTAssertTrue(preview.outcome.banner.contains("本地 AI 模型尚未就绪"),
                      "原因必须原样透出，实测 \(preview.outcome.banner)")
    }

    func testSkippedConflictsAreListedSeparately() {
        let diff = FFOrganizePlanDiff(engine: .localRule,
                                      items: [item("/tmp/a.txt", "/tmp/txt/a.txt")],
                                      skipped: [FFOrganizeConflict(fileName: "a.txt",
                                                                   targetDirectory: "/tmp/txt")])
        let preview = FFQuickOrganizePreview.make(action: .byFileType, diff: diff)
        XCTAssertEqual(preview.skipped, ["a.txt"])
        XCTAssertEqual(preview.summary, "1 项操作 · 1 项重名跳过")
    }

    func testEmptyPlanSaysSoAndCannotExecute() {
        let preview = FFQuickOrganizePreview.make(action: .byYearMonth,
                                                  diff: FFOrganizePlanDiff())
        XCTAssertEqual(preview.summary, "没有需要整理的文件")
        XCTAssertFalse(preview.canExecute, "空计划不得允许执行（会让人以为整理过了）")
    }

    /// 五枚预设与 AI 条上方药丸必须同源：不允许两处各写一份文案/顺序。
    @MainActor
    func testPreviewPresetsMatchAIBarRules() {
        let rules = ExpandableDetailsBar.quickOrganizeRules
        XCTAssertEqual(rules.count, 5)
        XCTAssertEqual(rules.filter(\.isAI).count, 1,
                       "只有「发票与截图归集」走 AI 语义")
        XCTAssertEqual(Set(rules.map(\.action)).count, 5,
                       "5 条预设不得映射到同一个动作")
    }
}
