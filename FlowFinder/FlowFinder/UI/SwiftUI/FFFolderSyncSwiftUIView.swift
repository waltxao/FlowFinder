import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 把目录和读取代次作为一个整体传给后台。A → B → A 也不能复用第一次的清单。
struct FFSyncComparisonState {
    struct Request: Equatable {
        let left: String
        let right: String
        let generation: Int

        /// 路径不变时也可能换了挂载点或符号链接。只在后台查询目录身份。
        var directories: [DirectoryID]? {
            guard let lhs = DirectoryID(left), let rhs = DirectoryID(right), lhs != rhs else { return nil }
            return [lhs, rhs]
        }

        func compare() throws -> Plan {
            guard let ids = directories else { throw FFSyncError.ffiFailed("目录不可用或指向同一位置") }
            let diff = try FFFolderSyncService.diff(left: left, right: right)
            guard directories == ids else { throw FFSyncError.ffiFailed("目录已变化，请重新比对") }
            return Plan(request: self, directories: ids, diff: diff)
        }
    }

    struct DirectoryID: Equatable {
        let volume: UInt64
        let file: UInt64

        init?(_ path: String) {
            let resolved = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            guard let info = try? FileManager.default.attributesOfItem(atPath: resolved.path),
                  info[.type] as? FileAttributeType == .typeDirectory,
                  let device = info[.systemNumber] as? NSNumber,
                  let inode = info[.systemFileNumber] as? NSNumber else { return nil }
            volume = device.uint64Value
            file = inode.uint64Value
        }
    }

    struct Plan {
        let request: Request
        let directories: [DirectoryID]
        let diff: FFSyncDiff
        var rootsStillMatch: Bool { request.directories == directories }
    }

    private(set) var compareGeneration = 0
    private(set) var pending: Request?
    private(set) var plan: Plan?
    private(set) var isExecuting = false
    private(set) var needsComparison = false

    mutating func invalidate() {
        guard !isExecuting else { return }
        if pending != nil || plan != nil { needsComparison = true }
        compareGeneration &+= 1
        pending = nil
        plan = nil
    }

    mutating func begin(left: String, right: String) -> Request? {
        guard !isExecuting, pending == nil else { return nil }
        invalidate()
        needsComparison = false
        guard let roots = roots(left, right) else { return nil }
        pending = roots
        return roots
    }

    private func roots(_ left: String, _ right: String) -> Request? {
        guard left.hasPrefix("/"), right.hasPrefix("/") else { return nil }
        let lhs = URL(fileURLWithPath: left, isDirectory: true).standardizedFileURL.path
        let rhs = URL(fileURLWithPath: right, isDirectory: true).standardizedFileURL.path
        guard lhs != rhs else { return nil }
        return Request(left: lhs, right: rhs, generation: compareGeneration)
    }

    mutating func finish(_ request: Request, result: Plan?) {
        guard pending == request else { return }
        pending = nil
        isExecuting = false
        plan = result?.request == request ? result : nil
    }

    mutating func beginExecution(left: String, right: String) -> Plan? {
        guard let plan, plan.request == roots(left, right), pending == nil else { return nil }
        pending = plan.request
        isExecuting = true
        self.plan = nil
        return plan
    }
}

/// M6（2026-11-26）· 目录同步卡片的 SwiftUI 版本。
///
/// 复用 `FFFolderSyncService.diff(left:right:)`（Rust 侧算好的 diff 与摘要），
/// 只换渲染层。卡片自带视图树，不再抢文件容器。
///
/// R08b（2026-12-03，Plan 05）· 方案 8B（宽卡镜像对照）/ 8A（窄卡单流）。
///
/// 旧实现三个 `.borderedProminent` 蓝按钮 + `.textFieldStyle(.roundedBorder)` 灰框，
/// 卡里读作「三块系统塑料」。现在：方向切换走玻璃分段胶囊、左右目录是双槽玻璃子卡
/// （支持拖入）、差异靠胶囊筛选，宽卡三栏镜像对照，底部一枚玻璃底坞收口动作。
struct FFFolderSyncSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// R08b：同步方向（只影响预演文案与后续执行计划，比对本身是双向的）。
    enum SyncDirection: String, CaseIterable, Identifiable {
        case leftToRight, bidirectional, rightToLeft
        var id: String { rawValue }
        var title: String {
            switch self {
            case .leftToRight: return "左 → 右"
            case .bidirectional: return "双向"
            case .rightToLeft: return "右 → 左"
            }
        }
        var arrowSymbol: String {
            switch self {
            case .leftToRight: return "arrow.right"
            case .bidirectional: return "arrow.left.arrow.right"
            case .rightToLeft: return "arrow.left"
            }
        }
    }

    /// R08b：差异筛选。
    enum DiffFilter: String, CaseIterable, Identifiable {
        case onlyDiff, conflicts, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .onlyDiff: return "仅差异"
            case .conflicts: return "冲突"
            case .all: return "全部"
            }
        }
    }

    /// Wave 1：窗口级底坞的单向载荷通道（由卡片宿主注入，卡片只写不读）。
    var dockBox: FFDockPayloadBox?

    /// Wave 1：差异统计上报（无差异时 `shouldReveal` 返回 false，底坞自动隐退）。
    private var syncPayload: FFDockPayload {
        var out = FFDockPayload()
        guard let diff else { return out }
        let visible = filtered(diff)
        out.diffTotal = visible.count
        for entry in visible {
            switch entry.status {
            case .leftOnly, .rightOnly: out.addedCount += 1
            case .leftNewer, .rightNewer: out.overwrittenCount += 1
            case .sizeOrTypeMismatch: out.conflictCount += 1
            case .identical: break
            }
        }
        return out
    }

    /// R09（2026-12-07，Plan 05 收口轮）：卡片初值 —— 由宿主按「两侧面板当前目录」传入。
    ///
    /// 缺陷现场：`.folderSync` 卡挂上时左右槽恒为空串，正文停在「选两个文件夹后点『比对』」，
    /// 用户打开目录同步看到的是一张全空卡，得自己点两次「选择」再从 NSOpenPanel 里翻目录。
    /// 卡片种类里本来就带着 `leftURL` / `rightURL`（见 `FFWorkspaceCardKind.folderSync`），
    /// 只是这条信息没有传进视图层。
    var initialLeftPath: String = ""
    var initialRightPath: String = ""
    /// 两侧都有真实目录时，首帧自动比对一次（只一次），让 8B 镜像对照表直接有内容。
    static let autoCompareOnAppear = true

    @State private var leftPath: String = ""
    @State private var rightPath: String = ""
    @State private var didAutoCompare = false
    @State private var comparison = FFSyncComparisonState()
    private var diff: FFSyncDiff? { comparison.plan?.diff }
    @State private var errorText: String?
    private var isComparing: Bool { comparison.pending != nil }
    @State private var direction: SyncDirection = .bidirectional
    @State private var filter: DiffFilter = .onlyDiff

    /// 方案 8B / 8A 的切换阈值：540pt 以下单流。
    static let mirrorMinWidth: CGFloat = 540

    /// 显式 init：`@State` 是私有存储属性，memberwise 初始化器因此是私有的，
    /// 宿主与单测都拿不到带参版本 —— 必须自己给一个 internal 的。
    init(initialLeftPath: String = "",
         initialRightPath: String = "",
         dockBox: FFDockPayloadBox? = nil) {
        self.initialLeftPath = initialLeftPath
        self.initialRightPath = initialRightPath
        self.dockBox = dockBox
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= Self.mirrorMinWidth
            VStack(alignment: .leading, spacing: 0) {
                header.disabled(comparison.isExecuting)
                if let diff {
                    if wide { mirrorTable(diff) } else { singleFlow(diff) }
                } else if isComparing {
                    Text(comparison.isExecuting ? "正在同步…" : "正在比对…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Wave 1（SSOT 第 2 节·第 4 卡）：**卡内常驻 `FFCardGlassBottomDock` 已删除**。
            //
            // 旧实现把方向切换 + 比对按钮永久钉在卡底一条玻璃底坞里，与全局底坞双轨分裂；
            // 而且它活在卡片圆角裁切层内，玻璃折射与投影被切平成硬直线（0 差异时还灰着占底）。
            // 现在卡片专注双目录槽 / 方向分段 / 三栏镜像表，能力与差异统计上报给窗口级底坞：
            // 无差异时底坞整体隐退，检出差异才浮现「+N 新增 / ~M 覆盖 / !K 冲突 + 执行同步」。
            .modifier(FFDockPayloadReporter(box: dockBox, payload: syncPayload))
            .onAppear {
                seedPathsIfNeeded()
                installDockActions()
            }
        }
    }

    /// 把宿主给的初值灌进两个槽，并在两侧都成立时自动比对一次。
    ///
    /// 只跑一次（`didAutoCompare` 守卫）——用户之后手工换目录、点「比对」都走原路径。
    private func seedPathsIfNeeded() {
        guard !didAutoCompare else { return }
        if leftPath.isEmpty, !initialLeftPath.isEmpty { leftPath = initialLeftPath }
        // P0-5：左右两槽绝不默认填成同一个目录（那会让自动比对被守卫拦下、空态卡死）；
        // 右侧初值与左侧相同时留空，让用户明确选择另一个目录。
        if rightPath.isEmpty, !initialRightPath.isEmpty, initialRightPath != leftPath {
            rightPath = initialRightPath
        }
        guard Self.autoCompareOnAppear,
              !leftPath.isEmpty, !rightPath.isEmpty,
              leftPath != rightPath else { return }
        didAutoCompare = true
        compare()
    }

    // MARK: - 顶部：方向 + 双槽配对 + 筛选

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FFCardGlassSegmentedControl(items: SyncDirection.allCases,
                                            title: { $0.title },
                                            selection: $direction)
                // 仅在真正执行比对时显示转圈；空闲态（含 diff == nil 空态）绝不显示 ProgressView。
                if isComparing { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                startCompareButton
            }
            // P0-5：底坞在 diff == nil 时隐退，卡内必须有常驻、清晰可见的主操作按钮。
            // 缺目录 / 两槽相同 / 比对中：按钮置灰，并用一行短提示说明原因。
            if let hint = compareDisabledHint {
                Text(hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier("folderSync.compareHint")
            }
            // Plan 09.4 · P1-4：窄卡（< 440pt）左右目录选择器改**上下双行**。
            //
            // 缺陷现场（06/08 组真机）：窄卡下两个 pathSlot 并排，路径被截成
            // `/tmp/ff-r09` 且紧贴「选择」钮；两槽共处一行时连方向箭头都被挤掉。
            // 现在用 ViewThatFits 两档：宽卡横向并排（含方向箭头），窄卡上下双行
            // （方向箭头移到右侧槽位标题旁，语义不丢），两槽之间补 8pt 间距。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    pathSlot(title: "左侧目录", path: directoryBinding($leftPath))
                    Image(systemName: direction.arrowSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(nsColor: accentStore.color))
                    pathSlot(title: "右侧目录", path: directoryBinding($rightPath))
                }
                VStack(spacing: 8) {
                    pathSlot(title: "左侧目录", path: directoryBinding($leftPath))
                    HStack(spacing: 6) {
                        Image(systemName: direction.arrowSymbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(nsColor: accentStore.color))
                            .rotationEffect(.degrees(90))
                        pathSlot(title: "右侧目录", path: directoryBinding($rightPath))
                    }
                }
            }
            HStack(spacing: 6) {
                FFCardGlassSegmentedControl(items: DiffFilter.allCases,
                                            title: { $0.title },
                                            selection: $filter)
                Spacer(minLength: 8)
                if let diff {
                    HStack(spacing: 6) {
                        FFMetricBadge(value: "\(diff.summary.actionableCount)", label: "待处理")
                        FFMetricBadge(value: "\(diff.summary.identical)", label: "已一致")
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    /// 双槽目录配对卡：玻璃子卡 + 可拖入文件夹 + 「选择文件夹…」玻璃胶囊。
    /// 键入、粘贴、拖入和选择器共用同步失效入口，避免等下一次视图刷新才撤下旧计划。
    private func directoryBinding(_ path: Binding<String>) -> Binding<String> {
        Binding(get: { path.wrappedValue }, set: { value in
            guard !comparison.isExecuting, value != path.wrappedValue else { return }
            comparison.invalidate()
            errorText = nil
            path.wrappedValue = value
        })
    }

    private func pathSlot(title: String, path: Binding<String>) -> some View {
        FFCardGlassSubcard {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                // Plan 09.4 · P1-4：路径文本与「选择」钮之间补足 8pt 净间距
                // （旧 6pt 在等宽 10.5 字体下读作「粘在一起」）。
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("选择或拖入文件夹", text: path)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                    Button(action: { pick(path) }) {
                        Text("选择")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .frame(height: 20)
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                    .help("选择\(title)")
                }
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            acceptFolderDrop(providers, into: path)
        }
    }

    /// P0-5：常驻主操作按钮「开始比对」。点击直接走现有 compare()（后台比对 + 代次防重入）。
    private var startCompareButton: some View {
        Button(action: { compare() }) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                Text("开始比对")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .foregroundStyle(buttonDisabled ? Color.secondary : Color.primary)
        .disabled(buttonDisabled)
        .help(compareDisabledHint ?? "比较左右两个文件夹的差异（只读，不修改任何文件）")
        .accessibilityIdentifier("folderSync.startCompare")
    }

    /// 按钮置灰时的简短原因；可用时不显示提示。
    private var compareDisabledHint: String? {
        if leftPath.isEmpty || rightPath.isEmpty { return "请选择两个不同的文件夹后再开始比对" }
        if leftPath == rightPath { return "左右目录相同，请选择两个不同的文件夹" }
        if comparison.needsComparison { return "目录已变化，请重新比对" }
        return nil
    }

    private func cycleDirection() {
        let all = SyncDirection.allCases
        if let idx = all.firstIndex(of: direction) {
            direction = all[(idx + 1) % all.count]
        }
    }

    /// 只接受「文件夹」：拖进来一个文件不会悄悄把路径写成文件路径。
    private func acceptFolderDrop(_ providers: [NSItemProvider], into path: Binding<String>) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            }
            guard let dropped = url else { return }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dropped.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return }
            DispatchQueue.main.async {
                path.wrappedValue = dropped.path
            }
        }
        return true
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text("选左右两个文件夹后点「开始比对」，也可以把文件夹直接拖到上面的区域。")
                .font(.system(size: 12.5, weight: .medium))
                .multilineTextAlignment(.center)
            Text("比对只读：不修改、不移动任何文件。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: - 宽卡：左右镜像三栏对照表（方案 8B）

    private func mirrorTable(_ diff: FFSyncDiff) -> some View {
        let rows = filtered(diff)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(shortName(leftPath))
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("同步")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 64)
                Text(shortName(rightPath))
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(rows, id: \.relativePath) { entry in
                        HStack(spacing: 8) {
                            mirrorCell(entry, isLeft: true)
                            VStack(spacing: 0) {
                                Image(systemName: mirrorSymbol(entry))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(statusColor(entry.status))
                                Text(statusText(entry.status))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .frame(width: 64)
                            mirrorCell(entry, isLeft: false)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 2)
                    }
                }
                .padding(.bottom, 56)
            }
            .scrollIndicators(.never)
        }
    }

    @ViewBuilder
    private func mirrorCell(_ entry: FFSyncDiffEntry, isLeft: Bool) -> some View {
        let exists = isLeft ? entry.leftSize != nil : entry.rightSize != nil
        let size = isLeft ? entry.leftSize : entry.rightSize
        HStack(spacing: 5) {
            Image(systemName: exists ? "doc" : "minus")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(exists ? Color.secondary : Color.secondary.opacity(0.4))
            Text(exists ? entry.relativePath : "—")
                .font(.system(size: 10.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(exists ? Color.primary : Color.secondary.opacity(0.5))
            Spacer(minLength: 4)
            if let size {
                Text(FFDedupCardModel.byteText(size))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 窄卡：单流列表（方案 8A）

    private func singleFlow(_ diff: FFSyncDiff) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(filtered(diff), id: \.relativePath) { entry in
                    HStack(spacing: 8) {
                        Text(statusText(entry.status))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(statusColor(entry.status).opacity(0.18)))
                            .foregroundStyle(statusColor(entry.status))
                            .fixedSize()
                        Text(entry.relativePath)
                            .font(.system(size: 10.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        if let size = entry.leftSize ?? entry.rightSize {
                            Text(FFDedupCardModel.byteText(size))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
            .padding(.vertical, 4)
            .padding(.bottom, 56)
        }
        .scrollIndicators(.never)
    }

    // MARK: - 筛选与状态

    private func filtered(_ diff: FFSyncDiff) -> [FFSyncDiffEntry] {
        switch filter {
        case .all: return diff.entries
        case .onlyDiff: return diff.entries.filter { $0.status != .identical }
        case .conflicts:
            return diff.entries.filter {
                $0.status == .sizeOrTypeMismatch || $0.status == .leftNewer || $0.status == .rightNewer
            }
        }
    }

    private func mirrorSymbol(_ entry: FFSyncDiffEntry) -> String {
        switch entry.status {
        case .identical: return "equal"
        case .leftOnly, .leftNewer: return "arrow.right"
        case .rightOnly, .rightNewer: return "arrow.left"
        case .sizeOrTypeMismatch: return "exclamationmark.triangle"
        }
    }

    private func shortName(_ path: String) -> String {
        path.isEmpty ? "未选择" : (path as NSString).lastPathComponent
    }

    private func statusText(_ status: FFSyncStatus) -> String { status.displayName }

    private func statusColor(_ status: FFSyncStatus) -> Color {
        switch status {
        case .identical: return .secondary
        case .leftOnly, .leftNewer: return .blue
        case .rightOnly, .rightNewer: return .purple
        case .sizeOrTypeMismatch: return .orange
        }
    }

    private func pick(_ path: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path.wrappedValue = url.path
    }

    /// B19（Plan 08 · M4 · P0）：比对必须下后台。
    ///
    /// 旧实现在主线程同步调 FFFolderSyncService.diff：大目录时会冻结整个 App
    /// 主线程（连 isComparing 的加载指示器都来不及渲染），读起来就是「点了卡死」。
    /// 现在派到 Task.detached(priority: .userInitiated)，完成后回 MainActor 更新；
    /// generation 做代次防重入（连点两次只认最后一次）。
    /// B19：主按钮是否处于「不可用」外观（缺目录或正在比对）。
    private var buttonDisabled: Bool {
        leftPath.isEmpty || rightPath.isEmpty || leftPath == rightPath || isComparing
    }

    /// Wave 2 · W2-A3：把底坞的「预演 / 执行同步」接到卡片自己的真实动作上。
    ///
    /// 「预演」= 重新跑一次只读比对（拿最新目录状态刷新 +N/~M/!K 三个数）。
    /// 「执行同步」= 真的按当前方向写盘 —— Wave 1 这里是 `refreshWindowDock()`，
    /// 按下去界面刷一下、文件一个没动，属于最坏的假动作。
    private func installDockActions() {
        guard let dockBox else { return }
        dockBox.onSyncCompare = { compare() }
        dockBox.onSyncExecute = { executeSync() }
    }

    /// 按当前方向真正执行同步（后台线程写盘，主线程收尾）。
    private func executeSync() {
        guard let plan = comparison.beginExecution(left: leftPath, right: rightPath) else { return }
        errorText = nil
        let left = plan.request.left
        let right = plan.request.right
        let dir: FFFolderSyncService.SyncDirection = {
            switch direction {
            case .leftToRight: return .leftToRight
            case .rightToLeft: return .rightToLeft
            case .bidirectional: return .bidirectional
            }
        }()
        Task.detached(priority: .userInitiated) {
            guard plan.rootsStillMatch else {
                await MainActor.run {
                    comparison.finish(plan.request, result: nil)
                    errorText = "目录已变化或不可用，请重新比对"
                }
                return
            }
            let result = FFFolderSyncService.execute(plan.diff, left: left, right: right, direction: dir)
            // 写完之后必须重比对一次，否则底坞上的 +N/~M/!K 还是写盘前的旧数字。
            let refreshed = try? plan.request.compare()
            await MainActor.run {
                guard comparison.pending == plan.request else { return }
                comparison.finish(plan.request, result: refreshed)
                if result.failures.isEmpty {
                    errorText = result.applied > 0
                        ? nil
                        : "没有可执行的条目（跳过 \(result.skipped) 项）"
                } else {
                    let head = result.failures.prefix(3)
                        .map { "\($0.path)：\($0.message)" }
                        .joined(separator: "；")
                    errorText = "同步完成 \(result.applied) 项，失败 \(result.failures.count) 项 — \(head)"
                }
                if refreshed == nil {
                    errorText = "同步完成 \(result.applied) 项，失败 \(result.failures.count) 项。刷新失败，请重新比对。"
                }
            }
        }
    }

    private func compare() {
        guard !isComparing else { return }
        guard let request = comparison.begin(left: leftPath, right: rightPath) else {
            errorText = "请选择两个不同的文件夹，或输入完整路径"
            return
        }
        errorText = nil
        Task.detached(priority: .userInitiated) {
            let result = Result { try request.compare() }
            await MainActor.run {
                guard comparison.pending == request else { return }
                comparison.finish(request, result: try? result.get())
                switch result {
                case .success:
                    errorText = nil
                case .failure(let error):
                    let desc = error.localizedDescription
                    errorText = desc.contains("比对失败：") ? desc : "比对失败：\(desc)"
                }
            }
        }
    }
}
