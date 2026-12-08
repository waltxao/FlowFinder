import AppKit

/// v0.8.1 Task 4.4 · 设置卡片（偏好即时生效的卡片形态）。
///
/// 对齐设计系统 `renderSettingsCard` 与架构文档 §7.7：
/// - 外观 / 隐藏文件 / 「快捷整理与 AI 引擎路由」三组；
/// - AI 路由三态：仅本地规则 / 本地离线 AI / 第三方 API（图标走 FFIcon）；
/// - 第三方 API 选填：provider / Base URL / Model / API Key + 「仅传文件名与元数据」开关；
/// - **API Key 绝不落 UserDefaults**：本卡片只把输入交给 `onAPIKeyCommit`，
///   由 Task 5.3 的 Keychain 通道接收；卡片自身不缓存明文，也不写日志。
final class FFSettingsCardView: NSView, NSTextFieldDelegate {

    // MARK: - 回调

    /// AI 路由模式变化。
    var onModeChanged: ((FFAIEngineConfig.Mode) -> Void)?
    /// 非敏感配置变化（provider / baseURL / model / metadataOnly）。
    var onConfigChanged: ((FFAIEngineConfig) -> Void)?
    /// API Key 提交（明文只在此回调里穿过一次，落 Keychain 由 Phase 5 Task 5.3 负责）。
    var onAPIKeyCommit: ((String) -> Void)?
    /// 请求清除已保存在钥匙串里的 Key。
    var onAPIKeyClear: (() -> Void)?
    /// 请求立即切换深浅色。
    var onToggleTheme: (() -> Void)?
    /// 请求切换「显示隐藏文件」。
    var onToggleHiddenFiles: (() -> Void)?

    // MARK: - 状态

    private(set) var config: FFAIEngineConfig
    private(set) var pendingAPIKeyLength = 0
    /// 钥匙串读写的注入点：测试换内存实现，避免读到用户真实 Key 而误判「已保存」。
    var secretStore: FFSecretStoring = FFAPIKeyCenter.store

    // MARK: - 子视图

    private let modeStack = NSStackView()
    private let apiBox = NSStackView()
    private let providerStack = NSStackView()
    private let baseURLField = NSTextField(string: "")
    private let modelField = NSTextField(string: "")
    private let apiKeyField = NSSecureTextField(string: "")
    /// 钥匙串状态行：只显示「已保存 / 未保存」，绝不回显明文（连掩码都不显示）。
    private let keyStatusLabel = NSTextField(labelWithString: "未保存")
    private let clearKeyButton = NSButton(title: "清除已保存的 Key", target: nil, action: nil)
    private let metadataOnlyCheck = NSButton(checkboxWithTitle: "仅传文件名与元数据（不上传正文）",
                                             target: nil, action: nil)
    /// G11：本地语义引擎三态（MLX 就绪 / 词法降级 / 已关闭）。
    private let engineStatusLabel = NSTextField(labelWithString: "")
    private let themeButton = NSButton(title: "切换深浅色", target: nil, action: nil)
    private let hiddenButton = NSButton(title: "显示隐藏文件", target: nil, action: nil)
    private var modeButtons: [NSButton] = []
    private var providerButtons: [NSButton] = []

    // MARK: - 测试钩子

    var engineStatusTextForTesting: String { engineStatusLabel.stringValue }
    var modeTitlesForTesting: [String] { modeButtons.map(\.title) }
    var selectedModeForTesting: FFAIEngineConfig.Mode { config.mode }
    var providerTitlesForTesting: [String] { providerButtons.map(\.title) }
    var apiBoxHiddenForTesting: Bool { apiBox.isHidden }
    var metadataOnlyForTesting: Bool { config.metadataOnlyPrivacy }
    var apiKeyFieldIsSecureForTesting: Bool { apiKeyField is NSSecureTextField }
    var keyStatusTextForTesting: String { keyStatusLabel.stringValue }
    var clearButtonHiddenForTesting: Bool { clearKeyButton.isHidden }
    var baseURLFieldForTesting: NSTextField { baseURLField }
    var modelFieldForTesting: NSTextField { modelField }
    func setKeySavedForTesting(_ saved: Bool) { updateKeyStatus(saved: saved) }
    /// 按注入的 store 重算状态行（与 refresh 走同一条路）。
    func refreshKeyStatusForTesting() { updateKeyStatus(saved: secretStore.hasSecret) }
    /// 卡内任何地方都不该出现明文 key（渲染层自检用）。
    var visibleStringsForTesting: [String] {
        var out: [String] = []
        func walk(_ v: NSView) {
            if let field = v as? NSTextField { out.append(field.stringValue) }
            for sub in v.subviews { walk(sub) }
        }
        walk(self)
        return out
    }
    func selectModeForTesting(_ mode: FFAIEngineConfig.Mode) { apply(mode: mode) }
    func commitAPIKeyForTesting(_ key: String) {
        apiKeyField.stringValue = key
        commitAPIKey()
    }
    func toggleMetadataOnlyForTesting(_ on: Bool) {
        metadataOnlyCheck.state = on ? .on : .off
        metadataToggled()
    }

    // MARK: - 构建

    init(config: FFAIEngineConfig = FFAIEngineConfig()) {
        self.config = config
        super.init(frame: .zero)
        setupUI()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("FFSettingsCardView 不支持 IB 初始化") }

    private func setupUI() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        // AI 路由三态（R1/T5：不再用 Emoji 当前缀，图标一律走 FFIcon 的 SF Symbol）
        modeStack.orientation = .horizontal
        modeStack.spacing = 6
        modeStack.alignment = .centerY
        modeStack.translatesAutoresizingMaskIntoConstraints = false
        let modes: [(FFAIEngineConfig.Mode, String, FFIconName)] = [
            (.disabledLocalRulesOnly, "仅本地规则", .boltFill),
            (.localAIOnly, "本地离线 AI", .sparkles),
            (.thirdPartyAPI, "第三方 API", .cloud),
        ]
        for (mode, title, icon) in modes {
            let button = NSButton(title: title, target: self, action: #selector(modeClicked(_:)))
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = FFDesign.Text.sm
            button.image = FFIcon.template(icon, size: 12)
            button.imagePosition = .imageLeading
            button.identifier = NSUserInterfaceItemIdentifier("ff.settings.ai.mode.\(mode.rawValue)")
            modeButtons.append(button)
            modeStack.addArrangedSubview(button)
        }

        let modeTitle = NSTextField(labelWithString: "快捷整理与 AI 引擎路由")
        modeTitle.font = FFDesign.Text.baseEmphasis
        modeTitle.textColor = .labelColor
        let modeDesc = NSTextField(labelWithString: "常规操作优先走本地规则，本地规则无法满足时按此路由调用 AI")
        modeDesc.font = FFDesign.Text.sm
        modeDesc.textColor = .secondaryLabelColor
        modeDesc.lineBreakMode = .byWordWrapping
        modeDesc.maximumNumberOfLines = 2

        // 第三方 API 子块
        apiBox.orientation = .vertical
        apiBox.spacing = 6
        apiBox.alignment = .leading
        apiBox.translatesAutoresizingMaskIntoConstraints = false
        providerStack.orientation = .horizontal
        providerStack.spacing = 6
        providerStack.alignment = .centerY
        let providers: [(FFThirdPartyAIProvider, String)] = [
            (.openAICompatible, "OpenAI 兼容"),
            (.anthropic, "Claude"),
            (.gemini, "Gemini"),
        ]
        for (provider, title) in providers {
            let button = NSButton(title: title, target: self, action: #selector(providerClicked(_:)))
            button.setButtonType(.momentaryPushIn)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = FFDesign.Text.sm
            button.identifier = NSUserInterfaceItemIdentifier("ff.settings.ai.provider.\(provider.rawValue)")
            providerButtons.append(button)
            providerStack.addArrangedSubview(button)
        }
        apiBox.addArrangedSubview(providerStack)

        configureField(baseURLField, placeholder: "Base URL（兼容 DeepSeek / Ollama）")
        baseURLField.target = self
        baseURLField.action = #selector(nonSecretEdited)
        baseURLField.delegate = self
        apiBox.addArrangedSubview(baseURLField)

        configureField(modelField, placeholder: "Model 名称")
        modelField.target = self
        modelField.action = #selector(nonSecretEdited)
        modelField.delegate = self
        apiBox.addArrangedSubview(modelField)

        configureField(apiKeyField, placeholder: "API Key（保存后只进钥匙串）")
        apiKeyField.target = self
        apiKeyField.action = #selector(commitAPIKey)
        apiBox.addArrangedSubview(apiKeyField)

        keyStatusLabel.font = FFDesign.Text.sm
        keyStatusLabel.textColor = .secondaryLabelColor
        clearKeyButton.bezelStyle = .rounded
        clearKeyButton.controlSize = .small
        clearKeyButton.font = FFDesign.Text.sm
        clearKeyButton.target = self
        clearKeyButton.action = #selector(clearAPIKey)
        clearKeyButton.isHidden = true
        let keyRow = NSStackView(views: [keyStatusLabel, NSView(), clearKeyButton])
        keyRow.orientation = .horizontal
        keyRow.spacing = 8
        keyRow.alignment = .centerY
        keyRow.translatesAutoresizingMaskIntoConstraints = false
        apiBox.addArrangedSubview(keyRow)

        metadataOnlyCheck.state = .on
        metadataOnlyCheck.font = FFDesign.Text.sm
        metadataOnlyCheck.target = self
        metadataOnlyCheck.action = #selector(metadataToggled)
        metadataOnlyCheck.translatesAutoresizingMaskIntoConstraints = false
        apiBox.addArrangedSubview(metadataOnlyCheck)

        // G11「AI 引擎」分区：离线后端状态 + 模型目录（只读展示，不含任何密钥）。
        let engineTitle = NSTextField(labelWithString: "AI 引擎")
        engineTitle.font = FFDesign.Text.baseEmphasis
        engineTitle.textColor = .labelColor
        engineStatusLabel.font = FFDesign.Text.sm
        engineStatusLabel.textColor = .secondaryLabelColor
        engineStatusLabel.lineBreakMode = .byTruncatingMiddle
        engineStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let engineBox = NSStackView(views: [engineTitle, engineStatusLabel])
        engineBox.orientation = .vertical
        engineBox.spacing = 2
        engineBox.alignment = .leading
        engineBox.translatesAutoresizingMaskIntoConstraints = false

        let meta = NSTextField(labelWithString: "界面布局随窗口自适应")
        meta.font = FFDesign.Text.sm
        meta.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [modeTitle, modeDesc, modeStack, engineBox, apiBox, meta])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            modeDesc.widthAnchor.constraint(equalTo: stack.widthAnchor),
            engineBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            apiBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            baseURLField.widthAnchor.constraint(equalTo: apiBox.widthAnchor),
            modelField.widthAnchor.constraint(equalTo: apiBox.widthAnchor),
            apiKeyField.widthAnchor.constraint(equalTo: apiBox.widthAnchor),
            keyRow.widthAnchor.constraint(equalTo: apiBox.widthAnchor),
        ])
    }

    private func configureField(_ field: NSTextField, placeholder: String) {
        field.placeholderString = placeholder
        field.font = FFDesign.Text.mono
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.controlSize = .small
        field.translatesAutoresizingMaskIntoConstraints = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    private func makeRow(title: String, desc: String, control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = FFDesign.Text.baseEmphasis
        label.textColor = .labelColor
        let detail = NSTextField(labelWithString: desc)
        detail.font = FFDesign.Text.sm
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        let col = NSStackView(views: [label, detail])
        col.orientation = .vertical
        col.spacing = 2
        col.alignment = .leading
        let row = NSStackView(views: [col, NSView(), control])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    // MARK: - 状态同步

    /// 外部（设置写入后）回灌配置。
    func update(config: FFAIEngineConfig) {
        self.config = config
        refresh()
    }

    private func refresh() {
        baseURLField.stringValue = config.baseURL
        modelField.stringValue = config.modelName
        metadataOnlyCheck.state = config.metadataOnlyPrivacy ? .on : .off
        apiBox.isHidden = (config.mode != .thirdPartyAPI)
        updateKeyStatus(saved: secretStore.hasSecret)
        for button in modeButtons {
            let raw = button.identifier?.rawValue.components(separatedBy: ".").last ?? ""
            let active = raw == config.mode.rawValue
            button.contentTintColor = active ? FFAccent.current : .secondaryLabelColor
        }
        for button in providerButtons {
            let raw = button.identifier?.rawValue.components(separatedBy: ".").last ?? ""
            let active = raw == config.provider.rawValue
            button.contentTintColor = active ? FFAccent.current : .secondaryLabelColor
        }
    }

    /// G11：读取当前离线后端三态。Kill Switch 关掉时显示「已关闭」，不再报模型就绪。
    private func refreshEngineStatus() {
        let status = FFLocalEmbeddingEngine.engineStatus
        engineStatusLabel.stringValue = status.displayText
        engineStatusLabel.toolTip = FFEmbeddingRuntime.shared.modelDirectory.path
        engineStatusLabel.textColor = (status == .modelReady) ? FFAccent.current : .secondaryLabelColor
    }

    /// 外部（Kill Switch / 设置开关）触发后重建文案。
    func refreshEngineStatusForTesting() { refreshEngineStatus() }

    /// 只切模式，不发业务回调（供内部与测试共用）。
    private func apply(mode: FFAIEngineConfig.Mode) {
        config.mode = mode
        refresh()
    }

    // MARK: - 动作

    @objc private func themeClicked() { onToggleTheme?() }

    @objc private func hiddenClicked() { onToggleHiddenFiles?() }

    @objc private func modeClicked(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue.components(separatedBy: ".").last ?? ""
        guard let mode = FFAIEngineConfig.Mode(rawValue: raw) else { return }
        apply(mode: mode)
        onModeChanged?(mode)
    }

    @objc private func providerClicked(_ sender: NSButton) {
        let raw = sender.identifier?.rawValue.components(separatedBy: ".").last ?? ""
        guard let provider = FFThirdPartyAIProvider(rawValue: raw) else { return }
        config.provider = provider
        refresh()
        onConfigChanged?(config)
    }

    /// Base URL / Model 这类非敏感字段：失焦或回车时回传。
    @objc private func nonSecretEdited() {
        config.baseURL = baseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        config.modelName = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        onConfigChanged?(config)
    }

    @objc private func metadataToggled() {
        config.metadataOnlyPrivacy = (metadataOnlyCheck.state == .on)
        onConfigChanged?(config)
    }

    /// API Key：只把明文交出去一次，立即清空输入框并记长度，绝不缓存明文。
    @objc private func commitAPIKey() {
        let key = apiKeyField.stringValue
        pendingAPIKeyLength = key.count
        apiKeyField.stringValue = ""
        guard !key.isEmpty else { return }
        onAPIKeyCommit?(key)
    }

    @objc private func clearAPIKey() {
        pendingAPIKeyLength = 0
        onAPIKeyClear?()
    }

    /// 失焦也要落盘：真机验证时发现「填完 Base URL 直接点下一个框，
    /// 只因没敲回车，配置就丢了」，下一次打开设置又是空的。
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field !== apiKeyField else { return }
        nonSecretEdited()
    }

    /// 钥匙串状态：只有布尔事实，卡片永远不持有明文。
    func updateKeyStatus(saved: Bool) {
        keyStatusLabel.stringValue = saved ? "已保存在系统钥匙串" : "未保存"
        keyStatusLabel.textColor = saved ? .secondaryLabelColor : .tertiaryLabelColor
        clearKeyButton.isHidden = !saved
    }
}