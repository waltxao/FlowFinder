import Foundation
import CryptoKit

// MARK: - v0.8.1 Phase 5 · Task 5.2 · 「快捷整理」本地规则优先路由器
//
// 铁律（PLAN 2.5 / 第 0 节红线 11）：
// 1. byFileType / byYearMonth / cleanDuplicatesAndJunk 一律 100% 走本地确定性规则，AI 调用必须为 0 次；
//    严禁把这三个动作拼成 Prompt 发给大模型（慢、花钱、可能编造文件名）。
// 2. smartBatchRename / invoicesAndScreenshots 必须按设置页配置路由：
//    .disabledLocalRulesOnly -> 抛 aiRequiredButDisabled；.localAIOnly -> 本地 AI；.thirdPartyAPI -> 第三方。
// 3. 任何来源的计划出站前都必须过 FFPlanDiffCompiler.validate(_:allowedRoot:)。
// 4. 永久删除永不出现在本路由器的任何输出里：查重与残留一律「移动到子目录」，可 ⌘Z 撤销。

/// 路由失败原因。
enum FFQuickOrganizeError: Error, Equatable {
    /// 语义动作需要 AI，但设置里选了「仅本地规则」。
    case aiRequiredButDisabled(action: FFQuickOrganizeAction)
    /// 所选引擎没有可用的编译器（本地模型未装 / 第三方未配置）。
    case aiCompilerUnavailable(engine: FFOrganizeExecutionEngine)
    /// 目录不可读。
    case directoryUnreadable(String)

    var localizedMessage: String {
        switch self {
        case .aiRequiredButDisabled(let action):
            return "「\(action.displayName)」需要 AI 理解语义，但当前设置为「仅本地规则」。请在设置页切到本地 AI 或第三方 API。"
        case .aiCompilerUnavailable(let engine):
            switch engine {
            case .localAI:
                return "本地 AI 模型尚未就绪，无法处理该语义整理。"
            case .thirdPartyAPI:
                return "第三方 AI 尚未配置（缺少 Base URL / 模型 / API Key）。"
            case .localRule:
                return "本地规则不适用于该语义整理。"
            }
        case .directoryUnreadable(let path):
            return "目录不可读：\(path)"
        }
    }
}

extension FFQuickOrganizeAction {
    /// 中文名（sheet 与菜单共用，禁止两处各写一套）。
    var displayName: String {
        switch self {
        case .byFileType:
            return "按类型归档"
        case .byYearMonth:
            return "按年月归档"
        case .cleanDuplicatesAndJunk:
            return "查重并清理残留"
        case .smartBatchRename:
            return "智能批量改名"
        case .invoicesAndScreenshots:
            return "整理票据与截图"
        }
    }

    /// 是否纯本地规则（这几种执行时 AI 调用必须为 0）。
    var isLocalRuleOnly: Bool {
        switch self {
        case .byFileType, .byYearMonth, .cleanDuplicatesAndJunk:
            return true
        case .smartBatchRename, .invoicesAndScreenshots:
            return false
        }
    }
}

/// 语义动作的编译器抽象：本地 AI 与第三方 API 各实现一份，测试可注入计数桩。
protocol FFOrganizeAICompiler {
    var engine: FFOrganizeExecutionEngine { get }
    func compile(action: FFQuickOrganizeAction,
                 directory: URL,
                 entries: [FileEntry],
                 config: FFAIEngineConfig) async throws -> FFOrganizePlanDiff
}

/// 未配置时的占位编译器：一旦被调用就明确失败，绝不静默返回空计划。
struct FFUnavailableAICompiler: FFOrganizeAICompiler {
    let engine: FFOrganizeExecutionEngine

    init(engine: FFOrganizeExecutionEngine) {
        self.engine = engine
    }

    func compile(action: FFQuickOrganizeAction,
                        directory: URL,
                        entries: [FileEntry],
                        config: FFAIEngineConfig) async throws -> FFOrganizePlanDiff {
        throw FFQuickOrganizeError.aiCompilerUnavailable(engine: engine)
    }
}

/// 本地规则优先路由器。
final class FFQuickOrganizeRouter {

    private let localAI: FFOrganizeAICompiler
    private let thirdParty: FFOrganizeAICompiler

    /// 本轮已经发生的 AI 调用次数（验收断言直接读它，必须是 0）。
    private(set) var aiCallCount = 0

    init(localAI: FFOrganizeAICompiler? = nil,
                thirdParty: FFOrganizeAICompiler? = nil) {
        self.localAI = localAI ?? FFUnavailableAICompiler(engine: .localAI)
        self.thirdParty = thirdParty ?? FFUnavailableAICompiler(engine: .thirdPartyAPI)
    }

    /// 生成计划：本地规则动作完全不触碰 AI；语义动作按配置路由并过安全门。
    func buildPlan(action: FFQuickOrganizeAction,
                          directory: URL,
                          entries: [FileEntry],
                          aiConfig: FFAIEngineConfig,
                          fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) async throws -> (engine: FFOrganizeExecutionEngine, plan: FFOrganizePlanDiff) {
        switch action {
        case .byFileType:
            let legacy = FFOrganizePlanner.plan(mode: .type,
                                               directory: directory.path,
                                               entries: entries,
                                               fileExists: fileExists)
            let diff = FFOrganizePlanDiff.from(legacy, engine: .localRule)
            return (.localRule, try FFPlanDiffCompiler.validate(diff, allowedRoot: directory))

        case .byYearMonth:
            let legacy = FFOrganizePlanner.plan(mode: .date(.ym),
                                               directory: directory.path,
                                               entries: entries,
                                               fileExists: fileExists)
            let diff = FFOrganizePlanDiff.from(legacy, engine: .localRule)
            return (.localRule, try FFPlanDiffCompiler.validate(diff, allowedRoot: directory))

        case .cleanDuplicatesAndJunk:
            // 残留是点号文件，candidates 拿不到，必须单独补一轮；按 path 去重避免重复条目。
            var merged = entries
            let known = Set(entries.map { $0.path })
            merged.append(contentsOf: FFLocalDupJunkPlanner.junkEntries(in: directory)
                .filter { !known.contains($0.path) })
            let diff = FFLocalDupJunkPlanner.plan(directory: directory, entries: merged, fileExists: fileExists)
            try Task.checkCancellation()
            return (.localRule, try FFPlanDiffCompiler.validate(diff, allowedRoot: directory))

        case .smartBatchRename, .invoicesAndScreenshots:
            switch aiConfig.mode {
            case .disabledLocalRulesOnly:
                throw FFQuickOrganizeError.aiRequiredButDisabled(action: action)
            case .localAIOnly:
                aiCallCount += 1
                let diff = try await localAI.compile(action: action,
                                                     directory: directory,
                                                     entries: entries,
                                                     config: aiConfig)
                let validated = try FFPlanDiffCompiler.validate(diff, allowedRoot: directory)
                return (.localAI, validated)
            case .thirdPartyAPI:
                aiCallCount += 1
                let diff = try await thirdParty.compile(action: action,
                                                       directory: directory,
                                                       entries: entries,
                                                       config: aiConfig)
                let validated = try FFPlanDiffCompiler.validate(diff, allowedRoot: directory)
                return (.thirdPartyAPI, validated)
            }
        }
    }

    /// 把用户输入的自然语言落到一个动作上；识别不出时返回 nil（由调用方降级为普通搜索）。
    static func action(forCommand text: String) -> FFQuickOrganizeAction? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, normalized.count <= 24 else { return nil }
        // 必须是「指令口吻」：含整理类动词，或整句就是一个动作词。
        // 目的是别把「发票报销流程是什么」这种提问当成整理指令去动用户的文件。
        let verbs = ["整理", "归档", "按", "批量", "查重", "去重", "改名", "重命名", "清理", "rename", "organize"]
        let exact = ["归档", "查重", "发票", "截图", "去重", "票据"]
        let looksLikeCommand = verbs.contains(where: { normalized.contains($0) }) || exact.contains(normalized)
        guard looksLikeCommand else { return nil }
        if normalized.contains("归档") || normalized.contains("按类型") || normalized == "organize" {
            return .byFileType
        }
        if normalized.contains("按年") || normalized.contains("按日期") || normalized.contains("年月") {
            return .byYearMonth
        }
        if normalized.contains("查重") || normalized.contains("去重") || normalized.contains("重复") {
            return .cleanDuplicatesAndJunk
        }
        if normalized.contains("改名") || normalized.contains("重命名") || normalized.contains("rename") {
            return .smartBatchRename
        }
        if normalized.contains("发票") || normalized.contains("票据") || normalized.contains("截图") {
            return .invoicesAndScreenshots
        }
        return nil
    }
}

// MARK: - 本地查重与系统残留（0 AI / 0 永久删除）

/// 查重与残留整理：重复文件移入 `重复文件/`、系统残留移入 `系统残留/`。
///
/// 为什么不是删除：PLAN 第 0 节红线 11「永久禁永久删除」；移动到子目录既满足清理诉求，
/// 又保证整批一次 ⌘Z 就能全部恢复。副作用是用户能看到「重复文件」文件夹并自行处置。
enum FFLocalDupJunkPlanner {

    /// 系统残留文件名（点号开头的一律算残留，这里只列额外特例）。
    static let junkNames: Set<String> = [".DS_Store", "Thumbs.db", "desktop.ini"]
    static let duplicateFolderName = "重复文件"
    static let junkFolderName = "系统残留"

    /// 生成计划。第一个出现的（按名字排序）副本保留在原处，其余移入 `重复文件/`。
    static func plan(directory: URL,
                            entries: [FileEntry],
                            fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> FFOrganizePlanDiff {
        var items: [FFPlanOperationItem] = []
        var skipped: [FFOrganizeConflict] = []
        let root = directory.path

        // 1. 系统残留：隐藏文件里只有点名的那几个 + 全部 dotfile 前缀的系统文件。
        let junkEntries = entries.filter { entry in
            guard !entry.isDirectory else { return false }
            let name = entry.name
            if junkNames.contains(name) { return true }
            return name.hasPrefix("._")
        }
        let junkDir = (root as NSString).appendingPathComponent(junkFolderName)
        for entry in junkEntries {
            let target = (junkDir as NSString).appendingPathComponent(entry.name)
            if fileExists(target) {
                skipped.append(FFOrganizeConflict(fileName: entry.name, targetDirectory: junkDir))
            } else {
                items.append(FFPlanOperationItem(operation: .move,
                                                 sourcePath: entry.path,
                                                 targetPath: target,
                                                 note: "系统残留"))
            }
        }

        // 2. 内容重复：按字节哈希分组，同组保留第一份。
        var buckets: [String: [FileEntry]] = [:]
        var sizes: [UInt64: [FileEntry]] = [:]
        let ignored = Set(junkEntries.map(\.path))
        for entry in entries where !entry.isDirectory && !ignored.contains(entry.path) {
            if Task.isCancelled { break }
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.path),
                  let size = attrs[.size] as? NSNumber, size.uint64Value > 0 else { continue }
            sizes[size.uint64Value, default: []].append(entry)
        }
        for group in sizes.values where group.count > 1 {
            for entry in group {
                if Task.isCancelled { break }
                guard let digest = contentDigest(ofPath: entry.path) else { continue }
                buckets[digest, default: []].append(entry)
            }
        }
        let dupDir = (root as NSString).appendingPathComponent(duplicateFolderName)
        for (_, group) in buckets.sorted(by: { $0.key < $1.key }) where group.count > 1 {
            let ordered = group.sorted { $0.name < $1.name }
            for entry in ordered.dropFirst() {
                let target = (dupDir as NSString).appendingPathComponent(entry.name)
                if fileExists(target) {
                    skipped.append(FFOrganizeConflict(fileName: entry.name, targetDirectory: dupDir))
                } else {
                    items.append(FFPlanOperationItem(operation: .move,
                                                     sourcePath: entry.path,
                                                     targetPath: target,
                                                     note: "与 \(ordered[0].name) 内容相同"))
                }
            }
        }

        return FFOrganizePlanDiff(engine: .localRule, items: items, skipped: skipped)
    }

    /// 单独枚举系统残留（隐藏文件），因为 `FFOrganizePlanner.candidates` 有意排除点号文件，
    /// 直接复用它的输出会让「清理系统残留」永远拿不到候选。
    static func junkEntries(in directory: URL,
                            fileManager: FileManager = .default) -> [FileEntry] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names
            .filter { name in
                junkNames.contains(name) || name.hasPrefix("._")
            }
            .sorted()
            .compactMap { name -> FileEntry? in
                let path = (directory.path as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
                    return nil
                }
                let attrs = try? fileManager.attributesOfItem(atPath: path)
                let modified = (attrs?[.modificationDate] as? Date) ?? Date()
                return FileEntry(path: path, name: name, isDirectory: false, modificationDate: modified)
            }
    }

    /// 流式 SHA-256（大文件不整读进内存）。读不到返回 nil，不猜测。
    static func contentDigest(ofPath path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            if Task.isCancelled { return nil }
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
