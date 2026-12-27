import AppKit

/// T09 · 侧栏几何唯一真源。
///
/// 为什么要有这个文件：SwiftUI 画出来的行与 AppKit 命中层必须逐像素重合，
/// 否则「看得见的行点不中、点得中的地方看不见」。与 T10 药丸轨的
/// `FFPillRailLayout` 同一套路：布局算一次，绘制与命中都读这一份结果。
///
/// 坐标约定：内部按「距卡片顶边多少 pt」累计（top-down，便于顺序思维），
/// 返回前统一翻成 AppKit 的左下原点坐标（non-flipped），可直接给 frame 用。
/// 滚动只影响内容区（分区标题 + 行），卡片与 Drop Stack 固定不动。
struct FFSidebarLayout: Equatable {
    /// 悬浮玻璃卡在宿主内的外框（四周留 8pt 呼吸带）。
    var cardFrame: CGRect = .zero
    /// 分区标题行（个人收藏 / 位置 / 标签 / 智能文件夹），已含滚动位移。
    var sectionHeaderFrames: [CGRect] = []
    /// 收藏行（可点），已含滚动位移。
    var favoriteFrames: [CGRect] = []
    /// 位置（设备）行（可点），已含滚动位移。
    var placeFrames: [CGRect] = []
    /// 标签行（可点），已含滚动位移。
    var tagFrames: [CGRect] = []
    /// 智能文件夹行（可点），已含滚动位移。
    var smartFolderFrames: [CGRect] = []
    /// 内容可滚动区域（卡片内、Drop Stack 之上）。
    var contentViewport: CGRect = .zero
    /// Drop Stack 卡片（固定在底部）。
    var dropStackFrame: CGRect = .zero
    /// 内容总高度（用于夹紧 scrollOffset）。
    var contentHeight: CGFloat = 0
    /// 当前滚动位移（正数 = 内容上移）。
    var scrollOffset: CGFloat = 0

    /// 所有可点行（空白处判定用：落在这些之外才算空白，交给窗口拖动）。
    var interactiveRects: [CGRect] {
        (favoriteFrames + placeFrames + tagFrames + smartFolderFrames + [dropStackFrame])
            .filter { !$0.isEmpty }
    }

    /// 最大可滚动距离；内容不超出视口时为 0。
    var maxScrollOffset: CGFloat {
        max(0, contentHeight - contentViewport.height)
    }
}

enum FFSidebarMetrics {
    /// Plan 10C-R2 · T1（2026-12-09 用户裁定）：窗口与卡片的间距必须**严格对称**。
    ///
    /// 目标几何（主控会用像素标尺量，四条都必须成立）：
    ///   ① 窗口左沿 ↔ 侧栏最左玻璃边 = **12pt**（= `windowEdgeInset`，由 `mainSplitView` 的
    ///      左约束承担；侧栏列自己不再二次缩进，否则左沿会比右沿多缩 8pt）；
    ///   ② 侧栏最右玻璃边 ↔ 第一张卡左沿 = **10pt**（= `cardGap`，舞台的 leading 约束）；
    ///   ③ 卡片 ↔ 卡片（中缝）= **10pt**（= `FFDeckLayoutMath.handleWidth`）；
    ///   ④ 最后一张卡右沿 ↔ 窗口右沿 = **12pt**（舞台的 trailing 约束）。
    ///
    /// 旧值 8 的缺陷：侧栏玻璃左右各留 8pt，加上外层 12pt，左沿实际是 20pt；
    /// 而右沿是「玻璃 → 8pt 空 → 10pt 缝 → 卡」= 18pt，左右不对称且都不等于目标值。
    /// 归零后 `cardX == 0`、`cardW == size.width` —— 侧栏玻璃**铺满整列**，
    /// 12pt 的窗口呼吸带完全交给窗口层（见 `windowEdgeInset`）。
    static let outerInset: CGFloat = 0

    /// 窗口边沿 ↔ 侧栏玻璃 / 舞台外沿的呼吸带（12pt）。
    ///
    /// 唯一消费者是窗口层：`mainSplitView` 的左右约束、舞台折叠侧栏时的 leading、
    /// `expectedStageSize()` 的右侧留白。侧栏内部**不再**读取它做缩进。
    static let windowEdgeInset: CGFloat = 12

    /// 侧栏玻璃右沿 ↔ 第一张卡左沿的缝宽（10pt）。
    ///
    /// 三个消费者必须同源：舞台 leading 约束、`FFSidebarResizeHandle` 的热区中心、
    /// 以及侧栏投影向缝里衰减的视觉带宽。写成常量是为了「改一处，三处一起动」。
    static let cardGap: CGFloat = 10

    /// 悬浮卡**垂直**留白。
    ///
    /// G03A（2026-11-29 真机缺陷）：原先是 8。而 `mainSplitView` 已经把侧栏与右侧双栏卡片
    /// 放在同一条「顶 +8 / 底 −12」的外沿上，这里再缩 8pt 就是**二次缩进** ——
    /// 真机上侧边栏比右侧卡片矮 16pt（顶 8 + 底 8），一眼看出两块面板不在一条线上。
    /// 裁定：垂直方向不再二次收，侧栏外框顶边/底边与工作区卡片像素级齐平。
    static let verticalInset: CGFloat = 0
    /// 卡片内水平内缩。
    static let contentInset: CGFloat = 10
    /// 卡片顶部内缩（首个分区标题之前）。
    static let contentTopInset: CGFloat = 10
    /// 分区标题行高（访达 group row）。
    static let sectionHeaderHeight: CGFloat = 22
    /// 收藏 / 标签 / 智能文件夹行高。
    static let rowHeight: CGFloat = 28
    /// 位置（设备）行高：名称 + 容量 + 容量条。
    static let deviceRowHeight: CGFloat = 44
    /// 分区之间留白。
    static let sectionSpacing: CGFloat = 14
    /// Drop Stack 与内容区的间距。
    static let dropStackGap: CGFloat = 8
    /// 暂存篮展开高度（有暂存项 / 拖拽悬停时）：含顶部 22pt 缩略图跨沿探出空间 + 104pt 口袋本体。
    static let dropStackHeight: CGFloat = 126
    /// 暂存篮空置紧凑高度：保留立体桌面托盘/篮子形态（而非扁平单行条）。
    static let dropStackCompactHeight: CGFloat = 66
    /// 标签色点直径（用户裁定：7pt 彩色圆点，去掉实心彩底药丸）。
    static let tagDotSize: CGFloat = 7
    /// 悬浮卡圆角（用户裁定：14pt，与 FFCardSurface 主卡同档）。
    static let cardCornerRadius: CGFloat = 14

    /// S04（2026-12-04，Plan 06）· 行内衬。
    ///
    /// 选中胶囊的最终高度 = rowHeight − 2 × rowVerticalInset。旧实现没有纵向内衬，
    /// rowHighlight 只贴 16pt 图标高度画一条窄带（28pt 行里只有 16pt 有底色）；
    /// 这两个常量是「行高 → 胶囊高度」的唯一换算口径，视图与单测共用同一份，
    /// 避免再次出现「有人改了 padding、断言还是照旧通过」。
    static let rowHorizontalInset: CGFloat = 8
    static let rowVerticalInset: CGFloat = 4

    /// 选中胶囊的实际填充高度（纯函数，S04 断言直接读它）。
    static func rowHighlightHeight(rowHeight: CGFloat = FFSidebarMetrics.rowHeight) -> CGFloat {
        max(0, rowHeight - rowVerticalInset * 2)
    }
}

extension FFSidebarLayout {
    /// 按内容数量算出全部 frame。
    ///
    /// - Parameters:
    ///   - size: 宿主尺寸（points）。
    ///   - favoriteCount / placeCount / tagCount / smartFolderCount: 各分区行数。
    ///   - showsDropStack: 是否显示暂存篮（工具页打开时隐藏）。
    ///   - scrollOffset: 内容滚动位移（正数 = 内容上移）。
    static func compute(size: CGSize,
                        favoriteCount: Int,
                        placeCount: Int,
                        tagCount: Int,
                        smartFolderCount: Int,
                        showsDropStack: Bool,
                        dropStackCount: Int = 0,
                        dropStackHovered: Bool = false,
                        basketExpanded: Bool = false,
                        basketHeight: CGFloat? = nil,
                        scrollOffset: CGFloat = 0,
                        collapsedSections: Set<String> = [],
                        hiddenSections: Set<String> = []) -> FFSidebarLayout {
        var layout = FFSidebarLayout()
        guard size.width > 1, size.height > 1 else { return layout }
        // **W5-2**：折叠 / 隐藏的分区完全不占行高。
        //
        // 语义差别：
        //   · 隐藏 = 整块从侧栏消失（设置页开关控制），连分区标题都不画；
        //   · 折叠 = 只保留分区标题行，其下条目收起为 0 行。
        // 两者都必须让 `contentHeight` 跟着降，否则底部会留一块点不到的死白。
        func visibleCount(_ section: String, _ count: Int) -> Int {
            hiddenSections.contains(section) ? 0 : count
        }
        func bodyVisible(_ section: String) -> Bool {
            !hiddenSections.contains(section) && !collapsedSections.contains(section)
        }
        // 行数归零后，下面按 count 累加的 `cursor` 自然降下来 —— `contentHeight` 随之收缩，
        // 底部不会留一块点不到的死白。
        // 折叠 / 隐藏后的**有效行数**（供下方几何累加使用）。
        let favRows = bodyVisible("favorites") ? visibleCount("favorites", favoriteCount) : 0
        let placeRows = bodyVisible("places") ? visibleCount("places", placeCount) : 0
        let tagRows = bodyVisible("tags") ? visibleCount("tags", tagCount) : 0
        let smartRows = bodyVisible("smartFolders")
            ? visibleCount("smartFolders", smartFolderCount) : 0

        // Plan 10C-R2 · T1.1：`outerInset == 0` 之后 `cardX == 0`、`cardW == size.width` ——
        // 侧栏玻璃卡铺满侧栏列。12pt 的窗口呼吸带由 `mainSplitView` 的左约束提供，
        // 10pt 的「玻璃 → 首卡」缝由舞台的 leading 约束提供，两者都不在这里重复缩进。
        let cardX = FFSidebarMetrics.outerInset
        let cardW = max(0, size.width - FFSidebarMetrics.outerInset * 2)
        let cardBottom = FFSidebarMetrics.verticalInset
        let cardTop = max(cardBottom, size.height - FFSidebarMetrics.verticalInset)
        layout.cardFrame = CGRect(x: cardX, y: cardBottom, width: cardW, height: cardTop - cardBottom)

        let innerX = cardX + FFSidebarMetrics.contentInset
        let innerW = max(0, cardW - FFSidebarMetrics.contentInset * 2)

        // Drop Stack 先算：它占住卡片底部，内容视口的下边界由它决定。
        var dropStack = CGRect.zero
        var viewportBottom = cardBottom
        if showsDropStack {
            let height: CGFloat
            if basketExpanded && dropStackCount > 0 {
                // Reserve room for the navigation list. The handle adjusts the cap, not the row height.
                let available = max(0, cardTop - cardBottom - 2 * FFSidebarMetrics.dropStackGap)
                let limit = min(available, max(174, floor(available * 0.74)))
                let preferred = basketHeight ?? min(258, floor(size.height * 0.5))
                let natural = 136 + 36 * CGFloat(dropStackCount)
                height = min(limit, max(174, min(natural, preferred)))
            } else {
                height = dropStackCount > 0 || dropStackHovered
                    ? FFSidebarMetrics.dropStackHeight : FFSidebarMetrics.dropStackCompactHeight
            }
            let y = cardBottom + FFSidebarMetrics.dropStackGap
            dropStack = CGRect(x: innerX, y: y, width: innerW, height: height)
            viewportBottom = y + height + FFSidebarMetrics.dropStackGap
        }
        let viewportTop = cardTop - FFSidebarMetrics.contentTopInset
        let viewportHeight = max(0, viewportTop - viewportBottom)
        layout.contentViewport = CGRect(x: innerX, y: viewportBottom, width: innerW, height: viewportHeight)

        // top-down 累计：`cursor` = 距视口顶边的距离。
        var cursor: CGFloat = 0
        func rect(height: CGFloat) -> CGRect {
            let top = cursor - scrollOffset
            cursor += height
            let y = viewportTop - top - height
            return CGRect(x: innerX, y: y, width: innerW, height: height)
        }

        var headerFrames: [CGRect] = []
        func header() { headerFrames.append(rect(height: FFSidebarMetrics.sectionHeaderHeight)) }

        // 个人收藏
        header()
        var favorites: [CGRect] = []
        for _ in 0..<max(0, favRows) { favorites.append(rect(height: FFSidebarMetrics.rowHeight)) }
        if favRows == 0, !hiddenSections.contains("favorites") { cursor += FFSidebarMetrics.rowHeight }
        cursor += FFSidebarMetrics.sectionSpacing

        // 位置
        header()
        var places: [CGRect] = []
        for _ in 0..<max(0, placeRows) { places.append(rect(height: FFSidebarMetrics.deviceRowHeight)) }
        if placeRows == 0, !hiddenSections.contains("places") { cursor += FFSidebarMetrics.rowHeight }
        cursor += FFSidebarMetrics.sectionSpacing

        // 标签
        header()
        var tags: [CGRect] = []
        for _ in 0..<max(0, tagRows) { tags.append(rect(height: FFSidebarMetrics.rowHeight)) }
        if tagRows == 0, !hiddenSections.contains("tags") { cursor += FFSidebarMetrics.rowHeight }
        cursor += FFSidebarMetrics.sectionSpacing

        // 智能文件夹
        header()
        var smart: [CGRect] = []
        for _ in 0..<max(0, smartRows) { smart.append(rect(height: FFSidebarMetrics.rowHeight)) }
        if smartRows == 0, !hiddenSections.contains("smartFolders") { cursor += FFSidebarMetrics.rowHeight }

        layout.sectionHeaderFrames = headerFrames
        layout.favoriteFrames = favorites
        layout.placeFrames = places
        layout.tagFrames = tags
        layout.smartFolderFrames = smart
        layout.dropStackFrame = dropStack
        layout.contentHeight = cursor
        layout.scrollOffset = min(max(0, scrollOffset), max(0, cursor - viewportHeight))
        return layout
    }

    /// 某点是否落在可点行内（宿主 hitTest 的判据）。
    func hitTestContains(_ point: CGPoint) -> Bool {
        interactiveRects.contains { $0.contains(point) }
    }
}
// MARK: - G03（2026-11-29）· 工作区图标可用性判定

/// 为什么需要这层判定：`NSWorkspace.icon(forFile:)` 在路径不存在、卷未挂载、或 TCC 拒绝访问时
/// 会返回**空白 / 近乎空白**的图像（实测空图占比 0%，单点图 << 1%），它在 16pt 槽位里就是
/// 一个看不见的洞 —— 侧栏磁盘行看起来像没加载。判据只用来拦这类「几乎没像素」的返回；
/// 正常系统文件夹图标的墨迹占比远高于阈值（16pt 下 ≈ 60%），不会被误杀。
enum FFSidebarIconSanity {
    /// 非透明像素占比低于此值即判为「拿不到可用图标」。
    ///
    /// 2% 是保守下限：真实图标的墨迹占比都在 50% 以上，留两个数量级余量，
    /// 只为拦「空图 / 单点图 / 退化返回」，不对图标设计做价值判断。
    static let minimumInkRatio: Double = 0.02

    /// 图像是否足够「有内容」而可以用作侧栏行图标。
    static func isUsable(_ image: NSImage?) -> Bool {
        guard let image, image.size.width > 0, image.size.height > 0 else { return false }
        return inkRatio(image) >= minimumInkRatio
    }

    /// 非透明像素占整幅的比例。
    ///
    /// 采样用 64×64：16×16 会把细笔画放大成几十个百分点，反而误判细线图标为「满墨」。
    /// 64×64 下一次离屏绘制约 0.1ms，主线程开销可忽略。
    static func inkRatio(_ image: NSImage, sample: Int = 64) -> Double {
        guard sample > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: sample,
                                         pixelsHigh: sample,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: sample * 4,
                                         bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else {
            // 离屏上下文不可用时保守判「可用」：宁可画系统图标，也不要凭空换成通用符号。
            return 1
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: sample, height: sample).fill(using: .copy)
        image.draw(in: NSRect(x: 0, y: 0, width: sample, height: sample),
                   from: .zero, operation: .sourceOver, fraction: 1)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return 1 }
        var inked = 0
        for index in 0..<(sample * sample) where data[index * 4 + 3] > 12 {
            inked += 1
        }
        return Double(inked) / Double(sample * sample)
    }
}

