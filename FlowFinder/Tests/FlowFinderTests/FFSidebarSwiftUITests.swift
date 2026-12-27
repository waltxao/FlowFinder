import AppKit
import SwiftUI
import XCTest
@testable import FlowFinder

final class FFSidebarTransferTests: XCTestCase {
    @MainActor
    func testSkipAndKeepBothAndNeverTreatTrashAsOrdinaryFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dest = root.appendingPathComponent("dest")
        defer { try? fm.removeItem(at: root) }
        for name in ["a", "b", "dest"] {
            let folder = root.appendingPathComponent(name)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(name.utf8).write(to: folder.appendingPathComponent("same.txt"))
        }
        let paths = ["a", "b"].map { root.appendingPathComponent($0 + "/same.txt").path }
        let presenter = FFGlassDialogPresenter.shared
        let old = presenter.testInterceptor
        defer { presenter.testInterceptor = old }
        presenter.testInterceptor = { dialog, _ in
            XCTAssertEqual(dialog.buttons.count, 2)
            return 0
        }
        XCTAssertTrue(ConflictResolver.resolveConflicts(srcPaths: paths, destDir: dest.path,
                                                        window: nil, allowReplace: false).isEmpty)
        presenter.testInterceptor = { _, _ in 1 }
        let plan = ConflictResolver.resolveConflicts(srcPaths: paths, destDir: dest.path,
                                                     window: nil, allowReplace: false)
        let result = FFSidebarTransfer.execute(plan, into: dest.path, moving: [paths[0]])
        XCTAssertTrue(result.errors.isEmpty)
        XCTAssertEqual(result.moves.map { $0.src }, [paths[0]])
        XCTAssertEqual(result.copies.map { $0.src }, [paths[1]])
        XCTAssertFalse(fm.fileExists(atPath: paths[0]))
        XCTAssertTrue(fm.fileExists(atPath: paths[1]))
        let data = try fm.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
        XCTAssertEqual(Set(data), Set(["a", "b", "dest"].map { Data($0.utf8) }))
        XCTAssertFalse(FFSidebarTransfer.accepts(FFAliasHelper.trashPath))
        XCTAssertFalse(FFSidebarTransfer.accepts("/tmp/find.savedSearch"))
    }

    func testLateCollisionCannotReplaceTargetOnMoveOrCopy() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dest = root.appendingPathComponent("destination")
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let src = root.appendingPathComponent("note.txt")
        let dst = dest.appendingPathComponent("note.txt")
        try Data("source".utf8).write(to: src)
        let plan = ConflictResolver.resolveConflicts(srcPaths: [src.path], destDir: dest.path,
                                                     window: nil, allowReplace: false)
        try Data("new".utf8).write(to: dst)
        for moving in [true, false] {
            let result = FFSidebarTransfer.execute(plan, into: dest.path, moving: moving ? [src.path] : [])
            XCTAssertEqual(result.errors.count, 1)
            XCTAssertTrue(result.moves.isEmpty && result.copies.isEmpty)
            XCTAssertEqual(try Data(contentsOf: src), Data("source".utf8))
            XCTAssertEqual(try Data(contentsOf: dst), Data("new".utf8))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: dest.path), ["note.txt"])
        }
    }
}

/// T09 · 侧栏 SwiftUI 薄壳的守护测试。
///
/// 与纯值测试的区别：这里实例化真实 `NSView` / `NSHostingView` 并布局，
/// 读真实的 frame 与命中结果 —— 只有这样才能守住「看得见的行」与「点得中的行」
/// 出自同一份 `FFSidebarLayout`。
final class FFSidebarSwiftUITests: XCTestCase {

    // MARK: - 几何

    /// 悬浮玻璃卡：四周留 8pt 呼吸带，圆角 14pt，不贴窗口边缘。
    func testGlassCardInsetsAndRadius() {
        let layout = FFSidebarLayout.compute(size: CGSize(width: 220, height: 600),
                                            favoriteCount: 5,
                                            placeCount: 2,
                                            tagCount: 3,
                                            smartFolderCount: 1,
                                            showsDropStack: true)
        XCTAssertEqual(layout.cardFrame.minX, FFSidebarMetrics.outerInset, accuracy: 0.5)
        // G03A：垂直方向不再二次缩进 —— 顶/底边与右侧工作区卡片像素级齐平。
        XCTAssertEqual(layout.cardFrame.minY, FFSidebarMetrics.verticalInset, accuracy: 0.5)
        XCTAssertEqual(layout.cardFrame.maxX, 220 - FFSidebarMetrics.outerInset, accuracy: 0.5)
        XCTAssertEqual(layout.cardFrame.maxY, 600 - FFSidebarMetrics.verticalInset, accuracy: 0.5)
        XCTAssertEqual(FFSidebarMetrics.cardCornerRadius, 14, accuracy: 0.001,
                       "用户裁定：独立 14pt 圆角悬浮玻璃卡")
    }

    /// 四个分区标题 + 各分区行数必须与输入一致（排布不跳行、不重叠）。
    func testSectionsAndRowsMatchCounts() {
        let layout = FFSidebarLayout.compute(size: CGSize(width: 220, height: 600),
                                            favoriteCount: 5,
                                            placeCount: 2,
                                            tagCount: 3,
                                            smartFolderCount: 1,
                                            showsDropStack: true)
        XCTAssertEqual(layout.sectionHeaderFrames.count, 4)
        XCTAssertEqual(layout.favoriteFrames.count, 5)
        XCTAssertEqual(layout.placeFrames.count, 2)
        XCTAssertEqual(layout.tagFrames.count, 3)
        XCTAssertEqual(layout.smartFolderFrames.count, 1)

        // 相邻行严格不重叠（AppKit 非翻转坐标：上一行的 minY 等于下一行的 maxY）。
        let rows = layout.favoriteFrames
        for (upper, lower) in zip(rows, rows.dropFirst()) {
            XCTAssertEqual(lower.maxY, upper.minY, accuracy: 0.5, "收藏行必须首尾相接")
        }
    }

    /// Drop Stack 钉在卡片底部、不随内容滚动（拖入目标永远在同一处）。
    func testDropStackPinnedToCardBottom() {
        let tall = FFSidebarLayout.compute(size: CGSize(width: 220, height: 900),
                                          favoriteCount: 12, placeCount: 3, tagCount: 6,
                                          smartFolderCount: 2, showsDropStack: true)
        let short = FFSidebarLayout.compute(size: CGSize(width: 220, height: 900),
                                           favoriteCount: 1, placeCount: 1, tagCount: 1,
                                           smartFolderCount: 0, showsDropStack: true)
        XCTAssertEqual(tall.dropStackFrame.minY, short.dropStackFrame.minY, accuracy: 0.5,
                       "暂存篮位置只由卡片底边决定，与上方内容多少无关")
        // H05：空篮收成 38pt 紧凑单行，有项（或拖拽悬停）才展开成 74pt。
        XCTAssertEqual(tall.dropStackFrame.height, FFSidebarMetrics.dropStackCompactHeight, accuracy: 0.5,
                       "空暂存篮必须是 38pt 紧凑单行")

        let filled = FFSidebarLayout.compute(size: CGSize(width: 220, height: 900),
                                            favoriteCount: 1, placeCount: 1, tagCount: 1,
                                            smartFolderCount: 0, showsDropStack: true,
                                            dropStackCount: 3)
        XCTAssertEqual(filled.dropStackFrame.height, FFSidebarMetrics.dropStackHeight, accuracy: 0.5,
                       "有项时展开成完整 74pt（能看到前 3 条名字）")

        let hovered = FFSidebarLayout.compute(size: CGSize(width: 220, height: 900),
                                            favoriteCount: 1, placeCount: 1, tagCount: 1,
                                            smartFolderCount: 0, showsDropStack: true,
                                            dropStackCount: 0, dropStackHovered: true)
        XCTAssertEqual(hovered.dropStackFrame.height, FFSidebarMetrics.dropStackHeight, accuracy: 0.5,
                       "拖拽悬停时必须展开，否则用户没法把东西放进去")
    }

    /// 内容超出视口时可滚动，滚动位移被夹紧到 contentHeight - 视口高度。
    func testScrollOffsetClampsToContentOverflow() {
        let base = FFSidebarLayout.compute(size: CGSize(width: 220, height: 400),
                                          favoriteCount: 30, placeCount: 4, tagCount: 12,
                                          smartFolderCount: 4, showsDropStack: true,
                                          scrollOffset: 0)
        XCTAssertGreaterThan(base.contentHeight, base.contentViewport.height,
                             "30 条收藏必须超出 400pt 视口，否则这条测试没有判别力")
        XCTAssertGreaterThan(base.maxScrollOffset, 0)

        let scrolled = FFSidebarLayout.compute(size: CGSize(width: 220, height: 400),
                                              favoriteCount: 30, placeCount: 4, tagCount: 12,
                                              smartFolderCount: 4, showsDropStack: true,
                                              scrollOffset: 9999)
        XCTAssertEqual(scrolled.scrollOffset, base.maxScrollOffset, accuracy: 0.5,
                       "滚动位移必须夹在最大可滚距离上")
    }

    // MARK: - 视觉口径（用户逐条裁定）

    /// 标签色点 7pt：这是「彻底去掉实心彩底药丸」的量度锚点。
    func testTagDotIsSevenPoints() {
        XCTAssertEqual(FFSidebarMetrics.tagDotSize, 7, accuracy: 0.001)
        XCTAssertEqual(FFSidebarMetrics.rowHeight, 28, accuracy: 0.001,
                       "行高沿用既有 28pt 密度，不因换皮而变")
    }

    // MARK: - 宿主：命中与几何共用一份 layout

    /// 宿主命中：`row(at:)` 的行与 `layoutForTesting` 的矩形必须逐项对应。
    func testHostingHitTestMatchesLayoutRects() {
        let model = FFSidebarViewModel()
        model.apply(favorites: (0..<4).map { FFSidebarFavoriteRow(id: "f\($0)",
                                                          name: "收藏\($0)",
                                                          path: "/tmp/f\($0)") },
                   places: [FFSidebarPlaceRow(id: "/tmp/v", name: "卷", path: "/tmp/v")],
                   tags: (0..<3).map { FFSidebarTagRow(id: "t\($0)", name: "标签\($0)") },
                   smartFolders: [FFSidebarSmartFolderRow(id: "/tmp/s",
                                                          name: "智能",
                                                          url: URL(fileURLWithPath: "/tmp/s"))],
                   dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        host.layoutSubtreeIfNeeded()
        let layout = host.layoutForTesting
        XCTAssertEqual(layout.favoriteFrames.count, 4)

        for (index, rect) in layout.favoriteFrames.enumerated() {
            let hit = host.row(at: CGPoint(x: rect.midX, y: rect.midY))
            XCTAssertEqual(hit?.kind, .favorite, "第 \(index) 条收藏必须命中 favorite")
            XCTAssertEqual(hit?.index, index)
        }
        for (index, rect) in layout.tagFrames.enumerated() {
            let hit = host.row(at: CGPoint(x: rect.midX, y: rect.midY))
            XCTAssertEqual(hit?.kind, .tag)
            XCTAssertEqual(hit?.index, index)
        }
        // 卡片上方的呼吸带是空白（不属任何行，交回窗口拖动区）。
        XCTAssertNil(host.row(at: CGPoint(x: 4, y: 598)))
    }

    /// 段落区域判定：行是 `.panel`（点击照常响应），空白是 `.window`（拖窗口）。
    func testRegionIsPanelOnRowsAndWindowOnBlank() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [FFSidebarFavoriteRow(id: "f0", name: "收藏", path: "/tmp/f0")],
                   places: [], tags: [], smartFolders: [],
                   dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        host.layoutSubtreeIfNeeded()
        let rect = host.layoutForTesting.favoriteFrames[0]
        XCTAssertEqual(host.region(at: CGPoint(x: rect.midX, y: rect.midY)), .panel)
        XCTAssertEqual(host.region(at: CGPoint(x: 4, y: 598)), .window)
    }

    /// 滚轮只在内容超出时可滚；不超出时位移恒为 0（不吞事件）。
    func testScrollOnlyWhenContentOverflows() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [FFSidebarFavoriteRow(id: "f0", name: "收藏", path: "/tmp/f0")],
                   places: [], tags: [], smartFolders: [],
                   dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.layoutForTesting.maxScrollOffset, 0, accuracy: 0.5)
        XCTAssertEqual(host.scrollOffsetForTesting, 0, accuracy: 0.5)
    }

    // MARK: - 接线：旧视图让位、新宿主在树里

    func testSidebarViewMountsSwiftUIHostAndHidesLegacyScroller() {
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 220, height: 600))
        sidebar.layoutSubtreeIfNeeded()

        let hosts = sidebar.subviews.compactMap { $0 as? FFSidebarHostingView }
        XCTAssertEqual(hosts.count, 1, "侧栏必须且只能挂一个 SwiftUI 宿主")
        XCTAssertFalse(hosts[0].isHidden)
        XCTAssertTrue(sidebar.sidebarContentVisibleForTesting,
                      "SwiftUI 宿主在屏即为内容可见")

        // 旧滚动区与旧暂存篮必须让位（对象仍在，逻辑与测试钩子不受影响）。
        let scrollViews = sidebar.subviews.compactMap { $0 as? NSScrollView }
        XCTAssertTrue(scrollViews.allSatisfy { $0.isHidden },
                      "旧 AppKit 滚动区必须隐藏（否则会盖住 SwiftUI 卡）")
        XCTAssertTrue(sidebar.dropStackView.isHidden, "旧 Drop Stack 视图必须隐藏")
    }

    // MARK: - G03A（2026-11-29 P0 紧急阻塞）· 点击失效根因

    /// 侧栏**完全点不动**的根因不是 hitTest，而是区域声明：
    /// `FFRegionResolver.region(of:)` 只读 `aware.ffRegion`、从不调用 `region(at:)`，
    /// 而宿主声明 `.window` → 决策表给 `dragWindow` → `FFPaneDragController` 调
    /// `window.performDrag(with:)` 进入模态拖动循环，行的 mouseDown/mouseUp 一次都没被调用。
    ///
    /// 判别性：把 ffRegion 改回 `.window`，第一条断言立刻失败；把 hitTest 改回
    /// 「非行返回 nil」，第二条断言立刻失败（分区头 + 钮被下层旧 SidebarView 吃掉）。
    func testSidebarHostingViewResolvesToPanelRegionAndAllowsHeaderPlusButtonHitTest() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [FFSidebarFavoriteRow(id: "f0", name: "收藏", path: "/tmp/f0")],
                    places: [], tags: [], smartFolders: [],
                    dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 600)
        host.layoutSubtreeIfNeeded()

        // ① 区域声明必须是 .panel：.window 会被窗口级拖动控制器劫持。
        XCTAssertEqual(host.ffRegion, .panel,
                       "侧栏宿主必须声明 panel 区，否则点击被拖窗口逻辑吞掉")
        // 解析器读的就是这一条，等价断言一次，锁住「解析器只读 ffRegion」这条真源。
        XCTAssertEqual(FFInteractionPolicy.intent(region: host.ffRegion,
                                                  state: FFInteractionState()),
                       .pressFeedback,
                       "panel 区必须翻译成按压反馈（放行事件、不产生拖动）")

        // ② 非行区域（分区标题带、卡片呼吸带）必须能落到子视图，不再是 nil。
        //    nil 会让命中穿到宿主下方的旧 SidebarView，+ 新建钮就永远点不到。
        let headerRect = try? XCTUnwrap(host.layoutForTesting.sectionHeaderFrames.first)
        if let headerRect {
            let point = CGPoint(x: headerRect.midX, y: headerRect.midY)
            let hit = host.hitTest(point)
            XCTAssertNotNil(hit,
                            "分区标题带不得返回 nil —— nil 会让命中穿到下层旧 SidebarView，+ 钮点不到")
            // 命中必须留在宿主子树内（host 自己或它的 NSHostingView）：出了子树就说明
            // 事件被旧 AppKit 侧栏接走，SwiftUI 按钮同样收不到。
            var node = hit
            var insideHost = false
            while let current = node {
                if current === host { insideHost = true; break }
                node = current.superview
            }
            XCTAssertTrue(insideHost, "分区标题带的命中必须留在宿主子树内")
        }

        // ③ 行区域仍由宿主自己吃（点行要跳到目录，不能被 SwiftUI 吞掉）。
        let rowRect = host.layoutForTesting.favoriteFrames[0]
        XCTAssertTrue(host.hitTest(CGPoint(x: rowRect.midX, y: rowRect.midY)) === host,
                      "行命中必须回到宿主，行点击/按压/拖放都靠它")
    }

    // MARK: - G03A · 侧栏与工作区卡片等高

    /// 真机缺陷：`mainSplitView` 已把侧栏与右侧双栏卡片放在「顶 +8 / 底 −12」的外沿上，
    /// 悬浮卡内部又各缩 8pt，侧栏于是比右侧卡片**上下各矮 8pt**（合计 16pt）。
    /// 本用例钉住「侧栏卡外框 = 宿主 bounds」，即不再有二次缩进。
    func testSidebarVerticalBoundsAlignWithWorkspaceCardBounds() {
        let height: CGFloat = 800
        let layout = FFSidebarLayout.compute(size: CGSize(width: 220, height: height),
                                            favoriteCount: 4, placeCount: 2,
                                            tagCount: 3, smartFolderCount: 1,
                                            showsDropStack: true)
        XCTAssertEqual(FFSidebarMetrics.verticalInset, 0, accuracy: 0.001,
                       "垂直方向不得二次缩进（真机缺陷：侧栏比右侧卡片矮 16pt）")
        XCTAssertEqual(layout.cardFrame.minY, 0, accuracy: 0.5,
                       "卡片底边必须贴宿主底边")
        XCTAssertEqual(layout.cardFrame.maxY, height, accuracy: 0.5,
                       "卡片顶边必须贴宿主顶边 —— 与右侧工作区卡片同一外沿")
        XCTAssertEqual(layout.cardFrame.height, height, accuracy: 0.5)
        // Plan 10C-R2 · T1：`outerInset` 8 → 0，侧栏玻璃**铺满侧栏列**；
        // 12pt（窗口左沿↔侧栏）与 10pt（侧栏↔首卡）改由窗口层与舞台 leading 承担，
        // 不再由侧栏自身二次缩进（否则左 8 + 右 8 会让四条缝变成 8/10/10/8 而非 12/10/10/12）。
        XCTAssertEqual(layout.cardFrame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(layout.cardFrame.maxX, 220, accuracy: 0.5)
    }

    // MARK: - H05 · 卷符号判据 + 收藏行间插入

    /// H05 必写：外置卷**子目录**必须回落到文件夹图标，只有卷根才配盘符号。
    ///
    /// 真机缺陷：`/Volumes/Iris-Data/文件管理系统` 这类工作目录被画成一块外置硬盘，
    /// 侧栏里「硬盘图标挂在某个文件夹上」，用户分不清哪个是卷、哪个是目录。
    func testSidebarExternalVolumeSubfolderUsesFolderIconNotDriveIcon() {
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: false,
                                               path: "/Volumes/Iris-Data/文件管理系统"),
            "folder",
            "外置卷里的普通子目录必须是文件夹图标")
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: false,
                                               path: "/Volumes/Iris-Data"),
            "externaldrive",
            "外置卷根仍是硬盘图标")
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: false, path: "/"),
            "internaldrive",
            "启动盘根是内置硬盘图标")
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: false,
                                               path: "/Users/x/Documents"),
            "folder",
            "主目录下的普通目录是文件夹图标")
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: true, isNetwork: true,
                                               path: "/Volumes/Iris-Data/文件管理系统"),
            "folder",
            "网络卷里的子目录同样回落文件夹（盘符号只给卷根）")
        XCTAssertEqual(
            FFSidebarSwiftUIView.unifiedSymbol(isDirectory: false, isNetwork: false,
                                               path: "/Users/x/a.txt"),
            "doc",
            "文件永远是文档图标")
    }

    /// H05 必写：落在收藏区**行间插入带**上，必须给出「插到第几位」而不是命中某一行。
    ///
    /// 判据：行高 28pt、插入带半高 4pt —— 接缝两侧各 4pt 算插入，行中央 20pt 仍算「拖到行上」。
    func testFavoritesInsertionBandResolvesChildIndex() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "f1", name: "桌面", path: "/Users/x/Desktop"),
            FFSidebarFavoriteRow(id: "f2", name: "文档", path: "/Users/x/Documents"),
            FFSidebarFavoriteRow(id: "f3", name: "下载", path: "/Users/x/Downloads"),
        ], places: [], tags: [], smartFolders: [],
           dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 700)
        host.layoutSubtreeIfNeeded()

        let frames = host.layoutForTesting.favoriteFrames
        XCTAssertEqual(frames.count, 3)

        // 首行上边缘再往上一点 = 插到最前面（childIndex 0）。
        let aboveFirst = CGPoint(x: frames[0].midX, y: frames[0].maxY)
        XCTAssertEqual(host.favoriteInsertionIndexAtForTesting(aboveFirst), 0,
                       "首行上沿是「插入到第 0 位」")

        // 第 2 行上边缘 = 插到下标 1 之前（childIndex 1）。
        let seam = CGPoint(x: frames[1].midX, y: frames[1].maxY)
        XCTAssertEqual(host.favoriteInsertionIndexAtForTesting(seam), 1,
                       "第 2 行上沿是「插入到第 1 位」")

        // 行中央不算插入 —— 那必须是「拖到该行 = 移动/复制到该目录」。
        let middle = CGPoint(x: frames[1].midX, y: frames[1].midY)
        XCTAssertNil(host.favoriteInsertionIndexAtForTesting(middle),
                     "行中央不得命中插入带，否则行命中永远抢不到")

        // 卡片外（远离任何收藏行）同样不命中。
        XCTAssertNil(host.favoriteInsertionIndexAtForTesting(CGPoint(x: 10, y: 4)),
                     "空白处不得命中插入带")
    }

    // MARK: - N00（2026-12-02）主窗焦点 → 侧栏高亮 / 失效收藏拒收

    /// N00 必写：主窗把焦点目录交给侧栏后，侧栏高亮必须落在**真实存在的行**上。
    ///
    /// 真机缺陷：切焦点到右卡（桌面）后侧栏仍亮着上一张卡的目录。
    /// 根因是 `setSelectedPath` 只有「点侧栏」三个调用点，主窗导航从不回写。
    func testSidebarFocusSyncHighlightsExistingRowAndClearsOutside() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "f1", name: "桌面", path: "/Users/x/Desktop"),
        ], places: [
            FFSidebarPlaceRow(id: "p1", name: "Iris", path: "/"),
        ], tags: [], smartFolders: [], dropStackCount: 0, dropStackNames: [],
           showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 700)
        host.layoutSubtreeIfNeeded()

        // 命中收藏行：高亮该行原始 path。
        host.syncFocusPath("/Users/x/Desktop")
        XCTAssertEqual(model.selectedPath, "/Users/x/Desktop",
                       "焦点目录命中收藏行时必须高亮该行")

        // 末尾斜杠必须被规范化后仍能命中（否则真机上是「高亮突然丢了」）。
        host.syncFocusPath("/Users/x/Desktop/")
        XCTAssertEqual(model.selectedPath, "/Users/x/Desktop",
                       "带尾斜杠的同一目录必须仍命中")

        // 命中位置行。
        host.syncFocusPath("/")
        XCTAssertEqual(model.selectedPath, "/",
                       "根目录命中位置行")

        // 不在侧栏任何一行 → 整体清空，绝不硬塞一个不存在的行。
        host.syncFocusPath("/Users/x/Desktop/subdir")
        XCTAssertNil(model.selectedPath,
                     "焦点目录不在收藏/位置/智能文件夹时清空高亮（与访达一致）")

        // nil 同样清空。
        host.syncFocusPath(nil)
        XCTAssertNil(model.selectedPath)
    }

    /// N00 必写：失效收藏（卷没挂 / 目录被删）必须拒收拖放，且不给高亮框。
    ///
    /// 判据走 `resolveDropTarget(at:)`（悬停高亮与松手分发共用同一份判定），
    /// 不伪造 `NSDraggingInfo` —— 离屏单测造不出那个对象。
    func testMissingFavoriteRejectsDropAndShowsNoHighlight() {
        let model = FFSidebarViewModel()
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "ok", name: "桌面", path: "/Users/x/Desktop"),
            FFSidebarFavoriteRow(id: "gone", name: "断链卷", path: "/Volumes/Gone",
                                 isMissing: true),
        ], places: [], tags: [], smartFolders: [], dropStackCount: 0, dropStackNames: [],
           showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 700)
        host.layoutSubtreeIfNeeded()

        let frames = host.layoutForTesting.favoriteFrames
        XCTAssertEqual(frames.count, 2, "失效收藏仍占一行（灰显保留）")

        // 正常收藏行：收，并亮落点框。
        let okPoint = CGPoint(x: frames[0].midX, y: frames[0].midY)
        XCTAssertEqual(host.resolveDropTarget(at: okPoint), .copy,
                       "有效收藏行必须接收拖放")
        XCTAssertEqual(model.dropTargetRowID, "/Users/x/Desktop",
                       "有效收藏行必须亮落点高亮")

        // 失效收藏行：拒收，且不留高亮。
        let gonePoint = CGPoint(x: frames[1].midX, y: frames[1].midY)
        XCTAssertEqual(host.resolveDropTarget(at: gonePoint), [],
                       "失效收藏行必须拒收（返回空操作）")
        XCTAssertNil(model.dropTargetRowID,
                     "失效收藏行不得亮落点高亮（否则用户以为能放进去）")
    }
}

extension FFSidebarSwiftUITests {
    func testInlineBasketKeepsBottomAndNavigationSeparate() {
        let model = FFSidebarViewModel()
        let names = (1...12).map { "海岸-\($0).jpg" }
        model.apply(favorites: [FFSidebarFavoriteRow(id: "f", name: "文稿", path: "/tmp/docs")],
                    places: [], tags: [], smartFolders: [], dropStackCount: 12,
                    dropStackNames: names, showsToolPage: false)
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 480)
        host.layoutSubtreeIfNeeded()
        host.refresh()
        let closed = host.layoutForTesting.dropStackFrame
        XCTAssertTrue(host.hitTest(CGPoint(x: closed.midX, y: closed.midY)) === host)
        model.basketExpanded = true
        host.refresh()
        let open = host.layoutForTesting.dropStackFrame
        XCTAssertEqual(open.height, 240)
        XCTAssertEqual(open.minY, closed.minY)
        XCTAssertGreaterThanOrEqual(host.layoutForTesting.contentViewport.minY, open.maxY)
        let center = CGPoint(x: open.midX, y: open.midY)
        XCTAssertEqual(host.row(at: center)?.kind, .dropStack)
        XCTAssertFalse(host.hitTest(center) === host)
        model.basketHeight = 1000
        host.refresh()
        XCTAssertGreaterThan(host.layoutForTesting.dropStackFrame.height, open.height)
        XCTAssertLessThan(host.layoutForTesting.dropStackFrame.height, 360)
        model.basketHeight = nil
        model.apply(favorites: [], places: [], tags: [], smartFolders: [], dropStackCount: 1,
                    dropStackNames: ["一项"], showsToolPage: false)
        host.refresh()
        XCTAssertEqual(host.layoutForTesting.dropStackFrame.height, 174)
        model.apply(favorites: [], places: [], tags: [], smartFolders: [], dropStackCount: 0,
                    dropStackNames: [], showsToolPage: false)
        host.refresh()
        XCTAssertFalse(model.basketExpanded)
        XCTAssertEqual(host.layoutForTesting.dropStackFrame.height, FFSidebarMetrics.dropStackCompactHeight)
    }

    func testInlineBasketSameNameMovesOnlyRequestedPath() {
        let a = FFDropStackItem(path: "/tmp/first/report.txt")
        let b = FFDropStackItem(path: "/tmp/second/report.txt")
        let store = FFDropStackStore(items: [a,b])
        let result = store.flushSingle(path: b.path, into: "/tmp/out", mover: { _, _ in nil },
                                      fileExists: { _ in false }, sourceMatches: { _ in true })
        XCTAssertEqual(result.pairs.map { $0.src }, [b.path])
        XCTAssertEqual(store.items.map { $0.path }, [a.path])
    }
}

extension FFSidebarSwiftUITests {
    @MainActor func testInlineBasketPreviewWithoutPopover() throws {
        let model = FFSidebarViewModel()
        let host = FFSidebarHostingView(model: model)
        let window = NSWindow(contentRect: NSRect(x: 60, y: 80, width: 180, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        let preview = FFDropStackHoverPreviewController()
        defer { preview.dismissImmediately(); window.close() }
        XCTAssertTrue(model.basketAnchor === host)
        let path = FileManager.default.temporaryDirectory.path
        preview.scheduleShow(path: path, anchor: model.basketAnchor)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(preview.panel)
        window.orderBack(nil)
        preview.scheduleShow(path: path, anchor: model.basketAnchor)
        XCTAssertNil(preview.panel)
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        let panel = try XCTUnwrap(preview.panel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
        preview.cancelOrDismiss()
        XCTAssertFalse(panel.isVisible)
        preview.scheduleShow(path: path, anchor: host)
        preview.cancelOrDismiss()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertNil(preview.panel)
    }

    @MainActor func testBasketFolderArtwork() throws {
        guard #available(macOS 26, *) else { throw XCTSkip() }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["旅行手册", "项目资料", "归档"]
        let files = names.map { root.appendingPathComponent($0) }
        for url in files {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data([65]).write(to: url.appendingPathComponent("demo.txt"))
        }
        try FFFolderCustomization.apply(.color("橙色", .orange), to: files[0])
        try FFFolderCustomization.apply(.emoji("😊"), to: files[0])
        for width in [262] {
            let model = FFSidebarViewModel()
            model.apply(favorites: [FFSidebarFavoriteRow(id: "demo", name: "文稿", path: "/tmp/docs")],
                        places: [], tags: [], smartFolders: [], dropStackCount: names.count,
                        dropStackNames: names, dropStackPaths: files.map(\.path), showsToolPage: false)
            let host = FFSidebarHostingView(model: model)
            let frame = NSRect(x: 0, y: 0, width: width, height: 520)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            host.frame = frame
            host.refresh()
            host.layoutSubtreeIfNeeded()
            window.setFrameOrigin(NSPoint(x: -16000, y: -16000))
            window.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            do {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let capture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
                capture.name = "BasketFolders"
                capture.lifetime = .keepAlways
                add(capture)
            }
        }
    }

    @MainActor func testInlineBasketRendersAtNarrowAndRegularWidths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["海岸日记.png", "项目计划.txt", "晚霞记录.txt", "设计说明.txt"]
        let files = names.map { root.appendingPathComponent($0) }
        for url in files { try Data("sample".utf8).write(to: url) }
        let cover = NSImage(size: NSSize(width: 180, height: 120))
        cover.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 180, height: 120).fill()
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: NSRect(x: 118, y: 72, width: 34, height: 34)).fill()
        cover.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(cover.tiffRepresentation)))
        try XCTUnwrap(png.representation(using: .png, properties: [:])).write(to: files[0])
        for width in [180, 262] {
            let model = FFSidebarViewModel()
            model.apply(favorites: [FFSidebarFavoriteRow(id: "demo", name: "文稿", path: "/tmp/docs")],
                        places: [], tags: [], smartFolders: [], dropStackCount: names.count,
                        dropStackNames: names, dropStackPaths: files.map(\.path), showsToolPage: false)
            let host = FFSidebarHostingView(model: model)
            let frame = NSRect(x: 0, y: 0, width: width, height: 520)
            let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            host.frame = frame
            host.refresh()
            host.layoutSubtreeIfNeeded()
            window.setFrameOrigin(NSPoint(x: -16000, y: -16000))
            window.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if width == 262 {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let capture = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
                capture.name = "BasketClosed"
                capture.lifetime = .keepAlways
                add(capture)
            }
            for expanded in [true, false, true] {
                model.basketExpanded = expanded
                host.refresh()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            }
            host.layoutSubtreeIfNeeded()
            let rect = host.layoutForTesting.dropStackFrame
            XCTAssertEqual(rect.height, 258)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let image = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = "InlineBasket-\(width)"
            attachment.lifetime = .keepAlways
            add(attachment)
            // Check the filename band, excluding icons, zebra stripes and trailing labels.
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: image))
            let scale = CGFloat(pixels.pixelsWide) / CGFloat(width)
            for row in names.indices {
                let center = 314 + row * 33
                var levels: [CGFloat] = []
                for y in (center - 6)...(center + 6) {
                    for x in 56...112 {
                        if let color = pixels.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale))?.usingColorSpace(.deviceRGB) {
                            levels.append(color.brightnessComponent)
                        }
                    }
                }
                XCTAssertGreaterThan((levels.max() ?? 0) - (levels.min() ?? 0), 0.2, "Blank filename at width \(width), row \(row)")
            }
        }
    }
}
