import AppKit

/// T10（Plan 07）· 替身（软链接）/ macOS Alias 的判定、解析与创建。
///
/// 为什么把「判定 / 解析 / 创建」三件事放在同一个 pure-ish enum 里：
/// 它们共用同一套「路径归一化 + 存在性校验」口径，拆开写必然出现
/// 「判定认为是软链接、解析时却按 Alias 走」这类分叉。
/// 新建软链接走 `createSymbolicLink`（绝对目标），与 Finder「制作替身」的可见行为一致：
/// 双击跳到原文件、原文件移动后链接失效（Finder 的 Alias 会自动重定位，那是 Alias 的差异，
/// 这里刻意选软链接：可预测、可单测、不会在跨卷时静默变成别的东西）。
enum FFAliasHelper {

    /// 该路径是否是软链接或 macOS Alias 文件。
    ///
    /// 判据取 `URLResourceValues` 的 `isSymbolicLink` / `isAliasFile`：
    /// 前者对普通符号链接为真，后者对 Finder 造出来的 Alias（含书签数据）为真。
    /// 两条都读不到（路径不存在 / 无权限）时返回 false —— 调用方据此隐藏「显示原身」。
    static func isAliasOrSymlink(at path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isAliasFileKey]) else {
            return false
        }
        return (values.isSymbolicLink ?? false) || (values.isAliasFile ?? false)
    }

    /// 解析出原身 URL（原身不存在 / 断裂时返回 nil）。
    ///
    /// 软链接优先：`destinationOfSymbolicLink` 给出的是**链接里存的目标字符串**，
    /// 相对目标必须基于链接所在目录解析（`../x` 与 `x` 的差别就在这里）。
    /// Alias 走 `URL(resolvingAliasFileAt:options:)`，`.withoutUI` 保证不弹「找不到原身」对话框。
    static func resolveOriginalURL(at url: URL) -> URL? {
        // 软链接分支
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            let resolved: URL
            if target.hasPrefix("/") {
                resolved = URL(fileURLWithPath: target)
            } else {
                resolved = url.deletingLastPathComponent().appendingPathComponent(target)
            }
            let standardized = resolved.standardizedFileURL
            return FileManager.default.fileExists(atPath: standardized.path) ? standardized : nil
        }
        // macOS Alias 分支（含 bookmark 数据）
        if let resolved = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) {
            return FileManager.default.fileExists(atPath: resolved.path) ? resolved : nil
        }
        return nil
    }

    /// 在 `dir` 里为 `sourcePath` 建一个软链接，返回新链接的绝对路径。
    ///
    /// 命名复用 `FFDuplicateNaming`（`name 替身` / `name 替身 2`），与「制作副本」同一套递增规则。
    /// 目标写**绝对路径**：相对目标在用户移动链接后会静默失效，那是比「链接坏了」更难查的问题。
    @discardableResult
    static func makeSymlink(for sourcePath: String, inDirectory dir: String) throws -> String {
        let name = (sourcePath as NSString).lastPathComponent
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
        let isDirectory = (try? URL(fileURLWithPath: sourcePath).resourceValues(
            forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let linkName = FFDuplicateNaming.nextAvailableName(for: name,
                                                           isDirectory: isDirectory,
                                                           existingNames: existing,
                                                           suffix: FFDuplicateNaming.aliasSuffix)
        let linkPath = (dir as NSString).appendingPathComponent(linkName)
        try FileManager.default.createSymbolicLink(atPath: linkPath,
                                                   withDestinationPath: sourcePath)
        return linkPath
    }

    /// 侧栏「废纸篓」的固定路径（`~/.Trash`）。
    static var trashPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
    }

    /// 当前路径是否就是废纸篓（侧栏该行据此打高亮 / 决定是否显示「清倒」）。
    static func isTrash(_ path: String) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path == trashPath
    }
}