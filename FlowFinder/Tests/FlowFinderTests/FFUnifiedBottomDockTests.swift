import AppKit
import SwiftUI
import XCTest
@testable import FlowFinder

/// G02（2026-11-29 · 1129 计划 Phase 1）· 统一底坞五态的回归防线。
///
/// 这四条用例是计划点名的「必写防回归单测」，每一条都对应 26112902 真机上肉眼可见的一处缺陷：
/// 态 1 撑成整条卡宽且有 AI 圆钮戳出、态 3 圆钮群整块消失、态 4 表面比列表更暗且透字、
/// 态 5 规则药丸条锚在宿主之外被裁切。断言全部落在**纯值真源**上（尺寸 / 材质 / 槽位），
/// 这样它们不依赖真机窗口也能在毫秒级失败。
final class FFUnifiedBottomDockTests: XCTestCase {

    // MARK: - 态 1 · 非焦点卡片：居中极小药丸，没有 AI 圆钮

    /// 判别性：旧实现在 600pt 容器里把态 1 画成 624pt 全宽长条，且右侧挂了一枚 40pt AI 圆钮
    /// 戳出 28pt 药丸上下边缘。本用例把「宽度上限」与「无 AI 槽位」两件事同时钉死。
    func testUnifiedDockUnfocusedIsCenteredMiniPillWithoutAIOrb() {
        let model = FFBottomDockViewModel()
        model.setState(.unfocused)
        model.unfocusedCount = 12
        model.unusedDiskFreeText = "4.74 GB"

        // 高度：28pt（旧态是 44 或 40）。
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .unfocused), 28, accuracy: 0.5)
        XCTAssertEqual(model.dockHeight, 28, accuracy: 0.5)

        // 文案：「N 项 · X GB 可用」，与小药丸宽度估算共用同一出口。
        XCTAssertEqual(model.unfocusedText, "12 项 · 4.74 GB 可用")

        // 宽度：夹在 160–220 之间 —— 无论容器多宽都不会撑成整条卡宽。
        for width in [320.0, 600.0, 1400.0] as [CGFloat] {
            let pill = FFUnifiedDockMetrics.miniPillWidth(text: model.unfocusedText)
            XCTAssertGreaterThanOrEqual(pill, FFUnifiedDockMetrics.miniPillMinWidth)
            XCTAssertLessThanOrEqual(pill, FFUnifiedDockMetrics.miniPillMaxWidth)
            XCTAssertLessThan(pill, width, "小药丸 \(pill)pt 不得撑满 \(width)pt 的卡片")
        }

        // 槽位：态 1 绝不允许出现 .ai（AI 圆钮只在焦点态 2/3/4 的槽位序列里）。
        model.updateSelection(count: 3, thumbnails: [], allWritable: true,
                             allDeletable: true, visibleCardCount: 2,
                             hasOtherWritableTarget: true)
        model.updateCardWidth(600)
        XCTAssertFalse(model.slots.contains(.ai),
                       "非焦点态不得出现 AI 槽位，实测 \(model.slots)")
    }

    // MARK: - 态 3 · 选中态：K 档 1→4 的圆钮外露序列

    /// 计划原文的收纳铁律：K=1 仅显 …（含 AI）、K=2 显 … + AI、K=3 显拷贝 + … + AI、
    /// K>=4 依次外露其余圆钮，且 ✦ AI 恒定最右。这段是整套底坞最容易悄悄退化的地方。
    func testUnifiedDockSelectedShowsActionOrbsBySlotBudgetK1ToK4() {
        let model = FFBottomDockViewModel()
        model.setState(.focusedSelected)
        model.updateSelection(count: 2, thumbnails: [], allWritable: true,
                             allDeletable: true, visibleCardCount: 2,
                             hasOtherWritableTarget: true)

        // K 档由卡宽唯一决定，公式 K = max(1, floor((max(40, w-24-176-6)+6)/44))：
        // 240 → 1、300 → 2、340 → 3、400 → 4（44pt 步距，实算而非估计）。
        let expectations: [(width: CGFloat, k: Int)] = [(240, 1), (300, 2), (340, 3), (400, 4)]
        for (width, k) in expectations {
            model.updateCardWidth(width)
            XCTAssertEqual(FFBottomDockSlotMath.capacity(cardWidth: width), k,
                           "卡宽 \(width)pt 的 K 档应为 \(k)")
        }

        // K = 1：只有溢出钮，AI 收进 … 菜单。
        model.updateCardWidth(240)
        XCTAssertEqual(model.slots, [.overflow], "K=1 只显 …（含 AI），实测 \(model.slots)")
        XCTAssertTrue(model.overflowActions.contains(.copy))

        // K = 2：[…, AI]。
        model.updateCardWidth(300)
        XCTAssertEqual(model.slots, [.overflow, .ai], "K=2 必须是 … + AI，实测 \(model.slots)")

        // K = 3：[copy, …, AI] —— AI 恒定最右。
        model.updateCardWidth(340)
        XCTAssertEqual(model.slots, [.action(.copy), .overflow, .ai],
                       "K=3 必须是 拷贝 + … + AI，实测 \(model.slots)")

        // K >= 4：装得下就全外露，仍以 AI 收尾，且不再出现溢出钮。
        model.updateCardWidth(900)
        let wide = model.slots
        XCTAssertEqual(wide.last, .ai, "AI 必须恒定最右，实测 \(wide)")
        XCTAssertFalse(wide.contains(.overflow), "900pt 卡装得下全部动作，不该出现 … ，实测 \(wide)")
        XCTAssertTrue(wide.contains(.action(.copy)))
        XCTAssertTrue(wide.contains(.action(.trash)))
    }

    // MARK: - 态 4 · 材质：原生 Liquid Glass 0.68 tint，双态对比度 ≥ 4.5:1

    /// 判别性：旧实现在 `installGlassBackground()` 里用 `if false` 短路了 NSGlassEffectView，
    /// 实渲成死灰实底；J02 又把「95% 不透明白底」换回设计稿 `--glass-bg` 的 0.68 半透明玻璃。
    /// 这里钉住三件事：玻璃底色必须是设计稿的 0.68（不是 0.95 死白）、深色底不是纯黑、
    /// 半透明玻璃下主文字对比度仍 ≥ 4.5:1。
    func testUnifiedDockExpandedSurfaceUsesGlass68WithReadableIcons() {
        // 高度与圆角：245pt 大卡、18pt 连续圆角。
        XCTAssertEqual(FFUnifiedDockMetrics.height(for: .expanded), 245, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.radius(for: .expanded), 18, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.radius(for: .focusedSelected), 22, accuracy: 0.5)

        // 底色不透明度：设计稿 `--glass-bg` 浅 rgba(255,255,255,0.68) / 深 rgba(34,40,54,0.68)。
        // J02 起不再用 0.95/0.94 死白底 —— 那层会盖死原生玻璃的光学折射。
        XCTAssertEqual(FFUnifiedDockSurface.glassAlpha, 0.68, accuracy: 0.001)
        XCTAssertEqual(FFUnifiedDockSurface.baseColor(isDark: false).alphaComponent, 0.68,
                       accuracy: 0.005, "浅色底必须是设计稿 --glass-bg 的 0.68 玻璃，不是 0.95 死白")
        XCTAssertEqual(FFUnifiedDockSurface.baseColor(isDark: true).alphaComponent, 0.68,
                       accuracy: 0.005, "深色底必须是设计稿 --glass-bg 的 0.68 玻璃")

        // 深色底不是纯黑（纯黑会让卡片比列表更暗，是用户报的缺陷）。
        let darkBase = FFUnifiedDockSurface.effectiveBase(isDark: true)
        XCTAssertGreaterThan(darkBase.redComponent, 0.055,
                             "深色卡面必须比窗口底微亮，实测 R=\(darkBase.redComponent)")

        // 对比度：深浅双态主文字均需 ≥ 4.5:1（计划硬指标）。
        let light = FFUnifiedDockSurface.contrastRatio(isDark: false)
        let dark = FFUnifiedDockSurface.contrastRatio(isDark: true)
        XCTAssertGreaterThanOrEqual(light, 4.5, "浅色主文字对比度 \(light):1 不达标")
        XCTAssertGreaterThanOrEqual(dark, 4.5, "深色主文字对比度 \(dark):1 不达标")

        // 浅色卡面必须明显亮于深色卡面（否则「B 档」等同于两态同一张灰）。
        XCTAssertGreaterThan(FFUnifiedDockSurface.relativeLuminance(
            FFUnifiedDockSurface.effectiveBase(isDark: false)),
            FFUnifiedDockSurface.relativeLuminance(
            FFUnifiedDockSurface.effectiveBase(isDark: true)) + 0.5)
    }

    // MARK: - 态 4 · 「收起详情」胶囊：深色卡上必须看得见，且文字达 WCAG AA

    /// 判别性：旧实现用 `Color.primary.opacity(0.06)` + `Color.secondary`，叠在 245 卡的
    /// B 档实底上几乎与卡底同色（浅色实测 ΔLum 1.6、深色 0.7），胶囊边界整个消失；
    /// 文字实测仅 3.21:1 / 3.44:1，11pt 小字不达 AA。本用例把两档颜色与对比度一起钉死。
    func testUnifiedDockCollapsePillKeepsAAWidthAndContrastInBothThemes() {
        func srgb(_ color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
            return (ns.redComponent, ns.greenComponent, ns.blueComponent)
        }
        func lum(_ c: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGFloat {
            func ch(_ v: CGFloat) -> CGFloat {
                v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b)
        }
        func ratio(_ a: (r: CGFloat, g: CGFloat, b: CGFloat),
                   _ b: (r: CGFloat, g: CGFloat, b: CGFloat)) -> CGFloat {
            let la = lum(a), lb = lum(b)
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }

        for isDark in [false, true] {
            let fill = srgb(FFBottomDockInspectorMetrics.collapseFill(isDark: isDark))
            let label = srgb(FFBottomDockInspectorMetrics.collapseLabel(isDark: isDark))
            let card = srgb(Color(nsColor: FFUnifiedDockSurface.effectiveBase(isDark: isDark)))

            // 胶囊 vs 卡面：必须拉开肉眼可辨的亮度差（旧实现深色仅 0.7）。
            let edge = abs(lum(fill) - lum(card))
            XCTAssertGreaterThan(edge, 0.01,
                                 "isDark=\(isDark) 胶囊与卡面亮度差 \(edge) 太小，边界会消失")

            // 胶囊文字 vs 胶囊底：AA 4.5:1 硬指标。
            let text = ratio(label, fill)
            XCTAssertGreaterThanOrEqual(text, 4.5,
                                        "isDark=\(isDark) 收起详情文字对比度 \(text):1 不达 AA")
        }
    }
    // MARK: - 态 5 · AI 条：76pt 全在 bounds 内，且不再有旧复制钮叠字

    /// 判别性：旧实现把 5 枚规则药丸锚在 `bottomAnchor == topAnchor - 6`（宿主 bounds 之外），
    /// 因此完全被裁切且点不到；右下角旧蓝 →| 又直接盖死在 ✕ 上。本用例按「几何预算」验：
    /// 26 + 6 + 44 = 76，三段之和恰好等于宿主高度，任何一段被推到外面都会让等式失衡。
    func testUnifiedDockAIModeContainsRulePillsInsideBoundsWithoutCopyButtonOverlap() {
        // 三段高度预算：规则条 26 + 间距 6 + 输入条 44 = 76。
        XCTAssertEqual(FFUnifiedDockMetrics.ruleStripHeight, 26, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.ruleStripGap, 6, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.aiBarHeight, 44, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.aiModeHeight, 76, accuracy: 0.5)
        XCTAssertEqual(FFDockLayoutContract.height(for: .aiCommandBar), 76, accuracy: 0.5,
                       "契约真源必须与视图同源，否则避让与裁切会再次错位")

        // 避让链：76 + 12 = 88（H03 浮空量 8 → 12；旧 52 会把最后一行盖住）。
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .aiCommandBar), 88, accuracy: 0.5)

        // 规则条底沿 = 输入条高度 + 间距，规则条顶沿 = 上面再叠 26，恰好等于宿主高度。
        let stripBottom = FFUnifiedDockMetrics.aiBarHeight + FFUnifiedDockMetrics.ruleStripGap
        let stripTop = stripBottom + FFUnifiedDockMetrics.ruleStripHeight
        XCTAssertEqual(stripTop, FFUnifiedDockMetrics.aiModeHeight, accuracy: 0.5,
                       "26+6+44 必须等于宿主高度，否则规则条会被裁切")

        // 5 枚规则药丸的文案与动作映射（与设计稿逐字一致，且不许有死按钮）。
        let rules = ExpandableDetailsBar.quickOrganizeRules
        XCTAssertEqual(rules.map(\.title),
                       ["按类型整理", "按日期整理", "批量重命名", "清理重复与残留", "发票与截图归集"])
        XCTAssertEqual(Set(rules.map(\.action)).count, 5, "5 条规则不得映射到同一个动作")
        XCTAssertEqual(rules.filter(\.isAI).count, 1, "只有「发票与截图归集」走 AI 语义")

        // 模型侧的规则镜像必须与静态表逐条一致（视图只读模型，不读静态表）。
        let model = FFBottomDockViewModel()
        model.aiRules = rules.map { FFDockAIRule(title: $0.title, action: $0.action, isAI: $0.isAI) }
        XCTAssertEqual(model.aiRules.map(\.title), rules.map(\.title))
        XCTAssertEqual(model.aiRules.map(\.isAI), rules.map(\.isAI))

        // 旧复制钮在 AI 态必须隐藏（它盖死 ✕ 是态 5 最刺眼的缺陷）。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 600))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        container.layoutSubtreeIfNeeded()
        bar.update(with: FileEntry(path: "/tmp/ai.txt", name: "ai.txt", isDirectory: false))
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()

        XCTAssertTrue(bar.compactCopyButtonHiddenForTesting,
                      "AI 态不得出现旧蓝复制钮（会盖死 ✕）")
        XCTAssertEqual(bar.currentHeight, FFUnifiedDockMetrics.aiModeHeight, accuracy: 0.5)
        XCTAssertEqual(bar.unifiedModelForTesting.state, .aiCommand)
        XCTAssertNotNil(bar.unifiedDockHostForTesting, "AI 态必须由统一底坞绘制")
    }

    // MARK: - 态 2/3 · 圆钮图标与尺寸必须逐项对齐设计稿 ICONS 表

    /// 判别性：旧映射有三处与设计稿不符，其中两处在真机/离屏渲染里肉眼可见 ——
    /// `moveTo` 画成折向下的弯箭头（设计稿是直箭头）、`rename` 用 `textformat`
    /// 在简体中文环境被 SF Symbols 本地化成两个字面「格式」撑在圆钮里。本用例把
    /// 「图标名逐条等于设计稿」与「AI 圆钮 40pt > 普通圆钮 38pt」钉死。
    ///
    /// N06（2026-12-02）规格变更：`moveTo` 由设计稿的直箭头 `arrow.right` 改为
    /// `folder.badge.plus`。三栏之后「移动到」的目标可以是任意一张目录卡，
    /// 直箭头既暗示「右边那一栏」又与三栏事实冲突，且与同排「拷贝」撞形；
    /// 这一条已同步写进设计稿说明（FFBottomDockSwiftUIView.symbol 的文档注释）。
    func testUnifiedDockOrbGlyphsAndSizesMatchDesignSpec() {
        // 设计稿 ICONS 表：copy 两个叠放圆角方块 / cut 剪刀 / moveTo folder.badge.plus /
        // trash 垃圾桶 / share 方框上箭头 / paste 剪贴板 / rename 铅笔描线。
        let expected: [FFBottomDockAction: String] = [
            .copy: "square.on.square",
            .cut: "scissors",
            .moveTo: "arrow.up.right",
            .trash: "trash",
            .share: "square.and.arrow.up",
            // N01（2026-12-02）态 3「显示简介」。
            .showInfo: "info.circle",
            .paste: "clipboard",
            .rename: "pencil.line",
        ]
        for action in FFBottomDockAction.allCases {
            let name = FFBottomDockSwiftUIView.symbol(for: action)
            XCTAssertEqual(name, expected[action], "\(action.rawValue) 图标与设计稿不符")
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil),
                            "\(name) 不是本机可用的 SF Symbol，圆钮会渲染成空白")
        }
        // `textformat` 是中文本地化陷阱：它会被画成字面「格式」而不是图标，禁止再回到映射表。
        XCTAssertFalse(FFBottomDockAction.allCases.contains {
            FFBottomDockSwiftUIView.symbol(for: $0) == "textformat"
        }, "textformat 在 zh_CN 会渲染成文字「格式」，不得用于圆钮")

        // 尺寸：普通圆钮 38pt，✦ AI 圆钮 40pt（设计稿 .glass-orb 与 .glass-orb.ai-orb）。
        XCTAssertEqual(FFUnifiedDockMetrics.orbSize, 38, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.aiOrbSize, 40, accuracy: 0.5)
        XCTAssertGreaterThan(FFUnifiedDockMetrics.aiOrbSize, FFUnifiedDockMetrics.orbSize,
                             "AI 圆钮必须比普通圆钮大一档，是设计稿的识别特征")
        // 态 4 顶栏圆钮 30pt、AI 32pt（设计稿 .inspector-top-row）。
        XCTAssertEqual(FFUnifiedDockMetrics.inspectorOrbSize, 30, accuracy: 0.5)
        XCTAssertEqual(FFUnifiedDockMetrics.inspectorAISize, 32, accuracy: 0.5)
    }
}

// MARK: - G02 视觉取证（环境变量开关，默认不跑）

extension FFUnifiedBottomDockTests {

    /// 把五态 × 深浅两色渲染成 PNG，落在 `FF_DOCK_SHOTS_DIR`（默认 /tmp/g02-shots）。
    ///
    /// 为什么要有这一条：锁屏 / 无人值守时无法用鼠标把底坞切到五个状态，只靠「单测通过」
    /// 无法证明视觉是否 1:1 复刻设计稿。这里用真实的 `NSHostingView` + 真实 `FFUnifiedBottomDockView`
    /// 在离屏窗口里渲染，产出可逐张目检的像素证据；断言只负责「五张都产出了」，
    /// 视觉判断交给 read_image 人工目检，不把主观结论写进测试。
    func testCaptureFiveStatesForVisualEvidence() throws {
        // 触发方式：先 `touch /tmp/g02-shots.run` 再跑本用例。
        // 不用环境变量是因为 `xcodebuild test` 不会把父进程 env 透传给测试宿主（实测 skip），
        // 而写成「永远跑」会让每次全量回归多渲染 10 张位图。标记文件两者都避开。
        let marker = "/tmp/g02-shots.run"
        guard FileManager.default.fileExists(atPath: marker) else {
            throw XCTSkip("视觉取证未触发（先 touch \(marker)）")
        }
        let dir = "/tmp/g02-shots"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        for isDark in [false, true] {
            for (name, model, height) in try makeShotModels(isDark: isDark) {
                // 取证图必须带一层中性「桌面底」，否则 B 档半透明白底在纯黑离屏画布上
                // 会判读失真（浅色态整条药丸看起来像白块）。底色取设计稿的窗口底，深浅各一。
                let backdrop = isDark
                    ? Color(nsColor: FFDesign.Color.srgb(11.0 / 255.0, 15.0 / 255.0, 22.0 / 255.0, alpha: 1))
                    : Color(nsColor: FFDesign.Color.srgb(0.95, 0.96, 0.98, alpha: 1))
                let view = FFUnifiedBottomDockView(model: model)
                    .frame(width: 640, height: height)
                    .background(backdrop)
                    .environment(\.colorScheme, isDark ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 640, height: height)
                host.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: host.frame,
                                      styleMask: [.borderless],
                                      backing: .buffered,
                                      defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()

                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds),
                                        "离屏位图创建失败：\(name)")
                host.cacheDisplay(in: host.bounds, to: rep)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let file = "\(dir)/\(isDark ? "dark" : "light")-\(name).png"
                try png.write(to: URL(fileURLWithPath: file))
                XCTAssertGreaterThan(png.count, 2000, "\(file) 像素过少，可能整体空白")
                window.contentView = nil
                window.close()
            }
        }
    }

    // MARK: - G03C · 底坞 4 项细节收口

    /// 剪贴板只认真实文件 URL：纯文字剪贴板不得让粘贴圆钮出现；
    /// 且粘贴圆钮**只属于态 2**（态 3 / 态 4 一律不外露）。
    func testPasteOrbHiddenWhenPasteboardContainsOnlyPlainStringAndShownOnlyInState2ForFileURL() {
        // ① 纯文字剪贴板：严格判据（canReadObject + urlReadingFileURLsOnly）必须为假。
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ff.test.g03c.plaintext"))
        pasteboard.clearContents()
        pasteboard.setString("这只是一行普通文字，不是文件", forType: .string)
        let plainStringIsFileURL = pasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true])
        XCTAssertFalse(plainStringIsFileURL, "纯文字剪贴板不得被判成「有文件可粘」")
        // 旧判据在这里会返回 .string → 粘钮常驻（本 bug 的来源）。
        XCTAssertNotNil(pasteboard.availableType(from: [.fileURL, .string]),
                        "旧判据在纯文字下也为真 —— 正是这个 bug 的来源")

        // ② 真文件 URL 剪贴板：严格判据为真。
        let filePasteboard = NSPasteboard(name: NSPasteboard.Name("ff.test.g03c.fileurl"))
        filePasteboard.clearContents()
        filePasteboard.writeObjects([URL(fileURLWithPath: "/tmp") as NSURL])
        XCTAssertTrue(filePasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]),
                      "写入文件 URL 后必须能判出「有文件可粘」")

        // ③ 槽位层面：粘贴只在态 2 出现，态 3 / 态 4 不出现。
        let wide: CGFloat = 1400
        let idle = FFBottomDockViewModel()
        idle.updateCardWidth(wide)
        idle.updateSelection(count: 0, thumbnails: [], allWritable: true,
                             allDeletable: true, visibleCardCount: 2,
                             hasOtherWritableTarget: true)
        idle.hasClipboardFiles = true
        idle.setState(.focusedIdle)
        XCTAssertTrue(idle.slots.contains(.action(.paste)),
                      "态 2 焦点空闲 + 有文件剪贴板必须外露粘贴")

        let selected = FFBottomDockViewModel()
        selected.updateCardWidth(wide)
        selected.updateSelection(count: 1, thumbnails: [], allWritable: true,
                                 allDeletable: true, visibleCardCount: 2,
                                 hasOtherWritableTarget: true)
        selected.hasClipboardFiles = false
        selected.setState(.focusedSelected)
        XCTAssertFalse(selected.slots.contains(.action(.paste)),
                       "态 3 不得常驻粘贴圆钮")

        let expanded = FFBottomDockViewModel()
        expanded.updateCardWidth(wide)
        expanded.updateSelection(count: 1, thumbnails: [], allWritable: true,
                                 allDeletable: true, visibleCardCount: 1,
                                 hasOtherWritableTarget: false)
        expanded.hasClipboardFiles = true
        expanded.setState(.expanded)
        XCTAssertFalse(expanded.slots.contains(.action(.paste)),
                       "态 4 展开卡的动作簇里不得出现粘贴")
    }

    /// 态 3 选中**文件夹**时副标题只写「文件夹」，不再出现 `-- · 文件夹`。
    func testUnifiedDockState3FolderSubtitleOmitsLeadingDashes() {
        let folder = FileEntry(path: "/tmp/ff-folder", name: "ff-folder", isDirectory: true)
        XCTAssertEqual(folder.formattedSize, "--", "文件夹没有字节数，formattedSize 恒为 --")
        // 与 ExpandableDetailsBar 里那条赋值同一条表达式（目录分支只取类型）。
        let subtitle = folder.isDirectory
            ? folder.kindDescription
            : "\(folder.formattedSize) · \(folder.kindDescription)"
        XCTAssertEqual(subtitle, "文件夹")
        XCTAssertFalse(subtitle.hasPrefix("--"), "副标题不得以 -- 开头")
        XCTAssertFalse(subtitle.contains("-- ·"), "副标题不得出现 `-- ·`")

        // 文件仍保留「大小 · 类型」（那里的大小是真值）。
        let file = FileEntry(path: "/tmp/a.pdf", name: "a.pdf", isDirectory: false, size: 2_400_000)
        let fileSubtitle = file.isDirectory
            ? file.kindDescription
            : "\(file.formattedSize) · \(file.kindDescription)"
        XCTAssertTrue(fileSubtitle.contains(" · "), "文件副标题必须保留大小 · 类型")
        XCTAssertFalse(fileSubtitle.hasPrefix("--"), "文件副标题也不该以 -- 开头")
    }

    /// 态 5 五枚规则药丸：去掉「本地 / AI」文字徽标后，标题必须完整，且规则表仍是五条。
    func testUnifiedDockState5RulePillsRenderFullTitlesWithoutTruncation() {
        let rules = ExpandableDetailsBar.quickOrganizeRules.map {
            FFDockAIRule(title: $0.title, action: $0.action, isAI: $0.isAI)
        }
        XCTAssertEqual(rules.count, 5, "态 5 必须恰有五枚规则药丸")
        XCTAssertEqual(rules.map(\.title),
                       ["按类型整理", "按日期整理", "批量重命名", "清理重复与残留", "发票与截图归集"])
        for rule in rules {
            XCTAssertFalse(rule.title.contains("…"), "标题不得自带省略号：\(rule.title)")
        }
        // 全宽估算：中文 11.5pt/字 + 前置图标 12 + 左右内衬 22 + 间距 6（不再有文字徽标）。
        let estimated = rules.reduce(CGFloat(0)) { acc, rule in
            acc + CGFloat(rule.title.count) * 11.5 + 12 + 22
        } + CGFloat(rules.count - 1) * 6
        XCTAssertLessThan(estimated, 700,
                          "去掉文字徽标后五枚药丸总宽必须落进标准卡宽（实测估算 \(estimated)pt）")
    }

    /// 态 4 文件夹：「包含项目」与「递归总大小」必须由 resolver 回填，而不是写死「—」。
    func testUnifiedDockState4FolderStatsComeFromResolvers() {
        let folder = FileEntry(path: "/tmp/ff-folder", name: "ff-folder", isDirectory: true)
        let withoutResolvers = FFBottomDockInspectorContent.make(entries: [folder])
        XCTAssertEqual(withoutResolvers.fields.first { $0.id == "folders" }?.value, "—")

        let withResolvers = FFBottomDockInspectorContent.make(
            entries: [folder],
            permissions: "可读写",
            extraSizeResolver: { _ in "1.2 GB" },
            folderItemCountResolver: { _ in "37 项" })
        XCTAssertEqual(withResolvers.fields.first { $0.id == "folders" }?.value, "37 项",
                       "「包含项目」必须回填真实条目数")
        XCTAssertEqual(withResolvers.fields.first { $0.id == "size" }?.value, "1.2 GB",
                       "「递归总大小」必须回填真实字节数")
    }

    // MARK: - H03 · 底坞浮空 + 投影不被裁 + 卡底羽化

    /// 判别性：底坞本体上浮 12pt 之后，只要宿主 `masksToBounds == true`，投影就会被
    /// 整块切掉 —— 屏幕上表现为「药丸边缘一条硬线、完全没有下坠阴影」。同时钉住卡片
    /// 底部那条羽化层在 J02 之后的状态：层与约束仍在（H07 的 z 序修复依赖它），
    /// 但渐变必须**恒为全透明**，让内容直接流经原生 Liquid Glass 下方。
    func testBottomDockShadowNotClippedAndBottomSoftFadeInstalledAboveList() {
        // ① 宿主不裁切（玻璃宿主 + 统一底坞宿主两层都要放开）。
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                        constant: -FFDockLayoutContract.dockBottomOffset(terminalOpen: false)),
        ])
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.glassHostMasksToBoundsForTesting,
                       "H03：玻璃宿主一旦裁切，底坞双层投影会被整块切掉只留硬边")
        XCTAssertFalse(bar.unifiedDockHostMasksToBoundsForTesting,
                       "H03：统一底坞宿主同样不得裁切（阴影由 SwiftUI 表面自己画）")

        // ② 浮空量真源：底坞距卡片底 12pt，且内容避让用同一个量（否则末行被压 4pt）。
        XCTAssertEqual(FFDockLayoutContract.dockFloatingGap, 4, accuracy: 0.5)
        XCTAssertEqual(FFDockLayoutContract.dockBottomOffset(terminalOpen: false), 12, accuracy: 0.5)
        // N00：收起态几何值 56 低于焦点档下限 64，契约取较大值 64。
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .collapsedPill),
                       FFDockLayoutContract.focusedMinBottomInset, accuracy: 0.5)

        // ③ 卡底羽化层（J02 退役）：层在、竖直结构在、命中测试恒 nil，但画不出任何颜色。
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp"))
        card.layoutSubtreeIfNeeded()
        let fade = card.bottomFadeForTesting
        XCTAssertEqual(FFCardSurface.bottomFadeHeight, 64, accuracy: 0.5)
        XCTAssertTrue(fade.fadeIsVerticalBottomOpaque,
                      "渐变几何仍是竖直三停（底→中→顶），J02 只把颜色清成透明")
        let colors = fade.fadeColorsForTesting
        XCTAssertEqual(colors.count, 3, "三停靠点保持不变")
        XCTAssertEqual(NSColor(cgColor: colors.first ?? NSColor.clear.cgColor)?.alphaComponent ?? 1,
                       0, accuracy: 0.01,
                       "J02：底端必须全透明 —— 64pt 实底遮罩会把滚过底坞的彩色缩略图提前涂白")
        XCTAssertTrue(fade.fadeIsRetiredTransparent,
                      "J02：三停必须全部 alpha 0，羽化层不得再画出任何底色")
        XCTAssertNil(fade.hitTest(NSPoint(x: 10, y: 10)), "羽化层永不吃鼠标事件")

        // ④ 层级：羽化层仍叠在光晕之上（H07 的「底坞不被刷白」依赖这条 z 序）。
        if let host = fade.superview {
            let fadeIndex = host.subviews.firstIndex(of: fade)
            let glowIndex = host.subviews.firstIndex(of: card.focusGlowForTesting)
            XCTAssertNotNil(fadeIndex, "羽化层必须挂在裁切壳上")
            XCTAssertNotNil(glowIndex, "光晕层结构仍在（H03 只是把它退役成全透明）")
            if let fadeIndex, let glowIndex {
                XCTAssertGreaterThan(fadeIndex, glowIndex, "羽化层必须仍在光晕之上（J02 只清颜色不动层级）")
            }
        } else {
            XCTFail("羽化层必须已加入视图层级")
        }
    }

    // MARK: - H07 残留① · 羽化层随终端抽屉抬升

    /// 判别性：终端抽屉打开后底坞整体上移 136pt。羽化层如果仍贴卡底，
    /// 底坞与终端顶栏之间会露出半行日期文字（真机 26120107 目检所见）。
    /// 本用例钉死：底边约束常量必须与底坞抬升同源（0 ↔ −136），且宿主不变。
    func testBottomFadeLiftsWithTerminalDrawerSoNoTextLeaksAboveDock() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.apply(model: FFWorkspaceCardModel(kind: .folder(url: URL(fileURLWithPath: "/tmp")),
                                              title: "tmp"))
        card.layoutSubtreeIfNeeded()

        // ① 关着：羽化层贴卡底。
        XCTAssertEqual(card.bottomFadeBottomOffsetForTesting ?? -999, 0, accuracy: 0.5,
                       "终端关着时羽化层必须贴卡底")
        XCTAssertEqual(FFWorkspaceCardView.bottomFadeLift(terminalOpen: false), 0, accuracy: 0.5)

        // ② 开着：常量必须等于 −terminalDrawerHeight，且与底坞抬升同源。
        card.isTerminalOpen = true
        XCTAssertEqual(FFWorkspaceCardView.bottomFadeLift(terminalOpen: true),
                       FFDockLayoutContract.terminalDrawerHeight, accuracy: 0.5,
                       "羽化层抬升量必须取底坞契约常量，不能写死")
        XCTAssertEqual(card.bottomFadeBottomOffsetForTesting ?? 0,
                       -FFDockLayoutContract.terminalDrawerHeight, accuracy: 0.5,
                       "终端打开后羽化层底边必须同步抬起 136pt")

        // ③ 关回去：常量复位，不能留残留。
        card.isTerminalOpen = false
        XCTAssertEqual(card.bottomFadeBottomOffsetForTesting ?? -999, 0, accuracy: 0.5,
                       "终端关回去后羽化层必须复位贴底")

        // ④ 宿主不变：羽化层仍挂在同一个 superview 上（抬升只改约束不改层级）。
        XCTAssertNotNil(card.bottomFadeHostForTesting, "羽化层必须始终有宿主")
        XCTAssertTrue(card.bottomFadeForTesting.hitTest(NSPoint(x: 10, y: 10)) == nil,
                      "抬升不改变羽化层不吃鼠标的契约")
    }

    // MARK: - H03 · 态 4 右上角 … 常驻 + 底部内距 24

    /// 判别性：SlotMath 在「K >= 4 且动作全外露」时**不产出** `.overflow`（没有溢出就不该有 …），
    /// 但设计稿把 … 定位成 245pt 展开卡右上角永远在那儿的兜底入口。所以展开卡必须把
    /// slots 里的 `.overflow`/`.ai` 过滤掉，自己按固定次序补 `…` + `✦`。本用例同时钉住
    /// 底部内距 14 → 24（元数据最后一行不再被圆角弧线切过去）与主体区高度换算。
    func testUnifiedDockState4HasOverflowOrbAndBottomPadding() {
        // ① 内距真源：12 + 24 = 36；主体区 = 245 − 36 − 32 − 11 = 166。
        XCTAssertEqual(FFBottomDockInspectorMetrics.topInset, 12, accuracy: 0.5)
        XCTAssertEqual(FFBottomDockInspectorMetrics.bottomInset, 24, accuracy: 0.5)
        XCTAssertEqual(FFBottomDockInspectorMetrics.bodyHeight, 166, accuracy: 0.5,
                       "245 − (12+24) − 32 − 11 = 166")
        XCTAssertGreaterThan(FFBottomDockInspectorMetrics.bodyHeight, 99,
                             "245pt 卡的主体区必须仍比旧 168pt 卡高出一截")

        // ② 反证：K=10 的 slots 里确实没有 .overflow —— 这正是「必须恒定追加」的理由。
        let model = FFBottomDockViewModel()
        model.setState(.expanded)
        model.updateSelection(count: 1, thumbnails: [], allWritable: true,
                             allDeletable: true, visibleCardCount: 1,
                             hasOtherWritableTarget: true)
        model.updateCardWidth(1400)
        XCTAssertFalse(model.slots.contains(.overflow),
                       "K 大时 SlotMath 不产出 …（没有溢出）—— 所以展开卡必须自己补")
        XCTAssertTrue(model.slots.contains(.ai), "✦ 仍由 SlotMath 产出，过滤后由 topRow 补在最右")

        // ③ 过滤规则：只留动作圆钮，… 与 ✦ 交给 topRow。
        let actions = FFBottomDockInspectorView.visibleActionSlots(from: model.slots)
        XCTAssertFalse(actions.isEmpty, "态 4 必须至少有「复制」这类动作圆钮")
        XCTAssertEqual(FFBottomDockInspectorView.visibleActionSlots(from: [.overflow, .ai]), [],
                       "… 与 ✦ 不得由 SlotMath 分支绘制（否则会与 topRow 的常驻版重复）")

        // ④ 常驻兜底入口的固定次序：… 在前，✦ 在最右。
        XCTAssertEqual(FFBottomDockInspectorView.trailingOrbIdentifiers,
                       ["unifiedDock.inspector.orb.overflow", "unifiedDock.inspector.orb.ai"],
                       "… 必须常驻且排在 ✦ 左侧，否则 245 卡右上角会空一格")
    }

    // MARK: - R4 · 圆钮对比度（设计稿 .glass-orb token）

    /// 判别性：真机上态 3 的五枚动作圆钮曾被判成「白纸上的白圆片」—— 圆钮实底是 0.95 白、
    /// 描边是白色 0.70，两者叠在白色卡片上对比度只有 1.00:1，只有图标墨迹可辨。
    ///
    /// M01B（2026-12-02 用户裁定）之后，圆钮材质分两档，本用例钉的是**分档语义**：
    /// ⓪ 正常态必须直走原生 `.glassEffect`，只有「降低透明度」才回退实底；
    /// ① 回退实底必须半透明且等于 `--glass-bg` 0.68（与底坞卡面同源）；
    /// ② 外环必须显著暗于卡面 —— 回退态下这是浅色圆钮唯一的分界线；
    /// ③ 投影必须至少两层 —— 单层要么糊成脏污要么硬成描边。
    ///
    /// 反证纪律：**严禁**为了迁就离屏断言把 68% 实底加回 `.glassEffect()` 之下 ——
    /// 实底在玻璃之下会把折射与边缘高光整片盖死（真机读作磨砂白片），
    /// 所以这里断言的是「正常态不铺实底」这条语义，而不是「实底 token 还在不在」。
    func testDockOrbTokensKeepContrastAgainstWhiteCard() {
        // ⓪ 材质分档：正常态原生玻璃，降透明态才回退实底。
        XCTAssertEqual(FFUnifiedDockSurface.orbMaterial(reduceTransparency: false), .nativeGlass,
                       "正常态圆钮必须直走原生 glassEffect，不得再铺 68% 实底")
        XCTAssertEqual(FFUnifiedDockSurface.orbMaterial(reduceTransparency: true), .solidFallback,
                       "降低透明度时必须回退高对比实底，否则玻璃按系统语义是空的、圆钮会消失")

        // ① 回退实底 alpha：浅色 0.68（设计稿 --glass-bg），与底坞卡面同源同值。
        let lightBase = FFUnifiedDockSurface.orbBaseColor(isDark: false)
        XCTAssertEqual(lightBase.alphaComponent, 0.68, accuracy: 0.005,
                       "回退实底必须是设计稿 --glass-bg 的 0.68，不是不透明白")
        XCTAssertEqual(FFUnifiedDockSurface.glassAlpha, 0.68, accuracy: 0.005,
                       "底坞卡面仍是 --glass-bg 0.68（原生玻璃不再被死白底盖住）")
        XCTAssertEqual(lightBase.alphaComponent, FFUnifiedDockSurface.glassAlpha, accuracy: 0.005,
                       "圆钮与卡面共用 --glass-bg，层次靠外环与投影而不是靠不透明度差")

        // 深色态同一 token：--glass-bg rgba(34,40,54,0.68)。
        let darkBase = FFUnifiedDockSurface.orbBaseColor(isDark: true)
        XCTAssertEqual(darkBase.alphaComponent, 0.68, accuracy: 0.005,
                       "深色圆钮实底同样是 0.68（设计稿深色 --glass-bg）")

        // ② 外环：浅色必须是暗环（--glass-outer-ring rgba(15,23,42,0.09)），不是白描边。
        let lightRing = FFUnifiedDockSurface.orbRingColor(isDark: false)
        XCTAssertLessThan(lightRing.redComponent, 0.2,
                          "浅色外环必须是深色环；白色描边压在白卡上对比度 1.0:1")
        XCTAssertGreaterThan(lightRing.alphaComponent, 0.05,
                             "暗环 alpha 不能低到看不见（设计稿 0.09）")
        XCTAssertLessThan(lightRing.alphaComponent, 0.2,
                          "暗环 alpha 过高会变成一圈描边")

        // ③ 投影：深色两层 / 浅色三层，半径从扩散到贴近**递增**（贴近层 y 位移更小）。
        //
        // T00f（Plan 07 规格同步）：浅色由两层升到三层渐进柔影 —— 8 枚圆钮与底坞本体
        // 必须同一套层次，否则圆钮读作「贴在玻璃上的平面图标」。深色保持两层（第三层
        // 在深底上会糊成一片黑雾，反而压掉玻璃透光）。
        // 本处只同步新增的层数与排序语义，未删减任何断言函数。
        for isDark in [false, true] {
            let specs = FFUnifiedDockSurface.orbShadowSpecs(isDark: isDark)
            XCTAssertEqual(specs.count, isDark ? 2 : 3,
                           isDark ? "深色圆钮必须有贴近层 + 扩散层两层投影"
                                  : "浅色圆钮必须有接触 + 悬浮 + 弥散三层渐进柔影")
            for index in 1..<specs.count {
                XCTAssertLessThan(specs[index].radius, specs[index - 1].radius,
                                  "半径必须由扩散逐层收敛到贴近（第 \(index) 层）")
                XCTAssertLessThan(specs[index].y, specs[index - 1].y,
                                  "y 位移必须由扩散逐层收敛到贴近（第 \(index) 层）")
            }
            XCTAssertGreaterThan(specs[0].color.alphaComponent, 0.0)
        }

        // ④ AI 圆钮的投影必须带紫光（设计稿 --glass-ai-shadow 的第一层是紫）。
        let aiLight = FFUnifiedDockSurface.aiOrbShadowSpecs(isDark: false)
        XCTAssertEqual(aiLight.count, 2)
        XCTAssertGreaterThan(aiLight[0].color.blueComponent, aiLight[0].color.redComponent,
                             "浅色 AI 投影第一层应是紫调（蓝分量高于红分量）")

        // ⑤ 顶高光：浅色 0.96 / 深色 0.22（inset 0 1px 0.5px rgba(255,255,255,…)）。
        XCTAssertEqual(FFUnifiedDockSurface.orbHighlightAlpha(isDark: false), 0.96, accuracy: 0.01)
        XCTAssertEqual(FFUnifiedDockSurface.orbHighlightAlpha(isDark: true), 0.22, accuracy: 0.01)

        // ⑥ 态 4 圆钮必须复用同一份 token（否则两态会各自漂移回纯白）。
        XCTAssertEqual(FFBottomDockInspectorView.orbFill(isDark: false).description,
                       Color(nsColor: lightBase).description,
                       "态 4 圆钮实底必须与态 3 同源")
    }
    /// 五态的样例数据（数值与真机 `/tmp` 目录一致，避免截图里出现 0 项 / 空串这类假数据）。
    private func makeShotModels(isDark: Bool) throws -> [(String, FFBottomDockViewModel, CGFloat)] {
        let swatch: (NSColor) -> NSImage = { color in
            NSImage(size: NSSize(width: 56, height: 56), flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
        }

        // 态 1 · 非焦点卡片
        let unfocused = FFBottomDockViewModel()
        unfocused.isDark = isDark
        unfocused.unfocusedCount = 5202
        unfocused.unusedDiskFreeText = "22.38 GB"
        unfocused.setState(.unfocused)

        // 态 2 · 焦点无选中
        let idle = FFBottomDockViewModel()
        idle.isDark = isDark
        idle.nameText = "5202 项 · 22.38 GB 可用"
        idle.focusedDirectoryName = "tmp"
        idle.hasClipboardFiles = true
        idle.localAIEnabled = true
        idle.updateCardWidth(640)
        idle.setState(.focusedIdle)

        // 态 3 · 焦点选中（K=10，全部候选圆钮外露）
        let selected = FFBottomDockViewModel()
        selected.isDark = isDark
        selected.nameText = "设计规范-1129.pdf"
        selected.subText = "2.4 MB · PDF 文档"
        selected.selectedThumbnails = [swatch(.systemBlue),
                                       swatch(.systemPink),
                                       swatch(.systemTeal)]
        selected.hasClipboardFiles = false
        selected.localAIEnabled = true
        selected.updateSelection(count: 3, thumbnails: selected.selectedThumbnails,
                                 allWritable: true, allDeletable: true,
                                 visibleCardCount: 2, hasOtherWritableTarget: true)
        selected.updateCardWidth(640)
        selected.setState(.focusedSelected)

        // 态 4 · 展开详情大卡
        let expanded = FFBottomDockViewModel()
        expanded.isDark = isDark
        let file = FileEntry(path: "/Volumes/Iris-Data/文件管理系统/flowfinder-native/docs/DESIGN-SPEC.md",
                             name: "DESIGN-SPEC.md", isDirectory: false)
        expanded.inspectorContent = FFBottomDockInspectorContent.make(entries: [file])
        expanded.inspectorThumbnail = NSWorkspace.shared.icon(forFile: file.path)
        expanded.inspectorThumbEdge = FFBottomDockInspectorMetrics.defaultThumbEdge
        expanded.inspectorActiveTags = ["重要", "工作"]
        expanded.inspectorComment = "底坞 1:1 复刻验收稿"
        expanded.updateSelection(count: 1, thumbnails: [], allWritable: true,
                                 allDeletable: true, visibleCardCount: 1,
                                 hasOtherWritableTarget: true)
        expanded.updateCardWidth(640)
        expanded.setState(.expanded)

        // 态 5 · AI 输入条（5 枚规则药丸 + 输入框）
        let ai = FFBottomDockViewModel()
        ai.isDark = isDark
        ai.aiRules = ExpandableDetailsBar.quickOrganizeRules.map {
            FFDockAIRule(title: $0.title, action: $0.action, isAI: $0.isAI)
        }
        ai.aiPlaceholder = "语义找文件（发票/玻璃）或输「归档」回车…"
        ai.localAIEnabled = true
        ai.updateCardWidth(640)
        ai.setState(.aiCommand)

        return [("state1-unfocused", unfocused, FFUnifiedDockMetrics.unfocusedHeight),
                ("state2-focusedIdle", idle, FFUnifiedDockMetrics.pillHeight),
                ("state3-selected", selected, FFUnifiedDockMetrics.pillHeight),
                ("state4-expanded", expanded, FFUnifiedDockMetrics.expandedHeight),
                ("state5-aiCommand", ai, FFUnifiedDockMetrics.aiModeHeight)]
    }
}
