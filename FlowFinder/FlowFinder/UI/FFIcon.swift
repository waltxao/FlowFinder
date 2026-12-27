import AppKit
import SwiftUI

// L3 A（CURRENT.md:534，2026-11-09 冻结）：全部图标一律单色 SF Symbol，
// 颜色跟随文字色；0 自绘 / 0 混排（不再 SF / Lucide / Phosphor 并用）。
// 本文件是「语义名 → SF Symbol 名」的单一真源，不再读取任何 SVG 资源。
// 旧文件头「Lucide 图标层…不再直接用 SF Symbol」口径作废（§5.32）。
// 2026-11-11 第一百零九轮：FFChromeIcon 的 38 条映射已收敛进本表（PLAN §4 :86）。

struct FFIconName: RawRepresentable, Hashable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
}

extension FFIconName {
    static let archive = FFIconName("archive")
    static let arrowDown = FFIconName("arrow-down")
    static let arrowDownAZ = FFIconName("arrow-down-a-z")
    static let arrowLeft = FFIconName("arrow-left")
    static let arrowRight = FFIconName("arrow-right")
    static let arrowRightToLine = FFIconName("arrow-right-to-line")
    static let arrowUp = FFIconName("arrow-up")
    static let arrowUpAZ = FFIconName("arrow-up-a-z")
    static let arrowUpDown = FFIconName("arrow-up-down")
    /// R00b（2026-12-03）：底坞「移动到…」与右键「移动到 ▸」统一用右上箭头，不再用带 + 的文件夹。
    static let arrowUpRight = FFIconName("arrow-up-right")
    static let boltFill = FFIconName("bolt-fill")
    static let box = FFIconName("box")
    static let check = FFIconName("check")
    static let chevronDown = FFIconName("chevron-down")
    static let chevronLeft = FFIconName("chevron-left")
    static let chevronRight = FFIconName("chevron-right")
    static let chevronUp = FFIconName("chevron-up")
    static let chevronsUpDown = FFIconName("chevrons-up-down")
    static let circleAlert = FFIconName("circle-alert")
    static let circleCheck = FFIconName("circle-check")
    static let circleDot = FFIconName("circle-dot")
    static let circleHelp = FFIconName("circle-help")
    static let circleX = FFIconName("circle-x")
    static let clipboard = FFIconName("clipboard")
    static let clipboardPaste = FFIconName("clipboard-paste")
    static let cloud = FFIconName("cloud")
    static let code = FFIconName("code")
    static let columns2 = FFIconName("columns-2")
    static let columns3 = FFIconName("columns-3")
    static let compass = FFIconName("compass")
    static let copy = FFIconName("copy")
    static let curlybraces = FFIconName("curlybraces")
    static let database = FFIconName("database")
    static let download = FFIconName("download")
    static let eject = FFIconName("eject")
    static let ellipsis = FFIconName("ellipsis")
    static let ellipsisVertical = FFIconName("ellipsis-vertical")
    static let externalLink = FFIconName("external-link")
    static let eye = FFIconName("eye")
    static let displaySettings = FFIconName("display-settings")
    /// G03B：卡头第二枚按钮的语义从「显示设置」改为「分组依据」。
    static let groupBy = FFIconName("group-by")
    static let viewGrid = FFIconName("view-grid")
    static let overflowDots = FFIconName("overflow-dots")
    static let eyeOff = FFIconName("eye-off")
    static let file = FFIconName("file")
    static let fileArchive = FFIconName("file-archive")
    static let fileAudio = FFIconName("file-audio")
    static let fileCode = FFIconName("file-code")
    static let fileImage = FFIconName("file-image")
    static let fileSpreadsheet = FFIconName("file-spreadsheet")
    static let fileText = FFIconName("file-text")
    static let fileType = FFIconName("file-type")
    static let fileVideo = FFIconName("file-video")
    static let film = FFIconName("film")
    static let folder = FFIconName("folder")
    static let folderOpen = FFIconName("folder-open")
    static let folderPlus = FFIconName("folder-plus")
    static let folderTree = FFIconName("folder-tree")
    static let grid2x2 = FFIconName("grid-2x2")
    static let hardDrive = FFIconName("hard-drive")
    static let image = FFIconName("image")
    static let info = FFIconName("info")
    static let layers = FFIconName("layers")
    static let layoutGrid = FFIconName("layout-grid")
    static let link = FFIconName("link")
    static let link2 = FFIconName("link-2")
    static let list = FFIconName("list")
    static let listChecks = FFIconName("list-checks")
    static let loaderCircle = FFIconName("loader-circle")
    static let lockFill = FFIconName("lock-fill")
    static let maximize = FFIconName("maximize")
    static let minimize = FFIconName("minimize")
    static let minus = FFIconName("minus")
    static let monitor = FFIconName("monitor")
    static let moon = FFIconName("moon")
    static let music = FFIconName("music")
    static let network = FFIconName("network")
    static let palette = FFIconName("palette")
    static let panelLeft = FFIconName("panel-left")
    static let panelLeftClose = FFIconName("panel-left-close")
    static let panelLeftOpen = FFIconName("panel-left-open")
    static let panelRight = FFIconName("panel-right")
    static let panelTop = FFIconName("panel-top")
    static let penLine = FFIconName("pen-line")
    static let pencil = FFIconName("pencil")
    static let pencilAndListClipboard = FFIconName("pencil-and-list-clipboard")
    static let plus = FFIconName("plus")
    static let plusRectangleOnRectangle = FFIconName("plus-rectangle-on-rectangle")
    static let presentation = FFIconName("presentation")
    static let puzzlepieceExtension = FFIconName("puzzlepiece-extension")
    static let redo2 = FFIconName("redo-2")
    static let refreshCw = FFIconName("refresh-cw")
    static let replace = FFIconName("replace")
    static let rotateCcw = FFIconName("rotate-ccw")
    static let rotateCw = FFIconName("rotate-cw")
    static let rows3 = FFIconName("rows-3")
    static let scanSearch = FFIconName("scan-search")
    static let scissors = FFIconName("scissors")
    static let search = FFIconName("search")
    static let server = FFIconName("server")
    static let settings = FFIconName("settings")
    static let sparkles = FFIconName("sparkles")
    static let square = FFIconName("square")
    /// R06（2026-12-04）：预览页右上快捷胶囊「在默认应用中打开」的语义名。
    /// 旧写法直接传 `FFIconName("arrow.up.forward.app")`（原始 SF 名当语义名），
    /// 映射表里没有这个键 → 落到 `questionmark.square.dashed` 虚线问号占位。
    static let arrowUpForwardApp = FFIconName("arrow-up-forward-app")
    /// R06（2026-12-04）：预览页「共享此文件」的语义名。同上一处，
    /// 旧写法 `FFIconName("square.and.arrow.up")` 未登记 → 虚线问号占位。
    static let squareAndArrowUp = FFIconName("square-and-arrow-up")
    static let squareSplitHorizontal = FFIconName("square-split-horizontal")
    static let star = FFIconName("star")
    static let sun = FFIconName("sun")
    static let tag = FFIconName("tag")
    static let tags = FFIconName("tags")
    static let terminal = FFIconName("terminal")
    static let trash2 = FFIconName("trash-2")
    static let trayAndArrowDownFill = FFIconName("tray-and-arrow-down-fill")
    static let trayAndArrowDown = FFIconName("tray-and-arrow-down")
    static let triangleAlert = FFIconName("triangle-alert")
    static let type = FFIconName("type")
    static let undo2 = FFIconName("undo-2")
    static let upload = FFIconName("upload")
    static let wandSparkles = FFIconName("wand-sparkles")
    static let wifiOff = FFIconName("wifi-off")
    static let wrench = FFIconName("wrench")
    static let x = FFIconName("x")
}

/// 历史形参兼容：既有多处调用仍传 style: .line。
/// L3 A 单色口径下 line / duotone 渲染一致（不再有 18% 填色变体）。
enum FFIconStyle {
    case line
    case duotone
}

/// 图标后端（L3 A）：只剩 SF Symbols 一种。
enum FFIconBackend: Equatable {
    case sfSymbol(String)
}

/// 语义名 → SF Symbol 名的单一真源（PLAN §4 :84-86 收敛）。
enum FFIconResolver {
    static let symbols: [FFIconName: String] = [
        .archive: "archivebox",
        .arrowDown: "arrow.down",
        .arrowDownAZ: "arrow.down.to.line",
        .arrowLeft: "arrow.left",
        .arrowRight: "arrow.right",
        .arrowRightToLine: "arrow.right.to.line",
        .arrowUp: "arrow.up",
        .arrowUpAZ: "arrow.up.to.line",
        .arrowUpDown: "arrow.up.arrow.down",
        .arrowUpRight: "arrow.up.right",
        .boltFill: "bolt.fill",
        .box: "shippingbox",
        .check: "checkmark",
        .chevronDown: "chevron.down",
        .chevronLeft: "chevron.left",
        .chevronRight: "chevron.right",
        .chevronUp: "chevron.up",
        .chevronsUpDown: "chevron.up.chevron.down",
        .circleAlert: "exclamationmark.circle",
        .circleCheck: "checkmark.circle",
        .circleDot: "circle.lefthalf.filled",
        .circleHelp: "questionmark.circle",
        .circleX: "xmark.circle",
        .clipboard: "doc.on.clipboard",
        .clipboardPaste: "doc.on.clipboard",
        .cloud: "cloud",
        .code: "chevron.left.forwardslash.chevron.right",
        .columns2: "rectangle.split.2x1",
        .columns3: "rectangle.split.3x1",
        .compass: "location.north.circle",
        .copy: "doc.on.doc",
        .curlybraces: "curlybraces",
        .database: "cylinder.split.1x2",
        .download: "arrow.down.circle",
        .eject: "eject",
        .ellipsis: "ellipsis",
        .ellipsisVertical: "ellipsis",
        .externalLink: "arrow.up.right.square",
        .arrowUpForwardApp: "arrow.up.forward.app",
        .squareAndArrowUp: "square.and.arrow.up",
        .eye: "eye",
        .displaySettings: "slider.horizontal.3",
        .groupBy: "rectangle.grid.1x2",
        .viewGrid: "square.grid.2x2",
        .overflowDots: "ellipsis",
        .eyeOff: "eye.slash",
        .file: "doc",
        .fileArchive: "doc.zipper",
        .fileAudio: "music.note",
        .fileCode: "chevron.left.forwardslash.chevron.right",
        .fileImage: "photo",
        .fileSpreadsheet: "tablecells",
        .fileText: "doc.text",
        .fileType: "doc",
        .fileVideo: "video",
        .film: "film",
        .folder: "folder",
        .folderOpen: "folder.fill",
        .folderPlus: "folder.badge.plus",
        .folderTree: "list.bullet.indent",
        .grid2x2: "square.grid.2x2",
        .hardDrive: "internaldrive",
        .image: "photo",
        .info: "info.circle",
        .layers: "square.3.layers.3d",
        .layoutGrid: "square.grid.2x2",
        .link: "link",
        .link2: "link",
        .list: "list.bullet",
        .listChecks: "checklist",
        .loaderCircle: "arrow.triangle.2.circlepath",
        .lockFill: "lock.fill",
        .maximize: "arrow.up.left.and.arrow.down.right",
        .minimize: "arrow.down.right.and.arrow.up.left",
        .minus: "minus",
        .monitor: "display",
        .moon: "moon",
        .music: "music.note",
        .network: "network",
        .palette: "paintpalette",
        .panelLeft: "sidebar.left",
        .panelLeftClose: "sidebar.left",
        .panelLeftOpen: "sidebar.left",
        .panelRight: "sidebar.right",
        .panelTop: "menubar.rectangle",
        .penLine: "pencil.line",
        .pencil: "pencil",
        .pencilAndListClipboard: "pencil.and.list.clipboard",
        .plus: "plus",
        .plusRectangleOnRectangle: "plus.rectangle.on.rectangle",
        .presentation: "rectangle.on.rectangle",
        // Plan 10C-R3 · A4（2026-12-09 用户裁定）：插件图标统一为叠层 `square.3.layers.3d`。
        //
        // 为什么换：`puzzlepiece.extension` 在 11–13pt 下三个凸起只剩一团糊点，
        // 读不出「扩展」语义；叠层图标（3D 方片摞叠）在同样字号下轮廓清楚，
        // 且与「插件中心」这种「多个扩展叠在一起」的语义更贴。
        // 语义名 `puzzlepieceExtension` **不改**（全仓 8 处引用靠它寻址），只换底层 SF 名。
        .puzzlepieceExtension: "puzzlepiece.extension",
        .redo2: "arrow.uturn.forward",
        .refreshCw: "arrow.clockwise",
        .replace: "arrow.left.arrow.right",
        .rotateCcw: "arrow.counterclockwise",
        .rotateCw: "arrow.clockwise",
        .rows3: "rectangle.grid.1x2",
        .scanSearch: "doc.text.magnifyingglass",
        .scissors: "scissors",
        .search: "magnifyingglass",
        .server: "server.rack",
        .settings: "gearshape",
        .sparkles: "sparkles",
        .square: "rectangle",
        .squareSplitHorizontal: "rectangle.split.1x2",
        .star: "star",
        .sun: "sun.max",
        .tag: "tag",
        .tags: "tag.fill",
        .terminal: "terminal",
        .trash2: "trash",
        .trayAndArrowDownFill: "tray.and.arrow.down.fill",
        .trayAndArrowDown: "tray.and.arrow.down",
        .triangleAlert: "exclamationmark.triangle",
        .type: "textformat",
        .undo2: "arrow.uturn.backward",
        .upload: "arrow.up.circle",
        .wandSparkles: "wand.and.stars",
        .wifiOff: "wifi.slash",
        .wrench: "wrench.and.screwdriver",
        .x: "xmark",
        FFIconName("externaldrive"): "externaldrive",
        // P1-6：内置插件 definition.iconSymbol 是原始 SF Symbol 名（如 "arrow.left.arrow.right"），
        // 卡头固定插件药丸直接以 FFIconName(definition.iconSymbol) 查这张语义表。
        // 旧表缺这 3 项 → 查表失败回落 questionmark.square.dashed，目录同步等图标显示成 [?]。
        // 这里把插件用到的原始 SF 名登记为同名语义键；FFIconFoundation 单测逐一守护全部 definitions。
        FFIconName("tray.and.arrow.down"): "tray.and.arrow.down",
        FFIconName("square.on.square"): "square.on.square",
        FFIconName("arrow.left.arrow.right"): "arrow.left.arrow.right",
    ]

    static func symbol(for name: FFIconName) -> String {
        symbols[name] ?? "questionmark.square.dashed"
    }

    /// 兼容形状：旧测试可读 backend(for:)；L3 A 下只有一种后端。
    static func backend(for name: FFIconName) -> FFIconBackend {
        .sfSymbol(symbol(for: name))
    }

    static var unmappedNames: [FFIconName] {
        FFIconName.allCases.filter { symbols[$0] == nil }
    }
}

enum FFIcon {
    enum Metrics {
        static let toolbar: CGFloat = 15
        static let inline: CGFloat = 13
        static let menu: CGFloat = 16
        static let list: CGFloat = 18
    }

    // MARK: - Plan 10B · T7 图标字重单一真源

    /// AppKit 侧 SF Symbol 的默认字重。
    ///
    /// 为什么从 `.regular` 抬到 `.medium`：本仓图标绝大多数落在 12–15pt 的小尺寸上，
    /// 叠在深/浅玻璃材质上时 `.regular` 的笔画只有约 1px，视觉上「偏细偏虚」，
    /// 齿轮、放大镜这类细节多的符号尤其糊团。`.medium` 在 12–14pt 下仍不糊，
    /// 同时把小图标的可读性拉齐到正文水平。
    ///
    /// 这里是**唯一真源**：`FFIcon` 与 `FFIconInk` 都读它，SwiftUI 侧读 `defaultSwiftUIWeight`。
    static let defaultSymbolWeight: NSFont.Weight = .medium

    /// SwiftUI 侧对应字重（`Image(systemName:).fontWeight(...)`）。
    /// 与 `defaultSymbolWeight` 必须同档 —— 两侧不一致会出现「同一排图标一半粗一半细」。
    static let defaultSwiftUIWeight: Font.Weight = .medium

    private static let lock = NSLock()
    static func finderFolderSymbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    private static var imageCache: [String: NSImage] = [:]

    /// 模板图（跟随控件 tint / 深浅色自动反色）。按钮、菜单项优先用这个。
    // 06-3 / 06-4 确认稿的 24 单位图形。两层等宽，外轮廓互不相连。
    static func directoryPluginSymbol(_ name: String) -> NSImage {
        symbolImage(name, size: Metrics.toolbar, color: nil, isTemplate: true)
    }

    private static func groupOutline(size: CGFloat, color: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let u = rect.width / 24
            (color ?? NSColor.black).setStroke()
            (color ?? NSColor.black).setFill()
            for top: CGFloat in [3, 14] {
                FFContinuousCornerPath.roundedRectPath(in: NSRect(x: 2*u, y: top*u, width: 5*u, height: 7*u), cornerRadius: 1.4*u).fill()
                let row = FFContinuousCornerPath.roundedRectPath(in: NSRect(x: 10*u, y: (top+1)*u, width: 12*u, height: 5*u), cornerRadius: u)
                row.lineWidth = 2.15*u
                row.stroke()
            }
            return true
        }
        image.isTemplate = color == nil
        return image
    }

    static func headerSort(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            let u = rect.width / 24
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 2.25*u
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for (y, end): (CGFloat, CGFloat) in [(5, 13), (12, 10), (19, 7)] {
                path.move(to: NSPoint(x: 2*u, y: y*u))
                path.line(to: NSPoint(x: end*u, y: y*u))
            }
            path.move(to: NSPoint(x: 18*u, y: 4*u))
            path.line(to: NSPoint(x: 18*u, y: 20*u))
            path.move(to: NSPoint(x: 14*u, y: 16*u))
            path.line(to: NSPoint(x: 18*u, y: 20*u))
            path.line(to: NSPoint(x: 22*u, y: 16*u))
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    static func template(_ name: FFIconName, size: CGFloat = Metrics.toolbar) -> NSImage {
        if name == .groupBy { return groupOutline(size: size + 3, color: nil) }
        return symbolImage(FFIconResolver.symbol(for: name), size: size, color: nil, isTemplate: true)
    }

    /// 指定颜色的单色实色图。style 保留为兼容形参，L3 A 下不再产生视觉差异。
    static func image(_ name: FFIconName,
                      size: CGFloat = Metrics.toolbar,
                      color: NSColor = .labelColor,
                      style: FFIconStyle = .line) -> NSImage {
        if name == .groupBy { return groupOutline(size: size, color: color) }
        return symbolImage(FFIconResolver.symbol(for: name), size: size, color: color, isTemplate: false)
    }

    /// 列表/网格里按「可见高度」绘制的图标（ink 归一化）。
    ///
    /// 为什么需要：SF Symbol 的 pointSize 不是可见尺寸。18pt 画布下实测墨迹：
    /// 普通文件夹 17.00 × 13.75，而 `doc.text` 是 13.25 × 15.12——同一列里
    /// 文件图标比文件夹「瘦高」，视觉重心对不齐。这个方法按墨迹盒等比缩放，
    /// 保证最终可见高度正好等于 `visualHeight`（宽度按原始比例，不拉伸）。
    /// - Parameters:
    ///   - name: 语义图标名
    ///   - side: 画布边长（pt），必须 ≥ visualHeight，否则会被裁切
    ///   - visualHeight: 期望的可见高度（pt）
    ///   - color: 实色（非模板）
    static func listImage(_ name: FFIconName,
                          side: CGFloat,
                          visualHeight: CGFloat,
                          color: NSColor = .labelColor) -> NSImage {
        if let fitted = FFIconInk.fittedImage(symbolName: FFIconResolver.symbol(for: name),
                                              side: side,
                                              inkHeight: visualHeight,
                                              color: color) {
            return fitted
        }
        return image(name, size: visualHeight, color: color)
    }

    /// 资源自检：L3 A 目标态下包内不应残留任何 Phosphor SVG；返回残留文件名（应为 []）。
    static func missingAssets() -> [String] {
        guard let root = Bundle.main.resourceURL?
            .appendingPathComponent("Icons/Phosphor", isDirectory: true) else { return [] }
        var out: [String] = []
        let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = en?.nextObject() as? URL, url.pathExtension == "svg" {
            out.append(url.lastPathComponent)
        }
        return out
    }

    /// P5：文本 / 代码文档的语义图标（替代 18pt 下糊成白方块的 NSWorkspace 文档图标）。
    ///
    /// 为什么必须换：`NSWorkspace.shared.icon(forFile:)` 对 .txt/.md/.json/.swift 这类
    /// 纯文本返回的是一张带大量留白的纸页图，缩到 18pt 只剩一块纯白方块
    /// （真机截图实锤）——既不可辨认也不符合本产品「单色线框图标」的语言。
    /// 这里按扩展名给一枚清晰的 SF Symbol，并配语义色（深浅色都能读）。
    enum DocSymbol {

        /// 扩展名 → 图标。未命中返回 nil（调用方继续走 NSWorkspace 真图标 / 缩略图）。
        static func symbol(forPath path: String) -> FFIconName? {
            switch (path as NSString).pathExtension.lowercased() {
            case "swift", "rs", "py", "js", "ts", "tsx", "jsx", "go", "java", "kt", "c", "h", "cpp", "m", "mm":
                return .fileCode
            case "json", "yaml", "yml", "toml", "xml", "plist":
                return .curlybraces
            case "html", "htm", "css", "scss":
                return .code
            case "txt", "md", "markdown", "rtf", "log", "csv":
                return .fileText
            default:
                return nil
            }
        }

        /// 语义色：代码偏蓝、结构化配置偏紫、纯文本偏中性。
        /// 全部用动态系统色，深浅外观自动适配（不写死 CGColor）。
        static func tint(forPath path: String) -> NSColor {
            switch (path as NSString).pathExtension.lowercased() {
            case "swift", "rs", "py", "js", "ts", "tsx", "jsx", "go", "java", "kt", "c", "h", "cpp", "m", "mm",
                 "html", "htm", "css", "scss":
                return .systemBlue
            case "json", "yaml", "yml", "toml", "xml", "plist":
                return .systemPurple
            default:
                return .secondaryLabelColor
            }
        }
    }

    /// SF Symbols 自检：返回当前系统不存在的符号名。
    static func missingSymbols() -> [String] {
        FFIconName.allCases.compactMap { name in
            let s = FFIconResolver.symbol(for: name)
            return NSImage(systemSymbolName: s, accessibilityDescription: nil) == nil ? s : nil
        }
    }

    private static func symbolImage(_ name: String,
                                    size: CGFloat,
                                    color: NSColor?,
                                    isTemplate: Bool) -> NSImage {
        let key = "sf|\(name)|\(size)|\(color?.ffHexString ?? "t")|\(isTemplate)"
        lock.lock()
        if let hit = imageCache[key] { lock.unlock(); return hit }
        lock.unlock()

        var config = NSImage.SymbolConfiguration(pointSize: size, weight: defaultSymbolWeight)
        if !isTemplate, let color {
            config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            NSLog("[FFIcon] 缺少 SF Symbol: %@", name)
            return NSImage(size: NSSize(width: size, height: size))
        }
        image.isTemplate = isTemplate
        lock.lock()
        imageCache[key] = image
        lock.unlock()
        return image
    }
}

extension NSColor {
    /// "0a84ff" 形式（不带 #），供 SVG 染色使用
    var ffHexString: String {
        let c = usingColorSpace(.sRGB) ?? NSColor.black
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "%02x%02x%02x", r, g, b)
    }
}

extension FFIconName {
    static let allCases: [FFIconName] = [.archive, .arrowDown, .arrowDownAZ, .arrowLeft, .arrowRight, .arrowRightToLine, .arrowUp, .arrowUpAZ, .arrowUpDown, .arrowUpRight, .boltFill, .box, .check, .chevronDown, .chevronLeft, .chevronRight, .chevronUp, .chevronsUpDown, .circleAlert, .circleCheck, .circleDot, .circleHelp, .circleX, .clipboard, .clipboardPaste, .cloud, .code, .columns2, .columns3, .compass, .copy, .curlybraces, .database, .download, .eject, .ellipsis, .ellipsisVertical, .externalLink, .eye, .eyeOff, .file, .fileArchive, .fileAudio, .fileCode, .fileImage, .fileSpreadsheet, .fileText, .fileType, .fileVideo, .film, .folder, .folderOpen, .folderPlus, .folderTree, .grid2x2, .hardDrive, .image, .info, .layers, .layoutGrid, .link, .link2, .list, .listChecks, .loaderCircle, .lockFill, .maximize, .minimize, .minus, .monitor, .moon, .music, .network, .palette, .panelLeft, .panelLeftClose, .panelLeftOpen, .panelRight, .panelTop, .penLine, .pencil, .pencilAndListClipboard, .plus, .plusRectangleOnRectangle, .presentation, .puzzlepieceExtension, .redo2, .refreshCw, .replace, .rotateCcw, .rotateCw, .rows3, .scanSearch, .scissors, .search, .server, .settings, .sparkles, .square, .arrowUpForwardApp, .squareAndArrowUp, .squareSplitHorizontal, .star, .sun, .tag, .tags, .terminal, .trash2, .trayAndArrowDown, .trayAndArrowDownFill, .triangleAlert, .type, .undo2, .upload, .wandSparkles, .wifiOff, .wrench, .x]
}

extension NSButton {
    /// 统一的按钮图标设置：模板图 + 只显示图
    func ffIcon(_ name: FFIconName, size: CGFloat = FFIcon.Metrics.toolbar) {
        image = FFIcon.template(name, size: size)
        imagePosition = .imageOnly
    }
}
/// 只对自绘文件夹重画前片与内页。访达自定义图像不附加任何覆盖层。
