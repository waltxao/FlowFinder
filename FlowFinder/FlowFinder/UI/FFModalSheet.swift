import AppKit

/// 闭包持有盒：用于在 super.init 前构造占位闭包，super.init 后再注入依赖 self 的逻辑。
/// 解决 Swift 6 严格模式禁止在 super.init 前向 escaping 闭包捕获 self 的问题。
final class FFClosureBox {
    var closure: (() -> Void)?
}

/// 模态对话框主按钮样式
enum FFModalSheetButtonStyle {
    case `default`    // accent 色
    case destructive  // 红色
    case plain        // 普通次要按钮
}

/// 实体背景容器：把动态语义色按当前外观重新解析进 layer。
///
/// layer 只吃 CGColor 快照：构建时写一次 `windowBackgroundColor.cgColor` 会把背景
/// 钉死在解析当时的外观上（深色模式下实测停在 Aqua 白色，字段与浅灰标签却按深色
/// 解析，标签在白底上直接隐形）。走 `updateLayer` 才能在主题切换时重新解析。
class FFDynamicBackgroundView: NSView {
    var backgroundFillColor: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }
    var fillCornerRadius: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    var borderStrokeWidth: CGFloat = 0 {
        didSet { needsDisplay = true }
    }
    var borderStrokeColor: NSColor? {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = backgroundFillColor.cgColor
            layer?.ff_applyContinuousCorner(fillCornerRadius)
            layer?.borderWidth = borderStrokeWidth
            layer?.borderColor = borderStrokeColor?.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// 模态对话框基类
///
/// 设计稿中所有对话框共用 macOS sheet 风格（圆角 12pt、阴影、header/body/footer 三段式）。
/// 任务 F11-2: 移除 FFGlassView 透明玻璃背景，改为实体 `windowBackgroundColor`（v0.6.7）。
/// 此前用户反馈对话框透明度过高、内容不可读；实体背景后所有子类（DeleteConfirmDialog/
/// ConnectServerDialog/TagSelectorDialog）均清晰可读。
///
/// 用法：
/// ```swift
/// let bodyView = NSView()  // 自定义 body 内容
/// let sheet = FFModalSheet(
///     title: "选择标签",
///     bodyView: bodyView,
///     primaryButton: ("确定", .default),
///     secondaryButton: "取消",
///     primaryAction: { /* 点击确定 */ }
/// )
/// sheet.beginSheetModal(for: parentWindow)
/// ```
class FFModalSheet: NSWindow {

    // MARK: - 配置

    let primaryButtonTitle: String
    let primaryButtonStyle: FFModalSheetButtonStyle
    let secondaryButtonTitle: String?
    let primaryAction: () -> Void

    /// 次按钮（如「取消」）的自定义行为闭包。
    ///
    /// - 默认为 `nil`：次按钮点击仅调用 `cancel()` 关闭窗口（原行为，向后兼容）。
    /// - 设为非空时：点击次按钮会先执行该闭包（例如真正取消后台任务），再 `cancel()` 关闭窗口。
    /// 子类可在 `super.init` 之后注入该闭包以接入任务语义，无需重写私有的 `secondaryButtonClicked`。
    var secondaryAction: (() -> Void)?

    // MARK: - UI 元素

    private var headerView: NSView!
    private var titleLabel: NSTextField!
    private var closeButton: NSButton!
    private var bodyContainer: NSView!
    private var footerView: NSView!
    private var primaryButton: NSButton!
    private var secondaryButton: NSButton?

    /// 对话框默认宽度（N07 步骤 2：统一转发 FFDesignTokens.Modal，杜绝与 FFChoiceSheet 漂移）
    private let defaultWidth = FFDesignTokens.Modal.width
    /// C12（§5.37 冻结）：冲突类 sheet 的最小内容高度 280pt；
    /// 动态布局仍按 body fittingSize 增高，避免硬钉死高度裁掉 footer 按钮。
    private let minContentHeight = FFDesignTokens.Modal.minContentHeight
    /// header 高度
    private let headerHeight = FFDesignTokens.Modal.headerHeight
    /// footer 高度
    private let footerHeight = FFDesignTokens.Modal.footerHeight
    /// body 上下边距
    private let bodyVerticalPadding = FFDesignTokens.Modal.bodyVerticalPadding
    /// body 左右边距
    private let horizontalPadding = FFDesignTokens.Modal.horizontalPadding
    /// 以 sheet 形式展示时的宿主窗口（close 时据此走 endSheet 正规结束 sheet 会话）
    private weak var sheetParentWindow: NSWindow?

    // MARK: - 初始化

    init(title: String,
         bodyView: NSView,
         primaryButton: (title: String, style: FFModalSheetButtonStyle),
         secondaryButton: String?,
         primaryAction: @escaping () -> Void) {
        self.primaryButtonTitle = primaryButton.title
        self.primaryButtonStyle = primaryButton.style
        self.secondaryButtonTitle = secondaryButton
        self.primaryAction = primaryAction

        // 初始 frame 临时值，后续根据 body 计算
        let initialRect = NSRect(x: 0, y: 0, width: defaultWidth, height: minContentHeight)
        super.init(contentRect: initialRect,
                   styleMask: [.titled, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)

        self.title = title
        // 任务 F11-2: 对话框实体背景（v0.6.7）
        // 移除透明窗口配置（isOpaque=false + backgroundColor=.clear），改为实体窗口背景。
        // windowBackgroundColor 为系统动态色（日间浅灰/夜间深灰），随外观自动切换。
        self.isOpaque = true
        self.backgroundColor = NSColor.windowBackgroundColor
        self.isMovableByWindowBackground = true
        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden
        self.hasShadow = true
        self.isReleasedWhenClosed = false

        // 任务 F11-2: 实体背景容器（替代 FFGlassView .panel .sheet 玻璃背景，v0.6.7）
        // 保留 12pt 圆角以维持 sheet 视觉风格；背景色为系统动态 windowBackgroundColor。
        let container = FFDynamicBackgroundView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.fillCornerRadius = FFDesignTokens.Modal.cornerRadius
        // 不设置 masksToBounds：避免裁剪 sheet 内容
        self.contentView = container

        setupHeader(title: title)
        setupBody(bodyView: bodyView)
        setupFooter()

        // 计算并设置最终大小
        layoutAndResize()
    }

    // MARK: - Header

    private func setupHeader(title: String) {
        headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(headerView)

        titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)
        // T13: 隐藏标题栏的 sheet 需显式给窗口设置无障碍标题（VoiceOver 朗读弹窗名）
        setAccessibilityTitle(title)

        closeButton = NSButton()
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .inline
        closeButton.image = FFIcon.template(.x, size: 12)
        closeButton.setAccessibilityLabel("关闭")
        // N06 步骤 5：纯图标关闭钮同时要有原生 toolTip（鼠标用户）与无障碍标签（VoiceOver）。
        closeButton.toolTip = "关闭 (Esc)"
        closeButton.imagePosition = .imageOnly
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.isBordered = false
        closeButton.target = self
        closeButton.action = #selector(closeButtonClicked)
        headerView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: contentView!.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: headerHeight),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor,
                                                constant: horizontalPadding),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor,
                                                  constant: -horizontalPadding),
            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    // MARK: - Body

    private func setupBody(bodyView: NSView) {
        bodyContainer = NSView()
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(bodyContainer)
        bodyView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(bodyView)

        NSLayoutConstraint.activate([
            bodyContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            bodyContainer.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor,
                                                  constant: horizontalPadding),
            bodyContainer.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor,
                                                   constant: -horizontalPadding),

            bodyView.topAnchor.constraint(equalTo: bodyContainer.topAnchor,
                                          constant: bodyVerticalPadding),
            bodyView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            bodyView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor,
                                             constant: -bodyVerticalPadding),
        ])
    }

    // MARK: - Footer

    private func setupFooter() {
        footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(footerView)

        // 主按钮
        primaryButton = makeButton(title: primaryButtonTitle,
                                   style: primaryButtonStyle,
                                   isPrimary: true,
                                   action: #selector(primaryButtonClicked))
        // F1: 主按钮支持 Return 触发（键盘交互）
        primaryButton.keyEquivalent = "\r"
        footerView.addSubview(primaryButton)

        // 次按钮（可选）
        var constraints = [
            footerView.topAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            footerView.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            footerView.heightAnchor.constraint(equalToConstant: footerHeight),

            primaryButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor,
                                                    constant: -horizontalPadding),
            primaryButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            primaryButton.heightAnchor.constraint(equalToConstant: 24),
        ]

        // 兜底：footer 永远贴住窗口底边。正常测量下与内容链一致；测量偏差时
        // 优先保证按钮可见（defaultHigh 让位 instead of 把按钮裁出窗口外）
        let footerBottomPin = footerView.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor)
        footerBottomPin.priority = .defaultHigh
        constraints.append(footerBottomPin)

        if let secondaryTitle = secondaryButtonTitle {
            let secondary = makeButton(title: secondaryTitle,
                                       style: .plain,
                                       isPrimary: false,
                                       action: #selector(secondaryButtonClicked))
            // F1: 次按钮支持 Esc 触发（取消语义）
            secondary.keyEquivalent = "\u{1b}"
            footerView.addSubview(secondary)
            secondaryButton = secondary
            constraints.append(contentsOf: [
                secondary.trailingAnchor.constraint(equalTo: primaryButton.leadingAnchor,
                                                    constant: -8),
                secondary.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
                secondary.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
                secondary.heightAnchor.constraint(equalToConstant: 24),
            ])
        }

        NSLayoutConstraint.activate(constraints)
    }

    /// 创建按钮
    private func makeButton(title: String,
                            style: FFModalSheetButtonStyle,
                            isPrimary: Bool,
                            action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: isPrimary ? .semibold : .regular)

        // 任务 F11-2: 移除 FFGlassView .component 按钮背景，改用原生 bezelStyle=.rounded（v0.6.7）
        // .rounded bezel 已提供实体背景与圆角，无需额外玻璃包裹层。
        // 主按钮文字色按样式
        switch style {
        case .default:
            button.contentTintColor = .white
            // 主按钮叠加 accent 色 bezelColor（实体填充）
            button.bezelColor = FFAccent.current
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.white,
                             .font: FFDesign.Font.system(12, weight: .semibold)]
            )
        case .destructive:
            button.contentTintColor = .white
            // 危险按钮叠加红色 bezelColor（实体填充）
            button.bezelColor = NSColor.systemRed
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.white,
                             .font: FFDesign.Font.system(12, weight: .semibold)]
            )
        case .plain:
            button.contentTintColor = FFAccent.current
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.labelColor,
                             .font: FFDesign.Text.caption]
            )
        }

        return button
    }

    // MARK: - 布局计算

    /// 根据 body 内容计算并设置窗口最终大小。
    /// 两段式测量：先把窗口撑到足够大的已知尺寸并强制布局一次，让
    /// headerView/contentView 拿到真实 frame——若直接量 fittingSize，外部锚点
    /// frame 全为 0，body 高度被量小，窗口过矮会把 footer 按钮裁出可视区。
    private func layoutAndResize() {
        let established = NSSize(width: defaultWidth, height: 2000)
        self.setContentSize(established)
        contentView?.layoutSubtreeIfNeeded()

        // 计算 body 内容所需高度（fittingSize 包含所有约束的最小尺寸）
        let bodyHeight = bodyContainer.fittingSize.height
        let totalHeight = max(minContentHeight, headerHeight + bodyHeight + footerHeight)

        self.setContentSize(NSSize(width: defaultWidth, height: totalHeight))
        contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: - 按钮事件

    /// F2: 子类控制主按钮可用状态（如协议不支持时禁用连接）
    func setPrimaryButtonEnabled(_ enabled: Bool) {
        primaryButton.isEnabled = enabled
    }

    @objc private func closeButtonClicked() {
        cancel()
    }

    @objc private func primaryButtonClicked() {
        primaryAction()
        dismiss()
    }

    @objc private func secondaryButtonClicked() {
        // 先执行子类注入的次按钮语义（如真正取消后台任务），再关闭窗口。
        // secondaryAction 为 nil 时退化为原行为（仅关闭窗口），保持向后兼容。
        secondaryAction?()
        dismiss()
    }

    /// 取消关闭
    private func cancel() {
        dismiss()
    }

    // MARK: - 键盘交互（F1）

    /// Esc 键触发次按钮（取消）语义；无次按钮时关闭窗口。
    override func cancelOperation(_ sender: Any?) {
        if secondaryAction != nil || secondaryButton != nil {
            secondaryButtonClicked()
        } else {
            dismiss()
        }
    }

    // MARK: - 显示

    /// 以 sheet 形式附加到目标窗口。
    /// - Parameter initialFirstResponder: 弹出后获得焦点的视图（如输入框），nil 则用窗口默认。
    func beginSheetModal(for parentWindow: NSWindow, initialFirstResponder: NSView? = nil) {
        sheetParentWindow = parentWindow
        parentWindow.beginSheet(self, completionHandler: nil)
        if let firstResponder = initialFirstResponder {
            parentWindow.makeFirstResponder(firstResponder)
        }
    }

    /// 作为独立模态窗口显示（阻塞当前线程）
    func runModal() -> NSApplication.ModalResponse {
        return NSApp.runModal(for: self)
    }

    // MARK: - 关闭

    /// 结束弹窗：sheet 会话必须经宿主 endSheet 正规结束。
    /// 直接 close() 会在 macOS 27 上留下无效的 sheet 会话，使宿主窗口的
    /// 下一个 NSOpenPanel sheet 静默无法弹出（查重「浏览...」失效的根因）。
    private func dismiss() {
        if let parent = sheetParentWindow, parent.attachedSheet === self {
            parent.endSheet(self)
        } else {
            close()
        }
    }
}
