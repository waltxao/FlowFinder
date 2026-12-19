import AppKit
import ObjectiveC

// 10C-R2 · 2.5：最近关闭卡片栈与「⌘⇧T 依次回开」。
//
// 为什么单独一个扩展文件：`MainWindowController+Tabs.swift` 与 `PaneTabs.swift` 都已经是
// 超限巨型文件（PLAN 10A 铁笼第 15 项白名单只许缩短），把「关闭 → 入栈 → 回开」
// 这条新行为塞进去会让两个文件继续变胖，且回开逻辑要跨 `newTab` / `openToolTab`
// / `openSearchCard` / `openOrFocusNewCard` 四条既有入口协调，独立成文件才读得清。
//
// 边界：本文件**只新增方法**，不覆盖任何既有实现。

// MARK: - 最近关闭卡片栈的存储

/// 一个窗口的最近关闭卡片栈（越靠后越新，⌘⇧T 从尾部弹出）。
///
/// 为什么是 `objc_setAssociatedObject` 而不是加属性：栈挂在 `MainWindowController`
/// 实例上，而扩展不能声明**实例**存储属性；给类加属性必须改清单外的
/// `MainWindowController.swift`（不在本 agent 的文件边界内）。关联对象随对象释放，
/// 不泄漏、不需要在 `close()` 里手工清理。
final class FFClosedCardStack: NSObject {
    var entries: [FFClosedCardEntry] = []
}

private var closedCardStackKey: UInt8 = 0

extension MainWindowController {

    /// 本窗口的最近关闭卡片栈（首次访问时创建）。
    private var closedCardStack: FFClosedCardStack {
        if let existing = objc_getAssociatedObject(self, &closedCardStackKey) as? FFClosedCardStack {
            return existing
        }
        let stack = FFClosedCardStack()
        objc_setAssociatedObject(self, &closedCardStackKey, stack, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return stack
    }

    /// 栈容量上限（超出淘汰最旧的一条）。
    static var recentlyClosedCardLimit: Int { 20 }

    // MARK: - 入栈

    /// 记录一张**即将被关掉**的卡片，供 ⌘⇧T 回开。
    ///
    /// 调用时机必须早于真正关闭（一旦 `closeTab` 跑完，`tabSession(for:)` 就查不到了，
    /// 路径与工具 id 也随之丢失）。
    ///
    /// 只存**可重建的最小描述**（种类 + 路径 + 工具 id + 搜索参数），与
    /// `FFSavedCardSet.Entry` 同一口径：不存标签 id（每次重建都会换 id）、不存视图对象。
    func rememberClosedCard(_ id: UUID) {
        guard var entry = FFClosedCardEntry(tab: tabSession(for: id)) else { return }
        entry.sourceTabID = id
        // 同一张卡（同种类 + 同目标）只保留最近一次：关 A、关 B、再关 A 时，
        // 栈里应是 [A, B] 而不是 [A, B, A]（否则回开两次会得到两张 A）。
        var entries = closedCardStack.entries
        entries.removeAll { $0.dedupKey == entry.dedupKey }
        entries.append(entry)
        if entries.count > Self.recentlyClosedCardLimit {
            entries.removeFirst(entries.count - Self.recentlyClosedCardLimit)
        }
        closedCardStack.entries = entries
    }

    /// 菜单项 action（MainMenu 只需挂一条 ⌘⇧T）。
    ///
    /// 为什么把 `@objc` 包装放在这里而不是 `MainMenu.swift`：菜单项需要一个
    /// target/action 选择器，而 `MainMenu` 只是构造菜单、不该持有行为。
    /// 主控接线时只需在「文件」菜单里加一条：
    /// `menu.addItem(withTitle: "打开最近关闭的卡片", action:
    ///   #selector(MainWindowController.menuReopenLastClosedCard(_:)), keyEquivalent: "t")`
    /// 并把 `keyEquivalentModifierMask` 设为 `[.command, .shift]`。
    @objc func menuReopenLastClosedCard(_ sender: Any?) {
        reopenLastClosedCard()
    }
    /// 栈内容快照（测试 / 诊断；只读副本，外部改了不影响内部栈）。
    var recentlyClosedCardsForTesting: [FFClosedCardEntry] { closedCardStack.entries }

    /// 清空栈（关窗 / 会话重置时调用，避免跨窗口串味）。
    func clearRecentlyClosedCards() { closedCardStack.entries = [] }

    // MARK: - 回开

    /// ⌘⇧T：把栈顶那张卡按原样重新打开，并从栈里弹出。
    ///
    /// 返回是否真的回开了一张卡（栈空 / 目标全部失效时为 false），
    /// 供菜单项 `validateMenuItem` 与单测断言使用。
    ///
    /// 失效路径（目录已删除、外置盘未挂载）不吞掉：给一次轻提示后继续尝试下一条，
    /// 这样「连按 ⌘⇧T 找那张能开的卡」不会被一条坏记录卡死。
    /// 测试钩子：当前最近关闭栈的条目数（供上限 / 去重断言）。
    var closedCardCountForTesting: Int { closedCardStack.entries.count }

    /// 测试钩子：栈内是否仍含某个 id（不真的回开卡片，避免测试依赖真实目录）。
    func closedCardStackContainsForTesting(_ id: UUID) -> Bool {
        closedCardStack.entries.contains(where: { entry in entry.sourceTabID == id })
    }

    @discardableResult
    func reopenLastClosedCard() -> Bool {
        while let entry = closedCardStack.entries.popLast() {
            switch entry.kind {
            case .folder:
                var isDirectory: ObjCBool = false
                guard !entry.path.isEmpty,
                      FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory),
                      isDirectory.boolValue else {
                    flashTransientHint("目录已失效，已跳过：\(entry.title)")
                    continue
                }
                guard newTab(slot: activePaneSlot, path: entry.path) else { continue }
                relayoutCardDeck()
                refreshPillRail()
                return true
            case .tool:
                guard let raw = entry.toolID, let tool = FFToolTabID(rawValue: raw) else { continue }
                guard openToolTab(tool) else { continue }
                relayoutCardDeck()
                refreshPillRail()
                return true
            case .search:
                guard openSearchCard(query: entry.searchQuery ?? "",
                                     scopePath: entry.searchScopePath) else { continue }
                relayoutCardDeck()
                refreshPillRail()
                return true
            case .newCard:
                guard openOrFocusNewCard() else { continue }
                relayoutCardDeck()
                refreshPillRail()
                return true
            }
        }
        NSSound.beep()
        return false
    }
}

// MARK: - 快速卡组（一键恢复）

extension MainWindowController {

    /// 按序号（0 起）恢复第 N 个常用卡组。
    ///
    /// 复用既有 `applyCardSet(_:)`（目录按 0/1 槽轮转、工具卡走落栏策略、失效路径跳过
    /// 并给轻提示），这里只负责「把序号翻译成卡组 id」。
    /// 卡组顺序与总览里的「层叠卡组」条一致（`FFSavedCardSetStore.shared.sets` 顺序）。
    @discardableResult
    func applySavedCardSet(at index: Int) -> Bool {
        let sets = FFSavedCardSetStore.shared.sets
        guard index >= 0, index < sets.count else { return false }
        applyCardSet(sets[index].id)
        return true
    }

    /// 存一个新卡组（当前全部卡片，按轨道顺序）。
    ///
    /// 与总览里「收藏卡组」保存的是同一份数据，只是不走 UI：
    /// 菜单项 / 快捷键 / 自检都能直接调。
    @discardableResult
    func saveCurrentCardsAsGroup(named name: String) -> FFSavedCardSet? {
        let ids = cardDeck.cards.map(\.id)
        guard !ids.isEmpty else { return nil }
        return saveCardSet(named: name, ids: ids)
    }
}

// MARK: - 可重建描述

/// 一张已关闭卡片的可重建描述（栈元素）。
///
/// 只放「重建这张卡所需的最小信息」，与 `FFSavedCardSet.Entry` 同一哲学：
/// 存种类 + 路径 / 工具 id / 搜索参数，绝不存标签 id 与视图对象。
struct FFClosedCardEntry: Equatable {
    enum Kind: Equatable {
        case folder, tool, search, newCard
    }

    var kind: Kind
    /// 目录卡路径；工具卡 / 搜索卡为空串。
    var path: String
    /// 工具卡的 `FFToolTabID.rawValue`。
    var toolID: String?
    /// 搜索卡的查询词与范围。
    var searchQuery: String?
    var searchScopePath: String?
    /// 卡头标题（仅用于轻提示与诊断，不参与重建）。
    var title: String
    /// 原标签 id —— **仅诊断 / 单测用**，不参与重建（重建必然换新 id）。
    ///
    /// 为什么留一个「重建时用不上」的字段：`dedupKey`（种类 + 目标）能判重，
    /// 但无法在外部（单测 / 诊断面板）回答「这条记录来自哪张已关闭的卡」。
    var sourceTabID: UUID?

    init?(tab: PaneTabSession?) {
        // 占位标签代表「面板空了」，不是一张真卡：它不该被 ⌘⇧T 复活。
        guard let tab, !tab.isPlaceholder else { return nil }
        self.title = tab.title
        switch tab.content {
        case .files:
            kind = .folder
            path = tab.state.path
            toolID = nil
            searchQuery = nil
            searchScopePath = nil
        case .tool(let tool):
            kind = .tool
            path = ""
            toolID = tool.rawValue
            searchQuery = nil
            searchScopePath = nil
        case .search(let query, let scope):
            kind = .search
            path = ""
            toolID = nil
            searchQuery = query
            searchScopePath = scope
        case .newCard:
            kind = .newCard
            path = ""
            toolID = nil
            searchQuery = nil
            searchScopePath = nil
        }
    }

    /// 去重键：同种类 + 同目标视为「同一张卡」，栈里只留最近一次。
    var dedupKey: String {
        switch kind {
        case .folder: return "folder|\(path)"
        case .tool: return "tool|\(toolID ?? "")"
        case .search: return "search|\(searchQuery ?? "")|\(searchScopePath ?? "")"
        case .newCard: return "newCard|"
        }
    }
}