import Foundation

/// Plan 10A · T6：从已退役的 `SearchPanelController` 抽出的**纯值/纯函数**层。
///
/// 旧面板（居中模态大浮层）早在 Q03 就被顶栏胶囊 + 搜索卡取代，全仓 0 处调用；
/// 但它体内还挂着三个仍被生产与测试依赖的纯逻辑：搜索模式枚举、内容索引状态文案映射、
/// 结果详情文案。删控制器时把它们迁到这里 —— 行为逐字不变，只是不再需要一个
/// `NSWindowController` 才能用。
public enum SearchMode: Int, CaseIterable {
    case local = 0     // Rust 文件名搜索（当前目录）
    case global = 1    // Spotlight 全局搜索
    case semantic = 2  // v0.8.1 Task 5.1：本地内容索引混合检索（词法 + 向量 RRF）

    public var title: String {
        switch self {
        case .local: return "当前目录"
        case .global: return "全局搜索"
        case .semantic: return "内容语义"
        }
    }

    /// 语义检索依赖内容索引：索引未就绪时该档位不可用（不回退到读盘）。
    public var requiresContentIndex: Bool { self == .semantic }
}

/// 搜索面板的纯函数集合（原 `SearchPanelController` 的静态成员，逐条搬出、逐字保留）。
enum FFSearchPanelFormat {
    /// 工具栏筛选种类（结果集可缩小维度）。
    enum ToolbarFilterKind: String, CaseIterable { case time }

    static let toolbarFilterKinds: [ToolbarFilterKind] = [.time]

    /// 「当前目录 / 全局搜索」段控件已经决定搜索位置，范围 popup 只在全局 / 语义模式下
    /// 才是在细化位置，本地模式下与段控件同义 —— 因此本地模式隐藏它。
    static func showsScopePopup(for mode: SearchMode) -> Bool {
        mode == .global || mode == .semantic
    }

    /// 内容索引状态栏描述（契约 §6.2 逐状态唯一映射）。
    struct ContentIndexStatusDescriptor: Equatable {
        let label: String
        let showsProgress: Bool
        let showsActionButton: Bool
        let actionTitle: String
    }

    static func contentIndexStatusDescriptor(status: ContentIndexStatus,
                                             stats: ContentIndexStats?) -> ContentIndexStatusDescriptor {
        switch status {
        case .empty:
            return ContentIndexStatusDescriptor(label: "内容索引尚未构建",
                                                showsProgress: false, showsActionButton: true, actionTitle: "构建索引")
        case .indexing:
            let paused = stats?.paused ?? false
            return ContentIndexStatusDescriptor(label: paused ? "内容索引构建已暂停" : "正在构建内容索引…",
                                                showsProgress: true, showsActionButton: true,
                                                actionTitle: paused ? "继续" : "取消")
        case .ready:
            return ContentIndexStatusDescriptor(label: "内容索引就绪（\(stats?.documentCount ?? 0) 个文件）",
                                                showsProgress: false, showsActionButton: true, actionTitle: "重建")
        case .error:
            return ContentIndexStatusDescriptor(label: "内容索引错误：\(stats?.error ?? "未知错误")",
                                                showsProgress: false, showsActionButton: true, actionTitle: "重试")
        case .cancelled:
            return ContentIndexStatusDescriptor(label: "内容索引构建已取消",
                                                showsProgress: false, showsActionButton: true, actionTitle: "继续构建")
        case .unavailable:
            return ContentIndexStatusDescriptor(label: "内容搜索不可用",
                                                showsProgress: false, showsActionButton: false, actionTitle: "")
        }
    }

    /// 结果详情文案：nil 给占位，非 nil 给「名称 · 大小 · 修改时间 + 完整路径」。
    static func detailsText(for result: FFSearchResult?) -> String {
        guard let result = result else { return "选择一个结果以查看详情" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let sizeText = formatter.string(fromByteCount: Int64(result.size))
        let dateText = result.modified > 0
            ? FFFormat.date(Date(timeIntervalSince1970: TimeInterval(result.modified)))
            : "未知时间"
        return "\(result.name) · \(sizeText) · 修改于 \(dateText)\n\(result.path)"
    }

    /// 语义检索的结果详情：多一行命中片段（用户判断「为什么这条被召回」全靠它）。
    static func semanticDetailsText(for result: FFSearchResult?, snippet: String?) -> String {
        let base = detailsText(for: result)
        guard result != nil, let snippet, !snippet.isEmpty else { return base }
        return base + "\n命中片段：\(snippet)"
    }
}