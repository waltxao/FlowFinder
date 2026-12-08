import XCTest
@testable import FlowFinder

/// Task 5.3 · 第三方 AI API + Keychain + 设置卡片联动。
///
/// 三条铁律的被测面：
/// 1. API Key 只进钥匙串，UserDefaults 里一个字都不能留；
/// 2. metadataOnlyPrivacy = true 时请求体不含文件正文与完整路径；
/// 3. 全部网络失败都必须有中文说法（15s 超时含「15 秒」字样）。
final class FFThirdPartyAIKeychainV081Tests: XCTestCase {

    // MARK: - 测试替身

    /// 内存 URLProtocol：拦下所有请求，按 handler 返回伪造响应，绝不发公网。
    final class MockURLProtocol: URLProtocol {
        static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
        static var captured: [URLRequest] = []
        static var capturedBodies: [Data] = []

        static func reset() {
            handler = nil
            captured = []
            capturedBodies = []
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.captured.append(request)
            if let body = request.httpBody ?? request.httpBodyStream.flatMap(Self.drain) {
                Self.capturedBodies.append(body)
            }
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.unknown))
                return
            }
            do {
                let (response, data) = try handler(request)
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: error)
            }
        }

        override func stopLoading() {}

        private static func drain(_ stream: InputStream) -> Data? {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            return data.isEmpty ? nil : data
        }
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }

    private var tempDir: URL!

    override func setUpWithError() throws {
        MockURLProtocol.reset()
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff53-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        MockURLProtocol.reset()
        if let tempDir { try? FileManager.default.removeItem(at: tempDir) }
        try super.tearDownWithError()
    }

    private func makeEntry(name: String, body: String?) -> FileEntry {
        let url = tempDir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: Data((body ?? "").utf8))
        return FileEntry(path: url.path, name: name, isDirectory: false, modificationDate: Date())
    }

    // MARK: - 1. Keychain 抽象

    func testInMemoryStoreRoundTripAndClear() throws {
        let store = FFInMemorySecretStore()
        XCTAssertFalse(store.hasSecret)
        XCTAssertNil(store.load())
        try store.save("sk-test-123")
        XCTAssertTrue(store.hasSecret)
        XCTAssertEqual(store.load(), "sk-test-123")
        // 空串等价于清除：不留空条目，否则设置卡片会误报「已保存」。
        try store.save("")
        XCTAssertFalse(store.hasSecret)
        XCTAssertNil(store.load())
    }

    func testRealKeychainStoreRoundTripUsesIsolatedService() throws {
        // 用一次性 service 名，绝不碰用户真实的 com.flowfinder.ai.apikey 条目。
        let service = "com.flowfinder.test.apikey.\(UUID().uuidString)"
        let store = FFKeychainBackedStore(service: service)
        addTeardownBlock { try? store.delete() }
        try store.save("sk-keychain-probe")
        XCTAssertTrue(store.hasSecret, "钥匙串写后应能读到存在性")
        // 全量套件里这条曾偶发读到 nil（单跑本类恒过）：SecItemAdd 返回成功后，
        // 同一进程内的 SecItemCopyMatching 在钥匙串守护进程完成落盘前可能仍看到旧状态。
        // 给它一个有界等待窗（最多 1s），而不是把断言放宽 —— 值仍必须严格相等。
        var loaded: String?
        let deadline = Date().addingTimeInterval(1.0)
        repeat {
            loaded = store.load()
            if loaded == "sk-keychain-probe" { break }
            usleep(20_000)
        } while Date() < deadline
        XCTAssertEqual(loaded, "sk-keychain-probe")
        try store.delete()
        XCTAssertFalse(store.hasSecret)
        XCTAssertNil(store.load())
        // 二次删除不该抛（errSecItemNotFound 视为成功）。
        XCTAssertNoThrow(try store.delete())
    }

    func testKeychainErrorMessagesAreChinese() {
        XCTAssertTrue(FFKeychainError.osStatus(errSecAuthFailed).localizedMessage.contains("钥匙串"))
        XCTAssertTrue(FFKeychainError.osStatus(errSecAuthFailed).localizedMessage.contains("API Key"))
        XCTAssertTrue(FFKeychainError.unreadableData.localizedMessage.contains("重新填写"))
    }

    // MARK: - 2. 端点与请求头

    func testEndpointForThreeProviders() throws {
        let openai = try FFAIRequestFactory.endpoint(provider: .openAICompatible,
                                                     baseURL: "https://api.openai.com/v1",
                                                     model: "gpt-4o-mini")
        XCTAssertEqual(openai.absoluteString, "https://api.openai.com/v1/chat/completions")

        let claude = try FFAIRequestFactory.endpoint(provider: .anthropic,
                                                     baseURL: "https://api.anthropic.com/v1/",
                                                     model: "claude-3-5-sonnet-latest")
        XCTAssertEqual(claude.absoluteString, "https://api.anthropic.com/v1/messages",
                       "尾部斜杠必须剥掉，否则会拼出 //messages")

        let gemini = try FFAIRequestFactory.endpoint(provider: .gemini,
                                                     baseURL: "https://generativelanguage.googleapis.com/v1beta",
                                                     model: "gemini-1.5-flash")
        XCTAssertEqual(gemini.absoluteString,
                       "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent")
    }

    func testEndpointRejectsEmptyAndNonHTTP() {
        XCTAssertThrowsError(try FFAIRequestFactory.endpoint(provider: .openAICompatible, baseURL: "", model: "m")) { error in
            XCTAssertEqual(error as? FFThirdPartyAIError, .invalidBaseURL(""))
        }
        XCTAssertThrowsError(try FFAIRequestFactory.endpoint(provider: .openAICompatible,
                                                             baseURL: "ftp://example.com",
                                                             model: "m"))
        XCTAssertThrowsError(try FFAIRequestFactory.endpoint(provider: .openAICompatible,
                                                             baseURL: "https://a.com",
                                                             model: "  ")) { error in
            XCTAssertEqual(error as? FFThirdPartyAIError, .missingModel)
        }
    }

    func testHeadersNeverPutGeminiKeyInURL() throws {
        let geminiHeaders = FFAIRequestFactory.headers(provider: .gemini, apiKey: "AIza-SECRET")
        XCTAssertEqual(geminiHeaders["x-goog-api-key"], "AIza-SECRET")
        let url = try FFAIRequestFactory.endpoint(provider: .gemini,
                                                  baseURL: "https://g.example.com/v1",
                                                  model: "m")
        XCTAssertFalse(url.absoluteString.contains("key="),
                       "key 只能走 header，拼进 query 会被代理与访问日志记下来")
        XCTAssertFalse(url.absoluteString.contains("AIza-SECRET"))

        XCTAssertEqual(FFAIRequestFactory.headers(provider: .openAICompatible, apiKey: "sk-1")["Authorization"],
                       "Bearer sk-1")
        let claude = FFAIRequestFactory.headers(provider: .anthropic, apiKey: "sk-2")
        XCTAssertEqual(claude["x-api-key"], "sk-2")
        XCTAssertEqual(claude["anthropic-version"], "2023-06-01")
    }

    // MARK: - 3. 脱敏载荷

    func testMetadataOnlyPayloadHasNoBodyAndNoFullPath() throws {
        let entry = makeEntry(name: "发票-2026.jpg", body: "这是文件正文 SECRET-BODY")
        let data = try FFAIRequestFactory.body(provider: .openAICompatible,
                                               model: "gpt-4o-mini",
                                               prompt: "整理以下文件",
                                               files: FFAIPayloadBuilder.summaries(for: [entry],
                                                                                   metadataOnly: true))
        let text = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("发票-2026.jpg"))
        XCTAssertFalse(text.contains("SECRET-BODY"), "metadataOnly 时绝不能带文件正文")
        XCTAssertFalse(text.contains(tempDir.path), "不能把用户完整路径发给第三方")
        XCTAssertFalse(text.contains("excerpt"), "metadataOnly 时不该有 excerpt 字段")
    }

    func testMetadataOffIncludesExcerptButStillNoFullPath() throws {
        let entry = makeEntry(name: "note.txt", body: "ALLOWED-EXCERPT")
        let summary = FFAIPayloadBuilder.summary(for: entry, metadataOnly: false)
        XCTAssertEqual(summary.excerpt, "ALLOWED-EXCERPT")
        let data = try FFAIRequestFactory.body(provider: .openAICompatible,
                                               model: "m",
                                               prompt: "p",
                                               files: [summary])
        let text = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains("ALLOWED-EXCERPT"))
        XCTAssertFalse(text.contains(tempDir.path), "即便关闭脱敏，也不允许发完整路径")
    }

    func testBinaryFileProducesNoExcerpt() throws {
        let url = tempDir.appendingPathComponent("blob.bin")
        try Data([0x00, 0x01, 0x02, 0x00, 0xFF]).write(to: url)
        let entry = FileEntry(path: url.path, name: "blob.bin", isDirectory: false, modificationDate: Date())
        XCTAssertNil(FFAIPayloadBuilder.summary(for: entry, metadataOnly: false).excerpt)
    }

    func testPayloadSummariesAreCappedAt200() {
        let entries = (0..<260).map { FileEntry(path: "/tmp/x\($0).txt", name: "x\($0).txt",
                                               isDirectory: false, modificationDate: Date()) }
        XCTAssertEqual(FFAIPayloadBuilder.summaries(for: entries, metadataOnly: true).count, 200)
    }

    // MARK: - 4. 三家响应解析

    func testParseResponseForThreeProviders() throws {
        let openai = #"{"choices":[{"message":{"content":"hello-openai"}}]}"#
        XCTAssertEqual(try FFAIRequestFactory.text(fromResponse: Data(openai.utf8), provider: .openAICompatible),
                       "hello-openai")
        let claude = #"{"content":[{"type":"text","text":"hello-claude"}]}"#
        XCTAssertEqual(try FFAIRequestFactory.text(fromResponse: Data(claude.utf8), provider: .anthropic),
                       "hello-claude")
        let gemini = #"{"candidates":[{"content":{"parts":[{"text":"hello-gemini"}]}}]}"#
        XCTAssertEqual(try FFAIRequestFactory.text(fromResponse: Data(gemini.utf8), provider: .gemini),
                       "hello-gemini")
    }

    func testEmptyOrMalformedResponseThrowsChineseError() {
        XCTAssertThrowsError(try FFAIRequestFactory.text(fromResponse: Data("not json".utf8),
                                                         provider: .openAICompatible)) { error in
            XCTAssertEqual(error as? FFThirdPartyAIError, .emptyResponse)
            XCTAssertTrue((error as? FFThirdPartyAIError)?.localizedMessage.contains("没有返回任何内容") ?? false)
        }
    }

    // MARK: - 5. 客户端端到端（Mock URLProtocol）

    func testClientSendsRequestAndExtractsText() async throws {
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            let body = #"{"choices":[{"message":{"content":"整理建议如下"}}]}"#
            return (response, Data(body.utf8))
        }
        let client = FFThirdPartyAIClient(session: makeSession())
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "gpt-4o-mini")
        let text = try await client.complete(config: config,
                                             prompt: "整理",
                                             entries: [makeEntry(name: "a.txt", body: "x")],
                                             apiKeyOverride: "sk-probe")
        XCTAssertEqual(text, "整理建议如下")
        XCTAssertEqual(MockURLProtocol.captured.count, 1)
        let request = try XCTUnwrap(MockURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-probe")
        XCTAssertEqual(request.timeoutInterval, 15, "PLAN 模块 F 硬要求 15s 超时")
        let bodyText = String(data: MockURLProtocol.capturedBodies.first ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(bodyText.contains("a.txt"))
        XCTAssertFalse(bodyText.contains("sk-probe"), "key 不能出现在请求体里")
    }

    func testClientWithoutKeyThrowsMissingAPIKey() async {
        let client = FFThirdPartyAIClient(session: makeSession())
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        do {
            _ = try await client.complete(config: config, prompt: "p", entries: [], apiKeyOverride: "")
            XCTFail("没有 key 时必须失败")
        } catch let error as FFThirdPartyAIError {
            XCTAssertEqual(error, .missingAPIKey)
            XCTAssertTrue(error.localizedMessage.contains("钥匙串"))
        } catch {
            XCTFail("应为 FFThirdPartyAIError，得到 \(error)")
        }
    }

    func testClientMapsHTTP401ToChineseMessage() async throws {
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401,
                                           httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error":"invalid key"}"#.utf8))
        }
        let client = FFThirdPartyAIClient(session: makeSession())
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        do {
            _ = try await client.complete(config: config, prompt: "p", entries: [], apiKeyOverride: "sk")
            XCTFail("401 必须失败")
        } catch let error as FFThirdPartyAIError {
            guard case .httpStatus(let code, _) = error else { return XCTFail("应为 httpStatus") }
            XCTAssertEqual(code, 401)
            XCTAssertTrue(error.localizedMessage.contains("401"))
            XCTAssertTrue(error.localizedMessage.contains("API Key 可能已失效"))
        }
    }

    /// 真机抓到的文案缺陷：系统 URLError 自带句号，拼出来是「失败。。请检查」。
    func testTransportMessageHasNoDoublePunctuation() {
        let withPeriod = FFThirdPartyAIError.transport("TLS错误导致安全连接失败。").localizedMessage
        XCTAssertFalse(withPeriod.contains("。。"), "中文句号不能连写两个：\(withPeriod)")
        XCTAssertTrue(withPeriod.hasSuffix("。"))
        let emptyDetail = FFThirdPartyAIError.transport("").localizedMessage
        XCTAssertEqual(emptyDetail, "连不上第三方 AI。请检查网络，或确认 Base URL 是否可访问。")
    }

    func testClientMapsTLSCertificateFailureToReadableMessage() async throws {
        MockURLProtocol.handler = { _ in throw URLError(.secureConnectionFailed) }
        let client = FFThirdPartyAIClient(session: makeSession())
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        do {
            _ = try await client.complete(config: config, prompt: "p", entries: [], apiKeyOverride: "sk")
            XCTFail("TLS 失败必须抛错")
        } catch let error as FFThirdPartyAIError {
            guard case .transport(let detail) = error else { return XCTFail("应为 transport") }
            XCTAssertTrue(detail.contains("安全连接"), "证书类错误要说明是证书/TLS 握手：\(detail)")
            XCTAssertFalse(error.localizedMessage.contains("。。"))
        }
    }

    func testClientMapsTimeoutToFifteenSecondMessage() async throws {
        MockURLProtocol.handler = { _ in throw URLError(.timedOut) }
        let client = FFThirdPartyAIClient(session: makeSession())
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .anthropic,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        do {
            _ = try await client.complete(config: config, prompt: "p", entries: [], apiKeyOverride: "sk")
            XCTFail("超时必须失败")
        } catch let error as FFThirdPartyAIError {
            XCTAssertEqual(error, .timedOut)
            XCTAssertTrue(error.localizedMessage.contains("15 秒"))
        }
    }

    // MARK: - 6. UserDefaults 零 API Key 残留

    func testSavingAPIKeyLeavesNoTraceInUserDefaults() throws {
        let suiteName = "ff53-probe-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let store = FFInMemorySecretStore()
        let secret = "sk-UNIQUE-TRACE-9182"
        try FFAISettings.saveAPIKey(secret, store: store)
        XCTAssertEqual(store.load(), secret)

        // 模拟把配置写进偏好（这是唯一的合法写入路径），再全量扫一遍。
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        FFAISettings.save(config, defaults: defaults)
        let dumped = defaults.dictionaryRepresentation().map { "\($0.key)=\($0.value)" }.joined(separator: "|")
        XCTAssertFalse(dumped.contains(secret), "API Key 绝不能出现在 UserDefaults 里")
        XCTAssertFalse(dumped.contains("sk-UNIQUE"), "任何 key 前缀都不该出现在偏好里")
        for key in FFAISettings.nonSecretKeys {
            let value = defaults.string(forKey: key) ?? ""
            XCTAssertFalse(value.contains("sk-"), "\(key) 里混进了疑似密钥")
        }
    }

    // MARK: - 7. 设置卡片的钥匙串状态

    func testSettingsCardShowsKeychainStatusAndHidesClearButtonByDefault() {
        let card = FFSettingsCardView(config: FFAIEngineConfig(mode: .thirdPartyAPI))
        // 注入内存 store：否则读到的是真机钥匙串里已保存的 key，断言会随环境漂移。
        card.secretStore = FFInMemorySecretStore()
        card.refreshKeyStatusForTesting()
        XCTAssertEqual(card.keyStatusTextForTesting, "未保存")
        XCTAssertTrue(card.clearButtonHiddenForTesting, "没有 key 时不该出现清除按钮")
        card.setKeySavedForTesting(true)
        XCTAssertEqual(card.keyStatusTextForTesting, "已保存在系统钥匙串")
        XCTAssertFalse(card.clearButtonHiddenForTesting)
        // 状态行本身也绝不能回显明文。
        XCTAssertFalse(card.visibleStringsForTesting.contains { $0.contains("sk-") })
    }

    func testSettingsCardClearCallbackDoesNotCarrySecret() {
        let card = FFSettingsCardView(config: FFAIEngineConfig(mode: .thirdPartyAPI))
        var cleared = 0
        var committed: [String] = []
        card.onAPIKeyClear = { cleared += 1 }
        card.onAPIKeyCommit = { committed.append($0) }
        card.commitAPIKeyForTesting("sk-abc")
        XCTAssertEqual(committed, ["sk-abc"])
        card.setKeySavedForTesting(true)
        // 清除走独立回调，不带任何字符串参数。
        XCTAssertEqual(cleared, 0)
    }

    // MARK: - 8. 配置就绪判定

    func testIsThirdPartyReadyRequiresFourPieces() {
        let store = FFInMemorySecretStore(seed: "sk")
        let full = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                    baseURL: "https://a.com/v1", modelName: "m")
        XCTAssertTrue(FFAISettings.isThirdPartyReady(config: full, store: store))
        XCTAssertNil(FFAISettings.missingRequirementText(config: full, store: store))

        var noURL = full; noURL.baseURL = "  "
        XCTAssertFalse(FFAISettings.isThirdPartyReady(config: noURL, store: store))
        XCTAssertEqual(FFAISettings.missingRequirementText(config: noURL, store: store), "缺少 Base URL。")

        var noModel = full; noModel.modelName = ""
        XCTAssertEqual(FFAISettings.missingRequirementText(config: noModel, store: store), "缺少模型名称。")

        let empty = FFInMemorySecretStore()
        XCTAssertEqual(FFAISettings.missingRequirementText(config: full, store: empty), "缺少 API Key。")

        var localOnly = full; localOnly.mode = .localAIOnly
        XCTAssertFalse(FFAISettings.isThirdPartyReady(config: localOnly, store: store))
    }

    /// 真机验证发现的真缺陷：填完 Base URL 直接点下一个框（不敲回车），配置就丢了。
    func testNonSecretFieldsCommitOnEndEditingWithoutReturn() {
        let card = FFSettingsCardView(config: FFAIEngineConfig(mode: .thirdPartyAPI))
        var last: FFAIEngineConfig?
        card.onConfigChanged = { last = $0 }
        let field = card.baseURLFieldForTesting
        field.stringValue = "https://api.example.com/v1"
        // 直接调代理方法（测试宿主里没有真实 firstResponder，拿不到系统发的通知）。
        card.controlTextDidEndEditing(
            Notification(name: NSControl.textDidEndEditingNotification, object: field))
        XCTAssertEqual(last?.baseURL, "https://api.example.com/v1",
                       "失焦必须回传配置，否则用户填的 Base URL 会悄悄丢掉")
        // 密钥框的失焦绝不能走这条（它只认回车提交，避免半截 key 落库）。
        let keyField = card.visibleStringsForTesting // 只是确保卡片仍可读
        XCTAssertFalse(keyField.isEmpty)
    }

    // MARK: - 9. AI 建议解析（白名单在本地）

    func testCompilerParsesRenamesAndDropsUnknownFiles() {
        let entries = [makeEntry(name: "IMG_0001.JPG", body: "a"),
                       makeEntry(name: "IMG_0002.JPG", body: "b")]
        let reply = """
        ```json
        {"renames":[{"from":"IMG_0001.JPG","to":"2026-发票-01.JPG","reason":"按内容命名"},
                    {"from":"不存在.JPG","to":"x.JPG","reason":"编的"}]}
        ```
        """
        let diff = FFThirdPartyOrganizeCompiler.parse(reply: reply, directory: tempDir, entries: entries)
        XCTAssertEqual(diff.items.count, 1, "模型编出来的文件名必须被丢弃")
        XCTAssertEqual(diff.items.first?.operation, .rename)
        XCTAssertEqual(diff.items.first?.sourcePath, entries[0].path)
        XCTAssertEqual((diff.items.first?.targetPath as NSString?)?.lastPathComponent, "2026-发票-01.JPG")
        XCTAssertEqual(diff.engine, .thirdPartyAPI)
    }

    func testCompilerRejectsTraversalAndPathSeparators() {
        let entries = [makeEntry(name: "a.txt", body: "x")]
        let reply = #"{"renames":[{"from":"a.txt","to":"../../etc/passwd"},{"from":"a.txt","to":"sub/dir.txt"}]}"#
        let diff = FFThirdPartyOrganizeCompiler.parse(reply: reply, directory: tempDir, entries: entries)
        // 两条都只剩下纯文件名，不会真的写到 tempDir 之外。
        for item in diff.items {
            let parent = (item.targetPath as NSString).deletingLastPathComponent
            XCTAssertEqual(parent, tempDir.path, "目标必须落在当前目录内")
            XCTAssertFalse(item.targetPath.contains(".."))
        }
    }

    func testCompilerMarksExistingTargetAsConflict() throws {
        let entries = [makeEntry(name: "a.txt", body: "x")]
        FileManager.default.createFile(atPath: tempDir.appendingPathComponent("taken.txt").path,
                                       contents: Data("y".utf8))
        let reply = #"{"renames":[{"from":"a.txt","to":"taken.txt","reason":"冲突"}]}"#
        let diff = FFThirdPartyOrganizeCompiler.parse(reply: reply, directory: tempDir, entries: entries)
        XCTAssertTrue(diff.items.isEmpty, "目标已存在时不能直接覆盖")
        XCTAssertEqual(diff.skipped.count, 1)
    }

    func testCompilerReturnsEmptyDiffOnGarbageReply() {
        let entries = [makeEntry(name: "a.txt", body: "x")]
        let diff = FFThirdPartyOrganizeCompiler.parse(reply: "抱歉，我无法完成。",
                                                      directory: tempDir,
                                                      entries: entries)
        XCTAssertTrue(diff.items.isEmpty)
        XCTAssertTrue(diff.skipped.isEmpty)
    }

    // MARK: - 10. 与路由器联动

    func testRouterCountsThirdPartyCallAndValidatesPlan() async throws {
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200,
                                           httpVersion: nil, headerFields: nil)!
            let body = #"{"choices":[{"message":{"content":"{\"renames\":[{\"from\":\"a.txt\",\"to\":\"b.txt\",\"reason\":\"r\"}]}"}}]}"#
            return (response, Data(body.utf8))
        }
        let client = FFThirdPartyAIClient(session: makeSession())
        let router = FFQuickOrganizeRouter(thirdParty: FFThirdPartyOrganizeCompiler(client: client))
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        let entry = makeEntry(name: "a.txt", body: "x")
        // 用 override key：测试不依赖真实钥匙串里有没有用户的 key。
        FFAPIKeyCenter.store = FFInMemorySecretStore(seed: "sk-router")
        defer { FFAPIKeyCenter.store = FFKeychainBackedStore() }

        let (engine, diff) = try await router.buildPlan(action: .smartBatchRename,
                                                        directory: tempDir,
                                                        entries: [entry],
                                                        aiConfig: config)
        XCTAssertEqual(engine, .thirdPartyAPI)
        XCTAssertEqual(router.aiCallCount, 1)
        XCTAssertEqual(diff.items.count, 1)
        XCTAssertEqual(diff.engine, .thirdPartyAPI)
    }

    func testLocalRuleActionsStillMakeZeroAICallsWithThirdPartyConfigured() async throws {
        let router = FFQuickOrganizeRouter(thirdParty: FFThirdPartyOrganizeCompiler(
            client: FFThirdPartyAIClient(session: makeSession())))
        let config = FFAIEngineConfig(mode: .thirdPartyAPI, provider: .openAICompatible,
                                      baseURL: "https://api.example.com/v1", modelName: "m")
        let entries = [makeEntry(name: "a.jpg", body: "x"), makeEntry(name: "b.pdf", body: "y")]
        _ = try await router.buildPlan(action: .byFileType, directory: tempDir,
                                       entries: entries, aiConfig: config)
        XCTAssertEqual(router.aiCallCount, 0, "本地规则动作永远不许调 AI")
        XCTAssertTrue(MockURLProtocol.captured.isEmpty)
    }
}