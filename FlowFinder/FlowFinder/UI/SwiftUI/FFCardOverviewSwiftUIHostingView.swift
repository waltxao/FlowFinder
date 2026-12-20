import SwiftUI
import AppKit

/// M8（2026-11-26）· SwiftUI 总览浮层的 AppKit 挂载壳。
///
/// 为什么还要一层壳：`MainWindowController.cardOverview` 的显隐、淡入淡出动画与
/// 既有测试（`tileCount` / `superview`）都按 NSView 语义写的。壳子只负责把
/// `FFCardOverviewSwiftUIView` 钉满自己，并转出同一组只读访问器，
/// 于是挂载点与测试断言都无需改写。
///
/// 10C-R2 新增三件事（2.1 / 2.2 / 原地刷新）：
/// ① **过渡桥**：持有一份 `FFCardOverviewTransition`，`animateIn()` / `animateOut()`
///    从 AppKit 侧驱动 SwiftUI 的缩放 + 淡出，替代旧实现「只动 alphaValue」；
/// ② **双指上下滑**：在 `scrollWheel` 里按 `FFCardOverviewSwipe` 累积判定，
///    上滑退出、下滑进入（后者在总览外由窗口层调用同一策略）；
/// ③ **原地刷新** `update(tiles:savedSets:)`：改卡片状态（锁定 / 重排 / 关一个）时
///    只换数据、不重建浮层 —— 重建会让缩略图闪一次并且每次都重播入场动画。
///
/// 为什么不直接换 `hosting.rootView`：静态扫描第 14 项（hosting.rootView 赋值刷新）
/// 是全仓硬阻断，真正要禁的是「靠整树重灌代替状态更新」。本类用**可观察数据源**
/// `FFCardOverviewModel` 承载 tiles / savedSets，SwiftUI 侧以 `@ObservedObject` 订阅：
/// 改数据只触发 SwiftUI 自己重算，宿主一行 rootView 都不碰。rootView 只在 init 里赋一次。
final class FFCardOverviewSwiftUIHostingView: NSView {

    private let transition = FFCardOverviewTransition()
    /// 可观察数据源（原地刷新的唯一通路，见类注释第 ③ 条）。
    private let model: FFCardOverviewModel
    private let hosting: NSHostingView<FFCardOverviewRefreshHost>
    private var aspectRatio: CGFloat
    /// 双指滑动的累积位移（一次手势结束后清零）。
    private var accumulatedSwipe: CGFloat = 0

    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onBatchClose: (([UUID]) -> Void)?
    var onToggleLock: ((UUID) -> Void)?
    var onToggleLockSlot: ((UUID) -> Void)?
    var onReorder: ((UUID, UUID) -> Void)?
    /// Wave 3 · W3-3.2：总览尾部虚线占位卡 → 新建一张卡片。
    var onAddCard: (() -> Void)?
    /// 头部 ✕：收起总览（与既有 `onClose` 语义不同，后者是「关掉某张卡」）。
    var onDismiss: (() -> Void)?
    /// N05：常用卡组（保存 / 恢复 / 重命名 / 覆盖更新 / 删除）。
    var onSaveSet: ((String, [UUID]) -> Bool)?
    var onApplySet: ((UUID) -> Void)?
    var onRenameSet: ((UUID, String) -> Bool)?
    var onUpdateSet: ((UUID) -> Bool)?
    var onDeleteSet: ((UUID) -> Bool)?

    /// 与 AppKit 版同名的测试钩子：格子数。
    var tileCount: Int { model.tiles.count }
    /// N05：等比缩略卡的宽高比（测试用）。
    var aspectRatioForTesting: CGFloat { aspectRatio }
    /// 2.1：当前是否处于「已就位」态（入场动画跑完 / 尚未开始收起）。
    var isShownForTesting: Bool { transition.shown }
    /// 2.2：累积的垂直滑动位移（测试用）。
    var accumulatedSwipeForTesting: CGFloat { accumulatedSwipe }

    init(tiles: [FFCardOverviewSwiftUIView.Tile],
         aspectRatio: CGFloat = FFCardOverviewSwiftUIView.defaultAspect,
         savedSets: [FFSavedCardSet] = [],
         onSelect: ((UUID) -> Void)? = nil,
         onClose: ((UUID) -> Void)? = nil,
         onBatchClose: (([UUID]) -> Void)? = nil,
         onToggleLock: ((UUID) -> Void)? = nil,
         onToggleLockSlot: ((UUID) -> Void)? = nil,
         onReorder: ((UUID, UUID) -> Void)? = nil,
         onAddCard: (() -> Void)? = nil,
         onDismiss: (() -> Void)? = nil,
         onSaveSet: ((String, [UUID]) -> Bool)? = nil,
         onApplySet: ((UUID) -> Void)? = nil,
         onRenameSet: ((UUID, String) -> Bool)? = nil,
         onUpdateSet: ((UUID) -> Bool)? = nil,
         onDeleteSet: ((UUID) -> Bool)? = nil) {
        self.model = FFCardOverviewModel(tiles: tiles, savedSets: savedSets)
        self.aspectRatio = aspectRatio
        self.onSelect = onSelect
        self.onClose = onClose
        self.onBatchClose = onBatchClose
        self.onToggleLock = onToggleLock
        self.onToggleLockSlot = onToggleLockSlot
        self.onReorder = onReorder
        self.onAddCard = onAddCard
        self.onDismiss = onDismiss
        self.onSaveSet = onSaveSet
        self.onApplySet = onApplySet
        self.onRenameSet = onRenameSet
        self.onUpdateSet = onUpdateSet
        self.onDeleteSet = onDeleteSet
        let transition = self.transition
        let model = self.model
        let aspect = aspectRatio
        var view = FFCardOverviewSwiftUIView(tiles: model.tiles,
                                             aspectRatio: aspect,
                                             savedSets: model.savedSets,
                                             transition: transition)
        view.onSelect = onSelect
        view.onClose = onClose
        view.onBatchClose = onBatchClose
        view.onToggleLock = onToggleLock
        view.onToggleLockSlot = onToggleLockSlot
        view.onReorder = onReorder
        view.onAddCard = onAddCard
        view.onDismiss = onDismiss
        view.onSaveSet = onSaveSet
        view.onApplySet = onApplySet
        view.onRenameSet = onRenameSet
        view.onUpdateSet = onUpdateSet
        view.onDeleteSet = onDeleteSet
        self.hosting = NSHostingView(rootView: FFCardOverviewRefreshHost(model: model,
                                                                        aspectRatio: aspect,
                                                                        base: view))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        // 2.1：先置于收拢态（0.86 / 透明），挂进窗口后再放下 —— 于是入场必然有位移可播。
        // 这样即使控制器仍走旧的 alphaValue 淡入，也能白拿到一次缩放弹入。
        transition.shown = false
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("FFCardOverviewSwiftUIHostingView 不支持 IB 初始化")
    }

    override var isOpaque: Bool { false }

    /// 2.1：挂进窗口的下一拍放下收拢态，跑缩放 + 淡入。
    ///
    /// 为什么不在 `init` 里直接置 shown = true：`NSHostingView` 首帧布局前 SwiftUI 还没
    /// 提交初始状态，此时改状态会被合并成「终态即首态」，位移与淡入都不发生。
    /// 放到 `viewDidMoveToWindow` 的下一拍，首帧先渲染 0.86/0，再过渡到 1.0/1。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !transition.shown else { return }
        // 「降低动态效果」开着时直接落到终态：绝不留一个半透明浮层在屏幕上。
        if FFMotion.animationDuration(1) == 0 {
            transition.shown = true
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.transition.shown = true
        }
    }

    // MARK: - 2.1 过渡

    /// 入场：先置于收拢态（0.86 / 透明），下一拍再放下 —— 这样 SwiftUI 才有
    /// 「从 0.86 弹到 1.0」的位移动画可播，而不是首帧就是终态。
    func animateIn() {
        guard !transition.shown else { return }
        transition.shown = true
    }

    /// 把浮层置于收拢态（供 `showCardOverview()` 在挂载前调用）。
    func prepareForEntrance() {
        transition.shown = false
    }

    /// 出场：驱动缩放 + 淡出，动画结束（或 `reduceMotion` 下立即）后回调摘视图树。
    ///
    /// 为什么不用 `NSAnimationContext` + `animator().alphaValue`：那条路只能动 alpha，
    /// 做不出「卡片向中心缩回去」的空间感，而且 SwiftUI 的缩放与 AppKit 的 alpha
    /// 会各跑一套节奏（实测能差出 1–2 帧，收尾时浮层边缘会抖一下）。
    func animateOut(completion: @escaping () -> Void) {
        transition.shown = false
        let duration = FFMotion.animationDuration(FFCardOverviewTransition.response)
        guard duration > 0 else {
            completion()
            return
        }
        // 弹簧的视觉落定时间取 response：0.34s 时位移已贴近终态，剩下的过冲不可见。
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { completion() }
        // 锁屏 / 离屏时异步回调可能被延后；同一条兜底保证视图树一定被摘掉。
        FFMotion.settle(after: duration) { completion() }
    }

    // MARK: - 原地刷新

    /// 只换数据、不重建浮层（卡片锁定 / 重排 / 关掉一张之后调用）。
    ///
    /// 旧路径 `refreshCardOverviewIfVisible()` 是 hide + show：缩略图闪一次、
    /// 入场动画重播一次，改一个锁位整块浮层像被重新打开。
    /// 现在写进可观察模型，SwiftUI 自己 diff —— 不碰 rootView，缩略图不闪、动画不重播。
    func update(tiles newTiles: [FFCardOverviewSwiftUIView.Tile],
                savedSets newSets: [FFSavedCardSet]? = nil) {
        model.tiles = newTiles
        if let newSets { model.savedSets = newSets }
    }

    /// C2：只替换单张磁贴（冷卡预取回填时增量刷新，不触发全量抓图）。
    func updateTile(_ tile: FFCardOverviewSwiftUIView.Tile) {
        guard let index = model.tiles.firstIndex(where: { $0.id == tile.id }) else { return }
        model.tiles[index] = tile
    }
    // MARK: - 2.2 双指上下滑

    /// 双指上下滑进出总览。
    ///
    /// **为什么这里能安全接管垂直滚轮**：浮层内部那张 `LazyVGrid` 在自己的
    /// SwiftUI `ScrollView` 里，滚动事件先被它消费；只有落在**浮层留白 / 标题条**
    /// 上的滚轮才会冒泡到本视图。因此这里收到的垂直 delta 天然是「用户不是在翻网格」，
    /// 拿它做进出判定不会和网格滚动打架。
    ///
    /// 阈值口径：累积 |deltaY| ≥ 40pt（见 `FFCardOverviewSwipe`）；一次手势
    /// 结束后（`phase == .ended` / 惯性结束）一律清零，避免慢速滚动攒出误触发。
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else {
            super.scrollWheel(with: event)
            return
        }
        let dy = event.scrollingDeltaY
        if event.phase == .began || event.momentumPhase == .began {
            accumulatedSwipe = 0
        }
        accumulatedSwipe += dy
        let resolved = FFCardOverviewSwipe.resolve(accumulatedDeltaY: accumulatedSwipe)
        if resolved.triggered {
            accumulatedSwipe = 0
            switch resolved.direction {
            case .exit:
                // 上滑 = 收起总览（与 Mission Control 的「向上一撩」同义）。
                onDismiss?()
            case .enter, .none:
                // 已经在总览里，下滑不再叠一层（进场方向由窗口层负责）。
                break
            }
            return
        }
        if event.phase == .ended || event.momentumPhase == .ended {
            accumulatedSwipe = 0
        }
        super.scrollWheel(with: event)
    }
}
