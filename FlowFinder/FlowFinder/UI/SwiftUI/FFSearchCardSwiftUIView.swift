import SwiftUI
import AppKit

/// Q03（2026-12-03 用户裁定·特殊卡片搜索重构）：升格态独立搜索卡片。
///
/// 为什么要有这张卡：旧 `SearchPanelController` 是一个居中模态大浮层，点开就把整个
/// 窗口遮住、结果与目录脱节、也没法一边看目录一边筛。用户裁定改成「卡片」——
/// 它和目录卡并排站在卡片流里，能拖文件出去、能被关掉、能记住范围。
///
/// 三个入口最终都汇到这里（顶栏展开后升格、底坞原地过滤后升格、起始页直达栏关键词），
/// 所以查询词与范围必须能从外部注入，不能只靠卡内输入框。

// MARK: - 范围

/// 搜索范围。
///
/// `allDisks` 走 Spotlight（整台 Mac，含未打开的分区）；具名目录走 Rust 侧的确定性遍历
/// （`SearchBridge`），这样「只在 AI 生图里找」是精确的、不会串到别处。
enum FFSearchCardScope: Equatable, Identifiable {
    case allDisks
    case folder(path: String, label: String)

    var id: String {
        switch self {
        case .allDisks: return "all"
        case .folder(let path, _): return "folder:" + path
        }
    }

    var label: String {
        switch self {
        case .allDisks: return "全盘（整台 Mac）"
        case .folder(_, let label): return label
        }
    }

    /// 具名目录的根路径；`nil` 表示走 Spotlight 全盘。
    var rootPath: String? {
        switch self {
        case .allDisks: return nil
        case .folder(let path, _): return path
        }
    }

    var symbolName: String {
        switch self {
        case .allDisks: return "externaldrive.connected.to.line.below"
        case .folder: return "folder"
        }
    }
}

// MARK: - 搜索流批处理缓冲

/// 后台结果缓冲：50ms 节流批量提交到主线程，避免每条命中都写 @Published items。
final class FFSearchResultBatchBuffer {
    static let flushInterval: TimeInterval = 0.05
    private let lock = NSLock()
    private var pending: [FFSearchItem] = []
    private var scheduled = false
    private var epoch = 0

    func beginEpoch() -> Int {
        lock.lock(); defer { lock.unlock() }
        epoch += 1
        pending.removeAll(keepingCapacity: true)
        scheduled = false
        return epoch
    }

    func enqueue(_ item: FFSearchItem, epoch: Int, flush: @escaping (Int, [FFSearchItem]) -> Void) {
        lock.lock()
        guard epoch == self.epoch else { lock.unlock(); return }
        pending.append(item)
        let shouldSchedule = !scheduled
        if shouldSchedule { scheduled = true }
        lock.unlock()
        guard shouldSchedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flushInterval) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.epoch == epoch else { self.lock.unlock(); return }
            let batch = self.pending
            self.pending.removeAll(keepingCapacity: true)
            self.scheduled = false
            self.lock.unlock()
            if !batch.isEmpty { flush(epoch, batch) }
        }
    }

    func drain(epoch: Int) -> [FFSearchItem] {
        lock.lock(); defer { lock.unlock() }
        guard epoch == self.epoch else { return [] }
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        scheduled = false
        return batch
    }
}

// MARK: - 模型

/// 搜索卡的状态机。
///
/// 结果分批追加而不是一次性回填：Rust 侧每命中一条就回调一次，若每条都刷新整表
/// 就是 O(n²)。这里沿用搜索面板验证过的「每 32 条刷一次 + 收尾强制刷」策略。
@MainActor
final class FFSearchCardModel: ObservableObject {

    @Published var query: String
    @Published private(set) var scope: FFSearchCardScope
    @Published var tagFilter: Tag?
    @Published private(set) var items: [FFSearchItem] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorText: String?
    @Published var selectedID: String?
    /// 激活的筛选片 id 集合。筛选片由插件注册，这里只记账。
    @Published var activeChipIDs: Set<String> = []

    private var generation = 0
    private var pendingBatch = 0
    private var hasAutoRun = false
    private let resultBuffer = FFSearchResultBatchBuffer()
    private var activeBufferEpoch = 0

    init(query: String = "", scope: FFSearchCardScope = .allDisks, tagFilter: Tag? = nil) {
        self.query = query
        self.scope = scope
        self.tagFilter = tagFilter
    }

    // MARK: 派生

    /// 生效中的筛选片（只认已激活且当前可用的）。
    var activeChips: [FFSearchFilterChip] {
        FFSearchExtensionRegistry.shared.filterChips.filter { chip in
            activeChipIDs.contains(chip.id) && chip.isAvailable()
        }
    }

    /// 经过插件筛选片过滤后的结果。
    var visibleItems: [FFSearchItem] {
        let chips = activeChips
        guard !chips.isEmpty else { return items }
        return items.filter { item in chips.allSatisfy { $0.matches(item) } }
    }

    var selectedItem: FFSearchItem? {
        guard let selectedID else { return nil }
        return items.first { $0.id == selectedID }
    }

    // MARK: 外部注入

    /// 换查询词与范围（升格入口会带着用户刚敲的词进来）。
    func apply(query newQuery: String, scope newScope: FFSearchCardScope, tagFilter newTag: Tag? = nil, runImmediately: Bool) {
        query = newQuery
        scope = newScope
        tagFilter = newTag
        if runImmediately { run() }
    }

    /// 清除当前标签筛选并重新执行搜索。
    func clearTagFilter() {
        guard tagFilter != nil else { return }
        tagFilter = nil
        run()
    }

    /// 只换范围（范围选择器点的）。有查询词或标签筛选就立刻重搜。
    func setScope(_ newScope: FFSearchCardScope) {
        guard newScope != scope else { return }
        scope = newScope
        if !trimmedQuery.isEmpty || tagFilter != nil { run() }
    }

    /// 首次出现在屏幕上时自动跑一次（升格时用户已经敲好词或点了侧栏标签，不该再让他按一次回车）。
    func runIfNeededOnAppear() {
        guard !hasAutoRun else { return }
        hasAutoRun = true
        guard !trimmedQuery.isEmpty || tagFilter != nil else { return }
        run()
    }

    // MARK: 执行

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func run() {
        let keyword = trimmedQuery
        let activeTag = tagFilter
        guard !keyword.isEmpty || activeTag != nil else {
            cancel()
            items = []
            selectedID = nil
            errorText = nil
            return
        }

        generation += 1
        let current = generation
        let epoch = resultBuffer.beginEpoch()
        activeBufferEpoch = epoch
        pendingBatch = 0
        items = []
        selectedID = nil
        errorText = nil
        isSearching = true

        if let activeTag {
            let rootPrefix = scope.rootPath.map { ($0 as NSString).standardizingPath }
            TagIndexStore.shared.collectPaths(forTagNamed: activeTag.name, includeSpotlight: true) { [weak self] paths in
                DispatchQueue.global(qos: .userInitiated).async {
                    let fm = FileManager.default
                    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey, .isPackageKey]
                    var matched: [FFSearchItem] = []
                    matched.reserveCapacity(paths.count)
                    for rawPath in paths {
                        let path = (rawPath as NSString).standardizingPath
                        if let rootPrefix {
                            let within = path == rootPrefix || path.hasPrefix(rootPrefix + "/")
                            guard within else { continue }
                        }
                        guard fm.fileExists(atPath: path) else { continue }
                        let name = (path as NSString).lastPathComponent
                        if !keyword.isEmpty && !name.localizedCaseInsensitiveContains(keyword) {
                            continue
                        }
                        let url = URL(fileURLWithPath: path)
                        let values = try? url.resourceValues(forKeys: keys)
                        let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
                        let size = isDir ? 0 : UInt64(max(0, values?.fileSize ?? 0))
                        let modified = Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
                        matched.append(FFSearchItem(path: path,
                                                    name: name,
                                                    size: size,
                                                    modified: modified,
                                                    isDirectory: isDir))
                    }
                    matched.sort { lhs, rhs in
                        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                        return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    }
                    DispatchQueue.main.async {
                        guard let self, self.generation == current else { return }
                        self.items = matched
                        self.isSearching = false
                        if self.selectedID == nil { self.selectedID = self.visibleItems.first?.id }
                    }
                }
            }
            return
        }

        if let root = scope.rootPath {
            SearchBridge.shared.search(path: root, query: keyword, resultHandler: { [weak self] result in
                guard let self else { return }
                let item = FFSearchItem(path: result.path,
                                        name: result.name,
                                        size: result.size,
                                        modified: result.modified,
                                        isDirectory: result.isDir)
                self.resultBuffer.enqueue(item, epoch: epoch) { [weak self] _, batch in
                    self?.applySearchBatch(batch, generation: current, epoch: epoch)
                }
            }, completion: { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.generation == current else { return }
                    let tail = self.resultBuffer.drain(epoch: epoch)
                    self.applySearchBatch(tail, generation: current, epoch: epoch)
                    self.pendingBatch = 0
                    self.isSearching = false
                    if let error { self.errorText = error.localizedDescription }
                    self.objectWillChange.send()
                    if self.selectedID == nil { self.selectedID = self.visibleItems.first?.id }
                }
            })
        } else {
            // 全盘走 Spotlight：Rust 侧遍历整台 Mac 会在权限目录上长时间阻塞，
            // 而系统索引本来就在，没必要重走一遍文件树。
            SpotlightBridge.shared.search(query: keyword,
                                          scopes: [NSMetadataQueryLocalComputerScope]) { [weak self] results in
                guard let self, self.generation == current else { return }
                self.items = results.map {
                    FFSearchItem(path: $0.path,
                                 name: $0.name,
                                 size: $0.size,
                                 modified: $0.modified,
                                 isDirectory: $0.isDir)
                }
                self.isSearching = false
                if self.selectedID == nil { self.selectedID = self.visibleItems.first?.id }
            }
        }
    }

    func cancel() {
        generation += 1
        _ = resultBuffer.beginEpoch()
        SearchBridge.shared.cancelSearch()
        SpotlightBridge.shared.cancel()
        isSearching = false
    }

    func toggleChip(_ id: String) {
        if activeChipIDs.contains(id) {
            activeChipIDs.remove(id)
        } else {
            activeChipIDs.insert(id)
        }
        if let selectedID, !visibleItems.contains(where: { $0.id == selectedID }) {
            self.selectedID = visibleItems.first?.id
        }
    }

    func select(id: String?) {
        selectedID = id
    }

    /// 上下键在结果列表里走一格。
    func moveSelection(by delta: Int) {
        let list = visibleItems
        guard !list.isEmpty else { return }
        guard let selectedID, let index = list.firstIndex(where: { $0.id == selectedID }) else {
            self.selectedID = list.first?.id
            return
        }
        let next = max(0, min(list.count - 1, index + delta))
        self.selectedID = list[next].id
    }

    // MARK: - 测试钩子（走真实批处理路径）

    func beginBatchIngestForTesting() {
        generation += 1
        activeBufferEpoch = resultBuffer.beginEpoch()
        items = []
        isSearching = true
    }

    func ingestResultForTesting(_ result: FFSearchResult) {
        let current = generation
        let epoch = activeBufferEpoch
        let item = FFSearchItem(path: result.path,
                                name: result.name,
                                size: result.size,
                                modified: result.modified,
                                isDirectory: result.isDir)
        resultBuffer.enqueue(item, epoch: epoch) { [weak self] _, batch in
            self?.applySearchBatch(batch, generation: current, epoch: epoch)
        }
    }

    private func applySearchBatch(_ batch: [FFSearchItem],
                                  generation: Int,
                                  epoch: Int) {
        guard !batch.isEmpty, generation == self.generation,
              epoch == activeBufferEpoch else { return }
        items.append(contentsOf: batch)
    }
}

// MARK: - 视图

/// 升格态独立搜索卡。
///
/// 版式按用户裁定的三段式：上方搜索行（查询 + 范围）、中部左结果右检视器、底部快捷键条。
/// 检视器宽度固定 248pt —— 它是「选中一条之后看细节」的位置，宽度跟着窗口变会让
/// 用户在拖窗口时不断重新适应。
struct FFSearchCardSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    @ObservedObject var model: FFSearchCardModel
    /// 可选范围（全盘 + 各已打开目录卡的具名项），由控制器的卡片流顺序生成。
    var scopeOptions: [FFSearchCardScope] = [.allDisks]
    /// 回车 / 双击：打开这一条（目录就进去，文件就预览）。
    var onOpen: (FFSearchItem) -> Void = { _ in }
    /// ⌘ 回车：在访达里显示。
    var onReveal: (FFSearchItem) -> Void = { _ in }
    /// 选择任意目录…
    var onPickFolder: () -> Void = {}
    /// R04：底坞「空格预览」出口（由控制器转发到 QuickLook 预览卡）。
    var onQuickLook: (FFSearchItem) -> Void = { _ in }
    /// Wave 1：窗口级底坞的单向载荷通道（由卡片宿主注入，卡片只写不读）。
    var dockBox: FFDockPayloadBox?

    /// Wave 1：把「选中了哪一条结果」上报给窗口级底坞（卡内不再画任何检视面板）。
    ///
    /// 旧实现这里有一个 `inspectorExpanded` 状态 + 两条卡内检视视图；现在选中即写载荷，
    /// 详情由窗口级底坞的态 3（纯实度语义卡面）承担。
    private var searchPayload: FFDockPayload {
        var out = FFDockPayload()
        if let item = model.selectedItem {
            // P2-2：必须带上搜索结果真实 size —— 旧实现走 FileEntry 默认 size = 0，
            // 底坞副标题于是恒显示「0 KB · APP」，与列表行（读 item.size，如 165.3 MB）不一致。
            let entry = FileEntry(path: item.path, name: item.name,
                                  isDirectory: item.isDirectory, size: item.size)
            out.selectedFiles = [entry]
            // Wave 2 · W2-B2：缩略图只取**缓存**（纯内存查表，微秒级）。
            // 载荷在每次选中变化时都会重建一次，这里若同步查 LaunchServices，
            // 在外置卷上连点结果行就能把主线程卡住。未命中就留空，
            // 由窗口级协调器（`fillSelectedThumbnails`）异步补齐。
            if let cached = ThumbnailManager.shared.cachedWorkspaceIcon(for: item.path,
                                                                          pointSize: FFUnifiedDockMetrics.thumbSize) {
                out.selectedThumbnails = [cached]
            }
            out.selectedThumbnailPaths = [item.path]
        }
        out.itemCount = model.items.count
        return out
    }
    /// R04（2026-12-03，Plan 05）· 方案 3A：全宽结果流 + 窗口级底坞。
    ///
    /// 旧实现把右侧固定 248pt 检视栏常驻，双栏/三栏下文件名被压到只能看半截；
    /// 4 条 `Divider()` 还把这个玻璃卡切成三块硬格子。现在结果列表吃满 100% 卡宽，
    /// 检视信息交给窗口级底坞（态 3 纯实度语义卡面）。
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchRow
            resultHeader
            resultList
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Wave 1（SSOT 第 2 节·第 2 卡）：**卡内私有 `.overlay(alignment: .bottom)` 底坞已删除**。
        //
        // 旧实现这里自己造了一条 44pt 玻璃检视底坞 + 一张展开检视大卡。它与目录卡底坞
        // 是同一件事的两份实现：位置、圆角、玻璃、命中区全各写一遍，且因为活在卡片裁切层内，
        // 投影被切平。现在搜索卡 100% 复用目录底坞能力（`FFDockCapability.search`），
        // 单/多选、纯实底详情、✦ AI 全部由窗口级底坞那一条链路承担。
        .modifier(FFDockPayloadReporter(box: dockBox, payload: searchPayload))
        .onAppear {
            dockBox?.searchSelectedPath = { [weak model] in model?.selectedItem?.path }
            model.runIfNeededOnAppear()
        }
        .onDisappear { model.cancel() }
    }





    // MARK: 搜索行

    /// R04：关键词输入 + 具名范围下拉合并进**同一枚**液态玻璃胶囊（旧实现是两个分开的框）。
    private var searchRow: some View {
        FFCardGlassSearchCapsule(placeholder: "输入关键词，回车搜索",
                                 text: $model.query,
                                 systemName: "magnifyingglass",
                                 fieldIdentifier: "searchcard-query-field",
                                 onSubmit: { model.run() }) {
            if model.isSearching {
                ProgressView().controlSize(.mini)
            }
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    model.run()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清空关键词")
            }
            scopeMenu
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var scopeMenu: some View {
        Menu {
            Button {
                model.setScope(.allDisks)
            } label: {
                Label("全盘（整台 Mac）", systemImage: "externaldrive.connected.to.line.below")
            }
            if !namedScopes.isEmpty {
                Divider()
                ForEach(namedScopes) { option in
                    Button {
                        model.setScope(option)
                    } label: {
                        Label(option.label, systemImage: "folder")
                    }
                }
            }
            Divider()
            Button {
                onPickFolder()
            } label: {
                Label("选择任意目录…", systemImage: "folder")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.scope.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                Text(model.scope.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous).fill(Color.primary.opacity(0.05))
            )
            .overlay(
                Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("选择搜索范围")
        .accessibilityIdentifier("searchcard-scope-menu")
    }

    private var namedScopes: [FFSearchCardScope] {
        scopeOptions.filter { $0 != .allDisks }
    }

    // MARK: 筛选片

    private var chipRowIsEmpty: Bool {
        FFSearchExtensionRegistry.shared.filterChips.isEmpty
    }

    /// S08 补（2026-12-04，Plan 06 M4 视觉自审）：筛选胶囊行与结果计数合成**一条结果头**。
    ///
    /// 旧实现把两枚筛选胶囊单独占一行（上下留白 9pt），结果计数却沉在底部底坞里，
    /// 两者分居卡的两端、谁也读不出「这是同一组结果状态」。现在左侧筛选胶囊、
    /// 右侧计数同处一行基线，读作一条「结果头」；底坞只负责选中项本身。
    /// 筛选胶囊为空（插件全关）时该行仍保留计数，不会塌掉。
    private var resultHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            if let tag = model.tagFilter {
                tagFilterPill(tag)
            }
            if !chipRowIsEmpty {
                // Plan 10A · T6：**禁止横向滚动条**（全仓铁笼第 11 项）。
                // 旧实现把筛选胶囊塞进 `ScrollView(.horizontal)`：卡窄时右侧那两枚
                // 直接被裁在视口外，滚动条又被 `.scrollIndicators(.never)` 藏起来，
                // 用户根本不知道「还有筛选可点」。现在交给 `ViewThatFits`：
                // 放得下就一行铺开，放不下就自动折成两行 —— 永远不留滚动条、永不裁字。
                ViewThatFits(in: .horizontal) {
                    chipRow
                    chipWrapRow
                }
            }
            Spacer(minLength: 4)
            if !model.items.isEmpty {
                Text(resultCountText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 9)
    }

    private func tagFilterPill(_ tag: Tag) -> some View {
        let dotColor = Self.tagDotColor(for: tag)
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(tag.name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Button {
                model.clearTagFilter()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("取消标签筛选")
        }
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(dotColor.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(dotColor.opacity(0.45), lineWidth: 0.5)
        )
        .fixedSize()
    }

    private static func tagDotColor(for tag: Tag) -> Color {
        switch tag.colorIndex {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .grey: return .gray
        case .none: return .secondary
        }
    }

    /// 单行排布（放得下时用）。
    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(FFSearchExtensionRegistry.shared.filterChips) { chip in
                chipButton(chip)
            }
        }
    }

    /// 折行排布（窄卡时用）：按行宽自动换行，绝不出现横向滚动条。
    private var chipWrapRow: some View {
        FFWrapLayout(spacing: 6) {
            ForEach(FFSearchExtensionRegistry.shared.filterChips) { chip in
                chipButton(chip)
            }
        }
    }

    private func chipButton(_ chip: FFSearchFilterChip) -> some View {
        let available = chip.isAvailable()
        let active = model.activeChipIDs.contains(chip.id)
        // S08 补（2026-12-04，Plan 06 M4 视觉自审）：禁用态**不再走 .disabled**。
        // SwiftUI 的 .disabled(true) 会在渲染层把整枚按钮再压暗一档，实测把
        // primary 0.62 的文字重新拉回 2.09:1（读数与改动前几乎一致）。
        // 这里改为「命中测试关掉 + 动作里再守一道」，禁用语义不变
        // （点击无效、tooltip 仍解释原因），但标签文字保持可读对比度。
        return Button {
            guard available else { return }
            model.toggleChip(chip.id)
        } label: {
            Text(chip.title)
                .font(.system(size: 10.5, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                // S08（2026-12-04，Plan 06）：未选中态必须**看得见**。
                // 旧值色底 0.05 + 边 0.10 + 文字 Color.primary：浅色卡面上合成后
                // 三重几乎同值，真机读作「白底白字」（证据图 05）。
                // 现在底 0.06、边 0.10 保持一致，但**文字降到 primary 0.75 且加粗到 .medium**，
                // 未选中胶囊的对比度从「读不出」提到 AA 以上；选中仍是强调色胶囊，语义不变。
                .background(
                    Capsule(style: .continuous)
                        .fill(active ? Color(nsColor: accentStore.color).opacity(0.16)
                                     : Color.primary.opacity(available ? 0.06 : 0.045))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(active ? Color(nsColor: accentStore.color).opacity(0.5)
                                              : Color.primary.opacity(available ? 0.10 : 0.075),
                                      lineWidth: 0.5)
                )
                // S08 补（2026-12-04，Plan 06 M4 视觉自审）：禁用态曾经是「secondary 文字
                // × 整枚按钮 0.55 透明度」双重衰减，浅色卡面实测对比度只有 1.99:1，
                // 两枚胶囊读成一团灰雾（真机 08 图放大判读）。现在禁用态**不再乘
                // 按钮级透明度**，只把文字降到 primary 0.62（浅色 ≈ #616161，对比度
                // 6:1 以上），胶囊底与描边各降一档以示不可用；语义仍是禁用，
                // 但标签文字始终满足正文可读性。
                .foregroundStyle(active ? AnyShapeStyle(Color(nsColor: accentStore.color))
                                        : AnyShapeStyle(Color.primary.opacity(available ? 0.78 : 0.62)))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(available)
        .accessibilityAddTraits(available ? [] : .isStaticText)
        .help(available ? chip.title : chip.unavailableHint)
    }

    // MARK: 结果列表

    private var resultList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.visibleItems) { item in
                    resultRow(item)
                }
            }
            .padding(.vertical, 4)
            // B18（Plan 08 · M4）：底部留出底坞高度 —— 旧实现最下方几行结果被
            // collapsedDock 盖住，看得到却点不到（真机 a8798f4a 铁证）。
            Spacer(minLength: 64)
        }
        .scrollIndicators(.never)
        // T00g（Plan 07）：搜索卡右侧禁掉传统滚动条。
        //
        // 真机 08 图右沿露出一条粗黑传统槽：SwiftUI 的 `ScrollView` 默认沿用系统
        // 「始终显示」滚动条偏好，而这张卡是整页玻璃面，一条实心槽会把边缘自带的
        // 折射与高光切成两半，读作「嵌了一个老式列表控件」。卡片内的滚动位置靠
        // 内容本身与轨道导航表达，不需要常驻指示器。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { emptyOverlay }
    }

    private func resultRow(_ item: FFSearchItem) -> some View {
        let selected = model.selectedID == item.id
        return HStack(spacing: 8) {
            // R04：搜索结果用系统真实文件图标（彩色图标在深色卡上比单色符号好认一个档）。
            // Wave 2 · W2-B2：改走异步视图 —— 搜索结果一次可能几十行，
            // 同步 `NSWorkspace.icon` 会在滚动时逐行阻塞主线程。
            FFAsyncIconView(path: item.path, size: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.parentDirectory)
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            ForEach(FFSearchExtensionRegistry.shared.activeBadges(for: item)) { badge in
                Text(badge.title)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
                    .foregroundStyle(.secondary)
            }
            Text(item.sizeText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            // R04：选中态改 8pt 连续曲率胶囊（与目录卡列表同一语言）。
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color(nsColor: accentStore.color).opacity(0.12) : Color.clear)
                .padding(.horizontal, 6)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onOpen(item) }
        .onTapGesture { model.select(id: item.id) }
        .onDrag { NSItemProvider(object: URL(fileURLWithPath: item.path) as NSURL) }
        .help(item.path)
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if model.visibleItems.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: model.tagFilter != nil ? "tag" : (model.query.isEmpty ? "magnifyingglass" : "questionmark.folder"))
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(emptyTitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(emptyHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
    }

    private var emptyTitle: String {
        if let errorText = model.errorText { return errorText }
        if model.isSearching { return "正在搜索…" }
        if let tag = model.tagFilter {
            return model.query.isEmpty ? "没有带「\(tag.name)」标签的文件" : "标签「\(tag.name)」下没有匹配的文件"
        }
        return model.query.isEmpty ? "输入关键词开始搜索" : "没有匹配的文件"
    }

    private var emptyHint: String {
        if model.tagFilter != nil {
            return "当前范围是「\(model.scope.label)」；可切换范围或点击上方标签胶囊取消筛选。"
        }
        if model.query.isEmpty {
            return "范围是「\(model.scope.label)」；换范围不用重新打开这张卡。"
        }
        if !model.activeChips.isEmpty {
            return "当前有筛选条件生效，取消筛选再看看。"
        }
        return "换一个关键词，或者把范围改成全盘。"
    }


    // MARK: 计数（R04：并入底坞左侧，不再单独占一条 36pt 快捷栏）

    private var resultCountText: String {
        let visible = model.visibleItems.count
        let total = model.items.count
        if model.activeChips.isEmpty { return "\(total) 项" }
        return "\(visible) / \(total) 项"
    }
}
