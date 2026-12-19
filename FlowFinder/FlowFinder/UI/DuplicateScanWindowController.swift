import Cocoa
import Combine

// MARK: - DuplicateOpaqueContainerView

// FFOpaqueContainerView 已提取到 FFCommon.swift（统一实体背景容器）
// 原 DuplicateOpaqueContainerView 已由 FFOpaqueContainerView 替代

// MARK: - DuplicateScanWindowController

/// 重复文件扫描窗口控制器：720x560，工具栏+选项条+分栏(左列表+右预览)+操作栏+任务栏
/// 任务 F11-2: 窗口实体背景（windowBackgroundColor），移除 FFGlassView 透明玻璃架构（v0.6.7）。
/// 各栏（工具栏/操作栏/任务栏/选项条）改为实体 controlBackgroundColor，内容清晰可读。
public class DuplicateScanWindowController: NSWindowController {

    public static let shared = DuplicateScanWindowController()

    /// ⌘W 命中查重窗口时关闭自身，而不是落到主窗口的标签逻辑。
    @objc func menuCloseTab(_ sender: Any?) {
        close()
    }

    // MARK: - UI 引用

    private var pathField: NSTextField!
    /// 当前选中的扫描路径 URL（与 pathField 显示同步）
    /// internal 供查重删除→浏览回归测试驱动（与 T10 任务 internal 先例一致）
    var selectedURL: URL?
    private var browseButton: NSButton!
    private var startButton: NSButton!
    private var stopButton: NSButton!
    /// 选项条控件
    private var scanModeSegmented: NSSegmentedControl!
    private var fileTypePopup: NSPopUpButton!
    private var minSizePopup: NSPopUpButton!
    /// 结果列表区
    private var resultsScrollView: NSScrollView!
    private var resultsStack: NSStackView!
    private var sectionHeader: NSTextField!
    private var sectionHeaderContainer: NSView!
    private var emptyStateView: NSView!
    private var emptyStateTitleLabel: NSTextField!
    /// 预览面板
    private var previewPanel: DuplicatePreviewPanel!
    /// 操作栏
    private var summaryLabel: NSTextField!
    private var selectionCountLabel: NSTextField!
    private var spaceLabel: NSTextField!
    private var clearSelectionButton: NSButton!
    private var confirmDeleteButton: NSButton!
    /// 任务栏
    private var progressIndicator: NSProgressIndicator!
    private var statusLabel: NSTextField!
    private var progressPercentLabel: NSTextField!

    // MARK: - 数据

    private var duplicateGroups: [FFDuplicateGroup] = []
    private var groupViews: [DuplicateGroupView] = []
    /// 所有待删除的文件路径（跨组汇总）
    private var allDeleteFilePaths: Set<String> = []
    private var selectDuplicatesButton: NSButton!
    /// 所有可释放空间
    private var totalReleasableSpace: UInt64 = 0
    /// internal 供回归测试轮询扫描状态
    var isScanning = false
    private var scanTaskID: String?
    private var hasScanned = false

    /// 窗口最小尺寸：旧值 600×400 实测把结果区挤到看不见、底部按钮压到工具栏下（R4-30）
    static let minWindowSize = NSSize(width: 720, height: 480)

    var isEmptyStateForTesting: Bool { !(emptyStateView?.isHidden ?? true) }
    var primaryActionTitleForTesting: String { startButton?.title ?? "" }
    var groupCountForTesting: Int { duplicateGroups.count }
    var statusTextForTesting: String { statusLabel?.stringValue ?? "" }
    var scanTaskIDForTesting: String? { scanTaskID }
    var pathFieldForTesting: NSTextField? { pathField }
    var resultsScrollSizeForTesting: NSSize { resultsScrollView?.frame.size ?? .zero }

    private override init(window: NSWindow?) {
        super.init(window: window)
    }

    private convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = FFNaming.duplicateScanBase
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = Self.minWindowSize
        window.center()
        window.setFrameAutosaveName("DuplicateScanWindow")
        self.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let window = window else { return }

        // 任务 F11-2: 窗口实体背景（v0.6.7）
        // 移除透明窗口配置（isOpaque=false + backgroundColor=.clear），改为实体窗口背景。
        window.isOpaque = true
        window.backgroundColor = NSColor.windowBackgroundColor
        window.hasShadow = true

        // ===== 顶部工具栏（路径标签+输入框+浏览+开始/停止） =====
        let toolbar = makeToolbar()
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        // ===== 选项条（按内容匹配/包含子目录/按文件名匹配 + 文件类型 popup） =====
        let optionsStrip = makeOptionsStrip()
        optionsStrip.translatesAutoresizingMaskIntoConstraints = false

        // 条件卡片：路径/浏览/开始停止 + 扫描方式/类型/最小大小合成一张卡片
        let conditionsCard = makeSolidContainer(cornerRadius: FFVisualTokens.Radius.card)
        conditionsCard.layer?.borderWidth = 1
        (conditionsCard as? FFSolidSurfaceView)?.borderColor = .separatorColor
        conditionsCard.translatesAutoresizingMaskIntoConstraints = false
        (toolbar as? FFSolidSurfaceView)?.surfaceColor = .clear
        (optionsStrip as? FFSolidSurfaceView)?.surfaceColor = .clear
        conditionsCard.addSubview(toolbar)
        conditionsCard.addSubview(optionsStrip)

        // ===== 中部分栏内容（左列表+右预览） =====
        // 左侧结果列表区
        let resultsPane = NSView()
        resultsPane.translatesAutoresizingMaskIntoConstraints = false
        resultsPane.wantsLayer = true
        resultsPane.layer?.backgroundColor = NSColor.clear.cgColor

        sectionHeader = NSTextField(labelWithString: "就绪")
        sectionHeader.font = FFDesign.Text.sm
        sectionHeader.textColor = NSColor.secondaryLabelColor
        sectionHeader.translatesAutoresizingMaskIntoConstraints = false

        // 任务 F11-2: sectionHeader 容器实体背景（替代 FFGlassView .component，v0.6.7）
        sectionHeaderContainer = makeSolidContainer()
        sectionHeaderContainer.translatesAutoresizingMaskIntoConstraints = false
        sectionHeaderContainer.addSubview(sectionHeader)

        resultsScrollView = NSScrollView()
        resultsScrollView.hasVerticalScroller = true
        resultsScrollView.autohidesScrollers = true
        resultsScrollView.drawsBackground = false
        resultsScrollView.translatesAutoresizingMaskIntoConstraints = false

        resultsStack = NSStackView()
        resultsStack.orientation = .vertical
        resultsStack.spacing = 8
        resultsStack.detachesHiddenViews = false
        resultsStack.translatesAutoresizingMaskIntoConstraints = false
        resultsStack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        resultsScrollView.documentView = resultsStack

        emptyStateView = makeResultsEmptyStateView()

        resultsPane.addSubview(sectionHeaderContainer)
        resultsPane.addSubview(resultsScrollView)
        resultsPane.addSubview(emptyStateView)

        // 任务 F11-2: 右侧预览面板实体背景（替代 FFGlassView .panel .headerView，v0.6.7）
        // 保留 10pt 圆角卡片样式，背景色为系统动态 controlBackgroundColor。
        previewPanel = DuplicatePreviewPanel(frame: .zero)
        previewPanel.translatesAutoresizingMaskIntoConstraints = false
        let previewContainer = makeSolidContainer(cornerRadius: FFVisualTokens.Radius.card)
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewPanel)

        // 主分栏视图
        let splitView = NSSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.wantsLayer = true
        splitView.layer?.backgroundColor = NSColor.clear.cgColor
        splitView.addArrangedSubview(resultsPane)
        splitView.addArrangedSubview(previewContainer)

        // ===== 底部操作栏 =====
        let actionbar = makeActionbar()
        actionbar.translatesAutoresizingMaskIntoConstraints = false

        // ===== 任务栏（进度条+状态） =====
        let taskbar = makeTaskbar()
        taskbar.translatesAutoresizingMaskIntoConstraints = false

        // 组装主容器（实体背景）
        let mainContainer = NSView()
        mainContainer.translatesAutoresizingMaskIntoConstraints = false
        mainContainer.addSubview(conditionsCard)
        mainContainer.addSubview(splitView)
        mainContainer.addSubview(actionbar)
        mainContainer.addSubview(taskbar)
        mainContainer.appearance = NSApp.effectiveAppearance

        NSLayoutConstraint.activate([
            // 条件卡片（两行：路径/按钮 + 扫描条件）
            conditionsCard.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor, constant: 12),
            conditionsCard.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor, constant: -12),
            conditionsCard.topAnchor.constraint(equalTo: mainContainer.topAnchor, constant: 8),
            conditionsCard.heightAnchor.constraint(equalToConstant: 68),

            toolbar.leadingAnchor.constraint(equalTo: conditionsCard.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: conditionsCard.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: conditionsCard.topAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: 36),

            optionsStrip.leadingAnchor.constraint(equalTo: conditionsCard.leadingAnchor),
            optionsStrip.trailingAnchor.constraint(equalTo: conditionsCard.trailingAnchor),
            optionsStrip.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            optionsStrip.bottomAnchor.constraint(equalTo: conditionsCard.bottomAnchor),

            // 分栏内容
            splitView.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: conditionsCard.bottomAnchor, constant: 8),
            splitView.bottomAnchor.constraint(equalTo: actionbar.topAnchor),

            // 操作栏
            actionbar.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            actionbar.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            actionbar.bottomAnchor.constraint(equalTo: taskbar.topAnchor),
            actionbar.heightAnchor.constraint(equalToConstant: 48),

            // 任务栏
            taskbar.leadingAnchor.constraint(equalTo: mainContainer.leadingAnchor),
            taskbar.trailingAnchor.constraint(equalTo: mainContainer.trailingAnchor),
            taskbar.bottomAnchor.constraint(equalTo: mainContainer.bottomAnchor),
            taskbar.heightAnchor.constraint(equalToConstant: 28),

            // 预览面板宽度 240pt
            previewContainer.widthAnchor.constraint(equalToConstant: 240),
        ])

        // 结果区内部约束
        NSLayoutConstraint.activate([
            sectionHeaderContainer.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            sectionHeaderContainer.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            sectionHeaderContainer.topAnchor.constraint(equalTo: resultsPane.topAnchor),
            sectionHeaderContainer.heightAnchor.constraint(equalToConstant: 22),
            sectionHeader.leadingAnchor.constraint(equalTo: sectionHeaderContainer.leadingAnchor, constant: 12),
            sectionHeader.centerYAnchor.constraint(equalTo: sectionHeaderContainer.centerYAnchor),

            resultsScrollView.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            resultsScrollView.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            resultsScrollView.topAnchor.constraint(equalTo: sectionHeaderContainer.bottomAnchor),
            resultsScrollView.bottomAnchor.constraint(equalTo: resultsPane.bottomAnchor),

            emptyStateView.leadingAnchor.constraint(equalTo: resultsPane.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: resultsPane.trailingAnchor),
            emptyStateView.topAnchor.constraint(equalTo: resultsPane.topAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: resultsPane.bottomAnchor),

            resultsStack.leadingAnchor.constraint(equalTo: resultsScrollView.contentView.leadingAnchor),
            resultsStack.trailingAnchor.constraint(equalTo: resultsScrollView.contentView.trailingAnchor),
            resultsStack.topAnchor.constraint(equalTo: resultsScrollView.contentView.topAnchor),
            resultsStack.widthAnchor.constraint(equalTo: resultsScrollView.contentView.widthAnchor),

            previewPanel.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewPanel.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewPanel.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewPanel.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
        ])

        splitView.setPosition(720 - 240, ofDividerAt: 0)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 1)

        // 任务 F11-2: 实体背景容器（替代 NSGlassEffectView/NSVisualEffectView 透明架构，v0.6.7）
        let containerView = FFSolidSurfaceView(color: .windowBackgroundColor)
        containerView.translatesAutoresizingMaskIntoConstraints = false

        // 修复：窗口使用 .fullSizeContentView + titlebarAppearsTransparent=true，
        // 由于 FFOpaqueContainerView 的 isOpaque=true，safeAreaLayoutGuide 可能不提供正确的顶部 inset，
        // 导致工具栏被红绿灯按钮遮挡。通过 additionalSafeAreaInsets 手动补充顶部安全区域间距。
        containerView.additionalSafeAreaInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)

        containerView.addSubview(mainContainer)
        NSLayoutConstraint.activate([
            mainContainer.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            mainContainer.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            // 问题18: 窗口使用 .fullSizeContentView + 透明标题栏，内容从 y=0 开始会被红绿灯按钮遮挡。
            // 使用 safeAreaLayoutGuide 让主容器从红绿灯下方开始，避免工具栏被遮挡。
            mainContainer.topAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.topAnchor),
            mainContainer.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        window.contentView = containerView
        updateEmptyState()
    }

    private func makeResultsEmptyStateView() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true

        let icon = NSImageView()
        icon.image = FFIcon.template(.scanSearch, size: 40)
        icon.contentTintColor = .tertiaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "还没有扫描结果")
        title.font = FFVisualTokens.Font.emptyTitle
        title.textColor = .labelColor
        title.alignment = .center
        emptyStateTitleLabel = title

        let subtitle = NSTextField(wrappingLabelWithString: "选择扫描路径和条件，然后开始查找重复文件。")
        subtitle.font = FFDesign.Text.caption
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center
        subtitle.maximumNumberOfLines = 2
        subtitle.preferredMaxLayoutWidth = 320

        let scanButton = NSButton(title: "开始扫描", target: self, action: #selector(startScan))
        scanButton.bezelStyle = .rounded
        scanButton.controlSize = .large
        scanButton.keyEquivalent = "\r"
        scanButton.bezelColor = FFAccent.current

        let stack = NSStackView(views: [icon, title, subtitle, scanButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(4, after: title)
        stack.setCustomSpacing(18, after: subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 40),
            icon.heightAnchor.constraint(equalToConstant: 40),
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -32),
        ])
        return container
    }

    private func updateEmptyState() {
        guard emptyStateView != nil else { return }
        let shouldShow = duplicateGroups.isEmpty && !isScanning
        emptyStateView.isHidden = !shouldShow
        sectionHeaderContainer.isHidden = shouldShow
        resultsScrollView.isHidden = shouldShow
        emptyStateTitleLabel.stringValue = hasScanned ? "没有发现重复文件" : "还没有扫描结果"
    }

    // MARK: - 任务 F11-2: 实体背景容器工厂（v0.6.7）

    /// 创建实体背景 NSView 容器（替代 FFGlassView .panel/.component）。
    /// - Parameter cornerRadius: 圆角（默认 0；卡片样式传 8/10 等）
    /// - Returns: isOpaque=true 的 NSView，背景色为系统动态 controlBackgroundColor。
    /// 工具栏/操作栏/任务栏/选项条使用 controlBackgroundColor（比 windowBackgroundColor 略亮，
    /// 与系统 NSBox/工具栏视觉一致）；卡片式预览面板同理。
    private func makeSolidContainer(cornerRadius: CGFloat = 0) -> NSView {
        let view = FFSolidSurfaceView(color: .controlBackgroundColor)
        view.layer?.ff_applyContinuousCorner(cornerRadius)
        view.layer?.cornerCurve = .continuous
        // 不设置 masksToBounds：避免裁剪容器内内容
        return view
    }

    /// 构建顶部工具栏（实体背景 controlBackgroundColor，36pt 高）（v0.6.7）
    /// 布局：扫描路径: label + 等宽路径输入框（260px）+ 浏览... + spacer + 开始扫描（accent）+ 停止
    private func makeToolbar() -> NSView {
        // 任务 F11-2: 实体背景容器（替代 FFGlassView .panel .headerView，v0.6.7）
        let toolbar = makeSolidContainer()

        let pathLabel = NSTextField(labelWithString: "扫描路径:")
        pathLabel.font = FFDesign.Text.caption
        pathLabel.textColor = NSColor.secondaryLabelColor
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        // 路径文本框：等宽字体 11pt，260px 宽，只读显示
        pathField = NSTextField(string: FileManager.default.homeDirectoryForCurrentUser.path)
        pathField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        pathField.textColor = NSColor.labelColor
        // 只读展示就不该长得像输入框：去掉描边与底色，靠「浏览…」改值（R4-30）
        pathField.isBezeled = false
        pathField.drawsBackground = false
        pathField.isEditable = false
        pathField.isSelectable = true
        pathField.lineBreakMode = .byTruncatingMiddle
        pathField.toolTip = pathField.stringValue
        pathField.translatesAutoresizingMaskIntoConstraints = false
        selectedURL = FileManager.default.homeDirectoryForCurrentUser

        browseButton = NSButton(title: "浏览…", target: self, action: #selector(browseClicked))
        browseButton.bezelStyle = .rounded
        browseButton.controlSize = .small
        browseButton.translatesAutoresizingMaskIntoConstraints = false

        startButton = NSButton(title: "开始扫描", target: self, action: #selector(startScan))
        // 空态中心 CTA 才是默认按钮；顶部入口保持普通按钮，避免双默认键冲突
        startButton.bezelStyle = .rounded
        startButton.controlSize = .small
        startButton.translatesAutoresizingMaskIntoConstraints = false

        stopButton = NSButton(title: "停止", target: self, action: #selector(cancelScan))
        stopButton.bezelStyle = .rounded
        stopButton.controlSize = .small
        stopButton.isEnabled = false
        stopButton.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [pathLabel, pathField, browseButton, NSView(), startButton, stopButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        toolbar.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: toolbar.centerYAnchor),
            pathField.widthAnchor.constraint(equalToConstant: 260),
        ])
        return toolbar
    }

    /// 构建选项条（实体背景 controlBackgroundColor，32pt 高）（v0.6.7）
    /// 布局：扫描方式: segmented（按内容/按名称）+ 文件类型: popup + 最小大小: popup
    private func makeOptionsStrip() -> NSView {
        // 任务 F11-2: 实体背景容器（替代 FFGlassView .component，v0.6.7）
        let strip = makeSolidContainer()

        let modeLabel = NSTextField(labelWithString: "扫描方式:")
        modeLabel.font = FFDesign.Text.caption
        modeLabel.textColor = NSColor.labelColor
        modeLabel.translatesAutoresizingMaskIntoConstraints = false

        scanModeSegmented = NSSegmentedControl(labels: ["按内容", "按名称"], trackingMode: .selectOne, target: self, action: nil)
        scanModeSegmented.controlSize = .small
        scanModeSegmented.selectedSegment = 0
        scanModeSegmented.translatesAutoresizingMaskIntoConstraints = false

        let typeLabel = NSTextField(labelWithString: "文件类型:")
        typeLabel.font = FFDesign.Text.caption
        typeLabel.textColor = NSColor.labelColor
        typeLabel.translatesAutoresizingMaskIntoConstraints = false

        fileTypePopup = NSPopUpButton()
        fileTypePopup.addItems(withTitles: ["全部", "图片", "视频", "文档", "音频"])
        fileTypePopup.controlSize = .small
        fileTypePopup.translatesAutoresizingMaskIntoConstraints = false

        let minSizeLabel = NSTextField(labelWithString: "最小大小:")
        minSizeLabel.font = FFDesign.Text.caption
        minSizeLabel.textColor = NSColor.labelColor
        minSizeLabel.translatesAutoresizingMaskIntoConstraints = false

        minSizePopup = NSPopUpButton()
        minSizePopup.addItems(withTitles: ["任意", "1 KB", "100 KB", "1 MB", "10 MB"])
        minSizePopup.controlSize = .small
        minSizePopup.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [modeLabel, scanModeSegmented, typeLabel, fileTypePopup, minSizeLabel, minSizePopup, NSView()])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: strip.centerYAnchor),
        ])
        return strip
    }

    /// 构建操作栏（实体背景 controlBackgroundColor，48pt 高）（v0.6.7）
    /// 布局：已选择 N 个文件待删除 + spacer + 可释放 X MB + 取消选择 + 确认删除（红色 accent）
    private func makeActionbar() -> NSView {
        // 任务 F11-2: 实体背景容器（替代 FFGlassView .panel .headerView，v0.6.7）
        let bar = makeSolidContainer()

        summaryLabel = NSTextField(labelWithString: "0 组 · 0 个文件")
        summaryLabel.font = FFDesign.Font.system(12, weight: .medium)
        summaryLabel.textColor = NSColor.labelColor
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        selectionCountLabel = NSTextField(labelWithString: "已选择 0 个文件待删除")
        selectionCountLabel.font = FFDesign.Text.caption
        selectionCountLabel.textColor = NSColor.secondaryLabelColor
        selectionCountLabel.translatesAutoresizingMaskIntoConstraints = false

        spaceLabel = NSTextField(labelWithString: "可释放 0 KB")
        spaceLabel.font = FFDesign.Text.baseSemibold
        spaceLabel.textColor = NSColor.systemGreen
        spaceLabel.translatesAutoresizingMaskIntoConstraints = false

        selectDuplicatesButton = NSButton(title: "选择重复项", target: self, action: #selector(selectDuplicatesForDeletion))
        selectDuplicatesButton.bezelStyle = .rounded
        selectDuplicatesButton.controlSize = .small
        selectDuplicatesButton.isEnabled = false
        selectDuplicatesButton.translatesAutoresizingMaskIntoConstraints = false

        clearSelectionButton = NSButton(title: "取消选择", target: self, action: #selector(clearSelection))
        clearSelectionButton.bezelStyle = .rounded
        clearSelectionButton.controlSize = .small
        clearSelectionButton.isEnabled = false
        clearSelectionButton.translatesAutoresizingMaskIntoConstraints = false

        confirmDeleteButton = NSButton(title: "确认删除", target: self, action: #selector(deleteSelected))
        confirmDeleteButton.bezelStyle = .rounded
        confirmDeleteButton.controlSize = .small
        confirmDeleteButton.isEnabled = false
        // 红色危险按钮：systemRed bezelColor 填充
        confirmDeleteButton.bezelColor = NSColor.systemRed
        confirmDeleteButton.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [summaryLabel, selectionCountLabel, NSView(), spaceLabel,
                                        selectDuplicatesButton, clearSelectionButton, confirmDeleteButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        return bar
    }

    /// 构建任务栏（实体背景 controlBackgroundColor，28pt 高）（v0.6.7）
    /// 布局：状态文字 + 进度条 + 百分比（等宽数字）
    private func makeTaskbar() -> NSView {
        // 任务 F11-2: 实体背景容器（替代 FFGlassView .component，v0.6.7）
        let bar = makeSolidContainer()

        progressIndicator = NSProgressIndicator()
        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 100
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false

        statusLabel = NSTextField(labelWithString: "就绪")
        statusLabel.font = FFDesign.Text.sm
        statusLabel.textColor = NSColor.secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        progressPercentLabel = NSTextField(labelWithString: "0%")
        progressPercentLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        progressPercentLabel.textColor = NSColor.secondaryLabelColor
        progressPercentLabel.alignment = .right
        progressPercentLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [statusLabel, progressIndicator, progressPercentLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            progressIndicator.heightAnchor.constraint(equalToConstant: 10),
            progressPercentLabel.widthAnchor.constraint(equalToConstant: 36),
        ])
        return bar
    }

    // MARK: - Public API

    public func showWindow() {
        // L1 第三轴批 1：内容视图可能已被工具标签借走，先归还再弹独立窗。
        FFDuplicateScanToolPage.shared.detach()
        // **W9-0.3**：统一离屏收口。
        if let win = window { MainWindowController.presentWindowRespectingTestMode(win) }
    }

    /// L1 第三轴批 1：工具标签页复用内容视图时预填扫描路径（不弹独立窗）。
    func prepareScanPath(_ path: String) {
        guard !path.isEmpty, pathField != nil else { return }
        setScanPath(URL(fileURLWithPath: path))
    }

    /// 打开扫描窗口并预填当前目录（来自活动面板）。
    public func showWindow(scanPath: String) {
        FFDuplicateScanToolPage.shared.detach()
        // 先加载窗口，pathField 在 windowDidLoad 后才存在。
        _ = self.window   // **W9-0.3**：仅触发加载，不弹窗
        if !isScanning {
            resetResultsForNewSession()
        }
        if !scanPath.isEmpty, pathField != nil {
            setScanPath(URL(fileURLWithPath: scanPath))
        }
        if let win = window { MainWindowController.presentWindowRespectingTestMode(win) }
    }

    /// 同步扫描路径选中值与只读展示：字段被截断时靠 tooltip 看全路径（R4-30）
    private func setScanPath(_ url: URL) {
        selectedURL = url
        pathField.stringValue = url.path
        pathField.toolTip = url.path
    }

    private func resetResultsForNewSession() {
        duplicateGroups = []
        allDeleteFilePaths = []
        totalReleasableSpace = 0
        groupViews.forEach { $0.removeFromSuperview() }
        groupViews = []
        hasScanned = false
        sectionHeader.stringValue = "就绪"
        statusLabel.stringValue = "就绪"
        progressIndicator.doubleValue = 0
        progressPercentLabel.stringValue = "0%"
        previewPanel.showEmptyState()
        updateActionbar()
        updateEmptyState()
    }

    // MARK: - Actions

    @objc private func browseClicked() {
        // 诊断：宿主窗口若残留未脱离的 sheet，新的 beginSheetModal 会静默失效
        FFDebug.log("browseClicked attachedSheet=\(String(describing: window?.attachedSheet)) isScanning=\(isScanning) selectedURL=\(String(describing: selectedURL))")
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        openPanel.allowsMultipleSelection = false
        openPanel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = openPanel.url {
                self?.setScanPath(url)
            }
        }
    }

    @objc private func startScan() {
        // 一次只允许一个扫描：并发请求会共用 UI 状态并留下无人收尾的任务（R4-02）。
        guard !isScanning, let url = selectedURL else { return }
        let path = url.path

        isScanning = true
        hasScanned = false
        duplicateGroups = []
        allDeleteFilePaths = []
        totalReleasableSpace = 0
        groupViews.forEach { $0.removeFromSuperview() }
        groupViews = []
        previewPanel.showEmptyState()
        updateEmptyState()
        startButton.isEnabled = false
        stopButton.isEnabled = true
        confirmDeleteButton.isEnabled = false
        clearSelectionButton.isEnabled = false
        progressIndicator.doubleValue = 0
        progressPercentLabel.stringValue = "0%"
        statusLabel.stringValue = "扫描中…"
        sectionHeader.stringValue = "扫描中…"

        let taskID = "dedup-\(UUID().uuidString)"
        scanTaskID = taskID
        FFTaskService.shared.upsert(FFTask(id: taskID, title: "重复文件扫描", detail: path,
                                           completedBytes: 0, totalBytes: 0,
                                           state: .running, startedAt: Date(),
                                           locationPath: path))
        // 让任务面板的「取消任务」真的能停掉这次扫描，而不是点击静默无效（R4-23）。
        FFTaskService.shared.setCancelHandler(for: taskID) { [weak self] in
            self?.cancelScan()
        }

        DuplicateScanBridge.shared.scanDuplicates(
            path: path,
            // SearchBridge 的 C 跳板已经把进度/分组回调切到主线程；这里再套一层
            // main.async 会把它们排到 completion 之后——收尾先落账、迟到的进度再把
            // 任务改回 .running，状态栏也谎报「找到 0 个重复组」（R4-02）。
            progressHandler: { [weak self] scanned, total in
                let progress = total > 0 ? Double(scanned) / Double(total) * 100 : 0
                self?.progressIndicator.doubleValue = progress
                self?.progressPercentLabel.stringValue = "\(Int(progress))%"
                self?.statusLabel.stringValue = "已扫描 \(scanned) / \(total) 个文件"
                self?.updateScanTask(id: taskID, completed: Int64(scanned),
                                     total: Int64(total), state: .running)
            },
            groupHandler: { [weak self] group in
                guard let self = self else { return }
                self.duplicateGroups.append(group)
                self.addGroupView(group)
                self.updateSectionHeader()
            },
            completion: { [weak self] error in
                DispatchQueue.main.async {
                    self?.isScanning = false
                    self?.startButton.isEnabled = true
                    self?.stopButton.isEnabled = false
                    self?.confirmDeleteButton.isEnabled = !(self?.allDeleteFilePaths.isEmpty ?? true)
                    self?.clearSelectionButton.isEnabled = !(self?.allDeleteFilePaths.isEmpty ?? true)

                    if let error = error {
                        self?.statusLabel.stringValue = "错误: \(error.localizedDescription)"
                        self?.finishScanTask(id: taskID, state: .failed(error.localizedDescription))
                    } else {
                        let count = self?.duplicateGroups.count ?? 0
                        self?.hasScanned = true
                        self?.statusLabel.stringValue = "完成，找到 \(count) 个重复组"
                        self?.progressPercentLabel.stringValue = "100%"
                        self?.finishScanTask(id: taskID, state: .finished)
                    }
                    self?.updateSectionHeader()
                    self?.updateActionbar()
                    self?.updateEmptyState()
                }
            }
        )
    }

    private func updateScanTask(id: String, completed: Int64, total: Int64, state: FFTaskState) {
        guard var task = FFTaskService.shared.tasks.first(where: { $0.id == id }) else { return }
        task.completedBytes = completed
        task.totalBytes = max(task.totalBytes, total)
        task.state = state
        FFTaskService.shared.upsert(task)
    }

    private func finishScanTask(id: String, state: FFTaskState) {
        guard var task = FFTaskService.shared.tasks.first(where: { $0.id == id }) else { return }
        if task.totalBytes > 0 {
            task.completedBytes = task.totalBytes
        }
        task.state = state
        FFTaskService.shared.upsert(task)
    }

    @objc private func cancelScan() {
        DuplicateScanBridge.shared.cancelScan()
        isScanning = false
        hasScanned = false
        startButton.isEnabled = true
        stopButton.isEnabled = false
        statusLabel.stringValue = "已取消扫描"
        updateEmptyState()
        if let id = scanTaskID,
           var task = FFTaskService.shared.tasks.first(where: { $0.id == id }) {
            task.state = .cancelled
            FFTaskService.shared.upsert(task)
        }
    }

    /// 用户显式请求：每组保留第一项，其余加入待删除。默认扫描结果仍然零勾选。
    @objc func selectDuplicatesForDeletion() {
        for groupView in groupViews {
            groupView.markAllButFirstForDeletion()
        }
    }

    @objc private func clearSelection() {
        allDeleteFilePaths = []
        totalReleasableSpace = 0
        // 重置所有组视图的选中状态（保留第一项）
        for groupView in groupViews {
            // 触发重置：通过重新构建组视图
            let group = groupView.getGroup()
            let index = groupViews.firstIndex(where: { $0 === groupView })
            if let index = index {
                groupView.removeFromSuperview()
                let newView = DuplicateGroupView(group: group)
                newView.delegate = self
                groupViews[index] = newView
                resultsStack.insertArrangedSubview(newView, at: index)
                constrainGroupView(newView)
            }
        }
        updateActionbar()
    }

    @objc private func deleteSelected() {
        guard !allDeleteFilePaths.isEmpty else { return }

        // 任务 T12: 统一走 DeleteConfirmDialog.confirmDelete（全应用唯一确认入口），
        // 业务差异（批量数量 + 永久删除语义）通过 message/confirmButtonTitle 参数传入。
        DeleteConfirmDialog.confirmDelete(
            fileCount: allDeleteFilePaths.count,
            window: window,
            message: "确定要永久删除 \(allDeleteFilePaths.count) 个重复文件吗？此操作无法撤销。",
            confirmButtonTitle: "永久删除",
            isPermanent: true
        ) { [weak self] in
            self?.performDelete()
        }
    }

    private func performDelete() {
        let files = Array(allDeleteFilePaths)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var deletedCount = 0
            var errors: [String] = []

            for path in files {
                do {
                    try CoreBridge.shared.deleteFile(path: path)
                    deletedCount += 1
                } catch {
                    errors.append("\(path): \(error.localizedDescription)")
                }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.allDeleteFilePaths = []
                self.totalReleasableSpace = 0
                self.updateActionbar()
                if !errors.isEmpty {
                    self.presentDeleteErrors(errors, deletedCount: deletedCount)
                }
                // 重新扫描以刷新结果
                self.startScan()
            }
        }
    }

    private func presentDeleteErrors(_ errors: [String], deletedCount: Int) {
        // Wave 4A · W4A-2.2：跨窗删除的失败回执 → 窗口级 Toast +「查看详情」。
        var detail = "已删除 \(deletedCount) 个，失败 \(errors.count) 个。\n"
        detail += errors.prefix(8).joined(separator: "\n")
        if errors.count > 8 {
            detail += "\n…另有 \(errors.count - 8) 个失败项"
        }
        let summary = detail
        FFGlassToast.show(
            kind: .warning,
            title: "部分文件未能删除（\(errors.count) 项）",
            message: "已删除 \(deletedCount) 个",
            scope: .window,
            actionTitle: "查看详情"
        ) {
            FFGlassDialogPresenter.shared.presentAlert(
                title: "未能删除的文件",
                message: summary,
                iconSymbol: "exclamationmark.triangle.fill",
                scope: .window)
        }
    }

    // MARK: - 组视图管理

    private func addGroupView(_ group: FFDuplicateGroup) {
        let groupView = DuplicateGroupView(group: group)
        groupView.delegate = self
        groupViews.append(groupView)
        resultsStack.addArrangedSubview(groupView)
        constrainGroupView(groupView)

        // 安全默认：新结果不预勾选删除项，必须由用户明确选择。
        updateActionbar()
        updateEmptyState()

        // 选中第一个组时更新预览
        if groupViews.count == 1 {
            previewPanel.update(with: group)
        }
    }

    private func constrainGroupView(_ view: DuplicateGroupView) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: resultsStack.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: resultsStack.trailingAnchor),
        ])
    }

    private func updateSectionHeader() {
        let groupCount = duplicateGroups.count
        let fileCount = duplicateGroups.reduce(0) { $0 + $1.files.count }
        sectionHeader.stringValue = "发现 \(groupCount) 组重复文件 · 共 \(fileCount) 个文件"
    }

    private func updateActionbar() {
        let fileCount = duplicateGroups.reduce(0) { $0 + $1.files.count }
        summaryLabel.stringValue = "\(duplicateGroups.count) 组 · \(fileCount) 个文件"
        selectionCountLabel.stringValue = "已选择 \(allDeleteFilePaths.count) 个文件待删除"
        spaceLabel.stringValue = "可释放 \(FFByteText.format(Int64(totalReleasableSpace)))"
        confirmDeleteButton.isEnabled = !allDeleteFilePaths.isEmpty
        confirmDeleteButton.toolTip = allDeleteFilePaths.isEmpty
            ? "先勾选要删除的重复文件：点右侧的关闭钮把该文件标为删除"
            : "永久删除已标记的 \(allDeleteFilePaths.count) 个文件（不可撤销）"
        clearSelectionButton.isEnabled = !allDeleteFilePaths.isEmpty
        selectDuplicatesButton?.isEnabled = !duplicateGroups.isEmpty
    }
}

// MARK: - DuplicateGroupViewDelegate

extension DuplicateScanWindowController: DuplicateGroupViewDelegate {

    func duplicateGroupView(_ view: DuplicateGroupView, didChangeSelectionInGroup groupId: String, keepFilePath: String, deleteFilePaths: [String]) {
        // 更新汇总集合
        // 先移除该组之前的所有删除项（通过组 id 过滤），再添加新的
        // 简化实现：重新计算所有组的删除项
        allDeleteFilePaths = []
        totalReleasableSpace = 0
        for groupView in groupViews {
            let group = groupView.getGroup()
            let groupDeletePaths = Set(groupView.deleteFilePaths)
            for file in group.files {
                if groupDeletePaths.contains(file.path) {
                    allDeleteFilePaths.insert(file.path)
                    totalReleasableSpace += file.size
                }
            }
        }
        updateActionbar()
    }

    func duplicateGroupView(_ view: DuplicateGroupView, didSelectGroup group: FFDuplicateGroup) {
        previewPanel.update(with: group)
    }
}
