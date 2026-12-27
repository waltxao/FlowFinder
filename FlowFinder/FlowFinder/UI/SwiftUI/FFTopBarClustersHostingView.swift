import SwiftUI
import AppKit
import Defaults

/// 1126 计划 T06 · 顶栏玻璃簇的 AppKit 挂载壳。
///
/// 为什么需要壳：`FFGlobalTopBar` 的布局、点击区域解析与既有测试全部按 NSView 语义写，
/// 而玻璃簇要交给 SwiftUI 才能拿到 macOS 26 的原生 `glassEffect`。
/// 壳子只做四件事：① 声明自己属于 `.panel` 区域（否则顶栏的 `.title` 会把点击
/// 当成拖窗口吞掉）；② 把 SwiftUI 按钮回调转发给顶栏；③ 提供一个 AppKit 锚点矩形给菜单；
/// ④ **暴露 SwiftUI 内容的真实固有宽度**——布局必须按它定宽，绝不能用旧 26pt 圆钮的
/// 算术宽度去框死宿主（那样 SwiftUI 内容会被压缩，左右簇与药丸轨对不齐）。
///
/// 2026-11-26 真机缺陷与修法（垂直错位 13pt，两轮才收口）：
/// 首版把 `hosting` 用 4 条 Auto Layout 约束钉到四边，`hosting.fittingSize` 报 56pt 而
/// SwiftUI 内容只有 30pt，NSHostingView 把内容垂直居中到 56pt 里 → 差 13pt。
/// 第二版改成「不约束 + `layout()` 里 `hosting.frame = bounds` 精确铺满」——**仍然差 13pt**。
/// 真正根因：本窗是 `fullSizeContentView`，顶栏紧贴标题栏，NSHostingView 默认把
/// `safeAreaInsets.top`（≈28pt 标题栏）当成不可绘制区；宿主只有 30pt 高，
/// SwiftUI 内容于是从 y=28 开始画，中线被推低约 14pt。
/// 终解：`hosting.safeAreaRegions = []`（macOS 13+）关掉安全区参与布局，
/// 内容才严格填满宿主 bounds。**只改 frame 不改 safeAreaRegions 是没有用的**。
/// Plan 10C-R3 · D1：玻璃宿主的**持久化内容盒**。
///
/// 为什么需要它：旧实现每次刷新都写 hosting.rootView 新值，那会让 `NSHostingView`
/// 整树重建并在 AppKit 的 `layout()` 同步栈里回调 `_postWindowNeedsUpdateConstraints`，
/// macOS 26/27 的 Display Cycle 直接把它升级成不可恢复异常（0.8.1-26120916 崩溃栈铁证）。
/// 盒子的做法是：`NSHostingView` 的 rootView 只在 init 里赋一次，之后所有刷新都是
/// 「改盒子的 @Published 值」——SwiftUI 自己 diff，绝不重灌整棵树。
@MainActor final class FFHostingContentBox<Content: View>: ObservableObject {
    @Published var content: Content
    init(_ content: Content) { self.content = content }
}

/// 盒子的读取层：SwiftUI 订阅盒子，盒子一变就地重算 body。
struct FFHostingBoxView<Content: View>: View {
    @ObservedObject var box: FFHostingContentBox<Content>
    var body: some View { box.content }
}

class FFGlassHostingView<Content: View>: NSView, FFRegionAware {

    /// 顶栏本身是 `.title`（可拖窗口），但里面的按钮必须自己消费点击。
    var ffRegion: FFRegion { .panel }
    /// 药丸轨等父视图分配的固定尺寸宿主，不向 Auto Layout 汇报固有尺寸。
    var reportsIntrinsicSize: Bool { true }

    /// 唯一的可变内容真源（见 `FFHostingContentBox` 的类型注释）。
    private let box: FFHostingContentBox<Content>
    /// 最近一次写入的内容副本：供离屏测量台向 SwiftUI 同步问自然尺寸。
    private(set) var currentContent: Content
    /// P1：当前内容的量宽结果缓存。仅内容真实改变 / 重置时失效，禁止在 layout 高频读取路径上重建离屏探测视图。
    private var cachedMeasuredSize: CGSize?
    /// 只构造一次的宿主：类型固定为「读盒子的视图」，因此永远不需要换 rootView。
    private let hosting: NSHostingView<FFHostingBoxView<Content>>

    init(rootView: Content) {
        let box = FFHostingContentBox(rootView)
        self.box = box
        self.currentContent = rootView
        self.cachedMeasuredSize = nil
        hosting = NSHostingView(rootView: FFHostingBoxView(box: box))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 关键：绝不用 Auto Layout 约束钉 hosting（会引入 26pt 的额外固有高度），
        // 直接按 bounds 铺满，让 SwiftUI 内容严格占满宿主的 30pt 带。
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        // 只开「固有尺寸」这一项：不依赖 Auto Layout 约束，但保留 intrinsicContentSize，
        // 否则 fittingWidth 恒为 0（踩过：sizingOptions = [] 会把固有尺寸测量一起关掉，
        // 表现为宿主宽度 0、玻璃簇跑出宿主与红绿灯重叠）。
        hosting.sizingOptions = [.intrinsicContentSize]
        // 关键中的关键：本窗 fullSizeContentView，顶栏贴着标题栏，NSHostingView 默认
        // 按 safeAreaInsets.top(≈28pt) 让出不可绘制区，30pt 宿主里内容就被整体推低。
        // 关掉 safeAreaRegions 才真正做到「SwiftUI 内容 = 宿主 bounds」。
        hosting.safeAreaRegions = []
        // M5（Plan 09.1）· 玻璃越界绘制的唯一正确位置。
        //
        // 顶栏控制带 30pt、圆钮 26/30pt，玻璃的边缘折射与外投影天然要画到内容矩形
        // 之外一点点。第一版试图在 SwiftUI 侧用 .padding(.vertical, 2) 留呼吸带，
        // 结果内容高度变成 34pt，直接撞红「内容高度必须 == 30pt 控件带」的硬契约
        // （FFTopBarV081Tests.testClusterHostContentHeightMatchesControlBand），
        // 而且宿主仍按 30pt 摆位，玻璃反而被压回。
        // 正解是让布局高度保持 30pt、只放开裁切：宿主与内层 NSHostingView 都不裁，
        // 玻璃就能在宿主矩形之外自然衰减。侧栏卡片宿主（FFSidebarHostingView）同理。
        wantsLayer = true
        layer?.masksToBounds = false
        hosting.wantsLayer = true
        hosting.layer?.masksToBounds = false
        addSubview(hosting)
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("FFGlassHostingView 不支持 IB 初始化")
    }

    override var isOpaque: Bool { false }

    /// 可选命中穿透判定（入参为本视图本地坐标）：返回 true 时 `hitTest` 返回 `nil`，
    /// 让透明留白（如侧边栏顶部红绿灯与 `◧` 之间的空白）穿透回 `FFGlobalTopBar(.title)` 触发拖窗。
    var shouldPassThroughHitTest: ((NSPoint) -> Bool)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        if let shouldPassThroughHitTest {
            let local = superview.map { convert(point, from: $0) } ?? point
            if shouldPassThroughHitTest(local) {
                return nil
            }
        }
        return super.hitTest(point)
    }

    override func layout() {
        super.layout()
        hosting.frame = bounds
    }

    /// 等值守卫：内容与上次相同直接返回；真正改变才写盒、失效量宽缓存、排固有尺寸更新。
    /// 调用方已是 SwiftUI 值类型，Equatable 内容比较避免每帧重灌。
    func update(rootView: Content) {
        guard !Self.isSameContent(currentContent, rootView) else { return }
        currentContent = rootView
        cachedMeasuredSize = nil
        box.content = rootView
        if reportsIntrinsicSize { scheduleIntrinsicRefresh() }
    }

    /// `FFPillRailSwiftUIView` 的悬停/拖拽字段均为 Equatable；普通 Content 回退为总是刷新，
    /// 以保持非轨顶栏的窄态/展开态即时生效。
    private static func isSameContent(_ current: Content, _ next: Content) -> Bool {
        if let lhs = current as? FFPillRailSwiftUIView, let rhs = next as? FFPillRailSwiftUIView {
            return lhs.geometryEquals(rhs)
        }
        // 簇视图含闭包/状态，值等值比较不适合作为刷新守卫；保留原每次刷新路径。
        return false
    }

    /// 首帧兜底宽：NSHostingView 还没跑完布局时会报 0，
    /// 一旦出现过非零值就记下来，避免「首帧 0 宽 → 玻璃簇溢出宿主」。
    ///
    /// **注意语义已收紧（Plan 10C-R3 · D1）**：这里不再是「历史峰值」而是「回退保险」。
    /// 旧实现拿它当 forever-max 用，只要出现过一次大值就永久锁死 —— 那正是
    /// 「切到起始页后 ◧ 仍按 134pt 居中、右飘 20–110pt」的成因：内容明明缩了，
    /// 宿主却按旧峰值定宽。现在主判据是**当前内容的实测自然宽**，这份缓存只在
    /// 「实测拿到 0」（首帧 / 内容尚未提交）时兜底。
    private var measuredFirstWidth: CGFloat = 0
    /// 最近一次已量到的宽度（异步刷新期间稳定返回上一拍，避免宿主被压成 0）。
    private var lastKnownWidth: CGFloat = 0

    /// SwiftUI 玻璃簇的真实固有宽度（向上取整，避免 0.3pt 的累积缝隙）。
    /// 布局唯一入口：宿主宽度必须 >= 这个值，否则内容会被 SwiftUI 压缩变形。
    var fittingWidth: CGFloat {
        // 切出目录后导航簇可完全为空，不能沿用最后一次非零量宽。
        if let nav = currentContent as? FFTopBarLeftClusterView, !nav.showsSidebarToggle,
           FFTopBarLeftClusterLayout.plannedItems(for: nav.descriptor).dropFirst().isEmpty {
            return 0
        }
        guard reportsIntrinsicSize else { return bounds.width }
        if let cachedMeasuredSize, cachedMeasuredSize.width > 0 {
            return cachedMeasuredSize.width
        }
        if pendingIntrinsicRefresh {
            return max(lastKnownWidth, measuredFirstWidth)
        }
        // 绝不在此同步栈内触发 hosting 的 layoutSubtreeIfNeeded()：
        // 本方法由 FFGlobalTopBar.layout() 调用，同步重排 NSHostingView 会引发 Display Cycle
        // 重入（点 + 新建起始页时左簇描述符变化 → resetMeasuredWidth → 卡死）。
        // 只读 intrinsicContentSize / fittingSize（或上一拍缓存），刷新交给异步 scheduleIntrinsicRefresh。
        let intrinsicWidth = ceil(max(0, max(hosting.intrinsicContentSize.width,
                                             hosting.fittingSize.width)))
        if intrinsicWidth > 0 {
            cachedMeasuredSize = CGSize(width: intrinsicWidth, height: ceil(cachedMeasuredSize?.height ?? 0))
            if measuredFirstWidth == 0 { measuredFirstWidth = intrinsicWidth }
            lastKnownWidth = intrinsicWidth
            return intrinsicWidth
        }
        if reportsIntrinsicSize { scheduleIntrinsicRefresh() }
        return max(measuredFirstWidth, bounds.width > 1 ? bounds.width : 0)
    }

    /// Q03 / Plan 10C-R3 · D1：把首帧兜底宽清零。
    ///
    /// 现语义：`fittingWidth` 已改为「以当前内容实测为准、可增可减」，因此这条清零
    /// 不再承担「解除永久峰值」的职责（那部分根因已随判据改写消失），只负责让
    ///「内容还没提交」的瞬间重新按新内容建立兜底值。
    /// 副作用必须仍出栈：`invalidateIntrinsicContentSize()` / `needsLayout` 会召回
    /// 约束更新，而调用方（`setContextDescriptor` / `setSearchExpanded`）常在布局链上。
    func resetMeasuredWidth() {
        measuredFirstWidth = 0
        cachedMeasuredSize = nil
        if reportsIntrinsicSize { scheduleIntrinsicRefresh() }
    }

    /// SwiftUI 玻璃簇的真实固有高度（诊断 / 垂直对齐断言用）。
    /// 注意这是 **SwiftUI 内容** 的高度，不是宿主高度——宿主高度由顶栏布局给定。
    var fittingHeight: CGFloat {
        guard reportsIntrinsicSize else { return bounds.height }
        if let cachedMeasuredSize, cachedMeasuredSize.height > 0 {
            return cachedMeasuredSize.height
        }
        let intrinsic = hosting.intrinsicContentSize.height
        let fitting = hosting.fittingSize.height
        let fallback = ceil(max(intrinsic, fitting))
        if fallback > 0 {
            cachedMeasuredSize = CGSize(width: ceil(cachedMeasuredSize?.width ?? 0), height: fallback)
            return fallback
        }
        return max(hosting.intrinsicContentSize.height, 0)
    }

    /// 滚轮回调：宿主自己转发给上层（药丸轨靠它做横向滚动）。
    var onScrollWheel: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true { return }
        super.scrollWheel(with: event)
    }

    /// 换内容（侧栏展开态 / 总览激活态变化时刷新图标与高亮）。
    ///
    /// Plan 10C-R3 · D1：**只写盒子**，绝不碰 `hosting.rootView`。
    /// 固有尺寸的失效也一并挪出当前调用栈：本方法会在 `PaneTabs.layout()` /
    /// `FFPillRailView.layout()` 的同步栈内被调用，若当场 `invalidateIntrinsicContentSize()`
    /// 或 `needsLayout = true`，就会形成 `layout() → update() → needsLayout` 的重入环，
    /// 正是崩溃栈里 `_postWindowNeedsLayout` 的来源。
    /// 写盒子的唯一底层出口。`cachedMeasuredSize` 仅在内容实际变化时失效。
    func applyContent(_ content: Content) {
        currentContent = content
        cachedMeasuredSize = nil
        box.content = content
        if reportsIntrinsicSize { scheduleIntrinsicRefresh() }
    }

    /// P2：药丸轨固定宽度，写盒不得向 Auto Layout 排 any 刷新。
    func applyContentWithoutIntrinsicRefresh(_ content: Content) {
        currentContent = content
        cachedMeasuredSize = nil
        box.content = content
    }

    /// 是否已排队一次「runloop 尾部的固有尺寸刷新」（去重，多次 update 只排一次）。
    private var pendingIntrinsicRefresh = false

    /// 把固有尺寸刷新推到下一拍：调用栈之外再量宽，彻底断开 Display Cycle 重入。
    private func scheduleIntrinsicRefresh() {
        guard !pendingIntrinsicRefresh else { return }
        pendingIntrinsicRefresh = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingIntrinsicRefresh = false
            // 异步下一拍才驱动 NSHostingView 本地布局：已完全脱离外层 layout() 同步栈，
            // 不会重入 Display Cycle，同时保证新描述符的量宽能真正更新。
            self.cachedMeasuredSize = nil
            self.hosting.needsLayout = true
            self.hosting.layoutSubtreeIfNeeded()
            let refreshed = ceil(max(0, max(self.hosting.intrinsicContentSize.width,
                                             self.hosting.fittingSize.width)))
            if refreshed > 0 {
                self.cachedMeasuredSize = CGSize(width: refreshed,
                                                 height: ceil(self.hosting.intrinsicContentSize.height))
                self.lastKnownWidth = refreshed
                if self.measuredFirstWidth == 0 { self.measuredFirstWidth = refreshed }
            }
            self.invalidateIntrinsicContentSize()
            self.needsLayout = true
            self.superview?.needsLayout = true
        }
    }

    /// 测试钩子：本壳声明的区域（必须 .panel，绝不能被当成拖窗口区）。
    var regionForTesting: FFRegion { ffRegion }

    /// 菜单弹出锚点：用本壳的屏幕矩形（SwiftUI 内部给不出稳定 NSView）。
    func menuAnchorRect() -> NSRect {
        guard let window else { return convert(bounds, to: nil) }
        let inWindow = convert(bounds, to: nil)
        return window.convertToScreen(inWindow)
    }
}

// MARK: - 兼容别名

/// 顶栏左右玻璃簇的宿主（沿用旧名，避免打断既有调用点与测试）。
typealias FFTopBarClustersHostingView<Content: View> = FFGlassHostingView<Content>

// MARK: - 02 专项：顶栏 / 「更多」共用的栏数切换与侧边栏选中态子视图

/// 顶栏右侧 1/2/3 栏手动切换分段胶囊（窗宽不足 2 栏隐藏整枚胶囊，不足 3 栏隐藏第 3 栏）。
struct FFTopBarColumnSwitcherCapsule: View {
    let effectiveColumns: Int
    let maxAllowedColumns: Int
    let isEditingTopBar: Bool
    let onSelectColumns: (Int) -> Void

    static func options(for capacity: Int) -> [Int] {
        capacity >= 2 ? Array(1...min(4, capacity)) : []
    }

    private var visibleCounts: [Int] { Self.options(for: maxAllowedColumns) }

    var body: some View {
        if !visibleCounts.isEmpty {
            HStack(spacing: 2) {
                ForEach(visibleCounts, id: \.self) { count in
                    let isSelected = count == effectiveColumns
                    let symbol = count == 1 ? "rectangle" : (count == 2 ? "rectangle.split.2x1" : "rectangle.split.3x1")
                    Button(action: {
                        guard !isEditingTopBar else { return }
                        onSelectColumns(count)
                    }) {
                        Group {
                            if count == 4 {
                                HStack(spacing: 1) {
                                    ForEach(0..<4, id: \.self) { _ in
                                        RoundedRectangle(cornerRadius: 0.8, style: .continuous).stroke(lineWidth: 0.9)
                                            .frame(width: 3, height: 10)
                                    }
                                }
                            } else {
                                Image(systemName: symbol).fontWeight(.semibold)
                            }
                        }
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .frame(width: 24, height: 22)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("\(count) 栏视图")
                    .accessibilityIdentifier("topBar.columns.\(count)")
                }
            }
            .padding(.horizontal, 3)
            .frame(height: FFGlassMetrics.toolbarControlHeight)
            .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
        }
    }
}

/// 「更多 (⋯)」面板中的视图栏数行（手动收纳或窄窗自动折叠时显示，支持直接切换与拖回顶栏）。
struct FFMoreColumnSwitcherRow: View {
    let isAutoFolded: Bool
    let effectiveColumns: Int
    let maxAllowedColumns: Int
    let onSelectColumns: (Int) -> Void
    let onRestoreToTopBar: () -> Void

    @ObservedObject private var accentStore = FFAccentStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @State private var hoveredOption: Int?

    private var visibleCounts: [Int] { FFTopBarColumnSwitcherCapsule.options(for: maxAllowedColumns) }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.split.3x1")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FFSettingsQuickPopover.readableIconColor(isDark: colorScheme == .dark))
                .frame(width: 16)
            HStack(spacing: 8) {
                Text("视图栏数").font(.system(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                if visibleCounts.isEmpty {
                    Text("窗宽仅容 1 栏")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    columnButtons
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isAutoFolded {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FFSettingsQuickPopover.readableIconColor(isDark: colorScheme == .dark).opacity(isHovered ? 0.95 : 0.55))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .draggable(FFTopBarCustomItem.columns.dragToken) {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.split.3x1")
                                .font(.system(size: 11, weight: .semibold))
                            Text("视图栏数")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule(style: .continuous).fill(.regularMaterial))
                    }
                    .help("按住把手拖到顶栏恢复为独立按钮，或右键放回顶栏")
                    .accessibilityLabel("拖动 视图栏数")
                    .animation(.easeOut(duration: 0.14), value: isHovered)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? Color.primary.opacity(0.06) : Color.clear))
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            if !isAutoFolded {
                Button("放回顶栏", action: onRestoreToTopBar)
            }
        }
    }

    private var columnButtons: some View {
        HStack(spacing: 2) {
            ForEach(visibleCounts, id: \.self) { count in
                let isActive = count == effectiveColumns
                let isOptionHovered = hoveredOption == count
                let symbol = count == 1 ? "rectangle" : (count == 2 ? "rectangle.split.2x1" : "rectangle.split.3x1")
                Button {
                    onSelectColumns(count)
                } label: {
                    Group {
                        if count == 4 {
                            HStack(spacing: 1) {
                                ForEach(0..<4, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 0.8, style: .continuous).stroke(lineWidth: 0.9).frame(width: 3, height: 10)
                                }
                            }
                        } else { Image(systemName: symbol).fontWeight(.semibold) }
                    }
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(
                            isActive
                                ? Circle().fill(Color(nsColor: accentStore.color).opacity(0.92))
                                : Circle().fill(isOptionHovered ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .foregroundStyle(isActive
                                         ? Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color))
                                         : Color.primary)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredOption = count } else if hoveredOption == count { hoveredOption = nil }
                }
                .animation(.easeOut(duration: 0.14), value: hoveredOption)
                .help("\(count) 栏视图")
            }
        }
        .padding(2)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: effectiveColumns)
        .accessibilityLabel("视图栏数")
    }
}

/// 外观模式符号：浅色用太阳、深色用月亮、跟随系统用圆润粗体「A」。
struct FFAppearanceModeGlyph: View {
    let mode: AppearanceMode
    var size: CGFloat = 12
    var isSelected: Bool = false

    var body: some View {
        switch mode {
        case .light:
            Image(systemName: "sun.max.fill")
                .font(.system(size: size, weight: isSelected ? .semibold : .regular))
        case .dark:
            Image(systemName: "moon.fill")
                .font(.system(size: size, weight: isSelected ? .semibold : .regular))
        case .system:
            Text("A")
                .font(.system(size: size, weight: isSelected ? .bold : .semibold, design: .rounded))
        }
    }
}

/// 顶栏右侧外观控件：收起态为 30×30 圆钮（显示当前态图标），点击原地展开为 84pt 三态胶囊并向左避让。
struct FFTopBarAppearanceSwitcherCapsule: View {
    static let expandedWidth: CGFloat = 84

    let currentMode: AppearanceMode
    var isExpanded: Bool = false
    let isEditingTopBar: Bool
    var onToggleExpand: () -> Void = {}
    let onSelectMode: (AppearanceMode) -> Void

    private static let modes: [(mode: AppearanceMode, tooltip: String, id: String)] = [
        (.light, "浅色模式", "topBar.appearance.light"),
        (.dark, "深色模式", "topBar.appearance.dark"),
        (.system, "跟随系统外观", "topBar.appearance.system"),
    ]

    private var currentTooltip: String {
        switch currentMode {
        case .light: return "外观：浅色（点击切换）"
        case .dark: return "外观：深色（点击切换）"
        case .system: return "外观：跟随系统（点击切换）"
        }
    }

    var body: some View {
        let controlSize = FFGlassMetrics.toolbarControlHeight
        ZStack(alignment: .trailing) {
            if isExpanded {
                HStack(spacing: 2) {
                    ForEach(Self.modes, id: \.id) { entry in
                        let isSelected = currentMode == entry.mode
                        Button {
                            guard !isEditingTopBar else { return }
                            onSelectMode(entry.mode)
                        } label: {
                            FFAppearanceModeGlyph(mode: entry.mode, size: 11.5, isSelected: isSelected)
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .frame(width: 24, height: 22)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(isSelected ? Color.primary.opacity(0.14) : Color.clear)
                                )
                                .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(entry.tooltip)
                        .accessibilityIdentifier(entry.id)
                    }
                }
                .padding(.horizontal, 3)
                .transition(.opacity)
            } else {
                Button {
                    guard !isEditingTopBar else { return }
                    onToggleExpand()
                } label: {
                    FFAppearanceModeGlyph(mode: currentMode, size: 12.5, isSelected: true)
                        .foregroundStyle(Color.primary)
                        .frame(width: controlSize, height: controlSize)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(currentTooltip)
                .accessibilityIdentifier("topBar.appearance.toggle")
                .transition(.opacity)
            }
        }
        .frame(width: isExpanded ? Self.expandedWidth : controlSize,
               height: controlSize,
               alignment: .trailing)
        .glassEffect(FFGlassTone.interactive(), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
        .clipShape(Capsule(style: .continuous))
        .animation(FFAccessibilityDisplay.reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: isExpanded)
    }
}

/// 现代 macOS 访达样式的侧边栏展开/收起图标钮（侧边栏展开时右对齐嵌在侧边栏顶部，无白底玻璃圆环）。
struct FFFinderSidebarToggleButton: View {
    let tooltip: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: FFGlassMetrics.toolbarControlHeight)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.14), value: isHovered)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

/// 01-R3：真实 iOS 主屏图标抖动物理（TimelineView 纯正弦波 + 自然错相 + 零亚像素垂直颤动）。
struct FFIOSJiggleModifier: ViewModifier {
    let isActive: Bool
    let index: Int
    let isWideCapsule: Bool

    private var angleAmplitude: Double { isWideCapsule ? 0.85 : 2.1 }
    private var period: Double { 0.36 + Double(index % 3) * 0.045 }
    private var phaseOffset: Double { Double(index) * 1.47 }

    func body(content: Content) -> some View {
        if isActive {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let omega = (2.0 * Double.pi) / period
                let angle = sin(t * omega + phaseOffset) * angleAmplitude
                content.rotationEffect(.degrees(angle))
            }
        } else {
            content.rotationEffect(.degrees(0))
        }
    }
}

/// 01-R3：编辑态的 `−` 收纳角标。中性克制圆底，悬停才转为警示红并轻微放大。
struct FFTopBarStashBadgeButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 14, height: 14)
                .background(
                    Circle().fill(isHovered ? Color.red.opacity(0.86) : Color.secondary.opacity(0.88))
                )
                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 0.75))
                .contentShape(Circle())
                .scaleEffect(isHovered ? 1.14 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { inside in isHovered = inside }
        .help("将「\(title)」收进更多")
        .accessibilityLabel("收进更多：\(title)")
    }
}
