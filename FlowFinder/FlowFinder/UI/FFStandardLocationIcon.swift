import AppKit

/// 标准位置专属单色图标（L3 A：CURRENT.md:534）。
/// 8 个标准位置靠「形状」区分，不再用语义色圆角容器 + 白色 Lucide 符号；
/// 颜色跟随文字色（drawingHandler 内以 .labelColor 渲染），0 自绘 / 0 彩色。
///
/// 2026-11-26：视觉尺寸改为 ink 归一化（FFIconInk）。
/// 原先「先画 20pt 画布再被 imageView 二次缩小」有两层损失：
/// ① 二次缩放让字形边缘糊掉；② SF Symbol 的 pointSize 不是可见尺寸，
/// 同一画布下 `desktopcomputer` 只有 10pt 高、`house` 却有 15pt，
/// 于是「桌面/文稿/下载」看起来明显小于旁边的普通蓝色文件夹。
/// 现在直接按目标边长绘制，并把墨迹盒对齐到普通文件夹图标的墨迹盒。
enum FFStandardLocationIcon {

    /// 未显式给边长时的默认值（侧栏 16pt 档）
    static let defaultSide: CGFloat = 16

    struct Spec: Equatable {
        let symbol: String
    }

    /// 标准位置 → 形状符号（L3 A §5.32 冻结的 8 个不同 SF 形状）。
    /// 顺序无关：一律按标准化路径做全等比对，不做前缀匹配（避免 ~/Desktop2 误命中）。
    private static func specs() -> [(path: String, spec: Spec)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        return [
            // H05：桌面由 desktopcomputer 换 display。
            // H07 残留④（2026-12-01）：`display` 与 `desktopcomputer` 是同一枚实心屏体符号
            // （16pt 下墨迹逐像素相同、fill 0.871），与 doc.text 0.421 / folder 0.358 的细线框
            // 兄弟并排就是「一块实心黑」。字重降到 ultraLight 也只改边缘粗细，仍是实心。
            // 第一次换 `menubar.dock.rectangle`：fill 0.481 线框档，但框内还带一条**实心粗底条**
            // （真机侧栏 4× 放大目检：与 doc.text / arrow.down.circle / square.grid.2x2 的纯细线
            // 相比，桌面那枚底部那块黑明显偏重，仍不是同一套字重）。
            // J01 定档 `menubar.rectangle`：fill 0.359（folder 0.373 / doc.text 0.420 同档），
            // 纯细线框、无实心填充，ink 归一化后与其余收藏行逐行等重。
            (normalize("\(home)/Desktop"), Spec(symbol: "menubar.rectangle")),
            (normalize("\(home)/Documents"), Spec(symbol: "doc.text")),
            (normalize("\(home)/Downloads"), Spec(symbol: "arrow.down.circle")),
            (normalize("/Applications"), Spec(symbol: "square.grid.2x2")),
            (normalize("\(home)/Pictures"), Spec(symbol: "photo")),
            (normalize("\(home)/Movies"), Spec(symbol: "video")),
            (normalize("\(home)/Music"), Spec(symbol: "music.note")),
            (normalize(home), Spec(symbol: "house")),
        ]
    }

    /// 命中标准位置则返回规格，否则 nil
    static func spec(forPath path: String) -> Spec? {
        guard !path.isEmpty else { return nil }
        let normalized = normalize(path)
        return specs().first { $0.path == normalized }?.spec
    }

    /// 路径标准化：展开 ~、去掉尾斜杠、解析符号链接（/Applications 可能指向其他卷）
    private static func normalize(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let standardized = (expanded as NSString).standardizingPath
        // 标准位置通常是真实目录，解析符号链接可覆盖 /Applications 被替换的情况；
        // 解析失败时退回标准化结果
        let resolved = URL(fileURLWithPath: standardized).resolvingSymlinksInPath().path
        return resolved.isEmpty ? standardized : resolved
    }

    // MARK: - 缓存

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        return c
    }()

    // MARK: - 生成

    /// 返回标准位置的专属单色图标；非标准位置返回 nil（调用方应回退到真实图标）。
    /// - Parameters:
    ///   - side: 目标边长（pt）。图标按 ink 对齐到同尺寸普通文件夹图标的视觉盒。
    ///   - isDark: 目标外观。**必须显式传入**：离屏绘制时 `.labelColor` 会被当时上下文解析，
    ///     深色窗口里画出浅色墨迹就等于「图标隐身」（G03 真机缺陷）。
    static func icon(forPath path: String,
                     side: CGFloat = defaultSide,
                     isDark: Bool? = nil) -> NSImage? {
        guard let spec = spec(forPath: path) else { return nil }
        let dark = isDark ?? isDarkAppearance
        let key = "\(normalize(path))|\(Int((side * 4).rounded()))|\(dark ? 1 : 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = makeIcon(spec: spec, side: side, isDark: dark)
        cache.setObject(image, forKey: key)
        return image
    }

    /// ink 归一化绘制：墨迹盒 = 同尺寸普通文件夹图标的墨迹盒，居中、等比、不越界。
    ///
    /// 着色走 `resolvedColor(isDark:)` 的显式两档常量，不再用 `.labelColor` —— 后者在离屏
    /// 绘制时按当时的绘制上下文解析，深色窗口里可能被解析成近黑，等于图标隐身。
    static func makeIcon(spec: Spec, side: CGFloat, isDark: Bool = false) -> NSImage {
        guard side > 0 else { return NSImage(size: .zero) }
        let ink = resolvedColor(isDark: isDark)
        // 与同尺寸普通文件夹「视觉重量相等」：墨迹面积对齐，最长边不越槽位。
        if let fitted = FFIconInk.matchedToFolder(symbolName: spec.symbol,
                                                  side: side,
                                                  color: ink) {
            return fitted
        }
        // 兜底：量测失败（极端环境下离屏上下文不可用）时退回按边长比例绘制，
        // 至少保证不会画出空白图。
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            var config = NSImage.SymbolConfiguration(pointSize: side * 0.62, weight: .regular)
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
            guard let symbol = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return true }
            let s = symbol.size
            let maxSide = side * 0.72
            let scale = min(maxSide / max(s.width, 0.001), maxSide / max(s.height, 0.001), 1)
            let w = s.width * scale, h = s.height * scale
            symbol.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2,
                                   width: w, height: h),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = false
        return image
    }
}
// MARK: - G03（2026-11-29）· 深浅双态可见性

extension FFStandardLocationIcon {
    /// 深色外观下应使用的图标色。
    ///
    /// 为什么需要这个出口：`drawingHandler` 里的 `.labelColor` 在**离屏绘制时**会被解析成
    /// 当时上下文的动态值 —— 深色窗口里如果绘制发生在浅色上下文（或反之），墨迹会与侧栏
    /// 底色几乎同色，真机上就是「桌面 / 下载 / 文稿三枚图标看不见」。
    /// 因此着色改用**显式两档常量**：浅色近黑、深色近白，任何绘制上下文都不会被二次解析。
    static func resolvedColor(isDark: Bool) -> NSColor {
        if isDark {
            // 深色侧栏（≈ #232A36）上必须接近纯白才够对比。
            return FFDesign.Color.srgb(0.96, 0.97, 0.99, alpha: 0.95)
        }
        return FFDesign.Color.srgb(0.13, 0.15, 0.19, alpha: 0.92)
    }

    /// 给定底色下该图标应取的色（测试与生产共用同一判据）。
    static func contrastRatio(for isDark: Bool) -> CGFloat {
        let ink = resolvedColor(isDark: isDark)
        let background = backdropColor(isDark: isDark)
        let l1 = FFUnifiedDockSurface.relativeLuminance(ink)
        let l2 = FFUnifiedDockSurface.relativeLuminance(background)
        let hi = max(l1, l2), lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    /// 侧栏行的实际底色（浅色 #F4F6FA / 深色 #232A36，均取悬浮玻璃卡压住窗口后的观感色）。
    static func backdropColor(isDark: Bool) -> NSColor {
        if isDark {
            return FFDesign.Color.srgb(35.0 / 255.0, 42.0 / 255.0, 54.0 / 255.0, alpha: 1)
        }
        return FFDesign.Color.srgb(244.0 / 255.0, 246.0 / 255.0, 250.0 / 255.0, alpha: 1)
    }

    /// 浅色 / 深色各自的默认值（供调用方在不知道外观时兜底）。
    static var isDarkAppearance: Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    /// 卷类型（G03）：用于在没有真图标时选回退符号。
    ///
    /// 判据只用路径本身，不打网络：`/Volumes/*` 视为外置卷，`/Network` 或 `//` 前缀视为网络卷，
    /// 其余视为内部卷。真正挂载失败时 `NSWorkspace` 会给占位虚线图，由 `FFSidebarIconSanity` 拦下。
    static func volumeKind(forPath path: String) -> VolumeKind {
        guard !path.isEmpty else { return .internal }
        if path.hasPrefix("//") || path.hasPrefix("/Network/") { return .network }
        if path.hasPrefix("/Volumes/") { return .external }
        return .internal
    }

    /// 卷类型 → SF Symbol 回退名（计划 G03 指定的三枚）。
    static func fallbackSymbol(forPath path: String, isDirectory: Bool) -> String {
        guard isDirectory else { return "doc" }
        switch volumeKind(forPath: path) {
        case .internal: return "internaldrive"
        case .external: return "externaldrive"
        case .network: return "server.rack"
        }
    }

    /// 卷类型（内部 / 外置 / 网络）。
    enum VolumeKind: Equatable {
        case `internal`
        case external
        case network
    }
}
