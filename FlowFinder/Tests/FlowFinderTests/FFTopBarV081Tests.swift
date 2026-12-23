import XCTest
import AppKit
import SwiftUI
@testable import FlowFinder

/// v0.8.1 Task 1.1 顶栏契约：42pt 统一顶栏 + 左导航簇 + 药丸轨道 + 右工具簇 + 540pt 最小窗宽。
@MainActor
final class FFTopBarV081Tests: XCTestCase {

    /// 顶栏固有宽度改为异步下一拍刷新；测试同步读取前泵一拍真实 RunLoop。
    private func settleTopBar(_ controller: MainWindowController, _ bar: FFGlobalTopBar) {
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        bar.layoutSubtreeIfNeeded()
        let exp = expectation(description: "top bar intrinsic refresh")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        bar.layoutSubtreeIfNeeded()
    }

    // MARK: - 度量

    func testTopBarHeightIsFortyTwo() {
        XCTAssertEqual(FFTopBarMetrics.height, 42, accuracy: 0.001)
        XCTAssertEqual(FFTopBarMetrics.centerline, 21, accuracy: 0.001)
        XCTAssertEqual(FFInteractionPolicy.titleBandHeight, 42, accuracy: 0.001)
        XCTAssertEqual(FFInteractionPolicy.tabTopGap, 12, accuracy: 0.001)
    }

    func testCircleButtonDiameters() {
        XCTAssertEqual(FFCircleIconButton.regularDiameter, 26, accuracy: 0.001)
        XCTAssertEqual(FFCircleIconButton.compactDiameter, 24, accuracy: 0.001)
    }

    /// 主按钮底色必须是圆而不是实心方块（真机缺陷：NSRect.fill 画成 24×24 灰方块）。
    func testPrimaryCircleButtonFillsRoundShapeNotSquare() {
        let side = FFCircleIconButton.compactDiameter
        let button = FFCircleIconButton()
        button.frame = NSRect(x: 0, y: 0, width: side, height: side)
        button.setCompact(true)
        button.isPrimary = true
        guard let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else {
            return XCTFail("无法创建位图缓存")
        }
        button.cacheDisplay(in: button.bounds, to: rep)
        let corner = rep.colorAt(x: 1, y: 1)
        let center = rep.colorAt(x: Int(side / 2), y: Int(side / 2))
        XCTAssertNotNil(corner)
        XCTAssertNotNil(center)
        XCTAssertLessThan(corner!.alphaComponent, 0.25,
                          "圆钮四角必须透明，实心方块会在这里留下底色")
        XCTAssertGreaterThan(center!.alphaComponent, 0.5, "圆心必须被主色填充")
    }

    /// 主操作圆钮的图标必须是白色（设计系统 .circle-btn.primary 的 color:#fff），
    /// 否则灰 accent 下箭头与底色同色、按钮看起来是空的。
    func testPrimaryGlyphTintIsWhite() {
        let button = FFCircleIconButton()
        button.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
        XCTAssertNotEqual(button.contentTintColor, NSColor.white)
        button.isPrimary = true
        XCTAssertEqual(button.contentTintColor, NSColor.white,
                       "主操作态图标必须转白")
        button.isPrimary = false
        XCTAssertNotEqual(button.contentTintColor, NSColor.white,
                          "退出主操作态后必须回落到次级文字色")
    }

    // MARK: - 窗口最小尺寸

    func testWindowMinSizeIsFiveFortyByFourTwenty() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        let size = controller.window?.minSize ?? .zero
        XCTAssertEqual(size.width, 540, accuracy: 0.001, "主窗最小宽必须锁死 540pt")
        XCTAssertEqual(size.height, 420, accuracy: 0.001)
    }

    // MARK: - 顶栏结构

    func testNavClusterOrderIsSidebarBackForwardGoUp() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else {
            return XCTFail("顶栏未安装")
        }
        settleTopBar(controller, bar)

        let sidebar = bar.convert(bar.sidebarButton.bounds, from: bar.sidebarButton)
        let back = bar.convert(bar.backButton.bounds, from: bar.backButton)
        let forward = bar.convert(bar.forwardButton.bounds, from: bar.forwardButton)
        let goUp = bar.convert(bar.goUpButton.bounds, from: bar.goUpButton)
        let undo = bar.convert(bar.undoButton.bounds, from: bar.undoButton)

        XCTAssertLessThan(sidebar.minX, back.minX, "侧栏折叠钮必须在后退左侧")
        XCTAssertLessThan(back.minX, forward.minX, "后退必须在前进左侧")
        // Plan 09.3：`↩` 撤下顶栏、`↑ 上一级` 补进来，度量顺序变成 ◧ → ‹ → › → ↑ → ↩。
        XCTAssertLessThan(forward.minX, goUp.minX, "前进必须在「上一级」左侧")
        XCTAssertLessThan(goUp.minX, undo.minX, "「上一级」必须在（已撤下的）撤销度量位左侧")
        // T06：AppKit 圆钮退居「布局度量 + 菜单锚点」，真正画出来的是 SwiftUI 玻璃宿主。
        // 因此这里断言宿主存在且完整覆盖**上屏**那一簇，而不再断言圆钮自身可见。
        guard let leftHost = bar.leftClusterHostForTesting else {
            return XCTFail("左簇玻璃宿主必须存在")
        }
        XCTAssertGreaterThanOrEqual(leftHost.frame.minX, sidebar.minX - 1,
                                    "玻璃宿主必须从侧栏钮左沿起，不能比度量圆钮更靠左")
        // Plan 09.3：宿主右沿以 `↑ 上一级` 为准 —— 撤销钮已不上屏，拿它当参照会把
        // 一条本该绿的断言逼红（宿主当然盖不到一颗刻意不画的钮）。
        XCTAssertGreaterThanOrEqual(leftHost.frame.maxX, goUp.maxX - 1,
                                    "玻璃宿主必须覆盖到「上一级」钮右沿，否则最右那颗被裁掉")
    }

    /// N01（2026-12-02）：右簇恢复成 **4 枚**常驻圆钮（搜索 / 总览 / 工具菜单 / 设置）。
    /// 日夜切换从顶栏撤下，统一收口到设置卡外观分区（默认跟随系统）；
    /// 目录同步、查重、插件中心仍走「工具菜单」下拉；单双栏走药丸轨道/菜单。
    ///
    /// 历史：T06 曾把搜索钮也一并撤下（只留 ⌘⇧F 与「编辑」菜单），
    /// 用户找不到搜索入口 → N01 把它作为第一枚独立圆钮恢复上屏。
    func testToolsClusterHasFourCircleButtons() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else {
            return XCTFail("顶栏未安装")
        }
        settleTopBar(controller, bar)

        XCTAssertEqual(bar.mountedRightCluster.count, 4, "右簇必须有 4 枚常驻圆钮")
        XCTAssertEqual(bar.mountedRightCluster.map(\.tooltipText),
                       ["全局搜索 (⌘⇧F)",
                        "全部卡片拉远总览 (⌘⇧E / ⌃↑)",
                        "工作区工具（目录同步 / 查重 / 插件中心）",
                        "偏好设置卡片 (⌘,)"])
        // T06：日夜切换钮必须已退出视图树（外观改在设置卡里切，默认跟随系统）。
        XCTAssertNil(bar.themeButton.superview, "顶栏不得再挂日夜切换钮")
        // 旧的三枚工具钮与单双栏钮不得进视图树。
        // N01：searchButton 已恢复上屏，不再属于「应被撤下」的集合。
        for legacy in [bar.syncButton, bar.dedupButton, bar.pluginsButton,
                       bar.paneModeButton] {
            XCTAssertNil(legacy.superview, "R1/T6：旧圆钮不应再挂在顶栏视图树里")
        }

        // T06：右簇由 SwiftUI 玻璃宿主绘制，AppKit 圆钮只作布局度量（isHidden = true）。
        // 断言宿主的几何：必须存在、非零宽、且不溢出顶栏右沿。
        guard let rightHost = bar.rightClusterHostForTesting else {
            return XCTFail("右簇玻璃宿主必须存在")
        }
        XCTAssertFalse(rightHost.isHidden, "右簇玻璃宿主不得隐藏")
        XCTAssertGreaterThan(rightHost.frame.width, 0)
        XCTAssertLessThanOrEqual(rightHost.frame.maxX, bar.bounds.width + 0.5,
                                 "右簇玻璃宿主不得溢出顶栏")
        for tool in bar.mountedRightCluster {
            let rect = bar.convert(tool.bounds, from: tool)
            XCTAssertGreaterThan(rect.width, 0, "度量圆钮仍须有真实 frame")
            XCTAssertGreaterThan(rect.height, 0, "度量圆钮仍须有真实 frame")
        }
        let settings = bar.convert(bar.settingsButton.bounds, from: bar.settingsButton)
        XCTAssertEqual(settings.maxX,
                       bar.bounds.width - FFTopBarMetrics.horizontalMargin,
                       accuracy: 1,
                       "设置钮必须钉在右内边距上")
    }

    /// 2026-11-26 返工：宿主宽度必须按 SwiftUI 真实固有宽度，不能再被旧 26pt 圆钮算死。
    ///
    /// 旧实现用 `leftClusterMaxX - leftInset` 定宽（4 枚圆钮 + 缝隙 = 116pt），
    /// 而 SwiftUI 左簇真实固有宽度 ≈ 152pt（单圆钮 30 + 8 间隙 + 胶囊 76 + 8 + 圆钮 30），
    /// 结果玻璃内容被压扁、左右簇与药丸轨全部错位。
    func testClusterHostsUseSwiftUIFittingWidth() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else { return XCTFail("顶栏未安装") }
        settleTopBar(controller, bar)

        guard let leftHost = bar.leftClusterHostForTesting,
              let rightHost = bar.rightClusterHostForTesting else {
            return XCTFail("左右玻璃宿主必须存在")
        }
        XCTAssertGreaterThan(leftHost.fittingWidth, 0, "左簇 SwiftUI 固有宽度必须可测")
        XCTAssertGreaterThan(rightHost.fittingWidth, 0, "右簇 SwiftUI 固有宽度必须可测")
        XCTAssertGreaterThanOrEqual(leftHost.frame.width, leftHost.fittingWidth - 0.5,
                                    "左宿主宽度必须 >= SwiftUI 固有宽度，否则内容被压缩")
        XCTAssertGreaterThanOrEqual(rightHost.frame.width, rightHost.fittingWidth - 0.5,
                                    "右宿主宽度必须 >= SwiftUI 固有宽度，否则内容被压缩")
        // 旧口径（26pt × 4 + 缝隙）必然小于真实固有宽度，这条防的是退回旧算法。
        let legacyWidth = FFCircleIconButton.regularDiameter * 4 + 4 * 3
        XCTAssertGreaterThan(leftHost.fittingWidth, legacyWidth,
                             "SwiftUI 玻璃簇固有宽度必须大于旧 AppKit 圆钮算术宽度")
    }

    /// 2026-11-26 返工：全顶栏四者（左宿主 / 药丸轨 / 右宿主 / 红绿灯带）必须共用一条中线。
    ///
    /// 之前药丸轨铺满 `bounds.height`、左右宿主只有 30pt，四者 midY 各偏 6pt，
    /// 真机上看起来是「药丸比左右胶囊高一截」。
    func testTopBarControlsShareOneCenterline() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else { return XCTFail("顶栏未安装") }
        settleTopBar(controller, bar)

        let expected = bar.bounds.height / 2
        guard let leftHost = bar.leftClusterHostForTesting,
              let rightHost = bar.rightClusterHostForTesting else {
            return XCTFail("左右玻璃宿主必须存在")
        }
        let leftMid = leftHost.frame.midY
        let rightMid = rightHost.frame.midY
        let railMid = bar.pillRail.frame.midY
        XCTAssertEqual(leftMid, expected, accuracy: 0.5, "左宿主必须居中")
        XCTAssertEqual(rightMid, expected, accuracy: 0.5, "右宿主必须居中")
        XCTAssertEqual(railMid, expected, accuracy: 0.5, "药丸轨必须居中")
        XCTAssertEqual(leftMid, rightMid, accuracy: 0.5, "左右宿主中线必须同一条")
        XCTAssertEqual(leftMid, railMid, accuracy: 0.5, "宿主与药丸轨中线必须同一条")
        // 与顶栏共用中线常量一致（42 / 2 == 21）。
        XCTAssertEqual(expected, FFTopBarMetrics.centerline, accuracy: 0.5,
                       "bounds.height / 2 必须等于契约里的 centerline")
        XCTAssertEqual(FFTopBarMetrics.centerline, FFTopBarMetrics.height / 2, accuracy: 0.5,
                       "centerline 必须恒为顶栏高度一半")
    }

    /// 2026-11-26 返工：左右宿主与药丸轨三者横向**零重叠**，且药丸轨不越出顶栏。
    func testTopBarClustersAndRailNeverOverlap() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else { return XCTFail("顶栏未安装") }
        settleTopBar(controller, bar)

        guard let leftHost = bar.leftClusterHostForTesting,
              let rightHost = bar.rightClusterHostForTesting else {
            return XCTFail("左右玻璃宿主必须存在")
        }
        let left = leftHost.frame
        let right = rightHost.frame
        let rail = bar.pillRail.frame
        XCTAssertGreaterThanOrEqual(rail.minX, left.maxX - 0.5, "药丸轨不得压到左宿主")
        XCTAssertLessThanOrEqual(rail.maxX, right.minX + 0.5, "药丸轨不得压到右宿主")
        XCTAssertLessThanOrEqual(left.maxX, right.minX - 0.5, "左右宿主不得互相重叠")
        XCTAssertGreaterThanOrEqual(left.minX, -0.5)
        XCTAssertLessThanOrEqual(right.maxX, bar.bounds.width + 0.5)
    }

    /// 2026-11-26 返工（真缺陷守护）：玻璃宿主里 SwiftUI 内容的高度必须就是 30pt 控件带。
    ///
    /// 真机缺陷史：本窗是 `fullSizeContentView`，顶栏紧贴标题栏，`NSHostingView` 默认把
    /// `safeAreaInsets.top`（≈26pt 标题栏）当成不可绘制区，于是 30pt 宿主里量出 **56pt** 的内容，
    /// SwiftUI 把 30pt 的内容垂直居中到 56pt 里 —— 玻璃簇比药丸轨低 13pt（真机量到差 26px @2x）。
    /// 只把 `hosting.frame = bounds` 修不掉，必须 `hosting.safeAreaRegions = []`。
    /// 这条测试把「内容高度 == 30」写成硬契约：任何人改回 4 条约束或忘了关 safeArea，
    /// fittingHeight 立刻回到 56，测试转红。
    func testClusterHostContentHeightMatchesControlBand() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else { return XCTFail("顶栏未安装") }
        settleTopBar(controller, bar)
        guard let leftHost = bar.leftClusterHostForTesting,
              let rightHost = bar.rightClusterHostForTesting else {
            return XCTFail("左右玻璃宿主必须存在")
        }
        let band = FFGlassMetrics.toolbarControlHeight
        XCTAssertLessThanOrEqual(leftHost.fittingHeight, band + 0.5,
                                 "左簇 SwiftUI 内容高度必须是 \(band)pt；超出说明 safeAreaRegions 又把标题栏算进布局了")
        XCTAssertLessThanOrEqual(rightHost.fittingHeight, band + 0.5,
                                 "右簇 SwiftUI 内容高度必须是 \(band)pt；超出说明 safeAreaRegions 又把标题栏算进布局了")
        XCTAssertEqual(leftHost.frame.height, band, accuracy: 0.5, "左宿主高度必须等于控件带")
        XCTAssertEqual(rightHost.frame.height, band, accuracy: 0.5, "右宿主高度必须等于控件带")
    }
    func testAllTopBarIconsVisibleAndInsideBounds() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else {
            return XCTFail("顶栏未安装")
        }
        settleTopBar(controller, bar)

        // R1/T6：只校验真正上屏的按钮（右簇 4 枚 + 左簇 4 枚）。
        let buttons: [NSView] = [bar.sidebarButton,
                                 bar.backButton,
                                 bar.forwardButton,
                                 bar.undoButton] + bar.mountedRightCluster
        for button in buttons {
            let rect = bar.convert(button.bounds, from: button)
            XCTAssertGreaterThan(rect.width, 0)
            XCTAssertGreaterThan(rect.height, 0)
            XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
            XCTAssertLessThanOrEqual(rect.maxX, bar.bounds.width + 0.5)
            XCTAssertGreaterThanOrEqual(rect.minY, -0.5)
            XCTAssertLessThanOrEqual(rect.maxY, bar.bounds.height + 0.5)
        }
    }

    func testPillRailSitsBetweenNavAndToolsClusters() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else {
            return XCTFail("顶栏未安装")
        }
        settleTopBar(controller, bar)

        // Plan 09.3：`↩` 已撤下顶栏，导航簇的最右上屏控件是 `↑ 上一级`。
        let goUp = bar.convert(bar.goUpButton.bounds, from: bar.goUpButton)
        let overview = bar.convert(bar.overviewButton.bounds, from: bar.overviewButton)
        let rail = bar.convert(bar.pillRail.bounds, from: bar.pillRail)
        XCTAssertGreaterThanOrEqual(rail.minX, goUp.maxX - 0.5,
                                    "药丸轨道不得压到导航簇")
        XCTAssertLessThanOrEqual(rail.maxX, overview.minX + 0.5,
                                 "药丸轨道不得压到工具簇")
    }

    // MARK: - 药丸轨道纯逻辑

    func testCompactThresholdIsEightSixty() {
        XCTAssertTrue(FFPillRailMath.shouldCompact(windowWidth: 860))
        XCTAssertTrue(FFPillRailMath.shouldCompact(windowWidth: 540))
        XCTAssertFalse(FFPillRailMath.shouldCompact(windowWidth: 861))
        XCTAssertEqual(FFPillRailMath.compactWindowWidth, 860, accuracy: 0.001)
    }

    func testCompactPillIsTwentyFourSquare() {
        let width = FFPillRailMath.pillWidth(title: "一个相当长的文件夹名称", compact: true)
        XCTAssertEqual(width, 24, accuracy: 0.001)
        let regular = FFPillRailMath.pillWidth(title: "下载", compact: false)
        XCTAssertGreaterThan(regular, 24)
    }

    func testViewportFrameWrapsOnlyVisibleCards() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        let pills = [
            FFPillSpec(id: "a", title: "下载", isVisibleCard: true),
            FFPillSpec(id: "b", title: "文档", isFocused: true, isVisibleCard: true),
            FFPillSpec(id: "c", title: "桌面")
        ]
        rail.update(pills: pills, compact: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertEqual(rail.pillViews.count, 3)
        XCTAssertEqual(rail.pillTitles, ["下载", "文档", "桌面"])
        XCTAssertTrue(rail.viewportFrameVisible)
        let frames = rail.viewportFramesForTesting
        XCTAssertEqual(frames.count, 2)
        guard frames.count == 2 else { return }
        XCTAssertTrue(frames[0].contains(rail.pillViews[0].frame))
        XCTAssertTrue(frames[1].contains(rail.pillViews[1].frame))
        XCTAssertFalse(frames[0].intersects(frames[1]))
        XCTAssertFalse(frames.contains { $0.intersects(rail.pillViews[2].frame) })
    }

    func testNoVisibleCardHidesViewportFrame() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [FFPillSpec(id: "a", title: "下载")], compact: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertFalse(rail.viewportFrameVisible)
    }

    func testCompactModeKeepsTitlesButHidesLabels() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        rail.update(pills: [FFPillSpec(id: "a", title: "下载", isVisibleCard: true)],
                    compact: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertTrue(rail.isCompact)
        XCTAssertEqual(rail.pillTitles, ["下载"], "紧凑态仍保留标题字符串")
        XCTAssertEqual(rail.pillViews[0].frame.width, 24, accuracy: 0.001)
    }

    // MARK: - 药丸宽度回归（真机缺陷：短标题被截断成「...」）

    /// 短中文标题（「归档」「下载」）在焦点态也必须留出足够放完整标题的宽度。
    func testShortChineseTitleIsNotTruncated() {
        for title in ["归档", "下载", "桌面"] {
            let available = FFPillRailMath.titleAvailableWidth(
                title: title, compact: false, isFocused: true)
            let textWidth = (title as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: FFPillRailMath.titleFontSize, weight: .medium)
            ]).width
            XCTAssertGreaterThanOrEqual(available, textWidth,
                                        "「\(title)」焦点态可用标题宽 \(available) 小于文字宽 \(textWidth)")
        }
    }

    /// 药丸宽度必须覆盖左侧固定占用 + 文字 + 右侧锁标/关闭钮占用。
    func testPillWidthCoversAllFixedSegments() {
        let title = "Macintosh HD"
        let textWidth = (title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: FFPillRailMath.titleFontSize, weight: .medium)
        ]).width
        let focusedLocked = FFPillRailMath.pillWidth(title: title, compact: false,
                                                     isFocused: true, isLocked: true)
        let expected = FFPillRailMath.leadingWidth + textWidth
            + FFPillRailMath.lockGap + FFPillRailMath.lockSize
            + FFPillRailMath.closeGap + FFPillRailMath.closeHitSize
            + FFPillRailMath.closeTrailingInset
        XCTAssertEqual(focusedLocked, ceil(expected), accuracy: 0.01)
        XCTAssertLessThan(FFPillRailMath.pillWidth(title: title, compact: false),
                          focusedLocked,
                          "非焦点态不需要为关闭钮留宽")
    }

    /// 常规态药丸的标题可用宽度恒为正（旧公式对「归档」算出 −6pt）。
    func testRegularPillTitleWidthIsAlwaysPositive() {
        for title in ["归档", "下载", "Macintosh HD", "Applications"] {
            for focused in [false, true] {
                for locked in [false, true] {
                    let available = FFPillRailMath.titleAvailableWidth(
                        title: title, compact: false, isFocused: focused, isLocked: locked)
                    XCTAssertGreaterThan(available, 0,
                                         "\(title) focused=\(focused) locked=\(locked) 可用宽 \(available)")
                }
            }
        }
    }

    /// 布局里焦点药丸的 frame 宽度必须等于按 spec 计算出的宽度。
    func testLayoutUsesSpecAwarePillWidth() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 900, height: 42))
        let pills = [
            FFPillSpec(id: "a", title: "归档", isFocused: true, isVisibleCard: true),
            FFPillSpec(id: "b", title: "Macintosh HD", isVisibleCard: true)
        ]
        rail.update(pills: pills, compact: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertEqual(rail.pillViews[0].frame.width,
                       FFPillRailMath.pillWidth(for: pills[0], compact: false),
                       accuracy: 0.01)
        XCTAssertEqual(rail.pillViews[1].frame.width,
                       FFPillRailMath.pillWidth(for: pills[1], compact: false),
                       accuracy: 0.01)
        XCTAssertGreaterThan(rail.pillViews[0].frame.width, rail.pillViews[1].frame.width - 200,
                             "焦点药丸必须留出关闭钮空间而非挤掉标题")
    }

    // MARK: - D00（2026-11-27）短标题被挤成「…」

    /// 真机缺陷：顶栏药丸「设置」显示成「⚙ … ×」。
    /// 根因不是文字宽算错，而是**图标占位算错**：旧公式按 `iconSize`(12) 预留，
    /// 而 SF Symbol 在 12pt 字号下的实际墨迹宽是 15–18pt（folder.fill 17 /
    /// wrench 18 / gearshape 15，`xcrun swift` 实测），SwiftUI `HStack` 按真实
    /// 墨迹排版，于是短标题被挤掉约 7pt。这里钉住「可用标题宽 ≥ 真实文字宽」。
    func testPillWidthFitsShortChineseTitleWithoutTruncation() {
        for title in ["设置", "归档", "下载", "桌面"] {
            let available = FFPillRailMath.titleAvailableWidth(
                title: title, compact: false, isFocused: true)
            let textWidth = (title as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: FFPillRailMath.titleFontSize, weight: .medium)
            ]).width
            XCTAssertGreaterThanOrEqual(
                available, textWidth,
                "「\(title)」焦点态可用标题宽 \(available) < 文字宽 \(textWidth)：会被截成「…」")
        }
    }

    /// 图标槽位必须按 SF Symbol 的真实墨迹宽预留，而不是名义字号。
    /// 判别性：改回 `leadingWidth = horizontalPadding + iconSize + titleGap`
    /// 会让 `iconSlot` 与实测墨迹宽脱钩，本断言转红。
    func testPillIconSlotCoversRealSymbolInkWidth() {
        // 12pt medium 下实测最宽的是 wrench.and.screwdriver / externaldrive = 18pt。
        let widestInk: CGFloat = 18
        XCTAssertGreaterThanOrEqual(
            FFPillRailMath.iconSlot, widestInk,
            "图标槽位 \(FFPillRailMath.iconSlot) 小于真实最宽符号 \(widestInk)，短标题必被挤掉")
        XCTAssertGreaterThan(
            FFPillRailMath.iconSlot, FFPillRailMath.iconSize,
            "槽位若等于名义字号，说明又回到「按 12pt 预留而按 18pt 排版」的老毛病")
    }

    // MARK: - 药丸与标签同步

    func testPillRailMirrorsPaneTabs() {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let bar = controller.globalTopBar else {
            return XCTFail("顶栏未安装")
        }
        settleTopBar(controller, bar)
        XCTAssertFalse(bar.pillRail.pillTitles.isEmpty,
                       "双栏默认各一个标签，轨道必须至少有药丸")
    }

    // MARK: - R1/T6 药丸图标与可见卡外框

    func testPillIconsFollowCardKindAndViewportFrameOnlyWrapsVisible() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 600, height: 42))
        let specs = [
            FFPillSpec(id: "a", title: "下载", isFocused: true, isVisibleCard: true, icon: .folder),
            FFPillSpec(id: "b", title: "设置", isLocked: false, isVisibleCard: true, icon: .settings),
            FFPillSpec(id: "c", title: "重复文件扫描", isLocked: false, isVisibleCard: false, icon: .scanSearch),
        ]
        rail.update(pills: specs, compact: false)
        rail.layoutSubtreeIfNeeded()

        // 设置药丸必须用齿轮图标，而不是一律文件夹。
        let icons = rail.pillIconNamesForTesting
        XCTAssertEqual(icons, [.folder, .settings, .scanSearch])
        // 只有 isVisibleCard == true 的两个药丸被共享外框包住。
        XCTAssertTrue(rail.viewportFrameVisible)
        XCTAssertEqual(rail.visibleCardPillCount, 2)
    }

    // MARK: - 2026-11-27 用户裁定：外框防呆 + 轨道连续性

    /// 外框分段防呆：`[可见, 隐藏, 隐藏, 可见]` 四枚药丸，
    /// 每个 viewportFrame 都**不得**与任何 `isVisibleCard == false` 的药丸相交。
    ///
    /// 修前行为：对全部可见药丸无脑 `union`，一段外框从第 1 枚一直跨到第 4 枚，
    /// 把中间两枚隐藏药丸一并圈进去 —— 用户看到的是「外框吞入 3+ 枚药丸」。
    func testViewportFrameNeverSwallowsHiddenPills() {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 800, height: 42))
        let specs = [
            FFPillSpec(id: "a", title: "下载", isVisibleCard: true),
            FFPillSpec(id: "b", title: "文档", isVisibleCard: false),
            FFPillSpec(id: "c", title: "桌面", isVisibleCard: false),
            FFPillSpec(id: "d", title: "应用程序", isVisibleCard: true),
        ]
        rail.update(pills: specs, compact: false)
        rail.layoutSubtreeIfNeeded()

        let frames = rail.pillFramesForTesting
        let visibility = rail.pillVisibilityForTesting
        XCTAssertEqual(frames.count, 4)
        XCTAssertEqual(visibility, [true, false, false, true])

        let viewports = rail.viewportFramesForTesting
        XCTAssertEqual(viewports.count, 2,
                       "两段互不相邻的可见卡必须各自成框（实测 \(viewports.count) 段）")

        for (hiddenOffset, visible) in visibility.enumerated() where !visible {
            let hiddenFrame = frames[hiddenOffset]
            for viewport in viewports {
                XCTAssertFalse(viewport.intersects(hiddenFrame),
                               "外框 \(viewport) 不得与隐藏药丸 #\(hiddenOffset) \(hiddenFrame) 相交")
            }
        }
        // 每段必须真的包住它自己的那枚可见药丸（不能因为防呆把框缩没了）。
        XCTAssertTrue(viewports.contains { $0.contains(frames[0]) }, "第 1 枚可见药丸必须有框包住")
        XCTAssertTrue(viewports.contains { $0.contains(frames[3]) }, "第 4 枚可见药丸必须有框包住")
    }

    /// 轨道与视口外框一致性：双栏 4 标签下切换标签，
    /// 顶栏 `isVisibleCard == true` 的药丸必须 **1…3 枚**；
    /// 在独立栏位模型（`independentSlots` 允许非相邻槽位如 `[1, 3]`）下，
    /// 视口外框必须按连续段切分：不得吞入任何隐藏药丸，且每枚可见药丸都被外框完整包住。
    func testDualPaneVisiblePillsAreContiguousAndAtMostThree() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        // 左右各补到 2 个标签 —— 合计 4 张卡，可见槽位不超过 3 个。
        for side in [PaneSide.left, .right] {
            controller.activatePane(side)
            controller.newTab(in: side, path: NSHomeDirectory())
        }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let leftTabs = try XCTUnwrap(controller.tabsStore(for: .left))
        let rightTabs = try XCTUnwrap(controller.tabsStore(for: .right))
        XCTAssertGreaterThanOrEqual(leftTabs.count + rightTabs.count, 4,
                                    "必须先凑够 4 个标签（实测 \(leftTabs.count)+\(rightTabs.count)）")

        var switches: [(PaneSide, Int)] = []
        for index in 0..<leftTabs.count { switches.append((.left, index)) }
        for index in 0..<rightTabs.count { switches.append((.right, index)) }

        for (side, index) in switches {
            controller.selectTab(side: side, index: index)
            controller.relayoutCardDeck()
            controller.window?.contentView?.layoutSubtreeIfNeeded()

            let rail = try XCTUnwrap(controller.globalTopBar?.pillRail)
            let visibility = rail.pillVisibilityForTesting
            let frames = rail.pillFramesForTesting
            let viewports = rail.viewportFramesForTesting
            let visibleIndices = visibility.enumerated().compactMap { $1 ? $0 : nil }
            XCTAssertFalse(visibleIndices.isEmpty,
                           "\(side) 第 \(index + 1) 个标签：至少要有 1 枚可见药丸")
            XCTAssertLessThanOrEqual(visibleIndices.count, 3,
                                     "\(side) 第 \(index + 1) 个标签：可见药丸不得多于 3 枚（实测 \(visibleIndices)）")
            for (offset, visible) in visibility.enumerated() where frames.indices.contains(offset) {
                let pillFrame = frames[offset]
                if visible {
                    XCTAssertTrue(viewports.contains { $0.contains(pillFrame) },
                                  "\(side) 第 \(index + 1) 个标签：可见药丸 #\(offset) 必须被视口外框包住")
                } else {
                    for viewport in viewports {
                        XCTAssertFalse(viewport.intersects(pillFrame),
                                       "\(side) 第 \(index + 1) 个标签：视口外框不得吞入隐藏药丸 #\(offset)（实测可见 \(visibleIndices)）")
                    }
                }
            }
        }
    }

    func testToolsMenuExposesThreeTools() {
        let bar = FFGlobalTopBar()
        XCTAssertEqual(bar.toolsMenuTitlesForTesting,
                       ["FolderSync 目录对比", "重复文件查重", "插件中心"])
    }

    // MARK: - Plan 09.2 · 顶栏 ‹ › ↩ 接线与可用态（P0 功能漏项回归）

    /// 真缺陷（P0）：顶栏 `<` / `>` 自换成 SwiftUI 玻璃簇后**回调完全没接线** ——
    /// `FFGlobalTopBar.onBack` / `onForward` 全仓零赋值，按钮点得动、界面毫无反应。
    /// 本用例同时钉三件事：① 两个回调都非 nil；② 真的能驱动**焦点目录卡**后退/前进；
    /// ③ 走完之后 `setNavigationAvailability` 把三枚按钮的禁用态同步到位。
    func testTopBarBackAndForwardAreWiredAndDriveFocusCardHistory() throws {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 900)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let bar = try XCTUnwrap(controller.globalTopBar, "顶栏未安装")
        XCTAssertNotNil(bar.onBack, "顶栏后退钮必须已接线（此前恒为 nil，点了没反应）")
        XCTAssertNotNil(bar.onForward, "顶栏前进钮必须已接线")
        XCTAssertTrue(controller.topBarNavigationWiredForTesting)

        // 造两段历史：焦点目录卡导航到两条互不相同的临时目录。
        let slot = try XCTUnwrap(controller.focusedFolderNavigationSlot(),
                                 "接管期应有焦点目录卡（实测焦点卡不是文件卡）")
        let vm = controller.viewModel(slot: slot)
        let base = NSHomeDirectory()
        vm.navigate(to: base)
        controller.newTab(in: slot == 0 ? .left : .right, path: base)
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        guard let folderSlot = controller.focusedFolderNavigationSlot() else {
            return XCTFail("新标签后仍应有焦点目录卡")
        }
        let folderVM = controller.viewModel(slot: folderSlot)
        folderVM.navigate(to: (base as NSString).appendingPathComponent("Documents"))
        folderVM.navigate(to: (base as NSString).appendingPathComponent("Downloads"))
        let depthBefore = folderVM.state.historyIndex
        XCTAssertGreaterThan(depthBefore, 0, "必须先有可退的历史（实测 historyIndex=\(depthBefore)）")

        // ① 后退：按钮真实回调驱动——不是直接调 viewModel。
        XCTAssertTrue(controller.triggerTopBarBackForTesting(),
                      "顶栏后退回调必须真的让焦点目录卡 HISTORY 退一步")
        XCTAssertEqual(folderVM.state.historyIndex, depthBefore - 1)
        // ③ 可用态同步：退到中间位置时两支都该亮。
        var availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertTrue(availability.canGoBack, "退一步后仍可再退，`‹` 必须亮")
        XCTAssertTrue(availability.canGoForward, "退一步后必然可前进，`›` 必须亮")

        // ② 前进：同样走按钮真实回调。
        XCTAssertTrue(controller.triggerTopBarForwardForTesting(),
                      "顶栏前进回调必须真的让焦点目录卡 HISTORY 前进一步")
        XCTAssertEqual(folderVM.state.historyIndex, depthBefore)
        availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertTrue(availability.canGoBack)
        XCTAssertFalse(availability.canGoForward, "回到最新位置后 `›` 必须置灰")

        // 再退到底：`‹` 到栈底必须置灰，`›` 必须亮。
        while folderVM.state.historyIndex > 0 {
            XCTAssertTrue(controller.triggerTopBarBackForTesting())
        }
        availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertFalse(availability.canGoBack, "退到栈底后 `‹` 必须置灰")
        XCTAssertTrue(availability.canGoForward)
    }

    /// 工具卡聚焦时目录历史**必须被忽略**（按设计不越权去退背后隐藏面板的历史）。
    ///
    /// Plan 09.3 起「工具卡」分两类：设置卡有自己的分类历史（\`‹ | ›\` 改为驱动它），
    /// 起始页这类无历史栈的卡则整组隐藏。本用例用**起始页**验证「无历史栈」那一支。
    func testTopBarNavigationIgnoresFocusWhenToolCardHasNoHistory() {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 900)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // 起始页 = 无历史栈的工具卡（`supportsHistoryNavigation == false`）。
        XCTAssertTrue(controller.openOrFocusNewCard(), "应能打开起始页卡片")
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.focusActiveTabCardForQA(), "舞台焦点必须真的切到起始页")
        XCTAssertNil(controller.focusedFolderNavigationSlot(),
                     "起始页聚焦时不得解析出目录槽位（否则 ‹ 会去退背后面板）")

        // 记录背后面板的历史深度：它必须**一动不动**。
        let activeBefore = controller.viewModel(slot: controller.activePaneSlot).state.historyIndex
        XCTAssertFalse(controller.topBarGoBack(), "无历史栈卡聚焦时后退必须被忽略")
        XCTAssertFalse(controller.topBarGoForward(), "无历史栈卡聚焦时前进必须被忽略")
        XCTAssertEqual(controller.viewModel(slot: controller.activePaneSlot).state.historyIndex,
                       activeBefore, "忽略之后背后面板历史不得被改动")

        controller.refreshTopBarNavigationAvailability(force: true)
        let availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertFalse(availability.canGoBack, "无历史栈时 `‹` 必须置灰")
        XCTAssertFalse(availability.canGoForward, "无历史栈时 `›` 必须置灰")
        XCTAssertFalse(availability.canGoUp, "起始页没有父级，`↑` 必须置灰")

        // Plan 09.3 可见性规格：起始页只剩 ◧，`‹ | ›` 与 `↑` 都**不出场**。
        XCTAssertEqual(controller.topBarPlannedItemsForTesting, ["sidebar"],
                       "起始页聚焦时左簇必须只剩折叠收藏夹（实测 \(controller.topBarPlannedItemsForTesting))")
    }
    // MARK: - Plan 09.3 · 顶栏左簇「卡片场景上下文」四场景

    /// 场景 1：**目录卡**聚焦 → `◧` + `‹ | ›` + `↑` 三组全在。
    /// 进入子目录后 `‹` 与 `↑` 可用且真实跳转；回到根 `/` 时 `↑` 置灰（`‹` 仍可用）。
    func testFolderCardShowsAllThreeGroupsAndGoUpNavigates() throws {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 900)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let slot = try XCTUnwrap(controller.focusedFolderNavigationSlot())
        let vm = controller.viewModel(slot: slot)
        // 造一对**真实存在**的父/子目录再导航：
        // 用 NSHomeDirectory()/Documents 这类固定路径会踩「初始面板就可能已经在那个目录」
        // （navigate 对同路径有防重复，不追加历史，`‹` 于是恒灰）。自建临时目录最稳。
        let sandbox = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-topbar-goUp-\(UUID().uuidString)", isDirectory: true)
        let child = sandbox.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let nested = child.path
        vm.navigate(to: sandbox.path)
        vm.navigate(to: nested)
        controller.refreshTopBarNavigationAvailability(force: true)
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // ① 三组全在（顺序：sidebar → navigation → goUp）。
        var items = controller.topBarPlannedItemsForTesting
        XCTAssertTrue(items.contains("sidebar"), "◧ 恒显")
        XCTAssertTrue(items.contains("navigation"), "目录卡必须有 ‹ | ›")
        XCTAssertTrue(items.contains("goUp"), "目录卡必须有 ↑ 上一级")
        XCTAssertEqual(items, ["sidebar", "navigation", "goUp"],
                       "目录卡左簇顺序必须是 ◧ → ‹|› → ↑（实测 \(items)）")

        // ② 进入子目录后 ‹ 与 ↑ 都可用，且 ↑ 真实跳到父目录。
        var availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertTrue(availability.canGoBack, "进过子目录后 `‹` 必须可用")
        XCTAssertTrue(availability.canGoUp, "`\(nested)` 不是根，`↑` 必须可用")
        let before = vm.state.path
        XCTAssertTrue(controller.triggerTopBarGoUpForTesting(),
                      "`↑` 必须真实跳到父目录（不是只亮不禁）")
        XCTAssertEqual(vm.state.path, (before as NSString).deletingLastPathComponent,
                       "`↑` 必须落到父目录")

        // ③ 回根 `/` 时 `↑` 置灰（`canGoUp` 假）。
        vm.navigate(to: "/")
        controller.refreshTopBarNavigationAvailability(force: true)
        availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertFalse(availability.canGoUp, "在文件系统根 `/` 时 `↑` 必须置灰")
        items = controller.topBarPlannedItemsForTesting
        XCTAssertEqual(items, ["sidebar", "navigation", "goUp"],
                       "根目录仍要显示 ↑（置灰，不隐藏）")
        XCTAssertFalse(controller.triggerTopBarGoUpForTesting(),
                       "根目录按 `↑` 必须无事发生")
    }

    /// 场景 2：**支持历史的工具卡（设置卡）** → `◧` + `‹ | ›`，**隐藏 `↑`**；
    /// `onBack` / `onForward` 真实切换分类。
    @MainActor
    func testSettingsCardShowsNavigationHidesGoUpAndSwitchesCategory() throws {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        FFSettingsNavigationState.shared.resetHistoryForTesting(to: .general)
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer {
            FFSettingsNavigationState.shared.resetHistoryForTesting(to: .general)
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 900)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.openToolTab(.settings), "应能打开设置工具卡")
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.focusActiveTabCardForQA(), "舞台焦点必须切到设置卡")

        // 造两段分类历史（与真机上用户点侧栏分区同一条路径）。
        FFSettingsNavigationState.shared.select(.appearance)
        FFSettingsNavigationState.shared.select(.about)
        controller.refreshTopBarNavigationAvailability(force: true)

        let items = controller.topBarPlannedItemsForTesting
        XCTAssertEqual(items, ["sidebar", "navigation"],
                       "设置卡必须有 ‹|› 且**不能**有 ↑（实测 \(items)）")
        var availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertTrue(availability.canGoBack, "切过分类后 `‹` 必须可用")
        XCTAssertFalse(availability.canGoForward, "在历史末端时 `›` 必须置灰")

        // `‹` 真实回到上一分类。
        let beforeBack = FFSettingsNavigationState.shared.selection
        XCTAssertTrue(controller.triggerTopBarBackForTesting(),
                      "`‹` 必须真实回退分类")
        XCTAssertNotEqual(FFSettingsNavigationState.shared.selection, beforeBack,
                          "后退后分类必须变化")
        availability = controller.topBarNavigationAvailabilityForTesting
        XCTAssertTrue(availability.canGoForward, "退一步后 `›` 必须变可用")

        // `›` 真实前进回来。
        XCTAssertTrue(controller.triggerTopBarForwardForTesting(),
                      "`›` 必须真实前进分类")
        XCTAssertEqual(FFSettingsNavigationState.shared.selection, beforeBack,
                       "前进后必须回到原来的分类")
    }

    /// 场景 4：自定义 `extraActions` 注入时，左簇**按声明顺序**渲染并真实触发回调。
    func testExtraContextActionsRenderInOrderAndFireCallbacks() {
        final class Recorder {
            var fired: [String] = []
        }
        let recorder = Recorder()
        var descriptor = FFTopBarContextDescriptor.sidebarOnly
        descriptor.showsNavigation = true
        descriptor.canGoBack = false
        descriptor.canGoForward = true
        descriptor.showsGoUp = true
        descriptor.canGoUp = true
        descriptor.extraActions = [
            FFTopBarContextAction(id: "sync", systemName: "arrow.triangle.2.circlepath",
                                  tooltip: "同步", perform: { recorder.fired.append("sync") }),
            FFTopBarContextAction(id: "export", systemName: "square.and.arrow.up",
                                  tooltip: "导出", isEnabled: false,
                                  perform: { recorder.fired.append("export") })
        ]
        XCTAssertEqual(FFTopBarLeftClusterLayout.plannedItems(for: descriptor).map(\.key),
                       ["sidebar", "navigation", "goUp", "extra:sync", "extra:export"],
                       "扩展动作必须按声明顺序排在 ↑ 之后")

        let bar = FFGlobalTopBar()
        bar.setContextDescriptor(descriptor)
        bar.triggerContextActionForTesting("sync")
        XCTAssertEqual(recorder.fired, ["sync"], "点击必须命中描述符自带的 perform")
        // 描述符未声明的 id：必须安全回落到宿主兜底（不崩、不误触）。
        bar.triggerContextActionForTesting("nope")
        XCTAssertEqual(recorder.fired, ["sync"], "未注册 id 不得触发任何动作")
    }
    /// Plan 09.3 · 菜单 `⌘[` / `⌘]` / `⌘↑` 必须与顶栏走**同一条**链路。
    ///
    /// 缺陷史：三个 `menuGo*` 原先一律打 `activePaneViewModel`（= `activePane` 那一侧），
    /// 同侧双卡同屏时 `activePane` 是**标签归属槽位**、不是渲染焦点卡，用户按 ⌘↑ 会把
    /// 另一张卡的目录退掉。这里用三件事钉住收口：① 目录卡聚焦时三者真的动焦点卡历史；
    /// ② 菜单项可用态与 `topBarContextDescriptor()` 同源；③ 起始页聚焦时 `‹` `›` `↑` 全灰。
    func testMenuNavigationSharesFocusCardChainWithTopBar() throws {
        UserDefaults.standard.removeObject(forKey: FFDeckPresentationPolicy.preferenceKey)
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 900)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let slot = try XCTUnwrap(controller.focusedFolderNavigationSlot())
        let vm = controller.viewModel(slot: slot)
        let sandbox = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-menu-nav-\(UUID().uuidString)", isDirectory: true)
        let child = sandbox.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        vm.navigate(to: sandbox.path)
        vm.navigate(to: child.path)
        controller.refreshTopBarNavigationAvailability(force: true)

        // ① 三个菜单动作真的驱动焦点卡历史 / 目录。
        let beforeIndex = vm.state.historyIndex
        controller.menuGoBack(nil)
        XCTAssertEqual(vm.state.historyIndex, beforeIndex - 1, "⌘[ 必须退焦点卡一步")
        controller.menuGoForward(nil)
        XCTAssertEqual(vm.state.historyIndex, beforeIndex, "⌘] 必须把焦点卡退回原位")
        let beforePath = vm.state.path
        controller.menuGoUp(nil)
        XCTAssertEqual(vm.state.path, (beforePath as NSString).deletingLastPathComponent,
                       "⌘↑ 必须落到父目录")

        // ② 菜单可用态与顶栏描述符同源。
        controller.refreshTopBarNavigationAvailability(force: true)
        let menu = NSMenu()
        let backItem = menu.addItem(withTitle: "后退",
                                    action: #selector(MainWindowController.menuGoBack(_:)),
                                    keyEquivalent: "[")
        let upItem = menu.addItem(withTitle: "上一级",
                                  action: #selector(MainWindowController.menuGoUp(_:)),
                                  keyEquivalent: "")
        let descriptor = controller.topBarContextDescriptor()
        XCTAssertEqual(controller.validateMenuItem(backItem), descriptor.canGoBack,
                       "菜单「后退」可用态必须与顶栏 `‹` 同源")
        XCTAssertEqual(controller.validateMenuItem(upItem), descriptor.canGoUp,
                       "菜单「上一级」可用态必须与顶栏 `↑` 同源")

        // ③ 无历史栈的卡聚焦时三者全灰（菜单不亮、点了也没反应）。
        XCTAssertTrue(controller.openOrFocusNewCard(), "应能打开起始页卡片")
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(controller.focusActiveTabCardForQA(), "舞台焦点必须切到起始页")
        controller.refreshTopBarNavigationAvailability(force: true)
        XCTAssertFalse(controller.validateMenuItem(backItem), "起始页聚焦时「后退」必须置灰")
        XCTAssertFalse(controller.validateMenuItem(upItem), "起始页聚焦时「上一级」必须置灰")
        let parkedIndex = vm.state.historyIndex
        controller.menuGoBack(nil)
        XCTAssertEqual(vm.state.historyIndex, parkedIndex, "起始页聚焦时 ⌘[ 不得动背后面板")
    }

    // MARK: - 侧边栏上方空白处拖动窗口回归

    /// 回归测试：侧边栏展开时，红绿灯右侧至 `◧` 按钮之间的侧栏顶部空白区，
    /// 以及 `◧` 与 `< | >` 之间的间隔区必须穿透 `leftClusterHost`，
    /// 命中 `FFGlobalTopBar(.title)` 并解析为 `.dragWindow`；
    /// 同时 `◧` 按钮本体仍保留 `.panel` 命中，不被拖窗抢走点击。
    func testSidebarTopEmptySpacePassesThroughForWindowDrag() throws {
        let controller = MainWindowController(startsWithSinglePane: false,
                                             showImmediately: false,
                                             runsSelfTests: false)
        defer { controller.close() }
        guard let window = controller.window,
              let contentView = window.contentView,
              let bar = controller.globalTopBar else {
            return XCTFail("主窗口或顶栏未安装")
        }
        var frame = window.frame
        frame.size = NSSize(width: 1200, height: 800)
        window.setFrame(frame, display: false)
        // 测试展开态的命中区域，不依赖上次关闭窗口时的侧栏状态。
        let wasVisible = controller.isSidebarVisible
        defer { controller.setSidebarVisible(wasVisible, animated: false) }
        controller.setSidebarVisible(true, animated: false)
        settleTopBar(controller, bar)

        let leftHost = try XCTUnwrap(bar.leftClusterHostForTesting, "左簇玻璃宿主必须存在")
        let sidebarWidth = controller.layoutSidebarWidth
        XCTAssertGreaterThanOrEqual(sidebarWidth, 180,
                                    "默认展开态侧边栏宽度应 ≥ 180pt（实测 \(sidebarWidth)）")

        let metrics = FFTopBarLeftClusterView.SidebarExpandedLayoutMetrics(
            sidebarWidth: sidebarWidth,
            contentStartX: leftHost.frame.minX
        )
        XCTAssertGreaterThan(metrics.leadingSpacer, 10,
                             "红绿灯与 ◧ 之间应存在可拖动的侧栏顶部空白区")

        let state = FFInteractionState(sidebarVisible: true,
                                       singlePane: false,
                                       pointerInsideTabBuffer: false,
                                       onResizeHandle: false)

        // ① 红绿灯右侧与 `◧` 之间的侧栏顶部空白 → 穿透回顶栏 (.title) 并触发拖窗。
        let leadingGapInHost = NSPoint(x: metrics.leadingSpacer / 2, y: leftHost.bounds.midY)
        let leadingGapInContent = contentView.convert(leadingGapInHost, from: leftHost)
        let leadingHit = contentView.hitTest(leadingGapInContent)
        XCTAssertEqual(FFAreaResolver.region(of: leadingHit), .title,
                       "侧栏上方空白区必须穿透 leftClusterHost 落到顶栏 .title")
        XCTAssertEqual(FFAreaResolver.intent(for: leadingHit, state: state), .dragWindow,
                       "侧栏上方空白区必须解析为 .dragWindow")

        // ② `◧` 按钮本体 → 仍命中 leftClusterHost (.panel)，保证点击折叠侧边栏正常。
        let toggleInHost = NSPoint(x: metrics.toggleMinX + FFTopBarLeftClusterView.SidebarExpandedLayoutMetrics.toggleWidth / 2,
                                   y: leftHost.bounds.midY)
        let toggleInContent = contentView.convert(toggleInHost, from: leftHost)
        let toggleHit = contentView.hitTest(toggleInContent)
        XCTAssertTrue(toggleHit === leftHost || (toggleHit?.isDescendant(of: leftHost) ?? false),
                      "◧ 按钮本体必须命中 leftClusterHost 或其子视图")
        XCTAssertEqual(FFAreaResolver.region(of: toggleHit), .panel,
                       "◧ 按钮区域必须保持 .panel，不能被当成拖窗区")
        XCTAssertNotEqual(FFAreaResolver.intent(for: toggleHit, state: state), .dragWindow,
                          "点击 ◧ 按钮不得被拦截为拖窗")

        // ③ `◧` 与 `< | >` 之间的间隔区 → 同样穿透触发拖窗。
        let middleGapInHost = NSPoint(x: metrics.toggleMaxX + metrics.gapToNav / 2,
                                      y: leftHost.bounds.midY)
        let middleGapInContent = contentView.convert(middleGapInHost, from: leftHost)
        let middleHit = contentView.hitTest(middleGapInContent)
        XCTAssertEqual(FFAreaResolver.region(of: middleHit), .title,
                       "◧ 与导航簇之间的空白间隔必须穿透落到顶栏 .title")
        XCTAssertEqual(FFAreaResolver.intent(for: middleHit, state: state), .dragWindow,
                       "◧ 与导航簇之间的空白间隔必须解析为 .dragWindow")
    }
}
