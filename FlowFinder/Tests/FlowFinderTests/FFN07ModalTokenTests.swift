import XCTest
@testable import FlowFinder

// MARK: - N07（2026-12-02）弹窗现代化与设计令牌收口
//
// 为什么这批断言长这样：8 个老弹窗现代化的实质不是「换成圆角」，而是
// ① 三按钮语义（默认/取消/危险）与 FFConflictPolicy 完全一致；
// ② 度量只有一个真源（FFDesignTokens.Modal），FFModalSheet / FFChoiceSheet 不再各写一遍；
// ③ 智能文件夹编辑器换了外观但 save()/draft/action 的对外契约一字未动。
final class FFN07ModalTokenTests: XCTestCase {

    // MARK: - FFChoiceSheet 按钮语义

    /// 冲突框的三按钮顺序必须严格跟随 FFConflictPolicy.buttonOrder，
    /// 且默认键在首个（跳过）、取消键在同为默认决策的那一个上。
    func testChoiceSheetKeepsConflictPolicyButtonOrderAndKeyEquivalents() {
        let order = FFConflictPolicy.buttonOrder
        let actions = order.enumerated().map { index, resolution in
            FFChoiceSheetAction(
                title: "T\(index)",
                style: resolution == .replace ? .destructive : .plain,
                response: [.alertFirstButtonReturn, .alertSecondButtonReturn, .alertThirdButtonReturn][index],
                isDefault: index == 0,
                isCancel: resolution == FFConflictPolicy.defaultDecision
            )
        }
        let sheet = FFChoiceSheet(title: "冲突", message: "已存在", actions: actions)
        defer { sheet.close() }

        XCTAssertEqual(sheet.buttonTitlesForTesting, ["T0", "T1", "T2"])
        XCTAssertEqual(sheet.defaultKeyIndexForTesting, 0, "回车必须落在首个按钮（跳过）")
        // 跳过既是默认也是取消：回车挂在按钮上，Esc 交给窗口级 cancelOperation。
        // 若两个键都挂同一个按钮，后写的 Esc 会覆盖回车，用户按回车毫无反应。
        XCTAssertNil(sheet.cancelKeyIndexForTesting, "默认决策与取消决策重合时按钮上不挂 Esc")
        XCTAssertEqual(sheet.cancelResponseForTesting, .alertFirstButtonReturn)
    }

    /// 未显式指定 isCancel 时，Esc 兜底到最后一个按钮；未指定 isDefault 时回车兜底到下标 0。
    func testChoiceSheetFallsBackToLastButtonForEscapeWhenUnspecified() {
        let sheet = FFChoiceSheet(title: "提示", message: "说明", actions: [
            FFChoiceSheetAction(title: "好", style: .default, response: .alertFirstButtonReturn),
            FFChoiceSheetAction(title: "取消", style: .plain, response: .alertSecondButtonReturn),
        ])
        defer { sheet.close() }

        XCTAssertEqual(sheet.defaultKeyIndexForTesting, 0)
        XCTAssertEqual(sheet.cancelKeyIndexForTesting, 1)
        XCTAssertEqual(sheet.cancelResponseForTesting, .alertSecondButtonReturn)
    }

    // MARK: - 令牌单一真源

    /// FFChoiceSheet 的度量必须全部转发 FFDesignTokens.Modal，
    /// 否则两个 sheet 的 header/footer/圆角会各自漂移（这正是收口前的实际状态）。
    func testChoiceSheetMetricsForwardToDesignTokens() {
        XCTAssertEqual(FFChoiceSheet.defaultWidth, FFDesignTokens.Modal.width)
        XCTAssertEqual(FFChoiceSheet.headerHeight, FFDesignTokens.Modal.headerHeight)
        XCTAssertEqual(FFChoiceSheet.footerHeight, FFDesignTokens.Modal.footerHeight)
        XCTAssertEqual(FFChoiceSheet.bodyVerticalPadding, FFDesignTokens.Modal.bodyVerticalPadding)
        XCTAssertEqual(FFChoiceSheet.horizontalPadding, FFDesignTokens.Modal.horizontalPadding)
        XCTAssertEqual(FFChoiceSheet.buttonHeight, FFDesignTokens.Modal.buttonHeight)
        XCTAssertEqual(FFChoiceSheet.buttonSpacing, FFDesignTokens.Modal.buttonSpacing)
        XCTAssertEqual(FFChoiceSheet.minButtonWidth, FFDesignTokens.Modal.minButtonWidth)
        XCTAssertEqual(FFChoiceSheet.cornerRadius, FFDesignTokens.Modal.cornerRadius)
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