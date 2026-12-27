import AppKit
import QuartzCore

extension FFIcon {
    // 06-6 磨砂纸面。使用同一画布比例，列表尺寸省略内页和厚边。
    enum Insert {
        case empty, document, children(Bool), photo(CGImage?), mixed(CGImage?)
        var filled: Bool { if case .empty = self { return false }; return true }
    }
    static func insert(of image: NSImage) -> Insert? {
        objc_getAssociatedObject(image, &folderKey) as? Insert
    }
    private static var folderKey: UInt8 = 0
    static func hasPaper(_ image: NSImage) -> Bool? {
        insert(of: image)?.filled
    }
    struct FolderDecoration {
        let tint: NSColor?
        let mark: CGImage?
        var glyph: Glyph? = nil

        enum Glyph {
            case emoji(String)
            case symbol(NSImage)

            static func decode(_ data: Data) -> Glyph? {
                guard let fields = try? JSONDecoder().decode([String:String].self, from: data) else { return nil }
                if let text = fields["emoji"], text.count == 1,
                   text.unicodeScalars.contains(where: { $0.properties.isEmoji }) {
                    return .emoji(text)
                }
                if let name = fields["sym"], let image = FFIcon.finderFolderSymbol(name) {
                    return .symbol(image)
                }
                return nil
            }

            func draw(center: NSPoint, side: CGFloat) {
                switch self {
                case .emoji(let text):
                    let label = NSAttributedString(string: text, attributes: [.font: NSFont(name: "Apple Color Emoji", size: side) ?? NSFont.labelFont(ofSize: side)])
                    let size = label.size()
                    label.draw(at: NSPoint(x: center.x-size.width/2, y: center.y-size.height/2))
                case .symbol(let image):
                    let symbol = image.withSymbolConfiguration(.init(paletteColors: [.black])) ?? image
                    let scale = side / max(1, max(symbol.size.width, symbol.size.height))
                    let w = symbol.size.width * scale, h = symbol.size.height * scale
                    symbol.draw(in: NSRect(x: center.x-w/2, y: center.y-h/2, width: w, height: h), from: .zero,
                                operation: .sourceOver, fraction: 0.28, respectFlipped: true, hints: nil)
                }
            }
        }
    }
    private static var decorationKey: UInt8 = 0
    static func decoration(of image: NSImage) -> FolderDecoration? {
        objc_getAssociatedObject(image, &decorationKey) as? FolderDecoration
    }
    static func directoryArtwork(folder: Bool, side: CGFloat, filled: Bool = true, lift: CGFloat = 0, insert: Insert? = nil, decoration: FolderDecoration? = nil) -> NSImage {
        let content = insert ?? (filled ? Insert.document : .empty)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            let u = rect.width / 100
            func ink(_ hex: Int) -> NSColor {
                let base = NSColor(calibratedRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                        blue: CGFloat(hex & 255) / 255, alpha: 1)
                if let tone = decoration?.tint?.usingColorSpace(.sRGB), [0x69b5e3,0x9bcbed,0x4896cb,0x5498c7,0x629dcb,0xc3def3,0x3276ac,0x83c3ec,0x469bd1,0x67abda,0xa7d6f4,0x76bce9,0x56a5db,0x71b7e2,0x579bcc].contains(hex) {
                    let light = base.brightnessComponent
                    return NSColor(calibratedHue: tone.hueComponent, saturation: min(1, tone.saturationComponent * (1.36-light*0.65)),
                                   brightness: min(1, light*(0.5+0.55*tone.brightnessComponent)), alpha: 1)
                }
                return base
            }
            func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat,
                       _ top: Int, _ bottom: Int) {
                let path = FFContinuousCornerPath.roundedRectPath(
                    in: NSRect(x: x*u,y: y*u,width: w*u,height: h*u), cornerRadius: r*u)
                NSGradient(starting: ink(top), ending: ink(bottom))?.draw(in: path, angle: 82)
            }
            let small = side < 32
            if folder {
                let docLift = max(0, (lift-0.10)/0.90)
                let photoLift = max(0, (lift-0.18)/0.82)
                let back = NSBezierPath()
                func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x*u, y: y*u) }
                back.move(to: pt(4,82))
                back.line(to: pt(4,19))
                back.curve(to: pt(14,9), controlPoint1: pt(4,12), controlPoint2: pt(7,9))
                back.line(to: pt(34,9))
                back.curve(to: pt(51,17), controlPoint1: pt(42,9), controlPoint2: pt(41,17))
                back.line(to: pt(86,17))
                back.curve(to: pt(96,27), controlPoint1: pt(93,17), controlPoint2: pt(96,20))
                back.line(to: pt(96,82))
                back.close()
                NSGradient(colors: [ink(0x69b5e3),ink(0x9bcbed),ink(0x4896cb)])?.draw(in: back, angle: 74)
                back.lineWidth = (small ? 2 : 0.65)*u
                ink(0x5498c7).withAlphaComponent(0.85).setStroke()
                back.stroke()
                if !small {
                    NSGraphicsContext.saveGraphicsState()
                    back.addClip()
                    back.lineWidth = 3.2*u
                    NSColor.white.withAlphaComponent(0.42).setStroke()
                    back.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                    back.lineWidth = 0.65*u
                    ink(0x629dcb).setStroke()
                    back.stroke()
                }
                func sheet(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat, _ tilt: CGFloat, _ paper: Bool) {
                    let transform = NSAffineTransform()
                    transform.translateX(by: (x+w/2)*u, yBy: (top+23)*u)
                    transform.rotate(byDegrees: small ? 0 : tilt)
                    transform.translateX(by: -(x+w/2)*u, yBy: -(top+23)*u)
                    transform.concat()
                    let shadow = NSShadow()
                    shadow.shadowOffset = NSSize(width: -u, height: u*(1+lift))
                    shadow.shadowBlurRadius = u*(2+lift*2)
                    shadow.shadowColor = ink(0x09243a).withAlphaComponent(0.26)
                    NSGraphicsContext.saveGraphicsState()
                    shadow.set()
                    ink(0xffffff).setFill()
                    FFContinuousCornerPath.roundedRectPath(in: NSRect(x:x*u,y:top*u,width:w*u,height:49*u),
                                                           cornerRadius: u).fill()
                    NSGraphicsContext.restoreGraphicsState()
                    panel(x,top,w,49,1, paper ? 0xfffbf0 : 0xffffff, paper ? 0xe7d9c7 : 0xeaeff3)
                }
                func child(_ x: CGFloat, _ top: CGFloat, _ w: CGFloat) {
                    panel(x, top, w*0.44, 23, 4, 0x529dd1, 0x235d91)
                    panel(x, top+6, w, 38, 4, 0x448ec6, 0x215886)
                    panel(x, top+14, w, 30, 4, 0xb0d5ee, 0x438ac1)
                    panel(x, top+15, w, 30, 4, 0x71b4e2, 0x3376ad)
                }
                func document(_ w: CGFloat) {
                    NSGraphicsContext.saveGraphicsState()
                    defer { NSGraphicsContext.restoreGraphicsState() }
                    let top = 23 - docLift*10
                    sheet(10,top,w,-4-docLift*3,true)
                    panel(15,top+5,w*0.55,small ? 7 : 3,0.4,0xff9673,0xe96c53)
                    if !small {
                        for line in [12,17,22,27] {
                            panel(15,top+CGFloat(line),w-10,1,0.3,0xae9e91,0xb6aa9b)
                        }
                    }
                }
                func photo(_ cover: CGImage?, _ x: CGFloat, _ w: CGFloat) {
                    NSGraphicsContext.saveGraphicsState()
                    defer { NSGraphicsContext.restoreGraphicsState() }
                    let top = 24 - photoLift*9
                    sheet(x,top,w,-2+photoLift*5,false)
                    guard let cover else {
                        panel(x+1, top+1, w-2, 34, 3, 0x65d1bd, 0x217773)
                        panel(x+1, top+1, w-2, 9, 2, 0xffcb79, 0xffae52)
                        return
                    }
                    let box = NSRect(x: (x+1.5)*u, y: (top+1.5)*u, width: (w-3)*u, height: 43*u)
                    let scale = max(box.width/CGFloat(cover.width), box.height/CGFloat(cover.height))
                    let width = CGFloat(cover.width)*scale, height = CGFloat(cover.height)*scale
                    NSGraphicsContext.saveGraphicsState()
                    FFContinuousCornerPath.roundedRectPath(in: box, cornerRadius: 0.4*u).addClip()
                    NSImage(cgImage: cover, size: .zero).draw(in: NSRect(x: box.midX-width/2,
                        y: box.midY-height/2, width: width, height: height), from: .zero,
                        operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    NSGraphicsContext.restoreGraphicsState()
                }
                switch content {
                case .empty: break
                case .document: document(80)
                case .children(let multiple):
                    if multiple && side >= 48 {
                        child(9, 21-docLift*7, 52)
                        child(42, 25-photoLift*7, 49)
                    } else { child(12, 21-docLift*7, 76) }
                case .photo(let cover): photo(cover, 8, 84)
                case .mixed(let cover):
                    document(44)
                    photo(cover, side < 48 ? 53 : 45, side < 48 ? 37 : 45)
                }
                let y: CGFloat = (small ? 41 : 46) + lift * (small ? 5 : 9)
                if small {
                    panel(2, y, 96, 92-y, 9, 0xc3def3, 0x3276ac)
                    panel(2, y+3, 96, 86-y, 9, 0x83c3ec, 0x469bd1)
                } else {
                    // The lip casts onto the inserts. Keep all lighting inside the icon canvas.
                    func wash(_ box: NSRect, _ radius: CGFloat, _ colors: [NSColor], _ angle: CGFloat) {
                        let path = FFContinuousCornerPath.roundedRectPath(in: box, cornerRadius: radius*u)
                        NSGradient(colors: colors)?.draw(in: path, angle: angle)
                    }
                    let shade = ink(0x062a60)
                    wash(NSRect(x: 4*u, y: (y-13)*u, width: 92*u, height: 17*u), 3,
                         [shade.withAlphaComponent(0), shade.withAlphaComponent(0.09),
                          shade.withAlphaComponent(content.filled ? 0.36 : 0.10)], 90)
                    // The front lip swings towards the viewer while the hinge stays put.
                    let l = 3 - 2*lift, r = 100 - l
                    let face = NSRect(x:l*u, y:y*u, width:(r-l)*u, height:(91-y)*u)
                    let edge = NSBezierPath()
                    edge.move(to: pt(l+9,y))
                    edge.line(to: pt(r-9,y))
                    edge.curve(to: pt(r,y+8), controlPoint1: pt(r-3,y), controlPoint2: pt(r+0.4,y+2))
                    edge.line(to: pt(96,81))
                    edge.curve(to: pt(85,91), controlPoint1: pt(95.5,88), controlPoint2: pt(92,91))
                    edge.line(to: pt(15,91))
                    edge.curve(to: pt(4,81), controlPoint1: pt(8,91), controlPoint2: pt(4.5,88))
                    edge.line(to: pt(l,y+8))
                    edge.curve(to: pt(l+9,y), controlPoint1: pt(l-0.4,y+2), controlPoint2: pt(l+3,y))
                    edge.close()
                    NSGraphicsContext.saveGraphicsState()
                    let contact = NSShadow()
                    contact.shadowColor = shade.withAlphaComponent(0.30)
                    contact.shadowBlurRadius = 3.2*u
                    contact.shadowOffset = NSSize(width: 0, height: 2*u)
                    contact.set()
                    ink(0x67abda).setFill()
                    edge.fill()
                    NSGraphicsContext.restoreGraphicsState()
                    NSGraphicsContext.saveGraphicsState()
                    edge.addClip()
                    NSGradient(colors: [ink(0xa7d6f4), ink(0x76bce9), ink(0x56a5db), ink(0x71b7e2)])?.draw(in: edge, angle: 82)
                    func glow(_ x: CGFloat, _ color: Int, _ alpha: CGFloat) {
                        let tint = ink(color)
                        NSGradient(starting:tint.withAlphaComponent(alpha*(1-0.38*lift)),
                                   ending:tint.withAlphaComponent(0))?.draw(
                            fromCenter:pt(x,y+2), radius:0, toCenter:pt(x,y+2), radius:30*u, options:[])
                    }
                    switch content {
                    case .mixed: glow(25,0xffdfcc,0.19); glow(69,0x347eaf,0.27)
                    case .document: glow(39,0xffe5c9,0.24)
                    case .photo: glow(50,0x2778a9,0.28)
                    case .children: glow(47,0x347fbc,0.26)
                    case .empty: break
                    }
                    wash(face,8,[NSColor.white.withAlphaComponent(0.14),.clear,ink(0x579ed5).withAlphaComponent(0.13)],18)
                    edge.lineWidth = 2.2*u
                    NSColor.white.withAlphaComponent(0.46).setStroke()
                    edge.stroke()
                    NSGraphicsContext.restoreGraphicsState()
                    edge.lineWidth = 0.42*u
                    ink(0x579bcc).setStroke()
                    edge.stroke()
                }
                if let glyph = decoration?.glyph {
                    glyph.draw(center: NSPoint(x: 50*u, y: (y+91)*u/2), side: min(small ? 40 : 32, (91-y)*0.72)*u)
                } else if let mark = decoration?.mark {
                    let scale = min((small ? 42 : 36) / CGFloat(mark.width),
                                    (91-y) * (small ? 0.79 : 0.70) / CGFloat(mark.height))
                    let h = CGFloat(mark.height) * scale
                    let w = CGFloat(mark.width) * scale
                    let dest = NSRect(x: (50-w/2)*u, y: ((y+91-h)/2)*u, width: w*u, height: h*u)
                    NSImage(cgImage: mark, size: .zero).draw(in: dest, from: .zero, operation: .sourceOver,
                                                            fraction: 1, respectFlipped: true, hints: nil)
                }
            } else {
                let border: CGFloat = small ? 4 : 1.5
                panel(15, 3, 70, 94, 9, 0xafbccd, 0x8193ab)
                panel(15+border, 3+border, 70-2*border, 94-2*border, 8, 0xffffff, 0xf1f5f9)
                for i in 0..<(small ? 3 : 7) {
                    let width: CGFloat = i == (small ? 2 : 6) ? 32 : 48
                    panel(26, 22 + CGFloat(i)*(small ? 19 : 10), width, small ? 6 : 2.6,
                          1, small ? 0x899db7 : 0xc6d2df, 0xb7c6d7)
                }
            }
            return true
        }
        if let decoration { objc_setAssociatedObject(image, &decorationKey, decoration, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
        if folder { objc_setAssociatedObject(image, &folderKey, content, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
        return image
    }
}

final class FFDirectoryImageView: NSImageView {
    private var tick: Timer?
    private var progress: CGFloat = 0
    private var drawingFrame = false
    private var pointerInside = false
    override var image: NSImage? {
        didSet {
            if !drawingFrame {
                tick?.invalidate()
                progress = 0
                if pointerInside { hover(true) }
            }
        }
    }
    func hover(_ inside: Bool) {
        pointerInside = inside
        tick?.invalidate()
        guard let image, let insert = FFIcon.insert(of: image),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let side = image.size.width
        let target: CGFloat = inside ? 1 : 0
        let start = progress
        guard target != start else { return }
        let duration = (side < 32 ? 0.16 : 0.34) * Double(abs(target-start))
        let time = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1, (CACurrentMediaTime() - time) / duration)
            self.progress = start + (target - start) * t * t * (3 - 2*t)
            self.drawingFrame = true
            self.image = FFIcon.directoryArtwork(folder: true, side: side, lift: self.progress, insert: insert, decoration: FFIcon.decoration(of: image))
            self.drawingFrame = false
            if t >= 1 { timer.invalidate() }
        }
        tick = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
