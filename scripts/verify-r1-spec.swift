import AppKit
import Foundation

/// R1 规格令牌的独立验证（不依赖 XCTest / xcodebuild，agent 上下文可跑）。
///
/// 用法（仓库根目录）：
///   swiftc -parse-as-library FlowFinder/FlowFinder/UI/FFR1Metrics.swift \
///          FlowFinder/FlowFinder/UI/FFHeroHeaderView.swift \
///          FlowFinder/FlowFinder/UI/FFWindowChromeBar.swift \
///          scripts/verify-r1-spec.swift -o /tmp/ff-r1-verify && /tmp/ff-r1-verify
///
/// 存在意义：xcodebuild 的 XCTest 会话在 agent 执行上下文必然 hung，
/// 因此纯值层与组件两态必须有第二条、可当轮执行的证据通道。
@main
struct VerifyR1Spec {
    static func main() {
        var failures: [String] = []
        var assertions = 0

        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            assertions += 1
            if !condition() { failures.append(label) }
        }

        check(FFR1HeroMetrics.expandedHeight == 56.0, "hero expanded 56")
        check(FFR1HeroMetrics.collapsedHeight == 32.0, "hero collapsed 32")
        check(FFR1HeroMetrics.transitionDuration == 0.2, "hero transition 0.2s")
        check(FFR1HeroMetrics.titleFontSize == 21.0, "hero title 21px")
        check(FFR1HeroMetrics.countFontSize == 10.0, "hero count 10px")
        check(FFR1HeroMetrics.horizontalPadding == 14.0, "hero padding 14")
        check(FFR1HeroMetrics.height(isCollapsed: false) == 56.0, "height(expanded)")
        check(FFR1HeroMetrics.height(isCollapsed: true) == 32.0, "height(collapsed)")

        let chrome = FFR1ChromeMetrics.orderedItems
        check(chrome == [
            .trafficLights, .backForward, .sidebarToggle,
            .leftTabGroup, .rightTabGroup, .search, .themeToggle, .paneModeToggle
        ], "chrome order locked")
        check(chrome.count == 8, "chrome item count 8")

        check(FFR1PaneHeaderMetrics.orderedItems == [
            .viewToggle, .displaySettings, .overflowMenu
        ], "pane header action order")
        check(FFR1PaneHeaderMetrics.alwaysVisibleInBothHeroStates, "pane header always visible")

        let hero = FFHeroHeaderView(frame: NSRect(x: 0, y: 0, width: 480, height: 56))
        hero.configure(directoryName: "Users", itemCount: 12, breadcrumb: "Macintosh HD / Users")
        check(hero.isCollapsed == false, "hero starts expanded")
        check(hero.currentHeightForTesting == 56.0, "hero expanded height")
        check(hero.showsTitleForTesting, "expanded shows title")
        check(!hero.showsBreadcrumbForTesting, "expanded hides breadcrumb")
        check(hero.actionItemCountForTesting == 3, "expanded has 3 actions")

        hero.setCollapsed(true, animated: false)
        check(hero.isCollapsed, "hero collapsed")
        check(hero.currentHeightForTesting == 32.0, "hero collapsed height")
        check(!hero.showsTitleForTesting, "collapsed hides title")
        check(hero.showsBreadcrumbForTesting, "collapsed shows breadcrumb")
        check(hero.actionItemCountForTesting == 3, "collapsed keeps 3 actions")

        // R1-B 任务 6：窗口级 chrome 条（纯组件，未接线到主窗口）。
        let chromeBar = FFWindowChromeBar(frame: NSRect(x: 0, y: 0, width: 900, height: 36))
        check(chromeBar.slotItemsForTesting == FFR1ChromeMetrics.orderedItems,
              "chrome bar slot order == orderedItems")
        check(chromeBar.slotItemsForTesting.count == 8, "chrome bar has 8 slots")
        check(chromeBar.arrangedSlotCountForTesting == 8, "all 8 slots are arranged")
        check(FFR1ChromeMetrics.orderedItems.allSatisfy { chromeBar.view(for: $0) != nil },
              "every slot has a host view")
        check(chromeBar.view(for: .leftTabGroup) !== chromeBar.view(for: .rightTabGroup),
              "left / right tab groups are distinct hosts")
        check(chromeBar.tabGroupsClipForTesting, "tab groups clip overflow horizontally")
        check(chromeBar.tabGroupsRelinquishWidthFirstForTesting, "tab groups yield width first")
        check(chromeBar.searchButtonTitleForTesting == "搜索", "search is click-to-expand")
        check(!chromeBar.isSearchExpanded, "search starts collapsed")
        check(chromeBar.searchFieldIsHiddenForTesting, "search field starts hidden")

        chromeBar.toggleSearch()
        check(chromeBar.isSearchExpanded, "toggleSearch expands")
        check(!chromeBar.searchFieldIsHiddenForTesting, "search field becomes visible")
        chromeBar.toggleSearch()
        check(!chromeBar.isSearchExpanded, "toggleSearch collapses again")
        check(chromeBar.slotItemsForTesting == FFR1ChromeMetrics.orderedItems,
              "slot order survives search toggle")

        if failures.isEmpty {
            print("FF_R1_SPEC_VERIFY: PASS (\(assertions) assertions)")
        } else {
            fatalError("FF_R1_SPEC_VERIFY: FAIL (\(failures.count)/\(assertions)) -> \(failures.joined(separator: "; "))")
        }
    }
}
