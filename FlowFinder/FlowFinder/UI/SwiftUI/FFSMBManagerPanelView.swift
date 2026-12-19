import SwiftUI
import AppKit

// MARK: - N07（2026-12-02）· 把 AppKit 的 SMBManagerPanel 嵌进 SwiftUI 设置卡
//
// 为什么需要它：设置页重写成 SwiftUI 后，「网络存储」分区只剩「默认域 + 自动重连」
// 两个开关，已连接服务器列表和「添加服务器」按钮留在旧 AppKit 设置页里，
// 用户点齿轮进新设置卡就再也看不到自己的挂载。这里用 NSViewRepresentable
// 原样复用那个面板（不重写一份列表逻辑），保证两处口径与行为完全一致。
struct FFSMBManagerPanelView: NSViewRepresentable {

    /// 面板没有 intrinsic size，必须由外部给高度；220 是旧设置页沿用的下限。
    static let minHeight: CGFloat = 220

    func makeNSView(context: Context) -> SMBManagerPanel {
        let panel = SMBManagerPanel(frame: .zero)
        panel.translatesAutoresizingMaskIntoConstraints = false
        // Plan 10C · T4：嵌进 `settingsGroup("SMB 网络共享")` 时由外层子卡提供标题与
        // 10pt 内边距，面板自己的 15pt 标题与 20pt 外边距必须让位 —— 这是两张子卡
        // 「左右边线 / 圆角 / 背景层次完全对齐」的唯一做法（旧实现在这里缩进 20pt）。
        panel.showsOwnHeader = false
        panel.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minHeight).isActive = true
        return panel
    }

    func updateNSView(_ nsView: SMBManagerPanel, context: Context) {}
}
