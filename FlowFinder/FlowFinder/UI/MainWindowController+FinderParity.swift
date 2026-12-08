import AppKit

// MARK: - Plan 07 T00–T10 的窗口级出口

/// 本文件把 Plan 07 新增右键动作需要的**窗口级**能力集中在一处：
/// 撤销注册（新建空文件 / 制作替身）、内置终端直达、视图→槽位反查。
///
/// 为什么单独一个文件：`MainWindowController.swift` 已 2000+ 行，再塞十来个方法会让
/// 「谁在管什么」彻底失焦；而这些方法的共同点是「都要 windowController 才知道的事」，
/// 与具体视图无关，天然属于同一批。
extension MainWindowController {

    /// 视图实例 → 槽位（0/1/2）。用于右键动作在「三栏卡片流」下定位自己属于哪张卡。
    func slot(forPaneView view: NSView) -> Int? {
        for slot in [0, 1, 2] {
            if fileListView(slot: slot) === view || fileGridView(slot: slot) === view {
                return slot
            }
        }
        return nil
    }

    /// T08（Plan 07）：在活动面板的内置终端抽屉里打开指定目录。
    ///
    /// 复用 `setTerminalDrawerOpen(_:for:)` 的整条链（打开抽屉 → `open(at:)` → 抬底坞 →
    /// 列表 136pt 避让 → shell `cd`），这里只额外做一件事：抽屉**已经开着**时也要 `cd` ——
    /// 用户对着另一个文件夹点「在内置终端中打开」，期待的是「同一个终端切过去」，
    /// 而不是「没反应」（`setTerminalDrawerOpen` 有 `open != isTerminalOpen` 的早退）。
    func openBuiltInTerminal(atPath path: String) {
        let side = activePane
        if isTerminalOpen(side) {
            let drawer = side == .left ? leftTerminalDrawer : rightTerminalDrawer
            drawer?.syncDirectory(path)
        } else {
            setTerminalDrawerOpen(true, for: side, animated: true)
            // 抽屉刚建时 open(at:) 用的是面板当前目录；目标目录可能不同，再同步一次。
            let drawer = side == .left ? leftTerminalDrawer : rightTerminalDrawer
            drawer?.syncDirectory(path)
        }
    }

    /// T06（Plan 07）：新建空文件的 ⌘Z 撤销 —— 把刚建的空文件移入废纸篓。
    ///
    /// 为什么走废纸篓而不是 `removeItem`：项目红线是「一律进回收站、不许硬删」。
    /// 空文件被用户当场撤销时，理论上 rm 也无害，但保留同一条路径能让
    /// 「撤销后能不能恢复」的答案永远一致（Finder 里还能找回来）。
    func registerBlankFileCreationUndo(path: String) {
        let name = (path as NSString).lastPathComponent
        ffUndoManager.registerUndo(withTarget: self) { controller in
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: path),
                                               resultingItemURL: nil)
            try? CoreBridge.shared.invalidateCache(path: (path as NSString).deletingLastPathComponent)
            controller.activePaneViewModel.refresh()
        }
        ffUndoManager.setActionName("新建「\(name)」")
    }

    /// T10（Plan 07）：制作替身的 ⌘Z 撤销 —— 把刚建出来的软链接移入废纸篓。
    ///
    /// 逆序处理：多选批量建链接时按后进先出撤销，与 Finder 的多步撤销顺序一致。
    func registerSymlinkCreationUndo(paths: [String]) {
        guard !paths.isEmpty else { return }
        ffUndoManager.registerUndo(withTarget: self) { controller in
            for path in paths.reversed() {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: path),
                                                   resultingItemURL: nil)
            }
            let dirs = Set(paths.map { ($0 as NSString).deletingLastPathComponent })
            for dir in dirs { try? CoreBridge.shared.invalidateCache(path: dir) }
            controller.activePaneViewModel.refresh()
        }
        ffUndoManager.setActionName(paths.count == 1 ? "制作替身" : "制作 \(paths.count) 个替身")
    }
}