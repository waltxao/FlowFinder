import Foundation

// MARK: - v0.8.1 Phase 6 · Task 6.1 · Plugin SDK v1（四大槽位 + 清单校验）
//
// 真源：架构文档 §5.1–§5.3。铁律：
// 1. 插件清单 `plugin.json` 是唯一入口，任何字段不合法整份拒收，不做「尽力而为」的部分加载；
// 2. `entry` 只能是插件目录内的相对文件名，绝对路径与 `..` 一律拒收（防写到沙盒外）；
// 3. 权限只能是白名单里的项，且 `network.*` 目前只允许 `network.none`——
//    平台还没有做网络代理与配额，先整体关死；
// 4. 四大槽位由主程序渲染（插件只交数据），插件不得自带 CSS/色值污染界面。

/// 双运行时（架构 §5.1）。
enum FFPluginRuntime: String, Codable, CaseIterable {
    /// 跨语言轻量插件：Rust 侧 Wasmtime，零系统调用。
    case wasm
    /// Swift 原生插件：独立 XPC 进程，崩溃不影响主界面。
    case xpc

    var displayName: String {
        switch self {
        case .wasm: return "WASM 沙盒"
        case .xpc: return "XPC 进程"
        }
    }
}

/// UI 挂载点（架构 §5.3 + 06-T04 新增目录工具栏槽位）。
enum FFPluginSlot: String, Codable, CaseIterable {
    /// 1. 底坞动作：最多 2 个轻量按钮。
    case dockActionProvider = "DockActionProvider"
    /// 2. 详情检查器：只返回结构化键值对，由主程序渲染进 ⌘I 抽屉。
    case dockInspectorWidget = "DockInspectorWidget"
    /// 3. 工作区工具卡：作为标准异构卡片进入卡片流，最小宽 300pt。
    case workspaceToolCard = "WorkspaceToolCard"
    /// 4. 规则与 AI 技能：注册条件判断函数与原子动作节点。
    case ruleAISkillProvider = "RuleAndAISkillProvider"
    /// 5. 目录工具栏动作（06-3 / T04）：默认收入「更多」菜单，作用于触发卡。
    case directoryToolbar = "DirectoryToolbar"

    var displayName: String {
        switch self {
        case .dockActionProvider: return "底坞动作"
        case .dockInspectorWidget: return "详情检查器"
        case .workspaceToolCard: return "工作区工具卡"
        case .ruleAISkillProvider: return "规则与 AI 技能"
        case .directoryToolbar: return "目录工具栏"
        }
    }
}

/// 权限白名单（架构 §5.2）。当前只开放「读选中」「写已确认」「无网络」三项。
enum FFPluginPermission: String, Codable, CaseIterable {
    case readSelected = "fs.read.selected"
    case writeConfirmed = "fs.write.confirmed"
    case networkNone = "network.none"

    var displayName: String {
        switch self {
        case .readSelected: return "读取选中文件"
        case .writeConfirmed: return "写入（需逐次确认）"
        case .networkNone: return "禁止联网"
        }
    }
}

/// 触发条件：按 UTI 与最小选中数决定插件是否出现在底坞。
struct FFPluginTriggers: Codable, Equatable {
    var uti: [String]
    var minSelection: Int

    init(uti: [String] = [], minSelection: Int = 1) {
        self.uti = uti
        self.minSelection = minSelection
    }

    /// 没写 UTI 视为「对所有类型生效」。
    ///
    /// minSelection = 0 是有意义的（「不选中也能跑」的全目录工具），必须照办；
    /// 清单校验已拒掉负数，所以这里不用再兜底成 1。
    func matches(utiList: [String], selectionCount: Int) -> Bool {
        guard selectionCount >= max(0, minSelection) else { return false }
        guard !uti.isEmpty else { return true }
        let wanted = Set(uti.map { $0.lowercased() })
        return utiList.contains { wanted.contains($0.lowercased()) }
    }
}

/// 清单校验失败原因（全部中文，直接可上屏）。
enum FFPluginManifestError: Error, Equatable {
    case emptyID
    case invalidID(String)
    case emptyName
    case invalidVersion(String)
    case emptyEntry
    case absoluteEntry(String)
    case entryTraversal(String)
    case entryNotFileName(String)
    case emptySlots
    case unknownSlot(String)
    case unknownPermission(String)
    case networkNotImplemented(String)
    case invalidMinSelection(Int)

    var localizedMessage: String {
        switch self {
        case .emptyID:
            return "插件清单缺少 id。id 必须是反向域名形式，例如 com.example.plugin.png。"
        case .invalidID(let raw):
            return "插件 id「\(raw)」不合法。要求至少两段、只用小写字母/数字/点/短横线，且不含空格。"
        case .emptyName:
            return "插件清单缺少 name（显示名）。"
        case .invalidVersion(let raw):
            return "版本号「\(raw)」不合法，需要形如 1.0.0 的三段数字。"
        case .emptyEntry:
            return "插件清单缺少 entry（入口文件名）。"
        case .absoluteEntry(let raw):
            return "入口「\(raw)」是绝对路径。插件只能指向自己目录内的文件，不允许指到别处。"
        case .entryTraversal(let raw):
            return "入口「\(raw)」含「..」，会被用于跳出插件目录，已拒绝。"
        case .entryNotFileName(let raw):
            return "入口「\(raw)」带子目录。请把文件放在插件目录根部。"
        case .emptySlots:
            return "插件没有声明任何挂载点（slots）。至少选一个，否则装上也不会出现在任何位置。"
        case .unknownSlot(let raw):
            return "未知挂载点「\(raw)」。可用值：\(FFPluginSlot.allCases.map(\.rawValue).joined(separator: " / "))。"
        case .unknownPermission(let raw):
            return "未知权限「\(raw)」。可用值：\(FFPluginPermission.allCases.map(\.rawValue).joined(separator: " / "))。"
        case .networkNotImplemented(let raw):
            return "权限「\(raw)」暂不支持：平台还没有为插件做网络代理与配额，联网一律拒绝。"
        case .invalidMinSelection(let value):
            return "minSelection 必须是 0 或正整数，当前是 \(value)。"
        }
    }
}

/// `plugin.json` 的 Swift 模型。字段名与架构文档逐字对应。
struct FFPluginManifest: Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var runtime: FFPluginRuntime
    var entry: String
    var slots: [String]
    var triggers: FFPluginTriggers
    var permissions: [String]

    init(id: String,
         name: String,
         version: String = "1.0.0",
         runtime: FFPluginRuntime = .wasm,
         entry: String,
         slots: [String],
         triggers: FFPluginTriggers = FFPluginTriggers(),
         permissions: [String] = [FFPluginPermission.readSelected.rawValue]) {
        self.id = id
        self.name = name
        self.version = version
        self.runtime = runtime
        self.entry = entry
        self.slots = slots
        self.triggers = triggers
        self.permissions = permissions
    }
}

/// 校验通过的插件（原始清单 + 解析后的枚举）。
struct FFValidatedPlugin: Equatable {
    let manifest: FFPluginManifest
    let slots: [FFPluginSlot]
    let permissions: [FFPluginPermission]
    /// 插件目录（清单所在目录），执行时作为沙盒根。
    let directory: URL

    var entryURL: URL { directory.appendingPathComponent(manifest.entry) }
    var displaySlots: String { slots.map(\.displayName).joined(separator: " · ") }
    var hasWritePermission: Bool { permissions.contains(.writeConfirmed) }
    var allowsNetwork: Bool { false }
}

/// 清单校验器：纯函数，便于单测穷举。
enum FFPluginValidator {

    /// 反向域名：至少两段，小写字母/数字/点/短横线。
    static func isValidID(_ raw: String) -> Bool {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        for part in parts {
            guard !part.isEmpty else { return false }
            guard part.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        }
        return true
    }

    /// 三段数字版本号。
    static func isValidVersion(_ raw: String) -> Bool {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isNumber } }
    }

    /// 校验整份清单；任一项不合法立刻失败（绝不部分加载）。
    static func validate(_ manifest: FFPluginManifest,
                         directory: URL) throws -> FFValidatedPlugin {
        let trimmedID = manifest.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { throw FFPluginManifestError.emptyID }
        guard isValidID(trimmedID) else { throw FFPluginManifestError.invalidID(trimmedID) }

        let trimmedName = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw FFPluginManifestError.emptyName }

        guard isValidVersion(manifest.version) else {
            throw FFPluginManifestError.invalidVersion(manifest.version)
        }

        let entry = manifest.entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !entry.isEmpty else { throw FFPluginManifestError.emptyEntry }
        guard !entry.hasPrefix("/") else { throw FFPluginManifestError.absoluteEntry(entry) }
        guard !entry.contains("..") else { throw FFPluginManifestError.entryTraversal(entry) }
        guard !entry.contains("/") else { throw FFPluginManifestError.entryNotFileName(entry) }

        guard !manifest.slots.isEmpty else { throw FFPluginManifestError.emptySlots }
        var slots: [FFPluginSlot] = []
        for raw in manifest.slots {
            guard let slot = FFPluginSlot(rawValue: raw) else {
                throw FFPluginManifestError.unknownSlot(raw)
            }
            if !slots.contains(slot) { slots.append(slot) }
        }

        var permissions: [FFPluginPermission] = []
        for raw in manifest.permissions {
            if raw.hasPrefix("network.") && raw != FFPluginPermission.networkNone.rawValue {
                throw FFPluginManifestError.networkNotImplemented(raw)
            }
            guard let permission = FFPluginPermission(rawValue: raw) else {
                throw FFPluginManifestError.unknownPermission(raw)
            }
            if !permissions.contains(permission) { permissions.append(permission) }
        }

        guard manifest.triggers.minSelection >= 0 else {
            throw FFPluginManifestError.invalidMinSelection(manifest.triggers.minSelection)
        }

        return FFValidatedPlugin(manifest: manifest,
                                 slots: slots,
                                 permissions: permissions,
                                 directory: directory)
    }

    /// 从磁盘读并校验（清单本身也要在插件目录内）。
    static func load(directory: URL) throws -> FFValidatedPlugin {
        let url = directory.appendingPathComponent("plugin.json")
        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(FFPluginManifest.self, from: data)
        return try validate(manifest, directory: directory)
    }
}

// MARK: - 四大槽位协议（主程序渲染，插件只交数据）

/// 选中上下文：插件能看到的全部输入。
struct FFSelectionContext: Equatable {
    /// 选中项 UTI 列表。
    let utiList: [String]
    /// 选中数量。
    let count: Int
    /// 目标卡当前目录。
    let directoryPath: String
    /// 单选时的文件名（多选为 nil），**不含完整路径**。
    let singleFileName: String?

    init(utiList: [String], count: Int, directoryPath: String, singleFileName: String? = nil) {
        self.utiList = utiList
        self.count = count
        self.directoryPath = directoryPath
        self.singleFileName = singleFileName
    }
}

/// 底坞动作描述（最多 2 个）。
struct FFDockActionDescriptor: Equatable {
    let title: String
    /// SF Symbol 名；主程序统一按 FFIcon 渲染，不接受插件自绘画布。
    let symbolName: String
    /// 展示用快捷键文案（可为空）。
    let shortcutHint: String
    /// 动作标识，插件内部用它区分。
    let actionID: String
}

/// 详情检查器的一行（结构化，不允许 HTML）。
struct FFInspectorRow: Equatable {
    let label: String
    let value: String
    let copyable: Bool
}
/// 工作区工具卡描述（声明式，最小宽 300pt）。
struct FFToolCardDescriptor: Equatable {
    let title: String
    let subtitle: String
    /// 卡片内的标准行（label / value），由主程序按统一令牌渲染。
    let rows: [FFInspectorRow]
}
/// 规则 / AI 技能节点。
struct FFRuleNodeDescriptor: Equatable {
    let identifier: String
    let title: String
    /// 该节点需要的能力（与清单 permissions 对齐）。
    let requiredPermissions: [FFPluginPermission]
}

protocol FFDockActionProviding {
    /// 最多 2 个；多返回的部分由主程序截断。
    func dockActions(for context: FFSelectionContext) -> [FFDockActionDescriptor]
}

protocol FFDockInspectorProviding {
    /// 只允许单选；多选时返回空数组。
    func inspectorRows(for context: FFSelectionContext) -> [FFInspectorRow]
}

protocol FFWorkspaceToolCardProviding {
    func toolCard(for context: FFSelectionContext) -> FFToolCardDescriptor?
}

protocol FFRuleAISkillProviding {
    func ruleNodes() -> [FFRuleNodeDescriptor]
}

// MARK: - 06-T04 目录工具栏插件契约

/// 目录工具栏插件动作可访问的上下文范围（最小权限原则）。
enum FFDirectoryToolbarScope: String, Codable, Equatable {
    /// 仅传入触发卡的当前目录路径（如内置终端）。
    case currentDirectory
    /// 仅传入用户已选中的条目（需插件声明 `fs.read.selected` 权限，不可借入口获取未授权范围）。
    case selectedItems
}

/// 目录工具栏动作描述。默认放入「更多」菜单，可经用户拖排到卡头。
struct FFDirectoryToolbarActionDescriptor: Equatable {
    /// 所属插件反向域名 ID。
    let pluginID: String
    /// 插件内稳定动作 ID（跨版本排序持久化使用 `stableID`）。
    let actionID: String
    let title: String
    /// SF Symbol 名称（主程序统一渲染）。
    let symbolName: String
    /// 执行所需最小上下文范围。
    let scope: FFDirectoryToolbarScope
    /// 最低选中项数（0 表示无选择时也可触发）。
    let minSelection: Int
    /// 默认收纳在「更多」菜单中（用户可主动拖到卡头常驻）。
    let defaultInOverflow: Bool

    /// 全局稳定键：`"<pluginID>.<actionID>"`。
    var stableID: String { "\(pluginID).\(actionID)" }

    init(pluginID: String,
         actionID: String,
         title: String,
         symbolName: String,
         scope: FFDirectoryToolbarScope = .currentDirectory,
         minSelection: Int = 0,
         defaultInOverflow: Bool = true) {
        self.pluginID = pluginID
        self.actionID = actionID
        self.title = title
        self.symbolName = symbolName
        self.scope = scope
        self.minSelection = max(0, minSelection)
        self.defaultInOverflow = defaultInOverflow
    }
}

protocol FFDirectoryToolbarProviding {
    func directoryToolbarActions(for context: FFSelectionContext) -> [FFDirectoryToolbarActionDescriptor]
}
