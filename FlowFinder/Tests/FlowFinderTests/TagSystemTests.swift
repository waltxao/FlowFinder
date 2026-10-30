import AppKit
import XCTest
@testable import FlowFinder

final class TagSystemTests: XCTestCase {
    func testFinderColorIndexOrderMatchesMacOS() {
        XCTAssertEqual(TagColor.fromFinderIndex(0), .none)
        XCTAssertEqual(TagColor.fromFinderIndex(1), .grey)
        XCTAssertEqual(TagColor.fromFinderIndex(2), .green)
        XCTAssertEqual(TagColor.fromFinderIndex(3), .purple)
        XCTAssertEqual(TagColor.fromFinderIndex(4), .blue)
        XCTAssertEqual(TagColor.fromFinderIndex(5), .yellow)
        XCTAssertEqual(TagColor.fromFinderIndex(6), .red)
        XCTAssertEqual(TagColor.fromFinderIndex(7), .orange)
        XCTAssertEqual(TagColor.fromFinderIndex(99), .none)
    }

    func testColorRoundTripAndNearestLegacyHex() {
        for color in TagColor.allCases {
            XCTAssertEqual(TagColor.fromFinderIndex(color.rawValue), color)
            XCTAssertEqual(TagColor.fromHex(color.hex), color)
        }
        XCTAssertEqual(TagColor.fromHex("#FF453A"), .red)
        XCTAssertEqual(TagColor.fromHex("#30D158"), .green)
        XCTAssertEqual(TagColor.fromHex("#0A84FF"), .blue)
        XCTAssertEqual(TagColor.fromHex("#FF2D55"), .red)
        XCTAssertEqual(TagColor.fromHex(""), .none)
        XCTAssertEqual(TagColor.fromHex(nil), .none)
    }

    func testTagColorIndexInit() {
        let tag = Tag(name: "工作", colorIndex: .blue)
        XCTAssertEqual(tag.colorIndex, .blue)
        XCTAssertEqual(tag.color, TagColor.blue.hex)
    }
}
