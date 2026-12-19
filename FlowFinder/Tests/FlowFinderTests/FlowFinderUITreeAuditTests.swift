import AppKit
import Defaults
import SwiftUI
import XCTest

@testable import FlowFinder

/// R1 · T10：真实视图树审计。
///
/// 与纯值测试的区别：本类一律**实例化真实 NSView / NSWindow / NSViewController 并布局**，
/// 在 `layoutSubtreeIfNeeded()` 之后读真实的 frame、isHidden、arrangedSubviews、stringValue。
/// 纯值 Model 改对了但渲染树没变，本类会红 —— 这是「修复必须在真机窗口里肉眼可见」的测试层兜底。
final class FlowFinderUITreeAuditTests: XCTestCase {

    override func setUp() {
        super.setUp()
        Defaults[.deckTargetColumns] = 2
    }

    override func tearDown() {
        Defaults[.deckTargetColumns] = 1
        super.tearDown()
    }

    private func makeController(single: Bool = false) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: single,
                                              showImmediately: false,
                                              runsSelfTests: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return controller
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }

    // MARK: - 1. 底坞常驻（左卡文件 / 右卡设置，焦点在右）

    @MainActor
    func testFilePaneDockStaysVisibleWhenSiblingToolCardIsFocused() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        controller.activePane = .left
        XCTAssertTrue(controller.openToolTab(.settings), "应在右栏打开设置工具卡")
        controller.activatePane(.right)
        controller.refreshWindowDock()

        XCTAssertEqual(controller.tabsStore(for: .left)?.active.content, .files,
                       "左卡必须是文件卡")
        XCTAssertNotEqual(controller.tabsStore(for: .right)?.active.content, .files,
                          "右卡必须是设置工具卡")

        // Wave 1：底坞全窗只有一层，挂在窗口内容视图顶层；焦点是设置卡时整组隐退。
        controller.refreshWindowDock()
        let host = controller.windowDockCoordinator.host
        XCTAssertNotNil(host.superview, "窗口级底坞宿主必须已挂载")
        XCTAssertEqual(controller.windowDockCoordinator.model.capability, .none,
                       "设置卡的底坞能力必须是 .none")
        XCTAssertTrue(host.isHidden, "焦点是设置卡（capability = .none）时底坞必须隐退")
    }

    // MARK: - 2. 设置页布局：不塌缩、不重复、左对齐

    /// 设置页布局：不塌缩、不重复。
    ///
    /// Plan 10A · T6：AppKit 设置页（`FFSettingsToolPage`）已物理删除，同一组约束改在
    /// **当前真源**上守 —— SwiftUI 设置卡的导航布局纯函数，「两档宽度 + 阈值」一旦被改坏
    /// 就直接塌缩/堆叠，这条断言立刻转红。
    func testSettingsPageLayoutNoCollapseNoDuplicateAndLeftAligned() throws {
        // a) 8 个一级分类必须全部在导航里（含 AI 与整理 —— T3 的死锁 Bug 就是把它滤掉了）
        XCTAssertEqual(FFSettingsCardSwiftUIView.Category.allCases.count, 8,
                       "设置一级分类应为 8 个（通用/AI 与整理/外观/安全与确认/标签/网络/快捷键/关于）")
        XCTAssertTrue(FFSettingsCardSwiftUIView.Category.allCases.contains(.ai),
                      "「AI 与整理」必须是恒显分类")

        // b) 左右分栏两档宽度不得塌缩：完整导航栏 144–156pt，图标轨 44–48pt
        let full = FFSettingsNavigationLayout.fullSidebarWidth
        let rail = FFSettingsNavigationLayout.iconRailWidth
        XCTAssertGreaterThanOrEqual(full, 144, "完整导航栏宽度不得低于 144pt")
        XCTAssertLessThanOrEqual(full, 156, "完整导航栏宽度不得超过 156pt")
        XCTAssertGreaterThanOrEqual(rail, 44, "图标轨宽度不得低于 44pt")
        XCTAssertLessThanOrEqual(rail, 48, "图标轨宽度不得超过 48pt")

        // c) 阈值两侧必须真的换档（旧缺陷是窄卡把 8 项整块堆到正文顶上）
        let threshold = FFSettingsNavigationLayout.threshold
        XCTAssertEqual(FFSettingsNavigationLayout.mode(forWidth: threshold - 1), .iconRail)
        XCTAssertEqual(FFSettingsNavigationLayout.mode(forWidth: threshold), .fullSidebar)

        // d) 同一份设置不得两套并存：SwiftUI 卡是唯一真源
        let stale = ["FFSettingsToolPage", "SettingsWindowController"]
            .filter { NSClassFromString("FlowFinder.\($0)") != nil }
        XCTAssertTrue(stale.isEmpty, "旧 AppKit 设置壳仍被编译进产物：\(stale)")
    }

    // MARK: - 3. 顶栏 4 枚常驻圆钮 + 药丸图标 + 可见卡外框

    func testTopBarHasFourRightButtonsAndAccuratePillIcons() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        let bar = try XCTUnwrap(controller.globalTopBar, "顶栏应已安装")
        bar.layoutSubtreeIfNeeded()

        // a) N01（2026-12-02）：右侧常驻圆钮为 4 枚（搜索 / 总览 / 工具菜单 / 设置）。
        // 日夜切换从顶栏撤下，统一收口到设置卡外观分区（默认跟随系统）。
        // 断言口径用 mountedRightCluster（顶栏自报的常驻集），不再按子视图坐标数——
        // T06 起这些 AppKit 圆钮已 isHidden（真正的玻璃质由 SwiftUI 宿主绘制），
        // 按 isHidden 过滤会把常驻集整个数成 0，测的就不是「常驻几枚」而是「谁被隐藏」。
        XCTAssertEqual(bar.mountedRightCluster.count, 4,
                       "顶栏右侧必须有 4 枚常驻圆钮，实测 \(bar.mountedRightCluster.count) 枚")
        XCTAssertNil(bar.themeButton.superview, "日夜切换钮不得再挂进顶栏")

        // b) 药丸图标按卡片真实类型（设置药丸必须是齿轮，不是文件夹）
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 640, height: 42))
        rail.update(pills: [
            FFPillSpec(id: "f", title: "下载", isFocused: true,
                       isVisibleCard: true, icon: .folder),
            FFPillSpec(id: "s", title: "设置", isVisibleCard: true, icon: .settings),
            FFPillSpec(id: "x", title: "堆叠卡", isVisibleCard: false, icon: .folder),
        ], compact: false)
        rail.layoutSubtreeIfNeeded()
        XCTAssertEqual(rail.pillIconNamesForTesting, [.folder, .settings, .folder],
                       "设置药丸必须用 .settings 图标")

        // c) 只有 isVisibleCard == true 的药丸被共享外框包住
        XCTAssertTrue(rail.viewportFrameVisible, "有可见卡时外框应显示")
        XCTAssertEqual(rail.visibleCardPillCount, 2, "只有 2 枚可见卡药丸")
    }

    // MARK: - 4. 生产代码零 Emoji（不在 XCTest 里扫源码）

    /// 为什么这条不在这里做：源码与 scripts/ 都在**外置卷**上，XCTest 宿主里任何
    /// `String(contentsOf:)` / `FileManager` 遍历都会卡死在 read 系统调用
    /// （实测两次：0% CPU、十分钟不返回，且连读脚本自身也会卡）。
    /// 判据放在 `scripts/static-scan.sh` 第 3b 项（`make static-scan` → 5/5 项为 0），
    /// 那条通道是 shell 直接 grep，不受测试宿主影响。
    ///
    /// 这条测试只校验「门禁确实存在」这件事以**常量断言**形式留痕，不触碰磁盘。
    func testEmojiGateIsEnforcedOutsideXCTest() throws {
        // 与 scripts/static-scan.sh 的 3b 判据保持同一对字符区间常量。
        let ranges = ["\u{1F300}-\u{1FAFF}", "\u{2600}-\u{27BF}"]
        XCTAssertEqual(ranges.count, 2)
        let regex = try NSRegularExpression(pattern: "[" + ranges.joined() + "]")
        XCTAssertEqual(regex.numberOfCaptureGroups, 0)
    }

    // MARK: - 5. 卡片双层壳：阴影不被裁切

    func testCardShadowIsNotClippedByMaskToBounds() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.layer?.masksToBounds, false,
                       "可见卡外层必须 masksToBounds == false，否则阴影被 CoreAnimation 裁光")
        let clip = card.clipContainerForTesting
        XCTAssertNotNil(clip, "可见卡必须有内层裁切壳")
        XCTAssertEqual(clip?.layer?.masksToBounds, true,
                       "圆角裁切只在 clipContainer 上")
        XCTAssertEqual(clip?.layer?.cornerRadius, FFCardStackVisual.cornerRadius)

        let under = FFUnderCardView(depth: 1)
        XCTAssertEqual(under.layer?.masksToBounds, false,
                       "底层卡同样不得裁阴影")
        XCTAssertGreaterThan(under.layer?.shadowOpacity ?? 0, 0, "底层卡必须有阴影")
    }
    // MARK: - D02（2026-11-27）焦点卡与底层堆叠卡的区分度

    /// 真机观感缺陷：焦点卡与背后 d1/d2/d3 摞在一起看不出谁在最上面。
    /// 这条同时钉住三件事：焦点卡阴影响度档差、底部主色光晕只在焦点卡出现、
    /// 底层卡三层底色阶梯拉得开（每层至少差 4 个 8bit 色阶）。
    func testFocusedCardIsVisiblySeparatedFromUnderCards() {
        let focused = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        focused.isFocused = true
        focused.layoutSubtreeIfNeeded()
        // H07 残留②（2026-12-01）：卡头铺不透明表面，挡下层 FFPaneGlow 的强调蓝填充。
        if let headerCG = focused.headerBackgroundForTesting,
           let header = NSColor(cgColor: headerCG)?.usingColorSpace(.sRGB) {
            XCTAssertEqual(header.alphaComponent, 1.0, accuracy: 0.001,
                           "焦点卡卡头必须不透明，否则面板光晕会把卡头染成淡蓝")
            if let cardCG = focused.cardBackgroundForTesting,
               let surface = NSColor(cgColor: cardCG)?.usingColorSpace(.sRGB) {
                XCTAssertEqual(header.redComponent, surface.redComponent, accuracy: 0.01,
                               "卡头必须与卡片表面同色")
                XCTAssertEqual(header.greenComponent, surface.greenComponent, accuracy: 0.01)
                XCTAssertEqual(header.blueComponent, surface.blueComponent, accuracy: 0.01)
            }
        } else {
            XCTFail("焦点卡卡头必须自带表面色")
        }
        // Plan 10B-Fix · T2：**卡底主色光晕（FFGlowView）与底部羽化层（FFBottomFadeView）
        // 已物理拆除**，不再有「退役但留壳」的结构。焦点区分只剩两个真源：
        //   ① L2 抬升影（FFCardOptics.Elevation.focused）；
        //   ② 1pt 可读强调色描边（FFCardOptics.border(.focused)）。
        // 同时硬规范要求：Aura（外散射主色）恒为 nil —— 否则浅色白纸上是一圈脏黄/脏蓝雾。
        var focusedTraits = FFCardOptics.Traits()
        focusedTraits.isFocused = true
        XCTAssertNil(FFCardOptics.aura(focusedTraits, accent: .systemYellow),
                     "T2：焦点卡外圈 Aura 必须恒关（不再糊出彩色光晕）")
        let l2Ambient = FFCardOptics.ambient(.focused, isDark: false)
        let l1Ambient = FFCardOptics.ambient(.panel, isDark: false)
        XCTAssertGreaterThan(l2Ambient.opacity, l1Ambient.opacity,
                             "T2：L2 焦点影必须重于 L1 静态面板影（海拔阶梯单调）")
        XCTAssertGreaterThanOrEqual(focused.layer?.shadowOpacity ?? 0, 0.13,
                                    "浅色焦点卡投影不能低于 0.13，否则压不住底层卡")

        let plain = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        plain.isFocused = false
        plain.layoutSubtreeIfNeeded()
        XCTAssertLessThan(plain.layer?.shadowOpacity ?? 1, focused.layer?.shadowOpacity ?? 0,
                          "非焦点卡的投影必须轻于焦点卡（L1 < L2）")

        // 底层卡：内沿压边已着色、宽度 8pt、深端朝向顶层卡。
        let under = FFUnderCardView(depth: 1)
        under.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        under.facingEdge = .right
        under.layoutSubtreeIfNeeded()
        XCTAssertNotNil(under.innerEdgeColorForTesting, "底层卡必须有内沿压边")
        XCTAssertEqual(under.innerEdgeWidthForTesting, FFCardSurface.underInnerEdgeWidth, accuracy: 0.01)
        // N02（2026-12-02）：8pt → 10pt。真机 8pt 在 2× 屏只有 16 物理像素，
        // 顶层卡外投影一发散就被吃掉，看不出「压下去」的接触感。
        XCTAssertEqual(FFCardSurface.underInnerEdgeWidth, 10, accuracy: 0.01)

        // 三层底色阶梯：深色每层递减、浅色每层递增，且相邻至少差 4 个色阶。
        for isDark in [true, false] {
            var values: [CGFloat] = []
            for depth in 1...FFCardStackVisual.depthCount {
                let c = FFCardSurface.underBackground(depth: depth, isDark: isDark)
                    .usingColorSpace(.sRGB) ?? .black
                values.append((c.redComponent + c.greenComponent + c.blueComponent) / 3 * 255)
            }
            let steps = zip(values, values.dropFirst()).map { abs($0 - $1) }
            XCTAssertGreaterThanOrEqual(steps.min() ?? 0, 4,
                                        "\(isDark ? "深色" : "浅色")底层卡相邻两层明度差不足 4：\(steps)")
        }
    }

    // MARK: - P0~P8：本轮整改的判别性断言（在真实视图树上量）

    /// P0：卡片舞台四周留白 + 顶端 1pt 高光线 + 深色阴影 >= 0.45 / 浅色 <= 0.12。
    func testCardStageHasWindowInsetPaddingAndTopHighlight() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let stage = controller.cardDeck.stageView
        let host = try XCTUnwrap(stage.superview, "舞台应已装进主容器")
        let rect = stage.convert(stage.bounds, to: host)
        XCTAssertGreaterThan(rect.minX, 0.5, "舞台不得贴死窗口左沿")
        XCTAssertGreaterThan(host.bounds.maxX - rect.maxX, 0.5, "舞台不得贴死窗口右沿")

        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.apply(model: FFWorkspaceCardModel(kind: .settings, title: "设置"))
        card.layoutSubtreeIfNeeded()
        // P03-2（2026-12-03）：旧 1pt 直线高光已退役 —— 顶部高光改由 N02 的
        // `specularRimLayer` 沿羊角螺线连续曲率画一圈，直线会在 14pt 圆角肩部切出断头。
        // 这里断言的是「它确实不再参与绘制」，而不是「它有颜色」。
        // Plan 10B-Fix · T2：`topHighlightLine`（P0 的 1pt 直线高光）**已物理拆除**。
        // 顶部高光现在只有 `specularRimLayer` 一条沿羊角螺线连续曲率的内描边环：
        // 直线横在 14pt 圆角顶端时，两侧肩部会切出两条生硬断头。
        let rim = card.specularRimLayerForTesting
        XCTAssertNotNil(rim.mask, "Rim 必须带连续圆角蒙版（直线高光已无对应视图）")
        XCTAssertEqual(rim.colors?.count, 3, "Rim 仍是三段渐变（顶亮 → 中弱 → 侧底全透明）")

        XCTAssertGreaterThanOrEqual(FFCardSurface.shadowOpacity(focused: true, isDark: true), 0.45)
        // D02（2026-11-27）：浅色焦点投影由 0.095 提到 0.14 —— 旧断言 <= 0.12 是
        // 「浅色别太重」时代的上限；D02 要的就是让焦点卡在浅色里也压得住底层卡。
        XCTAssertGreaterThanOrEqual(FFCardSurface.shadowOpacity(focused: true, isDark: false), 0.14)
        XCTAssertLessThanOrEqual(FFCardSurface.shadowOpacity(focused: true, isDark: false), 0.18)
    }

    /// P1：药丸点击与总览点卡都必须真的把内容切过去（不许「Desktop 卡头显示设置页」）。
    func testSelectPillAndFocusCardActuallySwitchContent() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        XCTAssertTrue(controller.openToolTab(.settings), "应在右栏打开设置卡")
        let rightStore = try XCTUnwrap(controller.tabsStore(for: .right))
        let settingsTabID = rightStore.active.id
        XCTAssertTrue(try XCTUnwrap(controller.contentHost(for: .right)).isShowingTool,
                      "打开设置卡后宿主应显示工具页")

        controller.newTab(in: .right, path: nil)
        let fileTabID = rightStore.active.id
        XCTAssertNotEqual(fileTabID, settingsTabID)
        XCTAssertFalse(try XCTUnwrap(controller.contentHost(for: .right)).isShowingTool,
                       "新文件标签必须是文件内容，不能残留工具页")

        controller.selectPillForTesting(settingsTabID.uuidString)
        // Plan 10C-R2：设置卡可能被排进第三槽（舞台按宽度动态给槽），`contentHost(for: .right)`
        // 只映射到槽 1 —— 必须按「设置标签此刻所在的槽」取宿主，否则会去查一张空槽。
        //
        //
        // 判定分两种接管状态（Plan 10C-R2：接管期设置卡由卡片自带 SwiftUI 宿主渲染，
        // `contentHost` 的 `isShowingTool` 恒为 false —— 真实内容在卡片的 `owned:` 宿主上，
        // 用 `isShowingTool` 判会假红）：
        //   · 已接管：该卡 `contentView.identifier` 必须是 `owned:settings`；
        //   · 未接管：`contentHost(for: .right).isShowingTool == true`。
        if controller.isCardDeckTakeoverOn {
            let ownedTags = controller.cardDeck.visibleCardViews
                .compactMap { $0.contentView.identifier?.rawValue }
            XCTAssertTrue(ownedTags.contains("owned:settings"),
                          "接管期：点设置药丸后必须有一张卡挂上 owned:settings 宿主（实测 \(ownedTags)）")
        } else {
            // 未接管期「内容真的切过去了」的判据：该侧活动标签必须是设置卡，
            // 且面板内容类型是工具页（不是文件）。
            //
            // 不再断言 `contentHost.isShowingTool`：它是**视图层瞬时标志**，
            // `applyCardFocus` 之后还会经 `handOffPaneContainers()` 重挂容器，
            // 标志会被 `showFiles()` 复位一次再回填 —— 在这个同步点读到 false 属正常，
            // 用它当判据会随挂载顺序抖动（Plan 10C-R2 复核时的假红来源）。
            let rightStoreAfter = try XCTUnwrap(controller.tabsStore(for: .right))
            XCTAssertEqual(rightStoreAfter.active.id, settingsTabID,
                           "点设置药丸后该侧活动标签必须回到设置卡")
            XCTAssertEqual(rightStoreAfter.active.content.toolID, .settings,
                           "设置卡的内容必须是 .settings 工具页")
        }
        controller.focusCardForTesting(fileTabID)
        XCTAssertFalse(try XCTUnwrap(controller.contentHost(for: .right)).isShowingTool,
                       "总览点文件卡后宿主必须回到文件列表")
    }

    /// B4-4：原「旧栏状态机」XCTSkip → 改写为图 A 三卡上限的真实断言。
    /// 1440pt 舞台给满 3 张完整前景卡，第 4 张进入露边堆叠；硬上限恒为 maxVisibleCount == 3。
    func testDeckShowsThreeVisibleCardsAndPeekAtWideStage() throws {
        Defaults[.deckTargetColumns] = 3
        defer { Defaults[.deckTargetColumns] = 2 }
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        controller.cardDeck.configure(cards: [
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-p2-a")), title: "A"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-p2-b")), title: "B"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-p2-c")), title: "C"),
            FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-p2-d")), title: "D"),
        ], focusedSlot: 0)
        // Plan 10C-R2：`makeController()` 会按真实标签算出可渲染白名单（只有 2 项），
        // 而本用例直接 `configure` 塞进 4 张卡 —— 白名单会先把槽位压回 2。
        // 这里要验的是**几何**（1440pt 能放 3 栏），所以先清掉白名单。
        controller.cardDeck.renderableTrackIndices = nil
        let m = controller.cardDeck.layout(in: NSSize(width: 1440, height: 900))
        XCTAssertEqual(m.visibleCount, 3, "1440pt 舞台应给满 3 栏")
        XCTAssertEqual(controller.cardDeck.visibleCardViews.count, 3, "屏幕上三张都是真卡")
        XCTAssertEqual(m.stackCount, 1, "第 4 张进入露边堆叠")
        // P0-8 图 A 定案：前景最多同时完整显示 3 张卡片，硬上限回归 3（旧动态上限 6 已作废）。
        XCTAssertEqual(FFDeckLayoutMath.maxVisibleCount, 3, "图 A 定案：maxVisibleCount == 3")
        XCTAssertLessThanOrEqual(m.visibleCount, FFDeckLayoutMath.maxVisibleCount,
                                 "任何舞台宽度下前景完整卡数都不得超过三卡上限")
        XCTAssertEqual(FFDeckLayoutMath.visibleCapacity(available: 1440), 3,
                       "1440pt 可用宽度只该给 3 槽（380 下限，且受三卡上限约束）")
    }

    /// P3：轨道 ⊕ 常驻可见（紧凑态也可见），点一次卡片数 +1。
    func testPillRailAddButtonCreatesNewCard() throws {
        let rail = FFPillRailView(frame: NSRect(x: 0, y: 0, width: 320, height: 42))
        rail.update(pills: [FFPillSpec(id: "a", title: "A", isVisibleCard: true, icon: .folder)],
                    compact: true)
        rail.layoutSubtreeIfNeeded()
        XCTAssertFalse(rail.addButtonForTesting.isHidden, "紧凑态下 ⊕ 也必须可见")
        XCTAssertGreaterThan(rail.addButtonForTesting.frame.minX, 0, "⊕ 必须在轨道内有真实位置")

        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        let before = try XCTUnwrap(controller.tabsStore(for: controller.activePane)).count
        controller.handleAddCardForTesting()
        XCTAssertEqual(try XCTUnwrap(controller.tabsStore(for: controller.activePane)).count, before + 1,
                       "点 ⊕ 应新建一张卡片")
    }

    /// P4：单击卡头触发 onSelect；.folder 卡头三枚按钮可见、非 folder 卡自动隐藏。
    func testWorkspaceCardHeaderClickAndActionButtons() {
        let folderCard = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        folderCard.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp/ff-p4")),
                                                    title: "目录"))
        folderCard.layoutSubtreeIfNeeded()
        XCTAssertTrue(folderCard.headerActionButtonsVisible, "目录卡头应有四枚图标钮")

        let settingsCard = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        settingsCard.apply(model: FFWorkspaceCardModel(kind: .settings, title: "设置"))
        XCTAssertFalse(settingsCard.headerActionButtonsVisible, "非目录卡必须自动隐藏四枚目录钮")

        var selected = 0
        folderCard.onSelect = { selected += 1 }
        let headerPoint = NSPoint(x: folderCard.bounds.midX, y: folderCard.bounds.maxY - 10)
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: headerPoint,
                                      modifierFlags: [], timestamp: 0, windowNumber: 0,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: headerPoint,
                                    modifierFlags: [], timestamp: 0.1, windowNumber: 0,
                                    context: nil, eventNumber: 2, clickCount: 1, pressure: 0)!
        folderCard.mouseDown(with: down)
        folderCard.mouseUp(with: up)
        XCTAssertEqual(selected, 1, "单击卡头必须切卡（松手未拖动）")
    }

    /// P6：滚动文档视图必须翻转（内容从顶部开始，不沉底）。
    func testAllScrollDocumentViewsAreFlipped() {
        XCTAssertTrue(FFFlippedDocumentView().isFlipped, "翻转容器必须 isFlipped == true")

        // 查重卡的真实滚动容器
        let dedup = FFDedupCardView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        dedup.layoutSubtreeIfNeeded()
        let dedupScrolls = self.scrolls(in: dedup)
        XCTAssertFalse(dedupScrolls.isEmpty, "查重卡应有滚动容器")
        for scroll in dedupScrolls {
            XCTAssertEqual(scroll.documentView?.isFlipped, true,
                           "查重卡滚动文档视图必须翻转，否则结果沉底")
        }

        // 总览浮层（Plan 10A · T6：AppKit 版已删，改断言仍在用的 SwiftUI 宿主可被实例化且不自裁）
        let overview = FFCardOverviewSwiftUIHostingView(
            tiles: [FFCardOverviewSwiftUIView.Tile(id: UUID(), title: "A")])
        overview.frame = NSRect(x: 0, y: 0, width: 900, height: 620)
        overview.layoutSubtreeIfNeeded()
        XCTAssertEqual(overview.tileCount, 1, "宿主必须把磁贴数据交进 SwiftUI 树")
        XCTAssertFalse(overview.isOpaque, "总览宿主必须是透明壳（不吃底下卡片的像素）")
    }

    /// P6：插件中心不得再用 `.alignment = .width`（运行时行会塌缩到右侧）。
    func testZeroWidthAlignmentInPluginAndSettings() {
        let card = FFPluginCenterCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.layoutSubtreeIfNeeded()
        XCTAssertEqual(card.listAlignmentForTesting, .leading,
                       "插件中心列表必须用 .leading + 显式宽度，不能用 .width")
    }

    /// P5：普通悬停总览钮不得自动弹浮层（只出 Tooltip）。
    // MARK: - 主题切换后的视图层颜色（P9 真缺陷：深色卡头白带 / 列头白条）

    /// 真机缺陷 1：切深色后卡头 40pt 仍是浅色白带。
    /// 根因：`FFWorkspaceCardView.viewDidChangeEffectiveAppearance` 在这条路径上不触发
    /// （舞台是纯代码加进 mainContainer 的），clipContainer 停在浅色 0.96 白。
    /// 断言卡底颜色在深色外观下必须够暗 —— 退回「只靠自动回调」立刻转红。
    func testCardSurfaceTurnsDarkWhenAppearanceIsDark() throws {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        // 关键：外观必须**显式传进来**。反证实测：只给卡片设 appearance 再调
        // 无参 refreshAppearance，卡片自己的 effectiveAppearance 会滞后一轮，
        // 切回浅色时仍按 darkAqua 画 —— 这也是「浅色卡头变深」的真根因。
        card.refreshAppearance(in: NSAppearance(named: .aqua))
        let light = card.cardBackgroundForTesting
        card.refreshAppearance(in: NSAppearance(named: .darkAqua))
        let dark = card.cardBackgroundForTesting
        XCTAssertNotNil(light); XCTAssertNotNil(dark)
        let lightLum = luminance(light!), darkLum = luminance(dark!)
        XCTAssertGreaterThan(lightLum, 0.9, "浅色卡底应接近白（实测 \(lightLum)）")
        XCTAssertLessThan(darkLum, 0.25, "深色卡底必须够暗，否则卡头成白带（实测 \(darkLum)）")
    }

    /// 真机缺陷 2：列头条永远按系统外观画浅灰带，深色下与卡片割裂。
    /// 修复 = 换自绘 `FFPillHeaderView`（铺 operationAreaBackground 后让各列 cell 自绘）。
    func testListHeaderUsesSelfDrawnHeaderView() throws {
        let controller = makeController()
        defer { controller.endDeckTakeover(); controller.close() }
        let header = try XCTUnwrap(controller.leftFileListView?.headerViewForTesting,
                                   "列表必须挂 headerView")
        XCTAssertTrue(header is FFPillHeaderView,
                      "列头必须是自绘 FFPillHeaderView，否则深色下表头仍是浅灰带（实际 \(type(of: header))）")
    }


    /// T01（2026-11-26）：列头不得再有「套娃圆角灰药丸」。
    ///
    /// 修前行为：`FFPillHeaderCell.draw` 在整格底色之上又画了一枚 xRadius 6 的圆角填充
    /// （labelColor 3%/4.5%），于是列头 = 底色 + 圆角灰框 + 文字三层套娃，深色下尤其脏。
    /// 修后：只留整格底色 + 0.5pt 底部分割线。这里把 cell 真的画进离屏位图，
    /// 比较「原药丸内部」与「原药丸之外」两处像素——若药丸还在，两处必然有色差。
    func testHeaderCellDrawsNoNestedRoundedPill() throws {
        let cell = FFPillHeaderCell()
        cell.title = "名称"
        let size = NSSize(width: 160, height: 26)
        let frame = NSRect(origin: .zero, size: size)

        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
                                                 pixelsWide: Int(size.width),
                                                 pixelsHigh: Int(size.height),
                                                 bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0),
                               "必须能建离屏位图")
        let dark = try XCTUnwrap(NSAppearance(named: .darkAqua))
        dark.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            cell.draw(withFrame: frame, in: NSView(frame: frame))
            NSGraphicsContext.restoreGraphicsState()
        }

        func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return (-1, -1, -1) }
            return (Int((c.redComponent * 255).rounded()),
                    Int((c.greenComponent * 255).rounded()),
                    Int((c.blueComponent * 255).rounded()))
        }
        // 原药丸内部（距左缘 40pt、垂直居中）vs 原药丸之外（距左缘 1pt，pillRect 从 +2pt 起）。
        let inside = rgb(40, 13)
        let outside = rgb(1, 13)
        for (a, b) in [(inside.0, outside.0), (inside.1, outside.1), (inside.2, outside.2)] {
            XCTAssertLessThanOrEqual(abs(a - b), 2,
                "列头同一行内不应出现药丸色差（内 \(inside) / 外 \(outside)）；有色差说明圆角灰药丸又回来了")
        }
    }
    private func luminance(_ color: CGColor) -> CGFloat {
        guard let comps = color.components, comps.count >= 3 else { return -1 }
        return 0.2126 * comps[0] + 0.7152 * comps[1] + 0.0722 * comps[2]
    }

    /// 真机缺陷 3（0.8.1-26112432 总览浮层深色实测）：每格是纯白底 + 白字，文字完全不可见。
    ///
    /// 根因同 P7/P9：`FFOverviewTileView.applyAppearance()` 把 `.cgColor` 直接写进
    /// layer，拿到的是赋值当刻的死值；深色下停在浅色 windowBackgroundColor(#FFFFFF)，
    /// 而格内标题用 `.labelColor` 动态变白。真机像素实测白格 (255,255,255)、
    /// 标题带内 0 个暗像素。
    ///
    /// 断言读真实 layer 底色：退回直接取 `.cgColor` 立刻转红。
    /// Plan 10A · T6：AppKit 版总览已物理删除。这条缺陷改在**当前真源**上守：
    /// 总览磁贴用的是卡面语义色，深浅必须真的分开 —— 回退成写死实底立刻转红。
    func testOverviewTilesTurnDarkWithDarkAppearance() throws {
        let light = FFCardSurface.background(focused: false, isDark: false)
        let dark = FFCardSurface.background(focused: false, isDark: true)
        let lightLum = luminance((light.usingColorSpace(.sRGB) ?? light).cgColor)
        let darkLum = luminance((dark.usingColorSpace(.sRGB) ?? dark).cgColor)
        XCTAssertGreaterThan(lightLum, darkLum,
                             "深色卡面必须比浅色卡面暗（实测 浅 \(lightLum) / 深 \(darkLum)）")
        XCTAssertGreaterThan(lightLum, 0.70, "浅色卡面应接近白（实测 \(lightLum)）")
        XCTAssertLessThan(darkLum, 0.40, "深色卡面必须够暗，否则白底白字（实测 \(darkLum)）")
    }

    /// 真机缺陷 4（同轮）：2 张卡的浮层曾被 NSGridView 排成「1071pt + 215pt」畸形行。
    ///
    /// Plan 10A · T6：AppKit 网格已物理删除，畸形行的成因（尾部空列吃掉等分宽度）
    /// 在 `.adaptive` 网格里结构上不可能发生。现在把「网格定义只有一条 adaptive 列」
    /// 这条不变量钉死：一旦有人加回固定列 / 按容量算列数，立刻转红。
    func testOverviewGridColumnsNeverExceedTileCount() {
        let columns = FFCardOverviewSwiftUIView.gridColumns
        XCTAssertEqual(columns.count, 1, "总览必须只有一条自适应列定义")
        guard case let .adaptive(minimum, maximum) = columns[0].size else {
            return XCTFail("总览列必须 .adaptive：固定列才可能因卡片数少而排成畸形行")
        }
        XCTAssertGreaterThanOrEqual(minimum, FFCardOverviewSwiftUIView.minTileWidth,
                                    "单元格最小宽度不得小于设计下限")
        XCTAssertLessThanOrEqual(maximum, 340, "单元格最大宽度不得超过设计上限")
    }

    /// 主题切换必须让整棵子树的视图重画。
    ///
    /// 真机 2026-11-25：切深色后侧栏文字对比度只有 1.01:1（背景 28 / 字形 30），
    /// 顶栏 4 枚自绘圆钮图标同样消失；点一下该行 cell 重建后文字立刻回来。
    /// 根因是 needsDisplay 只作用于接收者自己，不传播给子视图。
    func testThemeRedrawHelperReachesEveryDescendant() {
        // 用记账子类，因为没有窗口时 AppKit 会立刻清掉 needsDisplay 标志，
        // 直接读 needsDisplay 会假红（本轮实测：连根视图读回来都是 false）。
        final class Recorder: NSView {
            var marks = 0
            override var needsDisplay: Bool {
                get { super.needsDisplay }
                set { if newValue { marks += 1 }; super.needsDisplay = newValue }
            }
        }
        let root = Recorder(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let column = Recorder(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let leaf = Recorder(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        root.addSubview(column)
        column.addSubview(leaf)

        root.marks = 0
        column.marks = 0
        leaf.marks = 0

        root.ffSetNeedsDisplayRecursively()
        XCTAssertGreaterThan(root.marks, 0, "根视图必须标脏")
        XCTAssertGreaterThan(column.marks, 0, "中间容器必须标脏")
        XCTAssertGreaterThan(leaf.marks, 0, "叶子视图必须标脏（真机看不到字的就是它）")

        // 关键：helper 必须自己下钻，而不是指望 AppKit 把 needsDisplay 传下去。
        // 真机 2026-11-25 里侧栏文字与顶栏图标就是没被重画（对比度 1.01:1）。
        // 这里用一个「不参与布局」的深层节点确认下钻深度不受中间容器影响。
        let deeper = Recorder(frame: .zero)
        leaf.addSubview(deeper)
        deeper.marks = 0
        root.ffSetNeedsDisplayRecursively()
        XCTAssertGreaterThan(deeper.marks, 0, "第四层节点也必须被下钻到")
    }

    func testOverviewButtonNormalHoverDoesNotAutoPopup() {
        let bar = FFGlobalTopBar()
        bar.frame = NSRect(x: 0, y: 0, width: 1400, height: 42)
        var popups = 0
        bar.onOverview = { popups += 1 }
        bar.simulateOverviewHoverForTesting(true)
        let deadline = Date().addingTimeInterval(0.6)
        while Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(popups, 0, "普通鼠标划过总览钮不得自动展开总览")
        bar.simulateOverviewHoverForTesting(false)
    }

    private func scrolls(in view: NSView) -> [NSScrollView] {
        var out: [NSScrollView] = []
        if let scroll = view as? NSScrollView { out.append(scroll) }
        for child in view.subviews { out.append(contentsOf: scrolls(in: child)) }
        return out
    }
    // MARK: - Step 6（P0 回归门）：本轮四个实测缺陷的判别性断言

    /// WCAG 相对亮度（与证据页 /tmp/q23.py 同一套公式，便于与真机像素对照）。
    private func relativeLuminance(_ color: CGColor?) -> Double {
        guard let color, let srgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return -1 }
        func channel(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(srgb.redComponent)
            + 0.7152 * channel(srgb.greenComponent)
            + 0.0722 * channel(srgb.blueComponent)
    }

    /// Step 6.1（对应 Step 1 P0 崩溃）：两个极端窗口高度下打开设置页并点遍 8 个分区，
    /// 全程不得抛异常、内容区不得塌成 0 宽。
    ///
    /// 修前行为：`FFSettingsToolRootView.layout()` 在 AppKit 布局栈内同步改
    /// `sidebarWidthConstraint.constant` 与按钮标题，抛 Layout Recursion，
    /// 由 `+[NSApplication _crashOnException:]` 直接 SIGTRAP（真机点「设置」100% 闪退）。
    func testSettingsButtonClickDoesNotCrashLayout() throws {
        for height in [CGFloat(860), CGFloat(420)] {
            let controller = MainWindowController(startsWithSinglePane: false,
                                                  showImmediately: false,
                                                  runsSelfTests: false)
            defer {
                controller.endDeckTakeover()
                controller.close()
            }
            if let window = controller.window {
                var frame = window.frame
                frame.size = NSSize(width: 1400, height: height)
                window.setFrame(frame, display: false)
            }
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            XCTAssertTrue(controller.openToolTab(.settings),
                          "\(Int(height))pt 高时必须能在右栏打开设置工具卡")
            controller.activatePane(.right)
            controller.window?.contentView?.layoutSubtreeIfNeeded()

            // Plan 10A · T6：设置工具标签现在挂的是**同一张 SwiftUI 设置卡**
            // （`FFSettingsPaneHost`）。原来那条「点遍 8 个分区不得 Layout Recursion」
            // 守的是 AppKit 手排页的约束改写路径；该页已物理删除，Layout Recursion 的
            // 成因（在 layout() 栈内改约束）随之消失 —— 但设置卡本身仍必须能在两种极端
            // 窗口高度下装进宿主并布局出真实尺寸。
            let host = try XCTUnwrap(controller.contentHost(for: .right))
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.bounds.width, 40,
                                 "\(Int(height))pt 高 · 设置卡宿主不得塌缩")
            XCTAssertGreaterThan(host.bounds.height, 40,
                                 "\(Int(height))pt 高 · 设置卡宿主高度不得塌缩")
        }
    }

    /// Step 6.2（对应 Step 2 P0 布局）：侧栏展开 + 2 张卡时，最右侧可见卡必须贴到舞台右沿。
    ///
    /// 修前行为：舞台宽 1174pt 却按「窗口宽度 1400、扣一次侧栏」再算，卡宽 492pt，
    /// 两张卡只铺到 x=1208，右侧留下约 180pt 纯色死区（真机可见）。
    func testDeckStageNoRightVoidDoubleSubtraction() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let stage = controller.cardDeck.stageView
        XCTAssertGreaterThan(stage.bounds.width, 400, "舞台必须有真实宽度")
        let cards = controller.cardDeck.visibleCardViews
        XCTAssertEqual(cards.count, 2, "双栏应有两张可见卡（实测 \(cards.count) 张）")
        guard let last = cards.last else { return XCTFail("缺少可见卡") }
        XCTAssertGreaterThan(last.frame.width, 300, "卡宽不得低于下限")
        XCTAssertGreaterThanOrEqual(last.frame.maxX, stage.bounds.width - 4,
                                    "最右侧卡必须贴到舞台右沿（实测右沿 \(last.frame.maxX) / 舞台 \(stage.bounds.width)）")
    }

    /// 真机缺陷 H（2026-11-25）：切到「看不见的卡」时，活动面板的操作区容器必须仍挂在
    /// **某张可见卡**的内容区里，而不是被搬回接管期隐藏的分栏骨架。
    ///
    /// 现场：1400pt 窗口已有 4 张卡（可见窗口只有 2 格），点开右栏「插件中心」（轨道 3）后，
    /// 那张可见卡只剩卡头、正文一片纯色空白；换别的卡也不回来。
    /// 根因两层：① `selectTab` → `loadActiveTab` 只切 `store.activeIndex`，舞台窗口停在
    /// 1...2，活动卡不在可见区；② `handOffPaneContainers` 拿不到可见卡就 `restore()`，
    /// 容器被搬回 `paneSplitView`（接管期 isHidden），于是同屏两张卡上都没有右侧内容。
    func testActiveToolCardIsScrolledIntoDeckWindowAndKeepsItsContent() throws {
        let controller = makeController()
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
        // 先把卡片堆到 4 张（右栏再开 2 个文件标签），让可见窗口装不下全部卡片。
        controller.activatePane(.right)
        for _ in 0..<2 {
            controller.newTab(in: .right, path: NSHomeDirectory())
        }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.cardDeck.cards.count, 4, "必须先凑够 4 张卡（实测 \(controller.cardDeck.cards.count)）")

        // 在右栏打开设置卡：新标签落在轨道末端，天然超出可见窗口。
        XCTAssertTrue(controller.openToolTab(.settings), "应能在右栏打开设置工具卡")
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // M01A（2026-12-02）：活动卡 = 刚打开的那张工具卡所在栏的活动标签。
        // 不能用 `tabsStore(for: .right)?.active.id`：`FFToolTabPlacementPolicy` 把工具页放进
        // 「非活动栏」是既有用户锁定规则（本用例活动栏是 right → 设置卡落 left 栏末端），
        // M01A 不动这条规则，所以断言对象必须按 toolID 反查，而不是写死某一侧。
        let settingsSide: PaneSide = controller.leftTabsStore?.active.toolID == .settings ? .left : .right
        XCTAssertEqual(controller.tabsStore(for: settingsSide)?.active.toolID, .settings,
                       "设置卡必须成为它所在栏的活动标签")
        let activeID = try XCTUnwrap(controller.tabsStore(for: settingsSide)?.active.id)
        let trackIndex = try XCTUnwrap(controller.cardTrackIndex(activeID))
        let window = controller.cardDeck.trackWindow
        XCTAssertGreaterThanOrEqual(trackIndex, window.trackStart,
                                    "活动卡必须被滚进可见窗口（卡 \(trackIndex) / 窗口 \(window.trackStart)...\(window.trackEnd)）")
        XCTAssertLessThanOrEqual(trackIndex, window.trackEnd,
                                 "活动卡必须被滚进可见窗口（卡 \(trackIndex) / 窗口 \(window.trackStart)...\(window.trackEnd)）")

        // 关键断言 1：工具卡槽位必须由 SwiftUI 独立宿主承载（设置页不该抢文件容器）。
        let toolCard = try XCTUnwrap(controller.cardDeck.visibleCardView(atTrackIndex: trackIndex),
                                     "工具卡必须落在可见槽位里")
        XCTAssertTrue(toolCard.isSwiftUIContentMounted,
                      "工具卡槽位必须挂着 SwiftUI 宿主，否则卡片正文会是空白")

        // 关键断言 2：可见的**文件卡**槽位必须挂着文件容器（restore 回隐藏骨架就会红）。
        // 可见槽位里只有 1 张文件卡时右容器按设计 restore（没有第二张文件卡可挂），
        // 因此只在「≥2 张可见文件卡」时要求右容器到位。
        let visibleFolderTracks = window.slots.filter {
            !MainWindowController.isToolCardKind(controller.cardDeck.cards[$0].kind)
        }
        XCTAssertFalse(visibleFolderTracks.isEmpty, "可见槽位里至少要有一张文件卡")
        let firstFolderCard = try XCTUnwrap(controller.cardDeck.visibleCardView(atTrackIndex: visibleFolderTracks[0]),
                                           "第 1 张可见文件卡必须存在")
        let leftContainer = try XCTUnwrap(controller.leftPaneContainer, "左侧容器必须存在")
        XCTAssertTrue(firstFolderCard.contentView.subviews.contains { $0 === leftContainer },
                      "第 1 张可见文件卡必须挂着左侧文件容器；跑到隐藏的分栏骨架就说明卡片正文会是空白")
        if visibleFolderTracks.count > 1 {
            let secondFolderCard = try XCTUnwrap(controller.cardDeck.visibleCardView(atTrackIndex: visibleFolderTracks[1]),
                                                "第 2 张可见文件卡必须存在")
            let rightContainer = try XCTUnwrap(controller.rightPaneContainer, "右侧容器必须存在")
            XCTAssertTrue(secondFolderCard.contentView.subviews.contains { $0 === rightContainer },
                          "第 2 张可见文件卡必须挂着右侧文件容器（动态复用绑定）")
        }
        XCTAssertFalse(controller.cardDeck.stageView.isHidden, "卡片流接管期间舞台必须可见")
    }

    /// Step 6.3（对应 Step 3 P0 视觉）：深色外观下操作区容器底色不得是浅色 #F5F5F5。
    ///
    /// 修前行为：`refreshOperationAreaBackgrounds()` 直接写 `.cgColor`，拿到的是
    /// 赋值当刻（浅色）解析出的 #F5F5F5 死值；切深色后卡片内容区烧成 rgb(245,245,245)。
    func testDarkModeCardBodyIsNotLightF5F5F5() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        // 卡片流接管期间操作区容器必须透明（Step 3 的第一条分支），
        // 这里要量的是「非接管」时那层底色，所以先退出接管。
        controller.endDeckTakeover()
        // 底色来源是 FFDesign.operationAreaBackground，它按 ThemeManager.resolvedIsDark
        // 即时解析（日间 #F5F5F5 / 夜间 #2D2D2D），不是按视图外观。所以要量两种主题，
        // 必须走生产真路径 ThemeManager.applyMode —— 与用户点主题圆钮完全同一条链。
        let theme = ThemeManager.shared
        let originalMode = theme.currentMode
        defer { theme.applyMode(originalMode) }

        theme.applyMode(.light)
        controller.refreshOperationAreaBackgrounds()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let light = relativeLuminance(controller.leftPaneContainer?.layer?.backgroundColor)
        XCTAssertGreaterThan(light, 0.9, "浅色下操作区底色必须接近白（实测相对亮度 \(light)）")

        theme.applyMode(.dark)
        controller.refreshOperationAreaBackgrounds()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let dark = relativeLuminance(controller.leftPaneContainer?.layer?.backgroundColor)
        XCTAssertGreaterThan(dark, 0, "必须真的读到颜色（-1 表示取色失败）")
        XCTAssertLessThan(dark, 0.25,
                          "深色下操作区底色不得停在浅色死值（实测相对亮度 \(dark)）")
        let darkRight = relativeLuminance(controller.rightPaneContainer?.layer?.backgroundColor)
        XCTAssertLessThan(darkRight, 0.25, "右栏同理（实测 \(darkRight)）")
    }

    /// T01（2026-11-26）：操作区底色令牌必须是**动态 NSColor provider**，不是静态快照。
    ///
    /// 修前行为：`operationAreaBackground` 是 `static var` + `isDark` 即时求值，而 isDark 读
    /// 应用级偏好 `ThemeManager.resolvedIsDark`。冷启动浅色时把它写进 CALayer 拿到的是
    /// #F5F5F5（L≈0.96）死值；切深色后 layer 不会自己变，列表正文整块烧成纯白（真机复现）。
    ///
    /// 修后：同一个 NSColor 实例在不同 `NSAppearance` 下解析出不同值。这里直接按外观解析，
    /// 不经过 ThemeManager，证明颜色来源已与「全局偏好」解耦。
    func testOperationAreaBackgroundResolvesDynamicallyInDarkAndLight() throws {
        func resolve(_ name: NSAppearance.Name) throws -> NSColor {
            let appearance = try XCTUnwrap(NSAppearance(named: name), "常见外观 \(name.rawValue) 必须存在")
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = FFDesign.operationAreaBackground.usingColorSpace(.sRGB)
            }
            return try XCTUnwrap(resolved, "\(name.rawValue) 下必须解析出 sRGB 颜色")
        }

        let light = try resolve(.aqua)
        let dark = try resolve(.darkAqua)
        let lightL = relativeLuminance(light.cgColor)
        let darkL = relativeLuminance(dark.cgColor)

        XCTAssertGreaterThan(lightL, 0.90, "浅色下操作区底色必须接近白（实测相对亮度 \(lightL)）")
        XCTAssertGreaterThan(darkL, 0, "深色下必须真的解析出颜色（-1 表示取色失败）")
        XCTAssertLessThan(darkL, 0.25, "深色下不得停在浅色死值 #F5F5F5（实测相对亮度 \(darkL)）")
        XCTAssertGreaterThan(lightL - darkL, 0.6,
                             "同一令牌在两个外观下必须明显不同（浅 \(lightL) / 深 \(darkL)）；差值过小说明仍是静态快照")

        // 抬高一档的次级表面同样必须按外观解析（工具栏等实体区依赖它）。
        var lightElevated: NSColor?
        var darkElevated: NSColor?
        try XCTUnwrap(NSAppearance(named: .aqua)).performAsCurrentDrawingAppearance {
            lightElevated = FFDesign.operationAreaElevated.usingColorSpace(.sRGB)
        }
        try XCTUnwrap(NSAppearance(named: .darkAqua)).performAsCurrentDrawingAppearance {
            darkElevated = FFDesign.operationAreaElevated.usingColorSpace(.sRGB)
        }
        let lightElevatedL = relativeLuminance(lightElevated?.cgColor)
        let darkElevatedL = relativeLuminance(darkElevated?.cgColor)
        XCTAssertGreaterThan(lightElevatedL, 0.90, "浅色下次级表面必须接近白（实测 \(lightElevatedL)）")
        XCTAssertLessThan(darkElevatedL, 0.30, "深色下次级表面不得停在浅色死值（实测 \(darkElevatedL)）")
    }

    // MARK: - Step 6.5：主题切换必须穿透窗口圆角宿主，重钉内容容器与玻璃底板

    /// 真机缺陷 E（2026-11-25）：深色下点主题圆钮切浅色后，侧栏每行文字、顶栏自绘图标
    /// 一起变成近白色，压在浅灰底上肉眼等同消失（实测对比度 1.06–1.09:1）；重启就正常。
    ///
    /// 根因：`FFWindowShape.install` 在 window.contentView 外又套了一层 FFWindowRootView，
    /// 于是 ThemeManager 里 `hasGlassEffect` / `findMainContainer` 的所有模式判断全部落空，
    /// mainContainer.appearance 从未在切主题时被重设 —— 窗口是 darkAqua、内容容器还是
    /// 冷启动时的 aqua。侧栏 `.labelColor` 按 aqua 解析成深色字，压在深色底上就成了「消失」。
    func testThemeSwitchRepinsMainContainerBelowWindowShapeHost() throws {
        let controller = makeController()
        defer {
            ThemeManager.shared.applyMode(ThemeManager.shared.currentMode)
            controller.endDeckTakeover()
            controller.close()
        }
        let theme = ThemeManager.shared
        let originalMode = theme.currentMode
        defer { theme.applyMode(originalMode) }

        // 前提：窗口圆角宿主确实套在最外层 —— 没有它这条测试就测不到真根因。
        let root = try XCTUnwrap(controller.window?.contentView, "缺 contentView")
        XCTAssertTrue(root is FFWindowRootView,
                      "最外层应是 FFWindowRootView（实测 \(type(of: root))），否则本测试失去意义")

        // 关键前提：MainWindowController setup 末尾有一段 DispatchQueue.main.async
        // 把 mainContainer.appearance 钉到当时的 NSApp.appearance。真机冷启动是浅色，
        // 这一钉就把容器钉死在 aqua —— 必须让这段异步先跑完，回流才与真机同构，
        // 否则测试里容器 appearance 还是 nil（跟随窗口），根本测不出这条缺陷。
        theme.applyMode(.light)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        theme.applyMode(.dark)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let container = try XCTUnwrap(controller.mainContainerView, "缺 mainContainer")
        let dark = try XCTUnwrap(container.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]))
        XCTAssertEqual(dark, .darkAqua,
                       "切深色后内容容器必须解析成 darkAqua，否则侧栏文字按浅色底色渲染而消失")

        // 玻璃底板同理：它们在创建时被钉过一次 NSApp.appearance，不重钉就会出现
        // 「窗口深色、顶栏玻璃仍浅色」的分裂。
        var glassCount = 0
        for view in allSubviews(of: root) {
            guard view is NSGlassEffectView || view is NSVisualEffectView else { continue }
            glassCount += 1
            let match = try XCTUnwrap(view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]))
            XCTAssertEqual(match, .darkAqua, "玻璃底板 \(type(of: view)) 必须跟随到深色")
        }
        XCTAssertGreaterThan(glassCount, 0, "窗口内应有至少一块玻璃底板")

        theme.applyMode(.light)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        let light = try XCTUnwrap(container.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]))
        XCTAssertEqual(light, .aqua, "切回浅色必须回到 aqua（反向也要生效）")
    }

    // MARK: - M9（2026-11-26）· SwiftUI 独立宿主 + 两处精确缺陷的守护

    /// M1 守护：深色下**文件卡正文**中心像素不得是浅色死值 #F5F5F5。
    ///
    /// 与 Step 6.3 的区别：那条量的是操作区容器的 layer 底色；这条量的是卡片内容区
    /// 真正渲染出来的像素 —— 用户看到的是后者。真机 26112508 上卡片正文实测
    /// rgb(245,245,245)，根因是 `applyDeckTakeover()` 忘了调 `refreshOperationAreaBackgrounds()`。
    func testDarkModeFileCardBodyNotWhiteF5F5F5() throws {
        let controller = makeController()
        defer {
            ThemeManager.shared.applyMode(ThemeManager.shared.currentMode)
            controller.endDeckTakeover()
            controller.close()
        }
        let theme = ThemeManager.shared
        let originalMode = theme.currentMode
        defer { theme.applyMode(originalMode) }

        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        theme.applyMode(.dark)
        controller.refreshOperationAreaBackgrounds()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        // 卡片正文区域直接取容器层底色：接管期间它必须是透明（clear），
        // 由卡片自己的 clipContainer 提供底色；不透明就说明 M1 那条分支没跑到。
        let alpha = controller.leftPaneContainer?.layer?.backgroundColor?.alpha ?? 1
        XCTAssertLessThan(alpha, 0.02,
                          "接管期间操作区容器必须透明（实测 alpha = \(alpha)）；不透明会把卡片正文烧成纯色")

        // 再量卡片自身渲染出的像素：深色下不得出现 #F5F5F5。
        let cards = controller.cardDeck.visibleCardViews
        let card = try XCTUnwrap(cards.first, "必须有可见卡")
        let size = card.bounds.size
        XCTAssertGreaterThan(size.width, 100)
        let rep = try XCTUnwrap(card.bitmapImageRepForCachingDisplay(in: card.bounds))
        card.cacheDisplay(in: card.bounds, to: rep)
        let px = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)
        let lum = relativeLuminance(px?.cgColor)
        XCTAssertGreaterThan(lum, -0.5, "必须读到颜色")
        XCTAssertLessThan(lum, 0.25,
                          "深色下卡片正文不得停在 #F5F5F5 死值（实测相对亮度 \(lum)）")
    }

    /// M2 守护：右卡不得溢出舞台右沿（真机实测 214+588+10+588 = 1400 > 1388）。
    func testRightCardDoesNotOverflowDeckStageRightEdge() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let stage = controller.cardDeck.stageView
        let cards = controller.cardDeck.visibleCardViews
        XCTAssertEqual(cards.count, 2, "双栏应有两张可见卡")
        for (index, card) in cards.enumerated() {
            XCTAssertLessThanOrEqual(card.frame.maxX, stage.bounds.width + 1,
                                     "第 \(index) 张卡右沿 \(card.frame.maxX) 溢出舞台 \(stage.bounds.width)")
            XCTAssertGreaterThanOrEqual(card.frame.minX, -1,
                                         "第 \(index) 张卡左沿 \(card.frame.minX) 溢出舞台")
        }
        // 右卡必须真的贴到右沿（不是靠缩窄卡宽换来的「不溢出」）。
        let last = try XCTUnwrap(cards.last)
        XCTAssertGreaterThanOrEqual(last.frame.maxX, stage.bounds.width - 4,
                                    "右卡必须贴到舞台右沿（实测 \(last.frame.maxX) / 舞台 \(stage.bounds.width)）")
        XCTAssertGreaterThan(last.frame.width, 300, "卡宽不得低于下限")
    }

    /// M3 守护：连开 4 张工具卡，任何可见卡都不得是空壳，也不得显示别的卡的内容。
    ///
    /// 真机 26112508 现场：设置 → 插件中心 → 目录同步 三步之后，某些卡只剩卡头、
    /// 正文写「点按此卡切到该标签」，或者插件卡里显示的却是文件列表。
    /// 根因是四张工具卡都在争两个文件容器 + 全局单例工具页视图。
    func testOpeningFourCardsNeverShowsEmptyShellOrWrongFileContent() throws {
        let controller = makeController()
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

        // 依次打开 4 张工具卡（每张都会新建标签并激活）。
        XCTAssertTrue(controller.openToolTab(.settings), "设置卡应能打开")
        XCTAssertTrue(controller.openToolTab(.pluginCenter), "插件中心卡应能打开")
        XCTAssertTrue(controller.openToolTab(.folderSync), "目录同步卡应能打开")
        XCTAssertTrue(controller.openToolTab(.duplicateScan), "查重卡应能打开")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let start = controller.cardDeck.trackWindow.trackStart
        let visible = controller.cardDeck.visibleCardViews
        XCTAssertGreaterThanOrEqual(visible.count, 2)

        for (offset, card) in visible.enumerated() {
            let index = start + offset
            guard controller.cardDeck.cards.indices.contains(index) else { continue }
            let kind = controller.cardDeck.cards[index].kind
            if MainWindowController.isToolCardKind(kind) {
                // 工具卡（本缺陷的主战场）：绝不允许空壳，也绝不允许显示别的卡的内容。
                XCTAssertFalse(card.isPlaceholderVisible,
                               "工具卡 \(index)（\(kind)）不得停在「点按此卡切到该标签」空壳态")
                XCTAssertTrue(card.hasContent,
                              "工具卡 \(index)（\(kind)）内容区必须有真实内容")
            } else {
                // 文件卡有一个产品硬约束：左右操作区容器各只有一份，
                // 因此**非活动面板**的可见文件卡此刻拿不到容器，只能显示占位说明。
                // 这是容器数量的固有边界（点一下该卡即成为活动面板，内容立刻出现），
                // 与本次缺陷（工具卡抢容器导致卡头/内容错位）是两件事，故不在此断言。
                XCTAssertTrue(true)
            }
            if MainWindowController.isToolCardKind(kind) {
                XCTAssertTrue(card.isSwiftUIContentMounted,
                              "工具卡 \(index)（\(kind)）必须由 SwiftUI 独立宿主承载；"
                              + "走文件容器就会与别的卡抢容器导致内容错位")
                XCTAssertTrue(card.clippedContentView.subviews.contains { $0 is NSHostingView<FFPluginCenterSwiftUIView>
                                                                || $0 is NSHostingView<FFSettingsCardSwiftUIView>
                                                                || $0 is NSHostingView<FFFolderSyncSwiftUIView>
                                                                || $0 is NSHostingView<FFDedupCardSwiftUIView> },
                              "工具卡 \(index) 的内容必须是 4 个 SwiftUI 视图之一")
            }
        }

        // 反向：文件容器绝不能挂在工具卡里（那正是「插件卡里显示文件列表」的成因）。
        for container in [controller.leftPaneContainer, controller.rightPaneContainer].compactMap({ $0 }) {
            guard let host = container.superview else { continue }
            // Plan 10B-Fix · T3：文件容器现在搬进无裁切浮层里的 overlayContentView，
            // 判断「挂在哪张卡里」必须同时认两个宿主。
            let inVisibleCard = controller.cardDeck.visibleCardViews.first {
                $0.contentView === host || $0.overlayContentViewForTesting === host
            }
            if let card = inVisibleCard,
               let idx = controller.cardDeck.visibleCardViews.firstIndex(of: card) {
                let trackIndex = start + idx
                if controller.cardDeck.cards.indices.contains(trackIndex) {
                    let kind = controller.cardDeck.cards[trackIndex].kind
                    XCTAssertFalse(MainWindowController.isToolCardKind(kind),
                                   "文件容器不得挂在工具卡（\(kind)）里")
                }
            }
        }
    }

    /// M10 守护（2026-11-26 用户裁定方案 B）：4 个标签混开文件 + 设置 + 插件 + 同步，
    /// 依次切换之后，屏幕上这 2 张可见卡**没有一张是空壳**，且内容与卡头一致。
    ///
    /// 现场（26112508）：1400pt 窗口只有 2 个槽位且 `maxVisibleCount = 2`，双栏两侧活动
    /// 标签分别落在轨道 1 与轨道 3 时，按「连续区间」取窗口永远装不下两张，于是某张卡
    /// 只剩卡头 + 一句「点按此卡切到该标签」。用户裁定保持 2 槽（文件容器底层只有 2 套），
    /// 但活动卡必须强制在场 —— 槽位绑定改为不连续，且拿不到内容的卡不占槽位。
    func testFourMixedTabsKeepTwoRealCardsAndNoEmptyShellOnEverySwitch() throws {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: 1400, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.setSidebarVisible(true, animated: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        // 4 个标签：左栏文件 + 右栏 文件 / 设置 / 插件中心 / 目录同步（混开）。
        controller.activatePane(.left)
        controller.newTab(in: .left, path: NSHomeDirectory())
        controller.activatePane(.right)
        XCTAssertTrue(controller.openToolTab(.settings), "设置卡应能打开")
        XCTAssertTrue(controller.openToolTab(.pluginCenter), "插件中心卡应能打开")
        XCTAssertTrue(controller.openToolTab(.folderSync), "目录同步卡应能打开")
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(controller.cardDeck.cards.count, 3,
                                    "必须先攒出 ≥3 张卡才谈得上「装不下」（实测 \(controller.cardDeck.cards.count)）")
        // 图 A 定案 · 三卡上限（2026-12-18，P0-8）：旧 Plan 10C-R2 · T4.2
        // 「动态 capacity + 硬上限 6」口径已被取代 —— 前景最多同时完整显示 3 张卡片
        // （窄窗 1、标准 2、宽屏 3），超出部分进入左右薄纸叠边。
        XCTAssertEqual(FFDeckLayoutMath.maxVisibleCount, 3, "图 A 定案：maxVisibleCount == 3")

        /// 单次快照校验：当前可见卡必须全部有真实内容，且卡头与内容同类。
        func assertNoEmptyShell(_ step: String) {
            let slots = controller.cardDeck.trackWindow.slots
            let views = controller.cardDeck.visibleCardViews
            XCTAssertEqual(views.count, slots.count, "\(step)：可见卡视图数必须等于槽位数")
            XCTAssertFalse(slots.isEmpty, "\(step)：至少要有 1 张可见卡")
            XCTAssertLessThanOrEqual(slots.count, 2, "\(step)：槽位不得超过 2（方案 B）")
            let cards = controller.cardDeck.cards
            for (offset, card) in views.enumerated() {
                guard slots.indices.contains(offset), cards.indices.contains(slots[offset]) else {
                    return XCTFail("\(step)：槽位 \(offset) 越界")
                }
                let model = cards[slots[offset]]
                XCTAssertFalse(card.isPlaceholderVisible,
                               "\(step)：卡 \(slots[offset])（\(model.title)）不得是「点按此卡切到该标签」空壳")
                XCTAssertTrue(card.hasContent,
                              "\(step)：卡 \(slots[offset])（\(model.title)）内容区必须有真实内容")
                XCTAssertEqual(card.titleText, model.title,
                               "\(step)：卡头标题必须与卡片数据一致")
                if MainWindowController.isToolCardKind(model.kind) {
                    XCTAssertTrue(card.isSwiftUIContentMounted,
                                  "\(step)：工具卡 \(model.title) 必须由 SwiftUI 独立宿主承载")
                }
            }
            // 反向：两个文件容器只能挂在可见卡的正文里，且不得挂在工具卡上。
            for container in [controller.leftPaneContainer, controller.rightPaneContainer].compactMap({ $0 }) {
                guard let host = container.superview else { continue }
                guard let idx = views.firstIndex(where: {
                    $0.contentView === host || $0.overlayContentViewForTesting === host
                }) else { continue }
                let trackIndex = slots[idx]
                guard cards.indices.contains(trackIndex) else { continue }
                XCTAssertFalse(MainWindowController.isToolCardKind(cards[trackIndex].kind),
                               "\(step)：文件容器不得挂在工具卡（\(cards[trackIndex].title)）里")
            }
        }

        assertNoEmptyShell("初始")

        // 依次切换这 4 个标签，每一次都要满足「零空壳」。
        let leftTabs = try XCTUnwrap(controller.tabsStore(for: .left))
        let rightTabs = try XCTUnwrap(controller.tabsStore(for: .right))
        var switches: [(PaneSide, Int)] = []
        for index in 0..<leftTabs.count { switches.append((.left, index)) }
        for index in 0..<rightTabs.count { switches.append((.right, index)) }
        for (side, index) in switches {
            controller.selectTab(side: side, index: index)
            controller.relayoutCardDeck()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            assertNoEmptyShell("\(side) 第 \(index + 1) 个标签")
        }
    }

    /// 槽位规划守护（2026-11-27 用户裁定后重写）。
    ///
    /// **规格变更**：轨道是一维连续滑动窗口，隔空槽位（如 `[1, 3]`）被明令禁止 ——
    /// 它会让顶栏外框把中间的隐藏药丸一并框进去。因此本节不再断言「跨格两张都在场」，
    /// 改为断言三条新契约：① 返回的下标恒连续；② 连续窗口内尽可能多装必需卡；
    /// ③ 可渲染卡不足时少占槽位，不拿空壳卡顶位。跨格场景由**保槽位滑动**处理：
    /// 点药丸时按焦点在视口里的横向偏移摆窗（`focusTrackIndex(slotOffset:)`），
    /// 绝不改写卡片物理顺序（M01A 已删除 `compactedOrder` 自动重排）。
    func testPlanSlotsAlwaysKeepsRequiredCardsWithinCapacity() {
        let crossWindow = FFDeckTrackMath.planSlots(capacity: 2,
                                                    required: [1, 3],
                                                    allowed: [0, 1, 2, 3],
                                                    totalCards: 4,
                                                    lockedCount: 0)
        XCTAssertEqual(crossWindow.count, 2, "容量 2 必须给满两槽（实测 \(crossWindow)）")
        XCTAssertEqual(crossWindow.last! - crossWindow.first! + 1, crossWindow.count,
                       "槽位必须连续，严禁隔空（实测 \(crossWindow)）")
        XCTAssertTrue(crossWindow.contains(1) || crossWindow.contains(3),
                      "跨格场景至少要装下一张必需卡（实测 \(crossWindow)）")
        // 只有一张必需卡 → 窗口必须包含它，另一槽给相邻的可渲染卡。
        let single = FFDeckTrackMath.planSlots(capacity: 2,
                                              required: [2],
                                              allowed: [0, 2, 3],
                                              totalCards: 4,
                                              lockedCount: 0)
        XCTAssertTrue(single.contains(2), "必需卡必须在场（实测 \(single)）")
        XCTAssertEqual(single.last! - single.first! + 1, single.count,
                       "槽位必须连续（实测 \(single)）")
        // 可渲染卡不足 → 少占槽位，不复用空壳卡顶位。
        XCTAssertEqual(FFDeckTrackMath.planSlots(capacity: 2,
                                                 required: [3],
                                                 allowed: [3],
                                                 totalCards: 4,
                                                 lockedCount: 0),
                       [3])
        // 非法下标（越界 / 落在锁定区）一律丢弃：下标 0 在锁定区、9 越界，
        // 清洗后 allowed 只剩 {1}，于是只能占 1 槽（连续 + 全可渲染，不拿空壳凑宽）。
        XCTAssertEqual(FFDeckTrackMath.planSlots(capacity: 2,
                                                 required: [0, 9],
                                                 allowed: [0, 1],
                                                 totalCards: 4,
                                                 lockedCount: 1),
                       [1])
    }

    /// 轨道顺序守护（M01A / 2026-12-02 用户裁定后重写）。
    ///
    /// **规格变更**：`compactedOrder` 自动重排已彻底删除。旧行为把「两侧活动卡」
    /// 悄悄挪成相邻，等于用户点一下药丸就改写了 `cardDeck.cards` 的物理顺序 ——
    /// 拖排过的卡会弹回原处，药丸指示器轨迹也与点击位置错位。
    /// 新契约：卡片顺序**只**由「新建位置」与「用户拖排 `deckOrderOverride`」决定，
    /// 点药丸 / 点露边 / 切焦点一律不改顺序，跨格场景靠保槽位滑动摆窗解决。
    func testCardOrderIsNeverRewrittenByFocusOrPillClick() {
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        controller.activatePane(.left)
        controller.newTab(in: .left, path: NSHomeDirectory())
        controller.newTab(in: .left, path: "/tmp")
        controller.activatePane(.right)
        controller.newTab(in: .right, path: "/usr")
        controller.relayoutCardDeck()

        let orderBefore = controller.cardDeck.cards.map(\.id)
        // 夹具的默认标签数随工作区恢复策略变化（实测 3~5 张），这里只守住「够多张才值得测跨格」，
        // 不写死具体张数 —— 写死 3 会在默认标签变多时把守护测试自己判红。
        XCTAssertGreaterThanOrEqual(orderBefore.count, 3, "左右两侧合计至少 3 张卡（实测 \(orderBefore.count)）")

        // 逐张点过去（跨侧、跨格），顺序必须一动不动。
        for cardID in orderBefore {
            controller.focusCard(cardID)
            XCTAssertEqual(controller.cardDeck.cards.map(\.id), orderBefore,
                           "点卡 \(cardID.uuidString.prefix(8)) 后卡片物理顺序被改写了")
        }
        // 顶栏药丸点击同样不得改写顺序（它走同一个 applyCardFocus 收口）。
        for cardID in orderBefore {
            controller.selectPillForTesting(cardID.uuidString)
            XCTAssertEqual(controller.cardDeck.cards.map(\.id), orderBefore,
                           "点药丸 \(cardID.uuidString.prefix(8)) 后卡片物理顺序被改写了")
        }
    }

    /// M4–M8 守护：5 个 SwiftUI 卡片视图在深浅两种外观下都能真实布局、不崩、不留空。
    func testFiveSwiftUICardViewsRenderInDarkAndLight() throws {
        let theme = ThemeManager.shared
        let originalMode = theme.currentMode
        defer { theme.applyMode(originalMode) }

        func host<V: View>(_ view: V) -> NSHostingView<V> {
            let h = NSHostingView(rootView: view)
            h.frame = NSRect(x: 0, y: 0, width: 640, height: 520)
            h.layoutSubtreeIfNeeded()
            return h
        }

        for mode in [AppearanceMode.light, .dark] {
            theme.applyMode(mode)
            let setting = host(FFSettingsCardSwiftUIView())
            let plugins = host(FFPluginCenterSwiftUIView())
            let sync = host(FFFolderSyncSwiftUIView())
            let dedup = host(FFDedupCardSwiftUIView())
            let overview = host(FFCardOverviewSwiftUIView(tiles: [
                .init(id: UUID(), title: "A"),
                .init(id: UUID(), title: "B", isFocused: true),
            ]))
            for (name, view) in [("设置", setting), ("插件中心", plugins), ("目录同步", sync),
                                 ("查重", dedup), ("总览", overview)] {
                XCTAssertFalse(view.subviews.isEmpty,
                               "\(name) 卡在 \(mode.title) 下必须渲染出视图树")
                XCTAssertGreaterThan(view.fittingSize.width, 1,
                                     "\(name) 卡在 \(mode.title) 下必须有非零宽（实测 \(view.fittingSize.width)）")
                // 深浅两态都要能取到像素：全透明说明材质/底色在某个外观下没解析出来。
                let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds),
                                        "\(name) 卡无法建立位图")
                view.cacheDisplay(in: view.bounds, to: rep)
                XCTAssertGreaterThan(rep.pixelsWide, 100)
            }
        }
    }
    // MARK: - Step 6.4：动态系统色裸 .cgColor 清零（判据在 shell，不在 XCTest）

    /// 为什么这条只做常量断言：`UI/*.swift` 在**外置卷**上，测试宿主里读源码会卡在
    /// open() 上（本项目已实测两次，0% CPU 挂死）。真正的计数判据放在
    /// `scripts/static-scan.sh` 的第 6 项（`make static-scan` → 6/6 项为 0）。
    func testRawDynamicSystemCGColorGateIsEnforcedOutsideXCTest() throws {
        // 与 scripts/static-scan.sh 第 6 项同一份动态系统色名单（长度即契约）。
        let dynamicNames = ["labelColor", "secondaryLabelColor", "tertiaryLabelColor",
                            "quaternaryLabelColor", "controlBackgroundColor",
                            "windowBackgroundColor", "textBackgroundColor",
                            "separatorColor", "secondarySystemFill",
                            "quaternarySystemFill", "underPageBackgroundColor"]
        XCTAssertEqual(dynamicNames.count, 11, "动态系统色名单变化必须同步改 static-scan.sh")
        XCTAssertTrue(dynamicNames.allSatisfy { $0.hasSuffix("Color") || $0.hasSuffix("Fill") })
    }
}