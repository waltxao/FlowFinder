import Foundation

/// 文本编辑基线：文件身份与内容版本。保存时先核对，避免覆盖外部新版本。
struct FFDocumentVersion: Equatable {
    let volume: dev_t
    let inode: ino_t
    let bytes: Data

    init?(_ url: URL) {
        var st = stat()
        guard lstat(url.path, &st) == 0, st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              st.st_size <= Int64(FFTextFilePolicy.maxEditableBytes),
              let bytes = try? Data(contentsOf: url) else { return nil }
        volume = st.st_dev
        inode = st.st_ino
        self.bytes = bytes
    }

    static func read(_ url: URL) -> (Self?, FFTextFilePolicy.LoadResult) {
        guard FFTextFilePolicy.format(forExtension: url.pathExtension) != nil,
              let snapshot = Self(url) else { return (nil, FFTextFilePolicy.load(url: url)) }
        if let text = String(data: snapshot.bytes, encoding: .utf8) {
            return (snapshot, .editable(text: text, byteCount: snapshot.bytes.count))
        }
        return (nil, .readonlyPreview(text: FFTextFilePolicy.decode(snapshot.bytes),
                                      byteCount: snapshot.bytes.count))
    }

    func save(_ text: String, to url: URL) throws -> Self {
        let conflict = NSError(domain: "FlowFinder", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "磁盘版本已变更或不可用。已保留草稿，请复制草稿后重新打开并核对。"])
        var result: Self?
        guard text.utf8.count <= FFTextFilePolicy.maxEditableBytes else {
            throw NSError(domain: "FlowFinder", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "内容超过 2 MiB 编辑上限，请复制草稿到外部编辑器保存。"])
        }
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do {
                guard self == Self(target) else { throw conflict }
                try FFTextFileWriter.saveAtomically(text, to: target)
                guard let next = Self(target), next.bytes == Data(text.utf8) else { throw conflict }
                result = next
            } catch { failure = error }
        }
        if let failure { throw failure }
        if let coordinationError { throw coordinationError }
        guard let result else { throw conflict }
        return result
    }
}

/// v0.8.1 Task 4.4 · HTML / JSON / Markdown / TXT 卡片式预览与编辑的纯策略层。
///
/// 纪律（PLAN 模块 D 硬契约）：
/// 1. 超过 2MB 一律只读预览前 512KB，绝不让 NSTextView 整份加载几十 MB 日志；
/// 2. JSON 格式化失败必须把 NSError 交回调用方，卡片顶部红条展示；
/// 3. 保存只走 Data.write(options: .atomic)，禁止非原子覆盖原文件。

/// 文本卡片支持的格式判定与加载结果。
public enum FFTextFilePolicy {

    /// 可编辑阈值：2MB。
    public static let maxEditableBytes: Int = 2 * 1024 * 1024
    /// 超阈值时的只读预览前缀：512KB。
    public static let readonlyPrefixBytes: Int = 512 * 1024

    /// 后缀白名单（架构文档 §2.4 模块 D）。
    public static let editableExtensions: Set<String> = [
        "html", "htm", "json", "md", "markdown", "txt", "log", "yml", "yaml"
    ]

    /// 后缀 -> 卡片格式；不在白名单返回 nil。
    public static func format(forExtension ext: String) -> FFTextEditorFormat? {
        switch ext.lowercased() {
        case "html", "htm": return .html
        case "json": return .json
        case "md", "markdown": return .markdown
        case "txt", "log", "yml", "yaml": return .plainText
        default: return nil
        }
    }

    public static func isEditableFile(_ url: URL) -> Bool {
        !url.hasDirectoryPath && format(forExtension: url.pathExtension) != nil
    }

    /// 是否超过可编辑阈值（用于卡片顶部提示条）。
    public static func exceedsEditableLimit(byteCount: Int) -> Bool {
        byteCount > maxEditableBytes
    }

    public static func sizeText(_ byteCount: Int) -> String {
        let mb = Double(byteCount) / (1024 * 1024)
        if mb >= 1 { return String(format: "%.1f MB", mb) }
        let kb = Double(byteCount) / 1024
        return String(format: "%.0f KB", max(1, kb))
    }

    /// 加载结果：可编辑 / 只读片段 / 不支持 / 读不出。
    public enum LoadResult: Equatable {
        case editable(text: String, byteCount: Int)
        case readonlyPreview(text: String, byteCount: Int)
        case unsupported
        case unreadable(reason: String)

        public var isEditable: Bool {
            if case .editable = self { return true }
            return false
        }

        public var text: String? {
            switch self {
            case let .editable(text, _), let .readonlyPreview(text, _): return text
            default: return nil
            }
        }

        /// 只读提示文案（可编辑时为空）。
        public var noticeText: String? {
            switch self {
            case let .readonlyPreview(_, bytes):
                if !FFTextFilePolicy.exceedsEditableLimit(byteCount: bytes) {
                    return "编码未确认，仅按 Latin-1 只读预览。请在外部编辑器确认编码并另存 UTF-8 副本。"
                }
                return "文件较大（\(FFTextFilePolicy.sizeText(bytes))），已以只读片段打开前 512KB"
            case .unsupported:
                return "这种文件暂不支持在卡片中编辑"
            case let .unreadable(reason):
                return "读不出这个文件：\(reason)"
            case .editable:
                return nil
            }
        }
    }

    /// 读文件并决定能否编辑。超过阈值只读前 512KB。
    public static func load(url: URL) -> LoadResult {
        guard let format = format(forExtension: url.pathExtension) else { return .unsupported }
        _ = format
        let attrs: [FileAttributeKey: Any]
        do {
            attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            return .unreadable(reason: error.localizedDescription)
        }
        let byteCount = (attrs[.size] as? NSNumber)?.intValue ?? 0
        do {
            if exceedsEditableLimit(byteCount: byteCount) {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                // The limit can split the last UTF-8 scalar. Check its continuation
                // bytes before trimming, so a genuinely invalid tail still falls back.
                let bytes = try handle.read(upToCount: readonlyPrefixBytes + 3) ?? Data()
                let prefix = bytes.prefix(readonlyPrefixBytes)
                if bytes.count > prefix.count && bytes[prefix.count] & 0xc0 == 0x80 {
                    for cut in 1...3 {
                        let start = prefix.count - cut
                        let scalar = bytes[start...].prefix(4)
                        let lead = scalar[scalar.startIndex]
                        let width = lead >= 0xf0 ? 4 : (lead >= 0xe0 ? 3 : 2)
                        if width > cut, scalar.count >= width,
                           String(data: scalar.prefix(width), encoding: .utf8) != nil,
                           let text = String(data: prefix.dropLast(cut), encoding: .utf8) {
                            return .readonlyPreview(text: text, byteCount: byteCount)
                        }
                    }
                }
                return .readonlyPreview(text: decode(prefix), byteCount: byteCount)
            }
            let data = try Data(contentsOf: url)
            return .editable(text: decode(data), byteCount: byteCount)
        } catch {
            return .unreadable(reason: error.localizedDescription)
        }
    }

    /// 先按 UTF-8 解，坏了再退 Latin-1（只读展示也不该整张卡空掉）。
    static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }
}

/// JSON 格式化与校验（PLAN 模块 D 第 3 条）。
public enum FFJSONFormatter {

    public enum Failure: Error, Equatable {
        case invalidEncoding
        case invalidSyntax(String)

        public var localizedText: String {
            switch self {
            case .invalidEncoding: return "内容不是合法的 UTF-8 文本"
            case let .invalidSyntax(detail): return "JSON 语法错误：\(detail)"
            }
        }
    }

    /// 成功返回 2 空格缩进 + key 排序后的文本；失败返回具体原因。
    public static func format(_ raw: String) -> Result<String, Failure> {
        guard let data = raw.data(using: .utf8) else { return .failure(.invalidEncoding) }
        do {
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            let pretty = try JSONSerialization.data(withJSONObject: object,
                                                    options: [.prettyPrinted, .sortedKeys])
            return .success(String(decoding: pretty, as: UTF8.self))
        } catch {
            return .failure(.invalidSyntax((error as NSError).localizedDescription))
        }
    }
}

/// 原子保存（PLAN 模块 D 第 4 条）：只此一个写盘出口。
public enum FFTextFileWriter {

    /// 失败抛 NSError；成功返回写入字节数。
    @discardableResult
    public static func saveAtomically(_ content: String, to url: URL) throws -> Int {
        let data = Data(content.utf8)
        try data.write(to: url, options: [.atomic])
        return data.count
    }
}
