import AppKit
import SwiftUI

/// A run watched again: played, from one key picture to the next, beside
/// another run, and marked where it is wrong.
@Observable
final class ReplayModel {
    enum Copied { case nothing, making, done }

    /// A picture of the strip.
    struct Moment: Identifiable, Equatable {
        let frame: Int
        let image: CGImage
        var id: Int { frame }
    }

    var record: Record
    let clip: Clip
    /// The run it can be put beside: the last that passed, or the one it is
    /// the next try of.
    let other: Record?
    let isRetry: Bool
    private(set) var picture: CGImage?
    private(set) var beside: CGImage?
    private(set) var places: [CGRect] = []
    private(set) var time = 0.0
    private(set) var frame = -1
    private(set) var isPlaying = false
    private(set) var film = Copied.nothing
    private(set) var handed = false
    private(set) var moments: [Moment] = []
    private(set) var comparison: Comparison?
    private(set) var compares = false
    let line: Line?

    /// What the person put on which frame.
    var drawings: [Int: [Drawing]] = [:]
    var tool = Tool.pen
    /// Where the picture is in the window, y down.
    @ObservationIgnored var paper = CGRect.zero
    /// The words that are being written.
    var writing: Drawing.ID?
    @ObservationIgnored private(set) var wrote = 0.0
    private(set) var copied = false
    var note = ""
    @ObservationIgnored weak var undo: UndoManager?

    @ObservationIgnored private var then: Clip?
    @ObservationIgnored private var looks: (now: [Look], then: [Look]) = ([], [])
    @ObservationIgnored private var player: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored var changed: () -> Void = {}
    private let films: URL

    /// It opens where the run ended. `compares`: as soon as it can.
    init(_ record: Record, beside other: Record?, isRetry: Bool = false, films: URL, compares: Bool = false) {
        self.record = record
        self.films = films
        self.isRetry = isRetry
        clip = Clip(record)
        line = record.about.passed == false ? Line(record.about) : nil
        let then = other.map(Clip.init)
        self.then = then?.frames.isEmpty == false ? then : nil
        self.other = self.then == nil ? nil : other
        go(to: clip.length)
        looking = Task { [weak self] in await self?.look(compares) }
    }

    private var top: Int { record.about.isPhone ? (looks.now.first?.height ?? 0) / 18 : 0 }

    private func look(_ compares: Bool) async {
        let clip = clip, then = then
        looks.now = await Comparison.looks(clip)
        guard !Task.isCancelled else { return }
        let picked = Moments.pick(Array(zip(looks.now, clip.frames.map(\.lasted))), top: top)
        moments = await Self.small(clip, picked)
        guard !Task.isCancelled, let then else { return }
        looks.then = await Comparison.looks(then, like: looks.now.first)
        guard !Task.isCancelled else { return }
        comparison = await Comparison.of(clip, looks.now, looks.then, top: top, failed: record.about.passed == false)
        if compares, !self.compares, !Task.isCancelled { compare() }
    }

    @concurrent private static func small(_ clip: Clip, _ frames: [Int]) async -> [Moment] {
        // One that reads by itself: the first is in use.
        let reel = Reel(clip.reel.folder)
        return frames.compactMap { i in reel.image(clip.frames[i].picture, side: 260).map { Moment(frame: i, image: $0) } }
    }

    func stop() {
        player?.cancel()
        looking?.cancel()
    }

    func go(to new: Double) {
        time = min(max(new, 0), clip.length)
        let now = clip.frame(at: time)
        guard now != frame, clip.frames.indices.contains(now) else { return }
        written()
        frame = now
        picture = clip.image(now)
        showBeside()
    }

    private func showBeside() {
        guard compares, let comparison, let then, comparison.beside.indices.contains(frame) else {
            (beside, places) = (nil, [])
            return
        }
        let other = comparison.beside[frame]
        beside = then.image(other)
        guard comparison.differences.contains(frame) else { return places = [] }
        let now = looks.now[frame]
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

    /// The key picture it is at, or was at last.
    var moment: Int? { moments.last { $0.frame <= frame }?.frame ?? moments.first?.frame }

    func show(_ frame: Int) {
        pause()
        if clip.frames.indices.contains(frame) { go(to: clip.frames[frame].start) }
    }

    func step(_ by: Int) {
        guard let at = moments.firstIndex(where: { $0.frame == moment }) else { return show(min(max(frame + by, 0), clip.frames.count - 1)) }
        // Between two, back is to the one it came from.
        let next = by < 0 && moments[at].frame != frame ? at : min(max(at + by, 0), moments.count - 1)
        show(moments[next].frame)
    }

    /// From where the two part.
    func compare() {
        guard let comparison else { return }
        compares.toggle()
        if compares, let first = comparison.differences.first { show(first) }
        showBeside()
        changed()
    }

    /// What is on this frame and not on the other run's.
    func differs(_ frame: Int) -> Bool { compares && comparison?.differences.contains(frame) == true }

    // MARK: Drawn on

    /// Seconds into the test, without the time it was held.
    var passed: Double {
        guard clip.frames.indices.contains(frame) else { return 0 }
        if time >= clip.length { return record.about.lasted }
        return record.about.passed(at: clip.reel.times[clip.frames[frame].picture])
    }

    /// The person is about to draw: the picture stays.
    func begin() {
        pause()
        written()
    }

    /// New, or in place of what it was.
    func put(_ one: Drawing) {
        var all = drawings[frame] ?? []
        if let i = all.firstIndex(where: { $0.id == one.id }) { all[i] = one } else { all.append(one) }
        change(frame, to: all)
    }

    func remove(_ id: Drawing.ID) { change(frame, to: (drawings[frame] ?? []).filter { $0.id != id }) }

    /// The last one goes first. False: there is none.
    func removeLast() -> Bool {
        written()
        guard let last = drawings[frame]?.last else { return false }
        remove(last.id)
        return true
    }

    private func change(_ frame: Int, to all: [Drawing]) {
        let before = drawings[frame] ?? []
        guard before != all else { return }
        drawings[frame] = all.isEmpty ? nil : all
        undo?.step(self) { me in
            me.show(frame)
            me.change(frame, to: before)
        }
    }

    // Words come letter by letter, and are one thing done.
    @ObservationIgnored private var unwritten: [Drawing]?

    func write(at place: CGPoint) {
        written()
        let new = Drawing(shape: .words(place, ""))
        unwritten = drawings[frame] ?? []
        drawings[frame, default: []].append(new)
        writing = new.id
    }

    func write(_ words: String) {
        guard let i = drawings[frame]?.firstIndex(where: { $0.id == writing }), case .words(let at, _) = drawings[frame]![i].shape else { return }
        if unwritten == nil { unwritten = drawings[frame] }
        drawings[frame]![i].shape = .words(at, words)
    }

    func written() {
        guard writing != nil else { return }
        writing = nil
        wrote = ProcessInfo.processInfo.systemUptime
        guard let before = unwritten else { return }
        unwritten = nil
        let all = (drawings[frame] ?? []).filter { $0.words?.allSatisfy(\.isWhitespace) != true }
        drawings[frame] = before.isEmpty ? nil : before
        change(frame, to: all)
    }

    /// The picture with all that was drawn on it, as the person sees it.
    private func drawn(_ frame: Int) -> CGImage? { clip.image(frame).map { Drawing.on($0, drawings[frame] ?? []) } }

    // MARK: To take along

    /// All an agent has to know to look into it: where it went wrong, with
    /// the pictures, and how to run it again.
    /// `asked`: it is the answer to an agent that waits for it.
    func words(asked: Bool = false) -> String {
        written()
        try? FileManager.default.createDirectory(at: films, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let about = record.about
        var lines = [String(format: text(asked ? "answer-wrong" : about.passed == false ? "tell-failed" : "tell-passed"), about.name, about.project)]
        func add(_ key: String, _ what: String?) { if let what, !what.isEmpty { lines.append(text(key) + what) } }
        func save(_ image: CGImage?, _ suffix: String) -> String? {
            let file = films.appending(path: "\(record.stem)-\(suffix).png")
            guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? data.write(to: file)) != nil else { return nil }
            return file.path
        }
        let shown = drawings.isEmpty ? [frame] : drawings.keys.sorted()
        let said = [note.trimmingCharacters(in: .whitespacesAndNewlines)] + shown.flatMap { (drawings[$0] ?? []).compactMap(\.words) }
        add("tell-note", said.filter { !$0.isEmpty }.joined(separator: " / "))
        add("tell-why", about.why)
        add("tell-line", line.map { "\($0.file.path):\($0.number)" } ?? about.at)
        for (i, one) in shown.enumerated() { add(drawings[one] == nil ? "tell-picture" : "tell-marked", save(drawn(one), "\(i + 1)")) }
        if compares, let beside { add(isRetry ? "tell-before" : "tell-then", save(beside, "0")) }
        add("tell-folder", about.place)
        add("tell-again", record.again)
        return lines.joined(separator: "\n")
    }

    /// The person had something to say.
    var hasRemarks: Bool { !drawings.isEmpty || !note.allSatisfy(\.isWhitespace) }

    func hand(to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(words(), forType: .string)
        nod()
    }

    /// It is on its way.
    func nod() {
        handed = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            handed = false
        }
    }

    /// The picture that is shown, with what is drawn on it.
    func copyPicture(to board: NSPasteboard = .general) {
        written()
        guard let image = drawn(frame) else { return }
        let its = NSBitmapImageRep(cgImage: image), item = NSPasteboardItem()
        // The one agents look for, and the one older apps know.
        if let png = its.representation(using: .png, properties: [:]) { item.setData(png, forType: .png) }
        if let tiff = its.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        board.clearContents()
        board.writeObjects([item])
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }

    @discardableResult
    func make() async throws -> URL {
        let file = films.appending(path: record.stem + ".mp4")
        if !FileManager.default.fileExists(atPath: file.path) { try await clip.write(to: file) }
        return file
    }

    /// The video itself is on the pasteboard: to paste in a page, a message
    /// or a folder.
    func copyFilm(to board: NSPasteboard = .general) {
        guard film == .nothing else { return }
        film = .making
        Task {
            guard let file = try? await make() else { return film = .nothing }
            board.clearContents()
            board.writeObjects([file as NSURL])
            film = .done
            try? await Task.sleep(for: .seconds(1.6))
            film = .nothing
        }
    }
}

/// The picture, or two beside each other.
struct ReplayPictures: View {
    let model: ReplayModel

    var body: some View {
        HStack(spacing: 14) {
            if model.compares, let image = model.beside {
                side(image, text(model.isRetry ? "before" : "then")) { size in differences(in: size) }
            }
            if let image = model.picture {
                side(image, model.compares ? text("now") : nil) { size in
                    differences(in: size)
                    Paper(model: model, size: size)
                }
            }
        }
    }

    private func side<Over: View>(_ image: CGImage, _ title: String?, @ViewBuilder _ over: @escaping (CGSize) -> Over) -> some View {
        VStack(spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
            Image(decorative: image, scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12)) }
                .overlay { GeometryReader { area in ZStack { over(area.size) } } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func differences(in size: CGSize) -> some View {
        ForEach(Array(model.places.enumerated()), id: \.offset) { _, place in
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(.orange.opacity(0.18))
                .frame(width: place.width * size.width + 10, height: place.height * size.height + 10)
                .position(x: place.midX * size.width, y: place.midY * size.height)
                .allowsHitTesting(false)
        }
    }

}

/// The key pictures, all in a row: a click, or a pull across them.
struct Strip: View {
    let model: ReplayModel

    private static let height = 54.0

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(model.moments) { one in
                        let on = one.frame == model.moment, isEnd = one.frame == model.clip.frames.count - 1 && model.record.about.passed == false
                        Button { model.show(one.frame) } label: {
                            Image(decorative: one.image, scale: 2)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(height: Self.height)
                                .clipShape(.rect(cornerRadius: 5, style: .continuous))
                                .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
                                .overlay(alignment: .bottomTrailing) { if isEnd { Failed().font(.system(size: 13)).padding(3) } }
                                .overlay(alignment: .topLeading) { if model.drawings[one.frame] != nil { Circle().fill(.red).frame(width: 7).padding(4) } }
                                .overlay(alignment: .bottom) { if model.differs(one.frame) { Capsule().fill(.orange).frame(height: 3).padding(3) } }
                                .padding(3)
                                .overlay { if on { RoundedRectangle(cornerRadius: 7.5, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2.5) } }
                        }
                        .buttonStyle(.plain)
                        .id(one.frame)
                        .accessibilityLabel(Duration.seconds(model.clip.frames[one.frame].start).formatted(.time(pattern: .minuteSecond)))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            .defaultScrollAnchor(.leading, for: .alignment)
            .onChange(of: model.moment) { _, now in withAnimation(.snappy(duration: 0.2)) { reader.scrollTo(now) } }
            // They come one after the other: the one shown stays in sight.
            .onChange(of: model.moments.count, initial: true) { Task { reader.scrollTo(model.moment) } }
        }
        .frame(height: Self.height + 6)
        .animation(.easeOut(duration: 0.2), value: model.moments)
    }
}

struct Failed: View {
    var body: some View {
        Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .red).accessibilityLabel(text("failed"))
    }
}
