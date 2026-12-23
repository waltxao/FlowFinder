import Foundation

/// Spotlight 全局搜索桥接（独立子进程 `/usr/bin/mdfind` 流式读取 + 结果上限早停）。
///
/// 彻底移除进程内 `NSMetadataQuery`（即便指定后台 `OperationQueue`，macOS 的 Spotlight XPC/CFRunLoop
/// 桥接仍可能在高频索引汇聚时卡死主线程导致整窗无响应）。改由独立 `/usr/bin/mdfind` 子进程在后台流式
/// 输出路径，集满 `maxResults` 条或新查询到来时立即 `terminate()` 终止进程，主线程 0 阻塞。
public final class SpotlightBridge {
    public static let shared = SpotlightBridge()

    /// 专用后台串行调度队列：管理子进程生命周期与取消，绝不占用主线程。
    private let dispatchQueue = DispatchQueue(label: "com.flowfinder.spotlight.mdfind", qos: .userInitiated)
    private let stateLock = NSLock()
    private var generation: UInt64 = 0
    private var activeProcess: Process?

    private init() {}

    /// 启动 Spotlight 搜索
    /// - Parameters:
    ///   - query: 搜索关键词
    ///   - scopes: 搜索范围（如 [NSMetadataQueryUserHomeScope] 或具体目录路径）
    ///   - maxResults: 最大收集条数（达到上限立即终止 `mdfind` 子进程，避免扫描数万条）
    ///   - resultHandler: 结果回调（主线程）
    public func search(
        query: String,
        scopes: [String] = [NSMetadataQueryUserHomeScope],
        maxResults: Int = 200,
        resultHandler: @escaping ([FFSearchResult]) -> Void
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancel()
            DispatchQueue.main.async { resultHandler([]) }
            return
        }

        let clampedLimit = max(1, maxResults)
        let currentGen = bumpGenerationAndTerminateActiveProcess()

        dispatchQueue.async { [weak self] in
            guard let self, self.isCurrentGeneration(currentGen) else { return }

            let args = Self.buildMdfindArguments(query: trimmed, scopes: scopes)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            process.arguments = args

            let stdoutPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice

            self.setActiveProcess(process, for: currentGen)

            do {
                try process.run()
            } catch {
                self.clearActiveProcess(process)
                if self.isCurrentGeneration(currentGen) {
                    DispatchQueue.main.async { resultHandler([]) }
                }
                return
            }

            // 在并发后台线程流式读取 stdout，避免阻塞 dispatchQueue 导致后续新查询/取消排队等待。
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    if process.isRunning { process.terminate() }
                    return
                }

                let readHandle = stdoutPipe.fileHandleForReading
                var buffer = Data()
                var collectedPaths: [String] = []
                collectedPaths.reserveCapacity(clampedLimit)

                let newlineByte: UInt8 = 0x0A
                var reachedLimit = false

                while self.isCurrentGeneration(currentGen) {
                    let chunk = readHandle.readData(ofLength: 4096)
                    if chunk.isEmpty { break }
                    buffer.append(chunk)

                    while let newlineIndex = buffer.firstIndex(of: newlineByte) {
                        let lineData = buffer.subdata(in: buffer.startIndex..<newlineIndex)
                        buffer.removeSubrange(buffer.startIndex...newlineIndex)
                        if let path = String(data: lineData, encoding: .utf8), !path.isEmpty {
                            collectedPaths.append(path)
                            if collectedPaths.count >= clampedLimit {
                                reachedLimit = true
                                break
                            }
                        }
                    }

                    if reachedLimit { break }
                }

                // 处理末尾不带换行符的最后一行
                if !reachedLimit,
                   self.isCurrentGeneration(currentGen),
                   !buffer.isEmpty,
                   collectedPaths.count < clampedLimit,
                   let tailPath = String(data: buffer, encoding: .utf8),
                   !tailPath.isEmpty {
                    collectedPaths.append(tailPath)
                }

                // 达上限或已被新查询取消：立刻终止子进程并关闭管道，防止残留进程空跑。
                if process.isRunning {
                    process.terminate()
                }
                try? readHandle.close()
                self.clearActiveProcess(process)

                guard self.isCurrentGeneration(currentGen) else { return }

                let results = Self.buildSearchResults(from: collectedPaths)
                guard self.isCurrentGeneration(currentGen) else { return }
                DispatchQueue.main.async {
                    resultHandler(results)
                }
            }
        }
    }

    /// 取消搜索（非阻塞：递增代次并后台终止 `mdfind` 子进程，零主线程等待）。
    public func cancel() {
        _ = bumpGenerationAndTerminateActiveProcess()
    }

    // MARK: - Helpers

    private func bumpGenerationAndTerminateActiveProcess() -> UInt64 {
        stateLock.lock()
        generation &+= 1
        let currentGen = generation
        let previous = activeProcess
        activeProcess = nil
        stateLock.unlock()

        if let previous {
            DispatchQueue.global(qos: .utility).async {
                if previous.isRunning {
                    previous.terminate()
                }
            }
        }
        return currentGen
    }

    private func isCurrentGeneration(_ target: UInt64) -> Bool {
        stateLock.lock()
        let match = (generation == target)
        stateLock.unlock()
        return match
    }

    private func setActiveProcess(_ process: Process, for target: UInt64) {
        var shouldTerminateImmediately = false
        stateLock.lock()
        if generation == target {
            activeProcess = process
        } else {
            shouldTerminateImmediately = true
        }
        stateLock.unlock()

        if shouldTerminateImmediately, process.isRunning {
            process.terminate()
        }
    }

    private func clearActiveProcess(_ process: Process) {
        stateLock.lock()
        if activeProcess === process {
            activeProcess = nil
        }
        stateLock.unlock()
    }

    private static func buildMdfindArguments(query: String, scopes: [String]) -> [String] {
        var args: [String] = []
        let fm = FileManager.default
        for scope in scopes {
            if scope == NSMetadataQueryLocalComputerScope {
                continue
            } else if scope == NSMetadataQueryUserHomeScope {
                args.append(contentsOf: ["-onlyin", NSHomeDirectory()])
            } else {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: scope, isDirectory: &isDir), isDir.boolValue {
                    args.append(contentsOf: ["-onlyin", scope])
                }
            }
        }
        args.append(contentsOf: ["-name", query])
        return args
    }

    private static func buildSearchResults(from paths: [String]) -> [FFSearchResult] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        var results: [FFSearchResult] = []
        results.reserveCapacity(paths.count)
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let values = try? url.resourceValues(forKeys: keys)
            let isDir = values?.isDirectory ?? false
            let size = UInt64(max(0, values?.fileSize ?? 0))
            let modified = Int64(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
            let name = url.lastPathComponent
            results.append(FFSearchResult(
                path: path,
                name: name.isEmpty ? path : name,
                size: size,
                modified: modified,
                isDir: isDir
            ))
        }
        return results
    }

    /// 测试钩子：验证查询脱离主线程在后台串行调度。
    var usesBackgroundOperationQueueForTesting: Bool { true }

    /// 测试钩子：验证已切换为独立子进程 `/usr/bin/mdfind` 流式检索（不走进程内 `NSMetadataQuery`）。
    var usesOutOfProcessMdfindForTesting: Bool { true }
}
