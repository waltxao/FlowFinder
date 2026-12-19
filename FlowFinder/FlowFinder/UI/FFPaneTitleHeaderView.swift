import AppKit

/// 单栏大标题区（B2 §3.4）：22pt 标题 + 计数。
/// 搜索统一放在 26pt 工具栏，大标题区不再重复提供搜索框。
/// 工具标签下由控制器把高度收为 0，标题区隐藏；双栏文件标签与单栏同构（L0 §5.11 第四轴 D）。
final class FFPaneTitleHeaderView: NSView {
    /// 任务 9 接线：B2 对外契约（update / isHidden / 高度约束 / 测试探针）
    /// 全部保留，内部改由 R1 的 FFHeroHeaderView 承载两态与动作簇。
    private let hero = FFHeroHeaderView()
    private var currentTitle = ""
    private var currentCount = 0
    private var currentBreadcrumb = ""

    /// 动作簇回调：由 MainWindowController 接到本栏工具栏的既有入口，避免死按钮。
    var onHeroAction: ((FFR1PaneHeaderItem, NSButton) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        hero.translatesAutoresizingMaskIntoConstraints = false
        // 字体唯一真源 = FFDesign.Font / FFDesign.Text；字号取 FFR1HeroMetrics，
        // 不在本类里写死 21/10 字面量。
        hero.applyFonts(
            title: FFDesign.Font.system(CGFloat(FFR1HeroMetrics.titleFontSize), weight: .semibold),
            count: FFDesign.Font.system(CGFloat(FFR1HeroMetrics.countFontSize)),
            breadcrumb: FFDesign.Text.caption)
        hero.onPaneHeaderAction = { [weak self] item, button in
            self?.onHeroAction?(item, button)
        }
        addSubview(hero)
        NSLayoutConstraint.activate([
            hero.leadingAnchor.constraint(equalTo: leadingAnchor),
            hero.trailingAnchor.constraint(equalTo: trailingAnchor),
            hero.topAnchor.constraint(equalTo: topAnchor),
            hero.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// B2 原契约：标题与项数由 MainWindowController 灌入。
    func update(title: String, count: Int) {
        currentTitle = title
        currentCount = count
        hero.configure(directoryName: title, itemCount: count, breadcrumb: currentBreadcrumb)
    }

    /// 任务 9：收起态显示面包屑（目录路径），由 MainWindowController 灌入。
    func setBreadcrumb(_ text: String) {
        currentBreadcrumb = text
        hero.configure(directoryName: currentTitle, itemCount: currentCount, breadcrumb: text)
    }

    /// 任务 9：列表滚动触发两态（下滚收起 34 / 回顶展开 46）。
    ///
    /// Plan 10C · T6：收起动画必须尊重「减弱动态效果」——
    /// 旧实现无条件 `animated: true`，开着降动效的用户每次滚过 16pt 都会看到
    /// 一次 0.2s 的高度过渡（与卡片头的 `headerCompactDuration` 同一口径：
    /// `FFAccessibilityDisplay.reduceMotion` 为真时直接落值）。
    /// 两态高度与过渡时长仍完全由 `FFR1HeroMetrics` 唯一真源给出，本类不写数字。
    func setCollapsed(_ collapsed: Bool) {
        hero.setCollapsed(collapsed, animated: !FFAccessibilityDisplay.reduceMotion)
    }

    var titleForTesting: String { hero.titleForTesting }
    var countForTesting: String { hero.countForTesting }
    var heroForTesting: FFHeroHeaderView { hero }
}