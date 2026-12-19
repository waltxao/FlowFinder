import XCTest
import AppKit
import SwiftUI
@testable import FlowFinder

/// Wave 4A · W4A-3.4：液态玻璃弹窗底座的作用域隔离、Toast 队列与窗口状态同步。
///
/// 这组守的是 Plan 10D 的核心铁律：**只影响一张卡片的弹窗必须只在那张卡里出现**。
/// 一旦 Scrim 能溢出卡片矩形，用户会以为整个窗口都被模态锁住 —— 那是比样式错更严重的
/// 交互误导，所以每一条都对着「物理边界」而不是「视觉参数」来断。
@MainActor
final class FFPlan10DGlassDialogsTests: XCTestCase {

    override func tearDown() {
        FFGlassToastManager.shared.dismissAll()
        FFGlassDialogPresenter.shared.testInterceptor = nil
        super.tearDown()
    }

    // MARK: - 1. 作用域隔离

    /// `.card(id)` 的令牌必须带上卡片身份；`.window` 必须不带。
    func testCardScopeCarriesCardIDAndWindowScopeDoesNot() {
        let cardID = UUID()
        XCTAssertEqual(FFGlassDialogScope.card(cardID).cardID, cardID,
                       "卡片级作用域必须能定位到具体卡片")
        XCTAssertNil(FFGlassDialogScope.window.cardID,
                     "窗口级作用域不得携带卡片身份")
    }

    /// 卡片级弹窗层挂在 `clipContainer` 内 —— 这意味着它**继承 16pt 圆角裁切**。
    ///
    /// 判据用源码快照：`cardDialogOverlayView` 必须由 `clipContainer.addSubview` 挂载，
    /// 且 `clipContainer` 的 `masksToBounds = true` 未被改掉。任何一处被改，
    /// 作用域隔离就从「物理保证」退化成「靠自觉」。
    func testCardDialogOverlayIsClippedByCardCorner() throws {
        let raw = try XCTUnwrap(snapshot("UI__FFWorkspaceCardView.swift"))
        XCTAssertTrue(raw.contains("clipContainer.addSubview(cardDialogOverlayView)"),
                      "卡片级弹窗层必须挂在裁切容器内（否则 Scrim 会溢出到对侧卡片）")
        XCTAssertTrue(raw.contains("let cardDialogOverlayView = FFOverlayPassThroughView()"),
                      "弹窗层必须是穿透型：空白处不得拦截列表点击")
    }

    /// 卡片级弹窗不得挂到窗口层（`overlayLayer` / `contentView`）。
    func testCardDialogIsNotMountedOnWindowLayer() throws {
        let raw = try XCTUnwrap(snapshot("UI__FFWorkspaceCardView.swift"))
        XCTAssertFalse(raw.contains("overlayLayer.addSubview(cardDialogOverlayView)"),
                       "卡片级弹窗绝不能挂到无裁切浮层上（那正是溢出路径）")
    }

    // MARK: - 2. 窄卡自动升格

    func testNarrowCardThreshold() {
        XCTAssertEqual(FFGlassDialogMetrics.narrowCardThreshold, 360, accuracy: 0.01,
                       "窄卡兜底阈值必须为 360pt")
    }

    /// 升格判定：**直接调用生产函数** `FFGlassDialogPresenter.resolvedScope`。
    ///
    /// W4B-0.7：旧版本在测试文件里自己复制了一份阈值比较来判断自己，
    /// 那种测法永远绿、也永远证明不了生产代码正确。现在断言的是真函数。
    func testSheetScopeUpgradesWhenCardIsNarrow() {
        let cardID = UUID()
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 320),
                       .window, "320pt 窄卡必须升格为窗口级，否则表单会被挤到换行")
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 359), .window)
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 360),
                       .card(cardID), "360pt 恰好达到阈值，保持卡片级")
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: 600),
                       .card(cardID))
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.card(cardID), cardWidth: nil),
                       .card(cardID), "宽度未知时原样返回，不做猜测")
        XCTAssertEqual(FFGlassDialogPresenter.resolvedScope(.window, cardWidth: 100),
                       .window, "窗口级作用域不受卡片宽度影响")
    }


    // MARK: - 3. Toast 队列与倒计时

    func testToastQueueCapsAtTwo() {
        let manager = FFGlassToastManager.shared
        manager.dismissAll()
        manager.show(kind: .info, title: "一")
        manager.show(kind: .info, title: "二")
        manager.show(kind: .info, title: "三")
        XCTAssertEqual(manager.visible.count, 2,
                       "同屏最多 2 条（再多就读成一堵提示墙，用户会全部忽略）")
    }

    func testToastDurationsMatchSpec() {
        XCTAssertEqual(FFGlassDialogMetrics.toastDurationPlain, 3.2, accuracy: 0.001,
                       "普通 Toast 3.2s")
        XCTAssertEqual(FFGlassDialogMetrics.toastDurationWithAction, 5.5, accuracy: 0.001,
                       "带动作按钮 Toast 5.5s（用户要读完再决定点不点）")
    }

    /// 卡片级 Toast 锚在底坞上方 12pt，绝不遮挡卡头。
    func testCardToastAnchorsTwelvePointsAboveDock() {
        XCTAssertEqual(FFGlassDialogMetrics.toastOffsetAboveDock, 12, accuracy: 0.01,
                       "卡片级 Toast 必须锚在底坞上方 12pt")
        XCTAssertEqual(FFGlassDialogMetrics.toastOffsetBelowTopBar, 12, accuracy: 0.01,
                       "窗口级 Toast 锚在顶栏下方 12pt")
    }

    func testToastHeightIsCapsuleRange() {
        XCTAssertEqual(FFGlassDialogMetrics.toastHeightMin, 36, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.toastHeightMax, 38, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.toastCornerRadius, 999, accuracy: 0.01)
    }

    // MARK: - 4. FFWindowState.activeDialog 同步

    func testActiveDialogTokenRoundTrip() {
        let cardID = UUID()
        let state = FFWindowState()
        XCTAssertEqual(state.activeDialog, .none, "初始无模态")

        let token = FFActiveDialogToken.card(cardID: cardID, id: UUID())
        state.activeDialog = token
        XCTAssertEqual(state.activeDialog, token, "卡片级令牌必须原样保留")
        XCTAssertTrue(state.activeDialog.isPresenting)

        state.activeDialog = .window(id: UUID())
        XCTAssertTrue(state.activeDialog.isPresenting, "窗口级同样是「有模态」")

        state.activeDialog = .none
        XCTAssertFalse(state.activeDialog.isPresenting, "关闭后必须归回 .none")
    }

    /// 呈现器在非测试模式下打开弹窗必须写 `activeDialog`，关闭后归零。
    func testPresenterSyncsActiveDialog() {
        let state = FFWindowState()
        FFWindowStateRegistry.shared.register(state)
        FFGlassDialogPresenter.shared.testInterceptor = nil

        let cardID = UUID()
        var model = FFGlassDialogModel(title: "测试", iconSymbol: "info.circle.fill")
        model.buttons = [.cancel { }, .primary("好") { }]
        FFGlassDialogPresenter.shared.present(model, scope: .card(cardID))

        XCTAssertTrue(state.activeDialog.isPresenting, "打开后 activeDialog 必须反映模态态")
        if case .card(let id, _) = state.activeDialog {
            XCTAssertEqual(id, cardID, "令牌必须记住是哪张卡")
        } else {
            XCTFail("卡片级弹窗应写入 .card 令牌")
        }

        FFGlassDialogPresenter.shared.finish(index: 1)
        XCTAssertEqual(state.activeDialog, .none, "关闭后必须归回 .none")
    }

    // MARK: - 5. 插件槽外框高度与焦点描边

    func testHeaderTrailingControlsHeightIs26() {
        XCTAssertEqual(FFCardHeaderMetrics.Cluster.height, 26, accuracy: 0.01,
                       "三簇（含插件槽外框）统一 26pt")
    }

    /// 外框高度必须**引用常量**而不是再写一个字面量 28。
    func testHeaderTrailingControlsUsesSharedMetric() throws {
        let raw = try XCTUnwrap(snapshot("UI__FFWorkspaceCardView.swift"))
        XCTAssertFalse(raw.contains("headerTrailingControls.heightAnchor.constraint(equalToConstant: 28)"),
                       "W4A-0.1：28pt 硬编码必须已改为引用 Cluster.height")
        XCTAssertTrue(raw.contains("cardDialogOverlayView"),
                      "同文件应含卡片级弹窗层（W4A-1.2）")
    }

    func testFocusBorderWidthIsOnePointFive() {
        XCTAssertEqual(FFCardOptics.focusedBorderWidth, 1.5, accuracy: 0.001,
                       "焦点描边 SSOT 为 1.5pt")
        XCTAssertEqual(FFGlassMetrics.focusBorderWidth, 1.5, accuracy: 0.001,
                       "SwiftUI 侧必须与 AppKit 侧同源同值（旧值 1.0 会读成「切焦点变细」）")
    }

    // MARK: - 6. 弹窗底座四层出口

    func testDialogKitProvidesFourLayers() throws {
        let files = ["FFGlassDialog.swift", "FFGlassSheet.swift",
                     "FFGlassToast.swift", "FFGlassToastManager.swift"]
        for name in files {
            let raw = try XCTUnwrap(snapshot("UI__SwiftUI__Dialogs__" + name),
                                    "\(name) 必须存在于弹窗底座")
            XCTAssertFalse(raw.isEmpty)
        }
        let dialog = try XCTUnwrap(snapshot("UI__SwiftUI__Dialogs__FFGlassDialog.swift"))
        XCTAssertTrue(dialog.contains("glassEffect(.regular"),
                      "L1 必须用原生液态玻璃")
        XCTAssertTrue(dialog.contains("FFAccentStore.shared"),
                      "强调色必须订阅 FFAccentStore（禁止静态 FFAccent.current）")
        // 用拼接比较，避免这条断言自身在源码里留下被扫的字面量；
        // 并且**先剥注释**——文档注释里提到旧写法是合法的，只有代码才算违规。
        let forbidden = "FFAccent." + "current"
        let dialogCode = dialog.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let text = String(line)
                if let range = text.range(of: "//") { return String(text[..<range.lowerBound]) }
                return text
            }
            .joined(separator: "\n")
        XCTAssertFalse(dialogCode.contains(forbidden),
                       "新增弹窗不得静态读强调色的静态快照值")
    }

    /// 模态圆角 / 工作表顶栏与页脚 / 按钮契约，全部对着 SSOT 断。
    func testDialogMetricsMatchSSOT() {
        XCTAssertEqual(FFGlassDialogMetrics.modalCornerRadius, 20, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.popoverCornerRadius, 16, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.sheetHeaderHeight, 48, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.sheetFooterHeight, 56, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.buttonHeight, 30, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.buttonMinWidth, 76, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.buttonSpacing, 8, accuracy: 0.01)
    }

    // MARK: - 7. 测试拦截钩子（xctest 不被模态阻塞的前提）

    func testTestInterceptorBypassesPresentation() {
        let state = FFWindowState()
        FFWindowStateRegistry.shared.register(state)
        FFGlassDialogPresenter.shared.testInterceptor = { _, _ in 1 }
        defer { FFGlassDialogPresenter.shared.testInterceptor = nil }

        var model = FFGlassDialogModel(title: "拦截", iconSymbol: "info.circle.fill")
        model.buttons = [.cancel { }, .primary("确定") { }]
        var received: Int?
        FFGlassDialogPresenter.shared.present(model, scope: .window) { received = $0 }

        XCTAssertEqual(received, 1, "拦截器必须把按钮下标直接回给调用方")
        XCTAssertEqual(state.activeDialog, .none,
                       "拦截模式下不得写 activeDialog（否则残留一个永远不关的模态态）")
    }

    // MARK: - 工具

    private func snapshot(_ flatName: String) -> String? {
        try? String(contentsOfFile: "/tmp/ff-src-snapshot/" + flatName, encoding: .utf8)
    }
}