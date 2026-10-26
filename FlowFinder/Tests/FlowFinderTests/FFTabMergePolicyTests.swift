import XCTest
@testable import FlowFinder

final class FFTabMergePolicyTests: XCTestCase {
    private func session(_ path: String, used: TimeInterval, auto: Bool = false) -> PaneTabSession {
        var s = PaneTabSession(state: PaneState(path: path))
        s.lastUsedAt = Date(timeIntervalSince1970: used)
        s.isAutoCreatedDefault = auto
        return s
    }

    func testMergesRightTabsAndUsesMostRecentlyUsedAsActive() {
        let left = [session("/a", used: 10), session("/b", used: 20)]
        let right = [session("/c", used: 30), session("/d", used: 5)]
        let result = FFTabMergePolicy.merge(
            left: left, leftActive: 0, right: right, rightActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/c", "/b", "/a", "/d"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/c")
    }

    func testDropsUnusedAutoCreatedDefaultTab() {
        let auto = session("/default", used: 40, auto: true)
        let result = FFTabMergePolicy.merge(
            left: [session("/a", used: 10)], leftActive: 0,
            right: [auto, session("/c", used: 30)], rightActive: 1,
            unusedAutoIDs: [auto.id])
        XCTAssertFalse(result.tabs.contains { $0.id == auto.id })
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/c")
    }

    func testKeepsAllTabsWhenNoAutoIDs() {
        let left = [session("/a", used: 10)]
        let right = [session("/b", used: 20)]
        let result = FFTabMergePolicy.merge(
            left: left, leftActive: 0, right: right, rightActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.count, 2)
    }
}
