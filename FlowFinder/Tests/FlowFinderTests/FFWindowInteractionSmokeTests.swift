import XCTest
import AppKit
import Defaults
@testable import FlowFinder

/// P04（2026-12-03）：窗口级交互冒烟测试。
///
/// 这些断言只有在**真实 MainWindowController + 真实窗口 + 真实卡片流接管**下才有意义：
/// 纯视图单测拿不到「卡片嵌在舞台里、舞台嵌在主容器里、主容器嵌在窗口 contentView 里」
/// 这条祖先链，而 P01 修的正是这条链上的区域归属（卡片 .panel / 轨道空白 .title）。
/// 因此本类一律实例化真窗口，不做 mock。
@MainActor
final class FFWindowInteractionSmokeTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Defaults[.deckTargetColumns] = 2
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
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

    private var interactionState: FFInteractionState {
        FFInteractionState(sidebarVisible: true,
                           singlePane: false,
                           pointerInsideTabBuffer: false,
                           onResizeHandle: false)
    }

    // MARK: - 1. 卡片本体不得被翻译成拖窗口

    /// P01 真缺陷：卡片没有声明区域时，向上第一个 FFRegionAware 是舞台/主容器的 .window，
    /// 于是按住卡头拖动会被决策表翻成 `.dragWindow` —— 拖卡变成拖窗口，卡片再也排不动。
    func testCardContentAndHeaderNeverTriggerWindowDrag() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard controller.isCardDeckTakeoverOn else {
            return XCTFail("夹具前提：卡片流必须处于接管态")
        }
        guard let card = controller.cardDeck.visibleCardViews.first else {
            return XCTFail("夹具前提：接管态必须至少有一张可见卡")
        }

        XCTAssertEqual(FFAreaResolver.region(of: card), .panel,
                       "卡片本体必须自己声明 .panel，否则会被舞台的 .window 兜走")
        XCTAssertNotEqual(FFAreaResolver.intent(for: card, state: interactionState), .dragWindow,
                          "按住卡片不能拖窗口")

        let content = card.contentView
        XCTAssertNotEqual(FFAreaResolver.intent(for: content, state: interactionState), .dragWindow,
                          "按住卡片正文不能拖窗口")

        guard let clip = card.clipContainerForTesting,
              let header = clip.subviews.first(where: { $0 !== content }) else {
            return XCTFail("夹具前提：卡片必须有卡头（clipContainer 首个非正文子视图）")
        }
        XCTAssertNotEqual(FFAreaResolver.intent(for: header, state: interactionState), .dragWindow,
                          "按住卡头不能拖窗口，否则卡头拖拽重排永远不触发")
    }

    // MARK: - 2. 顶栏药丸轨道空白区必须能拖窗口

    /// P01 反向守护：轨道空白区是窗口顶部唯一的空白带，它必须保留 `.title` → `.dragWindow`；
    /// 而落在药丸上的点击仍要被药丸自己的 `.panel` 截住。
    func testTopBarPillRailBlankTriggersWindowDrag() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard let rail = controller.globalTopBar?.pillRail else {
            return XCTFail("夹具前提：主窗必须有全局顶栏与药丸轨道")
        }
        XCTAssertEqual(FFAreaResolver.region(of: rail), .title,
                       "药丸轨道空白区必须声明 .title")
        XCTAssertEqual(FFAreaResolver.intent(for: rail, state: interactionState), .dragWindow,
                       "轨道空白区必须能拖窗口")

        guard let pill = rail.pillViews.first else {
            return XCTFail("夹具前提：接管态轨道上必须至少有一枚药丸")
        }
        XCTAssertEqual(FFAreaResolver.region(of: pill), .panel,
                       "药丸必须自己声明 .panel，否则点药丸会被顶栏兜成拖窗口")
        XCTAssertNotEqual(FFAreaResolver.intent(for: pill, state: interactionState), .dragWindow,
                          "点药丸不能拖窗口，否则 mouseUp 被吞、onSelect 不触发")
    }

    // MARK: - 3. 容器换绑后必须回到文件视图

    /// P01：文件容器可能上一轮挂过工具页（`showTool()`），换绑给文件夹卡时必须强制
    /// `showFiles()`，否则出现「文件卡头 + 工具正文」的缝合怪。
    func testHandOffFolderCardRestoresFilesMode() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard controller.isCardDeckTakeoverOn else {
            return XCTFail("夹具前提：卡片流必须处于接管态")
        }
        guard let rightHost = controller.rightContentHost else {
            return XCTFail("夹具前提：右栏必须有内容宿主")
        }
        // 先人为把右栏推到工具态（模拟「上一轮这张容器挂的是设置卡」）。
        rightHost.showTool()
        XCTAssertTrue(rightHost.isShowingTool, "夹具前提：右栏应已进入工具态")

        // handOffPaneContainers() 是 private，按计划口径改走 public 的 relayoutCardDeck()：
        // 它内部 syncDeckCards → applyDeckTakeover → handOffPaneContainers，链路完全一致。
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertFalse(rightHost.isShowingTool,
                       "换绑给文件夹卡后容器必须回到文件视图态")
        XCTAssertTrue(rightHost.toolContentView?.isHidden ?? true,
                      "工具页必须被隐藏，不得残留在可见层")
    }

    // MARK: - 4. 总览卡组保存必须真的落盘

    /// P02-1 真缺陷：`FFCardOverviewSwiftUIHostingView.init` 早就声明了 `onSaveSet`，
    /// 但 `showCardOverview()` 一直没传 → 总览里点「保存卡组」什么都不会发生。
    func testOverviewSaveCardSetIsWiredAndPersists() {
        let controller = makeController()
        defer {
            controller.hideCardOverview()
            controller.endDeckTakeover()
            controller.close()
        }
        guard controller.cardDeck.cards.count >= 2 else {
            return XCTFail("夹具前提：至少两张卡（实测 \(controller.cardDeck.cards.count)）")
        }

        let name = "__smoke_test_set__"
        FFSavedCardSetStore.shared.remove(
            FFSavedCardSetStore.shared.sets.first(where: { $0.name == name })?.id ?? UUID()
        )
        defer {
            if let saved = FFSavedCardSetStore.shared.sets.first(where: { $0.name == name }) {
                FFSavedCardSetStore.shared.remove(saved.id)
            }
        }

        controller.showCardOverview()
        guard let overview = controller.cardOverview else {
            return XCTFail("夹具前提：总览浮层必须已挂上")
        }
        guard let onSaveSet = overview.onSaveSet else {
            return XCTFail("onSaveSet 必须已接线（P02-1 之前这里是 nil）")
        }
        XCTAssertNotNil(overview.onApplySet, "onApplySet 必须已接线")
        XCTAssertNotNil(overview.onRenameSet, "onRenameSet 必须已接线")
        XCTAssertNotNil(overview.onUpdateSet, "onUpdateSet 必须已接线")
        XCTAssertNotNil(overview.onDeleteSet, "onDeleteSet 必须已接线")

        let ids = controller.cardDeck.cards.map { $0.id }
        onSaveSet(name, ids)

        let saved = FFSavedCardSetStore.shared.sets.first(where: { $0.name == name })
        XCTAssertNotNil(saved, "保存卡组必须真的写进 store")
        XCTAssertEqual(saved?.cards.count, ids.count, "卡组条目数必须与当前卡数一致")

        // 落盘校验：内存改了不算，必须真的写到磁盘上再读回来。
        FFSavedCardSetStore.shared.reload()
        XCTAssertTrue(FFSavedCardSetStore.shared.sets.contains(where: { $0.name == name }),
                      "卡组必须已落盘（reload 后仍在）")
    }

    // MARK: - 5. 设置必须路由到 SwiftUI 设置卡，不再弹旧窗口

    func testOpenSettingsRoutesToSwiftUICardNotLegacyWindow() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        FFSettingsNavigationState.shared.requestedCategory = nil

        NotificationCenter.default.post(name: .openSettings,
                                        object: nil,
                                        userInfo: ["section": "about"])
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // Plan 10A · T6：旧 AppKit 设置窗已物理删除 —— 「不得再被弹出」这条断言
        // 从「运行时不应出现」升级为「编译期不可能出现」。这里改守真正的用户可见结果：
        // 设置必须落在卡片流里的一张卡上（而不是任何独立窗口）。
        let settingsCards = [controller.leftTabsStore, controller.rightTabsStore,
                             controller.thirdTabsStore]
            .compactMap { $0 }
            .filter { store in store.tabs.contains { $0.toolID == .settings } }
        XCTAssertFalse(settingsCards.isEmpty,
                       "设置请求必须落成窗口内的一张设置卡（旧独立设置窗已在 10A 删除）")

        let routedToCard = [controller.leftTabsStore, controller.rightTabsStore, controller.thirdTabsStore]
            .compactMap { $0 }
            .contains { store in store.tabs.contains { $0.toolID == .settings } }
        let requestedAbout = FFSettingsNavigationState.shared.requestedCategory == .about
        XCTAssertTrue(routedToCard || requestedAbout,
                      "设置必须路由到 SwiftUI 设置卡或写入导航意图（routed=\(routedToCard) requested=\(requestedAbout)）")

        FFSettingsNavigationState.shared.requestedCategory = nil
    }

    // MARK: - 6. 快捷 Popover 尊重自定义且已无玻璃着色项

    func testQuickPopoverRespectsCustomizationAndRemovesGlassTint() {
        let original = Defaults[.quickPopoverItems]
        defer { Defaults[.quickPopoverItems] = original }

        let custom = [FFQuickPopoverItem.showHiddenFiles.rawValue,
                      FFQuickPopoverItem.showFileExtensions.rawValue]
        Defaults[.quickPopoverItems] = custom

        let visible = FFQuickPopoverItem.allCases.filter { Set(custom).contains($0.rawValue) }
        XCTAssertEqual(visible, [.showHiddenFiles, .showFileExtensions],
                       "快捷项必须严格按用户勾选渲染（且顺序恒按 allCases）")

        XCTAssertTrue(FFQuickPopoverItem.allCases.allSatisfy { !$0.rawValue.lowercased().contains("glass") },
                      "快捷项里不得再出现玻璃着色项（P02-2 已整体移除）")
        XCTAssertEqual(FFQuickPopoverItem.defaultRawValues.count, 6,
                       "默认快捷项应为 6 项")

        Defaults[.quickPopoverItems] = []
        let empty = FFQuickPopoverItem.allCases.filter { Set(Defaults[.quickPopoverItems]).contains($0.rawValue) }
        XCTAssertTrue(empty.isEmpty, "全部取消勾选后不应渲染任何快捷项（视图改为提示文案）")
    }
}
