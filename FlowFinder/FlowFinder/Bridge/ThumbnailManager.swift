import Foundation
import QuickLookThumbnailing
import ImageIO
import AppKit
import UniformTypeIdentifiers
import os.log

/// 缩略图管理器：QLThumbnailGenerator 异步生成 + NSCache LRU + 磁盘缓存
public final class ThumbnailManager {
    public static let shared = ThumbnailManager()

    private let generator = QLThumbnailGenerator.shared

    /// K02②：缩略图内存缓存红线（字节）。
    /// 只靠 countLimit 无法约束内存 —— 500 张 44×44@2x 约 0.8MB，500 张 512×512@2x 约 80MB，
    /// 相差两个数量级。改为「条数 + 总字节」双上限，每张按 cgImage 像素字节数计价
    /// （pixelW × pixelH × 4，RGBA8）。64MB 上限对齐「无 AI 常驻 < 180MB」的门槛。
    static let thumbnailMemoryCostLimit = 64 * 1024 * 1024
    /// K02②：工作区图标缓存红线（字节）。图标是 18–32pt 的小图，32MB 足够 1000 条。
    static let workspaceIconMemoryCostLimit = 32 * 1024 * 1024

    private let memoryCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 500  // 大目录优化：200 → 500，提高缓存命中率
        cache.totalCostLimit = ThumbnailManager.thumbnailMemoryCostLimit
        return cache
    }()

    /// 任务 F11-7: NSWorkspace.shared.icon(forFile:) 的应用层缓存。
    /// NSWorkspace 内部虽有缓存，但在主线程同步调用仍会触发 LaunchServices 查询，
    /// 大目录下 tableView(_:viewFor:row:) 每行都调用会造成明显卡顿。
    /// 此缓存命中时为纯内存查找，O(1)，彻底消除主线程同步调用。
    /// key 为文件绝对路径，value 为已缩放到 iconPointSize 的多色非模板图标副本。
    private let workspaceIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 1000  // 大目录优化：500 → 1000，提高缓存命中率
        cache.totalCostLimit = ThumbnailManager.workspaceIconMemoryCostLimit
        return cache
    }()

    /// 任务 F11-7: 异步获取工作区图标时的活跃请求去重表。
    /// 同一路径若已有后台请求在飞，新调用直接复用，避免重复触发 NSWorkspace 调用。
    /// value 中的 completion 数组在请求完成后被一次性清空并回调。
    private var inflightIconRequests: [String: [(NSImage?) -> Void]] = [:]
    private let iconLock = NSLock()
    // 只比较 32pt 系统图标的像素，避免展开多分辨率 TIFF。仅用作跳过徽记解析的优化，不决定目录外壳。
    private static func sample(_ icon: NSImage) -> Data? {
        var rect = CGRect(x: 0, y: 0, width: 32, height: 32)
        guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        return Data(bytes: data, count: 4096)
    }
    private static let ordinaryFolder = sample(NSWorkspace.shared.icon(for: .folder))

    // Only inspect non-generic artwork. Read the rendered icon, never write Finder metadata.
    private static func pixels(_ icon: NSImage) -> [UInt8]? {
        var rect = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let c = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = c.data else { return nil }
        c.draw(cg, in: rect)
        return Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: 65536))
    }
    private static let folderPixels = pixels(NSWorkspace.shared.icon(for: .folder))

    // Finder's optional metadata is read only. Bound the read and never follow a link.
    static func folderGlyph(_ path: String) -> FFIcon.FolderDecoration.Glyph? {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let length = bytes.withUnsafeMutableBytes {
            getxattr(path, "com.apple.icon.folder#S", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        guard length > 0 else { return nil }
        return .decode(Data(bytes.prefix(length)))
    }

    static func folderDecoration(_ icon: NSImage, path: String? = nil) -> FFIcon.FolderDecoration? {
        guard let ref = folderPixels, let src = pixels(icon), src != ref else { return nil }
        // Reject replacement artwork, badges outside the face and unrelated silhouettes.
        var mismatch = 0
        for i in stride(from: 3, to: src.count, by: 4) where abs(Int(src[i]) - Int(ref[i])) > 28 {
            mismatch += 1
            if mismatch > 140 { return nil }
        }
        func index(_ x: Int, _ y: Int) -> Int { (y * 128 + x) * 4 }
        let mid = index(14, 62)
        let tinted = (0..<3).contains { abs(Int(src[mid+$0]) - Int(ref[mid+$0])) > 12 }
        let tone = tinted ? FFDesign.Color.srgb(CGFloat(src[mid])/255, CGFloat(src[mid+1])/255,
                                    CGFloat(src[mid+2])/255, alpha: 1) : nil
        if let path, let glyph = folderGlyph(path) {
            return FFIcon.FolderDecoration(tint: tone, mark: nil, glyph: glyph)
        }
        var stamp = [UInt8](repeating: 0, count: 96 * 66 * 4)
        var count = 0
        var minX = 96, maxX = 0, minY = 66, maxY = 0
        // Exclude the asymmetric tab above the front panel.
        for y in 40..<106 {
            let left = index(14,y), right = index(113,y)
            let row = (0..<3).map { Int(src[left+$0]) - Int(ref[left+$0]) }
            for k in 0..<3 where abs(Int(src[right+k]) - Int(ref[right+k]) - row[k]) > 12 { return nil }
            for x in 16..<112 {
                let i = index(x,y)
                var peak = 0, sum = 0
                for k in 0..<3 {
                    let delta = Int(src[i+k]) - Int(ref[i+k]) - row[k]
                    peak = max(peak, abs(delta))
                    sum += delta
                }
                if peak < 4 { continue }
                count += 1
                if peak >= 9 {
                    minX = min(minX, x-16)
                    maxX = max(maxX, x-16)
                    minY = min(minY, y-40)
                    maxY = max(maxY, y-40)
                }
                let dest = ((y-40)*96+x-16)*4
                if peak > 80 {
                    // Keep the original colours of opaque pictograms and emoji.
                    for k in 0..<4 { stamp[dest+k] = src[i+k] }
                } else {
                    let a = min(155, peak * 5 / 2)
                    for k in 0..<3 { stamp[dest+k] = UInt8(sum > 0 ? a : a * [10,57,94][k] / 255) }
                    stamp[dest+3] = UInt8(a)
                }
            }
        }
        guard count < 4400 else { return nil }
        if count < 12 { return tone.map { FFIcon.FolderDecoration(tint: $0, mark: nil) } }
        guard let provider = CGDataProvider(data: Data(stamp) as CFData),
              let mark = CGImage(width: 96, height: 66, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 384,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                 provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        guard maxX > minX, maxY > minY,
              let cropped = mark.cropping(to: CGRect(x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1))
        else { return nil }
        return FFIcon.FolderDecoration(tint: tone, mark: cropped)
    }

    /// 磁盘缓存目录
    private let diskCacheURL: URL = {
        // 安全解包：cachesDirectory 通常存在，但 first 在极端环境（沙盒配置异常）可能为 nil。
        // 退化为 ~/Library/Caches，若仍不可用则使用 NSTemporaryDirectory。
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let cacheDir = cachesDir.appendingPathComponent("FlowFinderThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        return cacheDir
    }()

    /// 磁盘缓存上限（字节）。超过此上限时按最久未访问清理旧文件。
    private let maxDiskCacheBytes: Int64 = 100 * 1024 * 1024  // 100 MB

    /// 活跃请求（用于取消）。请求完成后必须移除，否则会泄漏 QLThumbnailGenerator.Request 对象。
    private var activeRequests: [Int: QLThumbnailGenerator.Request] = [:]
    /// K02②：每个在飞请求的票根。cancelGeneration 把票根作废后，迟到的回调
    /// 发现票根失配就直接丢弃 —— 快速滑动胶片条时旧图不会盖住新图，也不写缓存。
    private var requestTokens: [Int: String] = [:]
    private var nextRequestToken: Int = 0
    private let lock = NSLock()

    /// K02②：内存缓存的计价与命中统计（NSCache 不公开 totalCost，自己记账给测试与诊断用）。
    private let statsLock = NSLock()
    private var memoryCacheCost: Int = 0
    private var memoryCacheEntries: Int = 0
    private var cancelledRequestCount: Int = 0
    private var memoryCostByKey: [String: Int] = [:]
    private var memoryOrder: [String] = []

    static let workspaceIconsChanged = Notification.Name("FFWorkspaceIconsChanged")
    private var iconGeneration = 0
    private var folderVersions: [String: Int] = [:]
    // Only sample visible direct children. Never download cloud placeholders for an icon.
    // Pixel equivalence varies by appearance and backing scale. Only an actual custom
    // icon may bypass the FF shell. A failed enumeration only hides the insert.
    static func folderArtwork(_ url: URL, icon: NSImage, custom: Bool, side: CGFloat) -> NSImage {
        let generic = !custom && ordinaryFolder.map { sample(icon) == $0 } == true
        let decoration = generic ? nil : folderDecoration(icon, path: url.path)
        if custom && decoration == nil {
            icon.size = NSSize(width: side, height: side)
            return icon
        }
        return FFIcon.directoryArtwork(folder: true, side: side,
                                       insert: folderInsert(url, side: side) ?? .empty, decoration: decoration)
    }

    static func folderInsert(_ url: URL, side: CGFloat) -> FFIcon.Insert? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        var failed = false
        guard let cursor = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
            options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in failed = true; return false }) else { return nil }
        var folders = 0, documents = false, photo: URL?
        for _ in 0..<32 {
            guard let item = cursor.nextObject() as? URL else { break }
            guard let info = try? item.resourceValues(forKeys: keys) else { return nil }
            if info.isDirectory == true && info.isPackage != true && info.isSymbolicLink != true {
                folders += 1
            } else if info.isSymbolicLink != true && info.isDirectory != true &&
                        UTType(filenameExtension: item.pathExtension)?.conforms(to: .image) == true {
                if photo == nil || item.lastPathComponent < photo!.lastPathComponent { photo = item }
            } else { documents = true }
            if documents && photo != nil { break }
        }
        guard !failed else { return nil }
        guard let photo else {
            if documents { return .document }
            return folders == 0 ? .empty : .children(folders > 1)
        }
        let cover: CGImage? = {
            guard side >= 48,
                  let v = try? photo.resourceValues(forKeys: [.isUbiquitousItemKey, .volumeIsLocalKey, .isRegularFileKey]),
                  v.isRegularFile == true, v.volumeIsLocal == true, v.isUbiquitousItem != true,
                  let source = CGImageSourceCreateWithURL(photo as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(384, Int(side * 2))
            ] as CFDictionary)
        }()
        return documents ? .mixed(cover) : .photo(cover)
    }

    private var folderObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private init() {
        folderObserver = NotificationCenter.default.addObserver(forName: .paneDidFinishLoading,
            object: nil, queue: .main) { [weak self] note in
                guard let self, let path = note.userInfo?["path"] as? String else { return }
                self.iconLock.lock()
                if self.folderVersions.count >= 2048 {
                    self.folderVersions.removeAll()
                    self.iconGeneration &+= 1
                }
                self.folderVersions[path, default: 0] &+= 1
                self.iconLock.unlock()
                NotificationCenter.default.post(name: Self.workspaceIconsChanged, object: self, userInfo: ["path": path])
            }
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refreshWorkspaceIcons() }
    }

    func refreshWorkspaceIcons() {
        iconLock.lock()
        iconGeneration &+= 1
        folderVersions.removeAll()
        workspaceIconCache.removeAllObjects()
        iconLock.unlock()
        NotificationCenter.default.post(name: Self.workspaceIconsChanged, object: self)
    }

    // MARK: - Public API

    /// 异步生成缩略图（先查缓存，再生成）
    /// - Parameters:
    ///   - path: 文件路径
    ///   - size: 期望尺寸（默认 64x64）
    ///   - completion: 完成回调（主线程）
    ///
    /// 任务 F11-7: 磁盘缓存读取（NSImage(contentsOf:)）改为后台队列执行。
    /// 原实现中 loadFromDiskCache 在调用线程同步执行，首次未命中内存缓存时
    /// 会在主线程（tableView viewFor / collectionView itemFor）做同步文件 I/O，
    /// 大目录下叠加多个 cell 同时未命中即造成主线程卡顿。现仅在内存命中时同步返回，
    /// 其余路径（磁盘 / 生成）全部异步，completion 始终在主线程回调。
    public func generateThumbnail(
        path: String,
        size: CGSize = CGSize(width: 64, height: 64),
        completion: @escaping (NSImage?) -> Void
    ) {
        generate(path: path, size: size, stack: false, completion: completion)
    }

    /// Stack previews have their own lifetime, independent of filmstrip cancellation.
    func generateStackThumbnail(path: String, size: CGSize, completion: @escaping (NSImage?) -> Void) {
        // Resolve folders before Quick Look and its disk cache, which may contain Finder artwork.
        DispatchQueue.global(qos: .userInitiated).async {
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue {
                self.fetchWorkspaceIcon(for: path, pointSize: max(size.width, size.height), completion: completion)
            } else {
                DispatchQueue.main.async {
                    self.generate(path: path, size: size, stack: true, completion: completion)
                }
            }
        }
    }

    private func generate(path: String, size: CGSize, stack: Bool, completion: @escaping (NSImage?) -> Void) {
        let content = stack && Self.prefersContent(path)
        let owner = stack ? "stack\0" + path : path
        let cacheKey = cacheKey(for: path, size: size, content: content)

        // 1. 查内存缓存（命中才同步返回，避免主线程 I/O）
        if let cached = memoryCache.object(forKey: cacheKey) {
            completion(cached)
            return
        }

        // K02②：登记票根。cancelGeneration(for:) 作废它之后，本请求后续所有
        // 落库与回调都会在 isCurrentToken 处被丢弃。
        lock.lock()
        nextRequestToken += 1
        let token = nextRequestToken
        requestTokens[token] = owner
        lock.unlock()

        // 2. 磁盘缓存 / 3. 生成 全部放到后台队列，主线程回调
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            guard self.isCurrentToken(token, for: owner) else { return }

            // 2. 查磁盘缓存（后台线程）
            if let diskImage = self.loadFromDiskCache(cacheKey: cacheKey as String) {
                self.lock.lock()
                let valid = self.requestTokens.removeValue(forKey: token) == owner
                self.lock.unlock()
                guard valid else { return }
                self.storeInMemoryCache(diskImage, forKey: cacheKey)
                DispatchQueue.main.async { completion(diskImage) }
                return
            }

            // 任务 F8: 调试日志（v0.6.5）
            FFLog.debug("[Thumb] 请求生成: \(path) size=\(size)", log: FFLog.thumbnail)

            // 3. 异步生成（QLThumbnailGenerator 本身异步，但请求构建移到后台）
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            // Plan 10B-Fix · T5：请求构造收口到 `makeRequest`（按用途决定 iconMode）。
            let request = Self.makeRequest(path: path, size: size, scale: scale, content: content)

            let reqRef = request

            // 记录活跃请求
            //
            // K02②/N08（2026-12-03 全量回归实测）：登记必须与票根原子成对。
            // 上面那次 isCurrentToken 检查与这里之间夹着一次磁盘缓存 I/O，用户在这段
            // 窗口里滑走会先走 cancelGeneration（票根与 activeRequests 一起被清），
            // 随后这里又把 Request 写回 activeRequests —— 这条早已作废的请求就永久
            // 留在表里，hasActiveGeneration 恒为 true（真机上表现为关窗/换图后仍有
            // 在飞 QL 请求，单跑不复现、全量跑必现）。票根失配就既不登记也不发请求。
            self.lock.lock()
            let stillCurrentAtRegistration = (self.requestTokens[token] == owner)
            if stillCurrentAtRegistration {
                self.activeRequests[token] = reqRef
            }
            self.lock.unlock()
            guard stillCurrentAtRegistration else { return }

            self.generator.generateBestRepresentation(for: request) { [weak self] thumbnail, error in
                guard let self = self else { return }
                // 请求完成（无论成功/失败）都必须从 activeRequests 移除，避免泄漏 Request 对象。
                self.lock.lock()
                self.activeRequests.removeValue(forKey: token)
                let stillCurrent = (self.requestTokens[token] == owner)
                if stillCurrent { self.requestTokens.removeValue(forKey: token) }
                self.lock.unlock()

                // K02②：票根已作废（用户滑走了 / 换了图）→ 丢弃结果，不写缓存也不回调。
                guard stillCurrent else { return }

                if let error = error {
                    FFLog.error("[Thumb] 生成失败: \(path) - \(error.localizedDescription)", log: FFLog.thumbnail)
                    DispatchQueue.main.async { completion(nil) }
                    return
                }

                guard let thumbnail = thumbnail else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }

                // 修复缩略图 1:1 方形根因：原代码 `NSImage(cgImage:size: size)` 用请求的
                // 方形 point size（96×96）作为 NSImage.size 元数据——虽然 cgImage 像素保持
                // 原始比例（如 96×54），但 NSImage 按元数据缩放绘制时被拉伸成方形。
                // 改为用 cgImage 实际像素尺寸换算 point size（除以 scale），NSImage.size
                // 保持原始宽高比，显示端（FileGridView.setThumbnail）即可按比例渲染。
                let pixelW = CGFloat(thumbnail.cgImage.width)
                let pixelH = CGFloat(thumbnail.cgImage.height)
                let image: NSImage
                if pixelW > 0 && pixelH > 0 {
                    image = NSImage(
                        cgImage: thumbnail.cgImage,
                        size: NSSize(width: pixelW / scale, height: pixelH / scale)
                    )
                } else {
                    // 极端情况：无像素信息时回退请求尺寸
                    image = NSImage(cgImage: thumbnail.cgImage, size: size)
                }
                FFLog.debug("[Thumb] 生成成功: \(path) \(Int(pixelW))x\(Int(pixelH)) point=\(image.size)", log: FFLog.thumbnail)

                // 写入缓存（按像素字节计价，受 totalCostLimit 约束）
                self.storeInMemoryCache(image, forKey: cacheKey)
                self.saveToDiskCache(image: image, path: path, cacheKey: cacheKey as String)

                DispatchQueue.main.async { completion(image) }
            }
        }
    }

    /// 任务 F11-7: 同步获取缓存中的工作区图标（不触发 NSWorkspace 调用）。
    /// 用于 tableView(_:viewFor:) / collectionView item 回调中即时取占位图标，
    /// 命中则同步显示，未命中则调用 fetchWorkspaceIcon 异步获取。
    /// - Parameters:
    ///   - path: 文件绝对路径
    ///   - pointSize: 期望 point size（默认 18，与 FileListView 文件图标一致）
    /// - Returns: 已缓存的工作区图标（已缩放到 pointSize），未命中返回 nil
    /// FF artwork is shared by all file surfaces. Pass false only for raw system artwork.
    public func cachedWorkspaceIcon(for path: String, pointSize: CGFloat = 18, directoryCard: Bool = true) -> NSImage? {
        let key = workspaceIconCacheKey(for: path, pointSize: pointSize, directoryCard: directoryCard)
        return workspaceIconCache.object(forKey: key)
    }

    /// 任务 F11-7: 异步获取工作区图标（NSWorkspace.shared.icon(forFile:)）。
    /// 命中内存缓存时同步回调（仍 dispatch 到主线程，保持调用方一致性）；
    /// 未命中则后台队列调用 NSWorkspace.shared.icon 并写入缓存，主线程回调。
    /// 同一路径的并发请求会去重合并（inflightIconRequests），避免重复触发。
    ///
    /// 注意：NSWorkspace.shared.icon(forFile:) 在文档上未明确线程安全，实测在后台
    /// 队列调用稳定（macOS 12+），且 Apple 自家 QLThumbnailGenerator 内部也会在
    /// 后台访问工作区图标。若未来 SDK 行为变化，可回退为主线程调用 + 缓存。
    /// - Parameters:
    ///   - path: 文件绝对路径
    ///   - pointSize: 期望 point size（默认 18）
    ///   - completion: 完成回调（主线程），传入已缩放的图标，失败/路径不存在返回 nil
    public func fetchWorkspaceIcon(
        for path: String,
        pointSize: CGFloat = 18,
        directoryCard: Bool = true,
        completion: @escaping (NSImage?) -> Void
    ) {
        let key = workspaceIconCacheKey(for: path, pointSize: pointSize, directoryCard: directoryCard)

        // 1. 内存命中：直接回调
        if let cached = workspaceIconCache.object(forKey: key) {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        // 2. 去重：若该路径已有在飞请求，追加 completion 后返回
        iconLock.lock()
        let requestID = "\(iconGeneration):\(key)"
        if var existing = inflightIconRequests[requestID] {
            existing.append(completion)
            inflightIconRequests[requestID] = existing
            iconLock.unlock()
            return
        }
        inflightIconRequests[requestID] = [completion]
        iconLock.unlock()

        // 3. 后台队列调用 NSWorkspace.shared.icon
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let image: NSImage? = {
                // 路径不存在时 NSWorkspace 仍会返回通用图标，但 LaunchServices 查询更慢；
                // 先做轻量存在性检查，不存在则返回 nil 让调用方回退到占位图标。
                // （目录/文件都覆盖；symlink 走 FileManager.fileExists 默认行为）
                if !FileManager.default.fileExists(atPath: path) { return nil }
                guard let icon = NSWorkspace.shared.icon(forFile: path).copy() as? NSImage else { return nil }
                if directoryCard {
                    let url = URL(fileURLWithPath: path)
                    if let info = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .customIconKey, .isVolumeKey]),
                       info.isPackage == false, info.isSymbolicLink == false, info.isVolume != true {
                        if info.isDirectory == true {
                            return Self.folderArtwork(url, icon: icon, custom: info.customIcon != nil, side: pointSize)
                        }
                        if info.isDirectory == false, info.customIcon == nil, FFListTextDocumentIconPolicy.iconName(forPath: path) != nil {
                            return FFIcon.directoryArtwork(folder: false, side: pointSize)
                        }
                    }
                }
                icon.size = NSSize(width: pointSize, height: pointSize)
                return icon
            }()

            if let image = image {
                // K02②：工作区图标同样按像素字节计价，受 32MB 红线约束。
                let markCost = FFIcon.decoration(of: image)?.mark == nil ? 0 : 96 * 66 * 4
                self.workspaceIconCache.setObject(image, forKey: key, cost: Self.pixelCost(of: image) + markCost)
            }

            // 4. 取出所有等待的 completion，主线程一次性回调
            self.iconLock.lock()
            let completions = self.inflightIconRequests.removeValue(forKey: requestID) ?? []
            self.iconLock.unlock()

            DispatchQueue.main.async {
                if key != self.workspaceIconCacheKey(for: path, pointSize: pointSize, directoryCard: directoryCard) {
                    for cb in completions { self.fetchWorkspaceIcon(for: path, pointSize: pointSize, directoryCard: directoryCard, completion: cb) }
                } else {
                    for cb in completions { cb(image) }
                }
            }
        }
    }

    /// 取消指定路径的缩略图生成
    ///
    /// K02②：不只是 generator.cancel —— 同时作废票根，让已经进入回调队列的
    /// 旧结果也失效（QLThumbnailGenerator 对已开始渲染的请求不保证不再回调）。
    /// - Parameter path: 文件路径
    public func cancelGeneration(for path: String) {
        lock.lock()
        let tokens = requestTokens.compactMap { $0.value == path ? $0.key : nil }
        let requests = tokens.compactMap { token -> QLThumbnailGenerator.Request? in
            requestTokens.removeValue(forKey: token)
            return activeRequests.removeValue(forKey: token)
        }
        statsLock.lock()
        cancelledRequestCount += 1
        statsLock.unlock()
        lock.unlock()
        for request in requests {
            generator.cancel(request)
        }
    }

    /// K02②：批量取消（胶片条换图 / 关窗时一次清干净）。
    public func cancelGenerations(for paths: [String]) {
        for path in paths { cancelGeneration(for: path) }
    }

    /// K02②：该路径是否还有在飞请求（测试与诊断用）。
    public func hasActiveGeneration(for path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return requestTokens.values.contains(path)
    }

    // MARK: - K02② 内存红线诊断（测试用只读快照）

    /// 当前内存缓存的记账字节数与条数。NSCache 不公开 totalCost，这里自己累计。
    public var memoryCacheCostForTesting: Int {
        statsLock.lock()
        defer { statsLock.unlock() }
        return memoryCacheCost
    }

    public var memoryCacheEntryCountForTesting: Int {
        statsLock.lock()
        defer { statsLock.unlock() }
        return memoryCacheEntries
    }

    public var cancelledRequestCountForTesting: Int {
        statsLock.lock()
        defer { statsLock.unlock() }
        return cancelledRequestCount
    }

    public var thumbnailMemoryCostLimitForTesting: Int { Self.thumbnailMemoryCostLimit }
    public var thumbnailMemoryCountLimitForTesting: Int { memoryCache.countLimit }
    public var thumbnailMemoryTotalCostLimitForTesting: Int { memoryCache.totalCostLimit }
    public var workspaceIconMemoryTotalCostLimitForTesting: Int { workspaceIconCache.totalCostLimit }

    /// K02②：把一张图按**正式落库路径**记进内存缓存（测试用）。
    ///
    /// 为什么不直接暴露 memoryCache：内存红线的判据是「记账值 ≤ totalCostLimit」，
    /// 只有走 `storeInMemoryCache` 才会驱动记账与驱逐，直接往 NSCache 塞图会绕过被测逻辑。
    public func ingestMemoryCacheForTesting(_ image: NSImage, forKey key: String) {
        storeInMemoryCache(image, forKey: key as NSString)
    }

    /// 清空内存缓存（测试隔离用，不动磁盘缓存）。
    public func resetMemoryCachesForTesting() {
        memoryCache.removeAllObjects()
        workspaceIconCache.removeAllObjects()
        statsLock.lock()
        memoryCacheCost = 0
        memoryCacheEntries = 0
        memoryCostByKey.removeAll()
        memoryOrder.removeAll()
        statsLock.unlock()
    }

    // MARK: - Private

    /// K02②：票根是否仍然有效（未取消，同路径请求互不顶替）。
    private func isCurrentToken(_ token: Int, for path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return requestTokens[token] == path
    }

    /// K02②：按像素字节数（RGBA8）计价写入内存缓存，受 totalCostLimit 约束。
    ///
    /// 记账用「key → cost 的有序表」模拟 NSCache 的驱逐顺序：写入后若总字节超过
    /// 红线，就按插入顺序（最旧优先）把自己这边的记账一起裁掉。这样
    /// 「memoryCacheCostForTesting ≤ totalCostLimit」是可以直接断言的硬事实，
    /// 而不是「NSCache 应该会自己裁」的推测。
    private func storeInMemoryCache(_ image: NSImage, forKey key: NSString) {
        let cost = Self.pixelCost(of: image)
        memoryCache.setObject(image, forKey: key, cost: cost)

        statsLock.lock()
        let k = key as String
        if let previous = memoryCostByKey[k] {
            memoryCacheCost -= previous
        } else {
            memoryOrder.append(k)
        }
        memoryCostByKey[k] = cost
        memoryCacheCost += cost

        // 按插入顺序驱逐记账，直到落回红线内。
        var cursor = 0
        while memoryCacheCost > Self.thumbnailMemoryCostLimit, cursor < memoryOrder.count {
            let victim = memoryOrder[cursor]
            cursor += 1
            guard let victimCost = memoryCostByKey[victim] else { continue }
            memoryCostByKey[victim] = nil
            memoryCacheCost -= victimCost
        }
        if cursor > 0 { memoryOrder.removeFirst(cursor) }

        // 条数上限同样记账。
        while memoryOrder.count > memoryCache.countLimit {
            let victim = memoryOrder.removeFirst()
            if let victimCost = memoryCostByKey.removeValue(forKey: victim) {
                memoryCacheCost -= victimCost
            }
        }
        memoryCacheEntries = memoryOrder.count
        statsLock.unlock()
    }

    /// 单张图的像素字节数（RGBA8）。拿不到 rep 时按 point size × 2x 估算。
    static func pixelCost(of image: NSImage) -> Int {
        if let rep = image.representations.first {
            let bytes = max(rep.pixelsWide, 1) * max(rep.pixelsHigh, 1) * 4
            return max(bytes, 1)
        }
        let fallback = Int(max(image.size.width, 1) * max(image.size.height, 1) * 4 * 4)
        return max(fallback, 1)
    }

    /// 缩略图缓存键。
    ///
    /// Plan 10B-Fix · T5：加入 `v2_icon_` 版本前缀。旧缓存是「裸图」（未开 iconMode），
    /// 白底 PNG / .txt 在磁盘上占着同一个 key；只改 `iconMode` 而不换 key，用户升级后
    /// 看到的仍是上一版那些没有折角和白砖的旧图 —— 必须让旧条目自然淘汰。
    /// 前缀同时把「渲染契约」（icon vs thumbnail）编进 key，后续再改渲染方式只需 +1 版本号。
    /// Plan 10B-Fix · T5 测试钩子：缓存键（供断言版本前缀与尺寸口径）。
    func cacheKeyForTesting(path: String, size: CGSize) -> String {
        cacheKey(for: path, size: size) as String
    }

    /// Plan 10B-Fix · T5 测试钩子：本实例会构造的 QL 请求是否开了 iconMode。
    ///
    /// 为什么不直接暴露一个 Request 实例：`QLThumbnailGenerator.Request` 必须绑定真实文件 URL，
    /// 单测里造一个临时文件只是为了读一个布尔值既慢又引入 I/O 不确定性。这里把
    /// 「构造参数」抽成纯函数，测试断言它，生产代码也调它取值 —— 判据与实现同源。
    nonisolated static var usesFinderIconMode: Bool { true }

    /// 构造请求（**唯一出口**）：生产路径与测试判据共用，避免两处各写一份 iconMode。
    static func prefersContent(_ path: String) -> Bool {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension) else { return false }
        return (type.conforms(to: .image) && !type.conforms(to: .icns)) || type.conforms(to: .movie)
    }

    static func makeRequest(path: String, size: CGSize, scale: CGFloat, content: Bool = false) -> QLThumbnailGenerator.Request {
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path),
            size: size,
            scale: scale,
            representationTypes: .all
        )
        // Plan 10B-Fix · T5：Finder 1:1 缩略图。iconMode 让 QL 走「文档图标」渲染 ——
        // 白底 PNG 自动垫浅灰卡纸 + 折角外框 + 轻投影，纯文本 .txt 不再在深色下变成白砖。
        request.iconMode = !content && usesFinderIconMode
        return request
    }

    private func cacheKey(for path: String, size: CGSize, content: Bool = false) -> NSString {
        if content { return "v3_content_\(path)_\(Int(size.width))x\(Int(size.height))" as NSString }
        return "v2_icon_\(path)_\(Int(size.width))x\(Int(size.height))" as NSString
    }

    /// 任务 F11-7: 工作区图标缓存的 key。
    /// 与缩略图 cacheKey 分离，避免不同 pointSize 的图标互相覆盖。
    private func workspaceIconCacheKey(for path: String, pointSize: CGFloat, directoryCard: Bool) -> NSString {
        iconLock.lock()
        defer { iconLock.unlock() }
        let revision = directoryCard ? (folderVersions[path] ?? 0) : 0
        return "wsicon_\(revision)_\(directoryCard)_\(iconGeneration)_\(path)_\(pointSize)" as NSString
    }

    /// 磁盘缓存文件名：对完整 cacheKey（含路径与尺寸）取稳定 hash，
    /// 保证结果不含 `/`、`:` 等路径分隔符，也不会因为原始扩展名生成非法文件名。
    static func diskCacheFilename(for cacheKey: String) -> String {
        let hash = cacheKey.djb2hash()
        return String(format: "thumb_%016llx.png", hash)
    }

    private func diskCacheURL(for cacheKey: String) -> URL {
        diskCacheURL.appendingPathComponent(Self.diskCacheFilename(for: cacheKey))
    }

    private func loadFromDiskCache(cacheKey: String) -> NSImage? {
        NSImage(contentsOf: diskCacheURL(for: cacheKey))
    }

    private func saveToDiskCache(image: NSImage, path: String, cacheKey: String) {
        let url = diskCacheURL(for: cacheKey)
        let cacheDir = diskCacheURL

        DispatchQueue.global(qos: .utility).async { [weak self] in
            // 转为 PNG 数据保存
            if let tiffData = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiffData),
               let pngData = bitmap.representation(using: .png, properties: [:]) {
                try? FileManager.default.createDirectory(at: cacheDir,
                                                         withIntermediateDirectories: true)
                try? pngData.write(to: url, options: .atomic)
            }
            // 每次写盘都枚举缓存目录会放大 I/O；改为每 100 次写检查一次。
            self?.noteDiskCacheWrite()
        }
    }

    private let diskWriteLock = NSLock()
    private var diskWriteCount = 0

    private func noteDiskCacheWrite() {
        diskWriteLock.lock()
        diskWriteCount += 1
        let shouldClean = diskWriteCount % 100 == 0
        diskWriteLock.unlock()
        guard shouldClean else { return }
        cleanupDiskCacheIfNeeded()
    }

    /// 磁盘缓存清理：当总大小超过 maxDiskCacheBytes 时，按 contentModificationDate
    /// 从旧到新删除文件，直到总大小降到上限以下。best-effort，错误被忽略。
    private func cleanupDiskCacheIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: diskCacheURL,
                                                      includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                                                      options: [.skipsHiddenFiles]) else {
            return
        }

        // 收集 (url, modificationDate, size)
        var entries: [(url: URL, date: Date, size: Int64)] = []
        var totalBytes: Int64 = 0
        for fileURL in files {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? Date.distantPast
            let size = Int64(values?.fileSize ?? 0)
            entries.append((fileURL, date, size))
            totalBytes += size
        }

        guard totalBytes > maxDiskCacheBytes else { return }

        // 按修改时间从旧到新排序，优先删除最旧的文件
        entries.sort { $0.date < $1.date }
        for entry in entries {
            if totalBytes <= maxDiskCacheBytes { break }
            try? fm.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }
}

// MARK: - String Hash Extension

private extension String {
    func djb2hash() -> UInt64 {
        var hash: UInt64 = 5381
        for char in self.utf8 {
            hash = hash &* 33 &+ UInt64(char)
        }
        return hash
    }
}

enum FFThumbnailGeometry {
    static func fit(_ source: CGSize, in bounds: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0, !bounds.isEmpty else { return .zero }
        let scale = min(bounds.width / source.width, bounds.height / source.height)
        let w = source.width * scale, h = source.height * scale
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}
