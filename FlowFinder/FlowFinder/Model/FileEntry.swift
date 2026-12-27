import Foundation

/// Represents a file or directory entry in the file system
public struct FileEntry: Identifiable, Equatable, Hashable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let isFile: Bool
    public let isSymlink: Bool
    public let isHidden: Bool
    public let isSystemProtected: Bool
    public let size: UInt64
    public let modificationDate: Date
    public let creationDate: Date
    public var tags: [Tag]

    /// File extension derived from the name (if any)
    public var fileExtension: String {
        let url = URL(fileURLWithPath: name)
        return url.pathExtension.lowercased()
    }

    /// Display name (name without extension for files)
    public var displayName: String {
        if isDirectory { return name }
        let url = URL(fileURLWithPath: name)
        return url.deletingPathExtension().lastPathComponent
    }

    /// Human-readable file kind description
    public var kindDescription: String {
        // B14（Plan 08 · M4）：.app 是**目录**，旧实现一律返回「文件夹」——
        // 底坞与详情栏把「Google Chrome.app」描述成文件夹，与访达口径相反。
        if isDirectory {
            return fileExtension == "app" ? "应用程序" : "文件夹"
        }
        let ext = fileExtension
        let kinds: [String: String] = [
            "jpg": "JPEG 图像", "jpeg": "JPEG 图像", "png": "PNG 图像",
            "gif": "GIF 图像", "pdf": "PDF 文档", "txt": "纯文本",
            "md": "Markdown", "html": "HTML", "css": "CSS",
            "js": "JavaScript", "json": "JSON", "xml": "XML",
            "zip": "ZIP 压缩包", "mp3": "MP3 音频", "mp4": "MP4 视频",
            "mov": "QuickTime 视频", "doc": "Word 文档", "docx": "Word 文档",
            "xls": "Excel 表格", "xlsx": "Excel 表格",
            "ppt": "PowerPoint", "pptx": "PowerPoint",
            "app": "应用程序", "dmg": "磁盘映像",
        ]
        return kinds[ext] ?? (ext.isEmpty ? "文件" : "\(ext.uppercased()) 文件")
    }

    /// Initialize from FFI reference
    public init(from ref: FFEntryRef) {
        self.path = String(cString: ref.path)
        self.name = String(cString: ref.name)
        self.isDirectory = ref.isDir
        self.isFile = ref.isFile
        self.isSymlink = ref.isSymlink
        self.isHidden = ref.isHidden
        self.isSystemProtected = ref.isSystemProtected
        self.size = ref.size
        self.modificationDate = Date(timeIntervalSince1970: TimeInterval(ref.modified))
        self.creationDate = Date(timeIntervalSince1970: TimeInterval(ref.created))
        self.tags = []
    }

    /// Convenience initializer
    public init(
        path: String, name: String, isDirectory: Bool, isFile: Bool = true,
        isSymlink: Bool = false, isHidden: Bool = false, isSystemProtected: Bool = false,
        size: UInt64 = 0, modificationDate: Date = Date(), creationDate: Date = Date(),
        tags: [Tag] = []
    ) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.isFile = isFile
        self.isSymlink = isSymlink
        self.isHidden = isHidden
        self.isSystemProtected = isSystemProtected
        self.size = size
        self.modificationDate = modificationDate
        self.creationDate = creationDate
        self.tags = tags
    }

    /// Formatted file size string (e.g., "1.5 MB", "4 KB", "0 bytes")
    public var formattedSize: String {
        guard !isDirectory else { return "--" }
        let byteCountFormatter = ByteCountFormatter()
        byteCountFormatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        byteCountFormatter.countStyle = .file
        return byteCountFormatter.string(fromByteCount: Int64(size))
    }

    /// Formatted modification date string（详情栏用：2026年8月2日 14:30）
    public var formattedModificationDate: String {
        return FFFormat.date(modificationDate)
    }

    /// 列表「修改日期」列专用：Finder 相对格式（今天 21:17 / 昨天 22:27 / 2026/11/28 22:27）。
    ///
    /// 与详情栏的 `formattedModificationDate` 分开是刻意的：详情栏空间足够，
    /// 完整年月日更好读；列表列宽有限，相对词能省下 3~4 个字符且扫读更快。
    public var formattedListModificationDate: String {
        return FFFormat.dateFinderRelative(modificationDate)
    }

    /// Formatted creation date string
    public var formattedCreationDate: String {
        return FFFormat.date(creationDate)
    }

    /// 列表元信息行：`1.2 MB · 10月18日 14:32`
    ///
    /// 规格见 `docs/PLAN-2026-10-19.md` §3.7：固定两项「大小 · 修改时间」。
    /// 目录没有有意义的字节数（`formattedSize` 返回 `--`），此情况下只显示修改时间，
    /// 避免出现 `-- · 10月18日 14:32` 这种看起来像数据缺失的写法。
    public var formattedMetaLine: String {
        let date = FFFormat.dateCompact(modificationDate)
        guard !isDirectory else { return date }
        let size = formattedSize
        guard size != "--" else { return date }
        return "\(size) · \(date)"
    }

    /// Sort-friendly name (directories first, then alphabetically)
    public var sortName: String {
        // 文件夹置顶由 FFSortPolicy 负责；这里只提供纯名称，避免两处同时决定顺序。
        return name.lowercased()
    }
}


extension FileEntry {
    static func selectionRoots(_ entries: [FileEntry]) -> [FileEntry] {
        let parents = Set(entries.filter { $0.isDirectory && !$0.isSymlink }.map { $0.path })
        var seen = Set<String>()
        return entries.filter { entry in
            guard seen.insert(entry.path).inserted else { return false }
            var path = (entry.path as NSString).deletingLastPathComponent
            while path.count > 1 {
                if parents.contains(path) { return false }
                path = (path as NSString).deletingLastPathComponent
            }
            return true
        }
    }
}
