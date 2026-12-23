import AppKit
import Defaults
import XCTest
@testable import FlowFinder

/// Plan 10A · 地基排毒与本批全部不变量（T1–T6）。
///
/// 为什么每个 Task 都要一条「真正的守门断言」而不是「能编译就算过」：
/// 本批的六项修复全都属于「删掉/改掉某个东西之后才会回归」的类型 ——
/// 窗口磨砂被换回玻璃层、AI 分类被某个开关重新过滤、磁盘读数又分叉成三套、
/// 横向滚动条偷偷长回来、旧控制器以空壳形态复活 —— 这些都不会让编译报错。
/// 所以这里按 Task 逐条钉死「现状即为契约」。
final class FFPlan10AFoundationTests: XCTestCase {

    // MARK: - T1 · 16 项静态铁笼

    /// 判据脚本必须存在且可被调用（门禁本体在 `make static-scan`，这里守入口不丢）。
    func testPlan10AStaticGateScriptIsPresent() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // FlowFinderTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // FlowFinder
            .deletingLastPathComponent()   // repo
        let gate = root.appendingPathComponent("scripts/check-plan10a-gates.py")
        XCTAssertTrue(FileManager.default.fileExists(atPath: gate.path),
                      "10A 新增的 6 项铁笼判据脚本必须存在：\(gate.path)")
        // 只做 stat，不读内容：仓库在外置卷上，XCTest 宿主里 `String(contentsOf:)`
        // 读外置卷源码会卡在 `open()`（本批实测这条断言单跑要 221 秒）。
        // 「六项都被 static-scan 调用」的证据在 shell 侧 —— `make static-scan` 的输出
        // 会逐项打印 PASS，缺一项就少一行；这条测试只守「判据脚本本身没被删掉」。
        let scan = root.appendingPathComponent("scripts/static-scan.sh")
        XCTAssertTrue(FileManager.default.fileExists(atPath: scan.path),
                      "static-scan.sh 必须存在：\(scan.path)")
    }

    // MARK: - T2 · 窗口与舞台磨砂

    /// 色罩遮盖力：正常态 **0.0**（Plan 10B-Fix · T1 新契约），降透明时回退 1.0 实底。
    ///
    /// 契约变更理由（10B-Fix 实拍）：旧值 0.42 / 0.52 把 `.hudWindow` 磨砂整个闷死在
    /// 色罩下面，窗口看不出任何 behind-window 折射 —— 与设计稿「高透磨砂」差一个量级。
    /// 现在色罩只在「降低透明度」时作为实底回退存在。
    func testWindowCanvasAlphaMatchesPlan() {
        XCTAssertEqual(FFWindowCanvasGradientView.lightAlpha, 0.0, accuracy: 0.001,
                       "浅色色罩必须为 0.0（10B-Fix：让 .hudWindow 完整透出壁纸柔光）")
        XCTAssertEqual(FFWindowCanvasGradientView.darkAlpha, 0.0, accuracy: 0.001,
                       "深色色罩必须为 0.0（同上）")
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: false, reduceTransparency: false),
                       0.0, accuracy: 0.001)
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: true, reduceTransparency: false),
                       0.0, accuracy: 0.001)
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: false, reduceTransparency: true),
                       1.0, accuracy: 0.001,
                       "系统开启「降低透明度」时必须回退 1.0 实底（否则壁纸直接透上来）")
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: true, reduceTransparency: true),
                       1.0, accuracy: 0.001)
    }

    /// 窗口侧栏必须走苹果官方 macOS 26/27 `NSSplitViewController` + `NSSplitViewItem(sidebarWithViewController:)`
    ///（WWDC25 Session 310），移除旧版 `NSVisualEffectView(.sidebar)`，且窗口里**不得**铺满幅 `NSGlassEffectView`。
    @MainActor
    func testWindowBackdropUsesSidebarVibrancyNotGlass() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer { controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        XCTAssertNotNil(controller.windowRootViewController,
                        "窗口必须通过 contentViewController 托管根控制器以启用 macOS 26/27 原生侧栏液态玻璃")
        XCTAssertTrue(controller.window?.contentView is FFWindowRootView,
                      "window.contentView 必须保持 FFWindowRootView 以保留连续曲率圆角与既有不变量")
        let splitVC = try XCTUnwrap(controller.mainSplitViewController,
                                    "主分栏必须由官方 NSSplitViewController 驱动")
        XCTAssertTrue(splitVC.splitView.delegate === splitVC,
                      "NSSplitViewController 必须保持为其 splitView 的 delegate")
        let sidebarItem = try XCTUnwrap(controller.sidebarSplitViewItem,
                                        "侧栏必须通过 NSSplitViewItem(sidebarWithViewController:) 创建")
        XCTAssertEqual(sidebarItem.behavior, .sidebar,
                       "侧栏分栏项 behavior 必须为 .sidebar 以由 AppKit 原生渲染 Liquid Glass + Desktop Tinting")
        XCTAssertTrue(sidebarItem.allowsFullHeightLayout,
                      "侧栏分栏项必须开启 allowsFullHeightLayout")
        XCTAssertNil(controller.windowBackdropView,
                     "遵循 WWDC25 Session 310：必须移除旧版全窗 NSVisualEffectView(.sidebar)，避免阻断原生液态玻璃")

        // 真正常见的玻璃是**控件级**的（底坞圆钮、卡头胶囊）—— 那些是合法用法。
        // 这里禁的是「一张铺满整窗的玻璃」：它会把全窗变成墙纸，上面每层玻璃都在叠玻璃。
        let contentBounds = controller.window?.contentView?.bounds ?? .zero
        func collect(_ view: NSView, into out: inout [NSView]) {
            out.append(view)
            for child in view.subviews { collect(child, into: &out) }
        }
        var all: [NSView] = []
        if let content = controller.window?.contentView { collect(content, into: &all) }
        let fullBleedGlass = all.compactMap { $0 as? NSGlassEffectView }.filter { glass in
            guard let superview = glass.superview else { return false }
            let frame = glass.frame
            return frame.width >= superview.bounds.width - 1
                && frame.height >= superview.bounds.height - 1
                && superview.bounds.width >= contentBounds.width - 1
        }
        XCTAssertTrue(fullBleedGlass.isEmpty,
                      "窗口层不得再铺满幅 NSGlassEffectView（玻璃只留给浮起来的控件）：\(fullBleedGlass.count) 个")
    }

    // MARK: - T3 · 设置「AI 与整理」恒显

    /// 分类一律恒显：AI 开关的任何取值都不得把 `.ai` 从导航里摘掉。
    @MainActor
    func testSettingsAICategoryAlwaysVisibleRegardlessOfLocalAI() {
        let state = FFSettingsNavigationState.shared
        state.resetHistoryForTesting(to: .general)
        defer { state.resetHistoryForTesting(to: .general) }

        for enabled in [true, false] {
            Defaults[.localAIEnabled] = enabled
            XCTAssertTrue(FFSettingsCardSwiftUIView.Category.allCases.contains(.ai),
                          "localAIEnabled=\(enabled) 时「AI 与整理」必须仍在分类表里")
            // 恒显的实质是「能切进去、也能切回来」——死锁 Bug 正是切不回去。
            state.select(.ai)
            XCTAssertEqual(state.selection, .ai, "必须能进入「AI 与整理」")
            state.select(.general)
            XCTAssertEqual(state.selection, .general, "必须能从「AI 与整理」切回通用")
        }
        Defaults[.localAIEnabled] = true
    }

    /// 「仅本地规则」只应关闭引擎，不应改变分类清单长度。
    func testDisabledLocalRulesModeKeepsEightCategories() {
        XCTAssertEqual(FFSettingsCardSwiftUIView.Category.allCases.count, 8,
                       "一级分类恒为 8 个（含 AI 与整理）")
    }

    // MARK: - T4 · 统一磁盘可用空间

    /// 三处入口必须用同一个读数与同一套格式化（误差 ≤ 0.1 GB 的前提是同源）。
    func testDiskSpaceProviderIsSingleSourceWithImportantUsage() throws {
        let snapshot = try XCTUnwrap(FFDiskSpaceProvider.read(path: NSHomeDirectory()),
                                     "必须能读到本机卷容量")
        XCTAssertGreaterThan(snapshot.available, 0, "可用空间必须为正")
        XCTAssertGreaterThan(snapshot.total, snapshot.available,
                             "总容量必须大于可用空间（读反了或用了错误 key）")

        // Finder 口径：available 必须接近 importantUsage 的值，而不是 systemFreeSize。
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey,
                                                      .volumeTotalCapacityKey])
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        let delta = abs(Double(snapshot.available - important)) / Double(max(important, 1))
        XCTAssertLessThan(delta, 0.05,
                          "读数必须来自 volumeAvailableCapacityForImportantUsage（Finder 1:1），实测偏差 \(delta)")
    }

    /// 同一物理卷的多个路径共享一条缓存读数（否则侧栏与底坞会各算一份，差出 0.1 GB）。
    func testDiskSpaceCacheIsKeyedByVolumeIdentity() throws {
        FFDiskSpaceProvider.invalidateAll()
        defer { FFDiskSpaceProvider.invalidateAll() }
        let home = NSHomeDirectory()
        let first = try XCTUnwrap(FFDiskSpaceProvider.current(forPath: home),
                                  "current() 必须给出同步读数")
        XCTAssertEqual(FFDiskSpaceProvider.cachedCountForTesting, 1,
                       "同一物理卷（家目录）只应占一条缓存")
        // 5 秒内再问必须逐字命中同一条快照 —— 这正是三处 UI 拿到同一个数的前提。
        let second = try XCTUnwrap(FFDiskSpaceProvider.current(forPath: home))
        XCTAssertEqual(second, first, "5 秒缓存窗口内两次读数必须完全相同")
        XCTAssertEqual(FFDiskSpaceProvider.cachedCountForTesting, 1,
                       "重复读取不得长出第二条缓存")
    }

    /// 三处 UI 的文案必须逐字一致（侧栏 / 底坞 / 新建卡共用同一格式化出口）。
    func testDiskSpaceTextFormatIsShared() {
        let twoGB = Int64(2_000_000_000)
        XCTAssertEqual(FFDiskSpaceProvider.text(twoGB, precise: true), "2.0 GB")
        XCTAssertEqual(FFDiskSpaceProvider.text(twoGB, precise: false), "2 GB")
        XCTAssertEqual(SidebarView.compactByteText(twoGB, precise: true),
                       FFDiskSpaceProvider.text(twoGB, precise: true),
                       "侧栏必须委托给统一格式化（否则同一块盘两种写法）")
        let snapshot = FFDiskSpaceProvider.Snapshot(available: twoGB, total: 8_000_000_000)
        XCTAssertEqual(snapshot.capacityText, "可用 2.0 GB / 8 GB")
        XCTAssertEqual(snapshot.availableSuffixText, "2.0 GB 可用")
    }

    // MARK: - T5 · 标签色与测试隔离

    /// 默认三标签的语义色映射：重要=红(6) / 工作=蓝(4) / 个人=绿(2)。
    func testDefaultTagColorsMapToRedBlueGreen() {
        XCTAssertEqual(TagColor.fromFinderIndex(6), .red)
        XCTAssertEqual(TagColor.fromFinderIndex(4), .blue)
        XCTAssertEqual(TagColor.fromFinderIndex(2), .green)
        XCTAssertEqual(TagColor.red.hex?.uppercased(), "#FF3B30")
        XCTAssertEqual(TagColor.blue.hex?.uppercased(), "#0A84FF")
        XCTAssertEqual(TagColor.green.hex?.uppercased(), "#34C759")
    }

    /// 新建标签库补种默认三标签时，颜色索引必须正是 6/4/2（不是全橙 7）。
    func testFreshTagLibrarySeedsRedBlueGreen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FFPlan10A-Tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "FFPlan10A-Tags-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TagLibraryStore(fileURL: dir.appendingPathComponent("TagLibrary.json"))
        store.migrateLegacyDefaultsIfNeeded(defaults: defaults)
        let colors = Dictionary(uniqueKeysWithValues: store.tags.map { ($0.name, $0.colorIndex) })
        XCTAssertEqual(colors["重要"], .red, "「重要」必须是红")
        XCTAssertEqual(colors["工作"], .blue, "「工作」必须是蓝")
        XCTAssertEqual(colors["个人"], .green, "「个人」必须是绿")
        XCTAssertFalse(store.tags.contains { $0.colorIndex == .orange },
                       "默认三标签不得出现橙色（真机缺陷：三枚全变橙）")
    }

    /// 测试侧隔离（Plan 10A · T5 的**语义**侧断言）。
    ///
    /// 全仓「测试文件不得裸写 `TagCatalog.shared`」由 `make static-scan` 第 16 项守
    /// （已用构造违规反证会转红）。本条测试不读源码 —— 仓库在外置卷上，XCTest 宿主里
    /// `contentsOfDirectory` 会卡在 `open()`（本批实测：sample 栈顶 100% 在 DirEnumRead → open）。
    /// 这里守的是运行时可验证的那一半：注入临时 store 后，标签库读写必须**完全不碰**
    /// 真实库文件（改前改后真实库的 mtime 与字节都不变）。
    @MainActor
    func testTagCatalogStoreOverrideNeverTouchesRealLibrary() throws {
        let realURL = TagLibraryStore.defaultURL()
        let realBefore = (try? Data(contentsOf: realURL)) ?? Data()
        let mtimeBefore = (try? FileManager.default.attributesOfItem(atPath: realURL.path)[.modificationDate])
            as? Date

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FFPlan10A-Override-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let catalog = TagCatalog.shared
        let previous = catalog.storeOverride
        defer { catalog.storeOverride = previous }
        catalog.storeOverride = TagLibraryStore(fileURL: dir.appendingPathComponent("TagLibrary.json"))

        XCTAssertNotNil(catalog.add(name: "10A隔离自检", color: "#34C759"),
                        "注入临时库后新建必须成功")
        XCTAssertTrue(catalog.tags.contains { $0.name == "10A隔离自检" })

        let realAfter = (try? Data(contentsOf: realURL)) ?? Data()
        let mtimeAfter = (try? FileManager.default.attributesOfItem(atPath: realURL.path)[.modificationDate])
            as? Date
        XCTAssertEqual(realBefore, realAfter,
                       "注入 storeOverride 后不得再写用户真实标签库（字节必须逐字不变）")
        XCTAssertEqual(mtimeBefore, mtimeAfter,
                       "注入 storeOverride 后真实标签库的 mtime 不得变化")
    }

    // MARK: - T6 · 横滚归零与旧壳清零

    /// 全仓 `ScrollView(.horizontal` 归零的**运行时**侧证据。
    ///
    /// 为什么这里不自己扫源码：仓库在外置卷上，XCTest 宿主里对源码目录做
    /// `FileManager.enumerator` 会卡在 `open()`（本批实测：sample 栈顶 100% 落在
    /// `DirEnumRead → open`，测试跑到 4 分钟不动）。这与本仓既有结论一致 ——
    /// 「读源码的判据放 shell，XCTest 只保留纯内存断言」。
    /// 全仓归零由 `make static-scan` 第 11 项守（已用构造违规反证过会转红）。
    /// 这里在内存侧守两件事：① 折行容器存在且语义正确；② 两个曾经的违例点
    /// 都改用了它（通过公开的布局静态成员验证，不读盘）。
    func testNoHorizontalScrollViewInProduction() throws {
        XCTAssertEqual(FFCardOverviewSwiftUIView.gridColumns.count, 1,
                       "总览的卡组条与网格都必须走自适应布局，不给横向滚动留位置")
        // 折行算法本身：窄宽度必须真的分行（这正是不需要横向滚动的前提）。
        let narrow = FFWrapLayout.rows(itemSizes: Array(repeating: CGSize(width: 80, height: 18), count: 6),
                                       maxWidth: 200, spacing: 6)
        XCTAssertGreaterThan(narrow.count, 1, "窄容器必须折行而不是横向滚")
        XCTAssertEqual(narrow.reduce(0) { $0 + $1.count }, 6, "折行不得丢内容")
    }

    /// 折行布局必须真的按宽度换行（不是把内容裁掉、也不是横向滚）。
    ///
    /// 断言直接钉在几何算法上：10 个 60pt 块 + 6pt 间距，200pt 宽只放得下 3 个/行，
    /// 因此必须折成 4 行；而 900pt 宽必须一行放下全部 10 个。
    func testWrapLayoutBreaksIntoMultipleRowsOnNarrowWidth() {
        let items = Array(repeating: CGSize(width: 60, height: 20), count: 10)
        let narrow = FFWrapLayout.rows(itemSizes: items, maxWidth: 200, spacing: 6)
        XCTAssertGreaterThan(narrow.count, 1,
                             "200pt 宽下 10 个 60pt 块必须折成多行，实测 \(narrow.count) 行")
        XCTAssertEqual(narrow.reduce(0) { $0 + $1.count }, 10, "折行不得丢块")
        XCTAssertTrue(narrow.allSatisfy { $0.height == 20 }, "行高取块高")

        let wide = FFWrapLayout.rows(itemSizes: items, maxWidth: 900, spacing: 6)
        XCTAssertEqual(wide.count, 1, "900pt 宽下必须一行放下全部 10 个块")
        XCTAssertEqual(wide.first?.count, 10)
    }

    /// 四套旧控制器必须真的不存在（不是留空壳、也不是只删了文件没删引用）。
    func testRetiredControllersAreGone() {
        let retired = ["SettingsWindowController", "FFSettingsToolPage", "SearchPanelController",
                       "TaskPanelWindowController", "FFTaskCenterToolPage", "FFCardOverviewOverlayView"]
        for name in retired {
            XCTAssertNil(NSClassFromString("FlowFinder.\(name)"),
                         "\(name) 必须物理删除（空壳类等于零僵尸壳红线失守）")
        }
    }

    /// 迁移后的公共类型必须仍在且语义不变（删壳不能删掉别人依赖的能力）。
    func testMigratedPublicTypesKeepSemantics() {
        XCTAssertEqual(SettingsSection.allCases.count, 8, "设置分区枚举必须是 8 项")
        XCTAssertEqual(SettingsSection.fileManage.title, "安全与确认")
        XCTAssertEqual(SearchMode.semantic.rawValue, 2)
        XCTAssertTrue(SearchMode.semantic.requiresContentIndex)
        XCTAssertTrue(FFSearchPanelFormat.showsScopePopup(for: .semantic))
        XCTAssertFalse(FFSearchPanelFormat.showsScopePopup(for: .local))
        XCTAssertEqual(FFShortcutSettings.catalogStorageKeys, FFUserDefaultsKeys.allShortcutKeys,
                       "设置页快捷键目录必须与可改键位表逐条一致（含顺序）")
        XCTAssertEqual(Set(FFShortcutSettings.catalogStorageKeys).count,
                       FFUserDefaultsKeys.allShortcutKeys.count,
                       "快捷键目录不得出现重复键位")
        let customizable = Set(FFUserDefaultsKeys.allShortcutKeys)
        let unknown = FFShortcutSettings.catalogStorageKeys.filter { !customizable.contains($0) }
        XCTAssertTrue(unknown.isEmpty, "目录里有未注册的键位：\(unknown)")
        let undocumented = customizable.subtracting(FFShortcutSettings.catalogStorageKeys)
        XCTAssertTrue(undocumented.isEmpty,
                      "这些可改键位在设置页里看不到（用户只能 defaults write）：\(undocumented)")
    }

    /// 工具标签宿主：设置与任务中心都改为同一张 SwiftUI 卡，必须能装配、能上屏、能拆。
    @MainActor
    func testToolPaneHostsAttachAndDetachSwiftUICards() throws {
        let host = FFPaneContentHostView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))

        FFSettingsPaneHost.shared.attach(to: host)
        XCTAssertTrue(FFSettingsPaneHost.shared.isAttached)
        let settingsView = try XCTUnwrap(FFSettingsPaneHost.shared.viewForTesting)
        XCTAssertTrue(settingsView.isDescendant(of: host), "设置卡必须真的装进宿主")
        FFSettingsPaneHost.shared.detach()
        XCTAssertFalse(FFSettingsPaneHost.shared.isAttached)
        XCTAssertNil(settingsView.superview, "detach 后必须彻底摘下，不留残影")

        FFTaskCenterPaneHost.shared.attach(to: host)
        XCTAssertTrue(FFTaskCenterPaneHost.shared.isAttached)
        let taskView = try XCTUnwrap(FFTaskCenterPaneHost.shared.viewForTesting)
        XCTAssertTrue(taskView.isDescendant(of: host), "任务卡必须真的装进宿主")
        FFTaskCenterPaneHost.shared.detach()
        XCTAssertFalse(FFTaskCenterPaneHost.shared.isAttached)
    }

    /// 总览磁贴类型必须只有一个定义点（AppKit 版已删，SwiftUI 版是唯一真源）。
    func testOverviewTileIsSingleSourceOfTruth() {
        let tile = FFCardOverviewSwiftUIView.Tile(id: UUID(), title: "A", subtitle: "/tmp/a")
        XCTAssertEqual(tile.title, "A")
        XCTAssertEqual(tile.subtitle, "/tmp/a")
        XCTAssertEqual(FFCardOverviewSwiftUIView.gridColumns.count, 1,
                       "总览网格必须只有一条自适应列定义")
    }
}
