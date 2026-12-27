import AppKit
import XCTest

@testable import FlowFinder

final class FFChromeIconTests: XCTestCase {
    /// 单一映射表里的每个 SF 名称必须在当前系统真实存在（L3 的 0 自绘前提）。
    func testEveryMappedSymbolExists() {
        XCTAssertGreaterThanOrEqual(FFChromeIcon.mapping.count, 100)
        for (icon, name) in FFChromeIcon.mapping {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil),
                            "\(icon.rawValue) 映射的 SF 符号不存在: \(name)")
        }
    }

    /// 导航动作必须走 SF template 图。
    func testNavigationActionUsesSFTemplate() {
        XCTAssertEqual(FFChromeIcon.mapping[.chevronLeft], "chevron.left")
        let image = FFChromeIcon.image(.chevronLeft, size: 14)
        XCTAssertNotNil(image)
        XCTAssertTrue(image?.isTemplate ?? false)
    }

    /// L3 A 单一入口：文件类型 / 文件夹也进同一张 SF 映射表，
    /// 旧「未登记则回退 Phosphor / Lucide」两层架构作废（PLAN §4 :86）。
    func testFileTypesUseSFSymbolsInSingleTable() {
        XCTAssertEqual(FFChromeIcon.mapping[.fileImage], "photo")
        XCTAssertEqual(FFChromeIcon.mapping[.fileText], "doc.text")
        XCTAssertEqual(FFChromeIcon.mapping[.folder], "folder")
        XCTAssertNotNil(FFChromeIcon.image(.fileImage, size: 16))
    }

    /// 同一导航语义在映射表中只能对应一个 SF 名称，避免同类动作出现两种图标。
    func testToolbarSemanticsAreDistinct() {
        let pairs: [(FFIconName, String)] = [
            (.chevronLeft, "chevron.left"),
            (.chevronRight, "chevron.right"),
            // R00b（2026-12-03，Plan 05）：chevronUp 由误配 `arrow.up` 改回 `chevron.up`。
            (.chevronUp, "chevron.up"),
            (.refreshCw, "arrow.clockwise"),
            (.list, "list.bullet"),
            (.grid2x2, "square.grid.2x2"),
        ]
        XCTAssertEqual(Set(pairs.map(\.1)).count, pairs.count)
        for (icon, name) in pairs {
            XCTAssertEqual(FFChromeIcon.mapping[icon], name)
        }
    }

    /// 回归护栏：导航层动作图标必须经过解析器（文件类型现也走同一入口）。
    func testNavigationCallSitesUseResolver() throws {
        let uiDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FlowFinder/UI")
        func source(_ file: String) throws -> String {
            let path: URL
            if ProcessInfo.processInfo.environment["FF_OFFSCREEN_TESTS"] == "1" {
                let flat = "UI__" + file.replacingOccurrences(of: "/", with: "__")
                path = URL(fileURLWithPath: "/tmp/ff-src-snapshot").appendingPathComponent(flat)
            } else {
                path = uiDir.appendingPathComponent(file)
            }
            return try String(contentsOf: path, encoding: .utf8)
        }
        for file in ["PaneToolbar.swift", "PaneTabs.swift", "SidebarView.swift", "MainWindowController.swift"] {
            XCTAssertTrue(try source(file).contains("FFChromeIcon.image("),
                          "\(file) 的导航图标仍绕过 FFChromeIcon")
        }
        let bar = try source("SwiftUI/FFTopBarClustersSwiftUIView.swift")
        XCTAssertTrue(bar.contains(#"FFFinderGlassCircleButton(systemName: "arrow.up""#))
        XCTAssertTrue(bar.contains(#"FFGlassCapsuleItemButton(systemName: "chevron.left""#))
        XCTAssertTrue(bar.contains(#"FFGlassCapsuleItemButton(systemName: "chevron.right""#))
    }
}
