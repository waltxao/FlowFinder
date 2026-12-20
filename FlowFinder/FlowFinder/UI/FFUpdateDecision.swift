import Foundation

/// 批次 1 B1-04：更新判定（纯函数，不发网络请求）。
enum FFUpdateVerdict: Equatable {
    case upToDate
    case updateAvailable(remoteVersion: String)
    case unknown
}

enum FFUpdateDecision {

    private static let stampRegex = try! NSRegularExpression(
        pattern: #"(?<!\d)(\d+\.\d+\.\d+)-(\d{8,})(?!\d)"#)
    private static let semverRegex = try! NSRegularExpression(
        pattern: #"(?<![\d.])(\d+)\.(\d+)\.(\d+)(?![\d.])"#)

    /// 优先比较完整版本戳（`0.8.0-26102301`），缺失时回退营销版本（`0.8.1`）。
    static func evaluate(localMarketing: String,
                         localBuild: String,
                         releaseText: String,
                         releaseTag: String) -> FFUpdateVerdict {
        let title = String(releaseText.prefix { !$0.isNewline })
        let tag = releaseTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = tag.isEmpty ? title : tag
        guard version.range(of: #"^(?:FlowFinder\s+)?[vV]?\d+\.\d+\.\d+"#, options: .regularExpression) != nil else { return .unknown }
        let remote = semver(version)
        let local = semver(localMarketing)
        if isNewer(local, than: remote) { return .upToDate }
        let base = "\(remote.major).\(remote.minor).\(remote.patch)"
        let stamp = [tag, title].compactMap { value -> Stamp? in
            guard let first = stamps(in: value).first, first.display.hasPrefix(base + "-"),
                  ["", "v", "V", "FlowFinder ", "FlowFinder v"].contains(String(value.prefix(while: { !$0.isNumber })))
            else { return nil }
            return first
        }.first
        if isNewer(remote, than: local) || (stamp?.build ?? 0) > (Int(localBuild) ?? 0) {
            return .updateAvailable(remoteVersion: stamp?.display ?? base)
        }
        return .upToDate
    }

    // MARK: - 解析

    private struct Stamp { let display: String; let build: Int }

    private static func stamps(in text: String) -> [Stamp] {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return stampRegex.matches(in: text, range: range).compactMap { match in
            guard let full = Range(match.range, in: text),
                  let buildRange = Range(match.range(at: 2), in: text),
                  let build = Int(text[buildRange]) else { return nil }
            return Stamp(display: String(text[full]), build: build)
        }
    }

    private struct Semver { let major: Int; let minor: Int; let patch: Int }

    private static func semver(_ text: String) -> Semver {
        for match in semverRegex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) {
            guard let a = Range(match.range(at: 1), in: text),
                  let b = Range(match.range(at: 2), in: text),
                  let c = Range(match.range(at: 3), in: text),
                  let major = Int(text[a]), let minor = Int(text[b]), let patch = Int(text[c]) else { continue }
            return Semver(major: major, minor: minor, patch: patch)
        }
        return Semver(major: 0, minor: 0, patch: 0)
    }

    private static func highestSemver(in text: String) -> Semver? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let all = semverRegex.matches(in: text, range: range).compactMap { match -> Semver? in
            guard let a = Range(match.range(at: 1), in: text),
                  let b = Range(match.range(at: 2), in: text),
                  let c = Range(match.range(at: 3), in: text),
                  let major = Int(text[a]), let minor = Int(text[b]), let patch = Int(text[c]) else { return nil }
            return Semver(major: major, minor: minor, patch: patch)
        }
        return all.max { lhs, rhs in
            (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
    }

    private static func isNewer(_ remote: Semver, than local: Semver) -> Bool {
        (remote.major, remote.minor, remote.patch) > (local.major, local.minor, local.patch)
    }
}
