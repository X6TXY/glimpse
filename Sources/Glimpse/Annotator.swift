import AppKit
import Combine
import Common
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

enum Tool: String, CaseIterable, Identifiable {
    case select, arrow, rect, fill, ellipse, line, pen, highlight, text, counter, spotlight, pixelate, blur, crop
    /// Another picture placed on the canvas (dropped or added); not a drawing tool.
    case image
    var id: String { rawValue }

    /// Tools offered in the toolbar.
    static var drawing: [Tool] { allCases.filter { $0 != .image } }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .pen: return "scribble"
        case .highlight: return "highlighter"
        case .text: return "textformat"
        case .counter: return "1.circle"
        case .pixelate: return "square.grid.3x3.fill"
        case .fill: return "rectangle.fill"
        case .spotlight: return "flashlight.on.fill"
        case .blur: return "drop.halffull"
        case .crop: return "crop"
        case .image: return "photo"
        }
    }

    /// Single-letter shortcut.
    var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rect: return "r"
        case .ellipse: return "o"
        case .line: return "l"
        case .pen: return "p"
        case .highlight: return "h"
        case .text: return "t"
        case .counter: return "c"
        case .pixelate: return "b"
        case .fill: return "f"
        case .spotlight: return "s"
        case .blur: return "u"
        case .crop: return "k"
        case .image: return ""
        }
    }

    var help: String {
        switch self {
        case .select: return "Select & Move"
        case .arrow: return "Arrow"
        case .rect: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .line: return "Line"
        case .pen: return "Pencil"
        case .highlight: return "Highlighter"
        case .text: return "Text"
        case .counter: return "Counter"
        case .pixelate: return "Pixelate"
        case .fill: return "Filled Rectangle (redact)"
        case .spotlight: return "Spotlight"
        case .blur: return "Blur"
        case .crop: return "Crop (Esc removes it)"
        case .image: return "Image"
        }
    }
}

struct Shape {
    var tool: Tool
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
    var text = ""
    var number = 0
    var picture: NSImage?
    /// Arrow: 0 straight, 1 curved, 2 double-headed. Text: 0 plain, 1 outlined, 2 label, 3 shadow.
    var style = 0

    static func fontSize(_ width: CGFloat) -> CGFloat { 14 + width * 3 }
    var counterRadius: CGFloat { 10 + width * 1.5 }

    var textAttributes: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Shape.fontSize(width), weight: .semibold),
                                                .foregroundColor: color]
        switch style {
        case 1:
            a[.strokeColor] = color.isLight ? NSColor.black : NSColor.white
            a[.strokeWidth] = -4.0
        case 2:
            a[.foregroundColor] = color.isLight ? NSColor.black : NSColor.white
        case 3:
            let sh = NSShadow()
            sh.shadowColor = NSColor.black.withAlphaComponent(0.6)
            sh.shadowBlurRadius = 4
            sh.shadowOffset = NSSize(width: 0, height: -1.5)
            a[.shadow] = sh
        default: break
        }
        return a
    }

    /// Padding around a label-style text.
    var labelInset: CGFloat { style == 2 ? 6 + width : 0 }

    /// Rect spanned by the first and last point.
    var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Visual bounds, used for selection and hit-testing.
    var bounds: CGRect {
        guard let a = points.first else { return .zero }
        switch tool {
        case .text:
            return CGRect(origin: a, size: (text as NSString).size(withAttributes: textAttributes))
                .insetBy(dx: -labelInset, dy: -labelInset / 2)
        case .counter:
            let r = counterRadius
            return CGRect(x: a.x - r, y: a.y - r, width: r * 2, height: r * 2)
        case .pen:
            let xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        default:
            return rect
        }
    }

    func hit(_ p: CGPoint) -> Bool {
        let slop = 8 + width / 2
        if tool == .line || tool == .arrow, let a = points.first, let b = points.last {
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy)) <= slop
        }
        return bounds.insetBy(dx: -slop, dy: -slop).contains(p)
    }

    func moved(by d: CGSize) -> Shape {
        var s = self
        s.points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
        return s
    }
}

final class AnnotState: ObservableObject {
    @Published var tool: Tool = .arrow
    @Published var color: NSColor = .systemRed
    @Published var width: CGFloat = 4
    /// 0 = none, otherwise index into `backgrounds` + 1.
    @Published var backdrop = BackdropStyle.saved
    @Published var arrowStyle = 0
    @Published var textStyle = 0
    /// Width ÷ height for the crop tool; 0 = free.
    @Published var cropAspect = 0.0
    var imageOp: (ImageOp) -> Void = { _ in }
    var saveProject: () -> Void = {}
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    var copy: () -> Void = {}
    var save: () -> Void = {}
    var done: () -> Void = {}
    var addImage: () -> Void = {}

    static let palette: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .black, .white]

}

enum ImageOp { case rotateLeft, rotateRight, flipH, flipV, half, double }

extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.7
    }
}

// MARK: - Toolbar

private struct ToolGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .foregroundStyle(active ? Color.white : .primary)
                // The active tool switches instantly (it is also a keyboard action); only hover eases.
                .background(active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(hovered ? 0.1 : 0)),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(tr(help))
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
    }
}

private struct TextButton: View {
    let title: String
    var prominent = false
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(tr(title)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 13).frame(height: 30)
                .foregroundStyle(prominent ? Color.white : .primary)
                .background(prominent ? AnyShapeStyle(Color.accentColor.opacity(hovered ? 0.88 : 1))
                                : AnyShapeStyle(.quaternary.opacity(hovered ? 1 : 0.6)),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .help(tr(help))
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
    }
}

struct ToolbarView: View {
    @ObservedObject var state: AnnotState

    var body: some View {
        HStack(spacing: 10) {
            ToolGroup {
                ForEach(Tool.drawing) { tool in
                    IconButton(symbol: tool.symbol, help: "\(tr(tool.help)) (\(tool.key.uppercased()))", active: state.tool == tool) {
                        state.tool = tool
                    }
                }
            }
            ToolGroup {
                ForEach(Array(AnnotState.palette.enumerated()), id: \.offset) { _, c in
                    Button { state.color = c } label: {
                        Circle().fill(Color(nsColor: c))
                            .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
                            .frame(width: 16, height: 16)
                            .padding(3)
                            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: state.color == c ? 2 : 0))
                            .frame(width: 26, height: 28)
                    }
                    .buttonStyle(PressStyle())
                }
                if !AnnotState.palette.contains(state.color) {
                    Circle().fill(Color(nsColor: state.color))
                        .frame(width: 16, height: 16).padding(3)
                        .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                        .frame(width: 26, height: 28)
                }
                IconButton(symbol: "eyedropper", help: "Pick a colour from the screen") {
                    NSColorSampler().show { c in if let c { state.color = c } }
                }
            }
            if state.tool == .arrow {
                Picker("", selection: $state.arrowStyle) {
                    Image(systemName: "arrow.up.right").tag(0)
                    Image(systemName: "arrow.turn.up.right").tag(1)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").tag(2)
                }
                .pickerStyle(.segmented).fixedSize().help("Arrow style")
            } else if state.tool == .text {
                Picker("", selection: $state.textStyle) {
                    Text("Aa").tag(0)
                    Text("Outline").tag(1)
                    Text("Label").tag(2)
                    Text("Shadow").tag(3)
                }
                .pickerStyle(.segmented).fixedSize().help("Text style")
            } else if state.tool == .crop {
                Picker("", selection: $state.cropAspect) {
                    Text("Free").tag(0.0)
                    Text("1:1").tag(1.0)
                    Text("4:3").tag(4.0 / 3)
                    Text("16:9").tag(16.0 / 9)
                    Text("9:16").tag(9.0 / 16)
                }
                .pickerStyle(.segmented).fixedSize().help("Crop proportions")
            } else {
            ToolGroup {
                ForEach([CGFloat(2), 4, 8], id: \.self) { w in
                    Button { state.width = w } label: {
                        Circle().fill(state.width == w ? Color.white : Color.primary)
                            .frame(width: 3 + w * 1.4, height: 3 + w * 1.4)
                            .frame(width: 28, height: 28)
                            .background(state.width == w ? Color.accentColor : .clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle()).help("Thickness")
                }
            }
            }
            BackdropMenu(style: $state.backdrop)
            Menu {
                Button("Rotate Left") { state.imageOp(.rotateLeft) }
                Button("Rotate Right") { state.imageOp(.rotateRight) }
                Button("Flip Horizontally") { state.imageOp(.flipH) }
                Button("Flip Vertically") { state.imageOp(.flipV) }
                Divider()
                Button("Half Size") { state.imageOp(.half) }
                Button("Double Size") { state.imageOp(.double) }
                Divider()
                Button("Save Project…") { state.saveProject() }
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .menuStyle(.borderlessButton).fixedSize().help("Image: rotate, flip, resize, save project")

            ToolGroup {
                IconButton(symbol: "photo.badge.plus", help: "Combine: add another image (or drop one onto the canvas)") { state.addImage() }
            }

            Spacer(minLength: 8)

            ToolGroup {
                IconButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)") { state.undo() }
                IconButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)") { state.redo() }
            }
            TextButton(title: "Copy", help: "⌘C") { state.copy() }
            TextButton(title: "Save", help: "⌘S") { state.save() }
            TextButton(title: "Done", prominent: true, help: "Copy and close (↩)") { state.done() }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.bar)
    }
}

// MARK: - Canvas

final class CanvasView: NSView, NSTextFieldDelegate {
    let image: NSImage
    let cg: CGImage
    private(set) var scale: CGFloat
    let state: AnnotState
    /// Margin around the image (image points); holds the optional background.
    /// Margin around the picture in the editor when there is no background.
    let basePad: CGFloat
    /// Area covered by the screenshot and every combined image, in image points (the screenshot is at 0,0).
    private(set) var content: CGRect
    /// Called when combining images changed `content`, so the window can resize.
    var onContentChange: () -> Void = {}
    private var resizing = false
    private var pixelCache: [ObjectIdentifier: CGImage] = [:]
    private var blurCache: [ObjectIdentifier: CGImage] = [:]
    private lazy var blurred: CGImage? = CanvasView.blur(cg)

    private var shapes: [Shape] = []
    private var undoStack: [[Shape]] = []
    private var redoStack: [[Shape]] = []
    private var current: Shape?
    private var selected: Int?
    private var dragFrom: CGPoint?
    private var dragOriginal: Shape?
    private var dragMoved = false
    private var editor: NSTextField?
    private var editorOrigin = CGPoint.zero
    private var exporting = false
    private var bag: Set<AnyCancellable> = []

    private lazy var pixellated: CGImage? = CanvasView.pixellate(cg)

    static func pixellate(_ cg: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: cg)
        guard let f = CIFilter(name: "CIPixellate") else { return nil }
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(max(10, CGFloat(cg.width) / 90), forKey: kCIInputScaleKey)
        f.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }

    static func blur(_ cg: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: cg)
        guard let f = CIFilter(name: "CIGaussianBlur") else { return nil }
        f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(max(8, CGFloat(cg.width) / 120), forKey: kCIInputRadiusKey)
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }

    private func blurred(_ picture: NSImage) -> CGImage? {
        let key = ObjectIdentifier(picture)
        if let hit = blurCache[key] { return hit }
        guard let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil), let out = CanvasView.blur(cg) else { return nil }
        blurCache[key] = out
        return out
    }

    private func pixellated(_ picture: NSImage) -> CGImage? {
        let key = ObjectIdentifier(picture)
        if let hit = pixelCache[key] { return hit }
        guard let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil), let pix = CanvasView.pixellate(cg) else { return nil }
        pixelCache[key] = pix
        return pix
    }

    init(image: NSImage, cg: CGImage, scale: CGFloat, state: AnnotState) {
        self.image = image
        self.cg = cg
        self.scale = scale
        self.state = state
        basePad = CanvasView.padding(for: image.size)
        content = CGRect(origin: .zero, size: image.size)
        super.init(frame: NSRect(x: 0, y: 0, width: (image.size.width + basePad * 2) * scale,
                                 height: (image.size.height + basePad * 2) * scale))
        registerForDraggedTypes([.fileURL, .png, .tiff])
        // A different background can change the canvas size (padding, aspect ratio).
        state.$backdrop.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.onContentChange()
            self?.needsDisplay = true
        }.store(in: &bag)
        state.$tool.dropFirst().receive(on: RunLoop.main).sink { [weak self] tool in
            if tool != .select { self?.selected = nil; self?.needsDisplay = true }
        }.store(in: &bag)
        // Changing colour or thickness restyles the selected shape.
        state.$color.dropFirst().receive(on: RunLoop.main).sink { [weak self] c in self?.restyle { $0.color = c } }.store(in: &bag)
        state.$width.dropFirst().receive(on: RunLoop.main).sink { [weak self] w in self?.restyle { $0.width = w } }.store(in: &bag)
        state.$arrowStyle.dropFirst().receive(on: RunLoop.main).sink { [weak self] v in
            self?.restyle { if $0.tool == .arrow { $0.style = v } }
        }.store(in: &bag)
        state.$textStyle.dropFirst().receive(on: RunLoop.main).sink { [weak self] v in
            self?.restyle { if $0.tool == .text { $0.style = v } }
        }.store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The whole picture's size and where `area` sits in it. Without a background the editor keeps a dark margin,
    /// the export has none.
    /// Set while flattening the picture for rotate/flip/resize: no background.
    private var plain = false

    private func frameLayout(_ area: CGRect, export: Bool) -> (size: CGSize, origin: CGPoint) {
        let style = plain ? BackdropStyle() : state.backdrop
        if style.isNone {
            let m = export ? 0 : basePad
            return (CGSize(width: area.width + m * 2, height: area.height + m * 2), CGPoint(x: m, y: m))
        }
        return style.layout(content: area.size)
    }

    /// Canvas size in view points for a given scale.
    func viewSize(at scale: CGFloat) -> NSSize {
        let size = frameLayout(content, export: false).size
        return NSSize(width: size.width * scale, height: size.height * scale)
    }

    func setScale(_ s: CGFloat) {
        scale = s
        setFrameSize(viewSize(at: s))
        needsDisplay = true
    }

    /// Union of the screenshot and the combined images.
    private func measure() -> CGRect {
        shapes.filter { $0.tool == .image }.reduce(CGRect(origin: .zero, size: image.size)) { $0.union($1.rect) }
    }

    /// The crop rectangle, if one was drawn (only the latest counts).
    private var crop: CGRect? {
        guard let c = shapes.last(where: { $0.tool == .crop })?.rect else { return nil }
        let r = c.intersection(measure()).integral
        return r.width >= 4 && r.height >= 4 ? r : nil
    }

    private func refit() {
        let u = measure()
        guard u != content else { needsDisplay = true; return }
        content = u
        onContentChange()
        needsDisplay = true
    }

    // MARK: Combining images

    /// Places another picture on the canvas. Without a point it goes to the right of everything, top-aligned.
    func addPicture(_ picture: NSImage, at point: CGPoint? = nil) {
        guard picture.size.width > 0, picture.size.height > 0 else { return }
        let size = picture.size
        let origin: CGPoint
        if let point {
            origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        } else {
            let gap = max(16, (min(content.width, content.height) * 0.03).rounded())
            origin = CGPoint(x: content.maxX + gap, y: content.maxY - size.height)
        }
        add(Shape(tool: .image, points: [origin, CGPoint(x: origin.x + size.width, y: origin.y + size.height)],
                  color: .clear, width: 0, picture: picture))
        selected = shapes.count - 1
        state.tool = .select
        refit()
    }

    private static func pictures(from pb: NSPasteboard) -> [NSImage] {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.compactMap { NSImage(contentsOf: $0) }
        }
        return NSImage(pasteboard: pb).map { [$0] } ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        CanvasView.pictures(from: sender.draggingPasteboard).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pics = CanvasView.pictures(from: sender.draggingPasteboard)
        guard !pics.isEmpty else { return false }
        var p = docPoint(convert(sender.draggingLocation, from: nil))
        for pic in pics {
            addPicture(pic, at: p)
            p.x += 24; p.y -= 24
        }
        window?.makeFirstResponder(self)
        return true
    }

    static func padding(for size: NSSize) -> CGFloat { max(28, (max(size.width, size.height) * 0.06).rounded()) }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: History

    /// Call before every mutation of `shapes`.
    private func checkpoint() {
        undoStack.append(shapes)
        redoStack.removeAll()
    }

    private func add(_ shape: Shape) {
        checkpoint()
        shapes.append(shape)
        needsDisplay = true
    }

    private func restyle(_ change: (inout Shape) -> Void) {
        guard let i = selected, shapes.indices.contains(i) else { return }
        checkpoint()
        change(&shapes[i])
        needsDisplay = true
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(shapes)
        shapes = previous
        selected = nil
        refit()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(shapes)
        shapes = next
        selected = nil
        refit()
    }

    private func deleteSelected() {
        guard let i = selected, shapes.indices.contains(i) else { return }
        checkpoint()
        shapes.remove(at: i)
        selected = nil
        refit()
    }

    // MARK: Mouse

    private func point(_ e: NSEvent) -> CGPoint { docPoint(convert(e.locationInWindow, from: nil)) }

    /// View point → image point.
    private func docPoint(_ p: CGPoint) -> CGPoint {
        let o = frameLayout(content, export: false).origin
        return CGPoint(x: p.x / scale - o.x + content.minX, y: p.y / scale - o.y + content.minY)
    }

    /// Corner handle for resizing a combined image (its bottom-right corner).
    private func handleRect(_ s: Shape) -> CGRect {
        let h = 7 / scale
        return CGRect(x: s.rect.maxX - h, y: s.rect.minY - h, width: h * 2, height: h * 2)
    }

    override func mouseDown(with e: NSEvent) {
        if editor != nil { commitText(); return }
        window?.makeFirstResponder(self)
        let p = point(e)
        switch state.tool {
        case .select:
            if let i = selected, shapes.indices.contains(i), shapes[i].tool == .image,
               handleRect(shapes[i]).insetBy(dx: -4 / scale, dy: -4 / scale).contains(p) {
                resizing = true
                dragFrom = p
                dragOriginal = shapes[i]
                dragMoved = false
                return
            }
            selected = shapes.indices.reversed().first { shapes[$0].tool != .crop && shapes[$0].hit(p) }
            dragFrom = selected == nil ? nil : p
            dragOriginal = selected.map { shapes[$0] }
            dragMoved = false
            needsDisplay = true
        case .text:
            beginText(at: p)
        case .counter:
            let n = shapes.filter { $0.tool == .counter }.count + 1
            add(Shape(tool: .counter, points: [p], color: state.color, width: state.width, number: n))
        default:
            current = Shape(tool: state.tool, points: [p, p], color: state.color, width: state.width,
                            style: state.tool == .arrow ? state.arrowStyle : 0)
        }
    }

    override func mouseDragged(with e: NSEvent) {
        var p = point(e)
        if state.tool == .select {
            // Direct manipulation: the shape tracks the pointer exactly, no easing.
            guard let i = selected, let from = dragFrom, let original = dragOriginal else { return }
            if !dragMoved {
                checkpoint() // one undo step per drag
                dragMoved = true
            }
            if resizing {
                // Proportional resize anchored at the top-left corner.
                let r = original.rect
                let w = max(40, r.width + (p.x - from.x))
                let h = w * r.height / max(1, r.width)
                shapes[i].points = [CGPoint(x: r.minX, y: r.maxY - h), CGPoint(x: r.minX + w, y: r.maxY)]
            } else {
                shapes[i] = original.moved(by: CGSize(width: p.x - from.x, height: p.y - from.y))
            }
            needsDisplay = true
            return
        }
        guard var c = current else { return }
        if c.tool == .pen {
            c.points.append(p)
        } else {
            if e.modifierFlags.contains(.shift), c.tool != .crop, let a = c.points.first {
                let dx = p.x - a.x, dy = p.y - a.y
                if c.tool == .rect || c.tool == .ellipse {
                    let m = max(abs(dx), abs(dy))
                    p = CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
                } else if abs(dx) > abs(dy) { p.y = a.y } else { p.x = a.x }
            }
            if c.tool == .crop, let a = c.points.first {
                if state.cropAspect > 0 {
                    let ratio = CGFloat(state.cropAspect)
                    let dx = p.x - a.x, dy = p.y - a.y
                    var w = abs(dx), h = abs(dy)
                    if w / ratio > h { h = w / ratio } else { w = h * ratio }
                    p = CGPoint(x: a.x + (dx < 0 ? -w : w), y: a.y + (dy < 0 ? -h : h))
                } else {
                    // Snap to the picture's edges.
                    let m = measure(), snap = 8 / scale
                    for x in [m.minX, m.maxX] where abs(p.x - x) < snap { p.x = x }
                    for y in [m.minY, m.maxY] where abs(p.y - y) < snap { p.y = y }
                }
            }
            c.points[c.points.count - 1] = p
        }
        current = c
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        let movedImage = dragMoved && dragOriginal?.tool == .image
        dragFrom = nil
        dragOriginal = nil
        dragMoved = false
        resizing = false
        if movedImage { refit() }
        guard let c = current else { return }
        current = nil
        let a = c.points.first!, b = c.points.last!
        if c.tool == .pen ? c.points.count > 2 : hypot(a.x - b.x, a.y - b.y) > 3 {
            if c.tool == .crop {
                checkpoint()
                shapes.removeAll { $0.tool == .crop }
                shapes.append(c)
            } else {
                add(c)
            }
        }
        needsDisplay = true
    }

    // MARK: Text

    private func beginText(at p: CGPoint) {
        let size = Shape.fontSize(state.width)
        let field = NSTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: size * scale, weight: .semibold)
        field.textColor = state.color
        field.delegate = self
        let h = size * scale * 1.3
        let o = frameLayout(content, export: false).origin
        let vx = (p.x - content.minX + o.x) * scale, vy = (p.y - content.minY + o.y) * scale
        field.frame = NSRect(x: vx, y: vy - h / 2, width: max(60, bounds.width - vx - 4), height: h)
        addSubview(field)
        window?.makeFirstResponder(field)
        editor = field
        editorOrigin = CGPoint(x: p.x + 2 / scale, y: p.y - (h / 2) / scale)
    }

    private func commitText() {
        guard let field = editor else { return }
        editor = nil
        let text = field.stringValue
        field.removeFromSuperview()
        if !text.isEmpty {
            add(Shape(tool: .text, points: [editorOrigin], color: field.textColor ?? state.color,
                      width: state.width, text: text, style: state.textStyle))
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ obj: Notification) { commitText() }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        let nudges: [UInt16: CGSize] = [123: CGSize(width: -1, height: 0), 124: CGSize(width: 1, height: 0),
                                        125: CGSize(width: 0, height: -1), 126: CGSize(width: 0, height: 1)]
        switch e.keyCode {
        case 6 where cmd: e.modifierFlags.contains(.shift) ? redo() : undo()
        case 8 where cmd: state.copy()
        case 1 where cmd: state.save()
        case 51, 117: deleteSelected()
        case 53:
            if selected != nil { selected = nil; needsDisplay = true }
            else if state.tool == .crop, shapes.contains(where: { $0.tool == .crop }) {
                checkpoint()
                shapes.removeAll { $0.tool == .crop }
                needsDisplay = true
            } else { window?.close() }
        case 36, 76: state.done()
        case 123, 124, 125, 126: // arrows nudge the selection
            guard let i = selected, shapes.indices.contains(i), let unit = nudges[e.keyCode] else { return }
            let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            checkpoint()
            shapes[i] = shapes[i].moved(by: CGSize(width: unit.width * step, height: unit.height * step))
            needsDisplay = true
        default:
            if !cmd, let ch = e.charactersIgnoringModifiers?.lowercased(),
               let tool = Tool.drawing.first(where: { $0.key == ch }) {
                state.tool = tool
            } else {
                super.keyDown(with: e)
            }
        }
    }

    /// Demo hook: adds a ready-made shape as if it had just been drawn.
    func demoAdd(_ shape: Shape) {
        shapes.append(shape)
        needsDisplay = true
    }

    /// Test hook: adds one of every shape, then exercises move + undo and leaves one shape selected.
    func addSamples() {
        let w = image.size.width, h = image.size.height
        var n = 0
        for (i, tool) in Tool.drawing.dropFirst().filter({ $0 != .crop }).enumerated() {
            let c = AnnotState.palette[i % 6]
            let x = w * 0.05 + CGFloat(i % 4) * w * 0.24, y = h * 0.08 + CGFloat(i / 4) * h * 0.3
            var s = Shape(tool: tool, points: [CGPoint(x: x, y: y), CGPoint(x: x + w * 0.18, y: y + h * 0.2)], color: c, width: 4)
            if tool == .pen { s.points = (0...20).map { CGPoint(x: x + CGFloat($0) * w * 0.01, y: y + sin(CGFloat($0) / 2) * h * 0.06 + h * 0.08) } }
            if tool == .text { s.text = "Sample text"; s.points = [s.points[0]] }
            if tool == .counter { n += 1; s.number = n; s.points = [s.points[0]] }
            if tool == .pixelate { s.points = [CGPoint(x: w * 0.03, y: h * 0.05), CGPoint(x: w * 0.45, y: h * 0.17)] }
            shapes.append(s)
        }
        // Style variants: curved and double arrows, outlined / label / shadow text.
        shapes.append(Shape(tool: .arrow, points: [CGPoint(x: w * 0.55, y: h * 0.9), CGPoint(x: w * 0.8, y: h * 0.72)],
                            color: .systemPink, width: 4, style: 1))
        shapes.append(Shape(tool: .arrow, points: [CGPoint(x: w * 0.82, y: h * 0.95), CGPoint(x: w * 0.97, y: h * 0.8)],
                            color: .systemTeal, width: 3, style: 2))
        shapes.append(Shape(tool: .text, points: [CGPoint(x: w * 0.05, y: h * 0.88)], color: .systemBlue, width: 4, text: "Label", style: 2))
        shapes.append(Shape(tool: .text, points: [CGPoint(x: w * 0.25, y: h * 0.88)], color: .systemYellow, width: 4, text: "Outline", style: 1))
        state.tool = .select
        let before = shapes[1].points
        checkpoint()
        shapes[1] = shapes[1].moved(by: CGSize(width: 300, height: 0))
        undo()
        precondition(shapes[1].points == before, "undo must restore a moved shape")
        redo()
        undo()
        selected = 1
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        render(area: content, export: false)
        ctx.restoreGState()
    }

    /// Draws background + image + annotations in image-point coordinates into the current graphics context.
    private func render(area: CGRect, export: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let full = CGRect(origin: .zero, size: image.size)
        let style = plain ? BackdropStyle() : state.backdrop
        let hasBG = !style.isNone
        let (size, origin) = frameLayout(area, export: export)
        ctx.saveGState()
        if hasBG { style.drawBackground(in: CGRect(origin: .zero, size: size)) }
        ctx.translateBy(x: origin.x - area.minX, y: origin.y - area.minY)
        // The whole picture in content coordinates, for effects that cover everything.
        let whole = CGRect(x: area.minX - origin.x, y: area.minY - origin.y, width: size.width, height: size.height)
        if hasBG {
            style.drawFramed(full, scaleHint: scale) { image.draw(in: full) }
        } else {
            image.draw(in: full)
        }
        let all = shapes + (current.map { [$0] } ?? [])
        // Pictures, then redactions (they belong to the picture), then the spotlight dimming, then annotations.
        let base: Set<Tool> = [.image, .pixelate, .blur]
        for s in all where s.tool == .image { draw(s, full: full, framed: hasBG) }
        for s in all where s.tool == .pixelate || s.tool == .blur { draw(s, full: full, framed: hasBG) }
        let spots = all.filter { $0.tool == .spotlight }
        if !spots.isEmpty {
            let dim = NSBezierPath(rect: whole)
            for s in spots { dim.append(NSBezierPath(roundedRect: s.rect, xRadius: 8, yRadius: 8)) }
            dim.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.55).setFill()
            dim.fill()
        }
        for s in all where !base.contains(s.tool) && s.tool != .spotlight && s.tool != .crop { draw(s, full: full, framed: hasBG) }
        if !exporting, let c = all.last(where: { $0.tool == .crop }) {
            // Everything outside the crop is shaded; the export leaves it out.
            let shade = NSBezierPath(rect: whole)
            shade.append(NSBezierPath(rect: c.rect))
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.6).setFill()
            shade.fill()
            let edge = NSBezierPath(rect: c.rect)
            edge.lineWidth = 1.5 / scale
            NSColor.white.setStroke()
            edge.stroke()
            let label = "\(Int(c.rect.width * CGFloat(cg.width) / image.size.width)) × \(Int(c.rect.height * CGFloat(cg.width) / image.size.width))"
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12 / scale, weight: .semibold),
                                                        .foregroundColor: NSColor.white]
            (label as NSString).draw(at: CGPoint(x: c.rect.minX + 6 / scale, y: c.rect.maxY + 4 / scale), withAttributes: attrs)
        }
        if !exporting, let i = selected, shapes.indices.contains(i) {
            let dash = [5 / scale, 4 / scale]
            let box = NSBezierPath(roundedRect: shapes[i].bounds.insetBy(dx: -7, dy: -7), xRadius: 4, yRadius: 4)
            box.lineWidth = 1.5 / scale
            NSColor.white.setStroke()
            box.stroke()
            box.setLineDash(dash, count: 2, phase: 0)
            NSColor.controlAccentColor.setStroke()
            box.stroke()
            if shapes[i].tool == .image {
                let knob = NSBezierPath(ovalIn: handleRect(shapes[i]))
                NSColor.white.setFill()
                knob.fill()
                knob.lineWidth = 1.5 / scale
                NSColor.controlAccentColor.setStroke()
                knob.stroke()
            }
        }
        ctx.restoreGState()
    }

    private func draw(_ s: Shape, full: CGRect, framed: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let a = s.points.first, let b = s.points.last else { return }
        s.color.setStroke()
        s.color.setFill()
        switch s.tool {
        case .select:
            break
        case .image:
            guard let pic = s.picture else { return }
            let r = s.rect
            if framed {
                // Same treatment as the screenshot itself: the background's corners and shadow.
                state.backdrop.drawFramed(r, scaleHint: scale) { pic.draw(in: r) }
            } else {
                pic.draw(in: r)
            }
        case .rect:
            let p = NSBezierPath(roundedRect: s.rect, xRadius: 3, yRadius: 3)
            p.lineWidth = s.width
            p.stroke()
        case .ellipse:
            let p = NSBezierPath(ovalIn: s.rect)
            p.lineWidth = s.width
            p.stroke()
        case .line:
            let p = NSBezierPath()
            p.lineWidth = s.width
            p.lineCapStyle = .round
            p.move(to: a)
            p.line(to: b)
            p.stroke()
        case .pen:
            // Smoothed: a curve through the midpoints of the sampled points.
            let p = NSBezierPath()
            p.lineWidth = s.width
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: a)
            let pts = s.points
            if pts.count > 2 {
                for i in 1..<(pts.count - 1) {
                    let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                    p.curve(to: mid, controlPoint1: pts[i], controlPoint2: pts[i])
                }
            }
            p.line(to: b)
            p.stroke()
        case .arrow:
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 1 else { return }
            let head = min(len * 0.6, max(14, s.width * 4.5))
            // Curved arrows bend to the left of their direction by a fifth of their length.
            let ctrl = CGPoint(x: (a.x + b.x) / 2 - (b.y - a.y) * 0.25, y: (a.y + b.y) / 2 + (b.x - a.x) * 0.25)
            let endAng = s.style == 1 ? atan2(b.y - ctrl.y, b.x - ctrl.x) : atan2(b.y - a.y, b.x - a.x)
            let startAng = s.style == 1 ? atan2(a.y - ctrl.y, a.x - ctrl.x) : atan2(a.y - b.y, a.x - b.x)
            func tip(_ at: CGPoint, _ ang: CGFloat) {
                let tri = NSBezierPath()
                tri.move(to: at)
                tri.line(to: CGPoint(x: at.x - cos(ang - 0.45) * head, y: at.y - sin(ang - 0.45) * head))
                tri.line(to: CGPoint(x: at.x - cos(ang + 0.45) * head, y: at.y - sin(ang + 0.45) * head))
                tri.close()
                tri.fill()
            }
            let end = CGPoint(x: b.x - cos(endAng) * head * 0.8, y: b.y - sin(endAng) * head * 0.8)
            let start = s.style == 2 ? CGPoint(x: a.x - cos(startAng) * head * 0.8, y: a.y - sin(startAng) * head * 0.8) : a
            let shaft = NSBezierPath()
            shaft.lineWidth = s.width
            shaft.lineCapStyle = .round
            shaft.move(to: start)
            if s.style == 1 { shaft.curve(to: end, controlPoint1: ctrl, controlPoint2: ctrl) } else { shaft.line(to: end) }
            shaft.stroke()
            tip(b, endAng)
            if s.style == 2 { tip(a, startAng) }
        case .highlight:
            s.color.withAlphaComponent(0.35).setFill()
            NSBezierPath(rect: s.rect).fill()
        case .fill:
            NSBezierPath(roundedRect: s.rect, xRadius: 3, yRadius: 3).fill()
        case .spotlight, .crop:
            break // drawn as part of render()
        case .blur:
            ctx.saveGState()
            NSBezierPath(roundedRect: s.rect, xRadius: 6, yRadius: 6).addClip()
            if let out = blurred { ctx.draw(out, in: full) }
            for other in shapes where other.tool == .image && other.rect.intersects(s.rect) {
                if let pic = other.picture, let out = blurred(pic) { ctx.draw(out, in: other.rect) }
            }
            ctx.restoreGState()
        case .pixelate:
            ctx.saveGState()
            ctx.clip(to: s.rect)
            if let pix = pixellated { ctx.draw(pix, in: full) }
            // Combined images under the area are pixelated too.
            for other in shapes where other.tool == .image && other.rect.intersects(s.rect) {
                if let pic = other.picture, let pix = pixellated(pic) { ctx.draw(pix, in: other.rect) }
            }
            ctx.restoreGState()
        case .text:
            if s.style == 2 {
                let box = s.bounds
                NSBezierPath(roundedRect: box, xRadius: min(10, box.height / 3), yRadius: min(10, box.height / 3)).fill()
            }
            (s.text as NSString).draw(at: a, withAttributes: s.textAttributes)
        case .counter:
            let r = s.counterRadius
            NSBezierPath(ovalIn: s.bounds).fill()
            let dark = s.color == .white || s.color == .systemYellow
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: r * 1.1, weight: .bold),
                .foregroundColor: dark ? NSColor.black : NSColor.white,
            ]
            let str = "\(s.number)" as NSString
            let sz = str.size(withAttributes: attrs)
            str.draw(at: CGPoint(x: a.x - sz.width / 2, y: a.y - sz.height / 2), withAttributes: attrs)
        }
    }

    /// The picture with its annotations burnt in, without background, at full resolution.
    func flattened() -> (CGImage, NSSize)? {
        plain = true
        defer { plain = false }
        guard let data = exportPNG(), let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage else { return nil }
        return (cg, rep.size)
    }

    // MARK: Project files

    func projectShapes() -> [[String: Any]] {
        shapes.map { sh in
            var d: [String: Any] = ["tool": sh.tool.rawValue, "points": sh.points.flatMap { [$0.x, $0.y] },
                                    "width": sh.width, "text": sh.text, "number": sh.number, "style": sh.style]
            if let c = sh.color.usingColorSpace(.sRGB) {
                d["color"] = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
            }
            if let pic = sh.picture, let tiff = pic.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                d["picture"] = png.base64EncodedString()
                d["pictureSize"] = [pic.size.width, pic.size.height]
            }
            return d
        }
    }

    func loadShapes(_ list: [[String: Any]]) {
        shapes = list.compactMap { d in
            guard let t = d["tool"] as? String, let tool = Tool(rawValue: t), let flat = d["points"] as? [Double] else { return nil }
            let pts = stride(from: 0, to: flat.count - 1, by: 2).map { CGPoint(x: flat[$0], y: flat[$0 + 1]) }
            let c = d["color"] as? [Double] ?? [1, 0, 0, 1]
            var sh = Shape(tool: tool, points: pts, color: NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c.count > 3 ? c[3] : 1),
                           width: d["width"] as? Double ?? 4, text: d["text"] as? String ?? "", number: d["number"] as? Int ?? 0)
            sh.style = d["style"] as? Int ?? 0
            if let b64 = d["picture"] as? String, let data = Data(base64Encoded: b64), let pic = NSImage(data: data) {
                if let sz = d["pictureSize"] as? [Double], sz.count == 2 { pic.size = NSSize(width: sz[0], height: sz[1]) }
                sh.picture = pic
            }
            return sh
        }
        undoStack = []
        redoStack = []
        refit()
    }

    /// Full-resolution PNG of the image with annotations (and background, when one is chosen).
    func exportPNG() -> Data? {
        commitText()
        let px = CGFloat(cg.width) / image.size.width
        let area = crop ?? measure()
        let size = frameLayout(area, export: true).size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * px).rounded()),
                                         pixelsHigh: Int((size.height * px).rounded()),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        exporting = true
        defer { exporting = false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        render(area: area, export: true)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Window

final class Annotator: NSObject, NSWindowDelegate {
    private static var open: Set<Annotator> = []

    private let window: NSWindow
    private var canvas: CanvasView
    private let bar: NSView
    private let content: NSView
    private static let barH: CGFloat = 52
    private let state = AnnotState()
    /// Called when the window closes, with the finished image if the user pressed Done or Save.
    private var onClose: ((Data?) -> Void)?
    private var result: Data?

    @discardableResult
    static func open(url: URL, combining others: [URL] = [], onClose: ((Data?) -> Void)? = nil) -> Annotator? {
        if url.pathExtension.lowercased() == "glimpse" { return openProject(url) }
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let a = Annotator(image: image, cg: cg)
        a.onClose = onClose
        open.insert(a)
        for other in others { if let pic = NSImage(contentsOf: other) { a.canvas.addPicture(pic) } }
        return a
    }

    /// A project saved with Save Project…: the original picture, every annotation (still editable) and the background.
    private static func openProject(_ url: URL) -> Annotator? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let b64 = json["image"] as? String, let png = Data(base64Encoded: b64),
              let rep = NSBitmapImageRep(data: png), let cg = rep.cgImage else {
            Toast.show("Could not open the project")
            return nil
        }
        let image = NSImage(cgImage: cg, size: rep.size)
        if let size = json["size"] as? [Double], size.count == 2 { image.size = NSSize(width: size[0], height: size[1]) }
        let a = Annotator(image: image, cg: cg)
        open.insert(a)
        if let bd = json["backdrop"] as? String, let d = bd.data(using: .utf8),
           let style = try? JSONDecoder().decode(BackdropStyle.self, from: d) {
            a.state.backdrop = style
        }
        a.canvas.loadShapes(json["shapes"] as? [[String: Any]] ?? [])
        a.window.title = url.deletingPathExtension().lastPathComponent
        return a
    }

    private func saveProject() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Glimpse Project.glimpse"
        panel.allowedContentTypes = [UTType(filenameExtension: "glimpse") ?? .json]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url,
              let tiff = canvas.image.tiffRepresentation, NSBitmapImageRep(data: tiff) != nil else { return }
        let png = NSBitmapImageRep(cgImage: canvas.cg).representation(using: .png, properties: [:]) ?? Data()
        let json: [String: Any] = [
            "version": 1,
            "image": png.base64EncodedString(),
            "size": [canvas.image.size.width, canvas.image.size.height],
            "shapes": canvas.projectShapes(),
            "backdrop": String(data: (try? JSONEncoder().encode(state.backdrop)) ?? Data(), encoding: .utf8) ?? "",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: json) {
            try? data.write(to: url)
            Toast.show("Project saved — open it with Glimpse → Open…")
        }
    }

    /// Rotate / flip / resize: the annotations are burnt into the picture first.
    private func apply(_ op: ImageOp) {
        guard let (cg, size) = canvas.flattened() else { return }
        let w = cg.width, h = cg.height
        let swap = op == .rotateLeft || op == .rotateRight
        let factor: CGFloat = op == .half ? 0.5 : (op == .double ? 2 : 1)
        let outW = Int(CGFloat(swap ? h : w) * factor), outH = Int(CGFloat(swap ? w : h) * factor)
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        switch op {
        case .rotateLeft:
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.rotate(by: .pi / 2)
        case .rotateRight:
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.rotate(by: -.pi / 2)
        case .flipH:
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.scaleBy(x: -1, y: 1)
        case .flipV:
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.scaleBy(x: 1, y: -1)
        case .half, .double:
            ctx.scaleBy(x: factor, y: factor)
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { return }
        let pt = NSSize(width: (swap ? size.height : size.width) * factor, height: (swap ? size.width : size.height) * factor)
        replaceCanvas(NSImage(cgImage: out, size: pt), out)
    }

    private func replaceCanvas(_ image: NSImage, _ cg: CGImage) {
        let new = CanvasView(image: image, cg: cg, scale: 1, state: state)
        canvas.removeFromSuperview()
        canvas = new
        content.addSubview(new, positioned: .below, relativeTo: bar)
        new.onContentChange = { [weak self] in self?.layout(center: false) }
        layout(center: false)
        window.makeFirstResponder(new)
    }

    /// Fits the canvas (which grows as images are combined) into the screen and resizes the window around it.
    private func layout(center: Bool) {
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let natural = canvas.viewSize(at: 1)
        let scale = min(1, visible.width * 0.9 / natural.width, (visible.height * 0.9 - Annotator.barH - 28) / natural.height)
        canvas.setScale(scale)
        let w = max(canvas.frame.width, max(1320, bar.fittingSize.width))
        let size = NSSize(width: w, height: canvas.frame.height + Annotator.barH)
        canvas.setFrameOrigin(NSPoint(x: (w - canvas.frame.width) / 2, y: 0))
        bar.frame = NSRect(x: 0, y: canvas.frame.height, width: w, height: Annotator.barH)
        if center {
            window.setContentSize(size)
            window.center()
        } else {
            // Keep the title bar where it was.
            let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
            var origin = NSPoint(x: window.frame.midX - frame.width / 2, y: window.frame.maxY - frame.height)
            origin.x = max(visible.minX, min(origin.x, visible.maxX - frame.width))
            origin.y = max(visible.minY, origin.y)
            window.setFrame(NSRect(origin: origin, size: frame.size), display: true)
        }
    }

    private init(image: NSImage, cg: CGImage) {
        canvas = CanvasView(image: image, cg: cg, scale: 1, state: state)
        content = NSView(frame: NSRect(x: 0, y: 0, width: 1320, height: 600))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.11, alpha: 1).cgColor
        bar = NSHostingView(rootView: ToolbarView(state: state))
        content.addSubview(canvas)
        content.addSubview(bar)

        window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Annotate"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        layout(center: true)
        canvas.onContentChange = { [weak self] in self?.layout(center: false) }
        state.imageOp = { [weak self] op in self?.apply(op) }
        state.saveProject = { [weak self] in self?.saveProject() }
        state.addImage = { [weak self] in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = true
            panel.message = "Choose images to combine with this one"
            guard let self, panel.runModal() == .OK else { return }
            panel.urls.compactMap { NSImage(contentsOf: $0) }.forEach { self.canvas.addPicture($0) }
        }

        state.undo = { [weak self] in self?.canvas.undo() }
        state.redo = { [weak self] in self?.canvas.redo() }
        state.copy = { [weak self] in
            guard let data = self?.canvas.exportPNG() else { return }
            Output.copy(png: data)
            Toast.show("Copied")
        }
        state.save = { [weak self] in
            guard let data = self?.canvas.exportPNG() else { return }
            self?.result = data
            if Output.save(png: data) != nil { Toast.show("Saved to Desktop") }
        }
        state.done = { [weak self] in
            guard let self, let data = self.canvas.exportPNG() else { return }
            self.result = data
            Output.copy(png: data)
            Toast.show("Copied")
            self.window.close()
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // Demo hooks for the scripted launch-video session.
    func demoAdd(_ shape: Shape) { canvas.demoAdd(shape) }
    func demoTool(_ tool: Tool) { state.tool = tool }
    func demoColor(_ color: NSColor) { state.color = color }
    func demoBackground(_ index: Int) {
        state.backdrop.source = index == 0 ? "none" : "gradient:\(index - 1)"
    }
    func addPicture(_ image: NSImage) { canvas.addPicture(image) }
    func snapshot() -> Data? { window.contentView?.snapshotPNG() }
    func export() -> Data? { canvas.exportPNG() }

    /// Test hook: rotate right, then export.
    func selfTestRotate() -> Data? {
        apply(.rotateRight)
        return canvas.exportPNG()
    }

    /// Test hook: sample shapes + background, returns (window snapshot, exported image).
    func selfTest(addShapes: Bool = true) -> (Data?, Data?) {
        if addShapes { canvas.addSamples() }
        state.backdrop = BackdropStyle(source: "gradient:7", padding: 0.08, aspect: 16.0 / 9, radius: 16, shadow: true)
        return (window.contentView?.snapshotPNG(), canvas.exportPNG())
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(result)
        onClose = nil
        Annotator.open.remove(self)
    }
}

// MARK: - Background menu

struct BackdropMenu: View {
    @Binding var style: BackdropStyle

    private var title: String {
        if style.isNone { return "Background" }
        if style.source.hasPrefix("gradient:"), let i = Int(style.source.dropFirst(9)), BackdropStyle.gradients.indices.contains(i) {
            return BackdropStyle.gradients[i].name
        }
        if style.source.hasPrefix("color:") {
            return BackdropStyle.colors.first { "color:" + $0.hex == style.source }?.name ?? "Colour"
        }
        return style.source == "wallpaper" ? "Wallpaper" : "Picture"
    }

    var body: some View {
        Menu {
            Picker("Background", selection: $style.source) {
                Text("None").tag("none")
                Divider()
                ForEach(Array(BackdropStyle.gradients.enumerated()), id: \.offset) { i, g in Text(tr(g.name)).tag("gradient:\(i)") }
                Divider()
                ForEach(BackdropStyle.colors, id: \.hex) { c in Text(tr(c.name)).tag("color:" + c.hex) }
                Text("Desktop Wallpaper").tag("wallpaper")
                if style.source.hasPrefix("image:") { Text("Chosen Picture").tag(style.source) }
            }
            .pickerStyle(.inline)
            Button("Choose Picture…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.image]
                if panel.runModal() == .OK, let url = panel.url { style.source = "image:" + url.path }
            }
            Divider()
            Picker("Padding", selection: $style.padding) {
                Text("Small").tag(0.04)
                Text("Medium").tag(0.08)
                Text("Large").tag(0.14)
                Text("Extra Large").tag(0.22)
            }
            Picker("Aspect Ratio", selection: $style.aspect) {
                Text("Fit Content").tag(0.0)
                Text("1:1").tag(1.0)
                Text("4:3").tag(4.0 / 3)
                Text("16:9").tag(16.0 / 9)
                Text("4:5").tag(0.8)
                Text("9:16").tag(9.0 / 16)
            }
            Picker("Position", selection: $style.align) {
                Text("Centre").tag(0)
                Text("Top").tag(1)
                Text("Bottom").tag(2)
                Text("Left").tag(3)
                Text("Right").tag(4)
            }
            Picker("Corners", selection: $style.radius) {
                Text("Square").tag(0.0)
                Text("Small").tag(6.0)
                Text("Rounded").tag(12.0)
                Text("Large").tag(24.0)
            }
            Toggle("Shadow", isOn: $style.shadow)
            Divider()
            Button("Use These Settings by Default") {
                BackdropStyle.saved = style
                Toast.show("Saved as the default background")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.inset.filled")
                Text(tr(title)).font(.system(size: 12, weight: .medium))
            }
        }
        .menuStyle(.borderlessButton).fixedSize().help("Background")
    }
}
