import AppKit
import XCTest

@testable import FlowFinder

final class FFSidebarB2Tests: XCTestCase {
    private func device(removable: Bool = false, network: Bool = false) -> DeviceItem {
        DeviceItem(name: "Test", path: "/Volumes/Test", isRemovable: removable,
                   isNetwork: network, totalSize: 0, freeSize: 0)
    }

    func testEjectOnlyForRemovableOrNetworkVolumes() {
        XCTAssertFalse(FFSidebarDevicePolicy.canEject(device()))
        XCTAssertTrue(FFSidebarDevicePolicy.canEject(device(removable: true)))
        XCTAssertTrue(FFSidebarDevicePolicy.canEject(device(network: true)))
    }

    func testDeviceIconsAreDistinguishable() {
        XCTAssertEqual(FFSidebarDevicePolicy.iconName(for: device()).rawValue, "hard-drive")
        XCTAssertEqual(FFSidebarDevicePolicy.iconName(for: device(removable: true)).rawValue, "externaldrive")
        XCTAssertEqual(FFSidebarDevicePolicy.iconName(for: device(network: true)).rawValue, "network")
        for icon in [FFSidebarDevicePolicy.iconName(for: device()),
                     FFSidebarDevicePolicy.iconName(for: device(removable: true)),
                     FFSidebarDevicePolicy.iconName(for: device(network: true))] {
            XCTAssertNotNil(FFChromeIcon.image(icon, size: 18))
        }
    }

    func testSelectionCapsuleUsesHalfRowHeight() {
        XCTAssertEqual(FFMainWindowMetrics.sidebarCapsuleRadius(forRowHeight: 30), 15)
        XCTAssertEqual(FFMainWindowMetrics.sidebarCapsuleRadius(forRowHeight: 44), 22)
    }

    func testVersionIsNotInTheSidebar() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        let version = FFBuildInfo.displayVersion
        let texts = collectTexts(in: controller.sidebarView)
        XCTAssertFalse(texts.contains(version), "版本号应只在关于页，不应出现在侧栏：\(texts)")
    }

    private func collectTexts(in view: NSView) -> [String] {
        var result: [String] = []
        if let field = view as? NSTextField, !field.stringValue.isEmpty {
            result.append(field.stringValue)
        }
        for sub in view.subviews {
            result.append(contentsOf: collectTexts(in: sub))
        }
        return result
    }
}
