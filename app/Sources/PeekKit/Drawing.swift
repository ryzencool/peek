import AppKit
import SwiftUI

/// Something the person put on a picture: places are from 0 to 1, y down.
nonisolated struct Drawing: Identifiable, Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        case line([CGPoint])
        case arrow(CGPoint, CGPoint)
        case box(CGRect)
        /// From its upper left corner.
        case words(CGPoint, String)
    }

    var shape: Shape
    var id = UUID()

    /// Red as what is wrong, with a white edge that shows on red as well.
    static let red = CGColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1)

    /// As much of the picture everywhere: on the screen, and as it is copied.
    static func width(_ size: CGSize) -> Double { max(size.width, size.height) / 190 }
    static func font(_ size: CGSize) -> Double { max(size.width, size.height) / 42 }

    // MARK: Where it is

    private func path(_ size: CGSize) -> CGPath {
        let on = { (p: CGPoint) in CGPoint(x: p.x * size.width, y: p.y * size.height) }, line = Self.width(size), path = CGMutablePath()
        switch shape {
        case .line(let points):
            guard let first = points.first.map(on) else { break }
            path.move(to: first)
            // Round from the middle of one bit to the middle of the next.
            for (a, b) in zip(points.dropFirst(), points.dropFirst(2)) {
                let (a, b) = (on(a), on(b))
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            path.addLine(to: on(points[points.count - 1]))
        case .arrow(let from, let to):
            let (a, b) = (on(from), on(to)), angle = atan2(b.y - a.y, b.x - a.x), side = min(line * 5, hypot(b.x - a.x, b.y - a.y) * 0.6)
            path.move(to: a)
            path.addLine(to: b)
            path.move(to: CGPoint(x: b.x - side * cos(angle - 0.6), y: b.y - side * sin(angle - 0.6)))
            path.addLine(to: b)
            path.addLine(to: CGPoint(x: b.x - side * cos(angle + 0.6), y: b.y - side * sin(angle + 0.6)))
        case .box(let r):
            let r = CGRect(origin: on(r.origin), size: CGSize(width: r.width * size.width, height: r.height * size.height))
            let corner = min(line * 2.2, r.width / 2, r.height / 2)
            path.addRoundedRect(in: r, cornerWidth: corner, cornerHeight: corner)
        case .words: break
        }
        return path
    }

    static func padding(_ size: CGSize) -> CGSize { CGSize(width: font(size) * 0.5, height: font(size) * 0.28) }

    /// How wide words may get before they go on in the next line.
    static func room(at x: Double, _ size: CGSize) -> Double { max((1 - x) * size.width, size.width * 0.4) - 2 * padding(size).width }

    private static func written(_ words: String, _ size: CGSize) -> NSAttributedString {
        NSAttributedString(string: words, attributes: [.font: NSFont.systemFont(ofSize: font(size), weight: .semibold), .foregroundColor: NSColor.white])
    }

    /// On a picture that large.
    func bounds(_ size: CGSize) -> CGRect {
        guard case .words(let at, let words) = shape else { return path(size).boundingBoxOfPath }
        let pad = Self.padding(size), all = Self.written(words.isEmpty ? " " : words, size)
            .boundingRect(with: CGSize(width: Self.room(at: at.x, size), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        let (w, h) = (ceil(all.width) + 2 * pad.width, ceil(all.height) + 2 * pad.height)
        return CGRect(x: max(min(at.x * size.width, size.width - w), 0), y: max(min(at.y * size.height, size.height - h), 0), width: w, height: h)
    }

    /// The person means this one, there.
    func isAt(_ p: CGPoint, _ size: CGSize) -> Bool {
        if case .words = shape { return bounds(size).contains(p) }
        return path(size).copy(strokingWithWidth: max(Self.width(size), 1) + 10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
    }

    func moved(_ x: Double, _ y: Double) -> Drawing {
        let to = { (p: CGPoint) in CGPoint(x: p.x + x, y: p.y + y) }
        var new = self
        switch shape {
        case .line(let points): new.shape = .line(points.map(to))
        case .arrow(let a, let b): new.shape = .arrow(to(a), to(b))
        case .box(let r): new.shape = .box(r.offsetBy(dx: x, dy: y))
        case .words(let at, let words): new.shape = .words(to(at), words)
        }
        return new
    }

    var words: String? { if case .words(_, let words) = shape { words } else { nil } }

    // MARK: Drawn

    /// In a context whose y goes down.
    func draw(in context: CGContext, _ size: CGSize) {
        context.saveGState()
        defer { context.restoreGState() }
        if let words {
            let r = bounds(size), pad = Self.padding(size), corner = Self.font(size) * 0.42
            context.addPath(CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.setFillColor(Self.red)
            context.fillPath()
            let before = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            Self.written(words, size).draw(with: r.insetBy(dx: pad.width, dy: pad.height), options: [.usesLineFragmentOrigin])
            NSGraphicsContext.current = before
        } else {
            let line = Self.width(size), path = path(size)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for (color, width) in [(CGColor(gray: 1, alpha: 0.9), line * 1.7), (Self.red, line)] {
                context.addPath(path)
                context.setStrokeColor(color)
                context.setLineWidth(width)
                context.strokePath()
            }
        }
    }

    /// The picture with all of them on it.
    static func on(_ image: CGImage, _ all: [Drawing]) -> CGImage {
        guard !all.isEmpty,
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        let size = CGSize(width: image.width, height: image.height)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        for one in all { one.draw(in: context, size) }
        return context.makeImage() ?? image
    }
}

/// What a pull across the picture makes.
enum Tool: CaseIterable {
    case pen, arrow, box, words

    var symbol: String {
        switch self {
        case .pen: "scribble"
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .words: "textformat"
        }
    }

    var label: String {
        switch self {
        case .pen: text("pen")
        case .arrow: text("arrow")
        case .box: text("box")
        case .words: text("words")
        }
    }
}

/// The picture is drawn on right there. A pull draws; one that begins on
/// something moves it, but for the pen, whose lines may begin anywhere.
struct Paper: View {
    let model: ReplayModel
    let size: CGSize
    @State private var pull: Drawing?
    @State private var moves: Drawing?
    @State private var over: Drawing.ID?
    @State private var isDown = false
    /// This click is the end of words, and not the place for new ones.
    @State private var ends = false

    var body: some View {
        let all = shown
        ZStack(alignment: .topLeading) {
            SwiftUI.Canvas { context, _ in
                context.withCGContext { cg in for one in all where one.id != model.writing { one.draw(in: cg, size) } }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Color.clear.contentShape(.rect)
                .pointerStyle(over != nil && model.tool != .pen ? .grabIdle : model.tool == .words ? .horizontalText : .rectSelection)
                .gesture(drawing)
                .onContinuousHover { phase in
                    if case .active(let at) = phase { over = hit(at)?.id ?? over.flatMap { id in all.first { $0.id == id && remover($0).contains(at) } }?.id } else { over = nil }
                }
                .contextMenu {
                    Button(text("copy-picture")) { model.copyPicture() }
                    Button(text("export")) { model.copyFilm() }
                }
            if let one = all.first(where: { $0.id == over }), pull == nil, moves == nil, one.id != model.writing {
                let at = remover(one)
                Button { model.remove(one.id) } label: {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7)).font(.system(size: 17))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text("unmark"))
                .position(x: at.midX, y: at.midY)
            }
            if let one = all.first(where: { $0.id == model.writing }), let words = one.words { field(one, words) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.paper = $0 }
        .onChange(of: model.frame) { (pull, moves, over) = (nil, nil, nil) }
    }

    private var shown: [Drawing] {
        let all = model.drawings[model.frame] ?? []
        return all.map { $0.id == moves?.id ? moves! : $0 } + (pull.map { [$0] } ?? [])
    }

    private func hit(_ p: CGPoint) -> Drawing? { (model.drawings[model.frame] ?? []).last { $0.isAt(p, size) } }

    /// Where the button is that takes it away: always on the picture.
    private func remover(_ one: Drawing) -> CGRect {
        let r = one.bounds(size)
        return CGRect(x: min(max(r.maxX + 2, 10), size.width - 10) - 10, y: min(max(r.minY - 2, 10), size.height - 10) - 10, width: 20, height: 20)
    }

    private func field(_ one: Drawing, _ words: String) -> some View {
        let r = one.bounds(size), pad = Drawing.padding(size), font = Drawing.font(size)
        return Field(words: words, font: font, change: { model.write($0) }, end: { model.written() })
            // A little more, for the caret.
            .frame(width: r.width - 2 * pad.width + 3, height: r.height - 2 * pad.height, alignment: .topLeading)
            .padding(.leading, pad.width)
            .padding(.trailing, pad.width - 3)
            .padding(.vertical, pad.height)
            .background(Color(cgColor: Drawing.red), in: .rect(cornerRadius: font * 0.42))
            .offset(x: r.minX, y: r.minY)
            .id(one.id)
    }

    private var drawing: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let a = drag.startLocation, b = drag.location
                if !isDown {
                    isDown = true
                    ends = model.writing != nil || ProcessInfo.processInfo.systemUptime - model.wrote < 0.15
                    model.begin()
                }
                guard hypot(drag.translation.width, drag.translation.height) > 3 || pull != nil || moves != nil else { return }
                if moves != nil || (pull == nil && model.tool != .pen), let one = moves ?? hit(a), let from = (model.drawings[model.frame] ?? []).first(where: { $0.id == one.id }) {
                    return moves = from.moved(drag.translation.width / size.width, drag.translation.height / size.height)
                }
                let (from, to) = (part(a), part(b))
                switch model.tool {
                case .pen:
                    guard case .line(var points) = pull?.shape else { return pull = Drawing(shape: .line([from, to])) }
                    points.append(to)
                    pull?.shape = .line(points)
                case .arrow: pull = Drawing(shape: .arrow(from, to), id: pull?.id ?? UUID())
                case .box: pull = Drawing(shape: .box(CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))), id: pull?.id ?? UUID())
                case .words: break
                }
            }
            .onEnded { drag in
                isDown = false
                defer { (pull, moves) = (nil, nil) }
                if let moves { return model.put(moves) }
                if let pull {
                    let r = pull.bounds(size)
                    if max(r.width, r.height) > 6 { model.put(pull) }
                    return
                }
                let at = drag.startLocation
                if let one = hit(at), one.words != nil { return model.writing = one.id }
                guard model.tool == .words, !ends else { return }
                let half = Drawing.font(size) * 0.6 + Drawing.padding(size).height
                model.write(at: CGPoint(x: at.x / size.width, y: max(at.y - half, 0) / size.height))
            }
    }

    private func part(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x / size.width, 0), 1), y: min(max(p.y / size.height, 0), 1)) }
}

/// Words being written. SwiftUI's own field tells of what an input method
/// composes only once it is chosen: there would be no room for it.
private struct Field: NSViewRepresentable {
    let words: String
    let font: Double
    let change: (String) -> Void, end: () -> Void

    func makeNSView(context: Context) -> Input {
        let view = Input(frame: .zero)
        view.string = words
        (view.drawsBackground, view.isRichText, view.textColor, view.insertionPointColor) = (false, false, .white, .white)
        view.markedTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: NSColor.white]
        view.selectedTextAttributes = [.backgroundColor: NSColor.white.withAlphaComponent(0.35)]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.allowsUndo = true
        view.setAccessibilityLabel(text("words"))
        return view
    }

    func updateNSView(_ view: Input, context: Context) {
        (view.change, view.end) = (change, end)
        let its = NSFont.systemFont(ofSize: font, weight: .semibold)
        if view.font != its { view.font = its }
    }

    final class Input: NSTextView {
        var change: (String) -> Void = { _ in }
        var end: () -> Void = {}
        private let undone = UndoManager()
        /// Letters are not among the things done to the picture.
        override var undoManager: UndoManager? { undone }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.makeFirstResponder(self)
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }

        override func didChangeText() {
            super.didChangeText()
            change(string)
        }

        override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            change(self.string)
        }

        /// ⌥⏎ goes on in the next line.
        override func insertNewline(_ sender: Any?) { window?.makeFirstResponder(nil) }

        override func resignFirstResponder() -> Bool {
            if hasMarkedText() { inputContext?.discardMarkedText(); unmarkText() }
            change(string)
            defer { end() }
            return super.resignFirstResponder()
        }
    }
}

/// When it is, what to draw with, and the picture to go.
struct Tools: View {
    @Bindable var model: ReplayModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(wide: true)
            row(wide: false)
        }
    }

    private func row(wide: Bool) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(clock(model.passed)) / \(clock(model.record.about.lasted))")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(Tool.allCases, id: \.self) { tool in
                    let on = model.tool == tool
                    Button { model.tool = tool } label: {
                        Image(systemName: tool.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(width: 34, height: 28)
                            .background { if on { Capsule().fill(Color(cgColor: Drawing.red)) } }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .help(tool.label)
                }
            }
            .padding(3)
            .glassEffect(.regular.interactive(), in: .capsule)
            Button { model.copyPicture() } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace)).frame(width: 16)
                    if wide { Text(text("copy-picture")) }
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, wide ? 14 : 9)
                .frame(height: 34)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(text("copy-picture"))
            .help(text("copy-picture") + " ⌘C")
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// Minutes and seconds.
nonisolated func clock(_ seconds: Double) -> String {
    let all = Int(seconds.rounded())
    return all < 3600 ? String(format: "%d:%02d", all / 60, all % 60) : String(format: "%d:%02d:%02d", all / 3600, all / 60 % 60, all % 60)
}
