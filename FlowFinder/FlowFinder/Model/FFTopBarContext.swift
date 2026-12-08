import Foundation

// MARK: - Plan 09.3（2026-12-07）· 顶栏左侧「卡片场景上下文」描述符
//
// 为什么要有这一层：旧顶栏把 `[◧][‹|›][↩]` 三组控件**写死**在 SwiftUI 视图里，
// 于是「这一组该不该出现、该不该亮」只能靠在视图里 if-else 猜卡片类型。后果是三条：
//   ① 撤销钮常驻顶栏，占掉一枚本该留给导航的位（撤销已有 ⌘Z 与「编辑」菜单）；
//   ② 目录卡的「上一级」没有位置 —— Finder 顶栏有它，用户找不到只能回去翻菜单；
//   ③ 起始页 / 标签管理 / 查重这类**没有历史栈**的工具卡也硬套 `<` `>`，
//      点下去只会去动背后看不见的面板历史（典型的「点错对象」）。
//
// 现在改成：控制器按**当前焦点卡片**算出 `FFTopBarContextDescriptor`，
// 顶栏只负责照单渲染。加一种卡片类型只需在控制器侧多算一个分支，
// 顶栏视图永远不认识任何具体卡片种类。

/// 顶栏左侧的场景扩展动作（一枚独立玻璃圆钮）。
///
/// `id` 是稳定标识：既做 SwiftUI `ForEach` 的主键，也做点击回调的载荷 ——
/// 顶栏视图不持有闭包引用，回调统一回宿主按 id 分发（见 `FFGlobalTopBar.onContextAction`）。
struct FFTopBarContextAction {
    let id: String
    let systemName: String
    let tooltip: String
    var isEnabled: Bool = true
    let perform: () -> Void
}

/// 顶栏左侧一帧的完整渲染描述。默认值 = 只有 ◧（折叠收藏夹恒显）。
struct FFTopBarContextDescriptor {
    /// 是否显示 `[ ‹ | › ]` 连体胶囊。目录卡恒真；有内部历史栈的工具卡（设置）为真；
    /// 起始页 / 标签管理 / 查重 / 同步 / 预览这类无历史栈的卡为假。
    var showsNavigation: Bool = false
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    /// 是否显示「上一级」圆钮。只有目录卡为真（工具卡没有「父级」这个概念）。
    var showsGoUp: Bool = false
    /// 位于文件系统根 `/`（或智能文件夹这类没有父路径的虚拟源）时为假 → 按钮置灰。
    var canGoUp: Bool = false
    /// 预留的卡片场景扩展位：后续卡片类型可直接声明自己的顶栏按钮。
    var extraActions: [FFTopBarContextAction] = []

    /// 只有 ◧ 的极简态。
    static let sidebarOnly = FFTopBarContextDescriptor()

    /// 去重签名 —— **只含渲染结果，不含闭包与文案**。
    /// 控制器据此避免每次 `$state` 发射都重建两棵 SwiftUI 玻璃树。
    var signature: String {
        var parts = [showsNavigation ? "1" : "0",
                     canGoBack ? "1" : "0",
                     canGoForward ? "1" : "0",
                     showsGoUp ? "1" : "0",
                     canGoUp ? "1" : "0"]
        for action in extraActions {
            parts.append("\(action.id):\(action.isEnabled ? 1 : 0)")
        }
        return parts.joined(separator: ".")
    }
}

/// 统一的轻量导航协议：任何「有历史栈、能后退前进」的卡片宿主都实现它。
///
/// 目录卡由 `PaneViewModel` 直接满足（历史栈 = `PaneState.history`）；
/// 工具卡可以接自己的内部历史（设置卡接的是分类切换历史）。
protocol FFCardNavigationCapable: AnyObject {
    /// 是否**支持**历史导航（决定 `< | >` 出不出场，而不是「此刻能不能点」）。
    var supportsHistoryNavigation: Bool { get }
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    @discardableResult func goBack() -> Bool
    @discardableResult func goForward() -> Bool
}

// MARK: - 左簇渲染计划

/// 左簇的**渲染计划**：把描述符翻译成「这一帧到底画哪几组控件」的纯函数。
///
/// 为什么单独抽出来：SwiftUI 的 `if` 分支没法在单测里被「看见」，而「起始页必须
/// 只剩 ◧」这类规格恰恰是**可见性**规则。把判定抽成纯函数后，测试断言的就是
/// 视图真正遍历的那份数组 —— 不是另写一份镜像逻辑。
enum FFTopBarLeftClusterLayout {
    enum Item: Hashable {
        case sidebar
        case navigation
        case goUp
        case extra(String)

        var key: String {
            switch self {
            case .sidebar: return "sidebar"
            case .navigation: return "navigation"
            case .goUp: return "goUp"
            case .extra(let id): return "extra:\(id)"
            }
        }
    }

    /// ◧ 恒在（折叠收藏夹是窗口级动作，与焦点卡片无关）；其余按描述符逐个决定。
    static func plannedItems(for descriptor: FFTopBarContextDescriptor) -> [Item] {
        var items: [Item] = [.sidebar]
        if descriptor.showsNavigation { items.append(.navigation) }
        if descriptor.showsGoUp { items.append(.goUp) }
        items.append(contentsOf: descriptor.extraActions.map { .extra($0.id) })
        return items
    }
}

// MARK: - 目录卡接入

extension PaneViewModel: FFCardNavigationCapable {
    /// 目录卡**恒**支持历史导航：即使还没走过路，`‹ ›` 也该在场（置灰即可）。
    /// 这与「无历史栈的工具卡直接隐藏整组」是两件事 —— 前者是能力，后者是不具备。
    public var supportsHistoryNavigation: Bool { true }
    public var canGoBack: Bool { state.historyIndex > 0 }
    public var canGoForward: Bool { state.historyIndex < state.history.count - 1 }
}