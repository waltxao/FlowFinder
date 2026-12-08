import AppKit

// MARK: - N07（2026-12-02）· 任意按钮数的现代模态 sheet
//
// 为什么需要它：`FFModalSheet` 的 footer 是「主 + 次」二分布局，而冲突解决需要
// 三个并列选项（跳过 / 保留两者 / 替换）。老实现用 `NSAlert` 拼三个按钮，
// 于是同一个应用里出现两种弹窗外观：NSAlert 的系统灰底 vs 其余 sheet 的连续曲率圆角。
// 这里把「N 个按钮」的布局抽出来，视觉与 `FFModalSheet` 同源
// （`FFDynamicBackgroundView` 实体底 + 12pt 连续曲率、header 40 / footer 56 / 边距 20、
// 按钮高 24 间距 8），语义色走 `FFAccent` / `systemRed`，不再出现 NSAlert。
//
// 按钮顺序约定：数组**语义顺序**（下标 0 = 最右 = 主按钮），与 NSAlert.addButton 一致。
struct FFChoiceSheetAction {
    let title: String
    let style: FFModalSheetButtonStyle
    let response: NSApplication.ModalResponse
    /// 回车触发（未指定时取下标 0）
    var isDefault: Bool = false
    /// Esc / 关闭钮触发（未指定时取最后一个）
    var isCancel: Bool = false

    init(title: String,
         style: FFModalSheetButtonStyle = .default,
         response: NSApplication.ModalResponse,
         isDefault: Bool = false,
         isCancel: Bool = false) {
        self.title = title
        self.style = style
        self.response = response
        self.isDefault = isDefault
        self.isCancel = isCancel
    }
}

final class FFChoiceSheet: NSWindow {

    // MARK: 度量（与 FFModalSheet 同源，改一处两处同步）

    // N07 步骤 2：度量改为转发 FFDesignTokens.Modal，消除与 FFModalSheet 的重复定义。
    static let defaultWidth = FFDesignTokens.Modal.width
    static let headerHeight = FFDesignTokens.Modal.headerHeight
    static let footerHeight = FFDesignTokens.Modal.footerHeight
    static let bodyVerticalPadding = FFDesignTokens.Modal.bodyVerticalPadding
    static let horizontalPadding = FFDesignTokens.Modal.horizontalPadding
    static let buttonHeight = FFDesignTokens.Modal.buttonHeight
    static let buttonSpacing = FFDesignTokens.Modal.buttonSpacing
    static let minButtonWidth = FFDesignTokens.Modal.minButtonWidth
    static let cornerRadius = FFDesignTokens.Modal.cornerRadius

    private let actions: [FFChoiceSheetAction]
    /// sheet 结束后回调（`beginSheetModal` 异步路径用它读回用户选择）
    var onResponse: ((NSApplication.ModalResponse) -> Void)?

    private var buttons: [NSButton] = []

    // MARK: - 测试观察口（N07：按钮语义不能只靠肉眼，需可断言）

    /// 按语义顺序返回按钮标题（下标 0 = 最右 = 主按钮）。
    var buttonTitlesForTesting: [String] { buttons.map(\.title) }
    /// 挂回车键的按钮下标。
    var defaultKeyIndexForTesting: Int? { buttons.firstIndex { $0.keyEquivalent == "\r" } }
    /// 挂 Esc 键的按钮下标。
    var cancelKeyIndexForTesting: Int? { buttons.firstIndex { $0.keyEquivalent == "\u{1b}" } }
    /// Esc / 关闭钮实际返回的响应码。
    var cancelResponseForTesting: NSApplication.ModalResponse { cancelResponse }
    private var bodyContainer: NSView!
    private var isModalRunning = false
    private weak var sheetParentWindow: NSWindow?

    init(title: String,
         message: String,
         accessoryView: NSView? = nil,
         actions: [FFChoiceSheetAction],
         width: CGFloat = FFChoiceSheet.defaultWidth) {
        precondition(!actions.isEmpty, "FFChoiceSheet 至少需要一个按钮")
        self.actions = actions
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: 200),
                   styleMask: [.titled, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        self.title = title
        self.isOpaque = true
        self.backgroundColor = .windowBackgroundColor
        self.isMovableByWindowBackground = true
        self.titlebarAppearsTransparent = true
        self.titleVisibility = .hidden
        self.hasShadow = true
        self.isReleasedWhenClosed = false
        setAccessibilityTitle(title)

        let container = FFDynamicBackgroundView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.fillCornerRadius = Self.cornerRadius
        self.contentView = container

        buildHeader(title: title)
        buildBody(message: message, accessoryView: accessoryView)
        buildFooter()
        layoutAndResize(width: width)
    }

    // MARK: - Header

    private func buildHeader(title: String) {
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(header)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleLabel)

        let close = NSButton()
        close.translatesAutoresizingMaskIntoConstraints = false
        close.bezelStyle = .inline
        close.isBordered = false
        close.imagePosition = .imageOnly
        close.image = FFIcon.template(.x, size: 12)
        close.contentTintColor = .secondaryLabelColor
        close.target = self
        close.action = #selector(closeTapped)
        close.toolTip = "关闭 (Esc)"
        close.setAccessibilityLabel("关闭")
        header.addSubview(close)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: contentView!.topAnchor),
            header.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: Self.horizontalPadding),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -Self.horizontalPadding),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 22),
            close.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    // MARK: - Body

    private func buildBody(message: String, accessoryView: NSView?) {
        bodyContainer = NSView()
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(bodyContainer)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(stack)

        let messageLabel = NSTextField(wrappingLabelWithString: message)
        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.isSelectable = false
        stack.addArrangedSubview(messageLabel)
        messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        if let accessory = accessoryView {
            accessory.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(accessory)
            accessory.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            bodyContainer.topAnchor.constraint(equalTo: contentView!.topAnchor, constant: Self.headerHeight),
            bodyContainer.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor, constant: Self.horizontalPadding),
            bodyContainer.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor, constant: -Self.horizontalPadding),

            stack.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: Self.bodyVerticalPadding),
            stack.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor, constant: -Self.bodyVerticalPadding),
        ])
    }

    // MARK: - Footer

    private func buildFooter() {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(footer)

        var constraints: [NSLayoutConstraint] = [
            footer.topAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            footer.heightAnchor.constraint(equalToConstant: Self.footerHeight),
        ]

        // 数组语义顺序：下标 0 在最右，向左依次排开（与 NSAlert 一致）。
        var trailingAnchor = footer.trailingAnchor
        var trailingConstant = -Self.horizontalPadding
        for (index, action) in actions.enumerated() {
            let button = makeButton(action: action, index: index)
            footer.addSubview(button)
            buttons.append(button)
            constraints.append(contentsOf: [
                button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: trailingConstant),
                button.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minButtonWidth),
                button.heightAnchor.constraint(equalToConstant: Self.buttonHeight),
            ])
            trailingAnchor = button.leadingAnchor
            trailingConstant = -Self.buttonSpacing
        }

        let footerBottomPin = footer.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor)
        footerBottomPin.priority = .defaultHigh
        constraints.append(footerBottomPin)
        NSLayoutConstraint.activate(constraints)
    }

    private func makeButton(action: FFChoiceSheetAction, index: Int) -> NSButton {
        let button = NSButton(title: action.title, target: self, action: #selector(actionTapped(_:)))
        button.tag = index
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 12, weight: action.style == .plain ? .regular : .semibold)
        switch action.style {
        case .default:
            button.bezelColor = FFAccent.current
            button.attributedTitle = NSAttributedString(string: action.title,
                                                        attributes: [.foregroundColor: NSColor.white,
                                                                     .font: FFDesign.Font.system(12, weight: .semibold)])
        case .destructive:
            button.bezelColor = NSColor.systemRed
            button.attributedTitle = NSAttributedString(string: action.title,
                                                        attributes: [.foregroundColor: NSColor.white,
                                                                     .font: FFDesign.Font.system(12, weight: .semibold)])
        case .plain:
            button.contentTintColor = FFAccent.current
            button.attributedTitle = NSAttributedString(string: action.title,
                                                        attributes: [.foregroundColor: NSColor.labelColor,
                                                                     .font: FFDesign.Text.caption])
        }
        // 一个 NSButton 只能挂一个 keyEquivalent。当「默认决策」与「取消决策」是同一个
        // 按钮时（冲突框：跳过既是回车也是 Esc），回车留在按钮上，Esc 交给窗口级
        // `cancelOperation(_:)` 处理 —— 否则 Esc 会把回车键覆盖掉，用户按回车毫无反应。
        let isDefault = action.isDefault || (index == 0 && !actions.contains { $0.isDefault })
        let cancelIndex = actions.firstIndex { $0.isCancel } ?? (actions.count - 1)
        if isDefault {
            button.keyEquivalent = "\r"
        } else if index == cancelIndex {
            button.keyEquivalent = "\u{1b}"
        }
        return button
    }

    // MARK: - 布局

    private func layoutAndResize(width: CGFloat) {
        setContentSize(NSSize(width: width, height: 2000))
        contentView?.layoutSubtreeIfNeeded()
        let bodyHeight = bodyContainer.fittingSize.height
        let total = Self.headerHeight + bodyHeight + Self.footerHeight
        setContentSize(NSSize(width: width, height: max(Self.footerHeight + Self.headerHeight + 44, total)))
        contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: - 交互

    @objc private func actionTapped(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag) else { return }
        dismiss(with: actions[sender.tag].response)
    }

    @objc private func closeTapped() {
        dismiss(with: cancelResponse)
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss(with: cancelResponse)
    }

    private var cancelResponse: NSApplication.ModalResponse {
        if let action = actions.first(where: { $0.isCancel }) { return action.response }
        return actions.last?.response ?? .cancel
    }

    // MARK: - 显示

    func beginSheetModal(for parentWindow: NSWindow, initialFirstResponder: NSView? = nil) {
        sheetParentWindow = parentWindow
        parentWindow.beginSheet(self) { [weak self] response in
            self?.onResponse?(response)
        }
        if let responder = initialFirstResponder {
            parentWindow.makeFirstResponder(responder)
        }
    }

    /// 同步模态：阻塞当前线程直到按钮命中（`NSAlert.runModal` 的等价替换）。
    func runModal() -> NSApplication.ModalResponse {
        makeKeyAndOrderFront(nil)
        isModalRunning = true
        let response = NSApp.runModal(for: self)
        isModalRunning = false
        return response
    }

    private func dismiss(with response: NSApplication.ModalResponse) {
        if let parent = sheetParentWindow, parent.attachedSheet === self {
            parent.endSheet(self, returnCode: response)
            return
        }
        if isModalRunning {
            NSApp.stopModal(withCode: response)
        }
        close()
        onResponse?(response)
    }
}