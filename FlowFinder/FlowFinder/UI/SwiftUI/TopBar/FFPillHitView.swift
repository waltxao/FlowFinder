import SwiftUI
import AppKit

/// 药丸的**透明命中层**（P4 绞杀者薄壳的核心手法）。
///
/// 视觉已经交给 SwiftUI（`FFPillRailSwiftUIView`），但「拖排 / 拖出拆窗 / 拖文件切卡 /
/// 右键菜单」这些交互在 SwiftUI 里拿不到屏幕坐标、也做不到跨窗口撕裂，
/// 硬搬到 SwiftUI 会把这些行为改坏。
///
/// 于是分层：SwiftUI 只画，本类只吃事件、不画任何东西（`draw` 留空、`isOpaque = false`），
/// 几何完全由 `FFPillRailLayout` 给定 —— 肉眼看到的药丸与可点区域永远重合。
final class FFPillHitView: NSView, FFRegionAware {

    /// 药丸必须自己声明成 .panel：顶栏是 .title，否则点击会被翻成「拖窗口」。
    var ffRegion: FFRegion { .panel }

    private(set) var spec: FFPillSpec
    private(set) var compact: Bool
    /// 拖文件悬停态（绿边表达由 SwiftUI 负责，这里只保留状态供上层读取）。
    private(set) var isDropHovered = false
    /// 鼠标是否悬停（决定是否显示 ✕，状态回传给 SwiftUI）。
    private(set) var isHovered = false

    var titleText: String { spec.title }

    var onPressChanged: ((String, Bool) -> Void)?
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onDetach: (() -> Void)?
    var onSlideTo: (() -> Void)?
    var onToggleLock: (() -> Void)?
    /// N03：三栏双锁时选中「替换 N 号锁位」。
    var onReplaceLock: ((Int) -> Void)?
    var onCopyPath: (() -> Void)?
    var onDragBegan: ((String) -> Void)?
    var onDragMoved: ((String, NSPoint) -> Void)?
    var onDragEnded: ((String, NSPoint) -> Void)?
    var onHoverActivate: ((String) -> Void)?
    var onHoverChanged: ((String, Bool) -> Void)?
    /// 右键菜单回调：菜单由轨道统一弹（越权把菜单放这里会与 SwiftUI 层级打架）。
    var onRequestContextMenu: ((FFPillHitView, NSEvent) -> Void)?
    /// N04：拖文件悬停态变化 → 上层驱动 SwiftUI 绿光高亮（禁入时画红）。
    var onDropHoverChanged: ((String, Bool) -> Void)?
    /// N04：文件真正落到药丸上 → 交给上层文件搬运管线（移动/复制、冲突弹窗、⌘Z）。
    /// 返回 true 表示已接管（系统不再画回弹动画）。
    var onDropFileURLs: ((String, [URL], Bool) -> Bool)?

    private(set) var isDragging = false
    /// F02：按下时是否落在关闭钮命中区（松手仍在区内才算关闭，否则算选卡）。
    private(set) var pressedOnClose = false
    /// F02：按压态（SwiftUI 据此做 0.97 微缩反馈）。
    private(set) var isPressed = false
    private var mouseDownScreenPoint: NSPoint?
    private var trackingAreaRef: NSTrackingArea?
    private var hoverActivateWork: DispatchWorkItem?

    init(spec: FFPillSpec, compact: Bool) {
        self.spec = spec
        self.compact = compact
        super.init(frame: .zero)
        wantsLayer = false
        registerForDraggedTypes([.fileURL])
    }

    @MainActor required dynamic init?(coder: NSCoder) {
        fatalError("FFPillHitView 不支持 IB 初始化")
    }

    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}

    /// F01：窗口非 key / 刚关完弹窗后，第一下点击必须直接生效，不再要求连点两下。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(spec newSpec: FFPillSpec, compact: Bool) {
        spec = newSpec
        self.compact = compact
    }

    func setDropHovered(_ hovered: Bool) {
        guard isDropHovered != hovered else { return }
        isDropHovered = hovered
        // N04：悬停态必须上报 —— SwiftUI 药丸据此画绿色（可放入）/ 灰色（禁入）光环。
        // 旧实现只存本地状态，视觉层永远拿不到，表现为「拖到药丸上毫无反应」。
        onDropHoverChanged?(spec.id, hovered)
    }

    /// N04：该药丸此刻能否接收文件（非目录卡 / 只读卡一律禁入）。
    var canAcceptFileDrop: Bool { spec.acceptsFileDrop }

    /// F02：关闭钮命中区（视图本地坐标）。
    ///
    /// 与 FFPillRailMath 同源：关闭钮名义 14pt、距右沿 6pt，
    /// 这里按 18x18 舒适命中区外扩，但仍以药丸右沿为界（不外溢到相邻药丸）。
    var closeHitRect: NSRect {
        let size: CGFloat = 18
        let centerX = bounds.width - FFPillRailMath.closeTrailingInset - FFPillRailMath.closeHitSize / 2
        return NSRect(x: centerX - size / 2,
                      y: bounds.midY - size / 2,
                      width: size, height: size)
    }

    /// F02：此刻关闭钮是否可见可点。
    ///
    /// 三个条件缺一不可：非紧凑态 / 该卡此刻真的能被关掉（spec.canClose，
    /// 面板只剩一张卡时为 false）/ 焦点卡或悬停才显形。
    /// 少了 canClose 这条，最后一张卡会画出一个点了没反应的 ✕。
    var isCloseHitAvailable: Bool {
        !compact && spec.canClose && (spec.isFocused || isHovered)
    }

    // MARK: - 悬停

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = trackingAreaRef { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        onHoverChanged?(spec.id, true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        onHoverChanged?(spec.id, false)
    }

    // MARK: - 点击 / 拖排

    override func mouseDown(with event: NSEvent) {
        mouseDownScreenPoint = NSEvent.mouseLocation
        isDragging = false
        isPressed = true
        // F02：先记住按下时是否在关闭钮上，松手时再判一次，二者都在才算关闭。
        let local = convert(event.locationInWindow, from: nil)
        pressedOnClose = isCloseHitAvailable && closeHitRect.contains(local)
        onPressChanged?(spec.id, true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownScreenPoint else { return }
        let point = NSEvent.mouseLocation
        if !isDragging {
            let dx = point.x - start.x
            let dy = point.y - start.y
            guard (dx * dx + dy * dy).squareRoot() >= FFPillRailMath.dragLiftThreshold else { return }
            isDragging = true
            onDragBegan?(spec.id)
        }
        onDragMoved?(spec.id, point)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownScreenPoint = nil
            isPressed = false
            pressedOnClose = false
        }
        // F02：拖拽结束前先撤掉按压态反馈。
        onPressChanged?(spec.id, false)
        guard isDragging else {
            let local = convert(event.locationInWindow, from: nil)
            // F02 真缺陷修复：旧实现 mouseUp 恒走 onSelect，全文件从未调用 onClose，
            // 点关闭钮只会变成选卡。这里按命中区判定，命中即真关闭。
            if isCloseHitAvailable, pressedOnClose, closeHitRect.contains(local) {
                onClose?()
            } else if bounds.contains(local) {
                onSelect?()
            }
            return
        }
        isDragging = false
        onDragEnded?(spec.id, NSEvent.mouseLocation)
    }

    // MARK: - 拖文件切卡

    /// F02：是否是可接受的文件拖动。
    /// 旧实现在这里 guard sender.draggingSource is NSTableView == false，
    /// 把自家文件列表（NSTableView）发起的拖动直接封杀 ——
    /// 「从列表拖文件到药丸切卡」因此 100% 失效。改为只看剪贴板里有没有文件 URL：
    /// 自家列表 / 网格 / Finder 三个来源一视同仁。
    private func carriesFileURLs(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingPasteboard.canReadObject(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) == true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard carriesFileURLs(sender) else { return [] }
        setDropHovered(true)
        scheduleHoverActivate()
        // N04：能否落文件由 spec 决定；禁入时返回 [] 让系统光标显示「不可放」。
        return canAcceptFileDrop ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        setDropHovered(true)
        if hoverActivateWork == nil { scheduleHoverActivate() }
        return canAcceptFileDrop ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        cancelHoverActivate()
        setDropHovered(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        cancelHoverActivate()
        setDropHovered(false)
    }

    /// N04：文件真正落到药丸上 —— 交给上层搬运管线（复用冲突弹窗 / 进度条 / ⌘Z）。
    ///
    /// 旧实现恒 return false，等于把「拖文件到药丸」这条入口整个焊死；
    /// 现在只有非目录卡（canAcceptFileDrop == false）才拒绝。
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        cancelHoverActivate()
        setDropHovered(false)
        guard canAcceptFileDrop,
              let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return false }
        // Option 键 = 强制复制（与 Finder 同义）；其余交给上层按跨卷判定。
        let forceCopy = NSEvent.modifierFlags.contains(.option)
        return onDropFileURLs?(spec.id, urls, forceCopy) ?? false
    }

    private func scheduleHoverActivate() {
        hoverActivateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverActivateWork = nil
            self.onHoverActivate?(self.spec.id)
        }
        hoverActivateWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + FFPillRailMath.dropHoverActivateDelay,
                                      execute: work)
    }

    private func cancelHoverActivate() {
        hoverActivateWork?.cancel()
        hoverActivateWork = nil
    }

    override func rightMouseUp(with event: NSEvent) {
        onRequestContextMenu?(self, event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        return frame.contains(point) ? self : nil
    }
}