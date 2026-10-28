import AppKit

/// 导航层 chrome 图标的 SF Symbols 解析器（B1）。
///
/// 只覆盖动作/导航语义；未映射的名称（文件类型、文件夹、位置彩色图标等）继续走
/// `FFIcon`（Lucide/Phosphor），随 B2/B5 页面重做再统一，避免本轮无视觉确认地
/// 改变文件类型图标。
enum FFChromeIcon {
    /// 语义 → SF Symbols 名称。新增导航动作时在这里登记，禁止在视图里写死字符串。
    static let mapping: [FFIconName: String] = [
        .chevronLeft: "chevron.left",
        .chevronRight: "chevron.right",
        .chevronUp: "arrow.up",
        .arrowUp: "arrow.up",
        .arrowDown: "arrow.down",
        .chevronsUpDown: "chevron.up.chevron.down",
        .refreshCw: "arrow.clockwise",
        .list: "list.bullet",
        .grid2x2: "square.grid.2x2",
        .eye: "eye",
        .ellipsis: "ellipsis",
        .panelLeftClose: "sidebar.left",
        .panelLeftOpen: "sidebar.left",
        .panelLeft: "sidebar.left",
        .sun: "sun.max",
        .moon: "moon",
        .circleDot: "circle.lefthalf.filled",
        .columns2: "rectangle.split.2x1",
        .square: "rectangle",
        .x: "xmark",
        .plus: "plus",
        .search: "magnifyingglass",
        .wrench: "wrench.and.screwdriver",
        .listChecks: "checklist",
        .scanSearch: "doc.text.magnifyingglass",
        .replace: "square.and.pencil",
        .folderTree: "folder.badge.gearshape",
        .settings: "gearshape",
        .info: "info.circle",
        .tag: "tag",
        .wandSparkles: "wand.and.sparkles",
        .server: "server.rack",
        .hardDrive: "internaldrive",
        .network: "network",
        FFIconName("externaldrive"): "externaldrive",
        .monitor: "display",
        .pencil: "pencil",
        .check: "checkmark",
    ]

    /// 导航动作图标 → template NSImage；未登记或系统无此符号时回退到旧图标层。
    static func image(_ icon: FFIconName, size: CGFloat) -> NSImage? {
        guard let name = mapping[icon],
              let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular))
        else {
            return FFIcon.template(icon, size: size)
        }
        symbol.isTemplate = true
        return symbol
    }
}
