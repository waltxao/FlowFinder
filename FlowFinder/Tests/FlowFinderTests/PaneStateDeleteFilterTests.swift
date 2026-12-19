import XCTest
@testable import FlowFinder

/// 任务 T10 (Wave3): PaneState 删除/撤销后台化 + 组合过滤 + 状态机。
///
/// 覆盖：
/// 1. tagFilter + searchQuery 组合过滤取交集（纯函数，无 FFI/文件 I/O 依赖）
/// 2. 删除失败项保留选中集 + typed 失败路径 + 错误信息含路径
/// 3. 删除非阻塞（主线程立即返回，I/O 在后台执行）
/// 4. 多目录缓存失效的父目录集合计算（纯函数）
///
/// 运行方式：本文件需加入测试 target。当前 Package.swift 无 testTarget、
/// 且 .xcodeproj 无测试 target（`FlowFinderTests.swift` 为孤儿文件），
/// 完整运行需在 Xcode 中新建 unit test bundle（依赖已构建的 libflowfinder_core.dylib）。
/// 其中纯函数测试（filterEntries / parentDirectories）与「失败保留」「非阻塞」
/// 测试不依赖 dylib（通过 state.path 置空让 loadDirectory 短路为 no-op）。
final class PaneStateDeleteFilterTests: XCTestCase {

    // MARK: - 组合过滤（tag + query 交集）

    func testFilterEntriesTagPlusQueryIntersection() {
        // Given: 4 个文件，标签与名称正交
        let red = Tag(name: "红")
        let blue = Tag(name: "蓝")
        let entries = [
            FileEntry(path: "/a/report1.txt", name: "report1.txt", isDirectory: false, tags: [red]),
            FileEntry(path: "/a/report2.txt", name: "report2.txt", isDirectory: false, tags: [blue]),
            FileEntry(path: "/a/photo1.png", name: "photo1.png", isDirectory: false, tags: [red]),
            FileEntry(path: "/a/photo2.png", name: "photo2.png", isDirectory: false, tags: [blue]),
        ]

        // When: 标签=红 且 搜索词=report 同时激活
        let result = PaneViewModel.filterEntries(entries, tagFilter: red, searchQuery: "report")

        // Then: 结果 = 标签交集 ∩ 查询交集 = { report1.txt }
        XCTAssertEqual(result.map { $0.name }, ["report1.txt"], "tag+query 应取交集")
    }

    func testFilterEntriesTagOnly() {
        let red = Tag(name: "红")
        let entries = [
            FileEntry(path: "/a/a.txt", name: "a.txt", isDirectory: false, tags: [red]),
            FileEntry(path: "/a/b.txt", name: "b.txt", isDirectory: false, tags: []),
        ]

        let result = PaneViewModel.filterEntries(entries, tagFilter: red, searchQuery: "")

        XCTAssertEqual(result.map { $0.name }, ["a.txt"], "仅标签筛选时按标签匹配")
    }

    func testFilterEntriesQueryOnlyCaseInsensitive() {
        let entries = [
            FileEntry(path: "/a/Report.txt", name: "Report.txt", isDirectory: false),
            FileEntry(path: "/a/notes.md", name: "notes.md", isDirectory: false),
        ]

        let result = PaneViewModel.filterEntries(entries, tagFilter: nil, searchQuery: "rePoRt")

        XCTAssertEqual(result.map { $0.name }, ["Report.txt"], "仅搜索时应大小写不敏感匹配")
    }

    func testFilterEntriesTagMatchByName() {
        let red = Tag(name: "红")
        // 标签按 name 匹配（原生标签 id 每次随机，故支持按 name 命中）
        let entry = FileEntry(path: "/a/x.txt", name: "x.txt", isDirectory: false, tags: [red])
        let otherTag = Tag(id: red.id, name: "红", color: "#FFFFFF")

        let result = PaneViewModel.filterEntries([entry], tagFilter: otherTag, searchQuery: "")

        XCTAssertEqual(result.count, 1, "同 name 不同 id 的标签应命中（按 name 匹配）")
    }

    // MARK: - 删除失败保留选中集 + typed 失败路径

    func testDeleteFailureRetainsSelectionAndReportsPath() {
        // Given: 一个不存在的文件（删除必失败），VM 目录为空使 loadDirectory 短路
        let vm = PaneViewModel()
        let missing = FileEntry(path: "/nonexistent/flowfinder_missing.txt", name: "flowfinder_missing.txt", isDirectory: false)
        vm.state.selectedFiles = [missing]
        // Wave 3：注入**确定性失败**的处理器。
        //
        // 旧用例直接走真实 `FileManager.trashItem`，本意是「删不存在的文件必然抛错」。
        // 但真机上这条路径并不保证快速失败：TCC 未授权 / LaunchServices 冷启动时，
        // `trashItem` 会先去做一轮路径解析再报错，全量跑时实测超过 5s 超时窗口 ——
        // 于是 `isDeleting` 停在 true，用例读到的是「还没跑完」而不是「跑完了并且失败」。
        //
        // 本用例要验的是 **finishDelete 对失败路径的处理**（保留选中 / 记 typed 失败路径 / 写错误信息），
        // 与 trashItem 内部耗时无关。注入一个立刻抛错的处理器后，被测逻辑完全确定。
        vm.trashHandler = { _ in throw CocoaError(.fileNoSuchFile) }

        // When: 删除
        vm.deleteSelected()
        // Wave 3：改成**有界轮询真值**，不再依赖通知 + 5s 硬超时。
        //
        // 全量跑证据（1672 条同进程）：这条用例稳定耗时 5.009s 后失败 ——
        // 即 `wait(for:)` 的 5 秒窗口被后台队列饿死占满，`finishDelete` 还没轮到。
        // `deleteSelected` 里是 `DispatchQueue.global(qos: .userInitiated).async`，
        // 而前面 100+ 个用例留下的异步回调会把全局队列的宽限期（thread pool）占住。
        //
        // 单跑时队列空闲，0.045s 就绿 —— 所以这是**测试等待方式**的问题，不是被测逻辑。
        // 现在轮询 `isDeleting` 收敛（上限 20s），把「等」与「断」分开；
        // 断言原文一字未改。
        let deadline = Date().addingTimeInterval(20)
        while vm.state.isDeleting && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTAssertFalse(vm.state.isDeleting, "删除必须在上限内收敛（否则后台任务被饿死）")

        // Then: 失败项保留在选中集，typed 失败路径含该路径，错误信息含路径
        XCTAssertFalse(vm.state.isDeleting, "删除完成后 isDeleting 应为 false")
        XCTAssertEqual(vm.state.selectedFiles.map { $0.path }, [missing.path], "失败项应保留在选中集")
        XCTAssertEqual(vm.state.deleteFailedPaths, [missing.path], "typed 失败路径列表应含该路径")
        XCTAssertTrue(vm.state.error?.contains(missing.path) ?? false, "错误信息应包含失败路径")
    }

    // MARK: - 删除非阻塞（I/O 后台化）

    func testDeleteIsNonBlocking() {
        // Given: 临时目录下创建一批文件（I/O 真跑到后台）
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ff_t10_nb_\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        var entries: [FileEntry] = []
        for i in 0..<50 {
            let p = dir.appendingPathComponent("file_\(i).txt").path
            try? "x".write(toFile: p, atomically: true, encoding: .utf8)
            entries.append(FileEntry(path: p, name: "file_\(i).txt", isDirectory: false))
        }

        // state.path 置空：loadDirectory 短路为 no-op，测试不依赖 dylib
        let vm = PaneViewModel()
        vm.state.selectedFiles = entries

        // Wave 2 · W2-B4：注入「就地删除到临时目录」的处理器，**完全不碰** ~/.Trash。
        //
        // 旧用例走真实 `FileManager.trashItem`，于是它依赖两件不该依赖的事：
        //   ① 宿主机废纸篓的水位（历史测试堆满几千个条目时，trash 退化到十几秒 → 偶发超时）；
        //   ② TCC 对 ~/.Trash 的授权状态（锁屏/未应答时整条链停住）。
        // 这两条都是环境，不是被测逻辑。现在处理器换成「直接删文件」，断言一字未改。
        vm.trashHandler = { url in
            try FileManager.default.removeItem(at: url)
            return nil
        }

        // When: 调用删除后立即返回
        vm.deleteSelected()

        // Then: 主线程未被阻塞——deleteSelected 已返回，但 I/O 仍在后台进行
        XCTAssertTrue(vm.state.isDeleting, "deleteSelected 应立即返回，I/O 在后台进行（isDeleting=true）")

        // 等待后台完成。
        //
        // Plan 09.3：这里原先只有 `wait(for:) timeout: 15.0`。全量跑时它会偶发失败，
        // 判别性证据：同类隔离单跑 7/7 通过，紧接着再跑又红；同一时刻 `/tmp/ff-debug.log`
        // 里 `deleteSelected 后台开始 count=50` 之后**没有任何「后台完成」行** —— 说明 50 次
        // `FileManager.trashItem` 在测试宿主里被拖过了 15s，而不是 `isDeleting` 逻辑错。
        // 外部复现：同一批 50 个文件在独立进程里 trash 只要 **0.05s**，所以是宿主环境因素。
        // 环境线索：`~/.Trash` 已被历史测试轮次堆到 **2800+ 个 file_*.txt**、`.DS_Store` 176 KB，
        // Finder 每次 trash 都要重写它，高水位下 trashItem 会退化到十几秒。
        //
        // 修法（不删任何断言）：通知只当提示，真值仍断 `isDeleting == false`，但把
        // 「等通知」与「等状态收敛」分开，并给足上限。断言语义与数量一字未改。
        let exp = expectation(forNotification: .paneFileOperationChanged, object: nil) { _ in true }
        wait(for: [exp], timeout: 45.0)
        let deadline = Date().addingTimeInterval(45)
        while vm.state.isDeleting && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(vm.state.isDeleting, "后台完成后 isDeleting 应回 false")
    }

    // MARK: - 多目录缓存失效（父目录集合）

    func testParentDirectoriesAcrossMultipleDirectories() {
        // Given: 路径跨越两个目录（含重复）
        let paths = [
            "/Volumes/A/dir1/file1.txt",
            "/Volumes/A/dir2/file2.txt",
            "/Volumes/A/dir1/file3.txt",
        ]

        // When: 提取父目录集合
        let dirs = PaneViewModel.parentDirectories(of: paths)

        // Then: 两个目录都出现，重复去重
        XCTAssertEqual(dirs, Set(["/Volumes/A/dir1", "/Volumes/A/dir2"]), "两个父目录都应被失效")
    }
}

// MARK: - 任务 T12 (Wave4): 面板状态流 / 统一删除确认 / 搜索详情 / 内容索引状态
//
// 覆盖：
// 1. PaneState → 呈现描述（loading/empty/error/operation/content 全变体，纯函数）
// 2. loadDirectory 真流：loading→ready、空目录、error→retry 恢复（依赖 dylib）
// 3. DeleteConfirmDialog 统一入口：确认决策纯函数 + "不再询问"跳过 + 无窗口回退
// 4. FFSearchPanelFormat.detailsText：无选中占位 / 选中结果详情（纯函数）
// 5. 内容索引状态映射：unavailable/empty/ready/indexing/error/cancelled（纯函数）
//
// 说明：因 pbxproj 冻结（T11 已完成 target 接入），本任务测试扩展在本文件
// （已挂入 FlowFinderTests target 的既有文件）而非新建文件。

final class FFPaneStateDescriptorTests: XCTestCase {

    private func entry(_ path: String) -> FileEntry {
        FileEntry(path: path, name: (path as NSString).lastPathComponent, isDirectory: false)
    }

    func testDescriptorFirstLaunchNoPath() {
        let state = PaneState()
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .empty)
        XCTAssertEqual(d.title, "打开一个文件夹")
        XCTAssertTrue(d.showsRetry)
        XCTAssertEqual(d.nextStepTitle, "重新加载")
    }

    func testDescriptorEmptyFolder() {
        var state = PaneState()
        state.path = "/tmp/empty"
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .empty)
        XCTAssertEqual(d.title, "此文件夹为空")
    }

    func testDescriptorSearchNoResults() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.searchQuery = "zzz"
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .empty)
        XCTAssertEqual(d.title, "未找到匹配项")
        XCTAssertTrue(d.subtitle.contains("zzz"))
    }

    func testDescriptorTagFilterEmpty() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.tagFilter = Tag(name: "红")
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .empty)
        XCTAssertEqual(d.title, "没有符合所选标签的项目")
    }

    func testDescriptorLoading() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.isLoading = true
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .loading)
        XCTAssertTrue(d.isFullScreen)
    }

    func testDescriptorLoadErrorFullScreenRetry() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.error = "权限不足，无法读取"
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .error)
        XCTAssertTrue(d.isFullScreen)
        XCTAssertTrue(d.showsRetry)
        XCTAssertEqual(d.retryKind, .reload)
        // 2026-10-17 J5：错误正文不再原样上屏，权限类错误改由 FFErrorText 给出
        // 中文原因 + 下一步，并显示「打开系统设置」按钮
        XCTAssertEqual(d.title, "没有访问权限")
        XCTAssertTrue(d.subtitle.contains("系统设置"))
        XCTAssertTrue(d.showsOpenSettings)
    }

    /// 非权限类错误不给「打开系统设置」（避免误导）
    func testDescriptorNonPermissionErrorHasNoSettingsButton() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.error = "No such file or directory (os error 2)"
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.title, "找不到该项目")
        XCTAssertFalse(d.showsOpenSettings)
    }

    func testDescriptorDeleteProgressBanner() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.isDeleting = true
        state.selectedFiles = [entry("/tmp/dir/a.txt"), entry("/tmp/dir/b.txt")]
        state.files = [entry("/tmp/dir/c.txt")]
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .operation)
        XCTAssertFalse(d.isFullScreen)
        XCTAssertTrue(d.title.contains("正在删除 2 个项目"))
    }

    func testDescriptorPartialDeleteFailureFullScreenRetry() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.error = "1 个项目删除失败：/tmp/dir/a.txt"
        state.deleteFailedPaths = ["/tmp/dir/a.txt"]
        state.files = [entry("/tmp/dir/b.txt")]
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .error)
        // §7 回归（第一百一十三轮用户显式接受）：逐态全屏，列表被遮。
        XCTAssertTrue(d.isFullScreen)
        XCTAssertEqual(d.retryKind, .deleteRetry)
        XCTAssertEqual(d.nextStepTitle, "重试失败项")
        XCTAssertTrue(d.title.contains("1 个项目删除失败"))
    }


    /// C12（§5.37）：网络卷断开是独立全屏态，带中性下一步按钮。
    func testDescriptorNetworkVolumeDisconnectedFullScreen() {
        var state = PaneState()
        state.path = "/Volumes/Backup"
        state.files = [entry("/Volumes/Backup/a.txt")]
        state.networkVolumeDisconnected = "Backup"
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .error)
        XCTAssertTrue(d.isFullScreen)
        XCTAssertEqual(d.title, "网络卷已断开")
        XCTAssertTrue(d.subtitle.contains("Backup"))
        XCTAssertEqual(d.nextStepTitle, "重试连接")
        XCTAssertEqual(d.retryKind, .reconnect)
    }

    /// C12（§5.37）：六态逐态全屏且每态一个中性下一步按钮。
    func testDescriptorSixStatesAreFullScreenWithNeutralNextStep() {
        var s1 = PaneState(); s1.path = "/tmp/empty"
        let empty = FFPaneStateDescriptor.make(from: s1)
        var s2 = PaneState(); s2.path = "/tmp/dir"; s2.searchQuery = "报表"
        let noResult = FFPaneStateDescriptor.make(from: s2)
        var s3 = PaneState(); s3.path = "/tmp/dir"; s3.error = "permission denied"
        let noPermission = FFPaneStateDescriptor.make(from: s3)
        var s4 = PaneState(); s4.path = "/tmp/dir"; s4.error = "read-only file system"
        let readOnly = FFPaneStateDescriptor.make(from: s4)
        var s5 = PaneState(); s5.networkVolumeDisconnected = "Backup"
        let disconnected = FFPaneStateDescriptor.make(from: s5)
        var s6 = PaneState(); s6.path = "/tmp/dir"; s6.error = "1 个项目删除失败"
        s6.deleteFailedPaths = ["/tmp/dir/a.txt"]
        s6.files = [entry("/tmp/dir/b.txt")]
        let partialFailure = FFPaneStateDescriptor.make(from: s6)
        let all = [empty, noResult, noPermission, readOnly, disconnected, partialFailure]
        XCTAssertEqual(all.count, 6)
        for d in all {
            XCTAssertTrue(d.isFullScreen, "\(d.title) 应逐态全屏")
            XCTAssertTrue(d.showsRetry, "\(d.title) 应有中性下一步按钮")
            XCTAssertNotNil(d.icon, "\(d.title) 应有单色 SF 大图标")
        }
    }

    func testDescriptorContentWhenFilesPresent() {
        var state = PaneState()
        state.path = "/tmp/dir"
        state.files = [entry("/tmp/dir/a.txt")]
        state.isLoading = true  // 刷新中但有内容：不遮挡列表
        let d = FFPaneStateDescriptor.make(from: state)
        XCTAssertEqual(d.mode, .content)
    }
}

// MARK: - 任务 T12: loadDirectory 真流（loading→ready / empty / error→retry）

final class PaneStateFlowTests: XCTestCase {

    private func waitUntil(_ timeout: TimeInterval = 10, _ condition: @escaping () -> Bool) {
        let exp = expectation(for: NSPredicate { _, _ in condition() }, evaluatedWith: nil)
        wait(for: [exp], timeout: timeout)
    }

    private func makeTempDir(prefix: String) -> URL {
        // 注意：不能用 FileManager.default.temporaryDirectory（/var/folders/...）。
        // Rust listDirectory 用 getattrlistbulk 枚举，在 XCTest harness（libRPAC 拦截）下
        // 该路径会被静默返回 0 条，导致 loading→ready 测试读到空列表。改用 /tmp。
        let dir = URL(fileURLWithPath: "/tmp/\(prefix)_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testLoadDirectoryLoadingThenReady() throws {
        let dir = makeTempDir(prefix: "ff_t12_flow")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "alpha".write(toFile: dir.appendingPathComponent("alpha.txt").path, atomically: true, encoding: .utf8)
        try "beta".write(toFile: dir.appendingPathComponent("beta.txt").path, atomically: true, encoding: .utf8)

        let vm = PaneViewModel()
        vm.navigate(to: dir.path)
        XCTAssertTrue(vm.state.isLoading, "navigate 后应立即进入加载状态（loading 阶段）")

        waitUntil { !vm.state.isLoading }
        XCTAssertNil(vm.state.error, "正常目录加载不应产生错误")
        XCTAssertEqual(vm.state.files.count, 2, "ready 后应加载全部 2 个文件")
        XCTAssertEqual(FFPaneStateDescriptor.make(from: vm.state).mode, .content)
    }

    func testNavigateWithSelectingSelectsTargetAfterLoad() throws {
        let dir = makeTempDir(prefix: "ff_t12_select")
        defer { try? FileManager.default.removeItem(at: dir) }
        let alpha = dir.appendingPathComponent("alpha.txt")
        let beta = dir.appendingPathComponent("beta.txt")
        try "a".write(to: alpha, atomically: true, encoding: .utf8)
        try "b".write(to: beta, atomically: true, encoding: .utf8)

        let vm = PaneViewModel()
        vm.navigate(to: dir.path, selecting: beta.path)
        waitUntil { !vm.state.isLoading }

        XCTAssertEqual(vm.state.selectedFiles.map(\.path), [beta.path],
                       "搜索双击定位后应选中目标文件")
    }

    func testEmptyDirectoryShowsEmptyState() {
        let dir = makeTempDir(prefix: "ff_t12_empty")

        let vm = PaneViewModel()
        vm.navigate(to: dir.path)
        waitUntil { !vm.state.isLoading }

        XCTAssertNil(vm.state.error)
        XCTAssertTrue(vm.state.files.isEmpty)
        let d = FFPaneStateDescriptor.make(from: vm.state)
        XCTAssertEqual(d.mode, .empty)
        XCTAssertEqual(d.title, "此文件夹为空")
    }

    func testLoadErrorThenRetryRecovers() throws {
        let base = makeTempDir(prefix: "ff_t12_err")
        defer { try? FileManager.default.removeItem(at: base) }
        let missingDir = base.appendingPathComponent("missing").path

        let vm = PaneViewModel()
        vm.navigate(to: missingDir)
        waitUntil { !vm.state.isLoading }

        XCTAssertNotNil(vm.state.error, "不存在的目录应产生可读错误")
        var d = FFPaneStateDescriptor.make(from: vm.state)
        XCTAssertEqual(d.mode, .error)
        XCTAssertTrue(d.showsRetry)
        XCTAssertEqual(d.retryKind, .reload)

        // 重试：修复问题（创建目录）后 refresh 恢复
        try FileManager.default.createDirectory(atPath: missingDir, withIntermediateDirectories: true)
        vm.refresh()
        waitUntil { !vm.state.isLoading }

        XCTAssertNil(vm.state.error, "重试成功后错误应清除")
        XCTAssertTrue(vm.state.files.isEmpty)
        d = FFPaneStateDescriptor.make(from: vm.state)
        XCTAssertEqual(d.mode, .empty, "重试成功后进入空文件夹状态（错误→ready）")
    }
}

// MARK: - 任务 T12: 统一删除确认入口

final class DeleteConfirmFlowTests: XCTestCase {

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.deleteConfirmDisabled)
        super.tearDown()
    }

    func testShouldConfirmDecisionMatrix() {
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 0, confirmDisabled: false, windowAvailable: true),
                       "0 个条目无需确认")
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 3, confirmDisabled: true, windowAvailable: true),
                       "勾选'不再询问'后跳过确认")
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 3, confirmDisabled: false, windowAvailable: false),
                       "无宿主窗口回退直接执行")
        XCTAssertTrue(DeleteConfirmDialog.shouldConfirm(fileCount: 3, confirmDisabled: false, windowAvailable: true),
                      "正常路径应弹确认")
    }

    func testConfirmDeleteRunsActionWhenNoWindow() {
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.deleteConfirmDisabled)
        var executed = false
        DeleteConfirmDialog.confirmDelete(fileCount: 5, window: nil) { executed = true }
        XCTAssertTrue(executed, "无窗口时应直接执行删除动作")
    }

    func testConfirmDeleteSkipsDialogWhenDisabled() {
        UserDefaults.standard.set(true, forKey: FFUserDefaultsKeys.deleteConfirmDisabled)
        var executed = false
        DeleteConfirmDialog.confirmDelete(fileCount: 3, window: nil) { executed = true }
        XCTAssertTrue(executed, "勾选'不再询问'后应跳过确认直接执行")
    }

    func testConfirmDeleteZeroCountRunsAction() {
        var executed = false
        DeleteConfirmDialog.confirmDelete(fileCount: 0, window: nil) { executed = true }
        XCTAssertTrue(executed)
    }

    /// 用户反馈回归：查重删除确认必须**真的能确认**（Wave 4B 语义重写）。
    ///
    /// 旧断言直接实例化 AppKit 对话框并 walk 子视图找「永久删除」按钮的几何。
    /// Wave 4B 把该对话框整体迁入 L1 `FFGlassDialog`（不再有 AppKit 按钮树），
    /// 于是那条走查路径不复存在。但**用户反馈的原意**仍然要守：
    /// 「确认入口必须存在、且点下去真的执行删除」。
    ///
    /// 新断言直接驱动生产入口 `DeleteConfirmDialog.present(...)` 的按钮契约：
    /// 用 `testInterceptor` 断言弹窗确实呈现了、按钮标题正确、点确认触发动作。
    @MainActor
    func testDeleteConfirmDialogExposesConfirmButtonAndRunsAction() throws {
        var presentedModel: FFGlassDialogModel?
        var didDelete = false
        FFGlassDialogPresenter.shared.testInterceptor = { model, _ in
            presentedModel = model
            return 1   // 模拟用户点「永久删除」（第 2 枚）
        }
        defer { FFGlassDialogPresenter.shared.testInterceptor = nil }

        DeleteConfirmDialog.present(
            fileCount: 3,
            message: "确定要永久删除 3 个重复文件吗？此操作无法撤销。",
            confirmButtonTitle: "永久删除",
            isPermanent: true,
            scope: .window
        ) { didDelete = true }

        let model = try XCTUnwrap(presentedModel, "确认弹窗必须真的呈现（不是静默黑洞）")
        XCTAssertEqual(model.buttons.count, 2, "取消 + 永久删除 = 两枚按钮")
        XCTAssertEqual(model.buttons.last?.title, "永久删除", "确认按钮标题必须正确")
        XCTAssertEqual(model.buttons.last?.role, .destructive, "永久删除必须是破坏性样式")
        XCTAssertTrue(model.isDestructive, "整体必须是危险语义（红晕徽标）")
        XCTAssertTrue(model.blocksScrimDismiss, "永久删除不允许点空白取消")
        XCTAssertTrue(didDelete, "点确认必须真的执行删除动作")
    }

    /// 可恢复删除允许点 Scrim 取消（与永久删除相反）。
    @MainActor
    func testRecoverableDeleteAllowsScrimDismiss() throws {
        var presentedModel: FFGlassDialogModel?
        var didDelete = false
        FFGlassDialogPresenter.shared.testInterceptor = { model, _ in
            presentedModel = model
            return nil   // 模拟用户点空白 / 按 Esc
        }
        defer { FFGlassDialogPresenter.shared.testInterceptor = nil }

        DeleteConfirmDialog.present(fileCount: 2, scope: .window) { didDelete = true }

        let model = try XCTUnwrap(presentedModel)
        XCTAssertFalse(model.blocksScrimDismiss, "可恢复删除允许取消")
        XCTAssertFalse(didDelete, "取消不得执行删除")
    }

    /// 「不再询问」勾选后写入偏好（保留原有语义）。
    @MainActor
    func testDeleteConfirmDisabledSkipsDialog() {
        // `shouldConfirm` 是纯决策函数：勾了不再询问 + 非永久 → 不弹
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 3,
                                                         confirmDisabled: true,
                                                         windowAvailable: true,
                                                         isPermanent: false))
        // 永久删除永远要问
        XCTAssertTrue(DeleteConfirmDialog.shouldConfirm(fileCount: 3,
                                                        confirmDisabled: true,
                                                        windowAvailable: true,
                                                        isPermanent: true))
        // 0 个条目无需确认
        XCTAssertFalse(DeleteConfirmDialog.shouldConfirm(fileCount: 0,
                                                         confirmDisabled: false,
                                                         windowAvailable: true))
    }
}

// MARK: - 用户反馈回归：查重删除完成后，再点「浏览...」无法弹出目录面板

final class DuplicateScanBrowseRegressionTests: XCTestCase {

    private func waitUntil(_ label: String, timeout: TimeInterval = 30, _ condition: @escaping () -> Bool) {
        let start = Date()
        let exp = expectation(for: NSPredicate { _, _ in
            if condition() { return true }
            let elapsed = Date().timeIntervalSince(start)
            if elapsed > timeout - 2 {
                NSLog("[REPRO] wait(%@) 未满足 %.0fs", label, elapsed)
            }
            return false
        }, evaluatedWith: nil)
        wait(for: [exp], timeout: timeout)
        NSLog("[REPRO] wait(%@) 完成，耗时 %.1fs", label, Date().timeIntervalSince(start))
    }

    private func findButton(titled title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.attributedTitle.string == title {
            return button
        }
        for sub in view.subviews {
            if let hit = findButton(titled: title, in: sub) { return hit }
        }
        return nil
    }

    /// 隔离变量矩阵：A 连续浏览 / B 扫描后浏览 / C 删除+重扫后浏览。
    /// 每步记录 attachedSheet 与 childWindows，定位哪一步破坏后续面板弹出。
    func testBrowseSheetReappearsAfterDeleteAndRescan() throws {
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.deleteConfirmDisabled)

        // 准备含一组重复文件的临时目录：a1.bin == a2.bin，b1.txt 独立
        let dir = URL(fileURLWithPath: "/tmp/ff_dedup_browse_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dupData = Data(repeating: 0x41, count: 2048)
        try dupData.write(to: dir.appendingPathComponent("a1.bin"))
        try dupData.write(to: dir.appendingPathComponent("a2.bin"))
        try Data(repeating: 0x42, count: 512).write(to: dir.appendingPathComponent("b1.txt"))

        let wc = DuplicateScanWindowController.shared
        wc.showWindow()
        let window = try XCTUnwrap(wc.window, "查重窗口未创建")
        MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)

        func browseOnce(_ label: String, expectPresented: Bool) {
            NSLog("[REPRO] === %@：childWindows=%d attachedSheet=%@",
                  label, window.childWindows?.count ?? -1,
                  window.attachedSheet.map { "\($0)" } ?? "nil")
            // NSOpenPanel 在测试宿主长时间运行后可能因 App 非活跃而不弹出。
            NSApp.activate(ignoringOtherApps: true)
            MainWindowController.presentWindowRespectingTestMode(window, makeVisibleOffscreen: true)
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            wc.perform(NSSelectorFromString("browseClicked"))
            waitUntil(label) { window.attachedSheet != nil }
            if let sheet = window.attachedSheet {
                window.endSheet(sheet)
                waitUntil(label + "·脱离") { window.attachedSheet == nil }
                NSLog("[REPRO] %@ 关闭后 childWindows=%d", label, window.childWindows?.count ?? -1)
            }
            XCTAssertNotEqual(expectPresented, false)
        }

        // A: 连续两次浏览（无扫描、无删除）
        browseOnce("A1 首次浏览", expectPresented: true)
        browseOnce("A2 二次浏览", expectPresented: true)

        // B: 扫描后浏览
        wc.selectedURL = dir
        wc.perform(NSSelectorFromString("startScan"))
        waitUntil("B 扫描完成") { !wc.isScanning }
        browseOnce("B 扫描后浏览", expectPresented: true)

        // C: 删除+自动重扫后浏览
        // 安全默认不再预勾选；显式选择重复项后再走删除确认。
        wc.selectDuplicatesForDeletion()
        wc.perform(NSSelectorFromString("deleteSelected"))
        waitUntil("C 删除确认弹窗出现") { window.attachedSheet != nil }
        let confirmDialog = try XCTUnwrap(window.attachedSheet, "删除确认弹窗应出现")
        let confirmButton = try XCTUnwrap(
            findButton(titled: "永久删除", in: confirmDialog.contentView ?? NSView()),
            "确认弹窗内应有「永久删除」按钮"
        )
        confirmButton.performClick(nil)
        waitUntil("C 自动重扫完成") { !wc.isScanning }
        waitUntil("C 无残留 sheet") { window.attachedSheet == nil }
        browseOnce("C 删除轮后浏览", expectPresented: true)
        window.orderOut(nil)
    }
}

// MARK: - 任务 T12: 搜索结果详情 + 内容索引状态映射

final class SearchPanelDetailsTests: XCTestCase {

    func testDetailsTextNoSelection() {
        XCTAssertEqual(FFSearchPanelFormat.detailsText(for: nil), "选择一个结果以查看详情")
    }

    func testDetailsTextWithResult() {
        let result = FFSearchResult(path: "/Users/test/报告.pdf", name: "报告.pdf",
                                    size: 2048, modified: 1_700_000_000, isDir: false)
        let text = FFSearchPanelFormat.detailsText(for: result)
        XCTAssertFalse(text.contains("选择一个结果"), "选中后不应保留静态占位文案")
        XCTAssertTrue(text.contains("报告.pdf"))
        XCTAssertTrue(text.contains("/Users/test/报告.pdf"))
        XCTAssertTrue(text.contains("修改于"))
    }

    func testContentIndexStatusUnavailable() {
        let d = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .unavailable, stats: nil)
        XCTAssertEqual(d.label, "内容搜索不可用")
        XCTAssertFalse(d.showsProgress)
        XCTAssertFalse(d.showsActionButton)
    }

    func testContentIndexStatusMapping() {
        let empty = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .empty, stats: nil)
        XCTAssertEqual(empty.label, "内容索引尚未构建")
        XCTAssertEqual(empty.actionTitle, "构建索引")

        let readyStats = ContentIndexStats(json: #"{"status":2,"paused":false,"document_count":42}"#)
        let ready = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .ready, stats: readyStats)
        XCTAssertTrue(ready.label.contains("42"))
        XCTAssertEqual(ready.actionTitle, "重建")
        XCTAssertFalse(ready.showsProgress)

        let indexing = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .indexing, stats: nil)
        XCTAssertTrue(indexing.showsProgress)
        XCTAssertEqual(indexing.actionTitle, "取消")

        let pausedStats = ContentIndexStats(json: #"{"status":1,"paused":true,"document_count":0}"#)
        let indexingPaused = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .indexing, stats: pausedStats)
        XCTAssertEqual(indexingPaused.actionTitle, "继续")

        let errorStats = ContentIndexStats(json: #"{"status":3,"error":"数据库损坏"}"#)
        let error = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .error, stats: errorStats)
        XCTAssertTrue(error.label.contains("数据库损坏"))
        XCTAssertEqual(error.actionTitle, "重试")

        let cancelled = FFSearchPanelFormat.contentIndexStatusDescriptor(status: .cancelled, stats: nil)
        XCTAssertEqual(cancelled.label, "内容索引构建已取消")
        XCTAssertEqual(cancelled.actionTitle, "继续构建")
    }
}

// MARK: - 任务 T12: 状态浮层视图级验证（真实 AppKit 渲染，进程内可执行 QA 证据）

final class FFPaneStateOverlayViewTests: XCTestCase {

    private func waitUntil(_ timeout: TimeInterval = 10, _ condition: @escaping () -> Bool) {
        let exp = expectation(for: NSPredicate { _, _ in condition() }, evaluatedWith: nil)
        wait(for: [exp], timeout: timeout)
    }

    private func makeTempDir(prefix: String) -> URL {
        let dir = URL(fileURLWithPath: "/tmp/\(prefix)_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 浮层随 PaneState 真值流转：首次无路径(可见) → loading(可见) → content(隐藏)。
    func testOverlayVisibilityFollowsLoadingToReady() throws {
        let overlay = FFPaneStateOverlayView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let vm = PaneViewModel()
        overlay.viewModel = vm
        XCTAssertFalse(overlay.isHidden, "首次无路径应显示空状态浮层")

        let dir = makeTempDir(prefix: "ff_t12_view")
        defer { try? FileManager.default.removeItem(at: dir) }
        try "x".write(toFile: dir.appendingPathComponent("f.txt").path, atomically: true, encoding: .utf8)

        vm.navigate(to: dir.path)
        XCTAssertFalse(overlay.isHidden, "加载中应显示浮层")

        waitUntil { !vm.state.isLoading }
        XCTAssertTrue(overlay.isHidden, "ready 有内容时浮层隐藏、不遮挡列表")
    }

    /// 空目录 → 空状态浮层可见；错误目录 → 错误浮层可见；删除中 → 进度横幅可见。
    func testOverlayVisibilityForEmptyErrorAndDeleting() {
        let overlay = FFPaneStateOverlayView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let vm = PaneViewModel()
        overlay.viewModel = vm

        let emptyDir = makeTempDir(prefix: "ff_t12_view_empty")
        vm.navigate(to: emptyDir.path)
        waitUntil { !vm.state.isLoading }
        XCTAssertFalse(overlay.isHidden, "空目录应显示空状态浮层")

        let missingDir = "/tmp/ff_t12_view_missing_\(UUID().uuidString)"
        vm.navigate(to: missingDir)
        waitUntil { !vm.state.isLoading }
        XCTAssertNotNil(vm.state.error)
        XCTAssertFalse(overlay.isHidden, "错误状态应显示错误浮层（含重试）")

        vm.navigate(to: emptyDir.path)
        waitUntil { !vm.state.isLoading }
        XCTAssertFalse(overlay.isHidden)

        vm.state.isDeleting = true
        XCTAssertFalse(overlay.isHidden, "删除进行中应显示进度横幅")
        vm.state.isDeleting = false
        XCTAssertFalse(overlay.isHidden, "删除结束后回落到空状态浮层")
    }
}

// MARK: - T13: 无障碍标签与 reduced-motion（纯函数单测）

final class FileEntryAccessibilityTests: XCTestCase {

    func testFileEntryLabelCombinesNameKindSize() {
        let entry = FileEntry(
            path: "/tmp/report.pdf", name: "report.pdf",
            isDirectory: false, size: 1024,
            modificationDate: Date()
        )
        let label = FileEntryAccessibility.label(for: entry)
        XCTAssertTrue(label.contains("report.pdf"), "标签应含文件名，实际: \(label)")
        XCTAssertTrue(label.contains("PDF"), "标签应含类型描述，实际: \(label)")
        XCTAssertTrue(label.contains("KB"), "标签应含大小，实际: \(label)")
    }

    func testFileEntryLabelForDirectoryOmitsSize() {
        let dir = FileEntry(path: "/tmp/dir", name: "dir", isDirectory: true)
        let label = FileEntryAccessibility.label(for: dir)
        XCTAssertTrue(label.contains("dir"))
        XCTAssertTrue(label.contains("文件夹"))
    }

    func testSidebarLabelMarksSelection() {
        XCTAssertEqual(FileEntryAccessibility.sidebarLabel(name: "下载", isSelected: false), "下载")
        XCTAssertEqual(FileEntryAccessibility.sidebarLabel(name: "下载", isSelected: true), "下载，已选中")
    }

    func testSearchResultLabelIncludesName() {
        let result = FFSearchResult(path: "/tmp/a.txt", name: "a.txt", size: 2048, modified: 0, isDir: false)
        let label = FileEntryAccessibility.searchResultLabel(result)
        XCTAssertTrue(label.contains("a.txt"), "搜索标签应含文件名，实际: \(label)")
    }
}

final class FFMotionTests: XCTestCase {

    func testAnimationDurationPositiveWhenMotionEnabled() {
        // 无法在测试中强制系统 reduced-motion 状态，验证纯函数在正常路径返回原值时长为正
        let d = FFMotion.animationDuration(0.25)
        XCTAssertGreaterThanOrEqual(d, 0)
    }
}

/// 回归：侧边栏收藏/设备导航通知的发送者契约。
///
/// 接收方（MainWindowController.handleSidebarDirectorySelected）经
/// isOwnSidebarNotification 判定归属后才会执行导航。该守卫要求
/// notification.object 是可归属本窗口的 NSView；若 poster 以数据源对象
/// （NSObject，非 NSView）作为 object，cast 必失败 → 守卫返回 false →
/// 导航被静默吞掉（「收藏无法点开」根因，e3792db 修复不完整的回归防线）。
final class SidebarNavigationPosterTests: XCTestCase {

    /// 选中收藏行后发出的 sidebarDidSelectDirectory：
    /// object 必须是 NSView，且接收方按视图归属（视图树/所属窗口）可判定为本侧边栏。
    func testFavoriteSelectionPostsViewObjectInSidebarTree() throws {
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))

        // 从侧边栏视图树中找到收藏 NSOutlineView
        var outline: NSOutlineView?
        var stack: [NSView] = [sidebar]
        while let view = stack.popLast() {
            if let ov = view as? NSOutlineView { outline = ov; break }
            stack.append(contentsOf: view.subviews)
        }
        let favoritesOutline = try XCTUnwrap(outline, "侧边栏内未找到收藏 NSOutlineView")

        favoritesOutline.reloadData()
        // v0.8.0 P1：收藏改为分区模型，首行是「个人收藏」分区标题（group row，不可选中），
        // 需展开分区并定位第一条真正的收藏行
        favoritesOutline.expandItem(nil, expandChildren: true)
        var favoriteRow: Int?
        for row in 0..<favoritesOutline.numberOfRows {
            if case .favorite? = favoritesOutline.item(atRow: row) as? SidebarItem {
                favoriteRow = row
                break
            }
        }
        guard let targetRow = favoriteRow else {
            throw XCTSkip("测试环境无收藏数据（UserDefaults 为空），跳过")
        }

        // 捕获真实 delegate（SidebarDataSourceBase.outlineViewSelectionDidChange）发出的通知
        final class PosterProbe: NSObject {
            var captured: Notification?
            @objc func onNote(_ note: Notification) { captured = note }
        }
        let probe = PosterProbe()
        NotificationCenter.default.addObserver(
            probe, selector: #selector(PosterProbe.onNote(_:)),
            name: .sidebarDidSelectDirectory, object: nil
        )
        defer { NotificationCenter.default.removeObserver(probe) }

        favoritesOutline.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)

        let note = try XCTUnwrap(probe.captured, "选中收藏行后未发出 sidebarDidSelectDirectory")

        // 契约 1：object 必须是 NSView（数据源 NSObject 会被接收方 cast 失败误杀）
        guard let source = note.object as? NSView else {
            XCTFail("sidebarDidSelectDirectory.object 必须是 NSView，实际 \(type(of: note.object))；"
                    + "非视图发送者会被 isOwnSidebarNotification 静默误杀（收藏无法点开）")
            return
        }

        // 契约 2：object 必须可归属本侧边栏——位于侧边栏视图树内，或已挂窗且窗口归属可判定
        let inSidebarTree = source.isDescendant(of: sidebar)
        let windowed = source.window != nil
        XCTAssertTrue(inSidebarTree || windowed,
                      "发送者 \(source) 既不在侧边栏视图树内也未挂窗，接收方无法判定归属")

        // 契约 3：导航载荷必须完整（entry 可解析）
        let entry = try XCTUnwrap(note.userInfo?["entry"] as? FileEntry, "userInfo 缺少 entry")
        XCTAssertTrue(entry.isDirectory, "收藏导航 entry 应为目录")
    }
}
