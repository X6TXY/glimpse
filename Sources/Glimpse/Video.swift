import AppKit
import AVFoundation
import AVKit
import Common
import SwiftUI

enum Video {
    /// First frame + length of a movie.
    static func poster(_ url: URL) async -> (image: NSImage, duration: Double)? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        guard let cg = try? await generator.image(at: .zero).image else { return nil }
        // Points, not pixels, so the thumbnail keeps the right aspect at any scale.
        return (NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2)), CMTimeGetSeconds(duration))
    }

    /// Writes the [start, end] part of a movie to `dest` as MP4.
    static func trim(from url: URL, to dest: URL, start: CMTime, end: CMTime) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return false }
        try? FileManager.default.removeItem(at: dest)
        session.timeRange = CMTimeRange(start: start, end: end)
        do {
            try await session.export(to: dest, as: .mp4)
            return true
        } catch {
            return false
        }
    }

    static func saveGIF(from url: URL) {
        Toast.show("Converting to GIF…")
        Task { @MainActor in
            let dest = Output.desktopURL(prefix: "Glimpse Recording", ext: "gif")
            if await GIF.make(from: url, to: dest) {
                Toast.show("GIF saved to Desktop")
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            } else {
                Toast.show("GIF conversion failed")
            }
        }
    }
}

private struct VideoBar: View {
    let trim: () -> Void
    let studio: () -> Void
    let copy: () -> Void
    let save: () -> Void
    let gif: () -> Void
    let done: () -> Void

    private func button(_ title: String, _ symbol: String, prominent: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                Text(tr(title)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 12).frame(height: 30)
            .foregroundStyle(prominent ? Color.white : .primary)
            .background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.7)),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    var body: some View {
        HStack(spacing: 8) {
            button("Trim", "scissors", trim)
            button("Studio", "sparkles.tv", studio)
            Spacer()
            button("Copy", "doc.on.doc", copy)
            button("Save MP4", "square.and.arrow.down", save)
            button("Save GIF", "photo.stack", gif)
            button("Done", "checkmark", prominent: true, done)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
    }
}

/// Player window for a recording: trim it, then copy / save as MP4 or GIF.
final class VideoEditor: NSObject, NSWindowDelegate {
    private static var open: Set<VideoEditor> = []

    private let window: NSWindow
    private let playerView = AVPlayerView()
    private var url: URL
    private var changed = false
    private var onClose: ((URL?) -> Void)?

    /// `onClose` receives the new file if the recording was trimmed, otherwise nil.
    @discardableResult
    static func open(url: URL, onClose: ((URL?) -> Void)? = nil) -> VideoEditor? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let editor = VideoEditor(url: url)
        editor.onClose = onClose
        open.insert(editor)
        return editor
    }

    private init(url: URL) {
        self.url = url
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let barH: CGFloat = 52
        let size = NSSize(width: min(1100, visible.width * 0.7), height: min(680, visible.height * 0.7))
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        playerView.frame = NSRect(x: 0, y: barH, width: size.width, height: size.height - barH)
        playerView.autoresizingMask = [.width, .height]
        playerView.controlsStyle = .inline
        playerView.player = AVPlayer(url: url)
        window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        super.init()
        let bar = NSHostingView(rootView: VideoBar(trim: { [weak self] in self?.trim() },
                                                  studio: { [weak self] in self?.studio() },
                                                  copy: { [weak self] in self?.copy() },
                                                  save: { [weak self] in self?.save() },
                                                  gif: { [weak self] in if let u = self?.url { Video.saveGIF(from: u) } },
                                                  done: { [weak self] in self?.window.close() }))
        bar.frame = NSRect(x: 0, y: 0, width: size.width, height: barH)
        bar.autoresizingMask = [.width]
        content.addSubview(playerView)
        content.addSubview(bar)
        window.title = "Edit Recording"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func trim() {
        guard playerView.canBeginTrimming else { Toast.show("Still loading — try again in a second"); return }
        playerView.beginTrimming { [weak self] result in
            guard let self, result == .okButton, let item = self.playerView.player?.currentItem else { return }
            let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
            let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
            let dest = self.url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
            let source = self.url
            Task { @MainActor in
                guard await Video.trim(from: source, to: dest, start: start, end: end) else {
                    Toast.show("Could not trim the recording")
                    return
                }
                ClickLog.copy(from: source, to: dest, start: start.seconds, end: end.seconds)
                self.url = dest
                self.changed = true
                self.playerView.player = AVPlayer(url: dest)
                Toast.show("Trimmed")
            }
        }
    }

    private var studioSheet: NSWindow?

    /// Auto-zoom, background and format: rendered into a new file that replaces this one in the editor.
    private func studio() {
        let source = url
        let hasClicks = !ClickLog.load(for: source).isEmpty
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 340), styleMask: [.titled], backing: .buffered, defer: false)
        var options = StudioOptions()
        options.autoZoom = hasClicks
        sheet.contentView = NSHostingView(rootView: StudioView(options: options, hasClicks: hasClicks, export: { [weak self] o in
            guard let self else { return }
            let dest = source.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
            Task { @MainActor in
                let ok = await Studio.export(source, options: o, to: dest)
                if let s = self.studioSheet { self.window.endSheet(s) }
                self.studioSheet = nil
                guard ok else { Toast.show("Could not render the recording"); return }
                self.url = dest
                self.changed = true
                self.playerView.player = AVPlayer(url: dest)
                self.playerView.player?.play()
                Toast.show("Studio version ready — Save or Copy it")
            }
        }, cancel: { [weak self] in
            if let self, let s = self.studioSheet { self.window.endSheet(s); self.studioSheet = nil }
        }))
        studioSheet = sheet
        window.beginSheet(sheet)
    }

    private func copy() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        Toast.show("Copied")
    }

    private func save() {
        let dest = Output.desktopURL(prefix: "Glimpse Recording", ext: "mp4")
        if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { Toast.show("Recording saved to Desktop") }
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        onClose?(changed ? url : nil)
        onClose = nil
        VideoEditor.open.remove(self)
    }
}
