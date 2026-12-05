import AppKit
import Common
import SwiftUI
import UniformTypeIdentifiers

/// Clipboard / disk output shared by overlay, annotator and pins.
enum Output {
    static func copy(png: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
    }

    static func copy(url: URL) {
        if let data = try? Data(contentsOf: url) { copy(png: data) }
    }

    static func desktopURL(prefix: String, ext: String) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let stamp = f.string(from: Date())
        var url = desktop.appendingPathComponent("\(prefix) \(stamp).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = desktop.appendingPathComponent("\(prefix) \(stamp) \(n).\(ext)")
            n += 1
        }
        return url
    }

    @discardableResult
    static func save(png: Data) -> URL? {
        let url = desktopURL(prefix: "Glimpse", ext: "png")
        do { try png.write(to: url); return url } catch { return nil }
    }
}

final class ClickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

enum OverlayAction {
    case copy, save, saveGIF, edit, pin, close, closeAll
    /// Another screenshot (or image file) was dropped onto this one.
    case combine([URL])
}

struct OverlayButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
                .frame(width: 30, height: 26)
                .background(.primary.opacity(hovered ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(tr(help))
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
    }
}

/// Where the capture list sits and whether cards close by themselves.
enum ListSettings {
    static var onRight: Bool {
        get { UserDefaults.standard.bool(forKey: "listOnRight") }
        set { UserDefaults.standard.set(newValue, forKey: "listOnRight") }
    }
    /// Seconds after which a card closes itself; 0 = never.
    static var autoClose: Int {
        get { UserDefaults.standard.integer(forKey: "listAutoClose") }
        set { UserDefaults.standard.set(newValue, forKey: "listAutoClose") }
    }
}

struct OverlayItem: Identifiable {
    let id = UUID()
    var added = Date()
    var url: URL
    /// The screenshot itself, or the poster frame of a recording.
    var image: NSImage
    /// Set for recordings: length in seconds.
    var duration: Double?
    /// Hidden from the list while its editor window is open; comes back when that closes.
    var editing = false

    var isVideo: Bool { duration != nil }

    static let width: CGFloat = 240
    var height: CGFloat {
        min(190, max(70, OverlayItem.width * image.size.height / max(1, image.size.width))) + 34
    }
}

struct OverlayView: View {
    let item: OverlayItem
    let actions: (OverlayAction) -> Void
    @State private var dropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: item.image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.22))
                .overlay {
                    if let d = item.duration {
                        ZStack(alignment: .bottomTrailing) {
                            Image(systemName: "play.circle.fill").font(.system(size: 34))
                                .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.45))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Text(String(format: "%d:%02d", Int(d) / 60, Int(d) % 60))
                                .font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(.black.opacity(0.6), in: Capsule()).padding(6)
                        }
                    }
                }
                // Native AppKit drag: browsers (Basecamp, Slack web, Gmail…) need a plain file URL, which the
                // SwiftUI file promise from .onDrag doesn't give them.
                .overlay { FileDragSource(url: item.url, preview: item.image, onDoubleClick: { actions(.edit) }) }
                // Drop another screenshot here to combine the two in the editor.
                .onDrop(of: [.fileURL], isTargeted: item.isVideo ? nil : $dropTarget) { providers in
                    guard !item.isVideo else { return false }
                    var urls: [URL] = []
                    let group = DispatchGroup()
                    for p in providers {
                        group.enter()
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            DispatchQueue.main.async { if let url { urls.append(url) }; group.leave() }
                        }
                    }
                    group.notify(queue: .main) {
                        let images = urls.filter { $0 != item.url && NSImage(contentsOf: $0) != nil }
                        if !images.isEmpty { actions(.combine(images)) }
                    }
                    return true
                }
                .overlay {
                    if dropTarget {
                        ZStack {
                            Color.accentColor.opacity(0.28)
                            Label("Combine", systemImage: "rectangle.on.rectangle")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(.black.opacity(0.55), in: Capsule())
                        }
                        .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 2) {
                OverlayButton(symbol: "doc.on.doc", help: "Copy") { actions(.copy) }
                OverlayButton(symbol: "square.and.arrow.down", help: "Save to Desktop") { actions(.save) }
                if item.isVideo {
                    OverlayButton(symbol: "scissors", help: "Edit recording") { actions(.edit) }
                } else {
                    OverlayButton(symbol: "pencil.tip.crop.circle", help: "Annotate") { actions(.edit) }
                    OverlayButton(symbol: "pin", help: "Pin on screen") { actions(.pin) }
                }
                Spacer()
                OverlayButton(symbol: "xmark", help: "Close") { actions(.close) }
            }
            .padding(.horizontal, 5)
            .frame(height: 34)
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1))
    }
}

final class OverlayModel: ObservableObject {
    @Published var items: [OverlayItem] = []
    var visible: [OverlayItem] { items.filter { !$0.editing } }
}

struct OverlayListView: View {
    @ObservedObject var model: OverlayModel
    let actions: (OverlayItem, OverlayAction) -> Void

    static let spacing: CGFloat = 12
    static let pad: CGFloat = 16

    private var transition: AnyTransition {
        // Enter from the screen edge the list lives on; leave the same way, shorter. Reduce Motion: fade only.
        let dir: CGFloat = ListSettings.onRight ? 1 : -1
        return Motion.reduced ? .opacity : .asymmetric(insertion: .offset(x: 24 * dir).combined(with: .opacity),
                                                       removal: .offset(x: 16 * dir).combined(with: .opacity))
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: OverlayListView.spacing) {
                    ForEach(model.visible) { item in
                        OverlayView(item: item) { actions(item, $0) }
                            .frame(width: OverlayItem.width, height: item.height)
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                            .contextMenu {
                                Button("Copy") { actions(item, .copy) }
                                Button("Save to Desktop") { actions(item, .save) }
                                if item.isVideo { Button("Save as GIF") { actions(item, .saveGIF) } }
                                Button(item.isVideo ? "Edit Recording" : "Annotate") { actions(item, .edit) }
                                if !item.isVideo {
                                    Button("Pin on Screen") { actions(item, .pin) }
                                    let others = model.visible.filter { $0.id != item.id && !$0.isVideo }
                                    if !others.isEmpty {
                                        Button("Combine with All Screenshots") { actions(item, .combine(others.map(\.url))) }
                                    }
                                }
                                Divider()
                                Button("Close") { actions(item, .close) }
                                Button("Close All") { actions(item, .closeAll) }
                            }
                            .transition(transition)
                    }
                }
                .padding(OverlayListView.pad)
                // Newest capture sits at the bottom, next to the screen corner; older ones scroll up.
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .bottom)
            }
            .defaultScrollAnchor(.bottom)
        }
    }
}

/// Scrollable list of captures in the bottom-left corner. Items stay until the user closes them.
final class OverlayStack {
    private let model = OverlayModel()
    private var panel: NSPanel?
    private var hidden = false

    var count: Int { model.items.count }

    /// Our own window, so a recording can leave it out.
    var windowNumber: Int? { panel?.windowNumber }

    private func makePanel() -> NSPanel {
        let panel = ClickPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: OverlayListView(model: model) { [weak self] item, action in
            self?.handle(item, action)
        })
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// The panel hugs its content and stops growing at the screen height; past that the list scrolls.
    func frame(for items: [OverlayItem]) -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? .zero
        let pad = OverlayListView.pad
        let content = items.reduce(0) { $0 + $1.height } + CGFloat(max(0, items.count - 1)) * OverlayListView.spacing + pad * 2
        let x = ListSettings.onRight ? visible.maxX - 20 - OverlayItem.width - pad : visible.minX + 20 - pad
        return NSRect(x: x, y: visible.minY + 20 - pad,
                      width: OverlayItem.width + pad * 2, height: min(content, visible.height - 8))
    }

    private func fit(_ items: [OverlayItem]) {
        if panel == nil { panel = makePanel() }
        guard let panel else { return }
        if items.isEmpty { panel.orderOut(nil); return }
        panel.setFrame(frame(for: items), display: true)
        panel.alphaValue = hidden ? 0 : 1
        panel.orderFrontRegardless()
    }

    /// Shrinks the panel once an exit animation has played.
    private func fitAfterExit() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.fit(self.model.visible)
        }
    }

    func add(url: URL, poster: NSImage? = nil, duration: Double? = nil) {
        if let i = model.items.firstIndex(where: { $0.url == url }) {
            // Re-opened from history: don't duplicate it.
            if model.items[i].editing { return }
            fit(model.visible)
            return
        }
        guard let image = poster ?? NSImage(contentsOf: url), image.size.width > 0 else { return }
        let item = OverlayItem(url: url, image: image, duration: duration)
        if sweeper == nil {
            sweeper = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sweep() }
        }
        // Reserve the room first (invisible: content is bottom-anchored), then let the card slide in.
        fit(model.visible + [item])
        withAnimation(.easeOutExpo(0.28)) { model.items.append(item) }
    }

    /// Thumbnails are hidden while capturing so they don't end up in the screenshot.
    func setHidden(_ hidden: Bool) {
        self.hidden = hidden
        panel?.alphaValue = hidden ? 0 : 1
    }

    /// Cards closed recently, newest last, so they can be brought back.
    private var closed: [OverlayItem] = []
    private var sweeper: Timer?

    var canRestore: Bool { !closed.isEmpty }

    private func remove(where match: @escaping (OverlayItem) -> Bool) {
        let gone = model.items.filter(match)
        closed.append(contentsOf: gone.filter { FileManager.default.fileExists(atPath: $0.url.path) })
        if closed.count > 30 { closed.removeFirst(closed.count - 30) }
        withAnimation(.easeOutQuad(0.16)) { model.items.removeAll(where: match) }
        fitAfterExit()
    }

    /// Brings back the most recently closed card.
    func restore() {
        guard var item = closed.popLast() else { return }
        item.added = Date()
        item.editing = false
        fit(model.visible + [item])
        withAnimation(.easeOutExpo(0.28)) { model.items.append(item) }
    }

    /// Moves the list to the other side of the screen.
    func relayout() { fit(model.visible) }

    /// Closes cards older than the auto-close time, unless the pointer is over the list.
    private func sweep() {
        let limit = ListSettings.autoClose
        guard limit > 0, let panel, panel.isVisible, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        let cutoff = Date().addingTimeInterval(-Double(limit))
        if model.items.contains(where: { !$0.editing && $0.added < cutoff }) {
            remove { !$0.editing && $0.added < cutoff }
        }
    }

    private func beginEditing(_ id: UUID) {
        guard let i = model.items.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.easeOutQuad(0.16)) { model.items[i].editing = true }
        fitAfterExit()
    }

    /// Brings an item back into the list after its editor closed, with its updated content.
    private func endEditing(_ id: UUID, url: URL? = nil, image: NSImage? = nil, duration: Double? = nil) {
        guard let i = model.items.firstIndex(where: { $0.id == id }) else { return }
        if let url { model.items[i].url = url }
        if let image { model.items[i].image = image }
        if let duration { model.items[i].duration = duration }
        var all = model.visible
        all.append(model.items[i])
        fit(all)
        model.items[i].added = Date()
        withAnimation(.easeOutExpo(0.28)) { model.items[i].editing = false }
    }

    private func handle(_ item: OverlayItem, _ action: OverlayAction) {
        let id = item.id, url = item.url
        switch action {
        case .copy:
            if item.isVideo {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([url as NSURL])
            } else {
                Output.copy(url: url)
            }
            Toast.show("Copied")
        case .save:
            if item.isVideo {
                let dest = Output.desktopURL(prefix: "Glimpse Recording", ext: "mp4")
                if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { Toast.show("Recording saved to Desktop") }
            } else if let data = try? Data(contentsOf: url), Output.save(png: data) != nil {
                Toast.show("Saved to Desktop")
            }
        case .saveGIF:
            Video.saveGIF(from: url)
        case .combine(let others):
            // Opens the editor with the other images placed next to this one; the result replaces this screenshot.
            let opened = Annotator.open(url: url, combining: others) { [weak self] result in
                var image: NSImage?
                if let result {
                    try? result.write(to: url)
                    image = NSImage(data: result)
                }
                self?.endEditing(id, image: image)
            }
            if opened != nil { beginEditing(id) }
        case .edit:
            // The thumbnail steps aside while it is being edited and returns (updated) when the editor closes.
            if item.isVideo {
                let opened = VideoEditor.open(url: url) { [weak self] newURL in
                    guard let newURL else { self?.endEditing(id); return }
                    Task { @MainActor in
                        let poster = await Video.poster(newURL)
                        self?.endEditing(id, url: newURL, image: poster?.image, duration: poster?.duration)
                    }
                }
                if opened != nil { beginEditing(id) }
            } else {
                let opened = Annotator.open(url: url) { [weak self] result in
                    var image: NSImage?
                    if let result {
                        try? result.write(to: url)
                        image = NSImage(data: result)
                    }
                    self?.endEditing(id, image: image)
                }
                if opened != nil { beginEditing(id) }
            }
        case .pin:
            PinWindow.open(url: url)
        case .close:
            remove { $0.id == id }
        case .closeAll:
            remove { !$0.editing }
        }
    }
}

// MARK: - Pinned screenshots

final class PinView: NSView {
    let image: NSImage
    let url: URL

    init(image: NSImage, url: URL) {
        self.image = image
        self.url = url
        super.init(frame: NSRect(origin: .zero, size: image.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) { image.draw(in: bounds) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { PinWindow.close(window) } else { window?.makeKey(); window?.performDrag(with: event) }
    }

    /// Scroll to resize, ⌥-scroll to change opacity. Direct manipulation: follows the wheel, no easing.
    override func scrollWheel(with event: NSEvent) {
        guard let w = window else { return }
        if event.modifierFlags.contains(.option) {
            w.alphaValue = min(1, max(0.2, w.alphaValue + event.scrollingDeltaY * 0.01))
            return
        }
        let factor = 1 + event.scrollingDeltaY * 0.01
        var f = w.frame
        let newW = min(max(80, f.width * factor), image.size.width * 3)
        let newH = newW * image.size.height / image.size.width
        f.origin.x -= (newW - f.width) / 2
        f.origin.y -= (newH - f.height) / 2
        f.size = NSSize(width: newW, height: newH)
        w.setFrame(f, display: true)
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copyImage), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Annotate", action: #selector(annotate), keyEquivalent: "").target = self
        let opacity = menu.addItem(withTitle: "Opacity", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for pct in [100, 80, 60, 40] {
            let item = sub.addItem(withTitle: "\(pct)%", action: #selector(setOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = pct
            item.state = Int(((window?.alphaValue ?? 1) * 100).rounded()) == pct ? .on : .off
        }
        opacity.submenu = sub
        menu.addItem(withTitle: "Lock (Click Through)", action: #selector(lock), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close", action: #selector(closePin), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func setOpacity(_ sender: NSMenuItem) { window?.alphaValue = CGFloat(sender.tag) / 100 }

    /// Clicks pass through to the apps underneath until the pin is unlocked from the menu bar.
    @objc private func lock() {
        guard let window else { return }
        window.ignoresMouseEvents = true
        PinWindow.locked.append(window)
        Toast.show("Pin locked — unlock it from the Glimpse menu")
    }

    /// Arrow keys move the pin by 1 pt (10 with ⇧), Esc closes it.
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        guard let w = window else { return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var o = w.frame.origin
        switch event.keyCode {
        case 123: o.x -= step
        case 124: o.x += step
        case 125: o.y -= step
        case 126: o.y += step
        case 53: PinWindow.close(w); return
        default: super.keyDown(with: event); return
        }
        w.setFrameOrigin(o)
    }

    @objc private func copyImage() { Output.copy(url: url); Toast.show("Copied") }
    override func mouseUp(with event: NSEvent) { window?.makeKey() }
    @objc private func annotate() { Annotator.open(url: url) }
    @objc private func closePin() { PinWindow.close(window) }
}

final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

enum PinWindow {
    private static var pins: [NSPanel] = []
    /// Pins that let clicks through; unlocked all at once from the menu.
    static var locked: [NSWindow] = []

    static func unlockAll() {
        locked.forEach { $0.ignoresMouseEvents = false }
        locked = []
    }

    /// `from` is the on-screen frame the pin should grow out of (its thumbnail), for object permanence.
    static func open(url: URL, from: NSRect? = nil) {
        guard let image = NSImage(contentsOf: url) else { return }
        let visible = NSScreen.main?.visibleFrame ?? .zero
        let scale = min(1, visible.width * 0.6 / image.size.width, visible.height * 0.6 / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let target = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let panel = PinPanel(contentRect: target, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = PinView(image: image, url: url)
        if let from, !Motion.reduced {
            panel.setFrame(from, display: true)
            panel.orderFrontRegardless()
            Motion.run(0.32) { panel.animator().setFrame(target, display: true) }
        } else {
            // No origin to grow from: start almost full size, never from nothing.
            panel.alphaValue = 0
            if !Motion.reduced { panel.setFrame(target.insetBy(dx: target.width * 0.02, dy: target.height * 0.02), display: true) }
            panel.orderFrontRegardless()
            Motion.run(0.2) {
                panel.animator().alphaValue = 1
                panel.animator().setFrame(target, display: true)
            }
        }
        pins.append(panel)
        pins.removeAll { !$0.isVisible }
    }

    static func close(_ window: NSWindow?) {
        guard let window else { return }
        locked.removeAll { $0 === window }
        Motion.run(0.14, Motion.easeOutQuad, { window.animator().alphaValue = 0 }) { window.orderOut(nil) }
    }
}


// MARK: - Dragging a capture out

/// Drags the capture's file like Finder does (public.file-url + the image itself), under a readable name.
/// Also handles the double-click that opens the editor, since it sits on top of the picture.
struct FileDragSource: NSViewRepresentable {
    let url: URL
    let preview: NSImage
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DragSourceView { DragSourceView() }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.url = url
        view.preview = preview
        view.onDoubleClick = onDoubleClick
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var url: URL?
    var preview: NSImage?
    var onDoubleClick: () -> Void = {}
    private var downAt: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick(); return }
        downAt = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) { downAt = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, let url else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
        downAt = nil
        let file = DragSourceView.namedCopy(of: url)
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        // A small picture under the pointer, sized like the card's image.
        let size = bounds.size
        let frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        item.setDraggingFrame(frame, contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : [.copy, .generic]
    }

    /// Temp files are named by UUID; give the dropped file a name people recognise, e.g. "Screenshot 2026-12-05 at 14.03.12.png".
    static func namedCopy(of url: URL) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Glimpse Drag", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let video = ["mp4", "mov", "gif"].contains(url.pathExtension.lowercased())
        let name = (video ? "Recording " : "Screenshot ") + f.string(from: date) + "." + url.pathExtension
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        if (try? FileManager.default.linkItem(at: url, to: dest)) == nil {
            guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return url }
        }
        return dest
    }
}
