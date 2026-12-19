import Foundation
import AppKit
import Defaults
#if canImport(Sparkle)
import Sparkle
#endif

// MARK: - 更新通道

/// 更新通道。`stable` 只收正式版；`beta` 额外订阅 Sparkle channel 标记为 beta 的构建。
/// 取值写进 `update_channel`，设置卡与 App 菜单读同一份。
enum FFUpdaterChannel: String, CaseIterable {
    case stable
    case beta

    static let storageKey = "update_channel"

    var title: String {
        switch self {
        case .stable: return "正式版"
        case .beta: return "Beta 版"
        }
    }

    /// Sparkle 的 channel 名（appcast item 上的 `<sparkle:channel>`）。正式版不订阅任何 channel。
    var sparkleChannel: String? {
        switch self {
        case .stable: return nil
        case .beta: return "beta"
        }
    }

    static func current(defaults: UserDefaults = .standard) -> FFUpdaterChannel {
        guard let raw = defaults.string(forKey: storageKey), let value = FFUpdaterChannel(rawValue: raw) else {
            return .stable
        }
        return value
    }

    static func store(_ channel: FFUpdaterChannel, defaults: UserDefaults = .standard) {
        defaults.set(channel.rawValue, forKey: storageKey)
    }
}

// MARK: - FFUpdater

/// Sparkle 2 商用自动更新的唯一入口。
///
/// 三条硬约束（缺一条都会在测试或冷启动时炸）：
/// 1. **测试宿主永不实例化 Sparkle**——`SPUStandardUpdaterController` 会起后台线程读
///    bundle 证据、写 UserDefaults，在 XCTest 里既拖慢又会污染真实偏好；
/// 2. **Info.plist 没配好 `SUFeedURL` / `SUPublicEDKey` 就整体静默**——占位值直接判定不可用，
///    否则 Sparkle 会在启动几秒后弹「配置错误」对话框，把首屏挡住；
/// 3. **首次检查只在 `applicationDidFinishLaunching` 之后延时触发**，绝不在冷启动路径上同步做网络请求。
@MainActor
final class FFUpdater: NSObject {

    static let shared = FFUpdater()

    /// 菜单项 / 按钮文案用的显示名。
    static let menuTitle = "检查更新…"

    /// 目前没有真实 appcast 与 EdDSA 公钥，占位值一律视为「未配置」。
    static let placeholderFeedURL = "https://example.com/flowfinder/appcast.xml"
    static let placeholderPublicKey = "PLACEHOLDER_EDDSA_PUBLIC_KEY"

    private override init() { super.init() }

    // MARK: 可用性

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
            || ProcessInfo.processInfo.environment["FF_TESTING"] == "1"
            || NSClassFromString("XCTestCase") != nil
    }

    /// 读 Info.plist 判定 Sparkle 是否真的可用（编译期有库 + 运行期有真配置）。
    static func isConfigured(bundle: Bundle = .main) -> Bool {
        let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !feed.isEmpty, !key.isEmpty else { return false }
        guard feed != placeholderFeedURL, key != placeholderPublicKey else { return false }
        guard let url = URL(string: feed), url.scheme == "https" else { return false }
        return true
    }

    var isAvailable: Bool {
        guard !Self.isRunningTests else { return false }
        guard Self.isConfigured() else { return false }
        #if canImport(Sparkle)
        return true
        #else
        return false
        #endif
    }

    /// 状态行文案（设置卡「关于与更新」直接用）。
    var statusText: String {
        if Self.isRunningTests { return "测试环境已停用自动更新" }
        // S06（2026-12-04，Plan 06）：用户可见文案里绝不出现 Info.plist 的键名。
        // 旧值「未配置更新源（SUFeedURL / SUPublicEDKey 为占位值）」把两个开发字段
        // 直接摊在设置卡「关于」页上，用户读到的是内部实现而不是状态。
        // 改为纯中文状态描述；判定逻辑（isConfigured）与占位值常量一字未动。
        // QA-P0 · P23：未配置 Sparkle 时，手动检查实际走 GitHub Releases API；
        // 状态行与 checkForUpdates() 的真实行为一致。
        if !Self.isConfigured() { return "GitHub · \(channel.title)（不含 Alpha，Beta 也接收正式版）" }
        #if canImport(Sparkle)
        return "更新源已就绪 · \(channel.title)"
        #else
        return "当前构建未包含 Sparkle"
        #endif
    }

    var channel: FFUpdaterChannel {
        get { FFUpdaterChannel.current() }
        set {
            FFUpdaterChannel.store(newValue)
            #if canImport(Sparkle)
            // channel 变化必须让 Sparkle 重新判定可用更新，否则要等下一轮周期。
            updater?.resetUpdateCycleAfterShortDelay()
            #endif
            NotificationCenter.default.post(name: .updateChannelChanged, object: nil)
        }
    }

    var automaticallyChecksForUpdates: Bool {
        get { FFAppSettings.checkUpdateOnStartup() }
        set {
            Defaults[.checkUpdateOnStartup] = newValue
            #if canImport(Sparkle)
            updater?.automaticallyChecksForUpdates = newValue
            #endif
        }
    }

    // MARK: 生命周期

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?

    private var updater: SPUUpdater? { controller?.updater }
    #endif

    /// 启动后调用一次；不可用时什么都不做（不创建 updater、不联网、不弹窗）。
    func startIfAvailable() {
        guard isAvailable else { return }
        #if canImport(Sparkle)
        guard controller == nil else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil)
        self.controller = controller
        controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        controller.startUpdater()
        #endif
    }

    /// 用户主动点「检查更新…」。
    ///
    /// Sparkle 未配置时退回既有的 GitHub Releases 检查（那条路今天可用），
    /// 而不是弹一个「更新源没配」的死胡同 —— 对用户来说功能必须还能用。
    func checkForUpdates(presentingFrom window: NSWindow? = nil) {
        guard isAvailable else {
            guard !Self.isRunningTests else { return }
            FFUpdateChecker.shared.checkManually()
            return
        }
        #if canImport(Sparkle)
        startIfAvailable()
        updater?.checkForUpdates()
        #endif
    }
}

#if canImport(Sparkle)
extension FFUpdater: SPUUpdaterDelegate {

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
    }

    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let channel = FFUpdaterChannel.current()
        guard let name = channel.sparkleChannel else { return [] }
        return [name]
    }
}
#endif

// MARK: - 通知

extension Notification.Name {
    /// 更新通道切换（设置卡与菜单同步显示态）。
    static let updateChannelChanged = Notification.Name("FFUpdateChannelChanged")
}
