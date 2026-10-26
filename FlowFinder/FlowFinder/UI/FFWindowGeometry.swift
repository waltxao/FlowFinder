import AppKit

enum FFWindowGeometry {
    /// 把窗口夹进可见屏幕：先缩到屏幕内，再夹住原点。
    static func clamped(_ frame: NSRect, visible: NSRect) -> NSRect {
        var result = frame
        result.size.width = min(frame.width, visible.width)
        result.size.height = min(frame.height, visible.height)
        let maxX = visible.maxX - result.width
        let maxY = visible.maxY - result.height
        result.origin.x = min(max(frame.minX, visible.minX), maxX)
        result.origin.y = min(max(frame.minY, visible.minY), maxY)
        return result
    }
}
