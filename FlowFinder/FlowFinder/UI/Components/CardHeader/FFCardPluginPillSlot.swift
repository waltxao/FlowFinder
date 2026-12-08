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
        static let collapseWidth: CGFloat = 420
        static let pluginButtonSide: CGFloat = 22
        static let dragSlop: CGFloat = 4
    }

    /// 点击某个已固定插件图标（执行插件动作）。
    var onPluginAction: ((String) -> Void)?
    /// 点击「管理插件中心…」。
    var onManagePlugins: (() -> Void)?
    /// 固定清单变化（本视图内部已落盘，这里只通知宿主刷新其他可见卡头）。
    var onPinnedListChanged: (([String]) -> Void)?

    private let capsule = FFGlassPillCapsule()
    private(set) var puzzleButton = NSButton()
    private var pluginButtons: [FFPillPluginButton] = []
    private var popover: NSPopover?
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
        capsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor),
            capsule.topAnchor.constraint(equalTo: topAnchor),
            capsule.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: FFGlassPillCapsule.Metrics.height),
        ])
        puzzleButton.isBordered = false
        puzzleButton.bezelStyle = .inline
        puzzleButton.setButtonType(.momentaryChange)
        puzzleButton.imagePosition = .imageOnly
        puzzleButton.image = FFIcon.template(.puzzlepieceExtension, size: FFIcon.Metrics.toolbar)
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
            button.setButtonType(.momentaryChange)
            button.imagePosition = .imageOnly
            button.image = FFIcon.template(FFIconName(definition.iconSymbol), size: FFIcon.Metrics.toolbar)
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

    private func applyCollapseState() {
        let hidePlugins = collapsedToPuzzleOnly || bounds.width < Metrics.collapseWidth
        for button in pluginButtons { button.isHidden = hidePlugins }
    }

    override func layout() {
        super.layout()
        // 宽度在 Auto Layout 之后才定，折叠判定必须放在布局里。
        let hidePlugins = collapsedToPuzzleOnly || bounds.width < Metrics.collapseWidth
        for button in pluginButtons where button.isHidden != hidePlugins { button.isHidden = hidePlugins }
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
        let controller = NSViewController()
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
        controller.view = NSHostingView(rootView: drawer)
        controller.view.frame = NSRect(x: 0, y: 0, width: 260, height: 240)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        let anchor = (sender as? NSView) ?? puzzleButton
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        self.popover = popover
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

    init(pluginID: String) {
        self.pluginID = pluginID
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("FFPillPluginButton 不支持 IB 初始化") }

    override func mouseDown(with event: NSEvent) {
        dragOrigin = event.locationInWindow
        accumulated = 0
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        accumulated = event.locationInWindow.x - origin.x
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragOrigin = nil; accumulated = 0 }
        guard abs(accumulated) >= FFCardPluginPillSlot.Metrics.dragSlop else { return }
        onDragEnded?(pluginID, accumulated)
    }
}

/// 卡头插件抽屉（SwiftUI）：每行「图标 + 名称」左侧执行、右侧 Pin 图钉，底部「管理插件中心…」。
struct FFCardPluginDrawerSwiftUIView: View {
    var onPluginAction: (String) -> Void
    var onTogglePin: (String) -> Void
    var onManage: () -> Void

    @State private var pinnedIDs: [String] = FFCardHeaderPluginSlotStore.pinnedIDs()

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
                        .font(.system(size: 11))
                    Text("管理插件中心…")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开插件中心，管理全部内置插件")
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .frame(width: 260)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private func row(_ definition: FFBuiltinPlugins.Definition) -> some View {
        let isPinned = pinnedIDs.contains(definition.id)
        let isEnabled = FFPluginRegistry.shared.isEnabled(definition.id)
        HStack(spacing: 8) {
            Button {
                guard isEnabled else { return }
                onPluginAction(definition.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: definition.iconSymbol)
                        .font(.system(size: 12))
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
                    .font(.system(size: 11))
                    .foregroundStyle(isPinned ? Color(nsColor: FFAccent.current) : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPinned ? "取消固定在卡头" : "固定到卡头（最多 3 枚）")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .opacity(isEnabled ? 1 : 0.55)
    }
}
