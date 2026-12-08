import XCTest
@testable import FlowFinder

final class FFShortcutSettingsTests: XCTestCase {

    func testDefaultsComeFromKeyboardContract() {
        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutNewFolder), "⌘⇧N")
        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutCloseWindow), "⌘⇧W")
        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutDuplicateScan), "⌘⇧D")
        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutListView), "⌥⌘1")
    }

    func testConflictDetectsOverrideAgainstDefaultAndStored() {
        let conflict = FFShortcutSettings.conflict(
            for: "⌘F",
            storageKey: FFUserDefaultsKeys.shortcutNewFolder,
            stored: [:]
        )
        XCTAssertEqual(conflict, FFUserDefaultsKeys.shortcutSearch)

        let storedCustom = [FFUserDefaultsKeys.shortcutRefresh: "⌘R",
                            FFUserDefaultsKeys.shortcutTaskPanel: "⌘R"]
        XCTAssertEqual(
            FFShortcutSettings.conflict(for: "⌘R",
                                        storageKey: FFUserDefaultsKeys.shortcutRefresh,
                                        stored: storedCustom),
            FFUserDefaultsKeys.shortcutTaskPanel
        )
    }

    func testNoConflictForSameKeyOrEmptyValue() {
        XCTAssertNil(FFShortcutSettings.conflict(for: "⌘R",
                                                 storageKey: FFUserDefaultsKeys.shortcutRefresh,
                                                 stored: [:]))
        XCTAssertNil(FFShortcutSettings.conflict(for: "",
                                                 storageKey: FFUserDefaultsKeys.shortcutRefresh,
                                                 stored: [:]))
    }

    func testEveryCustomizableShortcutHasDisplayAndTitle() {
        for key in FFUserDefaultsKeys.allShortcutKeys {
            XCTAssertNotNil(FFShortcutSettings.defaultDisplay(for: key), "missing default for \(key)")
            XCTAssertNotEqual(FFShortcutSettings.title(for: key), key, "missing title for \(key)")
        }
    }

    /// v0.8.1 取证轮（真机抓的真缺陷）：AI 输入条（⌘K）与内置终端（⌘'）在
    /// `FFUserDefaultsKeys.shortcutAICommand` / `.shortcutTerminalDrawer` 与 `FFShortcutSettings`
    /// 里都注册了，但设置页「快捷键」分区的目录没收录 —— 用户在界面上既看不到也改不了，
    /// 只能靠 `defaults write`。这条测试把「目录里出现的键位必须是合法可定制键」与
    /// 「AI / 终端两条必须在目录里」一起钉死。
    func testShortcutCatalogCoversAIAndTerminalAndHasNoUnknownKey() {
        let catalog = SettingsWindowController.shortcutStorageKeysForTesting
        XCTAssertEqual(Set(catalog).count, catalog.count, "快捷键目录不得出现重复键位")

        let customizable = Set(FFUserDefaultsKeys.allShortcutKeys)
        let unknown = catalog.filter { !customizable.contains($0) }
        XCTAssertTrue(unknown.isEmpty, "目录里有未注册的键位：\(unknown)")

        XCTAssertTrue(catalog.contains(FFUserDefaultsKeys.shortcutAICommand),
                      "AI 输入条（⌘K）必须在设置页快捷键目录里")
        XCTAssertTrue(catalog.contains(FFUserDefaultsKeys.shortcutTerminalDrawer),
                      "内置终端（⌘'）必须在设置页快捷键目录里")

        // 目录里每一行的展示串必须与键位默认值一致（默认值被改了而目录没跟，界面上会骗人）。
        for key in catalog {
            XCTAssertNotNil(FFShortcutSettings.defaultDisplay(for: key), "缺少默认展示：\(key)")
            XCTAssertNotEqual(FFShortcutSettings.title(for: key), key, "缺少中文标题：\(key)")
        }
    }
}
