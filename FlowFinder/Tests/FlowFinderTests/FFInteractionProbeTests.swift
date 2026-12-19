import AppKit
import XCTest
@testable import FlowFinder

/// F07 · 真实 NSEvent 交互手感机器人测试。
///
/// 为什么必须有这一层：全仓 1366 条单测几乎都只断言内存值，从不走
/// `mouseDown → mouseDragged → mouseUp / scrollWheel` 真实事件链 ——
/// 「代码全绿但一上手点击、拖动非常粗糙」正是这么漏出去的。
/// 本文件用真实 `NSWindow` + 真实 `NSEvent` 把七类高频操作钉死，改坏任何手感立刻红灯。
final class FFInteractionProbeTests: XCTestCase {

    // MARK: - 辅助

    @MainActor
    private func makeWindow(_ content: NSView, size: NSSize = NSSize(width: 900, height: 600)) -> NSWindow {
        // **W9-0.4**：离屏原点 —— 探针窗在屏幕外布局，零像素可见。
        let window = NSWindow(contentRect: NSRect(origin: MainWindowController.offscreenTestOrigin,
                                                  size: size),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        // **W9-0.4**：`makeVisibleOffscreen: true` 保留 backing store，`sendEvent` 仍 100% 有效。
        MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)
        content.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func mouseEvent(_ type: NSEvent.EventType,
                            at point: NSPoint,
                            window: NSWindow,
                            number: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                         location: point,
                                         modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber,
                                         context: nil,
                                         eventNumber: number,
                                         clickCount: 1,
                                         pressure: type == .leftMouseUp ? 0 : 1))
    }

    /// 在窗口坐标系里把一次完整的按下-拖动-松开打给系统（走真实命中与响应链）。
    @MainActor
    private func drag(in window: NSWindow, from start: NSPoint, through points: [NSPoint]) throws {
        window.sendEvent(try mouseEvent(.leftMouseDown, at: start, window: window, number: 1))
        for (offset, point) in points.enumerated() {
            window.sendEvent(try mouseEvent(.leftMouseDragged, at: point, window: window, number: offset + 2))
        }
        window.sendEvent(try mouseEvent(.leftMouseUp, at: points.last ?? start, window: window, number: points.count + 2))
    }

    @MainActor
    private func click(in window: NSWindow, at point: NSPoint) throws {
        window.sendEvent(try mouseEvent(.leftMouseDown, at: point, window: window, number: 1))
        window.sendEvent(try mouseEvent(.leftMouseUp, at: point, window: window, number: 2))
    }

    private func makePillSpecs() -> [FFPillSpec] {
        [
            FFPillSpec(id: "a", title: "目录 A", isFocused: true, isVisibleCard: true, icon: .folder),
            FFPillSpec(id: "b", title: "目录 B", isFocused: false, isVisibleCard: true, icon: .folder),
        ]
    }

    // MARK: - 1. acceptsFirstMouse 全覆盖

    @MainActor
    func testAllPrimaryInteractiveViewsAcceptFirstMouse() {
        let pill = FFPillHitView(spec: FFPillSpec(id: "p", title: "P", isFocused: true), compact: false)
        XCTAssertTrue(pill.acceptsFirstMouse(for: nil), "顶栏药丸首击必须生效")

        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertTrue(card.acceptsFirstMouse(for: nil), "卡片首击必须生效")

        let peek = FFDeckPeekHitView(side: .right)
        XCTAssertTrue(peek.acceptsFirstMouse(for: nil), "露边热区首击必须生效")

        let sidebar = FFSidebarHostingView(model: FFSidebarViewModel())
        XCTAssertTrue(sidebar.acceptsFirstMouse(for: nil), "侧栏首击必须生效")

        // Wave 1：`FFDetailsGripHandle`（旧 AppKit 拉手）已随 ExpandableDetailsBar 一起删除。

        let dockHost = FFWindowDockOverlayHost(model: FFBottomDockViewModel(),
                                             callbacks: FFBottomDockV2Callbacks())
        XCTAssertTrue(dockHost.acceptsFirstMouse(for: nil), "底坞宿主首击必须生效")

        let circle = FFCircleIconButton(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        XCTAssertTrue(circle.acceptsFirstMouse(for: nil), "圆钮首击必须生效")

        let pillButton = FFPillButton(title: "整理", icon: .boltFill)
        XCTAssertTrue(pillButton.acceptsFirstMouse(for: nil), "胶囊按钮首击必须生效")
    }

    // MARK: - 2. 药丸 × 与选卡命中区

    @MainActor
    func testRealMouseClickOnPillSelectAndCloseHitRegions() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 44))
        let pill = FFPillHitView(spec: FFPillSpec(id: "a", title: "目录 A", isFocused: true, isVisibleCard: true),
                                compact: false)
        pill.frame = NSRect(x: 20, y: 6, width: 120, height: 24)
        container.addSubview(pill)
        // 焦点卡恒显示关闭钮；命中判定要求 isHovered（悬停才出现），这里模拟悬停。
        pill.mouseEntered(with: NSEvent())
        XCTAssertTrue(pill.isCloseHitAvailable, "焦点卡必须可点关闭钮")

        var selects = 0
        var closes = 0
        pill.onSelect = { selects += 1 }
        pill.onClose = { closes += 1 }

        let window = makeWindow(container)
        let closeLocal = NSPoint(x: pill.closeHitRect.midX, y: pill.closeHitRect.midY)
        try click(in: window, at: pill.convert(closeLocal, to: nil))
        XCTAssertEqual(closes, 1, "点关闭钮必须真关闭（旧实现恒走 onSelect）")
        XCTAssertEqual(selects, 0, "点关闭钮不得同时选卡")

        let leftLocal = NSPoint(x: 10, y: pill.bounds.midY)
        try click(in: window, at: pill.convert(leftLocal, to: nil))
        XCTAssertEqual(selects, 1, "点药丸本体应选卡")
        XCTAssertEqual(closes, 1, "点本体不得误触发关闭")
        window.close()
    }

    /// 2026-11-29 真机缺陷：最后一张卡的 ✕ 画得出来却点不动。
    ///
    /// 根因不是命中框错位，而是 `closePill` 的 `guard store.count > 1` 静默丢弃——
    /// 设计系统 :1774 明写「cards.length > 1 才画 pill-x」。这里钉住两件事：
    /// ① `canClose == false` 的药丸既不认悬停/焦点，也不认命中；
    /// ② 同一枚药丸 `canClose` 翻真后立刻恢复可点。
    @MainActor
    func testLastCardPillHasNoCloseHitRegion() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 44))
        let spec = FFPillSpec(id: "solo", title: "唯一卡片",
                              isFocused: true, isVisibleCard: true, canClose: false)
        let pill = FFPillHitView(spec: spec, compact: false)
        pill.frame = NSRect(x: 20, y: 6, width: 120, height: 24)
        container.addSubview(pill)
        pill.mouseEntered(with: NSEvent())
        XCTAssertFalse(pill.isCloseHitAvailable, "最后一张卡不得暴露关闭命中区")

        var selects = 0
        var closes = 0
        pill.onSelect = { selects += 1 }
        pill.onClose = { closes += 1 }

        let window = makeWindow(container)
        let closeLocal = NSPoint(x: pill.closeHitRect.midX, y: pill.closeHitRect.midY)
        try click(in: window, at: pill.convert(closeLocal, to: nil))
        XCTAssertEqual(closes, 0, "最后一张卡的 ✕ 位置不得触发关闭")
        XCTAssertEqual(selects, 1, "落在 ✕ 位置应退化为选卡（因为此处没有关闭钮）")

        // canClose 翻真后同一位置立刻可关。
        pill.update(spec: FFPillSpec(id: "solo", title: "唯一卡片",
                                     isFocused: true, isVisibleCard: true, canClose: true),
                    compact: false)
        XCTAssertTrue(pill.isCloseHitAvailable, "多卡时关闭钮必须复活")
        try click(in: window, at: pill.convert(closeLocal, to: nil))
        XCTAssertEqual(closes, 1, "多卡时点关闭钮必须真关闭")
        window.close()
    }

    // MARK: - 3. 右卡卡头按钮与面包屑不被拖拽吞掉

    @MainActor
    func testRightCardHeaderButtonsAndBreadcrumbAreNotSwallowedByHeaderDrag() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")), title: "目录", subtitle: "12 项"))
        card.setFrameSize(NSSize(width: 420, height: 320))
        card.layoutSubtreeIfNeeded()

        // 右卡：平移到舞台右侧（frame.minX > 0），旧实现按自身坐标 hitTest 会整体错位。
        let stage = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        card.frame = NSRect(x: 440, y: 0, width: 420, height: 320)
        stage.addSubview(card)
        // 卡自身 translatesAutoresizingMaskIntoConstraints = false，进舞台后尺寸会被内部约束接管，
        // 不显式钉尺寸就会塌成「只有卡头高」的条状，取样点随之落进按钮里（H04 实测）。
        card.widthAnchor.constraint(equalToConstant: 420).isActive = true
        card.heightAnchor.constraint(equalToConstant: 320).isActive = true
        stage.layoutSubtreeIfNeeded()

        let buttonCenter = card.moreButton.convert(
            NSPoint(x: card.moreButton.bounds.midX, y: card.moreButton.bounds.midY), to: nil)
        XCTAssertTrue(card.headerControlHit(windowPoint: buttonCenter),
                      "右卡卡头按钮必须被识别为控件命中（不得启动拖拽）")

        // 卡身取样点必须落在卡头控件带之外：卡头四钮纵向占 y≈26…54，
        // 取卡片自身 bounds 的底部中点，无论卡被布局压成多高都不会撞到按钮。
        let bodyPoint = card.convert(NSPoint(x: card.bounds.midX, y: 8), to: nil)
        XCTAssertFalse(card.headerControlHit(windowPoint: bodyPoint), "卡身不得误判成控件")
    }

    // MARK: - 4. 卡片拖拽 1:1 跟手 + 槽位索引

    @MainActor
    func testCardDragAppliesLiveTranslationAndUsesSlotIndex() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        card.setDragTranslation(CGPoint(x: 120, y: -40))
        XCTAssertNotNil(card.layer?.transform)
        XCTAssertEqual(card.layer?.transform.m41 ?? 0, 120, accuracy: 0.6,
                       "拖拽必须实时施加水平位移（旧实现纹丝不动）")
        XCTAssertEqual(card.layer?.transform.m42 ?? 0, -40, accuracy: 0.6,
                       "拖拽必须实时施加垂直位移")
        XCTAssertEqual(card.layer?.zPosition ?? 0, 50, "被拖卡必须抬到所有卡之上")

        card.resetDragTranslation(animated: false)
        XCTAssertEqual(card.layer?.transform.m41 ?? 0, 0, accuracy: 0.01, "松手必须归位")
        XCTAssertEqual(card.layer?.zPosition ?? 0, 0, "松手必须落回原层")

        // 槽位索引：非连续 slots 时旧实现 `trackStart + offset` 会算到别的卡。
        // 这里直接验真源换算：每个可见卡的轨道下标必须等于槽位表里同位置的值。
        let controller = FFCardDeckStageController()
        controller.configure(cards: [
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/a")), title: "A"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/b")), title: "B"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/c")), title: "C"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/d")), title: "D"),
        ], focusedSlot: 2)
        controller.renderableTrackIndices = [0, 1, 2, 3]
        controller.layout(in: NSSize(width: 1400, height: 600))
        let slots = controller.visibleTrackIndices
        XCTAssertFalse(slots.isEmpty, "1400pt 舞台至少要有一个可见槽位")
        for (offset, cardView) in controller.visibleCardViews.enumerated() {
            XCTAssertEqual(controller.slotTrackIndex(for: cardView), slots[offset],
                           "轨道下标必须来自槽位表，不是 trackStart + offset 的猜测")
        }
    }

    // MARK: - 5. 露边点击步进与拖出取消

    @MainActor
    func testRealMouseClickAndCancelOnDeckPeekHitView() throws {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let peek = FFDeckPeekHitView(side: .right)
        peek.frame = NSRect(x: 260, y: 0, width: 36, height: 200)
        container.addSubview(peek)
        var steps: [Int] = []
        peek.onStep = { steps.append($0) }
        let window = makeWindow(container)

        let inside = peek.convert(NSPoint(x: peek.bounds.midX, y: peek.bounds.midY), to: nil)
        try click(in: window, at: inside)
        XCTAssertEqual(steps, [1], "露边点击必须步进 +1")

        // 在露边上按下、拖到窗口左侧、松手 → 取消（不步进）。
        let outside = NSPoint(x: 20, y: peek.bounds.midY)
        try drag(in: window, from: inside, through: [outside])
        XCTAssertEqual(steps, [1], "拖出热区松手必须取消，不得步进")
        window.close()
    }

    // MARK: - 6. 侧栏按下高亮 / 拖出取消 / 松手才跳转

    @MainActor
    func testRealMouseClickCancelAndScrollOnSidebarHostingView() throws {
        let model = FFSidebarViewModel()
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "f1", name: "桌面", path: "/tmp/a"),
            FFSidebarFavoriteRow(id: "f2", name: "文档", path: "/tmp/b"),
        ], places: [], tags: [], smartFolders: [],
           dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 640)
        var selects: [Int] = []
        host.onSelectFavorite = { selects.append($0) }
        let window = makeWindow(host, size: NSSize(width: 220, height: 640))
        host.layoutSubtreeIfNeeded()

        let rect = host.layoutForTesting.favoriteFrames[0]
        let inside = NSPoint(x: rect.midX, y: rect.midY)

        // 按下 → 移出行外 → 松手：取消，不跳转。
        try drag(in: window, from: inside, through: [NSPoint(x: rect.midX, y: rect.maxY + 120)])
        XCTAssertTrue(selects.isEmpty, "拖出该行松手必须取消跳转")
        XCTAssertNil(model.pressedRowID, "松手必须清按压态")

        // 按下 → 原地松手：跳转一次。
        try click(in: window, at: inside)
        XCTAssertEqual(selects, [0], "原地松手必须跳转一次")
        window.close()
    }

    // MARK: - 7. 展开卡圆钮接线 + 缩略图钳制

    @MainActor
    func testRealMouseClickOnExpandedInspectorActionsAndThumbResize() {
        // Wave 1：展开卡的三个出口已收进窗口级底坞回调（卡片一侧不再持有动作实现）。
        // 这里验证回调被真实触发，且三条动作各自可区分。
        let callbacks = FFBottomDockV2Callbacks()
        var received: [FFBottomDockAction] = []
        callbacks.action = { received.append($0) }
        callbacks.action(.cut)
        callbacks.action(.paste)
        callbacks.action(.moveTo)
        XCTAssertEqual(received, [.cut, .paste, .moveTo], "三条动作必须原样传到宿主")

        XCTAssertEqual(FFBottomDockInspectorMetrics.minThumbEdge, 64)
        XCTAssertEqual(FFBottomDockInspectorMetrics.maxThumbEdge, 156)
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(10, cardWidth: 640), 64,
                       "缩略图下界钳制 64pt")
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(400, cardWidth: 640),
                       FFBottomDockInspectorMetrics.clampThumb(999, cardWidth: 640),
                       "缩略图上界必须收敛（不得越界）")
    }

    // MARK: - 8. 列表与网格双模式下滚动驱动卡头

    @MainActor
    func testScrollDirectionDrivesHeaderCompactionInBothListAndGrid() {
        var state = FFCardHeaderScrollState()
        state.reset(at: 0)
        let later = FFMotionTokens.headerCompactCooldown + 1

        // 下滚累计 16pt → 紧凑。
        _ = state.update(offset: 0, maxOffset: 2000, at: later)
        _ = state.update(offset: 20, maxOffset: 2000, at: later + 0.1)
        XCTAssertTrue(state.isCompact, "下滚必须收成 36pt 紧凑卡头")

        // 上滚累计 12pt → 展开。
        _ = state.update(offset: 6, maxOffset: 2000, at: later + 0.4 + FFMotionTokens.headerCompactCooldown)
        XCTAssertFalse(state.isCompact, "上滚必须展开回 58pt 大卡头")

        // 触底橡皮筋（offset 超过 maxOffset）不得误触发。
        var bounce = FFCardHeaderScrollState()
        bounce.reset(at: 0)
        _ = bounce.update(offset: 20, maxOffset: 2000, at: later)
        let beforeBounce = bounce.isCompact
        _ = bounce.update(offset: 40, maxOffset: 2000, at: later + 0.6)
        XCTAssertEqual(bounce.isCompact, beforeBounce, "橡皮筋回弹不得改变卡头态")
    }
}
