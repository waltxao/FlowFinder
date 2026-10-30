import AppKit

/// B1：工具标签的打开/复用/落栏（设置与标签管理；其余工具页随 B5/B3 接入）。
extension MainWindowController {
    @discardableResult
    func openToolTab(_ tool: FFToolTabID) -> Bool {
        switch tool {
        case .settings:
            return openSettingsToolTab()
        case .tagManager:
            return openTagManagerToolTab()
        default:
            return false
        }
    }

    private func paneContents() -> [PaneSide: [FFTabContent]] {
        [.left: leftTabsStore?.tabs.map(\.content) ?? [],
         .right: rightTabsStore?.tabs.map(\.content) ?? []]
    }

    private func openSettingsToolTab() -> Bool {
        let placement = FFToolTabPlacementPolicy.placement(
            tool: .settings,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .settings }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFSettingsToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addSettingsTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            // 策略给的是「从哪一侧拆」，工具页落在另一侧。
            return addSettingsTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addSettingsTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: PaneState())
        session.content = .tool(.settings)
        store.add(session)
        FFSettingsToolPage.shared.attach(to: host)
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    private func leaveSinglePaneMode() {
        guard isSinglePaneMode else { return }
        isSinglePaneMode = false
        UserDefaults.standard.set(false, forKey: Self.singlePaneModeKey)
        applyPaneMode()
    }

    // MARK: - 标签管理（B3 Task 6）

    private func openTagManagerToolTab() -> Bool {
        // 入口（设置 / 侧栏）可先设置 pendingSection；无论新建还是聚焦都先应用分段。
        FFTagManagerToolPage.shared.applyPendingSection()
        FFDebug.log("[TAGMGR] openTagManagerToolTab active=\(activePane) single=\(isSinglePaneMode) contents=\(paneContents().mapValues { $0.count })")

        let placement = FFToolTabPlacementPolicy.placement(
            tool: .tagManager,
            activePane: activePane,
            contents: paneContents(),
            isSinglePane: isSinglePaneMode)

        switch placement {
        case .existing(let side):
            if isSinglePaneMode && side != activePane {
                leaveSinglePaneMode()
            }
            guard let store = tabsStore(for: side),
                  let host = contentHost(for: side),
                  let index = store.tabs.firstIndex(where: { $0.toolID == .tagManager }) else {
                return false
            }
            let alreadyActive = store.activeIndex == index
            FFTagManagerToolPage.shared.attach(to: host)
            activatePane(side)
            if alreadyActive {
                applyActiveTabContent(side: side)
            } else {
                selectTab(side: side, index: index)
            }
            return true

        case .newInActivePane(let side), .newInOtherPane(let side):
            return addTagManagerTab(in: side)

        case .splitFromSingle(let activeSide):
            leaveSinglePaneMode()
            // 策略给的是「从哪一侧拆」，工具页落在另一侧。
            return addTagManagerTab(in: activeSide == .left ? .right : .left)
        }
    }

    private func addTagManagerTab(in side: PaneSide) -> Bool {
        guard let store = tabsStore(for: side), let host = contentHost(for: side) else { return false }
        var session = PaneTabSession(state: PaneState())
        session.content = .tool(.tagManager)
        store.add(session)
        FFTagManagerToolPage.shared.attach(to: host)
        loadActiveTab(side: side)
        activatePane(side)
        return true
    }

    /// 设置页与侧栏「管理标签…」共用的跨窗口入口。
    /// 先写 `pendingSection`，再在任一主窗口打开/聚焦标签管理工具标签。
    @discardableResult
    static func openTagManagerTabAcrossWindows(section: TagManagerSection) -> Bool {
        FFTagManagerToolPage.shared.pendingSection = section
        FFDebug.log("[TAGMGR] acrossWindows section=\(section) main=\(String(describing: NSApp.mainWindow?.windowController)) windows=\(NSApp.windows.count)")
        if let window = NSApp.mainWindow,
           let controller = window.windowController as? MainWindowController,
           controller.openToolTab(.tagManager) {
            window.makeKeyAndOrderFront(nil)
            FFDebug.log("[TAGMGR] opened in main window")
            return true
        }
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController,
                  controller.openToolTab(.tagManager) else { continue }
            window.makeKeyAndOrderFront(nil)
            FFDebug.log("[TAGMGR] opened in looping window")
            return true
        }
        FFDebug.log("[TAGMGR] failed to open")
        return false
    }

    /// 设置窗口入口的复用钩子：任一窗口已有设置标签时，激活标签而不是开窗。
    func activateExistingSettingsTab() -> Bool {
        let hasSettings = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .settings } ?? false
        }
        guard hasSettings else { return false }
        return openToolTab(.settings)
    }

    static func activateExistingSettingsTabAcrossWindows() -> Bool {
        for window in NSApp.windows {
            guard let controller = window.windowController as? MainWindowController else { continue }
            if controller.activateExistingSettingsTab() {
                window.makeKeyAndOrderFront(nil)
                return true
            }
        }
        return false
    }

    /// 标签关闭后：若所有面板都不再持有设置标签，把设置内容还给设置窗口。
    func syncSettingsPageAttachment() {
        let hasSettings = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .settings } ?? false
        }
        if !hasSettings {
            FFSettingsToolPage.shared.detach()
        }
    }

    /// 标签关闭后：若所有面板都不再持有标签管理标签，摘掉工具页内容。
    func syncTagManagerPageAttachment() {
        let hasTagManager = [leftTabsStore, rightTabsStore].contains { store in
            store?.tabs.contains { $0.toolID == .tagManager } ?? false
        }
        if !hasTagManager {
            FFTagManagerToolPage.shared.detach()
        }
    }
}
