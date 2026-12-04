import AppKit
import SwiftUI

/// Shared motion vocabulary: strong custom curves, short durations, opacity-only under Reduce Motion.
public enum Motion {
    public static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Entering / exiting the screen.
    public static let easeOutExpo = CAMediaTimingFunction(controlPoints: 0.19, 1, 0.22, 1)
    /// Small, quick exits and presses.
    public static let easeOutQuad = CAMediaTimingFunction(controlPoints: 0.25, 0.46, 0.45, 0.94)
    /// Things that move while staying on screen.
    public static let easeInOutCubic = CAMediaTimingFunction(controlPoints: 0.645, 0.045, 0.355, 1)

    public static func run(_ duration: Double, _ curve: CAMediaTimingFunction = easeOutExpo,
                           _ changes: () -> Void, completion: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = curve
            ctx.allowsImplicitAnimation = true
            changes()
        }, completionHandler: completion)
    }
}

public extension Animation {
    static func easeOutExpo(_ d: Double) -> Animation { .timingCurve(0.19, 1, 0.22, 1, duration: d) }
    static func easeOutQuad(_ d: Double) -> Animation { .timingCurve(0.25, 0.46, 0.45, 0.94, duration: d) }
    static func easeInOutCubic(_ d: Double) -> Animation { .timingCurve(0.645, 0.045, 0.355, 1, duration: d) }
    /// CSS `ease`, for hover / colour changes.
    static var hover: Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.12) }
}

/// Press feedback that is felt, not seen.
public struct PressStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOutQuad(0.15), value: configuration.isPressed)
    }
}

/// Small fading HUD message.
public enum Toast {
    private static var panel: NSPanel?

    public static func show(_ text: String) {
        panel?.orderOut(nil)
        let label = NSTextField(labelWithString: tr(text))
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 36, height: 38)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        bg.material = .hudWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = size.height / 2
        bg.layer?.masksToBounds = true
        label.setFrameOrigin(NSPoint(x: 18, y: (size.height - label.frame.height) / 2))
        bg.addSubview(label)
        p.contentView = bg

        let visible = NSScreen.main?.visibleFrame ?? .zero
        let target = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 90)
        // Enter: fade + 8pt rise on a strong ease-out. Reduce Motion keeps only the fade.
        p.alphaValue = 0
        p.setFrameOrigin(Motion.reduced ? target : NSPoint(x: target.x, y: target.y - 8))
        p.orderFrontRegardless()
        Motion.run(0.2) {
            p.animator().alphaValue = 1
            p.animator().setFrameOrigin(target)
        }
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            guard panel === p else { return }
            // Exit is shorter and simpler than the entrance.
            Motion.run(0.15, Motion.easeOutQuad, { p.animator().alphaValue = 0 }) {
                p.orderOut(nil)
                if panel === p { panel = nil }
            }
        }
    }
}
