import XCTest
import AppKit
@testable import FlowFinder

/// Wave 3 · W3-2.3：Mode 1 卡片尺寸体系（等宽联动 / 比例吸附 / 双击均分 / 超宽解锁 4+ 栏）。
///
/// 这组的共同主题是「用户拖出来的宽度必须记得住、且能落回整档」：
///   · 偏好宽度真的参与栏数推导（旧实现被 `_ =` 掉了，拖完就弹回）；
///   · 吸附只发生在 ±14pt 内，带外保持拖动终态（否则「拖多少变多少」被推翻）；
///   · 双击中缝 = 放弃偏好、回到等分（不是「再吸一档」）。
final class FFPlan10CR3SizingMode1Tests: XCTestCase {

    // MARK: - 1. ±14pt 吸附命中四档

    func testSnapsToHundredPercent() {
        // 舞台 1400、单栏：目标卡宽 = 1400（无柄）。
        let available: CGFloat = 1400
        let target = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 1)
        let hit = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: target + 9, available: available)
        XCTAssertEqual(hit.snappedColumns, 1, "100% 档必须命中（+9 在 14pt 容差内）")
        XCTAssertEqual(hit.width, target, accuracy: 0.01, "命中后必须返回该档精确宽度")
    }

    func testSnapsToFiftyPercent() {
        let available: CGFloat = 1400
        let target = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 2)
        for offset in [-14.0, -7.0, 0.0, 7.0, 14.0] {
            let hit = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: target + CGFloat(offset),
                                                            available: available)
            XCTAssertEqual(hit.snappedColumns, 2,
                           "50% 档：偏移 \(offset) 仍须命中")
        }
    }

    func testSnapsToThirdAndQuarter() {
        // 三栏需要 ≥1370pt 的可用宽度门槛，这里给足。
        let available: CGFloat = 2200
        let third = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 3)
        let hit3 = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: third + 10, available: available)
        XCTAssertEqual(hit3.snappedColumns, 3, "33.3% 档必须命中")

        let quarter = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 4)
        let hit4 = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: quarter - 10, available: available)
        XCTAssertEqual(hit4.snappedColumns, 4, "25% 档必须命中")
    }

    /// 容差外必须**不**吸附（保持拖动终态）。
    func testOutsideToleranceIsNotSnapped() {
        let available: CGFloat = 1400
        let target = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 2)
        let hit = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: target + 40, available: available)
        XCTAssertNil(hit.snappedColumns, "超出 ±14pt 不得强行吸附")
        XCTAssertEqual(hit.width, target + 40, accuracy: 0.01, "带外必须原样返回")
    }

    // MARK: - 2. 低于 380pt 硬下限钳位

    func testClampsBelowMinCardWidth() {
        let available: CGFloat = 700
        let hit = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: 200, available: available)
        XCTAssertGreaterThanOrEqual(hit.width, FFDeckLayoutMath.minCardWidth - 0.01,
                                    "任何情况下不得返回小于 380 的卡宽")
        XCTAssertNil(hit.snappedColumns, "被钳位时不算命中任何比例档")
    }

    /// 吸附目标本身放不下时（超窄舞台的 4 等分会跌破下限）不选它。
    func testUnreachableRatiosAreSkipped() {
        let available: CGFloat = 1200
        // 4 等分 = (1200 - 30)/4 ≈ 292 < 380，不可作为吸附目标。
        let quarter = FFDeckLayoutMath.cardWidth(available: available, visibleCount: 4)
        XCTAssertLessThan(quarter, FFDeckLayoutMath.minCardWidth)
        let hit = FFDeckLayoutMath.snappedRatioCardWidth(rawWidth: quarter, available: available)
        XCTAssertNotEqual(hit.snappedColumns, 4, "放不下的比例档不得被选中")
    }

    // MARK: - 3. 偏好宽度参与栏数推导（旧实现被 `_ =` 掉）

    func testPreferredWidthDrivesColumnCount() {
        let windowWidth: CGFloat = 2200
        let available = FFDeckLayoutMath.availableWidth(windowWidth: windowWidth,
                                                        sidebarVisible: false)
        // 偏好 600：n 栏时每卡 = (available - (n-1)*10)/n，取仍 ≥600 的最大 n。
        let expected = (1...FFDeckLayoutMath.maxVisibleCount).reduce(1) { best, n in
            let w = FFDeckLayoutMath.cardWidth(available: available, visibleCount: n)
            return w >= 600 - 0.5 ? n : best
        }
        let m = FFDeckLayoutMath.compute(windowWidth: windowWidth,
                                         sidebarVisible: false,
                                         preferredCardW: 600,
                                         totalCards: 6)
        XCTAssertEqual(m.visibleCount, expected,
                       "偏好 600 时栏数必须按「每卡仍 ≥600」推导，而不是被忽略")
        XCTAssertGreaterThanOrEqual(m.cardWidth, 600 - 0.5,
                                    "推导结果必须真的满足偏好宽度")
        XCTAssertLessThanOrEqual(m.visibleCount, FFDeckLayoutMath.maxVisibleCount,
                                 "不得超过 6 槽硬上限")
    }

    /// 偏好为 0（默认 / 双击复位后）走自动等分。
    func testZeroPreferenceFallsBackToAutoEvenSplit() {
        let windowWidth: CGFloat = 1400
        let auto = FFDeckLayoutMath.compute(windowWidth: windowWidth,
                                            sidebarVisible: false,
                                            preferredCardW: 0,
                                            totalCards: 4)
        let available = FFDeckLayoutMath.availableWidth(windowWidth: windowWidth,
                                                        sidebarVisible: false)
        XCTAssertEqual(auto.cardWidth,
                       FFDeckLayoutMath.cardWidth(available: available,
                                                  visibleCount: auto.visibleCount),
                       accuracy: 0.01,
                       "偏好为 0 时必须回到等宽均分")
    }

    /// 单栏忽略偏好（单卡恒铺满，没有「几栏」可言）。
    func testSinglePaneIgnoresPreference() {
        let m = FFDeckLayoutMath.compute(windowWidth: 1400,
                                         sidebarVisible: false,
                                         preferredCardW: 380,
                                         totalCards: 4,
                                         singlePane: true)
        XCTAssertEqual(m.visibleCount, 1)
        XCTAssertEqual(m.lockedCount, 0, "单栏锁区恒为空")
    }

    // MARK: - 4. 超宽屏仍受图 A 三卡上限约束（旧「解锁 4+ 栏」口径已被取代）

    func testUltraWideStageUnlocksFourPlusColumns() {
        let windowWidth: CGFloat = 2200
        let m = FFDeckLayoutMath.compute(windowWidth: windowWidth,
                                         sidebarVisible: false,
                                         preferredCardW: 0,
                                         totalCards: 6)
        // 图 A 定案 · 三卡上限（2026-12-18，P0-8）：旧「2200pt 解锁 4+ 栏」已被取代 ——
        // 再宽的舞台也最多同时完整显示 3 张前景卡，超出部分进入左右薄纸叠边。
        XCTAssertEqual(m.visibleCount, 3,
                       "图 A 三卡上限：2200pt 舞台也只显示 3 张完整前景卡")
        XCTAssertGreaterThanOrEqual(m.visibleCount, 3,
                                    "2200pt 舞台至少应给满 3 张（不得因旧逻辑被误压回更少）")
        XCTAssertGreaterThanOrEqual(m.cardWidth, FFDeckLayoutMath.minCardWidth - 0.01,
                                    "三卡上限下每卡仍须 ≥380")
        XCTAssertLessThanOrEqual(m.visibleCount, FFDeckLayoutMath.maxVisibleCount)
    }

    /// 栏数与卡宽的联合解必须自洽：n 栏 × 卡宽 + (n-1) 柄 = 可用宽度。
    func testColumnAndWidthStayConsistent() {
        for width in [900.0, 1200.0, 1400.0, 2200.0, 3000.0] {
            let available = FFDeckLayoutMath.availableWidth(windowWidth: width, sidebarVisible: false)
            let m = FFDeckLayoutMath.compute(windowWidth: width,
                                             sidebarVisible: false,
                                             preferredCardW: 0,
                                             totalCards: 6)
            let handles = CGFloat(max(0, m.visibleCount - 1)) * FFDeckLayoutMath.handleWidth
            XCTAssertEqual(CGFloat(m.visibleCount) * m.cardWidth + handles,
                           available, accuracy: 0.5,
                           "宽度 \(width)：栏数与卡宽必须精确铺满可用宽度")
        }
    }

    // MARK: - 5. 双击清空偏好

    @MainActor
    func testDoubleClickSeamClearsPreferenceAndRestoresEvenSplit() {
        let stage = FFCardDeckStageController()
        stage.preferredCardWidth = 600
        stage.resetPreferredCardWidthToAuto()
        XCTAssertEqual(stage.preferredCardWidth, 0,
                       "双击中缝必须清空偏好宽度（回到自动等分）")
    }
}