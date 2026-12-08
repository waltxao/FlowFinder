import AppKit

/// T01（Plan 07）· 右键「打开方式 ▸」的纯逻辑与发现层。
///
/// 为什么把排序/去重抽成不依赖真机的纯函数：`NSWorkspace.shared.urlsForApplications(toOpen:)`
/// 的返回顺序在不同 macOS 版本、不同 LaunchServices 数据库状态下并不稳定，
/// 单测若直接读真机列表就会变成「我这台机器上恰好绿」。
/// 纯函数 `sortAndDeduplicate` 把「默认应用置顶 + 其余按本地化标准排序 + 按 standardized 路径去重」
/// 这三条口径钉死，真机发现只负责取原始 URL。
struct FFOpenWithApp: Equatable {
    /// 应用包 URL（`file:///Applications/….app`）。
    let url: URL
    /// 显示名（去掉 `.app` 后缀）。
    let displayName: String
    /// 是否为该文件类型的默认应用（菜单里置顶并标注「（默认）」）。
    let isDefault: Bool
}

enum FFOpenWithHelper {

    /// 纯排序 / 去重：默认应用置顶，其余按 `localizedStandardCompare` 升序。
    ///
    /// 去重键取 `standardizedFileURL.path`：`urlsForApplications` 会用不同的符号链接
    /// （如 `/System/Applications` 与 `/Applications` 指向同一 bundle）重复返回同一个应用，
    /// 按 path 比较会留下两行同名项；`standardizedFileURL` 会把 `./`、`../` 与冗余斜杠收敛掉。
    /// - Parameters:
    ///   - defaultURL: 默认应用（可为 nil：某些文件类型没有登记默认打开方式）。
    ///   - candidateURLs: 全部候选应用（顺序任意、可能重复、可能含 defaultURL）。
    ///   - nameProvider: 由 URL 取显示名（注入以便单测不碰文件系统）。
    static func sortAndDeduplicate(defaultURL: URL?,
                                   candidateURLs: [URL],
                                   nameProvider: (URL) -> String) -> [FFOpenWithApp] {
        var seen = Set<String>()
        var others: [FFOpenWithApp] = []
        var defaultApp: FFOpenWithApp?
        let defaultKey = defaultURL?.standardizedFileURL.path

        // 默认应用先占位：即使它没出现在 candidates 里也要出现在菜单首行。
        if let defaultURL {
            let key = defaultURL.standardizedFileURL.path
            seen.insert(key)
            defaultApp = FFOpenWithApp(url: defaultURL,
                                       displayName: nameProvider(defaultURL),
                                       isDefault: true)
        }

        for url in candidateURLs {
            let key = url.standardizedFileURL.path
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            // 与默认应用同 path 的候选已经被上面吃掉；这里再兜一次（defaultURL 大小写不同等）。
            if defaultKey == key { continue }
            others.append(FFOpenWithApp(url: url,
                                        displayName: nameProvider(url),
                                        isDefault: false))
        }

        others.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if let defaultApp { return [defaultApp] + others }
        return others
    }

    /// 真机发现：默认应用 + 全部候选应用，交给 `sortAndDeduplicate` 收敛。
    ///
    /// 显示名取 `FileManager.default.displayName(atPath:)` 再去掉 `.app` 后缀 ——
    /// `url.lastPathComponent` 在少数本地化 bundle（如「照片.app」）上会给出英文名。
    static func candidateApps(for fileURL: URL) -> [FFOpenWithApp] {
        let workspace = NSWorkspace.shared
        let defaultURL = workspace.urlForApplication(toOpen: fileURL)
        let candidates = workspace.urlsForApplications(toOpen: fileURL)
        return sortAndDeduplicate(defaultURL: defaultURL, candidateURLs: candidates) { url in
            displayName(for: url)
        }
    }

    /// 应用显示名：去掉 `.app` 后缀；取不到时退回 `lastPathComponent`。
    static func displayName(for appURL: URL) -> String {
        let name = FileManager.default.displayName(atPath: appURL.path)
        let trimmed = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        if !trimmed.isEmpty { return trimmed }
        let fallback = appURL.deletingPathExtension().lastPathComponent
        return fallback.isEmpty ? appURL.lastPathComponent : fallback
    }

    /// 子菜单里没有可用应用时的占位文案（禁用项）。
    static let noApplicationTitle = "无可用应用程序"
    /// 子菜单末尾的自定义选择项。
    static let otherApplicationTitle = "其他…"
    /// 默认应用项的标题后缀（`Safari（默认）`）。
    static let defaultSuffix = "（默认）"

    /// 菜单标题：默认应用加后缀，其余原样。
    static func menuTitle(for app: FFOpenWithApp) -> String {
        app.isDefault ? app.displayName + defaultSuffix : app.displayName
    }

    /// 按菜单缩放后的 16×16 应用图标（NSWorkspace 返回的是多分辨率图像，直接塞进
    /// `NSMenuItem.image` 会按原始尺寸绘制，菜单行被撑到 64pt 高）。
    static func menuIcon(for appURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}