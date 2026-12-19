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
    @State private var collapsedSections: Set<String> = []
    @State private var hiddenSections: Set<String> = []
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            cardBackground
            contentLayer
            dropStackLayer
        }
        // Plan 10C-R2 · T1.1：`outerInset == 0` 后 `cardFrame` 铺满整列，
        // 本式仍保持「宿主宽 = cardFrame.maxX + outerInset」的原语义
        // （= size.width），这样以后若再把 outerInset 调回非零也不会突然裁掉卡片。
        // **W9B-4.3**：启动即从 `Defaults` 同步折叠/隐藏态（与宿主读同一份持久化键）。
        .onAppear { syncSectionsFromDefaults() }
        .frame(width: layout.cardFrame.maxX + FFSidebarMetrics.outerInset,
               height: hostHeight,
               alignment: .topLeading)
    }

    // MARK: - 悬浮玻璃卡

    /// G03A（2026-11-29）· 单层圆角悬浮面板。
    ///
    /// 真机缺陷有两条，都在这里收口：
    /// ① 旧实现只有 `.ultraThinMaterial`，与 `#E7ECF4` 画布糊成一片 —— 没有底色、没有外投影，
    ///    侧栏看起来是「画布上的一块略亮区域」而不是一张浮起来的卡片；
    /// ② `SidebarView` 自己在 layer 上又设了 14pt 圆角 + masksToBounds，与这里的卡片构成
    ///    双层框：外层把 8pt 呼吸带连同卡片阴影一起裁掉，边缘出现一圈硬切。
    /// 现在只有这一层：浅色 `white 0.84` + 材质、深色 `#181D27 92%`、0.5pt 顶部柔光高光边、
    /// 柔和外投影（radius 14 / y 4）。`SidebarView.layer` 不再设圆角与裁切。
    private var cardBackground: some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: FFSidebarMetrics.cardCornerRadius, style: .continuous)
        let fill = isDark
            ? Color(red: 24.0 / 255.0, green: 29.0 / 255.0, blue: 39.0 / 255.0).opacity(0.92)
            : Color.white.opacity(0.84)
        let highlight = isDark
            ? Color.white.opacity(0.10)
            : Color.white.opacity(0.85)
        let border = isDark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.05)
        return shape
            .fill(fill)
            .background(shape.fill(.ultraThinMaterial))
            .overlay(
                shape.strokeBorder(border, lineWidth: FFGlassMetrics.hairlineWidth)
            )
            .overlay(alignment: .top) {
                // 顶部柔白高光边（0.5pt）：光从上方照到玻璃上沿的那道亮线。
                Rectangle()
                    .fill(highlight)
                    .frame(height: FFGlassMetrics.hairlineWidth)
                    .padding(.horizontal, FFSidebarMetrics.cardCornerRadius)
            }
            .clipShape(shape)
            // M5（Plan 09.1）· 投影不切边。
            //
            // 旧缺陷：宿主 `FFSidebarHostingView` / 内部 `NSHostingView` 各自继承默认的
            // 裁切语义，14pt / y 4 的浮空投影在卡片矩形之外就被沿宿主矩形切掉，
            // 真机表现为卡片四周一圈「灰边」而不是自然的空气感阴影。
            // 现在两层宿主都显式 `masksToBounds = false`（见 FFSidebarHostingView.init），
            // 投影可以溢出到侧栏与工作区之间的呼吸带里完整衰减。
            // 半径 14 → 12 只是让阴影更收敛一点（与右侧卡片同档），不是为规避裁切。
            //
            // Plan 10B-Fix · T2：改走全仓唯一 4 级海拔的 **L1 静态面板** —— 色温、半径、
            // 向下偏移都来自 `FFCardOptics.Elevation.panel`，不再手写纯黑。
            .ffElevationShadow(.panel, isDark: isDark)
            .frame(width: layout.cardFrame.width, height: layout.cardFrame.height)
            .position(point(layout.cardFrame))
    }

    // MARK: - 内容区（分区标题 + 行），裁剪到可滚动视口

    private var contentLayer: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.sectionHeaderFrames.enumerated()), id: \.offset) { index, rect in
                sectionHeader(title: headerTitle(index))
                    .frame(width: rect.width, height: rect.height, alignment: .leading)
                    .position(point(rect))
            }

            ForEach(Array(model.favorites.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.favoriteFrames, index) {
                    favoriteRow(row)
                        .frame(width: rect.width, height: rect.height, alignment: .leading)
                        .position(point(rect))
                }
            }

            ForEach(Array(model.places.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.placeFrames, index) {
                    placeRow(row)
                        .frame(width: rect.width, height: rect.height, alignment: .leading)
                        .position(point(rect))
                }
            }

            ForEach(Array(model.tags.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.tagFrames, index) {
                    tagRow(row)
                        .frame(width: rect.width, height: rect.height, alignment: .leading)
                        .position(point(rect))
                }
            }

            ForEach(Array(model.smartFolders.enumerated()), id: \.element.id) { index, row in
                if let rect = rect(layout.smartFolderFrames, index) {
                    smartFolderRow(row)
                        .frame(width: rect.width, height: rect.height, alignment: .leading)
                        .position(point(rect))
                }
            }

            // H05：收藏区行间插入线 —— 拖到两行接缝时在这里画一条 2pt 主色线。
            if let line = favoriteInsertionLine() {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color(nsColor: accentStore.color))
                    .frame(width: line.width, height: 2)
                    .position(x: line.midX, y: hostHeight - line.midY)
                    .allowsHitTesting(false)
            }
        }
        .mask(
            Rectangle()
                .frame(width: layout.contentViewport.width, height: layout.contentViewport.height)
                .position(point(layout.contentViewport))
        )
    }

    // MARK: - 暂存篮（柔和玻璃虚线框）

    /// H05：`Drop Stack` 中文化为「暂存篮」；空篮收成 38pt 紧凑单行，只在拖拽悬停或含项时展开。
    @ViewBuilder
    private var dropStackLayer: some View {
        let rect = layout.dropStackFrame
        if !rect.isEmpty && !model.showsToolPage {
            let compact = rect.height <= FFSidebarMetrics.dropStackCompactHeight + 0.5
            Group {
                if compact {
                    compactDropStackRow
                } else {
                    expandedDropStack
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 0 : 8)
            .frame(width: rect.width, height: rect.height, alignment: compact ? .leading : .topLeading)
            .background(
                RoundedRectangle(cornerRadius: FFGlassMetrics.sectionRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: FFGlassMetrics.sectionRadius, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(model.dropStackCount == 0 ? 0.20 : 0.10),
                        style: StrokeStyle(lineWidth: model.dropStackCount == 0 ? 1 : FFGlassMetrics.hairlineWidth,
                                           dash: model.dropStackCount == 0 ? [4, 3] : [])
                    )
            )
            .animation(.easeInOut(duration: 0.16), value: rect.height)
            .position(point(rect))
        }
    }

    /// 空篮紧凑态：一行「暂存篮 · 拖入暂存」——38pt 高，正好容下 28pt 行 + 上下 5pt 呼吸。
    private var compactDropStackRow: some View {
        HStack(spacing: 6) {
            // N00：补前置图标（此前只有文字，和下方「个人收藏/位置」的行图标体系断层）。
            // B13（Plan 08 · M4）：暂存篮常态可读性上调 —— 旧口径 14pt 次级图标 +
            // 11pt 次级标题 + 10pt 三级副标，在浅色侧栏里几乎读作一行灰雾。
            // 现在图标与标题走主色/次级色两档明确的层级，副标仍是三级但补一档不透明度。
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary.opacity(0.78))
            Text("暂存篮")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.86))
            Text("拖入暂存")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: FFSidebarMetrics.dropStackCompactHeight - 12)
    }

    /// 展开态（88pt）：**三层微旋转扇形缩略图叠卡** + 主文案 + 数量角标 + 展开入口。
    ///
    /// **W7-7**：旧实现是「标题 + 最多三行文件名」的纯文字列表 ——
    /// 在 88pt 里读起来像一个小型日志框，完全没有「我暂存了几个东西」的视觉直觉。
    /// 现在左侧是真实缩略图叠卡（−5° / 0° / +5°），右侧是「首项名 等 N 个项目」。
    private var expandedDropStack: some View {
        HStack(spacing: 10) {
            fanStackView
            VStack(alignment: .leading, spacing: 2) {
                Text(model.dropStackPrimaryText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    if model.dropStackMissingCount > 0 {
                        Text("\(model.dropStackMissingCount) 项已失效")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(1, 59.0 / 255.0, 48.0 / 255.0)))
                    } else {
                        Text("点击展开暂存篮")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            // 数量角标 + 展开箭头（提示这里可点）。
            HStack(spacing: 3) {
                Text("\(model.dropStackCount)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .onTapGesture { model.onOpenDropStackPopover?() }
        .help("展开暂存篮")
        .accessibilityIdentifier("sidebar.dropStack.expanded")
    }

    /// 三层扇形叠卡：最多取前 3 项，旋转 −5° / 0° / +5° 交错。
    ///
    /// 缩略图走异步缓存（`ThumbnailManager.cachedWorkspaceIcon`），**严禁**同步
    /// `NSWorkspace.shared.icon` —— 侧栏每帧重算时那会直接卡住主线程。
    private var fanStackView: some View {
        ZStack {
            ForEach(Array(model.dropStackNames.prefix(3).enumerated()), id: \.offset) { index, _ in
                let angle = Double(index - 1) * 5.0   // −5 / 0 / +5
                let itemPath = model.dropStackPaths.indices.contains(index) ? model.dropStackPaths[index] : nil
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(index == 1 ? 0.14 : 0.09))
                    .overlay {
                        if let itemPath {
                            FFAsyncIconView(path: itemPath, size: 22)
                        } else {
                            // ≤12pt 图标按仓库字重契约必须是 `.semibold`（`medium` 只用于 14–16pt）。
                            Image(systemName: "doc")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10),
                                          lineWidth: FFGlassMetrics.hairlineWidth)
                    )
                    .frame(width: 30, height: 34)
                    .rotationEffect(.degrees(angle))
                    .offset(x: CGFloat(index) * 7 - 7, y: CGFloat(abs(index - 1)) * 2)
                    .zIndex(index == 1 ? 1 : 0)
            }
        }
        .frame(width: 44, height: 38)
        .accessibilityHidden(true)
    }

    // MARK: - 行视图

    private func sectionHeader(title: String) -> some View {
        // **W7-6**：分区标题行 = 折叠箭头 + 标题 +（标签/智能文件夹的）+ 钮。
        //
        // 折叠态持久化在 `Defaults[.sidebarCollapsedSections]`（`FFSidebarLayout.compute`
        // 早已按它把行高归零，这里只是把**入口**接上 —— 之前只有数据层没有 UI）。
        let sectionID = Self.sectionID(forTitle: title)
        let isCollapsed = collapsedSections.contains(sectionID)
        return HStack(spacing: 4) {
            // 10pt chevron：展开朝下、折叠朝右（`rotationEffect` 平滑过渡）。
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                .frame(width: 12, height: 12)
                .animation(.smooth(duration: 0.18), value: isCollapsed)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            // E04：标签与智能文件夹分区标题右侧的 + 新建钮（18×18 命中区）。
            // **W7-6**：「位置」分区尾 `+` → 连接服务器；标签/智能文件夹各自新建。
            if title == "标签" || title == "智能文件夹" || title == "位置" {
                addButton(for: title)
            }
        }
        .padding(.trailing, 4)
        .contentShape(Rectangle())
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

    private func favoriteRow(_ row: FFSidebarFavoriteRow) -> some View {
        HStack(spacing: 8) {
            // Plan 10B-Fix · T4：「个人收藏」分区跟随主题色（Finder 的收藏是彩色图标）。
            rowIcon(path: row.path, isDirectory: true, accented: true)
                // Wave 4C · W4C-9 #7：**失效收藏的图标必须与文字同步降暗**。
                // 旧实现只把文字置 `.tertiary`，图标仍是满亮度亮蓝 ——
                // 真机上「离线卷目录」读起来像「可用但文字很淡」，语义反了。
                .opacity(row.isMissing ? 0.35 : 1.0)
            Text(row.name)
                .font(.system(size: 12, weight: isSelected(path: row.path) ? .medium : .regular))
                .foregroundStyle(row.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        // S04（2026-12-04，Plan 06）：选中胶囊必须吃满整行高度。
        // 旧写法只有 .padding(.horizontal, 6) 且不带 maxHeight —— rowHighlight 只贴着
        // 16pt 图标高度画一条极窄色带，而 FFSidebarLayout 分配的行高是 28pt，真机上
        // 选中框上下紧贴文字、非常局促。补 8/4 内衬 + maxWidth/maxHeight infinity +
        // .leading 对齐，让胶囊优雅撑满 28pt（上下各余约 6pt），圆角仍走连续曲率。
        // 顺序：内衬 → 撑满 → 再画背景，背景才跟着撑开后的 frame 一起变大。
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.path))
    }

    private func placeRow(_ row: FFSidebarPlaceRow) -> some View {
        HStack(spacing: 8) {
            rowIcon(path: row.path, isDirectory: true, isNetwork: row.isNetwork)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !row.capacityText.isEmpty {
                    Text(row.capacityText)
                        // H05：9.5 → 10pt。旧版为了塞下「共 245.0 GB」把字号压到 9.5 还带 0.8 缩字，
                        // 侧栏里这行数字常年是「糊的」；文案精简后 10pt 即可原样放下。
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .allowsTightening(true)
                }
                if row.usedFraction > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: Self.capacityBarRadius, style: .continuous)
                                .fill(Color.primary.opacity(0.10))
                            RoundedRectangle(cornerRadius: Self.capacityBarRadius, style: .continuous)
                                .fill(capacityBarColor(usedFraction: row.usedFraction))
                                .frame(width: max(2, geo.size.width * row.usedFraction))
                        }
                    }
                    .frame(height: Self.capacityBarHeight)
                    // 文字与进度条之间 4pt（VStack spacing 1 + 这里 3）。
                    .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            // **W7-6**：外置卷 / DMG 行尾 `eject.fill` 安全推出钮（18×18 命中区）。
            // 点击只做推出、不触发整行导航 —— 由 `FFSidebarHostingView.hitTest` 放行到 SwiftUI。
            // 可移除（U 盘/SD）或可弹出（外接 SSD/雷电盘/网络卷），且非系统根卷。
            if row.canEject {
                Button {
                    model.onEjectVolume?(row.path)
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("安全推出「\(row.name)」")
            }
        }
        // S04（2026-12-04，Plan 06）：选中胶囊必须吃满整行高度。
        // 旧写法只有 .padding(.horizontal, 6) 且不带 maxHeight —— rowHighlight 只贴着
        // 16pt 图标高度画一条极窄色带，而 FFSidebarLayout 分配的行高是 28pt，真机上
        // 选中框上下紧贴文字、非常局促。补 8/4 内衬 + maxWidth/maxHeight infinity +
        // .leading 对齐，让胶囊优雅撑满 28pt（上下各余约 6pt），圆角仍走连续曲率。
        // 顺序：内衬 → 撑满 → 再画背景，背景才跟着撑开后的 frame 一起变大。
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

    /// 容量条颜色：正常走**响应式**强调色，满盘转暖橙。
    ///
    /// Plan 10C · T1：这个方法必须是实例方法 —— 强调色的唯一真源是
    /// `accentStore`（`@ObservedObject`），静态方法里读不到实例属性，
    /// 而退回静态 `FFAccent.current` 正是「切色后磁盘条停在旧黄」的根因。
    func capacityBarColor(usedFraction: Double) -> Color {
        if usedFraction > Self.capacityWarningThreshold {
            return Color(nsColor: FFDesign.Color.srgb(1.0, 0.584, 0.0))
        }
        return Color(nsColor: accentStore.color).opacity(0.75)
    }

    /// 标签行：7pt 彩色圆点 + 干净文字 + 右侧计数。**没有实心彩底药丸**。
    private func tagRow(_ row: FFSidebarTagRow) -> some View {
        // Wave 4C · W4C-9 #5：**标签行文字必须与其它三类分区像素级齐平**。
        //
        // 旧写法 `HStack(spacing: 7)` + 7pt 圆点 → 前导占位 7 + 7 = 14pt，
        // 而「个人收藏 / 位置 / 智能文件夹」用 `HStack(spacing: 8)` + 16pt 图标
        // → 24pt。于是标签文字整体**左偏 10pt**，真机上一眼就能看出没对齐。
        // 现在把圆点包进 16×16 居中框 + 8pt 间距 = 24pt，与其它三类同一条垂直线。
        HStack(spacing: 8) {
            Circle()
                .fill(tagColor(row.colorHex))
                .frame(width: FFSidebarMetrics.tagDotSize, height: FFSidebarMetrics.tagDotSize)
                .overlay(
                    Circle().strokeBorder(Color.primary.opacity(row.colorHex.isEmpty ? 0.30 : 0),
                                          lineWidth: FFGlassMetrics.hairlineWidth)
                )
                .frame(width: 16, height: 16, alignment: .center)
            Text(row.name)
                .font(.system(size: 12, weight: row.isFiltered ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if row.count > 0 {
                Text("\(row.count)")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        // S04（2026-12-04，Plan 06）：选中胶囊必须吃满整行高度。
        // 旧写法只有 .padding(.horizontal, 6) 且不带 maxHeight —— rowHighlight 只贴着
        // 16pt 图标高度画一条极窄色带，而 FFSidebarLayout 分配的行高是 28pt，真机上
        // 选中框上下紧贴文字、非常局促。补 8/4 内衬 + maxWidth/maxHeight infinity +
        // .leading 对齐，让胶囊优雅撑满 28pt（上下各余约 6pt），圆角仍走连续曲率。
        // 顺序：内衬 → 撑满 → 再画背景，背景才跟着撑开后的 frame 一起变大。
        .padding(.horizontal, FFSidebarMetrics.rowHorizontalInset)
        .padding(.vertical, FFSidebarMetrics.rowVerticalInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(rowHighlight(path: row.id))
    }

    private func smartFolderRow(_ row: FFSidebarSmartFolderRow) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(row.isReadable ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .frame(width: 16, height: 16)
            Text(row.isReadable ? row.name : "\(row.name)（无法读取）")
                .font(.system(size: 12))
                .foregroundStyle(row.isReadable ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        // S04（2026-12-04，Plan 06）：选中胶囊必须吃满整行高度。
        // 旧写法只有 .padding(.horizontal, 6) 且不带 maxHeight —— rowHighlight 只贴着
        // 16pt 图标高度画一条极窄色带，而 FFSidebarLayout 分配的行高是 28pt，真机上
        // 选中框上下紧贴文字、非常局促。补 8/4 内衬 + maxWidth/maxHeight infinity +
        // .leading 对齐，让胶囊优雅撑满 28pt（上下各余约 6pt），圆角仍走连续曲率。
        // 顺序：内衬 → 撑满 → 再画背景，背景才跟着撑开后的 frame 一起变大。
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

    /// 行底：选中用主色 16% 胶囊（7pt 圆角），悬停用 5% 中性底，
    /// 按下用 9% 主色（原生按钮按压感），拖放落点用 1.5pt 主色圆角描边。
    ///
    /// 只画背景、不改行内容 —— 几何真源 FFSidebarLayout 不受影响。
    @ViewBuilder
    private func rowHighlight(path: String) -> some View {
        ZStack {
            if isSelected(path: path) {
                RoundedRectangle(cornerRadius: FFGlassMetrics.rowRadius, style: .continuous)
                    .fill(Color(nsColor: accentStore.color).opacity(0.16))
            } else if model.pressedRowID == path {
                RoundedRectangle(cornerRadius: FFGlassMetrics.rowRadius, style: .continuous)
                    .fill(Color(nsColor: accentStore.color).opacity(0.09))
            } else if model.hoveredRowID == path {
                RoundedRectangle(cornerRadius: FFGlassMetrics.rowRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            } else {
                Color.clear
            }
            // F04：拖文件悬停落点 —— 1.5pt 主色圆角边框。
            if model.dropTargetRowID == path {
                RoundedRectangle(cornerRadius: FFGlassMetrics.rowRadius, style: .continuous)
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
                         accented: Bool = false) -> some View {
        let isDark = colorScheme == .dark
        let ink = accented ? accentStore.readableForeground() : FFStandardLocationIcon.resolvedColor(isDark: isDark)
        if let standard = accented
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
            // P1-12：挂载卷 / 外接盘条目优先用 workspaceIcon(for:) 拿真实磁盘图标。
            // 旧顺序先问 `FFIconInk.matchedToFolder` —— 它对任何合法 SF Symbol 都返回非空绘制图，
            // 于是后面的 `else if let fallback = workspaceIcon` 成为永远不可达的死代码，
            // 外接盘永远显示通用灰符号。现在卷根（非网络卷）先取真实图标：命中缓存当即显示；
            // 未命中时 workspaceIcon 会触发异步回填并返回 nil，此时才回落到符号图标，
            // 回填完成后 model.markIconReady 触发重绘，下一帧即换成真实磁盘图标。
            let prefersWorkspaceIcon = isDirectory && !isNetwork && Self.isVolumeRoot(path)
            if prefersWorkspaceIcon, let realIcon = workspaceIcon(for: path) {
                Image(nsImage: realIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
            } else if let image = FFIconInk.matchedToFolder(
                symbolName: symbol,
                side: 16,
                color: ink
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
            } else if let fallback = workspaceIcon(for: path) {
                Image(nsImage: fallback)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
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

    /// AppKit rect（左下原点）→ SwiftUI 的 position 点（左上原点）。
    ///
    /// SwiftUI 的 `.position` 接收的是**中心点**，坐标系原点在左上；
    /// 本视图挂在非翻转的 NSHostingView 里，所以 y 要翻一次。
    private func point(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: hostHeight - rect.midY)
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
