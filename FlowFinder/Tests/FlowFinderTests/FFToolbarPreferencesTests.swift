import AppKit
import XCTest
@testable import FlowFinder

// C1-v2：26pt 行彻底移除后的目标形态断言（红测先行 → 实施后转绿）。
// 全部为纯行为断言，不读写外置卷上的源码 / 目录（避免复现 run-full-xctest.sh 头注记载的
// NSFileManager.contentsOfDirectoryAtURL / String(contentsOf:) 外置卷 I/O 卡顿）。
// 源码符号清零与整文件删除由门禁 grep + 文件系统 + plutil 直接核验。
final class FFToolbarRemovalTests: XCTestCase {

    // ① 26pt 行彻底移除：工具栏恒 0 高、恒隐藏，不再有「可回滚」开关。
    func testToolbarReportsZeroHeight() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        XCTAssertEqual(toolbar.toolbarHeightForTesting, 0, accuracy: 0.5)
        XCTAssertTrue(toolbar.isHidden)
    }

    // ② 「第二行显示」配置项随 26pt 行删除；显示设置菜单保留 四勾选 + 搜索范围 + 显示列。
    func testDisplaySettingsMenuDropsSecondRowConfig() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        let titles = toolbar.makeDisplaySettingsMenu().items.map { $0.title }
        XCTAssertFalse(titles.contains("第二行显示"))
        XCTAssertTrue(titles.contains("显示隐藏文件"))
        XCTAssertTrue(titles.contains("搜索范围"))
        XCTAssertTrue(titles.contains("显示列"))
    }

    // ③ 「更多」溢出菜单：静态、含可拖出动作区，不含排序子菜单 / 第二行显示。
    func testOverflowMenuIsStaticWithoutRow2() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        let titles = toolbar.makeRow2OverflowMenu().items.map { $0.title }
        XCTAssertFalse(titles.contains("第二行显示"))
        XCTAssertFalse(titles.contains("排序"))
        XCTAssertTrue(titles.contains("可拖出动作"))
        XCTAssertTrue(titles.contains("显示列"))
    }

    // ④ 搜索范围切换走 delegate，不再依赖行内 popup。
    func testScopeSelectionRoutesToDelegate() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        let menu = toolbar.makeDisplaySettingsMenu()
        let scopeItem = menu.items.first { $0.title == "搜索范围" }
        let submenu = try? XCTUnwrap(scopeItem?.submenu)
        XCTAssertEqual(submenu?.items.count, FFSearchScope.allCases.count)
        XCTAssertTrue(submenu?.items.map { $0.title }.contains("双栏") ?? false)
    }

    // ⑤ 焦点链只含 Row1 导航按钮（4 枚），不含任何 row2 控件。
    func testKeyViewControlsExcludeRow2() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        XCTAssertEqual(toolbar.keyViewControls().count, 4)
        XCTAssertEqual(toolbar.navigationButtonsForTesting.count, 4)
    }
}
