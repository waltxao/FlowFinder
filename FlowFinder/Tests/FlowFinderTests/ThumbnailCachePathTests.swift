import AppKit
import XCTest
@testable import FlowFinder

final class ThumbnailCachePathTests: XCTestCase {
    @MainActor func testOrdinaryFolderKeepsShellWithoutPixelMatchOrReadableInsert() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let variant = NSImage(size: NSSize(width: 80, height: 80), flipped: false) { _ in true }
        let original = ThumbnailManager.folderArtwork(root, icon: variant, custom: true, side: 80)
        XCTAssertTrue(original === variant)
        for side: CGFloat in [16, 80, 128] {
            let empty = ThumbnailManager.folderArtwork(root, icon: variant, custom: false, side: side)
            XCTAssertEqual(FFIcon.hasPaper(empty), false)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([65]).write(to: root.appendingPathComponent("demo.txt"))
        let filled = ThumbnailManager.folderArtwork(root, icon: variant, custom: false, side: 80)
        XCTAssertEqual(FFIcon.hasPaper(filled), true)
    }

    @MainActor func testBasketUsesDirectoryArtworkAndRefreshes() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let manager = ThumbnailManager.shared
        for filled in [false, true] {
            if filled {
                try Data([65]).write(to: url.appendingPathComponent("demo.txt"))
                if #available(macOS 26, *) {
                    try FFFolderCustomization.apply(.emoji("😊"), to: url)
                    try FFFolderCustomization.apply(.color("橙色", .orange), to: url)
                }
                manager.refreshWorkspaceIcons()
            }
            for side: CGFloat in [22, 48, 94, 128] {
                let image: NSImage? = await withCheckedContinuation { continuation in
                    manager.generateStackThumbnail(path: url.path, size: CGSize(width: side, height: side)) {
                        continuation.resume(returning: $0)
                    }
                }
                let icon = try XCTUnwrap(image)
                XCTAssertTrue(icon === manager.cachedWorkspaceIcon(for: url.path, pointSize: side, directoryCard: true))
                XCTAssertEqual(FFIcon.hasPaper(icon), filled)
                if #available(macOS 26, *), filled {
                    XCTAssertNotNil(FFIcon.decoration(of: icon)?.glyph)
                    XCTAssertNotNil(FFIcon.decoration(of: icon)?.tint)
                }
            }
        }
    }

    @MainActor func testFinderFolderWriteAndReset() throws {
        guard #available(macOS 26, *) else { throw XCTSkip() }
        typealias C = FFFolderCustomization
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: url) }
        func field(_ key: String) -> Data? {
            var buffer = [UInt8](repeating: 0, count: 1024)
            let n = getxattr(url.path, key, &buffer, 1024, 0, 0)
            return n < 0 ? nil : Data(buffer.prefix(n))
        }
        XCTAssertThrowsError(try C.apply(.emoji("a"), to: url))
        XCTAssertThrowsError(try C.apply(.emoji("😊"), to: url) { throw C.Failure.changed })
        XCTAssertNil(field(C.glyphKey))
        try C.apply(.emoji("😊"), to: url)
        try C.apply(.reset, to: url)
        XCTAssertNil(field(C.infoKey))
        try C.apply(.emoji("😊"), to: url)
        XCTAssertNotNil(ThumbnailManager.folderGlyph(url.path))
        XCTAssertEqual(field(C.infoKey)?[8], 4)
        try C.apply(.color("工作", .blue), to: url)
        try C.apply(.color("橙色", .orange), to: url)
        XCTAssertEqual(try NativeTagIO().read(path: url.path).map(\.name), ["橙色", "工作"])
        try C.apply(.symbol("star.fill"), to: url)
        XCTAssertTrue(String(decoding: try XCTUnwrap(field(C.glyphKey)), as: UTF8.self).contains("star.fill"))
        try C.apply(.reset, to: url)
        XCTAssertEqual(field(C.infoKey)?[9], 14)
        XCTAssertEqual(field(C.infoKey)?[8], 0)
        XCTAssertNil(field(C.glyphKey))
        XCTAssertEqual(try NativeTagIO().read(path: url.path).first?.name, "橙色")
        try Data().write(to: url.appendingPathComponent("Icon\r"))
        XCTAssertThrowsError(try C.apply(.symbol("star.fill"), to: url))
    }


    @MainActor func testFolderStatesRemainDistinctAtDisplaySizes() throws {
        for side: CGFloat in [16, 34, 80, 150] {
            let contents: [FFIcon.Insert] = [.empty, .children(false), .document, .mixed(nil), .photo(nil)]
            var closed = Set<Data>()
            for insert in contents {
                func render(_ lift: CGFloat) throws -> Data {
                    let image = FFIcon.directoryArtwork(folder: true, side: side, lift: lift, insert: insert)
                    XCTAssertEqual(image.size, NSSize(width: side, height: side))
                    return try XCTUnwrap(image.tiffRepresentation)
                }
                let initial = try render(0)
                XCTAssertTrue(closed.insert(initial).inserted, "Duplicate at \(side) pt")
                XCTAssertNotEqual(initial, try render(1))
                XCTAssertEqual(initial, try render(0))
            }
        }
    }

    @MainActor func testFolderInsertTracksVisibleChildrenAndCover() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        func probe(_ side: CGFloat = 80) throws -> FFIcon.Insert {
            try XCTUnwrap(ThumbnailManager.folderInsert(root, side: side))
        }
        try Data().write(to: root.appendingPathComponent(".hidden"))
        guard case .empty = try probe() else { return XCTFail("hidden") }
        for index in 1...2 {
            try fm.createDirectory(at: root.appendingPathComponent("child-\(index)"), withIntermediateDirectories: true)
            guard case .children(let multiple) = try probe() else { return XCTFail("children") }
            XCTAssertEqual(multiple, index == 2)
        }
        let photo = root.appendingPathComponent("cover.png")
        let png = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(NSWorkspace.shared.icon(for: .folder).tiffRepresentation)))
        try XCTUnwrap(png.representation(using: .png, properties: [:])).write(to: photo)
        guard case .photo(.some) = try probe() else { return XCTFail("photo") }
        try Data().write(to: root.appendingPathComponent("note.txt"))
        for side: CGFloat in [16, 34, 80, 150] {
            let insert = try probe(side)
            guard case .mixed(let cover) = insert else { return XCTFail("mixed") }
            XCTAssertEqual(cover == nil, side < 48)
            for lift: CGFloat in [0, 1] {
                let image = FFIcon.directoryArtwork(folder: true, side: side, lift: lift, insert: insert)
                guard case .mixed? = FFIcon.insert(of: image) else { return XCTFail("lost insert") }
                XCTAssertNotNil(image.tiffRepresentation)
            }
        }
        try fm.removeItem(at: photo)
        guard case .document = try probe() else { return XCTFail("document") }
    }

    @MainActor func testInfoUsesDirectoryArtworkForEmptyAndFilledFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for filled in [false, true] {
            let folder = root.appendingPathComponent(filled ? "设计素材" : "空目录")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if filled { try Data([1]).write(to: folder.appendingPathComponent("样例.txt")) }
            let controller = FileInfoWindowController(filePath: folder.path)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            let view = try XCTUnwrap(window.contentView)
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let deadline = Date().addingTimeInterval(3)
            func sizes() -> [Int] {
                all(view).compactMap { ($0 as? NSImageView)?.image }.filter { FFIcon.hasPaper($0) == filled }.map { Int($0.size.width) }.sorted()
            }
            while sizes().count < 2 && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
            XCTAssertEqual(sizes(), [34, 150])
            let proxy = try XCTUnwrap(window.standardWindowButton(.documentIconButton)?.image)
            XCTAssertEqual(FFIcon.hasPaper(proxy), filled)
            if FileManager.default.fileExists(atPath: "/tmp/ff06-capture-enabled") {
                for field in all(view).compactMap({ $0 as? NSTextField }) where field.toolTip == root.path || field.stringValue.contains("›") || field.stringValue.contains("/") || field.stringValue.contains(NSUserName()) {
                    field.stringValue = "示例"
                }
                view.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/ff06-folder-\(filled).png"))
            }
        }
    }

    func testDiskFilenameNeverContainsPathSeparators() {
        let key = "/Users/me/Pictures/a:b?.png_64x64"
        let name = ThumbnailManager.diskCacheFilename(for: key)
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.contains(":"))
        XCTAssertTrue(name.hasSuffix(".png"))
    }

    func testDiskFilenameIsDeterministicAndKeySpecific() {
        let a = ThumbnailManager.diskCacheFilename(for: "/a_64x64")
        let b = ThumbnailManager.diskCacheFilename(for: "/b_64x64")
        XCTAssertEqual(a, ThumbnailManager.diskCacheFilename(for: "/a_64x64"))
        XCTAssertNotEqual(a, b)
    }
}

// MARK: - K02② 缩略图内存红线 + 快速滑动取消过期任务

extension ThumbnailCachePathTests {

    /// 8 位 RGBA 的纯色图（像素尺寸 = side×side，用于精确控制缓存 cost）。
    private static func solidImage(side: Int) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: side, height: side)
        let image = NSImage(size: NSSize(width: side, height: side))
        image.addRepresentation(rep)
        return image
    }

    /// 3 张真实 png（QLThumbnailGenerator 只对存在的文件排队，缺文件会直接失败）。
    private static func makePngFixtures(count: Int) throws -> (dir: URL, paths: [String]) {
        let dir = URL(fileURLWithPath: "/tmp/ff_k02_strip_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var paths: [String] = []
        for i in 0..<count {
            let url = dir.appendingPathComponent("img_\(i).png")
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            )!
            let png = rep.representation(using: .png, properties: [:])!
            try png.write(to: url)
            paths.append(url.path)
        }
        return (dir, paths)
    }

    /// K02② 必写单测：胶片条缩略图必须受内存红线约束，且在快速滑动时取消过期任务。
    ///
    /// 两条硬事实分开断言：
    /// 1. 只靠 countLimit 无法约束内存（500 张 44×44@2x ≈ 0.8MB，500 张 512×512@2x ≈ 80MB），
    ///    所以必须有 totalCostLimit，且落库后记账值不得超过它；
    /// 2. 胶片条换图时离场缩略图的在飞请求必须作废，否则快速滑动会把 QLThumbnailGenerator
    ///    的请求成倍叠加（真机表现为滑过十几张图后内存与 CPU 一起爬升）。
    func testFilmstripThumbnailCacheRespectsMemoryLimitAndCancelsStaleTasks() throws {
        let manager = ThumbnailManager.shared
        manager.resetMemoryCachesForTesting()
        defer { manager.resetMemoryCachesForTesting() }

        // 1. 红线存在且与常量一致（没有 totalCostLimit 时这里会是 0）
        XCTAssertGreaterThan(manager.thumbnailMemoryTotalCostLimitForTesting, 0,
                             "缩略图内存缓存必须有 totalCostLimit，只靠 countLimit 无法约束字节数")
        XCTAssertEqual(manager.thumbnailMemoryTotalCostLimitForTesting,
                       manager.thumbnailMemoryCostLimitForTesting)
        XCTAssertGreaterThan(manager.workspaceIconMemoryTotalCostLimitForTesting, 0,
                             "工作区图标缓存同样必须有 totalCostLimit")
        XCTAssertEqual(manager.thumbnailMemoryCountLimitForTesting, 500,
                       "countLimit 仍需保留作为第二道闸")

        // 2. 超限驱逐：按 512×512 RGBA（1MB/张）塞入远超红线的图，记账值必须回落到红线内
        let side = 512
        let bytesPerImage = side * side * 4
        let overflowCount = manager.thumbnailMemoryCostLimitForTesting / bytesPerImage + 8
        for index in 0..<overflowCount {
            manager.ingestMemoryCacheForTesting(Self.solidImage(side: side),
                                                forKey: "k02/redline/\(index)")
        }
        XCTAssertLessThanOrEqual(
            manager.memoryCacheCostForTesting, manager.thumbnailMemoryCostLimitForTesting,
            "记账字节数超过红线：\(manager.memoryCacheCostForTesting) > \(manager.thumbnailMemoryCostLimitForTesting)"
        )
        XCTAssertLessThan(manager.memoryCacheEntryCountForTesting, overflowCount,
                          "超限后必须有条目被驱逐，而不是全部留着")

        // 3. 快速滑动：3 张 → 1 张，离场缩略图的在飞请求必须被取消，且留下的实例复用不重建
        let fixture = try Self.makePngFixtures(count: 3)
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let strip = FFPreviewFilmstripView()
        strip.configure(paths: fixture.paths, current: fixture.paths[0])
        XCTAssertEqual(strip.thumbCountForTesting, 3)
        XCTAssertGreaterThanOrEqual(strip.pendingThumbnailCountForTesting, 1,
                                    "首次配置必须真的发起缩略图请求（否则这条测试没测到取消逻辑）")
        let cancellationsBefore = manager.cancelledRequestCountForTesting
        let identitiesBefore = strip.thumbIdentitiesForTesting

        strip.configure(paths: [fixture.paths[0]], current: fixture.paths[0])
        XCTAssertEqual(strip.thumbCountForTesting, 1)
        XCTAssertEqual(strip.thumbIdentitiesForTesting, Array(identitiesBefore.prefix(1)),
                       "保留下来的缩略图必须复用同一实例（全量重建会把请求重发一遍）")
        XCTAssertGreaterThan(manager.cancelledRequestCountForTesting, cancellationsBefore,
                             "离场缩略图必须调用 cancelGeneration 作废在飞请求")
        XCTAssertFalse(manager.hasActiveGeneration(for: fixture.paths[1]),
                       "已离场路径不应再残留活动请求")
        XCTAssertFalse(manager.hasActiveGeneration(for: fixture.paths[2]),
                       "已离场路径不应再残留活动请求")
        XCTAssertEqual(strip.pendingThumbnailCountForTesting, 1,
                       "只剩当前图仍在等缩略图")

        // 4. 全部离场（关窗路径）：一条在飞请求都不许留
        strip.cancelAllPendingThumbnails()
        XCTAssertEqual(strip.pendingThumbnailCountForTesting, 0)
        XCTAssertFalse(manager.hasActiveGeneration(for: fixture.paths[0]))
    }
}

extension ThumbnailCachePathTests {
    func testStackAspectAndRequestMode() {
        let box = CGRect(x: 2, y: 3, width: 120, height: 80)
        XCTAssertEqual(FFThumbnailGeometry.fit(CGSize(width: 160, height: 90), in: box),
                       CGRect(x: 2, y: 9.25, width: 120, height: 67.5))
        XCTAssertEqual(FFThumbnailGeometry.fit(CGSize(width: 40, height: 80), in: box),
                       CGRect(x: 42, y: 3, width: 40, height: 80))
        XCTAssertEqual(FFThumbnailGeometry.fit(.zero, in: box), .zero)
        XCTAssertTrue(ThumbnailManager.prefersContent("a.PNG"))
        XCTAssertFalse(ThumbnailManager.prefersContent("a.pdf"))
        XCTAssertFalse(ThumbnailManager.prefersContent("a.icns"))
    }
}

extension ThumbnailCachePathTests {
    func testConcurrentStackAndIconRequestsComplete() throws {
        let fixture = try Self.makePngFixtures(count: 1)
        defer { try? FileManager.default.removeItem(at: fixture.dir) }
        let path = fixture.paths[0]
        let finished = expectation(description: "All independent preview requests finish")
        finished.expectedFulfillmentCount = 4
        for side in [32, 96] {
            let size = CGSize(width: side, height: side)
            ThumbnailManager.shared.generateStackThumbnail(path: path, size: size) { image in
                XCTAssertNotNil(image)
                finished.fulfill()
            }
            ThumbnailManager.shared.generateThumbnail(path: path, size: size) { image in
                XCTAssertNotNil(image)
                finished.fulfill()
            }
        }
        wait(for: [finished], timeout: 12)
        XCTAssertFalse(ThumbnailManager.shared.hasActiveGeneration(for: path))
    }
}

extension ThumbnailCachePathTests {
    @MainActor func testFinderGlyphParameters() throws {
        typealias Glyph = FFIcon.FolderDecoration.Glyph
        XCTAssertNil(Glyph.decode(Data("invalid".utf8)))
        XCTAssertNil(Glyph.decode(Data(#"{"emoji":"😊😊"}"#.utf8)))
        for json in [#"{"emoji":"😊"}"#, #"{"emoji":"👩‍💻"}"#, #"{"sym":"person.crop.circle"}"#] {
            let glyph = try XCTUnwrap(Glyph.decode(Data(json.utf8)))
            let decoration = FFIcon.FolderDecoration(tint: .systemOrange, mark: nil, glyph: glyph)
            for side: CGFloat in [16, 80, 150] {
                let icon = FFIcon.directoryArtwork(folder: true, side: side, insert: .document, decoration: decoration)
                XCTAssertNotNil(icon.tiffRepresentation)
            }
        }
    }

    @MainActor func testFFFolderDecorations() throws {
        let workspace = NSWorkspace.shared
        XCTAssertNil(ThumbnailManager.folderDecoration(workspace.icon(for: .folder)))
        XCTAssertNil(ThumbnailManager.folderDecoration(FFIcon.template(.file)))
        let plain = workspace.icon(for: .folder)
        let colored = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            plain.draw(in: rect)
            NSColor.systemPurple.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        let tinted = try XCTUnwrap(ThumbnailManager.folderDecoration(colored))
        XCTAssertNotNil(tinted.tint)
        XCTAssertNotNil(FFIcon.directoryArtwork(folder: true, side: 80, decoration: tinted).tiffRepresentation)
        for name in ["Movies","Music","Pictures","Public"] {
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let source = workspace.icon(forFile: url.path)
            let badge = try XCTUnwrap(ThumbnailManager.folderDecoration(source), name)
            XCTAssertNotNil(badge.mark)
            for side: CGFloat in [16,80,150] {
                let icon = FFIcon.directoryArtwork(folder: true, side: side, insert: .document, decoration: badge)
                XCTAssertNotNil(FFIcon.decoration(of: icon)?.mark)
                XCTAssertNotEqual(icon.tiffRepresentation, FFIcon.directoryArtwork(folder: true, side: side).tiffRepresentation)
                if side == 150 {
                    let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(icon.tiffRepresentation)))
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/ff13-out-" + name + ".png"))
                }
            }
        }
    }
}
