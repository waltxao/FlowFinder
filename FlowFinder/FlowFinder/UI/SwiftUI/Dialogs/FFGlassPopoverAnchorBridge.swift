import SwiftUI
import AppKit

/// **W5-0B.4**：把 SwiftUI 视图的屏幕矩形交给真实 `FFGlassPopoverPanel`。
///
/// 为什么需要这一层：`FFGlassPopoverModifier` 是 SwiftUI 修饰符，它拿不到
/// 「锚点控件在**屏幕坐标**里的矩形」—— 而 `FFGlassPopoverPanel`（无边框 NSPanel）
/// 必须按屏幕坐标定位，才能既贴在控件旁边、又不被宿主 `NSHostingView.bounds` 裁切。
///
/// 实现：零尺寸 `NSViewRepresentable`，在 `updateNSView` 里读宿主视图的 window 坐标
/// 换算成屏幕矩形，然后驱动面板开/合。它自身不占布局空间（`frame(0,0)`）。
struct FFGlassPopoverAnchorBridge<PopoverContent: View>: NSViewRepresentable {

    @Binding var isPresented: Bool
    let anchorSide: FFGlassPopoverAnchorSide
    let overDock: Bool
    let keepOpenInHostTopBar: Bool
    let content: () -> PopoverContent

    func makeNSView(context: Context) -> NSView {
        let view = FFZeroSizeProbeView()
        view.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.syncPresentation()
        }
        context.coordinator.probe = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
        // 下一 runloop 再同步：`updateNSView` 期间视图可能尚未完成布局，
        // 此时读到的 bounds 是旧值，弹出的浮层会偏一帧。
        DispatchQueue.main.async { context.coordinator.syncPresentation() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.closePanel()
    }

    @MainActor
    final class Coordinator {
        var parent: FFGlassPopoverAnchorBridge
        weak var probe: NSView?
        private(set) var panel: FFGlassPopoverPanel?
        /// 内容增量刷新盒（避免 `rootView` 整树重灌）。
        var contentBox: FFGlassPopoverContentBox?
        /// 批次 4（2026-12-18）：宿主窗口移动/缩放/换屏时的锚点跟随令牌。
        private var windowObservers: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        init(parent: FFGlassPopoverAnchorBridge) { self.parent = parent }

        /// 按当前 `isPresented` 与锚点矩形开/合面板。
        func syncPresentation() {
            guard parent.isPresented else { closePanel(); return }
            guard let probe, let window = probe.window else { return }
            // 锚点矩形 = 本探针（零尺寸）在屏幕上的位置；用宿主卡片/按钮的 bounds 更准，
            // 但探针挂在锚点视图的 `.background` 里，其 frame 已与锚点同尺寸同位置。
            let inWindow = probe.convert(probe.bounds, to: nil)
            let screenRect = window.convertToScreen(inWindow)
            // 零尺寸时退化成一个点：给一个最小高度，让翻转让位算得出来。
            let anchor = screenRect.height < 1
                ? NSRect(x: screenRect.minX, y: screenRect.minY, width: screenRect.width, height: 22)
                : screenRect

            // 01-R2：顶栏编辑态下，顶栏宿主区域不视为"浮层外点击"（用户可能要在浮层打开时继续点顶栏按钮）。
            let topBarExclusion: NSRect? = parent.keepOpenInHostTopBar
                ? NSRect(x: window.frame.minX,
                         y: window.frame.maxY - 56,
                         width: window.frame.width,
                         height: 56)
                : nil

            if let panel {
                // **W6-0A.3**：已打开时必须**同步内容与外观**，否则浮层里的一切
                // （任务进度、开关状态）都停在打开那一帧的快照上，彻底冻死。
                // 增量刷新（门禁 14 禁整树重灌）：外观直接同步，内容由盒子推进版本号。
                panel.updateAppearance(window.effectiveAppearance)
                if let box = self.contentBox {
                    box.replace(build: { AnyView(self.parent.content()) })
                    panel.applyContentBox(box)
                }
                panel.anchorRect = anchor
                // 01-R2：进入编辑态 / 行数变化时浮层高度需动态重算，避免内容被裁切。
                let measured = FFGlassPopoverSizing.measure(parent.content(), maxWidth: 320)
                if abs(panel.frame.size.width - measured.width) > 1
                    || abs(panel.frame.size.height - measured.height) > 1 {
                    panel.setContentSize(measured)
                }
                panel.dismissExclusionRect = topBarExclusion
                panel.refreshPosition(side: parent.anchorSide,
                                      gap: FFGlassPopoverGeometry.gap(overDock: parent.overDock))
                return
            }
            let content = parent.content()
            let size = FFGlassPopoverSizing.measure(content, maxWidth: 320)
            // 内容盒持有构建闭包：之后每次刷新只推版本号，不重灌宿主树。
            let box = FFGlassPopoverContentBox(build: { AnyView(self.parent.content()) })
            contentBox = box
            let created = FFGlassPopoverPanel(content: content,
                                              size: size,
                                              contentBox: box)
            created.anchorRect = anchor
            created.dismissExclusionRect = topBarExclusion
            created.onDismiss = { [weak self] in
                guard let self else { return }
                self.panel = nil
                // 面板被「点外 / Esc」关掉时把状态写回 SwiftUI，避免出现
                // 「界面上已经没了、但 isPresented 还是 true，再点锚点没反应」。
                DispatchQueue.main.async { self.parent.isPresented = false }
            }
            created.show(anchoredTo: anchor,
                         side: parent.anchorSide,
                         gap: FFGlassPopoverGeometry.gap(overDock: parent.overDock))
            panel = created
            observeHostWindow(window)
        }

        func closePanel() {
            removeWindowObservers()
            panel?.dismissWithoutCallback()
            panel = nil
        }

        /// 批次 4（2026-12-18）：宿主窗口移动/缩放时实时刷新锚点位置。
        ///
        /// 旧实现只在 SwiftUI 布局变化时同步一次 —— 用户拖动窗口、或拉伸窗口时
        /// SwiftUI 不一定会重新布局那个零尺寸探针，浮层就停在旧屏幕坐标上
        /// （表现为「窗口移动了，菜单还留在原地」）。这里直接监听窗口几何事件。
        private func observeHostWindow(_ window: NSWindow) {
            guard observedWindow !== window || windowObservers.isEmpty else { return }
            removeWindowObservers()
            observedWindow = window
            let center = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didMoveNotification,
                NSWindow.didResizeNotification,
                NSWindow.didChangeScreenNotification,
            ]
            windowObservers = names.map { name in
                center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.syncPresentation() }
                }
            }
        }

        private func removeWindowObservers() {
            let center = NotificationCenter.default
            windowObservers.forEach { center.removeObserver($0) }
            windowObservers.removeAll()
            observedWindow = nil
        }
    }
}

/// 零尺寸探针：布局变化时回调（用于让浮层跟随锚点移动 / 窗口缩放）。
final class FFZeroSizeProbeView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onLayout?()
    }
}

/// 量出浮层内容的理想尺寸（宽度上限 320，高度上限 420）。
enum FFGlassPopoverSizing {
    static func measure<V: View>(_ content: V, maxWidth: CGFloat) -> NSSize {
        let host = NSHostingView(rootView: AnyView(
            FFGlassPopover(anchorSide: .below) { content }
        ))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.frame = NSRect(x: 0, y: 0, width: maxWidth, height: 10)
        let fitting = host.fittingSize
        // **W6-0A.3**：窗口尺寸 = 玻璃内容 + 四周各 18pt 阴影安全边。
        let inset = FFGlassPopoverPanel.shadowInset * 2
        return NSSize(width: min(maxWidth, max(160, fitting.width)) + inset,
                      height: min(420, max(60, fitting.height)) + inset)
    }
}
