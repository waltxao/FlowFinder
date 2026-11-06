import AppKit

/// R1 窗口级 chrome 条：8 个槽位严格按 `FFR1ChromeMetrics.orderedItems` 排列。
///
/// 规格：`docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md` R1 轴 2
/// （2026-11-01 17:58 用户定稿：红绿灯 → ‹› → 侧栏折叠 → 左标签组 → 右标签组
///  → 搜索 → 日夜 → 单双）。
///
/// **本批只交付组件本身，不接线到 `MainWindowController`**：R1-B 任务 7/8/9 才把
/// 真实标签条、导航按钮、hero 接进来。未接线期间现有界面行为零变更。
///
/// 与其他 R1 组件相同的两条约束：
/// - 字体 / 尺寸不在此处发明，唯一令牌层是 `FFR1Metrics.swift` + `FFDesign.Text`；
/// - 只 import AppKit、不引用项目其它类型，因此可由 `scripts/verify-r1-spec.swift`
///   用 swiftc 独立编译执行（agent 上下文的 XCTest 会话必然 hung，需要第二条取证通道）。
///
/// 红绿灯由系统窗口提供，本组件只保留一个零宽注入点；真实宽度与控件由接线层
/// 通过 `view(for:)` 取得槽位后注入，避免在规格未裁定的地方写死数值。
final class FFWindowChromeBar: NSView {

    private let rootStack = NSStackView()
    private let searchButton = NSButton(title: "搜索", target: nil, action: nil)
    private let searchField = NSSearchField()
    private let leftTabGroup = FFChromeTabGroupContainer()
    private let rightTabGroup = FFChromeTabGroupContainer()

    private(set) var slotItems: [FFR1ChromeItem] = []
    private var slotViews: [FFR1ChromeItem: NSView] = [:]
    private(set) var isSearchExpanded = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildSlots()
        applySearchState()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 接线层 API

    /// 取某个槽位的宿主视图，供 R1-B 任务 7/8 注入真实控件（标签条、导航、日夜/单双切换）。
    /// 顺序本身不允许改：槽位只在 `buildSlots()` 里按 `orderedItems` 一次性建立。
    func view(for item: FFR1ChromeItem) -> NSView? { slotViews[item] }

    /// 搜索为「点击展开」式：默认只显示按钮，展开后才出现输入框。
    func setSearchExpanded(_ expanded: Bool) {
        guard expanded != isSearchExpanded else { return }
        isSearchExpanded = expanded
        applySearchState()
    }

    func toggleSearch() { setSearchExpanded(!isSearchExpanded) }

    // MARK: - 构建

    private func buildSlots() {
        rootStack.orientation = .horizontal
        rootStack.distribution = .fill
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        let inset = CGFloat(FFR1HeroMetrics.horizontalPadding)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
            // 标签条并入 chrome 行；条的总高由接线层决定，这里只保证不会矮于标签条。
            heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(FFR1ChromeMetrics.tabStripHeight))
        ])

        for item in FFR1ChromeMetrics.orderedItems {
            let slot = makeSlotView(for: item)
            slotViews[item] = slot
            slotItems.append(item)
            rootStack.addArrangedSubview(slot)
        }
    }

    private func makeSlotView(for item: FFR1ChromeItem) -> NSView {
        switch item {
        case .trafficLights:
            // 零宽注入点：红绿灯属于系统窗口，不在此组件里画假按钮。
            return NSView()
        case .leftTabGroup:
            return leftTabGroup
        case .rightTabGroup:
            return rightTabGroup
        case .search:
            return makeSearchSlot()
        case .backForward, .sidebarToggle, .themeToggle, .paneModeToggle:
            return makePlaceholderButton(for: item)
        }
    }

    private func makePlaceholderButton(for item: FFR1ChromeItem) -> NSButton {
        let title: String
        switch item {
        case .backForward:     title = "‹ ›"
        case .sidebarToggle:   title = "☰"
        case .themeToggle:     title = "☾"
        case .paneModeToggle:  title = "▥"
        default:               title = ""
        }
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        return button
    }

    private func makeSearchSlot() -> NSStackView {
        let slot = NSStackView(views: [searchButton, searchField])
        slot.orientation = .horizontal
        searchField.placeholderString = "搜索"
        return slot
    }

    private func applySearchState() {
        searchField.isHidden = !isSearchExpanded
    }

    // MARK: - 测试探针（不参与生产布局判定）

    var slotItemsForTesting: [FFR1ChromeItem] { slotItems }
    var arrangedSlotCountForTesting: Int { rootStack.arrangedSubviews.count }
    var searchFieldIsHiddenForTesting: Bool { searchField.isHidden }
    var searchButtonTitleForTesting: String { searchButton.title }
    var tabGroupsClipForTesting: Bool {
        leftTabGroup.clipsContentForTesting && rightTabGroup.clipsContentForTesting
    }
    var tabGroupsRelinquishWidthFirstForTesting: Bool {
        leftTabGroup.relinquishesWidthFirstForTesting && rightTabGroup.relinquishesWidthFirstForTesting
    }
}

/// 可横向截断的标签组容器：内部内容按自然宽度排列，超出容器宽度时裁掉，
/// 不换行、不反向挤压相邻的 8 个槽位。窗口变窄时优先让标签组让出宽度。
private final class FFChromeTabGroupContainer: NSView {

    private let content = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        content.orientation = .horizontal
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        // 刻意不钉 trailing：内容宽度由子视图决定，超出部分靠 masksToBounds 裁掉。
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 供接线层放进真实标签视图。
    func addTabView(_ view: NSView) { content.addArrangedSubview(view) }

    var clipsContentForTesting: Bool { wantsLayer && (layer?.masksToBounds ?? false) }
    var relinquishesWidthFirstForTesting: Bool {
        contentCompressionResistancePriority(for: .horizontal) == .defaultLow
    }
    var contentTrailingUnpinnedForTesting: Bool {
        !constraints.contains { $0.secondAttribute == .trailing && $0.firstItem === content }
    }
}
