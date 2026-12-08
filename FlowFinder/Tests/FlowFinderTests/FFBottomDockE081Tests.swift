import XCTest
import AppKit
@testable import FlowFinder

/// E01 / E02 / E03（2026-11-27 1127 计划第 3 版）· 245pt 展开详情大卡 + 底坞完整性。
///
/// 这一组盯的是「底坞做完没做完」——此前 168pt 展开卡里缩略图最大只能到 96pt、
/// 元数据只可见 6 行，与设计稿有肉眼可见的差距；245pt 是用户拍板的 A 方案。
final class FFBottomDockE081Tests: XCTestCase {

    // MARK: - E01 · 245pt 契约与避让链

    func testExpandedDockHeightContractIs245AndUpdatesListAvoidance() {
        XCTAssertEqual(FFDockLayoutContract.expandedHeight, 245, accuracy: 0.5, "展开详情大卡必须是 245pt（用户裁定 A）")
        XCTAssertEqual(FFDetailsTier.expanded.rawValue, 245, accuracy: 0.5)
        // H03（2026-12-01）：浮空量 8 → 12，展开态避让 253 → 257、抽屉态 389 → 393。
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .expandedCard), 257, accuracy: 0.5, "展开态内容避让 = 245 + 12")
        XCTAssertEqual(FFDockLayoutContract.bottomOverlayInset(for: .expandedCard, terminalOpen: true), 393, accuracy: 0.5, "抽屉打开 + 展开卡 = 245 + 12 + 136")
        XCTAssertEqual(FFDetailsLayoutPolicy.snapThreshold, 144.5, accuracy: 0.01)
    }

    /// 宽卡主药丸不得再被钉死在 176pt（真缺陷：1400pt 卡上文件名照样被硬截）。
    func testFocusedSelectedPillExpandsOnWideCardsAndKeepsActionSlots() {
        let model = FFBottomDockViewModel()
        model.setState(.focusedSelected)
        model.updateSelection(count: 1, thumbnails: [], allWritable: true,
                             allDeletable: true, visibleCardCount: 2,
                             hasOtherWritableTarget: true)
        model.updateCardWidth(1400)
        let slots = model.slots
        XCTAssertTrue(slots.contains(.ai), "AI 圆钮必须恒定最右")
        XCTAssertTrue(slots.contains { if case .action = $0 { return true } else { return false } }, "宽卡必须外露动作圆钮，实测 \(slots)")
        XCTAssertFalse(slots.contains(.overflow), "1400pt 宽卡装得下全部动作，不该出现溢出钮")
    }

    // MARK: - E02 · 展开详情大卡的度量与内容

    func testInspectorThumbnailClampsBetween64And156() {
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(400, cardWidth: 1400), 156, accuracy: 0.5, "宽卡上限 156pt")
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(10, cardWidth: 1400), 64, accuracy: 0.5, "下限 64pt")
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(120, cardWidth: 1400), 120, accuracy: 0.5, "区间内原样")
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(200, cardWidth: 300), 102, accuracy: 0.5, "窄卡按 34% 钳制")
        XCTAssertEqual(FFBottomDockInspectorMetrics.clampThumb(200, cardWidth: 100), 64, accuracy: 0.5, "极窄卡也不得低于 64")
    }

    func testInspectorMetadataVariesByFileTypeAndPinsHeader() {
        let png = FileEntry(path: "/tmp/a.png", name: "a.png", isDirectory: false, size: 14_889_216)
        let mov = FileEntry(path: "/tmp/b.mov", name: "b.mov", isDirectory: false, size: 412_000_000)
        let zip = FileEntry(path: "/tmp/c.zip", name: "c.zip", isDirectory: false, size: 1_000)
        let folder = FileEntry(path: "/tmp/d", name: "d", isDirectory: true, size: 0)
        let img = FFBottomDockInspectorContent.make(entries: [png])
        let vid = FFBottomDockInspectorContent.make(entries: [mov])
        let arc = FFBottomDockInspectorContent.make(entries: [zip])
        let dir = FFBottomDockInspectorContent.make(entries: [folder])

        XCTAssertEqual(img.fileName, "a.png")
        // M01B：图片补「分辨率 + 色彩空间」两项（只读文件头，不解码像素），8 项。
        XCTAssertEqual(img.fields.count, 8, "单文件图片 8 项元数据（含分辨率/色彩空间），实测 \(img.fields.count)")
        XCTAssertTrue(img.fields.contains { $0.key == "分辨率" }, "图片必须标分辨率，实测 \(img.fields.map(\.key))")
        XCTAssertTrue(img.fields.contains { $0.key == "色彩空间" }, "图片必须标色彩空间，实测 \(img.fields.map(\.key))")
        XCTAssertTrue(vid.fields.contains { $0.key == "时长" }, "音视频必须标时长，实测 \(vid.fields.map(\.key))")
        XCTAssertTrue(arc.fields.contains { $0.key == "包含项目" }, "压缩包必须标包含项目，实测 \(arc.fields.map(\.key))")
        XCTAssertTrue(arc.fields.contains { $0.key == "压缩包大小" }, "压缩包必须标「压缩包大小」，实测 \(arc.fields.map(\.key))")
        XCTAssertTrue(dir.fields.contains { $0.key == "递归总大小" }, "文件夹必须标「递归总大小」，实测 \(dir.fields.map(\.key))")
        XCTAssertTrue(dir.fields.contains { $0.key == "包含项目" })
        XCTAssertNotEqual(img.fields.map(\.key), vid.fields.map(\.key), "图片与视频的元数据不得完全相同")

        let multi = FFBottomDockInspectorContent.make(entries: [png, mov])
        XCTAssertEqual(multi.selectionCount, 2)
        XCTAssertEqual(multi.fileName, "已选 2 个项目")
        XCTAssertTrue(multi.fields.contains { $0.key == "合计大小" })
    }

    // MARK: - E03 · AI 条 + 上方 5 枚快速整理药丸

    @MainActor
    func testAICommandModeShowsQuickOrganizeRulePillsAndEscCloses() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        let bar = ExpandableDetailsBar(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        container.layoutSubtreeIfNeeded()

        XCTAssertFalse(bar.quickOrganizeRuleRowVisibleForTesting, "AI 条没开时药丸条必须隐藏")
        bar.openAICommandBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.quickOrganizeRuleRowVisibleForTesting, "AI 条打开必须浮出规则药丸条")
        XCTAssertEqual(bar.quickOrganizeRuleTitlesForTesting,
                       ["按类型整理", "按日期整理", "批量重命名", "清理重复与残留", "发票与截图归集"],
                       "规则药丸文案/顺序必须与设计稿一致，实测 \(bar.quickOrganizeRuleTitlesForTesting)")

        bar.closeAICommandBar()
        container.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.quickOrganizeRuleRowVisibleForTesting, "关闭后药丸条必须收起")
    }

    /// 5 枚药丸的动作必须与 FFQuickOrganizeAction 一一对应（不许有死按钮）。
    @MainActor
    func testQuickOrganizeRulesMapToRealActions() {
        let rules = ExpandableDetailsBar.quickOrganizeRules
        XCTAssertEqual(rules.count, 5)
        XCTAssertEqual(Set(rules.map(\.action)).count, 5, "5 条规则不得映射到同一个动作")
        // 计划原文：前 4 条是本地规则，只有「发票与截图归集」需要 AI 语义。
        XCTAssertEqual(rules.filter(\.isAI).count, 1, "只有「发票与截图归集」走 AI 语义")
        XCTAssertEqual(rules.first(where: { $0.action == .byFileType })?.isAI, false, "按类型整理是纯本地规则")
    }
}
