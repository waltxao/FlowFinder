import SwiftUI
import AppKit

/// E02（2026-11-27）· 底坞态 4「展开详情大卡」的纯数学 + 数据层（可单测，零视图依赖）。
///
/// 之所以把度量与元数据拼装单独拎出来：缩略图拖拽区间（64–156）与「6 类文件各显示什么字段」
/// 是这套详情卡最容易被改坏、又最难靠肉眼回归的两处。它们必须是纯函数，
/// 才能在 XCTest 里毫秒级钉死；视图只负责把它们画出来。
enum FFBottomDockInspectorMetrics {
    /// 缩略图默认边长（设计稿 84pt，记住用户偏好）。
    static let defaultThumbEdge: CGFloat = 84
    /// 拖拽下限（设计稿 64pt）。
    static let minThumbEdge: CGFloat = 64
    /// 拖拽上限（设计稿 156pt）。
    static let maxThumbEdge: CGFloat = 156
    /// 缩略图相对卡宽的上限比例（窄卡里不能把右侧详情区挤没）。
    static let thumbWidthRatio: CGFloat = 0.34
    /// 展开卡总高（与 FFDockLayoutContract.expandedHeight 同源）。
    static var totalHeight: CGFloat { FFDockLayoutContract.expandedHeight }
    /// 顶部工具行高度（计划态 4 规格：32pt）。
    static let topRowHeight: CGFloat = 32
    /// 顶部圆钮直径（计划态 4 规格：30pt，比收起态小一档）。
    static let topOrbSize: CGFloat = 30
    /// 顶部内距（12）+ 底部内距（24）= 36。
    static let topInset: CGFloat = 12
    /// H03 第 4 项：底部内距 14 → 24，给卡底圆角留出呼吸。
    static let bottomInset: CGFloat = 24
    /// 顶部工具行与主体之间的间隙。
    static let topRowGap: CGFloat = 11
    /// 主体区高度 = 总高 − 上下内距 36 − 顶部工具行 32 − 间隙 11（245 卡 = 166）。
    static var bodyHeight: CGFloat { totalHeight - (topInset + bottomInset) - topRowHeight - topRowGap }

    // MARK: - A4 · 内容自适应高度（纯函数，可单测）

    /// 两列元数据网格单行高度：键 10pt（行高 ≈ 13）+ 1pt 间距 + 值 11.5pt（≈ 14）= 28。
    static let metaRowHeight: CGFloat = 27
    /// 元数据行间距（`LazyVGrid` 的 spacing）。
    static let metaRowGap: CGFloat = 5
    /// 文件名行（14pt semibold + 4pt 下边距）。
    static let nameRowHeight: CGFloat = 26
    /// 右列内部纵向间距（`fieldsColumn` 的 VStack spacing）。
    static let fieldsSpacing: CGFloat = 6
    /// 右列各块之间的间距（元数据 → 标签行 → 显示更多）。
    static let fieldsBlockGap: CGFloat = 9
    /// 「显示更多…」胶囊高度。
    static let showMoreHeight: CGFloat = 22
    /// 7 色标签圆点 + 注释输入框那一行的高度。
    static let tagRowHeight: CGFloat = 24
    /// 主体区可压缩下限：文件名行 + 间距 + 标签行（再矮就没有可读内容）。
    static var minBodyHeight: CGFloat { nameRowHeight + fieldsSpacing + tagRowHeight }

    /// 两列网格在 `fieldCount` 个字段下占的高度（行数 = ceil(n / 2)）。
    static func metaGridHeight(fieldCount: Int) -> CGFloat {
        let rows = max(1, Int((Double(max(fieldCount, 1)) / 2.0).rounded(.up)))
        return CGFloat(rows) * metaRowHeight + CGFloat(rows - 1) * metaRowGap
    }

    /// 展开卡**内容真正需要**的总高度（A4）。
    ///
    /// 为什么必须有一个纯函数：`FFUnifiedDockMetrics.expandedHeight(forContent:…)` 与
    /// 宿主上报的 `contentHeight` 都读它，两处各写一遍必然漂移（本仓已多次踩过）。
    /// 卡高 = 上下内距 + 顶部行 + 间隙 + max(缩略图, 右列需求) 。
    static func requiredHeight(forWidth cardWidth: CGFloat,
                               content: FFBottomDockInspectorContent,
                               thumbEdge: CGFloat) -> CGFloat {
        let grid = metaGridHeight(fieldCount: content.fields.count)
        let fields = nameRowHeight + fieldsSpacing + grid
            + fieldsBlockGap + tagRowHeight + fieldsBlockGap + showMoreHeight
            + expandedBottomBreath
        let thumb = clampThumb(thumbEdge, cardWidth: cardWidth)
        let body = max(thumb, fields)
        return topInset + topRowHeight + topRowGap + body + bottomInset
    }

    /// G03C 第 4 项：卡体底部渐隐遮罩高度。14pt 刚好盖住一整行小字的一半，
    /// 让内容「淡出」而不是被圆角硬切。
    static let bottomFadeHeight: CGFloat = 14

    /// B06（Plan 08 · M4）：展开卡滚动区底部呼吸带 16pt。
    /// 「显示更多…」进 ScrollView 之后，最后一行靠这段留白躲开 18pt 卡底圆角。
    static let expandedBottomBreath: CGFloat = 16

    /// 删除红（设计稿 --red = #FF3B30）。
    ///
    /// 不用语义 `Color.red`：它在离屏渲染与部分合成路径下会解析成当次上下文的强调色，
    /// 浅色态表现为「白底白图标」。计划明确要求「删除图标统一 .red，绝不白色隐身」，
    /// 因此这里给固定 sRGB 值，深浅两态都可辨识。
    static let dangerColor = Color(nsColor: FFDesign.Color.srgb(1.0, 59.0 / 255.0, 48.0 / 255.0, alpha: 1))
    /// 「收起详情」胶囊的底色（浅色 #F0F0F1 / 深色 #262B35，落在 B 档实底之上）。
    ///
    /// 为什么不用 Color.primary.opacity(0.06)：语义色叠在 245 卡上几乎与卡底同色
    /// （浅色实测 ΔLum 1.6、深色 0.7），胶囊边界整个消失。这里给出显式两档。
    static func collapseFill(isDark: Bool) -> Color {
        isDark
            ? Color(nsColor: FFDesign.Color.srgb(38.0 / 255.0, 43.0 / 255.0, 53.0 / 255.0, alpha: 1))
            : Color(nsColor: FFDesign.Color.srgb(240.0 / 255.0, 240.0 / 255.0, 241.0 / 255.0, alpha: 1))
    }

    /// 胶囊文字色：压到 WCAG AA 4.5:1 以上（浅 7.52:1 / 深 11.73:1）。
    ///
    /// 旧实现用 Color.secondary（浅色实测 3.21:1、深色 3.44:1），11pt 小字不达标。
    static func collapseLabel(isDark: Bool) -> Color {
        isDark
            ? Color(nsColor: FFDesign.Color.srgb(228.0 / 255.0, 234.0 / 255.0, 242.0 / 255.0, alpha: 1))
            : Color(nsColor: FFDesign.Color.srgb(64.0 / 255.0, 77.0 / 255.0, 97.0 / 255.0, alpha: 1))
    }

    /// 把目标边长夹进 [64, min(156, 卡宽 × 0.34)]。
    static func clampThumb(_ edge: CGFloat, cardWidth: CGFloat) -> CGFloat {
        let upper = min(maxThumbEdge, max(minThumbEdge, cardWidth * thumbWidthRatio))
        return min(max(minThumbEdge, edge), upper)
    }
}

/// 元数据一条（展开卡右侧 2 列网格的一项）。
struct FFInspectorField: Identifiable, Equatable {
    let id: String
    let key: String
    let value: String
}

/// 展开卡的展示内容（由真实 FileEntry 数组算出来，视图只读）。
struct FFBottomDockInspectorContent: Equatable {
    var fileName: String = ""
    var kindText: String = ""
    var sizeText: String = ""
    var fields: [FFInspectorField] = []
    /// 多选时 > 1；为 0 表示无选中（不该进展开态）。
    var selectionCount: Int = 0

    /// 6 类文件各显示什么，全部按「用户打开详情最常看的两列」排。
    /// 注意：这里只是**字段选择**，取不到的值一律写「—」，不要编造。
    static func kindGroup(for entry: FileEntry) -> String {
        if entry.isDirectory { return "folder" }
        let ext = entry.fileExtension
        let images: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp", "svg"]
        let media: Set<String> = ["mov", "mp4", "m4v", "avi", "mkv", "mp3", "m4a", "wav", "aiff", "flac"]
        let archives: Set<String> = ["zip", "tar", "gz", "bz2", "xz", "7z", "rar", "dmg"]
        if images.contains(ext) { return "image" }
        if media.contains(ext) { return "media" }
        if archives.contains(ext) { return "archive" }
        return "document"
    }

    /// 单文件：按类型给出 6–8 项；多选：给汇总。
    /// - Parameters:
    ///   - extraSizeResolver: 文件夹递归总大小（异步算好后回传，取不到返回 nil → 写「—」）。
    ///   - folderItemCountResolver: 文件夹内部条目数（同上；G03C 之前这里恒写「—」，
    ///     真机上展开一个文件夹看到「包含项目 —」等于什么都没说）。
    /// - Parameters:
    ///   - imageInfoResolver: 图片的「分辨率 + 色彩空间」（CGImageSource 只读头部，不解码像素）。
    ///   - mediaDurationResolver: 音视频时长（AVURLAsset 异步取，取不到写「—」）。
    ///   - archiveEntryCountResolver: ZIP 中央目录条目数（失败或非 ZIP 写「—」，绝不解压）。
    /// Plan 10B-Fix · T3：**空闲态展开卡的内容**（当前文件夹的真实元数据）。
    ///
    /// 为什么必须有这条路径：底坞展开在没有选中任何文件时必须显示「我正在看的这个文件夹」
    /// 自己的信息（Finder 的「显示简介 / 文件夹」同构），而不是一张空白卡。
    /// 所有值都从 `FileManager` / `URLResourceValues` / `FFDiskSpaceProvider` 真实读取，
    /// 取不到就写「—」，绝不编造；文件夹缩略图由调用方传入真实 `NSWorkspace` 图标。
    static func makeForDirectory(path: String,
                                 itemCount: Int?,
                                 diskFreeText: String?) -> FFBottomDockInspectorContent {
        var out = FFBottomDockInspectorContent()
        guard !path.isEmpty else { return out }
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent.isEmpty ? path : url.lastPathComponent
        out.fileName = name
        out.kindText = "文件夹"
        out.selectionCount = 1
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey,
                                         .isWritableKey, .fileSizeKey]
        let values = try? url.resourceValues(forKeys: keys)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let modified = values?.contentModificationDate.map { df.string(from: $0) } ?? "—"
        let parent = (path as NSString).deletingLastPathComponent
        // Plan 10B-Fix · T3 三次修复：**只留 5 项**（奇数 → 2 列 3 行）。
        //
        // 旧版给 7 项（含「创建时间」「读写权限」），在 245pt 卡 + 166pt 主体区里正好
        // 把右列 ScrollView 撑满：真机 3× 放大可见 7 色标签行与「添加文件注释…」被
        // 整体挤出可滚区，展开卡下半截读作一块空白（_t3_zoom3x.png）。
        // 空闲态要回答的是「这是哪个文件夹、多少项、还剩多少空间、什么时候动过、在哪」，
        // 五项已经答完；创建时间/权限属于「显示更多…」完整简介窗的职责。
        out.fields = [
            FFInspectorField(id: "kind", key: "类型", value: "文件夹"),
            FFInspectorField(id: "count", key: "包含项目", value: itemCount.map { "\($0) 项" } ?? "—"),
            // 值里已经带「可用」后缀（"56.3 GB 可用"），键名再写「可用」会读成
            // 「所在卷可用 / 56.3 GB 可用」。键改「所在卷」，值原样保留。
            FFInspectorField(id: "disk", key: "所在卷",
                             value: (diskFreeText?.isEmpty ?? true) ? "—" : (diskFreeText ?? "—")),
            FFInspectorField(id: "modified", key: "修改时间", value: modified),
            FFInspectorField(id: "where", key: "文件夹位置", value: parent.isEmpty ? path : parent),
        ]
        return out
    }

    static func make(entries: [FileEntry],
                     permissions: String? = nil,
                     extraSizeResolver: ((FileEntry) -> String?)? = nil,
                     folderItemCountResolver: ((FileEntry) -> String?)? = nil,
                     imageInfoResolver: ((FileEntry) -> (dimensions: String, colorSpace: String)?)? = nil,
                     mediaDurationResolver: ((FileEntry) -> String?)? = nil,
                     archiveEntryCountResolver: ((FileEntry) -> String?)? = nil) -> FFBottomDockInspectorContent {
        guard let first = entries.first else { return FFBottomDockInspectorContent() }
        var out = FFBottomDockInspectorContent()
        out.selectionCount = entries.count
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file

        if entries.count > 1 {
            out.fileName = "已选 \(entries.count) 个项目"
            let total = entries.reduce(UInt64(0)) { $0 &+ $1.size }
            let folderCount = entries.filter { $0.isDirectory }.count
            out.kindText = "\(folderCount) 个文件夹 · \(entries.count - folderCount) 个文件"
            out.sizeText = formatter.string(fromByteCount: Int64(total))
            out.fields = [
                FFInspectorField(id: "count", key: "项目数", value: "\(entries.count)"),
                FFInspectorField(id: "folders", key: "其中文件夹", value: "\(folderCount)"),
                FFInspectorField(id: "size", key: "合计大小", value: out.sizeText),
                FFInspectorField(id: "writable", key: "可写", value: entries.allSatisfy { !$0.isSystemProtected } ? "全部可写" : "含只读项"),
            ]
            return out
        }

        out.fileName = first.name
        out.kindText = first.kindDescription
        out.sizeText = first.isDirectory ? "—" : formatter.string(fromByteCount: Int64(first.size))
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let created = first.creationDate == .distantPast ? "—" : df.string(from: first.creationDate)
        let modified = first.modificationDate == .distantPast ? "—" : df.string(from: first.modificationDate)
        let parent = (first.path as NSString).deletingLastPathComponent
        let perm = permissions ?? (first.isSystemProtected ? "只读保护" : "可读写")
        let group = kindGroup(for: first)

        var fields: [FFInspectorField] = []
        func add(_ id: String, _ key: String, _ value: String) {
            fields.append(FFInspectorField(id: id, key: key, value: value))
        }
        switch group {
        case "image":
            add("kind", "类型", first.kindDescription)
            // M01B：详情卡只说「图片」等于什么都没说 —— 设计/修图场景第一眼要看的就是
            // 分辨率与色彩空间。CGImageSourceCopyPropertiesAtIndex 只读文件头，不触发像素解码。
            if let info = imageInfoResolver?(first) {
                add("resolution", "分辨率", info.dimensions)
                add("colorspace", "色彩空间", info.colorSpace)
            } else {
                add("resolution", "分辨率", "—")
                add("colorspace", "色彩空间", "—")
            }
            add("size", "磁盘占用", out.sizeText)
            add("created", "创建时间", created)
            add("modified", "修改时间", modified)
            add("where", "文件位置", parent)
            add("perm", "读写权限", perm)
        case "media":
            add("kind", "类型", first.kindDescription)
            // M01B：时长是音视频唯一的「一眼判断」信息（02:14），缺它这一栏等于空白。
            add("duration", "时长", mediaDurationResolver?(first) ?? "—")
            add("size", "磁盘占用", out.sizeText)
            add("modified", "修改时间", modified)
            add("where", "文件位置", parent)
            add("perm", "读写权限", perm)
        case "archive":
            add("kind", "类型", first.kindDescription)
            // M01B：压缩包「包含项目」= 条目数。只读 ZIP 中央目录，绝不解压；
            // 非 ZIP（rar/7z/tar/dmg）一律「—」，不猜。
            add("entries", "包含项目", archiveEntryCountResolver?(first) ?? "—")
            add("size", "压缩包大小", out.sizeText)
            add("modified", "修改时间", modified)
            add("where", "文件位置", parent)
            add("perm", "读写权限", perm)
        case "folder":
            let recursive = extraSizeResolver?(first)
            add("folders", "包含项目", folderItemCountResolver?(first) ?? "—")
            add("size", "递归总大小", recursive ?? "—")
            add("created", "创建时间", created)
            add("modified", "修改时间", modified)
            add("where", "文件位置", parent)
            add("perm", "读写权限", perm)
        default:
            add("kind", "类型", first.kindDescription)
            add("size", "磁盘占用", out.sizeText)
            add("created", "创建时间", created)
            add("modified", "修改时间", modified)
            add("where", "文件位置", parent)
            add("perm", "读写权限", perm)
        }
        out.fields = fields
        return out
    }
}

/// E02 · 态 4 展开详情大卡（245pt，严格对齐《FlowFinder-底坞交互设计稿-1127.html》）。
///
/// 结构（自上而下）：
/// 1. 顶部行 32pt：左「⌄ 收起详情」胶囊 + 右停靠的紧凑玻璃圆钮群（含 ✦ AI）；
/// 2. 主体：左侧缩略图（单击 QuickLook、右下斜纹手柄 64–156pt 拖拽缩放）
///    + 右侧「文件名吸顶 + 下方独立滚动的元数据 / 7 色标签 / 注释框」。
///
/// 为什么缩略图不跟着右侧滚：设计稿把左侧定位成「看一眼这是啥」，
/// 滚动元数据时缩略图必须原地不动，否则用户滚到第 12 行就忘了在看哪个文件。
///
/// A4（Plan 10C-R2）：主体高度不再用「245 − 上下内距 − 顶部行」这条**写死**的算式，
/// 而是取宿主真实给出的 `availableHeight`。写死时若宿主比 245 矮（面板过高/终端抽屉），
/// 主体仍按 166 排版 → 多出来的部分被卡底直接裁掉，且右侧 ScrollView 也一起被裁，
/// 滚都没法滚（真机「底部内容被切一半」）。
struct FFBottomDockInspectorView: View {
    @ObservedObject var model: FFBottomDockViewModel
    /// W5-0.2：外观真源改读环境值（旧实现读 `model.isDark`，失同步时深色会回退白卡）。
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }
    /// 展示内容（由外壳从真实 FileEntry 算好传进来）。
    var content: FFBottomDockInspectorContent
    /// 缩略图（真实工作区图标 / QuickLook 缩略图）。
    var thumbnail: NSImage?
    /// 缩略图目标边长（外壳持有并持久化，默认 84）。
    @Binding var thumbEdge: CGFloat
    /// 卡宽（窄卡要把缩略图上限压到 34%）。
    var cardWidth: CGFloat
    /// 7 色标签当前命中态（多选可为混合）。
    var activeTagColors: Set<String> = []
    var comment: String = ""
    /// 宿主真实给出的卡高（A4）。由 `FFBottomDockV2View` 用内容自适应结果驱动，
    /// 缺省值取契约高度，保证既有预览 / 截图路径不受影响。
    var availableHeight: CGFloat = FFDockLayoutContract.expandedHeight

    var onCollapse: () -> Void = {}
    var onToggleTag: (String) -> Void = { _ in }
    var onCommitComment: (String) -> Void = { _ in }
    var onQuickLook: () -> Void = {}
    var onLocateResult: () -> Void = {}
    var onRename: (String) -> Void = { _ in }
    var onAction: (FFBottomDockAction) -> Void = { _ in }
    /// G02：右上角 ✦ AI 圆钮 → 打开 AI 输入条（态 5）。
    var onAI: () -> Void = {}
    /// G02：AI 圆钮右键 → Kill Switch（关闭本地 AI，圆钮降级为 ⌕）。
    var onKillSwitch: () -> Void = {}
    /// G02：「移动到…」气泡选中目标目录 → 交给外壳执行既有移动链。
    var onMoveTarget: (String) -> Void = { _ in }
    /// N06：气泡底部「选择其他文件夹…」→ 宿主弹 NSOpenPanel。
    var onChooseFolder: () -> Void = {}

    /// M01B（2026-12-02）：系统「降低透明度」。正常态圆钮只走原生玻璃，
    /// 只有它为 true 时才回退高对比实底 —— 与收起态底坞保持同一套语义。
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isEditingName = false
    @State private var draftName = ""
    @State private var isDraggingThumb = false
    /// L04（Plan 09 · M2）：缩放手势的**起点边长**。
    ///
    /// `DragGesture.translation` 是从手势起点累计的位移；旧实现把它直接加到「当前边长」，
    /// 于是每帧都在已经变过的值上再叠一次累计位移 —— 拖一下边长就冲到钳制上下限。
    /// 现在按下的那一刻记一次真实起点，之后每帧都算「起点 + 本次累计位移」。
    @State private var dragStartEdge: CGFloat?
    /// G02：顶部「更多」与「移动到…」两个气泡的开合状态。
    @State private var openOverflow = false
    @State private var openMoveTo = false

    private var accent: Color { Color(nsColor: model.accent) }
    private var clampedEdge: CGFloat {
        FFBottomDockInspectorMetrics.clampThumb(thumbEdge, cardWidth: cardWidth)
    }

    /// H03 第 3 项：展开卡右上角只排**动作**圆钮 —— `…` 与 `✦` 由 topRow 按
    /// 固定次序恒定补上，不参与 SlotMath 的自适应收纳（否则 K 大时 `…` 会消失）。
    private var visibleActionSlots: [FFBottomDockAction] {
        Self.visibleActionSlots(from: model.slots)
    }

    /// 纯函数版（可单测）：从槽位序列里只取动作圆钮，丢掉 `…` 与 `✦`。
    /// 这两个是展开卡的**常驻**兜底入口，由 topRow 自己按固定次序补。
    static func visibleActionSlots(from slots: [FFBottomDockSlot]) -> [FFBottomDockAction] {
        slots.compactMap { slot in
            if case .action(let action) = slot { return action }
            return nil
        }
    }

    /// 展开卡右上角恒定存在的两枚圆钮（次序即绘制次序，`…` 在前 `✦` 在最右）。
    static let trailingOrbIdentifiers = ["unifiedDock.inspector.orb.overflow",
                                         "unifiedDock.inspector.orb.ai"]
    /// T00e（Plan 07）：展开详情卡底部「显示更多…」按钮的稳定标识。
    ///
    /// 为什么必须做成常量：真机取证与 AX 自动化都靠这个 identifier 定位它；
    /// 写成字面量会让「改一处忘另一处」变成静默失效（按钮还在，但测试/脚本找不到）。
    static let showMoreAccessibilityIdentifier = "unifiedDock.inspector.showMore"

    /// 本卡主体的真实可用高度（A4）：卡高扣掉上下内距、顶部工具行与间隙。
    ///
    /// 下限 56pt = 文件名行（26）+ 间距（6）+ 标签/注释行（24）：再矮就没有可读内容了。
    /// 关键不变量：`resolvedBodyHeight + 79 == availableHeight`（79 = 12 + 32 + 11 + 24），
    /// 因此**卡内容永远不会超出宿主给的高度** —— 面板矮的时候由字段区自己滚，
    /// 绝不把「收起详情」那一行顶出卡外（旧实现钉死 166 就是这样被裁的）。
    private var resolvedBodyHeight: CGFloat {
        let budget = availableHeight
            - FFBottomDockInspectorMetrics.topInset
            - FFBottomDockInspectorMetrics.topRowHeight
            - FFBottomDockInspectorMetrics.topRowGap
            - FFBottomDockInspectorMetrics.bottomInset
        return max(FFBottomDockInspectorMetrics.minBodyHeight, budget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FFBottomDockInspectorMetrics.topRowGap) {
            topRow
            HStack(alignment: .top, spacing: 14) {
                thumbColumn
                fieldsColumn
            }
            .frame(height: resolvedBodyHeight, alignment: .top)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        // H03 第 4 项：底部内距 14 → 24。245 卡里最后一行元数据与卡底圆角
        // 之间只有 14pt 时，圆角弧线会贴着「读写权限」那行切过去，读起来像被裁。
        // 多出的 10pt 从主体区高度里出（166pt 仍能放下 2 行元数据 + 标签行 + 注释框）。
        .padding(.bottom, FFBottomDockInspectorMetrics.bottomInset)
    }

    // MARK: - 顶部行（左收起 + 右停靠圆钮群）

    private var topRow: some View {
        HStack(spacing: 8) {
            Button(action: onCollapse) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                    Text("收起详情")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(FFBottomDockInspectorMetrics.collapseLabel(isDark: isDark))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(FFBottomDockInspectorMetrics.collapseFill(isDark: isDark)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("unifiedDock.inspector.collapse")

            Spacer(minLength: 8)

            // 30pt 圆钮群（… 恒定外露，✦ AI 恒定最右 32pt）。G02：全部是真实按钮。
            //
            // H03 第 3 项：`…` 从「由 SlotMath 决定」改成**恒定追加**。
            // SlotMath 在 K>=4 且动作全外露时**不产出** .overflow（合理：没有溢出就
            // 不该有 …），但 245pt 展开卡的右上角因此会空一格 —— 设计稿把 … 定位成
            // 「永远在那儿的兜底入口」，它同时承载「更多操作与工具」菜单。所以这里
            // 过滤掉 slots 里的 .overflow / .ai，自己按固定次序补两枚：… 然后 ✦。
            // R00c 第 4 项：容器只做布局分组，不再承担玻璃融合 —— 展开卡本身是玻璃，
            // 内部圆钮已改成半透圆底（无 .glassEffect），这里若继续用 GlassEffectContainer，
            // 容器仍会为内部视图预留玻璃合成通道，等于把「玻璃里套玻璃」留了个后门。
            HStack(spacing: 5) {
                ForEach(Array(visibleActionSlots.enumerated()), id: \.offset) { _, action in
                    if action == .moveTo {
                        // N06：不再有「唯一目标静默直移」，一律先弹气泡确认。
                        orb(symbol: FFDockActionCatalog.symbol(for: action),
                            help: "移动到另一张卡片或文件夹…",
                            tint: Color.primary,
                            identifier: "unifiedDock.inspector.orb.moveTo") {
                            openMoveTo.toggle()
                        }
                        .ffGlassPopover(isPresented: $openMoveTo, anchorSide: .above, overDock: true) { moveToMenu }
                    } else {
                        orb(symbol: FFDockActionCatalog.symbol(for: action),
                            help: FFDockActionCatalog.title(for: action),
                            tint: action == .trash ? FFBottomDockInspectorMetrics.dangerColor : Color.primary,
                            identifier: "unifiedDock.inspector.orb.\(action.rawValue)") {
                            onAction(action)
                        }
                    }
                }
                // L04（Plan 09 · M2）：`⋯` 只在**真有溢出项**时出现。
                //
                // 旧实现无条件画一枚 `ellipsis`，点开是一张只有标题「更多操作与工具」
                // 的空气泡 —— 卡足够宽、所有动作都已在顶排直接可见时，这枚钮就是个死按钮。
                // 现在按 `overflowActions` 非空才渲染（与 `FFBottomDockSlotMath` 同一份真源）。
                if !model.overflowActions.isEmpty {
                    orb(symbol: "ellipsis",
                        help: "更多操作",
                        tint: Color.primary,
                        identifier: "unifiedDock.inspector.orb.overflow") {
                        openOverflow.toggle()
                    }
                    .ffGlassPopover(isPresented: $openOverflow, anchorSide: .above, overDock: true) { overflowMenu }
                }
                if model.capability != .search { aiOrb }
                }
        }
        .frame(height: FFBottomDockInspectorMetrics.topRowHeight)
    }

    /// 「更多」气泡：收纳进 … 的真实动作（不画空菜单）。
    private var overflowMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("更多操作与工具")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.top, 4)
            ForEach(Array(model.overflowActions.enumerated()), id: \.offset) { _, action in
                Button {
                    openOverflow = false
                    onAction(action)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: FFDockActionCatalog.symbol(for: action))
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 14)
                        Text(FFDockActionCatalog.title(for: action))
                            .font(.system(size: 12))
                        Spacer(minLength: 12)
                    }
                    .foregroundStyle(action == .trash ? FFBottomDockInspectorMetrics.dangerColor : Color.primary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .frame(minWidth: 190, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
    }

    /// 「移动到…」气泡：目标卡来自外壳注入的卡池，不编造。按「同屏可见 / 轨道堆叠」分节。
    private var moveToMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("确认移动 \(model.selectedCount) 项")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.top, 4)
            if model.moveTargets.isEmpty {
                Text("没有可移动的目标卡片")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.bottom, 4)
            } else {
                ForEach([FFDockMoveTargetGroup.visible, .stacked], id: \.rawValue) { group in
                    let items = model.moveTargets.filter { $0.group == group }
                    if !items.isEmpty {
                        if group == .stacked || model.moveTargets.contains(where: { $0.group == .visible }) {
                            Text(group.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.top, 4)
                        }
                        ForEach(items) { target in
                            Button {
                                openMoveTo = false
                                onMoveTarget(target.id)
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(target.name)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 12)
                                    Text(target.detail)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .frame(minWidth: 200, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(target.id)
                        }
                    }
                }
            }
            Divider().padding(.vertical, 3)
            Button {
                openMoveTo = false
                onChooseFolder()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.system(size: 11, weight: .semibold))
                    Text("选择其他文件夹…")
                        .font(.system(size: 12))
                    Spacer(minLength: 12)
                }
                .padding(.horizontal, 9)
                .frame(height: 26)
                .frame(minWidth: 200, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在磁盘上挑一个目标文件夹")
            .accessibilityIdentifier("unifiedDock.inspector.orb.moveTo.chooseFolder")
        }
        .padding(6)
    }

    private func orb(symbol: String,
                     help: String,
                     tint: Color,
                     identifier: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: FFBottomDockInspectorMetrics.topOrbSize,
                       height: FFBottomDockInspectorMetrics.topOrbSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // M01B：正常态**只挂原生玻璃** —— 实底/描边/落影都在玻璃之下或之上手绘，
        // 会把玻璃的折射与边缘高光盖死（真机读作一块磨砂白片）。只有「降低透明度」
        // 打开时玻璃按系统语义是空的，才回退实底，否则圆钮会整个消失。
        .modifier(FFInspectorOrbSurface(isDark: isDark, reduceTransparency: reduceTransparency))
        .help(help)
        .accessibilityIdentifier(identifier)
    }

    /// 态 4 的 ✦ AI 圆钮：本地 AI 开 = 紫蓝微光 sparkles；Kill Switch 关闭 = 中性 ⌕。
    /// 右键菜单即 Kill Switch（与收起态圆钮同一语义），左键打开态 5 输入条。
    private var aiOrb: some View {
        Button(action: onAI) {
            Image(systemName: model.localAIEnabled ? "sparkles" : "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(model.localAIEnabled ? Self.aiPurple : Color.secondary)
                .frame(width: 32, height: 32)
                // M01B：渐变实底只在「降低透明度」时铺（玻璃空掉的兜底）；正常态由
                // .glassEffect(.regular.tint(...)) 自己合成紫调，手绘层一律不进正常态。
                .modifier(FFInspectorAIOrbFallback(enabled: model.localAIEnabled,
                                                   isDark: isDark,
                                                   reduceTransparency: reduceTransparency))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(FFInspectorAIOrbGlass(enabled: model.localAIEnabled,
                                        reduceTransparency: reduceTransparency))
        .contextMenu {
            Button(model.localAIEnabled ? "关闭本地 AI（仅本地规则）" : "开启本地 AI") {
                onKillSwitch()
            }
        }
        .help(model.localAIEnabled ? "AI 整理与语义搜索" : "本地搜索")
        .accessibilityIdentifier("unifiedDock.inspector.orb.ai")
    }

    // MARK: - 左列：缩略图（单击 QuickLook + 右下斜纹手柄拖拽缩放）

    private var thumbColumn: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: onQuickLook) {
                Group {
                    if let thumbnail {
                        // L04（Plan 09 · M2）：去掉灰底边框与限位框 —— 真实缩略图无边框展示。
                        // 旧实现给缩略图套了一层 `primary@0.04` 灰底 + 0.5pt 描边，
                        // 图片本身透明区域（PNG / HEIC 抠图）就变成「灰纸上一块图」，
                        // 看起来像占位符而不是预览。现在只做等比缩放，材质交给卡片本身。
                        Image(nsImage: thumbnail)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: clampedEdge, height: clampedEdge)
                            // Plan 09.4 · P1-2：浅色下给真实缩略图一层极细纸张边界，
                            // 否则 .txt / .md 的白色文档预览在图里是一块空白方块。
                            //
                            // A2③（Plan 10C-R2）：**不再**给缩略图挂 `.shadow()`。
                            // 展开大卡现在本身就是 `GlassEffectContainer` 里的玻璃单元，
                            // 容器会按玻璃形状并集下 mask 并裁切内部一切阴影 —— 这层 2pt 的
                            // 纸边投影要么被裁平、要么在卡内读成一圈灰边（真机 4× 放大可见）。
                            // 边界职责只留 0.5pt 的冷蓝灰描边，与网格视图同一支墨色。
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(
                                        Color(nsColor: FFGridThumbnailPaperEdge.strokeColor),
                                        lineWidth: FFGridThumbnailPaperEdge.lineWidth)
                                    .opacity(isDark ? 0 : 1)
                            )
                    } else {
                        Image(systemName: "doc")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(Color.secondary)
                            .frame(width: clampedEdge, height: clampedEdge)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // L04：单击缩略图 = **用 FlowFinder 自己的预览卡片**打开（不再调系统 QuickLook）。
            .help("单击用预览卡片打开（可在旁边再开一张对比）")

            // L04（Plan 09 · M2）：右下角换成 iPadOS 风格贴边圆弧缩放手柄。
            //
            // 旧实现有两个问题：
            // ① 视觉：20×20 的斜纹方块压在圆角上，边缘被 `UnevenRoundedRectangle` 硬切，
            //    看起来是「贴了一张小卡片」而不是「图片自带的缩放手柄」；
            // ② 行为：`DragGesture.translation` 是**从手势起点累计**的位移，旧代码把它
            //    直接加到当前边长上 —— 每帧都在「当前值 + 累计位移」上再加一次，
            //    于是拖一下边长就冲到钳制上下限，完全无法平滑调大小。
            // 修法：手柄贴在**右下角圆弧内侧**（形状与图片圆角同心），手势在 `onChanged`
            // 时用 `dragStartEdge` 记下按下那一刻的真实边长，位移只作增量叠加。
            ZStack {
                ArcResizeHandleShape()
                    .fill(Color.black.opacity(isDraggingThumb ? 0.34 : 0.20))
                ArcResizeHandleShape()
                    .strokeBorder(Color.white.opacity(0.55), lineWidth: 0.75)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .offset(x: -2.5, y: -2.5)
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if !isDraggingThumb {
                            isDraggingThumb = true
                            // 只在这里钉一次起点：之后每帧都用「起点 + 本次位移」，
                            // 不再把累计位移反复加到已经变过的边长上。
                            dragStartEdge = clampedEdge
                        }
                        let start = dragStartEdge ?? clampedEdge
                        // 手柄在右下角：往外拖 = 变大，取两个方向位移的均值。
                        let delta = (value.translation.width + value.translation.height) / 2
                        thumbEdge = FFBottomDockInspectorMetrics.clampThumb(
                            start + delta, cardWidth: cardWidth)
                    }
                    .onEnded { _ in
                        isDraggingThumb = false
                        dragStartEdge = nil
                    }
            )
            .overlay(alignment: .topLeading) {
                if isDraggingThumb {
                    Text("\(Int(clampedEdge))pt")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .offset(x: -30, y: -20)
                }
            }
        }
    }

    // MARK: - 右列：文件名吸顶 + 元数据独立滚动 + 7 色标签 + 注释

    private var fieldsColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            nameRow
            // B06（Plan 08 · M4）：`showMoreButton` 从 ScrollView **外面**移进里面。
            // 真机缺陷：它在外面独占一行，把可滚动主体区挤矮，6 字段 + 7 色标签 + 注释框
            // 在 245pt 卡里被拦腰切半。进 ScrollView 后它跟着内容一起滚，零截断。
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 9) {
                    metaGrid
                    if model.capability == .search {
                        Text("搜索结果只读。改名、标签和注释请在目录中编辑。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("在目录中定位", action: onLocateResult)
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                    } else if model.payload.selectedFiles.count == 1 {
                        tagCommentRow
                    } else {
                        Text("选择单个文件后可改名、编辑标签和注释").font(.caption)

                    }
                    // T00e（Plan 07）：外露的 (i) 圆钮已从底坞移除，完整简介窗的唯一入口收到这里。
                    showMoreButton
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 底部呼吸带：最后一行不会被卡底圆角「切一半」。
                .padding(.bottom, FFBottomDockInspectorMetrics.expandedBottomBreath)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「显示更多…」轻量胶囊：10.5pt info.circle + 11pt medium 文案，次级色，悬停微亮。
    ///
    /// 为什么放在右列最底部而不是顶部工具行：顶部那一行已经有一排圆钮（… / ✦ / 收起），
    /// 再塞一枚会让「这排圆钮到底是什么」更模糊；而用户读完元数据后想看完整简介是很自然的
    /// 动作延续，且这里紧贴内容、不需要它去抢 K 档宽度。
    private var showMoreButton: some View {
        Button(action: { onAction(.showInfo) }) {
            HStack(spacing: 4) {
                Image(systemName: FFIconResolver.symbol(for: .info))
                    .font(.system(size: 10.5, weight: .semibold))
                Text("显示更多…")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(Self.showMoreAccessibilityIdentifier)
        .help("打开完整文件简介窗")
    }

    /// 文件名吸顶：单选可原地改名（只选主体不含扩展名），多选只读汇总。
    private var nameRow: some View {
        Group {
            if isEditingName {
                TextField("文件名", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(accent, lineWidth: 1.5)
                    )
                    .onSubmit { commitRename() }
                    .onExitCommand { isEditingName = false }
            } else {
                Text(content.fileName)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .onTapGesture { beginRename() }
                    .help(model.capability != .search && model.payload.selectedFiles.count == 1 ? "点按改名" : "")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
    }

    private func beginRename() {
        guard model.capability != .search, model.payload.selectedFiles.count == 1 else { return }
        // 只选中主体（不含扩展名）：真机上用户改名 90% 是改前缀。
        let ns = content.fileName as NSString
        let base = ns.deletingPathExtension
        draftName = base.isEmpty ? content.fileName : base
        isEditingName = true
    }

    private func commitRename() {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingName = false
        guard !trimmed.isEmpty, trimmed != content.fileName else { return }
        let ext = (content.fileName as NSString).pathExtension
        onRename(ext.isEmpty ? trimmed : "\(trimmed).\(ext)")
    }

    private var metaGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)],
                  alignment: .leading, spacing: 5) {
            ForEach(content.fields) { field in
                VStack(alignment: .leading, spacing: 1) {
                    Text(field.key)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                    Text(field.value)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 7 色标签圆点 + 行内注释输入框 —— 与设计稿 `.tag-comment-row` 同构：
    /// 标签与注释**同一行**（圆点 12pt、间距 8、注释框 flex 1 最小 110pt）。
    ///
    /// 为什么必须合成一行：旧实现把标签行与注释框拆成上下两块，166pt 的主体区里
    /// 注释框正好压在 14pt 卡底渐隐带上 —— 真机表现为「添加注释」四个字被弧线切掉
    /// 上半截（2026-12-01 H07 取证 r2-05 复现）。设计稿本来就是一行，合成后
    /// 元数据 2 行 + 标签/注释 1 行 = 3 块，恰好落在 bodyHeight 内。
    private var tagCommentRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 1) {
            ForEach(Self.finderTagHexes, id: \.self) { hex in
                Button { onToggleTag(hex) } label: {
                    Circle()
                    .fill(Color(nsColor: NSColor(hex: hex) ?? .systemGray))
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle().strokeBorder(activeTagColors.contains(hex)
                                              ? accent : Color.clear, lineWidth: 1.5)
                    )
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(TagColor.fromHex(hex).displayName)
                .accessibilityAddTraits(activeTagColors.contains(hex) ? .isSelected : [])
            }
            }
            HStack {
                commentField
                Button("保存") { onCommitComment(model.inspectorComment) }
                    .disabled(model.commentFeedback.isEmpty || model.commentFeedback == "已保存")
            }
            if !model.commentFeedback.isEmpty { Text(model.commentFeedback).font(.caption) }
        }
    }

    private var commentField: some View {
        let request = model.commentRequest
        return TextField("添加文件注释…", text: Binding(
            get: { model.inspectorComment },
            set: { model.editComment($0, request: request) }
        ))
        .id(request)
        .onSubmit { onCommitComment(model.inspectorComment) }
        .textFieldStyle(.plain)
        .font(.system(size: 11))
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    /// AI 圆钮的紫 / 蓝（与设计稿 .ai-orb 同色）。
    static let aiPurple = Color(nsColor: NSColor(hex: "#BF5AF2") ?? .systemPurple)
    static let aiBlue = Color(nsColor: NSColor(hex: "#0A84FF") ?? .systemBlue)

    /// 圆钮实底：直接取底坞圆钮材质真源（设计稿 `--glass-bg`，浅 68% 白 / 深 68% #222836）。
    ///
    /// 为什么必须有不透明实底：态 4 的圆钮全靠 `.glassEffect` 时，玻璃在离屏渲染与
    /// 「降低透明度」开启时是空的 —— 26112902 真机上「右上角圆钮缩成裸黑 … 几乎隐身」
    /// 就是这个成因。实底让圆钮在任何合成环境下都成立。
    ///
    /// 为什么不再用「浅色 100% 白」：态 4 的圆钮压在 245pt 白色详情卡上，纯白实底 +
    /// 0.10 黑描边只有约 1.2:1，真机上整片读作「白纸上的白圆片」。与态 3 统一到
    /// 68% 实底 + 暗环 + 双层投影后，圆才有可辨的凸起边界（同一份 token，两态不再各自漂移）。
    static func orbFill(isDark: Bool) -> Color {
        Color(nsColor: FFUnifiedDockSurface.orbBaseColor(isDark: isDark))
    }
    /// 圆钮外环：同一份 `--glass-outer-ring`（浅 rgba(15,23,42,0.09) / 深 rgba(0,0,0,0.35)）。
    static func orbHairline(isDark: Bool) -> Color {
        Color(nsColor: FFUnifiedDockSurface.orbRingColor(isDark: isDark))
    }
    /// AI 圆钮描边（紫，设计稿 rgba(175,82,222,0.38)）。
    static let aiOrbBorder = Color(nsColor: NSColor(hex: "#BF5AF2") ?? .systemPurple).opacity(0.38)

    /// Finder 7 色（顺序与系统标签面板一致）。
    static let finderTagHexes: [String] = [
        "#FF453A", "#FF9F0A", "#FFD60A", "#30D158",
        "#0A84FF", "#BF5AF2", "#8E8E93"
    ]
}

// MARK: - 态 4 圆钮表面（M01B：原生玻璃 + 降透明回退）

/// 态 4 普通圆钮：正常态只挂原生 `.glassEffect`，由外层
/// `GlassEffectContainer(spacing: 5)` 统一融合折射；只有系统「降低透明度」打开时
/// 才回退到 68% 实底 + 暗环 + 双层投影（玻璃在该态下是空的，不回退圆钮会整个消失）。
struct FFInspectorOrbSurface: ViewModifier {
    let isDark: Bool
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Circle().fill(FFBottomDockInspectorView.orbFill(isDark: isDark)))
                .overlay(Circle().strokeBorder(FFBottomDockInspectorView.orbHairline(isDark: isDark),
                                               lineWidth: 0.5))
        } else {
            // R00c 第 4 项（2026-12-03，Plan 05）：展开卡**内部**的圆钮绝不能再挂
            // `.glassEffect` —— 245pt 大卡本身就是一块原生玻璃，玻璃里再嵌玻璃
            // 等于两层材质互相折射，实测读作「灰浊糊边的白扣子」。
            // 改用极轻的半透圆形底 + 发丝内描边：既保留凸起边界，又不引入第二层玻璃。
            content
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}

/// 态 4 ✦ AI 圆钮的降透明回退底（正常态为空）。
struct FFInspectorAIOrbFallback: ViewModifier {
    let enabled: Bool
    let isDark: Bool
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(
                    Circle().fill(RadialGradient(
                        colors: enabled
                            ? [FFBottomDockInspectorView.aiPurple.opacity(0.28),
                               FFBottomDockInspectorView.aiBlue.opacity(0.12),
                               FFBottomDockInspectorView.orbFill(isDark: isDark)]
                            : [FFBottomDockInspectorView.orbFill(isDark: isDark),
                               FFBottomDockInspectorView.orbFill(isDark: isDark)],
                        center: .init(x: 0.28, y: 0.22),
                        startRadius: 1,
                        endRadius: 24))
                )
                .overlay(Circle().strokeBorder(FFBottomDockInspectorView.aiOrbBorder, lineWidth: 0.5))
        } else {
            content
        }
    }
}

/// 态 4 ✦ AI 圆钮的原生玻璃层：开态带紫 tint，关态纯 regular；降透明态不挂玻璃。
struct FFInspectorAIOrbGlass: ViewModifier {
    let enabled: Bool
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
        } else if enabled {
            // R00c 第 4 项：同样不叠第二层玻璃，紫调改用半透圆形底表达。
            content
                .background(Circle().fill(FFBottomDockInspectorView.aiPurple
                    .opacity(FFUnifiedDockSurface.aiOrbTintAlpha)))
                .overlay(Circle().strokeBorder(FFBottomDockInspectorView.aiOrbBorder,
                                               lineWidth: 0.5))
        } else {
            content
                .background(Circle().fill(Color.primary.opacity(0.06)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}


// MARK: - L04（Plan 09 · M2）· iPadOS 风格贴边圆弧手柄

/// 缩放手柄的形状：**右下角圆弧与图片圆角同心**，左上收成一个直角三角。
///
/// 为什么不用 `UnevenRoundedRectangle` 裁一个方块：那样手柄外缘与图片圆角是两个
/// 不同半径的弧，交界处必然出现一条硬直的切口（真机读作「贴了一张小卡片」）。
/// 这里直接画「同半径圆弧 + 两条直角边」的三角，视觉上与图片右下角完全贴合。
struct ArcResizeHandleShape: InsettableShape {
    var radius: CGFloat = 10
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = min(radius, min(rect.width, rect.height))
        let box = rect.insetBy(dx: inset, dy: inset)
        var path = Path()
        // 从左上角直角点起笔 → 右上 → 沿圆弧走到右下 → 回到起点。
        path.move(to: CGPoint(x: box.minX, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addArc(center: CGPoint(x: box.maxX - r, y: box.maxY - r),
                    radius: r,
                    startAngle: .degrees(0),
                    endAngle: .degrees(90),
                    clockwise: false)
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> ArcResizeHandleShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}
