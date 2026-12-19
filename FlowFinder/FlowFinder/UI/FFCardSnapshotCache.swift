import AppKit

/// N05（2026-12-02）：卡片缩略快照缓存。
///
/// 为什么需要它：总览此前只画「图标 + 前 5 行文件名」，用户在总览里看到的
/// 是一堆结构相同的文字块，认不出哪张是哪张。真卡片长什么样（卡头、列表行距、
/// 底坞缩影）只有截图能表达。
///
/// 两条硬约束：
///  1. 内存可控 —— 每张缩略图宽度封顶 560px（2x 下即 280pt 逻辑宽），
///     一张卡约 0.6MB，20 张卡 ~12MB，可以接受；
///  2. 不阻塞主线程 —— 冷卡（从未被选中、没有活视图可截）走后台读目录，
///     读到的前 5 条真实条目缓存下来，总览用它们画微缩列表，
///     绝不再退回「暂无内容」这种把「没数据」和「没加载」混为一谈的假空态。
final class FFCardSnapshotCache {

    static let shared = FFCardSnapshotCache()

    /// 缩略图最大像素宽度。
    /// **W9-9.1**：560 → **800**（单卡约 1MB）。底卡快照要铺满整张卡且带景深压暗，
    /// 560px 在 2x 屏上放大到 ~400pt 逻辑宽就会糊；800px 才够清晰。
    static let maxPixelWidth: CGFloat = 800
    /// **W9-9.1**：LRU 容量上限 —— 超限淘汰最久未用的快照，内存严格封顶 ~16MB。
    static let maxCachedImages = 16
    /// 冷卡预读的条目条数（与总览磁贴最多行数一致）。
    static let prefetchEntryLimit = 5

    /// 一张冷卡的真实前几条条目（总览微缩列表用）。
    struct ColdEntry: Equatable {
        let name: String
        let isDirectory: Bool
        let sizeText: String
    }

    private var images: [UUID: NSImage] = [:]
    /// **W9-9.1**：LRU 顺序（末尾 = 最近使用）。超 `maxCachedImages` 时从头淘汰。
    private var lruOrder: [UUID] = []
    /// P0-7（2026-12-03）：每张快照是「哪张卡在哪个路径」截的。
    /// 卡片导航到别的目录后，tab.id 不变、旧图还在，总览就会出现
    /// 「标题 Documents、缩略图却是 Desktop」的张冠李戴。读图时比对路径即可失效，
    /// 不需要在每个导航点手工 invalidate（那样总会漏一条链路）。
    private var imagePaths: [UUID: String] = [:]
    private var coldEntries: [String: [ColdEntry]] = [:]
    private var pendingPaths: Set<String> = []
    private let workQueue = DispatchQueue(label: "com.flowfinder.card-snapshot",
                                         qos: .utility,
                                         attributes: .concurrent)

    // MARK: - 缩略图

    /// P0-7：取快照。传 `path` 时做路径一致性校验 —— 卡片换了目录就视为没有快照，
    /// 交给总览的二级回退（真实前 5 条微缩列表），绝不把旧目录的画面冒充成新目录。
    func image(for id: UUID, path: String? = nil) -> NSImage? {
        if let path, let recorded = imagePaths[id], recorded != path {
            invalidate(id)
            return nil
        }
        guard let image = images[id] else { return nil }
        touchLRU(id)
        return image
    }

    /// **W9-9.1**：零拷贝喂给 `CALayer.contents` 的 `CGImage`。
    ///
    /// `CALayer.contents` 只认 `CGImage`；用 `NSImage` 得每次转换（主线程开销）。
    /// 这里直接从缓存的 `NSImage` 取底层 CGImage —— 同一份位图，零拷贝。
    func cgImage(for id: UUID, path: String? = nil) -> CGImage? {
        guard let image = image(for: id, path: path) else { return nil }
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// **W9-9.1**：深浅色切换时全量作废旧快照。
    ///
    /// 快照是**位图**，不会跟随外观重绘 —— 深色主题下露出浅色底卡快照就是一块刺眼白板。
    func invalidateAllForAppearanceChange() {
        images.removeAll()
        imagePaths.removeAll()
        lruOrder.removeAll()
    }

    /// LRU：把 `id` 提到末尾（最近使用）。
    private func touchLRU(_ id: UUID) {
        lruOrder.removeAll { $0 == id }
        lruOrder.append(id)
        while lruOrder.count > Self.maxCachedImages {
            let evicted = lruOrder.removeFirst()
            images.removeValue(forKey: evicted)
            imagePaths.removeValue(forKey: evicted)
        }
    }

    // 注意：`cachedImageCountForTesting` 在本类末尾已有定义（沿用原钩子），此处不重复声明。

    /// 截一张卡的低成本缩略图。视图不在窗口里 / 尺寸为 0 时返回 nil（不伪造）。
    @discardableResult
    func capture(_ view: NSView, id: UUID, path: String? = nil) -> NSImage? {
        let size = view.bounds.size
        guard size.width > 1, size.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let source = NSImage(size: size)
        source.addRepresentation(rep)
        if let path { imagePaths[id] = path } else { imagePaths.removeValue(forKey: id) }
        guard let scaled = Self.downscaled(source, maxPixelWidth: Self.maxPixelWidth) else {
            images[id] = source
            return source
        }
        images[id] = scaled
        // **W9B-3.2**：写入即入 LRU（否则缓存永不淘汰，长跑后内存一路涨）。
        touchLRU(id)
        return scaled
    }

    func invalidate(_ id: UUID) {
        images.removeValue(forKey: id)
        imagePaths.removeValue(forKey: id)
        // **W9B-3.2**：LRU 顺序也要同步清掉，否则淘汰逻辑会指向已不存在的项。
        lruOrder.removeAll { $0 == id }
    }

    /// P0-7：目录卡导航后主动作废旧快照（读图时的路径校验是兜底，这里是显式清理）。
    func invalidateSnapshotIfPathChanged(id: UUID, path: String) {
        guard let recorded = imagePaths[id], recorded != path else { return }
        invalidate(id)
    }

    func removeAll() {
        images.removeAll()
        imagePaths.removeAll()
        coldEntries.removeAll()
        pendingPaths.removeAll()
        // **W9B-3.2**：LRU 顺序同步清空。
        lruOrder.removeAll()
    }

    /// 按最大像素宽度等比缩放（LANCZOS 由 CoreGraphics 高质量插值承担）。
    static func downscaled(_ image: NSImage, maxPixelWidth: CGFloat) -> NSImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxPixelWidth / size.width)
        if scale >= 1 { return image }
        let target = NSSize(width: (size.width * scale).rounded(),
                            height: (size.height * scale).rounded())
        // **W9B-3.2**：旧版聚焦式离屏绘制在 macOS 14+ 已废弃，且它会切换**全局**图形上下文；
        // 后台并发截图时会把主线程正在画的内容搅乱（实测偶发「快照半黑」）。
        // 改用 `CGContext` 离屏高质量绘制，纯局部、可并发。
        guard let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let pixelW = Int(target.width.rounded())
        let pixelH = Int(target.height.rounded())
        guard pixelW > 0, pixelH > 0,
              let ctx = CGContext(data: nil,
                                  width: pixelW,
                                  height: pixelH,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgSource, in: CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        guard let cgOut = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cgOut, size: target)
    }

    // MARK: - 冷卡真实条目预读

    /// 已缓存的冷卡条目（nil = 还没读过）。
    func cachedEntries(forPath path: String) -> [ColdEntry]? { coldEntries[path] }

    /// 后台读目录前 5 条；读完回调主线程。同一路径并发只读一次。
    func prefetchEntries(forPath path: String, completion: (([ColdEntry]) -> Void)? = nil) {
        guard !path.isEmpty else { return }
        if let cached = coldEntries[path] { completion?(cached); return }
        guard !pendingPaths.contains(path) else { return }
        pendingPaths.insert(path)
        workQueue.async { [weak self] in
            let entries = Self.readEntries(atPath: path, limit: Self.prefetchEntryLimit)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingPaths.remove(path)
                self.coldEntries[path] = entries
                completion?(entries)
            }
        }
    }

    /// 目录前 N 条：文件夹优先、再按名称自然序（与列表默认排序口径一致）。
    static func readEntries(atPath path: String, limit: Int) -> [ColdEntry] {
        let url = URL(fileURLWithPath: path)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
            return []
        }
        var rows: [ColdEntry] = []
        rows.reserveCapacity(min(limit, names.count))
        let fm = FileManager.default
        let sorted = names.sorted { lhs, rhs in
            let lDir = (try? fm.attributesOfItem(atPath: url.appendingPathComponent(lhs).path)[.type]) as? FileAttributeType == .typeDirectory
            let rDir = (try? fm.attributesOfItem(atPath: url.appendingPathComponent(rhs).path)[.type]) as? FileAttributeType == .typeDirectory
            if lDir != rDir { return lDir }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        for name in sorted where rows.count < limit {
            if name.hasPrefix(".") { continue }
            let child = url.appendingPathComponent(name)
            let attrs = try? fm.attributesOfItem(atPath: child.path)
            let isDir = (attrs?[.type] as? FileAttributeType) == .typeDirectory
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            rows.append(ColdEntry(name: name,
                                  isDirectory: isDir,
                                  sizeText: isDir ? "--" : ByteCountFormatter.string(fromByteCount: Int64(size),
                                                                                  countStyle: .file)))
        }
        return rows
    }

    // MARK: - 测试入口

    var cachedImageCountForTesting: Int { images.count }
    func cachedEntriesCountForTesting(path: String) -> Int { coldEntries[path]?.count ?? -1 }
}