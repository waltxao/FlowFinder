import AppKit

/// v0.8.1 Task 1.3：卡片拆窗工厂。
///
/// 拆窗的唯一入口：把一张卡片会话搬进独立单栏窗口，并继承源窗口的可继承设置。
/// 三条触发路径（拖出 >36pt / 药丸右键菜单 / 未来快捷键）都走这里，
/// 避免三处各写一份「建窗口 + 注入标签 + 注册 + 定位」。
enum FFWindowFactory {

    /// 可继承设置：只继承窗口级观感与布局开关。
    /// 卡片自身的路径 / 排序 / 视图形态由 PaneState 快照随会话一起搬走，不在这里复制。
    struct InheritedSettings: Equatable {
        var sidebarVisible: Bool
        var frameSize: NSSize?

        init(sidebarVisible: Bool = true, frameSize: NSSize? = nil) {
            self.sidebarVisible = sidebarVisible
            self.frameSize = frameSize
        }
    }

    /// 从某个窗口收集可继承设置。
    static func settings(from host: MainWindowController) -> InheritedSettings {
        InheritedSettings(sidebarVisible: host.isSidebarVisible,
                          frameSize: host.window?.frame.size)
    }

    /// 建一个独立单栏窗口并注入会话；调用方负责 showWindow。
    @discardableResult
    static func makeDetachedWindow(session: PaneTabSession,
                                   settings: InheritedSettings,
                                   at screenPoint: NSPoint? = nil) -> MainWindowController {
        // 自检必须关掉：派生窗口若再跑拖拽自检，会无限递归创建窗口。
        let controller = MainWindowController(startsWithSinglePane: true,
                                              showImmediately: false,
                                              runsSelfTests: false,
                                              skipInitialDirectories: true)
        controller.leftTabsStore?.replaceAll([session])
        controller.refreshTabStrip(side: .left)
        // 独立单卡窗始终收起侧边栏，让单卡占据完整 Card Deck 舞台。
        controller.setSidebarVisible(false, animated: false)
        if let size = settings.frameSize, let window = controller.window {
            var frame = window.frame
            frame.size = size
            window.setFrame(frame, display: false)
        }
        if let point = screenPoint, let window = controller.window {
            window.setFrameOrigin(NSPoint(x: point.x - 60, y: point.y - 60))
        }
        controller.loadActiveTab(side: .left)
        controller.syncDeckCards()
        controller.relayoutCardDeck()
        controller.applyDeckTakeover()
        controller.refreshPillRail()
        // D04：标记为「拆出来的单栏窗」。只有它会在拖动结束时探测是否落进
        // 别的窗口的吸附命中区（普通新窗口拖过去不该被吞掉）。
        controller.isDetachedWindow = true
        (NSApp.delegate as? AppDelegate)?.registerWindowController(controller)
        controller.prepareForInitialDisplay()
        FFDebug.log("[CARDDETACH] 卡片拆出独立单栏窗 title=\(session.title)")
        return controller
    }
}
