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
struct FFTopBarLeftClusterView: View {
    var sidebarActive: Bool = false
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

    private var hasTrailingNavItems: Bool {
        if backOnlyCompact && descriptor.showsNavigation { return true }
        return FFTopBarLeftClusterLayout.plannedItems(for: descriptor).count > 1
    }

    var body: some View {
        content.animation(FFAccessibilityDisplay.reduceMotion ? nil : .easeInOut(duration: 0.23),
                          value: FFTopBarLeftClusterLayout.plannedItems(for: descriptor).map(\.key))
    }

    @ViewBuilder private var content: some View {
        if sidebarWidth > 0 {
            let toggleWidth: CGFloat = 28
            let sidebarRightInset: CGFloat = 10
            let leadingSpacer = max(0, (sidebarWidth - sidebarRightInset - toggleWidth) - contentStartX)
            let gapToNav = sidebarRightInset + FFSidebarMetrics.cardGap
            // 无导航钮（起始页/设置卡）时仍把左簇尾沿推至 sidebarWidth - 2，
            // 使药丸轨（leftHost.maxX + 12）恒从 sidebarWidth + 10 起步，不侵入侧边栏顶部。
            let trailingGapWithoutNav = max(0, gapToNav - 12)
            HStack(spacing: 0) {
                if leadingSpacer > 0 {
                    Color.clear.frame(width: leadingSpacer, height: 1)
                }
                FFFinderSidebarToggleButton(
                    tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                    action: onSidebar
                )
                if hasTrailingNavItems {
                    Color.clear.frame(width: gapToNav, height: 1)
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 4) {
                            trailingNavItems
                        }
                    }
                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
                } else if trailingGapWithoutNav > 0 {
                    Color.clear.frame(width: trailingGapWithoutNav, height: 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 4) {
                    // 侧边栏折叠时：`◧` 紧邻红绿灯以玻璃圆钮呈现，便于一键唤回侧栏。
                    FFFinderGlassCircleButton(systemName: "sidebar.left",
                                              tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                                              isActive: sidebarActive,
                                              action: onSidebar)
                    trailingNavItems
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var trailingNavItems: some View {
        if backOnlyCompact && descriptor.showsNavigation {
            FFFinderGlassCircleButton(systemName: "chevron.left",
                                      tooltip: "后退 — 焦点卡片历史 (⌘[)",
                                      isDisabled: !descriptor.canGoBack,
                                      action: onBack)
        } else {
            ForEach(FFTopBarLeftClusterLayout.plannedItems(for: descriptor).dropFirst(),
                    id: \.key) { item in
                itemView(for: item).transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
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
    /// 栏数切换胶囊的拖拽令牌（与 FFTopBarCustomItem 共享 tb01: 命名空间）。
    static let columnSwitcherDragToken = "tb01:columns"

    /// 02 专项：1/2/3 栏手动切换分段胶囊的受控状态。
    var effectiveColumns: Int = 2
    var maxAllowedColumns: Int = 3
    var onSelectColumns: (Int) -> Void = { _ in }
    /// 顶栏自定义项增删或任务环显隐导致固有宽度变化时，通知 AppKit 宿主重算宽度并重新布局。
    var onIntrinsicWidthChanged: () -> Void = {}
    /// 01 顶栏右侧统一自定义有序列表（互斥真源）。
    @Default(.topBarCustomOrder) private var topBarCustomOrder
    /// 01 「更多 (⋯)」面板统一自定义有序列表（互斥真源）。
    @Default(.topBarMoreOrder) private var topBarMoreOrder
    /// 02 专项：1/2/3 栏切换胶囊是否已被用户收进「更多 (⋯)」。
    @Default(.topBarColumnSwitcherStashed) private var isColumnSwitcherStashed
    @Default(.uiSizeLevel) private var uiSizeLevel
    @Default(.deleteConfirmDisabled) private var deleteConfirmDisabled
    /// P14-B3：搜索胶囊关闭钮悬停态（微圆底 + 轻缩放微交互）。
    @State private var searchCloseHovered = false
    /// 拖拽按钮悬停到「更多」圆钮时的落点高亮态。
    @State private var isMoreDropTargeted = false
    /// 01-R3：拖拽经过顶栏某按钮时的落点高亮与避让目标。
    @State private var dropTargetedItemID: String?
    /// 01-R3：拖拽经过顶栏末尾落点区（在 `⋯` 之前）时显示末尾虚位。
    @State private var isTrailingSlotDropTargeted = false
    /// 01 融合编辑态（1.1 原位抖动 + 右上角收纳角标 + 1.2 显式入口）。
    @State private var isEditingTopBar = false
    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var taskService = FFTaskService.shared
    @ObservedObject private var taskScheduler = TaskSchedulerManager.shared
    /// N06：任务面板开合态。
    @State private var taskPanelShown = false

    /// Plan 14+：任务环仅在有任务（进行中或历史）或面板已展开时显示。
    private var shouldShowTaskRing: Bool {
        !taskService.tasks.isEmpty || !taskScheduler.allTasks.isEmpty || taskPanelShown
    }

    private var resolvedTopBarItems: [FFTopBarCustomItem] {
        let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder, more: topBarMoreOrder)
        return pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { !autoFoldedRightIDs.contains($0.rawValue) }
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
    /// Esc / ✕ = 收起胶囊并还原图标。
    var onSearchCancel: () -> Void = {}

    @State private var searchText = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        // Plan 10C-R3 · A4（2026-12-09 用户裁定）：**拆掉外层 `GlassEffectContainer`**。
        //
        // 病根（用户实测「5 枚圆钮被焊成连体藕节」）：`GlassEffectContainer(spacing: 8)`
        // 会把**容器内**相邻玻璃按 spacing 阈值做「距离感知合并」；而里面 `HStack` 的
        // 间距是 **4pt < 8pt** —— macOS 26 判定它们「足够近」，强制把 5 枚独立圆钮的
        // 玻璃轮廓熔成一条藕节桥。间距常量比按钮间隙大，是这条缺陷的唯一成因。
        //
        // 改法：移除容器，让每枚按钮自己的 `.glassEffect(..., in: .circle)` 独立成块；
        // `HStack(spacing: 8)` 与计划口径一致（8pt 间隙 ≥ 8pt 阈值，即使将来有人
        // 再加回容器也不会重新粘连）。统一外径 30pt 由 `FFFinderGlassCircleButton`
        // 与 `FFTaskRingButton.diameter` 两侧对齐。
        HStack(spacing: 8) {
                // 0. 1/2/3 栏手动切换分段胶囊（窗宽不足 2 栏、手动收进「更多」、窄窗折叠或搜索展开时隐藏）。
                if !isColumnSwitcherStashed
                    && !autoFoldedRightIDs.contains("columns")
                    && !isSearchExpanded
                    && maxAllowedColumns >= 2 {
                    columnSwitcherSlot
                }

                // 1. 搜索展开态输入框常驻；未展开时完全交由 FFTopBarCustomItem.search 统一控制收纳与排序。
                if isSearchExpanded {
                    searchCapsule
                }

                // 2. 动态可自定义项（统一互斥顺序，支持拖拽换序 / 拖回更多 / 编辑态抖动+收纳角标）
                ForEach(Array(resolvedTopBarItems.enumerated()), id: \.element.rawValue) { index, item in
                    customSlotView(item: item, index: index)
                }

                // 01-R3：拖到顶栏空白 / 尾部（未命中具体按钮）时，在任务环与 ⋯ 之前显示末尾虚位。
                if isTrailingSlotDropTargeted {
                    topBarDropPlaceholder
                }

                // 3. 条件显固定锚点：任务进度环（仅在有任务或面板展开时显示，不抖动）
                if shouldShowTaskRing {
                    FFTaskRingButton(isPanelOpen: taskPanelShown) {
                        taskPanelShown.toggle()
                    }
                    .ffGlassPopover(isPresented: $taskPanelShown, anchorSide: .below) {
                        FFTaskPopoverSwiftUIView()
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                // 4. 固定锚点：更多 (⋯)（拖入此钮收进更多，不抖动）
                moreAnchorButton
                    .scaleEffect(isMoreDropTargeted ? 1.08 : 1.0)
                    .animation(.easeOut(duration: 0.14), value: isMoreDropTargeted)
                    .dropDestination(for: String.self) { dropped, _ in
                        guard let token = dropped.first else { return false }
                        return stashIntoMore(token)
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
            if !isOpen && isEditingTopBar {
                exitEditMode()
            }
        }
        .onChange(of: topBarCustomOrder) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onChange(of: isColumnSwitcherStashed) { _, _ in
            onIntrinsicWidthChanged()
        }
        .onChange(of: shouldShowTaskRing) { _, _ in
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
        // M5（Plan 09.1）：与左簇同一份口径 —— 呼吸带画在 bounds 之外（宿主不裁切），
        // 不用 padding 撑高内容，否则会撑破「内容高度 == 30pt 控件带」的硬契约。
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
                                  tooltip: "更多（快捷设置 / 拖入此钮收起按钮 / 自定义顶栏 / 完整设置 ⌘,）",
                                  isActive: quickSettingsShown || isMoreDropTargeted || isEditingTopBar,
                                  action: {
                                      if isEditingTopBar {
                                          exitEditMode()
                                      } else {
                                          quickSettingsShown.toggle()
                                      }
                                  })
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
        let baseView = Group {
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

        baseView
            .transition(.asymmetric(insertion: .scale(scale: 0.72).combined(with: .opacity),
                                    removal: .scale(scale: 0.72).combined(with: .opacity)))
            .overlay(alignment: .topTrailing) {
                if isEditingTopBar {
                    FFTopBarStashBadgeButton(title: item.title) {
                        stashCustomItem(item)
                    }
                    .offset(x: 4, y: -4)
                    .zIndex(10)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .modifier(FFIOSJiggleModifier(isActive: isEditingTopBar,
                                          index: index,
                                          isWideCapsule: false))
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    if !isEditingTopBar { enterEditMode() }
                }
            )
            .draggable(item.dragToken)
            .contextMenu {
                Button("收进「更多」") { stashCustomItem(item) }
                Button(isEditingTopBar ? "完成自定义顶栏" : "自定义顶栏…") {
                    if isEditingTopBar { exitEditMode() } else { enterEditMode() }
                }
            }
    }

    private func itemTooltip(_ item: FFTopBarCustomItem) -> String {
        switch item {
        case .overview: return "全部卡片拉远总览 (⌘⇧E / ⌃↑)"
        case .plugins: return "插件中心"
        case .search: return "全局搜索 (⌘⇧F)"
        case .appearance: return "切换外观模式（浅色 / 深色 / 自动）"
        case .uiSizeLevel: return "切换全局字号档位"
        case .confirmDelete: return "删除前需要确认"
        }
    }

    private func isCustomItemActive(_ item: FFTopBarCustomItem) -> Bool {
        switch item {
        case .overview: return isOverviewActive
        case .plugins: return false
        case .search: return isSearchExpanded
        case .appearance: return themeManager.currentMode == .dark
        case .uiSizeLevel: return false
        case .confirmDelete: return !deleteConfirmDisabled
        }
    }

    private func performCustomItemAction(_ item: FFTopBarCustomItem) {
        switch item {
        case .overview:
            onOverview()
        case .plugins:
            onPlugins()
        case .search:
            onSearch()
        case .appearance:
            ThemeManager.shared.applyMode(ThemeManager.shared.currentMode.toggled)
        case .uiSizeLevel:
            let all = FFSizeLevel.allCases
            if let current = FFSizeLevel(rawValue: uiSizeLevel),
               let idx = all.firstIndex(of: current) {
                let next = all[(idx + 1) % all.count]
                FFSizePreference.current = next
                uiSizeLevel = next.rawValue
            }
        case .confirmDelete:
            deleteConfirmDisabled.toggle()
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
            isColumnSwitcherStashed = false
        }
    }

    private func stashColumnSwitcher() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            isColumnSwitcherStashed = true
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

    private func stashIntoMore(_ token: String) -> Bool {
        if token == Self.columnSwitcherDragToken {
            stashColumnSwitcher()
            return true
        }
        guard let item = FFTopBarCustomItem.fromDragToken(token) else { return false }
        stashCustomItem(item)
        return true
    }

    private func moveTokenToTopBar(_ token: String, before target: String?) -> Bool {
        if token == Self.columnSwitcherDragToken {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                isColumnSwitcherStashed = false
            }
            return true
        }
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

    /// 02 专项：栏数切换胶囊的自定义编辑包装（抖动 + 右上角收纳角标 + 长按编辑 + 拖拽 + 右键菜单）。
    fileprivate var columnSwitcherSlot: some View {
        FFTopBarColumnSwitcherCapsule(
            effectiveColumns: effectiveColumns,
            maxAllowedColumns: maxAllowedColumns,
            isEditingTopBar: isEditingTopBar,
            onSelectColumns: onSelectColumns
        )
        .overlay {
            // 编辑态下挡住子按钮的点击与拖拽拦截，让整枚胶囊都能直接拖动或右键收纳。
            if isEditingTopBar {
                Capsule(style: .continuous)
                    .fill(Color.clear)
                    .contentShape(Capsule(style: .continuous))
            }
        }
        .transition(.asymmetric(insertion: .scale(scale: 0.72).combined(with: .opacity),
                                removal: .scale(scale: 0.72).combined(with: .opacity)))
        .overlay(alignment: .topTrailing) {
            if isEditingTopBar {
                FFTopBarStashBadgeButton(title: "视图栏数") {
                    stashColumnSwitcher()
                }
                .offset(x: 4, y: -4)
                .zIndex(10)
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .modifier(FFIOSJiggleModifier(isActive: isEditingTopBar, index: 0, isWideCapsule: true))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                if !isEditingTopBar { enterEditMode() }
            }
        )
        .draggable(Self.columnSwitcherDragToken)
        .contextMenu {
            Button("收进「更多」") { stashColumnSwitcher() }
            Button(isEditingTopBar ? "完成自定义顶栏" : "自定义顶栏…") {
                if isEditingTopBar { exitEditMode() } else { enterEditMode() }
            }
        }
    }

    fileprivate var searchCapsule: some View {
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
            // B11（Plan 08 · M4 · P1）：关闭钮**常驻**。
            // 旧实现把它包在 `if !searchText.isEmpty` 里 —— 点开搜索还没打字时
            // 胶囊里一个退出控件都没有，只能按 Esc（很多人不知道）。
            // 现在：有字时先清空（continue typing 语义），空字时直接收起搜索。
            Button(action: {
                if searchText.isEmpty {
                    cancelSearch()
                } else {
                    searchText = ""
                    onSearchQueryChange("")
                }
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(searchCloseHovered ? Color.primary : Color.secondary)
                    .frame(width: 18, height: 18)
                    .background(
                        Circle()
                            .fill(searchCloseHovered ? Color.primary.opacity(0.10) : Color.clear)
                    )
                    .scaleEffect(searchCloseHovered ? 1.06 : 1.0)
                    .animation(.easeOut(duration: 0.12), value: searchCloseHovered)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { searchCloseHovered = $0 }
            .help(searchText.isEmpty ? "收起搜索 (Esc)" : "清空搜索词")
            .accessibilityIdentifier("topBar.searchClose")
        }
        .padding(.horizontal, 10)
        .frame(width: searchFieldWidth, height: FFGlassMetrics.toolbarControlHeight)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
        .onAppear { searchFocused = true }
        // 从圆钮 30pt 长到 264pt：只动 frame，玻璃材质自己跟着走，读起来就是「原地展开」。
        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
    }

    fileprivate func cancelSearch() {
        searchText = ""
        onSearchQueryChange("")
        onSearchCancel()
    }
}
