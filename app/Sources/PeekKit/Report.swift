import AppKit

/// How a run went, for an agent: words that name pictures to read. In
/// English, whatever the person reads, as the command's other words are.
nonisolated struct Report: Sendable {
    private let record: Record, clip: Clip, looks: [Look]
    private let other: Record?, then: Clip?, comparison: Comparison?, thenLooks: [Look]
    /// Where its pictures go.
    private let folder: URL
    private var top: Int { record.about.isPhone ? (looks.first?.height ?? 0) / 18 : 0 }

    /// Beside the last run that passed.
    @concurrent static func of(_ record: Record, beside other: Record?, films: URL) async -> Report? {
        let clip = Clip(record), then = other.map(Clip.init).flatMap { $0.frames.isEmpty ? nil : $0 }
        guard !clip.frames.isEmpty else { return nil }
        let looks = await Comparison.looks(clip), others = if let then { await Comparison.looks(then, like: looks.first) } else { [Look]() }
        let top = record.about.isPhone ? (looks.first?.height ?? 0) / 18 : 0
        let comparison = then == nil ? nil : await Comparison.of(clip, looks, others, top: top, failed: record.about.passed == false)
        let folder = films.appending(path: record.stem)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return Report(record: record, clip: clip, looks: looks, other: then == nil ? nil : other, then: then, comparison: comparison, thenLooks: others, folder: folder)
    }

    private init(record: Record, clip: Clip, looks: [Look], other: Record?, then: Clip?, comparison: Comparison?, thenLooks: [Look], folder: URL) {
        (self.record, self.clip, self.looks, self.other, self.then, self.comparison, self.thenLooks, self.folder)
            = (record, clip, looks, other, then, comparison, thenLooks, folder)
    }

    private func save(_ image: CGImage?, _ name: String) -> String? {
        let file = folder.appending(path: name + ".png")
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? data.write(to: file)) != nil else { return nil }
        return file.path
    }

    private func at(_ frame: Int) -> String { clock(record.about.passed(at: clip.reel.times[clip.frames[frame].picture])) }
    private var last: Int { clip.frames.count - 1 }

    private var code: String? { Line(record.about).map { "\($0.file.path):\($0.number)" } ?? record.about.at }

    /// Where it first was not as before, with both pictures.
    private func parting() -> [String] {
        guard let comparison, let then, let first = comparison.differences.first, let one = save(clip.image(first), "differs"),
            let two = save(then.image(comparison.beside[first]), "differs-passed")
        else { return [] }
        let now = looks[first], places = now.places(now.changed(from: thenLooks[comparison.beside[first]], top: top)).prefix(3).map { r in
            "x \(Int(r.minX * 100))-\(Int(r.maxX * 100))%, y \(Int(r.minY * 100))-\(Int(r.maxY * 100))%"
        }
        return ["looks unlike the last run that passed from \(at(first)) on" + (places.isEmpty ? ":" : ", at " + places.joined(separator: "; ") + ":"), "  now:         \(one)", "  passed then: \(two)"]
    }

    /// The few lines under a run that has just failed.
    func failed() -> String {
        var lines = ["how it looked, as pictures to read:"]
        if let end = save(clip.image(last), "failed") { lines.append("  when it failed: \(end)") }
        // An empty window says little.
        if looks.last?.isBlank == true, let before = looks.lastIndex(where: { !$0.isBlank }), let image = save(clip.image(before), "before") {
            lines.append("  before that, at \(at(before)): \(image)")
        }
        lines += parting()
        if let code { lines.append("code: \(code)") }
        lines.append("more: peek show \(record.about.name.contains(" ") ? "'\(record.about.name)'" : record.about.name)")
        return lines.joined(separator: "\n")
    }

    /// All there is to know. `runs`: each time it ran, the last first.
    func whole(_ runs: [Record]) -> String {
        let about = record.about, moments = Moments.pick(Array(zip(looks, clip.frames.map(\.lasted))), top: top, most: 12)
        var lines = ["\(about.name) (\(about.project)): \(about.passed == true ? "passed" : "failed") \(Self.day(record)), took \(clock(about.lasted))"]
        func add(_ name: String, _ what: String?) { if let what, !what.isEmpty { lines.append("\(name): \(what)") } }
        add("why", about.why)
        add("code", code)
        if about.touched { lines.append("a person had the app in their hands during this run") }
        add("folder", about.place)
        add("run again", record.again)
        let images = moments.compactMap { i in clip.image(i).map { (i, $0) } }
        add("all key moments on one sheet", save(Self.sheet(images.map { (at($0.0), $0.1, $0.0 == last && about.passed == false) }), "sheet"))
        lines.append("each of them:")
        for (n, one) in images.enumerated() {
            if let file = save(one.1, "\(n + 1)") { lines.append("  \(at(one.0))  \(file)" + (one.0 == last ? about.passed == false ? "  (failed)" : "  (the end)" : "")) }
        }
        lines += parting()
        if runs.count > 1 { add("runs, the last first", runs.prefix(10).map { "\($0.about.passed == true ? "passed" : "failed") \(Self.day($0))" }.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    static func day(_ record: Record) -> String {
        record.start.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
    }

    // MARK: On one sheet

    /// Side by side in rows, each with its time.
    static func sheet(_ all: [(at: String, image: CGImage, failed: Bool)]) -> CGImage? {
        guard let first = all.first?.image else { return nil }
        let aspect = Double(first.width) / Double(first.height), room = CGSize(width: 1560, height: 1560), label = 26.0, gap = 14.0
        // As many in a row as makes them largest.
        let fits = (1...all.count).map { columns -> (columns: Int, width: Double) in
            let rows = Double((all.count + columns - 1) / columns), n = Double(columns)
            return (columns, min((room.width - gap * (n + 1)) / n, ((room.height - gap * (rows + 1)) / rows - label) * aspect, Double(first.width)))
        }
        let (columns, w) = fits.max { $0.width < $1.width }!, h = w / aspect, rows = (all.count + columns - 1) / columns
        let size = CGSize(width: Double(columns) * (w + gap) + gap, height: Double(rows) * (h + label + gap) + gap)
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0.82, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = before }
        for (i, one) in all.enumerated() {
            let x = gap + Double(i % columns) * (w + gap), y = size.height - Double(i / columns + 1) * (h + label + gap)
            let own = Double(one.image.width) / Double(one.image.height), fit = own > aspect ? CGSize(width: w, height: w / own) : CGSize(width: h * own, height: h)
            context.draw(one.image, in: CGRect(x: x + (w - fit.width) / 2, y: y + (h - fit.height) / 2, width: fit.width, height: fit.height))
            NSAttributedString(string: "\(i + 1)   \(one.at)\(one.failed ? "   failed" : "")", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold), .foregroundColor: one.failed ? NSColor(srgbRed: 0.8, green: 0.1, blue: 0.05, alpha: 1) : .black,
            ]).draw(at: CGPoint(x: x, y: y + h + 3))
        }
        return context.makeImage()
    }

    // MARK: Which test

    /// The last run of the test that is meant: in this checkout, else in
    /// another of the project, else, when it has a name, anywhere. `all`: the
    /// last first.
    static func pick(_ all: [Record], _ name: String?, in folder: String) -> Record? {
        var some = all
        if let name {
            some = all.filter { $0.about.name.caseInsensitiveCompare(name) == .orderedSame }
            if some.isEmpty { some = all.filter { $0.about.title.localizedCaseInsensitiveContains(name) } }
        }
        let here = ours(some, folder), copy = Repo.of(folder)?.copy
        return here.first { $0.about.repo?.copy == copy } ?? here.first ?? (name == nil ? nil : some.first)
    }

    private static func ours(_ all: [Record], _ folder: String) -> [Record] {
        guard let repo = Repo.of(folder) else { return all.filter { $0.about.place?.hasPrefix(folder) == true } }
        return all.filter { $0.about.repo?.name == repo.name }
    }

    /// The tests of the project, those that fail first.
    static func list(_ all: [Record], in folder: String) -> String {
        var seen: Set<String> = []
        let last = ours(all, folder).filter { seen.insert($0.about.key).inserted }
        guard !last.isEmpty else { return "!nothing was recorded in this project yet: put `peek` before the command that runs a test" }
        return (last.filter { $0.about.passed == false } + last.filter { $0.about.passed == true }).prefix(40).map { one in
            let copy = one.about.repo?.copy.map { " [\($0)]" } ?? "", why = one.about.passed == false ? one.about.why.map { "  \(Reason.plain($0))" } ?? "" : ""
            return "\(one.about.passed == true ? "passed" : "failed")  \(day(one))  \(one.about.name)\(copy)\(why)"
        }.joined(separator: "\n")
    }
}

/// What a `peek` command waits for an answer to.
nonisolated struct Ask: Equatable, Sendable {
    enum What: String, Sendable { case failed, show, review }

    /// The command's process: a run that failed asks for itself.
    let from: Int32
    let what: What
    var name: String?
    var folder = ""
    var question: String?
}

/// A recording the person is asked to look at.
nonisolated struct Review: Equatable, Sendable {
    let from: Int32
    /// The record it is of.
    let record: String
    let question: String?
}
