import AppKit
import XCTest

@testable import FlowFinder

final class FFChromeIconTests: XCTestCase {
    /// 映射表里的每个 SF 名称必须在当前系统真实存在（L3 的 0 自绘前提）。
    func testEveryMappedSymbolExists() {
        XCTAssertGreaterThanOrEqual(FFChromeIcon.mapping.count, 25)
        for (icon, name) in FFChromeIcon.mapping {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil),
                            "\(icon.rawValue) 映射的 SF 符号不存在: \(name)")
        }
    }

    /// 导航动作必须走 SF，而不是回退到旧图标层。
    func testNavigationActionUsesSFTemplate() {
        XCTAssertEqual(FFChromeIcon.mapping[.chevronLeft], "chevron.left")
        let image = FFChromeIcon.image(.chevronLeft, size: 14)
        XCTAssertNotNil(image)
        XCTAssertTrue(image?.isTemplate ?? false)
    }

    /// 未登记的文件类型图标继续回退到旧图标层，B1 不改文件类型语义。
    func testUnmappedFileTypeFallsBackToLegacyIcon() {
        XCTAssertNil(FFChromeIcon.mapping[.fileImage])
        XCTAssertNotNil(FFChromeIcon.image(.fileImage, size: 16))
    }

    /// 同一导航语义在映射表中只能对应一个 SF 名称，避免同类动作出现两种图标。
    func testToolbarSemanticsAreDistinct() {
        let pairs: [(FFIconName, String)] = [
            (.chevronLeft, "chevron.left"),
            (.chevronRight, "chevron.right"),
            (.chevronUp, "arrow.up"),
            (.refreshCw, "arrow.clockwise"),
            (.list, "list.bullet"),
            (.grid2x2, "square.grid.2x2"),
        ]
        XCTAssertEqual(Set(pairs.map(\.1)).count, pairs.count)
        for (icon, name) in pairs {
            XCTAssertEqual(FFChromeIcon.mapping[icon], name)
        }
    }

    /// 回归护栏：导航层动作图标必须经过解析器；文件类型图标仍允许旧图标层。
    func testNavigationCallSitesUseResolver() throws {
        let uiDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FlowFinder/UI")
        let chromeFiles = ["PaneToolbar.swift", "PaneTabs.swift", "FFToolsBar.swift",
                           "SidebarView.swift", "ExpandableDetailsBar.swift",
                           "MainWindowController.swift"]
        for file in Set(chromeFiles) {
            let source = try String(contentsOf: uiDir.appendingPathComponent(file), encoding: .utf8)
            XCTAssertTrue(source.contains("FFChromeIcon.image("),
                          "\(file) 的导航图标仍绕过 FFChromeIcon")
        }
    }
}
