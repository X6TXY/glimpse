import AppKit
import Common
import ScreenCaptureKit

/// A non-activating panel: it takes the keyboard (for Esc) without making Glimpse the active app,
/// so menus, popovers and modal views in the app being captured stay open.
final class SelectorWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Dimmed full-screen overlay for dragging out a capture area. A plain click selects the whole screen.
final class SelectorView: NSView {
    var onDone: (CGRect?) -> Void = { _ in }
    private var start: CGPoint?
    private var selection: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    // Glimpse is not the active app while selecting, so cursor rects alone are not honoured.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        track(convert(event.locationInWindow, from: nil))
    }

    // MARK: Magnifier

    /// The frozen screen picture; when set, a loupe shows the pixels under the pointer.
    var frozen: CGImage?
    private var pointer: CGPoint?
    private static let loupeSize: CGFloat = 124

    private func loupeRect(at p: CGPoint) -> CGRect {
        let s = SelectorView.loupeSize
        var x = p.x + 24, y = p.y - s - 24
        if x + s > bounds.maxX - 8 { x = p.x - s - 24 }
        if y < bounds.minY + 8 { y = p.y + 24 }
        return CGRect(x: x, y: y, width: s, height: s + 22)
    }

    private func track(_ p: CGPoint) {
        guard frozen != nil else { return }
        if let old = pointer { setNeedsDisplay(loupeRect(at: old).insetBy(dx: -4, dy: -4)) }
        pointer = p
        setNeedsDisplay(loupeRect(at: p).insetBy(dx: -4, dy: -4))
    }

    private func drawLoupe() {
        guard let frozen, let p = pointer, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let box = loupeRect(at: p)
        let lens = CGRect(x: box.minX, y: box.minY + 22, width: box.width, height: box.width)
        // Pixels of the frozen picture around the pointer, magnified without smoothing.
        let px = CGFloat(frozen.width) / bounds.width
        let span: CGFloat = 15 // points shown across the lens
        let src = CGRect(x: (p.x - span / 2) * px, y: (bounds.height - p.y - span / 2) * px, width: span * px, height: span * px).integral
        ctx.saveGState()
        let clip = NSBezierPath(roundedRect: lens, xRadius: 12, yRadius: 12)
        NSColor.black.setFill()
        clip.fill()
        clip.addClip()
        if let crop = frozen.cropping(to: src) {
            ctx.interpolationQuality = .none
            ctx.draw(crop, in: lens)
        }
        // Centre pixel marker.
        let cell = lens.width / span
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let mark = NSBezierPath(rect: CGRect(x: lens.midX - cell / 2, y: lens.midY - cell / 2, width: cell, height: cell))
        mark.lineWidth = 1.5
        mark.stroke()
        ctx.restoreGState()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        clip.lineWidth = 1.5
        clip.stroke()
        // Pixel coordinates (top-left origin, like the screenshot) under the lens.
        let text = "\(Int(p.x * px)), \(Int((bounds.height - p.y) * px))"
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                                                    .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let tag = CGRect(x: box.midX - size.width / 2 - 7, y: box.minY, width: size.width + 14, height: 18)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: tag, xRadius: 5, yRadius: 5).fill()
        (text as NSString).draw(at: CGPoint(x: tag.minX + 7, y: tag.minY + 2), withAttributes: attrs)
    }

    override func mouseDown(with e: NSEvent) {
        start = convert(e.locationInWindow, from: nil)
        selection = .zero
    }

    override func mouseDragged(with e: NSEvent) {
        track(convert(e.locationInWindow, from: nil))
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

    override func rightMouseDown(with event: NSEvent) { glimpseLog("cancel: right click"); onDone(nil) }

    /// Test hook.
    func debugSelect(_ rect: CGRect) { selection = rect; needsDisplay = true }
    func debugPointer(_ p: CGPoint) { track(p) }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { glimpseLog("cancel: esc key event"); onDone(nil) } else { super.keyDown(with: e) }
    }

    override func draw(_ dirtyRect: NSRect) {
        defer { drawLoupe() }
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

/// Appends a line to ~/Library/Logs/Glimpse.log; capture problems cannot be seen from outside otherwise.
func glimpseLog(_ text: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Glimpse.log")
    let line = "\(Date().formatted(date: .omitted, time: .standard)) \(text)\n"
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    else { try? Data(line.utf8).write(to: url) }
}

enum AreaSelector {
    /// Test hook: finishes the selection as if this rect had been dragged on the first screen.
    static func debugFinish(_ rect: CGRect) {
        (windows.first?.contentView?.subviews.first as? SelectorView)?.onDone(rect)
    }

    private static var windows: [NSWindow] = []
    private static var escape: HotKey?
    private static var preparing = false

    static var isActive: Bool { preparing || !windows.isEmpty }

    /// Still pictures of every screen, keyed by display id.
    private static func snapshots() async -> [CGDirectDisplayID: CGImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [:] }
        var out: [CGDirectDisplayID: CGImage] = [:]
        for display in content.displays {
            let scale = NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 2
            let config = SCStreamConfiguration()
            config.width = Int(CGFloat(display.width) * scale)
            config.height = Int(CGFloat(display.height) * scale)
            config.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: [])
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                out[display.displayID] = image
            }
        }
        return out
    }

    /// Calls back with the chosen rect in global Cocoa coordinates (bottom-left origin) and its screen, or nil if cancelled.
    /// With `freeze` the screen is photographed first and the third argument is the selected part of that picture.
    static func pick(freeze: Bool = false, _ completion: @escaping (CGRect?, NSScreen?, CGImage?) -> Void) {
        guard !isActive else { return }
        guard freeze else { present([:], completion); return }
        preparing = true
        Task { @MainActor in
            let t = Date()
            let shots = await snapshots()
            glimpseLog("snapshots: \(shots.count) of \(NSScreen.screens.count) screens in \(Int(Date().timeIntervalSince(t) * 1000)) ms, front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
            preparing = false
            present(shots, completion)
        }
    }

    private static func present(_ shots: [CGDirectDisplayID: CGImage], _ completion: @escaping (CGRect?, NSScreen?, CGImage?) -> Void) {
        for screen in NSScreen.screens {
            let w = SelectorWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
            // Above everything, including full-screen viewers that sit over the screen-saver level
            // (Telegram's photo viewer): under them the overlay is invisible and the drag lands in that app.
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
            w.isFloatingPanel = true
            w.hidesOnDeactivate = false
            w.becomesKeyOnlyIfNeeded = true
            w.acceptsMouseMovedEvents = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectorView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let frozen = shots[screen.displayID]
            view.frozen = frozen
            view.onDone = { local in
                guard !windows.isEmpty else { return }
                glimpseLog("selection: \(local.map { "\($0)" } ?? "cancelled"), frozen \(frozen != nil), front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
                windows.forEach { $0.orderOut(nil) }
                windows = []
                escape?.unregister()
                escape = nil
                let global = local.map { $0.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
                var cut: CGImage?
                if let local, let frozen {
                    let sx = CGFloat(frozen.width) / screen.frame.width, sy = CGFloat(frozen.height) / screen.frame.height
                    cut = frozen.cropping(to: CGRect(x: local.minX * sx, y: (screen.frame.height - local.maxY) * sy,
                                                     width: local.width * sx, height: local.height * sy).integral)
                }
                // Give the window server a moment to remove the overlay before anything is captured.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { completion(global, global == nil ? nil : screen, cut) }
            }
            // The still of the screen sits in a layer under the selector, so the result is exactly what was
            // on screen at the shortcut, whatever the app underneath does afterwards.
            let backdrop = NSView(frame: view.frame)
            backdrop.wantsLayer = true
            backdrop.layer?.contents = frozen
            backdrop.layer?.contentsGravity = .resize
            view.autoresizingMask = [.width, .height]
            backdrop.addSubview(view)
            w.contentView = backdrop
            windows.append(w)
        }
        // The overlay never becomes key and Glimpse never becomes active: either would take focus from the
        // app underneath and make it dismiss its menus, popovers and modal views. Esc is a temporary hotkey.
        let views = windows.compactMap { $0.contentView?.subviews.first as? SelectorView }
        escape = HotKey(keyCode: 53, modifiers: 0) { glimpseLog("cancel: esc hotkey"); views.first?.onDone(nil) }
        windows.forEach { $0.orderFrontRegardless() }
        NSCursor.crosshair.set()
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
