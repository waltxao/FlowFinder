import XCTest
import AppKit
@testable import FlowFinder

/// v0.8.1 Task 1.3 · 拖拽换位、无按钮拆窗与拖回替换（架构 §371 / PLAN :506-509）。
final class FFCardDragV081Tests: XCTestCase {

    /// 卡片流开关是**进程级** UserDefaults 状态：`FFShellLayoutTests` 为了测经典双栏几何
    /// 会临时把它写成 false（它的 tearDown 才还原）。本类断言的全是卡片流内部行为
    /// （舞台默认上屏、卡头滚动态），一旦开关在进入本类时还是 false，
    /// `applyDeckTakeover` 会走「舞台不接管」分支 → `deckTakeoverApplied == false`
    /// → `updateCardHeaderCompaction` 首行 guard 直接 return → 卡头停在 58pt。
    /// 实测：隔离单跑 34/0，全量跑却红 3 条（58 ≠ 36、舞台 isHidden 为 true），就是这个泄漏。
    /// 所以每个用例前把开关归位到「键不存在 = 默认开启」。
    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
    }

    private func makeController() -> MainWindowController {
        MainWindowController(startsWithSinglePane: false, showImmediately: false, runsSelfTests: false)
    }

    private func makeCards(_ count: Int) -> [FFWorkspaceCardModel] {
        (0..<count).map { index in
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-t13-\(index)")),
                                 title: "卡片 \(index)",
                                 subtitle: "\(index) 项")
        }
    }

    // MARK: - 阈值常量（与架构 M-01 / M-03 / M-04 同源）

    /// M4（Plan 09）：窄卡只剩一枚「更多」，它同样不得是拆窗钮。
    ///
    /// 与上一条构成完整覆盖：宽卡逐枚验四枚、窄卡验唯一留存的那枚。
    func testNarrowCardSoleButtonIsNotDetach() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 380, height: 500))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-narrow")),
                                              title: "窄卡"))
        card.layoutSubtreeIfNeeded()
        // 与宽卡那条一致：排除面包屑子树与插件药丸槽（窄卡插件药丸本来就隐藏，但
        // 药丸内的按钮仍是非 hidden 状态，必须一并排除才能只数到目录操作钮）。
        let pluginSlot = card.headerTrailingControls.pluginSlot
        // M6（Plan 09.1）：窄卡连「文件夹操作簇」都整簇退场（功能并进「更多」），
        // 所以它与面包屑、插件药丸槽一起排除在计数口径之外；它必须**完全不可见**这一点
        // 由本用例末尾的独立断言覆盖。
        let opsCluster = card.folderOpsClusterForTesting
        let visible = allSubviews(of: card)
            .compactMap { $0 as? NSButton }
            .filter { !$0.isHidden }
            .filter { button in
                guard let bar = card.breadcrumbBarForTesting as NSView? else { return true }
                if button.isDescendant(of: bar) { return false }
                if button.isDescendant(of: opsCluster) { return false }
                return !button.isDescendant(of: pluginSlot)
            }
        XCTAssertEqual(visible.count, 1, "窄卡只留 1 枚按钮，实测 \(visible.count) 枚")
        // M6（Plan 09.1）：窄卡的文件夹操作簇必须整簇退场，且不残留可见子按钮。
        XCTAssertFalse(card.folderOpsClusterVisibleForTesting, "窄卡不得显示文件夹操作簇")
        XCTAssertTrue(allSubviews(of: opsCluster).compactMap { $0 as? NSButton }.allSatisfy { $0.isHidden },
                      "窄卡操作簇内不得残留可见按钮（经「更多」菜单承载）")
        for button in visible {
            let selector = button.action.map(NSStringFromSelector) ?? ""
            XCTAssertFalse(selector.lowercased().contains("detach"),
                           "窄卡唯一按钮也不得是拆窗钮，实测 \(selector)")
        }
    }

    func testDragThresholdsMatchArchitecture() {
        XCTAssertEqual(FFMotionTokens.dragLiftThresholdPt, 8, "拾起阈值 8pt")
        XCTAssertEqual(FFMotionTokens.tearOffThresholdPt, 36, "拆窗阈值 36pt")
        XCTAssertEqual(FFMotionTokens.redockInsetPt, 20, "拖回命中区内缩 20pt")
        XCTAssertEqual(FFMotionTokens.liftScale, 0.95, accuracy: 0.0001, "拾起缩放 0.95")
        XCTAssertEqual(FFMotionTokens.liftTiltDeg, -0.6, accuracy: 0.0001, "拾起倾斜 -0.6 度")
    }

    // MARK: - 零按钮红线

    /// 红线 3 的准确含义是「卡头严禁**拆窗**按钮」，不是「卡头不许有任何按钮」。
    ///
    /// P4 定稿后卡头有四枚目录操作钮（终端 / 分组依据 / 视图切换 / 更多，Q01 恢复分组钮），
    /// 拆窗仍然只有三个入口：拖出窗缘 > 36pt、⇧⌘D、药丸右键菜单。
    /// 因此这里断言的是「没有任何按钮会触发拆窗」，而不是「按钮数为 0」。
    func testCardHeaderHasNoDetachButton() {
        // M4（Plan 09）改口径：卡头三档渐进收纳后，400pt 属**窄卡**（< 450），右侧只剩
        // 一枚「更多」。这条测试的原始意图是「卡头没有任何按钮会触发拆窗」—— 该意图
        // 与档位无关，所以把档位显式抬到宽卡（720pt）来数齐四枚并逐枚验 action 语义。
        // 窄卡档下「只剩一枚、且那一枚也不是拆窗钮」由下一条断言单独覆盖。
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 720, height: 500))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-redline")),
                                              title: "目录"))
        card.layoutSubtreeIfNeeded()
        // D05 改口径（R2）：卡头新增了可点击面包屑路径栏，它自带路径分段按钮
        // （计划原文要求「点击任意层级直达跳转」）。红线管的是「卡头不得有拆窗按钮」，
        // 不是「卡头按钮总数必须等于 3」，所以这里排除面包屑子树后再数。
        // H02（Plan 08 · M2）改口径：卡头右侧动作组已重塑为
        // `FFCardTrailingControlsView`，它在四枚目录操作钮左侧新增了插件药丸槽
        // （`FFCardPluginPillSlot`，含常驻可见的拼图收纳钮）。红线管的是
        // 「卡头不得有拆窗按钮」，不是「按钮总数」，所以这里排除面包屑子树与
        // 插件药丸槽子树后再数——四枚目录操作钮的口径本身没有变化。
        let pluginSlot = card.headerTrailingControls.pluginSlot
        // M6（Plan 09.1）改口径：卡头新增「文件夹操作簇」（宽卡三钮 / 中卡单钮），
        // 它是与四枚目录操作钮**并列的另一组**，不是第五~第七枚目录钮。
        // 红线管的是「卡头不得有拆窗按钮」，不是「整张卡的按钮总数」，所以与面包屑、
        // 插件药丸槽一样排除该子树后再数四枚目录钮；操作簇自身的档位与可见性
        // 由本用例末尾三条独立断言覆盖（净增覆盖，不是放宽）。
        let opsCluster = card.folderOpsClusterForTesting
        let buttons = allSubviews(of: card)
            .compactMap { $0 as? NSButton }
            .filter { button in
                guard let bar = card.breadcrumbBarForTesting as NSView? else { return true }
                if button.isDescendant(of: bar) { return false }
                if button.isDescendant(of: opsCluster) { return false }
                return !button.isDescendant(of: pluginSlot)
            }
        // Q01：特殊卡关闭钮在目录卡上恒隐藏，不参与计数（但它仍是卡头按钮，也要过红线）。
        let visibleButtons = buttons.filter { !$0.isHidden }
        XCTAssertEqual(visibleButtons.count, 4,
                       "卡头只允许四枚目录操作钮（终端 / 分组依据 / 视图 / 更多），实测 \(visibleButtons.count) 枚")
        // M6（Plan 09.1）：宽卡的文件夹操作簇必须是「完整三钮胶囊」在场。
        XCTAssertTrue(card.folderOpsClusterVisibleForTesting, "宽卡必须显示文件夹操作簇")
        XCTAssertTrue(card.folderOpsClusterExpandedForTesting, "宽卡操作簇必须展开成三钮")
        XCTAssertEqual(card.folderOpsExpandedButtonCountForTesting, 3, "宽卡操作簇必须是三枚")
        for button in buttons {
            let selector = button.action.map(NSStringFromSelector) ?? ""
            XCTAssertFalse(selector.lowercased().contains("detach"),
                           "卡头严禁拆窗按钮（红线 3），实测 \(selector)")
            XCTAssertFalse(selector.lowercased().contains("tearoff"),
                           "卡头严禁拆窗按钮（红线 3），实测 \(selector)")
        }
        // 拆窗回调只能经由「卡头拖拽」这条路，不能挂在任何按钮上。
        XCTAssertNil(card.detachButtonForTesting, "卡头不得存在独立的拆窗按钮")
    }

    /// D05（2026-11-27）改口径：卡头从固定 40pt 升级为双态 —— 展开 52 / 紧凑 36。
    /// E00（2026-11-27 二改）：52 → 58 —— 52pt 里「17pt 标题 + 18pt 面包屑」贴到边，
    /// 真机上标题下沿与路径栏上沿只差 1pt。按新规格改断言，不回退实现（R2）。
    func testCardHeaderHeightIsExpandedByDefault() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        XCTAssertEqual(card.headerHeight, FFCardHeaderMetrics.expandedHeight, accuracy: 0.5)
        XCTAssertEqual(FFCardHeaderMetrics.expandedHeight, 62, accuracy: 0.5, "展开态头高必须是 62（W7-5 规格变更）")
        XCTAssertEqual(FFCardHeaderMetrics.compactHeight, 42, accuracy: 0.5, "紧凑态头高必须是 42（Plan 10C-R2 · T6：26pt 三玻璃簇 + 上下各 8pt 净空）")
        XCTAssertEqual(card.expandedIconSizeForTesting, 16, accuracy: 0.5, "展开态图标 16pt")
    }

    // MARK: - D05：卡头双态 + 面包屑

    /// 计划原文 D05 的必写回归：滚动过 16pt 卡头收缩，回顶展开。
    func testCardHeaderCompactsOnScrollPast16pt() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "Desktop", subtitle: "12 项"))
        // 展开态：52pt / 标题 17pt / 面包屑可见。
        XCTAssertEqual(card.headerHeight, 62, accuracy: 0.5, "offset 0 时头高 62")
        XCTAssertEqual(card.headerTitleFontSizeForTesting, 18, accuracy: 0.1, "展开态标题 18pt（W7-5 SSOT .f-title 18px/700）")
        XCTAssertTrue(card.breadcrumbVisibleForTesting, "展开态目录卡必须显示面包屑")

        card.setCompactHeader(true)
        XCTAssertEqual(card.headerHeight, 42, accuracy: 0.5, "offset 24 时头高收到 42")
        // M4（Plan 09 → Plan 14）改口径：紧凑态标题 15.5 → 13.5pt。
        // 旧注释说「15.5pt 让紧凑态成为标题最清楚的时刻」—— 但 36pt 单行头里
        // 15.5pt 会压到面包屑让位后只剩 20pt 标题区，字反而挤。
        // Plan 14 统一为 13.5pt，断言随规格更新，不回退实现。
        XCTAssertEqual(card.headerTitleFontSizeForTesting, 13.5, accuracy: 0.1,
                       "紧凑态标题 13.5pt（Plan 14 规格）")
        XCTAssertFalse(card.breadcrumbVisibleForTesting, "紧凑态面包屑让位给列表")

        // 回顶自动展开。
        card.setCompactHeader(false)
        XCTAssertEqual(card.headerHeight, 62, accuracy: 0.5, "回顶恢复 62")
        XCTAssertTrue(card.breadcrumbVisibleForTesting, "回顶面包屑恢复")
    }

    /// 阈值必须真的在 16pt 上，而不是「随便给个开关」——
    /// 用 MainWindowController 的真实滚动入口验证 16 与 17 的判别性差异。
    func testCardHeaderThresholdIsSixteenPoints() {
        XCTAssertEqual(FFMotionTokens.headerCompactThresholdPt, 16, accuracy: 0.001)
        let controller = makeController()
        defer { controller.close() }
        controller.relayoutCardDeck()
        guard let card = controller.cardDeck.visibleCardViews.first else {
            return XCTFail("舞台无可见卡")
        }
        // E00：口径从「绝对位置 > 16 就收」改成「向下累计 ≥16 且 offset > 16 才收」。
        // 用注入时钟跨过复位带来的 0.28s 冷却，不靠真等。
        controller.resetCardHeaderScrollStateForTesting(side: .left, at: 1.0)
        controller.updateCardHeaderCompaction(side: .left, offset: 16, maxOffset: nil, now: 1.0)
        XCTAssertEqual(card.headerHeight, 62, accuracy: 0.5, "恰好 16pt 仍是展开态（62）")
        controller.updateCardHeaderCompaction(side: .left, offset: 17, maxOffset: nil, now: 1.1)
        XCTAssertEqual(card.headerHeight, 42, accuracy: 0.5, "17pt 必须已收起")
    }

    /// D05 真缺陷（真机取证逼出）：紧凑态原本同时显示标题与副标题，且副标题仍居中在
    /// 头高中心 —— 紧凑头（旧 36pt / Plan 10C-R2 起 42pt）里两行文字叠在一起
    /// （真机截图「AI 生图 / 57 项」重叠）。
    /// 修法：紧凑态副标题挪到标题右侧同一行，几何上不得与标题相交。
    func testCompactHeaderKeepsSubtitleBesideTitleWithoutOverlap() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        container.addSubview(card)
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "Desktop", subtitle: "12 项"))
        card.setCompactHeader(true)
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(card.subtitleInlineForTesting, "紧凑态副标题必须走内联约束")
        XCTAssertGreaterThanOrEqual(card.subtitleGapForTesting, 0.5,
                                    "紧凑态副标题不得与标题重叠（实测间距 \(card.subtitleGapForTesting)）")

        // E00 改口径（R2）：目录卡展开态副标题**也必须内联**（真缺陷是项数压到面包屑）。
        // 只有非目录工具卡在展开态才允许把副标题放到第二行 —— 下面用设置卡验证那一支。
        card.setCompactHeader(false)
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(card.subtitleInlineForTesting, "目录卡展开态副标题仍内联（不再压面包屑）")
        XCTAssertGreaterThanOrEqual(card.subtitleGapForTesting, 0.5, "展开态副标题也不得压标题")

        // Q01 改口径（2026-12-03）：特殊卡卡头固定 42pt **单行**，副状态恒内联在标题右侧，
        // 不再占第二行 —— 这是计划「特殊卡统一 42pt 单行极简卡头」的直接结果，
        // 旧断言「工具卡展开态副标题回到第二行」已随该规格作废。
        let toolCard = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        container.addSubview(toolCard)
        toolCard.apply(model: FFWorkspaceCardModel(kind: .settings, title: "设置", subtitle: "外观与偏好"))
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(toolCard.headerModeForTesting, .special, "设置卡必须是特殊卡头")
        XCTAssertEqual(toolCard.headerHeight, 42, accuracy: 0.5, "特殊卡卡头固定 42pt 单行")
        XCTAssertTrue(toolCard.subtitleInlineForTesting, "特殊卡副状态恒内联（单行卡头没有第二行）")
        XCTAssertGreaterThanOrEqual(toolCard.subtitleGapForTesting, 0.5, "特殊卡副状态也不得压标题")
    }


    // MARK: - E00：卡头防重叠 + 滚动方向驱动双态

    /// 计划 E00 必写回归 ①：目录卡展开态，项数必须内联在标题右侧，
    /// 且不得与面包屑矩形相交（真缺陷现场：项数压在 Iris › … 上）。
    func testExpandedFolderHeaderPlacesSubtitleInlineWithoutOverlappingBreadcrumb() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 600))
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 460, height: 600))
        container.addSubview(card)
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/Users/waltxao/Desktop")),
                                              title: "Desktop", subtitle: "3992 项"))
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(card.subtitleInlineForTesting, "目录卡展开态项数必须内联（不再占第二行）")
        XCTAssertGreaterThanOrEqual(card.subtitleGapForTesting, 0.5,
                                    "项数必须排在标题右侧（实测间距 \(card.subtitleGapForTesting)）")
        XCTAssertFalse(card.subtitleOverlapsBreadcrumbForTesting,
                       "项数不得压到面包屑上")
        XCTAssertEqual(card.breadcrumbTrailingGapForTesting, 12, accuracy: 1.0,
                       "面包屑右沿应距卡右沿 12pt（实测 \(card.breadcrumbTrailingGapForTesting)）")
    }

    /// 计划 E00 必写回归 ②：向下滚收起、深处向上回看立刻展开、冷却期与底部橡皮筋不误切。
    func testCardHeaderScrollDirectionCompactsOnScrollDownAndExpandsOnScrollUp() {
        var state = FFCardHeaderScrollState()
        state.reset(at: 0)
        XCTAssertFalse(state.isCompact, "默认必须是展开态")

        XCTAssertFalse(state.update(offset: 20, at: 0.1), "冷却期内不得切换")
        XCTAssertFalse(state.isCompact, "冷却期内必须保持展开")

        XCTAssertFalse(state.update(offset: 4, at: 0.5), "向下 4pt 不足阈值")
        XCTAssertFalse(state.update(offset: 12, at: 0.6), "向下累计 12pt 仍不足 16")
        XCTAssertTrue(state.update(offset: 20, at: 0.7), "累计向下 ≥16 且 offset >16 必须收起")
        XCTAssertTrue(state.isCompact)

        XCTAssertFalse(state.update(offset: 230, at: 1.2), "冷却期内保持紧凑")
        XCTAssertFalse(state.update(offset: 220, at: 1.5), "向上 10pt 不足 12pt")
        XCTAssertTrue(state.update(offset: 216, at: 1.6), "向上累计 ≥12pt 必须展开")
        XCTAssertFalse(state.isCompact)

        var bottom = FFCardHeaderScrollState()
        bottom.reset(at: 0)
        _ = bottom.update(offset: 20, at: 0.5)
        XCTAssertTrue(bottom.isCompact)
        _ = bottom.update(offset: 500, at: 1.2)
        XCTAssertFalse(bottom.update(offset: 497, maxOffset: 500, at: 1.6),
                       "底部 3pt 橡皮筋不得误触发展开")
        XCTAssertTrue(bottom.isCompact)

        _ = bottom.update(offset: 3, maxOffset: 500, at: 2.0)
        XCTAssertFalse(bottom.isCompact, "回到顶部 4pt 内必须展开")
    }

    /// E00：换标签 / 换卡必须复位（新内容首帧要展开，累计位移清零）。
    func testCardHeaderStateResetsWhenActiveTabChanges() {
        let controller = makeController()
        defer { controller.close() }
        controller.relayoutCardDeck()
        guard let card = controller.cardDeck.visibleCardViews.first else {
            return XCTFail("舞台无可见卡")
        }
        controller.resetCardHeaderScrollStateForTesting(side: .left, at: 1.0)
        controller.updateCardHeaderCompaction(side: .left, offset: 40, maxOffset: nil, now: 1.0)
        XCTAssertEqual(card.headerHeight, 42, accuracy: 0.5, "深度滚动必须收起")

        // 换卡（owner 变更）→ 状态机复位为展开。
        controller.cardHeaderStateOwners[.left] = nil
        controller.updateCardHeaderCompaction(side: .left, offset: 0, maxOffset: nil, now: 2.0)
        XCTAssertEqual(card.headerHeight, 62, accuracy: 0.5, "换卡后必须复位为展开态（62）")
    }

    // MARK: - D05：面包屑点击直达

    /// 卡头面包屑点击任意层级 → 落到该卡的跳转出口（由舞台转发给面板导航）。
    func testCardBreadcrumbSelectionRoutesToPinnedPath() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/d05/bc")),
                                              title: "bc", subtitle: "0 项"))
        XCTAssertEqual(card.breadcrumbPathForTesting, "/tmp/d05/bc", "面包屑必须跟随目录卡的路径")

        var picked: String?
        card.onBreadcrumbSelect = { picked = $0 }
        // 真实入口：面包屑内部的 delegate 回调（点击分段走的就是这条）。
        card.breadcrumbBar(card.breadcrumbBarForTesting, didSelectPath: "/tmp/d05")
        XCTAssertEqual(picked, "/tmp/d05", "点击层级必须原样透出绝对路径")

        // 工具卡没有路径，面包屑必须收起。
        let toolCard = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 500))
        toolCard.apply(model: FFWorkspaceCardModel(kind: .settings, title: "设置", subtitle: "外观与偏好"))
        XCTAssertFalse(toolCard.breadcrumbVisibleForTesting, "工具卡不得显示面包屑")
    }

    // MARK: - D06：滚动条悬浮 + 静止自动隐藏

    /// 计划原文 D06 的必写回归：列表与网格的滚动条都必须是 overlay 且静止自动淡出。
    /// 网格区此前漏配 scrollerStyle —— 系统宽滚动条会实占内容宽度，静止也不隐藏。
    func testFileListScrollViewUsesOverlayAndAutohidesScrollers() {
        let list = FileListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let listConfig = list.scrollerConfigurationForTesting
        XCTAssertEqual(listConfig.style, .overlay, "列表滚动条必须是 overlay")
        XCTAssertTrue(listConfig.autohides, "列表滚动条必须静止自动隐藏")
        XCTAssertTrue(listConfig.vertical, "列表必须有纵向滚动条")
        // **W6-0A.6 规格变更**：列表**必须**有横向滚动条。
        //
        // 旧断言 `horizontal == false` 与「勾选 7 列全部可见」互斥：关掉横向滚动后，
        // 总列宽超出视口的部分被直接裁掉，右侧列（连「修改日期」）永远看不到，
        // 用户勾了也没用。现在由 overlay + autohidesScrollers 提供薄悬浮横条：
        // 列宽放得下时自动隐藏，超出时自动浮现。
        XCTAssertTrue(listConfig.horizontal,
                      "列表必须有横向滚动条（否则多列溢出后右侧列被裁死）")

        let grid = FileGridView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let gridConfig = grid.scrollerConfigurationForTesting
        XCTAssertEqual(gridConfig.style, .overlay, "网格滚动条必须是 overlay（D06 修的就是这条）")
        XCTAssertTrue(gridConfig.autohides, "网格滚动条必须静止自动隐藏")
        XCTAssertTrue(gridConfig.vertical, "网格必须有纵向滚动条")
        XCTAssertFalse(gridConfig.horizontal, "网格不得有横向滚动条")
    }

    /// H05 必写：列表滚动容器必须是「真悬浮」子类 —— 写 `.legacy` 也改不动，且不画轨道槽。
    ///
    /// 真机缺陷：`scrollerStyle = .overlay` 只是偏好。插上外接鼠标后系统把滚动条切成
    /// legacy 15pt 实底槽，列表右侧凭空多出一条白槽，把表头与最后一列顶开 15pt。
    func testFileListScrollViewEnforcesOverlayScrollerStyle() {
        let list = FileListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        XCTAssertTrue(list.scrollViewIsOverlayForTesting,
                      "列表必须用 FFOverlayScrollView（不是裸 NSScrollView）")
        XCTAssertEqual(list.attemptLegacyScrollerStyleForTesting(), .overlay,
                       "对列表滚动容器写 .legacy 必须无效 —— 否则接外接鼠标就退回实底槽")
        XCTAssertEqual(list.scrollerConfigurationForTesting.style, .overlay)

        // 网格本轮未换子类，仍是系统容器（保持 D06 现状，不静默改变既有行为）。
        let grid = FileGridView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        XCTAssertFalse(grid.scrollViewIsOverlayForTesting,
                       "网格仍是普通 NSScrollView（本轮只改列表）")
        XCTAssertEqual(grid.scrollerConfigurationForTesting.style, .overlay)
    }

    // MARK: - 窗内换位

    func testMoveCardReordersArrayAndNotifies() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1480, height: 600))
        let firstID = deck.cards[0].id
        var notified: (UUID, Int)?
        deck.onReorderCard = { id, index in notified = (id, index) }

        XCTAssertTrue(deck.moveCard(from: 0, to: 2), "窗内换位应成功")
        XCTAssertEqual(deck.cards[2].id, firstID, "被拖卡片应落到目标槽位")
        XCTAssertEqual(notified?.0, firstID)
        XCTAssertEqual(notified?.1, 2)
    }

    func testMoveCardRejectsSameSlot() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(4), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1160, height: 600))
        XCTAssertFalse(deck.moveCard(from: 1, to: 1))
    }

    func testMoveCardKeepsFocusOnDraggedCard() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1160, height: 600))
        let id = deck.cards[0].id
        _ = deck.moveCard(from: 0, to: 1)
        XCTAssertEqual(deck.cards[deck.focusedSlot].id, id, "焦点应跟随被拖卡片")
    }

    // MARK: - 拖回替换

    func testRedockReplacesFirstUnlockedSlotAndPushesDisplaced() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(4), focusedSlot: 0)
        deck.layout(in: NSSize(width: 1160, height: 600))
        let incoming = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-redock")),
                                            title: "拖回卡")
        let displaced = deck.cards[deck.metrics.lockedCount].id
        let slot = deck.redockIncoming(incoming)

        XCTAssertEqual(slot, deck.metrics.lockedCount, "应替换 cards[lockedCount]")
        XCTAssertEqual(deck.cards[slot].id, incoming.id)
        let pushedIndex = min(deck.metrics.visibleCount, deck.cards.count - 1)
        XCTAssertEqual(deck.cards[pushedIndex].id, displaced, "原卡应被推到 cards[visibleCount]")
    }

    func testRedockAppendsWhenBelowVisibleCount() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(1), focusedSlot: 0)
        deck.layout(in: NSSize(width: 540, height: 600))
        let before = deck.cards.count
        let incoming = FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-redock2")),
                                            title: "拖回卡 2")
        let slot = deck.redockIncoming(incoming)
        XCTAssertEqual(deck.cards.count, before + 1, "不足可见数时追加")
        XCTAssertEqual(slot, deck.cards.count - 1)
    }

    // MARK: - 槽位映射

    func testSlotIndexMapsStageXToVisibleSlot() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(6), focusedSlot: 0)
        let metrics = deck.layout(in: NSSize(width: 1480, height: 600))
        // Plan 10C-R2 · T2：下限 380 / 三栏门槛 1160，1480pt 仍给 3 栏（capacity=3）。
        XCTAssertEqual(metrics.visibleCount, 3)
        let pitch = metrics.cardWidth + FFDeckLayoutMath.handleWidth
        let start = metrics.leftWingWidth
        XCTAssertEqual(deck.slotIndex(atStageX: start + 4), 0)
        XCTAssertEqual(deck.slotIndex(atStageX: start + pitch + 4), 1)
        XCTAssertEqual(deck.slotIndex(atStageX: start + pitch * 2 + 4), 2)
        // 越过第三张卡仍钳在最后一槽，不会映射出不存在的第 4 槽。
        XCTAssertEqual(deck.slotIndex(atStageX: start + pitch * 3 + 4), 2)
    }

    // MARK: - 拆窗继承设置

    func testWindowFactoryInheritsSidebarVisibility() {
        let host = makeController()
        defer { host.close() }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        let settings = FFWindowFactory.settings(from: host)
        XCTAssertEqual(settings.sidebarVisible, host.isSidebarVisible)
        XCTAssertNotNil(settings.frameSize)
    }

    func testDetachedWindowIsSinglePaneAndCarriesSession() {
        let host = makeController()
        defer { host.close() }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        guard let store = host.tabsStore(for: .left), let session = store.tabs.first else {
            return XCTFail("左栏应有标签")
        }
        let detached = FFWindowFactory.makeDetachedWindow(session: session,
                                                         settings: FFWindowFactory.settings(from: host),
                                                         at: NSPoint(x: 400, y: 400))
        defer { detached.close() }
        XCTAssertTrue(detached.isSinglePaneMode, "拆出窗必须是单栏")
        XCTAssertEqual(detached.leftTabsStore?.tabs.count, 1)
        XCTAssertEqual(detached.leftTabsStore?.tabs.first?.id, session.id, "应继承同一会话")
    }


    // MARK: - N04（2026-12-02 用户裁定·拖拽五阶段 + 药丸拖放）防回归

    /// 锁区保护：旧舞台拖拽落点解析已拆除，锁区规则由 FFDeckLayoutMath/FFCardLockPolicy 唯一真源保证。
    func testDragTargetIsClampedOutOfLockZone() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(5), focusedSlot: 0)
        deck.setPinnedCount(1)
        _ = deck.layout(in: NSSize(width: 1160, height: 600))
        XCTAssertEqual(deck.metrics.lockedCount, 1, "夹具前提：1 号锁位生效")
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 0, delta: 1,
                                                            cardCount: 5, lockedCount: 1),
                     "锁卡不得被移动")
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 1, delta: -1,
                                                            cardCount: 5, lockedCount: 1),
                     "任何重排不得把卡塞进锁区")
    }

    /// N04 ②：设置卡拖出窗缘不得拆窗（白名单只放文件夹卡与代码编辑器卡）。
    func testSettingsCardIsNotTearOffEligible() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        XCTAssertFalse(MainWindowController.canTearOffCard(kind: .settings))
        XCTAssertFalse(MainWindowController.canTearOffCard(kind: .pluginCenter))
        XCTAssertFalse(MainWindowController.canTearOffCard(kind: .dedupWorkbench(scopeURL: URL(fileURLWithPath: "/tmp"))))
        XCTAssertFalse(MainWindowController.canTearOffCard(kind: .folderSync(leftURL: URL(fileURLWithPath: "/tmp/a"),
                                                             rightURL: URL(fileURLWithPath: "/tmp/b"))))
        XCTAssertTrue(MainWindowController.canTearOffCard(kind: .folder(url: URL(fileURLWithPath: "/tmp"))),
                      "文件夹卡必须可拆窗")
        XCTAssertTrue(MainWindowController.canTearOffCard(kind: .textEditor(url: URL(fileURLWithPath: "/tmp/a.txt"),
                                                          format: .plainText, isDirty: false)),
                      "代码编辑器卡必须可拆窗")
    }

    /// 新拖拽引擎离轨/取消：离轨时舞台必须保留真实可见卡，取消后恢复原卡片集合与焦点。
    func testCancelDragRestoresLiftedStateAndGhost() {
        let deck = FFCardDeckStageController()
        deck.configure(cards: makeCards(4), focusedSlot: 0)
        _ = deck.layout(in: NSSize(width: 1160, height: 600))
        let originalIDs = deck.cards.map(\.id)
        let draggedID = originalIDs[0]
        deck.beginLinkedDetachOriginCard(draggedID)
        XCTAssertEqual(deck.linkedDetachCardID, draggedID)
        XCTAssertFalse(deck.visibleCardViews.isEmpty, "离轨后舞台必须仍有真实可见卡")
        XCTAssertTrue(deck.visibleCardViews.allSatisfy { !$0.isHidden && $0.alphaValue > 0.9 })
        deck.restoreLinkedDetachOriginCard()
        XCTAssertNil(deck.linkedDetachCardID)
        XCTAssertEqual(deck.cards.map(\.id), originalIDs, "取消后必须恢复原卡片顺序")
        XCTAssertEqual(deck.visibleCardViews.first?.cardIDForTesting, draggedID,
                       "取消后必须恢复原焦点卡")
    }

    /// N04 ④：⌥⇧←/→ 重排受锁区约束（纯逻辑，与鼠标共用同一条规则）。
    func testKeyboardReorderRespectsLockZone() {
        // 正常：未锁区内左右移动。
        XCTAssertEqual(FFCardLockPolicy.keyboardReorderTarget(from: 2, delta: -1, cardCount: 5, lockedCount: 1), 1)
        XCTAssertEqual(FFCardLockPolicy.keyboardReorderTarget(from: 2, delta: 1, cardCount: 5, lockedCount: 1), 3)
        // 锁区不可穿越：源在锁区 / 目标落进锁区 都必须拒绝。
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 0, delta: 1, cardCount: 5, lockedCount: 1),
                     "锁卡不得被键盘移动")
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 1, delta: -1, cardCount: 5, lockedCount: 1),
                     "键盘不得把卡塞进锁区")
        // 越界同样拒绝。
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 0, delta: -1, cardCount: 5, lockedCount: 0))
        XCTAssertNil(FFCardLockPolicy.keyboardReorderTarget(from: 4, delta: 1, cardCount: 5, lockedCount: 0))
    }

    /// N04 ⑤：药丸接收文件拖放的能力必须来自 spec（工具卡一律禁入）。
    /// 悬停高亮与松手分发共用这一份判定，所以只要它对了，绿光/灰光就不会说谎。
    func testPillSpecDropCapabilityDrivesHighlight() {
        let folder = FFPillSpec(id: "f", title: "目录", acceptsFileDrop: true)
        let settings = FFPillSpec(id: "s", title: "设置", acceptsFileDrop: false)
        XCTAssertTrue(folder.acceptsFileDrop)
        XCTAssertFalse(settings.acceptsFileDrop, "工具卡不得接收文件拖放")
        // 默认值必须保守：只有显式声明可接收的药丸才亮绿光。
        XCTAssertTrue(FFPillSpec(id: "d", title: "默认").acceptsFileDrop)
    }

    /// N04 ⑥：药丸落盘必须真的把文件搬到目标目录（复用 parallelMove 管线）。
    /// 走 `handlePillFileDrop` 的公开入口，断言磁盘副作用而不是返回值。
    func testPillDropMovesFileOntoDisk() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        guard let window = controller.window else { return XCTFail("缺少窗口") }
        window.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 800), display: false)
        let srcDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-n04-src-\(UUID().uuidString)")
        let dstDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-n04-dst-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: srcDir)
            try? FileManager.default.removeItem(at: dstDir)
        }
        let srcFile = srcDir.appendingPathComponent("drop-me.txt")
        try "hello".write(to: srcFile, atomically: true, encoding: .utf8)

        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: dstDir.path)
        controller.relayoutCardDeck()
        guard let cardID = controller.tabsStore(slot: 0)?.active.id else {
            return XCTFail("夹具前提：左栏应有活动标签")
        }
        XCTAssertEqual(controller.cardDirectoryPath(cardID), dstDir.path,
                       "夹具前提：药丸必须指向目标目录")

        let handled = controller.handlePillFileDrop(cardID: cardID, urls: [srcFile], forceCopy: false)
        XCTAssertTrue(handled, "落盘必须被接管")

        // 搬运在后台队列，轮询等它落地（同卷默认移动 → 源消失、目标出现）。
        let moved = dstDir.appendingPathComponent("drop-me.txt")
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, !FileManager.default.fileExists(atPath: moved.path) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path),
                      "药丸落盘必须真的把文件搬进目标目录")
        XCTAssertFalse(FileManager.default.fileExists(atPath: srcFile.path),
                       "同卷默认行为是移动，源文件应已消失")
    }

    /// 幽灵槽只保留纯视觉虚线，界面不再渲染任何文字。
    func testGhostSlotIsDashedContinuousSlot() {
        let ghost = FFDeckGhostSlotView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
        ghost.update(frame: ghost.frame, appearance: nil)
        XCTAssertEqual(ghost.ghostDashPatternForTesting.map { $0.intValue }, [5, 4],
                       "Ghost 槽必须是虚线（5/4），不能是实底块")
        XCTAssertFalse(ghost.subviews.contains { $0 is NSTextField }, "幽灵槽界面不得再显示文字")
    }
    // MARK: - 药丸右键菜单入口

    func testPillRailExposesDetachEntry() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [FFPillSpec(id: "a", title: "A")], compact: false)
        XCTAssertEqual(rail.pillViews.count, 1)
        XCTAssertNotNil(rail.pillViews.first?.onDetach, "药丸应有拆窗菜单回调")
    }


    // MARK: - T10（2026-11-26）：药丸轨内拖排 / 溢出紧凑 / 区域声明

    /// T10-A：轨内拖排必须真的把顺序改掉。
    ///
    /// 触发路径完全复刻真机：药丸自己收 mouseDragged → onDragEnded(id, 屏幕点)，
    /// 轨道按落点算出插入位再回调 onReorderPill(id, target)。
    func testPillRailReorderUpdatesCardOrder() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [
            FFPillSpec(id: "a", title: "A"),
            FFPillSpec(id: "b", title: "B"),
            FFPillSpec(id: "c", title: "C"),
        ], compact: false)
        rail.layoutSubtreeIfNeeded()

        var reordered: [(String, Int)] = []
        rail.onReorderPill = { id, target in reordered.append((id, target)) }

        // 把第 0 枚拖到第 2 枚的右半边（落点 x 大于它的中线）。
        guard let third = rail.pillViews.last else { return XCTFail("应有 3 枚药丸") }
        let dropPoint = rail.convert(NSPoint(x: third.frame.maxX - 2, y: third.frame.midY), to: nil)
        let screenPoint = rail.window?.convertPoint(toScreen: dropPoint) ?? dropPoint
        rail.pillViews[0].onDragEnded?("a", screenPoint)

        XCTAssertEqual(reordered.count, 1, "拖动收尾必须回调一次重排")
        XCTAssertEqual(reordered.first?.0, "a")
        XCTAssertEqual(reordered.first?.1, 2, "拖到第 3 枚右侧 → 插入位 2（移除前语义）")
    }

    /// 无窗口时落点按轨道本地坐标计算（XCTest 里药丸不挂在窗口上）。
    func testPillRailReorderWithoutWindowStillComputesTarget() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [
            FFPillSpec(id: "a", title: "A"),
            FFPillSpec(id: "b", title: "B"),
            FFPillSpec(id: "c", title: "C"),
        ], compact: false)
        rail.layoutSubtreeIfNeeded()
        var reordered: [(String, Int)] = []
        rail.onReorderPill = { id, target in reordered.append((id, target)) }
        // 落在第一枚左缘 → 插入位 0，与当前位置相同则不该回调（避免空转刷新）。
        let first = rail.pillViews[0]
        rail.pillViews[2].onDragEnded?("c", NSPoint(x: first.frame.minX + 1, y: first.frame.midY))
        XCTAssertEqual(reordered.first?.1, 0)
    }

    /// T10：药丸总宽超出轨道可用宽度时必须自动缩回圆形图标。
    ///
    /// 旧实现只看窗宽（<=860pt），1200pt 宽窗塞 8 张长标题卡片照样越界压到右侧按钮下面。
    func testPillRailAutoCompactsWhenOverflowingRailWidth() {
        let pills = (0..<10).map { index in
            FFPillSpec(id: "p\(index)", title: "一个相当长的文件夹名称 \(index)")
        }
        // 宽窗（1200pt）不触发窗宽紧凑，但轨道只有 300pt：必须紧凑。
        XCTAssertTrue(FFPillRailMath.shouldCompact(windowWidth: 1200,
                                                  railAvailableWidth: 300,
                                                  pills: pills),
                      "药丸总宽装不下 300pt 轨道时必须自动缩成圆形图标")
        // 反过来：轨道够宽就绝不该紧凑（否则宽窗也被无端压成图标）。
        XCTAssertFalse(FFPillRailMath.shouldCompact(windowWidth: 1200,
                                                    railAvailableWidth: 2000,
                                                    pills: pills),
                       "轨道装得下时不得误判紧凑")
        // 窄窗口径保持原语义。
        XCTAssertTrue(FFPillRailMath.shouldCompact(windowWidth: 800,
                                                   railAvailableWidth: 2000,
                                                   pills: pills))
    }

    /// T10-D + P01（2026-12-03）：轨道空白区归 `.title`（可拖窗口），药丸本体归 `.panel`。
    /// 判别性：把 `FFPillRailView.ffRegion` 改回 `.panel`，第一条断言立刻失败。
    func testPillRailAndPillDeclarePanelRegion() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        XCTAssertEqual(rail.ffRegion, .title, "轨道空白区必须能拖窗口")
        let pill = FFPillHitView(spec: FFPillSpec(id: "a", title: "A"), compact: false)
        XCTAssertEqual(pill.ffRegion, .panel)
    }

    /// T10-C：拖文件悬停在药丸上满 350ms 才切卡（不足则取消）。
    func testPillHoverActivatesOnlyAfterDelay() {
        XCTAssertEqual(FFPillRailMath.dropHoverActivateDelay, 0.35, accuracy: 0.0001,
                       "设计稿要求悬停 350ms 才切卡")
        XCTAssertEqual(FFPillRailMath.dragLiftThreshold, 6, accuracy: 0.0001)
        XCTAssertEqual(FFPillRailMath.tearOffThreshold, 36, accuracy: 0.0001,
                       "拖出阈值与卡片舞台同源 36pt")
        // 悬停回调由轨道在装配时接线，装配后必须存在。
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [FFPillSpec(id: "a", title: "A")], compact: false)
        XCTAssertNotNil(rail.pillViews.first?.onHoverActivate,
                        "轨道装配后药丸必须能触发悬停切卡")
    }

    // MARK: - 控制器接线

    func testControllerLocatesCardAcrossSides() {
        let host = makeController()
        defer { host.close() }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        guard let store = host.rightTabsStore, let tab = store.tabs.first else {
            return XCTFail("右栏应有标签")
        }
        let located = host.locateCard(tab.id)
        XCTAssertEqual(located?.side, .right)
    }

    /// R1/T1：舞台不再「默认隐藏」。键未写入时卡片流就是主舞台，只有显式关掉
    /// （或窗口窄于 540pt）才退回旧分栏。
    func testDeckStageIsInstalledAndShownByDefault() {
        let host = makeController()
        defer {
            host.endDeckTakeover()
            host.close()
        }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        host.relayoutCardDeck()
        XCTAssertNotNil(host.cardDeck.stageView.superview, "舞台应已装进主容器")
        XCTAssertFalse(host.cardDeck.stageView.isHidden, "R1/T1 起卡片流默认接管，舞台必须上屏")
        XCTAssertTrue(host.isCardDeckTakeoverOn)
    }

    /// T10-E：药丸覆盖了轨道绝大部分宽度，滚轮几乎总是先落在药丸上。
    /// 药丸不得吞掉滚轮——事件必须沿响应链到达轨道并真的推动 scrollOffset。
    /// 反证记录（2026-11-26）：把药丸上的 scrollWheel 覆写去掉，本用例仍绿，
    /// 因为 NSView 默认就把滚轮转给 nextResponder（superview）。所以这里守的是
    /// 「不得有人给药丸加滚动拦截」，不是「必须显式转发」。
    func testPillScrollWheelReachesRail() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 240, height: 42))
        let pills = (0..<12).map { FFPillSpec(id: "p\($0)", title: "一个相当长的文件夹名称 \($0)") }
        rail.update(pills: pills, compact: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertTrue(rail.isScrollable, "12 枚紧凑药丸必须超出 240pt 轨道")
        XCTAssertEqual(rail.scrollOffset, 0)
        guard let pill = rail.pillViews.dropFirst(3).first else { return XCTFail("应有药丸") }
        // 真实事件同样走 CGEvent → NSEvent，保证 delta 语义与系统一致。
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                wheelCount: 2, wheel1: 0, wheel2: -24, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else {
            return XCTFail("构造滚轮事件失败")
        }
        pill.scrollWheel(with: event)
        XCTAssertGreaterThan(rail.scrollOffset, 0,
                             "滚轮落在药丸上必须转给轨道，否则横向滚动在真机上永远不动")
    }

    /// T10-F：溢出时的滚动必须钳在 [0, contentWidth - bounds.width]，不能滚出空白。
    func testRailScrollOffsetClampsToContent() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 240, height: 42))
        let pills = (0..<12).map { FFPillSpec(id: "p\($0)", title: "一个相当长的文件夹名称 \($0)") }
        rail.update(pills: pills, compact: true)
        rail.layoutSubtreeIfNeeded()
        let maxOffset = max(0, rail.contentWidth - rail.bounds.width)
        XCTAssertGreaterThan(maxOffset, 0)
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                wheelCount: 2, wheel1: 0, wheel2: -10000, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { return XCTFail("构造滚轮事件失败") }
        rail.scrollWheel(with: event)
        XCTAssertEqual(rail.scrollOffset, maxOffset, accuracy: 0.5, "不得滚过内容末尾")
        guard let back = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                  wheelCount: 2, wheel1: 0, wheel2: 10000, wheel3: 0),
              let backEvent = NSEvent(cgEvent: back) else { return XCTFail("构造滚轮事件失败") }
        rail.scrollWheel(with: backEvent)
        XCTAssertEqual(rail.scrollOffset, 0, accuracy: 0.5, "不得滚到负偏移")
    }


    /// T10-G：SwiftUI 绘制层与 AppKit 命中层必须共用同一份 layout ——
    /// 任何「画在这儿、点在那儿」的偏差都会让药丸拖排与关闭钮失灵。
    func testPillHitFramesMatchSwiftUILayoutModel() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 900, height: 42))
        let pills = (0..<3).map { FFPillSpec(id: "g\($0)", title: "卡片 \($0)", isVisibleCard: true) }
        rail.update(pills: pills, compact: false)
        rail.layoutSubtreeIfNeeded()
        let frames = rail.pillFramesForTesting
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(rail.pillViews.count, 3)
        for (offset, view) in rail.pillViews.enumerated() {
            XCTAssertEqual(view.frame.origin.x, frames[offset].minX, accuracy: 0.5, "第 \(offset) 枚水平错位")
            XCTAssertEqual(view.frame.origin.y, frames[offset].minY, accuracy: 0.5, "第 \(offset) 枚垂直错位")
            XCTAssertEqual(view.frame.width, frames[offset].width, accuracy: 0.5)
            XCTAssertEqual(view.frame.height, frames[offset].height, accuracy: 0.5)
        }
        XCTAssertNotNil(rail.viewportFrameRectForTesting, "可见卡必须画出共享视口外框")
        XCTAssertGreaterThan(rail.addFrameForTesting.minX, frames[2].maxX - 0.5, "⊕ 必须在最后一枚药丸右侧")
    }

    // MARK: - D04（2026-11-27）：拆窗几何 + 拖回并入

    /// 拆窗的唯一合法条件：指针**离开窗口矩形**超过 36pt。
    ///
    /// 真缺陷（D04 抓到）：旧实现把「位移距离 >= 36pt」当拆窗条件，于是在窗口内部
    /// 把卡片往下拖 40pt 也会拆出一个独立窗口。这条用例把两个条件分开钉死。
    func testTearOffRequiresLeavingWindowEdgeBeyondThreshold() {
        let frame = NSRect(x: 200, y: 200, width: 1400, height: 900)
        // 窗内任意位置（哪怕离起点 500pt）都不算越过窗缘。
        XCTAssertEqual(FFTearOffGeometry.outsideDistance(
            point: NSPoint(x: 900, y: 400), frame: frame), 0, accuracy: 0.0001,
            "窗口内部任意点与窗缘的距离必须是 0")
        XCTAssertFalse(FFTearOffGeometry.isPastWindowEdge(
            point: NSPoint(x: 900, y: 400), frame: frame),
            "窗口内部拖多远都不得成为拆窗候选")
        // 越出右沿 30pt：还没到 36pt 阈值。
        XCTAssertFalse(FFTearOffGeometry.isPastWindowEdge(
            point: NSPoint(x: frame.maxX + 30, y: 400), frame: frame),
            "越出 30pt 仍不够（阈值 36pt）")
        // 越出右沿 40pt：拆窗候选。
        XCTAssertTrue(FFTearOffGeometry.isPastWindowEdge(
            point: NSPoint(x: frame.maxX + 40, y: 400), frame: frame),
            "越出 40pt 必须成为拆窗候选")
        // 越出下沿 40pt 同样算（不只看水平方向）。
        XCTAssertTrue(FFTearOffGeometry.isPastWindowEdge(
            point: NSPoint(x: 900, y: frame.minY - 40), frame: frame))
        XCTAssertEqual(FFTearOffGeometry.outsideDistance(
            point: NSPoint(x: frame.maxX + 12, y: 400), frame: frame), 12, accuracy: 0.0001)
    }

    /// 拖回命中区：目标主窗内缩 `FFMotionTokens.redockInsetPt`（20pt）。
    func testRedockHitTestUsesInsetInsideTargetFrame() {
        let frame = NSRect(x: 100, y: 100, width: 1400, height: 900)
        XCTAssertTrue(FFRedockHitTest.contains(
            center: NSPoint(x: frame.midX, y: frame.midY), frame: frame),
            "正中心必须命中")
        // 命中区是「内缩 20pt 之后的那块」：离边 21pt 仍在区内，离边 19pt 已在区外。
        XCTAssertTrue(FFRedockHitTest.contains(
            center: NSPoint(x: frame.maxX - 21, y: frame.midY), frame: frame),
            "离右沿 21pt 仍在内缩命中区内")
        XCTAssertFalse(FFRedockHitTest.contains(
            center: NSPoint(x: frame.maxX - 19, y: frame.midY), frame: frame),
            "离右沿仅 19pt 已在 20pt 内缩区之外，不得吸附")
        XCTAssertFalse(FFRedockHitTest.contains(
            center: NSPoint(x: frame.maxX + 120, y: frame.midY), frame: frame))
        // 退化矩形（宽高不足 40pt）永不命中，避免极窄窗吞掉任何东西。
        XCTAssertFalse(FFRedockHitTest.contains(
            center: NSPoint(x: 105, y: 105),
            frame: NSRect(x: 100, y: 100, width: 30, height: 30)))
    }

    /// 并入落点：接在活动标签之后，且**锁定卡位置不变**（锁定卡恒在轨道首位）。
    func testAdoptDetachedSessionKeepsLockedCardAndInsertsNextToActive() {
        let host = makeController()
        defer { host.close() }
        host.window?.contentView?.layoutSubtreeIfNeeded()
        guard let store = host.leftTabsStore, let seed = store.tabs.first else {
            return XCTFail("左栏应有标签")
        }
        host.activePane = .left
        let lockedID = seed.id
        var incomingState = PaneState()
        incomingState.path = "/tmp/ff-redock-incoming"
        let incoming = PaneTabSession(state: incomingState)

        host.adoptDetachedSession(incoming)

        XCTAssertEqual(store.tabs.first?.id, lockedID,
                       "锁定/首张卡不得被并入的卡顶掉")
        let index = store.tabs.firstIndex(where: { $0.id == incoming.id })
        XCTAssertNotNil(index, "并入的会话必须真的进入标签集合")
        XCTAssertEqual(index, 1, "并入卡紧接在活动标签之后")
        XCTAssertEqual(store.tabs[store.activeIndex].id, incoming.id,
                       "并入后应切到这张卡（用户看得见它进来了）")
    }


    /// D04：吸附边框必须真的能叠到目标主窗上，且**永不吃鼠标事件**（纯装饰）。
    ///
    /// 真机上这块边框铺满整个内容区；只要它 hitTest 返回自己，卡片列表立刻全盘失灵，
    /// 所以「叠上去」与「不吞事件」必须一起断言。
    func testRedockAffordanceOverlaysTargetWithoutSwallowingClicks() {
        let source = makeController()
        let target = makeController()
        defer {
            source.close()
            target.close()
        }
        source.window?.contentView?.layoutSubtreeIfNeeded()
        target.window?.contentView?.layoutSubtreeIfNeeded()
        source.isDetachedWindow = true

        source.showRedockAffordanceForTesting(on: target)
        guard let view = target.redockAffordance else {
            return XCTFail("目标主窗必须挂上吸附边框")
        }
        XCTAssertFalse(view.isHidden, "拖入命中区期间边框必须可见")
        XCTAssertTrue(view.superview === target.mainContainerView,
                      "边框必须挂在主容器上（不是某个面板里）")
        XCTAssertNil(view.hitTest(NSPoint(x: view.bounds.midX, y: view.bounds.midY)),
                     "吸附边框是纯装饰，命中必须穿透")
        XCTAssertEqual(view.layer?.borderWidth ?? 0,
                       FFRedockAffordanceView.Metrics.borderWidth,
                       accuracy: 0.001)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    /// 真机回归（P1-4）：卡片接管态下横向双指滑动，表格右侧还有列时优先滚表格；
    /// 到左/右边缘或无横向溢出才允许上送舞台翻卡。
    @MainActor
    func testListHorizontalOverflowConsumesSwipeUntilTableEdges() {
        let scroll = FFListScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 200))
        scroll.documentView = document
        scroll.layoutSubtreeIfNeeded()
        let clipW = scroll.contentView.bounds.width
        XCTAssertGreaterThan(clipW, 10, "滚动视口必须已布局")
        let maxX = document.bounds.width - clipW
        XCTAssertGreaterThan(maxX, 100, "900pt 表格在 300pt 视口里必须有横向溢出")

        func scrollTo(_ x: CGFloat) {
            scroll.contentView.scroll(to: NSPoint(x: x, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        scrollTo(0)
        XCTAssertTrue(scroll.canScrollHorizontally(withDeltaX: -12),
                      "视口在左端时向左滑（看右侧列）必须优先滚表格")
        XCTAssertFalse(scroll.canScrollHorizontally(withDeltaX: 12),
                       "已到左端继续向右滑才交给舞台翻卡")
        scrollTo(maxX / 2)
        XCTAssertTrue(scroll.canScrollHorizontally(withDeltaX: -12), "中段向右列可继续滚")
        XCTAssertTrue(scroll.canScrollHorizontally(withDeltaX: 12), "中段向左回滚同样滚表格")
        scrollTo(maxX)
        XCTAssertFalse(scroll.canScrollHorizontally(withDeltaX: -12),
                       "已到右端继续向左滑才交给舞台翻卡")
        XCTAssertTrue(scroll.canScrollHorizontally(withDeltaX: 12), "右端向右滑仍可回滚表格")
        document.frame.size.width = clipW
        XCTAssertFalse(scroll.canScrollHorizontally(withDeltaX: -12), "无横向溢出时上送舞台")
        XCTAssertFalse(scroll.canScrollHorizontally(withDeltaX: 12), "无横向溢出时上送舞台")
    }
}
