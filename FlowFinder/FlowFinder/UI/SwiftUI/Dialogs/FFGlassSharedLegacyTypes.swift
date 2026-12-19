import AppKit

/// Wave 4B · W4B-1.1：从已删除的旧模态壳文件中**保留**的两个共享类型。
///
/// `FFDynamicBackgroundView`：动态语义色背景容器。
/// layer 只吃 `CGColor` 快照，构建时写一次会把背景钉死在解析当时的外观上
/// （深色模式下实测停在 Aqua 白色，字段与浅灰标签却按深色解析，标签在白底上隐形）。
/// 走 `updateLayer` 才能在主题切换时重新解析 —— 这是它必须存在、且不能就地换成
/// `NSVisualEffectView` 的原因：还有 6 个窗口（BatchRename / FileInfo / DockOverlays…）
/// 依赖它的动态解析语义。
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

/// 选择表的一个动作（Wave 4B：随基类保留，字段与语义不变）。
///
/// 按钮顺序约定：数组是**语义顺序**（下标 0 = 最右 = 主按钮）。
struct FFGlassDialogActionSpec {
    let title: String
    let style: FFGlassSheetButtonStyle
    let response: NSApplication.ModalResponse
    /// 回车触发（未指定时取下标 0）
    var isDefault: Bool = false
    /// Esc / 关闭钮触发（未指定时取最后一个）
    var isCancel: Bool = false

    init(title: String,
         style: FFGlassSheetButtonStyle = .default,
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