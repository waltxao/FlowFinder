
import AppKit
import Defaults
import XCTest
@testable import FlowFinder

/// M6 / T08（Plan 08 · 2026-12-05）：四层解耦 + 卡头重塑 + 内建 QA 巡检的定向回归。
///
/// 这一批守的是本轮真机缺陷的根因，不是「代码长什么样」：
/// 每条用例都对应计划 M1–M5 的一个交付物或 B01–B20 的一个已修事故，
/// 任何一条被改回旧写法都会立刻转红。
final class FFPlan08DecouplingAndFixesTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Defaults[.deckTargetColumns] = 2
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
        super.tearDown()
    }

    // MARK: - 基础设施

    /// 读仓库内源码：用于守结构性缺陷（嵌套双滚动、主线程同步比对、开发黑话）。
    ///
    /// 这些缺陷没有可断言的运行时值 —— 双层 ScrollView 与同步 IO 都是形状问题，
    /// 只能对着源码钉。路径由 #filePath 反推，不依赖当前工作目录。
    /// 源码快照读取：测试宿主读**外置卷**上的 .swift 会卡在 open() 或直接读空
    /// （R09 实测 1535s 停在 libsystem_kernel __open）。`scripts/swift-test.sh` 起跑前
    /// 把断言需要的源文件按 `路径 / → __` 压平预拷贝到内置 /tmp，这里优先读内置副本。
    private static let sourceSnapshotDir = "/tmp/ff-src-snapshot"

    /// 去掉注释后的源码（判定「某种写法是否还在」时不能把注释里的旧写法算进去）。
    private func codeText(_ relative: String) -> String {
        var result: [String] = []
        var inBlock = false
        for raw in sourceText(relative).split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            if inBlock {
                if let end = line.range(of: "*/") {
                    line = String(line[end.upperBound...])
                    inBlock = false
                } else {
                    continue
                }
            }
            if let start = line.range(of: "/*") {
                let before = String(line[..<start.lowerBound])
                if line.range(of: "*/", range: start.upperBound..<line.endIndex) == nil { inBlock = true }
                line = before
            }
            if let slashes = line.range(of: "//") { line = String(line[..<slashes.lowerBound]) }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    private func sourceText(_ relative: String) -> String {
        let flat = relative.replacingOccurrences(of: "/", with: "__")
        if let snapshot = try? String(contentsOfFile: Self.sourceSnapshotDir + "/" + flat,
                                      encoding: .utf8), !snapshot.isEmpty {
            return snapshot
        }
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        url.appendPathComponent("FlowFinder/FlowFinder/\(relative)")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    @MainActor
    private func makeController(width: CGFloat = 1440) -> MainWindowController {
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

    private func makeCards(_ count: Int) -> [FFWorkspaceCardModel] {
        (0..<count).map { index in
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/plan08-card-\(index)")),
                                 title: "卡片 \(index)",
                                 subtitle: "\(index * 10) 项")
        }
    }

    private func makeTempDirectory(_ name: String) throws -> String {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-p08-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: path.path) }
        return path.path
    }

    // MARK: - C01 / C02 · L4 原子控件层

    /// C01：圆钮必须是 28pt 正圆、13pt 图标点，且构造时必须带 toolTip。
    /// 单图标按钮没有悬停说明等于没有标签（VoiceOver 与鼠标用户都拿不到语义）。
    func testGlassOrbButtonMetricsAndMandatoryToolTip() {
        XCTAssertEqual(FFGlassOrbButton.Metrics.side, 28, accuracy: 0.01)
        XCTAssertEqual(FFGlassOrbButton.Metrics.glyph, 13, accuracy: 0.01)
        XCTAssertEqual(FFGlassOrbButton.Metrics.radius, 14, accuracy: 0.01)

        let orb = FFGlassOrbButton(icon: .ellipsis, toolTip: "更多操作")
        XCTAssertEqual(orb.toolTip, "更多操作")
        XCTAssertEqual(orb.frame.width, 28, accuracy: 0.01)
        XCTAssertEqual(orb.frame.height, 28, accuracy: 0.01)
    }

    /// C01：降透明回退底色必须按外观动态解析 —— 深色硬编码白底会让圆钮在深色卡上炸出一块白斑。
    func testOrbSurfaceColorFollowsAppearance() throws {
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkColor = FFGlassOrbButton.surfaceColor(for: dark)
        let lightColor = FFGlassOrbButton.surfaceColor(for: light)
        XCTAssertLessThan(darkColor.redComponent, 0.35, "深色回退必须是深底，实测 \(darkColor)")
        XCTAssertGreaterThan(lightColor.redComponent, 0.9, "浅色回退是白底，实测 \(lightColor)")
    }

    /// C02：药丸容器 28pt 高 / 全圆角 / 间距 2 / 左右内边距 4，且只有一个玻璃层。
    func testGlassPillCapsuleMetrics() {
        XCTAssertEqual(FFGlassPillCapsule.Metrics.height, 28, accuracy: 0.01)
        XCTAssertEqual(FFGlassPillCapsule.Metrics.radius, 14, accuracy: 0.01)
        XCTAssertEqual(FFGlassPillCapsule.Metrics.itemSpacing, 2, accuracy: 0.01)
        XCTAssertEqual(FFGlassPillCapsule.Metrics.horizontalInset, 4, accuracy: 0.01)

        let capsule = FFGlassPillCapsule(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        capsule.addIconButton(icon: .ellipsis, toolTip: "更多", target: nil,
                                    action: #selector(NSApplication.terminate(_:)))
        XCTAssertEqual(capsule.itemCountForTesting, 1)
        capsule.removeAllArranged()
        XCTAssertEqual(capsule.itemCountForTesting, 0)
    }

    // MARK: - C03 · 排序与分组菜单合并

    /// C03：一个菜单里同时给排序方式（含升降序）与分组依据，中间必须有一条分隔线。
    /// 旧实现是两枚并列菜单，卡头只有一颗按钮，必然有一个入口永远点不到。
    func testSortAndGroupMenuMergesBothAxes() {
        let menu = FFFolderMenuFactory.makeSortAndGroupMenu(state: FFFolderMenuState(),
                                                            actions: FFFolderMenuActions())
        let titles = menu.items.map(\.title)
        XCTAssertEqual(titles.first, "排序方式", "排序必须是第一组")
        XCTAssertTrue(menu.items.contains(where: { $0.isSeparatorItem }), "排序与分组之间必须有分隔线")
        for option in FFFolderMenuFactory.groupByOptions {
            XCTAssertTrue(titles.contains(option.title), "缺少分组项 \(option.title)")
        }
        let sortMenu = menu.items.first?.submenu
        XCTAssertNotNil(sortMenu, "排序方式必须是子菜单")
        for option in FFFolderMenuFactory.sortOptions {
            XCTAssertTrue(sortMenu?.items.contains(where: { $0.title == option.title }) ?? false,
                          "缺少排序项 \(option.title)")
        }
    }

    /// C03：卡头「更多」菜单必须先挂排序与分组子菜单，再挂刷新与显示开关。
    func testCardMoreMenuStartsWithSortAndGroup() {
        let menu = FFFolderMenuFactory.makeCardMoreMenu(state: FFFolderMenuState(),
                                                        actions: FFFolderMenuActions())
        XCTAssertEqual(menu.items.first?.title, "排序与分组")
        XCTAssertNotNil(menu.items.first?.submenu)
    }

    // MARK: - C04 · 底坞动作目录（Plan 05 R09 第 3 条自审项的永久防线）

    /// C04：移动到必须是右上箭头。改成 folder.badge.plus 会与「新建文件夹」撞形。
    func testDockActionCatalogMoveToUsesUpRightArrow() {
        XCTAssertEqual(FFDockActionCatalog.symbol(for: .moveTo), "arrow.up.right")
        XCTAssertEqual(FFDockActionCatalog.title(for: .moveTo), "移动到…")
        XCTAssertEqual(FFDockActionCatalog.symbol(for: .copy), "square.on.square")
        XCTAssertEqual(FFDockActionCatalog.symbol(for: .rename), "pencil.line")
        for action in FFBottomDockAction.allCases {
            XCTAssertFalse(FFDockActionCatalog.symbol(for: action).isEmpty, "\(action) 缺图标")
            XCTAssertFalse(FFDockActionCatalog.title(for: action).isEmpty, "\(action) 缺文案")
            XCTAssertFalse(FFDockActionCatalog.accessibilityLabel(for: action).isEmpty)
        }
    }

    // MARK: - H01 · 卡头插件槽（上限 3 / 持久化 / 停用即隐藏）

    /// H01：上限 3 条，重复固定必须变成取消固定，清单不得出现重复项。
    func testPinnedPluginSlotCapsAtThreeWithFIFO() {
        let saved = Defaults[.pinnedCardHeaderPluginIDs]
        defer { Defaults[.pinnedCardHeaderPluginIDs] = saved }

        Defaults[.pinnedCardHeaderPluginIDs] = []
        _ = FFCardHeaderPluginSlotStore.togglePin(pluginID: FFBuiltinPlugins.terminalID)
        _ = FFCardHeaderPluginSlotStore.togglePin(pluginID: FFBuiltinPlugins.dedupID)
        _ = FFCardHeaderPluginSlotStore.togglePin(pluginID: FFBuiltinPlugins.folderSyncID)
        XCTAssertEqual(FFCardHeaderPluginSlotStore.pinnedIDs().count, 3)

        _ = FFCardHeaderPluginSlotStore.togglePin(pluginID: FFBuiltinPlugins.dedupID)
        let afterToggleOff = FFCardHeaderPluginSlotStore.pinnedIDs()
        XCTAssertFalse(afterToggleOff.contains(FFBuiltinPlugins.dedupID), "再点一次必须取消固定")
        XCTAssertEqual(Set(afterToggleOff).count, afterToggleOff.count, "清单不得有重复项")
    }

    /// H01：越界 / 未知名 / 重复项一律清洗掉，且空清单回落默认（终端）。
    func testPinnedPluginSlotSanitizesUnknownAndDuplicate() {
        XCTAssertEqual(FFCardHeaderPluginSlotStore.sanitize(["nope", "also-nope"]),
                       FFCardHeaderPluginSlotStore.defaultPinnedIDs,
                       "空清单必须回落默认值")
        let cleaned = FFCardHeaderPluginSlotStore.sanitize([
            FFBuiltinPlugins.terminalID,
            FFBuiltinPlugins.terminalID,
            "unknown-plugin",
            FFBuiltinPlugins.dedupID,
        ])
        XCTAssertEqual(cleaned, [FFBuiltinPlugins.terminalID, FFBuiltinPlugins.dedupID])
    }

    /// H01：药丸内拖拽排序必须真的落盘并能读回。
    func testPinnedPluginReorderPersists() {
        let saved = Defaults[.pinnedCardHeaderPluginIDs]
        defer { Defaults[.pinnedCardHeaderPluginIDs] = saved }

        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID,
                                                FFBuiltinPlugins.dedupID]
        let moved = FFCardHeaderPluginSlotStore.movePinnedPlugin(from: 0, to: 1)
        XCTAssertEqual(moved, [FFBuiltinPlugins.dedupID, FFBuiltinPlugins.terminalID])
        XCTAssertEqual(FFCardHeaderPluginSlotStore.pinnedIDs(),
                       [FFBuiltinPlugins.dedupID, FFBuiltinPlugins.terminalID],
                       "顺序必须持久化（重新读一次仍一致）")
    }

    /// H01：插件被停用后立刻从卡头消失，但固定记录保留 —— 重新启用即回来。
    @MainActor
    func testVisiblePinnedPluginsDropDisabledOnes() {
        let savedPinned = Defaults[.pinnedCardHeaderPluginIDs]
        let savedDisabled = Defaults[.disabledBuiltinPluginIDs]
        defer {
            Defaults[.pinnedCardHeaderPluginIDs] = savedPinned
            Defaults[.disabledBuiltinPluginIDs] = savedDisabled
            FFPluginRegistry.shared.setEnabled(true, for: FFBuiltinPlugins.folderSyncID)
            FFPluginRegistry.shared.installEnabledBuiltins()
        }

        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID,
                                                FFBuiltinPlugins.folderSyncID]
        // 走产品真实开关（会同时刷新 registry 内存态、落盘并广播），
        // 只改 Defaults 再 installEnabledBuiltins 不会把已存在的 item 翻成停用。
        FFPluginRegistry.shared.setEnabled(false, for: FFBuiltinPlugins.folderSyncID)

        XCTAssertEqual(FFCardHeaderPluginSlotStore.pinnedIDs().count, 2, "固定记录必须保留")
        XCTAssertEqual(FFCardHeaderPluginSlotStore.visiblePinnedIDs(),
                       [FFBuiltinPlugins.terminalID],
                       "停用的插件不得出现在卡头")
    }

    // MARK: - H02 / H03 · 药丸槽与右侧按钮簇

    /// H02：窄卡 / 紧凑卡头只留拼图收纳钮，绝不挤压右侧三颗固定圆钮。
    func testPluginPillCollapsesToPuzzleOnly() {
        let saved = Defaults[.pinnedCardHeaderPluginIDs]
        defer { Defaults[.pinnedCardHeaderPluginIDs] = saved }
        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID]

        let slot = FFCardPluginPillSlot(frame: NSRect(x: 0, y: 0, width: 480, height: 28))
        // 必须先按持久化清单装出图标：空药丸的 allSatisfy 恒为真，会把「没装」误判成「已折叠」。
        slot.reloadPinnedPlugins()
        XCTAssertFalse(slot.isCollapsedForTesting, "默认态插件图标可见")
        slot.setCollapsedToPuzzleOnly(true)
        XCTAssertTrue(slot.isCollapsedForTesting, "紧凑态必须折叠成只剩拼图钮")
        slot.setCollapsedToPuzzleOnly(false)
        XCTAssertFalse(slot.isCollapsedForTesting)
    }

    /// H03：standard 装配必须自建 3 颗圆钮，且玻璃只有一层。
    func testTrailingControlsBuildThreeOrbs() {
        let controls = FFCardTrailingControlsView(assembly: .standard)
        XCTAssertEqual(controls.orbCountForTesting, 3, "标准装配必须有 3 颗圆钮")
        XCTAssertNotNil(controls.capsuleBackingViewForTesting.nativeGlassForTesting,
                        "按钮簇必须由一枚原生玻璃胶囊承载")
        XCTAssertTrue(controls.viewModeButton.toolTip?.hasPrefix("切换图标") ?? false)
        XCTAssertTrue(controls.sortAndGroupButton.toolTip?.hasPrefix("排序与分组") ?? false)
        XCTAssertEqual(controls.moreButton.toolTip, "更多操作")
    }

    /// H03：紧凑卡头把插件槽折叠，但右侧圆钮数量不变。
    func testTrailingControlsCompactKeepsThreeOrbs() {
        let saved = Defaults[.pinnedCardHeaderPluginIDs]
        defer { Defaults[.pinnedCardHeaderPluginIDs] = saved }
        Defaults[.pinnedCardHeaderPluginIDs] = [FFBuiltinPlugins.terminalID]

        let controls = FFCardTrailingControlsView(assembly: .standard)
        controls.setCompact(true)
        XCTAssertTrue(controls.isPluginSlotCollapsedForTesting, "紧凑态插件槽折叠")
        XCTAssertEqual(controls.orbCountForTesting, 3, "折叠不得吃掉圆钮")
    }

    // MARK: - W01 / B01 · 槽位字典与卡头动作落点

    /// W01：同一侧挂两张卡时，containerSlot(forCardID:) 必须按渲染容器定位，
    /// 不能按标签归属槽位猜（否则同侧双卡的卡头动作会打到另一张卡上）。
    @MainActor
    func testContainerSlotResolvesByRenderedCards() throws {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        host.cardDeck.configure(cards: makeCards(3), focusedSlot: 0)
        host.cardDeck.layout(in: NSSize(width: 1300, height: 760))

        for card in host.cardDeck.visibleCardViews {
            let cardID = try XCTUnwrap(card.cardIDForTesting)
            let slot = host.containerSlot(forCardID: cardID)
            XCTAssertNotNil(slot, "可见卡必须能解析出容器槽位：\(cardID)")
            XCTAssertEqual(host.cardActionSlot(cardID), slot,
                           "卡头动作与内容定位必须是同一个槽位解析结果")
        }
    }

    /// B01：卡头回调走 cardActionSlot —— 三槽位统一之后不再有 third* 影子变量。
    func testCardHeaderCallbacksUseUnifiedSlotAccessor() {
        let tabs = sourceText("UI/MainWindowController+Tabs.swift")
        XCTAssertFalse(tabs.isEmpty, "必须能读到 MainWindowController+Tabs.swift")
        XCTAssertTrue(tabs.contains("cardActionSlot("), "卡头回调必须统一走 cardActionSlot")
        XCTAssertFalse(tabs.contains("thirdSlotBoundTabID"), "third* 影子变量必须已消灭")
        let paneSlots = sourceText("UI/MainWindowController+PaneSlots.swift")
        XCTAssertTrue(paneSlots.contains("func containerSlot(forCardID"),
                      "唯一容器槽位解析函数必须存在")
    }

    // MARK: - B02 · 露边切卡命中区

    /// B02：左右热区必须声明 panel —— 无声明时命中会回溯成 window，
    /// 按下被翻译成拖窗，于是「看得见、点不动」。
    func testPeekHitViewsDeclarePanelRegion() {
        XCTAssertEqual(FFDeckPeekHitView(side: .left).ffRegion, .panel)
        XCTAssertEqual(FFDeckPeekHitView(side: .right).ffRegion, .panel)
    }

    /// B02（02 专项同步）：露边悬浮圆钮已移除，改守底层纸片深/浅边框提亮按外观动态解析。
    func testPeekOrbSurfaceColorIsNotHardcodedWhite() throws {
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkCard = FFUnderCardView(depth: 1)
        darkCard.appearance = dark
        darkCard.setHovering(true)
        let lightCard = FFUnderCardView(depth: 1)
        lightCard.appearance = light
        lightCard.setHovering(true)

        let darkBorder = try XCTUnwrap(darkCard.layer?.borderColor.flatMap { NSColor(cgColor: $0) })
        let lightBorder = try XCTUnwrap(lightCard.layer?.borderColor.flatMap { NSColor(cgColor: $0) })
        XCTAssertLessThan(darkBorder.alphaComponent, 0.35, "深色悬停边框应克制提亮（0.24 档）")
        XCTAssertGreaterThan(lightBorder.alphaComponent, 0.6, "浅色悬停边框应清晰提亮（0.72 档）")
    }

    // MARK: - B03 · 侧栏独立调宽把手

    /// B03：把手必须声明 panel（否则按下被当成拖窗），且命中面覆盖 14pt。
    @MainActor
    func testSidebarResizeHandleHitTargetsPanel() throws {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()

        let handle = try XCTUnwrap(host.sidebarResizeHandleForQA, "侧栏调宽把手必须已安装")
        XCTAssertEqual(handle.ffRegion, .panel, "把手必须归面板区，否则会拖动整个窗口")
        XCTAssertEqual(FFSidebarResizeHandle.Metrics.hitWidth, 14, accuracy: 0.01)

        let inWindow = handle.convert(handle.bounds, to: nil)
        let center = NSPoint(x: inWindow.midX, y: inWindow.midY)
        XCTAssertTrue(host.isPointOnResizeHandleForQA(center),
                      "把手中心必须命中调宽热区，实测 \(inWindow)")
    }

    // MARK: - B04 · 三卡双中缝

    /// B04 + W9-3.1：3 卡同屏必须有 2 条中缝；拖第 2 条缝经 onSeamDragDelta 派发等宽缩放，
    /// 缩放后全卡严格等宽且底层堆叠卡不得越界。
    @MainActor
    func testThreeCardsExposeTwoSeamsAndKeepUnderCardsInBounds() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        Defaults[.deckTargetColumns] = 3
        defer { Defaults[.deckTargetColumns] = 2 }
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        host.cardDeck.configure(cards: makeCards(5), focusedSlot: 1)
        // 生产路径里 syncDeckCards 会在 configure 之前喂好可渲染白名单；
        // 这里直接 configure 必须同样放行全部卡，否则会沿用 makeController 时
        // 首次 sync 留下的旧白名单（2 张），槽位被无故收窄成双栏。
        host.cardDeck.renderableTrackIndices = Array(0..<5)
        host.cardDeck.targetColumns = 3
        // Plan 10C-R2 · T2.2：三栏门槛改为「卡头中档 450」推导的 1370，
        // 1300pt 舞台只会给 2 栏（每卡 645，卡头中档且更宽 = 正确行为）。
        // 要用 3 栏必须给 ≥1370 的舞台；这里改用 1500（每卡 493，仍在卡头中档）。
        host.cardDeck.layout(in: NSSize(width: 1500, height: 760))

        XCTAssertEqual(host.cardDeck.visibleCardViews.count, 3, "1500pt 舞台必须进三栏")
        XCTAssertEqual(host.cardDeck.seamHandleCountForTesting, 2, "3 卡必须有两个中缝把手")

        let before = host.cardDeck.visibleCardWidthsForTesting
        // W9-3.1（全卡绝对等宽）：拖第 2 条缝（handleIndex == 1）不再做相邻两卡此消彼长，
        // 而是经 onSeamDragDelta 上抛 (handleIndex, deltaX) 由宿主按 Δx / k 同步缩窗。
        // 这里拦截回调并按等价缩窗后的舞台宽（1500 - 60 = 1440）重排，避免受测试机屏幕宽钳制。
        var capturedSeamDrag: (handleIndex: Int, deltaX: CGFloat)?
        let originalHandler = host.cardDeck.onSeamDragDelta
        defer { host.cardDeck.onSeamDragDelta = originalHandler }
        host.cardDeck.onSeamDragDelta = { handleIndex, deltaX in
            capturedSeamDrag = (handleIndex, deltaX)
        }
        host.cardDeck.simulateSecondSeamDragForTesting(delta: -40)
        XCTAssertEqual(capturedSeamDrag?.handleIndex, 1, "第 2 条缝拖动必须派发 handleIndex == 1")
        XCTAssertEqual(capturedSeamDrag?.deltaX ?? 0, -40, accuracy: 0.01, "必须原样派发 deltaX == -40")

        host.cardDeck.layout(in: NSSize(width: 1440, height: 760))
        let after = host.cardDeck.visibleCardWidthsForTesting
        guard before.count == 3, after.count == 3 else {
            return XCTFail("三栏宽度数组不足 3 项：before=\(before.count) after=\(after.count)")
        }
        XCTAssertLessThan(after[0], before[0], "等宽缩窗后第 1 张卡必须同步变窄")
        XCTAssertLessThan(after[1], before[1], "等宽缩窗后第 2 张卡必须同步变窄")
        XCTAssertLessThan(after[2], before[2], "等宽缩窗后第 3 张卡必须同步变窄")
        XCTAssertEqual(after[0], after[1], accuracy: 0.5, "W9-3.1：三栏必须严格等宽")
        XCTAssertEqual(after[1], after[2], accuracy: 0.5, "W9-3.1：三栏必须严格等宽")
        XCTAssertTrue(host.cardDeck.underCardsWithinForegroundForQA,
                      "底层堆叠卡必须收敛在最外侧前景卡边界内，不得捅进中缝")
    }

    /// B04 + Plan 10B · T5：中缝把手宽度仍等于中缝宽度（既有断言），热区另行外扩；
    /// T5 起视觉拉杆 4×44，把手**贯穿整条卡片缝**（不再只占中间 48pt）。
    func testSeamHandleKeepsLayoutWidthButWidensHitArea() {
        XCTAssertEqual(FFDeckLayoutMath.handleWidth, 10, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.width, 4, accuracy: 0.01, "视觉微条 3 → 4")
        XCTAssertEqual(FFDeckSeamMetrics.height, 44, accuracy: 0.01,
                       "Plan 10B · T5：视觉拉杆 4pt × 44pt")
        XCTAssertEqual(FFDeckSeamMetrics.hitWidth, 16, accuracy: 0.01,
                       "Plan 10B · T5：命中面 16pt（居中覆盖 10pt 中缝，两侧各借 3pt）")
        XCTAssertGreaterThan(FFDeckSeamMetrics.hitWidth, FFDeckLayoutMath.handleWidth,
                             "命中面必须宽于视觉微条，否则细条根本抓不住")
        XCTAssertEqual(FFDeckSeamMetrics.verticalInset, 16, accuracy: 0.01,
                       "Plan 10B · T5：把手上下各留 16pt 避让圆角与窗缘")
    }

    // MARK: - B05 · 侧栏点击在任何焦点卡下都必须真的打开目录

    /// B05：焦点是工具卡（设置）时点侧栏目录，必须先切出一张目录卡 —— 旧实现只改隐藏
    /// 的 PaneViewModel，屏幕毫无变化（用户原话「点了毫无反应」）。
    @MainActor
    func testSidebarClickOpensFolderCardWhileToolCardFocused() throws {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(host.openToolTab(.settings))
        host.relayoutCardDeck()
        XCTAssertEqual(host.focusedCardContent()?.toolID, .settings,
                       "前置条件：焦点必须停在设置卡上")

        let target = try makeTempDirectory("sidebar")
        let entry = FileEntry(path: target, name: "target", isDirectory: true, isFile: false)
        NotificationCenter.default.post(name: .sidebarDidSelectDirectory,
                                        object: host.sidebarView,
                                        userInfo: ["entry": entry])

        XCTAssertEqual(host.focusedCardContent()?.isFiles, true,
                       "点侧栏后焦点必须回到目录卡，实测 \(String(describing: host.focusedCardContent()))")
        let focused = try XCTUnwrap(host.cardDeck.focusedCardIDForQA)
        let slot = try XCTUnwrap(host.focusedFolderNavigationSlot())
        XCTAssertEqual(host.boundTabID(slot: slot), focused)
        XCTAssertEqual(host.tabSession(for: focused)?.state.path, target)
        XCTAssertEqual(host.viewModel(slot: slot).state.path, target)
    }

    /// B05：焦点是工具卡时侧栏不得继续高亮上一张目录卡的路径（真机 a8798f4a 的紫高亮残留）。
    @MainActor
    func testSidebarHighlightClearsWhenToolCardFocused() {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(host.openToolTab(.settings))
        host.relayoutCardDeck()
        host.syncSidebarFocus()
        XCTAssertNil(host.sidebarView.focusPathForTesting,
                     "工具卡聚焦时侧栏高亮必须清空")
    }

    // MARK: - B06 / B07 · 底坞展开态与卡片边缘

    /// B06：展开态「显示更多…」必须在 ScrollView 内部（在外面会把主体区挤矮、
    /// 6 字段 + 标签 + 注释被拦腰切半），底部呼吸带 16pt。
    func testInspectorShowMoreLivesInsideScrollView() {
        XCTAssertEqual(FFBottomDockInspectorMetrics.expandedBottomBreath, 16, accuracy: 0.01)
        XCTAssertGreaterThan(FFBottomDockInspectorMetrics.expandedBottomBreath,
                             FFBottomDockInspectorMetrics.bottomFadeHeight,
                             "呼吸带必须高于旧渐隐高度，否则最后一行还是压圆角")

        let source = sourceText("UI/SwiftUI/BottomDock/FFBottomDockInspectorView.swift")
        guard let scroll = source.range(of: "ScrollView(.vertical)"),
              let more = source.range(of: "showMoreButton\n") else {
            return XCTFail("读不到 ScrollView / showMoreButton 锚点")
        }
        XCTAssertLessThan(source.distance(from: source.startIndex, to: scroll.lowerBound),
                          source.distance(from: source.startIndex, to: more.lowerBound),
                          "showMoreButton 必须排在 ScrollView 之后（即位于其内部）")
    }

    /// B06：展开卡是单一清透实底（0.94），不再叠 tint 玻璃 + 外置实底 + 底部渐隐三层，
    /// 否则玻璃折射透镜会在四个圆角折出 4 块灰斑。
    func testExpandedCardUsesSingleSolidSurface() {
        XCTAssertEqual(FFUnifiedDockSurface.expandedSurfaceAlpha, 0.94, accuracy: 0.001)
        let light = FFUnifiedDockSurface.expandedSurfaceColor(isDark: false)
        XCTAssertEqual(light.alphaComponent, 0.94, accuracy: 0.001)
        XCTAssertEqual(light.redComponent, 1.0, accuracy: 0.01, "浅色展开卡必须是清亮纯白")
        let dark = FFUnifiedDockSurface.expandedSurfaceColor(isDark: true)
        XCTAssertLessThan(dark.redComponent, 0.2, "深色展开卡必须是深底")

        let source = sourceText("UI/SwiftUI/BottomDock/FFWindowDockView.swift")
        XCTAssertFalse(source.contains("bottomFadeGradient"),
                       "展开卡不得再叠底部渐隐遮罩（会在卡底反射出灰带）")
    }

    /// B06 → **Plan 10B · T1 反转**：药丸不再需要高实底承载投影。
    ///
    /// 旧口径（B06）是「shadow 挂在透明玻璃上等于没有影，所以垫一层 68% 实底」。
    /// T1 的结论相反：那层实底会把原生玻璃的折射与边缘高光**整片盖死**（真机读作
    /// 「一块磨砂白片」），而单层克制阴影（radius 8 / y 4）本身在玻璃上就是可见的。
    /// 因此本条改为**反向锁定**：`.dockBacking(` 必须彻底消失。
    func testDockPillsNoLongerUseSolidBacking() {
        // Wave 1：`dockBackingColor` 随卡内底坞一起删除；这里只保留「绝不再垫实底」的判据。

        let source = codeText("UI/SwiftUI/BottomDock/FFWindowDockView.swift")
        XCTAssertFalse(source.contains("dockBacking(Capsule"),
                       "Plan 10B · T1：药丸不得再垫 .dockBacking(（会盖死原生玻璃）")
        XCTAssertFalse(source.contains(".dockBacking("),
                       "Plan 10B · T1：全仓 .dockBacking( 零容忍")
        // Plan 10C-R2 · A1：自绘柔影也已整体删除 —— 底坞改由单个 `GlassEffectContainer`
        // 里的原生 `.glassEffect(.regular.interactive())` 承担光学层次，不再自绘任何投影。
        XCTAssertFalse(source.contains(".dockShadow("),
                       "Plan 10C-R2：自绘 dockShadow 必须删除（改走原生玻璃）")
        XCTAssertTrue(source.contains("GlassEffectContainer("),
                      "底坞必须用 GlassEffectContainer 承载玻璃")
    }

    /// B07：底层卡的 1pt 直线高光必须退役（压在 14pt 圆角上会穿出圆角切出白边）。
    func testUnderCardTopLineIsRetired() {
        let under = FFUnderCardView(depth: 1)
        XCTAssertTrue(under.topHighlightForTesting.isHidden, "底层卡直线高光必须隐藏")
        XCTAssertEqual(under.topHighlightForTesting.layer?.backgroundColor, NSColor.clear.cgColor)

        var traits = FFCardOptics.Traits()
        traits.isDark = true
        traits.isFocused = true
        let stops = FFCardOptics.rimStops(traits)
        XCTAssertLessThanOrEqual(stops[0].1.alphaComponent, 0.08,
                                 "深色顶部内描边必须 ≤ 0.08，实测 \(stops[0].1.alphaComponent)")
    }

    // MARK: - B08 / B09 · 特殊卡窄宽与材质

    /// B08：设置卡的两栏断点（Plan 09.4 · P0-6 起 560pt），且不得再出现 Form ——
    /// ScrollView 套 Form 是嵌套双滚动，会把右缘整条裁掉。
    func testSettingsCardDropsNestedFormScroll() {
        XCTAssertEqual(FFSettingsCardSwiftUIView.compactWidthThreshold, 560, accuracy: 0.01)
        // 判「写法是否还在」必须看真代码：注释里留着「撤掉 Form / 卡片最小宽度」的说明文字。
        let source = codeText("UI/SwiftUI/FFSettingsCardSwiftUIView.swift")
        XCTAssertFalse(source.contains("Form {"), "设置卡不得再有 Form（嵌套双滚动）")
        XCTAssertFalse(source.contains(".formStyle(.grouped)"))
        XCTAssertTrue(source.contains("settingsGroup("), "分组必须走统一子卡容器")
        XCTAssertFalse(source.contains("卡片最小宽度"), "调试文案必须已撤掉")
    }

    /// B09 → Wave 1：展开卡描边必须随主题分档，不得两态同色。
    ///
    /// `dockBackingColor` 已随卡内底坞物理删除（底坞不再垫实底），
    /// 这条只保留「展开卡语义描边」这一半，并补上实度表面的分档判据。
    func testExpandedSurfaceAndEdgeStayThemeAware() {
        XCTAssertGreaterThan(FFUnifiedDockSurface.expandedEdgeColor(isDark: true).alphaComponent,
                             0.05, "深色展开卡需要白描边定界")
        XCTAssertLessThan(FFUnifiedDockSurface.expandedEdgeColor(isDark: false).redComponent,
                          0.2, "浅色展开卡用暗环，不是白圈")
        // 展开卡是内容面板层：高实度语义表面，绝不是玻璃。
        XCTAssertGreaterThanOrEqual(FFUnifiedDockSurface.expandedSurfaceAlpha, 0.9,
                                    "展开卡实度必须 >= 0.9（否则列表文字透上来）")
    }

    // MARK: - B10 · 标签管理浅色隐身

    /// B10：标签行子卡必须按外观解析 —— 旧实现硬编码 white 0.045，浅色下白底叠白底 100% 隐身。
    func testTagManagerCellSubcardFollowsAppearance() throws {
        let cell = FFTagManagerCellView()
        cell.appearance = try XCTUnwrap(NSAppearance(named: .aqua))
        cell.viewDidChangeEffectiveAppearance()
        let light = NSColor(cgColor: cell.subcardBackgroundForTesting ?? NSColor.clear.cgColor)
        cell.appearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        cell.viewDidChangeEffectiveAppearance()
        let dark = NSColor(cgColor: cell.subcardBackgroundForTesting ?? NSColor.clear.cgColor)

        let lightAlpha = light?.alphaComponent ?? 0
        let darkAlpha = dark?.alphaComponent ?? 0
        XCTAssertGreaterThan(lightAlpha, 0.6, "浅色子卡必须是可见的清亮白，实测 alpha \(lightAlpha)")
        XCTAssertLessThan(darkAlpha, 0.3, "深色子卡是轻提亮，实测 alpha \(darkAlpha)")

        let source = sourceText("UI/FFTagManagerPage.swift")
        XCTAssertFalse(source.contains("_kMDItemUserTags"),
                       "底层技术键名不得再出现在用户界面")
    }

    // MARK: - B11 · 用户可见文案

    /// B11：全仓用户可见字符串不得再出现开发黑话与内部常量。
    func testUserFacingCopyHasNoDeveloperSlang() {
        let files = [
            "UI/SwiftUI/FFNewCardStartSwiftUIView.swift",
            "UI/SwiftUI/FFTopBarSearchDropdownSwiftUIView.swift",
            "UI/SwiftUI/BottomDock/FFWindowDockView.swift",
            "UI/SwiftUI/FFFolderSyncSwiftUIView.swift",
            "UI/FFTagManagerPage.swift",
        ]
        let banned = ["升格", "预演", "槽位", "_kMDItemUserTags", "卡片最小宽度"]
        for file in files {
            let source = sourceText(file)
            XCTAssertFalse(source.isEmpty, "读不到 \(file)")
            for line in source.split(separator: "\n") where line.contains("\"") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                for word in banned where line.contains(word) {
                    XCTFail("\(file) 仍有用户可见黑话「\(word)」：\(trimmed)")
                }
            }
        }
    }

    // MARK: - B17 · 查重卡手动勾选不得被策略覆盖

    /// B17：body 每次重绘都会新建模型；只要新建模型不重新 apply 策略，
    /// 用户手动勾掉的保留项就能活下来（旧实现在计算属性里 apply，直接抹掉用户操作）。
    func testDedupModelInitDoesNotOverrideManualToggle() {
        let copies = [
            FFDedupCopyModel(id: "new", path: "/tmp/new.txt", modifiedText: "2026-12-02 10:00", isKept: true),
            FFDedupCopyModel(id: "old", path: "/tmp/old.txt", modifiedText: "2025-01-01 09:00", isKept: false),
        ]
        let group = FFDedupGroupModel(id: "g1", title: "dup.txt", hashText: "abc",
                                      sizeBytes: 1024, copies: copies)
        let model = FFDedupCardModel(groups: [group])

        XCTAssertTrue(model.toggleCopy(groupID: "g1", copyID: "old"))
        XCTAssertTrue(model.toggleCopy(groupID: "g1", copyID: "new"))
        let manual = model.groups[0].copies
        XCTAssertEqual(manual.first(where: { $0.id == "old" })?.isKept, true)
        XCTAssertEqual(manual.first(where: { $0.id == "new" })?.isKept, false)

        let rebuilt = FFDedupCardModel(groups: model.groups)
        XCTAssertEqual(rebuilt.groups[0].copies.first(where: { $0.id == "old" })?.isKept, true,
                       "重建模型不得覆盖用户手动勾选")
        XCTAssertEqual(rebuilt.groups[0].copies.first(where: { $0.id == "new" })?.isKept, false)

        rebuilt.apply(strategy: .keepNewest)
        XCTAssertEqual(rebuilt.groups[0].copies.first(where: { $0.id == "new" })?.isKept, true,
                       "用户主动切换策略时仍需生效")
    }

    // MARK: - B18 · 搜索结果双击

    /// B18：焦点是搜索卡时双击结果，必须切出／新开一张目录卡并停在目标目录。
    @MainActor
    func testOpenSearchResultSwitchesToFolderCard() throws {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()

        let directory = try makeTempDirectory("search")
        XCTAssertTrue(host.openSearchCard(query: "hit", scopePath: nil))
        host.relayoutCardDeck()
        XCTAssertEqual(host.focusedCardContent()?.isSearch, true, "前置条件：焦点在搜索卡")

        let item = FFSearchItem(path: directory, name: "hitdir", size: 0, modified: 0, isDirectory: true)
        host.openSearchResult(item)

        XCTAssertEqual(host.focusedCardContent()?.isFiles, true,
                       "双击结果后焦点必须回到目录卡")
        XCTAssertEqual(host.viewModel(for: host.activePane).state.path, directory)
    }

    // MARK: - B19 · 目录同步不得卡死主线程

    /// B19：比对必须派到后台任务并带代次防重入；禁用态不得再用白字叠 45% 强调色。
    ///
    /// Wave 1：同步卡的动作已移交窗口级底坞（卡内底栏删除），因此「执行同步」按钮的
    /// 禁用态判据改读底坞视图，而比对逻辑仍留在卡片本体上。
    func testFolderSyncCompareRunsOffMainThread() {
        let source = sourceText("UI/SwiftUI/FFFolderSyncSwiftUIView.swift")
        XCTAssertTrue(source.contains("Task.detached(priority: .userInitiated)"),
                      "比对必须下后台，否则大目录会冻结主线程")
        XCTAssertTrue(source.contains("compareGeneration"), "必须有代次防重入")
        let dock = sourceText("UI/SwiftUI/BottomDock/FFWindowDockSpecialCards.swift")
        XCTAssertFalse(dock.contains(".opacity(0.45)"),
                       "禁用态不得再用 45% 强调色（白字对比度约 1.2:1）")
        XCTAssertTrue(dock.contains("Color.primary.opacity(0.08)"),
                      "禁用态必须是浅灰底 + 次要文字")
    }

    // MARK: - B20 · 卡片总览搜索

    /// B20：总览搜索框必须真的过滤磁贴（旧实现只把 control 加进视图树，打字毫无反应）。
    ///
    /// Plan 10A · T6：旧 AppKit 总览（`FFCardOverviewOverlayView`）已物理删除，
    /// 过滤语义迁移到 `FFCardOverviewSwiftUIView.filteredTiles(_:query:)` —— **断言逐字保留**，
    /// 只是不再需要实例化一个 NSView 才能验证「打字真的会过滤」。
    @MainActor
    func testOverviewSearchFiltersTiles() {
        let tiles = [
            FFCardOverviewSwiftUIView.Tile(id: UUID(), title: "Alpha", subtitle: "/tmp/alpha"),
            FFCardOverviewSwiftUIView.Tile(id: UUID(), title: "Beta", subtitle: "/tmp/beta"),
        ]
        XCTAssertEqual(FFCardOverviewSwiftUIView.filteredTiles(tiles, query: "").count, 2)

        XCTAssertEqual(FFCardOverviewSwiftUIView.filteredTiles(tiles, query: "bet").count, 1,
                       "搜索必须实时过滤磁贴")
        XCTAssertEqual(FFCardOverviewSwiftUIView.filteredTiles(tiles, query: "ALPHA").count, 1,
                       "过滤必须大小写不敏感")
        XCTAssertEqual(FFCardOverviewSwiftUIView.filteredTiles(tiles, query: "").count, 2,
                       "清空必须还原全部")
    }

    // MARK: - Q01 · 内建 QA 巡检入口

    /// Q01：--qa-tour 必须能被解析，且 --qa-output 能指定产物目录（默认落 /tmp）。
    func testQATourArgumentParsing() {
        XCTAssertTrue(FFQATourRunner.shouldRun(arguments: ["FlowFinder", "--qa-tour"]))
        XCTAssertFalse(FFQATourRunner.shouldRun(arguments: ["FlowFinder"]))

        let custom = FFQATourRunner.options(from: ["FlowFinder", "--qa-tour",
                                                   "--qa-output", "/tmp/plan08-qa"])
        XCTAssertEqual(custom.outputDirectory, "/tmp/plan08-qa")
        XCTAssertEqual(custom.sandboxDirectory, "/tmp/ff-qa-tour-sandbox")

        let fallback = FFQATourRunner.options(from: ["FlowFinder", "--qa-tour"])
        XCTAssertEqual(fallback.outputDirectory, "/tmp/ff-qa-tour-output")
    }
}
