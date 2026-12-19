import SwiftUI
import AppKit

/// Wave 1 · 全窗唯一底坞的五态视图（常驻结构，零重建）。
///
/// 三条与旧实现的结构性差别：
///
/// ① **只有一个 `GlassEffectContainer`，间距 4**（`FFUnifiedDockSurface.glassContainerSpacing`）。
///    旧值 8 让药丸与圆钮之间留出一段没有玻璃覆盖的缝，相邻件的融合桥拉不出连续折射。
///
/// ② **展开详情是内容面板层，禁用 `.glassEffect`**。
///    SSOT 第 2 节把它定成「高实度语义表面」（浅 #FFFFFF / 深 #22262F、20pt 连续曲率、
///    1pt 语义描边、统一柔和投影）。旧实现给它挂 `.regular.interactive()` 玻璃，
///    四角因此必然出现暗角、底部列表文字从卡面透上来 —— 这是玻璃材质在内容面板上的
///    物理属性，不是参数没调好。
///
/// ③ **双层玻璃垂直间距 >= 10pt**（AI 规则条 ↔ 输入栏、预览胶片条 ↔ 媒体控制栏）。
///    高度写死在 `FFUnifiedDockMetrics.ruleStripGap`，视图不许自己写第二份。
struct FFWindowDockView: View {

    /// 整条底坞**唯一**的玻璃命名空间（所有 `glassEffectID` 都挂它）。
    @Namespace var dockNamespace

    /// 强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject var model: FFBottomDockViewModel
    /// **W4B-0.12**：胶片轨的异步缩略图缓存必须是 `@ObservedObject`。
    ///
    /// 根因：`FFWindowDockSpecialCards.thumbnails` 是个计算属性（`{ .shared }`），
    /// 读它不会建立任何订阅。`FFDedupThumbnailLoader` 在后台解码完成后调 `objectWillChange`，
    /// 但本视图没订阅 → SwiftUI 永远不重绘 → 未命中缓存的胶片帧**永久停在 "photo" 占位图标**。
    /// 现在作为 `@ObservedObject` 持有同一实例，异步回填后胶片轨自动刷新。
    /// 跨 extension（`FFWindowDockSpecialCards` 的胶片轨）读取，故为 internal。
    @ObservedObject var thumbnails = FFDedupThumbnailLoader.shared
    /// 跨 extension（`FFWindowDockPieces` / `FFWindowDockOverlays`）共用，故为 internal。
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    /// W5-0.2：外观真源（不再读 `model.isDark`）。
    @Environment(\.colorScheme) var colorScheme

    /// 业务出口（引用类型，宿主与视图持有同一实例）。
    var callbacks: FFBottomDockV2Callbacks

    init(model: FFBottomDockViewModel, callbacks: FFBottomDockV2Callbacks) {
        self.model = model
        self.callbacks = callbacks
    }

    @State var overflowOpen = false
    @State var moveToOpen = false
    @State var overflowRulesOpen = false
    @State var aiDraft = ""
    @FocusState var aiFocused: Bool
    @FocusState var filterFocused: Bool

    /// **W5-0.2**：`isDark` 改读 `@Environment(\.colorScheme)`。
    ///
    /// 旧实现读 `model.isDark` —— 那个布尔由外部手动同步，一旦外观切换或视图复用
    /// 时没同步上，深色模式下 `expandedCard` 的 `expandedSurfaceColor(isDark:)` 会回退成
    /// 浅色 `#FFFFFF`，于是「深色底坞里的展开卡是一张刺眼实心白卡，白图标白底全看不见」。
    /// 环境值由 SwiftUI 自己维护，不存在失同步的可能。
    var isDark: Bool { colorScheme == .dark }

    /// 主药丸下限（纯函数，单测直接断言窄卡不溢出）。
    ///
    /// **W6-0A.5**：`min(220, max(140, slotWidth - 固定占用))`。
    /// 固定占用 = 粘贴钮 + aiOrb + 两道间隙 —— 剩下的才是主药丸能占的宽度。
    static func mainPillMinWidth(slotWidth: CGFloat) -> CGFloat {
        let orbs = FFUnifiedDockMetrics.orbSize + FFUnifiedDockMetrics.aiOrbSize
            + FFUnifiedDockMetrics.orbGap * 2
        let available = slotWidth - orbs
        return min(220, max(140, available))
    }
    var labelColor: Color { Color(nsColor: FFUnifiedDockSurface.labelColor(isDark: isDark)) }
    var secondaryColor: Color { Color(nsColor: FFUnifiedDockSurface.secondaryLabelColor(isDark: isDark)) }
    var accentColor: Color { Color(nsColor: accentStore.color) }
    var aiPurple: Color { Color(nsColor: FFDesign.Color.aiAccent) }
    /// 删除红：固定 sRGB，绝不用语义 `Color.red`（离屏渲染下会解析成强调色，白底白图标）。
    var dangerColor: Color {
        Color(nsColor: FFDesign.Color.srgb(1.0, 59.0 / 255.0, 48.0 / 255.0, alpha: 1))
    }

    // MARK: - 根：唯一容器

    var body: some View {
        // **W5-0.1**：**移除最外层单一 `GlassEffectContainer`**。
        //
        // 旧实现把整个 `dockContent` 包在一个容器里，于是带紫色 tint 的 `aiOrb` 与主药丸、
        // 粘贴/复制/剪切/删除/分享圆钮、预览胶片轨共处同一玻璃融合域 ——
        // `GlassEffectContainer` 会把成员形状的 tint 互相合成，深色实拍图里整条底坞被染成暗紫。
        //
        // 现在：中性玻璃元素各自成组（与 `aiOrb` 分组放在 `HStack` 里），
        // `aiOrb` 独立在容器之外自带 tint，紫色再没有合成通路。
        GeometryReader { proxy in
            dockContent(availableHeight: contentHeight(in: proxy.size))
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// 宿主给的高度扣掉 `dockCanvas()` 的上下透明内衬，就是「内容真正能用」的那一段。
    func contentHeight(in size: CGSize) -> CGFloat {
        size.height - FFUnifiedDockMetrics.canvasTopInset - FFUnifiedDockMetrics.canvasBottomInset
    }

    /// 按能力 + 五态分派。**全部**在同一个容器内部切换，容器本身不参与条件编译。
    @ViewBuilder
    func dockContent(availableHeight: CGFloat) -> some View {
        switch model.capability {
        case .none:
            EmptyView()
        case .dedupBatch:
            dedupDock
        case .folderSync:
            syncDock
        case .tagWorkbench:
            tagDock
        case .preview(let mode):
            previewDock(mode: mode)
        case .folder, .search, .aiOrganize:
            folderLikeDock(availableHeight: availableHeight)
        }
    }

    /// 目录卡 / 搜索卡 / AI 卡共用的五态（SSOT：搜索卡 100% 复用目录底坞）。
    @ViewBuilder
    func folderLikeDock(availableHeight: CGFloat) -> some View {
        switch model.state {
        case .focusedIdle: focusedIdleRow
        case .focusedSelected: focusedSelectedRow
        case .expanded: expandedCard(availableHeight: availableHeight)
        case .aiCommand: aiCommandStack
        case .filtering: filteringRow
        }
    }

    /// **P14-B2**：底坞中性玻璃组唯一容器出口。
    /// 供 `focusedIdleRow` 与 `focusedSelectedRow` 共用，既保证两态均具液态玻璃融合与紫球隔离，
    /// 又守住 `FFPlan10CGatesTests` 对本文件唯一 `GlassEffectContainer(` 的结构门禁。
    @ViewBuilder
    private func neutralDockGlassGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing) {
            content()
        }
    }

    // MARK: - 态 1 · 焦点卡无选中：44pt 主药丸 +（粘贴?）+ ✦

    var focusedIdleRow: some View {
        // **W5-0.1**：中性玻璃元素成组放进局部容器，`aiOrb` **留在容器外**。
        //
        // `GlassEffectContainer` 会把同一容器内成员形状的 tint 互相合成：
        // 紫色 aiOrb 与主药丸/动作圆钮同域时，整组都会被染上一层暗紫（深色下尤其明显）。
        // 拆成「左侧中性组 + 右侧独立 aiOrb」后，紫色没有任何合成通路。
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            neutralDockGlassGroup {
                focusedIdlePillAndOrbs
            }
            if model.capability != .search { aiOrb(size: FFUnifiedDockMetrics.aiOrbSize) }
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// 空闲态的中性元素（主药丸 + 可选粘贴圆钮），不含 aiOrb。
    @ViewBuilder
    private var focusedIdlePillAndOrbs: some View {
        HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            mainPill(tap: { if model.capability != .search { callbacks.expand() } }) {
                HStack(spacing: 10) {
                    directoryGlyph
                    Text(model.capability == .search ? "请选择搜索结果" : model.countText)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
            }
            // Wave 4C · W4C-9 #14：**空闲态主药丸必须有宽度上限**。
            //
            // `mainPill` 内部无条件 `.frame(maxWidth: .infinity)`，在 630pt 宽卡里
            // 会拉成一条 75% 空心的长条 —— 而 `focusedIdle` 只显示「57 项 · 33 GB 可用」
            // 这一小段文字，拉伸之后整条读作「底坞坏了」。
            // 夹在 220…360 并居中：内容自适应、但不空心。
            // **W6-0A.5**：下限按**实际槽宽**夹紧，不再写死 220。
            //
            // 窄卡（380–430pt）且剪贴板有文件时，「主药丸(220) + 粘贴钮(38) + aiOrb(40)
            // + 两道 6pt 间隙」= 310pt 已经超过可用槽宽，紫球直接顶出卡片右边框。
            // 下限改为 `min(220, max(140, slotAvailable))`，保证三件套永远装得进卡片。
            .frame(minWidth: Self.mainPillMinWidth(slotWidth: model.cardWidth),
                   maxWidth: 360)
            if model.capability != .search && model.hasClipboardFiles {
                orbButton(symbol: FFDockActionCatalog.symbol(for: .paste),
                          help: "粘贴到当前目录 (⌘V)",
                          tint: accentColor,
                          size: FFUnifiedDockMetrics.orbSize,
                          identifier: "unifiedDock.orb.paste",
                          glassID: FFDockGlassUnitID.action(.paste)) { callbacks.action(.paste) }
            }
        }
    }

    // MARK: - 态 2 · 焦点卡选中态：缩略图主药丸 + 动态圆钮群

    var focusedSelectedRow: some View {
        let actions = callbacks.forSelection(in: model)
        // **P14-B1（P0）**：与 `focusedIdleRow` 同口径 —— 中性玻璃元素（主药丸 + 非 AI 圆钮）
        // 放进唯一 `GlassEffectContainer(spacing: 4)` 拉出液态融合桥，
        // `aiOrb` 独立留在容器外，杜绝紫色 tint 渗染整条底坞。
        return HStack(spacing: FFUnifiedDockMetrics.orbGap) {
            neutralDockGlassGroup {
                HStack(spacing: FFUnifiedDockMetrics.orbGap) {
                    mainPill(tap: { actions.expand() }) {
                        HStack(spacing: 10) {
                            thumbnailStack
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.nameText)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(labelColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(model.subText)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(secondaryColor)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    ForEach(Array(model.slots.enumerated()), id: \.offset) { _, slot in
                        switch slot {
                        case .action(let action):
                            if action == .moveTo {
                                moveToOrb(size: FFUnifiedDockMetrics.orbSize)
                            } else {
                                orbButton(symbol: FFDockActionCatalog.symbol(for: action),
                                          help: FFDockActionCatalog.title(for: action),
                                          tint: action == .trash ? dangerColor : labelColor,
                                          size: FFUnifiedDockMetrics.orbSize,
                                          identifier: "unifiedDock.orb.\(action.rawValue)",
                                          glassID: FFDockGlassUnitID.action(action)) {
                                    actions.action(action)
                                }
                            }
                        case .overflow:
                            overflowOrb(size: FFUnifiedDockMetrics.orbSize)
                        case .ai:
                            EmptyView()
                        }
                    }
                }
            }
            if model.slots.contains(where: { if case .ai = $0 { return true }; return false }) {
                aiOrb(size: FFUnifiedDockMetrics.aiOrbSize)
            }
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 态 3 · 展开详情（纯实度语义卡面，禁 glassEffect）

    /// 展开详情卡。
    ///
    /// HIG 分层：这是**内容面板层**而不是悬浮控制层。它承载多行元数据、7 色标签、注释框，
    /// 任何通透材质都会让下方列表文字透上来与之叠印。因此这里：
    ///   · 不挂 `.glassEffect`；
    ///   · 用 `expandedSurfaceColor`（浅纯白 / 深 #22262F，alpha 0.94）做实底；
    ///   · 20pt 连续曲率 + 1pt 语义描边 + 统一柔和投影；
    ///   · `.clipShape` 把「内容 + 背衬」整体裁到同一条路径（三层共用，角上不留第二道边）。
    func expandedCard(availableHeight: CGFloat) -> some View {
        let target = model.expandedContentHeight(available: availableHeight)
        let callbacks = self.callbacks.forSelection(in: model)
        let request = model.commentRequest
        let radius = FFUnifiedDockMetrics.expandedGlassRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return FFBottomDockInspectorView(
            model: model,
            content: model.inspectorContent,
            thumbnail: model.inspectorThumbnail,
            thumbEdge: Binding(
                get: { model.inspectorThumbEdge },
                set: { callbacks.thumbEdgeChange($0) }
            ),
            cardWidth: model.cardWidth,
            activeTagColors: model.inspectorActiveTags,
            comment: model.inspectorComment,
            availableHeight: target,
            onCollapse: { callbacks.collapse() },
            onToggleTag: { if model.commentRequest == request { callbacks.toggleTag($0) } },
            onCommitComment: { if model.commentRequest == request { callbacks.commitComment($0) } },
            onQuickLook: { callbacks.openPreviewCard([], 0) },
            onLocateResult: { callbacks.locateResult() },
            onRename: { if model.commentRequest == request { callbacks.rename($0) } },
            onAction: { callbacks.action($0) },
            onAI: { callbacks.openAI() },
            onKillSwitch: { callbacks.killSwitch() },
            onMoveTarget: { callbacks.moveTo($0) },
            onChooseFolder: { callbacks.chooseFolder() }
        )
        .frame(height: target, alignment: .top)
        .background(shape.fill(Color(nsColor: FFUnifiedDockSurface.expandedSurfaceColor(isDark: isDark))))
        .clipShape(shape)
        .overlay(shape.strokeBorder(
            Color(nsColor: FFUnifiedDockSurface.expandedEdgeColor(isDark: isDark)),
            lineWidth: 1))
        .ffElevationShadow(.floating, isDark: isDark)
        .dockCanvas()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    // MARK: - 态 4 · AI：26pt 规则条 + 10pt 间距 + 44pt 输入条

    /// 双层玻璃（规则条 ↔ 输入栏），垂直间距 `ruleStripGap = 10pt`（硬门槛）。
    var aiCommandStack: some View {
        VStack(spacing: FFUnifiedDockMetrics.ruleStripGap) {
            ruleStrip
            aiBar
        }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }

    func submitAI() {
        let trimmed = aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        callbacks.aiSubmit(trimmed)
    }

    // MARK: - 态 5 · 卡内 ⌘F 原地过滤

    var filteringRow: some View {
        HStack(spacing: 9) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accentColor)
            TextField(model.filterPlaceholder, text: $model.filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(labelColor)
                .focused($filterFocused)
                .onSubmit { callbacks.filterPromote() }
                .onExitCommand { callbacks.filterDismiss() }
                .onChange(of: model.filterText) { _, newValue in callbacks.filterChange(newValue) }
                .accessibilityIdentifier("unifiedDock.filterField")
            if !model.filterText.isEmpty {
                Text("\(model.filterMatchCount) 项")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .monospacedDigit()
                    .accessibilityIdentifier("unifiedDock.filterCount")
            }
            Button { callbacks.filterPromote() } label: {
                HStack(spacing: 4) {
                    Text("搜索卡片")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help("在独立搜索卡片中打开（↵）")
            .accessibilityIdentifier("unifiedDock.filterPromote")
            Button { callbacks.filterDismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("退出筛选 (Esc)")
            .accessibilityIdentifier("unifiedDock.filterClose")
        }
        .padding(.leading, FFUnifiedDockMetrics.pillLeadingInset)
        .padding(.trailing, 8)
        .frame(height: FFUnifiedDockMetrics.pillHeight)
        .glassEffect(.regular.interactive(), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(accentColor.opacity(0.42), lineWidth: 0.8))
        .glassEffectID(FFDockGlassUnitID.filter, in: dockNamespace)
        .onAppear { filterFocused = true }
        .dockCanvas()
        .frame(maxWidth: .infinity, alignment: .center)
    }
}
