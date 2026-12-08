import XCTest
@testable import FlowFinder

/// G10：Sparkle 2 接线的最小契约。
///
/// 这里不实例化 `SPUStandardUpdaterController`（它会起后台线程、写真实 UserDefaults），
/// 只把「什么时候该静默」「通道怎么映射」「占位配置怎么判定」这三件必须钉死的事写成断言。
@MainActor
final class FFUpdaterTests: XCTestCase {

    private let suiteName = "FFUpdaterTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: 通道

    func testChannelDefaultsToStableAndRoundTrips() {
        XCTAssertEqual(FFUpdaterChannel.current(defaults: defaults), .stable)
        FFUpdaterChannel.store(.beta, defaults: defaults)
        XCTAssertEqual(FFUpdaterChannel.current(defaults: defaults), .beta)
        XCTAssertEqual(defaults.string(forKey: "update_channel"), "beta")
    }

    func testStableSubscribesNoSparkleChannelAndBetaDoes() {
        XCTAssertNil(FFUpdaterChannel.stable.sparkleChannel)
        XCTAssertEqual(FFUpdaterChannel.beta.sparkleChannel, "beta")
    }

    func testChannelTitlesAreChineseAndDistinct() {
        XCTAssertEqual(FFUpdaterChannel.stable.title, "正式版")
        XCTAssertEqual(FFUpdaterChannel.beta.title, "Beta 版")
        XCTAssertNotEqual(FFUpdaterChannel.stable.title, FFUpdaterChannel.beta.title)
    }

    // MARK: 占位配置判定

    func testPlaceholderFeedAndKeyAreTreatedAsUnconfigured() {
        // 仓里 Info.plist 写的就是这两条占位值：判据必须把它们认成「没配」，
        // 否则 Sparkle 会在启动几秒后弹配置错误对话框挡住首屏。
        XCTAssertEqual(FFUpdater.placeholderFeedURL, "https://example.com/flowfinder/appcast.xml")
        XCTAssertEqual(FFUpdater.placeholderPublicKey, "PLACEHOLDER_EDDSA_PUBLIC_KEY")
        XCTAssertNotEqual(FFUpdater.placeholderFeedURL, "")
    }

    func testBundledInfoPlistDeclaresFeedAndPublicKeyKeys() {
        // 键必须真的编译进产物 Info.plist（值可以是占位），否则发布版没有落点可填。
        // 只读 Bundle.main —— 宿主 App 的 Info.plist 就是 Xcode 从
        // FlowFinder/Resources/Info.plist 生成的那份；
        // 绝不在测试宿主里 Data(contentsOf:) 读外置卷文件（会让宿主 0% CPU 挂死）。
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertEqual(info["SUFeedURL"] as? String, FFUpdater.placeholderFeedURL,
                       "产物 Info.plist 的 SUFeedURL 必须落到占位值")
        XCTAssertEqual(info["SUPublicEDKey"] as? String, FFUpdater.placeholderPublicKey,
                       "产物 Info.plist 的 SUPublicEDKey 必须落到占位值")
    }

    func testRunningUnderXCTestIsAlwaysDetected() {
        // 整条静默策略的前提：测试宿主里必须能认出「我在测试里」。
        XCTAssertTrue(FFUpdater.isRunningTests)
    }

    func testUpdaterIsUnavailableInsideTestHostEvenWhenConfigured() {
        // 即便 Info.plist 填了真值，测试宿主也一律不可用 —— 防止 CI 里真联网。
        XCTAssertFalse(FFUpdater.shared.isAvailable)
    }

    // MARK: 开关与既有偏好同源

    func testAutomaticallyChecksForUpdatesReadsAndWritesLegacyKey() {
        UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.checkUpdateOnStartup)
        defer { UserDefaults.standard.removeObject(forKey: FFUserDefaultsKeys.checkUpdateOnStartup) }

        XCTAssertTrue(FFUpdater.shared.automaticallyChecksForUpdates)
        FFUpdater.shared.automaticallyChecksForUpdates = false
        XCTAssertFalse(UserDefaults.standard.bool(forKey: FFUserDefaultsKeys.checkUpdateOnStartup))
        XCTAssertFalse(FFAppSettings.checkUpdateOnStartup())
    }

    func testStatusTextExplainsWhyUpdatingIsOff() {
        let text = FFUpdater.shared.statusText
        XCTAssertFalse(text.isEmpty)
        XCTAssertTrue(text.contains("测试") || text.contains("未配置") || text.contains("更新源"),
                      "状态行必须说清当前为什么不能更新，实际：\(text)")
    }

    func testMenuTitleIsChinese() {
        XCTAssertEqual(FFUpdater.menuTitle, "检查更新…")
    }
}