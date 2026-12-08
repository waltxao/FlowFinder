import XCTest

@testable import FlowFinder

final class FFColumnAdaptivePolicyTests: XCTestCase {
    override func tearDown() {
        FFListColumnsState.isLocked = false
        super.tearDown()
    }

    func testWidePaneUsesThreeColumns() {
        for width in [CGFloat(520), 700, 1400] {
            let layout = FFColumnAdaptivePolicy.layout(
                availableWidth: width, isLocked: false,
                userVisible: [.name, .kind, .size, .modified])
            XCTAssertEqual(layout.columns, [.name, .size, .modified])
            XCTAssertFalse(layout.combinesSizeAndDate)
        }
    }

    func testNarrowPaneUsesTwoColumnsWithCombinedSizeAndDate() {
        for width in [CGFloat(0), 320, 519] {
            let layout = FFColumnAdaptivePolicy.layout(
                availableWidth: width, isLocked: false,
                userVisible: [.name, .kind, .size, .modified])
            XCTAssertEqual(layout.columns, [.name, .modified])
            XCTAssertTrue(layout.combinesSizeAndDate)
        }
    }

    func testCombinedMetaColumnUsesFixedWidth() {
        XCTAssertEqual(FFColumnAdaptivePolicy.combinedMetaWidth(isSinglePane: true), 168)
        XCTAssertEqual(FFColumnAdaptivePolicy.combinedMetaWidth(isSinglePane: false), 138)
    }

    func testLockedLayoutKeepsUserColumns() {
        let layout = FFColumnAdaptivePolicy.layout(
            availableWidth: 300, isLocked: true,
            userVisible: [.name, .kind, .tags])
        XCTAssertEqual(layout.columns, [.name, .kind, .tags])
        XCTAssertFalse(layout.combinesSizeAndDate)
    }

    func testLockedLayoutAlwaysKeepsName() {
        let layout = FFColumnAdaptivePolicy.layout(
            availableWidth: 900, isLocked: true,
            userVisible: [.size, .modified])
        XCTAssertEqual(layout.columns.first, .name)
    }

    /// 批 3 已落地（L0 第二轴冻结：列表默认 4 列 名称/类型/大小/修改日期）。
    func testFrozenDefaultColumnsAreFour() {
        XCTAssertEqual(FFListColumn.allCases.filter(\.defaultVisible),
                       [.name, .kind, .size, .modified])
    }

    func testDefaultVisibleColumnsAreNameKindSizeModified() {
        let defaults = FFListColumn.allCases.filter(\.defaultVisible)
        XCTAssertEqual(defaults, [.name, .kind, .size, .modified])
    }

    func testColumnMenuHasLockEntryAndTogglesPreference() {
        // 前提受控：FFListColumnsState.isLocked 读写共享偏好域（com.flowfinder.native，
        // 与真机副本同 bundle id）。真机在显示设置里改列会写入 list_columns_locked = true
        // （2026-11-01 全量失败根因之一：测试开始时锁定态已是 on）。
        let oldLocked = FFListColumnsState.isLocked
        FFListColumnsState.isLocked = false
        defer { FFListColumnsState.isLocked = oldLocked }

        let menu = FFListColumnMenu.build(target: nil,
                                          action: #selector(NSApplication.terminate(_:)))
        let lockItem = menu.items.first { ($0.representedObject as? String) == FFListColumnMenu.lockToken }
        XCTAssertNotNil(lockItem)
        XCTAssertEqual(lockItem?.state, .off)

        FFListColumnMenu.handleSelection(lockItem!)
        XCTAssertTrue(FFListColumnsState.isLocked)

        let refreshed = FFListColumnMenu.build(target: nil,
                                               action: #selector(NSApplication.terminate(_:)))
        let lockAfter = refreshed.items.first { ($0.representedObject as? String) == FFListColumnMenu.lockToken }
        XCTAssertEqual(lockAfter?.state, .on)
    }
}
