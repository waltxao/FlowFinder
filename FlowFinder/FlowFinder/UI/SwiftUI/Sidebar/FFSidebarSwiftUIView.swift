import SwiftUI
import AppKit
import Defaults

/// T09 · 侧栏 SwiftUI 视图（绞杀者薄壳的「皮」）。
///
/// 视觉口径（用户 2026-11-27 裁定，逐条对应）：
/// ① 独立 14pt 圆角悬浮玻璃卡 —— Plan 10C-R2 · T1 起**铺满侧栏列**：
///    12pt 的窗口呼吸带由窗口层（mainSplitView 约束）提供，
///    右侧 10pt 缝由舞台 leading 约束提供，本视图不再自己缩进（见 FFSidebarMetrics）。
/// ② 无紫色大标题 —— 品牌区整块删除，首个分区直接起；
/// ③ 标签改为 7pt 彩色圆点 + 干净文字 —— 彻底去掉实心彩底药丸；
/// ④ Drop Stack 用柔和玻璃虚线框 —— 去掉原来的硬白实线框。
///
/// 布局真源是 `FFSidebarLayout`：本视图只按它给的 rect 摆放，命中层读同一份，
/// 因此「看得见的行」与「点得中的区域」逐像素重合。
/// **W9B-4.3**：分区布局变化回调的持有盒。
///
/// 为什么需要盒子：`FFSidebarHostingView.init` 里 `super.init` 之前不能捕获 `self`，
/// 而回调又必须在 `super.init` 之后才能安全指向宿主 —— 用一个 class 盒子做中转，
/// 宿主先建盒、`super.init` 后再填 `onChange`，视图只持盒不持宿主。
final class FFSidebarSectionLayoutBox {
    var onChange: (() -> Void)?
    init() {}
}

struct FFSidebarSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject var model: FFSidebarViewModel
    /// **W7-6**：分区折叠/隐藏态（与 `Defaults` 双向同步；`FFSidebarLayout.compute` 读同一份）。
    @Default(.sidebarCollapsedSections) private var collapsedSectionRaw: [String]
    @Default(.sidebarHiddenSections) private var hiddenSectionRaw: [String]
    @Default(.sidebarHighlightStyle) private var sidebarHighlightStyle
    @State private var collapsedSections: Set<String> = []
    @State private var hiddenSections: Set<String> = []
    @State private var hoveredSectionID: String? = nil
    /// **W9B-4.3**：分区折叠/隐藏后通知宿主重算布局（由 `FFSidebarHostingView` 注入的盒子）。
    var sectionLayoutBox: FFSidebarSectionLayoutBox?

    /// **W9B-4.3**：分区布局变化回调（宿主经 `sectionLayoutBox` 注入；此别名便于外部直接赋值）。
    var onSectionLayoutChanged: (() -> Void)? {
        get { sectionLayoutBox?.onChange }
        set { sectionLayoutBox?.onChange = newValue }
    }

    /// 便捷触发（盒子为空时静默跳过）。
    private func notifySectionLayoutChanged() {
        onSectionLayoutChanged?()
    }
    /// Plan 10C-R3 · D1：宿主高度与几何快照都改读模型 — 构造入参已删除。
    ///
    /// 旧实现是 `let hostHeight: CGFloat` / `let layout: FFSidebarLayout` 两个值型入参，
    /// 于是「高度或几何变了」只能靠宿主重灌整棵 rootView 送进去，在 `layout()` 同步栈里
    /// 触发 `_postWindowNeedsUpdateConstraints` 崩掉。现在两个都是 `@Published`，
    /// 宿主只写模型，SwiftUI 自己 diff。
    private var hostHeight: CGFloat { model.hostHeight }
    private var layout: FFSidebarLayout { model.layout }
    /// G03：行图标与墨迹色要按外观选（深色下不能沿用浅色墨），因此显式读环境。
    @Environment(\.accessibilityReduceMotion) private var reduceIconMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let liveWidth = max(1, geo.size.width)
            let liveHeight = geo.size.height > 1 ? geo.size.height : hostHeight
            ZStack(alignment: .topLeading) {
                cardBackground
                contentLayer(liveWidth: liveWidth, liveHeight: liveHeight)
                dropStackLayer(liveWidth: liveWidth, liveHeight: liveHeight)
            }
            .frame(width: liveWidth, height: liveHeight, alignment: .topLeading)
        }
        // 始终顶左贴齐 NSHostingView 全尺寸，宽度由 GeometryReader 同步驱动，
        // 彻底消除拖动调宽时 1 帧异步重算间隙导致的行/图标水平抖动。
        .onAppear { syncSectionsFromDefaults() }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - 访达通栏侧边栏背景

    /// 现代 macOS 访达样式：整列磨砂背板与右侧 0.5pt 发丝分隔线已由 `SidebarView`
    /// 的全高 `FFFinderSidebarBackdropView` 统一绘制（从 y=0 贴顶延伸至底边），
    /// 这里不再叠画 14pt 圆角悬浮卡片与外投影，消除「原版悬浮卡片」观感。
    private var cardBackground: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 内容区（分区标题 + 行），裁剪到可滚动视口

    private func contentLayer(liveWidth: CGFloat, liveHeight: CGFloat) -> some View {
        let liveInnerX = FFSidebarMetrics.outerInset + FFSidebarMetrics.contentInset
        let liveInnerW = max(0, liveWidth - liveInnerX * 2)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(layout.sectionHeaderFrames.enumerated()), id: \.offset) { index, rect in
                sectionHeader(title: headerTitle(index))
                    .frame(width: liveInnerW, height: rect.height, alignment: .leading)
                    .offset(x: liveInnerX, y: (liveHeight - rect.maxY).rounded())
            }

            ForEach(Array(model.favorites.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.favoriteFrames, index) {
                    favoriteRow(row)
                        .frame(width: liveInnerW, height: rect.height, alignment: .leading)
                        .offset(x: liveInnerX, y: (liveHeight - rect.maxY).rounded())
                }
            }

            ForEach(Array(model.places.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.placeFrames, index) {
                    placeRow(row)
                        .frame(width: liveInnerW, height: rect.height, alignment: .leading)
                        .offset(x: liveInnerX, y: (liveHeight - rect.maxY).rounded())
                }
            }

            ForEach(Array(model.tags.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.tagFrames, index) {
                    tagRow(row)
                        .frame(width: liveInnerW, height: rect.height, alignment: .leading)
                        .offset(x: liveInnerX, y: (liveHeight - rect.maxY).rounded())
                }
            }

            ForEach(Array(model.smartFolders.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.smartFolderFrames, index) {
                    smartFolderRow(row)
                        .frame(width: liveInnerW, height: rect.height, alignment: .leading)
                        .offset(x: liveInnerX, y: (liveHeight - rect.maxY).rounded())
                }
            }

            // H05：收藏区行间插入线 —— 拖到两行接缝时在这里画一条 2pt 主色线。
            if let line = favoriteInsertionLine() {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color(nsColor: accentStore.color))
                    .frame(width: max(0, liveInnerW - 8), height: 2)
                    .offset(x: liveInnerX + 4, y: (liveHeight - line.maxY).rounded())
                    .allowsHitTesting(false)
            }
        }
        .frame(width: liveWidth, height: liveHeight, alignment: .topLeading)
        .transaction { $0.animation = nil }
        .opacity(model.isWindowActive ? 1.0 : 0.78)
        .mask(
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .frame(width: liveInnerW, height: layout.contentViewport.height)
                    .offset(x: liveInnerX, y: (liveHeight - layout.contentViewport.maxY).rounded())
            }
            .frame(width: liveWidth, height: liveHeight, alignment: .topLeading)
        )
    }

    // MARK: - 暂存篮（轻拟物跨沿探出口袋 + macOS 桌面式堆叠缩略图）

    /// 文字独立于前片，开合不改变命中区域或文字透视。
    private func basketCoverWidth(_ width: CGFloat) -> CGFloat {
        min(width - 16, min(132, max(102, (width * 0.58).rounded())))
    }

    private func basketPocket(width: CGFloat, compact: Bool, opening: Bool, targeted: Bool) -> some View {
        let dark = colorScheme == .dark
        let tint = Color(nsColor: accentStore.color)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 15,
                                           bottomTrailingRadius: 15, topTrailingRadius: 9, style: .continuous)
        return shape.fill(.thinMaterial)
            .overlay(shape.fill(LinearGradient(
                colors: [tint.opacity((targeted ? FFDesignTokens.Light.interaction : .ambient).alpha(dark)),
                         tint.opacity(FFDesignTokens.Light.header.alpha(dark))],
                startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay {
                if !compact, let path = model.dropStackPaths.first {
                    FFAsyncThumbnailView(path: path, size: CGSize(width: basketCoverWidth(width), height: 94), inStack: true)
                        .padding(24)
                        .compositingGroup()
                        .blur(radius: 16).opacity(dark ? 0.52 : 0.44)
                        .offset(y: -38)
                        .frame(width: width, height: 49)
                        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
                        .mask {
                            LinearGradient(colors: [.clear, .white, .white, .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: basketCoverWidth(width))
                        }
                        .clipShape(shape)
                }
            }
            .overlay(shape.strokeBorder(LinearGradient(
                colors: [.white.opacity(dark ? 0.36 : 0.98), .white.opacity(dark ? 0.08 : 0.44),
                         .black.opacity(dark ? 0.30 : 0.09)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1))
            .overlay(alignment: .top) {
                Capsule().fill(Color.primary.opacity(dark ? 0.19 : 0.12))
                    .frame(width: 26, height: 2).padding(.top, 5)
            }
            .frame(width: width, height: compact ? 48 : 49)
            .shadow(color: .black.opacity(dark ? 0.22 : 0.08), radius: 3, y: -1)
            .rotation3DEffect(.degrees(opening ? -23 : 0), axis: (x: 1, y: 0, z: 0),
                              anchor: .bottom, perspective: 0.10)
            .animation(reduceIconMotion ? nil : .easeInOut(duration: 0.22), value: opening)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func dropStackLayer(liveWidth: CGFloat, liveHeight: CGFloat) -> some View {
        let rect = layout.dropStackFrame
        if !rect.isEmpty && !model.showsToolPage {
            let isDark = colorScheme == .dark
            let compact = rect.height <= FFSidebarMetrics.dropStackCompactHeight + 0.5
            let isHovered = model.hoveredRowID == FFSidebarHostingView.dropStackIdentity
            let isDropTarget = model.dropTargetRowID == FFSidebarHostingView.dropStackIdentity
            let opening = !reduceIconMotion && (isDropTarget || (isHovered && model.isWindowActive))
            let cardWidth = max(60, liveWidth - 18)
            let totalHeight = max(54, compact ? rect.height - 6 : rect.height)
            let inline = model.basketExpanded && !model.dropStackNames.isEmpty
            let protrusion: CGFloat = compact || inline ? 0 : 20
            let shellHeight = max(54, totalHeight - protrusion)
            let accentColor = Color(nsColor: accentStore.color)
            let active = model.isWindowActive

            let shell = RoundedRectangle(cornerRadius: 15, style: .continuous)
            ZStack(alignment: .bottom) {
                shell.fill(.thinMaterial)
                    .overlay(shell.fill(accentColor.opacity((isDropTarget ? FFDesignTokens.Light.interaction : .ambient).alpha(isDark))))
                    .overlay(shell.strokeBorder(
                        LinearGradient(colors: [.white.opacity(isDark ? 0.28 : 0.86),
                                                accentColor.opacity(0.14)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1))
                    .overlay(shell.inset(by: 5).fill(LinearGradient(colors: [.black.opacity(isDark ? 0.15 : 0.055), .clear], startPoint: .top, endPoint: .center)))
                    .frame(width: cardWidth, height: shellHeight)
                    .animation(reduceIconMotion ? nil : .easeInOut(duration: 0.24), value: inline)
                    .shadow(color: .black.opacity(isDark ? 0.21 : 0.105), radius: 3.5, y: 1.5)

                if inline {
                    FFInlineBasketList(height: totalHeight, width: cardWidth, model: model)
                        .padding(.bottom, 44)
                        .transition(.identity)

                } else if !compact && !model.dropStackNames.isEmpty {
                    fanStackView(cardWidth: cardWidth, opening: opening)
                        .saturation(active ? 1.0 : 0.25)
                        .frame(width: max(48, cardWidth - 10), height: totalHeight - 8, alignment: .top)
                        .compositingGroup()
                        .mask {
                            // End the sharp image at the lip. Only the blurred copy enters the pocket.
                            VStack(spacing: 0) {
                                Color.white
                                Color.clear.frame(height: 40)
                            }
                            .padding(.top, -12)
                            .padding(.horizontal, -10)
                        }
                        .padding(.bottom, 8)
                } else if !compact && isDropTarget {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.62))
                        .padding(.bottom, 62)
                }
                if inline {
                    Button { model.onToggleBasket?() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "tray").font(.system(size: 13, weight: .medium))
                            Text("收起暂存篮").font(.system(size: 12, weight: .medium))
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .frame(width: cardWidth, height: 38)
                        .background(.regularMaterial, in: UnevenRoundedRectangle(bottomLeadingRadius: 15, bottomTrailingRadius: 15, style: .continuous))
                        .overlay(alignment: .top) { Rectangle().fill(Color.secondary.opacity(0.16)).frame(height: 0.5) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("收起暂存篮（Esc）")
                } else {
                    basketPocket(width: cardWidth, compact: compact, opening: opening, targeted: isDropTarget)
                    basketLabel(compact: compact, targeted: isDropTarget, active: active)
                        .padding(.horizontal, 11)
                        .frame(width: cardWidth, height: compact ? 42 : 38)
                        .allowsHitTesting(false)
                }
                if isDropTarget {
                    shell.strokeBorder(accentColor.opacity(0.85), lineWidth: 1.5)
                        .frame(width: cardWidth, height: shellHeight)
                        .ffSurfaceLight(accentColor, level: .interaction, dark: isDark)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: cardWidth, height: totalHeight, alignment: .bottom)

            .accessibilityIdentifier(inline ? "sidebar.dropStack.inline" : (compact ? "sidebar.dropStack.compact" : "sidebar.dropStack.expanded"))
            .opacity(active ? 1.0 : 0.84)
            .offset(
                x: ((liveWidth - cardWidth) * 0.5).rounded(),
                y: (liveHeight - rect.maxY + (rect.height - totalHeight) * 0.5).rounded()
            )
            // Keep the native scroll viewport at its final origin during expansion.
            .transaction { $0.animation = nil }
        }
    }

    private func basketLabel(compact: Bool, targeted: Bool, active: Bool) -> some View {
        let count = model.dropStackNames.count
        return HStack(spacing: 7) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            if compact {
                VStack(alignment: .leading, spacing: 1) {
                    Text("暂存篮").font(.system(size: 12, weight: .semibold))
                    Text("拖入文件暂存").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            } else if targeted {
                Text("松开放入暂存篮").font(.system(size: 12, weight: .semibold))
            } else {
                if model.dropStackMissingCount > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(active ? Color.red : Color.secondary)
                }
                Text(model.dropStackNames.first ?? "暂存篮")
                    .font(.system(size: 12, weight: .semibold))
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if count > 1 {
                    Text("\(count) 项")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.065), in: Capsule())
                        .fixedSize()
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            if compact || targeted { Spacer(minLength: 0) }
        }
        .lineLimit(1)
    }

    /// 跨沿探出式 macOS 桌面文件堆叠缩略图：按侧栏列宽自适应铺展，最多 3 层错落叠放，
    /// 顶部跨过口袋上沿探出约 16pt，下半截插进前挡板后方。
    private func fanStackView(cardWidth: CGFloat, opening: Bool) -> some View {
        let isDark = colorScheme == .dark
        let count = min(model.dropStackNames.count, 3)
        let shadowColor = Color.black.opacity(isDark ? 0.50 : 0.24)
        let heroW = basketCoverWidth(cardWidth)
        let heroH: CGFloat = 94
        let spread = min(34, max(14, ((cardWidth - heroW) * 0.46 + 10).rounded()))

        func cardTransform(for index: Int) -> (angle: Double, x: CGFloat, y: CGFloat, scale: CGFloat, z: Double, opacity: Double) {
            switch count {
            case 1:
                return (0, 0, 10, 1.0, 3, 1.0)
            case 2:
                return index == 0
                    ? (2.5, spread * 0.35, 4, 1.0, 3, 1.0)
                    : (-6, -spread * 0.65, 10, 0.88, 2, 0.94)
            default:
                switch index {
                case 0: return (0, 0, 12, 1.0, 3, 1.0)
                case 1: return (8, spread, 7, 0.86, 2, 0.94)
                default: return (-8, -spread, 7, 0.84, 1, 0.90)
                }
            }
        }

        return ZStack(alignment: .top) {
            ForEach(Array(0..<count).reversed(), id: \.self) { index in
                let t = cardTransform(for: index)
                let itemPath = model.dropStackPaths.indices.contains(index) ? model.dropStackPaths[index] : nil
                Group {
                    if let itemPath {
                        FFAsyncThumbnailView(path: itemPath, size: CGSize(width: heroW, height: heroH), cornerRadius: 5, inStack: true)
                    } else {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isDark ? Color(white: 0.24) : Color.white)
                            .overlay(
                                Image(systemName: "doc")
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundStyle(.secondary)
                            )
                            .frame(width: heroW, height: heroH)
                    }
                }
                .shadow(color: shadowColor, radius: index == 0 ? 6.0 : 3.0, x: 0, y: index == 0 ? 3.0 : 1.5)
                .scaleEffect(t.scale)
                .rotationEffect(.degrees(t.angle))
                .offset(x: t.x * (opening ? 1.09 : 1), y: opening ? max(1, t.y - 6) : t.y)
                .animation(.easeInOut(duration: 0.24), value: opening)
                .opacity(t.opacity)
                .zIndex(t.z)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }

    // MARK: - 行视图

    private func sectionHeader(title: String) -> some View {
        // 对齐交互稿 v2 现代 macOS Finder 分区头：标题左对齐与行图标齐平，右侧放 + 钮与悬停/折叠才显现的 chevron。
        let isDark = colorScheme == .dark
        let sectionID = Self.sectionID(forTitle: title)
        let isCollapsed = collapsedSections.contains(sectionID)
        let isSectionHovered = model.hoveredSectionID == sectionID || hoveredSectionID == sectionID
        let titleColor = isDark
            ? Color.white.opacity(isSectionHovered ? 0.68 : 0.42)
            : Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0).opacity(isSectionHovered ? 0.68 : 0.44)
        return HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(titleColor)
                .lineLimit(1)
            Spacer(minLength: 4)
            // E04：标签与智能文件夹分区标题右侧的 + 新建钮（18×18 命中区）；「位置」分区尾 + → 连接服务器。
            if title == "标签" || title == "智能文件夹" || title == "位置" {
                addButton(for: title)
                    .opacity(isSectionHovered ? 1 : 0)
                    .animation(.easeOut(duration: 0.14), value: isSectionHovered)
            }
            // 10pt 右侧 chevron：展开朝下、折叠旋 -90°；静止隐藏，悬停或折叠时显现。
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.75))
                .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                .frame(width: 14, height: 14)
                .opacity((isSectionHovered || isCollapsed) ? 1 : 0)
                .animation(.smooth(duration: 0.18), value: isCollapsed)
                .animation(.easeOut(duration: 0.14), value: isSectionHovered)
        }
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredSectionID = sectionID
            } else if hoveredSectionID == sectionID {
                hoveredSectionID = nil
            }
        }
        .onTapGesture { toggleSection(sectionID) }
        // **W7-6**：右键支持「隐藏此分组」，与设置卡开关共用同一份真源。
        .contextMenu {
            Button("隐藏此分组") { hideSection(sectionID) }
            Button("自定义侧边栏分区…") { model.onCustomizeSidebarSections?() }
        }
    }

    /// 分区标题 → 持久化标识（与 `FFSidebarLayout.compute` 的 key 逐字一致）。
    static func sectionID(forTitle title: String) -> String {
        switch title {
        case "个人收藏": return "favorites"
        case "位置": return "places"
        case "标签": return "tags"
        case "智能文件夹": return "smartFolders"
        default: return title
        }
    }

    private func toggleSection(_ id: String) {
        var current = Defaults[.sidebarCollapsedSections]
        if let index = current.firstIndex(of: id) { current.remove(at: index) } else { current.append(id) }
        Defaults[.sidebarCollapsedSections] = current
        collapsedSections = Set(current)
        collapsedSectionRaw = current
        // **W9B-4.3**：立刻通知宿主重算布局（否则点击分区头要等下一次窗口事件才收起）。
        notifySectionLayoutChanged()
    }

    /// **W9B-4.3**：从 `Defaults` 同步折叠/隐藏态（`.onAppear` 用）。
    ///
    /// 旧实现只在 `toggleSection` 里写 `@State`，从不从持久化读回 —— 重启应用后
    /// 折叠态「还在 `Defaults` 里、但侧栏是展开的」，点一下反而把它再折一次。
    func syncSectionsFromDefaults() {
        collapsedSections = Set(Defaults[.sidebarCollapsedSections])
        hiddenSections = Set(Defaults[.sidebarHiddenSections])
    }

    private func hideSection(_ id: String) {
        var current = Defaults[.sidebarHiddenSections]
        if !current.contains(id) { current.append(id) }
        Defaults[.sidebarHiddenSections] = current
        hiddenSections = Set(current)
        hiddenSectionRaw = current
        // **W9B-4.3**：立刻通知宿主重算布局（隐藏分区即刻消失）。
        notifySectionLayoutChanged()
    }

    @ViewBuilder
    private func addButton(for title: String) -> some View {
        Button {
            switch title {
            case "标签": model.onAddTag?()
            case "位置": model.onAddServer?()
            default: model.onAddSmartFolder?()
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title == "标签" ? "新建标签" : (title == "位置" ? "连接服务器…" : "新建智能文件夹"))
    }

    private var solidAccentForegroundNSColor: NSColor {
        FFAccent.onAccentForeground(for: accentStore.color)
    }

    private var solidAccentForegroundColor: Color {
        Color(nsColor: solidAccentForegroundNSColor)
    }

    private func isSolidAccentSelected(path: String) -> Bool {
        model.isWindowActive && sidebarHighlightStyle == "accent" && isSelected(path: path)
    }

    private func favoriteRow(_ row: FFSidebarFavoriteRow) -> some View {
        let selected = isSelected(path: row.path)
        let solidAccent = isSolidAccentSelected(path: row.path)
        let lifted = !reduceIconMotion && !row.isMissing && model.isWindowActive &&
            (model.hoveredRowID == row.path || model.dropTargetRowID == row.path)
        return HStack(spacing: 8) {
            // Plan 10B-Fix · T4：「个人收藏」分区跟随主题色；系统蓝实底选中时切高对比前景色。
            rowIcon(path: row.path, isDirectory: true, accented: true,
                    overrideTint: solidAccent ? solidAccentForegroundNSColor : nil)
                .scaleEffect(lifted ? 1.06 : 1, anchor: .bottom)
                .offset(y: lifted ? -1 : 0)
                .animation(.easeOut(duration: 0.18), value: lifted)
                .opacity(row.isMissing ? 0.35 : 1.0)
            Text(row.name)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(solidAccent
                                 ? AnyShapeStyle(solidAccentForegroundColor)
                                 : (row.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.path))
    }

    private func placeRow(_ row: FFSidebarPlaceRow) -> some View {
        let selected = isSelected(path: row.path)
        let solidAccent = isSolidAccentSelected(path: row.path)
        return HStack(spacing: 8) {
            rowIcon(path: row.path, isDirectory: true, isNetwork: row.isNetwork,
                    overrideTint: solidAccent ? solidAccentForegroundNSColor : nil)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(solidAccent ? AnyShapeStyle(solidAccentForegroundColor) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !row.capacityText.isEmpty {
                    Text(row.capacityText)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(solidAccent ? AnyShapeStyle(solidAccentForegroundColor.opacity(0.88)) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .allowsTightening(true)
                }
                if row.usedFraction > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: Self.capacityBarRadius, style: .continuous)
                                .fill(solidAccent ? solidAccentForegroundColor.opacity(0.28) : Color.primary.opacity(0.10))
                            RoundedRectangle(cornerRadius: Self.capacityBarRadius, style: .continuous)
                                .fill(solidAccent ? solidAccentForegroundColor.opacity(0.92) : capacityBarColor(usedFraction: row.usedFraction))
                                .frame(width: max(2, geo.size.width * row.usedFraction))
                        }
                    }
                    .frame(height: Self.capacityBarHeight)
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            if row.canEject {
                Button {
                    model.onEjectVolume?(row.path)
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(solidAccent ? AnyShapeStyle(solidAccentForegroundColor.opacity(0.92)) : AnyShapeStyle(.secondary))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("安全推出「\(row.name)」")
            }
        }
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.path))
    }

    // MARK: - 容量条（H05）

    /// 进度条高 3pt、圆角 3pt（此前 2.5pt 的 `Capsule` 在 10pt 字号下细得像发丝）。
    static let capacityBarHeight: CGFloat = 3
    static let capacityBarRadius: CGFloat = 3
    /// 剩余不足 15%（已用 > 85%）转暖橙——满盘是唯一需要用户立刻行动的信号。
    static let capacityWarningThreshold: Double = 0.85

    /// 容量条颜色：激活态走**响应式**强调色（满盘转暖橙），窗口失活时去色为中性灰。
    func capacityBarColor(usedFraction: Double) -> Color {
        guard model.isWindowActive else {
            return Color.secondary.opacity(0.45)
        }
        if usedFraction > Self.capacityWarningThreshold {
            return Color(nsColor: FFDesign.Color.srgb(1.0, 0.584, 0.0))
        }
        return Color(nsColor: accentStore.color).opacity(0.75)
    }

    /// 标签行：7pt 彩色圆点 + 干净文字 + 右侧计数。**没有实心彩底药丸**。
    private func tagRow(_ row: FFSidebarTagRow) -> some View {
        let selected = isSelected(path: row.id)
        let solidAccent = isSolidAccentSelected(path: row.id)
        return HStack(spacing: 8) {
            Circle()
                .fill(tagColor(row.colorHex))
                .saturation(model.isWindowActive ? 1.0 : 0.0)
                .opacity(model.isWindowActive ? 1.0 : 0.65)
                .frame(width: FFSidebarMetrics.tagDotSize, height: FFSidebarMetrics.tagDotSize)
                .overlay(
                    Circle().strokeBorder(solidAccent
                                          ? solidAccentForegroundColor.opacity(0.45)
                                          : Color.primary.opacity(row.colorHex.isEmpty ? 0.30 : 0.12),
                                          lineWidth: FFGlassMetrics.hairlineWidth)
                )
                .frame(width: 16, height: 16, alignment: .center)
            Text(row.name)
                .font(.system(size: 13, weight: (row.isFiltered || selected) ? .medium : .regular))
                .foregroundStyle(solidAccent ? AnyShapeStyle(solidAccentForegroundColor) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if row.count > 0 {
                Text("\(row.count)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(solidAccent ? AnyShapeStyle(solidAccentForegroundColor.opacity(0.90)) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.id))
    }

    private func smartFolderRow(_ row: FFSidebarSmartFolderRow) -> some View {
        let selected = isSelected(path: row.url.path)
        let solidAccent = isSolidAccentSelected(path: row.url.path)
        return HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(solidAccent
                                 ? AnyShapeStyle(solidAccentForegroundColor.opacity(0.92))
                                 : (row.isReadable ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary)))
                .frame(width: 16, height: 16)
            Text(row.isReadable ? row.name : "\(row.name)（无法读取）")
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(solidAccent
                                 ? AnyShapeStyle(solidAccentForegroundColor)
                                 : (row.isReadable ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary)))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.url.path))
    }

    // MARK: - E04 选中高亮 / 悬停

    private func isSelected(path: String) -> Bool {
        guard let selected = model.selectedPath, !selected.isEmpty else { return false }
        return selected == path
    }

    /// 行底：默认现代 Finder 柔和灰（rgba(15,23,42,0.085) / 0.12），系统蓝模式用实心强调色 + 高对比前景；
    /// 8pt 圆角，悬停轻灰底，拖放落点保留 1.5pt 主色描边。
    @ViewBuilder
    private func rowHighlight(path: String) -> some View {
        let isDark = colorScheme == .dark
        let inactiveSelectedFill: Color = isDark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
        let selectedFill: Color = !model.isWindowActive
            ? inactiveSelectedFill
            : (sidebarHighlightStyle == "accent"
               ? Color(nsColor: accentStore.color)
               : (isDark
                  ? Color.white.opacity(0.12)
                  : Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0).opacity(0.085)))
        let hoverFill: Color = isDark
            ? Color.white.opacity(0.06)
            : Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0).opacity(0.045)
        ZStack {
            if isSelected(path: path) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selectedFill)
            } else if model.pressedRowID == path {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            } else if model.hoveredRowID == path {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hoverFill)
            } else {
                Color.clear
            }
            // F04：拖文件悬停落点 —— 1.5pt 主色圆角边框。
            if model.dropTargetRowID == path {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: accentStore.color).opacity(0.85), lineWidth: 1.5)
            }
        }
    }

    // MARK: - 图标与颜色

    /// 行图标：**统一一套绘制体系**，全部是 16pt 单色 SF Symbol（ink 归一化到同尺寸系统
    /// 文件夹的墨迹面积），颜色走 `FFStandardLocationIcon.resolvedColor(isDark:)` 的两档常量。
    ///
    /// G03A（2026-11-29 真机缺陷）：旧实现混了三种语言 ——
    /// 「桌面」是近黑实心 `desktopcomputer`、「文档 / 下载 / 应用程序」是细线灰、
    /// 「AI 生图 / Cline」是彩色实心文件夹图标（`NSWorkspace` 真实图标）。
    /// 同一列里粗细、填充、彩度三套标准，看起来像三批不同时代的东西拼在一起。
    /// 现在：形状仍按位置区分（8 枚标准位置 + 卷 / 文件夹 / 文件回退），
    /// 但**粗细、墨迹面积、颜色**只有一套 —— 逐行视觉重量相等，深浅两态都不会隐身。
    ///
    /// G03 第二半仍保留：外接卷未挂载 / 网络卷离线 / TCC 拒绝时，回退到
    /// internaldrive / externaldrive / server.rack，不再出现虚线小方框。
    /// Plan 10B-Fix · T4：着色分两档。
    ///
    /// - `accented == true`（**个人收藏**分区）：走 `accentStore.readableForeground()`，
    ///   跟随用户选的强调色。浅色下黄色 `#FFD60A` 直接画在近白卡面上只有约 1.4:1，
    ///   所以必须先压暗到 ≥4.5:1（readableForeground 就是干这个的），否则整列图标糊成亮黄。
    /// - `accented == false`（**位置**分区：磁盘卷 / 网络卷 / 废纸篓）：保持
    ///   `FFStandardLocationIcon.resolvedColor(isDark:)` 的中性灰 —— 卷是系统对象，
    ///   染成主题色会与「我的收藏」混成同一类，用户分不清哪些是盘、哪些是常用目录。
    @ViewBuilder
    private func rowIcon(path: String,
                         isDirectory: Bool,
                         isNetwork: Bool = false,
                         accented: Bool = false,
                         overrideTint: NSColor? = nil) -> some View {
        let isDark = colorScheme == .dark
        let effectiveAccented = accented && model.isWindowActive
        let ink = overrideTint ?? (effectiveAccented ? accentStore.readableForeground() : FFStandardLocationIcon.resolvedColor(isDark: isDark))
        if let standard = (effectiveAccented || overrideTint != nil)
            ? FFStandardLocationIcon.tintedIcon(forPath: path, side: 16, isDark: isDark, tint: ink)
            : FFStandardLocationIcon.icon(forPath: path, side: 16, isDark: isDark) {
            Image(nsImage: standard)
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
        } else {
            let symbol = Self.unifiedSymbol(isDirectory: isDirectory,
                                            isNetwork: isNetwork,
                                            path: path)
            // 04-2：全侧栏统一 16pt 单色 SF Symbols（移除 3D 拟物磁盘图标分支），
            // 个人收藏跟强调色，位置分区（内置盘/外接盘/iCloud/网络卷/废纸篓）保持中性灰。
            if let image = FFIconInk.matchedToFolder(
                symbolName: symbol,
                side: 16,
                color: ink
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                    .overlay(alignment: .bottom) {
                        if accented && symbol == "folder" {
                            let open = !reduceIconMotion && model.isWindowActive &&
                                (model.hoveredRowID == path || model.dropTargetRowID == path)
                            RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                                .fill(Color(nsColor: ink).opacity(open ? 0.24 : 0))
                                .overlay(RoundedRectangle(cornerRadius: 1.6, style: .continuous)
                                    .stroke(Color(nsColor: ink), lineWidth: 1.1))
                                .frame(width: 14, height: 8)
                                .rotation3DEffect(.degrees(open ? -32 : 0), axis: (x: 1, y: 0, z: 0), anchor: .bottom)
                                .offset(y: -2)
                                .opacity(open ? 1 : 0)
                                .animation(.easeOut(duration: 0.18), value: open)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                // Plan 10B-Fix · T4：15pt 属 14–16pt 档 → .medium。
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.medium)
                    .frame(width: 15, height: 15)
                    .foregroundStyle(Color(nsColor: ink))
            }
        }
    }

    /// 统一图标体系下的形状选择：卷优先按卷类型给盘符号，其余按目录 / 文件给 folder / doc。
    ///
    /// H05 收紧判据：**只有卷根**（`/` 与 `/Volumes/<单层名>`、`/Network/<单层名>`）才配盘符号。
    /// 此前 `/Volumes/Iris-Data/文件管理系统` 这类外置卷里的普通子目录也拿到了 externaldrive，
    /// 侧栏里「一个硬盘图标挂在某个文件夹上」——用户根本分不清哪个是卷、哪个是目录。
    static func unifiedSymbol(isDirectory: Bool, isNetwork: Bool, path: String) -> String {
        if isNetwork, isVolumeRoot(path) { return "server.rack" }
        if let iCloud = FFSidebarViewModel.iCloudDrivePath, path == iCloud { return "icloud" }
        // T10（Plan 07）：废纸篓行必须有「垃圾桶」这个形状，否则它在「位置」分组里
        // 与外接卷同形（都是 folder），一眼认不出那是废纸篓。
        // 刻意不写进 FFStandardLocationIcon.specs()：那 8 个标准位置有精确计数与
        // ink 断言（FFStandardLocationIconTests），加第 9 项会连带改一批既有断言。
        if path == FFAliasHelper.trashPath { return "trash" }
        guard isDirectory else { return "doc" }
        if isVolumeRoot(path) {
            return FFStandardLocationIcon.fallbackSymbol(forPath: path, isDirectory: true)
        }
        return "folder"
    }

    /// 卷根判定：`/`、`/Volumes/Name`、`/Network/Name` 三层以内且以卷前缀开头。
    /// `/Volumes/Iris-Data/文件管理系统` 分段为 3 段，不算卷根 —— 它是卷里的目录。
    static func isVolumeRoot(_ path: String) -> Bool {
        let normalized = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        if normalized == "/" { return true }
        let parts = normalized.split(separator: "/")
        guard parts.count == 2 else { return false }
        return parts[0] == "Volumes" || parts[0] == "Network"
    }

    /// 真实工作区图标；返回 nil 表示「拿不到可用图标」（空图 / 占位虚线 1pt 图）。
    ///
    /// 判据来自真实缺陷：未挂载卷的 `NSWorkspace.icon(forFile:)` 会返回一张几乎空白的
    /// 细线占位图（有效像素占比 < 3%），在 16pt 槽位里就是「一个虚线小方框」。
    private func workspaceIcon(for path: String) -> NSImage? {
        guard ProcessInfo.processInfo.environment["FF_SKIP_SIDEBAR_ICONS"] != "1" else {
            return NSImage(named: NSImage.folderName)
        }
        // Wave 2 · W2-B2：**只查缓存**，绝不在 SwiftUI body 里做同步 LaunchServices 查询。
        //
        // 这条判据（`FFSidebarIconSanity.isUsable`）本身要保留 —— 它拦的是
        // 「未挂载卷返回一张几乎空白的细线占位图」，那是真实缺陷。
        // 但「取图」这一步必须异步：侧栏一次性有几十行，同步取一次就是几十次查询。
        // 未命中返回 nil → 调用方回落到符号图标，随后 `task` 里的回填会把真图换上来。
        guard let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: path, pointSize: 16) else {
            requestSidebarIcon(for: path)
            return nil
        }
        return FFSidebarIconSanity.isUsable(cached) ? cached : nil
    }

    /// 侧栏工作区图标的异步回填（命中缓存时 `workspaceIcon` 已直接返回，这里只在未命中时跑）。
    private func requestSidebarIcon(for path: String) {
        ThumbnailManager.shared.fetchWorkspaceIcon(for: path, pointSize: 16) { icon in
            guard let icon, FFSidebarIconSanity.isUsable(icon) else { return }
            // 批次 4（2026-12-18）：图标拿到后必须触发行刷新。
            // 旧实现只写缓存、指望 body 自己重算 —— 但 SwiftUI 不会因为静态缓存变了就重绘，
            // 于是外接盘 / 自定义文件夹会永远停在占位图标上。
            DispatchQueue.main.async {
                model.markIconReady(path: path)
            }
        }
    }

    /// 回退符号：单一真源在 `FFStandardLocationIcon.fallbackSymbol(forPath:isDirectory:)`，
    /// 这里只做「网络卷标记优先」的一层包装（卷类型判定仍集中在那个出口）。
    static func fallbackSymbol(isDirectory: Bool, isNetwork: Bool, path: String = "") -> String {
        if isNetwork { return "server.rack" }
        return FFStandardLocationIcon.fallbackSymbol(forPath: path, isDirectory: isDirectory)
    }


    private func tagColor(_ hex: String) -> Color {
        guard !hex.isEmpty, let color = NSColor(hex: hex) else {
            return Color.clear
        }
        return Color(nsColor: color)
    }

    // MARK: - 坐标换算

    /// AppKit rect（左下原点）→ SwiftUI 顶左偏移（像素取整）。
    ///
    /// 改用 top-leading `.offset` 替代中心 `.position(midX)`：拖动调宽时 `rect.minX`
    /// 恒定不变，彻底消除奇数宽度像素下 `midX` 半像素跳动引发的图标水平抖动。
    private func topLeadingOffset(_ rect: CGRect) -> CGSize {
        CGSize(width: rect.minX.rounded(), height: (hostHeight - rect.maxY).rounded())
    }

    private func rect(_ frames: [CGRect], _ index: Int) -> CGRect? {
        frames.indices.contains(index) ? frames[index] : nil
    }

    /// H05：收藏区行间插入线的几何（AppKit 坐标；nil = 当前没有插入意图）。
    ///
    /// `insertionIndex == 0` 取首行上边缘，其余取「第 index 行」的上边缘 ——
    /// 与 `SidebarFavoriteOrder.move` 的 childIndex 语义严格对齐，画在哪就插在哪。
    private func favoriteInsertionLine() -> CGRect? {
        guard let insertion = model.favoriteInsertionIndex else { return nil }
        let frames = layout.favoriteFrames
        guard !frames.isEmpty else { return nil }
        let anchor: CGRect
        if insertion <= 0 {
            anchor = frames[0]
            return CGRect(x: anchor.minX + 4, y: anchor.maxY - 1,
                          width: max(0, anchor.width - 8), height: 2)
        }
        guard frames.indices.contains(insertion - 1) else { return nil }
        anchor = frames[insertion - 1]
        return CGRect(x: anchor.minX + 4, y: anchor.minY - 1,
                      width: max(0, anchor.width - 8), height: 2)
    }

    /// 分区标题按固定顺序排列：个人收藏 / 位置 / 标签 / 智能文件夹。
    private func headerTitle(_ index: Int) -> String {
        let titles = ["个人收藏", "位置", "标签", "智能文件夹"]
        return titles.indices.contains(index) ? titles[index] : ""
    }
}
