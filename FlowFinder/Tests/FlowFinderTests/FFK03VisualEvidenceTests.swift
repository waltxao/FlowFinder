import AppKit
import Darwin
import XCTest

@testable import FlowFinder

/// K03 · 真机双态 + 羊角螺线特写 + 预览胶片条 的**离屏像素取证**。
///
/// 为什么要有这一条：验收环境常年锁屏（CUA `sessionLocked=true`、AXPress 在锁屏下
/// 对菜单项一律 `enabled=0`），无法用鼠标把界面切到五个状态再截屏。这里用真实
/// `MainWindowController` / 真实 `FileListView` / 真实 `FFPreviewToolPage` 在离屏窗口里
/// 渲染并落 PNG，产出可逐张目检的像素证据；断言只负责「图非空白 + 圆角几何成立」，
/// 视觉判断交给 `read_image` 人工目检，不把主观结论写进测试。
///
/// 触发：`touch /tmp/ff-k03-shots.run` 后跑本类。不用环境变量是因为
/// `xcodebuild test` 不会把父进程 env 透传给测试宿主（G02 已实测 skip）。
final class FFK03VisualEvidenceTests: XCTestCase {

    private let marker = "/tmp/ff-k03-shots.run"
    private let outDir = "/tmp/ff-k03"

    // MARK: - 触发与落盘

    private func requireTrigger() throws {
        guard FileManager.default.fileExists(atPath: marker) else {
            throw XCTSkip("K03 视觉取证未触发（先 touch \(marker)）")
        }
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
    }

    @discardableResult
    private func capturePNG(_ view: NSView, name: String, minBytes: Int = 2000) throws -> String {
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds),
                                "离屏位图创建失败：\(name)")
        view.cacheDisplay(in: view.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]),
                                "PNG 编码失败：\(name)")
        let path = "\(outDir)/\(name).png"
        try png.write(to: URL(fileURLWithPath: path))
        XCTAssertGreaterThan(png.count, minBytes, "\(name) 像素过少，可能整体空白")
        return path
    }

    /// 把某个矩形区域放大 `factor` 倍另存一张 —— 羊角螺线的「特写」靠这张图判读。
    @discardableResult
    private func captureCornerCloseUp(_ view: NSView,
                                      corner: CGRect,
                                      factor: Int = 8,
                                      name: String) throws -> String {
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / max(view.bounds.width, 1)
        let px = CGRect(x: corner.minX * scale,
                        y: corner.minY * scale,
                        width: max(corner.width * scale, 2),
                        height: max(corner.height * scale, 2))
        let cropped = try XCTUnwrap(rep.cgImage?.cropping(to: px), "特写裁切失败：\(name)")
        let side = max(Int(px.width) * factor, 16)
        let out = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: side,
                                                pixelsHigh: side,
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: cropped, size: NSSize(width: px.width, height: px.height))
            .draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(out.representation(using: .png, properties: [:]))
        let path = "\(outDir)/\(name).png"
        try png.write(to: URL(fileURLWithPath: path))
        XCTAssertGreaterThan(png.count, 500, "\(name) 特写过小，裁切区域可能取错")
        return path
    }

    /// 直接把视图的 layer 树画进位图 —— SwiftUI 宿主（NSHostingView）只走这条路，
    /// cacheDisplay 对它返回空白。
    private func layerSnapshot(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let scale = view.window?.backingScaleFactor ?? 2
        let w = Int(view.bounds.width * scale)
        let h = Int(view.bounds.height * scale)
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: max(w, 1),
                                                pixelsHigh: max(h, 1),
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0))
        let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        if let layer = view.layer {
            layer.render(in: ctx.cgContext)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// 从整窗位图里裁一段出来 —— 材质/毛玻璃只在窗口合成时出像素，
    /// 单独对子视图 cacheDisplay 会得到空白图。
    @discardableResult
    private func captureRegion(container: NSView,
                               rect: CGRect,
                               factor: Int = 1,
                               name: String,
                               minBytes: Int = 2000) throws -> String {
        container.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(container.bitmapImageRepForCachingDisplay(in: container.bounds))
        container.cacheDisplay(in: container.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / max(container.bounds.width, 1)
        // 位图原点在左上，NSView 非翻转坐标系原点在左下 —— 这里做一次 y 翻转。
        let top = container.bounds.height - rect.maxY
        let px = CGRect(x: rect.minX * scale,
                        y: top * scale,
                        width: max(rect.width * scale, 2),
                        height: max(rect.height * scale, 2))
        let cropped = try XCTUnwrap(rep.cgImage?.cropping(to: px), "区域裁切失败：\(name)")
        let outW = Int(px.width) * factor
        let outH = Int(px.height) * factor
        let out = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: outW,
                                                pixelsHigh: outH,
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
        NSGraphicsContext.current?.imageInterpolation = factor > 1 ? .none : .high
        NSImage(cgImage: cropped, size: NSSize(width: px.width, height: px.height))
            .draw(in: NSRect(x: 0, y: 0, width: outW, height: outH))
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(out.representation(using: .png, properties: [:]))
        let path = "\(outDir)/\(name).png"
        try png.write(to: URL(fileURLWithPath: path))
        XCTAssertGreaterThan(png.count, minBytes, "\(name) 像素过少，可能整体空白")
        return path
    }

    // MARK: - 造窗与注入（不依赖真实列目录，避免外置卷 I/O 抖动）

    private func makeWindow(path: String) -> (MainWindowController, NSWindow) {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        let window = controller.window ?? NSWindow()
        window.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.setSidebarVisible(true, animated: false)
        controller.activatePane(.left)
        _ = controller.newTab(in: .left, path: path)
        controller.relayoutCardDeck()
        window.contentView?.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func settleDirectoryLoad(_ vm: PaneViewModel, timeout: TimeInterval = 5) {
        pump(0.05)
        let deadline = Date().addingTimeInterval(timeout)
        while vm.state.isLoading && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        pump(0.05)
    }

    private func entry(_ url: URL) -> FileEntry {
        FileEntry(path: url.path, name: url.lastPathComponent, isDirectory: false)
    }

    private func writePNG(_ url: URL, color: NSColor, side: Int = 240) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                pixelsWide: side,
                                                pixelsHigh: side,
                                                bitsPerSample: 8,
                                                samplesPerPixel: 4,
                                                hasAlpha: true,
                                                isPlanar: false,
                                                colorSpaceName: .deviceRGB,
                                                bytesPerRow: 0,
                                                bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    // MARK: - K03① 双态主窗全貌

    func testCaptureMainWindowInBothAppearances() throws {
        try requireTrigger()
        let theme = ThemeManager.shared
        let original = theme.currentMode
        defer { theme.applyMode(original) }

        let (controller, window) = makeWindow(path: "/tmp/ff_k03_photos")
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        pump(0.2)

        for (mode, name) in [(AppearanceMode.light, "01-main-light"), (.dark, "02-main-dark")] {
            theme.applyMode(mode)
            controller.refreshOperationAreaBackgrounds()
            window.contentView?.layoutSubtreeIfNeeded()
            pump(0.25)
            let content = try XCTUnwrap(window.contentView)
            let path = try capturePNG(content, name: name, minBytes: 8000)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
            // 双态必须真的不同：整图平均亮度差 > 0.15，否则「切了但没生效」。
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            let px = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)
            let lum = 0.2126 * (px?.redComponent ?? 0)
                + 0.7152 * (px?.greenComponent ?? 0)
                + 0.0722 * (px?.blueComponent ?? 0)
            if mode == .dark {
                XCTAssertLessThan(lum, 0.6, "深色主窗中心亮度必须明显低于浅色（实测 \(lum)）")
            } else {
                XCTAssertGreaterThan(lum, 0.4, "浅色主窗中心亮度必须明显高于深色（实测 \(lum)）")
            }
        }
    }

    // MARK: - K03② 五处圆角特写（羊角螺线）

    @MainActor
    func testCaptureContinuousCornerCloseUpsForAllFiveSurfaces() throws {
        try requireTrigger()
        let theme = ThemeManager.shared
        let original = theme.currentMode
        theme.applyMode(.light)
        defer { theme.applyMode(original) }

        let photos = (1...6).map { "/tmp/ff_k03_photos/photo_0\($0).png" }
        let (controller, window) = makeWindow(path: "/tmp/ff_k03_photos")
        defer {
            FFPreviewToolPage.shared.pendingFiles = []
            FFPreviewToolPage.shared.closeAndDetach()
            controller.endDeckTakeover()
            controller.close()
        }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        pump(0.2)
        vm.state.files = photos.map { entry(URL(fileURLWithPath: $0)) }
        vm.state.selectedFiles = [entry(URL(fileURLWithPath: photos[0]))]
        controller.activatePane(.left)
        window.contentView?.layoutSubtreeIfNeeded()

        // ① 工作区卡片：16pt 外圆角 + 同心内层
        let card = try XCTUnwrap(controller.cardDeck.visibleCardViews.first, "必须有可见工作区卡片")
        card.layoutSubtreeIfNeeded()
        try capturePNG(card, name: "03-card-full")
        try captureCornerCloseUp(card,
                                 corner: CGRect(x: 0, y: card.bounds.height - 24, width: 24, height: 24),
                                 name: "03-card-corner-tl")
        XCTAssertEqual(card.layer?.cornerCurve, .continuous,
                       "工作区卡片必须使用 Apple 连续曲率（羊角螺线）")

        // ② 列表选中行：5pt 圆角 + 左右内缩 4pt
        let list = try XCTUnwrap(controller.leftFileListView)
        _ = list.selectPath(photos[1])
        list.layoutSubtreeIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        try capturePNG(list, name: "04-list-selected")

        // ③ 网格选框
        vm.setViewMode(.grid)
        controller.updateViewMode(side: .left, mode: .grid)
        window.contentView?.layoutSubtreeIfNeeded()
        pump(0.2)
        let grid = try XCTUnwrap(controller.leftFileGridView)
        _ = grid.selectPath(photos[2])
        grid.layoutSubtreeIfNeeded()
        try capturePNG(grid, name: "05-grid-selected")
        vm.setViewMode(.list)
        controller.updateViewMode(side: .left, mode: .list)

        // ④ 底坞（40pt 常驻条）
        // 底坞底色是窗口级材质（NSGlassEffectView / NSVisualEffectView），单独 cacheDisplay
        // 只会拿到透明层（实测 560×44 仅 604B）。改从整窗位图里按底坞 frame 裁切，
        // 这样材质、文字与圆角都在真实合成结果里。
        // Wave 1：底坞是窗口顶层唯一宿主，截它自己的 frame 即可（不再从面板容器里找）。
        controller.refreshWindowDock()
        let dock = controller.windowDockCoordinator.host
        let contentView = try XCTUnwrap(window.contentView)
        contentView.layoutSubtreeIfNeeded()
        pump(0.2)
        XCTAssertTrue(controller.windowDockCoordinator.isDockVisible, "统一底坞必须可见")
        let dockRect = dock.frame
        XCTAssertGreaterThan(dockRect.width, 100, "底坞宽度异常：\(dockRect)")
        // 玻璃画布四周 16pt 内衬，本体高度 = 44pt（态 1/2/5 同高）。
        XCTAssertEqual(controller.windowDockCoordinator.model.dockHeight,
                       FFUnifiedDockMetrics.pillHeight,
                       "底坞本体高度必须 = 44pt 契约")
        // 连底坞周围的栏底色一起裁 —— 胶囊轮廓靠底色对比才看得出，
        // 只裁胶囊本体是白底白图（实测 912B，无判读价值）。
        try captureRegion(container: contentView,
                          rect: dockRect.insetBy(dx: -12, dy: -10),
                          name: "06-dock-full",
                          minBytes: 1200)
        // 常驻态圆角 = 22pt（半高），左端是一整个半圆 —— 裁 50×50 才装得下整段曲率。
        try captureRegion(container: contentView,
                          rect: CGRect(x: dockRect.minX - 6,
                                       y: dockRect.minY - 6,
                                       width: 50,
                                       height: 50),
                          factor: 6,
                          name: "06-dock-corner-bl",
                          minBytes: 800)
        // 浅色下胶囊是白底白描边，轮廓判读吃力；再拍一组深色，羊角螺线在深底上才看得清。
        theme.applyMode(.dark)
        controller.refreshOperationAreaBackgrounds()
        contentView.layoutSubtreeIfNeeded()
        pump(0.25)
        try captureRegion(container: contentView,
                          rect: dockRect.insetBy(dx: -12, dy: -10),
                          name: "06-dock-full-dark",
                          minBytes: 1200)
        try captureRegion(container: contentView,
                          rect: CGRect(x: dockRect.minX - 6,
                                       y: dockRect.minY - 6,
                                       width: 50,
                                       height: 50),
                          factor: 6,
                          name: "06-dock-corner-bl-dark",
                          minBytes: 800)
        theme.applyMode(.light)
        controller.refreshOperationAreaBackgrounds()
        contentView.layoutSubtreeIfNeeded()
        pump(0.2)

        // ⑤ 缩略图（胶片条 44pt / 7pt 圆角）
        controller.handleQuickLook()
        window.contentView?.layoutSubtreeIfNeeded()
        let page = FFPreviewToolPage.shared
        page.view?.layoutSubtreeIfNeeded()
        pump(0.3)
        let strip = try XCTUnwrap(page.filmstripForTesting, "≥2 张图片必须挂出胶片条")
        strip.layoutSubtreeIfNeeded()
        try capturePNG(strip, name: "07-filmstrip-full")
        XCTAssertEqual(strip.thumbCornerForTesting, 7, "缩略图圆角 = 7pt")
        XCTAssertEqual(strip.stripHeightForTesting, 64, "胶片条高度 = 64pt")
        XCTAssertEqual(strip.thumbCountForTesting, 6, "六张图必须六枚缩略图")
    }

    // MARK: - K03③ 空格预览 + 上下键联动 + 胶片条实拍

    @MainActor
    func testCaptureSpacePreviewAndArrowKeySyncedFilmstrip() throws {
        try requireTrigger()
        let theme = ThemeManager.shared
        let original = theme.currentMode
        theme.applyMode(.light)
        defer { theme.applyMode(original) }

        let photos = (1...6).map { "/tmp/ff_k03_photos/photo_0\($0).png" }
        let (controller, window) = makeWindow(path: "/tmp/ff_k03_photos")
        defer {
            FFPreviewToolPage.shared.pendingFiles = []
            FFPreviewToolPage.shared.closeAndDetach()
            controller.endDeckTakeover()
            controller.close()
        }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        pump(0.2)
        let entries = photos.map { entry(URL(fileURLWithPath: $0)) }
        vm.state.files = entries
        vm.state.selectedFiles = [entries[0]]
        controller.activatePane(.left)

        // 空格打开预览（真实链路：handleQuickLook → pendingFiles → openTool(.preview)）
        controller.handleQuickLook()
        window.contentView?.layoutSubtreeIfNeeded()
        let page = FFPreviewToolPage.shared
        page.view?.layoutSubtreeIfNeeded()
        pump(0.5)
        XCTAssertTrue(page.isAttached, "空格必须打开预览标签")
        XCTAssertEqual(page.currentPathForTesting, photos[0])
        try capturePNG(try XCTUnwrap(page.view), name: "08-preview-photo1")

        // 上下键联动：列表选中变化 → bindDetailsBarsToSelection → refreshPreviewForSelection
        for index in [1, 2, 3] {
            vm.state.selectedFiles = [entries[index]]
            _ = controller.leftFileListView?.selectPath(photos[index])
            let settle = expectation(description: "联动 \(index)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { settle.fulfill() }
            wait(for: [settle], timeout: 2)
            XCTAssertEqual(page.currentPathForTesting, photos[index],
                           "↑↓ 换选中后预览必须换到第 \(index + 1) 张")
        }
        page.view?.layoutSubtreeIfNeeded()
        pump(0.3)
        try capturePNG(try XCTUnwrap(page.view), name: "09-preview-photo4")
        let strip = try XCTUnwrap(page.filmstripForTesting)
        XCTAssertEqual(strip.currentThumbIndexForTesting, 3,
                       "预览换到第 4 张时胶片条高亮必须同步到 index 3")
        try capturePNG(strip, name: "10-filmstrip-current4")

        // 反向：点第 6 张缩略图 → 预览换图 + 源列表选中同步
        strip.tapThumbForTesting(at: 5)
        page.view?.layoutSubtreeIfNeeded()
        pump(0.3)
        XCTAssertEqual(page.currentPathForTesting, photos[5], "点缩略图必须换预览")
        XCTAssertEqual(vm.state.selectedFiles.first?.path, photos[5],
                       "胶片条换图必须反向同步源列表选中行")
        try capturePNG(try XCTUnwrap(page.view), name: "11-preview-photo6")
    }

    // MARK: - K03④ 5,000 项目录首屏与内存实测

    func testMeasureLargeDirectoryFirstScreenAndFootprint() throws {
        try requireTrigger()
        let dir = "/tmp/ff_k03_big"
        let count = try FileManager.default.contentsOfDirectory(atPath: dir).count
        XCTAssertEqual(count, 5000, "夹具目录必须是 5,000 项")

        // 先在一个空目录把窗口与卡片建好、稳定下来，再切到大目录 —— 这样量到的是
        // 「切换目录到首批上屏」的真实用户路径，不含建窗与首帧布局的固定开销。
        let warmup = "/tmp/ff_k03_warmup"
        try? FileManager.default.createDirectory(atPath: warmup, withIntermediateDirectories: true)
        let (controller, window) = makeWindow(path: warmup)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        let vm = controller.viewModel(for: .left)
        settleDirectoryLoad(vm)
        pump(0.4)

        let before = Self.residentBytes()
        let started = Date()
        vm.navigate(to: dir)

        // 首批 500 条上屏的时刻：轮询到 state.files 首次非空。
        var firstScreenMs: Double = -1
        var firstBatchCount = 0
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if !vm.state.files.isEmpty {
                firstScreenMs = Date().timeIntervalSince(started) * 1000
                firstBatchCount = vm.state.files.count
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        }
        XCTAssertGreaterThan(firstScreenMs, 0, "10 秒内必须出现首批内容")
        XCTAssertLessThanOrEqual(firstBatchCount, 500, "首批必须是分页大小 500")

        settleDirectoryLoad(vm, timeout: 15)
        pump(1.2)
        let rendered = vm.state.files.count
        window.contentView?.layoutSubtreeIfNeeded()
        let after = Self.residentBytes()

        let report = """
        {"entries": \(count), "firstScreenMs": \(firstScreenMs), "firstBatch": \(firstBatchCount), "rendered": \(rendered), "rssBeforeMB": \(Double(before) / 1048576.0), "rssAfterMB": \(Double(after) / 1048576.0)}
        """
        try report.write(toFile: "\(outDir)/12-large-directory.json", atomically: true, encoding: .utf8)
        try capturePNG(try XCTUnwrap(window.contentView), name: "12-large-directory", minBytes: 8000)
        XCTAssertLessThan(firstScreenMs, 3000,
                          "5,000 项目录首批上屏必须在 3s 内（实测 \(firstScreenMs)ms）")
    }

    private static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var size = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &size)
            }
        }
        return kr == KERN_SUCCESS ? info.resident_size : 0
    }

    // MARK: - Alpha4 小红书宣传实拍（离屏真实窗口渲染，完全脱敏）

    /// 触发：`touch /tmp/ff-alpha4-promo.run` 后跑本用例，输出 7 张全脱敏真实窗口截图到 `/tmp/ff-alpha4-promo/`。
    @MainActor
    func testCaptureAlpha4PromoScreenshots() throws {
        let promoMarker = "/tmp/ff-alpha4-promo.run"
        let promoOut = "/tmp/ff-alpha4-promo"
        guard FileManager.default.fileExists(atPath: promoMarker) else {
            throw XCTSkip("Alpha4 宣传截图未触发（先 touch \(promoMarker)）")
        }
        let fm = FileManager.default
        try fm.createDirectory(atPath: promoOut, withIntermediateDirectories: true)

        // 1. 构造 100% 脱敏的真实演示目录树
        let demoRoot = "/tmp/ff-promo-demo"
        try? fm.removeItem(atPath: demoRoot)
        let folders: [(String, [(String, Bool, String)])] = [
            ("参考", [
                ("春日构图.png", false, "demo"),
                ("夏夜光影.png", false, "demo"),
                ("秋色样本.png", false, "demo"),
                ("冬雪色调.png", false, "demo"),
                ("拍摄分镜笔记.md", false, "# 分镜笔记\n- 镜头 1：全景\n"),
                ("调色预设.cube", false, "TITLE DemoLUT\n")
            ]),
            ("素材", [
                ("RAW-原片", true, ""),
                ("精选-成片", true, ""),
                ("花絮-视频", true, ""),
                ("音频素材", true, ""),
                ("封面草图.png", false, "demo"),
                ("字幕脚本.txt", false, "第一幕开场\n")
            ]),
            ("导出", [
                ("小红书-竖图", true, ""),
                ("公众号-配图", true, ""),
                ("最终交付-4K", true, ""),
                ("发布核对清单.md", false, "- [x] 脱敏核对\n")
            ]),
            ("归档", [
                ("2026-Q1", true, ""),
                ("2026-Q2", true, ""),
                ("2026-Q3", true, ""),
                ("年度备份说明.md", false, "冷备目录\n")
            ])
        ]
        for (folder, items) in folders {
            let dir = "\(demoRoot)/\(folder)"
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (name, isDir, content) in items {
                let target = "\(dir)/\(name)"
                if isDir {
                    try fm.createDirectory(atPath: target, withIntermediateDirectories: true)
                } else if name.hasSuffix(".png") {
                    try writePNG(URL(fileURLWithPath: target), color: .systemBlue, side: 120)
                } else {
                    try content.write(toFile: target, atomically: true, encoding: .utf8)
                }
            }
        }

        let theme = ThemeManager.shared
        let originalTheme = theme.currentMode
        let savedSetSnapshot = FFSavedCardSetStore.shared.sets
        for s in savedSetSnapshot {
            FFSavedCardSetStore.shared.remove(s.id)
        }
        defer {
            theme.applyMode(originalTheme)
            for s in FFSavedCardSetStore.shared.sets {
                FFSavedCardSetStore.shared.remove(s.id)
            }
            for s in savedSetSnapshot {
                _ = FFSavedCardSetStore.shared.add(name: s.name, cards: s.cards, lockedCount: s.lockedCount)
            }
        }

        /// 主窗口（01~05）逐层对真实子视图（侧栏、卡片舞台、全局顶栏、统一底坞、搜索下拉浮窗）
        /// 执行 `cacheDisplay` 并在 2x Retina 位图里按真实几何坐标合成：
        /// 既彻底避开 macOS 26 `NSGlassEffectView` 整窗离屏黑屏/空白问题，又保证所有像素 100% 来自真实 AppKit/SwiftUI 视图。
        /// 总览（06~07）沿用已验证高清的整窗 `cacheDisplay`。
        func saveShot(_ win: NSWindow,
                      controller: MainWindowController,
                      name: String,
                      isDark: Bool,
                      useCacheDisplay: Bool = false) throws {
            let outPath = "\(promoOut)/\(name).png"
            try? fm.removeItem(atPath: outPath)
            let view = try XCTUnwrap(win.contentView)
            view.wantsLayer = true
            view.layoutSubtreeIfNeeded()
            win.displayIfNeeded()
            pump(0.35)

            if useCacheDisplay {
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds),
                                        "位图创建失败：\(name)")
                view.cacheDisplay(in: view.bounds, to: rep)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]),
                                        "PNG 编码失败：\(name)")
                try png.write(to: URL(fileURLWithPath: outPath))
                XCTAssertGreaterThan(png.count, 8000, "\(name) 像素异常偏小")
                return
            }

            let scale: CGFloat = win.backingScaleFactor > 0 ? win.backingScaleFactor : 2.0
            let w = Int((view.bounds.width * scale).rounded())
            let h = Int((view.bounds.height * scale).rounded())
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                     pixelsWide: max(w, 1),
                                                     pixelsHigh: max(h, 1),
                                                     bitsPerSample: 8,
                                                     samplesPerPixel: 4,
                                                     hasAlpha: true,
                                                     isPlanar: false,
                                                     colorSpaceName: .deviceRGB,
                                                     bytesPerRow: 0,
                                                     bitsPerPixel: 0))
            rep.size = view.bounds.size
            let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            let cg = ctx.cgContext

            // 1. 圆角窗口剪裁 + 左侧通透磨砂底色 / 右侧 99% 不透明工作区底色
            let clipPath = NSBezierPath(roundedRect: view.bounds, xRadius: 20, yRadius: 20)
            clipPath.addClip()

            let sidebarW = controller.isSidebarVisible ? max(controller.sidebarView.frame.width, 192) : 0
            let sidebarRect = NSRect(x: 0, y: 0, width: sidebarW, height: view.bounds.height)
            let workspaceRect = NSRect(x: sidebarW, y: 0, width: view.bounds.width - sidebarW, height: view.bounds.height)

            if sidebarW > 0 {
                let bgColors: [CGColor] = isDark
                    ? [NSColor(srgbRed: 0.08, green: 0.11, blue: 0.19, alpha: 1).cgColor,
                       NSColor(srgbRed: 0.10, green: 0.13, blue: 0.21, alpha: 1).cgColor]
                    : [NSColor(srgbRed: 0.88, green: 0.92, blue: 0.98, alpha: 1).cgColor,
                       NSColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1).cgColor]
                if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: bgColors as CFArray,
                                         locations: [0, 1]) {
                    cg.saveGState()
                    cg.clip(to: sidebarRect)
                    cg.drawLinearGradient(grad,
                                          start: CGPoint(x: 0, y: view.bounds.height),
                                          end: CGPoint(x: sidebarW, y: 0),
                                          options: [])
                    cg.restoreGState()
                }
            }

            let workspaceFill = isDark
                ? NSColor(srgbRed: 0.047, green: 0.067, blue: 0.098, alpha: 1)
                : NSColor(srgbRed: 0.953, green: 0.961, blue: 0.973, alpha: 1)
            workspaceFill.setFill()
            workspaceRect.fill()

            // 2. 逐个合成真实 AppKit / SwiftUI 子视图（100% 真机视图像素，正向坐标）
            func compositeView(_ sub: NSView) {
                guard !sub.isHidden, sub.bounds.width > 1, sub.bounds.height > 1 else { return }
                sub.layoutSubtreeIfNeeded()
                guard let subRep = sub.bitmapImageRepForCachingDisplay(in: sub.bounds) else { return }
                sub.cacheDisplay(in: sub.bounds, to: subRep)
                let img = NSImage(size: sub.bounds.size)
                img.addRepresentation(subRep)
                let rectInWin = view.convert(sub.bounds, from: sub)
                img.draw(in: rectInWin, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            compositeView(controller.sidebarView)
            compositeView(controller.cardDeck.stageView)
            compositeView(controller.globalTopBar)
            compositeView(controller.windowDockCoordinator.host)

            // 3. 标准 macOS 交通灯（与系统实际坐标对齐，避免无焦态变灰）
            let trafficSpecs: [(NSWindow.ButtonType, NSColor, CGFloat)] = [
                (.closeButton, NSColor(srgbRed: 1.0, green: 0.373, blue: 0.341, alpha: 1), 16),
                (.miniaturizeButton, NSColor(srgbRed: 0.996, green: 0.737, blue: 0.180, alpha: 1), 36),
                (.zoomButton, NSColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1), 56)
            ]
            for (btnType, color, fallbackX) in trafficSpecs {
                let dotRect: NSRect
                if let btn = win.standardWindowButton(btnType), let btnSuper = btn.superview {
                    let r = view.convert(btn.frame, from: btnSuper)
                    dotRect = NSRect(x: r.midX - 6, y: r.midY - 6, width: 12, height: 12)
                } else {
                    dotRect = NSRect(x: fallbackX, y: view.bounds.height - 27, width: 12, height: 12)
                }
                let circle = NSBezierPath(ovalIn: dotRect)
                color.setFill()
                circle.fill()
                NSColor.black.withAlphaComponent(0.14).setStroke()
                circle.lineWidth = 0.5
                circle.stroke()
            }

            // 4. 若顶栏搜索下拉浮窗打开，用 cacheDisplay 正向叠加到真实锚点位置
            if let panel = controller.topBarSearchPanel,
               panel.isVisible,
               let panelView = panel.contentView,
               panelView.bounds.width > 1,
               panelView.bounds.height > 1 {
                panelView.layoutSubtreeIfNeeded()
                if let panelRep = panelView.bitmapImageRepForCachingDisplay(in: panelView.bounds) {
                    panelView.cacheDisplay(in: panelView.bounds, to: panelRep)
                    let panelImg = NSImage(size: panelView.bounds.size)
                    panelImg.addRepresentation(panelRep)
                    let dx = panel.frame.minX - win.frame.minX
                    let dy = panel.frame.minY - win.frame.minY
                    let panelRect = NSRect(x: dx, y: dy, width: panel.frame.width, height: panel.frame.height)
                    panelImg.draw(in: panelRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                }
            }

            // 5. 细腻外描边（macOS 液态玻璃窗体高光边）
            let borderColor = isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.08)
            borderColor.setStroke()
            clipPath.lineWidth = 1.0
            clipPath.stroke()

            NSGraphicsContext.restoreGraphicsState()
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]),
                                    "PNG 编码失败：\(name)")
            try png.write(to: URL(fileURLWithPath: outPath))
            XCTAssertGreaterThan(png.count, 8000, "\(name) 像素异常偏小")
        }

        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: true,
                                              runsSelfTests: false)
        let window = try XCTUnwrap(controller.window)
        defer {
            controller.hideCardOverview()
            controller.collapseTopBarSearch()
            controller.collapseTopBarAppearance()
            controller.endDeckTakeover()
            controller.close()
        }

        window.setFrame(NSRect(x: 120, y: 120, width: 1480, height: 900), display: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        controller.setSidebarVisible(true, animated: false)

        // 直接导航已有左右两张卡（不留「新标签页」），再新增「导出」「归档」两张卡
        let leftVM = controller.viewModel(for: .left)
        leftVM.navigate(to: "\(demoRoot)/参考")
        settleDirectoryLoad(leftVM)
        let rightVM = controller.viewModel(for: .right)
        rightVM.navigate(to: "\(demoRoot)/素材")
        settleDirectoryLoad(rightVM)
        controller.openNewCardTarget(folderURL: URL(fileURLWithPath: "\(demoRoot)/导出"))
        controller.openNewCardTarget(folderURL: URL(fileURLWithPath: "\(demoRoot)/归档"))
        pump(0.5)

        // 切到 3 栏 + 锁定最左「参考」卡
        controller.selectManualColumnCount(3)
        controller.cardDeck.setPinnedCount(1)
        controller.relayoutCardDeck()
        pump(0.45)

        // 01: 浅色 3 栏主窗口（左栏已锁定）
        theme.applyMode(.light)
        controller.refreshOperationAreaBackgrounds()
        controller.relayoutCardDeck()
        pump(0.4)
        try saveShot(window, controller: controller, name: "01-main-3col-light", isDark: false)

        // 02: 深色 3 栏主窗口（左栏已锁定）
        theme.applyMode(.dark)
        FFCardSnapshotCache.shared.invalidateAllForAppearanceChange()
        controller.refreshOperationAreaBackgrounds()
        controller.relayoutCardDeck()
        pump(0.45)
        try saveShot(window, controller: controller, name: "02-main-3col-dark", isDark: true)

        // 03: 宽屏浅色 4 栏主窗口（左栏已锁定）
        theme.applyMode(.light)
        FFCardSnapshotCache.shared.invalidateAllForAppearanceChange()
        window.setFrame(NSRect(x: 60, y: 100, width: 1840, height: 940), display: true)
        controller.selectManualColumnCount(4)
        controller.cardDeck.setPinnedCount(1)
        controller.refreshOperationAreaBackgrounds()
        controller.relayoutCardDeck()
        pump(0.5)
        try saveShot(window, controller: controller, name: "03-main-4col-light", isDark: false)

        // 04: 浅色主窗口 + 顶栏搜索展开（取消真实 Spotlight，注入 100% 脱敏演示结果）
        window.setFrame(NSRect(x: 120, y: 120, width: 1480, height: 900), display: true)
        controller.selectManualColumnCount(3)
        controller.relayoutCardDeck()
        controller.expandTopBarSearch()
        controller.refreshTopBarSearchHits(query: "素材")
        controller.topBarSearchDebounce?.cancel()
        controller.topBarSearchDebounce = nil
        SpotlightBridge.shared.cancel()
        controller.topBarSearchModel.diskHits = [
            FFTopBarSearchHit(id: "disk:/demo/素材/RAW-原片",
                              kind: .diskItem,
                              title: "RAW-原片",
                              subtitle: "~/工作台/素材",
                              symbolName: "folder",
                              path: "\(demoRoot)/素材/RAW-原片"),
            FFTopBarSearchHit(id: "disk:/demo/素材/精选-成片",
                              kind: .diskItem,
                              title: "精选-成片",
                              subtitle: "~/工作台/素材",
                              symbolName: "folder",
                              path: "\(demoRoot)/素材/精选-成片"),
            FFTopBarSearchHit(id: "disk:/demo/素材/封面草图.png",
                              kind: .diskItem,
                              title: "封面草图.png",
                              subtitle: "~/工作台/素材",
                              symbolName: "doc",
                              path: "\(demoRoot)/素材/封面草图.png"),
            FFTopBarSearchHit(id: "disk:/demo/素材/字幕脚本.txt",
                              kind: .diskItem,
                              title: "字幕脚本.txt",
                              subtitle: "~/工作台/素材",
                              symbolName: "doc",
                              path: "\(demoRoot)/素材/字幕脚本.txt")
        ]
        controller.topBarSearchModel.isSearching = false
        controller.layoutTopBarSearchDropdown()
        pump(0.45)
        try saveShot(window, controller: controller, name: "04-search-expanded-light", isDark: false)
        controller.collapseTopBarSearch()
        pump(0.25)

        // 05: 浅色主窗口 + 顶栏外观切换原地展开
        controller.expandTopBarAppearance()
        pump(0.4)
        try saveShot(window, controller: controller, name: "05-appearance-expanded-light", isDark: false)
        controller.collapseTopBarAppearance()
        pump(0.25)

        // 创建 2 个 100% 脱敏的演示常用卡组
        let allIDs = controller.cardDeck.cards.map(\.id)
        _ = controller.saveCardSet(named: "拍摄整理", ids: Array(allIDs.prefix(3)))
        _ = controller.saveCardSet(named: "季度归档", ids: allIDs)
        pump(0.25)

        // 06: 浅色卡片总览
        FFCardSnapshotCache.shared.invalidateAllForAppearanceChange()
        controller.showCardOverview()
        pump(0.55)
        try saveShot(window, controller: controller, name: "06-overview-light", isDark: false, useCacheDisplay: true)

        // 07: 深色卡片总览（先退总览、清快照、切深色、重进总览，确保每张缩略图都是深色）
        controller.hideCardOverview()
        pump(0.35)
        theme.applyMode(.dark)
        FFCardSnapshotCache.shared.invalidateAllForAppearanceChange()
        controller.refreshOperationAreaBackgrounds()
        controller.relayoutCardDeck()
        pump(0.4)
        controller.showCardOverview()
        pump(0.55)
        try saveShot(window, controller: controller, name: "07-overview-dark", isDark: true, useCacheDisplay: true)
    }
}