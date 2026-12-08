import SwiftUI
import AppKit

/// R08a（2026-12-03，Plan 05）· 查重工作台 7D 的异步缩略图（宽卡左组列 / 预览舞台共用）。
///
/// 为什么不直接在 View 里调 `ThumbnailManager`：它走 `@escaping` 回调、只回主线程一次，
/// 而 SwiftUI 每次 body 重算都会重新发起请求。这里用一个小 ObservableObject 缓存，
/// 让同一路径只生成一次；`QLThumbnailGenerator` 仍由 ThumbnailManager 内部封装，
/// 不在这里手搓 QuickLook。
@MainActor
final class FFDedupThumbnailLoader: ObservableObject {
    static let shared = FFDedupThumbnailLoader()

    @Published private(set) var images: [String: NSImage] = [:]
    private var inflight: Set<String> = []

    /// S07（2026-12-04，Plan 06）· 纯文本类文件判定。
    ///
    /// 为什么需要：QuickLook 对 .txt / .md / .json 给的是一张**白纸**缩略图，
    /// 白纸必须理解成「不可用」，否则槽位里就是一个与卡片底色几乎同值的空白方块，
    /// 真机上读作「图标丢了」。这类文件统一回退系统多色文件图标。
    static let textLikeExtensions: Set<String> = [
        "txt", "md", "markdown", "json", "yaml", "yml", "xml", "csv",
        "log", "swift", "rs", "js", "ts", "py", "sh", "html", "css", "toml", "ini"
    ]

    static func isTextLike(_ path: String) -> Bool {
        textLikeExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// S07：纯文本文件的前 N 行（右侧大预览用；读不到就返回空数组，由视图回落图标）。
    /// 上限 20 行 / 4 KB —— 组列里滚动重算时不会因为一个大日志把主线程拖住。
    static func textPreview(for path: String, maxLines: Int = 20) -> [String] {
        guard isTextLike(path),
              let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return [] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096), !data.isEmpty else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(maxLines)
            .map { String($0) }
    }

    func image(for path: String, size: CGFloat = 64) -> NSImage? {
        // S07：文本类文件不走 QuickLook（它只会回一张白纸），直接用系统文件图标。
        if Self.isTextLike(path) { return NSWorkspace.shared.icon(forFile: path) }
        if let hit = images[path] { return hit }
        guard !inflight.contains(path) else { return nil }
        inflight.insert(path)
        let key = path
        ThumbnailManager.shared.generateThumbnail(path: path,
                                                  size: CGSize(width: size * 2, height: size * 2)) { [weak self] image in
            guard let self else { return }
            self.inflight.remove(key)
            if let image {
                self.images[key] = image
            } else {
                // 无缩略图（普通文档）时回退系统文件图标，避免一行空白。
                self.images[key] = NSWorkspace.shared.icon(forFile: key)
            }
        }
        return nil
    }
}
