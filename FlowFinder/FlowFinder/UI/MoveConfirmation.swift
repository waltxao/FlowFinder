import AppKit
import SwiftUI

/// 批次 1 B1-05：移动前确认。
/// 删除确认走既有 DeleteConfirmDialog；这里只负责「移动到另一目录」。
///
/// Wave 4A · W4A-3.1：外壳换成 L1 液态玻璃弹窗。
///
/// 为什么保留**同步**签名：4 个调用点（列表拖放、药丸拖放、冲突计划、菜单移动）
/// 都写成 `guard confirm(...) else { return }` 的同步流。改成 async 会把这四处
/// 全部改成回调嵌套，收益为零、风险不小。
///
/// 实现方式：`NSApp.runModal(for:)` 承载一个**独立玻璃面板**。
/// 这不是退回 `NSAlert` —— `NSAlert` 的模态外观由系统决定（无法做玻璃、无法订强调色），
/// 这里跑的是我们自己的 SwiftUI 视图，只是借系统模态循环来做同步等待。
/// 测试期走 `FFGlassDialogPresenter.testInterceptor`，不进模态循环。
enum MoveConfirmation {

    static func shouldAsk(enabled: Bool, isMove: Bool) -> Bool {
        enabled && isMove
    }

    static func message(count: Int, destinationName: String) -> String {
        "将 \(count) 个项目移动到「\(destinationName)」？可用 ⌘Z 撤销。"
    }

    /// 返回 true 表示继续移动；false 表示用户取消。
    ///
    /// `@MainActor`：弹窗与模态循环都必须在主线程。4 个调用点全部来自 AppKit 事件回调
    /// （拖放 / 菜单 / 药丸拖放），天然在主线程，因此这个标注不会把调用方逼进 async。
    @MainActor
    @discardableResult
    static func confirmSynchronously(count: Int, destination: String, window: NSWindow?) -> Bool {
        guard count > 0 else { return true }
        let name = (destination as NSString).lastPathComponent

        var model = FFGlassDialogModel(
            title: "确认移动",
            message: message(count: count, destinationName: name),
            iconSymbol: "arrow.right.circle.fill")
        model.blocksScrimDismiss = false
        model.buttons = [
            .cancel { },
            .primary("移动") { },
        ]

        // 测试模式：拦截器直接给答案，不进模态循环（否则 xctest 会卡住）。
        if let interceptor = FFGlassDialogPresenter.shared.testInterceptor {
            return interceptor(model, .window) == 1
        }

        // 有主窗时把面板居中到主窗（视觉上仍在窗口内），没有就屏幕居中。
        let panel = FFGlassModalPanel(model: model)
        if let window {
            let frame = window.frame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                         y: frame.midY - size.height / 2))
        }
        // W4B-0.2：按按钮下标判断（0 = 取消，1 = 移动）。
        return FFGlassModalResult.buttonIndex(from: NSApp.runModal(for: panel)) == 1
    }
}