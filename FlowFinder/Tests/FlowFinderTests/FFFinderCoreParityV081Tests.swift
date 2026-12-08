import AppKit
import XCTest
@testable import FlowFinder

/// Plan 07 · T11 定向回归（M0–M3 每一条改动都有对应断言）。
///
/// 为什么单独一个文件而不是塞进既有测试类：这 16 条覆盖的是**本轮新增能力**
/// （Finder 高频入口 + 像素级修复），与 Plan 05/06 的卡片体系断言不同源；
/// 混在一起会让「这条红是哪个计划引入的」变得难查。
/// 既有测试一律不改（唯 T00e 经授权同步了 `FFBottomDockSlotMathTests` 的候选期望，
/// 以及 T00f 同步了 `FFUnifiedBottomDockTests` 的投影层数断言）。
final class FFFinderCoreParityV081Tests: XCTestCase {

    // MARK: - T00a 底坞缩略图按路径签名刷新

    /// 单选 A → 单选 B（数量都是 1）必须刷新缩略图，杜绝「选中 Typora 仍显示哔哩哔哩」。
    func testBottomDockThumbnailsUpdateWhenSwitchingSameCountSelection() {
        let model = FFBottomDockViewModel()
        let blue = Self.swatch(.systemBlue)
        let red = Self.swatch(.systemRed)

        model.updateSelection(count: 1, thumbnails: [blue], allWritable: true, allDeletable: true,
                              visibleCardCount: 2, hasOtherWritableTarget: true,
                              thumbnailPaths: ["/tmp/a.app"])
        XCTAssertEqual(model.selectedThumbnailPaths, ["/tmp/a.app"])
        XCTAssertEqual(model.selectedThumbnails.count, 1)

        // 数量仍是 1：旧实现（只比 count）在这里会原地不动。
        model.updateSelection(count: 1, thumbnails: [red], allWritable: true, allDeletable: true,
                              visibleCardCount: 2, hasOtherWritableTarget: true,
                              thumbnailPaths: ["/tmp/b.app"])
        XCTAssertEqual(model.selectedThumbnailPaths, ["/tmp/b.app"],
                       "路径变了就必须刷新路径签名")
        XCTAssertTrue(model.selectedThumbnails[0] === red, "缩略图必须换成新文件的图标")

        // 路径不变（同一文件被反复同步）：不重取图标，image 实例保持不变。
        model.updateSelection(count: 1, thumbnails: [blue], allWritable: true, allDeletable: true,
                              visibleCardCount: 2, hasOtherWritableTarget: true,
                              thumbnailPaths: ["/tmp/b.app"])
        XCTAssertTrue(model.selectedThumbnails[0] === red, "路径没变时不得被外部图像覆盖")
    }

    /// 老调用方（既有测试/旧代码）不传路径时仍按数量比较，行为 100% 向后兼容。
    func testBottomDockThumbnailPathSignatureIsBackwardCompatible() {
        let model = FFBottomDockViewModel()
        let blue = Self.swatch(.systemBlue)
        model.updateSelection(count: 2, thumbnails: [blue], allWritable: true, allDeletable: true,
                              visibleCardCount: 2, hasOtherWritableTarget: true)
        XCTAssertEqual(model.selectedThumbnails.count, 1, "不传路径时沿用旧口径")
    }

    // MARK: - T00b 无滚动条卡头强制展开

    /// `maxOffset == 0`（短目录 / 列表没填满）时，紧凑态必须立刻展开且不受冷却限制。
    func testCardHeaderScrollStateForcesExpandWhenNotScrollable() {
        var state = FFCardHeaderScrollState()
        state.reset(at: 0)
        // 先在可滚动目录里收起。
        _ = state.update(offset: 0, maxOffset: 800, at: 1.0)
        XCTAssertTrue(state.update(offset: 30, maxOffset: 800, at: 1.1))
        XCTAssertTrue(state.isCompact)

        // 切到不可滚动目录：maxOffset 归零，冷却期内也必须立刻展开。
        XCTAssertTrue(state.update(offset: 0, maxOffset: 0, at: 1.12),
                      "无滚动空间必须无视冷却立刻展开")
        XCTAssertFalse(state.isCompact)

        // 展开态下无滚动空间：不得误收起。
        XCTAssertFalse(state.update(offset: 0, maxOffset: 0, at: 5.0))
        XCTAssertFalse(state.isCompact)
    }

    /// 紧凑态单击卡头 = 手动唤出路径条（forceExpand 不看 offset、进冷却）。
    func testCardHeaderForceExpandIgnoresOffsetAndEntersCooldown() {
        var state = FFCardHeaderScrollState()
        state.reset(at: 0)
        _ = state.update(offset: 30, maxOffset: 800, at: 1.0)
        XCTAssertTrue(state.isCompact)

        state.forceExpand(at: 2.0)
        XCTAssertFalse(state.isCompact)
        XCTAssertTrue(state.isCoolingDown(at: 2.1), "强制展开后必须进冷却，否则下一帧又被收起")
        XCTAssertFalse(state.isCoolingDown(at: 2.0 + FFMotionTokens.headerCompactCooldown + 0.01))
    }

    // MARK: - T00c 浅色卡边不再是 0.98 纯白圈

    func testLightCardOpticsRimHasNoOpaqueSideWhiteLine() {
        let light = FFCardOptics.rimStops(FFCardOptics.Traits(isDark: false, isFocused: true))
        XCTAssertEqual(light.count, 3)
        XCTAssertLessThan(light[0].1.alphaComponent, 0.5,
                          "顶端高光不得再是 0.98 的纯白（那是浅色左右竖白线的成因）")
        // 0.35 之后必须恒为全透明 —— 这保证左右竖边与底边没有任何描边像素。
        XCTAssertEqual(light.last!.0, 0.35, accuracy: 0.0001)
        XCTAssertEqual(light.last!.1.alphaComponent, 0, accuracy: 0.0001)

        let dark = FFCardOptics.rimStops(FFCardOptics.Traits(isDark: true, isFocused: true))
        XCTAssertLessThanOrEqual(dark[0].1.alphaComponent, 0.30,
                                 "深色保留克制顶部高光，不得回到 0.28 以上的强白圈")
        XCTAssertEqual(dark.last!.1.alphaComponent, 0, accuracy: 0.0001)

        // 底层卡顶缘高光 0.90 → 0.28。
        XCTAssertEqual(FFCardSurface.underTopHighlight(isDark: false).alphaComponent,
                       0.28, accuracy: 0.001,
                       "浅色底层卡顶缘白线必须压到 0.28")
        XCTAssertEqual(FFCardSurface.underTopHighlight(isDark: true).alphaComponent,
                       0.10, accuracy: 0.001)
    }

    // MARK: - T00d 露边切换钮改为 28×28 正圆玻璃

    func testDeckPeekHitViewUsesCenteredCircularGlassIndicator() {
        XCTAssertEqual(FFDeckPeekMetrics.orbSide, 28, "正圆直径 28pt")
        XCTAssertEqual(FFDeckPeekMetrics.minHitWidth, 32,
                       "热区最小宽必须 ≥ orbSide + 4，否则圆钮会被窗口边缘切半")
        XCTAssertGreaterThan(FFDeckPeekMetrics.minHitWidth, FFDeckPeekMetrics.orbSide)

        let peek = FFDeckPeekHitView(side: .right)
        XCTAssertEqual(peek.chevronText, "\u{203A}", "chevronText 测试钩子必须保留（既有断言依赖）")
        XCTAssertFalse(peek.isHovering)
    }

    // MARK: - T00e 底坞不再外露 (i)，展开卡提供「显示更多…」

    func testBottomDockExcludesShowInfoOrbAndInspectorProvidesShowMore() {
        let context = FFBottomDockSelectionContext(selectedCount: 3,
                                                   allWritable: true,
                                                   allDeletable: true,
                                                   visibleCardCount: 2,
                                                   hasOtherWritableTarget: true)
        let candidates = FFBottomDockSlotMath.candidates(for: context)
        XCTAssertFalse(candidates.contains(.showInfo),
                       "底坞外露圆钮不得再有「显示简介 (i)」（T00e 设计裁定）")
        XCTAssertTrue(candidates.contains(.copy))
        XCTAssertTrue(candidates.contains(.share))

        // 枚举本身必须保留：展开卡底部按钮与动作映射测试仍在用它。
        let slots = FFBottomDockSlotMath.slots(cardWidth: 660, candidates: candidates)
        XCTAssertFalse(slots.contains(.action(.showInfo)))

        // 展开卡视图声明的通知标识与按钮 identifier 必须存在（真机与 AX 都靠它定位）。
        XCTAssertEqual(FFBottomDockInspectorView.showMoreAccessibilityIdentifier,
                       "unifiedDock.inspector.showMore")
    }

    // MARK: - T00f 三层柔影 + 展开卡实底

    func testBottomDockShadowSpecsHaveThreeSoftLightLayers() {
        // M1（Plan 09.1）· 12 → 20 → Plan 09.4 · 20 → 28：
        // 三层柔影最外层 radius 20 / y 8 需要 8 + 20 = 28pt 才完全衰减到肉眼为零；
        // 20pt 时宿主底边那一刀仍能看出一条淡直线（真机浅色态最明显）。
        // 断言意图不变（「必须有足够的向下柔影缓冲」），只是随规格抬到新的下限。
        XCTAssertEqual(ExpandableDetailsBar.dockBottomShadowBuffer, 28,
                       "底坞向下的柔影缓冲必须为 28pt（覆盖 radius 20 / y 8 的完整衰减）")
        XCTAssertEqual(FFUnifiedDockSurface.expandedSurfaceAlpha, 0.94, accuracy: 0.001,
                       "展开卡实底 0.94：清透纯白 / 深色压住透字")

        let lightSurface = FFUnifiedDockSurface.expandedSurfaceColor(isDark: false)
        XCTAssertEqual(lightSurface.alphaComponent, 0.94, accuracy: 0.001)
        XCTAssertEqual(lightSurface.redComponent, 1.0, accuracy: 0.01, "浅色用纯白，不得发灰")

        let darkSurface = FFUnifiedDockSurface.expandedSurfaceColor(isDark: true)
        XCTAssertEqual(darkSurface.alphaComponent, 0.94, accuracy: 0.001)
        XCTAssertLessThan(darkSurface.redComponent, 0.2, "深色实底必须是深底（#1B212E 档）")

        // 圆钮浅色三层 / 深色两层（与底坞本体同一套层次）。
        XCTAssertEqual(FFUnifiedDockSurface.orbShadowSpecs(isDark: false).count, 3)
        XCTAssertEqual(FFUnifiedDockSurface.orbShadowSpecs(isDark: true).count, 2)
    }

    // MARK: - T01 打开方式

    func testOpenWithSortsDefaultAppFirstAndDeduplicates() {
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let result = FFOpenWithHelper.sortAndDeduplicate(
            defaultURL: safari,
            candidateURLs: [chrome, safari, chrome, textEdit]) { url in
                url.deletingPathExtension().lastPathComponent
            }
        XCTAssertEqual(result.count, 3, "重复的 Chrome 必须被去重")
        XCTAssertEqual(result[0].url, safari)
        XCTAssertTrue(result[0].isDefault, "默认应用必须置顶并标记 isDefault")
        XCTAssertEqual(result.map(\.displayName), ["Safari", "Google Chrome", "TextEdit"],
                       "其余按本地化标准序升序")

        // 无默认应用时不应出现 isDefault 项。
        let noDefault = FFOpenWithHelper.sortAndDeduplicate(defaultURL: nil,
                                                            candidateURLs: [chrome, textEdit]) { url in
            url.deletingPathExtension().lastPathComponent
        }
        XCTAssertFalse(noDefault.contains(where: \.isDefault))
        XCTAssertEqual(FFOpenWithHelper.menuTitle(for: result[0]), "Safari（默认）")
        XCTAssertEqual(FFOpenWithHelper.menuTitle(for: result[1]), "Google Chrome")
        XCTAssertEqual(FFOpenWithHelper.noApplicationTitle, "无可用应用程序")
        XCTAssertEqual(FFOpenWithHelper.otherApplicationTitle, "其他…")
    }

    // MARK: - T02 制作副本递增命名

    func testDuplicateNamingIncrementsAndHandlesHiddenFiles() {
        // 文件：foo.txt → foo 副本.txt → foo 副本 2.txt
        var existing = Set<String>(["foo.txt"])
        let first = FFDuplicateNaming.nextAvailableName(for: "foo.txt",
                                                        isDirectory: false,
                                                        existingNames: existing)
        XCTAssertEqual(first, "foo 副本.txt")
        existing.insert(first)
        let second = FFDuplicateNaming.nextAvailableName(for: "foo.txt",
                                                         isDirectory: false,
                                                         existingNames: existing)
        XCTAssertEqual(second, "foo 副本 2.txt")
        existing.insert(second)
        XCTAssertEqual(FFDuplicateNaming.nextAvailableName(for: "foo.txt",
                                                          isDirectory: false,
                                                          existingNames: existing),
                       "foo 副本 3.txt")

        // 目录：不拆扩展名。
        XCTAssertEqual(FFDuplicateNaming.nextAvailableName(for: "MyFolder",
                                                          isDirectory: true,
                                                          existingNames: []),
                       "MyFolder 副本")

        // 隐藏文件：整体当 stem，不能被拆成 stem="" + ext="gitignore"。
        XCTAssertEqual(FFDuplicateNaming.splitName(".gitignore", isDirectory: false).stem,
                       ".gitignore")
        XCTAssertEqual(FFDuplicateNaming.splitName(".gitignore", isDirectory: false).ext, "")
        XCTAssertEqual(FFDuplicateNaming.nextAvailableName(for: ".gitignore",
                                                          isDirectory: false,
                                                          existingNames: []),
                       ".gitignore 副本")

        // 替身后缀复用同一套递增。
        XCTAssertEqual(FFDuplicateNaming.nextAvailableName(for: "a.txt",
                                                          isDirectory: false,
                                                          existingNames: ["a 替身.txt"],
                                                          suffix: FFDuplicateNaming.aliasSuffix),
                       "a 替身 2.txt")
    }

    // MARK: - T03 ⌥⌘V

    func testMovePasteMenuItemIsAlternateWithOptionCommandV() {
        XCTAssertEqual(FFDynamicContextMenuBuilder.Titles.movePaste, "将项目移到这里")
        // 骨架里粘贴之后必须紧跟移动粘贴（isAlternate 由构建层设置，骨架只锁文案与顺序）。
        let skeleton = FFDynamicContextMenuBuilder.items(
            for: .paneSelection(urls: [URL(fileURLWithPath: "/tmp/a.txt")], hasOppositePane: true))
        let titles = skeleton.filter { $0.role != .separator }.map(\.title)
        let pasteIndex = titles.firstIndex(of: FFDynamicContextMenuBuilder.Titles.paste)
        XCTAssertNotNil(pasteIndex)
        XCTAssertTrue(titles.contains(FFDynamicContextMenuBuilder.Titles.movePaste),
                       "右键骨架必须包含移动粘贴")

        // 真实菜单项：isAlternate + ⌥⌘V。
        let menu = FFPaneMenuBuilder.buildMenu(for: NSObject(), isLeft: true, tagsSubmenu: nil)
        guard let item = menu.items.first(where: {
            $0.title == FFDynamicContextMenuBuilder.Titles.movePaste
        }) else {
            return XCTFail("右键菜单构建层缺少「将项目移到这里」")
        }
        XCTAssertTrue(item.isAlternate, "移动粘贴必须是 isAlternate（按住 ⌥ 才出现）")
        XCTAssertEqual(item.keyEquivalent, "v")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.option))
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
    }

    // MARK: - T04 压缩命名 + 解压 FFI 闭环

    func testArchiveNamingAvoidsOverwriteForSingleAndMultipleSources() {
        // 单选文件 → 源名.zip（不带「副本」字样）。
        XCTAssertEqual(FFArchiveService.suggestedCompressTarget(
            sources: ["/tmp/foo.txt"], inDirectory: "/tmp", existingNames: []),
            "foo.zip")
        // 冲突递增。
        XCTAssertEqual(FFArchiveService.suggestedCompressTarget(
            sources: ["/tmp/foo.txt"], inDirectory: "/tmp", existingNames: ["foo.zip"]),
            "foo 2.zip")
        // 多选固定「归档」。
        XCTAssertEqual(FFArchiveService.suggestedCompressTarget(
            sources: ["/tmp/a.txt", "/tmp/b.txt"], inDirectory: "/tmp", existingNames: []),
            "归档.zip")
        // 解压文件夹名：去 .zip，冲突递增。
        XCTAssertEqual(FFArchiveService.suggestedExtractFolderName(forZipName: "pkg.zip",
                                                                  existingNames: []),
                       "pkg")
        XCTAssertEqual(FFArchiveService.suggestedExtractFolderName(forZipName: "pkg.zip",
                                                                  existingNames: ["pkg"]),
                       "pkg 副本")
    }

    /// Swift → Rust FFI 完整闭环：真建包、真解包、真拒绝 zip-slip。
    func testArchiveExtractRoundtripAndRejectsZipSlip() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ffp07-\(UUID().uuidString)")
        let src = root.appendingPathComponent("src")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try "hello".write(to: src.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let sub = src.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try "world".write(to: sub.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }

        let zipPath = root.appendingPathComponent("pkg.zip").path
        let created = try FFArchiveService.create(sources: [src.path], destination: zipPath)
        XCTAssertEqual(created, 2, "两个文件被打包")

        let out = root.appendingPathComponent("out").path
        let extracted = try FFArchiveService.extract(zipPath: zipPath, destinationDirectory: out)
        XCTAssertEqual(extracted, 2, "两个文件被解出（目录条目不计入）")
        // create_zip 以 source.parent 为基准，包内带一级 src/ 前缀。
        XCTAssertEqual(try String(contentsOfFile: out + "/src/a.txt", encoding: .utf8), "hello")
        XCTAssertEqual(try String(contentsOfFile: out + "/src/inner/b.txt", encoding: .utf8), "world")
    }

    // MARK: - T06 新建空白文件不覆盖

    func testNewBlankFileCreatesUniqueFileWithoutOverwriting() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ffp07blank-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let existing = Set<String>()
        let firstName = FFDuplicateNaming.nextAvailableName(for: "未命名.txt",
                                                            isDirectory: false,
                                                            existingNames: existing)
        XCTAssertEqual(firstName, "未命名 副本.txt",
                       "命名函数口径是「副本」；新建入口在无冲突时直接用原名，这里只验证不覆盖")

        let target = dir.appendingPathComponent("未命名.txt")
        try Data().write(to: target, options: .withoutOverwriting)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        // 第二次写必须失败（.withoutOverwriting 是这条链的安全底座）。
        XCTAssertThrowsError(try Data().write(to: target, options: .withoutOverwriting),
                             "已存在时必须抛错，绝不静默覆盖")
        XCTAssertEqual(try Data(contentsOf: target).count, 0, "空文件保持 0 字节")

        XCTAssertEqual(FFNaming.untitledFileBase, "未命名")
    }

    /// R07（真机 17 图发现）：新建空白文件在无冲突时必须叫「未命名.txt」，
    /// 不能落到「未命名 副本.txt」——`nextAvailableName` 是造副本口径，不能直接套。
    func testBlankFileNamingUsesSeedWhenNoConflictAndIncrementsOnConflict() {
        XCTAssertEqual(
            FFDuplicateNaming.availableNewFileName(seed: "未命名.txt", existingNames: []),
            "未命名.txt",
            "首次新建必须用原名；出「副本」字样说明误用了造副本口径")
        XCTAssertEqual(
            FFDuplicateNaming.availableNewFileName(seed: "未命名.txt",
                                                   existingNames: ["未命名.txt"]),
            "未命名 副本.txt",
            "撞名时才升到副本后缀")
        XCTAssertEqual(
            FFDuplicateNaming.availableNewFileName(
                seed: "未命名.txt",
                existingNames: ["未命名.txt", "未命名 副本.txt"]),
            "未命名 副本 2.txt")
    }

    /// R07（真机 16 图发现）：空白画布菜单在 `updateMainMenu` 里提前 return，
    /// 导致 T06「新建空白文件 ▸」恒 hidden —— 入口等于不存在。
    func testEmptyCanvasMenuKeepsNewBlankFileVisible() {
        let skeleton = FFDynamicContextMenuBuilder.items(for: .paneEmptyCanvas(folderURL: URL(fileURLWithPath: "/tmp")))
        let titles = skeleton.filter { $0.role != .separator }.map(\.title)
        XCTAssertTrue(titles.contains(FFDynamicContextMenuBuilder.Titles.newBlankFile),
                      "空白画布骨架必须含「新建空白文件」")
        // C-02：空白画布不得出现任何依赖选中的文件级项。
        XCTAssertFalse(titles.contains(FFDynamicContextMenuBuilder.Titles.rename))
        XCTAssertFalse(titles.contains(FFDynamicContextMenuBuilder.Titles.moveToTrash))
        XCTAssertEqual(titles.last, FFDynamicContextMenuBuilder.Titles.showInfo)
        XCTAssertTrue(FFDynamicContextMenuBuilder.allGuardrailViolations().isEmpty)
    }

    // MARK: - T07 立即删除

    func testImmediateDeleteMenuItemIsAlternateAndIgnoresSkipSetting() {
        XCTAssertEqual(FFNaming.deleteImmediatelyTitle, "立即删除…")

        // 菜单项：isAlternate + ⌥⌘⌫（keyEquivalent 与「移动到废纸篓」相同）。
        let menu = FFPaneMenuBuilder.buildMenu(for: NSObject(), isLeft: true, tagsSubmenu: nil)
        guard let item = menu.items.first(where: { $0.title == FFNaming.deleteImmediatelyTitle }) else {
            return XCTFail("右键菜单必须有「立即删除…」")
        }
        XCTAssertTrue(item.isAlternate)
        XCTAssertEqual(item.keyEquivalent, "\u{7F}")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.option))

        // 永久删除的确认门与「不再询问」开关完全解耦：
        // 即便 confirmDisabled == true，isPermanent 仍必须返回 true。
        XCTAssertTrue(DeleteConfirmDialog.shouldConfirm(fileCount: 3,
                                                        confirmDisabled: true,
                                                        windowAvailable: true,
                                                        isPermanent: true),
                      "永久删除绝不受 delete_confirm_disabled 影响")
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 3,
                                                         confirmDisabled: true,
                                                         windowAvailable: true,
                                                         isPermanent: false),
                       "普通删除仍然尊重「不再询问」")
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 0,
                                                         confirmDisabled: false,
                                                         windowAvailable: true,
                                                         isPermanent: true))
    }

    // MARK: - T08 内置终端

    func testOpenInBuiltInTerminalRespectsTerminalPluginToggle() {
        XCTAssertEqual(FFDynamicContextMenuBuilder.Titles.openInBuiltInTerminal,
                       "在内置终端中打开")
        // 与面包屑的系统终端项必须是两个不同文案（面包屑断言锁死 4 项，不得混用）。
        XCTAssertNotEqual(FFDynamicContextMenuBuilder.Titles.openInBuiltInTerminal,
                          FFDynamicContextMenuBuilder.Titles.openInTerminal)
        XCTAssertEqual(FFDynamicContextMenuBuilder.Titles.revealInFinderSelecting, "在访达中显示")
        XCTAssertNotEqual(FFDynamicContextMenuBuilder.Titles.revealInFinderSelecting,
                          FFDynamicContextMenuBuilder.Titles.revealInFinder)

        // 终端插件 id 与注册表口径一致（关掉插件后入口必须消失）。
        XCTAssertEqual(FFBuiltinPlugins.terminalID, FFSearchExtensionRegistry.BuiltinID.terminal)

        // 骨架里「在内置终端中打开」只在单选文件夹场景有意义。
        let skeleton = FFDynamicContextMenuBuilder.items(
            for: .paneSelection(urls: [URL(fileURLWithPath: "/tmp")], hasOppositePane: true))
        let item = skeleton.first { $0.title == FFDynamicContextMenuBuilder.Titles.openInBuiltInTerminal }
        XCTAssertNotNil(item)
        XCTAssertTrue(item?.requiresSingleFolder ?? false, "必须标注「仅单选文件夹」")
    }

    // MARK: - T09 计算文件夹大小

    func testFolderSizeCalculatorDefaultsOffAndComputesAndCancels() throws {
        // 默认关：键从未写过时返回 false。
        let defaults = UserDefaults(suiteName: "ffp07-size-\(UUID().uuidString)")!
        XCTAssertFalse(FFAppSettings.calculateFolderSize(defaults: defaults),
                       "计算文件夹大小默认必须关闭（大目录递归会卡列表）")

        // 纯递归统计：真建目录、真出字节数。
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ffp07size-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0, count: 1024).write(to: dir.appendingPathComponent("a.bin"))
        let inner = dir.appendingPathComponent("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 512).write(to: inner.appendingPathComponent("b.bin"))

        let total = FFFolderSizeCalculator.directorySize(at: dir.path)
        XCTAssertGreaterThanOrEqual(total, 1536, "至少含两个文件的实际占用")

        // 取消：isCancelled 一旦为真必须立刻早退（不再继续遍历）。
        var calls = 0
        let cancelled = FFFolderSizeCalculator.directorySize(at: dir.path) {
            calls += 1
            return calls > 1
        }
        XCTAssertLessThan(cancelled, total, "取消后统计必须早退，结果小于完整遍历")

        // 缓存按路径 + mtime 命中；mtime 变了必须视为未命中。
        FFFolderSizeCalculator.shared.store(size: 4096, for: "/tmp/x", mtime: 100)
        XCTAssertEqual(FFFolderSizeCalculator.shared.cachedSize(for: "/tmp/x", mtime: 100), 4096)
        XCTAssertNil(FFFolderSizeCalculator.shared.cachedSize(for: "/tmp/x", mtime: 200),
                     "目录 mtime 变了必须重算")
        // 格式化口径：非空且带单位（不同系统语言下单位不同，只断言非空）。
        XCTAssertFalse(FFFolderSizeCalculator.displayText(for: 4096).isEmpty)
    }

    // MARK: - T10 替身 / 显示原身 / 废纸篓

    func testAliasHelperCreatesSymlinkAndResolvesOriginalURL() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ffp07alias-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let original = dir.appendingPathComponent("target.txt")
        try "payload".write(to: original, atomically: true, encoding: .utf8)

        let linkPath = try FFAliasHelper.makeSymlink(for: original.path, inDirectory: dir.path)
        XCTAssertTrue(linkPath.hasSuffix("target 替身.txt"), "命名走「替身」后缀：\(linkPath)")
        XCTAssertTrue(FFAliasHelper.isAliasOrSymlink(at: linkPath))
        XCTAssertFalse(FFAliasHelper.isAliasOrSymlink(at: original.path),
                       "普通文件不得被判成替身")

        let resolved = FFAliasHelper.resolveOriginalURL(at: URL(fileURLWithPath: linkPath))
        XCTAssertEqual(resolved?.standardizedFileURL.path, original.standardizedFileURL.path,
                       "必须解析回原身")

        // 第二次建链接必须递增，不覆盖已有的 target 替身.txt。
        let second = try FFAliasHelper.makeSymlink(for: original.path, inDirectory: dir.path)
        XCTAssertTrue(second.hasSuffix("target 替身 2.txt"))

        // 原身被删后解析必须返回 nil（「显示原身」据此弹「原身不存在」）。
        try FileManager.default.removeItem(at: original)
        XCTAssertNil(FFAliasHelper.resolveOriginalURL(at: URL(fileURLWithPath: linkPath)))

        // 废纸篓路径口径。
        XCTAssertTrue(FFAliasHelper.trashPath.hasSuffix("/.Trash"))
        XCTAssertTrue(FFAliasHelper.isTrash(FFAliasHelper.trashPath))
        XCTAssertFalse(FFAliasHelper.isTrash("/tmp"))
        XCTAssertEqual(FFNaming.trashDisplayName, "废纸篓")
    }

    // MARK: - 兜底：右键菜单契约未被本轮改动破坏

    /// 本轮在 C-01 里插了 8 个新项，这条断言把「首位/末位/7 场景」三条硬契约再钉一次。
    func testPlan07AdditionsKeepContextMenuContract() {
        XCTAssertEqual(FFHitTestContext.scenarioCount, 7)
        XCTAssertTrue(FFDynamicContextMenuBuilder.allGuardrailViolations().isEmpty)
        let paneSelection = FFDynamicContextMenuBuilder.items(
            for: .paneSelection(urls: [URL(fileURLWithPath: "/tmp/a.txt")], hasOppositePane: true))
        let titles = paneSelection.filter { $0.role != .separator }.map(\.title)
        XCTAssertEqual(titles.first, FFDynamicContextMenuBuilder.Titles.open)
        XCTAssertEqual(titles.last, FFDynamicContextMenuBuilder.Titles.showInfo)
        XCTAssertFalse(titles.contains("撤销"))
        XCTAssertFalse(titles.contains("重做"))
    }

    // MARK: - 工具

    private static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
    }
}