import Foundation
import PDFKit
import Vision
import AppKit

// MARK: - 内容提取（v0.8.1 Phase 5 · Task 5.1）

/// 一个可被索引的内容块。`ord` 是文档内序号，与 Rust `chunks.ord` 一致。
public struct FFContentChunk: Equatable {
    public let ord: Int
    public let text: String

    public init(ord: Int, text: String) {
        self.ord = ord
        self.text = text
    }
}

/// 识别出的内容类型，决定走哪条正文提取路径。
public enum FFContentKind: String {
    case plainText
    case markdown
    case sourceCode
    case structured
    case pdf
    case image
    case unsupported
}

/// 一次成功提取的结果。
public struct FFExtractedContent: Equatable {
    public let kind: FFContentKind
    public let text: String
    /// 源文件超过 `maxSourceBytes` 时被截断，只索引了前缀。
    public let truncated: Bool

    public init(kind: FFContentKind, text: String, truncated: Bool) {
        self.kind = kind
        self.text = text
        self.truncated = truncated
    }
}

/// 提取失败的原因。文案直接面向用户，不做二次包装。
public enum FFExtractFailure: Error, Equatable {
    case unreadable(String)
    case binaryContent
    case unsupportedType(String)
    /// 扫描版 PDF、没有文字层的图片：需要 OCR 但系统没给出识别结果。
    case noRecognizableText

    public var localizedMessage: String {
        switch self {
        case .unreadable(let reason): return "无法读取：\(reason)"
        case .binaryContent: return "这是二进制文件，不做正文索引"
        case .unsupportedType(let ext): return "暂不支持索引 .\(ext) 的正文"
        case .noRecognizableText: return "没有可识别的文字（可能是纯图片或加密文档）"
        }
    }
}

/// 本地内容提取器。
///
/// 设计红线（架构文档 §4.1/§4.2）：**全程离线**——不含任何网络调用，
/// 文本走 Foundation，PDF 走 PDFKit，图片走 Vision 本机识别。
/// `usesNetwork == false` 是契约常量，有测试守着，防止后来者悄悄加请求。
public enum FFContentExtractor {

    /// 契约常量：提取过程不需要网络，是「断网可用」的可断言证据。
    public static let usesNetwork = false

    /// 单文档最多切分块数（与 Rust `MAX_CHUNKS_PER_DOC` 一致）。
    public static let maxChunksPerDocument = 32

    /// 每块字符数（§4.2：512 / 64 重叠）。
    public static let chunkCharacters = 512

    /// 相邻块重叠字符数。
    public static let chunkOverlap = 64

    /// 单文件最大读取字节（与 Rust `MAX_FILE_SIZE` 一致：4 MiB）。
    public static let maxSourceBytes = 4 * 1024 * 1024

    /// 二进制嗅探窗口（前 8 KiB 出现 NUL 即判二进制，与 Rust 一致）。
    public static let sniffBytes = 8 * 1024

    /// 走纯文本解码的后缀白名单（与 Rust `INDEXED_EXTENSIONS` 同源主旨）。
    public static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "rtf", "json", "xml", "log", "csv", "s", "h", "c",
        "cpp", "hpp", "py", "rs", "swift", "js", "ts", "mjs", "cjs", "html", "htm",
        "css", "yaml", "yml", "toml", "ini", "cfg", "conf", "plist", "sh", "zsh",
        "bash", "sql", "java", "kt", "go", "rb", "php", "lua", "m", "mm", "pl",
        "tex", "rst", "adoc", "org", "env", "properties", "gradle"
    ]

    /// 无后缀但已知是文本的文件名（小写比较）。
    public static let knownTextBasenames: Set<String> = [
        "readme", "license", "makefile", "dockerfile", "gitignore",
        "gitattributes", "editorconfig"
    ]

    /// 后缀 → 内容类型。未知后缀一律 `.unsupported`。
    public static func kind(forExtension rawExt: String) -> FFContentKind {
        let ext = rawExt.lowercased()
        switch ext {
        case "pdf":
            return .pdf
        case "png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "webp", "bmp":
            return .image
        case "md", "markdown", "rst", "adoc", "org":
            return .markdown
        case "json", "xml", "yaml", "yml", "toml", "plist", "ini", "cfg", "conf",
             "env", "properties", "gradle", "csv":
            return .structured
        default:
            return textExtensions.contains(ext) ? .sourceCode : .unsupported
        }
    }

    /// 后缀（含无后缀文件名）是否值得提取正文。
    public static func isExtractable(fileName: String) -> Bool {
        let lower = fileName.lowercased()
        if knownTextBasenames.contains(lower) { return true }
        let ext = (lower as NSString).pathExtension
        if ext.isEmpty { return false }
        return kind(forExtension: ext) != .unsupported
    }

    // MARK: - 切分与归一化

    /// 按 512/64 重叠切分，最多 `maxChunksPerDocument` 块。
    /// 空文本返回空数组——不产生「空块」，避免向量臂里出现零向量噪声。
    public static func chunk(_ text: String) -> [FFContentChunk] {
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }
        if chars.count <= chunkCharacters {
            return [FFContentChunk(ord: 0, text: text)]
        }
        let step = chunkCharacters - chunkOverlap
        var out: [FFContentChunk] = []
        var start = 0
        while start < chars.count && out.count < maxChunksPerDocument {
            let end = min(start + chunkCharacters, chars.count)
            out.append(FFContentChunk(ord: out.count, text: String(chars[start..<end])))
            if end == chars.count { break }
            start += step
        }
        return out
    }

    /// 归一化：统一换行、去掉控制字符、折叠连续空白。
    /// 目的不是美化，而是让 FTS5 与向量两侧拿到同一份文本。
    public static func normalize(_ text: String) -> String {
        var out = String()
        out.reserveCapacity(text.count)
        var lastWasSpace = false
        for scalar in text.unicodeScalars {
            // 所有空白（换行、制表、连续空格）折叠成一个半角空格：
            // FTS5 与向量两侧拿到的必须是同一份文本，否则片段与命中会错位。
            if scalar == "\r" || scalar == "\n" || scalar == "\t" || scalar == " "
                || CharacterSet.whitespaces.contains(scalar) {
                if !lastWasSpace {
                    out.unicodeScalars.append(" ")
                    lastWasSpace = true
                }
                continue
            }
            if scalar.value < 0x20 { continue }
            out.unicodeScalars.append(scalar)
            lastWasSpace = false
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 读取

    /// 读取并提取一个文件的正文。失败时返回带人话原因的 `FFExtractFailure`。
    public static func extract(at url: URL) -> Result<FFExtractedContent, FFExtractFailure> {
        extractOnce(at: url)
    }

    private static func extractOnce(at url: URL) -> Result<FFExtractedContent, FFExtractFailure> {
        let name = url.lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        let resolved: FFContentKind = knownTextBasenames.contains(name)
            ? .plainText
            : kind(forExtension: ext)

        switch resolved {
        case .unsupported:
            return .failure(.unsupportedType(ext.isEmpty ? url.lastPathComponent : ext))
        case .pdf:
            return extractPDF(at: url)
        case .image:
            return extractImage(at: url)
        case .plainText, .markdown, .sourceCode, .structured:
            return extractTextFile(at: url)
        }
    }

    static func extractTextFile(at url: URL) -> Result<FFExtractedContent, FFExtractFailure> {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        defer { try? handle.close() }

        let data: Data
        do {
            data = try handle.read(upToCount: maxSourceBytes) ?? Data()
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.intValue ?? data.count
        let truncated = fileSize > maxSourceBytes

        let kind = FFContentExtractor.kind(forExtension: url.pathExtension)
        let text: String
        let littleEndian = data.starts(with: [0xff, 0xfe])
        if littleEndian || data.starts(with: [0xfe, 0xff]) {
            // UTF-16 often contains zero bytes, but a decoded NUL is still binary.
            guard data.count.isMultiple(of: 2) else { return .failure(.binaryContent) }
            var payload = data.dropFirst(2)
            if truncated, payload.count >= 2 {
                let highByte = data[data.count - (littleEndian ? 1 : 2)]
                if (0xd8...0xdb).contains(highByte) { payload = payload.dropLast(2) }
            }
            guard let decoded = String(data: payload, encoding: littleEndian ? .utf16LittleEndian : .utf16BigEndian),
                  !decoded.utf8.contains(0) else { return .failure(.binaryContent) }
            text = normalize(decoded)
        } else {
            guard !data.prefix(sniffBytes).contains(0) else { return .failure(.binaryContent) }
            text = normalize(decode(data))
        }
        return .success(FFExtractedContent(kind: kind, text: text, truncated: truncated))
    }

    /// 编码探测顺序与 Rust 侧一致：BOM → UTF-8 → Latin-1 兜底。
    public static func decode(_ data: Data) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return decodeUTF8OrLatin1(data.dropFirst(3))
        }
        if data.starts(with: [0xFF, 0xFE]) {
            return decodeUTF16(Array(data.dropFirst(2)), littleEndian: true)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return decodeUTF16(Array(data.dropFirst(2)), littleEndian: false)
        }
        return decodeUTF8OrLatin1(data)
    }

    private static func decodeUTF8OrLatin1(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func decodeUTF16(_ bytes: [UInt8], littleEndian: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(bytes.count / 2)
        var i = 0
        while i + 1 < bytes.count {
            let lo = UInt16(bytes[i])
            let hi = UInt16(bytes[i + 1])
            units.append(littleEndian ? (lo | (hi << 8)) : ((lo << 8) | hi))
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: - PDF

    static func extractPDF(at url: URL) -> Result<FFExtractedContent, FFExtractFailure> {
        guard let document = PDFDocument(url: url) else {
            return .failure(.unreadable("PDF 无法打开"))
        }
        var pieces: [String] = []
        for index in 0..<document.pageCount {
            if let page = document.page(at: index), let text = page.string, !text.isEmpty {
                pieces.append(text)
            }
        }
        let text = normalize(pieces.joined(separator: "\n"))
        guard !text.isEmpty else {
            // 扫描件没有文字层：交给 Vision OCR 兜底（仍是本机识别）。
            return extractImage(at: url)
        }
        return .success(FFExtractedContent(kind: .pdf, text: text, truncated: false))
    }

    // MARK: - 图像（PNG 文本元数据 + Vision OCR）

    static func extractImage(at url: URL) -> Result<FFExtractedContent, FFExtractFailure> {
        guard let data = try? Data(contentsOf: url) else {
            return .failure(.unreadable("图片无法读取"))
        }
        var pieces: [String] = []
        // ComfyUI / SD / Flux 把生成提示词写进 PNG tEXt/iTXt，比 OCR 更值钱。
        pieces.append(contentsOf: pngTextEntries(from: data).map { "\($0.0): \($0.1)" })
        if let ocr = recognizeText(at: url), !ocr.isEmpty {
            pieces.append(ocr)
        }
        let text = normalize(pieces.joined(separator: "\n"))
        guard !text.isEmpty else { return .failure(.noRecognizableText) }
        return .success(FFExtractedContent(kind: .image, text: text, truncated: false))
    }

    /// 本机 Vision 文字识别。失败或不可用时返回 nil（不抛错，OCR 只是加分项）。
    static func recognizeText(at url: URL) -> String? {
        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let observations = request.results ?? []
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// 从 PNG 二进制里取 tEXt / iTXt 键值对。纯字节解析，可单元测试。
    public static func pngTextEntries(from data: Data) -> [(String, String)] {
        let bytes = [UInt8](data)
        guard bytes.count > 8, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 else { return [] }
        var out: [(String, String)] = []
        var offset = 8
        while offset + 8 <= bytes.count {
            let length = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16
                | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            let typeStart = offset + 4
            guard typeStart + 4 <= bytes.count else { break }
            let type = String(bytes: bytes[typeStart..<(typeStart + 4)], encoding: .isoLatin1) ?? ""
            let dataStart = typeStart + 4
            guard length >= 0, dataStart + length <= bytes.count else { break }
            if type == "tEXt" || type == "iTXt" {
                let payload = Array(bytes[dataStart..<(dataStart + length)])
                if let parsed = parsePNGTextPayload(payload, isInternational: type == "iTXt") {
                    out.append(parsed)
                }
            }
            if type == "IEND" { break }
            offset = dataStart + length + 4 // 跳过 CRC
        }
        return out
    }

    private static func parsePNGTextPayload(_ payload: [UInt8], isInternational: Bool) -> (String, String)? {
        guard let sep = payload.firstIndex(of: 0), sep + 1 < payload.count else { return nil }
        let keyword = String(decoding: payload[0..<sep], as: UTF8.self)
        var body = Array(payload[(sep + 1)...])
        if isInternational {
            // iTXt: compressionFlag, compressionMethod, languageTag\0, translated\0, text
            guard body.count > 2 else { return nil }
            body = Array(body.dropFirst(2))
            guard let langEnd = body.firstIndex(of: 0) else { return nil }
            body = Array(body[(langEnd + 1)...])
            guard let translatedEnd = body.firstIndex(of: 0) else { return nil }
            body = Array(body[(translatedEnd + 1)...])
        }
        let value = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        return (keyword, value)
    }
}
