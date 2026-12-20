import Foundation

/// v0.8.1 Task 4.2 · 目录同步比对的 Swift 侧模型与桥接。
///
/// Rust `ff_folder_sync_diff` 只返回 JSON，本文件把它解成强类型并给出
/// 「预演计划」所需的判定。**不做写操作**：真正的同步由调用方在用户确认后执行。

// MARK: - 状态

/// 与 Rust `SyncStatus` 一一对应（字符串必须在两侧保持一致）。
enum FFSyncStatus: String, Equatable {
    case leftOnly = "left_only"
    case rightOnly = "right_only"
    case leftNewer = "left_newer"
    case rightNewer = "right_newer"
    case sizeOrTypeMismatch = "size_or_type_mismatch"
    case identical = "identical"

    /// 本地化文案（UI 直接显示）。
    var displayName: String {
        switch self {
        case .leftOnly: return "仅左侧"
        case .rightOnly: return "仅右侧"
        case .leftNewer: return "左侧较新"
        case .rightNewer: return "右侧较新"
        case .sizeOrTypeMismatch: return "内容或类型不同"
        case .identical: return "一致"
        }
    }

    /// 同步时是否需要动作。
    var needsAction: Bool { self != .identical }
}

// MARK: - 条目与摘要

struct FFSyncDiffEntry: Equatable {
    let relativePath: String
    let status: FFSyncStatus
    let leftSize: Int64?
    let rightSize: Int64?
    let isDirectory: Bool
}

struct FFSyncSummary: Equatable {
    let leftOnly: Int
    let rightOnly: Int
    let leftNewer: Int
    let rightNewer: Int
    let mismatch: Int
    let identical: Int

    /// 需要动作的总数（Rust 侧已算好，这里作为交叉校验）。
    var actionableCount: Int { leftOnly + rightOnly + leftNewer + rightNewer + mismatch }

    /// 顶部一行摘要文案（UI 直接用）。
    var summaryText: String {
        var parts: [String] = []
        if leftOnly > 0 { parts.append("\(leftOnly) 仅左侧") }
        if rightOnly > 0 { parts.append("\(rightOnly) 仅右侧") }
        if leftNewer > 0 { parts.append("\(leftNewer) 左侧较新") }
        if rightNewer > 0 { parts.append("\(rightNewer) 右侧较新") }
        if mismatch > 0 { parts.append("\(mismatch) 冲突") }
        if parts.isEmpty { return "两侧完全一致（\(identical) 项）" }
        return parts.joined(separator: " · ")
    }
}

struct FFSyncDiff: Equatable {
    let entries: [FFSyncDiffEntry]
    let summary: FFSyncSummary
}

enum FFSyncError: Error, LocalizedError {
    case ffiFailed(String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .ffiFailed(let msg): return "目录比对失败：\(msg)"
        case .decodeFailed(let msg): return "目录比对结果无法解析：\(msg)"
        }
    }
}

// MARK: - 桥接

enum FFFolderSyncService {

    /// 比对两个目录树。
    /// - Returns: 解析后的差异 + 摘要；Rust 报错或 JSON 结构不符时抛 `FFSyncError`。
    static func diff(left: String, right: String) throws -> FFSyncDiff {
        let raw: String? = left.withCString { cLeft in
            right.withCString { cRight in
                guard let ptr = ff_folder_sync_diff(cLeft, cRight) else { return nil }
                defer { ff_free_string(ptr) }
                return String(cString: ptr)
            }
        }
        guard let raw else {
            throw FFSyncError.ffiFailed(CoreBridge.shared.getLastError())
        }
        return try decode(raw)
    }

    /// 纯解析（单测直接喂 JSON，不经过 FFI）。
    static func decode(_ json: String) throws -> FFSyncDiff {
        guard let data = json.data(using: .utf8) else {
            throw FFSyncError.decodeFailed("JSON 不是 UTF-8")
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FFSyncError.decodeFailed("顶层不是对象")
        }
        guard let rawEntries = root["entries"] as? [[String: Any]] else {
            throw FFSyncError.decodeFailed("缺少 entries 数组")
        }
        var entries: [FFSyncDiffEntry] = []
        entries.reserveCapacity(rawEntries.count)
        for raw in rawEntries {
            guard let path = raw["relative_path"] as? String else {
                throw FFSyncError.decodeFailed("条目缺少 relative_path")
            }
            guard let statusRaw = raw["status"] as? String,
                  let status = FFSyncStatus(rawValue: statusRaw) else {
                throw FFSyncError.decodeFailed("条目 \(path) 的 status 不认识：\(String(describing: raw["status"]))")
            }
            entries.append(FFSyncDiffEntry(
                relativePath: path,
                status: status,
                leftSize: (raw["left_size"] as? NSNumber)?.int64Value,
                rightSize: (raw["right_size"] as? NSNumber)?.int64Value,
                isDirectory: (raw["is_directory"] as? Bool) ?? false))
        }
        guard let rawSummary = root["summary"] as? [String: Any] else {
            throw FFSyncError.decodeFailed("缺少 summary")
        }
        func int(_ key: String) -> Int { (rawSummary[key] as? NSNumber)?.intValue ?? 0 }
        let summary = FFSyncSummary(leftOnly: int("left_only"),
                                    rightOnly: int("right_only"),
                                    leftNewer: int("left_newer"),
                                    rightNewer: int("right_newer"),
                                    mismatch: int("mismatch"),
                                    identical: int("identical"))
        // 交叉校验：Rust 的 actionable 必须等于摘要各项之和，否则说明两侧口径漂了。
        if let actionable = (root["actionable"] as? NSNumber)?.intValue,
           actionable != summary.actionableCount {
            throw FFSyncError.decodeFailed(
                "actionable(\(actionable)) 与摘要合计(\(summary.actionableCount)) 不一致")
        }
        return FFSyncDiff(entries: entries, summary: summary)
    }

    /// 预演计划：只留需要动作的项（`identical` 过滤掉）。
    static func actionableEntries(_ diff: FFSyncDiff) -> [FFSyncDiffEntry] {
        diff.entries.filter { $0.status.needsAction }
    }

    // MARK: - 执行同步（写盘）

    /// 同步方向（服务层口径，与视图里的分段控件一一对应）。
    ///
    /// 视图侧的 `FFFolderSyncSwiftUIView.SyncDirection` 是 UI 枚举（带 title / 图标），
    /// 这里是执行口径。两者在视图里显式映射，避免服务层反向依赖 SwiftUI。
    enum SyncDirection: String {
        case leftToRight, bidirectional, rightToLeft

        var includesLeftToRight: Bool { self != .rightToLeft }
        var includesRightToLeft: Bool { self != .leftToRight }
    }

    /// 一次同步执行的结果。
    struct ExecuteResult: Equatable {
        /// 真正写成功的条目数。
        var applied: Int = 0
        /// 跳过的条目数（目标已是最新 / 冲突且方向不允许覆盖）。
        var skipped: Int = 0
        /// 失败条目与原因（逐条保留，绝不合并成一句「同步失败」）。
        var failures: [(path: String, message: String)] = []

        static func == (lhs: ExecuteResult, rhs: ExecuteResult) -> Bool {
            lhs.applied == rhs.applied && lhs.skipped == rhs.skipped
                && lhs.failures.count == rhs.failures.count
                && lhs.failures.map(\.path) == rhs.failures.map(\.path)
        }
    }

    /// 按方向把一个目录树写向另一个。
    ///
    /// **为什么必须真写**：底坞上的「执行同步」是用户唯一会按的那颗钮。
    /// Wave 1 把它接成 `refreshWindowDock()` —— 按下去界面刷一下、文件一个都没动，
    /// 这是最坏的一种假动作（用户以为已经同步完成，实际两侧仍不一致）。
    ///
    /// 本方法只做**可预测的最小动作集**：
    /// - `.leftOnly` 且要求左→右时：把左侧文件复制到右侧；
    /// - `.rightOnly` 且要求右→左时：把右侧文件复制到左侧；
    /// - `leftNewer` / `rightNewer` / `mismatch`：**不自动覆盖**，计入 `skipped`。
    ///   覆盖他人数据是不可逆操作，必须由用户在卡内逐条确认。
    ///
    /// 目录条目会被跳过（目录由其中的文件各自复制时自然建立）。
    /// - Parameters:
    ///   - diff: 最近一次比对结果（调用方保证是当前两侧目录的）。
    ///   - left: 左侧根目录绝对路径。
    ///   - right: 右侧根目录绝对路径。
    ///   - direction: 同步方向（`.bidirectional` 视为两侧互相补齐）。
    static func execute(_ diff: FFSyncDiff,
                        left: String,
                        right: String,
                        direction: FFFolderSyncService.SyncDirection) -> ExecuteResult {
        var result = ExecuteResult()
        let fm = FileManager.default
        let leftRoot = URL(fileURLWithPath: left, isDirectory: true)
        let rightRoot = URL(fileURLWithPath: right, isDirectory: true)
        let a = leftRoot.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let b = rightRoot.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard !a.starts(with: b), !b.starts(with: a) else {
            result.failures.append((path: right, message: "同步目录不得相同或嵌套"))
            return result
        }

        func copy(from srcRoot: URL, to dstRoot: URL, entry: FFSyncDiffEntry) {
            let src = srcRoot.appendingPathComponent(entry.relativePath)
            let dst = dstRoot.appendingPathComponent(entry.relativePath)
            do {
                // 目标目录先建出来（父级可能还不存在）。
                let parent = dst.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                if fm.fileExists(atPath: dst.path) {
                    // 已存在但状态不是「一致」—— 归 skipped，绝不静默删对方文件。
                    result.skipped += 1
                    return
                }
                if entry.isDirectory {
                    guard try src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                        throw CocoaError(.fileReadNoSuchFile)
                    }
                    try fm.createDirectory(at: dst, withIntermediateDirectories: false)
                } else {
                    try fm.copyItem(at: src, to: dst)
                }
                result.applied += 1
            } catch {
                result.failures.append((path: entry.relativePath,
                                        message: error.localizedDescription))
            }
        }

        for entry in actionableEntries(diff).sorted(by: { $0.relativePath < $1.relativePath }) {
            switch entry.status {
            case .leftOnly:
                if direction.includesLeftToRight {
                    copy(from: leftRoot, to: rightRoot, entry: entry)
                } else {
                    result.skipped += 1
                }
            case .rightOnly:
                if direction.includesRightToLeft {
                    copy(from: rightRoot, to: leftRoot, entry: entry)
                } else {
                    result.skipped += 1
                }
            case .identical:
                break
            case .leftNewer, .rightNewer, .sizeOrTypeMismatch:
                // 覆盖类动作一律留给人：无预览地覆盖对方版本不可逆。
                result.skipped += 1
            }
        }
        return result
    }
}
