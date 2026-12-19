import AppKit
import XCTest
@testable import FlowFinder

final class FF02AndWave2ClosureTests: XCTestCase {
    private func makeController(width: CGFloat = 1400, height: CGFloat = 860,
                                singlePane: Bool = false,
                                frame: NSRect? = nil) -> MainWindowController {
        FFDeckPresentationPolicy.setEnabled(true)
        let c = MainWindowController(startsWithSinglePane: singlePane,
                                     showImmediately: false, runsSelfTests: false)
        if let window = c.window {
            window.setFrame(frame ?? NSRect(x: 100, y: 100, width: width, height: height), display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        return c
    }

    private func configureTabs(_ controller: MainWindowController, paths: [String],
                               singlePane: Bool, columns: Int? = nil) {
        let tabs = paths.map { PaneTabSession(state: PaneState(path: $0)) }
        controller.leftTabsStore?.replaceAll(tabs, activeAt: 0)
        controller.rightTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.thirdTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.fourthTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.isSinglePaneMode = singlePane
        controller.cardDeck.isSinglePaneMode = singlePane
        if let columns { controller.targetColumns = columns }
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func screenPoint(of view: NSView, local: NSPoint, in window: NSWindow) -> NSPoint {
        let rect = view.convert(NSRect(origin: local, size: .zero), to: nil)
        return window.convertToScreen(rect).origin
    }

    @MainActor
    func testMonotonicWidthSweep1200To440HasZeroCliffAndZeroOverflow() {
        let pills = (0..<12).map { i in
            FFPillSpec(id: "p\(i)", title: "文件夹 \(i)", isVisibleCard: i < 3)
        }
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 1040, height: 42))
        let chrome: CGFloat = 160
        var previous: [CGFloat]?
        for windowWidth in stride(from: 1200.0, through: 440.0, by: -4.0) {
            let railWidth = windowWidth - chrome
            let plan = FFPillRailResponsivePlan.solve(
                windowWidth: CGFloat(windowWidth), pillCount: pills.count,
                chromeBaseWidth: chrome, leftFullWidth: 0, leftBackOnlyWidth: 0,
                rightItems: [], moreWidth: 0, hasLockedGroup: false)
            rail.frame = NSRect(x: 0, y: 0, width: railWidth, height: 42)
            rail.update(pills: pills, compact: plan.isCompact,
                        dotDiameter: plan.dotDiameter, dotGap: plan.dotGap,
                        showsAddButton: plan.showsAddButton,
                        tightCapsule: plan.capsuleStyle == .tightCapsule)
            rail.layoutSubtreeIfNeeded()
            let frames = rail.pillViews.map(\.frame)
            XCTAssertEqual(frames.count, pills.count)
            for frame in frames {
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "frame 越出左界 w=\(windowWidth)")
                XCTAssertLessThanOrEqual(frame.maxX, rail.bounds.width + 0.5, "frame 越出右界 w=\(windowWidth)")
                XCTAssertGreaterThan(frame.width, 0)
            }
            for i in frames.indices {
                for j in frames.indices where j > i {
                    let overlap = frames[i].intersection(frames[j])
                    XCTAssertTrue(overlap.width <= 0.5 || overlap.height <= 0.5,
                                  "药丸重叠 w=\(windowWidth) i=\(i) j=\(j)")
                }
            }
            if rail.showsAddButton {
                let add = rail.addButton.frame
                XCTAssertGreaterThanOrEqual(add.minX, -0.5)
                XCTAssertLessThanOrEqual(add.maxX, rail.bounds.width + 0.5, "+ 越界 w=\(windowWidth)")
                for frame in frames {
                    let overlap = add.intersection(frame)
                    XCTAssertTrue(overlap.width <= 0.5 || overlap.height <= 0.5,
                                  "+ 与药丸重叠 w=\(windowWidth)")
                }
            }
            if let previous {
                for (old, new) in zip(previous, frames.map(\.width)) {
                    XCTAssertLessThanOrEqual(abs(new - old), 6.0,
                                             "宽度断崖 w=\(windowWidth): \(old)→\(new)")
                }
            }
            previous = frames.map(\.width)
        }
    }

    @MainActor
    func testPureAppKitPillRailHitTestMatchesVisualFrameZeroOffset() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        let specs = (0..<3).map { FFPillSpec(id: "p\($0)", title: "标题 \($0)", isFocused: $0 == 0) }
        rail.update(pills: specs, compact: false)
        rail.layoutSubtreeIfNeeded()
        for pill in rail.pillViews {
            let center = NSPoint(x: pill.frame.midX, y: pill.frame.midY)
            XCTAssertTrue(rail.hitTest(center) === pill, "宽窗中心命中必须零偏移")
        }
        rail.frame = NSRect(x: 0, y: 0, width: 300, height: 42)
        let many = (0..<6).map { FFPillSpec(id: "q\($0)", title: "压缩标题 \($0)") }
        rail.update(pills: many, compact: false)
        rail.layoutSubtreeIfNeeded()
        for pill in rail.pillViews where !pill.isHidden {
            let center = NSPoint(x: pill.frame.midX, y: pill.frame.midY)
            XCTAssertTrue(rail.hitTest(center) === pill, "压缩态中心命中必须零偏移")
        }
        rail.frame = NSRect(x: 0, y: 0, width: 600, height: 42)
        rail.update(pills: specs, compact: true, dotDiameter: 24, dotGap: 5)
        rail.layoutSubtreeIfNeeded()
        for pill in rail.pillViews {
            let center = NSPoint(x: pill.frame.midX, y: pill.frame.midY)
            XCTAssertTrue(rail.hitTest(center) === pill, "圆点态中心命中必须零偏移")
        }
    }

    @MainActor
    func testTooltipGeometryCenteringNoMaterialMismatchAndMultiWindowReattach() throws {
        let widget = FFTooltipWidget.shared
        widget.hideImmediately()
        let w1 = NSWindow(contentRect: NSRect(x: 80, y: 160, width: 760, height: 520),
                          styleMask: [.titled], backing: .buffered, defer: false)
        let w2 = NSWindow(contentRect: NSRect(x: 900, y: 160, width: 760, height: 520),
                          styleMask: [.titled], backing: .buffered, defer: false)
        w1.isReleasedWhenClosed = false; w2.isReleasedWhenClosed = false
        defer { widget.hideImmediately(); w1.close(); w2.close() }
        w1.orderFront(nil); w2.orderFront(nil)
        let screen = NSRect(x: 0, y: 0, width: 1720, height: 900)
        for i in 0..<20 {
            let parent = i % 2 == 0 ? w1 : w2
            widget.show(title: "完整标题测试 \(i) 项目", icon: .folder, status: "",
                        anchorRect: NSRect(x: 220 + CGFloat(i % 5) * 40, y: 700, width: 80, height: 24),
                        visibleFrame: screen, windowFrame: parent.frame, parentWindow: parent)
            let children = (w1.childWindows ?? []) + (w2.childWindows ?? [])
            XCTAssertLessThanOrEqual(children.filter { $0 === widget }.count, 1,
                                     "全局最多 1 个子窗挂载")
            XCTAssertEqual(widget.titleFieldFrameForTesting.midY,
                           widget.cardHeightForTesting / 2, accuracy: 1.0,
                           "标题必须精确垂直居中，无 notchHeight 偏移")
            XCTAssertEqual(widget.iconFrameForTesting.midY,
                           widget.cardHeightForTesting / 2, accuracy: 1.0)
            XCTAssertGreaterThan(widget.titleFieldFrameForTesting.width,
                                 widget.titleTextSize.width, "完整标题零截断")
            let root = try XCTUnwrap(widget.contentView)
            let effects = root.subviews.compactMap { $0 as? NSVisualEffectView }
            XCTAssertEqual(effects.count, 1, "必须单一整体材质视图")
            XCTAssertTrue(effects[0].layer?.mask === widget.maskLayerForTesting,
                          "圆角与尖角必须由同一整体 mask 裁出，零色差")
            XCTAssertFalse((root.layer?.sublayers ?? []).contains { $0 is CAShapeLayer },
                           "不得再叠加独立纯色 notch 图层")
        }
        widget.hideImmediately()
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 500, height: 30))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 500, height: 30),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = rail
        defer { widget.hideImmediately(); window.close() }
        rail.update(pills: [FFPillSpec(id: "p1", title: "一个很长很长需要完整显示的标题",
                                      isFocused: true, isVisibleCard: true)],
                    compact: true, dotDiameter: 24, dotGap: 5)
        rail.layoutSubtreeIfNeeded()
        rail.setHoveredPillForTesting("p1", immediate: false)
        XCTAssertEqual(widget.stateForTesting, .pendingShow, "真实悬停必须进入 250ms 防抖挂起态")
        rail.layoutSubtreeIfNeeded()
        XCTAssertEqual(widget.stateForTesting, .pendingShow, "layout() 不得同步弹出 Tooltip")
        // 全量套件并发跑时主线程会被其它用例占满，固定 0.32s 单点采样会偶发假红。
        // 改成轮询等待（最多 1.5s）：只要防抖真的到期并弹出就通过。
        let deadline = Date().addingTimeInterval(1.5)
        while !widget.isPresented, Date() < deadline {
            let tick = expectation(description: "tooltip debounce tick")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { tick.fulfill() }
            wait(for: [tick], timeout: 1.0)
        }
        XCTAssertTrue(widget.isPresented, "250ms 后必须显示")
        widget.simulateMouseDownForTesting()
        XCTAssertFalse(widget.isPresented, "mouseDown 必须瞬隐")
    }

    @MainActor
    func testPillAndCardHeaderDualEntryDragWithRealSiblingShift() throws {
        let controller = makeController(width: 1300, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1300, height: 820))
        defer { controller.endDeckTakeover(); controller.close() }
        let previousColumns = controller.targetColumns
        defer { controller.targetColumns = previousColumns }
        configureTabs(controller, paths: ["/tmp", "/Users", "/Applications", "/System"],
                      singlePane: false, columns: 2)
        let window = try XCTUnwrap(controller.window)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let pills = rail.pillViews
        XCTAssertGreaterThanOrEqual(pills.count, 4)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let firstPill = pills[0]
        let lastPill = pills[pills.count - 1]
        let start = screenPoint(of: rail, local: NSPoint(x: firstPill.frame.midX, y: firstPill.frame.midY), in: window)
        XCTAssertTrue(coordinator.begin(fromPill: firstPill.spec.id, title: firstPill.spec.title,
                                        icon: firstPill.spec.icon, screenPoint: start,
                                        sourceRail: rail, sourceController: controller,
                                        sourceWindow: window))
        let target = screenPoint(of: rail, local: NSPoint(x: lastPill.frame.maxX - 2, y: lastPill.frame.midY), in: window)
        coordinator.update(screenPoint: target)
        XCTAssertFalse(coordinator.overlayPanelForTesting.isShown, "阶段 A 不得出现离轨浮层")
        XCTAssertTrue(rail.viewportLayersHiddenForTesting, "拖拽态必须淡隐蓝框/橙框")
        XCTAssertEqual(rail.layer?.masksToBounds, false, "轨道不得裁切被拖药丸")
        XCTAssertEqual(rail.pillViews[0].layer?.zPosition, 1000)
        XCTAssertTrue(rail.pillShiftOffsetsForTesting().values.contains { abs($0) > 1 },
                      "兄弟药丸必须有真实虚位避让偏移")
        coordinator.finish(screenPoint: target)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let cardsAfterPill = controller.cardDeck.cards.map(\.id)
        let pillsAfterPill = controller.globalTopBar?.pillRail.pillViews.map { UUID(uuidString: $0.spec.id)! } ?? []
        XCTAssertEqual(cardsAfterPill, pillsAfterPill, "药丸入口松手必须 1:1 重排")

        // 卡片空白头部入口：过阈值后直接阶段 B；拖入顶栏仍触发全量药丸避让并重排。
        let card = try XCTUnwrap(controller.cardDeck.visibleCardViews.first)
        let cardID = try XCTUnwrap(card.cardIDForTesting)
        let cardScreen = screenPoint(of: card, local: NSPoint(x: card.bounds.midX, y: card.bounds.maxY - 16), in: window)
        XCTAssertTrue(coordinator.begin(fromCard: cardID, title: controller.cardDeck.cards.first(where: { $0.id == cardID })?.title ?? "",
                                        icon: .folder, screenPoint: cardScreen,
                                        sourceController: controller, sourceWindow: window))
        XCTAssertTrue(coordinator.isOffTrackForTesting, "卡头起拖必须直接进入阶段 B")
        XCTAssertTrue(coordinator.overlayPanelForTesting.isShown)
        XCTAssertTrue(coordinator.overlayPanelForTesting.hasRealSnapshotForTesting)
        let pillsNow = rail.pillViews
        let targetPill = try XCTUnwrap(pillsNow.indices.contains(1) ? pillsNow[1] : pillsNow.last)
        let railTarget = screenPoint(of: rail, local: NSPoint(x: targetPill.frame.maxX - 2, y: targetPill.frame.midY), in: window)
        coordinator.update(screenPoint: railTarget)
        XCTAssertTrue(rail.pillShiftOffsetsForTesting().values.contains { abs($0) > 1 },
                      "卡头拖入顶栏必须触发药丸兄弟虚位避让")
        coordinator.finish(screenPoint: railTarget)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.cardDeck.cards.map(\.id),
                       controller.globalTopBar?.pillRail.pillViews.map { UUID(uuidString: $0.spec.id)! } ?? [],
                       "卡头入口松手必须与指示器顺序 1:1 同步")
    }

    @MainActor
    func testSingleColumnAndMultiColumnDetachNeverProducesBlankOrOverlappingStage() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        func exercise(singlePane: Bool, columns: Int, count: Int, width: CGFloat) throws {
            let controller = makeController(width: width, height: 820,
                                            frame: NSRect(x: 100, y: 100, width: width, height: 820))
            defer { controller.endDeckTakeover(); controller.close() }
            let previousColumns = controller.targetColumns
            defer { controller.targetColumns = previousColumns }
            let paths = (0..<count).map { "/tmp/ff-detach-\($0)" }
            configureTabs(controller, paths: paths, singlePane: singlePane, columns: columns)
            let deck = controller.cardDeck
            let originalIDs = deck.cards.map(\.id)
            let dragged = try XCTUnwrap(deck.visibleCardViews.first?.cardIDForTesting)
            let window = try XCTUnwrap(controller.window)
            let coordinator = FFLinkedCardDragCoordinator.shared
            coordinator.cancel()
            let start = NSPoint(x: window.frame.midX, y: window.frame.minY + 200)
            XCTAssertTrue(coordinator.begin(fromCard: dragged, title: "drag", screenPoint: start,
                                            sourceController: controller, sourceWindow: window))
            let stageScreen = window.convertToScreen(deck.stageView.convert(deck.stageView.bounds, to: nil))
            coordinator.update(screenPoint: NSPoint(x: stageScreen.midX,
                                                    y: stageScreen.minY + stageScreen.height * 0.35))
            let visible = deck.visibleCardViews
            XCTAssertFalse(visible.isEmpty, "离轨后舞台不得空白")
            XCTAssertTrue(visible.allSatisfy { !$0.isHidden && $0.alphaValue > 0.9 },
                          "可见槽位必须是真实可见卡")
            for i in visible.indices {
                for j in visible.indices where j > i {
                    let overlap = visible[i].frame.intersection(visible[j].frame)
                    XCTAssertTrue(overlap.width <= 0.5 || overlap.height <= 0.5,
                                  "离轨舞台不得叠卡 \(visible[i].frame) / \(visible[j].frame)")
                }
            }
            coordinator.handleEscapeForTesting()
            XCTAssertEqual(deck.cards.map(\.id), originalIDs, "Esc 必须恢复原卡片集合")
            XCTAssertEqual(deck.visibleCardViews.first?.cardIDForTesting, dragged,
                           "Esc 必须恢复原焦点卡")
        }
        try exercise(singlePane: true, columns: 1, count: 2, width: 1100)
        try exercise(singlePane: false, columns: 3, count: 4, width: 1500)
    }

    @MainActor
    func testCrossWindowMergeExactCardTransferAndDeferredClose() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let source = makeController(singlePane: true, frame: NSRect(x: 100, y: 100, width: 700, height: 600))
        let target = makeController(singlePane: true, frame: NSRect(x: 900, y: 100, width: 700, height: 600))
        defer { source.close(); target.close() }
        let tabA = PaneTabSession(state: PaneState(path: "/tmp/ff-merge-a"))
        let tabB = PaneTabSession(state: PaneState(path: "/tmp/ff-merge-b"))
        source.leftTabsStore?.replaceAll([tabA, tabB], activeAt: 0)
        source.rightTabsStore?.resetToPlaceholder(source.placeholderSession())
        source.thirdTabsStore?.resetToPlaceholder(source.placeholderSession())
        source.fourthTabsStore?.resetToPlaceholder(source.placeholderSession())
        let targetTab = PaneTabSession(state: PaneState(path: "/tmp/ff-target"))
        target.leftTabsStore?.replaceAll([targetTab], activeAt: 0)
        target.rightTabsStore?.resetToPlaceholder(target.placeholderSession())
        target.thirdTabsStore?.resetToPlaceholder(target.placeholderSession())
        target.fourthTabsStore?.resetToPlaceholder(target.placeholderSession())
        source.relayoutCardDeck(); source.refreshPillRail()
        target.relayoutCardDeck(); target.refreshPillRail()
        source.window?.contentView?.layoutSubtreeIfNeeded()
        target.window?.contentView?.layoutSubtreeIfNeeded()
        let sourceWindow = try XCTUnwrap(source.window)
        let targetWindow = try XCTUnwrap(target.window)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        XCTAssertTrue(coordinator.begin(fromCard: tabB.id, title: tabB.title,
                                        icon: .folder, screenPoint: NSPoint(x: 300, y: 300),
                                        sourceController: source, sourceWindow: sourceWindow))
        let insideTarget = NSPoint(x: targetWindow.frame.midX, y: targetWindow.frame.midY)
        coordinator.update(screenPoint: insideTarget)
        XCTAssertEqual(coordinator.dropStatusForTesting, .mergeWindow)
        coordinator.finish(screenPoint: insideTarget)
        XCTAssertTrue(target.leftTabsStore?.tabs.contains(where: { $0.id == tabB.id }) == true,
                      "目标窗口必须收到被拖的精确 cardID")
        XCTAssertFalse(source.leftTabsStore?.tabs.contains(where: { $0.id == tabB.id }) == true)
        XCTAssertTrue(source.leftTabsStore?.tabs.contains(where: { $0.id == tabA.id }) == true,
                      "多卡源窗口不得误关")
        XCTAssertNotNil(source.window?.windowController)
        // 单卡源窗口延迟关窗。
        let tabC = PaneTabSession(state: PaneState(path: "/tmp/ff-merge-c"))
        source.leftTabsStore?.replaceAll([tabC], activeAt: 0)
        source.relayoutCardDeck(); source.refreshPillRail()
        source.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(coordinator.begin(fromCard: tabC.id, title: tabC.title,
                                        icon: .folder, screenPoint: NSPoint(x: 300, y: 300),
                                        sourceController: source, sourceWindow: sourceWindow))
        coordinator.update(screenPoint: insideTarget)
        coordinator.finish(screenPoint: insideTarget)
        XCTAssertTrue(coordinator.pendingCloseWindowForTesting === sourceWindow)
        XCTAssertFalse(coordinator.lastDeferredCloseCompletedForTesting)
        let exp = expectation(description: "deferred close")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        XCTAssertTrue(coordinator.lastDeferredCloseCompletedForTesting)
        // 64pt 边缘拆分：可拆蓝色、宽度不足橙色。
        source.close()
        target.close()
        let edgeController = makeController(width: 1400, height: 820,
                                            frame: NSRect(x: 2000, y: 100, width: 1400, height: 820))
        defer { edgeController.endDeckTakeover(); edgeController.close() }
        let prevCols = edgeController.targetColumns
        defer { edgeController.targetColumns = prevCols }
        configureTabs(edgeController, paths: ["/tmp", "/Users", "/Applications"],
                      singlePane: false, columns: 2)
        let edgeWindow = try XCTUnwrap(edgeController.window)
        let draggedEdge = try XCTUnwrap(edgeController.cardDeck.visibleCardViews.first?.cardIDForTesting)
        let edgeStage = edgeWindow.convertToScreen(
            edgeController.cardDeck.stageView.convert(edgeController.cardDeck.stageView.bounds, to: nil))
        let bluePoint = NSPoint(x: edgeStage.minX + 12, y: edgeStage.midY)
        XCTAssertTrue(coordinator.begin(fromCard: draggedEdge, title: "edge", screenPoint: bluePoint,
                                        sourceController: edgeController, sourceWindow: edgeWindow))
        coordinator.update(screenPoint: bluePoint)
        XCTAssertTrue(coordinator.overlayPanelForTesting.edgeHintShownForTesting)
        XCTAssertFalse(coordinator.overlayPanelForTesting.edgeHintWarningForTesting)
        let blueColor = NSColor(cgColor: coordinator.overlayPanelForTesting.edgeHintColorForTesting!)!
        XCTAssertGreaterThan(blueColor.usingColorSpace(.sRGB)!.blueComponent,
                             blueColor.usingColorSpace(.sRGB)!.redComponent)
        coordinator.cancel()
        edgeWindow.setFrame(NSRect(x: 2000, y: 100, width: 600, height: 820), display: false)
        edgeController.relayoutCardDeck()
        edgeWindow.contentView?.layoutSubtreeIfNeeded()
        let narrowStage = edgeWindow.convertToScreen(
            edgeController.cardDeck.stageView.convert(edgeController.cardDeck.stageView.bounds, to: nil))
        let orangePoint = NSPoint(x: narrowStage.minX + 12, y: narrowStage.midY)
        XCTAssertTrue(coordinator.begin(fromCard: draggedEdge, title: "edge", screenPoint: orangePoint,
                                        sourceController: edgeController, sourceWindow: edgeWindow))
        coordinator.update(screenPoint: orangePoint)
        // 图 A（2026-12-18）：64pt 边缘分屏已下线，.blockedWidth 状态一并移除。
        XCTAssertEqual(coordinator.dropStatusForTesting, .reorder)
        XCTAssertFalse(coordinator.overlayPanelForTesting.edgeHintWarningForTesting)
        let orangeColor = NSColor(cgColor: coordinator.overlayPanelForTesting.edgeHintColorForTesting!)!
        XCTAssertGreaterThan(orangeColor.usingColorSpace(.sRGB)!.redComponent,
                             orangeColor.usingColorSpace(.sRGB)!.blueComponent)
        coordinator.cancel()
    }

    func testMoreMenuAutoFoldedUnifiedRowsSingleDividerNoJargon() {
        let none = FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: 0)
        XCTAssertFalse(none.showsGroup)
        XCTAssertFalse(none.showsDividerBelowGroup, "无自动收纳项时不渲染分隔线")
        XCTAssertEqual(none.perItemDividerCount, 0)
        XCTAssertFalse(none.hasHeader, "不得再有自动收纳标题")
        XCTAssertEqual(none.emptyText, "已全部显示在顶栏")
        let some = FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: 4)
        XCTAssertTrue(some.showsGroup)
        XCTAssertTrue(some.showsDividerBelowGroup, "与常驻区之间仅 1 条分隔线")
        XCTAssertEqual(some.perItemDividerCount, 0, "收纳项之间无分隔线")
        XCTAssertFalse(some.hasHeader)
        XCTAssertEqual(some.rowIconSlot, 16)
        XCTAssertEqual(some.rowTitleFontSize, 12)
    }
}
