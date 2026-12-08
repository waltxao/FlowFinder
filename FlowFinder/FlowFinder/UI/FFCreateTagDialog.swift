import Cocoa

// MARK: - FFCreateTagDialog（统一新建标签弹窗）

/// 全应用统一的「新建标签」弹窗（v0.7.4 项 1 需求）。
/// 此前三个入口（右键菜单 FFPaneActionsController / 设置页 TagManagementRowView /
/// 侧边栏 SidebarView）各自实现了一套弹窗，颜色选择方式各不相同。
/// 本类统一：名称输入 + Finder 7 色 + 无色（B3 起不再提供自定义取色）。
///
/// 用法：
///   FFCreateTagDialog.showCreateTagDialog(on: window) { tag in
///       // 创建成功回调，tag 已保存到 SidebarTags
///       // 可选：TagBridge.shared.addTag(tag, path: somePath) 应用到文件
///   }
///
/// 颜色选择说明（B3）：
/// - 固定 8 个色块：Finder 7 色 + 无色（空心圆），顺序由 `FFTagColorPalette` 单一来源决定
/// - 无色写回空串（Finder 索引 0），不再有「自定义颜色 / 更多颜色」入口
enum FFCreateTagDialog {

    /// 默认色板：直接引用 App 统一色板，保证侧栏、文件、选色器三处同色
    static var presetColors: [String] { FFTagColorPalette.hexes }

    /// 弹出新建标签弹窗（sheet 形式）。
    /// - Parameters:
    ///   - window: 宿主窗口
    ///   - completion: 创建成功后回调（参数为已保存的新标签）。取消不回调。
    static func showCreateTagDialog(on window: NSWindow, completion: @escaping (Tag) -> Void) {
        // N07（2026-12-02）：从 NSAlert 换成自绘 FFChoiceSheet。
        // 原来这里是全应用唯一还在用系统灰底的输入型弹窗，与设置卡、冲突框的
        // 连续曲率圆角外观割裂；换掉后三处入口（右键 / 设置页 / 侧栏）外观一致。
        let containerWidth: CGFloat = 300
        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 132))

        // 名称输入框（顶部）
        let nameField = NSTextField(frame: NSRect(x: 0, y: 100, width: containerWidth, height: 24))
        nameField.placeholderString = "标签名称"
        nameField.setAccessibilityLabel("标签名称")
        container.addSubview(nameField)

        // 颜色选择器视图（Finder 7 色 + 无色，单行）
        let colorPicker = FFTagColorPickerView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 94))
        container.addSubview(colorPicker)

        let sheet = FFChoiceSheet(
            title: "新建标签",
            message: "输入标签名称并选择颜色：",
            accessoryView: container,
            actions: [
                FFChoiceSheetAction(title: "创建",
                                    style: .default,
                                    response: .alertFirstButtonReturn,
                                    isDefault: true),
                FFChoiceSheetAction(title: "取消",
                                    style: .plain,
                                    response: .alertSecondButtonReturn,
                                    isCancel: true),
            ]
        )
        sheet.onResponse = { response in
            guard response == .alertFirstButtonReturn else { return }
            let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let tag = Tag(name: name, color: colorPicker.selectedHex)
            completion(tag)
        }
        sheet.beginSheetModal(for: window, initialFirstResponder: nameField)
    }

    /// 弹出新建标签弹窗，并将新标签保存到 SidebarTags（公共存储）。
    /// 三个入口统一调用此方法；如需同时把标签应用到某个文件，在 completion 中
    /// 调用 TagBridge.shared.addTag(tag, path:)。
    static func showCreateTagDialogAndSave(on window: NSWindow, completion: @escaping (Tag) -> Void = { _ in }) {
        showCreateTagDialog(on: window) { tag in
            let saved = TagCatalog.shared.add(name: tag.name, color: tag.color) ?? tag
            NotificationCenter.default.post(name: NSNotification.Name("FileTagsDidChange"), object: nil,
                                            userInfo: ["tags": TagCatalog.shared.tags])
            completion(saved)
        }
    }

    // MARK: - SidebarTags 存储辅助（与 SidebarView/TagManagementRowView 共享同一 key）

    static func loadAllSidebarTags() -> [Tag] {
        TagCatalog.shared.tags
    }
}

// MARK: - FFTagColorPickerView（Finder 7 色 + 无色）

/// 标签颜色选择视图（B3）：
/// 固定 8 个圆形色块（7 色 + 无色），单行排列，无自定义取色入口；
/// 无色用细描边空心圆表示，选中后写回空串（Finder 索引 0）。
final class FFTagColorPickerView: NSView {

    /// 当前选中的颜色
    private(set) var selectedColor: TagColor
    /// 新建标签弹窗写回用的 hex（无色为空串）
    var selectedHex: String { selectedColor.hex ?? "" }

    private var colorDots: [NSView] = []

    /// 色块尺寸与间距：8 个色块 + 7 段间距必须放进 300pt 宽。
    private let dotSize: CGFloat = 24
    private let spacing: CGFloat = 10

    init(frame: NSRect, initialColor: TagColor = FFTagColorPalette.defaultColor) {
        self.selectedColor = initialColor
        super.init(frame: frame)
        setupUI()
    }

    required init?(coder: NSCoder) {
        self.selectedColor = FFTagColorPalette.defaultColor
        super.init(coder: coder)
        setupUI()
    }

    // MARK: - UI

    private func setupUI() {
        wantsLayer = true
        rebuildDots()
    }

    private func rebuildDots() {
        for v in subviews { v.removeFromSuperview() }
        colorDots.removeAll()

        let rowY: CGFloat = 44
        for (index, color) in FFTagColorPalette.selectableColors.enumerated() {
            let dot = makeDot(color)
            dot.frame = NSRect(x: CGFloat(index) * (dotSize + spacing),
                               y: rowY, width: dotSize, height: dotSize)
            addSubview(dot)
            colorDots.append(dot)
        }
    }

    private func makeDot(_ color: TagColor) -> NSView {
        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.ff_applyContinuousCorner(dotSize / 2)
        dot.toolTip = color.displayName
        dot.setAccessibilityElement(true)
        dot.setAccessibilityLabel(color.displayName)
        applyAppearance(to: dot, color: color)
        let click = NSClickGestureRecognizer(target: self, action: #selector(dotClicked(_:)))
        dot.addGestureRecognizer(click)
        return dot
    }

    private func applyAppearance(to dot: NSView, color: TagColor) {
        let selected = color == selectedColor
        guard let layer = dot.layer else { return }
        if color == .none {
            layer.backgroundColor = NSColor.clear.cgColor
            layer.borderWidth = selected ? 2 : 1
            layer.borderColor = ffLayerColor(selected ? NSColor.labelColor : NSColor.tertiaryLabelColor,
                                             in: effectiveAppearance)
        } else {
            layer.backgroundColor = FFTagColorPalette.nsColor(for: color)?.cgColor
            layer.borderWidth = selected ? 2 : 0
            layer.borderColor = ffLayerColor(NSColor.labelColor, in: effectiveAppearance)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshDotAppearances()
    }

    private func refreshDotAppearances() {
        for (index, dot) in colorDots.enumerated() where index < FFTagColorPalette.selectableColors.count {
            applyAppearance(to: dot, color: FFTagColorPalette.selectableColors[index])
        }
    }

    // MARK: - Actions

    @objc private func dotClicked(_ sender: NSClickGestureRecognizer) {
        guard let dot = sender.view,
              let index = colorDots.firstIndex(of: dot),
              index < FFTagColorPalette.selectableColors.count else { return }
        selectedColor = FFTagColorPalette.selectableColors[index]
        refreshDotAppearances()
    }
}
