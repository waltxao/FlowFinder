import SwiftUI
import AppKit
import Defaults

// Q02（2026-12-03）· 新建卡片起始页（`.newCard`）
//
// 旧的 `+` / ⌘T 直接复制当前目录开一张新标签：用户拿到的是一张「已经打开了某个
// 目录」的卡，却没有任何选择余地，连按几次就堆出一排一模一样的空壳。起始页把
// 「要打开什么」交还用户——路径直达栏、常用位置、最近访问、已启用工具入口都在
// 这一张卡里，选定目标后**整张卡就地替换**（`.folder` / `.search` / 工具卡），
// 不新增卡片，也不留空壳。

// MARK: - 最近访问（轻量持久化）

/// 最近打开过的目录（最多 8 条，最新的在前）。
///
/// 全仓原本没有目录级「最近访问」数据源（`recent` 只命中标签规则的运行记录），
/// 所以这里自带一份最小实现：只记路径字符串，读写都走 `Defaults`，不做 IO 探测。
enum FFRecentFolders {
    static let maxCount = 8

    static func load() -> [String] {
        Defaults[.recentFolders]
    }

    /// 记一条最近访问：去重后插到最前，超出 8 条截断，并剔除已不存在的目录。
    static func record(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var items = Defaults[.recentFolders].filter { $0 != trimmed }
        items.insert(trimmed, at: 0)
        Defaults[.recentFolders] = Array(items.prefix(maxCount))
    }
}

// MARK: - 常用位置

struct FFNewCardPlace: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
    let url: URL
    /// R03：磁贴副信息。只放能读的短文本（系统目录放类别名，外置卷放容量），
    /// 不再放被 `truncationMode(.middle)` 截成 `…/Desktop` 的长路径。
    var detail: String = ""
}

/// 起始页后台解析结果：常用位置（含卷容量）与最近访问存在性。
struct FFNewCardStartDataSnapshot: Equatable {
    let commonPlaces: [FFNewCardPlace]
    let recents: [String]
    let diskSnapshots: [String: FFDiskSpaceProvider.Snapshot]
}

/// 02 终局 · 起始页进程级内存缓存。
///
/// 首帧只读这里（冷启动为默认 4 项，零文件 IO）；真正探测磁盘只在后台
/// `loadFromDisk` 中执行，TTL 15 秒内重复开卡直接复用上次结果。
@MainActor
final class FFNewCardStartDataCache {
    static let shared = FFNewCardStartDataCache()
    static let ttl: TimeInterval = 15

    private(set) var commonPlaces: [FFNewCardPlace]
    private(set) var recents: [String]
    private(set) var diskSnapshots: [String: FFDiskSpaceProvider.Snapshot] = [:]
    private(set) var refreshCount: Int = 0
    private var refreshedAt: Date?
    private let clock: () -> Date

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.commonPlaces = Self.defaultPlaces()
        self.recents = []
    }

    static func defaultPlaces() -> [FFNewCardPlace] {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        return [
            FFNewCardPlace(id: home.appendingPathComponent("Desktop").path,
                           name: "桌面", symbol: "menubar.dock.rectangle",
                           url: home.appendingPathComponent("Desktop"), detail: "用户目录"),
            FFNewCardPlace(id: home.appendingPathComponent("Downloads").path,
                           name: "下载", symbol: "arrow.down.circle",
                           url: home.appendingPathComponent("Downloads"), detail: "用户目录"),
            FFNewCardPlace(id: home.appendingPathComponent("Documents").path,
                           name: "文稿", symbol: "doc.text",
                           url: home.appendingPathComponent("Documents"), detail: "用户目录"),
            FFNewCardPlace(id: home.appendingPathComponent("Pictures").path,
                           name: "图片", symbol: "photo.on.rectangle",
                           url: home.appendingPathComponent("Pictures"), detail: "用户目录"),
            FFNewCardPlace(id: home.path,
                           name: "个人主目录", symbol: "house",
                           url: home, detail: "主目录"),
            FFNewCardPlace(id: "/Applications",
                           name: "应用程序", symbol: "pencil.and.ruler",
                           url: URL(fileURLWithPath: "/Applications"), detail: "本机应用")
        ]
    }

    /// 首帧同步读取：只碰内存，绝不触发文件 IO。
    func initialFrame(now: Date? = nil) -> (commonPlaces: [FFNewCardPlace], recents: [String]) {
        (commonPlaces, recents)
    }

    func needsRefresh(now: Date? = nil) -> Bool {
        guard let refreshedAt else { return true }
        return (now ?? clock()).timeIntervalSince(refreshedAt) >= Self.ttl
    }

    func apply(_ snapshot: FFNewCardStartDataSnapshot, now: Date? = nil) {
        commonPlaces = snapshot.commonPlaces
        recents = snapshot.recents
        diskSnapshots = snapshot.diskSnapshots
        refreshedAt = now ?? clock()
        refreshCount += 1
    }

    func resetForTesting() {
        commonPlaces = Self.defaultPlaces()
        recents = []
        diskSnapshots = [:]
        refreshedAt = nil
        refreshCount = 0
    }

    /// 唯一允许做存在性探测的地方；只从后台异步任务调用。
    nonisolated static func directoryExistsOnDisk(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// 后台线程执行：探测挂载卷、读取卷名/可用容量，并剔除失效的最近访问。
    nonisolated static func loadFromDisk(rawRecents: [String],
                                         now: Date = Date(),
                                         volumeURLs: [URL]? = nil) -> FFNewCardStartDataSnapshot {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [FFNewCardPlace] = []
        func append(_ name: String, _ symbol: String, _ url: URL, detail: String) {
            guard directoryExistsOnDisk(url.path) else { return }
            items.append(FFNewCardPlace(id: url.path, name: name, symbol: symbol, url: url, detail: detail))
        }
        append("桌面", "menubar.dock.rectangle", home.appendingPathComponent("Desktop"), detail: "用户目录")
        append("下载", "arrow.down.circle", home.appendingPathComponent("Downloads"), detail: "用户目录")
        append("文稿", "doc.text", home.appendingPathComponent("Documents"), detail: "用户目录")
        append("图片", "photo.on.rectangle", home.appendingPathComponent("Pictures"), detail: "用户目录")
        append("个人主目录", "house", home, detail: "主目录")
        append("应用程序", "pencil.and.ruler", URL(fileURLWithPath: "/Applications"), detail: "本机应用")
        let keys: [URLResourceKey] = [.volumeNameKey]
        let volumes = volumeURLs ?? fm.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        var snapshots: [String: FFDiskSpaceProvider.Snapshot] = [:]
        for url in volumes {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = values?.volumeName ?? url.lastPathComponent
            guard !name.isEmpty else { continue }
            if let snapshot = FFDiskSpaceProvider.current(forPath: url.path) {
                snapshots[url.path] = snapshot
            }
            let detail = snapshots[url.path]?.availableSuffixText ?? "外置卷"
            items.append(FFNewCardPlace(id: url.path, name: name, symbol: "externaldrive",
                                        url: url, detail: detail))
        }
        let liveRecents = Array(rawRecents.filter { directoryExistsOnDisk($0) }
            .prefix(FFRecentFolders.maxCount))
        _ = now
        return FFNewCardStartDataSnapshot(commonPlaces: items,
                                          recents: liveRecents,
                                          diskSnapshots: snapshots)
    }
}

// MARK: - 起始页

/// 起始页正文：居中最大宽 620pt 的单列排版。
///
/// 所有动作都通过闭包交给 `MainWindowController`：视图自己不碰标签库、不建卡、
/// 不改卡片顺序——它只表达「用户选了什么」。
struct FFNewCardStartSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 选定一个已存在的目录 → 就地替换成目录卡。
    var onOpenFolder: (URL) -> Void
    /// 输入的不是路径 → 就地升格成搜索（Q03 交付独立搜索卡片）。
    var onOpenSearch: (String) -> Void
    /// 打开工具卡（设置 / 插件中心 / 查重 / 同步 / 标签）。
    var onOpenTool: (FFToolTabID) -> Void
    /// 内置插件开关闸（Q04 接 `FFPluginRegistry.shared.isEnabled`；此前恒为开启）。
    var isBuiltinPluginEnabled: (String) -> Bool = { _ in true }

    @State private var directInput: String = ""
    @State private var directInputIsDirectory: Bool = false
    @State private var commonPlaces: [FFNewCardPlace]
    @State private var recents: [String]
    /// Plan 10A · T4：卷可用空间的**缓存快照**。
    /// `FFDiskSpaceProvider` 命中缓存时同步给值、未命中时后台回填并回调；
    /// 这里存一份触发重绘，保证「首帧显示外置卷 → 一帧后变成 300.4 GB 可用」。
    @State private var diskSnapshots: [String: FFDiskSpaceProvider.Snapshot] = [:]

    /// 正文最大宽：再宽就散，再窄三列磁贴会挤成两行。
    static let contentWidth: CGFloat = 620

    init(onOpenFolder: @escaping (URL) -> Void,
         onOpenSearch: @escaping (String) -> Void,
         onOpenTool: @escaping (FFToolTabID) -> Void,
         isBuiltinPluginEnabled: @escaping (String) -> Bool = { _ in true }) {
        self.onOpenFolder = onOpenFolder
        self.onOpenSearch = onOpenSearch
        self.onOpenTool = onOpenTool
        self.isBuiltinPluginEnabled = isBuiltinPluginEnabled
        let cached = FFNewCardStartDataCache.shared.initialFrame()
        _commonPlaces = State(initialValue: cached.commonPlaces)
        _recents = State(initialValue: cached.recents)
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    directBar
                    section(title: "常用位置") {
                        commonPlacesGrid
                    }
                    if !recents.isEmpty {
                        section(title: "最近访问") {
                            recentList
                        }
                    }
                    section(title: "工具与扩展") {
                        toolChips
                    }
                }
                .frame(maxWidth: Self.contentWidth, alignment: .leading)
                .padding(.horizontal, 26)
                .padding(.top, 20)
                .padding(.bottom, 32)
                // 视觉打磨：高卡内容未满屏时做光学居中，消除下半区约 40% 的空洞留白；矮卡仍正常滚动。
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .center)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await refreshStartData()
        }
        .task(id: directInput) {
            await refreshDirectInputExistence()
        }
    }

    @MainActor
    private func refreshStartData() async {
        let cache = FFNewCardStartDataCache.shared
        guard cache.needsRefresh() else {
            commonPlaces = cache.commonPlaces
            recents = cache.recents
            diskSnapshots = cache.diskSnapshots
            return
        }
        let rawRecents = FFRecentFolders.load()
        let snapshot = await Task.detached(priority: .utility) {
            FFNewCardStartDataCache.loadFromDisk(rawRecents: rawRecents)
        }.value
        guard !Task.isCancelled else { return }
        cache.apply(snapshot)
        commonPlaces = snapshot.commonPlaces
        recents = snapshot.recents
        diskSnapshots = snapshot.diskSnapshots
    }

    @MainActor
    private func refreshDirectInputExistence() async {
        let raw = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("/") || raw.hasPrefix("~") else {
            if directInputIsDirectory { directInputIsDirectory = false }
            return
        }
        let expanded = (raw as NSString).expandingTildeInPath
        let exists = await Task.detached(priority: .utility) {
            FFNewCardStartDataCache.directoryExistsOnDisk(expanded)
        }.value
        guard !Task.isCancelled else { return }
        if directInputIsDirectory != exists { directInputIsDirectory = exists }
    }

    // MARK: 直达栏

    /// R03（2026-12-03，Plan 05）· 方案 2A：42pt 原生液态玻璃直达胶囊。
    ///
    /// 右侧内嵌**动态模式徽标**：输入以 `/` 或 `~` 开头且目录真实存在时亮绿「打开目录 ↵」，
    /// 否则亮强调色「升格搜索卡 ↵」，空态显示轻量「路径 / 搜索 ↵」。
    /// 用户不用记规则，看一眼徽标就知道按下回车会发生什么。
    private var directBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            // P1-10：占位文案缩短（旧文案过长，3 栏窄卡下会伸进右侧「路径 / 搜索 ↵」徽标底下）。
            FFCardGlassSearchCapsule(placeholder: "输入路径或关键词…",
                                     text: $directInput,
                                     systemName: "arrow.right.circle",
                                     fieldIdentifier: "newcard-direct-field",
                                     onSubmit: { submitDirectInput() }) {
                modeBadge
                if !directInput.isEmpty {
                    Button {
                        directInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清空输入")
                }
            }
            Text("回车打开；输入关键词则进入搜索")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    /// 动态模式徽标：绿色「打开目录 ↵」/ 强调色「升格搜索卡 ↵」/ 灰「路径 / 搜索 ↵」。
    @ViewBuilder
    private var modeBadge: some View {
        let raw = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (raw as NSString).expandingTildeInPath
        let looksLikeFolder = (raw.hasPrefix("/") || raw.hasPrefix("~"))
            && directInputIsDirectory
        if raw.isEmpty {
            Text("路径 / 搜索 ↵")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
        } else if looksLikeFolder {
            Text("打开目录 ↵")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color(nsColor: FFDesign.Color.srgb(0.13, 0.65, 0.35, alpha: 1)))
                .lineLimit(1)
                .fixedSize()
        } else {
            Text("在搜索卡片中打开 ↵")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color(nsColor: accentStore.color))
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// 输入框底色：`regularMaterial` 在深色下足够，但浅色纸面上会糊成一片灰，
    /// 所以叠一层极淡的填充让它有「可输入」的实体感。
    private static var fieldBackground: some ShapeStyle {
        Color.primary.opacity(0.04)
    }

    private func submitDirectInput() {
        submitDirectInput(raw: directInput)
    }

    /// C3：提交瞬间同步判定本地路径（排除 /Volumes/ 慢网络卷），不再依赖异步缓存竞态。
    private func submitDirectInput(raw input: String) {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if raw.hasPrefix("/") || raw.hasPrefix("~") {
            let expanded = (raw as NSString).expandingTildeInPath
            let isLocalPath = expanded.hasPrefix("/") && !expanded.hasPrefix("/Volumes/")
            var isDir: ObjCBool = false
            if isLocalPath,
               FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir),
               isDir.boolValue {
                onOpenFolder(URL(fileURLWithPath: expanded))
                return
            }
        }
        onOpenSearch(raw)
    }

    func submitDirectInputForTesting(_ input: String) {
        submitDirectInput(raw: input)
    }

    // MARK: 常用位置

    /// M7（Plan 09.1）· 常用位置磁贴：**自适应列数**，窄卡不再切字。
    ///
    /// 真机缺陷：旧实现写死 3 列 `GridItem(.flexible())` —— 卡片被拖窄到 ~420pt 时
    /// 每格只剩 100pt 出头，磁贴标题「应用程序」与容量副标题被压缩成省略号
    /// （「应用程…」「Iris…」），文字信息整块丢失。
    /// 改成 `.adaptive(minimum: 136)` 后由系统按可用宽度决定 3 → 2 → 1 列：
    /// 每格永远 ≥136pt，中英文标题 + 容量都能完整排下，且列数变化是连续重排，
    /// 不存在「先按 3 列画一半再改」的抖动。
    private var commonPlacesGrid: some View {
        LazyVGrid(columns: [
            GridItem(.adaptive(minimum: 136), spacing: 10)
        ], spacing: 10) {
            ForEach(commonPlaces) { place in
                placeTile(place)
            }
        }
    }

    private func placeTile(_ place: FFNewCardPlace) -> some View {
        Button {
            onOpenFolder(place.url)
        } label: {
            // R03：磁贴改用 `FFCardGlassSubcard`（统一的圆角/材质/顶部柔光），
            // 内嵌 28×28 语义色圆角图标徽标；副信息只显示「卷容量」这类短文本，
            // 不再把 /Users/wal…o/Desktop 这种被截断的长路径塞进 1 行（真读不出东西）。
            FFCardGlassSubcard {
                HStack(spacing: 9) {
                    // Plan 10C · T4：常用位置图标与侧栏标准位置图标**同源**。
                    // 「应用程序」在 SF Symbols 里没有 A 形笔尺等价符号，必须走自绘模板：
                    // 这里先取 `FFStandardLocationIcon` 的墨迹图，取不到才回退 SF Symbol。
                    Group {
                        if let icon = FFStandardLocationIcon.tintedIcon(
                            forPath: place.url.path,
                            side: 15,
                            isDark: nil,
                            tint: FFAccent.readableForeground(from: accentStore.color,
                                                             minContrast: 3.0)) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 15, height: 15)
                        } else {
                            Image(systemName: place.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color(nsColor: accentStore.color))
                        }
                    }
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: accentStore.color).opacity(0.12))
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Text(place.detail)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("打开「\(place.name)」")
    }

    // MARK: 最近访问

    private var recentList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(recents, id: \.self) { path in
                Button {
                    onOpenFolder(URL(fileURLWithPath: path))
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text(FFVolumeDisplayName.displayName(forPath: path))
                            .font(.system(size: 12))
                        Text(path)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开 \(path)")
            }
        }
    }

    // MARK: 工具与扩展

    private var toolChips: some View {
        FlowChips(items: toolEntries)
    }

    struct ToolEntry: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let action: () -> Void
    }

    /// 固定三项（搜索 / 插件中心 / 设置）+ 由插件开关决定的内置工具入口。
    private var toolEntries: [ToolEntry] {
        var items: [ToolEntry] = [
            ToolEntry(id: "search", title: "打开搜索卡片", symbol: "magnifyingglass") { onOpenSearch("") },
            // Plan 10C-R3 · A4：插件中心统一叠层图标。
            ToolEntry(id: "pluginCenter", title: "插件中心", symbol: "puzzlepiece.extension") { onOpenTool(.pluginCenter) },
            ToolEntry(id: "settings", title: "设置", symbol: "gearshape") { onOpenTool(.settings) }
        ]
        if isBuiltinPluginEnabled("builtin.dedup") {
            items.append(ToolEntry(id: "dedup", title: "重复文件查重", symbol: "doc.on.doc") { onOpenTool(.duplicateScan) })
        }
        if isBuiltinPluginEnabled("builtin.folderSync") {
            items.append(ToolEntry(id: "folderSync", title: "双向目录同步", symbol: "arrow.triangle.2.circlepath") { onOpenTool(.folderSync) })
        }
        if isBuiltinPluginEnabled("builtin.tagRules") {
            items.append(ToolEntry(id: "tagRules", title: "标签与规则", symbol: "tag.circle") { onOpenTool(.tagManager) })
        }
        return items
    }

    // MARK: 通用排版

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

// MARK: - 胶囊流式布局

/// 工具胶囊：一行放不下就换行（`LazyVGrid` 的列宽固定，短标签会留下大洞）。
private struct FlowChips: View {
    let items: [FFNewCardStartSwiftUIView.ToolEntry]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                Button(action: item.action) {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 12))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help(item.title)
            }
        }
    }
}
