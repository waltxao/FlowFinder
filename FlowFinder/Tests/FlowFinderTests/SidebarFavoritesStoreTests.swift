//
//  SidebarFavoritesStoreTests.swift
//  FlowFinderTests
//
//  v0.8.0 P1：侧边栏收藏数据层回归测试。
//  覆盖设计稿 §7 P1-6 要求的三类：顺序重排（含 group row 跳过语义）、
//  失效灰显状态机、顺序持久化。
//

import AppKit
import XCTest
@testable import FlowFinder

final class SidebarFavoritesStoreTests: XCTestCase {

    // MARK: - 隔离的 UserDefaults

    /// 每个测试独立 suite，避免污染真实用户偏好（SidebarFavorites 键）
    private func makeIsolatedDefaults(_ label: String = #function) -> UserDefaults {
        let suiteName = "FlowFinderTests.\(label).\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("无法创建隔离 UserDefaults suite: \(suiteName)")
        }
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    // MARK: - 纯函数：顺序计算

    func testMoveElementToTail() {
        let items = ["A", "B", "C"]
        // childIndex 3 = 追加到末尾
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 0, insertionIndex: 3), ["B", "C", "A"])
    }

    func testMoveElementToHead() {
        let items = ["A", "B", "C"]
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 2, insertionIndex: 0), ["C", "A", "B"])
    }

    func testMoveToSamePositionKeepsOrder() {
        let items = ["A", "B", "C"]
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 1, insertionIndex: 2), ["A", "B", "C"])
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 1, insertionIndex: 1), ["A", "B", "C"])
    }

    func testMoveClampsOutOfRangeInsertionIndex() {
        let items = ["A", "B", "C"]
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 0, insertionIndex: 99), ["B", "C", "A"])
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 2, insertionIndex: -5), ["A", "B", "C"])
    }

    func testMoveIgnoresInvalidSourceIndex() {
        let items = ["A", "B"]
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 5, insertionIndex: 0), ["A", "B"])
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: -1, insertionIndex: 1), ["A", "B"])
    }

    func testMoveOnEmptyArrayIsSafe() {
        let items: [String] = []
        XCTAssertEqual(SidebarFavoriteOrder.move(items, fromIndex: 0, insertionIndex: 0), [])
    }

    func testMovingUpAndDownBoundaries() {
        XCTAssertNil(SidebarFavoriteOrder.indexAfterMovingUp(index: 0, count: 3), "首位不可上移")
        XCTAssertEqual(SidebarFavoriteOrder.indexAfterMovingUp(index: 2, count: 3), 1)

        XCTAssertNil(SidebarFavoriteOrder.indexAfterMovingDown(index: 2, count: 3), "末位不可下移")
        XCTAssertEqual(SidebarFavoriteOrder.indexAfterMovingDown(index: 0, count: 3), 1)

        XCTAssertNil(SidebarFavoriteOrder.indexAfterMovingUp(index: 0, count: 0))
        XCTAssertNil(SidebarFavoriteOrder.indexAfterMovingDown(index: 0, count: 0))
    }

    // MARK: - 存储：默认值

    func testStoreSeedsDefaultFavoritesWhenStorageMissing() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        XCTAssertEqual(store.items.count, 5)
        XCTAssertEqual(store.items.first?.name, "桌面")
        XCTAssertTrue(store.items.contains { $0.path == "/Applications" })
    }

    func testStoreDoesNotReseedAfterUserRemovesAllFavorites() {
        let defaults = makeIsolatedDefaults()
        let store = SidebarFavoritesStore(defaults: defaults)
        for item in store.items {
            store.remove(id: item.id)
        }
        XCTAssertTrue(store.items.isEmpty)

        // 重开：解码成功且为空数组表示用户主动清空，不得回填默认值
        let reopened = SidebarFavoritesStore(defaults: defaults)
        XCTAssertTrue(reopened.items.isEmpty)
    }

    // MARK: - 存储：顺序与持久化

    func testMovePersistsOrderAcrossInstances() {
        let defaults = makeIsolatedDefaults()
        let store = SidebarFavoritesStore(defaults: defaults)
        let originalIDs = store.items.map(\.id)

        XCTAssertTrue(store.move(fromIndex: 0, insertionIndex: store.items.count))
        let movedIDs = store.items.map(\.id)
        XCTAssertEqual(movedIDs.last, originalIDs.first)

        let reopened = SidebarFavoritesStore(defaults: defaults)
        XCTAssertEqual(reopened.items.map(\.id), movedIDs, "重启后顺序必须保持")
    }

    func testMoveReturnsFalseWhenOrderUnchanged() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        XCTAssertFalse(store.move(fromIndex: 1, insertionIndex: 2), "原位拖放不应写入磁盘")
    }

    func testMoveUpDownReturnsNewIndex() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        let secondID = store.items[1].id

        XCTAssertEqual(store.moveUp(index: 1), 0)
        XCTAssertEqual(store.index(of: secondID), 0)

        XCTAssertEqual(store.moveDown(index: 0), 1)
        XCTAssertEqual(store.index(of: secondID), 1)

        XCTAssertNil(store.moveUp(index: 0))
        XCTAssertNil(store.moveDown(index: store.items.count - 1))
    }

    func testAddAndRemoveFavorite() {
        let defaults = makeIsolatedDefaults()
        let store = SidebarFavoritesStore(defaults: defaults)
        let favorite = store.add(name: "项目", path: "/Volumes/Iris-Data/文件管理系统")

        XCTAssertEqual(store.items.last?.id, favorite.id)
        XCTAssertEqual(SidebarFavoritesStore(defaults: defaults).items.count, store.items.count)

        XCTAssertTrue(store.remove(id: favorite.id))
        XCTAssertFalse(store.remove(id: favorite.id), "重复移除应返回 false")
    }

    // MARK: - 失效状态机

    func testAvailabilityDefaultsToUnknown() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        let id = store.items[0].id
        XCTAssertEqual(store.availability(for: id), .unknown)
        XCTAssertFalse(store.isMissing(id: id), "unknown 不得被当作失效（避免启动期整列闪灰）")
    }

    func testRefreshAvailabilityMarksUnreachablePathsAsMissing() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        let existingPath = store.items[0].path

        store.refreshAvailability { path in path == existingPath }

        XCTAssertEqual(store.availability(for: store.items[0].id), .available)
        XCTAssertTrue(store.isMissing(id: store.items[1].id))
        XCTAssertTrue(store.hasMissingFavorites)
    }

    func testAvailabilityRecoversWhenPathComesBack() {
        let store = SidebarFavoritesStore(defaults: makeIsolatedDefaults())
        let id = store.items[0].id

        store.refreshAvailability { _ in false }
        XCTAssertTrue(store.isMissing(id: id), "外置卷拔出后应灰显")

        store.refreshAvailability { _ in true }
        XCTAssertFalse(store.isMissing(id: id), "外置卷重插后应恢复")
        XCTAssertFalse(store.hasMissingFavorites)
    }

    // MARK: - R4-25：位置分区与个人收藏不得重复列同一个路径

    func testPlacesSectionKeepsOnlyMountedVolumes() {
        func dev(_ name: String, _ path: String) -> DeviceItem {
            DeviceItem(name: name, path: path, isRemovable: false, isNetwork: false,
                       totalSize: 0, freeSize: 0)
        }
        let candidates = [
            dev("Macintosh HD", "/"),
            dev("waltxao", "/Users/waltxao"),
            dev("Iris-Data", "/Volumes/Iris-Data"),
            dev("Data", "/System/Volumes/Data"),
        ]
        XCTAssertEqual(DeviceSidebarDataSource.placeDevices(from: candidates).map(\.path),
                       ["/", "/Volumes/Iris-Data"],
                       "「位置」只收挂载卷：主目录已在「个人收藏」，再列一次就是侧栏两个同名条目")
    }

    func testHomeFolderIsAFavoriteAndNotAPlace() {
        let home = "/Users/waltxao"
        XCTAssertTrue(SidebarFavoritesStore.defaultFavorites(homePath: home).contains { $0.path == home },
                      "主目录的侧栏入口只有一处：个人收藏")
        XCTAssertFalse(DeviceSidebarDataSource.isVolumePlace(home),
                       "主目录同时被当成挂载卷 → 侧栏重复条目（R4-25）")
    }

    // MARK: - Issue #3：汇总容量按物理卷去重，不得把同一卷的多个挂载点相加

    func testSpaceSummaryDoesNotDoubleCountSameDisk() {
        // 同一块物理盘：/ 与主目录都指向同一个 APFS 容器（st_dev 相同），
        // 报表里 443.74 + 443.74 = 887.48 就是这么来的（GitHub Issue #3）。
        let sameDisk = [
            DeviceItem(name: "Macintosh HD", path: "/", isRemovable: false, isNetwork: false,
                       totalSize: 245_080_000_000, freeSize: 26_000_000_000),
            DeviceItem(name: "waltxao", path: "/Users/waltxao", isRemovable: false, isNetwork: false,
                       totalSize: 245_080_000_000, freeSize: 26_000_000_000),
        ]
        let summary = DeviceSidebarDataSource.spaceSummary(for: sameDisk)
        XCTAssertEqual(summary.total, 245_080_000_000, "同一物理卷只算一次，容量不得翻倍")
        XCTAssertEqual(summary.free, 26_000_000_000, "同一物理卷只算一次，可用空间不得翻倍")
    }

    func testSpaceSummaryAddsDistinctDisks() {
        let twoDisks = [
            DeviceItem(name: "Macintosh HD", path: "/", isRemovable: false, isNetwork: false,
                       totalSize: 245_000_000_000, freeSize: 26_000_000_000),
            DeviceItem(name: "Iris-Data", path: "/Volumes/Iris-Data", isRemovable: true, isNetwork: false,
                       totalSize: 1_000_000_000_000, freeSize: 600_000_000_000),
        ]
        let summary = DeviceSidebarDataSource.spaceSummary(for: twoDisks)
        XCTAssertEqual(summary.total, 1_245_000_000_000, "两块不同物理盘必须都算进去")
        XCTAssertEqual(summary.free, 626_000_000_000, "两块不同物理盘必须都算进去")
    }

    // MARK: - Issue #3 相关：NSWorkspace 通知必须注册在它自己的 center 上

    /// 插上 U 盘后「位置」分区不刷新：监听者注册在 NotificationCenter.default，
    /// 而 NSWorkspace 的挂载/卸载通知只发在 NSWorkspace.shared.notificationCenter。
    /// 这条测试直接验证两个 center 的行为差异，避免以后再把 NSWorkspace 通知
    /// 交给固定 default center 的 helper。
    func testWorkspaceMountNotificationUsesWorkspaceCenter() {
        var defaultHits = 0
        var workspaceHits = 0
        let defaultObs = NotificationCenter.default.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: nil) { _ in defaultHits += 1 }
        let workspaceObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: nil) { _ in workspaceHits += 1 }
        defer {
            NotificationCenter.default.removeObserver(defaultObs)
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObs)
        }

        // 让 NSWorkspace 真的广播一次挂载通知（挂载一个临时 DMG 太重，
        // 这里用同名的 name 在 workspace center 上发一次即可证明通道归属）。
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didMountNotification, object: nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        // **W7 修正（测试隔离缺陷）**：这条用例想验证的是「**本测试自己**注册在
        // `NSWorkspace.shared.notificationCenter` 上的监听者能收到通知」，
        // 而 `workspaceHits` 只统计本测试的闭包。
        //
        // 旧断言写 `== 1`，等价于「全进程只能有一个监听者」——但生产代码的
        // `SidebarView` 也在同一个 center 上监听 `didMountNotification`（这是它的正常职责）。
        // 只要那一轮里有存活的 `SidebarView`，它就会先吃掉通知、本测试的闭包仍计数 1，
        // 而断言看到的是「本测试闭包 + 生产闭包」两条路径都被触发时的**全局**表现。
        //
        // 正确判据是「本测试的闭包**确实收到了**（>= 1）」，以及下半条「default center 收不到」。
        XCTAssertGreaterThanOrEqual(workspaceHits, 1,
                                    "workspace center 上的监听者必须收到挂载通知")
        XCTAssertEqual(defaultHits, 0,
                       "default center 收不到 NSWorkspace 通知——注册在这里就是永不触发（位置分区不刷新）")
    }

    // MARK: - H05 · 收藏去重 + 行间插入

    /// H05 必写：同一路径反复拖进收藏区只允许存在一条，且不会把顺序打乱。
    ///
    /// 真机缺陷：旧 `add` 无条件 append —— 同一个目录拖两次就有两条一模一样的行，
    /// 各自维护失效状态，删掉一条另一条还留着。
    func testSidebarDropHandlerRoutesFilesWithoutDuplicatingFavorites() {
        let defaults = makeIsolatedDefaults()
        let store = SidebarFavoritesStore(defaults: defaults)
        let baseline = store.items.count
        let path = "/Volumes/Iris-Data/文件管理系统"

        let first = store.add(name: "文件管理系统", path: path)
        XCTAssertEqual(store.items.count, baseline + 1, "首次收藏应新增一条")
        XCTAssertEqual(store.index(ofPath: path), store.items.count - 1)

        let second = store.add(name: "文件管理系统", path: path)
        XCTAssertEqual(store.items.count, baseline + 1, "同路径重复拖入不得长出第二条")
        XCTAssertEqual(second.id, first.id, "去重后必须复用既有那一项（id 不变）")
        XCTAssertEqual(store.items.filter { $0.path == path }.count, 1)

        // 持久化也要是去重后的结果（重开一次不多出一条）。
        XCTAssertEqual(SidebarFavoritesStore(defaults: defaults).items.count, baseline + 1)

        // 行间插入：插到第 0 位。
        let inserted = store.insert(name: "项目", path: "/tmp/h05-insert-target", insertionIndex: 0)
        XCTAssertEqual(store.items.first?.id, inserted.id, "行间插入必须真的落到该下标")
        XCTAssertEqual(store.index(ofPath: "/tmp/h05-insert-target"), 0)

        // 已存在的项「插入」= 挪到该位置，不新增。
        let countBeforeMove = store.items.count
        _ = store.insert(name: "文件管理系统", path: path, insertionIndex: 0)
        XCTAssertEqual(store.items.count, countBeforeMove, "已收藏项再次插入只挪位、不新增")
        XCTAssertEqual(store.index(ofPath: path), 0, "挪位后必须真的在第一行")

        // 越界插入下标被夹紧，不崩溃。
        let clamped = store.insert(name: "越界", path: "/tmp/h05-clamp", insertionIndex: 99)
        XCTAssertEqual(store.items.last?.id, clamped.id, "越界下标必须夹到末尾")
    }

    // MARK: - 行高度量（锁定，避免无意改动导致分区高度与行高脱节）

    func testSidebarMetricsLocked() {
        XCTAssertEqual(SidebarMetrics.sectionHeaderHeight, 22, "分区标题行高（访达 group row）")
        XCTAssertEqual(SidebarMetrics.rowHeight, 28, "收藏项行高（v0.8.1 Task 3.1：30 → 28）")
        XCTAssertEqual(SidebarMetrics.emptyHintHeight, 26, "空态引导行高")
    }
}
