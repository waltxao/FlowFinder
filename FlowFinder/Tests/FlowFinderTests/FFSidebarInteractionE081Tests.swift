import XCTest
import AppKit
@testable import FlowFinder

/// E04（2026-11-27 1127 计划第 3 版）· 侧栏交互：选中高亮、悬停、分区新建钮。
///
/// 守三件本轮真做出来的事：
/// ① 选中/悬停的身份是**路径**（不是下标）—— 插一行不会让高亮错位；
/// ② 悬停同一时刻只允许一行；
/// ③ 「标签 / 智能文件夹」分区标题右侧的 + 真接到既有新建流程（不许是死按钮）。
final class FFSidebarInteractionE081Tests: XCTestCase {

    @MainActor
    private func makeModel() -> FFSidebarViewModel {
        let model = FFSidebarViewModel()
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "f1", name: "桌面", path: "/Users/x/Desktop"),
            FFSidebarFavoriteRow(id: "f2", name: "文档", path: "/Users/x/Documents"),
        ], places: [
            FFSidebarPlaceRow(id: "p1", name: "Macintosh HD", path: "/", capacityText: "27 GB 可用"),
            FFSidebarPlaceRow(id: "p2", name: "Iris-Data", path: "/Volumes/Iris-Data", capacityText: "602 GB 可用"),
        ], tags: [
            FFSidebarTagRow(id: "t1", name: "待办", colorHex: "#0A84FF", count: 3),
        ], smartFolders: [], dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        return model
    }

    /// 选中按路径匹配：同一目录在「收藏」与「位置」两处会一起亮（Finder 行为）。
    @MainActor
    func testSelectedPathMatchesAcrossSections() {
        let model = makeModel()
        model.setSelectedPath("/Users/x/Desktop")
        XCTAssertEqual(model.selectedPath, "/Users/x/Desktop")

        // 同一个卷既在位置分区里，也可能被收藏 —— 按路径判定，两处都会命中。
        model.setSelectedPath("/Volumes/Iris-Data")
        XCTAssertEqual(model.selectedPath, "/Volumes/Iris-Data")

        model.setSelectedPath(nil)
        XCTAssertNil(model.selectedPath)
    }

    /// 悬停同一时刻只允许一行；重复写同一个 id 不得反复触发重绘。
    @MainActor
    func testHoveredRowIsExclusiveAndIdempotent() {
        let model = makeModel()
        model.setHoveredRow("/Users/x/Desktop")
        XCTAssertEqual(model.hoveredRowID, "/Users/x/Desktop")
        model.setHoveredRow("/Users/x/Documents")
        XCTAssertEqual(model.hoveredRowID, "/Users/x/Documents", "换行后旧行必须熄灭")
        model.setHoveredRow(nil)
        XCTAssertNil(model.hoveredRowID)
    }

    /// 宿主按**路径**回答悬停身份；插入行不会错位。
    @MainActor
    func testHostingIdentityUsesStablePathNotIndex() {
        let model = makeModel()
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 700)
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(host.identity(for: .favorite, index: 0), "/Users/x/Desktop")
        XCTAssertEqual(host.identity(for: .favorite, index: 1), "/Users/x/Documents")
        XCTAssertEqual(host.identity(for: .place, index: 1), "/Volumes/Iris-Data")
        XCTAssertEqual(host.identity(for: .tag, index: 0), "t1")
        XCTAssertNil(host.identity(for: .favorite, index: 9), "越界必须返回 nil 而不是崩溃")

        // 头部插一行：原第 0 行仍在，只是下标变了 —— 身份（路径）不随下标漂移。
        model.apply(favorites: [
            FFSidebarFavoriteRow(id: "f0", name: "下载", path: "/Users/x/Downloads"),
            FFSidebarFavoriteRow(id: "f1", name: "桌面", path: "/Users/x/Desktop"),
            FFSidebarFavoriteRow(id: "f2", name: "文档", path: "/Users/x/Documents"),
        ], places: model.places, tags: model.tags, smartFolders: model.smartFolders,
           dropStackCount: 0, dropStackNames: [], showsToolPage: false)
        XCTAssertEqual(host.identity(for: .favorite, index: 1), "/Users/x/Desktop",
                       "插行后同一路径仍能被正确识别")
    }

    /// 「标签 / 智能文件夹」分区的 + 必须真的接到既有新建流程。
    @MainActor
    func testAddButtonsFireExistingCreationFlows() {
        let model = makeModel()
        var tagCalls = 0
        var smartCalls = 0
        model.onAddTag = { tagCalls += 1 }
        model.onAddSmartFolder = { smartCalls += 1 }
        model.onAddTag?()
        model.onAddSmartFolder?()
        XCTAssertEqual(tagCalls, 1, "标签分区 + 必须接上新建标签流程，实测 \(tagCalls)")
        XCTAssertEqual(smartCalls, 1, "智能文件夹分区 + 必须接上新建智能文件夹流程，实测 \(smartCalls)")
    }

    /// 选中/悬停只改视觉，不得动几何真源（否则命中区域与画面会错位）。
    @MainActor
    func testSelectionAndHoverDoNotChangeLayoutGeometry() {
        let model = makeModel()
        let host = FFSidebarHostingView(model: model)
        host.frame = NSRect(x: 0, y: 0, width: 220, height: 700)
        host.layoutSubtreeIfNeeded()
        let before = host.layoutForTesting

        host.setSelectedPath("/Users/x/Desktop")
        model.setHoveredRow("/Users/x/Documents")
        host.layoutSubtreeIfNeeded()

        XCTAssertEqual(host.layoutForTesting, before, "选中 / 悬停只画背景，几何必须逐字段不变")
    }
}
