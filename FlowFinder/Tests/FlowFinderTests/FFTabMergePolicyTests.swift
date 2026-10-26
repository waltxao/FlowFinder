import XCTest
@testable import FlowFinder

final class FFTabMergePolicyTests: XCTestCase {
    private func session(_ path: String, used: TimeInterval, auto: Bool = false) -> PaneTabSession {
        var s = PaneTabSession(state: PaneState(path: path))
        s.lastUsedAt = Date(timeIntervalSince1970: used)
        s.isAutoCreatedDefault = auto
        return s
    }

    /// 顺序仍按 MRU；活动标签取**存活（可见）侧**的当前标签，而不是并入（隐藏）侧刚用过的那个。
    func testMergesIncomingTabsByMRUAndKeepsSurvivorActive() {
        let survivor = [session("/a", used: 10), session("/b", used: 20)]
        let incoming = [session("/c", used: 30), session("/d", used: 5)]
        let result = FFTabMergePolicy.merge(
            survivor: survivor, survivorActive: 0,
            incoming: incoming, incomingActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/c", "/b", "/a", "/d"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/a")
    }

    /// I1：右栏是可见/活动侧时，活动标签是右栏自己的标签，不会被隐藏左栏的标签顶掉。
    func testRightSurvivorKeepsItsOwnActiveTab() {
        let result = FFTabMergePolicy.merge(
            survivor: [session("/b", used: 20)], survivorActive: 0,
            incoming: [session("/a", used: 10)], incomingActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/b", "/a"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/b")
    }

    func testDropsUnusedAutoCreatedDefaultTabFromIncoming() {
        let auto = session("/default", used: 40, auto: true)
        let result = FFTabMergePolicy.merge(
            survivor: [session("/a", used: 10)], survivorActive: 0,
            incoming: [auto, session("/c", used: 30)], incomingActive: 1,
            unusedAutoIDs: [auto.id])
        XCTAssertFalse(result.tabs.contains { $0.id == auto.id })
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/c", "/a"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/a")
    }

    /// I2：过滤集合对两侧一视同仁——存活侧的自动默认标签同样要丢。
    func testDropsUnusedAutoCreatedDefaultTabFromSurvivor() {
        let auto = session("/default", used: 40, auto: true)
        let result = FFTabMergePolicy.merge(
            survivor: [auto], survivorActive: 0,
            incoming: [session("/a", used: 10), session("/b", used: 20)], incomingActive: 1,
            unusedAutoIDs: [auto.id])
        XCTAssertFalse(result.tabs.contains { $0.id == auto.id })
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/b", "/a"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/b")
    }

    func testKeepsAllTabsWhenNoAutoIDs() {
        let survivor = [session("/a", used: 10)]
        let incoming = [session("/b", used: 20)]
        let result = FFTabMergePolicy.merge(
            survivor: survivor, survivorActive: 0,
            incoming: incoming, incomingActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.count, 2)
    }

    /// 两侧都只剩自动默认标签时，绝不能返回空集合：保留可见侧那一个。
    func testNeverReturnsEmptyResultWhenAllTabsAreUnusedDefaults() {
        let visible = session("/visible-default", used: 10, auto: true)
        let hidden = session("/hidden-default", used: 20, auto: true)
        let result = FFTabMergePolicy.merge(
            survivor: [visible], survivorActive: 0,
            incoming: [hidden], incomingActive: 0,
            unusedAutoIDs: [visible.id, hidden.id])
        XCTAssertEqual(result.tabs.count, 1)
        XCTAssertEqual(result.tabs[result.activeIndex].id, visible.id)
    }
}
