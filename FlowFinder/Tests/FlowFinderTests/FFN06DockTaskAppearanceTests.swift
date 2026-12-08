import AppKit
import Defaults
import XCTest

@testable import FlowFinder

/// N06（2026-12-02）· 任务环接管后的底坞 / 跨卡移动 / 外观三处收口。
///
/// 这一组盯的是「改完之后旧通路还通不通」：
/// ① 底部进度条必须彻底退出布局链（它仍在 53 处被调用，是任务面板的数据源）；
/// ② 「移动到」的目标必须按「同屏可见 / 轨道堆叠」分组，且分组口径与卡片窗口一致；
/// ③ 外观模式必须真的写进设置页读的那个键（否则分段控件会停在旧值）。
final class FFN06DockTaskAppearanceTests: XCTestCase {

    private func makeController(width: CGFloat = 1400) -> MainWindowController {
        let controller = MainWindowController(startsWithSinglePane: false,
                                              showImmediately: false,
                                              runsSelfTests: false)
        if let window = controller.window {
            var frame = window.frame
            frame.size = NSSize(width: width, height: 860)
            window.setFrame(frame, display: false)
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        controller.relayoutCardDeck()
        return controller
    }

    // MARK: - ① TaskProgressBar 退出布局链

    /// 底部进度条退役后，卡片舞台必须直接贴到画布底边。
    ///
    /// 视图对象不能删：`TaskProgressBar` 仍被 53 处调用（startDirectProgress 等），
    /// 是任务面板的唯一数据来源。退役的只是「布局参与」——它必须既不在视图树里，
    /// 也不能再靠高度约束把舞台顶起来。
    func testTaskProgressBarLeavesLayoutChainAndStageSitsOnCanvasBottom() {
        FFDeckPresentationPolicy.setEnabled(true)
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }

        guard let bar = controller.taskProgressBar else {
            return XCTFail("进度条对象必须保留（任务面板的数据源）")
        }
        XCTAssertNil(bar.superview, "进度条不得再挂在视图树上，否则会重新参与布局")
        XCTAssertTrue(bar.isHidden, "退役后必须保持隐藏")
        XCTAssertEqual(controller.taskProgressBarHeightConstraint.constant, 0, accuracy: 0.001,
                       "高度约束保留给外部读写，但必须恒为 0")

        let stage = controller.cardDeck.stageView
        XCTAssertFalse(stage.isHidden, "接管态舞台必须上屏（否则几何断言无意义）")
        let canvas = controller.mainContainerView
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        guard let canvas else { return XCTFail("mainContainer 必须存在") }
        // 画布是非翻转坐标系：底边 = minY。旧实现下舞台底边会停在进度条上沿
        // （28pt 展开高度 + 间距），退役后必须只剩 12pt 呼吸留白。
        XCTAssertEqual(stage.frame.minY, 12, accuracy: 1.0,
                       "舞台底边必须直接落在画布底边留白 12pt 处（实测 minY=\(stage.frame.minY)）")
        XCTAssertLessThan(stage.frame.maxY, canvas.bounds.height,
                          "舞台顶边不得越过画布（实测 \(stage.frame.maxY) / \(canvas.bounds.height)）")
    }

    // MARK: - ② 移动到：同屏可见 / 轨道堆叠

    /// 「移动到」的目标必须按卡片窗口分组：同屏可见的排前面，滚出窗口的排后面。
    ///
    /// 分组口径不能另造一套判据——必须与 `cardDeck.visibleTrackIndices` 逐条一致，
    /// 否则用户看到的分节与实际能点到的东西会对不上（同屏卡被标成「轨道堆叠」）。
    func testDockMoveTargetsSplitVisibleAndStackedByDeckWindow() {
        FFDeckPresentationPolicy.setEnabled(true)
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        controller.activatePane(.right)
        // 右栏再开 3 个不同目录的标签：卡池共 5 张，而舞台只放得下 3 张。
        for name in ["n06-a", "n06-b", "n06-c"] {
            controller.newTab(in: .right, path: "/tmp/\(name)")
        }
        controller.relayoutCardDeck()
        controller.window?.contentView?.layoutSubtreeIfNeeded()

        let cards = controller.cardDeck.cards
        let visibleTracks = Set(controller.cardDeck.visibleTrackIndices)
        XCTAssertGreaterThan(cards.count, visibleTracks.count,
                             "夹具必须让卡片数超过可见槽位数（实测 \(cards.count) 张 / \(visibleTracks.count) 槽）")

        let sourceSlot = 0
        let sourcePath = controller.viewModel(slot: sourceSlot).currentPath
        let targets = controller.dockMoveTargets(sourceSlot: sourceSlot)
        XCTAssertFalse(targets.isEmpty, "5 张卡里必须能找到别的可写目录卡")

        // 逐条核对分组口径：与卡片窗口一致，且不能把源目录自己列进来。
        for target in targets {
            XCTAssertNotEqual(target.id, sourcePath, "源目录不能成为自己的移动目标")
            guard let card = cards.first(where: {
                if case let .folder(url) = $0.kind { return url.path == target.id }
                return false
            }) else {
                return XCTFail("目标 \(target.id) 不在卡池里")
            }
            guard let track = controller.cardTrackIndex(card.id) else {
                return XCTFail("目标卡 \(card.id) 不在轨道上")
            }
            let expected: FFDockMoveTargetGroup = visibleTracks.contains(track) ? .visible : .stacked
            XCTAssertEqual(target.group, expected,
                           "目标 \(target.name) 的分组必须与卡片窗口一致（track=\(track)，可见=\(visibleTracks.contains(track))）")
        }

        // 同屏可见的必须全部排在轨道堆叠之前（分组是视觉分节，不是随机顺序）。
        let firstStacked = targets.firstIndex { $0.group == .stacked } ?? targets.count
        let lastVisible = targets.lastIndex { $0.group == .visible } ?? -1
        XCTAssertLessThan(lastVisible, firstStacked,
                          "同屏可见的目标必须全部排在轨道堆叠之前（实测 visible 末尾 \(lastVisible) / stacked 起始 \(firstStacked)）")
        let groupDump = targets.map { $0.name + ":" + $0.group.rawValue }.joined(separator: ", ")
        XCTAssertTrue(targets.contains { $0.group == .stacked },
                      "有卡片滚出窗口时，必须至少有一条「轨道堆叠」目标（实测 \(groupDump)）")
    }

    // MARK: - ③ 外观双向同步

    /// 外观模式必须写进设置页读的那个键，且从键读回来能还原同一个模式。
    ///
    /// 设置页的分段控件绑的是 `Defaults[.appearanceMode]`，主题卡走的是
    /// `ThemeManager.applyMode`。两条链若不同源，就会出现「点了深色、控件仍停在跟随系统」。
    func testAppearanceModeRoundTripsThroughSettingsKey() {
        let theme = ThemeManager.shared
        let original = theme.currentMode
        defer { theme.applyMode(original) }

        for mode in [AppearanceMode.dark, .light] {
            theme.applyMode(mode)
            XCTAssertEqual(theme.currentMode, mode, "applyMode 必须立即生效")
            XCTAssertEqual(Defaults[.appearanceMode], mode.rawValue,
                           "外观模式必须写进设置页读的那个键（\(mode.title)）")
            XCTAssertEqual(AppearanceMode(rawValue: Defaults[.appearanceMode]), mode,
                           "从键读回来必须还原成同一个模式（\(mode.title)）")
            XCTAssertEqual(NSApp.appearance?.name, mode == .dark ? .darkAqua : .aqua,
                           "显式浅/深色必须钉住 NSApp.appearance，否则玻璃窗口会按系统解析")
        }

        // .system 交给系统：钉住 appearance 会让「跟随系统」变成假的。
        theme.applyMode(.system)
        XCTAssertNil(NSApp.appearance, "跟随系统时必须把 NSApp.appearance 交还给系统")
        XCTAssertEqual(Defaults[.appearanceMode], AppearanceMode.system.rawValue)
    }

    // MARK: - ④ 外观三张矢量预览卡

    /// 设置卡顶部必须是三张可分辨的矢量预览卡，而不是三个词的 segmented。
    ///
    /// 断言的是「三张卡真的能各自定位」：模式顺序与 `AppearanceMode.allCases` 一致、
    /// identifier 两两不同（自动化与无障碍都靠它）、每张都有非空 help（悬停能说明白）。
    func testAppearancePreviewPickerExposesThreeUniqueIdentifiedCards() {
        let modes = FFAppearancePreviewPicker.previewModes
        XCTAssertEqual(modes, AppearanceMode.allCases, "预览卡顺序必须与外观模式枚举一致")
        XCTAssertEqual(modes.count, 3, "浅色 / 深色 / 跟随系统三张，不多不少")

        var identifiers: [String] = []
        for mode in modes {
            let identifier = FFAppearancePreviewPicker.identifierPrefix + mode.identifierSuffix
            identifiers.append(identifier)
            XCTAssertFalse(FFAppearancePreviewPicker.helpText(for: mode).isEmpty,
                           "\(mode.title) 的预览卡必须有悬停说明")
        }
        XCTAssertEqual(Set(identifiers).count, 3,
                       "三张卡的 identifier 必须两两不同（实测 \(identifiers)）")

        // 选中态描边必须真的比未选中更重，否则「选中了哪张」看不出来。
        XCTAssertGreaterThan(FFAppearancePreviewPicker.selectedBorderWidth,
                             FFAppearancePreviewPicker.borderWidth,
                             "选中态描边必须比未选中更重")
    }

    // MARK: - ⑤ 移动到图标消歧

    /// 底坞「移动到」必须用右上箭头（R00b · Plan 05 规格）。
    ///
    /// 旧口径是 `folder.badge.plus`，但那个图标带 `+`，与同一排的「新建文件夹」撞形；
    /// 而「拷贝」占的是 `square.on.square`。R00b 定稿改为 `arrow.up.right`（导出/移动到
    /// 的通用语汇），本条随之改判据 —— 断言仍是「不能与拷贝撞形、不再是 arrow.right」。
    func testBottomDockMoveToIconDisambiguatesFromCopy() {
        let moveTo = FFBottomDockSwiftUIView.symbol(for: .moveTo)
        let copy = FFBottomDockSwiftUIView.symbol(for: .copy)
        XCTAssertEqual(moveTo, "arrow.up.right", "移动到用右上箭头（与带 + 的文件夹区分，也与拷贝区分）")
        XCTAssertNotEqual(moveTo, "arrow.right", "三栏之后水平右箭头暗示失效")
        XCTAssertNotEqual(moveTo, "folder.badge.plus", "带 + 的文件夹会与新建文件夹撞形")
        XCTAssertNotEqual(moveTo, copy, "移动到与拷贝不能撞图标")
        XCTAssertEqual(FFBottomDockSwiftUIView.title(for: .moveTo), "移动到…")
    }

    // MARK: - ⑥ Popover ↔ 设置卡双向同步

    /// 快捷 Popover 与完整设置卡不互相引用，只订阅同一个广播。
    ///
    /// 因此「双向同步」的可测契约就是两条广播本身：改外观必须带出 `mode`、
    /// 改玻璃档位必须带出 `style`，且值与写入值一致。少任一项，
    /// 另一侧就只能靠「重新打开面板」才更新——那正是要修掉的旧行为。
    func testAppearanceAndGlassBroadcastsCarryCurrentValueForTwoWaySync() {
        let theme = ThemeManager.shared
        let originalMode = theme.currentMode
        let originalGlass = FFLiquidGlassStyle.current
        defer {
            theme.applyMode(originalMode)
            FFLiquidGlassStyle.commit(originalGlass.rawValue)
        }

        var modePayload: AppearanceMode?
        let modeObserver = NotificationCenter.default.addObserver(
            forName: .appearanceChanged, object: nil, queue: nil
        ) { note in
            modePayload = note.userInfo?["mode"] as? AppearanceMode
        }
        defer { NotificationCenter.default.removeObserver(modeObserver) }

        theme.applyMode(.dark)
        XCTAssertEqual(modePayload, .dark, "改外观必须广播当前模式，否则另一侧控件停在旧值")

        var glassPayload: String?
        let glassObserver = NotificationCenter.default.addObserver(
            forName: .liquidGlassStyleChanged, object: nil, queue: nil
        ) { note in
            glassPayload = note.userInfo?["style"] as? String
        }
        defer { NotificationCenter.default.removeObserver(glassObserver) }

        FFLiquidGlassStyle.commit(FFLiquidGlassStyle.tinted.rawValue)
        XCTAssertEqual(glassPayload, FFLiquidGlassStyle.tinted.rawValue,
                       "改玻璃档位必须广播当前值")
        XCTAssertEqual(FFLiquidGlassStyle.current, .tinted, "档位必须真的落进偏好")
    }

    // MARK: - ⑦ AppKit 纯图标按钮的 toolTip 逐区核验

    /// 计划 N06 步骤 5 要求「全仓小图标 100% 悬停提示」，AppKit 侧靠原生 `.toolTip`。
    ///
    /// 静态扫描只管 SwiftUI 的 `.help(`，AppKit 的按钮是运行时创建的，只能真建窗口遍历视图树：
    /// 凡「有图无字」的 NSButton（纯图标钮）必须带非空 toolTip，否则用户只能靠猜。
    /// 这条同时覆盖顶栏圆钮、卡片头三钮、侧栏与底坞里的 AppKit 按钮。
    func testIconOnlyAppKitButtonsAllCarryToolTip() {
        FFDeckPresentationPolicy.setEnabled(true)
        let controller = makeController()
        defer {
            controller.endDeckTakeover()
            controller.close()
        }
        controller.openToolTab(.settings)
        controller.relayoutCardDeck()
        guard let content = controller.window?.contentView else {
            return XCTFail("窗口内容视图必须存在")
        }
        content.layoutSubtreeIfNeeded()

        var missing: [String] = []
        var scanned = 0
        func walk(_ view: NSView) {
            if let button = view as? NSButton, button.image != nil, button.title.isEmpty {
                let type = String(describing: type(of: button))
                // 系统私有按钮（搜索框里的清除钮 `_NSSearchFieldClearButton` 等）由 AppKit
                // 自己维护提示与无障碍，改不动也不该改 —— 只审本仓自己建的按钮。
                let isSystemPrivate = type.hasPrefix("_NS") || type.hasPrefix("NSSearchField")
                if !isSystemPrivate {
                    scanned += 1
                    if (button.toolTip ?? "").isEmpty {
                        let id = button.identifier?.rawValue ?? "-"
                        missing.append(type + "(" + id + ")")
                    }
                }
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(content)

        XCTAssertGreaterThan(scanned, 0, "夹具必须真的建出纯图标按钮，否则这条断言是空转")
        XCTAssertTrue(missing.isEmpty,
                      "以下纯图标按钮缺 toolTip：\(missing.joined(separator: ", "))")
    }
}
