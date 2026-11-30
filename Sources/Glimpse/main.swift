import AppKit
import AVFoundation
import Common
import SwiftUI
import Vision

enum CaptureMode { case area, window, fullscreen, text }

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private let overlays = OverlayStack()
    private let recorder = Recorder()
    private var recordTimer: Timer?
    private var clickHighlighter: ClickHighlighter?
    private var webcam: WebcamBubble?
    private var clicksItem: NSMenuItem!
    private var webcamItem: NSMenuItem!
    private var busy = false
    private var recent: [URL] = []
    private var shortcutItems: [String: NSMenuItem] = [:]
    private var copyItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var previousItem: NSMenuItem!
    private var desktopItem: NSMenuItem!
    private var recentMenu = NSMenu()
    private let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Glimpse", isDirectory: true)

    private var autoCopy: Bool {
        get { UserDefaults.standard.object(forKey: "autoCopy") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoCopy") }
    }

    private var highlightClicks: Bool {
        get { UserDefaults.standard.object(forKey: "highlightClicks") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "highlightClicks") }
    }

    private var showWebcam: Bool {
        get { UserDefaults.standard.bool(forKey: "showWebcam") }
        set { UserDefaults.standard.set(newValue, forKey: "showWebcam") }
    }

    /// Last captured area, global Cocoa coordinates.
    private var lastArea: CGRect? {
        get { UserDefaults.standard.string(forKey: "lastArea").map(NSRectFromString).flatMap { $0.width > 4 ? $0 : nil } }
        set { UserDefaults.standard.set(newValue.map { NSStringFromRect($0) }, forKey: "lastArea") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest"), args.count > i + 1 {
            registerShortcuts()
            selfTest(outDir: URL(fileURLWithPath: args[i + 1]))
            return
        }
        if let i = args.firstIndex(of: "--trim"), args.count > i + 2 {
            Task {
                let ok = await Video.trim(from: URL(fileURLWithPath: args[i + 1]), to: URL(fileURLWithPath: args[i + 2]),
                                          start: CMTime(seconds: 1, preferredTimescale: 600), end: CMTime(seconds: 3, preferredTimescale: 600))
                let poster = await Video.poster(URL(fileURLWithPath: args[i + 2]))
                print("trim ok=\(ok) duration=\(poster?.duration ?? -1)")
                exit(ok ? 0 : 1)
            }
            return
        }
        if let i = args.firstIndex(of: "--gif"), args.count > i + 2 {
            Task {
                let ok = await GIF.make(from: URL(fileURLWithPath: args[i + 1]), to: URL(fileURLWithPath: args[i + 2]))
                exit(ok ? 0 : 1)
            }
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIdleIcon()
        registerShortcuts()

        menu = NSMenu()
        menu.delegate = self
        add("Capture Area", "rectangle.dashed", #selector(captureArea), shortcut: "area")
        previousItem = add("Capture Previous Area", "arrow.clockwise", #selector(capturePrevious), shortcut: "previous")
        add("Capture Fullscreen", "display", #selector(captureFullscreen), shortcut: "fullscreen")
        add("Capture Window", "macwindow", #selector(captureWindow), shortcut: "window")
        add("Self-Timer (5 s)", "timer", #selector(captureDelayed))
        add("Capture Text (OCR)", "text.viewfinder", #selector(captureText), shortcut: "text")
        add("Record Screen", "video", #selector(toggleRecording), shortcut: "record")
        menu.addItem(.separator())
        desktopItem = add("Hide Desktop Icons", "eye.slash", #selector(toggleDesktopIcons))
        menu.addItem(.separator())
        add("Open…", "square.and.pencil", #selector(openImage))
        add("Annotate Clipboard Image", "doc.on.clipboard", #selector(annotateClipboard))
        add("Pin Clipboard Image", "pin", #selector(pinClipboard))
        menu.addItem(.separator())
        let recentItem = add("Capture History", "clock.arrow.circlepath", nil)
        recentItem.submenu = recentMenu
        menu.addItem(.separator())
        copyItem = add("Copy to Clipboard After Capture", nil, #selector(toggleAutoCopy))
        clicksItem = add("Highlight Clicks in Recordings", nil, #selector(toggleClicks))
        webcamItem = add("Show Webcam in Recordings", nil, #selector(toggleWebcam))
        loginItem = add("Launch at Login", nil, #selector(toggleLogin))
        let settings = add("Settings…", nil, #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(withTitle: "Quit Glimpse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        recorder.onFailure = { [weak self] error in
            self?.endRecordingUI()
            Toast.show("Recording failed: \(error.localizedDescription)")
        }
    }

    /// Global shortcuts, rebindable in Settings. Defaults: ⇧⌘S for area, ⌥⇧2…6 for the rest.
    private func registerShortcuts() {
        let mods = HotKey.option | HotKey.shift
        let s = Shortcuts.shared
        s.register(id: "area", title: "Capture Area", default: Shortcut(keyCode: 1, modifiers: HotKey.cmd | HotKey.shift)) { [weak self] in self?.capture(.area) }
        s.register(id: "window", title: "Capture Window", default: Shortcut(keyCode: 19, modifiers: mods)) { [weak self] in self?.capture(.window) }
        s.register(id: "fullscreen", title: "Capture Fullscreen", default: Shortcut(keyCode: 20, modifiers: mods)) { [weak self] in self?.capture(.fullscreen) }
        s.register(id: "text", title: "Capture Text (OCR)", default: Shortcut(keyCode: 21, modifiers: mods)) { [weak self] in self?.capture(.text) }
        s.register(id: "record", title: "Record Screen / Stop", default: Shortcut(keyCode: 23, modifiers: mods)) { [weak self] in self?.toggleRecording() }
        s.register(id: "previous", title: "Capture Previous Area", default: Shortcut(keyCode: 22, modifiers: mods)) { [weak self] in self?.capturePrevious() }
    }

    /// `open -a Glimpse image.png` or dropping an image on the app opens it in the annotator.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { Annotator.open(url: $0) }
    }

    @discardableResult
    private func add(_ title: String, _ symbol: String?, _ action: Selector?, shortcut: String? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if let shortcut { shortcutItems[shortcut] = item }
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for (id, item) in shortcutItems { Shortcuts.shared.shortcut(id)?.apply(to: item) }
        copyItem.state = autoCopy ? .on : .off
        clicksItem.state = highlightClicks ? .on : .off
        webcamItem.state = showWebcam ? .on : .off
        loginItem.state = LaunchAtLogin.isEnabled ? .on : .off
        previousItem.isHidden = lastArea == nil
        desktopItem.title = DesktopIcons.hidden ? "Show Desktop Icons" : "Hide Desktop Icons"
        desktopItem.image = NSImage(systemSymbolName: DesktopIcons.hidden ? "eye" : "eye.slash", accessibilityDescription: nil)
        recentMenu.removeAllItems()
        recent = recent.filter { FileManager.default.fileExists(atPath: $0.path) }
        if recent.isEmpty { recentMenu.addItem(withTitle: "No captures yet", action: nil, keyEquivalent: "") }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        for (i, url) in recent.enumerated() {
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let item = recentMenu.addItem(withTitle: f.string(from: date), action: #selector(reopen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            if let img = NSImage(contentsOf: url) {
                let h: CGFloat = 36
                item.image = NSImage(size: NSSize(width: min(90, h * img.size.width / max(1, img.size.height)), height: h), flipped: false) {
                    img.draw(in: $0)
                    return true
                }
            }
        }
    }

    @objc private func reopen(_ sender: NSMenuItem) {
        if recent.indices.contains(sender.tag) { overlays.add(url: recent[sender.tag]) }
    }

    @objc private func captureArea() { capture(.area) }
    @objc private func captureWindow() { capture(.window) }
    @objc private func captureFullscreen() { capture(.fullscreen) }
    @objc private func captureText() { capture(.text) }
    @objc private func toggleAutoCopy() { autoCopy.toggle() }
    @objc private func toggleClicks() { highlightClicks.toggle() }
    @objc private func toggleWebcam() { showWebcam.toggle() }
    @objc private func toggleLogin() { LaunchAtLogin.toggle() }
    @objc private func toggleDesktopIcons() { DesktopIcons.toggle() }
    @objc private func openSettings() { SettingsWindow.show(title: "Glimpse Settings") }

    @objc private func captureDelayed() {
        guard hasScreenAccess() else { return }
        Toast.show("Capturing in 5 seconds…")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.capture(.fullscreen) }
    }

    @objc private func capturePrevious() {
        guard let rect = lastArea else { Toast.show("No previous area yet"); return }
        guard !busy, hasScreenAccess() else { return }
        busy = true
        overlays.setHidden(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.shoot(["-R", self.cliRect(rect)], mode: .area) }
    }

    private func clipboardImageURL() -> URL? {
        let pb = NSPasteboard.general
        guard let data = pb.data(forType: .png) ?? pb.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: data),
              let png = rep.representation(using: .png, properties: [:]) else {
            Toast.show("No image in clipboard")
            return nil
        }
        let url = tmp.appendingPathComponent(UUID().uuidString + ".png")
        try? png.write(to: url)
        return url
    }

    @objc private func annotateClipboard() { if let url = clipboardImageURL() { Annotator.open(url: url) } }
    @objc private func pinClipboard() { if let url = clipboardImageURL() { PinWindow.open(url: url) } }

    @objc private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { Annotator.open(url: url) }
    }

    // MARK: Capture

    private func hasScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess() // adds Glimpse to the list in System Settings
        showPermissionHelp()
        return false
    }

    private var permissionHelpOpen = false

    /// The permission only takes effect after a relaunch, so walk the user through it instead of a toast.
    private func showPermissionHelp() {
        guard !permissionHelpOpen else { return }
        permissionHelpOpen = true
        defer { permissionHelpOpen = false }
        NSApp.activate(ignoringOtherApps: true)
        var settingsOpened = false
        while true {
            let alert = NSAlert()
            alert.messageText = "Glimpse needs the Screen Recording permission"
            alert.informativeText = """
            1. Open System Settings → Privacy & Security → Screen & System Audio Recording.
            2. Turn Glimpse on. If it is already on, select it, remove it with “–”, then add it again with “+”.
            3. Come back here and click “Relaunch Glimpse” — the permission only applies after a restart.
            """
            if !settingsOpened { alert.addButton(withTitle: "Open System Settings") }
            alert.addButton(withTitle: "Relaunch Glimpse")
            alert.addButton(withTitle: "Cancel")
            let response = alert.runModal()
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + (settingsOpened ? 1 : 0)
            switch index {
            case 0:
                settingsOpened = true
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            case 1:
                relaunch()
                return
            default:
                return
            }
        }
    }

    private func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }

    /// Global Cocoa rect → "x,y,w,h" in the top-left-origin space `screencapture -R` expects.
    private func cliRect(_ r: CGRect) -> String {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        return "\(Int(r.minX)),\(Int(primary - r.maxY)),\(Int(r.width)),\(Int(r.height))"
    }

    private func capture(_ mode: CaptureMode) {
        guard !busy, !AreaSelector.isActive, hasScreenAccess() else { return }
        busy = true
        overlays.setHidden(true)
        switch mode {
        case .area, .text:
            AreaSelector.pick { [weak self] rect, _ in
                guard let self else { return }
                guard let rect else { self.finishCapture(nil, mode: mode); return }
                if mode == .area { self.lastArea = rect }
                self.shoot(["-R", self.cliRect(rect)], mode: mode)
            }
        case .window:
            shoot(["-i", "-W"], mode: mode)
        case .fullscreen:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.shoot(screen.map { ["-R", self.cliRect($0.frame)] } ?? ["-m"], mode: mode)
            }
        }
    }

    private func shoot(_ args: [String], mode: CaptureMode) {
        let url = tmp.appendingPathComponent(UUID().uuidString + ".png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x"] + args + [url.path]
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                self?.finishCapture(FileManager.default.fileExists(atPath: url.path) ? url : nil, mode: mode)
            }
        }
        do { try p.run() } catch {
            finishCapture(nil, mode: mode)
            Toast.show("Capture failed")
        }
    }

    /// `url == nil` means the capture was cancelled.
    private func finishCapture(_ url: URL?, mode: CaptureMode) {
        busy = false
        overlays.setHidden(false)
        guard let url else { return }
        if mode == .text { recognizeText(url); return }
        if autoCopy { Output.copy(url: url) }
        recent.insert(url, at: 0)
        if recent.count > 10 { recent.removeLast(recent.count - 10) }
        overlays.add(url: url)
    }

    private func recognizeText(_ url: URL) {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var lines: [String] = []
            let request = VNRecognizeTextRequest { req, _ in
                lines = (req.results as? [VNRecognizedTextObservation])?.compactMap { $0.topCandidates(1).first?.string } ?? []
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["ru-RU", "en-US"]
            try? VNImageRequestHandler(cgImage: cg).perform([request])
            DispatchQueue.main.async {
                try? FileManager.default.removeItem(at: url)
                guard !lines.isEmpty else { Toast.show("No text found"); return }
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(lines.joined(separator: "\n"), forType: .string)
                Toast.show("Text copied (\(lines.count) lines)")
            }
        }
    }

    // MARK: Recording

    private func setIdleIcon() {
        statusItem.button?.image = MenuIcon.glimpse
        statusItem.button?.setAccessibilityLabel("Glimpse")
        statusItem.button?.contentTintColor = nil
        statusItem.button?.title = ""
    }

    @objc private func toggleRecording() {
        if recorder.isRecording { stopRecording(); return }
        guard !busy, !AreaSelector.isActive, hasScreenAccess() else { return }
        busy = true
        AreaSelector.pick { [weak self] rect, screen in
            guard let self else { return }
            guard let rect, let screen else { self.busy = false; return }
            let url = self.tmp.appendingPathComponent(UUID().uuidString + ".mp4")
            Task { @MainActor in
                // Extras are our own windows that should be part of the video.
                if self.highlightClicks { self.clickHighlighter = ClickHighlighter(screen: screen) }
                if self.showWebcam {
                    self.webcam = await WebcamBubble.make(in: rect)
                    if self.webcam == nil { Toast.show("Camera unavailable — recording without it") }
                }
                let include = [self.clickHighlighter?.windowNumber, self.webcam?.windowNumber].compactMap { $0 }
                do {
                    try await Task.sleep(nanoseconds: 150_000_000) // let the extra windows reach the window server
                    try await self.recorder.start(rect: rect, screen: screen, to: url, include: include)
                    self.beginRecordingUI()
                } catch {
                    self.stopExtras()
                    self.busy = false
                    Toast.show("Could not start recording: \(error.localizedDescription)")
                }
            }
        }
    }

    private func beginRecordingUI() {
        // While recording, a click on the menu bar icon stops it.
        statusItem.menu = nil
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggleRecording)
        statusItem.button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")
        statusItem.button?.contentTintColor = .systemRed
        statusItem.button?.title = " 0:00"
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let start = self.recorder.startedAt else { return }
            let s = Int(Date().timeIntervalSince(start))
            self.statusItem.button?.title = String(format: " %d:%02d", s / 60, s % 60)
        }
    }

    private func stopExtras() {
        clickHighlighter?.stop()
        clickHighlighter = nil
        webcam?.stop()
        webcam = nil
    }

    private func endRecordingUI() {
        stopExtras()
        recordTimer?.invalidate()
        recordTimer = nil
        busy = false
        statusItem.button?.action = nil
        statusItem.menu = menu
        setIdleIcon()
    }

    private func stopRecording() {
        Task { @MainActor in
            let file = await self.recorder.stop()
            self.endRecordingUI()
            guard let file else { Toast.show("Recording was empty"); return }
            // Recordings land in the same list as screenshots and wait there until they are closed.
            let poster = await Video.poster(file)
            self.overlays.add(url: file, poster: poster?.image, duration: poster?.duration ?? 0)
        }
    }

    // MARK: Self-test

    /// Renders the annotator, overlay, selector and settings into PNGs without touching the screen.
    private func selfTest(outDir: URL) {
        let size = NSSize(width: 900, height: 560)
        let sample = NSImage(size: size, flipped: false) { rect in
            NSGradient(starting: NSColor(white: 0.97, alpha: 1), ending: NSColor(white: 0.82, alpha: 1))?.draw(in: rect, angle: 90)
            for i in 0..<9 {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.darkGray]
                ("Line \(i + 1): the quick brown fox jumps over the lazy dog" as NSString)
                    .draw(at: CGPoint(x: 40, y: 500 - CGFloat(i) * 56), withAttributes: attrs)
            }
            return true
        }
        let url = outDir.appendingPathComponent("sample.png")
        guard let tiff = sample.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
        try? png.write(to: url)

        SettingsWindow.show(title: "Glimpse Settings")
        try? MenuIcon.preview(MenuIcon.glimpse)?.write(to: outDir.appendingPathComponent("menu-glimpse.png"))
        let annotator = Annotator.open(url: url)
        let listModel = OverlayModel()
        listModel.items = (0..<7).map { i in OverlayItem(url: url, image: sample, duration: i == 0 ? 83 : nil) }
        let overlay = NSHostingView(rootView: OverlayListView(model: listModel) { _, _ in })
        overlay.sizingOptions = []
        overlay.frame = NSRect(x: 0, y: 0, width: 272, height: 620)
        let host = NSWindow(contentRect: overlay.frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = overlay
        let selector = SelectorView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        selector.debugSelect(CGRect(x: 180, y: 120, width: 420, height: 230))

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let (window, export) = annotator?.selfTest() ?? (nil, nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let (window2, _) = annotator?.selfTest(addShapes: false) ?? (nil, nil)
                try? (window2 ?? window)?.write(to: outDir.appendingPathComponent("glimpse-annotator.png"))
                try? export?.write(to: outDir.appendingPathComponent("glimpse-export.png"))
                try? overlay.snapshotPNG()?.write(to: outDir.appendingPathComponent("glimpse-overlay.png"))
                try? selector.snapshotPNG()?.write(to: outDir.appendingPathComponent("glimpse-selector.png"))
                try? SettingsWindow.snapshot()?.write(to: outDir.appendingPathComponent("glimpse-settings.png"))
                exit(0)
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
