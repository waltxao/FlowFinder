import AppKit
import CoreServices
import Darwin
import Foundation

/// 智能文件夹的搜索条件集合。
///
/// 语义：不同条件之间为 AND；`extensions` 内部为 OR；`tags` 为 AND（全部命中）。
/// 空条件表示「不匹配任何文件」（predicate = 永不匹配的格式谓词、RawQuery = `false`），
/// 避免一个没有条件的智能文件夹列出整个卷。Task 3 的编辑器会拒绝保存空条件。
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
    /// 条件是否可无损回写。
    ///
    /// `true` = 本 App 写出的 sidecar 可读，或外部 `RawQuery` 的每个子句都被完整识别；
    /// `false` = 只解析出部分条件（例如 Finder 文件里混有本 App 不支持的子句）。
    /// 非无损文件夹只能原样搬动文件（重命名 = 字节级 move），不能走编辑/重写，
    /// 否则未识别的条件会被静默丢弃（C1）。
    let isLossless: Bool

    init(url: URL, name: String, criteria: SmartFolderCriteria, isLossless: Bool = true) {
        self.url = url
        self.name = name
        self.criteria = criteria
        self.isLossless = isLossless
    }
}

/// 智能文件夹的展示文案（纯函数，便于单测）。
///
/// 结果页/面包屑显示文件夹名与「智能」标记，绝不把 `.savedSearch` 文件名漏给用户（I5）。
enum SmartFolderDisplay {
    static let marker = "智能"

    /// 面包屑/大标题：`报表 · 智能`。
    static func headerTitle(_ folder: SmartFolder) -> String {
        headerTitle(name: folder.name)
    }

    static func headerTitle(name: String) -> String {
        "\(name) · \(marker)"
    }

    /// 面板大标题的唯一入口：智能文件夹用「名称 · 智能」，普通路径沿用卷名/末级目录名。
    ///
    /// `updatePaneUI` 不能直接按 `state.path.lastPathComponent` 取名——智能文件夹的
    /// `path` 是 `.savedSearch` 文件，会显示「报表.savedSearch」。纯函数便于回归。
    static func paneTitle(path: String, smartFolder: SmartFolder?) -> String {
        if let smartFolder {
            return headerTitle(smartFolder)
        }
        return path == "/" ? "Macintosh HD" : {
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? path : name
        }()
    }

    /// 详情栏等「目录消费者」的当前目录：智能文件夹的 `path` 是文件，
    /// 只能给出它所在的真实目录（图标/统计），绝不能把 `.savedSearch` 当目录传下去。
    static func detailsDirectoryPath(path: String, smartFolder: SmartFolder?) -> String {
        guard let smartFolder else { return path }
        return smartFolder.url.deletingLastPathComponent().path
    }
}

/// 条件 → Spotlight `NSPredicate` / Finder `RawQuery` 字符串。
enum SmartFolderQuery {
    /// 文件夹排除子句：Finder 的 `RawQueryDict.FinderFilesOnly` 只返回文件，
    /// 本 App 的查询必须显式排除 `public.folder`（I4）。predicate 与 RawQuery 都无条件带上，
    /// 而不是只在扩展名条件里——否则按名称/标签/大小的智能文件夹会把文件夹也列出来。
    static let folderExclusionKey = "kMDItemContentType"
    static let folderContentType = "public.folder"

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
            parts.append(NSCompoundPredicate(orPredicateWithSubpredicates: matches))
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
            // 精确等值：`kMDItemUserTags` 是数组属性，ANY 在本地求值时逐个元素比较；
            // 与 RawQuery 的 `==` 一致，避免 CONTAINS 把「工作台」当成「工作」。
            parts.append(NSPredicate(format: "ANY kMDItemUserTags == %@", tag))
        }

        // 空条件仍是「匹配不到任何文件」：不把排除文件夹当成唯一条件（那会列出全部文件）。
        // 不能用 NSPredicate(value: false)——它是常量谓词，NSMetadataQuery 赋值时会抛
        // NSInvalidArgumentException (FALSEPREDICATE)。用一个 Spotlight 能解析但永不匹配的
        // 格式谓词：文件名不可能包含 NUL 字符（\u{0}）。
        guard !parts.isEmpty else {
            return NSPredicate(format: "kMDItemFSName CONTAINS %@", "\u{0}")
        }
        parts.insert(NSPredicate(format: "%K != %@", folderExclusionKey, folderContentType), at: 0)
        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    /// Finder/Spotlight 查询串（`.savedSearch` 的 `RawQuery`）。
    ///
    /// 引号字符串中的 `\` 与 `"` 会被转义；扩展名之间是 OR，必须用括号分组，
    /// 否则 `A == "*.png"cd && A == "*.pdf"cd` 永远匹配不到文件。
    /// 文件夹排除子句放在最前，与 `predicate(for:)` / `FinderFilesOnly` 语义一致。
    static func rawQuery(for criteria: SmartFolderCriteria) -> String {
        var parts: [String] = []

        if let text = criteria.nameContains?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            parts.append("kMDItemFSName == \"*\(escaped(text))*\"cd")
        }
        let extensions = criteria.normalizedExtensions
        if !extensions.isEmpty {
            let clauses = extensions.map { "kMDItemFSName == \"*.\(escaped($0))\"cd" }
            parts.append("(\(clauses.joined(separator: " || ")))")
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
            parts.append("kMDItemUserTags == \"\(escaped(tag))\"")
        }

        guard !parts.isEmpty else { return "false" }
        parts.insert("\(folderExclusionKey) != \"\(folderContentType)\"", at: 0)
        return parts.joined(separator: " && ")
    }

    /// 转义 Spotlight 查询字符串字面量中的反斜杠与双引号。
    private static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// `rawQuery(for:)` 的逆过程（best-effort）：外部 Finder 文件没有 `FlowFinderCriteria`
    /// sidecar（或 Finder 改写了 RawQuery）时，从 RawQuery 字符串恢复可识别的条件。
    ///
    /// - 空串与 `false` 都是合法的「空条件」（匹配不到任何文件）。
    /// - 非空但没有任何子句可识别时返回 `nil`（不支持），避免把未知查询退化成「匹配所有」。
    static func criteria(fromRawQuery raw: String) -> SmartFolderCriteria? {
        parse(rawQuery: raw)?.criteria
    }

    /// RawQuery 解析结果的完整度。
    struct RawQueryParse: Equatable {
        let criteria: SmartFolderCriteria
        /// 是否存在无法识别的子句：为 true 时条件不完整，重写会丢条件（C1）。
        let hasUnrecognizedClauses: Bool

        var isLossless: Bool { !hasUnrecognizedClauses }
    }

    /// 解析 RawQuery 并报告是否完整。`nil` = 完全不支持（一个可识别条件都没有）。
    static func parse(rawQuery raw: String) -> RawQueryParse? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return RawQueryParse(criteria: SmartFolderCriteria(), hasUnrecognizedClauses: false)
        }

        let unwrapped = stripOuterParens(trimmed)
        if unwrapped == "false" {
            return RawQueryParse(criteria: SmartFolderCriteria(), hasUnrecognizedClauses: false)
        }

        let clauses = splitTopLevel(unwrapped, separator: "&&")
            .map { stripOuterParens($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.isEmpty }
        guard !clauses.isEmpty else { return nil }

        var criteria = SmartFolderCriteria()
        var recognized = 0
        var unrecognized = 0
        // C1：单值条件键（名称/大小/日期）只能出现一次，重复会互相覆盖，必须按非无损处理。
        // 扩展名与标签本身可累加（OR / AND），重复不丢条件，仍可无损重写。
        var consumedSlots: Set<String> = []

        for clause in clauses {
            // 文件夹排除子句由 predicate/rawQuery 无条件生成，不是用户条件：识别并忽略。
            if isFolderExclusionClause(clause) { continue }
            if let extensions = extensionValues(in: clause) {
                guard consumedSlots.insert("extensions").inserted else {
                    unrecognized += 1
                    continue
                }
                criteria.extensions = (criteria.extensions ?? []) + extensions
                recognized += 1
                continue
            }
            // C1：扩展名 OR 组之外仍带顶层 `&&`/`||` 的子句不是单条可重写的比较。
            // 旧实现只挡住 `||`：括号内的名称/标签 AND 组去掉外层括号后残留
            // `&& ...`，被 `stringValue` 吞进值里，产生垃圾条件却仍判为无损。
            if containsTopLevelConnector(clause) {
                unrecognized += 1
                continue
            }
            if let value = stringValue(in: clause, key: "kMDItemFSName") {
                if value.count > 2, value.hasPrefix("*"), value.hasSuffix("*") {
                    guard consumedSlots.insert("nameContains").inserted else {
                        unrecognized += 1
                        continue
                    }
                    criteria.nameContains = String(value.dropFirst().dropLast())
                    recognized += 1
                } else if value.count > 2, value.hasPrefix("*.") {
                    guard consumedSlots.insert("extensions").inserted else {
                        unrecognized += 1
                        continue
                    }
                    criteria.extensions = (criteria.extensions ?? []) + [String(value.dropFirst(2))]
                    recognized += 1
                } else {
                    unrecognized += 1
                }
                continue
            }
            if let value = stringValue(in: clause, key: "kMDItemUserTags") {
                criteria.tags.append(value)
                recognized += 1
                continue
            }
            if let number = numberValue(in: clause, key: "kMDItemFSSize", op: ">=") {
                guard consumedSlots.insert("minSize").inserted else {
                    unrecognized += 1
                    continue
                }
                criteria.minSize = number
                recognized += 1
                continue
            }
            if let number = numberValue(in: clause, key: "kMDItemFSSize", op: "<=") {
                guard consumedSlots.insert("maxSize").inserted else {
                    unrecognized += 1
                    continue
                }
                criteria.maxSize = number
                recognized += 1
                continue
            }
            if let date = dateValue(in: clause, op: ">=") {
                guard consumedSlots.insert("modifiedAfter").inserted else {
                    unrecognized += 1
                    continue
                }
                criteria.modifiedAfter = date
                recognized += 1
                continue
            }
            if let date = dateValue(in: clause, op: "<=") {
                guard consumedSlots.insert("modifiedBefore").inserted else {
                    unrecognized += 1
                    continue
                }
                criteria.modifiedBefore = date
                recognized += 1
                continue
            }
            unrecognized += 1
        }

        guard recognized > 0 else { return nil }
        return RawQueryParse(criteria: criteria, hasUnrecognizedClauses: unrecognized > 0)
    }

    /// `kMDItemContentType != "public.folder"`（空格、单双引号容忍）。
    private static func isFolderExclusionClause(_ clause: String) -> Bool {
        let squashed = clause.filter { !$0.isWhitespace }
        return squashed == "\(folderExclusionKey)!=\"\(folderContentType)\""
            || squashed == "\(folderExclusionKey)!='\(folderContentType)'"
    }

    // MARK: - RawQuery parsing helpers

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// 可接受的 ISO8601 形式：本 App 写出的 `iso(_:)` 规范串，以及外部文件常见的小数秒形式。
    private static let isoFormatOptions: [ISO8601DateFormatter.Options] = [
        [.withInternetDateTime],
        [.withInternetDateTime, .withFractionalSeconds],
    ]

    /// 严格解析 ISO8601 时间串：整串必须与 formatter 的规范输出逐字符相等。
    ///
    /// `ISO8601DateFormatter.date(from:)` 只解析前缀并忽略尾随内容，因此「能解析出 Date」
    /// 不等于「整串是合法时间」。这里要求反向格式化结果与原串完全一致，任何尾随文本
    /// （`&&`/`||`/`)` 等）或前后空白都返回 nil（C1 残留）。
    private static func canonicalDate(fromISO string: String) -> Date? {
        guard !string.isEmpty,
              string == string.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        for options in isoFormatOptions {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            guard let date = formatter.date(from: string) else { continue }
            if formatter.string(from: date) == string { return date }
        }
        return nil
    }

    /// 解析 `(kMDItemFSName == "*.png"cd || kMDItemFSName == "*.pdf"cd)` 形态的扩展名 OR 组。
    /// 只有全部子句都是扩展名时才接受，避免把任意 OR 误读成扩展名条件。
    private static func extensionValues(in clause: String) -> [String]? {
        let parts = splitTopLevel(clause, separator: "||")
            .map { stripOuterParens($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard parts.count > 1 else { return nil }

        var extensions: [String] = []
        for part in parts {
            guard let value = stringValue(in: part, key: "kMDItemFSName"),
                  value.count > 2, value.hasPrefix("*.")
            else { return nil }
            extensions.append(String(value.dropFirst(2)))
        }
        return extensions
    }

    /// 去掉配平的整层括号：`((A && B))` → `A && B`。
    private static func stripOuterParens(_ input: String) -> String {
        var result = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasPrefix("(") && result.hasSuffix(")") {
            let chars = Array(result)
            var depth = 0
            var inQuote = false
            var escaped = false
            var enclosesWholeString = false

            for (index, char) in chars.enumerated() {
                if escaped {
                    escaped = false
                    continue
                }
                if char == "\\" {
                    escaped = true
                    continue
                }
                if char == "\"" {
                    inQuote.toggle()
                    continue
                }
                if inQuote { continue }
                if char == "(" {
                    depth += 1
                } else if char == ")" {
                    depth -= 1
                    if depth == 0 {
                        enclosesWholeString = index == chars.count - 1
                        break
                    }
                }
            }

            guard enclosesWholeString else { break }
            result = String(chars.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    /// 子句在顶层（括号/引号外）是否还包含 `&&` / `||`。
    ///
    /// `extensionValues` 已经把「整组扩展名 OR」消费掉；其余子句只要还带连接符，
    /// 就说明它不是一个完整的单条比较（例如括号内残留的 AND 组），必须按未识别处理。
    private static func containsTopLevelConnector(_ clause: String) -> Bool {
        splitTopLevel(clause, separator: "&&").count > 1
            || splitTopLevel(clause, separator: "||").count > 1
    }

    /// 按顶层分隔符切分：忽略括号内与引号内（含 `\` 转义）的分隔符。
    private static func splitTopLevel(_ input: String, separator: String) -> [String] {
        let chars = Array(input)
        let separatorChars = Array(separator)
        var parts: [String] = []
        var current = ""
        var depth = 0
        var inQuote = false
        var escaped = false
        var index = 0

        while index < chars.count {
            let char = chars[index]
            if escaped {
                current.append(char)
                escaped = false
            } else if char == "\\" {
                current.append(char)
                escaped = true
            } else if char == "\"" {
                inQuote.toggle()
                current.append(char)
            } else if !inQuote && char == "(" {
                depth += 1
                current.append(char)
            } else if !inQuote && char == ")" {
                depth -= 1
                current.append(char)
            } else if !inQuote, depth == 0, char == separatorChars[0],
                      index + separatorChars.count <= chars.count,
                      Array(chars[index..<(index + separatorChars.count)]) == separatorChars {
                parts.append(current)
                current = ""
                index += separatorChars.count
                continue
            } else {
                current.append(char)
            }
            index += 1
        }

        parts.append(current)
        return parts
    }

    /// 解析一条完整的 `KEY == "value"cd` / `KEY == "value"` 比较，返回去引号、去转义的值。
    ///
    /// 必须锚定到子句末尾：引号字面量之后只允许可选的 `cd` 与空白。旧实现接受任意
    /// 尾随内容，括号内残留的 `&& ...` 会被吞进值里，产生垃圾条件却仍判为无损（C1 残留）。
    private static func stringValue(in clause: String, key: String) -> String? {
        let prefix = "\(key) == "
        guard clause.hasPrefix(prefix) else { return nil }
        guard let literal = quotedLiteral(in: String(clause.dropFirst(prefix.count))),
              isOnlyComparisonTail(literal.remainder)
        else { return nil }
        let value = unescape(literal.body)
        return value.isEmpty ? nil : value
    }

    /// 引号字面量扫描结果：引号内原文（保留 `\` 转义，交给 `unescape` 统一处理）与剩余文本。
    private struct QuotedLiteral {
        let body: String
        let remainder: String
    }

    /// 扫描一个以引号开头的字面量并返回其内容与之后的所有文本；`\` 转义的引号不结束字面量。
    private static func quotedLiteral(in text: String) -> QuotedLiteral? {
        let chars = Array(text)
        guard let quote = chars.first, quote == "\"" || quote == "'" else { return nil }
        var index = 1
        var escaped = false
        while index < chars.count {
            let char = chars[index]
            if escaped {
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == quote {
                return QuotedLiteral(body: String(chars[1..<index]),
                                      remainder: String(chars[(index + 1)...]))
            }
            index += 1
        }
        return nil
    }

    /// 引号后的合法尾部：空、纯空白，或 `cd`（大小写敏感，可带空白）。
    private static func isOnlyComparisonTail(_ remainder: String) -> Bool {
        let trimmed = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "cd"
    }

    private static func unescape(_ value: String) -> String {
        var result = ""
        var escaped = false
        for char in value {
            if escaped {
                result.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else {
                result.append(char)
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    /// 解析 `KEY >= 100`。`UInt64(_:)` 只接受完整数字串，任何尾随内容（含 `&& ...`）都返回 nil。
    private static func numberValue(in clause: String, key: String, op: String) -> UInt64? {
        let prefix = "\(key) \(op) "
        guard clause.hasPrefix(prefix) else { return nil }
        let raw = clause.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return UInt64(raw)
    }

    /// 解析 `kMDItemFSContentChangeDate >= $time.iso(...)`。
    ///
    /// 括号内必须恰好是一个规范的 ISO8601 时间（`iso(_:)` 的输出，或小数秒形式）；
    /// 任何尾随内容（例如嵌套的 `&& kMDItemFSName == ...`）、内部 `&`/`|`/`)`、
    /// 前后空白都返回 nil。不能只看 `ISO8601DateFormatter.date(from:)` 是否成功：
    /// 它会解析前缀并忽略尾随垃圾，旧实现因此把上面的嵌套条件判成合法日期（C1 残留）。
    private static func dateValue(in clause: String, op: String) -> Date? {
        let prefix = "kMDItemFSContentChangeDate \(op) $time.iso("
        guard clause.hasPrefix(prefix), clause.hasSuffix(")") else { return nil }
        let inner = String(clause.dropFirst(prefix.count).dropLast())
        return canonicalDate(fromISO: inner)
    }
}

/// `.savedSearch` 写入失败的类型化错误。
enum SavedSearchCodecError: Error, Equatable {
    /// `setxattr("com.apple.FinderInfo")` 失败：Finder 不会把文件识别为智能文件夹。
    case finderInfoFailed(url: URL, code: Int32)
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

    /// 写入 `.savedSearch`。
    ///
    /// `finderInfoWriter` 仅为测试注入：FinderInfo 写失败时要让调用方收到错误，
    /// 而不是返回成功却生成一个 Finder 不认识的普通文件。
    static func write(_ folder: SmartFolder, to url: URL,
                      finderInfoWriter: (URL) throws -> Void = { try applyFinderInfo(to: $0) }) throws {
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
            flowFinderCriteriaKey: sidecar(for: folder, rawQuery: query),
        ]
        // Finder 真机验证：必须是 XML plist；binary plist 会被当作普通文件（标题带扩展名、0 项）。
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
        try finderInfoWriter(url)
    }

    /// Finder 用 32 字节 `com.apple.FinderInfo` 识别 `.savedSearch`（byte[9] = 0x10，即 kIsSavedSearch 位）。
    /// 缺失时 Finder 会把文件当普通文档打开（标题带扩展名、0 项），因此写失败必须抛错。
    static func applyFinderInfo(to url: URL) throws {
        var info = [UInt8](repeating: 0, count: 32)
        info[9] = 0x10
        let (status, code): (Int32, Int32) = info.withUnsafeBytes { buffer in
            let status = setxattr(url.path, "com.apple.FinderInfo", buffer.baseAddress, buffer.count, 0, 0)
            return (status, errno)
        }
        guard status == 0 else {
            throw SavedSearchCodecError.finderInfoFailed(url: url, code: code)
        }
    }

    static func read(url: URL) -> SmartFolder? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any]
        else { return nil }

        let fallbackName = url.deletingPathExtension().lastPathComponent
        // 终审修复：没有字符串 `RawQuery` 的 plist 不是「空条件」智能文件夹。
        // 把它当正常空文件夹会让侧栏显示一个永远 0 项的无损条目；这里按不可读处理
        // （返回 nil → `unreadableFolders` → 侧栏「无法读取」）。
        guard let raw = (dict["RawQuery"] as? String)
            ?? ((dict["RawQueryDict"] as? [String: Any])?["RawQuery"] as? String)
        else { return nil }

        // sidecar 只在它记录的 RawQuery 与 plist 完全一致时才可信：
        // Finder 或其他工具改写 RawQuery 后，sidecar 已经过期。
        if let sidecar = dict[flowFinderCriteriaKey] as? [String: Any],
           (sidecar["rawQuery"] as? String) == raw {
            let name = (sidecar["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
            return SmartFolder(url: url, name: name, criteria: criteria(fromSidecar: sidecar))
        }

        // 外部 Finder 创建的智能文件夹（或 RawQuery 已被改写）：只能从 RawQuery 尽力恢复，
        // 无法识别时返回 nil（不支持），不猜测条件。混有无法识别子句时标为非无损（C1）：
        // 侧栏只能原样改名，编辑器拒绝改写，避免静默丢条件。
        guard let parsed = SmartFolderQuery.parse(rawQuery: raw) else { return nil }
        return SmartFolder(url: url, name: fallbackName, criteria: parsed.criteria,
                           isLossless: parsed.isLossless)
    }

    private static func sidecar(for folder: SmartFolder, rawQuery: String) -> [String: Any] {
        var dict: [String: Any] = [
            "name": folder.name,
            "tags": folder.criteria.tags,
            "rawQuery": rawQuery,
        ]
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

/// 智能文件夹目录的变化来源（FSEvents 或测试注入的替身）。
protocol SmartFolderChangeSource: AnyObject {
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
}

/// `~/Library/Saved Searches` 的轻量 FSEvents 监听：Finder 新建/改名/删除智能文件夹后，
/// 服务无需重启即可刷新侧栏（I3）。目录尚不存在时 `start()` 直接返回，由服务在
/// 首次创建目录后再次调用。
final class SmartFolderDirectoryWatcher: SmartFolderChangeSource {
    var onChange: (() -> Void)?

    private let directory: URL
    private let queue = DispatchQueue(label: "com.flowfinder.fsevents.smartfolders")
    private var stream: FSEventStreamRef?

    init(directory: URL) {
        self.directory = directory
    }

    func start() {
        queue.sync {
            guard stream == nil,
                  FileManager.default.fileExists(atPath: directory.path) else { return }
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )
            let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents)
            let created = FSEventStreamCreate(
                kCFAllocatorDefault,
                ffSmartFolderFSEventsCallback,
                &context,
                [directory.path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.3,
                flags
            )
            guard let created else { return }
            FSEventStreamSetDispatchQueue(created, queue)
            guard FSEventStreamStart(created) else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                return
            }
            stream = created
        }
    }

    func stop() {
        queue.sync {
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
            stream = nil
        }
    }

    fileprivate func deliver() {
        onChange?()
    }

    deinit {
        stop()
    }
}

/// FSEvents 回调（C 函数指针；只关心「有变化」，不解析具体路径）。
private let ffSmartFolderFSEventsCallback: FSEventStreamCallback = {
    _, info, numEvents, _, _, _ in
    guard let info, numEvents > 0 else { return }
    let watcher = Unmanaged<SmartFolderDirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
    watcher.deliver()
}

/// `~/Library/Saved Searches` 的智能文件夹服务：列表、创建、重命名、删除。
///
/// 所有 UI 通过 `SmartFolderService.shared` 使用；`directory` 可注入，测试只操作临时目录，
/// 不会读写用户真实的 Saved Searches。每次列表变化都广播 `.smartFoldersDidChange`。
///
/// 名称只允许单个路径片段（不能含 `/` 或 `..`）；所有目标与源 URL 都必须落在服务目录内，
/// 避免用户输入把 `.savedSearch` 写到目录之外。
final class SmartFolderService {
    static let shared = SmartFolderService()
    private(set) var folders: [SmartFolder] = []
    /// 解析失败（非 plist / 无 RawQuery / 条件完全不支持）的 `.savedSearch`（I3）。
    /// 侧栏以禁用的「无法读取」行展示，只允许「在 Finder 中显示」，不删除。
    private(set) var unreadableFolders: [URL] = []
    private let directory: URL
    private let writer: SavedSearchWriter
    private var changeSource: SmartFolderChangeSource?
    /// 上一次成功加载的结果签名：目录监听/应用激活触发的 reload 只在内容变化时广播。
    private var loadedSignature: String?
    private var startedWatching = false

    /// 写入 `.savedSearch` 的注入点（默认 `SavedSearchCodec.write`）。
    /// 测试用它模拟 FinderInfo 失败，验证半成品的清理。
    typealias SavedSearchWriter = (SmartFolder, URL) throws -> Void

    init(directory: URL = SmartFolderService.defaultDirectory(),
         writer: @escaping SavedSearchWriter = { try SavedSearchCodec.write($0, to: $1) },
         changeSource: SmartFolderChangeSource? = nil) {
        self.directory = directory
        self.writer = writer
        // 只加载、不广播：`init` 期间 `shared` 仍在 dispatch_once 内，
        // 观察者若在回调里访问 `SmartFolderService.shared` 会重入静态初始化并崩溃。
        loadFolders()
        if let changeSource {
            self.changeSource = changeSource
            wireChangeSource()
            // 注入的替身由测试自动启动；真实 watcher 只由 `startWatching()` 启动
            // （避免每个临时目录服务都开一条 FSEvents 流）。
            changeSource.start()
        }
    }

    static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Saved Searches", isDirectory: true)
    }

    /// 开始监听目录变化（应用启动时由 `AppDelegate` 调用；测试可注入替身并自动启动）。
    /// 目录尚不存在时先记录意图，`create` 补建目录后会再次尝试。
    func startWatching() {
        startedWatching = true
        if changeSource == nil {
            changeSource = SmartFolderDirectoryWatcher(directory: directory)
            wireChangeSource()
        }
        changeSource?.start()
    }

    private func wireChangeSource() {
        changeSource?.onChange = { [weak self] in
            // FSEvents 回调在私有队列：列表/通知都在主线程落地。
            DispatchQueue.main.async { self?.reload() }
        }
    }

    /// 重新扫描目录并广播 `.smartFoldersDidChange`（侧栏据此重建行）。
    /// 外部变化触发时内容未变则不广播，避免每次激活应用都重建侧栏。
    func reload() {
        let previous = loadedSignature
        loadFolders()
        guard loadedSignature != previous else { return }
        NotificationCenter.default.post(name: .smartFoldersDidChange, object: nil)
    }

    private func loadFolders() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        let candidates = urls.filter { $0.pathExtension == "savedSearch" }
        var loaded: [SmartFolder] = []
        var unreadable: [URL] = []
        for url in candidates {
            if let folder = SavedSearchCodec.read(url: url) {
                loaded.append(folder)
            } else {
                unreadable.append(url)
            }
        }
        folders = loaded.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        unreadableFolders = unreadable.sorted {
            $0.deletingPathExtension().lastPathComponent
                .localizedStandardCompare($1.deletingPathExtension().lastPathComponent) == .orderedAscending
        }
        loadedSignature = signature()
    }

    private func signature() -> String {
        let readable = folders.map {
            "\($0.url.standardizedFileURL.path)|\($0.name)|\($0.isLossless)|\($0.criteria)"
        }
        let broken = unreadableFolders.map { $0.standardizedFileURL.path }
        return (readable + broken).joined(separator: "\n")
    }

    func create(name: String, criteria: SmartFolderCriteria) throws -> SmartFolder? {
        guard let trimmed = try validatedName(name) else { return nil }
        // 首次使用时 `~/Library/Saved Searches` 可能不存在；写入前先补建目录。
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // 目录此前不存在时 watcher 可能未启动成功：现在补一次（幂等）。
        if startedWatching { changeSource?.start() }
        let url = uniqueURL(for: trimmed)
        guard isContainedInDirectory(url) else {
            throw SmartFolderServiceError.targetOutsideDirectory(url)
        }
        let folder = SmartFolder(url: url, name: trimmed, criteria: criteria)
        do {
            try writer(folder, url)
        } catch {
            // plist 可能已经落盘（FinderInfo 失败）：不留半成品。
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        reload()
        return folder
    }

    func rename(_ folder: SmartFolder, to newName: String) throws -> SmartFolder? {
        guard let trimmed = try validatedName(newName) else { return nil }
        // 源 URL 必须在服务目录内：否则删除源文件会波及用户的任意文件。
        guard isContainedInDirectory(folder.url) else {
            throw SmartFolderServiceError.folderOutsideDirectory(folder.url)
        }
        // 同名（含大小写完全相同）为无操作：否则 uniqueURL 会把自身文件当作重名冲突。
        guard trimmed != folder.name else { return folder }
        // C1：条件不完整的外部 `.savedSearch` 只能原样搬动文件（字节级），
        // 绝不重新序列化——否则未识别的 RawQuery 子句会被丢掉。
        guard folder.isLossless else {
            return try moveVerbatim(folder, to: trimmed)
        }
        return try update(folder, name: trimmed, criteria: folder.criteria)
    }

    /// 非无损文件夹的改名：`moveItem` 搬动原文件，内容与 FinderInfo 一个字节都不改。
    private func moveVerbatim(_ folder: SmartFolder, to name: String) throws -> SmartFolder {
        let url = uniqueURL(for: name, excluding: folder.url)
        guard isContainedInDirectory(url) else {
            throw SmartFolderServiceError.targetOutsideDirectory(url)
        }
        if isSameFile(url, folder.url) {
            // 仅大小写不同（大小写不敏感卷）：先搬到临时名，再落到目标名。
            let temporary = directory.appendingPathComponent(".rename-\(UUID().uuidString).savedSearch")
            try FileManager.default.moveItem(at: folder.url, to: temporary)
            do {
                try FileManager.default.moveItem(at: temporary, to: url)
            } catch {
                try? FileManager.default.moveItem(at: temporary, to: folder.url)
                throw error
            }
        } else {
            try FileManager.default.moveItem(at: folder.url, to: url)
        }
        reload()
        return SmartFolder(url: url, name: name, criteria: folder.criteria, isLossless: false)
    }

    /// 原地更新名称与条件（编辑器保存路径）。
    ///
    /// `rename` 只改名字、保留旧条件；编辑器改条件必须走这里，否则 `.savedSearch`
    /// 的 sidecar 与 RawQuery 仍描述旧条件。改名走与 `rename` 相同的唯一化规则。
    func update(_ folder: SmartFolder, name: String,
                criteria: SmartFolderCriteria) throws -> SmartFolder? {
        guard let trimmed = try validatedName(name) else { return nil }
        // C1：非无损文件夹（外部创建、混有无法识别的条件）不得被编辑器重写，
        // 否则写入的 RawQuery 会丢掉未识别的子句。只能原样改名或删除。
        guard folder.isLossless else {
            throw SmartFolderServiceError.notEditable(folder.url)
        }
        // 源 URL 必须在服务目录内：否则删除源文件会波及用户的任意文件。
        guard isContainedInDirectory(folder.url) else {
            throw SmartFolderServiceError.folderOutsideDirectory(folder.url)
        }
        let url = uniqueURL(for: trimmed, excluding: folder.url)
        guard isContainedInDirectory(url) else {
            throw SmartFolderServiceError.targetOutsideDirectory(url)
        }
        // 大小写不敏感卷上 `Report` → `report` 的目标就是源文件本身：
        // 写完后不能再 removeItem，否则会删掉刚写好的文件。
        let isInPlace = isSameFile(url, folder.url)
        let updated = SmartFolder(url: url, name: trimmed, criteria: criteria)
        do {
            try writer(updated, url)
        } catch {
            // 目标与源是同一文件时，删除“半成品”会丢掉唯一副本，保留原路径交给上层报错。
            if !isInPlace {
                try? FileManager.default.removeItem(at: url)
            }
            throw error
        }
        if !isInPlace {
            try? FileManager.default.removeItem(at: folder.url)
        }
        reload()
        return updated
    }

    func delete(_ folder: SmartFolder) {
        // 只删除服务目录内的文件；外部 URL 静默忽略。
        guard isContainedInDirectory(folder.url) else { return }
        try? FileManager.default.removeItem(at: folder.url)
        reload()
    }

    /// 在 Finder 中打开智能文件夹（打开 `.savedSearch` 即显示其搜索结果）。
    func openInFinder(_ folder: SmartFolder) {
        NSWorkspace.shared.open(folder.url)
    }

    /// 校验名称：空名称返回 `nil`；含 `/` 或 `..` 的名称抛 `invalidName`。
    private func validatedName(_ raw: String) throws -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.contains("/"), !trimmed.contains("..") else {
            throw SmartFolderServiceError.invalidName(raw)
        }
        return trimmed
    }

    /// 标准化（含符号链接解析）后的父目录必须等于服务目录。
    /// 临时目录在 `/var` 下、目录枚举返回 `/private/var`，必须解析后再比较。
    private func isContainedInDirectory(_ url: URL) -> Bool {
        canonical(url).deletingLastPathComponent().path == canonical(directory).path
    }

    private func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// 两个 URL 是否指向同一文件（大小写不敏感卷上 `Report` 与 `report` 相同）。
    private func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let left = try? lhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let right = try? rhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        if let left, let right {
            return left.isEqual(right)
        }
        return canonical(lhs).path == canonical(rhs).path
    }

    /// 目标名称唯一化；`excluding` 用于重命名：与源 URL 相同的候选视为可用（原地改名）。
    private func uniqueURL(for name: String, excluding excludedURL: URL? = nil) -> URL {
        var candidate = directory.appendingPathComponent("\(name).savedSearch")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            if let excludedURL, isSameFile(candidate, excludedURL) { break }
            candidate = directory.appendingPathComponent("\(name) \(index).savedSearch")
            index += 1
        }
        return candidate
    }
}

/// B3 SF-4：智能文件夹结果页的只读策略（纯函数，便于单测）。
///
/// 结果页是 Spotlight 的虚拟目录：打开/QuickLook/复制/移动/删除/标签都作用于真实文件，
/// 但「往当前目录里写入」（新建文件夹、粘贴、拖入）没有真实目标目录，必须拒绝。
enum SmartFolderActionPolicy {
    enum Change: CaseIterable {
        case newFolder
        case paste
        case dropIn
        case duplicate
        /// 目录范围工具（重复文件扫描 / 批量整理 / 前往文件夹预填）：
        /// 智能文件夹的 `path` 只是 `.savedSearch` 文件，不是可扫描/整理的目录。
        case directoryTool
        /// 记住上次打开的位置：不能把 `.savedSearch` 路径写进启动路径（I6）。
        case lastPathPersistence
        /// 全局搜索的起始目录：`.savedSearch` 不是目录（I6）。
        case globalSearchRoot
    }

    static func isAllowed(_: Change, isSmartFolder: Bool) -> Bool {
        !isSmartFolder
    }

    /// 目录消费者可用的真实路径：智能文件夹没有目录身份，返回 `nil`。
    /// `.savedSearch` 路径只保留为会话内部标识，不传给持久化/目录扫描/搜索根。
    static func directoryPath(_ path: String, isSmartFolder: Bool) -> String? {
        isSmartFolder ? nil : path
    }
}

/// B3 SF-4 review C1：Spotlight 索引状态 → 智能文件夹能否打开 / 查询范围。
///
/// 全部本地卷都未建立索引时不能「查询后显示 0 项」——那会把不可用伪装成空结果。
/// 部分卷未索引时只用已索引卷作为 `searchScopes`，并把说明作为非阻塞状态带出去。
struct SmartFolderAvailability: Equatable {
    /// 规格 §5.5 的固定文案；不可用时直接展示在列表状态页。
    static let unavailableText = "该卷未建立 Spotlight 索引，智能文件夹结果不可用"

    let isAvailable: Bool
    let indexedScopes: [URL]
    let partialNote: String?
    let unavailableMessage: String?

    static func resolve(_ status: SpotlightIndexStatus) -> SmartFolderAvailability {
        if status.isFullyUnindexed {
            return SmartFolderAvailability(isAvailable: false,
                                           indexedScopes: [],
                                           partialNote: nil,
                                           unavailableMessage: unavailableText)
        }
        return SmartFolderAvailability(isAvailable: true,
                                       indexedScopes: status.indexedScopes,
                                       partialNote: status.partialNote,
                                       unavailableMessage: nil)
    }

    /// 与 `SpotlightIndexStatus.searchScopes` 一致：可用但探测不到卷信息时退回全本机范围；
    /// 不可用时为空（调用方不得启动查询）。
    var searchScopes: [Any] {
        guard isAvailable else { return [] }
        return indexedScopes.isEmpty ? [NSMetadataQueryLocalComputerScope] : indexedScopes
    }
}

/// 一条 Spotlight 结果的内存快照。
///
/// `NSMetadataItem` 只能在查询线程安全读取，且逐条 `value(forAttribute:)` 仍是主线程开销；
/// 这里先把需要的属性一次性抄进纯值类型，映射成 `FileEntry` 的工作放到后台队列，
/// 避免旧实现「结果页每条路径一次 `attributesOfItem`（磁盘 stat）」卡住主线程。
struct SmartFolderQueryItem: Equatable {
    let path: String
    let name: String
    let isDirectory: Bool
    let isSymlink: Bool
    let isHidden: Bool
    let size: UInt64
    let modificationDate: Date
    let creationDate: Date

    init(path: String, name: String, isDirectory: Bool, isSymlink: Bool,
         isHidden: Bool, size: UInt64, modificationDate: Date, creationDate: Date) {
        self.path = path
        self.name = name
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.isHidden = isHidden
        self.size = size
        self.modificationDate = modificationDate
        self.creationDate = creationDate
    }

    /// 从 `NSMetadataItem` 抄属性（无磁盘 I/O）。
    init?(item: NSMetadataItem) {
        guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else {
            return nil
        }
        let name = (item.value(forAttribute: NSMetadataItemFSNameKey) as? String)
            ?? (path as NSString).lastPathComponent
        let contentType = item.value(forAttribute: NSMetadataItemContentTypeKey) as? String
        let isDirectory = contentType == "public.folder"
        let isSymlink = contentType == "public.symlink"
        let invisible = (item.value(forAttribute: "kMDItemFSInvisible") as? NSNumber)?.boolValue ?? false
        let size = (item.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.uint64Value ?? 0
        let modified = (item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date)
            ?? (item.value(forAttribute: "kMDItemFSCreationDate") as? Date)
            ?? Date()
        let created = (item.value(forAttribute: NSMetadataItemFSCreationDateKey) as? Date) ?? modified

        self.init(path: path, name: name, isDirectory: isDirectory,
                  isSymlink: isSymlink, isHidden: invisible || name.hasPrefix("."),
                  size: size, modificationDate: modified, creationDate: created)
    }
}

/// 一次查询的完整结果（含被截断时的说明）。
struct SmartFolderQueryResult: Equatable {
    let entries: [FileEntry]
    let truncationMessage: String?
}

/// `PaneViewModel` 使用的查询驱动接口：测试可注入 start/stop 计数器替身。
protocol SmartFolderQueryDriving: AnyObject {
    func start(criteria: SmartFolderCriteria,
               searchScopes: [Any],
               handler: @escaping (SmartFolderQueryResult) -> Void)
    func stop()
}

/// B3 SF-4：`NSMetadataQuery` 实时结果 → `[FileEntry]` 的查询驱动。
///
/// `entries(from:)`（路径版）仅供单测/旧调用做纯映射；生产路径使用
/// `SmartFolderQueryItem`（Spotlight 元数据）并在后台队列映射，主线程只做结果提取。
final class SmartFolderQueryController: SmartFolderQueryDriving {
    /// 结果上限：与命中数计数器一致；超过后截断并给明确说明，避免列表被超大结果拖死。
    static let maxResults = 5000
    static let truncationText = "结果超过 \(maxResults) 项，仅显示前 \(maxResults) 项，可用更精确的条件缩小范围"

    private var query: NSMetadataQuery?
    private var handler: ((SmartFolderQueryResult) -> Void)?
    private var observations: [NSObjectProtocol] = []
    /// start/stop 代次：迟到的后台映射结果不得写进新一轮查询。
    private var generation = 0

    /// 路径 → `FileEntry`：不存在的 stale 路径跳过，顺序保持 Spotlight 返回顺序。
    /// 需要读磁盘，仅用于单测与无 Spotlight 元数据的旧路径；结果页走 `entries(fromItems:)`。
    static func entries(from paths: [String]) -> [FileEntry] {
        let fileManager = FileManager.default
        return paths.compactMap { path in
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
                return nil
            }
            let attributes = try? fileManager.attributesOfItem(atPath: path)
            let size = (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
            let modified = (attributes?[.modificationDate] as? Date) ?? Date()
            let creation = (attributes?[.creationDate] as? Date) ?? modified
            let isSymlink = (attributes?[.type] as? FileAttributeType) == .typeSymbolicLink
            let name = (path as NSString).lastPathComponent
            return FileEntry(
                path: path,
                name: name,
                isDirectory: isDirectory.boolValue,
                isFile: !isDirectory.boolValue,
                isSymlink: isSymlink,
                isHidden: name.hasPrefix("."),
                size: size,
                modificationDate: modified,
                creationDate: creation
            )
        }
    }

    /// Spotlight 元数据 → `FileEntry` 的纯映射（不触碰磁盘），并执行上限截断。
    /// 主线程完成 NSMetadataItem 属性提取后，本函数在后台队列执行。
    ///
    /// `truncated` 由提取阶段在达到 `maxResults` 时置位（I7）：此时 `items` 本身已被
    /// 截到上限，不能再靠 `items.count` 判断是否溢出。
    static func entries(fromItems items: [SmartFolderQueryItem],
                        truncated: Bool = false) -> SmartFolderQueryResult {
        let capped = items.count > maxResults ? Array(items.prefix(maxResults)) : items
        let entries = capped.map { item in
            FileEntry(path: item.path,
                      name: item.name,
                      isDirectory: item.isDirectory,
                      isFile: !item.isDirectory,
                      isSymlink: item.isSymlink,
                      isHidden: item.isHidden,
                      size: item.size,
                      modificationDate: item.modificationDate,
                      creationDate: item.creationDate)
        }
        let wasTruncated = truncated || items.count > maxResults
        return SmartFolderQueryResult(
            entries: entries,
            truncationMessage: wasTruncated ? truncationText : nil)
    }

    func start(criteria: SmartFolderCriteria,
               searchScopes: [Any],
               handler: @escaping (SmartFolderQueryResult) -> Void) {
        stop()
        generation += 1
        self.handler = handler
        let query = NSMetadataQuery()
        query.searchScopes = searchScopes.isEmpty
            ? [NSMetadataQueryLocalComputerScope]
            : searchScopes
        query.predicate = SmartFolderQuery.predicate(for: criteria)
        query.notificationBatchingInterval = 0.5
        let center = NotificationCenter.default
        observations = [
            center.addObserver(forName: .NSMetadataQueryDidFinishGathering,
                               object: query, queue: .main) { [weak self] note in
                self?.gather(note)
            },
            center.addObserver(forName: .NSMetadataQueryDidUpdate,
                               object: query, queue: .main) { [weak self] note in
                self?.gather(note)
            },
        ]
        self.query = query
        query.start()
    }

    func stop() {
        generation += 1
        if let query {
            query.disableUpdates()
            query.stop()
        }
        observations.forEach(NotificationCenter.default.removeObserver)
        observations.removeAll()
        query = nil
        handler = nil
    }

    private func gather(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery, query === self.query else { return }
        query.disableUpdates()
        var items: [SmartFolderQueryItem] = []
        items.reserveCapacity(min(query.resultCount, Self.maxResults))
        // I7：达到上限立即停止逐条 KVC 提取——5 万条结果不能整表抄进内存。
        var truncated = false
        for index in 0..<query.resultCount {
            guard items.count < Self.maxResults else {
                truncated = true
                break
            }
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let snapshot = SmartFolderQueryItem(item: item) else { continue }
            items.append(snapshot)
        }
        query.enableUpdates()

        let generation = self.generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Self.entries(fromItems: items, truncated: truncated)
            DispatchQueue.main.async {
                guard let self, self.generation == generation, self.query != nil else { return }
                self.handler?(result)
            }
        }
    }
}

/// `SmartFolderService` 的输入/包含性错误。
enum SmartFolderServiceError: Error, Equatable, LocalizedError {
    /// 名称含 `/` 或 `..`（空名称由服务返回 `nil`，不抛错）。
    case invalidName(String)
    /// 源 URL 不在服务目录内（拒绝删除/搬走外部文件）。
    case folderOutsideDirectory(URL)
    /// 目标 URL 不在服务目录内（拒绝写到目录之外）。
    case targetOutsideDirectory(URL)
    /// 条件不完整的外部智能文件夹不能编辑（重写会丢条件）。
    case notEditable(URL)

    var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            return "智能文件夹名称「\(name)」无效：不能包含「/」或「..」。"
        case .folderOutsideDirectory(let url):
            return "智能文件夹不在应用管理目录内：\(url.path)"
        case .targetOutsideDirectory(let url):
            return "目标路径不在应用管理目录内：\(url.path)"
        case .notEditable(let url):
            return "「\(url.deletingPathExtension().lastPathComponent)」包含本应用无法识别的条件，"
                + "编辑会丢失这些条件。只能重命名（原样移动）或在 Finder 中修改。"
        }
    }
}

extension Notification.Name {
    static let smartFoldersDidChange = Notification.Name("SmartFoldersDidChange")
    static let openSmartFolderRequested = Notification.Name("OpenSmartFolderRequested")
    static let createSmartFolderRequested = Notification.Name("CreateSmartFolderRequested")
    /// 侧栏右键「编辑条件…」：object = 发起窗口，userInfo["folder"] = SmartFolder（I2）。
    static let editSmartFolderRequested = Notification.Name("EditSmartFolderRequested")
}
