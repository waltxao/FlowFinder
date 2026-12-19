import AppKit
import Combine

/// 批次 4：首次启动引导策略（纯函数，供测试）。
enum OnboardingPolicy {
    static func shouldShow(completed: Bool, isRunningTests: Bool, selfTest: Bool) -> Bool {
        !completed && !isRunningTests && !selfTest
    }

    static func permissionTitle(denied: Bool, timedOut: Bool = false) -> String {
        if denied { return "待授权" }
        return timedOut ? "待确认" : "已授权"
    }
}

/// 首次启动欢迎窗口：双栏用法 + 权限状态 + 三个快捷键。
/// 「开始使用」写入完成标记；「稍后再看」只关闭本次。
final class OnboardingWindowController: NSWindowController {

    static let shared = OnboardingWindowController()
    static let completedKey = "onboarding_completed"

    private let defaults: UserDefaults
    private var permissionLabels: [String: NSTextField] = [:]
    private var settingsButton: NSButton!
    /// W5-0.4：`⇄` 与主按钮的引用（用于订阅强调色切换实时刷新）。
    private var accentArrow: NSTextField?
    private var startPrimaryButton: NSButton?
    /// 强调色订阅（`FFAccentStore` 是 `@Published` 驱动）。
    private var accentCancellable: AnyCancellable?

    init(defaults: UserDefaults = .standard, center: Bool = true) {
        self.defaults = defaults
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 430),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "欢迎使用 FlowFinder"
        window.isReleasedWhenClosed = false
        // Wave 4B · W4B-3：**L5 独立浮窗升级为原生液态玻璃底壳**。
        //
        // 与 `FileInfoWindowController` 同一口径：窗口透明 + 系统玻璃材质
        // + 20pt 连续曲率圆角。可读性交给内容井，而不是把整窗涂成实心。
        // 标题栏保持可见（引导窗需要「欢迎使用 FlowFinder」这个身份），
        // 但外观与主窗玻璃底一致。
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        super.init(window: window)
        buildUI()
        if center { window.center() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showIfNeeded() {
        guard OnboardingPolicy.shouldShow(
            completed: defaults.bool(forKey: Self.completedKey),
            isRunningTests: MainWindowController.isRunningTests,
            selfTest: ProcessInfo.processInfo.environment["FF_SELFTEST"] == "1") else { return }
        show(force: true)
    }

    func show(force: Bool = false) {
        // L1 第三轴批 4：内容视图可能已被欢迎工具标签借走，先归还再弹引导窗。
        FFWelcomeToolPage.shared.detach()
        if !force, defaults.bool(forKey: Self.completedKey) { return }
        refreshPermissions()
        // **W9-0.3**：禁止裸 showWindow —— NSWindowController.showWindow 内部会 orderFront（必弹窗）。
        if let win = window { MainWindowController.presentWindowRespectingTestMode(win) }
        // **W9-0.3**：`NSApp.activate` 必须置于 `!isRunningTests` 保护内。
        if !MainWindowController.isRunningTests {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc func startUsing() {
        defaults.set(true, forKey: Self.completedKey)
        close()
    }

    @objc func later() {
        close()
    }

    @objc private func openPrivacySettings() {
        FFPermissionGate.openPrivacySettings(pane: "Privacy_AllFiles")
    }

    // MARK: - UI

    private func label(_ text: String, size: CGFloat, color: NSColor = .labelColor,
                       weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = FFDesign.Font.system( size, weight: weight)
        field.textColor = color
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        // 玻璃底壳（Wave 4B）：与主窗卡片同一材质族。
        let glassBacking = NSVisualEffectView()
        glassBacking.material = .hudWindow
        glassBacking.blendingMode = .behindWindow
        glassBacking.state = .active
        glassBacking.wantsLayer = true
        glassBacking.layer?.ff_applyContinuousCorner(FFGlassDialogMetrics.modalCornerRadius)
        glassBacking.layer?.masksToBounds = true
        glassBacking.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(glassBacking)
        NSLayoutConstraint.activate([
            glassBacking.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            glassBacking.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            glassBacking.topAnchor.constraint(equalTo: content.topAnchor),
            glassBacking.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        let brand = FFGradientLabelView(text: "FlowFinder",
                                        font: FFDesign.Font.system(22, weight: .bold))
        let version = label(FFBuildInfo.displayVersion, size: 11, color: .secondaryLabelColor)
        let lead = label("左右两栏各看一个位置，拖拽或按 ⌘⇧C / ⌘⇧X 把文件搬到另一栏。先确认下面三项权限，体验最完整。",
                         size: 13, color: .secondaryLabelColor)
        lead.lineBreakMode = .byWordWrapping
        lead.maximumNumberOfLines = 2

        // 双栏示意图
        let leftPane = miniPane()
        // **W5-0.4**：`⇄` 改读 `FFAccentStore.shared.color`（原本是静态 `.controlAccentColor`，
        // 用户切主题色时它不跟随，读起来像「这个窗口没参与主题」。）
        let arrow = label("⇄", size: 18, color: FFAccentStore.shared.color, weight: .semibold)
        accentArrow = arrow
        let rightPane = miniPane()
        let panes = NSStackView(views: [leftPane, arrow, rightPane])
        panes.orientation = .horizontal
        panes.alignment = .centerY
        panes.spacing = 8
        leftPane.widthAnchor.constraint(equalToConstant: 96).isActive = true
        rightPane.widthAnchor.constraint(equalToConstant: 96).isActive = true
        let paneCaption = label("双栏：拖到另一栏即搬运", size: 11, color: .secondaryLabelColor)

        let illustration = NSStackView(views: [panes, paneCaption])
        illustration.orientation = .vertical
        illustration.alignment = .centerX
        illustration.spacing = 8

        // 权限 + 快捷键
        let info = NSStackView()
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 5
        for title in ["桌面", "文稿", "下载"] {
            let status = label("已授权", size: 12, color: .systemGreen, weight: .semibold)
            permissionLabels[title] = status
            let row = NSStackView(views: [label(title, size: 12), status])
            row.orientation = .horizontal
            row.distribution = .equalSpacing
            row.widthAnchor.constraint(equalToConstant: 180).isActive = true
            info.addArrangedSubview(row)
        }
        info.setCustomSpacing(10, after: info.arrangedSubviews.last!)
        for (key, text) in [("⌘⇧C", "复制到另一栏"), ("⌘F", "搜索当前面板"), ("Space", "预览选中文件")] {
            // **W5-0.4**：键帽改用**动态语义色**，不再在 `init` 阶段固化 `textBackgroundColor`。
            //
            // 旧实现在这里取 `NSColor.textBackgroundColor` 的即时快照写进 layer：
            // 深色模式下那是 #FFFFFF，于是 3 枚快捷键帽变成白底白字 —— 100% 不可读。
            // 现在用 `labelColor.withAlphaComponent(0.08)`（深浅色都自动反相）+ 半透明描边，
            // 并走 `FFDynamicBackgroundView` 让 `updateLayer` 在外观切换时重新解析。
            let keyLabel = label(key, size: 11, color: .labelColor)
            keyLabel.alignment = .center
            keyLabel.wantsLayer = true
            keyLabel.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.08), in: keyLabel.effectiveAppearance)
            keyLabel.layer?.ff_applyContinuousCorner(4)
            keyLabel.layer?.borderWidth = 1
            keyLabel.layer?.borderColor = ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.5), in: keyLabel.effectiveAppearance)
            keyLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true
            let row = NSStackView(views: [keyLabel, label(text, size: 12)])
            row.orientation = .horizontal
            row.spacing = 8
            info.addArrangedSubview(row)
        }

        settingsButton = NSButton(title: "打开系统设置授权", target: self,
                                  action: #selector(openPrivacySettings))
        settingsButton.bezelStyle = .inline
        settingsButton.controlSize = .small
        settingsButton.font = FFDesign.Text.sm
        settingsButton.isHidden = true
        settingsButton.translatesAutoresizingMaskIntoConstraints = false

        let columns = NSStackView(views: [illustration, info])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.spacing = 28

        let later = NSButton(title: "稍后再看", target: self, action: #selector(later))
        later.bezelStyle = .inline
        later.isBordered = false
        later.font = FFDesign.Text.caption
        later.contentTintColor = .secondaryLabelColor
        // **W5-0.4**：主按钮改 **30pt 全胶囊强调色**（与 `FFGlassSheetHost` 完全一致）。
        //
        // 旧写法 `bezelStyle = .rounded` 是 AppKit 的传统小圆角按钮：高约 20pt、圆角 5pt，
        // 与全仓 30pt/999pt 胶囊契约明显不是一套东西 —— 在一屏玻璃底上尤其突兀。
        let start = NSButton(title: "开始使用", target: self, action: #selector(startUsing))
        start.isBordered = false
        start.wantsLayer = true
        start.keyEquivalent = "\r"
        start.font = FFDesign.Font.system(12.5, weight: .semibold)
        start.contentTintColor = .white
        start.layer?.ff_applyContinuousCorner(FFGlassDialogMetrics.buttonHeight / 2)
        start.layer?.backgroundColor = ffLayerColor(
            FFAccentStore.shared.color.withAlphaComponent(0.92), in: start.effectiveAppearance)
        startPrimaryButton = start
        let footer = NSView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(later)
        footer.addSubview(start)
        later.translatesAutoresizingMaskIntoConstraints = false
        start.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            footer.heightAnchor.constraint(equalToConstant: 30),
            later.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            later.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            start.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            start.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
            // W5-0.4：30pt 高 / 最小宽 76pt 胶囊契约。
            start.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.buttonHeight),
            start.widthAnchor.constraint(greaterThanOrEqualToConstant: FFGlassDialogMetrics.buttonMinWidth),
        ])

        let stack = NSStackView(views: [brand, version, lead, columns, settingsButton, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(2, after: brand)
        stack.setCustomSpacing(16, after: lead)
        stack.setCustomSpacing(14, after: columns)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            lead.widthAnchor.constraint(equalTo: stack.widthAnchor),
            columns.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        content.layoutSubtreeIfNeeded()
        let fitting = stack.fittingSize
        window?.setContentSize(NSSize(width: 560, height: fitting.height + 48))
        window?.center()

        // W5-0.4：订阅强调色切换 —— `⇄` 与主按钮底色必须 1 帧内跟上。
        accentCancellable = FFAccentStore.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let color = FFAccentStore.shared.color
                self.accentArrow?.textColor = color
                if let button = self.startPrimaryButton {
                    button.layer?.backgroundColor = ffLayerColor(
                        color.withAlphaComponent(0.92), in: button.effectiveAppearance)
                }
            }
    }

    /// 双栏示意图（W5-0.4：改动态语义色 + 3 条模拟文件行）。
    ///
    /// 旧实现同样在构建时固化 `controlBackgroundColor`，深色下变成两块刺眼纯白方块。
    /// 现在底色 `labelColor@0.05` + 描边 `separatorColor@0.45`，并加 3 条半透明横条
    /// （深浅双色都通透，读得出「这是两栏内容」而不是一块白板）。
    private func miniPane() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.05), in: view.effectiveAppearance)
        view.layer?.ff_applyContinuousCorner(8)
        view.layer?.borderWidth = 1
        view.layer?.borderColor = ffLayerColor(NSColor.separatorColor.withAlphaComponent(0.45), in: view.effectiveAppearance)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.heightAnchor.constraint(equalToConstant: 70).isActive = true

        // 3 条模拟文件行：让示意图读起来像「一栏内容」而不是空白方块。
        var previous: NSView?
        for index in 0..<3 {
            let line = NSView()
            line.wantsLayer = true
            line.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.10), in: view.effectiveAppearance)
            line.layer?.ff_applyContinuousCorner(2)
            line.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(line)
            NSLayoutConstraint.activate([
                line.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
                line.trailingAnchor.constraint(equalTo: view.trailingAnchor,
                                               constant: index == 2 ? -30 : -8),
                line.heightAnchor.constraint(equalToConstant: 6),
            ])
            if let previous {
                line.topAnchor.constraint(equalTo: previous.bottomAnchor, constant: 8).isActive = true
            } else {
                line.topAnchor.constraint(equalTo: view.topAnchor, constant: 10).isActive = true
            }
            previous = line
        }
        return view
    }

    private func refreshPermissions() {
        FFPermissionGate.shared.recheck { [weak self] report in
            guard let self else { return }
            let denied = Set(report.denied.map(\.title))
            for (title, label) in self.permissionLabels {
                let isDenied = denied.contains(title)
                let pending = !isDenied && report.timedOut
                label.stringValue = OnboardingPolicy.permissionTitle(denied: isDenied, timedOut: pending)
                label.textColor = (isDenied || pending) ? .systemOrange : .systemGreen
            }
            self.settingsButton.isHidden = !report.needsAttention
        }
    }
}
