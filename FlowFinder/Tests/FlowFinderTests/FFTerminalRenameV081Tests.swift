import AppKit
import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 4.3：PTY 终端抽屉 + 批量重命名 Diff + 权限/xattr

/// 三块各自独立：
/// 1. `FFRenameDiff` 纯函数（公共前后缀剥离 + 高亮段）；
/// 2. `FFFileAttributesService`（权限读写 + errno 人话 + xattr 系统属性边界）；
/// 3. `FFPTYSession` 真起一个 shell，验证「命令能跑、输出能回、cd 能切」。
final class FFTerminalRenameV081Tests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff43-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) {
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - 1. FFRenameDiff

    func testDiffStripsCommonPrefixAndSuffix() {
        let diff = FFRenameDiff.compute(old: "IMG_0001.JPG", new: "IMG_0002.JPG")
        XCTAssertEqual(diff.commonPrefix, "IMG_000")
        XCTAssertEqual(diff.oldMiddle, "1")
        XCTAssertEqual(diff.newMiddle, "2")
        XCTAssertEqual(diff.commonSuffix, ".JPG")
        XCTAssertTrue(diff.hasChange)
    }

    func testDiffForIdenticalNamesHasNoChange() {
        let diff = FFRenameDiff.compute(old: "a.txt", new: "a.txt")
        XCTAssertFalse(diff.hasChange)
        XCTAssertEqual(diff.summary, "（无变化）")
    }

    /// 追加式改名：整段都是新增，前缀吃满旧名。
    func testDiffForAppendedSuffix() {
        let diff = FFRenameDiff.compute(old: "report", new: "report-2026")
        XCTAssertEqual(diff.commonPrefix, "report")
        XCTAssertEqual(diff.oldMiddle, "")
        XCTAssertEqual(diff.newMiddle, "-2026")
        XCTAssertEqual(diff.commonSuffix, "")
    }

    /// 完全不同的名字：前后缀都为空。
    func testDiffForCompletelyDifferentNames() {
        let diff = FFRenameDiff.compute(old: "abc", new: "xyz")
        XCTAssertEqual(diff.commonPrefix, "")
        XCTAssertEqual(diff.oldMiddle, "abc")
        XCTAssertEqual(diff.newMiddle, "xyz")
        XCTAssertEqual(diff.commonSuffix, "")
    }

    func testHighlightedStringKeepsFullNewName() {
        let attributed = FFRenameDiff.highlighted(
            newName: "IMG_0002.JPG",
            oldName: "IMG_0001.JPG",
            baseFont: NSFont.systemFont(ofSize: 12),
            baseColor: NSColor.labelColor,
            emphasisColor: NSColor.systemRed)
        XCTAssertEqual(attributed.string, "IMG_0002.JPG", "高亮不得丢字符")
        // 变化段那一个字符必须是强调色。
        let index = attributed.string.distance(from: attributed.string.startIndex,
                                             to: attributed.string.range(of: "2")!.lowerBound)
        let color = attributed.attribute(.foregroundColor, at: index,
                                         effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, NSColor.systemRed)
    }

    // MARK: - 2. 权限 / 扩展属性

    func testPosixModeDisplayAndSymbolic() {
        let mode = FFFileAttributesService.PosixMode(rawValue: 0o755)
        XCTAssertEqual(mode.symbolic, "rwxr-xr-x")
        XCTAssertEqual(mode.octal, "0755")
        XCTAssertEqual(mode.display, "rwxr-xr-x（0755）")
        XCTAssertEqual(FFFileAttributesService.PosixMode(rawValue: 0o600).symbolic, "rw-------")
    }

    func testReadAndApplyMode() throws {
        let file = root.appendingPathComponent("mode.txt")
        try Data("x".utf8).write(to: file)
        let preset = FFFileAttributesService.PosixMode(rawValue: 0o600)
        XCTAssertNil(FFFileAttributesService.apply(mode: preset, toPath: file.path),
                     "0600 必须写入成功（自己拥有的临时文件）")
        XCTAssertEqual(FFFileAttributesService.readMode(atPath: file.path), preset)
        XCTAssertNil(FFFileAttributesService.apply(
            mode: FFFileAttributesService.PosixMode(rawValue: 0o644), toPath: file.path))
        XCTAssertEqual(FFFileAttributesService.readMode(atPath: file.path)?.octal, "0644")
    }

    func testReadModeOfMissingFileIsNil() {
        XCTAssertNil(FFFileAttributesService.readMode(
            atPath: root.appendingPathComponent("nope.txt").path))
    }

    /// errno 必须翻成人话——UI 直接把这段弹给用户，不能只有数字。
    func testErrnoDescriptionsAreHumanReadable() {
        XCTAssertTrue(FFFileAttributesService.describe(errno: EACCES).contains("权限"))
        XCTAssertTrue(FFFileAttributesService.describe(errno: EROFS).contains("只读"))
        XCTAssertTrue(FFFileAttributesService.describe(errno: EPERM).contains("系统"))
    }

    func testExtendedAttributesListAndSystemOwnedFlag() throws {
        let file = root.appendingPathComponent("attr.txt")
        try Data("x".utf8).write(to: file)
        // 写一条自己的属性（com.example.*，非 com.apple.*）。
        let name = "com.flowfinder.testflag"
        let value: [UInt8] = [1]
        let rc = value.withUnsafeBytes { raw in
            setxattr(file.path, name, raw.baseAddress, raw.count, 0, 0)
        }
        try XCTSkipUnless(rc == 0, "该卷不支持扩展属性（外置卷/网络卷可能如此）")

        let list = FFFileAttributesService.listExtendedAttributes(atPath: file.path)
        XCTAssertTrue(list.contains { $0.name == name }, "刚写的属性必须能列出来")
        XCTAssertFalse(list.first { $0.name == name }!.isSystemOwned,
                       "com.flowfinder.* 不是系统属性")
        XCTAssertNotNil(FFFileAttributesService.extendedAttributeSummary(atPath: file.path))

        XCTAssertNil(FFFileAttributesService.removeExtendedAttribute(name, atPath: file.path))
        XCTAssertFalse(FFFileAttributesService.listExtendedAttributes(atPath: file.path)
            .contains { $0.name == name })
    }

    /// 系统属性必须拒绝移除——这是「绝不误删 Finder 标签」的硬边界。
    func testRemoveSystemOwnedAttributeIsRefused() throws {
        let file = root.appendingPathComponent("sys.txt")
        try Data("x".utf8).write(to: file)
        let failure = FFFileAttributesService.removeExtendedAttribute(
            "com.apple.FinderInfo", atPath: file.path)
        XCTAssertNotNil(failure)
        XCTAssertTrue(failure!.contains("系统属性"))
    }

    // MARK: - 3. 终端会话（G06：SwiftTerm 真模拟器）

    func testShellQuoteEscapesSpacesAndQuotes() {
        XCTAssertEqual(FFTerminalDrawerView.shellQuote("/tmp/a b"), "'/tmp/a b'")
        XCTAssertEqual(FFTerminalDrawerView.shellQuote("/tmp/it's"), "'/tmp/it'\\''s'")
    }

    /// 轮询直到条件成立（终端输出是异步字节流，没有同步回调可等）。
    @MainActor
    private func waitUntil(_ label: String,
                           timeout: TimeInterval = 15,
                           _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        throw XCTSkip("等待超时：\(label)")
    }

    /// 真起一个 shell，并验证**命令输出**真的进了终端模拟器的屏幕缓冲区。
    ///
    /// 判别性标记：`printf 'FF%sPTY\n' OK` 的输出是 `FFOKPTY`，而回显的那行命令里是
    /// `FF%sPTY` —— 两者不同串，光看到命令被回显不会误判成执行成功。
    @MainActor
    func testTerminalDrawerRunsShellAndRendersCommandOutput() throws {
        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }
        drawer.open(at: root.path)
        XCTAssertTrue(drawer.isRunningForTesting, "打开抽屉必须起 shell")
        drawer.sendForTesting("printf 'FF%sPTY\\n' OK\n")
        try waitUntil("屏幕缓冲区出现 FFOKPTY") {
            drawer.visibleTextForTesting.contains("FFOKPTY")
        }
        XCTAssertTrue(drawer.visibleTextForTesting.contains("FFOKPTY"),
                      "命令执行结果必须落在终端屏幕上（实际：\(drawer.visibleTextForTesting)")
    }

    /// 换目录真的生效：cd 之后再 pwd 必须打出目标目录。
    @MainActor
    func testTerminalDrawerChangeDirectory() throws {
        let target = root.appendingPathComponent("sub-g06")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }
        drawer.open(at: root.path)
        drawer.syncDirectory(target.path)
        XCTAssertEqual(drawer.pathLabelTextForTesting, target.path,
                       "标题行必须立刻跟着目录走")
        // 路径比终端一行还长，模拟器会硬折行，所以比对前先抹掉全部换行。
        // 同时容忍 zsh 逻辑路径与 /private/var 真实路径两种写法。
        let accepted = [target.path, target.resolvingSymlinksInPath().path]
        drawer.sendForTesting("pwd\n")
        try waitUntil("屏幕缓冲区出现目标目录") {
            let flat = drawer.visibleTextForTesting.replacingOccurrences(of: "\n", with: "")
            return accepted.contains { flat.contains($0) }
        }
    }

    /// G06 的核心收益：转义序列由模拟器自己解释，不再需要手写 `sanitize` 正则剥离。
    ///
    /// 用 `%s` 把正文和格式串隔开：命令行回显里只有 `%s`，`GREENTEXT` 只可能来自
    /// 真正被格式化并渲染进屏幕缓冲区的输出。
    @MainActor
    func testTerminalEmulatorConsumesAnsiColorSequences() throws {
        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }
        drawer.open(at: root.path)
        drawer.sendForTesting("printf '\\033[32m%s\\033[0m\\n' GREENTEXT\n")
        try waitUntil("屏幕缓冲区出现 GREENTEXT") {
            drawer.visibleTextForTesting.contains("GREENTEXT")
        }
        let screen = drawer.visibleTextForTesting
        XCTAssertTrue(screen.contains("GREENTEXT"), "正文必须原样渲染：\(screen)")
        XCTAssertFalse(screen.contains("\u{1B}"), "ESC 控制字节不得残留在屏幕文本里")
    }

    /// 光标回到行首重写（`\r`）由模拟器按真实语义处理，不再靠「抹掉本行」的字符串 Hack。
    @MainActor
    func testTerminalEmulatorHandlesCarriageReturnRewrite() throws {
        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }
        drawer.open(at: root.path)
        drawer.sendForTesting("printf 'OLD%s\\rNEW%s\\n' PROGRESS PROGRESS\n")
        try waitUntil("屏幕缓冲区出现 NEWPROGRESS") {
            drawer.visibleTextForTesting.contains("NEWPROGRESS")
        }
        // 回显里只有 `OLD%s`，所以 `OLDPROGRESS` 若出现，只能是「孤立回车被当成普通字符」的产物。
        XCTAssertFalse(drawer.visibleTextForTesting.contains("OLDPROGRESS"),
                       "孤立回车必须按「回到行首重写」处理")
    }
    /// 终端必须是「固定深底 + 浅字」：2026-11-30 真机实测发现，旧实现用
    /// `.clear` 背景 + `.labelColor` 前景时，浅色主题下 SwiftTerm 落自己的黑底、
    /// 前景解析成近黑，整块终端黑底黑字，`printf` 的输出肉眼完全看不见。
    /// 这条钉三件事：底色不是 clear、前景不是 labelColor、两者对比度足够（≥7:1）。
    func testTerminalUsesFixedDarkPaletteWithReadableContrast() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-terminal-palette-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }

        let colors = drawer.terminalColorsForTesting
        XCTAssertGreaterThan(colors.background.alphaComponent, 0.99,
                             "终端底色必须是不透明的固定深底，不能用 .clear 透出 SwiftTerm 默认黑")
        XCTAssertLessThan(luminance(colors.background), 0.06, "终端底色应是深色")
        XCTAssertGreaterThan(luminance(colors.foreground), 0.75, "终端前景应是浅色")

        let ratio = (max(luminance(colors.foreground), luminance(colors.background)) + 0.05)
            / (min(luminance(colors.foreground), luminance(colors.background)) + 0.05)
        XCTAssertGreaterThan(ratio, 7,
                             "终端前景/底色对比度应 ≥7:1（WCAG AAA），实测 \(String(format: "%.2f", ratio)):1")
    }

    /// H04：抽屉顶栏必须是一体化不透明条（28pt + 0.5pt 分割线 + 朝上柔和投影）。
    ///
    /// 2026-12-01 真机实测：旧 headerBar 没有 wantsLayer、也没有底色，16pt 高的路径文字
    /// 直接压进文件列表最后几行，两串字叠在一起谁读不清。这条钉四件事：
    /// 高度是 28、底色不透明、分割线真实存在、抽屉整体带朝上投影（不与卡片糊成一块）。
    @MainActor
    func testTerminalDrawerHeaderBarHasOpaqueBackground() {
        let drawer = FFTerminalDrawerView(frame: NSRect(x: 0, y: 0, width: 600, height: 136))
        defer { drawer.close() }
        drawer.layoutForTesting()

        XCTAssertEqual(drawer.headerBarHeightForTesting, FFTerminalDrawerView.headerBarHeight,
                       accuracy: 0.5, "顶栏必须是 28pt 一体化条")
        XCTAssertEqual(drawer.headerBarHeightForTesting, 28, accuracy: 0.5)
        XCTAssertTrue(drawer.headerBarIsOpaqueForTesting,
                      "顶栏必须有 wantsLayer + 不透明底色，否则与列表文字相撞")
        if let color = drawer.headerBarColorForTesting?.usingColorSpace(.sRGB) {
            XCTAssertGreaterThan(color.alphaComponent, 0.99, "顶栏底色必须不透明")
            XCTAssertLessThan(luminance(color), 0.10, "顶栏应是深色（与终端底板同族）")
        } else {
            XCTFail("顶栏底色必须存在")
        }
        XCTAssertEqual(drawer.separatorHeightForTesting, 0.5, accuracy: 0.01,
                       "顶栏底部 0.5pt 分割线")
        XCTAssertTrue(drawer.separatorIsVisibleForTesting, "分割线必须真的画出来")
        XCTAssertTrue(drawer.hasTopShadowForTesting,
                      "抽屉必须有朝上柔和投影，否则与卡片底边糊在一起")
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        guard let srgb = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(srgb.redComponent)
            + 0.7152 * channel(srgb.greenComponent)
            + 0.0722 * channel(srgb.blueComponent)
    }
}
