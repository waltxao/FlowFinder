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
        actionCluster.spacing = 6
        for item in FFR1PaneHeaderMetrics.orderedItems {
            let button = NSButton(title: item.title, target: nil, action: nil)
            button.bezelStyle = .rounded
            actionCluster.addArrangedSubview(button)
        }

        let content = NSStackView(views: [infoStack, breadcrumbLabel, actionCluster])
        content.orientation = .horizontal
        content.spacing = 10
        content.distribution = .fill
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor,
                                             constant: CGFloat(FFR1HeroMetrics.horizontalPadding)),
            content.trailingAnchor.constraint(equalTo: trailingAnchor,
                                              constant: -CGFloat(FFR1HeroMetrics.horizontalPadding)),
            content.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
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
    var paneHeaderActionsForTesting: [String] {
        actionCluster.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
    }
}
