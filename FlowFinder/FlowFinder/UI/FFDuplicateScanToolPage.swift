import AppKit

/// L1 第三轴批 1：查重工具页。
///
/// 复用 `DuplicateScanWindowController.shared` 的内容视图（与 `FFSettingsToolPage`
/// 同一范式）：标签页激活时把视图 reparent 进面板宿主，关闭最后一个标签时还回独立窗。
/// 独立窗的两个 `showWindow*` 入口开头会先 `detach()`，因此 13 个既有测试文件零改动。
final class FFDuplicateScanToolPage {
    static let shared = FFDuplicateScanToolPage()

    private let controller = DuplicateScanWindowController.shared
    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?

    /// 菜单入口写入的当前活动面板目录；attach 时消费一次。
    var pendingScanPath: String?

    // MARK: - v0.8.1 Task 4.4 卡片模式

    /// 卡片模式内容视图（设置卡片 / 查重卡片）。为 nil 时走既有的 Windows 版内容。
    ///
    /// 只做「换内容」——标签、放置策略、去重规则全部复用既有链路，
    /// 因此 13 个既有测试文件与本页的所有调用点零改动。
    private(set) var cardView: NSView?
    /// 卡片模式下来源说明（显示在卡片摘要里）。
    private(set) var cardScope: String?

    var isCardModeForTesting: Bool { cardView != nil }
    /// 已发起的卡片扫描次数（判别重扫按钮是否真的接到扫描）。
    private(set) var cardScanCount = 0
    var cardScanCountForTesting: Int { cardScanCount }
    var cardScopeForTesting: String? { cardScope }

    /// 切到卡片模式：下一次 attach（或立即，若已挂载）呈现这张卡。
    func useCard(_ card: NSView, scope: String? = nil) {
        cardView = card
        cardScope = scope
        if isAttached, let host {
            host.setToolContentView(card)
        }
    }

    /// 卡片模式专用：直接在卡片里跑一次扫描（真实 BLAKE3 后端，后台线程）。
    ///
    /// 卡片只承载「摘要 / 策略 / 保留守卫」，扫描与分组仍由 `DuplicateScanBridge`
    /// 完成；完成后按组灌进 `FFDedupCardView`。移入废纸篓由调用方注入的
    /// `onTrashMarked` 决定（必须走 FileManager.trashItem + FFCopyUndo）。
    func runCardScan(scope: String, card: FFDedupCardView, completion: (() -> Void)? = nil) {
        cardScanCount += 1
        card.apply(groups: [])
        DuplicateScanBridge.shared.scanDuplicates(
            path: scope,
            progressHandler: { _, _ in },
            groupHandler: { group in
                let copies = group.files.enumerated().map { index, file in
                    FFDedupCopyModel(
                        id: group.id + "#" + String(index),
                        path: file.path,
                        modifiedText: Self.dateText(file.modified),
                        isKept: index == 0, modified: file.modified
                    )
                }
                let firstName = group.files.first.map { ($0.path as NSString).lastPathComponent } ?? ""
                // S07（2026-12-04，Plan 06）：组标题直接给**真实文件名**，不再前置
                // 「N 个相同文件 · 」—— 数量已由副行「×N 份」表达，前缀只会把真名挤到
                // 截断位（真机 09 图读到的是「2 个相同…-01.png」）。空名回落通用文案，
                // 不出现一个只有「×2 份」没有名字的孤行。
                let model = FFDedupGroupModel(
                    id: group.id,
                    title: firstName.isEmpty ? "未命名文件" : firstName,
                    hashText: String(group.hash.prefix(10)),
                    sizeBytes: Int64(group.size),
                    copies: copies
                )
                DispatchQueue.main.async {
                    // 增量建行：不再整批重灌（见 FFDedupCardView.appendGroups 注释）。
                    card.appendGroups([model])
                }
            },
            completion: { _ in
                DispatchQueue.main.async { completion?() }
            }
        )
    }

    /// 建一张接好全部回调的查重卡（顶栏放大镜与工具页共用唯一入口）。
    ///
    /// v0.8.1 取证轮补：此前只接 onTrashMarked，重扫按钮的 onRescan 从未赋值，
    /// 真机上点它没有任何反应（磁盘已变、卡片仍显示旧分组）。这里把两条回调一起接上。
    func makeCard(scope: String) -> FFDedupCardView {
        let card = FFDedupCardView(frame: .zero)
        wireCard(card, scope: scope)
        return card
    }

    /// 给卡片接回调：移入废纸篓 + 重扫。
    func wireCard(_ card: FFDedupCardView, scope: String) {
        card.onTrashMarked = { [weak self, weak card] paths in
            guard let self, let card else { return }
            let result = self.trashMarkedCopies(paths)
            if let failure = result.failure {
                NSSound.beep()
                FFDebug.log("[DEDUP] " + failure)
            }
            if result.failure == nil {
                let current = self.cardScope ?? scope
                self.runCardScan(scope: current, card: card)
            }
        }
        card.onRescan = { [weak self, weak card] in
            guard let self, let card else { return }
            let current = self.cardScope ?? scope
            self.runCardScan(scope: current, card: card)
        }
    }

    /// 把卡片标记的副本移入废纸篓（只此处调 trashItem，永不 removeItem）。
    ///
    /// 返回 (成功数, 失败说明)。失败不吞掉——卡片底部会给出中文原因。
    @discardableResult
    func trashMarkedCopies(_ paths: [String]) -> (trashed: Int, failure: String?) {
        var trashed = 0
        for path in paths {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path),
                                                  resultingItemURL: nil)
                trashed += 1
            } catch {
                return (trashed, "移入废纸篓失败：" + error.localizedDescription)
            }
        }
        return (trashed, nil)
    }

    /// 打开卡片模式并立即扫一遍 scope（顶栏 🔍 与工具页共用）。
    func openCardMode(scope: String, in window: MainWindowController) {
        if cardView == nil {
            let card = makeCard(scope: scope)
            useCard(card, scope: scope)
        } else {
            useCard(cardView!, scope: scope)
            if let card = cardView as? FFDedupCardView {
                wireCard(card, scope: scope)
            }
        }
        if let card = cardView as? FFDedupCardView {
            runCardScan(scope: scope, card: card)
        }
        _ = AppCoordinator.shared.openTool(.duplicateScan, in: window)
    }
    /// 扫描返回的时间戳（秒）→ 本地短日期文本。
    static func dateText(_ epochSeconds: Int64) -> String {
        guard epochSeconds > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: TimeInterval(epochSeconds))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// 退出卡片模式：回到 Windows 版内容（detach 时自动调用）。
    func exitCardMode() {
        cardView = nil
        cardScope = nil
        guard isAttached, let host else { return }
        host.setToolContentView(ensureLoaded())
    }

    private init() {}

    @discardableResult
    func ensureLoaded() -> NSView {
        if let view { return view }
        _ = controller.window
        let content = controller.window?.contentView ?? NSView()
        view = content
        return content
    }

    func attach(to host: FFPaneContentHostView) {
        self.host = host
        isAttached = true
        if let cardView {
            // 卡片模式不消费 pendingScanPath，也不 reparent Windows 版内容。
            host.setToolContentView(cardView)
            return
        }
        let content = ensureLoaded()
        if let path = pendingScanPath {
            controller.prepareScanPath(path)
            pendingScanPath = nil
        }
        host.setToolContentView(content)
    }

    func detach() {
        if cardView != nil {
            cardView?.removeFromSuperview()
            cardView = nil
            cardScope = nil
            isAttached = false
            host = nil
            return
        }
        guard isAttached, let view else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
        controller.window?.contentView = view
    }
}
