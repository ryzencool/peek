import AppKit
import CryptoKit
import ImageIO

/// How a run looked, a few pictures a second: a folder of them, each named
/// by when it was, in milliseconds.
nonisolated struct Record: Sendable, Identifiable, Equatable {
    /// Beside its pictures.
    struct About: Codable, Sendable {
        var title: String
        var key: String
        var start: Double
        var end: Double?
        var passed: Bool?
        var why: String?
        /// The person had the app in their hands: it may look otherwise.
        var touched = false
        /// While it was held: not part of the test.
        var holds: [ClosedRange<Double>] = []
        /// A phone's upper edge has a clock.
        var isPhone = false
        /// Never let go of by itself.
        var kept: Bool?
        /// The person has done with its failure.
        var settled: Bool?
        /// Where its command was given, and what it was.
        var folder: String?
        var args: [String]?
        /// The line of the test it failed at, `file:line`.
        var at: String?
        /// The project its folder belongs to, and which copy of it that is
        /// when it has several.
        var repo: Repo?

        /// "project · test".
        var project: String { repo?.name ?? (title.contains(" · ") ? String(title.prefix { $0 != "·" }.dropLast()) : "") }
        /// Before it was written down, it was in the key.
        var place: String? { folder ?? (key.hasPrefix("/") ? key.split(separator: "\n").first.map(String.init) : nil) }
        var name: String { title.contains(" · ") ? String(title.drop { $0 != "·" }.dropFirst(2)) : title }
        var isKept: Bool { kept == true }

        /// How long it had run then, in seconds, without the time it was held.
        func passed(at time: Double) -> Double {
            max(time - start - holds.reduce(0) { $0 + max(0, min($1.upperBound, time) - max($1.lowerBound, start)) }, 0) / 1000
        }
        /// How long it took.
        var lasted: Double { end.map(passed(at:)) ?? 0 }
    }

    let folder: URL
    var about: About
    var id: String { folder.pathComponents.suffix(2).joined(separator: "/") }

    /// It passed by itself.
    var isGood: Bool { about.passed == true && !about.touched }
    var start: Date { Date(timeIntervalSince1970: about.start / 1000) }

    /// What files made of it are called.
    var stem: String {
        let day = start.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let name = about.title.replacing(" · ", with: "-").replacing(/[\/:\s]+/, with: "-")
        return "\(name)-\(day.replacing("T", with: "-").replacing("Z", with: ""))"
    }

    /// Its command, as it is typed.
    var again: String? {
        about.args.map { args in
            (["peek"] + args).map { $0.wholeMatch(of: /[\w@%+=:,.\/-]+/) != nil ? $0 : "'" + $0.replacing("'", with: "'\\''") + "'" }.joined(separator: " ")
        }
    }

    static func == (a: Record, b: Record) -> Bool {
        a.id == b.id && a.about.passed == b.about.passed && a.about.kept == b.about.kept && a.about.settled == b.about.settled
    }

    var bytes: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// What was recorded lately, on this Mac alone.
nonisolated struct Records: Sendable {
    let folder: URL

    /// The last ones of each test; for how many days, and how much of the
    /// disk.
    struct Limits: Sendable, Equatable {
        var runs = 20
        var days: Double? = 14
        var bytes = 2_000_000_000
    }

    private func folder(of key: String) -> URL {
        folder.appending(path: SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined())
    }

    /// The latest first.
    func all() -> [Record] {
        Self.inside(folder).flatMap(Self.inside).compactMap(Self.read).filter { $0.about.passed != nil }
            .sorted { $0.about.start > $1.about.start }
    }

    /// The last run of the same test before it that passed by itself.
    func passed(before record: Record) -> Record? {
        Self.inside(folder(of: record.about.key)).compactMap(Self.read)
            .filter { $0.isGood && $0.about.start < record.about.start }
            .max { $0.about.start < $1.about.start }
    }

    private static func inside(_ folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    private static func read(_ folder: URL) -> Record? {
        guard let data = try? Data(contentsOf: folder.appending(path: "about.json")),
            let about = try? JSONDecoder().decode(Record.About.self, from: data)
        else { return nil }
        return Record(folder: folder, about: about)
    }

    func begin(_ about: Record.About, run: Int32) -> Record? {
        let new = folder(of: about.key).appending(path: "\(Int(about.start))-\(run)")
        do {
            // A picture may have anything in it.
            try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        let record = Record(folder: new, about: about)
        write(record)
        return record
    }

    func write(_ record: Record) {
        try? JSONEncoder().encode(record.about).write(to: record.folder.appending(path: "about.json"), options: .atomic)
    }

    func remove(_ record: Record) { try? FileManager.default.removeItem(at: record.folder) }

    /// Every run of that test, the first first.
    func runs(of key: String) -> [Record] {
        Self.inside(folder(of: key)).compactMap(Self.read).filter { $0.about.passed != nil }.sorted { $0.about.start < $1.about.start }
    }

    func change(_ record: Record, _ change: (inout Record.About) -> Void) {
        guard var now = Self.read(record.folder) else { return }
        change(&now.about)
        write(now)
    }

    // MARK: Removed, and back

    private var away: URL { folder.appending(path: ".removed") }

    /// Out of sight, to be brought back until it is emptied.
    func putAway(_ records: [Record]) -> [(from: URL, to: URL)] {
        records.compactMap { record in
            let to = away.appending(path: UUID().uuidString)
            try? FileManager.default.createDirectory(at: away, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            return (try? FileManager.default.moveItem(at: record.folder, to: to)) == nil ? nil : (record.folder, to)
        }
    }

    func bringBack(_ moved: [(from: URL, to: URL)]) {
        for one in moved {
            try? FileManager.default.createDirectory(at: one.from.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: one.to, to: one.from)
        }
    }

    func empty() { try? FileManager.default.removeItem(at: away) }

    // MARK: Let go

    /// Lets go of what is not to be kept; so what a Peek that is gone left
    /// half done, before `begun`. What stays becomes a video each.
    func tidy(begun: Date, limits: Limits = Limits(), now: Date = .now) async {
        for each in Self.inside(folder) {
            let records = Self.inside(each).compactMap(Self.read)
            for one in records where one.about.passed == nil && one.start < begun { remove(one) }
            let done = records.filter { $0.about.passed != nil && !$0.about.isKept }.sorted { $0.about.start > $1.about.start }
            // The one to compare with outlasts all that failed since.
            let good = done.first(where: \.isGood)?.id
            done.dropFirst(limits.runs).filter { $0.id != good }.forEach(remove)
        }
        for record in all() { try? await Reel.wind(record.folder) }
        var size = 0
        for record in all() where !record.about.isKept {
            size += record.bytes
            let isOld = limits.days.map { record.start.timeIntervalSince(now) < -$0 * 86400 } ?? false
            if size > limits.bytes || isOld { remove(record) }
        }
        for each in Self.inside(folder) where Self.inside(each).isEmpty { try? FileManager.default.removeItem(at: each) }
    }
}

/// Writes one run's record. An app with the helper leaves its pictures there
/// itself; those of devices and pages are given.
final class Recording {
    var record: Record
    private let records: Records
    private var due: Picture?
    private var isBusy = false
    private var last = 0.0
    /// The apps told to leave their pictures.
    var told: Set<Int32> = []

    private static let queue = DispatchQueue(label: "peek.record", qos: .utility)
    private nonisolated static let context = CIContext(options: [.cacheIntermediates: false])
    static let apart = 1.0 / 6
    /// The longest side of a picture kept.
    nonisolated static let side = 1200.0

    static var now: Double { Date.now.timeIntervalSince1970 * 1000 }

    init?(_ records: Records, _ session: Session) {
        var about = Record.About(title: session.title, key: session.key, start: Self.now)
        (about.folder, about.args) = (session.folder, session.args)
        about.repo = about.place.flatMap(Repo.of)
        guard let record = records.begin(about, run: session.run) else { return nil }
        self.record = record
        self.records = records
    }

    /// The one that was there last is kept in any case: how it stayed.
    func take(_ picture: Picture) {
        due = picture
        write()
    }

    private func write() {
        guard !isBusy, let picture = due else { return }
        let wait = Self.apart - (Self.now - last) / 1000
        isBusy = true
        guard wait <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [self] in
                isBusy = false
                write()
            }
            return
        }
        due = nil
        last = Self.now
        let file = record.folder.appending(path: "\(Int(last)).jpg")
        Self.queue.async { [self] in
            Self.save(picture, file)
            DispatchQueue.main.async { [self] in
                isBusy = false
                write()
            }
        }
    }

    private nonisolated static func save(_ picture: Picture, _ file: URL) {
        guard let surface = picture.surface else { return }
        var image = CIImage(ioSurface: surface)
        let whole = image.extent, c = picture.crop
        image = image.cropped(to: CGRect(
            x: whole.width * c.minX, y: whole.height * (1 - c.maxY), width: whole.width * c.width, height: whole.height * c.height))
        image = image.oriented([.up, .left, .down, .right][picture.turn.rawValue])
        let scale = min(1, side / max(image.extent.width, image.extent.height))
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let made = context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: space) else { return }
        save(made, file)
    }

    private nonisolated static func save(_ image: CGImage, _ file: URL) {
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        CGImageDestinationFinalize(out)
    }

    /// How the app looked as it went.
    func keep(_ image: CGImage) {
        let file = record.folder.appending(path: "\(Int(Self.now)).jpg")
        Self.queue.async { Self.save(image, file) }
    }

    private var since: Double?

    func hold(_ on: Bool) {
        if on {
            since = since ?? Self.now
        } else if let from = since {
            record.about.holds.append(from...max(Self.now, from))
            since = nil
        }
    }

    /// The last ten minutes or so of a test that goes on and on.
    nonisolated static let most = 3000

    func trim() {
        Self.queue.async { [record] in
            for old in Reel.files(record.folder).dropLast(Self.most) { try? FileManager.default.removeItem(at: old.file) }
        }
    }

    /// Calls `done` once all is written.
    func finish(passed: Bool, why: String?, at: String? = nil, touched: Bool, _ done: @escaping @MainActor @Sendable (Record) -> Void) {
        hold(false)
        record.about.end = Self.now
        record.about.passed = passed
        record.about.why = why
        record.about.at = at
        record.about.touched = touched
        // What was still to be written, and what is being written.
        let picture = due, file = record.folder.appending(path: "\(Int(Self.now)).jpg")
        due = nil
        Self.queue.async { [record, records] in
            if let picture { Self.save(picture, file) }
            records.write(record)
            DispatchQueue.main.async { done(record) }
        }
    }

    /// Stopped: there is nothing to it.
    func drop() {
        due = nil
        Self.queue.async { [records, record] in records.remove(record) }
    }
}
