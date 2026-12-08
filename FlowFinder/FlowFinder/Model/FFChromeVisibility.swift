import Foundation

/// 导航层各块的可见性契约（B1）。
struct FFChromeFlags: Equatable {
    let sidebar: Bool
    let topBar: Bool
    let tabStrip: Bool
    let fileToolbar: Bool
    let detailsBar: Bool
    let dock: Bool
}

/// 纯函数：由标签内容与单双栏推导导航层可见性。
///
/// 工具标签保留侧栏/顶栏/标签条，隐藏文件工具栏、详情栏与底坞，使用自己的页头/页脚。
enum FFChromeVisibility {
    static func flags(for content: FFTabContent, isSinglePane: Bool) -> FFChromeFlags {
        switch content {
        case .files:
            return FFChromeFlags(sidebar: true, topBar: true, tabStrip: true,
                                 fileToolbar: true, detailsBar: true, dock: true)
        case .tool, .newCard, .search:
            // Q02：起始页与工具标签同款——不占文件容器，也不显示底坞；
            // 侧栏 / 顶栏 / 标签条保留，用户随时能切回别的卡。
            return FFChromeFlags(sidebar: true, topBar: true, tabStrip: true,
                                 fileToolbar: false, detailsBar: false, dock: false)
        }
    }
}
