import AppKit
import SwiftUI

/// Plan 10A · T6：设置 / 任务中心在「非卡片流」工具标签里的 SwiftUI 宿主。
///
/// 背景：旧实现把这两张卡的工具标签接到 `FFSettingsToolPage` / `FFTaskCenterToolPage`
/// 两个 AppKit 单例页上（合计 462 行手排视图 + 借独立窗口 contentView 的历史包袱）。
/// 卡片流接管后正文早已是 `FFSettingsCardSwiftUIView` / `FFTaskCenterCardSwiftUIView`，
/// 只有「关掉卡片流」这条遗留路径还在用 AppKit 页 —— 于是同一份设置有两套实现、两个真源。
///
/// 现在两条路径共用同一张 SwiftUI 卡：本宿主只负责把它塞进 `FFPaneContentHostView`，
/// 不持有任何业务状态（分类选中 / 历史栈 / AI 配置全在视图自己的 `@State` 与
/// `FFSettingsNavigationState` 里），因此不存在「两个实例读到不同状态」的窗口。
final class FFSettingsPaneHost {
    static let shared = FFSettingsPaneHost()

    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?
    private var hosting: NSHostingView<FFSettingsCardSwiftUIView>?

    private init() {}

    /// 惰性建视图（与旧工具页同语义：第一次 attach 才建）。
    @discardableResult
    func ensureLoaded() -> NSView {
        if let hosting { return hosting }
        let view = NSHostingView(rootView: FFSettingsCardSwiftUIView { enabled in
            // 与卡片流里的设置卡走同一条 Kill Switch 出口。
            FFLocalAIKillSwitch.shared.apply(enabled: enabled)
        })
        view.translatesAutoresizingMaskIntoConstraints = false
        hosting = view
        return view
    }

    /// 测试钩子：已装配的视图（nil = 尚未构建）。
    var viewForTesting: NSView? { hosting }

    func attach(to host: FFPaneContentHostView) {
        let view = ensureLoaded()
        self.host = host
        isAttached = true
        host.setToolContentView(view)
    }

    func detach() {
        guard isAttached, let view = hosting else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
    }
}

/// 任务中心同构宿主（正文与卡片流里的任务卡完全同一张）。
final class FFTaskCenterPaneHost {
    static let shared = FFTaskCenterPaneHost()

    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?
    private var hosting: NSHostingView<FFTaskCenterCardSwiftUIView>?

    private init() {}

    @discardableResult
    func ensureLoaded() -> NSView {
        if let hosting { return hosting }
        // 卡头「在 Finder 中显示」回调必须接上：不接等于按钮点了没反应（空壳）。
        var view = FFTaskCenterCardSwiftUIView()
        view.onReveal = { [weak self] path in
            (self?.host?.window?.windowController as? MainWindowController)?.revealTaskLocation(path: path)
        }
        let hosting = NSHostingView(rootView: view)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        self.hosting = hosting
        return hosting
    }

    /// 测试钩子：已装配的视图（nil = 尚未构建）。
    var viewForTesting: NSView? { hosting }

    func attach(to host: FFPaneContentHostView) {
        let view = ensureLoaded()
        self.host = host
        isAttached = true
        host.setToolContentView(view)
    }

    func detach() {
        guard isAttached, let view = hosting else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
    }
}