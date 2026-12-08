import AppKit
import SwiftUI
import XCTest
@testable import FlowFinder

final class FFRadiusTokensTests: XCTestCase {
    func testHierarchyRadii() {
        // P03（2026-12-03）：窗口圆角 12 → 20，与内部面板 12 / 卡片 8 形成外大内小两级。
        XCTAssertEqual(FFVisualTokens.Radius.window, 20)
        XCTAssertEqual(FFVisualTokens.Radius.panel, 12)
        XCTAssertEqual(FFVisualTokens.Radius.details, 12)
        XCTAssertEqual(FFVisualTokens.Radius.card, 8)
        XCTAssertEqual(FFVisualTokens.Radius.control, 6)
    }

    /// G05：超椭圆自绘层已换成原生 `.continuous` 圆角容器。
    func testPaneUsesPanelRadius() {
        let pane = FFContinuousCornerView()
        pane.continuousCornerRadius = FFVisualTokens.Radius.panel
        pane.frame = NSRect(x: 0, y: 0, width: 200, height: 200)
        pane.layoutSubtreeIfNeeded()
        XCTAssertEqual(pane.layer?.cornerRadius, 12)
        XCTAssertEqual(pane.layer?.cornerCurve, .continuous)
    }

    /// 半径归零必须真的恢复直角（拖拽高亮态依赖这一条），不能停在旧值。
    func testContinuousCornerResetsToZero() {
        let pane = FFContinuousCornerView()
        pane.continuousCornerRadius = 9
        pane.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        pane.layoutSubtreeIfNeeded()
        XCTAssertEqual(pane.layer?.cornerRadius, 9)
        pane.continuousCornerRadius = 0
        pane.layoutSubtreeIfNeeded()
        XCTAssertEqual(pane.layer?.cornerRadius, 0)
    }

    /// 面板卡片不得整块变成窗口拖动区（2026-10-20 #1 的回归防线）。
    func testContinuousCornerViewCanOptOutOfWindowDrag() {
        let pane = FFContinuousCornerView()
        XCTAssertTrue(pane.mouseDownCanMoveWindow, "默认允许拖窗口，与旧 SquircleView 一致")
        pane.allowsWindowDrag = false
        XCTAssertFalse(pane.mouseDownCanMoveWindow)
    }



    /// G05：原生 toolTip 是真源，旧的 `FFHoverTooltip.shared.schedule` 不得再被调用。
    /// （判据在 scripts/check-legacy-refs.sh 里跨文件跑；这里锁单点行为。）
    func testCircleIconButtonPublishesNativeToolTip() {
        let button = FFCircleIconButton(icon: FFIconName("refresh"),
                                        tooltip: "刷新",
                                        target: nil, action: #selector(NSApplication.terminate(_:)))
        XCTAssertEqual(button.toolTip, "刷新")
        button.tooltipText = ""
        XCTAssertNil(button.toolTip, "空文案必须清空系统气泡，不能留旧值")
    }

    // MARK: - K01（2026-12-01）羊角螺线收口

    /// 卡片与核心图层必须真的走 `.continuous`，不能只写 cornerRadius。
    /// 这条是 K01 的核心回归：cornerRadius 有默认值，漏写 cornerCurve 不报错、
    /// 只静默画成生硬圆弧（本轮根因：全仓 95 处赋值里 68% 没配 curve）。
    func testWorkspaceCardAndCoreLayersUseContinuousCornerCurve() {
        let card = FFWorkspaceCardView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
        card.layoutSubtreeIfNeeded()

        XCTAssertEqual(card.layer?.cornerRadius, FFCardStackVisual.cornerRadius)
        XCTAssertEqual(card.layer?.cornerCurve, .continuous, "可见卡外层必须羊角螺线")
        let clip = card.clipContainerForTesting
        XCTAssertNotNil(clip, "可见卡必须有内层裁切壳")
        XCTAssertEqual(clip?.layer?.cornerRadius, FFCardStackVisual.cornerRadius)
        XCTAssertEqual(clip?.layer?.cornerCurve, .continuous, "内层裁切壳必须羊角螺线")

        let under = FFUnderCardView(depth: 1)
        under.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        under.layoutSubtreeIfNeeded()
        XCTAssertEqual(under.layer?.cornerCurve, .continuous, "底层堆叠卡必须羊角螺线")

        let glass = FFGlassCardView(cornerRadius: FFVisualTokens.Radius.panel)
        glass.frame = NSRect(x: 0, y: 0, width: 320, height: 200)
        glass.layoutSubtreeIfNeeded()
        XCTAssertEqual(glass.layer?.cornerCurve, .continuous, "玻璃卡片宿主层必须羊角螺线")
    }

    /// 连续曲率路径必须与 SwiftUI `Path(roundedRect:style:.continuous)` 逐点一致，
    /// 否则 AppKit 自绘的描边/阴影会与 SwiftUI 侧的圆角错开半个像素。
    func testContinuousCornerPathMatchesSwiftUIPointwise() {
        let cases: [(NSRect, CGFloat)] = [
            (NSRect(x: 0, y: 0, width: 100, height: 100), 16),
            (NSRect(x: 12, y: 7, width: 200, height: 120), 14),
            (NSRect(x: 0, y: 0, width: 320, height: 200), 12),
        ]
        for (rect, radius) in cases {
            let reference = Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath
            let built = FFContinuousCornerPath.cgPath(in: rect, cornerRadius: radius)
            let mismatch = FFPathDiff.firstMismatch(reference, built, tolerance: 0.0005)
            XCTAssertNil(mismatch,
                         "矩形 " + NSStringFromRect(rect) + " r=" + String(describing: radius)
                         + " 与 SwiftUI 连续曲率不一致：" + (mismatch.map { String(describing: $0) } ?? ""))
        }
    }

    /// 复合轮廓（面板 + 顶部凸标签 + 内凹接缝）的每个外凸圆角也必须是羊角螺线。
    /// 无标签时它必须与 `FFContinuousCornerPath` 的整矩形完全等价。
    func testTabSilhouetteCornersUseContinuousCurves() {
        let panel = NSRect(x: 8, y: 8, width: 540, height: 800)
        let plain = FFTabSilhouette.composite(panel: panel, tab: nil)
        let reference = FFContinuousCornerPath.cgPath(in: panel,
                                                     cornerRadius: FFTabSilhouette.panelCorner)
        XCTAssertNil(FFPathDiff.firstMismatch(reference, plain.cgPath, tolerance: 0.0005),
                     "无标签时合并轮廓必须等于连续曲率矩形")

        let tab = NSRect(x: 36, y: panel.maxY, width: 120,
                         height: FFInteractionPolicy.activeTabHeight)
        let withTab = FFTabSilhouette.composite(panel: panel, tab: tab)
        // 6 个外凸角 × 3 段 + 2 处内凹接缝 = 20 段三次贝塞尔。
        XCTAssertEqual(FFPathDiff.curveCount(withTab.cgPath), 20,
                       "合并轮廓应是 6 个连续曲率角（每角 3 段）+ 2 处接缝")

        let footprint = FFTabSilhouette.tabFootprint(tab: tab, baseline: 0)
        XCTAssertEqual(FFPathDiff.curveCount(footprint.cgPath), 8,
                       "标签背板应是 2 个连续曲率角（每角 3 段）+ 2 处接缝")
    }

    /// 全仓唯一圆角写入口必须同时落半径与曲率，且负半径要夹到 0。
    func testContinuousCornerWriteEntryForcesCurve() {
        let layer = CALayer()
        layer.ff_applyContinuousCorner(9)
        XCTAssertEqual(layer.cornerRadius, 9)
        XCTAssertEqual(layer.cornerCurve, .continuous)
        layer.ff_applyContinuousCorner(-4)
        XCTAssertEqual(layer.cornerRadius, 0, "负半径必须夹到 0，否则 CoreAnimation 抛异常")
        XCTAssertEqual(layer.cornerCurve, .continuous)
    }
}

/// 路径逐点比较的小工具（K01 测试专用）。
enum FFPathDiff {

    struct Mismatch: CustomStringConvertible {
        let index: Int
        let detail: String
        var description: String { "第 " + String(index) + " 个元素：" + detail }
    }

    /// 逐元素比较两个路径；允许 `NSBezierPath.close()` 在末尾多补一个 moveTo。
    static func firstMismatch(_ lhs: CGPath, _ rhs: CGPath, tolerance: CGFloat) -> Mismatch? {
        let left = elements(of: lhs)
        let right = elements(of: rhs)
        var count = max(left.count, right.count)
        if right.count == left.count + 1, right.last?.kind == "M" { count = left.count }
        if left.count == right.count + 1, left.last?.kind == "M" { count = right.count }
        for index in 0..<count {
            guard index < left.count, index < right.count else {
                return Mismatch(index: index,
                                detail: "元素数不同：" + String(left.count) + " vs " + String(right.count))
            }
            let a = left[index]
            let b = right[index]
            guard a.kind == b.kind, a.points.count == b.points.count else {
                return Mismatch(index: index,
                                detail: a.kind + "/" + String(a.points.count)
                                    + " vs " + b.kind + "/" + String(b.points.count))
            }
            for (offset, pair) in zip(a.points, b.points).enumerated() {
                guard abs(pair.0.x - pair.1.x) <= tolerance,
                      abs(pair.0.y - pair.1.y) <= tolerance else {
                    return Mismatch(index: index,
                                    detail: "点 " + String(offset) + " (" + String(describing: pair.0.x)
                                        + ", " + String(describing: pair.0.y) + ") vs ("
                                        + String(describing: pair.1.x) + ", "
                                        + String(describing: pair.1.y) + ")")
                }
            }
        }
        return nil
    }

    static func curveCount(_ path: CGPath) -> Int {
        elements(of: path).filter { $0.kind == "C" }.count
    }

    private struct Element {
        let kind: String
        let points: [CGPoint]
    }

    private static func elements(of path: CGPath) -> [Element] {
        var result: [Element] = []
        path.applyWithBlock { raw in
            let element = raw.pointee
            switch element.type {
            case .moveToPoint:
                result.append(Element(kind: "M", points: [element.points[0]]))
            case .addLineToPoint:
                result.append(Element(kind: "L", points: [element.points[0]]))
            case .addQuadCurveToPoint:
                result.append(Element(kind: "Q", points: [element.points[0], element.points[1]]))
            case .addCurveToPoint:
                result.append(Element(kind: "C",
                                      points: [element.points[0], element.points[1], element.points[2]]))
            case .closeSubpath:
                result.append(Element(kind: "Z", points: []))
            @unknown default:
                break
            }
        }
        return result
    }
}
