import AppKit
import SwiftUI

// MARK: - 搜索结果 → 智能文件夹条件

extension SmartFolderCriteria {
    /// 「保存为智能文件夹」入口：当前搜索关键词原样成为「名称包含」条件，
    /// 已选标签成为 AND 标签条件。空白查询不产生伪条件（否则会匹配所有名字）。
    static func fromSearch(query: String, tags: [String]) -> SmartFolderCriteria {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartFolderCriteria(nameContains: trimmed.isEmpty ? nil : trimmed, tags: tags)
    }
}

/// 编辑器主按钮的语义与文案。
enum SmartFolderSaveAction: Equatable {
    case create
    case update

    var title: String {
        switch self {
        case .create: return "创建"
        case .update: return "保存"
        }
    }
}

// MARK: - 编辑器草稿（纯状态）

/// 编辑器字段的原始输入、校验与 `SmartFolderCriteria` 互转。
///
/// UI 只负责把控件内容搬进这里；校验与条件构造全部是纯值逻辑，便于单测。
/// 语义遵循 `SmartFolderCriteria`：不同字段之间 AND，扩展名之间 OR，标签之间 AND。
struct SmartFolderEditorDraft: Equatable {
    var name = ""
    var nameContains = ""
    var extensionsText = ""
    var minSizeText = ""
    var maxSizeText = ""
    /// 「不限」勾选 = 不添加修改日期条件（默认）。
    var isDateUnlimited = true
    var modifiedAfter: Date?
    var modifiedBefore: Date?
    var tags: [String] = []

    init() {}

    /// 由已有条件回填（编辑已有智能文件夹 / 从搜索保存）。
    init(criteria: SmartFolderCriteria) {
        nameContains = criteria.nameContains ?? ""
        extensionsText = criteria.normalizedExtensions.joined(separator: ", ")
        minSizeText = criteria.minSize.map(String.init) ?? ""
        maxSizeText = criteria.maxSize.map(String.init) ?? ""
        isDateUnlimited = criteria.modifiedAfter == nil && criteria.modifiedBefore == nil
        modifiedAfter = criteria.modifiedAfter
        modifiedBefore = criteria.modifiedBefore
        tags = criteria.tags
    }

    /// 当前字段表达的条件（未做校验；校验走 `validationMessage()`）。
    var criteria: SmartFolderCriteria {
        let extensions = Self.parseExtensions(extensionsText)
        return SmartFolderCriteria(
            nameContains: Self.trimmedOrNil(nameContains),
            extensions: extensions.isEmpty ? nil : extensions,
            minSize: Self.parseSize(minSizeText).bytes,
            maxSize: Self.parseSize(maxSizeText).bytes,
            modifiedAfter: isDateUnlimited ? nil : modifiedAfter.map { Self.startOfDay($0) },
            modifiedBefore: isDateUnlimited ? nil : modifiedBefore.map { Self.endOfDay($0) },
            tags: Self.normalizedTags(tags)
        )
    }

    /// 保存前校验；返回 nil 表示可以落盘。
    ///
    /// I7 裁定：空条件 = 匹配不到任何文件，因此编辑器必须拒绝保存空条件——
    /// 否则用户会得到一个永远 0 项、且在 Finder 里也没有结果的智能文件夹。
    func validationMessage(calendar: Calendar = .current) -> String? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            return "请输入智能文件夹名称"
        }
        // 服务会拒绝含 `/` 或 `..` 的名称；在落盘前以内联消息拦下同一输入。
        if trimmedName.contains("/") || trimmedName.contains("..") {
            return "名称不能包含「/」或「..」"
        }
        if let issue = hitCountIssue() {
            return issue
        }
        if !isDateUnlimited, let after = modifiedAfter, let before = modifiedBefore,
           Self.startOfDay(after, calendar: calendar) > Self.startOfDay(before, calendar: calendar) {
            return "起始日期不能晚于结束日期"
        }
        if Self.isEffectivelyEmpty(criteria) {
            return "请至少设置一个条件（空条件不会匹配任何文件）"
        }
        return nil
    }

    /// 阻止命中数统计的问题（与保存校验同口径）。
    ///
    /// 非法大小在 `criteria` 里会被解析成「不限」：若继续统计，界面会用一个
    /// 被悄悄丢弃的边界给出错误数字。因此这两种情况直接不发起查询。
    func hitCountIssue() -> String? {
        if Self.parseSize(minSizeText) == .invalid || Self.parseSize(maxSizeText) == .invalid {
            return "大小必须是数字（字节），留空表示不限"
        }
        if let min = Self.parseSize(minSizeText).bytes,
           let max = Self.parseSize(maxSizeText).bytes, min > max {
            return "最小大小不能大于最大大小"
        }
        return nil
    }

    // MARK: 解析

    /// 逗号（中英文）分隔 → 小写、去点、去空、按输入顺序去重。
    static func parseExtensions(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for piece in text.components(separatedBy: CharacterSet(charactersIn: ",，")) {
            var value = piece.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if value.hasPrefix(".") { value.removeFirst() }
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            result.append(value)
        }
        return result
    }

    /// 大小输入：空 = 不限，正整数 = 字节，其余（含溢出）= invalid。
    static func parseSize(_ text: String) -> SmartFolderSizeParse {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .unlimited }
        guard let value = UInt64(trimmed) else { return .invalid }
        return .bytes(value)
    }

    static func startOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// 结束日取当天最后一秒：用户选「3 月 10 日」时期望包含当天。
    static func endOfDay(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: DateComponents(day: 1, second: -1),
                      to: calendar.startOfDay(for: date)) ?? date
    }

    static func isEffectivelyEmpty(_ criteria: SmartFolderCriteria) -> Bool {
        let hasName = !(criteria.nameContains ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTags = criteria.tags.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !hasName
            && criteria.normalizedExtensions.isEmpty
            && criteria.minSize == nil
            && criteria.maxSize == nil
            && criteria.modifiedAfter == nil
            && criteria.modifiedBefore == nil
            && !hasTags
    }

    private static func trimmedOrNil(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

enum SmartFolderSizeParse: Equatable {
    case unlimited
    case bytes(UInt64)
    case invalid

    var bytes: UInt64? {
        if case .bytes(let value) = self { return value }
        return nil
    }
}

// MARK: - 命中数

/// 实时命中数的显示状态。数字只在可信时出现：
/// 超过上限或被 Spotlight 索引状态挡住时给出说明，而不是伪精确数。
enum SmartFolderHitCountState: Equatable {
    case idle
    case counting
    case count(Int)
    /// 只统计了已索引卷：数字有效，但需要说明覆盖范围。
    case partialCount(Int, note: String)
    case tooMany(Int)
    case unavailable(String)

    var displayText: String {
        switch self {
        case .idle:
            return "设置条件后显示预计命中数"
        case .counting:
            return "正在统计命中数…"
        case .count(let value):
            return "预计命中 \(value) 个文件"
        case .partialCount(let value, let note):
            return "预计命中 \(value) 个文件（\(note)）"
        case .tooMany(let limit):
            return "命中超过 \(limit) 个文件，保存后可在结果页查看"
        case .unavailable(let reason):
            return "无法统计：\(reason)"
        }
    }
}

protocol SmartFolderHitCounting: AnyObject {
    func count(criteria: SmartFolderCriteria,
               completion: @escaping (SmartFolderHitCountState) -> Void)
    func cancel()
}

/// 300ms 防抖 + 代次过滤：连续输入只统计最后一次条件，迟到的旧结果直接丢弃。
final class SmartFolderHitCountModel {
    private let counter: SmartFolderHitCounting
    private let debounce: TimeInterval
    private var pending: DispatchWorkItem?
    private var generation = 0
    /// 上一次真正进入统计的条件。名称/标签等字段编辑常常不改变 criteria，
    /// 这类更新必须保持当前结果，而不是取消查询再重发。
    private var lastCriteria: SmartFolderCriteria?

    var onChange: ((SmartFolderHitCountState) -> Void)?

    init(counter: SmartFolderHitCounting, debounce: TimeInterval = 0.3) {
        self.counter = counter
        self.debounce = debounce
    }

    /// 条件变化时调用。条件未变时直接返回；空条件不进入统计，立即回到 idle。
    func update(criteria: SmartFolderCriteria) {
        if criteria == lastCriteria { return }
        lastCriteria = criteria

        generation += 1
        let generation = generation
        pending?.cancel()
        pending = nil
        counter.cancel()

        guard !SmartFolderEditorDraft.isEffectivelyEmpty(criteria) else {
            onChange?(.idle)
            return
        }
        onChange?(.counting)

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == generation else { return }
            self.counter.count(criteria: criteria) { [weak self] state in
                guard let self, self.generation == generation else { return }
                self.onChange?(state)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
    }

    func cancel() {
        generation += 1
        pending?.cancel()
        pending = nil
        lastCriteria = nil
        counter.cancel()
    }
}

/// 卷级 Spotlight 索引探测结果。
///
/// 只把「明确报告索引关闭」的本地卷排除出查询范围；其余卷照常统计。
/// 这样部分卷未索引时仍能得到一个有效数字，并附上覆盖范围说明，
/// 而不是像以前那样把整个计数禁用。
struct SpotlightIndexStatus: Equatable {
    /// 已建立索引、可加入 `NSMetadataQuery.searchScopes` 的本地卷。
    var indexedScopes: [URL]
    /// 明确报告索引关闭的卷显示名（不计入结果）。
    var unindexedVolumes: [String]

    /// 部分卷未索引时的说明；全部未索引由计数器改用 `.unavailable`。
    var partialNote: String? {
        guard !indexedScopes.isEmpty, !unindexedVolumes.isEmpty else { return nil }
        return "部分卷未索引：\(unindexedVolumes.joined(separator: "、"))"
    }

    var isFullyUnindexed: Bool {
        indexedScopes.isEmpty && !unindexedVolumes.isEmpty
    }

    /// 查询范围：优先只查已索引卷；探测不到任何卷信息时退回全本机范围。
    var searchScopes: [Any] {
        indexedScopes.isEmpty ? [NSMetadataQueryLocalComputerScope] : indexedScopes
    }
}

/// Spotlight 计数实现：统计已索引的本地卷，命中超过上限即收口；
/// 部分卷未索引时在数字后附说明（不再禁用计数）。
final class SmartFolderSpotlightCounter: NSObject, SmartFolderHitCounting {
    var noteTokens: [FFNoteSelectorToken] = []

    /// 与结果页的显示上限一致；超过后不追求精确数。
    static let maxCount = 5000

    private var query: NSMetadataQuery?
    private var completion: ((SmartFolderHitCountState) -> Void)?
    private var token = 0
    private var activeToken = 0
    /// 当前查询排除的未索引卷说明（nil = 覆盖全部本地卷）。
    private var partialNote: String?
    private let indexProbe: (@escaping (SpotlightIndexStatus) -> Void) -> Void

    init(indexProbe: @escaping (@escaping (SpotlightIndexStatus) -> Void) -> Void
        = SpotlightIndexProbe.status) {
        self.indexProbe = indexProbe
        super.init()
    }

    func count(criteria: SmartFolderCriteria,
               completion: @escaping (SmartFolderHitCountState) -> Void) {
        cancel()
        token += 1
        let token = token
        activeToken = token
        self.completion = completion

        // 空条件由模型拦截；这里再守一层，避免调用方直接构造出「匹配全部」。
        guard !SmartFolderEditorDraft.isEffectivelyEmpty(criteria) else {
            finish(.idle, token: token)
            return
        }
        indexProbe { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.activeToken == token else { return }
                if status.isFullyUnindexed {
                    self.finish(.unavailable("Spotlight 未对任何本地卷建立索引"),
                                token: token)
                } else {
                    self.startQuery(criteria: criteria, status: status)
                }
            }
        }
    }

    func cancel() {
        token += 1
        completion = nil
        stopQuery()
    }

    private func startQuery(criteria: SmartFolderCriteria, status: SpotlightIndexStatus) {
        stopQuery()
        partialNote = status.partialNote
        let query = NSMetadataQuery()
        query.predicate = SmartFolderQuery.predicate(for: criteria)
        query.searchScopes = status.searchScopes
        query.notificationBatchingInterval = 0.2
        self.query = query
        noteTokens.append(ffObserveSelector(.NSMetadataQueryDidUpdate, selector: #selector(queryDidUpdate(_:)), object: query))
        noteTokens.append(ffObserveSelector(.NSMetadataQueryDidFinishGathering, selector: #selector(queryDidFinish(_:)), object: query))
        query.start()
    }

    @objc private func queryDidUpdate(_ notification: Notification) {
        guard let query = notification.object as? NSMetadataQuery,
              query === self.query, query.resultCount > Self.maxCount else { return }
        // 结果集过大：停止收集，给出「超过上限」而不是一个不完整的伪数字。
        finish(.tooMany(Self.maxCount), token: activeToken)
    }

    @objc private func queryDidFinish(_ notification: Notification) {
        guard let query = notification.object as? NSMetadataQuery,
              query === self.query else { return }
        finishCount(query.resultCount, token: activeToken)
    }

    private func finishCount(_ value: Int, token: Int) {
        guard activeToken == token else { return }
        if value > Self.maxCount {
            finish(.tooMany(Self.maxCount), token: token)
        } else if let note = partialNote {
            finish(.partialCount(value, note: note), token: token)
        } else {
            finish(.count(value), token: token)
        }
    }

    private func finish(_ state: SmartFolderHitCountState, token: Int) {
        guard activeToken == token else { return }
        let completion = self.completion
        self.completion = nil
        stopQuery()
        completion?(state)
    }

    private func stopQuery() {
        if let query {
            query.stop()
            NotificationCenter.default.removeObserver(
                self, name: .NSMetadataQueryDidUpdate, object: query)
            NotificationCenter.default.removeObserver(
                self, name: .NSMetadataQueryDidFinishGathering, object: query)
        }
        query = nil
        partialNote = nil
    }
}

/// 卷级 Spotlight 索引状态探测（`mdutil -s`，会话内缓存）。
///
/// NSMetadataQuery 在没有索引的卷上只会返回 0 项；这些卷会被排除并显示说明。
/// `mdutil` 只在后台队列执行，且带超时。缓存由 `resetCache()` 显式失效：
/// 编辑器每次呈现前调用，用户在系统设置里启用索引后重新打开即可看到新结果。
enum SpotlightIndexProbe {
    private static let queue = DispatchQueue(label: "FlowFinder.SpotlightIndexProbe")
    private static var cachedStatus: SpotlightIndexStatus?
    /// 失效代次：reset 之后才完成的旧探测不得把过期结果写回缓存。
    private static var cacheGeneration = 0
    private static let lock = NSLock()

    static func status(completion: @escaping (SpotlightIndexStatus) -> Void) {
        queue.async {
            lock.lock()
            let cached = cachedStatus
            let generation = cacheGeneration
            lock.unlock()
            let status: SpotlightIndexStatus
            if let cached {
                status = cached
            } else {
                status = probeLocalVolumes()
                lock.lock()
                if cacheGeneration == generation {
                    cachedStatus = status
                }
                lock.unlock()
            }
            DispatchQueue.main.async { completion(status) }
        }
    }

    /// 清空会话缓存。用户可能在系统设置里启用索引，重新打开编辑器时需要重新探测。
    static func resetCache() {
        lock.lock()
        cachedStatus = nil
        cacheGeneration += 1
        lock.unlock()
    }

    private static func probeLocalVolumes() -> SpotlightIndexStatus {
        let keys: [URLResourceKey] = [.volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var indexed: [URL] = []
        var unindexed: [String] = []
        for url in urls {
            guard (try? url.resourceValues(forKeys: Set(keys)).volumeIsLocal) == true else { continue }
            guard let output = mdutilStatus(for: url) else {
                // 探测失败（超时/无法执行）不应当禁用计数：按可查询处理。
                indexed.append(url)
                continue
            }
            if output.localizedCaseInsensitiveContains("disabled") {
                let name = url.lastPathComponent
                if !unindexed.contains(name) { unindexed.append(name) }
            } else {
                indexed.append(url)
            }
        }
        return SpotlightIndexStatus(indexedScopes: indexed, unindexedVolumes: unindexed)
    }

    private static func mdutilStatus(for volume: URL) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil")
        process.arguments = ["-s", volume.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        // 卷无响应时不能卡住后台探测队列。
        let deadline = Date().addingTimeInterval(1.5)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - 编辑器 sheet

/// 新建/编辑智能文件夹的 sheet。
///
/// 与 `FFTagRuleEditorSheetController` 一致，采用 `NSViewController` 之外的独立 sheet 窗口：
/// `MainWindowController` / `SearchPanelController` 都直接设置 `window.contentView`，
/// 没有可承载 `presentAsSheet` 的内容控制器；独立窗口 + `beginSheet` 最简单且不侵入宿主视图树。
final class FFSmartFolderEditorSheetController: NSWindowController,
                                               NSTextFieldDelegate, NSWindowDelegate {

    enum SaveResult: Equatable {
        case saved(SmartFolder)
        case invalid(String)
        case failed(String)
    }

    /// N07 步骤 2：透明标题栏后 contentView 覆盖整窗，内容顶部需让出的高度。
    static let titlebarInset: CGFloat = 28

    let action: SmartFolderSaveAction
    private let editingFolder: SmartFolder?
    private let service: SmartFolderService
    private let availableTags: () -> [String]
    private let hitCountModel: SmartFolderHitCountModel

    var onSave: ((SmartFolder) -> Void)?
    /// 会话结束回调（保存/取消/父窗口关闭）。发起方据此释放自己持有的编辑器；
    /// 只会触发一次，且延后到下一个主队列周期，避免在编辑器方法栈内被释放。
    var onDismiss: (() -> Void)?

    /// 字段状态的唯一真值。测试可直接改写；窗口已加载时同步刷新提示。
    var draft: SmartFolderEditorDraft {
        didSet {
            guard !isSyncingDraft else { return }
            draftDidChange()
        }
    }

    private(set) var hitCountState: SmartFolderHitCountState = .idle

    // UI
    private let nameField = NSTextField()
    private let nameContainsField = NSTextField()
    private let extensionsField = NSTextField()
    private let minSizeField = NSTextField()
    private let maxSizeField = NSTextField()
    private let unlimitedCheck = NSButton(checkboxWithTitle: "不限", target: nil, action: nil)
    private let afterPicker = NSDatePicker()
    private let beforePicker = NSDatePicker()
    private let selectTagsButton = NSButton(title: "选择标签…", target: nil, action: nil)
    private let tagSummaryLabel = NSTextField(labelWithString: "未选择")
    private let hitCountLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let saveButton = NSButton(title: "", target: nil, action: nil)

    private var tagPopover: FFGlassPopoverPanel?
    private var isSyncingDraft = false
    private var hasAttemptedSave = false
    private weak var sheetParent: NSWindow?
    /// 宿主窗口关闭观察。sheet 代理只收到自己窗口的 `willClose`；宿主先关闭时
    /// 编辑器不会收到任何代理回调（SF-3 遗留的死代码），必须直接观察宿主。
    private var parentCloseObserver: NSObjectProtocol?
    /// 内容栈（校验消息显隐后按实际高度重设窗口）。
    private var contentStack: NSStackView?
    /// 结束回调已发出的标记：didEndSheet / willClose / endSheet 只允许释放一次。
    private var hasFinishedPresentation = false

    init(folder: SmartFolder?,
         initialCriteria: SmartFolderCriteria?,
         service: SmartFolderService = .shared,
         hitCounter: SmartFolderHitCounting? = nil,
         availableTags: @escaping () -> [String] = { TagLibraryStore.shared.tags.map(\.name) },
         debounce: TimeInterval = 0.3,
         onSave: ((SmartFolder) -> Void)? = nil) {
        self.editingFolder = folder
        self.action = folder == nil ? .create : .update
        self.service = service
        self.availableTags = availableTags
        self.onSave = onSave
        let counter = hitCounter ?? SmartFolderSpotlightCounter()
        self.hitCountModel = SmartFolderHitCountModel(counter: counter, debounce: debounce)
        var draft = SmartFolderEditorDraft(
            criteria: folder?.criteria ?? initialCriteria ?? SmartFolderCriteria())
        if let folder {
            draft.name = folder.name
        }
        self.draft = draft
        super.init(window: nil)
        hitCountModel.onChange = { [weak self] state in self?.applyHitCount(state) }
    }

    required init?(coder: NSCoder) {
        fatalError("FFSmartFolderEditorSheetController 不支持从 XIB/Storyboard 加载")
    }

    deinit {
        hitCountModel.cancel()
        removeParentCloseObserver()
    }

    // MARK: 呈现

    /// 以 sheet 形式挂在宿主窗口上。
    ///
    /// 编辑器不持有自身：由发起方（`MainWindowController` / `SearchPanelController`）
    /// 在 `onDismiss` 前保持强引用，sheet 结束（含父窗口先关闭）后释放。
    @discardableResult
    func present(asSheetFor parent: NSWindow) -> Bool {
        guard parent.attachedSheet == nil else { return false }
        // 用户可能刚在系统设置里启用索引：每次打开编辑器重新探测卷状态。
        SpotlightIndexProbe.resetCache()
        sheetParent = parent
        parentCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: parent, queue: .main
        ) { [weak self] _ in
            guard let self, self.sheetParent === parent else { return }
            self.sheetParent = nil
            self.finishPresentation()
        }
        loadWindow()
        guard let window else {
            sheetParent = nil
            removeParentCloseObserver()
            return false
        }
        parent.beginSheet(window)
        window.makeFirstResponder(nameField)
        return true
    }

    // MARK: 保存（测试直接调用，不要求窗口已加载）

    @discardableResult
    func save() -> SaveResult {
        if let message = draft.validationMessage() {
            showValidation(message)
            return .invalid(message)
        }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let criteria = draft.criteria
        do {
            let saved: SmartFolder?
            if let editingFolder {
                saved = try service.update(editingFolder, name: name, criteria: criteria)
            } else {
                saved = try service.create(name: name, criteria: criteria)
            }
            guard let saved else {
                // 服务在名称为空时返回 nil；校验已拦下，保留兜底。
                showValidation("请输入智能文件夹名称")
                return .invalid("请输入智能文件夹名称")
            }
            onSave?(saved)
            endSheet()
            return .saved(saved)
        } catch {
            let message = "无法保存：\(error.localizedDescription)"
            showValidation(message)
            return .failed(message)
        }
    }

    // MARK: 窗口

    override func loadWindow() {
        guard window == nil else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = action == .create ? "新建智能文件夹" : "编辑智能文件夹"
        // N07 步骤 2：与旧的模态窗 / FFTagRemovalSheet 统一视觉口径 —— 透明标题栏 +
        // 12pt 连续曲率实体背景。此前 contentView 是裸 NSView，同一应用里智能文件夹编辑器
        // 与其它 sheet 的圆角/底色不一致。
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor.windowBackgroundColor
        window.setAccessibilityTitle(window.title)
        window.delegate = self
        self.window = window
        buildContent(in: window)
        window.center()
        scheduleHitCount()
    }

    private func buildContent(in window: NSWindow) {
        let subtitle = NSTextField(wrappingLabelWithString:
            "条件之间为「且」；类型/扩展名之间为「或」。保存后写入 Finder 智能文件夹（.savedSearch）。")
        subtitle.font = FFDesign.Text.sm
        subtitle.textColor = .secondaryLabelColor

        configureField(nameField, accessibility: "智能文件夹名称",
                       placeholder: "例如：月度报表")
        configureField(nameContainsField, accessibility: "名称包含",
                       placeholder: "文件名包含…（留空 = 不限）")
        configureField(extensionsField, accessibility: "类型或扩展名",
                       placeholder: "png, jpg（逗号分隔，留空 = 不限）")
        configureField(minSizeField, accessibility: "最小大小（字节）",
                       placeholder: "字节", width: 120)
        configureField(maxSizeField, accessibility: "最大大小（字节）",
                       placeholder: "字节", width: 120)

        unlimitedCheck.font = FFDesign.Text.caption
        unlimitedCheck.state = draft.isDateUnlimited ? .on : .off
        unlimitedCheck.target = self
        unlimitedCheck.action = #selector(unlimitedChanged)
        unlimitedCheck.setAccessibilityLabel("修改日期不限")

        for picker in [afterPicker, beforePicker] {
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .yearMonthDay
            picker.isEnabled = !draft.isDateUnlimited
            picker.target = self
            picker.action = #selector(datePickerChanged)
        }
        afterPicker.dateValue = draft.modifiedAfter ?? Date()
        beforePicker.dateValue = draft.modifiedBefore ?? Date()

        selectTagsButton.bezelStyle = .rounded
        selectTagsButton.controlSize = .small
        selectTagsButton.target = self
        selectTagsButton.action = #selector(selectTagsTapped(_:))
        selectTagsButton.setAccessibilityLabel("选择标签条件")
        tagSummaryLabel.font = FFDesign.Text.caption
        tagSummaryLabel.textColor = .secondaryLabelColor
        tagSummaryLabel.lineBreakMode = .byTruncatingTail
        tagSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let grid = NSGridView(views: [
            formRow("名称", nameField),
            formRow("名称包含", nameContainsField),
            formRow("类型/扩展名", extensionsField),
            formRow("最小大小", minSizeField),
            formRow("最大大小", maxSizeField),
            formRow("修改日期", dateRow()),
            formRow("标签", tagRow()),
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading

        hitCountLabel.font = FFDesign.Text.caption
        hitCountLabel.textColor = .secondaryLabelColor
        hitCountLabel.lineBreakMode = .byTruncatingTail

        messageLabel.font = FFDesign.Text.caption
        messageLabel.textColor = .systemOrange
        messageLabel.maximumNumberOfLines = 0
        messageLabel.isHidden = true

        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        saveButton.title = action.title
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(saveTapped)
        let actions = NSStackView(views: [cancelButton, saveButton])
        actions.orientation = .horizontal
        actions.spacing = 8
        actions.alignment = .centerY

        let stack = NSStackView(views: [subtitle, grid, hitCountLabel, messageLabel, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentStack = stack

        // N07 步骤 2：内容容器换成 FFDynamicBackgroundView（12pt 连续曲率 + 动态窗口底色），
        // 与旧的模态窗 / FFTagRemovalSheet 同源。stack 上边距额外让出透明标题栏高度。
        let content = FFDynamicBackgroundView()
        content.fillCornerRadius = FFDesignTokens.Modal.cornerRadius
        content.addSubview(stack)
        window.contentView = content
        // 透明标题栏 + fullSizeContentView 时 contentView 覆盖整个窗口，
        // 内容需自行让出标题栏高度（28pt 为 macOS 标准 titlebar 高度）。
        let titlebarInset = Self.titlebarInset
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20 + titlebarInset),
            stack.widthAnchor.constraint(equalToConstant: 512),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hitCountLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        // 两段式测量：先撑高量出内容高度，再收口到实际高度。
        window.setContentSize(NSSize(width: 560, height: 2000))
        content.layoutSubtreeIfNeeded()
        let height = stack.fittingSize.height + 40 + titlebarInset
        window.setContentSize(NSSize(width: 560, height: max(320, height)))
        content.layoutSubtreeIfNeeded()

        updateTagSummary()
        applyHitCount(hitCountState)
        syncFieldsFromDraft()
    }

    /// 把草稿回填到控件（打开编辑器时调用；之后由控件 → 草稿单向同步）。
    private func syncFieldsFromDraft() {
        nameField.stringValue = draft.name
        nameContainsField.stringValue = draft.nameContains
        extensionsField.stringValue = draft.extensionsText
        minSizeField.stringValue = draft.minSizeText
        maxSizeField.stringValue = draft.maxSizeText
        unlimitedCheck.state = draft.isDateUnlimited ? .on : .off
        afterPicker.isEnabled = !draft.isDateUnlimited
        beforePicker.isEnabled = !draft.isDateUnlimited
        if let after = draft.modifiedAfter { afterPicker.dateValue = after }
        if let before = draft.modifiedBefore { beforePicker.dateValue = before }
    }

    private func configureField(_ field: NSTextField, accessibility: String,
                                placeholder: String, width: CGFloat = 340) {
        field.delegate = self
        field.placeholderString = placeholder
        field.setAccessibilityLabel(accessibility)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func formRow(_ title: String, _ control: NSView) -> [NSView] {
        let label = NSTextField(labelWithString: title)
        label.font = FFDesign.Text.caption
        label.textColor = .secondaryLabelColor
        label.alignment = .right
        label.setContentHuggingPriority(.required, for: .horizontal)
        return [label, control]
    }

    private func dateRow() -> NSView {
        let separator = NSTextField(labelWithString: "至")
        separator.font = FFDesign.Text.caption
        separator.textColor = .secondaryLabelColor
        let row = NSStackView(views: [unlimitedCheck, afterPicker, separator, beforePicker])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        afterPicker.widthAnchor.constraint(equalToConstant: 140).isActive = true
        beforePicker.widthAnchor.constraint(equalToConstant: 140).isActive = true
        return row
    }

    private func tagRow() -> NSView {
        let row = NSStackView(views: [selectTagsButton, tagSummaryLabel])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        return row
    }

    // MARK: 交互

    func controlTextDidChange(_ notification: Notification) {
        readFields()
    }

    private func readFields() {
        isSyncingDraft = true
        draft.name = nameField.stringValue
        draft.nameContains = nameContainsField.stringValue
        draft.extensionsText = extensionsField.stringValue
        draft.minSizeText = minSizeField.stringValue
        draft.maxSizeText = maxSizeField.stringValue
        isSyncingDraft = false
        draftDidChange()
    }

    @objc private func unlimitedChanged() {
        let unlimited = unlimitedCheck.state == .on
        isSyncingDraft = true
        draft.isDateUnlimited = unlimited
        if !unlimited {
            // 打开日期条件时给一个可编辑的默认区间（最近 30 天）。
            if draft.modifiedAfter == nil {
                draft.modifiedAfter = Calendar.current.date(byAdding: .day, value: -30, to: Date())
            }
            if draft.modifiedBefore == nil {
                draft.modifiedBefore = Date()
            }
        }
        isSyncingDraft = false
        afterPicker.isEnabled = !unlimited
        beforePicker.isEnabled = !unlimited
        if let after = draft.modifiedAfter { afterPicker.dateValue = after }
        if let before = draft.modifiedBefore { beforePicker.dateValue = before }
        draftDidChange()
    }

    @objc private func datePickerChanged() {
        isSyncingDraft = true
        draft.modifiedAfter = afterPicker.dateValue
        draft.modifiedBefore = beforePicker.dateValue
        isSyncingDraft = false
        draftDidChange()
    }

    @objc private func selectTagsTapped(_ sender: NSButton) {
        tagPopover?.close()
        let names = availableTags()
        let picker = FFSmartFolderTagPickerViewController(
            names: names, selected: Set(draft.tags)
        ) { [weak self] selection in
            guard let self else { return }
            // 标签库里已不存在的旧标签（外部改过 TagLibrary）在弹层里没有复选框，
            // 但不能因为用户勾了别的标签就被静默丢掉。
            let orphaned = selection.subtracting(names).sorted()
            self.draft.tags = names.filter { selection.contains($0) } + orphaned
        }
        // W4B-2：无箭角液态玻璃浮层（16pt 连续圆角 + 6pt 间隙）。
        tagPopover?.dismiss()
        let size = picker.preferredContentSize
        let panel = FFGlassPopoverPanel(content: AnyView(FFAppKitViewBox(view: picker.view)), size: size)
        // P0-6：`picker` 是局部控制器，复选框 target 不持有它；弹层显示期间由面板强引用，
        // 关闭时（onDismiss / dismiss / close）自动清空，避免勾选回调悬空。
        panel.retainContentController(picker)
        let anchorRect = sender.convert(sender.bounds, to: nil)
        let screenRect = sender.window?.convertToScreen(anchorRect) ?? anchorRect
        panel.onDismiss = { [weak self] in self?.tagPopover = nil }
        panel.show(anchoredTo: screenRect,
                   side: .above,
                   gap: FFGlassPopoverGeometry.gap(overDock: false))
        tagPopover = panel
    }

    @objc private func saveTapped() {
        _ = save()
    }

    @objc private func cancelTapped() {
        endSheet()
    }

    /// 窗口标题栏的关闭按钮：必须走 `endSheet`，直接 close 会留下无效 sheet 会话。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let parent = sheetParent, parent.attachedSheet === sender {
            endSheet()
            return false
        }
        return true
    }

    /// sheet 会话结束（包括宿主窗口先关闭）：通知发起方释放编辑器。
    func windowDidEndSheet(_ notification: Notification) {
        sheetParent = nil
        finishPresentation()
    }

    func windowWillClose(_ notification: Notification) {
        sheetParent = nil
        finishPresentation()
    }

    private func endSheet() {
        if let window, let parent = sheetParent, parent.attachedSheet === window {
            parent.endSheet(window)
        } else if let window, window.isVisible {
            window.close()
        }
        sheetParent = nil
        finishPresentation()
    }

    /// 结束回调恰好一次；异步执行，避免在编辑器自己的调用栈里释放最后一个强引用。
    private func finishPresentation() {
        guard !hasFinishedPresentation else { return }
        hasFinishedPresentation = true
        removeParentCloseObserver()
        let handler = onDismiss
        onDismiss = nil
        guard let handler else { return }
        DispatchQueue.main.async(execute: handler)
    }

    private func removeParentCloseObserver() {
        if let parentCloseObserver {
            NotificationCenter.default.removeObserver(parentCloseObserver)
        }
        parentCloseObserver = nil
    }

    // MARK: 状态刷新

    private func draftDidChange() {
        guard isWindowLoaded else { return }
        updateTagSummary()
        updateValidationLabel()
        scheduleHitCount()
    }

    private func scheduleHitCount() {
        // 非法大小不能按「该边界不存在」统计：与保存校验保持同一口径。
        if let issue = draft.hitCountIssue() {
            hitCountModel.cancel()
            applyHitCount(.unavailable(issue))
            return
        }
        hitCountModel.update(criteria: draft.criteria)
    }

    private func applyHitCount(_ state: SmartFolderHitCountState) {
        hitCountState = state
        guard isWindowLoaded else { return }
        hitCountLabel.stringValue = state.displayText
        switch state {
        case .unavailable:
            hitCountLabel.textColor = .systemOrange
        default:
            hitCountLabel.textColor = .secondaryLabelColor
        }
    }

    private func updateTagSummary() {
        tagSummaryLabel.stringValue = draft.tags.isEmpty
            ? "未选择" : draft.tags.joined(separator: "、")
    }

    private func updateValidationLabel() {
        guard isWindowLoaded else { return }
        guard hasAttemptedSave, let message = draft.validationMessage() else {
            messageLabel.stringValue = ""
            messageLabel.isHidden = true
            resizeWindowToFitContent()
            return
        }
        messageLabel.stringValue = message
        messageLabel.isHidden = false
        resizeWindowToFitContent()
    }

    private func showValidation(_ message: String) {
        hasAttemptedSave = true
        guard isWindowLoaded else { return }
        messageLabel.stringValue = message
        messageLabel.isHidden = false
        resizeWindowToFitContent()
    }

    /// 按内容实际高度重设窗口（保持顶边不动）。
    /// 初始高度是在校验消息隐藏时测得的；显示消息后必须重新测量，否则文本被裁切。
    private func resizeWindowToFitContent() {
        guard let window, let stack = contentStack, let contentView = window.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let height = min(900, max(320, stack.fittingSize.height + 40 + Self.titlebarInset))
        let current = contentView.frame.height
        guard abs(height - current) > 0.5 else { return }
        var frame = window.frame
        frame.origin.y += current - height
        frame.size.height += height - current
        window.setFrame(frame, display: true)
    }
}

// MARK: - 标签多选 popover

/// 标签库多选（AND 语义由 `SmartFolderCriteria` 保证）。
private final class FFSmartFolderTagPickerViewController: NSViewController {
    private let names: [String]
    private var selection: Set<String>
    private let onChange: (Set<String>) -> Void

    init(names: [String], selected: Set<String>, onChange: @escaping (Set<String>) -> Void) {
        self.names = names
        self.selection = selected
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 260, height: 220)
    }

    required init?(coder: NSCoder) {
        fatalError("FFSmartFolderTagPickerViewController 不支持从 XIB/Storyboard 加载")
    }

    override func loadView() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        if names.isEmpty {
            let empty = NSTextField(labelWithString: "标签库为空，先在侧栏创建标签。")
            empty.font = FFDesign.Text.sm
            empty.textColor = .secondaryLabelColor
            stack.addArrangedSubview(empty)
        } else {
            for (index, name) in names.enumerated() {
                let button = NSButton(checkboxWithTitle: name, target: self,
                                      action: #selector(toggle(_:)))
                button.font = FFDesign.Text.caption
                button.state = selection.contains(name) ? .on : .off
                button.tag = index
                stack.addArrangedSubview(button)
            }
        }

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        // P6：翻转容器——标签数不足一屏时会沉到弹窗底部。
        let flippedHost = FFFlippedDocumentView()
        flippedHost.translatesAutoresizingMaskIntoConstraints = false
        flippedHost.addSubview(stack)
        scroll.documentView = flippedHost

        let container = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            flippedHost.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            flippedHost.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            flippedHost.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            flippedHost.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: flippedHost.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: flippedHost.trailingAnchor),
            stack.topAnchor.constraint(equalTo: flippedHost.topAnchor),
            stack.bottomAnchor.constraint(equalTo: flippedHost.bottomAnchor),
        ])
        view = container
    }

    @objc private func toggle(_ sender: NSButton) {
        guard names.indices.contains(sender.tag) else { return }
        let name = names[sender.tag]
        if sender.state == .on {
            selection.insert(name)
        } else {
            selection.remove(name)
        }
        onChange(selection)
    }
}
