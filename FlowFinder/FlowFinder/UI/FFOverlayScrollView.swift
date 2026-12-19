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
/// P1-4：非 final —— 列表专用子类 `FFListScrollView`（FileListView.swift）在卡片接管态
/// 覆写 `scrollWheel` 把横向双指滑动让给舞台翻卡；本类自身行为不变。
class FFOverlayScrollView: NSScrollView {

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

    // MARK: - W8-6（P0 · FB-011）：横向滚动条归底

    /// 竖向滚动条底边需要避让的高度（底坞 / 操作条）。
    ///
    /// **W8-6 的语义边界**：
    ///   · `contentInsets.bottom` —— 让**内容**不被底坞盖住（仍然是整段避让）；
    ///   · `verticalScrollerBottomInset` —— 只让**竖滚动条**缩短，避开底坞；
    ///   · **横向滚动条不避让** —— 它必须紧贴卡片最底边（底坞之下）。
    ///
    /// 旧实现把 `scrollerInsets.bottom` 一起设成避让高度，结果横向滚动条被顶到底坞
    /// 上方浮着，读作「卡里卡着一条滑轨」。
    var verticalScrollerBottomInset: CGFloat = 0 {
        didSet {
            guard oldValue != verticalScrollerBottomInset else { return }
            tile()
        }
    }

    /// 重排两条滚动条：横向恒贴底边，竖向底部让开 `verticalScrollerBottomInset`。
    override func tile() {
        super.tile()
        let inset = max(0, verticalScrollerBottomInset)
        // **W9-1.1（P0）**：`NSScrollView.isFlipped == true` —— 原点在**左上角**。
        //
        // 旧实现写死 `origin.y = 0`（横向）与 `origin.y = inset`（竖向），那是按
        // 「非翻转、原点在左下」的坐标假设写的，于是：
        //   · 横向滚动条被画到卡片**最顶部**（压住表头）；
        //   · 竖向滚动条从顶部往下推，底端反而没避开底坞。
        // 现在按 `isFlipped` 分支处理，两种坐标系都正确。
        if let horizontal = horizontalScroller, !horizontal.isHidden {
            var hFrame = horizontal.frame
            hFrame.origin.y = isFlipped ? max(0, bounds.height - hFrame.height) : 0
            horizontal.frame = hFrame
        }
        if inset > 0, let vertical = verticalScroller, !vertical.isHidden {
            var vFrame = vertical.frame
            let newHeight = max(0, vFrame.height - inset)
            if isFlipped {
                // 翻转坐标：原点在顶部，缩短高度即让底边抬起 —— 不动 origin.y。
                vFrame.size.height = newHeight
            } else {
                // 非翻转：原点在底部，缩短高度时要同步上移原点。
                vFrame.origin.y += (vFrame.height - newHeight)
                vFrame.size.height = newHeight
            }
            vertical.frame = vFrame
        }
    }

    // MARK: - 测试钩子

    /// 测试钩子：两条滚动条的真实 frame。
    var horizontalScrollerFrameForTesting: NSRect? { horizontalScroller?.frame }
    var verticalScrollerFrameForTesting: NSRect? { verticalScroller?.frame }

    /// 真实生效的样式（用于断言「写 .legacy 也改不动」）。
    var effectiveScrollerStyleForTesting: NSScroller.Style { scrollerStyle }
    var drawsBackgroundForTesting: Bool { drawsBackground }
}