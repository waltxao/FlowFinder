import XCTest
@testable import FlowFinder

final class ThumbnailCachePathTests: XCTestCase {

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
