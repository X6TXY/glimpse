import AppKit
import AVFoundation
import Common

/// Draws a ripple at every mouse click while recording. The window is click-through and is part of the recording.
final class ClickHighlighter {
    private let window: NSWindow
    private var monitors: [Any] = []

    var windowNumber: Int { window.windowNumber }

    init(screen: NSScreen) {
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        window.contentView = view
        window.orderFrontRegardless()

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.ripple(right: e.type == .rightMouseDown) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.ripple(right: e.type == .rightMouseDown)
            return e
        }) { monitors.append(m) }
    }

    private func ripple(right: Bool) {
        guard let layer = window.contentView?.layer else { return }
        let p = NSEvent.mouseLocation
        let local = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        let r: CGFloat = 22
        let color = right ? NSColor.systemBlue : NSColor.systemYellow
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        ring.position = local
        ring.fillColor = color.withAlphaComponent(0.3).cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 2.5
        ring.opacity = 0
        layer.addSublayer(ring)

        // Starts near full size (never from nothing) and expands on a strong ease-out while fading.
        let group = CAAnimationGroup()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        var animations: [CAAnimation] = [fade]
        if !Motion.reduced {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.7
            scale.toValue = 1.35
            animations.append(scale)
        }
        group.animations = animations
        group.duration = 0.45
        group.timingFunction = Motion.easeOutExpo
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "ripple")
        CATransaction.commit()
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        window.orderOut(nil)
    }
}

/// Round, draggable camera bubble that sits inside the recorded area.
final class WebcamBubble {
    private let panel: NSPanel
    private let session = AVCaptureSession()

    var windowNumber: Int { panel.windowNumber }

    /// Asks for camera access if needed. Nil when there is no camera or access was refused.
    static func make(in rect: CGRect, large: Bool = false, square: Bool = false) async -> WebcamBubble? {
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        return await MainActor.run { WebcamBubble(input: input, rect: rect, large: large, square: square) }
    }

    private init?(input: AVCaptureDeviceInput, rect: CGRect, large: Bool, square: Bool) {
        guard session.canAddInput(input) else { return nil }
        session.addInput(input)
        let side = large ? max(160, min(320, min(rect.width, rect.height) * 0.42))
                         : max(110, min(200, min(rect.width, rect.height) * 0.28))
        let frame = NSRect(x: rect.minX + 24, y: rect.minY + 24, width: side, height: side)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        preview.cornerRadius = square ? side * 0.22 : side / 2
        preview.cornerCurve = .continuous
        preview.masksToBounds = true
        preview.borderWidth = 3
        preview.borderColor = NSColor.white.cgColor
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        view.layer?.addSublayer(preview)
        panel.contentView = view

        // Entrance: fade + slight grow, never from nothing.
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        Motion.run(0.2) { panel.animator().alphaValue = 1 }
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }

    func stop() {
        let session = self.session
        DispatchQueue.global(qos: .userInitiated).async { session.stopRunning() }
        panel.orderOut(nil)
    }
}

/// Shows pressed shortcuts (or every key) in a pill at the bottom of the recorded area, as part of the video.
/// Reading keys from other apps needs the Accessibility permission; without it nothing is shown.
final class KeystrokeOverlay {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private var monitors: [Any] = []
    private var hideWork: DispatchWorkItem?
    private let allKeys: Bool

    var windowNumber: Int { panel.windowNumber }

    init(in rect: CGRect, allKeys: Bool) {
        self.allKeys = allKeys
        panel = NSPanel(contentRect: NSRect(x: rect.midX - 150, y: rect.minY + 24, width: 300, height: 52),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isReleasedWhenClosed = false
        let box = NSView(frame: panel.contentLayoutRect)
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        box.layer?.cornerRadius = 14
        box.layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 24, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        box.addSubview(label)
        panel.contentView = box
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        let handler: (NSEvent) -> Void = { [weak self] e in self?.show(e) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { handler($0); return $0 }) { monitors.append(m) }
    }

    private static let names: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "esc", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
    ]

    private func show(_ e: NSEvent) {
        let f = e.modifierFlags
        var mods = ""
        if f.contains(.control) { mods += "⌃" }
        if f.contains(.option) { mods += "⌥" }
        if f.contains(.shift) { mods += "⇧" }
        if f.contains(.command) { mods += "⌘" }
        // Without ⌘/⌃/⌥ a key is ordinary typing; shown only in "all keys" mode (passwords stay off the video otherwise).
        let isShortcut = f.contains(.command) || f.contains(.control) || f.contains(.option)
        guard allKeys || isShortcut || KeystrokeOverlay.names[e.keyCode] != nil else { return }
        let key = KeystrokeOverlay.names[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
        guard !key.isEmpty else { return }
        label.stringValue = mods + " " + key
        label.sizeToFit()
        let w = max(64, label.frame.width + 36)
        var frame = panel.frame
        frame.origin.x = frame.midX - w / 2
        frame.size.width = w
        panel.setFrame(frame, display: false)
        panel.contentView?.frame = NSRect(origin: .zero, size: frame.size)
        label.frame = NSRect(x: 18, y: (52 - label.frame.height) / 2, width: w - 36, height: label.frame.height)
        panel.alphaValue = 1
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Motion.run(0.18, Motion.easeOutQuad) { self?.panel.animator().alphaValue = 0 }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        hideWork?.cancel()
        panel.orderOut(nil)
    }
}

/// Remembers where and when the user clicked during a recording, for the auto-zoom in Studio.
/// Saved next to the movie as `<movie>.clicks.json`: times in seconds, positions as fractions of the area (top-left origin).
final class ClickLog {
    private var monitors: [Any] = []
    private var clicks: [(Date, CGPoint)] = []
    private let rect: CGRect

    init(rect: CGRect) {
        self.rect = rect
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.clicks.append((Date(), NSEvent.mouseLocation)) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: handler) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { handler($0); return $0 }) { monitors.append(m) }
    }

    func stop(start: Date?, movie: URL?) {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let start, let movie else { return }
        let list: [[String: Double]] = clicks.compactMap { date, p in
            guard rect.contains(p) else { return nil }
            return ["t": date.timeIntervalSince(start),
                    "x": Double((p.x - rect.minX) / rect.width),
                    "y": Double((rect.maxY - p.y) / rect.height)]
        }
        if let data = try? JSONSerialization.data(withJSONObject: list) { try? data.write(to: ClickLog.sidecar(for: movie)) }
    }

    static func sidecar(for movie: URL) -> URL { movie.appendingPathExtension("clicks.json") }

    static func load(for movie: URL) -> [(t: Double, x: Double, y: Double)] {
        guard let data = try? Data(contentsOf: sidecar(for: movie)),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Double]] else { return [] }
        return list.compactMap { d in
            guard let t = d["t"], let x = d["x"], let y = d["y"] else { return nil }
            return (t, x, y)
        }
    }

    /// Copies the clicks of `from` to `to`, keeping only [start, end] and shifting them to start at 0.
    static func copy(from: URL, to: URL, start: Double, end: Double) {
        let list = load(for: from).filter { $0.t >= start && $0.t <= end }.map { ["t": $0.t - start, "x": $0.x, "y": $0.y] }
        if let data = try? JSONSerialization.data(withJSONObject: list) { try? data.write(to: sidecar(for: to)) }
    }
}
