import AppKit
import SwiftUI

/// 标签选色器（统一入口）。
///
/// B3：标签颜色收敛到 Finder 原生 7 色 + 无色，不再提供自定义取色。
/// - 7 色顺序与 Finder 标签面板一致（灰、绿、紫、蓝、黄、红、橙）
/// - 无色写回空串（Finder 索引 0）
///
/// 全应用入口（侧栏「+」、侧栏右键「编辑颜色」、文件右键标签）
/// 都必须走这里，否则同一标签在不同入口能选到不同色。
enum FFTagColorPalette {

    /// Finder 标签面板的 7 色，顺序不可按视觉习惯重排（对应 Finder 索引 1…7）。
    static let finderColors: [TagColor] = [.grey, .green, .purple, .blue, .yellow, .red, .orange]

    /// 新标签默认色（Finder 蓝）。
    static let defaultColor: TagColor = .blue

    /// 可选颜色：7 色 + 无色（选色弹层与新建标签弹窗共用同一顺序）。
    static let selectableColors: [TagColor] = finderColors + [.none]

    /// 7 色 hex；不含无色（无色写回空串）。
    static var hexes: [String] { finderColors.compactMap(\.hex) }

    static var defaultHex: String { defaultColor.hex ?? "" }

    /// 任意来源 hex 归一到 Finder 7 色之一；空串 / 非法 hex 归为无色（空串）。
    static func normalizedHex(_ hex: String) -> String { TagColor.fromHex(hex).hex ?? "" }

    /// 任意 hex -> 最近 Finder 色对应的 NSColor；空串 / 非法 hex（无色）返回 nil。
    /// 所有「色点」渲染统一走这里：nil 时必须隐藏色点或改用中性底，
    /// 禁止再回退成 `.systemBlue`（否则无色标签会被误读成蓝色标签）。
    static func resolvedNSColor(forHex hex: String) -> NSColor? {
        guard let canonical = TagColor.fromHex(hex).hex else { return nil }
        return NSColor(hex: canonical)
    }

    /// 色板对应的 NSColor 数组（7 项，不含无色）
    static var paletteColors: [NSColor] { hexes.compactMap { NSColor(hex: $0) } }

    /// 单个颜色的 NSColor；无色返回 nil（调用方画空心圆 / 中性样式）。
    static func nsColor(for color: TagColor) -> NSColor? {
        guard let hex = color.hex else { return nil }
        return NSColor(hex: hex)
    }

    /// 在某个视图下方弹出「7 色 + 无色」选择器。
    /// - Parameters:
    ///   - anchor: 弹层锚点视图（通常是点下去的色块/按钮）
    ///   - currentColor: 当前颜色，用于高亮
    ///   - onPick: 选中回调（回主线程），返回 `TagColor`
    /// - Returns: 已展示的 popover，调用方如需可持有关闭
    @discardableResult
    static func present(from anchor: NSView,
                        currentColor: TagColor,
                        onPick: @escaping (TagColor) -> Void) -> FFGlassPopoverPanel {
        let controller = FFTagColorPopoverController(current: currentColor, onPick: onPick)
        // W4B-2：`NSPopover` → 无箭角 `FFGlassPopoverPanel`。
        //
        // 旧 `.maxY` 边会在色板上方画一个朝上的硬三角箭角 —— 与 16pt 连续圆角的
        // 玻璃底并排时，那条接缝是整块浮层里最扎眼的像素。
        let size = controller.preferredContentSize
        let panel = FFGlassPopoverPanel(content: AnyView(FFAppKitViewBox(view: controller.view)), size: size)
        // P0-6：`controller` 是局部变量，按钮 target 不持有它；弹层显示期间必须强引用，
        // 否则 `show` 返回即被 ARC 释放，色板点击无响应。dismiss 时面板自动释放该引用。
        panel.retainContentController(controller)
        controller.popover = panel
        let anchorRect = anchor.convert(anchor.bounds, to: nil)
        let screenRect = anchor.window?.convertToScreen(anchorRect) ?? anchorRect
        panel.show(anchoredTo: screenRect,
                   side: .above,
                   gap: FFGlassPopoverGeometry.gap(overDock: false))
        return panel
    }
}

// MARK: - 弹层内容

/// 7 色 + 无色选色弹层：8 个圆形按钮，无色用细描边空心圆表示。
/// 点击后 `onPick(color)` 并关闭；不再有「自定义颜色」入口。
final class FFTagColorPopoverController: NSViewController {

    private let current: TagColor
    private let onPick: (TagColor) -> Void

    /// 由 `FFTagColorPalette.present` 注入，用于选完立即收起弹层。
    weak var popover: FFGlassPopoverPanel?

    private(set) var colorButtons: [NSButton] = []

    /// 色块直径与间距：8 个色块 + 7 段间距必须放进 232pt 宽。
    private let dotSize: CGFloat = 22
    private let spacing: CGFloat = 6

    init(current: TagColor, onPick: @escaping (TagColor) -> Void) {
        self.current = current
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 232, height: 104)
    }

    required init?(coder: NSCoder) {
        fatalError("FFTagColorPopoverController 不支持从 XIB/Storyboard 加载")
    }

    /// 测试：本弹层提供的颜色（7 色 + 无色）。
    var colorsForTesting: [TagColor] { colorButtons.compactMap { TagColor(rawValue: $0.tag) } }
    /// 测试：色块按钮本身（可 performClick 验证回调）。
    var buttonsForTesting: [NSButton] { colorButtons }

    override func loadView() {
        let container = FFTagColorPopoverBackgroundView(frame: NSRect(origin: .zero, size: preferredContentSize))
        container.wantsLayer = true
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        (view as? FFTagColorPopoverBackgroundView)?.onAppearanceChange = { [weak self] in
            self?.applyAppearance()
        }

        let title = NSTextField(labelWithString: "标签颜色")
        title.font = .systemFont(ofSize: 11)
        title.textColor = .secondaryLabelColor
        title.frame = NSRect(x: 12, y: 76, width: 208, height: 14)
        view.addSubview(title)

        let count = CGFloat(FFTagColorPalette.selectableColors.count)
        let totalWidth = count * dotSize + (count - 1) * spacing
        var x = (preferredContentSize.width - totalWidth) / 2
        for color in FFTagColorPalette.selectableColors {
            let button = makeColorButton(color)
            button.frame = NSRect(x: x, y: 40, width: dotSize, height: dotSize)
            view.addSubview(button)
            colorButtons.append(button)
            x += dotSize + spacing
        }
        applyAppearance()
    }

    private func makeColorButton(_ color: TagColor) -> NSButton {
        let button = NSButton(frame: .zero)
        button.wantsLayer = true
        button.isBordered = false
        button.title = ""
        button.imagePosition = .noImage
        button.layer?.ff_applyContinuousCorner(dotSize / 2)
        button.tag = color.rawValue
        button.toolTip = color.displayName
        button.setAccessibilityLabel(color.displayName)
        button.target = self
        button.action = #selector(pickColor(_:))
        return button
    }

    private func applyAppearance() {
        guard isViewLoaded else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            for button in colorButtons {
                guard let color = TagColor(rawValue: button.tag), let layer = button.layer else { continue }
                let selected = color == current
                if color == .none {
                    // 无色：空心圆，细描边；选中时加粗描边。
                    layer.backgroundColor = NSColor.clear.cgColor
                    layer.borderWidth = selected ? 2 : 1
                    layer.borderColor = (selected ? NSColor.labelColor : NSColor.tertiaryLabelColor).cgColor
                } else {
                    layer.backgroundColor = FFTagColorPalette.nsColor(for: color)?.cgColor
                    layer.borderWidth = selected ? 2 : 0
                    layer.borderColor = NSColor.labelColor.cgColor
                }
            }
        }
    }

    @objc private func pickColor(_ sender: NSButton) {
        guard let color = TagColor(rawValue: sender.tag) else { return }
        onPick(color)
        // 瞬时弹层在点击外部才关；选完主动收起，避免挡住下一处操作。
        // P0-6：走面板的 dismiss()（orderOut + 清空内容控制器强引用）；无箭角 NSPanel 没有
        // 关闭钮，旧 performClose(_:) 在无边框面板上只是蜂鸣、并不会收起。
        if let popover {
            popover.dismiss()
        } else {
            dismiss(nil)
        }
    }
}

/// 弹层容器：只负责在深浅色切换时通知控制器重画色块
/// （NSViewController 没有 viewDidChangeEffectiveAppearance）。
private final class FFTagColorPopoverBackgroundView: NSView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }
}
