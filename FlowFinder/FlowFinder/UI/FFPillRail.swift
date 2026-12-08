import AppKit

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

    init(id: String,
         title: String,
         isFocused: Bool = false,
         isLocked: Bool = false,
         isVisibleCard: Bool = false,
         canClose: Bool = true,
         icon: FFIconName = .folder,
         lockedSlotCount: Int = 0,
         acceptsFileDrop: Bool = true) {
        self.id = id
        self.title = title
        self.isFocused = isFocused
        self.isLocked = isLocked
        self.isVisibleCard = isVisibleCard
        self.canClose = canClose
        self.icon = icon
        self.lockedSlotCount = lockedSlotCount
        self.acceptsFileDrop = acceptsFileDrop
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

    /// 共享视口外框的描边宽度（0.5pt 极细，避免抢药丸本体）。
    static let viewportBorderWidth: CGFloat = 0.5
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

    /// 药丸左侧固定占用（内边距 + 图标占位 + 间距）。
    static var leadingWidth: CGFloat { horizontalPadding + iconSlot + titleGap }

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

// MARK: - 药丸轨道

/// 顶栏中部的横向药丸轨道：映射全部卡片，可见卡片被共享视口外框包住。

/// 2026-11-26 T10 SwiftUI 重写（P4 绞杀者薄壳）：
/// - **画**：全部委托给 `FFPillRailSwiftUIView`（GlassEffectContainer + glassEffect），
///   相邻药丸的玻璃自动融合、焦点与拖文件悬停靠 tint 表达，不再手绘圆角与描边。
/// - **吃事件**：`FFPillHitView` 是一层完全透明的 NSView，位置由 `FFPillRailLayout`
///   逐枚给定；拖排 / 拖出拆窗 / 拖文件 350ms 切卡 / 右键菜单都在这一层，
///   因为这些行为需要屏幕坐标与跨窗口判定，SwiftUI 里做不到。
/// - **对外 API 一字未改**：`pills` / `pillViews` / `addButton` / 全部回调 / 全部测试钩子
///   都还在，`PaneTabs`、`MainWindowController+DockOverlays` 与 6 个测试文件零改动。
final class FFPillRailView: NSView, FFRegionAware {

    /// P01（2026-12-03）：轨道空白区属于标题栏拖动区（.title）；
    /// 单枚药丸由 FFPillHitView(.panel) 独立承接点击与拖排，+ 号由 NSControl 自动短路。
    var ffRegion: FFRegion { .title }

    /// 当前药丸（按轨道顺序）
    private(set) var pills: [FFPillSpec] = []
    /// 是否紧凑态
    private(set) var isCompact = false

    /// 兼容旧 API：共享视口外框（SwiftUI 已接管绘制，此视图恒隐藏）。
    /// M04：外框自绘类已退役（SwiftUI 接管绘制），这里只保留一个几何占位视图供落点判定与测试读 frame。
    let viewportFrame = NSView()
    /// 药丸命中层（= 旧的 pillViews；几何由 SwiftUI 同一份 layout 给定）。
    private(set) var pillViews: [FFPillHitView] = []

    /// 兼容旧 API：⊕ 新建钮（SwiftUI 已接管绘制，此钮恒隐藏但保留几何与回调）。
    let addButton = FFCircleIconButton(frame: .zero)
    var onAddCard: (() -> Void)?

    var onSelectPill: ((String) -> Void)?
    var onClosePill: ((String) -> Void)?
    var onDetachPill: ((String) -> Void)?
    var onSlideToPill: ((String) -> Void)?
    var onToggleLockPill: ((String) -> Void)?
    /// N03：三栏双锁时「替换 N 号锁位」（参数：药丸 id、锁位下标）。
    var onReplaceLockPill: ((String, Int) -> Void)?
    var onCopyPathPill: ((String) -> Void)?
    private(set) var dropHoverPillID: String?

    // MARK: - T10：轨内拖排 / 拖出拆窗 / 横向滚动

    var onReorderPill: ((String, Int) -> Void)?
    var onHoverActivatePill: ((String) -> Void)?
    /// N04：拖文件悬停到某枚药丸（id, 是否悬停）—— 由轨道转给主窗做光标/提示联动。
    var onDropHoverChanged: ((String, Bool) -> Void)?
    /// N04：文件落到药丸上（id, 文件 URL, 是否强制复制）→ 主窗文件搬运管线。
    var onDropFileURLs: ((String, [URL], Bool) -> Bool)?
    private(set) var draggedPillID: String?
    /// F02：被拖药丸相对原位的光标位移（实时跟手，松手归零）。
    private(set) var draggedPillOffset: CGSize = .zero
    /// F02：拖拽中的插入位（其他药丸据此让位、并画出强调色插入线）。
    private(set) var dragInsertionIndex: Int?
    /// F02：按下态药丸 id（SwiftUI 做 0.97 微缩反馈）。
    private(set) var pressedPillID: String?
    /// F02：拖拽起点的轨道本地坐标（算位移用）。
    private var dragStartLocalPoint: NSPoint?
    private(set) var scrollOffset: CGFloat = 0
    /// 鼠标悬停在哪枚药丸（决定 ✕ 是否出现）。
    private(set) var hoveredPillID: String?

    /// SwiftUI 渲染宿主。
    private var railHost: FFPillRailHostingView<FFPillRailSwiftUIView>?
    /// 当前布局（唯一几何真源，SwiftUI 与命中层共用）。
    private(set) var layoutModel = FFPillRailLayout()

    /// 轨道内容总宽（含 ⊕ 与两侧内边距）。
    var contentWidth: CGFloat {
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
    }

    func setDropHover(_ id: String?) {
        dropHoverPillID = id
        for view in pillViews { view.setDropHovered(view.spec.id == id) }
        syncRailContent()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFPillRailView 不支持 IB 初始化") }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // 旧外框只保留对象（测试读它存在与否），不再参与绘制。
        viewportFrame.isHidden = true
        addSubview(viewportFrame)
        // ⊕ 仍由这个 AppKit 圆钮真正吃点击：SwiftUI 只画那枚玻璃加号，
        // 圆钮本体近乎透明但保持可见与真实几何（isHidden=false），否则紧凑态点不动。
        // P01（2026-12-03）：alphaValue 由 0 改为 0.01——AppKit 中 alphaValue == 0 的视图
        // 会被部分系统路径跳过命中测试，导致「+」点不动；0.01 肉眼不可见但能稳定命中。
        addButton.alphaValue = 0.01
        addButton.setCompact(true)
        addButton.setIcon(.plus)
        addButton.tooltipText = "新建目录卡片 (⌘T)"
        addButton.target = self
        addButton.action = #selector(handleAddCard)
        addSubview(addButton)

        let host = FFPillRailHostingView(rootView: makeRailView())
        host.onScrollWheel = { [weak self] event in
            guard let self, self.isScrollable else { return false }
            self.scrollWheel(with: event)
            return true
        }
        addSubview(host)
        railHost = host
        // P01（2026-12-03）：SwiftUI 宿主铺满整条轨道且 hitTest 恒返回 nil（纯画布），
        // 但 z 序必须保证 ⊕ 在其之上——否则宿主先接走命中，加号仍然点不动。
        addButton.removeFromSuperview()
        addSubview(addButton)
    }

    @objc private func handleAddCard() {
        onAddCard?()
    }

    /// T10-G：药丸命中层与 SwiftUI 绘制共用同一份 layout 结果，
    /// 否则肉眼药丸与可点区域会错位（SwiftUI 换排后尤其容易）。
    var pillFramesForTesting: [NSRect] { layoutModel.pillFrames }
    /// 兼容旧断言：仅第一段。新代码请用 `viewportFramesForTesting`。
    var viewportFrameRectForTesting: NSRect? { layoutModel.viewportFrames.first }
    /// 分段外框（每段只框住连续可见的一组药丸）。
    var viewportFramesForTesting: [NSRect] { layoutModel.viewportFrames }
    /// 药丸的可见性快照，供「外框不得吞隐藏药丸」这类断言使用。
    var pillVisibilityForTesting: [Bool] { pills.map { $0.isVisibleCard } }
    var addFrameForTesting: NSRect { layoutModel.addFrame }
    var addButtonForTesting: FFCircleIconButton { addButton }
    var pillTitles: [String] { pillViews.map { $0.titleText } }
    var viewportFrameVisible: Bool { !layoutModel.viewportFrames.isEmpty }
    var pillIconNamesForTesting: [FFIconName] { pillViews.map(\.spec.icon) }
    var visibleCardPillCount: Int { pills.filter { $0.isVisibleCard }.count }

    func update(pills newPills: [FFPillSpec], compact: Bool) {
        pills = newPills
        isCompact = compact
        rebuildIfNeeded()
        needsLayout = true
    }

    private func rebuildIfNeeded() {
        let sameShape = pillViews.count == pills.count
            && zip(pillViews, pills).allSatisfy { $0.spec.id == $1.id }
        if sameShape {
            for (view, spec) in zip(pillViews, pills) {
                view.update(spec: spec, compact: isCompact)
            }
            syncRailContent()
            needsLayout = true
            return
        }
        pillViews.forEach { $0.removeFromSuperview() }
        pillViews = pills.map { spec in
            let view = FFPillHitView(spec: spec, compact: isCompact)
            view.onSelect = { [weak self] in self?.onSelectPill?(spec.id) }
            view.onClose = { [weak self] in self?.onClosePill?(spec.id) }
            view.onDetach = { [weak self] in self?.onDetachPill?(spec.id) }
            view.onSlideTo = { [weak self] in self?.onSlideToPill?(spec.id) }
            view.onToggleLock = { [weak self] in self?.onToggleLockPill?(spec.id) }
            view.onReplaceLock = { [weak self] slot in self?.onReplaceLockPill?(spec.id, slot) }
            view.onCopyPath = { [weak self] in self?.onCopyPathPill?(spec.id) }
            view.onPressChanged = { [weak self] id, pressed in
                guard let self else { return }
                self.pressedPillID = pressed ? id : (self.pressedPillID == id ? nil : self.pressedPillID)
                self.syncRailContent()
            }
            view.onDragBegan = { [weak self] id in
                guard let self else { return }
                self.draggedPillID = id
                self.draggedPillOffset = .zero
                self.dragStartLocalPoint = self.localPoint(fromScreen: NSEvent.mouseLocation)
                self.dragInsertionIndex = self.pillViews.firstIndex(where: { $0.spec.id == id })
                self.syncRailContent()
            }
            view.onDragMoved = { [weak self] _, screenPoint in
                guard let self else { return }
                self.updateDragOffset(to: screenPoint)
            }
            view.onDragEnded = { [weak self] id, point in
                guard let self else { return }
                self.draggedPillOffset = .zero
                self.dragStartLocalPoint = nil
                self.dragInsertionIndex = nil
                self.finishDrag(id: id, at: point)
                self.syncRailContent()
            }
            view.onHoverActivate = { [weak self] id in
                self?.onHoverActivatePill?(id)
            }
            view.onHoverChanged = { [weak self] id, inside in
                guard let self else { return }
                self.hoveredPillID = inside ? id : (self.hoveredPillID == id ? nil : self.hoveredPillID)
                self.syncRailContent()
            }
            view.onRequestContextMenu = { [weak self] hitView, event in
                self?.presentContextMenu(for: hitView, event: event)
            }
            // N04：拖文件悬停 —— 先本地记状态驱动 SwiftUI 光环，再上报主窗。
            view.onDropHoverChanged = { [weak self] id, hovered in
                guard let self else { return }
                self.dropHoverPillID = hovered ? id : (self.dropHoverPillID == id ? nil : self.dropHoverPillID)
                self.syncRailContent()
                self.onDropHoverChanged?(id, hovered)
            }
            // N04：文件真正落到药丸 —— 转给主窗搬运管线（冲突弹窗 / 进度条 / ⌘Z 都在那里）。
            view.onDropFileURLs = { [weak self] id, urls, forceCopy in
                self?.onDropFileURLs?(id, urls, forceCopy) ?? false
            }
            addSubview(view)
            return view
        }
        syncRailContent()
    }

    /// F02：屏幕坐标 -> 轨道本地坐标（无窗口时按原值当作本地坐标，供单测）。
    private func localPoint(fromScreen screenPoint: NSPoint) -> NSPoint {
        guard let window else { return screenPoint }
        return convert(window.convertPoint(fromScreen: screenPoint), from: nil)
    }

    /// F02：实时跟手 —— 位移取「当前本地点 - 起点」，并按落点重算插入位。
    /// 旧实现只 `needsLayout = true`，被拖药丸纹丝不动，松手才瞬移。
    private func updateDragOffset(to screenPoint: NSPoint) {
        guard draggedPillID != nil, let start = dragStartLocalPoint else { return }
        let local = localPoint(fromScreen: screenPoint)
        draggedPillOffset = CGSize(width: local.x - start.x, height: local.y - start.y)
        guard let id = draggedPillID,
              let source = pillViews.firstIndex(where: { $0.spec.id == id }) else { return }
        var insertion = 0
        for (index, view) in pillViews.enumerated() where index != source {
            let mid = view.frame.midX
            if local.x > mid { insertion += 1 }
        }
        if insertion != dragInsertionIndex {
            dragInsertionIndex = insertion
            pickUpCursorForDrag()
        }
        syncRailContent()
    }

    /// 拖拽期间光标用 closedHand，出窗拆窗候选时切换提示。
    private func pickUpCursorForDrag() {
        NSCursor.closedHand.set()
    }

    /// 拖动收尾：出窗 > 36pt 拆窗，否则按落点算插入位并回调重排。
    private func finishDrag(id: String, at screenPoint: NSPoint) {
        draggedPillID = nil
        pressedPillID = nil
        guard let index = pillViews.firstIndex(where: { $0.spec.id == id }) else { return }
        if let frame = window?.frame {
            let outside = frame.insetBy(dx: -FFPillRailMath.tearOffThreshold,
                                         dy: -FFPillRailMath.tearOffThreshold)
            if !outside.contains(screenPoint) {
                onDetachPill?(id)
                scrollOffset = 0
                needsLayout = true
                return
            }
        }
        // 无窗口（单测 / 装配期）时传入的点已经是轨道本地坐标，直接用。
        let localPoint: NSPoint
        if let window {
            localPoint = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        } else {
            localPoint = screenPoint
        }
        var insertion = 0
        for view in pillViews where view.spec.id != id {
            if localPoint.x > view.frame.midX { insertion += 1 }
        }
        if insertion != index { onReorderPill?(id, insertion) }
        needsLayout = true
    }

    /// 右键菜单：由轨道统一弹（SwiftUI 层弹不出 NSMenu）。
    private func presentContextMenu(for hitView: FFPillHitView, event: NSEvent) {
        let titles = FFDynamicContextMenuBuilder.Titles.self
        let spec = hitView.spec
        let menu = NSMenu()
        for item in FFDynamicContextMenuBuilder.items(for: .topbarCardPill(cardIndex: 0)) {
            if item.role == .separator {
                menu.addItem(.separator())
                continue
            }
            if item.title == titles.lockToLeft, spec.isLocked { continue }
            if item.title == titles.unlockFromLeft, !spec.isLocked { continue }
            // N03：三栏双锁（锁区 2 张）时，锁定项升级成二级菜单 —— 主项仍是
            // 「锁定固定到左侧」，下面追加「替换已锁定卡片」子菜单，逐锁位替换。
            if item.title == titles.lockToLeft,
               !spec.isLocked,
               spec.lockedSlotCount >= 2,
               let replace = hitView.onReplaceLock {
                let parent = NSMenuItem(title: "替换已锁定卡片", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for slot in 0..<spec.lockedSlotCount {
                    let label = "替换 \(slot + 1) 号锁位「\(Self.lockSlotLabel(slot))」"
                    let child = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                    child.representedObject = MenuActionBox { replace(slot) }
                    child.target = self
                    child.action = #selector(handleMenuItem(_:))
                    sub.addItem(child)
                }
                parent.submenu = sub
                menu.addItem(parent)
            }
            let action: (() -> Void)?
            switch item.title {
            case titles.slideToCard: action = hitView.onSlideTo
            case titles.lockToLeft, titles.unlockFromLeft: action = hitView.onToggleLock
            case titles.detachCard: action = hitView.onDetach
            case titles.copyPath: action = hitView.onCopyPath
            case titles.closeCard: action = hitView.onClose
            default: action = nil
            }
            guard let action else { continue }
            let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            menuItem.image = item.title == titles.detachCard
                ? FFIcon.template(.squareSplitHorizontal, size: FFIcon.Metrics.menu)
                : (item.title == titles.copyPath
                    ? FFIcon.template(.copy, size: FFIcon.Metrics.menu)
                    : (item.title == titles.closeCard
                        ? FFIcon.template(.x, size: FFIcon.Metrics.menu) : nil))
            menuItem.representedObject = MenuActionBox(action)
            menuItem.target = self
            menuItem.action = #selector(handleMenuItem(_:))
            menu.addItem(menuItem)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: hitView)
    }

    /// 锁位显示名（1 号锁位「A」、2 号锁位「B」…），最多到 D。
    static func lockSlotLabel(_ slot: Int) -> String {
        let letters = ["A", "B", "C", "D"]
        guard letters.indices.contains(slot) else { return "\(slot + 1)" }
        return letters[slot]
    }

    @objc private func handleMenuItem(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuActionBox)?.action()
    }

    /// 让 NSMenuItem 能携带闭包（AppKit 的 target/action 只认 selector）。
    private final class MenuActionBox: NSObject {
        let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
    }

    private func makeRailView() -> FFPillRailSwiftUIView {
        FFPillRailSwiftUIView(pills: pills,
                              compact: isCompact,
                              railHeight: bounds.height,
                              scrollOffset: scrollOffset,
                              hoveredPillID: hoveredPillID,
                              dropHoverPillID: dropHoverPillID,
                              draggedPillID: draggedPillID,
                              draggedPillOffset: draggedPillOffset,
                              dragInsertionIndex: dragInsertionIndex,
                              pressedPillID: pressedPillID,
                              onSelectPill: { [weak self] id in self?.onSelectPill?(id) },
                              onClosePill: { [weak self] id in self?.onClosePill?(id) },
                              onHoverPill: { [weak self] id in self?.hoveredPillID = id; self?.syncRailContent() },
                              onAddCard: { [weak self] in self?.onAddCard?() })
    }

    /// 内容有变就整体换 rootView（SwiftUI 无增量 diff 接口，重灌成本可忽略）。
    private func syncRailContent() {
        railHost?.update(rootView: makeRailView())
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }

        // 滚动偏移先夹住，避免内容缩短后残留越界偏移。
        let maxOffset = max(0, contentWidth - bounds.width)
        scrollOffset = min(max(0, scrollOffset), maxOffset)

        layoutModel = FFPillRailLayout.compute(pills: pills,
                                               compact: isCompact,
                                               railHeight: bounds.height,
                                               scrollOffset: scrollOffset)

        railHost?.update(rootView: makeRailView())
        railHost?.frame = bounds

        // 命中层严格按同一份 layout 摆放——肉眼看到的药丸与可点区域永远重合。
        for (offset, view) in pillViews.enumerated() {
            guard layoutModel.pillFrames.indices.contains(offset) else { continue }
            view.frame = layoutModel.pillFrames[offset]
        }

        // 兼容：旧外框与旧 ⊕ 只更新几何（供落点判定与测试读），不参与绘制。
        if let frameRect = layoutModel.viewportFrame {
            viewportFrame.frame = frameRect
        }
        addButton.frame = layoutModel.addFrame
    }
}