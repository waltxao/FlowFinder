import AppKit
import XCTest
@testable import FlowFinder

final class FF02AndWave2ClosureLegacyBTests: XCTestCase {
    private func makeController(width: CGFloat = 1400, height: CGFloat = 860,
                                singlePane: Bool = false,
                                frame: NSRect? = nil) -> MainWindowController {
        FFDeckPresentationPolicy.setEnabled(true)
        let c = MainWindowController(startsWithSinglePane: singlePane,
                                     showImmediately: false, runsSelfTests: false)
        if let window = c.window {
            let target = frame ?? NSRect(x: 100, y: 100, width: width, height: height)
            window.setFrame(target, display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        return c
    }

    // MARK: - 2026-12-17 终极返工六项红灯回归

    private func recursiveSubviews(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap { recursiveSubviews($0) } }
    private func recursiveLayers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap { recursiveLayers($0) } }

    @MainActor
    func testTooltipReattachSameAndDifferentParentWindowDoesNotCrash() throws {
        let widget = FFTooltipWidget.shared
        widget.hideImmediately()
        let w1 = NSWindow(contentRect: NSRect(x: 80, y: 180, width: 800, height: 600),
                          styleMask: [.titled], backing: .buffered, defer: false)
        let w2 = NSWindow(contentRect: NSRect(x: 920, y: 180, width: 800, height: 600),
                          styleMask: [.titled], backing: .buffered, defer: false)
        w1.isReleasedWhenClosed = false
        w2.isReleasedWhenClosed = false
        defer { widget.hideImmediately(); w1.close(); w2.close() }
        w1.orderFront(nil)
        w2.orderFront(nil)
        let screen = NSRect(x: 0, y: 0, width: 1720, height: 1000)
        let anchor = NSRect(x: 8, y: 720, width: 40, height: 24)
        widget.show(title: "新建卡片", icon: .plus, status: "点击切换聚焦",
                    anchorRect: anchor, visibleFrame: screen, windowFrame: w1.frame,
                    parentWindow: w1)
        XCTAssertEqual(w1.childWindows?.filter { $0 === widget }.count, 1,
                       "同一父窗重复 show 只能保留 1 个子窗挂载")
        widget.show(title: "新建卡片", icon: .plus, status: "点击切换聚焦",
                    anchorRect: anchor, visibleFrame: screen, windowFrame: w1.frame,
                    parentWindow: w1)
        XCTAssertEqual(w1.childWindows?.filter { $0 === widget }.count, 1,
                       "同一父窗再次 show 不得重复 addChildWindow")
        XCTAssertEqual(widget.statusTextForTesting, "", "极简 Tooltip 不得含状态胶囊文案")
        XCTAssertEqual(widget.titleFieldFrameForTesting.midY,
                       widget.cardHeightForTesting / 2, accuracy: 0.6,
                       "标题必须在 effectView 内垂直居中，不得叠加 notchHeight")
        XCTAssertEqual(widget.iconFrameForTesting.midY,
                       widget.cardHeightForTesting / 2, accuracy: 0.6,
                       "图标必须在 effectView 内垂直居中，不得叠加 notchHeight")
        XCTAssertLessThan(widget.frame.width, 280, "短标题必须内容自适应，不得被 280pt 硬撑宽")
        XCTAssertGreaterThanOrEqual(widget.frame.width, 64)
        let notchMidX = widget.notchTipXForTesting
        let localAnchorX = anchor.midX - widget.frame.minX
        XCTAssertEqual(notchMidX, localAnchorX, accuracy: 1.0,
                       "贴边夹紧后 notch 仍须精确指向 anchorRect.midX")
        widget.show(title: "新建卡片", icon: .plus, status: "当前聚焦",
                    anchorRect: anchor, visibleFrame: screen, windowFrame: w2.frame,
                    parentWindow: w2)
        XCTAssertEqual(w1.childWindows?.filter { $0 === widget }.count ?? 0, 0,
                       "切换父窗必须先移除旧子窗")
        XCTAssertEqual(w2.childWindows?.filter { $0 === widget }.count, 1,
                       "新父窗只允许 1 个子窗挂载")
    }

    @MainActor
    func testPillRailLayoutDoesNotSynchronouslyAttachTooltipPanel() {
        let widget = FFTooltipWidget.shared
        widget.hideImmediately()
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 600, height: 30),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = rail
        defer { widget.hideImmediately(); window.close() }
        let title = "一个很长很长需要浮签完整显示的药丸标题"
        rail.update(pills: [FFPillSpec(id: "p1", title: title, isFocused: true, isVisibleCard: true)],
                    compact: true, dotDiameter: 24, dotGap: 5, showsAddButton: true)
        rail.layoutSubtreeIfNeeded()
        rail.setHoveredPillForTesting("p1")
        widget.hideImmediately()
        XCTAssertFalse(widget.isPresented)
        let before = window.childWindows?.filter { $0 === widget }.count ?? 0
        rail.needsLayout = true
        rail.layoutSubtreeIfNeeded()
        XCTAssertFalse(widget.isPresented, "FFPillRailView.layout() 内禁止同步 show Tooltip")
        XCTAssertEqual(window.childWindows?.filter { $0 === widget }.count ?? 0, before,
                       "FFPillRailView.layout() 内禁止同步 addChildWindow")
    }

    @MainActor
    func testCardHeaderDragReordersOnPillRailWithSiblingShift() throws {
        let controller = makeController(width: 1100, height: 800,
                                        frame: NSRect(x: 100, y: 100, width: 1100, height: 800))
        defer { controller.endDeckTakeover(); controller.close() }
        _ = controller.newTab(in: .left, path: "/tmp")
        _ = controller.newTab(in: .left, path: "/Users")
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let window = try XCTUnwrap(controller.window)
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let pills = rail.pillViews
        XCTAssertGreaterThanOrEqual(pills.count, 3, "夹具至少需要 3 枚药丸覆盖全量轨道")
        let draggedCard = try XCTUnwrap(controller.cardDeck.cards.first)
        let beforeFrames = pills.map(\.frame)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let start = NSPoint(x: window.frame.midX, y: window.frame.minY + 220)
        XCTAssertTrue(coordinator.begin(fromCard: draggedCard.id, title: draggedCard.title,
                                        icon: .folder, screenPoint: start,
                                        sourceController: controller, sourceWindow: window))
        let currentPills = rail.pillViews
        let targetPill = currentPills[min(1, max(0, currentPills.count - 1))]
        let targetScreen = window.convertToScreen(rail.convert(targetPill.frame, to: nil))
        let targetPoint = NSPoint(x: targetScreen.maxX - 2, y: targetScreen.midY)
        coordinator.update(screenPoint: targetPoint)
        rail.layoutSubtreeIfNeeded()
        let expectedIndex = rail.pillViews.filter { pill in
            let screen = window.convertToScreen(rail.convert(pill.frame, to: nil))
            return targetPoint.x > screen.midX
        }.count
        XCTAssertEqual(coordinator.pillGhostIndexForTesting, expectedIndex,
                       "targetIndex 必须按全量药丸几何计算，不能只看 visibleCardViews")
        XCTAssertGreaterThanOrEqual(coordinator.pillGhostIndexForTesting ?? 0, rail.pillViews.count - 1)
        var siblingShiftFound = false
        let beforeByID = Dictionary(uniqueKeysWithValues: zip(pills.map(\.spec.id), beforeFrames))
        for pill in rail.pillViews {
            if let oldX = beforeByID[pill.spec.id]?.minX, abs(pill.frame.minX - oldX) > 0.5 {
                siblingShiftFound = true
            }
        }
        XCTAssertTrue(siblingShiftFound, "兄弟药丸必须按目标插入位产生非零真实避让偏移")
        coordinator.finish(screenPoint: targetPoint)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let cardsAfter = controller.cardDeck.cards.map(\.id)
        let pillsAfter = controller.globalTopBar?.pillRail.pillViews.map { UUID(uuidString: $0.spec.id)! } ?? []
        XCTAssertEqual(cardsAfter, pillsAfter, "松手后卡片顺序与指示器顺序必须 1:1 同步提交")
    }

    @MainActor
    func testDetachDragUsesRealCardSnapshotAndKeepsUnderlyingCardVisible() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController(width: 1200, height: 820,
                                        frame: NSRect(x: 100, y: 100, width: 1200, height: 820))
        defer { controller.endDeckTakeover(); controller.close() }
        let tabA = PaneTabSession(state: PaneState(path: "/tmp"))
        let tabB = PaneTabSession(state: PaneState(path: "/Users"))
        controller.leftTabsStore?.replaceAll([tabA, tabB], activeAt: 0)
        controller.rightTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.thirdTabsStore?.resetToPlaceholder(controller.placeholderSession())
        controller.fourthTabsStore?.resetToPlaceholder(controller.placeholderSession())
        let previousTargetColumns = controller.targetColumns
        defer { controller.targetColumns = previousTargetColumns }
        controller.isSinglePaneMode = false
        controller.targetColumns = 2
        controller.cardDeck.isSinglePaneMode = false
        controller.applyPaneMode()
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let window = try XCTUnwrap(controller.window)
        let deck = controller.cardDeck
        let sourceView = try XCTUnwrap(deck.visibleCardViews.first)
        let dragged = try XCTUnwrap(deck.cards.first(where: { $0.id == sourceView.cardIDForTesting }))
        XCTAssertGreaterThanOrEqual(deck.visibleCardViews.count, 2, "夹具必须是多卡可见窗口")
        let originFrame = sourceView.frame
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let start = NSPoint(x: window.frame.midX, y: window.frame.minY + 200)
        XCTAssertTrue(coordinator.begin(fromCard: dragged.id, title: dragged.title,
                                        icon: .folder, screenPoint: start,
                                        sourceController: controller, sourceWindow: window))
        let stage = deck.stageView
        let stageScreen = window.convertToScreen(stage.convert(stage.bounds, to: nil))
        let offTrack = NSPoint(x: stageScreen.midX, y: stageScreen.minY + stageScreen.height * 0.35)
        coordinator.update(screenPoint: offTrack)
        XCTAssertTrue(coordinator.overlayPanelForTesting.isShown, "离轨态必须显示真实卡片浮层")
        let root = try XCTUnwrap(coordinator.overlayPanelForTesting.contentView)
        let textFields = recursiveSubviews(root).filter { $0 is NSTextField }
        XCTAssertTrue(textFields.isEmpty, "离轨浮层必须为纯截图，不得含文字胶囊/标题文本")
        let layers = root.layer.map { recursiveLayers($0) } ?? []
        XCTAssertTrue(layers.contains { $0.contents != nil },
                      "浮层必须渲染真实卡片快照位图")
        XCTAssertFalse(deck.cards.contains(where: { $0.id == dragged.id }),
                       "离轨后舞台卡片集合必须移除被拖卡并由相邻真卡接管")
        XCTAssertFalse(deck.visibleCardViews.isEmpty)
        XCTAssertTrue(deck.visibleCardViews.allSatisfy { !$0.isHidden && $0.alphaValue > 0.9 },
                      "离轨后舞台不得残留隐藏/透明空壳卡")
        let siblingFillsSlot = deck.visibleCardViews.contains { view in
            view.cardIDForTesting != dragged.id && !view.isHidden && view.alphaValue > 0.9
                && abs(view.frame.minX - originFrame.minX) < 2
        }
        XCTAssertTrue(siblingFillsSlot, "源窗口舞台必须立刻渲染相邻真实卡片填补原槽位")
        coordinator.cancel()
        XCTAssertTrue(deck.cards.contains(where: { $0.id == dragged.id }), "取消后原卡必须恢复")
        XCTAssertEqual(deck.visibleCardViews.first?.cardIDForTesting, dragged.id)
    }

    @MainActor
    func testCrossWindowMergeTransfersExactDraggedCardIDAndDefersWindowClose() throws {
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
        XCTAssertFalse(source.leftTabsStore?.tabs.contains(where: { $0.id == tabB.id }) == true,
                       "源窗口必须只移除被拖的 cardID")
        XCTAssertTrue(source.leftTabsStore?.tabs.contains(where: { $0.id == tabA.id }) == true,
                      "多卡源窗口其余卡片必须保留，不得误关窗口")
        XCTAssertNotNil(source.window?.windowController, "多卡源窗口不得被关闭")

        // 单卡源窗口：精确迁移后延迟关窗（本调用栈内只隐藏，主队列下一拍再 close）。
        let tabC = PaneTabSession(state: PaneState(path: "/tmp/ff-merge-c"))
        source.leftTabsStore?.replaceAll([tabC], activeAt: 0)
        source.relayoutCardDeck(); source.refreshPillRail()
        source.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(source.cardDeck.cards.count, 1)
        XCTAssertTrue(coordinator.begin(fromCard: tabC.id, title: tabC.title,
                                        icon: .folder, screenPoint: NSPoint(x: 300, y: 300),
                                        sourceController: source, sourceWindow: sourceWindow))
        coordinator.update(screenPoint: insideTarget)
        coordinator.finish(screenPoint: insideTarget)
        XCTAssertTrue(target.leftTabsStore?.tabs.contains(where: { $0.id == tabC.id }) == true)
        XCTAssertFalse(source.leftTabsStore?.tabs.contains(where: { $0.id == tabC.id }) == true)
        XCTAssertFalse(coordinator.isDraggingForTesting)
        XCTAssertFalse(sourceWindow.isVisible, "合并落定后源窗口立即隐藏")
        XCTAssertTrue(coordinator.pendingCloseWindowForTesting === sourceWindow,
                      "同步调用栈内只应挂起延迟关窗，不得同步 close")
        XCTAssertFalse(coordinator.lastDeferredCloseCompletedForTesting)
        // 主队列下一拍完成真正 close；不崩溃且窗口仍可由测试 defer 安全关闭。
        let exp = expectation(description: "deferred close drains")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        XCTAssertTrue(coordinator.lastDeferredCloseCompletedForTesting, "主队列下一拍必须完成延迟 close")
    }

    func testMoreMenuAutoFoldedSectionHasSingleDividerAndNoJargon() throws {
        let none = FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: 0)
        XCTAssertFalse(none.showsGroup)
        XCTAssertFalse(none.showsDividerBelowGroup, "无自动收纳项时不渲染分隔线")
        XCTAssertEqual(none.perItemDividerCount, 0)
        XCTAssertFalse(none.hasHeader)
        XCTAssertEqual(none.emptyText, "已全部显示在顶栏")
        let some = FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: 3)
        XCTAssertTrue(some.showsGroup)
        XCTAssertTrue(some.showsDividerBelowGroup, "自动收纳顶组与常驻项之间仅 1 条分隔线")
        XCTAssertEqual(some.perItemDividerCount, 0, "自动收纳项之间不得有逐项分隔线")
        XCTAssertFalse(some.hasHeader)
        XCTAssertEqual(some.rowIconSlot, 16)
        XCTAssertEqual(some.rowTitleFontSize, 12)
    }
}
