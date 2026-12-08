import AppKit
import XCTest
@testable import FlowFinder

final class FFAccentSourceTests: XCTestCase {
    private func suite() -> UserDefaults {
        let name = "FFAccentSourceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testMigrationClearsLegacyAccentOnce() {
        let defaults = suite()
        defaults.set("#ff375f", forKey: FFAccent.storageKey)

        FFAccent.migrateToUnifiedAccent(defaults: defaults)
        XCTAssertNil(defaults.string(forKey: FFAccent.storageKey))
        XCTAssertTrue(defaults.bool(forKey: FFAccent.unifiedMigrationKey))

        FFAccent.set(hex: "#bf5af2", defaults: defaults)
        FFAccent.migrateToUnifiedAccent(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: FFAccent.storageKey), "#bf5af2")
    }

    func testStaleLegacyAccentIsClearedEvenWhenMigrationKeyExists() {
        let defaults = suite()
        defaults.set(true, forKey: FFAccent.unifiedMigrationKey)
        defaults.set("#ff375f", forKey: FFAccent.storageKey)

        FFAccent.migrateToUnifiedAccent(defaults: defaults)

        XCTAssertNil(defaults.string(forKey: FFAccent.storageKey))
    }

    func testExplicitAccentSurvivesMigration() {
        let defaults = suite()
        FFAccent.set(hex: "#bf5af2", defaults: defaults)

        FFAccent.migrateToUnifiedAccent(defaults: defaults)

        XCTAssertEqual(defaults.string(forKey: FFAccent.storageKey), "#bf5af2")
    }

    /// R1/T7（决定 A）：没存过色时回退到**新的默认强调色**（浅色 #0066CC），
    /// 不再是系统 controlAccentColor —— 系统色在浅色下是 #007AFF，对白字仅 4.02:1。
    func testResolvedHexFallsBackToDefaultAccent() {
        // R1/T7 起强调色按外观分档：浅色 #0066CC（对白字 5.57:1），深色 #0A84FF。
        // 回退值必须等于**当前外观**那一档，而不是恒定浅色档 —— 测试机常跑在深色下。
        let expected = FFAccent.defaultHex(for: NSApp?.effectiveAppearance)
        XCTAssertEqual(FFAccent.resolvedHex(forStoredHex: nil).lowercased(),
                       expected.lowercased())
        XCTAssertEqual(FFAccent.resolvedHex(forStoredHex: "#bf5af2"), "#bf5af2",
                       "用户显式选过的色必须原样保留")
    }

    func testCustomColorIsParsed() {
        let color = FFAccent.color(forStoredHex: "#ff375f")
        XCTAssertEqual(color.ffHexString, "ff375f")
    }
}