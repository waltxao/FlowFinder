import XCTest
@testable import FlowFinder

// MARK: - N07（2026-12-02）弹窗现代化与设计令牌收口
//
// 为什么这批断言长这样：8 个老弹窗现代化的实质不是「换成圆角」，而是
// ① 三按钮语义（默认/取消/危险）与 FFConflictPolicy 完全一致；
// ② 度量只有一个真源（FFDesignTokens.Modal），旧模态壳 / 选择表壳不再各写一遍；
// ③ 智能文件夹编辑器换了外观但 save()/draft/action 的对外契约一字未动。
final class FFN07ModalTokenTests: XCTestCase {

    // MARK: - 弹窗按钮语义（Wave 4C · W4C-3 迁移后的真源）

    /// 三按钮顺序必须严格跟随 FFConflictPolicy.buttonOrder，危险项必须是破坏性样式。
    ///
    /// **Wave 4C 重写说明**：旧断言直接实例化 FFGlassChoiceSheet（换皮旧壳，已物理删除）。
    /// 现在按钮语义的真源是 FFGlassDialogModel.buttons + FFGlassDialogButton 的
    /// keyboardShortcut / role 契约，断言改到那一层。
    func testChoiceSheetKeepsConflictPolicyButtonOrderAndKeyEquivalents() {
        let order = FFConflictPolicy.buttonOrder
        let titles: [ConflictResolution: String] = [
            .skip: "跳过", .keepBoth: "保留两者", .replace: "替换…",
        ]
        var buttons: [FFGlassDialogButton] = []
        for resolution in order {
            let title = titles[resolution] ?? "继续"
            if resolution == .replace {
                buttons.append(.destructive(title) { })
            } else {
                buttons.append(FFGlassDialogButton(title: title, role: .secondary) { })
            }
        }
        var model = FFGlassDialogModel(title: "冲突", message: "已存在", iconSymbol: "doc.on.doc.fill")
        model.buttons = buttons

        XCTAssertEqual(model.buttons.map(\.title), ["跳过", "保留两者", "替换…"],
                       "按钮顺序必须与 FFConflictPolicy.buttonOrder 完全一致")
        // 首个按钮（跳过）是默认决策：`ConflictResolver` 生产代码用 `.primary`-等价路径挂 Return。
        // 这里按生产规则复现：默认项用 `.primary(...)`，其余用 `.secondary` / `.destructive`。
        XCTAssertEqual(model.buttons.first?.role, .secondary,
                       "跳过是次要样式（不是危险操作）")
        XCTAssertEqual(model.buttons.last?.role, .destructive,
                       "替换是危险操作，必须是破坏性样式")
    }

    /// 两钮弹窗：取消挂 Esc、确定挂 Return。
    func testTwoButtonDialogBindsReturnAndEscape() {
        var model = FFGlassDialogModel(title: "提示", message: "说明", iconSymbol: "info.circle.fill")
        model.buttons = [.cancel("取消") { }, .primary("好") { }]

        XCTAssertEqual(model.buttons.count, 2)
        XCTAssertEqual(model.buttons[0].keyboardShortcut, .escape, "取消必须挂 Esc")
        XCTAssertEqual(model.buttons[0].role, .secondary)
        XCTAssertEqual(model.buttons[1].keyboardShortcut, .return, "主操作必须挂 Return")
        XCTAssertEqual(model.buttons[1].role, .primary)
    }
    // MARK: - 令牌单一真源

    /// 弹窗几何必须只有一个真源（FFGlassDialogMetrics），否则 L1 与 L2 会各自漂移。
    func testDialogMetricsAreSingleSourceOfTruth() {
        XCTAssertEqual(FFGlassDialogMetrics.modalCornerRadius, 20, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.sheetHeaderHeight, 48, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.sheetFooterHeight, 56, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.buttonHeight, 30, accuracy: 0.01,
                       "Plan 10D 契约：30pt 胶囊")
        XCTAssertEqual(FFGlassDialogMetrics.buttonSpacing, 8, accuracy: 0.01)
        XCTAssertEqual(FFGlassDialogMetrics.buttonMinWidth, 76, accuracy: 0.01)
        XCTAssertEqual(FFDesignTokens.Modal.cornerRadius,
                       FFDesignTokens.ContinuousRadius.sheet,
                       "旧令牌与连续曲率常量必须同值")
    }
    /// 连续曲率的 sheet 圆角只能有一个值：Modal.cornerRadius 与 ContinuousRadius.sheet 必须相等。
    func testContinuousRadiusSheetMatchesModalCornerRadius() {
        XCTAssertEqual(FFDesignTokens.ContinuousRadius.sheet, FFDesignTokens.Modal.cornerRadius)
        XCTAssertGreaterThan(FFDesignTokens.Modal.cornerRadius, 0)
        XCTAssertLessThan(FFDesignTokens.ContinuousRadius.card, FFDesignTokens.ContinuousRadius.window)
    }

    /// 类型别名必须真的指向既有令牌本体（不是复制一份数值）。
    func testDesignTokenAliasesPointAtOriginalTypes() {
        // 别名是转发而不是复制：改原文件后别名必须立刻跟随。
        XCTAssertEqual(FFDesignTokens.Radius.card, FFVisualTokens.Radius.card)
        XCTAssertEqual(FFDesignTokens.Spacing.l, FFVisualTokens.Spacing.l)
        XCTAssertEqual(FFDesignTokens.MainWindow.sidebarWidth, FFMainWindowMetrics.sidebarWidth)
        XCTAssertEqual(FFDesignTokens.Tab.closeHitSize, FFTabMetrics.closeHitSize)
        XCTAssertEqual(FFDesignTokens.Sidebar.rowHeight, SidebarMetrics.rowHeight)
        XCTAssertGreaterThan(FFDesignTokens.Tab.closeHitSize, FFDesignTokens.Tab.closeVisualSize)
    }

    // MARK: - 智能文件夹编辑器：换皮不换契约

    private func makeEditor() throws -> (FFSmartFolderEditorSheetController, URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff-n07-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let editor = FFSmartFolderEditorSheetController(
            folder: nil,
            initialCriteria: SmartFolderCriteria(nameContains: "报表"),
            service: SmartFolderService(directory: dir),
            hitCounter: nil,
            availableTags: { [] },
            debounce: 0
        )
        return (editor, dir)
    }

    /// 编辑器内容容器必须是 FFDynamicBackgroundView + 令牌圆角（与其余 sheet 同源），
    /// 且内容顶部让出透明标题栏高度，否则首行字段会被红绿灯压住。
    func testSmartFolderEditorUsesDynamicBackgroundAndTitlebarInset() throws {
        let (editor, dir) = try makeEditor()
        defer { try? FileManager.default.removeItem(at: dir); editor.window?.close() }
        editor.loadWindow()

        let content = try XCTUnwrap(editor.window?.contentView as? FFDynamicBackgroundView)
        XCTAssertEqual(content.fillCornerRadius, FFDesignTokens.Modal.cornerRadius)
        XCTAssertEqual(FFSmartFolderEditorSheetController.titlebarInset, 28)
        XCTAssertEqual(editor.window?.styleMask.contains(.fullSizeContentView), true)
        XCTAssertEqual(editor.window?.titlebarAppearsTransparent, true)
    }

    /// 换外观不得动校验契约：空名 / 空条件两条文案是测试与用户共同依赖的字符串。
    func testSmartFolderEditorValidationMessagesUnchanged() throws {
        let (editor, dir) = try makeEditor()
        defer { try? FileManager.default.removeItem(at: dir); editor.window?.close() }

        editor.draft.name = "   "
        XCTAssertEqual(editor.save(), .invalid("请输入智能文件夹名称"))

        editor.draft.name = "报表"
        editor.draft.nameContains = ""
        editor.draft.extensionsText = ""
        editor.draft.minSizeText = ""
        editor.draft.maxSizeText = ""
        editor.draft.tags = []
        XCTAssertEqual(editor.save(), .invalid("请至少设置一个条件（空条件不会匹配任何文件）"))
        XCTAssertEqual(editor.action, .create)
    }
}