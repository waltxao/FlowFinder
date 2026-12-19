import AppKit
import SwiftTerm

/// v0.8.1 Task 4.3 · 内嵌终端抽屉（架构 §2.4「内置快捷终端抽屉（PTY Drawer）」）。
///
/// 形态：贴在面板卡片底部、高 `FFDockLayoutContract.terminalDrawerHeight`（136pt）；
/// 打开时底坞整体上移到 `dockBottomOffset(terminalOpen: true)`（= 144pt），
/// 文件列表的双避让由 `bottomOverlayInset(for:terminalOpen:)` 统一加 136pt 得到。
///
/// G06 起底层换成 SwiftTerm 的 `LocalProcessTerminalView`：真正的 ANSI 终端模拟器
/// （256 色 / 光标移动 / Tab 补全 / 上下键历史 / vim·htop·fzf 全屏 TUI 都能跑），
/// 替掉原先「openpty + posix_spawn + 只读 NSTextView + 手写转义剥离」那套伪终端。
/// 手写的 `sanitize` 正则与 `FFPTYSession` 一并退役——转义序列由模拟器自己解释，
/// 不再需要把控制字节当垃圾字符串剥掉。
/// P2-9：顶栏左侧的拖拽调高把手（上下拖动调整终端高度）。
private final class FFTerminalResizeHandleView: NSView {
    var onDragDelta: ((CGFloat) -> Void)?
    private var lastWindowY: CGFloat?
    private let grip = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        grip.image = FFIcon.template(.rows3, size: 12)
        grip.contentTintColor = FFDesign.Terminal.headerLabel
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grip)
        NSLayoutConstraint.activate([
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.centerYAnchor.constraint(equalTo: centerYAnchor),
            grip.widthAnchor.constraint(equalToConstant: 14),
            grip.heightAnchor.constraint(equalToConstant: 14),
        ])
    }
    required init?(coder: NSCoder) { fatalError("FFTerminalResizeHandleView 不支持 IB 初始化") }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseDown(with event: NSEvent) { lastWindowY = event.locationInWindow.y }
    override func mouseDragged(with event: NSEvent) {
        guard let last = lastWindowY else { return }
        let y = event.locationInWindow.y
        lastWindowY = y
        let delta = y - last
        if abs(delta) > 0.001 { onDragDelta?(delta) }
    }
    override func mouseUp(with event: NSEvent) { lastWindowY = nil }
}

final class FFTerminalDrawerView: NSView, FFRegionAware {

    var ffRegion: FFRegion { .panel }

    /// 关闭回调（由面板控制器把底坞偏移与避让复位）。
    var onRequestClose: (() -> Void)?

    /// P2-9：可拖拽调高的范围（默认仍为契约 136pt，向上拖高到 320pt 上限）。
    static let minPreferredHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight
    static let maxPreferredHeight: CGFloat = 320
    /// P2-9：抽屉底部圆角收紧到 12pt（小于面板圆角 16pt），底板不再压住卡片底角描边。
    static let bottomCornerRadius: CGFloat = 12

    /// 当前偏好高度；控制器把它写入抽屉的高度约束并联动避让/底坞偏移。
    private(set) var preferredHeight: CGFloat = FFDockLayoutContract.terminalDrawerHeight
    /// 拖拽调高回调（参数为夹紧后的新高度）。
    var onRequestHeightChange: ((CGFloat) -> Void)?

    private let terminalView: LocalProcessTerminalView
    private let headerBar = NSView()
    /// H04：抽屉顶端 0.5pt 分割线（终端底板与上方文件列表的硬边界）。
    private let separatorLine = NSView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let closeButton = FFCircleIconButton()
    private let clearButton = FFCircleIconButton()
    private let popoutButton = FFCircleIconButton()
    private let resizeHandle = FFTerminalResizeHandleView()
    /// P2-9：底板独立圆角层（与投影层分离：投影层保持 masksToBounds=false，底板层可裁底角）。
    private let backgroundPlateLayer = CALayer()

    /// H04：一体化顶栏高度（28pt）。此前是 16pt 透明条，路径文字直接压在列表上撞字。
    static let headerBarHeight: CGFloat = 28
    /// H04：顶端分割线厚度。
    static let separatorHeight: CGFloat = 0.5

    /// 当前目录（标题行显示，也用于会话启动与切目录）。
    private(set) var currentDirectory: String = ""
    private(set) var isRunning = false

    override init(frame frameRect: NSRect) {
        // v1.11.2 的 `LocalProcessTerminalView` 只有 `init(frame:)`；
        // 字体与启动选项（256 色 + 回滚 2000 行）都在 super.init 之后写入。
        terminalView = LocalProcessTerminalView(frame: .zero)
        super.init(frame: frameRect)
        applyTerminalOptions()
        setupUI()
        // 默认收起：抽屉由 setTerminalDrawerOpen 显式打开，
        // 不在 init 里保证的话，谁把 frame 传进来它就默认可见了。
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("FFTerminalDrawerView 不支持 IB 初始化") }

    /// 终端启动选项：xterm 256 色语义 + 回滚 2000 行（够翻一屏命令历史，又不至于吃内存）。
    private func applyTerminalOptions() {
        terminalView.font = FFDesign.Text.mono
        var options = TerminalOptions.default
        options.termName = "xterm-256color"
        options.scrollback = 2000
        terminalView.terminal.options = options
        // 回滚行数是 Buffer 的独立参数，只写 options 不会重建已有 buffer。
        terminalView.terminal.buffer.changeHistorySize(2000)
    }

    deinit {
        // 进程还活着必须先收掉，否则抽屉销毁后 shell 变孤儿继续占着 PTY。
        if isRunning { terminalView.terminate() }
    }

    // MARK: - 构建

    private func setupUI() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        // H04：抽屉本体就是终端底板（深色），顶栏与终端主体同色系无缝衔接；
        // 上投影让抽屉像「从卡片底部浮起的一层」，而不是列表被硬切掉一块。
        // P2-9：本层保持透明 + 不裁切（承载阴影）；深色底板改由 backgroundPlateLayer 绘制并收紧底角。
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = false
        backgroundPlateLayer.backgroundColor = FFDesign.Terminal.background.cgColor
        backgroundPlateLayer.masksToBounds = true
        backgroundPlateLayer.ff_applyContinuousCorner(Self.bottomCornerRadius)
        // AppKit 默认非翻转坐标：minY 两侧即底部两角；只圆底角，顶边仍与列表硬切线对齐。
        backgroundPlateLayer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer?.insertSublayer(backgroundPlateLayer, at: 0)
        // Plan 10B-Fix · T2：投影改走全仓唯一 4 级海拔的 **L3 悬浮浮层**。
        //
        // 旧写法 `shadowOffset.height = 5`（**正数**）在 AppKit 层坐标里是「影往上」——
        // 抽屉的影子浮在它自己头顶，光看起来从下面打上来，与全窗 12 点钟顶光相反。
        // 现在取 `FFCardOptics.ambient(.floating)`：色温随外观（深色纯黑 / 浅色冷蓝灰）、
        // offset.height 为负（影往下），半径与本仓所有浮层同档。
        applyDockElevationShadow()

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        // H04 真缺陷根因：此前 headerBar 无 wantsLayer / 无 backgroundColor ——
        // 16pt 的路径文字直接压在文件列表最后几行上，字叠字完全读不出来。
        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = FFDesign.Terminal.headerBackground.cgColor
        addSubview(headerBar)

        separatorLine.translatesAutoresizingMaskIntoConstraints = false
        separatorLine.wantsLayer = true
        separatorLine.layer?.backgroundColor = FFDesign.Terminal.separator.cgColor
        addSubview(separatorLine)

        pathLabel.font = FFDesign.Text.sm
        pathLabel.textColor = FFDesign.Terminal.headerLabel
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(pathLabel)

        closeButton.setCompact(true)
        closeButton.setIcon(.x)
        closeButton.appearance = NSAppearance(named: .darkAqua)
        closeButton.tooltipText = "关闭终端（⌘'）"
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(closeButton)

        // P2-9：清屏 / 外开两枚紧凑圆钮（沿用关闭钮的深色外观与命中尺寸）。
        for button in [clearButton, popoutButton] {
            button.setCompact(true)
            button.appearance = NSAppearance(named: .darkAqua)
            button.translatesAutoresizingMaskIntoConstraints = false
            headerBar.addSubview(button)
        }
        clearButton.setIcon(.trash2)
        clearButton.tooltipText = "清屏"
        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.setAccessibilityLabel("清屏")
        popoutButton.setIcon(.arrowUpRight)
        popoutButton.tooltipText = "在终端 App 中打开当前目录"
        popoutButton.target = self
        popoutButton.action = #selector(popoutTapped)
        popoutButton.setAccessibilityLabel("在终端 App 中打开当前目录")

        // P2-9：顶栏左侧拖拽把手 —— 上下拖动调高抽屉（136–320pt）。
        resizeHandle.translatesAutoresizingMaskIntoConstraints = false
        resizeHandle.toolTip = "上下拖动调整终端高度"
        resizeHandle.onDragDelta = { [weak self] delta in
            guard let self else { return }
            let next = min(max(self.preferredHeight + delta, Self.minPreferredHeight), Self.maxPreferredHeight)
            guard abs(next - self.preferredHeight) > 0.01 else { return }
            self.preferredHeight = next
            self.onRequestHeightChange?(next)
        }
        headerBar.addSubview(resizeHandle)

        // 终端配色用固定深底浅字（FFDesign.Terminal）：.clear 背景会透出 SwiftTerm 自己的
        // 黑底，而 .labelColor 在浅色主题下解析成近黑 —— 黑底黑字，输出完全看不见。
        terminalView.nativeBackgroundColor = FFDesign.Terminal.background
        terminalView.nativeForegroundColor = FFDesign.Terminal.foreground
        terminalView.processDelegate = self
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)

        NSLayoutConstraint.activate([
            // H04：顶栏改成 28pt 通栏一体条（贴满抽屉上沿），不再是浮在中间的 16pt 透明条。
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: Self.headerBarHeight),

            // 0.5pt 分割线：顶栏与终端主体之间的硬边界（对齐设计稿的 1px hairline）。
            separatorLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            separatorLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorLine.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            separatorLine.heightAnchor.constraint(equalToConstant: Self.separatorHeight),

            resizeHandle.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 4),
            resizeHandle.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            resizeHandle.widthAnchor.constraint(equalToConstant: 22),
            resizeHandle.heightAnchor.constraint(equalToConstant: 24),

            pathLabel.leadingAnchor.constraint(equalTo: resizeHandle.trailingAnchor, constant: 2),
            pathLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            pathLabel.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -6),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            closeButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            closeButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            popoutButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            popoutButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            popoutButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            popoutButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            clearButton.trailingAnchor.constraint(equalTo: popoutButton.leadingAnchor, constant: -4),
            clearButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            clearButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),

            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            terminalView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])

        // P2-9：顶栏控件在抽屉初始化宽度为 0（隐藏 / 尚未布局）时不能触发 required 约束冲突 ——
        // 否则 Auto Layout 会随机断开约束并波及其它视图的布局。把把手 / 三个圆钮 / 路径标签
        // 相关的内部水平约束降为 defaultHigh：正常宽度完全满足，0 宽过渡帧可安静让路。
        let flexibleControls: [NSView] = [resizeHandle, pathLabel, clearButton, popoutButton]
        for view in flexibleControls {
            for c in view.constraints where c.firstAttribute == .width || c.firstAttribute == .height {
                c.priority = .defaultHigh
            }
        }
        for c in headerBar.constraints {
            let first = c.firstItem as? NSView
            let second = c.secondItem as? NSView
            if flexibleControls.contains(where: { $0 === first || $0 === second }) {
                c.priority = .defaultHigh
            }
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("内置终端")
    }

    // MARK: - 开合

    /// 打开抽屉并把会话切到 `directory`。
    func open(at directory: String) {
        currentDirectory = directory
        pathLabel.stringValue = directory
        isHidden = false
        if !isRunning {
            startShell(at: directory)
        } else {
            sendChangeDirectory(directory)
        }
        window?.makeFirstResponder(terminalView)
    }

    /// 收起抽屉（**不**结束 shell：再打开还是同一个会话，目录与历史都在）。
    func close() {
        isHidden = true
    }

    /// 切换工作区目录时同步（抽屉打开状态下才会真的发 cd）。
    func syncDirectory(_ directory: String) {
        currentDirectory = directory
        pathLabel.stringValue = directory
        guard !isHidden else { return }
        sendChangeDirectory(directory)
    }

    // MARK: - 会话

    /// 起用户自己的 `$SHELL`（登录 shell），初始目录为当前焦点卡目录。
    private func startShell(at directory: String) {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        terminalView.startProcess(executable: shell,
                                  args: ["-l"],
                                  environment: nil,
                                  execName: nil,
                                  currentDirectory: directory.isEmpty ? nil : directory)
        isRunning = true
    }

    /// 发一次 `cd`。用单引号包裹并转义内部单引号，路径里有空格/引号也不会被词法拆开。
    private func sendChangeDirectory(_ directory: String) {
        guard isRunning else { return }
        let command = "cd " + Self.shellQuote(directory) + "\n"
        terminalView.process.send(data: Array(command.utf8)[...])
    }

    /// POSIX shell 单引号转义：`it's` → `'it'\''s'`。
    static func shellQuote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    @objc private func closeTapped() {
        onRequestClose?()
    }

    /// P2-9：清屏（等价于终端里执行 clear：清显示区 + 回滚区并把光标归位）。
    @objc private func clearTapped() { clearScreen() }
    func clearScreen() {
        guard isRunning else { return }
        let sequence = "\u{001B}[2J\u{001B}[3J\u{001B}[H"
        terminalView.process.send(data: Array(sequence.utf8)[...])
    }

    /// P2-9：在当前目录用系统 Terminal.app 外开一个独立终端窗口。
    @objc private func popoutTapped() { openExternally() }
    func openExternally() {
        let directory = currentDirectory.isEmpty ? NSHomeDirectory() : currentDirectory
        let url = URL(fileURLWithPath: directory)
        if let terminalApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.open([url], withApplicationAt: terminalApp,
                                    configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if error != nil { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        } else {
            // 极少数环境没有 Terminal.app：安全降级为在访达中显示当前目录。
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// Plan 10B-Fix · T2：深浅色切换后重算投影色温（layer CGColor 是死值）。
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyDockElevationShadow()
    }

    override func layout() {
        super.layout()
        let actions = ScopedCAActionDisabler()
        backgroundPlateLayer.frame = bounds
        actions.commit()
        updateDockShadowPath()
    }

    // MARK: - 测试钩子

    var isRunningForTesting: Bool { isRunning }
    var pathLabelTextForTesting: String { pathLabel.stringValue }
    var closeButtonAppearanceNameForTesting: NSAppearance.Name? { closeButton.appearance?.name }
    // P2-9 测试钩子
    var preferredHeightForTesting: CGFloat { preferredHeight }
    var bottomCornerRadiusForTesting: CGFloat { Self.bottomCornerRadius }
    var backgroundPlateCornerRadiusForTesting: CGFloat { backgroundPlateLayer.cornerRadius }
    var backgroundPlateMaskedCornersForTesting: CACornerMask { backgroundPlateLayer.maskedCorners }
    var clearButtonForTesting: NSButton { clearButton }
    var popoutButtonForTesting: NSButton { popoutButton }
    func simulateHeightDragForTesting(_ delta: CGFloat) { resizeHandle.onDragDelta?(delta) }

    // MARK: - H04 顶栏可读性钩子

    /// 顶栏高度（设计值 28pt，此前 16pt 透明条）。
    var headerBarHeightForTesting: CGFloat {
        headerBar.constraints.first { $0.firstAttribute == .height }?.constant
            ?? headerBar.frame.height
    }
    /// 顶栏是否真的是**不透明底**（wantsLayer + 底色 alpha ≥ 0.99）。
    /// 透明条正是「路径文字压在列表上撞字」的根因，这条钩子把它钉死。
    var headerBarIsOpaqueForTesting: Bool {
        guard headerBar.wantsLayer, let color = headerBar.layer?.backgroundColor,
              let resolved = NSColor(cgColor: color) else { return false }
        return resolved.alphaComponent >= 0.99
    }
    /// 顶栏底色（供断言它属于终端深色系而不是列表浅色系）。
    var headerBarColorForTesting: NSColor? {
        headerBar.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    }
    /// 顶栏与终端主体之间那条 0.5pt 分割线。
    var separatorHeightForTesting: CGFloat {
        separatorLine.constraints.first { $0.firstAttribute == .height }?.constant
            ?? separatorLine.frame.height
    }
    /// 分割线是否真的可见（有底色且 alpha ≥ 0.5）。
    var separatorIsVisibleForTesting: Bool {
        guard separatorLine.wantsLayer, let color = separatorLine.layer?.backgroundColor,
              let resolved = NSColor(cgColor: color) else { return false }
        return resolved.alphaComponent >= 0.5
    }
    /// Plan 10B-Fix · T2：把抽屉投影钉到 L3 海拔（唯一光源 = 12 点钟顶光，影永远向下）。
    ///
    /// 必须在 init 与 `viewDidChangeEffectiveAppearance` 两处都调用 —— layer 上的
    /// CGColor 是赋值当刻解析出的死值，切深浅色后不重算就会停在旧色温上。
    func applyDockElevationShadow() {
        guard let layer else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ambient = FFCardOptics.ambient(.floating, isDark: isDark)
        let contact = FFCardOptics.contact(.floating, isDark: isDark)
        // 抽屉贴在卡片底部：只吃 Ambient 那一层的向下影（Contact 的 1pt 贴地影会与
        // 卡片自身的底部投影叠成两层硬边）。半径取 L3，偏移取负（向下）。
        layer.shadowColor = ambient.color.cgColor
        layer.shadowOpacity = ambient.opacity * 0.62
        layer.shadowRadius = ambient.radius
        layer.shadowOffset = ambient.offset
        updateDockShadowPath()
        _ = contact
    }

    /// C4：给阴影层明确 CGPath，避免 CoreAnimation 离屏 alpha 扫描（零 shadowPath）。
    private func updateDockShadowPath() {
        guard let layer, bounds.width > 1, bounds.height > 1 else { return }
        let actions = ScopedCAActionDisabler()
        defer { actions.commit() }
        layer.shadowPath = FFContinuousCornerPath.cgPath(in: bounds, cornerRadius: Self.bottomCornerRadius)
    }

    /// 抽屉本体是否带**向下**的柔和投影（浮起感，而不是被硬切一刀）。
    ///
    /// Plan 10B-Fix · T2 契约反转：旧断言要求 `shadowOffset.height > 0`（AppKit 层坐标里
    /// 那是**影往上**，与全窗 12 点钟顶光相反）。现在统一为负值 —— 影永远落在抽屉下方。
    var hasTopShadowForTesting: Bool {
        guard let layer else { return false }
        return layer.shadowOpacity > 0.01 && layer.shadowRadius > 1 && layer.shadowOffset.height < 0
    }
    /// 终端当前的前景/底色（真值取自 SwiftTerm 视图，不是令牌常量）。
    var terminalColorsForTesting: (foreground: NSColor, background: NSColor) {
        (terminalView.nativeForegroundColor, terminalView.nativeBackgroundColor)
    }
    /// 强制解析 Auto Layout，让 `terminalView` 拿到真实尺寸。
    ///
    /// 没有窗口宿主时约束不会自动生效，`terminalView.frame` 仍是 `.zero`，
    /// SwiftTerm 会把行列钳到 1×2 —— 屏幕缓冲区只有两列，输出全被截掉。
    func layoutForTesting() {
        layoutSubtreeIfNeeded()
        terminalView.layoutSubtreeIfNeeded()
    }
    /// 把一行命令直接送进 PTY（等价于用户在终端里敲完回车）。
    func sendForTesting(_ text: String) {
        guard isRunning else { return }
        layoutForTesting()
        terminalView.process.send(data: Array(text.utf8)[...])
    }

    /// 屏幕上的可见文本（按行拼接）。用于断言命令输出真的进了模拟器。
    var visibleTextForTesting: String {
        layoutForTesting()
        guard let terminal = terminalView.terminal else { return "" }
        var rows: [String] = []
        for row in 0..<terminal.rows {
            guard let line = terminal.getLine(row: row) else { continue }
            rows.append(line.translateToString(trimRight: true))
        }
        return rows.joined(separator: "\n")
    }

}

// MARK: - LocalProcessTerminalViewDelegate

extension FFTerminalDrawerView: LocalProcessTerminalViewDelegate {

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
        // 尺寸由 SwiftTerm 自己按 view 边界换算，不需要外部再算列宽行高。
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // 终端标题（OSC 0/2）只映射到标题行的当前目录后缀，不改窗口标题。
        guard !title.isEmpty, title != pathLabel.stringValue else { return }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        // shell 报 cwd（OSC 7）时同步标题行，`cd` 之后路径立刻跟着变。
        guard let directory, !directory.isEmpty else { return }
        currentDirectory = directory
        pathLabel.stringValue = directory
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        isRunning = false
        let status = exitCode.map(String.init) ?? "未知"
        pathLabel.stringValue = "[进程已退出，status=\(status)]"
    }
}
