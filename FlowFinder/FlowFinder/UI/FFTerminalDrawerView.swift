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
final class FFTerminalDrawerView: NSView, FFRegionAware {

    var ffRegion: FFRegion { .panel }

    /// 关闭回调（由面板控制器把底坞偏移与避让复位）。
    var onRequestClose: (() -> Void)?

    private let terminalView: LocalProcessTerminalView
    private let headerBar = NSView()
    /// H04：抽屉顶端 0.5pt 分割线（终端底板与上方文件列表的硬边界）。
    private let separatorLine = NSView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let closeButton = FFCircleIconButton()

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
        layer?.backgroundColor = FFDesign.Terminal.background.cgColor
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.30
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: 5)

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
        closeButton.tooltipText = "关闭终端（⌘'）"
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(closeButton)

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

            pathLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            pathLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            pathLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),

            closeButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            closeButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            closeButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),

            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            terminalView.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])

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

    // MARK: - 测试钩子

    var isRunningForTesting: Bool { isRunning }
    var pathLabelTextForTesting: String { pathLabel.stringValue }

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
    /// 抽屉本体是否带朝上的柔和投影（浮起感，而不是被硬切一刀）。
    var hasTopShadowForTesting: Bool {
        guard let layer else { return false }
        return layer.shadowOpacity > 0.01 && layer.shadowRadius > 1 && layer.shadowOffset.height > 0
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
