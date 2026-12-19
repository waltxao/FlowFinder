import AppKit

/// 底坞选中态缩略图的**同步占位**。
///
/// 只做一件事：在真实工作区图标还没从后台取回来时，给叠层一个尺寸正确的中性方块，
/// 让 3 枚缩略图的位置与总宽在第一帧就稳定下来（否则异步回填会让药丸宽度跳一下）。
///
/// 刻意**不画** SF Symbol：占位一旦带语义（比如通用文件图标），
/// 用户会以为「这个文件就是那个类型」，等真图标回填反而像内容变了。
/// 中性圆角方块读作「还在加载」，语义上诚实。
enum FFDockPlaceholderIcon {

    /// 生成一张 `pointSize × pointSize` 的中性占位方块。
    ///
    /// 圆角不在本图里画：`NSImage` 不带圆角信息，圆角由承载它的 SwiftUI 形状用
    /// `RoundedRectangle(style: .continuous)` 给出（与真实图标同族，羊角螺线连续曲率）。
    /// 本文件只负责给一个尺寸正确的中性底色块。
    ///
    /// - Parameter pointSize: 期望边长（与 `FFUnifiedDockMetrics.thumbSize` 同源）。
    static func image(pointSize: CGFloat) -> NSImage {
        let edge = max(8, pointSize)
        let image = NSImage(size: NSSize(width: edge, height: edge))
        image.lockFocus()
        defer { image.unlockFocus() }

        let rect = NSRect(x: 0, y: 0, width: edge, height: edge)
        // **W6-0B.3**：**画连续圆角，不再铺直角矩形**。
        //
        // 旧实现 `NSBezierPath(rect: rect)` 画的是直角实底，注释说「圆角由承载方给」，
        // 但 `FileInfoWindowController` 是直接把它塞进 `NSImageView` —— 那里没有圆角，
        // 于是简介窗顶部赫然一块**直角灰方块**（实拍 `w5-fileinfo-light.png` 最刺眼的一处）。
        // 现在图像自己带 10pt 连续曲率圆角 + 居中 SF Symbol，任何承载方都正确。
        let corner = min(10, edge * FFDockPlaceholderIcon.cornerRadiusRatio)
        // 走统一连续曲率路径（禁止就地手写普通圆角矩形 —— 那是普通圆弧，非羊角螺线）。
        let fill = FFContinuousCornerPath.bezierPath(in: rect, cornerRadius: corner)
        NSColor.tertiaryLabelColor.withAlphaComponent(0.18).setFill()
        fill.fill()
        // 居中符号：目录 folder.fill / 文件 doc.fill（调用方可通过 symbolForPath 指定）。
        if let symbol = FFDockPlaceholderIcon.symbol(pointSize: edge),
           edge >= 24 {
            let side = edge * 0.52
            let symbolRect = NSRect(x: (edge - side) / 2,
                                    y: (edge - side) / 2,
                                    width: side,
                                    height: side)
            NSColor.tertiaryLabelColor.withAlphaComponent(0.55).set()
            symbol.draw(in: symbolRect)
        }
        return image
    }

    /// 当前默认符号（目录用 folder.fill，其余用 doc.fill）。
    ///
    /// 走统一图标层取模板图（尺寸随 `pointSize` 走，染色由承载方负责）。
    static func symbol(pointSize: CGFloat, isDirectory: Bool = false) -> NSImage? {
        let name = isDirectory ? "folder.fill" : "doc.fill"
        // 走统一图标层（只有 FFIcon / FFStandardLocationIcon / FFIconInk 可直接构造符号）。
        return FFIcon.template(name == "folder.fill" ? .folder : .file,
                               size: pointSize * 0.52)
    }

    /// 视图侧用它来做真正带连续曲率的占位（SwiftUI 里走 `.continuous`）。
    ///
    /// 说明：`NSImage` 本身不带圆角信息，圆角由承载它的 SwiftUI 形状给出 ——
    /// 这样占位与真实图标走的是同一条圆角路径，不会出现「加载中直角、加载完圆角」。
    static let cornerRadiusRatio: CGFloat = 0.22
}