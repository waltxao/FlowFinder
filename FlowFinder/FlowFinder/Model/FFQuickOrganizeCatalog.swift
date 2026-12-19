import Foundation

/// Wave 1 · T1：快速整理规则表（纯数据真源）。
///
/// 为什么必须独立成文件：这 5 条规则原本挂在 `ExpandableDetailsBar.quickOrganizeRules` 上，
/// 而 Wave 1 已把整套 `ExpandableDetailsBar`（3 份实例 + 6 个文件）物理删除。
/// 规则表是**纯数据**、与任何视图外壳无关 —— 唯一真实消费方是
/// `FFQuickOrganizeSwiftUIView`（快捷整理弹窗）与底坞 AI 规则条，因此抽到 Model 层，
/// 不随旧壳一起消失，也不允许为了「留个入口」再复制第二份。
///
/// 顺序即设计稿顺序：3 条本地确定性规则在前，2 条需要 AI 语义的在后。
public struct FFQuickOrganizeRule: Equatable, Identifiable {
    public let title: String
    public let action: FFQuickOrganizeAction
    /// 该规则是否需要 AI 语义（决定药丸图标与执行引擎提示）。
    public let isAI: Bool

    public var id: String { action.rawValue }

    public init(title: String, action: FFQuickOrganizeAction, isAI: Bool) {
        self.title = title
        self.action = action
        self.isAI = isAI
    }
}

public enum FFQuickOrganizeCatalog {
    /// 全仓唯一的快速整理规则表。
    public static let rules: [FFQuickOrganizeRule] = [
        FFQuickOrganizeRule(title: "按类型整理", action: .byFileType, isAI: false),
        FFQuickOrganizeRule(title: "按日期整理", action: .byYearMonth, isAI: false),
        FFQuickOrganizeRule(title: "批量重命名", action: .smartBatchRename, isAI: false),
        FFQuickOrganizeRule(title: "清理重复与残留", action: .cleanDuplicatesAndJunk, isAI: false),
        FFQuickOrganizeRule(title: "发票与截图归集", action: .invoicesAndScreenshots, isAI: true),
    ]

    /// 兼容既有断言的口径：`[(title, action, isAI)]` 三元组。
    public static var legacyTuples: [(title: String, action: FFQuickOrganizeAction, isAI: Bool)] {
        rules.map { ($0.title, $0.action, $0.isAI) }
    }
}