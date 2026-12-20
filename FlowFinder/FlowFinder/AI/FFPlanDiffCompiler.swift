import Foundation

// MARK: - v0.8.1 Phase 5 · Task 5.2 · 确定性 Plan-Diff 编译器与安全门
//
// 纪律（架构文档 §4.3 / PLAN 2.5）：
// 1. 任何来源的计划（本地规则 / 本地 AI / 第三方 API）都必须先过本编译器校验；
// 2. 操作类型白名单只有 move / copy / rename / addTag / mkdir，出现 delete / permanentDelete / shell 立即整单拒绝；
// 3. 归一化路径必须严格落在 allowedRoot 之内，防 ../ 路径穿越（与 Rust path_guard.rs 同口径）；
// 4. 校验通过的计划仍需在 FFOrganizeSheet 逐行展示，用户点「确认执行」才落盘；
// 5. 任何计划都不允许永久删除 —— 只允许移动到可撤销的目录。

/// 计划内的单个操作类型。
enum FFPlanOperation: String, Equatable, CaseIterable {
    case move
    case copy
    case rename
    case addTag
    case mkdir
    /// 以下三种是「必须整单拒绝」的破坏性操作，只为识别与报错而存在。
    case delete
    case permanentDelete
    case shell

    /// 白名单：只有这五种允许落盘。
    var isWhitelisted: Bool {
        switch self {
        case .move, .copy, .rename, .addTag, .mkdir:
            return true
        case .delete, .permanentDelete, .shell:
            return false
        }
    }

    var displayName: String {
        switch self {
        case .move:
            return "移动"
        case .copy:
            return "复制"
        case .rename:
            return "重命名"
        case .addTag:
            return "打标签"
        case .mkdir:
            return "新建文件夹"
        case .delete:
            return "删除"
        case .permanentDelete:
            return "永久删除"
        case .shell:
            return "执行命令"
        }
    }
}

/// Plan-Diff 里的一行。
struct FFPlanOperationItem: Equatable {
    let operation: FFPlanOperation
    let sourcePath: String
    let targetPath: String
    let note: String

    init(operation: FFPlanOperation,
                sourcePath: String,
                targetPath: String,
                note: String = "") {
        self.operation = operation
        self.sourcePath = sourcePath
        self.targetPath = targetPath
        self.note = note
    }

    /// 清单第一列：源文件名（mkdir 时取目标目录名）。
    var displayName: String {
        let path = sourcePath.isEmpty ? targetPath : sourcePath
        return (path as NSString).lastPathComponent
    }

    /// 清单第二列：目标路径的最后一段（相对展示，绝对路径太长）。
    var displayTarget: String {
        guard !targetPath.isEmpty else { return note }
        return (targetPath as NSString).lastPathComponent
    }

    /// 清单第三列：操作名（移动 / 重命名 …）。
    var operationTitle: String { operation.displayName }
}

/// 完整计划：操作行 + 被跳过的重名项 + 执行引擎。
struct FFOrganizePlanDiff: Equatable {
    let engine: FFOrganizeExecutionEngine
    var items: [FFPlanOperationItem]
    var skipped: [FFOrganizeConflict]

    init(engine: FFOrganizeExecutionEngine = .localRule,
                items: [FFPlanOperationItem] = [],
                skipped: [FFOrganizeConflict] = []) {
        self.engine = engine
        self.items = items
        self.skipped = skipped
    }

    var isEmpty: Bool { items.isEmpty && skipped.isEmpty }

    var summaryText: String {
        if isEmpty { return "没有可整理的文件" }
        var text = "\(items.count) 项操作"
        if !skipped.isEmpty { text += " · \(skipped.count) 项重名跳过" }
        return text
    }

    var engineText: String {
        switch engine {
        case .localRule:
            return "本地规则 · 0 Token"
        case .localAI:
            return "本地 AI"
        case .thirdPartyAPI:
            return "第三方 AI"
        }
    }

    /// 由既有本地规则计划转换（FFOrganizePlanner 的全部产出都走这里进安全门）。
    static func from(_ plan: FFOrganizePlan,
                            engine: FFOrganizeExecutionEngine = .localRule) -> FFOrganizePlanDiff {
        let items = plan.moves.map {
            FFPlanOperationItem(operation: .move,
                                sourcePath: $0.sourcePath,
                                targetPath: $0.targetPath)
        }
        return FFOrganizePlanDiff(engine: engine, items: items, skipped: plan.conflicts)
    }

    /// 回落到既有执行器能吃的结构：只取 move 项（copy / rename / mkdir 的执行走后续 Task）。
    func legacyPlan() -> FFOrganizePlan {
        let moves = items.compactMap { item -> FFOrganizeMove? in
            guard item.operation == .move || item.operation == .rename else { return nil }
            return FFOrganizeMove(sourcePath: item.sourcePath,
                                  fileName: (item.targetPath as NSString).lastPathComponent,
                                  targetDirectory: (item.targetPath as NSString).deletingLastPathComponent)
        }
        return FFOrganizePlan(moves: moves, conflicts: skipped)
    }
}

/// 安全门拒绝原因（全部给人话，便于直接展示在 sheet 里）。
enum FFPlanDiffError: Error, Equatable {
    case emptyAllowedRoot
    case relativeAllowedRoot(String)
    case disallowedOperation(operation: FFPlanOperation, source: String)
    case pathEscapesRoot(path: String, root: String)
    case relativePath(String)
    case pathTraversal(String)
    case emptyPath

    var localizedMessage: String {
        switch self {
        case .emptyAllowedRoot:
            return "allowedRoot 不能为空"
        case .relativeAllowedRoot(let path):
            return "allowedRoot 必须是绝对路径：\(path)"
        case .disallowedOperation(let operation, let source):
            return "计划包含被禁止的操作「\(operation.displayName)」（\(source)），整单已拒绝"
        case .pathEscapesRoot(let path, let root):
            return "路径越权：\(path) 不在 \(root) 之内，整单已拒绝"
        case .relativePath(let path):
            return "计划里的路径必须是绝对路径：\(path)"
        case .pathTraversal(let path):
            return "计划里的路径含 .. 穿越片段：\(path)，整单已拒绝"
        case .emptyPath:
            return "计划里的路径为空，整单已拒绝"
        }
    }
}

enum FFPlanDiffCompiler {

    /// 逐条校验：操作类型白名单 + 归一化路径严格在 allowedRoot 内。
    /// 任一条不合规立即抛错（整单拒绝，不做部分执行）。
    static func validate(_ diff: FFOrganizePlanDiff, allowedRoot: URL) throws -> FFOrganizePlanDiff {
        let rootRaw = allowedRoot.path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rootRaw.isEmpty else { throw FFPlanDiffError.emptyAllowedRoot }
        guard rootRaw.hasPrefix("/") else { throw FFPlanDiffError.relativeAllowedRoot(rootRaw) }
        let root = URL(fileURLWithPath: rootRaw).standardizedFileURL

        for item in diff.items {
            guard item.operation.isWhitelisted else {
                throw FFPlanDiffError.disallowedOperation(operation: item.operation, source: item.sourcePath)
            }
            // mkdir 只校验目标目录；其余操作源与目标都要校验。
            if item.operation != .mkdir {
                let source = try normalize(item.sourcePath)
                guard isContained(source, in: root) else {
                    throw FFPlanDiffError.pathEscapesRoot(path: item.sourcePath, root: root.path)
                }
            }
            if !item.targetPath.isEmpty {
                let target = try normalize(item.targetPath)
                guard isContained(target, in: root) else {
                    throw FFPlanDiffError.pathEscapesRoot(path: item.targetPath, root: root.path)
                }
            }
        }
        return diff
    }

    /// 归一化：必须绝对路径、不含 .. 段，随后 standardized（消解 // 与 .）。
    static func normalize(_ path: String) throws -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FFPlanDiffError.emptyPath }
        guard trimmed.hasPrefix("/") else { throw FFPlanDiffError.relativePath(trimmed) }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true)
        if parts.contains(where: { $0 == ".." }) {
            throw FFPlanDiffError.pathTraversal(trimmed)
        }
        return URL(fileURLWithPath: trimmed).standardizedFileURL
    }

    /// 按路径分量比较，避免 /root 误判为包含 /root2 这种前缀假阳性。
    static func isContained(_ url: URL, in root: URL) -> Bool {
        let target = url.standardizedFileURL.pathComponents
        let base = root.standardizedFileURL.pathComponents
        guard target.count >= base.count else { return false }
        return Array(target.prefix(base.count)) == base
    }
}
