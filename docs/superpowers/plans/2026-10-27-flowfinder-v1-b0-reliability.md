# B0 · 可靠性修复 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 修掉 V1 重设计前必须清掉的 P0/P1：目录枚举误报超时与线程泄漏、撤销复制误删、窗口越屏、双栏→单栏丢标签。

**Architecture:** 新代码进 `Core` 目录（`UI/FFWindowGeometry`、`Model/FFTabMergePolicy`、`Service/FFDirectoryService`、`Service/FFCopyUndo`），旧调用点做最小替换；不改视觉。

**Tech Stack:** Swift 5.9+ / AppKit / Swift Concurrency / XCTest / OperationQueue。

**Spec:** `docs/SPEC-2026-10-26-V1-REDESIGN.md`（§14.4 / §14.5 / §3.1 / §3.3）
**Roadmap:** `docs/superpowers/plans/2026-10-27-flowfinder-v1-roadmap.md`

## Global Constraints

- 不改变最低系统（B0 仍为 12.0；抬到 26.0 是 B1 的事）。
- 测试命令：`make swift-test`；测试 home `/tmp/flowfinder-test-home`。
- 迭代构建不要用 `make build`（它会覆盖桌面副本并重启）；用：
  `xcodebuild -project FlowFinder/FlowFinder.xcodeproj -target FlowFinder SYMROOT=~/Library/Caches/FlowFinderBuild/Products OBJROOT=~/Library/Caches/FlowFinderBuild/Intermediates ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -configuration Debug build`
- 每新增一个 Swift 文件，必须同时加入 `FlowFinder` target 与 `FlowFinderTests` target（Xcode 或 `project.pbxproj`）；构建通过才算完成。
- 每个任务一个 commit；不 `--no-verify`；不主动 push。
- 先写失败测试，再写实现；测试必须能在 CI/本机 `make swift-test` 跑通。

---

## File Structure

| 文件 | 职责 |
|---|---|
| `FlowFinder/FlowFinder/UI/FFWindowGeometry.swift` | 纯几何：把窗口 frame 夹进可见屏幕 |
| `FlowFinder/FlowFinder/Model/FFTabMergePolicy.swift` | 纯逻辑：双→单标签合并（MRU、自动标签剔除） |
| `FlowFinder/FlowFinder/Service/FFDirectoryService.swift` | Swift 目录枚举：预取键、有界并发、可取消 |
| `FlowFinder/FlowFinder/Service/FFCopyUndo.swift` | 复制撤销凭证与安全删除策略 |
| `FlowFinder/Tests/FlowFinderTests/FFWindowGeometryTests.swift` | 几何单测 |
| `FlowFinder/Tests/FlowFinderTests/FFTabMergePolicyTests.swift` | 合并策略单测 |
| `FlowFinder/Tests/FlowFinderTests/FFDirectoryServiceTests.swift` | 枚举/取消/并发上限单测 |
| `FlowFinder/Tests/FlowFinderTests/FFCopyUndoTests.swift` | 凭证/误删防护单测 |

---

### Task 1: 窗口夹回可见屏幕

**Files:**
- Create: `FlowFinder/FlowFinder/UI/FFWindowGeometry.swift`
- Test: `FlowFinder/Tests/FlowFinderTests/FFWindowGeometryTests.swift`
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController.swift`（`applyPaneMode()`，约 2776；双栏切换入口约 2671）

**Interfaces:**
- Produces: `FFWindowGeometry.clamped(_ frame: NSRect, visible: NSRect) -> NSRect`

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import FlowFinder

final class FFWindowGeometryTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 0, width: 1920, height: 1055)

    func testWideDualWindowIsPulledInside() {
        let frame = NSRect(x: 945, y: 30, width: 1400, height: 900)
        let result = FFWindowGeometry.clamped(frame, visible: visible)
        XCTAssertLessThanOrEqual(result.maxX, visible.maxX)
        XCTAssertGreaterThanOrEqual(result.minX, visible.minX)
        XCTAssertEqual(result.size, frame.size)
    }

    func testNarrowWindowKeepsPositionWhenAlreadyVisible() {
        let frame = NSRect(x: 945, y: 30, width: 804, height: 900)
        XCTAssertEqual(FFWindowGeometry.clamped(frame, visible: visible), frame)
    }

    func testWindowLargerThanScreenIsShrunk() {
        let frame = NSRect(x: 0, y: 0, width: 2400, height: 1400)
        let result = FFWindowGeometry.clamped(frame, visible: visible)
        XCTAssertEqual(result.size, visible.size)
        XCTAssertEqual(result.origin, visible.origin)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `make swift-test 2>&1 | grep -E "FFWindowGeometry|error:" | head`
Expected: 编译失败，`cannot find 'FFWindowGeometry' in scope`。

- [ ] **Step 3: 实现**

```swift
import AppKit

enum FFWindowGeometry {
    /// 把窗口夹进可见屏幕：先缩到屏幕内，再夹住原点。
    static func clamped(_ frame: NSRect, visible: NSRect) -> NSRect {
        var result = frame
        result.size.width = min(frame.width, visible.width)
        result.size.height = min(frame.height, visible.height)
        let maxX = visible.maxX - result.width
        let maxY = visible.maxY - result.height
        result.origin.x = min(max(frame.minX, visible.minX), maxX)
        result.origin.y = min(max(frame.minY, visible.minY), maxY)
        return result
    }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `make swift-test 2>&1 | grep -E "FFWindowGeometry|TEST SUCCEEDED|TEST FAILED" | tail -5`
Expected: `TEST SUCCEEDED`。

- [ ] **Step 5: 接入模式切换**

在 `applyPaneMode()` 设置完 frame 之后、以及双栏/单栏切换完成之后，追加：

```swift
if let screen = window?.screen ?? NSScreen.main {
    let clamped = FFWindowGeometry.clamped(window.frame, visible: screen.visibleFrame)
    if clamped != window.frame {
        window.setFrame(clamped, display: true, animate: false)
    }
}
```

- [ ] **Step 6: 构建 + 真机复核**

构建命令见 Global Constraints。真机：把窗口拖到 `x=945`，切双栏，读 `window_capture list`，确认 `x + w <= 1920`。

- [ ] **Step 7: Commit**

```bash
git add FlowFinder/FlowFinder/UI/FFWindowGeometry.swift FlowFinder/Tests/FlowFinderTests/FFWindowGeometryTests.swift FlowFinder/FlowFinder/UI/MainWindowController.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj
git commit -m "fix(window): clamp window frame to visible screen on mode switch"
```

---

### Task 2: 双栏→单栏标签合并（MRU）

**Files:**
- Modify: `FlowFinder/FlowFinder/UI/PaneTabs.swift`（`PaneTabSession` 约 7-26；`select/add/insert` 约 48-103）
- Create: `FlowFinder/FlowFinder/Model/FFTabMergePolicy.swift`
- Test: `FlowFinder/Tests/FlowFinderTests/FFTabMergePolicyTests.swift`
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController+Tabs.swift`（`transferTab` 的折叠路径约 156-172；单/双栏切换主入口）
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController.swift`（双栏切换入口约 2671、`applyPaneMode` 约 2776）

**Interfaces:**
- Produces: `FFTabMergePolicy.merge(left:leftActive:right:rightActive:unusedAutoIDs:) -> FFTabMergeResult`
- Adds: `PaneTabSession.lastUsedAt: Date`、`PaneTabSession.isAutoCreatedDefault: Bool`

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import FlowFinder

final class FFTabMergePolicyTests: XCTestCase {
    private func session(_ path: String, used: TimeInterval, auto: Bool = false) -> PaneTabSession {
        var s = PaneTabSession(state: PaneState(path: path))
        s.lastUsedAt = Date(timeIntervalSince1970: used)
        s.isAutoCreatedDefault = auto
        return s
    }

    func testMergesRightTabsAndUsesMostRecentlyUsedAsActive() {
        let left = [session("/a", used: 10), session("/b", used: 20)]
        let right = [session("/c", used: 30), session("/d", used: 5)]
        let result = FFTabMergePolicy.merge(
            left: left, leftActive: 0, right: right, rightActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.map { $0.state.path }, ["/c", "/b", "/a", "/d"])
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/c")
    }

    func testDropsUnusedAutoCreatedDefaultTab() {
        let auto = session("/default", used: 40, auto: true)
        let result = FFTabMergePolicy.merge(
            left: [session("/a", used: 10)], leftActive: 0,
            right: [auto, session("/c", used: 30)], rightActive: 1,
            unusedAutoIDs: [auto.id])
        XCTAssertFalse(result.tabs.contains { $0.id == auto.id })
        XCTAssertEqual(result.tabs[result.activeIndex].state.path, "/c")
    }

    func testKeepsAllTabsWhenNoAutoIDs() {
        let left = [session("/a", used: 10)]
        let right = [session("/b", used: 20)]
        let result = FFTabMergePolicy.merge(
            left: left, leftActive: 0, right: right, rightActive: 0, unusedAutoIDs: [])
        XCTAssertEqual(result.tabs.count, 2)
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `make swift-test 2>&1 | grep -E "FFTabMergePolicy|error:" | head`
Expected: `cannot find 'FFTabMergePolicy'`。

- [ ] **Step 3: 加字段**

在 `PaneTabs.swift` 的 `PaneTabSession` 中加：

```swift
var lastUsedAt: Date = .distantPast
var isAutoCreatedDefault: Bool = false
```

在 `PaneTabsStore.select/add/insert` 设置 `activeIndex` 之后加：

```swift
tabs[activeIndex].lastUsedAt = Date()
```

- [ ] **Step 4: 实现合并策略**

```swift
import Foundation

struct FFTabMergeResult {
    let tabs: [PaneTabSession]
    let activeIndex: Int
}

enum FFTabMergePolicy {
    static func merge(
        left: [PaneTabSession],
        leftActive: Int,
        right: [PaneTabSession],
        rightActive: Int,
        unusedAutoIDs: Set<UUID>
    ) -> FFTabMergeResult {
        let keptRight = right.filter { !unusedAutoIDs.contains($0.id) && !$0.isPlaceholder }
        let keptLeft = left.filter { !$0.isPlaceholder }
        let activeID = keptRight.indices.contains(rightActive)
            ? keptRight[rightActive].id
            : (keptLeft.indices.contains(leftActive) ? keptLeft[leftActive].id : nil)
        var all = keptLeft + keptRight
        all.sort { $0.lastUsedAt > $1.lastUsedAt }
        let index = all.firstIndex { $0.id == activeID } ?? 0
        return FFTabMergeResult(tabs: all, activeIndex: index)
    }
}
```

- [ ] **Step 5: 跑测试确认通过**

Run: `make swift-test 2>&1 | grep -E "FFTabMergePolicy|TEST SUCCEEDED|TEST FAILED" | tail -5`
Expected: `TEST SUCCEEDED`。

- [ ] **Step 6: 接入双→单**

在折叠路径（`transferTab` 的 `isSinglePaneMode = true` 之前，以及单/双栏切换的收起分支）读取右栏 `tabsStore(for: .right)`，计算：

```swift
let rightStore = tabsStore(for: .right)!
let leftStore = tabsStore(for: .left)!
let result = FFTabMergePolicy.merge(
    left: leftStore.tabs, leftActive: leftStore.activeIndex,
    right: rightStore.tabs, rightActive: rightStore.activeIndex,
    unusedAutoIDs: rightStore.tabs.filter(\.isAutoCreatedDefault).map(\.id).reduce(into: []) { $0.insert($1) })
leftStore.replaceAll(result.tabs, activeIndex: result.activeIndex)
```

`replaceAll` 在 `PaneTabsStore` 新增：

```swift
func replaceAll(_ newTabs: [PaneTabSession], activeIndex index: Int) {
    guard !newTabs.isEmpty else { return }
    tabs = newTabs
    activeIndex = min(max(index, 0), tabs.count - 1)
    tabs[activeIndex].lastUsedAt = Date()
}
```

在单→双创建默认标签处设置 `session.isAutoCreatedDefault = true`；在 `updateActiveState` 中，如果路径变化，置 `false`。

- [ ] **Step 7: 构建 + 真机**

真机：双栏左桌面 + 右 AI 生图，切单栏，确认两标签都在，当前是最近使用的那个；再切回双栏，确认右栏只新建一个默认标签。

- [ ] **Step 8: Commit**

```bash
git add FlowFinder/FlowFinder/UI/PaneTabs.swift FlowFinder/FlowFinder/Model/FFTabMergePolicy.swift FlowFinder/Tests/FlowFinderTests/FFTabMergePolicyTests.swift FlowFinder/FlowFinder/UI/MainWindowController+Tabs.swift FlowFinder/FlowFinder/UI/MainWindowController.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj
git commit -m "fix(tabs): merge right-pane tabs into left on collapse with MRU order"
```

---

### Task 3: 撤销复制不再误删目标

**Files:**
- Create: `FlowFinder/FlowFinder/Service/FFCopyUndo.swift`
- Test: `FlowFinder/Tests/FlowFinderTests/FFCopyUndoTests.swift`
- Modify: `FlowFinder/FlowFinder/UI/FileGridView.swift`（`undoDragCopy` 约 1187-1203）
- Modify: `FlowFinder/FlowFinder/UI/FileListView.swift`（对应撤销复制实现约 1463-1540）
- Modify: `FlowFinder/FlowFinder/UI/MainWindowController+MenuActions.swift`（撤销/重做约 380-460）
- Modify: `FlowFinder/FlowFinder/Model/PaneState.swift`（撤销复制约 627-720）

**Interfaces:**
- Produces: `FFCopyReceipt.read(_:) throws -> FFCopyReceipt`、`FFCopyUndoPolicy.undo(_:remover:) throws -> Bool`、`FFMovingToTrash`

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import FlowFinder

final class FFCopyUndoTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private final class FakeTrash: FFMovingToTrash {
        var trashed: [URL] = []
        func trash(_ url: URL) throws { trashed.append(url) }
    }

    func testUndoTrashesUnchangedDestination() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        let trash = FakeTrash()
        XCTAssertTrue(try FFCopyUndoPolicy.undo(receipt, remover: trash))
        XCTAssertEqual(trash.trashed, [dst])
    }

    func testUndoSkipsWhenDestinationChanged() throws {
        let dst = root.appendingPathComponent("copy.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        try Data("changed!".utf8).write(to: dst)
        let trash = FakeTrash()
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: trash))
        XCTAssertTrue(trash.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dst.path))
    }

    func testUndoSkipsWhenDestinationMissing() throws {
        let dst = root.appendingPathComponent("gone.txt")
        try Data("hello".utf8).write(to: dst)
        let receipt = try FFCopyReceipt.read(dst)
        try FileManager.default.removeItem(at: dst)
        XCTAssertFalse(try FFCopyUndoPolicy.undo(receipt, remover: FakeTrash()))
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `make swift-test 2>&1 | grep -E "FFCopyUndo|error:" | head`
Expected: `cannot find 'FFCopyReceipt'`。

- [ ] **Step 3: 实现**

```swift
import Foundation

protocol FFMovingToTrash {
    func trash(_ url: URL) throws
}

struct FFTrashMover: FFMovingToTrash {
    func trash(_ url: URL) throws {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
    }
}

struct FFCopyReceipt {
    let destination: URL
    let fileSize: UInt64
    let modified: Date
    let identifier: NSObject?

    static func read(_ url: URL) throws -> FFCopyReceipt {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]
        let v = try url.resourceValues(forKeys: keys)
        return FFCopyReceipt(
            destination: url,
            fileSize: UInt64(v.fileSize ?? 0),
            modified: v.contentModificationDate ?? .distantPast,
            identifier: v.fileResourceIdentifier as? NSObject)
    }

    func matchesCurrentFile() -> Bool {
        guard let now = try? Self.read(destination) else { return false }
        guard now.fileSize == fileSize, now.modified == modified else { return false }
        if let identifier, let current = now.identifier { return identifier.isEqual(current) }
        return true
    }
}

enum FFCopyUndoPolicy {
    /// 只有目标仍是复制时那一份文件才移到废纸篓；被覆盖/替换则跳过。
    @discardableResult
    static func undo(_ receipt: FFCopyReceipt, remover: FFMovingToTrash) throws -> Bool {
        guard receipt.matchesCurrentFile() else { return false }
        try remover.trash(receipt.destination)
        return true
    }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `make swift-test 2>&1 | grep -E "FFCopyUndo|TEST SUCCEEDED|TEST FAILED" | tail -5`
Expected: `TEST SUCCEEDED`。

- [ ] **Step 5: 替换撤销里的 `deleteFile`**

四个调用点的模式相同：**复制完成时**为每个目标保存凭证，**撤销时**用凭证校验。以 `FileGridView` 为例：

```swift
// 复制成功后（同一批操作里）：
var receipts: [String: FFCopyReceipt] = [:]
for (_, dst) in pairs {
    let url = URL(fileURLWithPath: dst)
    if let receipt = try? FFCopyReceipt.read(url) { receipts[dst] = receipt }
}
```

撤销时：

```swift
for (dst, receipt) in receipts {
    do {
        if try !FFCopyUndoPolicy.undo(receipt, remover: FFTrashMover()) {
            FFDebug.log("[UNDO] 目标已变化，跳过删除: \(dst)")
        }
    } catch {
        FFDebug.log("[UNDO] 移到废纸篓失败: \(dst) \(error)")
    }
}
```

把 `receipts` 随 `pairs` 一起捕获到 undo 闭包里。**不允许**在撤销时才 `FFCopyReceipt.read`（那会永远匹配自己，等于没校验）。四个调用点都按此模式改，不允许再出现无条件 `deleteFile`。

- [ ] **Step 6: 构建 + 真机**

真机：复制文件 A→B，修改 B，⌘Z；B 必须还在并弹提示（或静默跳过 + 日志），不得消失。再复制 A→C，⌘Z；C 进废纸篓，⌘⇧Z 可恢复。

- [ ] **Step 7: Commit**

```bash
git add FlowFinder/FlowFinder/Service/FFCopyUndo.swift FlowFinder/Tests/FlowFinderTests/FFCopyUndoTests.swift FlowFinder/FlowFinder/UI/FileGridView.swift FlowFinder/FlowFinder/UI/FileListView.swift FlowFinder/FlowFinder/UI/MainWindowController+MenuActions.swift FlowFinder/FlowFinder/Model/PaneState.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj
git commit -m "fix(undo): verify destination identity before undoing a copy; trash instead of delete"
```

---

### Task 4: Swift 目录枚举（有界并发 + 取消）

**Files:**
- Create: `FlowFinder/FlowFinder/Service/FFDirectoryService.swift`
- Test: `FlowFinder/Tests/FlowFinderTests/FFDirectoryServiceTests.swift`
- Modify: `FlowFinder/FlowFinder/Model/PaneState.swift`（`loadDirectory` 约 1310-1340）

**Interfaces:**
- Produces: `FFDirectoryService.shared.list(path:) async throws -> [FileEntry]`
- Produces: `protocol FFDirectoryListing`（测试注入）

- [ ] **Step 1: 写失败测试**

```swift
import XCTest
@testable import FlowFinder

final class FFDirectoryServiceTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testListsFilesAndDirectoriesWithMetadata() async throws {
        try Data(repeating: 0, count: 12).write(to: root.appendingPathComponent("a.txt"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let service = FFDirectoryService()
        let entries = try await service.list(path: root.path)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first { $0.name == "a.txt" }?.size, 12)
        XCTAssertEqual(entries.first { $0.name == "sub" }?.isDirectory, true)
    }

    func testCancellationDoesNotDeliverResults() async throws {
        let gate = DispatchSemaphore(value: 0)
        let listing = SlowListing(gate: gate)
        let service = FFDirectoryService(listing: listing)
        let task = Task { try await service.list(path: "/slow") }
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
            // expected
        }
        // queue must still work after cancellation
        let entries = try await service.list(path: root.path)
        XCTAssertEqual(entries.count, 0)
    }

    func testConcurrencyIsBounded() async throws {
        let listing = CountingListing(delay: 0.05)
        let service = FFDirectoryService(listing: listing, maxConcurrent: 4)
        try await withThrowingTaskGroup(of: [FileEntry].self) { group in
            for _ in 0..<12 { group.addTask { try await service.list(path: "/x") } }
            for try await _ in group {}
        }
        XCTAssertLessThanOrEqual(listing.maxActive, 4)
    }
}

private final class SlowListing: FFDirectoryListing {
    let gate: DispatchSemaphore
    init(gate: DispatchSemaphore) { self.gate = gate }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        gate.wait()
        return []
    }
}

private final class CountingListing: FFDirectoryListing {
    private let lock = NSLock()
    private var active = 0
    private(set) var maxActive = 0
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        lock.lock(); active += 1; maxActive = max(maxActive, active); lock.unlock()
        Thread.sleep(forTimeInterval: delay)
        lock.lock(); active -= 1; lock.unlock()
        return []
    }
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `make swift-test 2>&1 | grep -E "FFDirectoryService|error:" | head`
Expected: `cannot find 'FFDirectoryService'`。

- [ ] **Step 3: 实现**

```swift
import Foundation

protocol FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry]
}

struct FFFileManagerListing: FFDirectoryListing {
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let children = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [])
        let keySet = Set(keys)
        return try children.map { child in
            let v = try child.resourceValues(forKeys: keySet)
            return FileEntry(
                path: child.path,
                name: child.lastPathComponent,
                isDirectory: v.isDirectory ?? false,
                isFile: v.isRegularFile ?? false,
                isSymlink: v.isSymbolicLink ?? false,
                isHidden: v.isHidden ?? false,
                isSystemProtected: v.isSystemImmutable ?? false,
                size: UInt64(v.fileSize ?? 0),
                modificationDate: v.contentModificationDate ?? .distantPast,
                creationDate: v.creationDate ?? .distantPast,
                tags: [])
        }
    }
}

final class FFDirectoryService {
    static let shared = FFDirectoryService()
    private let queue: OperationQueue
    private let listing: FFDirectoryListing
    private let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey,
        .isSystemImmutableKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey
    ]

    init(listing: FFDirectoryListing = FFFileManagerListing(), maxConcurrent: Int = 4) {
        self.listing = listing
        let q = OperationQueue()
        q.name = "com.flowfinder.directory"
        q.maxConcurrentOperationCount = maxConcurrent
        q.qualityOfService = .userInitiated
        self.queue = q
    }

    func list(path: String) async throws -> [FileEntry] {
        try Task.checkCancellation()
        let box = FFListingBox()
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak operation] in
            if operation?.isCancelled == true {
                box.finish(.failure(CancellationError()))
                return
            }
            box.finish(Result { try self.listing.list(path: path, keys: self.keys) })
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                box.install(cont)
                queue.addOperation(operation)
            }
        } onCancel: {
            operation.cancel()
            box.finish(.failure(CancellationError()))
        }
    }
}

private final class FFListingBox {
    private let lock = NSLock()
    private var result: Result<[FileEntry], Error>?
    private var continuation: CheckedContinuation<[FileEntry], Error>?

    func install(_ cont: CheckedContinuation<[FileEntry], Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            cont.resume(with: result)
            return
        }
        continuation = cont
        lock.unlock()
    }

    func finish(_ newResult: Result<[FileEntry], Error>) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = newResult
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: newResult)
    }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `make swift-test 2>&1 | grep -E "FFDirectoryService|TEST SUCCEEDED|TEST FAILED" | tail -5`
Expected: `TEST SUCCEEDED`。

- [ ] **Step 5: 接入 PaneState.loadDirectory**

把 `DispatchQueue.global(...).async` 里的 `CoreBridge.shared.listDirectory(path: path)` 替换为：

```swift
Task { [weak self] in
    do {
        let entries = try await FFDirectoryService.shared.list(path: path)
        guard let self else { return }
        let sortedEntries = self.sortEntries(entries, field: sortField, ascending: sortAscending)
        await MainActor.run {
            guard self.loadGeneration == generation else { return }
            // ……保留原有 applyFilter / 选中恢复 / afterLoadReady 代码，不重写……
        }
    } catch is CancellationError {
        return
    } catch {
        await MainActor.run {
            guard self.loadGeneration == generation else { return }
            self.state.isLoading = false
            self.state.error = error.localizedDescription
        }
    }
}
```

注意：`sortEntries` 若读取 `self.state`，必须在 MainActor 上调用；若为纯函数，可留在后台。先跑测试与真机确认排序与选中恢复不变。

- [ ] **Step 6: 构建 + 真机**

真机：打开 `AI 生图`（57 项）不再误报超时；快速连续导航 20 次，`ps -M <pid> | wc -l` 的线程数不持续增长；断开/慢目录时 UI 可继续导航。

- [ ] **Step 7: Commit**

```bash
git add FlowFinder/FlowFinder/Service/FFDirectoryService.swift FlowFinder/Tests/FlowFinderTests/FFDirectoryServiceTests.swift FlowFinder/FlowFinder/Model/PaneState.swift FlowFinder/FlowFinder.xcodeproj/project.pbxproj
git commit -m "fix(directory): replace FFI hot path with cancellable bounded Swift enumeration"
```

---

### Task 5: activePane 单源复核

**Files:**
- Read: `FlowFinder/FlowFinder/UI/MainWindowController.swift:408-416`、`WindowFocusModel`
- Modify: 仅在发现 firstResponder 回退时修改
- Test: `FlowFinder/Tests/FlowFinderTests/PaneStoreTests.swift`（追加）

**Interfaces:**
- Consumes: `WindowFocusModel.activePane/activate(_:)`

- [ ] **Step 1: 核查**

Run: `rg -n "firstResponder|activePane" FlowFinder/FlowFinder/UI/MainWindowController*.swift FlowFinder/FlowFinder/UI/*Focus*.swift`
Expected: `activePane` 只经 `focus` 读写；若出现 `firstResponder` 参与 activePane 判定，记录文件与行号。

- [ ] **Step 2: 写测试**

```swift
func testFocusModelIsTheOnlyActivePaneSource() {
    let focus = WindowFocusModel()
    XCTAssertEqual(focus.activePane, .left)
    focus.activate(.right)
    XCTAssertEqual(focus.activePane, .right)
}
```

- [ ] **Step 3: 跑测试**

Run: `make swift-test 2>&1 | grep -E "FocusModel|TEST SUCCEEDED|TEST FAILED" | tail -5`
Expected: PASS。若失败，按实际 API 调整测试（`WindowFocusModel` 的初始化参数），不要改产品代码迁就测试。

- [ ] **Step 4: 删除回退（仅当存在）**

若 Step 1 发现 firstResponder 回退：删除回退分支，所有写入统一走 `focus.activate`；重新跑 Step 3。

- [ ] **Step 5: Commit（有改动才提交）**

```bash
git add FlowFinder/FlowFinder/UI FlowFinder/Tests/FlowFinderTests/PaneStoreTests.swift
git commit -m "refactor(focus): keep activePane single-sourced in WindowFocusModel"
```

---

### Task 6: B0 回归与文档

**Files:**
- Modify: `docs/REQUIREMENTS-LEDGER.md`
- Modify: `docs/HANDOVER.md`
- Read: `docs/SPEC-2026-10-26-V1-REDESIGN.md`

- [ ] **Step 1: 全量测试**

Run: `make swift-test`
Expected: `TEST SUCCEEDED`，失败数 0。

- [ ] **Step 2: 真机五项**

1) `AI 生图` 首开无超时；2) 双栏切换窗口不出屏；3) 复制后修改目标再撤销 → 目标保留；4) 双→单两标签都在且当前为最近使用；5) 连续 20 次单/双切换线程数稳定。

- [ ] **Step 3: 记录数字**

把测试数量、线程数前后、截图路径写进 HANDOVER §B0；台账勾掉对应 P0/P1。

- [ ] **Step 4: Commit**

```bash
git add docs/REQUIREMENTS-LEDGER.md docs/HANDOVER.md
git commit -m "docs: record B0 reliability verification results"
```

---

### Task 7: Rust 复制失败不得删除已存在的目标（P0 follow-up）

**Files:**
- Modify: `rust-core/src/core/parallel_ops.rs:65-80`（`copy_single`）
- Test: `rust-core/src/core/parallel_ops.rs` 的 `#[cfg(test)] mod tests`

**Interfaces:**
- Produces: `fn replace_path_atomically<F>(dst: &Path, copy_into: F) -> io::Result<()>` where `F: FnOnce(&Path) -> io::Result<()>`

- [ ] **Step 1: 写失败测试**

```rust
#[test]
fn test_failed_replace_leaves_existing_destination() {
    let dir = tempdir().unwrap();
    let src = dir.path().join("src.txt");
    let dst = dir.path().join("dst.txt");
    fs::write(&src, b"new").unwrap();
    fs::write(&dst, b"original").unwrap();

    let result = replace_path_atomically(&dst, |tmp| {
        fs::write(tmp, b"partial").unwrap();
        Err(io::Error::new(io::ErrorKind::Other, "simulated failure"))
    });

    assert!(result.is_err());
    assert_eq!(fs::read_to_string(&dst).unwrap(), "original");
    assert!(fs::read_dir(dir.path()).unwrap().all(|e| {
        !e.unwrap().file_name().to_string_lossy().starts_with(".flowfinder-copy-")
    }));
}

#[test]
fn test_replace_overwrites_destination_without_leftovers() {
    let dir = tempdir().unwrap();
    let src = dir.path().join("src.txt");
    let dst = dir.path().join("dst.txt");
    fs::write(&src, b"new").unwrap();
    fs::write(&dst, b"original").unwrap();

    replace_path_atomically(&dst, |tmp| {
        fs::copy(&src, tmp).map(|_| ())
    }).unwrap();

    assert_eq!(fs::read_to_string(&dst).unwrap(), "new");
    assert!(fs::read_dir(dir.path()).unwrap().all(|e| {
        !e.unwrap().file_name().to_string_lossy().starts_with(".flowfinder-copy-")
    }));
}
```

- [ ] **Step 2: 跑测试确认失败**

Run: `cd rust-core && cargo test replace_ -- --nocapture`
Expected: 编译失败 `cannot find function replace_path_atomically`。

- [ ] **Step 3: 实现**

```rust
fn replace_path_atomically<F>(dst: &Path, copy_into: F) -> io::Result<()>
where
    F: FnOnce(&Path) -> io::Result<()>,
{
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let parent = dst.parent().unwrap_or_else(|| Path::new("."));
    let unique = format!(
        ".flowfinder-copy-{}-{}",
        std::process::id(),
        COUNTER.fetch_add(1, Ordering::Relaxed)
    );
    let temp = parent.join(&unique);
    let backup = parent.join(format!("{unique}.backup"));

    if let Err(e) = copy_into(&temp) {
        let _ = crate::core::cow_copy::remove_path(&temp);
        return Err(e);
    }

    if std::fs::symlink_metadata(dst).is_ok() {
        if let Err(e) = std::fs::rename(dst, &backup) {
            let _ = crate::core::cow_copy::remove_path(&temp);
            return Err(e);
        }
        if let Err(e) = std::fs::rename(&temp, dst) {
            let _ = std::fs::rename(&backup, dst);
            let _ = crate::core::cow_copy::remove_path(&temp);
            return Err(e);
        }
        let _ = crate::core::cow_copy::remove_path(&backup);
        return Ok(());
    }

    if let Err(e) = std::fs::rename(&temp, dst) {
        let _ = crate::core::cow_copy::remove_path(&temp);
        return Err(e);
    }
    Ok(())
}
```

- [ ] **Step 4: 接入 `copy_single`**

```rust
fn copy_single(src: &str, dst_dir: &str) -> io::Result<()> {
    let src_path = Path::new(src);
    let file_name = src_path.file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "无法获取文件名"))?;
    let dst_path = Path::new(dst_dir).join(file_name);

    replace_path_atomically(&dst_path, |tmp| {
        crate::core::cow_copy::copy_file_cow(src_path, tmp).map(|_| ())
    })
}
```

- [ ] **Step 5: 跑测试**

Run: `cd rust-core && cargo test`
Expected: 全部通过，无 `.flowfinder-copy-` 残留。

- [ ] **Step 6: Commit**

```bash
git add rust-core/src/core/parallel_ops.rs
git commit -m "fix(copy): replace atomically so a failed copy never deletes an existing destination"
```

**范围说明：** 本任务只修 `copy_single`。`move_single` 的替换分支（先删目标再 rename）有同类风险，已记入台账作为后续任务；不要在本任务扩大。

---

## Self-Review

- **Spec coverage:** B0 对应规格 §14.4（枚举）、§14.5（撤销）、§3.1（窗口）、§3.3（双→单合并）、§14.3（activePane）。其余规格项在 B1–B6。
- **Placeholder scan:** 无 TBD；每个新文件都有可编译实现与测试代码。
- **Type consistency:** `PaneTabSession.lastUsedAt/isAutoCreatedDefault` 在 Task 2 定义并在测试/实现中使用；`FFCopyReceipt.read`/`FFCopyUndoPolicy.undo` 在测试与集成中同名；`FFDirectoryService.list(path:)` 在测试与 PaneState 集成中同名。
- **Known risk:** 新增文件必须注册进两个 target；若 pbxproj 手工编辑出错，先修工程再继续，不允许跳过。
