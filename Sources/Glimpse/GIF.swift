import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum GIF {
    /// Converts a movie into a looping GIF. Returns false if nothing could be written.
    static func make(from url: URL, to dest: URL, fps: Double = 12, maxSide: CGFloat = 900) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return false }
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else { return false }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)

        var frames: [CGImage] = []
        for i in 0..<max(1, Int(seconds * fps)) {
            let t = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            if let frame = try? await generator.image(at: t).image { frames.append(frame) }
        }
        guard !frames.isEmpty,
              let out = CGImageDestinationCreateWithURL(dest as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { return false }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        frames.forEach { CGImageDestinationAddImage(out, $0, frameProps) }
        return CGImageDestinationFinalize(out)
    }
}
