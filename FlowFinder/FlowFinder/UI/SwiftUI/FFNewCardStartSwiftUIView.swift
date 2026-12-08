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
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir),
              isDir.boolValue else { return }
        var items = Defaults[.recentFolders].filter { $0 != trimmed }
        items.insert(trimmed, at: 0)
        Defaults[.recentFolders] = Array(items.prefix(maxCount))
    }

    /// 读列表时顺手丢掉已经不存在的目录（外置卷拔掉后不该留一条死路）。
    static func liveEntries() -> [String] {
        let items = load().filter { FileManager.default.fileExists(atPath: $0) }
        return Array(items.prefix(maxCount))
    }
}

// MARK: - 常用位置

private struct FFNewCardPlace: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let url: URL
    /// R03：磁贴副信息。只放能读的短文本（系统目录放类别名，外置卷放容量），
    /// 不再放被 `truncationMode(.middle)` 截成 `…/Desktop` 的长路径。
    var detail: String = ""
}

// MARK: - 起始页

/// 起始页正文：居中最大宽 620pt 的单列排版。
///
/// 所有动作都通过闭包交给 `MainWindowController`：视图自己不碰标签库、不建卡、
/// 不改卡片顺序——它只表达「用户选了什么」。
struct FFNewCardStartSwiftUIView: View {

    /// 选定一个已存在的目录 → 就地替换成目录卡。
    var onOpenFolder: (URL) -> Void
    /// 输入的不是路径 → 就地升格成搜索（Q03 交付独立搜索卡片）。
    var onOpenSearch: (String) -> Void
    /// 打开工具卡（设置 / 插件中心 / 查重 / 同步 / 标签）。
    var onOpenTool: (FFToolTabID) -> Void
    /// 内置插件开关闸（Q04 接 `FFPluginRegistry.shared.isEnabled`；此前恒为开启）。
    var isBuiltinPluginEnabled: (String) -> Bool = { _ in true }

    @State private var directInput: String = ""
    @State private var recents: [String] = FFRecentFolders.liveEntries()
    /// Plan 10A · T4：卷可用空间的**缓存快照**。
    /// `FFDiskSpaceProvider` 命中缓存时同步给值、未命中时后台回填并回调；
    /// 这里存一份触发重绘，保证「首帧显示外置卷 → 一帧后变成 300.4 GB 可用」。
    @State private var diskSnapshots: [String: FFDiskSpaceProvider.Snapshot] = [:]

    /// 正文最大宽：再宽就散，再窄三列磁贴会挤成两行。
    static let contentWidth: CGFloat = 620

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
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
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 26)
            .padding(.top, 26)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            recents = FFRecentFolders.liveEntries()
            prefetchVolumeDiskSpace()
        }
    }

    // MARK: 直达栏

    /// R03（2026-12-03，Plan 05）· 方案 2A：42pt 原生液态玻璃直达胶囊。
    ///
    /// 右侧内嵌**动态模式徽标**：输入以 `/` 或 `~` 开头且目录真实存在时亮绿「打开目录 ↵」，
    /// 否则亮强调色「升格搜索卡 ↵」，空态显示轻量「路径 / 搜索 ↵」。
    /// 用户不用记规则，看一眼徽标就知道按下回车会发生什么。
    private var directBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            FFCardGlassSearchCapsule(placeholder: "输入目录路径（如 ~/Downloads）或关键词回车进入搜索…",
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
                            .font(.system(size: 12))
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
        var isDir: ObjCBool = false
        let looksLikeFolder = (raw.hasPrefix("/") || raw.hasPrefix("~"))
            && FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir)
            && isDir.boolValue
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
                .foregroundStyle(Color(nsColor: FFAccent.current))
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
        let raw = directInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let expanded = (raw as NSString).expandingTildeInPath
        if raw.hasPrefix("/") || raw.hasPrefix("~") {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
                onOpenFolder(URL(fileURLWithPath: expanded))
                return
            }
        }
        onOpenSearch(raw)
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
                    Image(systemName: place.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(nsColor: FFAccent.current))
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: FFAccent.current).opacity(0.12))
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

    /// 常用位置：桌面 / 下载 / 文稿 / 应用程序 + 动态挂载卷。
    ///
    /// 卷列表直接读 `FileManager.mountedVolumeURLs`，不碰 `CoreBridge.listVolumes`
    /// ——后者走后台队列，起始页首帧会被它拖慢。
    private var commonPlaces: [FFNewCardPlace] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [FFNewCardPlace] = []
        func append(_ name: String, _ symbol: String, _ url: URL, detail: String) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return }
            items.append(FFNewCardPlace(id: url.path, name: name, symbol: symbol, url: url, detail: detail))
        }
        append("桌面", "menubar.dock.rectangle", home.appendingPathComponent("Desktop"), detail: "用户目录")
        append("下载", "arrow.down.circle", home.appendingPathComponent("Downloads"), detail: "用户目录")
        append("文稿", "doc.text", home.appendingPathComponent("Documents"), detail: "用户目录")
        append("应用程序", "square.grid.2x2", URL(fileURLWithPath: "/Applications"), detail: "本机应用")
        // 只取卷名：容量已统一由 `FFDiskSpaceProvider` 提供（同一块盘不再两套读数）。
        let keys: [URLResourceKey] = [.volumeNameKey]
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                           options: [.skipHiddenVolumes]) ?? []
        for url in volumes {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = values?.volumeName ?? url.lastPathComponent
            guard !name.isEmpty else { continue }
            // R03：外置卷副信息＝可用容量（用户真正关心的「能不能放」），不是路径。
            // Plan 10A · T4：不再就地读 resourceValues —— 这里原本是第三套读数，
            // 与侧栏/底坞不是同一个数，也不是同一种格式化。改走统一 Provider 的缓存快照，
            // 命中不到时先显示「外置卷」，后台读到值后由卷列表下一次刷新补上。
            // 只读 @State 快照（由 `prefetchVolumeDiskSpace()` 在后台读齐）。
            // 不在 body 里发请求：body 每帧都会重算，发起后台刷新等于每帧都排队。
            let detail = diskSnapshots[url.path]?.availableSuffixText ?? "外置卷"
            items.append(FFNewCardPlace(id: url.path, name: name, symbol: "externaldrive",
                                        url: url, detail: detail))
        }
        return items
    }

    /// Plan 10A · T4：首帧就把各卷的可用空间读齐（后台读，主线程只收结果）。
    ///
    /// 为什么不在 body 里同步读：`commonPlaces` 每次重算都会跑，同步 IO 落在主线程上；
    /// 失联 SMB 卷的 `resourceValues` 会阻塞数秒（M00 已记录过同类冻结）。
    /// 这里一次性把挂载卷的读数在后台拿全，状态更新后卡片自然重绘，
    /// 于是「外置卷」这句话不会停在屏幕上，也不会与侧栏/底坞不一致。
    private func prefetchVolumeDiskSpace() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.volumeNameKey]
        let volumes = fm.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                           options: [.skipHiddenVolumes]) ?? []
        let paths = volumes.map(\.path)
        guard !paths.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            var result: [String: FFDiskSpaceProvider.Snapshot] = [:]
            for path in paths {
                if let snapshot = FFDiskSpaceProvider.current(forPath: path) { result[path] = snapshot }
            }
            guard !result.isEmpty else { return }
            DispatchQueue.main.async { diskSnapshots = result }
        }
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
                            .font(.system(size: 11))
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
                            .font(.system(size: 11, weight: .medium))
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
