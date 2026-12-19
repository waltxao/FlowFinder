import XCTest
import AppKit
import SwiftUI
import Defaults
@testable import FlowFinder

/// Wave 7 收口回归（W7-1 … W7-7）。
///
/// 纪律：每条都驱动**真实生产类型**。纯函数直接调；交互类构造真实对象后断言状态。
@MainActor
final class FFWave7ClosureTests: XCTestCase {

    override func tearDown() {
        FFGlassToastManager.shared.dismissAll()
        FFGlassDialogPresenter.shared.testInterceptor = nil
        FFWindowStateRegistry.shared.reset()
        FFPermissionGate.suppressNativeAlertsForTesting = true
        super.tearDown()
    }

    // MARK: - W7-1 门禁 #1：预览卡严格插在 sourceIdx + 1

    /// 预览卡必须紧跟源卡；旧实现空表走 append + rank 排序 → 永远落到 idx 0。
    func testPreviewInsertAfterSourceAtAnyIndex() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        guard cards.count >= 2 else { return XCTFail("前置：至少 2 张卡") }
        let source = cards[0].id
        let preview = UUID()
        controller.insertPreviewCardAfterSource(preview, sourceCardID: source)

        let table = controller.deckOrderOverride
        guard let srcIdx = table.firstIndex(of: source),
              let previewIdx = table.firstIndex(of: preview) else {
            return XCTFail("预览卡与源卡都必须在覆写表里")
        }
        XCTAssertEqual(previewIdx, srcIdx + 1,
                       "预览卡必须紧跟源卡（srcIdx=\(srcIdx), previewIdx=\(previewIdx)）")
    }

    /// 覆写表为空时也必须先补全基线，而不是只放预览卡。
    func testPreviewInsertBackfillsBaselineWhenTableEmpty() {
        let controller = makeController()
        defer { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1400, height: 860), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        guard cards.count >= 2 else { return XCTFail("前置：至少 2 张卡") }
        controller.deckOrderOverride = []
        let preview = UUID()
        controller.insertPreviewCardAfterSource(preview, sourceCardID: cards[1].id)

        XCTAssertEqual(controller.deckOrderOverride.count, cards.count + 1,
                       "基线必须补全为「全部现有卡 + 预览卡」")
    }

    // MARK: - W7-1 门禁 #2：单栏快照

    func testPreviewSnapshotStoresWasSinglePane() {
        let controller = makeController()
        defer { controller.close() }
        let preview = UUID()
        let source = controller.cardDeck.cards.first?.id ?? UUID()
        controller.recordPreviewOrigin(previewCardID: preview,
                                       sourceCardID: source,
                                       previousTrackStart: 2,
                                       wasSinglePane: true)
        let snapshot = controller.previewOriginSnapshot(for: preview)
        XCTAssertEqual(snapshot?.wasSinglePane, true,
                       "单栏快照必须记为 true（旧实现在 splitFromSingle 后恒为 false）")
        XCTAssertEqual(snapshot?.sourceCardID, source)
        XCTAssertEqual(snapshot?.previousTrackStart, 2)
    }

    // MARK: - W7-2 门禁 #3：窗口级原生弹窗 + 遮罩

    /// **W7-2**：有窗口时**必须**走非阻塞 `beginSheetModal(for:)`；
    /// `alert.runModal()` 只允许出现在「无窗口启动阶段」的兜底分支里。
    ///
    /// 这条断言的口径与 `gate_17` 完全一致：不是「全仓禁止 runModal」，
    /// 而是「不得用 runModal 承担正常呈现路径」（那会另起 run loop 阻塞主线程）。
    func testWindowLevelAlertUsesBeginSheetAndRunModalOnlyAsFallback() throws {
        let text = try String(contentsOfFile: sourcePath("UI/FFPermissionGate.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("beginSheetModal(for:"),
                      "窗口级系统确认必须用非阻塞 beginSheetModal(for:)")
        if let range = text.range(of: "alert.runModal()") {
            // 兜底分支必须落在 `if let window { ... } else { ... }` 的 **else 块内**。
            //
            // 不能只查「前面 60 字符里有没有 else {」—— 中间可能夹着注释（本轮就撞上了）。
            // 改为结构性判定：向前找最近的 `} else {`，再确认它与 runModal 之间
            // **没有**未闭合的 `if let window`（即 else 块自身还没结束）。
            let preceding = String(text[text.startIndex..<range.lowerBound])
            let elseIdx = preceding.range(of: "} else {", options: .backwards)
            XCTAssertNotNil(elseIdx, "alert.runModal() 必须出现在 else 兜底分支里")
            if let elseIdx {
                let between = String(preceding[elseIdx.upperBound..<preceding.endIndex])
                // else 块内不应再出现新的 `if let window {`（那说明这是另一层分支）。
                XCTAssertFalse(between.contains("if let window {"),
                               "runModal 必须直接位于 else 兜底块内，而不是嵌套分支里")
            }
        }
    }

    func testDialogScrimIgnoresSafeArea() throws {
        let text = try String(contentsOfFile: sourcePath("UI/SwiftUI/Dialogs/FFGlassOverlayHosts.swift"), encoding: .utf8)
        let count = text.components(separatedBy: ".ignoresSafeArea()").count - 1
        XCTAssertGreaterThanOrEqual(count, 2,
                                    "两处遮罩都要 ignoresSafeArea（实测 \(count) 处）")
    }

    // MARK: - W7-2 门禁 #4：深色外观感知

    func testDialogTitleAndBodyUseAppearanceAwareColors() throws {
        let text = try String(contentsOfFile: sourcePath("UI/SwiftUI/Dialogs/FFGlassDialog.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("labelColor(isDark: isDark)"),
                      "主标题/输入框/checkbox 必须走外观感知前景色")
        XCTAssertTrue(text.contains("secondaryLabelColor(isDark: isDark)"),
                      "正文必须走外观感知次级前景色")
    }

    // MARK: - W7-3 门禁 #5：开关对齐

    func testQuickPopoverTogglesAllLabelsHidden() throws {
        let text = try String(contentsOfFile: sourcePath("UI/SwiftUI/FFSettingsQuickPopover.swift"), encoding: .utf8)
        let hiddenCount = text.components(separatedBy: ".labelsHidden()").count - 1
        XCTAssertGreaterThanOrEqual(hiddenCount, 1,
                                    "开关控件（确认删除 / 外观 / 字号）必须保留 .labelsHidden()")
        XCTAssertTrue(text.contains("sun.max.fill") && text.contains("moon.fill"),
                      "外观切换必须采用图形按钮（sun.max.fill / moon.fill / circle.lefthalf.filled）")
        XCTAssertTrue(text.contains("readableIconColor(isDark:"),
                      "浅色图标必须走可读前景色")
    }

    // MARK: - W7-4 门禁 #6 / #7

    func testPaneStateOverlayHasWidthLimitAndNoRoundedBezel() throws {
        let text = try String(contentsOfFile: sourcePath("UI/FFCommon.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("constant: -48"), "约束栈宽上限")
        XCTAssertFalse(text.contains("retryButton.bezelStyle = .rounded"), "重试钮不得再用 .rounded")
        XCTAssertFalse(text.contains("settingsButton.bezelStyle = .rounded"), "设置钮不得再用 .rounded")
        XCTAssertFalse(text.contains("bannerRetryButton.bezelStyle = .rounded"), "横幅钮不得再用 .rounded")
    }

    func testFileListHidesHeaderWhenFullScreenState() throws {
        let text = try String(contentsOfFile: sourcePath("UI/FileListView.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("tableView.headerView?.isHidden = shouldHideHeader"),
                      "全屏空态必须隐藏表头")
        XCTAssertTrue(text.contains("descriptor.isFullScreen && descriptor.mode != .content"),
                      "隐藏判据必须绑定全屏态")
    }

    // MARK: - W7-5 门禁 #8

    func testListHeaderUsesChevronSymbolsAndSelectionCapsule() throws {
        let text = try String(contentsOfFile: sourcePath("UI/FileListView.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("FFIconName.chevronUp") && text.contains("FFIconName.chevronDown"),
                      "排序指示必须是 chevron 符号")
        XCTAssertEqual(FFListRowRhythm.selectionCornerRadius, 8, accuracy: 0.01)
        XCTAssertEqual(FFListRowRhythm.zebraCornerRadius, 6.5, accuracy: 0.01)
    }

    func testCardHeaderMetricsMatchSSOT() {
        XCTAssertEqual(FFCardHeaderMetrics.expandedTitleSize, 18, accuracy: 0.01)
        XCTAssertEqual(FFCardHeaderMetrics.breadcrumbHeight, 20, accuracy: 0.01)
        XCTAssertEqual(FFCardHeaderMetrics.horizontalInset, 12, accuracy: 0.01)
    }

    // MARK: - W7-6 门禁 #9

    func testSidebarSectionToggleAndEjectAreWired() throws {
        let text = try String(contentsOfFile: sourcePath("UI/SwiftUI/Sidebar/FFSidebarSwiftUIView.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("Defaults[.sidebarCollapsedSections] = current"), "折叠态必须持久化")
        XCTAssertTrue(text.contains("Defaults[.sidebarHiddenSections] = current"), "隐藏态必须持久化")
        XCTAssertTrue(text.contains("eject.fill"), "必须渲染推出按钮")
        XCTAssertTrue(text.contains("model.onEjectVolume?(row.path)"), "推出按钮必须接真实回调")
    }

    func testSidebarLayoutDropsCollapsedSections() {
        let size = CGSize(width: 260, height: 700)
        func height(_ collapsed: Set<String>, _ hidden: Set<String>) -> CGFloat {
            FFSidebarLayout.compute(size: size,
                                    favoriteCount: 3, placeCount: 2, tagCount: 2,
                                    smartFolderCount: 1, showsDropStack: false,
                                    collapsedSections: collapsed,
                                    hiddenSections: hidden).contentHeight
        }
        let all = height([], [])
        let collapsed = height(["places", "tags"], [])
        let hidden = height([], ["smartFolders"])
        XCTAssertLessThan(collapsed, all, "折叠必须让内容总高下降")
        XCTAssertLessThan(hidden, all, "隐藏必须让内容总高下降")
        XCTAssertGreaterThanOrEqual(collapsed, 0)
    }

    // MARK: - W7-7 门禁 #10

    func testDropStackPopoverFileExistsAndRegistersInProject() {
        let path = sourcePath("UI/SwiftUI/Sidebar/FFDropStackPopoverView.swift")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path),
                      "FFDropStackPopoverView.swift 必须存在")
        // pbxproj 引用数由快照校验（构建脚本会在编译前把 pbxproj 拍进快照目录）。
        let pbxPath = Self.snapshotRoot + "/project.pbxproj"
        XCTAssertTrue(FileManager.default.fileExists(atPath: pbxPath),
                      "pbxproj 快照必须存在（由构建脚本写入）")
        let pbx = (try? String(contentsOfFile: pbxPath, encoding: .utf8)) ?? ""
        let refs = pbx.components(separatedBy: "FFDropStackPopoverView.swift").count - 1
        XCTAssertGreaterThanOrEqual(refs, 4, "pbxproj 必须有 4 处引用（实测 \(refs)）")
    }

    func testDropStackPrimaryTextFormatting() {
        let model = FFSidebarViewModel()
        model.dropStackNames = []
        XCTAssertEqual(model.dropStackPrimaryText, "暂存篮为空")
        model.dropStackNames = ["a.txt"]
        XCTAssertEqual(model.dropStackPrimaryText, "a.txt")
        model.dropStackNames = ["a.txt", "b.txt", "c.txt"]
        XCTAssertEqual(model.dropStackPrimaryText, "a.txt 等 3 个项目")
    }

    // MARK: - 工具

    /// 源码快照目录（与 `FFPlan10D*` 系列测试同一约定）。
    ///
    /// 为什么不用 `#filePath` 向上回溯：`xctest` 是跑在 `DerivedData` 缓存里的，
    /// 那时的 `#filePath` 指向构建产物路径而不是仓库路径 —— 回溯四级得到的目录**不存在**，
    /// 读文件会长时间阻塞（实测把整轮 `swift-test` 卡死在 1403/1724）。
    /// 快照由构建脚本在编译前拍平写入，路径稳定、读取零风险。
    private static let snapshotRoot = "/tmp/ff-src-snapshot"

    /// 把 `UI/SwiftUI/Dialogs/FFGlassDialog.swift` 这类相对路径转成快照文件名。
    private func snapshotPath(_ relative: String) -> String {
        let flattened = relative.replacingOccurrences(of: "/", with: "__")
        return Self.snapshotRoot + "/" + flattened
    }

    private func sourcePath(_ relative: String) -> String {
        snapshotPath(relative)
    }

    private func makeController() -> MainWindowController {
        MainWindowController(startsWithSinglePane: false,
                             showImmediately: false,
                             runsSelfTests: false)
    }
}