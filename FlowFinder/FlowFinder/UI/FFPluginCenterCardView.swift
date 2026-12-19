import AppKit

/// v0.8.1 Phase 6 · Task 6.1 · 插件中心卡片（工具页宿主，不走全屏窗口）。
///
/// 设计约束（架构 §5.3 第 2 条同理）：插件不得自带视觉，本卡片是唯一渲染方——
/// 全部文字用 `FFDesign.Text.*`、强调色用 `FFAccent.current`、图标走 `FFIcon`。
final class FFPluginCenterCardView: NSView {

    // MARK: - 回调

    /// 请求重新扫描插件目录。
    var onRescan: (() -> Void)?
    /// 请求在访达中打开插件目录（装插件就是这么装的）。
    var onRevealFolder: (() -> Void)?

    // MARK: - 状态

    private(set) var report = FFPluginScanReport()

    // MARK: - 子视图

    private let titleLabel = NSTextField(labelWithString: "插件中心")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let listStack = NSStackView()
    private let rescanButton = NSButton(title: "重新扫描", target: nil, action: nil)
    private let revealButton = NSButton(title: "打开插件目录", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "")

    // MARK: - 测试钩子

    var summaryTextForTesting: String { summaryLabel.stringValue }
    var emptyTextForTesting: String { emptyLabel.stringValue }
    var rowTitlesForTesting: [String] {
        listStack.arrangedSubviews.compactMap { ($0 as? FFPluginRowView)?.titleText }
    }
    var rejectionTextsForTesting: [String] {
        listStack.arrangedSubviews.compactMap { ($0 as? FFPluginRowView)?.detailText }
    }

    // MARK: - 构建

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFPluginCenterCardView 不支持 IB 初始化") }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        titleLabel.font = FFDesign.Text.baseEmphasis
        titleLabel.textColor = .labelColor

        summaryLabel.font = FFDesign.Text.sm
        summaryLabel.textColor = .secondaryLabelColor

        pathLabel.font = FFDesign.Text.mono
        pathLabel.textColor = .tertiaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle

        rescanButton.bezelStyle = .rounded
        rescanButton.controlSize = .small
        rescanButton.font = FFDesign.Text.sm
        rescanButton.target = self
        rescanButton.action = #selector(rescanClicked)

        revealButton.bezelStyle = .rounded
        revealButton.controlSize = .small
        revealButton.font = FFDesign.Text.sm
        revealButton.target = self
        revealButton.action = #selector(revealClicked)

        emptyLabel.font = FFDesign.Text.sm
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.maximumNumberOfLines = 4

        listStack.orientation = .vertical
        listStack.spacing = 8
        // P6：`.width` 对齐在运行时 addArrangedSubview 时会失效并让行塌缩到右侧；
        // 改 `.leading` + 每行显式 widthAnchor（见 apply(_:rootPath:) 末尾）。
        listStack.alignment = .leading
        listStack.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [titleLabel, NSView(), rescanButton, revealButton])
        header.orientation = .horizontal
        header.spacing = 8
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [header, summaryLabel, pathLabel, emptyLabel, listStack])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            pathLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            listStack.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    // MARK: - 数据

    /// P6 测试钩子：列表实际用的对齐方式（必须是 .leading，`.width` 会塌缩）。
    var listAlignmentForTesting: NSLayoutConstraint.Attribute { listStack.alignment }

    /// 灌入扫描结果；`rootPath` 只用于展示，不参与判定。
    func apply(_ report: FFPluginScanReport, rootPath: String) {
        self.report = report
        summaryLabel.stringValue = report.summaryText
        pathLabel.stringValue = rootPath
        for view in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if report.isEmpty {
            emptyLabel.stringValue = "把插件文件夹放进上面的目录，每份插件包含一个 plugin.json 与入口文件。扫到不合规的清单会在这里列出原因。"
            emptyLabel.isHidden = false
        } else {
            emptyLabel.stringValue = ""
            emptyLabel.isHidden = true
        }

        for plugin in report.plugins {
            let row = FFPluginRowView(title: plugin.manifest.name,
                                      detail: "\(plugin.manifest.id) · v\(plugin.manifest.version) · \(plugin.manifest.runtime.displayName)",
                                      note: report.entryWarnings[plugin.manifest.id] ?? "挂载点：\(plugin.displaySlots) · 未执行",
                                      isRejected: report.entryWarnings[plugin.manifest.id] != nil)
            listStack.addArrangedSubview(row)
        }
        for rejection in report.rejections {
            let row = FFPluginRowView(title: rejection.directoryName,
                                      detail: rejection.reason,
                                      note: "这份插件不会被加载",
                                      isRejected: true)
            listStack.addArrangedSubview(row)
        }
        // NSStackView 的 .width 对齐只作用于「第一次布局时已存在的」子视图：
        // 运行时 addArrangedSubview 加进来的行必须自己钉宽度，否则会按内容宽度右移缩窄。
        for case let row as FFPluginRowView in listStack.arrangedSubviews {
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
    }

    // MARK: - 动作

    @objc private func rescanClicked() { onRescan?() }

    @objc private func revealClicked() { onRevealFolder?() }
}

/// 一行插件 / 一条拒绝原因。拒绝行用橙点标记，不隐藏——用户要知道为什么没生效。
final class FFPluginRowView: NSView {

    let titleText: String
    let detailText: String
    private let noteText: String
    private let isRejected: Bool

    init(title: String, detail: String, note: String, isRejected: Bool) {
        self.titleText = title
        self.detailText = detail
        self.noteText = note
        self.isRejected = isRejected
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("FFPluginRowView 不支持 IB 初始化") }

    /// Step 4（P0 动态色清零）：行描边是 CALayer 死值，切主题必须重解析。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshBorderColor()
    }

    /// Step 4：描边颜色抽成方法，供外观切换时重解析（CALayer 只存死值）。
    private func refreshBorderColor() {
        layer?.borderColor = isRejected
            ? ffLayerColor(NSColor.systemOrange.withAlphaComponent(0.55), in: effectiveAppearance)
            : ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.6), in: effectiveAppearance)
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.ff_applyContinuousCorner(8)
        layer?.borderWidth = 1
        refreshBorderColor()

        let dot = NSView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.ff_applyContinuousCorner(3)
        dot.layer?.backgroundColor = (isRejected ? NSColor.systemOrange : FFAccent.current).cgColor
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true

        let title = NSTextField(labelWithString: titleText)
        title.font = FFDesign.Text.baseEmphasis
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail

        let detail = NSTextField(labelWithString: detailText)
        detail.font = FFDesign.Text.mono
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle

        let note = NSTextField(labelWithString: noteText)
        note.font = FFDesign.Text.sm
        note.textColor = .tertiaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 3

        let titleRow = NSStackView(views: [dot, title])
        titleRow.orientation = .horizontal
        titleRow.spacing = 6
        titleRow.alignment = .centerY

        let col = NSStackView(views: [titleRow, detail, note])
        col.orientation = .vertical
        col.spacing = 2
        col.alignment = .leading
        col.translatesAutoresizingMaskIntoConstraints = false
        addSubview(col)

        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            col.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            col.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            col.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            detail.widthAnchor.constraint(equalTo: col.widthAnchor),
            note.widthAnchor.constraint(equalTo: col.widthAnchor),
        ])
    }
}
