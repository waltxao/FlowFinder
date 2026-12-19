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

    /// 文本类文件的图标回填（本加载器自己的去重队列）。
    ///
    /// 文本文件没有 QuickLook 缩略图，只能拿工作区图标；而工作区图标是同步查询，
    /// 所以这里同样走 `ThumbnailManager` 的后台队列，回填后写进 `images`。
    private func requestTextIcon(for path: String, size: CGFloat) {
        guard !inflight.contains(path) else { return }
        inflight.insert(path)
        ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: size) { [weak self] icon in
            guard let self else { return }
            self.inflight.remove(path)
            if let icon { self.images[path] = icon }
        }
    }

    func image(for path: String, size: CGFloat = 64) -> NSImage? {
        // Wave 2 · W2-B2：本加载器**只在主线程被调用**（SwiftUI 取值路径），
        // 因此这里绝不能直接调 `NSWorkspace.shared.icon(forFile:)` ——
        // 那是同步 LaunchServices 查询，外置卷上单次可达数十毫秒。
        // 统一改走 `ThumbnailManager`：缓存命中即刻返回，未命中返回 nil 并由
        // `requestTextIcon` 在后台取回后再交给调用方（下一帧自然拿到）。
        if Self.isTextLike(path) {
            if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: size) {
                return cached
            }
            requestTextIcon(for: path, size: size)
            return nil
        }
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
                // 无缩略图（普通文档）时回退工作区图标，避免一行空白。
                // Wave 2 · W2-B2：回退同样走 `ThumbnailManager`（后台队列 + 内存缓存），
                // 不在缩略图回调里再补一次同步 LaunchServices 查询。
                ThumbnailManager.shared.fetchWorkspaceIcon(for: key, pointSize: size) { [weak self] icon in
                    guard let self, let icon else { return }
                    self.images[key] = icon
                }
            }
        }
        return nil
    }
}
