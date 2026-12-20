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

    /// Wave 3 · W3-3.2（SSOT Exposé 终稿）：**卡片级纵向手势**的两条阈值。
    ///
    /// 与上面「进出总览」那套是两回事：那套判的是浮层本身的进出；
    /// 这套判的是用户在**某一张卡片上**上下拖，语义为：
    ///   · 上滑超阈值 → 关闭这张卡（入最近关闭栈，供 ⌘⇧T 恢复）；
    ///   · 下滑超阈值 → 切换这张卡的锁定（单栏禁止）。
    ///
    /// 阈值 48pt 与「已锁定卡拖过 48pt 自动解锁」共用同一个常量 ——
    /// 它们本来就是同一个手势家族的同一个手感刻度，分两处写必然漂移。
    static let cardSwipeDistance: CGFloat = 48
    /// 已锁定卡片拖拽位移超过它 → 自动解锁并允许继续拖排 / 关闭。
    static var autoUnlockDistance: CGFloat { cardSwipeDistance }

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
    var onSaveSet: ((String, [UUID]) -> Bool)?
    /// N05：一键恢复某个卡组。
    var onApplySet: ((UUID) -> Void)?
    var onRenameSet: ((UUID, String) -> Bool)?
    var onUpdateSet: ((UUID) -> Bool)?
    var onDeleteSet: ((UUID) -> Bool)?

    @State private var query: String = ""
    @State private var hoveredID: UUID?
    @State private var draggingID: UUID?
    @State private var dropTargetID: UUID?
    // N05：收藏卡组勾选模式与命名条。
    @State private var isPickingSet = false
    @State private var pickedIDs: Set<UUID> = []
    @State private var setDraftName = ""
    @State private var saveFailed = false
    @State private var renamingSetID: UUID?
    @State private var renamingDraft = ""
    @State private var isCleaningMode = false
    @State private var cleanedIDs: Set<UUID> = []
    @State private var isAddCardHovered = false
    @State private var hoveredControlKey: String?
    @State private var availableGridWidth: CGFloat = 0
    /// P02-1（2026-12-03）：命名输入框曾用 `.plain` 无底无描边，在 `.ultraThinMaterial`
    /// 浮层上完全隐身（用户看不出这里能打字）。这里用显式聚焦状态 + 可见输入框外壳。
    @FocusState private var namingFieldFocused: Bool

    /// 过滤语义的唯一实现（Plan 10A · T6：AppKit 总览退役后，搜索过滤必须仍可被断言）。
    /// 标题命中或副标题命中即保留；大小写不敏感。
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

    private var filtered: [Tile] { Self.filteredTiles(tiles, query: query) }

    /// 等比缩略卡高度：按当前网格实际可用宽度算真实列宽，再依卡片宽高比反推。
    private var tileHeight: CGFloat {
        let clampedAspect = max(Self.minAspect, min(Self.maxAspect, aspectRatio))
        guard availableGridWidth > Self.minTileWidth else {
            return (Self.minTileWidth / clampedAspect).rounded()
        }
        let usable = max(Self.minTileWidth, availableGridWidth - 8)
        let cols = max(1, Int((usable + Self.gridGap) / (Self.minTileWidth + Self.gridGap)))
        let colW = min(340, max(Self.minTileWidth,
                                (usable - CGFloat(cols - 1) * Self.gridGap) / CGFloat(cols)))
        return (colW / clampedAspect).rounded()
    }

    private var closableTiles: [Tile] { tiles.filter(\.canClose) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if saveFailed { Text("未保存：请检查卡组文件及写入权限，原配置已保留。").foregroundStyle(.red) }
            if !savedSets.isEmpty { savedSetBar }
            if isPickingSet || renamingSetID != nil { namingBar }
            if isCleaningMode { cleaningBar }
            GeometryReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Self.gridColumns, spacing: Self.gridGap) {
                        ForEach(filtered) { tile in
                            tileView(tile)
                                .transition(.asymmetric(
                                    insertion: .scale(scale: 0.94).combined(with: .opacity),
                                    removal: .opacity))
                        }
                        // Wave 3 · W3-3.2（SSOT Exposé 终稿）：网格尾部固定一枚
                        // **虚线描边的「+ 新建卡片」占位卡**。
                        //
                        // 为什么必须有：总览是用户「看全部卡片」的地方，也是唯一能一眼
                        // 看清「还剩多少空间」的地方。没有这枚占位，想新建还得退出去点顶栏
                        // `+`；有它在，新建动作就落在用户此刻正在看的位置上。
                        // 它不参与拖排（`filtered` 之外的独立元素），也不会被批量清理选中。
                        addCardPlaceholder
                            .transition(.opacity)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                    // 2.3：卡片弹簧拖拽重排的落位节奏。
                    // 旧实现松手后磁贴是「瞬移」到新格子，读不出「它被挪到了哪儿」；
                    // 这里让所有磁贴共享同一条 spring，任一磁贴换位时整排一起弹到位。
                    .animation(Self.reorderSpring, value: tiles.map(\.id))
                }
                .onAppear { availableGridWidth = proxy.size.width }
                .onChange(of: proxy.size.width) { _, newWidth in
                    availableGridWidth = newWidth
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // 2.1：出现 / 消失的缩放 + 淡入淡出（0.86 → 1.0，spring 0.34/0.82）。
        .scaleEffect(transition.shown ? FFCardOverviewTransition.settleScale
                                     : FFCardOverviewTransition.enterScale)
        .opacity(transition.shown ? 1 : 0)
        .animation(FFCardOverviewTransition.spring, value: transition.shown)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("全部卡片（\(tiles.count)）")
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 6) {
                // Plan 10B-Fix · T4：12pt 属 ≤13pt 小图标档 → .semibold。
                Image(systemName: "magnifyingglass")
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                TextField("筛选卡片", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .frame(width: 200)
            Spacer(minLength: 8)
            Button {
                toggleCleaningMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isCleaningMode ? "checkmark.circle.fill" : "trash")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isCleaningMode ? "完成清理" : "批量清理")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(isCleaningMode ? Color.red : Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isCleaningMode ? Color.red.opacity(0.14) : Color.primary.opacity(0.06))
                )
            }
            .buttonStyle(.plain)
            .disabled(closableTiles.isEmpty && !isCleaningMode)
            .opacity(closableTiles.isEmpty && !isCleaningMode ? 0.4 : 1)
            .help("多选未锁定的卡片一次关闭")
            .accessibilityLabel("批量清理")
            Button {
                togglePickingMode()
            } label: {
                HStack(spacing: 4) {
                    // Plan 10B-Fix · T4：≤13pt 图标走 .semibold（与全仓图标线宽契约一致）；
                    // 文字仍是 .medium —— 只加粗图标，不把整行正文一起加重。
                    Image(systemName: isPickingSet ? "star.fill" : "star")
                        .font(.system(size: 11, weight: .semibold))
                    Text(isPickingSet ? "取消收藏" : "收藏卡组")
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(isPickingSet ? 0.12 : 0.06))
                )
            }
            .buttonStyle(.plain)
            .help("把当前选中的卡片存成常用卡组")
            .accessibilityLabel("收藏卡组")
            Button {
                onDismiss?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help("关闭总览（Esc）")
            .accessibilityLabel("关闭总览")
        }
        .padding(.bottom, 10)
    }

    /// N05：常驻「常用卡组」条 —— 点一下就把整组卡片恢复出来。
    ///
    /// Plan 10A · T6：**不横向滚**（全仓铁笼第 11 项）。旧实现用
    /// `ScrollView(.horizontal)` 铺一排胶囊，卡组一多右侧就被裁、滚动条又被藏起来，
    /// 用户看不到第 4 组之后的任何卡组。现在按可用宽度自动折行：全都在场、都在可点范围内。
    ///
    /// 10C-R2 · 2.4：每组从「一枚胶囊」升级为**层叠卡片组**——三层错位叠卡
    /// （每层 ±4pt / 缩放 / 淡出），一眼读得出「这是一摞可整组恢复的卡」，
    /// 而不是又一个筛选标签。层数、错位与缩放在 `FFSavedSetStackVisual` 统一持有。
    private var savedSetBar: some View {
        FFWrapLayout(spacing: 10) {
            HStack(spacing: 6) {
                Text("常用卡组")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, FFSavedSetStackVisual.layerOffsetY * 2)
            }
            ForEach(savedSets) { set in
                    Button {
                        onApplySet?(set.id)
                    } label: {
                        stackedSetLabel(set)
                    }
                    .buttonStyle(.plain)
                    .help("恢复「\(set.name)」这一组卡片")
                    .accessibilityIdentifier("overview-savedset-\(set.name)")
                    .accessibilityLabel("恢复常用卡组 \(set.name)")
                    // 叠卡视觉会把真实按钮顶起来，容器高度要多留出叠层的那一段，
                    // 否则下一行磁贴会压在最上面那层卡的边上。
                    .padding(.top, FFSavedSetStackVisual.layerOffsetY * CGFloat(FFSavedSetStackVisual.layerCount - 1))
                    .contextMenu {
                        Button("重命名…") {
                            renamingSetID = set.id
                            renamingDraft = set.name
                        }
                        Button("用当前卡片覆盖更新") { saveFailed = onUpdateSet?(set.id) != true }
                        Divider()
                        Button("删除") { saveFailed = onDeleteSet?(set.id) != true }
                    }
            }
        }
        .padding(.bottom, 10)
    }

    /// 2.4：一摞层叠卡（顶层承载真实内容，底层通过 `.background` 自动匹配真实尺寸）。
    private func stackedSetLabel(_ set: FFSavedCardSet) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack(spacing: 4) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 10, weight: .semibold))
            Text(set.name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Text(set.summary)
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            shape.fill(Color(nsColor: FFDesign.settingsSurface))
        )
        .overlay(
            shape.strokeBorder(Color.secondary.opacity(0.30), lineWidth: 1)
        )
        .background(
            ZStack {
                ForEach(Array((0..<max(0, FFSavedSetStackVisual.layerCount - 1)).reversed()), id: \.self) { index in
                    let depth = CGFloat((FFSavedSetStackVisual.layerCount - 1) - index)
                    shape
                        .fill(Color(nsColor: FFDesign.settingsSurface).opacity(0.55))
                        .overlay(
                            shape.strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
                        )
                        .scaleEffect(1 - FFSavedSetStackVisual.layerScaleStep * depth,
                                     anchor: UnitPoint(x: 0, y: 0.5))
                        .opacity(1 - FFSavedSetStackVisual.layerOpacityStep * depth)
                        .offset(x: FFSavedSetStackVisual.layerOffsetX * depth,
                                y: FFSavedSetStackVisual.layerOffsetY * depth)
                }
            }
        )
    }

    /// N05：收藏勾选 + 命名条（进入勾选模式或正在重命名时展开）。
    /// P02-1（2026-12-03）：原来输入框是 `.plain` 无底无描边 —— 在 `.ultraThinMaterial`
    /// 浮层上跟背景同色，用户根本看不出「这里能打字」，命名这一步等于隐身。
    /// 现在给输入框实底 + 强调色描边、保存按钮改强调色胶囊主按钮，整条外包一层轻底条。
    private var namingBar: some View {
        HStack(spacing: 8) {
            if let renamingID = renamingSetID {
                Text("重命名")
                    .font(.system(size: 11, weight: .medium))
                namingField(text: $renamingDraft, placeholder: "卡组名称", width: 180)
                    .onSubmit { commitRename(renamingID) }
                primaryCapsuleButton("确定") { commitRename(renamingID) }
                Button("取消") {
                    renamingSetID = nil
                    renamingDraft = ""
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            } else {
                Text("已选 \(pickedIDs.count)/\(tiles.count) 张")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                namingField(text: $setDraftName, placeholder: "输入常用卡组名称（回车保存）", width: 240)
                    .onSubmit { commitSaveSet() }
                primaryCapsuleButton("保存卡组") { commitSaveSet() }
                    .opacity(canSaveSet ? 1 : 0.45)
                    .disabled(!canSaveSet)
                Button("全选") { pickedIDs = Set(tiles.map(\.id)) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .padding(.bottom, 8)
        .onAppear { namingFieldFocused = true }
    }

    /// P02-1：可见输入框外壳（实底 + 强调色描边），保证在玻璃浮层上「一眼能看见」。
    private func namingField(text: Binding<String>, placeholder: String, width: CGFloat) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .focused($namingFieldFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(width: width)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color(nsColor: accentStore.color).opacity(0.65), lineWidth: 1.2)
            )
    }

    /// 批量清理操作条：展示已选可关闭卡片数，支持全选 / 清空 / 一次关闭所选。
    private var cleaningBar: some View {
        HStack(spacing: 8) {
            Text("已选 \(cleanedIDs.count)/\(closableTiles.count) 张可关闭")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Button("全选可关闭") {
                cleanedIDs = Set(closableTiles.map(\.id))
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            if !cleanedIDs.isEmpty {
                Button("清空") { cleanedIDs = [] }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                commitBatchClose()
            } label: {
                Text("关闭所选（\(cleanedIDs.count)）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.red)
                    )
            }
            .buttonStyle(.plain)
            .opacity(cleanedIDs.isEmpty ? 0.45 : 1)
            .disabled(cleanedIDs.isEmpty)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.red.opacity(0.08))
        )
        .padding(.bottom, 8)
    }

    /// P02-1：强调色胶囊主按钮（按亮暗对比度自动匹配前景字色，明黄主题下不出现白字糊底）。
    private func primaryCapsuleButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color)))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: accentStore.color))
                )
        }
        .buttonStyle(.plain)
    }

    /// P02-1：命名/勾选都就绪才允许保存（按钮同步降透明度）。
    private var canSaveSet: Bool {
        !pickedIDs.isEmpty && !setDraftName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func togglePickingMode() {
        if isPickingSet {
            isPickingSet = false
            pickedIDs = []
            setDraftName = ""
        } else {
            isCleaningMode = false
            cleanedIDs = []
            isPickingSet = true
            pickedIDs = Set(tiles.map(\.id))
            setDraftName = ""
        }
    }

    private func toggleCleaningMode() {
        if isCleaningMode {
            isCleaningMode = false
            cleanedIDs = []
        } else {
            isPickingSet = false
            pickedIDs = []
            setDraftName = ""
            renamingSetID = nil
            isCleaningMode = true
            cleanedIDs = []
        }
    }

    private func commitBatchClose() {
        let ordered = tiles.filter { $0.canClose && cleanedIDs.contains($0.id) }.map(\.id)
        guard !ordered.isEmpty else { return }
        if let onBatchClose {
            onBatchClose(ordered)
        } else {
            for id in ordered { onClose?(id) }
        }
        isCleaningMode = false
        cleanedIDs = []
    }

    private func commitSaveSet() {
        let name = setDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !pickedIDs.isEmpty else { return }
        // 按网格顺序输出，恢复时卡片顺序与保存时一致。
        let ordered = tiles.map(\.id).filter { pickedIDs.contains($0) }
        saveFailed = onSaveSet?(name, ordered) != true
        guard !saveFailed else { return }
        isPickingSet = false
        pickedIDs = []
        setDraftName = ""
    }

    private func commitRename(_ id: UUID) {
        let name = renamingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        saveFailed = onRenameSet?(id, name) != true
        guard !saveFailed else { return }
        renamingSetID = nil
        renamingDraft = ""
    }

    private func tileView(_ tile: Tile) -> some View {
        let isHovered = hoveredID == tile.id && draggingID == nil
        let isCleaned = cleanedIDs.contains(tile.id)
        return ZStack(alignment: .topTrailing) {
            Button {
                if isCleaningMode {
                    guard tile.canClose else { return }
                    if isCleaned { cleanedIDs.remove(tile.id) } else { cleanedIDs.insert(tile.id) }
                } else if isPickingSet {
                    if pickedIDs.contains(tile.id) { pickedIDs.remove(tile.id) } else { pickedIDs.insert(tile.id) }
                } else {
                    onSelect?(tile.id)
                }
            } label: {
                tileBody(tile, isHovered: isHovered, isCleaned: isCleaned)
            }
            .buttonStyle(.plain)
            .opacity(isCleaningMode && !tile.canClose ? 0.55 : 1)
            .accessibilityIdentifier("overview-tile-\(tile.title)")
            if isCleaningMode {
                if tile.canClose {
                    Image(systemName: isCleaned ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCleaned ? Color.red : .secondary)
                        .padding(6)
                        .allowsHitTesting(false)
                } else {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .allowsHitTesting(false)
                }
            } else if isPickingSet {
                Image(systemName: pickedIDs.contains(tile.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(pickedIDs.contains(tile.id) ? Color(nsColor: accentStore.color) : .secondary)
                    .padding(6)
                    .allowsHitTesting(false)
            } else if hoveredID == tile.id {
                tileControls(tile)
                    .padding(6)
            }
        }
        .frame(maxWidth: .infinity)
        .scaleEffect(isHovered ? 1.012 : 1.0)
        .animation(.easeOut(duration: 0.14), value: hoveredID)
        .onHover { inside in
            if inside { hoveredID = tile.id } else if hoveredID == tile.id { hoveredID = nil }
        }
        .overlay(
            // Wave 3 · W3-3.2（SSOT Exposé 终稿）：落位处显示**虚线占位框**。
            //
            // 旧实现只把实线描边从 0 变 2pt —— 用户看到的是「这张卡被加了粗边」，
            // 读不出「它现在会插到这个位置」。虚线框是系统级「空槽位」语言，
            // 与 Finder / 桌面拖图标一致，不需要解释。
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: accentStore.color),
                              style: StrokeStyle(lineWidth: dropTargetID == tile.id ? 1.5 : 0,
                                                 dash: dropTargetID == tile.id ? [5, 3] : []))
        )
        .onDrag {
            guard tile.isReorderable else { return NSItemProvider() }
            draggingID = tile.id
            return NSItemProvider(object: tile.id.uuidString as NSString)
        }
        .onDrop(of: [.plainText], delegate: OverviewDropDelegate(
            target: tile,
            draggingID: $draggingID,
            dropTargetID: $dropTargetID,
            onReorder: { source, dest in onReorder?(source, dest) }
        ))
        // Wave 3 · W3-3.2（SSOT Exposé 终稿）：卡片级纵向手势。
        //
        // 上滑超阈 → 关闭这张卡（入最近关闭栈，⌘⇧T 可恢复）；
        // 下滑超阈 → 切换锁定（单栏禁止，由 `canToggleLock` 把关）。
        // 已锁定卡先滑过 48pt → 自动解锁（与 `FFCardOverviewSwipe.autoUnlockDistance` 同一个刻度）。
        .gesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .local)
                .onEnded { value in
                    let dy = value.translation.height
                    guard abs(dy) >= FFCardOverviewSwipe.cardSwipeDistance else { return }
                    if dy < 0 {
                        // 上滑：先解锁（若锁着），再关闭 —— 锁定卡不该被一次误滑直接删掉。
                        if tile.isLocked { onToggleLock?(tile.id) }
                        onClose?(tile.id)
                    } else {
                        // 下滑：切换锁定；不允许加锁的卡（单栏）直接忽略。
                        guard tile.canToggleLock else { return }
                        onToggleLock?(tile.id)
                    }
                }
        )
    }

    /// Wave 3 · W3-3.2：网格尾部的「+ 新建卡片」虚线占位卡。
    ///
    /// 虚线边框（`StrokeStyle(dash:)`）+ 与真卡等高的尺寸，读起来是「这里还能放一张」，
    /// 而不是一个悬浮按钮。点击直接新建，不切界面。
    private var addCardPlaceholder: some View {
        Button(action: { onAddCard?() }) {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isAddCardHovered ? Color(nsColor: accentStore.color) : .secondary)
                Text("新建卡片")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isAddCardHovered ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: tileHeight)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isAddCardHovered ? Color(nsColor: accentStore.color).opacity(0.06) : Color.primary.opacity(0.02))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isAddCardHovered ? Color(nsColor: accentStore.color).opacity(0.7) : Color.secondary.opacity(0.35),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .scaleEffect(isAddCardHovered ? 1.012 : 1.0)
        .animation(.easeOut(duration: 0.14), value: isAddCardHovered)
        .onHover { isAddCardHovered = $0 }
        .help("新建一张卡片")
        .accessibilityLabel("新建卡片")
    }

    private func tileBody(_ tile: Tile, isHovered: Bool, isCleaned: Bool) -> some View {
        let borderColor: Color = {
            if isCleaningMode && isCleaned { return Color.red }
            if tile.isFocused { return Color(nsColor: accentStore.color) }
            if isHovered { return Color.primary.opacity(0.28) }
            return Color.secondary.opacity(0.26)
        }()
        let borderWidth: CGFloat = (tile.isFocused || (isCleaningMode && isCleaned)) ? 2 : 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: tile.isLocked ? "lock.fill" : tile.kindIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tile.isFocused ? Color(nsColor: accentStore.color) : .secondary)
                Text(tile.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if !tile.itemCountText.isEmpty {
                    Text(tile.itemCountText)
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if !tile.subtitle.isEmpty {
                Text(tile.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            previewBody(tile)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(height: tileHeight, alignment: .topLeading)
        // P02-1（2026-12-03）：底板原来是 `.textBackgroundColor` 8%/16% 透出杂色底，
        // 与工作区卡片的纸面材质完全两套画风。统一改成 `FFDesign.settingsSurface`
        // （与设置卡 / 工作区卡同源的不透明纸面），整排缩略卡才像「同一套产品」。
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: FFDesign.settingsSurface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        )
    }

    /// 悬停浮出的原生玻璃圆钮（锁定 / 切换锁位 / 关闭）。
    private func tileControls(_ tile: Tile) -> some View {
        HStack(spacing: 4) {
            circleButton(hoverKey: "\(tile.id)-lock",
                         symbol: tile.isLocked ? "lock.fill" : "lock.open",
                         help: tile.isLocked ? "取消左侧锁定" : "锁定到左侧固定位") {
                onToggleLock?(tile.id)
            }
            if tile.canToggleLockSlot {
                circleButton(hoverKey: "\(tile.id)-slot",
                             symbol: "arrow.left.arrow.right",
                             help: "替换已锁定的卡位") {
                    onToggleLockSlot?(tile.id)
                }
            }
            if tile.canClose {
                circleButton(hoverKey: "\(tile.id)-close",
                             symbol: "xmark",
                             help: "关闭此卡片") {
                    onClose?(tile.id)
                }
            }
        }
        .padding(4)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        )
    }

    private func circleButton(hoverKey: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        let hovered = hoveredControlKey == hoverKey
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(hovered ? 0.14 : 0))
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredControlKey = hoverKey } else if hoveredControlKey == hoverKey { hoveredControlKey = nil }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    /// 磁贴正文：真实快照优先，其次真实条目列表，最后是结构化工具卡微缩预览。
    /// P02-1（2026-12-03）：原来第三档是 `tray` + 「暂无内容」假空态 —— 冷设置卡 /
    /// 冷插件卡 / 冷同步卡 / 冷查重卡整排都是灰托盘，画风与活卡割裂。
    /// 现在改成同构的「图标 + 标题 + 副标题 + 功能摘要胶囊」微缩预览，整排质感统一。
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
        view.aspectRatio = aspectRatio
        return view
    }
}
/// 总览内拖排：松手即 1:1 同步顶栏药丸与工作区轨道（左锁卡由控制器拒绝）。
private struct OverviewDropDelegate: DropDelegate {
    let target: FFCardOverviewSwiftUIView.Tile
    @Binding var draggingID: UUID?
    @Binding var dropTargetID: UUID?
    let onReorder: (UUID, UUID) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        guard let dragging = draggingID else { return false }
        return dragging != target.id && target.isReorderable
    }

    func dropEntered(info: DropInfo) {
        dropTargetID = target.id
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == target.id { dropTargetID = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            draggingID = nil
            dropTargetID = nil
        }
        guard let dragging = draggingID, dragging != target.id else { return false }
        onReorder(dragging, target.id)
        return true
    }
}
