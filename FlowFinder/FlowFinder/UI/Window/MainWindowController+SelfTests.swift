import AppKit
import Defaults

// W02（Plan 08 · M3）：从 `MainWindowController+Tabs.swift` 迁出的 `#if DEBUG` 自检代码。
//
// 迁移口径：整段原样搬出（约 860 行），不改一行实现。这些代码只在 FF_SELFTEST=1
// 或单测直接调用时执行，与生产路径隔离；搬走后 Tabs.swift 只剩生产逻辑。

#if DEBUG
extension MainWindowController {

    /// 标签拖动模型自检（2026-10-20 #4）
    ///
    /// 覆盖「拖出只搬当前标签 / 拖回落点分流 / 源面板空了要关窗」三条主线。
    /// 跨窗口的物理拖拽靠合成事件不可靠，这里直接调用真实代码路径验证状态变化。
    func runDragSelfTest() {
        guard let leftStore = tabsStore(for: .left),
              let rightStore = tabsStore(for: .right) else {
            FFDebug.log("[SELFTEST] 缺少标签组，跳过")
            return
        }
        // 自检会临时改写标签和路径；结束后必须还原本来的会话，
        // 否则后续的列表/外壳自检会在 /tmp 空目录上跑，误报列内容为空。
        let originalLeftTab = leftStore.active
        let originalRightTab = rightStore.active

        // 准备：双栏，左 2 个标签、右 1 个标签
        if isSinglePaneMode {
            isSinglePaneMode = false
            Defaults[.singlePaneMode] = false
            applyPaneMode()
        }
        while leftStore.count > 2 { leftStore.close(at: leftStore.count - 1) }
        while leftStore.count < 2 { _ = newTab(in: .left) }
        while rightStore.count > 1 { rightStore.close(at: rightStore.count - 1) }
        window?.contentView?.layoutSubtreeIfNeeded()

        // ① 摘走一个标签：源面板少一个，其余标签还在
        let before = leftStore.count
        let taken = takeTabOut(side: .left, index: 0)
        let takeOK = taken != nil && leftStore.count == before - 1
        FFDebug.log("[SELFTEST] ① 摘走一个标签 \(takeOK ? "PASS" : "FAIL") 源=\(leftStore.count) 期望=\(before - 1)")

        // ② 把摘走的标签并到右面板标签条（拖回落点 = 标签条）
        let rightBefore = rightStore.count
        if let session = taken {
            acceptTab(session, into: .tabStrip(window: self, side: .right, index: nil))
        }
        let mergeOK = rightStore.count == rightBefore + 1
        FFDebug.log("[SELFTEST] ② 并入右面板标签条 \(mergeOK ? "PASS" : "FAIL") 右=\(rightStore.count) 期望=\(rightBefore + 1)")

        // ③ 单栏真实链路：左面板 A/B/C，拖 B 到右半区 → 右面板只放 B，左面板保留 A/C
        // 关键：走 FFDropResolver + 真实 panContents，不再直接传 side 绕过落点判定。
        isSinglePaneMode = true
        Defaults[.singlePaneMode] = true
        activePane = .left
        func tab(_ path: String) -> PaneTabSession {
            PaneTabSession(state: PaneState(path: path))
        }
        leftStore.replaceAll([tab("/tmp/a"), tab("/tmp/b"), tab("/tmp/c")], activeAt: 0)
        rightStore.replaceAll([placeholderSession()])
        refreshTabStrip(side: .left)
        refreshTabStrip(side: .right)
        applyPaneMode()
        window?.contentView?.layoutSubtreeIfNeeded()

        var splitOK = false
        if let geometry = dragGeometry(),
           let pane = geometry.paneContents[.left] {
            let pointer = CGPoint(x: pane.rect.midX + 40, y: pane.rect.midY)
            let source = FFDragSource(windowID: geometry.windowID, side: .left, index: 1)
            let decision = FFDropResolver.resolve(source: source,
                                                  pointer: pointer,
                                                  geometries: [geometry])
            if case .split(let windowID, let dropSide) = decision,
               windowID == geometry.windowID,
               dropSide == .right,
               let taken = takeTabOut(side: .left, index: 1) {
                acceptTab(taken, into: .paneContent(window: self, side: dropSide))
                splitOK = !isSinglePaneMode
                    && activePane == .right
                    && leftStore.tabs.map { $0.state.path } == ["/tmp/a", "/tmp/c"]
                    && rightStore.tabs.map { $0.state.path } == ["/tmp/b"]
            }
        }
        FFDebug.log("[SELFTEST] ③ 单栏右半拆双栏 \(splitOK ? "PASS" : "FAIL") 单栏=\(isSinglePaneMode) 活动=\(activePane) 左=\(leftStore.tabs.map { $0.state.path }) 右=\(rightStore.tabs.map { $0.state.path })")

        // ④ 面板被搬空 → 应判定为「空」（用于关窗）
        let emptyProbe = tabsStore(for: .left)
        if let emptyProbe {
            let saved = emptyProbe.tabs
            emptyProbe.resetToPlaceholder(placeholderSession())
            let emptyOK = isPaneEmpty(side: .left)
            emptyProbe.replaceAll(saved)
            FFDebug.log("[SELFTEST] ④ 面板搬空判定 \(emptyOK ? "PASS" : "FAIL")")
        }

        // ⑤ 双栏：把左面板唯一的标签拖到右面板操作区 → 源面板搬空折叠，窗口变单栏
        // （2026-10-20 第五轮 C：搬空的面板消失，不留空占位）
        while leftStore.count > 1 { leftStore.close(at: leftStore.count - 1) }
        if leftStore.tabs.allSatisfy({ $0.isPlaceholder }) {
            _ = newTab(in: .left)
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        if let session = leftStore.tabs.first {
            transferTab(side: .left, index: 0,
                        to: .paneContent(window: self, side: .right))
        }
        let collapseOK = isSinglePaneMode
            && activePane == .right
            && rightStore.count == 2
        FFDebug.log("[SELFTEST] ⑤ 搬空源面板折叠 \(collapseOK ? "PASS" : "FAIL") 单栏=\(isSinglePaneMode) 活动侧=\(activePane) 右=\(rightStore.count) 期望=2")

        // ⑥ 拖出新窗口：源窗口是双栏时，新窗口仍必须是单栏，且只含被拖的标签
        // （旧实现让新窗口继承源窗口的 single_pane_mode，会开出一个带默认右栏的双栏窗口）
        isSinglePaneMode = false
        Defaults[.singlePaneMode] = false
        applyPaneMode()
        while leftStore.count < 2 { _ = newTab(in: .left) }
        let windowsBefore = Set(NSApp.windows.map { ObjectIdentifier($0) })
        let detachedSession = leftStore.tabs.first
        let leftBefore = leftStore.count
        if detachedSession != nil {
            detachTabToNewWindow(side: .left, index: 0, atScreenPoint: NSPoint(x: 160, y: 160))
        }
        let newWindow = NSApp.windows.first {
            !windowsBefore.contains(ObjectIdentifier($0))
                && $0.windowController is MainWindowController
        }
        let newController = newWindow?.windowController as? MainWindowController
        let detachedOK = detachedSession != nil
            && leftStore.count == leftBefore - 1
            && newController?.isSinglePaneMode == true
            && newController?.leftTabsStore?.count == 1
            && newController?.leftTabsStore?.tabs.first?.id == detachedSession?.id
        FFDebug.log("[SELFTEST] ⑥ 拖出新窗口为单栏 \(detachedOK ? "PASS" : "FAIL") 单栏=\(String(describing: newController?.isSinglePaneMode)) 左标签=\(String(describing: newController?.leftTabsStore?.count)) 期望=1")
        newController?.close()

        // ⑦ 无效落点：侧栏/红绿灯内松手 → returnToSource，不新建窗口
        var invalidOK = false
        if let geometry = dragGeometry(),
           let invalid = geometry.invalidRects.first {
            let source = FFDragSource(windowID: geometry.windowID, side: .left, index: 0)
            let decision = FFDropResolver.resolve(source: source,
                                                  pointer: CGPoint(x: invalid.midX, y: invalid.midY),
                                                  geometries: [geometry])
            invalidOK = (decision == .returnToSource)
        }
        FFDebug.log("[SELFTEST] ⑦ 无效落点回原位 \(invalidOK ? "PASS" : "FAIL")")

        // ⑧ 目标单栏拆双栏：目标原有标签完整保留
        var targetSplitOK = false
        let target = MainWindowController(startsWithSinglePane: true,
                                          showImmediately: false,
                                          runsSelfTests: false)
        if let sourceWindow = window {
            target.window?.setFrameOrigin(NSPoint(x: sourceWindow.frame.maxX + 100,
                                                  y: sourceWindow.frame.minY))
        }
        target.leftTabsStore?.replaceAll([tab("/tmp/x"), tab("/tmp/y")], activeAt: 0)
        target.refreshTabStrip(side: .left)
        target.window?.contentView?.layoutSubtreeIfNeeded()
        if let sourceGeo = dragGeometry(),
           let targetGeo = target.dragGeometry(),
           let targetPane = targetGeo.paneContents[.left],
           let taken = takeTabOut(side: .left, index: 0) {
            let source = FFDragSource(windowID: sourceGeo.windowID, side: .left, index: 0)
            let pointer = CGPoint(x: targetPane.rect.midX + 40, y: targetPane.rect.midY)
            let decision = FFDropResolver.resolve(source: source,
                                                  pointer: pointer,
                                                  geometries: [sourceGeo, targetGeo])
            if case .split(let windowID, let dropSide) = decision,
               windowID == targetGeo.windowID,
               dropSide == .right {
                target.acceptTab(taken, into: .paneContent(window: target, side: dropSide))
                targetSplitOK = target.leftTabsStore?.tabs.map { $0.state.path } == ["/tmp/x", "/tmp/y"]
                    && target.rightTabsStore?.tabs.map { $0.state.path } == [taken.state.path]
                    && !target.isSinglePaneMode
            }
        }
        FFDebug.log("[SELFTEST] ⑧ 目标单栏拆双栏保留标签 \(targetSplitOK ? "PASS" : "FAIL") 左=\(String(describing: target.leftTabsStore?.tabs.map { $0.state.path })) 右=\(String(describing: target.rightTabsStore?.tabs.map { $0.state.path }))")
        target.close()

        // ⑨ 最后一个标签拖出 → 源面板空
        if leftStore.tabs.allSatisfy({ $0.isPlaceholder }) {
            _ = newTab(in: .left)
        }
        var lastTabOK = false
        if let last = leftStore.tabs.first {
            while leftStore.count > 1 { leftStore.close(at: leftStore.count - 1) }
            _ = takeTabOut(side: .left, index: 0)
            lastTabOK = isPaneEmpty(side: .left)
            leftStore.replaceAll([last])
            refreshTabStrip(side: .left)
        }
        FFDebug.log("[SELFTEST] ⑨ 最后标签拖出源面板空 \(lastTabOK ? "PASS" : "FAIL")")

        // ⑩ 跨窗口标签条：按指针位置并入目标
        var crossOK = false
        let crossTarget = MainWindowController(startsWithSinglePane: true,
                                               showImmediately: false,
                                               runsSelfTests: false)
        if let sourceWindow = window {
            crossTarget.window?.setFrameOrigin(NSPoint(x: sourceWindow.frame.maxX + 100,
                                                       y: sourceWindow.frame.minY))
        }
        crossTarget.leftTabsStore?.replaceAll([tab("/tmp/x")], activeAt: 0)
        crossTarget.refreshTabStrip(side: .left)
        crossTarget.window?.contentView?.layoutSubtreeIfNeeded()
        if let sourceGeo = dragGeometry(),
           let targetGeo = crossTarget.dragGeometry(),
           let strip = targetGeo.tabStrips[.left],
           let taken = takeTabOut(side: .left, index: 0) {
            let lastMid = strip.tabRects.last?.midX ?? strip.rect.midX
            let source = FFDragSource(windowID: sourceGeo.windowID, side: .left, index: 0)
            let pointer = CGPoint(x: lastMid + 5, y: strip.rect.midY)
            let decision = FFDropResolver.resolve(source: source,
                                                  pointer: pointer,
                                                  geometries: [sourceGeo, targetGeo])
            if case .merge(let windowID, let side, let index) = decision,
               windowID == targetGeo.windowID,
               side == .left {
                crossTarget.acceptTab(taken, into: .tabStrip(window: crossTarget, side: .left, index: index))
                crossOK = crossTarget.leftTabsStore?.tabs.map { $0.state.path } == ["/tmp/x", taken.state.path]
            }
        }
        FFDebug.log("[SELFTEST] ⑩ 跨窗口标签条并入 \(crossOK ? "PASS" : "FAIL") 目标=\(String(describing: crossTarget.leftTabsStore?.tabs.map { $0.state.path }))")
        crossTarget.close()

        // 复原：把自检前的真实会话放回主窗口，再回到双栏
        leftStore.replaceAll([originalLeftTab])
        rightStore.replaceAll([originalRightTab])
        refreshTabStrip(side: .left)
        refreshTabStrip(side: .right)
        loadActiveTab(side: .left)
        loadActiveTab(side: .right)
        isSinglePaneMode = false
        Defaults[.singlePaneMode] = false
        applyPaneMode()
    }

    /// 交互决策表穷举自检（2026-10-20 #3）
    ///
    /// 决策表是纯函数（不依赖 AppKit），因此可以在启动时把
    /// 「区域 × 状态」的所有组合跑一遍，逐条断言结果符合预期。
    /// 漏掉一个组合 = 少一行表格 = 以后会变成一个 bug。
    func runInteractionPolicySelfTest() {
        var pass = 0
        var fail = 0

        /// 断言：某区域在某状态下应得到某意图
        func expect(_ region: FFRegion, _ state: FFInteractionState, _ want: FFIntent,
                    _ label: String) {
            let got = FFInteractionPolicy.intent(region: region, state: state)
            if got == want {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[POLICY] FAIL \(label)：\(region) + \(state) 期望 \(want) 实得 \(got)")
            }
        }

        for state in FFInteractionState.allCombinations {
            let tag = "侧栏\(state.sidebarVisible ? "可见" : "隐藏")/单栏\(state.singlePane ? "是" : "否")/缓冲内\(state.pointerInsideTabBuffer ? "是" : "否")/把手\(state.onResizeHandle ? "是" : "否")"

            // ⓪ 把手优先：命中调宽把手时任何区域都放行给 FFSplitView
            // （卡片 8pt 留白同时是「拖窗口」与「调宽」把手，两套手势打架的仲裁）
            if state.onResizeHandle {
                for region in FFRegion.allCases {
                    expect(region, state, .resizeDivider, "把手优先→放行 [\(tag)] \(region)")
                }
                continue
            }

            // ① 窗口区 → 拖窗口（状态无关）
            expect(.window, state, .dragWindow, "窗口区→拖窗口 [\(tag)]")

            // ② 标题区 → 拖窗口（性质等同系统标题栏）
            expect(.title, state, .dragWindow, "标题区→拖窗口 [\(tag)]")

            // ③ 面板区 → 按压反馈，不产生拖动
            expect(.panel, state, .pressFeedback, "面板区→按压反馈 [\(tag)]")

            // ④ 标签本体：缓冲内=重排 / 出缓冲=搬面板
            expect(.tab, state,
                   state.pointerInsideTabBuffer ? .reorderTab : .dragPane,
                   "标签本体 [\(tag)]")
        }

        // ⑤ 每条规则都必须至少命中一次（防止规则写了但永远走不到）
        for rule in FFInteractionPolicy.rules {
            var hit = false
            for region in FFRegion.allCases {
                for state in FFInteractionState.allCombinations {
                    if FFInteractionPolicy.matchedRuleName(region: region, state: state) == rule.name {
                        hit = true
                        break
                    }
                }
                if hit { break }
            }
            if hit {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[POLICY] FAIL 规则「\(rule.name)」在任何组合下都命中不到")
            }
        }

        // ⑥ 几何常量：C2 全局顶栏
        if FFInteractionPolicy.titleBandHeight == 42,
           FFInteractionPolicy.activeTabHeight == 30,
           FFInteractionPolicy.inactiveTabHeight == 26,
           FFInteractionPolicy.tabTopGap == 12,
           FFInteractionPolicy.topBarHitSize == 28,
           FFInteractionPolicy.tabSeamFillet == 10 {
            pass += 1
        } else {
            fail += 1
            FFDebug.log("[POLICY] FAIL 几何常量：第二轮应为 36/30/26/6/28/10")
        }

        FFDebug.log("[POLICY] 决策表穷举自检 通过\(pass) 失败\(fail)（区域\(FFRegion.allCases.count) × 状态\(FFInteractionState.allCombinations.count) + 规则可达性）")
    }

    /// 区域判定真机自检（2026-10-20 #3）
    ///
    /// 合成鼠标事件驱动不了「拖出条 → 搬面板」的浮层与落点，
    /// 而且事件链会经过系统标题栏带这一层——外部脚本测出来的结论不可靠。
    /// 这里改为**在应用内**直接对真实视图做 hitTest，验证
    /// 「这个窗口坐标点 → 哪个区域 → 什么意图」这条链路。
    func runRegionResolveSelfTest() {
        guard let window, let contentView = window.contentView else { return }
        contentView.layoutSubtreeIfNeeded()

        var pass = 0
        var fail = 0

        /// 断言：窗口坐标点应解析成某区域
        func expect(_ point: NSPoint, _ want: FFRegion, _ label: String) {
            let hit = contentView.hitTest(point)
            let got = FFAreaResolver.region(of: hit)
            if got == want {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[REGION] FAIL \(label)：点 \(point) 期望 \(want) 实得 \(String(describing: got)) 命中=\(String(describing: hit.map { String(describing: type(of: $0)) }))")
            }
        }

        // 找各区域的实际代表点（用真实视图 frame 反推，不靠硬编码坐标）
        let strip = leftTabStrip
        let toolbar = leftPaneToolbar
        let list = leftFileListView

        if let strip, let frame = strip.superview?.convert(strip.frame, to: contentView) {
            // 标签条空白处（远离标签胶囊，取右端）
            let blank = NSPoint(x: frame.maxX - 12, y: frame.midY)
            expect(blank, .title, "标签条空白")
            // 标签胶囊本体
            if let item = strip.subviews.compactMap({ $0 as? PaneTabItemView }).first,
               let itemFrame = item.superview?.convert(item.frame, to: contentView) {
                expect(NSPoint(x: itemFrame.midX, y: itemFrame.midY), .tab, "标签胶囊")
            }
        }

        if let toolbar, let frame = toolbar.superview?.convert(toolbar.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.midY), .panel, "工具栏")
        }

        if let list, let frame = list.superview?.convert(list.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.midY), .panel, "文件列表")
        }

        // 侧栏空白（底部）
        if let frame = sidebarView.superview?.convert(sidebarView.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.minY + 20), .window, "侧栏底部空白")
        }

        // 卡片四周 8pt 留白（wrapper 左缘）
        if let wrapper = leftPaneWrapper, let frame = wrapper.superview?.convert(wrapper.frame, to: contentView) {
            expect(NSPoint(x: frame.minX + 3, y: frame.midY), .panel, "卡片左缘留白（第五轮 C：不再拖窗口）")
        }

        // ⑥ 调宽把手：C2 顶栏内不算把手，分栏内部同一 X 才算
        if let split = paneSplitView, split.arrangedSubviews.count >= 2,
           let handleX = split.handleXPositions.first {
            let cv = contentView
            // 把手在「卡片外沿」，不是分隔线本身（分隔线在缝隙正中，差 8pt）
            let seamInCV = cv.convert(NSPoint(x: handleX, y: 0), from: split).x
            // 全局顶栏内：超出分栏 bounds，不应命中
            let inBar = NSPoint(x: seamInCV, y: cv.bounds.height - 14)
            if !isPointOnResizeHandle(windowPoint: inBar) {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[REGION] FAIL 全局顶栏内的缝隙 X 不应命中把手")
            }
            // 分栏内部：应命中
            let inPane = NSPoint(x: seamInCV, y: cv.bounds.height - 100)
            if isPointOnResizeHandle(windowPoint: inPane) {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[REGION] FAIL 分栏内部的缝隙 X 应命中把手")
            }
        }

        FFDebug.log("[REGION] 区域解析自检 通过\(pass) 失败\(fail)")
    }

    /// 拖动行为自检（2026-10-20 #3）
    ///
    /// 覆盖「区域 → 意图 → 实际动作」这条链路的最后一段：
    /// 决策表给出意图后，控制器分别执行「拖窗口」「按压反馈」「不拖动」。
    ///
    /// 说明：这里**不构造并派发 NSEvent**——`addLocalMonitorForEvents` 只拦截
    /// 经由 NSApplication 派发的事件，程序内造的合成事件到不了 monitor
    /// （`window.sendEvent` 与 `postEvent` 都绕开），测出来的结论不可靠。
    /// 事件派发本身由 AppKit 负责，不是我们的逻辑，因此不测；
    /// 测的是「拿到某个意图之后，控制器做的是不是该做的事」。
    func runDragBehaviorSelfTest() {
        guard let window, let contentView = window.contentView else { return }
        contentView.layoutSubtreeIfNeeded()

        var pass = 0
        var fail = 0

        /// 断言：某点应解析成某意图
        func expect(_ point: NSPoint, _ want: FFIntent, _ label: String) {
            let hit = contentView.hitTest(point)
            let state = FFInteractionState(sidebarVisible: isSidebarVisible,
                                           singlePane: isSinglePaneMode,
                                           pointerInsideTabBuffer: true)
            let got = FFAreaResolver.intent(for: hit, state: state)
            if got == want {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[BEHAVIOR] FAIL \(label)：点 \(point) 期望 \(want) 实得 \(got)")
            }
        }

        // ① 工具栏 → 按压反馈（不产生拖动）
        if let toolbar = leftPaneToolbar,
           let frame = toolbar.superview?.convert(toolbar.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.midY), .pressFeedback, "工具栏→按压反馈")
        }

        // ② 侧栏空白 → 拖窗口
        if let frame = sidebarView.superview?.convert(sidebarView.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.minY + 20), .dragWindow, "侧栏空白→拖窗口")
        }

        // ③ 标签条空白 → 拖窗口
        if let strip = leftTabStrip,
           let frame = strip.superview?.convert(strip.frame, to: contentView) {
            expect(NSPoint(x: frame.maxX - 20, y: frame.midY), .dragWindow, "标签条空白→拖窗口")
        }

        // ④ 标签胶囊在缓冲内 → 重排；出缓冲 → 搬面板
        if let strip = leftTabStrip,
           let item = strip.subviews.compactMap({ $0 as? PaneTabItemView }).first,
           let itemFrame = item.superview?.convert(item.frame, to: contentView) {
            let p = NSPoint(x: itemFrame.midX, y: itemFrame.midY)
            let hit = contentView.hitTest(p)
            var inBuffer = FFInteractionState(sidebarVisible: isSidebarVisible,
                                              singlePane: isSinglePaneMode,
                                              pointerInsideTabBuffer: true)
            expect(p, .reorderTab, "标签胶囊缓冲内→重排")
            inBuffer.pointerInsideTabBuffer = false
            let outGot = FFAreaResolver.intent(for: hit, state: inBuffer)
            if outGot == .dragPane {
                pass += 1
            } else {
                fail += 1
                FFDebug.log("[BEHAVIOR] FAIL 标签胶囊出缓冲→搬面板：实得 \(outGot)")
            }
        }

        // ⑤ 文件列表 → 面板区（框选，不拖动）
        if let list = leftFileListView,
           let frame = list.superview?.convert(list.frame, to: contentView) {
            expect(NSPoint(x: frame.midX, y: frame.midY), .pressFeedback, "文件列表→不拖动")
        }

        FFDebug.log("[BEHAVIOR] 拖动行为自检 通过\(pass) 失败\(fail)")
    }

    /// 面板宽度自检（Phase 3）：12pt 热区 / 软最小 / 吸附 / 双击 50/50。
    func runPaneWidthSelfTest() {
        var pass = 0
        var fail = 0
        func check(_ ok: Bool, _ label: String) {
            if ok { pass += 1 } else { fail += 1; FFDebug.log("[WIDTH] FAIL \(label)") }
        }

        check(abs(FFDividerGlowMath.hotZoneRadius * 2 - 12) < 0.01,
              "分栏热区应为 12pt（实为 \(FFDividerGlowMath.hotZoneRadius * 2)）")
        check(FFPaneWidthMath.effectiveMin(total: 1200) == 400,
              "宽窗口首选最小应为 400")
        check(FFPaneWidthMath.effectiveMin(total: 780) == 390,
              "1060 窗口 + 280 侧栏时应软降到 390")
        check(FFPaneWidthMath.effectiveMin(total: 720) == 360,
              "窄窗口硬下限应为 360")
        check(abs(FFPaneWidthMath.snappedRatio(0.494, total: 1000) - 0.5) < 0.001,
              "49.4% 应吸附到 50%")
        check(abs(FFPaneWidthMath.doubleClickLeft(total: 1200) - 600) < 0.01,
              "双击应回到 50/50")
        if let split = paneSplitView {
            check(split.adaptivePaneMinimum, "双面板分栏应启用软最小")
            check(split.allowsRatioGestures, "双面板分栏应启用吸附/双击")
            check(split.handleXPositions.count == 2,
                  "双栏应有两个调宽把手（实为 \(split.handleXPositions.count)）")
        } else {
            check(false, "缺少双面板分栏")
        }
        FFDebug.log("[WIDTH] 面板宽度自检 通过\(pass) 失败\(fail)")
    }

    /// 图二压力自检（Phase 0）：20 轮隐藏/显示侧栏 × 单/双栏 × 左右活动面板。
    ///
    /// 每轮只读快照，不主动重绘；结束后恢复用户原来的侧栏/单双栏/活动面板/窗口尺寸。
    func runLayoutStressSelfTest() {
        guard let window, paneSplitView != nil else {
            FFDebug.log("[LAYOUT] FAIL 无窗口或分栏")
            return
        }
        let wasSingle = isSinglePaneMode
        let wasSidebar = isSidebarVisible
        let wasActive = activePane
        let wasFrame = window.frame
        let defaults = UserDefaults.standard
        let oldSidebarHidden = defaults.object(forKey: "sidebar_hidden")

        var failures: [String] = []
        func check(_ phase: String) {
            window.contentView?.layoutSubtreeIfNeeded()
            failures.append(contentsOf: layoutAnomalies(phase: phase).map { "\(phase): \($0)" })
        }

        for cycle in 0..<20 {
            setSidebarVisible(false, animated: false)
            check("第\(cycle)轮-隐藏侧栏")
            activePane = (cycle % 2 == 0) ? .right : .left
            isSinglePaneMode = true
            applyPaneMode()
            check("第\(cycle)轮-单栏-\(activePane)")
            setSidebarVisible(true, animated: false)
            check("第\(cycle)轮-显示侧栏")
            isSinglePaneMode = false
            applyPaneMode()
            check("第\(cycle)轮-双栏")
        }

        activePane = wasActive
        isSinglePaneMode = wasSingle
        applyPaneMode()
        if isSidebarVisible != wasSidebar {
            setSidebarVisible(wasSidebar, animated: false)
        }
        window.setFrame(wasFrame, display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        if let oldSidebarHidden {
            defaults.set(oldSidebarHidden, forKey: "sidebar_hidden")
        } else {
            defaults.removeObject(forKey: "sidebar_hidden")
        }

        for failure in failures.prefix(20) {
            FFDebug.log("[LAYOUT] FAIL \(failure)")
        }
        FFDebug.log("[LAYOUT] 布局压力自检 20轮 失败\(failures.count)")
    }

    /// 侧栏隐藏后的标签避让自检（2026-10-21 C2）。
    ///
    /// 真实路径：setSidebarVisible(false) → 顶栏工具/侧栏键常驻 →
    /// 标签组整体右移让开按钮；面板工具栏仍保持 8pt 缩进。
    func runSidebarAvoidanceSelfTest() {
        guard let window, let bar = globalTopBar else {
            FFDebug.log("[AVOID] FAIL 无窗口或全局顶栏")
            return
        }
        let wasVisible = isSidebarVisible
        let testSide: PaneSide = (!isSinglePaneMode || activePane == .left) ? .left : .right
        guard let strip = tabStrip(for: testSide) else {
            FFDebug.log("[AVOID] FAIL 无可用标签条")
            return
        }

        setSidebarVisible(false, animated: false)
        window.contentView?.layoutSubtreeIfNeeded()
        updateTabStripFrames()
        window.contentView?.layoutSubtreeIfNeeded()

        var pass = 0
        var fail = 0
        func check(_ ok: Bool, _ label: String) {
            if ok { pass += 1 } else { fail += 1; FFDebug.log("[AVOID] FAIL \(label)") }
        }

        let tabLeading = FFActivePaneBorderView.edgeOutset + FFInteractionPolicy.tabInsetFromPanel
        let stripFrame = strip.convert(strip.bounds, to: nil)
        let sidebarFrame = bar.convert(bar.sidebarButton.frame, to: nil)
        let themeFrame = bar.convert(bar.themeButton.frame, to: nil)
        let active = strip.allTabItems().first(where: { $0.isActive })
        let tabFrame = active?.convert(active?.bounds ?? .zero, to: nil) ?? .zero

        check(stripFrame.minX >= sidebarFrame.maxX,
              "隐藏侧栏后标签组必须让开侧栏键（\(stripFrame.minX) vs \(sidebarFrame.maxX)）")
        check(tabFrame.minX >= stripFrame.minX + tabLeading - 1,
              "首个标签应对齐标签组内缩 \(tabLeading)（\(tabFrame.minX) vs \(stripFrame.minX)）")
        check(stripFrame.maxX <= themeFrame.minX + 1,
              "标签组右缘不能进入右侧按钮区（\(stripFrame.maxX) vs \(themeFrame.minX)）")
        check(tabFrame.height >= FFInteractionPolicy.activeTabHeight - 0.5,
              "隐藏侧栏后活动标签仍应是 30pt（实为 \(tabFrame.height)）")
        check(leftPaneToolbar.leadingInset == 8 && rightPaneToolbar.leadingInset == 8,
              "隐藏侧栏后两侧工具栏仍应保持 8pt 缩进")

        if wasVisible {
            setSidebarVisible(true, animated: false)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        refreshTabStrip(side: testSide)
        FFDebug.log("[AVOID] 侧栏隐藏避让自检 通过\(pass) 失败\(fail)")
    }

    /// 标签焊接自检（2026-10-20 #4）
    ///
    /// 验证「标签底边 = 面板顶边」「上方间隙 = 8」「非活动比活动矮 6」
    /// 「合并轮廓真的带凸起」这四件事。这些一旦错了，表现就是
    /// 「标签又浮起来了」或「发光不跟标签」，都是肉眼才能发现的问题。
    func runTabWeldSelfTest() {
        var pass = 0
        var fail = 0

        func check(_ ok: Bool, _ label: String) {
            if ok { pass += 1 } else { fail += 1; FFDebug.log("[WELD] FAIL \(label)") }
        }

        // 焊接自检需要「活动 + 非活动」同屏才有意义。
        // 自检会临时补标签，结束后还原，避免污染用户会话。
        let leftStore = tabsStore(for: .left)
        let rightStore = tabsStore(for: .right)
        let originalLeftTabs = leftStore?.tabs ?? []
        let originalRightTabs = rightStore?.tabs ?? []
        let originalLeftActive = leftStore?.activeIndex ?? 0
        let originalRightActive = rightStore?.activeIndex ?? 0
        if let leftStore, leftStore.count < 2 { _ = newTab(in: .left) }
        if let rightStore, rightStore.count < 2 { _ = newTab(in: .right) }
        window?.contentView?.layoutSubtreeIfNeeded()
        defer {
            leftStore?.replaceAll(originalLeftTabs, activeAt: originalLeftActive)
            rightStore?.replaceAll(originalRightTabs, activeAt: originalRightActive)
            refreshTabStrip(side: .left)
            refreshTabStrip(side: .right)
            loadActiveTab(side: .left)
            loadActiveTab(side: .right)
        }

        // ① 常量（C2）
        check(FFInteractionPolicy.titleBandHeight == 42, "顶栏应为 42")
        check(FFInteractionPolicy.activeTabHeight == 30, "活动标签应为 30")
        check(FFInteractionPolicy.tabTopGap == 12, "上方空条应为 12")
        check(FFInteractionPolicy.inactiveTabHeight == 26, "非活动标签应为 26")
        check(FFInteractionPolicy.inactiveTabTopGap
              + FFInteractionPolicy.inactiveTabHeight
              + FFInteractionPolicy.inactiveTabBottomGap
              == FFInteractionPolicy.titleBandHeight,
              "非活动：14 上间隙 + 26 高 + 2 下空隙 应等于 42")
        // 内凹不能压进面板圆角
        check(FFInteractionPolicy.tabInsetFromPanel
              >= FFTabSilhouette.panelCorner + FFInteractionPolicy.tabSeamFillet,
              "标签左缘退让 \(FFInteractionPolicy.tabInsetFromPanel) 应 ≥ 面板圆角 16 + 内凹 10")

        // ② 活动标签几何：底边贴 0、顶边 = 带高 − 上间隙
        for (name, strip) in [("左", leftTabStrip), ("右", rightTabStrip)] {
            guard let strip, let tab = strip.activeTabFrame else { continue }
            check(abs(tab.minY) < 0.5, "\(name)标签底边应贴 0（实为 \(tab.minY)）")
            check(abs(tab.maxY - (strip.bounds.height - FFInteractionPolicy.tabTopGap)) < 0.5,
                  "\(name)标签顶边应 = \(strip.bounds.height - FFInteractionPolicy.tabTopGap)（实为 \(tab.maxY)）")
            check(tab.minX >= FFInteractionPolicy.tabInsetFromPanel,
                  "\(name)标签左缘应 ≥ 退让量（实为 \(tab.minX)）")
        }

        // ③ 非活动标签：在 38pt 栈内垂直居中，中心线与活动标签一致
        for (name, strip) in [("左", leftTabStrip), ("右", rightTabStrip)] {
            guard let strip, strip.subviews.count > 0 else { continue }
            let items = strip.allTabItems()
            guard items.count >= 2, let active = items.first(where: { $0.isActive }) else { continue }
            let inactive = items.filter { !$0.isActive }
            for item in inactive {
                let f = item.convert(item.bounds, to: strip)
                let a = active.convert(active.bounds, to: strip)
                check(abs(f.midY - a.midY) < 0.5, "\(name)非活动标签中心线应与活动对齐")
                check(abs(f.minY - FFInteractionPolicy.inactiveTabBottomGap) < 0.5,
                      "\(name)非活动标签底边应离面板 2（实为 \(f.minY)）")
                check(abs(f.maxY - (FFInteractionPolicy.titleBandHeight - FFInteractionPolicy.inactiveTabTopGap)) < 0.5,
                      "\(name)非活动标签顶边应留 2（实为 \(f.maxY)）")
            }
        }

        // ④ 不变量：发光收到的矩形 == 当前活动标签（换算到发光坐标系）
        if let strip = leftTabStrip, let glow = leftActiveBorder,
           let wrapper = leftPaneWrapper, let tab = strip.activeTabFrame {
            if let got = glow.tabRect {
                // C2：标签底边 = 顶栏底边 = 面板顶边（wrapper 顶部，y = wrapper 高度）
                check(abs(got.minY - glow.bounds.height) < 1,
                      "发光收到的标签底边应等于面板顶边（实为 \(got.minY) vs \(glow.bounds.height)）")
                // 标签向上高出面板一个活动标签高度
                check(abs(got.maxY - (glow.bounds.height + FFInteractionPolicy.activeTabHeight)) < 1,
                      "发光收到的标签顶边应高出面板 \(FFInteractionPolicy.activeTabHeight)（实为 \(got.maxY) vs \(glow.bounds.height + FFInteractionPolicy.activeTabHeight)）")
                check(abs(got.width - tab.width) < 1, "发光收到的标签宽度应与标签一致")
                // 横向：与 activeTabFrame 换算后一致
                let converted = wrapper.convert(tab, from: strip)
                check(abs(got.minX - converted.minX) < 1, "发光横向位置应与标签一致")
            } else {
                check(false, "发光没收到标签矩形")
            }
        }

        // ⑤ 合并轮廓真的带凸起（不是退化成矩形）
        let panel = NSRect(x: 8, y: 8, width: 540, height: 800)
        let tab = NSRect(x: 36, y: panel.maxY, width: 120,
                         height: FFInteractionPolicy.activeTabHeight)
        let withTab = FFTabSilhouette.composite(panel: panel, tab: tab)
        let withoutTab = FFTabSilhouette.composite(panel: panel, tab: nil)
        check(withTab.bounds.height > withoutTab.bounds.height + 20,
              "有标签的轮廓应比无标签高出一个标签高度（\(withTab.bounds.height) vs \(withoutTab.bounds.height)）")

        // ⑥ A1 背板接线：背板必须可见、拿到活动标签矩形并填卡片色；
        // 活动标签自己不能再画背景，否则会盖住内凹肩线。
        for (name, strip) in [("左", leftTabStrip), ("右", rightTabStrip)] {
            guard let strip else { continue }
            guard let backdrop = strip.subviews.compactMap({ $0 as? PaneTabStripBackdrop }).first else {
                check(false, "\(name)标签条缺少焊接背板")
                continue
            }
            check(!backdrop.isHidden, "\(name)焊接背板应可见")
            check(backdrop.tabRect != nil, "\(name)焊接背板应拿到活动标签矩形")
            let alpha = backdrop.fillColor.usingColorSpace(.deviceRGB)?.alphaComponent ?? 0
            check(alpha > 0.9, "\(name)焊接背板应填不透明卡片色（alpha=\(alpha)）")
            let activeItem = strip.allTabItems().first(where: { $0.isActive })
            let tabAlpha = activeItem?.layer?.backgroundColor?.alpha ?? 0
            check(tabAlpha < 0.01, "\(name)活动标签不应自己画背景（alpha=\(tabAlpha)）")
            let contentCenter = strip.bounds.height - FFTopBarMetrics.centerline
            if let plus = strip.subviews.compactMap({ $0 as? FFHoverIconButton }).first {
                let plusRect = plus.alignmentRect(forFrame: plus.frame)
                let plusFrame = strip.convert(plusRect, from: plus.superview)
                check(abs(plusFrame.midY - contentCenter) < 0.5,
                      "\(name)＋中心应落在 18pt 中线（\(plusFrame.midY) vs \(contentCenter)）")
            }
            if let activeItem,
               let close = activeItem.subviews.compactMap({ $0 as? FFTabCloseButton }).first {
                let closeRect = close.alignmentRect(forFrame: close.frame)
                let closeFrame = strip.convert(closeRect, from: close.superview)
                check(abs(closeFrame.midY - contentCenter) < 0.5,
                      "\(name)关闭×中心应落在 18pt 中线（\(closeFrame.midY) vs \(contentCenter)）")
            }
        }

        FFDebug.log("[WELD] 标签焊接自检 通过\(pass) 失败\(fail)")
    }

    /// 列表列 / 窗口外壳 / 切换动画自检（2026-10-20 #3 #5 #2 #10）
    func runListShellSelfTest() {
        var pass = 0
        var fail = 0
        func check(_ ok: Bool, _ label: String) {
            if ok { pass += 1 } else { fail += 1; FFDebug.log("[SHELL] FAIL \(label)") }
        }

        // ① 列定义：默认四列、名称必选、大小右对齐
        let defaults = FFListColumn.allCases.filter { $0.defaultVisible }
        check(defaults == [.name, .kind, .size, .modified],
              "默认列应为 名称/类型/大小/修改日期（实为 \(defaults.map { $0.rawValue })）")
        check(FFListColumn.name.isRequired && !FFListColumn.kind.isRequired, "只有名称是必选列")
        check(FFListColumn.size.alignment == .right, "大小列应右对齐")
        check(FFListColumn.name.alignment == .left, "名称列应左对齐")

        // ② 可见性切换 + 持久化往返
        let original = FFListColumnsState.visibleColumns()
        // 断言「翻转」而不是「一定变为可见」——默认值可能是用户改过的
        let createdBefore = FFListColumnsState.isVisible(.created)
        FFListColumnsState.toggle(.created)
        check(FFListColumnsState.isVisible(.created) == !createdBefore,
              "切换创建日期应翻转可见性（前=\(createdBefore)）")
        FFListColumnsState.toggle(.created)
        FFListColumnsState.toggle(.name)   // 必选列：不应生效
        check(FFListColumnsState.isVisible(.name), "名称列不可关闭")
        FFListColumnsState.setVisible(original)
        check(FFListColumnsState.visibleColumns() == original, "可见列应能还原")

        // ③ 放不下时的收起顺序：说明 → 标签 → 创建日期 → 类型 → 大小 → 修改日期
        let all = FFListColumn.allCases
        // 用**默认宽度**算（用户手动调过的列宽会存盘，不该影响这条断言）
        let defaultWidths = Dictionary(uniqueKeysWithValues: all.map { ($0, $0.defaultWidth) })
        let narrow = FFListColumnsState.columnsFitting(in: 380, from: all, widths: defaultWidths)
        check(narrow.contains(.name), "名称列永不被收起")
        check(!narrow.contains(.comment), "窄面板应先收起说明列")
        let wide = FFListColumnsState.columnsFitting(in: 2000, from: all, widths: defaultWidths)
        check(wide.count == all.count, "宽面板应显示全部列")

        // ④ 排序键：只有四个固定 key，可选列不给 prototype
        check(FFListColumn.kind.sortKey == "type" && FFListColumn.size.sortKey == "size",
              "类型/大小列排序键应为 type/size")
        check(FFListColumn.created.sortKey == nil && FFListColumn.comment.sortKey == nil,
              "创建日期/说明列不支持排序")

        // ⑤ 窗口圆角（半径 20 + 连续曲率）—— P03（2026-12-03）由 12 提升到 20。
        check(FFWindowShape.cornerRadius == 20, "窗口圆角应为 20")
        if let window, let layer = window.contentView?.layer {
            check(abs(layer.cornerRadius - 20) < 0.5, "窗口 contentView 应设 20 圆角")
            check(layer.cornerCurve == .continuous, "窗口圆角应为连续曲率（非圆弧）")
        }

        // ⑥ 切换动画参数
        check(abs(FFPaneModeAnimator.duration - 0.36) < 0.001, "切换时长应为 0.36s")

        // ⑦ 垂直中线：名称列图标/文字与各元信息列都用 centerY（R-10）
        if let list = leftFileListView {
            check(list.usesSharedRowMidline, "名称列图标与文字应共用行中线")
            check(list.visibleColumnIDs.contains(FFListColumn.size.rawValue)
                  || !FFListColumnsState.isVisible(.size),
                  "可见列与状态应一致")
        }

        // ⑧ 可选列真的能渲染出内容（用独立探针，不依赖当前目录里恰好有文件）
        let probe = FileListView(frame: NSRect(x: 0, y: 0, width: 700, height: 400))
        let probeVM = PaneViewModel()
        probe.viewModel = probeVM
        probeVM.state.path = "/tmp"
        probeVM.state.files = [
            FileEntry(path: "/tmp/self-test.txt",
                      name: "self-test.txt",
                      isDirectory: false,
                      size: 1234,
                      modificationDate: Date(),
                      creationDate: Date())
        ]
        probe.reloadData()
        probe.layoutSubtreeIfNeeded()
        let kind = probe.debugCellText(for: .kind, row: 0) ?? ""
        let size = probe.debugCellText(for: .size, row: 0) ?? ""
        let modified = probe.debugCellText(for: .modified, row: 0) ?? ""
        let created = probe.debugCellText(for: .created, row: 0) ?? ""
        check(!kind.isEmpty, "类型列应有内容（实为「\(kind)」）")
        check(!size.isEmpty, "大小列应有内容")
        check(!modified.isEmpty, "修改日期列应有内容")
        check(!created.isEmpty, "创建日期列应有内容（可选列渲染路径）")

        FFDebug.log("[SHELL] 列表与外壳自检 通过\(pass) 失败\(fail)")
    }

    /// 操作区左半 / 右半各取一个窗口坐标点
    private func windowPointInOperationHalf(side: PaneSide) -> NSPoint {
        guard let cv = window?.contentView else { return NSPoint(x: 100, y: 100) }
        let sidebarRight = sidebarView.superview.map {
            cv.convert(sidebarView.frame, from: $0).maxX
        } ?? 0
        let midX = (sidebarRight + cv.bounds.width) / 2
        let x = side == .left ? (sidebarRight + midX) / 2 : (midX + cv.bounds.width) / 2
        return cv.convert(NSPoint(x: x, y: cv.bounds.midY), to: nil)
    }

    /// 某个面板主体的一个窗口坐标点
    private func windowPointInPane(_ side: PaneSide) -> NSPoint {
        let wrapper = side == .left ? leftPaneWrapper : rightPaneWrapper
        guard let cv = window?.contentView, let view = wrapper, view.superview != nil else {
            return NSPoint(x: 100, y: 100)
        }
        let frame = cv.convert(view.frame, from: view.superview)
        return cv.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
    }

    // MARK: - Plan 08 · M5（Q01）QA 巡检器所需的稳定访问器

    /// 焦点卡的内容类型（巡检器判定「焦点是不是工具卡」用）。
    ///
    /// 用 `cardDeck.focusedCardIDForQA` 而不是 `boundTabID(slot: activePaneSlot)`：
    /// 前者是**渲染层**的焦点（用户眼睛看到的哪张卡），后者是标签归属槽位 ——
    /// 同侧双卡 / 工具卡挡在前面时两者会分叉，巡检必须看渲染层。
    var focusedCardContentForQA: FFTabContent? {
        guard isCardDeckTakeoverOn else { return nil }
        if let focusedCardID = cardDeck.focusedCardIDForQA,
           let content = tabSession(for: focusedCardID)?.content {
            return content
        }
        guard let cardID = boundTabID(slot: activePaneSlot) else { return nil }
        return tabSession(for: cardID)?.content
    }

    /// 侧栏当前实际宽度（调宽把手断言「宽度真的变了」）。
    var sidebarWidthForQA: CGFloat { sidebarView.frame.width }
    // MARK: - M6（Plan 09）· 新增 QA 探针

    /// 某槽位当前视图模式（列表 / 网格）。
    func viewModeForQA(slot: Int) -> ViewMode { viewModel(slot: slot).state.viewMode }
    /// 某槽位的面板工具栏（QA 走 `paneToolbar(_:didChangeViewMode:)` 这条真实出口）。
    func paneToolbarForQA(slot: Int) -> PaneToolbar? { paneToolbar(slot: slot) }



    /// Q01 巡检专用：读/写持久化的侧栏宽度偏好。
    ///
    /// 为什么需要它：`applySidebarWidthDelta` 会把新宽度写进 `sidebarWidthPreference`，
    /// 松手落盘后 `Defaults[.sidebarWidth]` 也随之变成 180 —— 那是**用户级**偏好，
    /// 巡检跑完会留在真机上，下一轮全量 swift-test 读到的就是 180pt 侧栏，
    /// 于是 `FFDeckTakeoverTests` / `FlowFinderUITreeAuditTests` 里按 1400pt 窗口
    /// 推导的栏数断言全部偏移（本轮实测 9 条假红）。巡检必须自己擦掉痕迹。
    var persistedSidebarWidthForQA: Double { Defaults[.sidebarWidth] }
    func setPersistedSidebarWidthForQA(_ value: Double) {
        Defaults[.sidebarWidth] = value
    }
    /// 走与真实拖拽**同一条**收口路径施加宽度增量（B03 的 applySidebarWidthDelta）。
    func applySidebarWidthDeltaForQA(_ delta: CGFloat) {
        applySidebarWidthDelta(delta)
    }

    /// 底坞当前缩略图路径（T00a 防串行断言）。
    ///
    /// Wave 1：全窗只有一份 model，`slot` 参数保留只为不动既有 QA 调用点。
    func dockThumbnailPathsForQA(slot: Int) -> [String] {
        _ = slot
        return windowDockCoordinator.model.payload.selectedThumbnailPaths
    }

    /// 卡头当前是否处于 36pt 紧凑态（T00b 复位断言）。
    func cardHeaderIsCompactForQA(slot: Int) -> Bool {
        cardHeaderScrollStatesBySlot[slot]?.isCompact ?? false
    }

    /// 开一张起始页卡（窗口内已有起始页时直接复用）。
    @discardableResult
    func openNewCardTabForQA() -> Bool {
        for slot in [0, 1, 2] {
            guard let store = tabsStore(slot: slot) else { continue }
            if let existing = store.tabs.first(where: { $0.content.isNewCard }) {
                applyCardFocus(cardID: existing.id)
                return true
            }
        }
        newTab(slot: activePaneSlot, path: viewModel(slot: activePaneSlot).state.path)
        return true
    }

    /// 把某张**文件卡**（目录卡）聚焦到指定路径（Q01 抓拍用）。
    ///
    /// 与 `focusFolderCard(path:)` 的差别：那个只在「已经有同路径目录卡」时才命中，
    /// 抓拍时更常见的情形是「只开着工具卡」，所以要先把活动槽位的文件卡导航过去，
    /// 再按卡 id 聚焦。返回是否成功聚焦。
    @discardableResult
    func focusFolderCardForQA(path: String) -> Bool {
        let target = (path as NSString).standardizingPath
        for slot in [0, 1, 2] where boundTabID(slot: slot) != nil {
            guard let store = tabsStore(slot: slot) else { continue }
            guard let index = store.tabs.firstIndex(where: { $0.isFileTab }) else { continue }
            if index != store.activeIndex { selectTab(slot: slot, index: index) }
            viewModel(slot: slot).navigate(to: target)
            if let refreshed = tabsStore(slot: slot), refreshed.tabs.indices.contains(index) {
                let cardID = refreshed.tabs[index].id
                syncDeckCards()
                applyCardFocus(cardID: cardID)
                return cardDeck.focusedCardIDForQA == cardID
            }
        }
        return false
    }

    /// 把舞台焦点对齐到「活动槽位当前活动标签」那张卡（Q01 抓拍用）。
    ///
    /// 抓拍时 `openToolTab` 只做 `selectTab`（标签层选中），舞台焦点由 `applyCardFocus`
    /// 单独写。真机上两者通常同步，但工具卡复用时（例如设置卡已在别的槽位打开）
    /// 舞台焦点会停在上一次点过的卡上——于是截图拍到的是上一张卡。
    /// 这里显式对齐一次，保证「拍到的就是刚打开的那张」。
    @discardableResult
    func focusActiveTabCardForQA() -> Bool {
        guard let store = tabsStore(slot: activePaneSlot) else { return false }
        let id = store.active.id
        applyCardFocus(cardID: id)
        return cardDeck.focusedCardIDForQA == id
    }

    /// 焦点卡当前路径（巡检器断言「真的导航过去了」；读渲染层焦点卡的会话）。
    var focusedCardPathForQA: String? {
        guard isCardDeckTakeoverOn else { return nil }
        if let focusedCardID = cardDeck.focusedCardIDForQA,
           let session = tabSession(for: focusedCardID) {
            return session.state.path
        }
        return nil
    }

    /// 卡片流当前视口锚点与可容纳卡片数（露边步进断言用）。
    var deckActiveTrackIndexForQA: Int { cardDeck.activeTrackIndex }
    var deckVisibleCountForQA: Int { cardDeck.metrics.visibleCount }

    /// 侧栏调宽把手是否已装（B03 断言）。
    var sidebarResizeHandleForQA: FFSidebarResizeHandle? { sidebarResizeHandle }

    /// 窗口坐标点是否落在调宽把手热区内（B03：不能落到拖窗逻辑上）。
    func isPointOnResizeHandleForQA(_ point: NSPoint) -> Bool {
        isPointOnResizeHandle(windowPoint: point)
    }

    /// 内置终端抽屉开合（B01 断言用）。
    func setTerminalDrawerOpenForQA(_ open: Bool, slot: Int) {
        setTerminalDrawerOpen(open, forSlot: slot, animated: false)
    }
}
#endif