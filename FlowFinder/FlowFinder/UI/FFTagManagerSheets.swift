import AppKit

// MARK: - 协调器（纯逻辑，便于测试）

enum TagMergeResult: Equatable {
    /// `skippedDuplicates` 是与目标标签已有规则完全重复、被丢弃的来源规则数。
    case merged(into: String, movedRules: Int, skippedDuplicates: Int = 0)
    case rejected(String)
}

/// 新建标签的显式结果：页面只负责把 `rejected` 映射到 editor 提示。
enum TagCreateResult: Equatable {
    case created(Tag)
    case rejected(String)
}

struct TagDeleteResult: Equatable {
    let filesChanged: Int
    let rulesRemoved: Int
}

/// 统计「带某标签的文件数」（索引 ∪ Spotlight）。
/// 实现必须回调在主线程，调用方无需再切线程。
protocol TagAffectedFileCounting {
    func count(forTagNamed name: String, completion: @escaping (Int) -> Void)
}

struct TagAffectedFileCounter: TagAffectedFileCounting {
    static let live = TagAffectedFileCounter()

    /// 先切后台再查索引（`paths(forTagNamed:)` 内部是 `queue.sync`），
    /// Spotlight 查询由 `collectPaths` 自行调度；结果回主线程。
    func count(forTagNamed name: String, completion: @escaping (Int) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            TagIndexStore.shared.collectPaths(forTagNamed: name, includeSpotlight: true) { paths in
                let count = paths.count
                DispatchQueue.main.async { completion(count) }
            }
        }
    }
}

/// 协调器对文件标签的副作用端口。
///
/// 生产实现走 `TagIndexStore`（本地索引 ∪ Spotlight）；测试注入记录器，
/// 避免用临时标签库去枚举/改写真实用户文件。
struct TagFileSideEffects {
    /// oldName → newName（nil = 删除）；newColor nil = 保留原色，"" = 改成无色。
    /// completion 回传成功写入文件数与不可达路径，供完成提示汇总（I8）。
    let mutateTag: (_ oldName: String, _ newName: String?, _ newColor: String?,
                    _ completion: ((TagMutationSummary) -> Void)?) -> Void
    /// 同步估算受影响文件数（删除结果用；真实删除仍走索引 ∪ Spotlight）。
    let indexedFileCount: (_ name: String) -> Int

    static let live = TagFileSideEffects(
        mutateTag: { oldName, newName, newColor, completion in
            TagIndexStore.mutateTag(oldName: oldName, newName: newName,
                                    newColor: newColor, completion: completion)
        },
        indexedFileCount: { name in
            TagIndexStore.shared.paths(forTagNamed: name).count
        })

    static let noop = TagFileSideEffects(
        mutateTag: { _, _, _, completion in completion?(.empty) },
        indexedFileCount: { _ in 0 })
}

/// 标签管理页的写操作门面：标签库 + 规则迁移/删除 + 文件标签同步。
final class TagManagerCoordinator {

    private let library: TagLibraryStore
    private let rules: TagRuleStore
    private let fileEffects: TagFileSideEffects

    init(library: TagLibraryStore = .shared,
         rules: TagRuleStore = .shared,
         fileEffects: TagFileSideEffects = .live) {
        self.library = library
        self.rules = rules
        self.fileEffects = fileEffects
    }

    /// 新建标签：空名与重名（大小写/首尾空白归一后）都在这里拒绝，
    /// 页面只把 rejection 映射到 editor 提示。重名不得复用已有项或顺手改色。
    func create(name: String, color: TagColor) -> TagCreateResult {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .rejected("标签名称不能为空") }
        if let existing = library.tag(named: trimmed) {
            return .rejected("标签「\(existing.name)」已存在")
        }
        guard let tag = library.add(name: trimmed, color: color) else {
            return .rejected("无法创建标签")
        }
        return .created(tag)
    }

    /// 改名；目标名已存在时标签库会合并到目标（`.merged`），
    /// 两条分支都要迁移规则并改写文件上的标签名。
    @discardableResult
    func rename(_ source: String, to target: String,
                fileCompletion: ((TagMutationSummary) -> Void)? = nil) -> TagLibraryMutation {
        let sourceTag = library.tag(named: source)
        let mutation = library.rename(named: source, to: target)
        switch mutation {
        case .renamed(let from, let to):
            rules.migrateRules(from: from, to: to)
            fileEffects.mutateTag(from, to, nil, fileCompletion)
        case .merged(let into):
            let sourceName = sourceTag?.name ?? source
            _ = migrateRulesSkippingDuplicates(from: sourceName, to: into)
            // 合并到目标标签后文件必须采用目标色（含无色 ""），
            // 传 nil 会把来源色错误留在文件上。
            let targetColor = library.tag(named: into)?.color ?? ""
            fileEffects.mutateTag(sourceName, into, targetColor, fileCompletion)
        case .added, .rejected:
            break
        }
        return mutation
    }

    func merge(source: String, into target: String,
               fileCompletion: ((TagMutationSummary) -> Void)? = nil) -> TagMergeResult {
        let sourceKey = TagIndexStore.normalize(source)
        let targetKey = TagIndexStore.normalize(target)
        guard !sourceKey.isEmpty, !targetKey.isEmpty else {
            return .rejected("标签不存在")
        }
        guard sourceKey != targetKey else {
            return .rejected("不能合并到自身")
        }
        guard let sourceTag = library.tag(named: source),
              let targetTag = library.tag(named: target) else {
            return .rejected("标签不存在")
        }

        guard case .merged(let into) = library.rename(named: sourceTag.name, to: targetTag.name) else {
            return .rejected("合并失败")
        }
        let outcome = migrateRulesSkippingDuplicates(from: sourceTag.name, to: into)
        let targetColor = library.tag(named: into)?.color ?? ""
        fileEffects.mutateTag(sourceTag.name, into, targetColor, fileCompletion)
        return .merged(into: into,
                       movedRules: outcome.moved,
                       skippedDuplicates: outcome.skipped)
    }

    /// 删除标签。`affectedFiles` 由调用方（确认框）用异步「索引 ∪ Spotlight」
    /// 计数传入，避免在主线程走 `paths(forTagNamed:)` 的 `queue.sync`；
    /// 未传时退回同步索引估算（仅作为 `filesChanged` 的近似值）。
    func delete(name: String, affectedFiles: Int? = nil,
                fileCompletion: ((TagMutationSummary) -> Void)? = nil) -> TagDeleteResult {
        guard let tag = library.tag(named: name) else {
            return TagDeleteResult(filesChanged: 0, rulesRemoved: 0)
        }
        let key = TagIndexStore.normalize(tag.name)
        let removedRules = rules.rules.filter {
            TagIndexStore.normalize($0.tagName) == key
        }.count
        let filesChanged = affectedFiles ?? fileEffects.indexedFileCount(tag.name)

        rules.removeRules(forTag: tag.name)
        library.delete(named: tag.name)
        fileEffects.mutateTag(tag.name, nil, nil, fileCompletion)
        NotificationCenter.default.post(name: .sidebarTagsDidRemoveTag, object: nil,
                                        userInfo: ["name": tag.name])
        return TagDeleteResult(filesChanged: filesChanged, rulesRemoved: removedRules)
    }

    /// 改色：标签库 + 所有带该标签的文件。无色写回空串（Finder 索引 0）。
    @discardableResult
    func recolor(_ name: String, to color: TagColor,
                 fileCompletion: ((TagMutationSummary) -> Void)? = nil) -> Bool {
        guard let tag = library.tag(named: name) else { return false }
        guard tag.colorIndex != color else { return true }
        library.setColor(named: tag.name, color: color)
        fileEffects.mutateTag(tag.name, tag.name, color.hex ?? "", fileCompletion)
        return true
    }

    /// 把来源标签的规则迁到目标，跳过与目标已有规则（或先前已迁移规则）重复的条目。
    private func migrateRulesSkippingDuplicates(from source: String,
                                                to target: String) -> (moved: Int, skipped: Int) {
        let sourceKey = TagIndexStore.normalize(source)
        let targetKey = TagIndexStore.normalize(target)
        guard !sourceKey.isEmpty, !targetKey.isEmpty, sourceKey != targetKey else {
            return (0, 0)
        }

        let snapshot = rules.rules
        var accepted = snapshot
            .filter { TagIndexStore.normalize($0.tagName) == targetKey }
            .map(TagRuleFingerprint.init)
        var sourceRules: [TagRule] = []
        var duplicateIDs: [UUID] = []

        for rule in snapshot where TagIndexStore.normalize(rule.tagName) == sourceKey {
            sourceRules.append(rule)
            let fingerprint = TagRuleFingerprint(rule)
            if accepted.contains(fingerprint) {
                duplicateIDs.append(rule.id)
            } else {
                accepted.append(fingerprint)
            }
        }

        for id in duplicateIDs { rules.remove(id: id) }
        if sourceRules.count > duplicateIDs.count {
            rules.migrateRules(from: source, to: target)
        }
        return (sourceRules.count - duplicateIDs.count, duplicateIDs.count)
    }
}

/// 判断两条规则是否语义重复：标签由调用方限定，比较动作、条件与目标范围。
private struct TagRuleFingerprint: Equatable {
    let action: TagRuleAction
    let conditions: TagRuleConditions
    let targetFolders: [String]

    init(_ rule: TagRule) {
        action = rule.action
        conditions = rule.conditions
        targetFolders = rule.targetFolders
    }
}

// MARK: - 规则编辑草稿（纯数据，便于测试）

/// 规则编辑 sheet 的草稿：把 UI 文本字段与 `TagRule` 之间的解析/归一集中在一处，
/// 避免保存与预览两条路径各写一份解析逻辑而漂移。
struct TagRuleDraft: Equatable {
    var name: String = ""
    var tagName: String = ""
    var action: TagRuleAction = .add
    var isEnabled: Bool = true
    var extensions: String = ""
    var nameContains: String = ""
    var minSize: String = ""
    var maxSize: String = ""
    var modifiedAfter: Date?
    var modifiedBefore: Date?
    var pathContains: String = ""
    var hasTag: String = ""
    var missingTag: String = ""
    var targetFolders: [String] = []

    init(rule: TagRule?, preselectedTag: String? = nil) {
        guard let rule else {
            // 新建规则时默认选中当前标签（从标签详情进入），而不是库中第一项。
            tagName = preselectedTag ?? ""
            return
        }
        name = rule.name
        tagName = rule.tagName
        action = rule.action
        isEnabled = rule.isEnabled
        extensions = (rule.conditions.extensions ?? []).joined(separator: ", ")
        nameContains = rule.conditions.nameContains ?? ""
        minSize = rule.conditions.minSize.map(String.init) ?? ""
        maxSize = rule.conditions.maxSize.map(String.init) ?? ""
        modifiedAfter = rule.conditions.modifiedAfter
        modifiedBefore = rule.conditions.modifiedBefore
        pathContains = rule.conditions.pathContains ?? ""
        hasTag = rule.conditions.hasTag ?? ""
        missingTag = rule.conditions.missingTag ?? ""
        targetFolders = rule.targetFolders
    }

    /// 条件归一：扩展名逗号分隔、去空白、小写；空文本 = 不限制；
    /// 非法大小输入按「不限制」处理（保存前 UI 会持续给出警告）。
    var conditions: TagRuleConditions {
        let parsedExtensions = extensions
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        return TagRuleConditions(
            extensions: parsedExtensions.isEmpty ? nil : parsedExtensions,
            nameContains: Self.optionalText(nameContains),
            minSize: Self.byteCount(minSize),
            maxSize: Self.byteCount(maxSize),
            modifiedAfter: modifiedAfter,
            modifiedBefore: modifiedBefore,
            pathContains: Self.optionalText(pathContains),
            hasTag: Self.optionalText(hasTag),
            missingTag: Self.optionalText(missingTag))
    }

    /// 全部条件为空 = 匹配所有文件（编辑 sheet 需要显式警告）。
    var matchesEverything: Bool { conditions.isEmpty }

    var validationError: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "规则名称不能为空"
        }
        if tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请选择要操作的标签"
        }
        return nil
    }

    /// 编辑既有规则时保留原 id / order，新建时由调用方给新 id。
    func makeRule(id: UUID, order: Int) -> TagRule {
        TagRule(id: id,
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                isEnabled: isEnabled,
                tagName: tagName.trimmingCharacters(in: .whitespacesAndNewlines),
                action: action,
                targetFolders: targetFolders,
                conditions: conditions,
                order: order)
    }

    private static func optionalText(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 标签下拉的初始选中项：按归一化名称匹配，找不到返回 nil（调用方回落第一项）。
    static func tagIndex(for tagName: String, in names: [String]) -> Int? {
        let key = TagIndexStore.normalize(tagName)
        guard !key.isEmpty else { return nil }
        return names.firstIndex { TagIndexStore.normalize($0) == key }
    }

    private static func byteCount(_ value: String) -> UInt64? {
        UInt64(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// 预览表文案：文件名 + 将加/删的标签。
enum TagRulePreviewText {
    static func fileLabel(_ change: TagRuleChange) -> String {
        (change.path as NSString).lastPathComponent
    }

    static func changeLabel(_ change: TagRuleChange) -> String {
        change.after ? "加 \(change.tag)" : "移除 \(change.tag)"
    }

    /// 预览拒绝超限目录时的提示（与自动运行 toast 共用「目录过大（N 项）」口径）。
    static func tooLargeNotice(count: Int) -> String {
        "\(TagRuleAutoRunText.tooLarge(count))，预览已跳过（上限 \(TagRuleService.maxEntriesPerRun) 项）"
    }
}

// MARK: - 规则编辑 sheet

/// 规则编辑器：名称、标签/动作、条件（扩展名/名称/大小/修改时间/路径/已带/未带）、
/// 目标文件夹、启用开关与「预览命中」。
///
/// 预览是只读求值：调用 `TagRuleService.preview`，结果只进本地表，不写任何文件。
final class FFTagRuleEditorSheetController: NSViewController, NSTableViewDataSource,
                                            NSTableViewDelegate, NSTextFieldDelegate {

    private let originalID: UUID?
    private let originalOrder: Int
    private let availableTags: Set<String>
    private let preselectedTag: String?

    private let nameField = NSTextField()
    private let tagPopup = NSPopUpButton()
    private let actionPopup = NSPopUpButton()
    private let extensionsField = NSTextField()
    private let nameContainsField = NSTextField()
    private let minSizeField = NSTextField()
    private let maxSizeField = NSTextField()
    private let minSizeStepper = NSStepper()
    private let maxSizeStepper = NSStepper()
    private let modifiedAfterCheck = NSButton(checkboxWithTitle: "晚于", target: nil, action: nil)
    private let modifiedBeforeCheck = NSButton(checkboxWithTitle: "早于", target: nil, action: nil)
    private let modifiedAfterPicker = NSDatePicker()
    private let modifiedBeforePicker = NSDatePicker()
    private let pathContainsField = NSTextField()
    private let hasTagField = NSTextField()
    private let missingTagField = NSTextField()
    private let enabledButton = NSButton(checkboxWithTitle: "启用", target: nil, action: nil)
    private let folderLabel = NSTextField(labelWithString: "目标：全部已浏览目录")
    private let warningLabel = NSTextField(wrappingLabelWithString: "")
    private let previewStatusLabel = NSTextField(labelWithString: "点击「预览命中」查看当前目录")
    private let previewButton = NSButton(title: "预览命中", target: nil, action: nil)
    private let previewTable = NSTableView()
    private var targetFolders: [String] = []
    private var previewChanges: [TagRuleChange] = []
    /// 草稿代次：预览在后台求值时，任何编辑都会自增，旧结果回来必须丢弃（I5）。
    private var draftRevision = 0
    private var isPreviewing = false
    var currentEntriesProvider: () -> [FileEntry] = { [] }
    var currentFolderProvider: () -> String = { NSHomeDirectory() }
    /// 预览求值注入点（默认走 TagRuleService.shared；便于测试/复用替换）。
    var onPreview: ((TagRule, String, [FileEntry]) -> [TagRuleChange])?
    private let onSave: (TagRule) -> Void

    init(rule: TagRule?, tags: [Tag], preselectedTag: String? = nil,
         onSave: @escaping (TagRule) -> Void) {
        self.originalID = rule?.id
        self.originalOrder = rule?.order ?? 0
        self.availableTags = Set(tags.map(\.name))
        self.preselectedTag = preselectedTag
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 560, height: 760)
        populate(rule: rule, tags: tags)
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagRuleEditorSheetController 不支持从 XIB/Storyboard 加载")
    }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
    }

    private func populate(rule: TagRule?, tags: [Tag]) {
        var names = tags.map(\.name)
        if let rule,
           !names.contains(where: { TagIndexStore.normalize($0) == TagIndexStore.normalize(rule.tagName) }) {
            // 目标标签已不在库中（例如手工编辑过 rules.json）：保留原值，
            // 打开编辑器不得静默把规则改到别的标签上。
            names.append(rule.tagName)
        }
        tagPopup.addItems(withTitles: names)
        actionPopup.addItems(withTitles: ["加标签", "移除标签"])

        let draft = TagRuleDraft(rule: rule, preselectedTag: preselectedTag)
        nameField.stringValue = draft.name
        if let index = TagRuleDraft.tagIndex(for: draft.tagName, in: names) {
            tagPopup.selectItem(at: index)
        } else if !names.isEmpty {
            tagPopup.selectItem(at: 0)
        }
        actionPopup.selectItem(at: draft.action == .add ? 0 : 1)
        extensionsField.stringValue = draft.extensions
        nameContainsField.stringValue = draft.nameContains
        minSizeField.stringValue = draft.minSize
        maxSizeField.stringValue = draft.maxSize
        minSizeStepper.doubleValue = Double(draft.conditions.minSize ?? 0)
        maxSizeStepper.doubleValue = Double(draft.conditions.maxSize ?? 0)
        pathContainsField.stringValue = draft.pathContains
        hasTagField.stringValue = draft.hasTag
        missingTagField.stringValue = draft.missingTag
        enabledButton.state = draft.isEnabled ? .on : .off

        modifiedAfterPicker.dateValue = draft.modifiedAfter ?? Date()
        modifiedAfterCheck.state = draft.modifiedAfter == nil ? .off : .on
        modifiedAfterPicker.isEnabled = draft.modifiedAfter != nil
        modifiedBeforePicker.dateValue = draft.modifiedBefore ?? Date()
        modifiedBeforeCheck.state = draft.modifiedBefore == nil ? .off : .on
        modifiedBeforePicker.isEnabled = draft.modifiedBefore != nil

        targetFolders = draft.targetFolders
        folderLabel.stringValue = Self.folderText(targetFolders)
        folderLabel.toolTip = targetFolders.isEmpty ? nil : targetFolders.joined(separator: "\n")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        for field in [nameField, extensionsField, nameContainsField,
                      pathContainsField, hasTagField, missingTagField] {
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
        }
        nameField.placeholderString = "例如：PNG 加工作"
        nameField.setAccessibilityLabel("规则名称")
        extensionsField.placeholderString = "png, jpg（逗号分隔）"
        extensionsField.setAccessibilityLabel("类型或扩展名")
        nameContainsField.placeholderString = "文件名包含"
        nameContainsField.setAccessibilityLabel("名称包含")
        pathContainsField.placeholderString = "完整路径包含"
        pathContainsField.setAccessibilityLabel("路径包含")
        hasTagField.placeholderString = "标签名（可留空）"
        hasTagField.setAccessibilityLabel("已带标签")
        missingTagField.placeholderString = "标签名（可留空）"
        missingTagField.setAccessibilityLabel("未带标签")

        for field in [minSizeField, maxSizeField] {
            field.delegate = self
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 110).isActive = true
            field.placeholderString = "字节"
        }
        minSizeField.setAccessibilityLabel("最小大小（字节）")
        maxSizeField.setAccessibilityLabel("最大大小（字节）")
        for stepper in [minSizeStepper, maxSizeStepper] {
            stepper.minValue = 0
            stepper.maxValue = 1_000_000_000_000
            stepper.increment = 1_000_000
            stepper.target = self
            stepper.action = #selector(sizeStepperChanged(_:))
        }

        for picker in [modifiedAfterPicker, modifiedBeforePicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .yearMonthDay
            picker.translatesAutoresizingMaskIntoConstraints = false
            picker.target = self
            picker.action = #selector(draftControlChanged)
        }
        modifiedAfterCheck.target = self
        modifiedAfterCheck.action = #selector(dateCheckChanged)
        modifiedBeforeCheck.target = self
        modifiedBeforeCheck.action = #selector(dateCheckChanged)

        tagPopup.target = self
        tagPopup.action = #selector(draftControlChanged)
        actionPopup.target = self
        actionPopup.action = #selector(draftControlChanged)
        enabledButton.target = self
        enabledButton.action = #selector(draftControlChanged)
        tagPopup.setAccessibilityLabel("规则标签")
        actionPopup.setAccessibilityLabel("规则动作")

        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        folderLabel.setAccessibilityLabel("目标文件夹")

        warningLabel.font = FFDesign.Text.sm
        warningLabel.textColor = .systemOrange
        warningLabel.maximumNumberOfLines = 0
        warningLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        warningLabel.isHidden = true

        previewStatusLabel.font = FFDesign.Text.sm
        previewStatusLabel.textColor = .secondaryLabelColor

        let grid = NSGridView(views: [
            formRow("名称", nameField),
            formRow("标签", tagPopup),
            formRow("动作", actionPopup),
            formRow("类型/扩展名", extensionsField),
            formRow("名称包含", nameContainsField),
            formRow("最小大小", sizeRow(minSizeField, stepper: minSizeStepper)),
            formRow("最大大小", sizeRow(maxSizeField, stepper: maxSizeStepper)),
            formRow("修改时间晚于", dateRow(modifiedAfterCheck, picker: modifiedAfterPicker)),
            formRow("修改时间早于", dateRow(modifiedBeforeCheck, picker: modifiedBeforePicker)),
            formRow("路径包含", pathContainsField),
            formRow("已带标签", hasTagField),
            formRow("未带标签", missingTagField),
            formRow("目标文件夹", folderRow()),
            formRow("", enabledButton),
        ])
        grid.rowSpacing = 7
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.translatesAutoresizingMaskIntoConstraints = false

        configurePreviewTable()
        let previewScroll = NSScrollView()
        previewScroll.documentView = previewTable
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        previewScroll.borderType = .bezelBorder
        previewScroll.translatesAutoresizingMaskIntoConstraints = false

        let previewTitle = NSTextField(labelWithString: "预览命中")
        previewTitle.font = FFDesign.Text.captionEmphasis
        previewTitle.textColor = .secondaryLabelColor

        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        previewButton.bezelStyle = .rounded
        previewButton.target = self
        previewButton.action = #selector(previewTapped)
        previewButton.setAccessibilityLabel("预览规则命中")
        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveTapped))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        let actions = NSStackView(views: [cancelButton, previewButton, saveButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.alignment = .centerY

        let stack = NSStackView(views: [grid, previewTitle, previewScroll,
                                        previewStatusLabel, warningLabel, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            previewScroll.heightAnchor.constraint(equalToConstant: 140),
            previewScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            warningLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            grid.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])

        refreshWarnings()
    }

    // MARK: 构建辅助

    private func formRow(_ title: String, _ control: NSView) -> [NSView] {
        let label = NSTextField(labelWithString: title)
        label.font = FFDesign.Text.caption
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.setContentHuggingPriority(.required, for: .horizontal)
        return [label, control]
    }

    private func sizeRow(_ field: NSTextField, stepper: NSStepper) -> NSView {
        let row = NSStackView(views: [field, stepper])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func dateRow(_ check: NSButton, picker: NSDatePicker) -> NSView {
        check.font = FFDesign.Text.caption
        let row = NSStackView(views: [check, picker])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func folderRow() -> NSView {
        let add = NSButton(title: "添加文件夹…", target: self, action: #selector(addFolderTapped))
        add.bezelStyle = .rounded
        add.controlSize = .small
        let clear = NSButton(title: "清除（全部已浏览目录）", target: self,
                             action: #selector(clearFoldersTapped))
        clear.bezelStyle = .rounded
        clear.controlSize = .small
        let row = NSStackView(views: [folderLabel, add, clear])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        return row
    }

    private func configurePreviewTable() {
        previewTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        previewTable.rowHeight = 20
        previewTable.usesAlternatingRowBackgroundColors = true
        previewTable.delegate = self
        previewTable.dataSource = self
        let fileColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rulePreviewFile"))
        fileColumn.title = "文件"
        fileColumn.width = 340
        let changeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rulePreviewChange"))
        changeColumn.title = "变化"
        changeColumn.width = 120
        previewTable.addTableColumn(fileColumn)
        previewTable.addTableColumn(changeColumn)
        previewTable.setAccessibilityLabel("规则预览命中列表")
    }

    // MARK: 状态同步

    private func currentDraft() -> TagRuleDraft {
        var draft = TagRuleDraft(rule: nil)
        draft.name = nameField.stringValue
        draft.tagName = tagPopup.titleOfSelectedItem ?? ""
        draft.action = actionPopup.indexOfSelectedItem == 1 ? .remove : .add
        draft.isEnabled = enabledButton.state == .on
        draft.extensions = extensionsField.stringValue
        draft.nameContains = nameContainsField.stringValue
        draft.minSize = minSizeField.stringValue
        draft.maxSize = maxSizeField.stringValue
        draft.modifiedAfter = modifiedAfterCheck.state == .on ? modifiedAfterPicker.dateValue : nil
        draft.modifiedBefore = modifiedBeforeCheck.state == .on ? modifiedBeforePicker.dateValue : nil
        draft.pathContains = pathContainsField.stringValue
        draft.hasTag = hasTagField.stringValue
        draft.missingTag = missingTagField.stringValue
        draft.targetFolders = targetFolders
        return draft
    }

    private func currentRule() -> TagRule {
        currentDraft().makeRule(id: originalID ?? UUID(), order: originalOrder)
    }

    private func refreshWarnings() {
        var warnings: [String] = []
        if let unavailable = TagRuleAvailability.warning(for: currentRule(), available: availableTags) {
            warnings.append(unavailable)
        }
        if currentDraft().matchesEverything {
            warnings.append("未设置任何条件：规则将匹配所有文件")
        }
        warningLabel.stringValue = warnings.joined(separator: "\n")
        warningLabel.isHidden = warnings.isEmpty
    }

    /// I5：任何草稿修改都让预览失效，避免拿旧结果做保存决策。
    private func invalidatePreview() {
        clearPreviewResults()
        previewStatusLabel.stringValue = "条件已修改，请重新预览"
    }

    /// 只清空结果、不覆盖状态文案（超限拒绝需要保留自己的提示）。
    private func clearPreviewResults() {
        draftRevision += 1
        previewChanges = []
        previewTable.reloadData()
    }

    @objc private func draftControlChanged() {
        invalidatePreview()
        refreshWarnings()
    }

    @objc private func dateCheckChanged() {
        modifiedAfterPicker.isEnabled = modifiedAfterCheck.state == .on
        modifiedBeforePicker.isEnabled = modifiedBeforeCheck.state == .on
        invalidatePreview()
        refreshWarnings()
    }

    @objc private func sizeStepperChanged(_ sender: NSStepper) {
        let text = String(UInt64(max(0, sender.doubleValue)))
        if sender === minSizeStepper {
            minSizeField.stringValue = text
        } else {
            maxSizeField.stringValue = text
        }
        invalidatePreview()
        refreshWarnings()
    }

    /// NSTextFieldDelegate：文本改动即时刷新警告并同步步进器。
    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField {
            let value = UInt64(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            if field === minSizeField {
                minSizeStepper.doubleValue = Double(min(value, UInt64(1_000_000_000_000)))
            } else if field === maxSizeField {
                maxSizeStepper.doubleValue = Double(min(value, UInt64(1_000_000_000_000)))
            }
        }
        invalidatePreview()
        refreshWarnings()
    }

    // MARK: 动作

    @objc private func addFolderTapped() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        guard panel.runModal() == .OK else { return }
        targetFolders = Array(Set(targetFolders + panel.urls.map(\.path))).sorted()
        folderLabel.stringValue = Self.folderText(targetFolders)
        folderLabel.toolTip = targetFolders.joined(separator: "\n")
        invalidatePreview()
        refreshWarnings()
    }

    @objc private func clearFoldersTapped() {
        targetFolders = []
        folderLabel.stringValue = Self.folderText(targetFolders)
        folderLabel.toolTip = nil
        invalidatePreview()
        refreshWarnings()
    }

    /// I6：预览在后台求值（xattr 读取不得卡主线程），条目快照 + 5000 上限；
    /// 后台期间禁用按钮，草稿变化则丢弃过期结果（I5）。
    @objc private func previewTapped() {
        guard !isPreviewing else { return }
        let draft = currentDraft()
        let rule = draft.makeRule(id: originalID ?? UUID(), order: originalOrder)
        let entries = currentEntriesProvider()
        guard entries.count <= TagRuleService.maxEntriesPerRun else {
            clearPreviewResults()
            previewStatusLabel.stringValue = TagRulePreviewText.tooLargeNotice(count: entries.count)
            return
        }

        isPreviewing = true
        previewButton.isEnabled = false
        previewStatusLabel.stringValue = "预览中…"
        let revision = draftRevision
        let folder = currentFolderProvider()
        let evaluator = onPreview
        // C1：标签库快照必须在主线程抓取；后台求值绝不访问 TagLibraryStore。
        let availableTagSnapshot = Set(TagLibraryStore.shared.tags.map(\.name))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let changes = evaluator?(rule, folder, entries)
                ?? TagRuleService.shared.preview(folder: folder, entries: entries, rules: [rule],
                                                 availableTags: availableTagSnapshot)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreviewing = false
                self.previewButton.isEnabled = true
                guard self.draftRevision == revision else {
                    self.previewStatusLabel.stringValue = "条件已修改，请重新预览"
                    return
                }
                self.previewChanges = changes
                self.previewTable.reloadData()
                self.previewStatusLabel.stringValue = changes.isEmpty
                    ? "没有命中文件"
                    : "命中 \(changes.count) 项"
                self.refreshWarnings()
            }
        }
    }

    @objc private func saveTapped() {
        let draft = currentDraft()
        if let error = draft.validationError {
            warningLabel.stringValue = error
            warningLabel.isHidden = false
            return
        }
        onSave(draft.makeRule(id: originalID ?? UUID(), order: originalOrder))
        dismiss(self)
    }

    @objc private func cancelTapped() { dismiss(self) }

    private static func folderText(_ folders: [String]) -> String {
        folders.isEmpty ? "目标：全部已浏览目录" : "目标：\(folders.joined(separator: "、"))"
    }

    // MARK: 预览表

    func numberOfRows(in tableView: NSTableView) -> Int {
        previewChanges.count
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard previewChanges.indices.contains(row), let tableColumn else { return nil }
        let identifier = tableColumn.identifier
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self)
            as? NSTableCellView) ?? Self.makePreviewCell(identifier: identifier)
        let change = previewChanges[row]
        let text = identifier.rawValue == "rulePreviewFile"
            ? TagRulePreviewText.fileLabel(change)
            : TagRulePreviewText.changeLabel(change)
        cell.textField?.stringValue = text
        cell.textField?.toolTip = identifier.rawValue == "rulePreviewFile" ? change.path : text
        return cell
    }

    private static func makePreviewCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: "")
        label.font = FFDesign.Text.caption
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

// MARK: - 撤销冲突清单

/// 撤销部分成功时列出被跳过的条目（值已被后续修改 / 写入失败）。
/// 不覆盖用户的新选择，冲突原因必须逐条可见。
enum FFTagUndoConflictSheet {
    static func present(skips: [TagUndoSkip], from window: NSWindow?) {
        let sheet = FFModalSheet(title: "撤销完成，部分条目已跳过",
                                 bodyView: bodyView(for: skips),
                                 primaryButton: ("知道了", .default),
                                 secondaryButton: nil,
                                 primaryAction: {})
        if let window {
            sheet.beginSheetModal(for: window)
        } else {
            _ = sheet.runModal()
        }
    }

    static func bodyView(for skips: [TagUndoSkip]) -> NSView {
        let lines = TagRuleUndoPresentation.conflictLines(skips)
        let visible = lines.prefix(20)
        var text = visible.joined(separator: "\n")
        if lines.count > visible.count {
            text += "\n… 以及另外 \(lines.count - visible.count) 项"
        }
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = FFDesign.Text.caption
        label.textColor = .labelColor
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            label.widthAnchor.constraint(equalToConstant: 360),
        ])
        return container
    }
}

// MARK: - 新建 / 编辑标签 sheet

/// 标签名称 + 8 色（Finder 7 色 + 无色）编辑器。
/// 新建与重命名共用；`onSave` 返回 `.rejected` 时留在 sheet 并提示原因。
final class FFTagEditorSheetController: NSViewController {

    private let sheetTitle: String
    private let nameField = NSTextField()
    private let colorStrip = NSStackView()
    private var colorButtons: [NSButton] = []
    private var selectedColor: TagColor
    private let onSave: (String, TagColor) -> TagLibraryMutation?

    init(name: String,
         color: TagColor,
         title: String = "新建标签",
         onSave: @escaping (String, TagColor) -> TagLibraryMutation?) {
        self.sheetTitle = title
        self.selectedColor = color
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        nameField.stringValue = name
        preferredContentSize = NSSize(width: 360, height: 176)
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagEditorSheetController 不支持从 XIB/Storyboard 加载")
    }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let titleLabel = NSTextField(labelWithString: sheetTitle)
        titleLabel.font = FFDesign.Font.system(14, weight: .semibold)

        nameField.placeholderString = "标签名称"
        nameField.setAccessibilityLabel("标签名称")
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let colorTitle = NSTextField(labelWithString: "颜色")
        colorTitle.font = FFDesign.Text.sm
        colorTitle.textColor = .secondaryLabelColor

        colorStrip.orientation = .horizontal
        colorStrip.spacing = 8
        colorStrip.alignment = .centerY
        for color in FFTagColorPalette.selectableColors {
            let button = NSButton(title: "", target: self, action: #selector(colorTapped(_:)))
            button.tag = color.rawValue
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.ff_applyContinuousCorner(9)
            button.toolTip = color.displayName
            button.setAccessibilityLabel("颜色：\(color.displayName)")
            button.widthAnchor.constraint(equalToConstant: 18).isActive = true
            button.heightAnchor.constraint(equalToConstant: 18).isActive = true
            colorButtons.append(button)
            colorStrip.addArrangedSubview(button)
        }

        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveTapped))
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        let actions = NSStackView(views: [cancelButton, saveButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.alignment = .centerY

        let stack = NSStackView(views: [titleLabel, nameField, colorTitle, colorStrip, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            nameField.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        refreshColorSelection()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(nameField)
        if !nameField.stringValue.isEmpty { nameField.selectText(nil) }
    }

    @objc private func colorTapped(_ sender: NSButton) {
        selectedColor = TagColor(rawValue: sender.tag) ?? .none
        refreshColorSelection()
    }

    @objc private func saveTapped() {
        if case .rejected(let reason)? = onSave(nameField.stringValue, selectedColor) {
            // N07（2026-12-02）：NSAlert → FFChoiceSheet，与全应用其余弹窗同源外观。
            FFChoiceSheet(title: "无法保存",
                          message: reason,
                          actions: [FFChoiceSheetAction(title: "好",
                                                        style: .default,
                                                        response: .alertFirstButtonReturn,
                                                        isDefault: true,
                                                        isCancel: true)])
                .runModal()
            return
        }
        dismiss(self)
    }

    @objc private func cancelTapped() { dismiss(self) }

    private func refreshColorSelection() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            for (button, color) in zip(colorButtons, FFTagColorPalette.selectableColors) {
                guard let layer = button.layer else { continue }
                let selected = color == selectedColor
                if color == .none {
                    layer.backgroundColor = NSColor.clear.cgColor
                    layer.borderWidth = selected ? 2 : 1
                    layer.borderColor = (selected ? NSColor.labelColor
                        : NSColor.tertiaryLabelColor).cgColor
                } else {
                    layer.backgroundColor = FFTagColorPalette.nsColor(for: color)?.cgColor
                    layer.borderWidth = selected ? 2 : 0
                    layer.borderColor = NSColor.labelColor.cgColor
                }
            }
        }
    }
}

// MARK: - 合并 sheet

/// 选择目标标签后回调；来源标签自身不出现在候选里。
/// 打开时异步统计来源标签会影响多少文件（索引 ∪ Spotlight），先显示「统计中…」。
final class FFTagMergeSheetController: NSViewController {

    private let source: Tag
    private let targets: [Tag]
    private let fileCounter: TagAffectedFileCounting
    private let onMerge: (String) -> Void
    private let popup = NSPopUpButton()
    private let impactLabel = NSTextField(labelWithString: "统计中…")

    init(source: Tag,
         candidates: [Tag],
         fileCounter: TagAffectedFileCounting = TagAffectedFileCounter.live,
         onMerge: @escaping (String) -> Void) {
        self.source = source
        let sourceKey = TagIndexStore.normalize(source.name)
        self.targets = candidates.filter {
            TagIndexStore.normalize($0.name) != sourceKey
        }
        self.fileCounter = fileCounter
        self.onMerge = onMerge
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 340, height: 174)
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagMergeSheetController 不支持从 XIB/Storyboard 加载")
    }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        let title = NSTextField(labelWithString: "将「\(source.name)」合并到：")
        title.font = FFDesign.Text.baseSemibold
        title.lineBreakMode = .byTruncatingTail

        impactLabel.font = FFDesign.Text.sm
        impactLabel.textColor = .secondaryLabelColor
        impactLabel.lineBreakMode = .byTruncatingTail

        popup.addItems(withTitles: targets.map(\.name))
        popup.setAccessibilityLabel("合并目标标签")

        let mergeButton = NSButton(title: "合并", target: self, action: #selector(mergeTapped))
        mergeButton.bezelStyle = .rounded
        mergeButton.keyEquivalent = "\r"
        mergeButton.isEnabled = !targets.isEmpty
        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        let actions = NSStackView(views: [cancelButton, mergeButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.alignment = .centerY

        let stack = NSStackView(views: [title, impactLabel, popup, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            popup.widthAnchor.constraint(equalTo: stack.widthAnchor),
            title.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])

        startCountingAffectedFiles()
    }

    /// 后台统计来源标签的文件数；结果回主线程再刷新文案。
    private func startCountingAffectedFiles() {
        fileCounter.count(forTagNamed: source.name) { [weak self] count in
            guard let self else { return }
            let text = Self.impactText(files: count)
            if Thread.isMainThread {
                self.impactLabel.stringValue = text
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.impactLabel.stringValue = text
                }
            }
        }
    }

    static func impactText(files: Int) -> String {
        "将影响 \(files) 个文件"
    }

    /// 测试读取计数文案（sheet 打开期间会从「统计中…」变成实际条数）。
    var impactTextForTesting: String { impactLabel.stringValue }

    @objc private func mergeTapped() {
        let index = popup.indexOfSelectedItem
        guard targets.indices.contains(index) else { return }
        let targetName = targets[index].name
        let callback = onMerge
        // 先收起 sheet，再让调用方展示合并结果（例如跳过重复规则的提示）。
        dismiss(self)
        DispatchQueue.main.async { callback(targetName) }
    }

    @objc private func cancelTapped() { dismiss(self) }
}

// MARK: - 删除确认

enum FFTagDeleteConfirmation {
    /// 确认文案：`files` 必须是主线程外算好的「索引 ∪ Spotlight」并集计数。
    static func informativeText(files: Int, rules: Int) -> String {
        if files > 0 {
            return "索引与 Spotlight 内至少 \(files) 个文件带此标签；删除后将从这些文件上移除该标签，"
                + "并删除 \(rules) 条相关规则。此操作不可撤销。"
        }
        return "未在索引或 Spotlight 中找到带该标签的文件；将删除标签定义与 \(rules) 条相关规则。此操作不可撤销。"
    }

    static func present(from window: NSWindow, tag: Tag, files: Int, rules: Int,
                        onConfirm: @escaping () -> Void) {
        // N07（2026-12-02）：NSAlert → FFChoiceSheet。
        // 按钮顺序与语义保持原样：首个按钮「删除」仍是默认回车项，第二个「取消」接 Esc。
        let sheet = FFChoiceSheet(
            title: "删除标签「\(tag.name)」？",
            message: informativeText(files: files, rules: rules),
            actions: [
                FFChoiceSheetAction(title: "删除",
                                    style: .destructive,
                                    response: .alertFirstButtonReturn,
                                    isDefault: true),
                FFChoiceSheetAction(title: "取消",
                                    style: .plain,
                                    response: .alertSecondButtonReturn,
                                    isCancel: true),
            ]
        )
        sheet.onResponse = { response in
            if response == .alertFirstButtonReturn { onConfirm() }
        }
        sheet.beginSheetModal(for: window)
    }
}
