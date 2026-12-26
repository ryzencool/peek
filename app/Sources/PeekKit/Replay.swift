import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A run watched again: played, stepped through, beside the last one that
/// passed, or taken along as a video.
@Observable
final class ReplayModel {
    enum Export { case ready, making, done }

    let record: Record
    let clip: Clip
    private(set) var picture: CGImage?
    private(set) var beside: CGImage?
    private(set) var places: [CGRect] = []
    private(set) var time = 0.0
    private(set) var isPlaying = false
    private(set) var export = Export.ready
    /// The last run that passed, once it has been looked through.
    private(set) var comparison: Comparison?
    private(set) var compares = false

    @ObservationIgnored private var then: (record: Record, clip: Clip)?
    @ObservationIgnored private var looks: (now: [Look], then: [Look]) = ([], [])
    @ObservationIgnored private var frame = -1
    @ObservationIgnored private var player: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// Its window takes another shape.
    @ObservationIgnored var changed: () -> Void = {}
    private let films: URL

    init(_ record: Record, passed: Record?, films: URL) {
        self.record = record
        self.films = films
        clip = Clip(record)
        if let passed {
            let clip = Clip(passed)
            if !clip.frames.isEmpty { then = (passed, clip) }
        }
        go(to: 0)
        looking = Task { [weak self] in
            guard let self, let then = self.then,
                let made = await Comparison.of(self.clip, then.clip, isPhone: record.about.isPhone, failed: record.about.passed == false),
                !Task.isCancelled
            else { return }
            self.looks = (made.now, made.then)
            self.comparison = made.0
        }
    }

    func stop() {
        player?.cancel()
        looking?.cancel()
    }

    func go(to new: Double) {
        time = min(max(new, 0), clip.length)
        let now = clip.frame(at: time)
        guard now != frame, clip.frames.indices.contains(now) else { return }
        frame = now
        picture = Clip.image(clip.files[clip.frames[now].picture])
        showBeside()
    }

    private func showBeside() {
        guard compares, let comparison, let then, comparison.beside.indices.contains(frame) else {
            (beside, places) = (nil, [])
            return
        }
        let other = comparison.beside[frame]
        beside = Clip.image(then.clip.files[then.clip.frames[other].picture])
        guard comparison.differences.contains(frame) else { return places = [] }
        let now = looks.now[frame], top = record.about.isPhone ? now.height / 18 : 0
        places = now.places(now.changed(from: looks.then[other], top: top))
    }

    func toggle() {
        if isPlaying { return pause() }
        if time >= clip.length - 0.01 { go(to: 0) }
        isPlaying = true
        player = Task { [weak self] in
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.go(to: self.time + now - last)
                last = now
                if self.time >= self.clip.length { return self.pause() }
            }
        }
    }

    private func pause() {
        isPlaying = false
        player?.cancel()
    }

    func scrub(to part: Double) {
        pause()
        go(to: part * clip.length)
    }

    func step(_ by: Int) {
        pause()
        let next = min(max(frame + by, 0), clip.frames.count - 1)
        if clip.frames.indices.contains(next) { go(to: clip.frames[next].start) }
    }

    /// Beside the last that passed, from where they part.
    func compare() {
        guard let comparison else { return }
        compares.toggle()
        if compares, let first = comparison.differences.first {
            pause()
            go(to: clip.frames[first].start)
        }
        showBeside()
        changed()
    }

    /// Where on the way they differ, from 0 to 1.
    var marks: [Double] {
        guard compares, let comparison, clip.length > 0 else { return [] }
        return comparison.differences.map { clip.frames[$0].start / clip.length }
    }

    // MARK: To take along

    private var film: URL {
        let day = Date(timeIntervalSince1970: record.about.start / 1000).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let name = record.about.title.replacing(" · ", with: "-").replacing(/[\/:\s]+/, with: "-")
        return films.appending(path: "\(name) \(day.replacing("T", with: " ").replacing("Z", with: "")).mp4")
    }

    @discardableResult
    func make() async throws -> URL {
        let file = film
        if !FileManager.default.fileExists(atPath: file.path) { try await clip.write(to: file) }
        return file
    }

    /// The video itself is on the pasteboard: to paste in a page, a message
    /// or a folder.
    func copy(to board: NSPasteboard = .general) {
        guard export == .ready else { return }
        export = .making
        Task {
            guard let file = try? await make() else { return export = .ready }
            board.clearContents()
            board.writeObjects([file as NSURL])
            export = .done
            try? await Task.sleep(for: .seconds(1.6))
            export = .ready
        }
    }
}

struct ReplayView: View {
    let model: ReplayModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                if model.compares { side(model.beside, model.places, text("then")) }
                side(model.picture, model.places, model.compares ? text("now") : nil)
            }
            controls
        }
        .padding(14)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) { model.toggle(); return .handled }
        .onKeyPress(.leftArrow) { model.step(-1); return .handled }
        .onKeyPress(.rightArrow) { model.step(1); return .handled }
    }

    private func side(_ image: CGImage?, _ places: [CGRect], _ title: String?) -> some View {
        VStack(spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
                    .overlay { GeometryReader { marks(places, in: $0.size) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func marks(_ places: [CGRect], in size: CGSize) -> some View {
        ForEach(Array(places.enumerated()), id: \.offset) { _, place in
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(.red, lineWidth: 2)
                .frame(width: place.width * size.width + 10, height: place.height * size.height + 10)
                .position(x: place.midX * size.width, y: place.midY * size.height)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            button(model.isPlaying ? "pause.fill" : "play.fill", text(model.isPlaying ? "pause" : "play")) { model.toggle() }
            Scrubber(part: model.clip.length > 0 ? model.time / model.clip.length : 0, marks: model.marks) { model.scrub(to: $0) }
            if model.comparison != nil {
                button("rectangle.split.2x1", text("compare"), on: model.compares) { model.compare() }
            }
            export
        }
    }

    private var export: some View {
        button(model.export == .done ? "checkmark" : "square.and.arrow.up", text(model.export == .done ? "exported" : "export")) { model.copy() }
            .opacity(model.export == .making ? 0.4 : 1)
            .contentTransition(.symbolEffect(.replace))
            // Or pulled out, to where it is wanted.
            .onDrag {
                let item = NSItemProvider()
                item.registerFileRepresentation(forTypeIdentifier: UTType.mpeg4Movie.identifier, visibility: .all) { done in
                    Task { @MainActor in
                        do { done(try await model.make(), false, nil) } catch { done(nil, false, error) }
                    }
                    return nil
                }
                return item
            }
    }

    private func button(_ symbol: String, _ label: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 32, height: 32)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(on ? .accentColor : nil).interactive(), in: .circle)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Where in the clip it is, and where the two runs part.
private struct Scrubber: View {
    let part: Double
    let marks: [Double]
    let scrub: (Double) -> Void

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.14)).frame(height: 6)
                Capsule().fill(.primary.opacity(0.65)).frame(width: max(area.size.width * part, 6), height: 6)
                ForEach(marks, id: \.self) { mark in
                    Capsule().fill(.red).frame(width: 4, height: 16).offset(x: (area.size.width - 4) * mark)
                }
                Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: 16, height: 16).offset(x: (area.size.width - 16) * part)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { scrub(min(max($0.location.x / area.size.width, 0), 1)) })
        }
        .frame(height: 32)
        .accessibilityRepresentation { Slider(value: Binding(get: { part }, set: { scrub($0) })) }
    }
}

/// The window a run is watched again in: one at a time.
final class ReplayWindow: NSObject, NSWindowDelegate {
    private(set) var model: ReplayModel?
    private(set) var panel: NSPanel?

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        /// As in `FloatingPanel`.
        @objc(_hasActiveAppearance) var hasActiveAppearance: Bool { true }
        @objc(_hasActiveAppearanceIgnoringKeyFocus) var hasActiveAppearanceIgnoringKeyFocus: Bool { true }
        @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
        override func cancelOperation(_ sender: Any?) { close() }
    }

    func open(_ record: Record, passed: Record?, films: URL, on screen: NSScreen?) {
        close()
        let model = ReplayModel(record, passed: passed, films: films)
        let panel = Panel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = record.about.title
        if let why = record.about.why { panel.subtitle = why }
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = FloatingPanel.hidden ? NSWindow.Level(Int(CGWindowLevelForKey(.minimumWindow)) + 2) : .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ReplayView(model: model))
        panel.delegate = self
        self.model = model
        self.panel = panel
        model.changed = { [weak self] in self?.lay(on: screen, animate: true) }
        lay(on: screen, animate: false)
        panel.orderFrontRegardless()
        if !Front.isLeft { panel.makeKey() }
    }

    /// As large as its pictures want, and the screen has room for.
    private func lay(on screen: NSScreen?, animate: Bool) {
        guard let panel, let model, let area = (screen ?? .main)?.visibleFrame else { return }
        let aspect = model.picture.map { Double($0.width) / Double($0.height) } ?? 1
        let count = model.compares ? 2.0 : 1.0
        let around = CGSize(width: 28 + 14 * (count - 1), height: 74 + (model.compares ? 24 : 0))
        let height = min(area.height * 0.72, (area.width * 0.86 - around.width) / count / aspect, 900 / aspect)
        let content = CGSize(width: max((height * aspect * count + around.width).rounded(), 340), height: (height + around.height).rounded())
        var frame = panel.frameRect(forContentRect: CGRect(origin: .zero, size: content))
        let middle = panel.isVisible ? CGPoint(x: panel.frame.midX, y: panel.frame.midY) : CGPoint(x: area.midX, y: area.midY)
        frame.origin = CGPoint(
            x: min(max(middle.x - frame.width / 2, area.minX), area.maxX - frame.width),
            y: min(max(middle.y - frame.height / 2, area.minY), area.maxY - frame.height))
        panel.setFrame(frame, display: true, animate: animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func close() { panel?.close() }

    func windowWillClose(_ notification: Notification) {
        model?.stop()
        model = nil
        panel?.delegate = nil
        panel = nil
    }
}
