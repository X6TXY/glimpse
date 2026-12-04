import AppKit
import Common
import SwiftUI

/// One shortcut for every capture mode: a small panel at the top of the screen with all modes, plus a locked
/// aspect ratio or a fixed size for the next area selection.
enum AllInOne {
    enum Mode: String, CaseIterable, Identifiable {
        case area, previous, window, fullscreen, scrolling, text, record, recordFullscreen, recordWindow, gif
        var id: String { rawValue }
        var title: String {
            switch self {
            case .area: return "Area"
            case .previous: return "Previous"
            case .window: return "Window"
            case .fullscreen: return "Screen"
            case .scrolling: return "Scrolling"
            case .text: return "Text"
            case .record: return "Record"
            case .recordFullscreen: return "Rec Screen"
            case .recordWindow: return "Rec Window"
            case .gif: return "GIF"
            }
        }
        var symbol: String {
            switch self {
            case .area: return "rectangle.dashed"
            case .previous: return "arrow.clockwise"
            case .window: return "macwindow"
            case .fullscreen: return "display"
            case .scrolling: return "arrow.up.and.down.text.horizontal"
            case .text: return "text.viewfinder"
            case .record: return "video"
            case .recordFullscreen: return "video.badge.checkmark"
            case .recordWindow: return "macwindow.badge.plus"
            case .gif: return "photo.stack"
            }
        }
        /// Modes that start with an area selection (so the aspect/size choice applies).
        var selectsArea: Bool { [.area, .scrolling, .text, .record, .gif].contains(self) }
    }

    static let aspects: [(String, CGFloat?)] = [("Free", nil), ("1:1", 1), ("4:3", 4.0 / 3), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]
    static let sizes: [(String, CGSize?)] = [("Any Size", nil), ("640 × 480", CGSize(width: 640, height: 480)),
                                             ("1280 × 720", CGSize(width: 1280, height: 720)),
                                             ("1920 × 1080", CGSize(width: 1920, height: 1080)),
                                             ("1080 × 1080", CGSize(width: 1080, height: 1080))]

    final class Model: ObservableObject {
        @Published var aspect = 0
        @Published var size = 0
    }

    private static var panel: NSPanel?
    private static var escape: HotKey?
    private static let model = Model()

    static func toggle(run: @escaping (Mode) -> Void) {
        if panel != nil { close(); return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = NSSize(width: 760, height: 118)
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 40,
                           width: size.width, height: size.height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .statusBar
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: AllInOneView(model: model) { mode in
            close()
            if mode.selectsArea {
                AreaSelector.nextAspect = aspects[model.aspect].1
                if let s = sizes[model.size].1 {
                    // Sizes are in pixels; the selector works in points.
                    let scale = screen.backingScaleFactor
                    AreaSelector.nextSize = CGSize(width: s.width / scale, height: s.height / scale)
                }
            }
            // Let the panel leave the screen before anything is captured.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { run(mode) }
        } close: { close() })
        view.frame = NSRect(origin: .zero, size: size)
        p.contentView = view
        // A keyboard-summoned panel appears instantly.
        p.orderFrontRegardless()
        panel = p
        escape = HotKey(keyCode: 53, modifiers: 0) { close() }
    }

    static func close() {
        panel?.orderOut(nil)
        panel = nil
        escape?.unregister()
        escape = nil
    }
}

/// Offscreen preview for the self-test.
struct AllInOnePreview: View {
    var body: some View { AllInOneView(model: AllInOne.Model(), run: { _ in }, close: {}) }
}

private struct AllInOneView: View {
    @ObservedObject var model: AllInOne.Model
    let run: (AllInOne.Mode) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(AllInOne.Mode.allCases) { mode in
                    ModeButton(mode: mode) { run(mode) }
                }
            }
            HStack(spacing: 12) {
                Text("Area").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Picker("", selection: $model.aspect) {
                    ForEach(Array(AllInOne.aspects.enumerated()), id: \.offset) { i, a in Text(tr(a.0)).tag(i) }
                }
                .pickerStyle(.segmented).fixedSize()
                .disabled(model.size != 0)
                Picker("", selection: $model.size) {
                    ForEach(Array(AllInOne.sizes.enumerated()), id: \.offset) { i, s in Text(tr(s.0)).tag(i) }
                }
                .fixedSize()
                Spacer()
                Text("⇧ while dragging: square · Esc closes").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }
}

private struct ModeButton: View {
    let mode: AllInOne.Mode
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: mode.symbol).font(.system(size: 17, weight: .regular)).frame(height: 22)
                Text(tr(mode.title)).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
            }
            .frame(width: 68, height: 52)
            .background(.primary.opacity(hovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
    }
}
