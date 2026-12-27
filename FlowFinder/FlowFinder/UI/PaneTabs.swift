import Cocoa
import Defaults

// MARK: - 标签会话

/// 一个浏览标签的完整快照。
/// 标签 = 面板的一次独立浏览会话（路径 + 返回栈 + 排序 / 视图模式 / 分组 / 标签筛选）。
struct PaneTabSession {
    let id: UUID
    var state: PaneState
    /// 2026-10-20 #4：占位标签标记。面板被搬空后只剩占位，
    /// 用它判断「这个面板空了 → 该关窗」。
    var isPlaceholder: Bool = false
    /// 2026-10-27 B0：最近一次被使用（选中 / 新建 / 插入 / 整组替换）的时间。
    /// 双栏→单栏合并时按它做 MRU 排序。
    var lastUsedAt: Date = .distantPast
    /// 2026-10-27 B0：自动创建的默认标签（面板初始/折叠后补位）。
    /// 从未导航过的自动标签在双→单合并时被丢弃。
    var isAutoCreatedDefault: Bool = false
    /// B1 异构标签：文件浏览或某个工具页。默认文件，旧会话/旧调用点行为不变。
    var content: FFTabContent = .files

    init(id: UUID = UUID(), state: PaneState) {
        self.id = id
        self.state = state
    }

    static func startCard() -> PaneTabSession {
        var tab = PaneTabSession(state: PaneState())
        tab.content = .newCard
        return tab
    }

    var isFileTab: Bool { content.isFiles }

    var toolID: FFToolTabID? { content.toolID }

    /// 标签标题：工具标签取工具名；文件标签根路径显示卷名，其余取最后一段
    var title: String {
        // Q02：起始页标签的标题固定为「新建卡片」，不跟随继承来的目录路径。
        if case .newCard = content { return "新建卡片" }
        // R00a（2026-12-03，Plan 05）：搜索卡的卡头主标题恒为「搜索」，
        // 不再把继承来的目录名（如 q05fixture）当作卡名——那是范围，不是身份。
        if case .search = content { return "搜索" }
        // P0-3（Plan 09 · M1）：预览卡的卡头主标题必须是**真实文件名**，
        // 而不是工具名「文件预览」。旧实现走 `toolID.title`，卡头永远写死「文件预览」，
        // 用户在两张预览卡并排时根本分不清哪张是哪个文件。
        if case .tool(.preview) = content {
            let fileName = (state.path as NSString).lastPathComponent
            return fileName.isEmpty ? FFToolTabID.preview.title : fileName
        }
        if let toolID { return toolID.title }
        // B3 SF-4：智能文件夹标签显示文件夹名，而不是 `.savedSearch` 文件名。
        if let smart = state.smartFolder { return smart.name }
        // N00：根卷名统一走 FFVolumeDisplayName，别再硬编码 Macintosh HD。
        if state.path.isEmpty { return "新标签页" }
        return FFVolumeDisplayName.displayName(forPath: state.path)
    }
}

/// 单个面板的标签集合与激活索引。
/// 纯数据 + 纯函数（新建 / 关闭 / 移动 / 选择），不依赖 AppKit，便于单测。
final class PaneTabsStore {
    private(set) var tabs: [PaneTabSession]
    private(set) var activeIndex: Int = 0

    init(initial: PaneTabSession) {
        tabs = [initial]
    }

    var count: Int { tabs.count }
    /// Wave 3 · W3-3.1（SSOT 顶栏终稿）：**取消「至少保留 1 张卡」的硬拦截**。
    ///
    /// 旧实现恒 `tabs.count > 1`，于是最后一张卡的关闭钮永远是灰的 ——
    /// 用户想让窗口空下来就必须另开一张再关一张，是很别扭的绕路。
    /// 现在恒真：关倒数第 2 张进单栏铺满、关最后 1 张弹退出确认（见 `closePill`）。
    var canClose: Bool { true }
    var active: PaneTabSession { tabs[activeIndex] }

    /// B3 SF-4：按索引替换某个标签的浏览状态（复用智能文件夹标签时同步最新条件）。
    func updateState(at index: Int, _ state: PaneState) {
        guard tabs.indices.contains(index) else { return }
        tabs[index].state = state
    }

    /// 把当前面板状态写回激活标签（导航 / 换排序 / 切视图后调用）
    func updateActiveState(_ state: PaneState) {
        guard tabs.indices.contains(activeIndex) else { return }
        // B3 SF-4 review I3：工具标签不承载文件会话。若当前激活的是工具标签，
        // 把文件面板状态写进去会污染工具标签（甚至让它看起来像个智能文件夹标签）。
        guard tabs[activeIndex].isFileTab else { return }
        // 2026-10-27 B0：路径一旦变化就说明用户真正用这个标签导航过，
        // 它不再是「从未导航的自动默认标签」。
        if tabs[activeIndex].state.path != state.path {
            tabs[activeIndex].isAutoCreatedDefault = false
        }
        tabs[activeIndex].state = state
    }

    /// B3 SF-4 review I3：按 URL 查找可复用的智能文件夹「文件」标签。
    ///
    /// - 工具标签一律不参与复用（工具页的 `state` 只是占位快照，不能承载虚拟源）；
    /// - URL 先 `standardizedFileURL`，避免 `/a/../b.savedSearch` 之类写法漏匹配。
    func firstFileTabIndex(matchingSmartFolder folder: SmartFolder) -> Int? {
        let target = folder.url.standardizedFileURL
        return tabs.firstIndex { session in
            session.isFileTab
                && !session.isPlaceholder
                && session.state.smartFolder?.url.standardizedFileURL == target
        }
    }

    @discardableResult
    func add(_ session: PaneTabSession, at index: Int? = nil) -> Int {
        removeLonePlaceholder()
        let target = min(max(index ?? tabs.count, 0), tabs.count)
        tabs.insert(session, at: target)
        activeIndex = target
        tabs[activeIndex].lastUsedAt = Date()
        return target
    }

    @discardableResult
    func close(at index: Int) -> Bool {
        // Wave 3 · W3-3.1：允许关到只剩 0 张 —— 调用方（`closeTab`）负责
        // 「关倒数第 2 张进单栏」「关最后 1 张弹退出确认」，这一层不再代它拦。
        guard tabs.indices.contains(index) else { return false }
        tabs.remove(at: index)
        if index < activeIndex {
            activeIndex -= 1
        } else if index == activeIndex {
            activeIndex = min(index, tabs.count - 1)
        }
        return true
    }

    @discardableResult
    func select(_ index: Int) -> Bool {
        guard tabs.indices.contains(index), index != activeIndex else { return false }
        activeIndex = index
        tabs[activeIndex].lastUsedAt = Date()
        return true
    }

    /// Q02：就地改写某个标签的内容类型与状态（起始页选定目标后整张卡替换，不新增标签）。
    ///
    /// 起始页本身没有目录会话，替换时把调用方算好的 `state` 一并写进去，避免
    /// 「先改成 .files 再 restoreSession」中间态触发一次空目录加载。
    @discardableResult
    func replaceContent(at index: Int, with content: FFTabContent, state: PaneState) -> Bool {
        guard tabs.indices.contains(index) else { return false }
        tabs[index].content = content
        tabs[index].state = state
        tabs[index].isPlaceholder = false
        tabs[index].isAutoCreatedDefault = false
        tabs[index].lastUsedAt = Date()
        return true
    }

    /// 拖动重排：`to` 为插入位置（0...count）
    @discardableResult
    func move(from: Int, to: Int) -> Bool {
        guard tabs.indices.contains(from), to >= 0, to <= tabs.count, from != to else { return false }
        let item = tabs.remove(at: from)
        var target = to
        if from < target { target -= 1 }
        target = min(max(target, 0), tabs.count)
        tabs.insert(item, at: target)
        if activeIndex == from {
            activeIndex = target
        } else {
            if from < activeIndex { activeIndex -= 1 }
            if target <= activeIndex { activeIndex += 1 }
        }
        return true
    }

    /// T10 跨面板拖排用：把某个标签从本集合摘出（既不关闭也不销毁），返回该会话。
    /// `close(at:)` 不能用于这里——它会拒绝只剩一个标签的集合，而跨栏拖排恰恰
    /// 经常发生在「本侧只剩一个标签」时（左一右二拖过去）。
    func detach(at index: Int) -> PaneTabSession? {
        guard tabs.indices.contains(index) else { return nil }
        let session = tabs.remove(at: index)
        if index < activeIndex {
            activeIndex -= 1
        } else if index == activeIndex {
            activeIndex = min(index, max(0, tabs.count - 1))
        }
        return session
    }

    func insert(_ session: PaneTabSession, at index: Int, activate: Bool = true) {
        removeLonePlaceholder()
        let target = min(max(index, 0), tabs.count)
        tabs.insert(session, at: target)
        if activate || tabs.count == 1 {
            activeIndex = target
            tabs[activeIndex].lastUsedAt = Date()
        } else if target <= activeIndex {
            activeIndex += 1
        }
    }

    /// 占位标签只代表「这个面板空了」。真实标签进来时填回占位，
    /// 而不是留下「占位 + 标签」——否则单标签拖回自己的标签条会多出一个标签。
    private func removeLonePlaceholder() {
        guard tabs.count == 1, tabs[0].isPlaceholder else { return }
        tabs.removeAll()
        activeIndex = 0
    }

    // MARK: B5 整组合并 / 拆分

    /// 整组合并（#5b）：把 other 的全部标签按原顺序追加到末尾，
    /// 激活被拖组的激活标签。other 清空后由调用方补占位。
    /// 追加后被拖激活标签位于返回的 index。
    @discardableResult
    func absorb(_ other: PaneTabsStore) -> Int {
        let moved = other.tabs
        let movedActive = other.activeIndex
        other.tabs.removeAll()
        other.activeIndex = 0
        let base = tabs.count
        tabs.append(contentsOf: moved)
        activeIndex = base + movedActive
        return activeIndex
    }

    /// 清空并补一个占位标签（被并侧在单窗期间不可见，切回双窗时保底有会话）
    func resetToPlaceholder(_ session: PaneTabSession) {
        tabs = [session]
        activeIndex = 0
    }

    /// 按 id 移除标签（拆分时从活动组取走被拖标签）
    @discardableResult
    func remove(sessionID: UUID) -> Bool {
        guard let i = tabs.firstIndex(where: { $0.id == sessionID }) else { return false }
        tabs.remove(at: i)
        if i < activeIndex {
            activeIndex -= 1
        } else if i == activeIndex {
            activeIndex = min(i, tabs.count - 1)
        }
        return true
    }

    /// 整组替换（拆分时对侧组直接换成被拖标签）
    /// **W6-0A.1**：按下标关闭（不触发「退出确认」语义的纯数据层接口）。
    ///
    /// 与 `removeSelected` 的差别：这里**允许关掉最后一个**（由调用方负责补一个文件标签），
    /// 供预览卡还原流程在中间态使用。
    @discardableResult
    func removeTab(at index: Int) -> PaneTabSession? {
        guard tabs.indices.contains(index) else { return nil }
        let removed = tabs.remove(at: index)
        if tabs.isEmpty { activeIndex = 0 } else { activeIndex = min(activeIndex, tabs.count - 1) }
        return removed
    }

    func replaceAll(_ newTabs: [PaneTabSession], activeAt index: Int = 0) {
        tabs = newTabs
        activeIndex = min(max(index, 0), max(tabs.count - 1, 0))
    }

    /// 整组替换（2026-10-27 B0：双→单合并后写回左栏）。
    /// 空数组不覆盖，避免把面板写成没有标签的非法状态。
    func replaceAll(_ newTabs: [PaneTabSession], activeIndex index: Int) {
        guard !newTabs.isEmpty else { return }
        tabs = newTabs
        activeIndex = min(max(index, 0), tabs.count - 1)
        tabs[activeIndex].lastUsedAt = Date()
    }
}

// MARK: - 标签重排的插入位置

/// 标签条重排的纯几何判定。
/// 指针允许落在标签条外扩 `buffer` 的缓冲区内，超出缓冲才算离开。
enum FFTabMetrics {
    static let closeVisualSize: CGFloat = 20
    static let closeHitSize: CGFloat = 24
}

/// 标签关闭按钮：命中 24×24，悬停时绘制 20×20 的柔和底色。
final class FFTabCloseButton: NSButton {
    private var hovering = false {
        didSet { needsDisplay = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovering || isHighlighted {
            let visual = FFTabMetrics.closeVisualSize
            let rect = NSRect(x: (bounds.width - visual) / 2,
                              y: (bounds.height - visual) / 2,
                              width: visual, height: visual)
            NSColor.labelColor.withAlphaComponent(0.10).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
        super.draw(dirtyRect)
    }
}

enum FFTabReorder {
    static func insertionIndex(localPoint: NSPoint,
                               stripBounds: NSRect,
                               buffer: CGFloat,
                               itemMidXs: [CGFloat]) -> Int? {
        let zone = stripBounds.insetBy(dx: -buffer, dy: -buffer)
        guard zone.contains(localPoint) else { return nil }
        let x = min(max(localPoint.x, stripBounds.minX), stripBounds.maxX)
        for (i, midX) in itemMidXs.enumerated() where x < midX {
            return i
        }
        return itemMidXs.count
    }
}

// MARK: - 单个标签

final class PaneTabItemView: NSView, FFRegionAware {

    /// 标签标题（诊断用）
    var titleText: String { titleLabel.stringValue }

    /// 标签本体：唯一能拖面板的把手（条内重排 / 出缓冲搬整块面板）
    var ffRegion: FFRegion { .tab }

    private let folderIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = FFTabCloseButton()
    private var mouseDownPoint: NSPoint?
    /// 高度约束：活动 28（焊死）/ 非活动 24（在 28pt 栈内垂直居中）
    private var heightConstraint: NSLayoutConstraint!
    private var isHovering = false {
        didSet { if isHovering != oldValue { updateAppearance() } }
    }

    var tabSession: PaneTabSession
    var index: Int
    /// 所在标签条的面板侧（拖拽时写入上下文，供跨面板移交判定）
    var side: PaneSide = .left
    /// 所在标签条（2026-10-20 #1：拖动统一由窗口级控制器处理，需要反查标签条）
    weak var strip: PaneTabStripView?
    var isActive: Bool = false {
        didSet { updateAppearance() }
    }
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?

    init(session: PaneTabSession, index: Int) {
        self.tabSession = session
        self.index = index
        super.init(frame: .zero)
        setupUI()
        titleLabel.stringValue = session.title
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI() {
        // 标签本身不再画背景：A1 焊接轮廓由 PaneTabStripBackdrop 统一绘制，
        // 否则活动标签的直角底边会盖住内凹肩线。
        folderIcon.image = FFIcon.template(.folder, size: 14)
        folderIcon.contentTintColor = NSColor.secondaryLabelColor
        folderIcon.imageScaling = .scaleProportionallyDown
        folderIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(folderIcon)

        titleLabel.font = FFDesign.Font.system( FFSizePreference.current.bodyFontSize)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        // N06 步骤 5：标签关闭钮是纯图标钮，必须带原生悬停提示与无障碍标签。
        closeButton.toolTip = "关闭标签 (⌘W)"
        closeButton.setAccessibilityLabel("关闭标签")
        closeButton.image = FFChromeIcon.image(.x, size: FFInteractionPolicy.closeGlyphSize)
        closeButton.contentTintColor = NSColor.secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)

        heightConstraint = heightAnchor.constraint(
            equalToConstant: FFInteractionPolicy.inactiveTabHeight)

        NSLayoutConstraint.activate([
            heightConstraint,
            widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
            widthAnchor.constraint(lessThanOrEqualToConstant: 200),

            // 标签在 NSStackView（flipped）里：正 constant 向下。
            // 内容需要比标签框中心高 3pt 才能落在 22pt 共用中线，因此用负值。
            folderIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            folderIcon.centerYAnchor.constraint(equalTo: centerYAnchor,
                                                constant: -FFTopBarMetrics.tabContentOffset),
            folderIcon.widthAnchor.constraint(equalToConstant: 14),
            folderIcon.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: folderIcon.trailingAnchor, constant: 5),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor,
                                                constant: -FFTopBarMetrics.tabContentOffset),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -4),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor,
                                                constant: -FFTopBarMetrics.tabContentOffset),
            closeButton.widthAnchor.constraint(equalToConstant: FFTabMetrics.closeHitSize),
            closeButton.heightAnchor.constraint(equalToConstant: FFTabMetrics.closeHitSize),
        ])
    }

    func update(session: PaneTabSession, index: Int, active: Bool) {
        self.tabSession = session
        self.index = index
        titleLabel.stringValue = session.title
        isActive = active
    }

    private func updateAppearance() {
        heightConstraint?.constant = isActive
            ? FFInteractionPolicy.activeTabHeight
            : FFInteractionPolicy.inactiveTabHeight

        if isActive {
            titleLabel.textColor = NSColor.labelColor
            titleLabel.font = FFDesign.Font.system( FFSizePreference.current.bodyFontSize,
                                                weight: .medium)
            // Plan 10B · T4：顶栏激活标签的图标同样走可读前景版本。
            folderIcon.contentTintColor = FFAccent.readableForeground()
        } else {
            titleLabel.textColor = NSColor.secondaryLabelColor
            titleLabel.font = FFDesign.Font.system( FFSizePreference.current.bodyFontSize)
            folderIcon.contentTintColor = NSColor.secondaryLabelColor
        }
        // 活动标签常显关闭；非活动标签 hover 时才出现（与访达/浏览器一致）。
        closeButton.isHidden = !(isActive || isHovering)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func refreshAppearance() { updateAppearance() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
    }

    @objc private func handleClose() {
        onClose?()
    }

    /// 标题 label 会吞掉 mouseDown（NSTextField 自身处理点击），导致点标签文字无法切换。
    /// 除关闭按钮外，命中一律归标签本身。
    ///
    /// 注意：`point` 是**父视图坐标系**的点，必须先做 `frame.contains` 判定。
    /// 早期实现直接 `return self`，越界的点也被本视图认领——由于 NSStackView 按
    /// 逆序（最后添加的先问）派发 hitTest，结果是**最后一个标签吞掉整条标签栏**：
    /// 点任何标签都选中最后一个、拖任何标签拖走的也是最后一个。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        if let hit = super.hitTest(point), hit === closeButton || hit.isDescendant(of: closeButton) {
            return hit
        }
        return self
    }

    /// 点击选中由窗口级拖拽控制器在 mouseUp 时统一派发（这里不再自己处理 mouseDown，
    /// 否则会与「拖标签」的判定抢事件）。
    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
    }

}

// MARK: - 标签条

protocol PaneTabStripDelegate: AnyObject {
    func tabStripDidRequestNewTab(_ strip: PaneTabStripView)
    func tabStrip(_ strip: PaneTabStripView, didSelect index: Int)
    func tabStrip(_ strip: PaneTabStripView, didClose index: Int)
    func tabStrip(_ strip: PaneTabStripView, didMoveTabFrom from: Int, to: Int)
    func tabStrip(_ strip: PaneTabStripView, didReceive session: PaneTabSession, at index: Int)
}

/// 标签条背板：画「活动标签 + 两处根部内凹」的合并轮廓并填面板色。
///
/// 2026-10-20 #4：为什么需要这一层——
/// 根部内凹（r2=8）位于「标签左缘再往左」与「面板顶边再往上」的那块区域里，
/// 既不属于标签视图，也不属于面板卡片（卡片有 masksToBounds 画不出来）。
/// 于是单独一层背板，位于所有标签之下、标签条之内，负责把这块填成面板色，
/// 视觉上标签就与面板连成一体。
final class PaneTabStripBackdrop: NSView {

    /// 活动标签在本视图坐标系里的矩形（原点左下）
    var tabRect: NSRect? {
        didSet { if tabRect != oldValue { needsDisplay = true } }
    }

    /// 填充色，必须与面板卡片一致（日间 #F5F5F5 / 夜间 #2D2D2D）
    var fillColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    /// 只负责画，不参与命中
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let tab = tabRect, tab.width > 1, tab.height > 1 else { return }
        fillColor.setFill()
        FFTabSilhouette.tabFootprint(tab: tab, baseline: 0).fill()
    }
}

/// 操作区顶部的浏览器式标签条（2026-10-20 #1：提到窗口顶部那一行，高 28pt，常显）
final class PaneTabStripView: NSView, FFRegionAware {

    /// 标签条属于标题区：空白处起手是「拖窗口」（性质等同系统标题栏）
    var ffRegion: FFRegion { .title }

    weak var delegate: PaneTabStripDelegate?
    var side: PaneSide = .left

    private let stack = NSStackView()
    private let addButton = FFHoverIconButton()
    /// 活动标签与面板的焊接背板（在标签之下）
    private let backdrop = PaneTabStripBackdrop()
    private var items: [PaneTabItemView] = []
    private var sessions: [PaneTabSession] = []
    private var activeIndex: Int = 0

    // MARK: - 面板拖拽（2026-10-20 #1）
    //
    // 标签条现在在窗口顶部那一行（与红绿灯同高）：
    //   - 标签条空白 → 拖窗口（性质等同系统标题栏）
    //   - 标签本身   → 拖动由窗口级 FFPaneDragController 统一处理
    //   空白处必须能被识别成「标签条自己」，因此这里把空白归并到标签条视图上。

    /// 标签条不参与窗口拖动：空白处起手的是「拖面板」
    override var mouseDownCanMoveWindow: Bool { false }

    /// 命中归并：标签与「+」按钮保留自身命中，
    /// 其余（标签栈留白、标签之间的空隙）一律归标签条自己，
    /// 否则会落到 NSStackView 上——那是纯排版容器，点了没有任何反应。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        guard let hit = super.hitTest(point) else { return self }
        if hit === self { return self }
        if hit === stack { return self }
        return hit
    }

    // 标签条空白处的拖动同样由窗口级 `FFPaneDragController` 接管。

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        // 背板铺满整条，位于所有标签之下；A1 焊接轮廓（含 9pt 内凹肩线）由它绘制。
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        backdrop.isHidden = false

        stack.orientation = .horizontal
        // 活动 28 填满栈；非活动 24 在栈内垂直居中 → 两者中心线都是 16pt。
        stack.alignment = .centerY
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let plusButton = addButton
        plusButton.bezelStyle = .inline
        plusButton.isBordered = false
        plusButton.imagePosition = .imageOnly
        plusButton.image = FFChromeIcon.image(.plus, size: FFInteractionPolicy.plusGlyphSize)
        plusButton.contentTintColor = NSColor.secondaryLabelColor
        plusButton.hoverCornerRadius = 6
        plusButton.toolTip = "新建标签页"
        plusButton.target = self
        plusButton.action = #selector(handleNewTab)
        plusButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(plusButton)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 首标签左缘：面板左缘（卡片留白 8）+ 26。
            // 面板圆角 16 + 内凹 9 = 25，26 再留 1pt 平段。
            stack.leadingAnchor.constraint(
                equalTo: leadingAnchor,
                constant: FFActivePaneBorderView.edgeOutset + FFInteractionPolicy.tabInsetFromPanel),
            // 顶部留出「标签上方间隙」（标题带 30 − 活动标签 28 = 2）
            stack.topAnchor.constraint(
                equalTo: topAnchor,
                constant: FFInteractionPolicy.tabTopGap),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),

            // 「+」紧跟最后一个标签（Chrome 式），中心线与标签一致
            plusButton.leadingAnchor.constraint(equalTo: stack.trailingAnchor, constant: 6),
            plusButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            plusButton.bottomAnchor.constraint(equalTo: bottomAnchor,
                                               constant: -FFInteractionPolicy.addButtonBottomInset),
            plusButton.widthAnchor.constraint(equalToConstant: FFInteractionPolicy.topBarHitSize),
            plusButton.heightAnchor.constraint(equalToConstant: FFInteractionPolicy.topBarHitSize),
        ])
    }

    @objc private func handleNewTab() {
        delegate?.tabStripDidRequestNewTab(self)
    }

    // MARK: - 焊接背板（2026-10-20 #4）

    /// 背板填充色 = 面板卡片背景色（由控制器注入，跟随主题）
    func setBackdropColor(_ color: NSColor) {
        backdrop.fillColor = color
    }

    func refreshAppearance() {
        items.forEach { $0.refreshAppearance() }
        addButton.contentTintColor = .secondaryLabelColor
        backdrop.needsDisplay = true
        needsDisplay = true
    }

    /// 取第 index 个标签的视图（拖动浮层用）
    func itemView(at index: Int) -> PaneTabItemView? {
        items.indices.contains(index) ? items[index] : nil
    }

    /// 当前所有标签项（自检用）
    func allTabItems() -> [PaneTabItemView] { items }

    /// “+”按钮在标签条坐标系里的矩形；落点判定把它当无效区。
    var addButtonFrame: NSRect? {
        guard addButton.superview != nil else { return nil }
        return addButton.convert(addButton.bounds, to: self)
    }

    /// 活动标签在本标签条坐标系里的矩形；nil = 没有活动标签
    var activeTabFrame: NSRect? {
        guard let item = items.first(where: { $0.isActive }),
              let parent = item.superview else { return nil }
        return convert(item.frame, from: parent)
    }

    /// 活动标签位置变化时的回调（控制器据此同步发光的合并轮廓）
    var onActiveTabFrameChanged: (() -> Void)?

    /// 把活动标签的位置同步给背板
    private func updateBackdrop() {
        backdrop.tabRect = activeTabFrame
        onActiveTabFrameChanged?()
    }

    override func layout() {
        super.layout()
        // 标签位置由 Auto Layout 决定，布局完才知道最终 frame
        updateBackdrop()
    }

    /// 重绘标签：数量不变时就地更新，避免每次选中变化都重建视图
    func refresh(sessions: [PaneTabSession], activeIndex: Int) {
        self.sessions = sessions
        self.activeIndex = activeIndex

        if items.count != sessions.count {
            rebuildItems()
            return
        }
        for (i, item) in items.enumerated() {
            item.update(session: sessions[i], index: i, active: i == activeIndex)
        }
        needsLayout = true
        self.needsLayout = true
        updateBackdrop()
    }

    private func rebuildItems() {
        // 重建后需要重新算背板（活动标签换了视图对象）
        items.forEach { $0.removeFromSuperview() }
        items.removeAll()
        for (i, session) in sessions.enumerated() {
            let item = PaneTabItemView(session: session, index: i)
            item.side = side
            item.strip = self
            item.isActive = (i == activeIndex)
            item.onSelect = { [weak self] in
                guard let self = self else { return }
                self.delegate?.tabStrip(self, didSelect: i)
            }
            item.onClose = { [weak self] in
                guard let self = self else { return }
                self.delegate?.tabStrip(self, didClose: i)
            }
            stack.addArrangedSubview(item)
            items.append(item)
        }
        needsLayout = true
        self.needsLayout = true
        updateBackdrop()
    }

    // MARK: - 拖放命中（由窗口级接收器调用）

    /// 最后一个标签之后一点的窗口坐标（自检用）
    func windowPointPastLastTab() -> NSPoint? {
        guard let last = items.last else { return nil }
        let local = NSPoint(x: last.frame.maxX + 1, y: last.frame.midY)
        return stack.convert(local, to: nil)
    }

    /// 标签重排的插入指示线
    private var insertionIndicator: FFTabInsertionIndicator?

    var insertionIndicatorForTesting: FFTabInsertionIndicator? { insertionIndicator }

    /// 在指定插入位置显示一条竖线指示。
    ///
    /// 2026-10-20 第七轮：改为 **frame-based**。旧实现每事件改 `centerX` 约束，
    /// 会让整个窗口布局失效，级联到 FileListView 的列重算——拖动卡顿的主因。
    func showInsertionIndicator(atIndex index: Int) {
        guard let x = insertionIndicatorX(forIndex: index) else { return }
        if insertionIndicator == nil {
            let view = FFTabInsertionIndicator()
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
            insertionIndicator = view
        }
        guard let view = insertionIndicator else { return }
        view.frame = NSRect(x: x - 1, y: 3, width: 2, height: bounds.height - 6)
        view.isHidden = false
        view.needsDisplay = true
    }

    /// 移除插入指示线
    func hideInsertionIndicator() {
        insertionIndicator?.removeFromSuperview()
        insertionIndicator = nil
    }

    /// 插入指示线的 x（相对本视图左缘）
    ///
    /// 标签的 frame 在 `stack` 坐标系里，而指示线挂在标签条上；
    /// 必须换算，否则会画到标签条最左端（被 stack 的 34pt 前导偏移吃掉）。
    private func insertionIndicatorX(forIndex index: Int) -> CGFloat? {
        guard !items.isEmpty else { return 8 }
        let x: CGFloat
        if index <= 0 {
            x = items[0].frame.minX
        } else if index >= items.count {
            x = items.last!.frame.maxX
        } else {
            x = items[index].frame.minX
        }
        return stack.convert(NSPoint(x: x, y: 0), to: self).x
    }

    /// 把窗口坐标点换算成插入索引；返回 nil 表示该点不在本标签条内。
    /// 标签条本身不再注册为拖拽目标——统一由 `PaneTabDropReceiver` 判定，
    /// 避免「叠在最上层的接收器抢走本该落到标签条上的 drop」。
    func insertionIndex(atWindowPoint point: NSPoint) -> Int? {
        guard !isHidden, window != nil else { return nil }
        let local = convert(point, from: nil)
        let itemMidXs = items.map { item in
            stack.convert(NSPoint(x: item.frame.midX, y: 0), to: self).x
        }
        guard let index = FFTabReorder.insertionIndex(
            localPoint: local,
            stripBounds: bounds,
            buffer: FFPaneDrag.stripBuffer,
            itemMidXs: itemMidXs
        ) else {
            return nil
        }
        return index
    }
}

// MARK: - 全局顶栏（v0.8.1 Task 1.1：42pt 统一顶栏）

/// 窗口级顶栏：42pt 高，红绿灯右侧依次 ◧ 侧栏 → ‹ 后退 → › 前进 → ↩ 撤销，
/// 中部横向药丸轨道映射全部卡片（可见卡片由共享视口外框包裹），右侧工具簇
/// ⊞ 总览 / ⇄ 同步 / 🔍 查重 / 🧩 插件 / ⚙️ 设置，外加既有的主题与单双栏切换。
///
/// 标签组仍保留在视图树里（Task 1.2 卡片栈接管后再移除），但默认隐藏：
/// 中部空间交给药丸轨道，避免两套导航同时出现。


final class FFGlobalTopBar: NSView, FFRegionAware {
    var ffRegion: FFRegion { .title }

    // MARK: 02 终局 · 左右簇渲染签名（仅在视觉输入真正变化时更新宿主）

    struct LeftClusterActionSignature: Equatable {
        let id: String
        let systemName: String
        let tooltip: String
        let isEnabled: Bool
    }

    struct SidebarToggleRenderSignature: Equatable {
        let sidebarActive: Bool
        let sidebarExpanded: Bool
    }

    struct LeftClusterRenderSignature: Equatable {
        let backOnlyCompact: Bool
        let showsNavigation: Bool
        let canGoBack: Bool
        let canGoForward: Bool
        let showsGoUp: Bool
        let canGoUp: Bool
        let extraActions: [LeftClusterActionSignature]
    }

    struct RightClusterRenderSignature: Equatable {
        let isOverviewActive: Bool
        let autoFoldedRightIDs: [String]
        let maxAllowedColumns: Int
        let effectiveColumns: Int
        let isSearchExpanded: Bool
        let isAppearanceExpanded: Bool
        let searchFieldWidth: CGFloat
        let topBarCustomOrder: [String]
        let topBarMoreOrder: [String]
        let uiSizeLevel: String
        let appearanceMode: Int
    }

    // MARK: 左导航簇

    let sidebarButton = FFCircleIconButton()
    let backButton = FFCircleIconButton()
    let forwardButton = FFCircleIconButton()
    /// Plan 09.3（2026-12-07）· 「上一级」圆钮。只作**布局度量**（真正上屏的是 SwiftUI
    /// 玻璃簇里的 `arrow.up` 圆钮），并承载 `isEnabled` 这个可用态真源。
    let goUpButton = FFCircleIconButton()
    /// 撤销钮：Plan 09.3 起**不再上屏**（撤销仍有 ⌘Z 与「编辑」菜单）。
    /// 属性与回调保留 —— 菜单项、快捷键与既有单测仍引用它，删掉会断链。
    let undoButton = FFCircleIconButton()

    // MARK: 右工具簇

    let overviewButton = FFCircleIconButton()
    /// R1/T6：目录同步 / BLAKE3 查重 / 插件中心收进这一枚「工具菜单」圆钮的下拉菜单。
    /// 下面三个旧按钮属性保留（回调仍被菜单项与快捷键复用），但不再进视图树。
    let toolsMenuButton = FFCircleIconButton()
    let syncButton = FFCircleIconButton()
    let dedupButton = FFCircleIconButton()
    let pluginsButton = FFCircleIconButton()
    let settingsButton = FFCircleIconButton()
    /// 既有产品控制：主题切换与单/双栏切换（保留，排在工具簇最左）
    let themeButton = FFCircleIconButton()
    let paneModeButton = FFCircleIconButton()
    /// 既有搜索入口（点击展开工具栏搜索框）
    let searchButton = FFCircleIconButton()

    /// R1/T6：测试要断言「实际挂在视图树里的右侧常驻圆钮」只有 4 枚。
    private(set) var mountedRightCluster: [FFCircleIconButton] = []

    /// T06（2026-11-26）：左右按钮簇的 SwiftUI 液态玻璃宿主。
    ///
    /// AppKit 那几枚 `FFCircleIconButton` 仍留在视图树里承担布局度量、菜单锚点与
    /// 既有测试钩子，但**不再上屏**（isHidden = true）——真正画出来的是这两个
    /// `NSHostingView`，它们用 macOS 26 原生 `GlassEffectContainer` 得到
    /// Finder 顶栏那种连体胶囊 + 独立圆钮的玻璃质感（手搓 NSBezierPath 追不上）。
    /// 独立固定的 `◧` 侧边栏开关宿主：与左导航簇完全解耦，切卡时永不改 frame、永不重绘，杜绝抖动位移。
    private(set) var sidebarToggleHost: FFTopBarClustersHostingView<FFTopBarSidebarToggleHostView>?
    private(set) var leftClusterHost: FFTopBarClustersHostingView<FFTopBarLeftClusterView>?
    private(set) var rightClusterHost: FFTopBarClustersHostingView<FFTopBarRightClusterView>?
    /// 02-A：单调五阶自适应结果（先纳入 `•••` 的右侧入口、左簇回退态与最小窗宽）。
    private(set) var autoFoldedRightIDs: [String] = []
    private(set) var backOnlyCompact: Bool = false
    private(set) var minimumTopBarWindowWidth: CGFloat = 440
    /// 主窗在顶栏变化时同步车锁最小窗宽的唯一出口。
    var onMinimumWindowWidthChanged: ((CGFloat) -> Void)?

    /// 中部药丸轨道
    let pillRail = FFPillRailView(frame: .zero)

    /// 标签组（Task 1.1 起默认隐藏，Task 1.2 卡片栈接管后移除）
    let leftTabStrip: PaneTabStripView
    let rightTabStrip: PaneTabStripView

    // MARK: 回调

    var onSidebarToggle: (() -> Void)?
    /// 现代访达顶栏联动：查询当前可见侧边栏宽度（折叠态为 0）。
    var onSidebarWidth: (() -> CGFloat)?
    /// 顶栏完成布局后通知窗口重新对齐红绿灯中线（防止独立窗/侧栏折叠后系统复位红绿灯位置）。
    var onNeedsTrafficLightAlignment: (() -> Void)?

    private var lastLayoutSidebarWidth: CGFloat = -1
    private var lastLayoutContentStartX: CGFloat = -1
    var onThemeToggle: (() -> Void)?
    var onPaneModeToggle: (() -> Void)?
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onUndo: (() -> Void)?
    /// Plan 09.3：「上一级」出口（焦点目录卡 → 父目录，与 ⌘↑ 同源）。
    var onGoUp: (() -> Void)?
    /// Plan 09.3：卡片场景扩展动作出口，按 `id` 分发。
    var onContextAction: ((String) -> Void)?
    var onSearchToggle: (() -> Bool)?
    var onOverview: (() -> Void)?
    var onSync: (() -> Void)?
    var onDedup: (() -> Void)?
    var onPlugins: (() -> Void)?
    /// N06：齿轮「打开完整设置…」出口（⌘, 与快捷面板末行共用）。
    var onSettings: (() -> Void)?
    /// P3：轨道末尾 ⊕（新建目录卡片）。
    var onAddCard: (() -> Void)?
    /// 02-A：药丸右键菜单的 ⌘⇧T 恢复最近关闭卡片；由主窗接入真实关闭栈。
    var onReopenClosedCard: (() -> Void)?
    var canReopenClosedCard: (() -> Bool)?
    var onHoverPillChanged: ((String?) -> Void)?

    /// 主窗收到的来自卡片一侧的悬停 id，转发给药丸轨形成双向柔光呼应。
    func setExternalHoveredPill(_ id: String?) {
        pillRail.setExternalHoveredPill(id)
    }

    /// 单测用：不改变窗口状态，只驱动全屏边距几何。
    var fullScreenOverride: Bool? {
        didSet { needsLayout = true }
    }

    private var leftPaneFrame: NSRect?
    private var rightPaneFrame: NSRect?
    private var isSinglePane = false
    private var activePane: PaneSide = .left
    private var pills: [FFPillSpec] = []
    private var lastSidebarToggleSignature: SidebarToggleRenderSignature?
    private var lastLeftClusterSignature: LeftClusterRenderSignature?
    private var lastRightClusterSignature: RightClusterRenderSignature?
    /// 测试钩子：左右簇宿主内容真正更新的次数。
    private(set) var leftClusterRefreshCountForTesting = 0
    private(set) var rightClusterRefreshCountForTesting = 0

    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        leftTabStrip = PaneTabStripView(frame: .zero)
        rightTabStrip = PaneTabStripView(frame: .zero)
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("FFGlobalTopBar 不支持 IB 初始化")
    }

    /// 左簇的**隐藏度量钮**（不上屏，只承担布局坐标与既有测试钩子）。
    ///
    /// Plan 09.3：`↩` 撤下顶栏、新增 `↑` 上一级，顺序变成 `◧ → ‹ → › → ↑`。
    /// `undoButton` 故意留在数组末尾：`FFShellLayoutTests` 与药丸轨避让都还按
    /// 「前进右侧还有一枚常驻钮」的算术在跑，把它抽掉会让那些断言失去参照。
    private var leftCluster: [FFCircleIconButton] {
        [sidebarButton, backButton, forwardButton, goUpButton, undoButton]
    }

    /// 1126 T06：顶栏右侧收敛为 **3 枚** —— 总览 / 工具菜单 / 设置。
    ///
    /// 日夜切换从顶栏撤下，统一收口到设置卡的外观分区（跟随系统 / 浅色 / 深色三档），
    /// 默认跟随系统。理由：macOS 26 Finder 顶栏没有「切换日间/夜间」这个动作，
    /// 它属于系统偏好；把它钉在每窗常驻位上，既占位置又与操作系统设定打架。
    /// `themeButton` 属性保留（菜单项与 ⌘⇧L 仍复用其回调），但不再进视图树。
    private var rightCluster: [FFCircleIconButton] {
        // N01：搜索钮回到常驻簇（T06 起它只有回调、不上屏，⌘⇧F 之外没有可见入口）。
        // 顺序即从左到右：🔍 搜索 → [总览 | 工具] → ⚙️ 设置。
        [searchButton, overviewButton, toolsMenuButton, settingsButton]
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        translatesAutoresizingMaskIntoConstraints = false

        for strip in [leftTabStrip, rightTabStrip] {
            strip.translatesAutoresizingMaskIntoConstraints = true
            strip.autoresizingMask = []
            strip.wantsLayer = true
            strip.layer?.masksToBounds = true
            strip.isHidden = true
            addSubview(strip)
        }

        configure(sidebarButton, icon: .panelLeftClose,
                  tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                  action: #selector(sidebarTapped))
        configure(backButton, icon: .chevronLeft,
                  tooltip: "全局后退 — 焦点卡片历史 (⌘[)",
                  action: #selector(backTapped))
        configure(forwardButton, icon: .chevronRight,
                  tooltip: "全局前进 — 焦点卡片历史 (⌘])",
                  action: #selector(forwardTapped))
        // Plan 09.3：`↑ 上一级`（只在焦点是目录卡时出场上屏）。
        configure(goUpButton, icon: .arrowUp,
                  tooltip: "上一级 (⌘↑)",
                  action: #selector(goUpTapped))
        // Plan 09.3：`↩` 撤下顶栏，但回调与图标保留（菜单项 / 快捷键复用）。
        configure(undoButton, icon: .undo2,
                  tooltip: "撤销上一步操作 (⌘Z)",
                  action: #selector(undoTapped))

        // N01：searchButton 重新上屏（走 configure 才能进视图树与右簇度量循环）。
        configure(searchButton, icon: .search,
                  tooltip: "全局搜索 (⌘⇧F)",
                  action: #selector(searchTapped))
        // 图 A（2026-12-18）：单双栏选择器已下线，paneModeButton 不再上屏也不再挂回调。
        paneModeButton.setIcon(.columns2)
        paneModeButton.tooltipText = "切换到单窗口"

        configure(toolsMenuButton, icon: .wrench,
                  tooltip: "工作区工具（目录同步 / 查重 / 插件中心）",
                  action: #selector(toolsMenuTapped))
        // T06：日夜切换钮不再上屏（不进视图树）。图标 / 文案 / 回调仍配好，
        // 供 ⌘⇧L 与菜单项复用；外观切换的唯一 UI 入口收敛到设置卡的外观分区。
        themeButton.setIcon(SidebarView.themeIcon(for: ThemeManager.shared.currentMode))
        themeButton.tooltipText = "切换主题"
        themeButton.target = self
        themeButton.action = #selector(themeTapped)
        configure(overviewButton, icon: .grid2x2,
                  tooltip: "全部卡片拉远总览 (⌘⇧E / ⌃↑)",
                  action: #selector(overviewTapped))
        // P5：普通鼠标划过只出 Tooltip，绝不自动弹总览。
        // 之前这里无条件接 350ms 悬停展开，用户从顶栏路过总览钮就被浮层糊一脸。
        // 现在只有「点击总览钮」与「真实拖文件悬停（draggingEntered）」两个入口，
        // spring-loaded 那段留给拖拽路径显式调用 scheduleSpringLoadedExpose(_:)。
        // 三项工具不再上屏，只保留图标/回调供「工具菜单」菜单项调用。
        for (button, icon, tip, sel) in [
            (syncButton, FFIconName.replace, "FolderSync 目录对比卡片", #selector(syncTapped)),
            (dedupButton, FFIconName.scanSearch, "重复文件查重卡片", #selector(dedupTapped)),
            (pluginsButton, FFIconName.puzzlepieceExtension, "插件中心卡片", #selector(pluginsTapped)),
        ] as [(FFCircleIconButton, FFIconName, String, Selector)] {
            button.setIcon(icon)
            button.tooltipText = tip
            button.target = self
            button.action = sel
        }
        // 先配好设置钮再快照右簇，否则 mountedRightCluster 里那枚还没设图标。
        configure(settingsButton, icon: .settings,
                  tooltip: "偏好设置卡片 (⌘,)",
                  action: #selector(settingsTapped))
        mountedRightCluster = rightCluster

        pillRail.translatesAutoresizingMaskIntoConstraints = true
        pillRail.autoresizingMask = []
        pillRail.onSelectPill = { [weak self] id in self?.onSelectPill?(id) }
        pillRail.onClosePill = { [weak self] id in self?.onClosePill?(id) }
        pillRail.onToggleLockPill = { [weak self] id in self?.onToggleLockPill?(id) }
        pillRail.onDetachPill = { [weak self] id in self?.onDetachPill?(id) }
        pillRail.onSlideToPill = { [weak self] id in self?.onSlideToPill?(id) }
        pillRail.onReopenClosedCard = { [weak self] in self?.onReopenClosedCard?() }
        pillRail.canReopenClosedCard = { [weak self] in self?.canReopenClosedCard?() ?? false }
        pillRail.onHoverPillChanged = { [weak self] id in self?.onHoverPillChanged?(id) }
        pillRail.onReplaceLockPill = { [weak self] id, slot in self?.onReplaceLockPill?(id, slot) }
        pillRail.onCopyPathPill = { [weak self] id in self?.onCopyPathPill?(id) }
        pillRail.onAddCard = { [weak self] in self?.onAddCard?() }
        pillRail.onReorderPill = { [weak self] id, target in self?.onReorderPill?(id, target) }
        pillRail.onHoverActivatePill = { [weak self] id in self?.onHoverActivatePill?(id) }
        pillRail.onDropHoverChanged = { [weak self] id, hovered in self?.onDropHoverChanged?(id, hovered) }
        pillRail.onDropFileURLs = { [weak self] id, urls, forceCopy in
            self?.onDropFileURLs?(id, urls, forceCopy) ?? false
        }
        addSubview(pillRail)

        installGlassClusters()
    }

    /// 当前可见侧边栏宽度（侧边栏折叠或无回调时为 0）。
    private var effectiveSidebarWidth: CGFloat {
        guard !sidebarButton.isActive else { return 0 }
        return max(0, onSidebarWidth?() ?? 0)
    }

    /// T06：把左右按钮簇交给 SwiftUI 玻璃宿主；AppKit 圆钮退居布局度量与菜单锚点。
    private func installGlassClusters() {
        for button in leftCluster + rightCluster + [themeButton] {
            button.isHidden = true
        }
        let toggleHost = FFTopBarClustersHostingView(rootView: makeSidebarToggleView())
        let left = FFTopBarClustersHostingView(rootView: makeLeftClusterView())
        left.shouldPassThroughHitTest = { [weak self] localPoint in
            guard let self else { return false }
            let activeWidth = self.expectedLeftNavWidth()
            return localPoint.x >= activeWidth
        }
        let right = FFTopBarClustersHostingView(rootView: makeRightClusterView())
        right.shouldPassThroughHitTest = { [weak self] localPoint in
            guard let self, let host = self.rightClusterHost else { return false }
            let activeWidth = self.expectedRightClusterWidth()
            let leadingEmpty = max(0, host.bounds.width - activeWidth)
            return leadingEmpty > 1 && localPoint.x < leadingEmpty
        }
        addSubview(toggleHost)
        addSubview(left)
        addSubview(right)
        sidebarToggleHost = toggleHost
        leftClusterHost = left
        rightClusterHost = right
        lastSidebarToggleSignature = makeSidebarToggleSignature()
        lastLeftClusterSignature = makeLeftClusterSignature()
        lastRightClusterSignature = makeRightClusterSignature()
    }

    private func makeSidebarToggleSignature() -> SidebarToggleRenderSignature {
        SidebarToggleRenderSignature(
            sidebarActive: sidebarButton.isActive,
            sidebarExpanded: effectiveSidebarWidth > 0
        )
    }

    private func makeSidebarToggleView() -> FFTopBarSidebarToggleHostView {
        FFTopBarSidebarToggleHostView(
            sidebarActive: sidebarButton.isActive,
            sidebarExpanded: effectiveSidebarWidth > 0,
            onSidebar: { [weak self] in self?.onSidebarToggle?() }
        )
    }

    private func makeLeftClusterSignature() -> LeftClusterRenderSignature {
        LeftClusterRenderSignature(
            backOnlyCompact: backOnlyCompact,
            showsNavigation: contextDescriptor.showsNavigation,
            canGoBack: contextDescriptor.canGoBack,
            canGoForward: contextDescriptor.canGoForward,
            showsGoUp: contextDescriptor.showsGoUp,
            canGoUp: contextDescriptor.canGoUp,
            extraActions: contextDescriptor.extraActions.map {
                LeftClusterActionSignature(id: $0.id,
                                           systemName: $0.systemName,
                                           tooltip: $0.tooltip,
                                           isEnabled: $0.isEnabled)
            })
    }

    private func makeRightClusterSignature() -> RightClusterRenderSignature {
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let effCols = min(maxCols, max(1, onEffectiveColumns?() ?? min(2, maxCols)))
        return RightClusterRenderSignature(
            isOverviewActive: overviewButton.isActive,
            autoFoldedRightIDs: autoFoldedRightIDs,
            maxAllowedColumns: maxCols,
            effectiveColumns: effCols,
            isSearchExpanded: isSearchExpanded,
            isAppearanceExpanded: isAppearanceExpanded,
            searchFieldWidth: searchFieldWidthForCurrentWidth(),
            topBarCustomOrder: Defaults[.topBarCustomOrder],
            topBarMoreOrder: Defaults[.topBarMoreOrder],
            uiSizeLevel: Defaults[.uiSizeLevel],
            appearanceMode: ThemeManager.shared.currentMode.rawValue)
    }

    private func makeLeftClusterView() -> FFTopBarLeftClusterView {
        FFTopBarLeftClusterView(
            sidebarActive: sidebarButton.isActive,
            showsSidebarToggle: false,
            backOnlyCompact: backOnlyCompact,
            sidebarWidth: effectiveSidebarWidth,
            contentStartX: contentStartX(),
            descriptor: contextDescriptor,
            onSidebar: { [weak self] in self?.onSidebarToggle?() },
            onBack: { [weak self] in self?.onBack?() },
            onForward: { [weak self] in self?.onForward?() },
            onGoUp: { [weak self] in self?.onGoUp?() },
            onContextAction: { [weak self] id in self?.invokeContextAction(id) }
        )
    }

    /// Plan 09.3：左簇当前渲染描述（控制器经 `setContextDescriptor(_:)` 下发）。
    ///
    /// 默认值 = 只有 `◧`：窗口刚建好、控制器还没算过描述符时，宁可只显示侧栏钮，
    /// 也不要先画一排随后又消失的按钮（真机观感是「顶栏闪一下」）。
    private(set) var contextDescriptor: FFTopBarContextDescriptor = .sidebarOnly

    /// 测试钩子：当前描述符（断言可见性规格）。
    var contextDescriptorForTesting: FFTopBarContextDescriptor { contextDescriptor }

    /// 下发新的左簇描述符。签名未变时不重建 SwiftUI 树。
    ///
    /// Plan 09.4 · P0-2（顶栏 `◧` 防右飘）：**控件数量变化时必须清掉量宽峰值**。
    ///
    /// 缺陷现场：`FFGlassHostingView.measuredMaxWidth` 只增不减。目录卡首帧把左簇
    /// 撑到约 134pt（◧ + ‹|› + ↑），切到设置卡 / 起始页时宿主宽度仍锁死 134pt，
    /// `NSHostingView` 把只有 30pt 的 `◧` 水平居中在 134pt 里 —— `◧` 于是右飘
    /// 20–110pt，红绿灯右侧出现大片空白。
    ///
    /// 修法：只要渲染计划里的条目数变了（= 宿主的固有宽度一定会变），先
    /// `resetMeasuredWidth()` 再重建内容，下一次 `fittingWidth` 按新内容真实量宽；
    /// 视觉对齐由 `FFTopBarLeftClusterView` 的 `.leading` 兜底（双保险）。
    private var contextTransitionUntil: CFTimeInterval = 0
    /// 导航按钮收起动画期间临时保宽，避免首帧立刻裁切淡出动画，同时药丸轨按确定性目标宽一次滑到位。
    private var retainedLeftClusterWidth: CGFloat?
    private var leftClusterCollapseGeneration: UInt64 = 0

    /// 仅计算左导航簇（不含已独立固定的 `◧` 开关）的目标宽度。
    private func expectedLeftNavWidth(for descriptor: FFTopBarContextDescriptor? = nil,
                                      backOnly: Bool? = nil) -> CGFloat {
        let desc = descriptor ?? contextDescriptor
        let compactBack = backOnly ?? backOnlyCompact
        let trailingWidths: [CGFloat]
        if compactBack && desc.showsNavigation {
            trailingWidths = [FFGlassMetrics.toolbarControlHeight]
        } else {
            trailingWidths = FFTopBarLeftClusterLayout.plannedItems(for: desc).dropFirst().map { item in
                switch item {
                case .navigation:
                    return 65
                case .goUp, .extra:
                    return FFGlassMetrics.toolbarControlHeight
                case .sidebar:
                    return 0
                }
            }.filter { $0 > 0 }
        }
        return trailingWidths.reduce(0, +) + CGFloat(max(0, trailingWidths.count - 1)) * 4
    }

    private func holdLeftClusterWidthDuringCollapse(previousNavWidth: CGFloat) {
        guard !MainWindowController.isRunningTests, !FFAccessibilityDisplay.reduceMotion else {
            retainedLeftClusterWidth = nil
            return
        }
        retainedLeftClusterWidth = max(previousNavWidth, leftClusterHost?.frame.width ?? 0)
        leftClusterCollapseGeneration &+= 1
        let gen = leftClusterCollapseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
            guard let self, self.leftClusterCollapseGeneration == gen else { return }
            self.retainedLeftClusterWidth = nil
            self.needsLayout = true
        }
    }

    func setContextDescriptor(_ descriptor: FFTopBarContextDescriptor) {
        guard contextDescriptor.signature != descriptor.signature else { return }
        let previousNavWidth = expectedLeftNavWidth()
        let nextNavWidth = expectedLeftNavWidth(for: descriptor)
        contextDescriptor = descriptor
        if abs(nextNavWidth - previousNavWidth) > 0.5 {
            contextTransitionUntil = CACurrentMediaTime() + 0.25
            if nextNavWidth < previousNavWidth {
                holdLeftClusterWidthDuringCollapse(previousNavWidth: previousNavWidth)
            } else {
                leftClusterCollapseGeneration &+= 1
                retainedLeftClusterWidth = nil
            }
        }
        refreshClusterContent()
        needsLayout = true
    }

    /// 分发一次卡片场景扩展动作。
    ///
    /// 先查描述符自带的 `perform`（**卡片自己声明、自己处理**，顶栏与宿主都不必
    /// 认识这个动作是什么），未命中才回落到 `onContextAction`（宿主统一兜底，
    /// 用于需要跨卡片协调的动作）。这样新增一种卡片只需在描述符里塞一条 action。
    func invokeContextAction(_ id: String) {
        if let action = contextDescriptor.extraActions.first(where: { $0.id == id }) {
            action.perform()
            return
        }
        onContextAction?(id)
    }

    /// 测试钩子：走真实分发路径触发一次扩展动作。
    func triggerContextActionForTesting(_ id: String) { invokeContextAction(id) }

    // MARK: - Q03 顶栏原地搜索

    /// 02 专项：主动刷新顶栏 1/2/3 栏分段胶囊选中态与可用态。
    func refreshColumnSwitcherState() {
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let effCols = min(maxCols, max(1, onEffectiveColumns?() ?? min(2, maxCols)))
        if lastMaxAllowedColumns != maxCols {
            rightClusterHost?.resetMeasuredWidth()
            needsLayout = true
        }
        lastMaxAllowedColumns = maxCols
        lastEffectiveColumns = effCols
        refreshClusterContent()
    }

    /// 顶栏搜索是否已从圆钮展开成输入胶囊（控制器唯一写入方）。
    private(set) var isSearchExpanded = false
    /// 顶栏外观圆钮是否已展开为三态胶囊。
    private(set) var isAppearanceExpanded = false
    /// 「更多」浮层是否打开（当顶栏自定义项全空时，据此为 ⋯ 左侧预留「拖到此处」落点宽）。
    private var isMorePopoverOpen = false
    /// 收起动画期间临时保留的右侧簇宿主宽度：防止收起首帧立刻裁掉 SwiftUI 0.26s 收缩动画。
    private var retainedRightClusterWidth: CGFloat?
    private var rightClusterCollapseGeneration: UInt64 = 0
    /// 两阶段展开期间预留的右侧簇宿主宽度：先扩宿主 frame 并落定布局，下一帧再触发 SwiftUI 胶囊展开，避免右缘和后续按钮跳动。
    private var reservedRightClusterWidth: CGFloat?
    private var rightClusterExpandGeneration: UInt64 = 0
    var usesTwoPhaseRightClusterExpandForTesting: Bool { true }
    var onAppearanceToggle: (() -> Void)?
    var onAppearanceSelect: ((AppearanceMode) -> Void)?

    private func holdRightClusterWidthDuringCollapse() {
        guard !MainWindowController.isRunningTests, !FFAccessibilityDisplay.reduceMotion else {
            retainedRightClusterWidth = nil
            return
        }
        let currentW = max(rightClusterHost?.frame.width ?? 0, expectedRightClusterWidth())
        retainedRightClusterWidth = currentW
        rightClusterCollapseGeneration &+= 1
        let gen = rightClusterCollapseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            guard let self, self.rightClusterCollapseGeneration == gen else { return }
            self.retainedRightClusterWidth = nil
            self.needsLayout = true
        }
    }

    /// 展开 / 收起搜索胶囊（两阶段预扩宽 + 收起保宽 0.32s，右缘与后续按钮零跳动）。
    func setSearchExpanded(_ expanded: Bool) {
        if isSearchExpanded == expanded {
            if !expanded, reservedRightClusterWidth != nil {
                rightClusterExpandGeneration &+= 1
                reservedRightClusterWidth = nil
                needsLayout = true
            }
            return
        }
        rightClusterExpandGeneration &+= 1
        if !expanded {
            reservedRightClusterWidth = nil
            holdRightClusterWidthDuringCollapse()
            isSearchExpanded = false
            refreshClusterContent()
            needsLayout = true
            return
        }
        rightClusterCollapseGeneration &+= 1
        retainedRightClusterWidth = nil
        if MainWindowController.isRunningTests || FFAccessibilityDisplay.reduceMotion {
            reservedRightClusterWidth = nil
            isSearchExpanded = true
            refreshClusterContent()
            needsLayout = true
            return
        }
        let gen = rightClusterExpandGeneration
        reservedRightClusterWidth = expectedRightClusterWidth(searchExpanded: true)
        needsLayout = true
        layoutSubtreeIfNeeded()
        rightClusterHost?.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.rightClusterExpandGeneration == gen else { return }
            self.isSearchExpanded = true
            self.reservedRightClusterWidth = nil
            self.refreshClusterContent()
            self.needsLayout = true
        }
    }

    /// 展开 / 收起外观三态胶囊（两阶段预扩宽 + 收起保宽 0.32s，右缘与后续按钮零跳动）。
    func setAppearanceExpanded(_ expanded: Bool) {
        if isAppearanceExpanded == expanded {
            if !expanded, reservedRightClusterWidth != nil {
                rightClusterExpandGeneration &+= 1
                reservedRightClusterWidth = nil
                needsLayout = true
            }
            return
        }
        rightClusterExpandGeneration &+= 1
        if !expanded {
            reservedRightClusterWidth = nil
            holdRightClusterWidthDuringCollapse()
            isAppearanceExpanded = false
            refreshClusterContent()
            needsLayout = true
            return
        }
        rightClusterCollapseGeneration &+= 1
        retainedRightClusterWidth = nil
        if MainWindowController.isRunningTests || FFAccessibilityDisplay.reduceMotion {
            reservedRightClusterWidth = nil
            isAppearanceExpanded = true
            refreshClusterContent()
            needsLayout = true
            return
        }
        let gen = rightClusterExpandGeneration
        reservedRightClusterWidth = expectedRightClusterWidth(appearanceExpanded: true)
        needsLayout = true
        layoutSubtreeIfNeeded()
        rightClusterHost?.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.rightClusterExpandGeneration == gen else { return }
            self.isAppearanceExpanded = true
            self.reservedRightClusterWidth = nil
            self.refreshClusterContent()
            self.needsLayout = true
        }
    }

    /// 顶栏搜索胶囊的屏幕锚点（下拉挂在它正下方；从 hostRect.maxX 逆推以兼容收起保宽态）。
    var topBarSearchAnchorRect: NSRect? {
        guard let host = rightClusterHost else { return nil }
        let hostRect = host.menuAnchorRect()
        guard isSearchExpanded else { return hostRect }
        let width = min(searchFieldWidthForCurrentWidth(), hostRect.width)
        let itemsOriginX = hostRect.maxX - expectedRightClusterWidth()
        let pair = FFTopBarCustomItem.normalized(topBar: Defaults[.topBarCustomOrder],
                                                  more: Defaults[.topBarMoreOrder])
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let visibleItems = pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { item in
                if item == .columns && maxCols < 2 { return false }
                return !autoFoldedRightIDs.contains(item.rawValue)
            }
        var leadingOffset: CGFloat = 0
        if let searchIdx = visibleItems.firstIndex(of: .search) {
            for item in visibleItems.prefix(searchIdx) {
                switch item {
                case .columns:
                    leadingOffset += (maxCols == 4 ? 116 : (maxCols == 3 ? 90 : 64))
                case .appearance:
                    leadingOffset += isAppearanceExpanded ? (FFTopBarAppearanceSwitcherCapsule.expandedWidth + 8) : 38
                default:
                    leadingOffset += 38
                }
            }
        }
        let clampedX = min(itemsOriginX + leadingOffset, max(hostRect.minX, hostRect.maxX - width))
        return NSRect(x: clampedX, y: hostRect.minY, width: width, height: hostRect.height)
    }

    /// 顶栏外观胶囊的屏幕锚点（点击外部收起用）。
    var topBarAppearanceAnchorRect: NSRect? {
        guard let host = rightClusterHost else { return nil }
        let hostRect = host.menuAnchorRect()
        let width = isAppearanceExpanded ? FFTopBarAppearanceSwitcherCapsule.expandedWidth : FFGlassMetrics.toolbarControlHeight
        let itemsOriginX = hostRect.maxX - expectedRightClusterWidth()
        let pair = FFTopBarCustomItem.normalized(topBar: Defaults[.topBarCustomOrder],
                                                  more: Defaults[.topBarMoreOrder])
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let visibleItems = pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { item in
                if item == .columns && maxCols < 2 { return false }
                return !autoFoldedRightIDs.contains(item.rawValue)
            }
        guard let idx = visibleItems.firstIndex(of: .appearance) else { return nil }
        var leadingOffset: CGFloat = (isSearchExpanded && !visibleItems.contains(.search)) ? (searchFieldWidthForCurrentWidth() + 8) : 0
        for item in visibleItems.prefix(idx) {
            switch item {
            case .columns:
                leadingOffset += (maxCols == 4 ? 116 : (maxCols == 3 ? 90 : 64))
            case .search:
                leadingOffset += isSearchExpanded ? (searchFieldWidthForCurrentWidth() + 8) : 38
            default:
                leadingOffset += 38
            }
        }
        let clampedX = min(itemsOriginX + leadingOffset, max(hostRect.minX, hostRect.maxX - width))
        return NSRect(x: clampedX, y: hostRect.minY, width: width, height: hostRect.height)
    }

    private var hasActiveTasks: Bool {
        FFTaskPresence.summary(appTasks: FFTaskService.shared.tasks,
                               systemTasks: TaskSchedulerManager.shared.allTasks).activeCount > 0
    }

    private func expectedRightClusterWidth(searchExpanded: Bool? = nil, appearanceExpanded: Bool? = nil) -> CGFloat {
        let searchExp = searchExpanded ?? isSearchExpanded
        let appearanceExp = appearanceExpanded ?? isAppearanceExpanded
        let pair = FFTopBarCustomItem.normalized(topBar: Defaults[.topBarCustomOrder],
                                                  more: Defaults[.topBarMoreOrder])
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let visibleItems = pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { item in
                if item == .columns && maxCols < 2 { return false }
                return !autoFoldedRightIDs.contains(item.rawValue)
            }
        var widths: [CGFloat] = []
        if searchExp && !visibleItems.contains(.search) {
            widths.append(searchFieldWidthForCurrentWidth())
        }
        for item in visibleItems {
            switch item {
            case .columns:
                widths.append(maxCols == 4 ? 108 : (maxCols == 3 ? 82 : 56))
            case .appearance:
                widths.append(appearanceExp
                              ? FFTopBarAppearanceSwitcherCapsule.expandedWidth
                              : FFGlassMetrics.toolbarControlHeight)
            case .search:
                widths.append(searchExp
                              ? searchFieldWidthForCurrentWidth()
                              : FFGlassMetrics.toolbarControlHeight)
            default:
                widths.append(FFGlassMetrics.toolbarControlHeight)
            }
        }
        if visibleItems.isEmpty && isMorePopoverOpen {
            widths.append(68)
        }
        if !visibleItems.contains(.tasks) && hasActiveTasks {
            widths.append(FFGlassMetrics.toolbarControlHeight)
        }
        widths.append(FFGlassMetrics.toolbarControlHeight)
        let itemsSum = widths.reduce(0, +)
        let spacing = CGFloat(max(0, widths.count - 1)) * 8
        return itemsSum + spacing
    }

    private func makeRightClusterView() -> FFTopBarRightClusterView {
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let effCols = min(maxCols, max(1, onEffectiveColumns?() ?? min(2, maxCols)))
        return FFTopBarRightClusterView(
            isOverviewActive: overviewButton.isActive,
            // N01：搜索圆钮回到顶栏常驻簇，走与 ⌘⇧F 完全同一条回调。
            onSearch: { [weak self] in _ = self?.onSearchToggle?() },
            onOverview: { [weak self] in self?.onOverview?() },
            onToolsMenu: { [weak self] in self?.presentToolsMenu() },
            // R00d：拼图按钮直连插件中心卡片（`topBar.onPlugins` 已有现成出口）。
            onPlugins: { [weak self] in self?.onPlugins?() },
            // N06：齿轮左键在 SwiftUI 内部弹快捷面板，这里只保留「打开完整设置…」的出口。
            onOpenFullSettings: { [weak self] in self?.onSettings?() },
            // P02-4（2026-12-03）：快捷面板里的单栏开关回到真实 `togglePaneMode()`。
            autoFoldedRightIDs: autoFoldedRightIDs,
            effectiveColumns: effCols,
            maxAllowedColumns: maxCols,
            onSelectColumns: { [weak self] count in self?.onSelectColumnCount?(count) },
            onIntrinsicWidthChanged: { [weak self] in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.rightClusterHost?.resetMeasuredWidth()
                    self.refreshClusterContent()
                    self.needsLayout = true
                }
            },
            onMorePopoverOpenChanged: { [weak self] isOpen in
                DispatchQueue.main.async {
                    guard let self, self.isMorePopoverOpen != isOpen else { return }
                    self.isMorePopoverOpen = isOpen
                    self.rightClusterHost?.resetMeasuredWidth()
                    self.needsLayout = true
                }
            },
            // Q03：圆钮 → 输入胶囊的原地展开（264pt / 窄窗 196pt）。
            isSearchExpanded: isSearchExpanded,
            searchFieldWidth: searchFieldWidthForCurrentWidth(),
            onSearchQueryChange: { [weak self] text in self?.onTopBarSearchQueryChange?(text) },
            onSearchSubmit: { [weak self] in self?.onTopBarSearchSubmit?() },
            onSearchCancel: { [weak self] in self?.onTopBarSearchCancel?() },
            isAppearanceExpanded: isAppearanceExpanded,
            onAppearanceToggle: { [weak self] in self?.onAppearanceToggle?() },
            onAppearanceSelect: { [weak self] mode in self?.onAppearanceSelect?(mode) }
        )
    }

    /// 右簇玻璃宿主的屏幕锚点（工具菜单从这里弹出）。
    var rightClusterAnchorRect: NSRect? { rightClusterHost?.menuAnchorRect() }
    var railCapsuleStyleForTesting: FFPillCapsuleStyle { currentRailPlan.capsuleStyle }

    /// T06 测试钩子：左右玻璃宿主（AppKit 圆钮已退居度量，几何要断言宿主）。
    var leftClusterHostForTesting: FFTopBarClustersHostingView<FFTopBarLeftClusterView>? { leftClusterHost }
    var rightClusterHostForTesting: FFTopBarClustersHostingView<FFTopBarRightClusterView>? { rightClusterHost }

    // MARK: Q03 顶栏原地搜索出口

    /// **W9-2.2**：当前窗宽允许的最大栏数（供顶栏分段胶囊禁用超限档位）。
    var onMaxAllowedColumns: (() -> Int)?
    /// 02 专项：当前实际生效栏数（供顶栏分段胶囊高亮选中态）。
    var onEffectiveColumns: (() -> Int)?
    /// **W9-2.2**：用户点 `N 栏` 的出口。
    var onSelectColumnCount: ((Int) -> Void)?

    /// 输入词变化（每次键入）。控制器据此刷新下拉的两组结果。
    var onTopBarSearchQueryChange: ((String) -> Void)?
    /// 回车 = 升格为独立搜索卡片。
    var onTopBarSearchSubmit: (() -> Void)?
    /// Esc / ✕ = 收起胶囊并清词。
    var onTopBarSearchCancel: (() -> Void)?

    /// 窄窗（< 980pt）时胶囊上限降到 196pt，避免把药丸轨压没。
    func searchFieldWidthForCurrentWidth() -> CGFloat {
        bounds.width < 980 ? 196 : 264
    }

    /// 上次灌进右簇的「窄窗」档位：跨过 980pt 阈值时重灌一次，否则胶囊宽度停在旧档。
    private var lastSearchNarrowBucket: Bool?
    /// 上次灌进右簇的最大允许栏数：窗口缩放跨过栏数阈值时重灌右簇，刷新 1/2/3/4 栏按钮可用态。
    private var lastMaxAllowedColumns: Int?
    private var lastEffectiveColumns: Int = -1
    /// 上次已提交给 `pillRail` 的自适应计划：只在结果真的变化时同步，避免每帧重灌。
    private var lastResponsivePlan: FFPillRailResponsivePlan?
    /// 02-A-R2 P3：最小窗宽去重与异步出栈，绝不在 layout 同步栈改 NSWindow。
    private var lastReportedMinWindowWidth: CGFloat = -1
    /// 本次窗口尺寸下需要保留的概览/插件/栏数/外观/搜索入口宽度（来自顶栏自定义真源）。
    private var rightFoldableItems: [(id: String, width: CGFloat)] {
        let pair = FFTopBarCustomItem.normalized(topBar: Defaults[.topBarCustomOrder],
                                                  more: Defaults[.topBarMoreOrder])
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        var items: [(id: String, width: CGFloat)] = []
        for raw in pair.topBar {
            guard let item = FFTopBarCustomItem(rawValue: raw) else { continue }
            switch item {
            case .columns:
                guard maxCols >= 2 else { continue }
                let w: CGFloat = maxCols == 4 ? 116 : (maxCols == 3 ? 90 : 64)
                items.append((id: raw, width: w))
            case .tasks:
                items.append((id: raw, width: 38))
            case .appearance:
                let w: CGFloat = isAppearanceExpanded ? (FFTopBarAppearanceSwitcherCapsule.expandedWidth + 8) : 38
                items.append((id: raw, width: w))
            case .search:
                let w: CGFloat = isSearchExpanded ? (searchFieldWidthForCurrentWidth() + 8) : 38
                items.append((id: raw, width: w))
            default:
                items.append((id: raw, width: 38))
            }
        }
        return items
    }

    /// 药丸选中 / 关闭回调（由控制器接到 PaneTabsStore）
    var onSelectPill: ((String) -> Void)?
    var onClosePill: ((String) -> Void)?
    /// 药丸右键「拆分为独立单栏窗口」
    var onDetachPill: ((String) -> Void)?
    /// 药丸右键「滑至此卡片 / 锁定 / 拷贝路径」（v0.8.1 Task 3.2 C-04）
    var onSlideToPill: ((String) -> Void)?
    var onToggleLockPill: ((String) -> Void)?
    /// N03：三栏双锁时的「替换 N 号锁位」二级菜单出口（槽位 1 起）。
    var onReplaceLockPill: ((String, Int) -> Void)?
    var onCopyPathPill: ((String) -> Void)?
    /// T10-A：药丸轨内拖排（参数：被拖药丸 id、目标插入位）。
    var onReorderPill: ((String, Int) -> Void)?
    /// T10-C：拖文件悬停 350ms 后切到该卡。
    var onHoverActivatePill: ((String) -> Void)?
    /// N04：拖文件悬停到药丸（id, 是否悬停）—— 主窗据此更新落点提示与光标。
    var onDropHoverChanged: ((String, Bool) -> Void)?
    /// N04：文件落到药丸上（id, URL 列表, 是否强制复制）→ 主窗文件搬运管线。
    var onDropFileURLs: ((String, [URL], Bool) -> Bool)?

    private func configure(_ button: FFCircleIconButton,
                           icon: FFIconName,
                           tooltip: String,
                           action: Selector) {
        button.setIcon(icon)
        button.tooltipText = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = true
        addSubview(button)
    }

    /// 由控制器在每次布局/切换后写入面板矩形（已换算到顶栏坐标系）。
    func update(paneFrames: (left: NSRect?, right: NSRect?),
                isSinglePane: Bool,
                activePane: PaneSide,
                sidebarVisible: Bool) {
        leftPaneFrame = paneFrames.left
        rightPaneFrame = paneFrames.right
        let paneModeChanged = self.isSinglePane != isSinglePane
        self.isSinglePane = isSinglePane
        self.activePane = activePane
        setSidebarVisible(sidebarVisible)
        // 栏位模式一变，可见段必须按新规则重算（否则单栏仍按双栏框两段）。
        if paneModeChanged, !sourcePills.isEmpty {
            pills = FFPillRailVisibility.normalize(sourcePills, singlePane: isSinglePane)
            applyResponsivePlanForCurrentWidth()
            pillRail.update(pills: pills,
                            compact: currentRailPlan.isCompact,
                            dotDiameter: currentRailPlan.dotDiameter,
                            dotGap: currentRailPlan.dotGap,
                            showsAddButton: currentRailPlan.showsAddButton,
                            tightCapsule: currentRailPlan.capsuleStyle == .tightCapsule)
        }
        needsLayout = true
    }

    /// 总览钮悬停的延迟任务（350ms 后自动展开）。
    private var exposeHoverWork: DispatchWorkItem?

    /// 灌入药丸数据（来自当前标签/卡片集合）。
    ///
    /// 10C-R2 · 1.4/1.6：归一化在**灌入这一层**做，不在几何层做。
    ///
    /// 理由：命中层（`FFPillRailView.layout`）按 `pills` 的**下标**给每个
    /// `FFPillHitView` 摆框，几何层若重排顺序，第 i 个命中视图就会拿到另一枚药丸的
    /// 矩形（点 A 关掉 B）。所以在数据进轨道之前就把顺序与可见性定好：
    /// ① 锁卡连续左置（`FFPillRailVisibility.lockedFirst`）；
    /// ② 单栏时可见段只留焦点那一张（`FFPillRailVisibility.singlePane`）。
    func updatePills(_ newPills: [FFPillSpec]) {
        // 必须记住**归一化之前**的数据源：`singlePane` 会把非焦点卡的 `isVisibleCard`
        // 清掉，如果拿归一化后的结果当输入，切回双栏时那些标记永远回不来
        // （单栏 → 双栏后外框只剩一段，用户看到「另一张卡的框没了」）。
        sourcePills = newPills
        pills = FFPillRailVisibility.normalize(newPills, singlePane: isSinglePane)
        // A4：先按最新药丸列表求解同一份计划，再一次性灌轨道；旧 shouldCompact 不再参与。
        applyResponsivePlanForCurrentWidth()
        pillRail.update(pills: pills,
                        compact: currentRailPlan.isCompact,
                        dotDiameter: currentRailPlan.dotDiameter,
                        dotGap: currentRailPlan.dotGap,
                        showsAddButton: currentRailPlan.showsAddButton,
                        tightCapsule: currentRailPlan.capsuleStyle == .tightCapsule)
        needsLayout = true
    }

    /// 归一化之前的原始药丸数据（`updatePills` 的唯一输入副本）。
    private var sourcePills: [FFPillSpec] = []

    /// 当前药丸（诊断 / 单测）
    var currentPills: [FFPillSpec] { pills }

    func setSidebarVisible(_ visible: Bool) {
        guard sidebarButton.isActive != !visible else { return }
        sidebarButton.setIcon(visible ? .panelLeftClose : .panelLeftOpen)
        sidebarButton.tooltipText = visible
            ? "折叠 / 展开空间侧边栏 (⌘⌥S)"
            : "显示空间侧边栏 (⌘⌥S)"
        sidebarButton.isActive = !visible
        // 侧栏显隐会改变左簇总宽（从右侧贴齐侧栏分界线切换回紧邻红绿灯），须先清旧量宽。
        leftClusterHost?.resetMeasuredWidth()
        // 2026-11-26 返工：SwiftUI 玻璃簇必须跟着刷新，否则侧栏收起/展开后
        // 图标与高亮仍停在旧状态（宿主自己不会感知 AppKit 侧的 isActive 变化）。
        refreshClusterContent()
        needsLayout = true
    }

    /// 2026-11-26 返工：把 AppKit 侧的激活态同步给 SwiftUI 玻璃簇。
    ///
    /// 触发点：侧栏展开态、总览浮层开合、左右簇可用性（后退/前进/撤销）变化。
    /// 宿主内容一换就要按新的真实固有宽度重新排版，所以末尾一并 needsLayout。
    private func refreshClusterContent() {
        var changed = false
        let toggleSignature = makeSidebarToggleSignature()
        if lastSidebarToggleSignature != toggleSignature, let host = sidebarToggleHost {
            lastSidebarToggleSignature = toggleSignature
            host.update(rootView: makeSidebarToggleView())
            changed = true
        }
        let leftSignature = makeLeftClusterSignature()
        if lastLeftClusterSignature != leftSignature, let host = leftClusterHost {
            lastLeftClusterSignature = leftSignature
            host.update(rootView: makeLeftClusterView())
            leftClusterRefreshCountForTesting += 1
            changed = true
        }
        let rightSignature = makeRightClusterSignature()
        if lastRightClusterSignature != rightSignature, let host = rightClusterHost {
            lastRightClusterSignature = rightSignature
            host.update(rootView: makeRightClusterView())
            rightClusterRefreshCountForTesting += 1
            changed = true
        }
        if changed { needsLayout = true }
    }

    /// N06：玻璃档位变更后重建两个簇的 rootView。
    ///
    /// 玻璃宿主是 `NSHostingView`，rootView 是每次重建的值；档位存在 UserDefaults 里，
    /// SwiftUI 不会自己重算，只能由外面把 rootView 换一份。
    func refreshGlassTone() {
        refreshClusterContent()
    }

    /// 总览浮层开合时同步右上「总览」按钮的高亮。
    func setOverviewActive(_ active: Bool) {
        guard overviewButton.isActive != active else { return }
        overviewButton.isActive = active
        refreshClusterContent()
    }

    /// 后退 / 前进 / 上一级的可用性同步（AppKit 度量钮是真源，SwiftUI 簇读描述符）。
    ///
    /// Plan 09.3：撤销钮已从顶栏撤下，但仍保留 `canUndo` 入参 —— 它的可用态还被
    /// 「编辑」菜单与 `⌘Z` 的菜单项校验读着，删掉参数会让那条链断掉。
    func setNavigationAvailability(canGoBack: Bool,
                                   canGoForward: Bool,
                                   canGoUp: Bool = false,
                                   canUndo: Bool = false) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        goUpButton.isEnabled = canGoUp
        undoButton.isEnabled = canUndo
    }

    /// 单 / 双栏切换：既同步切换钮，也**传导到药丸轨道**。
    ///
    /// 10C-R2 · 1.6 真缺陷：此前这里只改那枚（不上屏的）切换钮，药丸轨道完全不知道
    /// 栏位模式变了，于是单栏时外框仍按双栏的两段可见卡去框 —— 用户看到
    /// 「我只剩一张卡，外框却框着两块」。
    /// 现在可见段的唯一判定收口在 `FFPillRailVisibility`，这里只负责把新状态
    /// 写进 `isSinglePane` 并按同一份归一化规则重灌一次药丸。
    func setSinglePaneMode(_ single: Bool) {
        paneModeButton.setIcon(single ? .square : .columns2)
        paneModeButton.tooltipText = single ? "切换到双窗口" : "切换到单窗口"
        paneModeButton.isActive = single
        guard isSinglePane != single else { return }
        isSinglePane = single
        if !sourcePills.isEmpty {
            updatePills(sourcePills)
        }
    }

    func setThemeIcon(for mode: AppearanceMode) {
        themeButton.setIcon(SidebarView.themeIcon(for: mode))
    }

    func refreshAppearance() {
        for button in leftCluster + rightCluster {
            button.needsDisplay = true
        }
        leftTabStrip.refreshAppearance()
        rightTabStrip.refreshAppearance()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }

        // Q03：窗口跨过 980pt 阈值时，展开中的搜索胶囊要换档（264 ↔ 196）。
        // 只在档位真的变化时重灌一次，避免每帧都重建 SwiftUI 树。
        if isSearchExpanded {
            let narrow = bounds.width < 980
            if lastSearchNarrowBucket != narrow {
                lastSearchNarrowBucket = narrow
                refreshClusterContent()
            }
        }
        let roundedSidebarW = (effectiveSidebarWidth * 2).rounded() / 2
        let roundedStartX = (contentStartX() * 2).rounded() / 2
        if lastLayoutSidebarWidth != roundedSidebarW || lastLayoutContentStartX != roundedStartX {
            lastLayoutSidebarWidth = roundedSidebarW
            lastLayoutContentStartX = roundedStartX
            leftClusterHost?.resetMeasuredWidth()
            refreshClusterContent()
        }
        // 先以最新内容量宽求解五阶退化，再仅按输入变化刷新左右簇。
        applyResponsivePlanForCurrentWidth()
        let maxCols = min(4, max(1, onMaxAllowedColumns?() ?? 3))
        let effCols = min(maxCols, max(1, onEffectiveColumns?() ?? min(2, maxCols)))
        if lastMaxAllowedColumns != maxCols || lastEffectiveColumns != effCols {
            if lastMaxAllowedColumns != maxCols {
                rightClusterHost?.resetMeasuredWidth()
            }
            lastMaxAllowedColumns = maxCols
            lastEffectiveColumns = effCols
            refreshClusterContent()
        }
        let diameter = FFCircleIconButton.regularDiameter
        let gap: CGFloat = 4
        // 全顶栏唯一垂直基准：红绿灯 / 左宿主 / 药丸轨 / 右宿主 四者同心。
        let centerY = bounds.height / 2
        let controlHeight = FFGlassMetrics.toolbarControlHeight
        let controlY = centerY - controlHeight / 2
        let leftInset = contentStartX()


        // 左导航簇：◧ → ‹ → › → ↩
        // 2026-11-26 返工：AppKit 圆钮只作「菜单锚点 / 隐藏度量」，不再参与定宽——
        // 它们的 26pt 算术宽度（4 枚 + 缝隙 = 116pt）远小于 SwiftUI 玻璃簇的真实固有宽度
        // （单圆钮 30 + 8 间距 + 胶囊 76 + 8 + 圆钮 30 ≈ 152pt），据此框死宿主会把
        // SwiftUI 内容压扁并让左右簇与药丸轨全部错位。
        // AppKit 圆钮按自身直径居中（controlY 是 30pt 控制带的顶沿，圆钮只有 26pt，
        // 直接用 controlY 会让圆心下偏 2pt，与玻璃簇的中线错开）。
        let buttonY = centerY - diameter / 2
        var x = leftInset
        for button in leftCluster {
            button.frame = NSRect(x: x,
                                  y: buttonY,
                                  width: diameter,
                                  height: diameter)
            x += diameter + gap
        }

        // 右工具簇：settings 钉在右内边距，其余依次向左排（同样只作度量）。
        var rightX = bounds.width - FFTopBarMetrics.horizontalMargin - diameter
        let ordered = rightCluster
        for button in ordered.reversed() {
            button.frame = NSRect(x: rightX,
                                  y: buttonY,
                                  width: diameter,
                                  height: diameter)
            rightX -= diameter + gap
        }

        // 独立固定 `◧` 侧边栏开关宿主：切卡时 frame 纹丝不动，零抖动位移。
        let sidebarW = effectiveSidebarWidth
        if let toggleHost = sidebarToggleHost {
            let toggleW: CGFloat = sidebarW > 0 ? 28 : FFGlassMetrics.toolbarControlHeight
            let toggleX: CGFloat = sidebarW > 0 ? max(leftInset, sidebarW - 10 - toggleW) : leftInset
            toggleHost.frame = NSRect(x: toggleX,
                                      y: controlY,
                                      width: toggleW,
                                      height: controlHeight)
        }

        // T06：左导航簇宿主仅承载 `‹ | ›` / `↑` / 扩展钮，紧跟侧边栏分界线或 `◧` 右侧。
        let navStartX: CGFloat = sidebarW > 0
            ? (sidebarW + FFSidebarMetrics.cardGap)
            : (leftInset + FFGlassMetrics.toolbarControlHeight + 4)
        var leftHostMaxX: CGFloat = sidebarW > 0
            ? (sidebarW + FFSidebarMetrics.cardGap - 12)
            : (leftInset + FFGlassMetrics.toolbarControlHeight)
        var rightHostMinX = bounds.width - FFTopBarMetrics.horizontalMargin
        if let host = leftClusterHost {
            let navW = max(0, expectedLeftNavWidth())
            let hostW = max(navW, retainedLeftClusterWidth ?? 0)
            host.frame = NSRect(x: navStartX,
                                y: controlY,
                                width: hostW,
                                height: controlHeight)
            if navW > 0 {
                leftHostMaxX = navStartX + navW
            }
        }
        if let host = rightClusterHost {
            let contentW = max(0, expectedRightClusterWidth())
            let hostW = max(contentW, retainedRightClusterWidth ?? 0, reservedRightClusterWidth ?? 0)
            let rightEdge = bounds.width - FFTopBarMetrics.horizontalMargin
            host.frame = NSRect(x: rightEdge - hostW,
                                y: controlY,
                                width: hostW,
                                height: controlHeight)
            rightHostMinX = rightEdge - contentW
        }

        // 中部药丸轨道：严格夹在两个宿主之间，杜绝左右碰撞。
        //
        // M3（Plan 09）：与右簇之间**保底 24pt 空白拖动区**。
        // 旧值 12pt 在五颗圆钮并排时会让最后一枚药丸紧贴「更多」钮，整条顶栏没有一处
        // 可以按住拖窗（用户反馈「点顶栏想拖窗口结果点开了卡片」）。24pt 是能稳定
        // 命中窗口拖动的最小视觉间隙，同时不挤压药丸轨的本职空间。
        let railMinX = leftHostMaxX + 12
        let railMaxX = rightHostMinX - FFTopBarMetrics.minDragGap
        // 实际可用宽直接落在 pillRail.frame（A4 唯一形态真源为 currentRailPlan）。
        if railMaxX > railMinX {
            pillRail.isHidden = false
            let oldX = pillRail.frame.minX
            let oldWidth = pillRail.frame.width
            let displayedX = pillRail.layer?.presentation()?.frame.minX ?? oldX
            pillRail.frame = NSRect(x: railMinX,
                                    y: controlY,
                                    width: railMaxX - railMinX,
                                    height: controlHeight)
            if abs(oldX - railMinX) > 0.5, oldWidth > 1, let layer = pillRail.layer {
                layer.removeAnimation(forKey: "ff.contextSlide")
                if CACurrentMediaTime() < contextTransitionUntil, !inLiveResize,
                   !FFAccessibilityDisplay.reduceMotion, !FFLinkedCardDragCoordinator.shared.isDragging {
                    let slide = CABasicAnimation(keyPath: "position.x")
                    slide.isAdditive = true
                    slide.fromValue = displayedX - railMinX
                    slide.toValue = 0
                    slide.duration = 0.23
                    slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    layer.add(slide, forKey: "ff.contextSlide")
                }
            }
            pillRail.update(pills: pills,
                            compact: currentRailPlan.isCompact,
                            dotDiameter: currentRailPlan.dotDiameter,
                            dotGap: currentRailPlan.dotGap,
                            showsAddButton: currentRailPlan.showsAddButton,
                            tightCapsule: currentRailPlan.capsuleStyle == .tightCapsule)
        } else {
            pillRail.isHidden = true
            pillRail.frame = NSRect(x: max(railMinX, 0), y: controlY, width: 0, height: controlHeight)
        }

        // 标签组保留几何（隐藏态），保证既有自检/测试读数不崩
        for strip in [leftTabStrip, rightTabStrip] {
            strip.frame = NSRect(x: railMinX, y: controlY,
                                 width: max(0, railMaxX - railMinX),
                                 height: controlHeight)
        }
        onNeedsTrafficLightAlignment?()
    }

    /// 最近一次求解结果（同一轮 `layout()` 的取帧与量宽都只读这里）。
    private var currentRailPlan: FFPillRailResponsivePlan {
        lastResponsivePlan ?? FFPillRailResponsivePlan(foldedRightIDs: [],
                                                        leftBackOnlyCompact: false,
                                                        isCompact: false,
                                                        dotDiameter: FFPillRailResponsivePlan.standardDotDiameter,
                                                        dotGap: FFPillRailMath.pillGap,
                                                        showsAddButton: true,
                                                        capsuleStyle: .standard,
                                                        capsuleWidth: FFPillRailAdaptiveWidth.maxPillWidth,
                                                        minWindowWidthFloor: minimumTopBarWindowWidth)
    }

    /// 用真实 chromeBase 与左右簇实测宽求解五阶计划；仅在结果跳阶时清量宽重灌。
    private func applyResponsivePlanForCurrentWidth() {
        let rightItems = rightFoldableItems
        let sidebarSpan: CGFloat = effectiveSidebarWidth > 0
            ? max(30, (effectiveSidebarWidth + FFSidebarMetrics.cardGap) - contentStartX())
            : 30
        let navigationWidth: CGFloat = contextDescriptor.showsNavigation ? 32 * 2 + 8 + 8 : 0
        let goUpWidth: CGFloat = contextDescriptor.showsGoUp ? 8 + 30 : 0
        let leftFullWidth: CGFloat = sidebarSpan + navigationWidth + goUpWidth
        let backOnlyWidth: CGFloat = sidebarSpan + (contextDescriptor.showsNavigation ? 8 + 30 : 0)
        let chromeBaseWidth = contentStartX() + FFTopBarMetrics.horizontalMargin
            + 12 + FFTopBarMetrics.minDragGap
        let plan = FFPillRailResponsivePlan.solve(
            windowWidth: bounds.width,
            pillCount: pills.count,
            chromeBaseWidth: chromeBaseWidth,
            leftFullWidth: leftFullWidth,
            leftBackOnlyWidth: backOnlyWidth,
            rightItems: rightItems,
            moreWidth: 30,
            hasLockedGroup: pills.contains(where: { $0.isLocked })
        )
        let foldedChanged = autoFoldedRightIDs != plan.foldedRightIDs
        let leftChanged = backOnlyCompact != plan.leftBackOnlyCompact
        let compactChanged = lastResponsivePlan?.isCompact != plan.isCompact
            || lastResponsivePlan?.dotDiameter != plan.dotDiameter
            || lastResponsivePlan?.dotGap != plan.dotGap
            || lastResponsivePlan?.showsAddButton != plan.showsAddButton
            || lastResponsivePlan?.capsuleStyle != plan.capsuleStyle
        lastResponsivePlan = plan
        minimumTopBarWindowWidth = plan.minWindowWidthFloor
        // P3：同步 layout 只记值；只有真实变化才下一拍通知窗口，绝不同步写 minSize。
        if abs(plan.minWindowWidthFloor - lastReportedMinWindowWidth) > 0.5 {
            lastReportedMinWindowWidth = plan.minWindowWidthFloor
            let floorWidth = plan.minWindowWidthFloor
            DispatchQueue.main.async { [weak self] in
                self?.onMinimumWindowWidthChanged?(floorWidth)
            }
        }
        if foldedChanged {
            autoFoldedRightIDs = plan.foldedRightIDs
            rightClusterHost?.resetMeasuredWidth()
        }
        if leftChanged {
            backOnlyCompact = plan.leftBackOnlyCompact
            leftClusterHost?.resetMeasuredWidth()
        }
        if foldedChanged || leftChanged {
            refreshClusterContent()
        } else if compactChanged {
            needsLayout = true
        }
    }

    private func contentStartX() -> CGFloat {
        if fullScreenOverride ?? (window?.styleMask.contains(.fullScreen) ?? false) {
            return FFTopBarMetrics.horizontalMargin
        }
        if let zoom = window?.standardWindowButton(.zoomButton),
           let superview = zoom.superview {
            let rect = superview.convert(zoom.frame, to: nil)
            let inSelf = convert(rect, from: nil)
            if inSelf.maxX.isFinite, inSelf.maxX > 20 {
                // R1/T6：左簇首钮必须在最右红绿灯右侧至少 12pt，绝不叠上红绿灯。
                return inSelf.maxX + 12
            }
        }
        return 84
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }

    @objc private func sidebarTapped() { onSidebarToggle?() }
    @objc private func themeTapped() { onThemeToggle?() }
    @objc private func backTapped() { onBack?() }
    @objc private func forwardTapped() { onForward?() }
    /// P5 测试钩子：模拟鼠标划过总览钮（必须只出 Tooltip，不得自动弹浮层）。
    func simulateOverviewHoverForTesting(_ hovering: Bool) {
        overviewButton.onHoverChanged?(hovering)
    }

    @objc private func undoTapped() { onUndo?() }
    @objc private func goUpTapped() { onGoUp?() }
    @objc private func overviewTapped() { onOverview?() }

    /// 悬停 350ms 自动展开总览（设计系统 .spring-active / FFMotionTokens.springLoadedExposeDelayMs）。
    private func scheduleSpringLoadedExpose(_ hovering: Bool) {
        exposeHoverWork?.cancel()
        exposeHoverWork = nil
        guard hovering else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.exposeHoverWork = nil
            self?.onOverview?()
        }
        exposeHoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(FFMotionTokens.springLoadedExposeDelayMs),
                                      execute: work)
    }
    /// R1/T6：工具菜单 —— 把此前各占一枚圆钮的三项收进一个原生 NSMenu。
    /// 菜单项带 SF Symbol 图标；每项调用与原按钮完全相同的回调，行为零变化。
    @objc private func toolsMenuTapped() {
        presentToolsMenu()
    }

    /// T06：工具菜单的唯一出口（AppKit 圆钮与 SwiftUI 玻璃胶囊共用）。
    ///
    /// 锚点：玻璃宿主在屏时锚到宿主的底部中缝（视觉上就是那颗 🔧 的下沿）；
    /// 宿主缺席（旧路径 / 单测）时退回原来的 `toolsMenuButton` 锚点。
    func presentToolsMenu() {
        let menu = makeToolsMenu()
        if let host = rightClusterHost, host.window != nil {
            let anchorInSelf = NSPoint(x: host.frame.midX, y: host.frame.minY - 4)
            menu.popUp(positioning: nil, at: anchorInSelf, in: self)
        } else {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: toolsMenuButton)
        }
    }

    private func makeToolsMenu() -> NSMenu {
        let menu = NSMenu(title: "工作区工具")
        func add(_ title: String, _ icon: FFIconName, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = FFIcon.template(icon, size: FFIcon.Metrics.menu)
            menu.addItem(item)
        }
        // Q04：目录对比 / 查重是官方内置插件，停用后入口一并消失；插件中心恒在。
        for entry in builtinToolEntries {
            add(entry.title, entry.icon, entry.action)
        }
        add("插件中心", .puzzlepieceExtension, #selector(pluginsTapped))
        return menu
    }

    /// 内置插件驱动的工具项：顺序固定，开关只决定去留。
    private var builtinToolEntries: [(title: String, icon: FFIconName, action: Selector)] {
        var entries: [(title: String, icon: FFIconName, action: Selector)] = []
        if FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.folderSyncID) {
            entries.append(("FolderSync 目录对比", .replace, #selector(syncTapped)))
        }
        if FFPluginRegistry.shared.isEnabled(FFBuiltinPlugins.dedupID) {
            // Plan 09.4 · P1-3：菜单项同样不许出现实现算法名（零开发术语）。
            entries.append(("重复文件查重", .scanSearch, #selector(dedupTapped)))
        }
        return entries
    }

    /// 供测试断言：工具菜单的条目标题与图标（不真的弹菜单）。
    var toolsMenuTitlesForTesting: [String] {
        builtinToolEntries.map(\.title) + ["插件中心"]
    }

    @objc private func syncTapped() { onSync?() }
    @objc private func dedupTapped() { onDedup?() }
    @objc private func pluginsTapped() { onPlugins?() }
    @objc private func settingsTapped() { onSettings?() }
    /// 搜索为「点击展开」式：返回是否展开，供工具栏搜索框迁入时驱动。
    @objc private func searchTapped() { _ = onSearchToggle?() }
}
