import Darwin
import Foundation

/// 智能文件夹的搜索条件集合。
///
/// 语义：不同条件之间为 AND；`extensions` 内部为 OR；`tags` 为 AND（全部命中）。
/// 所有字段都是可选/可空，空条件表示「不过滤」。
struct SmartFolderCriteria: Equatable {
    var nameContains: String?
    var extensions: [String]?
    var minSize: UInt64?
    var maxSize: UInt64?
    var modifiedAfter: Date?
    var modifiedBefore: Date?
    var tags: [String]

    init(nameContains: String? = nil, extensions: [String]? = nil,
         minSize: UInt64? = nil, maxSize: UInt64? = nil,
         modifiedAfter: Date? = nil, modifiedBefore: Date? = nil,
         tags: [String] = []) {
        self.nameContains = nameContains
        self.extensions = extensions
        self.minSize = minSize
        self.maxSize = maxSize
        self.modifiedAfter = modifiedAfter
        self.modifiedBefore = modifiedBefore
        self.tags = tags
    }

    /// 归一化后的扩展名：去掉前导点、转小写、去空。
    var normalizedExtensions: [String] {
        (extensions ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
            .filter { !$0.isEmpty }
    }
}

/// 一个 `.savedSearch` 智能文件夹：文件位置 + 显示名 + 条件。
struct SmartFolder: Equatable {
    let url: URL
    var name: String
    var criteria: SmartFolderCriteria
}

/// 条件 → Spotlight `NSPredicate` / Finder `RawQuery` 字符串。
enum SmartFolderQuery {
    static func predicate(for criteria: SmartFolderCriteria) -> NSPredicate {
        var parts: [NSPredicate] = []

        if let text = criteria.nameContains?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            parts.append(NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", text))
        }

        let extensions = criteria.normalizedExtensions
        if !extensions.isEmpty {
            let matches = extensions.map {
                NSPredicate(format: "kMDItemFSName ENDSWITH[cd] %@", ".\($0)")
            }
            let anyExtension = NSCompoundPredicate(orPredicateWithSubpredicates: matches)
            // 后缀匹配会命中同名文件夹；扩展名筛选只应返回文件。
            let notFolder = NSPredicate(format: "kMDItemContentType != %@", "public.folder")
            parts.append(NSCompoundPredicate(andPredicateWithSubpredicates: [anyExtension, notFolder]))
        }

        if let min = criteria.minSize {
            parts.append(NSPredicate(format: "kMDItemFSSize >= %@", NSNumber(value: min)))
        }
        if let max = criteria.maxSize {
            parts.append(NSPredicate(format: "kMDItemFSSize <= %@", NSNumber(value: max)))
        }
        if let after = criteria.modifiedAfter {
            parts.append(NSPredicate(format: "kMDItemFSContentChangeDate >= %@", after as NSDate))
        }
        if let before = criteria.modifiedBefore {
            parts.append(NSPredicate(format: "kMDItemFSContentChangeDate <= %@", before as NSDate))
        }
        for tag in criteria.tags where !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(NSPredicate(format: "kMDItemUserTags CONTAINS[cd] %@", tag))
        }

        return parts.isEmpty ? NSPredicate(value: true) : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// Finder/Spotlight 查询串（`.savedSearch` 的 `RawQuery`）。
    static func rawQuery(for criteria: SmartFolderCriteria) -> String {
        var parts: [String] = []

        if let text = criteria.nameContains?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            parts.append("kMDItemFSName == \"*\(text)*\"cd")
        }
        for ext in criteria.normalizedExtensions {
            parts.append("kMDItemFSName == \"*.\(ext)\"cd")
        }
        if let min = criteria.minSize { parts.append("kMDItemFSSize >= \(min)") }
        if let max = criteria.maxSize { parts.append("kMDItemFSSize <= \(max)") }
        if let after = criteria.modifiedAfter {
            parts.append("kMDItemFSContentChangeDate >= $time.iso(\(iso(after)))")
        }
        if let before = criteria.modifiedBefore {
            parts.append("kMDItemFSContentChangeDate <= $time.iso(\(iso(before)))")
        }
        for tag in criteria.tags where !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("kMDItemUserTags == \"\(tag)\"")
        }

        return parts.isEmpty ? "false" : parts.joined(separator: " && ")
    }

    /// `rawQuery(for:)` 的逆过程（best-effort）：外部 Finder 文件没有 `FlowFinderCriteria`
    /// sidecar 时，从 RawQuery 字符串恢复可识别的条件；无法识别的子句静默忽略。
    static func criteria(fromRawQuery raw: String) -> SmartFolderCriteria {
        var criteria = SmartFolderCriteria()
        for clause in raw.components(separatedBy: " && ") {
            let part = clause.trimmingCharacters(in: .whitespaces)
            guard !part.isEmpty else { continue }

            if let value = stringValue(in: part, key: "kMDItemFSName") {
                if value.hasPrefix("*") && value.hasSuffix("*") {
                    criteria.nameContains = String(value.dropFirst().dropLast())
                } else if value.hasPrefix("*."), value.count > 2 {
                    criteria.extensions = (criteria.extensions ?? []) + [String(value.dropFirst(2))]
                }
            } else if let value = stringValue(in: part, key: "kMDItemUserTags") {
                criteria.tags.append(value)
            } else if let number = numberValue(in: part, key: "kMDItemFSSize", op: ">=") {
                criteria.minSize = number
            } else if let number = numberValue(in: part, key: "kMDItemFSSize", op: "<=") {
                criteria.maxSize = number
            } else if let date = dateValue(in: part, op: ">=") {
                criteria.modifiedAfter = date
            } else if let date = dateValue(in: part, op: "<=") {
                criteria.modifiedBefore = date
            }
        }
        return criteria
    }

    // MARK: - RawQuery parsing helpers

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func date(fromISO string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }

    /// 解析 `KEY == "value"cd` / `KEY == "value"`，返回去引号、去掉 `cd` 后缀的值。
    private static func stringValue(in clause: String, key: String) -> String? {
        let prefix = "\(key) == "
        guard clause.hasPrefix(prefix) else { return nil }
        var value = String(clause.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        if value.hasSuffix("cd") { value = String(value.dropLast(2)) }
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value.isEmpty ? nil : value
    }

    private static func numberValue(in clause: String, key: String, op: String) -> UInt64? {
        let prefix = "\(key) \(op) "
        guard clause.hasPrefix(prefix) else { return nil }
        return UInt64(clause.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces))
    }

    private static func dateValue(in clause: String, op: String) -> Date? {
        let prefix = "kMDItemFSContentChangeDate \(op) $time.iso("
        guard clause.hasPrefix(prefix), clause.hasSuffix(")") else { return nil }
        let inner = String(clause.dropFirst(prefix.count).dropLast())
        return date(fromISO: inner)
    }
}

/// `.savedSearch` 的读写。
///
/// 结构以真实 Finder 样本为准（`~/Library/Saved Searches/*.savedSearch`、Finder.app canned search）：
/// `CompatibleVersion`(Int)、`RawQuery`(String)、`RawQueryDict`、`SearchCriteria`、
/// `SuggestedAttributes`、`ViewSettings`。本 App 额外写入 `FlowFinderCriteria` sidecar
/// （Finder 会忽略未知键），用于无损回读 `criteria` 与显示名。
///
/// Finder 真机验证（2026-10-30）：只有 **XML plist** + 32 字节 `com.apple.FinderInfo`
/// （byte[9] = 0x10）才会被识别为智能文件夹；binary plist 或无 FinderInfo 会被当作普通文件。
enum SavedSearchCodec {
    static let flowFinderCriteriaKey = "FlowFinderCriteria"

    static func write(_ folder: SmartFolder, to url: URL) throws {
        let query = SmartFolderQuery.rawQuery(for: folder.criteria)
        let plist: [String: Any] = [
            "CompatibleVersion": 1,
            "RawQuery": query,
            "RawQueryDict": [
                "FinderFilesOnly": true,
                "RawQuery": query,
                "SearchScopes": ["kMDQueryScopeComputer"],
                "UserFilesOnly": true,
            ],
            "SearchCriteria": [
                "CurrentFolderPath": ["/Users"],
                "FXScope": 1_396_925_814,
                "FXScopeArrayOfPaths": ["kMDQueryScopeComputer"],
            ],
            "SuggestedAttributes": [],
            "ViewSettings": [
                "WindowState": [
                    "ContainerShowSidebar": true,
                    "ShowSidebar": true,
                    "ShowStatusBar": true,
                    "ShowTabView": false,
                    "ShowToolbar": true,
                ],
            ],
            flowFinderCriteriaKey: sidecar(for: folder),
        ]
        // Finder 真机验证：必须是 XML plist；binary plist 会被当作普通文件（标题带扩展名、0 项）。
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
        applyFinderInfo(to: url)
    }

    /// Finder 用 32 字节 `com.apple.FinderInfo` 识别 `.savedSearch`（byte[9] = 0x10，即 kIsSavedSearch 位）。
    /// 缺失时 Finder 会把文件当普通文档打开（标题带扩展名、0 项）。
    private static func applyFinderInfo(to url: URL) {
        var info = [UInt8](repeating: 0, count: 32)
        info[9] = 0x10
        info.withUnsafeBytes { buffer in
            _ = setxattr(url.path, "com.apple.FinderInfo", buffer.baseAddress, buffer.count, 0, 0)
        }
    }

    static func read(url: URL) -> SmartFolder? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any]
        else { return nil }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        if let sidecar = dict[flowFinderCriteriaKey] as? [String: Any] {
            let name = (sidecar["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
            return SmartFolder(url: url, name: name, criteria: criteria(fromSidecar: sidecar))
        }

        // 外部 Finder 创建的智能文件夹：只能从 RawQuery 尽力恢复条件，不猜测缺失字段。
        let raw = (dict["RawQuery"] as? String)
            ?? ((dict["RawQueryDict"] as? [String: Any])?["RawQuery"] as? String)
            ?? ""
        return SmartFolder(url: url, name: fallbackName, criteria: SmartFolderQuery.criteria(fromRawQuery: raw))
    }

    private static func sidecar(for folder: SmartFolder) -> [String: Any] {
        var dict: [String: Any] = ["name": folder.name, "tags": folder.criteria.tags]
        let criteria = folder.criteria
        if let value = criteria.nameContains { dict["nameContains"] = value }
        if let value = criteria.extensions { dict["extensions"] = value }
        if let value = criteria.minSize { dict["minSize"] = NSNumber(value: value) }
        if let value = criteria.maxSize { dict["maxSize"] = NSNumber(value: value) }
        if let value = criteria.modifiedAfter { dict["modifiedAfter"] = NSNumber(value: value.timeIntervalSince1970) }
        if let value = criteria.modifiedBefore { dict["modifiedBefore"] = NSNumber(value: value.timeIntervalSince1970) }
        return dict
    }

    private static func criteria(fromSidecar dict: [String: Any]) -> SmartFolderCriteria {
        SmartFolderCriteria(
            nameContains: dict["nameContains"] as? String,
            extensions: dict["extensions"] as? [String],
            minSize: (dict["minSize"] as? NSNumber)?.uint64Value,
            maxSize: (dict["maxSize"] as? NSNumber)?.uint64Value,
            modifiedAfter: (dict["modifiedAfter"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            modifiedBefore: (dict["modifiedBefore"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            tags: dict["tags"] as? [String] ?? []
        )
    }
}
