import SwiftUI
import AppKit

/// 异步工作区图标（SwiftUI）。
///
/// **为什么必须有它**：`NSWorkspace.shared.icon(forFile:)` 是同步的 LaunchServices 查询，
/// 在外置卷 / 网络卷 / TCC 未授权路径上单次可达数十毫秒。放进 SwiftUI `body` 里，
/// 一次滚动或一次 `@State` 变化就会连着查十几条 —— 主线程直接掉帧，真机读作「卡一下」。
///
/// 取值策略与列表（`FileListView` / `FileGridView`）完全一致：
/// 1. 先查 `ThumbnailManager.shared.cachedWorkspaceIcon`（纯内存查表，微秒级）；
/// 2. 未命中先渲染一个 SF Symbol 占位（保证首帧布局稳定，不跳宽）；
/// 3. 在 `.task(id:)` 里走 `fetchWorkspaceIcon` 的后台队列取真图，回来替换 `@State`。
///
/// `.task(id: path)` 的取消语义也恰好是我们要的：路径一变，上一个任务自动取消，
/// 慢盘上那条迟到的回填不会盖到新行上。
struct FFAsyncIconView: View {

    /// 文件 / 目录的绝对路径。
    let path: String
    /// 期望边长（point）。
    let size: CGFloat
    /// 占位块颜色。
    ///
    /// 曾经还有一个 `placeholderSymbol` 参数（未命中时先显示 SF Symbol）。
    /// Wave 2 起占位改成中性圆角块，参数随之删除 —— 留着它就是死参数，
    /// 调用方会以为自己设的符号会生效。
    var placeholderColor: Color = .secondary

    @State private var image: NSImage?
    @State private var revision = 0

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                // 占位用**中性圆角块**而不是 SF Symbol：
                // 带语义的占位（比如通用文件夹图标）会让用户以为「这个文件就是那类」，
                // 等真图标回填反而像内容变了。圆角走 `.continuous`，与真实图标同族。
                RoundedRectangle(cornerRadius: size * FFDockPlaceholderIcon.cornerRadiusRatio,
                                 style: .continuous)
                    .fill(placeholderColor.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * FFDockPlaceholderIcon.cornerRadiusRatio,
                                       style: .continuous)
                            .strokeBorder(placeholderColor.opacity(0.22), lineWidth: 1)
                    )
            }
        }
        .frame(width: size, height: size)
        // 首帧就取缓存（同步、只查内存表），避免已知图标也先闪一下占位。
        .onAppear { image = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: size) }
        .onReceive(NotificationCenter.default.publisher(for: ThumbnailManager.workspaceIconsChanged)) { note in
            if let changed = note.userInfo?["path"] as? String, changed != path { return }
            revision &+= 1
        }
        .task(id: "\(revision)-\(size)-\(path)") {
            if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: size) {
                image = cached
                return
            }
            // `fetchWorkspaceIcon` 的回调保证在主线程，且同路径并发请求会被合并。
            // 这里用 continuation 桥成 async，让 `.task` 的取消语义生效。
            let fetched: NSImage? = await withCheckedContinuation { cont in
                ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: size) { image in
                    cont.resume(returning: image)
                }
            }
            guard !Task.isCancelled else { return }
            image = fetched
        }
    }
}

/// 异步文件/图片缩略图（SwiftUI）：优先使用 `ThumbnailManager` 的 QuickLook 真实缩略图
/// （图片显示真实照片缩略图，文档显示首页微缩预览，文件夹显示系统图标），未命中时平滑回退到工作区图标。
struct FFAsyncThumbnailView: View {
    let path: String
    let size: CGSize
    var cornerRadius: CGFloat = 5

    var inStack = false
    @State private var revision = 0
    @State private var loaded: (path: String, image: NSImage)?

    var body: some View {
        Group {
            if let loaded, loaded.path == path {
                let image = loaded.image
                let fitted = FFThumbnailGeometry.fit(image.size, in: CGRect(origin: .zero, size: size))
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fitted.width, height: fitted.height)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 0.5)
                    )
            }
        }
        .frame(width: size.width, height: size.height, alignment: inStack ? .bottom : .center)
        .onReceive(NotificationCenter.default.publisher(for: ThumbnailManager.workspaceIconsChanged)) { note in
            if let changed = note.userInfo?["path"] as? String, changed != path { return }
            revision &+= 1
        }
        .task(id: "\(revision)-\(size)-\(path)") {
            let side = max(size.width, size.height)
            let request = CGSize(width: side, height: side)
            let thumb: NSImage? = await withCheckedContinuation { cont in
                ThumbnailManager.shared.generateStackThumbnail(path: path, size: request) {
                    cont.resume(returning: $0)
                }
            }
            guard !Task.isCancelled else { return }
            if let thumb {
                loaded = (path, thumb)
                return
            }
            let icon: NSImage? = await withCheckedContinuation { cont in
                ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: side) {
                    cont.resume(returning: $0)
                }
            }
            guard !Task.isCancelled else { return }
            loaded = icon.map { (path, $0) }
        }
    }
}
