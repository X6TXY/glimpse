import AppKit
import AVFoundation
import Common
import CoreImage
import SwiftUI

/// Studio: re-renders a recording with automatic zooms on the clicks, a background around the video and an
/// output format (original, 16:9, 1:1, 9:16). Every frame goes through Core Image; audio is kept as it is.
struct StudioOptions: Equatable {
    var autoZoom = true
    var zoom = 1.8
    /// Index into BackdropStyle.gradients, or -1 for no background.
    var background = 7
    var padding = 0.08
    /// Output width ÷ height; 0 keeps the recording's own shape.
    var aspect = 16.0 / 9
    var radius = 18.0
}

enum Studio {
    /// How far zoomed in (0…1) and where, at time `t`. Zooms ease in just before a click, hold, then ease out.
    static func zoomState(at t: Double, clicks: [(t: Double, x: Double, y: Double)]) -> (amount: Double, x: Double, y: Double) {
        let lead = 0.35, hold = 1.6, out = 0.7
        func ease(_ v: Double) -> Double { let c = min(1, max(0, v)); return 1 - pow(1 - c, 3) }
        var amount = 0.0
        var focus = (x: 0.5, y: 0.5)
        var lastIndex: Int?
        for (i, c) in clicks.enumerated() {
            let a: Double
            if t < c.t - lead { a = 0 } else if t < c.t { a = ease((t - (c.t - lead)) / lead) }
            else if t < c.t + hold { a = 1 } else { a = 1 - ease((t - c.t - hold) / out) }
            if a > amount { amount = a }
            if t >= c.t - lead { lastIndex = i }
        }
        if let i = lastIndex {
            let c = clicks[i]
            focus = (c.x, c.y)
            // Glide from the previous click instead of jumping when clicks follow each other.
            if i > 0 {
                let p = clicks[i - 1]
                let k = ease((t - (c.t - lead)) / 0.5)
                if t - p.t < hold + out { focus = (p.x + (c.x - p.x) * k, p.y + (c.y - p.y) * k) }
            }
        }
        return (amount, focus.x, focus.y)
    }

    static func export(_ source: URL, options o: StudioOptions, to dest: URL) async -> Bool {
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize) else { return false }
        let clicks = o.autoZoom ? ClickLog.load(for: source) : []
        let w = natural.width, h = natural.height
        let hasBG = o.background >= 0
        // Output size: the recording's shape, or the chosen aspect around it, plus padding.
        let pad = hasBG ? CGFloat(o.padding) * max(w, h) : 0
        var out = CGSize(width: w + pad * 2, height: h + pad * 2)
        if o.aspect > 0 {
            let a = CGFloat(o.aspect)
            if out.width / out.height < a { out.width = out.height * a } else { out.height = out.width / a }
        }
        out = CGSize(width: (out.width / 2).rounded() * 2, height: (out.height / 2).rounded() * 2)
        // The video's frame inside the output.
        let fit = min((out.width - pad * 2) / w, (out.height - pad * 2) / h)
        let frame = CGRect(x: (out.width - w * fit) / 2, y: (out.height - h * fit) / 2, width: w * fit, height: h * fit)

        var background: CIImage = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: out))
        if hasBG, BackdropStyle.gradients.indices.contains(o.background) {
            let g = BackdropStyle.gradients[o.background]
            if let f = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: out.height), "inputPoint1": CIVector(x: out.width, y: 0),
                "inputColor0": CIColor(color: g.from) ?? .white, "inputColor1": CIColor(color: g.to) ?? .black,
            ]), let img = f.outputImage {
                background = img.cropped(to: CGRect(origin: .zero, size: out))
            }
        }
        let radius = hasBG ? CGFloat(o.radius) * fit * 2 : 0
        let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: frame), "inputRadius": radius, "inputColor": CIColor.white,
        ])?.outputImage
        let shadow = hasBG ? CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: frame.offsetBy(dx: 0, dy: -pad * 0.12)), "inputRadius": radius,
            "inputColor": CIColor(red: 0, green: 0, blue: 0, alpha: 0.45),
        ])?.outputImage?.applyingGaussianBlur(sigma: Double(pad * 0.25)).cropped(to: CGRect(origin: .zero, size: out)) : nil
        let base = shadow.map { $0.composited(over: background) } ?? background

        let composition = try? await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let t = request.compositionTime.seconds
            var img = request.sourceImage.clampedToExtent()
            let z = clicks.isEmpty ? (amount: 0.0, x: 0.5, y: 0.5) : zoomState(at: t, clicks: clicks)
            let scale = 1 + (CGFloat(o.zoom) - 1) * CGFloat(z.amount)
            if scale > 1.001 {
                // Keep the zoomed view inside the frame.
                let fx = min(max(CGFloat(z.x) * w, w / (2 * scale)), w - w / (2 * scale))
                let fy = min(max((1 - CGFloat(z.y)) * h, h / (2 * scale)), h - h / (2 * scale))
                img = img.transformed(by: CGAffineTransform(translationX: -fx, y: -fy)
                    .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                    .concatenating(CGAffineTransform(translationX: w / 2, y: h / 2)))
            }
            img = img.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
            img = img.transformed(by: CGAffineTransform(scaleX: fit, y: fit).concatenating(CGAffineTransform(translationX: frame.minX, y: frame.minY)))
            if hasBG, let mask {
                img = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
            } else {
                img = img.composited(over: base)
            }
            request.finish(with: img.cropped(to: CGRect(origin: .zero, size: out)), context: nil)
        }
        guard let composition else { return false }
        composition.renderSize = out
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return false }
        session.videoComposition = composition
        try? FileManager.default.removeItem(at: dest)
        do {
            try await session.export(to: dest, as: .mp4)
            return true
        } catch {
            return false
        }
    }
}

struct StudioView: View {
    @State var options = StudioOptions()
    let hasClicks: Bool
    let export: (StudioOptions) -> Void
    let cancel: () -> Void
    @State private var working = false

    var body: some View {
        Form {
            Section {
                Toggle("Zoom in on clicks", isOn: $options.autoZoom).disabled(!hasClicks)
                if !hasClicks {
                    Text("This recording has no click data (recorded before Studio existed, or nothing was clicked).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Zoom", selection: $options.zoom) {
                    Text("1.5×").tag(1.5)
                    Text("1.8×").tag(1.8)
                    Text("2.2×").tag(2.2)
                }
                .pickerStyle(.segmented).disabled(!options.autoZoom || !hasClicks)
            }
            Section {
                Picker("Background", selection: $options.background) {
                    Text("None").tag(-1)
                    ForEach(Array(BackdropStyle.gradients.enumerated()), id: \.offset) { i, g in Text(tr(g.name)).tag(i) }
                }
                Picker("Padding", selection: $options.padding) {
                    Text("Small").tag(0.04)
                    Text("Medium").tag(0.08)
                    Text("Large").tag(0.14)
                }
                .pickerStyle(.segmented).disabled(options.background < 0)
                Picker("Format", selection: $options.aspect) {
                    Text("Original").tag(0.0)
                    Text("16:9").tag(16.0 / 9)
                    Text("1:1").tag(1.0)
                    Text("9:16").tag(9.0 / 16)
                }
                .pickerStyle(.segmented)
            }
            HStack {
                if working { ProgressView().controlSize(.small); Text("Rendering…").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Export") { working = true; export(options) }
                    .keyboardShortcut(.defaultAction).disabled(working)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}
