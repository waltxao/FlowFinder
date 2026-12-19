import AppKit

/// v0.8.1 Task 4.2 · 目录同步工具页。
///
/// 简单包装 `FFFolderSyncCardView`：把「选目录 / 比对」接到 NSOpenPanel 与
/// `FFFolderSyncService.diff`，并把结果灌回卡片。工具页本身不做写操作。
final class FFFolderSyncToolPage {
    static let shared = FFFolderSyncToolPage()

    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?
    private let card = FFFolderSyncCardView(frame: .zero)

    private init() {
        card.onPickDirectory = { [weak self] isLeft in self?.pickDirectory(isLeft: isLeft) }
        card.onCompare = { [weak self] left, right in self?.compare(left: left, right: right) }
        view = card
    }

    @discardableResult
    func ensureLoaded() -> NSView { card }

    func attach(to host: FFPaneContentHostView) {
        self.host = host
        isAttached = true
        host.setToolContentView(card)
    }

    func detach() {
        isAttached = false
        host = nil
    }

    // MARK: - 动作

    private func pickDirectory(isLeft: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择目录"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.card.setPaths(left: isLeft ? url.path : nil,
                                right: isLeft ? nil : url.path)
            // 换目录后旧结果立刻失效，避免误导。
            self?.card.clear()
        }
    }

    private func compare(left: String, right: String) {
        do {
            let diff = try FFFolderSyncService.diff(left: left, right: right)
            card.apply(diff)
        } catch {
            // manager 是 `@MainActor`；本方法可能从后台队列被调用，显式跳到主线程。
            let message = error.localizedDescription
            DispatchQueue.main.async {
                FFGlassToast.show(kind: .error,
                                                title: "比对失败",
                                                message: message,
                                                scope: .window)
            }
        }
    }

    // MARK: - 测试钩子

    var cardViewForTesting: FFFolderSyncCardView { card }
}