import AppKit

/// v0.8.1 Task 3.2 · 7 场景动态右键菜单构建器（架构文档 §7.4 :376-412、设计系统「定稿全场景动态右键菜单规范」）。
///
/// 本文件是「哪个场景出现哪些项」的唯一真源：
/// - `Titles` 集中全部会出现在菜单里的文案，生产代码引用常量而不是字面量，
///   这样「在新卡片中打开」改名时不会漏掉某处（旧文案 `在新标签页中打开` 已在本版作废）；
/// - `items(for:)` 返回按分组排好序的项描述（纯数据，可直接单测）；
/// - `build(context:target:tagsSubmenu:)` 用项描述生成真正的 `NSMenu`。
///
/// 四条硬护栏由 `FFContextMenuGuardrails` 持有，本文件只在构建时执行它们：
/// ① 撤销 / 重做永不进任何右键菜单首位；② 「显示简介」keyEquivalent 恒为空；
/// ③ 「批量重命名…」仅在 ≥2 且全非目录时启用；④ 一律用「在新卡片中打开」。
enum FFDynamicContextMenuBuilder {

    // MARK: - 文案单一真源

    /// 会出现在右键菜单里的固定文案。
    enum Titles {
        static let open = "打开"
        /// T01（Plan 07）：紧跟「打开」的二级子菜单，列出可打开该文件的全部应用。
        /// 绝不放首位 —— C-01 契约钉死首位是「打开」。
        static let openWith = "打开方式"
        static let openInNewCard = FFContextMenuGuardrails.openInNewCardTitle
        static let previewInCard = "在卡片中预览与编辑"
        static let copy = "复制"
        static let cut = "剪切"
        static let paste = "粘贴"
        /// T02（Plan 07）：在当前目录生成副本（Finder ⌘D）。与「复制」（写剪贴板）明确区分。
        static let duplicate = FFNaming.makeDuplicateTitle
        /// T03（Plan 07）：按住 ⌥ 时原地替换「粘贴」的移动粘贴（⌥⌘V）。
        static let movePaste = "将项目移到这里"
        static let copyPath = "拷贝路径"
        /// N06（2026-12-02）：由平铺项改为二级子菜单的父项 —— 子项是卡池里每一张
        /// 可写目录卡 + 「选择其他文件夹…」。父项自身不再直接搬运（点击只展开）。
        static let moveToOtherPane = "移动到"
        static let copyToOtherPane = "复制到"
        /// 子菜单里的「另一面板」一项（保持旧语义：直接落到对侧那张卡）。
        static let moveToOtherPaneItem = "另一面板"
        static let copyToOtherPaneItem = "另一面板"
        static let openInOtherPane = "在对侧面板打开"
        static let addToDropStack = "放入暂存篮"
        static let rename = "重命名"
        /// T04（Plan 07）：压缩与解压三入口。
        static let compressToZip = "压缩为 ZIP"
        static let extractHere = "解压到此处"
        static let extractToFolder = "解压到文件夹"
        /// T05（Plan 07）：系统原生共享面板（含隔空投送）。
        static let share = "共享…"
        /// T08（Plan 07）：在访达中定位；与面包屑「在访达中打开」语义不同（那个是打开目录本身）。
        static let revealInFinderSelecting = "在访达中显示"
        /// T08（Plan 07）：与面包屑「在终端中打开」（系统终端）明确区分。
        static let openInBuiltInTerminal = "在内置终端中打开"
        /// T10（Plan 07）：软链接与 Alias。
        static let makeAlias = "制作替身"
        static let showOriginal = "显示原身"
        static let batchRename = FFNaming.batchRenameTitle
        static let moveToTrash = FFNaming.moveToTrashBase
        static let newFolder = "新建文件夹"
        /// T06（Plan 07）：目录空白区「新建空白文件 ▸」（TXT / Markdown / 自定义）。
        static let newBlankFile = "新建空白文件"
        static let folderFromSelection = "用所选项目新建文件夹"
        static let addToFavorites = "添加到我的收藏"
        static let tags = "标签"
        static let autoTag = "按类型自动打标签"
        static let duplicateScan = FFNaming.duplicateScanBase
        static let batchOrganize = FFNaming.batchOrganizeBase
        // R1/T8：菜单标题去 Emoji（图标由菜单项 image 提供）。
        static let quickOrganize = "快捷整理"
        static let showInfo = "显示简介"
        static let openTerminalHere = "在此打开内置终端"
        static let toggleHiddenFiles = "显示/隐藏点文件"
        static let pastePathJump = "粘贴路径跳转"
        static let revealInFinder = "在访达中打开"
        static let openInTerminal = "在终端中打开"
        static let slideToCard = "滑至此卡片"
        static let lockToLeft = "锁定固定到左侧"
        static let unlockFromLeft = "取消左侧锁定"
        static let detachCard = "拆分为独立单栏窗口"
        static let closeCard = "关闭卡片"
        static let reopenClosedCard = "重新打开关闭的卡片"
        static let removeFromSidebar = "从边栏中移除"
        static let openInNewWindow = "在新窗口中打开"
        static let moveUp = "上移"
        static let moveDown = "下移"
        static let eject = "推出"
        static let editTagColor = "编辑颜色…"
        static let manageTags = "管理标签…"
        static let deleteTag = "删除标签"
        static let editCondition = "编辑条件…"
        static let renameItem = "重命名…"
        static let deleteItem = "删除…"
        static let revealInFinderShort = "在 Finder 中显示"
        static let flushDropStack = "全部迁入焦点卡"
        static let zipDropStack = "打包为 ZIP"
        static let clearDropStack = "清空"
    }

    // MARK: - 项描述

    /// 菜单项的角色（决定构建时怎么连 selector）。
    enum Role: Equatable {
        /// 普通命令项。
        case command
        /// 分隔线。
        case separator
        /// 子菜单容器（标签 / 组）。
        case submenu
    }

    /// 一个菜单项的纯数据描述。
    struct Item: Equatable {
        let title: String
        var keyEquivalent: String = ""
        var role: Role = .command
        /// 依赖选中态才有意义的项（无选中时由调用方隐藏）。
        var requiresSelection: Bool = false
        /// 只在选中单个文本类文件时出现。
        var requiresTextFile: Bool = false
        /// 只在选中单个文件夹时出现。
        var requiresSingleFolder: Bool = false
        /// 危险操作（红色文字）。
        var isDestructive: Bool = false

        static let sep = Item(title: "", role: .separator)
    }

    // MARK: - 7 场景菜单骨架

    /// 返回某场景的菜单骨架（含分隔线）。
    ///
    /// 骨架是「该场景该有哪些项、按什么顺序」的契约，运行时再按选中态决定显隐与禁用。
    static func items(for context: FFHitTestContext) -> [Item] {
        switch context {
        case .paneSelection:
            return [
                Item(title: Titles.open),
                Item(title: Titles.openWith, role: .submenu),
                Item(title: Titles.openInNewCard, requiresSingleFolder: true),
                Item.sep,
                Item(title: Titles.previewInCard, requiresTextFile: true),
                Item(title: Titles.copy, keyEquivalent: "c", requiresSelection: true),
                Item(title: Titles.cut, keyEquivalent: "x", requiresSelection: true),
                Item(title: Titles.paste, keyEquivalent: "v"),
                Item(title: Titles.movePaste, keyEquivalent: "v"),
                Item(title: Titles.duplicate, keyEquivalent: "d", requiresSelection: true),
                Item(title: Titles.copyPath, requiresSelection: true),
                Item.sep,
                Item(title: Titles.moveToOtherPane, requiresSelection: true),
                Item(title: Titles.copyToOtherPane, requiresSelection: true),
                Item(title: Titles.openInOtherPane, requiresSingleFolder: true),
                Item(title: Titles.revealInFinderSelecting, requiresSelection: true),
                Item(title: Titles.openInBuiltInTerminal, requiresSingleFolder: true),
                Item(title: Titles.addToDropStack, requiresSelection: true),
                Item(title: Titles.share, requiresSelection: true),
                Item.sep,
                Item(title: Titles.rename, requiresSelection: true),
                Item(title: Titles.makeAlias, requiresSelection: true),
                Item(title: Titles.showOriginal, requiresSelection: true),
                Item(title: Titles.batchRename, requiresSelection: true),
                Item(title: Titles.moveToTrash, keyEquivalent: "\u{7F}", requiresSelection: true, isDestructive: true),
                Item.sep,
                Item(title: Titles.newFolder, keyEquivalent: "n"),
                Item(title: Titles.folderFromSelection, requiresSelection: true),
                Item(title: Titles.compressToZip, requiresSelection: true),
                Item(title: Titles.extractHere),
                Item(title: Titles.extractToFolder),
                Item.sep,
                Item(title: Titles.addToFavorites, requiresSelection: true),
                Item(title: Titles.tags, role: .submenu, requiresSelection: true),
                Item(title: Titles.autoTag, requiresSelection: true),
                Item(title: Titles.duplicateScan),
                Item(title: Titles.batchOrganize),
                Item(title: Titles.quickOrganize, requiresSelection: true),
                Item.sep,
                Item(title: Titles.showInfo),
            ]
        case .paneEmptyCanvas:
            // 隐藏文件专属组（组 1/3/4）：不得出现删除 / 重命名 / 跨栏搬运单文件项。
            return [
                Item(title: Titles.paste, keyEquivalent: "v"),
                Item(title: Titles.newFolder, keyEquivalent: "n"),
                Item(title: Titles.newBlankFile, role: .submenu),
                Item(title: Titles.openTerminalHere),
                Item(title: Titles.toggleHiddenFiles),
                Item.sep,
                Item(title: Titles.autoTag),
                Item(title: Titles.duplicateScan),
                Item(title: Titles.batchOrganize),
                Item(title: Titles.quickOrganize),
                Item.sep,
                Item(title: Titles.showInfo),
            ]
        case .breadcrumbBar:
            // 仅路径级操作。
            return [
                Item(title: Titles.copyPath),
                Item(title: Titles.pastePathJump),
                Item.sep,
                Item(title: Titles.revealInFinder),
                Item(title: Titles.openInTerminal),
            ]
        case .topbarCardPill:
            // 禁止出现文件级操作。
            return [
                Item(title: Titles.slideToCard),
                Item(title: Titles.lockToLeft),
                Item(title: Titles.unlockFromLeft),
                Item.sep,
                Item(title: Titles.detachCard, keyEquivalent: "d"),
                Item(title: Titles.copyPath),
                Item(title: Titles.reopenClosedCard, keyEquivalent: "t"),
                Item.sep,
                Item(title: Titles.closeCard, keyEquivalent: "w"),
            ]
        case .sidebarFavorite:
            return [
                Item(title: Titles.removeFromSidebar),
                Item.sep,
                Item(title: Titles.openInNewCard),
                Item(title: Titles.openInNewWindow),
                Item(title: Titles.showInfo),
                Item.sep,
                Item(title: Titles.moveUp),
                Item(title: Titles.moveDown),
            ]
        case .sidebarSpecial(let target):
            switch target {
            case .volume:
                return [Item(title: Titles.eject)]
            case .tag:
                return [
                    Item(title: Titles.editTagColor),
                    Item(title: Titles.manageTags),
                    Item(title: Titles.deleteTag, isDestructive: true),
                ]
            case .smartFolder:
                return [
                    Item(title: Titles.open),
                    Item(title: Titles.editCondition),
                    Item(title: Titles.renameItem),
                    Item(title: Titles.deleteItem, isDestructive: true),
                    Item.sep,
                    Item(title: Titles.revealInFinderShort),
                ]
            }
        case .dropStack:
            // 禁止出现目录浏览项。
            return [
                Item(title: Titles.flushDropStack),
                Item(title: Titles.zipDropStack),
                Item.sep,
                Item(title: Titles.clearDropStack),
            ]
        }
    }

    // MARK: - 护栏自检

    /// 骨架自检：任一场景违反四条护栏就返回违规说明（空数组 = 通过）。
    /// 生产构建与单测都调它，避免「加项时顺手把撤销塞到首位」。
    static func guardrailViolations(for context: FFHitTestContext) -> [String] {
        let skeleton = items(for: context)
        var problems: [String] = []
        let commands = skeleton.filter { $0.role == .command }
        if let first = commands.first,
           first.title == "撤销" || first.title == "重做" {
            problems.append("\(context.scenarioID) 首位不得是撤销/重做")
        }
        for item in skeleton where item.title == Titles.showInfo {
            if !item.keyEquivalent.isEmpty {
                problems.append("\(context.scenarioID) 「显示简介」不得绑快捷键")
            }
        }
        if skeleton.contains(where: { $0.title == FFContextMenuGuardrails.legacyOpenInNewTabTitle }) {
            problems.append("\(context.scenarioID) 仍使用旧文案「在新标签页中打开」")
        }
        return problems
    }

    /// 全部 7 场景的护栏自检（空 = 通过）。
    static func allGuardrailViolations() -> [String] {
        let contexts: [FFHitTestContext] = [
            .paneSelection(urls: [], hasOppositePane: true),
            .paneEmptyCanvas(folderURL: URL(fileURLWithPath: "/tmp")),
            .breadcrumbBar(folderURL: URL(fileURLWithPath: "/tmp")),
            .topbarCardPill(cardIndex: 0),
            .sidebarFavorite(itemIndex: 0, total: 1, isBroken: false),
            .sidebarSpecial(.volume(name: FFVolumeDisplayName.root)),
            .dropStack(itemCount: 0),
        ]
        return contexts.flatMap { guardrailViolations(for: $0) }
    }

    // MARK: - 构建

    /// 用骨架生成真正的 NSMenu。
    ///
    /// - Parameters:
    ///   - context: 命中场景。
    ///   - target: 接收 action 的对象（需实现对应 selector）。
    ///   - actionProvider: 文案 → selector；返回 nil 的项会被跳过（场景里尚未接线的能力不出现假菜单项）。
    ///   - tagsSubmenu: 「标签」子菜单。
    static func build(context: FFHitTestContext,
                      target: AnyObject,
                      actionProvider: (String) -> Selector?,
                      tagsSubmenu: NSMenu? = nil) -> NSMenu {
        let menu = NSMenu()
        for item in items(for: context) {
            if item.role == .separator {
                menu.addItem(.separator())
                continue
            }
            guard let selector = actionProvider(item.title) else { continue }
            let menuItem = menu.addItem(withTitle: item.title,
                                        action: selector,
                                        keyEquivalent: item.keyEquivalent)
            menuItem.target = target
            if !item.keyEquivalent.isEmpty {
                // 新建文件夹与拆窗沿用访达式 ⇧⌘ 组合，其余单字母都走 ⌘。
                menuItem.keyEquivalentModifierMask = (item.keyEquivalent == "n" || item.keyEquivalent == "t")
                    ? [.command, .shift]
                    : .command
            }
            if item.isDestructive {
                menuItem.attributedTitle = NSAttributedString(
                    string: item.title,
                    attributes: [.foregroundColor: NSColor.systemRed])
            }
            if item.title == Titles.tags, let tagsSubmenu {
                menuItem.submenu = tagsSubmenu
            }
        }
        return menu
    }

    // MARK: - 文本类文件判定

    /// 可「在卡片中预览与编辑」的扩展名（Task 4.4 会把编辑能力接进卡片；本 Task 先给入口）。
    static let editableTextExtensions: Set<String> = [
        "txt", "md", "markdown", "json", "xml", "yml", "yaml", "html", "htm",
        "css", "js", "ts", "swift", "py", "rb", "go", "rs", "sh", "toml", "ini", "csv",
    ]

    /// 单个文本类文件才显示「在卡片中预览与编辑」。
    static func showsPreviewInCard(for urls: [URL]) -> Bool {
        guard urls.count == 1, let only = urls.first, !only.hasDirectoryPath else { return false }
        return editableTextExtensions.contains(only.pathExtension.lowercased())
    }
}