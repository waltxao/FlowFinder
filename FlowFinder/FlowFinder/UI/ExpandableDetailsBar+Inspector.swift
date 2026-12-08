import Cocoa
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

extension ExpandableDetailsBar {
    // MARK: - G03C 第 4 项 · 态 4 文件夹统计回填

    /// 展开卡里文件夹的「包含项目」与「递归总大小」缓存键（= 当前扫描的路径）。
    /// 扫描代次：快速切换选中项时，迟到的结果不得覆盖新行。

    func inspectorFolderSizeText(for entry: FileEntry) -> String? {
        guard entry.isDirectory, inspectorFolderScanPath == entry.path else { return nil }
        return inspectorFolderSize
    }

    func inspectorFolderItemCountText(for entry: FileEntry) -> String? {
        guard entry.isDirectory, inspectorFolderScanPath == entry.path else { return nil }
        return inspectorFolderItemCount
    }

    /// 单选文件夹时后台统计「直接条目数 + 递归总大小」，算完回填并刷新展开卡。
    ///
    /// 为什么必须异步：`/Volumes` 上的大目录递归枚举是秒级 I/O，放在主线程会把
    /// 展开动画整段卡住（旧实现直接写死「—」，正是绕开这个代价的后果）。
    func startInspectorFolderScanIfNeeded(_ files: [FileEntry]) {
        guard files.count == 1, let folder = files.first, folder.isDirectory else {
            inspectorFolderScanPath = nil
            inspectorFolderItemCount = nil
            inspectorFolderSize = nil
            inspectorFolderScanGeneration += 1
            return
        }
        let path = folder.path
        if inspectorFolderScanPath == path, inspectorFolderItemCount != nil { return }
        inspectorFolderScanPath = path
        inspectorFolderItemCount = nil
        inspectorFolderSize = nil
        inspectorFolderScanGeneration += 1
        let generation = inspectorFolderScanGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            var count = 0
            var total: UInt64 = 0
            if let enumerator = fm.enumerator(atPath: path) {
                while let file = enumerator.nextObject() as? String {
                    count += 1
                    let full = (path as NSString).appendingPathComponent(file)
                    if let attrs = try? fm.attributesOfItem(atPath: full),
                       let size = attrs[.size] as? UInt64 {
                        total += size
                    }
                }
            }
            let countText = "\(count) 项"
            let sizeText = FFFormat.fileSize(total)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.inspectorFolderScanGeneration == generation,
                      self.inspectorFolderScanPath == path else { return }
                self.inspectorFolderItemCount = countText
                self.inspectorFolderSize = sizeText
                self.inspectorContent = FFBottomDockInspectorContent.make(
                    entries: self.selectedFiles,
                    permissions: self.selectedFiles.count == 1
                        ? (self.selectedFiles.first?.isSystemProtected == true ? "只读保护"
                            : (FileManager.default.isWritableFile(atPath: path) ? "可读写" : "只读"))
                        : nil,
                    extraSizeResolver: { [weak self] entry in self?.inspectorFolderSizeText(for: entry) },
                    folderItemCountResolver: { [weak self] entry in self?.inspectorFolderItemCountText(for: entry) },
                    imageInfoResolver: { [weak self] entry in self?.inspectorImageInfoText(for: entry) },
                    mediaDurationResolver: { [weak self] entry in self?.inspectorMediaDurationText(for: entry) },
                    archiveEntryCountResolver: { [weak self] entry in self?.inspectorArchiveEntryCountText(for: entry) })
                self.dockModel.inspectorContent = self.inspectorContent
                self.inspectorHost?.rootView = self.makeInspectorView()
            }
        }
    }

    // MARK: - M01B · 态 4 图片/媒体/压缩包元数据回填

    /// 图片「分辨率 + 色彩空间」、媒体「时长」、压缩包「包含项目」的缓存键（= 当前探测的路径）。
    /// 探测代次：快速切换选中项时，迟到的结果不得覆盖新行。

    func inspectorImageInfoText(for entry: FileEntry) -> (dimensions: String, colorSpace: String)? {
        guard !entry.isDirectory, inspectorMetaScanPath == entry.path else { return nil }
        guard let dimensions = inspectorImageDimensions else { return nil }
        return (dimensions, inspectorImageColorSpace ?? "—")
    }

    func inspectorMediaDurationText(for entry: FileEntry) -> String? {
        guard !entry.isDirectory, inspectorMetaScanPath == entry.path else { return nil }
        return inspectorMediaDuration
    }

    func inspectorArchiveEntryCountText(for entry: FileEntry) -> String? {
        guard !entry.isDirectory, inspectorMetaScanPath == entry.path else { return nil }
        return inspectorArchiveEntryCount
    }

    /// 单选图片/媒体/压缩包时后台探测真实元数据，算完回填并刷新展开卡。
    ///
    /// 为什么必须异步：CGImageSourceCreateWithURL 要读文件头、AVURLAsset 要摸容器索引、
    /// ZIP 中央目录要读到文件尾，任何一个放在主线程都会让展开动画掉帧（旧实现干脆不显示这些字段）。
    /// 三条路径都只读元数据、零像素解码、绝不解压。
    func startInspectorMetadataScanIfNeeded(_ files: [FileEntry]) {
        let group: String? = {
            guard files.count == 1, let entry = files.first, !entry.isDirectory else { return nil }
            let g = FFBottomDockInspectorContent.kindGroup(for: entry)
            return (g == "image" || g == "media" || g == "archive") ? g : nil
        }()
        guard let group, let entry = files.first else {
            inspectorMetaScanPath = nil
            inspectorImageDimensions = nil
            inspectorImageColorSpace = nil
            inspectorMediaDuration = nil
            inspectorArchiveEntryCount = nil
            inspectorMetaScanGeneration += 1
            return
        }
        let path = entry.path
        if inspectorMetaScanPath == path,
           inspectorImageDimensions != nil || inspectorMediaDuration != nil || inspectorArchiveEntryCount != nil {
            return
        }
        inspectorMetaScanPath = path
        inspectorImageDimensions = nil
        inspectorImageColorSpace = nil
        inspectorMediaDuration = nil
        inspectorArchiveEntryCount = nil
        inspectorMetaScanGeneration += 1
        let generation = inspectorMetaScanGeneration

        let apply: (String?, String?, String?, String?) -> Void = { dimensions, colorSpace, duration, entries in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.inspectorMetaScanGeneration == generation,
                      self.inspectorMetaScanPath == path else { return }
                self.inspectorImageDimensions = dimensions
                self.inspectorImageColorSpace = colorSpace
                self.inspectorMediaDuration = duration
                self.inspectorArchiveEntryCount = entries
                self.inspectorContent = FFBottomDockInspectorContent.make(
                    entries: self.selectedFiles,
                    permissions: self.selectedFiles.count == 1
                        ? (self.selectedFiles.first?.isSystemProtected == true ? "只读保护"
                            : (FileManager.default.isWritableFile(atPath: path) ? "可读写" : "只读"))
                        : nil,
                    extraSizeResolver: { [weak self] entry in self?.inspectorFolderSizeText(for: entry) },
                    folderItemCountResolver: { [weak self] entry in self?.inspectorFolderItemCountText(for: entry) },
                    imageInfoResolver: { [weak self] entry in self?.inspectorImageInfoText(for: entry) },
                    mediaDurationResolver: { [weak self] entry in self?.inspectorMediaDurationText(for: entry) },
                    archiveEntryCountResolver: { [weak self] entry in self?.inspectorArchiveEntryCountText(for: entry) })
                self.dockModel.inspectorContent = self.inspectorContent
                self.inspectorHost?.rootView = self.makeInspectorView()
            }
        }

        switch group {
        case "image":
            DispatchQueue.global(qos: .userInitiated).async {
                let info = Self.imageMetadata(at: path)
                apply(info?.dimensions, info?.colorSpace, nil, nil)
            }
        case "media":
            let url = URL(fileURLWithPath: path)
            Task.detached(priority: .userInitiated) {
                let duration = try? await AVURLAsset(url: url).load(.duration)
                // `try?` 与 `.load` 各自可能给 nil，两层 Optional 用 flatMap 压平。
                let text: String? = duration.flatMap { Self.durationText(seconds: CMTimeGetSeconds($0)) }
                apply(nil, nil, text, nil)
            }
        default:
            DispatchQueue.global(qos: .userInitiated).async {
                let count = Self.zipEntryCount(at: path)
                apply(nil, nil, nil, count.map { String($0) + " 项" })
            }
        }
    }

    /// 只读图片文件头取像素宽高与色彩空间（CGImageSourceCopyPropertiesAtIndex 不解码像素）。
    nonisolated static func imageMetadata(at path: String) -> (dimensions: String, colorSpace: String)? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        guard let width, let height, width > 0, height > 0 else { return nil }
        let profile = (props[kCGImagePropertyProfileName] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let colorSpace: String
        if let profile, !profile.isEmpty {
            colorSpace = Self.shortColorSpaceName(profile)
        } else if let model = props[kCGImagePropertyColorModel] as? String, !model.isEmpty {
            colorSpace = model
        } else {
            colorSpace = "—"
        }
        return (String(width) + " × " + String(height), colorSpace)
    }

    /// ICC 描述串压缩成用户认得的名字（Display P3 / sRGB / Adobe RGB…），认不出就原样截短。
    nonisolated static func shortColorSpaceName(_ profile: String) -> String {
        let lower = profile.lowercased()
        if lower.contains("display p3") || lower.contains("p3") { return "Display P3" }
        if lower.contains("srgb") { return "sRGB" }
        if lower.contains("adobe rgb") { return "Adobe RGB" }
        if lower.contains("generic rgb") { return "Generic RGB" }
        if lower.contains("gray") { return "Grayscale" }
        return profile.count > 24 ? String(profile.prefix(24)) : profile
    }

    /// 秒数 → 02:14 / 1:02:14。
    nonisolated static func durationText(seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// 只读 ZIP 的 EOCD（中央目录结尾记录）拿条目总数；非 ZIP / 读不到返回 nil，绝不解压。
    nonisolated static func zipEntryCount(at path: String) -> Int? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 22 else { return nil }
        let tailLength = min(Int(size), 66_000)
        let offset = size - UInt64(tailLength)
        guard (try? handle.seek(toOffset: offset)) != nil,
              let tail = try? handle.read(upToCount: tailLength), tail.count >= 22
        else { return nil }
        var index = tail.count - 22
        while index >= 0 {
            if tail[index] == 0x50, tail[index + 1] == 0x4b,
               tail[index + 2] == 0x05, tail[index + 3] == 0x06 {
                let low = Int(tail[index + 10]) | (Int(tail[index + 11]) << 8)
                let high = Int(tail[index + 12]) | (Int(tail[index + 13]) << 8)
                return high << 16 | low
            }
            index -= 1
        }
        return nil
    }

    func makeInspectorView() -> FFBottomDockInspectorView {
        FFBottomDockInspectorView(
            model: dockModel,
            content: inspectorContent,
            thumbnail: bigIconView.image,
            thumbEdge: Binding(
                get: { [weak self] in self?.inspectorThumbEdge
                    ?? FFBottomDockInspectorMetrics.defaultThumbEdge },
                set: { [weak self] value in
                    guard let self else { return }
                    self.inspectorThumbEdge = value
                    // F05：缩略图尺寸持久化（旧实现只在内存里活一轮，重开窗口就回到 84pt）。
                    Defaults[.inspectorThumbEdge] = Double(value)
                }
            ),
            cardWidth: bounds.width,
            activeTagColors: inspectorActiveTags,
            comment: entry.map { Self.inspectorComment(for: $0.path) } ?? "",
            onCollapse: { [weak self] in self?.setExpandedIfPossible(false) },
            onToggleTag: { [weak self] hex in self?.toggleInspectorTag(hex) },
            onCommitComment: { [weak self] text in self?.commitInspectorComment(text) },
            onQuickLook: { [weak self] in self?.requestInspectorQuickLook() },
            onRename: { [weak self] newName in
                guard let self, let path = self.entry?.path else { return }
                self.onRename?(path, newName)
            },
            onAction: { [weak self] action in self?.performInspectorAction(action) }
        )
    }

    /// 收起详情（与点击拉手同一出口，但不走 toggle 以免展开态点击反而再展开）。
    func setExpandedIfPossible(_ expanded: Bool) {
        guard expanded != (tierState.tier != .collapsed) else { return }
        tierState.snap(to: expanded ? FFDockLayoutContract.expandedHeight
                                    : FFDockLayoutContract.collapsedHeight,
                       paneHeight: superview?.bounds.height ?? 900)
        applyTier(animated: true)
    }

    /// 标签切换：Finder 7 色是互斥的，再次点击已命中的颜色即移除。
    func toggleInspectorTag(_ hex: String) {
        guard let path = entry?.path else { return }
        let canonical = FFTagColorPalette.normalizedHex(hex)
        guard !canonical.isEmpty else { return }
        let has = selectedFiles.first?.tags.contains {
            FFTagColorPalette.normalizedHex($0.color).caseInsensitiveCompare(canonical) == .orderedSame
        } ?? false
        let name = TagColor.fromHex(canonical).displayName
        if has { onRemoveTagRequest?(path, name) } else { onAddTagRequest?(path, name) }
        refreshInspectorContent()
    }

    /// 注释写入 Finder 注释（kMDItemFinderComment 走 xattr，失败静默不阻塞 UI）。
    func commitInspectorComment(_ text: String) {
        guard let path = entry?.path else { return }
        let key = "com.apple.metadata:kMDItemFinderComment"
        if text.isEmpty {
            _ = removexattr(path, key, 0)
        } else if let data = try? PropertyListSerialization.data(fromPropertyList: text,
                                                               format: .binary, options: 0) {
            data.withUnsafeBytes { _ = setxattr(path, key, $0.baseAddress, data.count, 0, 0) }
        }
    }

    /// 读回 Finder 注释（读不到就空串，绝不伪造）。
    static func inspectorComment(for path: String) -> String {
        let key = "com.apple.metadata:kMDItemFinderComment"
        let size = getxattr(path, key, nil, 0, 0, 0)
        guard size > 0 else { return "" }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, key, $0.baseAddress, size, 0, 0) }
        guard read > 0,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let text = plist as? String else { return "" }
        return text
    }

    /// L04（Plan 09 · M2）：单击缩略图打开的是 **FlowFinder 内置预览卡片**，不是系统 QuickLook。
    ///
    /// 旧实现发 `.fileListRequestQuickLook` 通知，落到 `handleQuickLook()` —— 那条链开的是
    /// **系统 QuickLook 面板**（浮在所有窗口之上、不属于卡片体系）。用户点的是「这张卡里的
    /// 缩略图」，期望的是「在卡片流里开一张能并排看的预览卡」，而不是一个盖住全屏的系统浮层。
    /// 现在改走 `onOpenPreviewCard` 出口（由控制器接到真实预览卡链路：可锁卡并排多实例）。
    func requestInspectorQuickLook() {
        guard let path = entry?.path else { return }
        if let openPreview = onOpenPreviewCard {
            openPreview([path], 0)
            return
        }
        // 兜底：没有注入预览卡出口时（历史单测 / 极端时序）仍退回系统 QuickLook，
        // 但这条路径不再是生产主链。
        NotificationCenter.default.post(name: .fileListRequestQuickLook, object: self,
                                        userInfo: ["path": path])
    }

    /// 态 4 顶部圆钮 → 复用既定动作链（与右键菜单同一套出口，不新开路径）。
    /// F05 真缺陷修复：旧实现在 `.paste / .cut / .moveTo` 三支上是空 `break` ——
    /// 245pt 展开卡顶部点剪切 / 粘贴 / 移动到毫无反应。
    /// 现在三支各自接到真实出口（由 MainWindowController 接到既有菜单动作，不新造 IO 路径）。
    func performInspectorAction(_ action: FFBottomDockAction) {
        switch action {
        case .copy: compactCopyTapped()
        case .trash: onDeleteRequest?()
        case .rename: beginEditingName()
        case .share: requestInspectorShare()
        case .showInfo: onInspectorShowInfo?()
        case .cut: onInspectorCut?()
        case .paste: onInspectorPaste?()
        case .moveTo: onInspectorMoveTo?()
        }
    }

    func requestInspectorShare() {
        guard !selectedFiles.isEmpty else { return }
        let urls = selectedFiles.map { URL(fileURLWithPath: $0.path) }
        NSSharingServicePicker(items: urls).show(relativeTo: bounds, of: self, preferredEdge: .minY)
    }

}
