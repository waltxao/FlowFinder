import AppKit
import Foundation
import SwiftUI

/// Wave 1 · 底坞的纯值真源与度量。**全窗唯一**一套数值，禁止任何地方再写第二份。
///
/// 数据真源在 `FFBottomDockViewModel`（单实例）；本文件只有：
/// ① 画布缓冲与度量常量；② 规则条收纳纯函数；③ 表面材质 token；④ 回调出口与移动目标。

// MARK: - 画布缓冲

/// 底坞玻璃画布四周的透明内衬。
///
/// 为什么必须在 `GlassEffectContainer` **内部**留：macOS 26 的容器是独立 Metal 合成层，
/// 严格按自身 bounds 裁切内部所有玻璃折射与 `.shadow()`。容器内不留衬，单层柔影仍会被
/// 一刀切平 —— 这是「底缘裁切」反复复发的真元凶。
enum FFDockCanvasBuffer {
    /// 左右与顶部的透明内衬（16pt）。
    static let render: CGFloat = 16
    /// 底部的透明内衬：16pt，与卡片底部 8+8=16pt 净空齐平。
    static let bottomShadow: CGFloat = 16
    /// 单层阴影规格：`radius 6 / y 3` → 物理伸展 9pt。
    static let shadowRadius: CGFloat = 6
    static let shadowOffsetY: CGFloat = 3
    /// 硬不变量：投影伸展必须严格小于底部缓冲，底缘才在数学上零裁切。
    static var shadowReach: CGFloat { shadowRadius + shadowOffsetY }
    static var hasSafeBottomBuffer: Bool { shadowReach < bottomShadow }
}

// MARK: - 度量

/// 底坞尺寸真源（SSOT 逐条对齐）。
enum FFUnifiedDockMetrics {
    /// 主药丸高度（态 1/2/5 输入条 / 6 过滤条同高）。
    static let pillHeight: CGFloat = 44
    /// 态 3 展开卡总高的**基线下限**（契约 245，宿主可用高度不足时按可用高收敛）。
    static var expandedHeight: CGFloat { FFDockLayoutContract.expandedHeight }

    /// 态 3 展开卡的**内容自适应高度**。
    ///
    /// P2-5：取消旧的 245pt 强制下限 —— 内容少时按真实需求收紧，不再硬撑一张空卡；
    /// 视图与宿主上报共用同一份口径，禁止两处各算一次：
    /// 1. 高度 = 内容真实需求 `requiredHeight`（无额外兜底下限）；
    /// 2. **上限** = 宿主给出的可用高度 `available`（不含画布内衬）；
    /// 3. 内容需求大于上限时取上限 —— 卡内字段区保持可滚动，绝不把卡顶穿到宿主之外。
    static func expandedHeight(forContent content: FFBottomDockInspectorContent,
                               cardWidth: CGFloat,
                               thumbEdge: CGFloat,
                               available: CGFloat) -> CGFloat {
        let required = FFBottomDockInspectorMetrics.requiredHeight(forWidth: cardWidth,
                                                                  content: content,
                                                                  thumbEdge: thumbEdge)
        guard available > 1 else { return required }
        return min(required, available)
    }

    /// AI 规则条高度。
    static let ruleStripHeight: CGFloat = 26
    /// **双层玻璃垂直间距（硬门槛 >= 10pt）**。
    ///
    /// 旧值 6 在真机上让规则条与输入栏的玻璃形状几乎相接，读作「一条被压瘪的长条」；
    /// SSOT 定稿 10 —— 两片玻璃的折射边缘各自完整，中间留出一条真正的呼吸带。
    static let ruleStripGap: CGFloat = 10
    /// AI 输入条高度。
    static let aiBarHeight: CGFloat = 44
    /// 态 4 总高 = 26 + 10 + 44 = 80：全部包在宿主 bounds 内，绝不裁切。
    static var aiModeHeight: CGFloat { ruleStripHeight + ruleStripGap + aiBarHeight }

    // MARK: 四边透明画布

    static var canvasHorizontalInset: CGFloat { FFDockCanvasBuffer.render }
    static var canvasTopInset: CGFloat { FFDockCanvasBuffer.render }
    static var canvasBottomInset: CGFloat { FFDockCanvasBuffer.bottomShadow }

    /// 画布总高 = 内容高 + 顶部内衬。
    ///
    /// 底部留白由宿主约束的 bottomBuffer 单独承担 —— 那是画在视图矩形**之外**的投影空间，
    /// 不属于 SwiftUI 布局高度。若把 bottomShadow 也算进来，内容会被推离宿主底边，
    /// 命中区与视觉错位（真机「点不动」根因）。
    static func canvasHeight(for state: FFBottomDockState) -> CGFloat {
        height(for: state) + canvasTopInset
    }

    /// 主药丸最小保底宽度。
    static var minPillWidth: CGFloat { FFBottomDockSlotMetrics.minPillWidth }

    /// 胶片轨道一次最多显示的帧数（窗口滑动，不横向滚动）。
    static let filmstripWindow: Int = 7
    /// 预览卡上层胶片轨高度（缩略图 40 + 上下留白 18）。
    static let filmstripHeight: CGFloat = 58
    /// 预览卡双层底坞总高 = 58 + 10 + 44 = **112**。
    ///
    /// 这个数必须单独存在，不能让 `height(for:)` 按 `state` 猜 ——
    /// `state` 只说「焦点/选中/展开」，说不出「这张卡的底坞是双层」。
    /// 漏了它，双层预览底坞会被算成 44，上层胶片轨直接被宿主顶边截断。
    static var previewDoubleDeckHeight: CGFloat { filmstripHeight + ruleStripGap + pillHeight }
    static let pillLeadingInset: CGFloat = 12
    static var orbSize: CGFloat { FFBottomDockSlotMetrics.buttonSize }
    static let aiOrbSize: CGFloat = 40
    static let orbLayoutPriority: Double = 1
    static let orbGap: CGFloat = 8
    static let thumbSize: CGFloat = 28
    static let inspectorTopRowHeight: CGFloat = 32
    static let inspectorOrbSize: CGFloat = 30
    static let inspectorAISize: CGFloat = 32
    static let pillRadius: CGFloat = pillHeight / 2
    static let cardRadius: CGFloat = 18
    /// 展开大卡的圆角（计划给定 20，连续曲率）。
    ///
    /// 与 `cardRadius`（18，AppKit 侧卡片描边口径）分开存：玻璃形状与描边必须同半径，
    /// 而 18 仍被 `radius(for:)` 等既有出口使用，不能顺手改掉。
    static let expandedGlassRadius: CGFloat = 20

    static func height(for state: FFBottomDockState) -> CGFloat {
        switch state {
        case .focusedIdle, .focusedSelected, .filtering: return pillHeight
        case .expanded: return expandedHeight
        case .aiCommand: return aiModeHeight
        }
    }

    static func radius(for state: FFBottomDockState) -> CGFloat {
        state == .expanded ? cardRadius : pillRadius
    }
}

// MARK: - 规则条收纳规划（纯函数，可单测）

/// 为什么必须是纯函数：这条规则直接决定「会不会退化成横向滚动」。
/// 窄卡必须收纳、宽卡必须全显、任何场景下 `visibleCount + overflowCount == 总数`。
enum FFRuleStripPlanner {
    struct Plan: Equatable {
        var visibleCount: Int
        var overflowCount: Int
        var usedWidth: CGFloat
    }

    static let morePillWidth: CGFloat = 88
    static let pillGap: CGFloat = 6

    static func pillWidth(_ title: String) -> CGFloat {
        let glyphs = title.reduce(CGFloat(0)) { partial, ch in
            partial + (ch.isASCII ? 6.6 : 11.5)
        }
        return ceil(10 + 5 + glyphs + 22)
    }

    static func plan(titles: [String], availableWidth: CGFloat) -> Plan {
        guard !titles.isEmpty else { return Plan(visibleCount: 0, overflowCount: 0, usedWidth: 0) }
        var used: CGFloat = 0
        var fit = 0
        for title in titles {
            let need = (fit == 0 ? 0 : pillGap) + pillWidth(title)
            if used + need > availableWidth { break }
            used += need
            fit += 1
        }
        // 一条都放不下时也必须显示第一条（宁可轻微溢出，也不出现空条）。
        if fit == 0 { fit = 1; used = pillWidth(titles[0]) }
        let overflow = titles.count - fit
        guard overflow > 0 else {
            return Plan(visibleCount: fit, overflowCount: 0, usedWidth: used)
        }
        var visible = fit
        while visible > 1,
              used + pillGap + morePillWidth > availableWidth {
            visible -= 1
            used -= pillGap + pillWidth(titles[visible])
        }
        return Plan(visibleCount: visible,
                    overflowCount: titles.count - visible,
                    usedWidth: used + pillGap + morePillWidth)
    }
}

// MARK: - 表面材质

/// 底坞材质 token。
enum FFUnifiedDockSurface {
    static let glassAlpha: CGFloat = 0.68
    static let lightAlpha: CGFloat = glassAlpha
    static let darkAlpha: CGFloat = glassAlpha

    /// **唯一**玻璃容器间距（SSOT 定稿 4）。
    ///
    /// 旧值 8 让同一条底坞里的药丸与圆钮之间留出一段没有玻璃覆盖的空隙，
    /// 相邻玻璃的融合桥拉不出连续的折射；4 是「相邻件仍各自成形、彼此又不断开」的临界值。
    static let glassContainerSpacing: CGFloat = 4

    /// 展开卡实底不透明度。
    ///
    /// 为什么必须有它：`.glassEffect` 只提供模糊、不提供底色不透明度 —— 真机上 245pt
    /// 展开卡正下方就是文件列表，列表行文字会从卡面**透上来**，与卡内字段读作「两页纸叠印」。
    /// SSOT 定稿：展开卡是**内容面板层**，禁用 `.glassEffect`，改用高实度语义表面。
    static let expandedSurfaceAlpha: CGFloat = 0.94

    /// AI 圆钮的轻紫 tint 透明度（硬上限 <= 0.14）。
    static let aiOrbTintAlpha: CGFloat = 0.14

    /// 展开卡语义表面（浅色 #FFFFFF / 深色 #22262F）。
    static func expandedSurfaceColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(34.0 / 255.0, 38.0 / 255.0, 47.0 / 255.0,
                                        alpha: expandedSurfaceAlpha)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: expandedSurfaceAlpha)
    }

    /// 展开卡 1pt 语义描边。
    static func expandedEdgeColor(isDark: Bool) -> NSColor {
        if isDark { return NSColor.white.withAlphaComponent(0.14) }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.12)
    }

    static func baseColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(23.0 / 255.0, 28.0 / 255.0, 38.0 / 255.0, alpha: darkAlpha)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: lightAlpha)
    }

    static func labelColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(248.0 / 255.0, 250.0 / 255.0, 252.0 / 255.0, alpha: 0.94)
        }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.92)
    }

    static func secondaryLabelColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(203.0 / 255.0, 213.0 / 255.0, 225.0 / 255.0, alpha: 0.74)
        }
        return FFDesign.Color.srgb(51.0 / 255.0, 65.0 / 255.0, 85.0 / 255.0, alpha: 0.72)
    }

    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func channel(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
            + 0.7152 * channel(rgb.greenComponent)
            + 0.0722 * channel(rgb.blueComponent)
    }

    static func composited(_ color: NSColor, over backdrop: NSColor) -> NSColor {
        let fg = color.usingColorSpace(.sRGB) ?? color
        let bg = backdrop.usingColorSpace(.sRGB) ?? backdrop
        let a = max(0, min(1, fg.alphaComponent))
        return FFDesign.Color.srgb(fg.redComponent * a + bg.redComponent * (1 - a),
                                   fg.greenComponent * a + bg.greenComponent * (1 - a),
                                   fg.blueComponent * a + bg.blueComponent * (1 - a),
                                   alpha: 1)
    }

    static func effectiveBase(isDark: Bool) -> NSColor {
        let backdrop = isDark
            ? FFDesign.Color.srgb(11.0 / 255.0, 15.0 / 255.0, 22.0 / 255.0, alpha: 1)
            : FFDesign.Color.srgb(0.95, 0.96, 0.98, alpha: 1)
        return composited(baseColor(isDark: isDark), over: backdrop)
    }

    static func contrastRatio(isDark: Bool) -> CGFloat {
        let l1 = relativeLuminance(effectiveBase(isDark: isDark))
        let l2 = relativeLuminance(labelColor(isDark: isDark))
        let hi = max(l1, l2), lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: 圆钮材质

    enum OrbMaterial: Equatable {
        case nativeGlass
        case solidFallback
    }

    static func orbMaterial(reduceTransparency: Bool) -> OrbMaterial {
        reduceTransparency ? .solidFallback : .nativeGlass
    }

    /// 圆钮实底回退色（「降低透明度」时才用）。
    static func orbBaseColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(34.0 / 255.0, 40.0 / 255.0, 54.0 / 255.0, alpha: 0.68)
        }
        return FFDesign.Color.srgb(1, 1, 1, alpha: 0.68)
    }

    static func orbRingColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(0, 0, 0, alpha: 0.35)
        }
        return FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.14)
    }
}

// MARK: - 移动到… 的目标卡

enum FFDockMoveTargetGroup: String, Equatable {
    case visible
    case stacked

    var title: String {
        switch self {
        case .visible: return "同屏可见"
        case .stacked: return "轨道堆叠"
        }
    }
}

struct FFDockMoveTarget: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let group: FFDockMoveTargetGroup

    init(path: String, name: String, detail: String = "",
         group: FFDockMoveTargetGroup = .visible) {
        self.id = path
        self.name = name
        self.detail = detail
        self.group = group
    }
}

struct FFDockAIRule: Identifiable, Equatable {
    var id: String { action.rawValue }
    let title: String
    let action: FFQuickOrganizeAction
    let isAI: Bool
}

// MARK: - 回调出口

/// 与某一帧底坞一起捕获。不能在动作回调里重新从活动目录推断目标。
struct FFSearchDockTarget: Equatable {
    let cardID: UUID
    let path: String

    init?(cardID: UUID?, payload: FFDockPayload) {
        guard let cardID, payload.selectedFiles.count == 1,
              let path = payload.selectedFiles.first?.path, path.hasPrefix("/") else { return nil }
        self.cardID = cardID
        self.path = path
    }

    @MainActor
    func resolve(focus: UUID?, model: FFBottomDockViewModel, box: FFDockPayloadBox?) -> String? {
        guard focus == cardID, model.capability == .search, model.searchTarget == self,
              let box, box.payload.selectedFiles.map(\.path) == [path],
              box.searchSelectedPath?() == path, FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }
}

enum FFSearchDockAction {
    case expand, preview, locate, file(FFBottomDockAction)
}

/// 底坞的全部业务出口。视图只发事件，业务由窗口级宿主（MainWindowController）决定。
///
/// **必须是引用类型（class）**：`NSHostingView(rootView:)` 在 init 时会把当刻的闭包
/// 按值拷进视图；若是 struct，之后 `host.callbacks = make()` 只改了宿主那一份，
/// SwiftUI 里那份永远是空实现 —— 真机表现就是「点了完全没反应」。
@MainActor
final class FFBottomDockV2Callbacks {
    init() {}

    /// 点击主药丸 → 展开详情大卡。
    var expand: () -> Void = {}
    /// 展开态「收起详情」→ 收回胶囊。
    var collapse: () -> Void = {}
    /// 动作圆钮（复制 / 剪切 / 移动到 / 删除 / 分享 / 重命名）。
    var action: (FFBottomDockAction) -> Void = { _ in }
    var searchAction: (FFSearchDockTarget, FFSearchDockAction) -> Void = { _, _ in }
    var locateResult: () -> Void = {}

    /// 搜索按钮捕获渲染时的卡和路径；即使焦点随后移回目录，旧回调也不会变成目录操作。
    func forSelection(in model: FFBottomDockViewModel) -> FFBottomDockV2Callbacks {
        guard model.capability == .search else { return self }
        let scoped = FFBottomDockV2Callbacks()
        guard let target = model.searchTarget else { return scoped }
        scoped.expand = { [searchAction] in searchAction(target, .expand) }
        scoped.locateResult = { [searchAction] in searchAction(target, .locate) }
        scoped.openPreviewCard = { [searchAction] _, _ in searchAction(target, .preview) }
        scoped.action = { [searchAction] action in searchAction(target, .file(action)) }
        scoped.collapse = collapse
        scoped.thumbEdgeChange = thumbEdgeChange
        return scoped
    }
    /// 打开 AI 命令条 / 关闭。
    var openAI: () -> Void = {}
    var closeAI: () -> Void = {}
    /// AI 输入变化 / 回车提交 / 规则药丸。
    var aiQueryChange: (String) -> Void = { _ in }
    var aiSubmit: (String) -> Void = { _ in }
    var aiRule: (FFQuickOrganizeAction) -> Void = { _ in }
    /// 卡内原地筛选：实时过滤 / 升格为搜索卡 / Esc 退出。
    var filterChange: (String) -> Void = { _ in }
    var filterPromote: () -> Void = {}
    var filterDismiss: () -> Void = {}
    /// 展开卡：缩略图单击开预览卡 / 改名 / 切标签 / 提交注释 / 移动目标 / 选其他文件夹。
    var openPreviewCard: ([String], Int) -> Void = { _, _ in }
    var rename: (String) -> Void = { _ in }
    var toggleTag: (String) -> Void = { _ in }
    var commitComment: (String) -> Void = { _ in }
    var moveTo: (String) -> Void = { _ in }
    var chooseFolder: () -> Void = {}
    /// ✦ 圆钮右键 → Kill Switch。
    var killSwitch: () -> Void = {}
    /// 展开卡缩略图边长改变（持久化）。
    var thumbEdgeChange: (CGFloat) -> Void = { _ in }

    /// 查重卡：红色「移入废纸篓」主胶囊。
    var trashMarked: () -> Void = {}
    /// 同步卡：开始比对 / 执行同步。
    var syncCompare: () -> Void = {}
    var syncExecute: () -> Void = {}
    /// 标签工作台：批量运行 / 合并 / 删除。
    var tagRun: () -> Void = {}
    var tagDelete: () -> Void = {}
    /// 预览卡：上一张 / 下一张 / 胶片显隐 / 旋转 / 外部打开。
    var previewStep: (Int) -> Void = { _ in }
    var previewToggleFilmstrip: () -> Void = {}
    var previewRotate: () -> Void = {}
    var previewOpenExternal: () -> Void = {}
}
