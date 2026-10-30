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

    // MARK: - B3 SF-2：智能文件夹分区（注入 temp-backed service）

    private func makeTempSmartFolderDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sidebar-smarts-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSidebar(service: SmartFolderService) -> SidebarView {
        SidebarView(frame: NSRect(x: 0, y: 0, width: 220, height: 600),
                    smartFolderService: service)
    }

    func testSmartFoldersSectionShowsEmptyState() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let sidebar = makeSidebar(service: SmartFolderService(directory: dir))
        XCTAssertTrue(sidebar.smartFolderRowsForTesting.isEmpty)
        XCTAssertEqual(sidebar.smartFolderEmptyStateForTesting?.stringValue, "暂无智能文件夹")
    }

    func testSmartFoldersRowsRebuildOnChangeNotification() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let first = try XCTUnwrap(service.create(name: "报表",
                                                 criteria: SmartFolderCriteria(nameContains: "报表")))
        let sidebar = makeSidebar(service: service)
        XCTAssertEqual(sidebar.smartFolderRowsForTesting.map(\.title), ["报表"])

        // service.create/delete 同步广播 `.smartFoldersDidChange`，侧栏必须重建行。
        let second = try XCTUnwrap(service.create(name: "月度报表",
                                                  criteria: SmartFolderCriteria(nameContains: "月度")))
        XCTAssertEqual(Set(sidebar.smartFolderRowsForTesting.map(\.title)), ["报表", "月度报表"])

        service.delete(second)
        XCTAssertEqual(sidebar.smartFolderRowsForTesting.map(\.title), ["报表"])

        service.delete(first)
        XCTAssertTrue(sidebar.smartFolderRowsForTesting.isEmpty)
        XCTAssertEqual(sidebar.smartFolderEmptyStateForTesting?.stringValue, "暂无智能文件夹")
    }

    func testSmartFolderRowPostsOpenRequestWithOriginatingWindow() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表",
                                                  criteria: SmartFolderCriteria(nameContains: "报表")))

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        // 测试宿主没有事件循环：避免 close()/自动释放与 XCTest 内存检查器冲突。
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }
        let sidebar = makeSidebar(service: service)
        window.contentView = sidebar
        sidebar.layoutSubtreeIfNeeded()

        var captured: Notification?
        let token = NotificationCenter.default.addObserver(
            forName: .openSmartFolderRequested, object: nil, queue: nil
        ) { captured = $0 }
        defer { NotificationCenter.default.removeObserver(token) }

        let row = try XCTUnwrap(sidebar.smartFolderRowsForTesting.first)
        // 直接发送 action，不模拟鼠标事件（测试宿主无事件循环）。
        XCTAssertTrue(row.sendAction(row.action, to: row.target))

        let notification = try XCTUnwrap(captured)
        XCTAssertTrue(notification.object as AnyObject? === window,
                      "open 通知必须携带发起窗口")
        let received = try XCTUnwrap(notification.userInfo?["folder"] as? SmartFolder)
        // 目录枚举返回 /private/var，构造的 URL 是 /var：按标准化路径比较同一个文件。
        XCTAssertEqual(received.url.standardizedFileURL, folder.url.standardizedFileURL)
        XCTAssertEqual(received.name, folder.name)
        XCTAssertEqual(received.criteria, folder.criteria)
    }
}
