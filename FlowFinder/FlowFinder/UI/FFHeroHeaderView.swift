import AppKit

/// R1 hero 面板头：展开 56pt（目录名 + 项数），列表下滚收起 32pt（面包屑）。
///
/// 规格：`docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md` R1 轴 1 / 轴 4。
/// **本批只交付组件本身，不接线到 MainWindowController**——窗口级条重排与 26pt 工具栏行
/// 废除属 R1-B，需要真机走查与全量回归后才动，避免把当前可用界面改坏。
///
/// 字体不在本组件内设置：项目唯一字体令牌是 `FFDesign.Text`，接线时由父层统一注入，
/// 避免产生第二套字号来源。组件只负责「状态、内容显隐、动作簇常驻」。
final class FFHeroHeaderView: NSView {

    private(set) var isCollapsed = false

    /// 任务 9：动作簇三枚的回调，由接线层注入（组件只引用 FFR1*，不引用项目其它类型，
    /// 因此 verify-r1-spec.swift 的独立编译通道不受影响）。
    var onPaneHeaderAction: ((FFR1PaneHeaderItem, NSButton) -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private let breadcrumbLabel = NSTextField(labelWithString: "")
    private let actionCluster = NSStackView()
    private var appliedHeight: Double = FFR1HeroMetrics.expandedHeight

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildSubviews()
        applyState(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(directoryName: String, itemCount: Int, breadcrumb: String) {
        titleLabel.stringValue = directoryName
        countLabel.stringValue = "\(itemCount) 项"
        breadcrumbLabel.stringValue = breadcrumb
    }

    /// 任务 9 接线层注入字体：本组件只 import AppKit、不引用项目类型，
    /// 因此字体必须由父层（FFPaneTitleHeaderView）用唯一真源 FFDesign.Font 传入，
    /// 字号取 FFR1HeroMetrics。这样 swiftc 独立编译通道（verify-r1-spec.swift）仍可用。
    func applyFonts(title: NSFont, count: NSFont, breadcrumb: NSFont) {
        titleLabel.font = title
        countLabel.font = count
        breadcrumbLabel.font = breadcrumb
    }

    func setCollapsed(_ collapsed: Bool, animated: Bool = true) {
        guard collapsed != isCollapsed else { return }
        isCollapsed = collapsed
        applyState(animated: animated)
    }

    private func buildSubviews() {
        let infoStack = NSStackView(views: [titleLabel, countLabel])
        infoStack.orientation = .horizontal
        infoStack.spacing = 10

        actionCluster.orientation = .horizontal
        actionCluster.spacing = 2
        for (index, item) in FFR1PaneHeaderMetrics.orderedItems.enumerated() {
            // R1/T4：旧的 .rounded 灰底文字大按钮视觉陈旧且抢标题。改成无边框纯图标按钮
            // （26×26、圆角 6、悬停淡灰底），图标走 SF Symbols，无障碍标签与 tooltip 保留中文名。
            let button = NSButton(title: "", target: nil, action: nil)
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.setButtonType(.momentaryChange)
            button.imagePosition = .imageOnly
            button.image = FFIcon.template(item.icon, size: 15)
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = item.tooltip
            button.setAccessibilityLabel(item.title)
            button.tag = index
            button.target = self
            button.action = #selector(handlePaneHeaderAction(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 26).isActive = true
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            button.wantsLayer = true
            button.layer?.ff_applyContinuousCorner(6)
            actionCluster.addArrangedSubview(button)
            paneHeaderButtons.append(button)
        }

        let content = NSStackView(views: [infoStack, breadcrumbLabel, actionCluster])
        content.orientation = .horizontal
        content.spacing = 10
        content.distribution = .fill
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        setAccessibilityElement(false)
        titleLabel.setAccessibilityLabel("当前文件夹")

        // 左右内衬刻意用 `.defaultHigh`（750）而不是 required（1000）。
        //
        // 为什么：卡片包裹视图在**离屏首帧**宽度为 0（`FFCardWrapperView` 的
        // autoresizing 约束给出 `width == 0`），而 content 里的标题 / 面包屑 /
        // 按钮簇各自有固有宽度。两条 required 的 ±14pt 内衬与那些固有宽度
        // 在 0 宽下互斥 —— 每帧都会记一条 `Conflicting constraints detected`，
        // 全量测试能刷出十万条以上（把真正的布局异常淹掉）。
        //
        // 750 低于 content 的 content-compression-resistance（也是 750 起，
        // 文字类控件常被抬到 751+），因此：
        //   · 正常宽度下内衬照常生效，视觉零变化；
        //   · 0 宽 / 极窄时内衬让步，冲突消失。
        // 严禁改成 `.fittingSize` 或直接删除 —— 那会让卡头在真机上贴死左右边沿。
        let leading = content.leadingAnchor.constraint(
            equalTo: leadingAnchor,
            constant: CGFloat(FFR1HeroMetrics.horizontalPadding))
        leading.priority = .defaultHigh
        let trailing = content.trailingAnchor.constraint(
            equalTo: trailingAnchor,
            constant: -CGFloat(FFR1HeroMetrics.horizontalPadding))
        trailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            leading,
            trailing,
            content.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    /// R1/T4：卡头三枚无边框图标按钮（测试与悬停样式都读它）。
    private(set) var paneHeaderButtons: [NSButton] = []

    /// 悬停淡灰底（26×26 圆角 6）。
    func setPaneHeaderButtonHovering(_ hovering: Bool, at index: Int) {
        guard paneHeaderButtons.indices.contains(index) else { return }
        let button = paneHeaderButtons[index]
        button.layer?.backgroundColor = hovering
            ? ffLayerColor(NSColor.labelColor.withAlphaComponent(0.08), in: effectiveAppearance)
            : NSColor.clear.cgColor
    }

    /// 供测试断言：按钮必须是纯图标、无边框、26×26。
    var paneHeaderButtonsForTesting: [NSButton] { paneHeaderButtons }

    @objc private func handlePaneHeaderAction(_ sender: NSButton) {
        let items = FFR1PaneHeaderMetrics.orderedItems
        guard sender.tag >= 0, sender.tag < items.count else { return }
        onPaneHeaderAction?(items[sender.tag], sender)
    }

    private func applyState(animated: Bool) {
        titleLabel.isHidden = isCollapsed
        countLabel.isHidden = isCollapsed
        breadcrumbLabel.isHidden = !isCollapsed
        appliedHeight = FFR1HeroMetrics.height(isCollapsed: isCollapsed)
        // 动画由 R1-B 接线时交给 NSAnimationContext（duration = FFR1HeroMetrics.transitionDuration）；
        // 组件本身只保证状态切换是同步、可断言的。
        _ = animated
    }

    // MARK: - 测试探针（不参与生产布局判定）

    var currentHeightForTesting: Double { appliedHeight }
    var showsTitleForTesting: Bool { !titleLabel.isHidden }
    var showsBreadcrumbForTesting: Bool { !breadcrumbLabel.isHidden }
    var actionItemCountForTesting: Int { actionCluster.arrangedSubviews.count }
    var titleForTesting: String { titleLabel.stringValue }
    var countForTesting: String { countLabel.stringValue }
    var breadcrumbForTesting: String { breadcrumbLabel.stringValue }
    var titleFontSizeForTesting: Double { Double(titleLabel.font?.pointSize ?? 0) }
    var countFontSizeForTesting: Double { Double(countLabel.font?.pointSize ?? 0) }
    var breadcrumbFontSizeForTesting: Double { Double(breadcrumbLabel.font?.pointSize ?? 0) }
    var paneHeaderActionsForTesting: [String] {
        actionCluster.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
    }
}
