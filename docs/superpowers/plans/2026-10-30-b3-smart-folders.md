# B3 智能文件夹 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 标准 `.savedSearch` 智能文件夹：侧栏区块、搜索一键保存、条件编辑、Spotlight 全局实时结果、以文件标签页打开（成员只读）。

**Architecture:** 依赖标签计划 Task 5/8 的 `.paneDidFinishLoading` 通知（若标签计划尚未执行，先补该通知定义）。`SmartFolder.swift` 承载条件模型、`.savedSearch` 编解码、文件列表与查询控制器、`.openSmartFolderRequested`/`.createSmartFolderRequested` 通知；`FFSmartFolderSheets.swift` 承载新建/编辑 sheet；侧栏在 `SidebarView.swift` 增加区块；结果页复用现有文件列表，通过在 `PaneState` 中增加 `smartFolder` 虚拟源分支加载 Spotlight 结果，不新增标签内容类型。依赖 B3 标签计划中的 `TagColor`（标签胶囊渲染）。

**Tech Stack:** Swift / AppKit / NSMetadataQuery / PropertyListSerialization / XCTest。

**Spec:** `docs/superpowers/specs/2026-10-30-b3-tags-design.md`

> **代码假设：** 计划内嵌代码是起点假设，不是已验证成品。执行者必须先按 TDD 跑对应失败/通过测试；`.savedSearch` 格式假设必须在 Task 1 用 Finder 双击验证通过后才能继续。

## Global Constraints

- 部署目标 macOS 26.0；不引入新依赖；不改 Rust。
- TDD；每个 Task 结束提交。
- 测试命令：
  `xcodebuild test -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests -destination 'platform=macOS' -derivedDataPath /tmp/flowfinder-xctest-derived CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -only-testing:FlowFinderTests/<Class> 2>&1 | grep -E "error:|Executed .* tests|TEST SUCCEEDED|TEST FAILED" | tail -8`
- 禁止 `make swift-test` / `make build`，收口时除外。
- 智能文件夹成员只读：禁止拖入、禁止在智能文件夹内新建；打开/排序/批量操作作用于真实文件。
- 未索引卷明确提示不可用，不做遍历回退。
- 每轮同步台账/HANDOVER/仪表盘；默认不 push。
- 全量基线：648/650（2 条既有失败）。

---

### Task 1: 条件模型、NSPredicate 与 `.savedSearch` 编解码

**Files:**
- Create: `FlowFinder/FlowFinder/Model/SmartFolder.swift`
- Create: `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift`
- Modify: `FlowFinder/FlowFinder.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces: `SmartFolderCriteria`、`SmartFolder`、`SmartFolderQuery.predicate(for:)`、`SavedSearchCodec.read(url:)`、`SavedSearchCodec.write(_:to:)`。
- 条件：`nameContains: String?`、`extensions: [String]?`、`minSize/maxSize: UInt64?`、`modifiedAfter/modifiedBefore: Date?`、`tags: [String]`（AND）。

- [ ] **Step 1: 注册文件**

pbxproj（沿用标签计划的 ID 规则）：

```text
FFB310000000000000000002 /* SmartFolder.swift in Sources */ = {isa = PBXBuildFile; fileRef = FFB310000000000000000001; };
FFB31000000000000000000A /* SmartFolderTests.swift in Sources */ = {isa = PBXBuildFile; fileRef = FFB310000000000000000009; };
FFB310000000000000000001 /* SmartFolder.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = SmartFolder.swift; sourceTree = "<group>"; };
FFB310000000000000000009 /* SmartFolderTests.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = SmartFolderTests.swift; sourceTree = "<group>"; };
```

Model group 加 SmartFolder.swift；Tests group 加 SmartFolderTests.swift；App Sources 加 `FFB310000000000000000002`；Test Sources 加 `FFB31000000000000000000A`。

- [ ] **Step 2: 写失败测试**

```swift
import XCTest
@testable import FlowFinder

final class SmartFolderTests: XCTestCase {
    func testPredicateBuildsAllConditions() {
        let criteria = SmartFolderCriteria(
            nameContains: "报表",
            extensions: ["png", "pdf"],
            minSize: 100,
            maxSize: 10_000,
            modifiedAfter: Date(timeIntervalSince1970: 1_700_000_000),
            modifiedBefore: Date(timeIntervalSince1970: 1_800_000_000),
            tags: ["工作", "重要"])
        let predicate = SmartFolderQuery.predicate(for: criteria)
        let format = predicate.predicateFormat
        XCTAssertTrue(format.contains("kMDItemFSName"))
        XCTAssertTrue(format.contains("报表"))
        XCTAssertTrue(format.contains("kMDItemContentType"))
        XCTAssertTrue(format.contains("kMDItemFSSize"))
        XCTAssertTrue(format.contains("kMDItemFSContentChangeDate"))
        XCTAssertTrue(format.contains("kMDItemUserTags"))
    }

    func testSavedSearchUsesXMLAndFinderInfo() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("智能-\(UUID()).savedSearch")
        defer { try? FileManager.default.removeItem(at: url) }
        let folder = SmartFolder(url: url, name: "报表",
                                 criteria: SmartFolderCriteria(nameContains: "报表"))
        try SavedSearchCodec.write(folder, to: url)

        let head = try Data(contentsOf: url).prefix(5)
        XCTAssertEqual(String(data: head, encoding: .utf8), "<?xml")

        var info = [UInt8](repeating: 0, count: 32)
        let length = getxattr(url.path, "com.apple.FinderInfo", &info, 32, 0, 0)
        XCTAssertEqual(length, 32)
        XCTAssertEqual(info[9], 0x10)
    }

    func testSavedSearchRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("智能-\(UUID()).savedSearch")
        defer { try? FileManager.default.removeItem(at: url) }
        let criteria = SmartFolderCriteria(nameContains: "报表", extensions: ["png"],
                                          minSize: 100, maxSize: nil, modifiedAfter: nil,
                                          modifiedBefore: nil, tags: ["工作"])
        let folder = SmartFolder(url: url, name: "报表", criteria: criteria)
        try SavedSearchCodec.write(folder, to: url)

        let read = try XCTUnwrap(SavedSearchCodec.read(url: url))
        XCTAssertEqual(read.name, "报表")
        XCTAssertEqual(read.criteria.nameContains, "报表")
        XCTAssertEqual(read.criteria.extensions, ["png"])
        XCTAssertEqual(read.criteria.minSize, 100)
        XCTAssertEqual(read.criteria.tags, ["工作"])
    }

    func testMalformedSavedSearchReturnsNil() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID()).savedSearch")
        try Data("not a plist".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(SavedSearchCodec.read(url: url))
    }
}
```

- [ ] **Step 3: 运行确认失败**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`
Expected: 编译失败

- [ ] **Step 4: 实现模型与编解码**

`SmartFolder.swift` 核心：

```swift
import Foundation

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
}

struct SmartFolder: Equatable {
    let url: URL
    var name: String
    var criteria: SmartFolderCriteria
}

enum SmartFolderQuery {
    static func predicate(for criteria: SmartFolderCriteria) -> NSPredicate {
        var parts: [NSPredicate] = []
        if let text = criteria.nameContains, !text.isEmpty {
            parts.append(NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", text))
        }
        if let extensions = criteria.extensions, !extensions.isEmpty {
            let formats = extensions.map { _ in "kMDItemFSName ENDSWITH[cd] %@" }.joined(separator: " OR ")
            parts.append(NSPredicate(format: formats, argumentArray: extensions.map { ".\($0.lowercased())" }))
        }
        if let min = criteria.minSize { parts.append(NSPredicate(format: "kMDItemFSSize >= %d", min)) }
        if let max = criteria.maxSize { parts.append(NSPredicate(format: "kMDItemFSSize <= %d", max)) }
        if let after = criteria.modifiedAfter { parts.append(NSPredicate(format: "kMDItemFSContentChangeDate >= %@", after as NSDate)) }
        if let before = criteria.modifiedBefore { parts.append(NSPredicate(format: "kMDItemFSContentChangeDate <= %@", before as NSDate)) }
        for tag in criteria.tags where !tag.isEmpty {
            parts.append(NSPredicate(format: "kMDItemUserTags CONTAINS[cd] %@", tag))
        }
        return parts.isEmpty ? NSPredicate(value: true) : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }
}
```

`SavedSearchCodec`：使用 **XML plist + FinderInfo**（binary plist 会被 Finder 当作普通文件；2026-10-30 真机验证），结构已由真实 Finder 样本验证（`~/Library/Saved Searches/*.savedSearch` 与 Finder.app canned search）：

```swift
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
                "FXScope": 1396925814,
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
            flowFinderCriteriaKey: criteriaDictionary(folder.criteria),
        ]
        // 真实 Finder 样本是 XML plist；binary plist 会被当作普通文件。
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
        applyFinderInfo(to: url)
    }

    /// Finder 用 FinderInfo 识别 .savedSearch；缺失时窗口标题带扩展名且不按智能文件夹处理。
    private static func applyFinderInfo(to url: URL) {
        var info = [UInt8](repeating: 0, count: 32)
        info[9] = 0x10
        _ = info.withUnsafeBytes {
            setxattr(url.path, "com.apple.FinderInfo", $0.baseAddress, info.count, 0, 0)
        }
    }

    static func read(url: URL) -> SmartFolder? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any]
        else { return nil }

        let name = url.deletingPathExtension().lastPathComponent
        if let criteriaDict = dict[flowFinderCriteriaKey] as? [String: Any],
           let criteria = criteria(from: criteriaDict) {
            return SmartFolder(url: url, name: name, criteria: criteria)
        }
        // 外部 Finder 创建的智能文件夹：尽力从 RawQuery 解析名称/标签/大小/日期条件；
        // 无法识别时 criteria 为空（只读展示，不猜测）。
        let raw = (dict["RawQuery"] as? String) ?? ""
        return SmartFolder(url: url, name: name, criteria: parseRawQuery(raw))
    }

    private static func criteriaDictionary(_ c: SmartFolderCriteria) -> [String: Any] {
        var dict: [String: Any] = ["tags": c.tags]
        if let v = c.nameContains { dict["nameContains"] = v }
        if let v = c.extensions { dict["extensions"] = v }
        if let v = c.minSize { dict["minSize"] = v }
        if let v = c.maxSize { dict["maxSize"] = v }
        if let v = c.modifiedAfter { dict["modifiedAfter"] = v.timeIntervalSince1970 }
        if let v = c.modifiedBefore { dict["modifiedBefore"] = v.timeIntervalSince1970 }
        return dict
    }

    private static func criteria(from dict: [String: Any]) -> SmartFolderCriteria? {
        guard dict["tags"] is [String] || dict.isEmpty else { return nil }
        return SmartFolderCriteria(
            nameContains: dict["nameContains"] as? String,
            extensions: dict["extensions"] as? [String],
            minSize: (dict["minSize"] as? NSNumber)?.uint64Value,
            maxSize: (dict["maxSize"] as? NSNumber)?.uint64Value,
            modifiedAfter: (dict["modifiedAfter"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            modifiedBefore: (dict["modifiedBefore"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
            tags: dict["tags"] as? [String] ?? [])
    }

    private static func parseRawQuery(_ raw: String) -> SmartFolderCriteria {
        var criteria = SmartFolderCriteria()
        // 仅识别本 App 生成的形态：kMDItemFSName == "*x*"cd / kMDItemUserTags == "x" / 数值比较。
        let patterns: [(String, (String) -> Void)] = [
            ("kMDItemFSName[ ]*==[ ]*\"\\*(.*?)\\*\"", { criteria.nameContains = $0 }),
            ("kMDItemUserTags[ ]*==[ ]*\"(.*?)\"", { criteria.tags.append($0) }),
        ]
        for (pattern, apply) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            for match in regex.matches(in: raw, range: range) where match.numberOfRanges > 1 {
                if let r = Range(match.range(at: 1), in: raw) { apply(String(raw[r])) }
            }
        }
        return criteria
    }
}
```

`SmartFolderQuery.rawQuery(for:)`（与 `predicate(for:)` 同条件，生成 Finder/Spotlight 字符串）：

```swift
extension SmartFolderQuery {
    static func rawQuery(for c: SmartFolderCriteria) -> String {
        var parts: [String] = []
        if let text = c.nameContains, !text.isEmpty {
            parts.append("kMDItemFSName == \"*\\(text)*\"cd")
        }
        for ext in c.extensions ?? [] {
            parts.append("kMDItemFSName == \"*.\\(ext.lowercased())\"cd")
        }
        if let min = c.minSize { parts.append("kMDItemFSSize >= \\(min)") }
        if let max = c.maxSize { parts.append("kMDItemFSSize <= \\(max)") }
        if let after = c.modifiedAfter {
            parts.append("kMDItemFSContentChangeDate >= $time.iso(\\(iso(after)))")
        }
        if let before = c.modifiedBefore {
            parts.append("kMDItemFSContentChangeDate <= $time.iso(\\(iso(before)))")
        }
        for tag in c.tags where !tag.isEmpty {
            parts.append("kMDItemUserTags == \"\\(tag)\"")
        }
        return parts.isEmpty ? "false" : parts.joined(separator: " && ")
    }

    private static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        return f.string(from: date)
    }
}
```

**已验证的格式（2026-10-30，Finder 真机）**：真实样本键为 `CompatibleVersion`(1)、`RawQuery`(字符串)、`RawQueryDict{FinderFilesOnly,RawQuery,SearchScopes,UserFilesOnly}`、`SearchCriteria{CurrentFolderPath,FXScope,FXScopeArrayOfPaths}`、`SuggestedAttributes`、`ViewSettings.WindowState`；文件必须是 **XML plist**、位于 `~/Library/Saved Searches`，并带 32 字节 `com.apple.FinderInfo`（byte[9]=0x10）。用该组合生成的 `ff-probe3` 在 Finder 中标题为 `ff-probe3` 且命中已知文件（1 项）；binary plist / 无 FinderInfo 会被当成普通文件（标题带扩展名、0 项）。本 App 额外写 `FlowFinderCriteria` 字典，Finder 忽略未知键，App 可无损回读。
**验证状态（2026-10-30）**：已用 Finder 真实保存的样本确认结构（见上）；Task 1 仍需在真机用 Finder 双击生成的 `.savedSearch` 验证能打开并显示结果；若 FXScope/scope 键导致空结果，按样本调整 `SearchScopes`/`FXScopeArrayOfPaths`，并用 fixture 单测锁定。

**Task 1 fix-round errata（2026-10-30，review；以 `FlowFinder/FlowFinder/Model/SmartFolder.swift` 为准）**：上面的示例代码在以下点已过时——扩展名 RawQuery 必须用括号 + `||` 分组（否则多扩展名返回 0 项）；`applyFinderInfo` 写失败抛 `SavedSearchCodecError.finderInfoFailed` 并由 `write` 传播；sidecar 记录精确 `RawQuery` 且仅在与 plist 一致时可信；空条件 = `FALSEPREDICATE` / `false`（匹配不到任何文件，编辑器拒绝保存空条件）；标签两侧都用精确等值（predicate `ANY kMDItemUserTags ==`）；名称/标签写入 RawQuery 前转义 `\` 与 `"`。

- [ ] **Step 5: 运行测试**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`
Expected: 3 tests 0 failures

- [ ] **Step 6: Finder 互操作验证**

在 `/tmp` 生成一个「名称包含 report」的 `.savedSearch`，双击用 Finder 打开：

```bash
python3 - <<'PY'
import os, plistlib
path = "/tmp/report.savedSearch"
query = 'kMDItemFSName == "*report*"cd'
data = {
  "CompatibleVersion": 1,
  "RawQuery": query,
  "RawQueryDict": {
    "FinderFilesOnly": True,
    "RawQuery": query,
    "SearchScopes": ["kMDQueryScopeComputer"],
    "UserFilesOnly": True,
  },
}
open(path, "wb").write(plistlib.dumps(data, fmt=plistlib.FMT_XML))
info = bytearray(32)
info[9] = 0x10  # kIsSavedSearch；Finder 只认带 FinderInfo 的 XML plist
os.setxattr(path, "com.apple.FinderInfo", bytes(info))
PY
open /tmp/report.savedSearch
```

- 能打开且条件显示正确 → 记录截图；
- 不能打开 → 按上一步假设修正后重试。
截图存 `docs/images/audit-2026-10-30-b3-smart-folders/savedsearch-finder.png`。

- [ ] **Step 7: 提交**

```bash
git add FlowFinder/FlowFinder/Model/SmartFolder.swift FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj docs/images/audit-2026-10-30-b3-smart-folders
git commit -m "feat(smartfolders): add criteria and savedSearch codec"
```

---

### Task 2: 智能文件夹服务与侧栏区块

**Files:**
- Modify: `FlowFinder/FlowFinder/Model/SmartFolder.swift`（`SmartFolderService`）
- Modify: `FlowFinder/FlowFinder/UI/SidebarView.swift`（新区块）
- Test: `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift`

**Interfaces:**
- Produces: `SmartFolderService.shared`（`folders`、`reload()`、`create(name:criteria:)`、`rename(_:to:)`、`delete(_:)`、`openInFinder(_:)`），`SidebarSectionKind.smartFolders`，`Notification.Name.smartFoldersDidChange`。

- [ ] **Step 1: 写失败测试**

```swift
func testServiceCreatesRenamesAndDeletesSavedSearch() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smarts-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let service = SmartFolderService(directory: dir)
    let folder = try XCTUnwrap(service.create(name: "报表", criteria: SmartFolderCriteria(nameContains: "报表")))
    XCTAssertTrue(FileManager.default.fileExists(atPath: folder.url.path))
    XCTAssertEqual(service.folders.map(\.name), ["报表"])

    let renamed = try XCTUnwrap(service.rename(folder, to: "月度报表"))
    XCTAssertEqual(renamed.name, "月度报表")
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.url.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.url.path))

    service.delete(renamed)
    XCTAssertTrue(service.folders.isEmpty)
}
```

- [ ] **Step 2: 运行确认失败**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`

- [ ] **Step 3: 实现 SmartFolderService**

```swift
final class SmartFolderService {
    static let shared = SmartFolderService()
    private(set) var folders: [SmartFolder] = []
    private let directory: URL

    init(directory: URL = SmartFolderService.defaultDirectory()) {
        self.directory = directory
        reload()
    }

    static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Saved Searches", isDirectory: true)
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        folders = urls.filter { $0.pathExtension == "savedSearch" }
            .compactMap(SavedSearchCodec.read)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        NotificationCenter.default.post(name: .smartFoldersDidChange, object: nil)
    }

    func create(name: String, criteria: SmartFolderCriteria) throws -> SmartFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let url = uniqueURL(for: trimmed)
        let folder = SmartFolder(url: url, name: trimmed, criteria: criteria)
        try SavedSearchCodec.write(folder, to: url)
        reload()
        return folder
    }

    func rename(_ folder: SmartFolder, to newName: String) throws -> SmartFolder? {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let url = uniqueURL(for: trimmed)
        let updated = SmartFolder(url: url, name: trimmed, criteria: folder.criteria)
        try SavedSearchCodec.write(updated, to: url)
        try? FileManager.default.removeItem(at: folder.url)
        reload()
        return updated
    }

    func delete(_ folder: SmartFolder) {
        try? FileManager.default.removeItem(at: folder.url)
        reload()
    }

    func openInFinder(_ folder: SmartFolder) {
        NSWorkspace.shared.open(folder.url)
    }

    private func uniqueURL(for name: String) -> URL {
        var candidate = directory.appendingPathComponent("\(name).savedSearch")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(name) \(index).savedSearch")
            index += 1
        }
        return candidate
    }
}

extension Notification.Name {
    static let smartFoldersDidChange = Notification.Name("SmartFoldersDidChange")
    static let openSmartFolderRequested = Notification.Name("OpenSmartFolderRequested")
    static let createSmartFolderRequested = Notification.Name("CreateSmartFolderRequested")
}
```

- [ ] **Step 4: 侧栏区块**

`SidebarView.swift`：
- `SidebarSectionKind` 增加 `.smartFolders`，title「智能文件夹」。
- 在标签区之后加一个 `smartFoldersSectionView`：标题 + 右上「+」；内容用 `NSStackView` 行（`SF Symbol "sparkle.magnifyingglass"` + 名称），点击通知 `.openSmartFolderRequested`（userInfo 带 `SmartFolder`）；右键菜单 打开/重命名/删除/在 Finder 中显示（重命名/删除通过 sheet/确认，调用 service）。
- 观察 `.smartFoldersDidChange` 重建行。
- 空态：一行灰色提示「暂无智能文件夹」。
- 点击「+」发 `.createSmartFolderRequested`，由 `MainWindowController` 打开编辑 sheet（Task 3）。

关键代码（放在 `SidebarView`）：

```swift
private let smartFoldersStack = NSStackView()
private var smartFoldersHeader: NSView!

private func buildSmartFoldersSection() -> NSView {
    let add = NSButton(image: FFChromeIcon.image(.plus, size: 11), target: self,
                       action: #selector(addSmartFolderTapped))
    add.isBordered = false
    smartFoldersHeader = makeSidebarSectionHeader("智能文件夹", accessory: add)
    smartFoldersStack.orientation = .vertical
    smartFoldersStack.alignment = .leading
    smartFoldersStack.spacing = 2
    rebuildSmartFolders()
    let stack = NSStackView(views: [smartFoldersHeader, smartFoldersStack])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    return stack
}

private func rebuildSmartFolders() {
    smartFoldersStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
    let folders = SmartFolderService.shared.folders
    guard !folders.isEmpty else {
        let empty = NSTextField(labelWithString: "暂无智能文件夹")
        empty.font = NSFont.systemFont(ofSize: 11)
        empty.textColor = .tertiaryLabelColor
        smartFoldersStack.addArrangedSubview(empty)
        return
    }
    for folder in folders {
        let button = NSButton(title: folder.name, target: self, action: #selector(smartFolderTapped(_:)))
        button.bezelStyle = .inline
        button.isBordered = false
        button.alignment = .left
        button.image = NSImage(systemSymbolName: "sparkle.magnifyingglass", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.representedObject = folder.url
        smartFoldersStack.addArrangedSubview(button)
    }
}

@objc private func smartFolderTapped(_ sender: NSButton) {
    guard let url = sender.representedObject as? URL,
          let folder = SmartFolderService.shared.folders.first(where: { $0.url == url }) else { return }
    NotificationCenter.default.post(name: .openSmartFolderRequested, object: nil,
                                    userInfo: ["folder": folder])
}

@objc private func addSmartFolderTapped() {
    NotificationCenter.default.post(name: .createSmartFolderRequested, object: nil)
}
```

并在 `init` 里观察 `.smartFoldersDidChange` → `rebuildSmartFolders()`；`SidebarSectionKind` 加 `.smartFolders` 并把该视图插入标签区之后。

- [ ] **Step 5: 运行测试**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`
Expected: 4 tests 0 failures

- [ ] **Step 6: 提交**

```bash
git add FlowFinder/FlowFinder/Model/SmartFolder.swift FlowFinder/FlowFinder/UI/SidebarView.swift FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift
git commit -m "feat(smartfolders): add service and sidebar section"
```

---

### Task 3: 新建/编辑 sheet 与从搜索保存

**Files:**
- Create: `FlowFinder/FlowFinder/UI/FFSmartFolderSheets.swift`
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController.swift`（观察新建请求）
- Modify: `FlowFinder/FlowFinder/UI/PaneToolbar.swift` / 搜索结果视图（「保存为智能文件夹」入口）
- Modify: `FlowFinder/FlowFinder.xcodeproj/project.pbxproj`
- Test: `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift`

**Interfaces:**
- Produces: `FFSmartFolderEditorSheetController`（`init(folder: SmartFolder?, initialCriteria: SmartFolderCriteria?)`、`onSave`）、`TagManagerLayout` 无关；`SmartFolderSaveAction.title`。

- [ ] **Step 1: 注册 FFSmartFolderSheets.swift**

ID `FFB310000000000000000007`/`FFB310000000000000000008`；加入 UI group 与 App Sources。

- [ ] **Step 2: 写失败测试（搜索条件→智能文件夹条件）**

```swift
func testCriteriaFromSearchKeywords() {
    let criteria = SmartFolderCriteria.fromSearch(query: "报表 png", tags: ["工作"])
    XCTAssertEqual(criteria.nameContains, "报表 png")
    XCTAssertEqual(criteria.tags, ["工作"])
}
```

- [ ] **Step 3: 实现 `fromSearch` 与 sheet**

```swift
extension SmartFolderCriteria {
    static func fromSearch(query: String, tags: [String]) -> SmartFolderCriteria {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return SmartFolderCriteria(nameContains: trimmed.isEmpty ? nil : trimmed, tags: tags)
    }
}
```

`FFSmartFolderEditorSheetController`：
- 名称 `NSTextField`；
- 名称包含 `NSTextField`；
- 类型/扩展名 `NSTextField`（逗号分隔，转小写去点）；
- 大小两个 `NSTextField`（留空 = 不限）；
- 修改日期两个 `NSDatePicker` + 「不限」checkbox；
- 标签 `NSButton` 打开多选 popover（列出 `TagLibraryStore.shared.tags`，复选框）；
- 实时命中数：300ms 防抖后 `SmartFolderQueryController.count(criteria:)` 调 Spotlight 计数；未索引卷显示「未建立索引」；
- 保存：name 非空；`SmartFolderService.create/rename`；关闭 sheet；发 `.smartFoldersDidChange`。

从搜索保存入口：在 `SearchPanelController` 的 resultsHeaderContainer 加按钮「保存为智能文件夹」，点击后用当前 `query` + 已选标签构造 `initialCriteria` 并打开 sheet；侧栏「+」用空条件打开。

- [ ] **Step 4: 运行测试**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`
Expected: 5 tests 0 failures

- [ ] **Step 5: 提交**

```bash
git add FlowFinder/FlowFinder/UI/FFSmartFolderSheets.swift FlowFinder/FlowFinder/UI/MainWindowController.swift FlowFinder/FlowFinder/UI/SearchPanelController.swift FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj
git commit -m "feat(smartfolders): add editor and save-from-search"
```

---

### Task 4: 以文件标签页打开智能文件夹（虚拟源）

**Files:**
- Modify: `FlowFinder/FlowFinder/Model/PaneState.swift`
- Modify: `FlowFinder/FlowFinder/UI/PaneTabs.swift`（标题）
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController.swift`（打开请求）
- Modify: `FlowFinder/FlowFinder/UI/FileListView.swift`（只读守卫：禁止拖入/新建）
- Create: `FlowFinder/FlowFinder/Model/SmartFolderQueryController.swift` 或并入 `SmartFolder.swift`
- Test: `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift`

**Interfaces:**
- Produces: `PaneState.smartFolder: SmartFolder?`、`PaneState.isSmartFolder: Bool`、`PaneState.loadSmartFolder(_:)`、`PaneTabSession.title` 对智能文件夹返回其名称；`SmartFolderQueryController.load(criteria:completion:) -> [FileEntry]`。

- [ ] **Step 1: 写失败测试（查询结果→FileEntry）**

```swift
func testEntriesBuiltFromSpotlightPaths() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smartq-\(UUID())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("报表.png")
    try Data().write(to: url)

    let entries = SmartFolderQueryController.entries(from: [url.path])
    XCTAssertEqual(entries.count, 1)
    XCTAssertEqual(entries[0].name, "报表.png")
    XCTAssertFalse(entries[0].isDirectory)
}
```

Spotlight 实际查询在 Step 4 的真机走查里验证；单测只验证「路径 → FileEntry」纯函数，避免依赖 CI 的 Spotlight 索引状态。

- [ ] **Step 2: 实现查询与 PaneState 虚拟源**

```swift
final class SmartFolderQueryController {
    private var query: NSMetadataQuery?
    private var handler: (([FileEntry]) -> Void)?

    static func entries(from paths: [String]) -> [FileEntry] {
        paths.compactMap { path in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            let modified = (attrs?[.modificationDate] as? Date) ?? Date()
            return FileEntry(path: path,
                             name: (path as NSString).lastPathComponent,
                             isDirectory: isDir.boolValue,
                             size: size,
                             modificationDate: modified)
        }
    }

    func start(criteria: SmartFolderCriteria, handler: @escaping ([FileEntry]) -> Void) {
        stop()
        self.handler = handler
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.predicate = SmartFolderQuery.predicate(for: criteria)
        query.notificationBatchingInterval = 0.5
        NotificationCenter.default.addObserver(self, selector: #selector(gathered(_:)),
                                               name: .NSMetadataQueryDidFinishGathering, object: query)
        NotificationCenter.default.addObserver(self, selector: #selector(gathered(_:)),
                                               name: .NSMetadataQueryDidUpdate, object: query)
        self.query = query
        query.start()
    }

    func stop() {
        if let query {
            query.stop()
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query)
            NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidUpdate, object: query)
        }
        query = nil
        handler = nil
    }

    @objc private func gathered(_ note: Notification) {
        guard let query = note.object as? NSMetadataQuery else { return }
        query.disableUpdates()
        var paths: [String] = []
        for index in 0..<query.resultCount {
            guard let item = query.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: "kMDItemPath") as? String else { continue }
            paths.append(path)
        }
        query.enableUpdates()
        let entries = Self.entries(from: paths)
        DispatchQueue.main.async { [weak self] in self?.handler?(entries) }
    }
}
```

`PaneState`：
- 增加 `var smartFolder: SmartFolder?`（state 内或 view model 内；建议放在 `PaneState`，随 captureSession 复制）。
- `var isSmartFolder: Bool { smartFolder != nil }`。
- `func loadSmartFolder(_ folder: SmartFolder)`：设置 `state.smartFolder`、`state.path = folder.url.path`（仅用于会话标识）、`state.isLoading = true`，启动 `SmartFolderQueryController` 加载，结果回主线程设置 `allFiles`/`state.files`、`state.isLoading=false`，post `.paneDidFinishLoading`（userInfo path=folder.url.path）。
- `loadDirectory()` 开头：`if let folder = smartFolder { loadSmartFolder(folder); return }`。
- 导航/`navigate(to realPath)`：先清空 `smartFolder` 与查询控制器，再走原目录加载。
- `deinit/切换标签`：停止查询。

`PaneTabs.swift` 标题：`if let smart = state.smartFolder { return smart.name }`。

`MainWindowController` 观察 `.openSmartFolderRequested`：
- 在当前活动栏新建/复用文件标签：`var session = PaneTabSession(state: PaneState()); session.state.loadSmartFolder(folder)`；add + select；单栏时按工具落栏规则？智能文件夹按文件标签处理：直接加在当前栏。

只读守卫：
- `FileListView` 的拖放 `validateDrop` / `acceptDrop` 若 `viewModel.isSmartFolder` 返回 `[]`/false；
- 新建文件夹/粘贴/新建文件菜单 `validateMenuItem` 与 action 在智能文件夹时禁用；
- 允许打开、QuickLook、复制、移动、删除、标签、批量重命名（作用于真实文件）；
- 智能文件夹内文件操作后刷新查询（TagService/FSEvents 已触发列表刷新；另在操作完成回调里 `viewModel.reloadSmartFolder()`）。

`PaneState` 关键代码（`loadSmartFolder` 放在现有 `loadDirectory` 旁）：

```swift
private var smartFolderQuery: SmartFolderQueryController?

var isSmartFolder: Bool { state.smartFolder != nil }

func loadSmartFolder(_ folder: SmartFolder) {
    state.smartFolder = folder
    state.path = folder.url.path
    state.searchQuery = ""
    state.tagFilter = nil
    state.isLoading = true
    cancelPagination()
    smartFolderQuery?.stop()
    let controller = SmartFolderQueryController()
    smartFolderQuery = controller
    controller.start(criteria: folder.criteria) { [weak self] entries in
        guard let self, self.state.smartFolder?.url == folder.url else { return }
        self.allFiles = entries
        self.state.files = entries
        self.state.isLoading = false
        NotificationCenter.default.post(name: .paneDidFinishLoading, object: nil,
                                        userInfo: ["path": folder.url.path, "entries": entries])
    }
}

func reloadSmartFolder() {
    guard let folder = state.smartFolder else { return }
    loadSmartFolder(folder)
}
```

`loadDirectory()` 首行加：

```swift
if let folder = state.smartFolder { loadSmartFolder(folder); return }
```

（实现时用 `state.smartFolder`；`captureSession()`/`PaneState` 的复制需包含该字段，确保切标签不丢。）

- [ ] **Step 3: 编译与单测**

Run: `-only-testing:FlowFinderTests/SmartFolderTests`
Expected: 6 tests 0 failures

- [ ] **Step 4: 真机走查**

侧栏「+」建「报表」智能文件夹 → 打开 → 列表显示 Spotlight 结果 → 排序/打开/QuickLook → 拖入被拒绝 → 关闭标签再打开（会话内）保留。未索引卷（SMB）打开提示不可用。截图存 `docs/images/audit-2026-10-30-b3-smart-folders/`。

- [ ] **Step 5: 提交**

```bash
git add FlowFinder/FlowFinder/Model/PaneState.swift FlowFinder/FlowFinder/Model/SmartFolder.swift FlowFinder/FlowFinder/UI/PaneTabs.swift FlowFinder/FlowFinder/UI/MainWindowController.swift FlowFinder/FlowFinder/UI/FileListView.swift FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift docs/images/audit-2026-10-30-b3-smart-folders
git commit -m "feat(smartfolders): open saved search as read-only file tab"
```

---

### Task 5: 收口（深色/AX/回归/文档/部署）

**Files:**
- Modify: `docs/HANDOVER.md`
- Modify: `docs/REQUIREMENTS-LEDGER.md`
- Modify: `docs/design/dashboard/assets/data.js`
- Modify: `docs/design/dashboard/assets/project-data.js`

- [ ] **Step 1: 深色/AX 走查**

深色下检查：侧栏智能文件夹区块、空态、新建/编辑 sheet、结果页、未索引提示；AX：行可聚焦、按钮有 label、右键菜单可键盘操作。截图存 `docs/images/audit-2026-10-30-b3-smart-folders-final/`。

- [ ] **Step 2: 全量回归**

同标签计划的命令（跳过 3 个既有环境/失败项），记录实际数字；新增测试全绿。

- [ ] **Step 3: 文档与仪表盘**

- `data.js`：新增或复用「智能文件夹」条目（若仪表盘无独立模块，则在 sidebar 模块 gaps/evidence 记录）；B3 batch acceptance 追加「智能文件夹：.savedSearch 互操作 + Spotlight 结果」。
- `project-data.js`：todos 去掉智能文件夹。
- `HANDOVER.md` 新增 §1.51；`REQUIREMENTS-LEDGER.md` 追加本轮行。

- [ ] **Step 4: 构建部署**

```bash
make build
```

记录版本号；桌面副本覆盖并重启；TCC 未授权项照常注明。

- [ ] **Step 5: 提交**

```bash
git add docs/HANDOVER.md docs/REQUIREMENTS-LEDGER.md docs/design/dashboard/assets/data.js docs/design/dashboard/assets/project-data.js docs/images/audit-2026-10-30-b3-smart-folders-final
git commit -m "docs(smartfolders): record B3 smart folder acceptance"
```

---

## 自检记录

- Spec 覆盖：标准 `.savedSearch`（Task 1）、侧栏区块（Task 2）、搜索保存+编辑器（Task 3）、Spotlight 全局求值 + 文件标签页打开 + 只读成员（Task 4）、深色/AX/回归/部署（Task 5）。
- 假设：Finder 的 `.savedSearch` plist 键名/比较符结构需在 Task 1 用 Finder 双击验证；不通过则按 Finder 生成样本修正，未通过前不进入后续任务。
- 类型一致性：`SmartFolderCriteria`、`SmartFolder`、`SavedSearchCodec`、`SmartFolderQueryController` 在 Task 2-4 复用同名签名。
