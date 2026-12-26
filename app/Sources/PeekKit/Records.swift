import AppKit
import CryptoKit
import ImageIO

/// How a run looked, a few pictures a second: a folder of them, each named
/// by when it was, in milliseconds.
nonisolated struct Record: Sendable, Identifiable {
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
    }

    let folder: URL
    var about: About
    var id: String { folder.path }

    /// Its pictures, the first first, and when each was.
    func pictures() -> [(at: Double, file: URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "jpg", let at = Double(file.deletingPathExtension().lastPathComponent) else { return nil }
            return (at, file)
        }.sorted { $0.at < $1.at }
    }
}

/// What was recorded lately, on this Mac alone.
nonisolated struct Records: Sendable {
    let folder: URL

    /// Kept of each test: the last that passed, one before it to compare it
    /// with, and the last that failed.
    static let passes = 2, failures = 1
    static let days = 14.0, bytes = 500 << 20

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
            .filter { $0.about.passed == true && !$0.about.touched && $0.about.start < record.about.start }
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

    /// Lets go of what is not to be kept; so what a Peek that is gone left
    /// half done, before `begun`.
    func tidy(begun: Date, now: Date = .now) {
        var size = 0
        for each in Self.inside(folder) {
            let records = Self.inside(each)
            for one in records.compactMap(Self.read) where one.about.passed == nil && one.about.start / 1000 < begun.timeIntervalSince1970 { remove(one) }
            let done = records.compactMap(Self.read).filter { $0.about.passed != nil }.sorted { $0.about.start > $1.about.start }
            for (outcome, count) in [(true, Self.passes), (false, Self.failures)] {
                done.filter { $0.about.passed == outcome }.dropFirst(count).forEach(remove)
            }
        }
        for record in all() {
            let files = (try? FileManager.default.contentsOfDirectory(at: record.folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            size += files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            if size > Self.bytes || record.about.start / 1000 < now.timeIntervalSince1970 - Self.days * 86400 { remove(record) }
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
        let about = Record.About(title: session.title, key: session.key, start: Self.now)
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
            for old in record.pictures().dropLast(Self.most) { try? FileManager.default.removeItem(at: old.file) }
        }
    }

    /// Calls `done` once all is written.
    func finish(passed: Bool, why: String?, touched: Bool, _ done: @escaping @MainActor @Sendable (Record) -> Void) {
        hold(false)
        record.about.end = Self.now
        record.about.passed = passed
        record.about.why = why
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
