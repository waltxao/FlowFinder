import AppKit
import XCTest
@testable import FlowFinder

// MARK: - v0.8.1 Task 3.2：7 场景动态右键菜单

/// 覆盖四件事：① 7 场景骨架逐项断言；② 四条硬护栏在全部场景成立；
/// ③ 「在卡片中预览与编辑」只对单个文本文件出现；④ 旧文案「在新标签页中打开」彻底消失。
final class FFContextMenuScenesV081Tests: XCTestCase {

    private var allContexts: [FFHitTestContext] {
        [
            .paneSelection(urls: [URL(fileURLWithPath: "/tmp/a.txt")], hasOppositePane: true),
            .paneEmptyCanvas(folderURL: URL(fileURLWithPath: "/tmp")),
            .breadcrumbBar(folderURL: URL(fileURLWithPath: "/tmp")),
            .topbarCardPill(cardIndex: 0),
            .sidebarFavorite(itemIndex: 0, total: 3, isBroken: false),
            .sidebarSpecial(.volume(name: "Macintosh HD")),
            .sidebarSpecial(.tag(name: "工作")),
            .sidebarSpecial(.smartFolder(name: "近七天")),
            .dropStack(itemCount: 2),
        ]
    }

    private func titles(_ context: FFHitTestContext) -> [String] {
        FFDynamicContextMenuBuilder.items(for: context).filter { $0.role != .separator }.map(\.title)
    }

    // MARK: - 1. 场景数与护栏

    func testSevenScenariosExist() {
        XCTAssertEqual(FFHitTestContext.scenarioCount, 7)
        let ids = Set(allContexts.map(\.scenarioID))
        XCTAssertEqual(ids.count, 7, "7 个稳定标识一个不少：\(ids.sorted())")
    }

    func testNoScenarioViolatesGuardrails() {
        let violations = FFDynamicContextMenuBuilder.allGuardrailViolations()
        XCTAssertTrue(violations.isEmpty, "护栏违规：\(violations)")
    }

    /// 撤销/重做永不进任何右键菜单（第一条命令项不得是它们）。
    func testUndoRedoNeverAppearInContextMenus() {
        for context in allContexts {
            let list = titles(context)
            XCTAssertFalse(list.contains("撤销"), "\(context.scenarioID) 不得出现「撤销」")
            XCTAssertFalse(list.contains("重做"), "\(context.scenarioID) 不得出现「重做」")
        }
    }

    /// 「显示简介」一律无快捷键（⌘I 永久归底坞详情抽屉）。
    func testShowInfoHasNoKeyEquivalent() {
        for context in allContexts {
            for item in FFDynamicContextMenuBuilder.items(for: context)
            where item.title == FFDynamicContextMenuBuilder.Titles.showInfo {
                XCTAssertEqual(item.keyEquivalent, "", "\(context.scenarioID) 显示简介不得绑快捷键")
            }
        }
    }

    /// 旧文案「在新标签页中打开」必须彻底消失（v0.8.1 统一为「在新卡片中打开」）。
    func testLegacyTabTitleIsGone() {
        let legacy = FFContextMenuGuardrails.legacyOpenInNewTabTitle
        for context in allContexts {
            XCTAssertFalse(titles(context).contains(legacy), "\(context.scenarioID) 仍用旧文案")
        }
    }

    // MARK: - 2. 逐场景骨架

    func testPaneSelectionHasSevenGroups() {
        let list = titles(.paneSelection(urls: [URL(fileURLWithPath: "/tmp/a.txt")], hasOppositePane: true))
        XCTAssertEqual(list.first, FFDynamicContextMenuBuilder.Titles.open, "首位必须是「打开」")
        for expected in [
            FFDynamicContextMenuBuilder.Titles.openInNewCard,
            FFDynamicContextMenuBuilder.Titles.copy,
            FFDynamicContextMenuBuilder.Titles.cut,
            FFDynamicContextMenuBuilder.Titles.paste,
            FFDynamicContextMenuBuilder.Titles.copyPath,
            FFDynamicContextMenuBuilder.Titles.moveToOtherPane,
            FFDynamicContextMenuBuilder.Titles.copyToOtherPane,
            FFDynamicContextMenuBuilder.Titles.addToDropStack,
            FFDynamicContextMenuBuilder.Titles.batchRename,
            FFDynamicContextMenuBuilder.Titles.moveToTrash,
            FFDynamicContextMenuBuilder.Titles.newFolder,
            FFDynamicContextMenuBuilder.Titles.addToFavorites,
            FFDynamicContextMenuBuilder.Titles.tags,
            FFDynamicContextMenuBuilder.Titles.duplicateScan,
            FFDynamicContextMenuBuilder.Titles.batchOrganize,
            FFDynamicContextMenuBuilder.Titles.quickOrganize,
            FFDynamicContextMenuBuilder.Titles.showInfo,
        ] {
            XCTAssertTrue(list.contains(expected), "文件右键缺少「\(expected)」")
        }
        XCTAssertEqual(list.last, FFDynamicContextMenuBuilder.Titles.showInfo, "末位必须是「显示简介」")
    }

    func testEmptyCanvasForbidsFileLevelItems() {
        let list = titles(.paneEmptyCanvas(folderURL: URL(fileURLWithPath: "/tmp")))
        // N06：跨面板项由平铺改为「移动到 ▸ / 复制到 ▸」二级子菜单，
        // 空白画布同样不得出现这两个父项（旧字面量也一并保留，防回归到旧文案）。
        for forbidden in ["复制", "剪切", "重命名", FFNaming.moveToTrashBase,
                          FFDynamicContextMenuBuilder.Titles.moveToOtherPane,
                          FFDynamicContextMenuBuilder.Titles.copyToOtherPane,
                          "移动到另一面板", "复制到另一面板", "添加到我的收藏"] {
            XCTAssertFalse(list.contains(forbidden), "空白画布不得出现「\(forbidden)」")
        }
        for required in [FFDynamicContextMenuBuilder.Titles.paste,
                         FFDynamicContextMenuBuilder.Titles.newFolder,
                         FFDynamicContextMenuBuilder.Titles.openTerminalHere,
                         FFDynamicContextMenuBuilder.Titles.toggleHiddenFiles,
                         FFDynamicContextMenuBuilder.Titles.quickOrganize] {
            XCTAssertTrue(list.contains(required), "空白画布缺少「\(required)」")
        }
    }

    func testBreadcrumbOnlyPathOperations() {
        let list = titles(.breadcrumbBar(folderURL: URL(fileURLWithPath: "/tmp")))
        XCTAssertEqual(list, [
            FFDynamicContextMenuBuilder.Titles.copyPath,
            FFDynamicContextMenuBuilder.Titles.pastePathJump,
            FFDynamicContextMenuBuilder.Titles.revealInFinder,
            FFDynamicContextMenuBuilder.Titles.openInTerminal,
        ])
    }

    func testTopbarPillForbidsFileLevelItems() {
        let list = titles(.topbarCardPill(cardIndex: 0))
        for forbidden in ["复制", "剪切", "重命名", FFNaming.moveToTrashBase, "打开"] {
            XCTAssertFalse(list.contains(forbidden), "卡片药丸不得出现文件级「\(forbidden)」")
        }
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.detachCard))
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.closeCard))
    }

    func testDropStackMenuHasThreeOperations() {
        let list = titles(.dropStack(itemCount: 2))
        XCTAssertEqual(list, [
            FFDynamicContextMenuBuilder.Titles.flushDropStack,
            FFDynamicContextMenuBuilder.Titles.zipDropStack,
            FFDynamicContextMenuBuilder.Titles.clearDropStack,
        ])
    }

    func testSidebarSpecialTargetsDiffer() {
        XCTAssertEqual(titles(.sidebarSpecial(.volume(name: "X"))), [FFDynamicContextMenuBuilder.Titles.eject])
        let tagList = titles(.sidebarSpecial(.tag(name: "工作")))
        XCTAssertTrue(tagList.contains(FFDynamicContextMenuBuilder.Titles.editTagColor))
        XCTAssertTrue(tagList.contains(FFDynamicContextMenuBuilder.Titles.manageTags))
        let smartList = titles(.sidebarSpecial(.smartFolder(name: "近七天")))
        XCTAssertTrue(smartList.contains(FFDynamicContextMenuBuilder.Titles.editCondition))
        XCTAssertTrue(smartList.contains(FFDynamicContextMenuBuilder.Titles.revealInFinderShort))
    }

    // MARK: - 3. 「在卡片中预览与编辑」判定

    func testPreviewInCardOnlyForSingleTextFile() {
        let text = [URL(fileURLWithPath: "/tmp/a.md")]
        XCTAssertTrue(FFDynamicContextMenuBuilder.showsPreviewInCard(for: text))
        XCTAssertFalse(FFDynamicContextMenuBuilder.showsPreviewInCard(for: []), "无选中不显示")
        XCTAssertFalse(FFDynamicContextMenuBuilder.showsPreviewInCard(
            for: [URL(fileURLWithPath: "/tmp/a.md"), URL(fileURLWithPath: "/tmp/b.md")]), "多选不显示")
        XCTAssertFalse(FFDynamicContextMenuBuilder.showsPreviewInCard(
            for: [URL(fileURLWithPath: "/tmp/a.png")]), "非文本类不显示")
        XCTAssertFalse(FFDynamicContextMenuBuilder.showsPreviewInCard(
            for: [URL(fileURLWithPath: "/tmp/folder", isDirectory: true)]), "目录不显示")
    }

    // MARK: - 4. 构建出的 NSMenu 与骨架一致

    @MainActor
    func testBuildProducesMenuMatchingSkeleton() {
        let target = NSObject()
        let context = FFHitTestContext.dropStack(itemCount: 1)
        // ① 全部项都有 selector：骨架三项全出现（构建器不擅自删项）。
        let full = FFDynamicContextMenuBuilder.build(
            context: context,
            target: target,
            actionProvider: { _ in #selector(NSObject.description) })
        XCTAssertEqual(full.items.filter { !$0.isSeparatorItem }.map(\.title), [
            FFDynamicContextMenuBuilder.Titles.flushDropStack,
            FFDynamicContextMenuBuilder.Titles.zipDropStack,
            FFDynamicContextMenuBuilder.Titles.clearDropStack,
        ])

        // ② 「打包为 ZIP」本轮没有 selector（依赖 Task 4.2 archive_ops）：
        //    补不到 selector 的项被跳过，绝不出现点了没反应的假菜单项。
        let partial = FFDynamicContextMenuBuilder.build(
            context: context,
            target: target,
            actionProvider: { title in
                title == FFDynamicContextMenuBuilder.Titles.zipDropStack
                    ? nil : #selector(NSObject.description)
            })
        XCTAssertEqual(partial.items.filter { !$0.isSeparatorItem }.map(\.title), [
            FFDynamicContextMenuBuilder.Titles.flushDropStack,
            FFDynamicContextMenuBuilder.Titles.clearDropStack,
        ])
    }

    @MainActor
    func testDestructiveItemsAreRed() {
        let menu = FFDynamicContextMenuBuilder.build(
            context: .paneSelection(urls: [URL(fileURLWithPath: "/tmp/a.txt")], hasOppositePane: true),
            target: NSObject(),
            actionProvider: { _ in #selector(NSObject.description) })
        let trash = menu.items.first { $0.title == FFNaming.moveToTrashBase }
        XCTAssertNotNil(trash)
        let color = trash?.attributedTitle?.attribute(
            .foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        XCTAssertEqual(color, NSColor.systemRed, "移动到废纸篓必须是红字")
    }

    // MARK: - 5. 实装菜单与骨架对齐（真实 FFPaneMenuBuilder 输出）

    @MainActor
    func testRealPaneMenuUsesNewTitles() {
        let menu = FFPaneMenuBuilder.buildMenu(for: NSObject(), isLeft: true, tagsSubmenu: NSMenu())
        let list = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.openInNewCard),
                      "实装菜单必须已改用「在新卡片中打开」")
        XCTAssertFalse(list.contains(FFContextMenuGuardrails.legacyOpenInNewTabTitle),
                       "实装菜单不得残留旧文案")
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.previewInCard),
                      "实装菜单必须含「在卡片中预览与编辑」")
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.quickOrganize),
                      "实装菜单必须含「⚡ 快捷整理」")
        XCTAssertTrue(list.contains(FFDynamicContextMenuBuilder.Titles.addToDropStack),
                      "实装菜单必须含「放入暂存篮」")
        XCTAssertEqual(list.first, "打开", "实装菜单首位仍是「打开」")
    }
}