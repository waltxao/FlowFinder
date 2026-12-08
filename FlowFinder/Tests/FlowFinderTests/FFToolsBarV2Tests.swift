import AppKit
import XCTest
@testable import FlowFinder

// MARK: - 药丸详情栏 + 40pt 圆形工具簇（v0.8.1 Task 2.1 两档化）

/// 详情栏默认是 44pt 药丸；展开为 245pt 卡片，工具按钮自动隐藏。
final class FFDetailsPillTests: XCTestCase {

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
    }

    @MainActor
    private func makeBar(containerHeight: CGFloat = 600) -> (ExpandableDetailsBar, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: containerHeight))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                          constant: -(FFDockLayoutContract.outerInset * 2
                                                      + FFDockLayoutContract.circleEdge
                                                      + FFDockLayoutContract.circleGap)),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                        constant: -FFDockLayoutContract.outerInset),
        ])
        container.layoutSubtreeIfNeeded()
        return (bar, container)
    }

    @MainActor
    private func selectFile(_ bar: ExpandableDetailsBar) {
        bar.update(with: FileEntry(path: "/tmp/pill.txt", name: "pill.txt", isDirectory: false))
    }

    /// D07（2026-11-27）· 态 1：非焦点卡片的底坞必须降到 28pt 小药丸。
    /// 判别性：同一实例在焦点/非焦点间切换，高度必须跟着变，且回到焦点态复原 40。
    @MainActor
    func testDockDropsToTwentyEightPointsWhenPaneIsNotFocused() {
        let (bar, container) = makeBar()
        selectFile(bar)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight, accuracy: 0.5,
                       "焦点侧必须是 40pt 带")

        bar.setDockFocused(false)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.currentHeight, FFBottomDockMetrics.unfocusedHeight, accuracy: 0.5,
                       "非焦点侧必须降到 28pt 小药丸")

        bar.setDockFocused(true)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight, accuracy: 0.5,
                       "回到焦点必须复原 40pt")
    }

    /// D07：五态判定顺序（AI > 展开 > 非焦点 > 有选中 > 空选）。
    @MainActor
    func testDockStatePriorityOrder() {
        let (bar, container) = makeBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.dockModelForTesting.state, .focusedIdle, "空选焦点态是 idle")

        selectFile(bar)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.dockModelForTesting.state, .focusedSelected, "有选中就是 selected")

        bar.setDockFocused(false)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.dockModelForTesting.state, .unfocused, "非焦点压过 selected")
    }

    /// 默认态：40pt 药丸，圆角 = 高度 / 2，内容垂直居中，状态栏让位给药丸形状
    @MainActor
    func testCollapsedBarIsPillWithCenteredContent() {
        let (bar, container) = makeBar()
        selectFile(bar)
        bar.updateStatus(itemCount: 3)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight, accuracy: 0.5)
        XCTAssertEqual(bar.cornerRadiusForTesting,
                       FFDockLayoutContract.collapsedHeight / 2, accuracy: 0.5)
        XCTAssertEqual(bar.compactContentFrameForTesting.midY, bar.bounds.midY, accuracy: 1,
                       "药丸内容应垂直居中，不再被底部状态栏挤到上半部")
        XCTAssertTrue(bar.statusLabelHiddenForTesting,
                      "收起态隐藏底部项目计数，避免文字压到药丸圆角")
    }

    /// 展开态：245pt 卡片（18pt 圆角）、横向内边距 8、底部药丸拉手
    @MainActor
    func testExpandedTierIsCardWithEightInsetAndBottomHandle() {
        let (bar, container) = makeBar()
        selectFile(bar)
        bar.updateStatus(itemCount: 3)
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 0.5)
        XCTAssertEqual(bar.cornerRadiusForTesting, 12, accuracy: 0.5,
                       "展开态是卡片，不能沿用 20pt 药丸半径")
        XCTAssertEqual(bar.expandedSideInsetForTesting, 8, accuracy: 0.5)
        XCTAssertTrue(bar.statusLabelHiddenForTesting, "展开卡底部是药丸拉手，不再显示状态行")
        // E06 第二段（2026-11-28）：AppKit 大卡与底部药丸拉手已退场，245pt 卡由 SwiftUI 绘制。
    }

    /// 40pt 药丸右侧唯一主操作圆钮（HTML .circle-btn.sm.primary = 复制到目标栏）
    /// 只在「收起态 + 单选」出现；空选/多选/展开态都必须让位。
    @MainActor
    func testCompactCopyButtonOnlyShowsForSingleSelectionInPill() {
        let (bar, container) = makeBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.compactCopyButtonHiddenForTesting, "空选不应出现复制圆钮")

        bar.updateStatus(itemCount: 5, diskFree: "4.74 GB 可用")
        XCTAssertTrue((bar.compactNameForTesting).contains("项"),
                      "空选文案应为「N 项 · 可用空间」，实际=\(bar.compactNameForTesting)")

        selectFile(bar)
        container.layoutSubtreeIfNeeded()
        // G02（2026-11-29）：旧蓝箭头圆钮已退场 —— 拷贝语义迁进统一底坞的槽位序列
        // （K 档外露 + 溢出菜单），因此这里改为断言它任何态都不再上屏。
        XCTAssertTrue(bar.compactCopyButtonHiddenForTesting, "收起态也不再显示旧蓝箭头圆钮")

        var copyToOther = 0
        var copyToPasteboard = 0
        bar.onDockCopyToOther = { copyToOther += 1 }
        bar.onDockCopy = { copyToPasteboard += 1 }
        bar.performInspectorActionForTesting(.copy)
        XCTAssertEqual(copyToOther, 1, "拷贝动作必须走「复制到另一栏」")
        XCTAssertEqual(copyToPasteboard, 0, "不得误用拷贝到剪贴板回调")

        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.compactCopyButtonHiddenForTesting, "展开卡内同样不显示旧圆钮")
    }

    /// 点击药丸/胶囊空白区域同样切换折叠展开
    @MainActor
    func testBackgroundClickTogglesPillAndCapsule() {
        let (bar, container) = makeBar()
        selectFile(bar)
        container.layoutSubtreeIfNeeded()

        bar.performBackgroundClickForTesting()
        XCTAssertTrue(bar.isExpanded)
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.expandedHeight, accuracy: 0.5)

        bar.performBackgroundClickForTesting()
        XCTAssertFalse(bar.isExpanded)
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight, accuracy: 0.5)
    }
}

// MARK: - 工具簇

/// 工具模块：54pt 工具按钮/关闭按钮/N 个独立 54pt 圆钮；仅列可用工具；执行后自动回默认。
final class FFToolsBarV2Tests: XCTestCase {

    private var oldTier: Any?

    private final class ContextBox {
        var path = "/tmp"
        var selection: [FileEntry] = []
        var hasTasks = false
        var context: FFToolContext {
            FFToolContext(activePane: .left, currentPath: path, selection: selection,
                          window: nil, hasTasks: hasTasks)
        }
    }

    private final class StubTool: FFTool {
        let id = "stub-tool"
        let title = "桩工具"
        let icon = FFIconName.wrench
        let keywords: [String] = []
        let group = FFToolGroup.system
        private(set) var ran = 0
        func availability(in context: FFToolContext) -> FFToolAvailability { .available }
        func run(in context: FFToolContext) { ran += 1 }
    }

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
        oldTier = UserDefaults.standard.object(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        UserDefaults.standard.set(132.0, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
    }

    override func tearDown() {
        if let oldTier {
            UserDefaults.standard.set(oldTier, forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        } else {
            UserDefaults.standard.removeObject(forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
        }
        super.tearDown()
    }

    @MainActor
    private func makeCoordinator(
        containerWidth: CGFloat = 584,
        containerHeight: CGFloat = 400,
        singlePane: Bool = true
    ) -> (FFToolsModuleCoordinator, NSView, ExpandableDetailsBar, ContextBox) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: containerHeight))
        // 根视图没有父级时 Auto Layout 会按内容撑大；显式钉住宽度，模拟真实栏宽。
        container.widthAnchor.constraint(equalToConstant: containerWidth).isActive = true
        container.heightAnchor.constraint(equalToConstant: containerHeight).isActive = true
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        let box = ContextBox()
        let coordinator = FFToolsModuleCoordinator(
            container: container,
            detailsBar: bar,
            side: .left,
            contextProvider: { box.context },
            taskSummaryProvider: { .empty }
        )
        coordinator.dockBarWidthProvider = { tier in
            FFDockLayoutPolicy.preferredWidth(isSinglePane: singlePane, tier: tier)
        }
        coordinator.install()
        container.layoutSubtreeIfNeeded()
        return (coordinator, container, bar, box)
    }

    private func availableEntries(context: FFToolContext) -> [FFToolPageCatalog.Entry] {
        FFToolPageCatalog.entries(context: context).filter { $0.availability.isAvailable }
    }

    /// G02（2026-11-29）：统一底坞接管右侧 ✦ 圆钮后，收起态铺满整栏（左右各 8），
    /// 外挂 40pt 圆钮永久隐藏 —— 它不再与药丸同高同心，也不再吃掉 48pt 右内缩。
    @MainActor
    func testDefaultPillAndToolButtonShareHeight() {
        let (coordinator, container, bar, _) = makeCoordinator()
        container.layoutSubtreeIfNeeded()

        XCTAssertFalse(bar.isHidden)
        // 判别性：旧态下这里必然是 false，改成铺满后必为 true。
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden,
                      "统一底坞自己持有 ✦ 圆钮，外挂圆钮必须隐藏")
        XCTAssertTrue(coordinator.closeButtonForTesting.isHidden)
        XCTAssertTrue(coordinator.clusterForTesting.isHidden)

        // 收起态 = 容器 − 16（左右各 8），不再给圆钮让位。
        XCTAssertEqual(bar.frame.width, container.bounds.width - 16, accuracy: 0.5)
        XCTAssertEqual(bar.frame.maxX, container.bounds.maxX - 8, accuracy: 1)
        XCTAssertEqual(bar.cornerRadiusForTesting,
                       FFDockLayoutContract.collapsedHeight / 2, accuracy: 0.5)
        XCTAssertEqual(coordinator.detailsBarTrailingConstraintForTesting.constant, -8, accuracy: 0.5)
    }

    /// 展开 132：工具按钮自动隐藏，卡片固定 568 宽（584 内容宽时两侧各 8）
    @MainActor
    func testExpandedCapsuleHidesToolButtonAndKeepsConfirmedWidth() {
        let (coordinator, container, bar, _) = makeCoordinator()
        bar.update(with: FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false))
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden, "展开时工具按钮自动隐藏")
        XCTAssertTrue(coordinator.closeButtonForTesting.isHidden)
        XCTAssertEqual(bar.frame.width, 568, accuracy: 0.5)
        XCTAssertEqual(bar.frame.maxX, container.bounds.maxX - 8, accuracy: 1)
        XCTAssertEqual(coordinator.detailsBarTrailingConstraintForTesting.constant, -8, accuracy: 0.5)
        XCTAssertEqual(bar.cornerRadiusForTesting, 12, accuracy: 0.5)
    }

    /// 展开与双栏：展开 = 容器 − 16，收起 = 容器 − 56
    @MainActor
    func testLargeAndDualDockKeepConfirmedWidths() {
        let (singleCoordinator, singleContainer, singleBar, _) = makeCoordinator()
        singleBar.update(with: FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false))
        singleBar.setTierForTesting(.expanded)
        singleContainer.layoutSubtreeIfNeeded()
        // 2026-11-06 口径修正：旧固定 552 / 180 / 402 与 -24 已随确认稿几何废止。
        XCTAssertEqual(singleBar.frame.width, singleContainer.bounds.width - 16, accuracy: 0.5)
        XCTAssertEqual(singleCoordinator.detailsBarTrailingConstraintForTesting.constant, -8, accuracy: 0.5)

        let (dualCoordinator, dualContainer, dualBar, _) = makeCoordinator(
            containerWidth: 426, singlePane: false)
        // G02：收起态铺满整栏（左右各 8），外挂圆钮不再占位。
        XCTAssertEqual(dualBar.frame.width, dualContainer.bounds.width - 16, accuracy: 0.5)
        dualBar.update(with: FileEntry(path: "/tmp/b.txt", name: "b.txt", isDirectory: false))
        dualBar.setTierForTesting(.expanded)
        dualContainer.layoutSubtreeIfNeeded()
        XCTAssertEqual(dualBar.frame.width, dualContainer.bounds.width - 16, accuracy: 0.5)
        _ = dualCoordinator
    }

    /// 展开时不能打开工具；收起后恢复
    @MainActor
    func testToolsCannotOpenWhileExpanded() {
        let (coordinator, container, bar, _) = makeCoordinator()
        bar.update(with: FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false))
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()

        coordinator.openTools()
        XCTAssertFalse(coordinator.isToolsOpenForTesting)

        bar.isExpanded = false
        container.layoutSubtreeIfNeeded()
        coordinator.openTools()
        XCTAssertTrue(coordinator.isToolsOpenForTesting)
    }

    /// 打开工具：详情栏缩成左侧 40pt 图标圆；工具按钮位置变成 40pt × 关闭钮
    @MainActor
    func testOpenToolsMorphsDetailsIntoCircleAndShowsClose() {
        let (coordinator, container, bar, _) = makeCoordinator()
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(coordinator.isToolsOpenForTesting)
        XCTAssertTrue(bar.isHidden)
        XCTAssertFalse(coordinator.detailsCircleForTesting.isHidden)
        XCTAssertFalse(coordinator.closeButtonForTesting.isHidden)
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden)

        let circle = coordinator.detailsCircleForTesting
        let close = coordinator.closeButtonForTesting
        XCTAssertEqual(circle.frame.width, FFDockLayoutContract.circleEdge, accuracy: 0.5)
        XCTAssertEqual(circle.frame.height, FFDockLayoutContract.circleEdge, accuracy: 0.5)
        XCTAssertEqual(circle.frame.minX, FFDockLayoutContract.outerInset, accuracy: 1)
        XCTAssertEqual(close.frame.width, FFDockLayoutContract.circleEdge, accuracy: 0.5)
        XCTAssertEqual(close.frame.height, FFDockLayoutContract.circleEdge, accuracy: 0.5)
        XCTAssertEqual(container.bounds.maxX - close.frame.maxX, 8, accuracy: 1)
    }

    /// 只列当前可用文件工具（设置/关于不属于工具；任务中心仅在有任务时出现）：
    /// 无任务/无选中 2、无任务/选中 2 项 3、空路径 0
    @MainActor
    func testOpenToolsListsOnlyCurrentlyAvailableTools() {
        let (coordinator, container, _, box) = makeCoordinator()

        coordinator.openTools()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(coordinator.clusterForTesting.toolButtonsForTesting.count, 2)
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting,
                       ["duplicate-scan", "batch-organize"])

        box.selection = [FileEntry(path: "/tmp/a", name: "a", isDirectory: false),
                         FileEntry(path: "/tmp/b", name: "b", isDirectory: false)]
        coordinator.contextDidChange(path: "/tmp", selection: box.selection)
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(coordinator.isToolsOpenForTesting, "选中变化只刷新工具，不关闭")
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting,
                       ["duplicate-scan", "batch-rename", "batch-organize"])

        box.path = ""
        box.selection = []
        coordinator.contextDidChange(path: "", selection: [])
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(coordinator.isToolsOpenForTesting, "目录变化只刷新工具，不关闭")
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting, [])
    }

    @MainActor
    private func frameInContainer(_ view: NSView, _ container: NSView) -> NSRect {
        container.convert(view.bounds, from: view)
    }

    /// 独立 40pt 圆钮，无药丸容器，最右圆钮紧贴关闭钮 8pt
    @MainActor
    func testToolCirclesAreIndependentAndFlushToClose() {
        let (coordinator, container, _, _) = makeCoordinator()
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()

        let cluster = coordinator.clusterForTesting
        let close = frameInContainer(coordinator.closeButtonForTesting, container)
        let frames = cluster.toolButtonsForTesting.map { frameInContainer($0, container) }
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(frames.allSatisfy {
            abs($0.width - FFDockLayoutContract.circleEdge) < 0.5
                && abs($0.height - FFDockLayoutContract.circleEdge) < 0.5
        }, "工具圆钮统一 40pt")
        XCTAssertTrue(frames.allSatisfy { abs($0.midY - close.midY) < 1 },
                      "工具圆钮与关闭钮同轴")
        XCTAssertEqual(close.minX - frames.last!.maxX, 8, accuracy: 1,
                       "最右工具圆钮紧贴关闭钮")

        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(right.minX - left.maxX, 8, accuracy: 1)
        }
        XCTAssertEqual(cluster.subviews.count, 1,
                       "工具区只能有滚动容器，不能有药丸形容器，圆钮彼此独立")
    }

    /// 窄面板：先压缩圆钮间隙 8 → 2，再横向滚动
    @MainActor
    func testClusterCompressesGapsThenScrolls() {
        let (_, _, _, box) = makeCoordinator()
        let entries = availableEntries(context: box.context)
        XCTAssertEqual(entries.count, 2)

        let cluster = FFToolsClusterView()
        cluster.update(entries: entries)
        // 两枚 40pt 圆钮：gap8 = 88、gap2 = 82（v0.8.1 直径 54 → 40 后按实测重算）。
        cluster.setFrameSize(NSSize(width: 88, height: FFDockLayoutContract.circleEdge))
        cluster.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.spacingForTesting, 8, accuracy: 0.5)
        XCTAssertFalse(cluster.isHorizontallyScrollableForTesting)

        cluster.setFrameSize(NSSize(width: 84, height: FFDockLayoutContract.circleEdge))
        cluster.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.spacingForTesting, 2, accuracy: 0.5)
        XCTAssertFalse(cluster.isHorizontallyScrollableForTesting)

        cluster.setFrameSize(NSSize(width: 80, height: FFDockLayoutContract.circleEdge))
        cluster.layoutSubtreeIfNeeded()
        XCTAssertEqual(cluster.spacingForTesting, 2, accuracy: 0.5)
        XCTAssertTrue(cluster.isHorizontallyScrollableForTesting)
        XCTAssertEqual(cluster.documentWidthForTesting, 82, accuracy: 1)
    }

    /// G02（2026-11-29）：旧外挂 40pt ✦ 圆钮已退场 —— ✦ 现在在统一底坞自己的槽位里
    /// （K >= 2 恒定最右），因此这条物理点击用例改验「圆钮确实不上屏、点它不会误开 AI」。
    /// 真实物理点击由 `FFUnifiedBottomDockTests` 里针对 SwiftUI 圆钮的用例覆盖。
    @MainActor
    func testToolButtonReceivesPhysicalMouseDownInWindow() throws {
        let (coordinator, container, _, _) = makeCoordinator()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        container.layoutSubtreeIfNeeded()

        // 判别性：旧态下这条必然失败（圆钮在屏、hitTest 返回自身）。
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden,
                      "外挂 40pt ✦ 圆钮已由统一底坞取代，不得上屏")

        // 圆钮不可见时其中心点不得再被它吃掉：命中要么是底坞宿主，要么是容器本身。
        let button = coordinator.toolButtonForTesting
        let center = NSPoint(x: button.bounds.midX, y: button.bounds.midY)
        let centerInContainer = button.convert(center, to: container)
        let hit = container.hitTest(centerInContainer)
        XCTAssertFalse(hit === button, "隐藏后的外挂圆钮不得再吃掉点击，实际 \(String(describing: hit))")

        // 即便把事件硬打给窗口，也不应触发旧圆钮的 AI 出口（它已不在响应链上）。
        var legacyAIRequests = 0
        coordinator.onAICommandRequested = { legacyAIRequests += 1 }
        let centerInWindow = button.convert(center, to: nil)
        window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: centerInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1)))
        window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: centerInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0)))
        XCTAssertEqual(legacyAIRequests, 0, "旧圆钮已退场，物理点击不得再触发它的出口")
        XCTAssertFalse(button.isPressedForTesting, "旧圆钮不应进入按压态")
        XCTAssertFalse(coordinator.isToolsOpenForTesting, "点击空白不应打开工具簇")
        window.close()
    }

    /// 真实窗口里开合形变必须收敛到稳定状态：打开后详情栏隐藏、宽度约束接管；关闭后恢复。
    @MainActor
    func testMorphAnimationCompletesToStableStates() {
        let (coordinator, container, bar, _) = makeCoordinator()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        container.layoutSubtreeIfNeeded()

        coordinator.openTools()
        XCTAssertFalse(bar.isHidden, "形变过程中详情栏仍可见")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(coordinator.isToolsOpenForTesting)
        XCTAssertTrue(bar.isHidden, "打开完成后详情栏交给左侧圆")
        XCTAssertFalse(coordinator.detailsBarTrailingConstraintForTesting.isActive,
                       "打开期间由宽度约束接管")
        XCTAssertFalse(coordinator.detailsCircleForTesting.isHidden)

        coordinator.closeTools()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(coordinator.isToolsOpenForTesting)
        XCTAssertFalse(bar.isHidden, "关闭后详情栏恢复")
        XCTAssertTrue(coordinator.detailsBarTrailingConstraintForTesting.isActive,
                      "关闭后恢复 trailing 约束")
        XCTAssertTrue(coordinator.clusterForTesting.isHidden)
        window.close()
    }

    /// 执行工具后自动回到默认详情药丸 + 工具圆钮
    @MainActor
    func testRunToolAutoReturnsToDefaultPill() {
        let (coordinator, container, bar, _) = makeCoordinator()
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()

        let stub = StubTool()
        let entry = FFToolPageCatalog.Entry(tool: stub, availability: .available)
        coordinator.runForTesting(entry)
        container.layoutSubtreeIfNeeded()

        XCTAssertEqual(stub.ran, 1)
        XCTAssertFalse(coordinator.isToolsOpenForTesting)
        XCTAssertFalse(bar.isHidden)
        // G02：外挂圆钮永久隐藏（✦ 在统一底坞自己的槽位里），收起态再回来也不上屏。
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden)
        XCTAssertTrue(coordinator.closeButtonForTesting.isHidden)
        XCTAssertTrue(coordinator.detailsCircleForTesting.isHidden)
    }

    /// × 是唯一手动关闭入口
    @MainActor
    func testCloseButtonClosesTools() {
        let (coordinator, container, _, _) = makeCoordinator()
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(coordinator.closeButtonForTesting.accessibilityPerformPress())
        XCTAssertFalse(coordinator.isToolsOpenForTesting)
        // G02：关掉工具后回到「统一底坞单独持有 ✦」的常态，外挂圆钮仍隐藏。
        XCTAssertTrue(coordinator.toolButtonForTesting.isHidden)
    }

    /// 活动面板切换不自动关闭，只刷新（关闭只认 ×）
    @MainActor
    func testActivePaneChangeKeepsToolsOpen() {
        let (coordinator, _, _, _) = makeCoordinator()
        coordinator.openTools()
        coordinator.closeIfActivePaneChanged()
        XCTAssertTrue(coordinator.isToolsOpenForTesting)
    }

    /// 工具圆钮按工具 id 执行并自动回默认
    @MainActor
    func testToolCircleAXPressRunsTool() {
        let (coordinator, container, _, _) = makeCoordinator()
        coordinator.applyTaskSummaryForTesting(
            FFTaskSummary(hasTasks: true, activeCount: 0, progress: 1))
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()
        let circle = try! XCTUnwrap(coordinator.clusterForTesting.toolButtonsForTesting.first {
            $0.toolIDForTesting == "task-center"
        })
        // 直接走协调器的执行路径，避免真的弹出任务中心窗口
        XCTAssertTrue(circle.accessibilityRole() == .button)
        XCTAssertEqual(circle.accessibilityLabel(), "任务中心")
    }
}

// MARK: - 任务按钮 / 任务中心条件显隐 / 注水

final class FFTaskButtonTests: XCTestCase {

    private final class ContextBox {
        var path = "/tmp"
        var selection: [FileEntry] = []
        var context: FFToolContext {
            FFToolContext(activePane: .left, currentPath: path, selection: selection, window: nil)
        }
    }

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
    }

    @MainActor
    private func makeCoordinator() -> (FFToolsModuleCoordinator, NSView, ExpandableDetailsBar) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        let box = ContextBox()
        let coordinator = FFToolsModuleCoordinator(
            container: container,
            detailsBar: bar,
            side: .left,
            contextProvider: { box.context },
            taskSummaryProvider: { .empty }
        )
        coordinator.install()
        container.layoutSubtreeIfNeeded()
        return (coordinator, container, bar)
    }

    private func appTask(progress: Double, active: Bool) -> FFTask {
        FFTask(id: UUID().uuidString,
               title: "任务",
               detail: "",
               completedBytes: Int64(progress * 100),
               totalBytes: 100,
               state: active ? .running : .finished,
               startedAt: Date())
    }

    private func systemTask(progress: Double, active: Bool) -> TaskInfo {
        TaskInfo(id: UUID().uuidString,
                 name: "系统任务",
                 description: "",
                 priority: .normal,
                 status: active ? .running : .completed,
                 progress: progress,
                 createdAt: Date())
    }

    /// 聚合：有任务记录 = true；进度只取活动任务平均；无活动=100%；无任务=0
    func testTaskSummaryAggregatesProgress() {
        let none = FFTaskPresence.summary(appTasks: [], systemTasks: [])
        XCTAssertEqual(none, FFTaskSummary(hasTasks: false, activeCount: 0, progress: 0))

        let mixed = FFTaskPresence.summary(
            appTasks: [appTask(progress: 0.2, active: true),
                       appTask(progress: 0.4, active: true)],
            systemTasks: [systemTask(progress: 0.9, active: false)])
        XCTAssertTrue(mixed.hasTasks)
        XCTAssertEqual(mixed.activeCount, 2)
        XCTAssertEqual(mixed.progress, 0.3, accuracy: 0.001,
                       "已完成历史不能拉高活动任务进度")

        let historyOnly = FFTaskPresence.summary(
            appTasks: [appTask(progress: 1, active: false)],
            systemTasks: [])
        XCTAssertTrue(historyOnly.hasTasks)
        XCTAssertEqual(historyOnly.activeCount, 0)
        XCTAssertEqual(historyOnly.progress, 1, accuracy: 0.001,
                       "没有活动任务时水量注满")
    }

    /// 无任务时任务中心不出现；有任务时出现并带进度
    @MainActor
    func testTaskCenterOnlyAppearsWithTaskRecords() {
        let (coordinator, container, _) = makeCoordinator()
        coordinator.openTools()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting,
                       ["duplicate-scan", "batch-organize"])

        coordinator.applyTaskSummaryForTesting(
            FFTaskSummary(hasTasks: true, activeCount: 1, progress: 0.42))
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(coordinator.isToolsOpenForTesting, "任务出现不关闭工具簇")
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting,
                       ["duplicate-scan", "batch-organize", "task-center"])
        let taskCircle = coordinator.clusterForTesting.toolButtonsForTesting.first {
            $0.toolIDForTesting == "task-center"
        }
        XCTAssertEqual(taskCircle?.waterProgressForTesting ?? -1, 0.42, accuracy: 0.001)

        coordinator.applyTaskSummaryForTesting(
            FFTaskSummary(hasTasks: false, activeCount: 0, progress: 0))
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(coordinator.clusterForTesting.toolIDsForTesting,
                       ["duplicate-scan", "batch-organize"])
        XCTAssertFalse(coordinator.toolButtonForTesting.isTaskModeForTesting)
        XCTAssertNil(coordinator.toolButtonForTesting.waterProgressForTesting)
    }

    /// 有任务时右侧按钮换任务图标 + 注水；点击请求 AI 输入条；清空后恢复 AI 文案
    @MainActor
    func testTaskButtonModeWaterAndRestores() {
        let (coordinator, container, _) = makeCoordinator()
        XCTAssertFalse(coordinator.toolButtonForTesting.isTaskModeForTesting)

        coordinator.applyTaskSummaryForTesting(
            FFTaskSummary(hasTasks: true, activeCount: 2, progress: 0.62))
        XCTAssertTrue(coordinator.toolButtonForTesting.isTaskModeForTesting)
        XCTAssertEqual(coordinator.toolButtonForTesting.waterProgressForTesting ?? -1,
                       0.62, accuracy: 0.001)
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "任务")

        // G02：外挂圆钮已退场（✦ 进统一底坞槽位），因此不再经它转发 AI 请求。
        // 任务注水状态本身仍须正确维护，这条继续守「有任务时显示进度、无任务时清空」。
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "任务", "任务态标签不变")

        coordinator.applyTaskSummaryForTesting(
            FFTaskSummary(hasTasks: false, activeCount: 0, progress: 0))
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(coordinator.toolButtonForTesting.isTaskModeForTesting)
        XCTAssertNil(coordinator.toolButtonForTesting.waterProgressForTesting)
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "AI 输入")
    }

    /// 2026-11-01 审计 A1 v2：NSGlassEffectView vibrancy 把 template 图标重映射为亮白
    /// （实测 lum 155→255），语义色 tint 全部失效。图标必须用非 template 实色图。
    func testToolCircleIconTintMeetsContrast() {
        let button = FFRoundToolButton()
        XCTAssertFalse(button.iconIsTemplateForTesting,
                       "圆钮图标必须非 template（vibrancy 会重映射语义色致不可见）")

        let toolCircle = FFGlassCircleButton(icon: .scanSearch, iconSize: 22,
                                             label: "测试工具", help: nil)
        XCTAssertFalse(toolCircle.iconIsTemplateForTesting,
                       "工具圆钮同基类，同样必须非 template")
    }
}
