import AppKit
import Defaults

/// 设置 > 外观 > 界面尺寸（2026-10-21 用户确认三档）。
enum FFSizeLevel: String, CaseIterable {
    case compact
    case comfortable
    case large

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .comfortable: return "舒适"
        case .large: return "大"
        }
    }

    var bodyFontSize: CGFloat {
        switch self {
        case .compact: return 12
        case .comfortable: return 13
        case .large: return 14
        }
    }

    var rowHeight: CGFloat {
        switch self {
        case .compact: return 28
        case .comfortable: return 30
        case .large: return 32
        }
    }

    var iconSize: CGFloat {
        switch self {
        case .compact: return 16
        case .comfortable: return 18
        case .large: return 20
        }
    }
}

enum FFSizePreference {
    static let storageKey = "ff_ui_size_level"

    static var current: FFSizeLevel {
        get {
            FFSizeLevel(rawValue: Defaults[.uiSizeLevel]) ?? .comfortable
        }
        set {
            Defaults[.uiSizeLevel] = newValue.rawValue
            NotificationCenter.default.post(name: .ffSizePreferenceChanged, object: newValue)
        }
    }
}


/// 顶栏（v0.8.1 Task 1.1 定稿）：42pt 栏 / 30pt 标签 / 12pt 空条 / 21pt 共用中线；2026-10-21 的 36pt 与首轮 44pt 均已作废。
enum FFTopBarMetrics {
    static let height: CGFloat = 42
    static let tabHeight: CGFloat = 30
    static let topStrip: CGFloat = 12
    static let centerline: CGFloat = 21
    static let tabFontSize: CGFloat = 13
    static let iconSize: CGFloat = 16
    static let fillet: CGFloat = 10
    static let horizontalMargin: CGFloat = 16
    /// 标签框中心距顶部 27，内容再上移 6pt 对齐 21pt 共用中线。
    static let tabContentOffset: CGFloat = 6
    /// M3（Plan 09）：药丸轨与右侧五颗圆钮之间**保底空白拖动区**。
    /// 24pt 是「能稳定按住并拖动窗口」的最小视觉间隙；旧值 12pt 在五颗圆钮并排时
    /// 会让最后一枚药丸紧贴「更多」钮，整条顶栏找不出一处可以拖窗的地方。
    static let minDragGap: CGFloat = 24
}

enum FFVisualTokens {
    /// 全应用唯一强调色来源（用户可在设置中改；默认系统强调色）。
    static var accent: NSColor { FFAccent.current }
    static var tabUnderlineColor: NSColor { accent }
    static let windowBackground = NSColor.windowBackgroundColor
    static let paneBackground = NSColor.controlBackgroundColor
    static let sidebarBackground = NSColor.underPageBackgroundColor
    static let separator = NSColor.separatorColor
    static let label = NSColor.labelColor
    static let secondaryLabel = NSColor.secondaryLabelColor
    static let tertiaryLabel = NSColor.tertiaryLabelColor
    /// 分组标题、可用性说明、状态计数等「需要读出来」的小字。
    /// tertiaryLabel 在深色底上只有约 2.5:1（实测），第四轮审计 R4-27 的根因；
    /// 纯装饰/真正禁用的控件才用 tertiaryLabel。
    static let hint = NSColor.secondaryLabelColor

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let control: CGFloat = 6
        static let card: CGFloat = 8
        static let details: CGFloat = 12
        static let panel: CGFloat = 12
        /// P03（2026-12-03）：窗口圆角 12 → 20。
        /// 12pt 在 1400pt 宽的大窗上读作「几乎方角」，与面板 14pt、卡片 14pt 挤在一起
        /// 分不出层级；20pt 才让窗口与内部卡片形成两级半径（外大内小），符合 macOS 原生观感。
        static let window: CGFloat = 20
    }

    static var rowHeight: CGFloat { FFSizePreference.current.rowHeight }
    static let rowHeightCompact: CGFloat = 24
    static let toolbarHeight: CGFloat = 34
    static let statusBarHeight: CGFloat = 28
    static let searchFieldHeight: CGFloat = 28
    static var iconSize: CGFloat { FFSizePreference.current.iconSize }
    static let activePaneEdge: CGFloat = 2

    enum Font {
        static let caption = FFDesign.Text.sm
        static let captionMedium = FFDesign.Font.system(11, weight: .medium)
        /// 图例、格式提示这类挤在一行里的小字说明；10pt 只有这一档，收在这里免得各窗口自己写死。
        static let hint = FFDesign.Text.xs
        static var body: NSFont { FFDesign.Font.system( FFSizePreference.current.bodyFontSize) }
        static let sectionTitle = FFDesign.Font.system(15, weight: .medium)
        static let emptyTitle = FFDesign.Text.xl
    }

    enum Motion {
        static let micro: TimeInterval = 0.16
        static let paneMode: TimeInterval = 0.22
    }
}

/// 底坞卡片的深浅色材质（2026-10-30 深色确认稿 A：深玻璃）。
struct FFDetailsCardPalette {
    let background: NSColor
    let tint: NSColor
    let text: NSColor
    let secondary: NSColor
    let border: NSColor
    let handleFill: NSColor
    let actionFill: NSColor
    let inputFill: NSColor
    let inputBorder: NSColor
    let hairline: NSColor

    static func palette(isDark: Bool) -> FFDetailsCardPalette {
        if isDark {
            return FFDetailsCardPalette(
                background: FFDesign.Color.srgb(0.133, 0.149, 0.180, alpha: 1),
                tint: FFDesign.Color.srgb(0.110, 0.130, 0.170, alpha: 0.72),
                text: FFDesign.Color.srgb(0.949, 0.961, 0.980, alpha: 1),
                secondary: FFDesign.Color.srgb(0.659, 0.698, 0.761, alpha: 1),
                border: NSColor.white.withAlphaComponent(0.16),
                handleFill: FFDesign.Color.srgb(0.169, 0.184, 0.220, alpha: 1),
                actionFill: NSColor.white.withAlphaComponent(0.08),
                inputFill: NSColor.white.withAlphaComponent(0.05),
                inputBorder: NSColor.white.withAlphaComponent(0.14),
                hairline: NSColor.white.withAlphaComponent(0.12)
            )
        }
        return FFDetailsCardPalette(
            background: FFDesign.Color.srgb(0.914, 0.922, 0.941, alpha: 1),
            tint: .clear,
            text: FFDesign.Color.srgb(0.122, 0.137, 0.161, alpha: 1),
            secondary: FFDesign.Color.srgb(0.380, 0.416, 0.471, alpha: 1),
            border: NSColor.white.withAlphaComponent(0.65),
            handleFill: NSColor.white,
            actionFill: NSColor.white.withAlphaComponent(0.55),
            inputFill: NSColor.white.withAlphaComponent(0.55),
            inputBorder: NSColor.separatorColor.withAlphaComponent(0.45),
            hairline: NSColor.separatorColor.withAlphaComponent(0.5)
        )
    }
}
