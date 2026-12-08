import SwiftUI
import AppKit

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
class FFGlassHostingView<Content: View>: NSView, FFRegionAware {

    /// 顶栏本身是 `.title`（可拖窗口），但里面的按钮必须自己消费点击。
    var ffRegion: FFRegion { .panel }

    private let hosting: NSHostingView<Content>

    init(rootView: Content) {
        hosting = NSHostingView(rootView: rootView)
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

    override func layout() {
        super.layout()
        hosting.frame = bounds
    }

    /// 已量到的最大宽度：NSHostingView 首帧还没跑完布局时会返回 0，
    /// 一旦出现过非零值就记下来，后续布局永远用最大值，避免「首帧 0 宽 → 玻璃簇溢出宿主」。
    private var measuredMaxWidth: CGFloat = 0

    /// SwiftUI 玻璃簇的真实固有宽度（向上取整，避免 0.3pt 的累积缝隙）。
    /// 布局唯一入口：宿主宽度必须 >= 这个值，否则内容会被 SwiftUI 压缩变形。
    var fittingWidth: CGFloat {
        let intrinsic = hosting.intrinsicContentSize.width
        let fitting = hosting.fittingSize.width
        let current = ceil(max(intrinsic, fitting))
        if current > measuredMaxWidth { measuredMaxWidth = current }
        return max(current, measuredMaxWidth)
    }

    /// Q03：把「历史最大宽度」清零。
    ///
    /// 搜索胶囊展开时右宿主会长到 264pt+，收起后 `measuredMaxWidth` 仍记着那个峰值，
    /// 于是药丸轨被永久挤窄、再也回不到原来的宽度。收起动画开始时调用本方法，
    /// 让下一次 `fittingWidth` 重新按真实内容量。
    func resetMeasuredWidth() {
        measuredMaxWidth = 0
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    /// SwiftUI 玻璃簇的真实固有高度（诊断 / 垂直对齐断言用）。
    /// 注意这是 **SwiftUI 内容** 的高度，不是宿主高度——宿主高度由顶栏布局给定。
    var fittingHeight: CGFloat {
        let intrinsic = hosting.intrinsicContentSize.height
        return ceil(intrinsic > 0 ? intrinsic : hosting.fittingSize.height)
    }

    /// 滚轮回调：宿主自己转发给上层（药丸轨靠它做横向滚动）。
    var onScrollWheel: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if onScrollWheel?(event) == true { return }
        super.scrollWheel(with: event)
    }

    /// 换内容（侧栏展开态 / 总览激活态变化时刷新图标与高亮）。
    func update(rootView: Content) {
        hosting.rootView = rootView
        invalidateIntrinsicContentSize()
        needsLayout = true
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
