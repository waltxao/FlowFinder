import Foundation
import AppKit
import Defaults
import os.log

/// 外观模式枚举（任务 F11-3: 恢复三态 light/dark/system，修正 v0.6.5 T2 错误移除）
public enum AppearanceMode: Int, CaseIterable {
    case light = 1   // 浅色
    case dark = 2    // 深色
    case system = 3  // 自动跟随系统

    public var title: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        }
    }

    /// 模式图标（Lucide）
    ///
    /// 不标 public：FFIconName 是模块内类型，public 属性不能引用 internal 类型。
    /// 设置页在同一模块内调用，internal 足够。
    var icon: FFIconName {
        switch self {
        case .light: return .sun
        case .dark: return .moon
        case .system: return .circleDot
        }
    }

    /// 任务 T2 遗留：在浅色/深色二态间切换。
    /// .system 视为“深色”，切换到 .light；其余按 light<->dark 互换。
    /// 侧边栏 toggleTheme 用此方法，保留原行为。
    public var toggled: AppearanceMode {
        switch self {
        case .light: return .dark
        case .dark: return .light
        case .system: return .light
        }
    }
}

/// 主题管理器：管理应用外观模式（浅色/深色/跟随系统）
public final class ThemeManager: ObservableObject {

    public static let shared = ThemeManager()

    /// 设置键名
    private let settingsKey = "appearance_mode"

    /// T06（2026-11-26）：默认强制跟随系统。
    ///
    /// 此前默认 .light，冷启动必然先闪一次白再被用户偏好纠正；而「没有存过偏好」的
    /// 兜底分支本来就是 .system，两处口径不一致。统一到 .system，与设计系统一致。
    public private(set) var currentMode: AppearanceMode = .system

    /// 主题变更订阅者列表（多订阅者模式，避免单闭包互相覆盖）
    private var modeChangedHandlers: [(AppearanceMode) -> Void] = []

    /// 主题变更回调（已废弃，优先使用 NotificationCenter 监听 .appearanceChanged 通知）
    ///
    /// 历史问题：原实现为单闭包，多处赋值会互相覆盖（如 SidebarView 直接赋值
    /// 覆盖了 AppearanceSettingsView / MainWindowController 已注册的回调）。
    ///
    /// 现改为多订阅者：`set` 时追加到 `modeChangedHandlers` 数组（不再覆盖），
    /// `get` 始终返回 nil。同时通过 NotificationCenter 发送 `.appearanceChanged`
    /// 通知，新代码应监听该通知而非使用此属性。
    @available(*, deprecated, message: "使用 NotificationCenter 监听 .appearanceChanged 通知")
    public var onModeChanged: ((AppearanceMode) -> Void)? {
        get { nil }
        set {
            if let handler = newValue {
                modeChangedHandlers.append(handler)
            }
        }
    }

    private init() {
        loadSavedMode()
    }

    // MARK: - Public API

    /// 将当前模式解析为最终生效的 light/dark。
    /// .system 模式下根据系统当前外观决定 light/dark。
    /// 供 UI 层（FileListView/FileGridView/MainWindowController 等）判断深浅色用，
    /// 避免在 .system + 系统深色场景下 currentMode == .dark 误判为浅色。
    public var resolvedMode: AppearanceMode {
        switch currentMode {
        case .light, .dark:
            return currentMode
        case .system:
            return systemIsDark ? .dark : .light
        }
    }

    /// 当前是否为深色（已解析 .system）。供 UI 层快速判断使用。
    public var resolvedIsDark: Bool {
        return resolvedMode == .dark
    }

    /// 应用指定外观模式
    /// - Parameter mode: 外观模式
    public func applyMode(_ mode: AppearanceMode) {
        FFDebug.log("ThemeManager.applyMode: 收到 mode=\(mode.title)")
        currentMode = mode
        saveMode(mode)

        // 任务 F11-3: 恢复 .system 三态
        // .system: 不设置 NSApp.appearance（nil = 跟随系统），由系统自动切换 light/dark
        switch mode {
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system:
            NSApp.appearance = nil
        }
        FFDebug.log("ThemeManager.applyMode: NSApp.appearance 已设为=\(String(describing: NSApp.appearance?.name))")

        // 通知所有窗口刷新
        // 背景玻璃架构：containerView（普通 NSView）作为 contentView，
        // glassView（NSGlassEffectView）和 mainContainer 是其子视图。
        // window.appearance = nil 以保持玻璃效果；
        // mainContainer 显式设置 appearance 确保子视图能解析选中高亮色。
        for window in NSApp.windows {
            // 绝不覆盖系统菜单栏状态项窗口（NSStatusBarWindow）的 appearance：
            // macOS 依据壁纸/菜单栏底色动态给 NSStatusBarWindow 设 vibrantDark / vibrantLight，
            // 一旦被改写为 nil 或 aqua，状态栏模板图标在深色菜单栏上就会卡死成纯黑。
            if isSystemStatusBarWindow(window) { continue }
            // 显式浅/深色必须把窗口 appearance 一起锁定；只有 .system 才交给系统。
            // 之前玻璃窗口一律设 nil，实时切到浅色时侧栏/顶栏/标签仍按深色解析，
            // 出现白底白字；重启后因初始化按浅色才正常。
            let explicitAppearance = (mode == .system) ? nil : NSApp.appearance
            if #available(macOS 26.0, *), hasGlassEffect(in: window) {
                window.appearance = explicitAppearance
                // Q00 P0-2（2026-12-03 用户裁定·深浅外观分裂）：
                // .system 下必须把 mainContainer 的外观一起解除锁定（nil），不能钉成
                // `NSApp.effectiveAppearance` —— 钉死后系统随后切深浅色，mainContainer
                // 及其子树仍按旧外观解析，于是「窗口跟着系统变、卡片正文不变」。
                // 显式浅/深色时仍要钉，否则侧栏/顶栏/标签会按旧外观画（白底白字）。
                if let mainContainer = findMainContainer(in: window) {
                    mainContainer.appearance = explicitAppearance
                }
                // 玻璃底板自己在创建时被钉过 NSApp.appearance，不会跟随 applyMode；
                // 不重钉就会出现「窗口深色、顶栏玻璃仍浅色」的分裂（真机 2026-11-25）。
                if let root = window.contentView {
                    repinGlassAppearances(in: root, to: explicitAppearance)
                }
                // 必须整树标脏：needsDisplay 只作用于接收者自己，子视图（侧栏行文字、
                // 顶栏自绘圆钮图标）会继续显示上一次外观画出的像素（真机 2026-11-25：
                // 切深色后侧栏文字对比度掉到约 1.1:1，肉眼等同消失）。
                window.contentView?.ffRefreshAppearanceRecursively()
                window.invalidateShadow()
                continue
            }
            // NSVisualEffectView 架构：窗口和内容容器都跟随 NSApp.appearance
            window.appearance = explicitAppearance
            if let mainContainer = findMainContainer(in: window) {
                mainContainer.appearance = explicitAppearance
            }
            if let root = window.contentView {
                repinGlassAppearances(in: root, to: explicitAppearance)
            }
            window.contentView?.ffRefreshAppearanceRecursively()
            window.invalidateShadow()
        }

        // G05：旧 FFGlassView 容器已无生产实例（卡片底改走 FFGlassCardView），
        // 它自身的 appearance 由 viewDidChangeEffectiveAppearance 自动跟随，无需集中刷新。

        FFDebug.log("ThemeManager.applyMode: 即将发送 appearanceChanged 通知")
        notifyModeChanged(mode)
        FFDebug.log("ThemeManager.applyMode: 通知已发送完成")
    }

    /// 通知所有订阅者主题已变更（闭包订阅者 + NotificationCenter）
    /// - Parameter mode: 新的外观模式
    private func notifyModeChanged(_ mode: AppearanceMode) {
        // 遍历调用所有闭包订阅者（多订阅者，避免单闭包覆盖）
        for handler in modeChangedHandlers {
            handler(mode)
        }
        // 发送外观变更通知（推荐新代码使用 NotificationCenter 监听）
        NotificationCenter.default.post(
            name: .appearanceChanged,
            object: nil,
            userInfo: ["mode": mode]
        )
    }

    /// 真正的「内容宿主」contentView。
    ///
    /// 根因（真机 2026-11-25 缺陷 E）：FFWindowShape.install 会在最外面再套一层
    /// FFWindowRootView（窗口圆角宿主），于是 window.contentView 既不是
    /// NSGlassEffectView 也不是 containerView，下面 hasGlassEffect / findMainContainer
    /// 的判断全部落空 —— 主题切换时 mainContainer 的 appearance 从来没被重设，
    /// 一直停在冷启动那一刻的 aqua。窗口是 darkAqua、容器是 aqua，侧栏每行的
    /// labelColor 按 aqua 解析成深色字，压在深色底上 = 文字消失（实测 1.09:1）。
    /// 这里先把这层纯装饰的根容器剥掉，再按原有玻璃架构判断。
    private func hostContentView(of window: NSWindow) -> NSView? {
        var current = window.contentView
        var guardCount = 0
        while let view = current, view is FFWindowRootView, guardCount < 4 {
            current = view.subviews.first
            guardCount += 1
        }
        return current
    }

    /// 检查窗口是否使用了 NSGlassEffectView（兼容新旧两种架构）
    private func hasGlassEffect(in window: NSWindow) -> Bool {
        guard #available(macOS 26.0, *) else { return false }
        guard let contentView = hostContentView(of: window) else { return false }
        // 新架构：containerView 包含 NSGlassEffectView 子视图
        if contentView.subviews.contains(where: { $0 is NSGlassEffectView }) {
            return true
        }
        // 旧架构：contentView 本身就是 NSGlassEffectView
        return contentView is NSGlassEffectView
    }

    /// 查找窗口中的 mainContainer。
    ///
    /// Plan 10A · T2 之后窗口底是三兄弟：`containerView → [NSVisualEffectView(.sidebar),
    /// FFWindowCanvasGradientView, FFOpaqueContainerView(mainContainer)]`。旧实现靠
    /// 「contentView 里有没有 NSGlassEffectView」分档，玻璃层撤掉后两条分支都不命中，
    /// 直接返回 nil —— 于是 `applyMode` 再也不重钉 mainContainer 的外观，
    /// 真机表现为「窗口跟着切深色、卡片正文不动」。
    ///
    /// 现在改成按**类型**直接找，不依赖窗口底用的是什么材质：这在三种架构
    ///（玻璃 / 磨砂 / 旧版 contentView 即宿主）下都成立，也能扛住以后再换底层。
    private func findMainContainer(in window: NSWindow) -> NSView? {
        guard let contentView = hostContentView(of: window) else { return nil }
        if let direct = contentView.subviews.first(where: { $0 is FFOpaqueContainerView }) {
            return direct
        }
        if let nested = firstDescendant(of: contentView, where: { $0 is FFOpaqueContainerView }) {
            return nested
        }
        // 极旧架构：contentView 本身就是玻璃/磨砂宿主，mainContainer 是它的首个子视图。
        if contentView is NSGlassEffectView || contentView is NSVisualEffectView {
            return contentView.subviews.first { !($0 is FFWindowCanvasGradientView) }
        }
        return nil
    }

    /// 深度优先找第一个满足条件的后代（不含 view 自身）。
    private func firstDescendant(of view: NSView, where predicate: (NSView) -> Bool) -> NSView? {
        for sub in view.subviews {
            if predicate(sub) { return sub }
            if let hit = firstDescendant(of: sub, where: predicate) { return hit }
        }
        return nil
    }

    /// 把窗口内所有玻璃底板（NSGlassEffectView / NSVisualEffectView）的 appearance
    /// 重新钉到本次目标外观。
    ///
    /// 这些视图在创建时被显式赋过一次 NSApp.appearance（当时是启动时的外观），
    /// 之后 applyMode 只改 NSApp / window，底板自己不会跟随 —— 结果窗口与内容都切到深色，
    /// 顶栏和图层玻璃还按浅色绘制，自绘图标（按 labelColor 解析）压在浅色玻璃上同样看不清。
    private func repinGlassAppearances(in view: NSView, to appearance: NSAppearance?) {
        if view is NSGlassEffectView || view is NSVisualEffectView {
            view.appearance = appearance
        }
        for sub in view.subviews {
            repinGlassAppearances(in: sub, to: appearance)
        }
    }

    /// 开始监听系统主题变更（任务 F11-3: .system 模式下系统切换时实际刷新窗口外观）
    public func startObservingSystemChanges() {
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(systemAppearanceChanged),
                                               name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)
    }

    /// 停止监听
    public func stopObservingSystemChanges() {
        DistributedNotificationCenter.default.removeObserver(self)
    }

    /// 获取当前系统外观（任务 F11-3: .system 模式下决定 light/dark 解析）
    public var systemIsDark: Bool {
        let effective = NSApp.appearance ?? NSApp.effectiveAppearance
        return effective.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - Private

    /// 判断是否为 macOS 菜单栏状态项私有窗口（`NSStatusBarWindow`）。
    private func isSystemStatusBarWindow(_ window: NSWindow) -> Bool {
        NSStringFromClass(type(of: window)).contains("StatusBarWindow")
    }

    @objc private func systemAppearanceChanged() {
        // 任务 F11-3: .system 模式下，系统切换浅/深色时需实际刷新窗口外观；
        // light/dark 模式下用户已显式锁定，仅刷新玻璃效果令牌。
        if currentMode == .system {
            for window in NSApp.windows {
                if isSystemStatusBarWindow(window) { continue }
                window.appearance = nil  // 跟随系统
                // Q00 P0-2：同上，.system 下 mainContainer 必须一并解除锁定，
                // 否则系统切换深浅色后容器子树仍按上一次解析出的外观绘制。
                if let mainContainer = findMainContainer(in: window) {
                    mainContainer.appearance = nil
                }
            }
        } else {
            for window in NSApp.windows {
                if isSystemStatusBarWindow(window) { continue }
                window.appearance = NSApp.appearance
                if let mainContainer = findMainContainer(in: window) {
                    mainContainer.appearance = NSApp.appearance ?? NSApp.effectiveAppearance
                }
            }
        }
        notifyModeChanged(currentMode)
    }

    private func loadSavedMode() {
        // 优先从 CoreBridge 读取，回退到 UserDefaults
        let rustValue = CoreBridge.shared.getSetting(key: settingsKey)

        if !rustValue.isEmpty, let intValue = Int(rustValue), let mode = AppearanceMode(rawValue: intValue) {
            currentMode = mode
        } else if let mode = AppearanceMode(rawValue: Defaults[.appearanceMode]) {
            // M03：走强类型 Defaults（键名 appearance_mode 与旧 UserDefaults 逐字相同）
            currentMode = mode
        } else {
            // 任务 F11-3: 首次启动默认 .system（自动跟随系统）
            currentMode = .system
        }
    }

    private func saveMode(_ mode: AppearanceMode) {
        // 保存到两处：CoreBridge（Rust 端）和 UserDefaults（快速读取）
        Defaults[.appearanceMode] = mode.rawValue

        do {
            try CoreBridge.shared.setSetting(key: settingsKey, value: String(mode.rawValue))
        } catch {
            FFLog.error("ThemeManager: 保存主题到 Rust 失败: \(error.localizedDescription)", log: FFLog.theme)
        }
    }
}
