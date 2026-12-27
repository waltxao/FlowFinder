import AppKit
import XCTest
@testable import FlowFinder

/// 图 A · 侧边薄纸叠边轨道的黑盒回归（2026-12-18 定案）。
///
/// 覆盖五件事：① 前景永远是完整卡、不出现被窗口裁掉半张的残卡；② 溢出卡退到两侧
/// 做 1–3 层薄纸叠边；③ 只有横向滑动才翻卡，纵向滚动完全放行给列表；④ 双预览体系
/// （空格浮窗 + 双击预览卡 + 关闭回位）且无常驻侧栏；⑤ 宽卡展开底坞钳制 680 并居中。
final class FF02CorridorRefactorTests: XCTestCase {

    private func makeController(width: CGFloat = 1200, height: CGFloat = 800,
                                frame: NSRect? = nil) -> MainWindowController {
        FFDeckPresentationPolicy.setEnabled(true)
        let c = MainWindowController(startsWithSinglePane: false,
                                     showImmediately: false, runsSelfTests: false)
        if let window = c.window {
            window.setFrame(frame ?? NSRect(x: 100, y: 100, width: width, height: height), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        return c
    }

    private func makeTempDir(_ tag: String) throws -> String {
        let dir = NSTemporaryDirectory() + "ff-02-fix-\(tag)-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0..<8 {
            try "sample \(i)".write(toFile: dir + "/file-\(i).txt", atomically: true, encoding: .utf8)
        }
        return dir
    }

    private func configure(_ controller: MainWindowController, tabs: [PaneTabSession], columns: Int = 2) {
        let active = tabs.firstIndex(where: { $0.isFileTab }) ?? 0
        controller.leftTabsStore?.replaceAll(tabs, activeAt: active)
        controller.rightTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.thirdTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.fourthTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.isSinglePaneMode = false
        controller.cardDeck.isSinglePaneMode = false
        controller.targetColumns = columns
        controller.cardDeck.targetColumns = columns
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func screenPoint(of view: NSView, local: NSPoint, in window: NSWindow) -> NSPoint {
        window.convertToScreen(view.convert(NSRect(origin: local, size: .zero), to: nil)).origin
    }

    /// 构造一个真实滚动事件（横向 dx / 纵向 dy，像素单位）。
    private func scrollEvent(dx: CGFloat, dy: CGFloat,
                             phase: CGScrollPhase) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                       wheelCount: 2,
                                       wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0))
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    /// ① 完整卡窗口 + ② 侧边薄纸叠边 + 单图钉
    @MainActor
    func testForegroundCardsStayWholeAndOverflowGoesToSideStacks() throws {
        let dirs = try (0..<4).map { try makeTempDir("under-\($0)") }
        let controller = makeController(width: 1400, height: 820)
        defer { controller.endDeckTakeover(); controller.close() }
        let deck = controller.cardDeck

        configure(controller, tabs: [PaneTabSession(state: PaneState(path: dirs[0]))])
        deck.layout(in: NSSize(width: 1000, height: 600))
        XCTAssertEqual(deck.metrics.cardWidth, 1000, accuracy: 0.5, "单卡必须铺满舞台")
        XCTAssertEqual(deck.visibleCardViews.count, 1)

        configure(controller, tabs: (0..<2).map { PaneTabSession(state: PaneState(path: dirs[$0])) })
        deck.layout(in: NSSize(width: 1000, height: 600))
        let gap = FFDeckLayoutMath.handleWidth
        XCTAssertEqual(deck.metrics.cardWidth, (1000 - gap) / 2, accuracy: 1.5, "双卡平分")
        XCTAssertEqual(deck.visibleCardViews.count, 2)
        for card in deck.visibleCardViews {
            XCTAssertLessThanOrEqual(card.frame.maxX, 1000 + 0.5, "前景卡不得越过舞台右沿（不许半张残卡）")
            XCTAssertGreaterThanOrEqual(card.frame.width, FFDeckLayoutMath.minCardWidth - 0.5, "卡宽不得低于 380")
        }

        configure(controller, tabs: (0..<4).map { PaneTabSession(state: PaneState(path: dirs[$0])) })
        deck.layout(in: NSSize(width: 1000, height: 600))
        let visible = deck.visibleCardViews
        let under = deck.leftUnderCardViews.count + deck.rightUnderCardViews.count
        XCTAssertGreaterThan(under, 0, "溢出卡必须退到侧边叠边")
        XCTAssertLessThanOrEqual(visible.count, 2, "1000pt 舞台只装得下 2 张完整卡")
        for card in visible {
            XCTAssertLessThanOrEqual(card.frame.maxX, 1000 + 0.5, "任何前景卡都必须完整落在舞台内")
            XCTAssertGreaterThanOrEqual(card.frame.width, FFDeckLayoutMath.minCardWidth - 0.5)
        }
        // 叠边逐层垂直内缩 8pt、逐层变淡 —— 这是「干净薄纸」而不是残字。
        if let d1 = deck.leftUnderCardViews.first {
            XCTAssertEqual(d1.frame.minY, 8, accuracy: 0.5, "d1 垂直内缩 8pt")
            XCTAssertEqual(d1.alphaValue, 0.88, accuracy: 0.02, "d1 透明度 0.88")
        }
        if deck.leftUnderCardViews.count >= 2 {
            XCTAssertEqual(deck.leftUnderCardViews[1].frame.minY, 16, accuracy: 0.5, "d2 垂直内缩 16pt")
        }

        // 此处舞台只能容纳两栏，仍然只有一个锁位。
        XCTAssertEqual(FFCardLockPolicy.maxLocks(visibleCount: 2), 1)
        controller.toggleCardLock(deck.cards[0].id)
        XCTAssertEqual(deck.userPinnedCount, 1, "最多只能钉 1 张")
        XCTAssertEqual(deck.cards.first?.id, deck.cards[0].id)
        controller.toggleCardLock(deck.cards[2].id)
        XCTAssertEqual(deck.userPinnedCount, 1, "已有钉位时只能替换")
        XCTAssertEqual(deck.lockedCardViews.count, 1)
        let pinnedX = deck.lockedCardViews.first?.frame.minX ?? -1
        deck.step(1)
        XCTAssertEqual(deck.lockedCardViews.first?.frame.minX ?? -2, pinnedX, accuracy: 0.5,
                       "固定卡不随轨道翻卡移动")
    }

    /// ③ 只有横向滑动才翻卡；纵向滚动完全放行
    @MainActor
    func testOnlyHorizontalSwipeStepsAndVerticalScrollPassesThrough() throws {
        let dirs = try (0..<4).map { try makeTempDir("swipe-\($0)") }
        let controller = makeController(width: 1200, height: 800)
        defer { controller.endDeckTakeover(); controller.close() }
        configure(controller, tabs: dirs.map { PaneTabSession(state: PaneState(path: $0)) })
        let deck = controller.cardDeck
        deck.layout(in: NSSize(width: 900, height: 600))
        let stage = deck.stageView
        let before = deck.focusedCardIDForQA

        // 纵向占优的滚轮必须**不翻卡**（列表上下滚动不能被劫持）。
        stage.scrollWheel(with: try scrollEvent(dx: 0, dy: -40, phase: .changed))
        XCTAssertEqual(deck.focusedCardIDForQA, before, "纵向滚动不得翻卡")

        // 横向累计越过阈值才翻一张。
        stage.scrollWheel(with: try scrollEvent(dx: -90, dy: 0, phase: .began))
        XCTAssertNotEqual(deck.focusedCardIDForQA, before, "横向滑动必须翻卡")
        let afterOne = deck.focusedCardIDForQA
        // 冷却期内继续同向滑动不应连跳。
        stage.scrollWheel(with: try scrollEvent(dx: -90, dy: 0, phase: .changed))
        XCTAssertEqual(deck.focusedCardIDForQA, afterOne, "一次手势只翻一张")

    }

    /// ④ 双预览体系：空格浮窗不动轨道 / 双击预览卡 / 关闭回位 / 无常驻侧栏
    @MainActor
    func testTwoTierPreviewSpaceOverlayDoubleClickAndCloseRestoresSource() throws {
        let dir = try makeTempDir("preview-two-tier")
        let alpha = dir + "/alpha.txt", beta = dir + "/beta.txt"
        try "alpha preview text".write(toFile: alpha, atomically: true, encoding: .utf8)
        try "beta preview text".write(toFile: beta, atomically: true, encoding: .utf8)
        XCTAssertTrue(FFPreviewCapability.canPreviewInApp(url: URL(fileURLWithPath: alpha)))
        for ext in ["app", "docx", "xlsx", "psd", "zip"] {
            XCTAssertFalse(FFPreviewCapability.canPreviewInApp(url: URL(fileURLWithPath: dir + "/blocked.\(ext)")), ext)
        }

        let controller = makeController(width: 1400, height: 820)
        defer { FFQuickLookOverlayPanel.shared.dismiss(); controller.endDeckTakeover(); controller.close() }
        configure(controller, tabs: [PaneTabSession(state: PaneState(path: dir))])
        let slot = controller.activePaneSlot
        let vm = controller.viewModel(slot: slot)
        vm.state.path = dir
        let subfolder = dir + "/folder"
        try FileManager.default.createDirectory(atPath: subfolder, withIntermediateDirectories: false)
        let folderEntry = FileEntry(path: subfolder, name: "folder", isDirectory: true)
        vm.state.files = [folderEntry,
            FileEntry(path: alpha, name: "alpha.txt", isDirectory: false),
            FileEntry(path: beta, name: "beta.txt", isDirectory: false),
        ]
        let entries = vm.files.filter { !$0.isDirectory }
        let alphaEntry = try XCTUnwrap(entries.first(where: { $0.path == alpha }))
        vm.selectFile(folderEntry)
        controller.handleQuickLook()
        XCTAssertEqual(controller.quickLookOverlayPathForTesting, subfolder)
        controller.dismissQuickLookOverlay()
        vm.selectFile(alphaEntry)
        let cardsBefore = controller.cardDeck.cards.map(\.id)
        let slotsBefore = controller.cardDeck.trackWindow.slots

        controller.handleQuickLook()
        XCTAssertTrue(controller.quickLookOverlayShownForTesting, "空格必须弹出轻量浮窗")
        XCTAssertEqual(controller.quickLookOverlayPathForTesting, alpha)
        XCTAssertEqual(controller.cardDeck.cards.map(\.id), cardsBefore, "浮窗不得改卡片集合")
        XCTAssertEqual(controller.cardDeck.trackWindow.slots, slotsBefore, "浮窗不得改视口")
        controller.quickLookOverlayStepForTesting(1)
        XCTAssertNotEqual(controller.quickLookOverlayPathForTesting, alpha, "方向键换文件")
        controller.dismissQuickLookOverlay()
        XCTAssertFalse(controller.quickLookOverlayShownForTesting)

        // B4-1：常驻预览侧栏（FFDockedPreviewBar）连同退役测试钩子已物理删除；
        // 这里改为扫描真实窗口视图树类名，确保运行时不存在该类视图。
        var foundDockedBar = false
        func scanDockedBar(_ view: NSView) {
            if String(describing: type(of: view)).contains("DockedPreviewBar") { foundDockedBar = true }
            for sub in view.subviews { scanDockedBar(sub) }
        }
        if let root = controller.window?.contentView { scanDockedBar(root) }
        XCTAssertFalse(foundDockedBar, "常驻预览侧栏必须已删除")

        // 双击 → 源卡右侧正式预览卡；关闭 → 自动回到来源卡。
        let sourceID = try XCTUnwrap(controller.cardDeck.focusedCardIDForQA)
        controller.handleDoubleClick(alphaEntry, slot: slot)
        let pump = expectation(description: "preview card inserted")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { pump.fulfill() }
        wait(for: [pump], timeout: 1.5)
        let previewID = try XCTUnwrap(controller.cardDeck.cards.first(where: {
            if case .preview = $0.kind { return true }; return false
        })?.id, "双击可预览文件必须打开正式预览卡")
        let pIndex = try XCTUnwrap(controller.cardDeck.cards.firstIndex(where: { $0.id == previewID }))
        let sIndex = try XCTUnwrap(controller.cardDeck.cards.firstIndex(where: { $0.id == sourceID }))
        XCTAssertEqual(pIndex, sIndex + 1, "预览卡插在源卡右侧")

        controller.closePill(previewID.uuidString)
        let pump2 = expectation(description: "preview card closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { pump2.fulfill() }
        wait(for: [pump2], timeout: 1.5)
        XCTAssertFalse(controller.cardDeck.cards.contains(where: { $0.id == previewID }), "预览卡必须关闭")
        XCTAssertEqual(controller.cardDeck.focusedCardIDForQA, sourceID, "关闭预览必须回到来源卡")
    }

    /// ⑤ 宽卡展开底坞钳制 680 并居中
    @MainActor
    func testWideCardExpandedDockClampedAndCentered() throws {
        let dirA = try makeTempDir("dock-A"), dirB = try makeTempDir("dock-B")
        let controller = makeController(width: 2000, height: 820)
        defer { controller.endDeckTakeover(); controller.close() }
        let tabs = [PaneTabSession(state: PaneState(path: dirA)), PaneTabSession(state: PaneState(path: dirB))]
        configure(controller, tabs: tabs)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.focusCard(tabs[0].id)
        let coordinator = controller.windowDockCoordinator
        coordinator.refresh()
        XCTAssertGreaterThan(coordinator.lastSlotRect.width, FFDockLayoutContract.maxExpandedDockWidth,
                             "宽卡夹具必须超过舒适展开上限")
        coordinator.model.setState(.expanded)
        coordinator.refresh()
        let body = coordinator.host.convert(coordinator.host.dockBodyRect, to: nil)
        XCTAssertLessThanOrEqual(body.width, FFDockLayoutContract.maxExpandedDockWidth + 0.5,
                                 "展开底坞宽度必须钳制在 680pt 内")
        XCTAssertEqual(body.midX, coordinator.lastSlotRect.midX, accuracy: 1.5, "钳制后必须居中")
    }
}
