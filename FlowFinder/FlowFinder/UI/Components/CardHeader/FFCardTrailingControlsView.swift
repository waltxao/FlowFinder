import AppKit

/// H03（Plan 08 · M2）：L3 复合组件层 —— 卡头右侧控件簇。
///
/// 计划结构：`[ 插件药丸槽 ] —(8pt)— [ 视图圆钮 | 排序与分组圆钮 | 更多圆钮 ]`。
///
/// 两种装配模式：
/// · `.standard`：自建三颗 28×28 `FFGlassOrbButton`（视图 / 排序与分组 / 更多），
///   自带一枚 `FFGlassPillCapsule` 承载材质 —— 这是 Plan 08 的目标形态，
///   也是「窄卡仍保留 3 颗圆钮、只折叠插件药丸」这条硬要求的落点；
/// · `.hosted(buttons:)`：宿主把**既有**按钮实例交进来托管，组件只负责
///   ① 提供唯一一层玻璃（`capsuleBackingViewForTesting`）、② 提供插件药丸槽。
///   目录卡走这条：它的四枚按钮（终端 / 分组 / 视图 / 更多）被 7 个测试类逐条断言过
///   个数、顺序与 tooltip 语义，**不许为了排版美观削弱既有断言**，因此实例不搬家、
///   只把「玻璃 + 插件药丸」这件事从卡片里抽到本层。
///
/// 依赖铁律：本层只 import AppKit，动作全部经闭包上抛给 L1。
final class FFCardTrailingControlsView: NSView {

    enum Metrics {
        static let orbSpacing: CGFloat = 6
        static let pillToOrbsGap: CGFloat = 8
        /// 窄卡阈值：小于它折叠插件图标（只留拼图钮）。
        ///
        /// Wave 3 · W3-2.2：420 → **取 `FFCardHeaderTier.midThreshold`（450）**。
        /// 旧值 420 是这批阈值里唯一的孤立常量 —— 卡头三档的窄卡边界在
        /// `FFCardHeaderTier` 里是 450，两处不等会在 420–449 这段宽度上打架：
        /// 卡头按「窄卡」把操作全折进 `⋯`，插件槽却仍按「非窄」展开药丸，
        /// 真机上就是「只剩一个按钮，旁边却挂着一整条插件药丸」。
        /// 现在直接引用真源，不再自己写一份。
        static var narrowWidth: CGFloat { FFCardHeaderTier.midThreshold }
        static let orbSide: CGFloat = 28
    }

    enum Assembly {
        /// 自建三颗圆钮（目标形态）。
        case standard
        /// 宿主注入既有按钮（保留实例身份与顺序）。
        case hosted([NSButton])
    }

    // MARK: - 动作出口（standard 模式由组件回传；hosted 模式宿主自己绑 target/action）

    var onToggleViewMode: (() -> Void)?
    var onShowSortAndGroupMenu: ((NSView) -> Void)?
    var onShowMoreMenu: ((NSView) -> Void)?
    var onPluginAction: ((String) -> Void)?
    var onManagePlugins: (() -> Void)?
    var onPinnedListChanged: (() -> Void)?

    // MARK: - 子视图

    /// 插件药丸槽（两种模式都有）。hosted 模式下由宿主决定挂点。
    let pluginSlot = FFCardPluginPillSlot()

    private(set) var viewModeButton = FFGlassOrbButton(icon: .viewGrid,
                                                       toolTip: "切换图标 / 列表视图")
    private(set) var sortAndGroupButton = FFGlassOrbButton(icon: .arrowUpDown,
                                                           toolTip: "排序与分组")
    private(set) var moreButton = FFGlassOrbButton(icon: .ellipsis,
                                                    toolTip: "更多操作")
    private let orbRow = NSStackView()
    private let rootRow = NSStackView()
    /// 唯一一层玻璃：standard 模式承载自己的三颗圆钮，hosted 模式交给宿主包它自己的按钮。
    private let capsule = FFGlassPillCapsule()
    private let assembly: Assembly
    private(set) var hostedButtons: [NSButton] = []

    init(assembly: Assembly = .standard) {
        self.assembly = assembly
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        if case .standard = assembly { wireActions() }
    }

    /// 便捷构造：托管既有按钮（目录卡用）。
    convenience init(hosting buttons: [NSButton]) {
        self.init(assembly: .hosted(buttons))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFCardTrailingControlsView 不支持 IB 初始化") }

    // MARK: - 构建

    private func build() {
        orbRow.orientation = .horizontal
        orbRow.alignment = .centerY
        orbRow.spacing = Metrics.orbSpacing
        orbRow.translatesAutoresizingMaskIntoConstraints = false

        switch assembly {
        case .standard:
            for orb in [viewModeButton, sortAndGroupButton, moreButton] {
                orbRow.addArrangedSubview(orb)
            }
            capsule.translatesAutoresizingMaskIntoConstraints = false
            addSubview(capsule)
            capsule.addArranged(orbRow)
        case .hosted(let buttons):
            // hosted：按钮留在宿主视图树里（既有约束不动），组件只提供玻璃和药丸。
            hostedButtons = buttons
        }

        pluginSlot.onPluginAction = { [weak self] id in self?.onPluginAction?(id) }
        pluginSlot.onManagePlugins = { [weak self] in self?.onManagePlugins?() }
        pluginSlot.onPinnedListChanged = { [weak self] _ in self?.onPinnedListChanged?() }

        guard case .standard = assembly else {
            // hosted：组件自身只承载插件药丸槽（玻璃背板由宿主钉到自己的按钮簇上）。
            pluginSlot.translatesAutoresizingMaskIntoConstraints = false
            addSubview(pluginSlot)
            NSLayoutConstraint.activate([
                pluginSlot.leadingAnchor.constraint(equalTo: leadingAnchor),
                pluginSlot.trailingAnchor.constraint(equalTo: trailingAnchor),
                pluginSlot.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            return
        }
        rootRow.orientation = .horizontal
        rootRow.alignment = .centerY
        rootRow.spacing = Metrics.pillToOrbsGap
        rootRow.translatesAutoresizingMaskIntoConstraints = false
        rootRow.addArrangedSubview(pluginSlot)
        rootRow.addArrangedSubview(capsule)
        addSubview(rootRow)
        NSLayoutConstraint.activate([
            rootRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootRow.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: Metrics.orbSide),
        ])
    }

    private func wireActions() {
        viewModeButton.target = self
        viewModeButton.action = #selector(handleViewMode(_:))
        sortAndGroupButton.target = self
        sortAndGroupButton.action = #selector(handleSortAndGroup(_:))
        moreButton.target = self
        moreButton.action = #selector(handleMore(_:))
    }

    // MARK: - 动作

    @objc private func handleViewMode(_ sender: Any?) { onToggleViewMode?() }
    @objc private func handleSortAndGroup(_ sender: Any?) { onShowSortAndGroupMenu?(sortAndGroupButton) }
    @objc private func handleMore(_ sender: Any?) { onShowMoreMenu?(moreButton) }

    // MARK: - 状态

    /// 视图模式图标：列表态画「网格」（点它切到网格），网格态画「列表」。
    func setViewMode(_ mode: ViewMode) {
        guard case .standard = assembly else { return }
        let icon: FFIconName = mode == .list ? .viewGrid : .list
        viewModeButton.toolTip = mode == .list ? "切换到图标视图" : "切换到列表视图"
        viewModeButton.updateIcon(icon)
    }

    /// 排序或分组非默认时把圆钮染成强调色（卡头一眼可见当前分组）。
    func setSortAndGroupActive(_ active: Bool) {
        guard case .standard = assembly else { return }
        sortAndGroupButton.contentTintColor = active ? FFAccent.current : .secondaryLabelColor
    }

    /// 紧凑卡头 / 窄卡：折叠插件图标，只留拼图钮；圆钮永远保留。
    func setCompact(_ compact: Bool) { pluginSlot.setCollapsedToPuzzleOnly(compact) }

    func reloadPinnedPlugins() { pluginSlot.reloadPinnedPlugins() }

    override func layout() {
        super.layout()
        // **P14-B1（P0）**：仅 `.standard` 模式本视图才包含整排右侧控件宽度；
        // `.hosted` 模式下本视图仅包住 `pluginSlot` 自身（宽约 70–110pt，恒 < 450pt），
        // 绝不能拿自身 `bounds.width` 覆盖宿主 `FFWorkspaceCardView` 注入的 `hostCardWidth` ——
        // 否则每次 layout 都会把宽卡（≥680pt）的常驻插件图标重新折没。
        guard case .standard = assembly else { return }
        pluginSlot.setCollapsedToPuzzleOnly(bounds.width > 0 && bounds.width < Metrics.narrowWidth)
    }

    // MARK: - 测试访问器

    var orbCountForTesting: Int {
        if case .standard = assembly { return orbRow.arrangedSubviews.count }
        return hostedButtons.count
    }
    var pinnedPluginIDsForTesting: [String] { pluginSlot.pinnedPluginIDsForTesting }
    var isPluginSlotCollapsedForTesting: Bool { pluginSlot.isCollapsedForTesting }
    var usesNativeGlassForTesting: Bool { capsule.usesNativeGlassForTesting }
    var hostedButtonsForTesting: [NSButton] { hostedButtons }
    /// 唯一一层玻璃背板：hosted 模式下由宿主把它钉到自己的按钮簇上。
    var capsuleBackingViewForTesting: FFGlassPillCapsule { capsule }
}
