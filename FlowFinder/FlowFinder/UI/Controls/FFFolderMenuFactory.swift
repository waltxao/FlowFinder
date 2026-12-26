import AppKit
import Defaults

/// C03（Plan 08 · M1）：L4 原子控件层 —— 目录菜单工厂（纯函数，无 UI 状态依赖）。
///
/// 为什么抽出来：`PaneToolbar` 里同时挂着两件事 —— 一遍历式工具栏骨架，二菜单真源。
/// 卡头「排序与分组」「更多」两枚圆钮复用同一份菜单，却只能穿过 toolbar 实例去拿，
/// 于是卡头一改就得动 437 行的 toolbar，反向依赖把 L3/L4 焊死。
///
/// 现在菜单只看一份**纯值状态**（`FFFolderMenuState`），动作经闭包回传：
/// 谁持有状态谁提供闭包，本层不认识窗口、工具栏、协调器中的任何一个。

/// 菜单需要的全部输入（纯值，可直接在单测里构造）。
struct FFFolderMenuState: Equatable {
    var sortField: SortField = .name
    var sortAscending: Bool = true
    var groupBy: String = "none"
    var viewMode: ViewMode = .list
    var isLocked: Bool = false
}

/// 菜单动作出口。缺省实现全部为空，调用方只覆盖自己关心的项。
struct FFFolderMenuActions {
    var changeSortField: ((SortField, Bool) -> Void)?
    var changeGroupBy: ((String) -> Void)?
    var toggleColumn: ((NSMenuItem) -> Void)?
    var toggleHiddenFiles: (() -> Void)?
    var toggleFileTags: (() -> Void)?
    var toggleFileExtensions: (() -> Void)?
    var toggleSystemFiles: (() -> Void)?
    var refresh: (() -> Void)?
    var toggleViewMode: (() -> Void)?
    var toggleLock: (() -> Void)?

    init() {}
}

/// 菜单项点击 → 闭包转发的轻量桥（`NSMenuItem.target` 必须是对象）。
final class FFMenuActionBox: NSObject {
    private let handler: (NSMenuItem) -> Void

    init(_ handler: @escaping (NSMenuItem) -> Void) {
        self.handler = handler
    }

    @objc func fire(_ sender: NSMenuItem) { handler(sender) }
}

/// 目录菜单工厂唯一出口。
enum FFFolderMenuFactory {

    /// 分组维度（顺序即菜单顺序，键值与 `PaneState.computeGroupedFiles()` 严格一致）。
    static let groupByOptions: [(key: String, title: String)] = [
        ("none", "无"),
        ("name", "名称"),
        ("kind", "类型"),
        ("app", "应用程序"),
        ("date", "修改日期"),
        ("created", "创建日期"),
        ("size", "大小"),
        ("tag", "标签"),
    ]

    /// 排序维度（顺序即菜单顺序）。
    static let sortOptions: [(field: SortField, title: String)] = [
        (.name, "名称"),
        (.modifiedAt, "修改日期"),
        (.type, "类型"),
        (.size, "大小"),
    ]

    // MARK: - 排序 + 分组（合并为一个菜单）

    /// 「排序与分组」：排序方式（含升降序）+ 分隔线 + 分组依据。
    static func makeSortAndGroupMenu(state: FFFolderMenuState,
                                     actions: FFFolderMenuActions) -> NSMenu {
        let menu = NSMenu(title: "排序与分组")
        menu.autoenablesItems = false

        let sortItem = NSMenuItem(title: "排序方式", action: nil, keyEquivalent: "")
        sortItem.submenu = makeSortSubmenu(state: state, actions: actions)
        menu.addItem(sortItem)

        menu.addItem(.separator())

        for (key, title) in groupByOptions {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.state = key == state.groupBy ? .on : .off
            item.representedObject = key
            if let changeGroupBy = actions.changeGroupBy {
                let box = FFMenuActionBox { sender in
                    guard let value = sender.representedObject as? String else { return }
                    changeGroupBy(value)
                }
                item.ffRetain(box)
                item.target = box
                item.action = #selector(FFMenuActionBox.fire(_:))
            } else {
                item.isEnabled = false
            }
            menu.addItem(item)
        }
        return menu
    }

    static func makeSortSubmenu(state: FFFolderMenuState,
                                actions: FFFolderMenuActions) -> NSMenu {
        let menu = NSMenu(title: "排序方式")
        menu.autoenablesItems = false
        for (field, title) in sortOptions {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.state = field == state.sortField ? .on : .off
            item.representedObject = field.rawValue
            if let changeSortField = actions.changeSortField {
                let ascending = state.sortAscending
                let box = FFMenuActionBox { sender in
                    guard let raw = sender.representedObject as? String,
                          let field = SortField(rawValue: raw) else { return }
                    changeSortField(field, ascending)
                }
                item.ffRetain(box)
                item.target = box
                item.action = #selector(FFMenuActionBox.fire(_:))
            } else {
                item.isEnabled = false
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (title, ascendingTarget) in [("升序", true), ("降序", false)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.state = (state.sortAscending == ascendingTarget) ? .on : .off
            item.representedObject = ascendingTarget ? "asc" : "desc"
            if let changeSortField = actions.changeSortField {
                let field = state.sortField
                let box = FFMenuActionBox { sender in
                    let ascending = (sender.representedObject as? String) == "asc"
                    changeSortField(field, ascending)
                }
                item.ffRetain(box)
                item.target = box
                item.action = #selector(FFMenuActionBox.fire(_:))
            } else {
                item.isEnabled = false
            }
            menu.addItem(item)
        }
        return menu
    }

    // MARK: - 更多

    /// 卡头「更多」：排序与分组 + 显示列 + 显示开关 + 刷新 + 锁定。
    static func makeCardMoreMenu(state: FFFolderMenuState,
                                 actions: FFFolderMenuActions) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let sortAndGroup = NSMenuItem(title: "排序与分组", action: nil, keyEquivalent: "")
        sortAndGroup.submenu = makeSortAndGroupMenu(state: state, actions: actions)
        menu.addItem(sortAndGroup)

        menu.addItem(.separator())
        appendDisplayToggles(to: menu, actions: actions)

        menu.addItem(.separator())
        let columnsItem = NSMenuItem(title: "显示列", action: nil, keyEquivalent: "")
        let columnsMenu = FFListColumnMenu.build(target: nil, action: #selector(FFMenuActionBox.fire(_:)))
        columnsMenu.delegate = FFListColumnMenuDelegate.shared
        if let toggleColumn = actions.toggleColumn {
            rebind(columnsMenu, to: toggleColumn)
        } else {
            for item in columnsMenu.items { item.isEnabled = false }
        }
        columnsItem.submenu = columnsMenu
        menu.addItem(columnsItem)

        menu.addItem(.separator())
        let toggleView = NSMenuItem(title: state.viewMode == .list ? "切换为图标视图" : "切换为列表视图",
                                    action: nil, keyEquivalent: "")
        if let toggleViewMode = actions.toggleViewMode {
            let box = FFMenuActionBox { _ in toggleViewMode() }
            toggleView.ffRetain(box)
            toggleView.target = box
            toggleView.action = #selector(FFMenuActionBox.fire(_:))
        } else {
            toggleView.isEnabled = false
        }
        menu.addItem(toggleView)

        let lockItem = NSMenuItem(title: state.isLocked ? "取消锁定卡片" : "锁定卡片",
                                  action: nil, keyEquivalent: "")
        lockItem.state = state.isLocked ? .on : .off
        if let toggleLock = actions.toggleLock {
            let box = FFMenuActionBox { _ in toggleLock() }
            lockItem.ffRetain(box)
            lockItem.target = box
            lockItem.action = #selector(FFMenuActionBox.fire(_:))
        } else {
            lockItem.isHidden = true
        }
        menu.addItem(lockItem)

        menu.addItem(.separator())
        let refreshItem = NSMenuItem(title: "刷新", action: nil, keyEquivalent: "")
        if let refresh = actions.refresh {
            let box = FFMenuActionBox { _ in refresh() }
            refreshItem.ffRetain(box)
            refreshItem.target = box
            refreshItem.action = #selector(FFMenuActionBox.fire(_:))
        } else {
            refreshItem.isEnabled = false
        }
        menu.addItem(refreshItem)
        return menu
    }

    /// 四个显示开关（隐藏文件 / 文件标签 / 文件后缀 / 系统文件）。
    static func appendDisplayToggles(to menu: NSMenu, actions: FFFolderMenuActions) {
        let entries: [(String, String, (() -> Void)?)] = [
            ("显示隐藏文件", "showHiddenFiles", actions.toggleHiddenFiles),
            ("显示文件标签", "showFileTags", actions.toggleFileTags),
            ("显示文件后缀", "showFileExtensions", actions.toggleFileExtensions),
            ("显示系统文件", "showSystemFiles", actions.toggleSystemFiles),
        ]
        for (title, key, handler) in entries {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = key
            item.state = Self.toggleIsOn(key: key) ? .on : .off
            if let handler {
                let box = FFMenuActionBox { _ in handler() }
                item.ffRetain(box)
                item.target = box
                item.action = #selector(FFMenuActionBox.fire(_:))
            } else {
                item.isEnabled = false
            }
            menu.addItem(item)
        }
    }

    /// 显示开关的当前值（读强类型 Defaults，与旧键名逐字相同）。
    static func toggleIsOn(key: String) -> Bool {
        switch key {
        case "showHiddenFiles": return Defaults[.showHiddenFiles]
        case "showFileTags": return Defaults[.showFileTags]
        case "showFileExtensions": return Defaults[.showFileExtensions]
        case "showSystemFiles": return Defaults[.showSystemFiles]
        default: return false
        }
    }

    private static func rebind(_ menu: NSMenu, to handler: @escaping (NSMenuItem) -> Void) {
        for item in menu.items {
            guard item.isSeparatorItem == false else { continue }
            if let raw = item.representedObject as? String, raw == FFListColumnMenu.lockToken {
                // 锁定列这一项由 FFListColumnMenu 内部直接改状态，不需要外部闭包。
                continue
            }
            let box = FFMenuActionBox(handler)
            item.ffRetain(box)
            item.target = box
            item.action = #selector(FFMenuActionBox.fire(_:))
        }
    }
}

private var ffMenuActionBoxKey: UInt8 = 0

extension NSMenuItem {
    /// `NSMenuItem.target` 是 weak，桥对象必须由菜单项自己持有，否则菜单一弹出就释放。
    func ffRetain(_ box: FFMenuActionBox) {
        objc_setAssociatedObject(self, &ffMenuActionBoxKey, box, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}
