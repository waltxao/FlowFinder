import AppKit
import Foundation

/// v0.8.1 Task 4.3 · 批量重命名的字符级差异（纯函数，便于单测）。
///
/// 为什么需要它：预览表只有「原名称 / 新名称」两列时，批量改名一旦长起来，
/// 用户看到的是两串几乎一样的字符串，得逐字比对才知道哪一段变了——
/// 而重命名的风险恰恰在「我没注意到的地方也被改了」。
/// 把公共前后缀剥离出来，只把真正变化的中段高亮，一眼就能对账。
public enum FFRenameDiff {

    /// 一次差异：公共前缀 + 旧中段 + 新中段 + 公共后缀。
    public struct Result: Equatable {
        public let commonPrefix: String
        public let oldMiddle: String
        public let newMiddle: String
        public let commonSuffix: String

        /// 有没有实质变化（前后完全相同就是 false）。
        public var hasChange: Bool { !oldMiddle.isEmpty || !newMiddle.isEmpty }

        /// `prefix[old→new]suffix` 的单行摘要（日志 / tooltip 用）。
        public var summary: String {
            guard hasChange else { return "（无变化）" }
            return "\(commonPrefix)[\(oldMiddle)→\(newMiddle)]\(commonSuffix)"
        }
    }

    /// 计算 `old` → `new` 的差异。
    ///
    /// 只剥离**线性**的公共前后缀（不做 LCS）：重命名场景里变化通常是一段连续文本，
    /// 线性剥离给出的结果与人的直觉一致，而且不会把 `a.txt → a-1.txt` 拆成碎片。
    public static func compute(old: String, new: String) -> Result {
        let oldChars = Array(old)
        let newChars = Array(new)

        var prefixLength = 0
        while prefixLength < oldChars.count,
              prefixLength < newChars.count,
              oldChars[prefixLength] == newChars[prefixLength] {
            prefixLength += 1
        }

        var suffixLength = 0
        // 后缀不能与前缀重叠（两个都一样长时前缀已经吃完了）。
        while suffixLength < oldChars.count - prefixLength,
              suffixLength < newChars.count - prefixLength,
              oldChars[oldChars.count - 1 - suffixLength] == newChars[newChars.count - 1 - suffixLength] {
            suffixLength += 1
        }

        let prefix = String(oldChars[0..<prefixLength])
        let oldMiddle = String(oldChars[prefixLength..<(oldChars.count - suffixLength)])
        let newMiddle = String(newChars[prefixLength..<(newChars.count - suffixLength)])
        let suffix = suffixLength > 0 ? String(oldChars[(oldChars.count - suffixLength)...]) : ""

        return Result(commonPrefix: prefix,
                      oldMiddle: oldMiddle,
                      newMiddle: newMiddle,
                      commonSuffix: suffix)
    }

    /// 在「新名称」上标出变化段：变化部分用强调色 + semibold，其余保持原样。
    /// - Parameters:
    ///   - baseFont: 常规字体（表格行字体）。
    ///   - baseColor: 常规颜色。
    ///   - emphasisColor: 变化段颜色（调用方传强调色或冲突红）。
    public static func highlighted(newName: String,
                                  oldName: String,
                                  baseFont: NSFont,
                                  baseColor: NSColor,
                                  emphasisColor: NSColor) -> NSAttributedString {
        let diff = compute(old: oldName, new: newName)
        let result = NSMutableAttributedString(
            string: diff.commonPrefix,
            attributes: [.font: baseFont, .foregroundColor: baseColor])
        let emphasizedFont = NSFont(descriptor: baseFont.fontDescriptor,
                                    size: baseFont.pointSize) ?? baseFont
        result.append(NSAttributedString(
            string: diff.newMiddle,
            attributes: [.font: emphasizedFont, .foregroundColor: emphasisColor]))
        result.append(NSAttributedString(
            string: diff.commonSuffix,
            attributes: [.font: baseFont, .foregroundColor: baseColor]))
        return result
    }
}