import AppKit
import Common
import SwiftUI

/// Every capture is copied here and kept for 30 days, so it can be brought back after its card was closed.
final class CaptureHistory: ObservableObject {
    static let shared = CaptureHistory()
    static let keepDays = 30

    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var file: String
        var video: Bool
        var date = Date()
    }

    @Published private(set) var entries: [Entry] = []
    let dir: URL
    private var indexURL: URL { dir.appendingPathComponent("index.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Glimpse/History", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = saved
        }
        prune()
    }

    func url(_ e: Entry) -> URL { dir.appendingPathComponent(e.file) }

    func add(_ url: URL, video: Bool) {
        let name = UUID().uuidString + "." + url.pathExtension
        guard (try? FileManager.default.copyItem(at: url, to: dir.appendingPathComponent(name))) != nil else { return }
        entries.insert(Entry(file: name, video: video), at: 0)
        prune()
        save()
    }

    func delete(_ e: Entry) {
        try? FileManager.default.removeItem(at: url(e))
        entries.removeAll { $0.id == e.id }
        save()
    }

    func clear() {
        entries.forEach { try? FileManager.default.removeItem(at: url($0)) }
        entries = []
        save()
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-Double(CaptureHistory.keepDays) * 86_400)
        let old = entries.filter { $0.date < cutoff || !FileManager.default.fileExists(atPath: url($0).path) }
        guard !old.isEmpty else { return }
        old.forEach { try? FileManager.default.removeItem(at: url($0)) }
        entries.removeAll { e in old.contains { $0.id == e.id } }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { try? data.write(to: indexURL, options: .atomic) }
    }
}

private final class ThumbCache {
    static let shared = ThumbCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for url: URL, video: Bool) async -> NSImage? {
        if let hit = cache.object(forKey: url.path as NSString) { return hit }
        var img: NSImage?
        if video {
            img = await Video.poster(url)?.image
        } else if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                        kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary) {
            img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
        if let img { cache.setObject(img, forKey: url.path as NSString) }
        return img
    }
}

private struct HistoryCell: View {
    let entry: CaptureHistory.Entry
    let url: URL
    var onOpen: () -> Void = {}
    @State private var image: NSImage?
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Color.black.opacity(0.25)
                if let image { Image(nsImage: image).resizable().scaledToFit() }
                if entry.video {
                    Image(systemName: "play.circle.fill").font(.system(size: 26))
                        .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.45))
                }
            }
            .frame(height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(hovered ? Color.accentColor : .white.opacity(0.12), lineWidth: hovered ? 2 : 1))
            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
        .task(id: url) { image = await ThumbCache.shared.image(for: url, video: entry.video) }
        .overlay { FileDragSource(url: url, preview: image ?? NSImage(), onDoubleClick: onOpen) }
    }
}

struct HistoryView: View {
    @ObservedObject var history = CaptureHistory.shared
    let open: (URL, Bool) -> Void
    @State private var filter = 0 // 0 all, 1 screenshots, 2 recordings

    var body: some View {
        let items = history.entries.filter { filter == 0 || (filter == 2) == $0.video }
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $filter) {
                    Text("All").tag(0)
                    Text("Screenshots").tag(1)
                    Text("Recordings").tag(2)
                }
                .pickerStyle(.segmented).fixedSize()
                Spacer()
                Text("Kept for \(CaptureHistory.keepDays) days").font(.system(size: 11)).foregroundStyle(.secondary)
                Button("Clear All") { history.clear() }.disabled(history.entries.isEmpty)
            }
            .padding(12)
            Divider()
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 30, weight: .light)).foregroundStyle(.tertiary)
                    Text("Nothing captured yet").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 14)], spacing: 14) {
                        ForEach(items) { e in
                            let url = history.url(e)
                            HistoryCell(entry: e, url: url) { open(url, e.video) }
                                .contextMenu {
                                    Button("Open in Capture List") { open(url, e.video) }
                                    Button("Copy") {
                                        if e.video {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.writeObjects([url as NSURL])
                                        } else { Output.copy(url: url) }
                                    }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                    Divider()
                                    Button("Delete", role: .destructive) { history.delete(e) }
                                }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(minWidth: 560, minHeight: 380)
    }
}

enum HistoryWindow {
    private static var window: NSWindow?

    static func show(open: @escaping (URL, Bool) -> Void) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Capture History"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: HistoryView(open: open))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func snapshot() -> Data? { window?.contentView?.snapshotPNG() }
}
