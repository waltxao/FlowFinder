import XCTest
import Defaults
import KeyboardShortcuts
@testable import FlowFinder

final class FFPreferencesTests: XCTestCase {

    private let keys: [Defaults._AnyKey] = [
        Defaults.Keys.showHiddenFiles, Defaults.Keys.showFileTags,
        Defaults.Keys.showFileExtensions, Defaults.Keys.showSystemFiles,
        Defaults.Keys.listDensity, Defaults.Keys.gridIconSize,
        Defaults.Keys.detailsPreviewSize, Defaults.Keys.inspectorThumbEdge,
        Defaults.Keys.localAIEnabled, Defaults.Keys.checkUpdateOnStartup,
        Defaults.Keys.confirmFileOperations, Defaults.Keys.folderFirstSort,
    ]

    override func tearDown() {
        // 测试会写真实 UserDefaults，跑完必须复位，否则污染后续用例与真机。
        for key in keys { key.reset() }
        for storageKey in FFUserDefaultsKeys.allShortcutKeys {
            KeyboardShortcuts.reset(KeyboardShortcuts.Name.ff(storageKey))
        }
        super.tearDown()
    }

    /// 计划硬约束：换 Defaults 不得改任何 UserDefaults key 名，否则老用户配置全丢。
    /// 断言每个 Key 的字符串与 FFUserDefaultsKeys 里的旧常量逐字相同。
    func testDeclaredKeysKeepLegacyUserDefaultsNames() {
        XCTAssertEqual(Defaults.Keys.showHiddenFiles.name, FFUserDefaultsKeys.showHiddenFiles)
        XCTAssertEqual(Defaults.Keys.showFileTags.name, FFUserDefaultsKeys.showFileTags)
        XCTAssertEqual(Defaults.Keys.showFileExtensions.name, FFUserDefaultsKeys.showFileExtensions)
        XCTAssertEqual(Defaults.Keys.showSystemFiles.name, FFUserDefaultsKeys.showSystemFiles)
        XCTAssertEqual(Defaults.Keys.listDensity.name, FFUserDefaultsKeys.listDensity)
        XCTAssertEqual(Defaults.Keys.gridIconSize.name, FFUserDefaultsKeys.gridIconSize)
        XCTAssertEqual(Defaults.Keys.detailsPreviewSize.name, FFUserDefaultsKeys.detailsPreviewSize)
        XCTAssertEqual(Defaults.Keys.inspectorThumbEdge.name, FFUserDefaultsKeys.inspectorThumbEdge)
        XCTAssertEqual(Defaults.Keys.localAIEnabled.name, FFUserDefaultsKeys.localAIEnabled)
        XCTAssertEqual(Defaults.Keys.checkUpdateOnStartup.name, FFUserDefaultsKeys.checkUpdateOnStartup)
        XCTAssertEqual(Defaults.Keys.confirmFileOperations.name, FFUserDefaultsKeys.confirmFileOperations)
        XCTAssertEqual(Defaults.Keys.folderFirstSort.name, FFUserDefaultsKeys.folderFirstSort)
        XCTAssertEqual(Defaults.Keys.appearanceMode.name, FFUserDefaultsKeys.themeMode)
    }

    /// 默认值必须与旧的手写兜底一致，否则没存过偏好的用户升级后观感变了。
    func testDeclaredDefaultsMatchLegacyFallbacks() {
        XCTAssertFalse(Defaults.Keys.showHiddenFiles.defaultValue)
        XCTAssertTrue(Defaults.Keys.showFileTags.defaultValue)
        XCTAssertTrue(Defaults.Keys.showFileExtensions.defaultValue)
        XCTAssertFalse(Defaults.Keys.showSystemFiles.defaultValue)
        XCTAssertEqual(Defaults.Keys.listDensity.defaultValue, "standard")
        XCTAssertEqual(Defaults.Keys.gridIconSize.defaultValue, 112)
        XCTAssertEqual(Defaults.Keys.detailsPreviewSize.defaultValue, 96,
                       "必须与 FFDetailsLayoutPolicy.defaultIconSize 同值")
        XCTAssertEqual(Defaults.Keys.inspectorThumbEdge.defaultValue, 84)
        XCTAssertTrue(Defaults.Keys.localAIEnabled.defaultValue)
        XCTAssertTrue(Defaults.Keys.checkUpdateOnStartup.defaultValue)
        XCTAssertTrue(Defaults.Keys.folderFirstSort.defaultValue)
        XCTAssertEqual(Defaults.Keys.appearanceMode.defaultValue, 3)
    }

    /// 旧配置必须原样被读到：直接往旧 key 名写值，Key 读出来就该是那个值。
    func testLegacyStoredValuesAreReadThroughDeclaredKeys() {
        UserDefaults.standard.set(true, forKey: "show_hidden_files")
        UserDefaults.standard.set("compact", forKey: "list_density")
        UserDefaults.standard.set(150.0, forKey: "grid_icon_size")
        XCTAssertTrue(Defaults[.showHiddenFiles])
        XCTAssertEqual(Defaults[.listDensity], "compact")
        XCTAssertEqual(Defaults[.gridIconSize], 150.0)
    }

    /// 写入必须驱动既有通知 —— 这正是 SwiftUI 设置卡旧 boolBinding 漏掉的一环。
    func testWritingDeclaredKeyBroadcastsLegacyNotification() {
        FFPrefs.start()
        // 通知可能被多个观察者各发一次（App 启动时已注册 + 这一次写入），
        // 所以只数「至少来过一次」，不要求恰好一次。
        var count = 0
        let token = ffObserve(.refreshHiddenFiles) { _ in count += 1 }
        defer { token.remove() }
        Defaults[.showHiddenFiles] = true
        let deadline = Date().addingTimeInterval(3)
        while count == 0 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertGreaterThan(count, 0, "写 Defaults 键必须驱动既有 refreshHiddenFiles 通知")
    }

    /// 录一个新键位，旧 display 字符串与菜单消费格式必须同步更新，
    /// 且清空时旧键要真的被移除（不然菜单会继续显示已删掉的键位）。
    @MainActor
    func testRecorderKeepsLegacyDisplayInSync() {
        let key = FFUserDefaultsKeys.shortcutQuicklook
        let view = FFShortcutRecorderView(storageKey: key)
        XCTAssertEqual(view.shortcutNameForTesting, "ff." + key)

        view.recordForTesting(KeyboardShortcuts.Shortcut(.space, modifiers: []))
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "空格键",
                       "空格键必须回写成旧解析器认的「空格键」")

        view.recordForTesting(KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .shift]))
        let stored = UserDefaults.standard.string(forKey: key) ?? ""
        XCTAssertTrue(stored.contains("K") || stored.contains("k"), "回写串必须带键名，实际 \(stored)")
        XCTAssertTrue(stored.contains("⌘") && stored.contains("⇧"), "回写串必须带修饰符，实际 \(stored)")

        view.recordForTesting(nil)
        XCTAssertNil(UserDefaults.standard.string(forKey: key), "清空键位必须移除旧键")
    }

    /// 迁移：旧 shortcut_* 字符串要能变成 KeyboardShortcuts 存储里的等价键位。
    @MainActor
    func testLegacyShortcutStringsMigrateIntoKeyboardShortcutsStore() {
        UserDefaults.standard.removeObject(forKey: FFShortcutBridge.migrationFlagKey)
        UserDefaults.standard.set("⌘⇧D", forKey: FFUserDefaultsKeys.shortcutDuplicateScan)
        UserDefaults.standard.set("空格键", forKey: FFUserDefaultsKeys.shortcutQuicklook)

        FFShortcutBridge.migrateLegacyShortcutsIfNeeded()

        let dup = KeyboardShortcuts.getShortcut(for: .ff(FFUserDefaultsKeys.shortcutDuplicateScan))
        XCTAssertEqual(dup?.key, .d)
        XCTAssertTrue(dup?.modifiers.contains(.command) == true)
        XCTAssertTrue(dup?.modifiers.contains(.shift) == true)

        let quick = KeyboardShortcuts.getShortcut(for: .ff(FFUserDefaultsKeys.shortcutQuicklook))
        XCTAssertEqual(quick?.key, .space)

        XCTAssertTrue(UserDefaults.standard.bool(forKey: FFShortcutBridge.migrationFlagKey),
                      "迁移必须打标记，避免每次启动覆盖用户后来的改键")
    }

    /// 迁移只做一次：标记存在时，已被新录制器改过的键位不得被旧字符串盖回去。
    @MainActor
    func testMigrationIsIdempotentAndNeverOverwritesNewerKeys() {
        UserDefaults.standard.set(true, forKey: FFShortcutBridge.migrationFlagKey)
        let name = KeyboardShortcuts.Name.ff(FFUserDefaultsKeys.shortcutDuplicateScan)
        KeyboardShortcuts.setShortcut(KeyboardShortcuts.Shortcut(.j, modifiers: [.control]), for: name)
        UserDefaults.standard.set("⌘⇧D", forKey: FFUserDefaultsKeys.shortcutDuplicateScan)

        FFShortcutBridge.migrateLegacyShortcutsIfNeeded()

        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: name)?.key, .j,
                       "已有迁移标记时不得再用旧字符串覆盖")
    }

    /// 设置页旧的 AppKit 录制器必须彻底消失（否则同一页有两套录制入口，行为分叉）。
    func testLegacyHandRolledRecorderTypeIsGone() {
        XCTAssertNil(NSClassFromString("FlowFinder.ShortcutRecorderView"),
                     "手搓 ShortcutRecorderView 必须已删除，改走 KeyboardShortcuts.RecorderCocoa")
        XCTAssertNotNil(NSClassFromString("FlowFinder.FFShortcutRecorderView"))
    }
}