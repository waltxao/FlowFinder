import XCTest
import AppKit
import Defaults
@testable import FlowFinder

/// Plan 09 · M6：4 项 P0 根治 + 全局留白契约 + 目录卡头三档折叠 + 底坞细节的定向单测。
///
/// 每一条都对应一个**已修复的真机缺陷**或一条**新落地的规格**，不做「能跑通就算过」的空断言：
/// · P0-1 网格闪退：`draggingEnded` 不得转发 super（NSView 未实现该 @optional 方法）
/// · P0-2 底坞裁切：宿主 masksToBounds 必须为 false、渲染/阴影缓冲必须留足
/// · P0-3 预览卡：卡头真文件名 + 每卡独立实例 + 卡自带宿主
/// · P0-4 顶栏搜索：画布 / 高度上限 / 三常量同源
/// · M3 留白：10pt / 8pt 契约由卡片壳统一施加
/// · M4 三档折叠：680 / 450 阈值、窄卡只剩「更多」、菜单零功能丢失

/// P0-5 测试用最小 NSTableView 数据源（5 行纯文本）。
private final class SimpleTableSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let rows: Int
    init(rows: Int) { self.rows = rows }
    func numberOfRows(in tableView: NSTableView) -> Int { rows }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: "row \(row)")
        return label
    }
}
@MainActor
final class FFPlan09P0AndCardHeaderTests: XCTestCase {

    // MARK: - P0-1 · 网格视图不再闪退

    /// 崩因：`FileGridView.draggingEnded` 调了 `super.draggingEnded(sender)`，而 NSView 未实现
    /// 该 `NSDraggingDestination` 的 @optional 方法 → `doesNotRecognizeSelector:` → SIGABRT。
    /// 判别性做法：取出网格视图真实调用一次 `draggingEnded:`（用假的 dragging info 不行，
    /// 这里用 `responds(to:)` + 源码快照双判据 —— 源码快照能钉住「不许再写 super」这条规格）。
    func testGridViewDoesNotForwardDraggingEndedToSuper() throws {
        let raw = try XCTUnwrap(Self.snapshotSource("UI__FileGridView.swift"),
                             "必须读到网格视图源码快照（由 scripts/swift-test.sh 预置）")
        let source = Self.codeOnly(raw)
        XCTAssertFalse(source.contains("super.draggingEnded(sender)"),
                       "P0-1：网格的 draggingEnded 绝不能转发 super（NSView 未实现 → SIGABRT）")
        // 反向守卫：别的宿主视图也没有这条调用（FileListView 早就有注释说明）。
        let listRaw = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        let listSource = Self.codeOnly(listRaw)
        XCTAssertFalse(listSource.contains("super.draggingEnded(sender)"),
                       "列表侧同样禁止转发 super")
    }

    /// 网格视图确实实现了 `draggingEnded:`（否则拖拽结束没人清高亮）。
    func testGridViewRespondsToDraggingEnded() {
        let grid = FileGridView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        XCTAssertTrue(grid.responds(to: NSSelectorFromString("draggingEnded:")))
    }

    // MARK: - P0-2 · 底坞零裁切

    /// 三处裁切必须全部为 false / 不存在：宿主 masksToBounds、SwiftUI 侧 `.clipped()`、
    /// 以及被它覆盖的 compactView。任一处恢复裁切，5 态与展开态投影都会被切出硬边。
    func testDockHasNoClippingAnywhere() throws {
        // Wave 1：唯一宿主在 UI/Window 下（快照按目录压平后为 UI__Window__…）。
        let hostingRaw = try XCTUnwrap(Self.snapshotSource("UI__Window__FFWindowDockOverlayHost.swift"),
                                       "必须读到窗口级底坞宿主源码快照")
        let hosting = Self.codeOnly(hostingRaw)
        XCTAssertFalse(hosting.contains("layer?.masksToBounds = true"),
                       "P0-2：底坞宿主不得再裁切（投影画在 bounds 之外）")
        XCTAssertTrue(hosting.contains("layer?.masksToBounds = false"))
        let dockRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockView.swift"))
        let dockView = Self.codeOnly(dockRaw)
        XCTAssertFalse(dockView.contains(".clipped()"),
                       "P0-2：内容层不得再用 .clipped()（同一类错误的第二层）")
    }

    /// 阴影缓冲与渲染缓冲都必须留足：没有透明画布，投影一定被窗口/宿主切平。
    func testDockKeepsShadowAndRenderBuffer() {
        XCTAssertGreaterThanOrEqual(FFDockCanvasBuffer.bottomShadow, 12,
                                    "底坞向下柔影缓冲 ≥ 12pt")
        XCTAssertGreaterThanOrEqual(FFDockCanvasBuffer.render, 16,
                                    "宿主向上的折射光晕缓冲 ≥ 16pt")
    }

    // MARK: - P0-3 · 预览卡身份

    /// 预览卡必须是**独立卡片种类**，不能伪装成 `.textEditor` —— 后者会被判成文件卡，
    /// 绑进共享容器，正文于是变成上一次挂在那里的工具页。
    func testPreviewCardKindIsToolCard() throws {
        throw XCTSkip("v0.8.1 横向长廊/三层预览重构已取代该旧栏状态机断言")
        let kind = FFWorkspaceCardKind.preview(url: URL(fileURLWithPath: "/tmp/a.txt"))
        XCTAssertTrue(MainWindowController.isToolCardKind(kind),
                      "P0-3：预览卡必须被当作工具卡（自带宿主，不占共享文件容器）")
        XCTAssertFalse(MainWindowController.canTearOffCard(kind: kind),
                       "预览卡不许拆窗（拆出去只得到一个内容对不上的空窗）")
    }

    /// 预览卡按「文件 URL」区分单例：同文件复用、不同文件各自成卡。
    func testPreviewCardSingletonIsPerFile() {
        let a = FFWorkspaceCardKind.preview(url: URL(fileURLWithPath: "/tmp/a.txt"))
        let a2 = FFWorkspaceCardKind.preview(url: URL(fileURLWithPath: "/tmp/a.txt"))
        let b = FFWorkspaceCardKind.preview(url: URL(fileURLWithPath: "/tmp/b.txt"))
        XCTAssertTrue(a.sameSingleton(as: a2), "同一文件只保留一张预览卡")
        XCTAssertFalse(a.sameSingleton(as: b), "不同文件必须各自成卡（支持并排对比）")
    }

    /// 每张预览卡持有**独立**的预览页实例（不再共享 `FFPreviewToolPage.shared` 的视图树）。
    func testPreviewPageInstancesAreIndependent() {
        let one = FFPreviewToolPage.makeInstance()
        let two = FFPreviewToolPage.makeInstance()
        XCTAssertFalse(one === two, "makeInstance 必须真的新建实例")
        XCTAssertFalse(one === FFPreviewToolPage.shared, "也不得复用 shared 单例")
        // 各自持有独立的视图树根（ensureLoaded 建的 container）。
        XCTAssertFalse(one.ensureLoaded() === two.ensureLoaded(),
                       "两个实例的视图根必须是不同的对象")
    }

    /// 预览卡的卡头标题 = 真实文件名（不是工具名「文件预览」）。
    func testPreviewTabTitleUsesRealFileName() {
        var state = PaneState()
        state.path = "/tmp/qa-item-0.txt"
        var session = PaneTabSession(state: state)
        session.content = .tool(.preview)
        XCTAssertEqual(session.title, "qa-item-0.txt",
                       "P0-3：预览卡主标题必须是真实文件名（旧实现写死「文件预览」）")
        XCTAssertTrue(session.content.isPreview)
    }

    /// 预览内容层不再往共享容器贴工具页（`applyActiveTabContent` 必须提前 return）。
    func testPreviewIsExcludedFromSharedHostAttach() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__MainWindowController+Tabs.swift"))
        // 判据：清单里必须含 .preview（否则会落到下面的 shared attach 分支）。
        let needle = "[.settings, .pluginCenter, .folderSync, .tagManager, .taskCenter, .welcome, .preview]"
        XCTAssertTrue(source.replacingOccurrences(of: " ", with: "").contains(
            needle.replacingOccurrences(of: " ", with: "")),
            "P0-3：预览必须在「自带宿主」清单里，否则会被贴进共享文件容器")
    }

    // MARK: - P0-4 · 顶栏搜索下拉

    func testTopBarSearchDropdownGeometryConstants() {
        XCTAssertEqual(FFTopBarSearchDropdownSwiftUIView.cardWidth, 360, "卡片宽 360pt")
        XCTAssertEqual(FFTopBarSearchDropdownSwiftUIView.shadowCanvas, 28,
                       "四周透明阴影画布 28pt（否则投影被窗口边界裁成黑方框）")
        XCTAssertEqual(FFTopBarSearchDropdownSwiftUIView.maxCardHeight, 480,
                       "内容高度上限 480pt（旧实现停在 120pt 截断）")
    }

    /// 面板尺寸 = 卡片 + 两侧画布；内容超出走内部滚动，不靠窗口高度硬切。
    func testTopBarSearchDropdownHostsScrollableContent() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFTopBarSearchDropdownSwiftUIView.swift"))
        XCTAssertTrue(source.contains("ScrollView(.vertical)"),
                      "P0-4：结果区必须走纵向滚动（超出 480pt 时不被切）")
        XCTAssertTrue(source.contains(".padding(Self.shadowCanvas)"),
                      "P0-4：卡片四周必须留透明画布")
    }

    // MARK: - M3 · 全局 10pt / 8pt 安全留白

    func testCardSafeInsetContract() {
        XCTAssertEqual(FFCardStackVisual.safeHorizontalInset, 10, "左右安全留白 10pt")
        XCTAssertEqual(FFCardStackVisual.safeVerticalInset, 8, "上下安全留白 8pt")
    }

    /// 留白必须由卡片壳统一施加（正文容器内缩），而不是让每个页面自己加 padding。
    func testCardContentIsInsetBySafeContract() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__FFWorkspaceCardView.swift"))
        XCTAssertTrue(source.contains("constant: FFCardStackVisual.safeHorizontalInset"),
                      "正文左沿必须按安全留白内缩")
        XCTAssertTrue(source.contains("constant: -FFCardStackVisual.safeHorizontalInset"),
                      "正文右沿必须按安全留白内缩")
    }

    // MARK: - M4 · 目录卡头三档渐进折叠

    func testHeaderTierThresholds() {
        XCTAssertEqual(FFCardHeaderTier.wideThreshold, 680, "宽卡下限 680pt")
        XCTAssertEqual(FFCardHeaderTier.midThreshold, 450, "中卡下限 450pt")
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 820), .wide)
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 680), .wide, "680 含在宽卡内")
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 679), .mid)
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 560), .mid)
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 450), .mid, "450 含在中卡内")
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 449), .narrow)
        XCTAssertEqual(FFCardHeaderTier.tier(forWidth: 380), .narrow)
    }

    /// 三档的语义必须互斥且穷尽：宽卡全展、中卡只折插件、窄卡只剩更多。
    func testHeaderTierSemantics() {
        XCTAssertTrue(FFCardHeaderTier.wide.showsFolderOrbs)
        XCTAssertTrue(FFCardHeaderTier.wide.expandsPluginPill)
        XCTAssertFalse(FFCardHeaderTier.wide.foldsEverythingIntoMore)

        XCTAssertTrue(FFCardHeaderTier.mid.showsFolderOrbs, "中卡仍保留四枚目录钮")
        XCTAssertFalse(FFCardHeaderTier.mid.expandsPluginPill, "中卡插件药丸只留拼图钮")
        XCTAssertFalse(FFCardHeaderTier.mid.foldsEverythingIntoMore)

        XCTAssertFalse(FFCardHeaderTier.narrow.showsFolderOrbs, "窄卡收掉其余三枚")
        XCTAssertFalse(FFCardHeaderTier.narrow.expandsPluginPill)
        XCTAssertTrue(FFCardHeaderTier.narrow.foldsEverythingIntoMore)
    }

    /// 窄卡「更多」菜单必须收纳被折叠按钮的**全部功能**（零功能丢失）。
    func testNarrowCardMoreMenuCarriesEveryFoldedAction() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__PaneToolbar.swift"))
        // 七类功能：视图模式 / 分组依据 / 新建文件夹 / 详细信息 / 分享 / 终端 / 插件中心。
        for label in ["视图模式", "分组依据", "新建文件夹", "详细信息", "分享…",
                      "内置终端", "插件中心…"] {
            XCTAssertTrue(source.contains("\"\(label)\""),
                          "窄卡更多菜单必须含「\(label)」（零功能丢失）")
        }
        XCTAssertTrue(source.contains("func makeNarrowCardMoreMenu("),
                      "必须存在窄卡专用菜单构造器")
    }

    /// 紧凑态标题 16pt（Plan 14 规格：隐藏面包屑时标题放大居中呼吸）。
    func testCompactHeaderTitleGrows() {
        XCTAssertEqual(FFCardHeaderMetrics.compactTitleSize, 16, accuracy: 0.01,
                       "紧凑态标题 16pt")
        XCTAssertGreaterThan(FFCardHeaderMetrics.compactTitleSize, 13,
                             "必须比 Plan 08 的 13pt 更大（否则读作「字变小、卡变空」）")
    }

    // MARK: - M4 · 原地重命名 / 原地路径输入 / 分组折叠

    /// 单击标题必须挂上「改名手势」，且系统保护目录不上抛。
    func testCardTitleHasRenameGesture() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp", subtitle: "0 项"))
        XCTAssertTrue(card.titleHasRenameGestureForTesting,
                      "标题必须挂上单击改名手势（访达语义）")
    }

    /// 面包屑必须提供「双击空白 → 路径输入」出口。
    func testBreadcrumbExposesPathEditHook() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__BreadcrumbBar.swift"))
        XCTAssertTrue(source.contains("var onRequestPathEdit"),
                      "面包屑必须暴露路径输入回调")
        XCTAssertTrue(source.contains("event.clickCount == 2"),
                      "必须是双击触发（单击仍归分段按钮）")
    }

    /// 分组折叠是纯视觉的：只影响 displayRows，不动 viewModel。
    func testGroupCollapseIsVisualOnly() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        XCTAssertTrue(source.contains("collapsedGroupKeys"), "分组折叠状态必须存在")
        XCTAssertTrue(source.contains("if showHeader, collapsedGroupKeys.contains(group.key) { continue }"),
                      "折叠后该组不铺文件行（只留分组头）")
        XCTAssertTrue(source.contains("var collapsedGroupsForTesting"), "要有测试探针")
    }

    // MARK: - M4 · 斑马纹与渐隐分割线

    /// 斑马纹按**组内序号**判奇偶（用行号会在每个分组头后翻错）。
    func testZebraStripeUsesInGroupOrder() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        XCTAssertTrue(source.contains("alternateShade: offset % 2 == 1"),
                      "斑马纹必须按组内序号，而不是表格行号")
        XCTAssertTrue(source.contains("var alternateShade: Bool = false"),
                      "displayRows 必须带斑马纹标记")
    }

    /// 斑马纹与选中胶囊必须**共用唯一基准线**（Plan 09.4 · P0-7 改口径）。
    ///
    /// 旧口径（M4）要求行视图自己再 insetBy(dx: safeHorizontalInset) 一次，
    /// 但正文容器 contentHost 已经左右各内缩 10pt —— 结果是斑马纹在 20pt、
    /// 选中胶囊在 6pt、分组头在 0pt，同一张卡里三条错位边线。
    /// 现在行视图铺满自身 bounds（= contentHost 的安全留白内），不再二次内缩。
    func testZebraStripeAndSelectionShareSingleBaseline() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        XCTAssertFalse(source.contains("let rect = bounds.insetBy(dx: inset, dy: 0)"),
                       "P0-7：斑马纹不得再二次内缩（会与选中胶囊错位）")
        XCTAssertTrue(source.contains("let rect = bounds.insetBy(dx: 0, dy: 1)"),
                      "P0-7：选中胶囊必须与斑马纹等宽（只留上下 1pt 让相邻行不粘连）")
        let card = try XCTUnwrap(Self.snapshotSource("UI__FFWorkspaceCardView.swift"))
        XCTAssertTrue(card.contains("contentHost.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor"),
                      "基准线真源仍在卡片壳：contentHost 左右各内缩 safeHorizontalInset")
    }

    /// 呼吸渐隐分割线：两端透明、中段实，随滚动微调不透明度。
    func testHeaderDividerIsBreathingAndInset() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__FFWorkspaceCardView.swift"))
        XCTAssertTrue(source.contains("headerDividerLayer.locations = [0, 0.12, 0.88, 1]"),
                      "分割线两端各 12% 渐隐带（呼吸感来源）")
        XCTAssertTrue(source.contains("headerDividerLayer.opacity = scrolled ? 0.55 : 1.0"),
                      "滚动时微降不透明度（呼吸）")
    }

    // MARK: - M2 · 底坞细节

    /// 缩放手势必须用「起点 + 本次位移」，不能把累计位移叠到已变的值上。
    func testInspectorThumbDragUsesStartEdge() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFBottomDockInspectorView.swift"))
        XCTAssertTrue(source.contains("dragStartEdge = clampedEdge"),
                      "按下瞬间必须记一次起点边长")
        XCTAssertTrue(source.contains("let start = dragStartEdge ?? clampedEdge"),
                      "每帧用「起点 + 累计位移」计算，而不是「当前值 + 累计位移」")
        XCTAssertFalse(source.contains("clampedEdge + delta"),
                       "禁止把累计位移直接加到当前值（会立刻冲到钳制上下限）")
    }

    /// 空 `⋯` 必须隐藏：没有溢出项时不画死按钮。
    func testInspectorEllipsisHiddenWhenNoOverflow() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFBottomDockInspectorView.swift"))
        XCTAssertTrue(source.contains("if !model.overflowActions.isEmpty"),
                      "「更多」只在真有溢出项时渲染")
    }

    // MARK: - M2 · 交互细节

    /// 插件中心开关是自绘强调色胶囊（系统 `.switch` 在玻璃卡面上会读作灰）。
    func testPluginToggleUsesAccentCapsuleSwitch() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFPluginCenterSwiftUIView.swift"))
        XCTAssertTrue(source.contains("FFAccentCapsuleSwitch"),
                      "插件开关必须走自绘强调色胶囊（系统 switch 在玻璃上偏灰）")
        XCTAssertTrue(source.contains("struct FFAccentCapsuleSwitch: View"),
                      "自绘开关必须有独立类型（可断言尺寸与配色）")
    }

    /// 设置卡窄卡走**左侧纯图标导航轨**（Plan 09.4 · P0-6），全仓仍禁止横向滚动胶囊条。
    ///
    /// 旧断言（Plan 09 · M2）要求「窄卡纵向 sectionPicker」—— 那条口径本身就是缺陷来源：
    /// 把 8 个分类整块堆到正文顶部，吃掉近 40% 可视高度。现在窄卡收缩成 46pt 图标轨，
    /// 正文始终占满剩余宽度与 100% 高度；横向胶囊条仍然禁止。
    func testSettingsNarrowUsesIconRailNotStackedPicker() throws {
        let source = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFSettingsCardSwiftUIView.swift"))
        XCTAssertFalse(source.contains("ScrollView(.horizontal, showsIndicators: false)"),
                       "全仓铁律：禁止横向滚动胶囊条")
        XCTAssertTrue(source.contains("private var iconRail"),
                      "窄卡必须走左侧纯图标导航轨（iconRail）")
        XCTAssertFalse(source.contains("sectionPicker(.vertical)"),
                       "P0-6：窄卡不得再把一级菜单垂直堆到页面顶部")
        XCTAssertTrue(source.contains("FFSettingsNavigationLayout.mode(forWidth:"),
                      "两档布局必须由纯函数判定（可单测）")
    }

    /// AI 关闭时「AI 与整理」分区必须整体隐藏（不是灰掉）。
    /// Plan 10A · T3 推翻了这条旧口径：按 AI 开关隐藏「AI 与整理」是个**死锁** ——
    /// 用户在该页选「仅本地规则」→ 开关落盘 false → 整页（连同唯一的开关入口）消失，
    /// 只能删偏好自救。现在分类恒显，这条断言改为守新的契约（并保留原意的一半：
    /// 关闭 AI 后**引擎与底坞光效**要关，但页面必须在）。
    @MainActor
    func testSettingsHidesAICategoryWhenDisabled() throws {
        let state = FFSettingsNavigationState.shared
        state.resetHistoryForTesting(to: .general)
        defer {
            Defaults[.localAIEnabled] = true
            FFLocalAIKillSwitch.shared.apply(enabled: true)
            state.resetHistoryForTesting(to: .general)
        }

        // 关掉 AI（等价于在「AI 与整理」里选「仅本地规则」）
        FFLocalAIKillSwitch.shared.apply(enabled: false)
        XCTAssertFalse(Defaults[.localAIEnabled], "关闭后持久层必须真的写 false")

        // 分类恒显，且能切进去、也能切回来（死锁 Bug 的判别点）。
        XCTAssertTrue(FFSettingsCardSwiftUIView.Category.allCases.contains(.ai),
                      "AI 关闭时「AI 与整理」仍必须在导航里（否则用户被永久锁死）")
        state.select(.ai)
        XCTAssertEqual(state.selection, .ai, "必须能进入「AI 与整理」")
        state.select(.general)
        XCTAssertEqual(state.selection, .general, "必须能从「AI 与整理」切回")
    }


    // MARK: - Plan 09.4 · 12 项界面缺陷根治（P0-1 ~ P0-7 / P1-1 ~ P1-4 / P2-1）

    /// P0-1：四边透明画布必须**画在 GlassEffectContainer 内部**，且容器高度含上下缓冲。
    ///
    /// 判别性：旧实现把 padding 挂在容器外、又把容器 `.frame(height: 28/44/76)` 锁死，
    /// 于是 radius 20 / y 8 的投影在容器内就被一刀切平。这里同时钉三件事：
    /// ① 每个态的容器高度 = 内容高 + 16 + 28；② 源码里不再有容器外 padding；
    /// ③ 源码里不再出现锁死 28/44/76 的 `.frame(height: FFUnifiedDockMetrics.xxxHeight)`。
    func testDockCanvasBufferLivesInsideGlassContainer() throws {
        // ① 尺寸真源：canvas = 内容 + 上下画布。
        XCTAssertEqual(FFUnifiedDockMetrics.canvasHeight(for: .focusedIdle),
                       FFUnifiedDockMetrics.pillHeight + FFDockCanvasBuffer.render, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.canvasHeight(for: .aiCommand),
                       FFUnifiedDockMetrics.aiModeHeight + FFDockCanvasBuffer.render, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.canvasTopInset, FFDockCanvasBuffer.render,
                       "顶部画布必须与画布缓冲真源同源")
        XCTAssertEqual(FFUnifiedDockMetrics.canvasBottomInset, FFDockCanvasBuffer.bottomShadow,
                       "底部画布必须与柔影缓冲同源")
        // Plan 10B · T1：单层柔影 radius 6 / y 3 → 伸展 9pt，底部缓冲 16pt（与卡片底部净空齐平）。
        XCTAssertEqual(FFDockCanvasBuffer.bottomShadow, 16,
                       "T1：底部缓冲 16pt，覆盖 9pt 投影伸展并留 7pt 余量")
        XCTAssertLessThan(FFDockCanvasBuffer.shadowReach, FFDockCanvasBuffer.bottomShadow,
                          "T1：投影伸展必须严格小于底部缓冲，底缘零裁切")

        // ② / ③ 源码判据（剥注释后只看可执行代码）。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockView.swift"),
                                "必须读到统一底坞源码快照")
        let source = Self.codeOnly(raw)
        // Wave 1：`dockCanvas()` 与 `orbSurface()` 已迁到 FFWindowDockComponents（通用件），
        // 因此「唯一出口」判据要连同该文件一起读。
        let components = Self.codeOnly(try XCTUnwrap(
            Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockComponents.swift")))
        XCTAssertFalse(source.contains(".padding(.top, FFDockCanvasBuffer.render)"),
                       "P0-1：容器外不得再有顶部 padding（会被 Metal 合成层裁掉）")
        XCTAssertFalse(source.contains(".padding(.bottom, FFDockCanvasBuffer.bottomShadow)"),
                       "P0-1：容器外不得再有底部 padding")
        // 容器级 frame 必须全部走 canvasHeight（≥ 5 个态）；态 5 的 76pt 锁死必须彻底消失。
        // 注意：内层内容仍可各自钉**内容**高（那是布局槽，不是裁切边界），所以只查容器级。
        // Plan 10B · T1：各态容器不再自己钉 `canvasHeight` —— 高度由宿主约束统一给出，
        // 容器只负责 `.dockCanvas()`（四边/顶部透明内衬）与 `.frame(maxWidth:)`。
        // 判据随之改为：**每个态都必须挂 `.dockCanvas()`**，且不得再出现锁死 76pt 的写法。
        let overlaysRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockView.swift"))
        let overlays = Self.codeOnly(overlaysRaw)
        let canvasCalls = (source + overlays).components(separatedBy: ".dockCanvas()").count - 1
        XCTAssertGreaterThanOrEqual(canvasCalls, 5,
                                    "T1：至少 5 个态必须挂 .dockCanvas() 透明内衬（实际 \(canvasCalls)）")
        // 容器级不得再自己钉高度（那会把玻璃融合桥与投影切平）。
        XCTAssertEqual((source + overlays).components(
            separatedBy: ".frame(height: FFUnifiedDockMetrics.canvasHeight(for:").count - 1, 0,
            "T1：容器级不得再自钉 canvasHeight，高度由宿主约束统一给出")
        XCTAssertFalse(source.contains(".frame(height: FFUnifiedDockMetrics.aiModeHeight)"),
                       "P0-1：态 5 容器不得再锁死 76pt（会把规则条与输入条的融合桥切平）")
        XCTAssertTrue((source + components).contains("func dockCanvas() -> some View"),
                      "四边画布必须有唯一出口 dockCanvas()")
    }


    /// P0-3：目录卡头 `[📁+]` 必须与四钮簇**严格共线**（不许掉到面包屑分割线上）。
    @MainActor
    func testDirectoryHeaderPathAndLayout() throws {
        let url = URL(fileURLWithPath: "/Volumes/Demo/Projects/Media")
        let peer = URL(fileURLWithPath: "/Volumes/Other/Projects/Media")
        XCTAssertEqual(FFCardDeckStageController.directoryHint(for: url, among: [url, peer]), "Demo/Projects")
        XCTAssertEqual(FFCardDeckStageController.directoryHint(for: url, among: [url]), "")
        XCTAssertEqual(PaneToolbar.groupByOptions.map(\.key), ["none", "name", "kind", "app", "date", "created", "size", "tag"])
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 620, height: 366))
        card.applyDirectoryToolOrder(FFDirectoryToolOrder())
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 446))
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(white: 0.90, alpha: 1).cgColor
        host.addSubview(card)
        card.centerXAnchor.constraint(equalTo: host.centerXAnchor).isActive = true
        card.centerYAnchor.constraint(equalTo: host.centerYAnchor).isActive = true
        card.widthAnchor.constraint(equalToConstant: 620).isActive = true
        card.heightAnchor.constraint(equalToConstant: 366).isActive = true
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: url), title: "Media", subtitle: "12 项"))
        card.isFocused = true
        host.layoutSubtreeIfNeeded()
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["云海", "松林", "海边", "山路", "林间", "雾谷", "风景"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let parent = root.appendingPathComponent("海边")
        let child = parent.appendingPathComponent("精选")
        let leaf = child.appendingPathComponent("封面.txt")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try Data("Demo".utf8).write(to: leaf)
        let vm = PaneViewModel()
        vm.directoryPreferenceStore = nil
        vm.navigate(to: root.path)
        let deadline = Date().addingTimeInterval(4)
        while vm.files.count != 7 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(vm.files.count, 7)
        let list = FileListView(frame: card.contentView.bounds)
        list.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: card.contentView.topAnchor),
            list.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor)
        ])
        list.viewModel = vm
        list.reloadData()
        card.applyLiveTitle("素材")
        card.applyLiveSubtitle("7 项")
        card.refreshContentPlaceholder()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        host.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(list.headerViewForTesting?.tableView)
        XCTAssertEqual(table.rowHeight, 37)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        table.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.numberOfRows, 7)
        XCTAssertEqual(card.headerTitleFontSizeForTesting, 20)
        let selector = try XCTUnwrap(card.headerClusterForTesting.arrangedSubviews.compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(selector.segmentCount, 2)
        XCTAssertEqual(selector.selectedSegment, 0)
        card.viewMode = .grid
        XCTAssertEqual(selector.selectedSegment, 1)
        card.viewMode = .list
        let x = card.titleOriginForTesting
        let height = card.headerHeight
        XCTAssertEqual(card.bounds.width, 620)
        XCTAssertTrue(card.folderOpsClusterForTesting.isHidden)
        card.handleTitleClick()
        XCTAssertEqual(card.revealedAncestors, ["/Volumes/Demo", "/Volumes/Demo/Projects"])
        XCTAssertEqual(card.ancestorButtonsForTesting.count, 2)
        for button in card.ancestorButtonsForTesting {
            XCTAssertNil(button.image)
            XCTAssertEqual(button.imagePosition, .noImage)
            XCTAssertTrue(button.title.hasSuffix("›"))
            XCTAssertTrue(button.registeredDraggedTypes.contains(.fileURL))
        }
        let menu = try XCTUnwrap(card.makeAncestorMenu())
        let ancestors = menu.items.filter { $0.representedObject is String }
        XCTAssertEqual(ancestors.compactMap { $0.representedObject as? String }, Array(card.revealedAncestors.reversed()))
        for item in ancestors {
            let title = try XCTUnwrap(item.attributedTitle)
            let icon = try XCTUnwrap(title.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
            let artwork = try XCTUnwrap(icon.image)
            XCTAssertNil(FFIcon.insert(of: artwork), "路径菜单只使用线性图标")
            XCTAssertEqual(icon.bounds.width, 16)
        }
        XCTAssertEqual(menu.items.suffix(2).map(\.title), ["前往文件夹…", "复制当前路径"])
        var requests = 0
        card.onRequestPathEdit = { requests += 1 }
        let go = try XCTUnwrap(menu.item(withTitle: "前往文件夹…"))
        XCTAssertEqual(go.keyEquivalentModifierMask, [.command, .shift])
        menu.performActionForItem(at: menu.index(of: go))
        XCTAssertEqual(requests, 1)
        card.handleTitleClick()
        XCTAssertTrue(card.revealedAncestors.isEmpty)
        for show in [true, false, true, false] {
            card.setOptionPathPreviewVisible(show, animated: false)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(card.revealedAncestors, show ? ["/Volumes/Demo", "/Volumes/Demo/Projects"] : [])
            XCTAssertEqual(card.headerHeight, height)
            XCTAssertEqual(card.headerClusterForTesting.alphaValue, show ? 0 : 1)
            if show { XCTAssertGreaterThan(card.titleOriginForTesting, x + 50) }
            else { XCTAssertEqual(card.titleOriginForTesting, x, accuracy: 1) }
            if FileManager.default.fileExists(atPath: "/tmp/ff06-capture-enabled") {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: "/tmp/ff06-card-\(show).png"), options: .atomic)
            }
        }
        func toggle(_ path: String, expected: Int) throws {
            let buttons = (0..<table.numberOfRows).flatMap {
                table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.subviews.compactMap { $0 as? NSButton } ?? []
            }
            let button = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == path && !$0.isHidden })
            button.performClick(nil)
            let end = Date().addingTimeInterval(4)
            while table.numberOfRows != expected && Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(table.numberOfRows, expected)
            XCTAssertEqual(vm.currentPath, root.path)
            XCTAssertEqual(vm.files.count, 7)
        }
        let history = vm.state.history
        list.expandDropBranch(parent.path)
        let springDeadline = Date().addingTimeInterval(3)
        while table.numberOfRows != 8 && Date() < springDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(table.numberOfRows, 8)
        list.endDragSession()
        XCTAssertEqual(table.numberOfRows, 7)
        XCTAssertEqual(vm.state.history, history)
        try toggle(parent.path, expected: 8)
        list.expandDropBranch(parent.path)
        list.endDragSession()
        XCTAssertEqual(table.numberOfRows, 8)
        try toggle(child.path, expected: 9)
        XCTAssertTrue(list.selectPath(leaf.path))
        XCTAssertEqual(vm.state.selectedFiles.first?.path, leaf.path)
        try toggle(parent.path, expected: 7)
        XCTAssertEqual(vm.state.selectedFiles.first?.path, parent.path)
        try toggle(parent.path, expected: 9)
        XCTAssertEqual(vm.state.selectedFiles.first?.path, parent.path)
        if FileManager.default.fileExists(atPath: "/tmp/ff06-capture-enabled") {
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: "/tmp/ff06-tree.png"), options: .atomic)
        }
        let selected = table.selectedRow
        for density in FFDirectoryRowDensity.allCases {
            vm.setDirectoryRowDensity(density)
            let limit = Date().addingTimeInterval(1)
            while table.rowHeight != density.rowHeight && Date() < limit {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertEqual(table.rect(ofRow: 1).height, density.rowHeight, accuracy: 0.5)
            XCTAssertEqual(table.selectedRow, selected)
        }
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            host.layoutSubtreeIfNeeded()
        }
        func capture(_ name: String) throws {
            guard FileManager.default.fileExists(atPath: "/tmp/ff06-capture-enabled") else { return }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: "/tmp/ff06-" + name + ".png"), options: .atomic)
        }
        vm.changeDirectory(.init(rowDensity: .standard, visibleColumns: FFListColumn.allCases.map { $0.rawValue },
                                 columnWidths: ["comment": 300]))
        settle()
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let name = try XCTUnwrap(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        let before = name.convert(name.bounds, to: list).minX
        XCTAssertTrue(list.needsHorizontalLane)
        scroll.contentView.scroll(to: NSPoint(x: 110, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        settle()
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 90)
        XCTAssertEqual(name.convert(name.bounds, to: list).minX, before, accuracy: 2)
        XCTAssertFalse(list.tableView(table, shouldReorderColumn: 0, toColumn: 1))
        list.selectDisplayedFiles()
        // 七个根条目和两层已展开子项都属于当前可见列表。
        XCTAssertEqual(table.numberOfRows, 9)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integersIn: 0..<9))
        XCTAssertEqual(Set(vm.selectedFiles.map(\.path)), Set(vm.files.map(\.path) + [child.path, leaf.path]))
        try capture("frozen")
        list.isHidden = true
        let grid = FileGridView(frame: card.contentView.bounds)
        grid.autoresizingMask = [.width, .height]
        grid.translatesAutoresizingMaskIntoConstraints = true
        card.contentView.addSubview(grid)
        vm.changeDirectory(.init(iconSize: 64, labelPosition: .auto, arrangeMode: .free))
        grid.viewModel = vm
        card.viewMode = .grid
        settle()
        let cv = grid.collectionForTesting
        let layout = try XCTUnwrap(cv.collectionViewLayout as? DraggingGridFlowLayout)
        XCTAssertGreaterThan(layout.itemSize.width, layout.itemSize.height)
        XCTAssertEqual(cv.numberOfItems(inSection: 0), 7)
        grid.selectDisplayedFiles()
        XCTAssertEqual(cv.selectionIndexPaths.count, 7)
        XCTAssertEqual(vm.selectedFiles.count, 7)
        _ = grid.extendSelection(at: IndexPath(item: 1, section: 0), flags: [])
        XCTAssertTrue(grid.extendSelection(at: IndexPath(item: 4, section: 0), flags: [.shift]))
        XCTAssertEqual(vm.selectedFiles.count, 4)
        XCTAssertEqual(cv.selectionIndexPaths.count, 4)
        try capture("right")
        XCTAssertTrue(grid.arrange([parent], point: CGPoint(x: 450, y: 340), commit: true))
        let position = try XCTUnwrap(layout.manual.values.first)
        grid.setFrameSize(NSSize(width: 300, height: 360))
        settle()
        XCTAssertLessThan(layout.itemSize.width, layout.itemSize.height)
        grid.frame = card.contentView.bounds
        settle()
        XCTAssertEqual(layout.manual.values.first, position)
        XCTAssertTrue(FileManager.default.fileExists(atPath: leaf.path))
        grid.previewBranch(parent.path)
        let deadlineGrid = Date().addingTimeInterval(3)
        while grid.branchForTesting == nil && Date() < deadlineGrid { settle() }
        XCTAssertEqual(grid.branchForTesting, parent.path)
        XCTAssertEqual(cv.numberOfItems(inSection: 0), 1)
        grid.restoreBranch()
        settle()
        XCTAssertEqual(vm.state.history, history)
        XCTAssertEqual(cv.numberOfItems(inSection: 0), 7)
        vm.changeDirectory(.init(labelPosition: .bottom, arrangeMode: .auto))
        settle()
        try capture("below")
        grid.previewBranch(child.path)
        let textDeadline = Date().addingTimeInterval(3)
        while grid.branchForTesting != child.path && Date() < textDeadline { settle() }
        settle()
        XCTAssertEqual(grid.branchForTesting, child.path)
        try capture("document")
        grid.restoreBranch()
        settle()
        grid.isHidden = true
        list.isHidden = false
        vm.setColumnsView()
        settle()
        XCTAssertEqual(list.visibleDirectoryColumns, 0)
        list.setSinglePaneMode(true)
        settle()
        XCTAssertEqual(list.visibleDirectoryColumns, 1)
        func chooseColumnRow(_ title: String) throws {
            func allViews(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(allViews) }
            let deadline = Date().addingTimeInterval(2)
            repeat {
                for column in allViews(list).compactMap({ $0 as? NSTableView }) where column !== table && !column.isHiddenOrHasHiddenAncestor {
                    for row in 0..<column.numberOfRows {
                        let cell = column.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
                        if cell?.textField?.toolTip == title {
                            column.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                            settle()
                            return
                        }
                    }
                }
                settle()
            } while Date() < deadline
            XCTFail("找不到分栏项目 " + title)
        }
        let sample = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<80 {
            for x in 0..<120 {
                sample.setColor(NSColor(calibratedHue: 0.56 + CGFloat(x) / 600, saturation: 0.35 + CGFloat(y) / 180,
                                        brightness: 0.95, alpha: 1), atX: x, y: y)
            }
        }
        try XCTUnwrap(sample.representation(using: .png, properties: [:])).write(to: child.appendingPathComponent("色样.png"))
        try chooseColumnRow("海边")
        try chooseColumnRow("精选")
        card.viewMode = .list
        card.setColumnChoice(allowed: true, selected: true)
        settle()
        XCTAssertEqual(selector.segmentCount, 3)
        XCTAssertEqual(selector.selectedSegment, 2)
        XCTAssertEqual(list.visibleDirectoryColumns, 3)
        try capture("columns")
        card.beginDirectoryEditing(showPanel: false)
        settle()
        try capture("toolbar-edit")
        card.endDirectoryEditing()
        settle()
        func values(_ root: NSView) -> [String] {
            let current = (root as? NSTextField).map { [$0.stringValue] } ?? []
            return current + root.subviews.flatMap(values)
        }
        try chooseColumnRow("色样.png")
        let metadataDeadline = Date().addingTimeInterval(3)
        while !values(list).contains("120 × 80 像素") && Date() < metadataDeadline { settle() }
        XCTAssertTrue(values(list).contains("120 × 80 像素"))
        XCTAssertTrue(values(list).contains("RGB"))
        let sizes = card.constraints.filter { $0.firstItem === card && $0.secondItem == nil && ($0.firstAttribute == .width || $0.firstAttribute == .height) }
        let oldSizes = sizes.map { $0.constant }
        window.setContentSize(NSSize(width: 1100, height: 820))
        for size in sizes { size.constant = size.firstAttribute == .width ? 1020 : 740 }
        settle()
        try capture("image-details")
        for (size, old) in zip(sizes, oldSizes) { size.constant = old }
        window.setContentSize(NSSize(width: 700, height: 446))
        settle()
        try chooseColumnRow("封面.txt")
        XCTAssertFalse(values(list).contains("120 × 80 像素"))
        XCTAssertEqual(vm.state.selectedFiles.first?.path, leaf.path)
        XCTAssertEqual(list.visibleDirectoryColumns, 3)
        try capture("column-preview")
        list.setSinglePaneMode(false)
        XCTAssertEqual(list.visibleDirectoryColumns, 0)
        XCTAssertEqual(vm.state.directory.viewMode, .columns)
        list.setSinglePaneMode(true)
        XCTAssertEqual(list.visibleDirectoryColumns, 1)
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertEqual(FFDirectoryEdgeScroll.velocity(point: .init(x: 50, y: 50), bounds: frame, elapsed: 1), .zero)
        let slow = FFDirectoryEdgeScroll.velocity(point: .init(x: 380, y: 60), bounds: frame, elapsed: 0)
        let fast = FFDirectoryEdgeScroll.velocity(point: .init(x: 398, y: 60), bounds: frame, elapsed: 1)
        XCTAssertGreaterThan(fast.x, slow.x)
        XCTAssertEqual(fast.y, 0)
        let ancestor = FileEntry(path: parent.path, name: "海边", isDirectory: true)
        let desc = FileEntry(path: leaf.path, name: "封面", isDirectory: false)
        XCTAssertEqual(FFDirectoryDrag.roots([desc, ancestor, ancestor]), [ancestor])
        let dock = FFBottomDockViewModel()
        var payload = dock.payload
        payload.selectedFiles = [ancestor]
        dock.apply(capability: .folder, payload: payload)
        dock.inspectorThumbnailPath = ancestor.path
        dock.inspectorThumbnail = NSImage(size: NSSize(width: 32, height: 32))
        dock.togglePreviewPin()
        payload.selectedFiles = [desc]
        dock.apply(capability: .folder, payload: payload)
        XCTAssertEqual(dock.previewPin?.path, ancestor.path)
        XCTAssertEqual(dock.payload.selectedFiles, [desc])
        dock.togglePreviewPin()
        XCTAssertNil(dock.previewPin)
    }

    /// P0-4：焦点在工具卡 / 起始页 / 预览卡时，**所有**目录卡底坞都必须降为态 1。
    @MainActor
    func testDockFocusFollowsFocusedCardKindNotActivePaneSlot() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.activatePane(.left)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)
        // Wave 2 口径：底坞已上提到窗口层且**全窗唯一**，
        // 「哪个槽位是焦点底坞」这个问题本身消失了 —— 只剩「此刻在不在屏」。
        //
        // 旧口径（焦点侧 44 / 非焦点侧 28pt 小药丸）随 28pt 态一起删除，
        // 因此这里改为守新契约：
        //   ① 焦点是目录卡 → 唯一底坞在屏，且能力是 .folder；
        //   ② 焦点是设置卡（capability = .none）→ 整条底坞隐退。
        let coordinator = controller.windowDockCoordinator
        controller.refreshWindowDock()
        XCTAssertEqual(coordinator.model.capability, .folder,
                       "目录卡聚焦时底坞能力必须是 .folder")
        XCTAssertTrue(coordinator.isDockVisible,
                      "目录卡聚焦时唯一底坞必须在屏")

        // 切到设置卡（工具卡）：capability = .none → 整条隐退。
        _ = controller.openToolTab(.settings)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.1)
        controller.refreshWindowDock()
        XCTAssertEqual(coordinator.model.capability, .none,
                       "P0-4：焦点在设置卡时底坞能力必须是 .none")
        XCTAssertFalse(coordinator.isDockVisible,
                       "P0-4：焦点在设置卡时底坞必须整体隐退")

        // 源码判据：底坞显隐只能由协调器算，DockOverlays 不得再逐槽写 isHidden。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__MainWindowController+DockOverlays.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertFalse(source.contains("setDockFocused("),
                       "Wave 1/2：逐槽焦点态写入必须已删除")
        // Wave 2：本文件里仍会隐藏**非底坞**视图（状态浮层 / 抽屉 / 徽标），
        // 因此判据收窄到底坞类型本身 —— 只要不再出现底坞相关的 isHidden 写入即可。
        XCTAssertFalse(source.contains("detailsBar.isHidden = "),
                       "Wave 1/2：底坞显隐不得再由本文件逐槽写")
    }

    /// P0-5：右键菜单只留一层自绘高亮 —— 选中语义三分支 + 表接管 menu(for:)。
    @MainActor
    func testContextMenuKeepsSingleAccentSelection() throws {
        let table = FFQuickLookTableView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let dataSource = SimpleTableSource(rows: 5)
        table.dataSource = dataSource
        table.delegate = dataSource
        table.reloadData()

        // ① 未选中行右键 → 先选中它。
        table.deselectAll(nil)
        XCTAssertFalse(table.prepareContextMenuSelection(atRow: 2))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 2),
                       "P0-5：右键未选中行必须先把它选成唯一选中项")
        // ② 已选中行右键 → 保留多选集，绝不塌成单选。
        table.selectRowIndexes(IndexSet([1, 3]), byExtendingSelection: false)
        XCTAssertTrue(table.prepareContextMenuSelection(atRow: 1))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet([1, 3]),
                       "P0-5：右键已选中行必须保留多选集")
        // ③ 空白区右键 → 清空选中。
        XCTAssertFalse(table.prepareContextMenuSelection(atRow: -1))
        XCTAssertTrue(table.selectedRowIndexes.isEmpty, "P0-5：空白区右键清空选中")

        // ④ 源码判据：本类必须接管 menu(for:)，且 return nil 让 AppKit 不再画右键高亮。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertTrue(source.contains("override func menu(for event: NSEvent) -> NSMenu?"),
                      "P0-5：FFQuickLookTableView 必须接管 menu(for:)")
        XCTAssertTrue(source.contains("NSMenu.popUpContextMenu(menu, with: event, for: self)"),
                      "P0-5：菜单必须由本类自己弹（否则 AppKit 会叠一层系统右键高亮）")
        // 自绘胶囊仍只有一层：斑马纹与选中都不再额外画系统高亮。
        XCTAssertTrue(source.contains("rowView.selectionHighlightStyle = .none"),
                      "P0-5：行视图必须继续关闭系统选中绘制（只留自绘 FFAccent 胶囊）")
    }
    /// P0-1 第 3 项：态 5 规则条**不得再用横向 ScrollView / 负 padding**。
    func testAIRuleStripHasNoHorizontalScrollOrNegativePadding() throws {
        // Plan 10B · T1：规则条（态 5）的实现已随「临时浮层」拆到 V2Overlays，
        // 判据随之改读该文件；主视图与本文件两侧都不得出现横向滚动。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockView.swift"))
        let source = Self.codeOnly(raw)
        // Wave 1：规则条（态 5 上层）已迁到 `FFWindowDockOverlays`，判据随之读该文件。
        let overlays = Self.codeOnly(try XCTUnwrap(
            Self.snapshotSource("UI__SwiftUI__BottomDock__FFWindowDockOverlays.swift")))
        XCTAssertFalse((source + overlays).contains("ScrollView(.horizontal"),
                       "P0-1：态 5 规则条禁止横向滚动（与卡片流横向手势冲突且滚不全）")
        XCTAssertFalse((source + overlays).contains("-FFUnifiedDockMetrics.ruleStripBleed"),
                       "P0-1：禁止再靠 -6pt 负 padding 把绘制高硬塞回 26pt")
        XCTAssertTrue((source + overlays).contains("FFRuleStripPlanner.plan("),
                      "规则条必须走收纳规划（宽卡全显 / 窄卡收纳为「更多规则」）")

        // 规划器三档判别：宽卡全显、中卡收纳、极窄至少留一条。
        let titles = FFQuickOrganizeCatalog.rules.map(\.title)
        let wide = FFRuleStripPlanner.plan(titles: titles, availableWidth: 900)
        XCTAssertEqual(wide.visibleCount, titles.count, "宽卡必须单行全显 5 条")
        XCTAssertEqual(wide.overflowCount, 0)
        let narrow = FFRuleStripPlanner.plan(titles: titles, availableWidth: 320)
        XCTAssertEqual(narrow.visibleCount + narrow.overflowCount, titles.count,
                       "收纳后总数必须守恒（不许静默丢规则）")
        XCTAssertGreaterThan(narrow.overflowCount, 0, "窄卡必须收纳")
        let tiny = FFRuleStripPlanner.plan(titles: titles, availableWidth: 80)
        XCTAssertEqual(tiny.visibleCount, 1, "极窄卡也至少留 1 条（不出空条）")
    }

    /// P0-2：顶栏 `◧` 防右飘 —— 描述符条目数变化必须清量宽峰值。
    @MainActor
    func testTopBarLeftClusterResetsMeasuredWidthWhenPlanChanges() throws {
        let bar = FFGlobalTopBar()
        bar.frame = NSRect(x: 0, y: 0, width: 1400, height: 52)
        var folder = FFTopBarContextDescriptor.sidebarOnly
        folder.showsNavigation = true
        folder.showsGoUp = true
        bar.setContextDescriptor(folder)
        bar.layoutSubtreeIfNeeded()
        let firstRefresh = expectation(description: "顶栏目录态量宽异步首拍")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { firstRefresh.fulfill() }
        wait(for: [firstRefresh], timeout: 1.0)
        bar.layoutSubtreeIfNeeded()
        let folderWidth = try XCTUnwrap(bar.leftClusterHostForTesting).fittingWidth
        XCTAssertGreaterThan(folderWidth, 0, "目录卡左簇必须有真实量宽")

        bar.setContextDescriptor(.sidebarOnly)
        bar.layoutSubtreeIfNeeded()
        let refresh = expectation(description: "顶栏量宽异步刷新下一拍")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { refresh.fulfill() }
        wait(for: [refresh], timeout: 1.0)
        bar.layoutSubtreeIfNeeded()
        let startWidth = try XCTUnwrap(bar.leftClusterHostForTesting).fittingWidth
        XCTAssertLessThan(startWidth, folderWidth,
                          "P0-2：切到起始页后左簇宿主的量宽必须收缩（旧实现只增不减 → ◧ 右飘）")

        // 源码判据：条目数变化时必须调 resetMeasuredWidth。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__PaneTabs.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertTrue(source.contains("leftClusterHost?.resetMeasuredWidth()"),
                      "P0-2：setContextDescriptor 必须清量宽峰值")
        // 视图侧 leading 对齐（第二道保险）。
        let clusterRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFTopBarClustersSwiftUIView.swift"))
        XCTAssertTrue(Self.codeOnly(clusterRaw).contains(".frame(maxWidth: .infinity, alignment: .leading)"),
                      "P0-2：左簇必须显式 .leading 对齐")
    }


    /// P0-6：设置卡窄卡**必须**走左侧纯图标导航轨，且宽卡阈值 560。
    func testSettingsNarrowCardUsesIconRailWithCorrectWidths() throws {
        XCTAssertEqual(FFSettingsCardSwiftUIView.compactWidthThreshold, 560, accuracy: 0.01,
                       "P0-6：两档阈值必须是 560pt")
        XCTAssertEqual(FFSettingsNavigationLayout.mode(forWidth: 559), .iconRail)
        XCTAssertEqual(FFSettingsNavigationLayout.mode(forWidth: 560), .fullSidebar)
        XCTAssertEqual(FFSettingsNavigationLayout.mode(forWidth: 900), .fullSidebar)
        // 轨宽 / 导航栏宽必须落在计划区间内。
        XCTAssertGreaterThanOrEqual(FFSettingsNavigationLayout.iconRailWidth, 44)
        XCTAssertLessThanOrEqual(FFSettingsNavigationLayout.iconRailWidth, 48)
        XCTAssertGreaterThanOrEqual(FFSettingsNavigationLayout.fullSidebarWidth, 144)
        XCTAssertLessThanOrEqual(FFSettingsNavigationLayout.fullSidebarWidth, 156)
        // 源码判据：不再有顶部堆叠，改为 HStack 恒分栏。
        let raw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFSettingsCardSwiftUIView.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertFalse(source.contains("sectionPicker(.vertical)"),
                       "P0-6：不得再把一级菜单垂直堆到页面顶部")
        XCTAssertTrue(source.contains("if mode == .iconRail"),
                      "P0-6：始终左右分栏，窄卡换图标轨")
        XCTAssertTrue(source.contains(".help(section.title)"),
                      "P0-6：图标轨必须有悬停名称提示")
    }

    /// P0-7：四边净空区只有一个真源，且列表基准线已归一。
    func testSafeInsetContractAndUnifiedListBaseline() throws {
        XCTAssertEqual(FFCardStackVisual.safeHorizontalInset, 10, "左右净空 10pt")
        XCTAssertEqual(FFCardStackVisual.safeVerticalInset, 8, "上下净空 8pt")
        XCTAssertEqual(FFCardHeaderMetrics.expandedTitleTop,
                       FFCardStackVisual.safeVerticalInset, accuracy: 0.01,
                       "P0-7：卡头顶沿必须与净空区同源（不许两处各写一个 8）")
        // **W7-5 规格变更**：卡头左右内衬不再与正文净空同源。
        //
        // SSOT `.card-header` 明确 `padding: 10px 12px 9px`（左右 12），而正文 `.content-stage`
        // 是 `padding: 8px 10px`（左右 10）。两者本来就该不同 —— 卡头文字比正文行更靠近边缘会
        // 读作「标题被顶到卡沿」。旧断言强行把两者绑成同一个数，现在按设计稿拆开。
        XCTAssertEqual(FFCardHeaderMetrics.horizontalInset, 12, accuracy: 0.01,
                       "W7-5 SSOT：卡头左右内衬 12pt")
        XCTAssertEqual(FFCardStackVisual.safeHorizontalInset, 10, accuracy: 0.01,
                       "正文净空仍为 10pt（两者不同源，见上）")

        let raw = try XCTUnwrap(Self.snapshotSource("UI__FileListView.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertFalse(source.contains("let inset = FFCardStackVisual.safeHorizontalInset\n            let rect = bounds.insetBy(dx: inset, dy: 0)"),
                       "P0-7：斑马纹不得二次内缩（正文容器已内缩 10pt）")
        XCTAssertTrue(source.contains("let rect = bounds.insetBy(dx: 0, dy: 1)"),
                      "P0-7：选中胶囊必须与斑马纹等宽（左右 0 内缩，只留上下 1pt）")
    }

    /// P1-1：插件中心与设置卡滚底必须留 24pt 呼吸。
    func testScrollViewsKeepBottomBreathingRoom() throws {
        for (name, snapshot) in [("plugin", "UI__SwiftUI__FFPluginCenterSwiftUIView.swift"),
                                 ("settings", "UI__SwiftUI__FFSettingsCardSwiftUIView.swift")] {
            let raw = try XCTUnwrap(Self.snapshotSource(snapshot), "必须读到 \(name) 源码快照")
            XCTAssertTrue(Self.codeOnly(raw).contains(".padding(.bottom, 24)"),
                          "P1-1：\(name) 滚动正文底部必须补 24pt 呼吸（否则最后一行被圆角腰斩）")
        }
    }

    func testGridThumbnailNeverOutlinesTransparentCanvas() {
        let layer = CALayer()
        for (dark, image) in [(false,true), (true,true), (false,false)] {
            layer.borderWidth = 0.5
            layer.borderColor = CGColor(gray: 0, alpha: 0.1)
            layer.shadowPath = CGPath(rect: CGRect(x: 0, y: 0, width: 80, height: 80), transform: nil)
            FFGridThumbnailPaperEdge.applyGridShadow(to: layer, isDark: dark, hasImage: image)
            XCTAssertEqual(layer.borderWidth, 0)
            XCTAssertNil(layer.borderColor)
            XCTAssertNil(layer.shadowPath)
            XCTAssertEqual(layer.shadowOpacity, image && !dark ? 0.10 : 0, accuracy: 0.001)
        }
    }

    /// 详情卡保留描边令牌，网格只保留轻投影。
    func testLightModeDocumentThumbnailsGetPaperEdge() throws {
        XCTAssertEqual(FFGridThumbnailPaperEdge.lineWidth, 0.5, accuracy: 0.001)
        XCTAssertEqual(FFGridThumbnailPaperEdge.strokeAlpha, 0.10, accuracy: 0.001)
        XCTAssertTrue(FFGridThumbnailPaperEdge.shouldApply(isDark: false, hasImage: true),
                      "P1-2：浅色 + 有真实缩略图 → 必须加纸张边界")
        XCTAssertFalse(FFGridThumbnailPaperEdge.shouldApply(isDark: true, hasImage: true),
                       "P1-2：深色不需要")
        XCTAssertFalse(FFGridThumbnailPaperEdge.shouldApply(isDark: false, hasImage: false),
                       "P1-2：占位图标不需要")
        let rgb = FFGridThumbnailPaperEdge.strokeColor.usingColorSpace(.sRGB)
        XCTAssertEqual(Double(rgb?.redComponent ?? -1), 15.0 / 255.0, accuracy: 0.01,
                       "P1-2：墨色必须与 dockBackingEdge / expandedEdge 同源 (15,23,42)")
        let gridRaw = try XCTUnwrap(Self.snapshotSource("UI__FileGridView.swift"))
        XCTAssertTrue(Self.codeOnly(gridRaw).contains("applyPaperEdge(hasImage:"),
                      "P1-2：网格真实缩略图必须走透明轮廓投影")
        let cardRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__BottomDock__FFBottomDockInspectorView.swift"))
        XCTAssertTrue(Self.codeOnly(cardRaw).contains("FFGridThumbnailPaperEdge.lineWidth"),
                      "P1-2：展开详情卡缩略图必须同源")
    }

    /// P1-3：用户面零开发术语（BLAKE3）+ 查重卡窄卡行两档自适应。
    func testDedupCardHasNoBLAKE3InUserFacingStrings() throws {
        var state = PaneState()
        state.path = "/tmp"
        var session = PaneTabSession(state: state)
        session.content = .tool(.duplicateScan)
        XCTAssertEqual(MainWindowController.cardSubtitle(for: session), "内容指纹查重",
                       "P1-3：卡头副标题不得暴露算法名")
        XCTAssertFalse(MainWindowController.cardSubtitle(for: session).contains("BLAKE3"))

        // 全仓源码判据：所有用户可见字符串里不许出现 BLAKE3。
        let sources = ["UI__MainWindowController+Tabs.swift", "UI__PaneTabs.swift"]
        for name in sources {
            let raw = try XCTUnwrap(Self.snapshotSource(name), "必须读到 \(name) 快照")
            let source = Self.codeOnly(raw)
            for line in source.split(separator: "\n") where line.contains("BLAKE3") {
                // 只允许出现在注释里；可执行行（已剥注释）里出现即为用户面泄漏。
                XCTFail("P1-3：\(name) 的用户面字符串仍含 BLAKE3：\(line)")
            }
        }

        let dedupRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFDedupCardSwiftUIView.swift"))
        let dedup = Self.codeOnly(dedupRaw)
        XCTAssertTrue(dedup.contains("ViewThatFits(in: .horizontal)"),
                      "P1-3：副本行必须用 ViewThatFits 两档自适应（窄卡不再撞车）")
        XCTAssertTrue(dedup.contains("copyRowContent(copy, stacked: true)"),
                      "P1-3：窄档必须把时间戳与胶囊落到第二行")
    }

    /// P1-4：目录同步窄卡上下双行 + 两侧同目录时取卡池另一张卡。
    func testFolderSyncNarrowLayoutStacksAndAvoidsDuplicatePaths() throws {
        let raw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFFolderSyncSwiftUIView.swift"))
        let source = Self.codeOnly(raw)
        XCTAssertTrue(source.contains("VStack(spacing: 8)"),
                      "P1-4：窄卡两槽必须上下双行并留 8pt 间距")
        XCTAssertTrue(source.contains("ViewThatFits(in: .horizontal)"),
                      "P1-4：宽/窄两档必须由 ViewThatFits 自适应")
        XCTAssertTrue(source.contains("HStack(spacing: 8) {"),
                      "P1-4：路径文本与「选择」钮之间必须留足 8pt")

        let tabsRaw = try XCTUnwrap(Self.snapshotSource("UI__MainWindowController+Tabs.swift"))
        let tabs = Self.codeOnly(tabsRaw)
        XCTAssertTrue(tabs.contains("if leftPath == rightPath {"),
                      "P1-4：两侧同目录时必须从卡池挑另一张目录卡")
    }

    /// P2-1：顶栏搜索下拉用应用强调色；搜索卡无选中副标题已精简。
    func testSearchDropdownAccentAndSearchCardSubtitle() throws {
        let dropdown = Self.codeOnly(try XCTUnwrap(
            Self.snapshotSource("UI__SwiftUI__FFTopBarSearchDropdownSwiftUIView.swift")))
        // Plan 10C · T1：强调色读取已全量收口到响应式真源 `FFAccentStore`。
        // 静态 `FFAccent.current` 在 SwiftUI 里不进依赖图 —— 切色后下拉链接会停在旧色，
        // 因此断言口径同步改成「必须读 accentStore」，这才是 P2-1 真正要保的东西。
        XCTAssertTrue(dropdown.contains("accentStore.color"),
                      "P2-1：下拉底部链接必须用应用强调色（且必须走响应式真源 accentStore）")
        XCTAssertFalse(dropdown.contains(".foregroundStyle(Color.accentColor)"),
                       "P2-1：不得再走系统强调色（会与用户设置打架）")
        let searchRaw = try XCTUnwrap(Self.snapshotSource("UI__SwiftUI__FFSearchCardSwiftUIView.swift"))
        // Wave 1：搜索卡的卡内检视底坞已删除，选中信息改由窗口级底坞呈现。
        // 因此 P2-1 真正要保的东西（「不再有被截断的长副标题」）改为两条结构判据：
        //   ① 旧长文案彻底消失；② 选中项只经载荷上报，卡内不再画底栏。
        XCTAssertFalse(searchRaw.contains("点选一条结果查看详情"),
                       "P2-1：旧长文案（被截断成「...情」）必须已撤掉")
        XCTAssertFalse(searchRaw.contains("点选结果查看详情，或按 ⌘I 展开"),
                       "Wave 1：卡内底坞副标题必须已随底栏一起删除")
        XCTAssertTrue(searchRaw.contains("FFDockPayloadReporter"),
                      "Wave 1：搜索卡必须经载荷上报选中项（唯一底坞链路）")
    }
    // MARK: - 本文件自带的宿主工具（Plan 09.4）

    /// 起一个离屏主窗控制器（卡片流接管 + 固定 1400×860，与其它冒烟测试同口径）。
    @MainActor
    private func makeController(width: CGFloat = 1400) -> MainWindowController {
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
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        pump(0.05)
        return controller
    }

    @MainActor
    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }
    // MARK: - 源码快照工具

    /// `scripts/swift-test.sh` 会把被测源文件复制到 `/tmp/ff-src-snapshot/`，
    /// 供这类「规格必须写在源码里」的断言使用（离屏单测拿不到真实窗口时的替代判据）。
    /// 去掉行注释与整行注释后的源码（规格断言只看**可执行代码**）。
    ///
    /// 为什么必须有这一步：Plan 09 的三处根治都在注释里**解释了反例**（例如
    /// 「绝不能调 super.draggingEnded(sender)」「`.clipped()` 是同一类错误的第二层」），
    /// 直接对全文做 contains 会把解释性文字当成违规代码，给出假红。
    private static func codeOnly(_ source: String) -> String {
        source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let range = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<range.lowerBound])
            }
            .joined(separator: "\n")
    }

    private static func snapshotSource(_ name: String) -> String? {
        let path = "/tmp/ff-src-snapshot/" + name
        return try? String(contentsOfFile: path, encoding: .utf8)
    }
}
