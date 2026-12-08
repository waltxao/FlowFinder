import AppKit

/// v0.8.1 Task 4.2 · 目录同步卡片（对标 Path Finder FolderSync）。
///
/// 形态：顶部左右两个目录选择行 + 「开始比对」→ 摘要一行 → 差异列表（行内状态徽标）。
/// **只做预演**：本卡片不执行任何写操作，同步动作留给用户确认后的后续轮次。
/// 这样「先看差异再决定」是默认行为，不会一点按钮就开始搬文件。
final class FFFolderSyncCardView: NSView {

    // MARK: - 回调

    /// 请求目录比对（left, right）。
    var onCompare: ((String, String) -> Void)?
    /// 选择目录（由宿主弹 NSOpenPanel 并回填）。
    var onPickDirectory: ((_ isLeft: Bool) -> Void)?

    // MARK: - 子视图

    private let leftField = NSTextField(string: "")
    private let rightField = NSTextField(string: "")
    private let leftPick = NSButton(title: "选择…", target: nil, action: nil)
    private let rightPick = NSButton(title: "选择…", target: nil, action: nil)
    private let compareButton = NSButton(title: "开始比对", target: nil, action: nil)
    private let summaryLabel = NSTextField(labelWithString: "选择两个目录后开始比对")
    private let scrollView = NSScrollView()
    private let table = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "还没有比对结果")

    private var entries: [FFSyncDiffEntry] = []

    // MARK: - 构建

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFFolderSyncCardView 不支持 IB 初始化") }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        for field in [leftField, rightField] {
            field.font = FFDesign.Text.caption
            field.placeholderString = "/路径/到/目录"
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        for button in [leftPick, rightPick, compareButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = FFDesign.Text.sm
            button.translatesAutoresizingMaskIntoConstraints = false
        }
        leftPick.target = self
        leftPick.action = #selector(pickLeft)
        rightPick.target = self
        rightPick.action = #selector(pickRight)
        compareButton.target = self
        compareButton.action = #selector(compareNow)
        compareButton.keyEquivalent = "\r"

        summaryLabel.font = FFDesign.Text.sm
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = FFDesign.Text.sm
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let leftRow = NSStackView(views: [label("左侧"), leftField, leftPick])
        let rightRow = NSStackView(views: [label("右侧"), rightField, rightPick])
        for row in [leftRow, rightRow] {
            row.orientation = .horizontal
            row.spacing = 8
            row.alignment = .centerY
            row.translatesAutoresizingMaskIntoConstraints = false
        }
        leftField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        rightField.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        let headerRow = NSStackView(views: [leftRow, rightRow, compareButton])
        headerRow.orientation = .vertical
        headerRow.spacing = 6
        headerRow.alignment = .leading
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerRow)
        addSubview(summaryLabel)

        // 差异列表：两列（路径 / 状态），状态用徽标着色。
        let pathColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathColumn.title = "路径"
        pathColumn.width = 260
        let statusColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("status"))
        statusColumn.title = "状态"
        statusColumn.width = 110
        table.addTableColumn(pathColumn)
        table.addTableColumn(statusColumn)
        table.headerView = NSTableHeaderView()
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = false
        table.dataSource = self
        table.delegate = self
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle

        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: 12),

            summaryLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            summaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            summaryLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scrollView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
    }

    private func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = FFDesign.Text.sm
        l.textColor = .secondaryLabelColor
        l.setContentHuggingPriority(.required, for: .horizontal)
        return l
    }

    // MARK: - 数据灌入

    /// 设置左右目录路径（宿主回填用）。
    func setPaths(left: String?, right: String?) {
        if let left { leftField.stringValue = left }
        if let right { rightField.stringValue = right }
    }

    /// 灌入比对结果（宿主拿到 `FFSyncDiff` 后调用）。
    func apply(_ diff: FFSyncDiff) {
        // 只展示需要动作的项：`identical` 在概览里只会淹没真正的问题。
        entries = diff.entries.filter { $0.status.needsAction }
        summaryLabel.stringValue = diff.summary.summaryText
        emptyLabel.isHidden = !entries.isEmpty
        table.reloadData()
    }

    /// 清空结果（换目录后立刻调用，避免旧结果误导）。
    func clear() {
        entries = []
        summaryLabel.stringValue = "选择两个目录后开始比对"
        emptyLabel.isHidden = false
        table.reloadData()
    }

    // MARK: - 动作

    @objc private func pickLeft() { onPickDirectory?(true) }
    @objc private func pickRight() { onPickDirectory?(false) }

    @objc private func compareNow() {
        let left = leftField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = rightField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty, !right.isEmpty else {
            summaryLabel.stringValue = "两侧目录都要填"
            return
        }
        onCompare?(left, right)
    }

    // MARK: - 测试钩子

    var entryCountForTesting: Int { entries.count }
    var summaryTextForTesting: String { summaryLabel.stringValue }
    var compareButtonEnabledForTesting: Bool { compareButton.isEnabled }
    func setPathsForTesting(left: String, right: String) { setPaths(left: left, right: right) }
    func triggerCompareForTesting() { compareNow() }
}

// MARK: - NSTableView

extension FFFolderSyncCardView: NSTableViewDataSource, NSTableViewDelegate {

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        let isPath = tableColumn?.identifier.rawValue == "path"
        let identifier = NSUserInterfaceItemIdentifier(isPath ? "sync-path" : "sync-status")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView
            ?? makeCell(identifier: identifier)
        cell.textField?.stringValue = isPath ? entry.relativePath : entry.status.displayName
        cell.textField?.textColor = isPath ? .labelColor : statusColor(entry.status)
        return cell
    }

    private func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let field = NSTextField(labelWithString: "")
        field.font = FFDesign.Text.sm
        field.lineBreakMode = .byTruncatingMiddle
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private func statusColor(_ status: FFSyncStatus) -> NSColor {
        switch status {
        case .leftOnly, .rightOnly: return .systemBlue
        case .leftNewer, .rightNewer: return .systemOrange
        case .sizeOrTypeMismatch: return .systemRed
        case .identical: return .secondaryLabelColor
        }
    }
}