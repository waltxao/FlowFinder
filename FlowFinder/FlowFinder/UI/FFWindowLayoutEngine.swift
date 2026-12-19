import AppKit
import CoreGraphics

/// Chromium `ScopedCAActionDisabler` 同款：一个作用域内关闭所有隐式图层动画。
final class ScopedCAActionDisabler {
    private var ended = false
    init() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
    }
    func commit() {
        guard !ended else { return }
        ended = true
        CATransaction.commit()
    }
    deinit { commit() }
}

/// 单源窗口几何引擎（对齐 Chromium `NativeWidgetNSWindowBridge::OnLiveResizeToFrame`）。
/// 输入一次窗口内容矩形与当前 chrome 状态，输出 sidebar/stage/cardInsets/deckVisibleWidth。
struct FFWindowLayoutEngine {
    struct Input: Equatable {
        var windowContentBounds: NSRect
        var sidebarVisible: Bool
        var sidebarWidth: CGFloat
        var topBarHeight: CGFloat
        var dockVisible: Bool
        var dockHeight: CGFloat
    }

    struct Output: Equatable {
        var sidebarFrame: NSRect
        var stageFrame: NSRect
        var cardInsets: NSEdgeInsets
        var deckVisibleWidth: CGFloat

        static func == (lhs: Output, rhs: Output) -> Bool {
            lhs.sidebarFrame == rhs.sidebarFrame
                && lhs.stageFrame == rhs.stageFrame
                && lhs.cardInsets.top == rhs.cardInsets.top
                && lhs.cardInsets.left == rhs.cardInsets.left
                && lhs.cardInsets.bottom == rhs.cardInsets.bottom
                && lhs.cardInsets.right == rhs.cardInsets.right
                && lhs.deckVisibleWidth == rhs.deckVisibleWidth
        }
    }

    static let windowEdgeInset: CGFloat = FFSidebarMetrics.windowEdgeInset
    static let cardGap: CGFloat = FFSidebarMetrics.cardGap
    static let topBarGap: CGFloat = 8
    static let bottomInset: CGFloat = 12

    static func compute(_ input: Input) -> Output {
        let bounds = input.windowContentBounds
        let contentW = max(0, bounds.width)
        let contentH = max(0, bounds.height)
        let topInset = max(0, input.topBarHeight) + topBarGap
        let sideWidth = input.sidebarVisible
            ? min(max(0, input.sidebarWidth), max(0, contentW - windowEdgeInset * 2))
            : 0
        let paneHeight = max(0, contentH - topInset - bottomInset)
        let sidebarFrame = NSRect(x: bounds.minX + windowEdgeInset,
                                  y: bounds.minY + bottomInset,
                                  width: sideWidth,
                                  height: paneHeight)
        let stageX = input.sidebarVisible
            ? sidebarFrame.maxX + cardGap
            : bounds.minX + windowEdgeInset
        let stageWidth = max(0, bounds.maxX - windowEdgeInset - stageX)
        let stageFrame = NSRect(x: stageX,
                                y: bounds.minY + bottomInset,
                                width: stageWidth,
                                height: paneHeight)
        let top = topInset
        let left = stageX - bounds.minX
        let right = windowEdgeInset
        let bottom = bottomInset + (input.dockVisible ? max(0, input.dockHeight) : 0)
        return Output(sidebarFrame: sidebarFrame,
                      stageFrame: stageFrame,
                      cardInsets: NSEdgeInsets(top: top, left: left, bottom: bottom, right: right),
                      deckVisibleWidth: stageWidth)
    }
}
