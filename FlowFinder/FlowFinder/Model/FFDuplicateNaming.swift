import Foundation

/// T02（Plan 07）· 制作副本 / 制作替身共用的**防重名命名**纯函数。
///
/// 为什么必须是纯函数：旧 `duplicateSelected()` 把「名字 + 副本」硬拼在一起，
/// 连按两次 ⌘D 第二次必然撞名报错（Finder 的行为是 `副本` → `副本 2` → `副本 3`）。
/// 命名规则一旦落到字符串拼接里就无法单测；抽成 `(原名, 是否目录, 已存在名字集合)` 的
/// 纯函数后，递增、隐藏文件、`.app` 包这三类边界都能毫秒级钉死。
enum FFDuplicateNaming {

    /// 副本名后缀（Finder 简体中文口径）。
    static let copySuffix = "副本"
    /// 替身名后缀（软链接口径，与 Finder「制作替身」一致）。
    static let aliasSuffix = "替身"

    /// R07（2026-12-04，Plan 07 真机取证）· 新建空白文件的取名口径。
    ///
    /// `nextAvailableName` 的语义是「造副本」，恒加「副本」后缀。新建空白文件直接套它，
    /// 第一个文件就被叫成「未命名 副本.txt」——那是 bug 不是口径。这里把「无冲突时用原名、
    /// 有冲突才递增」抽成纯函数，让真机回归可断言。
    static func availableNewFileName(seed: String, existingNames: Set<String>) -> String {
        existingNames.contains(seed)
            ? nextAvailableName(for: seed, isDirectory: false, existingNames: existingNames)
            : seed
    }

    /// 在 `existingNames` 之外找一个不冲突的新名字。
    ///
    /// 规则（与 Finder 逐条对齐）：
    /// - 目录一律无扩展名：`MyFolder` → `MyFolder 副本` → `MyFolder 副本 2`；
    /// - 文件保留扩展名：`foo.txt` → `foo 副本.txt` → `foo 副本 2.txt`；
    /// - 隐藏文件（`.gitignore`）整体当 stem，不把 `.gitignore` 误拆成 stem="" + ext="gitignore"；
    /// - 上限 1…9999，超过就退回带时间戳的兜底名（绝不返回已存在名字，也绝不返回空串）。
    /// - Parameters:
    ///   - originalName: 原文件名（含扩展名）。
    ///   - isDirectory: 原项是否目录（目录不参与扩展名拆分）。
    ///   - existingNames: 目标目录里已有的名字集合（调用方每生成一个就 insert 回这个集合）。
    ///   - suffix: 后缀词（默认「副本」，替身传「替身」）。
    static func nextAvailableName(for originalName: String,
                                  isDirectory: Bool,
                                  existingNames: Set<String>,
                                  suffix: String = copySuffix) -> String {
        let (stem, ext) = splitName(originalName, isDirectory: isDirectory)
        for index in 1...9999 {
            let candidate = index == 1
                ? (ext.isEmpty ? "\(stem) \(suffix)" : "\(stem) \(suffix).\(ext)")
                : (ext.isEmpty ? "\(stem) \(suffix) \(index)" : "\(stem) \(suffix) \(index).\(ext)")
            if !existingNames.contains(candidate) { return candidate }
        }
        // 兜底：9999 个副本都撞名说明这目录已经病态，退到时间戳而不是返回一个重复名。
        let stamp = Int(Date().timeIntervalSince1970)
        return ext.isEmpty ? "\(stem) \(suffix) \(stamp)" : "\(stem) \(suffix) \(stamp).\(ext)"
    }

    /// 拆分 stem 与扩展名。
    ///
    /// 三条边界：① 目录不拆；② 隐藏文件（以 `.` 开头且没有第二个 `.`）整体当 stem；
    /// ③ 常规文件用 `deletingPathExtension` / `pathExtension`，与 Finder 完全一致。
    static func splitName(_ name: String, isDirectory: Bool) -> (stem: String, ext: String) {
        guard !isDirectory else { return (name, "") }
        let ns = name as NSString
        let ext = ns.pathExtension
        if ext.isEmpty { return (name, "") }
        let stem = ns.deletingPathExtension
        // `.gitignore` 会被 Foundation 拆成 stem="" + ext="gitignore"；那不是扩展名而是隐藏文件名。
        if stem.isEmpty { return (name, "") }
        return (stem, ext)
    }

    /// T04 共用：`foo.zip` 冲突时递增为 `foo 2.zip`（压缩包不带「副本」字样）。
    static func nextAvailableZipName(base: String, existingNames: Set<String>) -> String {
        for index in 1...9999 {
            let candidate = index == 1 ? "\(base).zip" : "\(base) \(index).zip"
            if !existingNames.contains(candidate) { return candidate }
        }
        return "\(base) \(Int(Date().timeIntervalSince1970)).zip"
    }
}