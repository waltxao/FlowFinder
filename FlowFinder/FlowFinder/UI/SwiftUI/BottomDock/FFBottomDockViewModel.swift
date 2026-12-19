import SwiftUI
import AppKit

/// Wave 1（2026-12-10）· **窗口级唯一**底坞的状态机与数据真源。
///
/// 与旧实现的根本差别：这里不再是「每张卡片一个 model」。全窗只有**一个**实例，
/// 由 `FFWindowDockOverlayHost` 持有；焦点卡换人时，控制器把能力（`FFDockCapability`）
/// 与载荷（`FFDockPayload`）写进同一份 model，底坞弹簧滑到新卡的停靠槽。
/// 因此「两个底坞同时亮」「28pt 失焦小药丸」这类缺陷在结构上不可能再出现。
///
/// 五态（SSOT 第 2 节）：
/// 1. `focusedIdle`     焦点卡无选中：44pt 胶囊（N 项 · X GB 可用）+ ✦；
/// 2. `focusedSelected` 焦点卡选中态：缩略图主药丸 + 动态圆钮 + ✦；
/// 3. `expanded`        展开详情：**纯实度语义卡面**（禁 `.glassEffect`）；
/// 4. `aiCommand`       ⌘K AI：26pt 规则条 + 6pt + 44pt 输入条（双层间距 >= 10）；
/// 5. `filtering`       ⌘F 原地过滤。
///
/// 旧 `unfocused`（28pt 失焦小药丸）已物理删除：非焦点卡不参与底坞渲染。
public enum FFBottomDockState: String, Equatable {
    case focusedIdle
    case focusedSelected
    case expanded
    case aiCommand
    /// Q03（2026-12-03）· 卡内 ⌘F 原地过滤态：主胶囊原地变成本目录实时过滤条，
    /// 右侧「升格」把当前词与具名目录范围交给独立搜索卡。与 AI 条同级、互斥。
    case filtering
}

/// 底坞**唯一**状态真源（全窗单实例）。
@MainActor
final class FFBottomDockViewModel: ObservableObject {
    // MARK: - 能力与载荷（由控制器按焦点卡写入）

    /// 当前焦点卡的底坞能力。`.none` = 底坞整体隐退（设置 / 插件 / 新建起始页）。
    @Published private(set) var capability: FFDockCapability = .none
    /// 当前焦点卡的载荷快照。
    @Published private(set) var payload: FFDockPayload = .empty
    @Published private(set) var searchTarget: FFSearchDockTarget?

    /// 该能力下底坞是否应在屏（查重 0 勾选 / 同步无差异 / 标签未选 → false）。
    var isRevealed: Bool { payload.shouldReveal(for: capability) }

    // MARK: - 五态

    /// 当前态。写入走 `setState(_:)`，保证互斥字段被一起更新。
    @Published private(set) var state: FFBottomDockState = .focusedIdle

    // MARK: - Q03 原地过滤条

    /// 过滤词（SwiftUI TextField 直接双向绑定，视图不自持 `@State` —— 态切换重建时不会丢字）。
    @Published var filterText: String = ""
    /// 过滤条 placeholder 里的目录名（「在「AI 生图」中筛选…」）。
    @Published var filterDirectoryName: String = ""
    /// 过滤命中的条数（底坞只读展示，不参与判定）。
    @Published var filterMatchCount: Int = 0

    /// 过滤条 placeholder：目录名缺失时退成通用文案，绝不出现「在「」中筛选」这种空引号。
    var filterPlaceholder: String {
        let name = filterDirectoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "在当前目录中筛选…" : "在「\(name)」中筛选…"
    }

    // MARK: - 文案（派生自 payload，不另存一份）

    /// 主标题：文件名 / 「已选中 N 项」/「N 项 · 可用空间」。
    var nameText: String {
        if payload.selectedFiles.count > 0 {
            let n = payload.selectedFiles.count
            return n == 1 ? (payload.selectedFiles[0].name) : "已选中 \(n) 项"
        }
        return countText
    }

    /// 副标题：单选「大小 · 类型」，其余为空。
    var subText: String {
        guard payload.selectedFiles.count == 1, let first = payload.selectedFiles.first else { return "" }
        let sizeText = first.isDirectory ? "" : ByteCountFormatter.string(
            fromByteCount: Int64(first.size), countStyle: .file)
        let kindText = first.isDirectory ? "文件夹" : (first.path as NSString).pathExtension.uppercased()
        return [sizeText, kindText].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 空选文案「N 项 · X GB 可用」。
    ///
    /// `diskFreeText` 已经是**完整短语**（`FFDiskSpaceProvider` 的 `availableSuffixText`
    /// 自带「可用」后缀），这里绝不能再补一个 —— 旧实现拼成「9.0 GB 可用 可用」，
    /// 真机截图一眼可见。判据写成「已含则不再补」，两种来源都安全。
    var countText: String {
        let count = max(0, payload.itemCount)
        guard !payload.diskFreeText.isEmpty else { return "\(count) 项" }
        let free = payload.diskFreeText
        let suffix = free.hasSuffix("可用") ? free : free + " 可用"
        return "\(count) 项 · \(suffix)"
    }

    /// 单色占位图标（无真图标时使用）。
    @Published var iconName: FFIconName = .folder
    /// 系统工作区真图标（文件选中态）。非 nil 时优先于 `iconName`。
    @Published var iconImage: NSImage?
    /// 主强调色。
    @Published var accent: NSColor = FFAccent.current

    // MARK: - 选中态数据

    /// 选中项数量（派生，供视图直接读）。
    var selectedCount: Int { payload.selectedFiles.count }
    /// 选中项真实缩略图（多选最多取前 3 张做叠图）。
    var selectedThumbnails: [NSImage] { payload.selectedThumbnails }
    /// 剪贴板是否有文件（决定「粘贴」圆钮是否滑出）。
    @Published var hasClipboardFiles: Bool = false
    /// 卡宽（pt）：决定 K 档与主药丸可用宽度。
    @Published var cardWidth: CGFloat = 1400
    /// 动作候选过滤结果（由调用方算好布尔后传进来）。
    @Published private(set) var candidates: [FFBottomDockAction] = [.copy, .share]

    // MARK: - 外观

    /// 当前外观是否为深色（由宿主按 effectiveAppearance 写入，视图据此选底色）。
    @Published var isDark: Bool = false

    /// 用户点击 🎞 按钮手动折叠/展开胶片轨的状态。
    ///
    /// 必须独立于 `capability` 存活：`refresh()` 每次都按卡片 `kind` 重算能力，
    /// 如果开关状态存在 `capability` 上，下一次 `refresh()` 立刻把它重置回 `.preview(.media)`，
    /// 按钮就变成「点了没反应」—— 旧实现正是这个死循环。
    @Published var isFilmstripUserHidden: Bool = false
    /// 本地 AI 是否开启（Kill Switch 关闭后 AI 圆钮降级为 ⌕）。
    @Published var localAIEnabled: Bool = true
    /// 态 5 输入框 placeholder（三态：无选中+AI 开 / 无选中+AI 关 / 有选中）。
    var aiPlaceholder: String {
        if payload.selectedFiles.isEmpty {
            return localAIEnabled ? "语义找文件（发票/玻璃）或输「归档」回车…" : "文件名极速搜索…"
        }
        return "针对已选 \(payload.selectedFiles.count) 项输入指令或提问（如「归档」/「改名」）…"
    }
    /// 态 5 上方的 5 枚快速整理规则药丸。
    @Published var aiRules: [FFDockAIRule] = []

    // MARK: - 态 4 展开卡

    /// 态 4 展开卡的展示内容（由 coordinator 从真实 FileEntry 算好传入）。
    @Published var inspectorContent = FFBottomDockInspectorContent()
    /// 态 4 展开卡的缩略图（真实工作区图标 / QuickLook 缩略图）。
    @Published var inspectorThumbnail: NSImage?
    /// 当前展开卡缩略图对应的**路径签名**。
    ///
    /// 异步回填必须校验它：慢盘上取图标可能耗时数秒，期间用户可能已换选中项，
    /// 迟到的图若直接写回，就会在 A 的详情卡上显示 B 的缩略图。
    @Published var inspectorThumbnailPath: String?
    /// 态 4 缩略图边长（64–156，落盘偏好）。
    @Published var inspectorThumbEdge: CGFloat = FFBottomDockInspectorMetrics.defaultThumbEdge
    /// 态 4 已命中的 7 色标签。
    @Published var inspectorActiveTags: Set<String> = []
    /// 态 4 的注释文本。
    @Published var inspectorComment: String = ""
    @Published var commentFeedback = ""
    private(set) var commentRequest = UUID()
    private var commentDrafts: [String: String] = [:]
    private var commentKey: String?

    func beginComment(card: UUID?, path: String?) -> UUID {
        commentRequest = UUID()
        commentKey = path.map { (card?.uuidString ?? "") + ":" + $0 }
        let draft = commentKey.flatMap { commentDrafts[$0] }
        inspectorComment = draft ?? ""
        commentFeedback = draft == nil ? "" : "尚未保存"
        return commentRequest
    }

    func receiveComment(_ value: String, request: UUID) {
        guard request == commentRequest, let key = commentKey, commentDrafts[key] == nil else { return }
        inspectorComment = value
    }

    func editComment(_ value: String, request: UUID) {
        guard request == commentRequest, let key = commentKey else { return }
        commentDrafts[key] = value
        inspectorComment = value
        commentFeedback = "尚未保存"
    }

    func commentSaved() {
        if let key = commentKey { commentDrafts.removeValue(forKey: key) }
        commentRequest = UUID()
        commentFeedback = "已保存"
    }
    /// 态 3/4「移动到…」popover 的目标卡列表。
    @Published var moveTargets: [FFDockMoveTarget] = []

    /// 展开态内容需求高度（由 `FFUnifiedDockMetrics` 的纯函数算，视图与宿主共用一份）。
    func expandedContentHeight(available: CGFloat) -> CGFloat {
        guard state == .expanded else { return dockHeight }
        return FFUnifiedDockMetrics.expandedHeight(forContent: inspectorContent,
                                                  cardWidth: cardWidth,
                                                  thumbEdge: inspectorThumbEdge,
                                                  available: available)
    }

    // MARK: - 派生

    /// 外露槽位序列（D07 纯函数的结果，View 直接 ForEach）。
    ///
    /// 态 1（焦点空闲）的形态是 SSOT 定稿的「44pt 药丸 + ✦」：**只有 AI 圆钮**，
    /// 外加剪贴板有文件时的「粘贴」。拷贝/剪切/删除这些动作在没选中任何东西时没有
    /// 作用对象，挂出来就是一枚点了没反应的死钮 —— 旧实现正是靠 `candidates` 默认值
    /// 把 copy/share 带到了空闲态。
    var slots: [FFBottomDockSlot] {
        if capability == .search {
            return candidates.map(FFBottomDockSlot.action)
        }
        switch state {
        case .aiCommand, .filtering:
            return []
        case .focusedIdle:
            var out: [FFBottomDockSlot] = []
            if exposesPasteOrb { out.append(.action(.paste)) }
            out.append(.ai)
            return out
        case .focusedSelected, .expanded:
            return FFBottomDockSlotMath.slots(cardWidth: cardWidth,
                                              candidates: candidates,
                                              hasClipboardFiles: exposesPasteOrb)
        }
    }

    /// G03C 第 1 项：粘贴圆钮**只在态 2（焦点空闲）**出现。
    var exposesPasteOrb: Bool { state == .focusedIdle && hasClipboardFiles }

    /// 收纳进「…」菜单的动作（AI 条 / 过滤条没有槽位，也就没有溢出菜单）。
    var overflowActions: [FFBottomDockAction] {
        guard capability != .search else { return [] }
        guard state != .aiCommand, state != .filtering else { return [] }
        return FFBottomDockSlotMath.overflowActions(cardWidth: cardWidth,
                                                    candidates: candidates,
                                                    hasClipboardFiles: exposesPasteOrb)
    }

    /// 当前态下的**内容**高度（不含画布）：44 / 76 / 245(自适应)。
    /// 底坞内容高度。
    ///
    /// 双层预览态（胶片轨 + 媒体控制栏）是唯一不能只看 `state` 的形态：
    /// `state` 表达的是「焦点/选中/展开」，说不出这张卡的底坞有几层。
    /// 因此这里先按 `capability` 分叉，其余情况继续以 `FFUnifiedDockMetrics.height(for:)` 为唯一真源。
    var dockHeight: CGFloat {
        if case .preview(.media) = capability {
            return FFUnifiedDockMetrics.previewDoubleDeckHeight
        }
        // **W4B-0.14 修复的 245pt 硬顶**：展开态旧实现恒返回 `expandedHeight`（245），
        // 而详情面板的实际需求随缩略图画布（`inspectorThumbEdge` 可拖到 156pt）与
        // 备注/标签行数增长 —— 拖大或内容变多时会被直接裁掉，用户看不到下半截。
        //
        // P2-5：去掉强制兜底下限 245 —— 宽卡两栏下按内容真实高度自适应收紧（内容少 → 更矮）；
        // 上限 360 保留（底坞不该吃掉半张卡，超高时由面板内部滚动承接）。
        // 唯一的几何来源仍是 `FFBottomDockInspectorMetrics.requiredHeight`，与视图/宿主上报同源。
        if state == .expanded {
            let required = FFBottomDockInspectorMetrics.requiredHeight(
                forWidth: cardWidth,
                content: inspectorContent,
                thumbEdge: inspectorThumbEdge)
            return min(required, FFDockLayoutContract.expandedHeightMax)
        }
        return FFUnifiedDockMetrics.height(for: state)
    }

    /// 宿主高度 = 内容高 + 上下透明画布内衬。
    var hostHeight: CGFloat { dockHeight + FFUnifiedDockMetrics.canvasTopInset
        + FFUnifiedDockMetrics.canvasBottomInset }

    // MARK: - 写入

    /// 写入焦点卡的能力与载荷，并按能力重算五态。
    ///
    /// 单入口：能力与载荷必须**同时**落定，否则会出现「能力是查重卡、载荷还是目录卡」
    /// 这种半帧撕裂（视图会按错误能力取字段，画出一排不存在的圆钮）。
    func apply(capability next: FFDockCapability, payload nextPayload: FFDockPayload, cardID: UUID? = nil) {
        let target = next == .search ? FFSearchDockTarget(cardID: cardID, payload: nextPayload) : nil
        if searchTarget != target { searchTarget = target }
        if capability != next { capability = next }
        if payload != nextPayload { payload = nextPayload }
        refreshDerivedState()
    }

    /// 按当前能力与载荷重算动作候选与「该不该在屏」。
    func refreshDerivedState() {
        // 「移动到…」只在「窗口里有第二张可写目录卡」时才有意义 —— 载荷里如实带这两个布尔，
        // 否则单卡窗口也会挂出一枚点了没目标的箭头（旧实现靠 isCompactDock 猜，猜错就是空动作）。
        let ctx = FFBottomDockSelectionContext(
            selectedCount: payload.selectedFiles.count,
            allWritable: payload.allWritable && !payload.selectedFiles.isEmpty,
            allDeletable: payload.allDeletable && !payload.selectedFiles.isEmpty,
            visibleCardCount: payload.visibleCardCount,
            hasOtherWritableTarget: payload.hasOtherWritableTarget)
        let next: [FFBottomDockAction] = capability == .search
            ? (searchTarget == nil ? [] : [.copy, .share])
            : FFBottomDockSlotMath.candidates(for: ctx)
        if candidates != next { candidates = next }
    }

    /// 切态：互斥字段一起改，避免「AI 条开着但态还是选中」这种撕裂。
    func setState(_ next: FFBottomDockState) {
        guard state != next else { return }
        state = next
    }

    /// 卡宽变化（窗口缩放 / 单双栏切换）。
    func updateCardWidth(_ width: CGFloat) {
        let clamped = max(120, width)
        if cardWidth != clamped { cardWidth = clamped }
    }

    /// 缩略图写入（按路径签名去重：数量相同但文件换了也要刷）。
    func updateThumbnails(_ images: [NSImage], paths: [String]) {
        guard payload.selectedThumbnailPaths != paths || payload.selectedThumbnails.count != images.count else { return }
        payload.selectedThumbnails = images
        payload.selectedThumbnailPaths = paths
    }
}
