import Cocoa
import Combine
import Defaults

// MARK: - Plan 09.4 · P1-2 · 浅色文档缩略图的纸张边界

/// 浅色模式下，文档类**真实缩略图**（.txt / .md / .rtf / 无预览的纯文本文档）
/// 在纯白卡片纸上会「隐身」——Finder 图标视图靠纸张边缘与轻投影把它托起来，
/// 我们此前直接 `.scaleProportionallyDown` 铺图，白色 PNG 与白卡彻底融为一体。
///
/// 详情卡保留纸张描边令牌。网格只沿非透明像素投影，避免给带透明留白的图标套方框。
enum FFGridThumbnailPaperEdge {
    /// 描边墨色（浅色）：rgba(15,23,42,0.10)。
    static let strokeAlpha: CGFloat = 0.10
    /// 描边线宽。
    static let lineWidth: CGFloat = 0.5
    /// 极轻投影参数。
    static let shadowRadius: CGFloat = 2
    static let shadowY: CGFloat = 1
    static let shadowAlpha: CGFloat = 0.10

    /// 是否该给这张图加纸张边界：浅色 + 图片确实存在。
    static func shouldApply(isDark: Bool, hasImage: Bool) -> Bool {
        !isDark && hasImage
    }

    static func applyGridShadow(to layer: CALayer, isDark: Bool, hasImage: Bool) {
        // Quick Look 的方形画布可能包含透明边距，不能用图层的 bounds 描边。
        layer.borderWidth = 0
        layer.borderColor = nil
        layer.shadowPath = nil
        guard shouldApply(isDark: isDark, hasImage: hasImage) else {
            layer.shadowOpacity = 0
            return
        }
        layer.shadowColor = strokeColor.cgColor
        layer.shadowOpacity = Float(shadowAlpha)
        layer.shadowRadius = shadowRadius
        layer.shadowOffset = CGSize(width: 0, height: -shadowY)
        layer.masksToBounds = false
    }

    /// 描边色（浅色 rgba(15,23,42,0.10)）。
    static var strokeColor: NSColor {
        // 走设计系统色工厂（静态扫描禁止手搓 sRGB 字面量，
        // 保证浅色墨色与 dockBackingEdge / expandedEdge 同源同值）。
        FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: strokeAlpha)
    }
}

// MARK: - FFDropHighlightBorderView

/// Wave3 Task 1: Drop 目标高亮描边视图。
/// 命中穿透（hitTest 返回 nil），不吞 item 点击/选择/右键事件；
/// 高亮时绘制 accent 1.5pt 圆角描边——与列表行 Drop 高亮（FFTableRowView）同语言。
private final class FFDropHighlightBorderView: NSView {
    /// 是否处于 Drop 高亮态（隐藏/显示 + 重绘）
    var isHighlighted: Bool = false {
        didSet {
            guard oldValue != isHighlighted else { return }
            isHidden = !isHighlighted
            needsDisplay = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // 命中穿透：高亮描边层不参与事件路由
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isHighlighted else { return }
        // 线宽 1.5pt，内缩半个线宽保证描边完整落在视图内
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let path = FFContinuousCornerPath.bezierPath(in: rect, cornerRadius: 6)
        FFAccent.current.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

// MARK: - FFPassthroughView

/// 纯装饰层：只负责画底色，绝不参与事件路由。
///
/// 2026-10-19 #11：网格选中改成「图标背板 + 文件名胶囊」两块分开的色块，
/// 这两个色块铺在缩略图与文件名下方。若不穿透命中，它们会吃掉 item 的点击，
/// 导致点图标位置选不中、双击打不开（NSView 默认 hitTest 返回自身）。
private final class FFPassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - FileGridCollectionViewItem

class FileGridCollectionViewItem: NSCollectionViewItem {
    private var thumbnailImageView: NSImageView!
    /// 2026-10-19 #11：图标背板（缩略图下层，选中时填强调色，四周各露出 7pt）
    private var iconBackdropView: FFPassthroughView!
    /// 2026-10-19 #11：文件名胶囊（文件名下层，选中时填强调色，文字反白）
    private var nameCapsuleView: FFPassthroughView!
    /// 缩略图宽/高约束（动态重建：按图片原始比例，最长边随 thumbnailMaxEdge——Finder 风格，替代固定方形）
    private var thumbWidthConstraint: NSLayoutConstraint!
    private var thumbHeightConstraint: NSLayoutConstraint!
    /// 2026-10-19 #11：文件名胶囊宽度约束（按文字实测宽度更新，见 updateNameCapsuleWidth）
    private var capsuleWidthConstraint: NSLayoutConstraint!
    /// 名称标签：内联重命名时需设为可编辑并获取焦点（与 FileListView 一致）。
    /// 设为 internal 以便 FileGridView.beginInlineRename() 访问。
    var nameLabel: NSTextField!
    var showsExtension = true
    private var beneath = [NSLayoutConstraint]()
    private var alongside = [NSLayoutConstraint]()
    func setLabelOnRight(_ right: Bool) {
        _ = view
        guard beneath.first?.isActive == right else { return }
        NSLayoutConstraint.deactivate(right ? beneath : alongside)
        NSLayoutConstraint.activate(right ? alongside : beneath)
        nameLabel.alignment = right ? .left : .center
        view.needsLayout = true
    }
    private var pathLabel: NSTextField!
    /// 标签药丸容器（横向排列，位于文件名下方）
    private var tagPillContainer: NSStackView!
    /// Wave3 Task 1: Drop 目标高亮描边层（拖拽悬停文件夹 item 时显示，命中穿透）
    private let dropBorderView = FFDropHighlightBorderView()
    /// 02 终局：原生格悬停高亮（单层 CALayer + 单一 tracking area）。
    private let hoverHighlightLayer = CALayer()
    private var hoverTrackingArea: NSTrackingArea?
    private var isPointerHovered = false {
        didSet {
            guard oldValue != isPointerHovered else { return }
            updateHoverHighlight()
            (thumbnailImageView as? FFDirectoryImageView)?.hover(isPointerHovered)
        }
    }

    /// 标签移除回调（tagName, path），由 FileGridView 设置
    var onRemoveTag: ((String, String) -> Void)?

    /// 任务 F10-9: 记录该 item 当前显示文件的完整路径（F8 遗漏修复，v0.6.6）。
    /// 用于缩略图异步回调时校验 item 仍显示同一文件（避免旧请求覆盖新 item），
    /// 以及 prepareForReuse 取消上一次未完成的缩略图请求。
    /// 注意：不能用 item.identifier 记录路径--identifier 用于 NSCollectionView
    /// 的复用匹配，覆写会破坏 item 复用机制（与 FileListView FFTableCellView 对称）。
    private var currentPath: String?

    /// 任务 F11-7: 标记是否已收到缩略图。
    /// 工作区图标回调若在此之后返回则跳过覆盖（缩略图优先级更高，避免用工作区图标盖掉缩略图）。
    /// entry 重新绑定 / prepareForReuse 时复位。
    private var didReceiveThumbnail: Bool = false

    var entry: FileEntry? {
        didSet {
            // Wave3 Task 1: 重新绑定文件时清除上一文件的 Drop 高亮（防复用残留）
            isDropTarget = false
            guard let entry = entry else { return }
            // v0.6.9: 根据 showFileExtensions 设置决定是否显示文件后缀
            let showExtensions = showsExtension
            nameLabel.stringValue = showExtensions ? entry.name : entry.displayName
            nameLabel.toolTip = entry.name
            pathLabel.stringValue = entry.path
            // T13: 网格 item 无障碍标签（文件名 + 类型 + 大小）
            view.setAccessibilityLabel(FileEntryAccessibility.label(for: entry))
            // 任务 F11-7: 复位缩略图标志（item 重新绑定文件）
            didReceiveThumbnail = false

            // 设置图标
            if entry.isDirectory {
                // 任务 F10-9: 目录不加载缩略图，清除路径标记避免旧回调误覆盖目录图标
                currentPath = nil
                // 修复 Bug 2：图标生成尺寸使用 thumbnailMaxEdge（显示约束），避免 48pt 源图被拉伸到 88pt 导致模糊
                let iconSize = max(thumbnailMaxEdge, 16)
                // 读取完成前只画夹壳，避免空目录闪现文档。
                if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: entry.path, pointSize: iconSize, directoryCard: true) {
                    setThumbnail(cached)
                } else {
                    setThumbnail(FFIcon.directoryArtwork(folder: true, side: iconSize, filled: false))
                    ThumbnailManager.shared.fetchWorkspaceIcon(for: entry.path, pointSize: iconSize, directoryCard: true) { [weak self] image in
                        guard let self = self, self.currentPath == nil, self.entry?.path == entry.path, self.thumbnailMaxEdge == iconSize else { return }
                        if let image = image { self.setThumbnail(image) }
                    }
                }
            } else {
                // 任务 F10-9: 缩略图复用校验（F8 遗漏修复，v0.6.6）
                // 1) 取消该 item 上一次的缩略图请求（避免旧请求覆盖新 item）
                // 2) 更新 currentPath 标记，回调中校验 item 仍显示同一文件
                // 3) 先显示占位图标，缩略图返回后再替换
                let path = entry.path
                if let oldPath = currentPath, oldPath != path {
                    ThumbnailManager.shared.cancelGeneration(for: oldPath)
                }
                currentPath = path

                // 任务 F11-7: 占位图标优先用缓存的工作区图标（比 SF Symbol 更接近最终视觉），
                // 缓存未命中再用通用 doc 符号，并后台异步获取真实工作区图标作为缩略图返回前的过渡。
                // 这样即使缩略图生成慢，用户也能快速看到正确的文件类型图标而非通用 doc。
                // 修复 Bug 2：占位图标尺寸使用 thumbnailMaxEdge（与显示约束一致）
                let placeholderPointSize = max(thumbnailMaxEdge, 16)
                if let cachedIcon = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: placeholderPointSize, directoryCard: true) {
                    setThumbnail(cachedIcon)
                } else {
                    setThumbnail(FFIcon.directoryArtwork(folder: false, side: placeholderPointSize))
                    // 后台异步获取真实工作区图标作为过渡（缩略图返回前先显示真实类型图标）
                    ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: placeholderPointSize, directoryCard: true) { [weak self] image in
                        guard let self = self, self.currentPath == path else { return }
                        if let image = image {
                            // 缩略图优先级更高：若缩略图已返回则不覆盖
                            guard !self.didReceiveThumbnail else { return }
                            self.setThumbnail(image)
                        }
                    }
                }

                if FFListTextDocumentIconPolicy.iconName(forPath: path) == nil && entry.fileExtension.lowercased() != "app" {
                    let pixels = max(thumbnailMaxEdge * 2, 96)
                    ThumbnailManager.shared.generateThumbnail(path: path, size: CGSize(width: pixels, height: pixels)) { [weak self] image in
                        guard let self, self.currentPath == path, let image else { return }
                        self.didReceiveThumbnail = true
                        self.setThumbnail(image)
                    }
                }
            }

            // 文件名颜色由 applyVisualState 统一处理（选中白字 / 隐藏灰 / 保护红）
            applyLabelColor()

            // 配置标签药丸（文件名下方）
            configureTagPills()

            // 2026-10-19 #11：文件名变了要重算胶囊宽度（viewDidLayout 里按文字实测宽计算）
            view.needsLayout = true
        }
    }

    /// 任务 F10-9: 复用时取消上一次未完成的缩略图请求并重置标记（F8 遗漏修复，v0.6.6）。
    /// NSCollectionView 复用 item 前会调用 prepareForReuse，此时若不取消旧请求，
    /// 旧请求回调可能在新 item 已绑定其他文件后才返回，覆盖新 item 的图标。
    override func prepareForReuse() {
        super.prepareForReuse()
        // 取消上一次未完成的缩略图请求
        if let oldPath = currentPath {
            ThumbnailManager.shared.cancelGeneration(for: oldPath)
        }
        currentPath = nil
        // 任务 F11-7: 复位缩略图标志
        didReceiveThumbnail = false
        // Wave3 Task 1: 复用前清除 Drop 目标高亮（防复用残留）
        isDropTarget = false
        // 重置图标，避免复用瞬间显示上一个文件的缩略图
        setThumbnail(nil)
        // 重置选中背景（防止复用 item 残留选中样式）
        view.layer?.backgroundColor = NSColor.clear.cgColor
        // 2026-10-19 #11：两块选中色块同步复位
        iconBackdropView?.layer?.backgroundColor = NSColor.clear.cgColor
        nameCapsuleView?.layer?.backgroundColor = NSColor.clear.cgColor
        // squircle 圆角：0 时自动移除 mask（FFContinuousCornerView）
        (view as? FFContinuousCornerView)?.continuousCornerRadius = 0
        // 清除旧标签药丸
        tagPillContainer?.arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    private func applyPaperEdge(hasImage: Bool) {
        thumbnailImageView.wantsLayer = true
        guard let layer = thumbnailImageView.layer else { return }
        FFGridThumbnailPaperEdge.applyGridShadow(to: layer, isDark: FFCardSurface.isDark(view.effectiveAppearance), hasImage: hasImage)
    }

    /// 设置缩略图/图标并同步宽高比（Finder 风格：最长边随 thumbnailMaxEdge，保持原始比例）。
    /// 所有 image 赋值统一走此方法，替代直接改 thumbnailImageView.image。
    private func setThumbnail(_ image: NSImage?) {
        thumbnailImageView.image = image
        applyPaperEdge(hasImage: image != nil && entry?.isDirectory != true && didReceiveThumbnail)
        // 移除旧尺寸约束
        thumbWidthConstraint?.isActive = false
        thumbHeightConstraint?.isActive = false
        let edge = thumbnailMaxEdge
        guard let image = image, image.size.width > 0, image.size.height > 0 else {
            // 无图片/占位：回退 edge×edge 方形
            thumbWidthConstraint = thumbnailImageView.widthAnchor.constraint(equalToConstant: edge)
            thumbHeightConstraint = thumbnailImageView.heightAnchor.constraint(equalToConstant: edge)
            thumbWidthConstraint.isActive = true
            thumbHeightConstraint.isActive = true
            return
        }
        let w = image.size.width
        let h = image.size.height
        if w >= h {
            // 宽图（含方形）：宽 edge，高按比例
            thumbWidthConstraint = thumbnailImageView.widthAnchor.constraint(equalToConstant: edge)
            thumbHeightConstraint = thumbnailImageView.heightAnchor.constraint(equalToConstant: max(edge * h / w, 1))
        } else {
            // 高图：高 edge，宽按比例
            thumbHeightConstraint = thumbnailImageView.heightAnchor.constraint(equalToConstant: edge)
            thumbWidthConstraint = thumbnailImageView.widthAnchor.constraint(equalToConstant: max(edge * w / h, 1))
        }
        thumbWidthConstraint.isActive = true
        thumbHeightConstraint.isActive = true
        thumbnailImageView.needsLayout = true
    }

    // MARK: - Wave4 Task 4: 缩略图随网格缩放联动

    /// 缩略图最长边：由 FileGridView 按图标大小设置（120pt 基准对应 64pt，等比联动）。
    /// 默认 64 保持既有行为；prepareForReuse 的取消逻辑不依赖此值，不受缩放影响。
    var thumbnailMaxEdge: CGFloat = 64

    /// 缩放变化时更新最长边并按新尺寸重建缩略图约束（保留当前图片，按比例重算另一边）
    func applyThumbnailMaxEdge(_ newEdge: CGFloat) {
        guard newEdge != thumbnailMaxEdge else { return }
        thumbnailMaxEdge = newEdge
        if let folder = entry, folder.isDirectory {
            self.entry = folder
        } else {
            setThumbnail(thumbnailImageView.image)
        }
    }

    override func loadView() {
        // 高度从 120 增至 140，为标签药丸行预留空间
        let view = FFContinuousCornerView(frame: NSRect(x: 0, y: 0, width: 120, height: 140))
        view.wantsLayer = true

        // 2026-10-19 #11：两块装饰色块，必须在各自内容之下，且命中穿透
        iconBackdropView = FFPassthroughView()
        iconBackdropView.wantsLayer = true
        iconBackdropView.layer?.backgroundColor = NSColor.clear.cgColor
        iconBackdropView.layer?.ff_applyContinuousCorner(8)
        iconBackdropView.translatesAutoresizingMaskIntoConstraints = false

        nameCapsuleView = FFPassthroughView()
        nameCapsuleView.wantsLayer = true
        nameCapsuleView.layer?.backgroundColor = NSColor.clear.cgColor
        nameCapsuleView.layer?.ff_applyContinuousCorner(5)
        nameCapsuleView.translatesAutoresizingMaskIntoConstraints = false

        thumbnailImageView = FFDirectoryImageView()
        thumbnailImageView.imageScaling = .scaleProportionallyDown
        thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel = NSTextField(labelWithString: "")
        nameLabel.font = FFDesign.Font.system(12)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel = NSTextField(labelWithString: "")
        pathLabel.isHidden = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        // 标签药丸容器（横向排列，位于文件名下方）
        tagPillContainer = NSStackView()
        tagPillContainer.orientation = .horizontal
        tagPillContainer.alignment = .centerY
        tagPillContainer.spacing = 4
        tagPillContainer.translatesAutoresizingMaskIntoConstraints = false

        // z 序即 addSubview 顺序：背板 → 缩略图 → 胶囊 → 文件名 …
        view.addSubview(iconBackdropView)
        view.addSubview(thumbnailImageView)
        view.addSubview(nameCapsuleView)
        view.addSubview(nameLabel)
        view.addSubview(pathLabel)
        view.addSubview(tagPillContainer)
        // Wave3 Task 1: Drop 高亮描边层（默认隐藏，仅拖拽悬停文件夹时显示；
        // 独立边框层不受内容背景色复用影响）
        dropBorderView.translatesAutoresizingMaskIntoConstraints = false
        dropBorderView.isHidden = true
        view.addSubview(dropBorderView)

        beneath = [
            thumbnailImageView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            thumbnailImageView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            nameLabel.topAnchor.constraint(equalTo: thumbnailImageView.bottomAnchor, constant: 10),
            nameLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            tagPillContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            nameCapsuleView.centerXAnchor.constraint(equalTo: nameLabel.centerXAnchor)
        ]
        alongside = [
            thumbnailImageView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            thumbnailImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -5),
            nameLabel.leadingAnchor.constraint(equalTo: thumbnailImageView.trailingAnchor, constant: 12),
            tagPillContainer.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            nameCapsuleView.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor, constant: -4)
        ]
        NSLayoutConstraint.activate(beneath)
        // 复用时容器可能已切换到右置高度，下置约束在配置完成前仍短暂有效。
        let tagBottom = tagPillContainer.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -1)
        tagBottom.priority = NSLayoutConstraint.Priority(999)
        NSLayoutConstraint.activate([
            iconBackdropView.centerXAnchor.constraint(equalTo: thumbnailImageView.centerXAnchor),
            iconBackdropView.centerYAnchor.constraint(equalTo: thumbnailImageView.centerYAnchor),
            iconBackdropView.widthAnchor.constraint(equalTo: thumbnailImageView.widthAnchor, constant: 10),
            iconBackdropView.heightAnchor.constraint(equalTo: thumbnailImageView.heightAnchor, constant: 10),

            // 2026-10-19 #11：文件名距缩略图 10pt（原 4pt）。
            // 图标背板向缩略图外扩 7pt，若保持 4pt 间距，文件名胶囊会压进背板下沿，
            // 两块色块黏成一片，与规格「两块分开」不符。10pt 留出 2pt 净间隙。
            nameLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),

            // 2026-10-19 #11：文件名胶囊跟随文件名垂直居中，高度=文字高度+2。
            // 宽度由 updateNameCapsuleWidth() 按文字实测宽度算（见 viewDidLayout），
            // 这里只给约束占位，避免胶囊在双行文件名下被撑成整条 item 宽。
            nameCapsuleView.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            nameCapsuleView.heightAnchor.constraint(equalTo: nameLabel.heightAnchor, constant: 2),

            // 标签药丸位于文件名下方 4pt，水平居中
            tagPillContainer.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            tagPillContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 4),
            tagPillContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -4),
            // 双行文件名时名称下移了 6pt，标签行贴底余量相应收紧（-4 → -1），
            // 否则「双行名称 + 标签」组合会与 item 底边冲突、把标签挤掉。
            tagBottom,

            // Drop 高亮描边铺满整个 item
            dropBorderView.topAnchor.constraint(equalTo: view.topAnchor),
            dropBorderView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dropBorderView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dropBorderView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        // 胶囊宽度约束单独持有：文本变化后需要改 constant
        capsuleWidthConstraint = nameCapsuleView.widthAnchor.constraint(equalToConstant: 40)
        capsuleWidthConstraint.isActive = true
        // 缩略图尺寸约束动态管理（setThumbnail 时按图片比例重建）：
        // 初始 64×64 占位（与默认 thumbnailMaxEdge 一致），图片到达后按原始宽高比重建，Finder 风格
        thumbWidthConstraint = thumbnailImageView.widthAnchor.constraint(equalToConstant: thumbnailMaxEdge)
        thumbHeightConstraint = thumbnailImageView.heightAnchor.constraint(equalToConstant: thumbnailMaxEdge)
        thumbWidthConstraint.isActive = true
        thumbHeightConstraint.isActive = true

        self.view = view
        wantsLayerHoverSetup(on: view)
    }

    private func wantsLayerHoverSetup(on view: NSView) {
        view.wantsLayer = true
        view.layer?.insertSublayer(hoverHighlightLayer, at: 0)
        hoverHighlightLayer.isHidden = true
        let area = NSTrackingArea(rect: .zero,
                                  options: [.inVisibleRect, .activeInActiveApp,
                                            .mouseEnteredAndExited, .mouseMoved],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isPointerHovered = true }
    override func mouseMoved(with event: NSEvent) { isPointerHovered = true }
    override func mouseExited(with event: NSEvent) { isPointerHovered = false }

    private func updateHoverHighlight() {
        guard isViewLoaded else { return }
        let actions = ScopedCAActionDisabler()
        defer { actions.commit() }
        let bounds = view.bounds
        hoverHighlightLayer.frame = NSRect(x: 4, y: 2,
                                           width: max(0, bounds.width - 8),
                                           height: max(0, bounds.height - 4))
        hoverHighlightLayer.ff_applyContinuousCorner(10)
        hoverHighlightLayer.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05),
                                                          in: view.effectiveAppearance)
        hoverHighlightLayer.isHidden = !isPointerHovered || isSelected
    }

    // MARK: - 文件名胶囊宽度（2026-10-19 #11）

    override func viewDidLayout() {
        super.viewDidLayout()
        updateNameCapsuleWidth()
        updateHoverHighlight()
    }

    /// 按文件名实测宽度更新胶囊宽度。
    ///
    /// 胶囊不能直接跟随 nameLabel 的宽度约束：那个约束是撑满 item 左右、且只在
    /// 双行换行时才真正起作用，跟着它会得到一条横贯整个 item 的色带。
    /// 这里取「文字单行宽 + 8」，并以 nameLabel 的实际宽度为上限，
    /// 这样短文件名得到短胶囊，长文件名（含双行）仍被完整包住。
    private func updateNameCapsuleWidth() {
        guard let label = nameLabel, let capsuleWidthConstraint = capsuleWidthConstraint else { return }
        let text = label.stringValue
        guard !text.isEmpty else { return }
        let font = label.font ?? FFDesign.Text.sm
        let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 8
        let maxWidth = max(label.bounds.width, 24)
        let target = min(max(measured, 24), maxWidth)
        guard abs(capsuleWidthConstraint.constant - target) > 0.5 else { return }
        capsuleWidthConstraint.constant = target
    }

    /// Wave3 Task 1: Drop 目标高亮（拖到文件夹 item 上时由 FileGridView 置位）。
    /// 与选中态共用一套视觉应用逻辑（applyVisualState），互不覆盖。
    var isDropTarget: Bool = false {
        didSet {
            applyVisualState()
        }
    }

    override var isSelected: Bool {
        didSet {
            // 任务 F10-9: 访达风格实心蓝半透明选中（v0.6.6）
            // alpha 0.15->0.25 增强可见性（问题10），圆角 6->8 与访达网格一致
            applyVisualState()
            updateHoverHighlight()
        }
    }

    /// Wave3 Task 1: 统一应用选中态 + Drop 高亮态视觉。
    /// - 选中（2026-10-19 #11 改版）：**两块分开**——图标背板填强调色（缩略图盖在上面，
    ///   四周露出 7pt 一圈），文件名单独一个强调色胶囊、文字反白。item 自身不再刷实底。
    /// - Drop 高亮：accent 8% 整块底 + 1.5pt accent 圆角描边 + 圆角 8（拖拽目标语义，
    ///   与选中不同层，可叠加）。
    private func applyVisualState() {
        // item 自身只承载 Drop 淡底；选中不再整块上色
        view.layer?.backgroundColor = isDropTarget
            ? FFAccent.current.withAlphaComponent(0.08).cgColor
            : NSColor.clear.cgColor
        (view as? FFContinuousCornerView)?.continuousCornerRadius = isDropTarget ? 8 : 0

        // 选中态的两块色：图标背板 + 文件名胶囊
        let selectionFill = isSelected ? FFAccent.current.cgColor : NSColor.clear.cgColor
        iconBackdropView.layer?.backgroundColor = selectionFill
        nameCapsuleView.layer?.backgroundColor = selectionFill

        dropBorderView.isHighlighted = isDropTarget
        hoverHighlightLayer.isHidden = !isPointerHovered || isSelected
        applyLabelColor()
    }

    /// 文件名颜色：选中态统一白色（含隐藏文件 / 系统保护文件——与列表选中行一致），
    /// 非选中态按隐藏 / 系统保护的语义色回落。
    private func applyLabelColor() {
        if isSelected {
            nameLabel.textColor = .white
            pathLabel?.textColor = NSColor.white.withAlphaComponent(0.85)
            return
        }
        if entry?.isSystemProtected == true {
            nameLabel.textColor = NSColor.systemRed
        } else {
            nameLabel.textColor = NSColor.labelColor
        }
        pathLabel?.textColor = NSColor.secondaryLabelColor
    }

    // MARK: - Tag Pills（标签药丸）

    /// 配置标签药丸（文件名下方显示，最多 3 个 + "+N"）
    /// 药丸不响应左键点击，右键可弹出移除标签菜单
    private func configureTagPills() {
        guard let entry = entry else { return }
        // v0.6.9: 根据 showFileTags 设置决定是否显示标签药丸
        let showTags = Defaults[.showFileTags]
        if !showTags {
            tagPillContainer.isHidden = true
            return
        }
        // 清除旧药丸
        tagPillContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // P9 真缺陷修复：渲染路径只能读缓存，绝不能同步打 xattr。
        // 原实现 getTags → NativeTagIO.read → getxattr：外置卷 / TCC 未授权时是阻塞系统调用，
        // 集合视图逐格布局时逐个文件调用，直接把主线程钉死（sample 实测）。
        // 预热由 TagBridge.warmCache 在后台完成后经 .ffTagCacheWarmed 通知刷新。
        let tags = TagBridge.shared.cachedTags(path: entry.path)
        if tags.isEmpty {
            tagPillContainer.isHidden = true
            return
        }
        tagPillContainer.isHidden = false
        for tag in tags.prefix(3) {
            if let pill = makeTagPill(tag: tag) {
                // 每个药丸独立右键菜单：右键任意位置 → "移除标签"（仅移除该文件的此标签）
                let menu = NSMenu()
                menu.autoenablesItems = false
                let item = NSMenuItem(title: "移除标签", action: #selector(removeTagFromGrid(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = ["tagName": tag.name, "path": entry.path]
                menu.addItem(item)
                pill.menu = menu
                tagPillContainer.addArrangedSubview(pill)
            }
        }
        if tags.count > 3 {
            if let countPill = makeCountPill(count: tags.count - 3) {
                tagPillContainer.addArrangedSubview(countPill)
            }
        }
    }

    /// 右键移除标签回调
    @objc private func removeTagFromGrid(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let tagName = info["tagName"],
              let path = info["path"] else { return }
        onRemoveTag?(tagName, path)
    }

    /// 创建单个标签药丸（与 FileListView 样式一致）
    private func makeTagPill(tag: Tag) -> NSView? { FFTagChipView(tag: tag) }

    /// 创建 "+N" 计数药丸（无圆点，仅文字）
    private func makeCountPill(count: Int) -> NSView? {
        let pill = FFContinuousCornerView()
        pill.wantsLayer = true
        if #available(macOS 14.0, *) {
            pill.layer?.backgroundColor = ffLayerColor(NSColor.secondarySystemFill, in: view.effectiveAppearance)
        } else {
            pill.layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor, in: view.effectiveAppearance)
        }
        pill.continuousCornerRadius = 9
        pill.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: "+\(count)")
        label.font = FFDesign.Text.sm
        label.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)

        NSLayoutConstraint.activate([
            pill.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        return pill
    }
}

// MARK: - FFGridSectionHeaderView

/// 任务 F10-8: 网格视图分组标题补充视图。
/// 仿访达网格视图分组：浅灰背景、小字号标题（分组名 + 数量）。
private final class FFGridSectionHeaderView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // Wave4 Task 5：分组标题统一 emphasis(11 semibold) 令牌（与列表分组标题同档）
        titleLabel.font = FFDesign.Text.captionEmphasis
        titleLabel.textColor = NSColor.secondaryLabelColor
        titleLabel.backgroundColor = .clear
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        // 任务 F11-5: 计数徽章（与列表视图样式一致：次级字号 + 提示色，无括号）
        countLabel.font = FFDesign.Text.sm
        countLabel.textColor = FFVisualTokens.hint
        countLabel.backgroundColor = .clear
        countLabel.isBezeled = false
        countLabel.drawsBackground = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        // 浅灰背景（次级填充色，仿访达网格分组标题）
        if #available(macOS 14.0, *) {
            NSColor.tertiarySystemFill.setFill()
        } else {
            NSColor.controlBackgroundColor.withAlphaComponent(0.6).setFill()
        }
        dirtyRect.fill()
        // 任务 F11-5: 底部分隔线（与列表视图分组标题一致）
        if #available(macOS 14.0, *) {
            NSColor.separatorColor.withAlphaComponent(0.5).setFill()
        } else {
            NSColor.gridColor.withAlphaComponent(0.5).setFill()
        }
        NSRect(x: 0, y: 0, width: bounds.width, height: 0.5).fill()
        super.draw(dirtyRect)
    }

    /// 设置标题文本（分组名 + 数量徽章，与列表视图样式一致）
    func configure(title: String, count: Int) {
        titleLabel.stringValue = title
        countLabel.stringValue = count > 0 ? "\(count)" : ""
    }
}

// MARK: - DraggingGridFlowLayout（B4-3）

/// 防止 AppKit 在过渡/隐藏帧的无效宽度上求解 item 尺寸并刷屏
/// "The behavior of the UICollectionViewFlowLayout is not defined"。
///
/// 可用宽度 = collectionView.bounds.width − sectionInset 左右 − 滚动宿主 contentInsets 左右；
/// 容不下一个 item（+0.5pt 余量）时不调用 `super.prepare()`、不产出 item 属性。
/// 宽度恢复后 NSCollectionView 会再次触发 prepare，正常网格布局与拖拽全不受影响。
final class DraggingGridFlowLayout: NSCollectionViewFlowLayout {
    /// 当前是否具备可安全求解 item 宽度的几何（过渡/隐藏帧可能 bounds、visibleRect、clip 之一为 0）。
    weak var owner: NSCollectionView?
    var manual: [IndexPath: CGPoint] = [:] {
        didSet { if manual != oldValue { invalidateLayout() } }
    }
    override var collectionViewContentSize: NSSize {
        guard hasValidItemWidth else { return .zero }
        var size = super.collectionViewContentSize
        for point in manual.values { size.height = max(size.height, point.y + itemSize.height + 12) }
        return size
    }
    private func positioned(_ item: NSCollectionViewLayoutAttributes) -> NSCollectionViewLayoutAttributes {
        guard let index = item.indexPath, let origin = manual[index],
              let result = item.copy() as? NSCollectionViewLayoutAttributes else { return item }
        result.frame = NSRect(origin: origin, size: itemSize)
        result.zIndex = 1
        return result
    }
    var hasValidItemWidth: Bool {
        guard let cv = collectionView ?? owner else { return false }
        let insets = cv.enclosingScrollView?.contentInsets ?? NSEdgeInsets()
        // 实测：卡片压缩动画中 cv.bounds.width=165 时，
        // 滚动裁剪区 / visibleRect 可能只有 34pt。AppKit 按实际可见宽度判定，
        // 只看 bounds 仍会刷警告 —— 三者取最小才是有效宽度。
        let clipWidth = cv.enclosingScrollView?.contentView.bounds.width ?? cv.bounds.width
        let effectiveWidth = min(cv.bounds.width, cv.visibleRect.width, clipWidth)
        let available = effectiveWidth - sectionInset.left - sectionInset.right
            - insets.left - insets.right
        return effectiveWidth > 1 && available >= itemSize.width + 0.5
    }

    override func prepare() {
        guard hasValidItemWidth else { return }
        super.prepare()
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard hasValidItemWidth else { return [] }
        let automatic = super.layoutAttributesForElements(in: rect)
        guard !manual.isEmpty else { return automatic }
        var result = automatic.filter { item in item.indexPath.map { manual[$0] == nil } ?? true }
        for (index, point) in manual where NSRect(origin: point, size: itemSize).intersects(rect) {
            if let item = super.layoutAttributesForItem(at: index) { result.append(positioned(item)) }
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard hasValidItemWidth else { return nil }
        return super.layoutAttributesForItem(at: indexPath).map(positioned)
    }
}

/// 过渡帧（宽度不足/ visibleRect=0）期间顶替 FlowLayout 的空布局：
/// 不参与 NSCollectionViewFlowLayout 的 item 宽度求解，因而 AppKit 不会进入未定义行为并刷警告。
private final class DraggingPlaceholderLayout: NSCollectionViewLayout {
    override var collectionViewContentSize: NSSize { .zero }
    override func prepare() {}
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] { [] }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? { nil }
}

// MARK: - DraggingCollectionView

/// 自定义 NSCollectionView 子类：覆盖拖拽源操作掩码，支持同卷移动/跨卷复制
// 非 private（internal）：MainWindowController 的 isFilePaneResponder 需用类型判断
// 文件面板焦点（全局键盘 monitor），private 类跨文件不可见。
class DraggingCollectionView: NSCollectionView {
    /// 空格键触发 QuickLook 通知（collectionView 为 first responder 时，空格被 NSCollectionView
    /// 默认 keyDown/interpretKeyEvents 消耗，需在此拦截转发给 FileGridView.keyDown 同款逻辑）
    var onSpaceKey: (() -> Void)?
    /// Enter 键触发内联重命名（collectionView 为 firstResponder 时 Enter 被其 keyDown 消耗，
    /// 不冒泡到 FileGridView.keyDown，需在此拦截转发）
    var onEnterKey: (() -> Void)?
    /// Del 键触发删除（移到废纸篓，访达语义）
    var onDeleteKey: (() -> Void)?
    /// 左键按下时激活所在面板（覆盖空白处与已选中项的单击）。
    var rangeClick: ((IndexPath, NSEvent.ModifierFlags) -> Bool)?
    var onMouseDown: (() -> Void)?
    /// 双击网格项时回传命中的 IndexPath（NSCollectionViewDelegate 无 doubleClickItemAt 协议方法）。
    var onDoubleClickItemAt: ((IndexPath) -> Void)?

    /// 修复网格视图空格预览不可用：NSCollectionView 默认 acceptsFirstResponder=false，
    /// 点击网格项不成为 firstResponder——performKeyEquivalent 只沿 responder chain 分发，
    /// 列表 tableView（有 firstResponder 守卫）不拦、本视图也不在链上 → 空格无响应。
    /// 设为 true 后点击网格项即成为 firstResponder，空格事件沿链到达本视图被拦截。
    override var acceptsFirstResponder: Bool { true }

    /// B4-3：正常网格用的 FlowLayout 强引用；几何无效时临时换成占位布局，恢复后切回。
    var preferredGridLayout: NSCollectionViewLayout?
    private var isPlaceholderGridLayoutActive = false

    private func synchronizeGridLayoutForCurrentGeometry() {
        guard let preferred = preferredGridLayout as? DraggingGridFlowLayout else { return }
        let valid = preferred.hasValidItemWidth
        if valid {
            if isPlaceholderGridLayoutActive {
                isPlaceholderGridLayoutActive = false
                collectionViewLayout = preferred
            }
        } else if !isPlaceholderGridLayoutActive {
            isPlaceholderGridLayoutActive = true
            collectionViewLayout = DraggingPlaceholderLayout()
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        synchronizeGridLayoutForCurrentGeometry()
    }

    override func setBoundsSize(_ newSize: NSSize) {
        super.setBoundsSize(newSize)
        synchronizeGridLayoutForCurrentGeometry()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        synchronizeGridLayoutForCurrentGeometry()
    }

    /// B4-3：过渡帧（可见宽为 0 / 小于一个 item+inset）绝不进入 NSCollectionViewFlowLayout
    /// 的布局求解；宽度恢复后再由原 FlowLayout 正常排布。
    override func layout() {
        synchronizeGridLayoutForCurrentGeometry()
        guard collectionViewLayout is DraggingGridFlowLayout else { return }
        if bounds.width <= 1 || bounds.height <= 1 || visibleRect.width <= 1 { return }
        super.layout()
    }

    /// 点击网格项时显式转移 firstResponder 到本视图（acceptsFirstResponder 只允许，
    /// NSCollectionView 点击默认不自动抢焦点——不转移则空格/Enter 事件沿旧链分发无效）
    /// F06 真缺陷修复：旧实现在 `super.mouseDown` **之后**才抢 firstResponder，
    /// 首次点击的选中/拖拽会话已按旧焦点处理。改为先抢焦点（编辑中的 NSTextView 例外），
    /// 再交给 super —— 单次点击即完成焦点转移与选中，且不打断拖拽会话。
    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        if !(window?.firstResponder is NSTextView) {
            window?.makeFirstResponder(self)
        }
        if let index = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
           rangeClick?(index, event.modifierFlags) == true { return }
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            let point = convert(event.locationInWindow, from: nil)
            if let indexPath = indexPathForItem(at: point) {
                onDoubleClickItemAt?(indexPath)
            }
        }
    }

    override func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return [.copy, .move, .delete]
    }

    /// 拦截 QuickLook 键触发预览。
    /// 用 performKeyEquivalent 而非 keyDown：NSCollectionView 的字符键先经 interpretKeyEvents
    /// 处理，keyDown 可能收不到（问题 5 根因）。
    /// G2: performKeyEquivalent 由 NSWindow 对所有可见 responder 分发，必须校验本视图
    /// （或其子视图）是 firstResponder 才拦截，否则双网格面板时空格 QuickLook 打到错误面板。
    /// Wave2 P0-3：判定键经 ShortcutCenter 读取 shortcut_quicklook 设置（默认空格）。
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder is NSTextView { return false }
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            let fr = window?.firstResponder as? NSObject
            // N01：条件里已判 `fr is NSView`，用 as? 去掉强制转换。
            let isMyResponder = (fr === self) || ((fr as? NSView)?.isDescendant(of: self) == true)
            if isMyResponder {
                FFDebug.log("DraggingCollectionView.performKeyEquivalent: quicklook key intercepted")
                onSpaceKey?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Wave2 P0-3：键位判定经 ShortcutCenter 读设置（默认 空格/Return/Del = 原硬编码行为；
        // shortcut_rename 配置为 Return(36) 时已兼容小键盘 Enter 76）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event) {
            onSpaceKey?()
            return
        }
        // 修复网格 Enter 重命名：拦截 Enter 转发给 FileGridView.beginInlineRename
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutRename, event: event) {
            onEnterKey?()
            return
        }
        // Del 删除（访达语义：keyCode 51 = backspace/Del）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutDelete, event: event) {
            onDeleteKey?()
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Wave4 Task 4: 网格缩放手势入口（⌘+滚轮 / 捏合）
    //
    // collectionView 是滚动事件 responder 链的第一环：若不在本子类拦截，
    // 事件会被 NSScrollView 消费为普通滚动，FileGridView 永远收不到。

    /// ⌘+滚轮缩放回调（携带本次滚轮 deltaY，向上滚为负 → 放大）
    var onCommandScrollDelta: ((CGFloat) -> Void)?
    /// 捏合手势缩放回调（携带本次 magnification 增量）
    var onMagnifyDelta: ((CGFloat) -> Void)?

    override public func scrollWheel(with event: NSEvent) {
        // 仅 ⌘+滚轮作为缩放入口，普通滚动仍交给 NSScrollView
        if event.modifierFlags.contains(.command), event.deltaY != 0 {
            onCommandScrollDelta?(event.deltaY)
            return
        }
        super.scrollWheel(with: event)
    }

    override public func magnify(with event: NSEvent) {
        // 捏合手势始终缩放（访达网格视图语义），不走 super（无系统默认捏合行为）
        onMagnifyDelta?(event.magnification)
    }
}

// MARK: - FileGridView

/// NSCollectionView-based grid view with thumbnails
public class FileGridView: NSView, FFRegionAware {
    /// §5.17 数据流第二批：selector 式通知观察 token（deinit 自动清理）
    var noteTokens: [FFNoteSelectorToken] = []


    /// 网格属于面板区：按下不产生任何拖动
    var ffRegion: FFRegion { .panel }

    /// 2026-10-20 #1：网格区不参与窗口拖动（列表空白处要保留框选）
    public override var mouseDownCanMoveWindow: Bool { false }
    var collectionForTesting: NSCollectionView { collectionView }
    var branchForTesting: String? { temporaryPath }
    private var collectionView: NSCollectionView!
    private var scrollView: NSScrollView!
    /// Wave 2 · W2-A6：底部 Scroll Edge 柔和过渡（完全穿透的纯视觉遮罩）。
    private let scrollEdgeFade = FFScrollEdgeFadeView(frame: .zero)
    /// B2：滚动偏移回调（驱动单栏大标题收起/恢复）。
    var onVerticalScrollOffset: ((CGFloat) -> Void)?
    /// E00：见 FileListView 同名属性的说明（最大偏移用于区分橡皮筋）。
    var onVerticalScrollMetrics: ((CGFloat, CGFloat) -> Void)?

    /// F06 真缺陷修复：旧实现读 `scrollView.verticalScroller?.doubleValue`，
    /// 而在 `.overlay` 悬浮滚动条下该值**恒为 0** —— 网格视图滚动永远不触发卡头紧凑/展开。
    /// 改为与 `FileListView.verticalOffset` 完全同源：直接读 clipView 的 `bounds.origin.y`。
    private func reportVerticalScrollOffset() {
        guard let scrollView else { return }
        let offset = abs(scrollView.contentView.bounds.origin.y + scrollView.contentInsets.top)
        let clipHeight = scrollView.contentView.bounds.height
        let docHeight = scrollView.documentView?.frame.height ?? 0
        let maxOffset = max(0, docHeight - clipHeight)
        onVerticalScrollOffset?(offset)
        onVerticalScrollMetrics?(offset, maxOffset)
    }
    private var titleScrollObserver: NSObjectProtocol?
    /// D06：供测试断言滚动条确实是悬浮 + 静止自动隐藏。
    var scrollerConfigurationForTesting: (style: NSScroller.Style, autohides: Bool, vertical: Bool, horizontal: Bool) {
        (scrollView.scrollerStyle, scrollView.autohidesScrollers,
         scrollView.hasVerticalScroller, scrollView.hasHorizontalScroller)
    }

    /// H05：网格仍是普通 `NSScrollView`（本轮只把列表换成真悬浮子类）。
    var scrollViewIsOverlayForTesting: Bool { scrollView is FFOverlayScrollView }
    private var cancellables = Set<AnyCancellable>()

    /// Wave2 P0-1：keyViewLoop 焦点落点（内部集合视图）。
    /// MainWindowController 构建面板 keyViewLoop 时把链尾接到此视图。
    var keyFocusTarget: NSView? { collectionView }

    /// 核心旅程 J3（⌘F → ↑↓ → Enter）：搜索框按 ↓/↑ 时把焦点交给网格，
    /// 选中第一个 / 最后一个项目并滚动到可见。
    func focusFirstSelectableItem(toLast: Bool) {
        let count = collectionView.numberOfItems(inSection: 0)
        guard count > 0 else { return }
        let item = toLast ? count - 1 : 0
        let indexPath = IndexPath(item: item, section: 0)
        collectionView.selectItems(at: [indexPath], scrollPosition: toLast ? .bottom : .top)
        window?.makeFirstResponder(collectionView)
    }

    /// J03：按路径选中某个网格项（胶片条 / ←→ 切换图片后反向同步源列表）。
    /// 不抢 firstResponder —— 焦点可能还在预览卡片上。
    @discardableResult
    func selectPath(_ path: String) -> Bool {
        guard let index = displayEntries.firstIndex(where: { $0.path == path }) else { return false }
        let indexPath = indexPath(forFlatIndex: index)
        guard collectionView.selectionIndexPaths != [indexPath] else { return true }
        collectionView.selectItems(at: [indexPath], scrollPosition: [])
        collectionView.scrollToItems(at: [indexPath], scrollPosition: .nearestHorizontalEdge)
        return true
    }

    /// V0.8.0：详情栏浮层遮挡补偿（与 `FileListView.setBottomOverlayInset` 同语义）。
    /// 网格滚到底时最后一行图标不应被详情栏盖住，故在滚动内容底部预留浮层等高空白。
    /// v0.8.1 Task 2.2：终端抽屉开合状态（与 FileListView 同一维度）。
    private(set) var dockTerminalOpen = false
    /// P2-9：终端抽屉当前高度（拖拽调高后变化；默认契约 136pt）。
    private(set) var dockTerminalHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight
    private(set) var dockBarHeight: CGFloat = 0

    /// v0.8.1 Task 2.2：唯一避让入口——高度走 FFDockLayoutContract 契约真源。

    /// Wave 2 · W2-A6：内容是否真的超出可视区（决定底部渐隐该不该出现）。
    ///
    /// 判据取「文档高度 > 可视高度」。不能只看 `dockBarHeight > 0`：
    /// 空目录或只有两三行时列表根本没得滚，这时在底部压一条渐隐，
    /// 读起来像「下面还有内容被挡住了」。
    var hasScrollableOverflow: Bool {
        guard let sv = scrollView, let doc = sv.documentView else { return false }
        return doc.frame.height > sv.contentView.bounds.height + 1
    }
    func applyDockBottomAvoidance(barHeight: CGFloat,
                                  terminalOpen: Bool,
                                  terminalHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight) {
        dockBarHeight = barHeight
        dockTerminalOpen = terminalOpen
        dockTerminalHeight = terminalHeight
        let inset = FFDockLayoutContract.bottomOverlayInset(barHeight: barHeight,
                                                            terminalOpen: terminalOpen,
                                                            terminalHeight: terminalHeight)
        guard let sv = scrollView else { return }
        // 修复 D-01 C：滚动条轨道也在详情栏上缘结束
        sv.scrollerInsets = NSEdgeInsets(top: sv.scrollerInsets.top,
                                         left: sv.scrollerInsets.left,
                                         bottom: inset,
                                         right: sv.scrollerInsets.right)
        guard abs(sv.contentInsets.bottom - inset) > 0.5 else { return }
        sv.automaticallyAdjustsContentInsets = false
        sv.contentInsets = NSEdgeInsets(
            top: sv.contentInsets.top,
            left: sv.contentInsets.left,
            bottom: inset,
            right: sv.contentInsets.right
        )
        // Wave 2 · W2-A6：把「底坞避让高度 + 内容是否溢出」交给底部渐隐层。
        scrollEdgeFade.update(dockBarHeight: dockBarHeight, hasOverflow: hasScrollableOverflow)
    }
    /// 终端抽屉开合：沿用当前栏高重算避让（184 / 312 两档由此进入）。
    func setDockTerminalOpen(_ open: Bool) {
        applyDockBottomAvoidance(barHeight: dockBarHeight, terminalOpen: open,
                                 terminalHeight: dockTerminalHeight)
    }

    /// 兼容入口：只给栏高，终端状态沿用当前值。
    func setBottomOverlayInset(_ height: CGFloat) {
        applyDockBottomAvoidance(barHeight: height, terminalOpen: dockTerminalOpen,
                                 terminalHeight: dockTerminalHeight)
    }
    var scrollerBottomInsetForTesting: CGFloat { scrollView?.scrollerInsets.bottom ?? 0 }
    /// v0.8.1 Task 2.2：内容避让测试钩子（与 FileListView 同名同语义）。
    var bottomOverlayInsetForTesting: CGFloat { scrollView?.contentInsets.bottom ?? 0 }

    private var lastFilesCount: Int = -1

    // 任务 F10-8: 分组渲染缓存。
    // - displayEntries: 按分组顺序拼接的所有文件条目（与各 section item 顺序一致）
    // - sectionKeys: 每个 section 的分组名（与 displayEntries 的 section 切片对应）
    // - sectionStarts: 每个 section 在 displayEntries 中的起始下标（用于 indexPath -> flatIndex 映射）
    // groupBy == "none" 时为单 section（无分组标题），displayEntries == viewModel.files 顺序
    private var displayEntries: [FileEntry] = []
    private var sectionKeys: [String] = []
    private var sectionStarts: [Int] = []

    // 任务 F10-8: 上次刷新记录的分组维度（检测变化决定是否刷新）
    private var currentGroupBy: String = "none"
    private var currentSortField: SortField = .name
    private var currentSortAscending: Bool = true

    // 任务 F10-8: reload 期间标志位，防止 restoreSelection -> didSelectItemsAt ->
    // state.selectedFiles 变更 -> @Published 发射形成循环（与 FileListView.isReloading 对称）
    private var isReloading: Bool = false

    /// 任务 T12: 面板状态浮层（加载/空/错误+重试/删除进度），由 PaneState 真值驱动
    private let stateOverlayView = FFPaneStateOverlayView()

    // 问题 7 根因修复：拖拽过程中持续捕获修饰键（用于 ⌘ 判断，访达语义）。
    // 在 draggingEntered/draggingUpdated 中持续写入，draggingEnded 复位。
    private var lastDragModifierFlags: NSEvent.ModifierFlags = []

    // Wave3 Task 1: Drop 目标高亮状态（主线程专用）。
    // - highlightedItemPath: 当前高亮的文件夹 item 路径（用路径而非 IndexPath 定位，
    //   reloadData 重建 item 后旧下标失效）
    // - dropHighlightOverlay: 容器级高亮浮层（拖到空白区/文件项 = 落入当前目录）
    private var highlightedItemPath: String? = nil
    private let dropHighlightOverlay = FFDropHighlightBorderView()

    // Wave3 Task 2: Spring Loading 驻留展开状态（主线程专用）。
    // 悬停文件夹 item 1.0s 后自动进入该文件夹（Finder 驻留展开语义）。
    private var springLoadingWorkItem: DispatchWorkItem?
    /// 当前计时中的驻留展开目标文件夹
    private var springTargetPath: String? = nil
    /// 本次拖拽会话内已驻留展开过的文件夹（防重入：同文件夹只触发一次）
    private let edgeScroll = FFDirectoryEdgeScroll()
    private var springFiredPaths: Set<String> = []

    /// Wave3 Task 5: 两指轻扫节流器（前进/后退动画期间忽略重复轻扫）
    private lazy var swipeThrottler = FFSwipeThrottler()

    // Wave4 Task 4: 网格图标大小（状态驱动 itemSize）
    // UserDefaults `grid_icon_size`，缺省回退 112，范围 80–200；
    // ⌘+滚轮 / 捏合手势实时调整 + invalidateLayout，设置页滑杆经通知同步，跨会话记忆。
    private static let gridIconSizeRange: ClosedRange<CGFloat> = 80...200

    /// 当前网格图标大小（item 宽；item 高 = 宽 + 12 = 112×124，为标签药丸行预留）
    private var gridIconSize: CGFloat = FileGridView.currentGridIconSize()
    private var gridConfig: FFDirectoryViewConfig?
    private var gridPath = ""
    private var rightLabel = false
    private var positions: [String: CGPoint] = [:]
    private var gridCollapsed = Set<String>()
    private var collapseScope = ""
    private var temporaryPath: String?
    private var temporaryEntries: [FileEntry]?
    private var springRead: Task<Void, Never>?
    private var savedScroll: NSPoint?
    private var gridLayout: DraggingGridFlowLayout? {
        (collectionView as? DraggingCollectionView)?.preferredGridLayout as? DraggingGridFlowLayout
    }

    private func updateGridGeometry() {
        guard let layout = gridLayout, let config = viewModel?.state.directory else { return }
        let width = max(1, scrollView.contentSize.width)
        let edge = min(160, max(36, config.iconSize))
        gridIconSize = edge * 112 / 88
        let right = config.labelPosition.resolved(cardWidth: width, iconSize: edge) == .right
        let size = NSSize(width: min(max(1, width - 20), right ? edge + 156 : max(98, edge + 24)),
                          height: right ? max(72, edge + 18) : edge + 68)
        if size != layout.itemSize || right != rightLabel {
            rightLabel = right
            layout.itemSize = size
            layout.invalidateLayout()
            for case let item as FileGridCollectionViewItem in collectionView.visibleItems() {
                item.setLabelOnRight(right)
                item.applyThumbnailMaxEdge(edge)
            }
        }
        var locations: [IndexPath: CGPoint] = [:]
        if config.arrangeMode != .auto, viewModel?.state.groupBy == "none", temporaryPath == nil, !positions.isEmpty {
            for (i, entry) in displayEntries.enumerated() {
                guard let point = positions[entry.path] else { continue }
                locations[IndexPath(item: i, section: 0)] = CGPoint(x: max(0, min(width - size.width, point.x)), y: point.y)
            }
        }
        layout.manual = locations
    }

    func arrange(_ urls: [URL], point: NSPoint, commit: Bool) -> Bool {
        guard let vm = viewModel, temporaryPath == nil, vm.state.groupBy == "none", !urls.isEmpty,
              vm.state.directory.arrangeMode != .auto, let layout = gridLayout,
              urls.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL.path == vm.currentPath }) else { return false }
        guard commit else { return true }
        let size = layout.itemSize
        let dx = size.width + layout.minimumInteritemSpacing
        let dy = size.height + layout.minimumLineSpacing
        var changes = [String: CGPoint]()
        for (i, url) in urls.enumerated() {
            var pos = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2 + CGFloat(i) * dy)
            if vm.state.directory.arrangeMode == .snap {
                pos.x = ((pos.x - 8) / dx).rounded() * dx + 8
                pos.y = ((pos.y - 8) / dy).rounded() * dy + 8
            }
            changes[url.path] = CGPoint(x: max(0, pos.x), y: max(0, pos.y))
        }
        positions.merge(changes) { _, new in new }
        vm.directoryPreferenceStore?.place(changes, in: vm.currentPath)
        updateGridGeometry()
        return true
    }

    func previewBranch(_ path: String) {
        springRead?.cancel()
        let root = viewModel?.currentPath
        springRead = Task { @MainActor [weak self] in
            guard let entries = try? await FFDirectoryService.shared.list(path: path),
                  !Task.isCancelled, let self, let vm = self.viewModel, root == vm.currentPath else { return }
            if self.savedScroll == nil { self.savedScroll = self.scrollView.contentView.bounds.origin }
            self.temporaryPath = path
            self.temporaryEntries = vm.visibleTreeChildren(entries)
            self.reloadData()
            self.scrollView.contentView.scroll(to: .zero)
        }
    }

    func restoreBranch() {
        springRead?.cancel()
        springRead = nil
        guard temporaryPath != nil else { return }
        temporaryPath = nil
        temporaryEntries = nil
        reloadData()
        if let savedScroll { scrollView.contentView.scroll(to: savedScroll) }
        savedScroll = nil
    }

    /// 读取当前图标大小（设置页滑杆与手势缩放共用：未保存回退 112，夹紧 80–200）
    static func currentGridIconSize() -> CGFloat {
        clampIconSize(CGFloat(Defaults[.gridIconSize]))
    }

    /// 夹紧图标大小到合法范围；未保存过（0）时回退默认 112（2026-10-19 #8：112×124 / 缩略图 88）。
    /// 旧默认 120 一次性迁移到 112（120 从未暴露过自定义入口之外的意义，视为出厂值）。
    private static func clampIconSize(_ value: CGFloat) -> CGFloat {
        guard value > 0 else { return 112 }
        let migrated = (value == 120) ? 112 : value
        return min(gridIconSizeRange.upperBound, max(gridIconSizeRange.lowerBound, migrated))
    }

    /// 当前缩略图最长边：112pt 基准对应 88pt（2026-10-19 #8），随 itemSize 等比联动
    private var currentThumbnailMaxEdge: CGFloat {
        round(gridIconSize * 88.0 / 112.0)
    }

    public var viewModel: PaneViewModel? {
        didSet {
            // 清空旧订阅，防止累积泄漏
            cancellables.removeAll()
            collectionView.dataSource = self
            collectionView.delegate = self
            // 任务 T12: 状态浮层绑定（由 PaneState 真值驱动，独立于网格刷新逻辑）
            stateOverlayView.viewModel = viewModel
            // 任务 F10-8: 初始构建分组缓存
            rebuildDisplayEntries()
            viewModel?.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    guard let self = self else { return }
                    // 任务 F10-8: files 数量变化 / 分组维度变化 / 排序变化时刷新
                    let needReload = self.gridConfig != state.directory || self.gridPath != state.path || self.lastFilesCount != state.files.count
                        || self.currentGroupBy != state.groupBy
                        || self.currentSortField != state.sortField
                        || self.currentSortAscending != state.sortAscending
                    if needReload {
                        self.lastFilesCount = state.files.count
                        self.currentGroupBy = state.groupBy
                        self.currentSortField = state.sortField
                        self.currentSortAscending = state.sortAscending
                        self.reloadData()
                    }
                }
                .store(in: &cancellables)
            reloadData()
            // 重命名等"数量不变"操作：state sink 只比较数量不刷新，需强制 reloadData
            // v0.7.4 修复：先移除旧 observer 再注册——viewModel 被多次赋值时，
            // 不加 removeObserver 会累积重复监听，post 一次通知触发 N 次 forceReload
            // （实测日志出现 25 次重复 forceReload 风暴）。
            noteTokens.append(ffObserveSelector(.fileListContentChanged, selector: #selector(forceReload(_:))))
        }
    }

    /// 内容变更强制刷新（重命名等数量不变操作）。
    /// v0.7.4 修复 3：通知携带目录路径。若本面板显示的目录 = 变更目录，
    /// 说明数据可能过期（尤其对侧面板未随 renameFile 刷新），先 refresh() 重读磁盘再 reloadData。
    @objc private func forceReload(_ notification: Notification) {
        let changedPath = (notification.userInfo?["path"] as? String) ?? ""
        if let vm = viewModel, !changedPath.isEmpty, vm.currentPath == changedPath {
            FFDebug.log("FileGridView.forceReload: 目录匹配 \(changedPath)，refresh 重读磁盘")
            vm.refresh()
        } else {
            FFDebug.log("FileGridView.forceReload")
            reloadData()
        }
    }

    /// 任务 F10-8: 根据 viewModel.groupedFiles 重建分组缓存。
    /// 将各分组的 entries 按顺序拼接为 displayEntries，并记录每个 section 的起始下标。
    private func rebuildDisplayEntries() {
        guard let viewModel = viewModel else {
            displayEntries = []
            sectionKeys = []
            sectionStarts = []
            return
        }
        if gridPath != viewModel.currentPath {
            gridPath = viewModel.currentPath
            positions = viewModel.directoryPreferenceStore?.positions(for: gridPath) ?? [:]
            temporaryPath = nil
            temporaryEntries = nil
            savedScroll = nil
        }
        gridConfig = viewModel.state.directory
        let scope = gridPath + "::" + viewModel.state.groupBy
        if collapseScope != scope {
            collapseScope = scope
            gridCollapsed = viewModel.directoryPreferenceStore?.collapsedGroupIDs(for: gridPath, groupBy: viewModel.state.groupBy) ?? []
        }
        let groups = temporaryEntries.map { [(key: "全部", entries: $0)] } ?? viewModel.groupedFiles
        var entries: [FileEntry] = []
        var keys: [String] = []
        var starts: [Int] = []
        for group in groups {
            keys.append(group.key)
            starts.append(entries.count)
            if !gridCollapsed.contains(group.key) { entries.append(contentsOf: group.entries) }
        }
        displayEntries = entries
        sectionKeys = keys
        sectionStarts = starts

        // 任务 F10-8: groupBy == "none" 时隐藏分组标题（headerReferenceSize = 0），
        // 避免网格顶部出现 24pt 空白标题条；分组时恢复 24pt 标题高度。
        if let layout = collectionView?.collectionViewLayout as? NSCollectionViewFlowLayout {
            let newSize: CGFloat = (viewModel.state.groupBy == "none" || temporaryPath != nil) ? 0 : 24
            if layout.headerReferenceSize.height != newSize {
                layout.headerReferenceSize = NSSize(width: 0, height: newSize)
                // invalidateLayout 确保 layout 重新计算（headerReferenceSize 变化需失效缓存）
                layout.invalidateLayout()
            }
        }
    }

    /// 任务 F10-8: indexPath -> displayEntries 中的扁平下标
    private func flatIndex(for indexPath: IndexPath) -> Int {
        guard indexPath.section < sectionStarts.count else { return indexPath.item }
        return sectionStarts[indexPath.section] + indexPath.item
    }

    /// 任务 F10-8: displayEntries 扁平下标 -> (section, item)
    private func indexPath(forFlatIndex flatIndex: Int) -> IndexPath {
        guard !sectionStarts.isEmpty else { return IndexPath(item: flatIndex, section: 0) }
        // 找到最后一个 sectionStarts[s] <= flatIndex 的 section
        var section = 0
        for (s, start) in sectionStarts.enumerated() where start <= flatIndex {
            section = s
        }
        let item = flatIndex - sectionStarts[section]
        return IndexPath(item: item, section: section)
    }

    /// 对侧面板的 ViewModel（由 MainWindowController 在 setupUI 中注入），
    /// 用于拖拽 undo/redo 后刷新对侧面板（跨面板拖拽时源面板需同步更新）
    weak var counterpartViewModel: PaneViewModel?

    /// 面板方向（由 MainWindowController 注入），用于右键菜单"移动/复制到另一面板"的箭头方向。
    /// 与 FileListView.panelSide 对称（P0#7 修复）。
    /// 注：PaneSide 为 internal 类型，故此属性为 internal（同模块内可访问）
    var panelSide: PaneSide?

    /// 当前面板方向（优先使用 panelSide，否则根据 identifier 推断）
    private var effectiveSide: PaneSide {
        if let panelSide = panelSide { return panelSide }
        return identifier?.rawValue == "right" ? .right : .left
    }

    /// 统一操作控制器：所有右键菜单操作、键盘操作、内联重命名由控制器统一处理。
    /// 视图只需实现 FFPaneViewHost 协议提供视图特有信息，新增视图零重复、零重测。
    private(set) lazy var actionsController: FFPaneActionsController = FFPaneActionsController(host: self)

    /// 标签二级菜单（动态构建：每次显示前由 actionsController 的 NSMenuDelegate 重建内容）
    private(set) lazy var tagsSubmenu: NSMenu = {
        let menu = NSMenu()
        menu.delegate = actionsController
        return menu
    }()

    public var onDoubleClick: ((FileEntry) -> Void)?
    public var onSelectionChanged: (([FileEntry]) -> Void)?
    /// 点击 item 时激活面板（与 FileListView 一致）
    public var onActivatePane: (() -> Void)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    @objc private func refreshVisibleFolders(_ note: Notification) {
        let changedPath = note.userInfo?["path"] as? String
        guard window != nil, let collectionView else { return }
        let paths = collectionView.visibleItems().compactMap { item -> IndexPath? in
            guard let entry = (item as? FileGridCollectionViewItem)?.entry, entry.isDirectory,
                  changedPath == nil || changedPath == entry.path else { return nil }
            return collectionView.indexPath(for: item)
        }
        if !paths.isEmpty { collectionView.reloadItems(at: Set(paths)) }
    }

    private func setupUI() {
        NotificationCenter.default.addObserver(self, selector: #selector(refreshVisibleFolders),
            name: ThumbnailManager.workspaceIconsChanged, object: nil)
        // 任务 F11-1: 操作区实体背景（v0.6.7）
        // 此前为透明背景透出 NSVisualEffectView 玻璃态；现改为实体（日间#F5F5F5/夜间#2D2D2D），
        // 与 MainWindowController.createPaneContainer 的容器实体背景一致，
        // 实体背景上选中蓝色清晰可见（解决 v0.6.6 问题14 的最终方案）
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        // D06（2026-11-27）：网格区此前漏配 overlay —— 系统宽滚动条会占掉内容宽度，
        // 静止时也不淡出；与列表区保持同一套悬浮样式。
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller = FFScroller.vertical()
        scrollView.horizontalScroller = FFScroller.horizontal()
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.backgroundColor = .clear
        scrollView.contentView.postsBoundsChangedNotifications = true
        titleScrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.reportVerticalScrollOffset()
        }

        // 任务 F10-8: 改用 NSCollectionViewFlowLayout 以支持分组 section header（补充视图）。
        // NSCollectionViewGridLayout 不支持补充视图，无法渲染分组标题。
        // FlowLayout 横向排列填满一行后换行，与网格视觉效果一致，且支持 headerReferenceSize。
        let layout = DraggingGridFlowLayout()
        // Wave4 Task 4: itemSize 由图标大小状态驱动（2026-10-19 #8：默认 112×124，范围 80–200）
        // Wave 4C · W4C-9 #8：行高 **+12 → +30**。
        //
        // +12 只够画一格图标，文件名行里 `p` / `_` / `g` 的下伸部分（descender）
        // 会被格子底边直接切平 —— 真机上「jpg」「png」的下半截永远少一块。
        // +30 给出「图标 + 两行标题（含下伸）」的完整呼吸空间。
        layout.itemSize = NSSize(width: gridIconSize, height: gridIconSize + 30)
        layout.minimumInteritemSpacing = FFMainWindowMetrics.Grid.spacing
        layout.minimumLineSpacing = FFMainWindowMetrics.Grid.spacing
        layout.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        // 分组标题高度（仿访达网格视图分组标题）
        layout.headerReferenceSize = NSSize(width: 0, height: 24)

        collectionView = DraggingCollectionView()
        layout.owner = collectionView
        layout.sectionHeadersPinToVisibleBounds = true
        (collectionView as? DraggingCollectionView)?.preferredGridLayout = layout
        // 任务 T5: QuickLook 空格键修复（网格视图）。collectionView 是 first responder 时空格被
        // NSCollectionView 消耗，不会冒泡到 FileGridView.keyDown → 在 DraggingCollectionView 拦截转发。
        // side 动态取 self.getSide()（identifier 由 MainWindowController 在 init 之后设置）。
        (collectionView as? DraggingCollectionView)?.onSpaceKey = { [weak self] in
            guard let self = self else { return }
            // object=self（本面板实例）：接收方 isOwnPaneNotification 据此过滤跨窗口请求，防双窗口 QL 双开（审查 Minor 3）
            NotificationCenter.default.post(name: .fileListRequestQuickLook, object: self, userInfo: ["side": self.getSide()])
        }
        // Enter 键 → 内联重命名（与 Finder 一致，委托给 actionsController）
        (collectionView as? DraggingCollectionView)?.onEnterKey = { [weak self] in
            FFDebug.log("DraggingCollectionView.onEnterKey 触发")
            self?.actionsController.beginInlineRename()
        }
        // Del 键 → 移到废纸篓（与 Finder 一致，委托给 actionsController）
        (collectionView as? DraggingCollectionView)?.onDeleteKey = { [weak self] in
            FFDebug.log("DraggingCollectionView.onDeleteKey 触发")
            self?.actionsController.deleteSelected(nil)
        }
        (collectionView as? DraggingCollectionView)?.rangeClick = { [weak self] index, flags in
            self?.extendSelection(at: index, flags: flags) ?? false
        }
        (collectionView as? DraggingCollectionView)?.onMouseDown = { [weak self] in
            self?.onActivatePane?()
        }
        (collectionView as? DraggingCollectionView)?.onDoubleClickItemAt = { [weak self] indexPath in
            guard let self else { return }
            let flatIdx = self.flatIndex(for: indexPath)
            guard flatIdx >= 0, flatIdx < self.displayEntries.count else { return }
            self.onDoubleClick?(self.displayEntries[flatIdx])
        }
        // Wave4 Task 4: ⌘+滚轮 / 捏合缩放网格图标（回调由 DraggingCollectionView 在事件
        // responder 链第一环拦截后转发，见该类注释）
        (collectionView as? DraggingCollectionView)?.onCommandScrollDelta = { [weak self] deltaY in
            guard let self = self else { return }
            // AppKit deltaY > 0 = 上滚 → 应放大（与访达 ⌘+上滚放大一致；实测曾用减号导致方向颠倒）
            self.applyGridIconSize(self.gridIconSize + deltaY * 4)
        }
        (collectionView as? DraggingCollectionView)?.onMagnifyDelta = { [weak self] magnification in
            guard let self = self else { return }
            self.applyGridIconSize(self.gridIconSize * (1 + magnification))
        }
        // 设置页滑杆改图标大小后广播同步（persist=false 避免写回风暴）
        noteTokens.append(ffObserveSelector(.gridIconSizeChanged, selector: #selector(gridIconSizeDidChange)))
        // P9：标签缓存预热完成后必须重绘——渲染路径现在只读缓存，
        // 没有这条通知，药丸会一直是空的（首次进目录 filenames 已出、标签迟迟不现）。
        noteTokens.append(ffObserveSelector(.ffTagCacheWarmed, selector: #selector(tagCacheWarmed(_:))))
        collectionView.collectionViewLayout = layout
        // 任务 F11-1: collectionView 实体背景（v0.6.7）
        // 配合操作区容器实体背景，不再透明。实体背景上选中蓝色清晰可见（解决 v0.6.6 问题14 的最终方案）
        // Wave4 Task 3：改读 FFDesign.operationAreaBackground 统一令牌（日间 #F5F5F5 / 夜间 #2D2D2D）
        // Q00 P0-3：底色由 `applyCardSurfaceBackground()` 统一决定（卡片内透明）。
        applyCardSurfaceBackground()
        collectionView.allowsMultipleSelection = true
        collectionView.allowsEmptySelection = true
        collectionView.isSelectable = true
        collectionView.dataSource = self
        collectionView.delegate = self

        // 注册 item
        collectionView.register(FileGridCollectionViewItem.self, forItemWithIdentifier: NSUserInterfaceItemIdentifier("GridItem"))
        // 任务 F10-8: 注册分组标题补充视图。
        // 使用 NSCollectionView.elementKindSectionHeader（Swift 名称，macOS 11+）。
        collectionView.register(FFGridSectionHeaderView.self,
                                forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                                withIdentifier: NSUserInterfaceItemIdentifier("GridSectionHeader"))

        scrollView.documentView = collectionView

        // Wave 2 · W2-A6：底部 Scroll Edge 渐隐。
        //
        // 挂在 scrollView 之上、底坞之下，`hitTest` 恒 nil 完全穿透，
        // 只在「有底坞避让 + 内容真的溢出」时显形（见 update(dockBarHeight:hasOverflow:)）。
        // **W8-6（P0）**：渐隐层必须挂在 `scrollView` **之上**（z 序）。
        //
        // 旧实现先 `addSubview(scrollEdgeFade)`（第 1194 行）再 `addSubview(scrollView)`
        // （第 1201 行）—— 后加的在更上层，于是渐隐层被滚动视图整个盖住，
        // 用户永远看不到那条柔和过渡带（真机上表现为「底部内容硬切在卡片边沿」）。
        // 现在先加 scrollView、后加 fade，并用 `positioned` 重排一次确保顺序稳定。
        scrollEdgeFade.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollEdgeFade)
        NSLayoutConstraint.activate([
            scrollEdgeFade.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollEdgeFade.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollEdgeFade.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollEdgeFade.heightAnchor.constraint(equalToConstant: FFScrollEdgeFadeView.fadeHeight),
        ])
        addSubview(scrollView)
        // **W8-6**：把渐隐层提到 scrollView 之上（先加 scrollView、再定位 fade）。
        addSubview(scrollEdgeFade, positioned: .above, relativeTo: scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 任务 T12: 状态浮层叠加在 scrollView 之上（独立叠加层，不参与网格布局）
        stateOverlayView.translatesAutoresizingMaskIntoConstraints = false
        stateOverlayView.onCreateFolder = { [weak self] in
            self?.actionsController.createDirectory(nil)
        }
        addSubview(stateOverlayView)
        NSLayoutConstraint.activate([
            stateOverlayView.topAnchor.constraint(equalTo: topAnchor),
            stateOverlayView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stateOverlayView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stateOverlayView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // Wave3 Task 1: 容器 Drop 高亮浮层（最顶层、命中穿透；拖到空白区/文件项
        // = 落入当前目录时绘制整个容器边框）
        dropHighlightOverlay.translatesAutoresizingMaskIntoConstraints = false
        dropHighlightOverlay.isHidden = true
        addSubview(dropHighlightOverlay)
        NSLayoutConstraint.activate([
            dropHighlightOverlay.topAnchor.constraint(equalTo: topAnchor),
            dropHighlightOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            dropHighlightOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            dropHighlightOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 注册为拖拽目标（接收拖入的文件 URL）
        registerForDraggedTypes([.fileURL])

        setupContextMenu()
    }

    // MARK: - Context Menu

    private func setupContextMenu() {
        // 统一由 FFPaneMenuBuilder 构建，target 为 actionsController（操作逻辑由控制器统一处理）
        let menu = FFPaneMenuBuilder.buildMenu(for: actionsController, isLeft: effectiveSide == .left, tagsSubmenu: tagsSubmenu)
        // 启用动态菜单：右键菜单显示前由 actionsController 的 menuNeedsUpdate 更新图标/可见性/标签二级子菜单
        menu.delegate = actionsController
        collectionView.menu = menu
    }

    // MARK: - Context Menu Helpers

    var clickedEntry: FileEntry? {
        // Bug 4 修复：NSEvent.mouseLocation 返回的是屏幕坐标（NSScreen 系），
        // 而 convert(_:from:nil) 期望窗口坐标。坐标系不匹配会导致 indexPath 解析错误。
        // 改用当前事件的 locationInWindow（窗口坐标），再转换到 collectionView 坐标系。
        guard let event = NSApp.currentEvent else { return nil }
        let point = collectionView.convert(event.locationInWindow, from: nil)
        guard let indexPath = collectionView.indexPathForItem(at: point) else { return nil }
        // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
        let flatIdx = flatIndex(for: indexPath)
        guard flatIdx < displayEntries.count else { return nil }
        return displayEntries[flatIdx]
    }

    private func getSide() -> String {
        // 与 FileListView 一致：优先用注入的 panelSide（identifier 在 setup 时尚未设置）
        if let panelSide = panelSide {
            return panelSide == .right ? "right" : "left"
        }
        return identifier?.rawValue ?? "left"
    }

    // MARK: - 拖拽撤销辅助（无限撤销/重做闭环）

    /// 撤销"拖拽移动"：把文件移回源位置，并同步注册 redo（redoDragMove）。
    /// redoDragMove 处理器内又会注册反向 undo（= undoDragMove），从而形成无限撤销/重做闭环：
    /// 撤销→重做→撤销→重做…可无限进行。文件操作经 undoRedoQueue 串行化，排队在上一操作之后，避免竞态。
    func undoDragMove(pairs: [(src: String, dst: String)], counterpart: PaneViewModel?, actionName: String) {
        replayTransfer(FFMoveReplay(pairs), undo: true, counterpart: counterpart, actionName: actionName)
    }

    private func replayTransfer(_ replay: FFFileReplay, undo: Bool, counterpart: PaneViewModel?, actionName: String) {
        // Register synchronously with NSUndoManager; the serial queue owns the surviving pairs.
        undoManager?.registerUndo(withTarget: self) { [weak counterpart] owner in
            owner.replayTransfer(replay, undo: !undo, counterpart: counterpart, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
        MainWindowController.undoRedoQueue.async { [weak self, weak counterpart] in
            let failures = replay.perform(undo: undo)
            DispatchQueue.main.async {
                self?.viewModel?.refresh()
                counterpart?.refresh()
                if !failures.isEmpty {
                    FFGlassDialogHost.presentAlert(title: "部分项目已跳过或操作失败",
                                                   message: failures.prefix(4).joined(separator: "\n"))
                }
            }
        }
    }

    func undoDragCopy(pairs: [(src: String, dst: String)], receipts: FFCopyReceiptBox, counterpart: PaneViewModel?, actionName: String) {
        replayTransfer(FFCopyReplay(pairs, receipts: receipts), undo: true,
                       counterpart: counterpart, actionName: actionName)
    }

    private func showError(error: Error) {
        // Wave 4A · W4A-2.2：列表/网格的错误都是**单次操作失败**，
        // 用户要的是「知道失败了、原因是什么」，而不是被一个模态挡住不能继续选文件。
        FFGlassToast.show(kind: .error,
                                        title: "操作失败",
                                        message: error.localizedDescription,
                                        scope: .window)
    }

    // MARK: - Keyboard（委托给 actionsController）

    /// 重写 keyDown：Enter/Return 触发内联重命名，空格触发 QuickLook 预览，
    /// ⌘O/⌘↓ 打开选中项，⌘↑ 上级目录（macOS Finder 风格）。
    /// 空格/Enter/Del 由 actionsController 统一处理，其他快捷键保留视图内兜底。
    public override func keyDown(with event: NSEvent) {
        // Wave2 P0-3：QuickLook/重命名/删除委托给 actionsController（键位经 ShortcutCenter 读设置）
        if actionsController.handlePaneKey(event) {
            return
        }

        // ⌘O / ⌘↓（shortcut_open_file）打开选中项（Finder 风格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutOpenFile, event: event) {
            actionsController.openSelectedEntry()
            return
        }

        // ⌘↑（shortcut_go_up）上级目录（Finder 风格）
        if ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutGoUp, event: event) {
            viewModel?.goUp()
            return
        }

        // 其他键传给 nextResponder（沿响应链传递到 MainWindowController）
        super.keyDown(with: event)
    }

    /// Wave3 Task 5: 触控板两指轻扫 = 前进/后退（对齐 Finder，与 FileListView 对称实现）。
    /// 方向判定与「自然滚动」设置一致：isDirectionInvertedFromDevice == true 表示事件方向
    /// 已相对物理方向反转，先归一化回物理方向再判定——手指右滑 = 后退，手指左滑 = 前进。
    /// 轻扫事件经 responder chain 从 collectionView 冒泡到本视图（中间视图不实现 swipe 方法）。
    /// 注：新 SDK 中 swipeWithEvent(_:) 的 Swift 名已改为 swipe(with:)，同一 ObjC selector。
    public override func swipe(with event: NSEvent) {
        // 防抖：动画进行中忽略重复轻扫（500ms 节流）
        guard swipeThrottler.shouldAccept() else { return }
        var dx = event.deltaX
        if event.isDirectionInvertedFromDevice { dx = -dx }
        if dx > 0 {
            _ = viewModel?.goBack()
        } else if dx < 0 {
            _ = viewModel?.goForward()
        }
    }

    /// 统一键盘入口（MainWindowController 全局 keyDown monitor 调用）：
    /// 空格 → QuickLook，Enter → 内联重命名，Del → 移到废纸篓。
    /// 委托给 actionsController 统一处理。
    func handlePaneKey(_ event: NSEvent) -> Bool {
        return actionsController.handlePaneKey(event)
    }

    // MARK: - Context Menu Actions（已迁移至 FFPaneActionsController）
    // 所有 @objc 方法（openSelected/copySelected/cutSelected/pasteSelected/renameSelected/
    // deleteSelected/createDirectory/addToFavorites/generateAITags/triggerAITagGeneration/
    // addTagMenu/showInfoMenu/copyToOtherPane/moveToOtherPane/openInOtherPane/duplicateScan）
    // 已迁移至 FFPaneActionsController。菜单 target 设为 actionsController，无需在此重复实现。

    /// AI 自动打标签公共入口（供 MainWindowController 外部调用）。
    /// 委托给 actionsController 统一处理。
    public func triggerAITagGeneration() {
        actionsController.triggerAITagGeneration()
    }

    // MARK: - Layout

    // 任务 F10-9: 显式同步 appearance，确保选中色解析正确（F7 遗漏修复，v0.6.6）
    // FileGridView 是 NSView（非 NSViewController），无 viewDidLayout；改用 layout()。
    // layout() 在布局变更时被频繁调用，appearance 赋值是轻量指针赋值，开销可忽略。
    // 与 FileListView.layout() 对称实现。
    public override func layout() {
        super.layout()
        updateGridGeometry()
        collectionView.appearance = NSApp.appearance
    }

    /// 任务 F10-9: 供外部（MainWindowController 主题监听）显式刷新 appearance（F7 遗漏修复，v0.6.6）
    /// 任务 F11-1: 同时刷新 collectionView 实体背景色（日间/夜间切换，v0.6.7）
    /// 与 FileListView.refreshAppearance() 对称实现。
    public func refreshAppearance() {
        collectionView.appearance = NSApp.appearance
        // 任务 F11-1: 主题切换时同步刷新 collectionView 实体背景色
        // T01（2026-11-26）：令牌已改为动态 NSColor provider，按当前外观解析。
        applyCardSurfaceBackground()
    }

    /// Q00 P0-3：与 FileListView 同范式 —— 在卡片纸面里就透明，否则铺操作区令牌色。
    private func applyCardSurfaceBackground() {
        collectionView.backgroundColors = FFCardSurfaceContext.isInsideCard(self)
            ? [.clear]
            : [FFDesign.operationAreaBackground]
    }

    /// 搬进/搬出卡片时立刻重算底色（换绑不触发外观回调）。
    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        applyCardSurfaceBackground()
    }

    /// T01（2026-11-26）：外观变化时重刷实体底色。
    /// 与 FileListView 对称——此前缺这条覆写，冷启动浅色后切深色时网格正文停在旧像素。
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    /// P9：标签缓存预热完成 → 重绘可见格子（渲染路径只读缓存，见 configureTagPills）。
    @objc private func tagCacheWarmed(_ note: Notification) {
        // 只需要让 NSTableView 类似的容器重新问一次数据；collectionView 全量 reload 代价高，
        // 这里用 reloadData 是因为 item 的 configureTagPills 在 entry setter 里跑，没有增量入口。
        collectionView?.reloadData()
    }

    public func reloadData() {
        // Wave3 Task 1: reload 后 item 全部重建，Drop 高亮状态失效，直接复位
        clearDropFeedback()
        // 任务 F10-8: 重建分组缓存后 reload，并恢复选中
        rebuildDisplayEntries()
        updateGridGeometry()
        isReloading = true
        collectionView?.reloadData()
        // 任务 F10-8: 分组渲染后恢复选中（基于 viewModel.state.selectedFiles 的路径）
        restoreSelectionFromViewModel()
        DispatchQueue.main.async { [weak self] in
            self?.isReloading = false
            // T00b（Plan 07）：与 FileListView.reloadData 同理 —— 网格 reload 后滚动空间可能归零，
            // 再下一 runloop 补报一次度量，让卡头在无滚动条时立刻展开。
            // 刻意不调 layoutSubtreeIfNeeded：无 window 的测试环境里它会强制一次同步布局，
            // 打乱 reload 相关的既有单测时序（实测会让 "初始 3 项应显示 3 行" 变红）。
            DispatchQueue.main.async { [weak self] in
                self?.reportVerticalScrollOffset()
            }
        }
    }

    /// 任务 F10-8: 根据 viewModel.state.selectedFiles 恢复 collectionView 选中。
    /// 分组后 indexPath.item 不再等于 viewModel.files 下标，需通过 displayEntries 路径匹配。
    private var anchorPath: String?
    func selectDisplayedFiles() {
        applySelection(Set(displayEntries.indices.map { indexPath(forFlatIndex: $0) }))
    }
    func extendSelection(at index: IndexPath, flags: NSEvent.ModifierFlags) -> Bool {
        let end = flatIndex(for: index)
        guard displayEntries.indices.contains(end) else { return false }
        guard flags.contains(.shift) else { anchorPath = displayEntries[end].path; return false }
        let start = displayEntries.firstIndex { $0.path == anchorPath }
            ?? collectionView.selectionIndexPaths.map { flatIndex(for: $0) }.min() ?? end
        guard displayEntries.indices.contains(start) else { return false }
        anchorPath = displayEntries[start].path
        var set = Set((min(start,end)...max(start,end)).map { indexPath(forFlatIndex: $0) })
        if flags.contains(.command) { set.formUnion(collectionView.selectionIndexPaths) }
        applySelection(set)
        return true
    }
    private func applySelection(_ paths: Set<IndexPath>) {
        let previous = isReloading
        isReloading = true
        collectionView.selectionIndexPaths = paths
        isReloading = previous
        let files = paths.sorted().map { displayEntries[flatIndex(for: $0)] }
        viewModel?.state.selectedFiles = files
        onSelectionChanged?(files)
    }

    private func restoreSelectionFromViewModel() {
        guard let viewModel = viewModel, !viewModel.state.selectedFiles.isEmpty else { return }
        let selectedPaths = Set(viewModel.state.selectedFiles.map { $0.path })
        var indexPaths: Set<IndexPath> = []
        for (flatIdx, entry) in displayEntries.enumerated() where selectedPaths.contains(entry.path) {
            indexPaths.insert(indexPath(forFlatIndex: flatIdx))
        }
        if !indexPaths.isEmpty {
            collectionView?.selectItems(at: indexPaths, scrollPosition: [])
        }
    }

    deinit {
        // G3: 移除 selector 版通知观察者（selector 观察者不会随 dealloc 自动移除）
        // Wave4 Task 4: 移除图标大小变更观察者
        if let titleScrollObserver {
            NotificationCenter.default.removeObserver(titleScrollObserver)
        }
    }

    // MARK: - Wave4 Task 4: 网格图标大小缩放

    /// 应用新的图标大小：夹紧范围 → 记忆（UserDefaults）→ 更新 itemSize + invalidateLayout
    /// → 可见 item 即时重建缩略图约束（不经 reloadData，避免手势中全表重建打断复用取消逻辑）
    private func applyGridIconSize(_ newSize: CGFloat, persist: Bool = true) {
        let clamped = FileGridView.clampIconSize(newSize)
        guard abs(clamped - gridIconSize) >= 0.5 else { return }
        gridIconSize = clamped
        if persist {
            // 跨会话记忆
            if let vm = viewModel { vm.changeDirectory(.init(iconSize: currentThumbnailMaxEdge)) }
            else { Defaults[.gridIconSize] = Double(clamped) }
        }
        if let layout = collectionView?.collectionViewLayout as? NSCollectionViewFlowLayout {
            // W4C-9 #8：与上面 `layout.itemSize` 同一口径（+30），否则调完图标大小后
            // 行高又回到「切掉 p/g 下伸」的旧值 —— 两处必须同源。
            layout.itemSize = NSSize(width: clamped, height: clamped + 30)
            layout.invalidateLayout()
        }
        // 可见 item 按新最长边重建缩略图约束（prepareForReuse 取消逻辑不受影响）
        for case let item as FileGridCollectionViewItem in collectionView?.visibleItems() ?? [] {
            item.applyThumbnailMaxEdge(currentThumbnailMaxEdge)
        }
    }

    /// 设置页滑杆改图标大小后：重读 UserDefaults 并同步本面板（不写回）
    @objc private func gridIconSizeDidChange() {
        applyGridIconSize(FileGridView.currentGridIconSize(), persist: false)
    }
}

// MARK: - NSCollectionViewDataSource

extension FileGridView: NSCollectionViewDataSource {
    // 任务 F10-8: 分组渲染 - 多 section
    public func numberOfSections(in collectionView: NSCollectionView) -> Int {
        return sectionKeys.count
    }

    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        guard section < sectionStarts.count else { return 0 }
        // 本 section item 数 = 下一个 section 起始 - 本 section 起始（最后一个 section 用 displayEntries.count）
        let start = sectionStarts[section]
        let end = section + 1 < sectionStarts.count ? sectionStarts[section + 1] : displayEntries.count
        return end - start
    }

    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard let item = collectionView.makeItem(withIdentifier: NSUserInterfaceItemIdentifier("GridItem"), for: indexPath) as? FileGridCollectionViewItem else {
            // 安全回退：类型转换失败时返回空 item，避免崩溃
            return NSCollectionViewItem()
        }
        // 设置标签移除回调（在 entry 设置前设置，确保菜单可用时回调已就绪）
        item.onRemoveTag = { [weak self] tagName, path in
            _ = TagBridge.shared.removeTagByName(tagName, path: path)
            self?.reloadData()
            let updatedTags = TagBridge.shared.getTags(path: path)
            NotificationCenter.default.post(name: NSNotification.Name("FileTagsDidChange"), object: nil, userInfo: ["tags": updatedTags])
        }
        // Wave4 Task 4: 缩略图最长边随网格图标大小联动（复用与手势缩放共用同一取值）
        item.setLabelOnRight(rightLabel)
        item.showsExtension = viewModel?.state.directory.showExtensions ?? true
        item.thumbnailMaxEdge = currentThumbnailMaxEdge
        // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
        let flatIdx = flatIndex(for: indexPath)
        if flatIdx < displayEntries.count {
            item.entry = displayEntries[flatIdx]
        }
        return item
    }

    // 任务 F10-8: 分组标题补充视图
    public func collectionView(_ collectionView: NSCollectionView,
                               viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                               at indexPath: IndexPath) -> NSView {
        // 使用 NSCollectionView.elementKindSectionHeader（Swift 名称）
        guard kind == NSCollectionView.elementKindSectionHeader,
              let header = collectionView.makeSupplementaryView(ofKind: kind,
                                                                withIdentifier: NSUserInterfaceItemIdentifier("GridSectionHeader"),
                                                                for: indexPath) as? FFGridSectionHeaderView else {
            return NSView()
        }
        let section = indexPath.section
        let title = section < sectionKeys.count ? sectionKeys[section] : ""
        let count = self.collectionView(collectionView, numberOfItemsInSection: section)
        // groupBy == "none" 时隐藏标题（返回空内容，但视图仍存在以满足 FlowLayout）
        if viewModel?.state.groupBy == "none" {
            header.configure(title: "", count: 0)
        } else {
            let collapsed = gridCollapsed.contains(title)
            let total = viewModel?.groupedFiles.first { $0.key == title }?.entries.count ?? count
            header.configure(title: (collapsed ? "▸  " : "▾  ") + title, count: total)
            if let vm = viewModel {
                FFGroupHitView.attach(to: header, model: vm, key: title, toggle: { [weak self] in
                    guard let self, let vm = self.viewModel else { return }
                    if collapsed { self.gridCollapsed.remove(title) } else { self.gridCollapsed.insert(title) }
                    vm.directoryPreferenceStore?.setGroupCollapsed(!collapsed, groupID: title, for: vm.currentPath, groupBy: vm.state.groupBy)
                    self.reloadData()
                }, select: { [weak self] entries in
                    self?.viewModel?.state.selectedFiles = entries
                    self?.restoreSelectionFromViewModel()
                    self?.onSelectionChanged?(entries)
                })
            }
        }
        return header
    }
}

// MARK: - NSCollectionViewDelegate

extension FileGridView: NSCollectionViewDelegate {
    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let viewModel = viewModel else { return }
        // 任务 F10-8: reload 期间触发的选择回调应忽略（避免与 restoreSelection 形成循环）
        if isReloading { return }
        // 点击 item 时激活当前面板（与 FileListView 一致）
        onActivatePane?()
        // Bug 1 修复：使用 collectionView.selectionIndexPaths 获取所有当前选中项
        // （indexPaths 参数仅包含本次新选中的项，不能代表完整选择状态）
        // 同时同步更新 viewModel.state.selectedFiles，否则选中状态不生效
        // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
        let selectedIndexPaths = collectionView.selectionIndexPaths
        var selected: [FileEntry] = []
        for indexPath in selectedIndexPaths {
            let flatIdx = flatIndex(for: indexPath)
            if flatIdx < displayEntries.count {
                selected.append(displayEntries[flatIdx])
            }
        }
        viewModel.state.selectedFiles = selected
        onSelectionChanged?(selected)
    }

    public func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        // 任务 F10-8: reload 期间触发的选择回调应忽略
        if isReloading { return }
        // 更新选择状态
        guard let viewModel = viewModel else { return }
        let selectedIndexPaths = collectionView.selectionIndexPaths
        var selected: [FileEntry] = []
        for indexPath in selectedIndexPaths {
            // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
            let flatIdx = flatIndex(for: indexPath)
            if flatIdx < displayEntries.count {
                selected.append(displayEntries[flatIdx])
            }
        }
        // Bug 1 修复：同步更新 viewModel.state.selectedFiles
        viewModel.state.selectedFiles = selected
        onSelectionChanged?(selected)
    }

    public func collectionView(_ collectionView: NSCollectionView, doubleClickItemAt indexPath: IndexPath) {
        // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
        let flatIdx = flatIndex(for: indexPath)
        guard flatIdx < displayEntries.count else { return }
        onDoubleClick?(displayEntries[flatIdx])
    }

    // MARK: - Drag Source（拖出文件）

    public func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        return true
    }

    /// 为每个被拖拽的 item 提供 pasteboard writer（文件 URL）
    /// NSCollectionView 会对所有选中项调用此方法，从而发送选中文件的完整路径数组
    public func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        // 任务 F10-8: 通过 flatIndex 映射到 displayEntries
        let flatIdx = flatIndex(for: indexPath)
        guard flatIdx < displayEntries.count else { return nil }
        let entry = displayEntries[flatIdx]
        return NSURL(fileURLWithPath: entry.path)
    }

    public func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        FFDirectoryDrag.style(session, source: collectionView, entries: indexPaths.sorted().compactMap {
            let index = flatIndex(for: $0)
            return displayEntries.indices.contains(index) ? displayEntries[index] : nil
        })
        FFWorkspaceCardView.fileDrag(in: window, active: true)
    }

    public func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation: NSDragOperation) {
        FFWorkspaceCardView.fileDrag(in: window, active: false)
        if dragOperation == .move || dragOperation == .delete {
            viewModel?.refresh()
        }
    }
}

// MARK: - NSTextFieldDelegate / NSMenuDelegate（已迁移至 FFPaneActionsController）
// 内联重命名编辑事件和右键菜单动态更新逻辑已由 actionsController 统一实现。

// MARK: - FFPaneViewHost 协议实现

extension FileGridView: FFPaneViewHost {
    var hostWindow: NSWindow? { window }
    var doubleClickHandler: ((FileEntry) -> Void)? { onDoubleClick }
    var selectedEntries: [FileEntry] { viewModel?.selectedFiles ?? [] }

    func renameTextFieldForSelection() -> NSTextField? {
        let selectedIndexPaths = collectionView.selectionIndexPaths
        guard selectedIndexPaths.count == 1, let indexPath = selectedIndexPaths.first else { return nil }
        guard let gridItem = collectionView.item(at: indexPath) as? FileGridCollectionViewItem else { return nil }
        return gridItem.nameLabel
    }

    /// 选中项滚入可视区（R4-18：新建文件夹后要立刻内联重命名，格子弹幕外拿不到 item）
    func revealSelection() {
        let paths = collectionView.selectionIndexPaths
        guard !paths.isEmpty else { return }
        collectionView.scrollToItems(at: paths, scrollPosition: [])
        collectionView.layoutSubtreeIfNeeded()
    }

    func selectClickedItemForRename() {
        guard let event = NSApp.currentEvent else { return }
        let point = collectionView.convert(event.locationInWindow, from: nil)
        if let indexPath = collectionView.indexPathForItem(at: point) {
            collectionView.deselectAll(nil)
            collectionView.selectItems(at: [indexPath], scrollPosition: [])
        }
    }

    var focusRestoreTarget: NSResponder? { collectionView }
    func reloadPaneData() { reloadData() }
}

// MARK: - Drag and Drop（拖入目标）

extension FileGridView {
    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return handleGridDragging(sender)
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return handleGridDragging(sender)
    }

    /// Wave3 Task 1: 拖拽离开本视图——清除全部 Drop 高亮状态
    public override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        clearDropFeedback()
    }

    /// Wave3 Task 1: 拖拽会话结束（无论是否落包）——清除全部 Drop 高亮状态
    ///
    /// P0-1（Plan 09 · M1）真机闪退根治：**绝对不能调 `super.draggingEnded(sender)`**。
    /// `draggingEnded:` 属于 `NSDraggingDestination` 的 `@optional` 方法，AppKit 只在
    /// `NSTableView` / `NSCollectionView` 等具体类上实现；这里继承的是 `NSView`，它没有该
    /// 实现，于是 `super` 转发落到 `doesNotRecognizeSelector:` → `NSInvalidArgumentException`
    /// → `std::terminate` → SIGABRT。崩溃报告 `FlowFinder-2026-12-06-173445.ips` 的
    /// 主线程栈逐帧吻合：`FileGridView.draggingEnded(_:)` → `_CF_forwarding_prep_0` →
    /// `doesNotRecognizeSelector:` → `abort`。任何一次把文件拖进网格（拖动结束必然回调）
    /// 都会 100% 崩，与「切到网格就闪退」的观感一致（切换后第一下拖放即触发）。
    /// `FileListView.swift` 早在 2026-10-20 就踩过同一个坑并留了注释，网格漏了。
    public override func draggingEnded(_ sender: NSDraggingInfo) {
        lastDragModifierFlags = []
        clearDropFeedback()
        // Wave3 Task 2: 会话结束额外清防重入集合，允许下次拖拽重新驻留展开
        springFiredPaths.removeAll()
        restoreBranch()
    }

    /// Wave3 Task 1: 落包视觉收尾——清除全部 Drop 高亮状态
    public override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        super.concludeDragOperation(sender)
        clearDropFeedback()
        // Wave3 Task 2: 会话结束额外清防重入集合
        springFiredPaths.removeAll()
        restoreBranch()
    }

    /// Wave3 Task 1/2/4: 共享拖拽悬停处理（draggingEntered/draggingUpdated 复用）：
    /// 捕获修饰键 + 更新 Drop 高亮 + Spring Loading 计时，返回操作掩码。
    /// 命中文件夹 item → 高亮该 item；空白区/文件项 → 高亮容器（表示落入当前目录）。
    private func handleGridDragging(_ sender: NSDraggingInfo) -> NSDragOperation {
        // B3 SF-4：智能文件夹是只读虚拟目录，没有可拖入的真实目标目录。
        if !SmartFolderActionPolicy.isAllowed(.dropIn, isSmartFolder: viewModel?.isSmartFolder == true) {
            clearDropFeedback()
            return []
        }
        // 持续捕获修饰键，支持拖拽过程中实时切换 ⌘（问题 7 根因修复：回调中
        // 直接读 NSApp.currentEvent 判定不可靠，先存后用）
        if let event = NSApp.currentEvent {
            lastDragModifierFlags = event.modifierFlags
        }
        let target = dropTargetEntry(at: sender.draggingLocation)
        // 仅文件夹 item 作为 ".on" 语义目标（高亮/驻留展开/落包移入）
        let folderPath = target?.isDirectory == true ? target?.path : nil

        // 同目录 / 文件夹拖进自身或子目录 → 整次拖放无操作。
        let destPath = folderPath ?? temporaryPath ?? viewModel?.currentPath ?? ""
        let draggedURLs = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
        if target == nil, arrange(draggedURLs, point: .zero, commit: false) { return .move }
        if !draggedURLs.isEmpty,
           FFFileDropPolicy.validSources(draggedURLs.map { $0.path }, destination: destPath).isEmpty {
            clearDropFeedback()
            return []
        }

        updateDropHighlight(folderPath: folderPath)
        updateSpringLoading(folderPath: folderPath)
        edgeScroll.update(scrollView, location: sender.draggingLocation, paused: springLoadingWorkItem != nil)
        // Wave3 Task 4: 悬停文件夹 item 时按该文件夹逐项判定同卷/跨卷与 ⌘ 反转
        // （与列表 validateDrop 的 .on 语义一致）；空白区/文件项按当前目录判定
        return dragOperationPlan(sender, destPath: destPath).dragOperation
    }

    /// Wave3 Task 1/4: 拖拽位置命中的条目（nil = 空白区/分组标题）。
    /// draggingLocation 为窗口坐标，转换到 collectionView 坐标系后查 item。
    private func dropTargetEntry(at draggingLocation: NSPoint) -> FileEntry? {
        let point = collectionView.convert(draggingLocation, from: nil)
        guard let indexPath = collectionView.indexPathForItem(at: point) else { return nil }
        let flatIdx = flatIndex(for: indexPath)
        guard flatIdx >= 0, flatIdx < displayEntries.count else { return nil }
        return displayEntries[flatIdx]
    }

    /// Wave3 Task 1: 更新 Drop 高亮——命中文件夹 item 高亮该 item，否则高亮容器。
    /// 单一目标原则：换目标先清旧再设新；仅在目标变化时触碰视图（draggingUpdated 高频触发）。
    private func updateDropHighlight(folderPath: String?) {
        if highlightedItemPath != folderPath {
            if let oldPath = highlightedItemPath {
                gridItem(atPath: oldPath)?.isDropTarget = false
            }
            highlightedItemPath = folderPath
            if let newPath = folderPath {
                gridItem(atPath: newPath)?.isDropTarget = true
            }
        }
        // 容器高亮：无文件夹目标即高亮（拖到空白区/文件项 = 落入当前目录）
        let containerActive = (folderPath == nil)
        if dropHighlightOverlay.isHighlighted != containerActive {
            dropHighlightOverlay.isHighlighted = containerActive
        }
    }

    /// Wave3 Task 2: 更新 Spring Loading 驻留计时。
    /// 目标文件夹变化时重启 1.0s 计时（DispatchWorkItem 可取消）；目标变化/退出立即取消；
    /// 同一文件夹在一次拖拽会话内只触发一次（防重入）。
    private func updateSpringLoading(folderPath: String?) {
        guard let folderPath = folderPath, !springFiredPaths.contains(folderPath) else {
            cancelSpringLoading()
            return
        }
        // 同一文件夹已在计时中：不重复启动
        if springTargetPath == folderPath, springLoadingWorkItem != nil { return }
        cancelSpringLoading()
        springTargetPath = folderPath
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            // 到期校验：悬停目标仍是该文件夹（中途换 item/退出会清掉对应状态）才展开
            guard self.springTargetPath == folderPath,
                  self.springTargetPath == self.highlightedItemPath else { return }
            self.springFiredPaths.insert(folderPath)
            // 清除拖拽会话视觉状态后驻留展开；拖拽继续，后续落包落新目录（与 Finder 一致）
            self.clearDropFeedback()
            self.previewBranch(folderPath)
        }
        springLoadingWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + FFDragBehaviorPolicy.springLoadDelay, execute: item)
    }

    /// Wave3 Task 2: 取消 Spring Loading 驻留计时
    private func cancelSpringLoading() {
        springLoadingWorkItem?.cancel()
        springLoadingWorkItem = nil
        springTargetPath = nil
    }

    /// Wave3 Task 1: 按路径在可见 item 中定位网格 item（不可见 item 无需高亮）
    private func gridItem(atPath path: String) -> FileGridCollectionViewItem? {
        for case let item as FileGridCollectionViewItem in collectionView.visibleItems() where item.entry?.path == path {
            return item
        }
        return nil
    }

    /// Wave3 Task 1: 清除全部 Drop 高亮（换目标/退出/落包/会话结束四路复位共用）。
    /// Wave3 Task 2: 同时取消驻留展开计时。
    private func clearDropFeedback() {
        edgeScroll.stop()
        if let oldPath = highlightedItemPath {
            gridItem(atPath: oldPath)?.isDropTarget = false
        }
        highlightedItemPath = nil
        dropHighlightOverlay.isHighlighted = false
        cancelSpringLoading()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // 双保险：落下前再捕获一次最新修饰键
        if let event = NSApp.currentEvent {
            lastDragModifierFlags = event.modifierFlags
        }
        // Wave3 Task 1: 落包即清除 Drop 高亮（松手后无残留）
        clearDropFeedback()
        // B3 SF-4：只读虚拟目录拒绝落包（防御式：validate 已返回 []）。
        guard SmartFolderActionPolicy.isAllowed(.dropIn, isSmartFolder: viewModel?.isSmartFolder == true) else {
            return false
        }
        let pasteboard = sender.draggingPasteboard

        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else {
            return false
        }

        // Wave3 Task 4: 命中文件夹 item 时以该文件夹为目标目录（对齐列表 ".on" 语义：
        // 拖到文件夹上松手 = 移入该文件夹）；空白区/文件项仍落当前目录。
        // 落包时刻按 draggingLocation 重新解析目标，避免使用陈旧的悬停状态。
        let dropTarget = dropTargetEntry(at: sender.draggingLocation)
        if dropTarget == nil, arrange(urls, point: collectionView.convert(sender.draggingLocation, from: nil), commit: true) { return true }
        let destPath: String
        if let folderPath = dropTarget?.path, dropTarget?.isDirectory == true {
            destPath = folderPath
        } else {
            destPath = temporaryPath ?? viewModel?.currentPath ?? ""
        }
        guard !destPath.isEmpty else { return false }

        let validURLs = urls.filter {
            !FFFileDropPolicy.isNoOp(source: $0.path, destination: destPath)
        }
        guard !validURLs.isEmpty else { return false }

        let validPaths = validURLs.map { $0.path }
        let plan = FFDragBehaviorPolicy.plan(
            paths: validPaths,
            destPath: destPath,
            behavior: FFAppSettings.dragBehavior(),
            commandPressed: lastDragModifierFlags.contains(.command)
        )
        guard !plan.isEmpty else { return false }

        // 任务 10：冲突预检与解决（替换/保留两者/跳过）
        let conflictPlan = ConflictResolver.resolveConflicts(
            srcPaths: validPaths,
            destDir: destPath,
            window: window
        )
        guard !conflictPlan.isEmpty else { return true }

        // 06-T01：冲突处理后按实际存活路径重算有效计划，确保确认框、进度、文案与实际执行严格一致。
        let survivingPaths = Set(conflictPlan.normalSrcs + conflictPlan.keepBoth.map { $0.src })
        let effectivePlan = plan.filtered(to: survivingPaths)
        guard !effectivePlan.isEmpty else { return true }

        // 06-T01：与列表对齐——仅对冲突后实际移动项询问移动前确认（默认关闭）
        if MoveConfirmation.shouldAsk(enabled: FFAppSettings.confirmMove(), isMove: effectivePlan.hasMove),
           !MoveConfirmation.confirmSynchronously(count: effectivePlan.movePaths.count,
                                                  destination: destPath,
                                                  window: window) {
            return true
        }

        let movePathSet = Set(effectivePlan.movePaths)
        let operationName = effectivePlan.operationLabel
        let progressBar = viewModel?.taskProgressBar
        let collapsed = viewModel?.progressBarsCollapsed
        progressBar?.startDirectProgress(operation: operationName,
                                         totalCount: conflictPlan.count,
                                         destinationPath: destPath)
        viewModel?.progressBarsExpanded?()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let moveNormalSrcs = conflictPlan.normalSrcs.filter { movePathSet.contains($0) }
            let copyNormalSrcs = conflictPlan.normalSrcs.filter { !movePathSet.contains($0) }
            let allSrcs = conflictPlan.normalSrcs + conflictPlan.keepBoth.map { $0.src }
            let totalCountForProgress = allSrcs.count

            let moveReport = FFTransferReport()
            let copyReport = FFTransferReport()
            let execResult = FFDragTransferExecutor.execute(
                moveNormalSrcs: moveNormalSrcs,
                copyNormalSrcs: copyNormalSrcs,
                keepBoth: conflictPlan.keepBoth,
                movePathSet: movePathSet,
                destPath: destPath,
                moveBatch: { srcs, dst in
                    _ = try CoreBridge.shared.parallelMove(srcs: srcs, dstDir: dst, report: moveReport) { completed, _ in
                        DispatchQueue.main.async {
                            progressBar?.updateDirectProgress(
                                operation: operationName,
                                currentFileName: nil,
                                completed: completed,
                                total: totalCountForProgress
                            )
                        }
                    }
                    return moveReport.completed
                },
                copyBatch: { srcs, dst in
                    let base = moveReport.completed.count
                    _ = try CoreBridge.shared.parallelCopy(srcs: srcs, dstDir: dst, report: copyReport) { completed, _ in
                        DispatchQueue.main.async {
                            progressBar?.updateDirectProgress(
                                operation: operationName,
                                currentFileName: nil,
                                completed: base + completed,
                                total: totalCountForProgress
                            )
                        }
                    }
                    return copyReport.completed
                },
                moveSingle: { src, dst in
                    try CoreBridge.shared.moveFile(src: src, dst: dst)
                },
                copySingle: { src, dst in
                    try CoreBridge.shared.copyFile(src: src, dst: dst)
                },
                batchFailureDetail: {
                    [moveReport.failure, copyReport.failure].filter { !$0.isEmpty }.joined(separator: "；")
                }
            )

            let movedUndoPairs = execResult.movedUndoPairs
            let copiedUndoPairs = execResult.copiedUndoPairs
            let success = execResult.successCount
            let total = execResult.totalCount
            let partialDetail = execResult.failureMessages.isEmpty
                ? (success < total ? "部分项目未能移动或复制" : "")
                : execResult.failureMessages.joined(separator: "；")

            if success > 0 {
                try? CoreBridge.shared.invalidateCache(path: destPath)
                let movedSourceDirs = Set(movedUndoPairs.map { ($0.src as NSString).deletingLastPathComponent })
                for dir in movedSourceDirs where !dir.isEmpty {
                    try? CoreBridge.shared.invalidateCache(path: dir)
                }
            }

            let copyReceipts: FFCopyReceiptBox? = !copiedUndoPairs.isEmpty
                && FFCopyCaptureGate.shouldCapture(success: copiedUndoPairs.count, total: copiedUndoPairs.count)
                ? FFCopyReceiptBox(FFCopyReceipt.readAll(paths: copiedUndoPairs.map { $0.dst }))
                : nil

            DispatchQueue.main.async {
                self?.viewModel?.refresh()

                if success > 0 {
                    progressBar?.completeDirectProgress(operation: operationName, count: success)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                        progressBar?.hide()
                        collapsed?()
                    }
                } else {
                    progressBar?.hide()
                    collapsed?()
                }

                if let counterpartPath = self?.counterpartViewModel?.currentPath,
                   !counterpartPath.isEmpty,
                   allSrcs.contains(where: { ($0 as NSString).deletingLastPathComponent == counterpartPath }) {
                    self?.counterpartViewModel?.refresh()
                }

                if success > 0, let view = self, let vm = view.viewModel, let undoManager = vm.undoManager {
                    let counterpart = view.counterpartViewModel
                    let actionName = FFDragOperationPlan.undoActionName(
                        movedCount: movedUndoPairs.count,
                        copiedCount: copiedUndoPairs.count
                    )
                    if !movedUndoPairs.isEmpty && !copiedUndoPairs.isEmpty {
                        let mPairs = movedUndoPairs
                        let cPairs = copiedUndoPairs
                        let receipts = copyReceipts ?? FFCopyReceiptBox()
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragMove(pairs: mPairs, counterpart: counterpart, actionName: actionName)
                            targetView.undoDragCopy(pairs: cPairs, receipts: receipts, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    } else if !movedUndoPairs.isEmpty {
                        let pairs = movedUndoPairs
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragMove(pairs: pairs, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    } else if !copiedUndoPairs.isEmpty {
                        let pairs = copiedUndoPairs
                        let receipts = copyReceipts ?? FFCopyReceiptBox()
                        undoManager.registerUndo(withTarget: view) { [weak counterpart] targetView in
                            targetView.undoDragCopy(pairs: pairs, receipts: receipts, counterpart: counterpart, actionName: actionName)
                        }
                        undoManager.setActionName(actionName)
                    }
                }

                if success < total || !execResult.failureMessages.isEmpty {
                    self?.showError(error: NSError(
                        domain: "FlowFinder", code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "\(total - success) 个项目操作失败：\(partialDetail)"])
                    )
                }
            }
        }

        return true
    }

    /// 06-T01：逐项按源卷与目标卷判定移动/复制（与列表视图同源，尊重用户偏好与 ⌘ 反转）。
    private func dragOperationPlan(_ sender: NSDraggingInfo, destPath: String? = nil) -> FFDragOperationPlan {
        let commandPressed = lastDragModifierFlags.contains(.command)
        guard let dest = destPath ?? viewModel?.currentPath, !dest.isEmpty else {
            return FFDragOperationPlan(movePaths: [], copyPaths: [])
        }
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else {
            return FFDragOperationPlan(movePaths: [], copyPaths: [])
        }
        let validPaths = FFFileDropPolicy.validSources(urls.map { $0.path }, destination: dest)
        return FFDragBehaviorPolicy.plan(
            paths: validPaths,
            destPath: dest,
            behavior: FFAppSettings.dragBehavior(),
            commandPressed: commandPressed
        )
    }

    /// 检查两个路径是否在同一卷。
    /// K02②：与列表视图共用 `FFVolumeIdentity`（volumeIdentifier + 缓存），去掉主线程 statfs。
    private func isSameVolume(srcPath: String, destPath: String) -> Bool {
        FFVolumeIdentity.isSameVolume(srcPath, destPath)
    }
}
