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
    let mutateTag: (_ oldName: String, _ newName: String?, _ newColor: String?) -> Void
    /// 同步估算受影响文件数（删除结果用；真实删除仍走索引 ∪ Spotlight）。
    let indexedFileCount: (_ name: String) -> Int

    static let live = TagFileSideEffects(
        mutateTag: { oldName, newName, newColor in
            TagIndexStore.mutateTag(oldName: oldName, newName: newName, newColor: newColor)
        },
        indexedFileCount: { name in
            TagIndexStore.shared.paths(forTagNamed: name).count
        })

    static let noop = TagFileSideEffects(
        mutateTag: { _, _, _ in },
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
    func rename(_ source: String, to target: String) -> TagLibraryMutation {
        let sourceTag = library.tag(named: source)
        let mutation = library.rename(named: source, to: target)
        switch mutation {
        case .renamed(let from, let to):
            rules.migrateRules(from: from, to: to)
            fileEffects.mutateTag(from, to, nil)
        case .merged(let into):
            let sourceName = sourceTag?.name ?? source
            _ = migrateRulesSkippingDuplicates(from: sourceName, to: into)
            // 合并到目标标签后文件必须采用目标色（含无色 ""），
            // 传 nil 会把来源色错误留在文件上。
            let targetColor = library.tag(named: into)?.color ?? ""
            fileEffects.mutateTag(sourceName, into, targetColor)
        case .added, .rejected:
            break
        }
        return mutation
    }

    func merge(source: String, into target: String) -> TagMergeResult {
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
        fileEffects.mutateTag(sourceTag.name, into, targetColor)
        return .merged(into: into,
                       movedRules: outcome.moved,
                       skippedDuplicates: outcome.skipped)
    }

    /// 删除标签。`affectedFiles` 由调用方（确认框）用异步「索引 ∪ Spotlight」
    /// 计数传入，避免在主线程走 `paths(forTagNamed:)` 的 `queue.sync`；
    /// 未传时退回同步索引估算（仅作为 `filesChanged` 的近似值）。
    func delete(name: String, affectedFiles: Int? = nil) -> TagDeleteResult {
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
        fileEffects.mutateTag(tag.name, nil, nil)
        NotificationCenter.default.post(name: .sidebarTagsDidRemoveTag, object: nil,
                                        userInfo: ["name": tag.name])
        return TagDeleteResult(filesChanged: filesChanged, rulesRemoved: removedRules)
    }

    /// 改色：标签库 + 所有带该标签的文件。无色写回空串（Finder 索引 0）。
    @discardableResult
    func recolor(_ name: String, to color: TagColor) -> Bool {
        guard let tag = library.tag(named: name) else { return false }
        guard tag.colorIndex != color else { return true }
        library.setColor(named: tag.name, color: color)
        fileEffects.mutateTag(tag.name, tag.name, color.hex ?? "")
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
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)

        nameField.placeholderString = "标签名称"
        nameField.setAccessibilityLabel("标签名称")
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let colorTitle = NSTextField(labelWithString: "颜色")
        colorTitle.font = NSFont.systemFont(ofSize: 11)
        colorTitle.textColor = .secondaryLabelColor

        colorStrip.orientation = .horizontal
        colorStrip.spacing = 8
        colorStrip.alignment = .centerY
        for color in FFTagColorPalette.selectableColors {
            let button = NSButton(title: "", target: self, action: #selector(colorTapped(_:)))
            button.tag = color.rawValue
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 9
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
            let alert = NSAlert()
            alert.messageText = "无法保存"
            alert.informativeText = reason
            alert.runModal()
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
        title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail

        impactLabel.font = NSFont.systemFont(ofSize: 11)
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
        let alert = NSAlert()
        alert.messageText = "删除标签「\(tag.name)」？"
        alert.informativeText = informativeText(files: files, rules: rules)
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { onConfirm() }
        }
    }
}
