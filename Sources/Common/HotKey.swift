import AppKit
import Carbon.HIToolbox

/// Global hotkey via Carbon. Needs no special permissions.
public final class HotKey {
    public static let cmd = cmdKey, shift = shiftKey, option = optionKey, control = controlKey

    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var installed = false
    private var ref: EventHotKeyRef?
    private let id: UInt32

    public init(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) {
        HotKey.install()
        id = HotKey.nextID
        HotKey.nextID += 1
        HotKey.handlers[id] = handler
        let hkID = EventHotKeyID(signature: 0x4453_4B54, id: id)
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetEventDispatcherTarget(), 0, &ref)
    }

    public func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        HotKey.handlers[id] = nil
    }

    deinit { unregister() }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKey.handlers[id.id]?()
            return noErr
        }, 1, &spec, nil, nil)
    }
}
