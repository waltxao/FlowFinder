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
