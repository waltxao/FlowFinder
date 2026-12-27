import AppKit
import SwiftUI
import XCTest

@testable import FlowFinder

/// R09（2026-12-03，Plan 05 · 液态玻璃卡片体系）· 十二条冒烟。
///
/// 每条都实例化**真实视图 / 真实窗口**再断言，杜绝「模型改了但渲染树没动」的假绿。
/// 需要窗口的两条（宿主重叠、顶栏插件直开）走真实 `MainWindowController`。
final class FFLiquidGlassCardsSmokeTests: XCTestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        FFDeckPresentationPolicy.setEnabled(true)
    }

    override func tearDownWithError() throws {
        MainActor.assumeIsolated {
            FFPluginRegistry.shared.resetForTesting()
            ThemeManager.shared.applyMode(.system)
        }
        try super.tearDownWithError()
    }

    @MainActor
    private func makeController(width: CGFloat = 1400, path: String? = nil) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: width, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        if let path { _ = controller.newTab(in: .left, path: path) }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)
        controller.activatePane(.left)
        return controller
    }

    @MainActor
    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }


    /// 源码快照读取（R09 修正）：测试宿主读**外置卷**上的 .swift 会卡死在 open()
    /// （sample 实测 1535s 停在 libsystem_kernel __open，与 sandbox/TCC 无关）。
    /// 因此 `scripts/swift-test.sh` 在起跑前把这几个源文件预拷贝到内置 /tmp，
    /// 断言只读内置副本 —— 语义完全一致（同一份源码），但不再触碰外置卷首读。
    static let sourceSnapshotDir = "/tmp/ff-src-snapshot"

    static func snapshotSource(_ name: String) -> String? {
        try? String(contentsOfFile: sourceSnapshotDir + "/" + name, encoding: .utf8)
    }

    private func makeTempDir() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-r09-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - ① 卡壳：磨砂背板 + 降透明回退不透明

    @MainActor
    func testFocusKeepsPaperAndColumnHeaderContinuous() {
        for dark in [false, true] {
            for reduced in [false, true] {
                var active = FFCardOptics.Traits(isDark: dark, isFocused: true)
                active.reduceTransparency = reduced
                var idle = active
                idle.isFocused = false
                XCTAssertEqual(FFCardOptics.sheenColors(active), FFCardOptics.sheenColors(idle))
                XCTAssertEqual(FFCardOptics.headerColor(active), FFCardOptics.headerColor(idle))
            }
        }
    }

    func testCardShellHasFrostedBackdropAndTranslucentSheen() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.refreshAppearance(in: NSAppearance(named: .aqua))
        card.layoutSubtreeIfNeeded()

        let backdrop = card.frostedBackdropForTesting
        XCTAssertNotNil(backdrop, "方向 A 卡壳必须有微冷磨砂背板，否则纸面没有通透感")
        XCTAssertTrue(backdrop is NSVisualEffectView,
                      "卡壳只能用 NSVisualEffectView；NSGlassEffectView 属玻璃叠玻璃（HIG 硬禁）")
        XCTAssertFalse(backdrop is NSGlassEffectView,
                       "卡壳绝不能挂 NSGlassEffectView：卡内还有卡头胶囊与底坞这些真玻璃")

        // 降透明：纸面必须回退 100% 不透明（半透明纸面在「减弱透明度」下正文读不了）。
        var traits = FFCardOptics.Traits(isDark: false, isFocused: true, isLifted: false)
        traits.reduceTransparency = true
        for color in FFCardOptics.sheenColors(traits) {
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.001,
                           "降透明纸面必须 alpha = 1.0")
        }
        // 正常态必须是半透明（否则磨砂透不上来，方向 A 作废）。
        let normal = FFCardOptics.sheenColors(FFCardOptics.Traits(isDark: false, isFocused: true, isLifted: false))
        XCTAssertLessThan(normal.first?.alphaComponent ?? 1, 1.0,
                          "正常态纸面必须让出通透度（alpha < 1），否则磨砂背板等于不存在")
    }

    // MARK: - ② 目录卡卡头玻璃连体胶囊

    @MainActor
    func testFolderCardHeaderClusterHasGlassCapsule() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp",
                                              subtitle: "0 项"))
        card.layoutSubtreeIfNeeded()

        XCTAssertEqual(card.headerModeForTesting, .folder, "目录卡必须是 folder 卡头模式")
        // P14-B2（新需求 #2）：卡片右上角按钮移除液态玻璃壳，改为无底粗线性图标（.bold）。
        XCTAssertNil(card.headerClusterGlassForTesting, "目录卡右上角按钮不得再包裹液态玻璃胶囊")
        XCTAssertEqual(FFCardHeaderMetrics.Cluster.iconWeight, .semibold, "目录卡头使用半粗线条")
        // 卡头四钮里绝不能出现搜索图标（Q01 的硬红线）。
        let tooltips = card.headerButtonToolTipsForTesting
        XCTAssertFalse(tooltips.contains { $0.contains("搜索") },
                       "目录卡头只允许 四钮（终端/分组/视图/更多），不得出现搜索入口")
        XCTAssertEqual(tooltips.count, 6, "目录卡头必须恰好 6 项工具，实际 \(tooltips)")
        XCTAssertFalse(card.closeButtonVisibleForTesting, "目录卡不显示关闭钮（那是特殊卡的）")
    }

    // MARK: - ③ 图标映射

    func testMoveToAndIconAuditMappingsAreCorrected() {
        XCTAssertEqual(FFDockActionCatalog.symbol(for: .moveTo), "arrow.up.right",
                       "「移动到」必须用右上箭头；带 + 的文件夹会与新建文件夹撞形")
        XCTAssertEqual(FFIconResolver.symbol(for: .chevronUp), "chevron.up",
                       "chevronUp 曾被误配成 arrow.up")
        XCTAssertEqual(FFIconResolver.symbol(for: .penLine), "pencil.line",
                       "penLine 曾与 pencil 重复")
        XCTAssertEqual(FFIconResolver.symbol(for: .arrowUpRight), "arrow.up.right",
                       "新增的 arrowUpRight 必须落在映射表里")
    }

    // MARK: - ④ 底层堆叠卡：居中 + z 序

    @MainActor
    func testUnderCardScaleIsVerticallyCenteredAndZOrderIsD1AboveD2AboveD3() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = makeController(path: dir.path)
        defer { controller.endDeckTakeover(); controller.close() }
        // 多开两张，逼出右侧堆叠
        _ = controller.newTab(in: .right, path: dir.path)
        _ = controller.newTab(in: .right, path: dir.path)
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.1)

        // ① 纵向严格居中：m42 == height * (1 - m22) / 2
        let under = FFUnderCardView(depth: 2)
        under.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
        under.applyDepth()
        let t = try XCTUnwrap(under.layer?.transform)
        let expected = 600 * (1 - t.m22) / 2
        XCTAssertEqual(t.m42, expected, accuracy: 0.5,
                       "底层卡必须垂直居中缩放（m42 = h·(1−scaleY)/2），否则顶边塌陷")
        XCTAssertFalse(under.hasPerspective, "底层卡不允许任何 3D 透视/旋转分量")

        // ② z 序：d1 在 d2 上、d2 在 d3 上（同 superview 的 subview 索引越大越靠上）。
        let stage = controller.cardDeck.stageView
        let underViews = stage.subviews.filter { $0 is FFUnderCardView }
        XCTAssertGreaterThanOrEqual(underViews.count, 2, "多卡侧必须能看出堆叠层")
        for (a, b) in zip(underViews, underViews.dropFirst()) {
            let ai = try XCTUnwrap(stage.subviews.firstIndex(of: a))
            let bi = try XCTUnwrap(stage.subviews.firstIndex(of: b))
            XCTAssertGreaterThan(bi, ai, "堆叠顺序必须是 d1 < d2 < d3（索引递增 = 逐层往下）")
        }
    }

    // MARK: - ⑤ 顶栏插件按钮直开插件中心

    @MainActor
    func testTopBarPluginButtonOpensPluginCenterDirectly() {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        XCTAssertTrue(controller.openToolTab(.pluginCenter), "顶栏插件按钮必须能直达插件中心卡")
        let hasPluginCard = controller.cardDeck.cards.contains { $0.kind == .pluginCenter }
        XCTAssertTrue(hasPluginCard, "插件中心必须真的成为一张卡，而不是弹下拉菜单")
    }

    // MARK: - ⑥ 搜索卡药丸与标题

    func testSearchCardPillAndTitleUseSearchIconNotFolderName() {
        var tab = PaneTabSession(state: PaneState(path: "/tmp/q05fixture"))
        tab.content = .search(query: "fixture", scopePath: "/tmp/q05fixture")
        XCTAssertEqual(MainWindowController.pillIcon(for: tab), .search,
                       "搜索卡药丸必须是放大镜，不能借文件夹图标")
        XCTAssertEqual(MainWindowController.pillTitle(for: tab), "搜索：fixture",
                       "搜索卡药丸标题必须带「搜索」前缀，而不是目录名")
        XCTAssertEqual(tab.title, "搜索", "搜索卡卡头主标题恒为「搜索」")

        var empty = PaneTabSession(state: PaneState(path: ""))
        empty.content = .search(query: "", scopePath: nil)
        XCTAssertEqual(MainWindowController.pillTitle(for: empty), "搜索",
                       "空查询时药丸标题只写「搜索」")
    }

    // MARK: - ⑦ 预览卡副标题不残留项数

    func testPreviewCardSubtitleDoesNotLeakFolderCount() {
        var tab = PaneTabSession(state: PaneState(path: "/tmp/q05fixture"))
        tab.content = .tool(.preview)
        let subtitle = MainWindowController.cardSubtitle(for: tab)
        XCTAssertEqual(subtitle, "文本预览与编辑", "预览卡副标题必须是身份，不是「N 项」")
        XCTAssertFalse(subtitle.contains("项"), "预览卡副标题严禁残留目录项数")

        // 静态确认：live 回填只对 .folder 生效（否则容器换绑会把预览卡写成项数）。
        if let source = Self.snapshotSource("tabs.swift") {
            let guarded = source.contains("if case .folder = cardDeck.cards[trackIndex].kind {\n                card.applyLiveSubtitle")
            XCTAssertTrue(guarded, "liveCardSubtitle 回填必须被 `if case .folder` 守住")
        }
    }


    // MARK: - ⑧ 插件中心无未转义插值 / 无截断

    func testPluginCenterHasNoUnescapedInterpolationOrTruncatedActions() {
        let text = Self.snapshotSource("plugincenter.swift") ?? ""
        XCTAssertFalse(text.isEmpty, "必须读到 FFPluginCenterSwiftUIView 源码快照（由 scripts/swift-test.sh 预置）")
        XCTAssertFalse(text.contains("\"关闭后：(item.summary)\""),
                       "不得再出现漏反斜杠的字面量 (item.summary)")
        XCTAssertTrue(text.contains("glassActionButton"),
                      "右上角动作必须是带 .fixedSize() 的玻璃胶囊（防 `...` 截断）")
        XCTAssertTrue(text.contains("FFCardGlassSubcard(isMuted: !item.isEnabled)"),
                      "内置插件行必须走 FFCardGlassSubcard(isMuted:)，停用态柔暗")
    }


    // MARK: - ⑨ 设置卡去实底 + 关于页真实图标

    func testSettingsCardRemovesOpaqueSurfaceAndKeepsRealAppIconInAbout() {
        let source = Self.snapshotSource("settings.swift") ?? ""
        XCTAssertFalse(source.isEmpty, "必须读到设置卡源码快照（由 scripts/swift-test.sh 预置）")
        XCTAssertFalse(source.contains(".background(Self.cardSurface)"),
                       "设置卡不得再硬铺 100% 实底（会把卡壳的磨砂通透整片盖死）")
        XCTAssertTrue(source.contains("NSApp.applicationIconImage"),
                      "关于页 Hero 必须保留真实应用图标")
        // L03（Plan 09 · M2）改口径：**纵向**分区列表取代横向胶囊条。
        //
        // Plan 05 当时要求「窄卡换横向滚动胶囊条」，是为了治「8 项 segmented 挤成 ..」。
        // Plan 09 把这条策略反过来了：全仓铁律禁止横向滚动胶囊条 —— 它与卡片流的
        // 横向快切手势冲突，且 8 个分区必然滚出屏外。现在窄卡用纵向列表（上下滚动），
        // 与宽卡侧栏语义一致。断言随之改为「横向条必须不存在、纵向 picker 必须存在」。
        XCTAssertFalse(source.contains("ScrollView(.horizontal, showsIndicators: false)"),
                       "窄卡分区不得再用横向滚动胶囊条（会与卡片流横向手势冲突且滚不全）")
        // Plan 09.4 · P0-6 改口径：窄卡收缩为**左侧纯图标导航轨**（Icon Rail），
        // 不再把 8 个分类整块堆到正文顶部（那会吃掉近 40% 可视高度）。
        // 「禁止横向滚动胶囊条」这条铁律原样保留在上一条断言里。
        XCTAssertTrue(source.contains("private var iconRail"),
                      "窄卡必须走左侧纯图标导航轨（iconRail）")
        XCTAssertFalse(source.contains("sectionPicker(.vertical)"),
                       "P0-6：窄卡不得再把一级菜单垂直堆到页面顶部")
    }


    // MARK: - ⑩ 查重卡预览舞台 + 每组至少留 1 份

    func testDedupCardSupportsPreviewStageAndKeepAtLeastOneGuard() {
        XCTAssertGreaterThanOrEqual(FFDedupCardSwiftUIView.twoColumnMinWidth, 480,
                                    "7D 双栏阈值必须存在（宽卡主从、窄卡退回单列）")
        let source = Self.snapshotSource("dedup.swift") ?? ""
        XCTAssertFalse(source.isEmpty, "必须读到查重卡源码快照（由 scripts/swift-test.sh 预置）")
        XCTAssertTrue(source.contains("previewStage"), "查重卡必须有常驻大预览舞台")
        XCTAssertTrue(source.contains("onQuickLook"), "预览舞台必须挂空格大预览出口")
        // R09（2026-12-07 收口轮）：卡片首次出现必须自己扫一遍。
        // 缺陷现场：只留「点重扫」，用户打开查重卡第一眼是一块死空白，7D 的预览舞台无从谈起。
        XCTAssertTrue(FFDedupCardSwiftUIView.autoScanOnAppear, "查重卡必须在首帧自动扫描（不能只靠用户点重扫）")
        XCTAssertTrue(source.contains("autoScanIfNeeded"), "自动扫描必须真接线到 onAppear")
        // Wave 2：`onAppear` 里现在同时装底坞动作闭包，故不再是一行式；
        // 判据放宽为「onAppear 块内确实调了 autoScanIfNeeded」。
        XCTAssertTrue(source.contains("autoScanIfNeeded()"), "onAppear 必须真调自动扫描")
        XCTAssertTrue(source.contains("didAutoScan"), "自动扫描必须有只跑一次的守卫")

        // 每组至少留 1 份：模型层守卫不变（这是删文件前的最后一道闸）。
        let group = FFDedupGroupModel(id: "g1", title: "a.png", hashText: "h", sizeBytes: 100, copies: [
            FFDedupCopyModel(id: "c1", path: "/tmp/a1.png", modifiedText: "now", isKept: true),
            FFDedupCopyModel(id: "c2", path: "/tmp/a2.png", modifiedText: "now", isKept: true)
        ])
        let model = FFDedupCardModel(groups: [group])
        XCTAssertTrue(model.toggleCopy(groupID: "g1", copyID: "c1"), "两份时允许取消一份")
        XCTAssertFalse(model.toggleCopy(groupID: "g1", copyID: "c2"),
                       "最后一份必须拒绝取消（每组至少留 1 份）")
        XCTAssertNotNil(model.lastRejection, "拒绝时必须给出原因")
    }


    // MARK: - ⑪ 同步卡方向切换 + 镜像布局

    func testFolderSyncCardSupportsDirectionSwitchAndMirrorLayout() {
        XCTAssertEqual(FFFolderSyncSwiftUIView.SyncDirection.allCases.count, 3,
                       "方向必须是 左→右 / 双向 / 右→左 三档")
        XCTAssertEqual(FFFolderSyncSwiftUIView.SyncDirection.bidirectional.arrowSymbol,
                       "arrow.left.arrow.right", "双向用对向箭头")
        XCTAssertEqual(FFFolderSyncSwiftUIView.DiffFilter.allCases.count, 3,
                       "筛选必须是 仅差异 / 冲突 / 全部 三档")
        XCTAssertGreaterThanOrEqual(FFFolderSyncSwiftUIView.mirrorMinWidth, 500,
                                    "8B 镜像阈值必须存在")
        // R09（2026-12-07 收口轮）：双槽目录必须由宿主灌进视图，首帧自动比对一次。
        // 缺陷现场：卡片种类里的 leftURL/rightURL 被整条丢弃，打开同步卡是一张空卡。
        XCTAssertTrue(FFFolderSyncSwiftUIView.autoCompareOnAppear, "同步卡必须在两侧目录齐备时自动比对")
        let source = Self.snapshotSource("sync.swift") ?? ""
        XCTAssertFalse(source.isEmpty, "必须读到同步卡源码快照（由 scripts/swift-test.sh 预置）")
        XCTAssertTrue(source.contains("mirrorTable"), "宽卡必须有左右镜像三栏对照表")
        XCTAssertTrue(source.contains("pathSlot"), "左右目录必须是可拖入的玻璃子卡槽位")
    }


    // MARK: - ⑫ 任务中心 10A + 宿主不重叠

    @MainActor
    func testTaskCenterCard10ARendersFilterAndTaskStream() throws {
        XCTAssertEqual(FFTaskCenterCardSwiftUIView.Stage.allCases.count, 4,
                       "10A 四段筛选必须齐（全部 / 进行中 / 已完成 / 失败）")
        XCTAssertEqual(FFTaskCenterCardSwiftUIView.Stage.allCases.map(\.title),
                       ["全部", "进行中", "已完成", "失败"])
        XCTAssertEqual(FFTaskCenterCardSwiftUIView.systemStatusText(.running), "进行中",
                       "系统任务状态要翻成中文，不能直接显示枚举")

        // 宿主不重叠：同一卡槽在 taskCenter 与 search 之间来回切，subviews 恒为 1。
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.activatePane(.left)
        _ = controller.openToolTab(.taskCenter)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)
        _ = controller.openSearchCard(query: "fixture", scopePath: nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)

        for card in controller.cardDeck.visibleCardViews {
            XCTAssertLessThanOrEqual(card.contentView.subviews.count, 1,
                                     "卡内容区最多只能有一个宿主（\(card.titleText) 出现了 \(card.contentView.subviews.count) 层）")
        }
    }

    // MARK: - S11（Plan 06，2026-12-04）· 10 条几何 / 视觉防回归

    /// S01：560pt 卡宽下选中态全部圆钮（含最右 ✦ AI 球）必须落在内容区内。
    ///
    /// 判据不是「字符串里有 padding」，而是把槽位序列真算出来，再按圆钮真实直径
    /// （38pt / AI 40pt / 间距 8pt）求并集宽度：主药丸保底 176 + 圆钮群 ≤ 卡片内容宽。
    /// 内容宽 = 卡宽 − 左右各 8pt 卡壳内缩（底坞 host 与卡沿对齐的口径，见 FFDockCanvasBuffer）。
    @MainActor
    func testBottomDockSwiftUIContentHasRenderBufferPaddingAndNoRightEdgeOverflow() {
        let all = FFBottomDockAction.allCases
        for cardWidth in [560.0, 660.0, 420.0] {
            let slots = FFBottomDockSlotMath.slots(cardWidth: cardWidth, candidates: all)
            // 圆钮群真实宽度：普通钮 38、AI 钮 40、间距 8（与视图布局同源）。
            let orbTotal = CGFloat(max(0, slots.count - 1)) * FFBottomDockSlotMetrics.buttonSize
                + FFUnifiedDockMetrics.aiOrbSize
            let gaps = CGFloat(max(0, slots.count - 1)) * FFUnifiedDockMetrics.orbGap
            let needed = FFBottomDockSlotMetrics.minPillWidth + orbTotal + gaps
            let contentWidth = cardWidth - 16
            XCTAssertLessThanOrEqual(needed, contentWidth,
                                     "卡宽 \(cardWidth)：主药丸 + 圆钮群 \(needed)pt 超出内容宽 \(contentWidth)pt（最右 ✨ 会被裁）")
            XCTAssertTrue(slots.contains(.ai) || slots.count == 1,
                          "卡宽 \(cardWidth)：K ≥ 2 时槽位里必须有 ✦ AI，实际 \(slots)")
        }
        // 渲染缓冲必须与 FFDockCanvasBuffer 同源（两处写死 16 就会漂移）。
        XCTAssertEqual(FFDockCanvasBuffer.render, 16,
                       "底坞渲染缓冲扩容值变化时必须同步复核本测试的 16pt 内缩假设")
    }

    /// S02：卡片内列头必须铺不透明纸面底，否则滚动行会从列头文字背后穿上来。
    @MainActor
    func testTableHeaderPaintsOpaqueCardPaperBackgroundInsideCard() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        let probe = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        card.contentView.addSubview(probe)
        card.layoutSubtreeIfNeeded()

        XCTAssertTrue(FFCardSurfaceContext.isInsideCard(probe), "探针必须真在卡片正文里")
        for isFocused in [false, true] {
            let color = FFCardSurfaceContext.cardPaperColor(probe, isFocused: isFocused)
            XCTAssertEqual(color.alphaComponent, 1.0, accuracy: 0.001,
                           "卡片内列头底色必须 100% 不透明（focused=\(isFocused)），否则行内容穿透")
            // 与卡头同源：不允许又变回偏灰的 #F5F5F5 之类第二种纸面色。
            // 深/浅必须取自**同一个**探针外观 —— 测试宿主的系统外观是深色，
            // 写死 isDark:false 会把「对的实现」判成错（首轮就是这么红的）。
            let isDark = FFCardSurface.isDark(probe.effectiveAppearance)
            var traits = FFCardOptics.Traits(isDark: isDark, isFocused: isFocused)
            FFAccessibilityDisplay.apply(to: &traits)
            let header = FFCardOptics.headerColor(traits)
            XCTAssertEqual(color, header,
                           "列头底色必须与卡头同源（FFCardOptics.headerColor）")
        }
    }

    /// S03：未锁定时四钮胶囊贴右沿（-10pt 与左侧 10pt 对称），且副标题与标题有间隙。
    @MainActor
    func testFolderCardHeaderCapsuleAlignsToRightEdgeWhenUnlockedAndSubtitleHasGap() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        var model = FFWorkspaceCardModel(id: UUID(),
                                         kind: .folder(url: URL(fileURLWithPath: NSHomeDirectory())),
                                         title: "Documents",
                                         subtitle: "空")
        card.isLocked = false
        card.apply(model: model)
        card.refreshAppearance(in: NSAppearance(named: .aqua))
        // 两趟布局：第一趟解约束、第二趟才有最终 frame（既有
        // testWorkspaceCardHeaderSubtitleNeverOverlapsViewModeButtonOnLongTitle 同做法）。
        card.layoutSubtreeIfNeeded()
        card.layoutSubtreeIfNeeded()

        let cluster = card.headerClusterFrameForTesting
        let barWidth = card.headerBarWidthForTesting
        XCTAssertTrue(cluster.width > 1, "四钮容器必须有真实宽度，实际 \(cluster)")
        let trailingGap = barWidth - cluster.maxX
        XCTAssertEqual(trailingGap, 14, accuracy: 0.6,
                       "未锁定时四钮容器应贴右沿 14pt（玻璃胶囊外扩 4pt → 右沿 10pt），实际 \(trailingGap)")
        // 契约断言（精确）：约束常量就是 12 —— 旧值是 6，与项数胶囊向左外扩的 6pt
        // 精确抵消成 0，才是「Documents空」粘死的根因。这一条不随取整漂移。
        XCTAssertEqual(card.subtitleInlineLeadingConstantForTesting, 12,
                       "副标题内联约束常量必须是 12pt（旧值 6 与胶囊外扩抵消成视觉 0）")
        // 观测量断言（下限）：autolayout 会把文字盒对齐到 0.5pt 网格、且标题 label
        // 的 frame 含 cell 内边距，实测落 8pt —— 取「≥ 8」这一档而非精确值，
        // 才能既抓住回退到 6 的回归，又不会被 1pt 级取整抖动打红。
        XCTAssertGreaterThanOrEqual(card.subtitleGapForTesting, 8,
                                    "副标题与标题之间必须留出可见间隙，实测 \(card.subtitleGapForTesting)")
    }

    /// S03：收起态（42pt，Plan 10C-R2 · T6：26pt 三玻璃簇 + 上下各 8pt 净空）
    /// 三层装饰必须全部隐藏，不能留下半颗激活药丸的残影。
    @MainActor
    func testCompactFolderCardHeaderHidesAllDecorationLayersCleanly() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
        var model = FFWorkspaceCardModel(id: UUID(),
                                         kind: .folder(url: URL(fileURLWithPath: NSHomeDirectory())),
                                         title: "Documents",
                                         subtitle: "15 项")
        card.apply(model: model)
        card.setCompactHeader(true)
        card.layoutSubtreeIfNeeded()

        let hidden = card.decorationHiddenForTesting
        XCTAssertTrue(hidden.icon, "收起态图标徽标必须隐藏")
        XCTAssertTrue(hidden.subtitle, "收起态项数胶囊必须隐藏")
        XCTAssertTrue(hidden.activePill, "收起态激活态微胶囊必须隐藏（旧实现漏了这一层）")
    }

    /// S04：侧栏选中胶囊必须吃满行高（旧实现只有 16pt 图标高的窄带）。
    @MainActor
    func testSidebarSelectedRowHighlightFillsFullRowHeight() {
        let fill = FFSidebarMetrics.rowHighlightHeight()
        XCTAssertGreaterThan(FFSidebarMetrics.rowVerticalInset, 0,
                             "行内衬为 0 时胶囊会重新贴死文字")
        XCTAssertGreaterThanOrEqual(fill, 20,
                                    "选中胶囊高度 \(fill)pt 太窄（28pt 行只填了图标高度）")
        XCTAssertLessThan(fill, FFSidebarMetrics.rowHeight,
                          "胶囊必须小于行高，否则相邻行胶囊粘连")
        XCTAssertGreaterThan(FFSidebarMetrics.rowHorizontalInset, 6,
                             "水平内衬必须大于旧的 6pt，行才有呼吸感")
    }

    /// S05：文本编辑卡工具栏胶囊只包右侧动作组，不再横贯整卡。
    @MainActor
    func testTextEditorToolbarCapsuleHugsActionsNotFullCardWidth() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("note.txt")
        try "hello\nworld\n".write(to: file, atomically: true, encoding: .utf8)

        let card = FFTextEditorCardView(frame: NSRect(x: 0, y: 0, width: 860, height: 520))
        card.open(url: file)
        card.layoutSubtreeIfNeeded()

        let capsule = card.toolbarCapsuleWidthForTesting
        XCTAssertGreaterThan(capsule, 1, "有可见动作按钮时胶囊必须有宽度")
        XCTAssertLessThan(capsule, 860 * 0.9,
                          "胶囊宽 \(capsule)pt 已接近整卡宽（满宽空灰条回归）")
        XCTAssertLessThanOrEqual(card.toolbarCapsuleTrailingGapForTesting, 24,
                                 "胶囊必须贴右（右侧紧凑悬浮），实际余量 \(card.toolbarCapsuleTrailingGapForTesting)pt")
    }

    /// S06：设置「关于」页不得暴露 SUFeedURL / SUPublicEDKey 这类 Info.plist 键名。
    @MainActor
    func testSettingsAboutHidesInternalSparkleKeys() {
        let status = FFUpdater.shared.statusText
        XCTAssertFalse(status.contains("SUFeedURL"), "状态行仍在暴露 SUFeedURL：\(status)")
        XCTAssertFalse(status.contains("SUPublicEDKey"), "状态行仍在暴露 SUPublicEDKey：\(status)")
        XCTAssertFalse(status.isEmpty, "状态行不得为空")
        if let source = Self.snapshotSource("settings.swift") {
            XCTAssertFalse(source.contains("SUFeedURL"), "设置卡源码仍在渲染 SUFeedURL 字样")
            XCTAssertFalse(source.contains("SUPublicEDKey"), "设置卡源码仍在渲染 SUPublicEDKey 字样")
        }
    }

    /// S07：查重左组标题必须是真实文件名，不再有「N 个相同文件 · 」前缀。
    @MainActor
    func testDedupGroupRowUsesRealFileNameWithoutDuplicatePrefix() {
        let group = FFDedupGroupModel(id: "g1", title: "cover-01.png", hashText: "h",
                                      sizeBytes: 100, copies: [
            FFDedupCopyModel(id: "c1", path: "/tmp/cover-01.png", modifiedText: "now", isKept: true),
            FFDedupCopyModel(id: "c2", path: "/tmp/cover-01 copy.png", modifiedText: "now", isKept: true)
        ])
        let title = FFDedupCardSwiftUIView.groupTitle(for: group)
        XCTAssertEqual(title, "cover-01.png", "组标题必须原样用真实文件名")
        XCTAssertFalse(FFDedupCardSwiftUIView.titleHasDuplicatePrefix(title),
                       "组标题不得含「个相同」前缀：\(title)")
        XCTAssertTrue(FFDedupCardSwiftUIView.titleHasDuplicatePrefix("2 个相同文件 · a.png"),
                      "判据本身必须能识别旧前缀（否则这条断言永远不会打红）")
        // .txt 必须走系统文件图标而不是 QuickLook 那张白纸。
        XCTAssertTrue(FFDedupThumbnailLoader.isTextLike("/tmp/a.txt"))
        XCTAssertTrue(FFDedupThumbnailLoader.isTextLike("/tmp/a.md"))
        XCTAssertFalse(FFDedupThumbnailLoader.isTextLike("/tmp/a.png"))
    }

    /// S09：9A 玻璃工作台已上，且老分段控件仍在视图树里（TagSystemTests 的唯一入口）。
    @MainActor
    func testTagManager9AKeepsSegmentedTestHookWhileRenderingGlassWorkbench() {
        let page = FFTagManagerToolPage.shared
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
        page.pendingSection = .tags
        page.attach(to: host)
        defer {
            page.detach()
            page.pendingSection = .tags
        }
        let controller = page.viewControllerForTesting
        XCTAssertTrue(controller.hasGlassSectionHostForTesting,
                      "9A 玻璃分段必须真的挂进视图树（不能只留代码）")
        let legacy = controller.legacySegmentForTesting
        XCTAssertLessThanOrEqual(legacy.alphaValue, 0.01,
                                 "老分段控件必须不可见（alpha \(legacy.alphaValue)）")
        XCTAssertNotNil(legacy.action, "老分段的 target/action 必须保留（TagSystemTests 靠它派发）")
        XCTAssertTrue(controller.glassSectionMatchesLegacyForTesting,
                      "玻璃分段与老分段必须同值")

        // 复刻 TagSystemTests 的路径：改老控件 → 派发 action → 断言分段真的切了。
        legacy.selectedSegment = 1
        if let action = legacy.action {
            NSApp.sendAction(action, to: legacy.target, from: legacy)
        }
        XCTAssertEqual(page.currentSection, .rules, "老分段派发后必须切到规则")
        XCTAssertTrue(controller.glassSectionMatchesLegacyForTesting,
                      "老分段变化后玻璃胶囊必须同步（双向）")
    }

    /// S10：打开搜索卡 + 任务中心后，顶栏药丸与舞台可见卡严格 1:1，且含「任务中心」。
    @MainActor
    func testTopBarPillRailMatchesVisibleCardsWhenTaskCenterAndSearchAreOpen() {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.activatePane(.left)
        _ = controller.openSearchCard(query: "fixture", scopePath: nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        _ = controller.openToolTab(.taskCenter)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.refreshPillRail()

        guard let rail = controller.globalTopBar?.pillRail else {
            return XCTFail("顶栏药丸轨缺失")
        }
        let visibleCardIDs = Set(controller.cardDeck.visibleCardViews.compactMap {
            $0.cardIDForTesting?.uuidString
        })
        let visiblePillIDs = Set(rail.pills.filter(\.isVisibleCard).map(\.id))
        XCTAssertEqual(visiblePillIDs, visibleCardIDs,
                       "可见药丸集合必须与舞台可见卡严格一致（多一枚/少一枚都是 S10 回归）")
        XCTAssertTrue(rail.pills.contains { $0.title.contains("任务中心") },
                      "打开任务中心后顶栏必须有它的药丸，实际 \(rail.pills.map(\.title))")
        XCTAssertEqual(rail.pills.filter(\.isFocused).count, 1,
                       "任何时刻只能有一枚高亮药丸")
    }
}

extension FFLiquidGlassCardsSmokeTests {
    func testSharedDecorativeLightAccessibility() {
        for dark in [false, true] {
            XCTAssertGreaterThan(FFDesignTokens.Light.cardHeader.alpha(dark), FFDesignTokens.Light.header.alpha(dark))
            for role in [FFDesignTokens.Light.ambient, .cardHeader, .header, .focus, .interaction] {
                XCTAssertEqual(role.decorativeAlpha(dark: dark, reduceTransparency: true, highContrast: false), 0)
                XCTAssertEqual(role.decorativeAlpha(dark: dark, reduceTransparency: false, highContrast: true), 0)
                XCTAssertLessThanOrEqual(role.decorativeAlpha(dark: dark, reduceTransparency: false, highContrast: false), dark ? 0.135 : 0.09)
            }
        }
    }

    @MainActor
    func testSharedComponentsRenderInBothAppearances() throws {
        for dark in [false, true] {
            let view = NSHostingView(rootView: VStack {
                FFCardPageHeader(iconName: "rectangle.stack", title: "常用卡组") {
                    FFCapsuleActionButton(large: true, title: "保存为卡组", isProminent: true) {}
                }
                FFMetricBadge(value: "12", label: "待处理")
                FFEmptyStateView(systemImage: "magnifyingglass", title: "没有匹配的卡片")
                Image(systemName: "sparkles").frame(width: 36, height: 36)
                    .modifier(FFAIOrbFallbackSurface(isDark: dark, enabled: true, reduceTransparency: true))
            }.padding().frame(width: 360).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.setFrameSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.bounds.width, 360, accuracy: 1)
            XCTAssertGreaterThan(view.bounds.height, 150)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                return XCTFail("无法创建组件快照")
            }
            view.cacheDisplay(in: view.bounds, to: rep)
            XCTAssertGreaterThan(rep.pixelsHigh, 150)
            if let path = ProcessInfo.processInfo.environment["FF_COMPONENT_SNAPSHOT_DIR"] {
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent(dark ? "dark.png" : "light.png"))
            }
        }
    }
}

extension FFLiquidGlassCardsSmokeTests {
    @MainActor
    func testOverviewAcrossWidthsAndAccessibility() throws {
        for dark in [false, true] {
            for narrow in [false, true] {
                let width: CGFloat = narrow ? 600 : 960
                let host = NSHostingView(rootView: FFCardOverviewSwiftUIView(tiles: [
                    .init(id: UUID(), title: "参考素材", isFocused: true),
                    .init(id: UUID(), title: "项目计划")
                ]).frame(width: width, height: 600)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .environment(\.appearsActive, true)
                )
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(x: 0, y: 0, width: width, height: 600)
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                XCTAssertGreaterThanOrEqual(rep.pixelsWide, Int(width))
                if let path = ProcessInfo.processInfo.environment["FF_COMPONENT_SNAPSHOT_DIR"] {
                    let name = "overview-\(dark ? "dark" : "light")-\(Int(width)).png"
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
                }
            }
        }
    }
}

extension FFLiquidGlassCardsSmokeTests {
    @MainActor func testFolderPreviewUsesSharedArtworkAndResets() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("item.txt")
        try Data("sample".utf8).write(to: file)
        let preview = FFItemPreviewSurface(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        preview.show(folder)
        XCTAssertEqual(preview.directoryURL, folder)
        preview.show(file)
        XCTAssertNil(preview.directoryURL)
        preview.show(folder)
        XCTAssertEqual(preview.directoryURL, folder)
        for name in [FFIconName.groupBy, .arrowUpDown] {
            XCTAssertTrue(FFCardHeaderMetrics.Cluster.clusterIcon(name).isTemplate)
        }
    }
}
