import SwiftUI
import AppKit

/// M3（2026-11-26）· SwiftUI 卡片内容统一宿主。
///
/// 为什么需要它：真机 26112508 上，开满 4 个标签后点「插件中心」，左卡只剩卡头、
/// 正文空白或显示别的标签内容。根因不是 2 槽上限，而是所有工具卡都在抢仅有的两个
/// AppKit 文件容器（leftPaneContainer / rightPaneContainer）与全局单例 `FF*ToolPage.shared`：
/// 一张可见卡槽被复用后，容器跟着跑到别的标签卡里，卡头与内容就错位了。
///
/// 宿主让每张工具卡自带独立视图树，永不触碰文件容器。
final class FFSwiftUICardHostingView<Content: View>: NSHostingView<Content> {

    override var isOpaque: Bool { false }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 卡片自己已有圆角与描边，宿主不再叠一层背景，否则深色下会多出一条浅边。
        if #available(macOS 13.0, *) {
            sizingOptions = []
        }
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("FFSwiftUICardHostingView 不支持 IB 初始化")
    }
}

extension FFWorkspaceCardView {

    /// 把一块 SwiftUI 视图钉满卡片内容区。
    ///
    /// `tagID` 是幂等键：同一张卡重复挂同一份内容时直接返回，避免每次 relayout
    /// 都重建 SwiftUI 视图树（会丢滚动位置与 TextField 焦点）。
    func mountSwiftUIContent<Content: View>(_ view: Content, tagID: String) {
        if contentView.identifier?.rawValue == tagID, !contentView.subviews.isEmpty {
            refreshContentPlaceholder()
            return
        }
        // R00a（2026-12-03）· 补全 unmountOwnedContent()：此前只摘 SwiftUI 宿主，
        // 复用卡槽从 owned:taskCenter 切到 swiftui:search 时旧 AppKit 页留在 subviews 里，
        // 两张卡正文叠画在同一张卡内（实拍 d95da724）。
        unmountSwiftUIContent()
        unmountOwnedContent()
        purgeResidualHosts(excluding: nil)
        let host = FFSwiftUICardHostingView(rootView: view)
        contentView.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: contentView.topAnchor),
            host.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        contentView.identifier = NSUserInterfaceItemIdentifier(tagID)
        refreshContentPlaceholder()
    }

    // MARK: - P01（2026-12-03）· 卡片自带 AppKit 宿主

    /// 把一块 AppKit 视图宿主钉满卡片内容区。
    ///
    /// 与 `mountSwiftUIContent` 共用 `contentView.identifier` 这一个槽位（互斥）：
    /// 标签管理 / 任务中心 / 欢迎页仍是 AppKit 单例页，不能塞进 SwiftUI 宿主，
    /// 但也绝不能去抢 left/rightPaneContainer —— 那正是真机缺陷「卡头写标签管理、
    /// 正文是插件中心」的成因。
    func mountOwnedContent(_ host: NSView, tagID: String) {
        if contentView.identifier?.rawValue == tagID, contentView.subviews.contains(host) {
            refreshContentPlaceholder()
            return
        }
        unmountSwiftUIContent()
        unmountOwnedContent()
        purgeResidualHosts(excluding: host)
        host.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: contentView.topAnchor),
            host.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        contentView.identifier = NSUserInterfaceItemIdentifier(tagID)
        refreshContentPlaceholder()
    }

    /// 摘掉卡片自带的 AppKit 宿主（该卡改由文件容器承载时必须调用）。
    func unmountOwnedContent() {
        guard contentView.identifier?.rawValue.hasPrefix("owned:") == true else { return }
        contentView.subviews.forEach { $0.removeFromSuperview() }
        contentView.identifier = nil
        refreshContentPlaceholder()
    }

    /// 这张卡当前是否由自带 AppKit 宿主承载（测试断言用）。
    var isOwnedContentMounted: Bool {
        contentView.identifier?.rawValue.hasPrefix("owned:") == true
    }

    /// 这张卡自带的 AppKit 宿主（没有时 nil）。
    var ownedContentHost: FFPaneContentHostView? {
        guard isOwnedContentMounted else { return nil }
        return contentView.subviews.compactMap { $0 as? FFPaneContentHostView }.first
    }

    /// 摘掉 SwiftUI 内容（退出接管 / 该卡改由文件容器承载时必须调用）。
    func unmountSwiftUIContent() {
        guard contentView.identifier?.rawValue.hasPrefix("swiftui:") == true else { return }
        contentView.subviews.forEach { $0.removeFromSuperview() }
        contentView.identifier = nil
        refreshContentPlaceholder()
    }

    /// R00a · 兜底清掉所有残留宿主，保证任意时刻 `contentView.subviews.count == 1`。
    ///
    /// 正常路径下 `unmount*` 已经清干净；这里再兜一层，防的是历史上被别的路径
    /// 插进来的 AppKit 页（如工具页 attach 到卡自带 host 后又被搬走留下的空壳）。
    func purgeResidualHosts(excluding keep: NSView?) {
        contentView.subviews
            .filter { $0 !== keep }
            .forEach { $0.removeFromSuperview() }
    }

    /// 这张卡当前是否由 SwiftUI 内容承载（测试断言用）。
    var isSwiftUIContentMounted: Bool {
        contentView.identifier?.rawValue.hasPrefix("swiftui:") == true
    }
}
