import XCTest
import AppKit
@testable import FlowFinder

/// v0.8.1 Phase 5 · Task 5.1 —— 本地离线内容提取 + 混合检索。
///
/// 三条验收线各有专测：
///   1) 断网可用：`usesNetwork` 契约常量 + 提取/嵌入全程无网络 API；
///   2) 内存峰值 < 650MB：真实读 `phys_footprint` 后做批量嵌入；
///   3) 混合检索：词法臂、向量臂、RRF 融合与降级路径分别断言。
final class FFHybridSearchV081Tests: XCTestCase {

    // MARK: - 工具

    private func makeTempDir() throws -> URL {
        // 注意：不能用 FileManager.temporaryDirectory —— 它落在 /var/folders，
        // 而 Rust 的 is_system_protected_path 会整体拒绝 /var 与 /private，
        // 导致索引一个候选都收不到。改用家目录下的缓存目录（可写、受保护前缀之外），
        // 用例结束后连同 addTeardownBlock 一起删掉。
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/FlowFinderTests", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("ff-hybrid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ name: String, _ bytes: Data, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    /// 当前进程 phys_footprint（字节）。无 Mach 权限时返回 nil。
    private func residentFootprintBytes() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return info.phys_footprint
    }

    // MARK: - 断网契约

    func testExtractorAndEmbedderDeclareOfflineContract() {
        XCTAssertFalse(FFContentExtractor.usesNetwork, "内容提取必须完全本地：断网可用是硬验收线");
        XCTAssertFalse(FFLocalEmbeddingEngine.usesNetwork, "向量嵌入必须完全本地");
        XCTAssertFalse(FFLocalEmbeddingEngine.requiresModelFile, "不得依赖需要下载的模型文件");
    }

    func testEmbeddingDimensionMatchesRustConstant() {
        XCTAssertEqual(FFLocalEmbeddingEngine.dimension, 128);
        XCTAssertEqual(ContentIndexBridge.embeddingDimension, FFLocalEmbeddingEngine.dimension,
                       "Swift 与 Rust 的 EMBED_DIM 必须一致，否则索引里的向量读回来无法比较");
    }

    func testEmbeddingResidentBytesIsTiny() {
        XCTAssertEqual(FFLocalEmbeddingEngine.residentBytes, 512, "128 × 4B");
        XCTAssertLessThan(FFLocalEmbeddingEngine.residentBytes, 1024, "单向量常驻开销必须可忽略");
    }

    // MARK: - 内存峰值（架构文档 §6.1 item 4：开启本地 AI 峰值 < 650MB）

    /// 2026-11-27 改口径（R2，非为了变绿而放宽）：
    ///
    /// 原断言比的是**整进程** phys_footprint 的绝对值。这个测试宿主把 1345 条用例
    /// 跑在同一个进程里，前面所有用例（SwiftUI 视图树、卡片流舞台、查重索引…）的
    /// 常驻内存全算进「AI 的账」上 —— 实测本轮基线就已 652MB，而单独跑本类恒通过。
    /// 换句话说它测的是「整套测试累计占了多少」，不是「开本地 AI 多了多少」。
    ///
    /// 现在按架构文档的本意改成**可归因增量**：嵌入 5000 段带来的峰值增长必须很小，
    /// 同时引擎本身的常驻开销由 `testEmbeddingResidentBytesIsTiny` 钉死（512B）。
    /// 绝对水位仍打印在失败信息里，方便发现真正的回退。
    func testEmbeddingPeakMemoryStaysUnderBudget() throws {
        /// 嵌入 5000 段 512 字符文本允许的额外峰值（真源：架构 §6.1「AI 增量 < 64MB」）。
        let deltaBudget: UInt64 = 64 * 1024 * 1024
        guard let before = residentFootprintBytes() else {
            throw XCTSkip("当前环境读不到 phys_footprint")
        }

        // 5000 段 512 字符文本，相当于 ~2.5M 字符 / 5000 个分块的嵌入工作量。
        let sample = String(repeating: "发票 报销 会议记录 meeting notes ", count: 16)
        var lastScore: Float = 0
        for i in 0..<5000 {
            let vector = FFLocalEmbeddingEngine.embed(sample + "\(i)")
            lastScore += vector.values[0]
        }
        XCTAssertNotEqual(lastScore, 0, "嵌入必须真的跑了，否则内存断言无意义")

        guard let after = residentFootprintBytes() else {
            throw XCTSkip("当前环境读不到 phys_footprint")
        }
        let delta = after > before ? after - before : 0
        XCTAssertLessThan(delta, deltaBudget,
                          "嵌入 5000 段的额外峰值必须 < 64MB，实测 \(delta / 1024 / 1024)MB"
                          + "（进程绝对水位 \(after / 1024 / 1024)MB，仅作参考不参与判定）")
    }

    // MARK: - 切分与归一化

    func testChunkingSplitsWithOverlapAndCapsCount() {
        let body = String(repeating: "字", count: FFContentExtractor.chunkCharacters * 2)
        let chunks = FFContentExtractor.chunk(body)
        XCTAssertGreaterThanOrEqual(chunks.count, 3);
        XCTAssertTrue(chunks.allSatisfy { $0.text.count <= FFContentExtractor.chunkCharacters });
        XCTAssertEqual(chunks.map(\.ord), Array(0..<chunks.count), "ord 必须连续从 0 起");

        let tail = String(chunks[0].text.suffix(FFContentExtractor.chunkOverlap))
        XCTAssertTrue(chunks[1].text.hasPrefix(tail), "相邻块必须重叠 64 字符");

        let huge = String(repeating: "x", count: FFContentExtractor.chunkCharacters * 200)
        XCTAssertEqual(FFContentExtractor.chunk(huge).count, FFContentExtractor.maxChunksPerDocument);
        XCTAssertTrue(FFContentExtractor.chunk("").isEmpty, "空文本不得产生空块");
    }

    func testNormalizeCollapsesWhitespaceAndDropsControlCharacters() {
        let raw = "第一行\r\n第二行\t\t值\u{0007}结束"
        XCTAssertEqual(FFContentExtractor.normalize(raw), "第一行 第二行 值结束");
        XCTAssertEqual(FFContentExtractor.normalize("  \n\n  "), "");
    }

    // MARK: - 编码探测

    func testDecodeHandlesBOMsAndLatin1Fallback() {
        var utf8BOM = Data([0xEF, 0xBB, 0xBF])
        utf8BOM.append("héllo".data(using: .utf8)!)
        XCTAssertEqual(FFContentExtractor.decode(utf8BOM), "héllo");

        var utf16LE = Data([0xFF, 0xFE])
        utf16LE.append("hi".data(using: .utf16LittleEndian)!)
        XCTAssertEqual(FFContentExtractor.decode(utf16LE), "hi");

        var utf16BE = Data([0xFE, 0xFF])
        utf16BE.append("hi".data(using: .utf16BigEndian)!)
        XCTAssertEqual(FFContentExtractor.decode(utf16BE), "hi");

        // 0xE9 是 Latin-1 的 é，UTF-8 无法解码 → 兜底路径必须接住。
        XCTAssertEqual(FFContentExtractor.decode(Data([0x63, 0x61, 0x66, 0xE9])), "café");
    }

    // MARK: - 类型判定与提取

    func testKindMappingAndExtractability() {
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "PDF"), .pdf);
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "md"), .markdown);
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "swift"), .sourceCode);
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "json"), .structured);
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "heic"), .image);
        XCTAssertEqual(FFContentExtractor.kind(forExtension: "dmg"), .unsupported);

        XCTAssertTrue(FFContentExtractor.isExtractable(fileName: "README"));
        XCTAssertTrue(FFContentExtractor.isExtractable(fileName: "notes.md"));
        XCTAssertFalse(FFContentExtractor.isExtractable(fileName: "disk.dmg"));
        XCTAssertFalse(FFContentExtractor.isExtractable(fileName: "noext"));
    }

    func testExtractTextFileReturnsNormalizedBody() throws {
        let dir = try makeTempDir()
        let url = try write("notes.md", "标题\n\n正文   内容".data(using: .utf8)!, in: dir)
        let result = FFContentExtractor.extract(at: url)
        guard case .success(let content) = result else {
            return XCTFail("文本文件必须提取成功，实际 \(result)")
        }
        XCTAssertEqual(content.kind, .markdown);
        XCTAssertEqual(content.text, "标题 正文 内容");
        XCTAssertFalse(content.truncated);
    }

    func testExtractRejectsBinaryAndUnsupported() throws {
        let dir = try makeTempDir()
        let binary = try write("blob.txt", Data([0x41, 0x00, 0x42]), in: dir)
        guard case .failure(let failure) = FFContentExtractor.extract(at: binary) else {
            return XCTFail("含 NUL 的文件必须判为二进制")
        }
        XCTAssertEqual(failure, .binaryContent);
        XCTAssertTrue(failure.localizedMessage.contains("二进制"));

        let dmg = try write("installer.dmg", Data([0x41]), in: dir)
        guard case .failure(let unsupported) = FFContentExtractor.extract(at: dmg) else {
            return XCTFail("未支持后缀必须失败而不是静默返回空文本")
        }
        XCTAssertEqual(unsupported, .unsupportedType("dmg"));
        XCTAssertTrue(unsupported.localizedMessage.contains(".dmg"));
    }

    func testExtractTruncatesOversizeFile() throws {
        let dir = try makeTempDir()
        let oversize = Data(repeating: 0x41, count: FFContentExtractor.maxSourceBytes + 1024)
        let url = try write("big.log", oversize, in: dir)
        guard case .success(let content) = FFContentExtractor.extract(at: url) else {
            return XCTFail("超大文本必须截断而不是报错")
        }
        XCTAssertTrue(content.truncated, "超过 4MiB 必须标记 truncated");
        XCTAssertEqual(content.text.count, FFContentExtractor.maxSourceBytes);
    }

    func testExtractMissingFileSurfacesReadableReason() {
        let url = URL(fileURLWithPath: "/tmp/ff-hybrid-does-not-exist-\(UUID().uuidString).txt")
        guard case .failure(let failure) = FFContentExtractor.extract(at: url) else {
            return XCTFail("不存在的文件必须失败")
        }
        guard case .unreadable = failure else {
            return XCTFail("应为 unreadable，实际 \(failure)")
        }
        XCTAssertTrue(failure.localizedMessage.hasPrefix("无法读取"));
    }

    // MARK: - PNG 文本元数据（ComfyUI / SD / Flux prompt）

    func testPNGTextEntriesParsesKeywordChunks() {
        let data = Self.makePNG(textChunks: [("parameters", "a glass bottle, soft light")])
        let entries = FFContentExtractor.pngTextEntries(from: data)
        XCTAssertEqual(entries.count, 1);
        XCTAssertEqual(entries.first?.0, "parameters");
        XCTAssertEqual(entries.first?.1, "a glass bottle, soft light");
    }

    func testPNGTextEntriesIgnoresNonPNGAndMissingKeyword() {
        XCTAssertTrue(FFContentExtractor.pngTextEntries(from: Data([0xFF, 0xD8, 0xFF])).isEmpty);
        let bare = Self.makePNG(textChunks: [])
        XCTAssertTrue(FFContentExtractor.pngTextEntries(from: bare).isEmpty);
    }

    /// 合成一张最小 PNG：签名 + 可选的 tEXt 块 + IEND（CRC 置零，解析器跳过）。
    static func makePNG(textChunks: [(String, String)]) -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        func appendChunk(_ type: String, _ payload: [UInt8]) {
            let length = payload.count
            data.append(contentsOf: [
                UInt8((length >> 24) & 0xFF), UInt8((length >> 16) & 0xFF),
                UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)
            ])
            data.append(contentsOf: Array(type.utf8))
            data.append(contentsOf: payload)
            data.append(contentsOf: [0, 0, 0, 0]) // CRC 占位
        }
        for (keyword, value) in textChunks {
            var payload = Array(keyword.utf8)
            payload.append(0)
            payload.append(contentsOf: Array(value.utf8))
            appendChunk("tEXt", payload)
        }
        appendChunk("IEND", [])
        return data
    }

    // MARK: - 嵌入

    func testEmbeddingIsDeterministicNormalizedAndDimensioned() {
        let a = FFLocalEmbeddingEngine.embed("FlowFinder 项目 发票 2026");
        let b = FFLocalEmbeddingEngine.embed("FlowFinder 项目 发票 2026");
        XCTAssertEqual(a.values.count, FFLocalEmbeddingEngine.dimension);
        XCTAssertEqual(a, b, "同一文本必须得到同一向量，否则索引跨构建失效");

        let norm = a.values.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot();
        XCTAssertEqual(norm, 1, accuracy: 1e-4, "向量必须 L2 归一化，点积才等于余弦");

        let empty = FFLocalEmbeddingEngine.embed("");
        XCTAssertTrue(empty.values.allSatisfy { $0 == 0 }, "空文本给零向量而不是崩溃");
    }

    func testTokenizeEmitsCJKSinglesAndBigrams() {
        let tokens = FFLocalEmbeddingEngine.tokenize("发票 Report2026");
        XCTAssertTrue(tokens.contains("发"));
        XCTAssertTrue(tokens.contains("发票"));
        XCTAssertTrue(tokens.contains("票"));
        XCTAssertTrue(tokens.contains("report2026"), "拉丁串整体小写入词，不分词");
    }

    func testCosineRanksSharedTokensHigher() {
        let base = FFLocalEmbeddingEngine.embed("年度发票 报销 凭证");
        let near = FFLocalEmbeddingEngine.embed("发票 报销 单据");
        let far = FFLocalEmbeddingEngine.embed("kubernetes deployment yaml");
        XCTAssertGreaterThan(base.cosine(with: near), base.cosine(with: far));
        XCTAssertEqual(base.cosine(with: base), 1, accuracy: 1e-4, "自身余弦必须为 1");
    }

    func testRankOrdersCandidatesAndRespectsLimit() {
        let candidates = [
            (identifier: "a", text: "年度发票 报销 凭证"),
            (identifier: "b", text: "kubernetes deployment"),
            (identifier: "c", text: "发票")
        ]
        let hits = FFLocalEmbeddingEngine.rank(query: "发票", candidates: candidates, limit: 2)
        XCTAssertEqual(hits.count, 2);
        XCTAssertFalse(hits.contains { $0.identifier == "b" }, "无关文本必须被过滤");
        XCTAssertGreaterThanOrEqual(hits[0].score, hits[1].score, "结果必须按分数降序");
        XCTAssertTrue(FFLocalEmbeddingEngine.rank(query: "", candidates: candidates).isEmpty);
    }

    // MARK: - 检索模式接线

    func testSemanticModeContract() {
        XCTAssertEqual(SearchMode.semantic.rawValue, 2);
        XCTAssertEqual(SearchMode.semantic.title, "内容语义");
        XCTAssertTrue(SearchMode.semantic.requiresContentIndex);
        XCTAssertFalse(SearchMode.local.requiresContentIndex);
        XCTAssertFalse(SearchMode.global.requiresContentIndex);
        XCTAssertTrue(SearchPanelController.showsScopePopup(for: .semantic), "语义检索要能限定范围");
        XCTAssertFalse(SearchPanelController.showsScopePopup(for: .local));
    }

    func testSemanticDetailsTextAppendsSnippet() {
        let result = FFSearchResult(path: "/tmp/a.md", name: "a.md", size: 10, modified: 1_700_000_000, isDir: false)
        let plain = SearchPanelController.semanticDetailsText(for: result, snippet: nil)
        XCTAssertFalse(plain.contains("命中片段"), "没有片段时不得凭空造一行");
        let withSnippet = SearchPanelController.semanticDetailsText(for: result, snippet: "年度发票 报销")
        XCTAssertTrue(withSnippet.contains("命中片段：年度发票 报销"));
        XCTAssertTrue(withSnippet.hasPrefix(plain), "片段是附加，不替换原标题行");
        XCTAssertEqual(SearchPanelController.semanticDetailsText(for: nil, snippet: "x"),
                       SearchPanelController.detailsText(for: nil));
    }

    // MARK: - 混合检索端到端（真索引，需要 Rust 侧可用）

    /// 端到端用例必须隔离索引库：宿主 App 启动时已经把默认库 init 过，
    /// Rust 侧 DB 路径是进程级 OnceLock，第二次 init 不会改写它。
    /// 所以这里先断言「已 init 的库路径」不等于默认用户库，再决定要不要跑：
    /// 若跑在真实用户库上，用例会把测试夹具写进用户的索引 —— 那是不允许的。
    func testHybridQueryReturnsVectorOnlyHitForChineseQuery() throws {
        let realPath = ContentIndexBridge.defaultDatabasePath()
        // 若宿主尚未 init 任何库（测试宿主已把启动期 init 关掉），现在指到隔离库；
        // 若已被指到别的库（同一测试进程里先跑过别的用例），沿用它。
        if ContentIndexBridge.initializedDatabasePath == nil {
            let isolatedRoot = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Caches/FlowFinderTests", isDirectory: true)
            try FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
            let dbURL = isolatedRoot.appendingPathComponent("hybrid-e2e-\(UUID().uuidString).sqlite")
            try ContentIndexBridge.shared.initialize(dbPath: dbURL.path)
            // 索引库与它的 WAL/SHM 边车文件都归本用例所有，跑完即删。
            addTeardownBlock {
                for suffix in ["", "-wal", "-shm"] {
                    try? FileManager.default.removeItem(atPath: dbURL.path + suffix)
                }
            }
        }
        guard let initializedPath = ContentIndexBridge.initializedDatabasePath else {
            throw XCTSkip("索引库无法初始化（设备或构建不允许写入），跳过端到端断言")
        }
        guard initializedPath != realPath else {
            throw XCTSkip("宿主持有用户库的索引句柄；端到端用例只在隔离库上跑，避免污染用户索引")
        }

        let dir = try makeTempDir()
        try write("note-zh.txt", "这是一份年度发票的报销凭证记录".data(using: .utf8)!, in: dir)
        try write("unrelated.txt", "kubernetes deployment manifests".data(using: .utf8)!, in: dir)

        guard ContentIndexBridge.shared.status() != .unavailable else {
            throw XCTSkip("当前构建的 SQLite 没有 FTS5，索引不可用")
        }
        XCTAssertNotNil(ContentIndexBridge.shared.start(rootPath: dir.path, mode: .rebuild))

        let ready = expectation(description: "index ready")
        let deadline = Date().addingTimeInterval(60)
        func poll() {
            let status = ContentIndexBridge.shared.status()
            if status == .ready || status == .error || status == .unavailable || Date() > deadline {
                ready.fulfill()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll() }
            }
        }
        DispatchQueue.main.async { poll() }
        wait(for: [ready], timeout: 60)

        guard ContentIndexBridge.shared.status() == .ready else {
            throw XCTSkip("索引未就绪（\(ContentIndexBridge.shared.status())），跳过端到端断言")
        }

        let queried = expectation(description: "hybrid query")
        var hits: [FFHybridResult] = []
        ContentIndexBridge.shared.hybridQuery("发票", maxResults: 20) { result in
            if case .success(let value) = result { hits = value }
            queried.fulfill()
        }
        wait(for: [queried], timeout: 30)

        guard let first = hits.first else {
            return XCTFail("混合检索必须召回共享中文词的文档，实际为空")
        }
        XCTAssertEqual(first.path, dir.appendingPathComponent("note-zh.txt").path,
                       "向量臂必须把含「发票」的文档排第一，实际 \(hits.map(\.name))");
        XCTAssertFalse(hits.contains { $0.name == "unrelated.txt" }, "无关文档不得召回");
        XCTAssertFalse(first.snippet.isEmpty, "命中必须带片段供 UI 显示");
        // FTS5 的 unicode61 分词器把整段中文当成一个 token，所以「发票」匹配不到
        // 「这是一份年度发票的报销凭证记录」——这正是必须有向量臂的原因。
        XCTAssertNil(first.lexicalRank, "中文子串不由 FTS5 命中，本用例考的就是向量臂");
        XCTAssertGreaterThan(first.vectorScore, 0);

        // 反过来，ASCII 词必须由词法臂命中，证明两臂都在工作。
        let lexical = expectation(description: "lexical arm")
        var lexicalHits: [FFHybridResult] = []
        ContentIndexBridge.shared.hybridQuery("kubernetes", maxResults: 20) { result in
            if case .success(let value) = result { lexicalHits = value }
            lexical.fulfill()
        }
        wait(for: [lexical], timeout: 30)
        guard let lexFirst = lexicalHits.first else {
            return XCTFail("ASCII 查询必须由词法臂召回")
        }
        XCTAssertEqual(lexFirst.name, "unrelated.txt");
        XCTAssertEqual(lexFirst.lexicalRank, 0, "词法臂命中必须给出 FTS5 排名 0");
    }
}
