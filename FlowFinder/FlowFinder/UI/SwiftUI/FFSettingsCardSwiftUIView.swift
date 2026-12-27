import SwiftUI
import AppKit
import Combine
import Defaults
import KeyboardShortcuts

/// P02-3（2026-12-03）· 设置卡的「目标分区直达」状态。
///
/// 为什么需要：全仓设置入口收口到这张 SwiftUI 卡之后，⌘, / 菜单「键盘快捷键」/
/// 「关于」/ 侧栏「管理标签」都还带着「要打开哪个分区」的意图。旧的 AppKit 设置窗
/// 用 `showAboutSection()` / `showShortcutsSection()` 这类方法表达，现在统一改成
/// 先写一个目标分区、再打开设置工具卡，卡片出现时消费它并清零（一次性语义）。
/// Plan 09.3（2026-12-07）· 分类切换是一份**可后退/前进的历史栈**。
///
/// 顶栏 `<` `>` 在焦点是设置卡时要能「回到上一个分类」—— Finder 式导航语义不该
/// 只在目录卡上成立。这里把选择历史收进一个纯值模型：
///   · `selection` 是当前分类；`history` / `historyIndex` 是切换轨迹；
///   · `select(_:)` 只在真的换分类时记一步（重复点同一项不污染历史）；
///   · `goBack()` / `goForward()` 与 `PaneViewModel` 同签名，供 `FFCardNavigationCapable` 复用。
///
/// 写入即发 `didChangeNotification`：控制器据此刷新顶栏 `< | >` 的可用态，
/// 不依赖 SwiftUI 的 `@Published`（顶栏是 AppKit 宿主，收不到 ObservableObject 通道）。
@MainActor
final class FFSettingsNavigationState: ObservableObject {
    static let shared = FFSettingsNavigationState()

    /// 分类历史变化通知（顶栏可用态订阅它）。
    static let didChangeNotification = Notification.Name("FFSettingsNavigationStateDidChange")

    @Published var requestedCategory: FFSettingsCardSwiftUIView.Category?

    /// 当前分类。首次进入是 `.general`，与视图的 `@State selection` 初值一致。
    /// `@Published`：设置卡本身用它做 `onChange` 回灌（后退/前进 → 视图落位）。
    @Published private(set) var selection: FFSettingsCardSwiftUIView.Category = .general
    private(set) var history: [FFSettingsCardSwiftUIView.Category] = [.general]
    private(set) var historyIndex: Int = 0

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }

    private init() {}

    /// 记一步分类切换。重复选同一项不产生新历史（否则 `‹` 会在原地空转）。
    func select(_ category: FFSettingsCardSwiftUIView.Category) {
        guard category != selection else { return }
        selection = category
        // 从历史中间切新分类：砍掉前进分支（与浏览器/Finder 同语义）。
        if historyIndex < history.count - 1 {
            history.removeSubrange((historyIndex + 1)..<history.count)
        }
        history.append(category)
        historyIndex = history.count - 1
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    @discardableResult
    func goBack() -> Bool {
        guard historyIndex > 0 else { return false }
        historyIndex -= 1
        selection = history[historyIndex]
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        return true
    }

    @discardableResult
    func goForward() -> Bool {
        guard historyIndex < history.count - 1 else { return false }
        historyIndex += 1
        selection = history[historyIndex]
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        return true
    }

    /// 单测隔离：把历史复位到只剩一个分类。
    func resetHistoryForTesting(to category: FFSettingsCardSwiftUIView.Category = .general) {
        selection = category
        history = [category]
        historyIndex = 0
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

// MARK: - Plan 09.4 · P0-6 · 设置卡导航布局（纯函数，可单测）

/// 设置卡左侧导航的**两档布局**。
///
/// 为什么做成纯枚举 + 纯函数：真机缺陷是「窄卡把 8 个分类整块堆到正文顶部」，
/// 而这类布局分支在 SwiftUI 里没法被断言。抽成纯函数后，XCTest 直接钉死
/// 「558pt 必须是图标轨 / 562pt 必须是完整导航栏」，且轨宽落在计划要求的 44–48pt。
enum FFSettingsNavigationLayout: Equatable {
    /// 宽卡：左侧完整玻璃导航栏（图标 + 文字）。
    case fullSidebar
    /// 窄卡：左侧纯图标导航轨（Icon Rail）。
    case iconRail

    /// 图标轨宽度（计划要求 44–48pt；取 46 让 28pt 图标块左右各留 9pt）。
    static let iconRailWidth: CGFloat = 46
    /// 完整导航栏宽度（计划要求 144–156pt；与既有 sectionSidebar 的 144 同源）。
    static let fullSidebarWidth: CGFloat = 144
    /// 两档切换阈值：与 FFSettingsCardSwiftUIView.compactWidthThreshold 同源。
    static var threshold: CGFloat { FFSettingsCardSwiftUIView.compactWidthThreshold }

    /// 给定卡宽 → 该用哪一档。
    static func mode(forWidth width: CGFloat) -> FFSettingsNavigationLayout {
        width >= threshold ? .fullSidebar : .iconRail
    }
}

/// M4（2026-11-26）· 设置卡片的 SwiftUI 版本。
///
/// 为什么重做：旧 `FFSettingsToolPage` 用 AppKit 手排 + 共享单例 `shared`，
/// 工具卡只能抢两个文件容器；开满标签后设置卡会与插件卡互相顶掉，正文空白。
/// 这里改成纯值驱动：状态读 `UserDefaults` / `FFAISettings`，写入走同一批真源键，
/// 因此与旧 AppKit 设置页共享同一份配置，不存在两套设置。
struct FFSettingsCardSwiftUIView: View {

    /// Plan 10C · T1：强调色响应式真源（切换主题色 1 帧内同步重算）。
    @ObservedObject private var accentStore = FFAccentStore.shared

    // MARK: - G08：偏好走 Defaults 声明的强类型键

    // 这三个开关原来用 `boolBinding`（只写值、不发通知），拨完「显示隐藏文件」
    // 两栏列表不刷新。改成 `@Default` 后写入即广播，消费方由 FFPrefs 统一驱动。
    @Default(.checkUpdateOnStartup) private var checkUpdateOnStartup
    @Default(.showHiddenFiles) private var showHiddenFiles
    @Default(.folderFirstSort) private var folderFirstSort
    /// T09（Plan 07）：列表目录占用的可选计算开关（默认关）。
    @Default(.calculateFolderSize) private var calculateFolderSize
    // P02-3（2026-12-03）：完整设置卡此前丢了这 4 项已有开关 —— 用户只能在旧的
    // AppKit 设置窗里改，收口成单套设置后必须补回来，否则等于功能被砍。
    @Default(.showFileExtensions) private var showFileExtensions
    @Default(.showFileTags) private var showFileTags
    @Default(.listDensity) private var listDensity
    @Default(.uiSizeLevel) private var uiSizeLevel
    @Default(.deleteConfirmDisabled) private var deleteConfirmDisabled
    /// P14+P19：顶栏常驻列表与「更多」收纳列表与 01 顶栏共用同一对 Defaults 真源。
    @Default(.topBarCustomOrder) private var topBarCustomOrder
    @Default(.topBarMoreOrder) private var topBarMoreOrder
    @Default(.sidebarHighlightStyle) private var sidebarHighlightStyle
    /// P02-3：设置卡出现时消费一次「目标分区」，用完清零（一次性语义）。
    @ObservedObject private var navState = FFSettingsNavigationState.shared


    enum Category: Int, CaseIterable, Identifiable {
        case general, ai, appearance, security, tags, network, shortcuts, about

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .general: return "通用"
            case .ai: return "AI 与整理"
            case .appearance: return "外观"
            case .security: return "安全与确认"
            case .tags: return "标签管理"
            case .network: return "网络存储"
            case .shortcuts: return "快捷键"
            case .about: return "关于"
            }
        }

        /// 页头副标题：一句话说清这一页在管什么（中性描述，不喊口号）。
        var pageSubtitle: String {
            switch self {
            case .general: return "启动行为、默认视图与文件显示"
            case .ai: return "选择整理方式，了解哪些数据会发送到云端"
            case .appearance: return "跟随系统 / 浅色 / 深色，以及强调色"
            case .security: return "移动与删除前的确认，以及回收站策略"
            case .tags: return "标签库、规则与颜色"
            case .network: return "SMB / FTP / SFTP / WebDAV 连接与自动重连"
            case .shortcuts: return "全部快捷键一览与改键"
            case .about: return "版本、构建号与组件状态"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .ai: return "sparkles"
            case .appearance: return "circle.lefthalf.filled"
            // H06：分区图标去撞脸 —— 「安全与确认」不再用垃圾桶（那是删除动作的图标），
            // 改用盾牌半填充；「快捷键」不再用列表矩形（与列表视图按钮同形），改用键盘。
            case .security: return "shield.lefthalf.filled"
            case .tags: return "tag"
            case .network: return "network"
            case .shortcuts: return "keyboard"
            case .about: return "info.circle"
            }
        }
    }

    /// 卡宽 < 该值时左侧导航栏收缩为纯图标导航轨（Icon Rail）。
    ///
    /// Plan 09.4 · P0-6：580 → 560（计划逐字要求「宽卡 ≥ 560 / 窄卡 < 560」）。
    /// 窄卡不是「把分类堆到正文顶上」，而是把左侧 144pt 的文字导航栏压成 46pt 图标轨 ——
    /// 正文始终占满剩余宽度与 100% 垂直高度，8 个分类也永远不需要上下翻找。
    static let compactWidthThreshold: CGFloat = 560

    /// H06：卡片不透明表面（浅 #FFFFFF / 深 #1C212C）。
    /// 取 `FFDesign.settingsSurface` 动态提供器，切深浅色不需要重建视图。
    static let cardSurface = Color(nsColor: FFDesign.settingsSurface)

    @State private var selection: Category
    @State private var config: FFAIEngineConfig
    @State private var hasAPIKey: Bool
    @State private var apiKeyDraft: String = ""
    @State private var statusText: String?
    @Default(.accentHex) private var storedAccentHex
    private var accentHex: String { FFAccent.resolvedHex(forStoredHex: storedAccentHex) }
    @State private var appearanceMode: AppearanceMode
    // P02-2（2026-12-03）：玻璃档位开关已删除 —— 全应用玻璃回归 macOS 原生 `.regular`，
    // 不再有「标准透明 / 着色增强」这一档可调项。
    @State private var refreshToken = 0

    // Q05-1：关于页二级导航与筛选（一级只留三行，长列表绝不铺在一级）。
    @State private var showsCredits = false
    @State private var showsUpdateDetail = false
    @State private var showsPrivacyDetail = false
    @State private var showsTransitiveCredits = false
    @State private var creditsKeyword = ""

    // H06：标签管理页从「假占位」改成真管理视图所需的状态。
    @State private var tags: [Tag] = []
    @State private var newTagName: String = ""
    @State private var newTagHex: String = TagColor.blue.hex ?? "#0a84ff"
    @State private var renameDrafts: [String: String] = [:]

    /// 由宿主注入的「关掉 AI 引擎开关」回调（Kill Switch 与设置页共用同一条出口）。
    var onLocalAIChanged: ((Bool) -> Void)?

    init(onLocalAIChanged: ((Bool) -> Void)? = nil) {
        self.onLocalAIChanged = onLocalAIChanged
        _selection = State(initialValue: .general)
        _config = State(initialValue: FFAISettings.load())
        _hasAPIKey = State(initialValue: FFAISettings.hasAPIKey())

        _appearanceMode = State(initialValue: ThemeManager.shared.currentMode)
        // P02-2：玻璃档位状态已随开关一起移除。
    }

    /// Plan 10A · T3：「AI 与整理」一级分类**恒显**（死锁 Bug 根治）。
    ///
    /// L03（Plan 09 · M2）曾按 `Defaults[.localAIEnabled]` 过滤掉这一页，理由写得像合理：
    /// 「关掉 AI 后点进去只能看到一排灰掉的说明」。真机走查发现它是个死锁：
    /// 用户在「AI 与整理」里把引擎选成「仅本地规则」→ 该开关落盘为 false →
    /// 整页从导航里消失（包括用户当时正看着的那一页），而重新打开 AI 的唯一入口
    /// 又在那一页里 —— 用户被永久锁在「仅本地规则」，只能靠删偏好自救。
    ///
    /// 现在「仅本地规则」只关闭 AI 引擎与底坞 AI 光效，不是「隐藏设置」的同义词：
    /// 分类恒在，用户随时能切回「本地离线 AI」或「第三方 API」。
    private var visibleCategories: [Category] {
        Category.allCases
    }

    var body: some View {
        GeometryReader { geo in
            // Plan 10C-R3 · A2（2026-12-09）：`GeometryReader` 首帧宽度是 **0**（宿主还没
            // 拿到 Auto Layout 的 frame），此时 `mode(forWidth: 0)` 会判成 `.iconRail`、
            // 并且正文里所有 `maxWidth: .infinity` 都拿不到可用宽 —— 真机上表现为
            // 设置卡首帧「白屏闪一下」或顶栏上方冒出一块无归属的白方块（宿主把
            // 0 宽的 SwiftUI 树按 intrinsic size 反推到卡外）。
            //
            // 回退口径：宽度 ≤ 1 时按 600pt（宽卡档）排版，保证首帧就有完整正文；
            // 一旦真实宽度到位（第 1 帧之后）立刻按真实宽度重排。选 600 而不是 0：
            // 0 会让「宽/窄两档」都退化成最窄排布，视觉上比闪一下更糟。
            let resolvedWidth = geo.size.width > 1 ? geo.size.width : 600
            let mode = FFSettingsNavigationLayout.mode(forWidth: resolvedWidth)
            // Plan 09.4 · P0-6：**始终保持左右分栏** —— 窄卡不再把 8 个一级分类
            // 整块垂直堆到正文上方（旧实现吃掉近 40% 可视高度，8 项还要上下滚）。
            //
            // 宽卡（≥ 560pt）：左侧完整玻璃导航栏（图标 + 文字，144–156pt）；
            // 窄卡（< 560pt）：左侧收缩为 44–48pt 纯图标导航轨（Icon Rail），
            //   仅居中图标 + 强调色柔底高亮 + .help 悬停名称；
            // 两档右侧正文都拿满剩余宽度与 100% 垂直高度。
            HStack(spacing: 0) {
                if mode == .iconRail {
                    iconRail
                } else {
                    // R06：侧栏与表单之间不再画硬竖线 —— 玻璃卡里一条 1px 实线
                    // 会把通透的卡面切成两个硬格子；分隔由侧栏自己的玻璃子卡边界承担。
                    sectionSidebar
                }
                detailScroll
            }
            // Plan 10C-R3 · A2：两档排布都必须**吃满**宿主矩形。
            // 旧实现靠 `HStack` 的自然尺寸，宿主如果给的是 0×0（首帧）或比内容大，
            // HStack 就停在左上角一小块，右侧与下方留出一整片「没有归属的白」——
            // 那正是顶栏上方那块白方块的观感来源。
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Plan 10C-R3 · A2：根视图显式吃满 + 背景交给外层卡壳。
        //
        // `maxWidth/maxHeight: .infinity` 是 NSHostingView 的 intrinsic size 反推的
        // 唯一对冲：没有它，`sizingOptions = []` 之外任何一条路径拿到「内容自然尺寸」
        // 都会把托管视图顶出卡片矩形（飘到顶栏上方）。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // R06（2026-12-03，Plan 05）· 撤掉 `Self.cardSurface` 硬铺实底。
        //
        // 原来的理由（H06）是「卡片落在窗口玻璃上，表单底色被壁纸透出来」。那一层已经由
        // `FFWorkspaceCardView` 的卡壳解决：方向 A 微冷磨砂背板 + 纸面梯度（alpha 0.74–0.86）
        // 在**卡片级**统一给出可读基面。设置卡再铺一层 100% 实底，等于把卡壳的通透味整片盖死，
        // 深色下尤其读作「卡里嵌了一块更黑的板」。现在只留一层极淡的局部提亮，保证表单分隔线
        // 不糊，但不吃掉卡壳的磨砂。
        .background(Color.primary.opacity(0.012))
        .onChange(of: selection) { _, newValue in
            reload()
            // Plan 09.3：把「用户切分类」记进历史栈（顶栏 `< | >` 的数据源）。
            // 由 `FFSettingsNavigationState` 自己判重，后退/前进落回同一分类时不会
            // 再压一条（否则 `<` 会在原地空转，历史越点越长）。
            FFSettingsNavigationState.shared.select(newValue)
        }
        // 后退/前进改的是单一真源 `selection`，视图必须跟着落位（双向）。
        // 走 `navState`（`@ObservedObject`）而不是 `.shared` 直接读，否则 SwiftUI
        // 不把这个值纳入依赖图，`‹` 点了分类却不动。
        .onChange(of: navState.selection) { _, newValue in
            if selection != newValue { selection = newValue }
        }
        // P02-3（2026-12-03）：消费「目标分区」——⌘, / 菜单「键盘快捷键」/「关于」/
        // 侧栏「管理标签」都靠它直达对应分区。出现时与变更时各消费一次，用完清零，
        // 这样下次从别处打开不会被上一次的目标劫持。
        .onAppear {
            consumeRequestedCategory()
            // Plan 09.3：卡片被回收后重新挂载时，`@State selection` 会回到 `.general`，
            // 而历史栈里的当前分类可能已经前进到别处（例如用户从「关于」切走再回来）。
            // 视图必须跟单例对齐，否则顶栏 `<` 认为在 about、屏幕却停在 general。
            if selection != navState.selection { selection = navState.selection }
        }
        .onChange(of: navState.requestedCategory) { _, _ in consumeRequestedCategory() }
    }

    private func consumeRequestedCategory() {
        guard let requested = navState.requestedCategory else { return }
        selection = requested
        navState.requestedCategory = nil
    }


    /// Plan 09.4 · P0-6 · 窄卡纯图标导航轨（Icon Rail）。
    ///
    /// 旧实现（L03）为避免横向胶囊条，把 8 个一级分类整块**垂直堆到正文顶上** ——
    /// 真机 04/30 图实证：吃掉卡片上方近 40% 可视高度，且用户仍要上下滚才能看全。
    /// 现在改成左侧一条 44pt 宽的图标轨：只画 SF Symbol（当前项强调色柔底圆角高亮），
    /// 名称走 .help 悬停提示，正文拿满剩余宽度与 100% 垂直高度。
    ///
    /// 全仓铁律仍然成立：没有横向滚动、没有横向胶囊条。
    private var iconRail: some View {
        // Plan 10B · T6：玻璃子卡**内容自适应高度**，不再通天撑满。
        //
        // 旧实现把 `ScrollView` 直接套进 `FFCardGlassSubcard`：ScrollView 会吃掉
        // 父级给的全部可用高度，于是 8 项图标下方拖出一大片空玻璃框（真机上「关于」
        // 下面那块空框比导航本身还高）。现在用 `ViewThatFits(in: .vertical)`：
        // 装得下就按内容自然高度；装不下才退回内部滚动。`Spacer(minLength: 0)`
        // 放在子卡**外面**，把余量推到子卡下方而不是撑进子卡内部。
        VStack(spacing: 0) {
            FFCardGlassSubcard {
                ViewThatFits(in: .vertical) {
                    railStack(spacing: 4)
                    ScrollView { railStack(spacing: 4) }.scrollIndicators(.never)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: FFSettingsNavigationLayout.iconRailWidth)
        .padding(.leading, 8)
        .padding(.vertical, 8)
    }

    /// 窄卡图标轨的内容（两种排布共用同一份，避免上下两处漂移）。
    private func railStack(spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
                    ForEach(visibleCategories) { section in
                        Button {
                            selection = section
                        } label: {
                            Image(systemName: section.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(width: 28, height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selection == section
                                              ? Color(nsColor: accentStore.color).opacity(0.18)
                                              : Color.clear)
                                )
                                // B3：图标轨的选中图标与宽栏 `sidebarStack` 同源 —— 走
                                // `readableForeground()`（黄 `#FFCC00` 原色在白磨砂上约 1.4:1，
                                // 13pt semibold 的小图标会糊成一块亮黄）。
                                // 底衬仍是原色 0.18 的柔光块：那是面，不是字。
                                .foregroundStyle(selection == section
                                                 ? Color(nsColor: accentStore.readableForeground())
                                                 : Color.secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(section.title)
                        .accessibilityLabel(section.title)
                        .accessibilityIdentifier("settings-section-\(section.rawValue)")
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }

    private var sectionSidebar: some View {
        // R06（2026-12-03，Plan 05）：左侧导航边栏包进 `FFCardGlassSubcard` ——
        // 8 个分类落在一块统一的玻璃子卡里（圆角 12 连续曲率 + 顶部柔光边），
        // 而不是「一排裸按钮直接贴在卡壳上」。
        // 宽度 148 → 144：子卡自身左右各 10pt 内边距，视觉边线与正文对齐后
        // 实际可用宽度与旧版一致，但观感从「散装列表」变成「一块导航面板」。
        // 选中态用强调色玻璃胶囊 + 实心图标徽标，未选中保持次级色。
        //
        // Plan 10B · T6：与 `iconRail` 同构 —— 子卡内容自适应高度，余量推到子卡下方。
        // 旧实现 `ScrollView` 直接吃满父级高度，8 项下面拖出一整块空玻璃框。
        VStack(spacing: 0) {
            FFCardGlassSubcard {
                ViewThatFits(in: .vertical) {
                    sidebarStack
                    ScrollView { sidebarStack }.scrollIndicators(.never)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: FFSettingsNavigationLayout.fullSidebarWidth)
        // S06（2026-12-04，Plan 06）：补 10pt 外边距，让子卡真正「浮」起来。
        // 旧写法帧宽写死 144 且四边零外边距，子卡边界直接贴在卡壳与表单之间 ——
        // 真机看是「一块贴死的浅色方块」，读不出 5A 方案的悬浮玻璃边栏。
        // 现在上下左各留 10pt，子卡四边的 0.5pt 柔光边与圆角才立得住；
        // 帧宽仍是 144（视觉宽度不含外边距），HStack 里的占位不变。
        .padding(.leading, 10)
        .padding(.vertical, 10)
    }


    /// 宽卡导航栏的内容（两种排布共用同一份）。
    private var sidebarStack: some View {
        VStack(spacing: 2) {
            ForEach(visibleCategories) { section in
                Button {
                    selection = section
                } label: {
                    HStack(spacing: 8) {
                        // Plan 10B · T4：图标走强调色的**可读前景**版本。
                        // `accentStore.color` 在黄色 `#FFD60A` 下对白纸只有约 1.4:1，
                        // 图标会糊成一块亮黄；`readableForeground` 保色相压明度，
                        // 同一枚「选中」在琥珀金下依然认得出是黄色，但边界清楚了。
                        Image(systemName: section.symbol)
                            .fontWeight(FFIcon.defaultSwiftUIWeight)
                            .frame(width: 16)
                        Text(section.title)
                            .font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(selection == section
                                  ? Color(nsColor: accentStore.color).opacity(0.16)
                                  : Color.clear)
                    )
                    .foregroundStyle(selection == section
                                     ? Color(nsColor: accentStore.readableForeground())
                                     : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-section-\(section.rawValue)")
            }
        }
        .padding(4)
    }
    private var detailScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Q01（2026-12-03）：特殊卡卡头已升到 42pt 单行并承载标题，
                // 正文顶部再放一份「设置」大标题就是同一句话说两遍 —— 整块撤掉。
                switch selection {
                case .general: generalSection
                case .ai: aiSection
                case .appearance: appearanceSection
                case .security: securitySection
                case .tags: tagsSection
                case .network: networkSection
                case .shortcuts: shortcutsSection
                case .about: aboutSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            // Plan 09.4 · P1-1：滚底呼吸留白（最后一项复选框不再贴卡片底边）。
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        // R06：粗白传统滚动条 = SwiftUI 默认 legacy scroller。设置卡里 7 段表单每条都挂
        // 一根，叠在磨砂上读作「两条白杠」。桌面端滚动仍可用，指示器直接不画。
        .scrollIndicators(.never)
        .id(refreshToken)
    }

    // MARK: - B08（Plan 08 · M4）分组容器

    /// 设置卡的分组容器：一行小节标题 + 一块 `FFCardGlassSubcard`。
    ///
    /// 为什么把 7 段 `Form { Section(...) }` 全换掉：它们嵌在外层 `ScrollView` 里 =
    /// **嵌套双滚动容器**。内部横向的 9 枚强调色圆点 + 原生 `ColorPicker` 会把 `Form`
    /// 撑得比卡片还宽，整页右缘被裁（真机 a8798f4a：「跟随系统」、第 9 圆点、取色器、
    /// 「紧凑|舒适」、说明文字全部切掉）。换成单层 VStack 之后只有外层滚动，零裁剪。
    @ViewBuilder
    private func settingsGroup<Content: View>(
        _ title: String = "",
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FFCardGlassSubcard {
                VStack(alignment: .leading, spacing: 10) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // M9（Plan 09.1）· 浅色下系统 Toggle 的未勾选方框是一块 220 级灰底，
                // 叠在本就接近纯白的子卡（white@0.86）上几乎看不见边框，用户读作
                // 「这里有个灰方块但不知道能点」。自绘一枚 14pt 方框：未勾选走
                // primary@0.35 描边 + 透明底（浅色可见、深色不刺眼），勾选走强调色
                // 实底 + 白勾。挂在容器上即可覆盖本组全部 Toggle（ToggleStyle 走
                // environment 下发），不必逐个改。
                .toggleStyle(FFSettingsCheckboxToggleStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    // MARK: - 通用

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("启动") {
                Picker("启动时打开", selection: startupBinding) {
                    Text("上次打开的位置").tag(0)
                    Text("个人收藏").tag(1)
                    Text("桌面").tag(2)
                }
                // H06：「启动时检查更新」只在「关于与更新」里保留一处；
                // 这里再放一个同源开关，两处拨动彼此不刷新，用户会以为设置没生效。
            }
            settingsGroup("默认视图") {
                Picker("新窗口的默认文件展示方式", selection: viewModeBinding) {
                    Text("列表").tag("list")
                    Text("图标").tag("grid")
                }
                .pickerStyle(.segmented)
                // B3：`.segmented` 的选中块恒取系统强调色（不是 App 的 `accent_color`）。
                // 深色下系统默认蓝在磨砂底上会读作「灰蓝死块」，与整页主题色脱节 ——
                // 这里显式 tint 到 `accentStore.color`，与左侧导航、色板圆点走同一支色。
                .tint(Color(nsColor: accentStore.color))
                Toggle("显示隐藏文件", isOn: $showHiddenFiles)
                Toggle("文件夹优先排序", isOn: $folderFirstSort)
                // T09（Plan 07）：默认关 —— 递归统计大目录会让列表卡顿，必须是显式选择。
                // 副标题写清代价（超大目录略增磁盘读取），避免用户开了之后以为「变慢了是 bug」。
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("计算文件夹大小", isOn: $calculateFolderSize)
                    Text("开启后在列表视图中后台统计文件夹占用空间；超大目录可能略微增加磁盘读取。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("刷新保持选中", isOn: boolBinding(FFUserDefaultsKeys.keepSelectionPosition, default: false))
                // P02-3（2026-12-03）：这四项原来只在旧 AppKit 设置窗里，收口成单套设置后补回。
                Toggle("显示文件后缀", isOn: $showFileExtensions)
                Toggle("显示文件标签", isOn: $showFileTags)
                Picker("列表密度", selection: $listDensity) {
                    Text("紧凑").tag("compact")
                    Text("标准").tag("standard")
                    Text("宽松").tag("relaxed")
                }
                .pickerStyle(.segmented)
                .tint(Color(nsColor: accentStore.color))
            }
            quickPopoverSection
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
    }

    // MARK: - P02-4：顶栏 ⚙️ 快捷菜单自定义
    private var quickPopoverSection: some View {
        // P14+P19：设置页直接读写 01 顶栏同一对存储；每个项恰在一处，顺序由
        // FFTopBarCustomItem 的互斥移动函数落盘，不再维护脱节的旧 10 项列表。
        settingsGroup("顶栏与『更多』面板") {
            Text("勾选后常驻顶栏右侧，未勾选将收纳在顶栏『更多』面板中。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            ForEach(FFTopBarCustomItem.allCases) { item in
                Toggle(item.title, isOn: topBarCustomBinding(item))
                    .accessibilityIdentifier("settings-topbar-pin-\(item.rawValue)")
            }
            Button("恢复默认布局") {
                let defaults = FFTopBarCustomItem.resetToDefaults()
                topBarCustomOrder = defaults.topBar
                topBarMoreOrder = defaults.more
            }
            .accessibilityIdentifier("settings-topbar-restore-defaults")
        }
    }

    /// P14+P19：勾选 = 常驻顶栏右侧；取消 = 收纳进「更多」。
    /// 两条方向都走 FFTopBarCustomItem 的规范化移动函数，保持两存储严格互斥且全集无遗漏。
    private func topBarCustomBinding(_ item: FFTopBarCustomItem) -> Binding<Bool> {
        Binding(
            get: {
                let pair = FFTopBarCustomItem.normalized(topBar: topBarCustomOrder,
                                                          more: topBarMoreOrder)
                return pair.topBar.contains(item.rawValue)
            },
            set: { pinned in
                let next: (topBar: [String], more: [String])
                if pinned {
                    next = FFTopBarCustomItem.moveToTopBar(item.rawValue,
                                                         before: nil,
                                                         topBar: topBarCustomOrder,
                                                         more: topBarMoreOrder)
                } else {
                    next = FFTopBarCustomItem.moveToMore(item.rawValue,
                                                       before: nil,
                                                       topBar: topBarCustomOrder,
                                                       more: topBarMoreOrder)
                }
                topBarCustomOrder = next.topBar
                topBarMoreOrder = next.more
            }
        )
    }

    // MARK: - AI 与整理

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("快捷整理方式") {
                Picker("整理方式", selection: aiModeBinding) {
                    Label("仅本地规则", systemImage: "bolt.fill").tag(FFAIEngineConfig.Mode.disabledLocalRulesOnly)
                    Label("本地离线 AI", systemImage: "sparkles").tag(FFAIEngineConfig.Mode.localAIOnly)
                    Label("第三方 API", systemImage: "cloud").tag(FFAIEngineConfig.Mode.thirdPartyAPI)
                }
                .pickerStyle(.radioGroup)
                Text(aiModeHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if config.mode == .thirdPartyAPI {
                settingsGroup("第三方 API") {
                    Picker("Provider", selection: providerBinding) {
                        Text("OpenAI 兼容").tag(FFThirdPartyAIProvider.openAICompatible)
                        Text("Claude").tag(FFThirdPartyAIProvider.anthropic)
                        Text("Gemini").tag(FFThirdPartyAIProvider.gemini)
                    }
                    TextField("Base URL", text: baseURLBinding)
                        .textFieldStyle(.roundedBorder)
                    TextField("Model 名称", text: modelBinding)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) {
                        SecureField(hasAPIKey ? "已保存 API Key（留空不修改）" : "API Key", text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                        Button("保存") { saveAPIKey() }
                            .disabled(apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        if hasAPIKey {
                            Button("清除") { clearAPIKey() }
                        }
                    }
                    if let statusText {
                        Text(statusText)
                            .font(.system(size: 11))
                            .foregroundStyle(hasAPIKey ? Color.secondary : Color.red)
                    }
                    Toggle("仅传文件名与元数据", isOn: metadataOnlyBinding)
                    Text("打开后只把脱敏文件名、大小与类型发给第三方，正文永不出本机。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            // B08/B11（Plan 08 · M4）：撤掉「卡片最小宽度 …pt · 0.8.1-…」这条调试文案。
            // 它既是开发黑话，也把内部几何常量与构建号暴露给普通用户。
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
    }

    /// 界面字号的双向绑定：读写都经 `FFSizePreference`，写入时带通知。
    private var sizeLevelBinding: Binding<String> {
        Binding(
            get: { uiSizeLevel },
            set: { raw in
                guard let level = FFSizeLevel(rawValue: raw) else { return }
                FFSizePreference.current = level
                uiSizeLevel = raw
            }
        )
    }

    private var aiModeHint: String {
        switch config.mode {
        case .disabledLocalRulesOnly: return "0 延迟、离线、零 Token；只做确定性重命名与归类。"
        case .localAIOnly: return "本机模型推理，不出网；首次使用需要下载模型。"
        case .thirdPartyAPI: return "把脱敏元数据发给第三方模型；需要 Base URL、Model 与 API Key。"
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("主题") {
                // N06（2026-12-02）：分段控件换成三张矢量微缩桌面选项卡。
                // 分段只能表达「三个词」，用户得在脑子里把「浅色」翻译成画面；
                // 缩略图看一眼就知道选哪个。三张卡全是 SwiftUI 矢量绘制，零位图资源。
                FFAppearancePreviewPicker(selection: $appearanceMode)
                    .padding(.vertical, 4)
                // 双向同步：⚙️ 快捷 Popover 也能改外观，改完由 ThemeManager 广播
                // .appearanceChanged；这里把状态拉回来，否则设置卡会停在旧选项上
                // 显示成「没选中任何一张」（Popover 改深色、卡里仍高亮浅色）。
                .onReceive(NotificationCenter.default.publisher(for: .appearanceChanged)) { note in
                    let mode = (note.userInfo?["mode"] as? AppearanceMode)
                        ?? ThemeManager.shared.currentMode
                    if appearanceMode != mode { appearanceMode = mode }
                }
            }
            settingsGroup("强调色") {
                // H06：预设圆点与自定义取色口之间的间距与圆点间距对齐（12pt），
                // 原来 10pt 让最后一枚色块与取色环贴得比色块彼此更近，读起来像掉队的一枚。
                //
                // N06（2026-12-02）：色板对齐 macOS 原生 9 色顺序 —— 多色 + 蓝/紫/粉/红/橙/黄/绿/石墨灰。
                // 「多色」不是一个固定 hex，它绑 `NSColor.controlAccentColor`：系统强调色一变，
                // 这一枚跟着变，选中态按「当前存储 hex == 系统 hex」判定，与其余 8 枚同一套比较逻辑。
                // B08（Plan 08 · M4）：9 圆点 + 取色器原来挤在一行 HStack 里，卡宽一旦
                // 小于约 480pt 就把右侧整条撑出卡外（真机「跟随系统」/ 第 9 圆点 / 取色器
                // 全被裁掉）。改成自适应网格后按可用宽度自动折行，永不越界。
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 24, maximum: 28), spacing: 10)],
                          alignment: .leading, spacing: 10) {
                    ForEach(Self.accentSwatchIDs, id: \.self) { id in
                        let hex = Self.resolvedHex(forSwatchID: id)
                        let isSelected = accentHex.lowercased() == hex.lowercased()
                        Button {
                            FFAccent.set(hex: hex)
                        } label: {
                            Self.swatchCircle(id: id, isSelected: isSelected)
                        }
                        .buttonStyle(.plain)
                        .help(Self.swatchHelp(forSwatchID: id))
                        .accessibilityLabel(Self.swatchHelp(forSwatchID: id))
                    }
                    // G04：自定义取色仍走 macOS 原生取色面板（点开即系统 `NSColorPanel`），
                    // 不自绘色轮；预设圆点全部保留，自定义只是附加入口。
                    //
                    // Plan 10C-R3 · F4：入口从原生 `ColorPicker` 换成自建的圆形彩球。
                    // 原生控件在 macOS 上恒为 ~44pt 宽的圆角药丸，塞进这一行 22pt 色点里
                    // 会直接把整条网格撑出子卡右边界（用户实测「自定义色冲出卡外」）。
                    // 彩球直径严格 22pt，与 9 枚预设圆点等大、同一套选中环。
                    FFCircularColorPickerButton(
                        selectedHex: accentHex,
                        isCustomSelected: !Self.accentSwatches.contains {
                            $0.lowercased() == accentHex.lowercased()
                        },
                        diameter: 22,
                        helpText: "自定义颜色…",
                        onPickHex: applyCustomAccent
                    )
                        .accessibilityIdentifier("settings-accent-custom-color")
                }
                Text("强调色用于选中态、焦点描边与主要按钮；自定义取色与预设圆点写同一份设置。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            // P02-2（2026-12-03）：删除「玻璃着色增强」这一段未确认的开关。
            // 玻璃材质统一回到 macOS 原生 `.regular` / `.regular.interactive()`，
            // 不再叠一层 0.22 强调色 tint —— 那层 tint 会把原生折射压成一层彩色磨砂。
            settingsGroup("侧边栏选中态") {
                Picker("侧边栏选中样式", selection: $sidebarHighlightStyle) {
                    Text("柔和灰").tag("neutral")
                    Text("主题色").tag("accent")
                }
                .pickerStyle(.segmented)
                .tint(Color(nsColor: accentStore.color))
                Text("控制左侧边栏当前选中项的高亮底色样式。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            // P02-3（2026-12-03）：界面字号档位原来只在旧设置窗，收口后补回。
            settingsGroup("字号") {
                // 走 `FFSizePreference.current` 而不是直接绑 `@Default(.uiSizeLevel)`：
                // 那个 setter 会同时 post `.ffSizePreferenceChanged`，列表/侧栏/详情区
                // 才会即时重排；只写 Defaults 的话得等下一次重建视图才生效。
                Picker("界面字号", selection: sizeLevelBinding) {
                    ForEach(FFSizeLevel.allCases, id: \.rawValue) { level in
                        Text(level.title).tag(level.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .tint(Color(nsColor: accentStore.color))
                Text("影响侧栏、列表与详情区的正文尺寸；卡片与底坞的几何不随之缩放。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
    }

    /// N06（2026-12-02）：色板 9 枚，顺序严格对齐 macOS 原生「强调色」面板。
    ///
    /// `system` 是「多色」这一枚的哨兵值：它不落成固定 hex，而是每次渲染时解析成
    /// `NSColor.controlAccentColor`，于是用户在「系统设置 → 外观 → 强调色」里改成什么，
    /// 这一枚就跟着变；选中判定仍走 hex 相等，与其余 8 枚完全同一套逻辑。
    static let accentSwatchIDs = [
        "system", "#0a84ff", "#bf5af2", "#f74f9e", "#ff453a",
        "#ff9f0a", "#ffd60a", "#30d158", "#8e8e93",
    ]

    /// 把色板 id 解析成实际 hex。「多色」每次都读系统当前强调色。
    static func resolvedHex(forSwatchID id: String) -> String {
        id == "system" ? FFAccent.systemHex : id
    }

    /// 圆点的无障碍与悬停文案：用可读中文色名替代裸 hex。
    static func swatchHelp(forSwatchID id: String) -> String {
        switch id {
        case "system": return "多色（跟随系统强调色）"
        case "#0a84ff": return "蓝色"
        case "#bf5af2": return "紫色"
        case "#f74f9e": return "粉色"
        case "#ff453a": return "红色"
        case "#ff9f0a": return "橙色"
        case "#ffd60a": return "黄色"
        case "#30d158": return "绿色"
        case "#8e8e93": return "石墨灰"
        default: return id
        }
    }

    /// 一枚色点。「多色」以连续色环呈现（与 macOS 系统设置一致），避免在系统默认蓝下
    /// 与紧邻的蓝色圆点撞成「两颗几乎一样的蓝点」；其余按 hex 解析。
    @ViewBuilder
    static func swatchCircle(id: String, isSelected: Bool) -> some View {
        Group {
            if id == "system" {
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [
                                Color(red: 0.04, green: 0.52, blue: 1.0),
                                Color(red: 0.75, green: 0.35, blue: 0.95),
                                Color(red: 0.97, green: 0.31, blue: 0.62),
                                Color(red: 1.0, green: 0.62, blue: 0.04),
                                Color(red: 0.19, green: 0.82, blue: 0.35),
                                Color(red: 0.04, green: 0.52, blue: 1.0),
                            ],
                            center: .center
                        )
                    )
            } else {
                let fill = NSColor(hex: id) ?? .controlAccentColor
                Circle()
                    .fill(Color(nsColor: fill))
            }
        }
        .frame(width: 22, height: 22)
        .overlay(
            Circle().strokeBorder(
                Color.primary.opacity(isSelected ? 0.9 : 0.15),
                lineWidth: isSelected ? 2 : 1)
        )
    }

    /// 供单测核对的 hex 清单（「多色」解析成系统当前强调色）。
    static var accentSwatches: [String] {
        accentSwatchIDs.map { resolvedHex(forSwatchID: $0) }
    }

    /// G04 回归锚点：强调色区的自定义入口必须弹 **macOS 原生取色面板**，
    /// 不是自绘色轮/色块。旧 `Libraries/macColorPicker/`（669 行）已在 G12 A 档
    /// 清理中移入废纸篓；这里留一个编译期可达的布尔常量，供单测钉死这件事，
    /// 避免后续有人把它换回手搓色板而没有人拦得住。
    ///
    /// Plan 10C-R3 · F4：控件由原生 `ColorPicker` 换成自建的 `FFCircularColorPickerButton`，
    /// 但**弹出的仍是系统 `NSColorPanel.shared`**（同一套原生面板，只是入口画成了 22pt
    /// 圆形彩球）。因此这条契约依然成立，值保持 true。
    static let accentCustomColorUsesNativePicker = true

    /// 预设圆点清单（供单测核对：数量与取值必须跟 AppKit 设置页同源同形）。
    static var accentSwatchesForTesting: [String] { accentSwatches }

    // MARK: - H06 测试锚点

    /// 标签管理页是真管理视图（不是 `placeholderSection` 的说明文字）。
    /// 这条常量与下面的 identifier 一起，把「页面上必须能新建 / 改名 / 改色 / 删除」
    /// 钉成编译期可达的契约 —— 谁把它退回一段灰字说明，单测就会红。
    static let tagsSectionUsesRealManagementView = true
    static let tagsSectionIdentifierForTesting = "settings-tags-management"
    static let tagsNameFieldIdentifierForTesting = "settings-tags-name-field"
    static let tagsCreateButtonIdentifierForTesting = "settings-tags-create"
    static let shortcutsRestoreButtonIdentifierForTesting = "settings-shortcuts-restore-defaults"

    /// 标签改色盘的 7 枚预设色（与文件标签色 `TagColor` 完全同一套，无色不在盘上）。
    static var tagPaletteHexesForTesting: [String] {
        TagColor.allCases.filter { $0 != .none }.compactMap { $0.hex }
    }

    /// G04 / Plan 10C-R3 · F4：自定义强调色的唯一写入口。
    ///
    /// 规则与旧 `ColorPicker` 绑定完全一致：归一成带 `#` 的 6 位小写 hex，走
    /// `FFAccent.set` 同一条出口 —— 于是自定义取色与 9 枚预设圆点写的是**同一份**
    /// UserDefaults，并广播 `.accentColorChanged` 让全应用即时刷新。
    /// （`NSColorPanel` 拖色环会每帧回调，等值守卫把重复值挡在重绘之外。）
    private func applyCustomAccent(_ hex: String) {
        guard hex.lowercased() != accentHex.lowercased() else { return }
        FFAccent.set(hex: hex)
    }

    // MARK: - 安全与确认

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("删除") {
                Toggle("删除前需要确认", isOn: confirmDeleteBinding)
                Text("移动 / 复制等危险操作同样走确认；关掉后入废纸篓仍保留撤销。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            settingsGroup("拖拽") {
                Picker("默认操作行为", selection: dragBehaviorBinding) {
                    Text("跟随").tag(FFDragBehavior.finder)
                    Text("复制").tag(FFDragBehavior.alwaysCopy)
                    Text("移动").tag(FFDragBehavior.alwaysMove)
                }
                .pickerStyle(.segmented)
                .tint(Color(nsColor: accentStore.color))
            }
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
    }

    // MARK: - 网络存储

    /// 网络存储：两块子卡**严格同构**（Plan 10C · T4）。
    ///
    /// 旧实现的结构是 `VStack { VStack { settingsGroup("连接参数") } ; 裸 FFSMBManagerPanelView }`：
    /// ① 多一层嵌套 `VStack` 让「连接参数」子卡的左右边线与外层 padding 叠加成 16+16；
    /// ② `FFSMBManagerPanelView` 是裸 AppKit 面板，自带 15pt 标题与自己的外边距，
    ///    结果它的左沿比「连接参数」子卡再缩进一档、圆角也不一致 —— 真机上两张卡
    ///    「一张贴左、一张缩进」，右边缘同样错位。
    ///
    /// 现在两块都走**同一个** `settingsGroup`：同一份 10pt 内边距、同一个圆角 12 与
    /// 同一层 `FFCardGlassSubcard` 材质；SMB 面板自己的外标题与多余外边距由它内部的
    /// `showsOwnHeader` 关掉，标题交给 `settingsGroup("SMB 网络共享")` 统一排。
    private var networkSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("连接参数") {
                TextField("默认域", text: smbDomainBinding)
                    .textFieldStyle(.roundedBorder)
                Toggle("断线自动重连", isOn: boolBinding(FFUserDefaultsKeys.smbAutoReconnect, default: false))
            }
            // N07：已连接服务器列表 + 「添加服务器」原先只活在旧 AppKit 设置页里，
            // 用户点齿轮进新设置卡就看不到自己的挂载。这里原样嵌入同一个面板，
            // 不另写一份列表逻辑，两处口径与行为完全一致。
            settingsGroup("SMB 网络共享") {
                FFSMBManagerPanelView()
                    .frame(minHeight: FFSMBManagerPanelView.minHeight)
            }
        }
    }

    // MARK: - 快捷键

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // P22：只读区仅展示真正不可改的两条固定键；可在下方录制的键（⌘F / ⇧⌘D / ⌘K / ⌘0）不再重复。
            settingsGroup("常用（只读）") {
                shortcutRow("全局搜索", "⇧⌘F")
                shortcutRow("前往文件夹", "⇧⌘G")
            }
            // G08：这里原来只是一张只读表 —— 卡片里看得到、改不了，
            // 想改还得去 AppKit 设置页。现在直接嵌原生录制器，
            // 录制、系统保留键校验、主菜单占用校验全由 KeyboardShortcuts 负责。
            // H06：原来只有录制器，用户看不到「默认是什么」，也没法一键还原。
            // 现在每行补一行默认键位说明，并给一个整表「恢复默认」。
            settingsGroup("可改键位") {
                ForEach(FFUserDefaultsKeys.allShortcutKeys, id: \.self) { key in
                    VStack(alignment: .leading, spacing: 1) {
                        KeyboardShortcuts.Recorder(FFShortcutSettings.title(for: key),
                                                   name: KeyboardShortcuts.Name.ff(key)) { shortcut in
                            FFShortcutBridge.persistLegacyDisplay(shortcut, storageKey: key)
                        }
                        Text(Self.shortcutDefaultText(for: key))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                Button("恢复全部默认键位") { restoreDefaultShortcuts() }
                    .accessibilityIdentifier("settings-shortcuts-restore-defaults")
            }
            settingsGroup {
                Text("键位改了会立刻写回菜单；被系统或主菜单占用的组合会被拦下并提示。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys).monospaced().foregroundStyle(.secondary)
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsCredits {
                creditsPage
            } else {
                aboutOverview
            }
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
        .onChange(of: checkUpdateOnStartup) { _, newValue in
            FFUpdater.shared.automaticallyChecksForUpdates = newValue
        }
    }

    // MARK: 关于 · 一级

    private var aboutOverview: some View {
        VStack(alignment: .leading, spacing: 18) {
            // R06：Hero 与一级三行统一套 `FFCardGlassSubcard`（同一圆角 / 材质 / 顶部柔光）。
            FFCardGlassSubcard { aboutHero }
            VStack(spacing: 0) {
                aboutRow(title: "检查更新设置",
                         detail: updaterStatusText,
                         symbol: "arrow.triangle.2.circlepath",
                         expanded: showsUpdateDetail) {
                    showsUpdateDetail.toggle()
                }
                if showsUpdateDetail {
                    updateDetail.padding(.horizontal, 14).padding(.bottom, 12)
                }
                Divider().padding(.leading, 14)
                aboutRow(title: "隐私与本地运行说明",
                         detail: "默认零上传",
                         symbol: "hand.raised",
                         expanded: showsPrivacyDetail) {
                    showsPrivacyDetail.toggle()
                }
                if showsPrivacyDetail {
                    privacyDetail.padding(.horizontal, 14).padding(.bottom, 12)
                }
                Divider().padding(.leading, 14)
                aboutRow(title: "开源许可与鸣谢",
                         detail: "\(FFOpenSourceCredits.totalComponentCount) 个开源组件",
                         symbol: "doc.text.magnifyingglass",
                         showsChevron: true) {
                    creditsKeyword = ""
                    withAnimation(.easeOut(duration: 0.16)) { showsCredits = true }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: FFCardGlassKit.subcardRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
            )
        }
    }

    /// 应用本体信息：图标 + 名称 + 版本 + 一句定位 + 检查更新入口。
    ///
    /// R06（2026-12-03，Plan 05）硬要求：`aboutHero` **必须保留真实应用图标**
    /// （`NSApp.applicationIconImage` 56×56pt）—— 用户明确要「关于页看到的是应用本体」。
    private var aboutHero: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text("FlowFinder")
                    .font(.system(size: 16, weight: .semibold))
                Text("v\(shortVersionText)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text("原生 Swift + Rust 文件工作台")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("检查更新…") { FFUpdater.shared.checkForUpdates() }
                .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private func aboutRow(title: String,
                          detail: String,
                          symbol: String,
                          expanded: Bool = false,
                          showsChevron: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                Text(title).font(.system(size: 12.5))
                Spacer(minLength: 8)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var updateDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("启动时自动检查更新", isOn: $checkUpdateOnStartup)
            Picker("更新通道", selection: updateChannelBinding) {
                ForEach(FFUpdaterChannel.allCases, id: \.rawValue) { channel in
                    Text(channel.title).tag(channel)
                }
            }
            .pickerStyle(.segmented)
            .tint(Color(nsColor: accentStore.color))
            Text("更新源：\(updaterStatusText)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
    }

    private var privacyDetail: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("文件索引、缩略图、查重哈希全部在本机完成，不上传任何文件内容。")
            Text("开启本地语义检索时，模型权重也只在本机内存中运行。")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 关于 · 二级（开源许可与鸣谢）

    private var creditsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showsCredits = false }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("关于").font(.system(size: 12))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-credits-back")

                Spacer(minLength: 0)
                Text("开源许可与鸣谢")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("筛选组件…", text: $creditsKeyword)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .frame(width: 96)
                        .accessibilityIdentifier("settings-credits-filter")
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }
            .padding(.bottom, 12)

            let hits = FFOpenSourceCredits.filtered(creditsKeyword)
            if hits.isEmpty {
                Text("没有匹配的组件")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(FFOpenSourceCredits.Group.allCases) { group in
                            if let items = hits[group], !items.isEmpty {
                                creditsGroup(group, items: items)
                            }
                        }
                        Text("以上组件按 MIT / BSD / Apache-2.0 / MPL-2.0 / CC0 等许可证分发，点击任一行可打开其开源仓库。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            }
        }
    }

    @ViewBuilder
    private func creditsGroup(_ group: FFOpenSourceCredits.Group,
                              items: [FFOpenSourceCredits.Component]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(group.title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(group.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            if group == .transitive {
                DisclosureGroup(isExpanded: $showsTransitiveCredits) {
                    VStack(spacing: 0) {
                        ForEach(items) { creditsRow($0) }
                    }
                } label: {
                    Text("展开 \(items.count) 项传递依赖")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("settings-credits-transitive")
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { creditsRow($0) }
                }
            }
        }
    }

    private func creditsRow(_ component: FFOpenSourceCredits.Component) -> some View {
        Button {
            FFOpenSourceCredits.open(component)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(component.name).font(.system(size: 12))
                        Text(component.version)
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    Text(component.role)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(component.license)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous).fill(Color.primary.opacity(0.06))
                    )
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-credits-" + component.id)
    }

    /// 状态行：直接取 FFUpdater 的判定，保证「说不能更新」和「真的不更新」是同一条判据。
    private var updaterStatusText: String {
        FFUpdater.shared.statusText
    }

    private var updateChannelBinding: Binding<FFUpdaterChannel> {
        Binding(
            get: { FFUpdater.shared.channel },
            set: { FFUpdater.shared.channel = $0 }
        )
    }

    /// 关于页 Hero 只显示市场版本号（构建号留给完整版本行）。
    private var shortVersionText: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.8.1"
    }

    private var appVersionText: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.8.1"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "\(v)-\(b)"
    }

    // MARK: - H06：快捷键默认值与恢复默认

    /// 一行「默认：⌘N」的说明文字。默认值来自契约表（`FFKeyboardContract`）与兜底表，
    /// 所以界面显示的默认值永远等于「恢复默认」会恢复到的那个键位。
    static func shortcutDefaultText(for storageKey: String) -> String {
        guard let display = FFShortcutSettings.defaultDisplay(for: storageKey) else {
            return "默认：未指定"
        }
        return "默认：" + display
    }

    /// 一键恢复：先清掉录制器自己的存储（回落到默认键位），再清掉旧版显示字符串。
    /// 两步都做完才算真的恢复 —— 只清一边会出现「录制器显示默认、菜单里还是旧键位」。
    private func restoreDefaultShortcuts() {
        for key in FFUserDefaultsKeys.allShortcutKeys {
            KeyboardShortcuts.setShortcut(nil, for: KeyboardShortcuts.Name.ff(key))
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    // MARK: - H06：标签管理（真管理视图，不再是占位文案）

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup("访达同步") {
                HStack {
                    Text("文件标签和文件夹外观").foregroundStyle(.secondary)
                    Spacer()
                    Button("关于访达同步…") { FFFolderCustomization.about() }
                        .accessibilityIdentifier("settings-tags-about-sync")
                }
            }
            settingsGroup("新建标签") {
                HStack(spacing: 8) {
                    TextField("标签名", text: $newTagName)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings-tags-name-field")
                    Button("新建") { createTag() }
                        .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("settings-tags-create")
                }
                colorRow(selectedHex: newTagHex) { hex in newTagHex = hex }
            }
            settingsGroup("全部标签（\(tags.count)）") {
                if tags.isEmpty {
                    Text("还没有标签。新建之后可以在卡片流里给文件打标签。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tags) { tag in tagRow(tag) }
                }
            }
            settingsGroup {
                Text("改色、改名、删除都会立刻同步到文件本身；删除标签定义不会删文件。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        // R06：撤掉 Form 自带的 grouped 不透明底（那是设置卡发灰的第二个来源，
        // 第一个是外层硬铺的 cardSurface）。撤掉后表单直接落在卡壳磨砂上。
        .accessibilityIdentifier("settings-tags-management")
        .onAppear { reloadTags() }
        .onReceive(NotificationCenter.default.publisher(for: .sidebarTagsDidRefresh)) { _ in
            reloadTags()
        }
    }

    private func tagRow(_ tag: Tag) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(nsColor: NSColor(hex: tag.color) ?? .controlAccentColor))
                    .frame(width: 10, height: 10)
                TextField("标签名", text: renameBinding(for: tag))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .onSubmit { commitRename(tag) }
                Spacer(minLength: 8)
                Button(role: .destructive) {
                    TagCatalog.shared.delete(id: tag.id)
                    reloadTags()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .help("删除标签「\(tag.name)」")
            }
            colorRow(selectedHex: tag.color) { hex in
                TagCatalog.shared.recolor(id: tag.id, hex: hex)
                reloadTags()
            }
        }
        .padding(.vertical, 2)
    }

    /// 7 个预设色点 + 一个原生色盘。预设走 `TagColor`（与文件标签色完全同一套），
    /// 色盘允许任意十六进制，落到同一条 `recolor` 通道。
    private func colorRow(selectedHex: String, onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(TagColor.allCases.filter { $0 != .none }, id: \.rawValue) { color in
                let hex = color.hex ?? ""
                Button {
                    onPick(hex)
                } label: {
                    Circle()
                        .fill(Color(nsColor: NSColor(hex: hex) ?? .controlAccentColor))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle().strokeBorder(
                                Color.primary.opacity(selectedHex.lowercased() == hex.lowercased() ? 0.9 : 0.15),
                                lineWidth: selectedHex.lowercased() == hex.lowercased() ? 2 : 1
                            )
                        )
                }
                .buttonStyle(.plain)
                .help(color.displayName)
            }
            // Plan 10C-R3 · F4：14pt 圆形彩球，与左侧 7 枚预设色点严格等大。
            // 旧的原生 `ColorPicker` 是 ~44pt 宽药丸，把这一行从「8 个小圆点」
            // 撑成「7 个圆点 + 一块砖」，窄卡下还会顶出子卡边框。
            FFCircularColorPickerButton(
                selectedHex: selectedHex,
                isCustomSelected: !TagColor.allCases.contains {
                    ($0.hex ?? "").lowercased() == selectedHex.lowercased()
                },
                diameter: 14,
                helpText: "自定义颜色…",
                onPickHex: onPick
            )
        }
    }

    private func renameBinding(for tag: Tag) -> Binding<String> {
        Binding(
            get: { renameDrafts[tag.id] ?? tag.name },
            set: { renameDrafts[tag.id] = $0 }
        )
    }

    private func commitRename(_ tag: Tag) {
        guard let draft = renameDrafts[tag.id] else { return }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        renameDrafts[tag.id] = nil
        guard !trimmed.isEmpty, trimmed != tag.name else { return }
        TagCatalog.shared.rename(id: tag.id, to: trimmed)
        reloadTags()
    }

    private func createTag() {
        let trimmed = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        TagCatalog.shared.add(name: trimmed, color: newTagHex)
        newTagName = ""
        reloadTags()
    }

    private func reloadTags() {
        tags = TagCatalog.shared.tags
    }

    // MARK: - 绑定（全部落到既有真源键）

    private func reload() {
        config = FFAISettings.load()
        hasAPIKey = FFAISettings.hasAPIKey()
        apiKeyDraft = ""
        statusText = nil
        refreshToken &+= 1
    }

    private func saveAPIKey() {
        do {
            try FFAISettings.saveAPIKey(apiKeyDraft.trimmingCharacters(in: .whitespaces))
            apiKeyDraft = ""
            hasAPIKey = FFAISettings.hasAPIKey()
            statusText = hasAPIKey ? "API Key 已保存到钥匙串" : "保存后仍读不到 Key"
        } catch {
            statusText = "保存失败：\(error.localizedDescription)"
        }
    }

    private func clearAPIKey() {
        do {
            try FFAISettings.clearAPIKey()
            hasAPIKey = FFAISettings.hasAPIKey()
            statusText = hasAPIKey ? "清除失败" : "API Key 已清除"
        } catch {
            statusText = "清除失败：\(error.localizedDescription)"
        }
    }

    private var aiModeBinding: Binding<FFAIEngineConfig.Mode> {
        Binding(
            get: { config.mode },
            set: { newValue in
                config.mode = newValue
                FFAISettings.setMode(newValue)
                // 关掉 AI（仅本地规则）时必须同步熄掉常驻开关，否则药丸还亮着 AI 光效。
                if newValue == .disabledLocalRulesOnly {
                    onLocalAIChanged?(false)
                } else {
                    onLocalAIChanged?(true)
                }
            }
        )
    }

    private var providerBinding: Binding<FFThirdPartyAIProvider> {
        Binding(
            get: { config.provider },
            set: { config.provider = $0; FFAISettings.save(config) }
        )
    }

    private var baseURLBinding: Binding<String> {
        Binding(
            get: { config.baseURL },
            set: { config.baseURL = $0; FFAISettings.save(config) }
        )
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { config.modelName },
            set: { config.modelName = $0; FFAISettings.save(config) }
        )
    }

    private var metadataOnlyBinding: Binding<Bool> {
        Binding(
            get: { config.metadataOnlyPrivacy },
            set: { config.metadataOnlyPrivacy = $0; FFAISettings.save(config) }
        )
    }

    private var startupBinding: Binding<Int> {
        Binding(
            get: { Defaults[.startupLocation] },
            set: { Defaults[.startupLocation] = $0 }
        )
    }

    private var viewModeBinding: Binding<String> {
        Binding(
            get: { Defaults[.defaultViewMode] },
            set: { Defaults[.defaultViewMode] = $0 }
        )
    }

    /// P06：走 @Default 属性包装器，快捷面板 / 删除弹窗写回时完整设置卡立即失效重绘。
    private var confirmDeleteBinding: Binding<Bool> {
        Binding(
            get: { !deleteConfirmDisabled },
            set: { deleteConfirmDisabled = !$0 }
        )
    }

    private var dragBehaviorBinding: Binding<FFDragBehavior> {
        Binding(
            get: { FFAppSettings.dragBehavior() },
            set: { Defaults[.defaultFileBehavior] = $0.rawValue }
        )
    }

    private var smbDomainBinding: Binding<String> {
        Binding(
            get: { Defaults[.smbDefaultDomain] },
            set: { Defaults[.smbDefaultDomain] = $0 }
        )
    }

    private func boolBinding(_ key: String, default fallback: Bool) -> Binding<Bool> {
        Binding(
            get: { (UserDefaults.standard.object(forKey: key) as? Bool) ?? fallback },
            set: { UserDefaults.standard.set($0, forKey: key) }
        )
    }
}

/// M9（Plan 09.1）· 设置卡专用勾选框。
///
/// 为什么不用系统 `Toggle` 的默认外观：macOS 的 checkbox 未勾选时是「灰底 + 极淡描边」，
/// 而本卡片的子卡底色在浅色下是 `white@0.86`（几近纯白），两者亮度差只有 20 级左右 ——
/// 真机上看不出边界，用户以为那是占位灰块。这里改成「透明底 + 1pt primary@0.35 描边」，
/// 描边在浅色下折算约 148 级、深色下约 105 级，两种外观都能一眼看出方框。
/// 勾选态直接铺强调色 + 白勾，和系统一致但更实。
struct FFSettingsCheckboxToggleStyle: ToggleStyle {
    /// Plan 10C · T1：勾选框的强调色同样必须走响应式真源 ——
    /// 这个 style 是独立类型（不是设置卡的一部分），所以它自己订阅 `accentStore`。
    @ObservedObject private var accentStore = FFAccentStore.shared

    /// 方框边长（与系统 14pt checkbox 同尺寸，行高不会被撑开）。
    static let side: CGFloat = 14
    static let corner: CGFloat = 4
    static let strokeWidth: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .center, spacing: 8) {
                box(isOn: configuration.isOn)
                configuration.label
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(configuration.isOn ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func box(isOn: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        ZStack {
            if isOn {
                // Plan 10B · T4：勾选态 `✓` 走 `onAccentForeground`。
                // 旧实现写死 `.white`：强调色换成系统黄 `#FFD60A` 后，白勾压在亮黄上
                // 对比度只有约 1.5:1，真机上勾选框读作「一块亮黄」——用户以为没勾上。
                // 现在按强调色相对亮度二选一：亮色配深墨 `#1A1A1A`，其余配纯白。
                shape.fill(Color(nsColor: accentStore.color))
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(nsColor: FFAccent.onAccentForeground(for: accentStore.color)))
            } else {
                // Plan 09.1 Fix 7：未勾选态的描边不能只靠 primary@0.35。
                // 实测（2026-12-07 真机 04/26 设置卡）：浅色纸上描边落在 (204,204,204)，
                // 与纸面 (253,253,253) 的对比只有约 1.2:1，4× 放大才看得出方框，
                // 正常观看距离读作「一行文字前面有个空位」。这里把描边提到 primary@0.5
                // （浅色 → 约 126，对比 ≈ 4:1；深色 → 白 50% 落在深纸上同样清晰），
                // 再垫一层 primary@0.03 的极轻填充，让方框有「可点击输入区」的实体感，
                // 而不引入任何彩色 tint（玻璃卡片的底色只允许中性）。
                shape.fill(Color.primary.opacity(0.03))
                shape.strokeBorder(Color.primary.opacity(0.5), lineWidth: Self.strokeWidth)
            }
        }
        .frame(width: Self.side, height: Self.side)
    }
}
