import AppKit
import SwiftUI

public struct Shortcut: Equatable {
    public var keyCode: Int
    /// Carbon modifier mask.
    public var modifiers: Int

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// macOS 15 silently ignores global shortcuts whose only modifiers are ⌥ or ⌥⇧, so ⌘ or ⌃ is required.
    public var isUsable: Bool { modifiers & (HotKey.cmd | HotKey.control) != 0 }

    /// Nil unless the event carries ⌘ or ⌃ and a known key.
    public init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0
        if f.contains(.command) { m |= HotKey.cmd }
        if f.contains(.option) { m |= HotKey.option }
        if f.contains(.control) { m |= HotKey.control }
        guard m & (HotKey.cmd | HotKey.control) != 0, Shortcut.names[Int(event.keyCode)] != nil else { return nil }
        if f.contains(.shift) { m |= HotKey.shift }
        self.init(keyCode: Int(event.keyCode), modifiers: m)
    }

    static let names: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 49: "Space", 50: "`",
    ]

    public var display: String {
        var s = ""
        if modifiers & HotKey.control != 0 { s += "⌃" }
        if modifiers & HotKey.option != 0 { s += "⌥" }
        if modifiers & HotKey.shift != 0 { s += "⇧" }
        if modifiers & HotKey.cmd != 0 { s += "⌘" }
        return s + (Shortcut.names[keyCode] ?? "?")
    }

    /// Shows the shortcut next to a menu item.
    public func apply(to item: NSMenuItem) {
        let name = Shortcut.names[keyCode] ?? ""
        item.keyEquivalent = name == "Space" ? " " : name.lowercased()
        var mask: NSEvent.ModifierFlags = []
        if modifiers & HotKey.control != 0 { mask.insert(.control) }
        if modifiers & HotKey.option != 0 { mask.insert(.option) }
        if modifiers & HotKey.shift != 0 { mask.insert(.shift) }
        if modifiers & HotKey.cmd != 0 { mask.insert(.command) }
        item.keyEquivalentModifierMask = mask
    }
}

/// Registry of user-rebindable global shortcuts, persisted in UserDefaults.
public final class Shortcuts: ObservableObject {
    public static let shared = Shortcuts()

    struct Action {
        let id: String
        let title: String
        let fallback: Shortcut
        let handler: () -> Void
    }

    @Published private(set) var actions: [Action] = []
    @Published private(set) var current: [String: Shortcut] = [:]
    private var keys: [String: HotKey] = [:]

    public func register(id: String, title: String, default fallback: Shortcut, handler: @escaping () -> Void) {
        actions.append(Action(id: id, title: title, fallback: fallback, handler: handler))
        var s = fallback
        if let raw = UserDefaults.standard.string(forKey: "shortcut." + id) {
            let parts = raw.split(separator: ",").compactMap { Int($0) }
            if parts.count == 2 {
                let saved = Shortcut(keyCode: parts[0], modifiers: parts[1])
                // Older ⌥⇧ shortcuts no longer fire on macOS 15; fall back to the default.
                if saved.isUsable { s = saved } else { UserDefaults.standard.removeObject(forKey: "shortcut." + id) }
            }
        }
        bind(id, s, handler)
    }

    public func shortcut(_ id: String) -> Shortcut? { current[id] }

    /// Pass nil to restore the default.
    public func set(_ shortcut: Shortcut?, for id: String) {
        guard let action = actions.first(where: { $0.id == id }) else { return }
        if let shortcut {
            UserDefaults.standard.set("\(shortcut.keyCode),\(shortcut.modifiers)", forKey: "shortcut." + id)
        } else {
            UserDefaults.standard.removeObject(forKey: "shortcut." + id)
        }
        bind(id, shortcut ?? action.fallback, action.handler)
    }

    private func bind(_ id: String, _ s: Shortcut, _ handler: @escaping () -> Void) {
        keys[id]?.unregister()
        keys[id] = HotKey(keyCode: s.keyCode, modifiers: s.modifiers, handler: handler)
        current[id] = s
    }
}

struct RecorderButton: View {
    let id: String
    @ObservedObject var shortcuts = Shortcuts.shared
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: toggle) {
            Text(recording ? "Type shortcut…" : (shortcuts.current[id]?.display ?? "—"))
                .font(.system(size: 12, weight: .medium, design: recording ? .default : .monospaced))
                .foregroundStyle(recording ? Color.accentColor : .primary)
                .frame(width: 120, height: 26)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: recording ? 1.5 : 0))
        }
        .buttonStyle(PressStyle())
        .onDisappear(perform: stop)
    }

    private func toggle() {
        if recording { stop(); return }
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            if let s = Shortcut(event: e) {
                shortcuts.set(s, for: id)
                stop()
            } else {
                NSSound.beep() // needs ⌘ or ⌃
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

struct SettingsView: View {
    @ObservedObject var shortcuts = Shortcuts.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Keyboard Shortcuts").font(.system(size: 13, weight: .semibold))
            ForEach(shortcuts.actions, id: \.id) { action in
                HStack {
                    Text(tr(action.title)).font(.system(size: 13))
                    Spacer()
                    RecorderButton(id: action.id)
                    Button { shortcuts.set(nil, for: action.id) } label: {
                        Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 22)
                    }
                    .buttonStyle(PressStyle()).help("Restore default")
                    .opacity(shortcuts.current[action.id] == action.fallback ? 0.25 : 0.8)
                }
            }
            Text("Click a shortcut, then press the new keys. Esc cancels. Shortcuts need ⌘ or ⌃ (macOS ignores ⌥-only ones).")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 4)
        }
        .padding(20)
        .frame(width: 400)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

public enum SettingsWindow {
    private static var window: NSWindow?

    public static func show(title: String) {
        if window == nil {
            let host = NSHostingView(rootView: SettingsView())
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = title
            w.contentView = host
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// For self-tests: call after `show`.
    public static func snapshot() -> Data? { window?.contentView?.snapshotPNG() }
}
