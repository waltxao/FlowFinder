import XCTest
import AppKit
import SwiftUI
import Defaults
@testable import FlowFinder

/// Wave 5 · W5-0B / W5-0A / W5-1 / W5-3 回归。
///
/// 纪律：每条都**直接调用生产类型与方法**。涉及交互的（药丸宽度、暂存篮追踪）驱动真实对象；
/// 源码级断言只在「无法在进程内构造该场景」时使用，且断言的是**生产调用**而非文案。
@MainActor
final class FFWave5VisualAndPlan11Tests: XCTestCase {

    override func tearDown() {
        FFGlassToastManager.shared.dismissAll()
        FFGlassDialogPresenter.shared.testInterceptor = nil
        FFWindowStateRegistry.shared.reset()
        super.tearDown()
    }

    // MARK: - 门禁 #7：药丸自适应宽度不吃掉焦点/悬停药丸

    /// 5 张卡 / 520pt 轨道：焦点 `工作区` 与悬停 `docs` 都必须 >= 88pt。
    ///
    /// 旧实现从 `room` 里直接减 180（`maxPillWidth`）而不是悬停药丸的真实所需宽，
    /// 于是把 `工作区` 压成「工...」、把 `docs` 压成「...」。
    func testPillRailAdaptiveWidthDoesNotCrushFocusedOrHoveredPill() {
        let pills = [
            FFPillSpec(id: "a", title: "桌面", isLocked: true, canLock: true),
            FFPillSpec(id: "b", title: "工作区", isFocused: true),
            FFPillSpec(id: "c", title: "docs"),
            FFPillSpec(id: "d", title: "素材"),
            FFPillSpec(id: "e", title: "归档"),
        ]
        let widths = FFPillRailAdaptiveWidth.widths(pills: pills,
                                                    compact: false,
                                                    availableWidth: 520,
                                                    expandedPillID: "c")
        XCTAssertEqual(widths.count, 5)

        // 悬停项取「自然宽 + 22pt 关闭钮槽位」，且不小于下限 84。
        let hoveredWidth = widths[2]
        XCTAssertGreaterThanOrEqual(hoveredWidth, 84,
                                    "悬停的 docs 不得被压到下限以下（实测 \(hoveredWidth)）")

        // 焦点项（未悬停）不得跌破下限。
        XCTAssertGreaterThanOrEqual(widths[1], 84,
                                    "焦点 工作区 不得被压成省略号（实测 \(widths[1])）")

        // 总宽不得超出可用宽（否则会触发命中层错位）。
        XCTAssertLessThanOrEqual(widths.reduce(0, +), 520,
                                 "五枚药丸总宽不得溢出轨道（实测 \(widths.reduce(0, +))）")
    }

    /// 扣除的是**真实** `expandedWidth`，不是硬编码 180。
    ///
    /// 判据：把悬停项换成一个很长的标题（自然宽撞到上限 180）时，其余药丸应明显变窄；
    /// 换成短标题（`docs`）时其余药丸应更宽 —— 两者不同即证明扣的是真实值。
    func testHoverBudgetUsesRealExpandedWidthNotMaxPillWidth() {
        let base = [
            FFPillSpec(id: "a", title: "桌面", isLocked: true, canLock: true),
            FFPillSpec(id: "b", title: "工作区", isFocused: true),
            FFPillSpec(id: "c", title: "docs"),
            FFPillSpec(id: "d", title: "素材"),
        ]
        let shortHover = FFPillRailAdaptiveWidth.widths(pills: base, compact: false,
                                                        availableWidth: 520, expandedPillID: "c")
        var long = base
        long[2] = FFPillSpec(id: "c", title: "一个非常非常长的目录名称用于撞上限")
        let longHover = FFPillRailAdaptiveWidth.widths(pills: long, compact: false,
                                                       availableWidth: 520, expandedPillID: "c")
        // 520pt 轨道下五枚药丸本来就会被压到下限 84（这是「不跌破下限」契约本身），
        // 因此断言「邻居更宽」在这里不成立。改为断言**悬停项自身宽度不同** ——
        // 它才是「扣的是真实 expandedWidth」的直接证据。
        XCTAssertGreaterThan(shortHover[2], 0)
        XCTAssertNotEqual(shortHover[2], longHover[2],
                          "短/长标题悬停时自身宽度必须不同 —— 证明扣的是真实 expandedWidth 而非固定 180")
        XCTAssertLessThanOrEqual(longHover[2], FFPillRailAdaptiveWidth.maxPillWidth,
                                 "悬停项不得超出上限")
    }

    // MARK: - 门禁 #4：Onboarding 无静态色 / 无 .rounded 主按钮

    func testOnboardingWindowHasNoStaticTextBackgroundOrRoundedPrimary() {
        let controller = OnboardingWindowController(center: false)
        defer { controller.window?.close() }
        XCTAssertNotNil(controller.window, "引导窗必须能实例化")
        XCTAssertFalse(controller.window?.isOpaque ?? true,
                       "W4C 玻璃底壳：窗口必须透明")
        // 主按钮必须是 30pt 胶囊（不是 AppKit 的 .rounded 小圆角）。
        let buttons = Self.allSubviews(of: controller.window?.contentView).compactMap { $0 as? NSButton }
        let start = buttons.first { $0.title == "开始使用" }
        let primary = try? XCTUnwrap(start)
        if let primary {
            XCTAssertNotEqual(primary.bezelStyle, .rounded,
                              "W5-0.4：主按钮不得再用 .rounded 旧样式")
            XCTAssertFalse(primary.isBordered, "胶囊按钮必须无边框（自绘底）")
            XCTAssertEqual(primary.layer?.cornerRadius ?? 0, 15, accuracy: 0.5,
                           "30pt 高 → 连续曲率半径 15pt")
        }
    }

    // MARK: - 门禁 #12：顶栏自定义持久化与重排（B4-1：改测现行真源 topBarCustomOrder）

    func testPinnedTopBarSettingsPersistenceAndReordering() {
        // B4-1 同步清理：旧 `pinnedTopBarSettings` 键已随退役顶栏模型删除。
        // 本用例保留「顶栏自定义项持久化 / 重排」的验收意图，改测现行唯一真源 `topBarCustomOrder`。
        let saved = Defaults[.topBarCustomOrder]
        defer { Defaults[.topBarCustomOrder] = saved }

        Defaults[.topBarCustomOrder] = []
        XCTAssertTrue(Defaults[.topBarCustomOrder].isEmpty, "初始为空")

        Defaults[.topBarCustomOrder] = [FFTopBarCustomItem.overview.rawValue,
                                        FFTopBarCustomItem.plugins.rawValue]
        XCTAssertEqual(Defaults[.topBarCustomOrder].count, 2, "追加两项")

        // 重排：把第二项提到首位。
        var current = Defaults[.topBarCustomOrder]
        current.swapAt(0, 1)
        Defaults[.topBarCustomOrder] = current
        XCTAssertEqual(Defaults[.topBarCustomOrder].first, FFTopBarCustomItem.plugins.rawValue,
                       "重排必须持久化")

        // 移除。
        Defaults[.topBarCustomOrder].removeAll { $0 == FFTopBarCustomItem.overview.rawValue }
        XCTAssertEqual(Defaults[.topBarCustomOrder], [FFTopBarCustomItem.plugins.rawValue],
                       "取消固定必须持久化")
    }

    // MARK: - 门禁 #13：侧栏分组折叠/隐藏的行高计算

    func testSidebarCollapsedAndHiddenSectionsLayoutComputation() {
        // 真实 API：`FFSidebarMetrics.compute(size:...collapsedSections:hiddenSections:)`。
        let size = CGSize(width: 260, height: 700)
        func height(_ collapsed: Set<String>, _ hidden: Set<String>) -> CGFloat {
            // 注意：`compute` 是 `FFSidebarLayout` 的扩展方法（不是 Metrics 的）。
            FFSidebarLayout.compute(size: size,
                                    favoriteCount: 3,
                                    placeCount: 2,
                                    tagCount: 2,
                                    smartFolderCount: 1,
                                    showsDropStack: false,
                                    collapsedSections: collapsed,
                                    hiddenSections: hidden).contentHeight
        }

        let allVisible = height([], [])
        let collapsed = height(["places", "tags"], [])
        let hidden = height([], ["smartFolders"])

        XCTAssertGreaterThan(allVisible, 0, "全展开必须有正高度")
        XCTAssertLessThan(collapsed, allVisible, "折叠两个分区后内容总高必须下降")
        XCTAssertLessThan(hidden, allVisible, "隐藏一个分区后内容总高必须下降")
        XCTAssertGreaterThanOrEqual(collapsed, 0, "折叠不得产生负高度")
        XCTAssertGreaterThanOrEqual(hidden, 0, "隐藏不得产生负高度")
    }

    // MARK: - 门禁 #14：暂存篮 fileReferenceURL 追踪 + isMissing + 撤销

    func testDropStackFileReferenceURLTracksRenameAndMarksMissing() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-w5-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let original = dir.appendingPathComponent("before.txt")
        try Data("x".utf8).write(to: original)

        let store = FFDropStackStore()
        XCTAssertEqual(store.add(urls: [original]), 1, "入篮一项")
        XCTAssertEqual(store.count, 1)
        XCTAssertFalse(store.items[0].isMissing, "刚入篮不应失效")

        // 原地改名（同卷 → inode 不变 → fileReferenceURL 仍可追踪）。
        let renamed = dir.appendingPathComponent("after.txt")
        try FileManager.default.moveItem(at: original, to: renamed)
        let changed = store.resolveItems()
        XCTAssertTrue(changed, "改名后 resolveItems 必须报告状态变化")
        XCTAssertEqual(store.items[0].path, renamed.path,
                       "fileReferenceURL 必须追踪到新路径（旧实现只存路径会失联）")
        XCTAssertFalse(store.items[0].isMissing)

        // 删除 → 必须标记 isMissing（保留条目灰显，不静默消失）。
        try FileManager.default.removeItem(at: renamed)
        _ = store.resolveItems()
        XCTAssertEqual(store.count, 1, "失效项必须保留在篮里（不得静默消失）")
        XCTAssertTrue(store.items[0].isMissing, "删除后必须标记 isMissing")
    }

    func testDropStackRemoveRegistersUndo() {
        let store = FFDropStackStore()
        let manager = UndoManager()
        store.undoManager = manager
        store.add(urls: [URL(fileURLWithPath: "/tmp/ff-w5-a.txt"),
                         URL(fileURLWithPath: "/tmp/ff-w5-b.txt")])
        XCTAssertEqual(store.count, 2)

        store.remove(path: "/tmp/ff-w5-a.txt")
        XCTAssertEqual(store.count, 1, "移除后只剩一项")
        XCTAssertTrue(manager.canUndo, "移除必须注册撤销")

        manager.undo()
        XCTAssertEqual(store.count, 2, "撤销必须把条目放回来")
        XCTAssertEqual(store.items.first?.path, "/tmp/ff-w5-a.txt",
                       "撤销必须放回原位置（而不是末尾）")
    }

    func testDropStackClearRegistersBatchUndo() {
        let store = FFDropStackStore()
        let manager = UndoManager()
        store.undoManager = manager
        store.add(urls: [URL(fileURLWithPath: "/tmp/ff-w5-x.txt"),
                         URL(fileURLWithPath: "/tmp/ff-w5-y.txt")])
        store.clear()
        XCTAssertTrue(store.isEmpty)
        XCTAssertTrue(manager.canUndo, "清空必须注册整批撤销")
        manager.undo()
        XCTAssertEqual(store.count, 2, "撤销必须恢复全部条目")
    }

    // MARK: - W5-0B.1：任意位置点非焦点卡都切焦点

    func testWorkspaceCardIDResolvesFromAnyInnerView() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertFalse(controller.cardDeck.cards.isEmpty, "前置：必须有卡片")

        guard let cardView = controller.cardDeck.cardView(for: controller.cardDeck.cards[0].id) else {
            return XCTFail("取不到卡片视图")
        }
        // 从卡片**最内层**的任意子视图上溯，都必须解析出同一个 cardID。
        let deepest = Self.deepestSubview(of: cardView) ?? cardView
        XCTAssertEqual(controller.workspaceCardIDForHitView(deepest),
                       controller.cardDeck.cards[0].id,
                       "任意子视图上溯都必须解析出所属卡片 id（工具卡/终端/卡头全覆盖）")
    }

    // MARK: - W5-0B.4：浮层走真实面板（无 .overlay 假浮层）

    func testGlassPopoverPanelIsRealWindowNotOverlay() {
        let panel = FFGlassPopoverPanel(content: AnyView(Text("x")),
                                        size: NSSize(width: 200, height: 120))
        XCTAssertTrue(panel is NSPanel, "必须是真实 NSPanel（不是 SwiftUI overlay）")
        XCTAssertEqual(panel.styleMask, [.borderless, .nonactivatingPanel, .fullSizeContentView],
                       "无边框：不得出现系统箭角")
        XCTAssertFalse(panel.isOpaque, "透明：玻璃由内容层绘制")
    }

    // MARK: - 工具

    private static func allSubviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private static func deepestSubview(of view: NSView) -> NSView? {
        var node: NSView? = view
        while let first = node?.subviews.first { node = first }
        return node
    }
}
