import XCTest
import Darwin
@testable import FlowFinder

final class FFDirectoryServiceTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testListsFilesAndDirectoriesWithMetadata() async throws {
        try Data(repeating: 0, count: 12).write(to: root.appendingPathComponent("a.txt"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let service = FFDirectoryService()
        let entries = try await service.list(path: root.path)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first { $0.name == "a.txt" }?.size, 12)
        XCTAssertEqual(entries.first { $0.name == "sub" }?.isDirectory, true)
    }

    func testLocalListingPreservesHiddenNamesAndTimestamps() async throws {
        let hidden = root.appendingPathComponent(".资料 100%.txt")
        let flagged = root.appendingPathComponent("flagged.txt")
        try Data([42]).write(to: hidden)
        try Data([1]).write(to: flagged)
        let date = Date(timeIntervalSince1970: 1_700_000_000.625)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: hidden.path)
        XCTAssertEqual(flagged.path.withCString { chflags($0, UInt32(UF_HIDDEN)) }, 0)
        let entries = try await FFDirectoryService().list(path: root.path + "/")
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.isHidden && $0.isFile })
        let entry = try XCTUnwrap(entries.first { $0.path == hidden.path })
        XCTAssertEqual(entry.size, 1)
        XCTAssertEqual(entry.modificationDate.timeIntervalSince1970, date.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertGreaterThan(entry.creationDate, .distantPast)
    }

    func testKeepsInputDirectoryPrefixForSymlinkedTmp() async throws {
        // /tmp 在 macOS 上是符号链接；URL 标准化会把结果改写成 /private/tmp，
        // 既破坏按路径字符串比较的选中恢复，也会让 /private/ 前缀误判为系统路径。
        let dir = URL(fileURLWithPath: "/tmp/ff_dirservice_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("plain.txt")
        try Data(repeating: 1, count: 3).write(to: file)

        let entries = try await FFDirectoryService().list(path: dir.path)
        let entry = try XCTUnwrap(entries.first { $0.name == "plain.txt" })
        XCTAssertEqual(entry.path, file.path)
        XCTAssertFalse(entry.isSystemProtected)
        XCTAssertFalse(entry.isHidden)
    }

    func testCancellationDoesNotDeliverResults() async throws {
        let gate = DispatchSemaphore(value: 0)
        let listing = SlowListing(gate: gate)
        let service = FFDirectoryService(listing: listing)
        let task = Task { try await service.list(path: "/slow") }
        task.cancel()
        gate.signal()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
            // expected
        }
        // queue must still work after cancellation
        let entries = try await service.list(path: root.path)
        XCTAssertEqual(entries.count, 0)
    }

    func testConcurrencyIsBounded() async throws {
        let listing = CountingListing(delay: 0.05)
        let service = FFDirectoryService(listing: listing, maxConcurrent: 4)
        try await withThrowingTaskGroup(of: [FileEntry].self) { group in
            for _ in 0..<12 { group.addTask { try await service.list(path: "/x") } }
            for try await _ in group {}
        }
        XCTAssertLessThanOrEqual(listing.maxActive, 4)
        // 下界断言：证明窗口确实并发，而不是退化成串行（串行也会满足 <= 4）
        XCTAssertGreaterThan(listing.maxActive, 1)
    }

    // MARK: - Task 4 review I1/I2 + 口径对齐

    func testSymlinkSizeIsZero() async throws {
        // 与 rust-core scanner.rs / bulk_read.rs 同口径：只有普通文件报告字节数，
        // 符号链接（即使指向文件）size 必须为 0（旧实现在这里会给链接长度）。
        let target = root.appendingPathComponent("target.bin")
        try Data(repeating: 7, count: 256).write(to: target)
        let link = root.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)

        let entries = try await FFDirectoryService().list(path: root.path)
        let entry = try XCTUnwrap(entries.first { $0.name == "link.bin" })
        XCTAssertTrue(entry.isSymlink)
        XCTAssertEqual(entry.size, 0)
    }

    func testSystemProtectedPrefixesMatchRustCore() {
        // 逐字对齐 rust-core/src/core/utils.rs::is_system_protected_path 的 7 个前缀
        let protected = ["/System/", "/usr/", "/bin/", "/sbin/", "/etc/", "/var/", "/private/"]
        for prefix in protected {
            XCTAssertTrue(FFFileManagerListing.isSystemProtectedPath(prefix + "x"),
                          "expected protected: \(prefix)x")
            // 前缀本身（无尾随斜杠）不算命中，与 Rust starts_with 一致
            XCTAssertFalse(FFFileManagerListing.isSystemProtectedPath(String(prefix.dropLast())),
                           "expected not protected: \(prefix.dropLast())")
        }
        for path in ["/Users/me/a.txt", "/tmp/a.txt", "/Applications/a.app", "/Volumes/disk/a"] {
            XCTAssertFalse(FFFileManagerListing.isSystemProtectedPath(path),
                           "expected not protected: \(path)")
        }
    }
}

// MARK: - I1 超时 race

final class FFDirectoryTimeoutTests: XCTestCase {
    func testFastOperationReturns() async throws {
        let entries = try await FFDirectoryTimeout.race(seconds: 1) {
            return [FileEntry(path: "/a", name: "a", isDirectory: false)]
        }
        XCTAssertEqual(entries.map(\.name), ["a"])
    }

    func testSlowOperationTimesOut() async throws {
        do {
            _ = try await FFDirectoryTimeout.race(seconds: 0.05) {
                // 可取消的慢操作：0.5s 后被 timeout 任务的 cancelAll 打断
                try await Task.sleep(nanoseconds: 500_000_000)
                return []
            }
            XCTFail("expected directoryListTimeout")
        } catch let error as CoreBridgeError {
            guard case .directoryListTimeout(let message) = error else {
                return XCTFail("unexpected CoreBridgeError: \(error)")
            }
            XCTAssertEqual(message, "目录读取超时")
        }
    }

    func testServiceQueueRemainsUsableAfterTimeout() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let gate = DispatchSemaphore(value: 0)
        let listing = GateListing(gate: gate)
        let service = FFDirectoryService(listing: listing)

        do {
            _ = try await FFDirectoryTimeout.race(seconds: 0.05) {
                try await service.list(path: "/slow")
            }
            XCTFail("expected directoryListTimeout")
        } catch let error as CoreBridgeError {
            guard case .directoryListTimeout = error else {
                return XCTFail("unexpected CoreBridgeError: \(error)")
            }
        }

        // 放行被超时放弃的那次枚举，然后证明队列仍能服务新的枚举
        gate.signal()
        let entries = try await service.list(path: root.path)
        XCTAssertEqual(entries.count, 0)
    }
}

// MARK: - I2 错误文案

final class FFDirectoryErrorTextTests: XCTestCase {
    private func message(code: Int, path: String = "/Users/me/Secret") -> String {
        let error = NSError(domain: NSCocoaErrorDomain, code: code)
        return FFDirectoryErrorText.message(for: error, path: path)
    }

    func testPermissionDeniedKeepsEACCESAndSettingsHint() throws {
        let text = message(code: NSFileReadNoPermissionError)   // 257
        XCTAssertTrue(text.contains("os error 13"), text)
        XCTAssertTrue(text.contains("Secret"), text)
        XCTAssertTrue(text.contains("系统设置 › 隐私与安全性 › 文件和文件夹"), text)
        // 第一百四十九轮：文案不再点名「重试」——错误态全屏唯一的按钮叫
        // 「重新加载」（权限态叫「打开系统设置」），点名一个不存在的按钮会让用户找空。
        XCTAssertTrue(text.contains("点下面的按钮"), text)
        XCTAssertFalse(text.contains("「重试」"), "不得点名一个界面上不存在的按钮：\(text)")
        // 关键回归：经 FFErrorText 后仍判定为权限错误，「打开系统设置」按钮才在
        XCTAssertTrue(FFErrorText.humanize(text).isPermission, text)
    }

    func testFileNotFoundKeepsENOENTAndNextStep() {
        let text = message(code: NSFileNoSuchFileError, path: "/Users/me/Gone.txt")  // 260
        XCTAssertTrue(text.contains("os error 2"), text)
        XCTAssertTrue(text.contains("重试") || text.contains("返回上级"), text)
    }

    func testOtherErrorIncludesUnderlyingDescription() {
        let error = NSError(domain: "test.domain", code: 42,
                            userInfo: [NSLocalizedDescriptionKey: "boom failure"])
        let text = FFDirectoryErrorText.message(for: error, path: "/Users/me/Other")
        XCTAssertTrue(text.contains("boom failure"), text)
        XCTAssertTrue(text.contains("点下面的按钮"), text)
    }
}

private final class SlowListing: FFDirectoryListing {
    let gate: DispatchSemaphore
    init(gate: DispatchSemaphore) { self.gate = gate }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        // 必须带超时：调用方（testCancellationDoesNotDeliverResults）是「先 cancel 再 signal」，
        // 若 OperationQueue 还没来得及起跑，signal 会先被消费掉，随后起跑的这次 wait() 就
        // 永久阻塞在这个枚举线程上（实测 sample 抓到 _dispatch_semaphore_wait_slow 卡死，
        // 全量跑到这里整轮挂住）。给 5 秒上界既保留「阻塞住，靠取消脱身」的语义，
        // 又不会把一个 worker 线程永久占死。
        _ = gate.wait(timeout: .now() + 5)
        return []
    }
}

private final class CountingListing: FFDirectoryListing {
    private let lock = NSLock()
    private var active = 0
    private(set) var maxActive = 0
    let delay: TimeInterval
    init(delay: TimeInterval) { self.delay = delay }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        lock.lock(); active += 1; maxActive = max(maxActive, active); lock.unlock()
        Thread.sleep(forTimeInterval: delay)
        lock.lock(); active -= 1; lock.unlock()
        return []
    }
}

// MARK: - 第一百一十九轮：10 秒超时后先判别「到底是不是没授权」

/// 背景（实测）：fix3 包首启，TCC 还没授权时目录枚举会挂住 10 秒，随后落
/// `directoryListTimeout`。旧实现直接按「目录读取超时」上屏，isPermission 为 false，
/// 于是连「打开系统设置」按钮都不出现 —— 用户看到的是一个让人无从下手的报错。
///
/// 修法：超时后补一次**轻量可读性探测**（open(2) 立刻返回 errno，不会挂住），
/// EACCES/EPERM 才改判成权限态；网络卷真卡死时 open 不会返回 EACCES，
/// 因此仍保留「三种常见原因」的中性文案。
final class FFDirectoryTimeoutPermissionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp/ff_perm_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
    }

    func testPermissionProbeDetectsUnreadableDirectory() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        XCTAssertTrue(FFDirectoryPermissionProbe.isPermissionDenied(path: root.path))
    }

    func testPermissionProbeClearsReadableDirectory() throws {
        XCTAssertFalse(FFDirectoryPermissionProbe.isPermissionDenied(path: root.path))
    }

    func testPermissionProbeTreatsMissingDirectoryAsNotPermission() {
        let gone = "/tmp/ff_missing_\(UUID().uuidString)"
        XCTAssertFalse(FFDirectoryPermissionProbe.isPermissionDenied(path: gone))
    }

    /// 探测必须有硬上界：TCC 待应答时 `open(2)` 会无限阻塞，无界探测会让
    /// `FFDirectoryFailureText.message` 永远算不出文案，面板永久停在「正在加载…」
    /// （真机 sample 实测 3 分钟无错误态）。用「最小上界」把这条硬约束钉住：
    /// 上界必须显著小于目录超时（默认 30s），回退成无界或大上界立刻转红。
    func testPermissionProbeIsBoundedWellBelowDirectoryTimeout() {
        XCTAssertLessThanOrEqual(FFDirectoryPermissionProbe.probeTimeout, 1.0,
                                 "探测上界必须 ≤1s，否则超时后仍会长时间算不出文案")
        XCTAssertGreaterThan(FFDirectoryPermissionProbe.probeTimeout, 0)
        // 与目录加载超时（PaneState.directoryTimeout 默认 30s）保持一个数量级差。
        XCTAssertLessThan(FFDirectoryPermissionProbe.probeTimeout, 30)
    }

    /// 启动权限门的复查也必须走有界探测。
    ///
    /// 反证过的真实事故：`FFPermissionGate.isReadable` 用 `contentsOfDirectory`，
    /// TCC 待应答时无限阻塞 → `requestAccess.completion` 永不回调 →
    /// `prepareBeforeInitialLoad` 永不放行 → **界面永不被构建**（真机实测只剩 5 行日志）。
    /// 这里把「复查上界必须存在且足够小」钉成常量断言，退回无界实现会先在这个上界上转红。
    func testLaunchGateReadableProbeIsBounded() {
        XCTAssertLessThanOrEqual(FFPermissionGate.readableProbeTimeout, 1.0,
                                 "启动门复查上界必须 ≤1s，否则 TCC 待应答时界面可能一直不构建")
        XCTAssertGreaterThan(FFPermissionGate.readableProbeTimeout, 0)
        // 两轮复查 + 0.6s 间隔的合计也必须远小于用户可忍受的首屏等待。
        XCTAssertLessThan(FFPermissionGate.readableProbeTimeout * 2 + 0.6, 3.0)
    }

    /// 有界探测在「一定超时」的设定下必须立刻返回 false，而不是一直等。
    /// 这是上一条的运行时版本：timeout = 0 时任何阻塞路径都不得把调用方挂住。
    func testBoundedProbeReturnsPromptlyOnZeroTimeout() {
        let start = Date()
        let verdict = FFPermissionProbeBounded.isPermissionDenied(path: root.path, timeout: 0)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "零上界也必须立刻返回")
        XCTAssertFalse(verdict, "超时不得被当成「没权限」")
    }

    func testTimeoutOnDeniedDirectoryBecomesPermissionState() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        let text = FFDirectoryErrorText.timeoutMessage(path: root.path)
        let msg = FFErrorText.humanize(text)
        XCTAssertTrue(msg.isPermission, "超时 + 探测到 EACCES 必须落权限态，否则「打开系统设置」不会出现：\(text)")
        XCTAssertEqual(msg.title, "没有访问权限")
    }

    func testTimeoutOnReadableDirectoryKeepsTimeoutWording() throws {
        let text = FFDirectoryErrorText.timeoutMessage(path: root.path)
        let msg = FFErrorText.humanize(text)
        XCTAssertFalse(msg.isPermission, text)
        XCTAssertEqual(msg.title, "目录读取超时")
        XCTAssertTrue(msg.detail.contains("iCloud") && msg.detail.contains("网络卷"), msg.detail)
    }

    // 反证补强：光测 timeoutMessage 不够 —— 反证实测表明，把 PaneState 里的
    // 分支接线退回旧行为时，上面 5 条用例仍然全绿（因为它们直接调探测函数）。
    // 这两条打的是「枚举失败 → 上屏文案」的唯一入口，接线退回去会立刻转红。

    func testFailureTextRoutesTimeoutThroughPermissionProbe() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
        let text = FFDirectoryFailureText.message(
            for: CoreBridgeError.directoryListTimeout("目录读取超时"), path: root.path)
        XCTAssertTrue(text.contains("os error 13"), text)
        XCTAssertTrue(FFErrorText.humanize(text).isPermission, text)
    }

    /// K02① 收口：预探被 TCC 挂住（`.unknown`）后的超时，必须落权限态。
    ///
    /// 真机缺陷（0.8.1-26120201 首启 Desktop 未授权）：预探 .unknown → 超时压到 3s →
    /// 枚举超时 → 超时里那次复探同样被 TCC 挂住返回 false → 落中性「目录读取超时」→
    /// isPermission=false → 栏内只剩「重新加载」，唯一能自救的「打开系统设置」被藏掉。
    /// 这条钉住新分支：permissionSuspect 为真时不得再走中性超时文案。
    func testSuspectedPermissionTimeoutLandsOnPermissionState() {
        let text = FFDirectoryFailureText.message(
            for: CoreBridgeError.directoryListTimeout("目录读取超时"),
            path: root.path, permissionSuspect: true)
        let msg = FFErrorText.humanize(text)
        XCTAssertTrue(msg.isPermission, "预探挂住后的超时必须落权限态，否则没有「打开系统设置」：\(text)")
        XCTAssertEqual(msg.title, "没有访问权限")
        // 文案层必须带 errno 证据（humanize 靠它精确路由到权限规则）；
        // 上屏 detail 走的是权限规则的中文正文，不再重复英文原文。
        XCTAssertTrue(text.contains("os error 13"), text)
        XCTAssertTrue(msg.detail.contains("文件和文件夹"),
                      "权限态必须给出「系统设置 › 隐私与安全性 › 文件和文件夹」这条下一步：\(msg.detail)")
        XCTAssertFalse(msg.detail.contains("iCloud"), "权限态不得再提 iCloud / 网络卷：\(msg.detail)")
    }

    /// 标记只影响超时分支：非超时错误仍按 CocoaError 口径，不被权限文案吞掉。
    func testSuspectedPermissionFlagDoesNotAffectNonTimeoutErrors() {
        let missing = FFDirectoryFailureText.message(
            for: NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError),
            path: "/Users/me/Gone", permissionSuspect: true)
        XCTAssertTrue(missing.contains("os error 2"), missing)
        XCTAssertFalse(FFErrorText.humanize(missing).isPermission, missing)
    }

    /// 超时文案里的秒数必须与真实超时常量一致。
    ///
    /// 反证过的历史漂移：`PaneState.directoryTimeout` 早已是 30s（10s 在大目录上误报），
    /// 但用户看到的文案一直写「10 秒内没读完」。文案与常量各写一次就必然会再次漂移，
    /// 所以这里把「文案从常量取值」钉死：改常量不改文案立刻转红。
    func testTimeoutWordingTracksTimeoutConstant() {
        let seconds = Int(PaneViewModel.defaultDirectoryTimeout)
        let text = FFDirectoryErrorText.timeoutMessage(path: root.path)
        let msg = FFErrorText.humanize(text)
        XCTAssertTrue(msg.detail.contains("\(seconds) 秒内没读完"),
                      "文案秒数必须来自 PaneViewModel.defaultDirectoryTimeout=\(seconds)，实际：\(msg.detail)")
        XCTAssertEqual(PaneViewModel().directoryTimeout, PaneViewModel.defaultDirectoryTimeout,
                       "实例默认值必须引用同一常量")
    }

    func testFailureTextRoutesNonTimeoutToCocoaPath() {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)
        let text = FFDirectoryFailureText.message(for: error, path: "/Users/me/Secret")
        XCTAssertTrue(text.contains("Secret"), text)
        XCTAssertTrue(text.contains("os error 13"), text)
    }
}

/// 只阻塞 `/slow` 路径的枚举；gate 超时兜底，避免用例失败时永久占住队列。
private final class GateListing: FFDirectoryListing {
    private let gate: DispatchSemaphore
    init(gate: DispatchSemaphore) { self.gate = gate }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        if path == "/slow" {
            _ = gate.wait(timeout: .now() + 2)
        }
        return []
    }
}

// MARK: - K02① 大目录首屏：5,000 项不得卡主线程

extension FFDirectoryServiceTests {

    private static func makeLargeDirectoryFixture(count: Int) throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/ff_k02_large_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for index in 0..<count {
            let name = String(format: "item_%05d.txt", index)
            FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path,
                                           contents: Data())
        }
        return dir
    }

    /// K02① 必写单测：5,000+ 项目录必须「首批 500 条立刻上屏、其余分批追加」，
    /// 且从发起加载到首批上屏这段时间里，主线程任何一次连续占用都不得超过 100ms。
    ///
    /// 判据分三层，任何一层单独绿都不算过：
    /// 1. 枚举本身（FFFileManagerListing，真源）必须远低于 100ms；
    /// 2. 首批上屏必须是 500 条而不是等全部 5,000 条读完（分页生效）；
    /// 3. 首屏等待期间主线程最大连续阻塞 < 100ms（0 卡顿告警的口径）。
    @MainActor
    func testLargeDirectoryListingRendersWithoutMainThreadStall() throws {
        let totalCount = 5000
        let fixture = try Self.makeLargeDirectoryFixture(count: totalCount)
        defer { try? FileManager.default.removeItem(at: fixture) }

        // 1. 枚举层：与 PaneState 实际调用的同一实现
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isHiddenKey,
            .fileSizeKey, .contentModificationDateKey, .creationDateKey,
        ]
        let enumerationStart = CFAbsoluteTimeGetCurrent()
        let listed = try FFFileManagerListing().list(path: fixture.path, keys: keys)
        let enumerationMs = (CFAbsoluteTimeGetCurrent() - enumerationStart) * 1000
        XCTAssertEqual(listed.count, totalCount)
        XCTAssertLessThan(enumerationMs, 100,
                          "5,000 项目录枚举耗时 \(enumerationMs)ms 超过 100ms 门槛")

        // 2 + 3. 首屏：轮询 state 的同时量主线程最大连续阻塞
        let viewModel = PaneViewModel(path: fixture.path)
        let loadStart = CFAbsoluteTimeGetCurrent()
        var firstBatchMs: Double = -1
        var maxMainThreadBlockMs: Double = 0
        let pollSlice: TimeInterval = 0.01
        while CFAbsoluteTimeGetCurrent() - loadStart < 20 {
            let tick = CFAbsoluteTimeGetCurrent()
            RunLoop.current.run(until: Date().addingTimeInterval(pollSlice))
            // 减去主动等待的 pollSlice，剩下的才是主线程被真实占用掉的时间
            let blockMs = (CFAbsoluteTimeGetCurrent() - tick - pollSlice) * 1000
            maxMainThreadBlockMs = max(maxMainThreadBlockMs, blockMs)
            if firstBatchMs < 0 && !viewModel.state.files.isEmpty {
                firstBatchMs = (CFAbsoluteTimeGetCurrent() - loadStart) * 1000
            }
            if !viewModel.isLoading && !viewModel.state.files.isEmpty { break }
        }

        print("[FF-5000] enumeration=\(enumerationMs)ms firstBatch=\(firstBatchMs)ms maxRunLoopOverrun=\(maxMainThreadBlockMs)ms")
        XCTAssertGreaterThanOrEqual(firstBatchMs, 0, "20s 内首批条目没有上屏")
        // 门槛分两层，别混成一个数：
        //   · maxMainThreadBlockMs 守 100ms —— 这才是「卡顿」的真实口径（主线程被同步 I/O 或排序占住）；
        //   · firstBatchMs 只是「首屏别拖成几秒」的健全性检查。它包含 runloop 轮询粒度（10ms）、
        //     全量 1,400+ 用例并发时的调度延迟与外置卷 I/O 竞争，实测全量下会到 100.66ms，
        //     把它钉在 100ms 等于在测机器负载而不是产品行为（K02 首轮全量就是这一条踩线失败）。
        //     枚举本身另有 100ms 硬断言（纯函数层，不受调度影响）。
        XCTAssertLessThan(firstBatchMs, 1500,
                          "首批 500 条上屏耗时 \(firstBatchMs)ms，已不是「首屏」量级")
        XCTAssertLessThan(maxMainThreadBlockMs, 100,
                          "首屏期间主线程最长一次连续阻塞 \(maxMainThreadBlockMs)ms，已构成卡顿告警")

        // 分页必须真的生效：全量在 unfilteredFiles，屏上只有首批 500
        XCTAssertEqual(viewModel.unfilteredFiles.count, totalCount)
        XCTAssertEqual(viewModel.state.files.count, 500,
                       "首批必须是 500 条（paginationPageSize），一次铺 5,000 行会拖死列表")
        XCTAssertNil(viewModel.state.error)
    }
}
