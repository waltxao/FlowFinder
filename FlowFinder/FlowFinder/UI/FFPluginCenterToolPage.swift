import AppKit

/// v0.8.1 Phase 6 · Task 6.1 · 插件中心工具页。
///
/// 与其它工具页同构：标签激活时把卡片装进面板宿主，关闭标签只摘不销毁；
/// 扫描在 `show()` 时按需触发（用户打开卡片就是要看当前装了什么）。
final class FFPluginCenterToolPage {
    static let shared = FFPluginCenterToolPage()

    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?
    private let card = FFPluginCenterCardView(frame: .zero)
    private let hostManager: FFPluginHostManager

    /// 测试可注入宿主管理器（默认用单例）。
    init(hostManager: FFPluginHostManager = .shared) {
        self.hostManager = hostManager
        card.onRescan = { [weak self] in self?.refresh() }
        card.onRevealFolder = { [weak self] in self?.revealPluginFolder() }
        view = card
    }

    @discardableResult
    func ensureLoaded() -> NSView {
        refresh()
        return card
    }

    func attach(to host: FFPaneContentHostView) {
        self.host = host
        isAttached = true
        _ = ensureLoaded()
        host.setToolContentView(card)
    }

    func detach() {
        isAttached = false
        host = nil
    }

    /// 重新扫描并刷新卡片。
    func refresh() {
        let report = hostManager.scan()
        card.apply(report, rootPath: hostManager.root.path)
        FFDebug.log("[PLUGIN] 扫描完成：\(report.summaryText)")
    }

    /// 打开插件目录；不存在就先建出来（用户接下来要往这里拖文件夹）。
    private func revealPluginFolder() {
        let url = hostManager.root
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - 测试钩子

    var cardForTesting: FFPluginCenterCardView { card }
}
