import Foundation
import Combine

/// Q03（2026-12-03 用户裁定·特殊卡片搜索重构）：搜索接缝的五个注册点。
///
/// 为什么要有这一层：搜索卡不是「一个写死的搜索框」，它是各插件往外挂东西的地方 ——
/// 查重插件要加「仅看重复项」筛选片，标签插件要加「已打标文件」，未来的检视器分区、
/// 结果行动作、搜索模式都从这里长出来。把所有扩展口收敛到一处，插件开关才能真正做到
/// 「关掉即消失」：`FFPluginRegistry` 关掉某个内置插件时，调 `unregisterAll(pluginID:)`
/// 就能把它挂上来的筛选片、徽标、检视器分区、动作、模式一次性摘干净，不需要搜索卡知道
/// 谁是谁。
///
/// 本轮只接「文件名与内容」这一种搜索模式（`SearchBridge` 走 Rust 侧的确定性匹配），
/// AI 语义搜索按用户裁定暂停，`FFSearchMode` 只留声明位。

/// 可撤销的注册凭据。
///
/// 插件热关时必须能精确摘掉自己挂上去的东西，而不是把整张表清空 ——
/// 清空会把别的插件的入口一起误杀。
protocol FFDisposable: AnyObject {
    func dispose()
}

/// 搜索结果的统一行模型。
///
/// 注册表的匹配闭包、搜索卡的列表、检视器都吃这一个类型，避免三处各定义一份
/// 「差不多但字段名不同」的结果结构。
struct FFSearchItem: Identifiable, Equatable {
    /// 以路径作为稳定 id：同一次搜索里路径唯一，跨次刷新也能保持选中不跳。
    var id: String { path }
    let path: String
    let name: String
    let size: UInt64
    let modified: Int64
    let isDirectory: Bool

    /// 从 Rust 侧搜索结果构造（`FFSearchResult` 的字段一一对应）。
    init(path: String, name: String, size: UInt64, modified: Int64, isDirectory: Bool) {
        self.path = path
        self.name = name
        self.size = size
        self.modified = modified
        self.isDirectory = isDirectory
    }

    /// 所在目录（回车定位 / 双击打开时用）。
    var parentDirectory: String { (path as NSString).deletingLastPathComponent }

    /// 人类可读大小。目录不给大小（Rust 侧返回 0，直接省略更诚实）。
    var sizeText: String {
        guard !isDirectory else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

/// ① 筛选片：结果列表上方那一排「仅看重复项」「已打标文件」胶囊。
struct FFSearchFilterChip: Identifiable {
    let id: String
    let title: String
    let pluginID: String
    /// 命中判定。搜索卡在渲染前按激活的筛选片过滤结果集。
    let matches: (FFSearchItem) -> Bool
    /// 该筛选当前是否有数据支撑。
    ///
    /// 「仅看重复项」要先跑过一次查重、「已打标文件」要先有标签数据；没有数据时
    /// 筛选片仍然显示（用户要知道这个能力存在），但渲染为禁用态并给出原因，
    /// 绝不能点了之后把结果清空 —— 那会被读成「搜索坏了」。
    var isAvailable: () -> Bool = { true }
    /// 不可用时给用户的解释（禁用态的 tooltip）。
    var unavailableHint: String = ""
}

/// ② 结果徽标：贴在结果行名字后面的小标签（如「重复」「已打标」）。
struct FFSearchResultBadge: Identifiable {
    let id: String
    let title: String
    let pluginID: String
    let matches: (FFSearchItem) -> Bool
}

/// ③ 检视器分区：右侧 248pt 检查器里由插件追加的只读信息块。
struct FFSearchInspectorSection: Identifiable {
    let id: String
    let title: String
    let pluginID: String
    /// 返回「标签 / 值」成对的行；空数组表示这个结果没有该分区的内容。
    let rows: (FFSearchItem) -> [(String, String)]
}

/// ④ 结果动作：结果行右键 / 底部动作条上的插件动作。
struct FFSearchResultAction: Identifiable {
    let id: String
    let title: String
    let symbolName: String
    let pluginID: String
    let isEnabled: (FFSearchItem) -> Bool
    let perform: (FFSearchItem) -> Void
}

/// ⑤ 搜索模式：默认只有「文件名与内容」，AI 语义搜索按用户裁定暂停。
struct FFSearchMode: Identifiable {
    let id: String
    let title: String
    let detail: String
    let pluginID: String
}

/// 注册表本体。主线程独占（UI 注册点与 SwiftUI 渲染都在主线程）。
@MainActor
final class FFSearchExtensionRegistry: ObservableObject {
    static let shared = FFSearchExtensionRegistry()

    /// 内置插件 id（与 `FFBuiltinPlugins` 的 id 逐字一致）。
    enum BuiltinID {
        static let dedup = "builtin.dedup"
        static let tagRules = "builtin.tagRules"
        static let terminal = "builtin.terminal"
        static let dropStack = "builtin.dropStack"
        static let folderSync = "builtin.folderSync"
    }

    @Published private(set) var filterChips: [FFSearchFilterChip] = []
    @Published private(set) var resultBadges: [FFSearchResultBadge] = []
    @Published private(set) var inspectorSections: [FFSearchInspectorSection] = []
    @Published private(set) var resultActions: [FFSearchResultAction] = []
    @Published private(set) var searchModes: [FFSearchMode] = []

    /// 每个插件持有的凭据，热关时按插件整体摘除。
    private var tokens: [String: [FFDisposable]] = [:]

    private init() {}

    // MARK: - 五个注册点

    @discardableResult
    func registerFilterChip(_ chip: FFSearchFilterChip) -> FFDisposable {
        filterChips.append(chip)
        return track(chip.pluginID) { [weak self] in
            self?.filterChips.removeAll { $0.id == chip.id }
        }
    }

    @discardableResult
    func registerResultBadge(_ badge: FFSearchResultBadge) -> FFDisposable {
        resultBadges.append(badge)
        return track(badge.pluginID) { [weak self] in
            self?.resultBadges.removeAll { $0.id == badge.id }
        }
    }

    @discardableResult
    func registerInspectorSection(_ section: FFSearchInspectorSection) -> FFDisposable {
        inspectorSections.append(section)
        return track(section.pluginID) { [weak self] in
            self?.inspectorSections.removeAll { $0.id == section.id }
        }
    }

    @discardableResult
    func registerResultAction(_ action: FFSearchResultAction) -> FFDisposable {
        resultActions.append(action)
        return track(action.pluginID) { [weak self] in
            self?.resultActions.removeAll { $0.id == action.id }
        }
    }

    @discardableResult
    func registerSearchMode(_ mode: FFSearchMode) -> FFDisposable {
        guard !searchModes.contains(where: { $0.id == mode.id }) else {
            return FFSearchRegistrationToken(onDispose: {})
        }
        searchModes.append(mode)
        return track(mode.pluginID) { [weak self] in
            self?.searchModes.removeAll { $0.id == mode.id }
        }
    }

    // MARK: - 插件整体摘除

    /// 关掉某个插件时把它的全部搜索接缝一次性摘干净（幂等）。
    func unregisterAll(pluginID: String) {
        guard let list = tokens.removeValue(forKey: pluginID) else { return }
        for token in list { token.dispose() }
    }

    /// 测试用：清空整张表（含内置）。
    func removeAllForTesting() {
        for (_, list) in tokens { for token in list { token.dispose() } }
        tokens.removeAll()
        filterChips.removeAll()
        resultBadges.removeAll()
        inspectorSections.removeAll()
        resultActions.removeAll()
        searchModes.removeAll()
    }

    // MARK: - 内置插件挂载

    /// 内置插件挂到搜索卡上的入口。
    ///
    /// 幂等：重复调用不会叠出重复筛选片（`FFPluginRegistry` 在启动与热开时都会调它）。
    func installBuiltinDefaults(only pluginID: String? = nil) {
        if pluginID == nil || pluginID == BuiltinID.dedup, filterChips.contains(where: { $0.id == "chip.dedup.onlyDuplicates" }) == false {
            registerFilterChip(FFSearchFilterChip(
                id: "chip.dedup.onlyDuplicates",
                title: "重复项（暂不支持）",
                pluginID: BuiltinID.dedup,
                matches: { _ in false },
                isAvailable: { false },
                unavailableHint: "此版本暂不支持在搜索结果中筛选重复项"
            ))
        }
        if pluginID == nil || pluginID == BuiltinID.tagRules, filterChips.contains(where: { $0.id == "chip.tagRules.taggedOnly" }) == false {
            registerFilterChip(FFSearchFilterChip(
                id: "chip.tagRules.taggedOnly",
                title: "已打标（暂不支持）",
                pluginID: BuiltinID.tagRules,
                matches: { _ in false },
                isAvailable: { false },
                unavailableHint: "此版本暂不支持在搜索结果中筛选标签"
            ))
        }
    }

    // MARK: - 便捷查询

    func activeBadges(for item: FFSearchItem) -> [FFSearchResultBadge] {
        resultBadges.filter { $0.matches(item) }
    }

    func inspectorSections(for item: FFSearchItem) -> [(section: FFSearchInspectorSection, rows: [(String, String)])] {
        inspectorSections.compactMap { section in
            let rows = section.rows(item)
            return rows.isEmpty ? nil : (section, rows)
        }
    }

    func actions(for item: FFSearchItem) -> [FFSearchResultAction] {
        resultActions.filter { $0.isEnabled(item) }
    }

    // MARK: - 内部

    private func track(_ pluginID: String, onDispose: @escaping () -> Void) -> FFDisposable {
        let token = FFSearchRegistrationToken(onDispose: onDispose)
        tokens[pluginID, default: []].append(token)
        return token
    }
}

/// 注册凭据的唯一实现：只负责在 dispose 时跑一次清理闭包。
final class FFSearchRegistrationToken: FFDisposable {
    private var onDispose: (() -> Void)?

    init(onDispose: @escaping () -> Void) {
        self.onDispose = onDispose
    }

    func dispose() {
        let work = onDispose
        onDispose = nil
        work?()
    }
}
