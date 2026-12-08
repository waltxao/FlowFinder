import AppKit

/// 真·悬浮滚动条容器（H05）。
///
/// 根因：`NSScrollView.scrollerStyle` 只是「偏好」。接上外接鼠标后，
/// 系统按「指针设备 = 精确输入」把滚动条切成 legacy 15pt 实底槽，
/// 于是列表右侧凭空多出一条白槽、把表头与最后一列顶开 15pt。
/// 之前每处都写 `scrollerStyle = .overlay`，但那行只在初始化那一刻有效，
/// 用户插拔鼠标（或系统偏好改成「始终显示」）之后就被覆盖回来。
///
/// 做法：子类把 `scrollerStyle` 变成只读常量 `.overlay`，系统无处可改；
/// 再覆写 `draw(_:)` 只清背景、绝不画槽，`backgroundColor` 恒透明。
final class FFOverlayScrollView: NSScrollView {

    /// 恒定悬浮样式：任何写入都被丢弃，读出来永远是 `.overlay`。
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        // 不走 self.scrollerStyle（已被锁死，写了也白写），直接钉底层属性。
        super.scrollerStyle = .overlay
        drawsBackground = false
        backgroundColor = .clear
        borderType = .noBorder
        autohidesScrollers = true
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    /// 只清背景，不画轨道槽 —— 这是「白色实底槽切断表头」的直接来源。
    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()
    }

    // MARK: - 测试钩子

    /// 真实生效的样式（用于断言「写 .legacy 也改不动」）。
    var effectiveScrollerStyleForTesting: NSScroller.Style { scrollerStyle }
    var drawsBackgroundForTesting: Bool { drawsBackground }
}