import AppKit
import XCTest
@testable import FlowFinder

final class FFShellLayoutTests: XCTestCase {

    /// R1/T1 之后卡片流默认接管操作区：真内容被搬进卡片 contentView，
    /// 原包裹视图（FFCardWrapperView）里就不再直接挂着面板容器。
    /// 本类全部断言的是**经典双栏几何**（容器 → 裁切层 → 列表/详情栏这一条视图链），
    /// 因此统一在本类内关掉卡片流，测完还原。
    override func setUp() {
        super.setUp()
        UserDefaults.standard.set(false, forKey: FFDeckPresentationPolicy.preferenceKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        super.tearDown()
    }

    /// P1：窄面板下名称列不得被类型/日期挤到比它们更窄。
    func testNameColumnFloorIsFortyPercentWithMinimum() {
        XCTAssertEqual(FFColumnFitPolicy.nameFloor(available: 300), 160, accuracy: 0.1)
        XCTAssertEqual(FFColumnFitPolicy.nameFloor(available: 500), 200, accuracy: 0.1)
        XCTAssertEqual(FFColumnFitPolicy.nameFloor(available: 1000), 400, accuracy: 0.1)
    }

    func testActivePaneUsesTwoPointEdge() {
        let border = FFActivePaneBorderView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertEqual(FFVisualTokens.activePaneEdge, 2)
        XCTAssertEqual(border.edgeHeight, 2)
    }


    func testSingleTabRemainsVisible() {
        let strip = PaneTabStripView(frame: NSRect(x: 0, y: 0, width: 400, height: 28))
        strip.refresh(sessions: [PaneTabSession(state: PaneState(path: "/tmp"))], activeIndex: 0)
        XCTAssertEqual(strip.allTabItems().count, 1)
        XCTAssertFalse(strip.isHidden)
    }

    func testHostAppDetectsXCTestIsolation() {
        XCTAssertTrue(MainWindowController.isRunningTests,
                      "测试宿主必须识别 XCTest，避免写入用户级启动路径")
    }

    @MainActor
    func testDockReservesListBottomInset() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // Wave 1：底坞高度真源只有 FFUnifiedDockMetrics（44 / 76 / 245）。
        let model = controller.windowDockCoordinator.model
        XCTAssertEqual(model.dockHeight, FFUnifiedDockMetrics.pillHeight)
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting,
                       FFDockLayoutContract.bottomOverlayInset(barHeight: model.dockHeight),
                       accuracy: 1,
                       "收起态列表底部应按契约避让（栏高 + 浮空量，且不低于档位下限）")
        model.setState(.expanded)
        controller.refreshWindowDock()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // Wave 4B · W4B-0.14 → P2-5：展开态高度完全由内容真实需求决定（上限 360）。
        // 旧口径「不低于 245」是强制兜底，已被去掉：空/少内容应真实收紧到 245 以下。
        let expectedExpanded = FFUnifiedDockMetrics.expandedHeight(
            forContent: model.inspectorContent,
            cardWidth: model.cardWidth,
            thumbEdge: model.inspectorThumbEdge,
            available: 0)
        XCTAssertEqual(model.dockHeight, expectedExpanded, accuracy: 0.5,
                       "展开态高度必须与真实内容需求一致（实测 \(model.dockHeight) / 需求 \(expectedExpanded)）")
        XCTAssertGreaterThan(model.dockHeight, 0, "展开态必须具有正的实测高度")
        XCTAssertLessThanOrEqual(model.dockHeight, FFDockLayoutContract.expandedHeightMax + 0.5,
                                 "展开态不得超过 360pt 上限（实测 \(model.dockHeight)）")
    }

    func testSingleDualRoundTripKeepsSidebarWidth() {
        let defaults = UserDefaults.standard
        let oldHidden = defaults.object(forKey: "sidebar_hidden")
        defaults.removeObject(forKey: "sidebar_hidden")
        defer {
            if let oldHidden {
                defaults.set(oldHidden, forKey: "sidebar_hidden")
            } else {
                defaults.removeObject(forKey: "sidebar_hidden")
            }
        }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let sidebarBefore = controller.sidebarView.frame.width
        XCTAssertGreaterThan(sidebarBefore, 100)

        controller.isSinglePaneMode = true
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.sidebarView.frame.width, sidebarBefore, accuracy: 1,
                       "双→单侧栏宽度不得变化")

        controller.isSinglePaneMode = false
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.sidebarView.frame.width, sidebarBefore, accuracy: 1,
                       "单→双侧栏宽度不得变化")
    }

    func testWindowResizeKeepsSidebarAndEqualPaneRatio() {
        let defaults = UserDefaults.standard
        let oldHidden = defaults.object(forKey: "sidebar_hidden")
        let oldPaneLeft = defaults.object(forKey: "pane_left_width")
        defaults.removeObject(forKey: "sidebar_hidden")
        defaults.removeObject(forKey: "pane_left_width")
        defer {
            if let oldHidden {
                defaults.set(oldHidden, forKey: "sidebar_hidden")
            } else {
                defaults.removeObject(forKey: "sidebar_hidden")
            }
            if let oldPaneLeft {
                defaults.set(oldPaneLeft, forKey: "pane_left_width")
            } else {
                defaults.removeObject(forKey: "pane_left_width")
            }
        }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let sidebarBefore = controller.sidebarView.frame.width
        XCTAssertGreaterThan(sidebarBefore, 100)

        guard let window = controller.window else { return XCTFail("缺少窗口") }
        var frame = window.frame
        frame.size.width = 1200
        window.setFrame(frame, display: true)
        controller.applyProportionalPaneWidths()
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(controller.sidebarView.frame.width, sidebarBefore, accuracy: 1,
                       "窗口缩放不得改变侧栏宽度")
        let widths = controller.paneSplitView.arrangedSubviews.map(\.frame.width)
        XCTAssertEqual(widths.count, 2)
        XCTAssertEqual(widths[0], widths[1], accuracy: 2,
                       "默认 50/50 比例在窗口缩放后应保持，实际 \(widths)")
    }

    func testSingleToDualRestoresBothPaneWidths() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }

        controller.isSinglePaneMode = false
        controller.applyPaneMode()
        controller.paneSplitView.layoutSubtreeIfNeeded()

        let widths = controller.paneSplitView.arrangedSubviews.map(\.frame.width)
        XCTAssertEqual(widths.count, 2, "双栏模式必须有两块面板")
        XCTAssertTrue(widths.allSatisfy { $0 > 100 },
                      "单→双切换后两块面板都应有可见宽度，实际 \(widths)")
    }

    func testTabCloseHitTargetIs24() {
        XCTAssertEqual(FFTabMetrics.closeVisualSize, 20)
        XCTAssertGreaterThanOrEqual(FFTabMetrics.closeHitSize, 24)
    }

    func testSidebarMinimumIs180() {
        XCTAssertGreaterThanOrEqual(MainWindowController.sidebarMinWidth, 180)
    }

    /// Plan 10A · T6：设置窗 / 搜索面板 / 任务面板三套 AppKit 独立窗已物理删除，
    /// 只剩查重与批量重命名两个真辅助窗。断言口径不变：**仍然存在的**每个辅助窗
    /// 都必须响应 ⌘W（删掉的三者不再需要 ⌘W —— 它们已经没有任何窗口）。
    func testAuxiliaryWindowsHandleCmdW() {
        let selector = #selector(MainWindowController.menuCloseTab(_:))
        let controllers: [NSWindowController] = [
            DuplicateScanWindowController.shared,
            BatchRenameWindowController.shared,
        ]
        for controller in controllers {
            XCTAssertTrue(controller.responds(to: selector),
                          "\(type(of: controller)) 应响应 ⌘W 关闭自身窗口")
        }
    }

    /// v0.8.1 Task 1.1：主窗最小宽度降到 540（架构文档红线 1，MIN_WIN_W=540）。
    /// 旧口径「侧栏 180 + 两个 400 面板 + 32 边距 = 1012，取 1060」作废；
    /// 540 下分栏最小宽度由 FFPaneWidthMath.effectiveMin 自动软降到 360。
    func testDualPaneMinWidthFits540Window() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }

        XCTAssertEqual(controller.window?.minSize.width, 540)
        XCTAssertEqual(controller.window?.minSize.height, 420)
        XCTAssertEqual(controller.window?.minSize.width, FFDeckLayoutMath.minWindowWidth)
        XCTAssertLessThanOrEqual(FFPaneWidthMath.effectiveMin(total: 540), 360,
                                 "540 窗口下分栏最小宽度必须软降到 360，否则放不下")
    }

    func testDualPaneSplitViewAllows400PaneAtAnyWidth() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }

        XCTAssertEqual(FFDividerGlowMath.minPaneWidth, 400)
        XCTAssertEqual(
            controller.splitView(controller.paneSplitView,
                                 constrainMinCoordinate: 0,
                                 ofSubviewAt: 1),
            400,
            "分栏最小坐标应使用 400，而不是旧的 450"
        )
    }

    @MainActor
    func testPaneContentIsClippedToContinuousPanelRadius() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }

        guard let container = controller.leftPaneContainer,
              let clip = container.subviews.compactMap({ $0 as? FFPaneContentClipView }).first else {
            return XCTFail("操作面板缺少内容裁切层")
        }
        XCTAssertEqual(clip.layer?.cornerRadius ?? 0, FFVisualTokens.Radius.panel, accuracy: 0.1)
        XCTAssertEqual(clip.layer?.cornerCurve, .continuous)
        XCTAssertTrue(clip.layer?.masksToBounds ?? false)
        XCTAssertTrue(controller.leftPaneToolbar.isDescendant(of: clip),
                      "工具栏必须位于裁切层内，否则会盖住卡片圆角")
        // Wave 1：底坞不在面板容器里，改为断言窗口级宿主已挂载。
        XCTAssertNotNil(controller.windowDockCoordinator.host.superview)
    }

    func testSinglePaneActivePaneSwitchFillsSplit() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        controller.activePane = .right
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let split = controller.paneSplitView!
        XCTAssertEqual(split.arrangedSubviews.count, 1, "单栏切换活动面板后只能有一块面板")
        let visible = split.arrangedSubviews[0]
        XCTAssertEqual(visible.frame.width, split.bounds.width, accuracy: 1,
                       "可见面板必须填满分栏宽度，实际 \(visible.frame) vs \(split.bounds)")
        XCTAssertEqual(visible.frame.height, split.bounds.height, accuracy: 1,
                       "可见面板必须填满分栏高度，实际 \(visible.frame) vs \(split.bounds)")
    }

    func testGlobalTopBarOrderAndSharedCenterline() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.updateGlobalTopBarLayout()

        guard let bar = controller.globalTopBar else {
            return XCTFail("缺少窗口级全局顶栏")
        }
        XCTAssertEqual(bar.frame.height, FFTopBarMetrics.height, accuracy: 1,
                       "顶栏高度应为 42pt（v0.8.1 Task 1.1）")
        // T06：右簇收敛成 3 枚（总览 / 工具菜单 / 设置）；日夜切换已撤下顶栏，
        // 「单双栏」不在常驻位，标签组常隐、导航交给药丸轨道。
        let ordered: [NSView] = [bar.sidebarButton,
                                 bar.pillRail,
                                 bar.overviewButton,
                                 bar.toolsMenuButton,
                                 bar.settingsButton]
        let minXs = ordered.map { $0.convert($0.bounds, to: bar).minX }
        XCTAssertEqual(minXs, minXs.sorted(),
                       "顶栏顺序必须是 侧栏→药丸轨道→总览→工具菜单→深浅色→设置，实际 \(minXs)")
        // 中线只校验左右两簇的常驻圆钮（药丸轨道是满高中线带，不参与）。
        for view in [bar.sidebarButton, bar.overviewButton,
                     bar.toolsMenuButton, bar.settingsButton] {
            let rect = view.convert(view.bounds, to: bar)
            XCTAssertEqual(bar.bounds.height - rect.midY, FFTopBarMetrics.centerline,
                           accuracy: 1,
                           "\(type(of: view)) 未对齐 21pt 中线（\(rect)）")
        }
        XCTAssertGreaterThan(bar.pillRail.frame.width, 100, "药丸轨道必须占住中部")
    }

    func testSinglePaneShowsOnlyActivePaneTabStrip() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        controller.activePane = .right
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.updateGlobalTopBarLayout()
        let topBarExp = expectation(description: "top bar intrinsic refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { topBarExp.fulfill() }
        wait(for: [topBarExp], timeout: 1.0)
        controller.updateGlobalTopBarLayout()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let bar = controller.globalTopBar!
        // v0.8.1 Task 1.1：中部导航改为药丸轨道，标签组默认隐藏。
        XCTAssertTrue(bar.leftTabStrip.isHidden, "Task 1.1 起标签组常隐，导航交给药丸轨道")
        XCTAssertTrue(bar.rightTabStrip.isHidden, "Task 1.1 起标签组常隐，导航交给药丸轨道")
        XCTAssertFalse(bar.pillRail.isHidden, "药丸轨道必须可见")
        XCTAssertEqual(bar.currentPills.count, 1, "单栏右侧时药丸只映射右侧标签")
        // R1/T6：右侧工具簇首钮现在是 overviewButton（searchButton 不再上屏）。
        XCTAssertLessThanOrEqual(bar.pillRail.frame.maxX,
                                 bar.overviewButton.frame.minX,
                                 "药丸轨道不能压到右侧工具簇")
    }

    /// R4-19：切到单面板后，被收起那一栏的标签必须整组消失，
    /// 既不能留在标签条上成为点不到的死条目，也不能混进可见那一栏的标签组。
    func testCollapsedPaneTabsDisappearInSinglePaneMode() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(controller.newTab(in: .left, path: "/tmp/ff-r419-left"))
        XCTAssertTrue(controller.newTab(in: .right, path: "/tmp/ff-r419-right"))
        controller.updateGlobalTopBarLayout()

        let bar = controller.globalTopBar!
        let leftTitles = bar.leftTabStrip.allTabItems().map(\.titleText)
        let rightTitles = bar.rightTabStrip.allTabItems().map(\.titleText)
        XCTAssertTrue(leftTitles.contains("ff-r419-left"), "双栏时左标签组应有左栏新建的标签：\(leftTitles)")
        XCTAssertFalse(leftTitles.contains("ff-r419-right"), "左标签组不得混入右栏标签：\(leftTitles)")
        XCTAssertTrue(rightTitles.contains("ff-r419-right"), "双栏时右标签组应有右栏新建的标签：\(rightTitles)")
        XCTAssertFalse(rightTitles.contains("ff-r419-left"), "右标签组不得混入左栏标签：\(rightTitles)")

        controller.isSinglePaneMode = true
        controller.activePane = .left
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.updateGlobalTopBarLayout()

        XCTAssertTrue(bar.rightTabStrip.isHidden,
                      "单栏左侧时右标签组必须整组隐藏（R4-19）")
        // v0.8.1 Task 1.1：中部导航真源换成药丸轨道——单栏时轨道只映射活动侧标签，
        // 被收起那一栏的药丸必须一枚都不出现（R4-19 在新导航上的等价断言）。
        let singleTitles = bar.currentPills.map(\.title)
        XCTAssertTrue(singleTitles.contains("ff-r419-left"),
                      "单栏左侧时药丸必须映射左侧标签：\(singleTitles)")
        XCTAssertFalse(singleTitles.contains("ff-r419-right"),
                       "单栏左侧时药丸不得出现被收起面板的标签（R4-19）：\(singleTitles)")
        XCTAssertFalse(bar.leftTabStrip.allTabItems().map(\.titleText).contains("ff-r419-right"),
                       "可见标签组里不得出现被收起面板的标签（R4-19）")

        // 隐藏只是收起：标签数据要保住，切回双栏时两侧药丸原样还原
        controller.isSinglePaneMode = false
        controller.applyPaneMode()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.updateGlobalTopBarLayout()
        let dualTitles = bar.currentPills.map(\.title)
        XCTAssertTrue(dualTitles.contains("ff-r419-left"),
                      "切回双栏后左侧药丸要回来：\(dualTitles)")
        XCTAssertTrue(dualTitles.contains("ff-r419-right"),
                      "切回双栏后被收起期间保住的标签必须还原：\(dualTitles)")
        XCTAssertTrue(bar.rightTabStrip.allTabItems().map(\.titleText).contains("ff-r419-right"),
                      "切回双栏后右标签组数据仍在")
    }

    func testHiddenSidebarKeepsPaneToolbarAtEightAndTabsClearControls() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        controller.setSidebarVisible(false, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.updateGlobalTopBarLayout()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let topBarExp = expectation(description: "top bar intrinsic refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { topBarExp.fulfill() }
        wait(for: [topBarExp], timeout: 1.0)
        controller.updateGlobalTopBarLayout()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(controller.leftPaneToolbar.leadingInset, 8, accuracy: 0.1,
                       "隐藏侧栏后左侧面板工具栏仍应保持 8pt 缩进")
        XCTAssertEqual(controller.rightPaneToolbar.leadingInset, 8, accuracy: 0.1,
                       "右侧面板工具栏不应被隐藏侧栏推到 112")
        guard let bar = controller.globalTopBar else {
            return XCTFail("缺少全局顶栏")
        }
        let strip = bar.leftTabStrip
        XCTAssertGreaterThan(strip.frame.minX, bar.sidebarButton.frame.maxX,
                             "隐藏侧栏后标签组必须让开工具/侧栏按钮（\(strip.frame) vs \(bar.sidebarButton.frame)）")
        XCTAssertGreaterThan(strip.frame.width, 100)
    }

    func testGlobalTopBarFullScreenUsesSixteenPointMargins() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        controller.globalTopBar.fullScreenOverride = true
        controller.updateGlobalTopBarLayout()
        controller.globalTopBar.layoutSubtreeIfNeeded()

        let bar = controller.globalTopBar!
        // R1-B 任务 7：8 槽位顺序为「红绿灯 → ‹› → 侧栏折叠 → 左标签组 →
        // 右标签组 → 搜索 → 日夜 → 单双」。全屏时红绿灯不占位，最左的真实控件
        // 已是后退按钮；侧栏按钮紧随 ‹› 之后，不再是左缘。旧断言按新规格改写。
        XCTAssertEqual(bar.sidebarButton.frame.minX, 16, accuracy: 1,
                       "全屏顶栏左缘应为 16（Plan 09.3 顺序 ◧ → ‹ → › → ↑）")
        XCTAssertLessThan(bar.sidebarButton.frame.minX, bar.backButton.frame.minX,
                          "侧栏折叠必须排在后退之前")
        XCTAssertLessThan(bar.backButton.frame.minX, bar.forwardButton.frame.minX,
                          "后退必须排在前进之前")
        // Plan 09.3：撤销撤下顶栏，`↑ 上一级` 接在前进右侧。
        XCTAssertLessThan(bar.forwardButton.frame.minX, bar.goUpButton.frame.minX,
                          "前进必须排在「上一级」之前")
        XCTAssertEqual(bar.settingsButton.frame.maxX, bar.bounds.width - 16, accuracy: 1,
                       "全屏顶栏右缘应为 16（设置钉在最后）")
    }

    func testTrafficLightsAlignToTopBarCenterline() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.alignTrafficLightsToTopBar()

        guard let window = controller.window,
              let content = window.contentView else {
            return XCTFail("缺少窗口内容视图")
        }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type),
                  let superview = button.superview else {
                return XCTFail("缺少系统窗口按钮 \(type)")
            }
            let center = superview.convert(
                NSPoint(x: button.frame.midX, y: button.frame.midY), to: content)
            XCTAssertEqual(content.bounds.height - center.y,
                           FFTopBarMetrics.centerline,
                           accuracy: 1.5,
                           "红绿灯未对齐 18pt 中线：\(type) center=\(center)")
        }
    }

    func testLayoutDiagnosticsReportNoAnomaliesOnHealthyWindow() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(controller.layoutAnomalies(phase: "健康窗口"), [],
                       "布局诊断不能对健康窗口误报：\(controller.layoutSummary())")
    }

    // MARK: - Phase 0：图二「操作区空白 / 详情栏悬空」布局回归

    func testNewWindowCanPrepareFirstFrameBeforeShow() {
        let defaults = UserDefaults.standard
        let oldHidden = defaults.object(forKey: "sidebar_hidden")
        defaults.removeObject(forKey: "sidebar_hidden")
        // 侧栏宽度同样来自共享偏好域（com.flowfinder.native，与真机同 bundle id）。
        // 真机拖动侧栏会写入 sidebar_width（如走查后 183.5 → 首帧 1400-183.5=1216.5
        // 使本测试的上界失效，2026-11-01 全量）。移除后回落到代码默认值。
        // v0.8.1 Task 3.1 后默认宽是 192（不是 220）：1400-192=1208，
        // 所以上界不能写死 1200——改用「窗宽 − 侧栏最小宽」表达真实约束（= 1220）。
        let oldSidebarWidth = defaults.object(forKey: "sidebar_width")
        defaults.removeObject(forKey: "sidebar_width")
        // 分栏宽度同样会落盘：真机拖动分栏把它写成 400 之后，「首帧左栏 > 400pt」
        // 这条断言就恒假 —— 不是布局坏了，是用例读到了用户态。这里一并清掉再恢复。
        let oldPaneLeftWidth = defaults.object(forKey: "pane_left_width")
        defaults.removeObject(forKey: "pane_left_width")
        defer {
            if let oldHidden {
                defaults.set(oldHidden, forKey: "sidebar_hidden")
            } else {
                defaults.removeObject(forKey: "sidebar_hidden")
            }
            if let oldSidebarWidth {
                defaults.set(oldSidebarWidth, forKey: "sidebar_width")
            } else {
                defaults.removeObject(forKey: "sidebar_width")
            }
            if let oldPaneLeftWidth {
                defaults.set(oldPaneLeftWidth, forKey: "pane_left_width")
            } else {
                defaults.removeObject(forKey: "pane_left_width")
            }
        }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.prepareForInitialDisplay()

        let width = controller.paneSplitView.bounds.width
        XCTAssertGreaterThan(width, 900,
                             "新窗口首帧不应停在 50/50 的 700pt（实际 \(width)）")
        // 上界随侧栏宽度联动：窗宽 1400 减去侧栏最小宽 180 = 1220（容 1pt 分栏误差）。
        XCTAssertLessThan(width, 1400 - MainWindowController.sidebarMinWidth + 1,
                          "侧栏不能比最小宽还窄（实际 \(width)）")
        XCTAssertGreaterThan(controller.paneSplitView.arrangedSubviews[0].frame.width, 400)
    }

    @MainActor
    func testNewWindowLaysOutVisibleContentBeforeShow() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let split = controller.paneSplitView!
        XCTAssertEqual(split.arrangedSubviews.count, 1,
                       "新窗口显示前必须只排列一块可见面板")
        XCTAssertTrue(controller.window?.isVisible == false,
                      "本测试验证 show 之前的布局，窗口不应提前显示")
        assertVisiblePaneFillsSplit(controller, split: split, phase: "新窗口显示前")
        assertActivePaneContentLaidOut(controller, phase: "新窗口显示前")
    }

    @MainActor
    func testAlternatingSidebarAndPaneModeKeepsContentLaidOut() {
        let defaults = UserDefaults.standard
        let oldSidebarHidden = defaults.object(forKey: "sidebar_hidden")
        defer {
            if let oldSidebarHidden {
                defaults.set(oldSidebarHidden, forKey: "sidebar_hidden")
            } else {
                defaults.removeObject(forKey: "sidebar_hidden")
            }
        }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        for cycle in 0..<20 {
            controller.setSidebarVisible(false, animated: false)
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            assertDualPaneContentLaidOut(controller, phase: "第 \(cycle) 轮隐藏侧栏")

            controller.activePane = (cycle % 2 == 0) ? .right : .left
            controller.isSinglePaneMode = true
            controller.applyPaneMode()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            let split = controller.paneSplitView!
            XCTAssertEqual(split.arrangedSubviews.count, 1,
                           "第 \(cycle) 轮单栏只能排列一块面板")
            assertVisiblePaneFillsSplit(controller, split: split, phase: "第 \(cycle) 轮单栏")
            assertActivePaneContentLaidOut(controller, phase: "第 \(cycle) 轮单栏")

            controller.setSidebarVisible(true, animated: false)
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            assertActivePaneContentLaidOut(controller, phase: "第 \(cycle) 轮显示侧栏")

            controller.isSinglePaneMode = false
            controller.applyPaneMode()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            assertDualPaneContentLaidOut(controller, phase: "第 \(cycle) 轮双栏")
        }
    }

    @MainActor
    private func assertVisiblePaneFillsSplit(_ controller: MainWindowController,
                                              split: FFSplitView,
                                              phase: String) {
        guard let wrapper = split.arrangedSubviews.first else {
            return XCTFail("\(phase)：分栏里没有可见面板")
        }
        XCTAssertGreaterThan(split.bounds.height, 100, "\(phase)：分栏高度塌陷 \(split.bounds)")
        XCTAssertEqual(wrapper.frame.height, split.bounds.height, accuracy: 1,
                       "\(phase)：面板高度未填满分栏 \(wrapper.frame) vs \(split.bounds)")
        XCTAssertEqual(wrapper.frame.width, split.bounds.width, accuracy: 1,
                       "\(phase)：单栏面板宽度未填满分栏 \(wrapper.frame) vs \(split.bounds)")
        XCTAssertFalse(wrapper.isHidden, "\(phase)：可见面板被标记隐藏")
    }

    @MainActor
    private func assertDualPaneContentLaidOut(_ controller: MainWindowController,
                                               phase: String) {
        let split = controller.paneSplitView!
        XCTAssertEqual(split.arrangedSubviews.count, 2, "\(phase)：双栏必须排列两块面板")
        XCTAssertGreaterThan(split.bounds.height, 100, "\(phase)：分栏高度塌陷 \(split.bounds)")
        for wrapper in split.arrangedSubviews {
            XCTAssertFalse(wrapper.isHidden, "\(phase)：双栏面板被标记隐藏")
            XCTAssertGreaterThan(wrapper.frame.width, 100,
                                 "\(phase)：双栏面板宽度塌陷 \(wrapper.frame)")
            XCTAssertEqual(wrapper.frame.height, split.bounds.height, accuracy: 1,
                           "\(phase)：面板高度未填满分栏 \(wrapper.frame) vs \(split.bounds)")
        }
        assertPaneContentLaidOut(controller,
                                 wrapper: controller.leftPaneWrapper,
                                 side: .left,
                                 phase: phase)
        assertPaneContentLaidOut(controller,
                                 wrapper: controller.rightPaneWrapper,
                                 side: .right,
                                 phase: phase)
    }

    @MainActor
    private func assertActivePaneContentLaidOut(_ controller: MainWindowController,
                                                 phase: String) {
        let wrapper = controller.activePane == .left
            ? controller.leftPaneWrapper
            : controller.rightPaneWrapper
        assertPaneContentLaidOut(controller,
                                 wrapper: wrapper,
                                 side: controller.activePane,
                                 phase: phase)
    }

    @MainActor
    private func assertPaneContentLaidOut(_ controller: MainWindowController,
                                          wrapper: NSView?,
                                          side: PaneSide,
                                          phase: String) {
        guard let wrapper, wrapper.superview != nil else {
            return XCTFail("\(phase)：\(side) 面板不在分栏层级中")
        }
        guard let container = wrapper.subviews.first(where: { view in
            view.subviews.contains { $0 is FFPaneContentClipView }
        }) else {
            return XCTFail("\(phase)：\(side) 面板缺少内容容器")
        }
        guard let clip = container.subviews.compactMap({ $0 as? FFPaneContentClipView }).first,
              let list = side == .left ? controller.leftFileListView : controller.rightFileListView else {
            return XCTFail("\(phase)：\(side) 面板布局组件缺失")
        }

        XCTAssertGreaterThan(container.bounds.height, 100,
                             "\(phase)：\(side) 卡片高度塌陷 \(container.bounds)")
        XCTAssertGreaterThan(clip.frame.height, 100,
                             "\(phase)：\(side) 内容裁切层高度塌陷 \(clip.frame)")
        XCTAssertGreaterThan(list.frame.height, 100,
                             "\(phase)：\(side) 文件列表高度塌陷 \(list.frame)")
        // Wave 1：底坞已上提到窗口顶层，面板内不再有底坞视图可量。
        // 这里改守「底坞绝不能被塞回面板容器」这条结构不变量
        // （塞回去就一定会被卡片圆角裁切切成硬直线，这正是本轮要根除的旧债）。
        let dockHost = controller.windowDockCoordinator.host
        XCTAssertFalse(dockHost.superview === container,
                       "\(phase)：\(side) 底坞不得挂在面板容器里")
    }

    func testViewModePolicyDoesNotReapplySameMode() {
        XCTAssertFalse(FFViewModePolicy.shouldApply(previous: .list, current: .list))
        XCTAssertTrue(FFViewModePolicy.shouldApply(previous: .list, current: .grid))
        XCTAssertTrue(FFViewModePolicy.shouldApply(previous: nil, current: .list))
    }

    // MARK: - 滚动偏移（大标题收起）

    func testListScrollOffsetUsesClipOrigin() {
        XCTAssertEqual(FileListView.verticalOffset(clipOriginY: 0), 0)
        XCTAssertEqual(FileListView.verticalOffset(clipOriginY: 300), 300)
        XCTAssertEqual(FileListView.verticalOffset(clipOriginY: -300), 300)
    }


    // MARK: - C1-v2：26pt 行彻底移除后的反向断言

    func testToolbarIsRemovedAndHidden() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        XCTAssertEqual(toolbar.toolbarHeightForTesting, 0, accuracy: 0.5)
        XCTAssertTrue(toolbar.isHidden)
        XCTAssertEqual(toolbar.keyViewControls().count, 4, "Tab 链只含 Row1 导航四按钮")
        XCTAssertFalse(toolbar.makeDisplaySettingsMenu().items.map(\.title).contains("第二行显示"))
    }

    func testMinimumSizeWindowKeepsNavigationButtons() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        guard let window = controller.window, let content = window.contentView else {
            return XCTFail("缺少窗口")
        }
        var frame = window.frame
        frame.size = NSSize(width: 1060, height: 700)
        window.setFrame(frame, display: false)
        content.layoutSubtreeIfNeeded()
        guard let toolbar = controller.leftPaneToolbar else { return XCTFail("缺少工具栏") }
        XCTAssertEqual(toolbar.toolbarHeightForTesting, 0, accuracy: 0.5)
        XCTAssertTrue(toolbar.isHidden)
        for button in toolbar.navigationButtonsForTesting {
            XCTAssertEqual(button.frame.width, 22, accuracy: 0.5)
        }
    }

    /// 面包屑溢出时整段收起，不得把路径切一半压在省略号下（R4-03 实测「压住刷新按钮」）。
    func testBreadcrumbDropsWholeSegmentsWhenNarrow() throws {
        let bar = BreadcrumbBar(frame: NSRect(x: 0, y: 0, width: 284, height: 24))
        bar.translatesAutoresizingMaskIntoConstraints = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 284, height: 24))
        host.addSubview(bar)
        NSLayoutConstraint.activate([
            // host 无父视图，Auto Layout 不会从它的 frame 推出尺寸约束，必须显式给宽
            host.widthAnchor.constraint(equalToConstant: 284),
            host.heightAnchor.constraint(equalToConstant: 24),
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bar.topAnchor.constraint(equalTo: host.topAnchor),
            bar.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        bar.setPath("/Volumes/Iris-Data/文件管理系统/flowfinder-native/FlowFinder/FlowFinder/UI")
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()

        let segments = bar.segmentButtonsForTesting
        XCTAssertEqual(bar.frame.width, 284, "宿主宽度未生效，测不出溢出")
        XCTAssertTrue(bar.isOverflowingForTesting, "284pt 放不下这条路径，应进入溢出态")
        let visible = segments.filter { !$0.isHiddenOrHasHiddenAncestor }
        XCTAssertFalse(visible.isEmpty, "溢出时当前目录仍要可见")
        XCTAssertEqual(visible.last?.title, segments.last?.title,
                       "最后一段（当前目录）必须始终显示")
        let ellipsis = bar.overflowButtonForTesting
        let ellipsisRight = ellipsis.frame.maxX   // 省略号贴本视图左缘，与 bar 同坐标系
        for segment in visible {
            let inBar = bar.convert(segment.frame, from: try XCTUnwrap(segment.superview))
            XCTAssertGreaterThanOrEqual(inBar.minX, ellipsisRight - 0.5,
                                        "路径段「\(segment.title ?? "")」压在省略号上：\(inBar) vs \(ellipsis.frame)")
        }
    }

    /// 面板太窄被临时收起的列要在「显示列」里说清楚，不能无声消失（R4-03）。
    func testFittedOutColumnsAreMarkedInColumnMenu() throws {
        FFListColumnsState.setFittedOut([.kind], for: .left)
        defer { FFListColumnsState.setFittedOut([], for: .left) }

        let menu = FFListColumnMenu.build(target: nil, action: #selector(NSApplication.terminate(_:)))
        let kind = try XCTUnwrap(menu.items.first { $0.representedObject as? String == "kind" })
        XCTAssertEqual(kind.title, "类型（面板太窄）")

        let name = try XCTUnwrap(menu.items.first { $0.representedObject as? String == "name" })
        XCTAssertEqual(name.title, "名称", "未被收起的列不得加后缀")
    }

    // MARK: - v0.8.1 Task 2.2 双避让（52 / 253 / 188 / 389）

    /// Wave 1：底坞避让真源统一到 `FFDockLayoutContract`，不再有「焦点侧 44 / 非焦点 28」两档。
    ///
    /// 旧用例锁的是三份实例各自的高度与约束常量；现在全窗只有一份 model，
    /// 判据随之收敛到「契约函数 + 唯一 model 的高度」。
    @MainActor
    func testDockAvoidanceMatchesContractWhenTerminalClosed() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setContentSize(NSSize(width: 1400, height: 900))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let model = controller.windowDockCoordinator.model
        XCTAssertEqual(model.dockHeight, FFDockLayoutContract.collapsedHeight)
        // 收起态：44 + 12 = 56，按下限抬到 64。
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5,
                       "收起态内容避让 = 44 + 底边距 12 + 呼吸 12")
        XCTAssertEqual(controller.leftFileListView.scrollerBottomInsetForTesting, 68, accuracy: 0.5,
                       "滚动条轨道避让必须同步，否则滚到底仍被压住")
        XCTAssertEqual(controller.leftFileGridView.bottomOverlayInsetForTesting, 68, accuracy: 0.5)

        // 展开态：245 + 12 = 257。
        // 注意：列表避让由控制器在底坞态变化时**主动下发**（`applyDockBottomAvoidance`），
        // 因此这里必须走控制器的真实入口而不是直接改 model —— 直接改 model 只有底坞会动，
        // 列表仍停在收起态的 64（那正是「底坞长高了但末行被压住」的真机缺陷形态）。
        controller.dockExpandInspector()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // Wave 4B · W4B-0.14 → P2-5：展开态是**内容真实高度**（不再有 245 强制下限，上限 360）。
        // 这条用例真正要守的是「列表避让 = 底坞高度 + 12」这个**关系**，
        // 同时钉住底坞高度必须等于当前内容真实需求（而非旧写死 245）。
        let dockModel = controller.windowDockCoordinator.model
        let expectedExpanded = FFUnifiedDockMetrics.expandedHeight(
            forContent: dockModel.inspectorContent,
            cardWidth: dockModel.cardWidth,
            thumbEdge: dockModel.inspectorThumbEdge,
            available: 0)
        let expandedHeight = dockModel.dockHeight
        XCTAssertEqual(expandedHeight, expectedExpanded, accuracy: 0.5,
                       "展开态高度必须与真实内容需求一致")
        XCTAssertGreaterThan(expandedHeight, 0)
        XCTAssertLessThanOrEqual(expandedHeight, FFDockLayoutContract.expandedHeightMax + 0.5)
        controller.applyDockAvoidanceToAllPanes()
        let expectedInset = FFDockLayoutContract.bottomOverlayInset(barHeight: expandedHeight)
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting,
                       expectedInset, accuracy: 0.5,
                       "展开态内容避让 = 底坞高 + 浮空量（实测高度 \(expandedHeight)）")
        XCTAssertEqual(controller.leftFileListView.scrollerBottomInsetForTesting,
                       expectedInset, accuracy: 0.5)
        XCTAssertEqual(controller.leftFileGridView.bottomOverlayInsetForTesting,
                       expectedInset, accuracy: 0.5)
    }

    /// 终端抽屉打开：底坞整体上移到距底 148pt（H03 浮空量 8 → 12），列表避让加 136。
    @MainActor
    func testDockAvoidanceWhenTerminalDrawerOpen() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setContentSize(NSSize(width: 1400, height: 900))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.setDockTerminalOpen(true)
        XCTAssertTrue(controller.isDockTerminalOpen)
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 204, accuracy: 0.5,
                       "抽屉打开 + 收起药丸 = 44 + 24 + 136")
        XCTAssertEqual(controller.leftFileListView.scrollerBottomInsetForTesting, 204, accuracy: 0.5)
        XCTAssertEqual(controller.leftFileGridView.bottomOverlayInsetForTesting, 204, accuracy: 0.5)
        // 底坞位置由协调器按 terminalOpen 直接算：距底 148 = 12 + 136。
        controller.refreshWindowDock()
        let host = controller.windowDockCoordinator.host
        XCTAssertGreaterThan(host.frame.minY, 0, "底坞必须被抬离卡片底部")

        controller.dockExpandInspector()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // Wave 4C：展开态高度是**内容自适应**（245…360），不再恒为 245。
        // 这条用例要守的是「抽屉打开 → 避让 = 底坞高 + 浮空量 + 抽屉高」这个关系，
        // 因此从实际高度推导期望值，而不是写死 393。
        let expandedHeight = controller.windowDockCoordinator.model.dockHeight
        let baseInset = FFDockLayoutContract.bottomOverlayInset(barHeight: expandedHeight)
        let expected = baseInset + FFDockLayoutContract.terminalDrawerHeight
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting,
                       expected, accuracy: 0.5,
                       "抽屉打开 + 展开详情卡 = 底坞高 \(expandedHeight) + 浮空量 + 抽屉 136")
    }

    /// Wave 1：终端开合只影响其所属侧的列表避让，另一侧不得被顶起来。
    @MainActor
    func testOpeningRightTerminalDoesNotLiftLeftBottomDock() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setContentSize(NSSize(width: 1400, height: 900))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5)

        controller.setTerminalOpen(true, for: .right)
        XCTAssertTrue(controller.isTerminalOpen(.right), "右栏终端必须真的开着")
        XCTAssertFalse(controller.isTerminalOpen(.left), "左栏终端必须保持关着")
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5,
                       "左栏列表避让不得加 136pt")
        XCTAssertEqual(controller.rightFileListView.bottomOverlayInsetForTesting, 204, accuracy: 0.5,
                       "右栏列表避让 = 44 + 24 + 136")

        controller.setTerminalOpen(false, for: .right)
        XCTAssertEqual(controller.rightFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5)
    }

    /// 开关可逆、且同值重复调用不产生额外位移。
    @MainActor
    func testDockTerminalToggleIsReversible() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.setDockTerminalOpen(true)
        controller.setDockTerminalOpen(true)
        controller.setDockTerminalOpen(false)
        XCTAssertFalse(controller.isDockTerminalOpen)
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5)
    }

    /// 单栏窗口同样适用（终端抽屉是窗口级状态，不是面板级）。
    @MainActor
    func testDockAvoidanceAppliesToSinglePaneWindow() {
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 68, accuracy: 0.5)
        controller.setDockTerminalOpen(true)
        XCTAssertEqual(controller.leftFileListView.bottomOverlayInsetForTesting, 204, accuracy: 0.5)
    }

    /// 单侧收起即标注，另一侧变宽后标注要能消失。
    func testFittedOutRegistryClearsPerSide() {
        FFListColumnsState.setFittedOut([.kind], for: .left)
        FFListColumnsState.setFittedOut([.kind], for: .right)
        XCTAssertEqual(FFListColumnsState.fittedOutColumns(), [.kind])
        FFListColumnsState.setFittedOut([], for: .left)
        XCTAssertEqual(FFListColumnsState.fittedOutColumns(), [.kind])
        FFListColumnsState.setFittedOut([], for: .right)
        XCTAssertTrue(FFListColumnsState.fittedOutColumns().isEmpty)
    }

    /// P1-9 回归：展开底部 ✨ AI 栏不得把主窗口 minSize 锁死（旧缺陷 1230pt）。
    @MainActor
    func testAIDockExpansionDoesNotLockWindowMinSize() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setContentSize(NSSize(width: 1400, height: 900))
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        // 展开前：主窗最小宽度 = 540（FFDeckLayoutMath.minWindowWidth）。
        XCTAssertEqual(controller.window?.minSize.width ?? -1, FFDeckLayoutMath.minWindowWidth, accuracy: 0.5)
        XCTAssertEqual(controller.window?.contentMinSize.width ?? -1, FFDeckLayoutMath.minWindowWidth, accuracy: 0.5)

        // 展开底部 ✨ AI 栏（规则条 + 输入条，dockHeight=80）。
        controller.dockOpenAI()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(controller.windowDockCoordinator.model.state, .aiCommand, "必须真的进入 AI 栏展开态")
        XCTAssertEqual(controller.windowDockCoordinator.model.dockHeight, 80, accuracy: 0.5)

        // P1-9：AI 建议条 / 输入条容器不得把内部固有宽度反向传播给窗口 ——
        // window.minSize 与 contentMinSize 必须仍为 540，绝不能被锁死成 1230pt。
        XCTAssertEqual(controller.window?.minSize.width ?? -1, FFDeckLayoutMath.minWindowWidth, accuracy: 0.5,
                       "展开 AI 栏后 window.minSize.width 必须仍为 540，不得锁死 1230pt（实测 \(controller.window?.minSize.width ?? -1)）")
        XCTAssertLessThan(controller.window?.minSize.width ?? 9999, 1230,
                          "AI 展开态不得把主窗最小宽度锁死在 1230pt")
        XCTAssertEqual(controller.window?.contentMinSize.width ?? -1, FFDeckLayoutMath.minWindowWidth, accuracy: 0.5,
                       "contentMinSize 必须保持 540，不被 AI 栏固有宽度撑大")
        XCTAssertEqual(controller.window?.frame.width ?? -1, 1400, accuracy: 1,
                       "展开 AI 栏不应反过来强改窗口当前宽度")

        // 收起 AI 栏后同样不得残留更大的最小宽度。
        controller.dockCloseAI()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(controller.window?.minSize.width ?? -1, FFDeckLayoutMath.minWindowWidth, accuracy: 0.5)
    }
}
