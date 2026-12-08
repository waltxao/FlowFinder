import Cocoa

/// 设置页视觉 A（2026-10-21 用户确认）：12pt 卡片 / 40pt 行 / 24–28 控件 / 13·11 字。
enum FFSettingsMetrics {
    static let cardRadius: CGFloat = 12
    static let rowHeight: CGFloat = 40
    static let controlHeight: CGFloat = 26
    static let cardPadding: CGFloat = 16
    static let rowSpacing: CGFloat = 2
    static let titleFontSize: CGFloat = 13
    static let descFontSize: CGFloat = 11
}

// MARK: - SettingsRowView

/// 设置行视图：左侧标题+描述，右侧控件（toggle/popup/segmented/input/button/slider/color）
/// 液态玻璃卡片内行样式：行高 36pt，无分隔线（用 spacing 替代），悬停时微弱背景高亮
class SettingsRowView: NSView {

    private let titleLabel = NSTextField(labelWithString: "")
    private let descLabel = NSTextField(labelWithString: "")
    /// 右侧控件容器
    private let controlContainer = NSView()
    /// 全宽内容模式标志（setFullWidthContent 设置；true 时 controlContainer 撑满整行）
    private var isFullWidthContent = false
    /// 窄行紧凑布局：标题在上、控件换行占满整行（真机 240pt 卡片下分段控件放不下横向并排）。
    private(set) var isCompactLayout = false
    /// 触发紧凑布局的行宽阈值：横向并排时控件区至少要留出三枚中文分段的固有宽度（228pt）。
    static let compactWidthThreshold: CGFloat = 300
    private var wideConstraints: [NSLayoutConstraint] = []
    private var compactConstraints: [NSLayoutConstraint] = []
    /// 紧凑布局下额外生效的「控件在描述下方」约束（无描述时整条不生效，避免空描述多撑 14pt）。
    private var compactDescConstraint: NSLayoutConstraint?
    /// 控件原始横向 hugging 优先级（切换紧凑布局后要能还原）。
    private var originalHugging: [ObjectIdentifier: NSLayoutConstraint.Priority] = [:]
    /// 紧凑布局下用的短标签（如「跟随访达」→「跟随」）。空 = 不换标签。
    private var compactLabels: [String] = []
    /// 宽布局下用的原标签（换回时用）。
    private var wideLabels: [String] = []
    /// 当前已应用的标签组（避免在 layout() 里重复 setLabel 触发 intrinsic 失效）。
    private var appliedLabels: [String] = []
    /// 测试钩子：setLabel 被真正执行的累计次数。稳定态应当只执行一次，
    /// 每轮 layout 都重刷就说明行在宽/紧凑之间振荡（崩溃根因）。
    private(set) var segmentedLabelApplyCountForTesting = 0
    /// 上一次处于宽布局时实测到的「横向并排所需行宽」。
    ///
    /// 存在的唯一原因是打断自激振荡：标签换短 → 控件固有宽变小 → requiredWideWidth()
    /// 变小 → 判定「现在放得下了」→ 换回长标签 → 需要宽变大 → 又放不下……每一趟都要
    /// invalidateIntrinsicContentSize 并在 layout 栈内改约束，AppKit 报
    /// "marked as needing another Update Constraints pass ... more than there are views"
    /// 后以 NSGenericException 崩溃（真机 2026-11-25 21:13 三次复现）。
    /// 因此判定只用**宽布局下**测到的值：进入紧凑态后该值冻结，不再被自己的结果反向影响。
    private var wideRequiredWidth: CGFloat = 0
    /// 悬停背景层（微弱高亮）
    private let hoverBackground = NSView()
    /// 悬停追踪区域
    private var trackingArea: NSTrackingArea?

    /// 标题
    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }

    /// 描述（可选，留空则隐藏）
    var desc: String {
        get { descLabel.stringValue }
        set {
            descLabel.stringValue = newValue
            descLabel.isHidden = newValue.isEmpty
            // 紧凑布局下这条约束是否生效取决于描述有无，改描述时同步一次。
            compactDescConstraint?.isActive = isCompactLayout && !descLabel.isHidden
        }
    }

    init(title: String, desc: String = "", control: NSView? = nil) {
        super.init(frame: .zero)
        setupUI()
        self.title = title
        self.desc = desc
        if let control = control {
            setControl(control)
        }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        wantsLayer = true

        // 悬停背景层（默认透明，悬停时显示微弱高亮）
        hoverBackground.wantsLayer = true
        hoverBackground.layer?.backgroundColor = NSColor.clear.cgColor
        hoverBackground.layer?.ff_applyContinuousCorner(8)
        hoverBackground.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hoverBackground)

        titleLabel.font = FFDesign.Font.system( FFSettingsMetrics.titleFontSize)
        titleLabel.textColor = NSColor.labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        // v0.8.1 取证轮真缺陷修复：设置面板被卡片挤窄时，三枚分段控件被压成
        // 「跟随... 总是... 总是...」。左侧标题必须让位（截尾）而不是牺牲控件，
        // 因此把标题/描述的横向抗压缩降到最低，控件的抗压缩在 segmentedRow 里拉满。
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        descLabel.font = FFDesign.Font.system( FFSettingsMetrics.descFontSize)
        descLabel.textColor = NSColor.secondaryLabelColor
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        descLabel.isHidden = true
        descLabel.setContentHuggingPriority(.required, for: .vertical)
        descLabel.lineBreakMode = .byTruncatingTail
        descLabel.maximumNumberOfLines = 1
        descLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        controlContainer.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(descLabel)
        addSubview(controlContainer)

        // 公共约束（宽/紧凑两种布局共用）
        NSLayoutConstraint.activate([
            // 悬停背景填满行
            hoverBackground.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            hoverBackground.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            hoverBackground.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            hoverBackground.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            // 左侧文本区（左沿 + 顶沿两布局一致）
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 9),

            descLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            descLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
        ])

        // 宽布局（横向并排）：标题左、控件右、垂直居中。
        // 标题必须止步于控件区左侧，否则窄面板下标题会压到分段控件下面。
        wideConstraints = [
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlContainer.leadingAnchor, constant: -12),
            descLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlContainer.leadingAnchor, constant: -12),
            controlContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            controlContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            controlContainer.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 7),
            controlContainer.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -7),
        ]

        // 紧凑布局（上下堆叠）：标题/描述在上占满整行，控件单独一行铺满行宽。
        // 真机证据：卡片 225pt 时行宽 193pt，三枚中文分段固有 228pt —— 横向并排
        // 无论怎么调优先级都放不下，控件只能被裁成「跟随.../总是...」。
        compactConstraints = [
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            descLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            controlContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            controlContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            controlContainer.topAnchor.constraint(greaterThanOrEqualTo: titleLabel.bottomAnchor, constant: 6),
            controlContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ]

        compactDescConstraint = controlContainer.topAnchor.constraint(
            equalTo: descLabel.bottomAnchor, constant: 6)

        NSLayoutConstraint.activate(wideConstraints)

        // 行高 40pt（无描述时），有描述时自适应
        bottomAnchor.constraint(greaterThanOrEqualTo: descLabel.bottomAnchor, constant: 9).isActive = true
        bottomAnchor.constraint(greaterThanOrEqualTo: titleLabel.bottomAnchor, constant: 9).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: FFSettingsMetrics.rowHeight).isActive = true
    }

    // MARK: - 悬停效果

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = FFMotion.animationDuration(0.15)
            hoverBackground.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05),
                                                                  in: effectiveAppearance)
        })
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = FFMotion.animationDuration(0.15)
            hoverBackground.layer?.backgroundColor = NSColor.clear.cgColor
        })
    }

    // MARK: - v0.8.1 取证轮：窄行紧凑布局

    /// 行宽不足以横向并排时切到「标题在上、控件换行」的堆叠布局。
    ///
    /// 判别依据是真机实测：卡片 225pt → 行 193pt，三枚中文分段的固有宽度 228pt，
    /// 横向并排无论怎么调优先级都放不下（唯一后果是被裁成「跟随.../总是...」）。
    /// 因此不是靠优先级硬顶，而是换布局：控件独占一行，宽度够就完整显示。
    override func layout() {
        super.layout()
        guard bounds.width > 1, !isFullWidthContent, !isApplyingLayoutMode else { return }
        // R1/T5 追加：只看固定阈值不够 —— 卡片 440pt 时行宽还有 390pt，
        // 高于阈值所以走「横向并排」，但标题「默认操作行为」+ 三枚分段（固有 228pt）
        // 实际需要 ~363pt，剩下的余量被内边距吃掉，标题就被截成「默认操…」。
        // 现在按**需要的宽度**判定：标题固有宽 + 控件固有宽 + 左右内边距（16+16+12）。
        //
        // P0 崩溃修复（2026-11-25）：判定基准必须冻结，否则自激振荡 ——
        //   紧凑短标签 → 控件固有宽变小 → requiredWideWidth() 变小 → 「放得下了」
        //   → 换回长标签 → 需要宽变大 → 又放不下 …… 每一趟都在 layout 栈内
        //   invalidateIntrinsicContentSize 并改约束，AppKit 抛
        //   NSGenericException("marked as needing another Update Constraints pass …
        //   more than there are views") 直接 SIGTRAP（真机 21:13 三次复现）。
        // 现在：只有处于宽布局时才重新实测基准；进入紧凑态后基准冻结，
        // 且退出紧凑要再多出 layoutHysteresis 的余量，形成迟滞带。
        if !isCompactLayout {
            wideRequiredWidth = max(Self.compactWidthThreshold, requiredWideWidth())
        }
        let needWidth = wideRequiredWidth + (isCompactLayout ? Self.layoutHysteresis : 0)
        let wantCompact = bounds.width < Self.compactWidthThreshold
            || bounds.width < needWidth
        if wantCompact != isCompactLayout {
            applyCompactLayout(wantCompact)
        }
    }

    /// 紧凑 ↔ 宽布局之间的迟滞余量：退出紧凑要比进入紧凑多出 12pt，
    /// 避免行宽停在阈值上时来回翻转。
    static let layoutHysteresis: CGFloat = 12

    /// 横向并排所需的最小行宽（标题不截断 + 控件完整）。
    private func requiredWideWidth() -> CGFloat {
        let titleWidth = ceil(titleLabel.intrinsicContentSize.width)
        let descWidth = descLabel.isHidden ? 0 : ceil(descLabel.intrinsicContentSize.width)
        let controlWidth = max(controlContainer.fittingSize.width,
                              controlContainer.intrinsicContentSize.width)
        // 16（左）+ 12（标题与控件间距）+ 16（右）
        return max(titleWidth, descWidth) + controlWidth + 44
    }

    /// 切换宽/紧凑约束组。两组的 leading/top 相同、其余互斥，切换是原子的。
    /// applyCompactLayout 正在执行：layout() 期间改约束/换标签会立刻再排一次布局，
    /// 用这个标志挡住重入，保证一次模式切换只排一次。
    private var isApplyingLayoutMode = false

    private func applyCompactLayout(_ compact: Bool) {
        guard !isApplyingLayoutMode else { return }
        isApplyingLayoutMode = true
        defer { isApplyingLayoutMode = false }
        isCompactLayout = compact
        NSLayoutConstraint.deactivate(compact ? wideConstraints : compactConstraints)
        NSLayoutConstraint.activate(compact ? compactConstraints : wideConstraints)
        // 有描述时控件接在描述下方；无描述时整条不生效（否则空标签也会撑出间隙）。
        compactDescConstraint?.isActive = compact && !descLabel.isHidden
        applySegmentedLabels(compact: compact)
        // 紧凑布局下控件被 leading/trailing 双钉：把 hugging 降到 .defaultLow，
        // 让它跟着行宽拉伸（而不是缩在固有宽度居中）。
        // 抗压缩**必须保持原值**：降下来会让分段控件被裁成「… … …」，
        // 比原来的「跟随… 总是…」更糟（真机 760pt 窗口复现过）。
        for sub in controlContainer.subviews {
            let id = ObjectIdentifier(sub)
            guard let original = originalHugging[id] else { continue }
            let stretchable = sub is NSSegmentedControl || sub is NSTextField
            sub.setContentHuggingPriority(compact && stretchable ? .defaultLow : original,
                                          for: .horizontal)
        }
        needsLayout = true
    }

    /// 紧凑布局下把分段控件换成短标签：
    /// 全称三枚固有 228pt，短标签（两字）只要 150pt —— 窄面板里这是
    /// 「可读的短标签」与「被裁成省略号」之间的分界。
    private func applySegmentedLabels(compact: Bool) {
        guard !compactLabels.isEmpty, compactLabels.count == wideLabels.count else { return }
        let labels = compact ? compactLabels : wideLabels
        // 同一组标签重复 setLabel 会让 AppKit 每次都 invalidateIntrinsicContentSize
        // （崩溃栈里就是 -[NSSegmentedCell setLabel:forSegment:] → _invalidateIntrinsic…），
        // 在 layout 栈内反复触发就是要命的振荡源。已经应用过的组直接跳过。
        guard labels != appliedLabels else { return }
        appliedLabels = labels
        for sub in controlContainer.subviews {
            guard let segmented = sub as? NSSegmentedControl,
                  segmented.segmentCount == wideLabels.count else { continue }
            let selected = segmented.selectedSegment
            for (index, label) in labels.enumerated() {
                if segmented.label(forSegment: index) != label {
                    segmented.setLabel(label, forSegment: index)
                    segmentedLabelApplyCountForTesting += 1
                }
            }
            segmented.selectedSegment = selected
            segmented.sizeToFit()
        }
    }

    /// 指定紧凑布局下的短标签（与 labels 等长；不传则不换标签）。
    func setCompactLabels(_ labels: [String], wide: [String]) {
        compactLabels = labels
        wideLabels = wide
        applySegmentedLabels(compact: isCompactLayout)
    }

    /// 测试钩子：当前是否处于紧凑（堆叠）布局。
    var isCompactLayoutForTesting: Bool { isCompactLayout }

    // MARK: - v0.8.1 取证轮测试钩子

    /// 测试钩子：行内第一枚 NSSegmentedControl（若有）。
    func firstSegmentedControlForTesting() -> NSSegmentedControl? {
        Self.findSegmented(in: self)
    }

    /// 测试钩子：标题标签。
    var titleLabelForTesting: NSTextField { titleLabel }

    /// 测试钩子：标题是否有一条到控件区左沿的 trailing 约束。
    var titleHasTrailingConstraintForTesting: Bool {
        constraints.contains { c in
            (c.firstItem as? NSView) === titleLabel
                && c.firstAttribute == .trailing
                && (c.secondItem as? NSView) === controlContainer
        }
    }

    private static func findSegmented(in view: NSView) -> NSSegmentedControl? {
        if let s = view as? NSSegmentedControl { return s }
        for sub in view.subviews {
            if let found = findSegmented(in: sub) { return found }
        }
        return nil
    }

    /// 设置右侧控件（替换旧控件）
    func setControl(_ control: NSView) {
        controlContainer.subviews.forEach { $0.removeFromSuperview() }
        originalHugging.removeAll()
        control.translatesAutoresizingMaskIntoConstraints = false
        let id = ObjectIdentifier(control)
        originalHugging[id] = control.contentHuggingPriority(for: .horizontal)
        controlContainer.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: controlContainer.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: controlContainer.trailingAnchor),
            control.topAnchor.constraint(equalTo: controlContainer.topAnchor),
            control.bottomAnchor.constraint(equalTo: controlContainer.bottomAnchor),
        ])
    }

    /// 全宽内容模式：内容视图铺满整行（不挤在右侧控件区）。
    /// 用于自带完整布局的内容块（标签列表/关于信息/外观选择器）——
    /// 旧实现 setControl 把内容塞进右侧 controlContainer（窄、靠右），
    /// 导致"内容靠右挤/只占右半边"。
    func setFullWidthContent(_ view: NSView) {
        isFullWidthContent = true
        titleLabel.isHidden = true
        descLabel.isHidden = true
        controlContainer.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        controlContainer.addSubview(view)
        // 全宽模式：控件区从行左 16 延伸到行右 -16（内容铺满整行，不挤右侧）
        NSLayoutConstraint.activate([
            controlContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            controlContainer.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            controlContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            view.leadingAnchor.constraint(equalTo: controlContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: controlContainer.trailingAnchor),
            view.topAnchor.constraint(equalTo: controlContainer.topAnchor),
            view.bottomAnchor.constraint(equalTo: controlContainer.bottomAnchor),
        ])
    }

    /// 禁用整行（占位项标注"即将支持"）
    func setDisabled(tooltip: String = "即将支持") {
        titleLabel.textColor = FFVisualTokens.hint
        descLabel.textColor = FFVisualTokens.hint
        controlContainer.subviews.forEach { ($0 as? NSControl)?.isEnabled = false }
        self.toolTip = tooltip
    }
}

// MARK: - SettingsSectionView

/// 设置分区视图：独立实心底卡片，sectionTitle(15pt semibold + 前导图标) + 多个 SettingsRowView
/// 卡片背景为 solidBackground 实心底（Wave4 Task 3：颜色统一走 FFDesign.operationAreaBackground
/// 令牌，日间 #F5F5F5 / 夜间 #2D2D2D，与主窗操作区并排时灰度一致），16pt 内边距，行间用 spacing 替代分隔线
class SettingsSectionView: NSView {
    var noteTokens: [FFNoteSelectorToken] = []


    enum Style {
        case card
        case plain
    }

    private let style: Style
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let rowsStack = NSStackView()
    /// 实心卡片背景（问题 6：改用 macOS 系统设置风格实心卡片，
    /// controlBackgroundColor 深浅色自适应 + 明显边框 + 圆角，文字清晰、整页不透）
    private let solidBackground = NSView()
    /// 内容容器（在背景之上，提供 16pt 内边距）
    private let contentContainer = NSView()

    init(title: String, icon: FFIconName? = nil, style: Style = .card) {
        self.style = style
        super.init(frame: .zero)
        setupUI()
        titleLabel.stringValue = title
        if style == .plain {
            titleLabel.font = FFDesign.Font.system( FFSettingsMetrics.titleFontSize, weight: .semibold)
            solidBackground.isHidden = true
        }
        if let icon = icon {
            iconView.image = FFIcon.template(icon, size: 16)
            iconView.contentTintColor = NSColor.secondaryLabelColor
            iconView.isHidden = false
        }
    }

    /// 布局诊断：记录卡片实际 frame 与内容容器宽度（定位"卡片占半边/内容溢出"）
    /// 每次 layout 都记录（节流：仅当 frame 变化时打印，避免刷屏）
    private var lastLoggedFrame: NSRect = .zero
    public override func layout() {
        super.layout()
        if frame != lastLoggedFrame {
            lastLoggedFrame = frame
            FFDebug.log("[LAYOUT-DIAG] SettingsSectionView '\(titleLabel.stringValue)' frame=\(frame) width=\(frame.width) rowsStack.w=\(rowsStack.frame.width) contentContainer.w=\(contentContainer.frame.width)")
        }
    }

    required init?(coder: NSCoder) {
        self.style = .card
        super.init(coder: coder)
        setupUI()
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: .appearanceChanged, object: nil)
    }

    /// 主题切换时刷新卡片实心底色 + 边框（cgColor 是快照，不自动跟随）
    @objc private func refreshThemeColors() {
        // Wave4 Task 3：卡片底色改读 FFDesign.operationAreaBackground 统一令牌
        // （此前手动 calibratedWhite 1.0/0.16，与主窗操作区 #F5F5F5/#2D2D2D 并排时灰度有可感知差异）
        let cardBG: NSColor = FFDesign.operationAreaBackground
        // T01（2026-11-26）：cgColor 是赋值当刻的快照，必须按当前外观解析后再写 layer，
        // 否则冷启动浅色后切深色，卡片底/边仍停在浅色死值。边框改用系统分隔色，
        // 不再写 calibratedWhite 死值（深浅两态都由系统语义色承担）。
        let appearance = effectiveAppearance
        FFDebug.log("SettingsSection.refreshThemeColors: effective=\(appearance.name) isDark=\(isDarkCardTheme) cardBG=\(cardBG)")
        solidBackground.layer?.backgroundColor = ffLayerColor(cardBG, in: appearance)
        solidBackground.layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: appearance)
        solidBackground.needsDisplay = true
    }

    /// 当前是否深色主题（供边框色选择；底色已由 FFDesign 令牌双值承担）
    private var isDarkCardTheme: Bool {
        ThemeManager.shared.resolvedIsDark
    }

    private func setupUI() {
        wantsLayer = true
        // 监听主题变更，刷新卡片底色与边框（修复深色模式设置页卡片不跟随）
        noteTokens.append(ffObserveSelector(.appearanceChanged, selector: #selector(refreshThemeColors)))

        // 实心卡片背景：底色读 FFDesign.operationAreaBackground 统一令牌（主窗与设置卡片色调一致）
        // + 明显边框 + 圆角。深浅色由 refreshThemeColors 在主题变更时刷新。
        solidBackground.translatesAutoresizingMaskIntoConstraints = false
        solidBackground.wantsLayer = true
        solidBackground.layer?.backgroundColor = ffLayerColor(FFDesign.operationAreaBackground, in: effectiveAppearance)
        solidBackground.layer?.ff_applyContinuousCorner(FFSettingsMetrics.cardRadius)
        solidBackground.layer?.cornerCurve = .continuous
        solidBackground.layer?.borderWidth = 1
        solidBackground.layer?.borderColor = ffLayerColor(NSColor.separatorColor, in: effectiveAppearance)
        addSubview(solidBackground, positioned: .below, relativeTo: nil)

        // 内容容器（提供 16pt 内边距）
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer)

        // 分区标题图标
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.isHidden = true

        // 分区标题（13pt semibold，视觉 A）
        titleLabel.font = FFDesign.Font.system( FFSettingsMetrics.titleFontSize, weight: .semibold)
        titleLabel.textColor = NSColor.labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        // 行堆叠（垂直，spacing 替代分隔线）
        rowsStack.orientation = .vertical
        rowsStack.spacing = FFSettingsMetrics.rowSpacing
        rowsStack.detachesHiddenViews = false
        // v0.7.4 根因修复：不再设 rowsStack.alignment = .width！
        // 运行时证据（LAYOUT-DIAG）：.width alignment 与 addRow/addContentView 的
        // 显式 leading/trailing 约束冲突，导致含 setFullWidthContent 的卡片右对齐塌缩。
        // 行的全宽由 addRow/addContentView 的显式约束保证，不依赖 alignment。
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        contentContainer.addSubview(iconView)
        contentContainer.addSubview(titleLabel)
        contentContainer.addSubview(rowsStack)

        NSLayoutConstraint.activate([
            // 实心背景填满（圆角卡片）
            solidBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            solidBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            solidBackground.topAnchor.constraint(equalTo: topAnchor),
            solidBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 内容容器 16pt 内边距
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: FFSettingsMetrics.cardPadding),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -FFSettingsMetrics.cardPadding),
            contentContainer.topAnchor.constraint(equalTo: topAnchor, constant: FFSettingsMetrics.cardPadding),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -FFSettingsMetrics.cardPadding),

            // 图标
            iconView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            // 标题
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentContainer.trailingAnchor),

            // 行堆叠
            rowsStack.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            rowsStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            rowsStack.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    /// 添加一行（全宽嵌入卡片内容区）
    /// v0.7.4 彻底修复：显式加 leading/trailing 约束钉到 rowsStack 边缘，
    /// 不依赖 rowsStack.alignment=.width 的隐式行为。
    /// 运行时证据（LAYOUT-DIAG）：.width alignment 对部分视图不可靠
    /// （主题卡片塌缩为 286pt 而非全宽 531），显式约束彻底解决。
    func addRow(_ row: SettingsRowView) {
        row.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.addArrangedSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: rowsStack.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: rowsStack.trailingAnchor),
        ])
    }

    /// 添加一个任意内容视图（全宽嵌入，与 addRow 行为一致）
    func addContentView(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.addArrangedSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: rowsStack.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: rowsStack.trailingAnchor),
        ])
    }

    /// R4-13：脚注——只对「说明一件事、但没有开关」的内容使用。
    /// 之前这类说明排成一行设置项（标题加粗、右侧空），用户会去找根本不存在的控件。
    func addFootnote(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = FFDesign.Font.system( FFSettingsMetrics.descFontSize)
        label.textColor = NSColor.secondaryLabelColor
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.addArrangedSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: rowsStack.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: rowsStack.trailingAnchor),
        ])
    }
}

// MARK: - 控件工厂便捷方法

extension SettingsRowView {

    /// 创建带 NSSwitch 的设置行
    static func toggleRow(title: String, desc: String = "", state: Bool, action: ((Bool) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let toggle = NSSwitch()
        toggle.state = state ? .on : .off
        if let action = action {
            toggle.target = SettingsActionTarget.shared
            toggle.action = #selector(SettingsActionTarget.toggleChanged(_:))
            SettingsActionTarget.shared.register(toggle: toggle) { newState in action(newState) }
        }
        toggle.heightAnchor.constraint(equalToConstant: 24).isActive = true
        row.setControl(toggle)
        return row
    }

    /// 创建带 NSPopUpButton 的设置行
    static func popupRow(title: String, desc: String = "", items: [String], selectedIndex: Int = 0, action: ((Int) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let popup = NSPopUpButton()
        popup.addItems(withTitles: items)
        popup.selectItem(at: selectedIndex)
        if let action = action {
            popup.target = SettingsActionTarget.shared
            popup.action = #selector(SettingsActionTarget.popupChanged(_:))
            SettingsActionTarget.shared.register(popup: popup) { idx in action(idx) }
        }
        popup.heightAnchor.constraint(equalToConstant: FFSettingsMetrics.controlHeight).isActive = true
        row.setControl(popup)
        return row
    }

    /// 创建带 NSSegmentedControl 的设置行
    static func segmentedRow(title: String, desc: String = "", labels: [String],
                             compactLabels: [String] = [],
                             selected: Int = 0, action: ((Int) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let segmented = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        segmented.selectedSegment = selected
        // v0.8.1 取证轮真缺陷修复：分段控件必须优先保住固有宽度，
        // 否则窄面板下会被 Compress 成「跟随.../总是...」，用户无法分辨选项。
        segmented.setContentCompressionResistancePriority(.required, for: .horizontal)
        segmented.setContentHuggingPriority(.required, for: .horizontal)
        segmented.segmentStyle = .rounded
        if let action = action {
            segmented.target = SettingsActionTarget.shared
            segmented.action = #selector(SettingsActionTarget.segmentChanged(_:))
            SettingsActionTarget.shared.register(segmented: segmented) { idx in action(idx) }
        }
        segmented.heightAnchor.constraint(equalToConstant: FFSettingsMetrics.controlHeight).isActive = true
        row.setControl(segmented)
        if compactLabels.count == labels.count {
            row.setCompactLabels(compactLabels, wide: labels)
        }
        return row
    }

    /// 创建带 NSSlider 的设置行（离散档位）
    static func sliderRow(title: String, desc: String = "", minValue: Double, maxValue: Double, value: Double, action: ((Double) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let slider = NSSlider(value: value, minValue: minValue, maxValue: maxValue, target: nil, action: nil)
        slider.controlSize = .regular
        if let action = action {
            slider.target = SettingsActionTarget.shared
            slider.action = #selector(SettingsActionTarget.sliderChanged(_:))
            SettingsActionTarget.shared.register(slider: slider) { val in action(val) }
        }
        slider.heightAnchor.constraint(equalToConstant: 24).isActive = true
        row.setControl(slider)
        return row
    }

    /// 创建带颜色选择按钮的设置行
    ///
    /// `allowsCustomColor` 打开时在 7 色预设圆点右侧补一枚原生 `NSColorWell`：
    /// 预设圆点仍是 Finder 7 色快捷入口（一次点击即选中），自定义取色交给系统
    /// `NSColorPanel`（G04：不再自绘取色器）。
    static func colorRow(title: String, desc: String = "", colors: [String], selectedHex: String,
                         allowsCustomColor: Bool = false,
                         action: ((String) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let picker = FFColorPickerView(colors: colors,
                                       selectedHex: selectedHex,
                                       allowsCustomColor: allowsCustomColor) { hex in
            action?(hex)
        }
        row.setControl(picker)
        return row
    }

    /// 创建带 NSTextField 的设置行（可输入文本）
    static func textFieldRow(title: String, desc: String = "", placeholder: String = "", value: String = "", action: ((String) -> Void)? = nil) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let textField = NSTextField()
        textField.placeholderString = placeholder
        textField.stringValue = value
        textField.controlSize = .small
        textField.preferredMaxLayoutWidth = 160
        // 修复 T8：值为空时 NSTextField 的 intrinsic width 塌缩到接近 0，
        // 嵌入无宽度约束的 controlContainer 后输入框窄到无法使用。
        // 给一个可用的最小宽度。
        textField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        if let action = action {
            textField.target = SettingsActionTarget.shared
            textField.action = #selector(SettingsActionTarget.textFieldChanged(_:))
            SettingsActionTarget.shared.register(textField: textField) { val in action(val) }
        }
        textField.heightAnchor.constraint(equalToConstant: FFSettingsMetrics.controlHeight).isActive = true
        row.setControl(textField)
        return row
    }

    /// 创建带 NSButton 的设置行
    static func buttonRow(title: String, desc: String = "", buttonTitle: String, action: @escaping () -> Void) -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        let button = NSButton(title: buttonTitle, target: nil, action: nil)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.target = SettingsActionTarget.shared
        button.action = #selector(SettingsActionTarget.buttonClicked(_:))
        SettingsActionTarget.shared.register(button: button, handler: action)
        button.heightAnchor.constraint(equalToConstant: FFSettingsMetrics.controlHeight).isActive = true
        row.setControl(button)
        return row
    }

    /// 创建纯标签行（用于显示信息，无控件）
    static func labelRow(title: String, desc: String = "") -> SettingsRowView {
        let row = SettingsRowView(title: title, desc: desc)
        return row
    }
}

// MARK: - SettingsActionTarget

/// 闭包桥接目标对象：避免每行单独创建 NSObject 子类
/// C1: internal（非 private）——SettingsWindowController 在分区切换时调用 removeAll 清理
class SettingsActionTarget: NSObject {
    static let shared = SettingsActionTarget()
    private var toggleHandlers: [ObjectIdentifier: (Bool) -> Void] = [:]
    private var popupHandlers: [ObjectIdentifier: (Int) -> Void] = [:]
    private var segmentedHandlers: [ObjectIdentifier: (Int) -> Void] = [:]
    private var sliderHandlers: [ObjectIdentifier: (Double) -> Void] = [:]
    private var textFieldHandlers: [ObjectIdentifier: (String) -> Void] = [:]
    private var buttonHandlers: [ObjectIdentifier: () -> Void] = [:]

    func register(toggle: NSSwitch, handler: @escaping (Bool) -> Void) {
        toggleHandlers[ObjectIdentifier(toggle)] = handler
    }
    func register(popup: NSPopUpButton, handler: @escaping (Int) -> Void) {
        popupHandlers[ObjectIdentifier(popup)] = handler
    }
    func register(segmented: NSSegmentedControl, handler: @escaping (Int) -> Void) {
        segmentedHandlers[ObjectIdentifier(segmented)] = handler
    }
    func register(slider: NSSlider, handler: @escaping (Double) -> Void) {
        sliderHandlers[ObjectIdentifier(slider)] = handler
    }
    func register(textField: NSTextField, handler: @escaping (String) -> Void) {
        textFieldHandlers[ObjectIdentifier(textField)] = handler
    }
    func register(button: NSButton, handler: @escaping () -> Void) {
        buttonHandlers[ObjectIdentifier(button)] = handler
    }

    /// 清空全部已注册 handler。
    /// 设置分区切换时调用：每次切换都会整页重建控件，旧控件的注册项永不再被触发，
    /// 不清空会导致字典无界增长。SettingsActionTarget 是单例（static let shared），
    /// 进程生命周期内不会 deinit，故只能靠分区切换时显式清理。
    /// 保留"同一控件重复注册时后者覆盖前者"的语义：一次分区构建内每个控件只注册一次，
    /// 重复注册同一控件的场景仍按字典赋值覆盖。
    func removeAll() {
        toggleHandlers.removeAll()
        popupHandlers.removeAll()
        segmentedHandlers.removeAll()
        sliderHandlers.removeAll()
        textFieldHandlers.removeAll()
        buttonHandlers.removeAll()
    }

    @objc func toggleChanged(_ sender: NSSwitch) {
        toggleHandlers[ObjectIdentifier(sender)]?(sender.state == .on)
    }
    @objc func popupChanged(_ sender: NSPopUpButton) {
        popupHandlers[ObjectIdentifier(sender)]?(sender.indexOfSelectedItem)
    }
    @objc func segmentChanged(_ sender: NSSegmentedControl) {
        segmentedHandlers[ObjectIdentifier(sender)]?(sender.selectedSegment)
    }
    @objc func sliderChanged(_ sender: NSSlider) {
        sliderHandlers[ObjectIdentifier(sender)]?(sender.doubleValue)
    }
    @objc func textFieldChanged(_ sender: NSTextField) {
        textFieldHandlers[ObjectIdentifier(sender)]?(sender.stringValue)
    }
    @objc func buttonClicked(_ sender: NSButton) {
        buttonHandlers[ObjectIdentifier(sender)]?()
    }
}

// MARK: - FFColorPickerView

/// 颜色选择器视图：水平排列的颜色圆点，点击选择
/// 注意：色圆点用纯 NSView + 点击手势实现（不用 NSButton）——
/// macOS 26 上 20×20 无边框 NSButton 可能渲染出系统占位文字（如"BU"缩写），
/// 纯视图 + 手势彻底杜绝此问题。
class FFColorPickerView: NSView {

    private let colors: [String]
    private(set) var selectedHex: String
    private var colorDots: [NSView] = []
    private let allowsCustomColor: Bool
    private let onSelected: (String) -> Void
    /// G04：自定义取色走系统 `NSColorWell` + `NSColorPanel`，不再自绘取色器。
    /// 设成 `.minimal` 让它在 22pt 圆点位高里不撑出系统的大号色块。
    private var customWell: NSColorWell?

    init(colors: [String], selectedHex: String, allowsCustomColor: Bool = false,
         onSelected: @escaping (String) -> Void) {
        self.colors = colors
        self.selectedHex = selectedHex
        self.allowsCustomColor = allowsCustomColor
        self.onSelected = onSelected
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        for (idx, hex) in colors.enumerated() {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.ff_applyContinuousCorner(11)
            dot.layer?.backgroundColor = NSColor(hex: hex)?.cgColor ?? NSColor.gray.cgColor
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 22).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 22).isActive = true
            // 选中态边框
            if hex.lowercased() == selectedHex.lowercased() {
                dot.layer?.borderWidth = 2
                dot.layer?.borderColor = ffLayerColor(NSColor.labelColor, in: effectiveAppearance)
            }
            // 点击手势（纯视图，不用 NSButton，避免系统占位文字）
            let click = NSClickGestureRecognizer(target: self, action: #selector(dotClicked(_:)))
            dot.addGestureRecognizer(click)
            stack.addArrangedSubview(dot)
            colorDots.append(dot)
        }

        guard allowsCustomColor else { return }
        // 7 色预设之右补一枚系统取色器：点击展开 NSColorPanel，可调任意色。
        let well = NSColorWell()
        well.colorWellStyle = .minimal
        well.color = NSColor(hex: selectedHex) ?? FFAccent.current
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: 26).isActive = true
        well.heightAnchor.constraint(equalToConstant: 22).isActive = true
        well.toolTip = "自定义颜色…"
        well.setAccessibilityLabel("自定义颜色")
        well.target = self
        well.action = #selector(customColorChanged(_:))
        stack.addArrangedSubview(well)
        customWell = well
    }

    /// 系统取色器颜色变化：把任意色归一成 hex 写回（预设圆点若命中则同步高亮）。
    @objc private func customColorChanged(_ sender: NSColorWell) {
        let hex = "#" + sender.color.ffHexString
        selectedHex = hex
        refreshSelection(highlighting: hex)
        onSelected(hex)
    }

    // MARK: - 测试钩子

    /// 预设圆点数量（应恒等于 colors.count，自定义取色不得挤掉任何一个预设）。
    var presetDotCountForTesting: Int { colorDots.count }
    /// 是否挂了系统取色器（仅 allowsCustomColor 为真时）。
    var hasCustomColorWellForTesting: Bool { customWell != nil }
    /// 当前选中 hex（供断言自定义取色写回）。
    var selectedHexForTesting: String { selectedHex }

    /// 只刷新选中边框，不触发回调（供自定义取色后同步高亮预设圆点）。
    private func refreshSelection(highlighting hex: String) {
        for (idx, dot) in colorDots.enumerated() {
            let matched = idx < colors.count && colors[idx].lowercased() == hex.lowercased()
            dot.layer?.borderWidth = matched ? 2 : 0
            dot.layer?.borderColor = ffLayerColor(NSColor.labelColor, in: effectiveAppearance)
        }
    }

    @objc private func dotClicked(_ sender: NSClickGestureRecognizer) {
        guard let dot = sender.view, let idx = colorDots.firstIndex(of: dot), idx < colors.count else { return }
        FFDebug.log("FFColorPicker.dotClicked: idx=\(idx) hex=\(colors[idx])")
        selectedHex = colors[idx]
        // 更新边框
        for d in colorDots {
            d.layer?.borderWidth = 0
        }
        dot.layer?.borderWidth = 2
        dot.layer?.borderColor = ffLayerColor(NSColor.labelColor, in: effectiveAppearance)
        onSelected(selectedHex)
    }
}

// MARK: - NSColor hex 扩展已在 SidebarView.swift 中定义，此处不再重复
