import SwiftUI
import AppKit
import Combine

/// Wave 4B · W4B-2：**无箭角液态玻璃锚点浮层**（AppKit 桥）。
///
/// 替代 `NSPopover`。`NSPopover` 的问题是它**必然画一个硬三角箭角**：
/// 那个箭头必须与浮层拼成一体，一旦浮层圆角或锚点位置变化，接缝处就露一条硬边。
/// Plan 10D 定稿的口径是「用距离表达归属」——16pt 连续圆角 + 距控件 6pt（底坞 8pt），
/// 不画任何箭头。这在 `NSPopover` 上做不到（`.noArrow` 并不存在于 AppKit API）。
///
/// 实现：无边框透明 `NSPanel` 承载 SwiftUI 内容，锚点定位 + 视口防溢出翻转全部在几何层算。
/// 几何计算抽成纯函数 `FFGlassPopoverGeometry.origin(...)`，便于单测直接断言。
final class FFGlassPopoverPanel: NSPanel {

    /// 点击浮层外部时关闭。
    var onDismiss: (() -> Void)?

    /// 最近一次的锚点屏幕矩形（W5-0B.4：锚点移动 / 窗口缩放时据此重新定位）。
    var anchorRect: NSRect = .zero

    /// 01-R2：点在此屏幕矩形内时不自动关闭浮层（用于顶栏编辑态点击 `−` 收纳角标或拖拽排序）。
    var dismissExclusionRect: NSRect?

    /// **W6-0A.3**：阴影安全边（每边 30pt）。
    ///
    /// 无边框 `NSPanel` 会硬切超出自身的绘制内容 —— `.ffElevationShadow(.floating)`
    /// （ambient radius 16 + y 6）的高斯拖尾可达 ~28pt，18pt 仍会在底边切出硬矩形边。
    /// 扩到 30pt 让阴影自然衰减到完全透明，零硬边。
    static let shadowInset: CGFloat = 30

    /// **W6-0A.3**：面板已打开时同步刷新**外观**。
    ///
    /// 内容刷新走 `FFGlassPopoverContentBox`（`ObservableObject` 增量刷新）——
/// 门禁 14 明令禁止 hosting.rootView 赋值整树重灌（那会让浮层里每一帧都重建整棵视图树，
    /// 滚动位置、动画、输入焦点全部丢失）。
    func updateAppearance(_ appearance: NSAppearance?) {
        if let appearance { self.appearance = appearance }
    }

    /// 供内容盒驱动的增量刷新：只更新盒子，不碰 `rootView`。
    func applyContentBox(_ box: FFGlassPopoverContentBox) {
        box.apply()
    }

    /// 按新锚点重新定位（不重置内容、不重新安装监视器）。
    func refreshPosition(side: FFGlassPopoverAnchorSide,
                         gap: CGFloat,
                         constrainToBounds: NSRect? = nil,
                         alignBottomToAnchor: Bool = false) {
        let screen = NSScreen.screens.first { $0.frame.intersects(anchorRect) } ?? NSScreen.main
        let screenVisible = screen?.visibleFrame ?? .zero
        let visible: NSRect
        if let constrainToBounds {
            let intersected = screenVisible.intersection(constrainToBounds)
            visible = (!intersected.isNull && intersected.width > 40 && intersected.height > 40)
                ? intersected
                : constrainToBounds
        } else {
            visible = screenVisible
        }
        let glassSize = NSSize(width: max(1, frame.size.width - Self.shadowInset * 2),
                               height: max(1, frame.size.height - Self.shadowInset * 2))
        let glassOrigin = FFGlassPopoverGeometry.origin(anchor: anchorRect,
                                                        size: glassSize,
                                                        side: side,
                                                        gap: gap,
                                                        within: visible,
                                                        alignBottomToAnchor: alignBottomToAnchor)
        setFrameOrigin(NSPoint(x: glassOrigin.x - Self.shadowInset,
                               y: glassOrigin.y - Self.shadowInset))
    }

    /// 静默收起（不回调 `onDismiss`）。
    ///
    /// 用于「SwiftUI 侧主动把 `isPresented` 置 false」的场景：那条路径如果也回调，
    /// 会再写一次 `isPresented = false`，形成无意义的二次更新。
    func dismissWithoutCallback() {
        let saved = onDismiss
        onDismiss = nil
        dismiss()
        onDismiss = saved
    }
    private var hosting: NSHostingView<AnyView>?
    /// 本地事件监视（点击外部）。
    private var localMonitor: Any?
    /// 全局事件监视（点击其它应用时也收起）。
    private var globalMonitor: Any?

    /// 内容增量刷新盒（可选；传入时宿主根视图只包一层 `box.build`）。
    private var contentBox: FFGlassPopoverContentBox?
    private weak var attachedParentWindow: NSWindow?

    /// P0-6：弹层显示期间强持有内容控制器（NSViewController）。
    ///
    /// NSButton 的 target / NSControl 的 target 不强持有控制器，视图树也只持有 `controller.view`；
    /// 调用方把局部 controller 传进来后若无人强引用，controller 会在 `show` 返回时被 ARC 释放，
    /// 色块 / 复选框点击回调全部悬空失效。关闭（dismiss / close）时释放，不留泄漏。
    private var retainedContentController: AnyObject?

    /// 由调用方在 `show` 之前注入内容控制器；弹层关闭时自动释放。
    func retainContentController(_ controller: AnyObject?) {
        retainedContentController = controller
    }

    convenience init<Content: View>(content: Content, size: NSSize) {
        self.init(content: content, size: size, contentBox: nil)
    }

    init<Content: View>(content: Content,
                        size: NSSize,
                        contentBox: FFGlassPopoverContentBox?) {
        self.contentBox = contentBox
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // 阴影由 SwiftUI 侧 `.ffElevationShadow` 画（避免双份）
        level = .popUpMenu
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = false
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

        // **W4C-4 修复的漏包玻璃壳**：旧实现把调用方传入的裸内容直接塞进宿主，
        // `hasShadow = false`，于是 4 处调用点（标签色板 / 侧栏容量 / 标签选择器 /
        // 卡头插件收纳）的浮层**既没有 16pt 液态玻璃底壳、也没有投影** ——
        // 漂在画布上像一块裁剪过的截图。
        // 现在统一用 `FFGlassPopover` 包裹（16pt 连续圆角 + 原生玻璃 + 单源柔影）。
        // 有内容盒时，根视图只建**一次**并观察盒子：后续刷新由盒子推版本号驱动 SwiftUI
        // 做 diff（而不是 hosting.rootView 赋值整树重灌 —— 门禁 14 明令禁止）。
        let host: NSHostingView<AnyView>
        if let contentBox {
            let observer = FFGlassPopoverBoxObserver(box: contentBox)
            host = NSHostingView(rootView: AnyView(
                FFGlassPopoverObservedContent(observer: observer, box: contentBox)
            ))
        } else {
            let wrapped = FFGlassPopover(anchorSide: .below) { content }
            host = NSHostingView(rootView: AnyView(wrapped))
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.addSubview(host)
        // **W6-0A.3**：玻璃壳四边内缩 `shadowInset`，多出来的透明区域让
        // `.ffElevationShadow(.floating)` 的弥散投影完整铺开（之前被窗口硬切）。
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                          constant: FFGlassPopoverPanel.shadowInset),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                           constant: -FFGlassPopoverPanel.shadowInset),
            host.topAnchor.constraint(equalTo: container.topAnchor,
                                      constant: FFGlassPopoverPanel.shadowInset),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                         constant: -FFGlassPopoverPanel.shadowInset),
        ])
        contentView = container
        hosting = host
    }

    override var canBecomeKey: Bool { true }

    /// 是否正在显示（对齐 `NSPopover.isShown` 的既有调用点）。
    var isShown: Bool { isVisible }

    /// 在锚点旁弹出（自动防视口溢出翻转）。
    ///
    /// - Parameters:
    ///   - anchorRect: 触发控件的屏幕坐标矩形。
    ///   - side: 期望方位（不允许时会自动翻转）。
    ///   - gap: 与锚点的间隙（普通 6pt / 底坞 8pt）。
    func show(anchoredTo anchorRect: NSRect,
              side: FFGlassPopoverAnchorSide,
              gap: CGFloat,
              constrainToBounds: NSRect? = nil,
              alignBottomToAnchor: Bool = false) {
        self.anchorRect = anchorRect
        refreshPosition(side: side,
                        gap: gap,
                        constrainToBounds: constrainToBounds,
                        alignBottomToAnchor: alignBottomToAnchor)
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow,
           parent !== self, parent.isVisible, parent.isOnActiveSpace {
            parent.addChildWindow(self, ordered: .above)
            attachedParentWindow = parent
        }
        orderFrontRegardless()
        installDismissMonitors()
    }

    /// 收起并清理监视器。
    func dismiss() {
        removeDismissMonitors()
        if let parent = attachedParentWindow {
            parent.removeChildWindow(self)
            attachedParentWindow = nil
        }
        orderOut(nil)
        // P0-6：弹层已收起，释放内容控制器强引用；随后再通知外部。
        retainedContentController = nil
        onDismiss?()
    }

    /// P0-6：经 `close()` / `performClose(_:)` 收起时同样释放内容控制器，
    /// 避免控制器被已关闭的窗口长期强持有造成泄漏。
    override func close() {
        super.close()
        retainedContentController = nil
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    private func installDismissMonitors() {
        removeDismissMonitors()
        // **W5-0B.4**：本地监视器必须同时拦 `.keyDown` —— 否则按 Esc 关不掉浮层。
        //
        // 只拦鼠标时，`cancelOperation` 永远等不到事件（浮层不是 key window 时
        // 键盘事件根本不会走到它的 responder 链）。这里在事件分发前统一判 Esc。
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event }
                self.dismiss()
                return nil   // 吞掉 Esc，避免同时关掉下层的东西
            }
            let point = NSEvent.mouseLocation
            // 点在可见玻璃壳内 → 放行；点在外围 18pt 透明阴影边 → 关闭。
            let glassFrame = self.frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
            if glassFrame.contains(point) { return event }
            // **W6-0A.3**：点在**锚点**上必须「关闭 + 吞掉事件」。
            //
            // 旧实现关了浮层却放行事件，紧接着 `mouseUp` 触发锚点按钮的
            // `isPresented.toggle()` → 刚关又立刻弹开，用户永远点不关。
            // 返回 `nil` 把整条点击链（含随后的 mouseUp）都吃掉。
            if self.anchorRect.width > 1, self.anchorRect.contains(point) {
                self.dismiss()
                return nil
            }
            // 01-R2：如果点击落在排除区内（顶栏宿主），不自动关闭浮层。
            if let exclusion = self.dismissExclusionRect, exclusion.contains(point) {
                return event
            }
            self.dismiss()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] _ in
            self?.dismiss()
        }
    }

    private func removeDismissMonitors() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
    }

    deinit {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let parent = attachedParentWindow { parent.removeChildWindow(self) }
    }
}

/// 把既有 `NSView` 内容包进 SwiftUI（浮层迁移期复用原 AppKit 视图，不重写内容层）。
struct FFAppKitViewBox: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 浮层定位几何（**纯函数**，供单测直接断言）。
/// **W6-0A.3**：浮层内容盒 —— 用 `ObservableObject` 做**增量刷新**。
///
/// 为什么不重设 `rootView`：门禁 14 明令禁止整树重灌（会丢滚动位置、动画、输入焦点）。
/// 这个盒子把内容持有在 `@Published` 里，`apply()` 只推进一个版本号，
/// SwiftUI 自己做 diff —— 浮层里的任务进度、开关状态能实时更新，而外面什么都没重建。
@MainActor
final class FFGlassPopoverContentBox: ObservableObject {
    @Published private(set) var revision: Int = 0
    /// 内容构建闭包（每次 revision 变化时由 SwiftUI 重新求值）。
    var build: () -> AnyView

    init(build: @escaping () -> AnyView) { self.build = build }

    /// 推进版本 → 触发 SwiftUI 重算内容（不是重灌宿主）。
    func apply() { revision &+= 1 }

    /// 替换构建闭包并刷新（内容来源变了，例如换了另一个 `item`）。
    func replace(build: @escaping () -> AnyView) {
        self.build = build
        apply()
    }
}

/// 观察内容盒并渲染内层内容（不重灌宿主根视图）。
struct FFGlassPopoverObservedContent: View {
    @ObservedObject var observer: FFGlassPopoverBoxObserver
    let box: FFGlassPopoverContentBox

    var body: some View {
        // 读一次 revision 建立依赖：盒子推进版本 → 这里重算 → 内层 diff。
        let _ = observer.revision
        FFGlassPopover(anchorSide: .below) { box.build() }
    }
}

/// 内容盒的 `ObservableObject` 转发层（`@ObservedObject` 需要一个具体类型）。
@MainActor
final class FFGlassPopoverBoxObserver: ObservableObject {
    @Published private(set) var revision: Int = 0
    private var cancellable: AnyCancellable?

    init(box: FFGlassPopoverContentBox) {
        cancellable = box.$revision.sink { [weak self] value in self?.revision = value }
    }
}

enum FFGlassPopoverGeometry {

    /// 算出浮层左上角在屏幕坐标里的位置，必要时自动翻转。
    ///
    /// 翻转规则（与 `NSPopover` 的 `.preferredEdge` 语义一致，但更可预测）：
    ///   · `below`：锚点下方放不下 → 翻到上方；
    ///   · `above`：锚点上方放不下 → 翻到下方；
    ///   · `trailing`：右侧放不下 → 翻到左侧。
    /// 翻转后仍放不下时贴边（`min/max` 夹紧），绝不把浮层推出屏幕。
    static func origin(anchor: NSRect,
                       size: NSSize,
                       side: FFGlassPopoverAnchorSide,
                       gap: CGFloat,
                       within visible: NSRect,
                       alignBottomToAnchor: Bool = false) -> NSPoint {
        var x: CGFloat
        var y: CGFloat
        switch side {
        case .below:
            x = anchor.midX - size.width / 2
            y = anchor.minY - gap - size.height
            if y < visible.minY { y = anchor.maxY + gap }
        case .above:
            x = anchor.midX - size.width / 2
            y = anchor.maxY + gap
            if y + size.height > visible.maxY { y = anchor.minY - gap - size.height }
        case .trailing:
            x = anchor.maxX + gap
            y = alignBottomToAnchor ? anchor.minY : (anchor.midY - size.height / 2)
            if x + size.width > visible.maxX { x = anchor.minX - gap - size.width }
        }
        x = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
        y = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))
        return NSPoint(x: x, y: y)
    }

    /// 与触发控件的间隙（普通 6pt / 底坞 8pt），单一真源。
    static func gap(overDock: Bool) -> CGFloat {
        overDock ? FFGlassDialogMetrics.popoverGapOverDock : FFGlassDialogMetrics.popoverGap
    }
}
