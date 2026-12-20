import Foundation

// MARK: - v0.8.1 Phase 5 · Task 5.3 · 第三方 AI API 适配器
//
// 三家请求形态（PLAN 模块 F）：
// - openAICompatible: POST {base}/chat/completions，Authorization: Bearer；
// - anthropic:        POST {base}/messages，x-api-key + anthropic-version；
// - gemini:           POST {base}/models/{model}:generateContent，x-goog-api-key；
//   严禁把 key 拼进 `?key=`（会被代理与访问日志记下来）。
//
// 脱敏铁律：`metadataOnlyPrivacy == true`（默认）时只序列化 name / ext / sizeBytes / mtimeISO，
// 既不含文件正文，也不含完整用户主目录路径。

/// 请求构造与响应的失败原因（全部有中文说法，绝不把英文原文丢给用户）。
enum FFThirdPartyAIError: Error, Equatable {
    /// 钥匙串里没有 key。
    case missingAPIKey
    /// Base URL 为空或不是合法 http(s)。
    case invalidBaseURL(String)
    /// 没填模型名。
    case missingModel
    /// 服务端返回非 2xx。
    case httpStatus(code: Int, body: String)
    /// 15 秒超时。
    case timedOut
    /// 网络层失败（断网 / DNS / TLS）。
    case transport(String)
    /// 2xx 但解析不出正文。
    case emptyResponse

    var localizedMessage: String {
        switch self {
        case .missingAPIKey:
            return "还没有填写第三方 AI 的 API Key。请到「设置 › 快捷整理与 AI 引擎路由」里填写，保存后会存进系统钥匙串。"
        case .invalidBaseURL(let raw):
            return raw.isEmpty
                ? "第三方 AI 的 Base URL 是空的。请填写服务商地址，例如 https://api.openai.com/v1 。"
                : "Base URL 不是合法的 http(s) 地址：「\(raw)」。请检查是否漏了 https:// 。"
        case .missingModel:
            return "还没有填写模型名称。请填服务商文档里的模型 ID，例如 gpt-4o-mini 或 claude-3-5-sonnet-latest。"
        case .httpStatus(let code, let body):
            let hint: String
            switch code {
            case 401, 403:
                hint = "API Key 可能已失效或被拒绝。"
            case 404:
                hint = "Base URL 或模型名称可能写错了。"
            case 429:
                hint = "调用太频繁或额度用完了，稍后再试。"
            case 500...599:
                hint = "服务商那边出错了，稍后再试。"
            default:
                hint = "服务端拒绝了这次请求。"
            }
            let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = detail.count > 180 ? String(detail.prefix(180)) + "…" : detail
            return clipped.isEmpty
                ? "第三方 AI 返回 \(code)。\(hint)"
                : "第三方 AI 返回 \(code)。\(hint)（\(clipped)）"
        case .timedOut:
            return "等了 15 秒还没收到第三方 AI 的回复，已中断这次调用。请检查网络，或换一个更快的模型。"
        case .transport(let detail):
            // 系统给的 URLError 说明自带句号（「…安全连接失败。」），直接拼会出「。。」。
            let trimmed = detail.trimmingCharacters(in: CharacterSet(charactersIn: "。. "))
            return trimmed.isEmpty
                ? "连不上第三方 AI。请检查网络，或确认 Base URL 是否可访问。"
                : "连不上第三方 AI：\(trimmed)。请检查网络，或确认 Base URL 是否可访问。"
        case .emptyResponse:
            return "第三方 AI 这次没有返回任何内容，可以再试一次。"
        }
    }
}

// MARK: - 脱敏载荷

/// 发给第三方 AI 的单条文件摘要。**没有 path 字段**：即使 metadataOnly 关掉，
/// 也只用相对目录的文件名，绝不把用户主目录整条路径交出去。
struct FFAIFileSummary: Codable, Equatable {
    let name: String
    let ext: String
    let sizeBytes: UInt64
    let mtimeISO: String
    /// 仅在 `metadataOnlyPrivacy == false` 时出现（文本文件前 400 字符）。
    let excerpt: String?

    enum CodingKeys: String, CodingKey {
        case name, ext, sizeBytes, mtimeISO, excerpt
    }
}

enum FFAIPayloadBuilder {
    /// ISO8601（秒级，UTC），避免本地时区串进模型导致误判年月。
    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func summary(for entry: FileEntry,
                        metadataOnly: Bool,
                        maxExcerpt: Int = 400) -> FFAIFileSummary {
        let ext = (entry.name as NSString).pathExtension.lowercased()
        var excerpt: String? = nil
        if !metadataOnly {
            excerpt = readExcerpt(atPath: entry.path, maxBytes: maxExcerpt)
        }
        return FFAIFileSummary(name: entry.name,
                               ext: ext,
                               sizeBytes: onDiskSize(ofPath: entry.path),
                               mtimeISO: isoString(entry.modificationDate),
                               excerpt: excerpt)
    }

    static func summaries(for entries: [FileEntry], metadataOnly: Bool) -> [FFAIFileSummary] {
        // 上限 200 条：整理动作只关心当前目录一屏内的候选，避免一次请求几十万 token。
        entries.prefix(200).map { summary(for: $0, metadataOnly: metadataOnly) }
    }

    static func onDiskSize(ofPath path: String) -> UInt64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    /// 只读前若干字节，二进制（含 NUL）直接放弃，绝不上传图片/视频字节。
    static func readExcerpt(atPath path: String, maxBytes: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: maxBytes)
        guard !data.isEmpty, !data.contains(0) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 请求构造（纯函数，测试直接断言，不联网）

enum FFAIRequestFactory {

    /// 三家端点路径不同；Gemini 的模型名是 path 的一部分。
    static func endpoint(provider: FFThirdPartyAIProvider,
                         baseURL: String,
                         model: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let base = URL(string: trimmed),
              let scheme = base.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw FFThirdPartyAIError.invalidBaseURL(trimmed)
        }
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty else { throw FFThirdPartyAIError.missingModel }

        var path = base.absoluteString
        while path.hasSuffix("/") { path.removeLast() }
        switch provider {
        case .openAICompatible:
            path += "/chat/completions"
        case .anthropic:
            path += "/messages"
        case .gemini:
            path += "/models/" + modelName + ":generateContent"
        }
        guard let url = URL(string: path) else { throw FFThirdPartyAIError.invalidBaseURL(trimmed) }
        return url
    }

    /// 请求头。Gemini 的 key 只走 header，绝不拼 query。
    static func headers(provider: FFThirdPartyAIProvider, apiKey: String) -> [String: String] {
        var headers = ["Content-Type": "application/json"]
        switch provider {
        case .openAICompatible:
            headers["Authorization"] = "Bearer " + apiKey
        case .anthropic:
            headers["x-api-key"] = apiKey
            headers["anthropic-version"] = "2023-06-01"
        case .gemini:
            headers["x-goog-api-key"] = apiKey
        }
        return headers
    }

    /// 请求体。`files` 已按 metadataOnly 脱敏，本函数不再碰磁盘。
    static func body(provider: FFThirdPartyAIProvider,
                     model: String,
                     prompt: String,
                     files: [FFAIFileSummary]) throws -> Data {
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FFThirdPartyAIError.missingModel
        }
        let manifest = try JSONEncoder().encode(files)
        let manifestText = String(data: manifest, encoding: .utf8) ?? "[]"
        let fullPrompt = prompt + "\n\n文件清单（JSON）：\n" + manifestText
        let payload: [String: Any]
        switch provider {
        case .openAICompatible:
            payload = [
                "model": model,
                "messages": [["role": "user", "content": fullPrompt]],
                "temperature": 0,
            ]
        case .anthropic:
            payload = [
                "model": model,
                "max_tokens": 1024,
                "messages": [["role": "user", "content": fullPrompt]],
            ]
        case .gemini:
            payload = [
                "contents": [["parts": [["text": fullPrompt]]]],
                "generationConfig": ["temperature": 0],
            ]
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [])
    }

    /// 从三家各自的结构里抠出正文。
    static func text(fromResponse data: Data, provider: FFThirdPartyAIProvider) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FFThirdPartyAIError.emptyResponse
        }
        let text: String?
        switch provider {
        case .openAICompatible:
            let choices = root["choices"] as? [[String: Any]]
            let message = choices?.first?["message"] as? [String: Any]
            text = message?["content"] as? String
        case .anthropic:
            let blocks = root["content"] as? [[String: Any]]
            text = blocks?.compactMap { $0["text"] as? String }.joined()
        case .gemini:
            let candidates = root["candidates"] as? [[String: Any]]
            let content = candidates?.first?["content"] as? [String: Any]
            let parts = content?["parts"] as? [[String: Any]]
            text = parts?.compactMap { $0["text"] as? String }.joined()
        }
        guard let value = text, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FFThirdPartyAIError.emptyResponse
        }
        return value
    }

    /// 测试与生产的统一会话配置：超时 15s、禁 cookie、禁缓存。
    static func makeSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        return URLSession(configuration: configuration)
    }
}

// MARK: - 客户端

/// 一次性的第三方 AI 调用器。**不持有 key**：每次 `complete` 现取，用完即弃。
final class FFThirdPartyAIClient {
    /// 生产默认超时（PLAN 模块 F 硬要求 15s）。
    static let timeoutSeconds: TimeInterval = 15

    private let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? FFAIRequestFactory.makeSession()
    }

    /// 发一次对话请求并返回纯文本；任何失败都抛 `FFThirdPartyAIError`（已有中文说法）。
    func complete(config: FFAIEngineConfig,
                  prompt: String,
                  entries: [FileEntry],
                  apiKeyOverride: String? = nil) async throws -> String {
        let key = (apiKeyOverride ?? FFAPIKeyCenter.load() ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw FFThirdPartyAIError.missingAPIKey }

        let url = try FFAIRequestFactory.endpoint(provider: config.provider,
                                                  baseURL: config.baseURL,
                                                  model: config.modelName)
        let files = FFAIPayloadBuilder.summaries(for: entries,
                                                 metadataOnly: config.metadataOnlyPrivacy)
        let payload = try FFAIRequestFactory.body(provider: config.provider,
                                                  model: config.modelName,
                                                  prompt: prompt,
                                                  files: files)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.timeoutSeconds
        request.httpBody = payload
        for (field, value) in FFAIRequestFactory.headers(provider: config.provider, apiKey: key) {
            request.setValue(value, forHTTPHeaderField: field)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            if error.code == .timedOut { throw FFThirdPartyAIError.timedOut }
            // TLS 类失败的 localizedDescription 是「…安全连接失败。」这种整句，
            // 单独辨认出来换成用户能对上「证书/网络」的说明。
            if error.code == .secureConnectionFailed || error.code == .serverCertificateUntrusted
                || error.code == .serverCertificateHasBadDate || error.code == .serverCertificateNotYetValid
                || error.code == .serverCertificateHasUnknownRoot {
                throw FFThirdPartyAIError.transport("安全连接建立失败（证书或 TLS 握手被拒）")
            }
            throw FFThirdPartyAIError.transport(error.localizedDescription)
        } catch {
            throw FFThirdPartyAIError.transport(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw FFThirdPartyAIError.httpStatus(code: http.statusCode, body: body)
        }
        return try FFAIRequestFactory.text(fromResponse: data, provider: config.provider)
    }
}

// MARK: - 接入「快捷整理」的语义编译器

/// 把第三方 AI 接到 Task 5.2 的路由器上：模型只被允许**建议**重命名，
/// 任何 delete / shell / 越 root 的建议都会在 `FFPlanDiffCompiler.validate` 里被整单拒绝。
struct FFThirdPartyOrganizeCompiler: FFOrganizeAICompiler {
    var engine: FFOrganizeExecutionEngine { .thirdPartyAPI }

    private let client: FFThirdPartyAIClient

    init(client: FFThirdPartyAIClient = FFThirdPartyAIClient()) {
        self.client = client
    }

    /// 提示词只描述「输出什么」，不给模型任何删除权限（白名单在本地，不靠模型自觉）。
    static let prompt = """
    你是文件整理助手。根据文件名、扩展名、大小与修改时间，给出一份批量重命名方案。
    只允许返回 JSON，格式为：{"renames":[{"from":"原名","to":"新名","reason":"一句中文理由"}]}
    新名只能是文件名的变化（不含路径分隔符、不含 ..、不含 / ），必须保留原扩展名。
    不要返回删除、移动、执行命令等任何其它操作。
    """

    func compile(action: FFQuickOrganizeAction,
                 directory: URL,
                 entries: [FileEntry],
                 config: FFAIEngineConfig) async throws -> FFOrganizePlanDiff {
        let reply = try await client.complete(config: config,
                                              prompt: Self.prompt,
                                              entries: entries)
        return try Self.checkedPlan(reply: reply, directory: directory, entries: entries)
    }

    /// 容错解析：模型常把 JSON 包在 ```json 围栏里，先把围栏剥掉。
    static func parse(reply: String,
                      directory: URL,
                      entries: [FileEntry]) -> FFOrganizePlanDiff {
        (try? checkedPlan(reply: reply, directory: directory, entries: entries, strict: false))
            ?? FFOrganizePlanDiff(engine: .thirdPartyAPI, items: [], skipped: [])
    }

    static func checkedPlan(reply: String, directory: URL, entries: [FileEntry], strict: Bool = true) throws -> FFOrganizePlanDiff {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let renames = root["renames"] as? [[String: Any]] else {
            throw FFThirdPartyAIError.transport("整理响应格式错误，请重试")
        }
        let byName = Dictionary(entries.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var targets = Set<String>()
        var items: [FFPlanOperationItem] = []
        var skipped: [FFOrganizeConflict] = []
        for rename in renames {
            guard let from = (rename["from"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let rawTo = (rename["to"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                continue
            }
            // 只认当前目录里确实存在的文件：模型编出来的名字一律丢弃，绝不凭空造计划。
            guard let entry = byName[from] else { continue }
            // 新名必须是纯文件名，且不含路径穿越；否则记为冲突由用户重试。
            let newName = (rawTo as NSString).lastPathComponent
            guard newName == rawTo, !newName.isEmpty, newName != from,
                  newName != ".", newName != "..",
                  !newName.contains("/"), !newName.contains("\u{0}") else {
                continue
            }
            let target = (directory.path as NSString).appendingPathComponent(newName)
            if !seen.insert(from).inserted || !targets.insert(target.lowercased()).inserted || FileManager.default.fileExists(atPath: target) {
                skipped.append(FFOrganizeConflict(fileName: from, targetDirectory: newName))
                continue
            }
            let reason = (rename["reason"] as? String) ?? "AI 建议重命名"
            items.append(FFPlanOperationItem(operation: .rename,
                                             sourcePath: entry.path,
                                             targetPath: target,
                                             note: reason))
        }
        if !renames.isEmpty && items.isEmpty && skipped.isEmpty {
            throw FFThirdPartyAIError.transport("整理响应没有可用的改名建议，请重试")
        }
        if strict && items.count + skipped.count < renames.count {
            throw FFThirdPartyAIError.transport("建议部分无效：可用 " + String(items.count) + "，无效 " + String(renames.count - items.count - skipped.count) + "，请重试")
        }
        return FFOrganizePlanDiff(engine: .thirdPartyAPI, items: items, skipped: skipped)
    }
}
