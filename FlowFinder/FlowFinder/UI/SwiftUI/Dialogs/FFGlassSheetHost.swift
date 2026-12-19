import SwiftUI
import AppKit
import Combine

/// 主按钮样式（Wave 4C：随旧壳删除后保留，`FFGlassDialogActionSpec` 仍用它）。
enum FFGlassSheetButtonStyle {
    case `default`    // accent 色
    case destructive  // 红色
    case plain        // 普通次要按钮
}

/// 闭包持有盒：用于在 `super.init` 前构造占位闭包，`super.init` 后再注入依赖 self 的逻辑。
/// 解决 Swift 6 严格模式禁止在 `super.init` 前向 escaping 闭包捕获 self 的问题。
final class FFClosureBox {
    var closure: (() -> Void)?
}

/// Wave 4C · W4C-3：**L2 工作表的 AppKit 宿主桥**（唯一允许的桥接方案）。
///
/// 为什么还需要一个 AppKit 宿主：`TagSelectorDialog` / `ConnectServerDialog` /
/// `FFQuickOrganizeSheet` 三个类内部是大量 AppKit 交互（`NSSearchField`、流式胶囊、
/// 颜色选择行、计划预览表），且有既有单测直接断言它们的子视图与 layer。
/// 全部改写成纯 SwiftUI 会作废那批断言，收益为零。
///
/// 它与被删掉的换皮旧壳的**根本差别**：
///   · 旧壳：老 `NSWindow` + `.titled` 实体背景 + 24pt `bezelStyle = .rounded` 按钮 + 静态 `FFAccent.current`；
///   · 本类：透明窗口 + 原生 `.glassEffect(.regular)` 玻璃底 + **30pt 全胶囊按钮** + 订阅 `FFAccentStore.shared`。
/// 也就是说：**材质、圆角、按钮契约、强调色响应式**全部与 SwiftUI 侧 `FFGlassSheet` 同规格，
/// 只是外壳由 AppKit 承载以便复用既有内容视图。
class FFGlassSheetHost: NSPanel {

    /// 次按钮（如「取消」）的自定义行为。
    var secondaryAction: (() -> Void)?

    private let sheetTitle: String
    private let bodyView: NSView
    private let primaryTitle: String
    private let primaryIsDestructive: Bool
    private let primaryAction: () -> Void

    private var bodyContainer: NSView!
    private var footerBar: NSView!
    private var primaryButton: NSButton!
    private var secondaryButton: NSButton?
    private weak var sheetParentWindow: NSWindow?
    private weak var attachedParentWindow: NSWindow?
    /// 强调色订阅（Combine：`FFAccentStore` 是 `@Published` 驱动，没有自定义 Notification）。
    private var accentCancellable: AnyCancellable?

    private let contentWidth: CGFloat = 460

    init(title: String,
         bodyView: NSView,
         primaryButton: (title: String, isDestructive: Bool),
         secondaryButton: String?,
         primaryAction: @escaping () -> Void) {
        self.sheetTitle = title
        self.bodyView = bodyView
        self.primaryTitle = primaryButton.title
        self.primaryIsDestructive = primaryButton.isDestructive
        self.primaryAction = primaryAction
        super.init(contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
                   styleMask: [.borderless, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        // W4C-3：**必须设置 `title`**。
        //
        // 无边框窗口不显示标题栏，但 `NSWindow.title` 仍是窗口的语义标识 ——
        // 辅助功能、窗口菜单、`FFMenuContractTests` 都靠它核对「对话框叫什么」。
        // 换壳时漏掉它，就等于把「能连上服务器」这件事从可访问性层面抹掉了。
        self.title = title
        setAccessibilityTitle(title)
        // 透明窗口：玻璃材质的前提（旧壳用的是实体背景，那是两回事）。
        isOpaque = false
        backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.001)
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        level = .modalPanel
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.ff_applyContinuousCorner(FFGlassDialogMetrics.modalCornerRadius)
        glass.layer?.masksToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        contentView = glass

        buildHeader()
        buildBody()
        buildFooter(secondaryTitle: secondaryButton)
        layoutAndFit()
        observeAccent()
    }

    required init?(coder: NSCoder) { fatalError("FFGlassSheetHost 不支持 IB 初始化") }

    deinit {
        accentCancellable?.cancel()
        if let parent = attachedParentWindow { parent.removeChildWindow(self) }
    }

    override var canBecomeKey: Bool { true }

    // MARK: - 构建

    private func buildHeader() {
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(header)

        let titleLabel = NSTextField(labelWithString: sheetTitle)
        // 15pt Semibold —— 与 SwiftUI 侧 `FFGlassSheet` 顶栏同规格。
        titleLabel.font = FFDesign.Font.system(FFGlassDialogMetrics.titleFontSize, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(titleLabel)

        let close = NSButton()
        close.title = ""
        close.isBordered = false
        close.bezelStyle = .inline
        // 走统一图标层（只有 FFIcon / FFStandardLocationIcon / FFIconInk
        // 这三个文件允许直接构造符号图像）。
        close.image = FFIcon.template(.x, size: 10)
        close.contentTintColor = .secondaryLabelColor
        close.target = self
        close.action = #selector(cancel)
        close.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(close)

        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            header.topAnchor.constraint(equalTo: contentView!.topAnchor),
            header.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.sheetHeaderHeight),

            titleLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
            titleLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),

            close.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -20),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: FFGlassDialogMetrics.sheetCloseButtonSide),
            close.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.sheetCloseButtonSide),
        ])
    }

    private func buildBody() {
        bodyView.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(bodyView)
        NSLayoutConstraint.activate([
            bodyView.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor, constant: 20),
            bodyView.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor, constant: -20),
            bodyView.topAnchor.constraint(equalTo: contentView!.topAnchor,
                                          constant: FFGlassDialogMetrics.sheetHeaderHeight + 12),
        ])
        bodyContainer = bodyView
    }

    private func buildFooter(secondaryTitle: String?) {
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        contentView?.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: contentView!.bottomAnchor),
            footer.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.sheetFooterHeight),
            bodyView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
        ])

        let primary = makeCapsuleButton(title: primaryTitle,
                                        isPrimary: true,
                                        isDestructive: primaryIsDestructive,
                                        action: #selector(primaryTapped))
        footer.addSubview(primary)
        primaryButton = primary

        var constraints: [NSLayoutConstraint] = [
            primary.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20),
            primary.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
        ]

        if let secondaryTitle {
            let secondary = makeCapsuleButton(title: secondaryTitle,
                                              isPrimary: false,
                                              isDestructive: false,
                                              action: #selector(secondaryTapped))
            footer.addSubview(secondary)
            secondaryButton = secondary
            constraints += [
                secondary.trailingAnchor.constraint(equalTo: primary.leadingAnchor,
                                                    constant: -FFGlassDialogMetrics.buttonSpacing),
                secondary.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        footerBar = footer
    }

    /// 30pt 全胶囊按钮（Plan 10D 契约：高 30 / 999pt 圆角 / 最小宽 76 / 间距 8）。
    private func makeCapsuleButton(title: String,
                                   isPrimary: Bool,
                                   isDestructive: Bool,
                                   action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.isBordered = false
        button.wantsLayer = true
        button.font = FFDesign.Font.system(12, weight: .medium)
        button.contentTintColor = (isPrimary || isDestructive) ? .white : .labelColor
        // 连续曲率（禁裸 `cornerRadius` 赋值）。
        button.layer?.ff_applyContinuousCorner(FFGlassDialogMetrics.buttonHeight / 2)
        button.layer?.cornerCurve = .continuous
        button.layer?.backgroundColor = capsuleFill(isPrimary: isPrimary,
                                                    isDestructive: isDestructive).cgColor
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.buttonHeight),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: FFGlassDialogMetrics.buttonMinWidth),
        ])
        return button
    }

    private func capsuleFill(isPrimary: Bool, isDestructive: Bool) -> NSColor {
        // 走统一色彩真源（禁止在就地写裸颜色字面量）。
        if isDestructive { return FFDesign.Color.srgb(1, 59/255, 48/255, alpha: 0.92) }
        if isPrimary { return FFAccentStore.shared.color.withAlphaComponent(0.92) }
        return NSColor.primaryFill(isDark: effectiveIsDark)
    }

    private var effectiveIsDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// 订阅强调色：切色 1 帧内同步主按钮（旧壳是静态 `FFAccent.current`，切色不跟）。
    private func observeAccent() {
        accentCancellable = FFAccentStore.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.primaryButton?.layer?.backgroundColor =
                    self.capsuleFill(isPrimary: true, isDestructive: self.primaryIsDestructive).cgColor
            }
    }

    private func layoutAndFit() {
        contentView?.layoutSubtreeIfNeeded()
        let fitting = contentView?.fittingSize ?? NSSize(width: contentWidth, height: 320)
        setContentSize(NSSize(width: max(contentWidth, fitting.width),
                              height: max(200, fitting.height)))
        center()
    }

    // MARK: - 呈现

    func beginSheetModal(for parentWindow: NSWindow) {
        sheetParentWindow = parentWindow
        parentWindow.beginSheet(self)
    }

    @discardableResult
    func runModal() -> NSApplication.ModalResponse {
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow,
           parent !== self, parent.isVisible, parent.isOnActiveSpace {
            parent.addChildWindow(self, ordered: .above)
            attachedParentWindow = parent
        }
        return NSApp.runModal(for: self)
    }

    // MARK: - 动作

    @objc private func primaryTapped() {
        primaryAction()
        dismiss()
    }

    @objc private func secondaryTapped() {
        secondaryAction?()
        dismiss()
    }

    @objc private func cancel() {
        secondaryAction?()
        dismiss()
    }

    override func cancelOperation(_ sender: Any?) { cancel() }

    func setPrimaryButtonEnabled(_ enabled: Bool) { primaryButton?.isEnabled = enabled }

    private func dismiss() {
        if let parent = attachedParentWindow {
            parent.removeChildWindow(self)
            attachedParentWindow = nil
        }
        if let parent = sheetParentWindow, parent.attachedSheet === self {
            parent.endSheet(self)
        } else {
            NSApp.stopModal(withCode: .cancel)
            orderOut(nil)
        }
    }
}

private extension NSColor {
    static func primaryFill(isDark: Bool) -> NSColor {
        isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)
    }
}
