import Foundation

/// v0.8.1 Task 4.2 · 原生归档（zip）的 Swift 侧模型与桥接。
///
/// Rust 侧 `ff_archive_list` / `ff_archive_create` 负责真正的读写；本文件只做
/// JSON 解析、参数校验与错误翻译。零解压列出依赖 Rust 只读中央目录。

// MARK: - 条目

struct FFArchiveEntry: Equatable {
    /// 包内路径（`/` 分隔）。
    let name: String
    /// 未压缩大小（字节）。
    let size: UInt64
    let isDirectory: Bool

    /// 末段文件名（UI 显示用）。
    var displayName: String { (name as NSString).lastPathComponent }
}

enum FFArchiveError: Error, LocalizedError {
    case ffiFailed(String)
    case decodeFailed(String)
    case emptySources

    var errorDescription: String? {
        switch self {
        case .ffiFailed(let msg): return "归档操作失败：\(msg)"
        case .decodeFailed(let msg): return "归档结果无法解析：\(msg)"
        case .emptySources: return "没有要打包的文件"
        }
    }
}

// MARK: - 桥接

enum FFArchiveService {

    /// 零解压列出 zip 内容。
    static func list(zipPath: String) throws -> [FFArchiveEntry] {
        let raw: String? = zipPath.withCString { cPath in
            guard let ptr = ff_archive_list(cPath) else { return nil }
            defer { ff_free_string(ptr) }
            return String(cString: ptr)
        }
        guard let raw else {
            throw FFArchiveError.ffiFailed(CoreBridge.shared.getLastError())
        }
        return try decodeList(raw)
    }

    /// 纯解析（单测直接喂 JSON）。
    static func decodeList(_ json: String) throws -> [FFArchiveEntry] {
        guard let data = json.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw FFArchiveError.decodeFailed("顶层不是对象数组")
        }
        return try array.map { raw in
            guard let name = raw["name"] as? String else {
                throw FFArchiveError.decodeFailed("条目缺少 name")
            }
            let size = (raw["size"] as? NSNumber)?.uint64Value ?? 0
            return FFArchiveEntry(name: name,
                                  size: size,
                                  isDirectory: (raw["is_directory"] as? Bool) ?? false)
        }
    }

    /// 打包若干路径。
    /// - Parameters:
    ///   - sources: 绝对路径列表（文件或目录；目录递归并保留相对结构）。
    ///   - destination: 输出 zip 路径（已存在会被覆盖）。
    /// - Returns: 写入的文件条目数。
    @discardableResult
    static func create(sources: [String], destination: String) throws -> Int {
        guard !sources.isEmpty else { throw FFArchiveError.emptySources }
        guard let payload = try? JSONSerialization.data(withJSONObject: sources),
              let sourcesJSON = String(data: payload, encoding: .utf8) else {
            throw FFArchiveError.decodeFailed("sources 无法编码成 JSON")
        }
        let result: Int32 = sourcesJSON.withCString { cSources in
            destination.withCString { cDest in
                ff_archive_create(cSources, cDest)
            }
        }
        guard result >= 0 else {
            throw FFArchiveError.ffiFailed(CoreBridge.shared.getLastError())
        }
        return Int(result)
    }

    /// T04（Plan 07）· 整包解压（右键「解压到此处 / 解压到文件夹」）。
    /// - Parameters:
    ///   - zipPath: 源 zip 绝对路径。
    ///   - destinationDirectory: 目标目录（不存在会由 Rust 侧创建）。
    /// - Returns: 解出的文件数。
    ///
    /// 安全边界在 Rust 侧：任何含 `..` / 绝对路径的条目都会让整包返回 Err（不部分解压），
    /// 因此这里不需要（也不应该）再做一次条目级过滤 —— 两处各写一套判断只会出偏差。
    @discardableResult
    static func extract(zipPath: String, destinationDirectory: String) throws -> Int {
        let result: Int32 = zipPath.withCString { cZip in
            destinationDirectory.withCString { cDest in
                ff_archive_extract(cZip, cDest)
            }
        }
        guard result >= 0 else {
            throw FFArchiveError.ffiFailed(CoreBridge.shared.getLastError())
        }
        return Int(result)
    }

    /// T04：压缩目标名（单选取源名，多选固定「归档」），冲突递增 ` 2` / ` 3`。
    ///
    /// 为什么单选不带「副本」字样：用户对 `foo.txt` 点「压缩为 ZIP」，期望得到的名字是
    /// `foo.zip` 而不是 `foo 副本.zip` —— 那里的语义是「变成一个包」，不是「复制一份」。
    static func suggestedCompressTarget(sources: [String],
                                        inDirectory dir: String,
                                        existingNames: Set<String>) -> String {
        let base: String
        if sources.count == 1 {
            let name = (sources[0] as NSString).lastPathComponent
            let stem = (name as NSString).deletingPathExtension
            base = stem.isEmpty ? "归档" : stem
        } else {
            base = "归档"
        }
        return FFDuplicateNaming.nextAvailableZipName(base: base, existingNames: existingNames)
    }

    /// T04：解压目标文件夹名（去掉 `.zip`，冲突递增 ` 2` / ` 3`）。
    ///
    /// 用 `nextAvailableName(isDirectory: true)` 复用同一套递增规则，
    /// 避免出现「压缩走一套递增、解压又走另一套」的双口径。
    static func suggestedExtractFolderName(forZipName zipName: String,
                                          existingNames: Set<String>) -> String {
        let name = (zipName as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let base = stem.isEmpty ? "解压结果" : stem
        // 不冲突时直接用包名（`pkg.zip` → `pkg`），只有已存在才走「副本 / 副本 2」递增 ——
        // `nextAvailableName` 的第一档恒加后缀，直接套用会得到毫无意义的 `pkg 副本`。
        if !existingNames.contains(base) { return base }
        return FFDuplicateNaming.nextAvailableName(for: base,
                                                  isDirectory: true,
                                                  existingNames: existingNames)
    }

    /// Drop Stack 一键打包的默认文件名（`DropStack-yyyyMMdd-HHmm.zip`）。
    static func suggestedZipName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return "DropStack-\(formatter.string(from: date)).zip"
    }
}