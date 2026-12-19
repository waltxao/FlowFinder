import AppKit

/// D04（2026-11-27）· 拆窗与拖回并入的两块轻量反馈。
///
/// 为什么合成一个文件：徽标（拖出去）与吸附边框（拖回来）是同一件事的两端，
/// 共用同一套屏幕坐标换算与命中判定；拆成两个文件只会多四条 pbxproj 登记。

// MARK: - 拖出窗缘的液态玻璃徽标

/// 卡片头拖出主窗缘 > 36pt 时，跟在鼠标右下方的玻璃徽标「松手拆分为独立窗口」。
///
/// 为什么用 NSPanel 而不是舞台里的 NSView：拖到阈值时鼠标往往已经在窗口外，
/// 窗口内的子视图会被窗口边界裁掉，只有独立浮层才能一直跟着指针。
final class FFTearOffBadge {

    static let shared = FFTearOffBadge()

    enum Metrics {
        static let paddingH: CGFloat = 10
        static let paddingV: CGFloat = 6
        static let cornerRadius: CGFloat = 9
        static let fontSize: CGFloat = 11
        /// 徽标与光标的间距（避免盖住指针本身）
        static let cursorOffset: CGFloat = 18
        static let borderWidth: CGFloat = 0.5
    }

    /// 单测与真机都读它：徽标是否处于「已弹出」态。
    private(set) var isVisible = false

    private var panel: NSPanel?
    private var label: NSTextField?
    private weak var attachedParentWindow: NSWindow?

    private init() {}

    /// 在屏幕坐标处显示 / 跟随。已显示时只挪位置，不重放淡入。
    func show(at screenPoint: NSPoint) {
        let panel = ensurePanel()
        guard let label else { return }
        label.sizeToFit()
        let textSize = label.frame.size
        let width = ceil(textSize.width) + Metrics.paddingH * 2
        let height = ceil(textSize.height) + Metrics.paddingV * 2
        var origin = NSPoint(x: screenPoint.x + Metrics.cursorOffset,
                             y: screenPoint.y + Metrics.cursorOffset)
        let screen = NSScreen.screens.first { $0.frame.contains(screenPoint) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - width - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - height - 4)
        }
        panel.setFrame(NSRect(x: origin.x, y: origin.y, width: width, height: height), display: false)
        label.frame = NSRect(x: Metrics.paddingH,
                             y: Metrics.paddingV,
                             width: width - Metrics.paddingH * 2,
                             height: height - Metrics.paddingV * 2)
        if !isVisible {
            panel.alphaValue = 0
            if let parent = NSApp.keyWindow ?? NSApp.mainWindow,
               parent !== panel, parent.isVisible, parent.isOnActiveSpace {
                parent.addChildWindow(panel, ordered: .above)
                attachedParentWindow = parent
            }
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FFMotionTokens.tooltipFadeDuration
                panel.animator().alphaValue = 1
            }
        }
        isVisible = true
    }

    /// 松手 / 放弃拖动：淡出并收起。
    func hide() {
        guard let panel, isVisible else {
            isVisible = false
            return
        }
        isVisible = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = FFMotionTokens.tooltipFadeDuration
            panel.animator().alphaValue = 0
        }, completionHandler: {
            self.detachAndOrderOut(panel)
        })
        // 锁屏 / 离屏时动画回调不触发，提示面板会一直挂在屏幕上；补一条兜底（幂等）。
        FFMotion.settle(after: FFMotionTokens.tooltipFadeDuration) { [weak panel] in
            guard let panel else { return }
            self.detachAndOrderOut(panel)
        }
    }

    private func detachAndOrderOut(_ panel: NSPanel) {
        if let parent = attachedParentWindow {
            parent.removeChildWindow(panel)
            attachedParentWindow = nil
        }
        panel.orderOut(nil)
    }

    /// 单测用：不建面板也能把状态机复位（避免跨用例残留）。
    func resetForTesting() {
        if let panel { detachAndOrderOut(panel) }
        panel = nil
        label = nil
        isVisible = false
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 26),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.001)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.animationBehavior = .none

        let blur = NSVisualEffectView(frame: panel.contentLayoutRect)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.ff_applyContinuousCorner(Metrics.cornerRadius)
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        blur.layer?.borderWidth = Metrics.borderWidth
        blur.layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        blur.autoresizingMask = [.width, .height]
        panel.contentView = blur

        let label = NSTextField(labelWithString: "松手拆分为独立窗口")
        label.font = FFDesign.Font.system(Metrics.fontSize, weight: .medium)
        label.textColor = .labelColor
        label.drawsBackground = false
        label.isBordered = false
        label.isEditable = false
        label.isSelectable = false
        label.lineBreakMode = .byClipping
        blur.addSubview(label)

        self.panel = panel
        self.label = label
        return panel
    }
}

// MARK: - 拖回并入的吸附命中

/// 独立窗口中心点是否落在目标主窗的「内缩 20pt 命中区」里。
///
/// 抽成纯函数是为了能在无窗口的 XCTest 里钉死判定口径：
/// 边距取 `FFMotionTokens.redockInsetPt`（架构 M-04），不是就地写 20。
enum FFRedockHitTest {

    static func contains(center: NSPoint,
                         frame: NSRect,
                         inset: CGFloat = FFMotionTokens.redockInsetPt) -> Bool {
        guard frame.width > inset * 2, frame.height > inset * 2 else { return false }
        return frame.insetBy(dx: inset, dy: inset).contains(center)
    }
}

// MARK: - 目标主窗的吸附边框

/// 拖入命中区期间，目标主窗显示柔和主色吸附边框 + 顶部轻量提示「松手并入主窗口」。
///
/// 全部 hitTest 返回 nil：它是纯装饰，绝不能抢走卡片/列表的鼠标事件。
final class FFRedockAffordanceView: NSView {

    enum Metrics {
        static let edgeInset: CGFloat = 6
        static let cornerRadius: CGFloat = 12
        static let borderWidth: CGFloat = 2
        static let hintHeight: CGFloat = 24
        static let hintCornerRadius: CGFloat = 8
        static let hintPaddingH: CGFloat = 10
        static let hintFontSize: CGFloat = 11
    }

    private let hintChip = NSView()
    private let hintLabel = NSTextField(labelWithString: "松手并入主窗口")

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init() {
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func setupUI() {
        wantsLayer = true
        layer?.ff_applyContinuousCorner(Metrics.cornerRadius)
        layer?.cornerCurve = .continuous
        layer?.borderWidth = Metrics.borderWidth
        layer?.backgroundColor = ffLayerColor(NSColor.windowBackgroundColor.withAlphaComponent(0.001),
                                              in: effectiveAppearance)

        hintChip.translatesAutoresizingMaskIntoConstraints = false
        hintChip.wantsLayer = true
        hintChip.layer?.ff_applyContinuousCorner(Metrics.hintCornerRadius)
        hintChip.layer?.cornerCurve = .continuous
        hintChip.layer?.masksToBounds = true
        hintChip.layer?.borderWidth = Metrics.borderWidth
        addSubview(hintChip)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = FFDesign.Font.system(Metrics.hintFontSize, weight: .semibold)
        hintLabel.textColor = .labelColor
        hintLabel.drawsBackground = false
        hintLabel.isBordered = false
        hintLabel.isEditable = false
        hintLabel.isSelectable = false
        hintChip.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            hintChip.topAnchor.constraint(equalTo: topAnchor, constant: Metrics.edgeInset + 6),
            hintChip.centerXAnchor.constraint(equalTo: centerXAnchor),
            hintChip.heightAnchor.constraint(equalToConstant: Metrics.hintHeight),
            hintLabel.leadingAnchor.constraint(equalTo: hintChip.leadingAnchor, constant: Metrics.hintPaddingH),
            hintLabel.trailingAnchor.constraint(equalTo: hintChip.trailingAnchor, constant: -Metrics.hintPaddingH),
            hintLabel.centerYAnchor.constraint(equalTo: hintChip.centerYAnchor)
        ])
    }

    /// 强调色跟随用户设置；边框与提示胶囊同色系。
    func updateAccent(_ color: NSColor, in appearance: NSAppearance?) {
        var resolved = color
        appearance?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        layer?.borderColor = resolved.withAlphaComponent(0.9).cgColor
        hintChip.layer?.backgroundColor = resolved.withAlphaComponent(0.92).cgColor
        hintChip.layer?.borderColor = NSColor(white: 1, alpha: 0.24).cgColor
        hintLabel.textColor = .white
    }
}
// MARK: - 拆窗几何（纯函数，单测钉死）

/// 指针离开窗口矩形的距离。
///
/// 架构 M-03 的口径是「**越过主窗外缘** > 36pt」才拆窗；早先的实现只看向下位移
/// 距离是否 >= 36pt，于是「在窗口内把卡片往下拖 40pt」也会拆出独立窗口 ——
/// 真机上表现为卡片拖到列表中部就凭空多出一个窗口。这里把两个条件分开：
/// 位移 >= 8pt 才是拾起；**离窗缘 > 36pt** 才是拆窗候选。
enum FFTearOffGeometry {

    /// 点在矩形外多远（在矩形内恒为 0，四角取切比雪夫距离）。
    static func outsideDistance(point: NSPoint, frame: NSRect) -> CGFloat {
        guard !frame.contains(point) else { return 0 }
        let dx = max(frame.minX - point.x, point.x - frame.maxX, 0)
        let dy = max(frame.minY - point.y, point.y - frame.maxY, 0)
        return max(dx, dy)
    }

    /// 是否已越过窗缘超过阈值（默认取 M-03 的 36pt）。
    static func isPastWindowEdge(point: NSPoint,
                                  frame: NSRect,
                                  threshold: CGFloat = FFMotionTokens.tearOffThresholdPt) -> Bool {
        outsideDistance(point: point, frame: frame) > threshold
    }
}
