import AppKit
import XCTest

@testable import FlowFinder

/// B1 门禁：最低系统必须是 macOS 26（Liquid Glass 容器 API 的最低版本）。
final class FFDeploymentTargetTests: XCTestCase {
    func testMinimumSystemVersionIsAtLeast26() throws {
        let raw = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String,
            "主 app 缺少 LSMinimumSystemVersion")
        let major = raw.split(separator: ".").compactMap { Int($0) }.first ?? 0
        XCTAssertGreaterThanOrEqual(major, 26, "部署目标应 ≥ 26.0，实际 \(raw)")
    }

    func testGlassContainerIsAvailable() {
        guard #available(macOS 26.0, *) else {
            return XCTFail("测试机需 macOS 26+ 才能验证 Liquid Glass 容器")
        }
        let container = NSGlassEffectContainerView()
        XCTAssertTrue(container.isKind(of: NSGlassEffectContainerView.self))
        XCTAssertNil(container.contentView)
    }
}
