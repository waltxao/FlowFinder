import AppKit
import XCTest
@testable import FlowFinder

final class FF02AndWave2ClosureLegacyATests: XCTestCase {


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

    // 1. 五阶连续曲线无 56→24 断崖
    func testPillRailContinuousTransitionNoCliffJump() {
        let right: [(id: String, width: CGFloat)] = [
            ("plugins", 30), ("overview", 30), ("columns", 30), ("search", 30)]
        var plans: [FFPillRailResponsivePlan] = []
        for width in stride(from: 1200.0, through: 200.0, by: -1.0) {
            plans.append(FFPillRailResponsivePlan.solve(
                windowWidth: CGFloat(width), pillCount: 3, chromeBaseWidth: 150,
                leftFullWidth: 100, leftBackOnlyWidth: 50, rightItems: right,
                moreWidth: 30, hasLockedGroup: false))
        }
        XCTAssertTrue(plans.contains { $0.capsuleStyle == .standard })
        XCTAssertTrue(plans.contains { $0.capsuleStyle == .tightCapsule })
        XCTAssertTrue(plans.contains { $0.capsuleStyle == .dot })
        XCTAssertTrue(plans.contains { $0.dotDiameter == 14 && $0.isCompact },
                      "Stage 4 必须能缩到 14pt 下限")
        for plan in plans where plan.capsuleStyle == .tightCapsule {
            XCTAssertGreaterThanOrEqual(plan.capsuleWidth, 28)
            XCTAssertLessThan(plan.capsuleWidth, 48)
        }
        for (prev, cur) in zip(plans, plans.dropFirst()) {
            if cur.isCompact, cur.dotDiameter <= 24, prev.capsuleWidth > 24 {
                XCTAssertLessThanOrEqual(prev.capsuleWidth, 48,
                                         "禁止 56→24 断崖跳变：\(prev.capsuleWidth) → \(cur.capsuleWidth)")
            }
        }
        let tight = plans.first { $0.capsuleStyle == .tightCapsule }!
        let chip = FFPillChipView(spec: FFPillSpec(id: "t", title: "紧胶囊"),
                                  compact: false, state: .normal, showsClose: true,
                                  tightCapsule: true)
        XCTAssertTrue(chip.usesDenseCapsuleForTesting, "28..<48pt 必须进入 .tightCapsule 中间态")
        XCTAssertEqual(tight.capsuleStyle, .tightCapsule)
    }

    // 2. 聚焦圆点常显动作图标
    @MainActor
    func testFocusedDotShowsCloseGlyphWithoutHoverAndUnfocusedNeverDoes() {
        let focused = FFPillChipView(spec: FFPillSpec(id: "f", title: "A", isFocused: true, isLocked: false, canClose: true),
                                     compact: true, state: .focused, showsClose: true, isHovered: false)
        XCTAssertTrue(focused.showsFocusedActionGlyphForTesting)
        XCTAssertEqual(focused.compactGlyphNameForTesting, "xmark")
        XCTAssertFalse(focused.isFocusedActionHoveredForTesting)
        let locked = FFPillChipView(spec: FFPillSpec(id: "l", title: "L", isFocused: true, isLocked: true, canClose: true),
                                    compact: true, state: .focused, showsClose: true, isHovered: false)
        XCTAssertEqual(locked.compactGlyphNameForTesting, "lock.fill")
        let unfocused = FFPillChipView(spec: FFPillSpec(id: "u", title: "U", isFocused: false, isLocked: false, canClose: true, icon: .folder),
                                       compact: true, state: .normal, showsClose: true, isHovered: true)
        XCTAssertFalse(unfocused.showsFocusedActionGlyphForTesting)
        XCTAssertEqual(unfocused.compactGlyphNameForTesting, FFIconResolver.symbol(for: .folder))
        XCTAssertFalse(unfocused.isFocusedActionHoveredForTesting)
    }

    // 3. Tooltip 标题卡与零截断
    @MainActor
    func testTooltipWidgetFullTitleNeverTruncatesAndUsesTitleCardStyle() {
        let widget = FFTooltipWidget.shared
        widget.hideImmediately()
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        for title in ["新建卡片", "超长文件夹名称测试项目"] {
            widget.show(title: title, icon: .plus, status: "点击切换聚焦",
                        anchorRect: NSRect(x: 500, y: 760, width: 80, height: 24),
                        visibleFrame: screen)
            XCTAssertEqual(widget.stateForTesting, .visible)
            XCTAssertTrue(widget.isTitleCardStyleForTesting, "必须 11pt 连续圆角标题卡，非 height/2 药丸")
            XCTAssertEqual(widget.cardCornerRadiusForTesting, 10, accuracy: 0.01)
            XCTAssertEqual(widget.statusTextForTesting, "", "极简 Tooltip 不得再含状态提示文案")
            XCTAssertEqual(widget.tipText, title)
            XCTAssertGreaterThan(widget.titleFieldFrameForTesting.width,
                                 widget.titleTextSize.width,
                                 "标题容器宽度必须大于文本实测宽，不得截断 \(title)")
            XCTAssertGreaterThanOrEqual(widget.frame.width, 64)
            XCTAssertLessThanOrEqual(widget.frame.width, screen.width * 0.6 + 0.5)
        }
        widget.hideImmediately()
    }

    // 4. 单例复用与事件隐藏
    @MainActor
    func testTooltipWidgetSingletonReuseAndDismissOnMouseDown() {
        let widget = FFTooltipWidget.shared
        widget.hideImmediately()
        XCTAssertEqual(FFTooltipWidget.verticalTolerance, 40, accuracy: 0.01)
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        widget.show(title: "第一枚", icon: .folder, status: "当前聚焦",
                    anchorRect: NSRect(x: 300, y: 700, width: 60, height: 24),
                    visibleFrame: screen)
        let firstPanel = widget.panelForTesting
        widget.show(title: "第二枚", icon: .folder, status: "点击切换聚焦",
                    anchorRect: NSRect(x: 420, y: 700, width: 60, height: 24),
                    visibleFrame: screen)
        XCTAssertTrue(widget.panelForTesting === firstPanel, "相邻药丸切换必须复用同一 NSPanel")
        XCTAssertEqual(widget.stateForTesting, .visible)
        widget.simulateMouseDownForTesting()
        XCTAssertEqual(widget.stateForTesting, .hidden)
        XCTAssertFalse(widget.isPresented)
        widget.show(title: "第三枚", icon: .folder, status: "当前聚焦",
                    anchorRect: NSRect(x: 500, y: 700, width: 60, height: 24),
                    visibleFrame: screen)
        widget.simulateKeyDownForTesting()
        XCTAssertEqual(widget.stateForTesting, .hidden, "keyDown 必须立即隐藏")
    }

    // 5. 药丸/卡片悬停双向呼应
    @MainActor
    func testPillAndCardHoverEchoBidirectional() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let pill = try XCTUnwrap(rail.pills.first)
        rail.setHoveredPillForTesting(pill.id)
        XCTAssertEqual(controller.cardDeck.externalHoveredCardID?.uuidString, pill.id,
                       "药丸悬停必须点亮对应舞台卡片")
        XCTAssertNotEqual(rail.externalHoveredPillID, pill.id,
                          "不得把悬停回环写给药丸自身")
        rail.setHoveredPillForTesting(nil)
        let second = try XCTUnwrap(rail.pills.dropFirst().first)
        controller.cardDeck.simulateCardHoverForTesting(cardID: UUID(uuidString: second.id)!, inside: true)
        XCTAssertEqual(rail.externalHoveredPillID, second.id,
                       "卡片悬停必须点亮顶栏对应药丸")
        controller.cardDeck.simulateCardHoverForTesting(cardID: UUID(uuidString: second.id)!, inside: false)
        XCTAssertNil(rail.externalHoveredPillID)
    }

    // 6. 拖拽 Y 轴方向与屏幕坐标一致
    @MainActor
    func testLinkedDragYAxisDirectionMatchesScreenCursor() {
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let start = NSPoint(x: 620, y: 620)
        let down = NSPoint(x: 620, y: 540)
        XCTAssertTrue(coordinator.begin(fromPill: "drag-y", title: "方向测试",
                                        icon: .folder, screenPoint: start, sourceRail: nil))
        let y1 = coordinator.overlayPanelForTesting.frameForTesting.minY
        coordinator.update(screenPoint: down)
        let y2 = coordinator.overlayPanelForTesting.frameForTesting.minY
        XCTAssertEqual(y2, y1 - 80, accuracy: 1.5,
                       "向下拖 80pt，浮层屏幕 Y 必须同步向下 80pt（AppKit 非反转坐标）")
        XCTAssertTrue(coordinator.overlayPanelForTesting.isShown)
        coordinator.cancel()
        XCTAssertFalse(coordinator.overlayPanelForTesting.isShown)
    }

    // 7. 双入口双轨幽灵同步
    @MainActor
    func testLinkedDragSynchronizesPillGhostAndCardGhostFromBothEntries() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.relayoutCardDeck()
        controller.refreshPillRail()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
        let pill = try XCTUnwrap(rail.pills.first)
        let cardID = try XCTUnwrap(UUID(uuidString: pill.id))
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        XCTAssertTrue(coordinator.begin(fromPill: pill.id, title: pill.title,
                                        icon: pill.icon, screenPoint: NSPoint(x: 420, y: 500),
                                        sourceRail: rail, sourceController: controller,
                                        sourceWindow: controller.window))
        XCTAssertEqual(rail.linkedLiftedOriginPillIDForTesting, pill.id)
        XCTAssertEqual(controller.cardDeck.linkedLiftedOriginCardID, cardID)
        coordinator.update(screenPoint: NSPoint(x: 760, y: 420))
        XCTAssertNotNil(coordinator.cardGhostIndexForTesting)
        XCTAssertEqual(coordinator.pillGhostIndexForTesting, coordinator.cardGhostIndexForTesting,
                       "pill-ghost 与 card-ghost 插入下标必须 1:1 一致")
        coordinator.cancel()
        XCTAssertNil(rail.linkedLiftedOriginPillIDForTesting)
        XCTAssertNil(controller.cardDeck.linkedLiftedOriginCardID)

        XCTAssertTrue(coordinator.begin(fromCard: cardID, title: pill.title,
                                        icon: pill.icon, screenPoint: NSPoint(x: 420, y: 500),
                                        sourceController: controller, sourceWindow: controller.window))
        XCTAssertEqual(rail.linkedLiftedOriginPillIDForTesting, pill.id)
        XCTAssertEqual(controller.cardDeck.linkedLiftedOriginCardID, cardID)
        coordinator.update(screenPoint: NSPoint(x: 760, y: 420))
        XCTAssertEqual(coordinator.pillGhostIndexForTesting, coordinator.cardGhostIndexForTesting)
        coordinator.cancel()
    }

    // 8. 舞台 64pt 边缘拆分与窄窗阻断
    @MainActor
    func testLinkedDragStageEdgeSplitAndWidthGuard() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let controller = makeController(width: 1400, height: 860,
                                        frame: NSRect(x: 100, y: 100, width: 1400, height: 860))
        defer { controller.endDeckTakeover(); controller.close() }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let window = try XCTUnwrap(controller.window)
        let deck = controller.cardDeck
        let stage = deck.stageView
        let stageRect = window.convertToScreen(stage.convert(stage.bounds, to: nil))
        let edgePoint = NSPoint(x: stageRect.minX + 12, y: stageRect.midY)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        let model = try XCTUnwrap(deck.cards.first)
        XCTAssertTrue(coordinator.begin(fromCard: model.id, title: model.title,
                                        screenPoint: edgePoint, sourceController: controller,
                                        sourceWindow: window))
        coordinator.update(screenPoint: edgePoint)
        // 图 A（2026-12-18）：64pt 边缘分屏已下线。
        coordinator.cancel()

        // 窄窗：新增一栏宽度不足 → 橙色阻断，松手不拆分。
        window.setFrame(NSRect(x: 100, y: 100, width: 600, height: 860), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()
        let narrowStage = window.convertToScreen(stage.convert(stage.bounds, to: nil))
        let narrowPoint = NSPoint(x: narrowStage.minX + 12, y: narrowStage.midY)
        let columnsBefore = deck.metrics.visibleCount
        XCTAssertTrue(coordinator.begin(fromCard: model.id, title: model.title,
                                        screenPoint: narrowPoint, sourceController: controller,
                                        sourceWindow: window))
        coordinator.update(screenPoint: narrowPoint)
        XCTAssertEqual(coordinator.dropStatusForTesting, .reorder)
        XCTAssertFalse(coordinator.dropStatusForTesting == .mergeWindow)
        coordinator.finish(screenPoint: narrowPoint)
        XCTAssertEqual(deck.metrics.visibleCount, columnsBefore, "阻断态松手不得拆分")
    }

    // 9. 单卡窗口隐壳跨窗合并与 Esc 回滚
    @MainActor
    func testSingleCardWindowHiddenShellCrossWindowMergeAndEscRollback() throws {
        let source = makeController(singlePane: true, frame: NSRect(x: 100, y: 100, width: 700, height: 600))
        let target = makeController(singlePane: true, frame: NSRect(x: 900, y: 100, width: 800, height: 600))
        defer { source.close(); target.close() }
        let one = FFWorkspaceCardModel(id: UUID(), kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                       title: "单卡", subtitle: "1 项")
        source.cardDeck.configure(cards: [one], focusedSlot: 0)
        source.cardDeck.renderableTrackIndices = [0]
        _ = source.cardDeck.layout(in: NSSize(width: 700, height: 500))
        let sourceWindow = try XCTUnwrap(source.window)
        let coordinator = FFLinkedCardDragCoordinator.shared
        coordinator.cancel()
        XCTAssertTrue(coordinator.begin(fromCard: one.id, title: one.title,
                                        screenPoint: NSPoint(x: 300, y: 350),
                                        sourceController: source, sourceWindow: sourceWindow))
        XCTAssertEqual(sourceWindow.alphaValue, 0, accuracy: 0.001, "单卡窗口拖起后必须隐壳")
        XCTAssertTrue(sourceWindow.ignoresMouseEvents)
        coordinator.handleEscapeForTesting()
        XCTAssertEqual(sourceWindow.alphaValue, 1, accuracy: 0.001, "Esc 必须完整恢复隐壳")
        XCTAssertFalse(sourceWindow.ignoresMouseEvents)
        XCTAssertFalse(coordinator.isDraggingForTesting)

        // 落入目标窗口：合并成功并关闭源窗口。
        let targetWindow = try XCTUnwrap(target.window)
        XCTAssertTrue(coordinator.begin(fromCard: one.id, title: one.title,
                                        screenPoint: NSPoint(x: 300, y: 350),
                                        sourceController: source, sourceWindow: sourceWindow))
        let insideTarget = NSPoint(x: targetWindow.frame.midX, y: targetWindow.frame.midY)
        coordinator.update(screenPoint: insideTarget)
        XCTAssertEqual(coordinator.dropStatusForTesting, .mergeWindow)
        coordinator.finish(screenPoint: insideTarget)
        XCTAssertFalse(sourceWindow.isVisible, "合并落定后源窗口必须关闭")
        XCTAssertFalse(coordinator.isDraggingForTesting)
    }

    // 10. windowDidMove 不再触发碰撞合并
    @MainActor
    func testWindowDidMoveNeverTriggersRedockMerge() throws {
        let source = makeController(singlePane: true, frame: NSRect(x: 200, y: 200, width: 700, height: 600))
        let target = makeController(singlePane: true, frame: NSRect(x: 200, y: 200, width: 700, height: 600))
        defer { source.close(); target.close() }
        source.isDetachedWindow = true
        let targetCountBefore = target.totalLiveCardCount
        let sourceWindow = try XCTUnwrap(source.window)
        source.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: sourceWindow))
        XCTAssertNil(target.redockAffordance, "windowDidMove 不得显示碰撞合并高亮")
        XCTAssertNotNil(sourceWindow.windowController, "windowDidMove 不得触发合并关闭")
        XCTAssertEqual(target.totalLiveCardCount, targetCountBefore)
        XCTAssertTrue(source.isDetachedWindow)
    }

    // 11. CADisplayLink 合批与固定内容槽位
    @MainActor
    func testStageCommitCoalescerDisplayLinkAndStableContentSlots() throws {
        if #available(macOS 14.0, *) {
            let coalescer = FFStageCommitCoalescer()
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = container
            coalescer.attachForDisplayLinkTesting(to: container)
            XCTAssertNotNil(coalescer.displayLinkForTesting, "必须挂载 CADisplayLink")
            XCTAssertTrue(coalescer.isUsingDisplayLinkForTesting)
            XCTAssertTrue(coalescer.isDisplayLinkPausedForTesting, "空闲时必须 isPaused=true")
            coalescer.schedule(.pillRail)
            XCTAssertFalse(coalescer.isDisplayLinkPausedForTesting, "schedule 必须唤醒下一 VSync")
            coalescer.flushNow()
            XCTAssertTrue(coalescer.isDisplayLinkPausedForTesting, "flush 后空闲再次暂停")
            XCTAssertEqual(coalescer.commitCount, 1)
            coalescer.invalidate()
            window.close()
        }
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let leftSuper = controller.leftPaneContainer?.superview
        let rightSuper = controller.rightPaneContainer?.superview
        let handoffBefore = controller.handOffPaneContainersCountForTesting
        let ids = controller.cardDeck.cards.map(\.id)
        if ids.count >= 2 {
            controller.focusCard(ids[0])
            controller.focusCard(ids[1])
        }
        controller.relayoutCardDeck()
        XCTAssertTrue(controller.leftPaneContainer?.superview === leftSuper,
                      "切卡时物理容器不得反复 remove/add 换宿")
        XCTAssertTrue(controller.rightPaneContainer?.superview === rightSuper)
        XCTAssertGreaterThanOrEqual(controller.handOffPaneContainersCountForTesting, handoffBefore,
                                    "handOff 测试计数必须保持兼容")
    }

    // 12. 纯 CALayer 后台叠放卡
    @MainActor
    func testUnderCardsPureCALayerSingleInsetAndOpacity() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let deck = FFCardDeckStageController()
        let cards = (0..<6).map { i in
            FFWorkspaceCardModel(id: UUID(),
                                 kind: .folder(url: URL(fileURLWithPath: "/tmp/wave2-\(i)")),
                                 title: "Card \(i)", subtitle: "0 项")
        }
        deck.configure(cards: cards, focusedSlot: 2)
        _ = deck.layout(in: NSSize(width: 1200, height: 700))
        let under = deck.leftUnderCardViews + deck.rightUnderCardViews
        XCTAssertFalse(under.isEmpty)
        for view in under {
            func hasHeavy(_ v: NSView) -> Bool {
                if v is NSVisualEffectView || v is NSTextField { return true }
                return v.subviews.contains(where: hasHeavy)
            }
            XCTAssertFalse(hasHeavy(view), "后台叠放卡不得含 NSVisualEffectView/NSTextField")
            let expectedInset = CGFloat(view.depth) * 8
            XCTAssertEqual(view.frame.minY, expectedInset, accuracy: 0.5)
            XCTAssertEqual(700 - view.frame.maxY, expectedInset, accuracy: 0.5)
            let expectedAlpha: CGFloat = view.depth == 1 ? 0.88 : (view.depth == 2 ? 0.62 : 0.38)
            XCTAssertEqual(view.alphaValue, expectedAlpha, accuracy: 0.01)
            XCTAssertEqual(view.layer?.transform.m22 ?? 0, 1.0, accuracy: 0.001)
            XCTAssertEqual(view.layer?.opacity ?? 0, Float(expectedAlpha), accuracy: 0.02)
        }
    }
}
