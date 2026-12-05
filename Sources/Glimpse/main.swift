import AppKit
import AVFoundation
import Common
import SwiftUI
import UniformTypeIdentifiers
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
    private var keystrokes: KeystrokeOverlay?
    private var unlockItem: NSMenuItem!
    private var restoreItem: NSMenuItem!
    private var listMenu = NSMenu()
    private var captureMenu = NSMenu()
    private var updateItem: NSMenuItem!
    private var recordingMenu = NSMenu()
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

    /// Recording options stored as plain bools: key → (title, default).
    private static let recordingOptions: [(key: String, title: String, initial: Bool)] = [
        ("highlightClicks", "Highlight Clicks", true),
        ("showWebcam", "Show Webcam", false),
        ("showKeystrokes", "Show Keyboard Shortcuts", false),
        ("allKeystrokes", "Show Every Key (incl. typing)", false),
        ("recordMic", "Record Microphone", false),
        ("recordSystemAudio", "Record Computer Audio", false),
        ("showCursor", "Show Cursor", true),
        ("fps60", "60 Frames per Second (off: 30)", true),
        ("hideDesktopWhileRecording", "Hide Desktop Icons While Recording", false),
        ("webcamLarge", "Large Webcam Bubble", false),
        ("webcamSquare", "Rounded-Square Webcam Bubble", false),
    ]

    private static let captureOptions: [(key: String, title: String, initial: Bool)] = [
        ("windowShadow", "Window Screenshots: Shadow", true),
        ("windowBackground", "Window Screenshots: Background", false),
        ("freezeScreen", "Freeze Screen While Selecting", true),
        ("crosshair", "Crosshair Guides While Selecting", false),
    ]

    private func option(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool
            ?? (AppDelegate.recordingOptions + AppDelegate.captureOptions).first { $0.key == key }?.initial ?? false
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
        if args.contains("--scroll-test") {
            let (got, want) = ScrollCapture.selfTest()
            print("stitched \(got) px, expected \(want) px")
            exit(got == want ? 0 : 1)
        }
        if args.contains("--capture-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.capture(.area) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { AreaSelector.debugFinish(CGRect(x: 200, y: 200, width: 600, height: 400)) }
        }
        if let i = args.firstIndex(of: "--selftest"), args.count > i + 1 {
            registerShortcuts()
            selfTest(outDir: URL(fileURLWithPath: args[i + 1]))
            return
        }
        if let i = args.firstIndex(of: "--demo"), args.count > i + 2 {
            registerShortcuts()
            demo(outDir: URL(fileURLWithPath: args[i + 1]), stashShots: URL(fileURLWithPath: args[i + 2]))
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
        if let i = args.firstIndex(of: "--studio-test"), args.count > i + 2 {
            Task {
                let ok = await Studio.export(URL(fileURLWithPath: args[i + 1]), options: StudioOptions(),
                                             to: URL(fileURLWithPath: args[i + 2]))
                print(ok ? "studio ok" : "studio failed")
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
        add("All-in-One…", "square.grid.2x2", #selector(showAllInOne), shortcut: "allinone")
        add("Capture Area", "rectangle.dashed", #selector(captureArea), shortcut: "area")
        previousItem = add("Capture Previous Area", "arrow.clockwise", #selector(capturePrevious), shortcut: "previous")
        add("Capture Fullscreen", "display", #selector(captureFullscreen), shortcut: "fullscreen")
        add("Capture Window", "macwindow", #selector(captureWindow), shortcut: "window")
        add("Capture Scrolling", "arrow.up.and.down.text.horizontal", #selector(captureScrolling), shortcut: "scrolling")
        add("Self-Timer (5 s)", "timer", #selector(captureDelayed))
        add("Capture Text (OCR)", "text.viewfinder", #selector(captureText), shortcut: "text")
        add("Record Screen", "video", #selector(toggleRecording), shortcut: "record")
        add("Record Fullscreen", "display", #selector(recordFullscreen))
        add("Record Window", "macwindow", #selector(recordWindow))
        add("Record GIF", "photo.stack", #selector(recordGIF))
        menu.addItem(.separator())
        desktopItem = add("Hide Desktop Icons", "eye.slash", #selector(toggleDesktopIcons))
        menu.addItem(.separator())
        add("Open…", "square.and.pencil", #selector(openImage))
        add("Annotate Clipboard Image", "doc.on.clipboard", #selector(annotateClipboard))
        add("Pin Clipboard Image", "pin", #selector(pinClipboard))
        unlockItem = add("Unlock Pinned Screenshots", "lock.open", #selector(unlockPins))
        menu.addItem(.separator())
        restoreItem = add("Restore Closed Capture", "arrow.uturn.backward", #selector(restoreClosed))
        let listItem = add("Capture List", "rectangle.stack", nil)
        listItem.submenu = listMenu
        add("Capture History…", "clock.arrow.circlepath", #selector(showHistory))
        menu.addItem(.separator())
        copyItem = add("Copy to Clipboard After Capture", nil, #selector(toggleAutoCopy))
        let cap = add("Capture Options", "camera.aperture", nil)
        cap.submenu = captureMenu
        for o in AppDelegate.captureOptions {
            let item = captureMenu.addItem(withTitle: o.title, action: #selector(toggleRecordingOption(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = o.key
        }
        let rec = add("Recording Options", "record.circle", nil)
        rec.submenu = recordingMenu
        for o in AppDelegate.recordingOptions {
            let item = recordingMenu.addItem(withTitle: o.title, action: #selector(toggleRecordingOption(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = o.key
            if o.key == "highlightClicks" { clicksItem = item }
            if o.key == "showWebcam" { webcamItem = item }
        }
        loginItem = add("Launch at Login", nil, #selector(toggleLogin))
        let settings = add("Settings…", nil, #selector(openSettings))
        settings.keyEquivalent = ","
        Updater.start(repo: "X6TXY/glimpse")
        updateItem = Updater.shared.menuItem()
        menu.addItem(updateItem)
        menu.addItem(withTitle: "Quit Glimpse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        recorder.onFailure = { [weak self] error in
            self?.endRecordingUI()
            Toast.show("Recording failed: \(error.localizedDescription)")
        }
    }

    /// Global shortcuts, rebindable in Settings. Defaults: ⇧⌘S for area, ⌥⇧⌘2…6 for the rest.
    private func registerShortcuts() {
        // ⌥⇧⌘ + digit: macOS 15 drops global shortcuts that use only ⌥ or ⌥⇧.
        let mods = HotKey.option | HotKey.shift | HotKey.cmd
        let s = Shortcuts.shared
        s.register(id: "area", title: "Capture Area", default: Shortcut(keyCode: 1, modifiers: HotKey.cmd | HotKey.shift)) { [weak self] in self?.capture(.area) }
        s.register(id: "window", title: "Capture Window", default: Shortcut(keyCode: 19, modifiers: mods)) { [weak self] in self?.capture(.window) }
        s.register(id: "fullscreen", title: "Capture Fullscreen", default: Shortcut(keyCode: 20, modifiers: mods)) { [weak self] in self?.capture(.fullscreen) }
        s.register(id: "text", title: "Capture Text (OCR)", default: Shortcut(keyCode: 21, modifiers: mods)) { [weak self] in self?.capture(.text) }
        s.register(id: "record", title: "Record Screen / Stop", default: Shortcut(keyCode: 23, modifiers: mods)) { [weak self] in self?.toggleRecording() }
        s.register(id: "allinone", title: "All-in-One", default: Shortcut(keyCode: 18, modifiers: mods)) { [weak self] in self?.showAllInOne() }
        s.register(id: "scrolling", title: "Capture Scrolling", default: Shortcut(keyCode: 26, modifiers: mods)) { [weak self] in self?.captureScrolling() }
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
        unlockItem.isHidden = PinWindow.locked.isEmpty
        restoreItem.isHidden = !overlays.canRestore
        listMenu.removeAllItems()
        for (title, right) in [("Bottom Left", false), ("Bottom Right", true)] {
            let item = listMenu.addItem(withTitle: title, action: #selector(setListSide(_:)), keyEquivalent: "")
            item.target = self
            item.tag = right ? 1 : 0
            item.state = ListSettings.onRight == right ? .on : .off
        }
        listMenu.addItem(.separator())
        let header = listMenu.addItem(withTitle: "Close Cards Automatically", action: nil, keyEquivalent: "")
        header.isEnabled = false
        for (title, secs) in [("Never", 0), ("After 10 Seconds", 10), ("After 30 Seconds", 30), ("After 1 Minute", 60), ("After 5 Minutes", 300)] {
            let item = listMenu.addItem(withTitle: title, action: #selector(setAutoClose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = secs
            item.state = ListSettings.autoClose == secs ? .on : .off
        }
        for item in recordingMenu.items + captureMenu.items {
            if let key = item.representedObject as? String { item.state = option(key) ? .on : .off }
        }
        loginItem.state = LaunchAtLogin.isEnabled ? .on : .off
        previousItem.isHidden = lastArea == nil
        desktopItem.title = tr(DesktopIcons.hidden ? "Show Desktop Icons" : "Hide Desktop Icons")
        desktopItem.image = NSImage(systemSymbolName: DesktopIcons.hidden ? "eye" : "eye.slash", accessibilityDescription: nil)
        Updater.shared.refresh(updateItem)
        localize(menu)

    }

    @objc private func showHistory() {
        HistoryWindow.show { [weak self] url, video in self?.reopenFromHistory(url, video: video) }
    }

    /// History files stay in the history; the card works on a copy.
    private func reopenFromHistory(_ url: URL, video: Bool) {
        let copy = tmp.appendingPathComponent(UUID().uuidString + "." + url.pathExtension)
        guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
        if video {
            Task { @MainActor in
                let poster = await Video.poster(copy)
                self.overlays.add(url: copy, poster: poster?.image, duration: poster?.duration ?? 0)
            }
        } else {
            overlays.add(url: copy)
        }
    }

    @objc private func reopen(_ sender: NSMenuItem) {
        if recent.indices.contains(sender.tag) { overlays.add(url: recent[sender.tag]) }
    }

    @objc private func captureArea() { capture(.area) }
    @objc private func captureWindow() { capture(.window) }
    @objc private func captureFullscreen() { capture(.fullscreen) }
    @objc private func captureText() { capture(.text) }

    @objc private func captureScrolling() {
        guard !busy, !AreaSelector.isActive, !ScrollCapture.isActive, hasScreenAccess() else { return }
        busy = true
        overlays.setHidden(true)
        AreaSelector.pick { [weak self] rect, screen, _ in
            guard let self else { return }
            guard let rect, let screen else { self.finishCapture(nil, mode: .area); return }
            Toast.show("Scroll the content — click Done when finished")
            ScrollCapture.start(rect: rect, screen: screen) { [weak self] image in
                guard let self else { return }
                guard let image, let url = self.write(image, scale: screen.backingScaleFactor) else {
                    self.finishCapture(nil, mode: .area)
                    return
                }
                self.finishCapture(url, mode: .area)
            }
        }
    }
    @objc private func toggleAutoCopy() { autoCopy.toggle() }
    @objc private func unlockPins() { PinWindow.unlockAll() }
    @objc private func restoreClosed() { overlays.restore() }
    @objc private func setListSide(_ sender: NSMenuItem) { ListSettings.onRight = sender.tag == 1; overlays.relayout() }
    @objc private func setAutoClose(_ sender: NSMenuItem) { ListSettings.autoClose = sender.tag }

    @objc private func toggleRecordingOption(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let on = !option(key)
        UserDefaults.standard.set(on, forKey: key)
        if on, key == "showKeystrokes" || key == "allKeystrokes", !AXIsProcessTrusted() {
            // Seeing keys typed in other apps needs Accessibility.
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        if on, key == "allKeystrokes" { UserDefaults.standard.set(true, forKey: "showKeystrokes") }
    }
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
        panel.allowedContentTypes = [.image] + [UTType(filenameExtension: "glimpse")].compactMap { $0 }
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
        glimpseLog("capture \(mode) requested, busy \(busy), selector active \(AreaSelector.isActive)")
        guard !busy, !AreaSelector.isActive, hasScreenAccess() else { return }
        busy = true
        overlays.setHidden(true)
        switch mode {
        case .area, .text:
            AreaSelector.pick(freeze: option("freezeScreen")) { [weak self] rect, screen, still in
                guard let self else { return }
                guard let rect else { self.finishCapture(nil, mode: mode); return }
                if mode == .area { self.lastArea = rect }
                if let still, let url = self.write(still, scale: screen?.backingScaleFactor ?? 2) {
                    self.finishCapture(url, mode: mode)
                } else {
                    self.shoot(["-R", self.cliRect(rect)], mode: mode)
                }
            }
        case .window:
            shoot(["-i", "-W"] + (option("windowShadow") ? [] : ["-o"]), mode: mode)
        case .fullscreen:
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.shoot(screen.map { ["-R", self.cliRect($0.frame)] } ?? ["-m"], mode: mode)
            }
        }
    }

    /// Saves a still taken before the selector appeared, tagged with the screen's density like screencapture does.
    private func write(_ image: CGImage, scale: CGFloat) -> URL? {
        let url = tmp.appendingPathComponent(UUID().uuidString + ".png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        let dpi = 72 * scale
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? url : nil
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
        glimpseLog("capture finished: \(url?.lastPathComponent ?? "nothing")")
        busy = false
        overlays.setHidden(false)
        guard let url else { return }
        if mode == .text { recognizeText(url); return }
        if mode == .window, option("windowBackground"), let image = NSImage(contentsOf: url),
           let rep = image.representations.first {
            var style = BackdropStyle.saved
            if style.isNone { style.source = "gradient:1" }
            let px = CGFloat(rep.pixelsWide) / max(1, image.size.width)
            if let data = style.render(image, pixelsPerPoint: px) { try? data.write(to: url) }
        }
        if autoCopy { Output.copy(url: url) }
        recent.insert(url, at: 0)
        if recent.count > 10 { recent.removeLast(recent.count - 10) }
        CaptureHistory.shared.add(url, video: false)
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
            // Every language Vision can read, detected automatically; the user's own languages first.
            let supported = (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
            let preferred = Locale.preferredLanguages.flatMap { lang in supported.filter { $0.hasPrefix(String(lang.prefix(2))) } }
            request.recognitionLanguages = Array(NSOrderedSet(array: preferred + ["ru-RU", "en-US"] + supported)) as? [String] ?? supported
            request.automaticallyDetectsLanguage = true
            // QR codes and barcodes in the area are read too; their contents win over the text around them.
            var codes: [String] = []
            let barcodes = VNDetectBarcodesRequest { req, _ in
                codes = (req.results as? [VNBarcodeObservation])?.compactMap(\.payloadStringValue) ?? []
            }
            try? VNImageRequestHandler(cgImage: cg).perform([request, barcodes])
            DispatchQueue.main.async {
                try? FileManager.default.removeItem(at: url)
                if !codes.isEmpty {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(codes.joined(separator: "\n"), forType: .string)
                    Toast.show(codes.count == 1 ? "QR code copied: \(codes[0].prefix(40))" : "\(codes.count) codes copied")
                    return
                }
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

    @objc private func showAllInOne() {
        AllInOne.toggle { [weak self] mode in
            guard let self else { return }
            switch mode {
            case .area: self.capture(.area)
            case .previous: self.capturePrevious()
            case .window: self.capture(.window)
            case .fullscreen: self.capture(.fullscreen)
            case .scrolling: self.captureScrolling()
            case .text: self.capture(.text)
            case .record: self.toggleRecording()
            case .recordFullscreen: self.recordFullscreen()
            case .recordWindow: self.recordWindow()
            case .gif: self.recordGIF()
            }
        }
    }

    /// Set while the current recording should become a GIF when it stops.
    private var recordingGIF = false
    private var hidDesktopForRecording = false
    private var clickLog: ClickLog?

    @objc private func toggleRecording() { startRecording(.area) }
    @objc private func recordFullscreen() { startRecording(.fullscreen) }
    @objc private func recordWindow() { startRecording(.window) }
    @objc private func recordGIF() { startRecording(.area, gif: true) }

    private enum RecordTarget { case area, fullscreen, window }

    /// The front window of the app in front (not Glimpse), in global Cocoa coordinates.
    private func frontWindowRect() -> (CGRect, NSScreen)? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let info = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
                                              && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let b = info[kCGWindowBounds as String] as? [String: CGFloat],
              let primary = NSScreen.screens.first else { return nil }
        let r = CGRect(x: b["X"] ?? 0, y: primary.frame.maxY - (b["Y"] ?? 0) - (b["Height"] ?? 0),
                       width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(r) }) else { return nil }
        return (r.intersection(screen.frame), screen)
    }

    private func startRecording(_ target: RecordTarget, gif: Bool = false) {
        if recorder.isRecording { stopRecording(); return }
        guard !busy, !AreaSelector.isActive, hasScreenAccess() else { return }
        busy = true
        recordingGIF = gif
        switch target {
        case .area:
            AreaSelector.pick { [weak self] rect, screen, _ in self?.beginRecording(rect: rect, screen: screen) }
        case .fullscreen:
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            beginRecording(rect: screen?.frame, screen: screen)
        case .window:
            guard let (rect, screen) = frontWindowRect() else {
                busy = false
                Toast.show("No window to record — click the window first")
                return
            }
            beginRecording(rect: rect, screen: screen)
        }
    }

    private func beginRecording(rect: CGRect?, screen: NSScreen?) {
        do {
            guard let rect, let screen else { self.busy = false; return }
            let url = self.tmp.appendingPathComponent(UUID().uuidString + ".mp4")
            if option("hideDesktopWhileRecording"), !DesktopIcons.hidden {
                DesktopIcons.toggle()
                hidDesktopForRecording = true
            }
            self.clickLog = ClickLog(rect: rect)
            Task { @MainActor in
                // Extras are our own windows that should be part of the video.
                if self.highlightClicks { self.clickHighlighter = ClickHighlighter(screen: screen) }
                if self.showWebcam {
                    self.webcam = await WebcamBubble.make(in: rect, large: self.option("webcamLarge"), square: self.option("webcamSquare"))
                    if self.webcam == nil { Toast.show("Camera unavailable — recording without it") }
                }
                if self.option("showKeystrokes") {
                    self.keystrokes = KeystrokeOverlay(in: rect, allKeys: self.option("allKeystrokes"))
                }
                let include = [self.clickHighlighter?.windowNumber, self.webcam?.windowNumber,
                               self.keystrokes?.windowNumber].compactMap { $0 }
                do {
                    try await Task.sleep(nanoseconds: 150_000_000) // let the extra windows reach the window server
                    try await self.recorder.start(rect: rect, screen: screen, to: url, include: include,
                                                  microphone: self.option("recordMic"),
                                                  systemAudio: self.option("recordSystemAudio"),
                                                  cursor: self.option("showCursor"),
                                                  fps: self.option("fps60") ? 60 : 30)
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
        keystrokes?.stop()
        keystrokes = nil
        if hidDesktopForRecording, DesktopIcons.hidden { DesktopIcons.toggle() }
        hidDesktopForRecording = false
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
        let started = recorder.startedAt
        Task { @MainActor in
            let file = await self.recorder.stop()
            self.clickLog?.stop(start: started, movie: file)
            self.clickLog = nil
            self.endRecordingUI()
            guard let file else { Toast.show("Recording was empty"); return }
            CaptureHistory.shared.add(file, video: true)
            if self.recordingGIF { Video.saveGIF(from: file) }
            self.recordingGIF = false
            // Recordings land in the same list as screenshots and wait there until they are closed.
            let poster = await Video.poster(file)
            self.overlays.add(url: file, poster: poster?.image, duration: poster?.duration ?? 0)
        }
    }

    // MARK: Demo

    /// Plays a scripted session in the real windows and writes one PNG per step, for the launch video.
    /// `stashShots` holds renders of Stash that are composed into the "desktop" being captured.
    private func demo(outDir: URL, stashShots: URL) {
        let size = NSSize(width: 1600, height: 1000)
        let panel = NSImage(contentsOf: stashShots.appendingPathComponent("browse-1.png"))
        let preview = NSImage(contentsOf: stashShots.appendingPathComponent("preview-1.png"))
        let desktop = NSImage(size: size, flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 0.16, green: 0.20, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.45, green: 0.30, blue: 0.62, alpha: 1),
                                NSColor(srgbRed: 0.95, green: 0.55, blue: 0.45, alpha: 1)])?.draw(in: rect, angle: 60)
            NSColor.black.withAlphaComponent(0.35).setFill()
            NSRect(x: 0, y: 972, width: 1600, height: 28).fill() // menu bar
            preview?.draw(in: NSRect(x: 420, y: 340, width: 760, height: 440))
            panel?.draw(in: NSRect(x: 20, y: 20, width: 1560, height: 292))
            return true
        }
        let url = outDir.appendingPathComponent("desktop.png")
        guard let tiff = desktop.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
        try? png.write(to: url)
        guard let annotator = Annotator.open(url: url) else { exit(1) }

        func shape(_ tool: Tool, _ a: CGPoint, _ b: CGPoint, _ color: NSColor, text: String = "", number: Int = 0) -> Shape {
            var s = Shape(tool: tool, points: tool == .text || tool == .counter ? [a] : [a, b], color: color, width: 4)
            s.text = text
            s.number = number
            return s
        }
        let z = CGPoint.zero
        let shapes: [(Tool, Shape)] = [
            (.rect, shape(.rect, CGPoint(x: 28, y: 32), CGPoint(x: 254, y: 258), .systemOrange)),
            (.arrow, shape(.arrow, CGPoint(x: 540, y: 322), CGPoint(x: 266, y: 248), .systemRed)),
            (.text, shape(.text, CGPoint(x: 552, y: 300), z, .systemRed, text: "Selected clip")),
            (.ellipse, shape(.ellipse, CGPoint(x: 24, y: 266), CGPoint(x: 258, y: 308), .systemGreen)),
            (.counter, shape(.counter, CGPoint(x: 292, y: 287), z, .systemBlue, number: 1)),
            (.highlight, shape(.highlight, CGPoint(x: 428, y: 744), CGPoint(x: 1172, y: 778), .systemYellow)),
            (.counter, shape(.counter, CGPoint(x: 1204, y: 761), z, .systemBlue, number: 2)),
            (.pixelate, shape(.pixelate, CGPoint(x: 262, y: 108), CGPoint(x: 448, y: 176), .systemRed)),
        ]

        // Capture list, filled one card at a time.
        let listModel = OverlayModel()
        let list = NSHostingView(rootView: OverlayListView(model: listModel) { _, _ in })
        list.sizingOptions = []
        list.frame = NSRect(x: 0, y: 0, width: 272, height: 760)
        let listWindow = NSWindow(contentRect: list.frame, styleMask: .borderless, backing: .buffered, defer: false)
        listWindow.contentView = list

        var steps: [(String, () -> Void)] = [("edit-00", { annotator.demoTool(.arrow) })]
        for (i, entry) in shapes.enumerated() {
            steps.append((String(format: "edit-%02d", i + 1), {
                annotator.demoTool(entry.0)
                annotator.demoColor(entry.1.color)
                annotator.demoAdd(entry.1)
            }))
        }
        steps.append(("bg-1", { annotator.demoTool(.select); annotator.demoBackground(2) }))
        steps.append(("bg-2", { annotator.demoBackground(1) }))
        steps.append(("bg-3", { annotator.demoBackground(4) }))

        func run(_ i: Int) {
            guard i < steps.count else { finish(); return }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                try? annotator.snapshot()?.write(to: outDir.appendingPathComponent("\(steps[i].0).png"))
                run(i + 1)
            }
        }

        func finish() {
            let exported = annotator.export()
            try? exported?.write(to: outDir.appendingPathComponent("export.png"))
            let annotated = exported.flatMap { NSImage(data: $0) } ?? desktop
            let items: [OverlayItem] = [
                OverlayItem(url: url, image: desktop),
                OverlayItem(url: url, image: annotated),
                OverlayItem(url: url, image: desktop, duration: 42),
                OverlayItem(url: url, image: preview ?? desktop),
            ]
            func addItem(_ n: Int) {
                guard n < items.count else {
                    SettingsWindow.show(title: "Glimpse Settings")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        try? SettingsWindow.snapshot()?.write(to: outDir.appendingPathComponent("settings.png"))
                        exit(0)
                    }
                    return
                }
                listModel.items.append(items[n])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    try? list.snapshotPNG()?.write(to: outDir.appendingPathComponent("list-\(n + 1).png"))
                    addItem(n + 1)
                }
            }
            addItem(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { run(0) }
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
        let combined = Annotator.open(url: url, combining: [url])
        let rotated = Annotator.open(url: url)
        HistoryWindow.show { _, _ in }
        let aio = NSHostingView(rootView: AllInOnePreview())
        aio.frame = NSRect(x: 0, y: 0, width: 760, height: 118)
        let aioHost = NSWindow(contentRect: aio.frame, styleMask: .borderless, backing: .buffered, defer: false)
        aioHost.contentView = aio
        let listModel = OverlayModel()
        listModel.items = (0..<7).map { i in OverlayItem(url: url, image: sample, duration: i == 0 ? 83 : nil) }
        let overlay = NSHostingView(rootView: OverlayListView(model: listModel) { _, _ in })
        overlay.sizingOptions = []
        overlay.frame = NSRect(x: 0, y: 0, width: 272, height: 620)
        let host = NSWindow(contentRect: overlay.frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = overlay
        let selector = SelectorView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        selector.debugSelect(CGRect(x: 180, y: 120, width: 420, height: 230))
        selector.frozen = sample.cgImage(forProposedRect: nil, context: nil, hints: nil)
        selector.debugPointer(CGPoint(x: 600, y: 120))

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let (window, export) = annotator?.selfTest() ?? (nil, nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let (window2, _) = annotator?.selfTest(addShapes: false) ?? (nil, nil)
                try? (window2 ?? window)?.write(to: outDir.appendingPathComponent("glimpse-annotator.png"))
                try? export?.write(to: outDir.appendingPathComponent("glimpse-export.png"))
                try? overlay.snapshotPNG()?.write(to: outDir.appendingPathComponent("glimpse-overlay.png"))
                try? selector.snapshotPNG()?.write(to: outDir.appendingPathComponent("glimpse-selector.png"))
                try? SettingsWindow.snapshot()?.write(to: outDir.appendingPathComponent("glimpse-settings.png"))
                try? combined?.snapshot()?.write(to: outDir.appendingPathComponent("glimpse-combine.png"))
                try? rotated?.selfTestRotate()?.write(to: outDir.appendingPathComponent("glimpse-rotated.png"))
                try? HistoryWindow.snapshot()?.write(to: outDir.appendingPathComponent("glimpse-history.png"))
                try? aio.snapshotPNG()?.write(to: outDir.appendingPathComponent("glimpse-allinone.png"))
                try? combined?.export()?.write(to: outDir.appendingPathComponent("glimpse-combine-export.png"))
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
