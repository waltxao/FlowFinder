import Cocoa

// MARK: - DuplicateGroupViewDelegate

protocol DuplicateGroupViewDelegate: AnyObject {
    /// 选中状态变更通知（保留项变更或删除选择变更）
    func duplicateGroupView(_ view: DuplicateGroupView, didChangeSelectionInGroup groupId: String, keepFilePath: String, deleteFilePaths: [String])
    /// 组被选中（用于预览面板更新）
    func duplicateGroupView(_ view: DuplicateGroupView, didSelectGroup group: FFDuplicateGroup)
}

// MARK: - DuplicateGroupView

/// 重复文件组视图：可折叠组头 + 文件行列表
/// 组头：展开箭头 + 16x16 图标 + 组名 + 计数药丸 + 可释放空间标签
/// 文件行：radio 选择圈（14x14 自绘） + 16x16 图标 + 路径 + 大小 + 保留/删除标签
/// 查重窗口统一的字节文案：小于 1 KB 一律按字节显示（含单位，不再出现「0 KB」「6」这类丢单位输出）。
enum FFByteText {
    static func format(_ bytes: Int64) -> String {
        let value = max(0, bytes)
        if value < 1000 { return "\(value) 字节" }   // file 档按 1000 进制，与访达一致
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.isAdaptive = false
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: value)
    }
}

/// 重复组标题：不再把内容 hash 暴露给用户。
enum DuplicateGroupTitle {
    static func text(fileCount: Int, firstName: String?) -> String {
        let count = "\(fileCount) 个相同文件"
        guard let name = firstName, !name.isEmpty else { return count }
        return "\(count) · \(name)"
    }
}

class DuplicateGroupView: NSView {

    weak var delegate: DuplicateGroupViewDelegate?

    private let group: FFDuplicateGroup
    private var isExpanded = true

    /// 当前保留的文件路径（radio 逻辑：每组仅一个"保留"）
    private var keepFilePath: String
    /// 待删除的文件路径集合
    private(set) var deleteFilePaths: Set<String> = []

    // UI 引用
    private let headerView = NSButton()
    private let filesStack = NSStackView()
    private var fileRows: [DuplicateFileRow] = []

    // MARK: - Init

    init(group: FFDuplicateGroup) {
        self.group = group
        // 默认保留第一个文件，其余标记为删除
        self.keepFilePath = group.files.first?.path ?? ""
        super.init(frame: .zero)
        // 安全默认：只保留第一项，不预先勾选任何删除项。
        self.deleteFilePaths = FFDuplicateSelectionPolicy.initialSelection(groups: [group])
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Step 4（P0 动态色清零）：组头底色是 CALayer 死值，切主题必须重解析。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        headerView.layer?.backgroundColor = ffLayerColor(
            NSColor.controlBackgroundColor.withAlphaComponent(0.4), in: effectiveAppearance)
    }

    // MARK: - UI Setup

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        // 组头按钮（整行可点击展开/折叠）
        headerView.isBordered = false
        headerView.target = self
        headerView.action = #selector(toggleExpand)
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.wantsLayer = true
        // P7：动态色按当前外观解析（深色下 controlBackgroundColor 是深灰，浅色是白）。
        headerView.layer?.backgroundColor = ffLayerColor(NSColor.controlBackgroundColor.withAlphaComponent(0.4),
                                                          in: effectiveAppearance)
        headerView.applyContinuousCorner(6)
        headerView.title = ""
        addSubview(headerView)

        // 组头内容：展开箭头 + 图标 + 组名 + 计数药丸 + 可释放空间
        let chevron = NSTextField(labelWithString: "▼")
        chevron.font = FFDesign.Text.xs
        chevron.textColor = NSColor.secondaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.identifier = NSUserInterfaceItemIdentifier("chevron")

        let groupIcon = NSImageView()
        groupIcon.image = FFIcon.template(.copy, size: 16)
        groupIcon.contentTintColor = NSColor.systemBlue
        groupIcon.imageScaling = .scaleProportionallyDown
        groupIcon.translatesAutoresizingMaskIntoConstraints = false

        let titleText = DuplicateGroupTitle.text(
            fileCount: group.files.count,
            firstName: group.files.first.map { ($0.path as NSString).lastPathComponent }
        )
        let groupName = NSTextField(labelWithString: titleText)
        headerView.setAccessibilityLabel(titleText)
        groupName.font = FFDesign.Font.system(12, weight: .medium)
        groupName.textColor = NSColor.labelColor
        groupName.translatesAutoresizingMaskIntoConstraints = false

        let countPill = makePill(text: "\(group.files.count)", bgColor: .systemBlue)
        let spaceLabel = NSTextField(labelWithString: "可释放 \(FFByteText.format(Int64(group.size * UInt64(max(0, group.files.count - 1)))))")
        spaceLabel.font = FFDesign.Text.sm
        spaceLabel.textColor = NSColor.systemGreen
        spaceLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerStack = NSStackView(views: [chevron, groupIcon, groupName, countPill, NSView(), spaceLabel])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(headerStack)

        // 文件行堆叠
        filesStack.orientation = .vertical
        filesStack.spacing = 0
        filesStack.detachesHiddenViews = false
        filesStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(filesStack)

        // 构建文件行
        for file in group.files {
            let row = DuplicateFileRow(file: file, isKeep: file.path == keepFilePath)
            row.delegate = self
            fileRows.append(row)
            filesStack.addArrangedSubview(row)
            constrainRow(row)
        }

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 32),

            headerStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 10),
            headerStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            headerStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            chevron.widthAnchor.constraint(equalToConstant: 12),
            groupIcon.widthAnchor.constraint(equalToConstant: 16),
            groupIcon.heightAnchor.constraint(equalToConstant: 16),

            filesStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            filesStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            filesStack.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            filesStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func constrainRow(_ row: DuplicateFileRow) {
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: filesStack.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: filesStack.trailingAnchor),
        ])
    }

    /// 创建计数药丸
    private func makePill(text: String, bgColor: NSColor) -> NSTextField {
        let pill = NSTextField(labelWithString: text)
        pill.font = FFDesign.Font.system(10, weight: .medium)
        pill.textColor = NSColor.white
        pill.alignment = .center
        pill.wantsLayer = true
        pill.layer?.backgroundColor = bgColor.cgColor
        pill.applyContinuousCorner(7)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.widthAnchor.constraint(greaterThanOrEqualToConstant: 18).isActive = true
        pill.heightAnchor.constraint(equalToConstant: 14).isActive = true
        return pill
    }

    // MARK: - Actions

    @objc private func toggleExpand() {
        isExpanded.toggle()
        filesStack.isHidden = !isExpanded
        // 更新箭头方向
        if let chevron = headerView.subviews.compactMap({ $0 as? NSStackView }).first?
            .arrangedSubviews.compactMap({ $0 as? NSTextField }).first(where: { $0.identifier == NSUserInterfaceItemIdentifier("chevron") }) {
            chevron.stringValue = isExpanded ? "▼" : "▶"
        }
    }

    /// 通知 delegate 选中状态变更
    private func notifySelectionChange() {
        delegate?.duplicateGroupView(self,
                                     didChangeSelectionInGroup: group.id,
                                     keepFilePath: keepFilePath,
                                     deleteFilePaths: Array(deleteFilePaths))
    }

    /// 获取当前组数据
    func getGroup() -> FFDuplicateGroup { return group }
}

// MARK: - DuplicateFileRowDelegate

private protocol DuplicateFileRowDelegate: AnyObject {
    func fileRowDidClickRadio(_ row: DuplicateFileRow, filePath: String)
    func fileRowDidClickDeleteToggle(_ row: DuplicateFileRow, filePath: String, isMarkedForDelete: Bool)
}

// MARK: - DuplicateGroupView (DuplicateFileRowDelegate 实现)

extension DuplicateGroupView: DuplicateFileRowDelegate {

    fileprivate func fileRowDidClickRadio(_ row: DuplicateFileRow, filePath: String) {
        // radio 逻辑：点击 radio 设为保留项，其余自动变删除
        keepFilePath = filePath
        deleteFilePaths = Set(group.files.filter { $0.path != keepFilePath }.map { $0.path })
        // 更新所有行的视觉状态
        for fileRow in fileRows {
            fileRow.updateKeepState(isKeep: fileRow.filePath == keepFilePath)
        }
        notifySelectionChange()
    }

    fileprivate func fileRowDidClickDeleteToggle(_ row: DuplicateFileRow, filePath: String, isMarkedForDelete: Bool) {
        // 单独切换删除标记（不影响保留项）
        if isMarkedForDelete {
            let allPaths = group.files.map(\.path)
            guard FFDuplicateSelectionPolicy.canMarkForDeletion(
                filePath: filePath,
                allPaths: allPaths,
                currentlyMarked: deleteFilePaths
            ) else {
                row.updateKeepState(isKeep: filePath == keepFilePath)
                row.updateDeleteMark(isMarked: false)
                NSSound.beep()
                return
            }
            deleteFilePaths.insert(filePath)
            // 若取消保留项的删除，需重新指定保留项
            if filePath == keepFilePath {
                keepFilePath = group.files.first(where: { !deleteFilePaths.contains($0.path) })?.path ?? ""
            }
        } else {
            deleteFilePaths.remove(filePath)
            // 若没有保留项，则此项成为保留项
            if keepFilePath.isEmpty || deleteFilePaths.contains(keepFilePath) {
                keepFilePath = filePath
            }
        }
        // 更新所有行视觉
        for fileRow in fileRows {
            fileRow.updateKeepState(isKeep: fileRow.filePath == keepFilePath)
            fileRow.updateDeleteMark(isMarked: deleteFilePaths.contains(fileRow.filePath))
        }
        notifySelectionChange()
    }
}

extension DuplicateGroupView {
    /// 显式批量操作：保留每组第一项，其余标记删除（由操作栏「选择重复项」触发）。
    func markAllButFirstForDeletion() {
        guard let keep = group.files.first?.path else { return }
        keepFilePath = keep
        deleteFilePaths = Set(group.files.filter { $0.path != keep }.map(\.path))
        for fileRow in fileRows {
            fileRow.updateKeepState(isKeep: fileRow.filePath == keepFilePath)
            fileRow.updateDeleteMark(isMarked: deleteFilePaths.contains(fileRow.filePath))
        }
        notifySelectionChange()
    }
}

// MARK: - DuplicateFileRow

/// 单个文件行：radio 圈 + 图标 + 路径 + 大小 + 保留/删除标签
private class DuplicateFileRow: NSView {

    weak var delegate: DuplicateFileRowDelegate?

    let filePath: String
    private let file: FFDuplicateFile

    private let radioView = NSView()
    private let fileIcon = NSImageView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    /// 删除标记按钮（点击切换删除状态）
    private let deleteToggleButton = NSButton()

    private var isKeep = false
    private var isMarkedForDelete = false

    init(file: FFDuplicateFile, isKeep: Bool) {
        self.file = file
        self.filePath = file.path
        self.isKeep = isKeep
        // 安全默认：未由用户勾选前不标记删除。
        self.isMarkedForDelete = false
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Step 4（P0 动态色清零）：radio 圈描边是 CALayer 死值，切主题必须重解析。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateKeepState(isKeep: isKeep)
    }

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        // radio 圈（14x14 自绘）
        radioView.wantsLayer = true
        radioView.layer?.ff_applyContinuousCorner(7)
        radioView.layer?.borderWidth = 1.5
        radioView.layer?.borderColor = ffLayerColor(NSColor.secondaryLabelColor, in: effectiveAppearance)
        radioView.translatesAutoresizingMaskIntoConstraints = false
        // 点击手势
        let radioClick = NSClickGestureRecognizer(target: self, action: #selector(radioClicked))
        radioView.addGestureRecognizer(radioClick)

        // 文件图标
        fileIcon.image = FFIcon.template(.file, size: 14)
        fileIcon.contentTintColor = NSColor.secondaryLabelColor
        fileIcon.imageScaling = .scaleProportionallyDown
        fileIcon.translatesAutoresizingMaskIntoConstraints = false

        // 路径标签
        pathLabel.stringValue = file.path
        pathLabel.font = FFDesign.Text.sm
        pathLabel.textColor = NSColor.labelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.cell?.truncatesLastVisibleLine = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        // 大小标签
        sizeLabel.stringValue = FFByteText.format(Int64(file.size))
        sizeLabel.font = FFDesign.Text.sm
        sizeLabel.textColor = NSColor.secondaryLabelColor
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false

        // 状态标签（保留/删除）
        statusLabel.font = FFDesign.Font.system(10, weight: .medium)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        // 删除切换按钮（X 图标）
        deleteToggleButton.image = FFIcon.template(.circleX, size: 15)
        // N06 步骤 5：纯图标钮必须带原生悬停提示（文案随保留/删除状态刷新，见 applyState）。
        deleteToggleButton.toolTip = "标记为删除（清理时移入废纸篓）"
        deleteToggleButton.setAccessibilityLabel("标记为删除")
        deleteToggleButton.contentTintColor = NSColor.secondaryLabelColor
        deleteToggleButton.isBordered = false
        deleteToggleButton.target = self
        deleteToggleButton.action = #selector(deleteToggleClicked)
        deleteToggleButton.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [radioView, fileIcon, pathLabel, sizeLabel, NSView(), statusLabel, deleteToggleButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),

            radioView.widthAnchor.constraint(equalToConstant: 14),
            radioView.heightAnchor.constraint(equalToConstant: 14),
            fileIcon.widthAnchor.constraint(equalToConstant: 16),
            fileIcon.heightAnchor.constraint(equalToConstant: 16),
        ])

        updateKeepState(isKeep: isKeep)
        updateDeleteMark(isMarked: isMarkedForDelete)
    }

    @objc private func radioClicked() {
        delegate?.fileRowDidClickRadio(self, filePath: filePath)
    }

    @objc private func deleteToggleClicked() {
        isMarkedForDelete.toggle()
        delegate?.fileRowDidClickDeleteToggle(self, filePath: filePath, isMarkedForDelete: isMarkedForDelete)
    }

    /// 更新保留状态视觉（radio 圈填充）
    func updateKeepState(isKeep: Bool) {
        self.isKeep = isKeep
        if isKeep {
            radioView.layer?.backgroundColor = FFAccent.current.cgColor
            radioView.layer?.borderColor = FFAccent.current.cgColor
            statusLabel.stringValue = "保留"
            statusLabel.textColor = NSColor.systemGreen
        } else {
            radioView.layer?.backgroundColor = NSColor.clear.cgColor
            radioView.layer?.borderColor = ffLayerColor(NSColor.secondaryLabelColor, in: effectiveAppearance)
        }
    }

    /// 更新删除标记视觉
    func updateDeleteMark(isMarked: Bool) {
        self.isMarkedForDelete = isMarked
        if isMarked {
            statusLabel.stringValue = "删除"
            statusLabel.textColor = NSColor.systemRed
            deleteToggleButton.contentTintColor = NSColor.systemRed
            deleteToggleButton.image = FFIcon.image(.circleCheck, size: 15, color: .systemBlue)
        } else if !isKeep {
            statusLabel.stringValue = ""
            deleteToggleButton.contentTintColor = NSColor.secondaryLabelColor
            deleteToggleButton.image = FFIcon.template(.circleX, size: 15)
        }
    }
}
