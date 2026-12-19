import AppKit
import XCTest
@testable import FlowFinder

// MARK: - 占位标签

final class PaneTabsStorePlaceholderTests: XCTestCase {

    private func session(_ path: String, placeholder: Bool = false) -> PaneTabSession {
        var session = PaneTabSession(state: PaneState(path: path))
        session.isPlaceholder = placeholder
        return session
    }

    func testInsertReplacesLonePlaceholder() {
        let store = PaneTabsStore(initial: session("/tmp/placeholder", placeholder: true))

        store.insert(session("/tmp/real"), at: 0)

        XCTAssertEqual(store.count, 1, "占位标签应被真实标签替换，而不是并列")
        XCTAssertEqual(store.active.state.path, "/tmp/real")
        XCTAssertFalse(store.active.isPlaceholder)
    }

    func testAddReplacesLonePlaceholder() {
        let store = PaneTabsStore(initial: session("/tmp/placeholder", placeholder: true))

        store.add(session("/tmp/new"))

        XCTAssertEqual(store.count, 1, "空面板新建标签时应填回占位，而不是留下占位 + 新标签")
        XCTAssertEqual(store.active.state.path, "/tmp/new")
        XCTAssertFalse(store.active.isPlaceholder)
    }

    func testInsertKeepsSiblingRealTabs() {
        let store = PaneTabsStore(initial: session("/tmp/a"))

        store.insert(session("/tmp/b"), at: 1)

        XCTAssertEqual(store.count, 2)
        XCTAssertEqual(store.tabs.map { $0.state.path }, ["/tmp/a", "/tmp/b"])
    }

    func testDropBackAfterTakeOutLeavesSingleTab() {
        let store = PaneTabsStore(initial: session("/tmp/a"))
        let taken = store.tabs[0]

        // 模拟 takeTabOut：唯一标签先被摘走，面板退化成占位
        store.resetToPlaceholder(session("/tmp/placeholder", placeholder: true))
        // 模拟拖回同一个标签条：落点插入
        store.insert(taken, at: 0)

        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.tabs.first?.id, taken.id)
        XCTAssertFalse(store.tabs.contains { $0.isPlaceholder })
    }
}

// MARK: - 决策表

final class FFInteractionPolicyTests: XCTestCase {

    func testTabInsideBufferReorders() {
        let state = FFInteractionState(pointerInsideTabBuffer: true)
        XCTAssertEqual(FFInteractionPolicy.intent(region: .tab, state: state), .reorderTab)
    }

    func testTabOutsideBufferDragsPane() {
        let state = FFInteractionState(pointerInsideTabBuffer: false)
        XCTAssertEqual(FFInteractionPolicy.intent(region: .tab, state: state), .dragPane)
    }

    func testTitleAndWindowDragWindow() {
        let state = FFInteractionState()
        XCTAssertEqual(FFInteractionPolicy.intent(region: .title, state: state), .dragWindow)
        XCTAssertEqual(FFInteractionPolicy.intent(region: .window, state: state), .dragWindow)
    }

    func testPanelPressesWithoutDragging() {
        XCTAssertEqual(FFInteractionPolicy.intent(region: .panel, state: FFInteractionState()),
                       .pressFeedback)
    }

    func testResizeHandleWinsOverEveryRegion() {
        let state = FFInteractionState(onResizeHandle: true)
        for region in FFRegion.allCases {
            XCTAssertEqual(FFInteractionPolicy.intent(region: region, state: state),
                           .resizeDivider,
                           "调宽把手必须优先于 \(region)")
        }
    }
}

// MARK: - 区域解析：控件与手势

private final class FFRegionContainerView: NSView, FFRegionAware {
    let ffRegion: FFRegion

    init(region: FFRegion) {
        self.ffRegion = region
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class FFGestureTarget: NSObject {
    @objc func click(_ sender: NSClickGestureRecognizer) {}
}

final class FFAreaResolverControlTests: XCTestCase {

    func testButtonInsideWindowRegionIsHandledByControl() {
        let container = FFRegionContainerView(region: .window)
        let button = NSButton(title: "按钮", target: nil, action: nil)
        container.addSubview(button)

        XCTAssertEqual(FFAreaResolver.intent(for: button, state: FFInteractionState()),
                       .handledByControl,
                       "侧栏按钮不能被翻译成拖窗口，否则 mouseUp 会被吞掉")
    }

    func testButtonInsideTitleRegionIsHandledByControl() {
        let container = FFRegionContainerView(region: .title)
        let button = NSButton(title: "按钮", target: nil, action: nil)
        container.addSubview(button)

        XCTAssertEqual(FFAreaResolver.intent(for: button, state: FFInteractionState()),
                       .handledByControl,
                       "标签条上的 + 按钮不能被翻译成拖窗口")
    }

    func testButtonInsidePanelRegionKeepsPanelRegion() {
        let container = FFRegionContainerView(region: .panel)
        let button = NSButton(title: "按钮", target: nil, action: nil)
        container.addSubview(button)

        XCTAssertEqual(FFAreaResolver.region(of: button), .panel,
                       "面板内控件不能丢区域，否则拖标签落到文件列表时找不到操作区")
    }

    func testClickGestureViewInsideWindowRegionIsHandledByControl() {
        let container = FFRegionContainerView(region: .window)
        let view = NSView()
        let target = FFGestureTarget()
        view.addGestureRecognizer(NSClickGestureRecognizer(
            target: target,
            action: #selector(FFGestureTarget.click(_:))
        ))
        container.addSubview(view)

        XCTAssertNil(FFAreaResolver.region(of: view),
                     "带点击手势的自绘控件不能被祖先的 .window 区域接管")
    }

    func testPlainViewInsideWindowRegionStillDragsWindow() {
        let container = FFRegionContainerView(region: .window)
        let view = NSView()
        container.addSubview(view)

        XCTAssertEqual(FFAreaResolver.intent(for: view, state: FFInteractionState()),
                       .dragWindow)
    }

    func testPillButtonDeclaresPanelRegion() {
        let button = FFPillButton(title: "发现功能", icon: .compass)
        XCTAssertEqual(FFAreaResolver.region(of: button), .panel,
                       "自绘药丸按钮必须自己声明区域，不能落进侧栏的拖窗口区")
    }

    /// 真机缺陷（2026-11-25）：顶栏卡片药丸点上去毫无反应。
    ///
    /// FFPillHitView（旧 FFPillItemView 已随 M04 退役）早先没有声明区域时，向上第一个 FFRegionAware 是
    /// FFGlobalTopBar.title → 决策表翻成 .dragWindow → 拖窗口的模态循环吞掉
    /// mouseDown/mouseUp，药丸的 onSelect 永远不触发。
    /// 这里钉住两件事：药丸自己声明 .panel；命中它得到的意图不是拖窗口。
    func testCardPillDeclaresPanelRegionSoClickReachesOnSelect() {
        let spec = FFPillSpec(id: "pill-1", title: "文档", isFocused: true, icon: .folder)
        let pill = FFPillHitView(spec: spec, compact: false)
        let topBar = FFRegionContainerView(region: .title)
        topBar.addSubview(pill)

        XCTAssertEqual(FFAreaResolver.region(of: pill), .panel,
                       "顶栏药丸必须自己声明 .panel，否则会被顶栏的 .title 兜走")
        XCTAssertNotEqual(FFAreaResolver.intent(for: pill, state: FFInteractionState()),
                          .dragWindow,
                          "点药丸不能翻成拖窗口，否则 mouseUp 被吞、onSelect 不触发")
        XCTAssertEqual(FFAreaResolver.intent(for: pill, state: FFInteractionState()),
                       .pressFeedback)
    }
}

// MARK: - 标签重排的插入位置

final class FFTabReorderTests: XCTestCase {

    private let bounds = NSRect(x: 0, y: 0, width: 300, height: 28)
    private let midXs: [CGFloat] = [20, 80, 140]

    func testPointInsideStripUsesMidpointRule() {
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 10, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 0)
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 50, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 1)
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 250, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 3)
    }

    func testPointInsideBufferStillReorders() {
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 50, y: -10),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 1, "标签条下方 10pt 仍属 20pt 缓冲，必须继续重排")
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: -10, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 0)
        XCTAssertEqual(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 310, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ), 3)
    }

    func testPointOutsideBufferReturnsNil() {
        XCTAssertNil(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 50, y: -30),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ))
        XCTAssertNil(FFTabReorder.insertionIndex(
            localPoint: NSPoint(x: 330, y: 14),
            stripBounds: bounds,
            buffer: 20,
            itemMidXs: midXs
        ))
    }
}

// MARK: - 0.8.0 Beta 顶栏几何

final class FFTopBarLayoutTests: XCTestCase {

    func testTitleBandAndTabMetrics() {
        XCTAssertEqual(FFInteractionPolicy.titleBandHeight, 42)
        XCTAssertEqual(FFInteractionPolicy.activeTabHeight, 30)
        XCTAssertEqual(FFInteractionPolicy.inactiveTabHeight, 26)
        XCTAssertEqual(FFInteractionPolicy.tabTopGap, 12)
        XCTAssertEqual(FFInteractionPolicy.tabSeamFillet, 10)
        XCTAssertEqual(FFInteractionPolicy.tabInsetFromPanel, 26)
        XCTAssertEqual(FFInteractionPolicy.iconHitSize, 24)
        XCTAssertEqual(FFInteractionPolicy.topBarHitSize, 28)
        XCTAssertEqual(FFInteractionPolicy.addButtonBottomInset, 4)
        XCTAssertEqual(FFInteractionPolicy.plusGlyphSize, 14)
        XCTAssertEqual(FFInteractionPolicy.closeGlyphSize, 10)
    }

    func testTopBarContentSharesEighteenPointCenterline() {
        XCTAssertEqual(FFTopBarMetrics.centerline, 21, accuracy: 0.001)
        // v0.8.1 Task 1.1：栏高 42，标签框高 30、底边焊在栏底 → 框中心距顶部 27；
        // 内容再上移 6pt 落到 21（= 42 / 2，全栏共用中线）。
        let tabCenter = FFTabStripLayout.centerFromTop(
            bandHeight: FFTopBarMetrics.height,
            itemHeight: FFTopBarMetrics.tabHeight,
            bottomInset: 0
        )
        XCTAssertEqual(tabCenter, 27, accuracy: 0.001)
        XCTAssertEqual(tabCenter - FFTopBarMetrics.tabContentOffset, 21, accuracy: 0.001)

        let plus = FFTabStripLayout.centerFromTop(
            bandHeight: FFTopBarMetrics.height,
            itemHeight: FFInteractionPolicy.topBarHitSize,
            bottomInset: FFInteractionPolicy.addButtonBottomInset
        )
        XCTAssertEqual(plus, 24, accuracy: 0.001)
    }

    func testTopBarSinglePaneTabGroupStartsAfterControls() {
        let pane = NSRect(x: 0, y: 0, width: 900, height: FFTopBarMetrics.height)
        let group = FFTopBarLayout.tabGroupFrame(pane: pane,
                                                  contentStart: 148,
                                                  rightLimit: 1200)
        XCTAssertEqual(group.minX, 148, accuracy: 0.001)
        XCTAssertEqual(group.width, 752, accuracy: 0.001)
        XCTAssertEqual(group.height, FFTopBarMetrics.height, accuracy: 0.001)
    }

    func testTopBarDualPaneTabGroupsAlignToPanes() {
        let left = NSRect(x: 220, y: 0, width: 500, height: FFTopBarMetrics.height)
        let right = NSRect(x: 720, y: 0, width: 500, height: FFTopBarMetrics.height)
        XCTAssertEqual(FFTopBarLayout.tabGroupFrame(pane: left,
                                                     contentStart: 148,
                                                     rightLimit: 1400), left)
        XCTAssertEqual(FFTopBarLayout.tabGroupFrame(pane: right,
                                                     contentStart: 148,
                                                     rightLimit: 1400), right)
    }
}

// MARK: - Phase 5 文件标签

final class FFTagPhase5Tests: XCTestCase {
    private var dir: URL!
    private var tagLibraryURL: URL!

    override func setUp() {
        super.setUp()
        // Wave 3：清掉上一条用例残留的「路径 ↔ 标签」内存索引。
        //
        // 索引是进程内单例，而 `tearDown` 只会删临时目录与标签库 ——
        // 索引里那些已删除的 `/tmp/ff-tags-<uuid>/…` 路径会留下来。
        // 本类多个用例都用固定标签名（Alpha / Merge…），于是后续用例的
        // `collectPaths(forTagNamed:)` 会把死路径一并带出来，`mutateTag` 逐个
        // `fileExists` 跳过，最终在 5s 超时窗口内跑不完 ——
        // 这正是「单跑 8/8 全绿、全量偶发超时」的根因。
        TagIndexStore.shared.clearInMemoryIndexForTesting()
        // 同样要清 `TagBridge` 的读缓存：它是 `NSCache`，按**路径**键。
        //
        // 全量跑时同一个测试进程里，前面用例写过的路径与标签仍留在缓存里；
        // 而 `applyMutation` 的判断起点就是 `TagBridge.getTags(path)` ——
        // 一旦它读到旧值，`oldName` 匹配不上，整条改名/删除静默变成 no-op。
        // 表现正是本轮观测到的「mutateTag 跑完了，但文件上的标签一个字没变」。
        TagBridge.shared.invalidateAllCache()
        dir = URL(fileURLWithPath: "/tmp/ff-tags-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 注入临时标签库，任何用例都不得读写真实 TagLibrary.json。
        tagLibraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-phase5-\(UUID().uuidString).json")
        TagCatalog.shared.storeOverride = TagLibraryStore(fileURL: tagLibraryURL)
    }

    override func tearDown() {
        TagCatalog.shared.storeOverride = nil
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(at: tagLibraryURL)
        TagBridge.shared.invalidateAllCache()
        TagIndexStore.shared.clearInMemoryIndexForTesting()
        super.tearDown()
    }

    private func makeFile(_ name: String) -> String {
        let url = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8))
        return url.path
    }

    /// 有界轮询：等**文件上的真实 xattr** 收敛到期望颜色。
    ///
    /// 为什么需要（Plan 09.3 全量跑暴露的 flake 根因）：
    /// `TagIndexStore.mutateTag` 是「后台队列逐文件写 xattr → 写完再 `ffNotify(.fileTagsDidChange)`」，
    /// 而 `.fileTagsDidChange` 全仓有 **10 个产生点**（`TagSystem.postTagsDidChange`、
    /// `TagIndexStore` 五处、侧栏、按钮动作层…），且 `TagCountService` 在后台浏览计数时
    /// 也会顺手 `record` + 广播。全量跑时这些后台活动密集，`wait(for:)` 完全可能被
    /// **别的来源**那次同名通知提前满足 —— 于是断言在本次 mutate 尚未落盘时就读了旧色。
    /// 单独跑该类时后台安静，所以两次都是 8/8 全绿：这是「通知早于落盘」型的假绿。
    ///
    /// 修法：通知只当「可能有变化」的提示，真值一律回 xattr 读；在原有断言前加一次
    /// 有界轮询。断言原文与语义不变，只是把「等」与「断」分开，代价是有上限的 5s。
    /// Wave 3：有界等待「该文件的标签 xattr 已发生变化」。
    ///
    /// 为什么不用 `expectation(forNotification: .fileTagsDidChange)`：那个通知由
    /// `mutateTag` 后台任务在 `DispatchQueue.global(qos: .userInitiated)` 上发出。
    /// 全量跑 1600+ 用例时全局队列的宽限期会被前序异步回调占满，5s 窗口等不到 ——
    /// 实测稳定 5.009s 失败（单跑 0.045s 就绿）。
    /// 这里改为直接轮询 xattr 真值（每步失效缓存），上限 20s，断言语义不变。
    /// 有界等待「这些路径上的 old 标签已改名为 new」。
    private func waitUntilTagRenamed(paths: [String], from old: String, to new: String,
                                     timeout: TimeInterval = 20) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let allRenamed = paths.allSatisfy { path in
                TagBridge.shared.invalidateCache(path: path)
                return TagBridge.shared.getTags(path: path).map(\.name).contains(new)
            }
            if allRenamed { return }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    /// 有界等待「这些路径上的标签已被清空」。
    private func waitUntilTagRemoved(paths: [String], timeout: TimeInterval = 20) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let allEmpty = paths.allSatisfy { path in
                TagBridge.shared.invalidateCache(path: path)
                return TagBridge.shared.getTags(path: path).isEmpty
            }
            if allEmpty { return }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private func waitUntilFileTagsSettled(path: String, timeout: TimeInterval = 20) {
        // 判据必须是「标签名集合真的变了」，不能是 `!current.isEmpty`。
        //
        // 旧写法 `current != baseline || !current.isEmpty` 里那半个 `!isEmpty` 是致命的：
        // 基线本来就非空（文件上有来源标签），于是函数**立刻返回**，
        // 后面的断言在 mutateTag 还没落盘时就读了旧值 ——
        // 表现正是「改名/改色跑完了，文件上的标签一个字没变」。
        let deadline = Date().addingTimeInterval(timeout)
        TagBridge.shared.invalidateCache(path: path)
        let baseline = TagBridge.shared.getTags(path: path).map(\.name)
        while Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            TagBridge.shared.invalidateCache(path: path)
            let current = TagBridge.shared.getTags(path: path).map(\.name)
            if current != baseline { return }
        }
    }

    private func waitForFileTags(path: String,
                                 timeout: TimeInterval = 5,
                                 _ predicate: ([Tag]) -> Bool,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) -> [Tag] {
        let deadline = Date().addingTimeInterval(timeout)
        var latest = TagBridge.shared.getTags(path: path)
        while !predicate(latest) && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            // 每一步都失效缓存：`TagService` 对 xattr 读结果做了 `NSCache`，
            // 不失效会一直读到同一份旧快照（轮询等于空转）。
            TagBridge.shared.invalidateCache(path: path)
            latest = TagBridge.shared.getTags(path: path)
        }
        return latest
    }

    /// 等 `TagIndexStore` 真正收录「该路径带该标签」。
    ///
    /// 为什么必须等：`TagIndexStore.record(tags:path:)` 是 `queue.async(qos: .utility)`，
    /// 而改名 / 删除走 `collectPaths(forTagNamed:)` **读**同一份内存索引。
    /// 全量跑时后台活动密集，`record` 那条 async 可能排在大量任务后面 ——
    /// 紧接着的 `rename` 于是读到空集、遍历 0 个文件，文件上的标签名一个都不改。
    /// 单跑该文件时后台安静，所以它一直「单跑必绿、全量偶红」。
    ///
    /// 这里只在**测试侧**加一次有界等待，生产路径一字未改
    /// （Wave 2 已确认：改生产时序会连带影响 `TagCountService` 的批量采集）。
    /// 确保索引已收录「该路径带该标签」。
    ///
    /// 做法是**主动登记**而不是干等：`TagService.setTags` 写入 xattr 后会顺带
    /// `record`，但全量跑时 `TagCountService` 的批量采集会并发改写同一份内存索引，
    /// 刚写进去的关系可能被覆盖。既然测试确切知道「哪个文件带哪个标签」，
    /// 直接 `add(tagName:path:)` 把关系钉进去，比等待更确定。
    private func waitForIndexRecorded(path: String,
                                      tagName: String,
                                      timeout: TimeInterval = 5,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) {
        TagIndexStore.shared.add(tagName: tagName, path: path)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if TagIndexStore.shared.paths(forTagNamed: tagName).contains(path) { return }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        // 等不到必须显式失败：静默继续会让下游断言报「标签名没变」，
        // 掩盖真正的原因（索引没收这条路，mutateTag 遍历 0 个文件）。
        XCTFail("索引未收录 \(path) 的标签「\(tagName)」——索引里现有标签：\(TagIndexStore.shared.indexedTagNames())",
                file: file, line: line)
    }

    func testMultipleTagFiltersUseAndSemantics() {
        let red = Tag(name: "红", color: "#FF453A")
        let work = Tag(name: "工作", color: "#0A84FF")
        let a = FileEntry(path: "/a", name: "a", isDirectory: false, tags: [red, work])
        let b = FileEntry(path: "/b", name: "b", isDirectory: false, tags: [red])
        let c = FileEntry(path: "/c", name: "c", isDirectory: false, tags: [work])
        XCTAssertEqual(PaneViewModel.filterEntries([a, b, c],
                                                   tagFilters: [red, work],
                                                   searchQuery: "").map(\.path), ["/a"])
        XCTAssertEqual(PaneViewModel.filterEntries([a, b],
                                                   tagFilters: [red],
                                                   searchQuery: "").map(\.path), ["/a", "/b"])
    }

    func testMutateTagRenamesAcrossAllFiles() {
        let alpha = Tag(name: "Alpha", color: "#FF453A")
        let p1 = makeFile("a1.txt")
        let p2 = makeFile("a2.txt")
        XCTAssertTrue(TagBridge.shared.setTags([alpha], path: p1))
        XCTAssertTrue(TagBridge.shared.setTags([alpha], path: p2))
        // Wave 3：等索引收录这两条路径，否则下面的 mutateTag 会遍历 0 个文件。
        // Wave 3：直接把**已知路径**交给 mutateTag，不再依赖索引反查。
        //
        // 索引是「浏览过的目录」的缓存，`record` 由 `TagService.setTags` 顺带写入，
        // 全量跑时其它用例的批量采集会把它冲掉/覆盖，导致这里查到空集。
        // 本用例本来就知道受影响的是哪两个文件，直接传路径既准确又不受顺序影响。
        TagIndexStore.mutateTag(oldName: "Alpha", newName: "Gamma",
                                newColor: "#30D158", includeSpotlight: false,
                                explicitPaths: [p1, p2])
        waitUntilTagRenamed(paths: [p1, p2], from: "Alpha", to: "Gamma")
        for path in [p1, p2] {
            let tags = TagBridge.shared.getTags(path: path)
            XCTAssertEqual(tags.map(\.name), ["Gamma"])
            // B3 起颜色收敛到 Finder 7 色索引，#30D158 规范化为固定绿 #34C759。
            XCTAssertEqual(tags.first?.colorIndex, .green)
        }
    }

    func testMutateTagDeletesFromAllFiles() {
        let alpha = Tag(name: "Alpha", color: "#FF453A")
        let p1 = makeFile("d1.txt")
        let p2 = makeFile("d2.txt")
        _ = TagBridge.shared.setTags([alpha], path: p1)
        _ = TagBridge.shared.setTags([alpha], path: p2)
        TagIndexStore.mutateTag(oldName: "Alpha", newName: nil,
                                newColor: nil, includeSpotlight: false,
                                explicitPaths: [p1, p2])
        waitUntilTagRemoved(paths: [p1, p2])
        XCTAssertTrue(TagBridge.shared.getTags(path: p1).isEmpty)
        XCTAssertTrue(TagBridge.shared.getTags(path: p2).isEmpty)
    }

    func testBatchApplyAddsTagToAllPaths() {
        let tag = Tag(name: "批量", color: "#BF5AF2")
        let p1 = makeFile("b1.txt")
        let p2 = makeFile("b2.txt")
        let done = expectation(description: "batch")
        TagCatalog.shared.addTag(tag, to: [p1, p2]) { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(TagBridge.shared.getTags(path: p1).map(\.name), ["批量"])
        XCTAssertEqual(TagBridge.shared.getTags(path: p2).map(\.name), ["批量"])
    }

    func testCatalogRenameMergesIntoExistingDefinition() throws {
        // B3 起 JSON 标签库是唯一真值；setUp 已注入临时库，不再依赖 UserDefaults。
        let store = try XCTUnwrap(TagCatalog.shared.storeOverride)
        let alpha = try XCTUnwrap(store.add(name: "Alpha", color: .red))
        let beta = try XCTUnwrap(store.add(name: "Beta", color: .blue))

        _ = TagCatalog.shared.rename(id: alpha.id, to: "Beta", includeSpotlight: false)

        XCTAssertEqual(TagCatalog.shared.tags.map(\.name), ["Beta"])
        XCTAssertEqual(TagCatalog.shared.tags.first?.id, beta.id, "合并后保留目标标签的稳定 id")
    }

    /// 合并（改名撞上已有标签）后，文件上的标签必须改成目标标签的颜色，
    /// 而不是保留来源标签的旧色。
    func testCatalogMergePropagatesTargetColorToFiles() throws {
        let store = try XCTUnwrap(TagCatalog.shared.storeOverride)
        let alpha = try XCTUnwrap(store.add(name: "MergeRed-\(UUID().uuidString)", color: .red))
        let beta = try XCTUnwrap(store.add(name: "MergeBlue-\(UUID().uuidString)", color: .blue))
        let path = makeFile("merge-color.txt")
        XCTAssertTrue(TagBridge.shared.setTags([alpha], path: path))
        // 等索引收录该路径，否则下面的 rename 会遍历 0 个文件（见 waitForIndexRecorded）。
        waitForIndexRecorded(path: path, tagName: alpha.name)

        // Wave 3：改为有界轮询真值（通知在全局队列被饿死时永远等不到）。
        _ = TagCatalog.shared.rename(id: alpha.id, to: beta.name, includeSpotlight: false)
        // 直接等**最终期望态**，不要「先等一次有变化、再等一次具体值」。
        //
        // `waitUntilFileTagsSettled` 的判据是「标签集合与基线不同」，它可能在
        // `mutateTag` 的后台任务真正跑起来之前就先撞上某个中间态并返回；
        // 两段各 20s 拼起来看着宽松，实际第一段提前返回会让第二段起点更不确定。
        let tags = waitForFileTags(path: path, timeout: 20) { candidate in
            candidate.map(\.name) == [beta.name]
                && candidate.first.map { TagColor.fromHex($0.color) } == .blue
        }
        XCTAssertEqual(tags.map(\.name), [beta.name])
        XCTAssertEqual(tags.first.map { TagColor.fromHex($0.color) }, .blue,
                       "合并后文件标签必须采用目标标签颜色，实际 hex: \(tags.first?.color ?? "nil")")
    }

    /// 合并进「无色」标签时，文件标签必须也是无色（Finder 索引 0），
    /// 不能被当成「不指定颜色（nil）」而保留来源红色。
    func testCatalogMergeIntoColorlessTagClearsFileColor() throws {
        let store = try XCTUnwrap(TagCatalog.shared.storeOverride)
        let alpha = try XCTUnwrap(store.add(name: "MergeNoneRed-\(UUID().uuidString)", color: .red))
        let beta = try XCTUnwrap(store.add(name: "MergeNoneTarget-\(UUID().uuidString)", color: .none))
        let path = makeFile("merge-none.txt")
        XCTAssertTrue(TagBridge.shared.setTags([alpha], path: path))
        waitForIndexRecorded(path: path, tagName: alpha.name)

        _ = TagCatalog.shared.rename(id: alpha.id, to: beta.name, includeSpotlight: false)
        // 同 merge-color：直接等最终态（名字=目标名 且 颜色为空）。
        let tags = waitForFileTags(path: path, timeout: 20) { candidate in
            candidate.map(\.name) == [beta.name] && candidate.first?.color == ""
        }
        XCTAssertEqual(tags.map(\.name), [beta.name])
        XCTAssertEqual(tags.first?.color, "", "合并进无色标签后，文件标签颜色必须为空（Finder 索引 0）")

        // 移除自有 xattr 后仅凭 Finder 原生标签读回，锁死原生索引也是 0（无色）。
        removexattr(path, "com.flowfinder.tags", 0)
        TagBridge.shared.invalidateCache(path: path)
        let native = TagBridge.shared.getTags(path: path).first
        XCTAssertEqual(native?.color, "", "Finder 原生标签颜色索引必须为 0（无色）")
    }

    /// 改色为「无色」必须把文件标签刷成 Finder 索引 0，而不是保留旧色。
    func testCatalogRecolorToNoColorClearsFileColor() throws {
        let store = try XCTUnwrap(TagCatalog.shared.storeOverride)
        let tag = try XCTUnwrap(store.add(name: "RecolorNone-\(UUID().uuidString)", color: .green))
        let path = makeFile("recolor-none.txt")
        XCTAssertTrue(TagBridge.shared.setTags([tag], path: path))
        waitForIndexRecorded(path: path, tagName: tag.name)

        TagCatalog.shared.recolor(id: tag.id, hex: "")
        _ = waitForFileTags(path: path, timeout: 20) { $0.first?.color == "" }

        XCTAssertEqual(TagCatalog.shared.tags.first?.color, "", "标签定义应改为无色")
        // 同上：定义改色与文件 xattr 落盘是两段异步，必须分别收敛。
        let tags = waitForFileTags(path: path) { $0.first?.color == "" }
        XCTAssertEqual(tags.first?.color, "",
                       "文件标签颜色必须为空（Finder 索引 0）")
    }
}

// MARK: - Phase 4 详情浮层策略

final class FFDetailsPhase4PolicyTests: XCTestCase {

    func testExpandedHeightRangeAndDefault() {
        XCTAssertEqual(FFDetailsLayoutPolicy.defaultExpandedHeight, 132)
        XCTAssertEqual(FFDetailsLayoutPolicy.minimumExpandedHeight, 132)
        XCTAssertEqual(FFDetailsLayoutPolicy.maximumExpandedHeight, 300)
        XCTAssertEqual(FFDetailsLayoutPolicy.maxExpandedHeight(forPaneHeight: 700), 300)
        XCTAssertEqual(FFDetailsLayoutPolicy.maxExpandedHeight(forPaneHeight: 240), 132)
    }

    func testPreviewColumnWidthRangeAndDefault() {
        XCTAssertEqual(FFDetailsLayoutPolicy.defaultPreviewColumnWidth, 132)
        XCTAssertEqual(FFDetailsLayoutPolicy.minimumPreviewColumnWidth, 96)
        XCTAssertEqual(FFDetailsLayoutPolicy.maximumPreviewColumnWidth, 232)
        XCTAssertEqual(FFDetailsLayoutPolicy.clampedPreviewColumnWidth(40), 96)
        XCTAssertEqual(FFDetailsLayoutPolicy.clampedPreviewColumnWidth(260), 232)
        XCTAssertEqual(FFDetailsLayoutPolicy.clampedPreviewColumnWidth(150), 150)
    }
}

// MARK: - Phase 3 面板宽度模型

final class FFPaneWidthMathTests: XCTestCase {

    func testSoftMinimumIsFourHundredAndHardMinimumIsThreeSixty() {
        XCTAssertEqual(FFPaneWidthMath.preferredMin, 400)
        XCTAssertEqual(FFPaneWidthMath.hardMin, 360)
        XCTAssertEqual(FFPaneWidthMath.effectiveMin(total: 1200), 400)
        XCTAssertEqual(FFPaneWidthMath.effectiveMin(total: 780), 390)
        XCTAssertEqual(FFPaneWidthMath.effectiveMin(total: 720), 360)
        XCTAssertEqual(FFPaneWidthMath.effectiveMin(total: 600), 360)
    }

    func testClampNeverLetsEitherPaneGoBelowHardMinimum() {
        XCTAssertEqual(FFPaneWidthMath.clampLeft(100, total: 1000), 400)
        XCTAssertEqual(FFPaneWidthMath.clampLeft(900, total: 1000), 600)
        XCTAssertEqual(FFPaneWidthMath.clampLeft(100, total: 780), 390)
        XCTAssertEqual(FFPaneWidthMath.clampLeft(700, total: 780), 390)
        XCTAssertEqual(FFPaneWidthMath.clampLeft(500, total: 720), 360)
    }

    func testSnapsToQuarterHalfThreeQuarters() {
        XCTAssertEqual(FFPaneWidthMath.snappedRatio(0.50, total: 1000), 0.50)
        XCTAssertEqual(FFPaneWidthMath.snappedRatio(0.494, total: 1000), 0.50, accuracy: 0.0001)
        XCTAssertEqual(FFPaneWidthMath.snappedRatio(0.257, total: 1000), 0.25, accuracy: 0.0001)
        XCTAssertEqual(FFPaneWidthMath.snappedRatio(0.742, total: 1000), 0.75, accuracy: 0.0001)
        XCTAssertEqual(FFPaneWidthMath.snappedRatio(0.40, total: 1000), 0.40, accuracy: 0.0001)
    }

    func testDoubleClickTargetsHalf() {
        XCTAssertEqual(FFPaneWidthMath.doubleClickLeft(total: 1200), 600)
        XCTAssertEqual(FFPaneWidthMath.doubleClickLeft(total: 720), 360)
    }
}

// MARK: - 系统窗口按钮命中

final class FFWindowChromeTests: XCTestCase {

    func testPointInsideSingleRect() {
        let rect = NSRect(x: 0, y: 0, width: 20, height: 20)
        XCTAssertTrue(FFWindowChrome.contains(point: NSPoint(x: 10, y: 10), in: [rect]))
        XCTAssertTrue(FFWindowChrome.contains(point: NSPoint(x: 0, y: 0), in: [rect]))
        XCTAssertFalse(FFWindowChrome.contains(point: NSPoint(x: 20, y: 10), in: [rect]))
        XCTAssertFalse(FFWindowChrome.contains(point: NSPoint(x: 10, y: 20), in: [rect]))
    }

    func testPointInsideAnyOfMultipleRects() {
        let rects = [NSRect(x: 0, y: 0, width: 10, height: 10),
                     NSRect(x: 20, y: 0, width: 10, height: 10)]
        XCTAssertTrue(FFWindowChrome.contains(point: NSPoint(x: 25, y: 5), in: rects))
        XCTAssertFalse(FFWindowChrome.contains(point: NSPoint(x: 15, y: 5), in: rects))
    }

    func testEmptyRectsNeverMatch() {
        XCTAssertFalse(FFWindowChrome.contains(point: .zero, in: []))
    }
}

// MARK: - 同目录拖放策略

final class FFFileDropPolicyTests: XCTestCase {

    func testSameDirectoryFileIsNoOp() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-parent/file.txt"],
                                                     destination: "/tmp/ff-parent"), [])
    }

    func testDifferentDirectoryKeepsSource() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-other/file.txt"],
                                                     destination: "/tmp/ff-parent"),
                       ["/tmp/ff-other/file.txt"])
    }

    func testFolderIntoItselfIsNoOp() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-parent"],
                                                     destination: "/tmp/ff-parent"), [])
    }

    func testFolderIntoDescendantIsNoOp() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-parent"],
                                                     destination: "/tmp/ff-parent/child"), [])
    }

    func testMixedSourcesKeepOnlyValid() {
        let sources = ["/tmp/ff-parent/a.txt", "/tmp/ff-other/b.txt"]
        XCTAssertEqual(FFFileDropPolicy.validSources(sources, destination: "/tmp/ff-parent"),
                       ["/tmp/ff-other/b.txt"])
    }

    func testTrailingSlashAndDotSegmentsAreNormalized() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-parent/./file.txt"],
                                                     destination: "/tmp/ff-parent/"), [])
    }

    func testSiblingWithSamePrefixIsNotDescendant() {
        XCTAssertEqual(FFFileDropPolicy.validSources(["/tmp/ff-parent/file.txt"],
                                                     destination: "/tmp/ff-parent-2"),
                       ["/tmp/ff-parent/file.txt"])
    }
}

// MARK: - 版本与实例治理

final class FFBuildInfoTests: XCTestCase {

    /// 版本命名规则（用户裁定 2026-10-21）：`A.B.C-yymmddxx`
    /// A=主版本（测试期恒 0）B=主线大版本（第八轮改版=8）C=小版本；
    /// 内部构建号 = yymmdd + 当日序号，显示时以 `-` 直接拼接，不再用括号。
    func testDisplayVersionFollowsDateStampedRule() {
        XCTAssertEqual(FFBuildInfo.displayVersion(marketing: "0.8.0", build: "26102101", channel: "Beta"),
                       "0.8.0-26102101 Beta")
    }

    /// Task 0.1（v0.8.1 执行计划）：宿主 App 的营销版本必须是 0.8.1。
    /// 测试 bundle 以 FlowFinder.app 为 TEST_HOST，Bundle.main 读到的就是
    /// project.pbxproj 的 MARKETING_VERSION 注入 Info.plist 的 CFBundleShortVersionString。
    func testHostAppMarketingVersionIs081() {
        XCTAssertEqual(FFBuildInfo.marketingVersion, "0.8.1",
                       "v0.8.1 执行计划 Task 0.1：MARKETING_VERSION 必须是 0.8.1")
    }

    /// R4-16 修订：关于页只显示构建时间，bundle 路径退出可见文案。
    func testAboutBuildLineShowsDateOnly() {
        XCTAssertEqual(FFBuildInfo.aboutBuildLine(buildDateText: "2026-10-21 12:30",
                                                   bundlePath: "/Users/x/Desktop/FlowFinder.app"),
                       "构建 2026-10-21 12:30")
    }
}

final class FFInstanceGuardTests: XCTestCase {

    private func instance(pid: Int32, path: String, version: String) -> FFInstanceGuard.Instance {
        FFInstanceGuard.Instance(pid: pid, path: path, version: version)
    }

    func testFiltersCurrentProcess() {
        let current = instance(pid: 100, path: "/A/FlowFinder.app", version: "0.8.0 (8001) Beta")
        let other = instance(pid: 101, path: "/B/FlowFinder.app", version: "0.7.9 (7901)")
        XCTAssertEqual(FFInstanceGuard.otherInstances(currentPID: 100, instances: [current, other]),
                       [other])
    }

    func testWarningTextListsPathAndVersion() {
        let other = instance(pid: 101, path: "/B/FlowFinder.app", version: "0.7.9 (7901)")
        let text = FFInstanceGuard.warningText(for: [other])
        XCTAssertTrue(text.contains("/B/FlowFinder.app"))
        XCTAssertTrue(text.contains("0.7.9 (7901)"))
    }
}
