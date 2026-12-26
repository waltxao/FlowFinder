import SwiftUI
import AppKit
import Defaults

extension Notification.Name {
    static let ffQAShowMoreMenu = Notification.Name("FFQAShowMoreMenu")
    static let ffQAHideMoreMenu = Notification.Name("FFQAHideMoreMenu")
}

/// 1126 计划 T06 · 顶栏左右按钮簇的 SwiftUI 液态玻璃实现。
///
/// 为什么要换：AppKit 那几枚圆钮是 `NSBezierPath` 手搓的「圆底 + 1pt 灰环 + 内阴影」，
/// 相邻两枚之间各留 4pt 缝，看起来是一排互不相干的小圆片。Finder 顶栏是
/// `[ ◧ ]` 单圆钮 + `[ ‹ | › ]` 连体胶囊，相邻玻璃自动融合成一体。
/// macOS 26 的 `GlassEffectContainer` + `.glassEffect(_:in:)` 正是这套表现。

/// M5（Plan 09.1）· 顶栏左右簇的玻璃画布口径。
///
/// 顶栏控制带只有 30pt、圆钮 26pt —— 上下各剩 2pt 物理空间。玻璃的**绘制**需要越过
/// 这 2pt（边缘折射与外投影），但**布局高度**一点都不能长：宿主是按 30pt 控件带定高的，
/// 内容一旦变成 34pt，玻璃簇就会被压回并把药丸轨挤歪（实测撞红
/// `FFTopBarV081Tests.testClusterHostContentHeightMatchesControlBand`）。
///
/// 所以这里只声明「需要多少越界空间」，真正的放开在对侧：`FFGlassHostingView` 自身
/// 与内层 NSHostingView 一律 `masksToBounds = false`，让 30pt 内容照常布局、照常绘制到
/// 宿主矩形之外。**禁止**再把这 2pt 写成 `.padding(.vertical, …)`。
enum FFTopBarClusterMetrics {
    /// 玻璃越界绘制所需的垂直余量（只用于文档与取证对照，不参与布局计算）。
    static let glassBleed: CGFloat = 2
}

/// 左导航簇：[◧ 收藏夹] ┃ [ ‹ | › ] ┃ [ ↑ 上一级 ] ┃ 卡片场景扩展位。
///
/// Plan 09.3（2026-12-07）重构：**不再写死控件组合**。
///
/// 旧实现在这里硬编码 `[◧][‹|›][↩]`，于是每个「该不该出现」的问题都只能在视图里
/// 靠猜卡片类型回答，结果三处都猜错了：
///   · `↩` 常驻顶栏（撤销本来就有 ⌘Z 与「编辑」菜单，占着导航位纯属浪费）；
///   · 目录卡缺「上一级」（Finder 顶栏有它，用户只能回去翻菜单）；
///   · 起始页 / 标签管理 / 查重这类**没有历史栈**的卡也硬套 `‹ ›`，点下去动的是
///     背后看不见的面板历史。
///
/// 现在整簇由控制器下发的 `FFTopBarContextDescriptor` 驱动：本视图只按
/// `FFTopBarLeftClusterLayout.plannedItems(for:)` 的顺序渲染，永远不认识任何具体
/// 卡片种类。加一种卡片类型只需在控制器侧多算一个分支。
/// 独立固定的侧边栏开关宿主视图（与左导航簇完全解耦，切卡时永不重绘、永不改 frame，彻底消除 `◧` 抖动位移）。
struct FFTopBarSidebarToggleHostView: View {
    var sidebarActive: Bool = false
    var sidebarExpanded: Bool = false
    var onSidebar: () -> Void = {}

    var body: some View {
        Group {
            if sidebarExpanded {
                FFFinderSidebarToggleButton(
                    tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                    action: onSidebar
                )
            } else {
                FFFinderGlassCircleButton(
                    systemName: "sidebar.left",
                    tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                    isActive: sidebarActive,
                    action: onSidebar
                )
            }
        }
        .transaction { $0.animation = nil }
    }
}

struct FFTopBarLeftClusterView: View {
    var sidebarActive: Bool = false
    /// 顶栏已将 `◧` 抽离到独立固定宿主时传 false，本视图仅渲染右侧导航按钮，默认 true 兼容既有单测。
    var showsSidebarToggle: Bool = true
    /// 02-A Stage 2：目录卡窄窗仅留 `[◧]` + 单独 `[‹]` 后退。
    var backOnlyCompact: Bool = false
    /// 现代访达顶栏联动：侧边栏可见宽度（0 = 折叠）与左簇起点 X（红绿灯右侧）。
    /// 侧边栏展开时：`◧` 贴齐侧边栏右上角（距分界发丝线 10pt，无玻璃圆环），
    /// `< | >` 与 `↑` 落在侧边栏分界线右侧 +10pt（与工作区卡片左沿对齐）。
    var sidebarWidth: CGFloat = 0
    var contentStartX: CGFloat = 84
    /// 这一帧要画哪几组控件 —— 唯一可见性真源。
    var descriptor: FFTopBarContextDescriptor = .sidebarOnly

    var onSidebar: () -> Void = {}
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    /// 「上一级」：只有目录卡会出现（见 `descriptor.showsGoUp`）。
    var onGoUp: () -> Void = {}
    /// 卡片场景扩展动作点击：回宿主按 `id` 分发。
    var onContextAction: (String) -> Void = { _ in }

    private var trailingItemKeys: [String] {
        if backOnlyCompact && descriptor.showsNavigation { return ["backOnly"] }
        return FFTopBarLeftClusterLayout.plannedItems(for: descriptor).dropFirst().map(\.key)
    }

    private var hasTrailingNavItems: Bool {
        !trailingItemKeys.isEmpty
    }

    private var navTransitionAnimation: Animation? {
        FFAccessibilityDisplay.reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    var body: some View {
        content
    }

    /// 侧边栏展开时左簇的几何真源：SwiftUI 排布与 AppKit 命中穿透共用同一份计算，
    /// 避免红绿灯与 `◧` 之间的透明占位吞掉窗口拖动。
    struct SidebarExpandedLayoutMetrics {
        static let toggleWidth: CGFloat = 28
        static let sidebarRightInset: CGFloat = 10

        let leadingSpacer: CGFloat
        let toggleMinX: CGFloat
        let toggleMaxX: CGFloat
        let gapToNav: CGFloat
        let trailingNavMinX: CGFloat
        let trailingGapWithoutNav: CGFloat

        init(sidebarWidth: CGFloat, contentStartX: CGFloat) {
            let leading = max(0, (sidebarWidth - Self.sidebarRightInset - Self.toggleWidth) - contentStartX)
            let gap = Self.sidebarRightInset + FFSidebarMetrics.cardGap
            self.leadingSpacer = leading
            self.toggleMinX = leading
            self.toggleMaxX = leading + Self.toggleWidth
            self.gapToNav = gap
            self.trailingNavMinX = leading + Self.toggleWidth + gap
            self.trailingGapWithoutNav = max(0, gap - 12)
        }

        /// 本地坐标 `localX` 是否落在可穿透拖窗的透明空白区。
        func isEmptyDragGap(localX: CGFloat, hasTrailingNavItems: Bool) -> Bool {
            if leadingSpacer > 0, localX < toggleMinX {
                return true
            }
            if hasTrailingNavItems {
                return localX >= toggleMaxX && localX < trailingNavMinX
            }
            return localX >= toggleMaxX
        }
    }

    @ViewBuilder private var content: some View {
        if !showsSidebarToggle {
            ZStack(alignment: .leading) {
                if hasTrailingNavItems {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 4) {
                            trailingNavItems
                        }
                    }
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading)),
                        removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading))
                    ))
                }
            }
            .animation(navTransitionAnimation, value: trailingItemKeys)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if sidebarWidth > 0 {
            let metrics = SidebarExpandedLayoutMetrics(sidebarWidth: sidebarWidth,
                                                       contentStartX: contentStartX)
            HStack(spacing: 0) {
                if metrics.leadingSpacer > 0 {
                    Color.clear.frame(width: metrics.leadingSpacer, height: 1)
                }
                FFFinderSidebarToggleButton(
                    tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                    action: onSidebar
                )
                .transaction { $0.animation = nil }

                ZStack(alignment: .leading) {
                    if hasTrailingNavItems {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: metrics.gapToNav, height: 1)
                            GlassEffectContainer(spacing: 8) {
                                HStack(spacing: 4) {
                                    trailingNavItems
                                }
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading)),
                            removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading))
                        ))
                    } else if metrics.trailingGapWithoutNav > 0 {
                        Color.clear.frame(width: metrics.trailingGapWithoutNav, height: 1)
                    }
                }
                .animation(navTransitionAnimation, value: trailingItemKeys)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 4) {
                FFFinderGlassCircleButton(systemName: "sidebar.left",
                                          tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                                          isActive: sidebarActive,
                                          action: onSidebar)
                    .transaction { $0.animation = nil }

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 4) {
                        trailingNavItems
                    }
                }
                .animation(navTransitionAnimation, value: trailingItemKeys)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var trailingNavItems: some View {
        if backOnlyCompact && descriptor.showsNavigation {
            FFFinderGlassCircleButton(systemName: "chevron.left",
                                      tooltip: "后退 — 焦点卡片历史 (⌘[)",
                                      isDisabled: !descriptor.canGoBack,
                                      action: onBack)
                .transition(.opacity.combined(with: .scale(scale: 0.90, anchor: .leading)))
        } else {
            ForEach(FFTopBarLeftClusterLayout.plannedItems(for: descriptor).dropFirst(),
                    id: \.key) { item in
                itemView(for: item)
                    .transition(.opacity.combined(with: .scale(scale: 0.90, anchor: .leading)))
            }
        }
    }
}


extension FFTopBarLeftClusterView {
    /// 把渲染计划里的一个条目变成真实的玻璃控件。
    ///
    /// 顺序与间距由上层 `HStack` 统一给出，这里只负责「这一格长什么样」；
    /// 未知的扩展 id 一律画成通用圆钮（图标与 tooltip 由描述符自带），
    /// 顶栏不关心它背后是哪种卡片。
    @ViewBuilder
    fileprivate func itemView(for item: FFTopBarLeftClusterLayout.Item) -> some View {
        switch item {
        case .sidebar:
            // 已在 HStack 首位显式渲染（恒显），计划数组里不会重复出现。
            EmptyView()
        case .navigation:
            FFFinderGlassCapsuleGroup {
                FFGlassCapsuleItemButton(systemName: "chevron.left",
                                         tooltip: "后退 — 焦点卡片历史 (⌘[)",
                                         isDisabled: !descriptor.canGoBack,
                                         action: onBack)
                FFGlassCapsuleDivider()
                FFGlassCapsuleItemButton(systemName: "chevron.right",
                                         tooltip: "前进 — 焦点卡片历史 (⌘])",
                                         isDisabled: !descriptor.canGoForward,
                                         action: onForward)
            }
        case .goUp:
            FFFinderGlassCircleButton(systemName: "arrow.up",
                                      tooltip: "上一级 (⌘↑)",
                                      isDisabled: !descriptor.canGoUp,
                                      action: onGoUp)
        case .extra(let id):
            let action = descriptor.extraActions.first { $0.id == id }
            FFFinderGlassCircleButton(systemName: action?.systemName ?? "circle",
                                      tooltip: action?.tooltip ?? id,
                                      isDisabled: !(action?.isEnabled ?? false),
                                      action: { onContextAction(id) })
        }
    }
}

/// 右工具簇：🔍 搜索独立圆钮 + [ ⊞ 总览 | 🔧 工具菜单 ] 连体胶囊 + ⚙️ 设置独立圆钮。
///
/// 日夜切换不在这里 —— 已从顶栏撤下，收口到设置卡外观分区（默认跟随系统）。
///
/// N01：搜索此前只有 ⌘⇧F 与「编辑」菜单两条入口，顶栏那颗 `searchButton` 自 T06 起
/// 就 isHidden 且不在常驻簇里，用户找不到。这里把它作为第一枚独立圆钮恢复上屏。
struct FFTopBarRightClusterView: View {
    var isOverviewActive: Bool = false

    var onSearch: () -> Void = {}
    var onOverview: () -> Void = {}
    /// 工具菜单需要 AppKit 侧的锚点，由宿主在回调里用自己的 bounds 弹菜单。
    var onToolsMenu: () -> Void = {}
    /// R00d（2026-12-03，Plan 05）：拼图按钮直接打开/聚焦插件中心卡片。
    /// 此前绑的是 `onToolsMenu`（弹工作区工具下拉），与图标语义不符；
    /// 插件动态控制子菜单已排入 TODO-LIST，不在本轮。
    var onPlugins: () -> Void = {}
    /// N06：齿轮左键改弹 Liquid Glass 快捷面板；「打开完整设置…」走这里回宿主。
    var onSettings: () -> Void = {}
    /// N06：「打开完整设置… ⌘,」的出口（与 ⌘, 同一条 AppKit 链路）。
    var onOpenFullSettings: () -> Void = {}

    /// N06：快捷面板开合态。
    @State private var quickSettingsShown = false
    /// 02-A：因窗宽被收进 `•••` 顶部的右侧入口 id；搜索可单独收入。
    var autoFoldedRightIDs: [String] = []

    /// 02 专项：1/2/3/4 栏手动切换分段胶囊的受控状态。
    var effectiveColumns: Int = 2
    var maxAllowedColumns: Int = 3
    var onSelectColumns: (Int) -> Void = { _ in }
    /// 顶栏自定义项增删或任务环显隐导致固有宽度变化时，通知 AppKit 宿主重算宽度并重新布局。
    var onIntrinsicWidthChanged: () -> Void = {}
    /// 「更多」弹窗开合时通知宿主，以便顶栏全空时在 ⋯ 左侧留出可拖放落点区。
    var onMorePopoverOpenChanged: (Bool) -> Void = { _ in }
    /// 01 顶栏右侧统一自定义有序列表（互斥真源）。
    @Default(.topBarCustomOrder) private var topBarCustomOrder
    /// 01 「更多 (⋯)」面板统一自定义有序列表（互斥真源）。
    @Default(.topBarMoreOrder) private var topBarMoreOrder
    @Default(.uiSizeLevel) private var uiSizeLevel
    /// P14-B3：搜索胶囊关闭钮悬停态（微圆底 + 轻缩放微交互）。
    @State private var searchCloseHovered = false
    /// 拖拽按钮悬停到「更多」圆钮时的落点高亮态。
    @State private var isMoreDropTargeted = false
    /// 01-R3：拖拽经过顶栏某按钮时的落点高亮与避让目标。
    @State private var dropTargetedItemID: String?
    /// 01-R3：拖拽经过顶栏末尾落点区（在 `⋯` 之前）时显示末尾虚位。
    @State private var isTrailingSlotDropTargeted = false
    /// 01 融合编辑态（1.1 原位抖动 + 右上角收纳角标 + 1.2 显式入口；仅编辑态允许拖拽排序）。
    @State private var isEditingTopBar = false
    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var taskService = FFTaskService.shared
    @ObservedObject private var taskScheduler = TaskSchedulerManager.shared
    /// N06：任务面板开合态。
    @State private var taskPanelShown = false

    /// 当前是否有进行中的文件任务。
    private var hasActiveTasks: Bool {
        FFTaskPresence.summary(appTasks: taskService.tasks, systemTasks: taskScheduler.allTasks).activeCount > 0
    }

    /// 当「文件任务」已收进「更多」时，仅在当前有进行中任务或任务面板展开时临时在顶栏出现。
    private var shouldShowTemporaryTaskRing: Bool {
        !resolvedTopBarItems.contains(.tasks) && (hasActiveTasks || taskPanelShown)
    }

    private var resolvedTopBarItems: [FFTopBarCustomItem] {
        let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder, more: topBarMoreOrder)
        return pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { item in
                if item == .columns && maxAllowedColumns < 2 { return false }
                return !autoFoldedRightIDs.contains(item.rawValue)
            }
    }

    // MARK: - Q03 顶栏原地搜索

    /// 是否处于「图标已展开成输入胶囊」的状态（由控制器经宿主重灌）。
    var isSearchExpanded: Bool = false
    /// 胶囊宽度：常规 264pt，窄窗（< 980pt）由控制器降到 196pt。
    var searchFieldWidth: CGFloat = 264
    /// 输入词变化（每次键入都回调，控制器据此刷新下拉）。
    var onSearchQueryChange: (String) -> Void = { _ in }
    /// 回车 = 升格为独立搜索卡片。
    var onSearchSubmit: () -> Void = {}
    /// Esc / ✕ / 失焦 = 收起胶囊并还原图标。
    var onSearchCancel: () -> Void = {}
    /// 外观圆钮是否展开为三态胶囊。
    var isAppearanceExpanded: Bool = false
    var onAppearanceToggle: () -> Void = {}
    var onAppearanceSelect: (AppearanceMode) -> Void = { _ in }

    @State private var searchText = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
                // 搜索未常驻顶栏（已收进「更多」或窄窗折叠）时，快捷键展开的兜底位置。
                if isSearchExpanded && !resolvedTopBarItems.contains(.search) {
                    searchCapsule
                }

                // 动态可自定义项（含 .columns / .appearance / .search 等统一互斥顺序；
                // 仅编辑态允许拖拽换序，搜索与外观在自身槽位原地展开并将左侧图标往左推）
                ForEach(Array(resolvedTopBarItems.enumerated()), id: \.element.rawValue) { index, item in
                    customSlotView(item: item, index: index)
                }

                // 顶栏已全空且「更多」面板打开或编辑态时，提供明确的拖放落点区，支持把图标重新拖回顶栏。
                if showsEmptyTopBarDropSlot {
                    emptyTopBarDropSlot
                } else if isTrailingSlotDropTargeted {
                    // 01-R3：拖到顶栏空白 / 尾部（未命中具体按钮）时，在任务环与 ⋯ 之前显示末尾虚位。
                    topBarDropPlaceholder
                }

                // 当「文件任务」已收进「更多」时，仅在当前有进行中任务或用户点开任务面板时自动出现在顶栏。
                if shouldShowTemporaryTaskRing {
                    FFTaskRingButton(isPanelOpen: taskPanelShown) {
                        taskPanelShown.toggle()
                    }
                    .ffGlassPopover(isPresented: $taskPanelShown, anchorSide: .below) {
                        FFTaskPopoverSwiftUIView()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                // 固定锚点：更多 (⋯)（从顶栏拖入收进更多；从更多拖到此处则拉出到顶栏）
                moreAnchorButton
                    .scaleEffect(isMoreDropTargeted ? 1.08 : 1.0)
                    .animation(.easeOut(duration: 0.14), value: isMoreDropTargeted)
                    .dropDestination(for: String.self) { dropped, _ in
                        guard let token = dropped.first else { return false }
                        return handleDropOnMoreAnchor(token)
                    } isTargeted: { isMoreDropTargeted = $0 }
                    .ffGlassPopover(isPresented: $quickSettingsShown,
                                    anchorSide: .below,
                                    keepOpenInHostTopBar: isEditingTopBar) {
                        FFSettingsQuickPopover(
                            isEditingTopBar: isEditingTopBar,
                            onEnterEditMode: { enterEditMode() },
                            onFinishEditMode: { exitEditMode() },
                            onResetTopBarDefaults: { resetTopBarDefaults() },
                            onOpenFullSettings: {
                                exitEditMode()
                                quickSettingsShown = false
                                onOpenFullSettings()
                            },
                            onOverview: {
                                quickSettingsShown = false
                                onOverview()
                            },
                            onPlugins: {
                                quickSettingsShown = false
                                onPlugins()
                            },
                            onOpenTasks: {
                                quickSettingsShown = false
                                DispatchQueue.main.async {
                                    taskPanelShown = true
                                }
                            },
                            autoFoldedRightIDs: autoFoldedRightIDs,
                            onSearch: {
                                quickSettingsShown = false
                                onSearch()
                            },
                            onDismissPopover: { quickSettingsShown = false },
                            effectiveColumns: effectiveColumns,
                            maxAllowedColumns: maxAllowedColumns,
                            onSelectColumns: onSelectColumns
                        )
                    }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(FFAccessibilityDisplay.reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86),
                   value: isSearchExpanded)
        .animation(FFAccessibilityDisplay.reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86),
                   value: isAppearanceExpanded)
        .dropDestination(for: String.self) { dropped, _ in
            isTrailingSlotDropTargeted = false
            dropTargetedItemID = nil
            guard let token = dropped.first else { return false }
            return moveTokenToTopBar(token, before: nil)
        } isTargeted: { targeted in
            withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                if targeted {
                    if dropTargetedItemID == nil {
                        isTrailingSlotDropTargeted = true
                    }
                } else {
                    isTrailingSlotDropTargeted = false
                }
            }
        }
        .onChange(of: quickSettingsShown) { _, isOpen in
            onMorePopoverOpenChanged(isOpen)
            if !isOpen && isEditingTopBar {
                exitEditMode()
            }
        }
        .onChange(of: topBarCustomOrder) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onChange(of: shouldShowTemporaryTaskRing) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onChange(of: dropTargetedItemID) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onChange(of: isTrailingSlotDropTargeted) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .ffQAShowMoreMenu)) { _ in
            quickSettingsShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .ffQAHideMoreMenu)) { _ in
            quickSettingsShown = false
        }
        .onExitCommand {
            if isEditingTopBar { exitEditMode() }
        }
    }
}

extension FFTopBarRightClusterView {
    /// 把单个动态顶栏项的避让虚位与整个落点区封装成小视图，降 SwiftUI 泛型复杂度。
    private func customSlotView(item: FFTopBarCustomItem, index: Int) -> some View {
        HStack(spacing: 6) {
            if dropTargetedItemID == item.rawValue {
                topBarDropPlaceholder
            }
            customTopBarItemView(item, index: index)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { dropped, _ in
            dropTargetedItemID = nil
            guard let token = dropped.first else { return false }
            return moveTokenToTopBar(token, before: item.rawValue)
        } isTargeted: { targeted in
            updateCustomSlotTarget(item, targeted: targeted)
        }
    }

    private func updateCustomSlotTarget(_ item: FFTopBarCustomItem, targeted: Bool) {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
            if targeted {
                isTrailingSlotDropTargeted = false
                dropTargetedItemID = item.rawValue
            } else if dropTargetedItemID == item.rawValue {
                dropTargetedItemID = nil
            }
        }
    }

    /// R5：恒定保留的「更多」锚点保持干净纯圆钮，不挂数字角标；收纳项仍由面板顶部承载。
    private var moreAnchorButton: some View {
        FFFinderGlassCircleButton(systemName: "ellipsis",
                                  tooltip: "更多（快捷设置 / 自定义顶栏 / 完整设置 ⌘,）",
                                  isActive: quickSettingsShown || isMoreDropTargeted || isEditingTopBar,
                                  action: {
                                      if isEditingTopBar {
                                          exitEditMode()
                                      } else {
                                          quickSettingsShown.toggle()
                                      }
                                  })
    }

    private var showsEmptyTopBarDropSlot: Bool {
        resolvedTopBarItems.isEmpty && (quickSettingsShown || isEditingTopBar || isTrailingSlotDropTargeted)
    }

    /// 顶栏所有自定义项均已收进「更多」时，在 ⋯ 左侧提供可拖回顶栏的明确落点胶囊。
    private var emptyTopBarDropSlot: some View {
        Text("拖到此处")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isTrailingSlotDropTargeted
                             ? Color(nsColor: accentStore.readableForeground())
                             : Color.secondary)
            .frame(width: 68, height: FFGlassMetrics.toolbarControlHeight)
            .background(
                Capsule(style: .continuous)
                    .fill(isTrailingSlotDropTargeted
                          ? Color(nsColor: accentStore.color).opacity(0.14)
                          : Color.primary.opacity(0.04))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isTrailingSlotDropTargeted
                            ? Color(nsColor: accentStore.color).opacity(0.82)
                            : Color.primary.opacity(0.22),
                        style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                    )
            )
            .contentShape(Capsule(style: .continuous))
            .dropDestination(for: String.self) { dropped, _ in
                isTrailingSlotDropTargeted = false
                guard let token = dropped.first else { return false }
                return moveTokenToTopBar(token, before: nil)
            } isTargeted: { targeted in
                withAnimation(.easeOut(duration: 0.14)) {
                    isTrailingSlotDropTargeted = targeted
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
            .help("将「更多」中的按钮拖到此处即可恢复到顶栏")
    }

    /// 01-R3：拖拽落点的虚位占位（28pt 虚线圆环 + 强调色竖线）。
    private var topBarDropPlaceholder: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    Color(nsColor: accentStore.color).opacity(0.75),
                    style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                )
                .background(Circle().fill(Color(nsColor: accentStore.color).opacity(0.10)))
                .frame(width: 28, height: 28)
            Capsule(style: .continuous)
                .fill(Color(nsColor: accentStore.color))
                .frame(width: 2.5, height: 18)
        }
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    @ViewBuilder
    private func customTopBarItemView(_ item: FFTopBarCustomItem, index: Int) -> some View {
        let isSearchActiveInline = (item == .search && isSearchExpanded)
        let isWide = (item == .columns || (item == .appearance && isAppearanceExpanded) || isSearchActiveInline)
        customItemCoreView(item)
            .overlay {
                if isEditingTopBar && isWide && !isSearchActiveInline {
                    Capsule(style: .continuous)
                        .fill(Color.clear)
                        .contentShape(Capsule(style: .continuous))
                }
            }
            .transition(.asymmetric(insertion: .scale(scale: 0.72).combined(with: .opacity),
                                    removal: .scale(scale: 0.72).combined(with: .opacity)))
            .overlay(alignment: .topTrailing) {
                if isEditingTopBar && !isSearchActiveInline {
                    FFTopBarStashBadgeButton(title: item.title) {
                        stashCustomItem(item)
                    }
                    .offset(x: 4, y: -4)
                    .zIndex(10)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .modifier(FFIOSJiggleModifier(isActive: isEditingTopBar && !isSearchActiveInline,
                                          index: index,
                                          isWideCapsule: isWide))
            .ffConditionalLongPress(enabled: !isSearchActiveInline) {
                if !isEditingTopBar { enterEditMode() }
            }
            .ffConditionalDraggable(item.dragToken, enabled: isEditingTopBar && !isSearchActiveInline)
            .contextMenu {
                Button("收进「更多」") { stashCustomItem(item) }
                Button(isEditingTopBar ? "完成自定义顶栏" : "自定义顶栏…") {
                    if isEditingTopBar { exitEditMode() } else { enterEditMode() }
                }
            }
    }

    @ViewBuilder
    private func customItemCoreView(_ item: FFTopBarCustomItem) -> some View {
        switch item {
        case .columns:
            FFTopBarColumnSwitcherCapsule(
                effectiveColumns: effectiveColumns,
                maxAllowedColumns: maxAllowedColumns,
                isEditingTopBar: isEditingTopBar,
                onSelectColumns: onSelectColumns
            )
            .accessibilityLabel(item.title)
        case .appearance:
            FFTopBarAppearanceSwitcherCapsule(
                currentMode: themeManager.currentMode,
                isExpanded: isAppearanceExpanded,
                isEditingTopBar: isEditingTopBar,
                onToggleExpand: onAppearanceToggle,
                onSelectMode: onAppearanceSelect
            )
            .accessibilityLabel(item.title)
        case .search:
            inlineSearchControl
                .accessibilityLabel(item.title)
        case .tasks:
            FFTaskRingButton(isPanelOpen: taskPanelShown) {
                guard !isEditingTopBar else { return }
                taskPanelShown.toggle()
            }
            .ffGlassPopover(isPresented: $taskPanelShown, anchorSide: .below) {
                FFTaskPopoverSwiftUIView()
            }
            .accessibilityLabel(item.title)
        case .uiSizeLevel:
            FFTopBarFontSizeCircleButton(
                tooltip: itemTooltip(item),
                action: {
                    guard !isEditingTopBar else { return }
                    performCustomItemAction(item)
                }
            )
            .accessibilityLabel(item.title)
        default:
            FFFinderGlassCircleButton(
                systemName: item.symbol,
                tooltip: itemTooltip(item),
                isActive: isCustomItemActive(item),
                action: {
                    guard !isEditingTopBar else { return }
                    performCustomItemAction(item)
                }
            )
            .accessibilityLabel(item.title)
        }
    }

    private func itemTooltip(_ item: FFTopBarCustomItem) -> String {
        switch item {
        case .columns: return "视图栏数"
        case .overview: return "全部卡片拉远总览 (⌘⇧E / ⌃↑)"
        case .plugins: return "插件中心"
        case .search: return "全局搜索 (⌘⇧F)"
        case .tasks: return "文件任务"
        case .appearance: return "切换外观模式（浅色 / 深色 / 自动）"
        case .uiSizeLevel: return "切换全局字号档位"
        }
    }

    private func isCustomItemActive(_ item: FFTopBarCustomItem) -> Bool {
        switch item {
        case .columns: return false
        case .overview: return isOverviewActive
        case .plugins: return false
        case .search: return isSearchExpanded
        case .tasks: return taskPanelShown
        case .appearance: return isAppearanceExpanded
        case .uiSizeLevel: return false
        }
    }

    private func performCustomItemAction(_ item: FFTopBarCustomItem) {
        switch item {
        case .columns:
            break
        case .overview:
            onOverview()
        case .plugins:
            onPlugins()
        case .search:
            onSearch()
        case .tasks:
            taskPanelShown.toggle()
        case .appearance:
            onAppearanceToggle()
        case .uiSizeLevel:
            let all = FFSizeLevel.allCases
            if let current = FFSizeLevel(rawValue: uiSizeLevel),
               let idx = all.firstIndex(of: current) {
                let next = all[(idx + 1) % all.count]
                FFSizePreference.current = next
                uiSizeLevel = next.rawValue
            }
        }
    }

    private func enterEditMode() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            isEditingTopBar = true
            quickSettingsShown = true
        }
    }

    private func exitEditMode() {
        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
            isEditingTopBar = false
        }
    }

    private func resetTopBarDefaults() {
        let defaults = FFTopBarCustomItem.resetToDefaults()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            topBarCustomOrder = defaults.topBar
            topBarMoreOrder = defaults.more
        }
    }

    private func stashCustomItem(_ item: FFTopBarCustomItem) {
        let next = FFTopBarCustomItem.moveToMore(
            item.rawValue,
            before: nil,
            topBar: topBarCustomOrder,
            more: topBarMoreOrder
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            topBarCustomOrder = next.topBar
            topBarMoreOrder = next.more
        }
    }

    private func handleDropOnMoreAnchor(_ token: String) -> Bool {
        guard let item = FFTopBarCustomItem.fromDragToken(token) else { return false }
        let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder, more: topBarMoreOrder)
        // 从「更多」面板拖出时即使落点擦到 ⋯，也自动拉出到顶栏；从顶栏拖到 ⋯ 则收进「更多」。
        if pair.more.contains(item.rawValue) {
            return moveTokenToTopBar(token, before: nil)
        }
        stashCustomItem(item)
        return true
    }

    private func moveTokenToTopBar(_ token: String, before target: String?) -> Bool {
        guard let item = FFTopBarCustomItem.fromDragToken(token) else { return false }
        let next = FFTopBarCustomItem.moveToTopBar(
            item.rawValue,
            before: target,
            topBar: topBarCustomOrder,
            more: topBarMoreOrder
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            topBarCustomOrder = next.topBar
            topBarMoreOrder = next.more
        }
        return true
    }

    /// 兼容既有单测（保留纯函数签名，零调用破坏）。
    static func nextListDensity(_ current: String) -> String {
        switch current {
        case "compact": return "standard"
        case "standard": return "relaxed"
        case "relaxed": return "compact"
        default: return "standard"
        }
    }

    /// 常驻在右侧图标簇内的原地展开搜索控件：收起态复用统一玻璃圆钮，展开态向左撑开为输入胶囊。
    fileprivate var inlineSearchControl: some View {
        Group {
            if isSearchExpanded {
                searchCapsuleContent
                    .frame(width: searchFieldWidth,
                           height: FFGlassMetrics.toolbarControlHeight,
                           alignment: .trailing)
                    .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                    .clipShape(Capsule(style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
            } else {
                FFFinderGlassCircleButton(
                    systemName: "magnifyingglass",
                    tooltip: "全局搜索 (⌘⇧F)",
                    isActive: false,
                    action: {
                        guard !isEditingTopBar else { return }
                        onSearch()
                    }
                )
                .transition(.opacity)
            }
        }
        .animation(FFAccessibilityDisplay.reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86),
                   value: isSearchExpanded)
        .onChange(of: isSearchExpanded) { _, expanded in
            if expanded {
                DispatchQueue.main.async {
                    searchFocused = true
                }
            } else {
                searchFocused = false
                searchText = ""
            }
        }
    }

    fileprivate var searchCapsuleContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("搜索全部卡片与整台 Mac", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
                .onSubmit { onSearchSubmit() }
                .onExitCommand { cancelSearch() }
                .onChange(of: searchText) { _, newValue in onSearchQueryChange(newValue) }
                .accessibilityIdentifier("topBar.searchField")
            Button(action: {
                cancelSearch()
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(searchCloseHovered ? Color.primary : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(
                        Circle()
                            .fill(searchCloseHovered ? Color.primary.opacity(0.10) : Color.clear)
                    )
                    .scaleEffect(searchCloseHovered ? 1.06 : 1.0)
                    .animation(.easeOut(duration: 0.12), value: searchCloseHovered)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .highPriorityGesture(TapGesture().onEnded { cancelSearch() })
            .onHover { searchCloseHovered = $0 }
            .help("关闭搜索 (Esc)")
            .accessibilityIdentifier("topBar.searchClose")
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 搜索未常驻顶栏时（快捷键 ⌘⇧F 触发）的兜底胶囊。
    fileprivate var searchCapsule: some View {
        searchCapsuleContent
            .frame(width: searchFieldWidth, height: FFGlassMetrics.toolbarControlHeight)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
            .onAppear {
                DispatchQueue.main.async {
                    searchFocused = true
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
    }

    fileprivate func cancelSearch() {
        searchFocused = false
        searchText = ""
        onSearchQueryChange("")
        onSearchCancel()
    }
}

private extension View {
    @ViewBuilder
    func ffConditionalDraggable(_ payload: String, enabled: Bool) -> some View {
        if enabled {
            self.draggable(payload)
        } else {
            self
        }
    }

    @ViewBuilder
    func ffConditionalLongPress(enabled: Bool, action: @escaping () -> Void) -> some View {
        if enabled {
            self.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in action() }
            )
        } else {
            self
        }
    }
}
