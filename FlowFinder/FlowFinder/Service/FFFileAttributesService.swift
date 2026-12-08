import Darwin
import Foundation

/// v0.8.1 Task 4.3 · UNIX 权限与扩展属性（架构 §3.1「新增 UNIX 权限 `chmod` 桥接」）。
///
/// 单独抽一层而不是散在 UI 里，有两个原因：
/// 1. `chmod` 失败原因差异很大（只读卷 / 非所有者 / SIP 保护），
///    必须把 errno 翻译成人话，UI 才知道该说「需要管理员」还是「卷是只读的」；
/// 2. 扩展属性里混着系统自己的（`com.apple.*`），批量「清空」绝不能碰它们，
///    这条边界只能在服务层收口一次。
enum FFFileAttributesService {

    // MARK: - POSIX 权限

    /// 一条权限位（rwxr-xr-x = 0755）。
    struct PosixMode: Equatable {
        let rawValue: UInt16

        init(rawValue: UInt16) {
            self.rawValue = rawValue & 0o777
        }

        /// 从 `mode_t` 取低 9 位（高位是文件类型 S_IFREG 等，不能当权限）。
        init(mode: mode_t) { self.init(rawValue: UInt16(mode & 0o777)) }

        /// `rwxr-xr-x` 形式（3 组各 3 位；无权限位用 `-`）。
        var symbolic: String {
            func bits(_ shift: UInt16) -> String {
                let value = (rawValue >> shift) & 0o7
                let r = (value & 4) != 0 ? "r" : "-"
                let w = (value & 2) != 0 ? "w" : "-"
                let x = (value & 1) != 0 ? "x" : "-"
                return r + w + x
            }
            return bits(6) + bits(3) + bits(0)
        }

        /// `0755` 形式。
        var octal: String { String(format: "%04o", rawValue) }

        /// 「rwxr-xr-x（0755）」——UI 一行说清。
        var display: String { "\(symbolic)（\(octal)）" }
    }

    /// 常见预设（菜单直接用，避免让用户手算八进制）。
    static let presets: [(title: String, mode: PosixMode)] = [
        ("仅自己可读写（0600）", PosixMode(rawValue: 0o600)),
        ("自己可读写，他人可读（0644）", PosixMode(rawValue: 0o644)),
        ("自己可读写执行，他人可读执行（0755）", PosixMode(rawValue: 0o755)),
        ("仅自己可读写执行（0700）", PosixMode(rawValue: 0o700)),
    ]

    /// 读取当前权限（失败返回 nil——不存在 / 无权限 / 卷不可读）。
    static func readMode(atPath path: String) -> PosixMode? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return PosixMode(mode: info.st_mode)
    }

    /// 写入权限位。
    /// - Returns: nil 表示成功；否则是给用户看的原因。
    static func apply(mode: PosixMode, toPath path: String) -> String? {
        guard chmod(path, mode_t(mode.rawValue)) == 0 else {
            return describe(errno: errno)
        }
        return nil
    }

    /// errno → 人话（UI 直接弹这段）。
    static func describe(errno code: Int32) -> String {
        switch code {
        case EACCES: return "没有权限修改（不是文件所有者，或所在目录不允许写入）"
        case EPERM: return "操作被系统拒绝（SIP 保护的文件或需要管理员身份）"
        case EROFS: return "所在卷是只读的"
        case ENOENT: return "文件已不存在"
        default: return "系统错误 \(code)：\(String(cString: strerror(code)))"
        }
    }

    // MARK: - 扩展属性

    /// 扩展属性的一条（名称 + 值长度）；值本身按需再读，列表不做 N 次读盘。
    struct ExtendedAttribute: Equatable {
        let name: String
        let byteCount: Int

        /// 系统自有属性（Finder 标签、隔离标记等）：默认不参与批量清理。
        var isSystemOwned: Bool { name.hasPrefix("com.apple.") }
    }

    /// 列出全部扩展属性名（`listxattr` 两次调用：先量长度再取值）。
    static func listExtendedAttributes(atPath path: String) -> [ExtendedAttribute] {
        let probe = listxattr(path, nil, 0, 0)
        guard probe > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: probe)
        let read = listxattr(path, &buffer, probe, 0)
        guard read > 0 else { return [] }
        // 返回的是连续的 NUL 分隔名字串。
        var names: [String] = []
        var current: [CChar] = []
        for index in 0..<read {
            let ch = buffer[index]
            if ch == 0 {
                if !current.isEmpty {
                    // `String(cString:)` 要求以 NUL 结尾：必须自己补一个，
                    // 否则读越界直接 `Fatal error: input of String.init(cString:) must be null-terminated`。
                    names.append(String(cString: current + [0]))
                    current.removeAll()
                }
            } else {
                current.append(ch)
            }
        }
        return names.map { name in
            let size = getxattr(path, name, nil, 0, 0, 0)
            return ExtendedAttribute(name: name, byteCount: max(0, size))
        }
    }

    /// 移除一条扩展属性（**拒绝系统自有属性**，避免把 Finder 标签或隔离标记误删）。
    static func removeExtendedAttribute(_ name: String, atPath path: String) -> String? {
        if name.hasPrefix("com.apple.") {
            return "系统属性 \(name) 不允许移除"
        }
        guard removexattr(path, name, 0) == 0 else {
            return describe(errno: errno)
        }
        return nil
    }

    /// 摘要文案：「3 项（其中 2 项为系统属性）」，无属性返回 nil（UI 直接隐藏该行）。
    static func extendedAttributeSummary(atPath path: String) -> String? {
        let list = listExtendedAttributes(atPath: path)
        guard !list.isEmpty else { return nil }
        let systemOwned = list.filter { $0.isSystemOwned }.count
        if systemOwned == 0 { return "\(list.count) 项" }
        return "\(list.count) 项（其中 \(systemOwned) 项为系统属性）"
    }
}