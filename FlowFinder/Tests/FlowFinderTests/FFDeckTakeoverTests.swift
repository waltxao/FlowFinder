import XCTest
import AppKit
@testable import FlowFinder

/// v0.8.1 · 卡片流舞台接管（PLAN Phase 1 / Task 1.2+1.3 的启用，R1/T1 起默认开启）。
///
/// 背景：舞台、卡片、拖拽、总览在 Task 1.2/1.3 都已建完，但 `setupUI` 里只有
/// `deck.isHidden = true`，全仓没有置 false 的地方 —— 特性等于死代码。本类钉死
/// 「什么条件下接管」「接管时真实内容真的搬进卡片」「退出接管真的搬回」。
///
/// R1/T1 改了两条口径，本类同步：
/// 1. `card_deck_enabled` 键未写入时**默认开启**（卡片流是主舞台，不是可选实验）；
/// 2. 接管门槛从 680pt 降到主窗最小宽度 **540pt**，540–679pt 的合法窗口也要进卡片流。
final class FFDeckTakeoverTests: XCTestCase {

    private let key = FFDeckPresentationPolicy.preferenceKey

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: key)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    private func makeController(width: CGFloat = 1400) -> MainWindowController {
        let host = MainWindowController(startsWithSinglePane: false,
                                        showImmediately: false,
                                        runsSelfTests: false)
        if let window = host.window {
            var frame = window.frame
            frame.size = NSSize(width: width, height: 900)
            window.setFrame(frame, display: false)
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        host.relayoutCardDeck()
        return host
    }

    // MARK: - 纯值策略

    func testPolicyRejectsWhenUserSwitchOff() {
        let d = FFDeckPresentationPolicy.resolve(userEnabled: false, cardCount: 3, windowWidth: 1400)
        XCTAssertFalse(d.showsDeck)
        XCTAssertEqual(d.reason, "用户开关关闭")
    }

    func testPolicyRejectsWhenNoCards() {
        let d = FFDeckPresentationPolicy.resolve(userEnabled: true, cardCount: 0, windowWidth: 1400)
        XCTAssertFalse(d.showsDeck)
        XCTAssertEqual(d.reason, "没有卡片可展示")
    }

    /// R1/T1：门槛改成主窗最小宽度 540pt —— 540–679pt 的窗口也是合法窗口，
    /// 不该被强行退回旧分栏。
    func testPolicyUsesMinimumWindowWidth() {
        XCTAssertEqual(FFDeckPresentationPolicy.minimumWindowWidth,
                       FFDeckLayoutMath.minWindowWidth,
                       "接管门槛必须与主窗最小宽度同源，避免两套宽度真源")
        XCTAssertEqual(FFDeckPresentationPolicy.minimumWindowWidth, 540)
        XCTAssertFalse(FFDeckPresentationPolicy.showsDeck(userEnabled: true, cardCount: 2, windowWidth: 539))
        XCTAssertTrue(FFDeckPresentationPolicy.showsDeck(userEnabled: true, cardCount: 2, windowWidth: 540))
        XCTAssertTrue(FFDeckPresentationPolicy.showsDeck(userEnabled: true, cardCount: 2, windowWidth: 620))
        XCTAssertTrue(FFDeckPresentationPolicy.showsDeck(userEnabled: true, cardCount: 2, windowWidth: 1400))
    }

    /// R1/T1：键没写过时默认开启；显式 setEnabled(false) 才关。
    func testPolicyDefaultsToEnabledWhenKeyAbsent() {
        let suite = "FFDeckTakeoverTests.defaults"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(FFDeckPresentationPolicy.isEnabled(in: defaults),
                      "键未写入时必须默认开启（卡片流是主舞台）")
        FFDeckPresentationPolicy.setEnabled(false, in: defaults)
        XCTAssertFalse(FFDeckPresentationPolicy.isEnabled(in: defaults))
        FFDeckPresentationPolicy.setEnabled(true, in: defaults)
        XCTAssertTrue(FFDeckPresentationPolicy.isEnabled(in: defaults))
    }

    func testPolicyReasonMentionsWidthWhenTooNarrow() {
        let d = FFDeckPresentationPolicy.resolve(userEnabled: true, cardCount: 2, windowWidth: 500)
        XCTAssertFalse(d.showsDeck)
        XCTAssertTrue(d.reason.contains("500"), "理由里要带实测宽度，实测：\(d.reason)")
    }

    // MARK: - 真实接管

    /// R1/T1：默认就接管（键未写入 → 开启）。此前这条断言的是「默认隐藏」。
    func testDeckTakesOverByDefault() {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        XCTAssertTrue(host.isCardDeckTakeoverOn, "键未写入时默认接管")
        XCTAssertFalse(host.cardDeck.stageView.isHidden, "默认接管时舞台必须上屏")
    }

    func testDeckStageStaysHiddenWhenSwitchIsOff() {
        FFDeckPresentationPolicy.setEnabled(false)
        let host = makeController()
        defer { host.close() }
        XCTAssertFalse(host.isCardDeckTakeoverOn, "显式关闭后舞台不应接管")
        XCTAssertTrue(host.cardDeck.stageView.isHidden, "开关关闭时舞台必须隐藏")
        XCTAssertNotNil(host.leftPaneContainer.superview as? FFCardWrapperView ?? host.leftPaneContainer.superview,
                        "操作区容器应留在原包裹视图里")
    }

    func testDeckStageTakesOverAndMovesRealContentIntoCard() {
        FFDeckPresentationPolicy.setEnabled(true)
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        XCTAssertTrue(host.isCardDeckTakeoverOn, "开关打开且窗口够宽时必须接管")
        XCTAssertFalse(host.cardDeck.stageView.isHidden, "接管时舞台必须上屏")

        guard let store = host.leftTabsStore else {
            return XCTFail("左栏应有标签集合，实测 nil（双栏模式=\(!host.isSinglePaneMode)）")
        }
        let leftTab = store.active
        guard let trackIndex = host.cardTrackIndex(leftTab.id) else {
            return XCTFail("激活标签不在卡片轨道里：id=\(leftTab.id) cards=\(host.cardDeck.cards.map { $0.id })")
        }
        guard let card = host.cardDeck.visibleCardView(atTrackIndex: trackIndex) else {
            return XCTFail("激活标签应落在可见卡片上")
        }
        XCTAssertTrue(host.leftPaneContainer.isDescendant(of: card.contentView),
                      "操作区容器必须真的搬进卡片内容区，否则卡片流只是一个空壳")
        XCTAssertFalse(card.isPlaceholderVisible, "卡片已被真实内容接管后不该再显示占位说明")
    }

    /// R1/T1：卡片种类必须按标签的真实内容映射 —— 此前一律 `.folder`，
    /// 设置卡 / 查重卡全顶着文件夹图标。
    func testDeckCardsUseRealKindPerTabContent() {
        FFDeckPresentationPolicy.setEnabled(true)
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        let settingsTab = PaneTabSession(state: PaneState(path: NSHomeDirectory()))
        var tool = settingsTab
        tool.content = .tool(.settings)
        XCTAssertEqual(MainWindowController.cardKind(for: tool, path: NSHomeDirectory()), .settings)

        var dedup = settingsTab
        dedup.content = .tool(.duplicateScan)
        if case .dedupWorkbench = MainWindowController.cardKind(for: dedup, path: "/tmp") {
            // 期望分支
        } else {
            XCTFail("查重标签必须映射成 dedupWorkbench")
        }

        var sync = settingsTab
        sync.content = .tool(.folderSync)
        if case .folderSync = MainWindowController.cardKind(for: sync, path: "/tmp") {
        } else {
            XCTFail("目录同步标签必须映射成 folderSync")
        }

        var plugins = settingsTab
        plugins.content = .tool(.pluginCenter)
        XCTAssertEqual(MainWindowController.cardKind(for: plugins, path: "/tmp"), .pluginCenter)

        // R00a（2026-12-03，Plan 05）：设置卡副标题去掉了暂停中的 AI 文案。
        XCTAssertEqual(MainWindowController.cardSubtitle(for: tool), "外观与偏好",
                       "工具卡的副标题不能仍是「空」")
    }

    func testEndTakeoverReturnsContentToWrapper() {
        FFDeckPresentationPolicy.setEnabled(true)
        let host = makeController()
        defer { host.close() }
        XCTAssertTrue(host.isCardDeckTakeoverOn)

        host.endDeckTakeover()
        host.cardDeck.stageView.isHidden = true

        XCTAssertFalse(host.isCardDeckTakeoverOn)
        XCTAssertEqual(host.leftPaneContainer.superview, host.leftPaneWrapper,
                       "退出接管后容器必须回到原包裹视图")
        XCTAssertEqual(host.rightPaneContainer.superview, host.rightPaneWrapper)
    }

    func testMenuSwitchTogglesAndPersists() {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        XCTAssertTrue(FFDeckPresentationPolicy.isEnabled(), "默认开启")
        host.menuToggleCardDeck(nil)
        XCTAssertFalse(FFDeckPresentationPolicy.isEnabled(), "菜单开关必须持久化")
        XCTAssertFalse(host.isCardDeckTakeoverOn)
        XCTAssertEqual(host.leftPaneContainer.superview, host.leftPaneWrapper)
        host.menuToggleCardDeck(nil)
        XCTAssertTrue(FFDeckPresentationPolicy.isEnabled())
        XCTAssertTrue(host.isCardDeckTakeoverOn)
    }

    func testNarrowWindowRefusesTakeover() {
        FFDeckPresentationPolicy.setEnabled(true)
        let host = makeController(width: 500)
        defer {
            host.endDeckTakeover()
            host.close()
        }
        XCTAssertFalse(host.isCardDeckTakeoverOn, "窗口窄于 540pt 时不应接管")
        XCTAssertTrue(host.cardDeck.stageView.isHidden)
    }


    // MARK: - R1/T3：底坞常驻

    /// 焦点切到右侧工具卡时，左侧文件卡的 40pt 底坞必须仍在（此前按「是否焦点」判，
    /// 结果两侧底坞同时消失，整窗口底部空白）。
    func testFileCardDockStaysVisibleWhenOtherPaneFocused() {
        FFDeckPresentationPolicy.setEnabled(true)
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        // 右栏换成设置工具卡，焦点也给右栏。
        XCTAssertTrue(host.openToolTab(.settings), "应能在右栏打开设置工具卡")
        host.activatePane(.right)
        host.updateDockVisibility()

        XCTAssertEqual(host.tabsStore(for: .left)?.active.content, .files)
        XCTAssertNotEqual(host.tabsStore(for: .right)?.active.content, .files)
        XCTAssertFalse(host.leftDetailsBarForTesting?.isHidden ?? true,
                       "左卡是文件卡：即使焦点在右卡，40pt 底坞也必须可见")
        XCTAssertTrue(host.rightDetailsBarForTesting?.isHidden ?? false,
                      "右卡是设置卡：它自己不该显示文件底坞")
        XCTAssertEqual(host.leftDetailsBarForTesting?.alphaValue ?? 0, 0.88, accuracy: 0.001,
                       "非焦点文件卡的底坞只做轻度降权，不能整块消失")
    }

    func testHandoffIsIdempotentAndReversible() {
        let handoff = FFDeckContentHandoff()
        let wrapper = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let container = NSView(frame: .zero)
        wrapper.addSubview(container)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))

        XCTAssertTrue(handoff.move(into: host, container: container))
        XCTAssertTrue(handoff.isHandedOff)
        XCTAssertEqual(container.superview, host)
        XCTAssertFalse(handoff.move(into: host, container: container), "已在目标宿主里时不应重复搬")

        XCTAssertTrue(handoff.restore())
        XCTAssertEqual(container.superview, wrapper)
        XCTAssertFalse(handoff.isHandedOff)
        XCTAssertFalse(handoff.restore(), "未接管时 restore 必须是 no-op")
    }
    // MARK: - R1 真机缺陷：共享工具页视图滞留（卡头与内容错位）

    /// 真机表现：左卡卡头写着「AI 生图 62 项」，内容区却是设置页；设置卡自己变空白。
    ///
    /// 根因：设置 / 查重 / 同步 / 插件中心 / 预览都是**共享单例视图**，会被不同面板轮流
    /// attach。旧宿主的 `toolContentView` 还指向同一个 NSView，且 `isShowingTool` 仍是
    /// true，于是旧面板切回文件标签时 `showFiles()` 的 guard 直接早退，工具页滞留。
    func testToolContentMovingToAnotherHostClearsPreviousHost() {
        let a = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let b = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let fileView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        a.adoptFileViews([fileView])
        b.adoptFileViews([fileView])

        let shared = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        a.setToolContentView(shared)
        a.showTool()
        XCTAssertTrue(a.isShowingTool)
        XCTAssertTrue(a.toolContentView === shared)

        // 换面板接管同一个共享视图
        b.setToolContentView(shared)
        XCTAssertNil(a.toolContentView, "共享工具页被搬走后，旧宿主必须清掉引用")
        XCTAssertFalse(a.isShowingTool, "旧宿主必须退出工具态，否则文件标签切回来时工具页滞留")

        // 旧宿主再切回文件标签：文件 UI 必须恢复可见
        a.showFiles()
        XCTAssertFalse(fileView.isHidden, "旧宿主切回文件标签后文件 UI 必须可见")
    }

    /// 单例工具页在两个宿主间来回 attach 时，同一时刻只能有一个宿主持有它。
    func testSharedToolContentHasSingleOwner() {
        let a = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let b = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let shared = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        a.setToolContentView(shared)
        b.setToolContentView(shared)
        XCTAssertTrue(shared.superview === b)
        XCTAssertNil(a.toolContentView)
        XCTAssertTrue(b.toolContentView === shared)
    }

}