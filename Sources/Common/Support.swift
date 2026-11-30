import AppKit
import ServiceManagement

/// "Launch at Login" backed by SMAppService (works only from an .app bundle).
public enum LaunchAtLogin {
    public static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    public static func toggle() {
        do {
            if isEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            Toast.show("Could not change login item")
        }
    }
}

public extension NSView {
    /// Renders the view offscreen into PNG data (used by self-tests).
    func snapshotPNG() -> Data? {
        layoutSubtreeIfNeeded()
        guard let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}
