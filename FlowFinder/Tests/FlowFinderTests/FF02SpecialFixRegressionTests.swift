import AppKit
import Defaults
import XCTest
@testable import FlowFinder

final class FF02SpecialFixRegressionTests: XCTestCase {
    @MainActor
    func testOffsetRailHitAndLongTitle() throws {
        let window = NSWindow(contentRect: NSRect(x: 30,y: 50,width: 500,height: 450), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tip = FFTooltipWidget.shared
        defer { tip.hideImmediately(); window.close() }
        let rail = FFPillRailView(frame: NSRect(x: 110,y: 350,width: 250,height: 36))
        window.contentView?.addSubview(rail)
        let title = String(repeating: "项目完整标题", count: 18)
        let specs = [FFPillSpec(id: "a",title: "A"), FFPillSpec(id: "b",title: title)]
        rail.update(pills: specs, compact: false)
        rail.layoutSubtreeIfNeeded()
        let frames = rail.pillFramesForTesting
        let center = NSPoint(x: frames[1].midX, y: frames[1].midY)
        XCTAssertTrue(rail.containsPointer(center, inPill: "b"))
        XCTAssertFalse(rail.containsPointer(center, inPill: "a"))
        XCTAssertGreaterThan(frames[1].width, frames[0].width)
        rail.setHoveredPillForTesting("b", immediate: true)
        XCTAssertEqual(tip.tipText, title)
        XCTAssertLessThanOrEqual(tip.frame.width, window.frame.width)
        XCTAssertGreaterThan(tip.titleFieldFrameForTesting.height, tip.titleTextSize.height)
        XCTAssertEqual(rail.pillFramesForTesting, frames)
    }

    @MainActor
    func testHeaderReordersNonAdjacentColumnsWithoutMovingBackgroundTabs() throws {
        let c = makeController(width: 2000)
        let old = c.targetColumns
        let drag = FFLinkedCardDragCoordinator.shared
        defer { drag.cancel(); c.targetColumns = old; c.endDeckTakeover(); c.close() }
        let tabs = ["/tmp","/Users","/Library","/System","/Applications"].map { PaneTabSession(state: PaneState(path: $0)) }
        let ids = tabs.map(\.id)
        configure(c, tabs: tabs, columns: 3)
        let w = try XCTUnwrap(c.window)
        for i in [2,4,1,2,4] { c.selectPillForTesting(ids[i].uuidString) }
        let deck = c.cardDeck
        XCTAssertEqual(deck.visibleTrackIndices, [0,2,4])
        let first = try XCTUnwrap(deck.visibleCardViews.first)
        let last = try XCTUnwrap(deck.visibleCardViews.last)
        let start = screenPoint(of: last, local: NSPoint(x: last.bounds.midX,y: last.bounds.maxY - 18), in: w)
        let end = screenPoint(of: first, local: NSPoint(x: 60,y: first.bounds.midY), in: w)
        XCTAssertTrue(drag.begin(fromCard: ids[4], title: "E", screenPoint: start, sourceController: c, sourceWindow: w))
        drag.update(screenPoint: end)
        XCTAssertEqual(drag.cardGhostIndexForTesting, 0)
        drag.finish(screenPoint: end)
        c.relayoutCardDeck()
        XCTAssertEqual(deck.cards.map(\.id), [ids[4],ids[1],ids[0],ids[3],ids[2]])
        XCTAssertEqual(deck.visibleCardViews.compactMap(\.cardIDForTesting), [ids[4],ids[0],ids[2]])
        XCTAssertEqual(c.globalTopBar.pillRail.pills.map(\.id), deck.cards.map { $0.id.uuidString })
    }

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

    @MainActor
    func testHoverTooltipShowsForStandardTightAndDotPillsAndSwitchesImmediately() throws {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 640, height: 32))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 180, width: 640, height: 32),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = rail
        defer { FFTooltipWidget.shared.hideImmediately(); window.close() }
        let specs = [
            FFPillSpec(id: "std", title: "标准未截断药丸标题", isFocused: true,
                       icon: .folder, acceptsFileDrop: true, subtitle: "/Users/Shared/标准")
            , FFPillSpec(id: "tight", title: "紧胶囊标题更长一些更更长",
                         icon: .folder, acceptsFileDrop: true, subtitle: "/Users/Shared/紧胶囊")
            , FFPillSpec(id: "dot", title: "圆点态完整标题",
                         icon: .folder, acceptsFileDrop: true, subtitle: "/Users/Shared/圆点")
        ]
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: false, frameWidth: 200, naturalWidth: 100),
                      "标准未截断药丸也必须弹浮窗")
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: false, frameWidth: 100, naturalWidth: 100))
        XCTAssertTrue(FFPillHoverTipRules.shouldShow(isCompact: true, frameWidth: 24, naturalWidth: 24))
        rail.update(pills: specs, compact: false, showsAddButton: false)
        rail.layoutSubtreeIfNeeded()
        for spec in specs {
            let payload = try XCTUnwrap(rail.tooltipPayloadForTesting(for: spec.id), "\(spec.id) 必须返回载荷")
            XCTAssertEqual(payload.title, spec.title, "标题必须完整")
            XCTAssertEqual(payload.subtitle, spec.subtitle, "副标题/路径必须完整")
        }
        rail.update(pills: specs, compact: false, showsAddButton: false, tightCapsule: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertNotNil(rail.tooltipPayloadForTesting(for: "tight"), "紧胶囊态载荷不得为空")
        rail.update(pills: specs, compact: true, dotDiameter: 24, dotGap: 5, showsAddButton: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertNotNil(rail.tooltipPayloadForTesting(for: "dot"), "圆点态载荷不得为空")
        let widget = FFTooltipWidget.shared
        rail.setHoveredPillForTesting("std", immediate: true)
        XCTAssertEqual(widget.stateForTesting, .visible)
        XCTAssertEqual(widget.tipText, "标准未截断药丸标题")
        XCTAssertEqual(widget.subtitleForTesting, "/Users/Shared/标准")
        let firstWidth = widget.frame.width
        rail.setHoveredPillForTesting("tight", immediate: false)
        XCTAssertEqual(widget.stateForTesting, .visible, "可见态切到相邻药丸必须保持可见，不得先隐藏")
        XCTAssertEqual(widget.tipText, "紧胶囊标题更长一些更更长", "零延迟平滑切换文案")
        XCTAssertEqual(widget.subtitleForTesting, "/Users/Shared/紧胶囊")
        XCTAssertGreaterThan(widget.frame.width, firstWidth, "位置与尺寸必须原地切换")
        XCTAssertGreaterThan(widget.titleFieldFrameForTesting.width, widget.titleTextSize.width,
                             "完整标题零截断")
    }

    @MainActor
    func testSiblingReorderAnimatesOnlyXAndPreservesBaselineY() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 720, height: 32))
        let specs = (0..<5).map {
            FFPillSpec(id: "p\($0)", title: "文件夹 \($0)", isFocused: $0 == 0)
        }
        rail.update(pills: specs, compact: false, showsAddButton: false)
        rail.layoutSubtreeIfNeeded()
        let baseline = rail.pillViews.map { $0.frame.minY }
        let baselineValue = baseline.min() ?? 0
        for target in [1, 2, 3, 4] {
            rail.setLinkedDragStage(pillID: "p0", offsetX: 120, targetIndex: target)
            rail.layoutSubtreeIfNeeded()
            XCTAssertEqual(rail.lastSiblingShiftAnimationKeyPathForTesting, "position.x",
                           "兄弟让位只允许动画 position.x，禁止 position 带动 Y")
            let ys = rail.pillViews.map { $0.frame.minY }
            for y in ys {
                XCTAssertEqual(y, baselineValue, accuracy: 0.5,
                               "拖拽让位期间所有药丸 minY 必须恒守同一基线")
            }
            XCTAssertTrue(rail.pillShiftOffsetsForTesting().values.contains { abs($0) > 1 },
                          "夹具前提：兄弟药丸确实发生横向让位")
        }
        rail.setLinkedDragStage(pillID: nil, offsetX: 0, targetIndex: nil)
        rail.layoutSubtreeIfNeeded()
        for view in rail.pillViews {
            XCTAssertEqual(view.frame.minY, baselineValue, accuracy: 0.5,
                           "松手归位后仍保持同一水平基线")
        }
    }

    @MainActor
    func testBackgroundPillDragActivatesCardBeforeCaptureWithNonEmptySnapshot() throws {
        let dirs = try (0..<5).map { try makeTempDir("bg\($0)") }
        let controller = makeController(width: 1300, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1300, height: 820))
        defer { controller.endDeckTakeover(); controller.close() }
        let prevColumns = controller.targetColumns
        defer { controller.targetColumns = prevColumns }
        let tabs = dirs.map { PaneTabSession(state: PaneState(path: $0)) }
        configure(controller, tabs: tabs, columns: 2)
        let window = try XCTUnwrap(controller.window)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let background = try XCTUnwrap(rail.pillViews.first { !$0.spec.isFocused && !$0.spec.isVisibleCard },
                                       "夹具必须存在未聚焦且未上屏的后台药丸")
        let draggedID = try XCTUnwrap(UUID(uuidString: background.spec.id))
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        defer { coordinator.cancel() }
        let railPoint = screenPoint(of: rail, local: NSPoint(x: background.frame.midX, y: background.frame.midY), in: window)
        XCTAssertTrue(coordinator.begin(fromPill: background.spec.id, title: background.spec.title,
                                        icon: background.spec.icon, screenPoint: railPoint,
                                        sourceRail: rail, sourceController: controller, sourceWindow: window))
        XCTAssertEqual(controller.activeCardIDForTesting, draggedID,
                       "后台药丸起拖必须同步激活对应标签")
        let uniqueTabPaths = Set(controller.leftTabsStore?.tabs.map { $0.state.path } ?? [])
        XCTAssertEqual(uniqueTabPaths.count, dirs.count,
                       "后台激活不得把新 active 目录误写回旧绑定标签（避免重复卡）")
        let focusedPill = rail.pillViews.first(where: { $0.spec.isFocused })
        XCTAssertEqual(focusedPill?.spec.id, background.spec.id, "顶栏高亮必须同步到被拖后台卡")
        let stagePoint = screenPoint(of: controller.cardDeck.stageView,
                                     local: NSPoint(x: 300, y: 200), in: window)
        coordinator.update(screenPoint: stagePoint)
        XCTAssertTrue(coordinator.isOffTrackForTesting, "必须已推进到离轨阶段 B")
        let snapshot = try XCTUnwrap(coordinator.snapshotImageForTesting,
                                     "后台药丸离轨前必须抓到真实快照，不得返回 nil")
        XCTAssertGreaterThan(snapshot.size.width, 0)
        XCTAssertGreaterThan(snapshot.size.height, 0)
        let pixelSize = coordinator.snapshotPixelSizeForTesting
        XCTAssertGreaterThan(pixelSize.width, 0, "快照有效像素宽必须 > 0")
        XCTAssertGreaterThan(pixelSize.height, 0, "快照有效像素高必须 > 0")
        XCTAssertTrue(coordinator.overlayPanelForTesting.hasRealSnapshotForTesting,
                      "离轨浮层必须使用真实卡片截图")
    }

    @MainActor
    func testDetachPreviewKeepsPillStageTabAndBodyContainerSynchronized() throws {
        let dirA = try makeTempDir("sync-a")
        let dirB = try makeTempDir("sync-b")
        let controller = makeController(width: 1300, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1300, height: 820))
        defer { controller.endDeckTakeover(); controller.close() }
        let prevColumns = controller.targetColumns
        defer { controller.targetColumns = prevColumns }
        var newCard = PaneTabSession(state: PaneState(path: ""))
        newCard.content = .newCard
        let tabs = [PaneTabSession(state: PaneState(path: dirA)),
                    PaneTabSession(state: PaneState(path: dirB)), newCard]
        configure(controller, tabs: tabs, columns: 2)
        let window = try XCTUnwrap(controller.window)
        let originalID = try XCTUnwrap(controller.activeCardIDForTesting)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        defer { coordinator.cancel() }
        let start = screenPoint(of: controller.cardDeck.stageView,
                                local: NSPoint(x: 320, y: controller.cardDeck.stageView.bounds.height - 60),
                                in: window)
        XCTAssertTrue(coordinator.begin(fromCard: originalID, title: "拖动原卡", screenPoint: start,
                                        sourceController: controller, sourceWindow: window))
        // 多栏窗口内保留排序目标，真正离窗才预览后备卡。
        let offTrack = NSPoint(x: window.frame.maxX + 2000, y: window.frame.midY)
        coordinator.update(screenPoint: offTrack)
        let fallbackID = try XCTUnwrap(controller.linkedDetachPreviewFallbackCardIDForTesting)
        XCTAssertNotEqual(fallbackID, originalID)
        let focusedPillID = rail.pillViews.first(where: { $0.spec.isFocused }).flatMap { UUID(uuidString: $0.spec.id) }
        XCTAssertEqual(focusedPillID, fallbackID, "顶栏高亮药丸必须与底层卡同步")
        XCTAssertEqual(controller.activeCardIDForTesting, fallbackID, "活动标签必须切到替代卡")
        let visibleIDs = controller.cardDeck.visibleCardViews.filter { !$0.isHidden }.compactMap(\.cardIDForTesting)
        XCTAssertTrue(visibleIDs.contains(fallbackID), "舞台可见卡必须是替代真卡")
        let bound = (0..<4).compactMap { controller.boundTabID(slot: $0) }
        XCTAssertTrue(bound.contains(fallbackID), "正文容器必须绑定替代卡，防止标题/正文错位")
        XCTAssertFalse(controller.cardDeck.cards.contains(where: { $0.id == originalID }))
        XCTAssertTrue(rail.pillViews.allSatisfy { UUID(uuidString: $0.spec.id) != originalID },
                      "预览期被拖药丸必须临时隐藏")
        coordinator.handleEscapeForTesting()
        XCTAssertNil(controller.linkedDetachPreviewFallbackCardIDForTesting)
        let restoredPillID = rail.pillViews.first(where: { $0.spec.isFocused }).flatMap { UUID(uuidString: $0.spec.id) }
        XCTAssertEqual(restoredPillID, originalID, "取消后顶栏高亮必须恢复原卡")
        XCTAssertEqual(controller.activeCardIDForTesting, originalID, "取消后活动标签必须恢复原卡")
        XCTAssertTrue(controller.cardDeck.cards.contains(where: { $0.id == originalID }))
        let restoredBound = (0..<4).compactMap { controller.boundTabID(slot: $0) }
        XCTAssertTrue(restoredBound.contains(originalID), "取消后正文容器必须恢复原卡")
    }

    @MainActor
    func testOnlyFocusedPillShowsAccentBorderAndDragClearsOtherHoverStates() throws {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 640, height: 32))
        let specs = (0..<3).map {
            FFPillSpec(id: "p\($0)", title: "标题 \($0)", isFocused: $0 == 0)
        }
        rail.update(pills: specs, compact: false, showsAddButton: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertEqual(rail.pillViews.filter { $0.showsFocusedAccentBorderForTesting }.count, 1, "静息态只能有 1 枚聚焦蓝框")
        let nonFocused = rail.pillViews[1]
        nonFocused.setHoveredForTesting(true)
        rail.setExternalHoveredPill("p1")
        XCTAssertFalse(nonFocused.showsFocusedAccentBorderForTesting,
                       "非聚焦药丸悬停不得画与焦点相同的蓝框")
        XCTAssertTrue(nonFocused.isHoveredForTesting)
        XCTAssertTrue(nonFocused.isExternallyHoveredForTesting)
        XCTAssertEqual(rail.pillViews.filter { $0.showsFocusedAccentBorderForTesting }.count, 1,
                       "悬停非聚焦药丸后全轨仍只能有 1 枚聚焦蓝框")
        let focused = rail.pillViews[0]
        focused.onDragBegan?("p0")
        XCTAssertTrue(rail.pillViews.allSatisfy { !$0.isHoveredForTesting && !$0.isExternallyHoveredForTesting },
                      "拖拽开始必须清空所有非目标药丸悬停/外部悬停态")
        XCTAssertEqual(rail.pillViews.filter { $0.showsFocusedAccentBorderForTesting }.count, 1,
                       "拖拽开始后全轨仍只能有 1 枚聚焦蓝框")
    }


    @MainActor
    private func syntheticMouseEvent(_ type: NSEvent.EventType, at point: NSPoint,
                                     window: NSWindow, number: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point,
                                          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil,
                                          eventNumber: number, clickCount: 1,
                                          pressure: type == .leftMouseUp ? 0 : 1))
    }

    @MainActor
    func testPillDragOutSurvivesViewUpdateAndAlwaysCompletesOnMouseUp() throws {
        let dirs = try (0..<4).map { try makeTempDir("p0-pill-\($0)") }
        let controller = makeController(width: 1300, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1300, height: 820))
        defer { FFLinkedCardDragCoordinator.shared.cancel(); controller.endDeckTakeover(); controller.close() }
        let prevColumns = controller.targetColumns
        defer { controller.targetColumns = prevColumns }
        configure(controller, tabs: dirs.map { PaneTabSession(state: PaneState(path: $0)) }, columns: 2)
        let window = try XCTUnwrap(controller.window)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let pill = try XCTUnwrap(rail.pillViews.first)
        let sourcePill = pill
        let startScreen = screenPoint(of: rail,
                                      local: NSPoint(x: pill.frame.midX, y: pill.frame.midY), in: window)
        XCTAssertTrue(rail.beginCoordinatedDragForTesting(pillID: pill.spec.id, screenPoint: startScreen),
                      "真实药丸入口必须启动协调器")
        let offTrack = NSPoint(x: startScreen.x + 180, y: startScreen.y - 220)
        coordinator.update(screenPoint: offTrack)
        XCTAssertTrue(coordinator.isDraggingForTesting)
        XCTAssertTrue(coordinator.isOffTrackForTesting, "拖出 >36pt 必须进入离轨预览")
        XCTAssertNotNil(sourcePill.superview, "药丸列表变化时必须保留拖拽源 FFPillItemView 实例")
        XCTAssertTrue(sourcePill.isHidden || sourcePill.alphaValue < 0.01,
                      "离轨预览过滤源药丸时只能隐藏，不得销毁")
        let upPoint = window.convertPoint(fromScreen: offTrack)
        NSApp.sendEvent(try syntheticMouseEvent(.leftMouseUp, at: upPoint, window: window, number: 90))
        XCTAssertFalse(coordinator.isDraggingForTesting, "leftMouseUp 必须经监视器结束拖拽")
        XCTAssertFalse(coordinator.overlayPanelForTesting.isShown, "松手后浮层必须彻底关闭")
        XCTAssertNil(rail.draggedPillID, "松手后源药丸拖拽态必须归零")
        XCTAssertNil(rail.linkedDragPillID, "松手后联动拖拽标记必须归零")
    }

    @MainActor
    func testWindowDragDoesNotInvokeModalPerformDragInsideLocalMonitor() throws {
        let controller = makeController(width: 1100, height: 760,
                                        frame: NSRect(x: 100, y: 100, width: 1100, height: 760))
        defer { controller.endDeckTakeover(); controller.close() }
        let window = try XCTUnwrap(controller.window)
        MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)
        FFPaneDragController.shared.register(owner: controller, window: window)
        window.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = window.contentView?.bounds.height ?? window.frame.height
        var titlePoint: NSPoint?
        for y in stride(from: contentHeight - 14, through: contentHeight - 38, by: -2) {
            let candidate = NSPoint(x: contentHeight * 0.45, y: y)
            let state = FFInteractionState(sidebarVisible: controller.isSidebarVisible,
                                           singlePane: controller.isSinglePaneMode,
                                           onResizeHandle: controller.isPointOnResizeHandle(windowPoint: candidate))
            if let hit = window.contentView?.hitTest(candidate),
               !state.onResizeHandle,
               FFAreaResolver.intent(for: hit, state: state) == .dragWindow {
                titlePoint = candidate
                break
            }
        }
        let start = try XCTUnwrap(titlePoint, "夹具必须命中顶栏空白 .title → .dragWindow")
        // macOS 27 下 NSSplitViewController 首次 setFrameOrigin 会触发一次 constrainFrameRect 贴边修正，
        // 先落稳一次基线原点，避免把系统首次约束偏移计入纯拖动位移。
        window.setFrameOrigin(window.frame.origin)
        let origin = window.frame.origin
        XCTAssertFalse(controller.isPointOnResizeHandle(windowPoint: start),
                       "夹具必须避开调宽把手")
        let down = try syntheticMouseEvent(.leftMouseDown, at: start, window: window, number: 30)
        XCTAssertTrue(down.window === window)
        NSApp.sendEvent(down)
        XCTAssertTrue(FFPaneDragController.shared.isWindowDraggingForTesting,
                      "title 空白必须进入非模态自管 windowDrag，而非 performDrag")
        let deltaX: CGFloat = 96, deltaY: CGFloat = 64
        let dragPoint = NSPoint(x: start.x + deltaX, y: start.y + deltaY)
        NSApp.sendEvent(try syntheticMouseEvent(.leftMouseDragged, at: dragPoint, window: window, number: 31))
        for _ in 0..<10 {
            let frameExp = expectation(description: "window drag frames pump")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { frameExp.fulfill() }
            wait(for: [frameExp], timeout: 1.0)
            if window.frame.origin != origin { break }
        }
        let moved = window.frame.origin
        XCTAssertEqual(moved.x - origin.x, deltaX, accuracy: 3.0, "窗口必须按偏移移动")
        XCTAssertEqual(moved.y - origin.y, deltaY, accuracy: 3.0)
        NSApp.sendEvent(try syntheticMouseEvent(.leftMouseUp, at: dragPoint, window: window, number: 32))
        XCTAssertTrue(FFPaneDragController.shared.modeIsNoneForTesting, "松手后 mode 必须归零")
        XCTAssertFalse(FFPaneDragController.shared.isWindowDraggingForTesting)
    }

    @MainActor
    func testWindowResizeEdgeAndCornerAreNotHijackedAfterWindowDrag() throws {
        let bounds = NSRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 12, y: 12), in: bounds),
                      "左下圆角 16pt 内必须识别为系统缩放热区")
        XCTAssertTrue(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 788, y: 588), in: bounds),
                      "右上圆角 16pt 内必须识别为系统缩放热区")
        XCTAssertFalse(FFWindowChrome.isNearResizeEdge(point: NSPoint(x: 7, y: 300), in: bounds),
                       "非角区仍维持 6pt 边宽契约")

        let controller = makeController(width: 1100, height: 760,
                                        frame: NSRect(x: 100, y: 100, width: 1100, height: 760))
        defer { controller.endDeckTakeover(); controller.close() }
        let window = try XCTUnwrap(controller.window)
        MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)
        FFPaneDragController.shared.register(owner: controller, window: window)
        window.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = window.contentView?.bounds.height ?? window.frame.height

        // 1. 先触发一次窗口拖动，并且模拟漏收 leftMouseUp 的最坏场景（mode 仍停在 .windowDrag）
        var titlePoint: NSPoint?
        for y in stride(from: contentHeight - 14, through: contentHeight - 38, by: -2) {
            let candidate = NSPoint(x: contentHeight * 0.45, y: y)
            let state = FFInteractionState(sidebarVisible: controller.isSidebarVisible,
                                           singlePane: controller.isSinglePaneMode,
                                           onResizeHandle: controller.isPointOnResizeHandle(windowPoint: candidate))
            if let hit = window.contentView?.hitTest(candidate),
               !state.onResizeHandle,
               FFAreaResolver.intent(for: hit, state: state) == .dragWindow {
                titlePoint = candidate
                break
            }
        }
        let dragStart = try XCTUnwrap(titlePoint, "夹具必须命中顶栏空白")
        NSApp.sendEvent(try syntheticMouseEvent(.leftMouseDown, at: dragStart, window: window, number: 40))
        NSApp.sendEvent(try syntheticMouseEvent(.leftMouseDragged,
                                                at: NSPoint(x: dragStart.x + 40, y: dragStart.y - 20),
                                                window: window, number: 41))
        XCTAssertTrue(FFPaneDragController.shared.isWindowDraggingForTesting,
                      "前置条件：拖窗已激活")

        // 2. 不补发 mouseUp，直接转向右窗缘发起下一次缩放按下 + 拖动：
        //    通过 handleEventForTesting 直接验证 FFPaneDragController 复位残留拖窗态并放行事件，
        //    避免向 NSApp.sendEvent 派发窗缘 leftMouseDown 触发 AppKit 模态 _resizeWithEvent: 死等硬件 mouseUp。
        let originBeforeResize = window.frame.origin
        let resizeEdgePoint = NSPoint(x: window.frame.width - 3, y: 300)
        let rightDownPassed = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseDown, at: resizeEdgePoint, window: window, number: 42)
        )
        XCTAssertNotNil(rightDownPassed, "右窗缘缩放热区必须原样放行给 AppKit")
        XCTAssertTrue(FFPaneDragController.shared.modeIsNoneForTesting,
                      "窗缘按下时必须先清理残留拖窗态且不得重新进入 .windowDrag")
        XCTAssertFalse(FFPaneDragController.shared.isWindowDraggingForTesting)
        let rightDragPassed = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseDragged,
                                    at: NSPoint(x: resizeEdgePoint.x + 60, y: resizeEdgePoint.y),
                                    window: window, number: 43)
        )
        XCTAssertNotNil(rightDragPassed, "右窗缘缩放拖动必须原样放行，不得被拖窗吞掉")
        let pump = expectation(description: "resize edge drag pump")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { pump.fulfill() }
        wait(for: [pump], timeout: 1.0)
        XCTAssertEqual(window.frame.origin.x, originBeforeResize.x, accuracy: 0.5,
                       "右窗缘缩放拖动绝不能触发窗口位移")
        XCTAssertEqual(window.frame.origin.y, originBeforeResize.y, accuracy: 0.5)
        _ = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseUp, at: resizeEdgePoint, window: window, number: 44)
        )

        // 3. 左窗缘（紧贴 SidebarView）与四角 16pt 热区同样在 hitTest 前放行，不得进入 .press / .windowDrag
        let leftEdgePoint = NSPoint(x: 3, y: 300)
        let leftDownPassed = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseDown, at: leftEdgePoint, window: window, number: 45)
        )
        XCTAssertNotNil(leftDownPassed, "左窗缘 6pt 缩放热区必须原样放行")
        XCTAssertTrue(FFPaneDragController.shared.modeIsNoneForTesting,
                      "左窗缘 6pt 缩放热区不得被 SidebarView 命中进入 .press")
        _ = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseUp, at: leftEdgePoint, window: window, number: 46)
        )

        let cornerPoint = NSPoint(x: 12, y: 12)
        let cornerDownPassed = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseDown, at: cornerPoint, window: window, number: 47)
        )
        XCTAssertNotNil(cornerDownPassed, "窗口圆角 16pt 缩放热区必须原样放行")
        XCTAssertTrue(FFPaneDragController.shared.modeIsNoneForTesting,
                      "窗口圆角 16pt 缩放热区不得进入 .press 或 .windowDrag")
        _ = FFPaneDragController.shared.handleEventForTesting(
            try syntheticMouseEvent(.leftMouseUp, at: cornerPoint, window: window, number: 48)
        )
    }

    @MainActor
    func testRapidNewCardCreationViaProductionCoalescerDoesNotDeadlock() throws {
        let dir = try makeTempDir("rapid-new")
        let controller = makeController(width: 1300, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1300, height: 820))
        defer { controller.forcesAsyncStageCommitForTesting = false; controller.endDeckTakeover(); controller.close() }
        let prevColumns = controller.targetColumns
        defer { controller.targetColumns = prevColumns }
        configure(controller, tabs: [PaneTabSession(state: PaneState(path: dir))], columns: 2)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.forcesAsyncStageCommitForTesting = true
        let beforeNewCards = (controller.leftTabsStore?.tabs ?? []).filter {
            if case .newCard = $0.content { return true }; return false
        }.count
        for _ in 0..<5 { XCTAssertTrue(controller.openOrFocusNewCard()) }
        for _ in 0..<8 {
            let tick = expectation(description: "new card batch tick")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { tick.fulfill() }
            wait(for: [tick], timeout: 1.0)
            if controller.pendingNewCardFocusIDs.isEmpty { break }
        }
        let newCards = (controller.leftTabsStore?.tabs ?? []).filter {
            if case .newCard = $0.content { return true }; return false
        }
        XCTAssertEqual(newCards.count - beforeNewCards, 5, "5 次新建必须全部存活")
        XCTAssertTrue(controller.pendingNewCardFocusIDs.isEmpty, "异步合批必须完成")
        let lastID = try XCTUnwrap(newCards.last?.id)
        XCTAssertEqual(controller.activeCardIDForTesting, lastID, "合批提交后必须聚焦最后新建卡")
        XCTAssertTrue(controller.cardDeck.cards.contains(where: { $0.id == lastID }), "新卡必须进入舞台卡阵")
        let focusedPillID = controller.globalTopBar?.pillRail.pillViews
            .first(where: { $0.spec.isFocused }).flatMap { UUID(uuidString: $0.spec.id) }
        XCTAssertEqual(focusedPillID, lastID, "顶栏高亮必须与新卡同步")
        XCTAssertGreaterThan(controller.globalTopBar?.leftClusterHostForTesting?.fittingWidth ?? 0, 0,
                             "顶栏左簇收缩后仍有有效拟合宽，布局不得重入卡死")
        controller.focusCardForTesting(newCards.first!.id)
        XCTAssertEqual(controller.activeCardIDForTesting, newCards.first?.id,
                       "批量新建后切卡仍必须响应")
        XCTAssertTrue(controller.openOrFocusNewCard(), "批量提交后 UI 仍可继续新建")
        for _ in 0..<15 {
            let lastTick = expectation(description: "last new card batch")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { lastTick.fulfill() }
            wait(for: [lastTick], timeout: 1.0)
            if controller.pendingNewCardFocusIDs.isEmpty { break }
        }
        XCTAssertTrue(controller.pendingNewCardFocusIDs.isEmpty)
    }

    @MainActor
    func testHoverTooltipSwitchesReliablyAcrossAdjacentPillsWithoutFlaking() throws {
        let dirs = try (0..<8).map { try makeTempDir("hover-\($0)") }
        let controller = makeController(width: 1200, height: 800,
                                        frame: NSRect(x: 100, y: 100, width: 1200, height: 800))
        defer { FFTooltipWidget.shared.hideImmediately(); controller.endDeckTakeover(); controller.close() }
        let prevColumns = controller.targetColumns
        defer { controller.targetColumns = prevColumns }
        configure(controller, tabs: dirs.map { PaneTabSession(state: PaneState(path: $0)) }, columns: 2)
        let window = try XCTUnwrap(controller.window)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        var sawTightCapsule = false
        for width in stride(from: CGFloat(1200), through: CGFloat(620), by: -20) {
            var frame = window.frame
            frame.size.width = width
            window.setFrame(frame, display: false)
            controller.relayoutCardDeck(); controller.refreshPillRail()
            window.contentView?.layoutSubtreeIfNeeded()
            let style = controller.globalTopBar?.railCapsuleStyleForTesting
            if style == .tightCapsule {
                sawTightCapsule = true
                XCTAssertTrue(rail.isTightCapsule, "PaneTabs 必须把 tightCapsule 透传给药丸轨")
                XCTAssertTrue(rail.pillViews.allSatisfy { $0.tightCapsule },
                              "紧胶囊态必须透传到每个药丸条目")
                XCTAssertNotNil(rail.tooltipPayloadForTesting(for: rail.pills[1].id),
                                "紧胶囊态必须生成浮窗载荷")
                break
            }
        }
        XCTAssertTrue(sawTightCapsule, "夹具必须在扫宽中找到 tightCapsule 状态")
        var frame = window.frame; frame.size.width = 1200; window.setFrame(frame, display: false)
        controller.relayoutCardDeck(); controller.refreshPillRail()
        window.contentView?.layoutSubtreeIfNeeded()
        let pills = rail.pillViews
        XCTAssertGreaterThanOrEqual(pills.count, 2)
        let a = pills[0], b = pills[1]
        XCTAssertNotNil(rail.tooltipPayloadForTesting(for: a.spec.id), "标准态载荷不得为空")
        rail.update(pills: rail.pills, compact: true, dotDiameter: 24, dotGap: 5, showsAddButton: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertNotNil(rail.tooltipPayloadForTesting(for: a.spec.id), "圆点态载荷不得为空")
        rail.update(pills: rail.pills, compact: false, showsAddButton: true, tightCapsule: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertTrue(rail.isTightCapsule, "紧胶囊标志必须生效")
        XCTAssertNotNil(rail.tooltipPayloadForTesting(for: a.spec.id))
        let widget = FFTooltipWidget.shared
        rail.setHoveredPillForTesting(a.spec.id, immediate: true)
        XCTAssertEqual(widget.stateForTesting, .visible)
        XCTAssertEqual(widget.tipText, a.spec.title)
        rail.setHoveredPillForTesting(b.spec.id, immediate: false)
        XCTAssertEqual(widget.stateForTesting, .visible, "相邻切换必须保持可见")
        XCTAssertEqual(widget.tipText, b.spec.title, "相邻切换必须零延迟更新文案")
        rail.mouseExited(with: NSEvent())
        XCTAssertFalse(widget.isPresented, "指针真正离开轨道后必须立即隐藏")
    }

    // MARK: - 真机体验回归：拖出浮层竖向截图不得出现信箱式双框
    @MainActor
    func testLiftedOverlayPortraitSnapshotUsesTopAnchoredHorizontalCropWithoutPillarBars() throws {
        let pxW = 120, pxH = 600
        let bytes = Data(repeating: 255, count: pxW * pxH * 4) as CFData
        let provider = try XCTUnwrap(CGDataProvider(data: bytes))
        let cg = try XCTUnwrap(CGImage(width: pxW, height: pxH, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: pxW * 4, space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                       provider: provider, decode: nil, shouldInterpolate: true,
                                       intent: .defaultIntent))
        let portrait = NSImage(cgImage: cg, size: NSSize(width: pxW, height: pxH))
        let panel = FFLiftedCardOverlayPanel()
        defer { panel.hide() }
        panel.show(snapshot: portrait, screenPoint: NSPoint(x: 200, y: 200),
                   visibleFrame: NSRect(x: 0, y: 0, width: 1200, height: 800), title: "竖卡")

        let preview = panel.previewFrameForTesting
        XCTAssertEqual(preview.width, 396, accuracy: 1.0, "横向卡片画布宽应为 396pt")
        XCTAssertEqual(preview.height, 258, accuracy: 1.0, "横向卡片画布高应为 258pt")
        XCTAssertEqual(preview.width / preview.height, 264.0 / 172.0, accuracy: 0.01,
                       "浮层外框必须严格贴合横向卡片比例，不得被 max(160,…) 撑成竖窄图+宽空框")
        XCTAssertEqual(panel.panelSize.width, preview.width, accuracy: 1.0, "面板宽与外框一致")
        XCTAssertEqual(panel.snapshotLayerForTesting.frame,
                       CGRect(origin: .zero, size: preview.size),
                       "截图层在其宿主内原点为 0 且与外框同尺寸，无双层框")
        XCTAssertEqual(panel.snapshotLayerForTesting.contentsGravity, .resizeAspectFill,
                       "内容必须饱满填充（不是 resizeAspect 信箱留边）")
        let croppedImage = try XCTUnwrap(panel.snapshotLayerForTesting.contents,
                                         "必须渲染真实裁剪后的 CGImage")
        let cropped: CGImage = croppedImage as! CGImage
        XCTAssertEqual(cropped.width, pxW, "竖向截图裁剪保留完整宽度")
        XCTAssertEqual(cropped.height, 78, "按 264:172 从顶部裁切（120 / 1.5349 ≈ 78px）")
        XCTAssertLessThan(abs(CGFloat(cropped.width) / CGFloat(cropped.height) - 264.0 / 172.0), 0.05,
                          "裁剪切图比例与画布一致，避免灰条")
    }

    // MARK: - 26122309 8 项体验修复回归测试

    @MainActor
    func testSingleCardTearOffSpawnsDetachedWindowAndClosesOriginalWindow() throws {
        let dir = try makeTempDir("single-card-tearoff")
        let controller = makeController(width: 1100, height: 760,
                                        frame: NSRect(x: 120, y: 120, width: 1100, height: 760))
        let prevColumns = controller.targetColumns
        defer {
            FFLinkedCardDragCoordinator.shared.cancel()
            controller.targetColumns = prevColumns
            controller.endDeckTakeover()
            controller.close()
        }
        let tab = PaneTabSession(state: PaneState(path: dir))
        configure(controller, tabs: [tab], columns: 2)
        XCTAssertEqual(controller.totalLiveCardCount, 1)
        let window = try XCTUnwrap(controller.window)
        let existingWindows = Set(NSApp.windows.compactMap { $0.windowController as? MainWindowController }.map { ObjectIdentifier($0) })

        // 拖出最后一张卡片：形成新独立窗口后，原窗口必须立即关闭且不得留下双窗
        controller.handleCardTearOff(tab.id, at: NSPoint(x: 340, y: 360))
        let spawned = NSApp.windows
            .compactMap { $0.windowController as? MainWindowController }
            .filter { !existingWindows.contains(ObjectIdentifier($0)) }
        defer {
            spawned.forEach { $0.endDeckTakeover(); $0.close() }
        }
        XCTAssertEqual(spawned.count, 1, "单卡拖出应创建 1 个新独立窗口")
        let detached = try XCTUnwrap(spawned.first)
        XCTAssertTrue(detached.cardDeck.cards.contains(where: { $0.id == tab.id }),
                      "新窗口必须承接被拖出的唯一卡片")
        XCTAssertEqual(controller.totalLiveCardCount, 0, "原窗口应已清空所有活跃卡片")
        XCTAssertFalse(window.isVisible, "原窗口必须在形成新窗后立即关闭并隐藏")
    }

    func testTopBarCustomItemColumnsFreeOrderingAndCleanedMore() {
        XCTAssertEqual(FFTopBarCustomItem.allCases.count, 6)
        XCTAssertTrue(FFTopBarCustomItem.allCases.contains(.columns), "视图栏数必须纳入统一顶栏可排序项")
        XCTAssertEqual(FFTopBarCustomItem.appearance.symbol, "circle.lefthalf.filled",
                       "外观图标必须使用原生 SF Symbol circle.lefthalf.filled")
        XCTAssertNil(FFTopBarCustomItem(rawValue: "confirmDelete"), "删除前确认已移回安全设置，不得留在顶栏/更多自定义项中")
        let moved = FFTopBarCustomItem.moveToTopBar(
            FFTopBarCustomItem.columns.rawValue,
            before: FFTopBarCustomItem.plugins.rawValue,
            topBar: FFTopBarCustomItem.defaultTopBarOrder,
            more: FFTopBarCustomItem.defaultMoreOrder
        )
        XCTAssertNotEqual(moved.topBar.first, FFTopBarCustomItem.columns.rawValue,
                          "视图栏数必须支持放到任意其他图标之后，不再锁死在首位")
        if let colIdx = moved.topBar.firstIndex(of: FFTopBarCustomItem.columns.rawValue),
           let plugIdx = moved.topBar.firstIndex(of: FFTopBarCustomItem.plugins.rawValue) {
            XCTAssertEqual(colIdx + 1, plugIdx, "视图栏数应精确落位在目标项之前")
        } else {
            XCTFail("移动后 topBar 必须同时包含 columns 与 plugins")
        }
    }

    @MainActor
    func testSidebarUsesNativeFrostedBlurBackdrop() {
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 220, height: 600))
        sidebar.layoutSubtreeIfNeeded()
        XCTAssertTrue(sidebar.hasNativeSidebarBlurBackdropForTesting,
                      "侧边栏必须保留原生 NSSplitViewItem 液态玻璃（不得叠加旧版 NSVisualEffectView 遮断），并配适度半透明雾面层")
        XCTAssertTrue(sidebar.hasTopDesktopWallpaperTintForTesting,
                      "侧边栏顶端必须挂载桌面壁纸主色渐隐层，被其他窗口遮挡时仍能柔和透出桌面色")
    }

    @MainActor
    func testTopBarSearchDropdownStaysHiddenWhenEmptyAndOpensOnQuery() throws {
        let dir = try makeTempDir("topbar-search-dropdown")
        let controller = makeController(width: 1200, height: 800,
                                        frame: NSRect(x: 100, y: 100, width: 1200, height: 800))
        defer {
            controller.collapseTopBarSearch()
            controller.endDeckTakeover()
            controller.close()
        }
        configure(controller, tabs: [PaneTabSession(state: PaneState(path: dir))], columns: 2)

        XCTAssertTrue(SpotlightBridge.shared.usesBackgroundOperationQueueForTesting,
                      "Spotlight 搜索必须在后台串行队列执行，不得阻塞主线程")
        XCTAssertTrue(SpotlightBridge.shared.usesOutOfProcessMdfindForTesting,
                      "Spotlight 搜索必须走独立 mdfind 子进程流式检索，彻底隔离主线程卡顿")

        controller.expandTopBarSearch()
        XCTAssertTrue(controller.globalTopBar.isSearchExpanded, "搜索胶囊应已展开")
        XCTAssertNil(controller.topBarSearchPanelForTesting, "空输入时不得自动弹出搜索结果浮窗")

        controller.refreshTopBarSearchHits(query: "topbar")
        let panel = try XCTUnwrap(controller.topBarSearchPanelForTesting, "输入非空关键词后必须自动展开结果浮窗")
        XCTAssertGreaterThan(panel.frame.height, 140, "命中结果后下拉浮窗必须按命中内容自动撑开高度")

        controller.refreshTopBarSearchHits(query: "   ")
        XCTAssertNil(controller.topBarSearchPanelForTesting, "清空输入词后应自动收起结果浮窗")

        controller.collapseTopBarSearch()
        XCTAssertFalse(controller.globalTopBar.isSearchExpanded)
        XCTAssertNil(controller.topBarSearchPanelForTesting)
    }

    @MainActor
    func testTopBarSearchAndAppearanceExpandLeftwardWithoutRightEdgeJitter() throws {
        let topBar = FFGlobalTopBar()
        topBar.frame = NSRect(x: 0, y: 0, width: 1200, height: FFTopBarMetrics.height)
        XCTAssertTrue(topBar.usesTwoPhaseRightClusterExpandForTesting,
                      "顶栏右侧簇必须启用两阶段预扩宽以消除展开时后续按钮跳动")
        let savedTop = Defaults[.topBarCustomOrder]
        let savedMore = Defaults[.topBarMoreOrder]
        defer {
            Defaults[.topBarCustomOrder] = savedTop
            Defaults[.topBarMoreOrder] = savedMore
        }
        Defaults[.topBarCustomOrder] = [
            FFTopBarCustomItem.columns.rawValue,
            FFTopBarCustomItem.appearance.rawValue,
            FFTopBarCustomItem.search.rawValue,
            FFTopBarCustomItem.overview.rawValue,
        ]
        Defaults[.topBarMoreOrder] = [
            FFTopBarCustomItem.plugins.rawValue,
            FFTopBarCustomItem.uiSizeLevel.rawValue,
        ]
        topBar.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(topBar.rightClusterHostForTesting)
        let baselineMaxX = host.frame.maxX
        let baselineWidth = host.frame.width

        topBar.setSearchExpanded(true)
        topBar.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.frame.maxX, baselineMaxX, accuracy: 0.5, "搜索展开时右簇右缘必须保持不变，后续图标零抖动")
        XCTAssertGreaterThan(host.frame.width, baselineWidth + 100, "搜索展开后应向左扩展宽度")

        topBar.setSearchExpanded(false)
        topBar.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.frame.maxX, baselineMaxX, accuracy: 0.5, "搜索收起时右簇右缘必须保持不变")
        XCTAssertEqual(host.frame.width, baselineWidth, accuracy: 0.5, "搜索收起后应精确恢复原宽")

        topBar.setAppearanceExpanded(true)
        topBar.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.frame.maxX, baselineMaxX, accuracy: 0.5, "外观展开三态胶囊时右簇右缘必须保持不变")
        XCTAssertGreaterThan(host.frame.width, baselineWidth + 40, "外观展开后应向左推开左侧图标")

        topBar.setAppearanceExpanded(false)
        topBar.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.frame.maxX, baselineMaxX, accuracy: 0.5)
        XCTAssertEqual(host.frame.width, baselineWidth, accuracy: 0.5)
    }

}
