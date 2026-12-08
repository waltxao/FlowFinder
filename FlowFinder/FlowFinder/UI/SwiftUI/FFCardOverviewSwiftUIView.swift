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
struct FFCardOverviewSwiftUIView: View {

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
             isReorderable: Bool = true) {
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

    let tiles: [Tile]
    var aspectRatio: CGFloat = FFCardOverviewSwiftUIView.defaultAspect
    /// N05：已保存的常用卡组（顶栏下方常驻胶囊条的数据源）。
    var savedSets: [FFSavedCardSet] = []
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onToggleLock: ((UUID) -> Void)?
    var onToggleLockSlot: ((UUID) -> Void)?
    var onReorder: ((UUID, UUID) -> Void)?
    var onDismiss: (() -> Void)?
    /// N05：把当前勾选的卡片存成一个新卡组（name, 卡片 id 列表）。
    var onSaveSet: ((String, [UUID]) -> Void)?
    /// N05：一键恢复某个卡组。
    var onApplySet: ((UUID) -> Void)?
    var onRenameSet: ((UUID, String) -> Void)?
    var onUpdateSet: ((UUID) -> Void)?
    var onDeleteSet: ((UUID) -> Void)?

    @State private var query: String = ""
    @State private var hoveredID: UUID?
    @State private var draggingID: UUID?
    @State private var dropTargetID: UUID?
    // N05：收藏卡组勾选模式与命名条。
    @State private var isPickingSet = false
    @State private var pickedIDs: Set<UUID> = []
    @State private var setDraftName = ""
    @State private var renamingSetID: UUID?
    @State private var renamingDraft = ""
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

    /// 等比缩略卡高度：由宽高比与当前网格可用宽度反推，保证「像一张真卡」而不是一条横幅。
    private var tileHeight: CGFloat {
        let width = max(Self.minTileWidth, min(340, 340))
        return (width / max(Self.minAspect, min(Self.maxAspect, aspectRatio))).rounded()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !savedSets.isEmpty { savedSetBar }
            if isPickingSet || renamingSetID != nil { namingBar }
            ScrollView {
                LazyVGrid(columns: Self.gridColumns, spacing: Self.gridGap) {
                    ForEach(filtered) { tile in
                        tileView(tile)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("全部卡片（\(tiles.count)）")
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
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
                togglePickingMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isPickingSet ? "star.fill" : "star")
                    Text(isPickingSet ? "取消收藏" : "收藏卡组")
                }
                .font(.system(size: 11, weight: .medium))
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
            }
            .buttonStyle(.plain)
            .help("关闭总览（Esc）")
            .accessibilityLabel("关闭总览")
        }
        .padding(.bottom, 10)
    }

    /// N05：常驻「常用卡组」胶囊条 —— 点一下就把整组卡片恢复出来。
    ///
    /// Plan 10A · T6：**不横向滚**（全仓铁笼第 11 项）。旧实现用
    /// `ScrollView(.horizontal)` 铺一排胶囊，卡组一多右侧就被裁、滚动条又被藏起来，
    /// 用户看不到第 4 组之后的任何卡组。现在按可用宽度自动折行：全都在场、都在可点范围内。
    private var savedSetBar: some View {
        FFWrapLayout(spacing: 6) {
            HStack(spacing: 6) {
                Text("常用卡组")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            ForEach(savedSets) { set in
                    Button {
                        onApplySet?(set.id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 9))
                            Text(set.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Text(set.summary)
                                .font(.system(size: 9))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("恢复「\(set.name)」这一组卡片")
                    .accessibilityIdentifier("overview-savedset-\(set.name)")
                    .contextMenu {
                        Button("重命名…") {
                            renamingSetID = set.id
                            renamingDraft = set.name
                        }
                        Button("用当前卡片覆盖更新") { onUpdateSet?(set.id) }
                        Divider()
                        Button("删除") { onDeleteSet?(set.id) }
                    }
            }
        }
        .padding(.bottom, 8)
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
                    .strokeBorder(Color(nsColor: FFAccent.current).opacity(0.65), lineWidth: 1.2)
            )
    }

    /// P02-1：强调色胶囊主按钮（禁用时自动降透明度）。
    private func primaryCapsuleButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: FFAccent.current))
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
            isPickingSet = true
            pickedIDs = Set(tiles.map(\.id))
            setDraftName = ""
        }
    }

    private func commitSaveSet() {
        let name = setDraftName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !pickedIDs.isEmpty else { return }
        // 按网格顺序输出，恢复时卡片顺序与保存时一致。
        let ordered = tiles.map(\.id).filter { pickedIDs.contains($0) }
        onSaveSet?(name, ordered)
        isPickingSet = false
        pickedIDs = []
        setDraftName = ""
    }

    private func commitRename(_ id: UUID) {
        let name = renamingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        onRenameSet?(id, name)
        renamingSetID = nil
        renamingDraft = ""
    }

    private func tileView(_ tile: Tile) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                // N05：收藏勾选模式下点卡片 = 勾选/取消，不再切换焦点。
                if isPickingSet {
                    if pickedIDs.contains(tile.id) { pickedIDs.remove(tile.id) } else { pickedIDs.insert(tile.id) }
                } else {
                    onSelect?(tile.id)
                }
            } label: {
                tileBody(tile)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("overview-tile-\(tile.title)")
            if isPickingSet {
                Image(systemName: pickedIDs.contains(tile.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(pickedIDs.contains(tile.id) ? Color(nsColor: FFAccent.current) : .secondary)
                    .padding(6)
                    .allowsHitTesting(false)
            } else if hoveredID == tile.id {
                tileControls(tile)
                    .padding(6)
            }
        }
        .frame(maxWidth: .infinity)
        .onHover { inside in
            if inside { hoveredID = tile.id } else if hoveredID == tile.id { hoveredID = nil }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: FFAccent.current), lineWidth: dropTargetID == tile.id ? 2 : 0)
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
    }

    private func tileBody(_ tile: Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: tile.isLocked ? "lock.fill" : tile.kindIcon)
                    .font(.system(size: 11))
                    .foregroundStyle(tile.isFocused ? Color(nsColor: FFAccent.current) : .secondary)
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
                .strokeBorder(tile.isFocused ? Color(nsColor: FFAccent.current) : Color.secondary.opacity(0.3),
                              lineWidth: tile.isFocused ? 2 : 1)
        )
    }

    /// 悬停浮出的原生玻璃圆钮（锁定 / 切换锁位 / 关闭）。
    private func tileControls(_ tile: Tile) -> some View {
        HStack(spacing: 4) {
            circleButton(symbol: tile.isLocked ? "lock.fill" : "lock.open",
                         help: tile.isLocked ? "取消左侧锁定" : "锁定到左侧固定位") {
                onToggleLock?(tile.id)
            }
            if tile.canToggleLockSlot {
                circleButton(symbol: "arrow.left.arrow.right", help: "替换已锁定的卡位") {
                    onToggleLockSlot?(tile.id)
                }
            }
            if tile.canClose {
                circleButton(symbol: "xmark", help: "关闭此卡片") {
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

    private func circleButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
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
                .foregroundStyle(Color(nsColor: FFAccent.current))
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(Color(nsColor: FFAccent.current).opacity(0.14))
                )
            Text(tile.subtitle.isEmpty ? tile.title : tile.subtitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(Self.toolSummaryCapsules(for: tile).enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .font(.system(size: 9, weight: .medium))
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
        case "puzzlepiece.extension":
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
                .font(.system(size: 10))
                .foregroundStyle(row.isDirectory ? Color(nsColor: FFAccent.current) : .secondary)
                .frame(width: 12)
            Text(row.name)
                .font(.system(size: 10))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if !row.trailingMeta.isEmpty {
                Text(row.trailingMeta)
                    .font(.system(size: 9))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(height: 13)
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