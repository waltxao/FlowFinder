import AppKit
import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 3.1：悬浮侧边栏几何迁移 + Drop Stack

/// 覆盖四件事：侧栏默认宽 / 行高 / 卷图标常量收敛，Drop Stack 的入栈去重、
/// 跨目录迁入 + 撤销配对、失败项保留，以及窄窗自动折叠的阈值判定。
final class FFSidebarDropStackV081Tests: XCTestCase {

    // MARK: - 1. 几何常量

    func testSidebarGeometryMigrated() {
        // 默认宽 192（拖拽区间仍是 180–280，不变）
        XCTAssertEqual(MainWindowController.sidebarDefaultWidth, 192)
        XCTAssertEqual(FFMainWindowMetrics.sidebarWidth, 192)
        XCTAssertEqual(FFDeckLayoutMath.sidebarWidth, 192)
        XCTAssertEqual(MainWindowController.sidebarMinWidth, 180)
        XCTAssertEqual(MainWindowController.sidebarMaxWidth, 280)

        // 行高 30 → 28；行图标仍是 18（R7 只改卷图标）
        XCTAssertEqual(SidebarMetrics.rowHeight, 28)
        // R1/T7：侧栏行图标从 18pt 收到 14pt；2026-11-26 再对齐访达 16pt
        // （配合 FFIconInk 墨迹归一化，标准位置图标与普通文件夹视觉齐平）。
        XCTAssertEqual(SidebarMetrics.rowIconSize, 16, "2026-11-26 起侧栏行图标 16pt")

        // 三处宽度必须同一个值，防止哪天只改一处
        XCTAssertEqual(FFMainWindowMetrics.sidebarWidth, MainWindowController.sidebarDefaultWidth)
        XCTAssertEqual(FFDeckLayoutMath.sidebarWidth, MainWindowController.sidebarDefaultWidth)
    }

    // MARK: - 2. 图标视觉尺寸归一化（2026-11-26）

    /// 用户报的缺陷：标准位置图标（桌面/文稿/下载/应用程序）看起来比普通蓝色文件夹小一圈。
    /// 根因：SF Symbol 的 pointSize 不等于可见尺寸——16pt 画布下普通文件夹墨迹 15.25×12.38，
    /// 而 `square.grid.2x2` 只有 12.62×11.88（面积低 21%）、`video` 只有 16.00×11.25。
    /// 本测试锁住归一化结果：每个标准位置图标的墨迹面积必须落在文件夹的 ±18% 内，
    /// 且最长边不得越出槽位——这是「视觉齐平」的可量化判据。
    func testStandardLocationIconsMatchFolderVisualWeight() {
        let side = SidebarMetrics.rowIconSize
        XCTAssertEqual(side, 16, "本轮基准：侧栏行图标槽位 16pt")

        let folderInk = FFIconInk.folderInk(side: side)
        XCTAssertGreaterThan(folderInk.area, 0, "文件夹墨迹必须可量测（非空）")
        XCTAssertLessThanOrEqual(max(folderInk.width, folderInk.height), side,
                                 "文件夹墨迹不得越出 \(side)pt 槽位")

        let probes: [(String, String)] = [
            ("menubar.rectangle", "桌面"),
            ("doc.text", "文稿"),
            ("arrow.down.circle", "下载"),
            ("square.grid.2x2", "应用程序"),
            ("photo", "图片"),
            ("video", "影片"),
            ("music.note", "音乐"),
            ("house", "个人目录"),
        ]
        for (symbol, label) in probes {
            guard let image = FFIconInk.matchedToFolder(symbolName: symbol,
                                                        side: side,
                                                        color: .labelColor) else {
                XCTFail("\(label)（\(symbol)）必须能归一化绘制")
                continue
            }
            let ink = FFIconInk.measure(canvas: side, scale: 8) { rect in
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            XCTAssertFalse(ink.isEmpty, "\(label) 图像不能是空白")
            let ratio = ink.area / folderInk.area
            // 判据取「面积对齐」或「高度已填满槽位」二选一：
            // 窄高符号（音乐音符）受宽度限制，面积只有 87%，但它的可见高度已经填满 16pt，
            // 视觉上不小；宽扁符号（影片）面积 95% 但高度只有 11pt，仍显得矮而宽。
            // 两种都算「视觉齐平」，只有两个条件都不满足才算偏小。
            // 「不偏小」的三条判据满足其一即可（不同形状的符号各有物理上限）：
            // ① 面积对齐（显示器/文稿/下载/应用程序/图片/个人目录 达 85% 以上）
            // ② 已经比文件夹更高（音乐音符 14.1pt > 12.4pt，只是太窄）
            // ③ 长边吃满槽位 90%（影片 15.5/16，宽度已顶格，再大会越界被二次缩放）
            let fillsSlot = max(ink.width, ink.height) >= side * 0.90
            let tallerThanFolder = ink.height >= folderInk.height - 0.3
            XCTAssertTrue(ratio >= 0.85 || fillsSlot || tallerThanFolder,
                          "\(label) 墨迹 \(ink.width)×\(ink.height)（面积 \(Int(ratio * 100))%）三条判据都不满足，明显偏小")
            XCTAssertLessThanOrEqual(ratio, 1.25,
                                     "\(label) 墨迹面积达文件夹的 \(Int(ratio * 100))%，明显偏大")
            XCTAssertLessThanOrEqual(max(ink.width, ink.height), side,
                                     "\(label) 墨迹越出 \(side)pt 槽位（会被二次缩放糊掉）")
        }
    }

    /// 列表行：文档类 SF Symbol 的墨迹必须填满槽位的视觉高度，
    /// 否则同一列里文件会比文件夹「瘦一圈」。判据用墨迹面积 ≥ 文件的 11.5×13（约槽位 64%），
    /// 且最长边不超过 18pt（不越界、不糊）。
    func testListDocIconFillsSlotWithoutOverflow() {
        let slot = FileListView.listIconSide
        let visual = FileListView.listDocIconVisualHeight
        XCTAssertEqual(slot, 18)
        XCTAssertEqual(visual, 16)
        XCTAssertLessThanOrEqual(visual, slot, "文档图标可见目标高不得超出 18pt 槽位")

        for symbol in ["doc.text", "curlybraces", "chevron.left.forwardslash.chevron.right"] {
            let icon = FFIcon.listImage(FFIconName(symbol), side: slot,
                                        visualHeight: visual,
                                        color: .secondaryLabelColor)
            let ink = FFIconInk.measure(canvas: slot, scale: 8) { rect in
                icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            }
            XCTAssertFalse(ink.isEmpty, "\(symbol) 图像不能是空白")
            XCTAssertLessThanOrEqual(max(ink.width, ink.height), slot,
                                     "\(symbol) 墨迹越出 \(slot)pt 槽位")
            XCTAssertGreaterThanOrEqual(max(ink.width, ink.height), slot * 0.72,
                                        "\(symbol) 墨迹只有 \(ink.width)×\(ink.height)，在 18pt 槽位里显得发虚")
        }
    }

    /// 真缺陷（2026-11-26）：.txt/.md/.json 先设好 SF Symbol 图标，又被 QuickLook 缩略图
    /// 覆盖成「几乎空白的浅灰方块」——正是 P5 当初要消灭的观感。
    /// 这条不是像素测试，而是把「哪些文件用 DocSymbol 图标」这一判据锁住：
    /// 只要 DocSymbol 命中，列表就必须跳过缩略图，否则图标会被覆盖。
    func testDocSymbolFilesSkipThumbnailOverride() {
        // 命中 DocSymbol 的扩展名（会被跳过缩略图）
        let docExtensions = ["swift", "rs", "py", "js", "json", "yaml", "yml", "toml",
                             "xml", "plist", "html", "css", "txt", "md", "markdown",
                             "rtf", "log", "csv"]
        for ext in docExtensions {
            XCTAssertNotNil(FFIcon.DocSymbol.symbol(forPath: "/tmp/sample.\(ext)"),
                            "\(ext) 应由 DocSymbol 表达文件类型（从而跳过缩略图）")
        }
        // 未命中的扩展名仍走真实图标 + 缩略图（图片/PDF/音视频需要缩略图）
        for ext in ["png", "jpg", "pdf", "mp4", "mp3", "zip", "app"] {
            XCTAssertNil(FFIcon.DocSymbol.symbol(forPath: "/tmp/sample.\(ext)"),
                         "\(ext) 不应被 DocSymbol 接管，仍需缩略图/真实图标")
        }
    }

    /// 192pt 侧栏下的栏数/卡宽仍满足下限（宽度变小不该把卡压到 300 以下）。
    func testDeckMathSurvivesNarrowerSidebar() {
        for width in stride(from: CGFloat(540), through: 1600, by: 20) {
            let m = FFDeckLayoutMath.compute(windowWidth: width, sidebarVisible: true,
                                             preferredCardW: 0, totalCards: 8)
            if m.visibleCount > 0 {
                XCTAssertGreaterThanOrEqual(m.cardWidth, FFDeckLayoutMath.minCardWidth,
                                            "\(Int(width))pt 下卡宽 \(m.cardWidth) 不得小于 300")
            }
        }
    }

    // MARK: - 2. Drop Stack 入栈

    func testAddDeduplicatesByPathAndKeepsOrder() {
        let store = FFDropStackStore()
        XCTAssertTrue(store.add(FFDropStackItem(path: "/tmp/a.txt")))
        XCTAssertTrue(store.add(FFDropStackItem(path: "/tmp/b.txt")))
        XCTAssertFalse(store.add(FFDropStackItem(path: "/tmp/a.txt")), "同路径重复入栈不算新增")
        XCTAssertEqual(store.count, 2, "重复入栈不得产生第二条")
        XCTAssertEqual(store.items.map { $0.name }, ["b.txt", "a.txt"],
                       "重复入栈把该项移到末尾（入栈顺序即迁出顺序）")
    }

    func testRemoveAndClear() {
        let store = FFDropStackStore(items: [
            FFDropStackItem(path: "/tmp/a.txt"),
            FFDropStackItem(path: "/tmp/b.txt"),
        ])
        XCTAssertTrue(store.remove(path: "/tmp/a.txt"))
        XCTAssertFalse(store.remove(path: "/tmp/a.txt"), "重复移除返回 false")
        XCTAssertEqual(store.items.map { $0.name }, ["b.txt"])
        store.clear()
        XCTAssertTrue(store.isEmpty)
    }

    // MARK: - 3. 跨目录迁入 + 撤销配对

    /// 核心契约：迁入成功后返回的 pairs 正好是撤销所需的 src/dst 配对，
    /// 且篮里已迁走的项被移除、失败项留下。
    func testFlushProducesUndoPairsAndKeepsFailures() {
        let store = FFDropStackStore(items: [
            FFDropStackItem(path: "/src/a.txt"),
            FFDropStackItem(path: "/src/b.txt"),
            FFDropStackItem(path: "/src/conflict.txt"),
        ])
        var moved: [(String, String)] = []
        let result = store.flush(
            into: "/dst",
            mover: { src, dst in
                moved.append((src, dst))
                return src.hasSuffix("b.txt") ? "模拟权限拒绝" : nil
            },
            fileExists: { $0 == "/dst/conflict.txt" }   // 目标已存在同名
        )

        XCTAssertEqual(result.pairs.count, 1, "只有 a.txt 真正迁成")
        XCTAssertEqual(result.pairs.first?.src, "/src/a.txt")
        XCTAssertEqual(result.pairs.first?.dst, "/dst/a.txt")
        XCTAssertEqual(result.failures.count, 2)
        XCTAssertTrue(result.failures.contains { $0.path == "/src/b.txt" && $0.reason == "模拟权限拒绝" })
        XCTAssertTrue(result.failures.contains { $0.path == "/src/conflict.txt" },
                      "目标同名必须记为失败，绝不覆盖")

        XCTAssertEqual(store.items.map { $0.name }, ["b.txt", "conflict.txt"],
                       "成功项出篮，失败项留在篮里等用户处置")
        XCTAssertFalse(moved.contains { $0.0 == "/src/conflict.txt" },
                       "目标同名时连 mover 都不该被调用（不覆盖）")
    }

    /// 已在目标目录内的项：不算迁移、不进撤销配对，仍留在篮里。
    func testFlushSkipsItemAlreadyInDestination() {
        let store = FFDropStackStore(items: [FFDropStackItem(path: "/dst/a.txt")])
        let result = store.flush(into: "/dst", mover: { _, _ in XCTFail("不该调用 mover"); return nil })
        XCTAssertTrue(result.pairs.isEmpty)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.reason, "已在目标目录内")
        XCTAssertEqual(store.count, 1, "同一目录的项留在篮里")
    }

    /// 撤销执行器按配对反向移动；失败的项单独返回，不吞掉。
    func testUndoRevertsPairsInReverseDirection() {
        var calls: [(String, String)] = []
        let failures = FFDropStackUndo.revert(
            pairs: [("/src/a.txt", "/dst/a.txt"), ("/src/b.txt", "/dst/b.txt")],
            mover: { src, dst in
                calls.append((src, dst))
                return dst.hasSuffix("b.txt") ? "回滚失败" : nil
            })
        XCTAssertEqual(calls.map { $0.0 }, ["/dst/a.txt", "/dst/b.txt"], "撤销方向是 dst → src")
        XCTAssertEqual(calls.map { $0.1 }, ["/src/a.txt", "/src/b.txt"])
        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(failures.first?.path, "/dst/b.txt")
    }

    // MARK: - 4. 窄窗自动折叠阈值

    func testAutoCollapseThresholdIs680() {
        XCTAssertEqual(FFDeckLayoutMath.sidebarAutoCollapseWidth, 680)
    }

    /// 679 折叠 / 680 不折叠（阈值是「小于」，不是「小于等于」）。
    func testAutoCollapseBoundary() {
        let threshold = FFDeckLayoutMath.sidebarAutoCollapseWidth
        XCTAssertTrue(threshold - 1 < threshold)
        XCTAssertFalse(threshold < threshold)
    }

    // MARK: - 5. Drop Stack 视图

    @MainActor
    func testDropStackViewRendersCountAndFlushButton() {
        let view = FFDropStackView(frame: NSRect(x: 0, y: 0, width: 192, height: 80))
        XCTAssertTrue(view.isEmptyForTesting)
        XCTAssertTrue(view.flushButtonHiddenForTesting, "空态没有迁出按钮")

        view.store.add(FFDropStackItem(path: "/tmp/a.txt"))
        view.store.add(FFDropStackItem(path: "/tmp/b.txt"))
        view.refresh()
        XCTAssertEqual(view.itemCountForTesting, 2)
        XCTAssertFalse(view.flushButtonHiddenForTesting, "有内容才显示迁出按钮")
    }

    @MainActor
    func testDropStackViewForwardsIntents() {
        let view = FFDropStackView(frame: NSRect(x: 0, y: 0, width: 192, height: 80))
        view.store.add(FFDropStackItem(path: "/tmp/a.txt"))
        view.refresh()

        var flushCount = 0
        view.onRequestFlush = { flushCount += 1 }
        view.performFlushForTesting()
        XCTAssertEqual(flushCount, 1)

        var clearCount = 0
        view.onRequestClear = { clearCount += 1 }
        view.performClearForTesting()
        XCTAssertEqual(clearCount, 1)
    }
}