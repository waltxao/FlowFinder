import XCTest
@testable import FlowFinder

/// Task 6.1 · Plugin SDK 四大槽位与沙盒。
///
/// 被测的四条铁律：
/// 1. 清单任一项不合法就整份拒收（不做部分加载）；
/// 2. entry 只能是插件目录内的纯文件名；
/// 3. network.* 目前只允许 network.none；
/// 4. 执行前必须过沙盒判定（含符号链接逃逸）。
final class FFPluginSDKV081Tests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff61-plugins-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        try super.tearDownWithError()
    }

    // MARK: - 工具

    /// 在 root 下造一个插件目录，写入 plugin.json 与入口文件。
    @discardableResult
    private func makePlugin(directory name: String,
                            manifest: [String: Any],
                            entryFile: String? = "plugin.wasm",
                            entryContent: Data = Data("wasm".utf8)) throws -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        try json.write(to: dir.appendingPathComponent("plugin.json"))
        if let entryFile {
            try entryContent.write(to: dir.appendingPathComponent(entryFile))
        }
        return dir
    }

    private func validManifest(id: String = "com.example.p.png",
                               slots: [String] = ["DockActionProvider"]) -> [String: Any] {
        [
            "id": id,
            "name": "PNG 压缩",
            "version": "1.0.0",
            "runtime": "wasm",
            "entry": "plugin.wasm",
            "slots": slots,
            "triggers": ["uti": ["public.png"], "minSelection": 1],
            "permissions": ["fs.read.selected"],
        ]
    }

    // MARK: - 1. 清单校验

    func testValidManifestPassesAndResolvesSlotsAndPermissions() throws {
        let dir = try makePlugin(directory: "png",
                                 manifest: validManifest(slots: ["DockActionProvider", "DockInspectorWidget"]))
        let plugin = try FFPluginValidator.load(directory: dir)
        XCTAssertEqual(plugin.slots, [.dockActionProvider, .dockInspectorWidget])
        XCTAssertEqual(plugin.permissions, [.readSelected])
        XCTAssertFalse(plugin.hasWritePermission)
        XCTAssertFalse(plugin.allowsNetwork, "插件永远不允许直连网络")
        XCTAssertEqual(plugin.entryURL.lastPathComponent, "plugin.wasm")
        XCTAssertEqual(plugin.displaySlots, "底坞动作 · 详情检查器")
    }

    func testInvalidIDIsRejected() {
        XCTAssertFalse(FFPluginValidator.isValidID("noDot"))
        XCTAssertFalse(FFPluginValidator.isValidID("Com.Example"))
        XCTAssertFalse(FFPluginValidator.isValidID("com..example"))
        XCTAssertFalse(FFPluginValidator.isValidID("com.exa mple"))
        XCTAssertTrue(FFPluginValidator.isValidID("com.example.plugin-1"))
        // 三段以上、带短横线与数字都合法。
        XCTAssertTrue(FFPluginValidator.isValidID("com.example.plugin.png-optimizer2"))
    }

    func testVersionMustBeThreeNumericSegments() {
        XCTAssertTrue(FFPluginValidator.isValidVersion("1.0.0"))
        XCTAssertFalse(FFPluginValidator.isValidVersion("1.0"))
        XCTAssertFalse(FFPluginValidator.isValidVersion("1.0.0-beta"))
        XCTAssertFalse(FFPluginValidator.isValidVersion("v1.0.0"))
    }

    func testEntryRejectsAbsoluteTraversalAndSubdirectory() throws {
        let dir = root!
        func expectError(_ entry: String, _ expected: FFPluginManifestError) {
            var manifest = FFPluginManifest(id: "com.example.p", name: "x", entry: entry,
                                            slots: ["DockActionProvider"])
            manifest.entry = entry
            XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: dir)) { error in
                XCTAssertEqual(error as? FFPluginManifestError, expected)
            }
        }
        expectError("/usr/local/bin/evil", .absoluteEntry("/usr/local/bin/evil"))
        expectError("../evil.wasm", .entryTraversal("../evil.wasm"))
        expectError("bin/evil.wasm", .entryNotFileName("bin/evil.wasm"))
    }

    func testEmptySlotsRejected() {
        let manifest = FFPluginManifest(id: "com.example.p", name: "x",
                                        entry: "a.wasm", slots: [])
        XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: root)) { error in
            XCTAssertEqual(error as? FFPluginManifestError, .emptySlots)
        }
    }

    func testUnknownSlotRejected() {
        let manifest = FFPluginManifest(id: "com.example.p", name: "x",
                                        entry: "a.wasm", slots: ["DockActionProvider", "FlyingWidget"])
        XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: root)) { error in
            guard case .unknownSlot(let raw)? = error as? FFPluginManifestError else {
                return XCTFail("应为 unknownSlot，得到 \(error)")
            }
            XCTAssertEqual(raw, "FlyingWidget")
        }
    }

    func testNetworkPermissionBeyondNoneIsRejected() {
        let manifest = FFPluginManifest(id: "com.example.p", name: "x",
                                        entry: "a.wasm", slots: ["DockActionProvider"],
                                        permissions: ["fs.read.selected", "network.any"])
        XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: root)) { error in
            guard case .networkNotImplemented(let raw)? = error as? FFPluginManifestError else {
                return XCTFail("应为 networkNotImplemented")
            }
            XCTAssertEqual(raw, "network.any")
            XCTAssertTrue((error as? FFPluginManifestError)?.localizedMessage.contains("联网一律拒绝") ?? false)
        }
        // network.none 本身是允许的。
        let ok = FFPluginManifest(id: "com.example.p", name: "x", entry: "a.wasm",
                                  slots: ["DockActionProvider"], permissions: ["network.none"])
        XCTAssertNoThrow(try FFPluginValidator.validate(ok, directory: root))
    }

    func testUnknownPermissionRejected() {
        let manifest = FFPluginManifest(id: "com.example.p", name: "x", entry: "a.wasm",
                                        slots: ["DockActionProvider"],
                                        permissions: ["fs.nuke.everything"])
        XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: root)) { error in
            guard case .unknownPermission(let raw)? = error as? FFPluginManifestError else {
                return XCTFail("应为 unknownPermission，得到 \(error)")
            }
            XCTAssertEqual(raw, "fs.nuke.everything")
        }
    }

    func testNegativeMinSelectionRejected() {
        let manifest = FFPluginManifest(id: "com.example.p", name: "x", entry: "a.wasm",
                                        slots: ["DockActionProvider"],
                                        triggers: FFPluginTriggers(uti: [], minSelection: -1))
        XCTAssertThrowsError(try FFPluginValidator.validate(manifest, directory: root)) { error in
            XCTAssertEqual(error as? FFPluginManifestError, .invalidMinSelection(-1))
        }
    }

    func testManifestErrorMessagesAreChinese() {
        let errors: [FFPluginManifestError] = [
            .emptyID, .invalidID("X"), .emptyName, .invalidVersion("1"), .emptyEntry,
            .absoluteEntry("/a"), .entryTraversal(".."), .entryNotFileName("a/b"),
            .emptySlots, .unknownSlot("X"), .unknownPermission("y"),
            .networkNotImplemented("network.any"), .invalidMinSelection(-2),
        ]
        for error in errors {
            let text = error.localizedMessage
            XCTAssertFalse(text.isEmpty, "\(error) 必须有中文说明")
            XCTAssertTrue(text.contains(where: { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }),
                          "\(error) 的说明里应有中文")
        }
    }

    // MARK: - 2. 触发条件

    func testTriggersMatchUTIAndSelectionCount() {
        let triggers = FFPluginTriggers(uti: ["public.png", "public.jpeg"], minSelection: 2)
        XCTAssertFalse(triggers.matches(utiList: ["public.png"], selectionCount: 1),
                       "选中数不足时不该出现")
        XCTAssertTrue(triggers.matches(utiList: ["public.png"], selectionCount: 2))
        XCTAssertTrue(triggers.matches(utiList: ["PUBLIC.PNG"], selectionCount: 2),
                       "UTI 比较应忽略大小写")
        XCTAssertFalse(triggers.matches(utiList: ["public.pdf"], selectionCount: 5))
        // 不写 UTI 等于对所有类型生效。
        let anyType = FFPluginTriggers(uti: [], minSelection: 0)
        XCTAssertTrue(anyType.matches(utiList: ["anything"], selectionCount: 0))
    }

    // MARK: - 3. 扫描

    func testScanDistinguishesMissingRootAndMissingEntry() throws {
        let missing = FFPluginHostManager(root: root.appendingPathComponent("missing")).scan()
        XCTAssertFalse(missing.isEmpty)
        XCTAssertNotNil(missing.scanError)
        try makePlugin(directory: "no-entry", manifest: validManifest(), entryFile: nil)
        let report = FFPluginHostManager(root: root).scan()
        XCTAssertEqual(report.plugins.count, 1)
        XCTAssertTrue(report.entryWarnings["com.example.p.png"]?.contains("plugin.wasm") == true)
    }

    func testScanCollectsGoodPluginsAndRejectsBadOnes() throws {
        try makePlugin(directory: "good", manifest: validManifest(id: "com.example.good"))
        try makePlugin(directory: "bad-id", manifest: validManifest(id: "nodot"))
        try makePlugin(directory: "bad-slot", manifest: validManifest(id: "com.example.s",
                                                                  slots: ["NopeWidget"]))
        // 缺字段的清单：走 DecodingError 分支。
        let broken = root.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data(#"{"id":"com.example.b"}"#.utf8)
            .write(to: broken.appendingPathComponent("plugin.json"))

        let manager = FFPluginHostManager(root: root)
        let report = manager.scan()
        XCTAssertEqual(report.plugins.count, 1)
        XCTAssertEqual(report.plugins.first?.manifest.id, "com.example.good")
        XCTAssertEqual(report.rejections.count, 3)
        let reasons = report.rejections.map(\.reason).joined(separator: "\n")
        XCTAssertTrue(reasons.contains("不合法"), "id 不合法要给出中文原因")
        XCTAssertTrue(reasons.contains("未知挂载点"))
        XCTAssertTrue(reasons.contains("缺少必填字段"), "缺字段要指名缺哪个字段：\(reasons)")
        XCTAssertEqual(report.summaryText, "1 份清单通过 · 3 个被拒")
    }

    func testDuplicateIDKeepsFirstAndReportsSecond() throws {
        try makePlugin(directory: "a-first", manifest: validManifest(id: "com.example.dup"))
        try makePlugin(directory: "b-second", manifest: validManifest(id: "com.example.dup"))
        let manager = FFPluginHostManager(root: root)
        let report = manager.scan()
        XCTAssertEqual(report.plugins.count, 1)
        XCTAssertEqual(report.rejections.count, 1)
        XCTAssertTrue(report.rejections[0].reason.contains("重复"))
    }

    func testEmptyRootReportsEmptyState() {
        let manager = FFPluginHostManager(root: root)
        let report = manager.scan()
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.summaryText, "还没有安装任何插件。")
    }

    func testQueryBySlotAndInspectorRequiresSingleSelection() throws {
        try makePlugin(directory: "actions", manifest: validManifest(id: "com.example.a"))
        try makePlugin(directory: "inspector", manifest: validManifest(id: "com.example.i",
                                                                     slots: ["DockInspectorWidget"]))
        let manager = FFPluginHostManager(root: root)
        _ = manager.scan()
        XCTAssertEqual(manager.plugins(for: .dockActionProvider).count, 1)
        XCTAssertEqual(manager.plugins(for: .dockInspectorWidget).count, 1)

        let single = FFSelectionContext(utiList: ["public.png"], count: 1, directoryPath: "/tmp")
        XCTAssertEqual(manager.inspectorPlugins(for: single).count, 1)
        let multi = FFSelectionContext(utiList: ["public.png"], count: 3, directoryPath: "/tmp")
        XCTAssertTrue(manager.inspectorPlugins(for: multi).isEmpty, "多选时详情栏是汇总态，不给插件")
    }

    // MARK: - 4. 沙盒

    func testSandboxAllowsWasmEntryInsideDirectory() throws {
        let dir = try makePlugin(directory: "ok", manifest: validManifest())
        let plugin = try FFPluginValidator.load(directory: dir)
        let manager = FFPluginHostManager(root: root)
        let decision = manager.sandboxDecision(for: plugin)
        XCTAssertTrue(decision.isAllowed)
        if case .allowed(let url) = decision {
            XCTAssertEqual(url.lastPathComponent, "plugin.wasm")
        }
    }

    func testSandboxRejectsWrongExtensionForRuntime() throws {
        let dir = try makePlugin(directory: "wrongext",
                                 manifest: validManifest(id: "com.example.w"),
                                 entryFile: "plugin.bin")
        let plugin = try FFPluginValidator.load(directory: dir)
        let manager = FFPluginHostManager(root: root)
        guard case .denied(let reason) = manager.sandboxDecision(for: plugin) else {
            return XCTFail("扩展名与运行时不符必须拒绝")
        }
        XCTAssertTrue(reason.contains(".wasm"))
    }

    func testSandboxRejectsMissingEntry() throws {
        let dir = try makePlugin(directory: "missing",
                                 manifest: validManifest(id: "com.example.m"),
                                 entryFile: nil)
        let plugin = try FFPluginValidator.load(directory: dir)
        let manager = FFPluginHostManager(root: root)
        guard case .denied(let reason) = manager.sandboxDecision(for: plugin) else {
            return XCTFail("入口不存在必须拒绝")
        }
        XCTAssertTrue(reason.contains("找不到插件入口"))
    }

    func testSandboxRejectsSymlinkEscapingPluginDirectory() throws {
        let outside = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ff61-outside-\(UUID().uuidString).wasm")
        try Data("evil".utf8).write(to: outside)
        addTeardownBlock { try? FileManager.default.removeItem(at: outside) }

        let dir = try makePlugin(directory: "link",
                                 manifest: validManifest(id: "com.example.l"),
                                 entryFile: nil)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("plugin.wasm"),
                                                   withDestinationURL: outside)
        let plugin = try FFPluginValidator.load(directory: dir)
        let manager = FFPluginHostManager(root: root)
        guard case .denied(let reason) = manager.sandboxDecision(for: plugin) else {
            return XCTFail("符号链接指向目录外必须拒绝")
        }
        XCTAssertTrue(reason.contains("符号链接"), "原因要说清是符号链接：\(reason)")
    }

    func testWritePermissionRequiresConfirmation() throws {
        let dir = try makePlugin(directory: "writer",
                                 manifest: validManifest(id: "com.example.w2"),
                                 entryFile: "plugin.wasm")
        var manifest = try JSONDecoder().decode(FFPluginManifest.self,
                                                from: Data(contentsOf: dir.appendingPathComponent("plugin.json")))
        manifest.permissions = ["fs.read.selected", "fs.write.confirmed"]
        let plugin = try FFPluginValidator.validate(manifest, directory: dir)
        let manager = FFPluginHostManager(root: root)
        XCTAssertTrue(manager.requiresConfirmation(plugin), "有写权限就必须过确认")
        XCTAssertTrue(plugin.hasWritePermission)
    }

    // MARK: - 5. 卡片与工具标签

    func testPluginCenterCardRendersPluginsAndRejections() throws {
        let report = FFPluginScanReport(
            plugins: [try FFPluginValidator.validate(
                FFPluginManifest(id: "com.example.card", name: "压缩卡片", entry: "a.wasm",
                                 slots: ["DockActionProvider"]),
                directory: root)],
            rejections: [FFPluginRejection(directoryName: "broken-dir", reason: "缺少必填字段「name」。")])
        let card = FFPluginCenterCardView(frame: .zero)
        card.apply(report, rootPath: root.path)
        XCTAssertEqual(card.rowTitlesForTesting, ["压缩卡片", "broken-dir"])
        XCTAssertTrue(card.rejectionTextsForTesting.joined().contains("缺少必填字段"))
        XCTAssertEqual(card.summaryTextForTesting, "1 份清单通过 · 1 个被拒")
    }

    func testPluginCenterCardShowsEmptyStateWithGuidance() {
        let card = FFPluginCenterCardView(frame: .zero)
        card.apply(FFPluginScanReport(), rootPath: "/tmp/plugins")
        XCTAssertEqual(card.summaryTextForTesting, "还没有安装任何插件。")
        XCTAssertFalse(card.emptyTextForTesting.isEmpty)
        XCTAssertTrue(card.emptyTextForTesting.contains("plugin.json"),
                      "空态要告诉用户插件长什么样")
    }

    func testPluginCenterToolTabIsRegisteredAndNamed() {
        let all = FFToolTabID.allCases.map(\.rawValue)
        XCTAssertTrue(all.contains("pluginCenter"))
        XCTAssertEqual(FFToolTabID.pluginCenter.title, "插件中心")
        // Plan 10C-R3 · A4：插件图标统一为叠层 `square.3.layers.3d`（稿 A 定稿）。
        XCTAssertEqual(FFToolTabID.pluginCenter.symbolName, "square.3.layers.3d")
        XCTAssertEqual(FFTabContent.tool(.pluginCenter).toolID, .pluginCenter)
    }

    func testFourSlotsAreExactlyTheDocumentedOnes() {
        XCTAssertEqual(FFPluginSlot.allCases.map(\.rawValue), [
            "DockActionProvider", "DockInspectorWidget",
            "WorkspaceToolCard", "RuleAndAISkillProvider",
        ])
        XCTAssertEqual(FFPluginRuntime.allCases.map(\.rawValue).sorted(), ["wasm", "xpc"])
    }
}
