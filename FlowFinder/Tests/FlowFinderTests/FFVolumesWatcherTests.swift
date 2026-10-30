import XCTest
@testable import FlowFinder

/// B3 Task 10（裁定 R9）：`/Volumes` watcher 的纯路径判定与跨 watcher 去重。
/// 不启动真实 FSEvents（TCC 与真机卷状态不稳定），只锁可判别的纯逻辑。
final class FFVolumesWatcherTests: XCTestCase {

    // MARK: - FFVolumeWatchPolicy

    func testAcceptsPathUnderRoot() {
        XCTAssertTrue(FFVolumeWatchPolicy.shouldAccept(path: "/Volumes/Data/proj/a.txt",
                                                       root: "/Volumes"))
    }

    func testAcceptsRootItself() {
        XCTAssertTrue(FFVolumeWatchPolicy.shouldAccept(path: "/Volumes", root: "/Volumes/"))
    }

    func testRejectsSiblingWithSamePrefix() {
        // 前缀字符串匹配会误收 /Volumes2；按路径段匹配必须拒绝。
        XCTAssertFalse(FFVolumeWatchPolicy.shouldAccept(path: "/Volumes2/a.txt", root: "/Volumes"))
    }

    func testRejectsUnrelatedAndRelativePaths() {
        XCTAssertFalse(FFVolumeWatchPolicy.shouldAccept(path: "/Users/me/a.txt", root: "/Volumes"))
        XCTAssertFalse(FFVolumeWatchPolicy.shouldAccept(path: "Volumes/a.txt", root: "/Volumes"))
        XCTAssertFalse(FFVolumeWatchPolicy.shouldAccept(path: "", root: "/Volumes"))
    }

    func testRejectsEverythingWhenRootIsFileSystemRoot() {
        // 根 "/" 不作为监听根：否则等于全盘监听，也会让去重判断失去意义。
        XCTAssertFalse(FFVolumeWatchPolicy.shouldAccept(path: "/Users/me/a.txt", root: "/"))
    }

    func testNormalizedRootStripsTrailingSlashesOnly() {
        XCTAssertEqual(FFVolumeWatchPolicy.normalizedRoot("/Volumes/"), "/Volumes")
        XCTAssertEqual(FFVolumeWatchPolicy.normalizedRoot("/Volumes///"), "/Volumes")
        XCTAssertEqual(FFVolumeWatchPolicy.normalizedRoot("/"), "/")
        XCTAssertEqual(FFVolumeWatchPolicy.normalizedRoot(""), "")
    }

    func testDeduplicatedRootsDropsNestedRoot() {
        XCTAssertEqual(FFVolumeWatchPolicy.deduplicatedRoots(["/Volumes", "/Volumes/Data"]),
                       ["/Volumes"])
        XCTAssertEqual(FFVolumeWatchPolicy.deduplicatedRoots(["/Volumes/Data", "/Volumes"]),
                       ["/Volumes"])
    }

    func testDeduplicatedRootsKeepsDistinctRoots() {
        XCTAssertEqual(FFVolumeWatchPolicy.deduplicatedRoots(["/Users/me", "/Volumes"]),
                       ["/Users/me", "/Volumes"])
    }

    // MARK: - FFPathDeliveryDeduplicator

    func testDedupeSuppressesSamePathWithinWindow() {
        let dedupe = FFPathDeliveryDeduplicator(window: 0.5)
        XCTAssertTrue(dedupe.accept(path: "/Volumes/Data/a.txt", now: 100))
        XCTAssertFalse(dedupe.accept(path: "/Volumes/Data/a.txt", now: 100.2))
        XCTAssertFalse(dedupe.accept(path: "/Volumes/Data/a.txt/", now: 100.4))
    }

    func testDedupeAllowsSamePathAfterWindow() {
        let dedupe = FFPathDeliveryDeduplicator(window: 0.5)
        XCTAssertTrue(dedupe.accept(path: "/Volumes/Data/a.txt", now: 100))
        XCTAssertTrue(dedupe.accept(path: "/Volumes/Data/a.txt", now: 100.6))
    }

    func testDedupeKeepsDistinctPaths() {
        let dedupe = FFPathDeliveryDeduplicator(window: 0.5)
        XCTAssertTrue(dedupe.accept(path: "/Volumes/Data/a.txt", now: 100))
        XCTAssertTrue(dedupe.accept(path: "/Volumes/Data/b.txt", now: 100.1))
    }

    func testDedupeRejectsEmptyAndResetForgetsHistory() {
        let dedupe = FFPathDeliveryDeduplicator(window: 0.5)
        XCTAssertFalse(dedupe.accept(path: ""))
        XCTAssertTrue(dedupe.accept(path: "/Volumes/a", now: 10))
        dedupe.reset()
        XCTAssertTrue(dedupe.accept(path: "/Volumes/a", now: 10.1))
    }

    // MARK: - FFVolumesFSEventsWatcher（启动前置条件，不依赖 TCC）

    func testStartRejectsNonexistentRoot() {
        let watcher = FFVolumesFSEventsWatcher()
        XCTAssertFalse(watcher.start(root: "/Volumes/__ff_missing_volume__") { _ in })
        XCTAssertFalse(watcher.isRunning)
        XCTAssertNil(watcher.watchedRoot)
        XCTAssertNotNil(watcher.lastError)
    }
}
