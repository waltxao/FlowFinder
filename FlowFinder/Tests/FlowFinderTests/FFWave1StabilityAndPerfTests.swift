import AppKit
import Combine
import XCTest
@testable import FlowFinder

final class FFWave1StabilityAndPerfTests: XCTestCase {

    private func makeTempDir(_ prefix: String) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeController(width: CGFloat = 1400, height: CGFloat = 860) -> MainWindowController {
        FFDeckPresentationPolicy.setEnabled(true)
        let c = MainWindowController(startsWithSinglePane: false,
                                     showImmediately: false,
                                     runsSelfTests: false)
        if let window = c.window {
            var frame = window.frame
            frame.size = NSSize(width: width, height: height)
            window.setFrame(frame, display: false)
        }
        c.window?.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    // 1. 外置卷推出接线与错误提示
    @MainActor
    func testSidebarEjectBindingAndErrorMessages() throws {
        let view = SidebarView(frame: NSRect(x: 0, y: 0, width: 240, height: 640))
        let models = Mirror(reflecting: view).children.compactMap { $0.value as? FFSidebarViewModel }
        let model = try XCTUnwrap(models.first, "SidebarView 必须持有 sidebarModel")
        let callback = try XCTUnwrap(model.onEjectVolume, "sidebarModel.onEjectVolume 必须已绑定")

        var hitPath: String?
        FFVolumeEjectService.ejectOverrideForTesting = { path, completion in
            hitPath = path
            completion(.failure(.busy))
        }
        var alertTitle: String?
        var alertMessage: String?
        let exp = expectation(description: "eject completion")
        FFGlassDialogPresenter.shared.testInterceptor = { dialog, _ in
            alertTitle = dialog.title
            alertMessage = dialog.message
            exp.fulfill()
            return 0
        }
        defer {
            FFVolumeEjectService.ejectOverrideForTesting = nil
            FFGlassDialogPresenter.shared.testInterceptor = nil
        }
        callback("/Volumes/TestEject")
        wait(for: [exp], timeout: 1.0)
        XCTAssertEqual(hitPath, "/Volumes/TestEject", "点击推出必须走 FFVolumeEjectService")
        XCTAssertTrue(alertTitle?.contains("无法推出") == true, "失败必须给出可读弹窗")
        XCTAssertTrue(alertMessage?.contains("正在被使用") == true, "busy 错误必须给出具体中文原因")
        XCTAssertFalse(FFVolumeEjectError.busy.userMessage.isEmpty)
        XCTAssertFalse(FFVolumeEjectError.permissionDenied.userMessage.isEmpty)
        XCTAssertFalse(FFVolumeEjectError.notMounted.userMessage.isEmpty)
        let mapped = FFVolumeEjectService.mapError(NSError(domain: NSPOSIXErrorDomain, code: 16))
        XCTAssertEqual(mapped, .busy)
        let osStatusBusy = FFVolumeEjectService.mapError(
            NSError(domain: NSOSStatusErrorDomain, code: -47))
        XCTAssertEqual(osStatusBusy, .busy, "macOS 卷占用 OSStatus -47 必须归类为 busy")
    }

    // 2. 统一可推出策略
    func testVolumeEjectPolicyInternalExternalAndNetwork() {
        let internalTraits = FFSidebarVolumeTraits(isRemovable: false, isEjectable: false,
                                                   isNetwork: false, isInternal: true,
                                                   isLocal: true, isRootVolume: false)
        XCTAssertFalse(FFSidebarDevicePolicy.canEject(internalTraits), "内置 APFS 不可推出")
        let internalDevice = DeviceItem(name: "InternalAPFS", path: "/Volumes/InternalAPFS",
                                        isRemovable: false, isNetwork: false,
                                        totalSize: 0, freeSize: 0,
                                        isEjectable: false, isInternal: true, isLocal: true)
        XCTAssertFalse(FFSidebarDevicePolicy.canEject(internalDevice))
        XCTAssertFalse(FFSidebarDevicePolicy.canEject(path: "/Volumes/InternalAPFS"))
        let external = DeviceItem(name: "External", path: "/Volumes/External",
                                  isRemovable: false, isNetwork: false,
                                  totalSize: 0, freeSize: 0, isEjectable: true)
        XCTAssertTrue(FFSidebarDevicePolicy.canEject(external), "可弹出外置卷可推出")
        let network = DeviceItem(name: "share", path: "/Volumes/share",
                                 isRemovable: false, isNetwork: true,
                                 totalSize: 0, freeSize: 0)
        XCTAssertTrue(FFSidebarDevicePolicy.canEject(network), "网络卷可推出")
        let root = DeviceItem(name: "Root", path: "/", isRemovable: true, isNetwork: false,
                              totalSize: 0, freeSize: 0, isEjectable: true)
        XCTAssertFalse(FFSidebarDevicePolicy.canEject(root), "根卷永不可推出")

        // 侧栏行模型必须把 DeviceItem.isEjectable 透传到 isEjectable，并统一给出 canEject：
        // 外接 SSD / 雷电盘常见 isRemovable == false + isEjectable == true（Iris-Data 真机形态）。
        let externalRow = FFSidebarPlaceRow.make(device: external, capacityText: "", usedFraction: 0)
        XCTAssertFalse(externalRow.isRemovable, "外接 SSD 物理 removable 可为 false")
        XCTAssertTrue(externalRow.isEjectable, "isEjectable 必须由 DeviceItem 传入行模型")
        XCTAssertTrue(externalRow.canEject, "外接可弹出卷行尾必须可推出")
        let internalRow = FFSidebarPlaceRow.make(device: internalDevice, capacityText: "", usedFraction: 0)
        XCTAssertFalse(internalRow.canEject, "内置卷不得出现推出钮")
        let rootRow = FFSidebarPlaceRow.make(device: root, capacityText: "", usedFraction: 0)
        XCTAssertFalse(rootRow.isEjectable, "根卷即使标记 ejectable 也绝不进入可弹出状态")
        XCTAssertFalse(rootRow.canEject, "系统根卷永不显示推出钮")
        let networkRow = FFSidebarPlaceRow.make(device: network, capacityText: "", usedFraction: 0)
        XCTAssertTrue(networkRow.canEject, "网络卷沿用可推出语义")
    }

    // 3. 非 APFS 容量回退
    func testDiskSpaceFallbackWhenImportantUsageMissing() throws {
        let snap = try XCTUnwrap(FFDiskSpaceProvider.resolve(
            important: nil, opportunistic: 10, available: 123_456_789, total: 999_999_999,
            statfsAvailable: 11_111_111, statfsTotal: 888_888_888))
        XCTAssertEqual(snap.available, 123_456_789, "important 为空时必须用 volumeAvailableCapacity")
        XCTAssertEqual(snap.total, 999_999_999)
        XCTAssertNotEqual(snap.availableSuffixText, "0 GB 可用")
        let fallback = try XCTUnwrap(FFDiskSpaceProvider.resolve(
            important: nil, opportunistic: nil, available: nil, total: 100_000_000,
            statfsAvailable: 22_222_222, statfsTotal: 90_000_000))
        XCTAssertEqual(fallback.available, 22_222_222, "available 也为空时回退 statfs")
        let preferred = try XCTUnwrap(FFDiskSpaceProvider.resolve(
            important: 55_555_555, opportunistic: 10, available: 20_000_000, total: 100_000_000,
            statfsAvailable: 30_000_000, statfsTotal: 90_000_000))
        XCTAssertEqual(preferred.available, 55_555_555, "important > 0 仍优先")
        let real = try XCTUnwrap(FFDiskSpaceProvider.read(path: NSTemporaryDirectory()))
        XCTAssertGreaterThan(real.available, 0, "真实读取不得返回 0 可用")
    }

    // 4. 舞台单源几何不变量
    @MainActor
    func testStageGeometryMatchesEngineWithoutFullWidthTransient() throws {
        let temp = try makeTempDir("ff-wave1-stage-")
        defer { try? FileManager.default.removeItem(at: temp) }
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.setSidebarVisible(true, animated: false)
        controller.applySidebarWidthDelta(300)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        XCTAssertEqual(controller.layoutSidebarWidth, 280, accuracy: 0.5)
        let expectedWidth = FFWindowLayoutEngine.compute(.init(
            windowContentBounds: controller.mainContainerView.bounds,
            sidebarVisible: true, sidebarWidth: controller.layoutSidebarWidth,
            topBarHeight: FFTopBarMetrics.height,
            dockVisible: controller.windowDockCoordinator.isDockVisible,
            dockHeight: controller.windowDockCoordinator.model.dockHeight)).stageFrame.width
        XCTAssertGreaterThan(expectedWidth, 600)
        XCTAssertEqual(controller.cardDeck.stageView.frame.width, expectedWidth, accuracy: 1.0)
        XCTAssertNotEqual(controller.cardDeck.stageView.frame.width, 1400, accuracy: 1.0,
                          "严禁出现 stage=1400 瞬态帧")
        XCTAssertTrue(controller.openOrFocusNewCard())
        controller.flushStageCommitsIfNeeded()
        XCTAssertEqual(controller.cardDeck.stageView.frame.width, expectedWidth, accuracy: 1.0)
        XCTAssertTrue(controller.openOrFocusNewCard())
        controller.flushStageCommitsIfNeeded()
        XCTAssertEqual(controller.cardDeck.stageView.frame.width, expectedWidth, accuracy: 1.0)
        let cards = controller.cardDeck.cards
        let target = try XCTUnwrap(cards.first?.id)
        controller.focusCard(target)
        XCTAssertEqual(controller.cardDeck.stageView.frame.width, expectedWidth, accuracy: 1.0,
                       "切卡后舞台仍须等于单源几何输出")
        controller.selectPillForTesting(try XCTUnwrap(cards.last?.id).uuidString)
        XCTAssertEqual(controller.cardDeck.stageView.frame.width, expectedWidth, accuracy: 1.0)
    }

    // 5. 后台叠放卡顺序与单层退让
    @MainActor
    func testUnderCardsLayoutAfterVisibleAndUseSingleLayerDepth() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let deck = FFCardDeckStageController()
        let cards = (0..<6).map { i in
            FFWorkspaceCardModel(id: UUID(),
                                 kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-\(i)")),
                                 title: "Card \(i)",
                                 subtitle: "0 项")
        }
        deck.configure(cards: cards, focusedSlot: 2)
        _ = deck.layout(in: NSSize(width: 1200, height: 700))
        XCTAssertFalse(deck.visibleCardViews.isEmpty)
        let under = deck.leftUnderCardViews + deck.rightUnderCardViews
        XCTAssertFalse(under.isEmpty, "6 卡中间焦点必须产生后台叠放卡")
        for view in deck.leftUnderCardViews {
            XCTAssertEqual(view.frame.width, deck.visibleCardViews.first?.frame.width ?? -1, accuracy: 0.5,
                           "左叠放卡宽度必须匹配当前可见卡")
        }
        for view in deck.rightUnderCardViews {
            XCTAssertEqual(view.frame.width, deck.visibleCardViews.last?.frame.width ?? -1, accuracy: 0.5,
                           "右叠放卡宽度必须匹配当前可见卡")
        }
        for view in under {
            XCTAssertEqual(view.layer?.transform.m22 ?? 0, 1.0, accuracy: 0.001,
                           "后台卡不得再叠加 scaleY")
            XCTAssertEqual(view.layer?.opacity ?? 1, Float(view.alphaValue), accuracy: 0.001,
                           "后台卡只保留单层 alphaValue 退让")
            XCTAssertLessThan(view.alphaValue, 1.0, "层次由单层 alphaValue 表达")
            XCTAssertFalse(view.hasSnapshotImageForTesting, "底卡已丢弃快照，不得再无效抓图")
        }
    }

    // 6. 侧栏拖拽热路径与折叠隐藏
    @MainActor
    func testSidebarDragHotPathUpdatesComplementaryWidthsAndHidesHandle() {
        let controller = makeController()
        defer { controller.close() }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.applySidebarWidthDelta(-24)
        let sidebarW = controller.sidebarView.frame.width
        let stageW = controller.cardDeck.stageView.frame.width
        XCTAssertGreaterThanOrEqual(sidebarW, 180)
        let expected = FFWindowLayoutEngine.compute(.init(
            windowContentBounds: controller.mainContainerView.bounds,
            sidebarVisible: true, sidebarWidth: sidebarW,
            topBarHeight: FFTopBarMetrics.height,
            dockVisible: controller.windowDockCoordinator.isDockVisible,
            dockHeight: controller.windowDockCoordinator.model.dockHeight)).stageFrame.width
        XCTAssertEqual(stageW, expected, accuracy: 1.0, "拖动后舞台宽度实时互补")
        let handle = controller.sidebarResizeHandleForQA
        XCTAssertEqual(handle?.frame.width ?? 0, 16, accuracy: 0.5, "有效热区 16pt")
        controller.setSidebarVisible(false, animated: false)
        XCTAssertTrue(controller.sidebarResizeHandleForQA?.isHidden == true, "折叠时手柄必须隐藏")
    }

    // 7. FSEvents 噪声过滤
    @MainActor
    func testFSEventsNoisePathIsFiltered() {
        let delegate = AppDelegate()
        let home = NSHomeDirectory()
        let noisePaths = [home + "/Library/Caches/com.test/file.db",
                          home + "/.Trash/item",
                          home + "/project/.git/objects/ab/cdef"]
        for path in noisePaths {
            XCTAssertTrue(FFFileEventFilter.isNoise(path), "噪声路径必须前置拦截：\(path)")
        }
        var noiseBroadcast = false
        let exp = expectation(description: "noise must not broadcast")
        exp.isInverted = true
        let token = NotificationCenter.default.addObserver(
            forName: .fileSystemDidChange, object: nil, queue: .main) { note in
                if let p = note.userInfo?["path"] as? String, p.contains("/Library/") {
                    noiseBroadcast = true
                    exp.fulfill()
                }
            }
        defer { NotificationCenter.default.removeObserver(token) }
        for path in noisePaths { delegate.deliverFileSystemChange(path) }
        wait(for: [exp], timeout: 0.15)
        XCTAssertFalse(noiseBroadcast, "~/Library 等噪声路径不得触发 fileSystemDidChange")
    }

    // 8. FFPillButton macOS 26 玻璃悬停
    @MainActor
    func testPillButtonGlassHoverFeedback() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("仅 macOS 26+") }
        let button = FFPillButton(title: "整理", icon: .boltFill)
        button.frame = NSRect(x: 0, y: 0, width: 88, height: 24)
        button.layoutSubtreeIfNeeded()
        XCTAssertNotNil(button.glassFeedbackLayerForTesting, "macOS 26+ 必须有玻璃反馈层")
        XCTAssertFalse(button.isGlassFeedbackVisibleForTesting)
        button.mouseEntered(with: NSEvent())
        XCTAssertTrue(button.isGlassFeedbackVisibleForTesting, "mouseEntered 必须显示玻璃叠加层")
        XCTAssertEqual(button.glassFeedbackAlphaForTesting, 0.06, accuracy: 0.01)
        button.mouseExited(with: NSEvent())
        XCTAssertFalse(button.isGlassFeedbackVisibleForTesting, "mouseExited 必须隐藏玻璃叠加层")
        button.mouseDown(with: NSEvent())
        XCTAssertTrue(button.isGlassFeedbackVisibleForTesting)
        XCTAssertEqual(button.glassFeedbackAlphaForTesting, 0.12, accuracy: 0.01)
    }

    // 9. 搜索流批处理
    @MainActor
    func testSearchResultBatchingCoalescesPublishedItems() {
        let model = FFSearchCardModel(query: "x", scope: .folder(path: "/tmp", label: "tmp"))
        model.beginBatchIngestForTesting()
        var itemChanges = 0
        let cancellable = model.$items.sink { _ in itemChanges += 1 }
        itemChanges = 0
        defer { cancellable.cancel() }
        for i in 0..<200 {
            model.ingestResultForTesting(FFSearchResult(
                path: "/tmp/file-\(i).txt", name: "file-\(i).txt",
                size: 1, modified: 0, isDir: false))
        }
        XCTAssertEqual(itemChanges, 0, "200 条连续命中不得同步逐条发布")
        let exp = expectation(description: "search batch flush")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        XCTAssertEqual(model.items.count, 200, "批次必须完整提交")
        XCTAssertLessThan(itemChanges, 20, "@Published items 变更次数必须显著小于 200")
    }

    // 10. 起始页直输路径回车
    @MainActor
    func testNewCardDirectSubmitOpensLocalDirectoryImmediately() throws {
        let temp = try makeTempDir("ff-wave1-submit-")
        defer { try? FileManager.default.removeItem(at: temp) }
        var openedFolder: URL?
        var searched: String?
        let view = FFNewCardStartSwiftUIView(
            onOpenFolder: { openedFolder = $0 },
            onOpenSearch: { searched = $0 },
            onOpenTool: { _ in },
            isBuiltinPluginEnabled: { _ in true })
        view.submitDirectInputForTesting(temp.path)
        XCTAssertEqual(openedFolder?.standardizedFileURL.path, temp.standardizedFileURL.path,
                       "合法本地目录必须同步走打开目录分支")
        XCTAssertNil(searched)
        view.submitDirectInputForTesting("/Volumes/非本地路径应走搜索")
        XCTAssertEqual(searched, "/Volumes/非本地路径应走搜索")
    }
}
