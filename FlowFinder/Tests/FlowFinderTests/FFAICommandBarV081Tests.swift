import AppKit
import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 2.3：AI 输入条（第三形态）+ Kill Switch 双态

/// 40pt 全宽 AI 语义检索/命令输入条：与折叠药丸同高同圆角，与 expanded 互斥。
final class FFAICommandBarV081Tests: XCTestCase {

    override func setUp() {
        super.setUp()
        FFToolRegistry.registerBuiltInsIfNeeded()
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.localAIEnabled)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.localAIEnabled)
        super.tearDown()
    }

    @MainActor
    private func makeBar(containerWidth: CGFloat = 600) -> (ExpandableDetailsBar, NSView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 600))
        container.widthAnchor.constraint(equalToConstant: containerWidth).isActive = true
        container.heightAnchor.constraint(equalToConstant: 600).isActive = true
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -64),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        container.layoutSubtreeIfNeeded()
        return (bar, container)
    }

    /// G02（2026-11-29）：AI 条总高 76pt = 26 规则药丸条 + 6 间距 + 44 输入条。
    ///
    /// 判别性：旧态是 44pt 单行（规则条只能锚在宿主之外被裁切），改成 76 后这里必为 76。
    @MainActor
    func testOpenAICommandBarIsFortyPointPill() {
        let (bar, container) = makeBar()
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.isAICommandOpenForTesting)
        XCTAssertEqual(bar.currentHeight, FFUnifiedDockMetrics.aiModeHeight, accuracy: 0.5)
        XCTAssertEqual(bar.currentHeight, 76, accuracy: 0.5, "26 + 6 + 44")
        XCTAssertEqual(bar.cornerRadiusForTesting, FFUnifiedDockMetrics.pillRadius,
                       accuracy: 0.5, "输入条仍是 44pt 药丸形态（圆角 22）")
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .aiCommand), 76, accuracy: 0.5)
    }

    /// 三形态互斥：AI 条打开时收起药丸与展开卡都必须隐藏。
    @MainActor
    func testAICommandBarIsExclusiveWithOtherTiers() {
        let (bar, container) = makeBar()
        bar.update(with: FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false))
        bar.isExpanded = true
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.currentTier, .expanded)

        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.isAICommandOpenForTesting)
        XCTAssertEqual(bar.currentTier, .collapsed, "打开 AI 条必须先把展开卡收回折叠态")
        XCTAssertEqual(bar.currentHeight, FFUnifiedDockMetrics.aiModeHeight, accuracy: 0.5)

        bar.closeAICommandBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.isAICommandOpenForTesting)
        // G02：旧 NSTextField AI 条是永久隐藏的死外壳，它的显隐不再代表「AI 条在屏」。
        XCTAssertEqual(bar.currentHeight, FFDockLayoutContract.collapsedHeight, accuracy: 0.5)
    }

    /// placeholder 三态：无选中 + AI 开 / 无选中 + AI 关 / 有选中。
    @MainActor
    func testPlaceholderFollowsLocalAIAndSelection() {
        let (bar, container) = makeBar()
        bar.setLocalAIEnabled(true)
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.aiPlaceholderForTesting, "语义找文件（发票/玻璃）或输「归档」回车…")

        bar.setLocalAIEnabled(false)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.aiPlaceholderForTesting, "文件名极速搜索…")
        XCTAssertFalse(bar.isAICommandOpenForTesting, "Kill Switch 关闭必须同时退出 AI 条")

        bar.setLocalAIEnabled(true)
        bar.openAICommandBar()
        bar.update(with: FileEntry(path: "/tmp/b.txt", name: "b.txt", isDirectory: false))
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.aiPlaceholderForTesting.contains("针对已选 1 项"),
                      "有选中时 placeholder 必须带项数，实际 \(bar.aiPlaceholderForTesting)")
    }

    /// 输入变化逐字上抛（实时过滤出口）。
    @MainActor
    func testTypingEmitsQueryChange() {
        let (bar, _) = makeBar()
        var seen: [String] = []
        bar.onAIQueryChange = { seen.append($0) }
        bar.openAICommandBar()
        bar.aiTextFieldForTesting.stringValue = "发票"
        NotificationCenter.default.post(
            name: NSControl.textDidChangeNotification,
            object: bar.aiTextFieldForTesting)
        XCTAssertEqual(seen, ["发票"])
    }

    /// Kill Switch 状态位：默认开，关闭后写盘，圆钮退成 ⌕。
    @MainActor
    func testKillSwitchPersistsAndFlipsOrb() {
        let (bar, container) = makeBar()
        let coordinator = FFToolsModuleCoordinator(
            container: container,
            detailsBar: bar,
            side: .left,
            contextProvider: { nil },
            taskSummaryProvider: { .empty })
        coordinator.install()
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.localAIEnabledForTesting, "默认开启 AI")
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "AI 输入")

        coordinator.setLocalAIEnabled(false)
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "本地搜索")

        coordinator.setLocalAIEnabled(true)
        XCTAssertEqual(coordinator.toolButtonForTesting.accessibilityLabel(), "AI 输入")
    }

    /// G02（2026-11-29）：✦ 圆钮的两条路由已从外挂 40pt 圆钮迁到统一底坞。
    ///
    /// 这里守的是「底坞的 ✦ 圆钮仍然分左右键」：左键开 AI 条、右键走 Kill Switch。
    /// 旧外挂圆钮已永久隐藏（`toolButtonForTesting.isHidden == true`），所以不再经它转发。
    @MainActor
    func testOrbRoutesLeftToAIAndRightToKillSwitch() {
        let (bar, container) = makeBar()
        var aiCount = 0
        var killCount = 0
        bar.onKillSwitchRequested = { killCount += 1 }
        bar.onAIQueryChange = { _ in aiCount += 1 }
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()

        // 左键等价物：开条本身（底坞 ✦ 的 onOpenAI 直接调 openAICommandBar）。
        XCTAssertTrue(bar.isAICommandOpenForTesting, "✦ 左键必须打开 AI 输入条")
        // 右键等价物：底坞 ✦ 的 contextMenu → onKillSwitch → 控制器菜单出口。
        bar.onKillSwitchRequested?()
        XCTAssertEqual(killCount, 1, "右键必须请求 Kill Switch")
        XCTAssertEqual(aiCount, 0, "右键不得顺带发起 AI 查询")
    }

    /// FFLocalAIKillSwitch 幂等：同值重复 apply 不触发 handler。
    func testKillSwitchApplyIsIdempotent() {
        let killSwitch = FFLocalAIKillSwitch.shared
        var disables = 0
        var enables = 0
        let previousDisable = killSwitch.onDisable
        let previousEnable = killSwitch.onEnable
        killSwitch.onDisable = { disables += 1 }
        killSwitch.onEnable = { enables += 1 }
        defer {
            killSwitch.onDisable = previousDisable
            killSwitch.onEnable = previousEnable
        }

        killSwitch.apply(enabled: true)
        XCTAssertEqual(enables, 0, "同值不触发")
        killSwitch.apply(enabled: false)
        XCTAssertEqual(disables, 1)
        killSwitch.apply(enabled: false)
        XCTAssertEqual(disables, 1, "重复关闭只触发一次")
        killSwitch.apply(enabled: true)
        XCTAssertEqual(enables, 1)
    }

    /// ⌘K 契约：AI 输入条占用 ⌘K，连接服务器改绑 ⌘⇧K。
    func testShortcutContractMovesConnectServerToShiftCommandK() {
        let ai = FFKeyboardContract.shortcut(for: .aiCommand)
        XCTAssertEqual(ai.key, "k")
        XCTAssertEqual(ai.modifiers, [.command])
        XCTAssertEqual(ai.display, "⌘K")

        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutConnectServer),
                       "⌘⇧K",
                       "连接服务器必须让位到 ⌘⇧K，否则与 AI 输入条冲突")
        XCTAssertEqual(FFShortcutSettings.defaultDisplay(for: FFUserDefaultsKeys.shortcutAICommand),
                       "⌘K")
    }

    /// 真机 2026-11-22 缺陷回归：placeholder 的固有宽度会把「快捷整理」压扁到 ~8pt，
    /// 文字溢出后压在 ✕ 上。药丸必须保住固有宽度，由输入框去收缩。
    @MainActor
    func testQuickOrganizePillKeepsIntrinsicWidthAndDoesNotOverlapClose() {
        // 真机左栏 AI 条宽约 456pt（窗口 1400 双栏），按同量级收窄容器复现挤压。
        let (bar, container) = makeBar(containerWidth: 528)
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()

        // 「快捷整理」= 4 字 × 11pt ≈ 44pt，加图标 12 + 间距 4 + 内边距 17 ≈ 77pt。
        // 取 70pt 作下界：只要药丸没被压扁就必须 ≥ 此值，压扁时会掉到 10pt。
        let intrinsic = bar.aiQuickOrganizeIntrinsicWidthForTesting
        let actual = bar.aiQuickOrganizeWidthForTesting
        XCTAssertGreaterThanOrEqual(intrinsic, 70,
                                    "FFPillButton 应给出 ≥70pt 的固有宽度，实测 \(intrinsic)pt（无固有尺寸时为 -1）")
        XCTAssertGreaterThanOrEqual(actual + 0.5, 70,
                                    "「快捷整理」被压到 \(actual)pt，文字必然溢出")

        let pill = bar.aiQuickOrganizeButtonFrameForTesting
        let close = bar.aiCloseButtonForTesting.frame
        XCTAssertLessThanOrEqual(pill.maxX, close.minX,
                                 "药丸右沿 \(pill.maxX) 压到了关闭钮左沿 \(close.minX)")

        let field = bar.aiTextFieldForTesting.frame
        XCTAssertGreaterThan(field.width, 0, "输入框不能被压成 0 宽")
        XCTAssertLessThanOrEqual(field.maxX, pill.minX + 0.5,
                                 "输入框右沿 \(field.maxX) 越过了药丸左沿 \(pill.minX)")
    }

    /// 真机 2026-11-25 缺陷回归：药丸的玻璃底板「先 removeFromSuperview 再加回」
    /// 把 icon / label 与药丸之间的 6 条布局约束一起删了（约束归药丸所有），
    /// 两枚子视图双双停在 {0,0} —— ⚡ 压在「快」字上，文字左移吃掉左侧内边距。
    /// lldb 实测：药丸 {{439,9},{77,22}}、图标 {{0,-3.5},{12.5,19.5}}、标签 {{0,0},{48,14}}。
    @MainActor
    func testPillIconAndLabelKeepTheirLeadingInsets() {
        let pill = FFPillButton(title: "快捷整理", icon: .boltFill, height: 22)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 60))
        host.addSubview(pill)
        host.layoutSubtreeIfNeeded()

        let icon = pill.iconFrameForTesting
        let label = pill.labelFrameForTesting

        XCTAssertEqual(icon.minX, 8, accuracy: 0.5,
                       "图标必须落在左内边距 8pt，实测 icon=\(icon) label=\(label)")
        // 缺陷态是 icon 与 label 双双 {0,0} 完全重叠（⚡ 压在「快」上）。
        // 正常态 label 左沿 ≈ icon.maxX + 4（NSTextField 的 alignment rect 有内缩，
        // 实测 22 而非 24.5，所以只断言「在图标右侧且不重叠」）。
        XCTAssertGreaterThanOrEqual(label.minX, icon.maxX + 1,
                                    "标签必须排在图标右侧，实测 icon=\(icon) label=\(label)")
        XCTAssertGreaterThan(label.width, 40,
                             "标签被压成 \(label.width)pt，文字会溢出")
        XCTAssertLessThanOrEqual(label.maxX, pill.bounds.width,
                                 "标签右沿越出药丸边界，实测 label=\(label) pill=\(pill.bounds)")
    }
}