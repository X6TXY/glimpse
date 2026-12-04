import AppKit
import Common
import ScreenCaptureKit
import SwiftUI

/// Scrolling capture: the user scrolls the content inside a chosen area while frames are taken several times a
/// second; each new frame is matched against the previous one by comparing pixel rows, and only the part that
/// scrolled into view is appended. Fixed headers and footers (toolbars, chat input bars) are detected and kept once.
final class ScrollCapture {
    private static var current: ScrollCapture?
    static var isActive: Bool { current != nil }

    private let rect: CGRect
    private let screen: NSScreen
    private let completion: (CGImage?) -> Void
    private let border: NSWindow
    private let hud: NSPanel
    private let model = HUDModel()
    private var escape: HotKey?
    private var timer: Timer?
    private var busy = false
    private var auto = false

    private let queue = DispatchQueue(label: "glimpse.scroll")
    private let stitcher = Stitcher()

    final class HUDModel: ObservableObject {
        @Published var height = 0
        @Published var preview: NSImage?
        @Published var auto = false
    }

    static func start(rect: CGRect, screen: NSScreen, completion: @escaping (CGImage?) -> Void) {
        guard current == nil else { return }
        current = ScrollCapture(rect: rect, screen: screen, completion: completion)
    }

    private init(rect: CGRect, screen: NSScreen, completion: @escaping (CGImage?) -> Void) {
        self.rect = rect
        self.screen = screen
        self.completion = completion

        // Dashed frame around the area, click-through, left out of the frames.
        border = NSWindow(contentRect: rect.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        border.isOpaque = false
        border.backgroundColor = .clear
        border.ignoresMouseEvents = true
        border.level = .statusBar
        border.hasShadow = false
        border.isReleasedWhenClosed = false
        border.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let frameView = DashedFrame(frame: NSRect(origin: .zero, size: border.frame.size))
        border.contentView = frameView
        border.orderFrontRegardless()

        // Controls next to the area: below it when there is room, otherwise above, otherwise inside at the bottom.
        let hudSize = NSSize(width: 330, height: 64)
        var origin = CGPoint(x: rect.midX - hudSize.width / 2, y: rect.minY - hudSize.height - 14)
        if origin.y < screen.visibleFrame.minY + 4 { origin.y = rect.maxY + 14 }
        if origin.y + hudSize.height > screen.visibleFrame.maxY { origin.y = rect.minY + 14 }
        origin.x = max(screen.visibleFrame.minX + 8, min(origin.x, screen.visibleFrame.maxX - hudSize.width - 8))
        hud = NSPanel(contentRect: NSRect(origin: origin, size: hudSize), styleMask: [.borderless, .nonactivatingPanel],
                      backing: .buffered, defer: false)
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.level = .statusBar
        hud.hasShadow = true
        hud.isReleasedWhenClosed = false
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: ScrollHUD(model: model,
                                                     done: { ScrollCapture.current?.finish(cancelled: false) },
                                                     cancel: { ScrollCapture.current?.finish(cancelled: true) },
                                                     toggleAuto: { ScrollCapture.current?.toggleAuto() }))
        view.frame = NSRect(origin: .zero, size: hudSize)
        hud.contentView = view
        hud.orderFrontRegardless()

        escape = HotKey(keyCode: 53, modifiers: 0) { ScrollCapture.current?.finish(cancelled: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.tick() }
    }

    // MARK: Frames

    private func tick() {
        guard !busy else { return }
        busy = true
        if auto { scrollOnce() }
        Task { @MainActor in
            let image = await grab()
            busy = false
            guard let image else { return }
            queue.async { [weak self] in
                guard let self, self.stitcher.add(image) else { return }
                self.publish()
                if self.stitcher.height >= Stitcher.maxHeight {
                    DispatchQueue.main.async { ScrollCapture.current?.finish(cancelled: false) }
                }
            }
        }
    }

    /// Auto-scroll: a small wheel step over the area, like a slow, steady scroll by the user.
    private func scrollOnce() {
        let mouse = NSEvent.mouseLocation
        guard rect.contains(mouse) else { return }
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -60, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    private func toggleAuto() {
        auto.toggle()
        model.auto = auto
        if auto && !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            Toast.show("Auto-scroll needs Accessibility — scroll by hand meanwhile")
        } else if auto {
            Toast.show("Keep the pointer over the area")
        }
    }

    private func grab() async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let pid = ProcessInfo.processInfo.processIdentifier
        let ours = content.windows.filter { $0.owningApplication?.processID == pid }
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * screen.backingScaleFactor)
        cfg.height = Int(rect.height * screen.backingScaleFactor)
        cfg.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: ours),
                                                           configuration: cfg)
    }

    private func publish() {
        let total = stitcher.totalHeight
        let scale = screen.backingScaleFactor
        let last = stitcher.last
        DispatchQueue.main.async { [model] in
            model.height = Int(CGFloat(total) / scale)
            if let last { model.preview = NSImage(cgImage: last, size: NSSize(width: last.width, height: last.height)) }
        }
    }

    // MARK: Finish

    private func finish(cancelled: Bool) {
        timer?.invalidate()
        timer = nil
        escape?.unregister()
        escape = nil
        border.orderOut(nil)
        hud.orderOut(nil)
        let completion = self.completion
        queue.async { [self] in
            let image = cancelled ? nil : stitcher.compose()
            DispatchQueue.main.async {
                ScrollCapture.current = nil
                completion(image)
            }
        }
    }
}


/// Joins frames of scrolling content into one tall image.
final class Stitcher {
    static let maxHeight = 40_000
    private var strips: [CGImage] = []
    private var prev: Frame?
    private(set) var height = 0
    private var footer: CGImage?

    var totalHeight: Int { height + (footer?.height ?? 0) }
    var last: CGImage? { strips.last }

    /// Pixel rows of one frame, reduced to hashes.
    private struct Frame {
        let image: CGImage
        let hashes: [UInt64]
        let plain: [Bool] // rows of one colour carry no position information
    }

    private static func frame(_ image: CGImage) -> Frame? {
        guard let data = image.dataProvider?.data, let base = CFDataGetBytePtr(data) else { return nil }
        let bpr = image.bytesPerRow, bpp = image.bitsPerPixel / 8, w = image.width
        // Leave out the edges, where overlay scroll bars come and go.
        let from = min(w - 1, 6) * bpp
        let to = max(from + bpp, (w - Int(Double(w) * 0.04) - 8) * bpp)
        var hashes: [UInt64] = []
        var plain: [Bool] = []
        hashes.reserveCapacity(image.height)
        for y in 0..<image.height {
            let row = base + y * bpr
            var h: UInt64 = 0xcbf2_9ce4_8422_2325
            var same = true
            let first = row[from]
            var x = from
            while x < to {
                let b = row[x]
                if b != first, abs(Int(b) - Int(first)) > 6 { same = false }
                h = (h ^ UInt64(b)) &* 0x100_0000_01b3
                x += 1
            }
            hashes.append(h)
            plain.append(same)
        }
        return Frame(image: image, hashes: hashes, plain: plain)
    }

    /// Adds a frame; true when the stitched image grew.
    @discardableResult
    func add(_ image: CGImage) -> Bool {
        guard let next = Stitcher.frame(image) else { return false }
        guard let prev else {
            self.prev = next
            strips = [image]
            height = image.height
            return true
        }
        let h = min(prev.hashes.count, next.hashes.count)
        if prev.hashes == next.hashes { return false } // nothing moved

        // Rows that stay put at the top (header) and bottom (footer).
        var top = 0
        while top < h && prev.hashes[top] == next.hashes[top] { top += 1 }
        var bottom = 0
        while bottom < h - top && prev.hashes[h - 1 - bottom] == next.hashes[h - 1 - bottom] { bottom += 1 }

        // Vote for the scroll distance: rows of the new frame found further down in the previous one.
        var index: [UInt64: [Int]] = [:]
        for j in top..<(h - bottom) where !prev.plain[j] { index[prev.hashes[j], default: []].append(j) }
        var votes: [Int: Int] = [:]
        var counted = 0
        for i in top..<(h - bottom) where !next.plain[i] {
            guard let js = index[next.hashes[i]], js.count <= 3 else { continue }
            counted += 1
            for j in js where j > i { votes[j - i, default: 0] += 1 }
        }
        guard let (dy, n) = votes.max(by: { $0.value < $1.value }), n >= max(6, counted / 5) else {
            return false // no reliable match (scrolled too far at once, or the content changed); wait for the next frame
        }
        self.prev = next
        let end = h - bottom
        let start = end - dy
        guard start >= top, dy > 0, let strip = image.cropping(to: CGRect(x: 0, y: start, width: image.width, height: dy)) else { return false }
        // The first frame's footer is part of the first strip; cut it off once a footer shows up.
        if footer == nil, bottom > 0, strips.count == 1, let first = strips.first,
           let cut = first.cropping(to: CGRect(x: 0, y: 0, width: first.width, height: first.height - bottom)) {
            strips[0] = cut
            height -= bottom
        }
        if bottom > 0 { footer = image.cropping(to: CGRect(x: 0, y: h - bottom, width: image.width, height: bottom)) }
        strips.append(strip)
        height += dy
        return true
    }

    func compose() -> CGImage? {
        let parts = strips + (footer.map { [$0] } ?? [])
        guard let w = parts.first?.width else { return nil }
        let total = parts.reduce(0) { $0 + $1.height }
        guard let ctx = CGContext(data: nil, width: w, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        var y = total
        for p in parts {
            y -= p.height
            ctx.draw(p, in: CGRect(x: 0, y: y, width: p.width, height: p.height))
        }
        return ctx.makeImage()
    }

}

private final class DashedFrame: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        path.lineWidth = 2
        NSColor.white.setStroke()
        path.stroke()
        path.setLineDash([6, 5], count: 2, phase: 0)
        NSColor.systemBlue.setStroke()
        path.stroke()
    }
}

private struct ScrollHUD: View {
    @ObservedObject var model: ScrollCapture.HUDModel
    let done: () -> Void
    let cancel: () -> Void
    let toggleAuto: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let p = model.preview {
                    Image(nsImage: p).resizable().scaledToFill()
                } else {
                    Image(systemName: "arrow.down.doc").font(.system(size: 18)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.height == 0 ? "Scroll down slowly" : "\(model.height) pt captured")
                    .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                Text("Esc cancels").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action: toggleAuto) {
                Image(systemName: model.auto ? "pause.fill" : "arrow.down.circle")
                    .font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 28)
                    .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(PressStyle()).help(model.auto ? "Stop auto-scroll" : "Auto-scroll")
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                    .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(PressStyle()).help("Cancel")
            Button(action: done) {
                Text("Done").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(PressStyle())
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }
}

extension ScrollCapture {
    /// Offline check of the stitching on synthetic frames: a tall picture with a fixed header and footer,
    /// viewed through a window that scrolls by uneven steps. Returns the stitched height and the expected one.
    static func selfTest() -> (Int, Int) {
        let w = 400, viewH = 300, header = 30, footerH = 40, contentH = 1600
        func render(offset: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: w, height: viewH, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            // Content rows: deterministic stripes with text-like noise, so rows are distinguishable.
            for y in 0..<(viewH - header - footerH) {
                let row = y + offset
                for x in stride(from: 0, to: w, by: 8) {
                    let v = CGFloat((row * 31 + x * 17 + (row / 7) * (x / 8)) % 255) / 255
                    ctx.setFillColor(CGColor(red: v, green: CGFloat((row * 13) % 255) / 255, blue: 0.5, alpha: 1))
                    // CG origin is bottom-left; row 0 of the view is at the top.
                    ctx.fill(CGRect(x: x, y: viewH - header - 1 - y, width: 8, height: 1))
                }
            }
            ctx.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 0, y: viewH - header, width: w, height: header))
            ctx.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: footerH))
            ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 10, width: 200, height: 20))
            return ctx.makeImage()!
        }
        let s = Stitcher()
        var offset = 0
        let steps = [0, 37, 120, 0, 80, 211, 5, 150, 99, 200, 140, 190, 3, 1]
        for step in steps where offset + step <= contentH - (viewH - header - footerH) {
            offset += step
            s.add(render(offset: offset))
        }
        let out = s.compose()
        return (out?.height ?? 0, header + offset + (viewH - header - footerH) + footerH)
    }
}
