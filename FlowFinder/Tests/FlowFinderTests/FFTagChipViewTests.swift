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

    /// B3 Task 4：空 hex = 无色。chip 必须用中性底、不画色点，
    /// 不能回退成 systemBlue（那会让「无标签」看起来像蓝色标签）。
    func testChipRendersNeutralStyleWithoutDotWhenColorIsEmpty() {
        let chip = FFTagChipView(tag: Tag(name: "无标签", color: ""))
        XCTAssertNil(chip.tagColorForTesting, "空 hex 不应解析出色值")
        XCTAssertFalse(chip.isDotVisibleForTesting, "无色标签不画色点")
        XCTAssertEqual(chip.tagNameForTesting, "无标签")

        guard let background = chip.backgroundColorForTesting?.usingColorSpace(.sRGB) else {
            return XCTFail("中性样式必须有背景色")
        }
        let channels = [background.redComponent, background.greenComponent, background.blueComponent]
        XCTAssertLessThan((channels.max() ?? 0) - (channels.min() ?? 0), 0.05,
                          "无色标签底色必须是中性灰，不能带色相")
        XCTAssertLessThanOrEqual(background.alphaComponent, 0.2, "中性底色保持浅淡")
    }
}
