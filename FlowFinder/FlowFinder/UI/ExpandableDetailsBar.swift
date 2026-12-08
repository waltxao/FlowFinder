import Cocoa
// E02：245pt 展开卡的详情大卡是 SwiftUI 视图（NSHostingView + Binding）。
import SwiftUI
import Defaults
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import PDFKit

/// 详情栏拖拽条：一段透明热区 + 悬停光标 + 拖拽回调。
/// 上边缘调高（垂直）与内部两条分界线（水平，带 1pt 可见线）共用。
/// 不用 NSSplitView：分隔样式与圆角卡片浮层难融合，且项目有布局约束风险史（设计文档方案 A）。
/// internal：布局回归测试经 @testable 访问 divider 属性需要类型可见（internal 属性不能暴露 fileprivate 类型）
class FFDetailsDragStrip: NSView {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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
            lineView.layer?.backgroundColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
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
    /// F01：光标栈归属标记 —— 只在自己推入过光标时才恢复箭头。
    private var pushedCursor = false

    /// 推入本视图的光标并记归属（杜绝无条件写全局光标）。
    private func pushOwnCursor() {
        cursor.set()
        pushedCursor = true
    }

    /// 仅当光标是本视图推入的才恢复箭头。
    private func restoreOwnCursorIfNeeded() {
        guard pushedCursor else { return }
        pushedCursor = false
        NSCursor.arrow.set()
    }

    /// 松手后鼠标已经不在热区内 → 立刻恢复箭头，杜绝拖完卡在 resize 光标。
    private func restoreOwnCursorIfPointerOutside() {
        guard let window else { restoreOwnCursorIfNeeded(); return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) { pushedCursor = true } else { restoreOwnCursorIfNeeded() }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        pushOwnCursor()
        if lineView.superview != nil {
            lineView.layer?.backgroundColor = FFAccent.current.withAlphaComponent(0.6).cgColor
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        // 拖拽中途划出热区保持光标与亮线（终审 Minor 7），松开鼠标后恢复正常重置
        guard !isDragging else { return }
        restoreOwnCursorIfNeeded()
        if lineView.superview != nil {
            lineView.layer?.backgroundColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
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
        // F01：拖完指针若已在热区外，立刻归还光标（否则停在上下箭头）。
        restoreOwnCursorIfPointerOutside()
    }
}

// MARK: - 小白条拉手（2026-10-23 D-02）

/// 详情栏顶部居中的白色胶囊：点击切换折叠/展开，拖动 1:1 调高。
/// 位移 < 4pt 视为点击；≥ 4pt 视为拖动。箭头按钮已移除。
final class FFDetailsGripHandle: NSView {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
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
        capsule.ff_applyContinuousCorner(2)
        // P7：初值也按当前外观解析，随后 refreshAppearance() 逐次重刷（深色下绝不能留白色）。
        capsule.backgroundColor = ffLayerColor(NSColor.white.withAlphaComponent(0.94), in: effectiveAppearance)
        capsule.borderColor = ffLayerColor(NSColor.black.withAlphaComponent(0.14), in: effectiveAppearance)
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
        capsule.backgroundColor = ffLayerColor(palette.handleFill, in: effectiveAppearance)
        capsule.borderColor = ffLayerColor(isDark ? NSColor.white.withAlphaComponent(0.12)
                                                  : NSColor.black.withAlphaComponent(0.14),
                                          in: effectiveAppearance)
        capsule.shadowOpacity = isDark ? 0.35 : 0.22
    }

    /// P7：外观切换必须重刷手柄胶囊（否则深色下仍是白色小药丸）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    /// F01：光标栈归属标记。只有本拉手推入过 resizeUpDown，离开时才恢复箭头；
    /// 旧实现无条件 arrow.set()，会把卡片圆钮的 pointingHand 一起擦掉。
    private var pushedCursor = false

    private func restoreOwnCursorIfNeeded() {
        guard pushedCursor else { return }
        pushedCursor = false
        NSCursor.arrow.set()
    }

    /// 松手后指针已不在本视图内 → 立即归还光标，杜绝拖完停在上下箭头。
    private func restoreOwnCursorIfPointerOutside() {
        guard let window else { restoreOwnCursorIfNeeded(); return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(point) { pushedCursor = true } else { restoreOwnCursorIfNeeded() }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
        NSCursor.resizeUpDown.set()
        pushedCursor = true
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let palette = FFDetailsCardPalette.palette(isDark: isDark)
        capsule.backgroundColor = ffLayerColor(palette.handleFill.blended(withFraction: 0.12, of: .white) ?? palette.handleFill,
                                               in: effectiveAppearance)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard !isDragging else { return }
        isHovering = false
        restoreOwnCursorIfNeeded()
        refreshAppearance()
    }

    override var mouseDownCanMoveWindow: Bool { false }

    // R1/T11：无障碍值域跟着 v0.8.1 Task 2.1 的两档（40 / 168）走。
    // 旧的 54 / 240 是三档时代的残留，读屏会报出不存在的档位。
    override func accessibilityValue() -> Any? {
        Int(valueProvider?() ?? FFDetailsTier.collapsed.height)
    }
    override func accessibilityMinValue() -> Any? { FFDetailsTier.collapsed.height }
    override func accessibilityMaxValue() -> Any? { FFDetailsTier.expanded.height }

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
        // F01：拖/点结束后指针若已离开拉手，立即归还光标。
        restoreOwnCursorIfPointerOutside()
    }
}


// MARK: - 图标缩放手柄（2026-10-23 D-04 A）

/// 图标右下角的圆形缩放手柄：拖动连续缩放；点击不处理。
final class FFIconResizeHandle: NSView {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var onDrag: ((CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?

    private var dragStart: CGPoint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.ff_applyContinuousCorner(8)
        layer?.backgroundColor = ffLayerColor(NSColor.windowBackgroundColor.withAlphaComponent(0.92), in: effectiveAppearance)
        layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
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
        layer?.backgroundColor = ffLayerColor(palette.handleFill, in: effectiveAppearance)
        layer?.borderColor = ffLayerColor(palette.border, in: effectiveAppearance)
    }

    /// P7：外观切换重刷（否则深色下缩放手柄仍是浅色底）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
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
///
/// P6：全仓唯一实现（internal 而非 private）——设置页 AI 分区、总览浮层、
/// 查重卡、SMB 面板、搜索过滤侧栏都复用同一个类，避免各写一份口径漂移。
final class FFFlippedDocumentView: NSView {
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


// MARK: - 240 确认稿 A 的卡内布局（大预览 + 双列字段 + 标签 + 说明）
class ExpandableDetailsBar: NSView, FFRegionAware {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var noteTokens: [FFNoteSelectorToken] = []

    /// F05：展开大卡顶部圆钮的真实出口（剪切 / 粘贴 / 移动到）。
    /// 由 MainWindowController 接到既有菜单动作；nil = 未接线（展开态点击也不会崩）。
    var onInspectorCut: (() -> Void)?
    var onInspectorPaste: (() -> Void)?
    var onInspectorMoveTo: (() -> Void)?
    /// N06（2026-12-02）：展开卡 / 态 3「移动到」带上目标目录路径的出口。
    /// 目标来自卡池（同屏可见 + 轨道堆叠），点一行就把 id 带出去；
    /// 宿主接到 performCrossPaneOperation(destPath:sourceSlot:)。
    var onInspectorMoveToTarget: ((String) -> Void)?
    /// L04（Plan 09 · M2）：展开卡缩略图单击 → 在卡片流里开一张**预览卡**。
    /// 参数是「可预览文件全集 + 当前索引」，由控制器接到真实预览卡链路。
    /// 不用系统 QuickLook：那是盖在全屏上的浮层，用户点的是卡内缩略图，
    /// 期望在卡片流里得到一张能锁住并排看的新卡。
    var onOpenPreviewCard: (([String], Int) -> Void)?
    /// N06：「选择其他文件夹…」出口 —— 目标不在任何卡里时由宿主弹 NSOpenPanel。
    var onInspectorChooseFolder: (() -> Void)?

    /// N01（2026-12-02）：态 3 的「显示简介」出口。
    /// ⌘I 已被底坞展开占用，展开卡里必须另有一条能到 FileInfoWindow 的路。
    var onInspectorShowInfo: (() -> Void)?

    /// 详情栏浮层属于面板区：按下不产生任何拖动
    var ffRegion: FFRegion { .panel }


    /// 2026-10-20 #1：详情栏浮层不参与窗口拖动
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Constants

    /// 收起态高度 54pt（药丸：圆角 = 高度 / 2 = 27）
    /// 收起态高度：v0.8.1 起固定 44pt（真源 FFDockLayoutContract.collapsedHeight）。
    var collapsedHeight: CGFloat = FFDockLayoutContract.collapsedHeight
    /// 状态栏高度（仅展开态显示；收起态让位给 54pt 药丸）
    let statusBarHeight: CGFloat = 18
    /// 顶部小白条热区高度（2026-10-23：为拉手预留，内容从 14pt 开始）
    let topEdgeHeight: CGFloat = 14
    /// 单文件展开使用 132/240 卡片体：顶部留 8pt、底部让出拉手；多选/空选回到模块布局。
    var usesExpandedBody: Bool {
        tierState.tier != .collapsed && selectedCount == 1 && entry != nil
    }
    var currentTopEdge: CGFloat {
        tierState.tier == .collapsed ? topEdgeHeight : (usesExpandedBody ? 8 : topEdgeHeight)
    }
    var currentStatusBar: CGFloat {
        tierState.tier == .collapsed ? statusBarHeight : (usesExpandedBody ? expandedHandleHeight : statusBarHeight)
    }
    var expandedHandleHeight: CGFloat {
        isCompactDock ? FFMainWindowMetrics.Dock.dualHandle : FFMainWindowMetrics.Dock.singleHandle
    }
    /// 收起态药丸内容左右缩进
    let collapsedSideInset: CGFloat = 20
    /// 展开内容区相对栏体左右缩进：标准 132 → 30；大档 240 → 52
    var expandedSideInset: CGFloat = 30
    /// 图标区与信息区之间的分界线宽度
    let iconDividerWidth: CGFloat = 8

    /// 记忆 key（左右面板共用）
    static let iconWidthKey = "FFDetailsBarIconWidth"

    // MARK: - State

    var entry: FileEntry?
    var selectedCount: Int = 0
    /// v0.7.4 修订: 完整选中数组（多选时用于汇总显示）
    var selectedFiles: [FileEntry] = []
    /// B2：选中动作（打开/复制/移动到另一栏/更多）
    var onDockOpen: (() -> Void)?
    var onDockCopy: (() -> Void)?
    var onDockMove: (() -> Void)?
    var onDockMore: (() -> Void)?
    /// v0.8.1 Task 2.1：40pt 药丸右侧主操作圆钮 = 复制到另一栏（HTML `.circle-btn.sm.primary` / ⌘⇧C）。
    /// 与 `onDockCopy`（拷贝到剪贴板）语义不同，不可混用。
    var onDockCopyToOther: (() -> Void)?
    var isDockNarrow = false
    /// 多选展开态的动作行（单选大卡改用卡内 topActs，见 R3-2）
    let dockActionRow = NSStackView()
    var dockActionButtons: [NSButton] = []
    var dockActionSizeConstraints: [NSLayoutConstraint] = []
    /// 双栏紧凑底坞：药丸/拉手 44pt，预览与动作钮同步缩小。
    var isCompactDock = false
    /// H03 第 5 项：可移动到的目标目录（由外壳按「对侧活动卡」算好推下来）。
    /// 只存一份、由 syncUnifiedModel 灌进 dockModel，视图不自己推断目标。
    var moveTargets: [FFDockMoveTarget] = []

    /// H03 第 5 项：外壳在切换活动卡 / 目录变化时推入「可移动到的目标」。
    /// 与 moveTargets 值相同则早退，避免每次选中都重建 SwiftUI 根视图。
    func setMoveTargets(_ targets: [FFDockMoveTarget]) {
        guard targets != moveTargets else { return }
        moveTargets = targets
        syncUnifiedModel()
    }

    /// 三档状态机（D-02 / D-02a / D-08）
    var tierState: FFDetailsBarTierState
    /// 顶部小白条（点击切换 / 拖动调高）
    var gripHandle: FFDetailsGripHandle!
    /// 玻璃背景（macOS 26 NSGlassEffectView；旧系统 NSVisualEffectView）
    var glassBackgroundView: NSView?
    /// 深色玻璃染色层（确认稿 A：深玻璃，白字）
    var cardTintView: NSView?
    /// 玻璃描边（0.5pt separator）
    var glassBorderView: NSView?
    /// 图标区容器（图标 + 右下角缩放手柄）
    var iconSlotView: NSView!
    /// 图标右下角缩放手柄
    var iconResizeHandle: FFIconResizeHandle!
    /// 捏合起始尺寸
    var magnifyStartSize: CGFloat?
    /// 是否正在拖动拉手（抑制 layout 的档位 clamp，避免与拖拽打架）
    var isHeightDragging = false
    /// 同步应用远端布局时为 true（抑制再次广播造成回环）
    var isApplyingRemoteLayout = false
    /// 图标区宽度（由图标边长 + 32 推导，分界线可拖拽）
    var iconWidth: CGFloat
    /// 用户拖动分界线后的手动宽度（nil = 跟随图标自动加宽）
    var iconWidthOverride: CGFloat?
    /// 设置 > 外观的应用级预览图标大小（48–200，默认 64）
    var previewIconSize: CGFloat = FFDetailsLayoutPolicy.defaultIconSize
    // 约束引用（Task 3 setupUI 中赋值）
    var iconWidthC: NSLayoutConstraint!
    var bigIconWidthC: NSLayoutConstraint!
    var bigIconHeightC: NSLayoutConstraint!
    var multiIconWidthC: NSLayoutConstraint!
    var multiIconHeightC: NSLayoutConstraint!
    /// 图标区与信息区之间的分界线
    /// internal 以便布局回归测试访问
    var dividerIconToCol1: FFDetailsDragStrip!
    /// 内容模块区（contentModules）：图标区 | 分界线 | 信息区，手动约束布局
    var contentModules: NSView!
    /// 信息区：水平等分的 N 列容器（D-05）
    var columnsStack: NSStackView!
    /// 信息区滚动容器：现在始终纵向滚动，不再隐藏末行（D-03）
    var infoScrollView: NSScrollView!
    var infoScrollViewForTesting: NSScrollView { infoScrollView }
    var bigIconSizeForTesting: CGFloat { bigIconWidthC?.constant ?? 0 }
    var nameFieldForTesting: NSTextField { nameField }
    var locationFieldForTesting: NSTextField { locationField }
    var currentTier: FFDetailsTier { tierState.tier }
    var tierForTesting: FFDetailsTier { currentTier }
    /// 全部列容器（1…4）。可见性由 rearrangeFlow 按列数控制
    var columnViews: [NSStackView] = []

    /// 展开/收起状态。设置时自动带动画过渡。
    var isSyncingExpandedFlag = false
    var isExpanded: Bool = false {
        didSet {
            guard !isSyncingExpandedFlag else { return }
            guard isExpanded != oldValue else { return }
            tierState = FFDetailsBarTierState(tier: isExpanded ? .expanded : .collapsed)
            applyTier(animated: true)
            onExpansionChanged?(isExpanded)
        }
    }

    /// 展开状态变化回调：外层据此隐藏工具按钮并让胶囊铺满右侧。
    var onExpansionChanged: ((Bool) -> Void)?

    // MARK: - UI

    var heightConstraint: NSLayoutConstraint!
    /// 药丸/胶囊动态约束（半径随高度、内边距随档位）
    var expandedLeadingC: NSLayoutConstraint!
    var expandedTrailingC: NSLayoutConstraint!
    var compactLeadingC: NSLayoutConstraint!
    var compactTrailingC: NSLayoutConstraint!
    var statusLeadingC: NSLayoutConstraint?
    var statusTrailingC: NSLayoutConstraint?
    /// 玻璃表面（macOS 26 NSGlassEffectView，用于同步动态圆角）
    var glassSurfaceView: NSView?
    /// 药丸空白区域点击拦截层
    var mouseInterceptor: FFMouseInterceptorView?
    /// v0.8.1 Task 2.3：AI 输入条左右约束（与展开卡同款 8pt inset）。
    var aiLeadingC: NSLayoutConstraint!
    var aiTrailingC: NSLayoutConstraint!

    /// T08（1126 计划）：收到 40pt 药丸的两态视觉迁到 SwiftUI（玻璃胶囊 + 图标 + 文案对齐
    /// 都由 SwiftUI 负责），AppKit 侧只保留事件、焦点与既有测试钩子。
    /// 展开卡（168pt，含内联改名 / 标签 / 权限）仍由 AppKit 承担——那里有 40 余条布局契约。
    let dockModel = FFBottomDockViewModel()
    var dockHost: FFBottomDockHostingView?
    /// G02（2026-11-29）：五态统一底坞宿主。唯一的可见与可点表面。
    ///
    /// 旧的三件套（compactView / expandedView / aiCommandView）在本轮全部退成**永久隐藏**的
    /// 死外壳 —— 它们仍存在是为了不牵动 60 余条历史断言与几何钩子，但不再画任何像素，
    /// 也不再接收任何点击。允许点击的只有这一棵 SwiftUI 树。
    /// R00c：宿主向上 / 左右各外扩的透明渲染缓冲区（pt）。
    ///
    /// 只外扩绘制范围、不动高度契约：currentHeight 仍是 28 / 44 / 245 / 76，
    /// 列表避让与终端抽屉的公式全部照旧。
    static let dockRenderBuffer: CGFloat = 16
    /// T00f（Plan 07）→ Plan 09.4（P0-1 终极根治）· 底坞向下的柔影缓冲。
    ///
    /// 旧实现把 `host.bottomAnchor` 直接钉死在底坞 bounds 底边，于是三层柔影里
    /// 半径 32 / y 12 的那一层被宿主（以及外层 clipContainer）的底边硬切成一条直线 ——
    /// 真机上底坞下沿读作「贴死在卡片底边的一块板」，而不是浮在纸面上的控件。
    ///
    /// Plan 09.4 把 20 → **28**：浅色三层柔影最外层是 `radius: 20, y: 8`，它需要
    /// 8 + 20 = 28pt 才完全衰减到肉眼为零。20pt 时在最下沿仍留约 0.006 的可见
    /// 不透明度，宿主底边那一刀仍能看出一条淡直线。
    ///
    /// 关键：这 28pt 现在**画在 `GlassEffectContainer` 内部**（见
    /// `FFUnifiedDockMetrics.canvasBottomInset` / `View.dockCanvas()`）——
    /// 容器是独立 Metal 合成层，只把 buffer 加在容器外面等于没加。
    /// `currentHeight` 仍上报 28/44/245/76，避让公式与命中区域零变化。
    static let dockBottomShadowBuffer: CGFloat = 28

    var unifiedHost: FFUnifiedBottomDockHostingView?
    /// E02（2026-11-27）：245pt 展开卡的 SwiftUI 详情大卡宿主。
    ///
    /// 覆盖在旧 AppKit 展开卡之上（而不是立刻删掉旧实现）：E02 只负责「用户看到的是
    /// SwiftUI 卡」，旧 AppKit 展开子视图保留到 E06 瘦身批次再整体剥离 —— 中间任何一步
    /// 出问题都能靠一次 isHidden 切换回退，不用回滚几千行。
    var inspectorHost: NSHostingView<FFBottomDockInspectorView>?
    /// 展开卡缩略图目标边长（用户偏好，默认 84，范围 64–156）。
    /// F05：缩略图边长。初值从偏好读（旧实现恒从 84pt 开始，拖完不落盘）。
    var inspectorThumbEdge: CGFloat = {
        let stored = Defaults[.inspectorThumbEdge]
        guard stored > 0 else { return FFBottomDockInspectorMetrics.defaultThumbEdge }
        return FFBottomDockInspectorMetrics.clampThumb(CGFloat(stored), cardWidth: .greatestFiniteMagnitude)
    }()
    /// 展开卡展示内容（由当前选中项算出）。
    var inspectorContent = FFBottomDockInspectorContent()
    /// 展开卡 7 色标签命中态。
    var inspectorActiveTags: Set<String> = []
    /// 收起态图标是「系统工作区真图标」还是「单色符号占位」，供 SwiftUI 侧选渲染路径。
    /// D07（2026-11-27）：这一侧的底坞是不是焦点卡片的底坞。
    /// 非焦点时降到态 1（28pt 小药丸），只写「N 项 · X 可用」。
    var isDockFocusedPane = true
    var compactShowsWorkspaceIcon = false
    /// 占位图标名（无真图标时 SwiftUI 用它画单色符号）。
    var dockPlaceholderIconName: FFIconName = .folder

    let compactView = FFPillPassThroughView()
    /// v0.8.1 Task 2.1：40pt 药丸右侧主操作圆钮（HTML `.circle-btn.sm.primary` → 复制到目标栏）。
    /// 必须挂在 `self` 上而不是 `compactView` 里——后者 hitTest 恒 nil（为了让点击穿透到
    /// 鼠标拦截层去切换折叠），挂进去按钮就永远收不到点击。
    let compactCopyButton = FFCircleIconButton()
    let expandedView = NSView()

    // MARK: - v0.8.1 Task 2.3 AI 输入条（第三形态）

    /// AI 语义检索/命令输入条：44pt 全宽，与折叠药丸同高同圆角（22）。
    /// 第三形态与 collapsed / expanded 互斥，见 applyTier。
    let aiCommandView = NSView()
    let aiIconView = NSImageView()
    let aiTextField = NSTextField()
    let aiQuickOrganizeButton = FFPillButton(title: "快捷整理", icon: .boltFill, height: 22)
    let aiCloseButton = FFCircleIconButton()
    /// AI 条是否打开（第三形态）。
    var isAICommandOpen = false
    /// 所属栏位：实时过滤要按栏走 applySearchQuery(side:query:)。
    var paneSide: PaneSide = .left
    /// 输入变化 → 外层实时过滤。
    var onAIQueryChange: ((String) -> Void)?
    /// 回车提交（「归档」/「改名」类指令由 Phase 5 路由器接管，本 Task 只负责出口）。
    var onAISubmit: ((String) -> Void)?
    /// 「⚡ 快捷整理」点击。
    var onAIQuickOrganize: (() -> Void)?
    /// E03：上方 5 枚快速整理药丸的出口（按动作分发到既有预览面板）。
    var onQuickOrganizeRule: ((FFQuickOrganizeAction) -> Void)?
    /// E03：快速整理药丸条容器（AI 条打开时可见）。
    let quickOrganizeRuleRow = NSStackView()
    /// AI 条关闭后恢复焦点。
    var onAICommandClosed: (() -> Void)?
    /// Kill Switch 状态（仅本地规则时为 false）。
    var localAIEnabled: Bool = Defaults[.localAIEnabled]
    /// 打开前的 firstResponder，关闭时还原，避免焦点掉到 window。
    weak var aiPreviousResponder: NSResponder?

    // MARK: - Q03 卡内 ⌘F 原地过滤条（第六形态）

    /// 过滤条是否打开。与 AI 条同级互斥（`resolvedDockState` 里两者都优先于展开态）。
    var isFiltering = false
    /// 打开前的 firstResponder，关闭时还原。
    weak var filterPreviousResponder: NSResponder?
    /// 过滤条 placeholder 里的目录名（由控制器按当前卡目录灌入）。
    var filterDirectoryName: String = ""
    /// 输入变化 → 外层实时过滤当前目录。
    var onFilterQueryChange: ((String) -> Void)?
    /// 「升格」→ 用当前词 + 具名目录范围打开/聚焦独立搜索卡。
    var onFilterPromote: (() -> Void)?
    /// 退出过滤（Esc / ✕）→ 外层清词并把焦点还给文件列表。
    var onFilterDismissed: (() -> Void)?


    var expandedTopC: NSLayoutConstraint!
    var expandedBottomC: NSLayoutConstraint!
    var modulesTopC: NSLayoutConstraint!
    var currentTagNames: [String] = []
    var tagsValueViewRef: NSStackView!
    var tagsEditWidthC: NSLayoutConstraint!
    /// 进/出展开卡时的预览边长记忆（245pt 档需要放大到 expandedPreviewEdge）。
    var iconSizeBeforeLarge: CGFloat?
    var nameRowView: NSStackView!
    var typeRowView: NSStackView!
    var sizeRowView: NSStackView!
    var locationRowView: NSStackView!
    var createdRowView: NSStackView!
    var modifiedRowView: NSStackView!
    var tagsRowView: NSStackView!
    var descRowView: NSStackView!

    // compact
    let smallIconView = NSImageView()
    let compactNameField = NSTextField(labelWithString: "")
    /// 1.6 收起态副字段：12pt secondary，显示 "大小 · 类型"
    weak var compactSubField: NSTextField?

    // expanded
    let bigIconView = NSImageView()
    // 1.6 字段顺序：种类 / 大小 / 位置 / 创建日期 / 修改日期 / 标签
    // v0.7.4 项 3：新增"名称"行（第一列最上方），单击可改名
    let nameField = NSTextField(labelWithString: "")
    let typeField = NSTextField(labelWithString: "")
    let sizeField = NSTextField(labelWithString: "")
    let locationField = NSTextField(labelWithString: "")
    let createdField = NSTextField(labelWithString: "")
    let modifiedField = NSTextField(labelWithString: "")
    let tagsContainer = NSStackView()
    /// v0.7.4 项 4：标签行编辑按钮（点击弹出标签选择弹窗）
    let tagsEditButton = NSButton()

    // 第二列字段：标签 / 文件说明
    let descriptionField = NSTextField(labelWithString: "")
    /// 第一列信息容器（种类/大小/位置/日期）
    /// M04：类型专属信息行已迁到 SwiftUI 详情大卡，这里只承载常规行。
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
    var lastArrangedSize: NSSize = .zero

    /// 多选大图标（缩略图堆叠）
    var multiIconView: FFMiniThumbnailStackView!

    /// v0.7.4 项 3：文件名编辑回调（由 MainWindowController 注入，调用 PaneViewModel.renameFile）。
    /// 参数：旧路径、新名字。详情栏不直接持有 viewModel，通过此闭包让控制器执行改名。
    var onRename: ((String, String) -> Void)?

    /// v0.7.4 修订 2：标签变更回调（用于注册撤销）。由 MainWindowController 注入。
    /// - .add: 添加了标签；.remove: 移除了标签
    var onUndoableTagChange: ((TagChangeKind, Tag, String) -> Void)?
    /// E02：详情大卡 7 色标签点击 → 增加标签（由控制器转成可撤销的写操作）。
    var onAddTagRequest: ((String, String) -> Void)?
    /// E02：再次点击已命中的颜色 → 移除该标签。
    var onRemoveTagRequest: ((String, String) -> Void)?
    /// E02：详情大卡「移至废纸篓」圆钮（走与右键菜单同一出口）。
    var onDeleteRequest: (() -> Void)?

    /// v0.7.4 修订 4：当前所在文件夹路径（未选中时显示该文件夹图标）
    var currentDirectoryPath: String?

    /// v0.8.1 Task 2.1：40pt 药丸在「无选中」时要显示「N 项 · 可用空间」，
    /// 因此把 updateStatus 传入的项目数与磁盘可用空间缓存下来供 refresh() 消费。
    var lastItemCount: Int = 0
    var lastDiskFree: String?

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

    /// R3 预览 grip 缩放：60–200 clamp 并写偏好（沿用 detailsPreviewSize 记忆键）。
    func setPreviewSizeForTesting(_ size: CGFloat) {
        let clamped = min(200, max(60, size))
        previewIconSize = clamped
        Defaults[.detailsPreviewSize] = Double(clamped)
    }
    var isExpandedForTesting: Bool { isExpanded }
    /// B3 I5：详情栏记录的「当前目录」必须始终是真实目录（智能文件夹不得传 `.savedSearch`）。
    var currentDirectoryPathForTesting: String? { currentDirectoryPath }
    var cornerRadiusForTesting: CGFloat { layer?.cornerRadius ?? 0 }
    var compactContentFrameForTesting: NSRect { compactView.frame }
    var compactCopyButtonHiddenForTesting: Bool { compactCopyButton.isHidden }
    /// T08：SwiftUI 内容层的模型与宿主（测试用来断言「画的内容 == AppKit 决定的文案」）。
    var dockModelForTesting: FFBottomDockViewModel { dockModel }
    var dockHostForTesting: FFBottomDockHostingView? { dockHost }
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
        // Plan 09.4 · P0-1：统一底坞接管时状态行恒隐藏，形变恢复也不许把它放回来。
        if unifiedHost == nil { statusLabel?.alphaValue = 1 }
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
    /// M04：媒体元数据的消费方已迁到 SwiftUI 详情大卡（E02 245pt 卡 + M01B 三个 resolver），
    /// 旧 AppKit 展开体的专属信息行整段退场；此属性只为保持既有注入点签名，不再触发任何读取。
    var metadataProvider: FFMetadataProviding?

    func expand() {
        guard !isExpanded else { return }
        isExpanded = true
    }

    func collapse() {
        guard isExpanded else { return }
        isExpanded = false
    }

    /// E2: 缩略图是否已成功加载（置位后工作区图标回调不再覆盖大图标）
    var didReceiveThumbnail = false

    /// E3: 多选汇总异步计算代次（快速切换选择时旧任务结果被丢弃）
    var multiSelectGeneration: Int = 0

    /// 标签变更类型（用于撤销注册）
    enum TagChangeKind {
        case add
        case remove
    }

    /// 当前正在请求缩略图的路径（用于避免过期回调覆盖）
    var thumbnailLoadPath: String?

    /// 任务 F11-7: 当前正在请求工作区图标的路径（用于避免过期回调覆盖）。
    /// 点击选中时 refresh() -> setRealFileIcon 会异步获取图标，用户快速切换选中项时
    /// 需校验回调返回时仍显示同一文件，否则会闪烁/显示错误图标。
    var iconLoadPath: String?

    /// 问题7: 状态栏标签（项目数 + 磁盘可用空间），由 updateStatus(itemCount:diskFree:) 更新
    var statusLabel: NSTextField?

    // v0.7.4 项 4: 多选汇总字段（行由 rearrangeFlow 流动摆放到主信息两列，与单选行同列）
    /// 多选汇总：数量行
    let multiCountField = NSTextField(labelWithString: "")
    /// 多选汇总：总大小行
    let multiSizeField = NSTextField(labelWithString: "")
    /// 多选汇总：包含类型行（带数量）
    let multiTypesField = NSTextField(labelWithString: "")
    /// 多选汇总：包含标签行（药丸）
    let multiTagsContainer = NSStackView()

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        tierState = FFDetailsBarTierState(tier: .collapsed)
        previewIconSize = FFDetailsLayoutPolicy.storedIconSize()
        let storedWidth = FFDetailsLayoutPolicy.storedPreviewColumnWidth()
        iconWidth = storedWidth
        iconWidthOverride = abs(storedWidth - FFDetailsLayoutPolicy.defaultPreviewColumnWidth) > 0.5
            ? storedWidth : nil
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        tierState = FFDetailsBarTierState(tier: .collapsed)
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

    // MARK: - Builders

    func makeLabel(_ text: String) -> NSTextField {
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

    func configureValue(_ f: NSTextField) {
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
    func makeInfoRow(label: NSTextField, value: NSView) -> NSStackView {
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
    func makeValueField(_ text: String = "") -> NSTextField {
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
            label.font = FFDesign.Text.sm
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
        // Plan 09.4 · P0-1 第 2 项：统一底坞接管时**永久隐藏**旧 AppKit statusLabel。
        //
        // 缺陷现场（真机 23-dock-expanded-details）：展开详情卡底部冒出残留灰字
        // 「11 项 · 15.7 GB 可用」与半截横线 —— 那是旧 AppKit 状态行在
        // `isExpanded == true` 时被放出来，直接叠画在 SwiftUI 详情卡下沿之上。
        // 统一底坞（unifiedHost）就是唯一可见表面，AppKit 状态行自此永久静默；
        // 未装宿主的历史路径仍按原语义跟随展开态。
        if unifiedHost != nil {
            statusLabel?.isHidden = true
        } else {
            statusLabel?.isHidden = !isExpanded
        }
        if let diskFree, !diskFree.isEmpty {
            statusLabel?.stringValue = "\(itemCount) 项 · \(diskFree)"
        } else {
            statusLabel?.stringValue = "\(itemCount) 项"
        }
        // v0.8.1 Task 2.1 验收项：**无选中时 40pt 药丸本身**要显示「N 项 · 可用空间」，
        // 所以项目数与可用空间必须缓存下来供 refresh() 的 compact 分支消费。
        let countsChanged = lastItemCount != itemCount || lastDiskFree != diskFree
        lastItemCount = itemCount
        lastDiskFree = diskFree
        if countsChanged, selectedCount == 0, entry == nil {
            updateCompactEmptyText()
        }
    }

    /// 40pt 药丸空选文案：「N 项 · 可用空间」（HTML 真源 .dock-count-badge + .dock-count-sub）。
    /// 可用空间未就绪时只显示「N 项」，不留悬空分隔符。
    func updateCompactEmptyText() {
        guard selectedCount == 0, entry == nil else { return }
        if let free = lastDiskFree, !free.isEmpty {
            compactNameField.stringValue = "\(lastItemCount) 项 · \(free)"
        } else {
            compactNameField.stringValue = "\(lastItemCount) 项"
        }
        compactSubField?.stringValue = ""
        syncDockModel()
    }

    // MARK: - 路径交互（Phase 4：点击/右键均复制）

    /// 点击或右键复制路径到剪贴板
    @objc func copyLocationPath() {
        guard let path = entry?.path else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    // MARK: - Refresh

    func refresh() {
        // 2026-11-06 第二轮红灯：旧写法在这里无条件置 true，而多选分支提前 return，
        // 末尾的 updateExpandedBodyState() 永远走不到，多选展开态动作行恒隐藏。
        // 显隐改为选中态单点判定，三条 return 路径都成立。
        syncDockActionRowVisibility()
        // E02（2026-11-27）：245pt 展开卡走 SwiftUI 详情大卡，内容随选中变化刷新。
        refreshInspectorContent()
        // v0.8.1 Task 2.3：选中项数变化要同步 AI 条 placeholder（三态之一）。
        refreshAICommandBarContent()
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
            // G03C 第 2 项（方案 1）：文件夹没有有意义的字节数，`formattedSize` 恒为 "--"，
            // 于是副标题显示成 `-- · 文件夹` —— 那个 `--` 读起来像数据缺失。
            // 目录只写类型；文件仍保留「大小 · 类型」（那里的大小是真值）。
            compactSubField?.stringValue = entry.isDirectory
                ? entry.kindDescription
                : "\(entry.formattedSize) · \(entry.kindDescription)"
            // 真实文件图标：使用系统工作区图标（多色非模板，contentTintColor 不影响其渲染）
            setRealFileIcon(for: entry.path)
        } else {
            // v0.8.1 Task 2.1：空选不再写死「未选择文件」，改显「N 项 · 可用空间」。
            updateCompactEmptyText()
            // 2026-10-18：空态改用灰色文件夹符号，不再异步取当前目录的工作区图标。
            // 此前 tray.full.fill + systemBlue 0.5 半透明托盘观感差；而工作区图标走
            // 异步回调（setRealFileIcon），失败或未返回时永远残留上一个占位。
            // 灰色 folder 与「未选择文件」占位文本同一视觉层级，且同步显示无空窗。
            setPlaceholderIcon(icon: .folder)
        }

        syncCompactCopyButton()

        // E06 第一段（2026-11-28）：245pt 展开卡已由 SwiftUI 详情大卡接管（E02）。
        // 生产路径上只跳过「两列字段 / 多选汇总 / 流动重排」这三件纯展开卡绘制活儿；
        // 单个字段的写入（目录大小占位、完整路径 tooltip、文件说明、标签、类型专属行）
        // 是详情栏自身与既有测试仍在读的真值，必须保留。空选自动收起同样保留。

        // expanded 字段：名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期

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

        if isExpanded {
            loadThumbnail()
            // M04 阶段 A：旧专属信息行管线（updateFileTypeSpecificInfo → appendMetadataRows）
            // 退场后，这里成了刷新后唯一的流动重排触发点。不补这一句，选中变化后
            // 信息列会停在上一轮的摆位（新选中项的行不上屏、旧行残留）。
            rearrangeFlow()
        }
    }

    // MARK: - Icon Helpers

    /// 任务 F11-6: 设置占位 SF Symbol 图标（compact 与 expanded 同步）
    /// SF Symbol 默认为模板图像，通过 contentTintColor 染为灰色（tertiaryLabelColor）
    /// - Parameter symbol: SF Symbol 名称（如 "folder" / "doc.on.doc"）
    func setPlaceholderIcon(icon: FFIconName) {
        dockPlaceholderIconName = icon

        // 占位图标使用次级标签色，与「未选择文件」等占位文本视觉一致。
        // （曾改 systemBlue 0.5 透明度，实测半透明蓝托盘观感差，回归灰阶占位）
        let tintColor = NSColor.secondaryLabelColor
        smallIconView.image = FFIcon.image(icon, size: 24, color: tintColor)
        bigIconView.image = FFIcon.image(icon, size: 64, color: tintColor)
        compactShowsWorkspaceIcon = false
        syncDockModel()
    }

    /// 任务 F11-6: 设置真实文件图标（compact 与 expanded 同步）
    /// 任务 F11-7: 改为异步获取 + 缓存，避免点击选中时主线程同步调用
    /// NSWorkspace.shared.icon(forFile:) 造成卡顿。原实现每次选中都同步调用，
    /// 快速连续点击不同文件时主线程被 LaunchServices 查询阻塞。
    /// 现改为：缓存命中同步显示；未命中先清 tint（保留占位），后台异步获取后回调更新。
    /// contentTintColor 置 nil 避免多色非模板图标被染色。
    /// E2: 缩略图已加载时不覆盖 bigIconView（避免工作区图标回调覆盖缩略图）。
    /// - Parameter path: 文件绝对路径
    func setRealFileIcon(for path: String) {
        // 真实图标为多色非模板图像，清除占位灰色 tint，确保显示原生色彩
        smallIconView.contentTintColor = nil
        bigIconView.contentTintColor = nil
        compactShowsWorkspaceIcon = true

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


    // MARK: - E02 · 245pt 展开卡的 SwiftUI 详情大卡

    /// 是否由 SwiftUI 详情大卡接管展开态。
    ///
    /// 生产恒为 true（E02 起 245pt 卡就是 SwiftUI 画的）。可写只为一个用途：
    /// 让旧 AppKit 展开卡那套回归测试继续能被验证 —— 测试里置 false 就回到
    /// 「SwiftUI 之前」的完整路径，断言照旧成立。E06 因此既能摘掉生产路径上的白跑，
    /// 又不把旧卡的覆盖率一起丢掉。
    var inspectorUsesSwiftUI: Bool = true

    /// F05/F07：测试探针 —— 直接走一遍真实分发（不做任何替身）。
    func performInspectorActionForTesting(_ action: FFBottomDockAction) {
        performInspectorAction(action)
    }

    /// G02：旧 40pt 外挂 AI 圆钮的显隐真源。
    ///
    /// 统一底坞接管后，✦ 圆钮常驻在底坞自己的最右端（态 2/3/4），因此外挂圆钮必须永久隐藏
    /// —— 它在 28pt 小药丸上会上下各戳出 6pt，是「非焦点态看起来像两根柱子」的根因。
    /// 工具簇（工具 ▸ 底栏工具…）仍由 `FFToolsModuleCoordinator.openTools()` 驱动，不受影响。
    var onLegacyToolOrbShouldHide: (() -> Void)?
    // MARK: - G02（2026-11-29）统一底坞：唯一可见表面

    /// 请求把这一侧设为焦点（态 1 小药丸点击 → 切换卡片焦点）。
    var onRequestFocus: (() -> Void)?
    /// AI 圆钮右键 → Kill Switch 的出口（由 MainWindowController 注入）。
    var onKillSwitchRequested: (() -> Void)?

    /// 统一底坞宿主是否已装上（供测试断言「真的有一棵可点的 SwiftUI 树」）。
    var unifiedDockHostForTesting: FFUnifiedBottomDockHostingView? { unifiedHost }
    /// 供测试（H03）：玻璃宿主不得裁切 —— 底坞本体浮空 12pt 后，双层投影必须能溢出宿主边界。
    var glassHostMasksToBoundsForTesting: Bool { glassBackgroundView?.layer?.masksToBounds ?? true }
    /// 供测试（H03）：统一底坞宿主同样不得裁切（SwiftUI 表面自己画阴影）。
    var unifiedDockHostMasksToBoundsForTesting: Bool { unifiedHost?.layer?.masksToBounds ?? true }
    /// 统一底坞当前是否在屏（未隐藏且宿主已装）。
    var unifiedDockVisibleForTesting: Bool { (unifiedHost?.isHidden ?? true) == false }
    /// 统一底坞模型的只读镜像（与 `dockModelForTesting` 同一实例，语义更明确）。
    var unifiedModelForTesting: FFBottomDockViewModel { dockModel }

    /// 建宿主并四边钉满底坞自身 bounds。**这是唯一接受点击的表面。**
    ///
    /// 宿主的命中测试不做任何短路：圆钮 / 输入框 / popover 都由 SwiftUI 真实接收。
    /// 它只覆盖底坞这一条（28 / 44 / 245 / 76pt），不会挡住上方文件列表。
    func installUnifiedDockIfNeeded() {
        guard unifiedHost == nil else { return }
        let host = FFUnifiedBottomDockHostingView { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(self.makeUnifiedDockView())
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        // 放在最上层：旧三件套全部退成永久隐藏的死外壳，不再参与绘制与命中。
        addSubview(host, positioned: .above, relativeTo: nil)
        // R00c（2026-12-03，Plan 05）：给宿主扩出 16pt 透明渲染缓冲。
        // 原生 .glassEffect 的边缘折射光晕画在胶囊轮廓之外，宿主若紧贴 44pt 药丸，
        // 上沿与左右的折射会被 bounds 压成直边（浅色实拍最明显）。这里向上/左右各
        // 外扩 16pt、底部与底坞齐平；宿主内容按 alignment: .bottom 摆放，药丸位置不动。
        // 三条不变量：① currentHeight 仍上报 28/44/245/76，避让公式零变化；
        // ② 外扩区在当前视图 bounds 之外，AppKit 命中到不了宿主，空白区天然透传；
        // ③ 宿主 masksToBounds 保持 false，光晕与投影不再被切。
        let buffer = ExpandableDetailsBar.dockRenderBuffer
        // T00f（Plan 07）：底边再向下让出 dockBottomShadowBuffer，给三层柔影里
        // 半径 32 / y 12 的那一层腾地方；不这样做它会被宿主底边切成一条硬直线。
        let bottomBuffer = ExpandableDetailsBar.dockBottomShadowBuffer
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -buffer),
            host.trailingAnchor.constraint(equalTo: trailingAnchor, constant: buffer),
            host.topAnchor.constraint(equalTo: topAnchor, constant: -buffer),
            host.bottomAnchor.constraint(equalTo: bottomAnchor, constant: bottomBuffer),
        ])
        unifiedHost = host
        // Plan 09.4 · P0-1：装上统一底坞那一刻就把旧 AppKit 状态行永久静默 ——
        // 不能等下一次 updateStatus（展开卡切过去时可能一整帧都露着那条灰字与半截横线）。
        statusLabel?.isHidden = true
    }

    /// 构建统一底坞视图（出口全部指回本类既有动作链，不新造 IO）。
    func makeUnifiedDockView() -> FFUnifiedBottomDockView {
        FFUnifiedBottomDockView(
            model: dockModel,
            onFocusRequest: { [weak self] in self?.onRequestFocus?() },
            onOpenAI: { [weak self] in self?.openAICommandBar() },
            onCloseAI: { [weak self] in self?.closeAICommandBar() },
            onAIQueryChange: { [weak self] query in self?.onAIQueryChange?(query) },
            onAISubmit: { [weak self] query in
                guard let self else { return }
                // 命中整理指令时先关输入条，否则只当作搜索词实时过滤。
                if FFQuickOrganizeRouter.action(forCommand: query) != nil {
                    self.closeAICommandBar()
                }
                self.onAISubmit?(query)
            },
            onAIRule: { [weak self] action in self?.onQuickOrganizeRule?(action) },
            onAction: { [weak self] action in self?.performInspectorAction(action) },
            onExpand: { [weak self] in self?.setExpandedIfPossible(true) },
            onCollapse: { [weak self] in self?.setExpandedIfPossible(false) },
            onQuickLook: { [weak self] in self?.requestInspectorQuickLook() },
            onRename: { [weak self] newName in
                guard let self, let path = self.entry?.path else { return }
                self.onRename?(path, newName)
            },
            onToggleTag: { [weak self] hex in self?.toggleInspectorTag(hex) },
            onCommitComment: { [weak self] text in self?.commitInspectorComment(text) },
            onMoveTo: { [weak self] targetPath in
                guard let self else { return }
                if let target = self.onInspectorMoveToTarget {
                    target(targetPath)
                } else {
                    self.onDockMove?()
                }
            },
            onChooseFolder: { [weak self] in self?.onInspectorChooseFolder?() },
            onKillSwitch: { [weak self] in self?.onKillSwitchRequested?() },
            onThumbEdgeChange: { [weak self] edge in
                guard let self else { return }
                self.inspectorThumbEdge = edge
                Defaults[.inspectorThumbEdge] = Double(edge)
                self.refreshInspectorContent()
            },
            // Q03：卡内 ⌘F 原地过滤三个出口（实时过滤 / 升格搜索卡 / Esc 退出）。
            onFilterChange: { [weak self] text in self?.onFilterQueryChange?(text) },
            onFilterPromote: { [weak self] in self?.onFilterPromote?() },
            onFilterDismiss: { [weak self] in self?.closeFilterBar() }
        )
    }

    /// Q00 P0-3（2026-12-03 用户裁定·底坞发灰）：外观一变就把 isDark 重新灌进统一模型。
    ///
    /// 之前整条底坞没有任何外观回调 —— `dockModel.isDark` 只在 syncUnifiedModel() 里算一次，
    /// 而该方法由选中/展开/目录变化触发。于是「切深色后底坞仍是浅色玻璃」：玻璃材质本身
    /// 跟着系统变，里面那层按 isDark 选的描边/文字/圆钮底色却停在旧值，肉眼就是发灰一片。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncUnifiedModel()
    }

    /// 把真实状态一次性灌进统一模型：五态、文案、剪贴板、选中、展开卡内容、AI 条三态。
    ///
    /// 为什么集中一处：旧实现由 compactView / expandedView / aiCommandView 三条链各写一遍，
    /// 于是出现「AI 开着但圆钮还在画」「规则条文案与动作表不一致」这类撕裂。
    func syncUnifiedModel() {
        dockModel.setState(resolvedDockState())
        dockModel.updateCardWidth(bounds.width)
        dockModel.isDark = (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        dockModel.localAIEnabled = localAIEnabled
        dockModel.aiRules = Self.quickOrganizeRules.map {
            FFDockAIRule(title: $0.title, action: $0.action, isAI: $0.isAI)
        }
        dockModel.unfocusedCount = lastItemCount
        dockModel.unusedDiskFreeText = (lastDiskFree ?? "").replacingOccurrences(of: " 可用", with: "")
        dockModel.focusedDirectoryName = (currentDirectoryPath as NSString?)?.lastPathComponent ?? ""

        // 剪贴板感知（G03C）：**只认真实文件 URL**。
        // 旧写法 `availableType(from: [.fileURL, .string]) != nil` 只要剪贴板里是任意一段
        // 普通文字就返回真，于是「复制了一行字」也会在 AI 圆钮旁常驻一枚蓝色粘贴钮。
        // 现在用 canReadObject + urlReadingFileURLsOnly：粘贴的语义就是「把文件搬过来」，
        // 纯文本粘贴不归底坞管（那是输入框的事）。
        let hasClipboard = NSPasteboard.general.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true])
        if dockModel.hasClipboardFiles != hasClipboard { dockModel.hasClipboardFiles = hasClipboard }

        // T00a（Plan 07）· 缩略图刷新以**路径签名**为真源。
        //
        // 旧写法只比 `selectedThumbnails.count != thumbs.count`：单选切单选（1 != 1 为 false）、
        // 同数量多选切换时缩略图永远停在上一批文件上，真机表现为选中 Typora 后底坞仍显示哔哩哔哩。
        // 现在先算路径序列，路径没变就完全不重取图标（省掉每帧 NSWorkspace 调用），
        // 路径变了则强制重取并写回，彻底杜绝串图。
        let thumbFiles = Array(selectedFiles.prefix(3))
        let thumbPaths = thumbFiles.map(\.path)
        let needsThumbRefresh = dockModel.selectedThumbnailPaths != thumbPaths
        let thumbs: [NSImage] = needsThumbRefresh
            ? thumbFiles.map { NSWorkspace.shared.icon(forFile: $0.path) }
            : dockModel.selectedThumbnails
        dockModel.updateSelection(count: max(selectedCount, selectedFiles.count),
                                  thumbnails: thumbs,
                                  allWritable: !selectedFiles.isEmpty
                                      && selectedFiles.allSatisfy { !$0.isSystemProtected },
                                  allDeletable: !selectedFiles.isEmpty
                                      && selectedFiles.allSatisfy { !$0.isSystemProtected },
                                  visibleCardCount: isCompactDock ? 2 : 1,
                                  hasOtherWritableTarget: isCompactDock,
                                  thumbnailPaths: thumbPaths)

        // 展开卡内容（真实 FileEntry 算出，取不到就写「—」，不编造）。
        dockModel.inspectorContent = inspectorContent
        dockModel.inspectorThumbnail = bigIconView.image
        dockModel.inspectorThumbEdge = inspectorThumbEdge
        dockModel.inspectorActiveTags = inspectorActiveTags
        dockModel.inspectorComment = entry.map { Self.inspectorComment(for: $0.path) } ?? ""
        dockModel.aiPlaceholder = aiPlaceholderText()
        // Q03：过滤条 placeholder 带目录名（「在「AI 生图」中筛选…」），目录变了也要跟着变。
        if dockModel.filterDirectoryName != filterDirectoryName {
            dockModel.filterDirectoryName = filterDirectoryName
        }
        // H03 第 5 项：移动到目标由外壳推下来（对侧活动目录卡），这里只做转交。
        if dockModel.moveTargets != moveTargets { dockModel.moveTargets = moveTargets }
        unifiedHost?.refreshRoot()
    }

    /// AI 条 placeholder 三态（无选中 + AI 开 / 无选中 + AI 关 / 有选中）。视图与单测共用。
    func aiPlaceholderText() -> String {
        if selectedCount == 0 {
            return localAIEnabled ? "语义找文件（发票/玻璃）或输「归档」回车…" : "文件名极速搜索…"
        }
        return "针对已选 " + String(selectedCount) + " 项输入指令或提问（如「归档」/「改名」）…"
    }
    /// 当前选中项算出的展示内容 + 7 色标签命中态。
    func refreshInspectorContent() {
        let files = selectedFiles
        // 逐条写真实权限（取不到就写「—」），不编造。
        let perms: String? = {
            guard files.count == 1, let first = files.first else { return nil }
            if first.isSystemProtected { return "只读保护" }
            return FileManager.default.isWritableFile(atPath: first.path) ? "可读写" : "只读"
        }()
        inspectorContent = FFBottomDockInspectorContent.make(
            entries: files,
            permissions: perms,
            extraSizeResolver: { [weak self] entry in self?.inspectorFolderSizeText(for: entry) },
            folderItemCountResolver: { [weak self] entry in self?.inspectorFolderItemCountText(for: entry) },
            imageInfoResolver: { [weak self] entry in self?.inspectorImageInfoText(for: entry) },
            mediaDurationResolver: { [weak self] entry in self?.inspectorMediaDurationText(for: entry) },
            archiveEntryCountResolver: { [weak self] entry in self?.inspectorArchiveEntryCountText(for: entry) })
        inspectorActiveTags = Set(files.flatMap { $0.tags.map(\.color) })
        inspectorHost?.rootView = makeInspectorView()
        startInspectorFolderScanIfNeeded(files)
        startInspectorMetadataScanIfNeeded(files)
    }

    // MARK: - Thumbnail

    func loadThumbnail() {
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

    // MARK: - 工具方法



    // MARK: - (权限字段已在 1.6 重设计中移除，如需恢复可参考 git 历史)

    // M04: lazy 带初始值属于存储属性，extension 不能声明，必须留在主类。
    /// 行高测量台：脱离真实层级、按给定宽度独立排版。
    /// 放在真实列里测量会读到尚未重排的父视图宽度（F-02）。
    /// AppKit 没有 UIKit 的 `systemLayoutSizeFitting(_:withHorizontalFittingPriority:
    /// verticalFittingPriority:)`——把行临时全量放入测量列、flush 后读取真实 frame 高度。
    lazy var flowMeasureRig: (host: NSView, column: NSStackView) = {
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

    // MARK: - M04 · 跨 extension 共享的存储属性
    // 拆 extension 后仍留在主类：Swift 的 extension 不能声明实例存储属性。
    var inspectorFolderScanPath: String?
    var inspectorFolderItemCount: String?
    var inspectorFolderSize: String?
    var inspectorFolderScanGeneration = 0
    var inspectorMetaScanPath: String?
    var inspectorImageDimensions: String?
    var inspectorImageColorSpace: String?
    var inspectorMediaDuration: String?
    var inspectorArchiveEntryCount: String?
    var inspectorMetaScanGeneration = 0
    var descriptionShowingHint = false
    var isFlowDeferred = false
}

// MARK: - NSTextFieldDelegate（文件说明编辑）

extension ExpandableDetailsBar: NSTextFieldDelegate {

    /// 文件说明编辑结束（焦点离开或按回车）：保存到 Finder 注释并退出编辑模式
    func control(_ control: NSControl,
                 textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        if control === nameField,
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            nameField.stringValue = entry?.name ?? nameField.stringValue
            nameField.isEditable = false
            nameField.isBezeled = false
            nameField.drawsBackground = false
            window?.makeFirstResponder(nil)
            return true
        }
        // v0.8.1 Task 2.3：AI 输入条 Esc 退出（不把 Esc 漏给文件列表）。
        if control === aiTextField,
           commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            closeAICommandBar()
            return true
        }
        return false
    }

    /// v0.8.1 Task 2.3：AI 输入条逐字实时过滤（走 applySearchQuery 单一口）。
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === aiTextField else { return }
        onAIQueryChange?(field.stringValue)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field === descriptionField else {
            // v0.7.4 项 3：名称字段编辑结束 → 提交改名
            if let field = obj.object as? NSTextField, field === nameField {
                commitNameEditing()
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

/// v0.8.1 Task 2.3：AI 输入条三段渐变底（紫 12% → 透明 → 蓝 10%）。
/// 设计系统 .smart-dock.ai-bar 的 linear-gradient 同构，用 CAGradientLayer 实现。
final class FFAICommandGradientView: NSView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CAGradientLayer()
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.colors = [
            FFDesign.Color.aiAccent.withAlphaComponent(0.12).cgColor,
            NSColor.clear.cgColor,
            NSColor.systemBlue.withAlphaComponent(0.10).cgColor,
        ]
        gradient.locations = [0.0, 0.34, 1.0]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
    }

    required init?(coder: NSCoder) { fatalError("FFAICommandGradientView 不支持 IB 初始化") }
}

