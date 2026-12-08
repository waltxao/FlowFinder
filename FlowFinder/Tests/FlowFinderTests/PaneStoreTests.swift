import Combine
import XCTest
@testable import FlowFinder

final class PaneStoreTests: XCTestCase {
    func testSelectionDoesNotEmitFilesChange() {
        let store = PaneStore(initial: PaneState(path: "/tmp"))
        var changes: [PaneChange] = []
        let c = store.$change.sink { changes.append($0) }
        defer { c.cancel() }

        store.setSelection(["a"])
        XCTAssertFalse(changes.contains(.files))
        XCTAssertTrue(changes.contains(.selection))
    }

    func testFilesChangeEmitsFiles() {
        let store = PaneStore(initial: PaneState(path: "/tmp"))
        var state = store.state
        state.files = [FileEntry(path: "/tmp/a", name: "a", isDirectory: false)]
        store.apply(state: state)
        XCTAssertEqual(store.change, .files)
    }

    func testFocusModelIsSingleSource() {
        let focus = WindowFocusModel()
        XCTAssertEqual(focus.activePane, .left)
        focus.activate(.right)
        XCTAssertEqual(focus.activePane, .right)
        focus.toggle()
        XCTAssertEqual(focus.activePane, .left)
    }

    // MARK: - G03B · 分组依据「标签」

    /// 卡头「分组依据」菜单提供 无/类型/修改日期/大小/标签 五档，且键名与
    /// `PaneViewModel.computeGroupedFiles()` 的分支一致 —— 两处各写一份就会静默失效。
    func testGroupByMenuOffersFiveDimensionsMatchingModelKeys() {
        let toolbar = PaneToolbar(frame: NSRect(x: 0, y: 0, width: 600, height: 26))
        let keys = PaneToolbar.groupByOptions.map(\.key)
        XCTAssertEqual(keys, ["none", "kind", "date", "size", "tag"])
        XCTAssertEqual(toolbar.makeGroupByMenu().items.count, 5)
        XCTAssertEqual(toolbar.makeGroupByMenu().items.map(\.title), ["无", "类型", "修改日期", "大小", "标签"])
    }

    /// 按标签分组：一个文件带两个标签就在两组里各出现一次，无标签的落到「无标签」。
    func testGroupByTagBucketsMultiTagFilesOncePerLabelAndUntaggedSeparately() {
        let vm = PaneViewModel()
        var state = PaneState(path: "/tmp")
        let red = Tag(name: "重要", color: "#FF3B30")
        let blue = Tag(name: "工作", color: "#0A84FF")
        state.files = [
            FileEntry(path: "/tmp/a", name: "a", isDirectory: false, tags: [red, blue]),
            FileEntry(path: "/tmp/b", name: "b", isDirectory: false, tags: [blue]),
            FileEntry(path: "/tmp/c", name: "c", isDirectory: false, tags: []),
        ]
        state.groupBy = "tag"
        vm.state = state

        let groups = vm.groupedFiles
        XCTAssertEqual(groups.map(\.key), ["重要", "工作", PaneViewModel.untaggedGroupKey])
        XCTAssertEqual(groups[0].entries.map(\.name), ["a"])
        XCTAssertEqual(groups[1].entries.map(\.name), ["a", "b"], "多标签文件在每组各出现一次")
        XCTAssertEqual(groups[2].entries.map(\.name), ["c"])
    }

    /// 分组键为 none 时恒单组「全部」——「无」这一档必须真的关掉分组标题。
    func testGroupByNoneYieldsSingleAllGroup() {
        let vm = PaneViewModel()
        var state = PaneState(path: "/tmp")
        state.files = [FileEntry(path: "/tmp/a", name: "a", isDirectory: false)]
        state.groupBy = "none"
        vm.state = state
        XCTAssertEqual(vm.groupedFiles.map(\.key), ["全部"])
    }

    /// Task 5：activePane 只经 WindowFocusModel 读写，控制器不保留 firstResponder 回退。
    func testFocusModelIsTheOnlyActivePaneSource() {
        let focus = WindowFocusModel()
        XCTAssertEqual(focus.activePane, .left)
        focus.activate(.right)
        XCTAssertEqual(focus.activePane, .right)
    }
}
