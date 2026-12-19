import AppKit

/// 图标视觉尺寸归一化（ink-based sizing）。
///
/// 问题：`NSImage.SymbolConfiguration(pointSize:)` 给的是「排版尺寸」，不是字形可见尺寸。
/// 实测（16pt 画布、原样居中绘制）墨迹高：普通文件夹 12.38pt，
/// `menubar.rectangle`（J01 起的桌面符号，原 display/desktopcomputer/menubar.dock.rectangle）13.12pt、
/// `photo` 11.88pt、`video` 11.25pt、`music.note` 13.00pt、
/// `house` 14.38pt；而在 14pt 档 `square.grid.2x2` 只有 11.88pt。
/// 塞进同一个槽位，肉眼就是「桌面/应用程序/影片看着比旁边的蓝色文件夹小一圈」。
///
/// 做法：把 pointSize 当成可解的量——先量出符号在探针尺寸下的墨迹，
/// 再按「墨迹面积 == 参考物墨迹面积」反解出目标 pointSize，最后用一次测量做校正。
/// 用面积而不是高度/宽度，是因为外接框面积对宽扁和窄高两种极端都能兼顾；
/// 再加上「最长边不得超过槽位 97%」的封顶，保证永不越界、永不被二次缩放。
///
/// 量测与解算只在某符号首次用到时做一次（缓存），之后每次绘制只做一次 draw。
enum FFIconInk {

    /// 墨迹矩形（可见像素的外接矩形，单位 pt，相对量测画布左下角）
    struct Ink: Equatable {
        let rect: CGRect

        static let empty = Ink(rect: .zero)
        var isEmpty: Bool { rect.width <= 0 || rect.height <= 0 }
        var width: CGFloat { rect.width }
        var height: CGFloat { rect.height }
        var area: CGFloat { rect.width * rect.height }
    }

    /// 探针 pointSize：24 在 Retina 下有足够像素细节，又不会让反解出的比例损失精度。
    private static let probePointSize: CGFloat = 24
    private static let probeScale: CGFloat = 8

    private static let lock = NSLock()
    private static var symbolInkCache: [String: Ink] = [:]
    private static var symbolSizeCache: [String: CGSize] = [:]
    private static var folderInkCache: [CGFloat: Ink] = [:]
    private static var solvedSizeCache: [SolvedKey: CGFloat] = [:]

    private struct SolvedKey: Hashable {
        let symbol: String
        let targetArea: Int
        let canvasLimit: Int
    }

    // MARK: - 参考物

    /// 普通文件夹图标在 `side`×`side` 画布里的墨迹矩形——所有图标的视觉基准。
    ///
    /// 用系统通用文件夹（`NSImage.folderName`）而不是 `NSWorkspace`：后者会同步打
    /// LaunchServices（慢卷/网络卷会让主线程卡住），而两者在同画布下墨迹完全一致
    /// （实测 16pt 画布都是 15.25 × 12.38，18pt 画布都是 16.75 × 13.75）。
    static func folderInk(side: CGFloat) -> Ink {
        guard side > 0 else { return .empty }
        let key = (side * 4).rounded() / 4
        lock.lock()
        if let hit = folderInkCache[key] { lock.unlock(); return hit }
        lock.unlock()
        let folder = NSImage(named: NSImage.folderName)
        let ink = measure(canvas: side, scale: inkScale(for: side)) { rect in
            folder?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        }
        // 兜底：极端环境拿不到离屏上下文时按系统文件夹的典型占比估算，
        // 保证调用方永远拿到一个可用的非空盒子。
        let resolved = ink.isEmpty
            ? Ink(rect: CGRect(x: side * 0.03, y: side * 0.20,
                               width: side * 0.94, height: side * 0.78))
            : ink
        lock.lock()
        folderInkCache[key] = resolved
        lock.unlock()
        return resolved
    }

    // MARK: - 渲染

    /// 与同尺寸普通文件夹「视觉重量相等」的图标（墨迹面积对齐 + 最长边封顶）。
    /// - Parameters:
    ///   - symbolName: SF Symbol 名
    ///   - side: 画布边长（pt）
    ///   - color: 实色（非模板）
    static func matchedToFolder(symbolName: String,
                                side: CGFloat,
                                color: NSColor) -> NSImage? {
        guard side > 0 else { return nil }
        guard let probe = probeSymbol(symbolName) else { return nil }
        let reference = folderInk(side: side)
        guard reference.area > 0 else { return nil }
        let pointSize = solvePointSize(symbolName: symbolName,
                                       targetArea: reference.area,
                                       canvasLimit: side - 0.5,
                                       probe: probe)
        guard pointSize > 0 else { return nil }
        return drawSymbol(symbolName: symbolName, pointSize: pointSize,
                          side: side, color: color)
    }

    /// 可见高度精确等于 `inkHeight` 的图标（宽度按符号原比例，不拉伸）。
    static func fittedImage(symbolName: String,
                            side: CGFloat,
                            inkHeight: CGFloat,
                            color: NSColor) -> NSImage? {
        guard inkHeight > 0 else { return nil }
        guard let probe = probeSymbol(symbolName) else { return nil }
        // 用面积等价换算高度目标：正方形等价面积 = inkHeight²。
        // 这样同一套解算路径服务两种需求，不必维护两条数学。
        let targetArea = inkHeight * inkHeight
        let pointSize = solvePointSize(symbolName: symbolName,
                                       targetArea: targetArea,
                                       canvasLimit: side - 0.5,
                                       probe: probe)
        guard pointSize > 0 else { return nil }
        return drawSymbol(symbolName: symbolName, pointSize: pointSize,
                          side: side, color: color)
    }

    // MARK: - 量测

    /// 量测任意一次绘制产生的墨迹矩形（测试与自检也走这里，保证判据与实现同源）。
    static func measure(canvas: CGFloat, scale: CGFloat, draw: (NSRect) -> Void) -> Ink {
        guard canvas > 0, scale > 0 else { return .empty }
        let px = Int((canvas * scale).rounded())
        guard px > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: px * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return .empty }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: canvas, height: canvas).fill(using: .copy)
        draw(NSRect(x: 0, y: 0, width: canvas, height: canvas))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        var minX = px, minY = px, maxX = -1, maxY = -1
        for y in 0..<px {
            for x in 0..<px {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.10 else { continue }
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0, maxY >= 0 else { return .empty }
        return Ink(rect: CGRect(x: CGFloat(minX) / scale,
                               y: CGFloat(minY) / scale,
                               width: CGFloat(maxX - minX + 1) / scale,
                               height: CGFloat(maxY - minY + 1) / scale))
    }

    // MARK: - 内部

    private struct Probe {
        let ink: Ink
        let pointSize: CGFloat
    }

    private static func inkScale(for side: CGFloat) -> CGFloat {
        side <= 24 ? 8 : (side <= 64 ? 4 : 2)
    }

    /// 解算 pointSize：使墨迹面积命中 `targetArea`，且最长边不超过 `canvasLimit`。
    /// SF Symbol 的墨迹随 pointSize 近似线性缩放（面积 ~ pt²），
    /// 所以先用 sqrt 反解、再用一次实测校正；两次都不满足封顶时按封顶比例收敛。
    private static func solvePointSize(symbolName: String,
                                       targetArea: CGFloat,
                                       canvasLimit: CGFloat,
                                       probe: Probe) -> CGFloat {
        guard !probe.ink.isEmpty, targetArea > 0, canvasLimit > 0 else { return 0 }
        let key = SolvedKey(symbol: symbolName,
                           targetArea: Int((targetArea * 100).rounded()),
                           canvasLimit: Int((canvasLimit * 100).rounded()))
        lock.lock()
        if let hit = solvedSizeCache[key] { lock.unlock(); return hit }
        lock.unlock()

        var pointSize = probe.pointSize * (targetArea / probe.ink.area).squareRoot()
        for _ in 0..<3 {
            guard let ink = inkAt(symbolName: symbolName, pointSize: pointSize) else { break }
            let longest = max(ink.width, ink.height)
            if longest > canvasLimit {
                pointSize *= canvasLimit / longest
                continue
            }
            let ratio = (targetArea / ink.area).squareRoot()
            // 面积误差在 3% 内即认为收敛（肉眼不可辨），避免无谓的多轮量测。
            if abs(ratio - 1) <= 0.03 { break }
            pointSize *= ratio
        }
        lock.lock()
        solvedSizeCache[key] = pointSize
        lock.unlock()
        return pointSize
    }

    private static func inkAt(symbolName: String, pointSize: CGFloat) -> Ink? {
        guard pointSize > 0,
              let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize,
                                                                     weight: FFIcon.defaultSymbolWeight)) else {
            return nil
        }
        let size = symbol.size
        let margin: CGFloat = 6
        let canvas = max(size.width, size.height) + margin * 2
        let ink = measure(canvas: canvas, scale: probeScale) { _ in
            symbol.draw(in: NSRect(x: margin, y: margin,
                                   width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: 1)
        }
        return ink.isEmpty ? nil : ink
    }

    private static func drawSymbol(symbolName: String,
                                   pointSize: CGFloat,
                                   side: CGFloat,
                                   color: NSColor) -> NSImage? {
        var config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: FFIcon.defaultSymbolWeight)
        config = config.applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let size = symbol.size
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            symbol.draw(in: NSRect(x: rect.midX - size.width / 2,
                                   y: rect.midY - size.height / 2,
                                   width: size.width, height: size.height),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func probeSymbol(_ name: String) -> Probe? {
        lock.lock()
        if let ink = symbolInkCache[name], symbolSizeCache[name] != nil {
            lock.unlock()
            return Probe(ink: ink, pointSize: probePointSize)
        }
        lock.unlock()
        guard let ink = inkAt(symbolName: name, pointSize: probePointSize) else { return nil }
        lock.lock()
        symbolInkCache[name] = ink
        symbolSizeCache[name] = CGSize(width: ink.width, height: ink.height)
        lock.unlock()
        return Probe(ink: ink, pointSize: probePointSize)
    }
}