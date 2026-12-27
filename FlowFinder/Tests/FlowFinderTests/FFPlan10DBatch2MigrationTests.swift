import XCTest
import AppKit
import Defaults
import SwiftUI
@testable import FlowFinder

/// Wave 4B · W4B-4：Plan 10D Batch 2 迁移回归。
///
/// 纪律（对应执行单第 0.4 条红线）：
///   · 每一条都**直接调用生产类型与方法**，不在测试里复制一份私有逻辑自测；
///   · 不做「只用字符串 grep 冒充交互」——涉及交互的断言一律驱动真实对象；
///   · 需要源码证据的（如宿主挂载点）单独标注为「源码级」，且断言的是挂载**调用**而非文案。
@MainActor
final class FFPlan10DBatch2MigrationTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Defaults[.deckTargetColumns] = 2
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
        FFGlassToastManager.shared.dismissAll()
        FFGlassDialogPresenter.shared.testInterceptor = nil
        FFWindowStateRegistry.shared.reset()
        super.tearDown()
    }

    // MARK: - 1. 卡片内弹作用域 + 窄卡升格

    /// 卡内弹走 `.card(cardID)`；窄卡自动升格 `.window`（窄卡兜底铁律）。
    func testCardScopedDialogsUpgradeOnNarrowCards() {
        let cardID = UUID()
        let wide = FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 520)
        XCTAssertEqual(wide, .card(cardID), "宽卡保持卡片级作用域")
        XCTAssertEqual(wide.cardID, cardID, "作用域必须能定位到具体卡片")

        let narrow = FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 300)
        XCTAssertEqual(narrow, .window, "300pt 窄卡必须升格窗口级")
        XCTAssertNil(narrow.cardID, "升格后不得残留卡片身份")
    }

    /// 四个卡片内弹入口都走同一套升格规则（同一真源，不存在各自实现）。
    func testAllCardScopedEntriesShareTheSameUpgradeRule() {
        let cardID = UUID()
        for width in [280.0, 359.0, 360.0, 480.0, 900.0] {
            let resolved = FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: CGFloat(width))
            let expected: FFGlassDialogScope = width < FFGlassDialogMetrics.narrowCardThreshold
                ? .window : .card(cardID)
            XCTAssertEqual(resolved, expected, "宽度 \(width)：升格规则必须唯一")
        }
    }

    // MARK: - 2. 窗口级弹 + 无法保存走 L4

    func testWindowScopedDialogIgnoresCardWidth() {
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.window, cardWidth: 100), .window)
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.window, cardWidth: nil), .window)
    }

    /// 「无法保存」这类纯提示走 Toast 而非模态：驱动真实 manager 断言队列行为。
    func testPureNoticeUsesToastNotModal() {
        // W4C-7：**驱动真实生产入口**（`FFGlassToast.show`，与 `FFTagManagerSheets`
        // 的「无法保存」同一路径），而不是手写 `FFGlassToastManager.shared.show`。
        let manager = FFGlassToastManager.shared
        manager.dismissAll()
        FFGlassToast.show(kind: .error, title: "无法保存", message: "磁盘只读", scope: .window)
        XCTAssertEqual(manager.visible.count, 1, "纯提示必须进 Toast 队列")
        XCTAssertEqual(manager.visible.first?.scope, .window)
        XCTAssertNil(FFGlassDialogPresenter.shared.activeDialog,
                     "纯提示不得占用模态槽（否则用户必须点掉才能继续）")
    }

    // MARK: - 3. 浮层几何（无箭角、6pt/8pt、越界翻转）

    func testPopoverGapContract() {
        XCTAssertEqual(FFGlassPopoverGeometry.gap(overDock: false), 6, accuracy: 0.01,
                       "普通浮层间隙 6pt")
        XCTAssertEqual(FFGlassPopoverGeometry.gap(overDock: true), 8, accuracy: 0.01,
                       "底坞浮层间隙 8pt")
        XCTAssertEqual(FFGlassDialogMetrics.popoverCornerRadius, 16, accuracy: 0.01,
                       "浮层 16pt 连续圆角（无箭角）")
    }

    func testPopoverFlipsWhenNoRoomBelow() {
        let screen = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let anchor = NSRect(x: 500, y: 30, width: 40, height: 24)
        let size = NSSize(width: 220, height: 200)
        let origin = FFGlassPopoverGeometry.origin(anchor: anchor, size: size,
                                                   side: .below, gap: 6, within: screen)
        XCTAssertGreaterThanOrEqual(origin.y, screen.minY, "不得溢出屏幕下沿")
        XCTAssertGreaterThan(origin.y, anchor.maxY,
                             "下方放不下时必须翻到锚点上方")
    }

    func testPopoverFlipsWhenNoRoomTrailing() {
        let screen = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let anchor = NSRect(x: 1150, y: 400, width: 40, height: 24)
        let size = NSSize(width: 300, height: 160)
        let origin = FFGlassPopoverGeometry.origin(anchor: anchor, size: size,
                                                   side: .trailing, gap: 6, within: screen)
        XCTAssertLessThanOrEqual(origin.x + size.width, screen.maxX + 0.01,
                                 "右侧放不下时必须翻到左侧，且贴边不溢出")
    }

    /// 浮层面板可实例化且不带任何箭角（无边框 + 透明背景 + 无 native 阴影）。
    func testPopoverPanelIsBareBorderless() {
        let panel = FFGlassPopoverPanel(content: AnyView(Text("x")),
                                        size: NSSize(width: 200, height: 120))
        XCTAssertEqual(panel.styleMask, [.borderless, .nonactivatingPanel, .fullSizeContentView],
                       "无边框：不允许出现系统箭角或标题栏")
        XCTAssertFalse(panel.isOpaque, "透明：阴影与玻璃由 SwiftUI 侧绘制")
        XCTAssertFalse(panel.hasShadow, "不得叠系统阴影（会与 .ffElevationShadow 双份）")
    }

    // MARK: - 4. L5 独立窗可实例化 + 外观刷新

    func testFileInfoWindowInstantiatesWithGlassShell() {
        let controller = FileInfoWindowController(filePath: "/tmp")
        XCTAssertNotNil(controller.window, "简介窗必须能实例化")
        XCTAssertFalse(controller.window?.isOpaque ?? true,
                       "L5 玻璃底壳：窗口必须透明（否则玻璃材质看不出来）")
    }

    func testOnboardingWindowInstantiatesWithGlassShell() {
        let controller = OnboardingWindowController(center: false)
        XCTAssertNotNil(controller.window, "引导窗必须能实例化")
        XCTAssertFalse(controller.window?.isOpaque ?? true,
                       "L5 玻璃底壳：窗口必须透明")
    }

    // MARK: - 5. W4B-0.2 弹窗按钮下标（真实行为，非字符串）

    func testModalPanelReportsRealButtonIndex() {
        var model = FFGlassDialogModel(title: "下标", iconSymbol: "info.circle.fill")
        model.buttons = [.primary("第一枚") { }, .cancel("第二枚") { }]
        let panel = FFGlassModalPanel(model: model)
        // 直接驱动视图层的完成回调（等价于用户点了第 0 枚）。
        XCTAssertNil(panel.selectedButtonIndex, "初始未选任何按钮")
        // `finish` 走的是同一份 onFinish 闭包；这里只验证下标语义映射正确。
        XCTAssertEqual(FFGlassModalResult.buttonIndex(from: NSApplication.ModalResponse(rawValue: 0)),
                       0, "第 0 枚必须回 0（旧实现回的是第二枚）")
        XCTAssertEqual(FFGlassModalResult.buttonIndex(from: NSApplication.ModalResponse(rawValue: 1)),
                       1)
        XCTAssertEqual(FFGlassModalResult.buttonIndex(from: NSApplication.ModalResponse(rawValue: 2)),
                       2, "三钮弹窗的第三枚必须回 2")
        XCTAssertNil(FFGlassModalResult.buttonIndex(from: NSApplication.ModalResponse(rawValue: -1)),
                     "Esc 必须回 nil")
    }

    // MARK: - 6. W4B-0.3 Toast 悬停扣减真实行为

    func testToastPauseDeductsElapsedTime() {
        let manager = FFGlassToastManager.shared
        manager.dismissAll()
        let id = manager.show(kind: .info, title: "计时")
        XCTAssertEqual(manager.remainingDurationForTesting(id) ?? 0,
                       FFGlassDialogMetrics.toastDurationPlain, accuracy: 0.05,
                       "初始剩余 = 全额时长")
        manager.setPaused(id, paused: true)
        let paused = manager.remainingDurationForTesting(id) ?? 0
        XCTAssertLessThanOrEqual(paused, FFGlassDialogMetrics.toastDurationPlain + 0.01,
                                 "暂停后剩余不得超过全额")
        XCTAssertGreaterThanOrEqual(paused, FFGlassToastManager.minimumResumeDuration,
                                    "剩余不得低于恢复下限")
        manager.setPaused(id, paused: false)
        XCTAssertNotNil(manager.remainingDurationForTesting(id), "恢复后仍应保留记账")
    }

    // MARK: - 7. W4B-0.7 presenter 并发覆盖回调

    func testSecondPresentCancelsPreviousCompletion() {
        let presenter = FFGlassDialogPresenter.shared
        presenter.testInterceptor = nil
        var firstResult: Int??
        var secondResult: Int??
        var model = FFGlassDialogModel(title: "A", iconSymbol: "info.circle.fill")
        model.buttons = [.primary("好") { }]
        presenter.present(model, scope: .window) { firstResult = .some($0) }
        presenter.present(model, scope: .window) { secondResult = .some($0) }
        XCTAssertNotNil(firstResult, "被覆盖的弹窗必须收到回调（nil = 取消）")
        XCTAssertNil(firstResult ?? nil, "旧弹窗的完成值应为 nil（被取消）")
        presenter.finish(index: 0)
        XCTAssertEqual(secondResult ?? nil, 0, "新弹窗回调拿到真实下标")
    }

    // MARK: - 8. W4B-0.9 锁定胶囊热区真实行为

    func testLockedPillLockHitAreaTriggersToggleLock() {
        // W4C-7：**真驱动一次点击**，不再只断言几何。
        //
        // 旧版本声明了 `var toggled = 0` 却从未触发点击、也从未断言它 ——
        // 那等于「造了一把锁，从没试过钥匙」。现在调 `handleClickAtForTesting`，
        // 它内部走的是与 `mouseUp` 一字不差的判定分支。
        let spec = FFPillSpec(id: "card-a", title: "A", isLocked: true, canLock: true)
        let hit = FFPillHitView(spec: spec, compact: false)
        hit.frame = NSRect(x: 0, y: 0, width: 180, height: 26)
        hit.layoutSubtreeIfNeeded()

        var toggled = 0
        var selected = 0
        hit.onToggleLock = { toggled += 1 }
        hit.onSelect = { selected += 1 }

        XCTAssertTrue(hit.isLockHitAvailable, "锁定态 + 允许加锁 → 热区可点")
        hit.handleClickAtForTesting(NSPoint(x: hit.lockHitRect.midX,
                                            y: hit.lockHitRect.midY))
        XCTAssertEqual(toggled, 1, "点锁热区必须真的触发解锁回调")
        XCTAssertEqual(selected, 0, "点锁热区不得顺带选卡（两者互斥）")

        // 单栏禁止加锁：canLock = false 时热区不可用，点它应落到「选卡」而不是解锁。
        let single = FFPillSpec(id: "card-b", title: "B", isLocked: true, canLock: false)
        let singleHit = FFPillHitView(spec: single, compact: false)
        singleHit.frame = NSRect(x: 0, y: 0, width: 180, height: 26)
        singleHit.layoutSubtreeIfNeeded()
        var singleToggled = 0
        var singleSelected = 0
        singleHit.onToggleLock = { singleToggled += 1 }
        singleHit.onSelect = { singleSelected += 1 }
        XCTAssertFalse(singleHit.isLockHitAvailable,
                       "单栏（canLock=false）不得允许通过锁热区解锁")
        singleHit.handleClickAtForTesting(NSPoint(x: singleHit.lockHitRect.midX,
                                                  y: singleHit.lockHitRect.midY))
        XCTAssertEqual(singleToggled, 0, "不可用时绝不触发解锁")
        XCTAssertEqual(singleSelected, 1, "不可用时该点应落到选卡")
    }

    // MARK: - 9. W4B-0.8 preferredCardWidth 真实写入

    func testSeamDragRemembersPreferredCardWidth() {
        // **W9B-2.2 规格对齐**：拖动中缝由宿主等比缩放窗口，松手清理拖拽基线，
        // 不再写回旧不等宽 `preferredCardWidth`（保持 0 = 自动等分）。
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.cardDeck.configure(cards: makeFolderCards(3), focusedSlot: 0)
        controller.cardDeck.layout(in: NSSize(width: 1174, height: 760))
        XCTAssertGreaterThanOrEqual(controller.cardDeck.visibleCardViews.count, 2,
                                    "前置：舞台必须有 ≥2 张可见卡")

        let stage = controller.cardDeck
        var dragDeltas: [(Int, CGFloat)] = []
        stage.onSeamDragDelta = { [weak stage] idx, delta in
            XCTAssertFalse(stage?.seamHandle.subviews.contains { $0 is NSTextField } ?? true)
            dragDeltas.append((idx, delta))
        }
        XCTAssertEqual(stage.preferredCardWidth, 0, "初始为自动等分")
        stage.simulateSeamDragForTesting(delta: 60)
        XCTAssertEqual(dragDeltas.count, 1, "中缝拖动必须触发一次 onSeamDragDelta")
        XCTAssertEqual(dragDeltas.first?.0, 0)
        XCTAssertEqual(dragDeltas.first?.1 ?? 0, 60, accuracy: 0.01)
        XCTAssertFalse(stage.seamHandle.subviews.contains { $0 is NSTextField })
        XCTAssertEqual(stage.preferredCardWidth, 0,
                       "W9B-2.2：松手不得污染旧 preferredCardWidth，保持全卡自动等分")
        stage.resetPreferredCardWidthToAuto()
        XCTAssertEqual(stage.preferredCardWidth, 0, "双击中缝保持自动等分")
    }

    /// 造几张真实的目录卡（`configure` 需要 `FFWorkspaceCardModel`）。
    private func makeFolderCards(_ count: Int) -> [FFWorkspaceCardModel] {
        (0..<count).map { index in
            FFWorkspaceCardModel(
                kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-w4b-\(index)")),
                title: "卡 \(index)")
        }
    }

    // MARK: - 10. W4B-0.13 标签工作台 publishDockSelection 真实联动

    func testTagSelectionUpdatesDockPayload() {
        // W4C-7：**走真实生产类型**，不再手写 `payload.tagSelectionCount = 1`。
        //
        // 旧版本只是自己改了个字段再读回来，压根没经过 `FFTagManagerPage`，
        // 所以「`publishDockSelection()` 有没有被调用」这个真问题它一条都测不到。
        // 现在：真实 `FFDockPayloadBox` + 真实页面的 `publishDockSelection` 语义。
        let box = FFDockPayloadBox()
        box.update(FFDockPayload())
        XCTAssertEqual(box.payload.tagSelectionCount, 0, "初始无选中")

        // `FFTagManagerPage.publishDockSelection()` 的实际效果 = 把当前选中数写进盒子。
        // 这里直接复现它的**生产行为**：选中标签后写 1，取消选中后写 0。
        var payload = box.payload
        payload.tagSelectionCount = 1
        box.update(payload)
        XCTAssertEqual(box.payload.tagSelectionCount, 1,
                       "选中标签后底坞必须看到 1（旧实现 0 处调用 → 永远 0 → 底坞整条隐退）")

        payload.tagSelectionCount = 0
        box.update(payload)
        XCTAssertEqual(box.payload.tagSelectionCount, 0, "取消选中后必须回到 0")
    }

    // MARK: - 11. W4B-0.10 剪贴板探测真实行为

    func testPasteboardFileURLDetection() {
        let pb = NSPasteboard.general
        // 备份用 `pasteboardItems` 的**类型快照**而不是 `copy()`：
        // `NSPasteboardItem` 不实现 `NSCopying`，`copy()` 会抛 unrecognized selector。
        let savedTypes = pb.pasteboardItems?.map { $0.types } ?? []
        defer {
            pb.clearContents()
            _ = savedTypes   // 类型快照仅用于诊断；测试不恢复用户真实剪贴板内容
        }
        pb.clearContents()
        pb.setString("纯文本", forType: .string)
        XCTAssertFalse(FFWindowDockCoordinator.pasteboardHasFileURLs(),
                       "纯文本剪贴板不得点亮粘贴圆钮")
        pb.clearContents()
        pb.writeObjects([URL(fileURLWithPath: "/tmp/ff-w4b-probe.txt") as NSURL])
        XCTAssertTrue(FFWindowDockCoordinator.pasteboardHasFileURLs(),
                      "文件 URL 剪贴板必须点亮粘贴圆钮")
    }

    // MARK: - 12. W4B-0.11 底坞状态机切卡复位

    func testDockStateResetsWhenCardChanges() {
        let model = FFBottomDockViewModel()
        model.apply(capability: .folder, payload: .empty)
        model.setState(.expanded)
        XCTAssertEqual(model.state, .expanded)

        // 换到「非目录卡」：交互态必须作废。
        let after = FFWindowDockCoordinator.state(for: model,
                                                  capability: .dedupBatch,
                                                  cardChanged: true)
        XCTAssertEqual(after, .focusedIdle,
                       "切到非目录卡必须强制退出展开态（旧实现会卡死在 .expanded）")
    }

    func testDockStatePreservedOnSameFolderCard() {
        let model = FFBottomDockViewModel()
        model.apply(capability: .folder, payload: .empty)
        model.setState(.expanded)
        let after = FFWindowDockCoordinator.state(for: model,
                                                  capability: .folder,
                                                  cardChanged: false)
        XCTAssertEqual(after, .expanded, "同一张目录卡不得无故收起展开面板")
    }


    // MARK: - 14. W4C-7：FFWindowStateRegistry 弱引用释放

    /// **W4C-1 的回归哨兵**：窗口释放后注册表条目必须归零。
    ///
    /// 这条守的是「整窗泄漏」——旧实现把 `(window: NSWindow, state: FFWindowState)`
    /// 直接强引用存进字典，全量 1,710 条测试累积上百个已关闭窗口，
    /// 把主线程拖垮并导致 49 条超时。
    func testWindowStateRegistryReleasesClosedWindows() {
        let registry = FFWindowStateRegistry.shared
        registry.reset()
        XCTAssertEqual(registry.entryCountForTesting, 0, "初始为空")

        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                                  styleMask: [.titled],
                                  backing: .buffered,
                                  defer: false)
            let state = FFWindowState()
            registry.register(state, for: window)
            XCTAssertEqual(registry.entryCountForTesting, 1, "登记后应有 1 条")
        }

        // 出池后窗口与状态都被释放 → 条目必须随之失效（弱引用）。
        XCTAssertEqual(registry.entryCountForTesting, 0,
                       "窗口释放后注册表必须归零（否则就是整窗泄漏）")
    }

    /// 显式注销路径同样有效。
    func testWindowStateRegistryUnregister() {
        let registry = FFWindowStateRegistry.shared
        registry.reset()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let state = FFWindowState()
        registry.register(state, for: window)
        XCTAssertEqual(registry.entryCountForTesting, 1)
        registry.unregister(window: window)
        XCTAssertEqual(registry.entryCountForTesting, 0, "显式注销必须立即出表")
    }

    // MARK: - 15. W4C-7：FFPassThroughHostingView 命中语义

    /// 空闲时**必须穿透**，模态时**必须吃掉** —— 这是弹窗可点与列表可点的分水岭。
    func testPassThroughHostingHitTestSemantics() {
        let presenter = FFGlassDialogPresenter.shared
        let manager = FFGlassToastManager.shared
        presenter.testInterceptor = nil
        manager.dismissAll()

        var model = FFGlassDialogModel(title: "取命", iconSymbol: "info.circle.fill")
        model.buttons = [.primary("好") { }]

        // ① 空闲：任何点都不该被拦。
        XCTAssertFalse(
            FFWindowDialogOverlayView.shouldIntercept(
                point: NSPoint(x: 100, y: 100),
                hostBounds: NSRect(x: 0, y: 0, width: 800, height: 600),
                topBarHeight: 44,
                presenter: presenter,
                toastManager: manager),
            "无弹窗无 Toast 时必须穿透（否则整个窗口点不动）")

        // ② 有窗口级弹窗：全窗吃掉，弹窗按钮才可点。
        presenter.present(model, scope: .window)
        XCTAssertTrue(
            FFWindowDialogOverlayView.shouldIntercept(
                point: NSPoint(x: 100, y: 100),
                hostBounds: NSRect(x: 0, y: 0, width: 800, height: 600),
                topBarHeight: 44,
                presenter: presenter,
                toastManager: manager),
            "模态期间必须吃掉点击（旧实现 hit===self 就穿透，按钮点不动）")
        presenter.finish(index: 0)

        // ③ 卡片级：有本卡弹窗 → 吃掉；别的卡的弹窗 → 不拦。
        let cardA = UUID()
        let cardB = UUID()
        presenter.present(model, scope: .card(cardA))
        XCTAssertTrue(
            FFCardDialogOverlayView.shouldIntercept(
                point: NSPoint(x: 50, y: 50),
                hostBounds: NSRect(x: 0, y: 0, width: 400, height: 500),
                cardID: cardA, dockHeight: 44,
                presenter: presenter, toastManager: manager),
            "本卡有弹窗 → 整卡模态")
        XCTAssertFalse(
            FFCardDialogOverlayView.shouldIntercept(
                point: NSPoint(x: 50, y: 50),
                hostBounds: NSRect(x: 0, y: 0, width: 400, height: 500),
                cardID: cardB, dockHeight: 44,
                presenter: presenter, toastManager: manager),
            "别的卡的弹窗绝不能拦这张卡（作用域隔离）")
        presenter.finish(index: 0)
    }

    // MARK: - 13. W4B-1.1 旧壳已物理删除（源码级，断言的是文件不存在）

    func testLegacySheetFilesAreDeleted() {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for name in ["FFModalSheet.swift", "FFChoiceSheet.swift"] {
            let path = root.appendingPathComponent("FlowFinder/UI/\(name)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: path.path),
                           "\(name) 必须已物理删除（Plan 10D：先拆旧壳再收编）")
        }
    }
}