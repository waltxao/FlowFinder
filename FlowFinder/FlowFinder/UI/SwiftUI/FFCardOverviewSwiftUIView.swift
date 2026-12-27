import SwiftUI
import AppKit

/// M8（2026-11-26）· 卡片总览浮层的 SwiftUI 版本。
///
/// 为什么重做：AppKit 版用 `NSGridView` 时 2 张卡被排成 1093pt + 218pt 的畸形行，
/// 改用 `LazyVGrid(.adaptive)` 后天然绝对等宽，深浅色也无需手动重解析死值。
///
/// N05（2026-12-02）：磁贴从「固定 198pt 高的文字块」升级为**等比真实缩略卡**——
/// 尺寸跟随主窗口当前真实单卡宽高比（clamp 0.72…1.05），内容优先用真实快照，
/// 冷卡用后台预读的真实前 5 条条目画微缩列表；右上角浮出原生玻璃圆钮（锁定 / 切换锁位 /
/// 关闭），未锁卡可直接拖拽重排。
///
/// 10C-R2：
/// - 2.1 出现 / 消失走缩小 + 淡出（真源自 `FFCardOverviewTransition`）；
/// - 2.3 磁贴拖拽松手按 spring 落位；
/// - 2.4 常用卡组做成「层叠卡」视觉（3 层 offset ±4pt），点一下整组恢复。

// MARK: - 过渡 / 手势 / 叠卡的真源

/// 总览浮层的出现 / 消失过渡真源（10C-R2 · 2.1）。
///
/// 为什么单独一个可观察对象而不是 `@State`：消失过渡必须由 **AppKit 侧**
/// 发起（`hideCardOverview` 决定何时把浮层从视图树里摘掉），而 SwiftUI 的
/// `@State` 没有任何外部写入口。用一个小 `ObservableObject` 当桥：
/// AppKit 调 `hostingView.animateOut(completion:)` → 写 `shown = false` →
/// SwiftUI 跑完缩小 + 淡出 → 回调里再摘视图树。
final class FFCardOverviewTransition: ObservableObject {
    /// true = 已就位（1.0 / 不透明）；false = 收拢态（0.86 / 透明）。
    @Published var pinch: CGFloat?
    @Published var shown: Bool = true

    /// 过渡参数（唯一真源，测试按它断言）。
    static let enterScale: CGFloat = 0.86
    static let settleScale: CGFloat = 1.0
    static let response: Double = 0.34
    static let dampingFraction: Double = 0.82
    static var spring: Animation { .spring(response: response, dampingFraction: dampingFraction) }
}

/// 总览浮层的数据源（10C-R2 · 原地刷新的唯一通路）。
///
/// 为什么单独一个可观察对象：卡片锁定 / 重排 / 关掉一张之后要换数据，但不能重建
/// 整棵 SwiftUI 树（会闪缩略图、会重播入场动画），也不能换 `hosting.rootView`
/// （静态扫描第 14 项全仓硬阻断）。宿主持有它、视图 `@ObservedObject` 订阅它，
/// 改数据只触发 SwiftUI 自己的 diff。
final class FFCardOverviewModel: ObservableObject {
    @Published var ratio: CGFloat?
    @Published var tiles: [FFCardOverviewSwiftUIView.Tile]
    @Published var savedSets: [FFSavedCardSet]

    init(tiles: [FFCardOverviewSwiftUIView.Tile], savedSets: [FFSavedCardSet]) {
        self.tiles = tiles
        self.savedSets = savedSets
    }
}
/// 总览浮层的双指上下滑进出判定（10C-R2 · 2.2）。
///
/// 用 `scrollWheel` 而不是放大手势：触控板「双指上下滑」在 AppKit 里就是
/// 垂直 `scrollingDeltaY`（没有修饰键、没有 click），而 `NSMagnificationGestureRecognizer`
/// 是**双指捏合**缩放，语义完全不同 —— 拿捏合当「滑动」会让用户莫名其妙触发缩放。
///
/// 阈值取 |累积 deltaY| ≥ 40pt：触控板一次轻扫约 60–120pt，40pt 既能滤掉
/// 惯性尾巴里的一两帧抖动，又不会迟钝到要滑两次。
enum FFCardOverviewSwipe {
    /// 触发阈值（pt）。
    static let triggerDistance: CGFloat = 40
    /// 滑动方向。+Y = 手指向下（`scrollingDeltaY > 0` 在自然滚动下表示内容上移）。
    enum Direction: Equatable {
        case none
        /// 下滑：进入总览。
        case enter
        /// 上滑：退出总览。
        case exit
    }

    static let cardSwipeDistance: CGFloat = 48
    static var autoUnlockDistance: CGFloat { FFCardLockPolicy.releaseDistance }

    /// 由累积垂直位移求方向与是否越过阈值。
    static func resolve(accumulatedDeltaY: CGFloat) -> (direction: Direction, triggered: Bool) {
        guard abs(accumulatedDeltaY) >= triggerDistance else { return (.none, false) }
        return accumulatedDeltaY > 0 ? (.enter, true) : (.exit, true)
    }
}

/// 总览内「常用卡组」层叠卡的视觉常量（10C-R2 · 2.4）。
enum FFSavedSetStackVisual {
    /// 叠卡层数（最上面一层才是真身）。
    static let layerCount: Int = 3
    /// 每层的垂直错位（±4pt）。
    static let layerOffsetY: CGFloat = 4
    /// 每层的水平错位（营造「一摞卡」）。
    static let layerOffsetX: CGFloat = 2
    /// 下沉层的缩放（越深越小）。
    static let layerScaleStep: CGFloat = 0.04
    /// 下沉层的不透明度（越深越淡）。
    static let layerOpacityStep: CGFloat = 0.22
}

struct FFCardOverviewSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 磁贴正文里的一行真实条目（设计系统 `.expose-mini-row`）。
    struct PreviewRow: Identifiable, Equatable {
        let id: String
        /// SF Symbol 名（目录 `folder.fill`、文件按类型给 `doc.text` 等）。
        let iconName: String
        let name: String
        /// 右侧等宽小字：大小 / 项数 / 状态。
        let trailingMeta: String
        let isDirectory: Bool

        init(id: String, iconName: String, name: String, trailingMeta: String = "", isDirectory: Bool = false) {
            self.id = id
            self.iconName = iconName
            self.name = name
            self.trailingMeta = trailingMeta
            self.isDirectory = isDirectory
        }
    }

    /// 一格的数据。Plan 10A · T6 起这是总览磁贴的**唯一**定义（AppKit 版已物理删除）。
    struct Tile: Identifiable {
        var visible = false
        var origin: CGRect?
        var entry: FFSavedCardSet.Entry?
        let id: UUID
        let title: String
        let subtitle: String
        let isFocused: Bool
        let isLocked: Bool
        /// 卡头右侧的类型图标（目录 / 设置 / 插件 / 同步 / 查重）。
        let kindIcon: String
        /// 项数摘要，如「53 项」；空串表示不适用（工具卡可留空）。
        let itemCountText: String
        /// 磁贴正文的真实条目（最多 5 行）。
        let previewRows: [PreviewRow]
        /// 真实卡片快照（活卡截图）；nil 时退回微缩列表。
        let snapshot: NSImage?
        /// 是否显示关闭钮（只剩 1 张或已锁定时不给关）。
        let canClose: Bool
        /// 是否显示「切换锁位」钮（仅在「已满锁」时可替换）。
        let canToggleLockSlot: Bool
        /// 是否为可拆离 / 可重排的文件卡（工具卡不给拖排）。
        let isReorderable: Bool
        /// Wave 3 · W3-3.2：这张卡此刻是否允许切换锁定。
        ///
        /// 单栏专注模式下恒 false —— 只有一张卡，锁它锁不出第二张来对比。
        /// 由控制器按 `windowState.isSinglePaneMode` 传入（与顶栏药丸的 `canLock` 同源）。
        let canToggleLock: Bool

        init(id: UUID,
             title: String,
             subtitle: String = "",
             isFocused: Bool = false,
             isLocked: Bool = false,
             kindIcon: String = "rectangle.on.rectangle",
             itemCountText: String = "",
             previewRows: [PreviewRow] = [],
             snapshot: NSImage? = nil,
             canClose: Bool = true,
             canToggleLockSlot: Bool = false,
             isReorderable: Bool = true,
             canToggleLock: Bool = true) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.isFocused = isFocused
            self.isLocked = isLocked
            self.kindIcon = kindIcon
            self.itemCountText = itemCountText
            self.previewRows = previewRows
            self.snapshot = snapshot
            self.canClose = canClose
            self.canToggleLockSlot = canToggleLockSlot
            self.isReorderable = isReorderable
            self.canToggleLock = canToggleLock
        }
    }

    /// 等比缩略卡的宽高比夹紧区间（与设计稿 §7 一致）。
    static let minAspect: CGFloat = 0.72
    static let maxAspect: CGFloat = 1.05
    /// 兜底宽高比（拿不到真实卡尺寸时）。
    static let defaultAspect: CGFloat = 0.86
    static let minTileWidth: CGFloat = 220
    static let gridGap: CGFloat = 12
    /// 磁贴正文最多显示几行真实条目。
    static let maxPreviewRows: Int = 5

    var tiles: [Tile]
    var aspectRatio: CGFloat = FFCardOverviewSwiftUIView.defaultAspect
    /// N05：已保存的常用卡组（顶栏下方常驻胶囊条的数据源）。
    var savedSets: [FFSavedCardSet] = []
    /// 2.1：出现 / 消失过渡状态。宿主（`FFCardOverviewSwiftUIHostingView`）持有同一份，
    /// 于是 AppKit 侧的收起动作能驱动 SwiftUI 的缩放 + 淡出（0.86 → 1.0）。
    @ObservedObject var transition: FFCardOverviewTransition = FFCardOverviewTransition()
    /// 2.3：磁贴重排的落位 spring（松手后按它弹到位，而不是瞬移）。
    /// Wave 3 · W3-3.2（SSOT Exposé 终稿）：拖拽让位弹簧 **0.28 / 0.82**。
    ///
    /// 旧值 0.32 / 0.78 略「黏」：拖过一格时相邻卡片要等一会儿才让开，
    /// 读起来像「卡片在犹豫」。终稿收到 0.28 / 0.82 —— 更快到位、回弹更少，
    /// 与 macOS 原生「拖图标重排」的手感一致。
    static var reorderSpring: Animation { .spring(response: 0.28, dampingFraction: 0.82) }
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onBatchClose: (([UUID]) -> Void)?
    var onToggleLock: ((UUID) -> Void)?
    var onToggleLockSlot: ((UUID) -> Void)?
    var onReorder: ((UUID, UUID) -> Void)?
    /// Wave 3 · W3-3.2：点尾部虚线占位卡 → 新建一张卡片（追加在轨道尾部）。
    var onAddCard: (() -> Void)?
    var onDismiss: (() -> Void)?
    /// N05：把当前勾选的卡片存成一个新卡组（name, 卡片 id 列表）。
    var onSaveSet: ((String, [UUID]) -> Void)?
    /// N05：一键恢复某个卡组。
    var onApplySet: ((UUID) -> Void)?
    var onRenameSet: ((UUID, String) -> Void)?
    var onUpdateSet: ((UUID) -> Void)?
    var onDeleteSet: ((UUID) -> Void)?

    static func filteredTiles(_ tiles: [Tile], query: String) -> [Tile] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return tiles }
        return tiles.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.subtitle.localizedCaseInsensitiveContains(q)
        }
    }

    /// 网格列定义（唯一真源）：`.adaptive` 意味着**任何**卡片数都自动等分，
    /// 不可能再出现旧 AppKit 版 `NSGridView` 那种「1071pt + 215pt」畸形行 ——
    /// 因为它按可用宽度算列数，尾部空列会吃掉等分宽度。
    static let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: minTileWidth, maximum: 340), spacing: gridGap)
    ]

    @Environment(\.colorScheme) private var scheme
    weak var controller: MainWindowController?
    @State private var query = ""
    private var compactHeight: Bool { overviewSize.height > 0 && overviewSize.height < 510 }
    private var headerHeight: CGFloat { compactHeight ? 64 : 76 }
    @State private var hovered: UUID?
    @State private var cursor: UUID?
    @State private var zoom: UUID?
    @State private var selected = Set<UUID>()
    @State private var selectionStart: UUID?
    @State private var picking = false
    @State private var draft = ""
    @State private var rename: UUID?
    @State private var duplicate: FFSavedCardSet?
    @State private var unfold: CGFloat = 0
    @State private var folding = false
    @State private var motionID = UUID()
    @State private var nextGroup: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var groupMoving = false
    @State private var memberIndex: Int?
    @State private var memberPoint = CGPoint.zero
    @State private var trayRect = CGRect.zero
    @State private var overviewSize = CGSize.zero
    @State private var memberCancelled = false
    @State private var tray: UUID?
    @State private var library = false
    @State private var libraryQuery = ""
    @State private var sorted = false
    @State private var editing: FFSavedCardSet?
    @State private var confirm: FFSavedCardSet?
    @State private var deleting = false
    @State private var frames: [UUID: CGRect] = [:]
    @State private var targets: [UUID: CGRect] = [:]
    @State private var plus = UUID()
    @State private var drag: UUID?
    @State private var start: Date?
    @State private var origin = CGPoint.zero
    @State private var moved = false
    @State private var point = CGPoint.zero
    @State private var offset = CGSize.zero
    @State private var lifted = false
    @State private var over: UUID?
    @State private var box: CGRect?
    @State private var columns = 1
    @FocusState private var focus: Field?
    private enum Field { case query, name, grid, library }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appearsActive) private var windowActive
    @Environment(\.colorSchemeContrast) private var contrast
    private func light(_ role: FFDesignTokens.Light) -> Double {
        role.decorativeAlpha(dark: scheme == .dark, reduceTransparency: reduceTransparency,
                             highContrast: contrast == .increased)
    }

    private var tint: Color { Color(nsColor: accentStore.color) }
    private var filtered: [Tile] { Self.filteredTiles(tiles, query: query) }
    private var previous: FFSavedCardSet? { controller?.overviewSession.previous }
    private var currentSet: FFSavedCardSet? { savedSets.first { $0.id == tray } }
    private var chosen: [UUID] { tiles.map(\.id).filter(selected.contains) }
    private var progress: CGFloat { transition.pinch ?? (transition.shown ? 1 : 0) }
    private var naming: Bool { picking || rename != nil || duplicate != nil }

    private func cancel() {
        if memberIndex != nil { memberIndex = nil; memberCancelled = true }
        else if drag != nil { drag = nil; lifted = false; over = nil; offset = .zero; moved = true }
        else if zoom != nil { zoom = nil }
        else if editing != nil { editing = nil }
        else if library { library = false; libraryQuery = "" }
        else if tray != nil { changeGroup(nil) }
        else if naming || !selected.isEmpty { clearSelection() }
        else if !query.isEmpty { query = ""; cursor = nil }
        else { onDismiss?() }
        focus = .grid
    }

    private func clearSelection() {
        picking = false
        rename = nil
        duplicate = nil
        selected.removeAll()
        draft = ""
        selectionStart = nil
        focus = .grid
    }

    private func navigate(_ delta: Int) {
        let list = filtered
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == cursor } ?? list.firstIndex { $0.isFocused } ?? 0
        cursor = list[max(0, min(list.count - 1, i + delta))].id
        focus = .grid
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .escape { cancel(); return .handled }
        if press.modifiers.contains(.command) && press.modifiers.contains(.shift) && press.characters.lowercased() == "t" {
            _ = controller?.reopenLastClosedCard()
            controller?.refreshCardOverviewIfVisible()
            return .handled
        }
        guard focus != .name && focus != .library && editing == nil else { return .ignored }
        switch press.key {
        case .upArrow: navigate(-columns)
        case .downArrow: navigate(columns)
        case .leftArrow, .rightArrow:
            guard focus != .query else { return .ignored }
            navigate(press.key == .leftArrow ? -1 : 1)
        case .return:
            if let id = cursor ?? filtered.first?.id { onSelect?(id) }
        default:
            guard focus == .grid, !press.modifiers.contains(.command), !press.modifiers.contains(.control),
                  !press.characters.isEmpty, press.characters.unicodeScalars.allSatisfy({ !$0.properties.isWhitespace && $0.value < 0xf700 }) else { return .ignored }
            query += press.characters
            focus = .query
        }
        return .handled
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Rectangle().fill(.ultraThickMaterial)
                (scheme == .dark ? Color(red: 0.115, green: 0.128, blue: 0.15) :
                    Color(red: 0.90, green: 0.915, blue: 0.94)).opacity(0.96)
                LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.02 : 0.12), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [tint.opacity(light(.header)), .clear],
                               center: UnitPoint(x: 0.22, y: -0.08), startRadius: 0, endRadius: geo.size.width * 0.56)
                RadialGradient(colors: [tint.opacity(light(.ambient)), .clear],
                               center: UnitPoint(x: 0.94, y: 0.97), startRadius: 0, endRadius: geo.size.width * 0.44)
                grid(geo.size).padding(.top, headerHeight).padding(.bottom, 166)
                if tray != nil || library || editing != nil {
                    Color.black.opacity(tray == nil ? 0.055 : 0.055 * unfold).contentShape(Rectangle()).onTapGesture { cancel() }
                }
                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    if let set = editing { editor(set) }
                    else if library { allSets }
                    else if let set = currentSet { expanded(set, available: geo.size.width) }
                    footer
                }
                if let set = currentSet, let i = memberIndex, set.cards.indices.contains(i) {
                    memberFeedback(set.cards[i], size: geo.size).allowsHitTesting(false)
                }
                if let id = zoom, let tile = tiles.first(where: { $0.id == id }) {
                    Color.black.opacity(0.22)
                    paper(tile).frame(width: min(geo.size.width * 0.82, geo.size.height * 0.81 * aspectRatio),
                                      height: min(geo.size.height * 0.81, geo.size.width * 0.82 / aspectRatio))
                        .shadow(radius: 26, y: 16).transition(.scale.combined(with: .opacity))
                }
                if lifted, let id = drag, let tile = tiles.first(where: { $0.id == id }) {
                    let closing = closeTarget(tile, at: point, travel: offset, size: geo.size)
                    paper(tile).frame(width: frames[id]?.width, height: frames[id]?.height)
                        .rotationEffect(.degrees(closing ? 0 : -2))
                        .scaleEffect(closing ? 0.78 : 1).opacity(closing ? 0.62 : 1)
                        .shadow(radius: 16, y: 10)
                        .animation(.easeOut(duration: 0.16), value: closing)
                        .position(x: origin.x + offset.width, y: origin.y + offset.height)
                        .allowsHitTesting(false)
                    edgeFeedback(tile, size: geo.size)
                        .allowsHitTesting(false)
                }
            }
            .overlayPreferenceValue(FlightFrames.self) { anchors in
                if let set = currentSet, groupMoving, !reduceMotion {
                    GeometryReader { proxy in
                        flights(set, anchors: anchors, in: proxy)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: "overview")
            .onChange(of: geo.size, initial: true) { overviewSize = geo.size }
            .onChange(of: currentSet?.id) { memberIndex = nil; memberCancelled = false }
            .opacity(transition.pinch == nil ? (transition.shown ? 1 : 0) : min(1, progress * 2))
            .animation(transition.pinch == nil ? FFCardOverviewTransition.spring : nil, value: progress)
            .animation(Self.reorderSpring, value: zoom)
            .onChange(of: tray) {
                if tray == nil { groupMoving = false; unfold = 0; folding = false; nextGroup = nil }
            }
            .focusable().focusEffectDisabled().focused($focus, equals: .grid)
            .onAppear { focus = .grid }
            .onKeyPress(.space, phases: [.down, .up]) { press in
                guard focus == .grid else { return .ignored }
                zoom = press.phase == .up ? nil : hovered ?? cursor ?? tiles.first(where: \.isFocused)?.id
                return .handled
            }
            .onKeyPress(action: key)
            .onExitCommand { cancel() }
            .onChange(of: query) { cursor = filtered.first?.id }
            .onReceive(NotificationCenter.default.publisher(for: FFSavedCardSetStore.changed)) { _ in
                controller?.refreshCardOverviewIfVisible()
            }
            .alert(deleting ? "删除卡组？" : "更新为当前工作区？", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { set in
                Button("取消", role: .cancel) {}
                Button(deleting ? "删除" : "更新", role: .destructive) {
                    if deleting {
                        guard FFSavedCardSetStore.shared.set(set.id) == set else { return }
                        onDeleteSet?(set.id)
                        tray = nil
                    } else { onUpdateSet?(set.id) }
                }
            } message: { set in
                Text(deleting ? (set.cards.count == 1 ? "这是「\(set.name)」的最后一张收藏。删除卡组会保留工作区卡片和磁盘文件。" : set.name) : differences(set))
            }
        }
        .ignoresSafeArea()
        .buttonStyle(.plain)
    }

    private var header: some View {
        ZStack {
            FFSearchInputRow(systemName: "magnifyingglass") {
                TextField("搜索标题、目录或工具", text: $query)
                    .focused($focus, equals: .query)
                    .onSubmit { if let id = cursor ?? filtered.first?.id { onSelect?(id) } }
            } accessory: {
                if !query.isEmpty {
                    Button { query = ""; cursor = nil; focus = .query } label: {
                        Image(systemName: "xmark.circle.fill").fontWeight(.medium).foregroundStyle(.secondary)
                    }
                    .help("清空搜索").accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 15).frame(maxWidth: 348).frame(height: 36)
            .background(.thinMaterial, in: Capsule())
            .background(Capsule().fill(.white.opacity(scheme == .dark ? 0.05 : 0.45)))
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.12)],
                                                            startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().strokeBorder(tint.opacity(focus == .query ? 0.66 : 0.11), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            .shadow(color: tint.opacity(light(focus == .query ? .focus : .ambient)), radius: 10, y: 3)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focus == .query)
            .padding(.horizontal, 88)
            HStack {
                Spacer()
                Menu {
                    Button("存为常用卡组") { beginSave(Set(tiles.filter(\.visible).map(\.id))) }
                    Button("关闭其他未锁定卡片") { close(tiles.filter { !$0.isFocused }) }
                    Button("关闭全部未锁定卡片") { close(tiles) }
                    Button("恢复最近关闭") { _ = controller?.reopenLastClosedCard(); controller?.refreshCardOverviewIfVisible() }
                } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium))
                        .frame(width: 32, height: 30).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("更多").accessibilityLabel("更多")
                Button { onDismiss?() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30).background(.regularMaterial, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.4)))
                        .contentShape(Circle())
                }
                .help("退出总览").accessibilityLabel("退出总览")
            }
        }
        .padding(.leading, 20).padding(.trailing, 18).frame(height: headerHeight)
        .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
    }

    private func close(_ list: [Tile]) {
        var ids = list.filter { $0.canClose && !$0.isLocked }.map(\.id)
        if ids.count == tiles.count { ids.removeAll { $0 == (tiles.first(where: \.isFocused) ?? tiles.first)?.id } }
        onBatchClose?(ids)
        clearSelection()
    }

    private struct GridFit {
        let width: CGFloat, height: CGFloat, total: CGFloat
        let count: Int
        init(_ size: CGSize, _ n: Int, _ ratio: CGFloat) {
            let w = max(64, size.width - 44), h = max(100, size.height - 32)
            var best: CGFloat = 0, cols = 1
            let limit = min(n, max(1, Int((w + 22) / 177)))
            for c in 1...limit {
                let rows = CGFloat((n + c - 1) / c)
                let fit = min(410, (w + 22) / CGFloat(c) - 22, (h / rows - 40) * ratio)
                if fit >= best { best = fit; cols = c }
            }
            if best < 155 { cols = limit; best = min((w + 22) / CGFloat(cols) - 22, h * ratio) }
            count = cols
            width = max(1, min(410, best, 440 * ratio))
            height = width / ratio
            total = CGFloat((n + cols - 1) / cols) * (height + 40)
        }
    }

    private func grid(_ size: CGSize) -> some View {
        GeometryReader { geo in
            let list = filtered
            let n = list.count + (query.isEmpty ? 1 : 0)
            let fit = GridFit(geo.size, max(1, n), aspectRatio)
            ScrollViewReader { reader in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle()).onTapGesture { cancel() }
                            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("overview"))
                                .onChanged { v in
                                    let r = CGRect(origin: v.startLocation, size: v.translation).standardized
                                    box = r.offsetBy(dx: 0, dy: -headerHeight)
                                    selected = Set(list.filter { frames[$0.id]?.intersects(r) == true }.map(\.id))
                                }.onEnded { _ in box = nil })
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, tile in
                            let spot = location(i, n, fit, geo.size)
                            let place = location(adjusted(i, list), n, fit, geo.size)
                            let source = tile.origin ?? CGRect(x: geo.size.width / 2, y: geo.size.height / 2, width: 0, height: 0)
                            cell(tile, size: size)
                                .frame(width: fit.width, height: fit.height)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overview")) } action: { frames[tile.id] = $0 }
                                .offset(x: place.x - spot.x, y: place.y - spot.y)
                                .animation(Self.reorderSpring, value: over)
                                .scaleEffect(1 + (max(0.58, source.width / fit.width) - 1) * (1 - progress))
                                .position(x: spot.x * progress + source.midX * (1 - progress),
                                          y: spot.y * progress + (source.midY - headerHeight) * (1 - progress))
                                .id(tile.id)
                        }
                        if query.isEmpty {
                            Button { onAddCard?() } label: {
                                Image(systemName: "plus").font(.title).foregroundStyle(.secondary)
                                    .frame(width: fit.width, height: fit.height)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
                                    .contentShape(Rectangle())
                            }
                            .position(location(list.count, n, fit, geo.size)).help("新卡片").accessibilityLabel("新卡片")
                        } else if list.isEmpty {
                            FFEmptyStateView(systemImage: "magnifyingglass", title: "没有匹配的卡片", nextStep: "试试其他关键词").position(x: geo.size.width / 2, y: geo.size.height / 2)
                        }
                    }
                    .frame(width: geo.size.width, height: max(geo.size.height, fit.total))
                    .animation(Self.reorderSpring, value: list.map(\.id))
                }
                .onChange(of: cursor) { if let cursor { reader.scrollTo(cursor) } }
                .onChange(of: fit.count, initial: true) { columns = fit.count }
                .overlay(alignment: .topLeading) {
                    if let box { Rectangle().fill(tint.opacity(0.1)).border(tint).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY).allowsHitTesting(false) }
                }
            }
        }
    }

    private func location(_ i: Int, _ n: Int, _ fit: GridFit, _ size: CGSize) -> CGPoint {
        let row = i / fit.count
        let cols = min(fit.count, n - row * fit.count)
        return CGPoint(x: size.width / 2 + (CGFloat(i % fit.count) - CGFloat(cols - 1) / 2) * (fit.width + 22),
                       y: max(0, (size.height - fit.total) / 2) + 13 + fit.height / 2 + CGFloat(row) * (fit.height + 40))
    }

    private func adjusted(_ i: Int, _ list: [Tile]) -> Int {
        guard let a = list.firstIndex(where: { $0.id == drag }), let b = list.firstIndex(where: { $0.id == over }) else { return i }
        if i > a && i <= b { return i - 1 }
        if i < a && i >= b { return i + 1 }
        return i
    }
    private func paper(_ tile: Tile) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return GeometryReader { proxy in
            let scale = tile.snapshot == nil ? min(1, max(0.38, proxy.size.width / 540)) : 1
            VStack(alignment: .leading, spacing: 9) {
            if tile.snapshot == nil {
                Label(tile.title, systemImage: tile.kindIcon).font(.headline).lineLimit(1)
            }
            previewBody(tile)
        }
            .padding(tile.snapshot == nil ? 12 : 0)
            .frame(width: proxy.size.width / scale, height: proxy.size.height / scale, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .background(Color(nsColor: .controlBackgroundColor)).clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.58), .primary.opacity(0.09)], startPoint: .top, endPoint: .bottom)))
        .background(shape.fill(.secondary.opacity(0.28)).offset(y: 2))
        .shadow(color: .black.opacity(0.09), radius: 2, y: 2)
        .shadow(color: Color.black.opacity(tile.visible ? 0.13 : 0.09), radius: 13, y: 8)
    }

    private var focusBorder: (color: NSColor, width: CGFloat) {
        let dark = scheme == .dark
        let traits = FFCardOptics.Traits(isDark: dark, isFocused: true, isWindowActive: windowActive,
                                         increaseContrast: contrast == .increased,
                                         reduceTransparency: reduceTransparency, reduceMotion: reduceMotion)
        let ink = FFAccent.readableForeground(from: accentStore.color,
                                               for: NSAppearance(named: dark ? .darkAqua : .aqua))
        return FFCardOptics.border(traits, accent: ink)
    }

    private func cell(_ tile: Tile, size: CGSize) -> some View {
        let active = (cursor ?? tiles.first(where: \.isFocused)?.id) == tile.id
        let marked = selected.contains(tile.id)
        let hot = hovered == tile.id && drag == nil
        let pulling = drag == tile.id && !lifted
        let force = min(1, hypot(offset.width, offset.height) / FFCardLockPolicy.releaseDistance)
        let border = focusBorder
        let emphasized = active || marked
        let ink = emphasized ? Color(nsColor: border.color) : Color.primary.opacity(tile.visible ? 0.32 : 0.07)
        return paper(tile)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(ink, lineWidth: emphasized ? border.width : 1))
            .shadow(color: tint.opacity(windowActive && emphasized ? light(.focus) : (hot && windowActive ? light(.ambient) : 0)),
                    radius: FFDesignTokens.Light.radius)
            .overlay(alignment: .bottom) {
                if tile.snapshot != nil || (frames[tile.id]?.width ?? 0) < 227 {
                    Text(tile.title).font(.caption).lineLimit(1).truncationMode(.middle).offset(y: 19)
                }
            }
            .offset(x: pulling ? min(5, max(-5, offset.width / 18)) : 0,
                    y: pulling ? min(6, max(-6, offset.height / 18)) : (hot ? -4 : 0))
            .animation(.easeOut(duration: 0.15), value: hot)
            .contentShape(Rectangle())
            .gesture(cardDrag(tile, size))
            .overlay(alignment: .top) {
                if tile.isLocked {
                    Button { onToggleLock?(tile.id) } label: {
                        Image(systemName: "lock").font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))).frame(width: 38, height: 28)
                            .background(tint.gradient, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.4)))
                            .shadow(color: tint.opacity(light(pulling ? .interaction : .ambient)), radius: 6, y: 2)
                    }
                    .accessibilityLabel("解锁卡片")
                    .overlay {
                        if pulling, let start {
                            TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                                let held = max(0, clock.date.timeIntervalSince(start)) / FFCardLockPolicy.holdDuration
                                Capsule().inset(by: -2).trim(from: 0, to: min(force, CGFloat(held)))
                                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            }.allowsHitTesting(false)
                        }
                    }
                    .offset(y: -9).help("解锁，或按住至少 0.85 秒并拉开 96 点")
                        .transition(.move(edge: .top).combined(with: .scale).combined(with: .opacity))
                }
            }
            .overlay(alignment: .topTrailing) {
                if hot || marked || picking {
                    HStack(spacing: 6) {
                        if picking || marked {
                            Image(systemName: marked ? "checkmark.circle.fill" : "circle").fontWeight(.medium).foregroundStyle(tint)
                        } else {
                            if tile.canToggleLock && !tile.isLocked {
                                Button { onToggleLock?(tile.id) } label: { Image(systemName: "lock.open").fontWeight(.semibold) }
                                    .help("锁定到最左侧").accessibilityLabel("锁定到最左侧")
                            }
                            if tile.canClose {
                                Button { onClose?(tile.id) } label: { Image(systemName: "xmark").fontWeight(.semibold) }
                                    .help("关闭卡片").accessibilityLabel("关闭卡片")
                            }
                        }
                    }.padding(7).background(.regularMaterial, in: Capsule()).padding(6)
                }
            }
            .animation(Self.reorderSpring, value: tile.isLocked)
            .opacity(drag == tile.id && lifted ? 0.06 : 1)
            .onHover { if $0 { hovered = tile.id } else if hovered == tile.id { hovered = nil } }
            .help(tile.subtitle)
    }

    private func click(_ tile: Tile) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let a = filtered.firstIndex(where: { $0.id == selectionStart || (selectionStart == nil && $0.isFocused) }),
           let b = filtered.firstIndex(where: { $0.id == tile.id }) {
            selected.formUnion(filtered[min(a,b)...max(a,b)].map(\.id))
        } else if picking || flags.contains(.command) || !selected.isEmpty {
            if !selected.insert(tile.id).inserted { selected.remove(tile.id) }
            selectionStart = tile.id
        } else { onSelect?(tile.id) }
    }

    private func cardDrag(_ tile: Tile, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("overview"))
            .onChanged { v in
                if start == nil {
                    moved = false
                    let frame = frames[tile.id] ?? .zero
                    origin = CGPoint(x: frame.midX, y: frame.midY)
                    start = v.time
                    drag = tile.id
                    if tile.isLocked {
                        let token = v.time
                        DispatchQueue.main.asyncAfter(deadline: .now() + FFCardLockPolicy.holdDuration) {
                            if start == token && NSEvent.pressedMouseButtons & 1 != 0 { lift(tile, now: Date()) }
                        }
                    }
                }
                point = v.location
                offset = v.translation
                if hypot(offset.width, offset.height) >= 5 { moved = true }
                lift(tile, now: v.time)
                if lifted && (closeTarget(tile, at: point, travel: offset, size: size) || lockTarget(tile, at: point, travel: offset, size: size)) { over = nil }
            }.onEnded { v in
                defer { start = nil; drag = nil; lifted = false; offset = .zero; over = nil }
                guard lifted else {
                    if !moved && hypot(v.translation.width, v.translation.height) < 5 { click(tile) }
                    return
                }
                guard v.location.x >= 0, v.location.x <= size.width,
                      v.location.y >= 0, v.location.y <= size.height else { return }
                let current = tiles.first { $0.id == tile.id } ?? tile
                if closeTarget(current, at: v.location, travel: v.translation, size: size) {
                    onClose?(current.id)
                } else if lockTarget(current, at: v.location, travel: v.translation, size: size) {
                    onToggleLock?(tile.id)
                } else if let destination = dropGroup(v.location) {
                    if destination == plus { beginSave([tile.id]) }
                    else if let set = savedSets.first(where: { $0.id == destination }),
                            let entry = controller?.cardSetEntries(ids: [tile.id], includeThumbnails: true).first {
                        var copy = entry
                        copy.column = nil
                        copy.focused = false
                        FFSavedCardSetStore.shared.update(set.id, cards: set.cards + [copy], lockedCount: set.lockedCount)
                    }
                } else if let over, frames[over]?.contains(v.location) == true {
                    onReorder?(tile.id, over)
                }
            }
    }

    private func lift(_ tile: Tile, now: Date) {
        let distance = hypot(offset.width, offset.height)
        guard drag == tile.id else { return }
        if !lifted {
            guard let start, distance >= 5,
                  !tile.isLocked || FFCardLockPolicy.canRelease(held: now.timeIntervalSince(start), distance: distance) else { return }
            lifted = true
            if tile.isLocked {
                onToggleLock?(tile.id)
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        over = filtered.first { $0.id != tile.id && !$0.isLocked && frames[$0.id]?.contains(point) == true }?.id
    }

    private func dropGroup(_ p: CGPoint) -> UUID? {
        ([plus] + savedSets.map(\.id)).first { targets[$0]?.contains(p) == true }
    }

    private func edgeDepth(_ size: CGSize) -> CGFloat {
        min(112, size.height * 0.16)
    }

    private func closeTarget(_ tile: Tile, at location: CGPoint, travel: CGSize, size: CGSize) -> Bool {
        tile.canClose && !tile.isLocked && travel.height >= 18 &&
            (0...size.width).contains(location.x) && (size.height - edgeDepth(size)...size.height).contains(location.y)
            && dropGroup(location) == nil
    }

    private func lockTarget(_ tile: Tile, at location: CGPoint, travel: CGSize, size: CGSize) -> Bool {
        tile.canToggleLock && !tile.isLocked && travel.height <= -18 &&
            (0...size.width).contains(location.x) && (0...edgeDepth(size)).contains(location.y)
    }

    @ViewBuilder private func edgeFeedback(_ tile: Tile, size: CGSize) -> some View {
        let bottom = offset.height > 0
        let depth = edgeDepth(size)
        let radius = min(size.width * 0.48, depth * 1.85)
        let x = min(size.width - radius, max(radius, point.x))
        let distance = bottom ? size.height - point.y : point.y
        let preview = max(depth + 72, size.height * 0.36)
        let vertical = abs(offset.height)
        let horizontal = abs(offset.width)
        let directed = vertical > max(42, horizontal * 1.2)
        let approaching = distance < preview && vertical > horizontal * 0.75
        let color: Color = bottom ? .red : tint
        let active = bottom ? closeTarget(tile, at: point, travel: offset, size: size)
                            : lockTarget(tile, at: point, travel: offset, size: size)
        let message = bottom ? (active ? "松开关闭卡片" : "下移关闭卡片") : (active ? "松开锁定卡片" : "上移锁定卡片")
        if !tile.isLocked && (bottom ? tile.canClose : tile.canToggleLock) &&
            abs(offset.height) >= 18 && (0...size.width).contains(point.x) &&
            distance >= 0 && (active || approaching || directed) && dropGroup(point) == nil {
            ZStack(alignment: .topLeading) {
                Circle().fill(RadialGradient(colors: [color.opacity(light(.interaction)), color.opacity(light(.header)), .clear],
                                             center: .center, startRadius: 0, endRadius: radius))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(x: x, y: bottom ? size.height : 0)
                Label(message, systemImage: bottom ? "xmark.circle.fill" : "lock")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: bottom ? .systemRed : accentStore.color)))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(color, in: Capsule())
                    .position(x: x, y: bottom ? size.height - depth * 0.46 : depth * 0.46)
            }
            .frame(width: size.width, height: size.height).clipped()
            .opacity(active ? 1 : 0.56 + 0.26 * max(0, (preview - distance) / (preview - depth)))
            .animation(.easeOut(duration: 0.12), value: active)
        }
    }

    private func beginSave(_ ids: Set<UUID>) {
        clearSelection()
        tray = nil
        library = false
        selected = ids
        picking = true
        focus = .name
    }

    private var canSave: Bool {
        let name = FFSavedCardSetStore.normalizedName(draft)
        return !name.isEmpty && (!picking || !chosen.isEmpty) &&
            !savedSets.contains { $0.name == name && $0.id != rename } &&
            (rename != nil || savedSets.count < FFSavedCardSetStore.maxSets)
    }

    private func save() {
        guard canSave else { return }
        if let rename { onRenameSet?(rename, draft) }
        else if let duplicate { _ = FFSavedCardSetStore.shared.add(name: draft, cards: duplicate.cards, lockedCount: duplicate.lockedCount) }
        else { onSaveSet?(draft, chosen) }
        clearSelection()
    }

    @ViewBuilder private var footer: some View {
        if naming || !selected.isEmpty {
            HStack(spacing: 13) {
                if picking || !naming {
                    stack(count: chosen.count)
                    Text("\(chosen.count) 张")
                }
                if naming {
                    if picking {
                        Button(selected.count == tiles.count ? "取消全选" : "全选") {
                            selected = selected.count == tiles.count ? [] : Set(tiles.map(\.id))
                        }
                    }
                    TextField("卡组名称", text: $draft).focused($focus, equals: .name).frame(maxWidth: 165).onSubmit(save)
                    Button("保存", action: save).foregroundStyle(tint).disabled(!canSave)
                        .help("请输入不重复的名称，最多保存 20 组")
                } else {
                    Button("存组") { beginSave(selected) }
                    Button("移至新窗口") { moveSelected() }.disabled(!movable)
                    Button("关闭") { close(tiles.filter { selected.contains($0.id) }) }
                }
                Button("取消") { clearSelection() }
            }.padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.bottom, 17)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                FFCardPageHeader(iconName: "rectangle.stack", title: "常用卡组") {
                    FFCapsuleActionButton(large: true, title: "保存为卡组", systemImage: "plus.square.on.square", isProminent: true) {
                        beginSave(Set(tiles.filter(\.visible).map(\.id)))
                    }
                    Button("全部 \(savedSets.count)") { library.toggle(); tray = nil; libraryQuery = "" }
                        .padding(.horizontal, 11).padding(.vertical, 7).background(.primary.opacity(0.065), in: Capsule())
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 18) {
                        if let previous {
                            Button { controller?.openWorkspace(previous) } label: { groupLabel(previous) }
                                .contextMenu { Button("另存为常用卡组") { duplicate = previous; focus = .name } }
                            Divider().frame(height: 38)
                        }
                        ForEach(savedSets) { set in group(set) }
                        Button { beginSave(Set(tiles.filter(\.visible).map(\.id))) } label: {
                            Image(systemName: "plus").fontWeight(.medium).frame(width: 104, height: 69)
                                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.secondary.opacity(0.38), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(dropGroup(point) == plus && lifted ? tint : .clear))
                        }
                        .help("保存常用卡组").accessibilityLabel("保存常用卡组")
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overview")) } action: { targets[plus] = $0 }
                    }.padding(7)
                }.scrollDisabled(groupMoving).scrollIndicators(.hidden).frame(height: 121)
            }.padding(.horizontal, 48).padding(.bottom, 6)
        }
    }

    private var movable: Bool {
        !chosen.isEmpty && chosen.count < tiles.count && tiles.filter { selected.contains($0.id) }.allSatisfy {
            $0.canClose && $0.isReorderable && $0.entry?.kind == "folder"
        }
    }

    private func moveSelected() {
        guard movable, let controller else { return }
        let set = FFSavedCardSet(name: "", cards: controller.cardSetEntries(ids: chosen))
        guard set.cards.count == chosen.count, controller.openWorkspace(set, destination: .newWindow) != nil else { return }
        close(tiles.filter { selected.contains($0.id) })
    }

    // 正面水平，背卡各向一侧轻偏；两种尺寸共用同一组角度和比例。
    private struct StackLayer: ViewModifier {
        let index: Int
        let width: CGFloat

        func body(content: Content) -> some View {
            let side: CGFloat = index == 0 ? 0 : (index == 1 ? -1 : 1)
            return content
                .scaleEffect(1 - CGFloat(index) * 0.018)
                .rotationEffect(.degrees(Double(side) * 3))
                .offset(x: side * width * 0.026, y: -CGFloat(index) * width * 0.042)
        }
    }

    private func stack(count: Int) -> some View {
        ZStack {
            ForEach((0..<min(3, count)).reversed(), id: \.self) { i in
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.primary.opacity(0.13)))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    .frame(width: 37, height: 32)
                    .modifier(StackLayer(index: i, width: 37))
            }
            Text("\(count)").font(.caption.bold()).foregroundStyle(.secondary)
        }.frame(width: 37, height: 32).padding(.top, 8)
    }

    // 同一次总览中，重复目录及展开、回叠动画共享一份预览数据。
    @MainActor private final class PreviewRows {
        typealias Row = FFCardSnapshotCache.ColdEntry
        private var jobs: [String: Task<[Row], Never>] = [:]

        func load(_ path: String) async -> [Row] {
            if let job = jobs[path] { return await job.value }
            let job = Task.detached(priority: .utility) {
                FFCardSnapshotCache.readEntries(atPath: path, limit: 7)
            }
            jobs[path] = job
            return await job.value
        }
    }

    @State private var previewRows = PreviewRows()

    private func miniCard(_ entry: FFSavedCardSet.Entry) -> some View {
        SavedPreview(entry: entry, source: previewRows)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
    }

    private struct SavedPreview: View {
        let entry: FFSavedCardSet.Entry
        let source: PreviewRows
        @State private var rows: [FFCardSnapshotCache.ColdEntry] = []

        var body: some View {
            let folder = entry.kind == "folder"
            let tool = FFToolTabID(rawValue: entry.toolID ?? entry.kind)
            let symbol = folder ? "folder.fill" : (tool?.symbolName ?? (entry.kind == "search" ? "magnifyingglass" : "rectangle"))
            PreviewFace(title: entry.label, symbol: symbol, folder: folder, rows: rows)
                .task(id: folder ? entry.path : "") {
                    rows = []
                    guard folder, !entry.path.isEmpty else { return }
                    let result = await source.load(entry.path)
                    if !Task.isCancelled { rows = result }
                }
        }
    }

    // 固定逻辑画布，按目标宽度整体缩放，避免历史窗口栏数改变预览字号。
    private struct PreviewFace: View {
        let title: String
        let symbol: String
        let folder: Bool
        let rows: [FFCardSnapshotCache.ColdEntry]

        var body: some View {
            GeometryReader { geo in
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: symbol).fontWeight(.medium).frame(width: 19).foregroundStyle(Color.accentColor)
                        Text(title).truncationMode(.middle)
                        Spacer(minLength: 20)
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(.primary.opacity(0.035))
                    Rectangle().fill(.primary.opacity(0.10)).frame(height: 1)
                    if folder && !rows.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.prefix(7).enumerated()), id: \.offset) { _, row in
                                HStack(spacing: 7) {
                                    Image(systemName: row.isDirectory ? "folder.fill" : "doc").fontWeight(.semibold)
                                        .foregroundStyle(row.isDirectory ? Color.accentColor : Color.secondary)
                                        .frame(width: 15)
                                    Text(row.name).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    if !row.isDirectory {
                                        Text(row.sizeText).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 20)
                            }
                        }.padding(.top, 4)
                        Spacer(minLength: 0)
                    } else {
                        Image(systemName: symbol).font(.system(size: 44, weight: .regular))
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .lineLimit(1)
                .frame(width: 280, height: 188, alignment: .top)
                .scaleEffect(geo.size.width / 280, anchor: .topLeading)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipped()
        }
    }

    private func groupLabel(_ set: FFSavedCardSet, inLibrary: Bool = false) -> some View {
        let open = tray == set.id
        let border = focusBorder
        return VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: border.color), lineWidth: border.width)
                    .frame(width: 104, height: 69)
                    .shadow(color: tint.opacity(windowActive ? light(.focus) : 0), radius: FFDesignTokens.Light.radius)
                    .opacity(open ? 1 : 0)
                    .anchorPreference(key: FlightFrames.self, value: .bounds) { open ? [-1: $0] : [:] }
                if !open {
                    ForEach((0..<min(3, set.cards.count)).reversed(), id: \.self) { i in
                            miniCard(set.cards[i])
                            .frame(width: 104, height: 69)
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.6)))
                            .modifier(StackLayer(index: i, width: 104))
                            .opacity(1 - Double(i) * 0.10)
                            .transition(.identity)
                    }
                }
            }.frame(width: 118, height: 69).padding(.top, 15)
            Text(set.name).font(.system(size: 12, weight: open ? .semibold : .regular)).lineLimit(1)
        }.frame(width: 124, height: 112)
            .background(lifted && dropGroup(point) == set.id ? tint.opacity(light(.interaction)) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
    }

    private func group(_ set: FFSavedCardSet, inLibrary: Bool = false) -> some View {
        Button { library = false; changeGroup(set.id) } label: { groupLabel(set, inLibrary: inLibrary) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overview")) } action: { if !inLibrary { targets[set.id] = $0 } }
            .draggable(set.id.uuidString)
            .dropDestination(for: String.self) { strings, _ in
                guard let token = strings.first, let id = UUID(uuidString: token) else { return false }
                FFSavedCardSetStore.shared.move(id, before: set.id)
                return true
            }
            .contextMenu {
                Button("更新为当前工作区") { deleting = false; confirm = set }
                Button("编辑卡组内容") { editing = set; library = false; tray = nil }
                Button("重命名") { rename = set.id; draft = set.name; library = false; tray = nil; focus = .name }
                Button("复制卡组") { duplicate = set; draft = set.name + " 副本"; library = false; tray = nil; focus = .name }
                Divider()
                Button("删除卡组", role: .destructive) { deleting = true; confirm = set }
            }
    }

    private func differences(_ set: FFSavedCardSet) -> String {
        var old = set.cards
        var added = [String]()
        for tile in tiles {
            guard let entry = tile.entry else { continue }
            if let i = old.firstIndex(where: { $0.matches(entry) }) { old.remove(at: i) }
            else { added.append(tile.title) }
        }
        return "新增 \(added.count) 张  " + added.joined(separator: "、") + "\n移除 \(old.count) 张  " + old.map(\.label).joined(separator: "、") + "\n同时更新顺序、布局和浏览状态。"
    }

    private var allSets: some View {
        let found = savedSets.filter { libraryQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(libraryQuery) }
        return VStack {
            HStack {
                TextField("搜索卡组", text: $libraryQuery).focused($focus, equals: .library)
                Button(sorted ? "手动顺序" : "按名称排序") { sorted.toggle() }
                Button("收起") { cancel() }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 126))]) {
                    ForEach(sorted ? found.sorted { $0.name < $1.name } : found) { set in group(set, inLibrary: true) }
                }
            }.frame(maxHeight: 210)
        }.padding(16).frame(maxWidth: 600).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).padding(.horizontal)
    }

    private func editor(_ set: FFSavedCardSet) -> some View {
        VStack {
            HStack {
                Text(set.name).bold()
                Spacer()
                Button("取消") { editing = nil }
                Button("保存") {
                    FFSavedCardSetStore.shared.update(set.id, cards: set.cards, lockedCount: set.lockedCount)
                    editing = nil
                }.foregroundStyle(tint)
            }
            ScrollView {
                ForEach(set.cards.indices, id: \.self) { i in
                    HStack {
                        Text(set.cards[i].label).lineLimit(1)
                        Spacer()
                        Button("上移") { editing?.cards.swapAt(i, i - 1) }.disabled(i == 0 || i == set.lockedCount)
                        Button("移除") {
                            if i < set.lockedCount { editing?.lockedCount -= 1 }
                            editing?.cards.remove(at: i)
                        }.disabled(set.cards.count == 1)
                    }.padding(6)
                }
            }.frame(maxHeight: 190)
        }.padding(16).frame(maxWidth: 480).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // 轨迹在总览坐标系中绘制，不受底部和托盘两个滚动视图的裁剪影响。
    private struct FlightFrames: PreferenceKey {
        static var defaultValue: [Int: Anchor<CGRect>] { [:] }
        static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, next in next })
        }
    }

    private func changeGroup(_ requested: UUID?) {
        let wasOpen = tray != nil
        if wasOpen && folding {
            nextGroup = requested == tray ? nil : requested
            if requested != tray { return }
        }
        let closing = wasOpen && !folding
        if closing {
            nextGroup = requested == tray ? nil : requested
        } else if !wasOpen {
            guard let requested else { return }
            tray = requested
            unfold = 0
        }
        let token = UUID()
        motionID = token
        folding = closing
        groupMoving = true
        let duration = reduceMotion ? 0.14 : (closing ? 0.36 : 0.44)
        // 先挂载托盘并测量真实槽位，再启动同一条可逆时间线。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
            guard motionID == token, tray != nil else { return }
            withAnimation(.linear(duration: duration), completionCriteria: .logicallyComplete) {
                unfold = closing ? 0 : 1
            } completion: {
                guard motionID == token, tray != nil else { return }
                groupMoving = false
                folding = false
                if closing {
                    let queued = nextGroup
                    nextGroup = nil
                    tray = nil
                    if let queued {
                        DispatchQueue.main.async {
                            if motionID == token && tray == nil { changeGroup(queued) }
                        }
                    }
                }
            }
        }
    }

    private func flights(_ set: FFSavedCardSet, anchors: [Int: Anchor<CGRect>], in proxy: GeometryProxy) -> some View {
        let source = anchors[-1].map { proxy[$0] } ?? targets[set.id] ?? .zero
        let strip = anchors[-2].map { proxy[$0] } ?? .zero
        let visible = set.cards.indices.filter { i in
            guard let anchor = anchors[i] else { return false }
            let rect = proxy[anchor]
            return rect.width > 0 && rect.height > 0 && rect.intersects(strip)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(visible.enumerated()), id: \.element) { rank, i in
                if let anchor = anchors[i] {
                    miniCard(set.cards[i])
                        .modifier(CardFlight(source: source, target: proxy[anchor], strip: strip,
                                             rank: rank, total: visible.count, time: unfold))
                        .zIndex(Double(visible.count - rank))
                }
            }
        }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
    }

    private struct CardFlight: AnimatableModifier {
        let source: CGRect
        let target: CGRect
        let strip: CGRect
        let rank: Int
        let total: Int
        var time: CGFloat
        var animatableData: CGFloat {
            get { time }
            set { time = newValue }
        }

        func body(content: Content) -> some View {
            let layer = min(rank, 2)
            let side: CGFloat = layer == 0 ? 0 : (layer == 1 ? -1 : 1)
            let step = min(0.065, 0.32 / CGFloat(max(1, total - 1)))
            let duration = 1 - step * CGFloat(max(0, total - 1))
            let t = min(1, max(0, (time - CGFloat(rank) * step) / duration))
            let ease = t * t * (3 - 2 * t)
            let lift = 4 * t * (1 - t)
            let x0 = source.midX + side * source.width * 0.026
            let y0 = source.midY - CGFloat(layer) * source.width * 0.042
            let dx = target.midX - x0
            let width = source.width * (1 - CGFloat(layer) * 0.018)
            let height = source.height * (1 - CGFloat(layer) * 0.018)
            let x = x0 + dx * ease
            let y = y0 + (target.midY - y0) * ease - lift * min(54, 26 + abs(dx) * 0.06)
            let tilt = Double(side) * 3 * (1 - ease) + Double(max(-3, min(3, dx / 160))) * Double(lift)
            let trim = max(0, (ease - 0.75) * 4)
            return content
                .frame(width: target.width, height: target.height)
                .mask(Rectangle().padding(.leading, max(0, strip.minX - target.minX) * trim)
                                  .padding(.trailing, max(0, target.maxX - strip.maxX) * trim))
                .shadow(color: .black.opacity(0.15 * lift), radius: 10 * lift, y: 7 * lift)
                .scaleEffect(x: width / target.width * (1 - ease) + ease,
                             y: height / target.height * (1 - ease) + ease)
                .rotationEffect(.degrees(tilt))
                .opacity(rank < 3 ? 1 - Double(layer) * 0.1 * (1 - ease) : min(1, t * 6))
                .position(x: x, y: y)
        }
    }

    private func expanded(_ set: FFSavedCardSet, available: CGFloat) -> some View {
        let count = CGFloat(max(1, set.cards.count))
        let maximum: CGFloat = compactHeight ? 104 : 140
        let minimum: CGFloat = compactHeight ? 88 : 114
        let width = max(1, min(available - 40, max(470, 42 + count * maximum + (count - 1) * 10)))
        let cardWidth = max(minimum, min(maximum, floor((width - 42 - (count - 1) * 10) / count)))
        let source = targets[set.id]?.midX ?? 100
        let center = min(available - width / 2 - 16, max(width / 2 + 16, source))
        let tip = min(width / 2 - 24, max(24 - width / 2, source - center))
        return VStack(spacing: compactHeight ? 6 : 14) {
            HStack(spacing: 8) {
                Text(set.name).bold().lineLimit(1).truncationMode(.middle).help(set.name)
                Spacer(minLength: 0)
                Button("新窗口打开") { controller?.openWorkspace(set, destination: .newWindow) }.buttonStyle(.bordered)
                Button("追加卡组") { controller?.openWorkspace(set, destination: .append) }.buttonStyle(.bordered)
                Button("替换当前") { controller?.openWorkspace(set) }.buttonStyle(.borderedProminent).tint(tint)
            }.controlSize(compactHeight ? .small : .regular).buttonBorderShape(.capsule).lineLimit(1)
            MemberStrip(count: set.cards.count, itemWidth: cardWidth, showsScrollBar: count * (cardWidth + 10) - 2 > width - 34 + 0.5, moving: groupMoving || memberIndex != nil) {
                ForEach(set.cards.indices, id: \.self) { i in
                    entryButton(set.cards[i], index: i, width: cardWidth)
                }
            }.anchorPreference(key: FlightFrames.self, value: .bounds) { [-2: $0] }
        }.padding(.horizontal, 17).padding(.vertical, compactHeight ? 9 : 17).frame(width: width)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.36)))
            .overlay(alignment: .bottom) {
                Image(systemName: "arrowtriangle.down.fill").foregroundStyle(.primary.opacity(0.36))
                    .font(.system(size: 10)).offset(x: tip, y: 13)
            }
            .shadow(color: .black.opacity(0.12), radius: 14, y: 7)
            .padding(.bottom, 9)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overview")) } action: { trayRect = $0 }
            .offset(x: center - available / 2)
            .id(set.id)
            .opacity(unfold)
            .animation(.easeOut(duration: reduceMotion ? 0.14 : (folding ? 0.22 : 0.18)), value: unfold)
            .allowsHitTesting(!groupMoving)
            .transition(.identity)
    }

    // macOS 的系统滚动条可被用户设置为自动隐藏，溢出时保留一条可拖动的轨道。
    private struct MemberStrip<Content: View>: View {
        let count: Int
        let itemWidth: CGFloat
        let showsScrollBar: Bool
        let moving: Bool
        @ViewBuilder var content: () -> Content
        @State private var position = ScrollPosition(x: 0)
        @State private var offset: CGFloat = 0
        @State private var dragStart: CGFloat?

        var body: some View {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let total = max(1, CGFloat(count) * (itemWidth + 10) - 2)
                let overflow = total - width
                VStack(spacing: 6) {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) { content() }.padding(4)
                    }
                    .scrollIndicators(.never, axes: .horizontal)
                    .scrollDisabled(moving)
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in offset = x }
                    if overflow > 0.5 {
                        let thumb = min(width, max(32, width * width / total))
                        let travel = max(1, width - thumb)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.09)).frame(height: 5)
                            Capsule().fill(.primary.opacity(0.42)).frame(width: thumb, height: 6)
                                .offset(x: travel * min(1, max(0, offset / overflow)))
                        }
                        .frame(height: 14).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                            let left = travel * offset / overflow
                            if dragStart == nil {
                                dragStart = (left...left + thumb).contains(value.startLocation.x)
                                    ? left : value.startLocation.x - thumb / 2
                            }
                            let x = (dragStart ?? left) + value.translation.width
                            position.scrollTo(x: overflow * min(1, max(0, x / travel)))
                        }.onEnded { _ in dragStart = nil })
                        .accessibilityLabel("横向滚动卡组")
                    }
                }
            }
            .frame(height: itemWidth * 0.67 + 35 + (showsScrollBar ? 20 : 0))
        }
    }

    private func entryButton(_ entry: FFSavedCardSet.Entry, index: Int, width: CGFloat) -> some View {
        let existing = tiles.first { $0.entry?.matches(entry) == true }
        return VStack(spacing: 7) {
            miniCard(entry)
                .frame(width: width, height: width * 0.67)
                .anchorPreference(key: FlightFrames.self, value: .bounds) { [index: $0] }
                .overlay(alignment: .topTrailing) {
                    if existing != nil { Circle().fill(tint).frame(width: 7, height: 7).padding(6) }
                }
                .opacity(groupMoving && !reduceMotion ? 0 : 1)
            Text(existing?.title ?? entry.label).lineLimit(1).font(.caption)
                .opacity(unfold)
                .animation(.easeOut(duration: 0.12).delay(folding || reduceMotion ? 0 : 0.24), value: unfold)
        }.frame(width: width).contentShape(Rectangle())
            .opacity(memberIndex == index && memberAction(at: memberPoint) == .remove ? 0.36 : 1)
            .accessibilityHint("向上拖出托盘添加到工作区，向下拖出托盘从卡组移除")
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("overview"))
                .onChanged { value in
                    guard !memberCancelled, !groupMoving else { return }
                    if memberIndex == nil && abs(value.translation.height) < 6 { return }
                    memberIndex = index
                    memberPoint = value.location
                }
                .onEnded { value in
                    defer { memberIndex = nil; memberCancelled = false }
                    guard !memberCancelled, memberIndex == index, let set = currentSet,
                          set.cards.indices.contains(index), set.cards[index] == entry else { return }
                    switch memberAction(at: value.location) {
                    case .add: appendMember(entry)
                    case .remove: removeMember(index, from: set)
                    case .none: break
                    }
                })
            .contextMenu {
                Button("添加到当前工作区") { appendMember(entry) }
                Button("从卡组移除", role: .destructive) {
                    if let set = currentSet { removeMember(index, from: set) }
                }
            }
    }

    private enum MemberAction { case add, remove, none }

    private func memberAction(at p: CGPoint) -> MemberAction {
        guard !trayRect.isEmpty, CGRect(origin: .zero, size: overviewSize).contains(p) else { return .none }
        if p.y < trayRect.minY { return .add }
        if p.y > trayRect.maxY { return .remove }
        return .none
    }

    private func memberFeedback(_ entry: FFSavedCardSet.Entry, size: CGSize) -> some View {
        let action = memberAction(at: memberPoint)
        let label = action == .add ? "松开添加到工作区" : (action == .remove ? "松开从卡组移除" : "上拖添加 · 下拖移除")
        let shade: Color = action == .remove ? .red : (action == .add ? tint : .secondary)
        return VStack(spacing: 7) {
            miniCard(entry).frame(width: 130, height: 87)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(shade, lineWidth: 1.5))
                .shadow(color: shade.opacity(light(.interaction)), radius: 10, y: 4)
            Label(label, systemImage: action == .remove ? "trash" : (action == .add ? "plus" : "arrow.up.arrow.down"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: NSColor(shade))))
                .padding(.horizontal, 11).padding(.vertical, 6).background(shade, in: Capsule())
        }
        .position(x: min(size.width - 92, max(92, memberPoint.x)),
                  y: min(size.height - 70, max(70, memberPoint.y)))
    }

    private func appendMember(_ entry: FFSavedCardSet.Entry) {
        guard let id = controller?.openWorkspace(.init(name: "", cards: [entry]), destination: .append) else { return }
        query = ""
        cursor = id
        focus = .grid
        controller?.flashTransientHint("已添加到工作区，原卡保留在卡组中")
    }

    private func removeMember(_ index: Int, from set: FFSavedCardSet) {
        let store = FFSavedCardSetStore.shared
        guard store.set(set.id) == set, set.cards.indices.contains(index) else { return }
        if set.cards.count == 1 {
            deleting = true
            confirm = set
            return
        }
        var cards = set.cards
        let removed = cards.remove(at: index)
        if let column = removed.column {
            for i in cards.indices where (cards[i].column ?? -1) > column { cards[i].column = (cards[i].column ?? 1) - 1 }
        }
        if removed.focused == true { cards[0].focused = true }
        let locks = max(0, set.lockedCount - (index < set.lockedCount ? 1 : 0))
        if !store.update(set.id, cards: cards, lockedCount: locks) {
            controller?.flashTransientHint("移除失败，原卡组已保留")
        }
    }

    @ViewBuilder
    private func previewBody(_ tile: Tile) -> some View {
        if let snapshot = tile.snapshot {
            Image(nsImage: snapshot)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityIdentifier("overview-tile-snapshot-\(tile.title)")
        } else if tile.previewRows.isEmpty {
            toolMiniPreview(tile)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 1)
                    .padding(.bottom, 2)
                ForEach(tile.previewRows.prefix(Self.maxPreviewRows)) { row in
                    miniRow(row)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// 冷工具卡的结构化微缩预览：强调色圆底图标 + 副标题 + 两条功能摘要胶囊。
    private func toolMiniPreview(_ tile: Tile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: tile.kindIcon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(nsColor: accentStore.color))
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(Color(nsColor: accentStore.color).opacity(0.14))
                )
            Text(tile.subtitle.isEmpty ? tile.title : tile.subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(Self.toolSummaryCapsules(for: tile).enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("overview-tile-toolmini-\(tile.title)")
    }

    /// 工具卡的两条功能摘要（按 kindIcon 归类，未知类型给中性文案）。
    static func toolSummaryCapsules(for tile: Tile) -> [String] {
        switch tile.kindIcon {
        case "gearshape":
            return ["外观 / 通用", "快捷键与隐私"]
        // Plan 10C-R3 · A4：新旧两个符号名都认（历史卡片快照里可能仍存旧名，
        // 只认新名会让已保存的总览磁贴回落成通用占位图）。
        case "puzzlepiece.extension", "square.3.layers.3d":
            // P0-7（2026-12-03）：插件中心只管「内置与扩展」，不再叫「插件市场」——
            // 本轮没有商店、没有下载安装，写「市场」会让用户去找一个不存在的入口。
            return ["内置与扩展", "启用与配置"]
        case "arrow.left.arrow.right":
            return ["双向同步", "冲突预览"]
        case "doc.text.magnifyingglass":
            return ["重复扫描", "批量清理"]
        case "tag":
            return ["标签管理", "批量打标"]
        case "sparkles":
            return ["快速上手", "最近使用"]
        default:
            return ["工具卡片", "点开使用"]
        }
    }

    /// 单行条目：类型图标 + 文件名（截断）+ 右侧等宽元信息（设计系统 `.expose-mini-row`）。
    private func miniRow(_ row: PreviewRow) -> some View {
        HStack(spacing: 5) {
            Image(systemName: row.iconName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(row.isDirectory ? Color(nsColor: accentStore.color) : .secondary)
                .frame(width: 12)
            Text(row.name)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if !row.trailingMeta.isEmpty {
                Text(row.trailingMeta)
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(height: 15)
    }
}

/// 总览浮层的**原地刷新宿主**（10C-R2 · 2.1 附带）。
///
/// 为什么需要这一层：静态扫描第 14 项禁止 hosting.rootView 赋值这种「整树重灌代替
/// 状态更新」的刷新姿势，而 AppKit 侧改 tiles / savedSets 时又必须让 SwiftUI 重算。
/// 这个极薄的 View 订阅 `FFCardOverviewModel`，在 body 里把最新数据拼进一份
/// `FFCardOverviewSwiftUIView` 副本 —— diff 由 SwiftUI 自己的 body 触发，
/// 宿主持有的 `NSHostingView` 只被创建一次、此后不再重灌。
struct FFCardOverviewRefreshHost: View {
    @ObservedObject var model: FFCardOverviewModel
    /// 等比缩略卡的宽高比（与主窗当前单卡比例同源）。
    let aspectRatio: CGFloat
    /// 基座视图：带着回调与过渡对象的原值，数据部分每次用模型的最新值覆盖。
    let base: FFCardOverviewSwiftUIView

    var body: some View {
        var view = base
        view.tiles = model.tiles
        view.savedSets = model.savedSets
        view.aspectRatio = model.ratio ?? aspectRatio
        return view
    }
}
