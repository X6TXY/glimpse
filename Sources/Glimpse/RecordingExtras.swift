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
    static func make(in rect: CGRect) async -> WebcamBubble? {
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        return await MainActor.run { WebcamBubble(input: input, rect: rect) }
    }

    private init?(input: AVCaptureDeviceInput, rect: CGRect) {
        guard session.canAddInput(input) else { return nil }
        session.addInput(input)
        let side = max(110, min(200, min(rect.width, rect.height) * 0.28))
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
        preview.cornerRadius = side / 2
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
