import AppKit

/// 列表 / 网格底部的 **Scroll Edge 柔和过渡**（Apple HIG：Scroll Edge Effects）。
///
/// 解决的问题：文件列表滚到底坞下面时，文字与行线直接硬穿胶囊上方的玻璃边缘，
/// 读起来像「内容被裁了一刀」。macOS 26 的原生做法是在可滚区域的下沿盖一层
/// 从「纸面色 0% alpha」渐变到「纸面色 ~92% alpha」的遮罩，让内容在贴近底坞前
/// 自然淡出。
///
/// 三条硬约束：
/// 1. **完全穿透**：`hitTest` 恒 `nil`。它只是一层视觉遮罩，绝不能吃掉列表的鼠标事件
///    （滚动手势、行点击、拖放都必须原样落到下面的 `NSScrollView`）。
/// 2. **颜色同源**：渐变两端的颜色取 `FFCardSurfaceContext.cardPaperColor`，
///    与列表纸面、列头底色是同一份 token。写死白色会在深色主题下变成一条灰带。
/// 3. **只在需要时出现**：没有底坞避让（`dockBarHeight == 0`）或内容根本没溢出时
///    `isHidden = true` —— 空列表上挂一条渐隐会读作「下面还有东西」。
final class FFScrollEdgeFadeView: NSView {

    /// 渐隐带高度。48pt 约为两行半行高，足够让文字在中段就淡掉，
    /// 又不会长到把整屏内容都罩成雾。
    static let fadeHeight: CGFloat = 48

    /// 底部实色的不透明度。留 8% 透明是为了让玻璃底坞的边缘高光还能透上来一点点，
    /// 全 100% 会在底坞上方切出一条生硬的水平线。
    static let edgeAlpha: CGFloat = 0.92

    private let gradient = CAGradientLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(gradient)
        gradient.startPoint = CGPoint(x: 0.5, y: 1.0)
        gradient.endPoint = CGPoint(x: 0.5, y: 0.0)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFScrollEdgeFadeView 不支持 IB 初始化") }

    /// 命中测试恒 `nil`：这是一层纯视觉遮罩，任何鼠标事件都必须穿透到下层滚动视图。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        // 关闭隐式动画：跟随滚动/布局每帧重设 bounds 时，
        // 默认的 0.25s 动画会让渐隐带「追着」窗口边缘跑。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    /// 外观切换后必须重刷：浅色纸面 → 深色纸面时，
    /// 残留的白色渐变会在深色卡上变成一条突兀的亮带。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    /// 按当前主题重刷渐变两端颜色（纸面色 0% → 纸面色 92%）。
    func refreshColors() {
        let paper = FFCardSurfaceContext.cardPaperColor(self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = [
            paper.withAlphaComponent(0).cgColor,
            paper.withAlphaComponent(Self.edgeAlpha).cgColor,
        ]
        CATransaction.commit()
        needsLayout = true
    }

    var gradientStartYForTesting: CGFloat { gradient.startPoint.y }
    var gradientEndYForTesting: CGFloat { gradient.endPoint.y }

    /// 由宿主在「底坞高度 / 内容是否溢出」变化时调用。
    ///
    /// - Parameters:
    ///   - dockBarHeight: 当前底坞避让高度（0 表示没有底坞，此时不该出现渐隐）。
    ///   - hasOverflow: 内容是否真的超出可视区（没有溢出就不需要淡出）。
    func update(dockBarHeight: CGFloat, hasOverflow: Bool) {
        let shouldShow = dockBarHeight > 0 && hasOverflow
        if shouldShow { refreshColors() }
        isHidden = !shouldShow
    }
}