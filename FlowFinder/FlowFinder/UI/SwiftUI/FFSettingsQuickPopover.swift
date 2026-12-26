import SwiftUI
import AppKit
import Defaults

/// 02 更多菜单自动收纳展示模型（单一真源，供视图与黑盒测试共用）。
struct FFMoreMenuAutoFoldedPresentation: Equatable {
    let showsGroup: Bool
    let showsDividerBelowGroup: Bool
    let perItemDividerCount: Int
    let hasHeader: Bool
    let emptyText: String
    let rowIconSlot: CGFloat
    let rowTitleFontSize: CGFloat
}

enum FFMoreMenuAutoFoldedPolicy {
    static func presentation(autoFoldedCount: Int) -> FFMoreMenuAutoFoldedPresentation {
        let has = autoFoldedCount > 0
        return FFMoreMenuAutoFoldedPresentation(
            showsGroup: has,
            showsDividerBelowGroup: has,
            perItemDividerCount: 0,
            hasHeader: false,
            emptyText: "已全部显示在顶栏",
            rowIconSlot: 16,
            rowTitleFontSize: 12)
    }
}

/// 01 顶栏「更多 (⋯)」液态玻璃快捷面板（01-R2 版：图形按钮 + 悬停高亮 + 动画闭环）。
///
/// 铁律：
/// 1. 互斥单处存在：与顶栏右侧共享 `FFTopBarCustomItem`，拖上顶栏即从面板移出，拖回即回归面板；
/// 2. 职责解耦（选项 A）：仅收录全局工具与全局设置；
/// 3. 图形按钮：外观 / 字号均为图形圆钮组，彻底移除 `Picker(.segmented)`；
/// 4. 悬停柔角：每一行和底部两行均有 8pt 柔角高亮底，拉手图标悬停透明度升至 0.95；
/// 5. 零 Pin 图标，零 `<10pt` 字号。
struct FFSettingsQuickPopover: View {
    static let width: CGFloat = 280

    var isEditingTopBar: Bool = false
    var onEnterEditMode: () -> Void = {}
    var onFinishEditMode: () -> Void = {}
    var onResetTopBarDefaults: () -> Void = {}
    var onOpenFullSettings: () -> Void = {}
    var onOverview: () -> Void = {}
    var onPlugins: () -> Void = {}
    var onOpenTasks: () -> Void = {}
    /// 02-A：由顶栏求解器下发的自动收纳项（`columns` 等内置 id 或 `search`）。
    var autoFoldedRightIDs: [String] = []
    var onSearch: () -> Void = {}
    /// 02-A-R2 A7：自动收纳搜索需要先关宿主浮层再触发真实动作。
    var onDismissPopover: (() -> Void)? = nil
    /// 02 专项：1/2/3 栏切换胶囊收纳到「更多」后可直接在面板内操作与拖回顶栏。
    var effectiveColumns: Int = 2
    var maxAllowedColumns: Int = 3
    var onSelectColumns: (Int) -> Void = { _ in }

    @Default(.topBarCustomOrder) private var topBarCustomOrder
    @Default(.topBarMoreOrder) private var topBarMoreOrder
    @Default(.uiSizeLevel) private var uiSizeLevel

    @ObservedObject private var accentStore = FFAccentStore.shared
    @ObservedObject private var taskService = FFTaskService.shared
    @ObservedObject private var taskScheduler = TaskSchedulerManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var appearanceMode: AppearanceMode
    @State private var isDropTargeted = false
    /// 01-R2：悬停行高亮（微交互）。
    @State private var hoveredRowID: String?
    /// 01-R2：底部两行悬停高亮（微交互）。
    @State private var hoveredFooterID: String?
    /// 01-R3：「更多」面板内拖拽排序时的目标行（在其上方显示插入指示线）。
    @State private var dropTargetedMoreRowID: String?
    /// 01-R3：图形圆钮的悬停态（严格正方形 22×22pt）。
    @State private var hoveredAppearance: AppearanceMode?
    @State private var hoveredSizeLevel: String?
    @State private var hoveredColumnOption: Int?
    @State private var hoveredFoldedRowID: String?

    init(isEditingTopBar: Bool = false,
         onEnterEditMode: @escaping () -> Void = {},
         onFinishEditMode: @escaping () -> Void = {},
         onResetTopBarDefaults: @escaping () -> Void = {},
         onOpenFullSettings: @escaping () -> Void = {},
         onOverview: @escaping () -> Void = {},
         onPlugins: @escaping () -> Void = {},
         onOpenTasks: @escaping () -> Void = {},
         autoFoldedRightIDs: [String] = [],
         onSearch: @escaping () -> Void = {},
         onDismissPopover: (() -> Void)? = nil,
         effectiveColumns: Int = 2,
         maxAllowedColumns: Int = 3,
         onSelectColumns: @escaping (Int) -> Void = { _ in }
         ) {
        self.isEditingTopBar = isEditingTopBar
        self.onEnterEditMode = onEnterEditMode
        self.onFinishEditMode = onFinishEditMode
        self.onResetTopBarDefaults = onResetTopBarDefaults
        self.onOpenFullSettings = onOpenFullSettings
        self.onOverview = onOverview
        self.onPlugins = onPlugins
        self.onOpenTasks = onOpenTasks
        self.autoFoldedRightIDs = autoFoldedRightIDs
        self.onSearch = onSearch
        self.onDismissPopover = onDismissPopover
        self.effectiveColumns = effectiveColumns
        self.maxAllowedColumns = maxAllowedColumns
        self.onSelectColumns = onSelectColumns
        _appearanceMode = State(initialValue: ThemeManager.shared.currentMode)
    }

    private var moreItems: [FFTopBarCustomItem] {
        let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder, more: topBarMoreOrder)
        return pair.more.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { !autoFoldedRightIDs.contains($0.rawValue) }
    }

    private var foldedCustomItems: [FFTopBarCustomItem] {
        let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder, more: topBarMoreOrder)
        return pair.topBar.compactMap { FFTopBarCustomItem(rawValue: $0) }
            .filter { $0 != .columns && $0 != .search && autoFoldedRightIDs.contains($0.rawValue) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingTopBar {
                editBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: autoFoldedRightIDs.count).showsGroup {
                autoFoldedSection
                Divider()
            }

            if moreItems.isEmpty {
                Text(FFMoreMenuAutoFoldedPolicy.presentation(autoFoldedCount: autoFoldedRightIDs.count).emptyText)
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(moreItems.enumerated()), id: \.element.rawValue) { index, item in
                        if index > 0 { Divider() }
                        VStack(alignment: .leading, spacing: 0) {
                            if dropTargetedMoreRowID == item.rawValue {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(Color(nsColor: accentStore.color))
                                        .frame(width: 5, height: 5)
                                    Capsule(style: .continuous)
                                        .fill(Color(nsColor: accentStore.color))
                                        .frame(height: 2)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                            }
                            moreRow(for: item)
                        }
                        .dropDestination(for: String.self) { dropped, _ in
                            dropTargetedMoreRowID = nil
                            guard let token = dropped.first else { return false }
                            return moveTokenToMore(token, before: item.rawValue)
                        } isTargeted: { targeted in
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                                if targeted {
                                    dropTargetedMoreRowID = item.rawValue
                                } else if dropTargetedMoreRowID == item.rawValue {
                                    dropTargetedMoreRowID = nil
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                if isEditingTopBar { onFinishEditMode() } else { onEnterEditMode() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Self.readableIconColor(isDark: colorScheme == .dark))
                        .frame(width: 16)
                    Text(isEditingTopBar ? "完成自定义顶栏" : "自定义顶栏…")
                        .font(.system(size: 12))
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hoveredFooterID == "edit" ? Color.primary.opacity(0.06) : Color.clear)
                )
                .animation(.easeOut(duration: 0.14), value: hoveredFooterID)
            }
            .buttonStyle(.plain)
            .help("进入顶栏原位编辑态（抖动并显示收纳角标）")
            .onHover { inside in hoveredFooterID = inside ? "edit" : nil }

            Button {
                onOpenFullSettings()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Self.readableIconColor(isDark: colorScheme == .dark))
                        .frame(width: 16)
                    Text("打开完整设置…")
                        .font(.system(size: 12))
                    Spacer(minLength: 4)
                    Text("⌘,")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hoveredFooterID == "settings" ? Color.primary.opacity(0.06) : Color.clear)
                )
                .animation(.easeOut(duration: 0.14), value: hoveredFooterID)
            }
            .buttonStyle(.plain)
            .help("打开完整设置卡片 (⌘,)")
            .accessibilityLabel("打开完整设置")
            .onHover { inside in hoveredFooterID = inside ? "settings" : nil }
        }
        .font(.system(size: 12))
        .padding(12)
        .frame(width: Self.width)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color(nsColor: accentStore.color).opacity(0.85) : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])
                )
                .padding(3)
        )
        .dropDestination(for: String.self) { dropped, _ in
            guard let token = dropped.first else { return false }
            return moveTokenToMore(token, before: nil)
        } isTargeted: { isDropTargeted = $0 }
    }

    // MARK: - 顶部自动收纳组

    @ViewBuilder
    private var autoFoldedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if autoFoldedRightIDs.contains("columns") && maxAllowedColumns >= 2 {
                FFMoreColumnSwitcherRow(
                    isAutoFolded: true,
                    effectiveColumns: effectiveColumns,
                    maxAllowedColumns: maxAllowedColumns,
                    onSelectColumns: onSelectColumns,
                    onRestoreToTopBar: {}
                )
            }
            if autoFoldedRightIDs.contains("search") {
                autoFoldedRow(key: "search", item: .search, symbol: "magnifyingglass", title: "全局搜索", trailing: "⌘⇧F") {
                    onDismissPopover?()
                    onSearch()
                }
                .accessibilityIdentifier("autoFolded.search")
            }
            ForEach(foldedCustomItems, id: \.rawValue) { item in
                autoFoldedRow(key: item.rawValue, item: item, symbol: item.symbol, title: item.title,
                              trailing: autoFoldedTrailing(for: item)) {
                    activateAutoFoldedItem(item)
                }
            }
        }
        .animation(.easeOut(duration: 0.14), value: hoveredFoldedRowID)
    }

    private func autoFoldedRow(key: String, item: FFTopBarCustomItem, symbol: String, title: String,
                               trailing: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                rowIcon(for: item)
                Text(title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hoveredFoldedRowID == key ? Color.primary.opacity(0.06) : Color.clear))
        }
        .buttonStyle(.plain)
        .onHover { inside in hoveredFoldedRowID = inside ? key : nil }
        .animation(.easeOut(duration: 0.14), value: hoveredFoldedRowID)
    }

    private func autoFoldedTrailing(for item: FFTopBarCustomItem) -> String? {
        switch item {
        case .columns: return "\(effectiveColumns) 栏"
        case .overview: return "⌘⇧E"
        case .plugins: return nil
        case .search: return "⌘⇧F"
        case .tasks: return nil
        case .appearance:
            switch appearanceMode {
            case .light: return "浅色"
            case .dark: return "深色"
            case .system: return "跟随系统"
            }
        case .uiSizeLevel: return FFSizeLevel(rawValue: uiSizeLevel)?.title
        }
    }

    private func activateAutoFoldedItem(_ item: FFTopBarCustomItem) {
        switch item {
        case .columns: break
        case .overview: onOverview()
        case .plugins: onPlugins()
        case .search: onSearch()
        case .tasks:
            onDismissPopover?()
            onOpenTasks()
        case .appearance: ThemeManager.shared.applyMode(ThemeManager.shared.currentMode.toggled)
        case .uiSizeLevel:
            let all = FFSizeLevel.allCases
            if let current = FFSizeLevel(rawValue: uiSizeLevel),
               let idx = all.firstIndex(of: current) { FFSizePreference.current = all[(idx + 1) % all.count] }
        }
    }

    // MARK: - 编辑横幅

    private var editBanner: some View {
        HStack(spacing: 6) {
            Text("正在自定义顶栏")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: accentStore.readableForeground()))
            Spacer(minLength: 4)
            Button("恢复默认") { onResetTopBarDefaults() }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.08)))

            Button("完成") { onFinishEditMode() }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color)))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(Color(nsColor: accentStore.color)))
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color(nsColor: accentStore.color).opacity(0.12)))
    }

    // MARK: - 行（带悬停柔角 + 拉手图标）

    @ViewBuilder
    private func rowIcon(for item: FFTopBarCustomItem) -> some View {
        if item == .uiSizeLevel {
            FFFontSizeGlyph(baseSize: 12, weight: .semibold)
                .foregroundStyle(Self.readableIconColor(isDark: colorScheme == .dark))
                .frame(width: 16)
        } else {
            Image(systemName: item.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Self.readableIconColor(isDark: colorScheme == .dark))
                .frame(width: 16)
        }
    }

    private func moreRow(for item: FFTopBarCustomItem) -> some View {
        let hovered = hoveredRowID == item.rawValue
        return HStack(spacing: 8) {
            rowIcon(for: item)

            rowControl(for: item)
                .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Self.readableIconColor(isDark: colorScheme == .dark).opacity(hovered ? 0.95 : 0.55))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .draggable(item.dragToken) {
                    HStack(spacing: 6) {
                        if item == .uiSizeLevel {
                            FFFontSizeGlyph(baseSize: 11, weight: .semibold)
                        } else {
                            Image(systemName: item.symbol)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(item.title)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule(style: .continuous).fill(.regularMaterial))
                }
                .help("按住把手拖动调整顺序，或拖到顶栏成为独立按钮")
                .accessibilityLabel("拖动 \(item.title)")
                .animation(.easeOut(duration: 0.14), value: hovered)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .animation(.easeOut(duration: 0.14), value: hoveredRowID)
        .contentShape(Rectangle())
        .onHover { inside in
            hoveredRowID = inside ? item.rawValue : nil
        }
    }

    // MARK: - 行内主控件（选项 A 解耦，图形按钮组）

    @ViewBuilder
    private func rowControl(for item: FFTopBarCustomItem) -> some View {
        switch item {
        case .columns:
            HStack(spacing: 8) {
                Text(item.title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                let visibleCounts = FFTopBarColumnSwitcherCapsule.options(for: maxAllowedColumns)
                if visibleCounts.isEmpty {
                    Text("窗宽仅容 1 栏")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    columnGraphicButtons(visibleCounts: visibleCounts)
                }
            }

        case .overview:
            Button { onOverview() } label: {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("⌘⇧E").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)

        case .plugins:
            Button { onPlugins() } label: {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .help("插件中心")

        case .search:
            Button { onSearch() } label: {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("⌘⇧F").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .help("全局搜索 (⌘⇧F)")

        case .tasks:
            Button {
                onDismissPopover?()
                onOpenTasks()
            } label: {
                HStack(spacing: 6) {
                    Text(item.title).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("有任务时自动显示")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .help("查看进行中与历史文件任务；收进「更多」时仅在有进行中任务时自动出现在顶栏")

        case .appearance:
            HStack(spacing: 8) {
                Text(item.title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                appearanceGraphicButtons
            }

        case .uiSizeLevel:
            HStack(spacing: 8) {
                Text(item.title).font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                sizeLevelGraphicButtons
            }
        }
    }

    // MARK: - 图形圆钮组（栏数 / 外观 / 字号）

    private func columnGraphicButtons(visibleCounts: [Int]) -> some View {
        HStack(spacing: 2) {
            ForEach(visibleCounts, id: \.self) { count in
                let isActive = count == effectiveColumns
                let isOptionHovered = hoveredColumnOption == count
                let symbol = count == 1 ? "rectangle" : (count == 2 ? "rectangle.split.2x1" : "rectangle.split.3x1")
                Button {
                    onSelectColumns(count)
                } label: {
                    Group {
                        if count == 4 {
                            HStack(spacing: 1) {
                                ForEach(0..<4, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 0.8).stroke(lineWidth: 0.9).frame(width: 3, height: 10)
                                }
                            }
                        } else { Image(systemName: symbol) }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .background(
                        isActive
                            ? Circle().fill(Color(nsColor: accentStore.color).opacity(0.92))
                            : Circle().fill(isOptionHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
                    .foregroundStyle(isActive
                                     ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                                     : Color.primary)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredColumnOption = count }
                    else if hoveredColumnOption == count { hoveredColumnOption = nil }
                }
                .animation(.easeOut(duration: 0.14), value: hoveredColumnOption)
                .help("\(count) 栏视图")
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: effectiveColumns)
        .accessibilityLabel("视图栏数")
    }

    private var appearanceGraphicButtons: some View {
        HStack(spacing: 2) {
            appearanceModeButton(mode: .light, tooltip: "浅色模式")
            appearanceModeButton(mode: .dark, tooltip: "深色模式")
            appearanceModeButton(mode: .system, tooltip: "跟随系统外观")
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: appearanceMode)
        .onReceive(NotificationCenter.default.publisher(for: .appearanceChanged)) { note in
            let mode = (note.userInfo?["mode"] as? AppearanceMode)
                ?? ThemeManager.shared.currentMode
            if appearanceMode != mode { appearanceMode = mode }
        }
        .accessibilityLabel("外观模式")
    }

    private func appearanceModeButton(
        mode: AppearanceMode,
        tooltip: String
    ) -> some View {
        let isActive = appearanceMode == mode
        let isHovered = hoveredAppearance == mode
        return Button {
            appearanceMode = mode
            ThemeManager.shared.applyMode(mode)
        } label: {
            FFAppearanceModeGlyph(mode: mode, size: 11.5, isSelected: isActive)
                .frame(width: 22, height: 22)
            .background(
                isActive
                    ? Circle().fill(Color(nsColor: accentStore.color).opacity(0.92))
                    : Circle().fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
            )
            .foregroundStyle(isActive
                             ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                             : Color.primary)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredAppearance = mode }
            else if hoveredAppearance == mode { hoveredAppearance = nil }
        }
        .animation(.easeOut(duration: 0.14), value: hoveredAppearance)
        .help(tooltip)
    }

    private func sizeLevelButton(_ level: FFSizeLevel) -> some View {
        let isActive = uiSizeLevel == level.rawValue
        let isHovered = hoveredSizeLevel == level.rawValue
        let fontSize: CGFloat
        switch level {
        case .compact: fontSize = 10
        case .comfortable: fontSize = 11.5
        case .large: fontSize = 13
        @unknown default: fontSize = 11.5
        }
        return Button {
            FFSizePreference.current = level
            uiSizeLevel = level.rawValue
        } label: {
            Text("A")
                .font(.system(size: fontSize, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(
                    isActive
                        ? Circle().fill(Color(nsColor: accentStore.color).opacity(0.92))
                        : Circle().fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .foregroundStyle(isActive
                                 ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                                 : Color.primary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredSizeLevel = level.rawValue }
            else if hoveredSizeLevel == level.rawValue { hoveredSizeLevel = nil }
        }
        .animation(.easeOut(duration: 0.14), value: hoveredSizeLevel)
        .help("切换为\(level.title)字号")
    }

    private var sizeLevelGraphicButtons: some View {
        HStack(spacing: 2) {
            ForEach(FFSizeLevel.allCases, id: \.rawValue) { level in
                sizeLevelButton(level)
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: uiSizeLevel)
        .accessibilityLabel("全局字号")
    }

    // MARK: - 动作

    private func moveTokenToMore(_ token: String, before target: String?) -> Bool {
        guard let item = FFTopBarCustomItem.fromDragToken(token) else { return false }
        let next = FFTopBarCustomItem.moveToMore(
            item.rawValue, before: target,
            topBar: topBarCustomOrder, more: topBarMoreOrder
        )
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            topBarCustomOrder = next.topBar
            topBarMoreOrder = next.more
        }
        return true
    }

    static func readableIconColor(isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.65) : Color.primary.opacity(0.65)
    }
}
