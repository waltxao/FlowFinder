import SwiftUI
import AppKit
import UniformTypeIdentifiers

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
    @State private var diff: FFSyncDiff?
    @State private var errorText: String?
    @State private var isComparing = false
    /// B19：比对代次（连点两次只认最后一次，旧结果不覆盖新结果）。
    @State private var compareGeneration = 0
    @State private var direction: SyncDirection = .bidirectional
    @State private var filter: DiffFilter = .onlyDiff

    /// 方案 8B / 8A 的切换阈值：540pt 以下单流。
    static let mirrorMinWidth: CGFloat = 540

    /// 显式 init：`@State` 是私有存储属性，memberwise 初始化器因此是私有的，
    /// 宿主与单测都拿不到带参版本 —— 必须自己给一个 internal 的。
    init(initialLeftPath: String = "", initialRightPath: String = "") {
        self.initialLeftPath = initialLeftPath
        self.initialRightPath = initialRightPath
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= Self.mirrorMinWidth
            VStack(alignment: .leading, spacing: 0) {
                header
                if let diff {
                    if wide { mirrorTable(diff) } else { singleFlow(diff) }
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottom) {
                FFCardGlassBottomDock {
                    VStack(alignment: .leading, spacing: 1) {
                        if let diff {
                            Text("\(direction.title) · \(filtered(diff).count) / \(diff.entries.count) 项")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        } else {
                            Text("选两个文件夹后点「比对」")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        Text(diff?.summary.summaryText ?? "比对只读：不修改、不移动任何文件")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } trailing: {
                    HStack(spacing: 6) {
                        FFCardGlassCircleButton(systemName: direction.arrowSymbol,
                                                tooltip: "当前方向：\(direction.title)",
                                                isActive: true) {
                            cycleDirection()
                        }
                        Button {
                            compare()
                        } label: {
                            Text(isComparing ? "比对中…" : "开始比对")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 13)
                                .frame(height: 26)
                                // B19（Plan 08 · M4）：禁用态不再「纯白字叠 45% 强调色」。
                                // 旧组合在浅色下实测对比度约 1.2:1，主按钮文字几乎看不见。
                                // 现在禁用态换浅灰底 + 次要文字（> 4.5:1），启用态才是强调色 + 纯白字。
                                .foregroundStyle(buttonDisabled ? Color.secondary : Color.white)
                                .background(Capsule(style: .continuous)
                                                .fill(buttonDisabled
                                                      ? Color.primary.opacity(0.08)
                                                      : Color(nsColor: FFAccent.current)))
                                .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(buttonDisabled)
                        .help("按当前方向与筛选做一次只读比对")
                    }
                }
            }
            // R09 收口轮：初值取自两侧面板的当前目录，首帧自动比对一次（只一次）。
            .onAppear { seedPathsIfNeeded() }
        }
    }

    /// 把宿主给的初值灌进两个槽，并在两侧都成立时自动比对一次。
    ///
    /// 只跑一次（`didAutoCompare` 守卫）——用户之后手工换目录、点「比对」都走原路径。
    private func seedPathsIfNeeded() {
        guard !didAutoCompare else { return }
        if leftPath.isEmpty, !initialLeftPath.isEmpty { leftPath = initialLeftPath }
        if rightPath.isEmpty, !initialRightPath.isEmpty { rightPath = initialRightPath }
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
                if isComparing { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            // Plan 09.4 · P1-4：窄卡（< 440pt）左右目录选择器改**上下双行**。
            //
            // 缺陷现场（06/08 组真机）：窄卡下两个 pathSlot 并排，路径被截成
            // `/tmp/ff-r09` 且紧贴「选择」钮；两槽共处一行时连方向箭头都被挤掉。
            // 现在用 ViewThatFits 两档：宽卡横向并排（含方向箭头），窄卡上下双行
            // （方向箭头移到右侧槽位标题旁，语义不丢），两槽之间补 8pt 间距。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    pathSlot(title: "左侧目录", path: $leftPath) { pick(isLeft: true) }
                    Image(systemName: direction.arrowSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(nsColor: FFAccent.current))
                    pathSlot(title: "右侧目录", path: $rightPath) { pick(isLeft: false) }
                }
                VStack(spacing: 8) {
                    pathSlot(title: "左侧目录", path: $leftPath) { pick(isLeft: true) }
                    HStack(spacing: 6) {
                        Image(systemName: direction.arrowSymbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(nsColor: FFAccent.current))
                            .rotationEffect(.degrees(90))
                        pathSlot(title: "右侧目录", path: $rightPath) { pick(isLeft: false) }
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
    private func pathSlot(title: String, path: Binding<String>, onPick: @escaping () -> Void) -> some View {
        FFCardGlassSubcard {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                // Plan 09.4 · P1-4：路径文本与「选择」钮之间补足 8pt 净间距
                // （旧 6pt 在等宽 10.5 字体下读作「粘在一起」）。
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("选择或拖入文件夹", text: path)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                    Button(action: onPick) {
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
                .foregroundStyle(.tertiary)
            Text("选左右两个文件夹后点「开始比对」，也可以把文件夹直接拖到上面的区域。")
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
            Text("比对只读：不修改、不移动任何文件。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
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
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("同步")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 64)
                Text(shortName(rightPath))
                    .font(.system(size: 10, weight: .semibold))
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
                                    .font(.system(size: 8.5))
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
                .font(.system(size: 9.5))
                .foregroundStyle(exists ? Color.secondary : Color.secondary.opacity(0.4))
            Text(exists ? entry.relativePath : "—")
                .font(.system(size: 10.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(exists ? Color.primary : Color.secondary.opacity(0.5))
            Spacer(minLength: 4)
            if let size {
                Text(FFDedupCardModel.byteText(size))
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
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
                            .font(.system(size: 9.5, weight: .medium))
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
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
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

    private func pick(isLeft: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if isLeft { leftPath = url.path } else { rightPath = url.path }
        diff = nil
        errorText = nil
    }

    /// B19（Plan 08 · M4 · P0）：比对必须下后台。
    ///
    /// 旧实现在主线程同步调 FFFolderSyncService.diff：大目录时会冻结整个 App
    /// 主线程（连 isComparing 的加载指示器都来不及渲染），读起来就是「点了卡死」。
    /// 现在派到 Task.detached(priority: .userInitiated)，完成后回 MainActor 更新；
    /// generation 做代次防重入（连点两次只认最后一次）。
    /// B19：主按钮是否处于「不可用」外观（缺目录或正在比对）。
    private var buttonDisabled: Bool {
        leftPath.isEmpty || rightPath.isEmpty || isComparing
    }

    private func compare() {
        let left = leftPath
        let right = rightPath
        guard !left.isEmpty, !right.isEmpty else { return }
        isComparing = true
        errorText = nil
        compareGeneration &+= 1
        let generation = compareGeneration
        Task.detached(priority: .userInitiated) {
            let result: Result<FFSyncDiff, Error>
            do {
                result = .success(try FFFolderSyncService.diff(left: left, right: right))
            } catch {
                result = .failure(error)
            }
            await MainActor.run {
                guard generation == compareGeneration else { return }
                switch result {
                case .success(let value):
                    diff = value
                    errorText = nil
                case .failure(let error):
                    diff = nil
                    errorText = "比对失败：\(error.localizedDescription)"
                }
                isComparing = false
            }
        }
    }
}
