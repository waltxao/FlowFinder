import Foundation
import UniformTypeIdentifiers

// MARK: - v0.8.1 Phase 6 · Task 6.1 · 插件宿主与沙盒管理
//
// 职责边界（架构 §5.1 / §5.3）：
// 1. 扫描插件目录、读清单、校验、登记；坏插件只记原因，绝不因为一个坏插件拖垮整个列表；
// 2. 执行前做沙盒判定：入口文件必须在插件目录内、扩展名与运行时匹配；
// 3. 所有「写盘」动作必须走 PlanDiff 确认（本层只提供 `requiresConfirmation` 事实，不直接写）。

/// 扫描结果：好插件 + 坏插件（带中文原因）。
struct FFPluginScanReport: Equatable {
    var plugins: [FFValidatedPlugin] = []
    var rejections: [FFPluginRejection] = []

    var isEmpty: Bool { plugins.isEmpty && rejections.isEmpty }
    var summaryText: String {
        if isEmpty { return "还没有安装任何插件。" }
        var parts: [String] = []
        if !plugins.isEmpty { parts.append("\(plugins.count) 个可用") }
        if !rejections.isEmpty { parts.append("\(rejections.count) 个被拒") }
        return parts.joined(separator: " · ")
    }
}

/// 被拒插件：目录名 + 原因（原因已经是中文，可直接上屏）。
struct FFPluginRejection: Equatable {
    let directoryName: String
    let reason: String
}

/// 执行前的沙盒判定结果。
enum FFPluginSandboxDecision: Equatable {
    /// 可以执行；`entryURL` 已确认落在插件目录内。
    case allowed(entryURL: URL)
    /// 拒绝，附中文原因。
    case denied(reason: String)

    var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

/// 插件宿主：负责发现、登记、按槽位查询与沙盒判定。
///
/// 线程约定：全部在调用方线程同步执行（扫描是本地小目录 IO，量级为几十个清单），
/// 不在内部起队列，避免 UI 层拿到半初始化的状态。
final class FFPluginHostManager {

    static let shared = FFPluginHostManager()
    static let toolbarChanged = Notification.Name("FFPluginHostToolbarChanged")
    typealias DirectoryHandler = (String, [String]) -> Void
    private var handlers: [String: (FFDirectoryToolbarActionDescriptor, DirectoryHandler)] = [:]

    // Only trusted host adapters can register. A manifest never executes its own entry here.
    @MainActor func registerDirectoryTool(_ action: FFDirectoryToolbarActionDescriptor,
                                          perform: @escaping DirectoryHandler) {
        guard !action.actionID.isEmpty, !action.title.isEmpty,
              let plugin = plugins(for: .directoryToolbar).first(where: { $0.manifest.id == action.pluginID }),
              sandboxDecision(for: plugin).isAllowed else { return }
        handlers[action.stableID] = (action, perform)
        NotificationCenter.default.post(name: Self.toolbarChanged, object: self)
    }

    @MainActor var directoryTools: [FFDirectoryToolbarActionDescriptor] {
        let ids = Set(plugins(for: .directoryToolbar).map { $0.manifest.id })
        return handlers.values.map { $0.0 }.filter {
            ids.contains($0.pluginID) && FFPluginRegistry.shared.isEnabled($0.pluginID)
        }.sorted { $0.stableID < $1.stableID }
    }

    @MainActor @discardableResult func runDirectoryTool(_ key: String, in vm: PaneViewModel) -> Bool {
        let files = vm.state.selectedFiles
        guard !vm.state.path.isEmpty, vm.state.smartFolder == nil,
              let (action, perform) = handlers[key],
              FFPluginRegistry.shared.isEnabled(action.pluginID),
              let plugin = plugins(for: .directoryToolbar).first(where: { $0.manifest.id == action.pluginID }),
              sandboxDecision(for: plugin).isAllowed,
              Self.isActionAuthorized(action, plugin: plugin, selectionCount: files.count),
              plugin.manifest.triggers.matches(utiList: files.compactMap {
                  UTType(filenameExtension: $0.fileExtension)?.identifier
              }, selectionCount: files.count) else { return false }
        perform(vm.state.path, action.scope == .selectedItems ? files.map(\.path) : [])
        return true
    }

    /// 默认插件根目录：`~/Library/Application Support/FlowFinder/Plugins`。
    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FlowFinder/Plugins", isDirectory: true)
    }

    private(set) var root: URL
    private(set) var report = FFPluginScanReport()
    /// 已登记插件按 id 索引（后发现的覆盖先发现的，并在 rejections 里记一条重复）。
    private(set) var registry: [String: FFValidatedPlugin] = [:]

    init(root: URL? = nil) {
        self.root = root ?? Self.defaultRoot()
    }

    /// 换根（测试用）：会清空已扫描结果。
    func setRoot(_ url: URL) {
        root = url
        report = FFPluginScanReport()
        registry = [:]
    }

    /// 扫描插件根目录下的一级子目录。坏插件不抛错，只进 rejections。
    @discardableResult
    func scan(fileManager: FileManager = .default) -> FFPluginScanReport {
        defer { DispatchQueue.main.async { NotificationCenter.default.post(name: Self.toolbarChanged, object: self) } }
        var scanned = FFPluginScanReport()
        var index: [String: FFValidatedPlugin] = [:]
        let names = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names.sorted() where !name.hasPrefix(".") {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            do {
                let plugin = try FFPluginValidator.load(directory: dir)
                if index[plugin.manifest.id] != nil {
                    scanned.rejections.append(FFPluginRejection(
                        directoryName: name,
                        reason: "插件 id「\(plugin.manifest.id)」与已登记的插件重复，后扫描到的这份被忽略。"))
                    continue
                }
                index[plugin.manifest.id] = plugin
                scanned.plugins.append(plugin)
            } catch let error as FFPluginManifestError {
                scanned.rejections.append(FFPluginRejection(directoryName: name,
                                                            reason: error.localizedMessage))
            } catch let error as DecodingError {
                scanned.rejections.append(FFPluginRejection(directoryName: name,
                                                            reason: Self.describe(error)))
            } catch {
                scanned.rejections.append(FFPluginRejection(
                    directoryName: name,
                    reason: "读取插件清单失败：\(error.localizedDescription)"))
            }
        }
        report = scanned
        registry = index
        return scanned
    }

    /// 解码失败的通俗说明（`plugin.json` 缺字段是最常见的情况）。
    static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            return "插件清单缺少必填字段「\(key.stringValue)」。"
        case .typeMismatch(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "插件清单字段类型不对。" : "插件清单字段「\(path)」类型不对。"
        case .valueNotFound(_, let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "插件清单有空值字段。" : "插件清单字段「\(path)」不能为空。"
        case .dataCorrupted:
            return "plugin.json 不是合法的 JSON，请检查逗号与引号。"
        @unknown default:
            return "插件清单解析失败。"
        }
    }

    // MARK: - 查询

    var plugins: [FFValidatedPlugin] { report.plugins }

    func plugins(for slot: FFPluginSlot) -> [FFValidatedPlugin] {
        report.plugins.filter { $0.slots.contains(slot) }
    }

    /// 按选择上下文挑出「该出现在底坞」的动作插件。
    func dockActionPlugins(for context: FFSelectionContext) -> [FFValidatedPlugin] {
        plugins(for: .dockActionProvider).filter {
            $0.manifest.triggers.matches(utiList: context.utiList, selectionCount: context.count)
        }
    }

    /// 单选才给检查器数据（多选时详情栏本身是汇总态）。
    func inspectorPlugins(for context: FFSelectionContext) -> [FFValidatedPlugin] {
        guard context.count == 1 else { return [] }
        return plugins(for: .dockInspectorWidget).filter {
            $0.manifest.triggers.matches(utiList: context.utiList, selectionCount: context.count)
        }
    }

    /// 06-T04：按触发卡上下文筛出允许挂载到目录工具栏的插件（停用/缺失的插件自动跳过，不影响内置工具）。
    func directoryToolbarPlugins(for context: FFSelectionContext,
                                 disabledPluginIDs: Set<String> = []) -> [FFValidatedPlugin] {
        plugins(for: .directoryToolbar).filter { plugin in
            guard !disabledPluginIDs.contains(plugin.manifest.id) else { return false }
            return plugin.manifest.triggers.matches(utiList: context.utiList, selectionCount: context.count)
        }
    }

    /// 06-T04：校验动作是否满足权限与上下文最小范围要求。
    /// - `.selectedItems` 动作必须声明 `.readSelected` 权限且满足 `minSelection`。
    /// - `.currentDirectory` 动作仅接收触发卡当前目录，绝不附带未授权选中项。
    static func isActionAuthorized(_ action: FFDirectoryToolbarActionDescriptor,
                                   plugin: FFValidatedPlugin,
                                   selectionCount: Int) -> Bool {
        guard action.pluginID == plugin.manifest.id else { return false }
        guard selectionCount >= action.minSelection else { return false }
        switch action.scope {
        case .currentDirectory:
            return true
        case .selectedItems:
            return plugin.permissions.contains(.readSelected) && selectionCount > 0
        }
    }

    // MARK: - 沙盒

    /// 执行判定：入口必须是插件目录内的普通文件，扩展名与运行时匹配。
    func sandboxDecision(for plugin: FFValidatedPlugin,
                         fileManager: FileManager = .default) -> FFPluginSandboxDecision {
        let entry = plugin.entryURL
        let rootPath = plugin.directory.standardizedFileURL.path
        let entryPath = entry.standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard entryPath.hasPrefix(rootPrefix) else {
            return .denied(reason: "入口文件跑到插件目录之外了，已拒绝执行。")
        }
        switch plugin.manifest.runtime {
        case .wasm:
            guard plugin.manifest.entry.lowercased().hasSuffix(".wasm") else {
                return .denied(reason: "WASM 插件的入口必须以 .wasm 结尾，当前是「\(plugin.manifest.entry)」。")
            }
        case .xpc:
            guard plugin.manifest.entry.lowercased().hasSuffix(".app")
                || plugin.manifest.entry.lowercased().hasSuffix(".xpc") else {
                return .denied(reason: "XPC 插件的入口必须是 .app 或 .xpc，当前是「\(plugin.manifest.entry)」。")
            }
        }
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: entry.path, isDirectory: &isDir) else {
            return .denied(reason: "找不到插件入口文件「\(plugin.manifest.entry)」。")
        }
        // 符号链接可能指向插件目录外，必须解析后再判一次。
        let resolved = entry.resolvingSymlinksInPath().path
        guard resolved.hasPrefix(rootPrefix) else {
            return .denied(reason: "插件入口是指向插件目录之外的符号链接，已拒绝执行。")
        }
        return .allowed(entryURL: entry)
    }

    /// 该插件是否有任何动作需要「写盘前确认」。
    func requiresConfirmation(_ plugin: FFValidatedPlugin) -> Bool {
        plugin.hasWritePermission
    }
}
