import AppKit

/// v0.8.1 Task 3.1 · 侧栏底部 Drop Stack 暂存篮（设计系统 `.drop-stack-box`）。
///
/// 形态：虚线框 → 有内容时实线 + 强调色底；头部「Drop Stack」+ 项数 + 迁出按钮；
/// 中部最多 3 行 chip（超出滚动）；空态一行引导文字。
/// 行为：接受文件拖入（只入栈、不动磁盘）；右键「全部迁入焦点卡 / 清空」；
/// 迁出与撤销由 MainWindowController 负责，本视图只发意图。
final class FFDropStackView: NSView, FFRegionAware {

    var ffRegion: FFRegion { .panel }

    /// 数据层：生产模式走应用级共享真源 `FFDropStackStore.shared`（多窗口 + 菜单栏 1:1 同步）；
    /// 测试宿主默认使用隔离实例，避免用例间串扰。
    let store: FFDropStackStore

    /// 请求「全部迁入焦点卡」；目标目录与撤销注册在控制器侧。
    var onRequestFlush: (() -> Void)?
    /// 请求清空暂存篮（不动磁盘文件）。
    var onRequestClear: (() -> Void)?
    /// 请求打包为 ZIP（v0.8.1 Task 4.2：archive_ops 已接通）。
    var onRequestZip: (() -> Void)?
    /// 请求移除单项。
    var onRequestRemove: ((String) -> Void)?

    private let box = NSView()
    private let headerLabel = NSTextField(labelWithString: "暂存篮")
    private let countLabel = NSTextField(labelWithString: "0")
    private let flushButton = FFCircleIconButton()
    private let emptyLabel = NSTextField(labelWithString: "拖入暂存，右键批量迁出")
    private let listStack = NSStackView()

    init(frame frameRect: NSRect = .zero,
         store: FFDropStackStore? = nil) {
        self.store = store ?? (MainWindowController.isRunningTests ? FFDropStackStore() : .shared)
        super.init(frame: frameRect)
        setupUI()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("FFDropStackView 不支持 IB 初始化") }

    // MARK: - 构建

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false

        box.translatesAutoresizingMaskIntoConstraints = false
        box.wantsLayer = true
        box.layer?.ff_applyContinuousCorner(10)
        box.layer?.cornerCurve = .continuous
        box.layer?.borderWidth = 1
        addSubview(box)

        headerLabel.font = FFDesign.Text.sm
        headerLabel.textColor = .labelColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(headerLabel)

        countLabel.font = FFDesign.Text.xs
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        box.addSubview(countLabel)

        flushButton.setCompact(true)
        flushButton.setIcon(.trayAndArrowDown)
        flushButton.tooltipText = "全部迁入焦点卡"
        flushButton.target = self
        flushButton.action = #selector(flushTapped)
        flushButton.isHidden = true
        flushButton.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(flushButton)

        emptyLabel.font = FFDesign.Text.xs
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.lineBreakMode = .byTruncatingTail
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(emptyLabel)

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.distribution = .fill
        listStack.spacing = 3
        listStack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(listStack)

        // 横向内缩统一降到 750：侧栏收起动画期间 SidebarView 宽度会瞬时为 0，
        // 此时「左右各 12pt」在数学上不可满足（需要 24pt 宽）。required 会让 AppKit
        // 每帧打一条 Unable to simultaneously satisfy 并把约束打断，改成 750 后
        // 窄到装不下时静默让步，恢复宽度后自动回到 12pt。
        let horizontal: [NSLayoutConstraint] = [
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            box.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            headerLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
            flushButton.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -7),
            countLabel.trailingAnchor.constraint(equalTo: flushButton.leadingAnchor, constant: -4),
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: headerLabel.trailingAnchor, constant: 6),
            emptyLabel.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -9),
            listStack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 9),
            listStack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -9),
        ]
        for constraint in horizontal { constraint.priority = .defaultHigh }
        NSLayoutConstraint.activate(horizontal)

        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: topAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerLabel.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),

            flushButton.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            flushButton.widthAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),
            flushButton.heightAnchor.constraint(equalToConstant: FFCircleIconButton.compactDiameter),

            countLabel.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),

            emptyLabel.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 4),
            emptyLabel.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),

            listStack.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 5),
            listStack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -9),
        ])

        // 头部信息进无障碍树：右栏 AX 遍历能读到项数（真机取证的判据之一）。
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("暂存篮")

        registerForDraggedTypes([.fileURL])
        menu = makeMenu()
    }

    /// 右键菜单（v0.8.1 Task 3.2 · C-07）：全部迁入焦点卡 / 打包为 ZIP / 清空。
    /// 骨架取自 `FFDynamicContextMenuBuilder.items(for: .dropStack)`——顺序与分组不在两处各写一份。
    /// 「打包为 ZIP」依赖 Task 4.2 的 archive_ops，本轮取不到 selector 就不出现假菜单项。
    private func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "暂存篮")
        for item in FFDynamicContextMenuBuilder.items(for: .dropStack(itemCount: store.count)) {
            if item.role == .separator {
                menu.addItem(.separator())
                continue
            }
            let selector: Selector?
            switch item.title {
            case FFDynamicContextMenuBuilder.Titles.flushDropStack: selector = #selector(flushTapped)
            case FFDynamicContextMenuBuilder.Titles.zipDropStack: selector = #selector(zipTapped)
            case FFDynamicContextMenuBuilder.Titles.clearDropStack: selector = #selector(clearTapped)
            default: selector = nil
            }
            guard let selector else { continue }
            let menuItem = menu.addItem(withTitle: item.title, action: selector, keyEquivalent: "")
            menuItem.target = self
            if item.title == FFDynamicContextMenuBuilder.Titles.flushDropStack {
                menuItem.image = FFIcon.template(.trayAndArrowDown, size: FFIcon.Metrics.menu)
            }
        }
        return menu
    }

    // MARK: - 渲染

    /// 按 store 当前内容重绘（项数、列表、空态、边框样式）。
    func refresh() {
        let items = store.items
        countLabel.stringValue = "\(items.count)"
        flushButton.isHidden = items.isEmpty
        emptyLabel.isHidden = !items.isEmpty
        listStack.isHidden = items.isEmpty
        setAccessibilityValue(items.isEmpty ? "空" : "\(items.count) 项")

        // 有内容时实线 + 强调色底；空态虚线 + 次级描边（设计系统 .has-items 同款切换）。
        let hasItems = !items.isEmpty
        let accent = FFAccent.current
        effectiveAppearance.performAsCurrentDrawingAppearance {
            box.layer?.borderColor = (hasItems
                ? accent.withAlphaComponent(0.56)
                : NSColor.separatorColor.withAlphaComponent(0.7)).cgColor
            box.layer?.backgroundColor = (hasItems
                ? accent.withAlphaComponent(0.12)
                : NSColor.labelColor.withAlphaComponent(0.05)).cgColor
        }

        listStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items.prefix(3) {
            listStack.addArrangedSubview(makeChip(for: item))
        }
        if items.count > 3 {
            let more = NSTextField(labelWithString: "还有 \(items.count - 3) 项…")
            more.font = FFDesign.Text.xs
            more.textColor = .tertiaryLabelColor
            listStack.addArrangedSubview(more)
        }
    }

    private func makeChip(for item: FFDropStackItem) -> NSView {
        let chip = NSView()
        chip.translatesAutoresizingMaskIntoConstraints = false
        chip.wantsLayer = true
        chip.layer?.ff_applyContinuousCorner(5)
        chip.layer?.backgroundColor = ffLayerColor(NSColor.labelColor.withAlphaComponent(0.07), in: effectiveAppearance)

        let icon = NSImageView()
        icon.image = FFIcon.template(item.isDirectory ? .folder : .file, size: 11)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(icon)

        let label = NSTextField(labelWithString: item.name)
        label.font = FFDesign.Text.xs
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        chip.addSubview(label)

        NSLayoutConstraint.activate([
            chip.heightAnchor.constraint(equalToConstant: 18),
            icon.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 5),
            icon.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 11),
            icon.heightAnchor.constraint(equalToConstant: 11),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: chip.centerYAnchor),
        ])
        return chip
    }

    // MARK: - 动作

    @objc private func flushTapped() {
        guard !store.isEmpty else { return }
        onRequestFlush?()
    }

    @objc private func zipTapped() {
        guard !store.isEmpty else { return }
        onRequestZip?()
    }

    @objc private func clearTapped() {
        guard !store.isEmpty else { return }
        onRequestClear?()
    }

    // MARK: - 拖入

    private func urls(from info: NSDraggingInfo) -> [URL] {
        guard let items = info.draggingPasteboard.pasteboardItems else { return [] }
        return items.compactMap { item in
            guard let data = item.data(forType: .fileURL) else { return nil }
            return URL(dataRepresentation: data, relativeTo: nil)
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(from: sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        urls(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let incoming = urls(from: sender)
        guard !incoming.isEmpty else { return false }
        // 只入栈，不动磁盘：Drop Stack 是暂存区，不是「立刻搬走」。
        store.add(urls: incoming)
        refresh()
        return true
    }

    // MARK: - 测试钩子

    var isEmptyForTesting: Bool { store.isEmpty }
    var itemCountForTesting: Int { store.count }
    var flushButtonHiddenForTesting: Bool { flushButton.isHidden }
    var borderColorForTesting: NSColor? {
        box.layer?.borderColor.map { NSColor(cgColor: $0) } ?? nil
    }
    func performFlushForTesting() { onRequestFlush?() }
    func performClearForTesting() { onRequestClear?() }
    func performZipForTesting() { onRequestZip?() }
}