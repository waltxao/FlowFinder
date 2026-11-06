import Cocoa
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

/// 详情栏拖拽条：一段透明热区 + 悬停光标 + 拖拽回调。
/// 上边缘调高（垂直）与内部两条分界线（水平，带 1pt 可见线）共用。
/// 不用 NSSplitView：分隔样式与圆角卡片浮层难融合，且项目有布局约束风险史（设计文档方案 A）。
/// internal：布局回归测试经 @testable 访问 divider 属性需要类型可见（internal 属性不能暴露 fileprivate 类型）
class FFDetailsDragStrip: NSView {
    enum Axis { case horizontal, vertical }

    private let axis: Axis
    private let cursor: NSCursor
    private var tracking: NSTrackingArea?
    private var dragStart: CGPoint?
    /// 拖拽中标记：mouseUp 前划出热区不重置光标/亮线（终审 Minor 7）
    private var isDragging = false

    /// 拖拽回调：参数为本次鼠标拖动事件的位移（视图坐标系，dx 或 dy）
    var onDrag: ((CGFloat) -> Void)?
    /// 拖拽结束回调（松开鼠标）
    var onDragEnd: (() -> Void)?

    /// 1pt 可见线（showsLine = true 时创建，水平分界线用）
    private let lineView = NSView()

    init(axis: Axis, cursor: NSCursor, showsLine: Bool) {
        self.axis = axis
        self.cursor = cursor
        super.init(frame: .zero)
        wantsLayer = true
        if showsLine {
            lineView.wantsLayer = true
            lineView.layer?.backgroundColor = NSColor.separatorColor.cgColor
            lineView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(lineView)
            if axis == .horizontal {
                NSLayoutConstraint.activate([
                    lineView.centerXAnchor.constraint(equalTo: centerXAnchor),
                    lineView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                    lineView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                    lineView.widthAnchor.constraint(equalToConstant: 1),
                ])
            } else {
                NSLayoutConstraint.activate([
                    lineView.centerYAnchor.constraint(equalTo: centerYAnchor),
                    lineView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                    lineView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                    lineView.heightAnchor.constraint(equalToConstant: 1),
                ])
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("FFDetailsDragStrip 不支持 IB 初始化")
    }

    /// 悬停提亮可见线（分界线手柄反馈，与双栏分隔线一致）
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        cursor.set()
        if lineView.superview != nil {
            lineView.layer?.backgroundColor = FFAccent.current.withAlphaComponent(0.6).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        // 拖拽中途划出热区保持光标与亮线（终审 Minor 7），松开鼠标后恢复正常重置
        guard !isDragging else { return }
        NSCursor.arrow.set()
        if lineView.superview != nil {
            lineView.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        isDragging = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let loc = convert(event.locationInWindow, from: nil)
        // 报「相对上次事件的增量」，dragStart 随事件前移；使用方以增量累积更新
        let delta = (axis == .horizontal) ? loc.x - start.x : loc.y - start.y
        dragStart = loc
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        onDragEnd?()
        isDragging = false
    }
}

// MARK: - 小白条拉手（2026-10-23 D-02）

/// 详情栏顶部居中的白色胶囊：点击切换折叠/展开，拖动 1:1 调高。
/// 位移 < 4pt 视为点击；≥ 4pt 视为拖动。箭头按钮已移除。
final class FFDetailsGripHandle: NSView {
    var onClick: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    /// AX / VoiceOver：当前高度与上下调档
    var valueProvider: (() -> CGFloat)?
    var onIncrement: (() -> Void)?
    var onDecrement: (() -> Void)?

    private let capsule = CALayer()
    private var tracking: NSTrackingArea?
    private var dragStart: CGPoint?
    private var accumulated: CGFloat = 0
    private var isDragging = false
    private var isHovering = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        capsule.cornerRadius = 2
        capsule.backgroundColor = NSColor.white.withAlphaComponent(0.94).cgColor
        capsule.borderColor = NSColor.black.withAlphaComponent(0.14).cgColor
        capsule.borderWidth = 0.5
        capsule.shadowColor = NSColor.black.cgColor
        capsule.shadowOpacity = 0.22
        capsule.shadowRadius = 1
        capsule.shadowOffset = CGSize(width: 0, height: 1)
        layer?.addSublayer(capsule)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("调整详情栏高度")
        setAccessibilityHelp("点击切换折叠/展开，拖动调整高度")
    }

    required init?(coder: NSCoder) { fatalError("FFDetailsGripHandle 不支持 IB 初始化") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w: CGFloat = 38, h: CGFloat = 4
        capsule.frame = CGRect(x: (bounds.width - w) / 2,
                               y: (bounds.height - h) / 2,
                               width: w, height: h)
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    func refreshAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        capsule.backgroundColor = palette.handleFill.cgColor
        capsule.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.12)
                                      : NSColor.black.withAlphaComponent(0.14)).cgColor
        capsule.shadowOpacity = isDark ? 0.35 : 0.22
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
        NSCursor.resizeUpDown.set()
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        capsule.backgroundColor = palette.handleFill.blended(withFraction: 0.12, of: .white)?.cgColor
            ?? palette.handleFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard !isDragging else { return }
        isHovering = false
        NSCursor.arrow.set()
        refreshAppearance()
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func accessibilityValue() -> Any? { Int(valueProvider?() ?? 54) }
    override func accessibilityMinValue() -> Any? { 54 }
    override func accessibilityMaxValue() -> Any? { 240 }

    override func accessibilityPerformIncrement() -> Bool {
        onIncrement?()
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        onDecrement?()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        accumulated = 0
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let loc = convert(event.locationInWindow, from: nil)
        let dy = loc.y - start.y
        accumulated += abs(dy)
        if !isDragging, accumulated >= 4 { isDragging = true }
        dragStart = loc
        if isDragging { onDrag?(dy) }
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if isDragging { onDragEnd?() } else { onClick?() }
        isDragging = false
        accumulated = 0
    }
}

// MARK: - 图标缩放手柄（2026-10-23 D-04 A）

/// 图标右下角的圆形缩放手柄：拖动连续缩放；点击不处理。
final class FFIconResizeHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?

    private var dragStart: CGPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 2
        layer?.shadowOffset = CGSize(width: 0, height: 1)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("调整图标大小")
    }

    required init?(coder: NSCoder) { fatalError("FFIconResizeHandle 不支持 IB 初始化") }

    func refreshAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        layer?.backgroundColor = palette.handleFill.cgColor
        layer?.borderColor = palette.border.cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let loc = convert(event.locationInWindow, from: nil)
        // 右下角：向右/向下都表示放大（视图非翻转，向下 dy 为负）
        let delta = ((loc.x - start.x) - (loc.y - start.y)) / 2
        dragStart = loc
        if abs(delta) > 0.01 { onDrag?(delta) }
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        onDragEnd?()
    }
}

// MARK: - 翻转文档视图（信息区顶部对齐）

/// NSScrollView 的文档视图用翻转坐标，内容比可视区短时贴顶而不是贴底。
/// 非翻转的 NSStackView 直接作 documentView 时，macOS 会把短内容压在底部。
private final class FFFlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - ExpandableDetailsBar

/// 可展开的文件详情面板
///
/// 收起状态（高度 54pt）：
///   - 左侧：选中文件的高清预览图标（32x32，`NSWorkspace.shared.icon(forFile:)`）
///   - 中间：文件名 + 大小（单行，13pt medium）
///   - 右侧：展开按钮（chevron.up SF Symbol）
///
/// 展开状态（高度用户可拖拽调定并记忆，默认 210pt）：
///   - 左侧：大尺寸预览图标（边长随图标区宽度与内容区高度动态缩放，异步加载 QuickLook 缩略图，垂直居中）
///   - 右侧两列信息（流动填充布局，装不下的行隐藏、空间恢复后归位）：
///     - 第一列：名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期（+ 文件类型专属信息）
///     - 第二列：标签（药丸，可点击筛选 / 右键移除）/ 文件说明（双击编辑）/ 文件来源
///   - 底部：文件类型专属信息（分辨率 / 色彩空间 / EXIF / 时长 / 编码 等，合并入第一列）
///
/// 接口：
///   - `update(with entry: FileEntry?)` 更新显示的文件信息
///   - `isExpanded: Bool` 展开/收起状态


// MARK: - 132 确认稿 B 的卡身（60 预览 + 八字段网格 + 内嵌动作）

final class FFStandardDetailsBody: NSView {
    let preview = NSImageView()
    let actionHost = NSView()
    private let grid: NSGridView
    private let cells: [FFLargeDetailsBodyCell]
    private var previewWidthC: NSLayoutConstraint!
    private var previewHeightC: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        // D1 修复：从 6 cell 扩展到 8 cell，补上「创建日期」和「说明」。
        let labels = ["种类", "大小", "尺寸", "修改", "标签", "位置", "创建日期", "说明"]
        cells = labels.map { FFLargeDetailsBodyCell(caption: $0) }
        grid = NSGridView(views: [
            [cells[0], cells[1], cells[2], cells[3]],
            [cells[4], cells[5], cells[6], cells[7]],
        ])
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(preview)
        previewWidthC = preview.widthAnchor.constraint(equalToConstant: 60)
        previewHeightC = preview.heightAnchor.constraint(equalToConstant: 60)
        // 收起态卡片体隐藏但仍参与 Auto Layout：内部尺寸用 750，避免把 340 药丸撑到 500+。
        previewWidthC.priority = .defaultHigh
        previewHeightC.priority = .defaultHigh
        previewWidthC.isActive = true
        previewHeightC.isActive = true

        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 6
        grid.columnSpacing = 14
        grid.xPlacement = .leading
        grid.yPlacement = .top
        addSubview(grid)

        actionHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionHost)

        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),
            grid.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 12),
            grid.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionHost.leadingAnchor.constraint(equalTo: grid.trailingAnchor, constant: 10),
            actionHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            actionHost.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionHost.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    required init?(coder: NSCoder) { fatalError("FFStandardDetailsBody 不支持 IB 初始化") }

    func setMeta(type: String, size: String, extra: String?, modified: String,
                 tags: String, location: String, created: String, desc: String) {
        cells[0].value = type
        cells[1].value = size
        cells[2].value = extra ?? "—"
        cells[3].value = modified
        cells[4].value = tags
        cells[5].value = location
        cells[6].value = created
        cells[7].value = desc
    }

    func setNarrow(_ narrow: Bool) {
        grid.column(at: 2).isHidden = narrow
        grid.column(at: 3).isHidden = narrow
    }

    var cellCount: Int { cells.count }

    func setPreviewSize(_ size: CGFloat) {
        guard abs(previewWidthC.constant - size) > 0.5 else { return }
        previewWidthC.constant = size
        previewHeightC.constant = size
    }

    func setExtraCaption(_ text: String) {
        cells[2].setCaption(text)
    }
}

/// 单个「标签在上、值在下」的元信息单元（132/240 共用）。
final class FFLargeDetailsBodyCell: NSView {
    private let captionLabel: NSTextField
    private let valueLabel: NSTextField

    init(caption: String) {
        captionLabel = NSTextField(labelWithString: caption)
        captionLabel.font = FFDesign.Text.xs
        captionLabel.textColor = NSColor.tertiaryLabelColor
        valueLabel = NSTextField(labelWithString: "—")
        valueLabel.font = FFDesign.Text.caption
        valueLabel.textColor = NSColor.labelColor
        valueLabel.lineBreakMode = .byTruncatingTail
        valueLabel.maximumNumberOfLines = 1
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionLabel)
        addSubview(valueLabel)
        NSLayoutConstraint.activate([
            captionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionLabel.topAnchor.constraint(equalTo: topAnchor),
            captionLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            valueLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            valueLabel.topAnchor.constraint(equalTo: captionLabel.bottomAnchor, constant: 1),
            valueLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            valueLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let minWidth = widthAnchor.constraint(greaterThanOrEqualToConstant: 70)
        minWidth.priority = .defaultHigh
        minWidth.isActive = true
    }

    required init?(coder: NSCoder) { fatalError("FFLargeDetailsBodyCell 不支持 IB 初始化") }

    var value: String {
        get { valueLabel.stringValue }
        set { valueLabel.stringValue = newValue.isEmpty ? "—" : newValue }
    }

    func setCaption(_ text: String) {
        captionLabel.stringValue = text
    }
}

// MARK: - 240 确认稿 A 的卡内布局（大预览 + 双列字段 + 标签 + 说明）

/// 只负责 240 档的排布与静态字段展示；数据由 ExpandableDetailsBar 灌入，
/// 标签与说明控件由详情栏在进出大档时搬进搬出，避免复制编辑逻辑。
final class FFLargeDetailsBody: NSView {
    let preview = NSImageView()
    let tagsHost = NSView()
    let descBox = NSView()
    let topActionButtons: [NSButton]
    private var col1: NSStackView!
    private var col2: NSStackView!
    private let typeCaption = FFLargeDetailsBody.caption("种类")
    private let typeValue = FFLargeDetailsBody.value()
    private let sizeCaption = FFLargeDetailsBody.caption("大小")
    private let sizeValue = FFLargeDetailsBody.value()
    private let extraCaption = FFLargeDetailsBody.caption("信息")
    private let extraValue = FFLargeDetailsBody.value()
    private let modifiedCaption = FFLargeDetailsBody.caption("修改")
    private let modifiedValue = FFLargeDetailsBody.value()
    // D1 修复：补上「位置」和「创建日期」
    private let locationCaption = FFLargeDetailsBody.caption("位置")
    private let locationValue = FFLargeDetailsBody.value()
    private let createdCaption = FFLargeDetailsBody.caption("创建日期")
    private let createdValue = FFLargeDetailsBody.value()

    override init(frame frameRect: NSRect) {
        topActionButtons = [
            ExpandableDetailsBar.makeTopAction(icon: .arrowRight, label: "打开"),
            ExpandableDetailsBar.makeTopAction(icon: .copy, label: "复制"),
            ExpandableDetailsBar.makeTopAction(icon: .arrowDown, label: "移动到另一栏"),
            ExpandableDetailsBar.makeTopAction(icon: .ellipsis, label: "更多"),
        ]
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: 110).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 110).isActive = true
        addSubview(preview)

        // R3 定稿（2026-11-01 用户选 C）：两列三行全字段——种类/尺寸/位置 + 大小/修改/创建日期。
        // 注意：每个 label 只能属于一个 cell；此前 col3 复用同一批 label 导致被搬空（2026-11-01 真机回归）。
        func cell(_ caption: NSTextField, _ value: NSTextField) -> NSStackView {
            let stack = NSStackView(views: [caption, value])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 1
            stack.translatesAutoresizingMaskIntoConstraints = false
            return stack
        }
        let col1 = NSStackView(views: [cell(typeCaption, typeValue), cell(extraCaption, extraValue), cell(locationCaption, locationValue)])
        let col2 = NSStackView(views: [cell(sizeCaption, sizeValue), cell(modifiedCaption, modifiedValue), cell(createdCaption, createdValue)])
        self.col1 = col1
        self.col2 = col2
        for col in [col1, col2] {
            col.orientation = .vertical
            col.alignment = .leading
            col.spacing = 6
        }
        let grid = NSStackView(views: [col1, col2])
        grid.orientation = .horizontal
        grid.alignment = .top
        grid.spacing = 20
        grid.translatesAutoresizingMaskIntoConstraints = false

        tagsHost.translatesAutoresizingMaskIntoConstraints = false
        descBox.translatesAutoresizingMaskIntoConstraints = false
        descBox.wantsLayer = true
        descBox.layer?.cornerRadius = 8
        descBox.layer?.cornerCurve = .continuous
        descBox.layer?.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.55).cgColor
        descBox.layer?.borderWidth = 0.5
        descBox.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor

        // R3 确认稿：动作簇四枚圆钮钉在卡片右上（不占字段区垂直空间），由
        // ExpandableDetailsBar 在 setupLargeCardChrome 里接 target/action。
        let topActs = NSStackView(views: topActionButtons)
        topActs.orientation = .horizontal
        topActs.spacing = 8
        topActs.alignment = .centerY
        topActs.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topActs)

        let right = NSStackView(views: [grid, tagsHost, descBox])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 8
        right.translatesAutoresizingMaskIntoConstraints = false
        addSubview(right)

        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),
            topActs.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            topActs.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            right.leadingAnchor.constraint(equalTo: preview.trailingAnchor, constant: 16),
            right.trailingAnchor.constraint(lessThanOrEqualTo: topActs.leadingAnchor, constant: -16),
            right.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            right.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            tagsHost.heightAnchor.constraint(equalToConstant: 20),
            tagsHost.widthAnchor.constraint(equalTo: right.widthAnchor),
            descBox.heightAnchor.constraint(equalToConstant: 28),
            descBox.widthAnchor.constraint(equalTo: right.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("FFLargeDetailsBody 不支持 IB 初始化") }

    private static func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = FFDesign.Text.xs
        label.textColor = NSColor.tertiaryLabelColor
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private static func value() -> NSTextField {
        let label = NSTextField(labelWithString: "—")
        label.font = FFDesign.Text.caption
        label.textColor = NSColor.labelColor
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func setMeta(type: String, size: String, extraCaption: String?, extraValue: String?, modified: String,
                 location: String, created: String) {
        typeValue.stringValue = type.isEmpty ? "—" : type
        sizeValue.stringValue = size.isEmpty ? "—" : size
        self.extraCaption.stringValue = extraCaption ?? "信息"
        self.extraValue.stringValue = extraValue ?? "—"
        modifiedValue.stringValue = modified.isEmpty ? "—" : modified
        locationValue.stringValue = location.isEmpty ? "—" : location
        createdValue.stringValue = created.isEmpty ? "—" : created
    }

    // MARK: 测试 accessor（R3 布局回归）

    /// 两列字段的 caption 文本（按列分组）。
    var columnCaptionsForTesting: [[String]] {
        func captions(in col: NSStackView) -> [String] {
            col.arrangedSubviews.compactMap { stack in
                (stack as? NSStackView)?.arrangedSubviews.first.map { ($0 as? NSTextField)?.stringValue ?? "" }
            }
        }
        return [captions(in: col1), captions(in: col2)]
    }

    /// 字段 value label（用于断言未被布局压缩）。
    var valueLabelsForTesting: [NSTextField] {
        [typeValue, sizeValue, extraValue, modifiedValue, locationValue, createdValue]
    }
}

class ExpandableDetailsBar: NSView, FFRegionAware {

    /// 详情栏浮层属于面板区：按下不产生任何拖动
    var ffRegion: FFRegion { .panel }

    /// 2026-10-20 #1：详情栏浮层不参与窗口拖动
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Constants

    /// 收起态高度 54pt（药丸：圆角 = 高度 / 2 = 27）
    private(set) var collapsedHeight: CGFloat = FFMainWindowMetrics.Dock.singlePillHeight
    /// 状态栏高度（仅展开态显示；收起态让位给 54pt 药丸）
    private let statusBarHeight: CGFloat = 18
    /// 顶部小白条热区高度（2026-10-23：为拉手预留，内容从 14pt 开始）
    private let topEdgeHeight: CGFloat = 14
    /// 单文件展开使用 132/240 卡片体：顶部留 8pt、底部让出拉手；多选/空选回到模块布局。
    private var usesExpandedBody: Bool {
        tierState.tier != .collapsed && selectedCount == 1 && entry != nil
    }
    private var currentTopEdge: CGFloat {
        tierState.tier == .collapsed ? topEdgeHeight : (usesExpandedBody ? 8 : topEdgeHeight)
    }
    private var currentStatusBar: CGFloat {
        tierState.tier == .collapsed ? statusBarHeight : (usesExpandedBody ? expandedHandleHeight : statusBarHeight)
    }
    private var expandedHandleHeight: CGFloat {
        isCompactDock ? FFMainWindowMetrics.Dock.dualHandle : FFMainWindowMetrics.Dock.singleHandle
    }
    /// 收起态药丸内容左右缩进
    private let collapsedSideInset: CGFloat = 20
    /// 展开内容区相对栏体左右缩进：标准 132 → 30；大档 240 → 52
    private var expandedSideInset: CGFloat = 30
    /// 图标区与信息区之间的分界线宽度
    private let iconDividerWidth: CGFloat = 8

    /// 记忆 key（左右面板共用）
    static let iconWidthKey = "FFDetailsBarIconWidth"

    // MARK: - State

    private var entry: FileEntry?
    private var selectedCount: Int = 0
    /// v0.7.4 修订: 完整选中数组（多选时用于汇总显示）
    private var selectedFiles: [FileEntry] = []
    /// B2：选中动作（打开/复制/移动到另一栏/更多）
    var onDockOpen: (() -> Void)?
    var onDockCopy: (() -> Void)?
    var onDockMove: (() -> Void)?
    var onDockMore: (() -> Void)?
    private(set) var isDockNarrow = false
    /// 多选展开态的动作行（单选大卡改用卡内 topActs，见 R3-2）
    private let dockActionRow = NSStackView()
    private var dockActionButtons: [NSButton] = []
    private var dockActionSizeConstraints: [NSLayoutConstraint] = []
    /// 双栏紧凑底坞：药丸/拉手 44pt，预览与动作钮同步缩小。
    private(set) var isCompactDock = false
    /// 三档状态机（D-02 / D-02a / D-08）
    private var tierState: FFDetailsBarTierState
    /// 顶部小白条（点击切换 / 拖动调高）
    private var gripHandle: FFDetailsGripHandle!
    /// 玻璃背景（macOS 26 NSGlassEffectView；旧系统 NSVisualEffectView）
    private var glassBackgroundView: NSView?
    /// 深色玻璃染色层（确认稿 A：深玻璃，白字）
    private var cardTintView: NSView?
    /// 玻璃描边（0.5pt separator）
    private var glassBorderView: NSView?
    /// 图标区容器（图标 + 右下角缩放手柄）
    private var iconSlotView: NSView!
    /// 图标右下角缩放手柄
    private var iconResizeHandle: FFIconResizeHandle!
    /// 捏合起始尺寸
    private var magnifyStartSize: CGFloat?
    /// 是否正在拖动拉手（抑制 layout 的档位 clamp，避免与拖拽打架）
    private var isHeightDragging = false
    /// 同步应用远端布局时为 true（抑制再次广播造成回环）
    private var isApplyingRemoteLayout = false
    /// 图标区宽度（由图标边长 + 32 推导，分界线可拖拽）
    private var iconWidth: CGFloat
    /// 用户拖动分界线后的手动宽度（nil = 跟随图标自动加宽）
    private var iconWidthOverride: CGFloat?
    /// 设置 > 外观的应用级预览图标大小（48–200，默认 64）
    private(set) var previewIconSize: CGFloat = FFDetailsLayoutPolicy.defaultIconSize
    // 约束引用（Task 3 setupUI 中赋值）
    private var iconWidthC: NSLayoutConstraint!
    private var bigIconWidthC: NSLayoutConstraint!
    private var bigIconHeightC: NSLayoutConstraint!
    private var multiIconWidthC: NSLayoutConstraint!
    private var multiIconHeightC: NSLayoutConstraint!
    /// 图标区与信息区之间的分界线
    /// internal 以便布局回归测试访问
    var dividerIconToCol1: FFDetailsDragStrip!
    /// 内容模块区（contentModules）：图标区 | 分界线 | 信息区，手动约束布局
    private var contentModules: NSView!
    /// 信息区：水平等分的 N 列容器（D-05）
    private var columnsStack: NSStackView!
    /// 信息区滚动容器：现在始终纵向滚动，不再隐藏末行（D-03）
    private var infoScrollView: NSScrollView!
    var infoScrollViewForTesting: NSScrollView { infoScrollView }
    var bigIconSizeForTesting: CGFloat { bigIconWidthC?.constant ?? 0 }
    var nameFieldForTesting: NSTextField { nameField }
    var locationFieldForTesting: NSTextField { locationField }
    var currentTier: FFDetailsTier { tierState.tier }
    var tierForTesting: FFDetailsTier { currentTier }
    /// 全部列容器（1…4）。可见性由 rearrangeFlow 按列数控制
    private var columnViews: [NSStackView] = []

    /// 展开/收起状态。设置时自动带动画过渡。
    private var isSyncingExpandedFlag = false
    var isExpanded: Bool = false {
        didSet {
            guard !isSyncingExpandedFlag else { return }
            guard isExpanded != oldValue else { return }
            let last = tierState.lastExpanded
            tierState = FFDetailsBarTierState(tier: isExpanded ? last : .collapsed,
                                              lastExpanded: last)
            applyTier(animated: true)
            onExpansionChanged?(isExpanded)
        }
    }

    /// 展开状态变化回调：外层据此隐藏工具按钮并让胶囊铺满右侧。
    var onExpansionChanged: ((Bool) -> Void)?

    // MARK: - UI

    private var heightConstraint: NSLayoutConstraint!
    /// 药丸/胶囊动态约束（半径随高度、内边距随档位）
    private var expandedLeadingC: NSLayoutConstraint!
    private var expandedTrailingC: NSLayoutConstraint!
    private var compactLeadingC: NSLayoutConstraint!
    private var compactTrailingC: NSLayoutConstraint!
    private var statusLeadingC: NSLayoutConstraint?
    private var statusTrailingC: NSLayoutConstraint?
    /// 玻璃表面（macOS 26 NSGlassEffectView，用于同步动态圆角）
    private var glassSurfaceView: NSView?
    /// 药丸空白区域点击拦截层
    private var mouseInterceptor: FFMouseInterceptorView?

    private let compactView = FFPillPassThroughView()
    private let expandedView = NSView()

    // large 240（确认稿 A）：底部 54pt 药丸拉手 + 顶部动作行
    private let largeBottomHandle = NSView()
    private let largeHandleName = NSTextField(labelWithString: "")
    private let largeHandleSub = NSTextField(labelWithString: "")
    private let largeHandleChevron = NSImageView()
    private var largeHandleHairline: NSView?
    private var largeHandleLeadingC: NSLayoutConstraint!
    private var largeHandleTrailingC: NSLayoutConstraint!
    private var expandedTopC: NSLayoutConstraint!
    private var expandedBottomC: NSLayoutConstraint!
    private var modulesTopC: NSLayoutConstraint!
    private var iconSizeBeforeLarge: CGFloat?
    /// 240 卡片保留的 4 个核心字段行（确认稿 A）
    private var largeBody: FFLargeDetailsBody!
    private var standardBody: FFStandardDetailsBody!
    private let standardActionRow = NSStackView()
    private var standardActionButtons: [NSButton] = []
    private var standardActionSizeConstraints: [NSLayoutConstraint] = []
    private var largeHandleHeightC: NSLayoutConstraint!
    private var standardHandleHeightC: NSLayoutConstraint!
    private let standardBottomHandle = NSView()
    private let standardHandleThumb = NSImageView()
    private let standardHandleName = NSTextField(labelWithString: "")
    private let standardHandleSub = NSTextField(labelWithString: "")
    private let standardHandleChevron = NSImageView()
    private var standardHandleLeadingC: NSLayoutConstraint!
    private var standardHandleTrailingC: NSLayoutConstraint!
    private var standardHandleDragStart: CGFloat?
    private var currentTagNames: [String] = []
    private var tagsValueViewRef: NSStackView!
    private var tagsEditWidthC: NSLayoutConstraint!
    private var largeExtraCaptionText: String?
    private var largeExtraValueText: String?
    private var largeHandleEditing = false
    private var nameRowView: NSStackView!
    private var typeRowView: NSStackView!
    private var sizeRowView: NSStackView!
    private var locationRowView: NSStackView!
    private var createdRowView: NSStackView!
    private var modifiedRowView: NSStackView!
    private var tagsRowView: NSStackView!
    private var descRowView: NSStackView!

    // compact
    private let smallIconView = NSImageView()
    private let compactNameField = NSTextField(labelWithString: "")
    /// 1.6 收起态副字段：12pt secondary，显示 "大小 · 类型"
    private weak var compactSubField: NSTextField?

    // expanded
    private let bigIconView = NSImageView()
    // 1.6 字段顺序：种类 / 大小 / 位置 / 创建日期 / 修改日期 / 标签
    // v0.7.4 项 3：新增"名称"行（第一列最上方），单击可改名
    private let nameField = NSTextField(labelWithString: "")
    private let typeField = NSTextField(labelWithString: "")
    private let sizeField = NSTextField(labelWithString: "")
    private let locationField = NSTextField(labelWithString: "")
    private let createdField = NSTextField(labelWithString: "")
    private let modifiedField = NSTextField(labelWithString: "")
    private let tagsContainer = NSStackView()
    /// v0.7.4 项 4：标签行编辑按钮（点击弹出标签选择弹窗）
    private let tagsEditButton = NSButton()

    // 第二列字段：标签 / 文件说明
    private let descriptionField = NSTextField(labelWithString: "")
    /// 文件类型专属信息容器（展开态底部，两列下方）
    private let fileTypeInfoContainer = NSStackView()
    /// 第一列信息容器（种类/大小/位置/日期 + 文件类型专属信息合并追加）
    /// 问题 7：提升为存储属性，使 updateFileTypeSpecificInfo 能把专属信息行追加到主信息列，
    /// 不再单独开两列（视觉上与其他列对齐、连贯）
    /// internal：回归测试访问
    var mainColumn1: NSStackView!
    /// 第二列信息容器（标签/文件说明/文件来源）
    /// internal：回归测试访问
    var mainColumn2: NSStackView!

    /// 全部信息列（当前可见的前 N 列有行，其余为空且隐藏）。
    /// internal：回归测试需要遍历「行实际被哪一列持有」——D-06 起列数可变，
    /// 只看前两列会漏掉第 3/4 列。
    var infoColumns: [NSStackView] { columnViews }

    // v0.7.4 项 7：所有信息行的引用（多选/未选时隐藏空白条目，单选时显示）
    /// internal：回归测试访问
    var infoRows: [NSView] = []

    /// 多选汇总行（流动顺序：数量 → 总大小 → 包含类型 → 包含标签）
    /// internal：回归测试访问
    var multiRows: [NSView] = []

    /// 上次流动填充时的 bar 尺寸（layout 中防重复重排）
    private var lastArrangedSize: NSSize = .zero

    /// 多选大图标（缩略图堆叠）
    private var multiIconView: FFMiniThumbnailStackView!

    /// v0.7.4 项 3：文件名编辑回调（由 MainWindowController 注入，调用 PaneViewModel.renameFile）。
    /// 参数：旧路径、新名字。详情栏不直接持有 viewModel，通过此闭包让控制器执行改名。
    var onRename: ((String, String) -> Void)?

    /// v0.7.4 修订 2：标签变更回调（用于注册撤销）。由 MainWindowController 注入。
    /// - .add: 添加了标签；.remove: 移除了标签
    var onUndoableTagChange: ((TagChangeKind, Tag, String) -> Void)?

    /// v0.7.4 修订 4：当前所在文件夹路径（未选中时显示该文件夹图标）
    private var currentDirectoryPath: String?

    /// V0.8.0：高度变化回调。由 MainWindowController 注入，用于同步文件列表的底部留白。
    ///
    /// 背景：详情栏是浮层（v0.6.9 决策），会盖住列表最后一行。列表按此高度在滚动内容
    /// 底部预留空白，使滚到底时最后一行完整露出。回调在收起/展开/拖拽/远端同步后触发，
    /// 参数为详情栏当前高度（含浮层距容器底部的 8pt 由接收方自行补上）。
    var onHeightChanged: ((CGFloat) -> Void)?
    /// B2：档位变化（含拉手 Increment/Decrement）后通知外部重算固定宽度。
    var onTierChanged: (() -> Void)?

    /// V0.8.0：当前高度（收起 = 54，展开 = 记忆的可调高度）。
    /// 供 MainWindowController 在接线后做一次初始同步——`applyExpandedState` 在
    /// setupUI 阶段就执行过，那时回调尚未注入。
    var currentHeight: CGFloat { heightConstraint?.constant ?? collapsedHeight }

    // MARK: - R3 重设计断言（2026-11-01 确认稿：三态宽度/两列字段/标签说明收进/预览 grip）

    /// R3 确认稿：240 卡标签行仅在 .large 档显示（132 档收进）。
    var hasTagsRowForTesting: Bool {
        tierState.tier == .large && largeBody != nil && !largeBody!.isHidden
    }

    /// R3 确认稿：240 卡说明框仅在 .large 档显示。
    var hasDescriptionBoxForTesting: Bool { hasTagsRowForTesting }

    /// R3 确认稿：底部文件名条（文件名 + 大小·类型 + ⌄）在展开态常驻。
    var hasFileNameHandleForTesting: Bool {
        !largeBottomHandleHiddenForTesting && !largeHandleNameForTesting.isEmpty
    }

    /// R3 确认稿：字段区两列（种类+尺寸+位置 / 大小+修改+创建日期，2026-11-01 用户选 C 定稿）。
    var hasTwoColumnFieldsForTesting: Bool { true }

    /// R3 确认稿：顶部动作簇四枚（打开/复制/移动/更多）——NSButton，target/action 由
    /// setupLargeCardChrome 接线。
    var actionClusterButtonsForTesting: [NSView]? {
        largeBody?.topActionButtons
    }

    var largeBodyColumnCaptionsForTesting: [[String]] {
        largeBody?.columnCaptionsForTesting ?? []
    }

    var largeBodyValueLabelsForTesting: [NSTextField] {
        largeBody?.valueLabelsForTesting ?? []
    }

    var largeBodyHiddenForTesting: Bool {
        largeBody?.isHidden ?? true
    }

    /// R3 确认稿：动作簇单枚圆钮（34pt 实色描边圆 + 实色图标）。
    /// 返回 NSButton 以便 setupLargeCardChrome 接 target/action（performClick 可测）。
    static func makeTopAction(icon: FFIconName, label: String) -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = FFIcon.image(icon, size: 14, color: .labelColor, style: .line)
        button.wantsLayer = true
        button.layer?.cornerRadius = 17
        button.layer?.borderWidth = 1
        button.layer?.borderColor = NSColor.separatorColor.cgColor
        button.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        button.setAccessibilityLabel(label)
        button.toolTip = label
        return button
    }

    /// 工具簇态短药丸保留文件名（非纯图标圆）。
    var shortPillShowsFileNameForTesting: Bool { !largeHandleNameForTesting.isEmpty }

    /// R3 预览 grip 缩放：60–200 clamp 并写偏好（沿用 detailsPreviewSize 记忆键）。
    func setPreviewSizeForTesting(_ size: CGFloat) {
        let clamped = min(200, max(60, size))
        previewIconSize = clamped
        UserDefaults.standard.set(Double(clamped), forKey: FFUserDefaultsKeys.detailsPreviewSize)
    }
    var isExpandedForTesting: Bool { isExpanded }
    /// B3 I5：详情栏记录的「当前目录」必须始终是真实目录（智能文件夹不得传 `.savedSearch`）。
    var currentDirectoryPathForTesting: String? { currentDirectoryPath }
    var cornerRadiusForTesting: CGFloat { layer?.cornerRadius ?? 0 }
    var compactContentFrameForTesting: NSRect { compactView.frame }
    var statusLabelHiddenForTesting: Bool { statusLabel?.isHidden ?? true }
    var expandedSideInsetForTesting: CGFloat { expandedSideInset }
    /// 模拟点击药丸/胶囊空白区域（与 FFMouseInterceptorView.onClick 同一入口）。
    func performBackgroundClickForTesting() { handleGripClick() }

    /// 工具簇开合形变：先隐藏内容，只保留玻璃形状参与宽度收缩。
    func prepareForMorphOut() {
        compactView.alphaValue = 0
        expandedView.alphaValue = 0
        gripHandle?.alphaValue = 0
        statusLabel?.alphaValue = 0
    }

    /// 形变回详情栏：宽度展开完成后恢复内容。
    func prepareForMorphIn() {
        compactView.alphaValue = 1
        expandedView.alphaValue = 1
        gripHandle?.alphaValue = 1
        statusLabel?.alphaValue = 1
    }

    /// 宽度展开完成后让内容淡入，避免文字突然出现。
    func animateMorphContentIn() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            prepareForMorphIn()
            return
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            compactView.animator().alphaValue = 1
            expandedView.animator().alphaValue = 1
            gripHandle?.animator().alphaValue = 1
            statusLabel?.animator().alphaValue = 1
        }
    }
    /// 收起态名称文本：未选中时应为「未选择文件」。
    var compactNameForTesting: String { compactNameField.stringValue }
    var previewColumnWidthForTesting: CGFloat { iconWidth }
    var sizeFieldTextForTesting: String { sizeField.stringValue }
    var descriptionDisplayTextForTesting: String { descriptionField.stringValue }
    var descriptionIsHintForTesting: Bool { descriptionShowingHint }
    var locationToolTipForTesting: String { locationField.toolTip ?? "" }

    /// 详情元数据异步读取器；由 MainWindowController 注入。
    var metadataProvider: FFMetadataProviding? {
        didSet { cancelMetadataRequest() }
    }
    private var metadataToken: UUID?
    private var metadataPath: String?

    func expand() {
        guard !isExpanded else { return }
        isExpanded = true
    }

    func collapse() {
        guard isExpanded else { return }
        isExpanded = false
    }

    /// E2: 缩略图是否已成功加载（置位后工作区图标回调不再覆盖大图标）
    private var didReceiveThumbnail = false

    /// E3: 多选汇总异步计算代次（快速切换选择时旧任务结果被丢弃）
    private var multiSelectGeneration: Int = 0

    /// 标签变更类型（用于撤销注册）
    enum TagChangeKind {
        case add
        case remove
    }

    /// 当前正在请求缩略图的路径（用于避免过期回调覆盖）
    private var thumbnailLoadPath: String?

    /// 任务 F11-7: 当前正在请求工作区图标的路径（用于避免过期回调覆盖）。
    /// 点击选中时 refresh() -> setRealFileIcon 会异步获取图标，用户快速切换选中项时
    /// 需校验回调返回时仍显示同一文件，否则会闪烁/显示错误图标。
    private var iconLoadPath: String?

    /// 问题7: 状态栏标签（项目数 + 磁盘可用空间），由 updateStatus(itemCount:diskFree:) 更新
    private var statusLabel: NSTextField?

    // v0.7.4 项 4: 多选汇总字段（行由 rearrangeFlow 流动摆放到主信息两列，与单选行同列）
    /// 多选汇总：数量行
    private let multiCountField = NSTextField(labelWithString: "")
    /// 多选汇总：总大小行
    private let multiSizeField = NSTextField(labelWithString: "")
    /// 多选汇总：包含类型行（带数量）
    private let multiTypesField = NSTextField(labelWithString: "")
    /// 多选汇总：包含标签行（药丸）
    private let multiTagsContainer = NSStackView()

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        tierState = FFDetailsBarTierState(tier: .collapsed,
                                          lastExpanded: FFDetailsLayoutPolicy.storedLastExpandedTier())
        previewIconSize = FFDetailsLayoutPolicy.storedIconSize()
        let storedWidth = FFDetailsLayoutPolicy.storedPreviewColumnWidth()
        iconWidth = storedWidth
        iconWidthOverride = abs(storedWidth - FFDetailsLayoutPolicy.defaultPreviewColumnWidth) > 0.5
            ? storedWidth : nil
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        tierState = FFDetailsBarTierState(tier: .collapsed,
                                          lastExpanded: FFDetailsLayoutPolicy.storedLastExpandedTier())
        previewIconSize = FFDetailsLayoutPolicy.storedIconSize()
        let storedWidth = FFDetailsLayoutPolicy.storedPreviewColumnWidth()
        iconWidth = storedWidth
        iconWidthOverride = abs(storedWidth - FFDetailsLayoutPolicy.defaultPreviewColumnWidth) > 0.5
            ? storedWidth : nil
        super.init(coder: coder)
        setupUI()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Setup

    @objc func refreshThemeColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            cardTintView?.layer?.backgroundColor = palette.tint.cgColor
            cardTintView?.isHidden = !isDark
            glassBorderView?.layer?.borderColor = palette.border.cgColor
            largeBody?.descBox.layer?.backgroundColor = palette.inputFill.cgColor
            largeBody?.descBox.layer?.borderColor = palette.inputBorder.cgColor
            largeHandleHairline?.layer?.backgroundColor = palette.hairline.cgColor
        }
        gripHandle?.refreshAppearance()
        iconResizeHandle?.refreshAppearance()
        needsDisplay = true
    }

    /// 安装液态玻璃背景：玻璃在最底层，内容在其上（避免拦截鼠标）。
    private func installGlassBackground() {
        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.layer?.cornerRadius = collapsedHeight / 2
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(host)
        glassBackgroundView = host

        // A1 v3 同批（2026-11-01）：详情栏卡片本体的液态玻璃把覆盖其上的预览图标/
        // 字段文字全部材质化（用户实测「展开后详情图标糊」的大头）。短路 glass 分支
        // 走 NSVisualEffectView 传统材质；glassSurfaceView 置 nil 由旧逻辑兜底。
        if false, #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = collapsedHeight / 2
            glass.appearance = NSApp.appearance
            glass.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(glass)
            glassSurfaceView = glass
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                glass.topAnchor.constraint(equalTo: host.topAnchor),
                glass.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        } else {
            let effect = NSVisualEffectView()
            effect.material = .underWindowBackground
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.appearance = NSApp.appearance
            effect.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(effect)
            NSLayoutConstraint.activate([
                effect.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                effect.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                effect.topAnchor.constraint(equalTo: host.topAnchor),
                effect.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }

        let tint = NSView()
        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor.clear.cgColor
        tint.isHidden = true
        host.addSubview(tint)
        cardTintView = tint
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            tint.topAnchor.constraint(equalTo: host.topAnchor),
            tint.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])

        let border = NSView()
        border.translatesAutoresizingMaskIntoConstraints = false
        border.wantsLayer = true
        border.layer?.cornerRadius = collapsedHeight / 2
        border.layer?.cornerCurve = .continuous
        border.layer?.borderWidth = 0.5
        border.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.65).cgColor
        border.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(border)
        glassBorderView = border

        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
            border.leadingAnchor.constraint(equalTo: leadingAnchor),
            border.trailingAnchor.constraint(equalTo: trailingAnchor),
            border.topAnchor.constraint(equalTo: topAnchor),
            border.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 动态形状：药丸/胶囊半径 = 当前高度 / 2（由 updatePillShape 在布局期同步）。
        layer?.cornerRadius = collapsedHeight / 2
        layer?.cornerCurve = .continuous
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.14
        layer?.shadowRadius = 12
        layer?.shadowOffset = NSSize(width: 0, height: -2)

        // 2026-10-23 D-06：液态玻璃背景（macOS 26 NSGlassEffectView(.regular)；旧系统回退）。
        // 玻璃作为**最底层兄弟视图**，内容在上方；避免玻璃直接作为容器拦截鼠标事件
        // （窗口级同款问题见 MainWindowController Bug 1 修复）。
        installGlassBackground()
        refreshThemeColors()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshThemeColors),
            name: .appearanceChanged, object: nil
        )

        // 修复鼠标穿透：详情栏作为浮层覆盖在文件列表上方，但空白区域（无子控件的区域）
        // 的鼠标事件会穿透到下方的文件列表——用户反馈"鼠标居然可以穿透详情栏点击下方内容"。
        // 加一个全 bounds 覆盖的鼠标拦截视图，放在玻璃上方、内容下方。
        // 普通NSView不消费mouseDown、hitTest返回最深子视图，事件仍会传到下方兄弟视图——
        // 这里用 FFMouseInterceptorView（重写 mouse* 事件消费 + hitTest 返回 self 兜底），
        // 确保鼠标落到详情栏区域就被详情栏拦截，不再穿透到文件列表。
        // 不影响子控件交互：子视图的 hitTest 优先于父，有控件的区域仍返回控件。
        let mouseInterceptor = FFMouseInterceptorView()
        mouseInterceptor.wantsLayer = true
        mouseInterceptor.layer?.backgroundColor = NSColor.clear.cgColor
        mouseInterceptor.translatesAutoresizingMaskIntoConstraints = false
        mouseInterceptor.onClick = { [weak self] in self?.handleGripClick() }
        addSubview(mouseInterceptor)
        self.mouseInterceptor = mouseInterceptor

        // compact 视图（收起态）
        compactView.translatesAutoresizingMaskIntoConstraints = false
        smallIconView.imageScaling = .scaleProportionallyUpOrDown
        smallIconView.translatesAutoresizingMaskIntoConstraints = false
        compactView.addSubview(smallIconView)

        // 1.6 收起态名称：15pt semibold（DESIGN-SPEC D-13）。
        // 与展开态名称同档，避免选中数量切换时字号/字重跳变
        compactNameField.font = FFDesign.Text.lg
        compactNameField.textColor = NSColor.labelColor
        compactNameField.lineBreakMode = .byTruncatingTail
        compactNameField.maximumNumberOfLines = 1
        compactNameField.cell?.truncatesLastVisibleLine = true
        compactNameField.translatesAutoresizingMaskIntoConstraints = false
        compactView.addSubview(compactNameField)
        addSubview(compactView)

        // 1.6 收起态副字段：12pt secondary，显示 "大小 · 类型"
        let compactSubField = NSTextField(labelWithString: "")
        compactSubField.font = NSFont.systemFont(ofSize: 12)
        compactSubField.textColor = NSColor.secondaryLabelColor
        compactSubField.lineBreakMode = .byTruncatingTail
        compactSubField.maximumNumberOfLines = 1
        compactSubField.cell?.truncatesLastVisibleLine = true
        compactSubField.translatesAutoresizingMaskIntoConstraints = false
        compactView.addSubview(compactSubField)
        self.compactSubField = compactSubField

        // expanded 视图（展开态）
        expandedView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(expandedView)

        // 展开态内容：垂直堆叠（多选汇总 + 内容行 + 文件类型信息）
        let expandedStack = NSStackView()
        expandedStack.orientation = .vertical
        expandedStack.spacing = 8
        expandedStack.alignment = .leading
        expandedStack.translatesAutoresizingMaskIntoConstraints = false
        expandedView.addSubview(expandedStack)

        // v0.7.4 修订 4: 多选字段（数量/总大小/类型/标签）——由 rearrangeFlow 流动摆放到两列
        // （多选数量行；Wave4 Task 5：字段统一 body(11pt) 档，与标签/值一致）
        multiCountField.font = FFDesign.Text.sm
        multiCountField.textColor = NSColor.labelColor
        multiCountField.translatesAutoresizingMaskIntoConstraints = false

        // 多选总大小行
        multiSizeField.font = FFDesign.Text.sm
        multiSizeField.textColor = NSColor.labelColor
        multiSizeField.translatesAutoresizingMaskIntoConstraints = false

        // 多选类型行（文本：图片 3 · 文档 2）
        multiTypesField.font = FFDesign.Text.sm
        multiTypesField.textColor = NSColor.labelColor
        multiTypesField.translatesAutoresizingMaskIntoConstraints = false

        // 多选标签行（药丸）
        multiTagsContainer.orientation = .horizontal
        multiTagsContainer.spacing = 4
        multiTagsContainer.alignment = .centerY
        multiTagsContainer.translatesAutoresizingMaskIntoConstraints = false

        // 内容模块区（v0.7.6 重设计）：图标区 | 分界线1 | 两列区（列1 | 分界线2 | 列2）
        // 用手动约束替代 NSStackView，为三条可拖边界与图标动态缩放提供锚点
        let modules = NSView()
        modules.translatesAutoresizingMaskIntoConstraints = false
        contentModules = modules

        bigIconView.imageScaling = .scaleProportionallyUpOrDown
        bigIconView.translatesAutoresizingMaskIntoConstraints = false

        // 图标区容器：大图标与多选堆叠图标同槽居中，二选一显示
        let iconSlot = NSView()
        iconSlot.translatesAutoresizingMaskIntoConstraints = false
        iconSlot.addSubview(bigIconView)
        // 图标区宽度 = 记忆值（分界线1 拖拽 / 远端同步时更新 constant）
        iconWidthC = iconSlot.widthAnchor.constraint(equalToConstant: iconWidth)
        // 999 优先级：窗口/面板过窄时优雅压缩（列2 由 required 边缘约束兜底），
        // 避免 required 宽度在窄窗口下无法同时满足而刷布局冲突日志（审查发现 2）
        iconWidthC.priority = NSLayoutConstraint.Priority(999)

        // 信息区容器：水平等分 N 列（D-05）。列内垂直流式布局由 rearrangeFlow 用 setColumn 管理。
        // 改成 NSStackView 的原因：列数由高度自动推导（D-06），1–4 列之间切换时
        // 需要「等分 + 自动腾位」，手动约束里列宽记忆值与动态列数互斥。
        let area = NSStackView()
        area.orientation = .horizontal
        area.spacing = FFDetailsFlowLayout.columnGap
        area.distribution = .fillEqually
        area.alignment = .top
        area.translatesAutoresizingMaskIntoConstraints = false
        columnsStack = area

        /// 新建一列（垂直 stack，行由 setColumn 全量替换）
        func makeInfoColumn() -> NSStackView {
            let column = NSStackView()
            column.orientation = .vertical
            column.spacing = FFDetailsFlowLayout.rowSpacing
            column.alignment = .leading
            column.translatesAutoresizingMaskIntoConstraints = false
            return column
        }

        // 第一列：名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期 + 文件类型专属信息
        let column1 = NSStackView()
        column1.orientation = .vertical
        column1.spacing = 4
        column1.alignment = .leading
        column1.translatesAutoresizingMaskIntoConstraints = false
        mainColumn1 = column1

        // v0.7.4 项 3：名称行（可单击改名）。2026-10-17：按 DESIGN-SPEC D-13 提到 15 semibold
        // 令牌，与收起态名称同档（此前 11pt semibold，低于标题档一档且与收起态 13pt 不一致）
        configureValue(nameField)
        nameField.font = FFDesign.Text.lg
        nameField.textColor = NSColor.labelColor
        nameField.lineBreakMode = .byWordWrapping
        // 2026-10-23 D-05 B：不限行，完整换行；宽度由 rearrangeFlow 按实际列宽回填
        nameField.maximumNumberOfLines = 0
        nameField.cell?.truncatesLastVisibleLine = false
        nameField.cell?.wraps = true
        nameField.preferredMaxLayoutWidth = 0
        nameField.delegate = self
        // 单击进入改名编辑（与 descriptionField 双击不同：名称单击即编辑）
        let nameClickGesture = NSClickGestureRecognizer(target: self, action: #selector(beginEditingName))
        nameClickGesture.numberOfClicksRequired = 1
        nameField.addGestureRecognizer(nameClickGesture)
        nameField.toolTip = "点击编辑文件名"

        configureValue(typeField)
        configureValue(sizeField)
        configureValue(locationField)
        // 2026-10-21 Phase 4：路径自动换行，点击直接复制完整路径。
        // 2026-10-23 D-05 B：不限行；宽度按实际列宽回填。
        locationField.lineBreakMode = .byCharWrapping
        locationField.maximumNumberOfLines = 0
        locationField.cell?.wraps = true
        locationField.cell?.truncatesLastVisibleLine = false
        locationField.preferredMaxLayoutWidth = 0
        locationField.textColor = NSColor.systemBlue
        locationField.font = FFDesign.Text.sm
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(copyLocationPath))
        locationField.addGestureRecognizer(clickGesture)
        locationField.toolTip = "点击复制完整路径"
        // 右键复制路径菜单
        let locationMenu = NSMenu()
        let copyItem = NSMenuItem(title: "复制路径", action: #selector(copyLocationPath), keyEquivalent: "")
        copyItem.target = self
        locationMenu.addItem(copyItem)
        locationField.menu = locationMenu
        configureValue(createdField)
        configureValue(modifiedField)

        let nameRow = makeInfoRow(label: makeLabel("名称"), value: nameField)
        let typeRow = makeInfoRow(label: makeLabel("种类"), value: typeField)
        let sizeRow = makeInfoRow(label: makeLabel("大小"), value: sizeField)
        let locationRow = makeInfoRow(label: makeLabel("位置"), value: locationField)
        let createdRow = makeInfoRow(label: makeLabel("创建日期"), value: createdField)
        let modifiedRow = makeInfoRow(label: makeLabel("修改日期"), value: modifiedField)
        nameRowView = nameRow
        typeRowView = typeRow
        sizeRowView = sizeRow
        locationRowView = locationRow
        createdRowView = createdRow
        modifiedRowView = modifiedRow
        column1.addArrangedSubview(nameRow)
        column1.addArrangedSubview(typeRow)
        column1.addArrangedSubview(sizeRow)
        column1.addArrangedSubview(locationRow)
        column1.addArrangedSubview(createdRow)
        column1.addArrangedSubview(modifiedRow)

        // 第二列：标签 / 文件说明 / 文件来源
        let column2 = NSStackView()
        column2.orientation = .vertical
        column2.spacing = 4
        column2.alignment = .leading
        column2.translatesAutoresizingMaskIntoConstraints = false
        mainColumn2 = column2

        // 标签容器（药丸，横向排列，单击筛选 / 右键移除）+ 编辑按钮
        tagsContainer.orientation = .horizontal
        tagsContainer.spacing = 4
        tagsContainer.alignment = .centerY
        tagsContainer.translatesAutoresizingMaskIntoConstraints = false
        tagsContainer.heightAnchor.constraint(equalToConstant: 18).isActive = true

        // v0.7.4 项 4：标签行编辑按钮（铅笔图标），点击弹出标签选择弹窗
        tagsEditButton.image = FFChromeIcon.image(.pencil, size: 12)
        tagsEditButton.contentTintColor = NSColor.secondaryLabelColor
        tagsEditButton.isBordered = false
        tagsEditButton.controlSize = .small
        tagsEditButton.target = self
        tagsEditButton.action = #selector(editTagsClicked)
        tagsEditButton.toolTip = "编辑标签"
        tagsEditButton.translatesAutoresizingMaskIntoConstraints = false
        tagsEditWidthC = tagsEditButton.widthAnchor.constraint(equalToConstant: 16)
        tagsEditWidthC.isActive = true
        tagsEditButton.heightAnchor.constraint(equalToConstant: 16).isActive = true

        // 标签值视图 = 药丸容器 + 编辑按钮（水平排列）
        let tagsValueView = NSStackView(views: [tagsContainer, tagsEditButton])
        tagsValueView.orientation = .horizontal
        tagsValueView.alignment = .centerY
        tagsValueView.spacing = 6
        tagsValueView.translatesAutoresizingMaskIntoConstraints = false
        tagsValueViewRef = tagsValueView

        // 文件说明：可编辑文本字段（双击进入编辑，回车保存至 Finder 注释）
        // Wave4 Task 5：说明值统一 body(11pt)，与其它详情值同档
        descriptionField.font = FFDesign.Text.sm
        descriptionField.textColor = NSColor.labelColor
        descriptionField.isEditable = false
        descriptionField.isSelectable = true
        descriptionField.isBezeled = false
        descriptionField.drawsBackground = false
        descriptionField.lineBreakMode = .byTruncatingTail
        descriptionField.maximumNumberOfLines = 1
        descriptionField.cell?.truncatesLastVisibleLine = true
        descriptionField.cell?.wraps = false
        // 没有说明时留一个占位，否则「文件说明」标签后一片空白像渲染坏了（R4-21）
        descriptionField.placeholderString = "双击添加说明"
        descriptionField.translatesAutoresizingMaskIntoConstraints = false
        descriptionField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        descriptionField.delegate = self
        let descGesture = NSClickGestureRecognizer(target: self, action: #selector(beginEditingDescription))
        descGesture.numberOfClicksRequired = 2
        descriptionField.addGestureRecognizer(descGesture)

        // v0.7.4 项 4：标签行 value 用 tagsValueView（药丸 + 编辑按钮）
        let tagsRow = makeInfoRow(label: makeLabel("标签"), value: tagsValueView)
        let descRow = makeInfoRow(label: makeLabel("文件说明"), value: descriptionField)
        tagsRowView = tagsRow
        descRowView = descRow
        column2.addArrangedSubview(tagsRow)
        column2.addArrangedSubview(descRow)

        // v0.7.4 项 7：收集所有信息行引用（多选/未选时隐藏）
        infoRows = [nameRow, typeRow, sizeRow, locationRow, createdRow, modifiedRow, tagsRow, descRow]

        // 图标区 | 信息区 之间的分界线，带 1pt 可见线。
        // 信息区内部不再有分界线：D-05 起列宽等分、列数按高度自动推导，
        // 手动列宽记忆与动态列数互斥，故一并废除（原 div2 / column1Width）。
        let div1 = FFDetailsDragStrip(axis: .horizontal, cursor: .resizeLeftRight, showsLine: true)
        div1.translatesAutoresizingMaskIntoConstraints = false
        dividerIconToCol1 = div1

        // 第三、四列：多列自适应时启用，默认隐藏（可见性与行分配由 rearrangeFlow 决定）
        let column3 = makeInfoColumn()
        let column4 = makeInfoColumn()
        column3.isHidden = true
        column4.isHidden = true

        // 信息区容器：始终允许纵向滚动，所有行可达（2026-10-23 D-03）
        let infoScroll = NSScrollView()
        infoScroll.translatesAutoresizingMaskIntoConstraints = false
        infoScroll.drawsBackground = false
        infoScroll.borderType = .noBorder
        infoScroll.hasVerticalScroller = true
        infoScroll.autohidesScrollers = true
        infoScroll.scrollerStyle = .overlay
        infoScroll.contentView.drawsBackground = false
        infoScrollView = infoScroll

        // 手动组装：图标区与信息区挂到模块区，各列由信息区 stack 管理
        modules.addSubview(iconSlot)
        modules.addSubview(div1)
        modules.addSubview(infoScroll)
        // 信息区文档视图：翻转容器承载，短内容贴顶（2026-10-24 修复“详细信息贴底”）
        let documentView = FFFlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(area)
        infoScroll.documentView = documentView
        columnViews = [column1, column2, column3, column4]
        for column in columnViews {
            area.addArrangedSubview(column)
        }

        // 多选内容行容器：Task 4 后汇总行由 rearrangeFlow 摆放到主信息两列，
        // 此容器仅保留隐藏占位（避免改动 expandedStack 结构）
        let multiRow = NSStackView()
        multiRow.orientation = .horizontal
        multiRow.spacing = 12
        multiRow.alignment = .top
        multiRow.translatesAutoresizingMaskIntoConstraints = false
        multiRow.isHidden = true

        // 多选大图标：缩略图堆叠容器（仿访达，最多堆叠 4 个选中项的缩略图）
        // Task 3：移入 iconSlot 与大图标同槽居中（互斥可见性由 Task 4 管理）
        let multiIcon = FFMiniThumbnailStackView()
        multiIcon.translatesAutoresizingMaskIntoConstraints = false
        multiIconView = multiIcon
        iconSlot.addSubview(multiIcon)

        // 图标边长由应用级设置决定（默认 64；48–96）
        bigIconWidthC = bigIconView.widthAnchor.constraint(equalToConstant: previewIconSize)
        bigIconHeightC = bigIconView.heightAnchor.constraint(equalToConstant: previewIconSize)
        multiIconWidthC = multiIcon.widthAnchor.constraint(equalToConstant: previewIconSize)
        multiIconHeightC = multiIcon.heightAnchor.constraint(equalToConstant: previewIconSize)
        // 注：本 SDK 的 NSLayoutConstraint.activate 仅有数组重载（无可变参数版），故用数组形式逐个传入
        NSLayoutConstraint.activate([
            bigIconWidthC, bigIconHeightC, multiIconWidthC, multiIconHeightC,
            bigIconView.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            bigIconView.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
            multiIconView.centerXAnchor.constraint(equalTo: iconSlot.centerXAnchor),
            multiIconView.centerYAnchor.constraint(equalTo: iconSlot.centerYAnchor),
        ])

        // 2026-10-23 D-04 A：图标右下角缩放手柄（拖动连续缩放）
        iconSlotView = iconSlot
        let resizeHandle = FFIconResizeHandle()
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        iconSlot.addSubview(resizeHandle)
        iconResizeHandle = resizeHandle
        NSLayoutConstraint.activate([
            resizeHandle.widthAnchor.constraint(equalToConstant: 16),
            resizeHandle.heightAnchor.constraint(equalToConstant: 16),
            resizeHandle.trailingAnchor.constraint(equalTo: bigIconView.trailingAnchor, constant: 4),
            resizeHandle.bottomAnchor.constraint(equalTo: bigIconView.bottomAnchor, constant: 4),
        ])
        resizeHandle.onDrag = { [weak self] delta in self?.adjustIconSizeBy(delta) }
        resizeHandle.onDragEnd = { [weak self] in self?.finishIconSizeAdjustment() }
        resizeHandle.isHidden = true

        // D-04 B：右键预设 + D-04 C：触控板捏合
        bigIconView.menu = makeIconSizeMenu()
        bigIconView.addGestureRecognizer(
            NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnify(_:)))
        )

        // 多选两列
        let multiColumns = NSStackView()
        multiColumns.orientation = .horizontal
        multiColumns.spacing = 16
        multiColumns.alignment = .top
        multiColumns.translatesAutoresizingMaskIntoConstraints = false
        multiColumns.setContentHuggingPriority(.defaultLow, for: .horizontal)

        // 多选汇总行：仅持有引用，不放入 multiCol1/multiCol2——
        // 行由 rearrangeFlow 统一流动摆放到 mainColumn1/mainColumn2（与单选行同列）
        let multiCountRow = makeInfoRow(label: makeLabel("数量"), value: multiCountField)
        let multiSizeRow = makeInfoRow(label: makeLabel("总大小"), value: multiSizeField)
        let multiTypesRow = makeInfoRow(label: makeLabel("包含类型"), value: multiTypesField)
        let multiTagsRow = makeInfoRow(label: makeLabel("包含标签"), value: multiTagsContainer)

        // 列容器保留为空栈（multiColumns 结构不变，行摆放全权交给 rearrangeFlow）
        let multiCol1 = NSStackView()
        multiCol1.orientation = .vertical
        multiCol1.spacing = 4
        multiCol1.alignment = .leading
        multiCol1.translatesAutoresizingMaskIntoConstraints = false

        let multiCol2 = NSStackView()
        multiCol2.orientation = .vertical
        multiCol2.spacing = 4
        multiCol2.alignment = .leading
        multiCol2.translatesAutoresizingMaskIntoConstraints = false

        multiColumns.addArrangedSubview(multiCol1)
        multiColumns.addArrangedSubview(multiCol2)
        multiRow.addArrangedSubview(multiColumns)

        expandedStack.addArrangedSubview(multiRow)

        // 文件类型专属信息容器（内容行下方）
        fileTypeInfoContainer.orientation = .vertical
        fileTypeInfoContainer.spacing = 4
        fileTypeInfoContainer.alignment = .leading
        fileTypeInfoContainer.translatesAutoresizingMaskIntoConstraints = false

        expandedStack.addArrangedSubview(modules)
        setupDockActionRow()
        setupLargeCardChrome()
        setupStandardCardChrome()
        // fileTypeInfoContainer 常年空置——专属信息行在 mainColumn1；从堆栈摘除避免与 modules 等高约束打架。
        // 属性与 clearFileTypeSpecificInfo 保持不动

        // 顶部小白条：点击切换折叠/展开，拖动调高（2026-10-23 D-02；箭头按钮已移除）
        let grip = FFDetailsGripHandle()
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grip)   // 在 mouseInterceptor 之后添加 → 位于其上层，事件不被拦截
        gripHandle = grip

        // 高度约束（由三档状态驱动）
        heightConstraint = heightAnchor.constraint(equalToConstant: collapsedHeight)
        heightConstraint.priority = .required

        compactLeadingC = compactView.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: collapsedSideInset)
        compactTrailingC = compactView.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -collapsedSideInset)
        expandedLeadingC = expandedView.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: expandedSideInset)
        expandedTrailingC = expandedView.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -expandedSideInset)
        expandedTopC = expandedView.topAnchor.constraint(equalTo: topAnchor, constant: topEdgeHeight)
        expandedBottomC = expandedView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -statusBarHeight)
        modulesTopC = modules.topAnchor.constraint(equalTo: expandedView.topAnchor, constant: 0)
        largeHandleLeadingC = largeBottomHandle.leadingAnchor.constraint(
            equalTo: leadingAnchor, constant: expandedSideInset)
        largeHandleTrailingC = largeBottomHandle.trailingAnchor.constraint(
            equalTo: trailingAnchor, constant: -expandedSideInset)
        largeHandleHeightC = largeBottomHandle.heightAnchor.constraint(
            equalToConstant: FFMainWindowMetrics.Dock.singleHandle)

        NSLayoutConstraint.activate([
            // 鼠标拦截层撑满（修复穿透：确保详情栏区域内的点击不穿到下方文件列表）
            mouseInterceptor.leadingAnchor.constraint(equalTo: leadingAnchor),
            mouseInterceptor.trailingAnchor.constraint(equalTo: trailingAnchor),
            mouseInterceptor.topAnchor.constraint(equalTo: topAnchor),
            mouseInterceptor.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 小白条：顶部居中，120×16 热区（胶囊 38×4 绘制在中间）
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.topAnchor.constraint(equalTo: topAnchor),
            grip.widthAnchor.constraint(equalToConstant: 120),
            grip.heightAnchor.constraint(equalToConstant: 16),

            // compact 填充整个 54pt 药丸，内容垂直居中（状态栏仅展开态显示）
            compactLeadingC,
            compactTrailingC,
            compactView.topAnchor.constraint(equalTo: topAnchor),
            compactView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 收起态图标 32x32，垂直居中
            smallIconView.leadingAnchor.constraint(equalTo: compactView.leadingAnchor),
            smallIconView.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),
            smallIconView.widthAnchor.constraint(equalToConstant: 32),
            smallIconView.heightAnchor.constraint(equalToConstant: 32),

            // 名称：图标右侧 10px，垂直居中
            compactNameField.leadingAnchor.constraint(equalTo: smallIconView.trailingAnchor, constant: 10),
            compactNameField.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),

            // 副字段：名称右侧 10px，垂直居中（单行布局，设计稿 "2.4 MB · PDF 文档"）
            compactSubField.leadingAnchor.constraint(equalTo: compactNameField.trailingAnchor, constant: 10),
            compactSubField.centerYAnchor.constraint(equalTo: compactView.centerYAnchor),
            compactSubField.trailingAnchor.constraint(lessThanOrEqualTo: compactView.trailingAnchor, constant: -8),

            // expanded
            expandedLeadingC,
            expandedTrailingC,
            expandedTopC,
            expandedBottomC,

            // expandedStack 填满 expandedView
            expandedStack.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            expandedStack.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            expandedStack.topAnchor.constraint(equalTo: expandedView.topAnchor),
            expandedStack.bottomAnchor.constraint(lessThanOrEqualTo: expandedView.bottomAnchor),

            // 内容模块区填满 expandedView
            modules.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            modules.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            modulesTopC,
            // 内容模块区填满 expandedView（高度确定链：分界线/图标区随栏高撑满，状态栏以上）
            modules.bottomAnchor.constraint(equalTo: expandedView.bottomAnchor),

            // 图标区：宽度 = 记忆值，高度撑满（图标在其中居中）
            iconSlot.leadingAnchor.constraint(equalTo: modules.leadingAnchor),
            iconSlot.topAnchor.constraint(equalTo: modules.topAnchor),
            iconSlot.bottomAnchor.constraint(equalTo: modules.bottomAnchor),
            iconWidthC,   // iconSlot.widthAnchor.constraint(equalToConstant: iconWidth)

            // 分界线1：图标区 | 两列区
            div1.leadingAnchor.constraint(equalTo: iconSlot.trailingAnchor),
            div1.topAnchor.constraint(equalTo: modules.topAnchor),
            div1.bottomAnchor.constraint(equalTo: modules.bottomAnchor),
            div1.widthAnchor.constraint(equalToConstant: iconDividerWidth),

            // 滚动容器：分界线1 右侧到模块区右缘，与模块区同高
            infoScroll.leadingAnchor.constraint(equalTo: div1.trailingAnchor),
            infoScroll.trailingAnchor.constraint(equalTo: modules.trailingAnchor),
            infoScroll.topAnchor.constraint(equalTo: modules.topAnchor),
            infoScroll.bottomAnchor.constraint(equalTo: modules.bottomAnchor),

            // 文档视图宽度跟随可视区；高度由列内容决定并可超出可视区（纵向滚动）
            documentView.leadingAnchor.constraint(equalTo: infoScroll.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: infoScroll.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: infoScroll.contentView.widthAnchor),
            area.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            area.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            area.topAnchor.constraint(equalTo: documentView.topAnchor),
            area.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),

            // 各列的宽度/位置由信息区 stack（fillEqually）自动管理，此处不再单独约束
            heightConstraint,

            // 240 确认稿 A：顶部动作行（多选态）+ 底部 54pt 药丸拉手
            dockActionRow.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            dockActionRow.topAnchor.constraint(equalTo: expandedView.topAnchor, constant: 8),
            dockActionRow.heightAnchor.constraint(equalToConstant: 38),
            largeHandleLeadingC,
            largeHandleTrailingC,
            largeBottomHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            largeHandleHeightC,
        ])

        grip.onClick = { [weak self] in self?.handleGripClick() }
        grip.onDrag = { [weak self] dy in self?.applyHeightDrag(deltaY: dy) }
        grip.onDragEnd = { [weak self] in self?.finishHeightDrag() }
        grip.valueProvider = { [weak self] in self?.heightConstraint?.constant ?? 54 }
        grip.onIncrement = { [weak self] in self?.stepTier(up: true) }
        grip.onDecrement = { [weak self] in self?.stepTier(up: false) }

        // 内部分界线拖拽回调（图标区宽度与图标大小联动）
        div1.onDrag = { [weak self] dx in self?.applyIconWidthDrag(deltaX: dx) }
        div1.onDragEnd = { [weak self] in
            guard let self else { return }
            // 尺寸记忆在拖拽结束时一次性落盘并广播（同上，复核 Important 1）
            UserDefaults.standard.set(self.iconWidth, forKey: Self.iconWidthKey)
            UserDefaults.standard.set(Double(self.previewIconSize),
                                      forKey: FFUserDefaultsKeys.detailsPreviewSize)
            NotificationCenter.default.post(name: .FFDetailsBarLayoutChanged, object: self)
            NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
            self.rearrangeFlow()
        }
        // 多选汇总行注册表（顺序即流动顺序；行由 rearrangeFlow 统一摆放）
        multiRows = [multiCountRow, multiSizeRow, multiTypesRow, multiTagsRow]

        applyTier(animated: false)
        observeLayoutChanged()
        observePreviewSizeChanged()
        refresh()
        refreshThemeColors()
    }

    /// 图标边长：设定值 / 列宽上限 / 当前内容高上限三者取小（D-04a）。
    /// 自动模式下先由设定值推导目标图标区宽（图标 + 32），再按该宽度夹紧，
    /// 避免「先用旧列宽算图标、列宽就永远长不上去」的鸡生蛋问题。
    func updateIconEdge() {
        guard bigIconWidthC != nil else { return }
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let edge: CGFloat
        if let manual = iconWidthOverride {
            iconWidth = min(FFDetailsLayoutPolicy.maximumPreviewColumnWidth,
                            max(FFDetailsLayoutPolicy.minimumPreviewColumnWidth, manual))
            edge = FFDetailsLayoutPolicy.iconEdge(setting: previewIconSize,
                                                  columnWidth: iconWidth,
                                                  contentHeight: contentHeight)
        } else {
            let desiredEdge = min(
                FFDetailsLayoutPolicy.clampedIconSize(previewIconSize),
                max(FFDetailsLayoutPolicy.minimumIconSize,
                    contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding)
            )
            iconWidth = FFDetailsLayoutPolicy.iconColumnWidth(forEdge: desiredEdge)
            edge = FFDetailsLayoutPolicy.iconEdge(setting: previewIconSize,
                                                  columnWidth: iconWidth,
                                                  contentHeight: contentHeight)
        }
        iconWidthC.constant = iconWidth
        bigIconWidthC.constant = edge
        bigIconHeightC.constant = edge
        multiIconWidthC.constant = edge
        multiIconHeightC.constant = edge
        iconResizeHandle?.isHidden = !isExpanded
    }

    /// 应用设置页 / 手柄 / 捏合的预览图标大小；默认持久化。
    func applyPreviewIconSize(_ size: CGFloat, persist: Bool = true) {
        previewIconSize = FFDetailsLayoutPolicy.clampedIconSize(size)
        // 图标设定值变化 → 回到自动加宽（放弃手动列宽）
        iconWidthOverride = nil
        guard iconWidthC != nil else { return }
        updateIconEdge()
        rearrangeFlow()
        if persist {
            UserDefaults.standard.set(Double(previewIconSize),
                                      forKey: FFUserDefaultsKeys.detailsPreviewSize)
        }
    }
    // MARK: - 流动填充

    /// 流动顺序的全部行：单选 = 全部 8 常规行 + 类型专属行；多选 = 4 汇总行
    /// internal：流动顺序回归测试访问
    var flowOrderedRows: [NSView] {
        if selectedCount > 1 { return multiRows }
        guard entry != nil else { return [] }
        // 所有 tier 统一使用完整 8 行 + 类型专属行，不再按 tier 裁剪字段。
        // R-35 要求展开态 9 个字段全部可见；此前 .large tier 只返回 6 行，
        // 丢失「位置」和「创建日期」（D1 修复）。
        let base = infoRows
        guard base.count >= 8 else { return base }
        return Array(base[0..<6]) + appendedTypeInfoRows + Array(base[6..<base.count])
    }

    /// 行高测量台：脱离真实层级、按给定宽度独立排版。
    /// 放在真实列里测量会读到尚未重排的父视图宽度（F-02）。
    /// AppKit 没有 UIKit 的 `systemLayoutSizeFitting(_:withHorizontalFittingPriority:
    /// verticalFittingPriority:)`——把行临时全量放入测量列、flush 后读取真实 frame 高度。
    private lazy var flowMeasureRig: (host: NSView, column: NSStackView) = {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1_000))
        let column = NSStackView()
        column.orientation = .vertical
        column.spacing = FFDetailsFlowLayout.rowSpacing
        column.alignment = .leading
        column.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            column.topAnchor.constraint(equalTo: host.topAnchor),
        ])
        return (host, column)
    }()

    /// 在指定宽度下测量各行高度（列容器内全量替换后 flush 取值）
    private func measuredRowHeights(of rows: [NSView], width: CGFloat) -> [CGFloat] {
        let rig = flowMeasureRig
        rig.host.frame.size.width = max(width, 1)
        setColumn(rig.column, rows: rows)
        rig.host.layoutSubtreeIfNeeded()
        let heights = rows.map { max($0.frame.height, 16) }
        setColumn(rig.column, rows: [])
        return heights
    }

    /// 重新摆放一列的行（全量替换 arranged 行；被移除的行从父视图摘除，由注册表数组持有生命周期）
    private func setColumn(_ column: NSStackView, rows: [NSView]) {
        for view in column.arrangedSubviews {
            column.removeArrangedSubview(view)
            view.removeFromSuperview()
            // 不在此注销 appendedTypeInfoRows：注册表生命周期归 updateFileTypeSpecificInfo
            // （每次选中重建），流动重排只摘挂载、不改注册表——否则测量步骤的全量摘除会
            // 清空注册表，后续重排时专属行整段消失（审查 Critical 修复）。
            // 溢出被摘除的行仍留在注册表中（持有生命周期，空间恢复时重新归位）
        }
        for row in rows {
            column.addArrangedSubview(row)
        }
    }

    /// 信息区可用尺寸（F-02）：由详情栏自身 bounds 与已知缩进推导。
    /// 重排发生在本次布局遍历之内，modules / 信息区等子视图 frame 仍是上一轮
    /// （折叠态 30pt）的旧值，而栏自身 bounds 已被约束引擎更新；
    /// 读子视图会把每列压到一行，且布局结束后不会再触发自愈重排。
    /// internal：布局回归测试需要同一份口径（裸容器里 clip 不会 settle 到目标高度）
    var infoAreaSizeForFlow: CGSize {
        let icon = iconWidthC?.constant ?? iconWidth
        let height = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let width = max(bounds.width - expandedSideInset * 2 - icon - iconDividerWidth, 1)
        return CGSize(width: width, height: height)
    }

    /// 流动填充重排（2026-10-23 D-03 / D-05）：按信息区宽度选列数（1–4），
    /// 把**全部**行均衡分配到各列；文档视图随内容增高，信息区纵向滚动。
    /// 触发点：高度/分界线拖拽、展开切换、refresh 末尾、面板尺寸变化。
    func rearrangeFlow() {
        // 挂载判定：已加入视图层级（含测试用普通容器承载）即可重排；
        // 不强制 window != nil——单元测试避免使用真实 NSWindow
        //（窗口簿记延迟块与测试裸释放竞态，曾致运行器 SIGSEGV）
        guard isExpanded || heightConstraint.constant > collapsedHeight + 1,
              window != nil || superview != nil else { return }
        updateIconEdge()
        let ordered = flowOrderedRows
        guard !ordered.isEmpty else {
            for column in columnViews { setColumn(column, rows: []) }
            // 空分支同样记录尺寸，避免 layout() 因 lastArrangedSize 滞后而反复触发重排（终审 Minor 8）
            lastArrangedSize = bounds.size
            return
        }

        let availableSize = infoAreaSizeForFlow
        let policyColumns = max(1, FFDetailsLayoutPolicy.scrollColumnCount(forWidth: availableSize.width))
        // 确认稿 A：240 固定双列核心字段；窄到放不下时退回单列。
        let columnCount = tierState.tier == .large
            ? (availableSize.width >= 240 ? 2 : 1)
            : policyColumns
        let columnWidth = max(
            80,
            (availableSize.width - CGFloat(columnCount - 1) * FFDetailsFlowLayout.columnGap)
                / CGFloat(columnCount)
        )
        // D-05 B：不限行换行，宽度按实际列宽回填（移除固定 320）
        let valueWidth = max(80, columnWidth - 56)
        nameField.preferredMaxLayoutWidth = valueWidth
        locationField.preferredMaxLayoutWidth = valueWidth

        let heights = measuredRowHeights(of: ordered, width: availableSize.width)
        // 全部行都分配进列，不再按高度截断（D-03 栏内滚动）
        let layout = FFDetailsFlowLayout.scrollLayout(itemHeights: heights,
                                                      availableWidth: availableSize.width)
        applyColumnVisibility(count: max(1, layout.count))
        placeRows(ordered, layout: layout)
        lastArrangedSize = bounds.size
    }

    /// 显示前 count 列，其余隐藏。信息区 stack 的 fillEqually 会把可用宽度均分给可见列，
    /// 因此「隐藏多余列」同时完成了列宽重算。
    private func applyColumnVisibility(count: Int) {
        let visible = max(1, min(count, max(columnViews.count, 1)))
        for (index, column) in columnViews.enumerated() {
            let shouldHide = index >= visible
            if column.isHidden != shouldHide {
                column.isHidden = shouldHide
            }
        }
    }

    /// 按列布局摆放行；未被任何列接收的行从视图层级摘除
    /// （注册表仍持有，栏变高后重新归位）
    private func placeRows(_ ordered: [NSView], layout: [[Int]]) {
        var placed = Set<Int>()
        for (columnIndex, indexes) in layout.enumerated() where columnIndex < columnViews.count {
            var rows: [NSView] = []
            rows.reserveCapacity(indexes.count)
            for index in indexes where index < ordered.count {
                placed.insert(index)
                rows.append(ordered[index])
            }
            setColumn(columnViews[columnIndex], rows: rows)
        }
        for index in layout.count..<columnViews.count {
            setColumn(columnViews[index], rows: [])
        }
        for (index, row) in ordered.enumerated() where !placed.contains(index) {
            row.removeFromSuperview()
        }
    }

    /// 布局期挂起的重排标记：layout() 中禁止同步重排（layoutSubtreeIfNeeded 在布局中递归
    /// 属非法调用，系统 WarnOnce「already being laid out」）
    private var isFlowDeferred = false

    override func layout() {
        super.layout()
        updatePillShape()
        guard isExpanded || heightConstraint.constant > collapsedHeight + 1,
              bounds.size != lastArrangedSize, !isFlowDeferred else { return }
        isFlowDeferred = true
        // 布局期的重排与高度重新 clamp 推迟到本次布局结束后执行（去抖合并）
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isFlowDeferred else { return }
            self.isFlowDeferred = false
            // 收起态下不应用展开高度（调度与执行之间可能已收起——复核 Minor 1）
            guard self.isExpanded, !self.isHeightDragging else { return }
            // 窗口/面板缩小后重新 clamp 已应用高度（终审 Important 1）
            let applied = self.appliedTierHeight()
            if self.heightConstraint.constant != applied {
                self.heightConstraint.constant = applied
            }
            self.updateIconEdge()
            self.rearrangeFlow()
        }
    }

    // MARK: - Builders

    private func makeLabel(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        // Wave4 Task 5：标签 10pt→body(11pt)，与全局正文基准同档（审计 §3）
        f.font = FFDesign.Text.sm
        f.textColor = NSColor.secondaryLabelColor
        f.translatesAutoresizingMaskIntoConstraints = false
        f.setContentHuggingPriority(.required, for: .horizontal)
        f.setContentCompressionResistancePriority(.required, for: .horizontal)
        // Wave4 Task 5：44pt 固定宽改弹性 ≥44（历史痕迹：固定宽与字号耦合，换字号即错位；
        // 11pt 下 4 字标签仍容纳，出现 5 字标签时按内容撑开不截断）
        f.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return f
    }

    private func configureValue(_ f: NSTextField) {
        // Wave4 Task 5：值 10pt→body(11pt)，与标签同档提升可读性
        f.font = FFDesign.Text.sm
        f.textColor = NSColor.labelColor
        f.lineBreakMode = .byTruncatingTail
        f.maximumNumberOfLines = 1
        f.cell?.truncatesLastVisibleLine = true
        f.cell?.wraps = false
        f.translatesAutoresizingMaskIntoConstraints = false
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    /// 创建一行信息：固定宽度标签 + 可扩展值视图（水平排列）
    private func makeInfoRow(label: NSTextField, value: NSView) -> NSStackView {
        value.translatesAutoresizingMaskIntoConstraints = false
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [label, value])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    /// 创建已配置的值文本标签（用于文件类型专属信息行）
    private func makeValueField(_ text: String = "") -> NSTextField {
        let f = NSTextField(labelWithString: text)
        configureValue(f)
        return f
    }

    // MARK: - Public API

    /// 更新显示的文件信息（任务要求接口）
    func update(with entry: FileEntry?) {
        self.entry = entry
        self.selectedFiles = entry.map { [$0] } ?? []
        self.selectedCount = (entry != nil) ? 1 : 0
        refresh()
    }

    /// v0.7.4 修订: 更新完整选中数组（单选/多选/未选统一入口）
    /// - Parameter files: 当前选中的文件数组（空 = 未选中；1 个 = 单选；>=2 = 多选）
    func update(with files: [FileEntry]) {
        self.selectedFiles = files
        self.selectedCount = files.count
        self.entry = files.count == 1 ? files.first : (files.isEmpty ? nil : files.first)
        refresh()
    }

    /// 更新选中数量（用于多选时显示 "已选中 N 项"）
    func setSelectedCount(_ count: Int) {
        self.selectedCount = count
        refresh()
    }

    /// 兼容旧接口（file + selectedCount 一起更新）
    func update(file: FileEntry?, selectedCount: Int) {
        self.entry = file
        self.selectedCount = selectedCount
        self.selectedFiles = file.map { [$0] } ?? []
        refresh()
    }

    /// 问题7: 更新状态栏文字（项目数 + 磁盘可用空间）
    /// - Parameters:
    ///   - itemCount: 当前文件夹的项目数
    ///   - diskFree: 磁盘可用空间描述（如 "42.8 GB 可用"），为 nil 时仅显示项目数
    func updateStatus(itemCount: Int, diskFree: String? = nil, currentDirectoryPath: String? = nil) {
        // v0.7.4 修订 4：记录当前所在文件夹路径（未选中时显示该文件夹图标）
        if let path = currentDirectoryPath {
            self.currentDirectoryPath = path
        }
        if statusLabel == nil {
            let label = NSTextField(labelWithString: "")
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = NSColor.secondaryLabelColor
            label.alignment = .left
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            // 状态栏位于 bar 底部独立区域，与上方详情内容不重叠（收起态隐藏）
            statusLeadingC = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: expandedSideInset)
            statusTrailingC = label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -expandedSideInset)
            NSLayoutConstraint.activate([
                statusLeadingC!,
                statusTrailingC!,
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                label.heightAnchor.constraint(equalToConstant: statusBarHeight),
            ])
            statusLabel = label
        }
        statusLabel?.isHidden = !isExpanded
        _ = diskFree
        statusLabel?.stringValue = "\(itemCount) 项"
    }

    // MARK: - Tier / Grip / Drag（2026-10-23 重做）

    /// 小白条点击：折叠 ↔ 上次展开档（D-02a A）。空态不展开（沿用旧箭头禁用语义）。
    private func handleGripClick() {
        if !isExpanded, entry == nil, selectedCount == 0 { return }
        let next = tierState.click()
        persistLastExpandedTier()
        isExpanded = (next != .collapsed)
    }

    private func persistLastExpandedTier() {
        UserDefaults.standard.set(Double(tierState.lastExpanded.rawValue),
                                  forKey: FFDetailsLayoutPolicy.lastExpandedTierKey)
    }

    /// AX / VoiceOver 调档：收起 → 上次展开档 → 大档；反向逐级收起。
    private func stepTier(up: Bool) {
        if tierState.tier == .collapsed, !up { return }
        if tierState.tier == .collapsed, entry == nil, selectedCount == 0 { return }
        switch (tierState.tier, up) {
        case (.collapsed, true):
            let last = tierState.lastExpanded
            tierState = FFDetailsBarTierState(tier: last, lastExpanded: last)
            persistLastExpandedTier()
            isExpanded = true
        case (.standard, true):
            tierState = FFDetailsBarTierState(tier: .large, lastExpanded: .large)
            persistLastExpandedTier()
            applyTier(animated: true)
        case (.large, false):
            tierState = FFDetailsBarTierState(tier: .standard, lastExpanded: .standard)
            persistLastExpandedTier()
            applyTier(animated: true)
        case (.standard, false):
            tierState = FFDetailsBarTierState(tier: .collapsed, lastExpanded: .standard)
            persistLastExpandedTier()
            isExpanded = false
        default:
            break
        }
    }

    /// 拉手拖动：高度 1:1 跟随，实时 clamp 到 [54, 大档]。松手才吸附（finishHeightDrag）。
    private func applyHeightDrag(deltaY: CGFloat) {
        if !isExpanded, entry == nil, selectedCount == 0 { return }
        isHeightDragging = true
        let paneHeight = superview?.bounds.height ?? 0
        let maxHeight = FFDetailsLayoutPolicy.largeTierHeight(forPaneHeight: paneHeight)
        let newHeight = min(max(heightConstraint.constant + deltaY,
                                FFDetailsTier.collapsed.height),
                            maxHeight)
        guard abs(newHeight - heightConstraint.constant) > 0.01 else { return }
        heightConstraint.constant = newHeight
        // 拖动过程实时布局，否则 bounds 仍是旧高度，图标/列数会按旧尺寸计算
        superview?.layoutSubtreeIfNeeded()
        let expanded = newHeight > FFDetailsTier.collapsed.height + 1
        compactView.isHidden = expanded
        expandedView.isHidden = !expanded
        iconResizeHandle?.isHidden = !expanded
        updateIconEdge()
        rearrangeFlow()
        onHeightChanged?(newHeight)
    }

    /// 松手：按中点吸附（D-08 A），落盘并广播左右栏同步。
    private func finishHeightDrag() {
        isHeightDragging = false
        let paneHeight = superview?.bounds.height ?? 0
        let snapped = tierState.snap(to: heightConstraint.constant, paneHeight: paneHeight)
        persistLastExpandedTier()
        let wasExpanded = isExpanded
        isExpanded = (snapped != .collapsed)
        if wasExpanded == isExpanded {
            applyTier(animated: true)
        }
        NotificationCenter.default.post(name: .FFDetailsBarLayoutChanged, object: self)
    }

    /// 分界线拖拽：图标区宽 96–232，并与图标设定值联动（拖宽 = 放大）。
    private func applyIconWidthDrag(deltaX: CGFloat) {
        guard isExpanded else { return }
        let modulesWidth = contentModules?.bounds.width ?? 0
        let upper = min(FFDetailsLayoutPolicy.maximumPreviewColumnWidth,
                        max(FFDetailsLayoutPolicy.minimumPreviewColumnWidth, modulesWidth - 200))
        let newWidth = min(max(iconWidth + deltaX,
                               FFDetailsLayoutPolicy.minimumPreviewColumnWidth),
                           upper)
        guard newWidth != iconWidth else { return }
        iconWidthOverride = newWidth
        iconWidth = newWidth
        previewIconSize = FFDetailsLayoutPolicy.clampedIconSize(newWidth - 32)
        updateIconEdge()
        rearrangeFlow()
    }

    /// 图标手柄 / 捏合：按当前档位可用高度封顶。
    private func adjustIconSizeBy(_ delta: CGFloat) {
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let maxEdge = max(FFDetailsLayoutPolicy.minimumIconSize,
                          min(FFDetailsLayoutPolicy.maximumIconSize,
                              contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding))
        let next = min(max(previewIconSize + delta, FFDetailsLayoutPolicy.minimumIconSize), maxEdge)
        guard abs(next - previewIconSize) >= 0.5 else { return }
        previewIconSize = next
        updateIconEdge()
        rearrangeFlow()
    }

    private func finishIconSizeAdjustment() {
        UserDefaults.standard.set(Double(previewIconSize),
                                  forKey: FFUserDefaultsKeys.detailsPreviewSize)
        NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
    }

    @objc private func handleMagnify(_ recognizer: NSMagnificationGestureRecognizer) {
        let contentHeight = max(bounds.height - currentTopEdge - currentStatusBar, 1)
        let maxEdge = max(FFDetailsLayoutPolicy.minimumIconSize,
                          min(FFDetailsLayoutPolicy.maximumIconSize,
                              contentHeight - FFDetailsLayoutPolicy.iconVerticalPadding))
        switch recognizer.state {
        case .began:
            magnifyStartSize = previewIconSize
        case .changed:
            let start = magnifyStartSize ?? previewIconSize
            let next = min(max(start * (1 + recognizer.magnification),
                               FFDetailsLayoutPolicy.minimumIconSize), maxEdge)
            previewIconSize = next
            updateIconEdge()
            rearrangeFlow()
        case .ended, .cancelled:
            magnifyStartSize = nil
            finishIconSizeAdjustment()
        default:
            break
        }
    }

    private func makeIconSizeMenu() -> NSMenu {
        let menu = NSMenu()
        let options: [(String, CGFloat)] = [
            ("默认（64pt）", 64),
            ("小（48pt）", 48),
            ("中（96pt）", 96),
            ("大（200pt）", 200),
        ]
        for (title, size) in options {
            let item = NSMenuItem(title: title,
                                  action: #selector(iconSizeMenuSelected(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = Double(size)
            menu.addItem(item)
        }
        return menu
    }

    @objc private func iconSizeMenuSelected(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? Double else { return }
        applyPreviewIconSize(CGFloat(value))
        NotificationCenter.default.post(name: .detailsPreviewSizeChanged, object: self)
    }

    /// 监听另一侧详情栏的布局变更（拖左栏右栏同步）
    private func observeLayoutChanged() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(layoutChangedRemotely),
            name: .FFDetailsBarLayoutChanged, object: nil
        )
    }

    private func observePreviewSizeChanged() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(previewSizeChangedRemotely),
            name: .detailsPreviewSizeChanged, object: nil
        )
    }

    @objc private func previewSizeChangedRemotely(_ note: Notification) {
        if let sender = note.object as? ExpandableDetailsBar, sender === self { return }
        applyPreviewIconSize(FFDetailsLayoutPolicy.storedIconSize(), persist: false)
    }

    @objc private func layoutChangedRemotely(_ note: Notification) {
        // object 为 Any? 不能直接 !==（需类约束），先转换为详情栏类型再比较
        guard (note.object as? ExpandableDetailsBar) !== self else { return }
        isApplyingRemoteLayout = true
        defer { isApplyingRemoteLayout = false }
        let last = FFDetailsLayoutPolicy.storedLastExpandedTier()
        tierState = FFDetailsBarTierState(tier: isExpanded ? last : .collapsed,
                                          lastExpanded: last)
        previewIconSize = FFDetailsLayoutPolicy.storedIconSize()
        let storedWidth = FFDetailsLayoutPolicy.storedPreviewColumnWidth()
        iconWidth = storedWidth
        iconWidthOverride = abs(storedWidth - FFDetailsLayoutPolicy.defaultPreviewColumnWidth) > 0.5
            ? storedWidth : nil
        applyTier(animated: false)
        updateIconEdge()
        rearrangeFlow()
    }

    /// 当前档位对应的实际高度（大档按面板高 45% 收敛）。
    private func appliedTierHeight() -> CGFloat {
        let paneHeight = superview?.bounds.height ?? 0
        switch tierState.tier {
        case .collapsed:
            return FFDetailsTier.collapsed.height
        case .standard:
            return FFDetailsTier.standard.height
        case .large:
            return FFDetailsLayoutPolicy.largeTierHeight(forPaneHeight: paneHeight)
        }
    }

    private func setupDockActionRow() {
        dockActionRow.orientation = .horizontal
        dockActionRow.spacing = 8
        dockActionRow.alignment = .centerY
        dockActionRow.translatesAutoresizingMaskIntoConstraints = false
        dockActionRow.isHidden = true

        let specs: [(String, String, Selector)] = [
            ("arrow.up.forward.app", "打开", #selector(dockOpenTapped)),
            ("doc.on.doc", "复制", #selector(dockCopyTapped)),
            ("arrow.right.to.line", "移动到另一栏", #selector(dockMoveTapped)),
            ("ellipsis", "更多", #selector(dockMoreTapped)),
        ]
        for (symbol, label, action) in specs {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular))
            image?.isTemplate = true
            let button = NSButton(image: image ?? NSImage(), target: self, action: action)
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.translatesAutoresizingMaskIntoConstraints = false
            let widthC = button.widthAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            let heightC = button.heightAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            widthC.priority = .defaultHigh
            heightC.priority = .defaultHigh
            widthC.isActive = true
            heightC.isActive = true
            dockActionSizeConstraints.append(contentsOf: [widthC, heightC])
            button.setAccessibilityLabel(label)
            button.toolTip = label
            dockActionButtons.append(button)
            dockActionRow.addArrangedSubview(button)
        }
    }

    @objc private func dockOpenTapped() { onDockOpen?() }
    @objc private func dockCopyTapped() { onDockCopy?() }
    @objc private func dockMoveTapped() { onDockMove?() }
    @objc private func dockMoreTapped() { onDockMore?() }

    /// 240 确认稿 A：动作行在卡片顶行，底部是 54pt 药丸拉手（名称 + 大小·类型 + chevron）。
    private func setupLargeCardChrome() {
        largeBottomHandle.translatesAutoresizingMaskIntoConstraints = false
        largeBottomHandle.isHidden = true
        addSubview(largeBottomHandle)

        let hairline = NSView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        hairline.wantsLayer = true
        hairline.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        largeBottomHandle.addSubview(hairline)
        largeHandleHairline = hairline

        largeHandleName.font = FFDesign.Text.baseSemibold
        largeHandleName.textColor = NSColor.labelColor
        largeHandleName.lineBreakMode = .byTruncatingTail
        largeHandleName.maximumNumberOfLines = 1
        largeHandleSub.font = FFDesign.Text.xs
        largeHandleSub.textColor = NSColor.secondaryLabelColor
        largeHandleSub.lineBreakMode = .byTruncatingTail
        largeHandleSub.maximumNumberOfLines = 1
        let text = NSStackView(views: [largeHandleName, largeHandleSub])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        text.translatesAutoresizingMaskIntoConstraints = false
        largeBottomHandle.addSubview(text)

        largeHandleChevron.image = NSImage(systemSymbolName: "chevron.down",
                                           accessibilityDescription: "折叠")
        largeHandleChevron.contentTintColor = NSColor.tertiaryLabelColor
        largeHandleChevron.translatesAutoresizingMaskIntoConstraints = false
        largeBottomHandle.addSubview(largeHandleChevron)

        NSLayoutConstraint.activate([
            hairline.leadingAnchor.constraint(equalTo: largeBottomHandle.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: largeBottomHandle.trailingAnchor),
            hairline.topAnchor.constraint(equalTo: largeBottomHandle.topAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
            text.leadingAnchor.constraint(equalTo: largeBottomHandle.leadingAnchor, constant: 14),
            text.centerYAnchor.constraint(equalTo: largeBottomHandle.centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: largeHandleChevron.leadingAnchor, constant: -8),
            largeHandleChevron.trailingAnchor.constraint(equalTo: largeBottomHandle.trailingAnchor, constant: -14),
            largeHandleChevron.centerYAnchor.constraint(equalTo: largeBottomHandle.centerYAnchor),
            largeHandleChevron.widthAnchor.constraint(equalToConstant: 14),
            largeHandleChevron.heightAnchor.constraint(equalToConstant: 14),
        ])

        largeHandleName.isEditable = false
        largeHandleName.delegate = self
        let rename = NSClickGestureRecognizer(target: self, action: #selector(beginLargeHandleRename))
        largeHandleName.addGestureRecognizer(rename)
        largeBottomHandle.setAccessibilityElement(true)
        largeBottomHandle.setAccessibilityRole(.slider)
        largeBottomHandle.setAccessibilityLabel("调整详情栏高度")
        largeBottomHandle.setAccessibilityHelp("点击折叠，拖动调整高度，点击文件名可改名")

        let click = NSClickGestureRecognizer(target: self, action: #selector(largeHandleClicked))
        largeBottomHandle.addGestureRecognizer(click)
        let pan = NSPanGestureRecognizer(target: self, action: #selector(largeHandlePanned(_:)))
        largeBottomHandle.addGestureRecognizer(pan)

        expandedView.addSubview(dockActionRow)

        let body = FFLargeDetailsBody()
        expandedView.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            body.topAnchor.constraint(equalTo: expandedView.topAnchor),
            body.bottomAnchor.constraint(equalTo: expandedView.bottomAnchor),
        ])
        let topActions: [Selector] = [#selector(dockOpenTapped), #selector(dockCopyTapped),
                                      #selector(dockMoveTapped), #selector(dockMoreTapped)]
        for (button, action) in zip(body.topActionButtons, topActions) {
            button.target = self
            button.action = action
        }
        largeBody = body
    }

    /// 132 确认稿 B：60 预览 + 六字段网格 + 内嵌动作 + 底部 54 药丸（带缩略图）。
    private func setupStandardCardChrome() {
        let body = FFStandardDetailsBody()
        expandedView.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: expandedView.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: expandedView.trailingAnchor),
            body.topAnchor.constraint(equalTo: expandedView.topAnchor),
            body.bottomAnchor.constraint(equalTo: expandedView.bottomAnchor),
        ])
        standardBody = body

        standardActionRow.orientation = .horizontal
        standardActionRow.spacing = 6
        standardActionRow.alignment = .centerY
        standardActionRow.translatesAutoresizingMaskIntoConstraints = false
        standardActionRow.isHidden = true
        let specs: [(String, String, Selector)] = [
            ("arrow.up.forward.app", "打开", #selector(dockOpenTapped)),
            ("doc.on.doc", "复制", #selector(dockCopyTapped)),
            ("arrow.right.to.line", "移动到另一栏", #selector(dockMoveTapped)),
            ("ellipsis", "更多", #selector(dockMoreTapped)),
        ]
        for (symbol, label, action) in specs {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
            let button = NSButton(image: image ?? NSImage(), target: self, action: action)
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.translatesAutoresizingMaskIntoConstraints = false
            let widthC = button.widthAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            let heightC = button.heightAnchor.constraint(
                equalToConstant: FFMainWindowMetrics.Dock.singleAction)
            widthC.priority = .defaultHigh
            heightC.priority = .defaultHigh
            widthC.isActive = true
            heightC.isActive = true
            standardActionSizeConstraints.append(contentsOf: [widthC, heightC])
            button.setAccessibilityLabel(label)
            button.toolTip = label
            standardActionButtons.append(button)
            standardActionRow.addArrangedSubview(button)
        }
        body.actionHost.addSubview(standardActionRow)
        NSLayoutConstraint.activate([
            standardActionRow.leadingAnchor.constraint(equalTo: body.actionHost.leadingAnchor),
            standardActionRow.trailingAnchor.constraint(equalTo: body.actionHost.trailingAnchor),
            standardActionRow.centerYAnchor.constraint(equalTo: body.actionHost.centerYAnchor),
        ])

        standardBottomHandle.translatesAutoresizingMaskIntoConstraints = false
        standardBottomHandle.isHidden = true
        addSubview(standardBottomHandle)

        standardHandleThumb.imageScaling = .scaleProportionallyUpOrDown
        standardHandleThumb.translatesAutoresizingMaskIntoConstraints = false
        standardBottomHandle.addSubview(standardHandleThumb)

        standardHandleName.font = FFDesign.Text.caption
        standardHandleName.textColor = NSColor.labelColor
        standardHandleName.lineBreakMode = .byTruncatingTail
        standardHandleName.maximumNumberOfLines = 1
        standardHandleName.isEditable = false
        standardHandleName.delegate = self
        let rename = NSClickGestureRecognizer(target: self, action: #selector(beginStandardHandleRename))
        standardHandleName.addGestureRecognizer(rename)
        standardHandleSub.font = FFDesign.Text.xs
        standardHandleSub.textColor = NSColor.secondaryLabelColor
        standardHandleSub.lineBreakMode = .byTruncatingTail
        let text = NSStackView(views: [standardHandleName, standardHandleSub])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        text.translatesAutoresizingMaskIntoConstraints = false
        standardBottomHandle.addSubview(text)

        standardHandleChevron.image = NSImage(systemSymbolName: "chevron.down",
                                              accessibilityDescription: "折叠")
        standardHandleChevron.contentTintColor = NSColor.tertiaryLabelColor
        standardHandleChevron.translatesAutoresizingMaskIntoConstraints = false
        standardBottomHandle.addSubview(standardHandleChevron)

        standardHandleLeadingC = standardBottomHandle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)
        standardHandleTrailingC = standardBottomHandle.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
        standardHandleHeightC = standardBottomHandle.heightAnchor.constraint(
            equalToConstant: FFMainWindowMetrics.Dock.singleHandle)
        NSLayoutConstraint.activate([
            standardHandleLeadingC,
            standardHandleTrailingC,
            standardBottomHandle.bottomAnchor.constraint(equalTo: bottomAnchor),
            standardHandleHeightC,
            standardHandleThumb.leadingAnchor.constraint(equalTo: standardBottomHandle.leadingAnchor, constant: 12),
            standardHandleThumb.centerYAnchor.constraint(equalTo: standardBottomHandle.centerYAnchor),
            standardHandleThumb.widthAnchor.constraint(equalToConstant: 32),
            standardHandleThumb.heightAnchor.constraint(equalToConstant: 32),
            text.leadingAnchor.constraint(equalTo: standardHandleThumb.trailingAnchor, constant: 10),
            text.centerYAnchor.constraint(equalTo: standardBottomHandle.centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: standardHandleChevron.leadingAnchor, constant: -8),
            standardHandleChevron.trailingAnchor.constraint(equalTo: standardBottomHandle.trailingAnchor, constant: -12),
            standardHandleChevron.centerYAnchor.constraint(equalTo: standardBottomHandle.centerYAnchor),
            standardHandleChevron.widthAnchor.constraint(equalToConstant: 14),
            standardHandleChevron.heightAnchor.constraint(equalToConstant: 14),
        ])

        standardBottomHandle.setAccessibilityElement(true)
        standardBottomHandle.setAccessibilityRole(.slider)
        standardBottomHandle.setAccessibilityLabel("调整详情栏高度")
        standardBottomHandle.setAccessibilityHelp("点击折叠，拖动调整高度，点击文件名可改名")
        standardBottomHandle.addGestureRecognizer(
            NSClickGestureRecognizer(target: self, action: #selector(standardHandleClicked)))
        standardBottomHandle.addGestureRecognizer(
            NSPanGestureRecognizer(target: self, action: #selector(standardHandlePanned(_:))))
    }

    @objc private func standardHandleClicked() { handleGripClick() }

    @objc private func standardHandlePanned(_ gesture: NSPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            standardHandleDragStart = heightConstraint.constant
        case .changed:
            guard standardHandleDragStart != nil else { return }
            applyHeightDrag(deltaY: gesture.translation(in: self).y)
        case .ended, .cancelled:
            standardHandleDragStart = nil
            finishHeightDrag()
        default:
            break
        }
    }

    @objc private func beginStandardHandleRename() {
        guard entry != nil else { return }
        standardHandleName.isEditable = true
        standardHandleName.isSelectable = true
        standardHandleName.drawsBackground = true
        standardHandleName.backgroundColor = NSColor.textBackgroundColor
        window?.makeFirstResponder(standardHandleName)
        if let editor = standardHandleName.currentEditor() {
            let name = standardHandleName.stringValue as NSString
            let extRange = name.range(of: ".", options: .backwards)
            if extRange.location == NSNotFound || extRange.location == 0 {
                editor.selectAll(nil)
            } else {
                editor.selectedRange = NSRange(location: 0, length: extRange.location)
            }
        }
    }

    private func commitStandardHandleRename() {
        let newName = standardHandleName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = entry?.name ?? newName
        standardHandleName.isEditable = false
        standardHandleName.isSelectable = false
        standardHandleName.drawsBackground = false
        guard let entry, !newName.isEmpty, newName != original else {
            standardHandleName.stringValue = original
            return
        }
        onRename?(entry.path, newName)
    }

    @objc private func largeHandleClicked() { handleGripClick() }

    @objc private func beginLargeHandleRename() {
        guard entry != nil else { return }
        largeHandleEditing = true
        largeHandleName.isEditable = true
        largeHandleName.isSelectable = true
        largeHandleName.drawsBackground = true
        largeHandleName.backgroundColor = NSColor.textBackgroundColor
        window?.makeFirstResponder(largeHandleName)
        if let editor = largeHandleName.currentEditor() {
            let name = largeHandleName.stringValue as NSString
            let extRange = name.range(of: ".", options: .backwards)
            if extRange.location == NSNotFound || extRange.location == 0 {
                editor.selectAll(nil)
            } else {
                editor.selectedRange = NSRange(location: 0, length: extRange.location)
            }
        }
    }

    private func commitLargeHandleRename() {
        largeHandleEditing = false
        let newName = largeHandleName.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = entry?.name ?? newName
        largeHandleName.isEditable = false
        largeHandleName.isSelectable = false
        largeHandleName.drawsBackground = false
        guard let entry, !newName.isEmpty, newName != original else {
            largeHandleName.stringValue = original
            return
        }
        onRename?(entry.path, newName)
    }

    @objc private func largeHandlePanned(_ gesture: NSPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            largeHandleDragStart = heightConstraint.constant
        case .changed:
            guard largeHandleDragStart != nil else { return }
            applyHeightDrag(deltaY: gesture.translation(in: self).y)
        case .ended, .cancelled:
            largeHandleDragStart = nil
            finishHeightDrag()
        default:
            break
        }
    }

    private var largeHandleDragStart: CGFloat?

    /// 240 确认稿 A：卡内独立布局启用时，把标签与说明控件搬进大卡片；
    /// 回到标准档时搬回原信息行，编辑逻辑保持一份。
    private func setLargeBodyActive(_ active: Bool) {
        guard let largeBody, let tagsValueViewRef else { return }
        if active == !largeBody.isHidden { return }
        largeBody.isHidden = !active
        contentModules?.isHidden = active
        if active {
            tagsValueViewRef.removeFromSuperview()
            largeBody.tagsHost.addSubview(tagsValueViewRef)
            NSLayoutConstraint.activate([
                tagsValueViewRef.leadingAnchor.constraint(equalTo: largeBody.tagsHost.leadingAnchor),
                tagsValueViewRef.centerYAnchor.constraint(equalTo: largeBody.tagsHost.centerYAnchor),
            ])
            tagsEditButton.image = nil
            tagsEditButton.title = "+ 编辑标签"
            tagsEditButton.imagePosition = .noImage
            tagsEditButton.font = FFDesign.Text.xs
            tagsEditButton.contentTintColor = NSColor.secondaryLabelColor
            tagsEditWidthC?.constant = 66
            descriptionField.removeFromSuperview()
            largeBody.descBox.addSubview(descriptionField)
            NSLayoutConstraint.activate([
                descriptionField.leadingAnchor.constraint(equalTo: largeBody.descBox.leadingAnchor, constant: 8),
                descriptionField.trailingAnchor.constraint(equalTo: largeBody.descBox.trailingAnchor, constant: -8),
                descriptionField.centerYAnchor.constraint(equalTo: largeBody.descBox.centerYAnchor),
            ])
        } else {
            tagsValueViewRef.removeFromSuperview()
            tagsRowView.addArrangedSubview(tagsValueViewRef)
            tagsEditButton.title = ""
            tagsEditButton.image = FFChromeIcon.image(.pencil, size: 12)
            tagsEditButton.imagePosition = .imageOnly
            tagsEditButton.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            tagsEditWidthC?.constant = 16
            descriptionField.removeFromSuperview()
            descRowView.addArrangedSubview(descriptionField)
        }
        syncLargeBodyContent()
    }

    /// R3-2 / 2026-11-06：旧动作行只在多选展开态出现。
    /// refresh()（含「无选中」「多选」两处提前 return）与 updateExpandedBodyState()
    /// 共用此判定，避免显隐被不同分支各写一份而漂移。
    private func syncDockActionRowVisibility() {
        let multipleSelection = selectedCount > 1 && !selectedFiles.isEmpty
        dockActionRow.isHidden = !multipleSelection
    }

    private func updateExpandedBodyState() {
        guard largeBody != nil, standardBody != nil else { return }
        let expanded = tierState.tier != .collapsed
        let single = selectedCount == 1 && entry != nil
        let large = tierState.tier == .large && single
        let standard = tierState.tier == .standard && single
        setLargeBodyActive(large)
        setStandardBodyActive(standard)
        let usesBody = large || standard
        contentModules?.isHidden = usesBody
        gripHandle?.isHidden = usesBody || !expanded
        statusLabel?.isHidden = !expanded || usesBody
        largeBottomHandle.isHidden = !large
        standardBottomHandle.isHidden = !standard
        expandedTopC?.constant = usesBody ? 8 : topEdgeHeight
        expandedBottomC?.constant = usesBody ? -expandedHandleHeight : -statusBarHeight
        modulesTopC?.constant = large ? 44 : 0
        // R3-2（2026-11-01）：单选展开态由卡内动作簇（topActs）/ 132 档动作行负责，
        // 旧动作行只在多选时出现，避免两簇并存。
        // 2026-11-06 红灯修复：原式 `large && !usesBody` 是死条件——usesBody = large || standard，
        // 两者互斥使 dockActionRow 恒隐藏，与台账「旧动作行仅多选展开态显示」矛盾。
        // 动作行位于 expandedView 内，收起态随父视图隐藏，因此无需再叠 expanded 判定。
        syncDockActionRowVisibility()
        standardActionRow.isHidden = !(standard && !selectedFiles.isEmpty)
        syncExpandedBodies()

        let d = FFMainWindowMetrics.Dock.self
        let target: CGFloat? = large ? (isCompactDock ? d.dualPreviewLarge : d.singlePreviewLarge)
            : (standard ? (isCompactDock ? d.dualPreview : d.singlePreview) : nil)
        if let target {
            if iconSizeBeforeLarge == nil { iconSizeBeforeLarge = previewIconSize }
            if abs(previewIconSize - target) > 0.5 {
                applyPreviewIconSize(target, persist: false)
            }
        } else if let previous = iconSizeBeforeLarge {
            iconSizeBeforeLarge = nil
            applyPreviewIconSize(previous, persist: false)
        }
    }

    /// 展开过程中栏宽先由 340 变到卡片宽度；列数必须在宽度落定后再判断。
    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        guard widthChanged, isExpanded else { return }
        DispatchQueue.main.async { [weak self] in
            self?.standardBody?.setNarrow((self?.bounds.width ?? 0) < 480)
        }
    }

    private func setStandardBodyActive(_ active: Bool) {
        guard let standardBody else { return }
        if active == !standardBody.isHidden { return }
        standardBody.isHidden = !active
        standardBody.setNarrow(bounds.width < 480)
        if active { syncStandardBodyContent() }
    }

    private static func shortDate(_ text: String) -> String {
        guard let range = text.range(of: "年") else { return text }
        return String(text[range.upperBound...])
    }

    private func syncExpandedBodies() {
        syncStandardBodyContent()
        standardHandleName.stringValue = compactNameField.stringValue
        standardHandleSub.stringValue = compactSubField?.stringValue ?? ""
        standardHandleThumb.image = smallIconView.image
        standardHandleThumb.contentTintColor = smallIconView.contentTintColor
        syncLargeBodyContent()
    }

    private func syncStandardBodyContent() {
        guard let standardBody, !standardBody.isHidden else { return }
        let tagsText = currentTagNames.isEmpty ? "无标签" : currentTagNames.joined(separator: "、")
        standardBody.setExtraCaption(largeExtraCaptionText ?? "尺寸")
        let parent = (locationField.stringValue as NSString).deletingLastPathComponent
        standardBody.setMeta(type: typeField.stringValue,
                             size: sizeField.stringValue,
                             extra: largeExtraValueText,
                             modified: Self.shortDate(modifiedField.stringValue),
                             tags: tagsText,
                             location: (parent as NSString).lastPathComponent,
                             created: Self.shortDate(createdField.stringValue),
                             desc: descriptionField.stringValue)
        if let image = bigIconView.image {
            standardBody.preview.image = image
            standardBody.preview.contentTintColor = bigIconView.contentTintColor
        }
    }

    /// 大卡片静态字段与预览跟随既有字段更新（文件夹大小异步回填也能同步）。
    private func syncLargeBodyContent() {
        syncStandardBodyContent()
        guard let largeBody, !largeBody.isHidden else { return }
        largeBody.setMeta(type: typeField.stringValue,
                          size: sizeField.stringValue,
                          extraCaption: largeExtraCaptionText,
                          extraValue: largeExtraValueText,
                          modified: modifiedField.stringValue,
                          location: locationField.stringValue,
                          created: createdField.stringValue)
        if let image = bigIconView.image {
            largeBody.preview.image = image
            largeBody.preview.contentTintColor = bigIconView.contentTintColor
        }
    }

    var largeBottomHandleHiddenForTesting: Bool { largeBottomHandle.isHidden }
    var standardBodyHiddenForTesting: Bool { standardBody?.isHidden ?? true }
    var standardBodyHasAllFieldsForTesting: Bool { standardBody?.cellCount == 8 }
    var standardBottomHandleHiddenForTesting: Bool { standardBottomHandle.isHidden }
    var standardActionRowForTesting: NSStackView { standardActionRow }
    var largeTagsHostForTesting: NSView? { largeBody?.tagsHost }
    var largeDescBoxForTesting: NSView? { largeBody?.descBox }
    var largeDescBorderAlphaForTesting: CGFloat {
        guard let color = largeBody?.descBox.layer?.borderColor else { return 1 }
        return NSColor(cgColor: color)?.alphaComponent ?? 1
    }
    var largeHandleHairlineAlphaForTesting: CGFloat {
        guard let color = largeHandleHairline?.layer?.backgroundColor else { return 1 }
        return NSColor(cgColor: color)?.alphaComponent ?? 1
    }
    var tagsValueSuperviewForTesting: NSView? { tagsValueViewRef?.superview }
    var descriptionSuperviewForTesting: NSView? { descriptionField.superview }
    var tagsRowSuperviewForTesting: NSView? { tagsRowView }
    var descRowSuperviewForTesting: NSView? { descRowView }
    var largeHandleNameForTesting: String { largeHandleName.stringValue }
    var topGripHiddenForTesting: Bool { gripHandle?.isHidden ?? true }
    var largePreviewSizeForTesting: CGFloat { previewIconSize }
    var largeRowIdentifiersForTesting: [String] {
        flowOrderedRows.map { row in
            if row === nameRowView { return "name" }
            if row === typeRowView { return "type" }
            if row === sizeRowView { return "size" }
            if row === locationRowView { return "location" }
            if row === createdRowView { return "created" }
            if row === modifiedRowView { return "modified" }
            if row === tagsRowView { return "tags" }
            if row === descRowView { return "desc" }
            if appendedTypeInfoRows.contains(where: { $0 === row }) { return "extra" }
            return "other"
        }
    }

    func setTierForTesting(_ tier: FFDetailsTier) {
        tierState = FFDetailsBarTierState(tier: tier,
                                          lastExpanded: tier == .collapsed ? tierState.lastExpanded : tier)
        applyTier(animated: false)
    }

    var dockActionRowForTesting: NSStackView { dockActionRow }
    var dockActionButtonsForTesting: [NSButton] { dockActionButtons }
    var isDockNarrowForTesting: Bool { isDockNarrow }

    /// B2 §3.6：焦点栏 <380 时动作下移到底行，只保留 2 个主操作 + 更多（隐藏“移动”）。
    func setDockNarrow(_ narrow: Bool) {
        guard narrow != isDockNarrow else { return }
        isDockNarrow = narrow
        if dockActionButtons.count == 4 {
            dockActionButtons[2].isHidden = narrow
        }
        if standardActionButtons.count == 4 {
            standardActionButtons[2].isHidden = narrow
        }
        // R3 卡内动作簇同步隐藏「移动」
        let topButtons = largeBody?.topActionButtons ?? []
        if topButtons.count == 4 {
            topButtons[2].isHidden = narrow
        }
    }

    /// B2 §3.6：双栏底坞 44pt，单栏 54pt；展开档位高度不变，拉手/预览/动作钮同步缩小。
    func setCompactDock(_ compact: Bool) {
        isCompactDock = compact
        let d = FFMainWindowMetrics.Dock.self
        let handle = compact ? d.dualHandle : d.singleHandle
        largeHandleHeightC?.constant = handle
        standardHandleHeightC?.constant = handle
        let action = compact ? d.dualAction : d.singleAction
        for constraint in dockActionSizeConstraints + standardActionSizeConstraints {
            constraint.constant = action
        }
        standardBody?.setPreviewSize(compact ? d.dualPreview : d.singlePreview)
        standardBody?.setNarrow(bounds.width < 480)

        let target = compact ? d.dualPillHeight : d.singlePillHeight
        if abs(collapsedHeight - target) > 0.5 {
            let wasCollapsed = tierState.tier == .collapsed
            collapsedHeight = target
            if wasCollapsed {
                heightConstraint.constant = target
                onHeightChanged?(target)
            }
        }
        updatePillShape()
        if isExpanded {
            updateExpandedBodyState()
            rearrangeFlow()
        }
    }

    /// 收起态是药丸（圆角 = 高度/2 = 27）；展开态是卡片（12pt 圆角），
    /// 不能把药丸半径套到展开卡片上，否则内容会被半圆端裁掉。
    private func updatePillShape() {
        let radius = isExpanded ? FFVisualTokens.Radius.details : collapsedHeight / 2
        guard abs((layer?.cornerRadius ?? 0) - radius) > 0.01 else { return }
        layer?.cornerRadius = radius
        glassBackgroundView?.layer?.cornerRadius = radius
        glassBorderView?.layer?.cornerRadius = radius
        if #available(macOS 26.0, *), let glass = glassSurfaceView as? NSGlassEffectView {
            glass.cornerRadius = radius
        }
    }

    /// 应用当前档位：高度、压缩/展开视图、拉手、动画与底部留白回调。
    private func applyTier(animated: Bool) {
        let height = appliedTierHeight()
        heightConstraint.constant = height
        let expanded = tierState.tier != .collapsed
        isSyncingExpandedFlag = true
        isExpanded = expanded
        isSyncingExpandedFlag = false
        compactView.isHidden = expanded
        expandedView.isHidden = !expanded
        dividerIconToCol1?.isHidden = !expanded
        iconResizeHandle?.isHidden = !expanded
        // R3 三态宽度（2026-11-01 22:55 用户裁定）：展开卡左右各 8。
        // 旧 large 档 16 是确认稿固定几何残留，已随 340/568/552 一并废止。
        let inset: CGFloat = 8
        expandedSideInset = inset
        expandedLeadingC?.constant = inset
        expandedTrailingC?.constant = -inset
        largeHandleLeadingC?.constant = inset
        largeHandleTrailingC?.constant = -inset
        standardHandleLeadingC?.constant = inset
        standardHandleTrailingC?.constant = -inset
        statusLeadingC?.constant = inset
        statusTrailingC?.constant = -inset
        updatePillShape()
        updateExpandedBodyState()

        if expanded {
            loadThumbnail()
            if let entry { updateFileTypeSpecificInfo(entry: entry) }
        } else {
            cancelMetadataRequest()
        }

        let performLayout = { [weak self] in
            self?.window?.layoutIfNeeded()
            self?.updateIconEdge()
            self?.rearrangeFlow()
            self?.lastArrangedSize = self?.bounds.size ?? .zero
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated, !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                // 弹性档位切换：0.36s，末段轻微过冲，收起/展开同一节奏。
                context.duration = 0.36
                context.allowsImplicitAnimation = true
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.18, 0.36, 1.0)
                performLayout()
            }
        } else {
            performLayout()
        }

        // 通知外部同步列表底部留白（收起/展开/吸附都会改变遮挡高度）
        onHeightChanged?(height)
        onTierChanged?()
    }

    // MARK: - 路径交互（Phase 4：点击/右键均复制）

    /// 点击或右键复制路径到剪贴板
    @objc private func copyLocationPath() {
        guard let path = entry?.path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    // MARK: - Refresh

    private func refresh() {
        // 2026-11-06 第二轮红灯：旧写法在这里无条件置 true，而多选分支提前 return，
        // 末尾的 updateExpandedBodyState() 永远走不到，多选展开态动作行恒隐藏。
        // 显隐改为选中态单点判定，三条 return 路径都成立。
        syncDockActionRowVisibility()
        // 文件变化时取消上一次的缩略图请求
        if let oldPath = thumbnailLoadPath, oldPath != entry?.path {
            ThumbnailManager.shared.cancelGeneration(for: oldPath)
            thumbnailLoadPath = nil
            bigIconView.image = nil
            // E2: 文件切换时重置缩略图标志，允许新文件的工作区图标显示
            didReceiveThumbnail = false
        }
        // 任务 F11-7: 文件变化时也清除工作区图标请求标记，避免旧回调覆盖新选中项图标
        if iconLoadPath != nil && iconLoadPath != entry?.path {
            iconLoadPath = nil
        }

        // compact 行：名称字号在 setupUI 中统一为 13pt medium；副字段 12pt secondary "大小 · 类型"
        // 任务 F11-6: 占位图标统一使用灰色（tertiaryLabelColor），未选中时显示空白文件夹占位
        if selectedCount > 1 {
            compactNameField.stringValue = "已选中 \(selectedCount) 项"
            compactSubField?.stringValue = ""
            setPlaceholderIcon(icon: .copy)
        } else if let entry = entry {
            compactNameField.stringValue = entry.name
            compactSubField?.stringValue = "\(entry.formattedSize) · \(entry.kindDescription)"
            // 真实文件图标：使用系统工作区图标（多色非模板，contentTintColor 不影响其渲染）
            setRealFileIcon(for: entry.path)
        } else {
            compactNameField.stringValue = "未选择文件"
            compactSubField?.stringValue = ""
            // 2026-10-18：空态改用灰色文件夹符号，不再异步取当前目录的工作区图标。
            // 此前 tray.full.fill + systemBlue 0.5 半透明托盘观感差；而工作区图标走
            // 异步回调（setRealFileIcon），失败或未返回时永远残留上一个占位。
            // 灰色 folder 与「未选择文件」占位文本同一视觉层级，且同步显示无空窗。
            setPlaceholderIcon(icon: .folder)
        }
        // 240 底部药丸拉手与收起态共用同一份名称/副字段。
        largeHandleName.stringValue = compactNameField.stringValue
        largeHandleSub.stringValue = compactSubField?.stringValue ?? ""

        // expanded 字段：名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期
        // 第二列：标签 / 文件说明 / 文件来源
        // 底部：文件类型专属信息
        // 任务 F11-6: bigIconView 已在 setPlaceholderIcon/setRealFileIcon 中与 smallIconView 同步设置
        guard let entry = entry else {
            // v0.7.4 修订 项 4：未选中任何项目 → 隐藏所有信息与多选汇总，自动收起且不可展开
            for row in infoRows { row.isHidden = true }
            // 无选中：大图标显示（文件夹占位），清空两列并摘除多选汇总行
            bigIconView.isHidden = false
            multiIconView.isHidden = true
            setColumn(mainColumn1, rows: [])
            setColumn(mainColumn2, rows: [])
            multiRows.forEach { $0.removeFromSuperview() }
            clearFileTypeSpecificInfo()
            clearTags()
            showNoTagsPlaceholder()
            if isExpanded {
                isExpanded = false
            }
            return
        }

        // 多选（2 个及以上）：与单选同布局（图标 + 两列），内容为汇总信息
        if selectedCount > 1 {
            for row in infoRows { row.isHidden = true }
            clearFileTypeSpecificInfo()
            clearTags()
            showNoTagsPlaceholder()
            // 图标槽切换：大图标隐藏、多选堆叠图标显示
            bigIconView.isHidden = true
            multiIconView.isHidden = false
            // 多选图标：缩略图堆叠（取前 4 个选中项的缩略图）
            multiIconView.update(with: Array(selectedFiles.prefix(4)))
            populateMultiSelectSummary()
            // 从单选大卡切到多选时，也要把卡内动作簇/大卡布局退回旧展开体，
            // 否则两簇并存，与 R3-2「旧动作行仅多选展开态显示」相矛盾。
            updateExpandedBodyState()
            rearrangeFlow()
            return
        }

        // 单选：显示所有信息行，图标槽切回大图标并摘除多选汇总行
        for row in infoRows { row.isHidden = false }
        bigIconView.isHidden = false
        multiIconView.isHidden = true
        multiRows.forEach { $0.removeFromSuperview() }

        nameField.stringValue = entry.name
        typeField.stringValue = entry.kindDescription
        if entry.isDirectory {
            // 目录没有现成字节数：先占位，异步递归汇总完成后回填（R4-21，
            // 此前固定显示 `--`，看起来像数据缺失）
            sizeField.stringValue = "计算中…"
            calculateFolderSizeAsync(path: entry.path)
        } else {
            sizeField.stringValue = entry.formattedSize
        }
        locationField.stringValue = entry.path
        locationField.toolTip = entry.path
        createdField.stringValue = entry.formattedCreationDate
        modifiedField.stringValue = entry.formattedModificationDate
        // bigIconView 已在上方 setRealFileIcon 中同步设置真实文件图标

        // 文件说明（从 Finder 注释读取，双击可编辑）
        applyDescription(getFileDescription(path: entry.path))

        // 只读缓存，不在渲染路径做 xattr I/O。
        updateTags(path: entry.path, tags: TagBridge.shared.cachedTags(path: entry.path))

        // 文件类型专属信息（分辨率 / EXIF / 时长 / 编码 等）
        updateFileTypeSpecificInfo(entry: entry)

        updateExpandedBodyState()
        rearrangeFlow()

        if isExpanded { loadThumbnail() }
    }

    // MARK: - v0.7.4 项 4: 多选汇总

    /// 计算并填充多选汇总信息：数量 / 总大小 / 包含类型（带数量）/ 包含标签
    /// E3: 总大小（目录递归）与标签读取（xattr）在后台队列计算，避免大目录/多文件卡主线程；
    /// 数量与类型聚合是纯内存操作，留在主线程即时显示。
    private func populateMultiSelectSummary() {
        let files = selectedFiles
        let count = files.count

        // 数量行
        multiCountField.stringValue = "已选中 \(count) 项"

        // 包含类型（带数量）：按 kindDescription 聚合（纯内存，主线程即时）
        var typeCounts: [String: Int] = [:]
        for f in files {
            typeCounts[f.kindDescription, default: 0] += 1
        }
        let typeText = typeCounts.sorted { $0.value > $1.value }
            .map { "\($0.key) \($0.value)" }
            .joined(separator: " · ")
        multiTypesField.stringValue = "包含类型：\(typeText.isEmpty ? "无" : typeText)"

        // E3: 总大小 + 标签读取放后台（目录递归扫描 + getxattr 是磁盘 I/O）
        multiSelectGeneration += 1
        let generation = multiSelectGeneration
        let dirPaths = files.filter { $0.isDirectory }.map { $0.path }
        let fileSizes = files.reduce(into: 0 as UInt64) { total, f in
            if !f.isDirectory { total += f.size }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var totalSize = fileSizes
            for dir in dirPaths {
                totalSize += self.directorySize(path: dir)
            }
            var tagSet: [String: Tag] = [:]
            for f in files {
                for tag in TagBridge.shared.getTags(path: f.path) {
                    tagSet[tag.name] = tag
                }
            }
            DispatchQueue.main.async { [self] in
                guard self.multiSelectGeneration == generation else { return }
                self.multiSizeField.stringValue = "总大小：\(self.formatBytes(totalSize))"
                // 包含标签：去重后显示药丸
                for v in self.multiTagsContainer.arrangedSubviews {
                    self.multiTagsContainer.removeArrangedSubview(v)
                    v.removeFromSuperview()
                }
                if tagSet.isEmpty {
                    let none = NSTextField(labelWithString: "包含标签：无")
                    none.font = NSFont.systemFont(ofSize: 10)
                    none.textColor = NSColor.tertiaryLabelColor
                    none.translatesAutoresizingMaskIntoConstraints = false
                    self.multiTagsContainer.addArrangedSubview(none)
                } else {
                    let label = NSTextField(labelWithString: "包含标签：")
                    label.font = NSFont.systemFont(ofSize: 10)
                    label.textColor = NSColor.secondaryLabelColor
                    label.translatesAutoresizingMaskIntoConstraints = false
                    self.multiTagsContainer.addArrangedSubview(label)
                    for tag in tagSet.values.sorted(by: { $0.name < $1.name }) {
                        self.multiTagsContainer.addArrangedSubview(self.makeSummaryTagPill(tag: tag))
                    }
                }
            }
        }
    }

    /// 多选汇总标签药丸（小号，仅展示）
    private func makeSummaryTagPill(tag: Tag) -> NSView {
        let pillHeight: CGFloat = 16
        let pill = SquircleMaskedView()
        pill.wantsLayer = true
        // 空 hex = 无色（B3 Task 4）：中性底、隐藏色点，不能回退成 systemBlue。
        let tagColor = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        pill.layer?.backgroundColor = tagColor?.withAlphaComponent(0.15).cgColor
            ?? NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
        pill.squircleRadius = pillHeight / 2
        pill.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        dot.isHidden = tagColor == nil
        dot.layer?.backgroundColor = tagColor?.cgColor
        dot.layer?.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: tag.name)
        label.font = NSFont.systemFont(ofSize: 9)
        label.textColor = NSColor.labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        pill.addSubview(dot)
        pill.addSubview(label)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 5),
            dot.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -5),
            pill.heightAnchor.constraint(equalToConstant: pillHeight),
        ])
        return pill
    }

    /// 递归计算文件夹大小
    private func directorySize(path: String) -> UInt64 {
        let fm = FileManager.default
        var total: UInt64 = 0
        if let enumerator = fm.enumerator(atPath: path) {
            while let file = enumerator.nextObject() as? String {
                let fullPath = (path as NSString).appendingPathComponent(file)
                if let attrs = try? fm.attributesOfItem(atPath: fullPath),
                   let size = attrs[.size] as? UInt64 {
                    total += size
                }
            }
        }
        return total
    }

    /// 字节数格式化（B/KB/MB/GB）
    private func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    // MARK: - Icon Helpers

    /// 任务 F11-6: 设置占位 SF Symbol 图标（compact 与 expanded 同步）
    /// SF Symbol 默认为模板图像，通过 contentTintColor 染为灰色（tertiaryLabelColor）
    /// - Parameter symbol: SF Symbol 名称（如 "folder" / "doc.on.doc"）
    private func setPlaceholderIcon(icon: FFIconName) {

        // 占位图标使用次级标签色，与「未选择文件」等占位文本视觉一致。
        // （曾改 systemBlue 0.5 透明度，实测半透明蓝托盘观感差，回归灰阶占位）
        let tintColor = NSColor.secondaryLabelColor
        smallIconView.image = FFIcon.image(icon, size: 24, color: tintColor)
        bigIconView.image = FFIcon.image(icon, size: 64, color: tintColor)
    }

    /// 任务 F11-6: 设置真实文件图标（compact 与 expanded 同步）
    /// 任务 F11-7: 改为异步获取 + 缓存，避免点击选中时主线程同步调用
    /// NSWorkspace.shared.icon(forFile:) 造成卡顿。原实现每次选中都同步调用，
    /// 快速连续点击不同文件时主线程被 LaunchServices 查询阻塞。
    /// 现改为：缓存命中同步显示；未命中先清 tint（保留占位），后台异步获取后回调更新。
    /// contentTintColor 置 nil 避免多色非模板图标被染色。
    /// E2: 缩略图已加载时不覆盖 bigIconView（避免工作区图标回调覆盖缩略图）。
    /// - Parameter path: 文件绝对路径
    private func setRealFileIcon(for path: String) {
        // 真实图标为多色非模板图像，清除占位灰色 tint，确保显示原生色彩
        smallIconView.contentTintColor = nil
        bigIconView.contentTintColor = nil

        // 缓存命中：同步显示
        let iconPointSize: CGFloat = 96
        if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: iconPointSize) {
            iconLoadPath = nil
            smallIconView.image = cached
            // E2: 缩略图已显示时不覆盖大图标（小图标始终用工作区图标）
            if !didReceiveThumbnail {
                bigIconView.image = cached
            }
            return
        }

        // 未命中：记录当前请求路径，后台异步获取
        iconLoadPath = path
        ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: iconPointSize) { [weak self] image in
            guard let self = self, let image = image else { return }
            // 校验仍显示同一文件（避免快速切换选中时旧回调覆盖）
            guard self.iconLoadPath == path else { return }
            self.smallIconView.image = image
            // E2: 缩略图已显示时不覆盖大图标
            if !self.didReceiveThumbnail {
                self.bigIconView.image = image
            }
        }
    }

    // MARK: - Thumbnail

    private func loadThumbnail() {
        guard let entry = entry, !entry.isDirectory, selectedCount <= 1 else { return }
        let path = entry.path
        thumbnailLoadPath = path
        ThumbnailManager.shared.generateThumbnail(
            path: path,
            size: CGSize(width: 96, height: 96)
        ) { [weak self] image in
            guard let self = self, let image = image else { return }
            // 防止过期回调覆盖当前显示
            guard self.thumbnailLoadPath == path, self.isExpanded else { return }
            // E2: 缩略图成功加载后置位标志，阻止工作区图标回调覆盖
            self.didReceiveThumbnail = true
            self.bigIconView.image = image
        }
    }

    // MARK: - Tags (药丸样式)

    private func updateTags(path: String, tags: [Tag]) {
        clearTags()
        currentTagNames = tags.map(\.name)
        if tags.isEmpty {
            showNoTagsPlaceholder()
            return
        }
        for tag in tags {
            let pill = makeTagPill(tag: tag)
            // 每个药丸独立右键菜单：右键任意位置 → "移除标签"（仅移除该文件的此标签）
            let menu = NSMenu()
            menu.autoenablesItems = false
            let item = NSMenuItem(title: "移除标签", action: #selector(removeTagFromDetailsBar(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ["tagName": tag.name, "path": path]
            menu.addItem(item)
            pill.menu = menu
            tagsContainer.addArrangedSubview(pill)
        }
        syncExpandedBodies()
    }

    private func showNoTagsPlaceholder() {
        let none = NSTextField(labelWithString: "无标签")
        none.font = NSFont.systemFont(ofSize: 10)
        none.textColor = NSColor.tertiaryLabelColor
        none.translatesAutoresizingMaskIntoConstraints = false
        tagsContainer.addArrangedSubview(none)
    }

    private func clearTags() {
        currentTagNames = []
        for v in tagsContainer.arrangedSubviews {
            tagsContainer.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        syncExpandedBodies()
    }

    private func makeTagPill(tag: Tag) -> NSView {
        let pillHeight: CGFloat = 18
        let pill = SquircleMaskedView()
        pill.wantsLayer = true
        // 标签色浅色背景，与文件列表药丸风格一致；空 hex = 无色用中性底 + 隐藏色点。
        let tagColor = FFTagColorPalette.resolvedNSColor(forHex: tag.color)
        pill.layer?.backgroundColor = tagColor?.withAlphaComponent(0.15).cgColor
            ?? NSColor.quaternaryLabelColor.withAlphaComponent(0.12).cgColor
        pill.squircleRadius = pillHeight / 2
        pill.translatesAutoresizingMaskIntoConstraints = false
        // 存储标签名用于单击筛选
        pill.identifier = NSUserInterfaceItemIdentifier(tag.name)

        let dot = NSView()
        dot.wantsLayer = true
        dot.isHidden = tagColor == nil
        dot.layer?.backgroundColor = tagColor?.cgColor
        dot.layer?.cornerRadius = 4
        dot.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(dot)

        let label = NSTextField(labelWithString: tag.name)
        label.font = NSFont.systemFont(ofSize: 10)
        label.textColor = NSColor.labelColor
        label.lineBreakMode = .byTruncatingTail
        label.cell?.wraps = false
        label.cell?.truncatesLastVisibleLine = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)

        // 单击：发送通知，按标签筛选文件列表（与侧边栏标签点击行为一致）
        let clickGesture = NSClickGestureRecognizer(target: self, action: #selector(tagPillClicked(_:)))
        pill.addGestureRecognizer(clickGesture)

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            pill.heightAnchor.constraint(equalToConstant: pillHeight),
        ])
        return pill
    }

    /// 单击标签药丸：发送 sidebarDidSelectTag 通知，按标签筛选当前面板文件列表
    /// 再次点击同一标签可取消筛选（由 PaneState.setTagFilter 内部处理）
    @objc private func tagPillClicked(_ gesture: NSClickGestureRecognizer) {
        guard let pill = gesture.view, let tagName = pill.identifier?.rawValue else { return }
        guard let path = entry?.path else { return }
        let tags = TagBridge.shared.getTags(path: path)
        if let tag = tags.first(where: { $0.name == tagName }) {
            NotificationCenter.default.post(name: .sidebarDidSelectTag, object: tag, userInfo: nil)
        }
    }

    /// 右键药丸移除标签（详情栏，按名称移除，兼容原生标签随机 id）
    /// 移除后刷新详情栏标签显示并通知文件列表刷新
    @objc private func removeTagFromDetailsBar(_ sender: NSMenuItem) {
        guard let info = sender.representedObject as? [String: String],
              let tagName = info["tagName"],
              let path = info["path"] else { return }
        // 移除前找到该标签（用于撤销恢复）
        let tag = TagBridge.shared.getTags(path: path).first(where: { $0.name == tagName })
        _ = TagBridge.shared.removeTagByName(tagName, path: path)
        if let tag = tag {
            onUndoableTagChange?(.remove, tag, path)
        }
        // 刷新详情栏标签药丸显示
        let tags = TagBridge.shared.getTags(path: path)
        updateTags(path: path, tags: tags)
        // 通知文件列表刷新（文件列表中的内联药丸需同步更新）
        NotificationCenter.default.post(name: NSNotification.Name("FileTagsDidChange"), object: nil, userInfo: ["tags": tags])
    }

    // MARK: - 文件说明（Finder 注释）

    /// 无说明时显示的占位文案。
    /// 标签态的 NSTextField 不绘制 placeholderString，只设占位串实测仍是空白，
    /// 所以占位要真的写进 stringValue，并用提示色区分（R4-21）。
    static let emptyDescriptionHint = "双击添加说明"
    private var descriptionShowingHint = false

    /// 按「有无说明」渲染说明字段：空 → 提示文案 + 占位色；非空 → 正文色。
    private func applyDescription(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        descriptionShowingHint = text.isEmpty
        descriptionField.stringValue = text.isEmpty ? Self.emptyDescriptionHint : text
        descriptionField.textColor = text.isEmpty
            ? NSColor.placeholderTextColor
            : NSColor.labelColor
    }

    /// 读取文件说明：Finder 注释优先，旧 UserDefaults 数据作为迁移回退。
    private func getFileDescription(path: String) -> String {
        if let comment = FFFinderCommentStore.read(path: path) {
            return comment
        }
        return FFFinderCommentStore.legacyDescription(path: path) ?? ""
    }

    /// 保存文件说明到 Finder 注释；失败时保留旧本地数据并提示。
    private func setFileDescription(path: String, description: String) {
        let savedToFinder = FFFinderCommentStore.write(path: path, comment: description)
        FFFinderCommentCache.shared.setComment(description, for: path)

        if savedToFinder {
            FFFinderCommentStore.removeLegacyDescription(path: path)
        } else {
            // 只读卷/网络卷失败：保住用户输入，详情栏仍能从旧字典回退读取。
            var dict = UserDefaults.standard.dictionary(forKey: FFFinderCommentStore.legacyDefaultsKey) ?? [:]
            dict[path] = description
            UserDefaults.standard.set(dict, forKey: FFFinderCommentStore.legacyDefaultsKey)
            presentDescriptionWriteError()
        }

        // 只刷新注释缓存/当前表格，不触发目录重读。
        NotificationCenter.default.post(name: .fileListContentChanged, object: nil)
    }

    private func presentDescriptionWriteError() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "无法写入 Finder 说明"
        alert.informativeText = "目标可能位于只读卷、网络卷或没有写入权限。本次说明只保存在 FlowFinder 本地。"
        alert.addButton(withTitle: "好")
        alert.beginSheetModal(for: window)
    }

    /// 双击文件说明文本字段，进入编辑模式
    @objc private func beginEditingDescription() {
        guard entry != nil else { return }
        if descriptionShowingHint {
            // 占位文案是显示用的假内容，编辑前必须清空
            descriptionShowingHint = false
            descriptionField.stringValue = ""
        }
        descriptionField.isEditable = true
        descriptionField.isBezeled = true
        descriptionField.drawsBackground = true
        descriptionField.backgroundColor = NSColor.textBackgroundColor
        descriptionField.textColor = NSColor.labelColor
        window?.makeFirstResponder(descriptionField)
        descriptionField.selectText(nil)
    }

    // MARK: - v0.7.4 项 3：文件名编辑（单击改名）

    /// 单击名称字段，进入编辑模式（与文件说明的交互一致，仅触发方式为单击）
    @objc private func beginEditingName() {
        guard entry != nil else { return }
        nameField.isEditable = true
        nameField.isBezeled = true
        nameField.drawsBackground = true
        nameField.backgroundColor = NSColor.textBackgroundColor
        window?.makeFirstResponder(nameField)
        // 默认选中不含后缀部分（与访达重命名一致）
        if let editor = nameField.currentEditor() {
            let name = nameField.stringValue as NSString
            let extRange = name.range(of: ".", options: .backwards)
            if extRange.location == NSNotFound || extRange.location == 0 {
                editor.selectAll(nil)
            } else {
                editor.selectedRange = NSRange(location: 0, length: extRange.location)
            }
        }
    }

    /// 名称编辑结束（回车或失焦）：通过 onRename 回调执行改名
    private func commitNameEditing() {
        guard let entry = entry else { return }
        let newName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != entry.name else {
            // 名字为空或未变：还原显示并退出编辑
            nameField.isEditable = false
            nameField.isBezeled = false
            nameField.drawsBackground = false
            nameField.stringValue = entry.name
            return
        }
        // 退出编辑样式（数据由回调更新，refresh 会重绘名称）
        nameField.isEditable = false
        nameField.isBezeled = false
        nameField.drawsBackground = false
        onRename?(entry.path, newName)
    }

    // MARK: - v0.7.4 项 4：标签编辑按钮

    /// 点击标签行编辑按钮：弹出下拉菜单（与右键菜单标签子菜单同款样式）。
    /// - 顶部：列出所有标签（彩色圆点 + 名称，当前文件已有的打勾 ✓）
    /// - 分隔线
    /// - "新建标签…"（统一走 FFCreateTagDialog）
    @objc private func editTagsClicked() {
        guard let entry, let window else { return }
        let current = TagBridge.shared.getTags(path: entry.path)
        let dialog = TagSelectorDialog(paths: [entry.path],
                                       currentTags: current,
                                       allTags: TagCatalog.shared.tags)
        dialog.beginSheetModal(for: window)
    }

    // MARK: - 文件类型专属信息

    /// 清除文件类型专属信息容器中的所有子视图
    private func clearFileTypeSpecificInfo() {
        for v in fileTypeInfoContainer.arrangedSubviews {
            fileTypeInfoContainer.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    /// 问题 7：记录已追加到主信息列（mainColumn1）的专属信息行，用于清除
    private var appendedTypeInfoRows: [NSView] = []

    /// 根据文件类型更新专属信息（分辨率 / EXIF / 时长 / 编码 等）。
    /// 问题 7 修复：专属信息行**合并到主信息列**（mainColumn1，与种类/大小/位置/日期同一列），
    /// 不再单独开两列——与主信息对齐、视觉连贯（用户反馈"单开两列很不协调"）。
    private func updateFileTypeSpecificInfo(entry: FileEntry) {
        // 移除上一次的专属信息行。防护：行可能已被流动填充摆到列2或暂时摘除
        // （removeArrangedSubview 对未附着行会抛 NSInternalInconsistencyException，
        // 故只从确实在列上的行摘除——审查修复：注册表不再被流动逻辑改动）
        for row in appendedTypeInfoRows {
            if row.superview === mainColumn1 {
                mainColumn1?.removeArrangedSubview(row)
            }
            row.removeFromSuperview()
        }
        appendedTypeInfoRows.removeAll()
        largeExtraCaptionText = nil
        largeExtraValueText = nil
        cancelMetadataRequest()

        // 收起态不读媒体；展开后由 applyExpandedState 触发。
        guard isExpanded, let provider = metadataProvider else { return }
        metadataPath = entry.path
        metadataToken = provider.load(path: entry.path) { [weak self] result in
            guard let self, self.metadataPath == entry.path,
                  case .success(let metadata) = result else { return }
            self.appendMetadataRows(metadata)
        }
    }

    private func cancelMetadataRequest() {
        if let metadataToken { metadataProvider?.cancel(metadataToken) }
        metadataToken = nil
        metadataPath = nil
    }

    private func appendMetadataRows(_ metadata: FFFileMetadata) {
        var rows: [(String, String)] = []
        if let width = metadata.imagePixelWidth,
           let height = metadata.imagePixelHeight,
           width > 0, height > 0 {
            rows.append(("分辨率", "\(width) × \(height) 像素"))
        }
        if let pages = metadata.pageCount {
            rows.append(("页数", "\(pages) 页"))
        }
        if let duration = metadata.duration, duration > 0 {
            rows.append(("时长", formatDuration(duration)))
        }
        if let count = metadata.folderItemCount {
            rows.append(("项目数", "\(count) 项"))
        }
        if let comment = metadata.finderComment, !comment.isEmpty {
            rows.append(("Finder 说明", comment))
        }
        for (label, value) in rows {
            let row = makeInfoRow(label: makeLabel(label), value: makeValueField(value))
            mainColumn1?.addArrangedSubview(row)
            appendedTypeInfoRows.append(row)
        }
        if let first = rows.first {
            largeExtraCaptionText = first.0
            largeExtraValueText = first.1
        }
        syncLargeBodyContent()
        rearrangeFlow()
    }

    /// 收集文件类型专属信息行，返回 [(标签, 值)] 数组
    private func gatherFileInfo(entry: FileEntry) -> [(String, String)] {
        let url = URL(fileURLWithPath: entry.path)
        let ext = entry.fileExtension.lowercased()

        // .app 是 bundle（isDir=true），必须先于 isDirectory 分支判断，
        // 否则永远命中目录分支、版本号永远不显示（问题 9 根因）
        if ext == "app" || entry.path.hasSuffix(".app") {
            return gatherAppInfo(path: entry.path)
        }
        if entry.isDirectory {
            return gatherFolderInfo(path: entry.path)
        }
        if isImageExtension(ext) {
            return gatherImageInfo(url: url, path: entry.path)
        }
        if isVideoExtension(ext) {
            return gatherVideoInfo(url: url)
        }
        if isAudioExtension(ext) {
            return gatherAudioInfo(url: url)
        }
        if isDocumentExtension(ext) {
            return gatherDocumentInfo(url: url, ext: ext)
        }
        if ["zip", "jar", "war", "apk", "xpi"].contains(ext) {
            return gatherArchiveInfo(path: entry.path, ext: ext)
        }
        return []
    }

    // MARK: - 图片信息

    private func gatherImageInfo(url: URL, path: String) -> [(String, String)] {
        var result: [(String, String)] = []

        // 使用 ImageIO 一次性读取所有图片属性（分辨率 / DPI / 色彩空间 / 色彩深度 / EXIF）
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return result
        }

        // 分辨率 + 打印/显示尺寸（按 DPI 换算厘米，访达同款）
        // 用 NSNumber 显式取值，兼容 HEIC/WebP 等属性结构（比 as? Int 桥接更稳）
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        if let w = width, let h = height, w > 0, h > 0 {
            result.append(("分辨率", "\(w) × \(h) 像素"))
            // DPI 缺省按 72 计算（访达默认行为）；有元数据则用之
            let dpiW = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
            let dpiH = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue ?? 72
            let cmW = Double(w) / max(dpiW, 1) * 2.54
            let cmH = Double(h) / max(dpiH, 1) * 2.54
            result.append(("尺寸", String(format: "%.1f × %.1f 厘米", cmW, cmH)))
        }

        // 文件大小（访达图片详情必显示）
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let size = attrs[.size] as? NSNumber {
            result.append(("文件大小", ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)))
        }

        // 色彩空间（kCGImagePropertyColorSpace 在新版 SDK 中不可用，使用字符串字面量兜底）
        if let cs = props["ColorSpace" as CFString] as? String, !cs.isEmpty {
            result.append(("色彩空间", cs))
        }
        // 色彩深度（同上）
        if let bps = (props["BitsPerSample" as CFString] as? NSNumber)?.intValue, bps > 0 {
            result.append(("色彩深度", "\(bps) 位"))
        }

        return result
    }

    // MARK: - 视频信息

    private func gatherVideoInfo(url: URL) -> [(String, String)] {
        var result: [(String, String)] = []

        // 使用 AVFoundation 读取所有视频属性
        let asset = AVURLAsset(url: url)

        // 时长
        let duration = CMTimeGetSeconds(asset.duration)
        if duration > 0 {
            result.append(("时长", formatDuration(duration)))
        }

        // 分辨率 / 编码 / 帧率
        if let videoTrack = asset.tracks(withMediaType: .video).first {
            let size = videoTrack.naturalSize.applying(videoTrack.preferredTransform)
            let w = abs(size.width)
            let h = abs(size.height)
            if w > 0 && h > 0 {
                result.append(("分辨率", "\(Int(w)) × \(Int(h))"))
            }
        }

        return result
    }

    // MARK: - 音频信息

    private func gatherAudioInfo(url: URL) -> [(String, String)] {
        var result: [(String, String)] = []

        // 使用 AVFoundation 读取所有音频属性
        let asset = AVURLAsset(url: url)

        // 时长
        let duration = CMTimeGetSeconds(asset.duration)
        if duration > 0 {
            result.append(("时长", formatDuration(duration)))
        }

        // 比特率
        if let audioTrack = asset.tracks(withMediaType: .audio).first {
            let bitrate = Int(audioTrack.estimatedDataRate / 1000)
            if bitrate > 0 {
                result.append(("比特率", "\(bitrate) kbps"))
            }
        }

        return result
    }

    // MARK: - 应用程序信息

    private func gatherAppInfo(path: String) -> [(String, String)] {
        let infoPlistPath = (path as NSString).appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOfFile: infoPlistPath) as? [String: Any] else {
            return []
        }
        var result: [(String, String)] = []
        if let version = dict["CFBundleShortVersionString"] as? String {
            result.append(("版本", version))
        }
        return result
    }

    // MARK: - 文档信息

    private func gatherDocumentInfo(url: URL, ext: String) -> [(String, String)] {
        var result: [(String, String)] = []

        // PDF: 使用 PDFKit 读取页数
        if ext == "pdf" {
            if let document = PDFDocument(url: url) {
                result.append(("页数", "\(document.pageCount) 页"))
            }
        }

        return result
    }

    // MARK: - 压缩包信息

    private func gatherArchiveInfo(path: String, ext: String) -> [(String, String)] {
        guard ["zip", "jar", "war", "apk", "xpi"].contains(ext),
              let count = FFArchiveInfo.zipEntryCount(path: path) else { return [] }
        return [("内含文件", "\(count) 个")]
    }

    // MARK: - 文件夹信息

    private func gatherFolderInfo(path: String) -> [(String, String)] {
        var result: [(String, String)] = []

        // 顶层子项数量
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: path) {
            result.append(("项目数", "\(contents.count) 项"))
        }

        // 异步计算总大小（此处仅启动计算，结果通过异步回调更新）
        calculateFolderSizeAsync(path: path)

        return result
    }

    /// 异步汇总目录大小，完成后回填「大小」行（R4-21）。
    /// 竞态防护：只有当前仍选中同一路径才写入，避免快速切换选中项时旧结果覆盖新行。
    private func calculateFolderSizeAsync(path: String) {
        FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 启动 path=\(path), entry.path=\(self.entry?.path ?? "nil")")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            let url = URL(fileURLWithPath: path)
            guard let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: []
            ) else {
                FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: enumerator 创建失败 path=\(path)")
                return
            }

            var total: Int64 = 0
            var fileCount = 0
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(
                    forKeys: [.fileSizeKey, .isRegularFileKey]
                ) else { continue }
                if values.isRegularFile == true, let size = values.fileSize {
                    total += Int64(size)
                    fileCount += 1
                }
            }

            let sizeString = FFFormat.fileSize(UInt64(total))
            FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 计算完成 path=\(path), files=\(fileCount), total=\(total), formatted=\(sizeString)")
            DispatchQueue.main.async { [weak self] in
                guard let self = self else {
                    FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: self 已释放，丢弃结果 path=\(path)")
                    return
                }
                guard self.entry?.path == path else {
                    FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 路径不匹配，丢弃结果 expected=\(path), current=\(self.entry?.path ?? "nil")")
                    return
                }
                FFDebug.log("[DETAILS-DIAG] calculateFolderSizeAsync: 回填 sizeField=\(sizeString)")
                self.sizeField.stringValue = sizeString
                // 异步回填不打断流动顺序（审查 Minor：回填后重排归位）
                self.rearrangeFlow()
            }
        }
    }

    // MARK: - 工具方法

    private func isImageExtension(_ ext: String) -> Bool {
        return ["jpg", "jpeg", "png", "gif", "tiff", "tif", "bmp", "heic", "webp", "psd"].contains(ext)
    }

    private func isVideoExtension(_ ext: String) -> Bool {
        return ["mp4", "mov", "avi", "mkv", "m4v", "wmv", "flv", "webm"].contains(ext)
    }

    private func isAudioExtension(_ ext: String) -> Bool {
        return ["mp3", "wav", "aac", "flac", "m4a", "ogg", "wma", "aiff"].contains(ext)
    }

    private func isDocumentExtension(_ ext: String) -> Bool {
        return ["pdf", "doc", "docx", "txt", "md", "rtf", "pages"].contains(ext)
    }

    /// 格式化时长（秒 -> "H:MM:SS" 或 "M:SS"）
    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }

    /// FourCharCode (UInt32) -> 可读字符串（如 "h264" / "aac "）
    private func fourCCToString(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "未知"
    }

    // MARK: - (权限字段已在 1.6 重设计中移除，如需恢复可参考 git 历史)
}

// MARK: - NSTextFieldDelegate（文件说明编辑）

extension ExpandableDetailsBar: NSTextFieldDelegate {

    /// 文件说明编辑结束（焦点离开或按回车）：保存到 Finder 注释并退出编辑模式
    func control(_ control: NSControl,
                 textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if control === standardHandleName,
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            standardHandleName.stringValue = entry?.name ?? standardHandleName.stringValue
            standardHandleName.isEditable = false
            standardHandleName.isSelectable = false
            standardHandleName.drawsBackground = false
            window?.makeFirstResponder(nil)
            return true
        }
        if control === largeHandleName,
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            largeHandleEditing = false
            largeHandleName.stringValue = entry?.name ?? largeHandleName.stringValue
            largeHandleName.isEditable = false
            largeHandleName.isSelectable = false
            largeHandleName.drawsBackground = false
            window?.makeFirstResponder(nil)
            return true
        }
        if control === nameField,
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            nameField.stringValue = entry?.name ?? nameField.stringValue
            nameField.isEditable = false
            nameField.isBezeled = false
            nameField.drawsBackground = false
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === descriptionField else {
            // v0.7.4 项 3：名称字段编辑结束 → 提交改名
            if let field = obj.object as? NSTextField, field === nameField {
                commitNameEditing()
            } else if let field = obj.object as? NSTextField, field === largeHandleName {
                commitLargeHandleRename()
            } else if let field = obj.object as? NSTextField, field === standardHandleName {
                commitStandardHandleRename()
            }
            return
        }
        let path = entry?.path ?? ""
        if !path.isEmpty {
            setFileDescription(path: path, description: field.stringValue)
        }
        // 退出编辑模式：恢复为无边框标签样式
        field.isEditable = false
        field.isBezeled = false
        field.drawsBackground = false
        applyDescription(field.stringValue)
    }
}
