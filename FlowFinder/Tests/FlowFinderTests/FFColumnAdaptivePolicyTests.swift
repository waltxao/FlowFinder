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

    func testDefaultVisibleColumnsAreNameSizeModified() {
        let defaults = FFListColumn.allCases.filter(\.defaultVisible)
        XCTAssertEqual(defaults, [.name, .size, .modified])
    }

    func testColumnMenuHasLockEntryAndTogglesPreference() {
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
