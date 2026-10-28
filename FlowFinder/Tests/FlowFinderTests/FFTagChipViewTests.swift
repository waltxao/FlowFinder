import AppKit
import XCTest

@testable import FlowFinder

final class FFTagChipViewTests: XCTestCase {
    func testChipShowsTagNameAndColor() {
        let tag = Tag(name: "工作", color: "#FF0000")
        let chip = FFTagChipView(tag: tag)
        XCTAssertEqual(chip.tagNameForTesting, "工作")
        XCTAssertEqual(chip.tagColorForTesting, NSColor(hex: "#FF0000"))
        XCTAssertEqual(chip.accessibilityLabel(), "工作")
    }

    /// B2 §3.5：标签不能只靠颜色区分。
    func testChipIsNotColorOnly() {
        let chip = FFTagChipView(tag: Tag(name: "重要", color: "#0a84ff"))
        XCTAssertFalse(chip.tagNameForTesting.isEmpty)
    }
}
