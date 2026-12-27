import AppKit
import Combine

// MARK: - 02-A-R2 悬停轻量状态

/// 仅驱动视觉悬停（描边、聚焦 × 的悬停转红与标题提示卡），不进入几何、不重灌整条 SwiftUI 轨。
@MainActor
final class FFPillRailHoverState: ObservableObject {
    @Published var hoveredID: String?
    @Published var hoverHint: (title: String, x: CGFloat)?
    @Published var externalID: String?

    nonisolated init() {}

    var hoverKey: String? { hoveredID }
    var externalKey: String? { externalID }
    var hoverHintKey: String? { hoverHint?.title }

    func setHovered(_ id: String?) {
        guard hoveredID != id else { return }
        hoveredID = id
        if id == nil { hoverHint = nil }
    }

    func setHint(_ hint: (title: String, x: CGFloat)?) {
        guard hoverHint?.title != hint?.title || hoverHint?.x != hint?.x else { return }
        hoverHint = hint
    }

    func setExternalID(_ id: String?) {
        guard externalID != id else { return }
        externalID = id
    }
}

// MARK: - 02 终局 · 原生独立 Tooltip 浮签

/// 浮签显隐与屏幕几何的纯规则（可确定性单测，不依赖窗口与计时器）。
enum FFPillHoverTipRules {
    static let maxWidth: CGFloat = 260
    static let gap: CGFloat = 6
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 6
    static let minimumHeight: CGFloat = 26
    static let screenEdgeInset: CGFloat = 4

    /// 02 专项修复：Chrome TabHoverCard 语义——标准、紧胶囊、圆点任一状态都展示浮窗。
    static func shouldShow(isCompact: Bool, frameWidth: CGFloat, naturalWidth: CGFloat) -> Bool {
        _ = isCompact; _ = frameWidth; _ = naturalWidth
        return true
    }

    static func tipSize(for title: String) -> CGSize {
        let font = FFDesign.Font.system(11.5, weight: .medium)
        let text = (title as NSString).size(withAttributes: [.font: font])
        let width = min(maxWidth, max(1, ceil(text.width) + horizontalPadding * 2))
        let height = max(minimumHeight, ceil(text.height) + verticalPadding * 2)
        return CGSize(width: width, height: height)
    }

    /// 药丸正下方 6pt；先夹到屏幕可见区，再夹进主窗口左右边界。
    static func frame(pillScreenRect: NSRect,
                      tipSize: CGSize,
                      visibleFrame: NSRect?,
                      windowFrame: NSRect?) -> NSRect {
        var minX = visibleFrame?.minX ?? -.greatestFiniteMagnitude
        var maxX = visibleFrame?.maxX ?? .greatestFiniteMagnitude
        if let windowFrame {
            minX = max(minX, windowFrame.minX)
            maxX = min(maxX, windowFrame.maxX)
        }
        let inset = screenEdgeInset
        let usableMinX = minX + inset
        let usableMaxX = maxX - inset
        var x = pillScreenRect.midX - tipSize.width / 2
        if usableMaxX - usableMinX >= tipSize.width {
            x = min(max(x, usableMinX), usableMaxX - tipSize.width)
        } else {
            x = minX
        }
        var y = pillScreenRect.minY - gap - tipSize.height
        if let visibleFrame {
            let minY = visibleFrame.minY + inset
            let maxY = visibleFrame.maxY - inset - tipSize.height
            if maxY >= minY { y = min(max(y, minY), maxY) }
        }
        return NSRect(x: x, y: y, width: tipSize.width, height: tipSize.height)
    }
}

/// 悬停浮窗载荷：完整标题 + 副标题（路径或卡片类型），永不为空。
struct FFTooltipPayload {
    let spec: FFPillSpec
    let frame: NSRect
    let title: String
    let subtitle: String
}

// MARK: - 药丸轨道纯数据层（可单测，不依赖 AppKit 布局）

/// 药丸轨道上的单枚药丸描述。
///
/// v0.8.1 Task 1.1：轨道映射「当前窗口可见卡片 + 堆叠卡片」。
/// Task 1.2 引入真正的卡片栈后，id 换成卡片 ID、isVisibleCard 由
/// FFDeckLayoutMath 的 lockedCount / visibleCount 决定；本任务先用标签集合喂数据，
/// 保证几何、紧凑态与视口外框可断言。
struct FFPillSpec: Equatable {
    /// 稳定标识（Task 1.1 = 标签 UUID 字符串）
    var id: String
    /// 药丸标题（窗口 <= 860pt 时隐藏）
    var title: String
    /// 焦点卡片（accent 描边 + 阴影）
    var isFocused: Bool
    /// 手动加锁（lock.fill，仅手动加锁显示）
    var isLocked: Bool
    /// 是否属于「当前窗口可见卡片」——决定是否被共享视口外框包住
    var isVisibleCard: Bool
    /// 该卡片此刻能否关闭（所在面板只剩 1 个标签时为 false）。
    ///
    /// 设计系统 renderPills()（FlowFinder-V2-UIUX-Design-System.html:1774）：
    /// state.cards.length > 1 ? 画 pill-x : 不画 —— 最后一张卡根本不画关闭钮。
    /// 旧实现恒画 ✕，点下去被 closePill 的 guard store.count > 1 静默吞掉，
    /// 表现为「× 点了没反应」（2026-11-29 真机取证：pressed=true、onClose 已调用、
    /// id 也匹配，唯一被拦的就是这条 count 守卫）。
    var canClose: Bool
    /// R1/T6：药丸图标。此前写死 .folder，连「设置」药丸也画文件夹；
    /// 默认 .folder 只为兼容旧调用点。
    var icon: FFIconName
    /// N03：当前左侧锁区共有几张锁卡。
    ///
    /// 三栏双锁时，未锁卡右键菜单要能「替换 1 号 / 2 号锁位」，
    /// 菜单构造需要知道有几个锁位可选，而 spec 本身只带 isLocked 布尔。
    var lockedSlotCount: Int
    /// N04：该药丸对应的卡片能否接收文件拖放（只有文件夹卡 / 代码编辑器卡可以）。
    ///
    /// 设置、查重、插件中心这类工具卡没有「目录」语义，落文件进去无处安放，
    /// 拖拽光标必须显示「不可放」，否则用户会以为功能坏了。
    var acceptsFileDrop: Bool
    /// 浮窗副标题：完整路径或卡片类型信息。
    var subtitle: String

    /// Wave 3 · W3-3.1：这张药丸**此刻是否允许加锁**。
    ///
    /// 单栏专注模式下恒为 false（只有一张卡，锁它锁不出第二张来对比）。
    /// 由上层按 `windowState.isSinglePaneMode` 传入 —— 这是「单栏禁止加锁」这条
    /// SSOT 要求在药丸视觉层的落点：不允许就不画锁标，右键入口也置灰。
    var canLock: Bool

    init(id: String,
         title: String,
         isFocused: Bool = false,
         isLocked: Bool = false,
         isVisibleCard: Bool = false,
         canClose: Bool = true,
         icon: FFIconName = .folder,
         lockedSlotCount: Int = 0,
         acceptsFileDrop: Bool = true,
         canLock: Bool = true,
         subtitle: String = "") {
        self.id = id
        self.title = title
        self.isFocused = isFocused
        self.isLocked = isLocked
        self.isVisibleCard = isVisibleCard
        self.canClose = canClose
        self.icon = icon
        self.lockedSlotCount = lockedSlotCount
        self.acceptsFileDrop = acceptsFileDrop
        self.canLock = canLock
        self.subtitle = subtitle
    }
}

/// 药丸轨道几何与紧凑判定的纯函数集合。
enum FFPillRailMath {

    /// 窗口宽度 <= 该值时药丸隐藏文字并缩回 24x24pt 圆形纯图标（架构文档 PILL_COMPACT_W）
    static let compactWindowWidth: CGFloat = FFDeckLayoutMath.pillCompactWindowWidth

    /// 药丸高度（设计系统 .card-pill height 24px）
    static let pillHeight: CGFloat = 24
    /// 药丸标题字号（设计系统 11.5pt）
    static let titleFontSize: CGFloat = 11.5
    /// 药丸图标点尺寸（设计系统 .pill-icon 12px）
    static let iconSize: CGFloat = 12
    /// 锁标点尺寸（设计系统 .lock-badge 10px）
    static let lockSize: CGFloat = 10
    /// 关闭钮命中尺寸（设计系统 .pill-x 14px）
    static let closeHitSize: CGFloat = 14
    /// 药丸左右内边距（设计系统 padding 0 8px）
    static let horizontalPadding: CGFloat = 8
    /// 图标与标题间距（设计系统 .card-pill gap 5px）
    static let titleGap: CGFloat = 5
    /// 标题与锁标间距
    static let lockGap: CGFloat = 4
    /// 锁标 / 标题与关闭钮间距
    static let closeGap: CGFloat = 3
    /// 关闭钮距药丸右沿（= horizontalPadding - 2，对齐既有约束）
    static let closeTrailingInset: CGFloat = 6
    /// 药丸间距（设计系统 rail gap 5px）
    static let pillGap: CGFloat = 5
    /// M3（Plan 09.1）· 玻璃呼吸余量（上下各 6pt）。
    ///
    /// `GlassEffectContainer` 若被帧高锁死在药丸内容高度上，药丸边缘的折射光晕
    /// 与拖拽 Ghost 的 `radius: 10, y: 3` 阴影都会被压成水平切线。轨道宿主本身
    /// 不裁切（masksToBounds=false），这 6pt 溢出因此能真正画出来。
    static let glassBleed: CGFloat = 6
    /// 轨道内边距（设计系统 padding 3px 2px）
    static let railPaddingH: CGFloat = 2
    static let railPaddingV: CGFloat = 3
    /// 共享视口外框内边距（设计系统 .visible-pair-group padding 2px 3px）
    static let framePaddingH: CGFloat = 3
    static let framePaddingV: CGFloat = 2
    /// 视口外框圆角（设计系统 99px 胶囊，用高度一半表达）
    static let frameCornerRadius: CGFloat = 99

    /// 共享视口外框的描边宽度。Plan 10B-Fix · T4 定为 1.25pt —— 旧的 0.5pt 在
    /// 浅色玻璃上只有 1 个物理像素的半透明线，4× 放大才勉强分辨，读不出「这一组
    /// 药丸被框在一起」；1.25pt 在 2× 屏是 2.5px，既成形又不抢药丸本体。
    static let viewportBorderWidth: CGFloat = 1.25
    /// 紧凑态药丸直径（设计系统 .card-pill 24x24 圆）
    static let compactDiameter: CGFloat = 24
    /// M04：以下三个阈值原属已退役的 FFPillItemView，改为轨道几何常量统一持有。
    /// 拾起阈值：移动不足 6pt 仍按点击处理（否则轻点药丸就变成拖拽）。
    static let dragLiftThreshold: CGFloat = 6
    /// 拖出主窗边缘超过该距离才拆窗（与卡片舞台 tearOffThresholdPt 一致）。
    static let tearOffThreshold: CGFloat = 36
    /// 拖文件悬停多久自动切到该卡（设计稿 350ms）。
    static let dropHoverActivateDelay: TimeInterval = 0.35

    /// 是否进入紧凑态（旧口径：只看窗宽）。
    static func shouldCompact(windowWidth: CGFloat) -> Bool {
        windowWidth > 0 && windowWidth <= compactWindowWidth
    }

    /// T10：轨道宽度感知的紧凑判定。
    ///
    /// 旧实现只看窗宽，卡片一多药丸总宽就超过轨道可用宽度，直接越界压到右侧按钮下面
    /// （用户实测的「药丸冲到设置钮上」）。这里再算一遍真实总宽：装不下就立刻缩回圆形图标。
    static func shouldCompact(windowWidth: CGFloat,
                              railAvailableWidth: CGFloat,
                              pills: [FFPillSpec]) -> Bool {
        if shouldCompact(windowWidth: windowWidth) { return true }
        guard railAvailableWidth > 1, !pills.isEmpty else { return false }
        // 尾部 ⊕ 与两侧内边距也要占位，否则「刚好装下」的药丸会把 ⊕ 顶出轨道。
        let reserve = compactDiameter + pillGap * 2 + railPaddingH * 2
        return railWidth(pills: pills, compact: false) + reserve > railAvailableWidth + 0.5
    }

    /// 药丸右侧为锁标 / 关闭钮预留的宽度（必须与 SwiftUI 药丸的约束逐项一致，
    /// 否则短标题（如「归档」）算出的可用标题宽会变成负数并截断成「...」）。
    static func reservedTrailingWidth(isFocused: Bool, isLocked: Bool) -> CGFloat {
        if isFocused {
            let close = closeGap + closeHitSize + closeTrailingInset
            return (isLocked ? lockGap + lockSize : 0) + close
        }
        return isLocked ? lockGap + lockSize + horizontalPadding : horizontalPadding
    }

    /// 图标占位宽（D00，2026-11-27）。
    /// SF Symbol 在 12pt 字号下的**实际墨迹宽**远大于 12：folder.fill 17、
    /// wrench.and.screwdriver 18、gearshape 15（`xcrun swift` 实测）。旧公式只按
    /// iconSize(12) 预留，而 SwiftUI `HStack` 按真实墨迹排版，短标题「设置」
    /// 因此被挤掉约 7pt 直接截成「…」。这里按实测最大墨迹宽 18 预留，
    /// SwiftUI 侧用同宽 `.frame` 收口 —— 两侧共用一份常量才算真对齐。
    static let iconSlot: CGFloat = 18

    /// P1-5：NSTextFieldCell 在绘制单行标题时会额外占用约 4pt 水平内边距。
    ///
    /// 旧测宽只用 `NSString.size(withAttributes:)` 的纯字形宽，算出的 `titleField.frame` 宽度恰好
    /// 等于字形宽；真实 NSTextFieldCell 再吃掉 ~4pt 内边距后，「设置」这类短标题就被截成「…」。
    /// 这 4pt 计入 `leadingWidth`：`pillWidth` 随之多留 4pt，而 FFPillItemView.layout 的
    /// `titleX`（pad + iconSlot + gap）保持不变，多出的 4pt 正好全部落到 titleField 的宽度上。
    static let titleCellInset: CGFloat = 4

    /// 药丸左侧固定占用（内边距 + 图标占位 + 间距 + NSTextFieldCell 标题内边距补偿）。
    static var leadingWidth: CGFloat { horizontalPadding + iconSlot + titleGap + titleCellInset }

    /// 标题可用宽度（供测试与布局校验）。
    static func titleAvailableWidth(title: String, compact: Bool,
                                    isFocused: Bool = false, isLocked: Bool = false) -> CGFloat {
        guard !compact else { return compactDiameter - iconSize }
        return pillWidth(title: title, compact: compact,
                         isFocused: isFocused, isLocked: isLocked) - leadingWidth
            - reservedTrailingWidth(isFocused: isFocused, isLocked: isLocked)
    }

    /// 单枚药丸宽度：紧凑态固定 24pt；常规态按真实构成求和
    /// （左内边距 + 图标 + 间距 + 文字 + 锁标 + 关闭钮 + 右内边距）。
    static func pillWidth(title: String, compact: Bool,
                          isFocused: Bool = false, isLocked: Bool = false) -> CGFloat {
        if compact { return compactDiameter }
        let textWidth = (title as NSString).size(
            withAttributes: [.font: FFDesign.Font.system( titleFontSize,
                                                     weight: .medium)]).width
        return ceil(leadingWidth + textWidth
            + reservedTrailingWidth(isFocused: isFocused, isLocked: isLocked))
    }

    /// 按 spec 真实状态求宽度（布局唯一入口）。
    static func pillWidth(for spec: FFPillSpec, compact: Bool) -> CGFloat {
        pillWidth(title: spec.title, compact: compact,
                  isFocused: spec.isFocused, isLocked: spec.isLocked)
    }

    /// 轨道总宽（不含视口外框额外留白）。
    static func railWidth(pills: [FFPillSpec], compact: Bool) -> CGFloat {
        guard !pills.isEmpty else { return 0 }
        let widths = pills.map { pillWidth(for: $0, compact: compact) }
        let gaps = pillGap * CGFloat(max(0, pills.count - 1))
        return widths.reduce(0, +) + gaps + railPaddingH * 2
    }

    /// 视口外框需要包住的药丸数量（0 = 无可见卡片，不画外框）。
    static func visibleCardCount(pills: [FFPillSpec]) -> Int {
        pills.filter { $0.isVisibleCard }.count
    }
}

// MARK: - 纯 AppKit 单层药丸视图

/// 02 纯 AppKit 重构：直接绘制 + 直接吃事件的单层药丸（所见即所点，零跨框架坐标同步）。
final class FFPillItemView: NSView, FFRegionAware {
    var ffRegion: FFRegion { .panel }
    private(set) var spec: FFPillSpec
    private(set) var compact: Bool
    private(set) var tightCapsule = false
    private(set) var dotDiameter: CGFloat = FFPillRailMath.compactDiameter
    private(set) var isDropHovered = false
    private(set) var isHovered = false
    private(set) var isPressed = false
    var isExternallyHovered = false { didSet { if oldValue != isExternallyHovered { refreshVisualState() } } }
    var isLiftedOrigin = false { didSet { if oldValue != isLiftedOrigin { refreshVisualState() } } }
    var titleText: String { spec.title }
    var showsFocusedAccentBorderForTesting: Bool {
        spec.isFocused && !isDropHovered && (layer?.borderWidth ?? 0) >= 1.2
    }
    var isHoveredForTesting: Bool { isHovered }
    var isExternallyHoveredForTesting: Bool { isExternallyHovered }
    func setHoveredForTesting(_ hovered: Bool) {
        isHovered = hovered
        refreshVisualState()
    }

    func clearTransientHoverState() {
        hoverActivateWork?.cancel()
        hoverActivateWork = nil
        isHovered = false
        isExternallyHovered = false
        refreshVisualState()
    }

    var onPressChanged: ((String, Bool) -> Void)?
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onDetach: (() -> Void)?
    var onSlideTo: (() -> Void)?
    var onToggleLock: (() -> Void)?
    var onReplaceLock: ((Int) -> Void)?
    var onCopyPath: (() -> Void)?
    var onDragBegan: ((String) -> Void)?
    var onDragMoved: ((String, NSPoint) -> Void)?
    var onDragEnded: ((String, NSPoint) -> Void)?
    var onHoverActivate: ((String) -> Void)?
    var onHoverChanged: ((String, Bool) -> Void)?
    var onRequestContextMenu: ((FFPillItemView, NSEvent) -> Void)?
    var onDropHoverChanged: ((String, Bool) -> Void)?
    var onDropFileURLs: ((String, [URL], Bool) -> Bool)?

    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let actionButton = NSButton(frame: .zero)
    private var glassView: NSGlassEffectView?
    private var trackingAreaRef: NSTrackingArea?
    private var hoverActivateWork: DispatchWorkItem?
    private var pressedAt: TimeInterval = 0
    private(set) var mouseDownScreenPoint: NSPoint?
    private var didBeginDrag = false
    private var pressedOnAction = false

    init(spec: FFPillSpec, compact: Bool) {
        self.spec = spec
        self.compact = compact
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFPillItemView 不支持 IB 初始化") }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func setupUI() {
        wantsLayer = true
        layer?.masksToBounds = false
        registerForDraggedTypes([.fileURL])
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.wantsLayer = true
            glass.translatesAutoresizingMaskIntoConstraints = true
            addSubview(glass)
            glassView = glass
        }
        iconView.imageScaling = .scaleProportionallyDown
        addSubview(iconView)
        titleField.font = FFDesign.Font.system(FFPillRailMath.titleFontSize, weight: .medium)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.drawsBackground = false
        titleField.isBezeled = false
        addSubview(titleField)
        actionButton.isBordered = false
        actionButton.bezelStyle = .regularSquare
        actionButton.imagePosition = .imageOnly
        actionButton.imageScaling = .scaleProportionallyDown
        actionButton.title = ""
        actionButton.toolTip = "关闭卡片"
        actionButton.target = self
        actionButton.action = #selector(handleActionButton)
        addSubview(actionButton)
        update(spec: spec, compact: compact)
    }

    func update(spec newSpec: FFPillSpec, compact newCompact: Bool,
                tightCapsule newTight: Bool = false,
                dotDiameter newDot: CGFloat = FFPillRailMath.compactDiameter) {
        spec = newSpec
        compact = newCompact
        tightCapsule = newTight
        dotDiameter = newDot
        titleField.stringValue = newSpec.title
        iconView.image = FFIcon.template(newSpec.icon, size: FFPillRailMath.iconSize)
        refreshVisualState()
        needsLayout = true
    }

    func setDropHovered(_ hovered: Bool) {
        guard isDropHovered != hovered else { return }
        isDropHovered = hovered
        refreshVisualState()
        onDropHoverChanged?(spec.id, hovered)
    }

    func setPressed(_ pressed: Bool) {
        guard isPressed != pressed else { return }
        isPressed = pressed
        refreshVisualState()
    }

    var canAcceptFileDrop: Bool { spec.acceptsFileDrop }
    var isActionVisible: Bool {
        if compact { return spec.isFocused }
        if tightCapsule || bounds.width < 48 { return false }
        if spec.isLocked { return spec.canLock }
        return spec.canClose && (spec.isFocused || isHovered || isExternallyHovered)
    }
    private var actionIsLock: Bool { spec.isLocked }
    var actionHitRect: NSRect {
        let size: CGFloat = 18
        let centerX = bounds.width - FFPillRailMath.closeTrailingInset - FFPillRailMath.closeHitSize / 2
        return NSRect(x: centerX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
    }
    var closeHitRect: NSRect { actionHitRect }
    var lockHitRect: NSRect { actionHitRect }
    var isCloseHitAvailable: Bool { !compact && spec.canClose && (spec.isFocused || isHovered) }
    var isLockHitAvailable: Bool { !compact && spec.isLocked && spec.canLock }
    var pressedOnClose: Bool { pressedOnAction && !actionIsLock }
    var pressedOnLock: Bool { pressedOnAction && actionIsLock }

    private var titleSize: NSSize {
        let probe = NSTextField(labelWithString: spec.title)
        probe.font = FFDesign.Font.system(FFPillRailMath.titleFontSize, weight: .medium)
        return probe.sizeThatFits(NSSize(width: CGFloat.greatestFiniteMagnitude,
                                        height: CGFloat.greatestFiniteMagnitude))
    }

    func refreshVisualState() {
        let focused = spec.isFocused
        let accent = FFAccent.current
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        // 单层药丸三态层级：焦点 > 当前显示（非焦点）> 后台叠边。
        let isVisible = spec.isVisibleCard || spec.isLocked
        let offstage = !isVisible && !focused
        let hasTransientHover = isHovered || isExternallyHovered
        if focused {
            iconView.contentTintColor = FFAccent.readableForeground()
            titleField.textColor = .labelColor
            iconView.alphaValue = 1
            titleField.alphaValue = 1
        } else if isVisible {
            iconView.contentTintColor = spec.isLocked ? .systemOrange : .labelColor
            titleField.textColor = .labelColor
            iconView.alphaValue = 0.88
            titleField.alphaValue = 0.90
        } else {
            iconView.contentTintColor = hasTransientHover ? .labelColor : .secondaryLabelColor
            titleField.textColor = hasTransientHover ? .labelColor : .secondaryLabelColor
            iconView.alphaValue = hasTransientHover ? 0.96 : (isDark ? 0.92 : 0.86)
            titleField.alphaValue = hasTransientHover ? 0.98 : (isDark ? 0.92 : 0.86)
        }
        let showAction = isActionVisible
        actionButton.isHidden = !showAction
        if showAction {
            actionButton.image = FFIcon.template(actionIsLock ? .lockFill : .x, size: compact ? 11 : 10)
            actionButton.toolTip = actionIsLock ? "解锁卡片" : "关闭卡片"
            let tint: NSColor
            if compact, spec.isFocused, isHovered {
                tint = actionIsLock ? .systemOrange : .systemRed
            } else if actionIsLock {
                tint = .systemOrange
            } else {
                tint = (isHovered || isExternallyHovered) ? .labelColor : .secondaryLabelColor
            }
            actionButton.contentTintColor = tint
        }
        let actions = ScopedCAActionDisabler()
        guard let layer else { actions.commit(); return }
        let radius = compact ? bounds.width / 2 : bounds.height / 2
        layer.ff_applyContinuousCorner(max(0, radius))
        layer.borderWidth = focused ? 1.25 : (isVisible ? 0.95 : 0.6)
        let border: NSColor
        if isDropHovered {
            border = spec.acceptsFileDrop ? NSColor.systemGreen : NSColor.systemRed
        } else if focused {
            border = accent.withAlphaComponent(0.76)
        } else if isVisible {
            if spec.isLocked {
                border = NSColor.systemOrange.withAlphaComponent(0.46)
            } else {
                border = isDark ? NSColor.white.withAlphaComponent(0.24) : NSColor.black.withAlphaComponent(0.18)
            }
        } else if hasTransientHover {
            border = isDark ? NSColor.white.withAlphaComponent(0.16) : NSColor.black.withAlphaComponent(0.12)
        } else {
            border = isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.06)
        }
        layer.borderColor = ffLayerColor(border, in: effectiveAppearance)
        if glassView == nil {
            let bgAlpha: CGFloat = focused ? 0.94 : (isVisible ? 0.88 : (hasTransientHover ? 0.82 : 0.70))
            layer.backgroundColor = ffLayerColor(
                (isDark ? NSColor.white : NSColor.windowBackgroundColor).withAlphaComponent(bgAlpha),
                in: effectiveAppearance)
        } else {
            layer.backgroundColor = ffLayerColor(NSColor.windowBackgroundColor.withAlphaComponent(0.001),
                                                 in: effectiveAppearance)
        }
        layer.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
        layer.shadowOpacity = focused ? 0.16 : (isVisible ? 0.09 : (offstage ? 0.03 : 0.06))
        layer.shadowRadius = focused ? 6 : (isVisible ? 4 : 2)
        layer.shadowOffset = CGSize(width: 0, height: -2)
        layer.transform = isPressed ? CATransform3DMakeScale(0.97, 0.97, 1) : CATransform3DIdentity
        if let glassView {
            glassView.frame = bounds
            glassView.cornerRadius = max(0, radius)
        }
        actions.commit()
    }

    override func layout() {
        super.layout()
        let b = bounds
        let radius = compact ? b.width / 2 : b.height / 2
        if let glassView {
            glassView.frame = b
            glassView.cornerRadius = max(0, radius)
        }
        let showAction = isActionVisible
        if compact {
            titleField.isHidden = true
            let side: CGFloat = 13
            let rect = NSRect(x: (b.width - side) / 2, y: (b.height - side) / 2, width: side, height: side)
            iconView.isHidden = showAction
            iconView.frame = rect
            actionButton.isHidden = !showAction
            let actionSide: CGFloat = 16
            actionButton.frame = NSRect(x: (b.width - actionSide) / 2,
                                        y: (b.height - actionSide) / 2,
                                        width: actionSide, height: actionSide)
        } else {
            iconView.isHidden = false
            titleField.isHidden = false
            let tight = tightCapsule || b.width < FFPillRailAdaptiveWidth.minPillWidth
            let pad: CGFloat = tight ? 5 : FFPillRailMath.horizontalPadding
            let gap: CGFloat = tight ? 3 : FFPillRailMath.titleGap
            let iconSlot = tight ? FFPillRailMath.iconSize : FFPillRailMath.iconSlot
            let iconSize = FFPillRailMath.iconSize
            iconView.frame = NSRect(x: pad + (iconSlot - iconSize) / 2,
                                    y: (b.height - iconSize) / 2,
                                    width: iconSize, height: iconSize)
            let titleHeight = ceil(titleSize.height)
            let titleX = pad + iconSlot + gap
            let trailing: CGFloat = showAction
                ? FFPillRailMath.closeGap + FFPillRailMath.closeHitSize + FFPillRailMath.closeTrailingInset
                : pad
            let titleW = max(0, b.width - titleX - trailing)
            // 过窄时不显示孤立省略号，悬停浮签仍给出完整名称。
            titleField.isHidden = titleW < 16
            if titleField.isHidden && !showAction {
                iconView.frame.origin.x = (b.width - iconSize) / 2
            }
            titleField.frame = NSRect(x: titleX, y: floor((b.height - titleHeight) / 2),
                                      width: titleW, height: titleHeight)
            actionButton.isHidden = !showAction
            let actionSize = FFPillRailMath.closeHitSize
            actionButton.frame = NSRect(x: b.width - FFPillRailMath.closeTrailingInset - actionSize,
                                        y: (b.height - actionSize) / 2,
                                        width: actionSize, height: actionSize)
        }
        refreshVisualState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshVisualState()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingAreaRef { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshVisualState()
        onHoverChanged?(spec.id, true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshVisualState()
        onHoverChanged?(spec.id, false)
    }

    override func mouseDown(with event: NSEvent) {
        pressedAt = ProcessInfo.processInfo.systemUptime
        if spec.isLocked {
            let token = pressedAt
            DispatchQueue.main.asyncAfter(deadline: .now() + FFCardLockPolicy.holdDuration) { [weak self] in
                guard let self, self.pressedAt == token, NSEvent.pressedMouseButtons & 1 != 0 else { return }
                self.liftPill(at: NSEvent.mouseLocation)
            }
        }
        mouseDownScreenPoint = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        didBeginDrag = false
        isPressed = true
        onPressChanged?(spec.id, true)
        let local = convert(event.locationInWindow, from: nil)
        pressedOnAction = isActionVisible && actionHitRect.contains(local)
        refreshVisualState()
    }

    override func mouseDragged(with event: NSEvent) {
        liftPill(at: window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation)
    }

    private func liftPill(at point: NSPoint) {
        guard let start = mouseDownScreenPoint else { return }
        if !didBeginDrag {
            let dx = point.x - start.x, dy = point.y - start.y
            guard (dx * dx + dy * dy).squareRoot() >= FFPillRailMath.dragLiftThreshold else { return }
            if spec.isLocked {
                guard FFCardLockPolicy.canRelease(held: ProcessInfo.processInfo.systemUptime - pressedAt,
                                                  distance: hypot(dx, dy)),
                      let host = window?.windowController as? MainWindowController,
                      let id = UUID(uuidString: spec.id) else { return }
                host.toggleCardLock(id)
                guard !host.isCardPinned(id) else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            didBeginDrag = true
            isPressed = false
            onPressChanged?(spec.id, false)
            onDragBegan?(spec.id)
            // 本次事件在安装监视器之前发生。后续移动由窗口监视器接管，避免同一帧更新两遍。
            onDragMoved?(spec.id, point)
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownScreenPoint = nil
            isPressed = false
            pressedOnAction = false
            refreshVisualState()
        }
        onPressChanged?(spec.id, false)
        if didBeginDrag {
            didBeginDrag = false
            onDragEnded?(spec.id, NSEvent.mouseLocation)
            return
        }
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        if compact {
            if spec.isFocused {
                if spec.isLocked && spec.canLock { onToggleLock?() }
                else if spec.canClose { onClose?() }
                else { onSelect?() }
            } else { onSelect?() }
            return
        }
        if pressedOnAction && isActionVisible && actionHitRect.contains(local) {
            if spec.isLocked { onToggleLock?() } else { onClose?() }
        } else { onSelect?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRequestContextMenu?(self, event)
    }

    @objc private func handleActionButton() {
        if spec.isLocked { onToggleLock?() } else { onClose?() }
    }

    func handleClickAtForTesting(_ local: NSPoint) {
        if compact {
            guard bounds.contains(local) else { return }
            if spec.isFocused {
                if spec.isLocked && spec.canLock { onToggleLock?() }
                else if spec.canClose { onClose?() } else { onSelect?() }
            } else { onSelect?() }
            return
        }
        if isLockHitAvailable, lockHitRect.contains(local) { onToggleLock?() }
        else if isCloseHitAvailable, closeHitRect.contains(local) { onClose?() }
        else if bounds.contains(local) { onSelect?() }
    }

    // MARK: - 文件拖放

    private func carriesFileURLs(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) == true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard carriesFileURLs(sender) else { return [] }
        setDropHovered(true)
        scheduleHoverActivate()
        return canAcceptFileDrop ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard carriesFileURLs(sender) else { return [] }
        return canAcceptFileDrop ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        hoverActivateWork?.cancel()
        hoverActivateWork = nil
        setDropHovered(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        hoverActivateWork?.cancel()
        hoverActivateWork = nil
        setDropHovered(false)
        guard carriesFileURLs(sender),
              let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        return onDropFileURLs?(spec.id, urls, sender.draggingSourceOperationMask == .copy) ?? false
    }

    private func scheduleHoverActivate() {
        hoverActivateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isDropHovered else { return }
            self.onHoverActivate?(self.spec.id)
        }
        hoverActivateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FFPillRailMath.dropHoverActivateDelay, execute: work)
    }
}

// MARK: - 纯 AppKit 药丸轨道

final class FFPillGhostSlotView: NSView {
    private let shape = CAShapeLayer()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.ff_applyContinuousCorner(12)
        shape.fillColor = NSColor.systemBlue.withAlphaComponent(0.08).cgColor
        shape.strokeColor = NSColor.systemBlue.withAlphaComponent(0.72).cgColor
        shape.lineWidth = 1.5
        shape.lineDashPattern = [4, 3]
        layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError("FFPillGhostSlotView 不支持 IB 初始化") }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        shape.frame = bounds
        shape.path = CGPath(rect: bounds.insetBy(dx: 1, dy: 1), transform: nil)
    }
}

/// 顶栏中部横向药丸轨道：纯 AppKit + CoreAnimation 单层视图树。
final class FFPillRailView: NSView, FFRegionAware {
    var ffRegion: FFRegion { .title }
    private(set) var pills: [FFPillSpec] = []
    private(set) var isCompact = false
    private(set) var isTightCapsule = false
    private(set) var dotDiameter: CGFloat = FFPillRailMath.compactDiameter
    private(set) var dotGap: CGFloat = FFPillRailMath.pillGap
    private(set) var showsAddButton: Bool = true
    let viewportFrame = NSView()
    private(set) var pillViews: [FFPillItemView] = []
    /// 按 spec.id 复用视图；离轨预览过滤掉正在拖的药丸时，原视图仍保留在字典里不销毁。
    private var pillViewsByID: [String: FFPillItemView] = [:]
    let addButton = FFCircleIconButton(frame: .zero)
    var onAddCard: (() -> Void)?
    var onSelectPill: ((String) -> Void)?
    var onClosePill: ((String) -> Void)?
    var onReopenClosedCard: (() -> Void)?
    var canReopenClosedCard: (() -> Bool)?
    var onHoverPillChanged: ((String?) -> Void)?
    var externalHoveredPillID: String? { hoverState.externalID }
    private let hoverState = FFPillRailHoverState()
    private var hoverHintWork: DispatchWorkItem?
    private var hoverHintToken = 0
    private var pointerMonitor: Any?
    var onToggleLockPill: ((String) -> Void)?
    var onDetachPill: ((String) -> Void)?
    var onSlideToPill: ((String) -> Void)?
    var onReplaceLockPill: ((String, Int) -> Void)?
    var onCopyPathPill: ((String) -> Void)?
    private(set) var dropHoverPillID: String?
    var onReorderPill: ((String, Int) -> Void)?
    var onHoverActivatePill: ((String) -> Void)?
    var onDropHoverChanged: ((String, Bool) -> Void)?
    var onDropFileURLs: ((String, [URL], Bool) -> Bool)?
    private(set) var draggedPillID: String?
    private(set) var linkedLiftedOriginPillID: String?
    private(set) var linkedPillGhostIndex: Int?
    let pillGhostView = FFPillGhostSlotView(frame: .zero)
    var pillGhostVisibleForTesting: Bool { !pillGhostView.isHidden && pillGhostView.frame.width > 1 }
    var pillGhostFrameForTesting: NSRect { pillGhostView.frame }
    var currentAddButtonFrameForTesting: NSRect { addButton.frame }
    private(set) var linkedDragPillID: String?
    private(set) var linkedDragOffsetX: CGFloat = 0
    private(set) var linkedPillTargetIndex: Int?
    private(set) var linkedInsertionIndex: Int?
    private(set) var pressedPillID: String?
    private(set) var scrollOffset: CGFloat = 0
    private var revealFocusedPill = true
    private var previousRailWidth: CGFloat = 0
    var hoveredPillID: String? { hoverState.hoveredID }
    private var railTrackingArea: NSTrackingArea?
    private var lockedPillWidths: [String: CGFloat]?
    private let viewportLayer = CAShapeLayer()
    private let lockedLayer = CAShapeLayer()
    private(set) var layoutModel = FFPillRailLayout()
    private(set) var lastSiblingShiftAnimationKeyPathForTesting: String?

    var contentWidth: CGFloat {
        if layoutModel.contentWidth > 0 { return layoutModel.contentWidth }
        guard !pills.isEmpty else { return FFPillRailMath.railPaddingH * 2 }
        var total = FFPillRailMath.railPaddingH * 2
        for spec in pills { total += FFPillRailMath.pillWidth(for: spec, compact: isCompact) }
        total += FFPillRailMath.pillGap * CGFloat(max(0, pills.count - 1))
        return total + FFPillRailMath.compactDiameter + 12
    }
    var isScrollable: Bool { contentWidth > bounds.width + 0.5 }

    override func scrollWheel(with event: NSEvent) {
        guard isScrollable else { return super.scrollWheel(with: event) }
        let delta = event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.scrollingDeltaY
        let maxOffset = max(0, contentWidth - bounds.width)
        let next = min(max(0, scrollOffset - delta), maxOffset)
        guard abs(next - scrollOffset) > 0.5 else { return }
        scrollOffset = next
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setDropHover(_ id: String?) {
        dropHoverPillID = id
        for view in pillViews { view.setDropHovered(view.spec.id == id) }
    }

    func hideHoverTipImmediately() {
        cancelHoverHintWork()
        FFTooltipWidget.shared.hideImmediately()
    }

    var hoverTipTextForTesting: String { FFTooltipWidget.shared.tipText }
    var isHoverTipVisibleForTesting: Bool { FFTooltipWidget.shared.isPresented }
    var hoverTipFrameForTesting: NSRect { FFTooltipWidget.shared.frame }
    var hoverTipPanelForTesting: FFPillHoverTipPanel? { FFTooltipWidget.shared }
    var linkedLiftedOriginPillIDForTesting: String? { linkedLiftedOriginPillID }
    var linkedPillGhostIndexForTesting: Int? { linkedPillGhostIndex }
    func setPillHoveredForTesting(_ id: String, _ hovered: Bool) {
        pillViews.first(where: { $0.spec.id == id })?.setHoveredForTesting(hovered)
    }

    func setHoveredPillForTesting(_ id: String?) {
        setHoveredPillForTesting(id, immediate: true)
    }

    func setHoveredPillForTesting(_ id: String?, immediate: Bool) {
        hoverState.setHovered(id)
        onHoverPillChanged?(id)
        guard let id else { clearTransientHoverStates(); return }
        if immediate { applyTooltipNow(hoveredID: id) }
        else { scheduleTooltip(for: id, delay: 0.25, validatePointer: false) }
    }

    func beginDragForTesting(pillID: String) {
        draggedPillID = pillID
        pressedPillID = nil
        hideHoverTipImmediately()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// 真实协调器入口测试：复刻 onDragBegan 闭包，但允许显式指定屏幕起点。
    @discardableResult
    func beginCoordinatedDragForTesting(pillID: String, screenPoint: NSPoint) -> Bool {
        guard let view = pillViewsByID[pillID] ?? pillViews.first(where: { $0.spec.id == pillID }) else {
            return false
        }
        clearTransientHoverStates()
        let spec = view.spec
        let began = FFLinkedCardDragCoordinator.shared.begin(
            fromPill: pillID, title: spec.title, icon: spec.icon,
            isLocked: spec.isLocked, screenPoint: screenPoint,
            sourceRail: self,
            sourceController: window?.windowController as? MainWindowController,
            sourceWindow: window)
        if began {
            draggedPillID = pillID
            lockedPillWidths = nil
        }
        return began
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFPillRailView 不支持 IB 初始化") }

    private func setupUI() {
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = ffLayerColor(NSColor.windowBackgroundColor.withAlphaComponent(0.001),
                                              in: effectiveAppearance)
        viewportLayer.isHidden = true
        viewportLayer.opacity = 0
        viewportLayer.path = nil
        lockedLayer.isHidden = true
        lockedLayer.opacity = 0
        lockedLayer.path = nil
        layer?.addSublayer(viewportLayer)
        layer?.addSublayer(lockedLayer)
        viewportFrame.isHidden = true
        addSubview(viewportFrame)
        pillGhostView.isHidden = true
        addSubview(pillGhostView)
        addButton.alphaValue = 1
        addButton.setCompact(true)
        addButton.setIcon(.plus)
        addButton.tooltipText = "新建目录卡片 (⌘T)"
        addButton.target = self
        addButton.action = #selector(handleAddCard)
        addSubview(addButton)
    }

    @objc private func handleAddCard() { onAddCard?() }

    /// 强调色或深浅外观变更时同步视口外框与全部药丸的描边/填充色，
    /// 避免外框停留在旧强调色、与新焦点药丸叠出双色包裹。
    func refreshAppearance() {
        let actions = ScopedCAActionDisabler()
        viewportLayer.fillColor = ffLayerColor(FFAccent.current.withAlphaComponent(0.06), in: effectiveAppearance)
        viewportLayer.strokeColor = ffLayerColor(FFAccent.current.withAlphaComponent(0.34), in: effectiveAppearance)
        lockedLayer.fillColor = ffLayerColor(NSColor.systemOrange.withAlphaComponent(0.08), in: effectiveAppearance)
        lockedLayer.strokeColor = ffLayerColor(NSColor.systemOrange.withAlphaComponent(0.42), in: effectiveAppearance)
        actions.commit()
        for view in pillViews { view.refreshVisualState() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    var pillFramesForTesting: [NSRect] { layoutModel.pillFrames }
    var viewportFrameRectForTesting: NSRect? { layoutModel.viewportFrames.first }
    var viewportFramesForTesting: [NSRect] { layoutModel.viewportFrames }
    var pillVisibilityForTesting: [Bool] { pills.map { $0.isVisibleCard } }
    var addFrameForTesting: NSRect { layoutModel.addFrame }
    var addButtonForTesting: FFCircleIconButton { addButton }
    var pillTitles: [String] { pillViews.map { $0.titleText } }
    var viewportFrameVisible: Bool { !layoutModel.viewportFrames.isEmpty }
    var pillIconNamesForTesting: [FFIconName] { pillViews.map(\.spec.icon) }
    var visibleCardPillCount: Int { pills.filter { $0.isVisibleCard }.count }
    var viewportLayersHiddenForTesting: Bool { viewportLayer.opacity == 0 && lockedLayer.opacity == 0 }

    func update(pills newPills: [FFPillSpec], compact: Bool,
                dotDiameter: CGFloat = FFPillRailMath.compactDiameter,
                dotGap: CGFloat = FFPillRailMath.pillGap,
                showsAddButton: Bool = true,
                tightCapsule: Bool = false) {
        if pills == newPills, isCompact == compact, isTightCapsule == tightCapsule,
           abs(self.dotDiameter - dotDiameter) < 0.25,
           abs(self.dotGap - dotGap) < 0.25,
           self.showsAddButton == showsAddButton { return }
        let oldFocusedID = pills.first(where: { $0.isFocused })?.id
        let newFocusedID = newPills.first(where: { $0.isFocused })?.id
        pills = newPills
        isCompact = compact
        isTightCapsule = tightCapsule
        self.dotDiameter = dotDiameter
        self.dotGap = dotGap
        self.showsAddButton = showsAddButton
        addButton.isHidden = !showsAddButton
        rebuildIfNeeded()
        needsLayout = true
        if oldFocusedID != newFocusedID {
            revealFocusedPill = true
            clearTransientHoverStates()
        }
    }

    func setExternalHoveredPill(_ id: String?) {
        hoverState.setExternalID(id)
        for view in pillViews {
            view.isExternallyHovered = (view.spec.id == id)
        }
    }

    func setLinkedLiftedOriginPill(_ id: String?) {
        guard linkedLiftedOriginPillID != id else { return }
        linkedLiftedOriginPillID = id
        for view in pillViews {
            view.isLiftedOrigin = (view.spec.id == id && linkedDragPillID != id)
            view.alphaValue = view.isLiftedOrigin ? 0 : 1
        }
    }

    func setLinkedPillGhostIndex(_ index: Int?) {
        guard linkedPillGhostIndex != index else { return }
        linkedPillGhostIndex = index
        needsLayout = true
    }

    func setLinkedDragStage(pillID: String?, offsetX: CGFloat = 0, targetIndex: Int? = nil) {
        let changed = linkedDragPillID != pillID
            || abs(linkedDragOffsetX - offsetX) > 0.01
            || linkedPillTargetIndex != targetIndex
        guard changed else { return }
        linkedDragPillID = pillID
        linkedDragOffsetX = offsetX
        linkedPillTargetIndex = targetIndex
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setLinkedInsertionIndex(_ index: Int?) {
        guard linkedInsertionIndex != index else { return }
        linkedInsertionIndex = index
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func pillShiftOffsetsForTesting() -> [String: CGFloat] {
        var result: [String: CGFloat] = [:]
        let frames = layoutModel.pillFrames
        for (index, spec) in pills.enumerated() where frames.indices.contains(index) {
            result[spec.id] = linkedSiblingShift(for: index, frames: frames)
        }
        return result
    }

    private func linkedSiblingShift(for index: Int, frames: [CGRect]) -> CGFloat {
        guard frames.indices.contains(index) else { return 0 }
        if let draggedID = linkedDragPillID,
           let sourceIndex = pills.firstIndex(where: { $0.id == draggedID }),
           let target = linkedPillTargetIndex,
           frames.indices.contains(sourceIndex) {
            let pitch = frames[sourceIndex].width + (isCompact ? dotGap : FFPillRailMath.pillGap)
            if sourceIndex < target, index > sourceIndex, index <= target { return -pitch }
            if sourceIndex > target, index >= target, index < sourceIndex { return pitch }
            return 0
        }
        if let target = linkedInsertionIndex {
            let pitch = (frames.first?.width ?? 68) + (isCompact ? dotGap : FFPillRailMath.pillGap)
            return index >= target ? pitch : 0
        }
        return 0
    }

    private func freezeCurrentPillWidthsForClose() {
        guard pointerIsInsideRail(), !isCompact, lockedPillWidths == nil else { return }
        var widths: [String: CGFloat] = [:]
        for (index, spec) in pills.enumerated() where layoutModel.pillWidths.indices.contains(index) {
            widths[spec.id] = layoutModel.pillWidths[index]
        }
        lockedPillWidths = widths
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = railTrackingArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.inVisibleRect, .activeInActiveApp, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        railTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {}
    override func mouseExited(with event: NSEvent) {
        guard !pointerIsInsideRail() else { return }
        clearTransientHoverStates()
        guard lockedPillWidths != nil else { return }
        lockedPillWidths = nil
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func wirePillView(_ view: FFPillItemView) {
        let id = view.spec.id
        view.onSelect = { [weak self] in self?.onSelectPill?(id) }
        view.onClose = { [weak self] in
            self?.freezeCurrentPillWidthsForClose()
            self?.onClosePill?(id)
        }
        view.onToggleLock = { [weak self] in self?.onToggleLockPill?(id) }
        view.onDetach = { [weak self] in self?.onDetachPill?(id) }
        view.onSlideTo = { [weak self] in self?.onSlideToPill?(id) }
        view.onReplaceLock = { [weak self] slot in self?.onReplaceLockPill?(id, slot) }
        view.onCopyPath = { [weak self] in self?.onCopyPathPill?(id) }
        view.onPressChanged = { [weak self] id, pressed in
            guard let self else { return }
            if pressed { self.clearTransientHoverStates() }
            self.pressedPillID = pressed ? id : (self.pressedPillID == id ? nil : self.pressedPillID)
            (self.pillViewsByID[id] ?? self.pillViews.first(where: { $0.spec.id == id }))?.setPressed(pressed)
        }
        view.onDragBegan = { [weak self, weak view] id in
            guard let self, let view else { return }
            self.clearTransientHoverStates()
            let spec = view.spec
            guard self.window != nil else {
                self.draggedPillID = id
                self.pressedPillID = nil
                self.hideHoverTipImmediately()
                return
            }
            let began = FFLinkedCardDragCoordinator.shared.begin(
                fromPill: id, title: spec.title, icon: spec.icon,
                isLocked: spec.isLocked, screenPoint: view.mouseDownScreenPoint ?? NSEvent.mouseLocation,
                sourceRail: self,
                sourceController: self.window?.windowController as? MainWindowController,
                sourceWindow: self.window)
            guard began else { return }
            self.draggedPillID = id
            self.lockedPillWidths = nil
        }
        view.onDragMoved = { _, screenPoint in
            FFLinkedCardDragCoordinator.shared.update(screenPoint: screenPoint)
        }
        view.onDragEnded = { [weak self] id, point in
            guard let self else { return }
            let coord = FFLinkedCardDragCoordinator.shared
            let wasCoordinating = coord.isDraggingForTesting
            if wasCoordinating { coord.finish(screenPoint: point) }
            if !wasCoordinating, self.window == nil {
                guard let sourceIndex = self.pillViews.firstIndex(where: { $0.spec.id == id }) else { return }
                var insertion = 0
                for view in self.pillViews where view.spec.id != id {
                    if point.x > view.frame.midX { insertion += 1 }
                }
                if insertion != sourceIndex { self.onReorderPill?(id, insertion) }
            }
            self.draggedPillID = nil
            self.pressedPillID = nil
            self.needsLayout = true
            self.layoutSubtreeIfNeeded()
        }
        view.onHoverActivate = { [weak self] id in self?.onHoverActivatePill?(id) }
        view.onHoverChanged = { [weak self] id, inside in
            self?.handleHoverChanged(id: id, inside: inside)
        }
        view.onRequestContextMenu = { [weak self] item, event in
            self?.presentContextMenu(for: item, event: event)
        }
        view.onDropHoverChanged = { [weak self] id, hovered in
            guard let self else { return }
            self.dropHoverPillID = hovered ? id : (self.dropHoverPillID == id ? nil : self.dropHoverPillID)
            self.onDropHoverChanged?(id, hovered)
        }
        view.onDropFileURLs = { [weak self] id, urls, forceCopy in
            self?.onDropFileURLs?(id, urls, forceCopy) ?? false
        }
    }

    private func pruneRetiredPillViews() {
        let liveIDs = Set(pills.map(\.id))
        let activeDragIDs = Set([draggedPillID, linkedDragPillID, linkedLiftedOriginPillID].compactMap { $0 })
        for (id, view) in pillViewsByID where !liveIDs.contains(id) && !activeDragIDs.contains(id) {
            view.removeFromSuperview()
            pillViewsByID.removeValue(forKey: id)
        }
    }

    /// 协调器收尾：清理拖拽标记；源视图延迟到下一次重建/下一拍再回收。
    func clearDragInteractionState() {
        draggedPillID = nil
        pressedPillID = nil
        linkedDragPillID = nil
        linkedDragOffsetX = 0
        linkedPillTargetIndex = nil
        linkedInsertionIndex = nil
        linkedLiftedOriginPillID = nil
        // 拖拽收尾必须同时清掉悬停/外部悬停残留：鼠标在拖拽期间可能压在某枚药丸上，
        // 视图被重建后那份 isHovered 会一直挂着（QA 曾见 strayHover=1）。
        hoverState.setHovered(nil)
        hoverState.setExternalID(nil)
        for view in pillViews {
            view.setHoveredForTesting(false)
        }
        hideHoverTipImmediately()
        needsLayout = true
        layoutSubtreeIfNeeded()
        pruneRetiredPillViews()
    }

    private func rebuildIfNeeded() {
        for view in pillViews { pillViewsByID[view.spec.id] = view }
        let newIDs = pills.map(\.id)
        let sameShape = pillViews.map(\.spec.id) == newIDs
        if sameShape {
            for (view, spec) in zip(pillViews, pills) {
                view.update(spec: spec, compact: isCompact, tightCapsule: isTightCapsule, dotDiameter: dotDiameter)
            }
            pruneRetiredPillViews()
            return
        }
        var ordered: [FFPillItemView] = []
        ordered.reserveCapacity(pills.count)
        for spec in pills {
            if let existing = pillViewsByID[spec.id] {
                existing.update(spec: spec, compact: isCompact, tightCapsule: isTightCapsule, dotDiameter: dotDiameter)
                existing.isHidden = false
                existing.alphaValue = 1
                ordered.append(existing)
            } else {
                let view = FFPillItemView(spec: spec, compact: isCompact)
                view.update(spec: spec, compact: isCompact, tightCapsule: isTightCapsule, dotDiameter: dotDiameter)
                wirePillView(view)
                pillViewsByID[spec.id] = view
                addSubview(view, positioned: .above, relativeTo: viewportFrame)
                ordered.append(view)
            }
        }
        pillViews = ordered
        // 离轨预览过滤掉被拖药丸时，只要仍在拖，就保留其视图实例（隐藏不销毁）。
        let liveIDs = Set(newIDs)
        let activeDragIDs = Set([draggedPillID, linkedDragPillID, linkedLiftedOriginPillID].compactMap { $0 })
        for (id, view) in pillViewsByID where !liveIDs.contains(id) {
            if activeDragIDs.contains(id) {
                view.isHidden = true
                view.alphaValue = 0
            } else {
                view.removeFromSuperview()
                pillViewsByID.removeValue(forKey: id)
            }
        }
    }
    private func handleHoverChanged(id: String, inside: Bool) {
        if inside {
            hoverState.setHovered(id)
            onHoverPillChanged?(id)
            scheduleTooltip(for: id, delay: 0.25, validatePointer: true)
        } else if hoverState.hoveredID == id {
            hoverState.setHovered(nil)
            onHoverPillChanged?(nil)
            if pointerIsInsideRail() {
                // 药丸间滑动：指针仍在轨内，保留可见浮窗，等待相邻药丸进入后零延迟切位。
                cancelHoverHintWork()
                if FFTooltipWidget.shared.state == .pendingShow {
                    FFTooltipWidget.shared.cancelPending()
                }
            } else {
                clearTransientHoverStates()
            }
        }
    }

    func clearTransientHoverStates() {
        hoverState.setHovered(nil)
        hoverState.setHint(nil)
        hoverState.setExternalID(nil)
        for view in pillViews { view.clearTransientHoverState() }
        onHoverPillChanged?(nil)
        cancelHoverHintWork()
        FFTooltipWidget.shared.hideImmediately()
    }

    private func cancelHoverHintWork() {
        hoverHintToken += 1
        hoverHintWork?.cancel()
        hoverHintWork = nil
    }

    func tooltipPayloadForTesting(for hoveredID: String) -> FFTooltipPayload? {
        tooltipPayload(for: hoveredID)
    }

    private func tooltipPayload(for hoveredID: String) -> FFTooltipPayload? {
        guard draggedPillID == nil,
              let index = pills.firstIndex(where: { $0.id == hoveredID }),
              layoutModel.pillFrames.indices.contains(index) else { return nil }
        let spec = pills[index]
        guard !spec.title.isEmpty else { return nil }
        let subtitle = spec.subtitle.isEmpty
            ? (spec.acceptsFileDrop ? "文件夹" : "卡片") : spec.subtitle
        return FFTooltipPayload(spec: spec, frame: layoutModel.pillFrames[index],
                                title: spec.title, subtitle: subtitle)
    }

    private func pointerRailPoint() -> NSPoint? {
        guard let window else { return nil }
        return convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }

    private func pointerIsInsideRail() -> Bool {
        guard let local = pointerRailPoint() else { return false }
        return bounds.contains(local)
    }

    private func pointerIsInsidePill(_ id: String) -> Bool {
        guard let local = pointerRailPoint() else { return false }
        return containsPointer(local, inPill: id)
    }

    func containsPointer(_ local: NSPoint, inPill id: String) -> Bool {
        guard bounds.contains(local),
              let view = pillViewsByID[id] ?? pillViews.first(where: { $0.spec.id == id }),
              view.window != nil, !view.isHidden, view.alphaValue > 0.01 else { return false }
        return view.bounds.contains(view.convert(local, from: self))
    }

    private func scheduleTooltip(for hoveredID: String, delay: TimeInterval, validatePointer: Bool) {
        guard let payload = tooltipPayload(for: hoveredID) else {
            hoverState.setHint(nil)
            FFTooltipWidget.shared.hideImmediately()
            return
        }
        hoverState.setHint((payload.title, payload.frame.midX))
        guard let window else {
            FFTooltipWidget.shared.hideImmediately()
            return
        }
        // Chrome 语义：已可见时切换相邻药丸零延迟原地更新，不先隐藏再等 250ms。
        if FFTooltipWidget.shared.state == .visible {
            presentTooltip(payload: payload)
            return
        }
        cancelHoverHintWork()
        let screenRect = window.convertToScreen(convert(payload.frame, to: nil))
        FFTooltipWidget.shared.schedulePendingShow(
            title: payload.title, icon: payload.spec.icon, subtitle: payload.subtitle,
            anchorRect: screenRect,
            visibleFrame: window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame,
            windowFrame: window.frame, parentWindow: window, delay: delay,
            validate: validatePointer ? { [weak self] in
                self?.pointerIsInsidePill(hoveredID) ?? false
            } : nil)
    }

    private func applyTooltipNow(hoveredID: String) {
        cancelHoverHintWork()
        guard let payload = tooltipPayload(for: hoveredID) else {
            hoverState.setHint(nil)
            FFTooltipWidget.shared.hideImmediately()
            return
        }
        hoverState.setHint((payload.title, payload.frame.midX))
        presentTooltip(payload: payload)
    }

    private func presentTooltip(payload: FFTooltipPayload) {
        guard let window else { FFTooltipWidget.shared.hideImmediately(); return }
        let screenRect = window.convertToScreen(convert(payload.frame, to: nil))
        FFTooltipWidget.shared.show(
            title: payload.title, icon: payload.spec.icon, subtitle: payload.subtitle,
            anchorRect: screenRect,
            visibleFrame: window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame,
            windowFrame: window.frame, parentWindow: window)
    }
    private func presentContextMenu(for hitView: FFPillItemView, event: NSEvent) {
        let titles = FFDynamicContextMenuBuilder.Titles.self
        let spec = hitView.spec
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in FFDynamicContextMenuBuilder.items(for: .topbarCardPill(cardIndex: 0)) {
            if item.role == .separator { menu.addItem(.separator()); continue }
            if item.title == titles.lockToLeft, spec.isLocked || !spec.canLock { continue }
            if item.title == titles.unlockFromLeft, !spec.isLocked { continue }
            let action: (() -> Void)?
            switch item.title {
            case titles.slideToCard: action = hitView.onSlideTo
            case titles.lockToLeft, titles.unlockFromLeft: action = hitView.onToggleLock
            case titles.detachCard: action = hitView.onDetach
            case titles.copyPath: action = hitView.onCopyPath
            case titles.reopenClosedCard: action = onReopenClosedCard
            case titles.closeCard: action = hitView.onClose
            default: action = nil
            }
            guard let action else { continue }
            let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            if item.title == titles.reopenClosedCard {
                menuItem.keyEquivalent = item.keyEquivalent
                menuItem.keyEquivalentModifierMask = [.command, .shift]
                menuItem.isEnabled = canReopenClosedCard?() ?? false
            }
            if item.title == titles.lockToLeft { menuItem.isEnabled = spec.canLock }
            menuItem.representedObject = MenuActionBox(action)
            menuItem.target = self
            menuItem.action = #selector(handleMenuItem(_:))
            menu.addItem(menuItem)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: hitView)
    }

    static func lockSlotLabel(_ slot: Int) -> String {
        let letters = ["A", "B", "C", "D"]
        return letters.indices.contains(slot) ? letters[slot] : "\(slot + 1)"
    }

    @objc private func handleMenuItem(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuActionBox)?.action()
    }

    private final class MenuActionBox: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        func resolve(_ scrollOffset: CGFloat) -> FFPillRailLayout {
            FFPillRailLayout.compute(pills: pills,
                                               compact: isCompact,
                                               railHeight: bounds.height,
                                               scrollOffset: scrollOffset,
                                               availableWidth: bounds.width,
                                               expandedPillID: nil,
                                               lockedPillWidths: lockedPillWidths,
                                               dotDiameter: dotDiameter,
                                               dotGap: dotGap,
                                               showsAddButton: showsAddButton)
        }
        layoutModel = resolve(scrollOffset)
        let maxOffset = max(0, layoutModel.contentWidth - bounds.width)
        var offset = min(max(0, scrollOffset), maxOffset)
        if revealFocusedPill || previousRailWidth != bounds.width {
            if let i = pills.firstIndex(where: { $0.isFocused }), layoutModel.pillFrames.indices.contains(i) {
                let frame = layoutModel.pillFrames[i].offsetBy(dx: scrollOffset, dy: 0)
                let margin = FFPillRailMath.railPaddingH
                offset = max(offset, frame.maxX + margin - bounds.width)
                offset = min(offset, frame.minX - margin)
            }
            previousRailWidth = bounds.width
            revealFocusedPill = false
        }
        offset = min(maxOffset, max(0, offset))
        if offset != scrollOffset {
            scrollOffset = offset
            layoutModel = resolve(offset)
        }
        let coordinatorDragging = FFLinkedCardDragCoordinator.shared.isDraggingForTesting
        let dragActive = coordinatorDragging || draggedPillID != nil || linkedDragPillID != nil
        let actions = ScopedCAActionDisabler()
        viewportLayer.frame = bounds
        lockedLayer.frame = bounds
        viewportLayer.path = nil
        lockedLayer.path = nil
        viewportLayer.isHidden = true
        lockedLayer.isHidden = true
        viewportLayer.opacity = 0
        lockedLayer.opacity = 0
        // 超量时裁掉两端越界内容，拖动时允许标签越出轨道。
        layer?.masksToBounds = isScrollable && !dragActive
        actions.commit()
        for (offset, view) in pillViews.enumerated() {
            guard layoutModel.pillFrames.indices.contains(offset) else { continue }
            var frame = layoutModel.pillFrames[offset]
            let isDragged = linkedDragPillID == view.spec.id
            if isDragged {
                frame.origin.x += linkedDragOffsetX
            } else {
                frame.origin.x += linkedSiblingShift(for: offset, frames: layoutModel.pillFrames)
            }
            let oldFrame = view.frame
            let needsMove = oldFrame != frame
            if needsMove {
                view.frame = frame
                if !isDragged, linkedDragPillID != nil || linkedInsertionIndex != nil {
                    lastSiblingShiftAnimationKeyPathForTesting = "position.x"
                }
                if !isDragged, linkedDragPillID != nil || linkedInsertionIndex != nil,
                   !MainWindowController.isRunningTests, !FFAccessibilityDisplay.reduceMotion, view.window != nil {
                    // AppKit 层 anchorPoint 默认 (0,0)：position.x 即 frame.minX。
                    // 只动画 X，严禁触碰 position.y，兄弟药丸恒守同一水平基线。
                    let anim = CASpringAnimation(keyPath: "position.x")
                    anim.mass = 1; anim.stiffness = 320; anim.damping = 26
                    anim.fromValue = NSNumber(value: Double(view.layer?.presentation()?.position.x ?? oldFrame.minX))
                    anim.toValue = NSNumber(value: Double(frame.minX))
                    anim.duration = anim.settlingDuration
                    view.layer?.add(anim, forKey: "ff.pill.siblingShift")
                }
            }
            view.isHidden = !dragActive && (frame.maxX < 0 || frame.minX > bounds.width)
            view.layer?.zPosition = isDragged ? 1000 : 0
            if isDragged {
                view.layer?.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
                view.layer?.shadowOpacity = 0.22
                view.layer?.shadowRadius = 9
                view.layer?.shadowOffset = CGSize(width: 0, height: -3)
            }
            view.isLiftedOrigin = (linkedLiftedOriginPillID == view.spec.id && !isDragged)
            view.alphaValue = view.isLiftedOrigin ? 0 : 1
        }
        layoutPillGhostAndAddButton()
        addButton.isHidden = !showsAddButton
        addButton.alphaValue = 1
        viewportFrame.frame = layoutModel.viewportFrame ?? .zero
    }

    private func layoutPillGhostAndAddButton() {
        let frames = layoutModel.pillFrames
        if let idx = linkedInsertionIndex ?? linkedPillGhostIndex {
            let gap = FFPillRailMath.pillGap
            let firstSpec = pills.first ?? FFPillSpec(id: "g", title: "g")
            let w = frames.first?.width ?? (isCompact ? dotDiameter : FFPillRailMath.pillWidth(for: firstSpec, compact: isCompact))
            let h = max(22, min(30, bounds.height - 12))
            let x: CGFloat
            if frames.indices.contains(idx) { x = frames[idx].minX }
            else if let last = frames.last { x = last.maxX + gap }
            else { x = 6 }
            pillGhostView.frame = NSRect(x: x, y: (bounds.height - h) / 2, width: max(24, w), height: h)
            pillGhostView.isHidden = false
            pillGhostView.needsDisplay = true
            addSubview(pillGhostView, positioned: .below, relativeTo: nil)
        } else {
            pillGhostView.isHidden = true
        }
        var buttonFrame = layoutModel.addFrame
        if !pillGhostView.isHidden && buttonFrame.intersects(pillGhostView.frame) {
            buttonFrame.origin.x = max(buttonFrame.minX, pillGhostView.frame.maxX + FFPillRailMath.pillGap)
        }
        for v in pillViews where !v.isHidden && v.frame.intersects(buttonFrame) {
            buttonFrame.origin.x = max(buttonFrame.minX, v.frame.maxX + FFPillRailMath.pillGap)
        }
        addButton.frame = buttonFrame
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            if let monitor = pointerMonitor {
                NSEvent.removeMonitor(monitor)
                pointerMonitor = nil
            }
            hideHoverTipImmediately()
            NotificationCenter.default.removeObserver(self)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { hideHoverTipImmediately(); return }
        if pointerMonitor == nil {
            pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
                guard let self else { return event }
                MainActor.assumeIsolated {
                    _ = self
                    FFTooltipWidget.shared.updatePointer(screenPoint: NSEvent.mouseLocation)
                }
                return event
            }
        }
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleWindowLostFocus),
                                               name: NSWindow.didResignKeyNotification,
                                               object: window)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleWindowLostFocus),
                                               name: NSWindow.willCloseNotification,
                                               object: window)
    }

    @objc private func handleWindowLostFocus() { clearTransientHoverStates() }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let monitor = pointerMonitor { NSEvent.removeMonitor(monitor) }
    }
}

extension FFPillRailView {
    func isEmptyOverviewArea(_ point: NSPoint) -> Bool {
        guard bounds.contains(convert(point, from: nil)), !isHiddenOrHasHiddenAncestor else { return false }
        return !([addButton as NSView] + pillViews.map { $0 as NSView }).contains {
            !$0.isHidden && $0.bounds.contains($0.convert(point, from: nil))
        }
    }
}
