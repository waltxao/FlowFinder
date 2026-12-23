import XCTest
import AppKit
@testable import FlowFinder

/// Wave 3 · W3-3：顶栏 PillRail Chrome 语义 + 卡片总览 Exposé 交互闭环。
///
/// 这组守的是「按钮语义准确」与「关到零张不再被拦」两件事：
///   · 锁定卡不画 `×`、改画可点击的 `lock.fill`（旧实现锁标只是装饰）；
///   · 单栏禁止加锁（只有一张卡，锁不出对照对象）；
///   · 关倒数第 2 张进单栏但**不缩窗**，关最后 1 张走退出确认（测试可拦截）；
///   · `.newCard` 可连续创建，新建追加尾部、临时卡插在 `focusIndex + 1`；
///   · `⌘⇧T` 最近关闭栈能恢复。
@MainActor
final class FFPlan10CR3PillRailAndExposeTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // 关键：单测里会真的关掉最后一张卡，必须拦掉 performClose，
        // 否则 xctest 宿主窗口被关，后续用例全在无窗口控制器上跑（静默假绿）。
        MainWindowController.suppressExitConfirmationForTesting = true
    }

    override func tearDown() {
        MainWindowController.suppressExitConfirmationForTesting = false
        super.tearDown()
    }

    // MARK: - 1. 源码级：toolWatermark 清零

    func testToolWatermarkIsGone() throws {
        let raw = try XCTUnwrap(snapshot("UI__SwiftUI__TopBar__FFPillRailSwiftUIView.swift"),
                                "必须读到顶栏药丸源码快照")
        let code = stripComments(raw)
        XCTAssertFalse(code.contains("toolWatermark"),
                       "Wave 3：非目录卡的 sparkles 水印必须已物理删除")
        XCTAssertFalse(code.contains("sparkles"),
                       "水印删除后不应再残留在药丸视图里")
    }

    // MARK: - 2. 锁定态：隐藏 × / 展示可点 lock.fill

    func testLockedPillHidesCloseAndShowsClickableLock() throws {
        let raw = try XCTUnwrap(snapshot("UI__SwiftUI__TopBar__FFPillRailSwiftUIView.swift"))
        let code = stripComments(raw)
        XCTAssertTrue(code.contains("if spec.isLocked"),
                      "锁定态必须有独立分支")
        XCTAssertTrue(code.contains("onToggleLock"),
                      "lock.fill 必须可点击（接 onToggleLock），不能只是装饰")
        // 锁定与关闭必须互斥：`else if showsClose` 紧跟锁定分支。
        XCTAssertTrue(code.contains("else if showsClose"),
                      "已锁定卡不得同时显示 ×（两者必须互斥）")
    }

    /// 单栏禁止加锁：spec 带 `canLock`，且由窗口模式驱动。
    func testSinglePaneForbidsLocking() {
        let single = FFPillSpec(id: "x", title: "A", canLock: false)
        XCTAssertFalse(single.canLock, "单栏药丸不得允许加锁")
        let dual = FFPillSpec(id: "y", title: "B")
        XCTAssertTrue(dual.canLock, "默认允许多栏加锁")
        // 真源：FFWindowState 的单栏判定。
        let state = FFWindowState()
        state.cards = [FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/a")), title: "A"),
                       FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/b")), title: "B")]
        state.visibleRange = 0..<2
        state.isSinglePaneMode = true
        XCTAssertFalse(state.canLockFocusedCard, "单栏下窗口真源也必须禁止加锁")
    }

    // MARK: - 3. 关到零张：不缩窗 + 退出确认可拦截

    func testClosingSecondToLastEntersSinglePaneWithoutShrinkingWindow() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setContentSize(NSSize(width: 1400, height: 900))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let widthBefore = controller.window?.frame.width ?? 0

        guard let store = controller.tabsStore(slot: 0) else { return XCTFail("缺 store") }
        XCTAssertTrue(store.canClose, "Wave 3：最后一张也必须可关")

        // 关到只剩 1 张（若本来就是 1 张则跳过）。
        while store.count > 1 {
            controller.closeTab(slot: 0, index: store.count - 1)
        }
        XCTAssertEqual(store.count, 1)
        // 关键断言：关掉倒数第 2 张**不得**改动窗口宽度。
        XCTAssertEqual(controller.window?.frame.width ?? 0, widthBefore, accuracy: 0.5,
                       "单栏切换不得缩窗（Plan 10C-R2 · T3.2 冻结）")
    }

    func testClosingLastCardIsSuppressedInTests() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        guard let store = controller.tabsStore(slot: 0) else { return XCTFail("缺 store") }
        while store.count > 1 { controller.closeTab(slot: 0, index: store.count - 1) }
        // 关最后一张：被测试钩子拦住，store 与窗口都应原样保留。
        controller.closeTab(slot: 0, index: 0)
        XCTAssertEqual(store.count, 1, "测试钩子拦下退出后卡片必须保留")
        XCTAssertNotNil(controller.window, "窗口不得被测试用例关掉")
    }

    // MARK: - 4. .newCard 可连续创建 + 临时卡插在焦点后

    func testNewCardIsNoLongerSingleton() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        guard let store = controller.tabsStore(slot: controller.activePaneSlot) else {
            return XCTFail("缺 store")
        }
        let before = store.tabs.filter(\.content.isNewCard).count
        _ = controller.openOrFocusNewCard()
        _ = controller.openOrFocusNewCard()
        let after = store.tabs.filter(\.content.isNewCard).count
        XCTAssertEqual(after, before + 2,
                       "连按两次必须得到两张新卡（旧实现恒为 1 张单例）")
    }

    func testTransientCardInsertsRightAfterFocus() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let slot = controller.activePaneSlot
        guard let store = controller.tabsStore(slot: slot) else { return XCTFail("缺 store") }
        // 先保证至少 3 张，才有「焦点之后」可插。
        while store.count < 3 { _ = controller.openOrFocusNewCard() }
        _ = store.select(0)
        controller.loadActiveTab(slot: slot)
        let focusIndexBefore = store.activeIndex
        // 预览卡在模型里就是「工具标签 .preview」，没有独立 case。
        let insertedID = controller.insertTransientCardAfterFocus(content: .tool(.preview))
        let newIndex = insertedID.flatMap { id in store.tabs.firstIndex { $0.id == id } }
        XCTAssertEqual(newIndex, focusIndexBefore + 1,
                       "临时卡必须插在 focusIndex + 1，而不是尾部")
    }

    // MARK: - 5. ⌘⇧T 最近关闭栈

    func testReopenLastClosedCardRestoresAndPops() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        guard let store = controller.tabsStore(slot: 0) else { return XCTFail("缺 store") }
        while store.count < 2 { _ = controller.openOrFocusNewCard() }
        let targetIndex = store.count - 1
        let targetID = store.tabs[targetIndex].id
        let countBefore = store.count
        controller.closeTab(slot: 0, index: targetIndex)
        XCTAssertEqual(store.count, countBefore - 1)
        XCTAssertTrue(controller.closedCardStackContainsForTesting(targetID),
                      "关闭必须入最近关闭栈")
        XCTAssertTrue(controller.reopenLastClosedCard(), "⌘⇧T 必须能回开")
        XCTAssertEqual(store.count, countBefore, "回开后卡片数必须复原")
    }

    func testRecentlyClosedStackIsCappedAt20() {
        let entry = FFClosedCardStack()
        XCTAssertEqual(MainWindowController.recentlyClosedCardLimit, 20,
                       "最近关闭栈上限必须是 20")
        XCTAssertTrue(entry.entries.isEmpty)
    }

    // MARK: - 6. Exposé 常量与占位卡

    func testExposeSwipeThresholds() {
        XCTAssertEqual(FFCardOverviewSwipe.cardSwipeDistance, 48, accuracy: 0.01,
                       "卡片级纵向手势阈值必须是 48pt")
        XCTAssertEqual(FFCardOverviewSwipe.autoUnlockDistance, 96, accuracy: 0.01)
        XCTAssertFalse(FFCardLockPolicy.canRelease(held: 0.849, distance: 180))
        XCTAssertFalse(FFCardLockPolicy.canRelease(held: 2, distance: 95))
        XCTAssertTrue(FFCardLockPolicy.canRelease(held: 0.85, distance: 96))
    }

    func testNewestLockLeadsAndOneColumnStaysFree() {
        XCTAssertEqual((1...4).map { FFCardLockPolicy.maxLocks(visibleCount: $0) }, [0, 1, 2, 3])
        var order = ["A", "B", "C", "D", "E"]
        XCTAssertEqual(FFCardLockPolicy.applyLock(&order, index: 2, lockedCount: 0, visibleCount: 1), 0)
        XCTAssertEqual(FFCardLockPolicy.applyLock(&order, index: 2, lockedCount: 0, visibleCount: 3), 1)
        XCTAssertEqual(FFCardLockPolicy.applyLock(&order, index: 4, lockedCount: 1, visibleCount: 3), 2)
        XCTAssertEqual(order, ["E", "C", "A", "B", "D"])
        FFCardLockPolicy.applyReplace(&order, slot: 1, index: 4, lockedCount: 2)
        XCTAssertEqual(order, ["D", "E", "C", "A", "B"])
    }

    func testExposeTailHasAddCardPlaceholder() throws {
        let raw = try XCTUnwrap(snapshot("UI__SwiftUI__FFCardOverviewSwiftUIView.swift"))
        let code = stripComments(raw)
        let action = try XCTUnwrap(code.range(of: "Button { onAddCard?() }"))
        let tail = try XCTUnwrap(code.range(of: ".position(location(list.count,", range: action.upperBound..<code.endIndex))
        let placeholder = code[action.lowerBound..<tail.lowerBound]
        XCTAssertTrue(placeholder.contains(#"Image(systemName: "plus")"#), "网格尾部应是新建卡片按钮")
        XCTAssertTrue(placeholder.contains("dash:"), "新建卡片应使用虚线占位")
    }

    // MARK: - 工具

    private func snapshot(_ flatName: String) -> String? {
        try? String(contentsOfFile: "/tmp/ff-src-snapshot/" + flatName, encoding: .utf8)
    }

    private func stripComments(_ raw: String) -> String {
        raw.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let text = String(line)
                if let r = text.range(of: "//") { return String(text[..<r.lowerBound]) }
                return text
            }
            .joined(separator: "\n")
    }
}