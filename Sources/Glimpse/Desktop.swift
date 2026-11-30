import AppKit
import Common

/// Hides desktop icons by covering them with a copy of the wallpaper, just above the icon layer.
/// Nothing in Finder is changed, so quitting the app always brings the icons back.
enum DesktopIcons {
    private static var covers: [NSWindow] = []

    static var hidden: Bool { !covers.isEmpty }

    static func toggle() {
        if hidden {
            covers.forEach { $0.orderOut(nil) }
            covers = []
            return
        }
        for screen in NSScreen.screens {
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) else { continue }
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            view.layer?.contents = image
            view.layer?.contentsGravity = .resizeAspectFill
            view.layer?.masksToBounds = true
            w.contentView = view
            w.orderFront(nil)
            covers.append(w)
        }
        if covers.isEmpty { Toast.show("Could not read the wallpaper") }
    }
}
