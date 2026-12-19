import SwiftUI
import AppKit

/// M7（2026-11-26）· BLAKE3 查重工作台卡片的 SwiftUI 版本。
///
/// 复用 `FFDedupCardModel`（保留守卫、策略、可释放字节全部在模型里），
/// 只换渲染层。扫描与落盘回收仍由 `DuplicateScanBridge` 与宿主完成。
///
/// R08a（2026-12-03，Plan 05）· 方案 7D（宽卡主从双栏）/ 7C（窄卡单列）。
///
/// 用户硬诉求是「必须能实时预览重复文件」：旧实现只有一串等宽路径，删之前根本看不清
/// 两组文件到底是不是同一张图。现在左列是带缩略图的重复组，右侧是常驻大预览舞台。
struct FFDedupTrashBatch {
    var moves: [(original: URL, trash: URL)] = []
    var removed: Set<String> = []
    var failures: [String] = []

    static func run(_ paths: [String], move: (URL) throws -> URL? = { source in
        var destination: NSURL?
        try FileManager.default.trashItem(at: source, resultingItemURL: &destination)
        return destination as URL?
    }) -> Self {
        var batch = Self()
        for path in paths {
            let source = URL(fileURLWithPath: path)
            do {
                let trash = try move(source)
                batch.removed.insert(path)
                if let trash { batch.moves.append((source, trash)) }
                else { batch.failures.append("\(path)：已移入废纸篓，请手动还原") }
            } catch { batch.failures.append("\(path)：\(error.localizedDescription)") }
        }
        return batch
    }

    func restore() -> [String] {
        moves.compactMap { item in
            do {
                try FileManager.default.moveItem(at: item.trash, to: item.original)
                return nil
            } catch { return "\(item.original.path)：\(error.localizedDescription)" }
        }
    }
}

struct FFDedupCardSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 宿主注入：扫一次并回调分组（真机走 BLAKE3 后端，测试可注入假数据）。
    var initialScope = ""
    var onScanPath: ((String, @escaping ([FFDedupGroupModel], String?) -> Void) -> Void)?
    var onTrash: (([String]) -> (Set<String>, [String]))?
    @State private var scanRoot: String?
    @State private var scanError: String?
    @State private var scanID = UUID()
    /// R08a：空格大预览出口（宿主转发到 QuickLook 预览卡；nil 时按钮仍可点但无副作用）。
    var onQuickLook: ((String) -> Void)?
    /// Wave 1：窗口级底坞的单向载荷通道（由卡片宿主注入，卡片只写不读）。
    var dockBox: FFDockPayloadBox?

    @State private var groups: [FFDedupGroupModel] = []
    @State private var strategy: FFDedupStrategy = .keepNewest
    @State private var rejection: String?
    @State private var isScanning = false
    @State private var selectedGroupID: String?
    @State private var didAutoScan = false
    @ObservedObject private var thumbnails = FFDedupThumbnailLoader.shared

    /// R09（2026-12-07，Plan 05 收口轮）：卡片首次出现时自动扫一次 scope。
    ///
    /// 缺陷现场：`.duplicateScan` 工具卡挂上后 `groups` 恒为空，界面停在
    /// 「还没有扫描结果 / 点『重扫』」——用户打开查重卡看到的第一眼是一块死空白，
    /// 必须先自己找到右上角那枚小胶囊才有内容。而 R08a 的硬诉求是
    /// 「必须能实时预览重复文件」：没有分组的预览舞台等于不存在。
    ///
    /// 只扫一次（`didAutoScan` 守卫）；scope 合法性仍由宿主的 `dedupScanRoot` 把关
    /// （空串 / 根目录一律拒绝），所以自动扫描不会把整块磁盘拖进 BLAKE3。
    static let autoScanOnAppear = true

    /// 方案 7D / 7C 的切换阈值：520pt 以下单列。
    static let twoColumnMinWidth: CGFloat = 520

    /// Wave 1：把「勾选了多少副本 / 能释放多少 / 能不能执行」上报给窗口级底坞。
    ///
    /// 卡内不再有任何私有底栏 —— 这条载荷是卡片与底坞之间**唯一**的连接方式。
    private var dedupPayload: FFDockPayload {
        var out = FFDockPayload()
        out.markedCount = model.markedForTrashPaths.count
        out.reclaimableText = FFDedupCardModel.byteText(model.reclaimBytes)
        out.canTrashMarked = !isScanning && model.canTrashMarked
        return out
    }

    /// B17（Plan 08 · M4 · P0 事故）：**只读**地包一层，绝不再 apply(strategy:)。
    ///
    /// 旧实现每次 SwiftUI `body` 求值都新建一个 `FFDedupCardModel` 并立刻 `apply(strategy:)`，
    /// 于是用户手动点某条副本的「保留 / 删除」在下一帧就被策略覆盖回去 —— 真机上表现为
    /// 「点了没反应」（其实点了、立刻又被抹掉）。
    /// 现在策略只在扫描完成与用户确认切换策略时写回。
    private var model: FFDedupCardModel { FFDedupCardModel(groups: groups) }

    /// Wave 2 · W2-A3：把底坞「移入废纸篓」接到**卡片自己**的清理逻辑上。
    ///
    /// 为什么必须由卡注册闭包：勾选集合住在 SwiftUI 的 `@State groups` 里，
    /// 控制器拿不到它。让控制器自己拼路径数组（Wave 1 的 `trashMarkedCopies([])`）
    /// 等于永远删 0 个文件，而按钮看起来是亮的 —— 最坏的一种假动作。
    private func installDockActions() {
        guard let dockBox else { return }
        dockBox.onTrashMarked = { [self] in
            guard !isScanning else { return }
            let paths = model.markedForTrashPaths
            guard !paths.isEmpty, let onTrash else { return }
            let snapshot = groups
            let kept = groups.flatMap(\.copies).filter(\.isKept).map(\.path)
            FFGlassDialogHost.presentConfirm(
                title: "将 \(paths.count) 份副本移入废纸篓？",
                message: "保留：\n" + kept.joined(separator: "\n") + "\n可用 ⌘Z 还原，系统未返回位置时需从废纸篓手动还原。",
                confirmTitle: "移入废纸篓", isDestructive: true
            ) { confirmed in
                guard confirmed, snapshot == groups, !isScanning else { return }
                guard kept.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) else {
                    rejection = "保留项已变化，请重新扫描"
                    return
                }
                let (removed, issues) = onTrash(paths)
                groups = groups.compactMap { group in
                    var remaining = group
                    remaining.copies.removeAll { removed.contains($0.path) }
                    return remaining.copies.count > 1 ? remaining : nil
                }
                rejection = (["已移入废纸篓 \(removed.count) 项"] + issues).joined(separator: "\n")
            }
        }
    }

    private var selectedGroup: FFDedupGroupModel? {
        if let id = selectedGroupID, let hit = model.groups.first(where: { $0.id == id }) {
            return hit
        }
        return model.groups.first
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= Self.twoColumnMinWidth
            VStack(alignment: .leading, spacing: 0) {
                toolbar
                if let rejection {
                    ScrollView { Text(rejection).textSelection(.enabled).font(.caption) }.frame(maxHeight: 60)
                }
                if groups.isEmpty {
                    emptyState
                } else if wide {
                    HStack(alignment: .top, spacing: 10) {
                        groupColumn
                            .frame(width: 156)
                        previewStage
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    compactGroupList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Wave 1（SSOT 第 2 节·第 3 卡）：**卡内私有底坞已物理删除**。
            //
            // 旧实现这里是一条常驻 `FFCardGlassBottomDock`：0 勾选时它灰着占住整条卡底，
            // 且因为整块活在卡片圆角裁切层内，投影与折射被切平成硬直线。
            // 现在勾选状态实时上报给窗口级底坞（`FFDockPayload.markedCount`），
            // 0 勾选时底坞整体隐退、把空间还给重复组列表与预览舞台；
            // 勾选 >= 1 时窗口级底坞平滑浮现「待清理 N 项 · 可释放 X + 红色主胶囊」。
            .modifier(FFDockPayloadReporter(box: dockBox, payload: dedupPayload))
            // R09 收口轮：首帧自动扫一次（只一次），让 7D 的预览舞台立刻有真实分组。
            .onAppear {
                autoScanIfNeeded()
                installDockActions()
            }
        }
    }

    // MARK: - 顶部策略栏

    private var toolbar: some View {
        // Q01（2026-12-03）：卡头已是 42pt 单行并显示「重复文件扫描」，正文不再重复页头。
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(scanRoot ?? initialScope).lineLimit(1).truncationMode(.middle).help(scanRoot ?? initialScope)
                Spacer()
                Button("更换目录", action: chooseFolderAndScan).disabled(isScanning)
            }
            HStack(spacing: 8) {
                // L02（Plan 09 · M2）：三枚统计磁贴升级为与设置/插件中心同源的
                // 通透玻璃子卡（`FFCardGlassSubcard`），不再各自铺一层 `.regularMaterial` ——
                // 后者在卡面磨砂上会叠成一块「更厚的灰板」，三块并排读作三条补丁。
                FFCardGlassSubcard { FFMetricContent(value: "\(model.groupCount)", label: "重复组") }
                FFCardGlassSubcard { FFMetricContent(value: "\(model.totalTrashCount)", label: "待清理项") }
                FFCardGlassSubcard {
                    FFMetricContent(value: FFDedupCardModel.byteText(model.reclaimBytes), label: "可释放")
                }
            }
            HStack(spacing: 10) {
                FFCardGlassSegmentedControl(items: FFDedupStrategy.allCases,
                                            title: { $0.title },
                                            selection: Binding(get: { strategy }, set: changeStrategy))
                    .disabled(isScanning)
                if isScanning { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                Button {
                    rescan()
                } label: {
                    Text("重扫")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                .help("重新扫描一遍重复文件")
                .disabled(isScanning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - 宽卡：左组列 + 右预览舞台

    private var groupColumn: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(model.groups) { group in
                    groupRow(group)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.never)
    }

    private func groupRow(_ group: FFDedupGroupModel) -> some View {
        let selected = selectedGroup?.id == group.id
        let cover = group.copies.first?.path ?? ""
        return Button {
            selectedGroupID = group.id
        } label: {
            HStack(spacing: 8) {
                thumbnailView(path: cover, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.title)
                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("×\(group.copies.count) 份 · \(FFDedupCardModel.byteText(group.sizeBytes))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color(nsColor: accentStore.color).opacity(0.13) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(group.title)
    }

    @ViewBuilder
    private var previewStage: some View {
        if let group = selectedGroup {
            VStack(alignment: .leading, spacing: 8) {
                // 上半区：大尺寸预览（缩略图拿不到时回落系统文件图标）。
                ZStack {
                    RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    // S07（2026-12-04，Plan 06）：纯文本文件在右舞台直接给**等宽文本预览**
                    // （前 20 行），而不是把 QuickLook 那张白纸放大成一大块空白。
                    if let cover = group.copies.first?.path,
                       FFDedupThumbnailLoader.isTextLike(cover) {
                        let lines = FFDedupThumbnailLoader.textPreview(for: cover)
                        if lines.isEmpty {
                            // Wave 2 · W2-B2：图标走异步视图，主线程不再做同步 LaunchServices 查询。
                            FFAsyncIconView(path: cover, size: 96)
                                .padding(24)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                        HStack(alignment: .top, spacing: 8) {
                                            Text("\(index + 1)")
                                                .foregroundStyle(.tertiary)
                                                .frame(width: 20, alignment: .trailing)
                                            Text(line.isEmpty ? " " : line)
                                                .foregroundStyle(.primary)
                                            Spacer(minLength: 0)
                                        }
                                        .font(.system(size: 10.5, design: .monospaced))
                                    }
                                }
                                .padding(12)
                            }
                            .scrollIndicators(.never)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    } else if let cover = group.copies.first?.path,
                       let image = thumbnails.images[cover] ?? thumbnails.image(for: cover, size: 260) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(10)
                    } else {
                        // P1-15：缩略图未就绪时的静态占位 —— 空闲态绝不显示旋转菊花。
                        // 旧实现在这里挂 ProgressView，扫描早已结束但缩略图未命中/不支持预览时
                        // 会永远转圈，看起来像「一直在忙」。
                        Image(systemName: "doc")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.tertiary)
                    }
                    // 悬浮操作（不叠第二层玻璃：此处仅图标 + 半透圆形底）。
                    VStack {
                        Spacer()
                        HStack(spacing: 6) {
                            stageButton("eye", tooltip: "空格大预览") {
                                if let path = group.copies.first?.path { onQuickLook?(path) }
                            }
                            stageButton("folder", tooltip: "在访达中定位") {
                                if let path = group.copies.first?.path {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                    }
                }
                .frame(maxHeight: .infinity)
                // 下半区：该组全部副本的保留 / 清理切换（每组至少留 1 份的红线在模型里）。
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(group.copies) { copy in
                            copyRow(copy)
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 132)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            Color.clear
        }
    }

    /// 预览舞台上的轻量浮钮（半透圆形底，不挂 `.glassEffect` —— 卡内已有玻璃底坞）。
    private func stageButton(_ symbol: String, tooltip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    // MARK: - 窄卡：单列分组大图卡（方案 7C）

    private var compactGroupList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(model.groups) { group in
                    FFCardGlassSubcard {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                thumbnailView(path: group.copies.first?.path ?? "", size: 62)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(group.copies.count) 份 · \(FFDedupCardModel.byteText(group.sizeBytes))")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 6) {
                                        Button {
                                            if let path = group.copies.first?.path { onQuickLook?(path) }
                                        } label: {
                                            Text("预览")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .lineLimit(1)
                                                .fixedSize()
                                                .padding(.horizontal, 9)
                                                .frame(height: 20)
                                                .contentShape(Capsule(style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
                                        .help("空格大预览这一组")
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            ForEach(group.copies) { copy in
                                copyRow(copy)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 56)
        }
        .scrollIndicators(.never)
    }

    // MARK: - 共用零件

    /// 副本行（Plan 09.4 · P1-3 窄卡防撞车）。
    ///
    /// 缺陷现场（08-dedup 组真机）：窄卡下「路径 + 修改时间 + 保留/移入废纸篓胶囊」挤在
    /// 一行，路径被压到只剩 `/tmp/ff-r09…`，时间戳直接与胶囊贴死重叠。
    ///
    /// 现在用 `ViewThatFits` 两档自适应：
    ///   · 宽档：路径 / 时间戳 / 胶囊同一行（`Spacer(minLength: 8)` 保证 ≥ 8pt 净间距）；
    ///   · 窄档：路径独占第一行，时间戳与胶囊落到第二行（仍在 8pt 间距之内）。
    /// 两档都不隐藏信息，只重排；点击区域仍覆盖整行。
    private func copyRow(_ copy: FFDedupCopyModel) -> some View {
        ViewThatFits(in: .horizontal) {
            copyRowContent(copy, stacked: false)
            copyRowContent(copy, stacked: true)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func copyRowContent(_ copy: FFDedupCopyModel, stacked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button {
                toggle(groupID: copyGroupID(of: copy), copyID: copy.id)
            } label: {
                Image(systemName: copy.isKept ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(copy.isKept ? Color(nsColor: accentStore.color) : .secondary)
            }
            .buttonStyle(.plain)
            .help(copy.isKept ? "取消保留，清理时移入废纸篓" : "标记为保留，清理时跳过")
            .accessibilityLabel(copy.isKept ? "已保留" : "未保留")
            if stacked {
                VStack(alignment: .leading, spacing: 3) {
                    Text(copy.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 8) {
                        Text(copy.modifiedText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        stateChip(copy)
                    }
                }
                Spacer(minLength: 8)
            } else {
                Text(copy.path)
                    .font(.system(size: 10.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Text(copy.modifiedText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                stateChip(copy)
            }
        }
    }

    /// 保留 / 移入废纸篓 状态胶囊（两档共用同一外观，避免两处漂移）。
    private func stateChip(_ copy: FFDedupCopyModel) -> some View {
        Text(copy.isKept ? "保留" : "移入废纸篓")
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill((copy.isKept ? Color.secondary : Color.red).opacity(0.16)))
            .foregroundStyle(copy.isKept ? Color.secondary : Color.red)
            .fixedSize()
    }

    // S07（2026-12-04，Plan 06）测试钩子：组标题是否含「N 个相同」这类冗余前缀。
    // 判据直接读真实模型字段（不复制文案），任何前缀回流都会打红。
    static func groupTitle(for group: FFDedupGroupModel) -> String { group.title }
    static func titleHasDuplicatePrefix(_ title: String) -> Bool {
        title.contains("个相同")
    }

    @ViewBuilder
    private func thumbnailView(path: String, size: CGFloat) -> some View {
        let image = thumbnails.images[path] ?? thumbnails.image(for: path, size: size)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "doc")
                    .font(.system(size: size * 0.4, weight: .light))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    /// 副本 → 所属组 id（`copyRow` 只拿到副本，组信息从当前模型反查）。
    private func copyGroupID(of copy: FFDedupCopyModel) -> String {
        model.groups.first { $0.copies.contains(where: { $0.id == copy.id }) }?.id ?? ""
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text(isScanning ? "正在扫描…" : scanError != nil ? "扫描失败" : scanRoot == nil ? "尚未扫描" : "未发现重复文件")
                .font(.system(size: 13, weight: .semibold))
            // H06：去掉「BLAKE3 内容哈希分组」这类实现黑话，改成用户能读懂的一句话。
            Text(scanError ?? "每组至少保留一份。可更换目录或点重扫。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            if scanError != nil { Button("重试", action: rescan) }
            Button(action: chooseFolderAndScan) {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .semibold))
                    Text("选择文件夹并开始扫描")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 16)
                .frame(height: 32)
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
            .foregroundStyle(Color.primary)
            .disabled(isScanning)
            .help("选择要查重的文件夹并立即开始扫描")
            .accessibilityIdentifier("dedup.chooseFolderAndScan")
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func toggle(groupID: String, copyID: String) {
        guard !isScanning else { return }
        rejection = Self.toggleCopy(in: &groups, groupID: groupID, copyID: copyID)
    }

    /// 单次点击只编辑当前选择。重新应用策略会把其他组手工保留的副本重新标为待删除。
    static func toggleCopy(in groups: inout [FFDedupGroupModel], groupID: String, copyID: String) -> String? {
        let m = FFDedupCardModel(groups: groups)
        guard m.toggleCopy(groupID: groupID, copyID: copyID) else { return m.lastRejection }
        groups = m.groups
        return nil
    }

    /// 仅在用户请求重置结果时判断是否有手工修改，普通勾选不重算策略。
    static func confirmReset(groups: [FFDedupGroupModel], strategy: FFDedupStrategy,
                             action: String, perform: @escaping () -> Void) {
        let defaults = FFDedupCardModel(groups: groups)
        defaults.apply(strategy: strategy)
        guard defaults.groups != groups else { perform(); return }
        FFGlassDialogHost.presentConfirm(
            title: "\(action)会重置手动选择",
            message: "所有组将按策略重新选择保留项，手动保留的文件可能重新列入待清理。此操作不会直接删除文件。",
            confirmTitle: action
        ) { confirmed in
            if confirmed { perform() }
        }
    }

    private func changeStrategy(_ next: FFDedupStrategy) {
        guard next != strategy, !isScanning else { return }
        Self.confirmReset(groups: groups, strategy: strategy, action: "切换策略") {
            let updated = model
            updated.apply(strategy: next)
            groups = updated.groups
            strategy = next
            rejection = nil
        }
    }

    /// R09 收口轮：首帧自动扫一次（`didAutoScan` 守卫，重扫按钮不受影响）。
    ///
    /// 没有 `onScan`（单元测试里的裸视图 / 预览）时直接返回，不留下半截扫描态。
    private func autoScanIfNeeded() {
        guard Self.autoScanOnAppear, !didAutoScan, onScanPath != nil else { return }
        didAutoScan = true
        rescan()
    }

    /// P1-15：空态主按钮 —— 弹目录选择器，选定后按该目录扫描（取消则什么都不做）。
    private func chooseFolderAndScan() {
        guard !isScanning, onScanPath != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "开始扫描"
        panel.message = "选择要查重的文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Self.confirmReset(groups: groups, strategy: strategy, action: "更换目录") {
            startScan(path: url.path)
        }
    }

    /// 统一扫描入口：path == nil 用宿主绑定的当前 scope（重扫 / 首次自动扫描）；
    /// path != nil 用空态主按钮选择的新目录。
    private func startScan(path: String? = nil) {
        guard !isScanning, let onScanPath else { return }
        let root = path ?? scanRoot ?? initialScope
        let id = UUID()
        scanID = id
        scanRoot = root
        groups = []
        rejection = nil
        scanError = nil
        isScanning = true
        onScanPath(root) { scanned, error in
            guard scanID == id, isScanning else { return }
            isScanning = false
            scanError = error
            guard error == nil else { return }
            let m = FFDedupCardModel(groups: scanned)
            m.apply(strategy: strategy)
            groups = m.groups
        }
    }

    private func rescan() {
        guard !isScanning else { return }
        Self.confirmReset(groups: groups, strategy: strategy, action: "重新扫描") {
            startScan()
        }
    }
}

// MARK: - L02（Plan 09 · M2）· 统计磁贴内容

/// 磁贴里的「数值 + 标签」两行文本，交给 `FFCardGlassSubcard` 做材质与留白。
///
/// 与旧 `FFMetricBadge` 的差别只有两处：① 材质由外层子卡统一（不再自铺 `.regularMaterial`，
/// 避免在卡面磨砂上叠出第二层灰板）；② 数值统一走强调色 + 等宽数字，三块并排读数一致。
struct FFMetricContent: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    let value: String
    let label: String
    /// 可选显式色（保留给需要固定语义色的调用点）。nil = 跟随响应式强调色。
    var explicitTint: Color? = nil

    /// 属性初始化器里读不到实例属性，因此在 `body` 侧解析。
    private var resolvedTint: Color { explicitTint ?? Color(nsColor: accentStore.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(resolvedTint)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
