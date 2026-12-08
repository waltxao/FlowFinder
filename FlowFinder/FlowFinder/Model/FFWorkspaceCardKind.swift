import Foundation

/// v0.8.1 Task 0.2 · 异构工作区卡片、「快捷整理」路由与第三方 AI API 硬契约（架构文档 §7.7 :466-505）。
///
/// 纪律：查重、设置、文本预览编辑一律作为标准卡片进入无限卡片流，严禁全屏遮盖其他卡片。

/// 文本编辑器卡片支持的格式。
public enum FFTextEditorFormat: String, Equatable, CaseIterable {
    case html
    case json
    case markdown
    case plainText
}

/// 无限卡片流里的卡片种类。
public enum FFWorkspaceCardKind: Equatable {
    case folder(url: URL)
    case textEditor(url: URL, format: FFTextEditorFormat, isDirty: Bool)
    /// 查重工作台：同一 scope 只允许一张。
    case dedupWorkbench(scopeURL: URL)
    /// 设置卡：全应用唯一。
    case settings
    case folderSync(leftURL: URL, rightURL: URL)
    /// 插件中心：全应用唯一。
    case pluginCenter
    /// M01A（2026-12-02）：标签管理 / 任务中心 / 欢迎三张工具卡此前统一塞成
    /// `.folder(url:)`，于是卡头顶着文件夹图标、总览磁贴也认不出它们。
    /// 补上专属种类后图标与副标题各走各的映射（内容仍由既有工具页宿主提供）。
    case tagManager
    case taskCenter
    case welcome
    /// Q02（2026-12-03）：起始页卡片。
    ///
    /// 旧的 `+` / ⌘T 直接复制当前目录开一张新标签，用户拿到的是一张「看起来已经
    /// 打开了某个目录」的卡，却没有得到任何选择余地。起始页把「要打开什么」交还给
    /// 用户：路径直达栏、常用位置、最近访问、已启用的工具入口都在这一张卡里。
    /// 一旦选定目标，本卡就地替换成 `.folder` / `.search` / 对应工具卡，不新增卡片。
    case newCard
    /// Q03（2026-12-03）：独立搜索卡片。
    ///
    /// `query` 是升格瞬间带过来的输入词，`scopePath` 为 nil 表示「全盘（整台 Mac）」，
    /// 否则是该搜索的根目录。同一窗口内最多一张（`sameSingleton` 恒真）：再升格一次
    /// 只把已有那张的查询词与范围换掉并滑到焦点，绝不叠出一排搜索卡。
    case search(query: String, scopePath: String?)
    /// P0-3（Plan 09 · M1）：**文件预览卡片**。
    ///
    /// 旧实现把 `.tool(.preview)` 映射成 `.textEditor(url:format:isDirty:)`，
    /// 于是 `isToolCardKind` 判定它不是工具卡，被 handOff 绑进 `left/rightPaneContainer`
    /// —— 那正是各工具单例页抢的同一块容器。结果卡头写着「文件预览」，正文却是上一次
    /// 挂进容器的任务中心（真机证据 `10-preview-light.png`：刷新/取消任务/清除已完成）。
    /// 独立成 `.preview` 后它和设置/插件中心一样自带宿主，永远不碰共享容器。
    case preview(url: URL)

    /// 同一个「单例槽位」判定：用于卡片流去重（点第二次不新开卡，只把已有卡滑到焦点）。
    ///
    /// - 目录卡按 URL 区分：同一目录重复打开只保留一张。
    /// - 文本编辑卡按 URL 区分：同一文件不重复开两张编辑卡。
    /// - 查重工作台按 scopeURL 区分。
    /// - 设置 / 插件中心是全局唯一槽位。
    /// - 双向同步按左右 URL 对区分。
    public func sameSingleton(as other: FFWorkspaceCardKind) -> Bool {
        switch (self, other) {
        case (.settings, .settings):
            return true
        case (.pluginCenter, .pluginCenter):
            return true
        // Q02：起始页是全局唯一槽位 —— 连按 `+` / ⌘T 只把已有那张滑到焦点，
        // 绝不叠出一排空壳（用户裁定：单实例）。
        case (.newCard, .newCard):
            return true
        // Q03：搜索卡同窗口唯一 —— 换词/换范围都复用同一张，不新增卡片。
        case (.search, .search):
            return true
        case let (.folder(lhs), .folder(rhs)):
            return lhs.standardizedFileURL == rhs.standardizedFileURL
        case let (.textEditor(lhs, _, _), .textEditor(rhs, _, _)):
            return lhs.standardizedFileURL == rhs.standardizedFileURL
        case let (.dedupWorkbench(lhs), .dedupWorkbench(rhs)):
            return lhs.standardizedFileURL == rhs.standardizedFileURL
        // P0-3：预览卡按「当前文件」区分单例 —— 同一文件只保留一张预览卡，
        // 不同文件各自成卡，从而支持锁定一张看 A、再开一张看 B 并排对比。
        case let (.preview(lhs), .preview(rhs)):
            return lhs.standardizedFileURL == rhs.standardizedFileURL
        case let (.folderSync(l, r), .folderSync(l2, r2)):
            return l.standardizedFileURL == l2.standardizedFileURL
                && r.standardizedFileURL == r2.standardizedFileURL
        default:
            return false
        }
    }
}

/// 快捷整理动作的执行引擎（优先本地确定性规则，本地规则无法满足时自动路由至 AI）。
public enum FFOrganizeExecutionEngine: String, Equatable {
    /// 100% 本地确定性规则引擎（0 延迟、离线、零 Token）。
    case localRule
    /// 本地离线 AI（CoreML / MLX）。
    case localAI
    /// 用户在设置页配置的第三方 API（需 Keychain + 脱敏）。
    case thirdPartyAPI
}

/// 快捷整理动作。
public enum FFQuickOrganizeAction: String, Equatable, CaseIterable {
    /// 按扩展名 / UTType 归档。
    case byFileType
    /// 按 mtime / EXIF 归档至 YYYY/YYYY-MM/。
    case byYearMonth
    /// BLAKE3 查重 + 系统残留清理。
    case cleanDuplicatesAndJunk
    /// 规则型改名走本地，语义重命名路由至 AI。
    case smartBatchRename
    /// 需识别票据与截图语义，路由至 AI（本地/第三方）。
    case invoicesAndScreenshots

    public var preferredEngine: FFOrganizeExecutionEngine {
        switch self {
        case .byFileType, .byYearMonth, .cleanDuplicatesAndJunk:
            return .localRule
        case .smartBatchRename, .invoicesAndScreenshots:
            return .localAI
        }
    }
}

/// 第三方 AI provider 家族。
public enum FFThirdPartyAIProvider: String, CaseIterable, Codable {
    /// OpenAI / DeepSeek / OpenRouter / 本地 Ollama 共用同一套兼容协议。
    case openAICompatible
    case anthropic
    case gemini
}

/// 设置卡片中的 AI 引擎配置（API Key 强制仅存 macOS Keychain，严禁落明文配置或日志）。
public struct FFAIEngineConfig: Equatable, Codable {
    public enum Mode: String, Codable {
        case localAIOnly
        case thirdPartyAPI
        case disabledLocalRulesOnly
    }

    public var mode: Mode
    public var provider: FFThirdPartyAIProvider
    public var baseURL: String
    public var modelName: String
    /// 默认 true：仅发送脱敏文件名与元数据，不传正文。
    public var metadataOnlyPrivacy: Bool

    public init(mode: Mode = .disabledLocalRulesOnly,
                provider: FFThirdPartyAIProvider = .openAICompatible,
                baseURL: String = "",
                modelName: String = "",
                metadataOnlyPrivacy: Bool = true) {
        self.mode = mode
        self.provider = provider
        self.baseURL = baseURL
        self.modelName = modelName
        self.metadataOnlyPrivacy = metadataOnlyPrivacy
    }
}
