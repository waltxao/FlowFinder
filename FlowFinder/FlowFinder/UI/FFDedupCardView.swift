import AppKit

/// v0.8.1 Task 4.4 · 查重卡片（BLAKE3 三阶段查重工作台，卡片形态）。
///
/// 对齐设计系统 `.dedup-*` 与架构文档 §2.3：
/// - 摘要条：N 组重复 · 可释放 X MB；
/// - 策略药丸：保留最新 / 路径最短 / 重扫；
/// - 每组一张组卡，副本行点一下切「保留 / 移至废纸篓」；
/// - **每组强制保留 ≥1 份**（toggle 返回 false 并给轻量提示）；
/// - 底部「一键移入废纸篓」只发回调，真正删除由宿主走 FileManager.trashItem + FFCopyUndo。

/// 查重组里的一条副本。
public struct FFDedupCopyModel: Equatable, Identifiable {
    public let id: String
    public let path: String
    public let modifiedText: String
    public let modified: Int64?
    public var isKept: Bool

    public init(id: String, path: String, modifiedText: String, isKept: Bool, modified: Int64? = nil) {
        self.id = id
        self.path = path
        self.modifiedText = modifiedText
        self.isKept = isKept
        self.modified = modified
    }
}

/// 一组重复文件。
public struct FFDedupGroupModel: Equatable, Identifiable {
    public let id: String
    public let title: String
    public let hashText: String
    public let sizeBytes: Int64
    public var copies: [FFDedupCopyModel]

    public init(id: String, title: String, hashText: String, sizeBytes: Int64, copies: [FFDedupCopyModel]) {
        self.id = id
        self.title = title
        self.hashText = hashText
        self.sizeBytes = sizeBytes
        self.copies = copies
    }

    public var keptCount: Int { copies.filter(\.isKept).count }
    public var trashCount: Int { copies.count - keptCount }
}

/// 查重卡片的策略。
public enum FFDedupStrategy: String, CaseIterable {
    case keepNewest
    case shortestPath

    public var title: String {
        switch self {
        case .keepNewest: return "保留最新"
        case .shortestPath: return "路径最短"
        }
    }
}

/// 查重卡片的纯状态机：所有「能不能改」的判断都在这里，视图只读结果。
public final class FFDedupCardModel {

    public private(set) var groups: [FFDedupGroupModel]
    public private(set) var strategy: FFDedupStrategy = .keepNewest
    /// 上一次操作被拒绝的原因（每组至少留 1 份）。
    public private(set) var lastRejection: String?

    public init(groups: [FFDedupGroupModel] = []) {
        self.groups = groups
        self.groups = groups.map(Self.enforceAtLeastOneKeep)
    }

    public var groupCount: Int { groups.filter { $0.copies.count > 1 }.count }

    public var totalTrashCount: Int { groups.reduce(0) { $0 + $1.trashCount } }

    /// 可释放字节数：每组 (副本数 - 保留数) × 组大小。
    public var reclaimBytes: Int64 {
        groups.reduce(Int64(0)) { acc, group in
            acc + Int64(group.trashCount) * group.sizeBytes
        }
    }

    /// 摘要条文案：`3 组重复 · 可释放 12.4 MB`。
    public var summaryText: String {
        "\(groupCount) 组重复 · 可释放 \(Self.byteText(reclaimBytes))"
    }

    /// 底部状态文案：`已标记 5 项 · 释放 12.4 MB`。
    public var markedSummaryText: String {
        "已标记 \(totalTrashCount) 项 · 释放 \(Self.byteText(reclaimBytes))"
    }

    public var canTrashMarked: Bool { totalTrashCount > 0 }

    /// 切换某条副本的保留状态。
    ///
    /// **每组强制保留 ≥1 份**：要取消最后一份保留时直接拒绝并记录原因，返回 false。
    @discardableResult
    public func toggleCopy(groupID: String, copyID: String) -> Bool {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let cIdx = groups[gIdx].copies.firstIndex(where: { $0.id == copyID }) else {
            lastRejection = "找不到这条副本"
            return false
        }
        lastRejection = nil
        let keptCount = groups[gIdx].copies.filter(\.isKept).count
        if groups[gIdx].copies[cIdx].isKept && keptCount <= 1 {
            lastRejection = "每组至少要保留 1 份，这一份不能取消"
            return false
        }
        groups[gIdx].copies[cIdx].isKept.toggle()
        return true
    }

    /// 应用策略：每组按策略选出唯一保留项，其余标为待清理。
    public func apply(strategy: FFDedupStrategy) {
        self.strategy = strategy
        lastRejection = nil
        for gIdx in groups.indices {
            let copies = groups[gIdx].copies
            guard !copies.isEmpty else { continue }
            let keepID: String
            switch strategy {
            case .keepNewest:
                keepID = copies.max {
                    if $0.modified == nil && $1.modified == nil { return $0.modifiedText < $1.modifiedText }
                    let lhs = max(0, $0.modified ?? 0), rhs = max(0, $1.modified ?? 0)
                    return lhs == rhs ? $0.path > $1.path : lhs < rhs
                }?.id ?? copies[0].id
            case .shortestPath:
                keepID = (copies.min { $0.path.count < $1.path.count })?.id ?? copies[0].id
            }
            for cIdx in groups[gIdx].copies.indices {
                groups[gIdx].copies[cIdx].isKept = groups[gIdx].copies[cIdx].id == keepID
            }
        }
    }

    /// 把待清理副本路径交出去（宿主负责 trashItem + FFCopyUndo）。
    public var markedForTrashPaths: [String] {
        groups.flatMap { group in group.copies.filter { !$0.isKept }.map(\.path) }
    }

    /// 扫描过程中逐组到达：追加而不是整批替换（避免每来一组都重建全部行）。
    public func append(groups newGroups: [FFDedupGroupModel]) {
        guard !newGroups.isEmpty else { return }
        self.groups.append(contentsOf: newGroups.map(Self.enforceAtLeastOneKeep))
        lastRejection = nil
    }

    /// 换一批扫描结果（重新扫描后灌入）。
    public func replace(groups: [FFDedupGroupModel]) {
        self.groups = groups.map(Self.enforceAtLeastOneKeep)
        lastRejection = nil
    }

    /// 清空（卡片重置）。
    public func reset() {
        groups = []
        lastRejection = nil
    }

    /// 保证每组至少一份保留：全被取消时把第一份拉回保留态。
    static func enforceAtLeastOneKeep(_ group: FFDedupGroupModel) -> FFDedupGroupModel {
        guard !group.copies.isEmpty, group.copies.allSatisfy({ !$0.isKept }) else { return group }
        var fixed = group
        fixed.copies[0].isKept = true
        return fixed
    }

    /// 查重卡片统一的字节文案（<1000 按字节，其余 ByteCountFormatter file 档）。
    public static func byteText(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        if value < 1000 { return "\(value) 字节" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.isAdaptive = false
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: value)
    }
}

/// 查重卡片视图：摘要条 + 策略药丸 + 组卡列表 + 底部动作条。
final class FFDedupCardView: NSView {

    // MARK: - 回调

    /// 宿主把待清理副本移入废纸篓（必须走 trashItem + FFCopyUndo）。
    var onTrashMarked: (([String]) -> Void)?
    /// 「重扫」按钮。
    var onRescan: (() -> Void)?

    // MARK: - 状态

    let model = FFDedupCardModel()

    // MARK: - 子视图

    private let summaryLabel = NSTextField(labelWithString: "")
    private let summarySubLabel = NSTextField(labelWithString: "点击任意副本切换保留 / 清理（每组强制保留 ≥1 份）")
    private let strategyBar = NSStackView()
    private let groupsStack = NSStackView()
    private let markedLabel = NSTextField(labelWithString: "")
    private let trashButton = NSButton(title: "一键移入废纸篓", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "当前工作区没有重复文件")
    private var strategyButtons: [NSButton] = []

    // MARK: - 测试钩子

    var summaryTextForTesting: String { summaryLabel.stringValue }
    var markedTextForTesting: String { markedLabel.stringValue }
    var trashButtonEnabledForTesting: Bool { trashButton.isEnabled }
    var groupRowCountForTesting: Int { groupsStack.arrangedSubviews.count }
    /// 行视图本体（用于断言增量灌入没有重建已有行）。
    var groupRowViewsForTesting: [NSView] { groupsStack.arrangedSubviews }
    var strategyTitlesForTesting: [String] { strategyButtons.map(\.title) }
    func toggleForTesting(groupID: String, copyID: String) -> Bool {
        let ok = model.toggleCopy(groupID: groupID, copyID: copyID)
        refresh()
        return ok
    }
    func applyStrategyForTesting(_ strategy: FFDedupStrategy) {
        model.apply(strategy: strategy)
        refresh()
    }
    func performTrashForTesting() { trashMarked() }
    func performRescanForTesting() { rescanClicked() }

    // MARK: - 构建

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFDedupCardView 不支持 IB 初始化") }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        summaryLabel.font = FFDesign.Text.baseSemibold
        summaryLabel.textColor = .labelColor
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        summarySubLabel.font = FFDesign.Text.sm
        summarySubLabel.textColor = .secondaryLabelColor
        summarySubLabel.translatesAutoresizingMaskIntoConstraints = false

        strategyBar.orientation = .horizontal
        strategyBar.spacing = 6
        strategyBar.alignment = .centerY
        strategyBar.translatesAutoresizingMaskIntoConstraints = false
        for strategy in FFDedupStrategy.allCases {
            let button = NSButton(title: strategy.title, target: self, action: #selector(strategyClicked(_:)))
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = FFDesign.Text.sm
            button.identifier = NSUserInterfaceItemIdentifier("ff.dedup.strategy.\(strategy.rawValue)")
            strategyButtons.append(button)
            strategyBar.addArrangedSubview(button)
        }
        let rescan = NSButton(title: "↻ 重扫", target: self, action: #selector(rescanClicked))
        rescan.bezelStyle = .rounded
        rescan.controlSize = .small
        rescan.font = FFDesign.Text.sm
        rescan.identifier = NSUserInterfaceItemIdentifier("ff.dedup.rescan")
        strategyBar.addArrangedSubview(rescan)

        groupsStack.orientation = .vertical
        groupsStack.spacing = 8
        groupsStack.alignment = .leading
        groupsStack.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = FFDesign.Text.sm
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true

        markedLabel.font = FFDesign.Text.sm
        markedLabel.textColor = .secondaryLabelColor
        markedLabel.translatesAutoresizingMaskIntoConstraints = false

        trashButton.bezelStyle = .rounded
        trashButton.controlSize = .small
        trashButton.font = FFDesign.Text.sm
        trashButton.target = self
        trashButton.action = #selector(trashMarked)
        trashButton.identifier = NSUserInterfaceItemIdentifier("ff.dedup.trash")
        trashButton.translatesAutoresizingMaskIntoConstraints = false

        let summaryBox = NSStackView(views: [summaryLabel, summarySubLabel])
        summaryBox.orientation = .vertical
        summaryBox.spacing = 2
        summaryBox.alignment = .leading
        summaryBox.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // P6：翻转容器，否则查重结果不足一屏时会沉到卡片底部。
        let doc = FFFlippedDocumentView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(groupsStack)
        scroll.documentView = doc

        let footer = NSStackView(views: [markedLabel, NSView(), trashButton])
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.alignment = .centerY
        footer.translatesAutoresizingMaskIntoConstraints = false

        addSubview(summaryBox)
        addSubview(strategyBar)
        addSubview(emptyLabel)
        addSubview(scroll)
        addSubview(footer)

        NSLayoutConstraint.activate([
            summaryBox.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            summaryBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            summaryBox.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),

            strategyBar.topAnchor.constraint(equalTo: summaryBox.bottomAnchor, constant: 8),
            strategyBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            strategyBar.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),

            scroll.topAnchor.constraint(equalTo: strategyBar.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),

            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            groupsStack.topAnchor.constraint(equalTo: doc.topAnchor),
            groupsStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            groupsStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            groupsStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),

            footer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            footer.heightAnchor.constraint(equalToConstant: 24),
        ])

        refresh()
    }

    // MARK: - 数据入口

    /// 灌入扫描结果（每组自动保证 ≥1 份保留）。
    func apply(groups: [FFDedupGroupModel]) {
        model.replace(groups: groups)
        refresh()
    }

    /// 扫描过程中逐组到达时的增量灌入：只为新组建行，不重建已有行。
    ///
    /// 真缺陷（2026-11-26 真机）：此前每组到达都走 apply(groups: 已有 + 新)，
    /// 每次 refresh() 都把已建行全部拆掉重建 —— 组数 N 时总建行数是 O(N²)，
    /// 查重卡一开就把主线程钉在 100% CPU 数十分钟（sample 栈：
    /// runCardScan → apply(groups:) → refresh() → FFDedupGroupRowView.init）。
    func appendGroups(_ newGroups: [FFDedupGroupModel]) {
        guard !newGroups.isEmpty else { return }
        model.append(groups: newGroups)
        updateSummaryOnly()
        for group in newGroups where group.copies.count > 1 {
            addRow(for: group)
        }
    }

    func clear() {
        model.reset()
        refresh()
    }

    // MARK: - 刷新

    func refresh() {
        updateSummaryOnly()

        groupsStack.arrangedSubviews.forEach {
            groupsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for group in model.groups where group.copies.count > 1 {
            addRow(for: group)
        }
    }

    /// 只刷摘要 / 底部状态 / 空态 / 策略高亮，不碰行树。
    private func updateSummaryOnly() {
        summaryLabel.stringValue = model.summaryText
        markedLabel.stringValue = model.markedSummaryText
        trashButton.isEnabled = model.canTrashMarked
        emptyLabel.isHidden = model.groupCount > 0

        for button in strategyButtons {
            let raw = button.identifier?.rawValue.components(separatedBy: ".").last ?? ""
            let isActive = raw == model.strategy.rawValue
            button.contentTintColor = isActive ? FFAccent.current : .secondaryLabelColor
        }
    }

    /// 建一行组卡并接到现有行栈（refresh 与增量 appendGroups 共用）。
    private func addRow(for group: FFDedupGroupModel) {
        let row = FFDedupGroupRowView(group: group)
        row.onToggle = { [weak self] groupID, copyID in
            _ = self?.toggleForTesting(groupID: groupID, copyID: copyID)
        }
        groupsStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: groupsStack.widthAnchor).isActive = true
    }

    // MARK: - 动作

    @objc private func strategyClicked(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue.components(separatedBy: ".").last ?? ""
        guard let strategy = FFDedupStrategy(rawValue: raw) else { return }
        model.apply(strategy: strategy)
        refresh()
    }

    @objc private func rescanClicked() { onRescan?() }

    @objc private func trashMarked() {
        let paths = model.markedForTrashPaths
        guard !paths.isEmpty else { return }
        onTrashMarked?(paths)
    }
}

/// 一张组卡：组头（标题 / 大小 / hash）+ 副本行列表。
final class FFDedupGroupRowView: NSView {

    var onToggle: ((_ groupID: String, _ copyID: String) -> Void)?

    private let group: FFDedupGroupModel
    private var copyRows: [FFDedupCopyRowView] = []

    var copyRowCountForTesting: Int { copyRows.count }
    var titleTextForTesting: String { group.title }

    init(group: FFDedupGroupModel) {
        self.group = group
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFDedupGroupRowView 不支持 IB 初始化") }

    /// Step 4（P0 动态色清零）：组行底色/描边是 CALayer 死值，切主题必须重解析。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshCardColors()
    }

    /// Step 4：组行底色/描边抽成方法，供外观切换时重解析（CALayer 只存死值）。
    private func refreshCardColors() {
        layer?.borderColor = ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.5), in: effectiveAppearance)
        layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor.withAlphaComponent(0.35),
                                              in: effectiveAppearance)
    }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.ff_applyContinuousCorner(FFVisualTokens.Radius.card)
        layer?.borderWidth = 0.5
        refreshCardColors()

        let title = NSTextField(labelWithString: group.title)
        title.font = FFDesign.Text.captionEmphasis
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let size = NSTextField(labelWithString: FFDedupCardModel.byteText(group.sizeBytes))
        size.font = FFDesign.Text.mono
        size.textColor = .secondaryLabelColor

        let hash = NSTextField(labelWithString: group.hashText)
        hash.font = FFDesign.Text.xs
        hash.textColor = .tertiaryLabelColor

        let head = NSStackView(views: [title, NSView(), size, hash])
        head.orientation = .horizontal
        head.spacing = 6
        head.alignment = .centerY
        head.translatesAutoresizingMaskIntoConstraints = false
        addSubview(head)

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.spacing = 0
        rowsStack.alignment = .leading
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowsStack)

        for copy in group.copies {
            let row = FFDedupCopyRowView(copy: copy)
            row.onClick = { [weak self] in
                guard let self else { return }
                self.onToggle?(self.group.id, copy.id)
            }
            copyRows.append(row)
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rowsStack.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 6),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }
}

/// 一条副本行：路径 + 修改时间 + 保留 / 移入废纸篓徽标，整行可点。
final class FFDedupCopyRowView: NSView {

    var onClick: (() -> Void)?

    private let copy: FFDedupCopyModel
    private let badgeLabel = NSTextField(labelWithString: "")

    var badgeTextForTesting: String { badgeLabel.stringValue }
    var isKeptForTesting: Bool { copy.isKept }

    init(copy: FFDedupCopyModel) {
        self.copy = copy
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("FFDedupCopyRowView 不支持 IB 初始化") }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let path = NSTextField(labelWithString: copy.path)
        path.font = FFDesign.Text.caption
        path.textColor = .labelColor
        path.lineBreakMode = .byTruncatingMiddle
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let modified = NSTextField(labelWithString: "修改于 \(copy.modifiedText)")
        modified.font = FFDesign.Text.xs
        modified.textColor = .tertiaryLabelColor

        // R1/T8：去 Emoji —— 保留/清理状态由文字 + 颜色表达，图标另由 FFIcon 提供。
        badgeLabel.stringValue = copy.isKept ? "保留" : "移至废纸篓"
        badgeLabel.font = FFDesign.Text.xs
        badgeLabel.textColor = copy.isKept ? .systemGreen : .systemRed
        badgeLabel.alignment = .right
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let textCol = NSStackView(views: [path, modified])
        textCol.orientation = .vertical
        textCol.spacing = 1
        textCol.alignment = .leading

        let row = NSStackView(views: [textCol, NSView(), badgeLabel])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(copy.path)
        setAccessibilityHelp(copy.isKept ? "已保留，点击改为移入废纸篓" : "待清理，点击改为保留")

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}
