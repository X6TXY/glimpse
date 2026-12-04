import AppKit
import AVFoundation
import ScreenCaptureKit

/// Records a screen region to an .mp4 using ScreenCaptureKit's recording output.
final class Recorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private(set) var url: URL?
    private(set) var startedAt: Date?
    var onFailure: (Error) -> Void = { _ in }

    var isRecording: Bool { stream != nil }

    /// `rect` is in global Cocoa coordinates on `screen`.
    /// Our own windows are left out of the video, except those listed in `include` (click ripples, camera bubble).
    func start(rect: CGRect, screen: NSScreen, to url: URL, include: [Int] = [],
               microphone: Bool = false, systemAudio: Bool = false, cursor: Bool = true, fps: Int32 = 60) async throws {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            throw NSError(domain: "Glimpse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown display"])
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw NSError(domain: "Glimpse", code: 2, userInfo: [NSLocalizedDescriptionKey: "Display not available"])
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let keep = Set(include.map { CGWindowID($0) })
        let hiddenWindows = content.windows.filter { $0.owningApplication?.processID == pid && !keep.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: hiddenWindows)

        let scale = screen.backingScaleFactor
        let cfg = SCStreamConfiguration()
        // Display-local points, top-left origin.
        cfg.sourceRect = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY,
                                width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * scale) / 2 * 2
        cfg.height = Int(rect.height * scale) / 2 * 2
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: fps)
        cfg.showsCursor = cursor
        cfg.capturesAudio = systemAudio
        cfg.excludesCurrentProcessAudio = true
        if microphone {
            // Asks for microphone access the first time; without it the video is recorded silent.
            if await AVCaptureDevice.requestAccess(for: .audio) {
                cfg.captureMicrophone = true
            }
        }

        let recCfg = SCRecordingOutputConfiguration()
        recCfg.outputURL = url
        recCfg.outputFileType = .mp4
        recCfg.videoCodecType = .h264

        let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
        let output = SCRecordingOutput(configuration: recCfg, delegate: self)
        try stream.addRecordingOutput(output)
        try await stream.startCapture()
        self.stream = stream
        self.output = output
        self.url = url
        startedAt = Date()
    }

    /// Stops and returns the finished file (nil if nothing was written).
    func stop() async -> URL? {
        guard let stream else { return nil }
        self.stream = nil
        try? await stream.stopCapture()
        output = nil
        startedAt = nil
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { self.onFailure(error) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.stream != nil else { return }
            self.stream = nil
            self.onFailure(error)
        }
    }
}
