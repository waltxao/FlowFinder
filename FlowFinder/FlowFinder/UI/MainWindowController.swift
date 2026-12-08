import Cocoa
import Combine
import Defaults
import SwiftUI
import QuickLook
import Quartz

/// 自定义 NSSplitView 子类：任务 R5 — divider 悬停高亮
/// v0.7.6 发布后修复轮：亮点跟随鼠标 Y（上下各 60pt 渐隐）+ 拖动绝对跟随（禁隐式动画消迟滞）。
/// 2026-10-20 #8：分隔发光条与 hover 高亮**全部移除**，把手改到「面板卡片的边缘」，
/// 用户直接拖卡片外沿调宽，不必瞄准缝隙正中那条看不见的线。
/// 拖动调宽时跟随鼠标的宽度浮标；只显示，不参与命中。
 final class FFDividerBadgeLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

class FFSplitView: NSSplitView {

    /// 手动拖拽状态（dividerThickness=0 时 NSSplitView 内置拖拽不生效）
    /// internal：拖动期间控制器要跳过宽度写盘，松手后由 onResizeDragEnded 补写
    internal private(set) var isDragging = false

    /// 双面板分栏：最小宽度按窗口宽度软降到 360；侧栏分栏保持固定 min/max。
    var adaptivePaneMinimum = false

    /// 双面板分栏允许双击 50/50 与 25/50/75 吸附。
    var allowsRatioGestures = false

    /// 一次手动调宽结束（松手）。控制器在此补写宽度记忆。
    var onResizeDragEnded: (() -> Void)?

    /// 双击分栏（仅双面板）。
    var onDoubleClickDivider: (() -> Void)?

    /// 拖动时回调宽度浮标（text=nil 表示隐藏；rect 为分栏坐标系）。
    var onWidthBadgeChanged: ((_ text: String?, _ rectInSplit: NSRect?) -> Void)?

    /// 鼠标按下瞬间与分隔线的水平偏移。
    /// 把手在卡片外沿、与分隔线差 8pt；不记这个偏移的话，按下瞬间卡片会跳 8pt。
    private var grabOffset: CGFloat = 0

    /// 当前可见子视图数。单窗口模式下另一侧 isHidden，此时不应响应分隔线拖拽
    /// （否则可以把隐藏面板拖出来，与单窗状态冲突）
    private var visibleSubviewCount: Int { arrangedSubviews.filter { !$0.isHidden }.count }

    /// v0.6.9: divider 厚度为 0（移除可见分割线，间隙由卡片边距提供）
    override var dividerThickness: CGFloat {
        return 0
    }

    /// 把手位置（split 自身坐标系）。
    ///
    /// 2026-10-20 #8：把手贴在**面板卡片的外沿**——
    /// 双操作区是「左卡片右沿 / 右卡片左沿」，侧栏缝是「操作区左卡片左沿」。
    /// 提供器每次实时求值，布局变化后把手位置自动跟随。
    var handlePositionsProvider: (() -> [CGFloat])?

    /// 命中把手时的光标
    var handleCursor: NSCursor = .resizeLeftRight

    /// 左侧子视图最小宽度。侧栏分隔用 180，双操作区用 400。
    /// 分隔线厚度为 0 时系统不接管拖拽，最小/最大值只能由本类自行 clamp。
    var leadingMinWidth: CGFloat = FFDividerGlowMath.minPaneWidth

    /// 右侧子视图最小宽度（双操作区两侧各 400；侧栏分隔右侧为操作区，同样按 400 保底）
    var trailingMinWidth: CGFloat = FFDividerGlowMath.minPaneWidth

    /// 左侧子视图最大宽度（侧栏 280；双操作区不限）
    var leadingMaxWidth: CGFloat?

    /// 当前把手 X 列表
    private var handlePositions: [CGFloat] { handlePositionsProvider?() ?? [] }

    /// 把手 X 列表（自检用）
    var handleXPositions: [CGFloat] { handlePositions }

    /// 分隔线当前 X（左子视图右边缘）。仅限静止状态回读；
    /// 拖动中必须使用 applyDividerPosition 返回的计算值（布局可能滞后一拍）。
    private var currentDividerX: CGFloat {
        return arrangedSubviews.count >= 2 ? arrangedSubviews[0].frame.maxX : 0
    }

    /// 鼠标是否落在某个把手上
    /// internal：决策表要在 mouseDown 之前判定「这个点是不是把手」
    ///
    /// 2026-10-21 C2：标签条已提升为窗口级顶栏，分栏内部不再有标题带遮挡；
    /// 热区按 X 判定（±6pt = 12pt），但必须落在分栏自身高度内，
    /// 否则点到顶栏标签的缝隙 X 也会被误判成调宽。
    func handleHit(atX x: CGFloat, y: CGFloat) -> Bool {
        guard bounds.contains(NSPoint(x: x, y: y)) else { return false }
        return handlePositions.contains { abs(x - $0) <= FFDividerGlowMath.hotZoneRadius }
    }

    /// 窗口坐标点是否命中本 split 的某个把手
    func handleHit(windowPoint point: NSPoint) -> Bool {
        let local = convert(point, from: nil)
        return handleHit(atX: local.x, y: local.y)
    }

    /// F01：光标栈归属标记 —— 只有本 split **自己推入过** handleCursor，
    /// 离开把手时才允许恢复箭头。旧实现无条件 arrow.set()，
    /// 鼠标划过分隔带就会把别处（圆钮 pointingHand / 拖拽 crosshair）推入的光标擦掉。
    private var isShowingHandleCursor = false

    /// 仅在「是自己推入的」前提下恢复箭头，杜绝跨视图抢光标。
    private func restoreArrowIfOwned() {
        guard isShowingHandleCursor else { return }
        isShowingHandleCursor = false
        NSCursor.arrow.set()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard visibleSubviewCount >= 2 else {
            restoreArrowIfOwned()
            return
        }
        let loc = convert(event.locationInWindow, from: nil)
        if handleHit(atX: loc.x, y: loc.y) {
            handleCursor.set()
            isShowingHandleCursor = true
        } else if !isDragging {
            restoreArrowIfOwned()
        }
    }

    /// 绝对跟随：分隔线目标位置一律取 clamp(鼠标X + 偏移)，返回实际生效的位置。
    /// 按下瞬间即对齐鼠标正下方（跳动 ≤ 热区半径 6pt）。
    @discardableResult
    private func applyDividerPosition(mouseX: CGFloat, mouseY: CGFloat) -> CGFloat {
        let raw: CGFloat
        if adaptivePaneMinimum, bounds.width > 1 {
            let ratio = FFPaneWidthMath.snappedRatio(mouseX / bounds.width, total: bounds.width)
            raw = FFPaneWidthMath.clampLeft(ratio * bounds.width, total: bounds.width)
        } else {
            raw = FFDividerGlowMath.clampedDividerPosition(
                mouseX: mouseX,
                boundsWidth: bounds.width,
                leadingMin: leadingMinWidth,
                trailingMin: trailingMinWidth
            )
        }
        let clamped = leadingMaxWidth.map { min(raw, $0) } ?? raw
        setPosition(clamped, ofDividerAt: 0)
        showWidthBadge(position: clamped, mouseY: mouseY)
        return clamped
    }

    /// 命中把手（±6pt）：按下即对齐并进入拖拽；未命中：交给系统处理
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard visibleSubviewCount >= 2, handleHit(atX: point.x, y: point.y) else {
            super.mouseDown(with: event)
            return
        }
        if event.clickCount == 2, allowsRatioGestures, bounds.width > 1 {
            setPosition(FFPaneWidthMath.doubleClickLeft(total: bounds.width), ofDividerAt: 0)
            onDoubleClickDivider?()
            return
        }
        isDragging = true
        // 记住「鼠标 ↔ 分隔线」的偏移：把手在卡片外沿，与分隔线相差一个卡片留白
        grabOffset = currentDividerX - point.x
        _ = applyDividerPosition(mouseX: point.x + grabOffset, mouseY: point.y)
        handleCursor.set()
        isShowingHandleCursor = true
    }

    /// 拖拽全程 1:1 跟随鼠标 X（绝对模型 + 起始偏移，无起点记账）
    override func mouseDragged(with event: NSEvent) {
        guard isDragging, visibleSubviewCount >= 2 else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        applyDividerPosition(mouseX: point.x + grabOffset, mouseY: point.y)
    }

    /// 拖拽结束
    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            onWidthBadgeChanged?(nil, nil)
            onResizeDragEnded?()
        } else {
            super.mouseUp(with: event)
        }
        let loc = convert(event.locationInWindow, from: nil)
        if handleHit(atX: loc.x, y: loc.y) {
            // 松手仍在把手上：光标本就该是 resize，标记归属。
            isShowingHandleCursor = true
        } else {
            restoreArrowIfOwned()
        }
    }

    private func showWidthBadge(position: CGFloat, mouseY: CGFloat) {
        let text = "\(Int(position.rounded())) pt"
        let y = isFlipped ? mouseY + 10 : bounds.height - mouseY + 10
        onWidthBadgeChanged?(text, NSRect(x: position - 40, y: y, width: 80, height: 22))
    }
}

// MARK: - OpaqueContainerView

/// 重写 isOpaque 返回 true 的 NSView 子类。
///
/// 根因修复：当 window.isOpaque=false 且 backgroundColor=.clear 时，macOS 窗口服务器
/// 使用逐像素 alpha 决定鼠标事件捕获。普通 NSView 的 isOpaque 默认返回 false，
/// 且其 layer 背景为 clear（alpha=0），导致整个窗口对所有像素透明——鼠标事件全部穿透。
///
// FFOpaqueContainerView 已提取到 FFCommon.swift（统一实体背景容器）
// 原 OpaqueContainerView 已由 FFOpaqueContainerView 替代

// MARK: - FFSidebarRevealHost

/// 侧栏隐藏后窗口左上角的「显示侧栏」开关（2026-10-19 #10）。
///
/// 铺满整个内容区，但只有按钮本身接收点击（`hitTest` 对非按钮区域返回 nil），
/// 因此不会挡住文件列表。按钮位置在 `layout()` 里按红绿灯的真实位置反算——
/// 写死坐标在换机器 / 全屏切换后会错位。
final class FFSidebarRevealHost: NSView {

    let button = NSButton()
    /// macOS 26+ 液态玻璃背景（包裹按钮，提供圆形玻璃底座）
    private var glassBackgroundView: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        // macOS 26+：在按钮下方添加液态玻璃圆形底座
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView()
            glassView.style = .clear
            glassView.translatesAutoresizingMaskIntoConstraints = false
            glassView.appearance = NSApp.appearance
            addSubview(glassView)
            glassBackgroundView = glassView
        }

        button.bezelStyle = .inline
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = FFChromeIcon.image(.panelLeftOpen, size: 16)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = "显示侧边栏 (⌥⌘S)"
        addSubview(button)
    }

    /// 除按钮外不吃事件：文件列表的点击/拖拽要能穿透过去
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    override func layout() {
        super.layout()
        let size: CGFloat = 24
        var x: CGFloat = 12
        var centerFromTop: CGFloat = 26

        if let window,
           !window.styleMask.contains(.fullScreen),
           let close = window.standardWindowButton(.zoomButton) ?? window.standardWindowButton(.closeButton),
           let closeSuperview = close.superview {
            let rectInWindow = closeSuperview.convert(close.frame, to: nil)
            let maxX = convert(NSPoint(x: rectInWindow.maxX, y: 0), from: nil).x
            let center = convert(NSPoint(x: rectInWindow.midX, y: rectInWindow.midY), from: nil)
            if maxX.isFinite, center.y.isFinite {
                x = maxX + 8
                centerFromTop = bounds.height - center.y
            }
        }

        let buttonOrigin = NSPoint(x: x, y: bounds.height - centerFromTop - size / 2)
        button.frame = NSRect(origin: buttonOrigin, size: NSSize(width: size, height: size))

        // macOS 26+：玻璃底座跟随按钮位置，略大于按钮（28 vs 24）
        if #available(macOS 26.0, *), let glassView = glassBackgroundView as? NSGlassEffectView {
            let glassSize: CGFloat = 28
            glassView.frame = NSRect(
                x: buttonOrigin.x - (glassSize - size) / 2,
                y: buttonOrigin.y - (glassSize - size) / 2,
                width: glassSize, height: glassSize
            )
            glassView.cornerRadius = glassSize / 2
        }
    }
}

// MARK: - MainWindowController

/// 窗口舞台色罩（Plan 10A · T2）：铺在 `.behindWindow` 磨砂之上、
/// 卡片之下的一层**半透明**画布色。
///
/// 为什么是色罩而不是实底：窗口底层的 `NSVisualEffectView(.sidebar)` 已经把桌面壁纸
/// 揉成柔和的 behind-window 磨砂（Gemini macOS 侧栏那层质感），但卡片之间的空隙若仍是
/// 100% 不透明底色，磨砂就永远透不出来 —— 用户看到的照旧是一块死板的白/黑画布。
/// 这里让画布只保留 **0.42（浅）/ 0.52（深）** 的遮盖力：桌面色彩能透上来形成氛围，
/// 同时与前景卡片（纸面 alpha 0.86–0.96）仍拉开足够的明度差，悬浮感不丢。
///
/// 无障碍回退：系统「降低透明度」开启时磨砂本身会被系统压成实底，色罩若还是半透明，
/// 壁纸会直接从色罩里透出来（对比度失控）。此时回退 `alpha = 1.0` 实底，
/// 并监听 `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification` 即时重绘。
final class FFWindowCanvasGradientView: NSView {
    /// 浅色遮盖力。
    static let lightAlpha: CGFloat = 0.42
    /// 深色遮盖力。
    static let darkAlpha: CGFloat = 0.52

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        noteTokens.append(ffObserveSelector(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                            selector: #selector(handleAccessibilityDisplayOptionsChanged)))
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("FFWindowCanvasGradientView 不支持 IB 初始化") }

    deinit { NotificationCenter.default.removeObserver(self) }

    private var noteTokens: [FFNoteSelectorToken] = []

    /// 测试钩子：当前色罩的实际遮盖力（1.0 = 实底回退）。
    private(set) var canvasAlphaForTesting: CGFloat = 1.0
    /// 测试钩子：当前是否处于「降低透明度」实底回退分支。
    private(set) var isSolidFallbackForTesting = false

    override func makeBackingLayer() -> CALayer {
        let gradient = CAGradientLayer()
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 0.7, y: 1)
        gradient.locations = [0, 0.42, 1]
        return gradient
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    @objc private func handleAccessibilityDisplayOptionsChanged() {
        updateColors()
    }

    /// Plan 10A · T2：按当前外观与「降低透明度」系统开关解析遮盖力。
    static func resolvedAlpha(isDark: Bool,
                              reduceTransparency: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) -> CGFloat {
        guard !reduceTransparency else { return 1.0 }
        return isDark ? darkAlpha : lightAlpha
    }

    private func updateColors() {
        guard let gradient = layer as? CAGradientLayer else { return }
        var colors: [CGColor] = []
        var alpha: CGFloat = 1.0
        var solid = false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            alpha = Self.resolvedAlpha(isDark: isDark, reduceTransparency: solid)
            // P0：画布收敛为单一中性底色（深 #0C1119 / 浅 #DFE5EE），不用蓝紫渐变。
            // 卡片要「浮」在画布上，前提是画布与卡片有明确明度差。
            let base = FFCardSurface.canvasColor(isDark: isDark).withAlphaComponent(alpha)
            let blendFraction: CGFloat = isDark ? 0.04 : 0.03
            let mid = base.blended(withFraction: blendFraction, of: isDark ? .white : .black) ?? base
            let palette: [NSColor] = [base, mid, base]
            gradient.locations = [0, 0.5, 1]
            colors = palette.map(\.cgColor)
        }
        canvasAlphaForTesting = alpha
        isSolidFallbackForTesting = solid
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors
        CATransaction.commit()
    }
}

public class MainWindowController: NSWindowController {

    /// 撤销/重做文件操作串行队列：保证 undo 与 redo 的文件操作按序执行，
    /// 避免快速 ⌘Z→⌘⇧Z 时 redo 文件操作与仍在飞行的 undo 文件操作重叠（问题 9）。
    /// internal 访问：FileListView/FileGridView 的拖拽撤销也需经此队列串行化。
    internal static let undoRedoQueue = DispatchQueue(label: "FlowFinder.UndoRedo.Serial")

    // MARK: - Properties

    /// 侧栏默认宽度（v0.8.1 Task 3.1：220 → 192；拖拽区间仍是 180–280）。
    static let sidebarDefaultWidth: CGFloat = 192
    /// 侧栏可拖最小宽度
    static let sidebarMinWidth: CGFloat = 180
    /// 侧栏可拖最大宽度
    static let sidebarMaxWidth: CGFloat = 280
    /// 只有拖侧栏缝才写侧栏宽度（窗口缩放/单双切换不写）。
    func saveSidebarWidthOnly() {
        guard !isAdjustingPaneMode, let sidebar = mainSplitView?.arrangedSubviews.first else { return }
        let width = sidebar.frame.width
        guard width >= MainWindowController.sidebarMinWidth,
              width <= MainWindowController.sidebarMaxWidth else { return }
        sidebarWidthPreference = width
        Defaults[.sidebarWidth] = Double(width)
    }

    /// 只有拖双面板中缝/双击才写面板宽度与比例。
    func savePaneWidthAndRatio() {
        guard !isAdjustingPaneMode,
              let split = paneSplitView,
              split.arrangedSubviews.count == 2,
              split.bounds.width > 1 else { return }
        let leftWidth = split.arrangedSubviews[0].frame.width
        guard leftWidth >= FFPaneWidthMath.effectiveMin(total: split.bounds.width) - 1 else { return }
        Defaults[.paneLeftWidth] = Double(leftWidth)
        paneWidthRatio = min(max(leftWidth / split.bounds.width, 0.01), 0.99)
    }

     func updatePaneWidthRatioFromSplit() {
        guard let split = paneSplitView,
              split.arrangedSubviews.count == 2,
              split.bounds.width > 1 else { return }
        paneWidthRatio = min(max(split.arrangedSubviews[0].frame.width / split.bounds.width, 0.01), 0.99)
    }

    /// 窗口尺寸变化后：先把侧栏钉回偏好宽度，再让两栏按比例伸缩。
     func enforceWindowResizeLayout() {
        guard !isAdjustingPaneMode, !isAnimatingPaneMode,
              let window, let main = mainSplitView else { return }
        if isSidebarVisible, let preferred = sidebarWidthPreference, !main.isDragging {
            window.contentView?.layoutSubtreeIfNeeded()
            main.setPosition(preferred, ofDividerAt: 0)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        applyProportionalPaneWidths()
    }

    /// 窗口缩放时两栏按记忆比例伸缩；侧栏宽度由偏好值保持。
    func applyProportionalPaneWidths() {
        guard !isApplyingProportionalPanes,
              !isAdjustingPaneMode,
              !isSinglePaneMode,
              let split = paneSplitView,
              !split.isDragging,
              split.arrangedSubviews.count == 2,
              split.bounds.width > 1 else { return }
        let total = split.bounds.width
        let target = FFPaneWidthMath.clampLeft(total * paneWidthRatio, total: total)
        let current = split.arrangedSubviews[0].frame.width
        guard abs(current - target) > 1 else { return }
        isApplyingProportionalPanes = true
        split.setPosition(target, ofDividerAt: 0)
        split.adjustSubviews()
        isApplyingProportionalPanes = false
    }

    /// 侧栏宽度记忆键
    private static let sidebarWidthKey = "sidebar_width"
    /// 2026-10-20 #8：左操作面板宽度记忆键（双面板中缝拖动后的结果）
    private static let paneLeftWidthKey = "pane_left_width"
    /// 2026-10-18 #3：单/双窗口模式记忆键
    static let singlePaneModeKey = "single_pane_mode"
    /// 2026-10-19 #10：侧栏隐藏状态记忆键
     static let sidebarHiddenKey = "sidebar_hidden"

    /// 2026-10-19 #10：侧栏隐藏动画时长（DESIGN-SPEC：0.18s 滑出）
     static let sidebarAnimationDuration: TimeInterval = 0.18

    /// 读取上次拖拽记忆的侧栏宽度，落在 [min, max] 内才采用
    /// 恢复左操作面板宽度（双面板中缝位置）；0 表示没有记忆
    static func restoredPaneLeftWidth() -> CGFloat {
        let saved = CGFloat(Defaults[.paneLeftWidth])
        return saved > 0 ? saved : 0
    }

    static func restoredSidebarWidth() -> CGFloat {
        let saved = Defaults[.sidebarWidth]
        guard saved >= Double(sidebarMinWidth), saved <= Double(sidebarMaxWidth) else {
            return sidebarDefaultWidth
        }
        return CGFloat(saved)
    }

    let leftPaneViewModel = PaneViewModel()
    let rightPaneViewModel = PaneViewModel()
    /// Task 9：面板单一真值/焦点/工具/任务所有权迁移到 coordinator，
    /// MainWindowController 通过计算属性转发，保持既有调用点不变。
    lazy var paneCoordinator = PaneCoordinator(leftState: leftPaneViewModel.state,
                                               rightState: rightPaneViewModel.state)
    lazy var sidebarCoordinator = SidebarCoordinator()
    lazy var toolCoordinator = ToolCoordinator()
    lazy var taskCoordinator = TaskCoordinator()
    /// §5.17 数据流第二批：selector 式通知观察 token（deinit 自动清理）
    var noteTokens: [FFNoteSelectorToken] = []
    lazy var shellCoordinator = WindowShellCoordinator(window: window,
                                                      panes: paneCoordinator,
                                                      sidebar: sidebarCoordinator,
                                                      tools: toolCoordinator,
                                                      tasks: taskCoordinator)

    /// XCTest 注入到宿主 App 时不得写用户级设置（启动路径/窗口状态）。
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["FF_TESTING"] == "1"
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// 2026-10-21：窗口内唯一活动面板真值（点击/Tab/⌘1/⌘2/侧栏/菜单都写它）。
    var focus: WindowFocusModel { paneCoordinator.focus }
    /// 迁移期：每面板单一真值，视图仍通过 PaneViewModel 加载。
    var leftPaneStore: PaneStore { paneCoordinator.leftStore }
    var rightPaneStore: PaneStore { paneCoordinator.rightStore }
    var activePane: PaneSide {
        get { focus.activePane }
        set { focus.activate(newValue) }
    }
    /// 防抖: 选中变更工作项，用于取消上一次未完成的 UI 更新，防止快速点击时窗口跳动
    var selectionChangeWorkItem: DispatchWorkItem?
    var cancellables = Set<AnyCancellable>()
    /// W01 兼容层：上一次真正刷新过列表的状态（只读派生，写请走 `renderedStatesBySlot`）。
    var lastRenderedState: [PaneSide: PaneState] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            renderedStatesBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { renderedStatesBySlot[side == .left ? 0 : 1] = value } }
    }
    /// W01 兼容层：已应用的视图模式（只读派生，写请走 `appliedViewModesBySlot`）。
    var lastAppliedViewMode: [PaneSide: ViewMode] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            appliedViewModesBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { appliedViewModesBySlot[side == .left ? 0 : 1] = value } }
    }
    /// 磁盘可用空间缓存与在途请求（避免每次状态发射都同步 statfs）。
    var diskFreeCache: [String: String] = [:]
    var diskFreePending: Set<String> = []

    /// 全局撤销/重做栈（per-window）。通过覆盖 undoManager 计算属性让响应链使用它，
    /// Edit 菜单的 undo:/redo: 通过响应链自动路由到此 UndoManager。
    let ffUndoManager = UndoManager()

    /// Plan 09.2 / 09.3（2026-12-07）· 顶栏左簇最近一次描述符的签名快照。
    ///
    /// 为什么要缓存：`updatePaneUI(slot:)` 被每一次 `$state` 发射调用（选中 / 排序 /
    /// 加载中都会发），而 `FFGlobalTopBar.setContextDescriptor` 每次都要重建两棵
    /// SwiftUI 玻璃簇（`hosting.rootView = …` + `needsLayout`）。签名没变还重建，
    /// 等于每敲一次方向键就抖一帧。这里只在真的变化（或显式 force）时才下发。
    var lastTopBarContextSignature: String?

    /// 覆盖 NSResponder 的 undoManager，让响应链返回自定义的 UndoManager。
    override public var undoManager: UndoManager? {
        ffUndoManager
    }

    var sidebarView: SidebarView { sidebarCoordinator.view }
    internal var leftPaneContainer: NSView!
    var rightPaneContainer: NSView!
    /// #3：分栏两端的卡片包装视图（单窗模式靠 isHidden 收起一侧）
    var leftPaneWrapper: NSView!
    var rightPaneWrapper: NSView!
    /// B1：每侧的内容宿主（文件 UI ↔ 工具标签页）。
    var leftContentHost: FFPaneContentHostView!
    var rightContentHost: FFPaneContentHostView!
    var leftGlassShell: FFGlassShell?
    var rightGlassShell: FFGlassShell?
    var leftToolsHost: NSView!
    /// v0.8.1 Task 4.3：内嵌终端抽屉（左右各一只，共享同一份开合状态）。
    var leftTerminalDrawer: FFTerminalDrawerView!
    var rightTerminalDrawer: FFTerminalDrawerView!
    var rightToolsHost: NSView!
    var leftTitleHeader: FFPaneTitleHeaderView!
    var rightTitleHeader: FFPaneTitleHeaderView!
    var leftTitleHeaderHeight: NSLayoutConstraint!
    var rightTitleHeaderHeight: NSLayoutConstraint!
    /// W01 兼容层：标题区滚动偏移（只读派生，写请走 `titleScrollOffsetsBySlot`）。
    var titleScrollOffsets: [PaneSide: CGFloat] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            titleScrollOffsetsBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { titleScrollOffsetsBySlot[side == .left ? 0 : 1] = value } }
    }
    /// W01 兼容层：卡头状态机（只读派生，写请走 `cardHeaderScrollStatesBySlot`）。
    var cardHeaderScrollStates: [PaneSide: FFCardHeaderScrollState] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            cardHeaderScrollStatesBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { cardHeaderScrollStatesBySlot[side == .left ? 0 : 1] = value } }
    }
    /// W01 兼容层：卡头状态机当前认领的卡（只读派生，写请走 `cardHeaderStateOwnersBySlot`）。
    var cardHeaderStateOwners: [PaneSide: UUID] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            cardHeaderStateOwnersBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { cardHeaderStateOwnersBySlot[side == .left ? 0 : 1] = value } }
    }
    /// W01 兼容层：卡头上一次判态时的目录路径（只读派生，写请走 `cardHeaderStatePathsBySlot`）。
    var cardHeaderStatePaths: [PaneSide: String] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            cardHeaderStatePathsBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { cardHeaderStatePathsBySlot[side == .left ? 0 : 1] = value } }
    }
    /// #3：当前是否单窗口模式（持久化到 single_pane_mode）
    var isSinglePaneMode = false
    /// 批次 1 B1-07：SMB 断线/重连的底部提示
    var smbStatusToast: NSView?
    var smbStatusLabel: NSTextField?
    var smbStatusHideWork: DispatchWorkItem?
    /// B3 Task 8：规则运行提示（已按规则更新 N 项 · 撤销），6 秒自动消失。
    var tagRuleToast: FFTagRuleToast?
    var tagRuleToastRunID: UUID?
    var tagRuleToastHideWork: DispatchWorkItem?
    /// B3 Task 9：超限提示在可撤销 toast 显示期间排队，避免顶掉撤销入口。
    var skipNoticeGate = TagRuleSkipNoticeGate()
    var pendingSkipToastSide: PaneSide?
    /// B3 Task 9：外部改名提示（单飞行）与 SMB/只读卷每卷每会话一次提示。
    let tagSyncPrompt = TagSyncPromptController()
    var sessionPromptGate = TagSessionPromptGate()
    /// 有 sheet 占用窗口时排队的 SMB/只读卷提示：等 sheet 结束再弹。
    /// 排队期间不消耗 gate，避免退化成会被顶掉的 5s 状态后本会话再不提示。
    var pendingSessionPrompts: [(volume: String, reason: TagSessionReason)] = []
    /// SF-3：sheet 会话期间由发起窗口持有编辑器；`onDismiss` 后释放（恰好一次）。
    var activeSmartFolderEditor: FFSmartFolderEditorSheetController?
    /// 标签写入后合并刷新文件视图（外部改名/批量规则会连续广播）。
    var fileTagsReloadWork: DispatchWorkItem?
    /// #7：每个操作区顶部标签条与标签集合
    var leftTabStrip: PaneTabStripView?
    var rightTabStrip: PaneTabStripView?
    var leftTabsStore: PaneTabsStore?
    var rightTabsStore: PaneTabsStore?
    /// 2026-10-21 C2：窗口级全局顶栏（工具/侧栏/标签组/主题/单双栏）
    internal var globalTopBar: FFGlobalTopBar!
    /// v0.8.1 Task 1.2：无限卡片流舞台（平面阴影分层堆叠）。
    /// 默认隐藏：卡片内容接管在 Task 1.3 / Phase 2 逐步完成，先保证既有面板零回归。
    let cardDeck = FFCardDeckStageController()
    /// B03（Plan 08 · M4）：侧栏右沿的独立调宽把手（见安装处注释）。
    private(set) var sidebarResizeHandle: FFSidebarResizeHandle?
    /// 总览浮层（右上角 ⊞ / ⌘⇧E）。
    ///
    /// M8（2026-11-26）：渲染层换成 `FFCardOverviewSwiftUIHostingView`（内部 `LazyVGrid`）。
    /// AppKit 版 `NSGridView` 在 2 张卡时把网格排成 1093pt + 218pt，且要手写死值重刷外观；
    /// SwiftUI 的 `.adaptive` 网格天然等宽、深浅色自适应。旧的 AppKit 总览视图
    /// 保留不删（单测仍直接构造它做几何回归）。
    var cardOverview: FFCardOverviewSwiftUIHostingView?

    // MARK: - Q03 顶栏原地搜索

    /// 顶栏搜索下拉的模型（两组结果：已打开卡片 + 全盘快速匹配）。
    let topBarSearchModel = FFTopBarSearchDropdownModel()
    /// 下拉所在的非激活浮层：挂在窗口外，不抢顶栏输入框的焦点。
    var topBarSearchPanel: NSPanel?
    /// B11（Plan 08 · M4）：顶栏搜索「点外部收起」的本地事件监听令牌。
    /// 展开时装、收起时拆 —— 不能常驻，否则每个窗口都长期吞一份鼠标事件。
    var topBarSearchOutsideMonitor: Any?
    var topBarSearchHosting: NSHostingView<FFTopBarSearchDropdownSwiftUIView>?
    /// 全盘检索防抖（0.25s），连打时只跑最后一次。
    var topBarSearchDebounce: DispatchWorkItem?
    /// P0-4（Plan 09 · M1）：下拉内容的**真实高度**（SwiftUI onGeometryChange 异步回传）。
    /// 旧实现同步读 fittingSize 赌首帧，结果恒为极小值 → 面板停在 120pt 裁切。
    /// 这里只存 SwiftUI 报回的数，布局不再自己猜；0 表示尚未回传。
    var topBarSearchContentHeight: CGFloat = 0
    /// P0-4：下拉要挂的**搜索胶囊**矩形（展开态由顶栏簇回传，屏幕坐标）。
    /// 取不到时退回整簇矩形，保证任何时刻都有落点。
    var topBarSearchCapsuleRect: NSRect?
    /// P0-4：实际用于定位的锚点 —— 优先胶囊，其次整簇。
    var topBarSearchDroppingAnchorRect: NSRect? {
        topBarSearchCapsuleRect ?? globalTopBar.topBarSearchAnchorRect
    }
    /// P0-4 测试钩子：下拉面板是否已创建 / 其内容高度。
    var topBarSearchPanelForTesting: NSPanel? { topBarSearchPanel }
    var topBarSearchContentHeightForTesting: CGFloat { topBarSearchContentHeight }
    /// T04 测试钩子：总览磁贴的条目来源可注入（生产恒为 nil，走真实 viewModel）。
    ///
    /// 需要它是因为无头 XCTest 里 `leftFileListView.viewModel` 从未挂上（窗口未上屏、
    /// 目录未加载），不注入就只能测到空态，测不到「真条目被带出来」这条关键行为。
    var overviewEntriesProviderForTesting: ((PaneSide) -> [FileEntry])?

    var deckOrderOverride: [UUID] = []
    /// D04：本窗口是否由「卡片拖出 / 拆窗入口」派生出来的单栏窗。
    /// 只有它会主动探测「是否被拖进别的窗口的吸附命中区」并请求并入。
    var isDetachedWindow = false
    /// D04：拖回并入的吸附边框（懒建，纯装饰，hitTest 恒 nil）。
    var redockAffordance: FFRedockAffordanceView?
    /// D04：拖动停稳后延迟提交并入（窗口拖动没有可靠的松手回调，用去抖代理）。
    var redockCommitWork: DispatchWorkItem?
    /// v0.8.1 卡片流接管：左右操作区容器在「舞台卡片内容区 / 原包裹视图」之间搬移的记账。
    var leftDeckHandoff = FFDeckContentHandoff()
    var rightDeckHandoff = FFDeckContentHandoff()
    /// M01A（2026-12-02 轨道逻辑治本第三步）：每个物理容器当前绑定的**标签 ID**。
    /// 旧实现把容器死绑到「该侧活动标签」，同侧两张文件卡同时进视口时第二张永远空壳。
    /// 现在容器按「可见槽位里的第 1 / 第 2 张文件卡」动态复用，这里记录当前绑的是谁，
    /// 换绑前把旧面板会话（滚动位置 / 选中项）写回它自己的 PaneTabSession，避免串台。
    /// W01 兼容层：容器当前绑定的标签 ID（只读派生，写请走 `boundTabIDsBySlot`）。
    var slotBoundTabID: [PaneSide: UUID] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            boundTabIDsBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { boundTabIDsBySlot[side == .left ? 0 : 1] = value } }
    }

    // MARK: - N03（2026-12-02）三栏容器池：第三槽（槽位 2）
    //
    // 第三栏在窗口初始化时就把整套容器/视图建好（不进 paneSplitView），
    // 只有卡片流接管且舞台放得下 3 张卡时才被 handOffPaneContainers 复用。
    // PaneSide 不加第三值：第三槽的工具栏/面包屑按 .right 语义走，
    // 委托靠 slotIndex(for:) 按实例反查，见 MainWindowController+PaneSlots.swift。
    let thirdPaneViewModel = PaneViewModel()
    var thirdPaneContainer: NSView!
    var thirdPaneWrapper: NSView!
    var thirdContentHost: FFPaneContentHostView!
    var thirdGlassShell: FFGlassShell?
    var thirdToolsHost: NSView!
    var thirdTerminalDrawer: FFTerminalDrawerView!
    var thirdTitleHeader: FFPaneTitleHeaderView!
    var thirdTitleHeaderHeight: NSLayoutConstraint!
    var thirdPaneToolbar: PaneToolbar!
    var thirdBreadcrumbBar: BreadcrumbBar!
    var thirdFileListView: FileListView!
    var thirdFileGridView: FileGridView!
    var thirdDetailsBar: ExpandableDetailsBar!
    var thirdDetailsBarBottomConstraint: NSLayoutConstraint!
    var thirdToolsModule: FFToolsModuleCoordinator?
    var thirdTabsStore: PaneTabsStore?
    var thirdDeckHandoff = FFDeckContentHandoff()
    /// 活动面板是否落在第三槽。与 `activePane` 互斥，读写统一走 `activePaneSlot`。
    var thirdPaneActive = false

    // MARK: - W01（Plan 08 · M3）三槽位状态统一：[Int: X] 为唯一真源
    //
    // 旧实现是「6 组 [PaneSide: X] 字典 + 6 个 third* 影子属性」双轨记账：
    // 槽位 0/1 写字典、槽位 2 写影子变量，每处读写都要 `slot == 2 ? third : dict[side]`。
    // 双轨的代价不是多几行，而是**语义错位** —— 只要有一个分支写错边，第三槽的状态
    // 就静默变成「读到上一张卡的旧值」，而这正是 B01「卡头按钮操作错卡」的温床。
    // 现在统一成 9 组 [Int: X]，槽位键就是物理容器编号，读写同一条路径、没有分支。
    //
    // `[PaneSide: X]` 旧属性保留为**只读兼容层**（既有测试仍按 .left/.right 读），
    // 值一律经统一访问器从新字典派生，不另存一份，杜绝再次双轨。
    var renderedStatesBySlot: [Int: PaneState] = [:]
    var appliedViewModesBySlot: [Int: ViewMode] = [:]
    var tagCountSignaturesBySlot: [Int: String] = [:]
    var titleScrollOffsetsBySlot: [Int: CGFloat] = [:]
    var boundTabIDsBySlot: [Int: UUID] = [:]
    var terminalOpenBySlot: [Int: Bool] = [:]
    /// 卡头双态状态机与它的认领卡 / 认领目录（三槽同构，不再有 side 版）。
    var cardHeaderScrollStatesBySlot: [Int: FFCardHeaderScrollState] = [:]
    var cardHeaderStateOwnersBySlot: [Int: UUID] = [:]
    var cardHeaderStatePathsBySlot: [Int: String] = [:]
    /// 上一次应用接管时的结论（真机与测试都靠它判断「现在舞台是不是在管」）。
    var deckTakeoverApplied = false
    /// P9：卡片栈重排 / 接管的双重重入闸（防 refreshTabStrip ↔ relayoutCardDeck 无限递归）。
    var isRelayoutingDeck = false
    var isApplyingDeckTakeover = false
    /// P0：舞台左沿的两条互斥约束（侧栏可见 → 跟侧栏右沿 +10；侧栏折叠 → 距容器 +12）。
    var deckLeadingToSidebar: NSLayoutConstraint?
    var deckLeadingToContainer: NSLayoutConstraint?
    /// 顶栏高度两个真源：FFInteractionPolicy.titleBandHeight（标签布局）/ FFTopBarMetrics.height（顶栏约束）。
    /// #5：进入单窗口模式前的窗口宽度，切回双窗口时还原
     var widthBeforeSinglePane: CGFloat?
    /// #5：上次真正应用的模式（nil = 还没完成过一次「带缩放」的切换）。
    /// 用它区分「双→单」的首次切换与「单窗内切活动面板」，避免反复缩放窗口。
     var appliedSinglePaneMode: Bool?
    /// 切模式导致的程序化窗口/分隔线变更期间为 true：此时不写 `sidebar_width`
     var isAdjustingPaneMode = false
    /// 双面板左栏占比（窗口缩放时按此比例伸缩）
    private var paneWidthRatio: CGFloat = 0.5
    private var isApplyingProportionalPanes = false
    /// 侧栏目标宽度；窗口缩放时按此值钉住，而不是取可能被挤压后的 frame
     var sidebarWidthPreference: CGFloat?

    /// 单双面板切换动画进行中（窗口宽度改走 animator）
     var isAnimatingPaneMode = false
    /// 2026-10-19 #10：侧栏是否可见（隐藏后窗口左上角留一个开关按钮）
    internal var isSidebarVisible = true
    /// 主分栏左侧最小宽度覆盖值：侧栏收起 / 动画期间为 0（默认取 sidebarMinWidth）
     var sidebarMinWidthOverride: CGFloat?
    /// 隐藏前记住的侧栏宽度（分隔线归零后 frame 宽度就取不到了）
     var savedSidebarWidthWhileHidden: CGFloat?
    /// v0.8.1 Task 3.1：窄窗（< 680pt）自动折叠侧栏的当前状态。
    /// 只在「跨过阈值」那一次改动，用户手动显隐仍然优先。
     var hasAppliedSidebarAutoCollapse = false
    /// 自动折叠前的侧栏宽度，回到宽窗时按它恢复。
     var sidebarWidthBeforeAutoCollapse: CGFloat?
    /// 侧栏显隐动画定时器（按 0.18s 插值 divider 位置）
     var sidebarAnimationTimer: Timer?
    /// 侧栏隐藏后左上角的「显示侧栏」开关
     var sidebarRevealHost: FFSidebarRevealHost?
    /// 1.2 活动面板描边（替代原 2pt 色条——色条被工具栏盖住，从未可见）
    internal var leftActiveBorder: FFActivePaneBorderView!
    var rightActiveBorder: FFActivePaneBorderView!
    /// J03：预览工具标签由 placement policy 放在「非活动栏」，所以「有预览标签的那一栏」
    /// 并不等于「源文件列表所在的那一栏」。反向同步必须回到发起预览的那一栏，
    /// 否则胶片条换图会把选中写到空目录的另一栏上，源列表纹丝不动。
    var previewSourceSide: PaneSide?
    /// J03③ 反向同步的可达性锚点：发起预览时源面板里可预览文件的完整快照。
    /// 接管期左右容器按可见槽位换绑，viewModel(for: previewSourceSide) 可能已被
    /// restoreSession 换成另一张卡的会话（files 为空或整个换掉），此时 selectByPath
    /// 只在该 VM 的 state.files 里找会静默 return —— 实测表现为「点胶片条换了图，
    /// 源列表选中纹丝不动」。这份快照在发起预览那一刻固定，不受后续换绑影响，
    /// 是反向同步唯一稳定的定位依据。
    var previewPlaylist: [FileEntry] = []
    var leftDetailsBar: ExpandableDetailsBar!
    var leftDetailsBarForTesting: ExpandableDetailsBar? { leftDetailsBar }
    var rightDetailsBarForTesting: ExpandableDetailsBar? { rightDetailsBar }
    var rightDetailsBar: ExpandableDetailsBar!
    /// v0.8.1 Task 2.2：底坞距底约束（终端抽屉关闭 −8 / 打开 −144）。
    var leftDetailsBarBottomConstraint: NSLayoutConstraint!
    var rightDetailsBarBottomConstraint: NSLayoutConstraint!
    /// v0.8.1 Task 2.2：终端抽屉开合状态。真实抽屉是 Phase 4 Task 4.3，
    /// 本轮先把这条维度接到避让公式与底坞位移上（184 / 312 两档由此可达）。
    /// H04：终端开合是面板级状态 —— 左右各一份，只抬所属侧底坞。
    // W01（Plan 08 · M3）单源铁律：终端开合只有 `terminalOpenBySlot` 一份记账。
    // 旧实现另存 leftTerminalOpen / rightTerminalOpen 两个布尔，槽位版入口
    // （setTerminalDrawerOpen(_:forSlot:)）只写字典、side 版入口只写布尔，
    // 两条写路径互不可见 —— 展开详情卡时 onHeightChanged 按槽位读字典读到 false，
    // 抽屉已经打开却算成 257pt 避让（正确 393pt）。现在布尔退化为字典的派生视图。
    private(set) var leftTerminalOpen: Bool {
        get { terminalOpenBySlot[0] ?? false }
        set { terminalOpenBySlot[0] = newValue }
    }
    private(set) var rightTerminalOpen: Bool {
        get { terminalOpenBySlot[1] ?? false }
        set { terminalOpenBySlot[1] = newValue }
    }
    /// 任一侧开着即为真（菜单打勾 / 兼容旧断言的窗口级提问）。
    var isDockTerminalOpen: Bool { leftTerminalOpen || rightTerminalOpen }
    /// 2026-10-24 工具模块：详情栏右侧圆钮 + 工具栏 + 详情圆
    var leftToolsModule: FFToolsModuleCoordinator?
    var rightToolsModule: FFToolsModuleCoordinator?
    var leftToolsModuleForTesting: FFToolsModuleCoordinator? { leftToolsModule }
    var rightToolsModuleForTesting: FFToolsModuleCoordinator? { rightToolsModule }
    var taskProgressBar: TaskProgressBar!
    /// 任务 F11-9：底部进度栏高度约束（0=收起 / 28=展开，复制/移动/粘贴时动态切换）
    var taskProgressBarHeightConstraint: NSLayoutConstraint!
    var mainSplitView: FFSplitView!
    internal var paneSplitView: FFSplitView!
    /// 主内容容器引用（ThemeManager 需设置 appearance 以确保选中高亮可见）
     var mainContainerView: NSView!
    /// Plan 10A · T2：全窗 .behindWindow 磨砂背板（material = .sidebar）。
    /// 它是窗口里唯一一层「吃壁纸」的材质；上方所有卡片/胶囊/圆钮只管自己那层玻璃。
    var windowBackdropView: NSVisualEffectView!
    /// 拖动分栏时显示的宽度浮标（挂在 mainContainer，不能放进 NSSplitView）
     var dividerWidthBadge: FFDividerBadgeLabel!
    /// 诊断：鼠标事件监听器（必须强引用，否则会被立即释放）
     var mouseEventMonitor: Any?
    /// 全局键盘拦截（空格/Enter/Del 统一处理，见 setup 中注释）
     var keyEventMonitor: Any?

    // Wave2：以下面板控件引用改为 internal——MainWindowController+MenuActions 跨文件扩展
    // 需要（menuSearch 聚焦工具栏、menuRename 调用面板 actionsController 等）
    var leftPaneToolbar: PaneToolbar!
    var rightPaneToolbar: PaneToolbar!
     var leftBreadcrumbBar: BreadcrumbBar!
     var rightBreadcrumbBar: BreadcrumbBar!
    var leftFileListView: FileListView!
    var rightFileListView: FileListView!
    var leftFileGridView: FileGridView!
    var rightFileGridView: FileGridView!

    // Clipboard support (must be in main class, not extension)
    var clipboardItems: [String] = []
    var clipboardOperation: ClipboardOperation?

    /// F9-C: 「显示简介」独立窗口控制器（强引用，避免窗口被立即释放）。
    /// 每次显示时复用同一控制器并切换文件路径（仿访达可切换内容的 Get Info 窗口）。
    /// ⌘I 已改走按需详情浮层；此窗口仍供侧栏收藏等入口使用。
    var fileInfoWindowController: FileInfoWindowController?

    func detailsBar(for side: PaneSide) -> ExpandableDetailsBar? {
        side == .left ? leftDetailsBar : rightDetailsBar
    }

    // MARK: - v0.8.1 Task 4.3 · 内置终端抽屉

    /// 任意一侧开着终端即为真（菜单打勾、Esc 判定这类「窗口级提问」用它）。
    var isTerminalDrawerOpen: Bool { isDockTerminalOpen }


    /// H04：终端开合是**面板级**状态，不是窗口级。
    ///
    /// 旧实现只有一份 `isDockTerminalOpen`，`setDockTerminalOpen` 无条件对两侧都抬底坞、
    /// 加 136pt 避让 —— 右栏开终端，左栏底坞也被顶到距底 148pt 悬空，而左侧根本没有抽屉。
    /// 现在每侧各记一份，`applyDockTerminalLayout` 只按各自状态落位。
    func isTerminalOpen(_ side: PaneSide) -> Bool {
        side == .left ? leftTerminalOpen : rightTerminalOpen
    }

    /// 打开 / 收起**活动面板**的终端抽屉（`⌘'` 与菜单共用；Esc 只从抽屉里退）。
    func setTerminalDrawerOpen(_ open: Bool, animated: Bool = true) {
        setTerminalDrawerOpen(open, for: activePane, animated: animated)
    }

    /// 打开 / 收起**指定面板**的终端抽屉（卡头 `>_` 圆钮、⌘'、菜单三入口共用）。
    ///
    /// 打开时把该侧底坞抬到 148pt 并给该侧列表加 136pt 避让（由 `setTerminalOpen` 做），
    /// 同时把该侧目录同步给 shell——用户看到的就是自己正在浏览的目录。
    func setTerminalDrawerOpen(_ open: Bool, for side: PaneSide, animated: Bool = true) {
        guard open != isTerminalOpen(side) else { return }
        let drawer = side == .left ? leftTerminalDrawer : rightTerminalDrawer
        if open {
            let model = viewModel(for: side)
            let directory = SmartFolderActionPolicy.directoryPath(
                model.currentPath, isSmartFolder: model.isSmartFolder) ?? model.currentPath
            drawer?.open(at: directory)
            setTerminalOpen(true, for: side, animated: animated)
        } else {
            drawer?.close()
            setTerminalOpen(false, for: side, animated: animated)
            if let target = side == .left
                ? leftFileListView?.keyFocusTarget
                : rightFileListView?.keyFocusTarget {
                window?.makeFirstResponder(target)
            }
        }
    }

    /// 切目录时同步给**所属侧**已打开的抽屉（未打开则只更显示路径，不启 shell）。
    /// 旧实现无条件写给左右两只抽屉，左栏在浏览 A、右栏在浏览 B 时右栏 shell 会被左栏带走。
    func syncTerminalDirectory(_ path: String, for side: PaneSide) {
        let model = viewModel(for: side)
        let resolved = SmartFolderActionPolicy.directoryPath(
            path, isSmartFolder: model.isSmartFolder) ?? path
        let drawer = side == .left ? leftTerminalDrawer : rightTerminalDrawer
        drawer?.syncDirectory(resolved)
    }

    /// 窗口级兼容入口：一次性开/关**两侧**（老测试与「两侧同开」场景仍走它）。
    func setDockTerminalOpen(_ open: Bool, animated: Bool = false) {
        guard open != isDockTerminalOpen else { return }
        leftTerminalOpen = open
        rightTerminalOpen = open
        applyDockTerminalLayout(animated: animated)
    }

    /// H04 新增：只切换**单侧**终端，另一侧底坞原地不动。
    func setTerminalOpen(_ open: Bool, for side: PaneSide, animated: Bool = false) {
        guard open != isTerminalOpen(side) else { return }
        if side == .left { leftTerminalOpen = open } else { rightTerminalOpen = open }
        applyDockTerminalLayout(animated: animated)
    }

    /// 按两侧各自的状态重算底坞位移与列表避让（唯一落位出口）。
    private func applyDockTerminalLayout(animated: Bool) {
        var offsets: [PaneSide: CGFloat] = [:]
        for side in PaneSide.allCases {
            let open = isTerminalOpen(side)
            let offset = FFDockLayoutContract.dockBottomOffset(terminalOpen: open)
            offsets[side] = offset
            let barHeight = detailsBar(for: side)?.currentHeight ?? FFDockLayoutContract.collapsedHeight
            let list = side == .left ? leftFileListView : rightFileListView
            let grid = side == .left ? leftFileGridView : rightFileGridView
            list?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open)
            grid?.applyDockBottomAvoidance(barHeight: barHeight, terminalOpen: open)
            let module = side == .left ? leftToolsModule : rightToolsModule
            module?.setDockBottomOffset(offset)
        }
        let apply = {
            self.leftDetailsBarBottomConstraint?.constant = -(offsets[.left] ?? 0)
            self.rightDetailsBarBottomConstraint?.constant = -(offsets[.right] ?? 0)
            self.window?.contentView?.layoutSubtreeIfNeeded()
        }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = FFMotionTokens.dockHeightMorphDuration
                ctx.allowsImplicitAnimation = true
                apply()
            }
        } else {
            apply()
        }
        // 卡头 `>_` 钮的激活态跟着走（只刷指示，不重排舞台）。
        cardDeck.refreshTerminalIndicators()
    }

    enum ClipboardOperation {
        case copy
        case cut
    }

    // MARK: - Initialization

    /// - Parameters:
    ///   - startsWithSinglePane: 显式指定初始单/双栏；nil = 读用户上次的选择。
    ///     拖标签生成的新窗口必须传 true，不能继承源窗口的双栏状态。
    ///   - showImmediately: false = 先完成标签注入与定位，再由调用方显示，
    ///     避免新窗口在默认位置用默认内容闪一下。
    ///   - runsSelfTests: 拖拽自检会再创建窗口；派生窗口必须关掉，避免递归。
    public init(startsWithSinglePane: Bool? = nil,
                showImmediately: Bool = true,
                runsSelfTests: Bool = true) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "FlowFinder"
        // #7：改用应用内标签条，关闭系统窗口标签，避免两套标签并存
        window.tabbingMode = .disallowed
        // 最小尺寸 540×420：v0.8.1 架构文档红线 1 强制下限（MIN_WIN_W=540）。
        // 单卡最小宽 300pt 由 FFDeckLayoutMath 保证；侧栏在 <680pt 时自动折叠，
        // 分栏最小宽由 FFPaneWidthMath.effectiveMin 随总宽软降，不再与窗口下限冲突。
        window.minSize = NSSize(width: FFDeckLayoutMath.minWindowWidth, height: 420)
        window.center()
        // 注意：不要在这里 makeKeyAndOrderFront！
        // 必须先完成 setupUI（设置 isOpaque=false, backgroundColor=.clear, 液态玻璃背景），
        // 然后再显示窗口，否则窗口会以不透明状态先渲染一次
        // window.makeKeyAndOrderFront(nil)
        // 不使用 autosave，避免加载之前保存的小窗口尺寸
        // window.setFrameAutosaveName("MainWindow")
        // window.isRestorable = true

        super.init(window: window)

        // 确保窗口可以接收键盘事件
        window.acceptsMouseMovedEvents = true

        setupUI()
        bindDetailsBarsToSelection()
        bindPreviewFilmstripSelection()

        // #3：恢复单/双窗口模式（须在 setupUI 创建完两栏包装视图之后）
        isSinglePaneMode = startsWithSinglePane
            ?? Defaults[.singlePaneMode]
        applyPaneMode()
        // 显示前完成侧栏/分栏初始定位，避免首帧 50/50 闪一下。
        applyInitialSplitPositions()

        // 窗口距顶部保留 8pt 间距
        var frame = window.frame
        let screenHeight = NSScreen.main?.frame.height ?? 900
        let topGap: CGFloat = 8
        frame.origin.y = screenHeight - frame.size.height - topGap
        window.setFrame(frame, display: true)

        setupBindings()
        setupNotifications()
        loadInitialDirectories()
        // 布局稳定后对齐标签条、吐一次面板几何（自动化拖拽测试用）
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentView?.layoutSubtreeIfNeeded()
            self?.updateTabStripFrames()
            self?.alignTrafficLightsToTopBar()
            // v0.8.1 卡片流接管：冷启动不走 handleWindowLayout，必须在这里主动排一次，
            // 否则「开关已开」的用户重启后看到的还是老分栏。
            self?.relayoutCardDeck()
            // 批次 1 B1-03：选择「上次打开的位置」时恢复最后的活动面板
            // H07 回归修复（2026-12-01）：测试宿主不得恢复用户上次的活动面板。
            // XCTest 里 CFFIXED_USER_HOME 并不能隔离掉 com.flowfinder.native 偏好域，
            // 本块在 init 之后由 runloop 泵出，会把测试刚设好的 activatePane(.left)
            // 改回用户真机的 last_active_pane（实测 raw=right），导致
            // handleQuickLook 读 activePaneViewModel 得到 0 条选中（J03 空格预览 4 条红）。
            // 与 loadInitialDirectories 的 isRunningTests 闸保持同一口径。
            if !MainWindowController.isRunningTests,
               Defaults[.startupLocation] == FFStartupPath.Choice.lastLocation.rawValue,
               let restored = FFStartupPath.activePane(
                   from: Defaults[.lastActivePane],
                   singlePane: self?.isSinglePaneMode ?? true) {
                self?.activatePane(restored)
            }
            self?.logPaneGeometry(" 启动")
        }

        // Wave2 P0-4（多窗口）：FSEvents 文件系统监控已上移至 AppDelegate 进程级单实例
        // （CoreBridge 的 watcher 重复 start 会顶掉旧 watcher），本窗口经
        // .fileSystemDidChange 通知接收变更并刷新受影响面板（setupNotifications 注册）。

        // setupUI 完成后再显示窗口（此时透明设置已就绪）
        if showImmediately {
            window.makeKeyAndOrderFront(nil)
        }

        #if DEBUG
        // 拖放落点自检：仅当以 FF_SELFTEST=1 启动时运行，结果写入 /tmp/ff-debug.log
        if runsSelfTests, ProcessInfo.processInfo.environment["FF_SELFTEST"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self else { return }
                // 自检里的侧栏/区域断言假定侧栏可见；结束后恢复用户原状态。
                let wasSidebarVisible = self.isSidebarVisible
                if !wasSidebarVisible {
                    self.setSidebarVisible(true, animated: false)
                }
                self.runDragSelfTest()
                self.runInteractionPolicySelfTest()
                self.runRegionResolveSelfTest()
                self.runDragBehaviorSelfTest()
                self.runTabWeldSelfTest()
                self.runSidebarAvoidanceSelfTest()
                self.runPaneWidthSelfTest()
                self.runListShellSelfTest()
                self.runLayoutStressSelfTest()
                if !wasSidebarVisible {
                    self.setSidebarVisible(false, animated: false)
                }
            }
        }
        #endif
        // #5：启动即单窗模式时，上面那次 applyPaneMode 还没有真实布局宽度可用，
        // 等首个布局周期结束后再补一次「收窄窗口」
        if isSinglePaneMode {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isSinglePaneMode, self.appliedSinglePaneMode != true else { return }
                self.applyPaneMode()
            }
        }
        FFDebug.log("Window state: isKey=\(window.isKeyWindow) isMain=\(window.isMainWindow) isVisible=\(window.isVisible) frame=\(window.frame) ignoresMouseEvents=\(window.ignoresMouseEvents)")
        if let cv = window.contentView {
            FFDebug.log("contentView: type=\(type(of: cv)) frame=\(cv.frame) subviews=\(cv.subviews.map { "\(type(of: $0))" })")
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let window = window else {
            FFDebug.log("setupUI: window is nil!")
            return
        }
        FFDebug.log("setupUI: started, window=\(window.frame)")

        // 窗口必须透明，否则玻璃效果无法模糊窗口背后的内容
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // 2026-10-20 #1：关掉系统对标题栏/背景的窗口拖动。
        // 窗口顶部 28pt 是系统标题栏的拖动区，正好压在操作面板工具栏第一行上——
        // 于是「按住操作面板拖动」拖走的是整个窗口。关掉之后由 FFWindowDrag 按区域放行：
        // 侧栏空白与面板卡片四周留白可拖窗口，操作面板本体改为拖面板。
        window.isMovable = false
        window.title = "FlowFinder"
        // #7：改用应用内标签条，关闭系统窗口标签，避免两套标签并存
        window.tabbingMode = .disallowed

        // 任务 F10-1: 设置 window.delegate，使 windowDidBecomeKey 等回调生效（v0.6.6）
        // 虽然 NSWindowController 父类在 ObjC 层已声明 <NSWindowDelegate>，
        // 但 Swift 编译器仍要求显式声明 extension MainWindowController: NSWindowDelegate
        // 才能将 self 赋值给 (any NSWindowDelegate)?（见文件末 extension）
        // 修复问题15/16 右键菜单不生效的潜在根因
        window.delegate = self

        // Sidebar
        sidebarView.translatesAutoresizingMaskIntoConstraints = false
        sidebarCoordinator.bindToolContext { [weak self] in self?.toolContext() }
        // 批次 1 B1-10：工具页进出后重建 keyViewLoop（含胶囊与 5 个工具行）
        sidebarCoordinator.view.onToolPageVisibilityChanged = { [weak self] in
            self?.buildKeyViewLoops()
        }

        // 左面板（工具栏 + 文件列表 + DetailsBar）—— 任务 R4: 操作区背景色
        // 槽位号必须显式传：保存引用的 switch 按 slotIndex 落点，默认 0 会让右栏覆盖左栏引用。
        leftPaneContainer = createPaneContainer(side: .left, slotIndex: 0)
        rightPaneContainer = createPaneContainer(side: .right, slotIndex: 1)
        // N03（2026-12-02）：第三槽容器。窗口初始化就建好（PaneStore / 标签库需要连续记账），
        // 但不进 paneSplitView —— 只有卡片流接管且舞台放得下 3 张卡时，
        // handOffPaneContainers 才把它搬进第 3 个可见槽位的卡片内容区。
        thirdPaneContainer = createPaneContainer(side: .right, slotIndex: 2)

        // Pane Split View（左右操作区）— 任务 R5: 使用 FFSplitView 实现 divider 悬停高亮
        paneSplitView = FFSplitView()
        paneSplitView.isVertical = true
        paneSplitView.dividerStyle = .thin
        paneSplitView.adaptivePaneMinimum = true
        paneSplitView.allowsRatioGestures = true
        paneSplitView.leadingMinWidth = FFPaneWidthMath.hardMin
        paneSplitView.trailingMinWidth = FFPaneWidthMath.hardMin
        paneSplitView.translatesAutoresizingMaskIntoConstraints = false
        paneSplitView.delegate = self
        paneSplitView.wantsLayer = true
        paneSplitView.layer?.backgroundColor = NSColor.clear.cgColor
        // 问题13修复：左右操作区用圆角卡片包裹，四周留 8pt 边距使圆角在所有边可见
        leftPaneWrapper = makeCardWrapper(for: leftPaneContainer, side: .left)
        rightPaneWrapper = makeCardWrapper(for: rightPaneContainer, side: .right)
        paneSplitView.addArrangedSubview(leftPaneWrapper)
        paneSplitView.addArrangedSubview(rightPaneWrapper)

        // Main Split View（侧边栏 + 操作区）
        // 2026-10-17：改用 FFSplitView，使侧栏宽度可拖（DESIGN-SPEC B-01 160–280）。
        // 原先用无分割线私有子类，dividerThickness=0 时系统不接管拖拽，侧栏宽度被
        // 硬编码 220 固定，用户无法调整——规格里写了「可拖」但实现没有。
        // FFSplitView 自带热区命中 + 渐变亮线 + 绝对跟随拖拽，正好复用。
        let mainSplit = FFSplitView()
        mainSplit.leadingMinWidth = MainWindowController.sidebarMinWidth
        mainSplit.trailingMinWidth = FFDividerGlowMath.minPaneWidth
        mainSplitView = mainSplit
        mainSplitView.isVertical = true
        mainSplitView.dividerStyle = .thin
        mainSplitView.translatesAutoresizingMaskIntoConstraints = false
        mainSplitView.delegate = self
        mainSplitView.wantsLayer = true
        mainSplitView.layer?.backgroundColor = NSColor.clear.cgColor
        mainSplitView.addArrangedSubview(sidebarView)
        mainSplitView.addArrangedSubview(paneSplitView)

        // 2026-10-20 #8：把手贴在「面板卡片的外沿」，不再瞄准缝隙正中那条隐形线。
        //   - 双操作区：左卡片右沿 + 右卡片左沿（两处都调同一条分界：左宽右窄）
        //   - 侧栏缝  ：操作区左卡片的左沿（往左拖 = 侧栏变窄）
        // 上下边缘不设把手——面板高度由窗口高度接管。
        paneSplitView.handlePositionsProvider = { [weak self] in
            guard let self,
                  let left = self.leftPaneWrapper,
                  let right = self.rightPaneWrapper else { return [] }
            let out = FFActivePaneBorderView.edgeOutset
            return [left.frame.maxX - out, right.frame.minX + out]
        }
        mainSplitView.handlePositionsProvider = { [weak self] in
            guard let self, let paneSplit = self.paneSplitView else { return [] }
            return [paneSplit.frame.minX + FFActivePaneBorderView.edgeOutset]
        }
        // 侧栏宽度上限 280（DESIGN-SPEC B-01）
        mainSplit.leadingMaxWidth = MainWindowController.sidebarMaxWidth

        // Task Progress Bar
        taskProgressBar = TaskProgressBar()
        taskProgressBar.translatesAutoresizingMaskIntoConstraints = false

        // 任务 F7: 使用 OpaqueContainerView 修复鼠标穿透与选中渲染（v0.6.5）
        // mainContainer（透明背景以透出玻璃效果）
        let mainContainer = FFOpaqueContainerView()
        mainContainer.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.wantsLayer = true
        mainContainer.layer?.backgroundColor = NSColor.clear.cgColor
        mainContainer.addSubview(mainSplitView)

        // N03（2026-12-02）：第三槽的包裹视图。它只是容器的「家」——
        // 卡片流接管期容器会被 handOffPaneContainers 搬进第 3 个可见卡的内容区，
        // 未接管时整组保持隐藏。这里用 frame 布局（零尺寸、不设 translatesAutoresizing…=false），
        // 避免凭空多出一条 Auto Layout 链去影响既有分栏几何。
        thirdPaneWrapper = makeCardWrapper(for: thirdPaneContainer, side: .right, slotIndex: 2)
        // 改回 autoresizing：这层不进任何 Auto Layout 容器，交给 frame 即可，
        // 否则会凭空多出一条「零尺寸但有约束」的歧义布局链。
        thirdPaneWrapper.translatesAutoresizingMaskIntoConstraints = true
        thirdPaneWrapper.frame = .zero
        thirdPaneWrapper.isHidden = true
        mainContainer.addSubview(thirdPaneWrapper)

        // 2026-10-21 C2：窗口级全局顶栏。标签组是顶栏的子视图，
        // 按左右面板的实际位置手动对齐（见 updateTabStripFrames）。
        let topBar = FFGlobalTopBar()
        globalTopBar = topBar
        leftTabStrip = topBar.leftTabStrip
        rightTabStrip = topBar.rightTabStrip
        leftTabStrip?.side = .left
        rightTabStrip?.side = .right
        leftTabStrip?.delegate = self
        rightTabStrip?.delegate = self
        topBar.setSidebarVisible(true)
        topBar.setSinglePaneMode(isSinglePaneMode)
        topBar.setThemeIcon(for: ThemeManager.shared.currentMode)
        topBar.onSidebarToggle = { [weak self] in
            guard let self else { return }
            self.setSidebarVisible(!self.isSidebarVisible, animated: true)
        }
        topBar.onThemeToggle = { [weak self] in
            self?.toggleThemeFromTopBar()
        }
        topBar.onPaneModeToggle = { [weak self] in
            self?.togglePaneMode()
        }
        // v0.8.1 Task 4.4：右侧工具簇接线收口到这份**活的** setupUI。
        // 此前 onUndo / onSearchToggle / onOverview / onSync / onDedup / onPlugins / onSettings
        // 只在 +WindowChrome.swift 的死 setupUI 里赋值，真机上点这些圆钮没有任何反应。
        topBar.onUndo = { [weak self] in
            guard let self else { return }
            self.undoManager?.undo()
            // 撤销后栈深度变了：↩ 的可用态必须当场回落（不能等下一次 state 发射）。
            self.refreshTopBarNavigationAvailability()
        }
        // Plan 09.2 · P0 漏项修复：顶栏 < / > 此前是**彻底未接线**的哑按钮 ——
        // `onBack` / `onForward` 全仓没有一处赋值，点下去毫无反应（不是视觉问题，是功能缺失）。
        // 现在与 ⌘[ / ⌘] 走同一条 `PaneViewModel.goBack()/goForward()` 链路，但目标是
        // **焦点目录卡**而不是「活动面板」：卡片流里焦点卡未必属于活动槽位
        // （同侧双卡时 activePaneSlot 是标签归属、不是渲染焦点，两者会分叉）。
        // 工具卡 / 搜索卡 / 起始页 / 预览卡聚焦时按设计忽略（没有目录历史可退）。
        topBar.onBack = { [weak self] in
            guard let self else { return }
            _ = self.topBarGoBack()
        }
        topBar.onForward = { [weak self] in
            guard let self else { return }
            _ = self.topBarGoForward()
        }
        // Plan 09.3 · 新增「上一级」：与菜单 ⌘↑ 同源，目标是焦点目录卡。
        // 只在焦点是目录卡时出场（`descriptor.showsGoUp`），到根 `/` 置灰。
        topBar.onGoUp = { [weak self] in
            guard let self else { return }
            _ = self.topBarGoUp()
        }
        // Plan 09.3 · 卡片场景扩展动作：描述符里声明了 id，点击回宿主按 id 分发。
        // 目前没有卡片注册额外动作（`extraActions` 为空），这里先把出口接好，
        // 后续卡片类型只需在描述符里追加条目，顶栏与宿主都不用再改。
        topBar.onContextAction = { [weak self] actionID in
            self?.handleTopBarContextAction(id: actionID)
        }
        // Plan 09.3 · 设置卡分类切换 → `‹ | ›` 可用态跟着变。
        noteTokens.append(ffObserveSelector(FFSettingsNavigationState.didChangeNotification,
                                            selector: #selector(handleSettingsNavigationChanged(_:))))
        // Plan 09.2：撤销栈深度不产生 `$state` 发射（registerUndo 只动 UndoManager），
        // 所以 ↩ 的可用态必须靠 UndoManager 自己的通知驱动，否则撤销完一次仍亮着。
        // 四个通知合起来覆盖「入栈（checkpoint / 组关闭）」与「撤销 / 重做完成」。
        for name in [Notification.Name.NSUndoManagerCheckpoint,
                     Notification.Name.NSUndoManagerDidCloseUndoGroup,
                     Notification.Name.NSUndoManagerDidUndoChange,
                     Notification.Name.NSUndoManagerDidRedoChange] {
            noteTokens.append(ffObserveSelector(name,
                                                selector: #selector(handleUndoStackChanged(_:)),
                                                object: ffUndoManager))
        }
        // Q03：顶栏搜索圆钮 / ⌘⇧F 一律走「原地展开胶囊 + 360pt 玻璃下拉」。
        // 旧 SearchPanelController 居中模态浮层已彻底断入口（文件保留不删）。
        topBar.onSearchToggle = { [weak self] in
            self?.toggleTopBarSearch() ?? false
        }
        topBar.onTopBarSearchQueryChange = { [weak self] text in
            self?.refreshTopBarSearchHits(query: text)
        }
        topBar.onTopBarSearchSubmit = { [weak self] in
            self?.promoteTopBarSearchToCard()
        }
        topBar.onTopBarSearchCancel = { [weak self] in
            self?.collapseTopBarSearch()
        }
        topBar.onOverview = { [weak self] in
            self?.toggleCardOverviewFromTopBar()
        }
        topBar.onSync = { [weak self] in
            self?.openFolderSyncCardFromTopBar()
        }
        topBar.onDedup = { [weak self] in
            guard let self else { return }
            let scope = SmartFolderActionPolicy.directoryPath(
                self.activePaneViewModel.currentPath,
                isSmartFolder: self.activePaneViewModel.isSmartFolder) ?? ""
            guard !scope.isEmpty else { return }
            FFDuplicateScanToolPage.shared.openCardMode(scope: scope, in: self)
        }
        topBar.onPlugins = { [weak self] in
            self?.openPluginCenterCardFromTopBar()
        }
        // N06：齿轮左键弹 Liquid Glass 快捷面板（面板内「打开完整设置…」仍回落到这里）。
        topBar.onSettings = { [weak self] in
            self?.menuSettings(nil)
        }
        // P3：轨道末尾 ⊕ = 新建目录卡片（走与 ⌘T 同一条 newTab 收口）。
        // Q02： 不再盲目复制当前目录，而是打开/聚焦起始页（单例）。
        topBar.onAddCard = { [weak self] in
            guard let self else { return }
            self.openOrFocusNewCard()
        }
        mainContainer.addSubview(topBar)
        // Plan 09.3：首帧就按当前焦点卡算一次描述符。
        // 不刷的话窗口开出来左簇停在 `.sidebarOnly`（只有 ◧），
        // 直到用户第一次点卡片才补齐 `‹ | ›` —— 真机观感是「顶栏按钮迟到一步」。
        refreshTopBarNavigationAvailability(force: true)

        // v0.8.1 Task 1.2：卡片流舞台铺在操作区之上（与分栏几何同框）。
        // 默认隐藏——卡片内容接管在 Task 1.3 / Phase 2 逐步完成，先保证既有面板零回归。
        let deck = cardDeck.stageView
        deck.isHidden = true
        deck.translatesAutoresizingMaskIntoConstraints = false
        // N06（2026-12-02）：底部 TaskProgressBar 已退役 —— 进度改由顶栏任务环承担。
        // 视图对象仍保留（53 处引用要它做 startDirectProgress/completeDirectProgress
        // 的转发口），但**不再进入布局链**：舞台与分栏直接锚到 mainContainer 底边，
        // 所以进度条永远 0 高度、不再挤压卡片舞台。
        taskProgressBar.isHidden = true
        mainContainer.addSubview(deck)
        // P0：舞台四周同样留白（上 8 / 右 12 / 下 12）。左沿分两档：
        // 侧栏可见时距侧栏右沿 +10（卡片不许压在侧栏上），折叠时距容器 +12。
        deckLeadingToSidebar = deck.leadingAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: 10)
        deckLeadingToContainer = deck.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor, constant: 12)
        NSLayoutConstraint.activate([
            deck.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor, constant: -12),
            deck.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            deck.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor, constant: -12)
        ])
        updateDeckLeadingConstraint()
        // 不遮挡侧边栏：舞台与侧边栏同属 mainSplitView 之外的兄弟层，
        // 几何上舞台左沿恒在侧边栏右沿之后（见 FFCardDeckV081Tests）。
        sidebarView.wantsLayer = true
        sidebarView.layer?.zPosition = 1
        // G03A（2026-11-29 真机缺陷）：侧栏圆角与裁切**只在 SwiftUI 那一层**做。
        // 旧实现在这里又设了一次 8pt 圆角 + masksToBounds，与 SwiftUI 悬浮卡构成双层框：
        // 外层把 8pt 呼吸带与卡片阴影一起裁掉，边缘出现一圈硬切、阴影也永远画不出来。
        // 四周留白由 mainSplitView 的外沿约束（顶 8 / 左 12 / 底 12）提供，本层保持透明。
        sidebarView.layer?.ff_applyContinuousCorner(0)
        sidebarView.layer?.masksToBounds = false
        deck.layer?.zPosition = 0

        // B03（Plan 08 · M4）真实缺陷修复：侧栏独立调宽把手。
        //
        // 缺陷现场：卡片流接管时 `paneSplitView.isHidden = true`，mainSplitView 的
        // visibleSubviewCount 降到 1，`FFSplitView.mouseDown` 早退；而 deck（ffRegion = .window）
        // 正压在 mainSplitView 上方 —— 在侧栏右沿拖动直接命中 .window，**整个窗口被拖走**。
        // 把手贴在「侧栏右沿 → 舞台左沿」那 10pt 缝隙正中，层级高于 deck，
        // 自身 ffRegion = .panel 从根上阻断 dragWindow。
        let handle = FFSidebarResizeHandle(frame: .zero)
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.wantsLayer = true
        handle.layer?.zPosition = 20
        mainContainer.addSubview(handle)
        NSLayoutConstraint.activate([
            handle.centerXAnchor.constraint(equalTo: sidebarView.trailingAnchor, constant: 5),
            handle.topAnchor.constraint(equalTo: deck.topAnchor),
            handle.bottomAnchor.constraint(equalTo: deck.bottomAnchor),
            handle.widthAnchor.constraint(equalToConstant: FFSidebarResizeHandle.Metrics.hitWidth),
        ])
        sidebarResizeHandle = handle
        handle.onDrag = { [weak self] delta in self?.applySidebarWidthDelta(delta) }
        handle.onDragEnded = { [weak self] in self?.saveSidebarWidthOnly() }
        // 2026-10-20 #3：标签条已提升到全局顶栏。
        // taskProgressBar 的 addSubview 已上移到舞台之前（见 P0 顺序说明）。

        // 任务 F10-1: 移除 titlebarView 占位，mainSplitView 顶到顶部（v0.6.6）
        // 红绿灯由系统自动浮在侧边栏顶部上方（titlebarAppearsTransparent=true）
        // 侧边栏内部顶部留出红绿灯安全区（由 SidebarView 处理）
        // mainSplitView 的 divider 提供 1pt 发丝线（dividerStyle=.thin）
        // 任务 F11-9：底部进度栏使用动态高度约束（0=收起 / 28=展开），
        // mainSplitView.bottomAnchor 锚定到 taskProgressBar.topAnchor，
        // 这样进度栏展开时会将操作区整体上推，不会遮挡文件列表底部内容。
        // N06：高度约束保留（外部代码仍可能读写它），但恒为 0 —— 视图不在布局链里。
        taskProgressBarHeightConstraint = taskProgressBar.heightAnchor.constraint(equalToConstant: 0)
        taskProgressBarHeightConstraint.priority = .required
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: mainContainer.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: FFTopBarMetrics.height),

            // 内容区从全局顶栏下方开始；活动标签底边焊在顶栏底边。
            // P0：整个工作区画布增加四周呼吸留白——卡片边缘绝不能是窗口边缘。
            // 顶 8 / 左右 12 / 底 12：侧栏与操作区都落在这一层留白之内，视觉上托在画布上。
            mainSplitView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            mainSplitView.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor, constant: 12),
            mainSplitView.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor, constant: -12),
            // N06：双操作区直接贴到画布底边（原「贴进度栏上沿」随进度栏一起退役）。
            mainSplitView.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor, constant: -12),

            taskProgressBarHeightConstraint,
        ])

        // 窗口级磨砂背景（Plan 10A · T2）：全窗统一 `NSVisualEffectView`。
        //
        // 为什么把 macOS 26 的 `NSGlassEffectView` 从这一层撤掉：窗口底铺一整张玻璃，
        // 等于把「玻璃」变成墙纸 —— 上面每一张卡片、每一个胶囊、每一枚圆钮再挂玻璃时，
        // 玻璃叠玻璃，Apple HIG 明令禁止（层与层之间失去明度差，真机读作一片糊）。
        // 全窗底层本来就该是**磨砂背板**，玻璃只留给真正「浮起来」的控件。
        //
        // 参数取 `.sidebar` + `.behindWindow` + `.active`：这正是 Finder / Gemini 侧栏
        // 那层质感 —— 桌面壁纸被揉成柔和色块而不是被镜像，前景卡片才有得可浮。
        // 外观不锁死（`appearance` 跟随 `NSApp.appearance`，`.system` 时为 nil 自动跟系统）。
        //
        // 修复 Bug 1：磨砂视图不直接作为 contentView（会拦截鼠标事件），
        // 改用普通容器 NSView 包裹磨砂背景 + mainContainer 作为并列子视图。
        let containerView = NSView()
        containerView.translatesAutoresizingMaskIntoConstraints = false

        let windowBackdrop = NSVisualEffectView()
        windowBackdrop.material = .sidebar
        windowBackdrop.blendingMode = .behindWindow
        windowBackdrop.state = .active
        windowBackdrop.appearance = NSApp.appearance
        windowBackdrop.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(windowBackdrop)
        NSLayoutConstraint.activate([
            windowBackdrop.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            windowBackdrop.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            windowBackdrop.topAnchor.constraint(equalTo: containerView.topAnchor),
            windowBackdrop.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
        windowBackdropView = windowBackdrop

        // 确认稿 ff-glass-scope：侧栏/顶栏透明，需要一层带色渐变作玻璃底；
        // 列表卡片仍为不透明白底。
        let canvas = FFWindowCanvasGradientView(frame: .zero)
        containerView.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: containerView.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        // mainContainer 作为玻璃背景的兄弟视图（在上方），确保鼠标事件直达
        containerView.addSubview(mainContainer)
        mainContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mainContainer.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            mainContainer.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            mainContainer.topAnchor.constraint(equalTo: containerView.topAnchor),
            mainContainer.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
        mainContainerView = mainContainer

        let badge = FFDividerBadgeLabel(frame: .zero)
        badge.isEditable = false
        badge.isSelectable = false
        badge.isBordered = false
        badge.drawsBackground = true
        badge.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.94)
        badge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badge.alignment = .center
        badge.textColor = .labelColor
        badge.wantsLayer = true
        badge.layer?.ff_applyContinuousCorner(6)
        badge.layer?.masksToBounds = true
        badge.isHidden = true
        mainContainer.addSubview(badge)
        dividerWidthBadge = badge

        // 2026-10-18 #4：设备不再以浮动卡片形式挂在这里，改由 SidebarView 的「位置」分区承担
        // （访达同构：个人收藏 / 位置 / 标签 三区）。原有 devicePanel 相关属性与构建代码已删除。

        // 2026-10-19 #9：工具浮动面板已移除——查重 / 批量重命名 / AI 工具改由
        // 程序名称旁的「发现功能」药丸弹出，不再常驻一块会挡住侧栏底部的卡片。

        // 2026-10-18 #4：卷挂载/卸载监听改由 SidebarView 统一处理（它已监听并刷新「位置」分区）

        // 2026-10-19 #10：侧栏隐藏后左上角留一个开关（不展开侧栏，只负责唤回）。
        // 覆盖在内容区之上，除按钮本身外不吃鼠标事件。
        let revealHost = FFSidebarRevealHost()
        revealHost.isHidden = true
        revealHost.button.target = self
        revealHost.button.action = #selector(ffToggleSidebar(_:))
        mainContainer.addSubview(revealHost)
        NSLayoutConstraint.activate([
            revealHost.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            revealHost.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            revealHost.topAnchor.constraint(equalTo: mainContainer.topAnchor),
            revealHost.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor),
        ])
        sidebarRevealHost = revealHost

        // 2026-10-20 #3：标签条是浮层，需要跟着分栏逐帧对齐
        noteTokens.append(ffObserveSelector(NSWindow.didResizeNotification, selector: #selector(handleWindowLayout), object: window))
        noteTokens.append(ffObserveSelector(NSWindow.didEndLiveResizeNotification, selector: #selector(handleWindowLayout), object: window))

        window.contentView = containerView
        // 2026-10-20 #5：窗口圆角改超椭圆 12（与面板同一套曲线；系统圆角是圆形弧，无 API 可改）
        // FF_SKIP_WINDOW_SHAPE=1 可关掉遮罩做对照排查
        if ProcessInfo.processInfo.environment["FF_SKIP_WINDOW_SHAPE"] != "1" {
            FFWindowShape.install(on: window)
        }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            noteTokens.append(ffObserveSelector(name, selector: #selector(handleWindowShapeChange), object: window))
        }

        // 2026-10-20 #1：窗口级面板拖拽控制器。
        // 窗口顶部 28pt 是系统标题栏的拖动区，会先于内容视图吃掉 mouseDown；
        // 这里在事件分发之前接管工具栏/标签条空白，把「拖面板」和「拖窗口」彻底分开。
        // 2026-10-21 Phase 3：侧栏宽度只由侧栏缝写；面板宽度只由中缝写。
        mainSplitView.onResizeDragEnded = { [weak self] in
            self?.saveSidebarWidthOnly()
        }
        paneSplitView.onResizeDragEnded = { [weak self] in
            self?.savePaneWidthAndRatio()
        }
        paneSplitView.onDoubleClickDivider = { [weak self] in
            self?.savePaneWidthAndRatio()
        }
        for split in [mainSplitView, paneSplitView] {
            split?.onWidthBadgeChanged = { [weak self, weak split] text, rect in
                self?.updateDividerWidthBadge(text: text, rect: rect, in: split)
            }
        }

        FFPaneDragController.shared.register(owner: self, window: window)

        // 窗口外观跟随 ThemeManager 设置（不强制 nil，否则夜间模式无法生效）
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.window?.appearance = NSApp.appearance
            self.mainContainerView?.appearance = NSApp.appearance
        }

        // 任务 F7: 监听主题变更，刷新所有 FileListView 的 appearance（v0.6.5）
        // 任务 F10-9: 同时刷新所有 FileGridView 的 appearance（F7 遗漏修复，v0.6.6）
        // 任务 F11-1: 同时刷新操作区/设备栏实体背景色（v0.6.7）
        // onModeChanged 是单回调，需保留前一个回调链，避免覆盖 AppearanceSettingsView 等已注册的监听
        // FileListView / FileGridView 是 NSView（非 ViewController），无 viewDidLayout，故调用 refreshAppearance()
        let previousCallback = ThemeManager.shared.onModeChanged
        ThemeManager.shared.onModeChanged = { [weak self] mode in
            previousCallback?(mode)
            // 本轮真缺陷（Q01 取证实测）：旧实现在 async 块**里面**读 `NSApp.appearance`。
            // 回调发出到 async 执行之间若又切了一次主题（脚本连切浅→深、或用户快速点两下），
            // async 跑到时读到的已是**后一次**外观，于是这一次的卡片被钉成后一次的深浅色 ——
            // 真机形态是「窗口浅色、工具卡正文一整块深色」（实测浅色截图平均亮度 0.41，
            // 正常应为 0.95）。外观必须在**收到通知的此刻**快照下来，再带进 async。
            let targetAppearance = NSApp.appearance
            DispatchQueue.main.async {
                // Plan 10A · T2：窗口磨砂背板的外观必须跟着主题走。
                // 背板建窗时快照的是那一刻的 `NSApp.appearance`；不在这里点名重设，
                // `.system` ↔ 显式深/浅切换后它会把旧外观的磨砂色一直留在窗口底，
                // 于是画布色罩（已按新外观重算）与背板（旧外观）叠出一层脏色。
                self?.windowBackdropView?.appearance = targetAppearance
                // P9：卡片栈不保证收到 viewDidChangeEffectiveAppearance（真机实测 0 回调），
                // 主题切换必须点名刷新，否则卡头停在浅色白带、下面列表却是深色。
                self?.cardDeck.refreshAppearance(in: targetAppearance)
                // 总览浮层已换 SwiftUI（M8）：材质与文字色由系统按外观自动解析，
                // 不再需要手动重刷死值；宿主本身透明，无需点名刷新。
                self?.leftFileListView?.refreshAppearance()
                self?.rightFileListView?.refreshAppearance()
                self?.leftFileGridView?.refreshAppearance()
                self?.rightFileGridView?.refreshAppearance()
                self?.globalTopBar?.setThemeIcon(for: mode)
                self?.globalTopBar?.refreshAppearance()
                // 侧栏同理：needsDisplay 只标记侧栏容器自身，行内标签/图标是子视图，
                // 不整树标脏就停在旧外观画出的像素上（真机 2026-11-25 深色侧栏文字消失）。
                self?.sidebarView.ffRefreshAppearanceRecursively()
                self?.leftDetailsBar?.refreshThemeColors()
                self?.rightDetailsBar?.refreshThemeColors()
                // 任务 F11-1: 刷新操作区容器与设备栏浮层的实体背景色（日间/夜间切换）
                self?.refreshOperationAreaBackgrounds()
            }
        }

        // 鼠标按下 → 激活点击所在的操作面板（活动面板描边的数据源）。
        // 不能依赖各视图的选中回调：NSTableView/NSCollectionView 只有「选中变化」
        // 才触发 onActivatePane，点击空白区/已选中行/工具栏/详情栏都不会触发，
        // 描边就停在旧面板上。改为在事件分发前按命中视图的归属判定面板。
        // activatePane 内的焦点同步对文本编辑有保护（field editor 不抢焦点），
        // 点搜索框/重命名框不会被夺走焦点。
        mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self,
                  let win = event.window, win === self.window,
                  let content = win.contentView,
                  let hit = content.hitTest(event.locationInWindow) else { return event }
            // N03：按槽位激活，第三栏的点击才能正确抢焦点（paneSideForHitView 会把 2 压成 .right）。
            if let slot = self.paneSlotForHitView(hit), slot != self.activePaneSlot {
                self.activatePane(slot: slot)
            }
            return event
        }
        FFDebug.log("NSEvent monitor installed: \(mouseEventMonitor != nil)")

        // 全局键盘拦截（根治空格/Enter/Del 不触发的架构问题）：
        // 键盘事件先经 firstResponder 的 keyDown/interpretKeyEvents 分发，NSTableView/
        // NSCollectionView 会消耗空格/Enter/Del 导致 FileListView/FileGridView 的 keyDown
        // 收不到（多次修复无效的根因）。用 local monitor 在事件分发前统一拦截：
        // 仅当按键命中面板级快捷键（QuickLook/重命名/删除，经 ShortcutCenter 读设置）
        // 且焦点在文件面板且非文本编辑中时拦截。
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let window = self.window, window.isKeyWindow else { return event }
            // 文本编辑中不拦截（搜索框输入空格/重命名框 Del 删字符/Enter 提交等）：
            // 关键：NSTextField 编辑时 firstResponder 是其内部 field editor（NSTextView），
            // 只判断 NSTextField 会漏掉编辑中的情况 → Del 被误拦成删除文件（用户反馈的 bug）。
            let fr = window.firstResponder
            if fr is NSTextView { return event }  // field editor / 任何文本视图编辑中
            if let tf = fr as? NSTextField, tf.isEditable { return event }
            // Q03（2026-12-03 用户裁定·搜索重构）：⌘F / ⌘⇧F 就地分派。
            // 必须早于菜单键等价处理 —— 否则旧的居中模态搜索面板会先被菜单弹出来。
            // 目录卡聚焦 → 底坞主胶囊原地变过滤条；其余情况 → 顶栏原地展开胶囊。
            // 文本编辑卡的 ⌘F 已在上面 `fr is NSTextView` 分支放行，走编辑器自己的响应链。
            let commandF = ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutSearch, event: event)
            let commandShiftF = event.keyCode == 3
                && event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .shift]
            if commandShiftF {
                self.expandTopBarSearch()
                return nil
            }
            if commandF {
                if self.focusFolderCardFilterIfPossible() { return nil }
                self.expandTopBarSearch()
                return nil
            }
            // N04 Stage 5：拖拽进行中按 Esc → 强制安全回滚（卡片弹回原槽、Ghost 收起、
            // 拆窗徽标隐藏、光栅化关闭）。拖拽期间没有任何视图持有 firstResponder 焦点，
            // 只能在这个窗口级监视器里接。
            if event.keyCode == 53, self.cardDeck.draggingCardID != nil {
                self.cardDeck.cancelDrag()
                return nil
            }
            // J03：预览卡片已打开时，空格 / Esc 就地关闭并把焦点还给源文件夹列表。
            // 必须放在 isPaneKey 判断之前 —— 焦点落在预览卡片（非文件面板）时，
            // 下面的 filePaneView(for:) 会返回 nil 而整条放行，空格就永远关不掉预览。
            if self.handlePreviewDismissKey(event) { return nil }
            // M02：预览卡片打开时接管方向键（←→ 换图、↑↓ 换源列表选中）。
            // 同样必须在 isPaneKey 判断之前 —— 焦点落在预览卡片上时
            // filePaneView(for:) 返回 nil，方向键会整条放行给响应链。
            if self.handlePreviewNavigationKey(event) { return nil }
            // Wave2 P0-3：拦截键经 ShortcutCenter 读取设置（默认 空格/Return/Del，行为不变；
            // 用户改键后新键立即生效、旧键不再拦截）
            let isPaneKey = ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutQuicklook, event: event)
                || ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutRename, event: event)
                || ShortcutCenter.eventMatches(FFUserDefaultsKeys.shortcutDelete, event: event)
            guard isPaneKey else { return event }
            // 焦点必须位于文件面板——按 firstResponder 归属的 FileListView/FileGridView
            // 分派（不依赖 activePane：点击网格时 activePane 可能未更新，导致分派到错误面板）
            guard let frView = window.firstResponder as? NSView,
                  let paneView = self.filePaneView(for: frView) else { return event }
            if let listView = paneView as? FileListView {
                if listView.handlePaneKey(event) { return nil }
            } else if let gridView = paneView as? FileGridView {
                if gridView.handlePaneKey(event) { return nil }
            }
            return event
        }
        FFDebug.log("KeyEvent monitor installed: \(keyEventMonitor != nil)")

        // Holding priorities
        // 2026-10-18 三次修订：侧栏改为「保住宽度」，操作区吸收窗口缩放。
        // 原先是侧栏 .defaultLow，缩窗（含单窗模式按被收起侧宽度收窄）时 NSSplitView
        // 先把侧栏压到最小 160 再动操作区，而 splitViewDidResizeSubviews 又会把 160
        // 写进 sidebar_width —— 单窗切一次，侧栏宽度就被永久压窄。

        mainSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        mainSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        paneSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        paneSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        mainSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        mainSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        paneSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        paneSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        updateActivePaneVisual()

        // 注入 UndoManager 到各 PaneViewModel
        leftPaneViewModel.undoManager = undoManager
        rightPaneViewModel.undoManager = undoManager

        // Wave1 P0-2：注入底部任务进度条与展开/收起钩子（「用所选项目新建文件夹」
        // 等批量移动操作接直连进度，参考粘贴路径）
        leftPaneViewModel.taskProgressBar = taskProgressBar
        rightPaneViewModel.taskProgressBar = taskProgressBar
        wireBatchMoveProgressHooks()

        // I1: 注入对侧 ViewModel
        leftFileListView.counterpartViewModel = rightPaneViewModel
        rightFileListView.counterpartViewModel = leftPaneViewModel
        leftFileGridView.counterpartViewModel = rightPaneViewModel
        rightFileGridView.counterpartViewModel = leftPaneViewModel

        // Wave2 P0-1：构建窗口级 keyViewLoop（左右面板控件 + 文件视图首尾相接成环），
        // Tab/⇧Tab 沿环流转；初始键盘焦点落在左面板列表（键盘优先工作流起点）
        buildKeyViewLoops()
        window.initialFirstResponder = leftFileListView.keyFocusTarget

        // 初始 divider 位置已在 init 的 applyInitialSplitPositions() 中完成。

        // #7：两侧面板就绪后建立初始标签
        installTabStrips()
        updateDockVisibility()
        applyDockCompactMode()

        taskCoordinator.start()
    }

    /// 为操作区创建包裹视图（卡片四周留白 + 活动面板发光层）。
    ///
    /// 2026-10-18 三次修订：发光必须出现在「操作区边缘」，而不是画在操作区内部。
    /// 因此发光视图挂在包裹视图里、位于卡片**下层**，尺寸铺满包裹视图；卡片四周内缩
    /// `FFActivePaneBorderView.edgeOutset`（8pt）——发光以卡片边界为中心线绘制，
    /// 内半圈被卡片不透明背景盖住，外半圈留在 8pt 留白里向外发散。
    /// 留白同时是发光的外扩空间：最外层描边 13pt（外扩 6.5pt）不会被包裹视图裁掉。
    /// 两个卡片之间经 split divider 分隔，视觉上呈现为左右两张独立圆角卡片。
    private func makeCardWrapper(for content: NSView, side: PaneSide, slotIndex: Int? = nil) -> NSView {
        let wrapper = FFCardWrapperView()
        wrapper.wantsLayer = true
        wrapper.layer?.backgroundColor = NSColor.clear.cgColor
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        // 2026-10-20 #3：卡片留白的拖动由窗口级控制器按决策表接管，
        // 这里不再挂回调（否则两套窗口拖动机制并存）。

        let glow = FFActivePaneBorderView()
        glow.translatesAutoresizingMaskIntoConstraints = false
        glow.isHidden = true
        wrapper.addSubview(glow)

        content.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(content)   // 后加入 → 盖住发光的向内半圈

        // 2026-10-21 C2：标签条已提升到窗口级全局顶栏；卡片顶边直接焊到顶栏底边，
        // 根部内凹由顶栏标签条背板绘制，wrapper 不再承担标题带。
        NSLayoutConstraint.activate([
            glow.topAnchor.constraint(equalTo: wrapper.topAnchor),
            glow.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
            glow.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            glow.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),

            content.topAnchor.constraint(equalTo: wrapper.topAnchor),
            content.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: FFActivePaneBorderView.edgeOutset),
            content.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -FFActivePaneBorderView.edgeOutset),
            content.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -FFActivePaneBorderView.edgeOutset),
        ])
        if let strip = side == .left ? leftTabStrip : rightTabStrip {
            strip.onActiveTabFrameChanged = { [weak self] in
                self?.syncGlowTabRects()
            }
        }

        // N03：槽位 2 的包裹视图不参与 paneSplitView，也不接管左右焦点描边
        // （卡片流接管期焦点由 FFWorkspaceCardView 的 1pt 强调描边表达）。
        switch slotIndex ?? (side == .left ? 0 : 1) {
        case 0: leftActiveBorder = glow
        case 1: rightActiveBorder = glow
        default: break
        }
        return wrapper
    }

    /// 创建面板容器（工具栏 + 文件列表/网格 + DetailsBar）
    /// v0.6.9: 超椭圆圆角 16pt + 实体背景（1px 边框已按 Wave4 Task 6 删除）
    /// N03：`slotIndex` 是槽位真源（0 左 / 1 右 / 2 第三栏）。
    /// 第三栏沿用 `.right` 的行为分支（工具栏 / 面包屑 / 拖放语义一致），
    /// 只在视图标识符与「保存引用」落点上区分，避免把 PaneSide 改成三值。
    private func createPaneContainer(side: PaneSide, slotIndex: Int = 0) -> NSView {
        FFDebug.log("createPaneContainer: side=\(side) slot=\(slotIndex)")
        let paneIdentifier = slotIndex == 2 ? "third" : (side == .left ? "left" : "right")
        let container = FFContinuousCornerView()
        container.continuousCornerRadius = FFVisualTokens.Radius.panel
        // 2026-10-20 #1：面板卡片不再拖动窗口——窗口拖动只保留侧栏与卡片外留白。
        // 不改这一条的话，按住操作面板一拖，动的就是整个窗口。
        container.allowsWindowDrag = false
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        // 操作区实体背景走 FFDesign 令牌（T01 起该令牌是动态 provider）。
        // 写 layer 必须按当前外观解析成 CGColor——直接 .cgColor 拿到的是赋值当刻的死值。
        container.layer?.backgroundColor = ffLayerColor(operationAreaBackgroundColor(),
                                                          in: container.effectiveAppearance)
        // Wave4 Task 6（审计 §3 装饰降噪）：删除 v0.6.9 的 1px 边框——卡片已有
        // 8pt 边距 + 阴影 + 圆角分层，边框叠用显多余

        // 2026-10-18 三次修订：活动面板发光层已上移到包裹视图（见 makeCardWrapper），
        // 挂在容器内部会被 masksToBounds 裁掉外半圈，只能得到「操作区里面的描边」。

        // 任务 F3: 双行工具栏布局（v0.6.5）
        // Row1（32pt）= 后退/前进/上一级/刷新 + BreadcrumbBar（紧贴刷新）
        // Row2（32pt）= 搜索/排序/分组/视图/工具
        // PaneToolbar 总高 72pt

        // 工具栏（内含双行 + BreadcrumbBar）
        let toolbar = PaneToolbar()
        toolbar.delegate = self
        toolbar.side = side
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        // C1-v2（L0 §5.14）：26pt 行彻底移除、不可回滚。PaneToolbar 恒 0 高隐藏，
        // 只保留 Row1 导航 + 面包屑；列表锚 toolbar.bottom 等价于直接顶到 hero 下方。

        // 面包屑导航栏（嵌入 PaneToolbar Row1）
        let breadcrumbBar = BreadcrumbBar()
        breadcrumbBar.delegate = self
        breadcrumbBar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.setBreadcrumbBar(breadcrumbBar)

        // 文件列表
        let listView = FileListView()
        listView.identifier = NSUserInterfaceItemIdentifier(paneIdentifier)
        listView.panelSide = side
        listView.translatesAutoresizingMaskIntoConstraints = false
        // N06（2026-12-02）：容器内部一律捕获 slotIndex，不再捕获 side。
        // 槽位 2 的 side 也是 .right，捕获 side 会让第三张卡的点击 / 选中 / 焦点
        // 全部落到右栏（表现为「点第三张卡，第二张卡跳目录」）。
        let slot = slotIndex
        listView.onDoubleClick = { [weak self] entry in
            self?.handleDoubleClick(entry, slot: slot)
        }
        listView.onSelectionChanged = { [weak self] files in
            self?.handleSelectionChanged(slot: slot, files: files)
        }
        listView.onActivatePane = { [weak self] in
            self?.activatePane(slot: slot)
        }

        // 网格视图（初始隐藏）
        let gridView = FileGridView()
        gridView.identifier = NSUserInterfaceItemIdentifier(paneIdentifier)
        gridView.panelSide = side
        gridView.translatesAutoresizingMaskIntoConstraints = false
        gridView.isHidden = true
        gridView.onDoubleClick = { [weak self] entry in
            self?.handleDoubleClick(entry, slot: slot)
        }
        gridView.onSelectionChanged = { [weak self] files in
            self?.handleSelectionChanged(slot: slot, files: files)
        }
        gridView.onActivatePane = { [weak self] in
            self?.activatePane(slot: slot)
        }

        // DetailsBar（每面板一个，可展开/收起）
        // v0.6.9: 详情栏改为液态玻璃浮层，覆盖在文件列表上方（不再占据容器底部空间）
        let detailsBar = ExpandableDetailsBar()
        detailsBar.translatesAutoresizingMaskIntoConstraints = false
        detailsBar.metadataProvider = FFMetadataService()
        // B2 底坞选中动作
        detailsBar.onDockOpen = { [weak self] in self?.dockOpen(slot: slot) }
        detailsBar.onDockCopy = { [weak self] in self?.dockCopy(slot: slot) }
        detailsBar.onDockMove = { [weak self] in self?.dockMove(slot: slot) }
        detailsBar.onDockMore = { [weak self, weak detailsBar] in
            guard let self, let detailsBar else { return }
            self.dockMore(slot: slot, anchor: detailsBar)
        }
        // v0.8.1 Task 2.1：40pt 药丸右侧主操作圆钮 = 复制到另一栏（HTML .circle-btn.sm.primary）。
        detailsBar.onDockCopyToOther = { [weak self] in
            guard let self else { return }
            self.activatePane(slot: slot)
            self.menuCopyToOther(nil)
        }

        // F05 真缺陷修复：245pt 展开大卡顶部的剪切 / 粘贴 / 移动到三枚圆钮
        // 此前在 performInspectorAction 里是空 break（点了毫无反应）。
        // 这里接到既有菜单动作（同一条文件操作 + 撤销路径），不新造 IO。
        detailsBar.onInspectorCut = { [weak self] in
            guard let self else { return }
            self.activatePane(slot: slot)
            self.menuCut(nil)
        }
        detailsBar.onInspectorPaste = { [weak self] in
            guard let self else { return }
            self.activatePane(slot: slot)
            self.menuPaste(nil)
        }
        // L04（Plan 09 · M2）：展开卡缩略图单击 → 在当前焦点卡**正后方**插一张预览卡并聚焦。
        // 走与空格预览完全相同的链路（FFPreviewToolPage 独立实例 + pendingFiles），
        // 区别只是「插在焦点卡后面」而不是工具卡默认落点，用户点完立刻在右边看到结果。
        detailsBar.onOpenPreviewCard = { [weak self] paths, index in
            guard let self, !paths.isEmpty else { return }
            self.openPreviewCard(for: paths, startingAt: index)
        }
        detailsBar.onInspectorMoveTo = { [weak self] in
            guard let self else { return }
            self.activatePane(slot: slot)
            self.menuMoveToOther(nil)
        }
        // N06（2026-12-02）：带上目标路径的移动出口。
        // 旧实现把 targetPath 整个丢掉、退化成「移动到对侧面板」，于是底坞气泡里
        // 选第三张卡也只会挪到右栏。现在直接把目标路径交给同一条
        // performCrossPaneOperation 链（冲突预检 / 进度 / 撤销一行未动），
        // 源槽位用 slot 而不是 side，第三栏才不会自己挪给自己。
        detailsBar.onInspectorMoveToTarget = { [weak self] targetPath in
            guard let self else { return }
            self.performCrossPaneOperation(side: slot == 0 ? "left" : "right",
                                           isMove: true,
                                           destPath: targetPath,
                                           sourceSlot: slot)
        }
        detailsBar.onInspectorChooseFolder = { [weak self] in
            guard let self else { return }
            self.chooseDestinationFolderAndMove(sourceSlot: slot)
        }
        // N01：态 3「显示简介」→ 独立 FileInfoWindow（与菜单「显示简介」同一出口）。
        // 取当前选中项的第一条；空选直接忽略，不弹空窗。
        detailsBar.onInspectorShowInfo = { [weak self] in
            guard let self else { return }
            self.activatePane(slot: slot)
            guard let path = self.viewModel(slot: slot).state.selectedFiles.first?.path else { return }
            self.showFileInfo(forPath: path)
        }

        // G02（2026-11-29）：统一底坞的两条新出口。
        // ① 态 1 小药丸点击 → 这一侧成为焦点卡（与点击卡片空白同一出口）。
        detailsBar.onRequestFocus = { [weak self] in
            self?.activatePane(slot: slot)
        }
        // ② ✦ 圆钮右键 → Kill Switch（与菜单「AI ▸ 本地 AI 开关」同一出口）。
        detailsBar.onKillSwitchRequested = { [weak self] in
            self?.menuToggleLocalAIKillSwitch(nil)
        }

        // v0.8.1 Task 2.2：底坞距底约束（终端抽屉开关时 −8 ↔ −144）。
        let detailsBarBottomConstraint = detailsBar.bottomAnchor.constraint(
            equalTo: container.bottomAnchor,
            constant: -FFDockLayoutContract.dockBottomOffset(terminalOpen: isTerminalOpen(slot: slotIndex)))

        // 2026-10-21 C2：标签条提升到窗口级全局顶栏，由 setupUI 统一创建。

        // B1：底坞/详情栏的玻璃容器（相邻玻璃合并；侧栏/顶栏随 B2 主窗口收口）。
        let glassShell = FFGlassShell()
        container.addSubview(glassShell.view)
        // 详情栏不能放进 GlassEffectContainer：容器会把自身玻璃面合成到内容之上，
        // 展开卡片只显示空白底。详情栏放到容器之上的穿透宿主；工具圆钮仍在容器内合并。
        let dockDetailsHost = FFDockDetailsHostView()
        dockDetailsHost.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(dockDetailsHost)
        NSLayoutConstraint.activate([
            glassShell.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glassShell.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glassShell.view.topAnchor.constraint(equalTo: container.topAnchor),
            glassShell.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            dockDetailsHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            dockDetailsHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            dockDetailsHost.topAnchor.constraint(equalTo: container.topAnchor),
            dockDetailsHost.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        // B2：滚动驱动标题区收起/恢复。
        listView.onVerticalScrollOffset = { [weak self] offset in
            self?.updateTitleScroll(slot: slot, offset: offset)
        }
        gridView.onVerticalScrollOffset = { [weak self] offset in
            self?.updateTitleScroll(slot: slot, offset: offset)
        }
        // E00：卡头方向状态机需要最大偏移才能区分「向上回看」与「到底橡皮筋回弹」。
        listView.onVerticalScrollMetrics = { [weak self] offset, maxOffset in
            self?.updateTitleScroll(slot: slot, offset: offset, maxOffset: maxOffset)
        }
        gridView.onVerticalScrollMetrics = { [weak self] offset, maxOffset in
            self?.updateTitleScroll(slot: slot, offset: offset, maxOffset: maxOffset)
        }

        // 内容裁切层：外层 SquircleView 保留背景与微光阴影，内层裁切工具栏/列表，
        // 让四个顶角都露出卡片的 12pt 连续曲率，而不是被整幅工具栏背景盖成直角。
        let contentClip = FFPaneContentClipView(cornerRadius: FFVisualTokens.Radius.panel)
        contentClip.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(contentClip)
        // B2 fix: 玻璃壳（详情栏/工具簇）必须在内容裁切层之上，否则展开卡片会被文件列表盖住。
        container.addSubview(glassShell.view, positioned: .above, relativeTo: contentClip)
        // 详情栏宿主同样要在内容裁切层之上，否则整张卡片被列表盖住（不是空白，是不可见）。
        container.addSubview(dockDetailsHost, positioned: .above, relativeTo: glassShell.view)

        // B2 标题区（每栏独立）：单栏大标题 + 计数；搜索在 26pt 工具栏中提供。
        let titleHeader = FFPaneTitleHeaderView()
        contentClip.addSubview(titleHeader)
        let headerHeight = titleHeader.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            titleHeader.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor),
            titleHeader.trailingAnchor.constraint(equalTo: contentClip.trailingAnchor),
            titleHeader.topAnchor.constraint(equalTo: contentClip.topAnchor),
            headerHeight,
        ])

        // 添加到裁切层
        contentClip.addSubview(toolbar)
        contentClip.addSubview(listView)
        contentClip.addSubview(gridView)
        // v0.6.9: detailsBar 最后添加到容器（视觉最上层），作为浮层覆盖；不参与卡片裁切
        dockDetailsHost.addSubview(detailsBar)
        // 2026-10-21：统一状态栏上线；常驻详情浮层退役（Task 5 改 ⌘I 按需浮层）。
        detailsBar.isHidden = false

        NSLayoutConstraint.activate([
            // 裁切层填满卡片；圆角由 FFPaneContentClipView 负责
            contentClip.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentClip.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentClip.topAnchor.constraint(equalTo: container.topAnchor),
            contentClip.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            // 2026-10-20 #3：标签条已浮到窗口顶，工具栏直接顶到裁切层顶部
            toolbar.topAnchor.constraint(equalTo: titleHeader.bottomAnchor),
            toolbar.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: contentClip.trailingAnchor),

            // v0.6.9: 文件列表底部锚定裁切层底部（不再锚定 detailsBar.topAnchor）
            // 文件列表始终占满操作区全高，详情栏以浮层形式覆盖在上方
            listView.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            listView.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor),
            listView.trailingAnchor.constraint(equalTo: contentClip.trailingAnchor),
            listView.bottomAnchor.constraint(equalTo: contentClip.bottomAnchor),

            gridView.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            gridView.leadingAnchor.constraint(equalTo: contentClip.leadingAnchor),
            gridView.trailingAnchor.constraint(equalTo: contentClip.trailingAnchor),
            gridView.bottomAnchor.constraint(equalTo: contentClip.bottomAnchor),

            // v0.6.9: 详情栏浮层定位——底部留 8pt。
            // 2026-10-24：右侧让位（8 + 54 工具圆钮 + 8）与展开时铺满由工具协调器统一管理。
            detailsBar.leadingAnchor.constraint(equalTo: dockDetailsHost.leadingAnchor, constant: 8),
            // 底坞距底：v0.8.1 Task 2.2 起由 FFDockLayoutContract.dockBottomOffset 决定
            // （终端关闭 8pt / 抽屉打开 144pt），约束存起来供 setDockTerminalOpen 切换。
            detailsBarBottomConstraint,
            // 高度由 ExpandableDetailsBar 内部 heightConstraint 控制
        ])

        // V0.8.0：详情栏浮层高度 → 列表/网格底部留白同步。
        // 详情栏是浮层（v0.6.9 决策），会盖住列表最后一行；列表按浮层高度在滚动内容
        // 底部预留空白，滚到底时最后一行完整露出。收起/展开/拖拽调高都会触发。
        // v0.8.1 Task 2.2：避让高度与终端抽屉维度都由 `FFDockLayoutContract` 唯一出口给出，
        // 列表/网格不再各自补 +8；终端状态存在控制器上，两侧面板共用一份。
        detailsBar.onHeightChanged = { [weak self, weak listView, weak gridView] height in
            let terminalOpen = self?.isTerminalOpen(slot: slot) ?? false
            listView?.applyDockBottomAvoidance(barHeight: height, terminalOpen: terminalOpen)
            gridView?.applyDockBottomAvoidance(barHeight: height, terminalOpen: terminalOpen)
        }
        // 初始同步：收起态 40pt → 48pt 避让。
        let initialTerminalOpen = isTerminalOpen(slot: slot)
        listView.applyDockBottomAvoidance(barHeight: detailsBar.currentHeight, terminalOpen: initialTerminalOpen)
        gridView.applyDockBottomAvoidance(barHeight: detailsBar.currentHeight, terminalOpen: initialTerminalOpen)

        // v0.7.4 项 3：详情栏名称行单击改名 → 调用对应侧 viewModel.renameFile
        let paneVM = viewModel(slot: slotIndex)
        detailsBar.onRename = { [weak paneVM] oldPath, newName in
            paneVM?.renameFile(oldPath, to: newName)
        }
        // v0.7.4 修订 2：详情栏标签变更 → 注册撤销
        detailsBar.onUndoableTagChange = { [weak paneVM] kind, tag, path in
            switch kind {
            case .add:
                paneVM?.registerUndoAddTag(tag: tag, path: path)
            case .remove:
                paneVM?.registerUndoRemoveTag(tag: tag, path: path)
            }
        }
        // E02（2026-11-27）：245pt 展开详情大卡的 7 色标签 / 删除 / 快速整理三条出口。
        // 全部复用既有写操作入口（与右键菜单同源），不新开路径。
        detailsBar.onAddTagRequest = { [weak paneVM] path, name in
            guard let paneVM, let tag = TagCatalog.shared.tags.first(where: { $0.name == name }) else { return }
            _ = TagBridge.shared.addTag(tag, path: path)
            paneVM.registerUndoAddTag(tag: tag, path: path)
        }
        detailsBar.onRemoveTagRequest = { [weak paneVM] path, name in
            guard let paneVM, let tag = TagCatalog.shared.tags.first(where: { $0.name == name }) else { return }
            _ = TagBridge.shared.removeTagByName(name, path: path)
            paneVM.registerUndoRemoveTag(tag: tag, path: path)
        }
        detailsBar.onDeleteRequest = { [weak self] in
            guard let self else { return }
            self.fileListView(slot: slot)?.actionsController.deleteSelected(nil)
        }
        detailsBar.onQuickOrganizeRule = { [weak self] action in
            guard let self else { return }
            let vm = self.viewModel(slot: slot)
            // 点药丸即退出 AI 条（与「命令词回车」同一收口），避免输入框还挂着焦点。
            detailsBar.closeAICommandBar()
            self.presentQuickOrganize(action: action, for: vm)
        }

        // B2：工具簇独立宿主，便于按焦点栏整体显隐。
        let toolsHost = NSView()
        toolsHost.translatesAutoresizingMaskIntoConstraints = false
        glassShell.content.addSubview(toolsHost)
        NSLayoutConstraint.activate([
            toolsHost.leadingAnchor.constraint(equalTo: glassShell.content.leadingAnchor),
            toolsHost.trailingAnchor.constraint(equalTo: glassShell.content.trailingAnchor),
            toolsHost.topAnchor.constraint(equalTo: glassShell.content.topAnchor),
            toolsHost.bottomAnchor.constraint(equalTo: glassShell.content.bottomAnchor),
        ])

        // 2026-10-24 工具模块：详情栏右侧圆钮 → 工具栏；执行/选中变化/活动面板变化自动回详情。
        let toolsModule = FFToolsModuleCoordinator(
            container: toolsHost,
            detailsBar: detailsBar,
            side: side,
            contextProvider: { [weak self] in self?.toolContext(slot: slot) }
        )
        // 2026-11-07 口径漂移清理：这个闭包只是「启用 R3 三态宽度」的存在性开关，
        // 返回值被 FFToolsBar.updateDockBarWidth() 有意忽略（真源已上提到
        // FFDockLayoutPolicy.preferredWidthR3(containerWidth:isExpanded:)）。
        // 这里不再计算 B2 固定几何 340/568/552，避免代码里并存两套宽度口径。
        toolsModule.dockBarWidthProvider = { _ in 0 }
        // G02（2026-11-29）：底坞自己持有 ✦ 圆钮，外挂 40pt 圆钮从一开始就不上屏。
        // 同时在 detailsBar 切态时重复收敛（尺寸变化 / 终端抽屉开合都会重排）。
        toolsModule.setLegacyOrbHidden(true)
        detailsBar.onLegacyToolOrbShouldHide = { [weak toolsModule] in
            toolsModule?.setLegacyOrbHidden(true)
        }
        // v0.8.1 Task 2.3：底坞 ✦ 圆钮 → AI 输入条；右键 → Kill Switch。
        toolsModule.onAICommandRequested = { [weak self] in
            guard let self else { return }
            self.menuAICommand(nil)
        }
        toolsModule.onKillSwitchRequested = { [weak self] in
            guard let self else { return }
            self.menuToggleLocalAIKillSwitch(nil)
        }
        toolsModule.install()
        toolsModule.updateDockBarWidth()
        toolsModule.setLocalAIEnabled(FFLocalAIKillSwitch.currentEnabled)

        // v0.8.1 Task 2.3：AI 条实时过滤出口 + 关条后焦点还给文件列表。
        detailsBar.paneSide = side
        detailsBar.onAIQueryChange = { [weak self] query in
            guard let self else { return }
            self.applySearchQuery(slot: slot, query: query)
        }
        detailsBar.onAIQuickOrganize = { [weak self] in
            guard let self else { return }
            self.menuBatchOrganize(nil)
        }
        // v0.8.1 Task 5.2：回车提交——先按「快捷整理」命令词解析（0 AI 调用），
        // 解析不出动作才当作搜索词实时过滤，绝不再拿自然语言去问大模型。
        detailsBar.onAISubmit = { [weak self, weak detailsBar] query in
            guard let self else { return }
            let vm = self.viewModel(slot: slot)
            if let action = FFQuickOrganizeRouter.action(forCommand: query) {
                // 命令词要按「整理指令」处理：先撤掉它引起的实时过滤，再关条弹出预览。
                self.applySearchQuery(slot: slot, query: "")
                detailsBar?.closeAICommandBar()
                self.presentQuickOrganize(action: action, for: vm)
            } else {
                self.applySearchQuery(slot: slot, query: query)
            }
        }
        detailsBar.onAICommandClosed = { [weak self] in
            guard let self else { return }
            if let target = self.fileListView(slot: slot)?.keyFocusTarget {
                self.window?.makeFirstResponder(target)
            }
        }
        // Q03：卡内 ⌘F 原地过滤 —— 三个出口都收在底坞原位，不弹居中浮层。
        // 过滤复用既有 applySearchQuery(slot:query:)：纯内存筛当前目录，零延迟。
        detailsBar.filterDirectoryName = (viewModel(slot: slot).currentPath as NSString?)?.lastPathComponent ?? ""
        detailsBar.onFilterQueryChange = { [weak self] query in
            guard let self else { return }
            self.applySearchQuery(slot: slot, query: query)
            // 命中数回灌给过滤条（「N 项」），让用户在原地就知道筛掉了多少。
            let count = self.viewModel(slot: slot).files.count
            detailsBar.dockModel.filterMatchCount = count
        }
        detailsBar.onFilterPromote = { [weak self] in
            guard let self else { return }
            let query = detailsBar.dockModel.filterText
            let path = self.viewModel(slot: slot).currentPath
            // 升格前先退出过滤态，否则新搜索卡挂上来时底坞还压在旧词上。
            detailsBar.closeFilterBar()
            _ = self.openSearchCard(query: query, scopePath: path)
        }
        detailsBar.onFilterDismissed = { [weak self] in
            guard let self else { return }
            self.applySearchQuery(slot: slot, query: "")
            if let target = self.fileListView(slot: slot)?.keyFocusTarget {
                self.window?.makeFirstResponder(target)
            }
        }

        // B1：内容宿主覆盖在文件 UI 之上，只在工具标签激活时显示并让文件 UI 让位。
        let contentHost = FFPaneContentHostView()
        container.addSubview(contentHost)
        NSLayoutConstraint.activate([
            contentHost.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            contentHost.topAnchor.constraint(equalTo: container.topAnchor),
            contentHost.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        contentHost.adoptFileViews([contentClip, detailsBar,
                                    toolsModule.button, toolsModule.closeButton,
                                    toolsModule.cluster, toolsModule.detailsCircle])

        // v0.8.1 Task 4.3：内置终端抽屉贴在卡片底部，默认收起。
        // 高度固定 136pt，底坞开合时由 setDockTerminalOpen 统一抬到 144pt。
        let terminalDrawer = FFTerminalDrawerView()
        terminalDrawer.translatesAutoresizingMaskIntoConstraints = false
        terminalDrawer.isHidden = true
        terminalDrawer.onRequestClose = { [weak self] in
            self?.setTerminalDrawerOpen(false, animated: true)
        }
        container.addSubview(terminalDrawer)
        NSLayoutConstraint.activate([
            terminalDrawer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            terminalDrawer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            terminalDrawer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            terminalDrawer.heightAnchor.constraint(
                equalToConstant: FFDockLayoutContract.terminalDrawerHeight),
        ])

        // 保存引用（N03：按槽位落点，槽位 2 写 thirdXxx 组）
        switch slotIndex {
        case 0:
            leftPaneToolbar = toolbar
            leftBreadcrumbBar = breadcrumbBar
            leftFileListView = listView
            leftFileGridView = gridView
            leftDetailsBar = detailsBar
            leftToolsModule = toolsModule
            leftContentHost = contentHost
            leftGlassShell = glassShell
            leftToolsHost = toolsHost
            leftTerminalDrawer = terminalDrawer
            leftTitleHeader = titleHeader
            leftTitleHeaderHeight = headerHeight
            leftDetailsBarBottomConstraint = detailsBarBottomConstraint
            wireHeroActions(titleHeader: titleHeader, toolbar: toolbar, side: .left, slot: 0)
        case 1:
            rightPaneToolbar = toolbar
            rightBreadcrumbBar = breadcrumbBar
            rightFileListView = listView
            rightFileGridView = gridView
            rightDetailsBar = detailsBar
            rightToolsModule = toolsModule
            rightContentHost = contentHost
            rightGlassShell = glassShell
            rightToolsHost = toolsHost
            rightTerminalDrawer = terminalDrawer
            rightTitleHeader = titleHeader
            rightTitleHeaderHeight = headerHeight
            rightDetailsBarBottomConstraint = detailsBarBottomConstraint
            wireHeroActions(titleHeader: titleHeader, toolbar: toolbar, side: .right, slot: 1)
        default:
            thirdPaneToolbar = toolbar
            thirdBreadcrumbBar = breadcrumbBar
            thirdFileListView = listView
            thirdFileGridView = gridView
            thirdDetailsBar = detailsBar
            thirdToolsModule = toolsModule
            thirdContentHost = contentHost
            thirdGlassShell = glassShell
            thirdToolsHost = toolsHost
            thirdTerminalDrawer = terminalDrawer
            thirdTitleHeader = titleHeader
            thirdTitleHeaderHeight = headerHeight
            thirdDetailsBarBottomConstraint = detailsBarBottomConstraint
            wireHeroActions(titleHeader: titleHeader, toolbar: toolbar, side: .right, slot: 2)
        }

        return container
    }

    var tagCountWorkItem: DispatchWorkItem?
    /// 代次：导航/切换面板期间旧统计可能晚于新统计返回，用它丢弃旧结果
    var tagCountGeneration = 0
    /// W01 兼容层：上次统计对应的廉价签名（只读派生，写请走 `tagCountSignaturesBySlot`）。
    var lastTagCountSignature: [PaneSide: String] {
        get { Dictionary(uniqueKeysWithValues: PaneSide.allCases.compactMap { side in
            tagCountSignaturesBySlot[side == .left ? 0 : 1].map { (side, $0) } }) }
        set { for (side, value) in newValue { tagCountSignaturesBySlot[side == .left ? 0 : 1] = value } }
    }

    // MARK-BRIDGE: deinit 来自原 MainWindowController.swift（SMB 状态段），deinit 不可放 extension
    // Wave3 Task 6: FSEvents 风暴合帧状态（主线程专用——.fileSystemDidChange 由
    // AppDelegate 主线程广播，本状态无需加锁）
    /// 待 flush 的变更路径集合（去重）
    var pendingChangedPaths: Set<String> = []
    /// 合帧定时器（首个事件起算 0.3s，窗口期间事件只入集合，到点一次性 flush）
    var fsChangeFlushWorkItem: DispatchWorkItem?
    /// 合帧窗口（秒）：单事件延迟 ≤0.3s 可接受（实现计划 Task 6 注明的取舍）
    static let fsChangeFlushInterval: Double = 0.3

    deinit {
        if let mouseEventMonitor {
            NSEvent.removeMonitor(mouseEventMonitor)
            self.mouseEventMonitor = nil
        }
        if let keyEventMonitor {
            NSEvent.removeMonitor(keyEventMonitor)
            self.keyEventMonitor = nil
        }
        FFPaneDragController.shared.unregister(owner: self)
        // Bug 6 修复：移除所有 NotificationCenter observer，防止悬空回调
        NotificationCenter.default.removeObserver(self)
        // 任务 F10-3: 移除卷挂载/卸载通知监听（迁移自 SidebarView deinit）
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        // Wave3 Task 6: 取消挂起的 FSEvents 合帧 flush
        fsChangeFlushWorkItem?.cancel()
        taskCoordinator.stop()
    }

}