import XCTest
import AppKit
@testable import FlowFinder

/// Wave 3 · W3-1.1：`FFWindowState` 窗口级唯一真源。
///
/// 这组用例守的不是「字段能赋值」，而是**衍生判据**与**接线**：
///   · `canLockFocusedCard` 两条前提缺一不可（单栏锁不出第二张、单卡没有可锁目标）；
///   · `visibleRange` 越界必须夹紧而不是崩（`Range` 构造越界会直接 trap）；
///   · `MainWindowController` 的五个边界真的把值写进去了。
@MainActor
final class FFPlan10CR3WindowStateTests: XCTestCase {

    // MARK: - 1. 初始态

    func testInitialState() {
        let state = FFWindowState()
        XCTAssertTrue(state.cards.isEmpty)
        XCTAssertNil(state.focusedCardID)
        XCTAssertEqual(state.visibleRange, 0..<0)
        XCTAssertFalse(state.isSinglePaneMode)
        XCTAssertTrue(state.sidebarVisible, "侧栏默认展开")
        // Wave 4A · W4A-1.2：`activeDialog` 由「可选」改为「非可选 + .none」，
        // 因为 ``nil`` 与 ``.none`` 两种「没有模态」是判断写错的温床。
        XCTAssertEqual(state.activeDialog, .none)
        XCTAssertNil(state.focusedCard)
        XCTAssertFalse(state.canLockFocusedCard, "没有卡时不可加锁")
        XCTAssertTrue(state.visibleCards.isEmpty)
    }

    // MARK: - 2. 焦点同步

    func testFocusedCardResolvesByIdentity() {
        let state = FFWindowState()
        let a = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/a")), title: "A")
        let b = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/b")), title: "B")
        state.cards = [a, b]
        state.focusedCardID = b.id
        XCTAssertEqual(state.focusedCard?.id, b.id)
        XCTAssertEqual(state.focusedCard?.title, "B", "焦点必须按 id 解析，不能按顺序猜")
        // 焦点指向不存在的卡：必须返回 nil，不得回落到第一张。
        state.focusedCardID = UUID()
        XCTAssertNil(state.focusedCard, "悬空焦点不得静默回落")
    }

    // MARK: - 3. 「单栏禁止加锁」+「单卡不可加锁」

    func testCanLockRequiresBothMultiPaneAndMultipleVisible() {
        let state = FFWindowState()
        let a = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/a")), title: "A")
        let b = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/b")), title: "B")
        state.cards = [a, b]
        state.focusedCardID = a.id

        // ① 多栏 + 可见两张 → 可锁
        state.isSinglePaneMode = false
        state.visibleRange = 0..<2
        XCTAssertTrue(state.canLockFocusedCard)

        // ② 单栏 → 禁止（哪怕可见区间里有两张）
        state.isSinglePaneMode = true
        XCTAssertFalse(state.canLockFocusedCard, "单栏必须禁止加锁")

        // ③ 多栏但视口只有一张 → 同样不可锁（锁出来没有对照对象）
        state.isSinglePaneMode = false
        state.visibleRange = 0..<1
        XCTAssertFalse(state.canLockFocusedCard, "可见区间只有一张时不可加锁")

        // ④ 空区间 → 不可锁
        state.visibleRange = 0..<0
        XCTAssertFalse(state.canLockFocusedCard)
    }

    // MARK: - 4. 可见区间边界

    func testVisibleCardsClampsOutOfBoundsRange() {
        let state = FFWindowState()
        let cards = (0..<3).map {
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/\($0)")),
                                 title: "C\($0)")
        }
        state.cards = cards

        state.visibleRange = 1..<3
        XCTAssertEqual(state.visibleCards.map(\.title), ["C1", "C2"])

        // 越界（卡片被关掉后区间还没来得及收缩）：必须夹紧，不得 trap。
        state.visibleRange = 2..<9
        XCTAssertEqual(state.visibleCards.map(\.title), ["C2"], "上界必须夹到卡片数")

        state.visibleRange = 7..<9
        XCTAssertTrue(state.visibleCards.isEmpty, "下界越界时返回空而不是崩")
    }

    // MARK: - 5. 主控接线（五个边界）

    func testControllerWiresCardsFocusPaneModeAndSidebar() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // ① 卡片集合 + 可见区间（syncDeckCards 汇合点）
        XCTAssertFalse(controller.windowState.cards.isEmpty,
                       "窗口建好后 windowState 必须已有卡片")
        XCTAssertEqual(controller.windowState.cards.map(\.id),
                       controller.cardDeck.cards.map(\.id),
                       "卡片集合必须与卡片流同源")
        XCTAssertLessThanOrEqual(controller.windowState.visibleRange.upperBound,
                                 controller.windowState.cards.count,
                                 "可见区间上界不得超过卡片数")

        // ② 焦点（applyCardFocus）
        if let second = controller.cardDeck.cards.dropFirst().first {
            controller.applyCardFocus(cardID: second.id)
            XCTAssertEqual(controller.windowState.focusedCardID, second.id,
                           "切焦点必须写进 windowState")
        }

        // ③ 单双栏（applyPaneMode）
        controller.isSinglePaneMode = true
        controller.applyPaneMode()
        XCTAssertTrue(controller.windowState.isSinglePaneMode,
                      "进单栏必须写进 windowState")
        XCTAssertFalse(controller.windowState.canLockFocusedCard,
                       "单栏下真源判据必须同步禁止加锁")

        // ④ 侧栏（setSidebarVisible）
        let before = controller.windowState.sidebarVisible
        controller.setSidebarVisible(!before, animated: false)
        XCTAssertEqual(controller.windowState.sidebarVisible, !before,
                       "侧栏开合必须写进 windowState")

        // ⑤ 一次性全量同步幂等
        controller.syncWindowStateAll()
        XCTAssertEqual(controller.windowState.isSinglePaneMode, controller.isSinglePaneMode)
    }
}