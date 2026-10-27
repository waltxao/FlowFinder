import XCTest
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
        XCTAssertTrue(text.contains("重试"), text)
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
        XCTAssertTrue(text.contains("重试"), text)
    }
}

private final class SlowListing: FFDirectoryListing {
    let gate: DispatchSemaphore
    init(gate: DispatchSemaphore) { self.gate = gate }
    func list(path: String, keys: [URLResourceKey]) throws -> [FileEntry] {
        gate.wait()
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
