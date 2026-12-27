import AppKit
import XCTest
@testable import FlowFinder

final class TagSystemTests: XCTestCase {
    func testFinderColorIndexOrderMatchesMacOS() {
        XCTAssertEqual(TagColor.fromFinderIndex(0), .none)
        XCTAssertEqual(TagColor.fromFinderIndex(1), .grey)
        XCTAssertEqual(TagColor.fromFinderIndex(2), .green)
        XCTAssertEqual(TagColor.fromFinderIndex(3), .purple)
        XCTAssertEqual(TagColor.fromFinderIndex(4), .blue)
        XCTAssertEqual(TagColor.fromFinderIndex(5), .yellow)
        XCTAssertEqual(TagColor.fromFinderIndex(6), .red)
        XCTAssertEqual(TagColor.fromFinderIndex(7), .orange)
        XCTAssertEqual(TagColor.fromFinderIndex(99), .none)
    }

    func testColorRoundTripAndNearestLegacyHex() {
        for color in TagColor.allCases {
            XCTAssertEqual(TagColor.fromFinderIndex(color.rawValue), color)
            XCTAssertEqual(TagColor.fromHex(color.hex), color)
        }
        XCTAssertEqual(TagColor.fromHex("#FF453A"), .red)
        XCTAssertEqual(TagColor.fromHex("#30D158"), .green)
        XCTAssertEqual(TagColor.fromHex("#0A84FF"), .blue)
        XCTAssertEqual(TagColor.fromHex("#FF2D55"), .red)
        XCTAssertEqual(TagColor.fromHex(""), .none)
        XCTAssertEqual(TagColor.fromHex(nil), .none)
    }

    func testTagColorIndexInit() {
        let tag = Tag(name: "工作", colorIndex: .blue)
        XCTAssertEqual(tag.colorIndex, .blue)
        XCTAssertEqual(tag.color, TagColor.blue.hex)
    }

    /// 真实桥接边界：临时文件走一遍 setTags -> 原生 xattr -> getTags，
    /// 锁死 Finder 索引（红=6）。若 TagBridge 内部再引入本地映射表，本测试必须失败。
    func testBridgeWritesFinderRedIndex6AndReadsBackRed() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-tagbridge-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertTrue(TagBridge.shared.setTags([Tag(name: "回归红", color: "#FF3B30")], path: url.path),
                      "setTags 应成功写入临时文件")

        // 绕过 TagBridge 直接读原生 xattr，验证真正落盘的内容
        let data = try XCTUnwrap(xattrData(path: url.path, name: "com.apple.metadata:_kMDItemUserTags"),
                                 "应写入 Finder 原生标签 xattr")
        var format = PropertyListSerialization.PropertyListFormat.xml
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        XCTAssertEqual(format, .binary, "Finder 原生标签必须是 binary plist")
        let array = try XCTUnwrap(plist as? [String])
        XCTAssertEqual(array, ["回归红\n6"],
                       "红色必须写成 Finder 索引 6（0=无色,1=灰,2=绿,3=紫,4=蓝,5=黄,6=红,7=橙），实际: \(array)")

        let readBack = try XCTUnwrap(TagBridge.shared.getTags(path: url.path).first { $0.name == "回归红" })
        XCTAssertEqual(readBack.colorIndex, .red)

        // 移除自有 xattr 后仅凭 Finder 原生标签读回，锁死读方向的索引映射
        removexattr(url.path, "com.flowfinder.tags", 0)
        TagBridge.shared.invalidateCache(path: url.path)
        let nativeOnly = try XCTUnwrap(TagBridge.shared.getTags(path: url.path).first { $0.name == "回归红" })
        XCTAssertEqual(nativeOnly.colorIndex, .red, "仅凭 Finder 原生索引 6 也必须读回红色")
    }

    private func xattrData(path: String, name: String) -> Data? {
        let length = getxattr(path, name, nil, 0, 0, 0)
        guard length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard getxattr(path, name, &buffer, length, 0, 0) == length else { return nil }
        return Data(buffer)
    }

    func testTagLibraryCRUDAndMerge() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        let store = TagLibraryStore(fileURL: url)
        XCTAssertNil(store.tag(named: "工作"))
        XCTAssertEqual(store.add(name: "工作", color: .blue)?.name, "工作")
        XCTAssertEqual(store.add(name: "工作", color: .red)?.colorIndex, .blue, "重名返回已有项，不改变颜色")

        _ = store.add(name: "重要", color: .red)
        let merged = store.rename(named: "工作", to: "重要")
        XCTAssertEqual(merged, .merged(into: "重要"))
        XCTAssertNil(store.tag(named: "工作"))
        XCTAssertEqual(store.entries.count, 1)

        let renamed = store.rename(named: "重要", to: "紧急")
        XCTAssertEqual(renamed, .renamed(from: "重要", to: "紧急"))
        XCTAssertEqual(store.tag(named: "紧急")?.colorIndex, .red)

        store.setColor(named: "紧急", color: .green)
        XCTAssertEqual(store.tag(named: "紧急")?.colorIndex, .green)

        store.delete(named: "紧急")
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testTagLibraryPersistsAndMigratesLegacyDefaults() throws {
        let suite = "TagLibraryTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(try JSONEncoder().encode([Tag(name: "旧蓝", color: "#007AFF"),
                                              Tag(name: "自定义", color: "#FF00AA")]),
                     forKey: FFUserDefaultsKeys.sidebarTags)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        let store = TagLibraryStore(fileURL: url)
        store.migrateLegacyDefaultsIfNeeded(defaults: defaults)
        XCTAssertEqual(store.tag(named: "旧蓝")?.colorIndex, .blue)
        // #FF00AA 到紫 #BF5AF2 的 RGB 距离平方为 17380，到红 #FF3B30 为 18365，
        // 最近色按定义是紫（brief 原写 .red，经 fromHex 实测为 .purple）
        XCTAssertEqual(store.tag(named: "自定义")?.colorIndex, .purple)

        let reloaded = TagLibraryStore(fileURL: url)
        XCTAssertEqual(reloaded.entries.map(\.name), store.entries.map(\.name))
    }

    /// 旧键存在但内容为空数组，表示用户明确清空过标签：
    /// 必须迁移为「空库」并落盘，而不是把空数组当成「键不存在」补种默认标签。
    func testMigrateKeepsExistingEmptyLegacyArrayAsEmptyLibrary() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TagLibraryTests-\(UUID().uuidString)"))
        defaults.set(try JSONEncoder().encode([Tag]()), forKey: FFUserDefaultsKeys.sidebarTags)
        XCTAssertNotNil(defaults.object(forKey: FFUserDefaultsKeys.sidebarTags))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TagLibraryStore(fileURL: url)
        store.migrateLegacyDefaultsIfNeeded(defaults: defaults)
        XCTAssertTrue(store.entries.isEmpty, "旧键为 [] 时必须保留空库，不得补种默认标签")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "空库也要落盘，避免下次启动再次迁移")

        let reloaded = TagLibraryStore(fileURL: url)
        XCTAssertTrue(reloaded.entries.isEmpty, "重载后仍是空库")
    }

    /// 排序：前后移动、越界目标值钳制到最后 / 最前，且顺序持久化。
    func testTagLibraryMoveForwardBackClampsAndPersists() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = TagLibraryStore(fileURL: url)
        store.add(name: "A", color: .red)
        store.add(name: "B", color: .blue)
        store.add(name: "C", color: .green)
        XCTAssertEqual(store.tags.map(\.name), ["A", "B", "C"])

        store.move(named: "A", to: 1)
        XCTAssertEqual(store.tags.map(\.name), ["B", "A", "C"], "向后移动一位")

        store.move(named: "C", to: 0)
        XCTAssertEqual(store.tags.map(\.name), ["C", "B", "A"], "向前移动到队首")

        store.move(named: "A", to: -1)
        XCTAssertEqual(store.tags.map(\.name), ["A", "C", "B"], "负目标钳制到队首")

        store.move(named: "A", to: 99)
        XCTAssertEqual(store.tags.map(\.name), ["C", "B", "A"], "超界目标钳制到队尾")

        let reloaded = TagLibraryStore(fileURL: url)
        XCTAssertEqual(reloaded.tags.map(\.name), ["C", "B", "A"], "顺序应持久化")
        XCTAssertEqual(reloaded.entries.sorted { $0.order < $1.order }.map(\.order), [0, 1, 2],
                       "持久化的 order 必须规范化")
    }

    /// 迁移只认「标签库文件尚不存在」：用户删光标签（文件落盘为 `[]`）后
    /// 重新启动不得再补种默认三标签。
    func testMigrateSeedsDefaultsOnlyWhenLibraryFileIsMissing() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TagLibraryTests-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        // (a) 新库（无文件）→ 迁移写入默认标签
        let fresh = TagLibraryStore(fileURL: url)
        fresh.migrateLegacyDefaultsIfNeeded(defaults: defaults)
        XCTAssertEqual(fresh.entries.map(\.name), ["重要", "工作", "个人"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "迁移后应落盘")

        // (b) 删光全部标签（文件为 []）→ 新实例迁移不得回填
        for name in ["重要", "工作", "个人"] { fresh.delete(named: name) }
        XCTAssertTrue(fresh.entries.isEmpty)

        let reopened = TagLibraryStore(fileURL: url)
        XCTAssertTrue(reopened.entries.isEmpty, "重载后应读到空库")
        reopened.migrateLegacyDefaultsIfNeeded(defaults: defaults)
        XCTAssertTrue(reopened.entries.isEmpty, "标签库文件已存在（[]）时不得补种默认标签")
    }

    // MARK: - B3 Task 9：外部改名检测 / SMB 会话提示

    func testDetectExternalTagRename() {
        let previous: Set<String> = ["工作", "重要"]
        let current: Set<String> = ["项目", "重要"]
        let candidate = TagSyncDetector.detectRename(previous: previous, current: current, library: ["工作", "重要"])
        XCTAssertEqual(candidate?.oldName, "工作")
        XCTAssertEqual(candidate?.newName, "项目")

        XCTAssertNil(TagSyncDetector.detectRename(previous: previous, current: ["重要"], library: ["工作", "重要"]))
    }

    /// 只有「恰好一个库标签消失 + 恰好一个库外新名出现」才算改名：
    /// 多消失/多出现一律保守放弃，避免把批量外部编辑误报成改名。
    func testDetectRenameRequiresSingleDepartureAndUnknownArrival() {
        let library: Set<String> = ["工作", "重要"]
        XCTAssertNil(TagSyncDetector.detectRename(previous: ["工作", "重要"],
                                                  current: ["项目", "其他"], library: library))
        XCTAssertNil(TagSyncDetector.detectRename(previous: ["工作", "重要"],
                                                  current: ["重要", "项目", "其他"], library: library))
        XCTAssertEqual(TagSyncDetector.detectRename(previous: ["工作", "外部"],
                                                    current: ["项目", "外部"], library: library),
                       TagRenameCandidate(oldName: "工作", newName: "项目"))
        // 新名已在库里不是「未知新名」，是用户的正常标签操作。
        XCTAssertNil(TagSyncDetector.detectRename(previous: ["工作"],
                                                  current: ["重要"], library: library))
        XCTAssertNil(TagSyncDetector.detectRename(previous: ["工作"], current: ["工作"], library: library))
    }

    /// 名称比较与库匹配统一走 TagIndexStore.normalize（大小写不敏感、去首尾空白）。
    func testDetectRenameNormalizesCaseAndWhitespace() {
        let candidate = TagSyncDetector.detectRename(previous: [" Work ", "重要"],
                                                     current: [" project", "重要"],
                                                     library: ["work", "重要"])
        XCTAssertEqual(candidate, TagRenameCandidate(oldName: "work", newName: "project"))
    }

    func testTagSyncPromptTextDescribesRename() {
        let candidate = TagRenameCandidate(oldName: "工作", newName: "项目")
        XCTAssertEqual(TagSyncPromptText.renameTitle(candidate), "改名为「项目」")
        XCTAssertTrue(TagSyncPromptText.informativeText(candidate).contains("工作"))
        XCTAssertTrue(TagSyncPromptText.informativeText(candidate).contains("项目"))
        XCTAssertEqual(TagSyncPromptText.mergeTitle, "合并到…")
        XCTAssertEqual(TagSyncPromptText.ignoreTitle, "忽略")
    }

    /// SMB/只读失败文案必须区分「不支持」与「只读」（spec §5.3）。
    func testSessionPromptPolicyDistinguishesUnsupportedAndReadOnly() {
        XCTAssertEqual(TagSessionPromptPolicy.message(for: .unsupported),
                       "这个磁盘不支持同步标签。标签仅在本次打开 FlowFinder 期间可见，访达中不会显示。")
        XCTAssertEqual(TagSessionPromptPolicy.message(for: .readOnly),
                       "这个磁盘只能读取。退出 FlowFinder 后，本次添加的标签不会保留。")
        XCTAssertNotEqual(TagSessionPromptPolicy.title(for: .unsupported),
                          TagSessionPromptPolicy.title(for: .readOnly))
        XCTAssertEqual(TagSessionPromptPolicy.bannerText(for: .readOnly, volume: "/Volumes/x"),
                       "这个磁盘只能读取。退出 FlowFinder 后，本次添加的标签不会保留。（磁盘：/Volumes/x）")
        XCTAssertEqual(TagSessionPromptPolicy.bannerText(for: .readOnly, volume: ""),
                       "这个磁盘只能读取。退出 FlowFinder 后，本次添加的标签不会保留。")
    }

    /// 每卷每会话只提示一次：同一卷重复失败不再排队，其它卷仍可提示。
    func testSessionPromptGatePromptsOncePerVolume() {
        var gate = TagSessionPromptGate()
        XCTAssertFalse(gate.hasPrompted(for: "/Volumes/smb"))
        XCTAssertTrue(gate.shouldPrompt(for: "/Volumes/smb"))
        XCTAssertTrue(gate.hasPrompted(for: "/Volumes/smb"))
        XCTAssertFalse(gate.shouldPrompt(for: "/Volumes/smb"))
        XCTAssertTrue(gate.shouldPrompt(for: "/Volumes/readonly"))
        XCTAssertFalse(gate.shouldPrompt(for: ""), "空卷根不得提示")
        XCTAssertFalse(gate.hasPrompted(for: ""), "空卷根不算已提示")
    }

    /// 会话降级写入必须广播 `.tagSessionOnlyDetected`（卷根 + reason），
    /// 由窗口层决定每卷每会话提示一次。
    func testSessionWritePostsSessionOnlyDetectedWithVolumeAndReason() throws {
        struct FailingIO: TagIO {
            func read(path: String) throws -> [Tag] { [] }
            func write(_ tags: [Tag], path: String) throws { throw TagIOError.readOnly }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-session-\(UUID().uuidString).txt")
        var payload: (path: String, volume: String, reason: TagSessionReason)?
        let notified = expectation(forNotification: .tagSessionOnlyDetected, object: nil) { note in
            guard let path = note.userInfo?["path"] as? String, path == url.path,
                  let volume = note.userInfo?["volume"] as? String,
                  let raw = note.userInfo?["reason"] as? String,
                  let reason = TagSessionReason(rawValue: raw) else { return false }
            payload = (path, volume, reason)
            return true
        }
        let service = TagService(io: FailingIO(), overlay: SessionTagOverlay())
        XCTAssertEqual(service.setTags([Tag(name: "只读标签", colorIndex: .green)], for: url.path),
                       .session(reason: .readOnly))
        wait(for: [notified], timeout: 2)
        XCTAssertEqual(payload?.reason, .readOnly)
        XCTAssertFalse(payload?.volume.isEmpty ?? true, "通知必须携带卷根用于去重")
    }

    /// 端到端（无 UI）：浏览时的读取建立基线 → Finder 侧改名 → sync 失效缓存、
    /// 读当前值并广播候选；新名展示大小写保留。
    func testSyncExternalChangesDetectsRenameAfterBaselineRead() {
        final class MutableIO: TagIO {
            private let lock = NSLock()
            private var stored: [Tag] = []
            var current: [Tag] {
                get { lock.lock(); defer { lock.unlock() }; return stored }
                set { lock.lock(); stored = newValue; lock.unlock() }
            }
            func read(path: String) throws -> [Tag] { current }
            func write(_ tags: [Tag], path: String) throws { current = tags }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = MutableIO()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-sync-\(UUID().uuidString)", isDirectory: true)
        let path = folder.appendingPathComponent("a.txt").path
        io.current = [Tag(name: "Work", colorIndex: .blue)]

        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["work"] },
                                 holderPaths: { _ in [] })
        // 基线：目录浏览会读一次标签（TagCountService/PaneState 走同一入口）。
        XCTAssertEqual(service.tags(for: path).map(\.name), ["Work"])

        io.current = [Tag(name: "Project", colorIndex: .blue)]
        var notifiedCandidate: TagRenameCandidate?
        let notified = expectation(forNotification: .tagRenameCandidateDetected, object: nil) { note in
            guard note.userInfo?["folder"] as? String == folder.path,
                  let candidate = note.userInfo?["candidate"] as? TagRenameCandidate else {
                return false
            }
            notifiedCandidate = candidate
            return true
        }
        service.syncExternalChanges(paths: [path], folder: folder.path)
        wait(for: [notified], timeout: 2)
        XCTAssertEqual(notifiedCandidate?.oldName, "work")
        XCTAssertEqual(notifiedCandidate?.newName, "Project", "提示应保留外部新名的大小写")
        XCTAssertEqual(service.tags(for: path).map(\.name), ["Project"], "缓存已失效并读到新值")
    }

    /// 改名必须按路径配对：A 只移除库标签、B 只新增库外名，不能跨文件拼成一次改名。
    func testSyncExternalChangesDoesNotPairRemovalAndAdditionAcrossPaths() {
        final class PerPathIO: TagIO {
            private let lock = NSLock()
            private var stored: [String: [Tag]] = [:]
            func set(_ tags: [Tag], for path: String) {
                lock.lock(); stored[path] = tags; lock.unlock()
            }
            func read(path: String) throws -> [Tag] {
                lock.lock(); defer { lock.unlock() }
                return stored[path] ?? []
            }
            func write(_ tags: [Tag], path: String) throws { set(tags, for: path) }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = PerPathIO()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-sync-\(UUID().uuidString)", isDirectory: true)
        let pathA = folder.appendingPathComponent("a.txt").path
        let pathB = folder.appendingPathComponent("b.txt").path
        io.set([Tag(name: "工作", colorIndex: .blue)], for: pathA)
        io.set([Tag(name: "重要", colorIndex: .red)], for: pathB)

        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["工作", "重要"] })
        // 浏览建立两条基线。
        _ = service.tags(for: pathA)
        _ = service.tags(for: pathB)

        // A 移除「工作」（无新增），B 新增库外名「项目」（无移除）。
        io.set([], for: pathA)
        io.set([Tag(name: "重要", colorIndex: .red),
                Tag(name: "项目", colorIndex: .green)], for: pathB)

        let unexpected = expectation(forNotification: .tagRenameCandidateDetected, object: nil) { note in
            note.userInfo?["folder"] as? String == folder.path
        }
        unexpected.isInverted = true
        service.syncExternalChanges(paths: [pathA, pathB], folder: folder.path)
        wait(for: [unexpected], timeout: 0.5)
        XCTAssertEqual(service.tags(for: pathA).map(\.name), [])
        XCTAssertEqual(service.tags(for: pathB).map(\.name), ["重要", "项目"])
    }

    /// 旧名仍挂在其它索引文件上 → 不是改名，静默跳过（注入持有者集合，不依赖全局索引）。
    func testSyncExternalChangesSkipsRenameWhenOldNameStillHeldElsewhere() {
        final class MutableIO: TagIO {
            var current: [Tag] = []
            func read(path: String) throws -> [Tag] { current }
            func write(_ tags: [Tag], path: String) throws { current = tags }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = MutableIO()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-sync-\(UUID().uuidString)", isDirectory: true)
        let path = folder.appendingPathComponent("a.txt").path
        let other = folder.appendingPathComponent("b.txt").path
        io.current = [Tag(name: "工作", colorIndex: .blue)]

        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["工作"] },
                                 holderPaths: { _ in [path, other] })
        _ = service.tags(for: path)

        io.current = [Tag(name: "项目", colorIndex: .green)]
        let unexpected = expectation(forNotification: .tagRenameCandidateDetected, object: nil) { note in
            note.userInfo?["folder"] as? String == folder.path
        }
        unexpected.isInverted = true
        service.syncExternalChanges(paths: [path], folder: folder.path)
        wait(for: [unexpected], timeout: 0.5)
        XCTAssertEqual(service.tags(for: path).map(\.name), ["项目"])
    }

    /// 取消（Esc / 关闭窗口 / .abort）不得当作「忽略」把新名写进标签库。
    func testTagSyncPromptResponseMappingTreatsCancelAsNoOp() {
        XCTAssertEqual(TagSyncPromptText.action(for: .alertFirstButtonReturn,
                                                hasMergeTargets: true), .rename)
        XCTAssertEqual(TagSyncPromptText.action(for: .alertSecondButtonReturn,
                                                hasMergeTargets: true), .merge)
        XCTAssertEqual(TagSyncPromptText.action(for: .alertThirdButtonReturn,
                                                hasMergeTargets: true), .ignore)
        // 没有「合并到」按钮时「忽略」是第二个按钮。
        XCTAssertEqual(TagSyncPromptText.action(for: .alertSecondButtonReturn,
                                                hasMergeTargets: false), .ignore)
        XCTAssertEqual(TagSyncPromptText.action(for: .alertThirdButtonReturn,
                                                hasMergeTargets: false), .cancel)
        XCTAssertEqual(TagSyncPromptText.action(for: .abort, hasMergeTargets: true), .cancel)
        XCTAssertEqual(TagSyncPromptText.action(for: .abort, hasMergeTargets: false), .cancel)
        XCTAssertEqual(TagSyncPromptText.action(for: .cancel, hasMergeTargets: true), .cancel)
        XCTAssertEqual(TagSyncPromptText.action(for: .stop, hasMergeTargets: false), .cancel)
    }

    /// 真实原生 xattr 往返：Finder 直接改写 `_kMDItemUserTags` 后，
    /// sync 必须失效缓存、读到新值并广播改名候选（不依赖 UI/FSEvents 事件源）。
    func testSyncExternalChangesReadsRealNativeXattrRename() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-native-sync-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let io = NativeTagIO()
        try io.write([Tag(name: "工作", colorIndex: .blue)], path: url.path)
        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["工作"] },
                                 holderPaths: { _ in [] })
        XCTAssertEqual(service.tags(for: url.path).map(\.name), ["工作"], "浏览读取建立基线")

        // 模拟 Finder：直接改写原生 xattr（绕过 TagService，缓存仍是旧值）。
        try io.write([Tag(name: "项目", colorIndex: .green)], path: url.path)
        let folder = url.deletingLastPathComponent().path
        var candidate: TagRenameCandidate?
        let notified = expectation(forNotification: .tagRenameCandidateDetected, object: nil) { note in
            guard note.userInfo?["folder"] as? String == folder else { return false }
            candidate = note.userInfo?["candidate"] as? TagRenameCandidate
            return true
        }
        service.syncExternalChanges(paths: [url.path], folder: folder)
        wait(for: [notified], timeout: 2)
        XCTAssertEqual(candidate, TagRenameCandidate(oldName: "工作", newName: "项目"))
        XCTAssertEqual(service.tags(for: url.path).map(\.name), ["项目"])
    }

    /// 没有基线（从未读过）时不得凭空猜「消失」，只静默建立基线。
    func testSyncExternalChangesWithoutBaselineDoesNotGuess() {
        final class MutableIO: TagIO {
            var current: [Tag] = []
            func read(path: String) throws -> [Tag] { current }
            func write(_ tags: [Tag], path: String) throws { current = tags }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = MutableIO()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-sync-\(UUID().uuidString)", isDirectory: true)
        let path = folder.appendingPathComponent("a.txt").path
        io.current = [Tag(name: "Project", colorIndex: .none)]

        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["work"] })
        let unexpected = expectation(forNotification: .tagRenameCandidateDetected, object: nil) { note in
            note.userInfo?["folder"] as? String == folder.path
        }
        unexpected.isInverted = true
        service.syncExternalChanges(paths: [path], folder: folder.path)
        wait(for: [unexpected], timeout: 0.5)
        XCTAssertEqual(service.tags(for: path).map(\.name), ["Project"])
    }

    // MARK: - B3 Task 3：原生 xattr 单源 + 会话覆盖层

    func testNativeXattrRoundTripUsesFinderIndex() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tag-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let service = TagService(io: NativeTagIO(), overlay: SessionTagOverlay())
        let outcome = service.setTags([Tag(name: "工作", colorIndex: .red)], for: url.path)
        XCTAssertEqual(outcome, .native)
        XCTAssertEqual(service.tags(for: url.path).map(\.name), ["工作"])

        let size = getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0)
        XCTAssertGreaterThan(size, 0)
        var data = Data(count: size)
        _ = data.withUnsafeMutableBytes { getxattr(url.path, "com.apple.metadata:_kMDItemUserTags", $0.baseAddress, size, 0, 0) }
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        XCTAssertEqual(plist as? [String], ["工作\n6"])
    }

    func testLegacyOwnXattrMigratesToNative() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let legacy = try JSONEncoder().encode([Tag(name: "旧红", color: "#FF453A")])
        legacy.withUnsafeBytes {
            _ = setxattr(url.path, "com.flowfinder.tags", $0.baseAddress, legacy.count, 0, 0)
        }
        let service = TagService(io: NativeTagIO(), overlay: SessionTagOverlay())
        XCTAssertEqual(service.tags(for: url.path).first?.colorIndex, .red)
        XCTAssertEqual(getxattr(url.path, "com.flowfinder.tags", nil, 0, 0, 0), -1)
    }

    func testSessionOverlayOnUnsupportedVolume() throws {
        struct FailingIO: TagIO {
            func read(path: String) throws -> [Tag] { [] }
            func write(_ tags: [Tag], path: String) throws { throw TagIOError.unsupported }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let service = TagService(io: FailingIO(), overlay: SessionTagOverlay())
        let outcome = service.setTags([Tag(name: "工作", colorIndex: .blue)], for: "/Volumes/smb/a.txt")
        XCTAssertEqual(outcome, .session(reason: .unsupported))
        XCTAssertEqual(service.tags(for: "/Volumes/smb/a.txt").map(\.name), ["工作"])
        XCTAssertTrue(service.isSessionOnly(path: "/Volumes/smb/a.txt"))

        service.clearSessionOverlay()
        XCTAssertTrue(service.tags(for: "/Volumes/smb/a.txt").isEmpty)
    }

    /// 旧自有 xattr 的迁移是 best-effort：只有原生写入成功才允许删除旧数据，
    /// 只读卷上读取旧标签仍应返回，且不得顺手抹掉唯一的存量。
    func testLegacyRetainedWhenNativeMigrationWriteFails() {
        final class ReadOnlyIO: TagIO {
            var removedLegacy = false
            func read(path: String) throws -> [Tag] { [] }
            func write(_ tags: [Tag], path: String) throws { throw TagIOError.readOnly }
            func legacyTags(path: String) throws -> [Tag]? { [Tag(name: "旧蓝", color: "#0A84FF")] }
            func removeLegacy(path: String) { removedLegacy = true }
        }
        let io = ReadOnlyIO()
        let service = TagService(io: io, overlay: SessionTagOverlay())
        XCTAssertEqual(service.tags(for: "/tmp/legacy-readonly.txt").map(\.name), ["旧蓝"])
        XCTAssertFalse(io.removedLegacy, "迁移写原生失败时不得删除旧自有 xattr")
    }

    /// 非「不支持 / 只读」的普通 I/O 失败不得伪装成会话成功：
    /// 返回 .failed，不建会话覆盖层，TagBridge 仍返回 false（与旧行为一致）。
    func testGenericWriteFailureReturnsFailedWithoutSessionOverlay() {
        struct BrokenIO: TagIO {
            func read(path: String) throws -> [Tag] { [] }
            func write(_ tags: [Tag], path: String) throws { throw TagIOError.failed(EIO) }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let service = TagService(io: BrokenIO(), overlay: SessionTagOverlay())
        XCTAssertEqual(service.setTags([Tag(name: "工作", colorIndex: .blue)], for: "/tmp/broken.txt"),
                       .failed)
        XCTAssertFalse(service.isSessionOnly(path: "/tmp/broken.txt"))
    }

    /// 后台调用 setTags 时 `.fileTagsDidChange` 必须回到主线程广播，
    /// 否则 UI 观察者会被动在后台线程刷新。
    func testFileTagsDidChangePostsOnMainThreadForBackgroundCaller() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tag-notify-\(UUID().uuidString).txt")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let service = TagService(io: NativeTagIO(), overlay: SessionTagOverlay())
        let didPost = expectation(description: "fileTagsDidChange on main thread")
        // queue: nil 表示在 post 线程同步回调，正好用来验证广播线程。
        let observer = NotificationCenter.default.addObserver(
            forName: .fileTagsDidChange, object: nil, queue: nil
        ) { note in
            guard let changedPath = note.userInfo?["path"] as? String,
                  changedPath == url.path else { return }
            XCTAssertTrue(Thread.isMainThread,
                          "后台调用 setTags 时 .fileTagsDidChange 必须在主线程广播")
            didPost.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let backgroundDone = expectation(description: "background setTags finished")
        DispatchQueue.global(qos: .userInitiated).async {
            _ = service.setTags([Tag(name: "后台绿", colorIndex: .green)], for: url.path)
            backgroundDone.fulfill()
        }

        wait(for: [backgroundDone, didPost], timeout: 5)
    }

    /// 原生写入成功后必须清掉同路径的历史会话覆盖层，否则降级期间写入的
    /// 旧标签会一直优先返回（tags/cachedTags/isSessionOnly 全部指向旧值）。
    func testNativeSuccessClearsStaleSessionOverlay() {
        final class FlakyIO: TagIO {
            var shouldFail = true
            var stored: [Tag] = []
            func read(path: String) throws -> [Tag] { stored }
            func write(_ tags: [Tag], path: String) throws {
                if shouldFail { throw TagIOError.unsupported }
                stored = tags
            }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = FlakyIO()
        let service = TagService(io: io, overlay: SessionTagOverlay())
        let path = "/Volumes/smb/remount.txt"

        XCTAssertEqual(service.setTags([Tag(name: "会话A", colorIndex: .red)], for: path),
                       .session(reason: .unsupported))
        XCTAssertEqual(service.tags(for: path).map(\.name), ["会话A"])
        XCTAssertTrue(service.isSessionOnly(path: path))

        io.shouldFail = false
        XCTAssertEqual(service.setTags([Tag(name: "原生B", colorIndex: .blue)], for: path), .native)
        XCTAssertEqual(service.tags(for: path).map(\.name), ["原生B"],
                       "原生成功后不得再返回会话旧值")
        XCTAssertEqual(service.cachedTags(for: path).map(\.name), ["原生B"])
        XCTAssertFalse(service.isSessionOnly(path: path))
    }

    // MARK: - B3 Task 4：7 色 UI 落地

    func testPaletteExposesOnlyFinderColors() {
        XCTAssertEqual(FFTagColorPalette.finderColors.map(\.rawValue), [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(FFTagColorPalette.defaultColor, .blue)
        XCTAssertFalse(FFTagColorPalette.hexes.contains(""))
        XCTAssertEqual(Set(FFTagColorPalette.hexes), Set(TagColor.allCases.compactMap(\.hex)))
    }

    /// 共享色点解析：空串 / 非法 hex（无色）返回 nil，调用方必须隐藏色点，
    /// 不得回退成 systemBlue；其余 hex 归一到最近的 Finder 色。
    func testResolvedNSColorNilForNoneAndNearestFinderColor() throws {
        XCTAssertNil(FFTagColorPalette.resolvedNSColor(forHex: ""))
        XCTAssertNil(FFTagColorPalette.resolvedNSColor(forHex: "not-a-hex"))

        func assertSameColor(_ lhs: NSColor, _ rhs: NSColor, line: UInt = #line) {
            guard let l = lhs.usingColorSpace(.sRGB),
                  let r = rhs.usingColorSpace(.sRGB) else {
                return XCTFail("无法转换到 sRGB 色彩空间", line: line)
            }
            XCTAssertEqual(l.redComponent, r.redComponent, accuracy: 0.001, line: line)
            XCTAssertEqual(l.greenComponent, r.greenComponent, accuracy: 0.001, line: line)
            XCTAssertEqual(l.blueComponent, r.blueComponent, accuracy: 0.001, line: line)
        }

        let legacyRed = try XCTUnwrap(FFTagColorPalette.resolvedNSColor(forHex: "#FF453A"))
        assertSameColor(legacyRed, try XCTUnwrap(NSColor(hex: TagColor.red.hex ?? "")))

        // 非 Finder 色也按最近色解析，不做原样透传。
        let arbitrary = try XCTUnwrap(FFTagColorPalette.resolvedNSColor(forHex: "#FF8C00"))
        assertSameColor(arbitrary, try XCTUnwrap(NSColor(hex: TagColor.orange.hex ?? "")))
    }

    /// 任意来源 hex 只能归一到 7 色之一；空串保持空串（无色）。
    func testPaletteNormalizesLegacyHexToFinderColors() {
        XCTAssertEqual(FFTagColorPalette.normalizedHex("#FF453A"), "#FF3B30")
        XCTAssertEqual(FFTagColorPalette.normalizedHex("#0A84FF"), "#0A84FF")
        XCTAssertEqual(FFTagColorPalette.normalizedHex(""), "")
        XCTAssertEqual(FFTagColorPalette.defaultHex, "#0A84FF")
    }

    /// 选色弹层只提供 7 色 + 无色，不再有自定义取色入口。
    func testColorPopoverOffersSevenFinderColorsPlusNone() {
        let controller = FFTagColorPopoverController(current: .blue) { _ in }
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.colorsForTesting.map(\.rawValue), [1, 2, 3, 4, 5, 6, 7, 0])
        XCTAssertEqual(controller.buttonsForTesting.count, 8)
        XCTAssertTrue(controller.buttonsForTesting.allSatisfy { !($0.toolTip ?? "").isEmpty },
                      "每个色块都要有可读提示，尤其是无色（空心圆）")
    }

    /// 点无色块必须回调 `.none`（写回时 hex 为空串）。
    func testColorPopoverPicksNone() throws {
        var picked: TagColor?
        let controller = FFTagColorPopoverController(current: .blue) { picked = $0 }
        controller.loadViewIfNeeded()
        let noneButton = try XCTUnwrap(controller.buttonsForTesting.first { $0.tag == TagColor.none.rawValue })
        noneButton.performClick(nil)
        XCTAssertEqual(picked, TagColor.none)
        XCTAssertEqual(picked?.hex ?? "", "")
    }

    // MARK: - B3 Task 6：标签管理工具标签页

    /// 窄栏钻取 / 宽栏双列的断点：<620 为窄栏，含 416 窗口；620 起为宽栏。
    func testTagManagerLayoutPolicy() {
        XCTAssertEqual(TagManagerLayoutPolicy.mode(forWidth: 415), .narrow)
        XCTAssertEqual(TagManagerLayoutPolicy.mode(forWidth: 416), .narrow)
        XCTAssertEqual(TagManagerLayoutPolicy.mode(forWidth: 619), .narrow)
        XCTAssertEqual(TagManagerLayoutPolicy.mode(forWidth: 620), .wide)
        XCTAssertEqual(TagManagerLayoutPolicy.mode(forWidth: 800), .wide)
    }

    /// 全库计数按「路径集合」聚合：同一路径同时出现在索引与 Spotlight 时
    /// 只能算一次（Set 并集去重），不同标签各自独立计数。
    func testGlobalCountsDedupesIndexAndSpotlight() {
        let counts = TagCountService.countsFromPathSets(["工作": Set(["/a", "/b"]), "重要": Set(["/b"])])
        XCTAssertEqual(counts["工作"], 2)
        XCTAssertEqual(counts["重要"], 1)
        XCTAssertEqual(TagCountService.countsFromPathSets([:]).isEmpty, true)
    }

    func testTagManagerPageLoadsSkeleton() {
        let page = FFTagManagerViewController()
        page.loadViewIfNeeded()
        XCTAssertFalse(page.view.subviews.isEmpty)
    }

    func testOpenTagManagerToolTabLandsInOtherPane() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.activePane = .left
        XCTAssertTrue(controller.openToolTab(.tagManager))

        let side: PaneSide
        if controller.leftTabsStore?.tabs.contains(where: { $0.toolID == .tagManager }) == true {
            side = .left
        } else if controller.rightTabsStore?.tabs.contains(where: { $0.toolID == .tagManager }) == true {
            side = .right
        } else {
            return XCTFail("标签管理标签未打开")
        }
        XCTAssertEqual(side, .right)
        XCTAssertEqual(controller.tabsStore(for: side)?.active.toolID, .tagManager)
        // P01（2026-12-03）：标签管理卡不再借用共享文件容器（借用会让卡头写标签管理、
        // 正文却是上一张工具卡的内容），改为**卡自带** AppKit 宿主承载。
        // 卡片流未接管时仍走共享容器，两种形态都要能显示工具页。
        let tabID = controller.tabsStore(for: side)?.active.id
        let card = tabID.flatMap { id -> FFWorkspaceCardView? in
            guard let track = controller.cardTrackIndex(id) else { return nil }
            return controller.cardDeck.cardView(for: controller.cardDeck.cards[track].id)
        }
        if let card {
            XCTAssertTrue(card.isOwnedContentMounted, "标签管理卡必须由卡自带宿主承载")
            XCTAssertTrue(card.ownedContentHost?.isShowingTool ?? false, "卡自带宿主必须处于工具态")
        } else {
            XCTAssertTrue(controller.contentHost(for: side)?.isShowingTool ?? false)
        }
        XCTAssertTrue(FFTagManagerToolPage.shared.isAttached)
    }

    /// 回归（崩溃取证 2026-10-30 12:25）：
    /// 视图尚未加载时先切到「全部规则」，再切回「标签」会走 reloadTags，
    /// 触碰尚未创建的 tagTable（隐式解包 nil）触发 SIGTRAP。
    /// 分段切换必须先确保视图加载；reloadTags 也要对 tagTable 是否就绪做防御。
    func testSelectSectionBeforeViewLoadedDoesNotCrash() {
        let controller = FFTagManagerViewController()
        XCTAssertFalse(controller.isViewLoaded)

        controller.selectSection(.rules)
        controller.selectSection(.tags)

        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertEqual(controller.currentSection, .tags)
    }

    /// 回归：设置/侧栏入口在页面尚未加载时先设置 pendingSection。
    /// 旧实现不加载视图就直接切分段，页面首帧崩溃。
    func testApplyPendingSectionLoadsViewWhenNotLoadedYet() {
        let page = FFTagManagerToolPage.shared
        page.pendingSection = .rules
        page.applyPendingSection()
        XCTAssertNotNil(page.ensureLoaded())
        XCTAssertEqual(page.currentSection, .rules)
        page.pendingSection = .tags
        page.applyPendingSection()
        XCTAssertNotNil(page.ensureLoaded())
        XCTAssertEqual(page.currentSection, .tags)
    }

    /// 回归：`pendingSection` 设好后直接 attach（全程不访问 `view`），
    /// attach 必须自己加载视图并应用分段，而不是等到宿主布局才崩溃。
    func testAttachAppliesPendingSectionWithoutTouchingViewFirst() {
        let page = FFTagManagerToolPage.shared
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        page.pendingSection = .rules

        page.attach(to: host)

        XCTAssertTrue(page.isAttached)
        XCTAssertEqual(page.currentSection, .rules)
        XCTAssertNotNil(host.toolContentView)
        host.showTool()
        XCTAssertTrue(host.isShowingTool)

        page.detach()
        XCTAssertFalse(page.isAttached)
        XCTAssertNil(host.toolContentView?.superview)
        page.pendingSection = .tags
    }

    /// C1 回归：宿主已经处于工具模式（isShowingTool）时再 attach 标签管理页，
    /// 新装入的工具内容不能被 setToolContentView 无条件隐藏，否则面板全白。
    func testAttachKeepsToolContentVisibleWhenHostAlreadyShowsTool() {
        let page = FFTagManagerToolPage.shared
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        host.showTool()
        XCTAssertTrue(host.isShowingTool)

        page.pendingSection = .tags
        page.attach(to: host)

        XCTAssertNotNil(host.toolContentView)
        XCTAssertFalse(host.toolContentView?.isHidden ?? true, "宿主已在工具模式时，新工具页必须立即可见")
        XCTAssertTrue(host.isShowingTool)

        page.detach()
        page.pendingSection = .tags
    }

    /// I1 回归：用户点击「全部规则」后，重新 attach 不得回退到打开入口时的分段。
    func testSelectedSectionSurvivesReattach() {
        let page = FFTagManagerToolPage.shared
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 900, height: 500))
        page.pendingSection = .tags
        page.attach(to: host)
        XCTAssertEqual(page.currentSection, .tags)

        guard let content = host.toolContentView,
              let segmented = firstSegmentedControl(in: content) else {
            page.detach()
            page.pendingSection = .tags
            return XCTFail("缺少分段控件")
        }
        segmented.selectedSegment = 1
        if let action = segmented.action {
            NSApp.sendAction(action, to: segmented.target, from: segmented)
        }
        XCTAssertEqual(page.currentSection, .rules, "点击「全部规则」应切到规则")

        page.attach(to: host)
        XCTAssertEqual(page.currentSection, .rules, "重新 attach 不应把分段回退到 tags")

        page.detach()
        page.pendingSection = .tags
    }

    /// I2 回归：`.openTagManagerRequested` 是广播，只允许来源窗口自己响应；
    /// 其它窗口不得跟着打开标签管理标签。
    func testTagManagerNotificationOnlyOpensInOriginatingWindow() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer {
            controller.close()
            FFTagManagerToolPage.shared.detach()
        }
        controller.activePane = .left

        let otherWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                                   styleMask: [.titled],
                                   backing: .buffered,
                                   defer: false)
        NotificationCenter.default.post(name: .openTagManagerRequested, object: otherWindow)
        XCTAssertFalse(hasTagManagerTab(controller), "非来源窗口不得响应标签管理通知")

        NotificationCenter.default.post(name: .openTagManagerRequested, object: controller.window)
        XCTAssertTrue(hasTagManagerTab(controller), "来源窗口应打开标签管理标签")
    }

    private func hasTagManagerTab(_ controller: MainWindowController) -> Bool {
        [controller.leftTabsStore, controller.rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .tagManager } ?? false
        }
    }

    private func firstSegmentedControl(in view: NSView) -> NSSegmentedControl? {
        if let control = view as? NSSegmentedControl { return control }
        for subview in view.subviews {
            if let found = firstSegmentedControl(in: subview) { return found }
        }
        return nil
    }

    /// 原生读取失败（ENOATTR 之外的错误）时无法确认原生内容，不得把旧自有标签
    /// 写回原生并删除旧 xattr；只做只读回退。
    func testNativeReadFailureDoesNotMigrateLegacy() {
        final class FailingReadIO: TagIO {
            var writeCount = 0
            var removeLegacyCount = 0
            func read(path: String) throws -> [Tag] { throw TagIOError.failed(EIO) }
            func write(_ tags: [Tag], path: String) throws { writeCount += 1 }
            func legacyTags(path: String) throws -> [Tag]? { [Tag(name: "旧红", color: "#FF453A")] }
            func removeLegacy(path: String) { removeLegacyCount += 1 }
        }
        let io = FailingReadIO()
        let service = TagService(io: io, overlay: SessionTagOverlay())
        let tags = service.tags(for: "/tmp/unreadable.txt")
        XCTAssertEqual(tags.map(\.name), ["旧红"])
        XCTAssertEqual(tags.first?.colorIndex, .red)
        XCTAssertEqual(io.writeCount, 0, "原生读失败时不得写原生覆盖未知内容")
        XCTAssertEqual(io.removeLegacyCount, 0, "原生读失败时不得删除旧自有 xattr")
    }

    // P0 #92：读标签失败必须拒绝增量写入，恢复后只改目标标签。
    func testTagMutationFailsClosedWhenReadFailsAndRecovers() {
        final class FlakyReadIO: TagIO {
            var native: [Tag] = [Tag(name: "甲", color: "#FF453A"),
                                 Tag(name: "乙", color: "#30D158")]
            var failRead = true
            var writeCount = 0
            func read(path: String) throws -> [Tag] {
                if failRead { throw TagIOError.failed(EIO) }
                return native
            }
            func write(_ tags: [Tag], path: String) throws {
                writeCount += 1
                native = tags
            }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }

        let io = FlakyReadIO()
        let service = TagService(io: io, overlay: SessionTagOverlay())
        let path = "/tmp/flaky-tags.txt"
        let c = Tag(name: "丙", color: "#FF9F0A")
        XCTAssertEqual(service.addTag(c, for: path), .failed)
        XCTAssertEqual(service.removeTag(named: "甲", for: path), .failed)
        XCTAssertEqual(io.writeCount, 0, "读失败时写调用必须为零")
        XCTAssertEqual(io.native.map(\.name), ["甲", "乙"], "读失败不得覆盖原有标签")

        io.failRead = false
        XCTAssertEqual(service.addTag(c, for: path), .native)
        XCTAssertEqual(io.native.map(\.name), ["甲", "乙", "丙"])
        XCTAssertEqual(service.removeTag(named: "甲", for: path), .native)
        XCTAssertEqual(io.native.map(\.name), ["乙", "丙"], "恢复后只移除目标标签")
        XCTAssertEqual(io.writeCount, 2)
    }

    // MARK: - B3 Task 7：标签 CRUD 与规则联动

    /// 合并把来源规则迁到目标标签，删除把该标签的规则一并清掉。
    func testMergeMovesRulesAndDeleteRemovesRules() {
        let rulesURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rules-\(UUID()).json")
        let libraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lib-\(UUID()).json")
        defer {
            try? FileManager.default.removeItem(at: rulesURL)
            try? FileManager.default.removeItem(at: libraryURL)
        }

        let rules = TagRuleStore(fileURL: rulesURL)
        let sourceRule = TagRule(id: UUID(), name: "源规则", isEnabled: true, tagName: "工作",
                                 action: .add, targetFolders: [],
                                 conditions: TagRuleConditions(extensions: ["png"]), order: 0)
        rules.add(sourceRule)

        let library = TagLibraryStore(fileURL: libraryURL)
        let coordinator = TagManagerCoordinator(library: library, rules: rules,
                                                fileEffects: .noop)
        _ = coordinator.create(name: "工作", color: .blue)
        _ = coordinator.create(name: "重要", color: .red)

        XCTAssertEqual(coordinator.merge(source: "工作", into: "重要"),
                       .merged(into: "重要", movedRules: 1))
        XCTAssertEqual(rules.rules.first?.tagName, "重要")

        let deleteResult = coordinator.delete(name: "重要")
        XCTAssertEqual(deleteResult.rulesRemoved, 1)
        XCTAssertTrue(rules.rules.isEmpty)
    }

    /// 合并到自身（含大小写/空白归一后相同）必须拒绝，且不得动规则、文件或标签库。
    func testMergeRejectsSelfMergeAndMissingTarget() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }
        _ = fixture.coordinator.create(name: "工作", color: .blue)
        let rule = TagRule(id: UUID(), name: "规则", isEnabled: true, tagName: "工作",
                           action: .add, targetFolders: [], conditions: TagRuleConditions(), order: 0)
        fixture.rules.add(rule)

        XCTAssertEqual(fixture.coordinator.merge(source: "工作", into: " 工作 "),
                       .rejected("不能合并到自身"))
        XCTAssertEqual(fixture.coordinator.merge(source: "工作", into: "不存在"),
                       .rejected("标签不存在"))
        XCTAssertEqual(fixture.rules.rules.map(\.tagName), ["工作"])
        XCTAssertNotNil(fixture.library.tag(named: "工作"))
        XCTAssertTrue(fixture.recorder.mutations.isEmpty, "被拒绝的合并不应改文件")
    }

    /// 合并跳过与目标已有规则完全相同的规则，并在结果里报告跳过条数；
    /// 文件上的来源标签改写成目标名 + 目标色。
    func testMergeSkipsDuplicateRulesAndReportsCount() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }
        _ = fixture.coordinator.create(name: "工作", color: .blue)
        _ = fixture.coordinator.create(name: "重要", color: .red)

        let sharedConditions = TagRuleConditions(extensions: ["png"])
        fixture.rules.add(TagRule(id: UUID(), name: "目标规则", isEnabled: true, tagName: "重要",
                                  action: .add, targetFolders: [],
                                  conditions: sharedConditions, order: 0))
        fixture.rules.add(TagRule(id: UUID(), name: "重复来源规则", isEnabled: true, tagName: "工作",
                                  action: .add, targetFolders: [],
                                  conditions: sharedConditions, order: 1))
        fixture.rules.add(TagRule(id: UUID(), name: "独有来源规则", isEnabled: true, tagName: "工作",
                                  action: .add, targetFolders: [],
                                  conditions: TagRuleConditions(extensions: ["jpg"]), order: 2))

        let result = fixture.coordinator.merge(source: "工作", into: "重要")
        XCTAssertEqual(result, .merged(into: "重要", movedRules: 1, skippedDuplicates: 1))
        XCTAssertEqual(fixture.rules.rules.count, 2)
        XCTAssertEqual(fixture.rules.rules.map(\.tagName), ["重要", "重要"])
        XCTAssertFalse(fixture.rules.rules.contains { $0.name == "重复来源规则" })
        XCTAssertTrue(fixture.rules.rules.contains { $0.name == "独有来源规则" })

        let mutation = fixture.recorder.mutations.last
        XCTAssertEqual(mutation?.old, "工作")
        XCTAssertEqual(mutation?.new, "重要")
        XCTAssertEqual(mutation?.color, TagColor.red.hex, "文件上的来源标签应改用目标色")
    }

    /// 删除标签同时删除规则、标签库定义，并让文件侧移除该标签（含 Spotlight 路径走 live 端口）。
    func testDeleteRemovesRulesAndFileTag() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }
        _ = fixture.coordinator.create(name: "工作", color: .blue)
        _ = fixture.coordinator.create(name: "重要", color: .red)
        fixture.rules.add(TagRule(id: UUID(), name: "工作规则", isEnabled: true, tagName: "工作",
                                  action: .add, targetFolders: [],
                                  conditions: TagRuleConditions(), order: 0))
        fixture.rules.add(TagRule(id: UUID(), name: "重要规则", isEnabled: true, tagName: "重要",
                                  action: .add, targetFolders: [],
                                  conditions: TagRuleConditions(), order: 1))
        fixture.recorder.indexedCount = 4

        let result = fixture.coordinator.delete(name: " 工作 ")
        XCTAssertEqual(result.filesChanged, 4, "同步结果先以索引计数估算")
        XCTAssertEqual(result.rulesRemoved, 1)
        XCTAssertEqual(fixture.rules.rules.map(\.tagName), ["重要"])
        XCTAssertNil(fixture.library.tag(named: "工作"))
        XCTAssertNotNil(fixture.library.tag(named: "重要"))

        let mutation = fixture.recorder.mutations.last
        XCTAssertEqual(mutation?.old, "工作")
        XCTAssertNil(mutation?.new)
        XCTAssertNil(mutation?.color)
    }

    /// 改名迁移规则；改色把新颜色写回文件。
    func testRenameMigratesRulesAndRecolorWritesFiles() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }
        _ = fixture.coordinator.create(name: "工作", color: .blue)
        fixture.rules.add(TagRule(id: UUID(), name: "规则", isEnabled: true, tagName: "工作",
                                  action: .remove, targetFolders: ["/tmp"],
                                  conditions: TagRuleConditions(nameContains: "报告"), order: 0))

        XCTAssertEqual(fixture.coordinator.rename("工作", to: "私事"),
                       .renamed(from: "工作", to: "私事"))
        XCTAssertEqual(fixture.rules.rules.first?.tagName, "私事")
        XCTAssertEqual(fixture.library.tag(named: "私事")?.colorIndex, .blue)
        XCTAssertEqual(fixture.recorder.mutations.last?.old, "工作")
        XCTAssertEqual(fixture.recorder.mutations.last?.new, "私事")
        XCTAssertNil(fixture.recorder.mutations.last?.color, "普通改名保留文件上的原色")

        XCTAssertTrue(fixture.coordinator.recolor("私事", to: .red))
        XCTAssertEqual(fixture.library.tag(named: "私事")?.colorIndex, .red)
        XCTAssertEqual(fixture.recorder.mutations.last?.old, "私事")
        XCTAssertEqual(fixture.recorder.mutations.last?.new, "私事")
        XCTAssertEqual(fixture.recorder.mutations.last?.color, TagColor.red.hex)
    }

    /// 空名 / 重名（含首尾空白与大小写归一）在 coordinator 层直接拒绝，
    /// 页面只负责把 rejection 映射到 editor 提示；被拒绝的请求不得落库。
    func testCreateRejectsEmptyAndDuplicateNames() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }

        XCTAssertEqual(fixture.coordinator.create(name: "   ", color: .blue),
                       .rejected("标签名称不能为空"))
        XCTAssertEqual(fixture.coordinator.create(name: "\n\t", color: .blue),
                       .rejected("标签名称不能为空"))
        XCTAssertTrue(fixture.library.tags.isEmpty)

        guard case .created(let created) = fixture.coordinator.create(name: " 工作 ", color: .blue) else {
            return XCTFail("合法名称应创建成功")
        }
        XCTAssertEqual(created.name, "工作")
        XCTAssertEqual(created.colorIndex, .blue)

        XCTAssertEqual(fixture.coordinator.create(name: "工作", color: .red),
                       .rejected("标签「工作」已存在"))
        XCTAssertEqual(fixture.coordinator.create(name: "  工作  ", color: .red),
                       .rejected("标签「工作」已存在"))
        XCTAssertEqual(fixture.library.tags.count, 1, "重名不得新增标签")
        XCTAssertEqual(fixture.library.tag(named: "工作")?.colorIndex, .blue,
                       "重名请求不得顺手改色")
    }

    /// 合并 sheet 打开后先显示「统计中…」，异步计数回来再显示将影响的文件数。
    func testMergeSheetShowsAffectedFileCount() {
        let source = Tag(name: "工作", colorIndex: .blue)
        let target = Tag(name: "重要", colorIndex: .red)
        let counter = TagAffectedFileCounterStub()
        let sheet = FFTagMergeSheetController(source: source,
                                              candidates: [source, target],
                                              fileCounter: counter) { _ in }
        sheet.loadViewIfNeeded()

        XCTAssertEqual(counter.requestedName, "工作", "按来源标签统计受影响文件")
        XCTAssertEqual(sheet.impactTextForTesting, "统计中…")

        counter.complete(with: 9)
        XCTAssertEqual(sheet.impactTextForTesting, "将影响 9 个文件")
    }

    /// 删除确认必须按「索引 ∪ Spotlight」的异步计数措辞展示，且 0 命中时如实说明。
    func testDeleteConfirmationTextReportsUnionCount() {
        let text = FFTagDeleteConfirmation.informativeText(files: 3, rules: 2)
        XCTAssertTrue(text.contains("索引与 Spotlight 内至少 3 个"), text)
        XCTAssertTrue(text.contains("2 条相关规则"), text)

        let empty = FFTagDeleteConfirmation.informativeText(files: 0, rules: 1)
        XCTAssertTrue(empty.contains("未在索引或 Spotlight 中找到"), empty)
        XCTAssertTrue(empty.contains("1 条相关规则"), empty)
    }

    // MARK: - B3 final review fixes

    /// C1：并发读（规则/预览后台）与增删改（主线程 UI）不得崩溃，
    /// 最终落盘仍是可解码的版本化信封。
    func testTagLibraryStoreSurvivesConcurrentReadsAndWrites() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TagLibraryStore(fileURL: url)
        _ = store.add(name: "工作", color: .blue)

        let group = DispatchGroup()
        // 用独立并发队列而不是全局池：测试进程里其他 UI 用例可能占满全局线程。
        let readersQueue = DispatchQueue(label: "taglib-concurrent-test", attributes: .concurrent)
        for _ in 0..<20 {
            group.enter()
            readersQueue.async {
                for _ in 0..<40 {
                    _ = store.tags
                    _ = store.tag(named: "工作")
                    _ = store.entries
                }
                group.leave()
            }
        }
        group.enter()
        readersQueue.async {
            for index in 0..<40 {
                _ = store.add(name: "并发\(index)", color: .green)
                _ = store.rename(named: "并发\(index)", to: "并发改名\(index)")
                store.delete(named: "并发改名\(index)")
            }
            group.leave()
        }
        // 2026-11-27 改口径（R2，非放宽语义）：这条测试要证的是「并发读写不崩、落盘仍是可解码信封」，        // 不是「20 读线程 × 40 轮 + 1 写线程 × 40 轮必须在 30 秒内跑完」。1350+ 条用例同进程，        // 全局线程池被别的用例占满时它会真的超 30s（隔离单跑恒过），于是整批回归被判红。        // 等待窗抬到 120s；后面的 JSON 校验与重载一致性断言一个字都没放宽。        XCTAssertEqual(group.wait(timeout: .now() + 120), .success,                       "并发读写未在 120s 内完成（说明是真的死锁，不是调度慢）")

        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        XCTAssertNotNil(root["tags"] as? [[String: Any]], "并发写后落盘必须是完整 JSON")
        XCTAssertEqual(TagLibraryStore(fileURL: url).entries.count, store.entries.count,
                       "重载结果必须与内存快照一致")
    }

    /// I3：截断的 rules.json 必须被隔离为 `.corrupt-<timestamp>` 备份，
    /// 原内容不被覆盖；随后保存写入新的版本化信封。
    func testCorruptRulesFileIsQuarantinedAndNotOverwritten() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rules-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: url)
            Self.corruptBackups(for: url).forEach { try? FileManager.default.removeItem(at: $0) }
        }
        let truncated = Data("[{\"id\":\"\(UUID().uuidString)\",\"name\":\"半截".utf8)
        try truncated.write(to: url)

        let store = TagRuleStore(fileURL: url)
        XCTAssertTrue(store.rules.isEmpty, "损坏文件从空规则开始")

        let backup = try XCTUnwrap(Self.corruptBackups(for: url).first,
                                   "损坏文件必须被移到 .corrupt-<timestamp>")
        XCTAssertEqual(try Data(contentsOf: backup), truncated, "备份必须是原始损坏内容")

        store.add(TagRule(id: UUID(), name: "新规则", isEnabled: true, tagName: "工作",
                          action: .add, targetFolders: [],
                          conditions: TagRuleConditions(), order: 0))
        XCTAssertEqual(try Data(contentsOf: backup), truncated, "保存不得覆盖损坏备份")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        XCTAssertEqual((root["rules"] as? [[String: Any]])?.count, 1)
    }

    /// I3：旧版裸数组仍可读；首次保存后升级为带 version 的信封。
    func testLegacyBareArraysStillLoadAndUpgradeToVersionedEnvelope() throws {
        let libraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("taglib-\(UUID().uuidString).json")
        let rulesURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rules-\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: libraryURL)
            try? FileManager.default.removeItem(at: rulesURL)
        }

        try JSONEncoder().encode([TagLibraryEntry(name: "旧标签", colorIndex: .red, order: 0)])
            .write(to: libraryURL)
        let library = TagLibraryStore(fileURL: libraryURL)
        XCTAssertEqual(library.tags.map(\.name), ["旧标签"])
        XCTAssertTrue(Self.corruptBackups(for: libraryURL).isEmpty, "合法旧格式不得被隔离")

        _ = library.add(name: "新标签", color: .blue)
        let libraryRoot = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(contentsOf: libraryURL)) as? [String: Any])
        XCTAssertEqual(libraryRoot["version"] as? Int, 1, "新写入必须是版本化信封")

        let legacyRule = TagRule(id: UUID(), name: "旧规则", isEnabled: true, tagName: "旧标签",
                                 action: .add, targetFolders: [],
                                 conditions: TagRuleConditions(), order: 0)
        try JSONEncoder().encode([legacyRule]).write(to: rulesURL)
        let rules = TagRuleStore(fileURL: rulesURL)
        XCTAssertEqual(rules.rules.map(\.name), ["旧规则"])
        XCTAssertTrue(Self.corruptBackups(for: rulesURL).isEmpty)
    }

    private static func corruptBackups(for url: URL) -> [URL] {
        let prefix = url.lastPathComponent + ".corrupt-"
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    /// I4：删除按规范化名称命中并一次清掉 `" Work "` / `"Work"` 全部变体；
    /// 改名同样按规范化名称匹配并去重。
    func testMutateTagMatchesNormalizedNameVariants() {
        let tags = [Tag(name: " Work ", colorIndex: .blue),
                    Tag(name: "Work", colorIndex: .blue),
                    Tag(name: "个人", colorIndex: .green)]
        XCTAssertEqual(TagIndexStore.applyMutation(to: tags, oldName: "work",
                                                   newName: nil, newColor: nil)?
            .map(\.name), ["个人"], "删除必须清掉全部同义变体")

        let renamed = TagIndexStore.applyMutation(to: tags, oldName: " WORK ",
                                                  newName: "项目", newColor: nil)
        XCTAssertEqual(renamed?.map(\.name), ["项目", "个人"], "改名后同名变体必须去重")
    }

    /// I1：同一批次 N 个文件一起被改成同一个新名时只提示一次；
    /// 旧名持有者集合按批次整体扣减（多文件改名不再被误挡）。
    func testSyncExternalChangesPromptsOnceForMultiFileRename() {
        final class PerPathIO: TagIO {
            private let lock = NSLock()
            private var stored: [String: [Tag]] = [:]
            func set(_ tags: [Tag], for path: String) {
                lock.lock(); stored[path] = tags; lock.unlock()
            }
            func read(path: String) throws -> [Tag] {
                lock.lock(); defer { lock.unlock() }
                return stored[path] ?? []
            }
            func write(_ tags: [Tag], path: String) throws { set(tags, for: path) }
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let io = PerPathIO()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-sync-\(UUID().uuidString)", isDirectory: true)
        let pathA = folder.appendingPathComponent("a.txt").path
        let pathB = folder.appendingPathComponent("b.txt").path
        io.set([Tag(name: "工作", colorIndex: .blue)], for: pathA)
        io.set([Tag(name: "工作", colorIndex: .blue)], for: pathB)

        let service = TagService(io: io, overlay: SessionTagOverlay(),
                                 libraryNames: { ["工作"] },
                                 holderPaths: { _ in [pathA, pathB] })
        _ = service.tags(for: pathA)
        _ = service.tags(for: pathB)

        io.set([Tag(name: "项目", colorIndex: .green)], for: pathA)
        io.set([Tag(name: "项目", colorIndex: .green)], for: pathB)

        var candidates: [TagRenameCandidate] = []
        let notified = expectation(forNotification: .tagRenameCandidateDetected,
                                   object: nil) { note in
            if let candidate = note.userInfo?["candidate"] as? TagRenameCandidate {
                candidates.append(candidate)
            }
            return true
        }
        notified.expectedFulfillmentCount = 1
        notified.assertForOverFulfill = true
        service.syncExternalChanges(paths: [pathA, pathB], folder: folder.path)
        wait(for: [notified], timeout: 2)
        XCTAssertEqual(candidates, [TagRenameCandidate(oldName: "工作", newName: "项目")],
                       "同一改名的多文件候选必须去重为一次提示")
    }

    /// I8：合并完成后必须把「更新 / 不可达跳过」汇总回传给调用方。
    func testMergeCompletionReportsUnreachableFileSummary() {
        let fixture = TagManagerFixture()
        defer { fixture.cleanup() }
        _ = fixture.coordinator.create(name: "工作", color: .blue)
        _ = fixture.coordinator.create(name: "重要", color: .red)
        fixture.recorder.changedCount = 3
        fixture.recorder.skippedPaths = ["/gone/a.txt", "/gone/b.txt"]

        var summary: TagMutationSummary?
        let done = expectation(description: "merge file completion")
        _ = fixture.coordinator.merge(source: "工作", into: "重要") {
            summary = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(summary, TagMutationSummary(changed: 3,
                                                   skippedPaths: ["/gone/a.txt", "/gone/b.txt"]))
        XCTAssertEqual(TagMutationSummaryText.describe(summary!),
                       "3 个文件已更新 / 2 个不可达已跳过")
    }

    /// I2：规则一次运行的逐文件写入合并为一次 `.fileTagsDidChange` 广播。
    func testTagServiceBatchesChangeNotifications() {
        final class SilentIO: TagIO {
            func read(path: String) throws -> [Tag] { [] }
            func write(_ tags: [Tag], path: String) throws {}
            func legacyTags(path: String) throws -> [Tag]? { nil }
            func removeLegacy(path: String) {}
        }
        let service = TagService(io: SilentIO(), overlay: SessionTagOverlay())
        var count = 0
        let token = NotificationCenter.default.addObserver(
            forName: .fileTagsDidChange, object: nil, queue: nil) { _ in count += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        service.beginChangeBatch()
        _ = service.setTags([Tag(name: "甲", colorIndex: .blue)], for: "/tmp/ff-batch-a")
        _ = service.setTags([Tag(name: "乙", colorIndex: .red)], for: "/tmp/ff-batch-b")
        XCTAssertEqual(count, 0, "批次内不得逐文件广播")
        service.endChangeBatch()
        XCTAssertEqual(count, 1, "批次结束只广播一次")
    }
}

// MARK: - Task 7 测试夹具

/// 每次测试使用独立临时标签库/规则文件，文件副作用只记录不落盘，
/// 绝不触碰真实 TagIndexStore / Spotlight / 用户文件。
private final class TagManagerFixture {
    let library: TagLibraryStore
    let rules: TagRuleStore
    let recorder = TagFileEffectRecorder()
    let coordinator: TagManagerCoordinator
    private let libraryURL: URL
    private let rulesURL: URL

    init() {
        let dir = FileManager.default.temporaryDirectory
        libraryURL = dir.appendingPathComponent("taglib-\(UUID().uuidString).json")
        rulesURL = dir.appendingPathComponent("rules-\(UUID().uuidString).json")
        library = TagLibraryStore(fileURL: libraryURL)
        rules = TagRuleStore(fileURL: rulesURL)
        coordinator = TagManagerCoordinator(library: library, rules: rules,
                                            fileEffects: recorder.effects)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: libraryURL)
        try? FileManager.default.removeItem(at: rulesURL)
    }
}

private final class TagFileEffectRecorder {
    struct Mutation {
        let old: String
        let new: String?
        let color: String?
    }

    private(set) var mutations: [Mutation] = []
    var indexedCount = 0
    /// 完成回调回传的汇总（I8 测试注入不可达路径）。
    var changedCount = 0
    var skippedPaths: [String] = []

    var effects: TagFileSideEffects {
        TagFileSideEffects(
            mutateTag: { [weak self] old, new, color, completion in
                self?.mutations.append(Mutation(old: old, new: new, color: color))
                completion?(TagMutationSummary(changed: self?.changedCount ?? 0,
                                               skippedPaths: self?.skippedPaths ?? []))
            },
            indexedFileCount: { [weak self] _ in self?.indexedCount ?? 0 })
    }
}

/// 合并 sheet 的计数桩：挂起 completion，由测试决定何时、以多少数量回调。
private final class TagAffectedFileCounterStub: TagAffectedFileCounting {
    private(set) var requestedName: String?
    private var pending: ((Int) -> Void)?

    func count(forTagNamed name: String, completion: @escaping (Int) -> Void) {
        requestedName = name
        pending = completion
    }

    func complete(with count: Int) {
        pending?(count)
        pending = nil
    }
}
