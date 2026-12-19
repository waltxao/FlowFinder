import AppKit
import SwiftUI

/// Wave 1 · 第二阶段核心：**全窗唯一**的顶层底坞宿主。
///
/// 为什么必须是「窗口级、顶层、无裁切」的一层，而不是每张卡里挂一条：
///
/// 旧实现里底坞活在卡片内部（`dockDetailsHost`），于是每一层卡片圆角裁切都会把
/// 玻璃的弥散环与投影切成硬直线。为了救像素，历史上先后长出了 `FFDockOverlayRelocation`
/// （把底坞从容器里搬进卡片无裁切浮层）、`-16/+16` 负边距外扩、`FFDockShadowPlateView`
/// 宿主背板等一整串黑客 —— 每一层都在为上一层的裁切打补丁，最后既没有一处是真源，
/// 也永远修不干净（四角暗角、底缘硬切、双层玻璃黏连反复复发）。
///
/// 现在反过来：底坞**不属于任何卡片**。它挂在窗口内容视图的最顶层，位于
/// `cardDeck.stageView` 之上，`masksToBounds = false`，物理上不可能被任何卡片的
/// 圆角裁切碰到。卡片这一侧只剩停靠契约（`FFDockContainerHosting`）：告诉我能力、
/// 停靠槽矩形、载荷，剩下的全在这里。
///
/// 四条硬不变量（由单测钉死）：
/// 1. `masksToBounds == false`，内容层同样不裁切；
/// 2. `hitTest` 只把**底坞本体矩形**内的点交给 SwiftUI，其余 100% 穿透给下方卡片；
/// 3. 根视图只在 `init` 构造一次（零 rootView 赋值），刷新全部走 `@Published`；
/// 4. 位置由控制器按停靠槽矩形写入，宿主自己不算任何几何。
@MainActor
final class FFWindowDockOverlayHost: NSView, FFRegionAware {
    /// 底坞宿主恒为面板区：点击底坞永远不能穿透到 .window 触发拖窗口。
    var ffRegion: FFRegion { .panel }

    /// 全窗唯一的底坞状态真源。
    let model: FFBottomDockViewModel
    /// 业务出口集合（引用类型，视图与宿主持有同一实例）。
    let callbacks: FFBottomDockV2Callbacks

    /// 只构造一次的 SwiftUI 宿主（`sizingOptions = []`，尺寸完全由本视图的 frame 决定）。
    private let hosting: NSHostingView<FFWindowDockView>

    /// 底坞**本体**在宿主坐标里的矩形（不含四周透明画布）。
    ///
    /// 命中判定必须只认这一块：宿主为了画玻璃折射把四周外扩了 16pt，
    /// 若整块 bounds 都吃事件，卡片底部 16pt 的空白会被这层看不见的壳挡住（真机「点不动」）。
    private(set) var dockBodyRect: CGRect = .zero

    /// 「此刻有没有东西可画」。控制器在焦点卡是设置/插件/新建卡时置 false。
    var isDockVisible: Bool = false {
        didSet {
            guard isDockVisible != oldValue else { return }
            isHidden = !isDockVisible
        }
    }

    init(model: FFBottomDockViewModel, callbacks: FFBottomDockV2Callbacks) {
        self.model = model
        self.callbacks = callbacks
        self.hosting = NSHostingView(rootView: FFWindowDockView(model: model, callbacks: callbacks))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // 硬不变量 1：宿主与其内容层都绝不裁切。
        layer?.masksToBounds = false
        clipsToBounds = false
        isHidden = true

        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.wantsLayer = true
        hosting.layer?.masksToBounds = false
        hosting.clipsToBounds = false
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFWindowDockOverlayHost 不支持 IB 初始化") }

    /// 窗口非 key 时，第一下点击也必须直接生效。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 命中测试：只有底坞本体矩形吃事件，其余穿透。
    ///
    /// 坐标系纪律：`hitTest(_:)` 的入参在**父视图**坐标系里，必须先换算到本视图坐标
    /// 再比对，否则只要宿主不贴着父视图原点，判定就会整体错位。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isDockVisible else { return nil }
        let local = superview.map { convert(point, from: $0) } ?? point
        guard dockBodyRect.contains(local) else { return nil }
        guard let hit = super.hitTest(point) else { return nil }
        return hit === self ? nil : hit
    }

    /// 写入宿主 frame 与底坞本体矩形，并同步卡片宽度（K 档预算要用真实卡宽）。
    ///
    /// - Parameters:
    ///   - frame: 宿主在窗口坐标系里的矩形（= 停靠槽 + 四周透明画布）。
    ///   - bodyRect: 底坞本体在宿主坐标里的矩形。
    ///   - cardWidth: 停靠槽宽度（= 卡片内容宽），驱动圆钮 K 档。
    func apply(frame: CGRect, bodyRect: CGRect, cardWidth: CGFloat) {
        self.frame = frame
        self.dockBodyRect = bodyRect
        hosting.frame = bounds
        model.updateCardWidth(cardWidth)
    }

    /// 外观变化：把 isDark 重新灌进模型（玻璃材质自己跟系统走，里面的文字/描边不会）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        model.isDark = (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }

    // MARK: - 测试钩子

    var clipsForTesting: Bool { layer?.masksToBounds ?? true }
    var hostingClipsForTesting: Bool { hosting.layer?.masksToBounds ?? true }
    var hostingIdentityForTesting: ObjectIdentifier { ObjectIdentifier(hosting) }
    var callbacksIdentityForTesting: ObjectIdentifier { ObjectIdentifier(callbacks) }
    var hostingFrameForTesting: CGRect { hosting.frame }
}
