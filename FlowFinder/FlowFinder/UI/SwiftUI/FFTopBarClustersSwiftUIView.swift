import SwiftUI
import AppKit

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
    /// 这一帧要画哪几组控件 —— 唯一可见性真源。
    var descriptor: FFTopBarContextDescriptor = .sidebarOnly

    var onSidebar: () -> Void = {}
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}
    /// 「上一级」：只有目录卡会出现（见 `descriptor.showsGoUp`）。
    var onGoUp: () -> Void = {}
    /// 卡片场景扩展动作点击：回宿主按 `id` 分发。
    var onContextAction: (String) -> Void = { _ in }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 4) {
                // 折叠收藏夹：恒显，不受焦点卡片类型影响。
                FFFinderGlassCircleButton(systemName: "sidebar.left",
                                          tooltip: "折叠 / 展开空间侧边栏 (⌘⌥S)",
                                          isActive: sidebarActive,
                                          action: onSidebar)
                // 其余控件全部按描述符出场：‹|› 胶囊 → ↑ 上一级 → 扩展动作。
                ForEach(FFTopBarLeftClusterLayout.plannedItems(for: descriptor).dropFirst(),
                        id: \.key) { item in
                    itemView(for: item)
                }
            }
            // Plan 09.4 · P0-2（`◧` 防右飘 · 第二道保险）：明确 `.leading` 对齐。
            //
            // 宿主按 SwiftUI 固有宽度定宽；只要宿主宽度 > 内容宽（历史量宽峰值残留、
            // 或 SwiftUI 额外给的余量），HStack 默认居中就会把 `◧` 往右推。
            // 这里把整簇钉在左沿：`◧` 的 minX 恒等于宿主 minX = 红绿灯右侧内边距。
            .frame(maxWidth: .infinity, alignment: .leading)
            // M5（Plan 09.1）· 玻璃画布余量**不能**用 padding 表达。
            //
            // 第一版写的是 `.padding(.vertical, glassBleed)`，本意是给容器上下各留 2pt
            // 透明呼吸带，别把圆钮的边缘折射压成水平切线。实测立刻撞回一条硬契约：
            // `FFTopBarV081Tests.testClusterHostContentHeightMatchesControlBand` 断言
            // 「SwiftUI 内容高度必须 == 30pt 控件带」——加 padding 后 content 变 34pt，
            // 顶栏布局又按 30pt 宿主去摆，玻璃簇被垂直压回并把药丸轨挤歪。
            // 结论：呼吸带只能**画在 bounds 之外**，不能算进布局。做法在宿主侧：
            // `FFGlassHostingView` 自身与内层 NSHostingView 都 masksToBounds = false，
            // 于是 30pt 的布局高度不变，玻璃的外投影与折射仍能画到宿主矩形之外。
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
                                         tooltip: "后退 — 焦点卡片历史 (⌘[",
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
    /// P02-4（2026-12-03）：快捷面板里的「单栏专注模式」开关出口。
    /// 必须回宿主走真实 `togglePaneMode()`（含收合动画、标签合并），
    /// 面板里只写 `Defaults` 会让窗口与开关长期不一致。
    var onTogglePaneMode: () -> Void = {}

    /// N06：快捷面板开合态。
    @State private var quickSettingsShown = false
    /// N06：任务面板开合态。
    @State private var taskPanelShown = false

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
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 4) {
                if isSearchExpanded {
                    searchCapsule
                } else {
                    FFFinderGlassCircleButton(systemName: "magnifyingglass",
                                              tooltip: "全局搜索 (⌘⇧F)",
                                              action: onSearch)
                }
                // M3（Plan 09）：**拆掉「总览 + 插件中心」连体药丸**。
                //
                // 旧实现把这两个入口塞进一个 `FFFinderGlassCapsuleGroup` 胶囊里，右侧于是
                // 出现「圆钮 + 胶囊 + 圆钮 + 圆钮」四种形状混排，视觉重心散、点击目标也小。
                // 现在五颗入口全部是各自独立的 28pt 正圆液态玻璃钮，形状统一、热区一致：
                //   [ 搜索 ] [ 总览 ] [ 插件中心 ] [ 任务进度 ] [ 更多⋯ ]
                // 齿轮换成三圆点 `ellipsis`：它是「更多」入口（快捷面板 + 完整设置），
                // 不再是「设置」——设置本身在快捷面板第一行和 ⌘, 里都有。
                FFFinderGlassCircleButton(systemName: "macwindow.on.rectangle",
                                          tooltip: "全部卡片拉远总览 (⌘⇧E / ⌃↑)",
                                          isActive: isOverviewActive,
                                          action: onOverview)
                // R00d：拼图按钮直连插件中心卡片（目录同步/查重已各有独立入口）。
                FFFinderGlassCircleButton(systemName: "puzzlepiece.extension",
                                          tooltip: "插件中心",
                                          action: onPlugins)
                // N06：任务环替代窗口底部的整条 TaskProgressBar。
                // 放在齿轮左侧：状态类入口（任务）永远比设置类入口更靠外。
                FFTaskRingButton(isPanelOpen: taskPanelShown) {
                    taskPanelShown.toggle()
                }
                .popover(isPresented: $taskPanelShown, arrowEdge: .top) {
                    FFTaskPopoverSwiftUIView()
                }
                // N06：齿轮左键 = 快捷面板（浅色/深色/自动 + 隐藏文件 + 玻璃档位），
                // 第四行才是「打开完整设置…」。右击 / ⌘, 仍直达完整设置卡。
                FFFinderGlassCircleButton(systemName: "ellipsis",
                                          tooltip: "更多（快捷设置 / 打开完整设置 ⌘,）",
                                          isActive: quickSettingsShown,
                                          action: { quickSettingsShown.toggle() })
                    .popover(isPresented: $quickSettingsShown, arrowEdge: .top) {
                        FFSettingsQuickPopover(
                            onOpenFullSettings: {
                                quickSettingsShown = false
                                onOpenFullSettings()
                            },
                            onTogglePaneMode: {
                                quickSettingsShown = false
                                onTogglePaneMode()
                            }
                        )
                    }
            }
            // M5（Plan 09.1）：与左簇同一份口径 —— 呼吸带画在 bounds 之外（宿主不裁切），
            // 不用 padding 撑高内容，否则会撑破「内容高度 == 30pt 控件带」的硬契约。
        }
    }
}

extension FFTopBarRightClusterView {
    /// Q03：顶栏搜索圆钮**原地**展开成输入胶囊（不弹居中浮层、不新开窗口）。
    ///
    /// 宽度 264pt（窄窗 196pt）：够放下「玻璃」「发票」这类两三个词，
    /// 又不会把药丸轨挤到看不见 —— 展开时右宿主变宽，药丸轨按剩余宽度自动收缩。
    fileprivate var searchCapsule: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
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
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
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

