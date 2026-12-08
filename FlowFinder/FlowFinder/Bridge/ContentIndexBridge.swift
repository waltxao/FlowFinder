import Foundation

// MARK: - Content Index Stats

/// Parsed snapshot of the content-index stats JSON returned by
/// `ff_content_index_stats` (§7.3 of the content-index contract).
public struct ContentIndexStats {
    public let status: ContentIndexStatus
    public let paused: Bool
    public let documentCount: Int
    public let totalCandidates: Int
    public let processed: Int
    public let checkpointPath: String?
    public let lastBuildAt: Int64?
    public let rootPath: String?
    public let error: String?

    /// Decode the raw JSON produced by `ff_content_index_stats`. Returns nil
    /// when the JSON is malformed or the `status` field is not a known
    /// `ContentIndexStatus` raw value.
    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusRaw = (obj["status"] as? NSNumber)?.int32Value,
              let status = ContentIndexStatus(rawValue: statusRaw) else {
            return nil
        }
        self.status = status
        self.paused = (obj["paused"] as? NSNumber)?.boolValue ?? false
        self.documentCount = (obj["document_count"] as? NSNumber)?.intValue ?? 0
        self.totalCandidates = (obj["total_candidates"] as? NSNumber)?.intValue ?? 0
        self.processed = (obj["processed"] as? NSNumber)?.intValue ?? 0
        self.checkpointPath = obj["checkpoint_path"] as? String
        self.lastBuildAt = (obj["last_build_at"] as? NSNumber)?.int64Value
        self.rootPath = obj["root_path"] as? String
        self.error = obj["error"] as? String
    }
}

// MARK: - Content Index Bridge

/// Thread-safe bridge for the independent FTS5 content index (Wave2 T7).
///
/// Wraps the nine `ff_content_index_*` FFI entry points behind the same
/// `ffiQueue` / `Unmanaged` callback-context pattern used by `SearchBridge`
/// and `CoreBridge`. C-string arguments are borrowed (`withCString`, valid
/// only for the duration of the call); the single owned out-string
/// (`ff_content_index_stats`) is freed with `ff_free_string`.
public final class ContentIndexBridge {

    public static let shared = ContentIndexBridge()

    let ffiQueueForHybrid = DispatchQueue(label: "com.flowfinder.contentindex.hybrid", qos: .userInitiated)

    private let ffiQueue = DispatchQueue(label: "com.flowfinder.contentindex", qos: .userInitiated)

    /// Handle of the currently-active build. Rust writes it before the build
    /// starts; cancel/pause/resume target it. Read/written only on `ffiQueue`.
    private var currentBuildHandle: UInt64?

    private init() {}

    // MARK: - Lifecycle

    /// Initialize the independent content index at `dbPath`.
    ///
    /// Mirrors `CoreBridge.initCache`. Failure must not block app startup —
    /// callers log and continue.
    func initialize(dbPath: String) throws {
        guard !dbPath.isEmpty else {
            throw CoreBridgeError.invalidPath("dbPath is empty")
        }

        var ffiResult: Int32 = -1
        let semaphore = DispatchSemaphore(value: 0)

        ffiQueue.async {
            defer { semaphore.signal() }
            ffiResult = dbPath.withCString { cPath in
                ff_content_index_init(cPath)
            }
        }

        semaphore.wait()

        guard ffiResult == 0 else {
            throw CoreBridgeError.ffiError(getLastError())
        }
    }

    /// Current lifecycle status.
    func status() -> ContentIndexStatus {
        ffiQueue.sync {
            ContentIndexStatus(rawValue: ff_content_index_status()) ?? .empty
        }
    }

    /// Latest stats snapshot (progress, document count, paused flag). Nil when
    /// the underlying JSON is unavailable or malformed.
    func stats() -> ContentIndexStats? {
        ffiQueue.sync {
            guard let cString = ff_content_index_stats() else { return nil }
            defer { ff_free_string(cString) }
            return ContentIndexStats(json: String(cString: cString))
        }
    }

    // MARK: - Build control

    /// Start a build on a Rust background thread. Returns the cancel handle
    /// (nil on failure). Status advances to `.indexing` and then to
    /// `.ready` / `.cancelled` / `.error` asynchronously.
    @discardableResult
    func start(rootPath: String, mode: ContentIndexMode) -> UInt64? {
        guard !rootPath.isEmpty else { return nil }

        var handle: UInt64?
        let semaphore = DispatchSemaphore(value: 0)

        ffiQueue.async {
            defer { semaphore.signal() }

            let handlePtr = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
            handlePtr.initialize(to: 0)
            defer { handlePtr.deallocate() }

            let result = rootPath.withCString { cRoot in
                ff_content_index_start(cRoot, mode.rawValue, handlePtr)
            }

            if result == 0, handlePtr.pointee != 0 {
                handle = handlePtr.pointee
                self.currentBuildHandle = handle
            }
        }

        semaphore.wait()
        return handle
    }

    /// Cancel the active build (cooperative, batch-boundary).
    func cancel() {
        ffiQueue.async {
            guard let handle = self.currentBuildHandle else { return }
            _ = ff_content_index_cancel(handle)
        }
    }

    /// Pause the active build (cooperative, batch-boundary).
    func pause() {
        ffiQueue.async {
            guard let handle = self.currentBuildHandle else { return }
            _ = ff_content_index_pause(handle)
        }
    }

    /// Resume a paused build.
    func resume() {
        ffiQueue.async {
            guard let handle = self.currentBuildHandle else { return }
            _ = ff_content_index_resume(handle)
        }
    }

    /// Mark a path dirty for the next incremental build (O(1), no I/O).
    /// Forwarded from the single global FSEvents watcher.
    func markDirty(path: String) {
        guard !path.isEmpty else { return }
        ffiQueue.async {
            _ = path.withCString { cPath in
                ff_content_index_mark_dirty(cPath)
            }
        }
    }

    // MARK: - Query

    /// Run a one-shot content query, collecting matching absolute paths into a
    /// `Set<String>`. A non-ready index returns `FF_ERR_NOT_FOUND`, surfaced
    /// as `.failure` so the UI presents the status instead of reading files.
    func query(
        _ query: String,
        maxResults: Int = 500,
        completion: @escaping (Result<Set<String>, Error>) -> Void
    ) {
        ffiQueue.async {
            let context = ContentQueryContext()
            let contextPtr = Unmanaged.passRetained(context).toOpaque()
            defer { Unmanaged<ContentQueryContext>.fromOpaque(contextPtr).release() }

            let result = query.withCString { cQuery in
                ff_content_index_query(
                    cQuery,
                    maxResults,
                    contentQueryCallback,
                    contextPtr
                )
            }

            if result == 0 {
                completion(.success(context.matches))
            } else {
                completion(.failure(CoreBridgeError.ffiError(self.getLastError())))
            }
        }
    }


// MARK: - Error

    /// 最近一次 FFI 错误的人话描述，供混合检索的失败分支复用。
    var lastErrorMessage: String { getLastError() }

    private func getLastError() -> String {
        guard let cString = ff_last_error() else {
            return "Unknown error"
        }
        let message = String(cString: cString)
        ff_free_string(UnsafeMutablePointer(mutating: cString))
        return message
    }
}

// MARK: - Callback Context

/// Reference-type context passed through the FFI callback. The `matches` set
/// is mutated on the FFI thread during `ff_content_index_query` (synchronous)
/// and read back on the same thread after the call returns.
private final class ContentQueryContext {
    var matches: Set<String> = []
}

// MARK: - C Callback

/// C callback for `ff_content_index_query`. Reads the borrowed `path` field
/// during the callback only (the Rust side drops the backing `CString` as soon
/// as the callback returns).
private func contentQueryCallback(resultPtr: UnsafeRawPointer?, userData: UnsafeMutableRawPointer?) {
    guard let resultPtr = resultPtr, let userData = userData else { return }
    let context = Unmanaged<ContentQueryContext>.fromOpaque(userData).takeUnretainedValue()
    let cResult = resultPtr.assumingMemoryBound(to: FFSearchResult_C.self).pointee
    if let cPath = cResult.path {
        context.matches.insert(String(cString: cPath))
    }
}

// MARK: - Hybrid Retrieval (schema v2)

/// 一条混合检索命中。既有 FTS5 词法排名，也有本地向量余弦分。
public struct FFHybridResult {
    public let path: String
    public let name: String
    public let size: UInt64
    public let modified: Int64
    /// RRF 融合后的总分（越大越相关）。
    public let score: Float
    /// 文档内最佳分块的余弦相似度（0 表示纯词法命中）。
    public let vectorScore: Float
    /// FTS5 排名（0 起）；nil 表示只有向量臂命中。
    public let lexicalRank: Int?
    /// 命中分块的开头片段，可直接渲染成列表副标题。
    public let snippet: String
}

/// 混合检索回调上下文。`hits` 在 FFI 线程上同步累加，返回后读回。
private final class HybridQueryContext {
    var hits: [FFHybridResult] = []
}

extension ContentIndexBridge {

    /// 当前进程已 init 的索引库路径（Rust 侧 OnceLock；未 init 时为 nil）。
    /// 端到端测试靠它判断自己是在隔离库上还是在用户库上。
    static var initializedDatabasePath: String? {
        // 符号来自 ff_ffi.h（const char *），返回的字符串由 Rust 分配，必须显式释放。
        guard let cString = ff_content_index_db_path() else { return nil }
        let path = String(cString: cString)
        ff_content_index_db_path_free(UnsafeMutablePointer(mutating: cString))
        return path
    }

    /// 用户真实索引库路径（与 AppDelegate.initContentIndex 同一算法）。
    /// App 启动失败或权限不足时返回 nil。
    static func defaultDatabasePath() -> String? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) else { return nil }
        return appSupport
            .appendingPathComponent("FlowFinder", isDirectory: true)
            .appendingPathComponent("content_index.sqlite", isDirectory: false)
            .path
    }

    /// 本地嵌入向量维度（由 Rust `ff_content_index_embedding_dim` 提供）。
    /// 通过桥暴露而不是让调用方直接调 FFI：测试 target 只链接 app target，
    /// 直接写 `@_silgen_name` 会在测试 bundle 里留一个未定义符号。
    static var embeddingDimension: Int { Int(ff_content_index_embedding_dim()) }

    /// 混合检索：FTS5 词法召回 + 本地确定性向量余弦，经 RRF 融合。
    /// 全离线；索引未就绪时返回 `.failure`，由 UI 呈现索引进度而不是读盘。
    func hybridQuery(
        _ query: String,
        maxResults: Int = 200,
        completion: @escaping (Result<[FFHybridResult], Error>) -> Void
    ) {
        ffiQueueForHybrid.async {
            let context = HybridQueryContext()
            let contextPtr = Unmanaged.passRetained(context).toOpaque()
            defer { Unmanaged<HybridQueryContext>.fromOpaque(contextPtr).release() }

            let result = query.withCString { cQuery in
                ff_content_index_hybrid_query(cQuery, maxResults, hybridHitCallback, contextPtr)
            }

            if result == 0 {
                completion(.success(context.hits))
            } else {
                completion(.failure(CoreBridgeError.ffiError(self.lastErrorMessage)))
            }
        }
    }
}

/// 读取一条借用的 `FFHybridHit`：字符串指针只在回调期间有效。
private func hybridHitCallback(resultPtr: UnsafeRawPointer?, userData: UnsafeMutableRawPointer?) {
    guard let resultPtr = resultPtr, let userData = userData else { return }
    let context = Unmanaged<HybridQueryContext>.fromOpaque(userData).takeUnretainedValue()
    let raw = resultPtr.assumingMemoryBound(to: FFHybridHit_C.self).pointee
    let path = raw.path.map { String(cString: $0) } ?? ""
    guard !path.isEmpty else { return }
    context.hits.append(FFHybridResult(
        path: path,
        name: raw.name.map { String(cString: $0) } ?? "",
        size: raw.size,
        modified: raw.modified,
        score: raw.score,
        vectorScore: raw.vectorScore,
        lexicalRank: raw.lexicalRank >= 0 ? Int(raw.lexicalRank) : nil,
        snippet: raw.snippet.map { String(cString: $0) } ?? ""
    ))
}
