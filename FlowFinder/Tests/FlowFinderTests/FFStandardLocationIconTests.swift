import AppKit
import XCTest
@testable import FlowFinder

/// G03（2026-11-29 · 1129 计划 Phase 1）· 侧栏标准位置图标在深色下的可见性 + 磁盘占位兜底。
///
/// 真机缺陷有两条，各一条用例：
/// ① 深色侧栏里「桌面 / 下载 / 文稿」几乎看不见 —— 根因是 `FFStandardLocationIcon` 用
///    `.labelColor` 在离屏上下文里画墨迹，深色窗口下被解析成近黑；
/// ② 未挂载卷 / 离线网络卷的 `NSWorkspace.icon(forFile:)` 返回一张几乎全空的占位虚线图，
///    16pt 槽位里就是一个虚线小方框。
final class FFStandardLocationIconTests: XCTestCase {

    // MARK: - 深色可见性

    /// 判据用 WCAG 对比度而不是「看起来亮」：深色近白墨 vs 深灰底、浅色近黑墨 vs 浅灰底，
    /// 两态都必须 ≥ 4.5:1。旧实现在深色下把墨迹画成近黑，对比度会掉到 1.2 左右。
    func testStandardLocationIconsHaveVisibleContrastInDarkAppearance() {
        let darkContrast = FFStandardLocationIcon.contrastRatio(for: true)
        let lightContrast = FFStandardLocationIcon.contrastRatio(for: false)
        XCTAssertGreaterThanOrEqual(darkContrast, 4.5,
                                    "深色侧栏图标对比度 \(darkContrast):1 不达标（旧缺陷 ≈ 1.2）")
        XCTAssertGreaterThanOrEqual(lightContrast, 4.5,
                                    "浅色侧栏图标对比度 \(lightContrast):1 不达标")

        // 深色墨必须比深色底亮（反白），浅色墨必须比浅色底暗 —— 方向都不能反。
        let darkInk = FFUnifiedDockSurface.relativeLuminance(
            FFStandardLocationIcon.resolvedColor(isDark: true))
        let darkBackdrop = FFUnifiedDockSurface.relativeLuminance(
            FFStandardLocationIcon.backdropColor(isDark: true))
        XCTAssertGreaterThan(darkInk, darkBackdrop, "深色下墨迹必须反白，不得与底色同色")

        let lightInk = FFUnifiedDockSurface.relativeLuminance(
            FFStandardLocationIcon.resolvedColor(isDark: false))
        let lightBackdrop = FFUnifiedDockSurface.relativeLuminance(
            FFStandardLocationIcon.backdropColor(isDark: false))
        XCTAssertLessThan(lightInk, lightBackdrop, "浅色下墨迹必须比底色深")

        // 8 个标准位置都必须能命中规格（否则会静默回退到真实文件图标，形状就乱了）。
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = ["\(home)/Desktop", "\(home)/Documents", "\(home)/Downloads",
                     "/Applications", "\(home)/Pictures", "\(home)/Movies",
                     "\(home)/Music", home]
        for path in paths {
            XCTAssertNotNil(FFStandardLocationIcon.spec(forPath: path),
                            "\(path) 必须命中标准位置规格")
            XCTAssertNotNil(FFStandardLocationIcon.icon(forPath: path, side: 16, isDark: true),
                            "\(path) 在深色外观下必须能画出图标")
        }
    }

    // MARK: - 磁盘占位回退

    /// 卷类型 → 回退符号：内部 internaldrive / 外置 externaldrive / 网络 server.rack。
    /// 判别性：旧实现对任何路径都回退到通用 folder，磁盘行看起来像普通文件夹。
    func testDiskRowFallsBackToDriveSymbolsByVolumeKind() {
        XCTAssertEqual(FFStandardLocationIcon.fallbackSymbol(forPath: "/Users/x", isDirectory: true),
                       "internaldrive", "内部路径回退 internaldrive")
        XCTAssertEqual(FFStandardLocationIcon.fallbackSymbol(forPath: "/Volumes/Iris-Data",
                                                             isDirectory: true),
                       "externaldrive", "外置卷回退 externaldrive")
        XCTAssertEqual(FFStandardLocationIcon.fallbackSymbol(forPath: "//nas/share", isDirectory: true),
                       "server.rack", "网络卷回退 server.rack")
        XCTAssertEqual(FFStandardLocationIcon.fallbackSymbol(forPath: "/Volumes/Iris-Data/a.txt",
                                                             isDirectory: false),
                       "doc", "文件回退 doc")

        XCTAssertEqual(FFStandardLocationIcon.volumeKind(forPath: "/Users/x"), .internal)
        XCTAssertEqual(FFStandardLocationIcon.volumeKind(forPath: "/Volumes/Iris-Data"), .external)
        XCTAssertEqual(FFStandardLocationIcon.volumeKind(forPath: "/Network/studio"), .network)
    }

    /// 判据必须只拦「几乎没像素」的返回，不误杀真实图标。
    ///
    /// 判别性：去掉这层判定后，`NSWorkspace` 在未挂载卷 / TCC 拒绝时返回的空图会直接上屏，
    /// 侧栏就是一行「看不见的洞」（真机可见的虚线框）；而误杀真实图标则会把整个侧栏换成
    /// 通用符号。两个方向都在这里钉住。
    func testPlaceholderWorkspaceIconsAreRejectedByInkRatio() {
        // 纯空图：0% 墨迹 —— 必须判不可用。
        let blank = NSImage(size: NSSize(width: 16, height: 16))
        XCTAssertFalse(FFSidebarIconSanity.isUsable(blank), "空图必须判不可用")
        XCTAssertEqual(FFSidebarIconSanity.inkRatio(blank), 0, accuracy: 0.001)

        // 退化返回（一个 1pt 小点）：远低于阈值 —— 必须判不可用。
        let dot = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSColor.gray.setFill()
            NSRect(x: 8, y: 8, width: 1, height: 1).fill()
            return true
        }
        let dotRatio = FFSidebarIconSanity.inkRatio(dot)
        XCTAssertLessThan(dotRatio, FFSidebarIconSanity.minimumInkRatio)
        XCTAssertFalse(FFSidebarIconSanity.isUsable(dot),
                       "退化返回必须判不可用（占比 \(dotRatio)）")

        // 真实系统文件夹图标必须判可用（否则会把全部行都换成通用符号）。
        let folder = NSImage(named: NSImage.folderName)
        XCTAssertTrue(FFSidebarIconSanity.isUsable(folder), "系统文件夹图标必须判可用")
        XCTAssertGreaterThan(FFSidebarIconSanity.inkRatio(folder!), 0.2,
                             "真实图标墨迹占比应远高于阈值，实测 \(FFSidebarIconSanity.inkRatio(folder!))")

        // nil 必须判不可用（TCC 拒绝时是最常见的形态）。
        XCTAssertFalse(FFSidebarIconSanity.isUsable(nil), "nil 图标必须判不可用")
    }
}
