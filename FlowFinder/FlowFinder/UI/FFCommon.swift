import AppKit
import Combine
import Defaults

// MARK: - FFOpaqueContainerView

/// 实体背景容器：背景色由 layer.backgroundColor 提供（各窗口控制器自行设置动态色）。
/// 注意：isOpaque 必须返回 false——isOpaque=true 会告知 AppKit「本视图内容不变，可缓存」，
/// 主题切换时系统会跳过该视图及子树的自动重绘，导致深色模式下窗口内容不跟随（视觉不变）。
/// 背景色跟随主题由各窗口在 .appearanceChanged 时重设 layer.backgroundColor 保证。
class FFOpaqueContainerView: NSView, FFRegionAware {
    override var isOpaque: Bool { return false }

    /// N02（2026-12-02）：主容器留白 = 「窗口」区，按住空白拖窗。
    /// 距窗缘 ≤6pt 时由 FFPaneDragController 交还系统做 Resize，见 FFWindowChrome.isNearResizeEdge。
    var ffRegion: FFRegion { .window }
}

// MARK: - 主题切换整树重绘

extension NSView {
    /// 主题切换必须重绘整棵子树。
    ///
    /// 根因（真机 2026-11-25）：needsDisplay = true 只把**接收者自己**标脏，
    /// 不会传播给子视图。切深色后玻璃底板自己重画了（背景变深），但侧栏每一行的
    /// 标签文字、顶栏自绘圆钮的图标仍是上一次外观绘制出来的像素——浅色模式画的是
    /// 深色字形，压在深色底上就成了「文字消失」。实测像素：侧栏标签带
    /// 背景 28、字形 4（对比度约 1.1:1），肉眼看不见。点一下该行会重建 cell，
    /// 文字立刻恢复，这就是同一张截图里「有的行有字、有的行没字」的来源。
    ///
    /// 所以外观切换后统一走这个方法，而不是逐个视图 needsDisplay。
    func ffSetNeedsDisplayRecursively() {
        needsDisplay = true
        for subview in subviews {
            subview.ffSetNeedsDisplayRecursively()
        }
    }
}

/// 无边框图标按钮：统一 24pt 命中、hover 圆角底色与按下反馈。
/// 用于侧栏顶部三图标与标签条「+」，让它们和标签关闭 × 的交互层级一致。
final class FFHoverIconButton: NSButton {

    var hoverCornerRadius: CGFloat = 6
    var hoverAlpha: CGFloat = 0.07

    private var hovering = false {
        didSet { if hovering != oldValue { updateGlassVisibility() ; needsDisplay = true } }
    }
    private var hoverTracking: NSTrackingArea?
    /// macOS 26+ 液态玻璃 hover 背景（圆形，替代 labelColor 半透明底色）
    private var glassBackgroundView: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupGlassIfNeeded()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupGlassIfNeeded()
    }

    private func setupGlassIfNeeded() {
        guard #available(macOS 26.0, *) else { return }
        setupGlass26()
    }

    @available(macOS 26.0, *)
    private func setupGlass26() {
        let glassView = NSGlassEffectView()
        glassView.style = .clear
        glassView.wantsLayer = true
        glassView.layer?.masksToBounds = true
        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.appearance = NSApp.appearance
        glassView.isHidden = true  // 仅 hover 时显示
        // 置于所有内容下方：用 positioned:.below，不要「先移除再加回」。
        // removeFromSuperview() 会连带撤掉子视图与本视图之间的布局约束
        // （约束归父视图所有），加回来时不会恢复 —— 同行 FFPillButton 就是这么
        // 把图标和标签打成 {0,0} 的（真机 2026-11-25）。这里虽然当前在 init 早期
        // 调用、subviews 还空着，但同一写法留着就是下一个坑。
        addSubview(glassView, positioned: .below, relativeTo: nil)
        glassBackgroundView = glassView
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        if isEnabled { hovering = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
    }

    override func layout() {
        super.layout()
        updateGlassFrame()
    }

    /// 更新玻璃背景的尺寸与圆角（按按钮当前 bounds）
    private func updateGlassFrame() {
        guard #available(macOS 26.0, *),
              let glassView = glassBackgroundView as? NSGlassEffectView else { return }
        let size = min(bounds.width, bounds.height)
        glassView.frame = NSRect(
            x: (bounds.width - size) / 2,
            y: (bounds.height - size) / 2,
            width: size, height: size
        )
        glassView.cornerRadius = size / 2
    }

    /// hover/press 时显示玻璃背景，否则隐藏
    private func updateGlassVisibility() {
        guard let glassView = glassBackgroundView else { return }
        glassView.isHidden = !(hovering || isHighlighted) || !isEnabled
    }

    override func draw(_ dirtyRect: NSRect) {
        if glassBackgroundView == nil {
            // macOS < 26：自绘 hover 底色
            if isEnabled, hovering || isHighlighted {
                let alpha = isHighlighted ? hoverAlpha + 0.04 : hoverAlpha
                NSColor.labelColor.withAlphaComponent(alpha).setFill()
                FFContinuousCornerPath.bezierPath(in: bounds,
                                                 cornerRadius: hoverCornerRadius).fill()
            }
        }
        // macOS 26+：NSGlassEffectView 提供液态玻璃 hover 背景
        super.draw(dirtyRect)
    }
}

/// 操作面板内容裁切层：卡片外层的阴影/微光不裁切，内层工具栏/列表按 12pt 连续曲率裁切，
/// 避免整幅工具栏背景把卡片圆角盖成直角。
/// P7：把动态 NSColor 按**指定外观**解析成 CGColor。
///
/// `NSColor.white.withAlphaComponent(0.94).cgColor`、`NSColor.windowBackgroundColor.cgColor`
/// 这类写法拿到的是「赋值那一刻」解析出的死值：浅色下取到白，切到深色后 layer 仍是白，
/// 而同一视图里的文字色 `.labelColor` 会动态变白 —— 于是出现刺眼的「白底白字」。
/// 所有要写进 CALayer 的颜色都必须经这里解析，并在 `viewDidChangeEffectiveAppearance()` 重刷。
func ffLayerColor(_ color: NSColor, in appearance: NSAppearance?) -> CGColor {
    guard let appearance else { return color.cgColor }
    var resolved = color.cgColor
    appearance.performAsCurrentDrawingAppearance {
        resolved = color.cgColor
    }
    return resolved
}

extension NSView {
    /// Step 4（P0 动态色清零）：整树重刷外观。
    ///
    /// 只标脏不够：`layer` 上的颜色是赋值那一刻解析出的 CGColor 快照，切主题后不会自己变。
    /// 这里除了整树标脏，还逐个回调 `viewDidChangeEffectiveAppearance()` ——
    /// AppKit 对窗口主容器子树不保证派发这条回调（真机 26112429 实测卡片栈 0 次回调），
    /// 手动派发能让每个覆写了它的子视图重新解析自己的 layer 颜色。
    func ffRefreshAppearanceRecursively() {
        ffSetNeedsDisplayRecursively()
        for sub in subviews { sub.ffRefreshAppearanceRecursively() }
        viewDidChangeEffectiveAppearance()
    }

}

final class FFPaneContentClipView: NSView {
    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.ff_applyContinuousCorner(cornerRadius)
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("FFPaneContentClipView 不支持 IB 初始化")
    }

    override var mouseDownCanMoveWindow: Bool { false }
}

/// 外观感知的实体表面：背景/边框用动态 NSColor，主题切换时重新解析 cgColor。
/// 解决辅助窗口复用单例时静态快照导致的“白底白字”。
class FFSolidSurfaceView: NSView {
    var surfaceColor: NSColor {
        didSet { applySurface() }
    }
    var borderColor: NSColor? {
        didSet { applySurface() }
    }

    init(color: NSColor = .controlBackgroundColor) {
        surfaceColor = color
        super.init(frame: .zero)
        wantsLayer = true
        applySurface()
    }

    required init?(coder: NSCoder) {
        surfaceColor = .controlBackgroundColor
        super.init(coder: coder)
        wantsLayer = true
        applySurface()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurface()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applySurface()
    }

    override func layout() {
        super.layout()
        applySurface()
    }

    private func applySurface() {
        wantsLayer = true
        let appearance = window?.effectiveAppearance ?? effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = surfaceColor.cgColor
            layer?.borderColor = borderColor?.cgColor
        }
    }
}

// MARK: - 窗口拖动拦截（2026-10-20 #1）

/// 不参与窗口拖动的普通视图。
///
/// 根因：AppKit 的 `NSView.mouseDownCanMoveWindow` 默认实现是
/// **「视图不透明（isOpaque == true）就允许拖窗口」**。NSView.isOpaque 的默认值是 true，
/// 因此工具栏里的堆栈视图、占位视图、面包屑容器这些「纯排版容器」全部成了窗口拖动区——
/// 用户在操作面板上按住一拖，动的却是整个窗口。
///
/// 修法有两种：把 isOpaque 改成 false（副作用大——会关掉主题切换时的子树重绘），
/// 或显式覆写 mouseDownCanMoveWindow（无副作用）。这里用后者。
class FFNonDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
}

/// 不参与窗口拖动的堆栈视图（工具栏的两行、标签条里的标签栈都用它）
class FFNonDragStackView: NSStackView {
    override var mouseDownCanMoveWindow: Bool { false }
}

/// 卡片包裹视图：卡片四周的留白属于「边框空白处」，按住可拖动窗口。
/// 卡片本体命中的是里面的面板内容，不会走到这里。
class FFCardWrapperView: NSView, FFRegionAware {

    /// 卡片四周的 8pt 留白。
    ///
    /// 2026-10-20 第五轮 C：**不再属于拖窗口白名单**。
    /// 留白上的调宽把手（中缝 / 侧栏缝 ±6pt）由决策表的
    /// 「把手→调宽」规则优先接管；留白的其余部分（如卡片底部）改为按压反馈、
    /// 不产生任何拖动——第五轮裁定的「拖窗口只剩侧栏空白 + 标签条空白」。
    var ffRegion: FFRegion { .panel }
}

// MARK: - 应用自管的窗口拖动（2026-10-20 #1）

/// 窗口拖动的唯一入口。
///
/// 为什么不用系统那套：窗口顶部 28pt 是系统标题栏的拖动区，正好压在操作面板工具栏
/// 的第一行上——「按住操作面板拖动」实际拖走的是整个窗口，这是用户抱怨的核心。
/// `NSWindow.isMovable = false` 可以关掉系统对标题栏/背景的拖动，
/// 但代价是窗口完全不能被系统拖动，于是只能自己按区域放行：
/// - 侧栏空白          → 拖窗口
/// - 面板卡片四周留白  → 拖窗口
/// - 操作面板本体      → 拖面板（不是拖窗口）
///
/// 官方文档也推荐这个组合：禁用服务端拖动后，在 NSWindow 子类里自行处理
/// mouseDown / mouseDragged / mouseUp。
enum FFWindowDrag {

    /// 从 mouseDown 开始跑一次跟踪循环，把鼠标位移换算成窗口位移
    static func begin(from view: NSView) {
        guard let window = view.window else { return }
        let startPoint = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let now = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: startOrigin.x + (now.x - startPoint.x),
                                         y: startOrigin.y + (now.y - startPoint.y)))
        }
    }
}


// MARK: - FFNotificationNames

/// 统一管理所有自定义 Notification.Name 常量
/// 消除散布在各文件中的字符串字面量
/// 注意：fileList* 系列通知定义在 FileListView.swift 的 extension 中，此处仅补充未定义的

// MARK: - FFListDensity（Wave4 Task 4: 列表密度三档）

/// 列表密度三档（确认稿 ff-rowheight B）：紧凑 单 36 / 双 30、标准 单 40 / 双 34、
/// 宽松 单 44 / 双 38。标签改为名称后的色点，不再撑高行。
/// UserDefaults key `list_density`，默认标准；切换经 .listDensityChanged 广播刷新。
enum FFListDensity: String, CaseIterable {
    case compact = "compact"
    case standard = "standard"
    case relaxed = "relaxed"

    /// 行高按当前操作区模式取值：单栏 40、双栏 34（标准档）。
    func rowHeight(isSinglePane: Bool) -> CGFloat {
        switch self {
        case .compact: return isSinglePane ? 36 : 30
        case .standard: return isSinglePane ? 40 : 34
        case .relaxed: return isSinglePane ? 44 : 38
        }
    }

    /// 设置页展示名
    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .relaxed: return "宽松"
        }
    }

    /// 读取当前密度（无已保存设置时回退标准档）
    static var current: FFListDensity {
        FFListDensity(rawValue: Defaults[.listDensity]) ?? .standard
    }
}

// MARK: - ShortcutCenter（Wave2 P0-3：运行时快捷键统一读取）

/// 运行时快捷键统一消费入口。
///
/// 背景：设置页 ShortcutRecorderView 将格式化字符串（如 "⌘N"、"空格键"、"⌘⇧Z"）写入
/// UserDefaults 的 shortcut_* 键，但此前仅菜单项键位展示（MainMenu.applyShortcutSettings）
/// 消费了其中一部分，keyDown / 全局 monitor 中的键位判定全部硬编码（审计 menu P0-3）。
///
/// 本枚举职责：
/// - 统一解析 shortcut_* 存储的字符串为 (keyCode, modifiers)，供运行时按键比对；
/// - 未保存过设置的键回退内置默认值（与 Wave2 之前的硬编码行为一致，未自定义的用户零感知）；
/// - 每次按键实时读取 UserDefaults，设置页改键后立即生效（无需重启、无需监听通知）。
enum ShortcutCenter {

    /// 键位绑定：键码 + 修饰键（仅 .command/.option/.control/.shift 的 rawValue 组合）
    typealias Binding = (keyCode: UInt, modifiers: UInt)

    /// 内置默认值（= Wave2 之前的硬编码键位）
    private static let defaultBindings: [String: Binding] = [
        FFUserDefaultsKeys.shortcutQuicklook: (49, 0),                        // 空格 → QuickLook
        FFUserDefaultsKeys.shortcutRename: (36, 0),                           // Return → 内联重命名
        // P2-3：删除（移入废纸篓）统一为 ⌘⌫ —— 与 FFShortcutSettings.defaultDisplay /
        // FFKeyboardContract.moveToTrash 的展示口径一致；旧值 (51, 0) 裸 ⌫ 导致设置页
        // 写着「⌘⌫」而运行时却按裸删除键匹配。
        FFUserDefaultsKeys.shortcutDelete: (51, commandRaw),                  // ⌘⌫ → 移到废纸篓
        FFUserDefaultsKeys.shortcutOpenFile: (31, commandRaw),                // ⌘O → 打开
        FFUserDefaultsKeys.shortcutGoUp: (126, commandRaw),                   // ⌘↑ → 上一级
        // P2-3：⌘1/⌘2 已归面板聚焦（FFKeyboardContract.focusLeft/focusRight）；
        // 列表/图标视图统一为 ⌥⌘1 / ⌥⌘2，与 MainMenu 菜单项及设置页展示一致。
        FFUserDefaultsKeys.shortcutListView: (18, commandRaw | optionRaw),    // ⌥⌘1 → 列表视图
        FFUserDefaultsKeys.shortcutGridView: (19, commandRaw | optionRaw),    // ⌥⌘2 → 网格视图
        FFUserDefaultsKeys.shortcutDuplicate: (2, commandRaw),                // ⌘D → 制作副本
    ]

    /// ⌘ 修饰键 rawValue（defaultBindings 字面量使用）
    private static let commandRaw = UInt(NSEvent.ModifierFlags.command.rawValue)
    /// ⌥ 修饰键 rawValue（P2-3：列表/图标视图快捷键与菜单真源一致）。
    private static let optionRaw = UInt(NSEvent.ModifierFlags.option.rawValue)

    /// 读取指定功能的当前键位（keyCode + 修饰键）。无已保存设置时返回内置默认值。
    static func current(_ key: String) -> Binding? {
        if let stored = UserDefaults.standard.string(forKey: key), let parsed = parse(stored) {
            return parsed
        }
        return defaultBindings[key]
    }

    /// 判定按键事件是否命中指定功能的键位设置。
    /// 修饰键仅比对四个真实修饰键（.command/.option/.control/.shift）——Enter 自带
    /// .numericPad、部分按键带 .function 标志，参与比对会误判不命中。
    /// 特例：shortcut_rename 配置为 Return(36) 时同时接受数字小键盘 Enter(76)，与历史行为一致。
    static func eventMatches(_ key: String, event: NSEvent) -> Bool {
        guard let binding = current(key) else { return false }
        var keyCodeMatch = event.keyCode == UInt16(binding.keyCode)
        if !keyCodeMatch, binding.keyCode == 36, event.keyCode == 76 {
            keyCodeMatch = true  // 数字小键盘 Enter 别名
        }
        guard keyCodeMatch else { return false }
        let realModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        return realModifiers.rawValue == binding.modifiers
    }

    /// 解析设置页保存的快捷键字符串（ShortcutRecorderView.formatShortcut 的输出格式，
    /// 修饰键符号顺序不限）为键位绑定。无法解析时返回 nil（由调用方回退默认值）。
    private static func parse(_ shortcut: String) -> Binding? {
        var modifiers: UInt = 0
        var rest = Substring(shortcut)
        while let first = rest.first {
            switch first {
            case "⌘":
                modifiers |= commandRaw
                rest = rest.dropFirst()
            case "⇧":
                modifiers |= UInt(NSEvent.ModifierFlags.shift.rawValue)
                rest = rest.dropFirst()
            case "⌥":
                modifiers |= UInt(NSEvent.ModifierFlags.option.rawValue)
                rest = rest.dropFirst()
            case "⌃":
                modifiers |= UInt(NSEvent.ModifierFlags.control.rawValue)
                rest = rest.dropFirst()
            default:
                guard let keyCode = keyCode(for: String(rest)) else { return nil }
                return (keyCode, modifiers)
            }
        }
        return nil
    }

    /// 可读按键符号 → 键码。功能键/特殊键显式映射；字母/数字/符号反查 ANSI 键码表
    /// （与 ShortcutRecorderView.translateKeyCode 的正向映射一一对应）。
    private static func keyCode(for symbol: String) -> UInt? {
        switch symbol {
        case "空格键": return 49
        case "↩": return 36
        case "⌫": return 51
        case "⎋": return 53
        case "⇥": return 48
        case "←": return 123
        case "→": return 124
        case "↑": return 126
        case "↓": return 125
        default:
            break
        }
        if symbol.hasPrefix("F"), symbol.count > 1, let fn = Int(symbol.dropFirst()), fn >= 1, fn <= 19 {
            // 与 ShortcutRecorderView.formatShortcut 的 F 键编号规则一致（F1=122）
            return UInt(122 + fn - 1)
        }
        return reverseKeyMap[symbol]
            ?? reverseKeyMap[symbol.uppercased()]
            ?? reverseKeyMap[symbol.lowercased()]
    }

    /// ANSI 美式键盘布局的字符 → 键码反查表（正向来源：ShortcutRecorderView.translateKeyCode）
    private static let reverseKeyMap: [String: UInt] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7,
        "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15,
        "Y": 16, "T": 17, "1": 18, "2": 19, "3": 20, "4": 21, "5": 22,
        "6": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "O": 31, "U": 32, "[": 33, "I": 34, "P": 35,
        "L": 37, "J": 38, "'": 39, "K": 40, ";": 41,
        "\\": 42, ",": 43, "/": 44, "N": 45, "M": 46, ".": 47, "`": 50,
    ]
}

// MARK: - FFAccent（应用级强调色源）

/// 应用级强调色：替代 NSColor.controlAccentColor（系统色，AppKit 不允许应用层覆盖）。
/// 由设置页「强调色」写入 UserDefaults key "accent_color"（hex 字符串），FFAccent.current 读取并广播刷新。
/// 全应用所有「强调色」UI 引用统一改为 FFAccent.current，这样设置改动即可全应用即时生效。
/// 默认值 "#0a84ff"（系统强调色蓝），与 macOS 默认一致。
enum FFAccent {
    /// UserDefaults key（hex 字符串，如 "#bf5af2"）
    static let storageKey = "accent_color"
    /// R1/T7（用户拍板决定 A）：浅色模式主强调色正式定为 #0066CC。
    ///
    /// 原 #0A84FF 对白字只有 3.65:1，仅满足 WCAG AA Large，正文小字不达标；
    /// #0066CC 对白字 5.57:1，过 AA 正文阈值。深色模式仍走高亮度蓝/系统强调色。
    static let defaultHex = "#0066cc"
    /// 深色模式下用的高亮度蓝（#0A84FF 在深底上对比足够，保留原视觉）。
    static let darkHex = "#0a84ff"
    /// 一次性清理旧自定义强调色的迁移键。
    static let unifiedMigrationKey = "accent_unified_migration_v1"
    /// 用户是否在应用内显式选过强调色；旧版默认粉色不算用户选择。
    static let explicitSelectionKey = "accent_explicit_selection_v1"

    static var systemHex: String {
        "#" + NSColor.controlAccentColor.ffHexString
    }

    /// R1/T7：用户没显式选过色时，浅色走 #0066CC、深色走 #0A84FF；
    /// 显式选过则完全尊重用户选择（不按外观改写）。
    static func color(forStoredHex hex: String?) -> NSColor {
        guard let hex, let color = NSColor(hex: hex) else {
            return defaultColor(for: NSApp?.effectiveAppearance)
        }
        return color
    }

    /// 浅/深色两套默认强调色（对比度不同，不能一套通用）。
    static func defaultColor(for appearance: NSAppearance?) -> NSColor {
        let match = appearance?.bestMatch(from: [.aqua, .darkAqua])
        let isDark = (match == .darkAqua)
        return NSColor(hex: isDark ? darkHex : defaultHex) ?? .controlAccentColor
    }

    /// 供测试与设置页色板：当前外观下的默认 hex。
    static func defaultHex(for appearance: NSAppearance?) -> String {
        let match = appearance?.bestMatch(from: [.aqua, .darkAqua])
        return match == .darkAqua ? darkHex : defaultHex
    }

    static func resolvedHex(forStoredHex hex: String?) -> String {
        hex ?? defaultHex(for: NSApp?.effectiveAppearance)
    }

    /// 清除旧版默认强调色；用户显式选择过的颜色保留。
    ///
    /// 旧迁移键只跑一次，但历史安装里粉色可能在迁移之后又被写回，
    /// 所以这里每次启动都检查「是否为用户显式选择」，而不是信任迁移键。
    static func migrateToUnifiedAccent(defaults: UserDefaults = .standard) {
        // R1/T7：旧默认 #8E8E93 / #0A84FF 都不再是默认色 —— 只要用户没显式选过，
        // 就清掉存量值，让新默认（浅色 #0066CC / 深色 #0A84FF）生效。
        if !defaults.bool(forKey: explicitSelectionKey) {
            defaults.removeObject(forKey: storageKey)
        } else if let stored = defaults.string(forKey: storageKey),
                  stored.lowercased() == "#8e8e93" {
            // 灰是历史遗留（当时误当强调色写入），即使被标成「显式选择」也清掉。
            defaults.removeObject(forKey: storageKey)
            defaults.set(false, forKey: explicitSelectionKey)
        }
        defaults.set(true, forKey: unifiedMigrationKey)
    }

    /// 当前强调色。每次读取都从 UserDefaults 取最新值，保证设置改动即时生效。
    static var current: NSColor {
        color(forStoredHex: Defaults[.accentHex])
    }

    /// 当前 hex 字符串（供 UI 颜色选择器高亮选中项）
    static var currentHex: String {
        resolvedHex(forStoredHex: Defaults[.accentHex])
    }

    /// 设置新强调色并广播刷新全应用。
    /// 由设置页「强调色」颜色选择器调用。
    ///
    /// Plan 10C · T1：**必须同步推进 `FFAccentStore.revision`**。
    /// SwiftUI 的依赖图看不见静态 getter 的返回值变化 —— 只发 NotificationCenter 时，
    /// 视图不会重算，切色后侧栏磁盘条 / 设置预览卡描边仍停在旧色（真机铁证）。
    static func set(hex: String, defaults: UserDefaults = .standard) {
        defaults.set(hex, forKey: storageKey)
        defaults.set(true, forKey: explicitSelectionKey)
        // `FFAccentStore` 是 `@MainActor`（`@Published` 必须在主线程推进），
        // 而本方法是 nonisolated（设置页、UX 测试、菜单都能同步调用）。
        // 主线程直接同步推进（切色 1 帧内生效）；其他线程抛回主线程。
        if Thread.isMainThread {
            MainActor.assumeIsolated { FFAccentStore.shared.apply(hex: hex) }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { FFAccentStore.shared.apply(hex: hex) }
            }
        }
        NotificationCenter.default.post(name: .accentColorChanged, object: nil, userInfo: ["hex": hex])
    }
    // MARK: - Plan 10B · T4 强调色自适应对比度

    /// WCAG 2.1 相对亮度（纯函数，可单测）。
    ///
    /// 公式与 `FFUnifiedDockSurface.relativeLuminance` 同源 —— 全仓只能有一份，
    /// 两处各写一遍必然漂移（底坞已经踩过「文字 4.5:1 在 A 处达标、B 处不达标」的坑）。
    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func channel(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
            + 0.7152 * channel(rgb.greenComponent)
            + 0.0722 * channel(rgb.blueComponent)
    }

    /// 两色对比度（WCAG 定义：(亮 + 0.05) / (暗 + 0.05)）。
    static func contrastRatio(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
        let a = relativeLuminance(lhs)
        let b = relativeLuminance(rhs)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `appearance` 的**唯一解析口**：nil 必须回退当前应用的 `effectiveAppearance`。
    ///
    /// B1（Plan 10C-R2）：旧实现对所有 `appearance == nil` 的入口直接当成「浅色」——
    /// `inkSurface(for: nil)` 返回纯白、`isDark` 判成 false。SwiftUI / 离屏绘制里绝大多数
    /// 调用方都不传 appearance（`readableForeground()` 默认就是 nil），于是深色模式整片
    /// 按浅色算：预设色表取浅色档（在深底上发暗），自定义色按「压暗」方向收敛（越压越黑）。
    /// 真机表现就是「深色下图标是泥色 / 焦点框几乎看不见」。
    static func resolvedAppearance(_ appearance: NSAppearance?) -> NSAppearance? {
        appearance ?? NSApp?.effectiveAppearance
    }

    /// 目标外观是否深色（nil = 当前应用外观，绝不再默认浅色）。
    static func isDarkAppearance(_ appearance: NSAppearance?) -> Bool {
        resolvedAppearance(appearance)?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// 小图标 / 小字用的前景色表面（浅色纯白 / 深色 #1C212C，与设置卡同一档）。
    static func inkSurface(for appearance: NSAppearance?) -> NSColor {
        isDarkAppearance(appearance)
            ? FFDesign.Color.srgb(0.110, 0.129, 0.173)
            : FFDesign.Color.srgb(1.0, 1.0, 1.0)
    }

    /// 强调色的**可读前景**版本（B2：着色与可读性彻底分开）。
    ///
    /// 两轮历史教训：
    /// · 10B-Fix 把**正文 4.5:1** 硬套到所有 UI 图标上，用 HSB 逐档减亮度 —— 粉被压成猪肝红、
    ///   橙 / 绿压成脏褐 / 墨绿、黄一减亮度就漂成橄榄泥；
    /// · 10C · T1 虽然改成 3.0:1，但预设表里仍预埋了压暗后的 `#ee6a00 / #c07a00 / #1e9e34`，
    ///   于是「图标 / 焦点框 / 磁盘条」依旧拿到压暗色（表在，压暗就在）。
    ///
    /// 现在的口径：
    /// 1. **预设 9 色**按外观查表，`minContrast <= 3.0` 时**直接返回该档原色**（零运算）；
    /// 2. 只有 `minContrast >= 4.5`（浅底小字正文）才允许收敛，且先判原色是否已达标；
    /// 3. **自定义取色**同理：达标即原色，未达标才收敛（暖色区间色相向暖橙推 8°）。
    ///
    /// - Parameters:
    ///   - appearance: 目标外观（nil = 当前应用 `effectiveAppearance`，绝不默认浅色）。
    ///   - minContrast: 目标对比度，默认 3.0:1（WCAG 1.4.11 非文本图标 / 图形）。
    static func readableForeground(for appearance: NSAppearance? = nil,
                                   minContrast: CGFloat = 3.0) -> NSColor {
        readableForeground(from: current,
                           storedHex: currentHex,
                           for: appearance,
                           minContrast: minContrast)
    }

    /// 同上，但显式指定源色（设置页色板预览、单测用）。
    static func readableForeground(from base: NSColor,
                                   for appearance: NSAppearance? = nil,
                                   minContrast: CGFloat = 3.0) -> NSColor {
        readableForeground(from: base, storedHex: nil, for: appearance, minContrast: minContrast)
    }

    /// 预设色表的**两档**（浅色 / 深色），按 hex 精确匹配。
    ///
    /// 表值是 Apple HIG 系统色（`#0088FF/#0091FF` 一档），**不再**是压暗后的泥色。
    /// 表的作用有两个：① 把历史存储值（`#007aff` / `#0066cc` …）归一到同一支色；
    /// ② 按外观给出正确的浅 / 深两档。它**不承担**可读性收敛 —— 那是 `minContrast` 的事。
    static func presetIconHex(storedHex: String?, isDark: Bool) -> String? {
        guard let storedHex else { return nil }
        let key = storedHex.lowercased().hasPrefix("#")
            ? storedHex.lowercased()
            : "#" + storedHex.lowercased()
        return isDark ? darkPresetIconHexes[key] : lightPresetIconHexes[key]
    }

    /// 预设 9 色 × 浅 / 深两档（B2：高纯度 macOS 系统自适应色表）。
    ///
    /// 例外一条：R1/T7 的默认浅色蓝 `#0066cc` 保持原样（它本身 5.57:1 达标，
    /// 归一成 `#0088FF` 只会让默认强调色变浅、对比度倒退）。其余历史键一律归到新两档。
    ///
    /// 旧口径（Plan 10C · T1）为了让 4.5:1 正文阈值成立，把橙 / 黄 / 绿 / 石墨**全局压暗**
    /// 成 `#ee6a00` / `#c07a00` / `#1e9e34` / `#6e6e73`：图标、焦点描边、侧栏磁盘条全部
    /// 落在这张表上，于是「选的是清透橙，画出来是猪肝褐」「选黄等于选橄榄泥」。
    ///
    /// 新口径把两件事彻底分开：
    /// · **着色**（图标 / 焦点框 / 磁盘条 / 选中文字）：命中预设即返回**该档原色**，零运算；
    /// · **可读性**（浅底小字正文）：由调用方传 `minContrast >= 4.5` 显式要求，才走收敛。
    ///
    /// 键同时收录 10 个**历史存储值**（旧默认 `#0066cc`、旧强调色 `#007aff` 等），
    /// 老用户 UserDefaults 里存的仍是旧 hex，不收录就会落空并掉进「自定义压暗」那条路。
    static let presetAdaptivePairs: [String: (light: String, dark: String)] = [
        // —— 9 色主键（浅色档 / 深色档）——
        "#0088ff": ("#0088ff", "#0091ff"),   // 蓝
        "#ff2d55": ("#ff2d55", "#ff375f"),   // 粉
        "#ff9500": ("#ff9500", "#ff9f0a"),   // 橙
        "#ffcc00": ("#ffcc00", "#ffd60a"),   // 黄
        "#34c759": ("#34c759", "#30d158"),   // 绿
        "#af52de": ("#af52de", "#bf5af2"),   // 紫
        "#ff3b30": ("#ff3b30", "#ff453a"),   // 红
        "#5856d6": ("#5856d6", "#5e5ce6"),   // 靛
        "#8e8e93": ("#8e8e93", "#98989d"),   // 石墨
        // —— 旧键 → 同一对新色（历史值不得落空）——
        "#007aff": ("#0088ff", "#0091ff"),   // 旧图标蓝：归一到新的系统蓝一档
        // R1/T7 旧默认浅色蓝：**原样保留**。它本身就是 5.57:1 的达标深蓝，
        // 归一到 #0088FF 只会让默认色变浅、对比度倒退（既有门禁也在钉这件事）。
        "#0066cc": ("#0066cc", "#0091ff"),
        "#ff375f": ("#ff2d55", "#ff375f"),   // 旧强调色粉
        "#0091ff": ("#0088ff", "#0091ff"),   // 深色档蓝作为存储值时仍归蓝
        "#ff9f0a": ("#ff9500", "#ff9f0a"),   // 深色档橙作为存储值时仍归橙
        "#ffd60a": ("#ffcc00", "#ffd60a"),   // 深色档黄
        "#30d158": ("#34c759", "#30d158"),   // 深色档绿
        "#bf5af2": ("#af52de", "#bf5af2"),   // 深色档紫
        "#ff453a": ("#ff3b30", "#ff453a"),   // 深色档红
        "#5e5ce6": ("#5856d6", "#5e5ce6"),   // 深色档靛
        "#98989d": ("#8e8e93", "#98989d"),   // 深色档石墨
        // 视觉打磨：拉大粉色与正红的色相跨度（玫瑰粉，与 #ff453a 明显区分，同时保留旧 #ff2d55/#ff375f 兼容）。
        "#f74f9e": ("#e83889", "#f74f9e"),
        "#e83889": ("#e83889", "#f74f9e"),
    ]

    /// 浅色档（由 `presetAdaptivePairs` 派生，单一真源，禁止另写一份）。
    static let lightPresetIconHexes: [String: String] = presetAdaptivePairs.mapValues { $0.light }

    /// 深色档（同上）。
    static let darkPresetIconHexes: [String: String] = presetAdaptivePairs.mapValues { $0.dark }

    /// 「非文本」阈值的分界（WCAG 1.4.11）：≤ 3.0 视为图标 / 图形 / 焦点描边。
    static let nonTextContrastThreshold: CGFloat = 3.0

    /// 色彩科学的**唯一实现**。
    ///
    /// B2（Plan 10C-R2）新增的清晰分支 —— 先分清**用途**，再决定要不要动色：
    ///
    /// ```
    /// 预设色表命中？
    ///   ├─ minContrast ≤ 3.0（图标 / 焦点框 / 磁盘条 / 选中文字）
    ///   │    → 直接返回该档原色（零运算、零压暗）
    ///   └─ minContrast ≥ 4.5（浅底小字正文）
    ///        ├─ 原色已达标 → 原色
    ///        └─ 未达标     → 走压暗 / 提亮收敛（保色相，暖色向琥珀金微调）
    /// 自定义取色（不在表里）？
    ///   ├─ 原色已达标 → 原色
    ///   └─ 未达标     → 同上收敛路径
    /// ```
    ///
    /// 为什么要把 3.0 与 4.5 分成两条路：把它们合成一条时，为了让亮黄在**正文**上达标，
    /// 必须把亮度砍掉 ~60%，于是同一支黄在**图标**上也变成橄榄泥 —— 用户看到的是
    /// 「我选的黄不是这个黄」。现在图标永远拿苹果原色，正文才做最小必要收敛。
    private static func readableForeground(from base: NSColor,
                                           storedHex: String?,
                                           for appearance: NSAppearance?,
                                           minContrast: CGFloat) -> NSColor {
        let surface = inkSurface(for: appearance)
        let isDark = isDarkAppearance(appearance)
        // ① 预设色表：清透两档，按外观直接查表。
        if let hex = presetIconHex(storedHex: storedHex ?? base.usingColorSpace(.sRGB)?.ffHexString,
                                   isDark: isDark),
           let preset = NSColor(hex: hex) {
            // ①-1 图标 / 焦点框 / 磁盘条：原色直出。
            if minContrast <= nonTextContrastThreshold { return preset }
            // ①-2 正文小字：只有真的不达标才收敛（达标就连收敛都不做）。
            if contrastRatio(preset, surface) >= minContrast { return preset }
            return convergedForeground(from: preset, surface: surface,
                                       isDark: isDark, minContrast: minContrast)
        }
        // ② 自定义取色：先看原色是否已达标 —— 达标的数字色一律原样返回（不改写已可读的颜色）。
        if contrastRatio(base, surface) >= minContrast { return base }
        // ③ 未达标：进入收敛路径。
        return convergedForeground(from: base, surface: surface,
                                   isDark: isDark, minContrast: minContrast)
    }

    /// 收敛路径：逐档调亮度（深色提亮 / 浅色压暗），保住色相与饱和度。
    ///
    /// 暖色区间（黄 / 绿，45°–75°）把色相往暖橙方向推 8°，宁可走琥珀金也不压成灰泥。
    private static func convergedForeground(from base: NSColor,
                                            surface: NSColor,
                                            isDark: Bool,
                                            minContrast: CGFloat) -> NSColor {
        guard let hsb = base.usingColorSpace(.sRGB).map({ rgb -> (h: CGFloat, s: CGFloat, b: CGFloat) in
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            rgb.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            return (h, s, b)
        }) else { return base }
        let hueDegrees = hsb.h * 360
        let hueShifted = (hueDegrees >= 45 && hueDegrees <= 75)
            ? (hsb.h - 8.0 / 360.0)
            : hsb.h
        let saturation = min(1.0, hsb.s * 1.06)
        var brightness = hsb.b
        let step: CGFloat = isDark ? 0.02 : -0.02
        var candidate = base
        for _ in 0..<50 {
            brightness = min(1.0, max(0.0, brightness + step))
            candidate = NSColor(hue: hueShifted, saturation: saturation, brightness: brightness, alpha: 1)
            if contrastRatio(candidate, surface) >= minContrast { return candidate }
            if brightness <= 0 || brightness >= 1 { break }
        }
        // 兜底：纯黑 / 纯白 —— 宁可失去色相，也不能让字读不出来。
        return isDark ? .white : .black
    }

    /// 压在高亮强调色**之上**的前景色（勾选框 `✓`、主按钮文字）。
    ///
    /// 判据是强调色自身的相对亮度：`L > 0.42`（黄 / 亮绿 / 浅青）配深墨色，
    /// 其余配纯白。为什么不用对比度循环：这里只有一个二选一，算清楚阈值比
    /// 逐档试探更可预测，也更好被单测钉死。
    static func onAccentForeground(for color: NSColor? = nil) -> NSColor {
        let base = color ?? current
        let luminance = relativeLuminance(base)
        return luminance > 0.42
            ? FFDesign.Color.srgb(0x1A / 255.0, 0x1A / 255.0, 0x1A / 255.0)
            : .white
    }
}

// MARK: - Plan 10C · T1 响应式强调色真源

/// 强调色的**响应式真源**：SwiftUI 视图订阅它，切换主题色 1 帧内全窗同步。
///
/// 为什么必须有它（真机缺陷 A）：全仓 50+ 处 SwiftUI 视图直接读静态 `FFAccent.current`，
/// 而 `UI/SwiftUI/` 目录对 `.accentColorChanged` 的订阅数为 **0** —— SwiftUI 的依赖图
/// 完全看不见静态 getter 的返回值变化。于是从黄色切粉色后，左侧「位置 → Iris-Data」
/// 磁盘进度条、右侧「外观 → 主题 → 浅色」预览卡描边与文字全部停在旧黄色，
/// 必须切走再切回那张卡才刷新。
///
/// 用法（唯一的正确写法）：
/// ```swift
/// @ObservedObject private var accentStore = FFAccentStore.shared
/// ...
/// Color(nsColor: accentStore.color)
/// ```
/// 只要视图读过 `accentStore.color` 或 `accentStore.revision`，`@Published` 就会在切色时
/// 让它整体失效重算 —— 这就是「1 帧内全窗同步」的全部机制。
@MainActor
final class FFAccentStore: ObservableObject {
    static let shared = FFAccentStore()

    /// 当前强调色的 hex（小写、带 `#`）。
    @Published private(set) var hex: String
    /// 单调递增的版本号。外观切换（深浅）/ 系统强调色变化也会推进它 ——
    /// 这两类事件同样改变「可读前景」的解析结果，视图必须重算。
    @Published private(set) var revision: Int = 0

    private init() {
        hex = FFAccent.currentHex
        observeEnvironment()
    }

    /// 当前强调色（视图请一律读这里，不要再读 `FFAccent.current`）。
    var color: NSColor { NSColor(hex: hex) ?? FFAccent.current }

    /// 当前强调色的**可读前景**（图标 / 焦点描边 / 选中文字）。
    ///
    /// 默认走 WCAG 非文本 3.0:1（Plan 10C · T1 色彩科学），预设色表直接查表。
    func readableForeground(minContrast: CGFloat = 3.0) -> NSColor {
        FFAccent.readableForeground(from: color, for: nil, minContrast: minContrast)
    }

    /// 显式推进（由 `FFAccent.set(hex:)` 调用：先落存储、再推真源、最后广播通知）。
    func apply(hex newHex: String) {
        let normalized = newHex.lowercased().hasPrefix("#")
            ? newHex.lowercased()
            : "#" + newHex.lowercased()
        if normalized != hex { hex = normalized }
        revision &+= 1
    }

    /// 外观与系统强调色变化同样要推进 revision（可读前景按外观分档解析）。
    private func observeEnvironment() {
        NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision &+= 1 }
        }
        DistributedNotificationCenter.default.addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision &+= 1 }
        }
    }
}

// MARK: - FFSwipeThrottler（两指轻扫节流）

/// Wave3 Task 5: 两指轻扫节流器——前进/后退动画进行中忽略重复轻扫（500ms 节流窗口）。
/// FileListView 与 FileGridView 共用同一套轻扫判定逻辑（两个面板各自独立实例）。
/// 主线程专用（仅在 swipeWithEvent 中调用）。
final class FFSwipeThrottler {
    /// 节流窗口（秒）
    private let interval: TimeInterval
    /// 上次接受轻扫的时间戳
    private var lastAcceptedAt: TimeInterval = 0

    init(interval: TimeInterval = 0.5) {
        self.interval = interval
    }

    /// 距上次有效轻扫超过节流窗口时返回 true，并记录本次时间戳
    func shouldAccept() -> Bool {
        let now = Date().timeIntervalSince1970
        guard now - lastAcceptedAt >= interval else { return false }
        lastAcceptedAt = now
        return true
    }
}

// MARK: - FFPaneMenuBuilder（列表/网格视图共享右键菜单）

/// 统一构建文件面板右键菜单：FileListView 与 FileGridView 共用同一套菜单结构与 action
/// （架构统一：两种视图只是排列方式不同，右键操作完全一致）。
/// 所有 item 的 action 用 #selector 静态引用 FFPaneActionsController 的方法，
/// target 传入 actionsController（v0.7.3 起两个视图的操作统一委托给控制器）。
/// 用 #selector 而非 Selector("字符串")：方法改名/删除时编译期即报错，
/// 避免菜单静默失效（旧写法曾导致 20 个 selector 失去静态检查）。
enum FFPaneMenuBuilder {

    /// 构建右键菜单
    /// - Parameters:
    ///   - target: 接收 action 的对象（通常为 FFPaneActionsController，需实现全部 selector）
    ///   - isLeft: 当前面板是否为左侧（决定"移动到/复制到另一面板"箭头方向）
    ///   - tagsSubmenu: 标签二级菜单（nil 则不添加标签项）
    static func buildMenu(for target: AnyObject, isLeft: Bool, tagsSubmenu: NSMenu?) -> NSMenu {
        let menu = NSMenu()

        // R4-10：撤销/重做属于 编辑 菜单，不再排在文件右键菜单首位——
        // 文件菜单的第一项应该是「打开」，而不是两个和当前选中无关的全局命令。
        // 1. 打开
        menu.addItem(withTitle: "打开", action: #selector(FFPaneActionsController.openSelected(_:)), keyEquivalent: "")
        // T01（Plan 07）：「打开方式 ▸」紧跟「打开」（仅单选普通文件时显示，由 menuNeedsUpdate 控制）
        let openWithItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.openWith,
                                        action: nil,
                                        keyEquivalent: "")
        openWithItem.image = FFIcon.template(.arrowUpForwardApp, size: FFIcon.Metrics.menu)
        openWithItem.submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.openWith)
        openWithItem.isHidden = true
        // B7 #4 → v0.8.1 Task 3.2：文案统一为「在新卡片中打开」（仅单个文件夹时显示）
        let newTabItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.openInNewCard,
                                      action: #selector(FFPaneActionsController.openInNewTab(_:)),
                                      keyEquivalent: "")
        newTabItem.image = FFIcon.template(.externalLink, size: FFIcon.Metrics.menu)
        newTabItem.isHidden = true
        // 2. 分隔线
        menu.addItem(.separator())
        // 3. 复制
        let copyItem = menu.addItem(withTitle: "复制", action: #selector(FFPaneActionsController.copySelected(_:)), keyEquivalent: "c")
        copyItem.image = FFIcon.template(.copy, size: FFIcon.Metrics.menu)
        // 4. 剪切
        let cutItem = menu.addItem(withTitle: "剪切", action: #selector(FFPaneActionsController.cutSelected(_:)), keyEquivalent: "x")
        cutItem.image = FFIcon.template(.scissors, size: FFIcon.Metrics.menu)
        // 5. 粘贴
        let pasteItem = menu.addItem(withTitle: "粘贴", action: #selector(FFPaneActionsController.pasteSelected(_:)), keyEquivalent: "v")
        pasteItem.image = FFIcon.template(.clipboardPaste, size: FFIcon.Metrics.menu)
        // T03（Plan 07）· ⌥⌘V 移动粘贴：按住 ⌥ 时原地替换「粘贴」。
        //
        // 为什么用 isAlternate 而不是另加一项常驻：macOS 的「按住 Option 换文案」是菜单原生能力，
        // 常驻会让菜单列表无端长一行，且用户不知道它和「粘贴」什么区别。
        // 动作复用 `menuMovePaste`（走 performPasteOperation(.cut)），撤销/进度/缓存失效全链路复用。
        let movePasteItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.movePaste,
                                         action: #selector(FFPaneActionsController.movePasteSelected(_:)),
                                         keyEquivalent: "v")
        movePasteItem.image = FFIcon.template(.arrowRightToLine, size: FFIcon.Metrics.menu)
        movePasteItem.keyEquivalentModifierMask = [.command, .option]
        movePasteItem.isAlternate = true
        // T02（Plan 07）：⌘D 制作副本（与主菜单「编辑 → 制作副本」同一出口）。
        let duplicateItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.duplicate,
                                         action: #selector(FFPaneActionsController.duplicateSelected(_:)),
                                         keyEquivalent: "d")
        duplicateItem.image = FFIcon.template(.plusRectangleOnRectangle, size: FFIcon.Metrics.menu)
        // T10（Plan 07）：制作替身（软链接）。默认隐藏，由 updateMainMenu 按选中态放出。
        let makeAliasItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.makeAlias,
                                         action: #selector(FFPaneActionsController.makeAliasSelected(_:)),
                                         keyEquivalent: "")
        makeAliasItem.image = FFIcon.template(.link2, size: FFIcon.Metrics.menu)
        // T10（Plan 07）：显示原身（仅单选软链接 / Alias 时出现）。
        let showOriginalItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.showOriginal,
                                            action: #selector(FFPaneActionsController.showOriginalSelected(_:)),
                                            keyEquivalent: "")
        showOriginalItem.image = FFIcon.template(.arrowUpRight, size: FFIcon.Metrics.menu)
        showOriginalItem.isHidden = true
        // Wave2 P1：拷贝路径（多选时每行一个路径，写入系统剪贴板）
        let copyPathItem = menu.addItem(withTitle: "拷贝路径", action: #selector(FFPaneActionsController.copyPathsSelected(_:)), keyEquivalent: "")
        copyPathItem.image = FFIcon.template(.link, size: FFIcon.Metrics.menu)
        // 6. 分隔线
        menu.addItem(.separator())
        // 7. 移动到 ▸（N06：二级子菜单，子项由 updateMainMenu 按卡池重建）
        //
        // 为什么改成子菜单：三栏 + 轨道堆叠后目标可能是 4–6 张卡，平铺会把
        // 「重命名 / 移到废纸篓」挤到菜单外；而「另一面板」只是其中最常用的一个。
        // 父项自身不挂 action（NSMenuItem 有 submenu 时点击只会展开），
        // 因此旧 selector 全部下沉为子项，行为不变。
        let moveItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.moveToOtherPane,
                                    action: nil,
                                    keyEquivalent: "")
        // R00b（2026-12-03，Plan 05）：与底坞「移动到…」统一用右上箭头 `↗`，
        // 不再用「带 + 的文件夹」（会与新建文件夹撞形）。
        moveItem.image = FFIcon.template(.arrowUpRight, size: FFIcon.Metrics.menu)
        moveItem.submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.moveToOtherPane)
        // 7b. T05（Plan 07）· 共享…（系统 NSSharingServicePicker，含隔空投送）。
        // 位置紧跟跨栏搬运组之后：都属于「把文件送到别处」，语义连续。
        let shareMenuItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.share,
                                         action: #selector(FFPaneActionsController.shareSelected(_:)),
                                         keyEquivalent: "")
        shareMenuItem.image = FFIcon.template(.squareAndArrowUp, size: FFIcon.Metrics.menu)
        // 8. 复制到 ▸
        let copyOtherItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.copyToOtherPane,
                                         action: nil,
                                         keyEquivalent: "")
        copyOtherItem.image = FFIcon.template(.copy, size: FFIcon.Metrics.menu)
        copyOtherItem.submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.copyToOtherPane)
        // 9. 在对侧面板打开（仅文件夹，由 menuNeedsUpdate 动态显示）
        let openOtherItem = menu.addItem(withTitle: "在对侧面板打开", action: #selector(FFPaneActionsController.openInOtherPane(_:)), keyEquivalent: "")
        openOtherItem.image = FFIcon.template(.columns2, size: FFIcon.Metrics.menu)
        openOtherItem.isHidden = true
        // 9b. T08（Plan 07）· 在访达中显示（NSWorkspace.activateFileViewerSelecting）。
        // 与面包屑「在访达中打开」（打开目录本身）语义不同：这里是把「这一批选中项」
        // 交给 Finder 并选中它们，用于「我要用 Finder 的别的功能处理这几个文件」。
        let revealSelectingItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.revealInFinderSelecting,
                                               action: #selector(FFPaneActionsController.revealInFinderSelecting(_:)),
                                               keyEquivalent: "")
        revealSelectingItem.image = FFIcon.template(.folderOpen, size: FFIcon.Metrics.menu)
        // 9c. T08（Plan 07）· 在内置终端中打开（仅单选文件夹 + 终端插件启用）。
        // 文案刻意与面包屑的「在终端中打开」（系统终端）区分，避免两个同名项做不同事。
        let builtInTerminalItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.openInBuiltInTerminal,
                                               action: #selector(FFPaneActionsController.openInBuiltInTerminal(_:)),
                                               keyEquivalent: "")
        builtInTerminalItem.image = FFIcon.template(.terminal, size: FFIcon.Metrics.menu)
        builtInTerminalItem.isHidden = true
        // 10. 分隔线
        menu.addItem(.separator())
        // 11. 重命名
        let renameItem = menu.addItem(withTitle: "重命名", action: #selector(FFPaneActionsController.renameSelected(_:)), keyEquivalent: "")
        renameItem.image = FFIcon.template(.pencil, size: FFIcon.Metrics.menu)
        // 11b. 批量重命名…（R4-11：选中 >= 2 文件时可用，否则禁用并给 tooltip）
        let batchRenameItem = menu.addItem(withTitle: FFNaming.batchRenameTitle,
                                           action: #selector(FFPaneActionsController.batchRenameSelected(_:)),
                                           keyEquivalent: "")
        batchRenameItem.image = FFIcon.template(.penLine, size: FFIcon.Metrics.menu)
        batchRenameItem.isHidden = true  // 由 updateMainMenu 按选中数量控制
        // 12. 移动到废纸篓（红色文字；R4-06 与主菜单同名）
        let deleteItem = menu.addItem(withTitle: FFNaming.moveToTrashBase, action: #selector(FFPaneActionsController.deleteSelected(_:)), keyEquivalent: "\u{7F}")
        deleteItem.image = FFIcon.template(.trash2, size: FFIcon.Metrics.menu)
        let redAttrs: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.systemRed]
        deleteItem.attributedTitle = NSAttributedString(string: FFNaming.moveToTrashBase, attributes: redAttrs)
        // T07（Plan 07）· 按住 ⌥ 时原地替换为「立即删除…」。
        // 与主菜单「文件」保持同一语义：isAlternate + 同键位 + 红色标题；
        // 真正执行前强制 `.critical` 二次确认（见 DeleteConfirmDialog.confirmImmediateDelete）。
        let deleteImmediatelyItem = menu.addItem(withTitle: FFNaming.deleteImmediatelyTitle,
                                                 action: #selector(FFPaneActionsController.deleteImmediately(_:)),
                                                 keyEquivalent: "\u{7F}")
        deleteImmediatelyItem.image = FFIcon.template(.trash2, size: FFIcon.Metrics.menu)
        deleteImmediatelyItem.keyEquivalentModifierMask = [.command, .option]
        deleteImmediatelyItem.isAlternate = true
        deleteImmediatelyItem.attributedTitle = NSAttributedString(
            string: FFNaming.deleteImmediatelyTitle, attributes: redAttrs)
        // 13. 分隔线
        menu.addItem(.separator())
        // 14. 新建文件夹
        let newFolderItem = menu.addItem(withTitle: "新建文件夹", action: #selector(FFPaneActionsController.createDirectory(_:)), keyEquivalent: "n")
        newFolderItem.image = FFIcon.template(.folderPlus, size: FFIcon.Metrics.menu)
        // 14b. T06（Plan 07）· 新建空白文件 ▸（仅目录空白区右键时放出）。
        let newBlankFileItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.newBlankFile,
                                            action: nil,
                                            keyEquivalent: "")
        newBlankFileItem.image = FFIcon.template(.fileText, size: FFIcon.Metrics.menu)
        newBlankFileItem.submenu = NSMenu(title: FFDynamicContextMenuBuilder.Titles.newBlankFile)
        newBlankFileItem.isHidden = true
        // 14c. T04（Plan 07）· 压缩为 ZIP / 解压到此处 / 解压到文件夹。
        // 三个都默认隐藏：压缩要有选中项、解压要单选 .zip，都由 updateMainMenu 判定。
        let compressItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.compressToZip,
                                        action: #selector(FFPaneActionsController.compressToZip(_:)),
                                        keyEquivalent: "")
        compressItem.image = FFIcon.template(.fileArchive, size: FFIcon.Metrics.menu)
        compressItem.isHidden = true
        let extractHereItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.extractHere,
                                           action: #selector(FFPaneActionsController.extractZipHere(_:)),
                                           keyEquivalent: "")
        extractHereItem.image = FFIcon.template(.archive, size: FFIcon.Metrics.menu)
        extractHereItem.isHidden = true
        let extractToFolderItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.extractToFolder,
                                               action: #selector(FFPaneActionsController.extractZipToFolder(_:)),
                                               keyEquivalent: "")
        extractToFolderItem.image = FFIcon.template(.folderPlus, size: FFIcon.Metrics.menu)
        extractToFolderItem.isHidden = true
        // 15. 用所选项目新建文件夹（选中数量在 menuNeedsUpdate 中动态更新标题）
        // v0.7.4 项 6：标题 "用所选 X 个项目新建文件夹"，X 由 updateMainMenu 填充
        let folderFromSelectionItem = menu.addItem(
            withTitle: "用所选项目新建文件夹",
            action: #selector(FFPaneActionsController.createFolderFromSelection(_:)),
            keyEquivalent: ""
        )
        folderFromSelectionItem.image = FFIcon.template(.folderPlus, size: FFIcon.Metrics.menu)
        folderFromSelectionItem.isHidden = true  // 无选中时隐藏，由 updateMainMenu 控制
        // 15b. v0.8.1 Task 3.2：空白画布专属项（默认隐藏，仅空白右键时由 updateMainMenu 放出）
        let terminalHereItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.openTerminalHere,
                                            action: #selector(FFPaneActionsController.openTerminalHere(_:)),
                                            keyEquivalent: "")
        terminalHereItem.image = FFIcon.template(.terminal, size: FFIcon.Metrics.menu)
        terminalHereItem.isHidden = true
        let toggleHiddenItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.toggleHiddenFiles,
                                            action: #selector(FFPaneActionsController.toggleHiddenFilesFromMenu(_:)),
                                            keyEquivalent: "")
        toggleHiddenItem.image = FFIcon.template(.eye, size: FFIcon.Metrics.menu)
        toggleHiddenItem.isHidden = true
        // 16. 分隔线
        menu.addItem(.separator())
        // 17. 添加到我的收藏
        let favItem = menu.addItem(withTitle: "添加到我的收藏", action: #selector(FFPaneActionsController.addToFavorites(_:)), keyEquivalent: "")
        favItem.image = FFIcon.template(.star, size: FFIcon.Metrics.menu)
        // 18. 标签（二级菜单）
        if let tagsSubmenu = tagsSubmenu {
            let tagsItem = menu.addItem(withTitle: "标签", action: nil, keyEquivalent: "")
            tagsItem.image = FFIcon.template(.tag, size: FFIcon.Metrics.menu)
            tagsItem.submenu = tagsSubmenu
        }
        // 18b. v0.8.1 Task 3.2：在卡片中预览与编辑（仅单个文本类文件，由 menuNeedsUpdate 控制）
        let previewInCardItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.previewInCard,
                                             action: #selector(FFPaneActionsController.previewInCard(_:)),
                                             keyEquivalent: "")
        previewInCardItem.image = FFIcon.template(.fileCode, size: FFIcon.Metrics.menu)
        previewInCardItem.isHidden = true
        // 18c. v0.8.1 Task 3.1/3.2：放入 Drop Stack 暂存篮
        let dropStackItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.addToDropStack,
                                         action: #selector(FFPaneActionsController.addToDropStack(_:)),
                                         keyEquivalent: "")
        dropStackItem.image = FFIcon.template(.trayAndArrowDown, size: FFIcon.Metrics.menu)
        // 19. 按类型自动打标签（F-06：菜单不出现 AI 字样）
        let aiTagItem = menu.addItem(withTitle: "按类型自动打标签", action: #selector(FFPaneActionsController.generateAITags(_:)), keyEquivalent: "")
        aiTagItem.image = FFIcon.template(.sparkles, size: FFIcon.Metrics.menu)
        // 20. 重复文件扫描（R4-06：与侧栏/工具菜单同名，去掉「查重」口语缩写）
        let dupItem = menu.addItem(withTitle: FFNaming.duplicateScanBase, action: #selector(FFPaneActionsController.duplicateScan(_:)), keyEquivalent: "")
        dupItem.image = FFIcon.template(.scanSearch, size: FFIcon.Metrics.menu)
        // 20b. v0.8.1 Task 3.2：⚡ 快捷整理（本地规则优先，Phase 5 接路由器）
        let quickOrganizeItem = menu.addItem(withTitle: FFDynamicContextMenuBuilder.Titles.quickOrganize,
                                              action: #selector(FFPaneActionsController.quickOrganize(_:)),
                                              keyEquivalent: "")
        quickOrganizeItem.image = FFIcon.template(.boltFill, size: FFIcon.Metrics.menu)
        // J3-10: 批量整理（R4-06：与侧栏/工具注册表同名；预览 Sheet 仍按目录范围执行）
        let organizeItem = menu.addItem(withTitle: FFNaming.batchOrganizeBase, action: #selector(FFPaneActionsController.organizeCurrentDirectory(_:)), keyEquivalent: "")
        organizeItem.image = FFIcon.template(.folderTree, size: FFIcon.Metrics.menu)
        // 21. 分隔线
        menu.addItem(.separator())
        // 22. 显示简介
        // 不设 keyEquivalent：⌘I 归主菜单的区内详情栏，避免右键菜单抢占后弹出旧简介窗口
        let infoItem = menu.addItem(withTitle: "显示简介", action: #selector(FFPaneActionsController.showInfoMenu(_:)), keyEquivalent: "")
        infoItem.image = FFIcon.template(.info, size: FFIcon.Metrics.menu)

        // 设置 target 与快捷键修饰键（与访达一致：⌘N 新建文件夹用 ⇧⌘N）
        for item in menu.items where item.action != nil {
            item.target = target
            // isAlternate 项自己带修饰键（⌥⌘V / ⌥⌘⌫），这里绝不能覆盖 ——
            // 覆盖后「按住 ⌥ 切换」的物理键位就变成纯 ⌘V / ⌘⌫，正好与相邻的常驻项撞键。
            if item.isAlternate { continue }
            if item.keyEquivalent == "n" {
                item.keyEquivalentModifierMask = [.command, .shift]
            } else if !item.keyEquivalent.isEmpty {
                item.keyEquivalentModifierMask = .command
            }
        }
        return menu
    }
}

// MARK: - FFPaneStateOverlayView（任务 T12：统一加载/空/错误/操作状态视图）

/// 面板状态呈现模式。
enum FFPaneOverlayMode: Equatable {
    case content        // 正常内容，overlay 隐藏
    case loading        // 加载中（列表为空时全屏）
    case empty          // 空状态（全屏）
    case error          // 错误（列表为空时全屏，否则顶部横幅）
    case operation      // 删除/撤销/重做进行中（顶部横幅，不遮挡列表）
}

/// 错误/空状态下的"重试"语义。
enum FFPaneRetryKind: Equatable {
    case none           // 无重试
    case reload         // 重新加载目录（refresh）
    case deleteRetry    // 重试删除失败项（deleteSelected，失败项仍保留在选中集）
    case clearFilters   // C12：清除搜索/标签筛选后刷新（空态下一步）
    case reconnect      // C12：重试连接断开的网络卷（SMBBridge.reconnectSavedConnections）
    case createFolder   // Plan 14+ Batch 8：空文件夹下一步改为新建文件夹
}

/// 面板状态 → 呈现描述（纯函数，由 PaneState 真值驱动，不复制业务状态）。
// B7 #4：文件夹右键「在新标签页中打开」

struct FFPaneStateDescriptor: Equatable {
    let mode: FFPaneOverlayMode
    let isFullScreen: Bool
    let icon: FFIconName?
    let title: String
    let subtitle: String
    let showsSpinner: Bool
    let showsRetry: Bool
    let retryKind: FFPaneRetryKind
    /// 权限类错误：显示「打开系统设置」直达「隐私与安全性 › 文件和文件夹」
    var showsOpenSettings: Bool = false
    /// C12（§5.37 冻结）：中性下一步按钮文案（全屏态唯一操作按钮）。
    /// nil 时回落「重试」；权限态由 showsOpenSettings 接管为「打开系统设置」。
    var nextStepTitle: String? = nil

    /// 由 PaneState 计算呈现描述。优先级：删除中 > 错误 > 加载 > 空 > 内容。
    /// - 删除中：顶部横幅进度（不遮挡列表）
    /// - 错误 + 列表为空：全屏错误 + 重试
    /// - 错误 + 列表非空（删除部分失败）：顶部横幅 + 重试删除失败项
    /// - 加载 + 列表为空：全屏加载
    /// - 列表为空：区分首次无路径 / 搜索无结果 / 标签筛选 / 文件夹为空
    static func make(from state: PaneState) -> FFPaneStateDescriptor {
        // C12（§5.37 冻结）：六态逐态全屏，每态 = 单色 SF 大图标 + 一句事实 + 一个中性下一步按钮。
        // 网络卷断开是独立态，优先级高于错误/空态；删除进度与智能文件夹说明保持非阻塞横幅。
        if let volume = state.networkVolumeDisconnected {
            return FFPaneStateDescriptor(
                mode: .error, isFullScreen: true, icon: .wifiOff,
                title: "网络卷已断开",
                subtitle: "连接「\(volume)」失败。检查网络后重试，或切换到本机目录。",
                showsSpinner: false, showsRetry: true, retryKind: .reconnect,
                showsOpenSettings: false,
                nextStepTitle: "重试连接",
            )
        }

        if state.isDeleting {
            let count = state.selectedFiles.count
            return FFPaneStateDescriptor(
                mode: .operation, isFullScreen: false,
                icon: .refreshCw,
                title: count > 0 ? "正在删除 \(count) 个项目…" : "正在处理文件操作…",
                subtitle: "操作在后台执行，完成后列表自动更新",
                showsSpinner: true, showsRetry: false, retryKind: .none
            )
        }

        if let error = state.error {
            // J5：错误正文不得是系统英文原文，统一经 FFErrorText 转成中文 + 下一步。
            let msg = FFErrorText.humanize(error)
            let failedCount = state.deleteFailedPaths.count
            let isPartialFailure = !state.files.isEmpty
            // §7 回归（第一百一十三轮用户显式接受）：操作部分失败也逐态全屏，列表被遮。
            return FFPaneStateDescriptor(
                mode: .error, isFullScreen: true, icon: .triangleAlert,
                title: isPartialFailure && failedCount > 0
                    ? "\(failedCount) 个项目删除失败" : msg.title,
                subtitle: msg.detail.isEmpty ? "点「重新加载」再试一次。" : msg.detail,
                showsSpinner: false, showsRetry: true,
                retryKind: isPartialFailure && failedCount > 0 ? .deleteRetry : .reload,
                showsOpenSettings: msg.isPermission,
                nextStepTitle: isPartialFailure && failedCount > 0 ? "重试失败项" : "重新加载",
            )
        }

        // B3 SF-4 review C1：Spotlight 完全未索引 → 明确不可用状态页（不伪装成空结果）。
        if let message = state.smartFolderUnavailableMessage {
            return FFPaneStateDescriptor(
                mode: .empty, isFullScreen: true, icon: .circleAlert,
                title: "智能文件夹不可用", subtitle: message,
                showsSpinner: false, showsRetry: false, retryKind: .none
            )
        }

        if state.isLoading && state.files.isEmpty {
            return FFPaneStateDescriptor(
                mode: .loading, isFullScreen: true, icon: nil,
                title: "正在加载…", subtitle: "",
                showsSpinner: true, showsRetry: false, retryKind: .none
            )
        }

        if state.files.isEmpty {
            // review C1/I6：部分索引/结果截断说明作为空态副标题（非阻塞）。
            if let note = state.smartFolderStatusNote {
                return FFPaneStateDescriptor(
                    mode: .empty, isFullScreen: true, icon: .search,
                    title: "没有匹配项", subtitle: note,
                    showsSpinner: false, showsRetry: true, retryKind: .clearFilters,
                    showsOpenSettings: false,
                    nextStepTitle: "清除筛选",
                )
            }
            if state.isSmartFolder {
                return FFPaneStateDescriptor(
                    mode: .empty, isFullScreen: true, icon: .folder,
                    title: "没有匹配项",
                    subtitle: "该智能文件夹当前没有匹配的文件",
                    showsSpinner: false, showsRetry: true, retryKind: .clearFilters,
                    showsOpenSettings: false,
                    nextStepTitle: "清除筛选",
                )
            }
            if state.path.isEmpty {
                return FFPaneStateDescriptor(
                    mode: .empty, isFullScreen: true, icon: .panelLeft,
                    title: "打开一个文件夹",
                    subtitle: "在侧边栏选择一个文件夹开始浏览",
                    showsSpinner: false, showsRetry: true, retryKind: .reload,
                    showsOpenSettings: false,
                    nextStepTitle: "重新加载",
                )
            }
            if !state.searchQuery.isEmpty {
                return FFPaneStateDescriptor(
                    mode: .empty, isFullScreen: true, icon: .search,
                    title: "未找到匹配项",
                    subtitle: "没有名称与「\(state.searchQuery)」匹配的项目",
                    showsSpinner: false, showsRetry: true, retryKind: .clearFilters,
                    showsOpenSettings: false,
                    nextStepTitle: "清除筛选",
                )
            }
            if state.tagFilter != nil {
                return FFPaneStateDescriptor(
                    mode: .empty, isFullScreen: true, icon: .tag,
                    title: "没有符合所选标签的项目",
                    subtitle: "移除标签筛选或选择其他标签",
                    showsSpinner: false, showsRetry: true, retryKind: .clearFilters,
                    showsOpenSettings: false,
                    nextStepTitle: "清除筛选",
                )
            }
            return FFPaneStateDescriptor(
                mode: .empty, isFullScreen: true, icon: .folder,
                title: "此文件夹为空",
                subtitle: "将文件拖到这里开始整理，或新建一个文件夹",
                showsSpinner: false, showsRetry: true, retryKind: .createFolder,
                showsOpenSettings: false,
                nextStepTitle: "新建文件夹",
            )
        }

        // 有结果时的部分索引/截断说明：顶部非阻塞横幅，不遮挡列表。
        if let note = state.smartFolderStatusNote {
            return FFPaneStateDescriptor(
                mode: .operation, isFullScreen: false, icon: .info,
                title: note, subtitle: "",
                showsSpinner: false, showsRetry: false, retryKind: .none
            )
        }

        return FFPaneStateDescriptor(
            mode: .content, isFullScreen: false, icon: nil,
            title: "", subtitle: "",
            showsSpinner: false, showsRetry: false, retryKind: .none
        )
    }

}

/// 面板状态浮层视图：全屏（loading/empty/error）+ 顶部横幅（operation/删除部分失败）。
/// 由 PaneState 真值驱动：自行订阅 viewModel.$state（主线程），状态回 content 时隐藏。
/// 不遮挡列表布局——浮层是独立叠加层，列表布局与约束不受任何状态切换影响。
final class FFPaneStateOverlayView: NSView {

    weak var viewModel: PaneViewModel? {
        didSet {
            cancellable?.cancel()
            guard let viewModel = viewModel else {
                apply(FFPaneStateDescriptor.make(from: PaneState()))
                return
            }
            cancellable = viewModel.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    self?.apply(FFPaneStateDescriptor.make(from: state))
                }
            apply(FFPaneStateDescriptor.make(from: viewModel.state))
        }
    }

    /// Plan 14+ Batch 8：空文件夹「新建文件夹」CTA 回调（未注入时回退 responder chain）。
    var onCreateFolder: (() -> Void)?

    private var cancellable: AnyCancellable?
    private let fullStack = NSStackView()
    private let fullSpinner = NSProgressIndicator()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "重试", target: nil, action: nil)
    /// 权限类错误时的定向引导（J5：无权限不能只告诉用户「失败了」）
    private let settingsButton = NSButton(title: "打开系统设置", target: nil, action: nil)
    private let bannerView = NSView()
    private let bannerSpinner = NSProgressIndicator()
    private let bannerIcon = NSImageView()
    private let bannerLabel = NSTextField(labelWithString: "")
    private let bannerSubtitle = NSTextField(labelWithString: "")
    private let bannerRetryButton = NSButton(title: "重试", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        apply(FFPaneStateDescriptor.make(from: PaneState()))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        apply(FFPaneStateDescriptor.make(from: PaneState()))
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        fullSpinner.style = .spinning
        fullSpinner.controlSize = .regular
        fullSpinner.isDisplayedWhenStopped = false
        fullSpinner.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = NSColor.secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = FFDesign.Text.baseEmphasis
        titleLabel.textColor = NSColor.labelColor
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = FFDesign.Text.sm
        subtitleLabel.textColor = NSColor.secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 3
        // **W7-4**：文案必须能被压窄（否则半宽卡下它会撑破栈宽并左右被裁）。
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        // **W7-4**：三枚按钮统一换成 **30pt 连续曲率液态玻璃胶囊**。
        //
        // 旧实现是 AppKit 传统 `.rounded` 小灰钮（高约 20pt、圆角 5pt）——
        // 在满屏玻璃卡里明显不是一套东西，而且「打开系统设置」这种主操作读上去
        // 跟「重试」一样次要。现在：主操作走强调色胶囊，重试走中性玻璃次胶囊。
        configureCapsuleButton(retryButton, primary: false)
        retryButton.target = self
        retryButton.action = #selector(retryTapped)

        configureCapsuleButton(settingsButton, primary: true)
        settingsButton.target = self
        settingsButton.action = #selector(openPrivacySettings)
        settingsButton.isHidden = true

        fullStack.orientation = .vertical
        fullStack.alignment = .centerX
        fullStack.spacing = 8
        fullStack.translatesAutoresizingMaskIntoConstraints = false
        fullStack.addArrangedSubview(fullSpinner)
        fullStack.addArrangedSubview(iconView)
        fullStack.addArrangedSubview(titleLabel)
        fullStack.addArrangedSubview(subtitleLabel)
        fullStack.addArrangedSubview(retryButton)
        fullStack.addArrangedSubview(settingsButton)

        bannerView.wantsLayer = true
        bannerView.layer?.backgroundColor = ffLayerColor(
            NSColor.controlBackgroundColor.withAlphaComponent(0.98), in: effectiveAppearance)
        bannerView.translatesAutoresizingMaskIntoConstraints = false

        bannerSpinner.style = .spinning
        bannerSpinner.controlSize = .small
        bannerSpinner.isDisplayedWhenStopped = false
        bannerSpinner.translatesAutoresizingMaskIntoConstraints = false

        bannerIcon.imageScaling = .scaleProportionallyDown
        bannerIcon.contentTintColor = NSColor.secondaryLabelColor
        bannerIcon.translatesAutoresizingMaskIntoConstraints = false

        bannerLabel.font = FFDesign.Text.captionEmphasis
        bannerLabel.textColor = NSColor.labelColor
        bannerLabel.lineBreakMode = .byTruncatingTail
        bannerLabel.translatesAutoresizingMaskIntoConstraints = false

        bannerSubtitle.font = FFDesign.Text.xs
        bannerSubtitle.textColor = NSColor.secondaryLabelColor
        bannerSubtitle.lineBreakMode = .byTruncatingMiddle
        bannerSubtitle.translatesAutoresizingMaskIntoConstraints = false

        // **W7-4**：横幅内的重试钮同样改胶囊（横幅高度有限，用 22pt 小胶囊）。
        bannerRetryButton.isBordered = false
        bannerRetryButton.font = FFDesign.Font.system(11, weight: .medium)
        bannerRetryButton.translatesAutoresizingMaskIntoConstraints = false
        bannerRetryButton.target = self
        bannerRetryButton.action = #selector(retryTapped)

        bannerView.addSubview(bannerSpinner)
        bannerView.addSubview(bannerIcon)
        bannerView.addSubview(bannerLabel)
        bannerView.addSubview(bannerSubtitle)
        bannerView.addSubview(bannerRetryButton)

        addSubview(fullStack)
        addSubview(bannerView)

        // 未挂载或折叠时可能只有零宽，居中和图标尺寸不变，允许临时放弃两侧留白。
        let contentWidth = fullStack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48)
        contentWidth.priority = NSLayoutConstraint.Priority(999)
        NSLayoutConstraint.activate([
            fullStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            fullStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentWidth,
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualTo: fullStack.widthAnchor),
            titleLabel.widthAnchor.constraint(lessThanOrEqualTo: fullStack.widthAnchor),
            fullSpinner.widthAnchor.constraint(equalToConstant: 24),
            fullSpinner.heightAnchor.constraint(equalToConstant: 24),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),

            bannerView.topAnchor.constraint(equalTo: topAnchor),
            bannerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bannerView.trailingAnchor.constraint(equalTo: trailingAnchor),

            bannerSpinner.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor, constant: 12),
            bannerSpinner.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor, constant: -8),
            bannerIcon.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor, constant: 12),
            bannerIcon.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor, constant: -8),
            bannerIcon.widthAnchor.constraint(equalToConstant: 14),
            bannerIcon.heightAnchor.constraint(equalToConstant: 14),

            bannerLabel.leadingAnchor.constraint(equalTo: bannerSpinner.trailingAnchor, constant: 8),
            bannerLabel.trailingAnchor.constraint(lessThanOrEqualTo: bannerRetryButton.leadingAnchor, constant: -8),
            bannerLabel.topAnchor.constraint(equalTo: bannerView.topAnchor, constant: 6),

            bannerSubtitle.leadingAnchor.constraint(equalTo: bannerLabel.leadingAnchor),
            bannerSubtitle.trailingAnchor.constraint(lessThanOrEqualTo: bannerRetryButton.leadingAnchor, constant: -8),
            bannerSubtitle.topAnchor.constraint(equalTo: bannerLabel.bottomAnchor, constant: 1),
            bannerSubtitle.bottomAnchor.constraint(equalTo: bannerView.bottomAnchor, constant: -6),

            bannerRetryButton.trailingAnchor.constraint(equalTo: bannerView.trailingAnchor, constant: -12),
            bannerRetryButton.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor),
        ])
    }

    /// 应用状态描述：全屏/横幅二选一，content 时整体隐藏。
    private func apply(_ descriptor: FFPaneStateDescriptor) {
        FFDebug.log("[STATE-OVERLAY] mode=\(descriptor.mode) title=\(descriptor.title) showsRetry=\(descriptor.showsRetry) isMainThread=\(Thread.isMainThread)")
        let showsFull = descriptor.mode != .content && descriptor.mode != .operation && descriptor.isFullScreen
        let showsBanner = descriptor.mode != .content && !showsFull

        isHidden = descriptor.mode == .content
        fullStack.isHidden = !showsFull
        bannerView.isHidden = !showsBanner

        if showsFull {
            if descriptor.mode == .loading {
                fullSpinner.isHidden = false
                fullSpinner.startAnimation(nil)
                iconView.isHidden = true
                subtitleLabel.isHidden = true
                retryButton.isHidden = true
                settingsButton.isHidden = true
            } else {
                fullSpinner.isHidden = true
                fullSpinner.stopAnimation(nil)
                iconView.isHidden = false
                iconView.image = descriptor.icon.map {
                    FFIcon.image($0, size: 56, color: .secondaryLabelColor)
                }
                subtitleLabel.isHidden = descriptor.subtitle.isEmpty
                subtitleLabel.stringValue = descriptor.subtitle
                // C12（§5.37）：每态一个中性下一步按钮。权限态只留「打开系统设置」，
                // 其余态用 descriptor.nextStepTitle（nil 回落「重试」）。
                retryButton.title = descriptor.nextStepTitle ?? "重试"
                retryButton.isHidden = !descriptor.showsRetry || descriptor.showsOpenSettings
                settingsButton.isHidden = !descriptor.showsOpenSettings
            }
            titleLabel.stringValue = descriptor.title
        } else {
            fullSpinner.stopAnimation(nil)
            fullSpinner.isHidden = true
        }

        if showsBanner {
            bannerLabel.stringValue = descriptor.title
            bannerSubtitle.stringValue = descriptor.subtitle
            bannerSubtitle.isHidden = descriptor.subtitle.isEmpty
            bannerRetryButton.isHidden = !descriptor.showsRetry
            if descriptor.showsSpinner {
                bannerSpinner.isHidden = false
                bannerSpinner.startAnimation(nil)
                bannerIcon.isHidden = true
            } else {
                bannerSpinner.isHidden = true
                bannerSpinner.stopAnimation(nil)
                bannerIcon.isHidden = false
                bannerIcon.image = descriptor.icon.map {
                    FFIcon.image($0, size: 14, color: .secondaryLabelColor)
                }
            }
        } else {
            bannerSpinner.stopAnimation(nil)
            bannerSpinner.isHidden = true
        }
    }

    /// 命中穿透：仅保留"重试"按钮与顶部横幅的交互，其余区域穿透到下层列表。
    /// 全屏空/加载/错误状态下列表为空，穿透可保留空白区右键菜单（新建文件夹等）。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point) else { return nil }
        if hit === retryButton || hit === bannerRetryButton || hit === settingsButton { return hit }
        if hit === bannerView || hit.isDescendant(of: bannerView) { return hit }
        return nil
    }

    /// 打开「系统设置 › 隐私与安全性 › 文件和文件夹」，让用户就地授权。
    /// **W7-4**：把一枚 `NSButton` 配成 30pt 连续曲率液态玻璃胶囊。
    ///
    /// - Parameters:
    ///   - primary: `true` = 强调色主胶囊（白字）；`false` = 中性玻璃次胶囊（主前景字）。
    private func configureCapsuleButton(_ button: NSButton, primary: Bool) {
        button.isBordered = false
        button.controlSize = .regular
        button.font = FFDesign.Font.system(12, weight: .medium)
        button.wantsLayer = true
        button.layer?.ff_applyContinuousCorner(FFGlassDialogMetrics.buttonHeight / 2)
        let isDark = FFCardSurface.isDark(effectiveAppearance)
        button.layer?.backgroundColor = primary
            ? ffLayerColor(FFAccentStore.shared.color.withAlphaComponent(0.92), in: effectiveAppearance)
            : ffLayerColor(primaryFill(isDark: isDark), in: effectiveAppearance)
        button.contentTintColor = primary ? .white : nil
        if !primary {
            button.layer?.borderWidth = 0.5
            button.layer?.borderColor = ffLayerColor(
                NSColor.separatorColor.withAlphaComponent(isDark ? 0.32 : 0.22), in: effectiveAppearance)
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: FFGlassDialogMetrics.buttonHeight),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: FFGlassDialogMetrics.buttonMinWidth),
        ])
    }

    /// 次胶囊填充（与 `FFGlassDialog` 的次按钮同源：深色 0.14 / 浅色 0.08）。
    private func primaryFill(isDark: Bool) -> NSColor {
        isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.08)
    }

    @objc private func openPrivacySettings() {
        // K02①：权限结论是带缓存的（避免每次导航都 open(2)），用户即将去授权，
        // 必须让这条路径的缓存失效，否则回来点「重新加载」仍会命中旧的 denied。
        if let path = viewModel?.state.path, !path.isEmpty {
            FFDirectoryPermissionPreflight.forget(path: path)
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")
        if let url = url {
            NSWorkspace.shared.open(url)
        }
    }

    /// 重试：按描述符的重试语义分派（reload → refresh；deleteRetry → 重删失败项）。
    @objc private func retryTapped() {
        guard let viewModel = viewModel else { return }
        // K02①：手动重试一律重新探测权限（用户可能刚在系统设置里授权）。
        if !viewModel.state.path.isEmpty {
            FFDirectoryPermissionPreflight.forget(path: viewModel.state.path)
        }
        switch FFPaneStateDescriptor.make(from: viewModel.state).retryKind {
        case .reload:
            viewModel.refresh()
        case .deleteRetry:
            viewModel.deleteSelected()
        case .clearFilters:
            viewModel.state.searchQuery = ""
            viewModel.state.tagFilters = []
            viewModel.refresh()
        case .reconnect:
            SMBBridge.shared.reconnectSavedConnections()
        case .createFolder:
            if let onCreateFolder {
                onCreateFolder()
            } else {
                NSApp.sendAction(#selector(FFPaneActionsController.createDirectory(_:)), to: nil, from: self)
            }
        case .none:
            break
        }
    }
}

// MARK: - T13: 文件条目无障碍标签（VoiceOver）

/// 文件条目无障碍标签组合纯函数（T13）。
/// 供 FileListView/FileGridView/SearchPanel 复用，保证朗读文本一致。
enum FileEntryAccessibility {
    /// 组合"文件名 + 类型 + 大小"的可读标签。
    static func label(for entry: FileEntry) -> String {
        var parts: [String] = [entry.name]
        parts.append(entry.kindDescription)
        if !entry.isDirectory {
            parts.append(entry.formattedSize)
        }
        return parts.joined(separator: "，")
    }

    /// 目录条目（侧边栏）标签：名称 + 选中状态后缀。
    static func sidebarLabel(name: String, isSelected: Bool) -> String {
        isSelected ? "\(name)，已选中" : name
    }

    /// 搜索结果的详情文本（选中搜索结果时展示）。
    static func searchResultLabel(_ result: FFSearchResult) -> String {
        var parts: [String] = [result.name]
        if result.size > 0 {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
            formatter.countStyle = .file
            parts.append(formatter.string(fromByteCount: Int64(result.size)))
        }
        return parts.joined(separator: "，")
    }
}

// MARK: - T13: reduced-motion 动画时长

/// 系统"减弱动态效果"开启时动画时长为 0（禁用动画）。
enum FFMotion {
    /// 返回系统 reduced-motion 感知的动画时长。
    static func animationDuration(_ proposed: TimeInterval) -> TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : proposed
    }

    /// 形变收口兜底：`NSAnimationContext` 的 completionHandler 在锁屏、窗口离屏、
    /// CoreAnimation 被系统暂停时**不会回调**（锁屏态实测 1.2s 后仍为 false）。
    /// 凡是「动画结束才落到稳定态」的 UI（隐藏视图、切换约束、移除覆盖层）都必须
    /// 同时挂这条兜底，否则界面会永久停在半形变态。
    ///
    /// 传进来的 settle 必须幂等：它会被 completionHandler 与兜底各调一次。
    static func settle(after duration: TimeInterval, _ settle: @escaping () -> Void) {
        let delay = max(duration, 0) + 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: settle)
    }
}

/// 分隔线手柄光效纯计算（v0.7.6 发布后修复轮）。
/// 设计文档：docs/superpowers/specs/2026-08-28-divider-handle-glow-follow-design.md
/// FFSplitView 负责视觉接线，本枚举只做可单元测试的数学核心。
/// 双面板宽度模型（2026-10-21 Phase 3 用户确认）：
/// 首选最小 400，窗口较窄时软降到 360；25/50/75 吸附，双击 50/50。
enum FFPaneWidthMath {
    static let preferredMin: CGFloat = 400
    static let hardMin: CGFloat = 360
    static let snapPoints: [CGFloat] = [0.25, 0.5, 0.75]
    /// 距离吸附点 12pt 内吸附
    static let snapTolerance: CGFloat = 12

    /// 当前窗口宽度下可用的最小面板宽（400 与一半宽度取小，且不低于 360）
    static func effectiveMin(total: CGFloat) -> CGFloat {
        guard total > 0 else { return hardMin }
        return min(preferredMin, max(hardMin, total / 2))
    }

    static func clampLeft(_ proposed: CGFloat, total: CGFloat) -> CGFloat {
        let minWidth = effectiveMin(total: total)
        let maxLeft = max(minWidth, total - minWidth)
        return min(max(proposed, minWidth), maxLeft)
    }

    static func snappedRatio(_ ratio: CGFloat, total: CGFloat) -> CGFloat {
        guard total > 0 else { return ratio }
        for point in snapPoints where abs(ratio - point) * total <= snapTolerance {
            return point
        }
        return ratio
    }

    static func doubleClickLeft(total: CGFloat) -> CGFloat {
        clampLeft(total / 2, total: total)
    }
}

enum FFDividerGlowMath {
    /// 渐隐半径（pt）：亮点上下各 120pt 渐隐至透明（总高约 240pt）。
    /// 2026-08-29 用户验收反馈由 60 调大：原范围偏小。
    static let fadeRadius: CGFloat = 120
    /// 拖拽热区半径（pt）：分隔线 X ±6pt 内按下/悬停生效
    static let hotZoneRadius: CGFloat = 6
    /// 每侧面板最小宽度（pt）：与 MainWindowController 的 NSSplitViewDelegate 约束一致。
    /// 400 让「侧栏 180 + 双面板 + 边距」在 1060 窗口内成立，同时保留两行工具栏可用宽度。
    static let minPaneWidth: CGFloat = 400

    /// 鼠标 Y（视图坐标系）→ 渐变轴中心比例（0~1）。
    /// AppKit 对 layer-backed 视图保持 layer 与 view 翻转一致，
    /// 因此 f = mouseY / height 恒成立，无需感知 isFlipped/isGeometryFlipped。
    static func glowCenter(mouseY: CGFloat, boundsHeight: CGFloat) -> CGFloat {
        guard boundsHeight > 0 else { return 0.5 }
        return min(max(mouseY / boundsHeight, 0), 1)
    }

    /// 渐变 locations：最亮点在 center，向上下渐隐 r 比例。
    /// 输出恒有序且 clamp 在 [0,1]（亮点贴窗口顶/底时自然截断）。
    static func gradientLocations(center: CGFloat, radiusFraction: CGFloat) -> [CGFloat] {
        let c = min(max(center, 0), 1)
        let r = min(max(radiusFraction, 0), 1)
        return [max(0, c - r), c, min(1, c + r)]
    }

    /// 鼠标 X → 分隔线目标位置（绝对跟随模型）：clamp 到每侧最小宽约束内。
    /// - leadingMin: 左侧子视图最小宽（双操作区 400；侧栏分隔 180，见 DESIGN-SPEC B-01）
    /// - trailingMin: 右侧子视图最小宽
    static func clampedDividerPosition(
        mouseX: CGFloat,
        boundsWidth: CGFloat,
        leadingMin: CGFloat = minPaneWidth,
        trailingMin: CGFloat = minPaneWidth
    ) -> CGFloat {
        let maxPosition = max(leadingMin, boundsWidth - trailingMin)
        return min(max(mouseX, leadingMin), maxPosition)
    }
}

/// 详情栏流动填充分配纯计算（v0.7.6 发布后详情栏重设计）。
/// 设计文档：docs/superpowers/specs/2026-08-29-details-bar-redesign-design.md
/// ExpandableDetailsBar 负责视觉接线，本枚举只做可单元测试的数学核心。
enum FFDetailsFlowLayout {
    /// 信息行之间的垂直间距（与列 NSStackView spacing 一致）
    static let rowSpacing: CGFloat = 4

    /// 列1 应装项数：按顺序累计高度（首项不计间距，其后每项 +rowSpacing），
    /// 超出 availableHeight 前的项数；项非空时至少返回 1（名称行始终可见）。
    static func flowSplit(itemHeights: [CGFloat], availableHeight: CGFloat) -> Int {
        var cumulative: CGFloat = 0
        for (index, height) in itemHeights.enumerated() {
            cumulative += (index == 0 ? 0 : rowSpacing) + height
            if cumulative > availableHeight {
                return max(index, 1)
            }
        }
        return itemHeights.count
    }

    /// 两列合计可见项数：列1 取 flowSplit，剩余项再按同一可用高度分配给列2，
    /// 列2 也装不下的项隐藏（返回值不含）。
    static func visibleItemCount(itemHeights: [CGFloat], availableHeight: CGFloat) -> Int {
        guard !itemHeights.isEmpty else { return 0 }
        let first = flowSplit(itemHeights: itemHeights, availableHeight: availableHeight)
        let rest = Array(itemHeights[first...])
        let second = flowSplit(itemHeights: rest, availableHeight: availableHeight)
        return first + second
    }

    // MARK: - 多列自适应（DESIGN-SPEC D-05 / D-06，v0.8.0）

    /// 列间距（列与列之间，取代原列1/列2 分界线的 8pt）
    static let columnGap: CGFloat = 8
    /// 单列最小宽度：低于此值信息行会频繁换行，不如减少列数
    static let minColumnWidth: CGFloat = 170
    /// 列数上限。4 列之后单列宽度必然低于 minColumnWidth（常规窗口下），
    /// 且更多列会让阅读顺序变跳跃
    static let maxColumnCount: Int = 4

    /// 一组行装进某一列后的总高（含行间距）
    static func columnHeight(of indexes: [Int], itemHeights: [CGFloat]) -> CGFloat {
        guard !indexes.isEmpty else { return 0 }
        var total: CGFloat = 0
        for (position, index) in indexes.enumerated() {
            guard index < itemHeights.count else { continue }
            total += (position == 0 ? 0 : rowSpacing) + itemHeights[index]
        }
        return total
    }

    /// 把行按顺序均衡分到 `columnCount` 列：目标是每列高度接近 `总高 / 列数`。
    /// 顺序保持（不重排行序），只在越过目标高度时换列；最后一列接收剩余全部行。
    static func distribute(itemHeights: [CGFloat], columnCount: Int) -> [[Int]] {
        guard !itemHeights.isEmpty else { return [] }
        let count = max(1, columnCount)
        if count == 1 { return [Array(itemHeights.indices)] }

        let all = Array(itemHeights.indices)
        let target = columnHeight(of: all, itemHeights: itemHeights) / CGFloat(count)

        var columns: [[Int]] = []
        var current: [Int] = []
        var currentHeight: CGFloat = 0

        for (index, height) in itemHeights.enumerated() {
            let addition = current.isEmpty ? height : height + rowSpacing
            let exceedsTarget = currentHeight + addition > target + rowSpacing
            // 只允许在「还没到最后一列」时换列，保证最后一列兜住所有剩余行
            if !current.isEmpty, columns.count < count - 1, exceedsTarget {
                columns.append(current)
                current = [index]
                currentHeight = height
            } else {
                current.append(index)
                currentHeight += addition
            }
        }
        if !current.isEmpty { columns.append(current) }
        return columns
    }

    /// 可行列数：使每列高度都不超过 `availableHeight` 的最小列数，受宽度与上限约束。
    /// 返回 1 表示单列已够；都装不下时返回上限值（由调用方截断）。
    static func columnCount(itemHeights: [CGFloat],
                            availableHeight: CGFloat,
                            availableWidth: CGFloat) -> Int {
        guard !itemHeights.isEmpty else { return 1 }
        let upper = maxColumnLimit(forWidth: availableWidth)
        for count in 1...upper {
            let columns = distribute(itemHeights: itemHeights, columnCount: count)
            if columns.allSatisfy({ columnHeight(of: $0, itemHeights: itemHeights) <= availableHeight }) {
                return count
            }
        }
        return upper
    }

    /// 宽度允许的最大列数：单列宽不得低于 `minColumnWidth`
    static func maxColumnLimit(forWidth availableWidth: CGFloat) -> Int {
        let estimated = Int(floor((availableWidth + columnGap) / (minColumnWidth + columnGap)))
        return max(1, min(maxColumnCount, estimated))
    }

    /// 滚动模式：按信息区宽度选列数，把**全部**行均衡分到各列，不做高度截断。
    /// 调用方负责让文档视图随列高增长并启用纵向滚动（2026-10-23 D-03）。
    static func scrollLayout(itemHeights: [CGFloat], availableWidth: CGFloat) -> [[Int]] {
        guard !itemHeights.isEmpty else { return [] }
        let count = FFDetailsLayoutPolicy.scrollColumnCount(forWidth: availableWidth)
        return distribute(itemHeights: itemHeights, columnCount: count)
    }

    /// 每列应显示的行索引（未包含的行隐藏）。
    /// 优先找「不超高」的最小列数；都超高时用最大列数并逐列截断到装得下为止。
    static func columnLayout(itemHeights: [CGFloat],
                             availableHeight: CGFloat,
                             availableWidth: CGFloat) -> [[Int]] {
        guard !itemHeights.isEmpty else { return [] }
        let count = columnCount(itemHeights: itemHeights,
                                availableHeight: availableHeight,
                                availableWidth: availableWidth)
        let columns = distribute(itemHeights: itemHeights, columnCount: count)
        return columns.map { trim($0, itemHeights: itemHeights, availableHeight: availableHeight) }
    }

    /// 按可用高度截断一列（保序，装不下即停）
    private static func trim(_ indexes: [Int],
                             itemHeights: [CGFloat],
                             availableHeight: CGFloat) -> [Int] {
        var result: [Int] = []
        var total: CGFloat = 0
        for index in indexes {
            guard index < itemHeights.count else { continue }
            let addition = result.isEmpty ? itemHeights[index] : itemHeights[index] + rowSpacing
            if total + addition > availableHeight { break }
            result.append(index)
            total += addition
        }
        return result
    }
}

// MARK: - 同目录拖放策略

/// 文件拖放的无效目标判定：拖回原目录、文件夹拖进自身/子目录都应完全无操作。
enum FFFileDropPolicy {

    private static func normalized(_ path: String) -> String {
        (path as NSString).standardizingPath
    }

    /// true = 这次拖放不产生任何文件操作。
    static func isNoOp(source: String, destination: String) -> Bool {
        let src = normalized(source)
        let dst = normalized(destination)
        guard !src.isEmpty, !dst.isEmpty else { return true }
        if src == dst { return true }
        if src == "/" { return true }
        if (src as NSString).deletingLastPathComponent == dst { return true }
        if dst.hasPrefix(src + "/") { return true }
        return false
    }

    /// 过滤掉无操作源；返回空数组表示整次拖放应被拒绝。
    static func validSources(_ sources: [String], destination: String) -> [String] {
        sources.filter { !isNoOp(source: $0, destination: destination) }
    }
}

// MARK: - 版本与构建来源

enum FFBuildInfo {

    static let channel = "Beta"

    static var marketingVersion: String {
        // Wave 4C · W4C-9 #18：回退文案必须与当前版本一致。
        // 这是 `Bundle.main` 取不到时的**代码回退值**，不是 `MARKETING_VERSION` 配置项。
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.8.1"
    }

    /// 内部构建号 = `yymmddxx`（当日日期 + 当日序号），由 `scripts/bump-version.sh` 在每次迭代构建前写入工程。
    static var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// 显示规则 `A.B.C-yymmddxx`（+ 渠道），例：`0.8.0-26102101 Beta`。
    static func displayVersion(marketing: String, build: String, channel: String) -> String {
        "\(marketing)-\(build) \(channel)"
    }

    static var displayVersion: String {
        displayVersion(marketing: marketingVersion, build: buildNumber, channel: channel)
    }

    static var bundlePath: String { Bundle.main.bundleURL.path }

    static var buildDateText: String {
        guard let executable = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: executable.path),
              let date = attrs[.modificationDate] as? Date else { return "未知" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// R4-16：关于页只报构建时间。bundle 原始路径对普通用户没有意义，
    /// 只在鼠标悬停时经 `bundlePath` 单独取用。
    static func aboutBuildLine(buildDateText: String, bundlePath: String) -> String {
        "构建 \(buildDateText)"
    }

    static var aboutBuildLine: String {
        aboutBuildLine(buildDateText: buildDateText, bundlePath: bundlePath)
    }
}

// MARK: - 单实例提示

enum FFInstanceGuard {

    struct Instance: Equatable {
        let pid: Int32
        let path: String
        let version: String
    }

    static func otherInstances(currentPID: Int32, instances: [Instance]) -> [Instance] {
        instances.filter { $0.pid != currentPID }
    }

    static func warningText(for instances: [Instance]) -> String {
        let lines = instances.map { "· \($0.path)（\($0.version)）" }.joined(separator: "\n")
        return "检测到另一个 FlowFinder 正在运行：\n\(lines)\n\n建议退出旧实例，只保留当前 \(FFBuildInfo.displayVersion)。"
    }

    /// 读取同 Bundle ID 的其它运行进程；当前进程会被过滤。
    static func runningInstances(bundleID: String, currentPID: Int32) -> [Instance] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).compactMap { app in
            guard app.processIdentifier != currentPID, let url = app.bundleURL else { return nil }
            let bundle = Bundle(url: url)
            let marketing = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
            let build = bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
            return Instance(pid: app.processIdentifier,
                            path: url.path,
                            version: "\(marketing)-\(build)")
        }
    }
}

// MARK: - v0.8.1 Task 2.3 AI Kill Switch

/// AI Kill Switch 状态出口（架构文档 §Kill Switch，:167）。
///
/// 契约：右键底坞 ✦ 圆钮 → 取消所有后台索引 DispatchWorkItem、卸载本地模型句柄、
/// 熄灭 AI 光效、常驻内存 < 180MB。Phase 2 Task 2.3 只落地「状态位 + UI 光效」这一段：
/// 索引与模型句柄属于 Phase 5（content_index / FFLocalEmbeddingEngine），
/// 这里预留下注入口，Phase 5 接线时只需注册 handler，不改调用点。
final class FFLocalAIKillSwitch {

    static let shared = FFLocalAIKillSwitch()

    /// Phase 5 注册：关闭时取消索引任务并卸载模型。
    var onDisable: (() -> Void)?
    /// Phase 5 注册：重新开启时按需懒加载。
    var onEnable: (() -> Void)?

    private(set) var isEnabled: Bool = Defaults[.localAIEnabled]

    private init() {}

    /// 应用开关：先写状态位，再回调 Phase 5 的 handler（幂等，重复同值不触发）。
    ///
    /// 幂等判据取**持久层真值**（`Defaults[.localAIEnabled]`）而非内存里的 `isEnabled`：
    /// 单例是首次访问惰性创建的，只要别处（底坞 `setLocalAIEnabled` / 设置卡 / 上一轮已落盘
    /// 的偏好）直接写过 Defaults，内存位就会与真值背离，此时按内存位判等会误触发 handler
    /// —— 2026-12-07 实测：全量跑批时 `isEnabled` 停在 false、Defaults 已是 true，
    /// `apply(enabled: true)` 白跑一次 `onEnable`（把嵌入模型又加载一遍）。
    func apply(enabled: Bool) {
        let persisted = Defaults[.localAIEnabled]
        isEnabled = enabled
        guard enabled != persisted else { return }
        Defaults[.localAIEnabled] = enabled
        if enabled {
            onEnable?()
        } else {
            onDisable?()
        }
    }

    /// 读取当前值（未初始化时回落到默认开）。
    static var currentEnabled: Bool {
        Defaults[.localAIEnabled]
    }
}