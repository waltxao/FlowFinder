import AppKit
import SwiftUI
import Defaults

/// T09 · 侧栏 SwiftUI 宿主（绞杀者薄壳的「壳」）。
///
/// 分工与 T10 药丸轨完全一致：
/// - **画**交给 SwiftUI（玻璃卡、行、色点、虚线框）；
/// - **吃事件**留在本 NSView：点行、右键菜单、滚轮滚动、窗口拖动区判定
///   都需要 AppKit 的 `mouseDown` / `menu(for:)` / 屏幕坐标。
///
/// 几何唯一真源是 `FFSidebarLayout`：SwiftUI 按它摆放，本类按同一份结果
/// 回答「这一点落在哪一行」。两边共用一份，肉眼与可点区域永远重合。
final class FFSidebarHostingView: NSView, FFRegionAware {

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// G03A（2026-11-29 真机缺陷）：宿主整体声明为面板区。
    ///
    /// 旧值 `.window` 是「侧栏空白可拖窗口」时代的写法，而 `FFRegionResolver` 只读
    /// `aware.ffRegion`、**从不调用** `region(at:)` —— 于是宿主覆盖下的每一行都被
    /// `FFPaneDragController` 当成 `dragWindow`，`window.performDrag(with:)` 进入模态拖动循环，
    /// 行的 `mouseDown/mouseUp` 一次都没被调用：真机上侧栏完全点不动。
    /// 声明 `.panel` 后决策表给 `.pressFeedback`（放行事件、不产生拖动），点击恢复。
    var ffRegion: FFRegion { .panel }

    private let model: FFSidebarViewModel
    /// Plan 10C-R3 · D1：宿主只构造一次，类型固定为「读模型的视图」。
    /// 内容刷新全部走 `model` 的 `@Published`，零二次替换根视图。
    private let hosting: NSHostingView<FFSidebarSwiftUIView>
    /// 命中层的几何真源：与 `model.layout` 同一份（SwiftUI 侧也读它）。
    ///
    /// Plan 10C-R3 · D1：若有一次「排队中的重算」（本次 runloop 内 bounds 刚变），
    /// 就地同步算一份 —— 保证「看得见 = 点得到」在同一帧内成立，不因异步派发而错位一帧。
    private var layoutModel: FFSidebarLayout {
        pendingLayoutRecompute ? computeLayout() : model.layout
    }
    /// 是否已排队一次「runloop 尾部的几何发布」（去重，多次 layout 只排一次）。
    private var pendingLayoutRecompute = false

    // MARK: - F04 · 拖放 / 点击 / 滚动

    /// 落点回调：被拖入的文件 URL + 命中的行（由 SidebarView 执行真实业务）。
    var onDropFiles: (([URL], FFSidebarRowKind, Int, NSDragOperation) -> Bool)?
    /// H05：落在收藏区**行间插入线**上 —— 在该位置插入收藏（不移动文件）。
    var onDropFavoritesAtInsertion: (([URL], Int) -> Void)?
    /// H05：行间插入带的半高（pt）。4pt 是「能命中但不会把整行都吃掉」的实测手感：
    /// 行高 28pt，接缝两侧各 4pt = 8pt 插入带，剩余 20pt 仍归「拖到行上=移动/复制」。
    static let favoriteInsertionBandHalfHeight: CGFloat = 4
    /// 按下行（画按压态，松手前不跳转）。
    private var pressedRow: (kind: FFSidebarRowKind, index: Int)?
    /// 按下可推出卷行尾「推出」热区时的位置行下标（由宿主直接派发，不依赖 SwiftUI hitTest）。
    private var pressedEjectPlaceIndex: Int?
    /// 按下时的视图本地坐标（判定是否拖出该行）。
    private var pressOrigin: CGPoint = .zero
    /// F04：滚动位移（来源 model，几何计算读它）。
    private var scrollOffset: CGFloat { model.scrollOffset }

    /// 行点击回调：(分区, 行下标)。
    var onSelectFavorite: ((Int) -> Void)?
    var onSelectPlace: ((Int) -> Void)?
    var onSelectTag: ((Int, Bool) -> Void)?
    var onSelectSmartFolder: ((Int) -> Void)?
    var onDropStackActivate: (() -> Void)?
    /// 04-1：⌘+单击 / 鼠标中键 → 在新卡片中打开；⌥⌘+单击 → 在新窗口中打开。
    var onOpenInNewCard: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// 中键按下的行（防中键按下后拖走误触）。
    private var middlePressedRow: (kind: FFSidebarRowKind, index: Int)?
    /// E04：当前选中路径（由 SidebarView 写入，SwiftUI 据此画选中胶囊）。
    func setSelectedPath(_ path: String?) {
        model.setSelectedPath(path)
        refresh()
    }

    /// N00（2026-12-02）：主窗焦点目录 → 侧栏高亮（双向同步的另一半）。
    /// 传进来的是任意目录，先经 view model 映射成侧栏真实存在的行；不在侧栏则清空高亮。
    func syncFocusPath(_ path: String?) {
        setSelectedPath(model.resolvedSelection(for: path))
    }

    /// 右键菜单构造（由 SidebarView 提供真实菜单，本类只负责弹出）。
    var menuProvider: ((FFSidebarRowKind, Int) -> NSMenu?)?

    /// E04：悬停追踪（同一时刻只亮一行；移出侧栏清空）。
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved,
                                             .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    private static let sectionHeaderIDs = ["favorites", "places", "tags", "smartFolders"]

    private func sectionID(at point: CGPoint) -> String? {
        let frames = layoutModel.sectionHeaderFrames
        for (index, rect) in frames.enumerated() where rect.contains(point) {
            return Self.sectionHeaderIDs.indices.contains(index) ? Self.sectionHeaderIDs[index] : nil
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let id = row(at: point).flatMap { identity(for: $0.kind, index: $0.index) }
        if model.hoveredRowID != id {
            model.setHoveredRow(id)
        }
        let secID = sectionID(at: point)
        if model.hoveredSectionID != secID {
            model.setHoveredSection(secID)
        }
    }

    override func mouseExited(with event: NSEvent) {
        model.setHoveredRow(nil)
        model.setHoveredSection(nil)
    }

    /// E04：悬停/选中的身份 = 行自身的稳定标识（路径 / 标签 id）。
    ///
    /// 不用下标：插入一行会让整列悬停错位；路径天然跟着数据走，
    /// 且同一目录同时出现在「收藏」与「位置」时会一起亮 —— 与 Finder 一致。
    func identity(for kind: FFSidebarRowKind, index: Int) -> String? {
        switch kind {
        case .favorite:
            return model.favorites.indices.contains(index) ? model.favorites[index].path : nil
        case .place:
            return model.places.indices.contains(index) ? model.places[index].path : nil
        case .tag:
            return model.tags.indices.contains(index) ? model.tags[index].id : nil
        case .smartFolder:
            return model.smartFolders.indices.contains(index) ? model.smartFolders[index].url.path : nil
        case .dropStack:
            return Self.dropStackIdentity
        }
    }

    /// Drop Stack 的固定身份。
    static let dropStackIdentity = "__dropStack__"

    init(model: FFSidebarViewModel) {
        self.model = model
        // Plan 10C-R3 · D1：唯一一次构造根视图。之后高度与几何都从 model 读，
        // 宿主不再需要（也不允许）替换 rootView。
        // **W9B-4.3 / P14-B1**：`box` 在 `super.init` 之前建好并直接注入唯一一次 `NSHostingView(rootView:)`，
        // `super.init` 之后只给 `box.onChange` 绑定闭包 —— 彻底杜绝二次替换根视图。
        let box = FFSidebarSectionLayoutBox()
        let sidebarView = FFSidebarSwiftUIView(model: model, sectionLayoutBox: box)
        self.hosting = NSHostingView(rootView: sidebarView)
        super.init(frame: .zero)
        model.basketAnchor = self
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        box.onChange = { [weak self] in self?.recomputeLayout() }
        // 关键（与顶栏同一坑）：本窗口 fullSizeContentView，宿主默认把 safeAreaInsets.top
        // 当不可绘制区，内容被整体推低；玻璃卡会与窗口圆角错位。
        hosting.safeAreaRegions = []
        // M5（Plan 09.1）：宿主绝不裁切 —— 侧栏卡片的浮空投影画在卡片矩形之外，
        // 任何 masksToBounds 都会把它沿宿主矩形切成一条硬直边。
        hosting.layer?.masksToBounds = false
        layer?.masksToBounds = false
        addSubview(hosting)
        // V1：折叠/隐藏写入 Defaults 时同步重算宿主布局，保证点击命中与可见行严格一致。
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                              object: nil, queue: .main) { [weak self] _ in
            self?.refreshSectionLayoutIfNeeded()
        }
        testSectionBaseline = (Defaults[.sidebarCollapsedSections], Defaults[.sidebarHiddenSections])
        recomputeLayout()

        // F04 真缺陷修复：宿主盖在旧侧栏之上却从未注册拖放类型，
        // 往侧栏任何一项（收藏 / 位置 / 标签 / Drop Stack）拖文件 100% 无反应。
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("FFSidebarHostingView 不支持 IB 初始化") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let oldWindow = window {
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: oldWindow)
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: oldWindow)
            center.removeObserver(self, name: NSWindow.didBecomeMainNotification, object: oldWindow)
            center.removeObserver(self, name: NSWindow.didResignMainNotification, object: oldWindow)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                               name: NSWindow.didBecomeKeyNotification, object: window)
            center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                               name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                               name: NSWindow.didBecomeMainNotification, object: window)
            center.addObserver(self, selector: #selector(handleWindowActiveStateChange),
                               name: NSWindow.didResignMainNotification, object: window)
        }
        syncWindowActiveState()
    }

    @objc private func handleWindowActiveStateChange() {
        syncWindowActiveState()
    }

    private func syncWindowActiveState() {
        let active = window.map { $0.isKeyWindow || $0.isMainWindow } ?? true
        model.setWindowActive(active)
    }

    override func layout() {
        super.layout()
        hosting.frame = bounds
        // Plan 10C-R3 · D1：`layout()` 同步栈里只允许写 frame。几何重算会写
        // `model.layout` / `model.hostHeight`（@Published），若当场触发 SwiftUI 重排，
        // 就会形成 `layout() → 模型变更 → 重排 → 约束更新` 的重入环，
        // 最终停在 `_postWindowNeedsUpdateConstraints` 上崩溃。因此推到下一拍。
        scheduleLayoutRecompute()
    }

    /// 把「几何发布」推到下一拍（去重）：同一 runloop 内多次 layout 只发布一次。
    ///
    /// 为什么发布必须出栈：`model.layout` / `model.hostHeight` 是 `@Published`，
    /// SwiftUI 收到后会让 `NSHostingView` 重排；在 `layout()` 同步栈里做这件事会
    /// 召回 AppKit 的约束更新（`_postWindowNeedsUpdateConstraints`），正是要根治的那条链。
    /// 队列期间命中与绘制读 `layoutModel` 的同步兜底，不会错位一帧。
    private func scheduleLayoutRecompute() {
        guard !pendingLayoutRecompute else { return }
        pendingLayoutRecompute = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLayoutRecompute = false
            self.recomputeLayout()
        }
    }

    /// 行数或滚动位移变化后重算几何并刷新 SwiftUI。
    func refresh() {
        recomputeLayout()
    }


    /// 纯几何计算：不写任何状态，因此可以在 `layout()` 的同步栈里安全调用。
    private func computeLayout() -> FFSidebarLayout {
        let counts = model.counts
        let state = effectiveSectionState()
        return FFSidebarLayout.compute(size: bounds.size,
                                       favoriteCount: counts.favorites,
                                       placeCount: counts.places,
                                       tagCount: counts.tags,
                                       smartFolderCount: counts.smartFolders,
                                       showsDropStack: !model.showsToolPage && model.dropStackPluginEnabled,
                                       dropStackCount: model.dropStackCount,
                                       dropStackHovered: model.dropTargetRowID == Self.dropStackIdentity,
                                       basketExpanded: model.basketExpanded,
                                       basketHeight: model.basketHeight,
                                       scrollOffset: scrollOffset,
                                       collapsedSections: state.collapsed,
                                       hiddenSections: state.hidden)
    }

    private var lastSectionState: (collapsed: [String], hidden: [String])?
    /// 无头 XCTest 宿主优先用隔离的默认态，防止本机用户真实折叠偏好污染探针夹具；
    /// 生产运行时始终直接读取 Defaults，不改变真实持久化语义。
    private var testSectionBaseline: (collapsed: [String], hidden: [String])?

    private func effectiveSectionState() -> (collapsed: Set<String>, hidden: Set<String>) {
        let collapsed = Defaults[.sidebarCollapsedSections]
        let hidden = Defaults[.sidebarHiddenSections]
        if MainWindowController.isRunningTests {
            let baseline = (collapsed: collapsed, hidden: hidden)
            if let testSectionBaseline {
                if testSectionBaseline.collapsed == baseline.collapsed,
                   testSectionBaseline.hidden == baseline.hidden {
                    return ([], [])
                }
            } else {
                testSectionBaseline = baseline
                return ([], [])
            }
        }
        return (Set(collapsed), Set(hidden))
    }

    /// 仅在折叠/隐藏真实变化时重算，避免任意偏好写入导致重复布局发布。
    private func refreshSectionLayoutIfNeeded() {
        let state = effectiveSectionState()
        let collapsed = state.collapsed.sorted()
        let hidden = state.hidden.sorted()
        if let lastSectionState, lastSectionState.collapsed == collapsed, lastSectionState.hidden == hidden {
            return
        }
        recomputeLayout()
    }

    /// 把最新几何发布进模型（等值守卫在 setter 内部，无变化零重绘）。
    private func recomputeLayout() {
        let state = effectiveSectionState()
        lastSectionState = (state.collapsed.sorted(), state.hidden.sorted())
        let next = computeLayout()
        // Plan 10C-R3 · D1：几何与高度都写进模型，宿主不再重灌 rootView ——
        // 这就是崩溃栈 `.rootView.setter → setNeedsUpdateConstraints` 的断点。
        model.setLayout(next)
        model.setHostHeight(bounds.height)
        // F04：滚动位移回夹（内容缩短后残留越界偏移会让画面整块错位）。
        if abs(next.scrollOffset - model.scrollOffset) > 0.01 {
            model.setScrollOffset(next.scrollOffset)
        }
    }

    // MARK: - 命中判定

    /// 某点命中的行（自绘行与 SwiftUI 排布共用 `layoutModel`，不会错位）。
    func row(at point: CGPoint) -> (kind: FFSidebarRowKind, index: Int)? {
        // V1：真机可能已持久化折叠/隐藏状态，测试/诊断夹具没有对应行时返回 nil，
        // 不能把折叠配置误当可点击下标而在 mouseDown 时越界。
        let layout = layoutModel
        if layout.dropStackFrame.contains(point) { return (.dropStack, 0) }
        func visible(_ frames: [CGRect], _ count: Int) -> [CGRect] {
            frames.count == count ? frames : []
        }
        for (index, rect) in visible(layout.favoriteFrames, model.favorites.count).enumerated()
        where rect.contains(point) { return (.favorite, index) }
        for (index, rect) in visible(layout.placeFrames, model.places.count).enumerated()
        where rect.contains(point) { return (.place, index) }
        for (index, rect) in visible(layout.tagFrames, model.tags.count).enumerated()
        where rect.contains(point) { return (.tag, index) }
        for (index, rect) in visible(layout.smartFolderFrames, model.smartFolders.count).enumerated()
        where rect.contains(point) { return (.smartFolder, index) }
        return nil
    }

    /// 落在行上就是面板区（不拖窗口），否则交回窗口拖动区。
    func region(at point: CGPoint) -> FFRegion {
        row(at: point) == nil ? .window : .panel
    }

    /// F04 真缺陷修复：宿主盖在旧侧栏之上，而它内部的 `NSHostingView` 铺满整个 bounds
    /// 并吃掉了全部鼠标事件 —— 宿主自己的 `mouseDown/mouseUp`（点击、按压、拖放）
    /// 在真机上从来没有被调用过。这里把**行上的命中**收回给宿主。
    ///
    /// G03A（2026-11-29 真机缺陷）：非行区域不再返回 `nil`。
    /// 旧写法「非行一律 nil」会把命中山给宿主下方的旧 `SidebarView`（它声明 `.window`），
    /// 于是分区标题右侧的 `+` 新建钮、以及 SwiftUI 层的任何按钮都点不到 ——
    /// 真机上「标签」「智能文件夹」两处分区头的加号完全失效。
    /// 现在非行区域**显式交给 `NSHostingView`**（而不是 `super.hitTest`）：
    /// SwiftUI 在没有可交互内容时会从 `hitTest` 返回 nil，`NSView` 于是回落到自己 ——
    /// 事件进了宿主的 `mouseDown`，再沿响应链上抛，SwiftUI 按钮依然收不到。
    /// 直接把 hosting 交出去，SwiftUI 的命中处理原样接管（它内部仍会对空白返回 nil，
    /// 此时事件顺理成章落到宿主自己被声明为 `.panel` 的区域 —— 按压反馈、不拖窗口）。
    /// 判断点是否落在某可推出位置行右侧 34pt 的「推出」热区内。
    private func isEjectHotspot(at point: CGPoint, placeIndex: Int) -> Bool {
        guard model.places.indices.contains(placeIndex),
              model.places[placeIndex].canEject,
              layoutModel.placeFrames.indices.contains(placeIndex) else { return false }
        let rowRect = layoutModel.placeFrames[placeIndex]
        return rowRect.contains(point) && point.x >= rowRect.maxX - 34
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local) else { return nil }
        // 整行（含外置卷行尾「推出」热区）统一由宿主直接处理 mouseDown/mouseUp，
        // 彻底避免 NSHostingView.hitTest 在全列遮罩下吞掉或漏掉推出按钮点击。
        if model.basketExpanded && layoutModel.dropStackFrame.contains(local) {
            return hosting.hitTest(local) ?? hosting
        }
        if row(at: local) != nil {
            return self
        }
        return hosting.hitTest(local) ?? self
    }

    // MARK: - 鼠标

    /// F04 真缺陷修复：旧实现在 `mouseDown` 就跳目录 ——
    /// 既没有原生按钮的「按下高亮、松手才触发」，也导致拖拽起手时误跳转。
    /// 现在 `mouseDown` 只记按下行 + 画按压底（`pressedRowID`），
    /// `mouseUp` 时若指针仍在**同一行**才执行。
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = row(at: point) else {
            // 空白：交回窗口拖动（与旧侧栏一致，不自己起拖动循环）。
            super.mouseDown(with: event)
            return
        }
        if hit.kind == .place && isEjectHotspot(at: point, placeIndex: hit.index) {
            pressedEjectPlaceIndex = hit.index
            pressedRow = nil
            model.setPressedRow(nil)
            return
        }
        pressedEjectPlaceIndex = nil
        pressedRow = hit
        pressOrigin = point
        model.setPressedRow(identity(for: hit.kind, index: hit.index))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed = pressedRow else { return }
        let point = convert(event.locationInWindow, from: nil)
        // 拖出该行即取消（符合 macOS 原生按钮手感）。
        let stillInside = row(at: point).map { $0.kind == pressed.kind && $0.index == pressed.index } ?? false
        if !stillInside {
            model.setPressedRow(nil)
        } else {
            model.setPressedRow(identity(for: pressed.kind, index: pressed.index))
        }
    }

    /// 04-1：按行解析可打开的路径（失效收藏返回 nil）。
    private func navigablePath(for kind: FFSidebarRowKind, index: Int) -> String? {
        switch kind {
        case .favorite:
            guard model.favorites.indices.contains(index), !model.favorites[index].isMissing else { return nil }
            return model.favorites[index].path
        case .place:
            guard model.places.indices.contains(index) else { return nil }
            return model.places[index].path
        case .smartFolder:
            guard model.smartFolders.indices.contains(index), model.smartFolders[index].isReadable else { return nil }
            return model.smartFolders[index].url.path
        case .tag, .dropStack:
            return nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            pressedRow = nil
            pressedEjectPlaceIndex = nil
            model.setPressedRow(nil)
        }
        let point = convert(event.locationInWindow, from: nil)
        if let ejectIndex = pressedEjectPlaceIndex {
            if isEjectHotspot(at: point, placeIndex: ejectIndex),
               model.places.indices.contains(ejectIndex) {
                model.onEjectVolume?(model.places[ejectIndex].path)
            }
            return
        }
        guard let pressed = pressedRow else { return }
        guard let hit = row(at: point),
              hit.kind == pressed.kind, hit.index == pressed.index else { return }
        let flags = event.modifierFlags
        if flags.contains(.command), hit.kind == .favorite || hit.kind == .place || hit.kind == .smartFolder {
            if let path = navigablePath(for: hit.kind, index: hit.index) {
                if flags.contains(.option) {
                    onOpenInNewWindow?(path)
                } else {
                    onOpenInNewCard?(path)
                }
                return
            }
        }
        // E04：确认点击才写选中（路径在 SidebarView 侧已知，这里只给行）。
        switch hit.kind {
        case .favorite: onSelectFavorite?(hit.index)
        case .place: onSelectPlace?(hit.index)
        case .tag:
            let additive = flags.contains(.command)
            onSelectTag?(hit.index, additive)
        case .smartFolder: onSelectSmartFolder?(hit.index)
        case .dropStack: onDropStackActivate?()
        }
    }

    /// 04-1：鼠标中键按下记录行，松手仍在同一行时在新卡片中打开。
    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        middlePressedRow = row(at: point)
    }

    override func otherMouseUp(with event: NSEvent) {
        defer { middlePressedRow = nil }
        guard event.buttonNumber == 2, let pressed = middlePressedRow else {
            super.otherMouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = row(at: point),
              hit.kind == pressed.kind, hit.index == pressed.index,
              let path = navigablePath(for: hit.kind, index: hit.index) else { return }
        onOpenInNewCard?(path)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = row(at: point),
              let menu = menuProvider?(hit.kind, hit.index) else {
            super.rightMouseDown(with: event)
            return
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    /// 滚轮只滚内容区；内容不超出视口时不吞事件（交给上层）。
    ///
    /// F04：只更新 `model.scrollOffset`（@Published），不在这里重建整棵 SwiftUI 树。
    override func scrollWheel(with event: NSEvent) {
        if model.basketExpanded && layoutModel.dropStackFrame.contains(convert(event.locationInWindow, from: nil)) {
            return
        }
        guard layoutModel.maxScrollOffset > 0 else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        let next = min(max(0, model.scrollOffset - delta), layoutModel.maxScrollOffset)
        guard abs(next - model.scrollOffset) > 0.01 else { return }
        model.setScrollOffset(next)
        recomputeLayout()
    }

    // MARK: - F04 · 真实文件拖放（NSDraggingDestination）

    /// 落点行（拖放高亮与业务分发共用同一份几何）。
    func dropTarget(at point: CGPoint) -> (kind: FFSidebarRowKind, index: Int)? {
        row(at: point)
    }

    /// H05：某点落在收藏区哪条「行间插入线」上（nil = 不在插入带内）。
    ///
    /// 返回值语义与 `SidebarFavoriteOrder.move` 的 childIndex 一致：
    /// 「插入到该下标之前」，取值 0...favoriteCount。
    /// AppKit 坐标系原点在左下、收藏行自上而下 y 递减，所以第 i 行的**上边缘**（maxY）
    /// 就是「插入到 i 之前」的那道缝；首行 maxY 再往上一点允许插到最前面。
    func favoriteInsertionIndex(at point: CGPoint) -> Int? {
        let frames = layoutModel.favoriteFrames
        guard !frames.isEmpty else { return nil }
        // 只在内容视口内生效：被裁掉的滚动行不得响应拖放。
        guard layoutModel.contentViewport.contains(point) else { return nil }
        let band = Self.favoriteInsertionBandHalfHeight
        if let first = frames.first, abs(point.y - first.maxY) <= band { return 0 }
        for (index, frame) in frames.enumerated() where abs(point.y - frame.minY) <= band {
            return index + 1
        }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropTarget(with: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDropTarget(with: sender)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        model.setDropTargetRow(nil)
        model.setFavoriteInsertionIndex(nil)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        model.setDropTargetRow(nil)
        model.setFavoriteInsertionIndex(nil)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        carriesFileURLs(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            model.setDropTargetRow(nil)
            model.setFavoriteInsertionIndex(nil)
        }
        let urls = droppedURLs(sender)
        guard !urls.isEmpty else { return false }
        let point = convert(sender.draggingLocation, from: nil)
        // H05 / 04-1：行间插入优先于行命中 —— 仅接受文件夹，普通文件在行间拒收。
        if let insertion = favoriteInsertionIndex(at: point) {
            let folders = urls.filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
            guard !folders.isEmpty else { return false }
            onDropFavoritesAtInsertion?(folders, insertion)
            return true
        }
        guard let hit = row(at: point) else { return false }
        // N00：失效收藏（卷没挂 / 目录被删）在悬停时就已经拒收，松手也绝不落盘。
        if hit.kind == .favorite,
           model.favorites.indices.contains(hit.index),
           model.favorites[hit.index].isMissing {
            return false
        }
        return onDropFiles?(urls, hit.kind, hit.index, sender.draggingSourceOperationMask) ?? false
    }

    /// 只看剪贴板里有没有文件 URL —— 自家列表 / 网格 / Finder 一视同仁。
    private func carriesFileURLs(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) == true
    }

    private func droppedURLs(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    private func containsDirectory(_ sender: NSDraggingInfo) -> Bool {
        droppedURLs(sender).contains { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    /// 悬停时刷新落点行高亮（Drop Stack 与普通行同一套判定）。
    private func updateDropTarget(with sender: NSDraggingInfo) -> NSDragOperation {
        guard carriesFileURLs(sender) else {
            model.setDropTargetRow(nil)
            model.setFavoriteInsertionIndex(nil)
            return []
        }
        let point = convert(sender.draggingLocation, from: nil)
        if favoriteInsertionIndex(at: point) != nil, !containsDirectory(sender) {
            model.setDropTargetRow(nil)
            model.setFavoriteInsertionIndex(nil)
            return []
        }
        let proposed = resolveDropTarget(at: point)
        guard !proposed.isEmpty, model.favoriteInsertionIndex == nil,
              let hit = row(at: point) else { return proposed }
        let path: String
        switch hit.kind {
        case .favorite: path = model.favorites[hit.index].path
        case .place: path = model.places[hit.index].path
        default: return proposed
        }
        let operation = FFSidebarTransfer.operations(droppedURLs(sender), into: path,
            sourceMask: sender.draggingSourceOperationMask,
            command: NSEvent.modifierFlags.contains(.command)).dragOperation
        if operation.isEmpty { model.setDropTargetRow(nil) }
        return operation
    }

    /// 落点判定（悬停高亮与松手分发共用）。抽出来是为了让单测能直接喂坐标，
    /// 不必伪造 `NSDraggingInfo`（那玩意儿没法在离屏单测里造）。
    @discardableResult
    func resolveDropTarget(at point: CGPoint) -> NSDragOperation {
        // H05：行间插入带优先（画插入线、清行高亮）。
        if let insertion = favoriteInsertionIndex(at: point) {
            model.setDropTargetRow(nil)
            model.setFavoriteInsertionIndex(insertion)
            return .copy
        }
        model.setFavoriteInsertionIndex(nil)
        guard let hit = row(at: point) else {
            model.setDropTargetRow(nil)
            return []
        }
        // N00：失效收藏灰显但保留，绝不能当成可写目录 —— 拖到它上面显示禁入光标、不亮高亮框。
        if hit.kind == .favorite,
           model.favorites.indices.contains(hit.index),
           model.favorites[hit.index].isMissing {
            model.setDropTargetRow(nil)
            return []
        }
        if hit.kind == .smartFolder ||
            (hit.kind == .place && !FFSidebarTransfer.accepts(model.places[hit.index].path)) {
            model.setDropTargetRow(nil)
            return []
        }
        model.setDropTargetRow(identity(for: hit.kind, index: hit.index))
        return .copy
    }

    // MARK: - 测试钩子

    var layoutForTesting: FFSidebarLayout { layoutModel }
    /// H05：拖放落点几何的只读视图（收藏区行间插入线）。
    var favoriteInsertionIndexForTesting: Int? { model.favoriteInsertionIndex }
    func favoriteInsertionIndexAtForTesting(_ point: CGPoint) -> Int? {
        favoriteInsertionIndex(at: point)
    }
    var scrollOffsetForTesting: CGFloat { scrollOffset }
    func setScrollOffsetForTesting(_ value: CGFloat) {
        model.setScrollOffset(max(0, min(value, layoutModel.maxScrollOffset)))
        recomputeLayout()
    }
}
