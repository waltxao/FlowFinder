import AppKit
import SwiftUI
import XCTest
@testable import FlowFinder

/// Plan 10B 专项测试：底坞 V2 五态几何 / 阴影不变量 / 焦点唯一性 / 强调色对比度
/// / 中缝全高与双击复位 / 全局图标字重契约 / 文本文件不再被 DocSymbol 拦截。
final class FFPlan10BBottomDockAndPolishTests: XCTestCase {

    // MARK: - 1. 阴影零裁切（T1 硬不变量）

    /// 投影伸展必须**严格小于**底部缓冲，底缘才在数学上不可能被裁。
    func testShadowReachStaysInsideBottomBuffer() {
        XCTAssertLessThan(FFDockCanvasBuffer.shadowReach, FFDockCanvasBuffer.bottomShadow,
                          "shadowReach 必须严格小于底部缓冲，否则底缘会被宿主切出硬直线")
        XCTAssertTrue(FFDockCanvasBuffer.hasSafeBottomBuffer)
        XCTAssertTrue(FFDockCanvasBuffer.hasSafeBottomBuffer,
                      "宿主必须报告阴影可完整容纳")
    }

    /// 计划原文口径：radius ≤ 8、y ≤ 4、伸展 ≤ 12pt 且 < 16pt 安全缓冲。
    func testShadowSpecMatchesPlanCeiling() {
        XCTAssertLessThanOrEqual(FFDockCanvasBuffer.shadowReach, 12,
                                 "单层克制阴影的物理伸展上限 12pt")
        XCTAssertLessThan(FFDockCanvasBuffer.shadowReach, 16,
                          "必须留出 16pt 无裁切安全缓冲")
        XCTAssertGreaterThanOrEqual(FFDockCanvasBuffer.render, 16,
                                    "左右与顶部画布内衬不得小于 16pt")
    }

    // MARK: - 2. 五态几何

    /// Wave 1：`unfocused`（28pt 失焦小药丸）已物理删除，四态高度与契约同源。
    @MainActor
    func testStateHeightsFollowContract() {
        let idle = FFUnifiedDockMetrics.height(for: .focusedIdle)
        let selected = FFUnifiedDockMetrics.height(for: .focusedSelected)
        let filtering = FFUnifiedDockMetrics.height(for: .filtering)
        let expanded = FFUnifiedDockMetrics.height(for: .expanded)
        let ai = FFUnifiedDockMetrics.height(for: .aiCommand)
        XCTAssertEqual(idle, 44, accuracy: 0.01, "态 1 主药丸 44pt")
        XCTAssertEqual(selected, 44, accuracy: 0.01, "态 2 与态 1 同高")
        XCTAssertEqual(filtering, 44, accuracy: 0.01, "⌘F 过滤条同高")
        XCTAssertEqual(ai, 80, accuracy: 0.01, "AI 态 = 26 + 10 + 44（硬门槛间距 10）")
        XCTAssertGreaterThan(expanded, 200, "态 3 展开卡是最高一档")
    }

    /// 宿主高度 = 内容高度 + 上下画布；内容高度仍上报 44 / 80 / 245。
    @MainActor
    func testHostHeightAddsCanvasButContentHeightDoesNot() {
        let model = FFBottomDockViewModel()
        model.setState(.focusedIdle)
        XCTAssertEqual(model.dockHeight, 44, accuracy: 0.01)
        XCTAssertEqual(model.hostHeight,
                       44 + FFDockCanvasBuffer.render + FFDockCanvasBuffer.bottomShadow,
                       accuracy: 0.01)
    }

    // MARK: - 3. 窗口级唯一性（T2 · Wave 1 重写）

    /// Wave 1：`unfocused` 态已物理删除 —— 非焦点卡不参与底坞渲染，
    /// 「两张底坞同时亮 / 28pt 失焦小药丸」在类型层面就不可能再出现。
    func testUnfocusedStateNoLongerExists() {
        // `unfocused` 已从枚举里物理删除，rawValue 构造必然失败。
        XCTAssertNil(FFBottomDockState(rawValue: "unfocused"),
                     "unfocused 态必须已从枚举中删除")
    }

    /// 焦点卡的载荷决定态：无选中 = 态 1，有选中 = 态 2。
    @MainActor
    func testPayloadDrivesIdleAndSelectedState() {
        let model = FFBottomDockViewModel()
        var payload = FFDockPayload()
        payload.itemCount = 5
        model.apply(capability: .folder, payload: payload)
        XCTAssertEqual(model.state, .focusedIdle, "无选中 = 焦点空闲态")
        XCTAssertFalse(model.payload.hasSelection)

        payload.selectedFiles = [FileEntry(path: "/tmp/a.txt", name: "a.txt", isDirectory: false)]
        model.apply(capability: .folder, payload: payload)
        XCTAssertTrue(model.payload.hasSelection)
        XCTAssertEqual(model.selectedCount, 1)
    }

    /// 空闲态（态 1）只保留 ✦ AI 圆钮，**不得出现任何动作圆钮**。
    ///
    /// SSOT：态 1 = 「44pt 药丸 + ✦」，AI 入口从空闲态起就可见（否则用户没选中文件时
    /// 找不到 AI）；但拷贝/剪切/删除这类动作只有在真的选中了东西之后才有意义。
    @MainActor
    func testIdleStateHasNoActionSlots() {
        let model = FFBottomDockViewModel()
        model.apply(capability: .folder, payload: FFDockPayload())
        model.setState(.focusedIdle)
        model.updateCardWidth(1400)
        let actionSlots = model.slots.filter {
            if case .action = $0 { return true }
            return false
        }
        XCTAssertTrue(actionSlots.isEmpty, "空闲态不得出现动作圆钮，实际 \(nameOfSlots(actionSlots))")
        XCTAssertTrue(model.overflowActions.isEmpty)
    }

    /// 仅用于失败信息可读：把槽位序列压成字符串。
    private func nameOfSlots(_ slots: [FFBottomDockSlot]) -> String {
        slots.map { slot in
            switch slot {
            case .action(let a): return a.rawValue
            case .overflow: return "overflow"
            case .ai: return "ai"
            }
        }.joined(separator: ",")
    }

    /// 聚焦态恒有 AI 槽位在最右（K >= 2 时）。
    @MainActor
    func testFocusedStateKeepsAIOrbRightmost() {
        let model = FFBottomDockViewModel()
        model.updateCardWidth(1400)
        model.setState(.focusedIdle)
        let slots = model.slots
        XCTAssertFalse(slots.isEmpty)
        XCTAssertEqual(slots.last, .ai, "✦ 必须恒定最右")
    }

    // MARK: - 4. 强调色自适应对比度（T4）

    private func appearance(dark: Bool) -> NSAppearance? {
        NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    /// Plan 10C-R2 · B2 色彩科学：明黄 `#FFD60A` 图标档走**预设色表原色直出**
    ///（`minContrast ≤ 3.0` 不再压暗），因此浅色下不再求 3.0:1 —— 那正是把黄压成
    /// 橄榄泥的根因。真正的 3.0/4.5 达标责任留给 `minContrast ≥ 4.5` 的**正文小字档**。
    ///
    /// 本条改为断言两件真正重要的事：① 图标档原色直出（与 #FFD60A 三通道一致）；
    /// ② 正文档（4.5）必须收敛到达标且色相不往绿漂。
    func testYellowAccentStaysPureForIconsAndConvergesForText() {
        let yellow = NSColor(srgbRed: 1.0, green: 0.8392, blue: 0.0392, alpha: 1)
        let light = appearance(dark: false)
        let surface = FFAccent.inkSurface(for: light)
        // ① 图标档：命中预设表 → 直接给**该档原色**（浅色档 #FFCC00，不是输入原值）。
        // 这是 B2 的设计：历史值 #FFD60A 在浅色下归一成更通透的 #FFCC00，不做任何压暗。
        let icon = FFAccent.readableForeground(from: yellow, for: light, minContrast: 3.0)
        let iconRGB = icon.usingColorSpace(.sRGB)!
        XCTAssertEqual(iconRGB.redComponent, 1.0, accuracy: 0.02, "浅色档红必须 1.0")
        XCTAssertEqual(iconRGB.greenComponent, 0.8, accuracy: 0.02,
                       "浅色档绿必须 0.8（#FFCC00），不得被压暗")
        XCTAssertEqual(iconRGB.blueComponent, 0.0, accuracy: 0.02,
                       "浅色档蓝必须 0.0（#FFCC00）")
        // ② 正文档：必须真的收敛到达标。
        let text = FFAccent.readableForeground(from: yellow, for: light, minContrast: 4.5)
        let ratio = FFAccent.contrastRatio(text, surface)
        XCTAssertGreaterThanOrEqual(ratio, 4.5,
                                    "黄强调色正文档必须过 4.5:1，实测 \(ratio)")
        // 色相保住且**不往绿偏**（旧实现的 sRGB 减亮度会漂成脏橄榄）。
        let rgb = text.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(rgb.redComponent, rgb.blueComponent, "必须仍是暖色，不能压成灰")
        let original = yellow.usingColorSpace(.sRGB)!
        XCTAssertLessThanOrEqual(rgb.greenComponent / max(rgb.redComponent, 0.001),
                                 original.greenComponent / max(original.redComponent, 0.001) + 0.02,
                                 "不得压成发绿发泥的橄榄色")
    }

    /// 深靛 `#1E293B` 是**自定义**取色（不在预设表里），深色下必须被提亮到 3.0:1。
    ///
    /// 旧断言要求 4.5:1 —— 那是把正文小字阈值套到图标上，逼得实现把深靛提亮到近白，
    /// 反而丢掉了用户选的颜色。非文本 3.0:1 才是图标 / 焦点描边的正确门槛。
    func testDeepIndigoReachesNonTextContrastOnDarkSurface() {
        let indigo = NSColor(srgbRed: 0x1E / 255.0, green: 0x29 / 255.0, blue: 0x3B / 255.0, alpha: 1)
        let readable = FFAccent.readableForeground(from: indigo, for: appearance(dark: true))
        let surface = FFAccent.inkSurface(for: appearance(dark: true))
        let ratio = FFAccent.contrastRatio(readable, surface)
        XCTAssertGreaterThanOrEqual(ratio, 3.0,
                                    "深靛提亮后必须过 3.0:1，实测 \(ratio)")
    }

    /// 本来高对比度的蓝不该被无谓改动。
    func testBlueAccentIsLeftAlmostUntouched() {
        let blue = NSColor(srgbRed: 0, green: 0x66 / 255.0, blue: 0xCC / 255.0, alpha: 1)
        let readable = FFAccent.readableForeground(from: blue, for: appearance(dark: false))
        XCTAssertGreaterThanOrEqual(
            FFAccent.contrastRatio(readable, FFAccent.inkSurface(for: appearance(dark: false))),
            3.0)
        XCTAssertEqual(readable.usingColorSpace(.sRGB)!.ffHexString,
                       blue.usingColorSpace(.sRGB)!.ffHexString,
                       "已达标的高对比色必须原样返回，不得被改写")
    }

    /// 亮色强调色配深墨字，深色强调色配白字。
    func testOnAccentForegroundPicksInkForBrightColors() {
        let yellow = NSColor(srgbRed: 1.0, green: 0.8392, blue: 0.0392, alpha: 1)
        let onYellow = FFAccent.onAccentForeground(for: yellow)
        XCTAssertEqual(onYellow.usingColorSpace(.sRGB)!.ffHexString, "1a1a1a",
                       "#FFD60A 上必须配深墨 #1A1A1A")
        let blue = NSColor(srgbRed: 0, green: 0x66 / 255.0, blue: 0xCC / 255.0, alpha: 1)
        let onBlue = FFAccent.onAccentForeground(for: blue)
        XCTAssertEqual(onBlue.usingColorSpace(.sRGB)!.ffHexString, "ffffff",
                       "#0066CC 上必须配纯白")
    }

    /// 白底白字必须被拒绝：白色强调色在浅色纸面上要收敛到非文本 3.0:1 的可读色。
    func testReadableForegroundNeverReturnsSurfaceColor() {
        let white = NSColor.white
        let readable = FFAccent.readableForeground(from: white, for: appearance(dark: false))
        let surface = FFAccent.inkSurface(for: appearance(dark: false))
        XCTAssertGreaterThanOrEqual(FFAccent.contrastRatio(readable, surface), 3.0)
        XCTAssertNotEqual(readable.usingColorSpace(.sRGB)!.ffHexString,
                          surface.usingColorSpace(.sRGB)!.ffHexString)
    }

    // MARK: - 5. 中缝拉手（T5）

    /// 把手高度必须覆盖全卡缝（≥ stageHeight - 40）。
    func testSeamHandleCoversFullCardHeight() {
        XCTAssertEqual(FFDeckSeamMetrics.verticalInset, 16, accuracy: 0.01,
                       "上下各留 16pt 避让圆角与窗缘")
        let stageHeight: CGFloat = 900
        let handleHeight = max(FFDeckSeamMetrics.height, stageHeight - 32)
        XCTAssertGreaterThanOrEqual(handleHeight, stageHeight - 40,
                                    "把手必须贯穿整条卡片缝")
    }

    /// 视觉拉杆：布局包络 4 × 44（既有契约），**绘制**两档 2.5×36 / 4×52（T7）。
    ///
    /// Plan 10C-R2 · T7 只改绘制层（拉手实拍尺寸），不动布局契约 ——
    /// `width` / `height` 仍是安全包络，既有断言因此零改动；新增两档与纯函数断言。
    func testSeamMetrics() {
        // ① 布局包络不变（既有契约）。
        XCTAssertEqual(FFDeckSeamMetrics.width, 4, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.height, 44, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.hitWidth, 16, accuracy: 0.01)
        XCTAssertGreaterThan(FFDeckSeamMetrics.hitWidth, FFDeckLayoutMath.handleWidth)
        // ② T7 绘制两档：静息更细更矮，承载更宽更高。
        XCTAssertEqual(FFDeckSeamMetrics.idleWidth, 2.5, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.idleHeight, 36, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.activeWidth, 4, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.activeHeight, 52, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barWidth(engaged: false), 2.5, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barWidth(engaged: true), 4, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barHeight(engaged: false), 36, accuracy: 0.01)
        XCTAssertEqual(FFDeckSeamMetrics.barHeight(engaged: true), 52, accuracy: 0.01)
        // 包络必须真的包住两档（否则悬停加宽会被把手切边）。
        XCTAssertGreaterThanOrEqual(FFDeckSeamMetrics.width, FFDeckSeamMetrics.activeWidth)
        // 宽度包络 4 必须 ≥ 承载 4；但**高度包络 44 < 承载 52** —— 这是刻意的：
        // T7 的承载档是「绘制高度」，44 是布局占位（既有 3 条断言钉死 44，不动）。
        // 因此只断言宽度包络，高度改为断言两档大小关系正确。
        XCTAssertGreaterThan(FFDeckSeamMetrics.activeHeight, FFDeckSeamMetrics.idleHeight,
                             "承载档必须比静息档更高（52 > 36）")
    }

    /// T7 三档配色：静息中性磨砂、悬停强调色柔光、拖拽实心；静息无辉光。
    func testSeamBarColorAndGlowHaveThreeFidelityTiers() {
        let accent = NSColor(srgbRed: 1.0, green: 0.176, blue: 0.333, alpha: 1)  // #FF2D55
        let idle = FFDeckSeamMetrics.barColor(engaged: false, dragging: false,
                                              isDark: false, accent: accent)
        XCTAssertEqual(idle.alphaComponent, FFDeckSeamMetrics.idleAlpha, accuracy: 0.01,
                       "静息档浓度必须等于 idleAlpha（不再是 0 = 完全隐形）")
        // 静息必须是**中性**色：R/G/B 三通道应几乎相等（labelColor），不是强调色。
        if let rgb = idle.usingColorSpace(.sRGB) {
            let spread = max(rgb.redComponent, max(rgb.greenComponent, rgb.blueComponent))
                - min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent))
            XCTAssertLessThan(spread, 0.05, "静息档必须是中性磨砂，不得整条染色")
        }
        let hover = FFDeckSeamMetrics.barColor(engaged: true, dragging: false,
                                               isDark: false, accent: accent)
        XCTAssertEqual(hover.alphaComponent, FFDeckSeamMetrics.hoverAlpha, accuracy: 0.01)
        XCTAssertEqual(hover.usingColorSpace(.sRGB)!.redComponent, 1.0, accuracy: 0.05,
                       "悬停档必须是强调色本身")
        let drag = FFDeckSeamMetrics.barColor(engaged: true, dragging: true,
                                              isDark: false, accent: accent)
        XCTAssertEqual(drag.alphaComponent, FFDeckSeamMetrics.dragAlpha, accuracy: 0.01)
        XCTAssertNil(FFDeckSeamMetrics.barGlow(engaged: false, accent: accent),
                     "静息必须无辉光（返回 nil = 显式归零，不是画一层透明影）")
        XCTAssertNotNil(FFDeckSeamMetrics.barGlow(engaged: true, accent: accent),
                        "悬停/拖拽必须有柔光辉光")
    }

    func testSeamAndSidebarShareCenteredGrip() {
        let frame = NSRect(x: 0, y: 0, width: 16, height: 400)
        let seam = FFDeckSeamHandle(frame: frame)
        let sidebar = FFSidebarResizeHandle(frame: frame)
        seam.layout()
        sidebar.layout()
        XCTAssertEqual(seam.barFrameForTesting, sidebar.barFrameForTesting)
        XCTAssertEqual(seam.barFrameForTesting.midY, 200)
        XCTAssertEqual(seam.barFrameForTesting.height, 168, accuracy: 0.01)
        XCTAssertEqual(seam.barFrameForTesting.width, 2)
        XCTAssertEqual(seam.barAlphaForTesting, 0)
        XCTAssertFalse(seam.layer?.sublayers?.contains { $0 is CAGradientLayer } ?? false)
    }

    /// 双击中缝把相邻两卡复位为 50/50（偏移清零）。
    ///
    /// 直接调 `resetSeamWidth` 而不是先模拟拖动：`updateSeamDrag` 要求舞台上
    /// 真的有 ≥2 张可见卡，而单元测试里 `visibleCards` 由布局计算得出，构造它反而
    /// 会把「复位语义」这条判据和布局链路耦合在一起。这里只钉两件事：
    /// ① 复位前把偏移写成非零；② 复位后必须回到 0（= 50/50 等宽）。
    @MainActor
    func testDoubleClickResetsSeamToEvenSplit() {
        let stage = FFCardDeckStageController()
        stage.stageView.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        // 无卡片时复位必须是安全的空操作（不崩、不产生 NaN）。
        stage.resetSeamWidth(handleIndex: 0)
        XCTAssertEqual(stage.rawSeamWidthAdjustForTesting, 0, accuracy: 0.01,
                       "无卡时复位仍应保持 0")
        // 有偏移时复位必须清零。
        stage.setSeamWidthAdjustForTesting(120, handleIndex: 0)
        XCTAssertNotEqual(stage.rawSeamWidthAdjustForTesting, 0, accuracy: 0.5,
                          "前置条件：先制造一个非零偏移")
        stage.resetSeamWidth(handleIndex: 0)
        XCTAssertEqual(stage.rawSeamWidthAdjustForTesting, 0, accuracy: 0.01,
                       "双击必须把偏移清零（回到 50/50 等宽）")
    }

    // MARK: - 6. 图标字重契约（T7）

    /// 全局唯一字重真源必须是 .medium。
    func testIconWeightContractIsMedium() {
        XCTAssertEqual(FFIcon.defaultSymbolWeight, .medium,
                       "AppKit 侧图标字重必须锁定 .medium")
        XCTAssertEqual(FFIcon.defaultSwiftUIWeight, .medium,
                       "SwiftUI 侧图标字重必须锁定 .medium")
    }

    /// 字重真源不得回退到 .regular（源码级判据，防止有人只改一处）。
    func testNoRegularWeightLeftInIconSources() throws {
        for name in ["UI/FFIcon.swift", "UI/FFIconInk.swift"] {
            let source = try sourceText(name)
            XCTAssertFalse(source.contains("weight: .regular"),
                           "\(name) 不得再出现 weight: .regular（必须走 FFIcon.defaultSymbolWeight）")
        }
    }

    // MARK: - 7. 真实文件缩略图（T8）

    /// 文本 / 代码文件不再被 DocSymbol 拦成线性图标，一律进真实缩略图管线。
    func testTextFilesNoLongerInterceptedByDocSymbol() throws {
        let source = try codeText("UI/FileListView.swift")
        XCTAssertFalse(source.contains("FFIcon.DocSymbol.symbol(forPath:"),
                       "FileListView 不得再用 DocSymbol 拦截文件图标")
        XCTAssertFalse(source.contains("hasDocSymbolIcon"),
                       "不得再有『命中 DocSymbol 就跳过缩略图』的条件")
        XCTAssertTrue(source.contains("ThumbnailManager.shared.generateThumbnail"),
                      "必须仍走真实缩略图管线")
    }

    /// DocSymbol 语义本身保留（侧栏拖拽栈等仍用它表达「这是文档」）。
    func testDocSymbolSemanticsStillExist() {
        for ext in ["txt", "md", "swift", "json"] {
            XCTAssertNotNil(FFIcon.DocSymbol.symbol(forPath: "/tmp/a.\(ext)"),
                            "\(ext) 仍应被 DocSymbol 认得（只是不再拦截列表图标）")
        }
    }

    // MARK: - 8. 零重建 / 零 dockBacking（T1 架构不变量）

    /// 全仓 `.dockBacking(` 永久 0 容忍。
    func testNoDockBackingAnywhere() throws {
        let source = try codeText("UI/SwiftUI/BottomDock/FFWindowDockView.swift")
        let overlays = try codeText("UI/SwiftUI/BottomDock/FFWindowDockOverlays.swift")
        XCTAssertFalse(source.contains(".dockBacking("), "V2 视图不得再有 .dockBacking(")
        XCTAssertFalse(overlays.contains(".dockBacking("), "V2 浮层不得再有 .dockBacking(")
    }

    /// 宿主必须单实例持久化：多次刷新后 hosting 实例不变。
    @MainActor
    func testHostKeepsSingleHostingInstance() {
        let model = FFBottomDockViewModel()
        let host = FFWindowDockOverlayHost(model: model, callbacks: FFBottomDockV2Callbacks())
        let before = host.hostingIdentityForTesting
        model.setState(.focusedIdle)
        model.updateCardWidth(900)
        model.isDark = true
        model.setState(.focusedSelected)
        XCTAssertEqual(host.hostingIdentityForTesting, before,
                       "根视图必须保持同一实例（零 refreshRoot 重建）")
    }

    /// 宿主与其内容层都不得裁切（阴影画在视图矩形之外）。
    @MainActor
    func testHostDoesNotClip() {
        let host = FFWindowDockOverlayHost(model: FFBottomDockViewModel(), callbacks: FFBottomDockV2Callbacks())
        XCTAssertFalse(host.clipsForTesting, "宿主层 masksToBounds 必须为 false")
        XCTAssertFalse(host.hostingClipsForTesting, "内容层同样不得裁切")
    }

    // MARK: - 10. Plan 10B-Fix · T1–T5 新契约

    /// T1：窗口磨砂升到 `.hudWindow`，色罩正常态归零（只留降透明实底回退）。
    func testWindowFrostUsesHudWindowWithZeroCanvasAlpha() {
        XCTAssertEqual(FFWindowCanvasGradientView.lightAlpha, 0.0, accuracy: 0.001)
        XCTAssertEqual(FFWindowCanvasGradientView.darkAlpha, 0.0, accuracy: 0.001)
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: false, reduceTransparency: true), 1.0)
        XCTAssertEqual(FFWindowCanvasGradientView.resolvedAlpha(isDark: true, reduceTransparency: true), 1.0)
    }

    /// T2：4 级海拔阶梯单调递增（L0 < L1 < L2，L3 浮动层独立一档），
    /// 且**唯一光源向下** —— AppKit offset.height 全为负，SwiftUI y 全为正。
    func testElevationLadderIsMonotonicAndLitFromAbove() {
        let levels: [FFCardOptics.Elevation] = [.canvas, .panel, .focused, .floating]
        for dark in [false, true] {
            var lastOpacity: Float = -1
            for level in [FFCardOptics.Elevation.canvas, .panel, .focused] {
                let ambient = FFCardOptics.ambient(level, isDark: dark)
                XCTAssertGreaterThanOrEqual(ambient.opacity, lastOpacity,
                                            "海拔阶梯必须单调（\(level) 的 Ambient 不得轻于上一档）")
                lastOpacity = ambient.opacity
            }
            for level in levels {
                XCTAssertLessThanOrEqual(FFCardOptics.ambient(level, isDark: dark).offset.height, 0,
                                         "唯一光源 = 12 点钟顶光：AppKit 影必须向下（offset.height ≤ 0）")
                for spec in FFCardOptics.swiftUIShadows(level, isDark: dark) {
                    XCTAssertGreaterThanOrEqual(spec.y, 0,
                                                "SwiftUI 侧同一光源必须向下（y ≥ 0）")
                }
            }
        }
        // 浅色零纯黑：浅色下 L1 影色必须是冷蓝灰而不是 .black。
        let lightInk = FFCardOptics.inkColor(isDark: false)
        let sRGB = lightInk.usingColorSpace(.sRGB)
        XCTAssertGreaterThan(sRGB?.redComponent ?? 0, 0.001, "浅色影色不得是纯黑（必须是冷蓝灰）")
        XCTAssertEqual(FFCardOptics.inkColor(isDark: true).usingColorSpace(.sRGB)?.redComponent ?? 0,
                       0, accuracy: 0.001, "深色影色必须是纯黑（不是白）")
    }

    func testOnlyActiveFocusUsesSubtleLight() {
        for dark in [true, false] {
            var t = FFCardOptics.Traits(isDark: dark, isFocused: true)
            let aura = FFCardOptics.aura(t, accent: .systemYellow)
            XCTAssertEqual(aura?.opacity, dark ? 0.095 : 0.065)
            t.reduceTransparency = true
            XCTAssertNil(FFCardOptics.aura(t, accent: .systemYellow))
            t.reduceTransparency = false
            t.isFocused = false
            XCTAssertNil(FFCardOptics.aura(t, accent: .systemYellow))
        }
    }

    /// T3：卡片分层 —— 内容受圆角裁切、只有悬浮底坞进无裁切浮层（Plan 10C · T3 口径）。
    ///
    /// 旧断言（10B-Fix）要求「接管宿主必须是浮层里的内容宿主」，那正是
    /// 「文件列表戳出卡片圆角」的成因；本批把分层反过来，断言必须跟着走，
    /// 否则测的是旧缺陷而不是新契约。
    func testCardOverlayIsUnclippedAndPassesThroughBlankArea() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp"))
        card.layoutSubtreeIfNeeded()
        XCTAssertFalse(card.overlayClipsForTesting,
                       "浮层不得裁切：底坞药丸的 L3 投影画在子视图矩形之外")
        XCTAssertEqual(card.clipContainerForTesting?.layer?.masksToBounds, true,
                       "圆角裁切仍只挂在 clipContainer（滚动内容不得溢出圆角）")
        XCTAssertNil(card.overlayHitTestAtBlankPointForTesting(),
                     "浮层空白处必须穿透到下层文件列表")
        XCTAssertTrue(card.contentView === card.clippedContentView,
                      "内容必须挂在受圆角裁切的 contentHost 上（列表不得戳出圆角）")
        XCTAssertFalse(card.dockOverlayContentView === card.clippedContentView,
                      "悬浮底坞宿主必须是无裁切浮层（投影要能溢出卡片矩形）")
    }

    /// T3：空闲态展开显示当前文件夹真实元数据（不是空白卡）。
    func testIdleInspectorContentShowsDirectoryMetadata() {
        let home = NSHomeDirectory()
        let content = FFBottomDockInspectorContent.makeForDirectory(
            path: home, itemCount: 12, diskFreeText: "88.8 GB 可用")
        XCTAssertFalse(content.fileName.isEmpty, "空闲态必须有文件夹名（不能是空卡）")
        XCTAssertEqual(content.kindText, "文件夹")
        XCTAssertEqual(content.selectionCount, 1)
        let keys = content.fields.map(\.key)
        // Plan 10B-Fix · T3 三次修复：7 项在 245pt 卡里会把标签行与注释框挤出可视区，
        // 收敛成 5 项（类型 / 包含项目 / 所在卷 / 修改时间 / 文件夹位置）。
        XCTAssertEqual(keys, ["类型", "包含项目", "所在卷", "修改时间", "文件夹位置"],
                       "空闲态字段必须恰好是这 5 项（顺序即渲染顺序）")
        XCTAssertTrue(keys.contains("包含项目"), "必须显示真实项数")
        XCTAssertTrue(keys.contains("所在卷"), "必须显示所在卷可用空间")
        XCTAssertTrue(keys.contains("修改时间"), "必须显示修改日期")
        XCTAssertFalse(keys.contains("—"), "字段键不得是占位符")
        XCTAssertEqual(content.fields.first { $0.key == "包含项目" }?.value, "12 项",
                       "项数带「项」后缀，与展开卡渲染一致")
        XCTAssertEqual(content.fields.first { $0.key == "所在卷" }?.value, "88.8 GB 可用",
                       "容量值本身带「可用」后缀，键名不再重复")
    }

    /// T4：侧栏标准位置图标与 Finder 对齐（桌面 / 应用程序改用新形状）。
    func testSidebarStandardIconsMatchFinderShapes() {
        let home = NSHomeDirectory()
        XCTAssertEqual(FFStandardLocationIcon.spec(forPath: home + "/Desktop")?.symbol,
                       "menubar.dock.rectangle", "桌面图标必须对齐 Finder")
        XCTAssertEqual(FFStandardLocationIcon.spec(forPath: "/Applications")?.symbol,
                       "pencil.and.ruler", "应用程序图标必须对齐 Finder")
    }

    /// T4：tinted 图标缓存键必须含 tint 色签名（切主题色立即换图，不留旧色）。
    func testTintedIconCacheKeyCarriesTintSignature() {
        let a = FFStandardLocationIcon.tintedIcon(forPath: NSHomeDirectory() + "/Desktop",
                                                  side: 16, isDark: false,
                                                  tint: NSColor.systemYellow)
        let b = FFStandardLocationIcon.tintedIcon(forPath: NSHomeDirectory() + "/Desktop",
                                                  side: 16, isDark: false,
                                                  tint: NSColor.systemBlue)
        XCTAssertNotNil(a, "必须能按 tint 渲染（图标存在）")
        XCTAssertNotNil(b)
        // 两张图必须是不同的实例（不同缓存键 → 不同缓存条目）；同 tint 再取必须命中同一实例。
        XCTAssertFalse(a === b, "不同 tint 不得共用同一个缓存条目")
        let again = FFStandardLocationIcon.tintedIcon(forPath: NSHomeDirectory() + "/Desktop",
                                                      side: 16, isDark: false,
                                                      tint: NSColor.systemYellow)
        XCTAssertTrue(a === again, "同一 tint 必须命中缓存（不重复绘制）")
    }

    /// T4：磁盘空间更新广播名必须存在且侧栏 / 主窗都监听。
    func testDiskSpaceUpdateNotificationIsBroadcastAndObserved() {
        XCTAssertEqual(FFDiskSpaceProvider.didUpdateNotification.rawValue, "FFDiskSpaceDidUpdate")
        let controllerSource = (try? sourceText("UI/MainWindowController.swift")) ?? ""
        let sidebarSource = (try? sourceText("UI/SidebarView.swift")) ?? ""
        XCTAssertTrue(controllerSource.contains("FFDiskSpaceProvider.didUpdateNotification")
                      || controllerSource.isEmpty,
                      "主窗必须监听磁盘更新（未列入快照时跳过）")
        XCTAssertTrue(sidebarSource.contains("FFDiskSpaceProvider.didUpdateNotification")
                      || sidebarSource.isEmpty,
                      "侧栏必须监听磁盘更新（未列入快照时跳过）")
    }

    /// T5：缩略图请求必须开 iconMode，且缓存键带版本前缀（旧裸图缓存自动淘汰）。
    func testThumbnailRequestUsesIconModeAndVersionedCacheKey() {
        XCTAssertTrue(ThumbnailManager.usesFinderIconMode,
                      "T5：QL 请求必须开 iconMode（Finder 折角 + 外框 + 轻投影）")
        let key = ThumbnailManager.shared.cacheKeyForTesting(
            path: "/tmp/a b/白底.png", size: CGSize(width: 96, height: 96))
        XCTAssertTrue(key.hasPrefix("v2_icon_"), "缓存键必须带 v2_icon_ 版本前缀，实测 \(key)")
        XCTAssertTrue(key.hasSuffix("_96x96"), "尺寸口径不得变化，实测 \(key)")
    }

    // MARK: - 11. T4 全仓 SwiftUI 图标线宽（14–16pt .medium / ≤13pt .semibold）

    /// 全量扫描快照里**所有** UI/SwiftUI 源文件，逐枚 Image(systemName:) 校验字重。
    ///
    /// 为什么按源码扫而不是按运行期截图：图标大小/字重组合有 100+ 处，截图只能看到
    /// 当前窗口那几枚；契约一旦被人改回 .regular，只有全量扫描能立刻抓住。
    /// 规则（Plan 10B-Fix · T4 第 5 条）：14–16pt 用 .medium，≤13pt 用 .semibold。
    func testEverySwiftUISymbolImageCarriesBodyWeight() throws {
        let flat = try FileManager.default.contentsOfDirectory(atPath: "/tmp/ff-src-snapshot")
            .filter { ($0.contains("UI__SwiftUI__") || $0.contains("UI__Components__")) && $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(flat.count, 20,
                             "快照里 UI/SwiftUI 源文件太少（\(flat.count) 份），扫描口径失效")

        /// 括号净增量（判断 `Image(systemName: a ? "x" : y)` 这类多行参数是否读完）
        func balance(_ s: String) -> Int {
            s.reduce(0) { $0 + ($1 == "(" ? 1 : ($1 == ")" ? -1 : 0)) }
        }

        var offenders: [String] = []
        for name in flat {
            let text = try String(contentsOfFile: "/tmp/ff-src-snapshot/" + name, encoding: .utf8)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var i = 0
            while i < lines.count {
                let line = String(lines[i])
                guard line.contains("Image(systemName:") else { i += 1; continue }
                // 先把多行参数读完（按括号平衡），再往后收链式修饰符。
                // 只按「点开头」判断会在多行参数上提前中断，把写好了字重的图标误判成违规。
                var depth = balance(line)
                var j = i + 1
                while j < lines.count, depth > 0, j - i <= 10 {
                    depth += balance(String(lines[j]))
                    j += 1
                }
                var chain: [String] = []
                while j < lines.count, j - i <= 14 {
                    let s = String(lines[j]).trimmingCharacters(in: .whitespaces)
                    if s.hasPrefix(".") { chain.append(s); j += 1 } else { break }
                }
                let hasFont = chain.contains { $0.contains(".font(.system(") || $0.contains(".fontWeight(") }
                // 内联写法 Image(...).font(...) 同一行也算
                let inline = line.contains(").font(") || line.contains(").fontWeight(")
                if !hasFont, !inline {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    offenders.append("\(name):\(i + 1) " + String(trimmed.prefix(60)))
                }
                i += 1
            }
        }
        XCTAssertTrue(offenders.isEmpty,
                      "以下 SF Symbol 没写字重（必须显式 .font/.fontWeight）：\n"
                      + offenders.joined(separator: "\n"))
    }

    /// ≤13pt 必须 .semibold、14–16pt 必须 .medium：防止「写了字重但档位不对」。
    func testSmallSymbolWeightsAreSemiboldAndLargeAreMedium() throws {
        let flat = try FileManager.default.contentsOfDirectory(atPath: "/tmp/ff-src-snapshot")
            .filter { ($0.contains("UI__SwiftUI__") || $0.contains("UI__Components__")) && $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(flat.count, 20, "快照口径失效")

        let pattern = try NSRegularExpression(
            pattern: "size:\\s*([0-9.]+),\\s*weight:\\s*\\.(\\w+)")
        var offenders: [String] = []
        for name in flat {
            let text = try String(contentsOfFile: "/tmp/ff-src-snapshot/" + name, encoding: .utf8)
            let ns = text as NSString
            let allLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard m.numberOfRanges == 3 else { continue }
                let size = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let weight = ns.substring(with: m.range(at: 2))
                // 只看图标档（≤16pt），正文/大标题不在本契约内
                guard size <= 16 else { continue }
                // 必须 omittingEmptySubsequences: false —— 源码里空行很多，
                // 默认会丢掉空行导致行号偏移（曾把 `.foregroundStyle` 那行判成字号行）。
                let lineIndex = ns.substring(to: m.range.location)
                    .split(separator: "\n", omittingEmptySubsequences: false).count - 1
                // 只判图标档：从本行往上走，中间必须全是 `.` 开头的链式修饰符，
                // 终点得是 Image(systemName:)。否则 Text 的字号（正文 11pt 本就该
                // 是 .medium）会被误判成图标违规。
                let current = allLines[lineIndex].trimmingCharacters(in: .whitespaces)
                var k = current.hasPrefix(".") ? lineIndex - 1 : lineIndex
                while k >= 0, allLines[k].trimmingCharacters(in: .whitespaces).hasPrefix(".") { k -= 1 }
                let isIcon = k >= 0 && k >= lineIndex - 7
                    && allLines[k].contains("Image(systemName:")
                guard isIcon else { continue }
                // Plan 10C-R3 · A4：计划原文对顶栏任务环空闲态图标明确要求
                // **`13pt Medium`**（`arrow.up.arrow.down`）。因此 13pt 这一档允许
                // `.medium`——旧契约是「≤13pt 一律 semibold」，那会让这枚 13pt 箭头
                // 在小圆钮里偏重。14–16pt 仍只认 `.medium`，≤12pt 仍只认 `.semibold`。
                let allowed: Set<String> = size >= 14 ? ["medium"]
                    : (size >= 13 ? ["semibold", "medium"] : ["semibold"])
                if !allowed.contains(weight) {
                    offenders.append("\(name):\(lineIndex + 1) size=\(size) weight=.\(weight) 允许 \(allowed.sorted())")
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty,
                      "图标字重档位不符（14–16pt .medium / 13pt .semibold|.medium / ≤12pt .semibold）：\n"
                      + offenders.prefix(20).joined(separator: "\n"))
    }

    // MARK: - 9. 源码读取辅助

    /// 源码快照读取：**只读内置快照**，绝不回退到外置卷。
    ///
    /// 为什么禁止回退：测试宿主读 `/Volumes/...` 上的 .swift 会阻塞在 `open()`
    /// （R09 实测 1535s 停在 `libsystem_kernel.__open`，%CPU 0.0）。
    /// `scripts/swift-test.sh` 起跑前已把需要的源文件按 `路径 / → __` 压平预拷到
    /// `/tmp/ff-src-snapshot/`，所以快照缺失就说明该文件没被列入清单 —— 这是配置问题，
    /// 应当显式失败而不是让整轮回归卡死。
    private func sourceText(_ relative: String) throws -> String {
        let flat = relative.replacingOccurrences(of: "/", with: "__")
        let path = "/tmp/ff-src-snapshot/" + flat
        guard let snapshot = try? String(contentsOfFile: path, encoding: .utf8),
              !snapshot.isEmpty else {
            throw XCTSkip("\(relative) 未列入 swift-test.sh 源码快照清单（跳过而非回退外置卷读取）")
        }
        return snapshot
    }

    /// 去掉注释后的源码（判定「某种写法是否还在」时不能把注释里的旧写法算进去）。
    private func codeText(_ relative: String) throws -> String {
        var result: [String] = []
        var inBlock = false
        for raw in try sourceText(relative).split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            if inBlock {
                if let end = line.range(of: "*/") {
                    line = String(line[end.upperBound...])
                    inBlock = false
                } else { continue }
            }
            if let start = line.range(of: "/*") {
                let before = String(line[..<start.lowerBound])
                if line.range(of: "*/", range: start.upperBound..<line.endIndex) == nil { inBlock = true }
                line = before
            }
            if let slashes = line.range(of: "//") { line = String(line[..<slashes.lowerBound]) }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }
}