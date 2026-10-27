import AppKit
import XCTest

@testable import FlowFinder

final class FFToolTabPlacementPolicyTests: XCTestCase {
    private func contents(left: [FFTabContent] = [.files],
                          right: [FFTabContent] = [.files]) -> [PaneSide: [FFTabContent]] {
        [.left: left, .right: right]
    }

    func testExistingToolInActivePaneIsFocused() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .settings, activePane: .left,
            contents: contents(left: [.files, .tool(.settings)]),
            isSinglePane: false)
        XCTAssertEqual(result, .existing(.left))
    }

    func testExistingToolInOtherPaneIsFocusedBeforeCreatingAnother() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .duplicateScan, activePane: .left,
            contents: contents(right: [.files, .tool(.duplicateScan)]),
            isSinglePane: false)
        XCTAssertEqual(result, .existing(.right))
    }

    /// 单栏时另一侧（隐藏栏）已有工具：仍返回 existing，调用方负责展开到该侧。
    func testExistingToolInHiddenPaneIsReportedInSingleMode() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .taskCenter, activePane: .left,
            contents: contents(right: [.tool(.taskCenter)]),
            isSinglePane: true)
        XCTAssertEqual(result, .existing(.right))
    }

    func testDualPaneWithoutToolOpensInNonFocusedPane() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .settings, activePane: .right,
            contents: contents(), isSinglePane: false)
        XCTAssertEqual(result, .newInOtherPane(.left))
    }

    func testSinglePaneWithoutToolSplitsFromActivePane() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .duplicateScan, activePane: .left,
            contents: contents(left: [.files, .files]), isSinglePane: true)
        XCTAssertEqual(result, .splitFromSingle(.left))
    }

    /// 欢迎页例外：永不自动分栏，始终占当前活动栏。
    func testWelcomeNeverSplitsEvenInSinglePane() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .welcome, activePane: .right,
            contents: contents(), isSinglePane: true)
        XCTAssertEqual(result, .newInActivePane(.right))
    }

    func testWelcomeUsesActivePaneInDualMode() {
        let result = FFToolTabPlacementPolicy.placement(
            tool: .welcome, activePane: .left,
            contents: contents(), isSinglePane: false)
        XCTAssertEqual(result, .newInActivePane(.left))
    }

    func testToolTabTitlesAndSymbolsAreComplete() {
        for tool in FFToolTabID.allCases {
            XCTAssertFalse(tool.title.isEmpty)
            XCTAssertNotNil(NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: nil),
                            "\(tool.rawValue) 的标签图标不存在: \(tool.symbolName)")
        }
    }

    func testFileSessionDefaultsToFilesContentAndKeepsLegacyTitle() {
        let session = PaneTabSession(state: PaneState(path: "/tmp/alpha"))
        XCTAssertTrue(session.isFileTab)
        XCTAssertNil(session.toolID)
        XCTAssertEqual(session.title, "alpha")

        var tool = session
        tool.content = .tool(.settings)
        XCTAssertFalse(tool.isFileTab)
        XCTAssertEqual(tool.toolID, .settings)
        XCTAssertEqual(tool.title, "设置")
    }
}
