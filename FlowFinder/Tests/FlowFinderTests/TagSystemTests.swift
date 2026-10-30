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
}
