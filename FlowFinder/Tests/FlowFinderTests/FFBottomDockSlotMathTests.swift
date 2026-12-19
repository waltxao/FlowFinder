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

    @MainActor
    func testViewModelDrivesStatesWithDistinctHeights() {
        let vm = FFBottomDockViewModel()
        // Wave 1：`unfocused`（28pt 失焦小药丸）已物理删除，冷启动即焦点空闲态。
        XCTAssertEqual(vm.state, .focusedIdle, "冷启动必须是焦点空闲态")
        XCTAssertEqual(vm.dockHeight, 44, accuracy: 0.5, "态 1 填满 44pt 底坞带")

        vm.setState(.focusedIdle)
        XCTAssertEqual(vm.dockHeight, 44, accuracy: 0.5, "态 2 填满 44pt 底坞带")

        vm.setState(.focusedSelected)
        XCTAssertEqual(vm.dockHeight, 44, accuracy: 0.5, "态 3 同为 44pt 带")

        // G02（2026-11-29）：高度真源收敛到 FFUnifiedDockMetrics，态 4 / 态 5 不再借 44pt 基座。
        // P2-5：展开态取消 245pt 强制下限，默认空内容按真实需求（218pt）自适应收紧。
        vm.setState(.expanded)
        let expectedExpanded = FFUnifiedDockMetrics.expandedHeight(
            forContent: vm.inspectorContent,
            cardWidth: vm.cardWidth,
            thumbEdge: vm.inspectorThumbEdge,
            available: 0)
        XCTAssertEqual(vm.dockHeight, expectedExpanded, accuracy: 0.5,
                       "态 4 展开卡高度必须等于内容真实需求")
        XCTAssertEqual(vm.dockHeight, 218, accuracy: 0.5, "默认空内容展开卡真实高度应为 218pt")
        XCTAssertLessThan(vm.dockHeight, 245, "不得再被旧 245pt 强制下限撑高")

        vm.setState(.aiCommand)
        XCTAssertEqual(vm.dockHeight, 80, accuracy: 0.5, "AI 态 = 26 规则条 + 10 间距 + 44 输入条")
    }

    @MainActor
    func testPayloadFiltersCandidatesThroughPureContext() {
        let vm = FFBottomDockViewModel()
        var payload = FFDockPayload()
        payload.selectedFiles = [
            FileEntry(path: "/tmp/a", name: "a", isDirectory: false),
            FileEntry(path: "/tmp/b", name: "b", isDirectory: false),
            FileEntry(path: "/tmp/c", name: "c", isDirectory: false),
        ]
        payload.allWritable = true
        payload.allDeletable = true
        // 「移动到…」需要窗口里有第二张可写目录卡 —— 载荷如实带这两个布尔。
        payload.visibleCardCount = 2
        payload.hasOtherWritableTarget = true
        vm.apply(capability: .folder, payload: payload)
        XCTAssertEqual(vm.candidates, [.copy, .cut, .moveTo, .trash, .share, .rename])

        var readOnly = FFDockPayload()
        readOnly.selectedFiles = [FileEntry(path: "/tmp/a", name: "a", isDirectory: false)]
        readOnly.allWritable = false
        readOnly.allDeletable = false
        vm.apply(capability: .folder, payload: readOnly)
        XCTAssertEqual(vm.candidates, [.copy, .share],
                       "单选 + 只读只剩拷贝与分享（T00e：底坞不再外露显示简介）")
    }

    @MainActor
    func testClipboardPasteOnlyExposesInIdleState() {
        let vm = FFBottomDockViewModel()
        vm.updateCardWidth(660)
        var payload = FFDockPayload()
        payload.selectedFiles = [
            FileEntry(path: "/tmp/a", name: "a", isDirectory: false),
            FileEntry(path: "/tmp/b", name: "b", isDirectory: false),
        ]
        vm.apply(capability: .folder, payload: payload)
        vm.hasClipboardFiles = true

        // G03C 第 1 项：粘贴圆钮**只在态 2（焦点空闲）**外露。
        vm.setState(.focusedSelected)
        XCTAssertFalse(vm.slots.contains(.action(.paste)),
                       "态 3 选中态不得外露粘贴（G03C 第 1 项）")

        var empty = FFDockPayload()
        empty.itemCount = 5
        vm.apply(capability: .folder, payload: empty)
        vm.setState(.focusedIdle)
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