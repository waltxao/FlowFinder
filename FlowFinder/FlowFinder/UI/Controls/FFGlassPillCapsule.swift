import AppKit

/// C02（Plan 08 · M1）：L4 原子控件层 —— 28pt 高连续曲率液态玻璃药丸容器。
///
/// 卡头右侧那排「终端 / 分组 / 视图 / 更多」在真机上必须读作**一体胶囊**，
/// 而不是四枚贴在一起的圆片：每枚按钮各自带玻璃时会在相邻处各画一条边缘，
/// 视觉上出现三条竖缝（Apple HIG：玻璃叠玻璃会糊）。
///
/// 因此本容器承担唯一一层材质，内部按钮全部无底、只画图标：
/// · 高度 28pt（= `FFCardGlassKit.capsuleGroupHeight`）；
/// · 圆角 14pt（= 高度一半，走 `ff_applyContinuousCorner`）；
/// · 左右内边距 4pt、按钮间距 2pt；
/// · macOS 26+ 原生 `NSGlassEffectView(.regular)`，降透明按外观解析实底。
///
/// 依赖铁律：只 import AppKit，不含任何窗口/协调器引用。
final class FFGlassPillCapsule: NSView {

    enum Metrics {
        static let height: CGFloat = 28
        static let radius: CGFloat = height / 2
        static let horizontalInset: CGFloat = 4
        static let itemSpacing: CGFloat = 2
    }

    /// 药丸内容（按钮、图标）的唯一落点。
    let content = NSStackView()
    private var glassView: NSView?
    private let backdrop = NSView()
    /// 实际高度（默认 28pt；卡头「文件夹操作簇」嵌在 24pt 的四钮行列里，用 24）。
    ///
    /// 为什么做成实例参数而不是再抄一个类：胶囊的材质 / 降透明回退 / 投影 / 内容约束
    /// 只有一份实现，抄第二份必然在两处之间漂移（本项目已因此修过三次）。
    private(set) var coreHeight: CGFloat = Metrics.height
    /// 玻璃端头圆角（恒为高度一半）。单独存一份是因为 `glassView` 的静态类型是
    /// `NSView`（`NSGlassEffectView` 只有 macOS 26 SDK 才有，属性走弱类型白名单），
    /// 改高度时必须把这个值同时落给已存在的玻璃实例与后续重建路径。

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    /// M6（Plan 09.1）：指定高度的胶囊（圆角恒为高度一半，仍是正圆端头）。
    convenience init(height: CGFloat) {
        self.init(frame: .zero)
        guard abs(height - Metrics.height) > 0.5 else { return }
        coreHeight = height
        heightConstraint.constant = height
        // 玻璃视图与底座的圆角按新高度重算，端头保持正圆。
        //
        // 走 `NSGlassEffectView.cornerRadius` 而**不是** `glassView.layer.cornerRadius`：
        // 玻璃层的圆角由 AppKit 自己维护，写 layer 会被下一次材质重算覆盖（真机上是
        // 切换主题后 24pt 胶囊的端头忽然变方）；而且 layer 赋值也绕过了 K01 连续曲率
        // 白名单（static-scan 第 ⑦ 项会当场报错）。视图属性是唯一正解。
        applyGlassCornerRadius(height / 2)
        backdrop.layer?.ff_applyContinuousCorner(height / 2)
    }

    /// 高度约束（单例，改高度只动它，绝不新增第二条）。
    private lazy var heightConstraint: NSLayoutConstraint =
        heightAnchor.constraint(equalToConstant: Metrics.height)

    /// 玻璃端头圆角：恒为高度一半（正圆端头）。
    private var glassCornerRadius: CGFloat { coreHeight / 2 }

    /// 把圆角落到已存在的玻璃实例上。
    ///
    /// `NSGlassEffectView.cornerRadius` 是**视图属性**而非 layer 属性：玻璃材质由 AppKit
    /// 托管，写 `layer.cornerRadius` 会被下一次材质重算覆盖（真机表现是切主题后 24pt
    /// 胶囊的端头忽然变方），而且那种写法也绕过 K01 连续曲率白名单。
    private func applyGlassCornerRadius(_ radius: CGFloat) {
        guard #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView else { return }
        glass.cornerRadius = radius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFGlassPillCapsule 不支持 IB 初始化") }

    private func build() {
        // 底座：承担降透明回退与投影（玻璃之上不叠影，影子必须由不透明像素投射）。
        backdrop.wantsLayer = true
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            // NSGlassEffectView 只有 cornerRadius（SDK 头），以 `glassView` 走白名单。
            let glassView = glass
            glassView.cornerRadius = glassCornerRadius
            glassView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glassView)
            NSLayoutConstraint.activate([
                glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
                glassView.topAnchor.constraint(equalTo: topAnchor),
                glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            self.glassView = glassView
        }
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = Metrics.itemSpacing
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.horizontalInset),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.horizontalInset),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightConstraint,
        ])
        applyAppearance()
    }

    private func applyAppearance() {
        backdrop.layer?.ff_applyContinuousCorner(Metrics.radius)
        let surface = Self.surfaceColor(for: effectiveAppearance)
        backdrop.layer?.backgroundColor = ffLayerColor(surface, in: effectiveAppearance)
        backdrop.layer?.borderWidth = 0.5
        backdrop.layer?.borderColor = ffLayerColor(Self.borderColor(for: effectiveAppearance),
                                                  in: effectiveAppearance)
        backdrop.layer?.shadowColor = ffLayerColor(NSColor.black, in: effectiveAppearance)
        backdrop.layer?.shadowOpacity = 0.10
        backdrop.layer?.shadowRadius = 6
        backdrop.layer?.shadowOffset = CGSize(width: 0, height: -1)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    /// 药丸承载面：浅色清亮微浮白、深色暗玻璃（与 `FFGlassOrbButton` 同源口径）。
    static func surfaceColor(for appearance: NSAppearance?) -> NSColor {
        let isDark = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? FFDesign.Color.srgb(30.0 / 255.0, 36.0 / 255.0, 50.0 / 255.0, alpha: 0.62)
            : FFDesign.Color.srgb(1, 1, 1, alpha: 0.72)
    }

    static func borderColor(for appearance: NSAppearance?) -> NSColor {
        let isDark = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return isDark
            ? FFDesign.Color.srgb(1, 1, 1, alpha: 0.12)
            : FFDesign.Color.srgb(15.0 / 255.0, 23.0 / 255.0, 42.0 / 255.0, alpha: 0.09)
    }

    // MARK: - 内容

    /// 追加一枚无底图标按钮（材质由本药丸统一提供）。
    @discardableResult
    func addIconButton(icon: FFIconName,
                       toolTip: String,
                       target: AnyObject?,
                       action: Selector) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.bezelStyle = .inline
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageOnly
        button.image = FFIcon.template(icon, size: FFIcon.Metrics.toolbar)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = toolTip
        button.target = target
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 22),
            button.heightAnchor.constraint(equalToConstant: 22),
        ])
        content.addArrangedSubview(button)
        return button
    }

    /// 追加一个任意视图（插件图标槽等）。
    func addArranged(_ view: NSView) { content.addArrangedSubview(view) }

    func removeAllArranged() {
        for view in content.arrangedSubviews {
            content.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    /// 供测试：是否已挂原生玻璃。
    var usesNativeGlassForTesting: Bool { glassView != nil }

    /// 内层原生玻璃视图（`NSGlassEffectView`）。
    ///
    /// 卡头胶囊要交给既有断言「必须是原生 NSGlassEffectView」检查，而本类是为了
    /// 统一降透明回退与投影才包一层；这里把真身透出去，测试口径与旧实现完全一致。
    var nativeGlassForTesting: NSView? { glassView }

    /// 是否绘制自己的承载面（不透明底座 + 描边）。
    ///
    /// 卡头胶囊坐落在**不透明卡头面**上，再垫一层半透白底会把卡头提亮一档；
    /// 那里只需要原生玻璃 + 投影，因此置 false（与 Plan 07 的观感逐像素一致）。
    var showsBackdrop: Bool = true {
        didSet { backdrop.isHidden = !showsBackdrop }
    }
    var itemCountForTesting: Int { content.arrangedSubviews.count }
}
