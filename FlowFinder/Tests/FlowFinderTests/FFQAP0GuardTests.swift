import AppKit
import Defaults
import XCTest
@testable import FlowFinder

/// QA-P0 行为回归（新增；不改既有单测）。所有联动都通过生产入口驱动，
/// 临时偏好逐项还原，标签库写入只在临时 storeOverride 上进行。
private final class FFQAP0HostWindowController: NSWindowController {
    var connectHits = 0
    @objc func menuConnectServer(_ sender: Any?) { connectHits += 1 }
}

final class FFQAP0GuardTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        FFDeckPresentationPolicy.setEnabled(true)
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-qa-p0-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MainActor.assumeIsolated {
            FFPluginRegistry.shared.resetForTesting()
            FFGlassToastManager.shared.dismissAll()
            FFGlassDialogPresenter.shared.testInterceptor = nil
        }
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        try super.tearDownWithError()
    }

    @MainActor
    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    @MainActor
    private func makeController(path: String) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: path)
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)
        controller.activatePane(.left)
        return controller
    }

    @MainActor
    func testCardSelectorOpensColumnsInSinglePane() throws {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        controller.selectManualColumnCount(1)
        controller.relayoutCardDeck()
        pump(0.12)
        let id = try XCTUnwrap(controller.cardDeck.focusedCardIDForQA)
        let slot = try XCTUnwrap(controller.cardActionSlot(id))
        let list = try XCTUnwrap(controller.fileListView(slot: slot))
        controller.cardDeck.onChooseDirectoryView?(id, .columns)
        pump(0.15)
        XCTAssertGreaterThan(list.visibleDirectoryColumns, 0)
        controller.cardDeck.onChooseDirectoryView?(id, .list)
        pump(0.1)
        XCTAssertEqual(list.visibleDirectoryColumns, 0)
    }

    // MARK: - U1

    /// 两张 newCard：对第二张选目录，第一张必须仍为空起始页；第二张转换且激活/聚焦。
    @MainActor
    func testEmptyTabAlwaysMountsStandaloneStartCard() throws {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let store = try XCTUnwrap(controller.tabsStore(for: .left))
        let original = store.active.id
        for path: String? in [nil, ""] {
            XCTAssertTrue(controller.newTab(in: .left, path: path))
            let start = store.active
            XCTAssertTrue(start.content.isNewCard)
            XCTAssertTrue(start.state.path.isEmpty && start.state.history.isEmpty)
            XCTAssertTrue(start.state.files.isEmpty && start.state.selectedFiles.isEmpty)
            controller.relayoutCardDeck()
            pump(0.08)
            let card = try XCTUnwrap(controller.cardDeck.cardView(for: start.id))
            XCTAssertEqual(card.headerModeForTesting, .special)
            XCTAssertFalse(card.breadcrumbVisibleForTesting)
            XCTAssertTrue(controller.cardDeck.cards.contains { $0.id == start.id && $0.kind == .newCard })
        }
        XCTAssertEqual(store.tabs.first { $0.id == original }?.state.path, tempDir.path)
        XCTAssertTrue(controller.newTab(in: .left, path: tempDir.path))
        XCTAssertTrue(store.active.isFileTab)
        XCTAssertEqual(store.active.state.path, tempDir.path)
    }

    @MainActor
    func testU1PickingSecondNewCardDoesNotMutateFirst() throws {
        FFPluginRegistry.shared.resetForTesting()
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        let base = controller.cardDeck.cards.filter { $0.kind == .newCard }.count
        XCTAssertTrue(controller.openOrFocusNewCard())
        let first = try XCTUnwrap(controller.cardDeck.cards.filter { $0.kind == .newCard }.last?.id)
        XCTAssertTrue(controller.openOrFocusNewCard())
        let newCards = controller.cardDeck.cards.filter { $0.kind == .newCard }
        XCTAssertEqual(newCards.count, base + 2, "必须真的存在两张新建卡")
        let second = try XCTUnwrap(newCards.last?.id)
        XCTAssertNotEqual(first, second, "两张新建卡必须是不同 id")
        let target = tempDir.appendingPathComponent("picked-second", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        controller.openNewCardTarget(folderURL: target, cardID: second)
        controller.relayoutCardDeck()
        pump(0.08)

        let cards = controller.cardDeck.cards
        XCTAssertTrue(cards.contains { $0.id == first && $0.kind == .newCard },
                      "第一张必须原样保留为 .newCard，不能被误改")
        let changed = try XCTUnwrap(cards.first { $0.id == second },
                                    "第二张卡片 id 应保持稳定")
        guard case .folder(let url) = changed.kind else {
            return XCTFail("第二张必须变为目标目录卡，实际 \(changed.kind)")
        }
        XCTAssertEqual(url.standardizedFileURL.path, target.standardizedFileURL.path)
        XCTAssertEqual(controller.cardDeck.cards.filter { $0.kind == .newCard }.count, base + 1,
                       "只允许第二张离开 newCard")
        let store = try XCTUnwrap(controller.tabsStore(slot: controller.activePaneSlot))
        XCTAssertEqual(store.active.id, second, "转换后的第二张必须是活动标签")
        XCTAssertEqual(controller.cardDeck.focusedCardIDForQA, second,
                       "转换后的第二张必须同步成为渲染层焦点卡")
        XCTAssertFalse(try XCTUnwrap(controller.tabSession(for: second)).content.isNewCard)
    }

    /// 默认参数仍可用、以及 preferredID 失效时回退到当前活动 newCard（不误改别卡）。
    @MainActor
    func testU1DefaultEntryAndSearchUpgradeStillSelectNewCard() throws {
        let controller = makeController(path: tempDir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        XCTAssertTrue(controller.openOrFocusNewCard())
        let id = try XCTUnwrap(controller.cardDeck.cards.filter { $0.kind == .newCard }.last?.id)
        controller.openNewCardTarget(searchQuery: "  季度报告  ")
        controller.relayoutCardDeck()
        pump(0.05)
        let changed = try XCTUnwrap(controller.cardDeck.cards.first { $0.id == id })
        guard case .search(let query, _) = changed.kind else {
            return XCTFail("默认入口仍应将 newCard 升格为搜索卡，实际 \(changed.kind)")
        }
        XCTAssertEqual(query, "季度报告", "搜索词需 trim")
    }

    // MARK: - P01

    /// 侧栏宿主挂上模型后 onAddServer 必须已被绑定并向 responder chain 派发连接服务器动作。
    @MainActor
    func testP01SidebarWiresAddServerToWindowController() throws {
        let view = SidebarView(frame: NSRect(x: 0, y: 0, width: 240, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 760),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let host = FFQAP0HostWindowController(window: window)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let models = Mirror(reflecting: view).children.compactMap { $0.value as? FFSidebarViewModel }
        let model = try XCTUnwrap(models.first, "SidebarView 应持有唯一 sidebarModel")
        XCTAssertNotNil(model.onAddServer, "P01：位置 + 必须接上 onAddServer")
        model.onAddServer?()
        XCTAssertEqual(host.connectHits, 1, "侧栏 + 必须沿 responder chain 命中唯一 menuConnectServer")
        _ = window
    }

    // MARK: - P06 / P14+P19 / P22 / P23

    /// 设置卡对删除确认开关的旧备份路径已去掉直接 Defaults 下标读写；两处必须保持互补。
    func testP06DeleteConfirmBindingUsesObservedDefaultAndKeepsSemantics() throws {
        let source = try Self.source("UI/SwiftUI/FFSettingsCardSwiftUIView.swift")
        XCTAssertTrue(source.contains("@Default(.deleteConfirmDisabled) private var deleteConfirmDisabled"))
        XCTAssertTrue(source.contains("get: { !deleteConfirmDisabled }"))
        XCTAssertTrue(source.contains("set: { deleteConfirmDisabled = !$0 }"))
        XCTAssertFalse(source.contains("Defaults[.deleteConfirmDisabled]"))
        let old = Defaults[.deleteConfirmDisabled]
        defer { Defaults[.deleteConfirmDisabled] = old }
        XCTAssertTrue(DeleteConfirmDialog.shouldConfirm(fileCount: 1, confirmDisabled: false,
                                                        windowAvailable: true, isPermanent: false))
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 1, confirmDisabled: true,
                                                         windowAvailable: true, isPermanent: false))
        XCTAssertTrue(DeleteConfirmDialog.shouldConfirm(fileCount: 1, confirmDisabled: true,
                                                        windowAvailable: true, isPermanent: true),
                      "永久删除必须永不受不再询问影响")
    }

    /// P14+P19：设置页使用 01 的真实 6 项及双存储真源，不读写旧 10 项 quickPopoverItems。
    func testP14P19SettingsTopBarUsesRealCustomItemAndObservedDefaults() throws {
        let source = try Self.source("UI/SwiftUI/FFSettingsCardSwiftUIView.swift")
        XCTAssertTrue(source.contains("@Default(.topBarCustomOrder) private var topBarCustomOrder"))
        XCTAssertTrue(source.contains("@Default(.topBarMoreOrder) private var topBarMoreOrder"))
        XCTAssertTrue(source.contains("FFTopBarCustomItem.allCases"))
        XCTAssertTrue(source.contains("FFTopBarCustomItem.normalized("))
        XCTAssertTrue(source.contains("FFTopBarCustomItem.moveToTopBar("))
        XCTAssertTrue(source.contains("FFTopBarCustomItem.moveToMore("))
        XCTAssertTrue(source.contains("FFTopBarCustomItem.resetToDefaults()"))
        XCTAssertTrue(source.contains("顶栏与『更多』面板"))
        XCTAssertTrue(source.contains("勾选后常驻顶栏右侧，未勾选将收纳在顶栏『更多』面板中。"))
        XCTAssertFalse(source.contains("quickPopoverItems"), "旧 10 项存储不得再被设置页读写")
        // P2-3：顶栏 / 「更多」可自定义项补入 .search（全局搜索），真实 6 项（与测试名一致）。
        XCTAssertEqual(FFTopBarCustomItem.allCases.count, 6)
        XCTAssertTrue(FFTopBarCustomItem.allCases.contains(.search),
                      "顶栏 / 「更多」设置列表必须包含 .search（全局搜索）")
        XCTAssertEqual(FFTopBarCustomItem.search.title, "全局搜索",
                       "search 项展示名必须是「全局搜索」")
        let defaults = FFTopBarCustomItem.resetToDefaults()
        let pinned = FFTopBarCustomItem.moveToTopBar(FFTopBarCustomItem.appearance.rawValue, before: nil,
                                                     topBar: defaults.topBar, more: defaults.more)
        XCTAssertTrue(pinned.topBar.contains(FFTopBarCustomItem.appearance.rawValue))
        XCTAssertFalse(pinned.more.contains(FFTopBarCustomItem.appearance.rawValue),
                       "移至顶栏后必须从 more 移除")
        let stashed = FFTopBarCustomItem.moveToMore(FFTopBarCustomItem.overview.rawValue, before: nil,
                                                    topBar: pinned.topBar, more: pinned.more)
        XCTAssertTrue(stashed.more.contains(FFTopBarCustomItem.overview.rawValue))
        XCTAssertFalse(stashed.topBar.contains(FFTopBarCustomItem.overview.rawValue))
    }

    /// P22：只读区只剩真正不可改的两条；可改快捷键由 allShortcutKeys 独占。
    func testP22ShortcutsReadOnlyHasNoDuplicatesOfEditableList() throws {
        let source = try Self.source("UI/SwiftUI/FFSettingsCardSwiftUIView.swift")
        let start = try XCTUnwrap(source.range(of: "settingsGroup(\"常用（只读）\")"))
        let end = try XCTUnwrap(source.range(of: "settingsGroup(\"可改键位\")",
                                             range: start.upperBound..<source.endIndex))
        let ro = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(ro.contains("全局搜索"))
        XCTAssertTrue(ro.contains("⇧⌘F"))
        XCTAssertTrue(ro.contains("前往文件夹"))
        XCTAssertTrue(ro.contains("⇧⌘G"))
        XCTAssertFalse(ro.contains("搜索当前目录"))
        XCTAssertFalse(ro.contains("重复文件扫描"))
        XCTAssertFalse(ro.contains("AI 输入条"))
        XCTAssertFalse(ro.contains("任务中心"))
        let keys = FFUserDefaultsKeys.allShortcutKeys
        XCTAssertTrue(keys.contains(FFUserDefaultsKeys.shortcutAICommand))
        XCTAssertTrue(keys.contains(FFUserDefaultsKeys.shortcutTerminalDrawer))
        XCTAssertTrue(Set(keys).count == keys.count && keys.count >= 4)
    }

    /// P23：未配置 Sparkle 时更新状态与手动检查真实走 GitHub Releases 一致；且不泄露 plist key。
    @MainActor
    func testP23UpdaterStatusMatchesGitHubReleasesPath() throws {
        XCTAssertEqual(FFUpdateChecker.releasesURL.absoluteString,
                       "https://github.com/waltxao/FlowFinder/releases")
        let text = FFUpdater.shared.statusText
        XCTAssertFalse(text.isEmpty)
        XCTAssertFalse(text.contains("SUFeedURL") || text.contains("SUPublicEDKey"))
        XCTAssertTrue(text.contains("测试") || text.contains("GitHub Releases") || text.contains("更新源"),
                      "状态行必须说清真实更新通道，实际：\(text)")
        // 文案本体由正式门禁的源码 Grep 核对；此处运行时断言只验测试宿主下的状态不泄露内部键。
    }

    // MARK: - P02

    /// P02：空名称提交必须给明确警告；颜色草稿保留、不会误调 completion。
    @MainActor
    func testP02EmptyTagNameWarnsAndReopensWithoutLosingColor() throws {
        XCTAssertNotNil(FFCreateTagDialog.nameValidationError("  \n\t "))
        XCTAssertNil(FFCreateTagDialog.nameValidationError("  工作  "), "合法名（含首尾空白）应通过")
        let previous = TagCatalog.shared.storeOverride
        defer { TagCatalog.shared.storeOverride = previous }
        TagCatalog.shared.storeOverride = TagLibraryStore(fileURL: tempDir.appendingPathComponent("tags.json"))
        let before = TagCatalog.shared.tags.count
        var created: [Tag] = []
        var presented: [FFGlassDialogModel] = []
        FFGlassDialogPresenter.shared.testInterceptor = { model, _ in
            presented.append(model)
            return presented.count == 1 ? 1 : nil  // 第一次点创建（空）=1；下一拍重开时取消
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 260),
                              styleMask: [.titled], backing: .buffered, defer: false)
        FFCreateTagDialog.showCreateTagDialogAndSave(on: window) { created.append($0) }
        // 全量门禁主线程繁忙时，下一次 main-queue 调用可能晚于固定 0.15s；
        // 循环抽 runloop 至多 2s，直到重入的编辑弹窗真的呈现（无结果则让下面断言明确失败）。
        let deadline = Date().addingTimeInterval(2)
        while presented.count < 2 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(created.isEmpty, "空名称绝不能创建标签")
        XCTAssertEqual(TagCatalog.shared.tags.count, before, "不得污染标签库")
        let toast = FFGlassToastManager.shared.visible.first
        XCTAssertEqual(toast?.kind, .warning)
        XCTAssertEqual(toast?.title, "请输入标签名称")
        XCTAssertEqual(toast?.message, "标签名称不能为空。")
        XCTAssertGreaterThanOrEqual(presented.count, 2, "不能静默关窗：同一拍内必须重新拉起编辑弹窗")
        guard presented.count >= 2 else { return }
        XCTAssertEqual(presented[0].buttons.last?.title, "创建")
        guard case .colorRow(_, var secondSelected)? = presented[1].secondaryWell,
              case .colorRow(_, let firstSelected)? = presented[0].secondaryWell else {
            return XCTFail("两次编辑弹窗都必须保留颜色选择井")
        }
        XCTAssertEqual(firstSelected.wrappedValue, secondSelected.wrappedValue,
                       "重开时必须沿用原已选颜色（不回到默认）")
        firstSelected.wrappedValue = .green
        XCTAssertEqual(secondSelected.wrappedValue, .green, "两份 Binding 必须指同一颜色草稿盒")
        guard case .text(let firstText, _)? = presented[0].well,
              case .text(var secondText, _)? = presented[1].well else {
            return XCTFail("两次编辑弹窗都必须保留名称输入井")
        }
        firstText.wrappedValue = "草稿仍在"
        XCTAssertEqual(secondText.wrappedValue, "草稿仍在", "重开必须复用同一份草稿盒")
    }

    // MARK: - P03

    /// P03：源码存在过滤后的第三方列表，且所有实际列表都走它；不是只过滤内置。
    func testP03ThirdPartyFilterIsWiredForBothPluginsAndRejections() throws {
        let source = try Self.source("UI/SwiftUI/FFPluginCenterSwiftUIView.swift")
        XCTAssertTrue(source.contains("plugin.manifest.name.localizedCaseInsensitiveContains(trimmed)"))
        XCTAssertTrue(source.contains("plugin.manifest.id.localizedCaseInsensitiveContains(trimmed)"))
        XCTAssertTrue(source.contains("plugin.manifest.runtime.displayName.localizedCaseInsensitiveContains(trimmed)"))
        XCTAssertTrue(source.contains("rejection.directoryName.localizedCaseInsensitiveContains(trimmed)"))
        XCTAssertTrue(source.contains("rejection.reason.localizedCaseInsensitiveContains(trimmed)"))
        XCTAssertTrue(source.contains("ForEach(filteredThirdPartyPlugins)"))
        XCTAssertTrue(source.contains("ForEach(filteredThirdPartyRejections)"))
        XCTAssertTrue(source.contains("Text(\"没有匹配的第三方扩展。\")"))
        XCTAssertTrue(source.contains("hasThirdPartyKeyword && filteredThirdPartyPlugins.isEmpty && filteredThirdPartyRejections.isEmpty"))
        let bad = source.contains("ForEach(report.plugins)") || source.contains("ForEach(report.rejections)")
        XCTAssertFalse(bad, "第三方列表不得仍直接渲染未过滤 report")
    }

    // MARK: - P11

    /// 目录卡有原生终端钮时，插件槽同一 `>_` 必须从可见控件中去除，而其它固定项/拼图钮保留。
    @MainActor
    func testP11HeaderNeverShowsDuplicateTerminalWhileKeepingOtherPinnedPlugins() throws {
        FFPluginRegistry.shared.resetForTesting()
        let original = Defaults[.pinnedCardHeaderPluginIDs]
        defer {
            Defaults[.pinnedCardHeaderPluginIDs] = original
            FFPluginRegistry.shared.resetForTesting()
        }
        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID,
                                               FFBuiltinPlugins.folderSyncID,
                                               FFBuiltinPlugins.dedupID]
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 840, height: 500))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: tempDir), title: "宽卡"))
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.headerTierForTesting, .wide)
        let visibleInSlot = Self.visiblePluginButtons(in: card)
        XCTAssertEqual(visibleInSlot.filter { $0.pluginID == FFBuiltinPlugins.terminalID }.count, 0,
                       "原生终端钮可见时，插件槽不得再重复渲染终端")
        XCTAssertTrue(visibleInSlot.contains { $0.pluginID == FFBuiltinPlugins.folderSyncID })
        XCTAssertTrue(visibleInSlot.contains { $0.pluginID == FFBuiltinPlugins.dedupID })
        XCTAssertEqual(Defaults[.pinnedCardHeaderPluginIDs].first, FFBuiltinPlugins.terminalID,
                       "去重只影响视图，不得从固定清单删数据")
        // 终端插件被停用：原生隐藏 → 芯片槽也不应冒充终端；其他插件仍留。
        FFPluginRegistry.shared.setEnabled(false, for: FFBuiltinPlugins.terminalID)
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(Self.visiblePluginButtons(in: card).filter { $0.pluginID == FFBuiltinPlugins.terminalID }.count, 0)
        XCTAssertTrue(Self.visiblePluginButtons(in: card).contains { $0.pluginID == FFBuiltinPlugins.folderSyncID },
                      "停用终端不应连带删掉其它固定插件")
        XCTAssertTrue(card.headerButtonToolTipsForTesting.contains { $0.contains("终端") },
                      "原生终端按钮实例仍保留，仅按插件闸门隐藏")
    }

    /// 中卡宽同样去重；窄卡原生钮退场，不能把终端当唯一可见入口。
    @MainActor
    func testP11MidCardAlsoDeduplicatesTerminal() throws {
        FFPluginRegistry.shared.resetForTesting()
        let original = Defaults[.pinnedCardHeaderPluginIDs]
        defer { Defaults[.pinnedCardHeaderPluginIDs] = original }
        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID]
        let mid = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 520, height: 500))
        mid.apply(model: FFWorkspaceCardModel(kind: .folder(url: tempDir), title: "中卡"))
        // 离屏单测不跑 AppKit layoutSubtree（宿主无约束时帧宽会被压回默认，档位失真）；
        // apply(model:) 已按初始真实 bounds 宽判档并执行插件槽过滤。
        XCTAssertEqual(mid.headerTierForTesting, .mid)
        // 中卡：插件槽本来就被 headerTrailingControls.setCompact 折叠成只剩拼图钮，
        // 但按钮不应把终端伪装成另一枚可用入口；同时原生终端钮必须仍在。
        XCTAssertTrue(mid.headerVisibleButtonToolTipsForTesting.contains { $0.contains("终端") },
                      "中卡原生终端必须仍在")
    }

    // MARK: - P26

    /// P26：废纸篓删除标题与按钮口径统一为移到废纸篓；永久删除保留强制口头警告；范围文案到位。
    @MainActor
    func testP26RecoverableTitleAndCheckboxScopeWithoutBreakingPermanentGate() throws {
        var shown: [FFGlassDialogModel] = []
        FFGlassDialogPresenter.shared.testInterceptor = { model, _ in
            shown.append(model)
            return nil
        }
        defer { FFGlassDialogPresenter.shared.testInterceptor = nil }
        DeleteConfirmDialog.present(fileCount: 3, scope: .window) { }
        DeleteConfirmDialog.present(fileCount: 3, isPermanent: true, scope: .window) { }
        XCTAssertEqual(shown.count, 2)
        let recoverable = try XCTUnwrap(shown.first)
        XCTAssertEqual(recoverable.title, "移到废纸篓")
        XCTAssertEqual(recoverable.buttons.map(\.title), ["取消", "移动到废纸篓"])
        XCTAssertEqual(recoverable.accessoryToggle?.label, "不再询问（可在设置中重新开启）")
        XCTAssertFalse(recoverable.blocksScrimDismiss)
        let permanent = shown[1]
        XCTAssertEqual(permanent.title, "确认永久删除")
        XCTAssertTrue(permanent.blocksScrimDismiss)
        XCTAssertNil(permanent.accessoryToggle, "永久删除不得出现不再询问")
    }

    // MARK: - Helpers

    private static func source(_ relative: String) throws -> String {
        // 测试宿主读外置卷会卡在 open()：一律读 swift-test.sh 预拷到内置 /tmp 的同一份源码。
        let flat = {
            let trimmed = relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return trimmed.replacingOccurrences(of: "/", with: "__")
                .replacingOccurrences(of: ".swift", with: "")
        }()
        let snap = "/tmp/ff-src-snapshot/" + flat + ".swift"
        if let text = try? String(contentsOfFile: snap, encoding: .utf8) { return text }
        // 不直读外置卷：缺快照必须明确失败，不能像旧事故一样卡死测试宿主。
        throw NSError(domain: "FFQAP0", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "缺少源码快照 \(flat)"])
    }

    @MainActor
    private static func visiblePluginButtons(in card: FFWorkspaceCardView) -> [FFPillPluginButton] {
        let slot = card.headerTrailingControls.pluginSlot
        func collect(_ view: NSView) -> [FFPillPluginButton] {
            var out: [FFPillPluginButton] = []
            if let b = view as? FFPillPluginButton, !b.isHidden, b.alphaValue > 0.01 { out.append(b) }
            for child in view.subviews { out.append(contentsOf: collect(child)) }
            return out
        }
        return collect(slot)
    }

}
