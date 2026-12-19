import AppKit

/// 批次 1 B1-04：GitHub Releases 检查更新（只提示，不下载）。
final class FFUpdateChecker {

    static let shared = FFUpdateChecker()

    static let releasesURL = URL(string: "https://github.com/waltxao/FlowFinder/releases")!
    private static let apiURL = URL(string: "https://api.github.com/repos/waltxao/FlowFinder/releases?per_page=100")!
    private static let lastCheckKey = "last_update_check_at"
    private static let interval: TimeInterval = 24 * 60 * 60

    private var isChecking = false

    private init() {}

    /// 启动时调用：受开关与 24h 节流约束，失败静默。
    func checkOnLaunchIfNeeded() {
        guard FFAppSettings.checkUpdateOnStartup() else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey + FFUpdaterChannel.current().rawValue)
        guard Date().timeIntervalSince1970 - last >= Self.interval else { return }
        fetch(userInitiated: false)
    }

    /// 关于页手动检查：不受开关与节流限制。
    func checkManually() {
        fetch(userInitiated: true)
    }

    // MARK: - Private

    static func release(_ rows: [[String: Any]], channel: FFUpdaterChannel) -> [String: Any]? {
        rows.first { item in
            guard item["draft"] as? Bool == false, let pre = item["prerelease"] as? Bool,
                  let tag = item["tag_name"] as? String else { return false }
            let lower = tag.lowercased()
            if lower.contains("alpha") { return false }
            return pre || lower.contains("beta") || lower.contains("-rc") ? channel == .beta : true
        }
    }

    private func fetch(userInitiated: Bool) {
        let channel = FFUpdaterChannel.current()
        if userInitiated {
            FFGlassToast.show(kind: .info, title: "正在检查更新", message: channel.title, scope: .window)
        }
        guard !isChecking else { return }
        isChecking = true

        var request = URLRequest(url: Self.apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("FlowFinder", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            DispatchQueue.main.async {
                self.isChecking = false
                guard channel == FFUpdaterChannel.current() else {
                    self.fetch(userInitiated: userInitiated)
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard error == nil, code == 200, let data,
                      let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    if userInitiated {
                        self.presentFailure(error != nil ? "无法连接 GitHub，请检查网络。" :
                            (code == 403 || code == 429 ? "GitHub 请求受限，请稍后重试。" : "GitHub 返回无效响应（HTTP \(code)）。"))
                    }
                    return
                }
                guard let json = Self.release(rows, channel: channel) else {
                    if userInitiated {
                        if rows.contains(where: { $0["tag_name"] == nil || $0["prerelease"] == nil }) {
                            self.presentFailure("发布信息格式不正确。")
                        } else {
                            FFGlassDialogHost.presentConfirm(title: "暂无对应版本",
                                message: "最近发布中没有符合\(channel.title)通道的版本。正式版与 Beta 通道均不包含 Alpha。",
                                confirmTitle: "查看发布页") { if $0 { NSWorkspace.shared.open(Self.releasesURL) } }
                        }
                    }
                    return
                }
                let tag = json["tag_name"] as? String ?? ""
                let name = json["name"] as? String ?? ""
                let body = json["body"] as? String ?? ""
                let html = (json["html_url"] as? String).flatMap(URL.init(string:))

                let verdict = FFUpdateDecision.evaluate(
                    localMarketing: FFBuildInfo.marketingVersion,
                    localBuild: FFBuildInfo.buildNumber,
                    releaseText: name + "\n" + body,
                    releaseTag: tag)

                if verdict != .unknown {
                    UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey + channel.rawValue)
                }
                switch verdict {
                case .updateAvailable(let remote):
                    self.presentUpdate(remote: remote, url: html ?? Self.releasesURL)
                case .upToDate:
                    if userInitiated { self.presentUpToDate() }
                case .unknown:
                    if userInitiated { self.presentFailure("无法识别发布版本号。") }
                }
                _ = error
            }
        }.resume()
    }

    private func presentUpdate(remote: String, url: URL) {
        // Wave 4A · W4A-3.2：窗口级 L1（这是一次**需要决策**的提示：现在下载还是稍后）。
        var model = FFGlassDialogModel(
            title: "发现新版本 \(remote)",
            message: "当前版本 \(FFBuildInfo.displayVersion)。前往 GitHub Releases 下载。",
            iconSymbol: "arrow.down.circle.fill")
        model.buttons = [
            .primary("前往下载") { },
            .cancel("稍后") { },
        ]
        FFGlassDialogHost.present(model, scope: .window) { index in
            if index == 0 { NSWorkspace.shared.open(url) }
        }
    }

    private func presentUpToDate() {
        // Wave 4A · W4A-2.2：纯提示（只有「好」一个按钮）不该打断用户 ——
        // 「检查更新 → 已经是最新」是后台动作的完成回执，弹模态等于强迫用户点一下。
        FFGlassToast.show(kind: .success,
                                        title: "已是最新版本",
                                        message: "当前版本 \(FFBuildInfo.displayVersion)。",
                                        scope: .window)
    }

    private func presentFailure(_ message: String) {
        FFGlassToast.show(kind: .error,
                                        title: "检查更新失败",
                          message: message,
                                        scope: .window)
    }

}
