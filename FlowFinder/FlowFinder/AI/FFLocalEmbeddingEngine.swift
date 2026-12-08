import Foundation

// MARK: - 本地向量嵌入引擎（v0.8.1 Phase 5 · Task 5.1）

/// 一个待比较的文本向量。`values` 已 L2 归一化，点积即余弦相似度。
public struct FFEmbedding: Equatable {
    public let values: [Float]

    public init(values: [Float]) {
        self.values = values
    }

    /// 余弦相似度。两侧都归一化，直接点积；长度不等时按短的一侧截断。
    public func cosine(with other: FFEmbedding) -> Float {
        let n = Swift.min(values.count, other.values.count)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += values[i] * other.values[i] }
        return sum
    }
}

/// 命中结果：文本 + 相似度。用于本地排序与测试断言。
public struct FFEmbeddingHit: Equatable {
    public let identifier: String
    public let text: String
    public let score: Float
}

/// 本地轻量向量引擎。
///
/// 与 Rust `content_index::embed_text` **同一算法**（FNV-1a 哈希词袋 + 次线性词频
/// + 符号散列 + L2 归一化），因此 Swift 侧算出的向量可以和索引里存的向量直接比较。
/// 选它而不是 CoreML/MLX 模型的理由：
///   1) 零模型文件、零下载、断网天然可用（架构文档 §4.1 默认离线红线）；
///   2) 常驻内存只有 `FFEmbeddingEngine.dimension` 个 Float，远离 650 MB 峰值预算；
///   3) 完全确定性，索引写进去的向量换一个构建号读回来仍然可比，不会因为模型
///      版本漂移导致历史索引全部失效。
/// 代价是语义泛化弱于真模型——所以检索走 RRF 融合，词法臂兜住精确命中。
public enum FFLocalEmbeddingEngine {

    /// 向量维度。必须与 Rust `EMBED_DIM` 相等（有测试用 FFI 交叉核对）。
    public static let dimension = 128

    /// 契约常量：不加载模型文件、不发起网络请求。
    public static let usesNetwork = false
    public static let requiresModelFile = false

    /// 常驻内存上界（字节）：一个向量 = dimension × 4 B = 512 B。
    public static var residentBytes: Int { dimension * MemoryLayout<Float>.size }

    // MARK: - 词法

    /// FNV-1a 64 位。与 Rust 侧逐位一致，跨语言可比。
    static func fnv1a(_ token: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in token.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF: return true
        default: return false
        }
    }

    /// 与 Rust `tokenize_for_embedding` 同规则：字母数字连续串（小写），
    /// CJK 串额外产出单字与相邻双字，让部分中文查询也能命中。
    public static func tokenize(_ text: String) -> [String] {
        var out: [String] = []
        var buffer = String()

        func flush() {
            guard !buffer.isEmpty else { return }
            let word = buffer
            buffer.removeAll(keepingCapacity: true)
            let scalars = Array(word.unicodeScalars)
            if scalars.contains(where: isCJK) {
                for scalar in scalars { out.append(String(scalar)) }
                if scalars.count >= 2 {
                    for i in 0..<(scalars.count - 1) {
                        out.append(String(scalars[i]) + String(scalars[i + 1]))
                    }
                }
            }
            out.append(word)
        }

        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" {
                buffer.unicodeScalars.append(scalar)
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    // MARK: - 嵌入

    /// 计算一个文本片段的向量。空文本返回全零向量（而非崩溃或抛错）。
    public static func embed(_ text: String) -> FFEmbedding {
        var counts: [UInt64: Float] = [:]
        for token in tokenize(text) {
            counts[fnv1a(token), default: 0] += 1
        }
        var values = [Float](repeating: 0, count: dimension)
        for (hash, count) in counts {
            let index = Int(hash % UInt64(dimension))
            // 最高位决定符号，抵消一半哈希碰撞带来的同向堆叠。
            let sign: Float = ((hash >> 63) & 1 == 1) ? -1 : 1
            values[index] += sign * (1 + log(count))
        }
        l2Normalize(&values)
        return FFEmbedding(values: values)
    }

    static func l2Normalize(_ values: inout [Float]) {
        let norm = values.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        guard norm > Float.ulpOfOne else { return }
        for i in values.indices { values[i] /= norm }
    }

    // MARK: - 本地排序

    /// 对一组候选文本按与 `query` 的余弦相似度排序，返回前 `limit` 条。
    /// 用于「没有索引时也能给出语义接近的建议」的降级路径。
    public static func rank(
        query: String,
        candidates: [(identifier: String, text: String)],
        limit: Int = 20
    ) -> [FFEmbeddingHit] {
        let queryVector = embed(query)
        guard queryVector.values.contains(where: { $0 != 0 }) else { return [] }
        var hits: [FFEmbeddingHit] = []
        hits.reserveCapacity(candidates.count)
        for candidate in candidates {
            let score = queryVector.cosine(with: embed(candidate.text))
            if score > 0 {
                hits.append(FFEmbeddingHit(identifier: candidate.identifier, text: candidate.text, score: score))
            }
        }
        hits.sort { $0.score > $1.score }
        if limit > 0 && hits.count > limit { hits.removeLast(hits.count - limit) }
        return hits
    }
}