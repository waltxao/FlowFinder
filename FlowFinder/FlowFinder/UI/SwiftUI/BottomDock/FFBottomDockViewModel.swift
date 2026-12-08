import SwiftUI
import AppKit

/// D07（2026-11-27）· 底坞五态状态机 —— 底坞唯一的视觉真源。
///
/// 五态与设计稿一一对应：
/// 1. `unfocused`  非焦点卡片：28pt 小药丸，只写「N 项 · X 可用」；
/// 2. `focusedIdle` 焦点卡片无选中：44pt 胶囊，左侧目录信息 + 右侧仅（粘贴?）+ AI；
/// 3. `focusedSelected` 焦点卡片选中态：左侧 176pt 主药丸（缩略图+两行） + 动态圆钮 + AI；
/// 4. `expanded` 展开详情态：向上舒展成详情大卡（AppKit 仍持有几何与内联改名）；
/// 5. `aiCommand` AI 语义搜索/整理态：整条变形为全宽输入条。
///
/// 为什么状态机放在 ViewModel 而不是 View 里：外露槽位序列必须能被单测直接读到，
/// 而 SwiftUI 的 body 不能进 XCTest 断言。
public enum FFBottomDockState: String, Equatable {
    case unfocused
    case focusedIdle
    case focusedSelected
    case expanded
    case aiCommand
    /// Q03（2026-12-03）· 卡内 ⌘F 原地过滤态：主胶囊原地变成本目录实时过滤条，
    /// 右侧「升格」把当前词与具名目录范围交给独立搜索卡。与 AI 条同级、互斥。
    case filtering
}

/// 底坞**收起态药丸**的单一状态真源。
///
/// 覆盖范围说清楚，免得后人对不上代码：
/// - **收起态药丸**（28 / 44pt）：文案 / 图标 / 动作槽位都由这里驱动，SwiftUI 负责画。
/// - **AI 输入条**：整条是有真实 `NSTextField` 焦点与四段约束的输入区，`applyTier`
///   还要与 collapsed / expanded 互斥，仍由 AppKit 承担（见 `setupAICommandBar()`）。
/// - **展开卡 168pt**：含内联改名、标签编辑、权限/扩展属性热区、4 列流动布局，
///   40 余条契约测试锁着它，同样留在 AppKit。
final class FFBottomDockViewModel: ObservableObject {
    // MARK: - 五态

    /// 当前态。写入走 `setState(_:)`，保证互斥字段被一起更新。
    @Published private(set) var state: FFBottomDockState = .unfocused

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

    // MARK: - 文案（既有字段，保持向后兼容）

    /// 主标题：文件名 / 「已选中 N 项」/「N 项 · 可用空间」。
    @Published var nameText: String = ""
    /// 副标题：选中时「大小 · 类型」，其余为空。
    @Published var subText: String = ""
    /// 单色占位图标（无真图标时使用）。
    @Published var iconName: FFIconName = .folder
    /// 系统工作区真图标（文件选中态）。非 nil 时优先于 `iconName`。
    @Published var iconImage: NSImage?
    /// 药丸右侧是否保留「复制到另一栏」圆钮槽位（空选时不显示但**不解除槽位**，
    /// 否则选中/取消时文字会左右跳动 —— 这条是既有 FTToolsBarV2Tests 的契约）。
    @Published var reservesCopySlot: Bool = false
    /// 主强调色（复制圆钮底色）。
    @Published var accent: NSColor = FFAccent.current

    // MARK: - 选中态数据（态 2 / 3）

    /// 选中项数量。
    @Published var selectedCount: Int = 0
    /// 选中项真实缩略图（多选最多取前 3 张做叠图）。
    @Published var selectedThumbnails: [NSImage] = []
    /// T00a（Plan 07）· 缩略图对应的**文件路径签名**。
    ///
    /// 为什么必须有它：旧实现只比 `selectedThumbnails.count != thumbnails.count`，
    /// 于是「单选 A.app → 单选 B.app」（1 != 1 为 false）永远不刷新缩略图，
    /// 真机表现为选中 Typora 后底坞仍显示哔哩哔哩的粉色图标。数量相同不代表内容相同，
    /// 这里用路径序列做主键，路径变了就必须重取图标。
    @Published private(set) var selectedThumbnailPaths: [String] = []
    /// 剪贴板是否有文件（决定「粘贴」圆钮是否滑出）。
    @Published var hasClipboardFiles: Bool = false
    /// 卡宽（pt）：决定 K 档与主药丸可用宽度。
    @Published var cardWidth: CGFloat = 1400
    /// 动作候选过滤结果（由调用方算好布尔后传进来，见 `updateSelection(...)`）。
    @Published private(set) var candidates: [FFBottomDockAction] = [.copy, .share]

    // MARK: - G02（2026-11-29）统一底坞补充状态

    /// 态 1 的项数（非焦点卡片当前目录里的条目数）。
    @Published var unfocusedCount: Int = 0
    /// 态 1 的可用空间文案（如「4.74 GB」）。空串则只写「N 项」。
    @Published var unusedDiskFreeText: String = ""
    /// 态 2 副标题里的目录名（当前聚焦卡的目录）。
    @Published var focusedDirectoryName: String = ""

    /// 当前外观是否为深色（由外壳按 effectiveAppearance 写入，视图据此选 B 档底色）。
    @Published var isDark: Bool = false

    /// 本地 AI 是否开启（Kill Switch 关闭后 AI 圆钮降级为 ⌕）。
    @Published var localAIEnabled: Bool = true
    /// 态 5 输入框 placeholder（三态：无选中+AI 开 / 无选中+AI 关 / 有选中）。
    @Published var aiPlaceholder: String = "语义找文件（发票/玻璃）或输「归档」回车…"
    /// 态 5 上方的 5 枚快速整理规则药丸（文案与顺序与设计稿一致）。
    @Published var aiRules: [FFDockAIRule] = []

    /// 态 4 展开卡的展示内容（由外壳从真实 FileEntry 算好传入）。
    @Published var inspectorContent = FFBottomDockInspectorContent()
    /// 态 4 展开卡的缩略图（真实工作区图标 / QuickLook 缩略图）。
    @Published var inspectorThumbnail: NSImage?
    /// 态 4 缩略图边长（64–156，落盘偏好）。
    @Published var inspectorThumbEdge: CGFloat = FFBottomDockInspectorMetrics.defaultThumbEdge
    /// 态 4 已命中的 7 色标签。
    @Published var inspectorActiveTags: Set<String> = []
    /// 态 4 的注释文本。
    @Published var inspectorComment: String = ""
    /// 态 3/4「移动到…」popover 的目标卡列表。
    @Published var moveTargets: [FFDockMoveTarget] = []

    // MARK: - 派生

    /// 外露槽位序列（D07 纯函数的结果，View 直接 ForEach）。
    ///
    /// G02：态 1（非焦点小药丸）**没有任何槽位** —— 计划原文「绝不显示任何 AI 圆钮」。
    /// 旧实现把槽位算出来了却靠 `hasClipboardFiles && state != .unfocused` 只挡粘贴，
    /// 于是 AI 圆钮照样被画到 28pt 药丸外面。现在从真源处返回空数组，视图想画也没有。
    var slots: [FFBottomDockSlot] {
        guard state != .unfocused else { return [] }
        return FFBottomDockSlotMath.slots(cardWidth: cardWidth,
                                          candidates: candidates,
                                          hasClipboardFiles: exposesPasteOrb)
    }

    /// G03C 第 1 项：粘贴圆钮**只在态 2（焦点空闲）**出现。
    ///
    /// 为什么不在视图里挡：SlotMath 是 K 档与槽位的唯一真源，若只让视图不画，
    /// 溢出菜单与 K 档宽度仍按「多一枚」算，就会出现「药丸算窄了但按钮没画」。
    /// 所以从真源处返回 false —— 态 3 / 态 4 想画也没有槽位，宽度也不预留。
    var exposesPasteOrb: Bool { state == .focusedIdle && hasClipboardFiles }

    /// 收纳进「…」菜单的动作（态 1 没有槽位，也就没有溢出菜单）。
    var overflowActions: [FFBottomDockAction] {
        guard state != .unfocused else { return [] }
        return FFBottomDockSlotMath.overflowActions(cardWidth: cardWidth,
                                                    candidates: candidates,
                                                    hasClipboardFiles: exposesPasteOrb)
    }

    /// 当前态下的宿主高度（G02 起唯一真源 = `FFUnifiedDockMetrics`）。
    ///
    /// 四档互不相等，且全部落在宿主 bounds 内：态 1 = 28、态 2/3 = 44、态 4 = 245、
    /// 态 5 = 76（26 规则条 + 6 间距 + 44 输入条）。旧实现把态 5 的规则条锚在
    /// `topAnchor - 6`（宿主之外），因此被裁切且点不到 —— 高度真源现在由这里统一定义。
    var dockHeight: CGFloat { FFUnifiedDockMetrics.height(for: state) }

    // MARK: - 写入

    /// 一次写入收起态全部字段，避免触发多次重绘。
    func apply(name: String, sub: String, icon: FFIconName,
               iconImage: NSImage?, reservesCopySlot: Bool) {
        if nameText != name { nameText = name }
        if subText != sub { subText = sub }
        if iconName != icon { iconName = icon }
        if self.iconImage !== iconImage { self.iconImage = iconImage }
        if self.reservesCopySlot != reservesCopySlot { self.reservesCopySlot = reservesCopySlot }
    }

    /// 切态：互斥字段一起改，避免「AI 条开着但态还是选中」这种撕裂。
    func setState(_ next: FFBottomDockState) {
        guard state != next else { return }
        state = next
        // 态 5 是输入条，不显示动作圆钮；把候选清空让 slots 只剩 [.overflow] 也不会被画出来。
        if next == .aiCommand { selectedCount = 0 }
    }

    /// 写入选中态：数量 + 缩略图 + 候选过滤上下文。
    ///
    /// 过滤规则本身留在 `FFBottomDockSlotMath.candidates`，这里只负责把
    /// 调用方算好的布尔喂进去 —— 单测因此可以完全脱离文件系统。
    func updateSelection(count: Int,
                        thumbnails: [NSImage],
                        allWritable: Bool,
                        allDeletable: Bool,
                        visibleCardCount: Int,
                        hasOtherWritableTarget: Bool,
                        pluginActions: [FFBottomDockAction] = [],
                        thumbnailPaths: [String] = []) {
        if selectedCount != count { selectedCount = count }
        // T00a：路径签名优先。调用方给了路径时以路径为真源（数量相同但文件换了也要刷）；
        // 老调用方（既有测试）不传路径时退回数量比较，保持 100% 向后兼容。
        let pathsChanged = !thumbnailPaths.isEmpty && selectedThumbnailPaths != thumbnailPaths
        if pathsChanged || selectedThumbnails.count != thumbnails.count {
            selectedThumbnails = thumbnails
            selectedThumbnailPaths = thumbnailPaths
        }
        let context = FFBottomDockSelectionContext(selectedCount: count,
                                                   allWritable: allWritable,
                                                   allDeletable: allDeletable,
                                                   visibleCardCount: visibleCardCount,
                                                   hasOtherWritableTarget: hasOtherWritableTarget,
                                                   pluginActions: pluginActions)
        let next = FFBottomDockSlotMath.candidates(for: context)
        if candidates != next { candidates = next }
    }

    /// 卡宽变化（窗口缩放 / 单双栏切换）。
    func updateCardWidth(_ width: CGFloat) {
        let clamped = max(120, width)
        if cardWidth != clamped { cardWidth = clamped }
    }
}

// MARK: - G02（2026-11-29）统一底坞派生文案

extension FFBottomDockViewModel {
    /// 态 1 文案：「N 项 · X GB 可用」。与 `FFUnifiedDockMetrics.miniPillWidth(text:)` 共用同一出口，
    /// 避免「宽度按 A 串算、显示 B 串」这类漂移。
    var unfocusedText: String {
        let count = max(0, unfocusedCount)
        return unusedDiskFreeText.isEmpty ? "\(count) 项" : "\(count) 项 · \(unusedDiskFreeText) 可用"
    }

    /// 态 2 副标题：目录名 + 一句引导（设计稿 .dock-secondary）。
    var idleSecondary: String {
        focusedDirectoryName.isEmpty
            ? "点击文件查看操作，或点右侧 AI 整理"
            : "\(focusedDirectoryName) · 点击文件查看操作，或点右侧 AI 整理"
    }
}
