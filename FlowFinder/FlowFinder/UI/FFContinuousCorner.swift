import AppKit
import SwiftUI

/// G05 / K01：`.continuous` 连续曲率圆角的统一入口。
///
/// 取代已废弃的自绘超椭圆层（`SquircleView.swift` / `SquircleMaskedView` /
/// `applySquircleCornerRadius`）：那些实现最终也只是写 `layer.cornerRadius` +
/// `cornerCurve = .continuous`，与系统原生 `.continuous` 完全等价，
/// 但多带来了「用 CAShapeLayer 做窗口遮罩」的历史包袱（会裁掉子视图内容）。
/// 这里只保留最小 API：一个可设半径的容器视图 + 一个 NSView 扩展。

/// 圆角容器：`continuousCornerRadius` 设 0 即恢复直角（拖拽高亮态需要）。
final class FFContinuousCornerView: NSView {

    /// 是否允许拖动所在窗口（AppKit 默认「不透明视图即可拖窗口」，
    /// 面板卡片必须置 false，否则按住操作面板一拖，动的却是整个窗口）。
    var allowsWindowDrag: Bool = true

    override var mouseDownCanMoveWindow: Bool { allowsWindowDrag }

    /// P0-8：有效外观变化时通知宿主（槽位容器据此按自身 `effectiveAppearance` 重解析动态背景色）。
    /// 仅由需要响应外观的专业容器设置；普通圆角容器保持 nil 零开销。
    var onEffectiveAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onEffectiveAppearanceChange?()
    }

    /// 连续曲率圆角半径（设为高度一半即胶囊形；0 表示不裁圆角）
    var continuousCornerRadius: CGFloat = 0 {
        didSet {
            guard continuousCornerRadius != oldValue else { return }
            applyContinuousCorner()
        }
    }

    override func layout() {
        super.layout()
        applyContinuousCorner()
    }

    private func applyContinuousCorner() {
        guard continuousCornerRadius > 0, !bounds.isEmpty else {
            if continuousCornerRadius <= 0 { layer?.ff_applyContinuousCorner(0) }
            return
        }
        wantsLayer = true
        layer?.ff_applyContinuousCorner(continuousCornerRadius)
    }
}

extension CALayer {

    /// K01：全仓唯一圆角写入口 —— 设半径的同时强制 Apple 羊角螺线（`.continuous`）。
    ///
    /// 之所以收口成方法而不是每处手写两行：`.cornerRadius` 是**有默认值的属性**，
    /// 漏写 `.cornerCurve` 不会报错、只会静默画成生硬的普通圆弧（本轮 K01 的根因：
    /// 全仓 95 处赋值里 68% 没有配 `cornerCurve`）。收口后静态扫描可以只盯一个符号。
    func ff_applyContinuousCorner(_ radius: CGFloat) {
        cornerRadius = Swift.max(radius, 0)
        cornerCurve = .continuous
    }
}

extension NSView {

    /// 应用连续曲率圆角（原生 `cornerCurve = .continuous`，不使用 CAShapeLayer 遮罩，
    /// 因此不会裁掉子视图内容）。
    func applyContinuousCorner(_ radius: CGFloat) {
        guard radius > 0 else { return }
        wantsLayer = true
        layer?.ff_applyContinuousCorner(radius)
    }
}

/// K01：连续曲率（羊角螺线 / squircle）路径的唯一构造入口。
///
/// 为什么绕道 SwiftUI：`CGPath` 只有 `CGPathCreateWithRoundedRect`（季度椭圆角），
/// `NSBezierPath` 也只有 `roundedRect:xRadius:yRadius:`，两者都画不出 `.continuous`。
/// 实测 `Path(roundedRect:cornerRadius:style:.continuous).cgPath` 与
/// `RoundedRectangle(cornerRadius:style:.continuous).path(in:).cgPath` 逐点完全一致，
/// 且自带 SwiftUI 的「半径 × 边长」联合钳制（窄高/胶囊矩形下不会出现回折点），
/// 单次构造成本约 0.5µs —— 对 draw() 热区可忽略。
enum FFContinuousCornerPath {

    /// 连续曲率 CGPath（用于 `CAShapeLayer.path` / `CALayer.shadowPath`）。
    static func cgPath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        guard !rect.isEmpty else { return CGMutablePath() }
        return Path(roundedRect: rect,
                    cornerRadius: Swift.max(cornerRadius, 0),
                    style: .continuous).cgPath
    }

    /// 连续曲率 `NSBezierPath`（用于 `draw(_:)` 里 fill / stroke）。
    static func bezierPath(in rect: NSRect, cornerRadius: CGFloat) -> NSBezierPath {
        NSBezierPath(cgPath: cgPath(in: rect, cornerRadius: cornerRadius))
    }

    // MARK: - 单角拼接（复合轮廓用）

    /// 一个连续曲率圆角的几何真值，取自 SwiftUI 自身。
    ///
    /// 复合轮廓（面板 + 顶部凸标签 + 内凹接缝）无法直接用 `Path(roundedRect:)` 拼出来，
    /// 必须逐角落笔。手写羊角螺线常量在「半径 × 边长」钳制区会失真（实测 288 组里
    /// 102 组不匹配，全是窄高矩形），所以这里改为：让 SwiftUI 画一个足够大的方形，
    /// 把它的**右上角那 3 段三次贝塞尔**按半径归一化后缓存，再用两组单位边向量映射到
    /// 任意角、任意朝向。这样复合轮廓的每个角与 `RoundedRectangle(style:.continuous)`
    /// 逐点一致，且不依赖任何硬编码魔数。
    private struct UnitCorner {
        /// 归一化后的 3 段曲线（p 沿 arrival 边、q 沿 departure 边）
        var segments: [(c1: CGPoint, c2: CGPoint, to: CGPoint)] = []
        /// 角起点距角顶的归一化距离（= 边长 / 半径），用于把直线段停在正确的落笔点
        var span: CGFloat = 0
    }

    private static let unitCorner: UnitCorner = makeUnitCorner()

    private static func makeUnitCorner() -> UnitCorner {
        let radius: CGFloat = 100
        let side = radius * 10 // 远离钳制区：span * r ≈ 1.53r ≪ side / 2
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath
        let apex = CGPoint(x: rect.maxX, y: rect.maxY)
        func isNearApex(_ p: CGPoint) -> Bool {
            abs(p.x - apex.x) <= radius * 2 && abs(p.y - apex.y) <= radius * 2
        }
        var raw: [(start: CGPoint, c1: CGPoint, c2: CGPoint, to: CGPoint)] = []
        var current = CGPoint.zero
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint, .addLineToPoint:
                current = e.points[0]
            case .addQuadCurveToPoint:
                current = e.points[1]
            case .addCurveToPoint:
                let start = current
                let to = e.points[2]
                if isNearApex(start), isNearApex(to) {
                    raw.append((start, e.points[0], e.points[1], to))
                }
                current = to
            default:
                break
            }
        }
        guard raw.count == 3,
              let first = raw.first,
              let last = raw.last
        else { return UnitCorner() }
        func unit(_ from: CGPoint, _ to: CGPoint) -> CGPoint {
            let dx = to.x - from.x, dy = to.y - from.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 0 else { return CGPoint(x: 1, y: 0) }
            return CGPoint(x: dx / len, y: dy / len)
        }
        let arrival = unit(apex, first.start)
        let departure = unit(apex, last.to)
        func normalize(_ p: CGPoint) -> CGPoint {
            let dx = p.x - apex.x, dy = p.y - apex.y
            return CGPoint(x: (dx * arrival.x + dy * arrival.y) / radius,
                           y: (dx * departure.x + dy * departure.y) / radius)
        }
        return UnitCorner(
            segments: raw.map { (normalize($0.c1), normalize($0.c2), normalize($0.to)) },
            span: normalize(first.start).x
        )
    }

    /// 连续曲率角起点相对角顶的归一化距离（乘以半径即落笔点偏移）。
    static var cornerSpan: CGFloat { unitCorner.span }

    /// 在复合轮廓上追加一个连续曲率圆角。
    ///
    /// - Parameters:
    ///   - apex: 角的顶点（两条边延长线的交点）
    ///   - arrival: 单位向量，从角顶指向**入边**方向（曲线起点所在边）
    ///   - departure: 单位向量，从角顶指向**出边**方向（曲线终点所在边）
    ///
    /// 调用方须先 `line(to:)` 到 `apex + arrival * cornerSpan * radius`，本方法落完 3 段
    /// 曲线后当前点停在 `apex + departure * cornerSpan * radius`，可继续连线。
    static func appendContinuousCorner(to path: NSBezierPath,
                                       apex: CGPoint,
                                       arrival: CGPoint,
                                       departure: CGPoint,
                                       radius: CGFloat) {
        guard radius > 0, unitCorner.segments.count == 3 else { return }
        func world(_ n: CGPoint) -> CGPoint {
            CGPoint(
                x: apex.x + (n.x * arrival.x + n.y * departure.x) * radius,
                y: apex.y + (n.x * arrival.y + n.y * departure.y) * radius
            )
        }
        for segment in unitCorner.segments {
            path.curve(to: world(segment.to),
                       controlPoint1: world(segment.c1),
                       controlPoint2: world(segment.c2))
        }
    }

    /// 角起点（供调用方把直线段停在正确落笔点）。
    static func cornerStart(apex: CGPoint, arrival: CGPoint, radius: CGFloat) -> CGPoint {
        CGPoint(x: apex.x + arrival.x * cornerSpan * radius,
                y: apex.y + arrival.y * cornerSpan * radius)
    }

    /// 角终点（曲线落完后的当前点）。
    static func cornerEnd(apex: CGPoint, departure: CGPoint, radius: CGFloat) -> CGPoint {
        CGPoint(x: apex.x + departure.x * cornerSpan * radius,
                y: apex.y + departure.y * cornerSpan * radius)
    }

    /// 用逐角拼接的方式画一个连续曲率圆角矩形 —— 仅用于验证拼接与 SwiftUI 等价，
    /// 生产代码直接走 `cgPath(in:cornerRadius:)`（它还带半径钳制）。
    static func roundedRectPath(in rect: NSRect, cornerRadius radius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        guard !rect.isEmpty, radius > 0 else { return bezierPath(in: rect, cornerRadius: 0) }
        let tl = CGPoint(x: rect.minX, y: rect.maxY)
        let tr = CGPoint(x: rect.maxX, y: rect.maxY)
        let br = CGPoint(x: rect.maxX, y: rect.minY)
        let bl = CGPoint(x: rect.minX, y: rect.minY)
        // 起点取右边中段（与 SwiftUI 一致：逆时针，先右上角）。
        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        for corner in [(tr, CGPoint(x: 0, y: -1), CGPoint(x: -1, y: 0)),
                       (tl, CGPoint(x: 1, y: 0), CGPoint(x: 0, y: -1)),
                       (bl, CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 0)),
                       (br, CGPoint(x: -1, y: 0), CGPoint(x: 0, y: 1))] {
            path.line(to: cornerStart(apex: corner.0, arrival: corner.1, radius: radius))
            appendContinuousCorner(to: path, apex: corner.0,
                                   arrival: corner.1, departure: corner.2,
                                   radius: radius)
        }
        path.close()
        return path
    }
}

/// G05：原生液态玻璃卡片底（取代 `FFGlassView(level: .component, decoration: .strokeOnly)`）。
///
/// 旧 `FFGlassView` 把「原生玻璃 + tint + 高光 + 内阴影 + 描边」五层能力揉进一个 560 行
/// 的多级容器，生产上只剩 3 处 `.component + .strokeOnly` 用法（重复对比卡、任务进度条、
/// SMB 服务器卡）。这里按 macOS 26 原生路线重写最小实现：
/// - 底层 `NSGlassEffectView(.clear)` 作为**兄弟子视图**铺满 bounds（不接管 window.contentView）；
/// - 上面叠 tint 与 1.75pt 磨边亮线两个 CALayer，颜色全部取自 `FFDesign.Glass` 令牌；
/// - 圆角用 `layer.cornerCurve = .continuous`，不用 CAShapeLayer 遮罩裁剪子视图。
final class FFGlassCardView: NSView {

    /// 连续曲率圆角半径（0 表示直角）
    private let cornerRadiusValue: CGFloat
    /// 是否允许拖动所在窗口（卡片一律 false，否则按住卡片会拖动整窗）
    var allowsWindowDrag: Bool = false

    private let glassView = NSGlassEffectView()
    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    override var mouseDownCanMoveWindow: Bool { allowsWindowDrag }

    init(cornerRadius: CGFloat) {
        self.cornerRadiusValue = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.style = .clear
        glassView.cornerRadius = cornerRadius
        glassView.contentView = nil
        glassView.appearance = NSApp.appearance
        addSubview(glassView)
        NSLayoutConstraint.activate([
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        tintLayer.ff_applyContinuousCorner(cornerRadius)
        tintLayer.masksToBounds = true
        layer?.addSublayer(tintLayer)

        borderLayer.fillColor = NSColor.clear.cgColor
        borderLayer.lineWidth = FFDesign.Glass.borderWidth
        layer?.addSublayer(borderLayer)

        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let bounds = self.bounds
        guard !bounds.isEmpty else { return }
        layer?.ff_applyContinuousCorner(cornerRadiusValue)
        tintLayer.frame = bounds
        tintLayer.ff_applyContinuousCorner(cornerRadiusValue)
        // K01：描边必须与圆角同一条羊角螺线，否则内圈描边会露出「方角套圆角」的缝。
        let halfWidth = FFDesign.Glass.borderWidth / 2
        borderLayer.path = FFContinuousCornerPath.cgPath(
            in: bounds.insetBy(dx: halfWidth, dy: halfWidth),
            cornerRadius: max(cornerRadiusValue - halfWidth, 0)
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    /// 只做装饰：落在自身或原生玻璃上的点击一律穿透，交给下层内容。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === self { return nil }
        if hit === glassView || hit.isDescendant(of: glassView) { return nil }
        return hit
    }

    private var isDark: Bool {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func refreshAppearance() {
        glassView.appearance = NSApp.appearance
        tintLayer.backgroundColor = (isDark ? FFDesign.Glass.tintDark : FFDesign.Glass.tintLight).cgColor
        borderLayer.strokeColor = (isDark ? FFDesign.Glass.borderDarkComponent
                                          : FFDesign.Glass.borderLightComponent).cgColor
        needsLayout = true
    }

    // MARK: - 测试钩子

    var appliedTintColorForTesting: NSColor? {
        tintLayer.backgroundColor.map { NSColor(cgColor: $0) } ?? nil
    }

    var appliedBorderColorForTesting: NSColor? {
        borderLayer.strokeColor.map { NSColor(cgColor: $0) } ?? nil
    }
}
