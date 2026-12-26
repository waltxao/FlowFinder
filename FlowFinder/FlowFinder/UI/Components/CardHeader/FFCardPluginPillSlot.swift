import AppKit
import SwiftUI

/// H02（Plan 08 · M2）：L3 复合组件层 —— 卡头插件药丸槽。
///
/// 结构：`[ 插件图标 ×1..3 ] —(2pt)— [ 拼图收纳钮 ]`，整排坐在一枚 `FFGlassPillCapsule` 上。
///
/// 三个必须做对的点：
/// 1. **药丸内拖拽调序**：插件图标可左右拖，松手后落盘（H01 的 `movePinnedPlugin`）；
/// 2. **拼图收纳**：点击弹出 `NSPopover`，每行「执行插件动作 + Pin 图钉」，底部「管理插件中心…」；
/// 3. **窄卡折叠**：宽 < 420pt 或 36pt 紧凑卡头时只留拼图钮，绝不挤压右侧 3 颗固定圆钮。
///
/// 依赖铁律：本层不引用 `MainWindowController` / `AppCoordinator`；
/// 插件动作与「打开插件中心」全部经闭包上抛，由 L1 接线。
final class FFCardPluginPillSlot: NSView {

    enum Metrics {
        /// 折叠阈值：宽小于它只留拼图钮（H02 计划值）。
        /// Wave 3 · W3-2.2：420 → 取卡头三档真源（450），与 `FFCardTrailingControlsView` 同步。
        /// 两处曾经各写一个 420，而 `FFCardHeaderTier` 的窄卡边界是 450 ——
        /// 420–449 这段宽度上，卡头已判窄卡、插件槽却还没折叠，出现「一钮 + 整条药丸」。
        static var collapseWidth: CGFloat { FFCardHeaderTier.wideThreshold }
        static let pluginButtonSide: CGFloat = 22
        /// 插件槽总高（SSOT 终稿 26pt；与卡头其余控件簇等高）。
        static let slotHeight: CGFloat = 26
        static let dragSlop: CGFloat = 4
    }

    /// 点击某个已固定插件图标（执行插件动作）。
    var onPluginAction: ((String) -> Void)?
    /// 点击「管理插件中心…」。
    var onManagePlugins: (() -> Void)?
    /// 固定清单变化（本视图内部已落盘，这里只通知宿主刷新其他可见卡头）。
    var onPinnedListChanged: (([String]) -> Void)?

    private let capsule = FFGlassPillCapsule(height: Metrics.slotHeight)
    private(set) var puzzleButton: NSButton = FFCapsuleIconButton(frame: .zero)
    private var pluginButtons: [FFPillPluginButton] = []
    private var popover: FFGlassPopoverPanel?
    private var collapsedToPuzzleOnly = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        reloadPinnedPlugins()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFCardPluginPillSlot 不支持 IB 初始化") }

    // MARK: - 构建

    private func build() {
        // P14-B3（新需求 #2）：移除卡片右上角插件槽的液态玻璃壳，改为无底粗线性图标按钮。
        capsule.showsGlass = false
        capsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor),
            capsule.topAnchor.constraint(equalTo: topAnchor),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Wave 3 · W3-2.2（SSOT 终稿原文：「3-Tier Progressive Folding
            // **(26pt** refined Liquid Glass)」，`.lg-pill { height: 26px }`）：
            // 插件槽高度锁定 **26pt**，不跟随全局胶囊的 28pt。
            // 28 与卡片头其余按钮簇（26）并排时会高出 2pt，真机可见「插件药丸比旁边
            // 的圆钮顶出来一截」，整条卡头读作参差不齐。
            heightAnchor.constraint(equalToConstant: Metrics.slotHeight),
        ])
        puzzleButton.isBordered = false
        puzzleButton.bezelStyle = .inline
        puzzleButton.setButtonType(.momentaryPushIn)
        puzzleButton.imagePosition = .imageOnly
        // **W9-5.2**：图标与顶栏右侧 `layers` 统一（`square.3.layers.3d`）。
        // 旧 `puzzlepieceExtension` 表达的是「扩展」语义，而这里实际是「更多插件」。
        // **W9B-5.1 / P14-B1**：经全仓统一图标出口 `clusterIcon(.layers)` 取 `13pt semibold` 叠层图标，
        // 消除裸取系统符号的静态门禁报错。
        puzzleButton.image = FFCardHeaderMetrics.Cluster.clusterIcon(.puzzlepieceExtension)
        puzzleButton.contentTintColor = .secondaryLabelColor
        puzzleButton.toolTip = "卡头插件"
        puzzleButton.target = self
        puzzleButton.action = #selector(showPluginDrawer(_:))
        puzzleButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            puzzleButton.widthAnchor.constraint(equalToConstant: Metrics.pluginButtonSide),
            puzzleButton.heightAnchor.constraint(equalToConstant: Metrics.pluginButtonSide),
        ])
        capsule.addArranged(puzzleButton)
    }

    // MARK: - 数据

    /// 按持久化清单重画插件图标（插件被停用即刻消失，重新启用即回来）。
    func reloadPinnedPlugins() {
        let visible = FFCardHeaderPluginSlotStore.visiblePinnedIDs()
        // 先摘掉旧图标（拼图钮保留在最右）。
        for button in pluginButtons {
            capsule.content.removeArrangedSubview(button)
            button.removeFromSuperview()
        }
        pluginButtons.removeAll()
        for pluginID in visible {
            guard let definition = FFBuiltinPlugins.definitions.first(where: { $0.id == pluginID }) else { continue }
            let button = FFPillPluginButton(pluginID: pluginID)
            button.isBordered = false
            button.bezelStyle = .inline
            button.setButtonType(.momentaryPushIn)
            button.imagePosition = .imageOnly
            button.image = FFCardHeaderMetrics.Cluster.clusterIcon(FFIconName(definition.iconSymbol))
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = definition.name
            button.target = self
            button.action = #selector(pluginTapped(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: Metrics.pluginButtonSide),
                button.heightAnchor.constraint(equalToConstant: Metrics.pluginButtonSide),
            ])
            button.onDragEnded = { [weak self] pluginID, delta in
                self?.handlePluginDrag(pluginID: pluginID, delta: delta)
            }
            // 图标插在拼图钮之前（索引 0..n，拼图恒为最后一枚）。
            capsule.content.insertArrangedSubview(button, at: capsule.content.arrangedSubviews.count - 1)
            pluginButtons.append(button)
        }
        applyCollapseState()
    }

    /// 宽 < 420pt 或紧凑卡头时折叠成「只剩拼图钮」。
    func setCollapsedToPuzzleOnly(_ collapsed: Bool) {
        collapsedToPuzzleOnly = collapsed
        applyCollapseState()
    }

    /// **W9-5.1（P0 · 致命 Bug 修复）**：整卡宽度（由 `FFWorkspaceCardView.layout()` 传入）。
    ///
    /// 旧实现用 `bounds.width < 450` 判断折叠 —— 而 `bounds.width` 是**插件槽自身**宽（约 70pt），
    /// 永远小于 450，于是**所有常驻插件图标被永久隐藏**（点开只有一枚拼图钮，里面空空如也）。
    /// 判据必须用**宿主卡片**的真实宽度，那才对应「宽/中/窄三档」。
    var hostCardWidth: CGFloat = 0 {
        didSet {
            guard abs(hostCardWidth - oldValue) > 0.5 else { return }
            applyCollapseState()
        }
    }

    private func applyCollapseState() {
        let hidePlugins = shouldCollapseToPuzzleOnly
        for button in pluginButtons where button.isHidden != hidePlugins {
            button.isHidden = hidePlugins
        }
    }

    /// 是否折叠成「只剩拼图钮」。
    ///
    /// 三档语义（1209 SSOT）：
    ///   · 宽档（`>= 680pt`）：展开显示常驻插件 + 「更多插件」；
    ///   · 中档（`450–679pt`）：收为单一 `26×26` 正圆插件钮（**绝不隐藏消失**）；
    ///   · 窄档（`< 450pt`）：隐藏并入 `⋯` 菜单。
    private var shouldCollapseToPuzzleOnly: Bool {
        guard !collapsedToPuzzleOnly else { return true }
        // 宿主宽度尚未注入时按「中档」处理（显示单钮，不隐藏）。
        let width = hostCardWidth > 1 ? hostCardWidth : FFCardHeaderTier.wideThreshold
        // **W9B-5.1**：折叠阈值 450 → **680**。
        //
        // 1209 SSOT 的三档是「宽 ≥680 展开 / 中 450–679 单钮 / 窄 <450 收进 ⋯」。
        // 用 450 当折叠线会让「中档」（450–679）也被判成折叠，插件胶囊在中档直接消失；
        // 折到 680 后：宽档展开常驻插件 + 更多插件；中档退成单一 26×26 正圆插件钮（仍可见）；
        // 窄档才真正收进 `⋯` 菜单。
        return width < FFCardHeaderTier.wideThreshold
    }

    override func layout() {
        super.layout()
        // 几何变化后复核一次（宿主宽度可能在同一帧内更新）。
        applyCollapseState()
    }

    // MARK: - 动作

    @objc private func pluginTapped(_ sender: NSButton) {
        guard let button = sender as? FFPillPluginButton else { return }
        onPluginAction?(button.pluginID)
    }

    private func handlePluginDrag(pluginID: String, delta: CGFloat) {
        let current = FFCardHeaderPluginSlotStore.visiblePinnedIDs()
        guard let from = current.firstIndex(of: pluginID) else { return }
        // 每跨过一整枚按钮宽才算挪一格，避免手抖把顺序抖乱。
        let step = Int((delta / (Metrics.pluginButtonSide + FFGlassPillCapsule.Metrics.itemSpacing)).rounded())
        guard step != 0 else { return }
        let to = max(0, min(current.count - 1, from + step))
        guard to != from else { return }
        let updated = FFCardHeaderPluginSlotStore.movePinnedPlugin(from: from, to: to)
        reloadPinnedPlugins()
        onPinnedListChanged?(updated)
    }

    /// 拼图钮 → 弹出插件抽屉（每行左侧执行动作、右侧 Pin）。
    @objc func showPluginDrawer(_ sender: Any?) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let drawer = FFCardPluginDrawerSwiftUIView(
            onPluginAction: { [weak self] pluginID in
                self?.popover?.performClose(nil)
                self?.onPluginAction?(pluginID)
            },
            onTogglePin: { [weak self] pluginID in
                let updated = FFCardHeaderPluginSlotStore.togglePin(pluginID: pluginID)
                self?.reloadPinnedPlugins()
                self?.onPinnedListChanged?(updated)
            },
            onManage: { [weak self] in
                self?.popover?.performClose(nil)
                self?.onManagePlugins?()
            }
        )
        // W4B-2：`NSPopover` → 无箭角 `FFGlassPopoverPanel`（16pt 连续圆角 + 6pt 间隙）。
        // 旧 `.minY` 边会画一个朝下的硬三角箭角，与新玻璃底座同屏时非常刺眼。
        self.popover?.dismiss()
        let panel = FFGlassPopoverPanel(content: AnyView(drawer),
                                        size: NSSize(width: 260, height: 240))
        let anchor = (sender as? NSView) ?? puzzleButton
        let anchorRect = anchor.convert(anchor.bounds, to: nil)
        let screenRect = anchor.window?.convertToScreen(anchorRect) ?? anchorRect
        panel.onDismiss = { [weak self] in self?.popover = nil }
        panel.show(anchoredTo: screenRect,
                   side: .below,
                   gap: FFGlassPopoverGeometry.gap(overDock: false))
        self.popover = panel
    }

    // MARK: - 测试访问器

    var pinnedPluginIDsForTesting: [String] { pluginButtons.map { $0.pluginID } }
    var isCollapsedForTesting: Bool { pluginButtons.allSatisfy { $0.isHidden } }
    var usesNativeGlassForTesting: Bool { capsule.usesNativeGlassForTesting }
}

/// 药丸内可拖拽的插件图标钮。
///
/// 只负责「量出水平位移」并上抛，排序规则与落盘全在 `FFCardPluginPillSlot` / H01 里，
/// 这样拖拽手势不会和持久化逻辑缠在一起（前者纯几何、后者纯数据）。
final class FFPillPluginButton: NSButton {
    let pluginID: String
    /// 拖拽结束回调（累计水平位移，pt）。
    var onDragEnded: ((String, CGFloat) -> Void)?

    private var dragOrigin: NSPoint?
    private var accumulated: CGFloat = 0
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovering = false { didSet { needsDisplay = true } }
    private var isPressedNow = false { didSet { needsDisplay = true } }

    init(pluginID: String) {
        self.pluginID = pluginID
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFPillPluginButton 不支持 IB 初始化") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        isPressedNow = false
        applyPressTransform(pressed: false)
    }

    override func mouseDown(with event: NSEvent) {
        // P1-7：绝不调用 `super.mouseDown(with:)` —— NSButton 的同步事件跟踪循环会吞掉
        // mouseDragged / mouseUp，导致 onDragEnded 永远不执行、卡片无法点击也无法拖拽重排。
        // 这里只记录起点并做轻压微交互；点击或拖拽的判定统一放在 mouseUp 收口。
        dragOrigin = event.locationInWindow
        accumulated = 0
        isPressedNow = true
        applyPressTransform(pressed: true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        accumulated = event.locationInWindow.x - origin.x
    }

    override func mouseUp(with event: NSEvent) {
        isPressedNow = false
        applyPressTransform(pressed: false)
        // 先取快照再复位状态，避免 defer 与分支判断互相干扰。
        let hadPress = dragOrigin != nil
        let delta = accumulated
        dragOrigin = nil
        accumulated = 0
        guard hadPress else { return }
        if abs(delta) >= FFCardPluginPillSlot.Metrics.dragSlop {
            // 越过拖拽阈值：交给排序回调（纯点击不触发拖拽）。
            onDragEnded?(pluginID, delta)
        } else {
            // 未拖动 = 纯点击：不走 NSButton 跟踪循环后必须手动发送 action/target。
            _ = sendAction(action, to: target)
        }
    }

    /// 微交互（与 FFCapsuleIconButton 同源）：中心 0.90 轻压 → 1.0 回弹。
    private func applyPressTransform(pressed: Bool) {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(pressed ? 0.08 : 0.16)
        CATransaction.setAnimationTimingFunction(
            CAMediaTimingFunction(name: pressed ? .easeOut : .easeInEaseOut))
        if pressed, bounds.width > 0, bounds.height > 0 {
            let scale: CGFloat = 0.90
            var t = CATransform3DMakeTranslation(bounds.midX * (1 - scale),
                                                 bounds.midY * (1 - scale), 0)
            t = CATransform3DScale(t, scale, scale, 1)
            layer.transform = t
        } else {
            layer.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let inner = bounds.insetBy(dx: 1, dy: 1)
        let radius = min(inner.width, inner.height) / 2
        layer?.ff_applyContinuousCorner(radius)
        layer?.backgroundColor = ffLayerColor(
            NSColor.labelColor.withAlphaComponent(isPressedNow ? 0.15 : (isHovering ? 0.09 : 0.0)),
            in: effectiveAppearance)
    }
}

/// 卡头插件抽屉（SwiftUI）：每行「图标 + 名称」左侧执行、右侧 Pin 图钉，底部「管理插件中心…」。
struct FFCardPluginDrawerSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared
    var onPluginAction: (String) -> Void
    var onTogglePin: (String) -> Void
    var onManage: () -> Void

    @State private var pinnedIDs: [String] = FFCardHeaderPluginSlotStore.pinnedIDs()
    @State private var hoveredPluginID: String?
    @State private var isManageHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("卡头插件")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 6)
            ForEach(FFBuiltinPlugins.definitions.filter { FFCardHeaderPluginSlotStore.eligiblePluginIDs.contains($0.id) }, id: \.id) { definition in
                row(definition)
            }
            Divider().padding(.vertical, 4)
            Button {
                onManage()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11, weight: .semibold))
                    Text("管理插件中心…")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isManageHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .animation(.easeOut(duration: 0.12), value: isManageHovered)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isManageHovered = $0 }
            .help("打开插件中心，管理全部内置插件")
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
        }
        .frame(width: 260)
        // **W9B-5.1**：删除内层直角实心材质 —— 外层 `FFGlassPopoverPanel` 已是 16pt 液态玻璃，
        // 再铺一层 `.regularMaterial` 会在圆角壳里长出一个直角方框（真机非常刺眼）。
    }

    @ViewBuilder
    private func row(_ definition: FFBuiltinPlugins.Definition) -> some View {
        let isPinned = pinnedIDs.contains(definition.id)
        let isEnabled = FFPluginRegistry.shared.isEnabled(definition.id)
        let isHovered = hoveredPluginID == definition.id && isEnabled
        HStack(spacing: 8) {
            Button {
                guard isEnabled else { return }
                onPluginAction(definition.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: definition.iconSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 16)
                    Text(definition.name)
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .help(isEnabled ? definition.mountHint : "插件已停用，可在插件中心重新启用")

            Button {
                onTogglePin(definition.id)
                pinnedIDs = FFCardHeaderPluginSlotStore.pinnedIDs()
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isPinned
                                     ? Color(nsColor: FFAccent.readableForeground(from: accentStore.color, minContrast: 4.5))
                                     : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPinned ? "取消固定在卡头" : "固定到卡头（最多 3 枚）")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
        )
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .padding(.horizontal, 4)
        .onHover { inside in
            if inside { hoveredPluginID = definition.id }
            else if hoveredPluginID == definition.id { hoveredPluginID = nil }
        }
        .opacity(isEnabled ? 1 : 0.55)
    }
}
