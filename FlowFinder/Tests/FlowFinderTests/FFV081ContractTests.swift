import AppKit
import QuartzCore
import XCTest

@testable import FlowFinder

/// v0.8.1 Task 0.2「纯值契约与图标符号补齐」的验收测试（执行计划 :475）。
/// 断言面：单/双/三栏、300pt 窄卡、拖回替换、40/168pt 双避让、全量 FFIconName 非空。
final class FFV081ContractTests: XCTestCase {

    // MARK: - 无限卡片流数学模型（FFDeckLayoutMath）

    func testThresholdsAreFrozen() {
        XCTAssertEqual(FFDeckLayoutMath.minWindowWidth, 540)
        XCTAssertEqual(FFDeckLayoutMath.sidebarAutoCollapseWidth, 680)
        XCTAssertEqual(FFDeckLayoutMath.pillCompactWindowWidth, 860)
        XCTAssertEqual(FFDeckLayoutMath.narrowListCardWidth, 520)
        // Plan 10C-R2 · T2：窄卡下限 300 → 380（三列元信息与卡头按钮不再互相挤爆）。
        XCTAssertEqual(FFDeckLayoutMath.minCardWidth, 380)
        XCTAssertEqual(FFDeckLayoutMath.handleWidth, 10)
    }

    func testStackPeekWidth() {
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(0), 0)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(1), 12)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(2), 18)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(3), 24)
        XCTAssertEqual(FFDeckLayoutMath.stackPeekWidth(9), 24)
    }

    /// 单栏 / 双栏 / 三栏：窗宽 540 / 820 / 1160 / 1480pt 逐档断言栏数与卡宽下限。
    ///
    /// Plan 10C-R2 · T2：卡宽硬下限 300 → **380**；三栏门槛另按**卡头中档下限 450** 推导 → **1370**
    /// （= 3×450 + 2×10 柄）。用 380 推会制造 388pt 窄卡，卡头落进窄档、四钮被折叠。因此：
    ///   1160pt 窗宽 → 可用 1160 < 1370 → **2 栏**（每卡 575，卡头仍在中档）；
    ///   1480pt 窗宽 → 可用 1480 ≥ 1370 → 3 栏；
    ///   540 / 820 两档不受影响（1 栏 / 2 栏）。
    func testColumnCountByWindowWidth() {
        // 三栏门槛 1370（可用宽）：1160 只够 2 栏（每卡 575，仍在卡头中档）；1480 → 3 栏。
        //
        // Wave 3 · W3-2.3 口径变更：`preferredCardW` 从「被 `_ =` 忽略」变成「真正参与
        // 栏数推导」。本用例原来传 620 却期望「按 380 下限均分」的结果 —— 那个组合在
        // 新语义下自相矛盾（620 > 575，1160 根本放不下两栏）。现在显式传 0（自动等分），
        // 断言的仍是「按硬下限 380 + 三栏门槛 1370 推导」这条原有契约。
        let cases: [(CGFloat, Int)] = [(540, 1), (820, 2), (1160, 2), (1480, 3)]
        for (width, expected) in cases {
            let m = FFDeckLayoutMath.compute(windowWidth: width,
                                            sidebarVisible: false,
                                            preferredCardW: 0,
                                            totalCards: 5)
            XCTAssertEqual(m.visibleCount, expected, "窗宽 \(width) 栏数不符")
            XCTAssertGreaterThanOrEqual(m.cardWidth, FFDeckLayoutMath.minCardWidth,
                                        "窗宽 \(width) 卡宽跌破 300pt")
        }
    }

    /// 图 A 定案 · 三卡上限（2026-12-18，P0-8）：取代旧 Plan 10C-R2 · T4.2
    /// 「解除写死 3 栏、动态解栏、硬上限 6」口径。
    /// 4000pt 无侧栏 → visibleCapacity 原解为 (4000+10)/390 = 10，现统一钳到
    /// maxVisibleCount == 3（前景最多同时完整显示 3 张卡片）。
    func testColumnCountScalesBeyondThree() {
        let m = FFDeckLayoutMath.compute(windowWidth: 4000, sidebarVisible: false,
                                         preferredCardW: 300, totalCards: 9)
        XCTAssertEqual(m.visibleCount, FFDeckLayoutMath.maxVisibleCount,
                       "4000pt 舞台封顶到 maxVisibleCount（图 A 三卡上限）")
        XCTAssertEqual(m.visibleCount, 3, "图 A 三卡上限：4000pt 舞台也不得超过 3 张完整前景卡")
        XCTAssertEqual(FFDeckLayoutMath.maxVisibleCount, 3, "图 A 定案：maxVisibleCount == 3")
        // 三栏门槛按「卡头中档下限 450」推导（不是卡宽硬下限 380）：3×450 + 2×10 = 1370。
        // 用 380 会制造 388pt 的窄卡（卡头落进窄档、四钮被折叠）。
        XCTAssertEqual(FFDeckLayoutMath.threeColumnMinAvailableWidth, 1370, accuracy: 0.01,
                       "3×450 + 2×10 = 1370")
    }

    /// 常规窗宽仍不该被误判成多栏：1400pt 无侧栏 → 3 栏（visibleCapacity(1400)=3）。
    func testRegularWindowStaysAtThreeColumns() {
        let m = FFDeckLayoutMath.compute(windowWidth: 1400, sidebarVisible: false,
                                         preferredCardW: 0, totalCards: 8)
        XCTAssertEqual(m.visibleCount, 3)
        XCTAssertEqual(m.cardWidth, (1400 - 2 * FFDeckLayoutMath.handleWidth) / 3, accuracy: 0.5)
    }

    /// 单栏时 lockedCount 强制为 0（计划 :41）。
    func testSingleColumnForcesZeroLocked() {
        let m = FFDeckLayoutMath.compute(windowWidth: 540, sidebarVisible: false,
                                         preferredCardW: 620, totalCards: 4, userPinnedCount: 2)
        XCTAssertEqual(m.visibleCount, 1)
        XCTAssertEqual(m.lockedCount, 0)
    }

    /// 手动加锁上限为 visibleCount - 1。
    ///
    /// Plan 10C-R2 · T2：1160 这个宽度在 380 下限下**已变成 3 栏**（3×380 + 2×10 恰好 1160），
    /// 因此「2 栏 + 1 锁」的夹具改用 1000pt（`visibleCapacity(1000)` = 2）。
    func testLockedCountClamped() {
        let m = FFDeckLayoutMath.compute(windowWidth: 1000, sidebarVisible: false,
                                         preferredCardW: 360, totalCards: 6, userPinnedCount: 9)
        XCTAssertEqual(m.visibleCount, 2)
        XCTAssertEqual(m.lockedCount, 1)
    }

    /// 侧栏可见时可用宽度减少，栏数不会因此膨胀。
    func testSidebarReducesAvailableWidth() {
        let withSidebar = FFDeckLayoutMath.compute(windowWidth: 820, sidebarVisible: true,
                                                   preferredCardW: 620, totalCards: 5)
        XCTAssertGreaterThanOrEqual(withSidebar.cardWidth, FFDeckLayoutMath.minCardWidth)
        XCTAssertLessThanOrEqual(withSidebar.visibleCount, 2)
    }

    /// 拖回替换：替换 cards[lockedCount]，原卡插入 cards[visibleCount]。
    ///
    /// 夹具宽度同上：1160 在 380 下限下已是 3 栏，改用 1000pt 保持「2 栏」前提。
    func testRedockReplacesFirstUnlockedSlot() {
        var cards = ["A", "B", "C", "D", "E"]
        let metrics = FFDeckLayoutMath.compute(windowWidth: 1000, sidebarVisible: false,
                                               preferredCardW: 360, totalCards: 5)
        XCTAssertEqual(metrics.visibleCount, 2)
        let slot = FFDeckLayoutMath.redock(incoming: "X", into: &cards, metrics: metrics)
        XCTAssertEqual(slot, metrics.lockedCount)
        XCTAssertEqual(cards[0], "X")
        XCTAssertEqual(cards[2], "A")
        XCTAssertEqual(cards.count, 6)
    }

    /// 卡片数不足可见数时直接追加。
    func testRedockAppendsWhenNotEnoughCards() {
        var cards = ["A"]
        let metrics = FFDeckLayoutMath.compute(windowWidth: 1160, sidebarVisible: false,
                                               preferredCardW: 360, totalCards: 1)
        let slot = FFDeckLayoutMath.redock(incoming: "X", into: &cards, metrics: metrics)
        XCTAssertEqual(slot, 1)
        XCTAssertEqual(cards, ["A", "X"])
    }

    // MARK: - 底坞两档契约（FFDockTierContract）

    func testDockConstants() {
        XCTAssertEqual(FFDockLayoutContract.outerInset, 8)
        XCTAssertEqual(FFDockLayoutContract.collapsedHeight, 44)
        // E01（2026-11-27 用户裁定 A）：168 → 245，严格对齐底坞设计稿。
        XCTAssertEqual(FFDockLayoutContract.expandedHeight, 245)
        XCTAssertEqual(FFDockLayoutContract.terminalDrawerHeight, 136)
        XCTAssertEqual(FFDockLayoutContract.circleEdge, 40)
        // 2026-11-27 B 方案（用户裁定）：药丸与 40pt 圆钮贴齐，间隙归零。
        XCTAssertEqual(FFDockLayoutContract.circleGap, 0)
        XCTAssertEqual(FFDockLayoutContract.collapsedMinWidth, 160)
    }

    /// G02（2026-11-29）：折叠/展开两态统一 max(minWidth, w - 16)。
    /// ✦ 圆钮进底坞槽位后，右侧不再留 40pt 透底缝；折叠态下限仍是 160。
    func testCollapsedPillWidth() {
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 300, isExpanded: false), 284)
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 100, isExpanded: false), 160)
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 800, isExpanded: false), 784)
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 800, isExpanded: false),
                       FFDockLayoutContract.preferredWidthR3(containerWidth: 800, isExpanded: true),
                       "两态同一公式：左右各 8")
    }

    /// 展开态 max(0, w-16)。
    func testExpandedCardWidth() {
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 800, isExpanded: true), 784)
        XCTAssertEqual(FFDockLayoutContract.preferredWidthR3(containerWidth: 8, isExpanded: true), 0)
    }

    /// 双避让 56 / 257 / 192 / 393pt（需求 M-07；2026-11-27 底坞 44pt + 展开卡 245pt）。
    ///
    /// H03（2026-12-01）：浮空量 8 → 12（底坞本体距卡片底 12pt 才浮得起来、投影才不被裁），
    /// 所以四条避让值全部 +4。断言不再写裸数字的公式部分，改成「高度 + 浮空量」
    /// 直接调契约常量 —— 下次再调浮空量只需要改 FFDockTierContract 一处。
    func testBottomOverlayInsets() {
        // 浮空量 = outerInset(8) + dockFloatingGap(4) = 12：底坞本体距卡片底 12pt。
        let gap = FFDockLayoutContract.dockFloatingGap
        let breath = FFDockLayoutContract.bottomBreathGap
        let float = FFDockLayoutContract.outerInset + gap + breath
        XCTAssertEqual(gap, 4)
        XCTAssertEqual(breath, 12)
        XCTAssertEqual(float, 24, "底边距 + 浮空 + 12pt 呼吸间距")
        // 收起态几何值 44 + 12 + 12 = 68，高于焦点档下限 64。
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .collapsedPill),
                       max(FFDockLayoutContract.focusedMinBottomInset,
                           FFDockLayoutContract.collapsedHeight + float))
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .expandedCard),
                       FFDockLayoutContract.expandedHeight + float)
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .collapsedPill, terminalOpen: true),
                       FFDockLayoutContract.collapsedHeight + float + FFDockLayoutContract.terminalDrawerHeight)
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .expandedCard, terminalOpen: true),
                       FFDockLayoutContract.expandedHeight + float + FFDockLayoutContract.terminalDrawerHeight)
        // G02（2026-11-29）：AI 条 = 26 规则药丸条 + 6 间距 + 44 输入条 = 76，避让 76 + 12 = 88。
        // 旧 44pt 单行把 5 枚药丸挤出宿主 bounds（被裁切且点不到），是态 5 的直接根因。
        XCTAssertEqual(FFDockLayoutContract.aiCommandBarHeight, 76)
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .aiCommandBar), 76 + float)
    }

    /// 终端抽屉展开时底坞上移至 148pt，关闭为 12pt（H03：浮空量 8 → 12）。
    func testDockBottomOffset() {
        XCTAssertEqual(FFDockLayoutContract.dockBottomOffset(terminalOpen: false),
                       FFDockLayoutContract.outerInset + FFDockLayoutContract.dockFloatingGap)
        XCTAssertEqual(FFDockLayoutContract.dockBottomOffset(terminalOpen: false), 12)
        XCTAssertEqual(FFDockLayoutContract.dockBottomOffset(terminalOpen: true),
                       FFDockLayoutContract.terminalDrawerHeight + FFDockLayoutContract.outerInset
                       + FFDockLayoutContract.dockFloatingGap)
        XCTAssertEqual(FFDockLayoutContract.dockBottomOffset(terminalOpen: true), 148)
    }

    // MARK: - 动效令牌（FFMotionTokens）

    func testSpringSpecsAreFrozen() {
        XCTAssertEqual(FFMotionTokens.liftSpec, FFSpringSpec(response: 0.22, dampingFraction: 0.82))
        XCTAssertEqual(FFMotionTokens.tearOffSpec, FFSpringSpec(response: 0.28, dampingFraction: 0.86))
        XCTAssertEqual(FFMotionTokens.redockSpec, FFSpringSpec(response: 0.26, dampingFraction: 0.88))
        XCTAssertEqual(FFMotionTokens.dockMorphSpec, FFSpringSpec(response: 0.24, dampingFraction: 0.86))
    }

    func testThresholdsAndDelays() {
        XCTAssertEqual(FFMotionTokens.dragLiftThresholdPt, 8)
        XCTAssertEqual(FFMotionTokens.tearOffThresholdPt, 36)
        XCTAssertEqual(FFMotionTokens.redockInsetPt, 20)
        XCTAssertEqual(FFMotionTokens.springLoadedExposeDelayMs, 350)
        // N00（2026-12-02）：悬停提示延迟统一抬到 350ms（与 NSInitialToolTipDelay 注册值同源）。
        XCTAssertEqual(FFMotionTokens.tooltipHoverDelayMs, 350)
        XCTAssertEqual(FFMotionTokens.dockHeightMorphDuration, 0.26, accuracy: 0.0001)
    }

    func testStackScalesAreFrozen() {
        XCTAssertEqual(FFMotionTokens.stackUnderScaleY, [0.968, 0.936, 0.904])
        XCTAssertEqual(FFMotionTokens.stackPeekWidthsPt, [0, 12, 18, 24])
    }

    /// caSpring 必须与 FFSpringSpec 同源：mass=1、stiffness=ω²、damping=2ζω。
    func testCaSpringMatchesSpec() {
        let spec = FFSpringSpec(response: 0.24, dampingFraction: 0.86)
        let anim = FFMotionTokens.caSpring(spec, keyPath: "position.y")
        let omega = (2.0 * Double.pi) / 0.24
        XCTAssertEqual(anim.keyPath, "position.y")
        XCTAssertEqual(anim.mass, 1.0, accuracy: 0.0001)
        XCTAssertEqual(Double(anim.stiffness), omega * omega, accuracy: 0.5)
        XCTAssertEqual(Double(anim.damping), 2.0 * 0.86 * omega, accuracy: 0.5)
        XCTAssertEqual(anim.duration, anim.settlingDuration, accuracy: 0.0001)
    }

    // MARK: - 卡片模型（FFWorkspaceCardKind）

    func testSingletonKindsDedupe() {
        let settings = FFWorkspaceCardKind.settings
        XCTAssertTrue(settings.sameSingleton(as: .settings))
        XCTAssertTrue(FFWorkspaceCardKind.pluginCenter.sameSingleton(as: .pluginCenter))

        let folderA = FFWorkspaceCardKind.folder(url: URL(fileURLWithPath: "/tmp/a"))
        let folderA2 = FFWorkspaceCardKind.folder(url: URL(fileURLWithPath: "/tmp/a"))
        let folderB = FFWorkspaceCardKind.folder(url: URL(fileURLWithPath: "/tmp/b"))
        XCTAssertTrue(folderA.sameSingleton(as: folderA2))
        XCTAssertFalse(folderA.sameSingleton(as: folderB))
        XCTAssertFalse(settings.sameSingleton(as: folderA))
    }

    func testDedupWorkbenchScopeDistinguishes() {
        let a = FFWorkspaceCardKind.dedupWorkbench(scopeURL: URL(fileURLWithPath: "/tmp/a"))
        let b = FFWorkspaceCardKind.dedupWorkbench(scopeURL: URL(fileURLWithPath: "/tmp/b"))
        XCTAssertTrue(a.sameSingleton(as: .dedupWorkbench(scopeURL: URL(fileURLWithPath: "/tmp/a"))))
        XCTAssertFalse(a.sameSingleton(as: b))
    }

    // MARK: - 右键菜单护栏（FFContextMenuContract）

    func testContextMenuGuardrails() {
        XCTAssertEqual(FFContextMenuGuardrails.showInfoKeyEquivalent, "")
        XCTAssertFalse(FFContextMenuGuardrails.allowsUndoRedoInFirstPosition)
        XCTAssertEqual(FFContextMenuGuardrails.openInNewCardTitle, "在新卡片中打开")
        XCTAssertFalse(FFContextMenuGuardrails.canBatchRename(urls: [URL(fileURLWithPath: "/tmp/a.txt")]))
        XCTAssertTrue(FFContextMenuGuardrails.canBatchRename(urls: [
            URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")
        ]))
        XCTAssertFalse(FFContextMenuGuardrails.canBatchRename(urls: [
            URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/dir", isDirectory: true)
        ]))
    }

    /// 7 个命中场景一个不少（C-01 … C-07）。
    func testHitTestContextHasSevenScenarios() {
        XCTAssertEqual(FFHitTestContext.scenarioCount, 7)
    }

    // MARK: - 图标体系（FFIcon / FFIconResolver）

    /// Task 0.2 必补的 9 个 SF Symbol 必须全部进映射表且在本机真实存在。
    func testNineNewSymbolsAreMappedAndExist() {
        let expected: [(FFIconName, String)] = [
            (.lockFill, "lock.fill"),
            // Plan 10C-R3 · A4：语义名 `puzzlepieceExtension` 不变（全仓 8 处引用靠它寻址），
            // 底层 SF 名统一换成叠层图标（稿 A 定稿）。
            (.puzzlepieceExtension, "square.3.layers.3d"),
            (.trayAndArrowDown, "tray.and.arrow.down"),
            (.curlybraces, "curlybraces"),
            (.boltFill, "bolt.fill"),
            (.pencilAndListClipboard, "pencil.and.list.clipboard"),
            (.plusRectangleOnRectangle, "plus.rectangle.on.rectangle"),
            (.arrowRightToLine, "arrow.right.to.line"),
            (.eject, "eject"),
        ]
        for (name, symbol) in expected {
            XCTAssertEqual(FFIconResolver.symbol(for: name), symbol, "\(name.rawValue) 映射不符")
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
                            "本机缺少 SF Symbol: \(symbol)")
        }
    }

    /// 全量 FFIconName 非空、且全部已在 FFIconResolver.symbols 登记。
    func testEveryIconNameIsMappedAndNonEmpty() {
        XCTAssertTrue(FFIconResolver.unmappedNames.isEmpty,
                      "未登记映射: \(FFIconResolver.unmappedNames.map(\.rawValue))")
        for name in FFIconName.allCases {
            XCTAssertFalse(name.rawValue.isEmpty)
            XCTAssertFalse(FFIconResolver.symbol(for: name).isEmpty)
        }
    }

    /// 本机 SF Symbols 自检必须为零缺失。
    func testNoMissingSymbolsOnThisMachine() {
        XCTAssertEqual(FFIcon.missingSymbols(), [])
    }
}
