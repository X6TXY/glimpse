import AppKit

final class SelectorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Dimmed full-screen overlay for dragging out a capture area. A plain click selects the whole screen.
final class SelectorView: NSView {
    var onDone: (CGRect?) -> Void = { _ in }
    private var start: CGPoint?
    private var selection: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with e: NSEvent) {
        start = convert(e.locationInWindow, from: nil)
        selection = .zero
    }

    override func mouseDragged(with e: NSEvent) {
        guard let s = start else { return }
        let p = convert(e.locationInWindow, from: nil)
        selection = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(s.x - p.x), height: abs(s.y - p.y))
            .intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard start != nil else { return }
        start = nil
        onDone(selection.width < 5 || selection.height < 5 ? bounds : selection.integral)
    }

    override func rightMouseDown(with event: NSEvent) { onDone(nil) }

    /// Test hook.
    func debugSelect(_ rect: CGRect) { selection = rect; needsDisplay = true }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { onDone(nil) } else { super.keyDown(with: e) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()
        guard selection.width > 0 else {
            label("Drag to select an area  ·  click for the whole screen  ·  Esc to cancel",
                  at: CGPoint(x: bounds.midX, y: bounds.maxY - 80), centered: true)
            return
        }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        border.stroke()
        let text = "\(Int(selection.width)) × \(Int(selection.height))"
        let below = selection.minY > 34
        label(text, at: CGPoint(x: selection.minX, y: below ? selection.minY - 28 : selection.minY + 8), centered: false)
    }

    private func label(_ text: String, at p: CGPoint, centered: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var box = CGRect(x: p.x, y: p.y, width: size.width + 14, height: size.height + 8)
        if centered { box.origin.x -= box.width / 2 }
        box.origin.x = max(4, min(box.origin.x, bounds.maxX - box.width - 4))
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 7, y: box.minY + 4), withAttributes: attrs)
    }
}

enum AreaSelector {
    private static var windows: [NSWindow] = []

    static var isActive: Bool { !windows.isEmpty }

    /// Calls back with the chosen rect in global Cocoa coordinates (bottom-left origin) and its screen, or nil if cancelled.
    static func pick(_ completion: @escaping (CGRect?, NSScreen?) -> Void) {
        guard windows.isEmpty else { return }
        let previous = NSWorkspace.shared.frontmostApplication
        for screen in NSScreen.screens {
            let w = SelectorWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectorView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.onDone = { local in
                windows.forEach { $0.orderOut(nil) }
                windows = []
                previous?.activate()
                let global = local.map { $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
                // Give the window server a moment to remove the overlay before anything is captured.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { completion(global, global == nil ? nil : screen) }
            }
            w.contentView = view
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        let mouse = NSEvent.mouseLocation
        for w in windows {
            w.orderFrontRegardless()
            if w.frame.contains(mouse) { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(w.contentView) }
        }
        NSCursor.crosshair.set()
    }
}
