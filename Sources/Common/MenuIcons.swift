import AppKit

/// Menu bar glyphs drawn in code as template images, echoing the app icons.
public enum MenuIcon {
    /// An uneven eight-pointed star inside viewfinder corners.
    public static var glimpse: NSImage { make(drawGlimpse) }
    /// A clipboard stack with wings.
    public static var stash: NSImage { make(drawStash) }

    /// Larger bitmap of a glyph, for checking the drawing.
    public static func preview(_ image: NSImage, scale: CGFloat = 12) -> Data? {
        let px = Int(18 * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: px, height: px).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func make(_ draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawGlimpse() {
        // Viewfinder corners.
        let corners = NSBezierPath()
        corners.lineWidth = 1.5
        corners.lineCapStyle = .round
        corners.lineJoinStyle = .round
        let a: CGFloat = 1.6, b: CGFloat = 16.4, len: CGFloat = 3.6
        for (x, y, dx, dy) in [(a, b, len, -len), (b, b, -len, -len), (a, a, len, len), (b, a, -len, len)] {
            corners.move(to: CGPoint(x: x + dx, y: y))
            corners.line(to: CGPoint(x: x, y: y))
            corners.line(to: CGPoint(x: x, y: y + dy))
        }
        corners.stroke()

        // Star with points of different lengths, like a hand-cut one.
        let outer: [CGFloat] = [5.9, 4.3, 5.2, 4.0, 6.3, 4.1, 5.0, 4.3]
        let inner: CGFloat = 2.2
        let star = NSBezierPath()
        for i in 0..<16 {
            let angle = CGFloat.pi / 2 + CGFloat(i) * .pi / 8
            let r = i % 2 == 0 ? outer[i / 2] : inner
            let p = CGPoint(x: 9 + cos(angle) * r, y: 9 + sin(angle) * r)
            if i == 0 { star.move(to: p) } else { star.line(to: p) }
        }
        star.close()
        star.fill()
    }

    private static func drawStash() {
        let cx: CGFloat = 9
        // Wings, mirrored around the centre.
        for side: CGFloat in [-1, 1] {
            let wing = NSBezierPath()
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: cx + side * x, y: y) }
            // Spread sideways, top edge arched, lower edge cut into three feathers.
            wing.move(to: p(3.4, 10.8))
            wing.curve(to: p(8.8, 11.9), controlPoint1: p(5.0, 12.4), controlPoint2: p(7.4, 12.7))
            wing.line(to: p(7.3, 10.3))
            wing.line(to: p(8.1, 9.5))
            wing.line(to: p(6.3, 8.8))
            wing.line(to: p(6.9, 7.9))
            wing.line(to: p(3.4, 7.0))
            wing.close()
            wing.fill()
        }
        // Back card peeking out, then the front card on top of it.
        let back = NSBezierPath(roundedRect: NSRect(x: 6.6, y: 1.6, width: 6.8, height: 8.6), xRadius: 1.6, yRadius: 1.6)
        back.lineWidth = 1.4
        back.stroke()
        let frontRect = NSRect(x: 5.0, y: 3.4, width: 6.8, height: 8.6)
        let front = NSBezierPath(roundedRect: frontRect, xRadius: 1.6, yRadius: 1.6)
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(roundedRect: frontRect.insetBy(dx: -0.9, dy: -0.9), xRadius: 2.2, yRadius: 2.2).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        front.lineWidth = 1.4
        front.stroke()
        // Clip at the top of the board.
        NSBezierPath(roundedRect: NSRect(x: 6.7, y: 11.2, width: 3.4, height: 2.0), xRadius: 0.9, yRadius: 0.9).fill()
        // Small four-pointed star above.
        let s = NSBezierPath()
        let c = CGPoint(x: 8.4, y: 15.6), long: CGFloat = 1.9, short: CGFloat = 0.55
        for i in 0..<8 {
            let angle = CGFloat.pi / 2 + CGFloat(i) * .pi / 4
            let r = i % 2 == 0 ? long : short
            let q = CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
            if i == 0 { s.move(to: q) } else { s.line(to: q) }
        }
        s.close()
        s.fill()
    }
}
