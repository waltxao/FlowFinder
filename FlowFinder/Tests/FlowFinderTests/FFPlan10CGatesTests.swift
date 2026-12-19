import AppKit
import SwiftUI
import XCTest
import Defaults
@testable import FlowFinder

/// Plan 10C · Batch 1 专项门禁：T1 响应式强调色 + T2 焦点单源 + T3 底坞脱裁切 + T4 A 形图标。
///
/// 为什么单独一个类：这四条都是「真机看得见、编译期完全静默」的缺陷，
/// 必须各有至少一条**结构契约**断言把它们钉死，否则下一次重构会悄悄回退。
final class FFPlan10CGatesTests: XCTestCase {

    // MARK: - T1 · 响应式强调色真源

    /// 真源必须单调推进：切色后 revision 必须变，视图才会重算。
    @MainActor
    func testAccentStoreAdvancesRevisionOnEverySet() {
        let store = FFAccentStore.shared
        let before = store.revision
        let originalHex = store.hex
        defer { store.apply(hex: originalHex) }
        store.apply(hex: "#ff375f")
        XCTAssertGreaterThan(store.revision, before, "切色必须推进 revision（否则 SwiftUI 不重算）")
        XCTAssertEqual(store.hex, "#ff375f")
        store.apply(hex: "#ffd60a")
        XCTAssertGreaterThan(store.revision, before + 1, "第二次切色仍必须推进")
    }

    /// `FFAccent.set(hex:)` 必须把新色同步进真源 —— 只写 UserDefaults 不够。
    @MainActor
    func testAccentSetFeedsReactiveStore() {
        let suiteName = "FFPlan10CGatesSuite"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let before = FFAccentStore.shared.revision
        FFAccent.set(hex: "#30d158", defaults: defaults)
        XCTAssertEqual(FFAccentStore.shared.hex, "#30d158",
                       "set(hex:) 必须同步推进 FFAccentStore")
        XCTAssertGreaterThan(FFAccentStore.shared.revision, before)
        FFAccent.set(hex: FFAccent.resolvedHex(forStoredHex: Defaults[.accentHex]))
    }

    /// Plan 10C-R2 · B2：预设色表改为「高纯度 macOS 系统自适应色，命中即原色直出」。
    ///
    /// 旧断言要求 8 色全部 ≥3.0:1，那正是把橙/黄/绿压成脏泥的根因。
    /// 新口径（与 `AGENTS.md §2.5` 的「HIG 清透色表」一致）：
    ///   · **图标**（minContrast ≤ 3.0）→ 预设命中即原色，不压暗；
    ///   · **正文小字**（minContrast ≥ 4.5）→ 才走收敛路径，必须过 4.5:1。
    /// 因此这里分两条断言，而不是统一按 3.0 卡原色。
    func testPresetPaletteReturnsPureColorForIcons() {
        let light = NSAppearance(named: .aqua)
        let surface = FFAccent.inkSurface(for: light)
        // 浅色档（B2 新表）。
        let pairs: [(String, String)] = [("#0088ff", "#0088FF"), ("#ff2d55", "#FF2D55"),
                                         ("#ff9500", "#FF9500"), ("#ffcc00", "#FFCC00"),
                                         ("#34c759", "#34C759"), ("#af52de", "#AF52DE"),
                                         ("#ff3b30", "#FF3B30"), ("#5856d6", "#5856D6"),
                                         ("#8e8e93", "#8E8E93")]
        for (input, expected) in pairs {
            guard let base = NSColor(hex: input) else { XCTFail("\(input) 无法解析"); continue }
            guard let want = NSColor(hex: expected)?.usingColorSpace(.sRGB) else {
                XCTFail("\(expected) 无法解析"); continue
            }
            let icon = FFAccent.readableForeground(from: base, for: light, minContrast: 3.0)
            // 用三通道逐一比对（不比字符串：hex 大小写 / 缩写会造成假红）。
            guard let got = icon.usingColorSpace(.sRGB) else { continue }
            XCTAssertEqual(got.redComponent, want.redComponent, accuracy: 0.02,
                           "\(input)：图标档 R 必须原色直出")
            XCTAssertEqual(got.greenComponent, want.greenComponent, accuracy: 0.02,
                           "\(input)：图标档 G 必须原色直出")
            XCTAssertEqual(got.blueComponent, want.blueComponent, accuracy: 0.02,
                           "\(input)：图标档 B 必须原色直出")
            XCTAssertGreaterThanOrEqual(FFAccent.contrastRatio(icon, surface), 1.4,
                                        "\(input)：原色至少要有可辨识度（≥1.4:1）")
        }
    }

    /// 正文小字档（minContrast ≥ 4.5）必须真的收敛到达标，且不失去色相。
    func testPresetPaletteConvergesForSmallText() {
        let light = NSAppearance(named: .aqua)
        let surface = FFAccent.inkSurface(for: light)
        for hex in ["#ff9500", "#ffcc00", "#34c759", "#ff2d55", "#0088ff"] {
            guard let base = NSColor(hex: hex) else { continue }
            let text = FFAccent.readableForeground(from: base, for: light, minContrast: 4.5)
            let ratio = FFAccent.contrastRatio(text, surface)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(hex) 正文档必须过 4.5:1，实测 \(ratio)")
            // 不得压成纯灰：红绿蓝三通道不该完全相等。
            let rgb = text.usingColorSpace(.sRGB)!
            let spread = max(rgb.redComponent, max(rgb.greenComponent, rgb.blueComponent))
                - min(rgb.redComponent, min(rgb.greenComponent, rgb.blueComponent))
            XCTAssertGreaterThan(spread, 0.02, "\(hex) 收敛后不得是纯灰（色相必须保住）")
        }
    }

    /// Plan 10C-R2 · B1：`appearance == nil` 必须回退 `NSApp?.effectiveAppearance`。
    /// 旧实现把 nil 一律当浅色，深色模式下会拿到浅色泥色。
    @MainActor
    func testNilAppearanceFallsBackToAppEffectiveAppearance() {
        let previous = NSApp.appearance
        defer { NSApp.appearance = previous }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        guard let darkInk = FFAccent.inkSurface(for: nil).usingColorSpace(.sRGB) else {
            return XCTFail("深色 ink 表面解析失败")
        }
        // 深色 ink 表面是 #1C212C（0.110/0.129/0.173）。
        XCTAssertEqual(darkInk.redComponent, 0.110, accuracy: 0.02,
                       "nil 必须回退深色外观（否则会误用浅色白底）")
        NSApp.appearance = NSAppearance(named: .aqua)
        guard let lightInk = FFAccent.inkSurface(for: nil).usingColorSpace(.sRGB) else { return }
        XCTAssertEqual(lightInk.redComponent, 1.0, accuracy: 0.02, "浅色下应回退纯白")
    }

    /// 黄 / 橙 / 绿在**图标档**不被压暗 → 饱和度必须是原色级别。
    func testWarmPresetsKeepSaturation() {
        let light = NSAppearance(named: .aqua)
        for hex in ["#ffcc00", "#ff9500", "#34c759"] {
            guard let base = NSColor(hex: hex) else { continue }
            let readable = FFAccent.readableForeground(from: base, for: light, minContrast: 3.0)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            readable.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
            // macOS 系统色的**自身**饱和度并不都是 1（`#34c759` 实测 ≈0.74、
            // `#ffcc00` ≈1.0、`#ff9500` ≈1.0）。判据是「没有被压暗表再砍一刀」——
            // 旧压暗表把绿砍到 `#1e9e34`（s≈0.74 但 b 从 1.0 掉到 0.79）。
            // 因此断言「饱和度 ≥ 原色饱和度 − 0.02」比钉死 0.9 更准确。
            guard let src = NSColor(hex: hex)?.usingColorSpace(.sRGB) else { continue }
            var sh: CGFloat = 0, ss: CGFloat = 0, sb: CGFloat = 0
            src.getHue(&sh, saturation: &ss, brightness: &sb, alpha: nil)
            XCTAssertGreaterThanOrEqual(s, ss - 0.02,
                                        "\(hex) 图标档必须原色直出（饱和度不得低于原色 \(ss)），实测 \(s)")
        }
    }

    // MARK: - T2 · 焦点链单源化

    /// `activatePane(slot:)` 必须经 `applyCardFocus` 这唯一收口（源码级结构契约）。
    func testActivatePaneRoutesThroughSingleFocusEntry() throws {
        let text = try sourceText("UI/MainWindowController+PaneSlots.swift")
        XCTAssertTrue(text.contains("applyCardFocus(cardID:"),
                      "activatePane 必须调用 applyCardFocus，否则卡头焦点框与底坞焦点态会卡死在旧卡")
        XCTAssertTrue(text.contains("isApplyingPaneFocus"),
                      "必须有防重入闸（applyCardFocus → selectTab → onActivatePane 会递归）")
        XCTAssertTrue(text.contains("func renderedCardID(slot: Int)"),
                      "必须有「槽位 → 此刻渲染的卡」的反查")
    }

    /// 焦点描边宽度 1.5pt、透明度 0.62 / 0.58。
    func testFocusBorderIsReadable() {
        var traits = FFCardOptics.Traits(isDark: false, isFocused: true)
        traits.isWindowActive = true
        let light = FFCardOptics.border(traits, accent: .systemPink)
        XCTAssertEqual(light.width, 1.5, accuracy: 0.001, "焦点描边必须 1.5pt")
        XCTAssertEqual(light.color.alphaComponent, 0.62, accuracy: 0.01, "浅色焦点描边 alpha 必须 0.62")
        var darkTraits = FFCardOptics.Traits(isDark: true, isFocused: true)
        darkTraits.isWindowActive = true
        XCTAssertEqual(FFCardOptics.border(darkTraits, accent: .systemPink).color.alphaComponent,
                       0.58, accuracy: 0.01, "深色焦点描边 alpha 必须 0.58")
    }

    // MARK: - T3 · 底坞原生 Liquid Glass（Plan 10C-R2 重写：零自绘投影）

    /// 底坞不得再有任何自绘投影：窗口级底坞三个文件的可执行代码里
    /// `.shadow(` 与 `shadowPath` 必须为 0（注释里提到历史不算）。
    ///
    /// 为什么这条取代了旧的「影子必须朝下」断言：Plan 10C-R2 · A1 按要求彻底删除了
    /// `FFDockShadowPlateView` / `FFGlassShadowUnderlay` / `FFGlassShadowLayerView`
    /// 整套 CoreAnimation 双层阴影，改由 `GlassEffectContainer` + 原生 `.glassEffect`
    /// 自带的光学层次承担 —— 既然不存在自绘投影，方向断言就没有对象了。
    func testDockHasNoHandRolledShadow() throws {
        for rel in ["UI/SwiftUI/BottomDock/FFWindowDockView.swift",
                    "UI/SwiftUI/BottomDock/FFWindowDockOverlays.swift",
                    "UI/Window/FFWindowDockOverlayHost.swift"] {
            let code = try codeText(rel)
            XCTAssertFalse(code.contains(".shadow("),
                           "\(rel) 不得再挂 SwiftUI .shadow(（玻璃会把它 mask 平）")
            XCTAssertFalse(code.contains("shadowPath"),
                           "\(rel) 不得再写 shadowPath（自研双层阴影已整体删除）")
            XCTAssertFalse(code.contains("CADisplayLink"),
                           "\(rel) 不得再挂 CADisplayLink（补丁链已删除）")
            XCTAssertFalse(code.contains("settleDelay"),
                           "\(rel) 不得再有 settleDelay 终态兜底（补丁链已删除）")
        }
    }

    /// 底坞必须是**单个** `GlassEffectContainer(spacing: 4)` + 单个 `@Namespace`，
    /// 且每个玻璃件都带稳定 `glassEffectID`（走系统原生 morph 过渡）。
    func testDockUsesSingleGlassContainerAndStableIDs() throws {
        let view = try codeText("UI/SwiftUI/BottomDock/FFWindowDockView.swift")
        let containerCount = view.components(separatedBy: "GlassEffectContainer(").count - 1
        XCTAssertEqual(containerCount, 1,
                       "底坞必须只有一个 GlassEffectContainer（旧实现每态各一个）；实测 \(containerCount)")
        XCTAssertTrue(view.contains("GlassEffectContainer(spacing: FFUnifiedDockSurface.glassContainerSpacing)"),
                      "容器 spacing 必须走单一真源 glassContainerSpacing（= 4）")
        let namespaceCount = view.components(separatedBy: "@Namespace").count - 1
        XCTAssertEqual(namespaceCount, 1, "必须只有一个 @Namespace；实测 \(namespaceCount)")
        XCTAssertTrue(view.contains("glassEffectID("), "必须使用 glassEffectID 做 morph")
        XCTAssertTrue(view.contains("FFDockGlassUnitID"),
                      "玻璃件 id 必须来自单一枚举（拒绝散落字符串）")
        XCTAssertTrue(view.contains(".regular.interactive()"),
                      "必须用原生 .regular.interactive() 玻璃规格")
    }

    /// A4：展开卡按内容长高（`expandedHeight(forContent:)` 是唯一几何真源）。
    @MainActor
    func testExpandedDockHeightFollowsContent() {
        let bare = FFBottomDockInspectorContent()
        let required = FFBottomDockInspectorMetrics.requiredHeight(forWidth: 520,
                                                                   content: bare,
                                                                   thumbEdge: 84)
        let base = FFUnifiedDockMetrics.expandedHeight(forContent: bare,
                                                      cardWidth: 520,
                                                      thumbEdge: 84,
                                                      available: 0)
        // P2-5：空内容按真实需求收紧（79 固定框 + 139 右列需求 = 218），不再强制兜底 245。
        XCTAssertEqual(required, 218, accuracy: 0.01, "空内容真实需求高度应为 218pt")
        XCTAssertEqual(base, required, accuracy: 0.01,
                       "展开高度必须等于内容真实需求（与 requiredHeight 同源）")
        XCTAssertLessThan(base, FFDockLayoutContract.expandedHeight,
                          "空内容不得再被 245pt 强制下限撑高")
        // available 很小时必须夹到 available（面板塞不下是物理事实）。
        let clamped = FFUnifiedDockMetrics.expandedHeight(forContent: bare,
                                                          cardWidth: 520,
                                                          thumbEdge: 84,
                                                          available: 180)
        XCTAssertLessThanOrEqual(clamped, 180.001, "available 必须作为硬上限")
        // 内容增高（字段增多）→ 高度必须随之真实增高；超过旧 245 基线时也不再被裁成 245。
        var rich = bare
        rich.fields = (0..<8).map { FFInspectorField(id: "f\($0)", key: "键\($0)", value: "值\($0)") }
        let richRequired = FFBottomDockInspectorMetrics.requiredHeight(forWidth: 520,
                                                                        content: rich,
                                                                        thumbEdge: 84)
        let tall = FFUnifiedDockMetrics.expandedHeight(forContent: rich,
                                                       cardWidth: 520,
                                                       thumbEdge: 84,
                                                       available: 0)
        XCTAssertEqual(tall, richRequired, accuracy: 0.01,
                       "字段增多时高度必须等于新的真实需求")
        XCTAssertGreaterThan(tall, base, "内容增多时展开卡必须随之增高")
        XCTAssertGreaterThan(tall, FFDockLayoutContract.expandedHeight,
                             "内容足够多时允许超过旧 245 基线（自适应撑开而非截断）")
        XCTAssertLessThanOrEqual(tall, FFDockLayoutContract.expandedHeightMax,
                                 "超过 360 时由上限兜住，内部滚动承接")
    }

    /// 三处旧补丁必须已彻底删除（源码级 0 容忍；Plan 10C-R2 口径）。
    func testLegacyPatchesAreGone() throws {
        let view = try codeText("UI/SwiftUI/BottomDock/FFWindowDockView.swift")
        XCTAssertFalse(view.contains("padding(-reach)"),
                       "旧补丁②：padding(reach)→padding(-reach) 不能留在代码里")
        XCTAssertFalse(view.contains("backingReach"),
                       "旧补丁②：reach 外扩概念必须整体消失")
        let overlays = try codeText("UI/SwiftUI/BottomDock/FFWindowDockOverlays.swift")
        XCTAssertFalse(overlays.contains("height: -spec.offset.height"),
                       "旧补丁①：无条件双重取反必须删除")
        XCTAssertFalse(overlays.contains("FFDockShadowPlateView"),
                       "旧补丁①：宿主投影背板必须整体删除")
    }

    /// 卡片分层：内容在受裁切宿主、底坞在无裁切浮层。
    @MainActor
    func testContentIsClippedAndDockOverlayIsNot() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp"))
        card.layoutSubtreeIfNeeded()
        XCTAssertTrue(card.contentView === card.clippedContentView,
                      "内容必须挂在受圆角裁切的 contentHost 上")
        XCTAssertFalse(card.dockOverlayContentView === card.clippedContentView,
                       "底坞宿主必须是无裁切浮层")
        XCTAssertEqual(card.clipContainerForTesting?.layer?.masksToBounds, true)
        XCTAssertFalse(card.overlayClipsForTesting)
    }

    /// 搬迁器：搬进/搬回必须可逆，且约束引用随父视图切换。
    // MARK: - T4 · 应用程序 A 形图标与 SMB 分组

    /// A 形图标是**模板**图（自动跟随强调色），且墨迹盒严格落在目标边长内。
    func testApplicationsAFrameIsTemplatedAndBounded() {
        let image = FFStandardLocationIcon.applicationsAFrameImage(pointSize: 16)
        XCTAssertTrue(image.isTemplate, "A 形图标必须是模板图（自动跟随强调色）")
        XCTAssertEqual(image.size.width, 16, accuracy: 0.01)
        let path = FFStandardLocationIcon.applicationsAFramePath(
            in: NSRect(x: 0, y: 0, width: 16, height: 16))
        let box = path.bounds
        // 描边是 1.4pt 圆端头，按路径中心线外扩半个线宽后必须仍落在 16pt 边长内。
        let halfLine: CGFloat = 1.4 / 2
        XCTAssertGreaterThanOrEqual(box.minX - halfLine, -0.001,
                                    "左沿含圆端头不得越界；实测 \(box.minX - halfLine)")
        XCTAssertLessThanOrEqual(box.maxX + halfLine, 16.0001,
                                 "右沿含圆端头不得越界；实测 \(box.maxX + halfLine)")
        XCTAssertGreaterThan(box.height, 8, "A 形必须撑起足够的字架高度")
        // Plan 10C-R2 · C：横梁 y = 0.33（从底算），必须落在字架下三分之一。
        XCTAssertLessThan(box.minY + box.height * 0.33, box.midY,
                          "横梁必须低于中线（A 形才有足够尖顶）")
    }

    /// 应用程序的 spec 必须走自绘。
    func testApplicationsSpecUsesCustomDrawing() {
        let spec = FFStandardLocationIcon.spec(forPath: "/Applications")
        XCTAssertEqual(spec?.customDrawing, .applicationsAFrame,
                       "应用程序必须走自绘 A 形笔尺")
    }

    /// 设置页 networkSection 必须两块子卡同构（都在 settingsGroup 里）。
    func testNetworkSectionUsesUniformGroups() throws {
        let text = try sourceText("UI/SwiftUI/FFSettingsCardSwiftUIView.swift")
        XCTAssertTrue(text.contains("settingsGroup(\"连接参数\")"),
                      "「连接参数」必须走 settingsGroup")
        XCTAssertTrue(text.contains("settingsGroup(\"SMB 网络共享\")"),
                      "「SMB 网络共享」必须走同一个 settingsGroup（左右边线才对齐）")
    }

    /// 内嵌设置卡时必须关掉 SMB 面板自己的标题与 20pt 外边距。
    func testSMBPanelDropsOwnHeaderWhenEmbedded() throws {
        let view = try sourceText("UI/SwiftUI/FFSMBManagerPanelView.swift")
        XCTAssertTrue(view.contains("showsOwnHeader = false"),
                      "内嵌时必须关掉面板自带标题（否则两张子卡左沿错位）")
        let panel = try sourceText("UI/SMBManagerPanel.swift")
        XCTAssertTrue(panel.contains("applyHeaderVisibility"),
                      "面板必须有标题态 / 内嵌态两套互斥条款")
        // Plan 10C-R2 · D：「就绪」行左沿必须与「已连接服务器」像素级对齐 ——
        // 根因是行内 14+6pt 的进度指示器恒占位，故内嵌 + 静止时文字直接贴 0。
        XCTAssertTrue(panel.contains("applyStatusRowAlignment"),
                      "必须有状态行左沿对齐的唯一出口")
        XCTAssertTrue(panel.contains("statusLabelLeadingToRow"),
                      "必须有「文字贴行首」的约束（内嵌态用）")
    }

    // MARK: - 源码读取

    /// 读源码：先走 `swift-test.sh` 预拷的内置快照（常规路径），
    /// 快照里没有该文件时回退到仓库真实路径。
    ///
    /// 为什么允许回退：本类新增的文件（`FFPlan10CGatesTests` 等）与 10C 新改的文件
    /// 可能还没进快照清单，而聚焦单跑根本不执行快照步骤 —— 若一律 skip，
    /// 这些**结构契约断言**就等于不存在。回退只读单个小文件，不是遍历目录。
    private func sourceText(_ relative: String) throws -> String {
        let flat = relative.replacingOccurrences(of: "/", with: "__")
        let snapshotPath = "/tmp/ff-src-snapshot/" + flat
        if let snapshot = try? String(contentsOfFile: snapshotPath, encoding: .utf8),
           !snapshot.isEmpty {
            return snapshot
        }
        let repo = repoRoot.appendingPathComponent("FlowFinder/" + relative)
        guard let text = try? String(contentsOf: repo, encoding: .utf8), !text.isEmpty else {
            throw XCTSkip("\(relative) 既不在快照里也不在仓库里")
        }
        return text
    }

    /// 仓库根（由本文件路径上溯：Tests/FlowFinderTests → Tests → FlowFinder → repo）。
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // FlowFinderTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // FlowFinder（.xcodeproj 所在目录）
            .deletingLastPathComponent()   // 仓库根
    }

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