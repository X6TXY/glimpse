import AppKit
import Combine
import Common
import CoreImage
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case select, arrow, rect, ellipse, line, pen, highlight, text, counter, pixelate
    var id: String { rawValue }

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

    static func fontSize(_ width: CGFloat) -> CGFloat { 14 + width * 3 }
    var counterRadius: CGFloat { 10 + width * 1.5 }

    var textAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: Shape.fontSize(width), weight: .semibold), .foregroundColor: color]
    }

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
    @Published var background = 0
    var undo: () -> Void = {}
    var redo: () -> Void = {}
    var copy: () -> Void = {}
    var save: () -> Void = {}
    var done: () -> Void = {}

    static let palette: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .black, .white]

    static let backgrounds: [(name: String, from: NSColor, to: NSColor)] = [
        ("Sunset", NSColor(srgbRed: 1.0, green: 0.62, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.93, green: 0.25, blue: 0.48, alpha: 1)),
        ("Ocean", NSColor(srgbRed: 0.25, green: 0.75, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.30, green: 0.32, blue: 0.90, alpha: 1)),
        ("Mint", NSColor(srgbRed: 0.55, green: 0.93, blue: 0.70, alpha: 1), NSColor(srgbRed: 0.10, green: 0.62, blue: 0.66, alpha: 1)),
        ("Violet", NSColor(srgbRed: 0.80, green: 0.55, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.40, green: 0.22, blue: 0.80, alpha: 1)),
        ("Graphite", NSColor(white: 0.45, alpha: 1), NSColor(white: 0.14, alpha: 1)),
        ("Paper", NSColor(white: 1.0, alpha: 1), NSColor(white: 0.90, alpha: 1)),
    ]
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
        .help(help)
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
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 13).frame(height: 30)
                .foregroundStyle(prominent ? Color.white : .primary)
                .background(prominent ? AnyShapeStyle(Color.accentColor.opacity(hovered ? 0.88 : 1))
                                : AnyShapeStyle(.quaternary.opacity(hovered ? 1 : 0.6)),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .help(help)
        .onHover { hovered = $0 }
        .animation(.hover, value: hovered)
    }
}

struct ToolbarView: View {
    @ObservedObject var state: AnnotState

    var body: some View {
        HStack(spacing: 10) {
            ToolGroup {
                ForEach(Tool.allCases) { tool in
                    IconButton(symbol: tool.symbol, help: "\(tool.help) (\(tool.key.uppercased()))", active: state.tool == tool) {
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
            }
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
            Menu {
                Button("No Background") { state.background = 0 }
                Divider()
                ForEach(Array(AnnotState.backgrounds.enumerated()), id: \.offset) { i, bg in
                    Button(bg.name) { state.background = i + 1 }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.inset.filled")
                    Text(state.background == 0 ? "Background" : AnnotState.backgrounds[state.background - 1].name)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .menuStyle(.borderlessButton).fixedSize().help("Background")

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
    let scale: CGFloat
    let state: AnnotState
    /// Margin around the image (image points); holds the optional background.
    let pad: CGFloat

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

    private lazy var pixellated: CGImage? = {
        let ci = CIImage(cgImage: cg)
        guard let f = CIFilter(name: "CIPixellate") else { return nil }
        f.setValue(ci, forKey: kCIInputImageKey)
        f.setValue(max(10, CGFloat(cg.width) / 90), forKey: kCIInputScaleKey)
        f.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }()

    init(image: NSImage, cg: CGImage, scale: CGFloat, state: AnnotState) {
        self.image = image
        self.cg = cg
        self.scale = scale
        self.state = state
        pad = CanvasView.padding(for: image.size)
        super.init(frame: NSRect(x: 0, y: 0, width: (image.size.width + pad * 2) * scale,
                                 height: (image.size.height + pad * 2) * scale))
        state.$background.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        state.$tool.dropFirst().receive(on: RunLoop.main).sink { [weak self] tool in
            if tool != .select { self?.selected = nil; self?.needsDisplay = true }
        }.store(in: &bag)
        // Changing colour or thickness restyles the selected shape.
        state.$color.dropFirst().receive(on: RunLoop.main).sink { [weak self] c in self?.restyle { $0.color = c } }.store(in: &bag)
        state.$width.dropFirst().receive(on: RunLoop.main).sink { [weak self] w in self?.restyle { $0.width = w } }.store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError() }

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
        needsDisplay = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(shapes)
        shapes = next
        selected = nil
        needsDisplay = true
    }

    private func deleteSelected() {
        guard let i = selected, shapes.indices.contains(i) else { return }
        checkpoint()
        shapes.remove(at: i)
        selected = nil
        needsDisplay = true
    }

    // MARK: Mouse

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x / scale - pad, y: p.y / scale - pad)
    }

    override func mouseDown(with e: NSEvent) {
        if editor != nil { commitText(); return }
        window?.makeFirstResponder(self)
        let p = point(e)
        switch state.tool {
        case .select:
            selected = shapes.indices.reversed().first { shapes[$0].hit(p) }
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
            current = Shape(tool: state.tool, points: [p, p], color: state.color, width: state.width)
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
            shapes[i] = original.moved(by: CGSize(width: p.x - from.x, height: p.y - from.y))
            needsDisplay = true
            return
        }
        guard var c = current else { return }
        if c.tool == .pen {
            c.points.append(p)
        } else {
            if e.modifierFlags.contains(.shift), let a = c.points.first {
                let dx = p.x - a.x, dy = p.y - a.y
                if c.tool == .rect || c.tool == .ellipse {
                    let m = max(abs(dx), abs(dy))
                    p = CGPoint(x: a.x + (dx < 0 ? -m : m), y: a.y + (dy < 0 ? -m : m))
                } else if abs(dx) > abs(dy) { p.y = a.y } else { p.x = a.x }
            }
            c.points[c.points.count - 1] = p
        }
        current = c
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        dragFrom = nil
        dragOriginal = nil
        dragMoved = false
        guard let c = current else { return }
        current = nil
        let a = c.points.first!, b = c.points.last!
        if c.tool == .pen ? c.points.count > 2 : hypot(a.x - b.x, a.y - b.y) > 3 { add(c) }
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
        let vx = (p.x + pad) * scale, vy = (p.y + pad) * scale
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
                      width: state.width, text: text))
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
            if selected != nil { selected = nil; needsDisplay = true } else { window?.close() }
        case 36, 76: state.done()
        case 123, 124, 125, 126: // arrows nudge the selection
            guard let i = selected, shapes.indices.contains(i), let unit = nudges[e.keyCode] else { return }
            let step: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            checkpoint()
            shapes[i] = shapes[i].moved(by: CGSize(width: unit.width * step, height: unit.height * step))
            needsDisplay = true
        default:
            if !cmd, let ch = e.charactersIgnoringModifiers?.lowercased(),
               let tool = Tool.allCases.first(where: { $0.key == ch }) {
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
        for (i, tool) in Tool.allCases.dropFirst().enumerated() {
            let c = AnnotState.palette[i % 6]
            let x = w * 0.08 + CGFloat(i % 3) * w * 0.3, y = h * 0.15 + CGFloat(i / 3) * h * 0.28
            var s = Shape(tool: tool, points: [CGPoint(x: x, y: y), CGPoint(x: x + w * 0.2, y: y + h * 0.18)], color: c, width: 4)
            if tool == .pen { s.points = (0...20).map { CGPoint(x: x + CGFloat($0) * w * 0.01, y: y + sin(CGFloat($0) / 2) * h * 0.06 + h * 0.08) } }
            if tool == .text { s.text = "Sample text"; s.points = [s.points[0]] }
            if tool == .counter { n += 1; s.number = n; s.points = [s.points[0]] }
            if tool == .pixelate { s.points = [CGPoint(x: w * 0.03, y: h * 0.05), CGPoint(x: w * 0.45, y: h * 0.17)] }
            shapes.append(s)
        }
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
        render(pad: pad)
        ctx.restoreGState()
    }

    /// Draws background + image + annotations in image-point coordinates into the current graphics context.
    private func render(pad: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let full = CGRect(origin: .zero, size: image.size)
        let hasBG = state.background > 0 && pad > 0
        ctx.saveGState()
        if hasBG {
            let bg = AnnotState.backgrounds[state.background - 1]
            let outer = CGRect(x: 0, y: 0, width: full.width + pad * 2, height: full.height + pad * 2)
            NSGradient(starting: bg.from, ending: bg.to)?.draw(in: outer, angle: -45)
        }
        ctx.translateBy(x: pad, y: pad)
        if hasBG {
            let radius = min(14, pad * 0.3)
            let rounded = NSBezierPath(roundedRect: full, xRadius: radius, yRadius: radius)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -pad * 0.12), blur: pad * 0.45,
                          color: NSColor.black.withAlphaComponent(0.4).cgColor)
            NSColor.black.setFill()
            rounded.fill()
            ctx.restoreGState()
            ctx.saveGState()
            rounded.addClip()
            image.draw(in: full)
            ctx.restoreGState()
        } else {
            image.draw(in: full)
        }
        for s in shapes + (current.map { [$0] } ?? []) { draw(s, full: full) }
        if !exporting, let i = selected, shapes.indices.contains(i) {
            let dash = [5 / scale, 4 / scale]
            let box = NSBezierPath(roundedRect: shapes[i].bounds.insetBy(dx: -7, dy: -7), xRadius: 4, yRadius: 4)
            box.lineWidth = 1.5 / scale
            NSColor.white.setStroke()
            box.stroke()
            box.setLineDash(dash, count: 2, phase: 0)
            NSColor.controlAccentColor.setStroke()
            box.stroke()
        }
        ctx.restoreGState()
    }

    private func draw(_ s: Shape, full: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let a = s.points.first, let b = s.points.last else { return }
        s.color.setStroke()
        s.color.setFill()
        switch s.tool {
        case .select:
            break
        case .rect:
            let p = NSBezierPath(roundedRect: s.rect, xRadius: 3, yRadius: 3)
            p.lineWidth = s.width
            p.stroke()
        case .ellipse:
            let p = NSBezierPath(ovalIn: s.rect)
            p.lineWidth = s.width
            p.stroke()
        case .line, .pen:
            let p = NSBezierPath()
            p.lineWidth = s.width
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: a)
            s.points.dropFirst().forEach { p.line(to: $0) }
            p.stroke()
        case .arrow:
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 1 else { return }
            let head = min(len, max(14, s.width * 4.5))
            let ang = atan2(b.y - a.y, b.x - a.x)
            let base = CGPoint(x: b.x - cos(ang) * head * 0.8, y: b.y - sin(ang) * head * 0.8)
            let shaft = NSBezierPath()
            shaft.lineWidth = s.width
            shaft.lineCapStyle = .round
            shaft.move(to: a)
            shaft.line(to: base)
            shaft.stroke()
            let tri = NSBezierPath()
            tri.move(to: b)
            tri.line(to: CGPoint(x: b.x - cos(ang - 0.45) * head, y: b.y - sin(ang - 0.45) * head))
            tri.line(to: CGPoint(x: b.x - cos(ang + 0.45) * head, y: b.y - sin(ang + 0.45) * head))
            tri.close()
            tri.fill()
        case .highlight:
            s.color.withAlphaComponent(0.35).setFill()
            NSBezierPath(rect: s.rect).fill()
        case .pixelate:
            guard let pix = pixellated else { return }
            ctx.saveGState()
            ctx.clip(to: s.rect)
            ctx.draw(pix, in: full)
            ctx.restoreGState()
        case .text:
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

    /// Full-resolution PNG of the image with annotations (and background, when one is chosen).
    func exportPNG() -> Data? {
        commitText()
        let p = state.background > 0 ? pad : 0
        let px = CGFloat(cg.width) / image.size.width
        let size = NSSize(width: image.size.width + p * 2, height: image.size.height + p * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * px).rounded()),
                                         pixelsHigh: Int((size.height * px).rounded()),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        exporting = true
        defer { exporting = false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        render(pad: p)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Window

final class Annotator: NSObject, NSWindowDelegate {
    private static var open: Set<Annotator> = []

    private let window: NSWindow
    private let canvas: CanvasView
    private let state = AnnotState()
    /// Called when the window closes, with the finished image if the user pressed Done or Save.
    private var onClose: ((Data?) -> Void)?
    private var result: Data?

    @discardableResult
    static func open(url: URL, onClose: ((Data?) -> Void)? = nil) -> Annotator? {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let a = Annotator(image: image, cg: cg)
        a.onClose = onClose
        open.insert(a)
        return a
    }

    private init(image: NSImage, cg: CGImage) {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let barH: CGFloat = 52
        let pad = CanvasView.padding(for: image.size)
        let scale = min(1, visible.width * 0.9 / (image.size.width + pad * 2),
                        (visible.height * 0.9 - barH - 28) / (image.size.height + pad * 2))
        canvas = CanvasView(image: image, cg: cg, scale: scale, state: state)

        let w = max(canvas.frame.width, 1140)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: w, height: canvas.frame.height + barH))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(white: 0.11, alpha: 1).cgColor
        canvas.setFrameOrigin(NSPoint(x: (w - canvas.frame.width) / 2, y: 0))
        let bar = NSHostingView(rootView: ToolbarView(state: state))
        bar.frame = NSRect(x: 0, y: canvas.frame.height, width: w, height: barH)
        content.addSubview(canvas)
        content.addSubview(bar)

        window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Annotate"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()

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
    func demoBackground(_ index: Int) { state.background = index }
    func snapshot() -> Data? { window.contentView?.snapshotPNG() }
    func export() -> Data? { canvas.exportPNG() }

    /// Test hook: sample shapes + background, returns (window snapshot, exported image).
    func selfTest(addShapes: Bool = true) -> (Data?, Data?) {
        if addShapes { canvas.addSamples() }
        state.background = 2
        return (window.contentView?.snapshotPNG(), canvas.exportPNG())
    }

    func windowWillClose(_ notification: Notification) {
        onClose?(result)
        onClose = nil
        Annotator.open.remove(self)
    }
}
