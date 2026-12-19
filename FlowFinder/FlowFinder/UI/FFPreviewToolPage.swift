import AppKit
import Quartz

/// L1 第三轴批 3：文件预览工具页。
///
/// 不借用任何独立窗 contentView：`QuickLookPreviewPanel` 是 NSResponder + 系统
/// `QLPreviewPanel.shared()` 单例，没有可 reparent 的视图。改用 `QLPreviewView`
/// 的 `previewItem` 属性直接展示当前选中文件（swiftc -typecheck 探针已验证 API）。
///
/// J03（1201-FF执行计划-02）：① 空格 / Esc 由 MainWindowController 的按键监视器
/// 转成 closeAndDetach()；② 源列表选中变化走 display(path:files:) 就地换文件，
/// 不重开标签、不闪白；③ 图片走底部胶片条（FFPreviewFilmstripView）。
/// 预览 / 编辑卡片的 AppKit 页面。
///
/// Wave 2：整类标 `@MainActor` —— 它是 NSView 的持有者（`container` / `QLPreviewView` /
/// 胶片条 / 编辑器卡），所有方法本来就只在主线程调用；依赖它去逐个方法标隔离
/// 会让调用链上一层层加注解，反而更容易出现「某个中间方法漏标」的隔离缺口。
@MainActor
final class FFPreviewToolPage {
    /// P0-3（Plan 09 · M1）· **不再是渲染单例**。
    ///
    /// 历史：整页只有一份 `shared`，视图树 `container` 也是实例唯一。于是
    /// ① 同一进程里两张预览标签共用一个 container，挂到第二张卡的宿主时第一张立刻变空；
    /// ② 锁定一张想固定看 A、再开一张看 B 做并排对比，物理上做不到。
    /// 现在每张预览卡各自 `makeInstance()` 一份独立实例（各自 container / QLPreviewView /
    /// 胶片条 / 编辑器卡），`shared` 仅保留给「发起预览的入口」与既有单测做默认收件箱。
    static let shared = FFPreviewToolPage()

    /// 建一份**独立**的预览页实例（每张预览卡一份，互不共享视图树）。
    static func makeInstance() -> FFPreviewToolPage { FFPreviewToolPage() }

    private(set) var view: NSView?
    private(set) var isAttached = false
    private weak var host: FFPaneContentHostView?

    /// 入口写入的待预览路径与索引；attach 时消费一次。
    var pendingFiles: [String] = []
    var pendingIndex: Int = 0

    /// J03：当前展示的文件与它所在目录的可预览文件全集。
    private(set) var currentPath: String?
    private(set) var currentFiles: [String] = []

    /// J03：胶片条 / ←→ 切换图片后，反向同步源列表选中行。
    var onRequestSelectPath: ((String) -> Void)?

    // MARK: - Wave 2 · W2-A3：窗口级底坞接线

    /// 这张预览卡的载荷盒子（由创建处注入 `windowDockBox(for:)`）。
    ///
    /// 一旦有值，卡片内**不再**自己画胶片条 —— 胶片轨搬到窗口级底坞的上层，
    /// 卡片回归 100% 全出血；同时把帧队列、当前帧、可旋转性上报给底坞。
    weak var dockBox: FFDockPayloadBox?

    /// 底坞「顺时针旋转」的当前累积角度（仅作用于展示，不改原文件）。
    ///
    /// 只转「怎么看」，绝不写盘 —— 在预览页里旋转一张 JPEG 却悄悄改掉用户原文件
    /// 是不可接受的副作用。要落盘得走编辑器卡另存。
    private var previewRotationDegrees: Int = 0

    /// Wave 2：把底坞的切帧 / 旋转接到本页的真实动作上。
    ///
    /// 由注入 `dockBox` 的创建处调用一次（幂等，重复调用只是重写同一批闭包）。
    func installDockActions() {
        guard let dockBox else { return }
        dockBox.onPreviewStep = { [weak self] delta in self?.stepFromDock(delta) }
        dockBox.onPreviewRotate = { [weak self] in self?.rotateFromDock() }
    }

    /// 底坞 ‹ › 切帧：在**预览队列**里前后移动，并反向同步源列表选中行。
    ///
    /// 与 `stepImage` 的区别：`stepImage` 只在图片之间跳（这是卡内胶片条的语义），
    /// 底坞的 ‹ › 要能跨越队列里所有可预览项（含 PDF / 视频）。因此这里按
    /// `currentFiles` 的完整顺序走一格。
    private func stepFromDock(_ delta: Int) {
        guard currentFiles.count >= 2, let currentPath,
              let index = currentFiles.firstIndex(of: currentPath) else { return }
        let next = (index + delta + currentFiles.count) % currentFiles.count
        let path = currentFiles[next]
        display(path: path, files: currentFiles)
        onRequestSelectPath?(path)
    }

    /// 底坞「顺时针旋转」：把展示层整体转 90°，并立刻重画。
    private func rotateFromDock() {
        guard let currentPath, Self.isFilmstripImage(currentPath) else { return }
        previewRotationDegrees = (previewRotationDegrees + 90) % 360
        applyPreviewRotation()
    }

    /// 把累积角度压到 QLPreviewView 的展示层上。
    private func applyPreviewRotation() {
        guard let previewView else { return }
        previewView.wantsLayer = true
        guard let layer = previewView.layer else { return }
        // AppKit 非翻转坐标系：顺时针 = 负角度（否则会读成逆时针）。
        let radians = CGFloat(-previewRotationDegrees) * .pi / 180
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: radians))
        CATransaction.commit()
    }

    /// J03：胶片条认的图片扩展名（计划点名的八类 + heif / tif）。
    static let filmstripImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp",
    ]

    private let container = NSView()
    private var previewView: QLPreviewView?
    /// v0.8.1 Task 4.4：文本类文件在预览页里改用可编辑卡片（HTML/JSON/MD/TXT）。
    private(set) var editorCard: FFTextEditorCardView?
    private var filmstrip: FFPreviewFilmstripView?
    private let emptyLabel = NSTextField(labelWithString: "没有可预览的文件")

    // R05（2026-12-03，Plan 05）· 右上角浮动快捷胶囊（外部打开 / 共享）。
    //
    // 为什么不用 NSGlassEffectView：预览页在多栏里就贴在 FFWorkspaceCardView 卡内，
    // 卡片本体壳已经是一层 NSVisualEffectView 磨砂。再挂原生玻璃就是 HIG 明令禁止的
    // 「玻璃叠玻璃」，采样会被下层磨砂搅浑、整块读作灰板。这里改用半透实底胶囊表达
    // 「浮在图片之上」，与编辑器工具条胶囊同一套 token。
    //
    // 命中面：胶囊必须吃掉自己这块矩形里的点击（两枚钮要可点），但只有 32pt 高、
    // 贴右上角，图片正文区域不受影响 —— 这也是不能用 FFPillPassThroughView 的原因，
    // 那种视图 hitTest 恒 nil，子按钮永远点不到。
    private let quickActionsBar = NSView()
    private var quickActionsCapsuleLayer: CALayer?
    private let quickOpenButton = NSButton(title: "", target: nil, action: nil)
    private let quickShareButton = NSButton(title: "", target: nil, action: nil)

    init() {
        emptyLabel.font = FFDesign.Text.base
        emptyLabel.textColor = FFVisualTokens.hint
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        installQuickActionsBar()
    }

    /// R05：右上角快捷胶囊（外部打开 / 共享）。
    ///
    /// 只在「有可预览内容」时出现；空态必须收起来，否则一张空卡右上角悬着两枚
    /// 没有作用的钮。显隐由 `setQuickActionsVisible(_:)` 两处调用点驱动。
    private func installQuickActionsBar() {
        quickActionsBar.translatesAutoresizingMaskIntoConstraints = false
        quickActionsBar.wantsLayer = true
        let capsule = CALayer()
        capsule.backgroundColor = ffLayerColor(
            NSColor.labelColor.withAlphaComponent(0.06), in: NSApp.effectiveAppearance)
        quickActionsBar.layer?.insertSublayer(capsule, at: 0)
        quickActionsCapsuleLayer = capsule

        let specs: [(NSButton, String, String, Selector)] = [
            (quickOpenButton, "arrow-up-forward-app", "在默认应用中打开", #selector(quickOpenTapped)),
            (quickShareButton, "square-and-arrow-up", "共享此文件", #selector(quickShareTapped)),
        ]
        for (button, symbol, tip, action) in specs {
            button.image = FFIcon.template(FFIconName(symbol), size: 12)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.bezelStyle = .inline
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = tip
            button.target = self
            button.action = action
            button.translatesAutoresizingMaskIntoConstraints = false
            quickActionsBar.addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 22),
                button.heightAnchor.constraint(equalToConstant: 22),
            ])
        }
        NSLayoutConstraint.activate([
            quickOpenButton.leadingAnchor.constraint(equalTo: quickActionsBar.leadingAnchor, constant: 5),
            quickOpenButton.centerYAnchor.constraint(equalTo: quickActionsBar.centerYAnchor),
            quickShareButton.leadingAnchor.constraint(equalTo: quickOpenButton.trailingAnchor, constant: 2),
            quickShareButton.trailingAnchor.constraint(equalTo: quickActionsBar.trailingAnchor, constant: -5),
            quickShareButton.centerYAnchor.constraint(equalTo: quickActionsBar.centerYAnchor),
        ])
        container.addSubview(quickActionsBar)
        NSLayoutConstraint.activate([
            quickActionsBar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            quickActionsBar.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            quickActionsBar.heightAnchor.constraint(equalToConstant: 32),
        ])
        quickActionsBar.isHidden = true
    }

    /// 显隐唯一入口（`display` 打开内容时置真，空态 / 关闭编辑器卡片时置假）。
    private func setQuickActionsVisible(_ visible: Bool) {
        quickOpenButton.isHidden = dockBox != nil
        guard quickActionsBar.isHidden == visible else { return }
        quickActionsBar.isHidden = !visible
        guard visible else { return }
        // R06 复修（2026-12-04，Plan 06 M4 真机自审）：胶囊必须在内容视图**之上**。
        // 旧代码在 init 里就把 quickActionsBar 塞进 container，之后 display() 又把
        // QLPreviewView / FFTextEditorCardView 加进同一个 container —— 新加的兄弟视图
        // 天然压在胶囊上面，真机截图里两枚钮只剩一团「幽灵灰影」（证据 04 图右上看不清）。
        // 显隐入口统一把胶囊提到最前，任何后续内容都不会盖住它。
        container.addSubview(quickActionsBar, positioned: .above, relativeTo: nil)
        quickActionsBar.layoutSubtreeIfNeeded()
        relayoutQuickActionsCapsule()
    }

    /// 胶囊底跟随实际宽高重算（宽度由两枚钮撑出来，不在约束里写死）。
    private func relayoutQuickActionsCapsule() {
        guard let capsule = quickActionsCapsuleLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = quickActionsBar.bounds
        guard b.width > 1, b.height > 1 else { CATransaction.commit(); return }
        capsule.frame = b
        capsule.ff_applyContinuousCorner(b.height / 2)
        CATransaction.commit()
    }

    @objc private func quickOpenTapped() {
        guard let currentPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: currentPath))
    }

    @objc private func quickShareTapped() {
        guard let currentPath else { return }
        let picker = NSSharingServicePicker(items: [URL(fileURLWithPath: currentPath)])
        picker.show(relativeTo: quickShareButton.bounds, of: quickShareButton, preferredEdge: .minY)
    }

    /// R05 测试钩子：快捷胶囊是否可见、两枚钮的 tooltip 语义。
    var quickActionsVisibleForTesting: Bool { !quickActionsBar.isHidden }
    var quickActionsToolTipsForTesting: [String] {
        [quickOpenButton.toolTip ?? "", quickShareButton.toolTip ?? ""]
    }

    @discardableResult
    func ensureLoaded() -> NSView {
        if view == nil { view = container }
        return container
    }

    func attach(to host: FFPaneContentHostView) {
        let content = ensureLoaded()
        applyPending()
        self.host = host
        isAttached = true
        host.setToolContentView(content)
    }

    /// v0.8.1 Task 4.4：当前承载的编辑卡片（非文本文件时为 nil）。
    var editorCardForTesting: FFTextEditorCardView? { editorCard }
    /// J03：当前是否挂着胶片条（非图片 / 单图时为 nil）。
    var filmstripForTesting: FFPreviewFilmstripView? { filmstrip }
    var currentPathForTesting: String? { currentPath }

    private func applyPending() {
        // 幂等保护（真机 2026-11-23 抓的真缺陷）：
        // 打开预览工具标签时 attach 会被调用两次 —— openPreviewToolTab/addPreviewTab 先
        // attach 一次，紧接着 loadActiveTab → applyActiveTabContent 再 attach 一次。
        // 首次已把 pendingFiles 消费成卡片，第二次若按「没有待处理文件」清空视图，
        // 结果就是标签已经开好、内容区却写着「没有可预览的文件」。
        if pendingFiles.isEmpty {
            emptyLabel.isHidden = (previewView != nil || editorCard != nil)
            return
        }
        let files = pendingFiles
        let index = max(0, min(pendingIndex, max(0, files.count - 1)))
        pendingFiles = []
        guard !files.isEmpty else {
            clearContent()
            emptyLabel.isHidden = false
            return
        }
        display(path: files[index], files: files)
    }

    /// J03：就地展示某个文件（不重建宿主、不重开标签）。
    /// 同一路径重复调用只刷新胶片条高亮，避免重建造成闪烁。
    func display(path: String, files: [String]) {
        currentFiles = files
        let samePath = (currentPath == path)
        if samePath, previewView != nil || editorCard != nil {
            updateFilmstrip()
            return
        }
        currentPath = path
        previewView?.removeFromSuperview()
        previewView = nil
        editorCard?.removeFromSuperview()
        editorCard = nil
        emptyLabel.isHidden = true
        // 换文件即重置旋转角（旋转是「这张图怎么看」的状态，不该带给下一张）。
        previewRotationDegrees = 0

        // 文本类文件走可编辑卡片：预览页本身只读，编辑能力由卡片提供。
        let target = URL(fileURLWithPath: path)
        if FFTextFilePolicy.isEditableFile(target) {
            let card = FFTextEditorCardView(frame: .zero)
            card.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(card)
            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                card.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                card.topAnchor.constraint(equalTo: container.topAnchor),
                card.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            card.open(url: target)
            // H06：卡片顶栏的 × 与 Esc 都走这个回调，把卡片从容器摘掉并回到空态。
            card.onRequestClose = { [weak self] in self?.closeEditorCard() }
            editorCard = card
            updateFilmstrip()
            // R06 复修（2026-12-04，Plan 06 M4 真机自审）：文本编辑卡自己右上角就有
            // 「↗ 保存」玻璃胶囊，再叠一枚浮动快捷胶囊（外部打开 / 共享）会出现两组
            // 同形圆钮互压，真机读作「幽灵按钮」。文本分支只留编辑卡自带工具条；
            // 浮动胶囊只服务 QLPreviewView（图片 / PDF / 影音）没有自带工具条的场景。
            setQuickActionsVisible(false)
            return
        }
        let ql = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView(frame: .zero, style: .compact)!
        ql.previewItem = target as NSURL
        ql.shouldCloseWithWindow = false
        ql.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(ql)
        NSLayoutConstraint.activate([
            ql.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            ql.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ql.topAnchor.constraint(equalTo: container.topAnchor),
            ql.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        previewView = ql
        updateFilmstrip()
        setQuickActionsVisible(true)
    }

    /// J03：←/→ 在图片之间切换（返回是否真的切了）。
    @discardableResult
    func stepImage(_ delta: Int) -> Bool {
        let images = currentFiles.filter { Self.isFilmstripImage($0) }
        guard images.count >= 2,
              let currentPath,
              let index = images.firstIndex(of: currentPath) else { return false }
        let next = (index + delta + images.count) % images.count
        let path = images[next]
        display(path: path, files: currentFiles)
        onRequestSelectPath?(path)
        return true
    }

    static func isFilmstripImage(_ path: String) -> Bool {
        filmstripImageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    // MARK: - 胶片条

    /// 把当前帧队列 / 帧号 / 可旋转性推给窗口级底坞。
    ///
    /// 这条是预览卡与底坞之间**唯一**的上行通道：底坞靠它画胶片轨与 ‹ 3 / 7 ›，
    /// 控制器靠它决定「用默认应用打开哪一个文件」。没有它，底坞只能显示空壳。
    private func publishToDock(images: [String], current: String?) {
        guard let dockBox else { return }
        var out = dockBox.payload
        out.directoryPath = (current as NSString?)?.deletingLastPathComponent ?? ""
        out.directoryName = (out.directoryPath as NSString).lastPathComponent
        out.itemCount = currentFiles.count
        out.previewPlaylist = currentFiles.map {
            FileEntry(path: $0, name: ($0 as NSString).lastPathComponent, isDirectory: false)
        }
        out.previewIndex = current.flatMap { currentFiles.firstIndex(of: $0) } ?? 0
        out.previewCanRotate = current.map { Self.isFilmstripImage($0) } ?? false
        // `FFDockPayloadBox` 是 `@MainActor` 隔离的，而本页方法本身不保证在主线程被调；
        // 显式跳到主线程写载荷，既满足隔离要求，也保证底坞与预览帧同帧更新。
        DispatchQueue.main.async {
            dockBox.update(out)
        }
        _ = images
    }

    private func updateFilmstrip() {
        let images = currentFiles.filter { Self.isFilmstripImage($0) }

        // Wave 2：一旦接了窗口级底坞，卡内胶片条就整组退场（SSOT 第 2 节·第 5 卡）。
        // 双层底坞已经承担「上层胶片轨」，再叠一条卡内片条就是双轨分裂。
        publishToDock(images: images, current: currentPath)
        if dockBox != nil {
            filmstrip?.cancelAllPendingThumbnails()
            filmstrip?.removeFromSuperview()
            filmstrip = nil
            return
        }

        guard let currentPath,
              images.count >= 2,
              images.contains(currentPath) else {
            filmstrip?.removeFromSuperview()
            filmstrip = nil
            return
        }
        let strip: FFPreviewFilmstripView
        if let existing = filmstrip {
            strip = existing
        } else {
            strip = FFPreviewFilmstripView(frame: .zero)
            strip.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(strip)
            NSLayoutConstraint.activate([
                strip.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                strip.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                strip.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                strip.heightAnchor.constraint(equalToConstant: FFPreviewFilmstripView.stripHeight),
            ])
            strip.onSelect = { [weak self] path in
                guard let self else { return }
                self.display(path: path, files: self.currentFiles)
                self.onRequestSelectPath?(path)
            }
            filmstrip = strip
        }
        strip.configure(paths: images, current: currentPath)
    }

    /// H06：关闭编辑器卡片，回到「没有可预览的文件」空态。
    /// 不删文件、不改内容 —— 只是把卡片从容器上摘掉。
    func closeEditorCard() {
        guard let editorCard else { return }
        editorCard.removeFromSuperview()
        self.editorCard = nil
        currentPath = nil
        pendingFiles = []
        updateFilmstrip()
        emptyLabel.isHidden = (previewView != nil)
        setQuickActionsVisible(previewView != nil)
    }

    /// J03：空格 / Esc 关闭预览卡片 —— 摘掉宿主内容并清空状态。
    func closeAndDetach() {
        detach()
        clearContent()
    }

    private func clearContent() {
        // K02③：先取消胶片条的在飞缩略图，再摘视图 —— 否则回调会打到已离场的图层。
        filmstrip?.cancelAllPendingThumbnails()
        previewView?.removeFromSuperview()
        previewView = nil
        editorCard?.removeFromSuperview()
        editorCard = nil
        filmstrip?.removeFromSuperview()
        filmstrip = nil
        currentPath = nil
        currentFiles = []
        pendingFiles = []
        emptyLabel.isHidden = false
        setQuickActionsVisible(false)
    }

    /// K02③：宿主窗口关闭 / 单栏拆窗时的强制释放。
    ///
    /// 计划点名的缺陷：FFPreviewToolPage.shared 是进程级单例，onRequestSelectPath
    /// 由 MainWindowController 注入且强引用 self（闭包捕获）。窗口关掉后若不解除，
    /// 单例仍持有已销毁窗口的回调与旧文件列表 —— 关窗后胶片条点击会打到死对象上，
    /// 且 currentFiles 会让下一窗口复用旧目录。
    ///
    /// 语义：清掉外部回调 → 取消全部在飞缩略图 → 摘视图 + 清内容 → 复位 attach 状态。
    func releaseForWindowClose() {
        onRequestSelectPath = nil
        filmstrip?.cancelAllPendingThumbnails()
        detach()
        clearContent()
        pendingIndex = 0
    }

    /// K02③：测试用只读快照 —— 生命周期清理是否把外部引用与状态都放干净了。
    var lifecycleSnapshotForTesting: (attached: Bool, hasSelectCallback: Bool, currentPath: String?, fileCount: Int) {
        (isAttached, onRequestSelectPath != nil, currentPath, currentFiles.count)
    }

    func detach() {
        guard isAttached, let view else { return }
        isAttached = false
        host = nil
        view.removeFromSuperview()
    }
}

// MARK: - 胶片条

/// J03③：图片预览底部悬浮的横向缩略图条。
///
/// 64pt 高的原生液态玻璃底板，缩略图 44×44、圆角 7 连续裁切；当前图带强调色描边
/// 并自动滚动居中。点击缩略图即回调 `onSelect`（由 FFPreviewToolPage 换图 + 反向同步）。
final class FFPreviewFilmstripView: NSView {
    static let stripHeight: CGFloat = 64
    static let thumbSize: CGFloat = 44
    static let thumbCorner: CGFloat = 7
    static let contentInset: CGFloat = 10
    static let thumbSpacing: CGFloat = 6

    var onSelect: ((String) -> Void)?

    private let glassView = NSGlassEffectView()
    private let scrollView = FFOverlayScrollView()
    private let documentView = NSView()
    private var thumbs: [FFPreviewFilmstripThumb] = []
    private(set) var paths: [String] = []
    private(set) var currentPath: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.masksToBounds = false

        glassView.style = .clear
        // M02：NSGlassEffectView 只暴露 cornerRadius、没有 cornerCurve（见 SDK 头
        // NSGlassEffectView.h），连续曲率由外框负责 —— 给胶片条本体的 layer 套
        // 全仓唯一合法的连续曲率入口 applyContinuousCorner，玻璃层照旧铺满。
        applyContinuousCorner(16)
        glassView.cornerRadius = 16
        glassView.wantsLayer = true
        glassView.layer?.masksToBounds = true
        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.appearance = NSApp.appearance
        addSubview(glassView, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.contentInset),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.contentInset),
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])

        documentView.wantsLayer = true
        scrollView.documentView = documentView

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("图片缩略图")
    }

    func configure(paths: [String], current: String?) {
        self.paths = paths
        self.currentPath = current

        // K02②：按路径做 diff，复用已有缩略图 —— 原实现每次 configure 全量重建，
        // 换一张图就把整条胶片条的 QLThumbnailGenerator 请求重发一遍，快速滑动时
        // 在飞请求成倍叠加。现在只增删差集，并在缩略图离场时取消它的在飞请求。
        let existing = thumbs.map(\.path)
        if existing != paths {
            var byPath: [String: FFPreviewFilmstripThumb] = [:]
            for thumb in thumbs { byPath[thumb.path] = thumb }
            let wanted = Set(paths)
            for thumb in thumbs where !wanted.contains(thumb.path) {
                thumb.cancelPendingThumbnail()
                thumb.removeFromSuperview()
            }
            thumbs = paths.map { path in
                if let reuse = byPath[path] {
                    return reuse
                }
                let thumb = FFPreviewFilmstripThumb(path: path)
                thumb.onTap = { [weak self] tapped in self?.onSelect?(tapped) }
                documentView.addSubview(thumb)
                return thumb
            }
        }
        for thumb in thumbs { thumb.isCurrent = (thumb.path == current) }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// K02③：宿主关闭 / 换目录时取消全部在飞缩略图请求，避免回调打到已销毁的视图。
    func cancelAllPendingThumbnails() {
        for thumb in thumbs { thumb.cancelPendingThumbnail() }
    }

    /// K02②：当前仍在等缩略图的缩略图数量（测试用）。
    var pendingThumbnailCountForTesting: Int {
        thumbs.filter { $0.isThumbnailPendingForTesting }.count
    }

    /// K02②：胶片条是否复用了同一批缩略图实例（测试用，验证不再全量重建）。
    var thumbIdentitiesForTesting: [ObjectIdentifier] { thumbs.map { ObjectIdentifier($0) } }

    override func layout() {
        super.layout()
        layoutThumbs()
    }

    private func layoutThumbs() {
        let visible = scrollView.contentSize
        let spacing = Self.thumbSpacing
        let total = CGFloat(thumbs.count) * Self.thumbSize
            + CGFloat(max(0, thumbs.count - 1)) * spacing
        let width = max(visible.width, total)
        documentView.frame = NSRect(x: 0, y: 0, width: width, height: visible.height)
        var x: CGFloat = total < visible.width ? (visible.width - total) / 2 : 0
        let y = max(0, (visible.height - Self.thumbSize) / 2)
        for thumb in thumbs {
            thumb.frame = NSRect(x: x, y: y, width: Self.thumbSize, height: Self.thumbSize)
            x += Self.thumbSize + spacing
        }
        centerCurrent()
    }

    private func centerCurrent() {
        guard let currentPath,
              let index = paths.firstIndex(of: currentPath),
              index < thumbs.count else { return }
        let visibleWidth = scrollView.contentSize.width
        guard documentView.frame.width > visibleWidth else { return }
        let target = thumbs[index].frame.midX - visibleWidth / 2
        let maxX = documentView.frame.width - visibleWidth
        let x = min(max(0, target), maxX)
        scrollView.contentView.scroll(to: NSPoint(x: x, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - 测试钩子

    var thumbCountForTesting: Int { thumbs.count }
    var currentThumbIndexForTesting: Int? {
        guard let currentPath else { return nil }
        return paths.firstIndex(of: currentPath)
    }
    var stripHeightForTesting: CGFloat { Self.stripHeight }
    var thumbSizeForTesting: CGFloat { Self.thumbSize }
    var thumbCornerForTesting: CGFloat { Self.thumbCorner }
    var glassCornerRadiusForTesting: CGFloat { glassView.cornerRadius }
    func tapThumbForTesting(at index: Int) {
        guard index >= 0, index < thumbs.count else { return }
        onSelect?(thumbs[index].path)
    }
}

/// 胶片条里的单枚缩略图：44×44、圆角连续裁切、异步缓存缩略图、当前图强调色描边。
final class FFPreviewFilmstripThumb: NSView {
    let path: String
    var onTap: ((String) -> Void)?
    var isCurrent: Bool = false { didSet { updateBorder() } }

    /// K02②：本缩略图是否还在等 ThumbnailManager 回调（测试与取消用）。
    private var isThumbnailPending = false

    init(path: String) {
        self.path = path
        super.init(frame: .zero)
        wantsLayer = true
        layer?.ff_applyContinuousCorner(FFPreviewFilmstripView.thumbCorner)
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.backgroundColor = FFDesign.Color.srgb(0.92, 0.93, 0.95, alpha: 1).cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel((path as NSString).lastPathComponent)
        updateBorder()
        requestThumbnail()
    }

    /// K02②：发起缩略图请求。回调里二次校验路径，避免被复用/换图后把旧图画到新格子上。
    private func requestThumbnail() {
        isThumbnailPending = true
        ThumbnailManager.shared.generateThumbnail(
            path: path,
            size: CGSize(width: FFPreviewFilmstripView.thumbSize,
                         height: FFPreviewFilmstripView.thumbSize)
        ) { [weak self] image in
            guard let self else { return }
            self.isThumbnailPending = false
            guard let image else { return }
            self.layer?.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    /// K02②：离场 / 宿主关闭时取消在飞请求（QLThumbnailGenerator.cancel + 票根作废）。
    func cancelPendingThumbnail() {
        guard isThumbnailPending else { return }
        isThumbnailPending = false
        ThumbnailManager.shared.cancelGeneration(for: path)
    }

    var isThumbnailPendingForTesting: Bool { isThumbnailPending }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("FFPreviewFilmstripThumb 只支持代码创建")
    }

    override func updateLayer() {
        super.updateLayer()
        updateBorder()
    }

    private func updateBorder() {
        guard let layer else { return }
        let appearance = effectiveAppearance
        if isCurrent {
            layer.borderWidth = 2
            layer.borderColor = ffLayerColor(FFAccent.current, in: appearance)
        } else {
            layer.borderWidth = 1
            layer.borderColor = ffLayerColor(
                FFDesign.Color.srgb(0.059, 0.090, 0.165, alpha: 0.12),
                in: appearance)
        }
    }

    override func mouseDown(with event: NSEvent) {
        onTap?(path)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
