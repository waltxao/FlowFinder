import AppKit
import SwiftUI

/// Wave 4A · W4A-1.1：**独立液态玻璃模态面板**。
///
/// 用于两处「确实需要同步等待」或「没有主窗」的场景：
///   · `MoveConfirmation.confirmSynchronously`（4 个同步调用点）；
///   · `AppDelegate` 启动期致命错误 / 多实例检测（那时还没有主窗）。
///
/// 与 `NSAlert` 的差别：外观完全由我们的 SwiftUI 视图决定（玻璃、强调色订阅、
/// 内凹井、胶囊按钮全部生效）；只借 `NSApp.runModal(for:)` 提供的模态等待语义。
///
/// 刻意**不加** `@MainActor`：`NSPanel` 的初始化本身要求主线程，
/// 但调用点（`AppDelegate` 的异常处理闭包、`MoveConfirmation`）已经处在 AppKit 主线程路径上，
/// 加标注只会把这些调用方拖进隔离链。真正的线程约束由「谁来构造它」保证。
final class FFGlassModalPanel: NSPanel {

    private var hosting: NSHostingView<AnyView>?
    private weak var attachedParentWindow: NSWindow?
    /// 用户点了第几枚按钮（0 起）；`nil` = 被 Esc 取消。
    ///
    /// **W4B-0.2 修复的 P0 缺陷**：旧实现把返回值硬编码成「index 1 → 第一枚、其它 → 第二枚」，
    /// 于是「点第一枚按钮」回的是第二枚的 code、「点第二枚」回的是第一枚，**全部写反**。
    /// 后果：AppDelegate 点「重启」反而退出、点「退出」反而重启；多实例点「继续打开」直接杀进程。
    /// 现在直接把按钮下标写进 `rawValue`，调用方按 `rawValue` 判断，1 钮 / 2 钮 / 3 钮一律正确。
    private(set) var selectedButtonIndex: Int?

    /// 阴影安全边（与 `FFGlassPopoverPanel` 对齐，确保 `.ffElevationShadow(.floating)` 无硬边裁切）。
    static let shadowInset: CGFloat = 30

    init(model: FFGlassDialogModel) {
        let inset = Self.shadowInset
        super.init(contentRect: NSRect(x: 0, y: 0, width: model.width + inset * 2, height: 160 + inset * 2),
                   styleMask: [.borderless, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // 阴影由 FFGlassDialog 侧 `.ffElevationShadow` 绘制，避免矩形窗影硬边
        level = .modalPanel
        isMovableByWindowBackground = true
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]

        let view = FFGlassDialog(model: model) { [weak self] index in
            self?.selectedButtonIndex = index
            // 直接透传下标：0 = 第一枚，1 = 第二枚，2 = 第三枚。
            // 不再做任何 first/second 的映射 —— 那个映射正是写反的根源。
            NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: index ?? -1))
            self?.orderOut(nil)
        }
        let host = NSHostingView(rootView: AnyView(view))
        host.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: model.width + inset * 2, height: 160 + inset * 2))
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: inset),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -inset),
            host.topAnchor.constraint(equalTo: container.topAnchor, constant: inset),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -inset),
        ])
        contentView = container
        hosting = host

        // **W4B-0.2 修复的高度截断**：旧实现固定 200pt，长异常堆栈被直接裁掉。
        // 用 `fittingSize` 让 SwiftUI 自己算需要多高，再夹一个下限（160）防极端内容塌成一条。
        let fit = host.fittingSize
        let height = max(160, ceil(fit.height))
        setContentSize(NSSize(width: model.width + inset * 2, height: height + inset * 2))
        center()
    }

    override var canBecomeKey: Bool { true }

    override func orderFront(_ sender: Any?) {
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow,
           parent !== self, parent.isVisible, parent.isOnActiveSpace {
            parent.addChildWindow(self, ordered: .above)
            attachedParentWindow = parent
        }
        super.orderFront(sender)
    }

    override func orderOut(_ sender: Any?) {
        if let parent = attachedParentWindow {
            parent.removeChildWindow(self)
            attachedParentWindow = nil
        }
        super.orderOut(sender)
    }

    deinit {
        if let parent = attachedParentWindow { parent.removeChildWindow(self) }
    }

    override func cancelOperation(_ sender: Any?) {
        selectedButtonIndex = nil
        NSApp.stopModal(withCode: NSApplication.ModalResponse(rawValue: -1))
        orderOut(nil)
    }
}

/// 把 `runModal(for:)` 的返回值翻译成按钮下标（纯函数，便于单测）。
///
/// 与 `FFGlassModalPanel` 的写入侧成对：写入 `rawValue: index`，读回 `rawValue`。
enum FFGlassModalResult {
    /// 被 Esc 取消。
    static let cancelled = -1

    static func buttonIndex(from response: NSApplication.ModalResponse) -> Int? {
        response.rawValue >= 0 ? response.rawValue : nil
    }
}
