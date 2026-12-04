import AppKit

/// The background a screenshot can be placed on: a gradient, a colour, the wallpaper or a picture,
/// with padding, an optional fixed aspect ratio, rounded corners and a shadow.
struct BackdropStyle: Codable, Equatable {
    /// "none", "gradient:<i>", "color:<hex>", "wallpaper" or "image:<path>".
    var source = "none"
    /// Padding as a fraction of the longer side of the content.
    var padding = 0.08
    /// Width ÷ height of the whole picture; 0 = follow the content.
    var aspect = 0.0
    var radius = 12.0
    var shadow = true
    /// Where the content sits when the aspect ratio leaves extra room: 0 centre, 1 top, 2 bottom, 3 left, 4 right.
    var align = 0

    var isNone: Bool { source == "none" }

    static let gradients: [(name: String, from: NSColor, to: NSColor)] = [
        ("Sunset", NSColor(srgbRed: 1.0, green: 0.62, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.93, green: 0.25, blue: 0.48, alpha: 1)),
        ("Ocean", NSColor(srgbRed: 0.25, green: 0.75, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.30, green: 0.32, blue: 0.90, alpha: 1)),
        ("Mint", NSColor(srgbRed: 0.55, green: 0.93, blue: 0.70, alpha: 1), NSColor(srgbRed: 0.10, green: 0.62, blue: 0.66, alpha: 1)),
        ("Violet", NSColor(srgbRed: 0.80, green: 0.55, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.40, green: 0.22, blue: 0.80, alpha: 1)),
        ("Graphite", NSColor(white: 0.45, alpha: 1), NSColor(white: 0.14, alpha: 1)),
        ("Paper", NSColor(white: 1.0, alpha: 1), NSColor(white: 0.90, alpha: 1)),
        ("Peach", NSColor(srgbRed: 1.0, green: 0.85, blue: 0.72, alpha: 1), NSColor(srgbRed: 0.98, green: 0.60, blue: 0.62, alpha: 1)),
        ("Lagoon", NSColor(srgbRed: 0.20, green: 0.85, blue: 0.80, alpha: 1), NSColor(srgbRed: 0.05, green: 0.40, blue: 0.70, alpha: 1)),
        ("Forest", NSColor(srgbRed: 0.35, green: 0.65, blue: 0.35, alpha: 1), NSColor(srgbRed: 0.08, green: 0.28, blue: 0.20, alpha: 1)),
        ("Candy", NSColor(srgbRed: 1.0, green: 0.55, blue: 0.85, alpha: 1), NSColor(srgbRed: 0.55, green: 0.45, blue: 1.0, alpha: 1)),
        ("Lemon", NSColor(srgbRed: 1.0, green: 0.95, blue: 0.45, alpha: 1), NSColor(srgbRed: 1.0, green: 0.65, blue: 0.20, alpha: 1)),
        ("Night", NSColor(srgbRed: 0.15, green: 0.17, blue: 0.35, alpha: 1), NSColor(srgbRed: 0.02, green: 0.03, blue: 0.08, alpha: 1)),
        ("Cobalt", NSColor(srgbRed: 0.11, green: 0.31, blue: 0.85, alpha: 1), NSColor(srgbRed: 0.04, green: 0.12, blue: 0.45, alpha: 1)),
        ("Sand", NSColor(srgbRed: 0.96, green: 0.92, blue: 0.84, alpha: 1), NSColor(srgbRed: 0.85, green: 0.76, blue: 0.62, alpha: 1)),
    ]
    static let colors: [(name: String, hex: String)] = [
        ("White", "#FFFFFF"), ("Light Grey", "#ECECEC"), ("Black", "#000000"), ("Cobalt", "#1D4FD8"), ("Cream", "#F3EFE6"),
    ]

    // MARK: Default (remembered)

    static var saved: BackdropStyle {
        get {
            guard let data = UserDefaults.standard.data(forKey: "backdrop"),
                  let style = try? JSONDecoder().decode(BackdropStyle.self, from: data) else { return BackdropStyle() }
            return style
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "backdrop") }
    }

    // MARK: Layout

    /// Padding in points for content of this size.
    func pad(for content: CGSize) -> CGFloat {
        isNone ? 0 : max(8, (CGFloat(padding) * max(content.width, content.height)).rounded())
    }

    /// Size of the whole picture and where the content goes inside it (bottom-left origin).
    func layout(content: CGSize) -> (size: CGSize, origin: CGPoint) {
        let p = pad(for: content)
        var size = CGSize(width: content.width + p * 2, height: content.height + p * 2)
        if !isNone, aspect > 0 {
            let a = CGFloat(aspect)
            if size.width / size.height < a { size.width = size.height * a } else { size.height = size.width / a }
        }
        var origin = CGPoint(x: (size.width - content.width) / 2, y: (size.height - content.height) / 2)
        switch align {
        case 1: origin.y = size.height - content.height - p
        case 2: origin.y = p
        case 3: origin.x = p
        case 4: origin.x = size.width - content.width - p
        default: break
        }
        return (size, CGPoint(x: origin.x.rounded(), y: origin.y.rounded()))
    }

    // MARK: Drawing (into the current NSGraphicsContext)

    func drawBackground(in rect: CGRect) {
        if source.hasPrefix("gradient:"), let i = Int(source.dropFirst(9)), BackdropStyle.gradients.indices.contains(i) {
            let g = BackdropStyle.gradients[i]
            NSGradient(starting: g.from, ending: g.to)?.draw(in: rect, angle: -45)
        } else if source.hasPrefix("color:"), let c = NSColor(hexString: String(source.dropFirst(6))) {
            c.setFill()
            rect.fill()
        } else if let image = picture() {
            // Aspect-fill.
            let s = max(rect.width / image.size.width, rect.height / image.size.height)
            let size = CGSize(width: image.size.width * s, height: image.size.height * s)
            NSGraphicsContext.current?.cgContext.saveGState()
            NSBezierPath(rect: rect).addClip()
            image.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            NSGraphicsContext.current?.cgContext.restoreGState()
        }
    }

    private func picture() -> NSImage? {
        if source == "wallpaper" {
            let screen = NSScreen.main ?? NSScreen.screens.first
            return screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }.flatMap { NSImage(contentsOf: $0) }
        }
        if source.hasPrefix("image:") { return NSImage(contentsOfFile: String(source.dropFirst(6))) }
        return nil
    }

    /// Draws `content` into `rect` with this style's corners and shadow.
    func drawFramed(_ rect: CGRect, scaleHint: CGFloat, content: () -> Void) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = min(CGFloat(radius), min(rect.width, rect.height) / 2)
        let shape = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        if shadow {
            let blur = max(10, min(rect.width, rect.height) * 0.04)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -blur * 0.3), blur: blur, color: NSColor.black.withAlphaComponent(0.4).cgColor)
            NSColor.black.setFill()
            shape.fill()
            ctx.restoreGState()
        }
        ctx.saveGState()
        shape.addClip()
        content()
        ctx.restoreGState()
    }

    /// The whole picture for a plain image (used for window screenshots).
    func render(_ image: NSImage, pixelsPerPoint px: CGFloat) -> Data? {
        let (size, origin) = layout(content: image.size)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * px), pixelsHigh: Int(size.height * px),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        drawBackground(in: CGRect(origin: .zero, size: size))
        let rect = CGRect(origin: origin, size: image.size)
        drawFramed(rect, scaleHint: 1) { image.draw(in: rect) }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}
