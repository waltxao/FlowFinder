import XCTest
@testable import FlowFinder

/// Task 6.2 · 全量门禁里「纯内存可判定」的那几条。
///
/// 为什么扫描源码不在 XCTest 里做：`UI/` 在**外置卷**上，测试宿主里逐文件
/// `String(contentsOf:)` 会卡在 `open()` 上（实测 0% CPU 挂死十分钟以上）。
/// 所以静态扫描搬到了 `scripts/static-scan.sh`（`make static-scan`），
/// 本类只保留不碰磁盘的断言：对比度、四条宽度红线、Info.plist 用途声明。
final class FFReleaseGateV081Tests: XCTestCase {

    // MARK: - 1. 深浅双色对比度 ≥ 4.5:1

    func testBodyTextTokensMeetWCAGAA() {
        let pairs: [(String, NSColor, NSColor)] = [
            ("label / windowBackground", NSColor.labelColor, NSColor.windowBackgroundColor),
            ("secondaryLabel / windowBackground",
             NSColor.secondaryLabelColor, NSColor.windowBackgroundColor),
        ]
        for (name, fg, bg) in pairs {
            let ratio = FFContrast.ratio(fg, bg)
            XCTAssertGreaterThanOrEqual(ratio, 4.5,
                                        "\(name) 对比度 \(String(format: "%.2f", ratio)):1，低于 WCAG AA 的 4.5:1")
        }
    }

    func testBodyTextTokensMeetWCAGAAInDarkAppearance() {
        let dark = NSAppearance(named: .darkAqua)
        var label = NSColor.labelColor
        var background = NSColor.windowBackgroundColor
        var secondary = NSColor.secondaryLabelColor
        dark?.performAsCurrentDrawingAppearance {
            label = NSColor.labelColor.usingColorSpace(.sRGB) ?? .white
            background = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? .black
            secondary = NSColor.secondaryLabelColor.usingColorSpace(.sRGB) ?? .white
        }
        XCTAssertGreaterThanOrEqual(FFContrast.ratio(label, background), 4.5, "深色正文对比度不足")
        XCTAssertGreaterThanOrEqual(FFContrast.ratio(secondary, background), 4.5,
                                    "深色次要文字对比度不足（小字也必须能读）")
    }

    /// 强调色作为「选中底」时与白字的对比度。
    ///
    /// R1/T7 用户拍板「决定 A」：浅色主强调色正式定为 **#0066CC**（白字 5.57:1，过正文 AA）。
    /// 原 #0A84FF 只有 3.65:1（仅 AA Large），降为深色模式的取值。
    /// 本测试同时守住三件事：浅色默认就是 0066CC、它过 4.5:1、深色仍用 0A84FF 且不低于 AA Large。
    func testAccentMeetsBodyAAInLightAndAALargeInDark() {
        XCTAssertEqual(FFAccent.defaultHex.lowercased(), "#0066cc",
                       "R1/T7：浅色主强调色必须是 #0066CC")
        let light = NSColor(hex: FFAccent.defaultHex) ?? .clear
        let lightRatio = FFContrast.ratio(.white, light)
        XCTAssertGreaterThanOrEqual(lightRatio, 4.5,
                                    "浅色强调色白字对比度 \(String(format: "%.2f", lightRatio)):1 未过正文 AA")

        XCTAssertEqual(FFAccent.darkHex.lowercased(), "#0a84ff",
                       "深色模式保留 #0A84FF（深底上对比足够）")
        let dark = NSColor(hex: FFAccent.darkHex) ?? .clear
        XCTAssertGreaterThanOrEqual(FFContrast.ratio(.white, dark), 3.0,
                                    "深色强调色白字对比度不得低于 AA Large")

        // 外观分派：浅色给 0066CC、深色给 0A84FF。
        XCTAssertEqual(FFAccent.defaultHex(for: NSAppearance(named: .aqua)).lowercased(), "#0066cc")
        XCTAssertEqual(FFAccent.defaultHex(for: NSAppearance(named: .darkAqua)).lowercased(), "#0a84ff")
    }

    // MARK: - 2. 四条宽度红线（四个阈值严禁混用）

    func testLayoutRedLinesAreUnchanged() {
        XCTAssertEqual(FFDeckLayoutMath.minWindowWidth, 540, "主窗最小宽")
        XCTAssertEqual(FFDeckLayoutMath.sidebarAutoCollapseWidth, 680, "侧栏自动折叠阈值")
        XCTAssertEqual(FFDeckLayoutMath.pillCompactWindowWidth, 860, "药丸缩回阈值")
        XCTAssertEqual(FFDeckLayoutMath.narrowListCardWidth, 520, "单卡紧凑列表阈值")
        // Plan 10C-R2 · T2：300 → 380（三列元信息与卡头按钮不再互相挤爆）。
        XCTAssertEqual(FFDeckLayoutMath.minCardWidth, 380, "单卡最小宽")
    }

    // MARK: - 3. Info.plist 用途声明

    func testRequiredUsageDescriptionsPresent() {
        for key in ["NSDesktopFolderUsageDescription",
                    "NSDocumentsFolderUsageDescription",
                    "NSDownloadsFolderUsageDescription",
                    "NSRemovableVolumesUsageDescription",
                    "NSNetworkVolumesUsageDescription"] {
            XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: key),
                            "Info.plist 缺少用途声明: \(key)")
        }
    }
}