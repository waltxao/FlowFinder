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
        if clippedContentView.identifier?.rawValue == tagID, !clippedContentView.subviews.isEmpty {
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
        // Plan 10C-R3 · A2（2026-12-09）：四边钉死之外再压一轮 intrinsic，防「托管视图飘到卡外」。
        //
        // 病根（真机 `R5a-settings.png` 里顶栏上方那块白方块）：`NSHostingView` 的
        // intrinsic size 由 SwiftUI 内容反推；`sizingOptions = []` 只关掉「反推宿主
        // 尺寸」，但在**容器自身宽度为 0 的首帧**，Auto Layout 仍会先按 intrinsic 给
        // 一个临时 frame，那一帧里托管层可能被画到 `clippedContentView` 的圆角裁切之外
        // （卡顶之上 = 顶栏区域），读作一块无归属的白。
        // 对冲手段：把宿主的 hugging / compression-resistance 全部降到 `.defaultLow`，
        // 于是「钉满四边」的四条 `required` 约束永远赢过 intrinsic —— 宿主不会
        // 反过来要求更大尺寸，也就不会把内容画到卡外。
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        host.setContentHuggingPriority(.defaultLow, for: .vertical)
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        clippedContentView.addSubview(host)
        let top = host.topAnchor.constraint(equalTo: clippedContentView.topAnchor)
        let leading = host.leadingAnchor.constraint(equalTo: clippedContentView.leadingAnchor)
        let trailing = host.trailingAnchor.constraint(equalTo: clippedContentView.trailingAnchor)
        let bottom = host.bottomAnchor.constraint(equalTo: clippedContentView.bottomAnchor)
        // 四条都必须 `required`：任何一条被降级都会让宿主按 intrinsic 撑开，
        // 于是「内容宽 > 容器宽」时托管层溢出到卡右沿外（真机 = 顶栏上方白块）。
        NSLayoutConstraint.activate([top, leading, trailing, bottom])
        clippedContentView.identifier = NSUserInterfaceItemIdentifier(tagID)
        refreshContentPlaceholder()
    }

    // MARK: - P01（2026-12-03）· 卡片自带 AppKit 宿主

    /// 把一块 AppKit 视图宿主钉满卡片内容区。
    ///
    /// 与 `mountSwiftUIContent` 共用 `clippedContentView.identifier` 这一个槽位（互斥）：
    /// 标签管理 / 任务中心 / 欢迎页仍是 AppKit 单例页，不能塞进 SwiftUI 宿主，
    /// 但也绝不能去抢 left/rightPaneContainer —— 那正是真机缺陷「卡头写标签管理、
    /// 正文是插件中心」的成因。
    func mountOwnedContent(_ host: NSView, tagID: String) {
        if clippedContentView.identifier?.rawValue == tagID, clippedContentView.subviews.contains(host) {
            refreshContentPlaceholder()
            return
        }
        unmountSwiftUIContent()
        unmountOwnedContent()
        purgeResidualHosts(excluding: host)
        host.translatesAutoresizingMaskIntoConstraints = false
        clippedContentView.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: clippedContentView.topAnchor),
            host.leadingAnchor.constraint(equalTo: clippedContentView.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: clippedContentView.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: clippedContentView.bottomAnchor),
        ])
        clippedContentView.identifier = NSUserInterfaceItemIdentifier(tagID)
        refreshContentPlaceholder()
    }

    /// 摘掉卡片自带的 AppKit 宿主（该卡改由文件容器承载时必须调用）。
    func unmountOwnedContent() {
        guard clippedContentView.identifier?.rawValue.hasPrefix("owned:") == true else { return }
        clippedContentView.subviews.forEach { $0.removeFromSuperview() }
        clippedContentView.identifier = nil
        refreshContentPlaceholder()
    }

    /// 这张卡当前是否由自带 AppKit 宿主承载（测试断言用）。
    var isOwnedContentMounted: Bool {
        clippedContentView.identifier?.rawValue.hasPrefix("owned:") == true
    }

    /// 这张卡自带的 AppKit 宿主（没有时 nil）。
    var ownedContentHost: FFPaneContentHostView? {
        guard isOwnedContentMounted else { return nil }
        return clippedContentView.subviews.compactMap { $0 as? FFPaneContentHostView }.first
    }

    /// 摘掉 SwiftUI 内容（退出接管 / 该卡改由文件容器承载时必须调用）。
    func unmountSwiftUIContent() {
        guard clippedContentView.identifier?.rawValue.hasPrefix("swiftui:") == true else { return }
        clippedContentView.subviews.forEach { $0.removeFromSuperview() }
        clippedContentView.identifier = nil
        refreshContentPlaceholder()
    }

    /// R00a · 兜底清掉所有残留宿主，保证任意时刻 `clippedContentView.subviews.count == 1`。
    ///
    /// 正常路径下 `unmount*` 已经清干净；这里再兜一层，防的是历史上被别的路径
    /// 插进来的 AppKit 页（如工具页 attach 到卡自带 host 后又被搬走留下的空壳）。
    func purgeResidualHosts(excluding keep: NSView?) {
        clippedContentView.subviews
            .filter { $0 !== keep }
            .forEach { $0.removeFromSuperview() }
    }

    /// 这张卡当前是否由 SwiftUI 内容承载（测试断言用）。
    var isSwiftUIContentMounted: Bool {
        clippedContentView.identifier?.rawValue.hasPrefix("swiftui:") == true
    }

    /// P2-10：非目录工具卡纳入窗口 keyViewLoop 的焦点落点。
    /// SwiftUI 工具卡取 mounted 的宿主视图；自带 AppKit 宿主的工具卡取该宿主。
    var keyViewFocusTarget: NSView? {
        if isSwiftUIContentMounted {
            return clippedContentView.subviews.first { !$0.isHidden }
        }
        if let owned = ownedContentHost { return owned }
        return nil
    }
}
