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

    // MARK: - I2 / I3：编辑条件入口与无法读取行

    private func makeWindowSidebar(service: SmartFolderService) -> (NSWindow, SidebarView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let sidebar = makeSidebar(service: service)
        window.contentView = sidebar
        sidebar.layoutSubtreeIfNeeded()
        return (window, sidebar)
    }

    /// I2：右键「编辑条件…」只在无损文件夹上可用，点击后发出窗口作用域的
    /// `.editSmartFolderRequested`，payload 携带同一个 SmartFolder。
    func testSmartFolderEditMenuPostsWindowScopedRequestForLosslessFolder() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = SmartFolderService(directory: dir)
        let folder = try XCTUnwrap(service.create(name: "报表",
                                                  criteria: SmartFolderCriteria(nameContains: "报表")))
        let (window, sidebar) = makeWindowSidebar(service: service)
        defer { window.orderOut(nil) }

        let menu = try XCTUnwrap(sidebar.smartFolderMenuForTesting(folder.url))
        let edit = try XCTUnwrap(menu.items.first { $0.title == "编辑条件…" })
        XCTAssertTrue(edit.isEnabled)
        XCTAssertNotNil(edit.toolTip)

        var captured: Notification?
        let token = NotificationCenter.default.addObserver(
            forName: .editSmartFolderRequested, object: nil, queue: nil
        ) { captured = $0 }
        defer { NotificationCenter.default.removeObserver(token) }

        XCTAssertTrue(NSApp.sendAction(edit.action!, to: edit.target, from: edit))

        let notification = try XCTUnwrap(captured)
        XCTAssertTrue(notification.object as AnyObject? === window,
                      "编辑请求必须携带发起窗口")
        let received = try XCTUnwrap(notification.userInfo?["folder"] as? SmartFolder)
        XCTAssertEqual(received.url.standardizedFileURL, folder.url.standardizedFileURL)
        XCTAssertTrue(received.isLossless)
    }

    /// I2：非无损（外部混有条件）的文件夹不能编辑，菜单项置灰并说明原因。
    func testSmartFolderEditMenuDisabledForNonLosslessFolder() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("外部.savedSearch")
        let raw = "kMDItemFSName == \"*报表*\"cd && kMDItemContentType == \"com.adobe.pdf\""
        let plist: [String: Any] = ["CompatibleVersion": 1, "RawQuery": raw,
                                    "RawQueryDict": ["FinderFilesOnly": true, "RawQuery": raw]]
        try PropertyListSerialization
            .data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url)

        let service = SmartFolderService(directory: dir)
        XCTAssertEqual(service.folders.count, 1)
        let folder = try XCTUnwrap(service.folders.first)
        XCTAssertFalse(folder.isLossless)

        let (window, sidebar) = makeWindowSidebar(service: service)
        defer { window.orderOut(nil) }

        let menu = try XCTUnwrap(sidebar.smartFolderMenuForTesting(folder.url))
        let edit = try XCTUnwrap(menu.items.first { $0.title == "编辑条件…" })
        XCTAssertFalse(edit.isEnabled)
        let tooltip = try XCTUnwrap(edit.toolTip)
        XCTAssertTrue(tooltip.contains("无法识别"), tooltip)

        var posted = false
        let token = NotificationCenter.default.addObserver(
            forName: .editSmartFolderRequested, object: nil, queue: nil) { _ in posted = true }
        defer { NotificationCenter.default.removeObserver(token) }
        // 即使被程序化触发，处理器也必须拦住非无损文件夹（不发编辑通知）。
        _ = NSApp.sendAction(edit.action!, to: edit.target, from: edit)
        XCTAssertFalse(posted)
    }

    /// I3：解析失败的 `.savedSearch` 渲染为禁用行，右键只有「在 Finder 中显示」，没有删除。
    func testUnreadableSavedSearchesRenderDisabledRevealOnlyRows() throws {
        let dir = try makeTempSmartFolderDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let good = try XCTUnwrap(
            SmartFolderService(directory: dir).create(
                name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
        let bad = dir.appendingPathComponent("坏.savedSearch")
        try Data("not a plist".utf8).write(to: bad)

        let service = SmartFolderService(directory: dir)
        let sidebar = makeSidebar(service: service)

        XCTAssertEqual(sidebar.smartFolderRowsForTesting.map(\.title), ["报表", "坏（无法读取）"])
        let rows = sidebar.smartFolderRowsForTesting
        XCTAssertTrue(rows[0].isEnabled)
        XCTAssertFalse(rows[1].isEnabled, "无法读取的智能文件夹行必须禁用")

        let menu = try XCTUnwrap(rows[1].menu)
        XCTAssertEqual(menu.items.map(\.title), ["在 Finder 中显示"])
        XCTAssertFalse(menu.items.contains { $0.title.contains("删除") })
        XCTAssertTrue(rows[1].toolTip?.contains("无法读取") == true)
        _ = good
    }
}
