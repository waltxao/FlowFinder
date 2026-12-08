import XCTest
@testable import FlowFinder

/// D07（2026-11-27）· 底坞自适应收纳纯函数的判别性回归。
///
/// 这些断言全部来自《FlowFinder-底坞交互设计稿-1127.html》的 K 档规则，
/// 一旦有人「顺手放宽一档」或把 AI 从最右挪走，这里必须立刻变红。
final class FFBottomDockSlotMathTests: XCTestCase {

    private func ctx(selected: Int = 3,
                    writable: Bool = true,
                    deletable: Bool = true,
                    cards: Int = 2,
                    hasTarget: Bool = true,
                    plugin: [FFBottomDockAction] = []) -> FFBottomDockSelectionContext {
        FFBottomDockSelectionContext(selectedCount: selected, allWritable: writable,
                                     allDeletable: deletable, visibleCardCount: cards,
                                     hasOtherWritableTarget: hasTarget, pluginActions: plugin)
    }

    // MARK: - 候选过滤（计划 D07 第 1 条）

    func testCandidateFilterHidesCutForReadOnlyAndMoveToForSingleCard() {
        // 全可写 + 双卡 + 可删 + 多选：六项全在，顺序固定。
        // N01（2026-12-02）态 3 补「显示简介」：顺序固定在分享之后、批量重命名之前。
        XCTAssertEqual(FFBottomDockSlotMath.candidates(for: ctx()),
                       [.copy, .cut, .moveTo, .trash, .share, .rename])
        // 只读：剪切消失，其余不变。
        XCTAssertFalse(FFBottomDockSlotMath.candidates(for: ctx(writable: false)).contains(.cut),
                       "只读文件不得出现剪切");
        // 单卡：移动到消失（没有目标卡）。
        XCTAssertFalse(FFBottomDockSlotMath.candidates(for: ctx(cards: 1)).contains(.moveTo),
                       "单卡模式不得出现移动到");
        XCTAssertFalse(FFBottomDockSlotMath.candidates(for: ctx(hasTarget: false)).contains(.moveTo),
                       "无其他可写目标卡时不得出现移动到");
        // 不可删：废纸篓消失。
        XCTAssertFalse(FFBottomDockSlotMath.candidates(for: ctx(deletable: false)).contains(.trash),
                       "系统保护项不得出现移至废纸篓");
        // 单选：批量重命名消失。
        XCTAssertFalse(FFBottomDockSlotMath.candidates(for: ctx(selected: 1)).contains(.rename),
                       "单选不得出现批量重命名");
        // 复制与分享恒在。
        let bare = FFBottomDockSlotMath.candidates(for: ctx(selected: 1, writable: false, deletable: false, cards: 1, hasTarget: false))
        XCTAssertEqual(bare, [.copy, .share])
    }

    // MARK: - K 档（计划 D07 第 2 条）

    func testBottomDockSlotMathCoversK1K2K3AndFullExpansion() {
        // 逐档数值直接由计划公式手算：floor((max(40, W-206)+6)/44)。
        XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: 200), 1, "极限窄窗仍保底 1 档")
        XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: 300), 2, "300pt = 2 档")
        XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: 400), 4, "400pt = 4 档")
        XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: 500), 6, "500pt = 6 档")
        XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: 660), 10, "660pt = 10 档")

        let all: [FFBottomDockAction] = [.copy, .cut, .moveTo, .trash, .share, .showInfo, .rename]
        // K == 1：只有溢出钮，AI 也收进菜单。
        XCTAssertEqual(FFBottomDockSlotMath.slots(cardWidth: 200, candidates: all), [.overflow])
        // K == 2：[…, AI]。
        XCTAssertEqual(FFBottomDockSlotMath.slots(cardWidth: 300, candidates: all), [.overflow, .ai])
        // K == 3：[复制, …, AI]。
        XCTAssertEqual(FFBottomDockSlotMath.slots(cardWidth: 356, candidates: all),
                       [.action(.copy), .overflow, .ai])
        // K == 4：[复制, 剪切, …, AI]。
        XCTAssertEqual(FFBottomDockSlotMath.slots(cardWidth: 400, candidates: all),
                       [.action(.copy), .action(.cut), .overflow, .ai])
        // 足够宽：全部外露且不出现溢出钮。
        let wide = FFBottomDockSlotMath.slots(cardWidth: 660, candidates: all)
        XCTAssertFalse(wide.contains(.overflow), "装得下时不得出现空菜单")
        XCTAssertEqual(wide.last, .ai, "AI 恒定最右")
        XCTAssertEqual(wide.count, all.count + 1)
    }

    func testAiIsAlwaysRightmostAndOverflowSitsBesideIt() {
        let all: [FFBottomDockAction] = [.copy, .cut, .moveTo, .trash, .share, .showInfo, .rename]
        for width in stride(from: CGFloat(360), through: 900, by: 20) {
            let slots = FFBottomDockSlotMath.slots(cardWidth: width, candidates: all)
            guard slots.count > 1 else { continue }
            XCTAssertEqual(slots.last, .ai, "宽度 \(width) 时 AI 必须最右")
            if slots.contains(.overflow) {
                XCTAssertEqual(slots[slots.count - 2], .overflow,
                               "宽度 \(width) 时溢出钮必须紧贴 AI 左侧")
            }
            XCTAssertFalse(slots.filter { $0 == .ai }.count > 1, "AI 只能出现一次")
        }
    }

    func testPasteSlidesInOnlyWhenClipboardHasFiles() {
        let few: [FFBottomDockAction] = [.copy, .share]
        let without = FFBottomDockSlotMath.slots(cardWidth: 660, candidates: few, hasClipboardFiles: false)
        let with = FFBottomDockSlotMath.slots(cardWidth: 660, candidates: few, hasClipboardFiles: true)
        XCTAssertFalse(without.contains(.action(.paste)), "剪贴板空时不得出现粘贴")
        XCTAssertTrue(with.contains(.action(.paste)), "剪贴板有文件时必须滑出粘贴")
        XCTAssertEqual(with.last, .ai, "粘贴也必须在 AI 左侧")
    }

    // MARK: - 五态状态机（D07 第 3 条 + D08 五态前置）

    func testViewModelDrivesFiveStatesWithDistinctHeights() {
        let vm = FFBottomDockViewModel()
        XCTAssertEqual(vm.state, .unfocused, "冷启动必须是非焦点态")
        XCTAssertEqual(vm.dockHeight, 28, accuracy: 0.5, "态 1 是 28pt 小药丸")

        vm.setState(.focusedIdle)
        XCTAssertEqual(vm.dockHeight, 44, accuracy: 0.5, "态 2 填满 44pt 底坞带")

        vm.setState(.focusedSelected)
        XCTAssertEqual(vm.dockHeight, 44, accuracy: 0.5, "态 3 同为 44pt 带")

        // G02（2026-11-29）：高度真源收敛到 FFUnifiedDockMetrics，态 4 / 态 5 不再借 44pt 基座。
        vm.setState(.expanded)
        XCTAssertEqual(vm.dockHeight, 245, accuracy: 0.5, "态 4 展开卡 245pt")

        vm.setState(.aiCommand)
        XCTAssertEqual(vm.dockHeight, 76, accuracy: 0.5, "态 5 = 26 规则条 + 6 + 44 输入条")
        XCTAssertEqual(vm.selectedCount, 0, "进 AI 态必须清空选中，避免残留动作圆钮")
    }

    func testSelectionWriteFiltersCandidatesThroughPureContext() {
        let vm = FFBottomDockViewModel()
        vm.updateSelection(count: 3, thumbnails: [], allWritable: true, allDeletable: true,
                           visibleCardCount: 2, hasOtherWritableTarget: true)
        XCTAssertEqual(vm.candidates, [.copy, .cut, .moveTo, .trash, .share, .rename])

        vm.updateSelection(count: 1, thumbnails: [], allWritable: false, allDeletable: false,
                           visibleCardCount: 1, hasOtherWritableTarget: false)
        XCTAssertEqual(vm.candidates, [.copy, .share], "单选 + 只读 + 单卡只剩拷贝与分享（T00e：底坞不再外露显示简介）")
    }

    func testClipboardPasteIsSuppressedOnUnfocusedPill() {
        let vm = FFBottomDockViewModel()
        vm.updateCardWidth(660)
        vm.updateSelection(count: 2, thumbnails: [], allWritable: true, allDeletable: true,
                           visibleCardCount: 2, hasOtherWritableTarget: true)
        vm.hasClipboardFiles = true

        vm.setState(.unfocused)
        XCTAssertFalse(vm.slots.contains(.action(.paste)), "非焦点小药丸上不得画粘贴")

        // G03C（1129 计划 Phase 1.5）改口径：粘贴圆钮**只在态 2（焦点空闲）**外露。
        // 旧断言「焦点态（=选中态）必须有粘贴」是 G02 之前的规格，已由计划取代 ——
        // 选中文件时右侧是动作簇（拷贝/剪切/移动/删除/分享），粘贴属于「对着目录做事」，
        // 语义上只该出现在没选任何东西的空闲态。
        vm.setState(.focusedSelected)
        XCTAssertFalse(vm.slots.contains(.action(.paste)),
                       "态 3 选中态不得外露粘贴（G03C 第 1 项）")

        vm.setState(.focusedIdle)
        vm.updateSelection(count: 0, thumbnails: [], allWritable: true, allDeletable: true,
                           visibleCardCount: 2, hasOtherWritableTarget: true)
        XCTAssertTrue(vm.slots.contains(.action(.paste)),
                      "态 2 焦点空闲 + 有文件剪贴板必须外露粘贴")
    }

    func testOverflowActionsAreExactlyTheHiddenOnes() {
        let all: [FFBottomDockAction] = [.copy, .cut, .moveTo, .trash, .share, .showInfo, .rename]
        let wide = FFBottomDockSlotMath.overflowActions(cardWidth: 660, candidates: all)
        XCTAssertTrue(wide.isEmpty, "全部外露时溢出菜单必须为空")
        let narrow = FFBottomDockSlotMath.overflowActions(cardWidth: 400, candidates: all)
        XCTAssertEqual(narrow, Array(all.dropFirst(2)), "K=4 时外露复制+剪切，其余五枚收进菜单")
    }
}