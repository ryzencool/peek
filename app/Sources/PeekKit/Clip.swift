import AVFoundation
import AppKit

/// A record as it is watched: without the time it was held, and with little
/// of that in which nothing happened.
nonisolated struct Clip: Sendable {
    struct Frame: Sendable, Equatable {
        /// Which of the pictures.
        let picture: Int
        /// When it comes in the clip, and how long it stays there.
        let start, shown: Double
        /// How long it stayed in the test.
        let lasted: Double
    }

    let reel: Reel
    let frames: [Frame]
    var length: Double { frames.last.map { $0.start + $0.shown } ?? 0 }

    /// A picture that stays longer has said what it has to say.
    static let still = 0.6
    /// The last is what it came to.
    static let end = 1.6

    init(_ record: Record) {
        reel = Reel(record.folder)
        frames = Self.cut(reel.times, end: record.about.end ?? reel.times.last ?? 0, holds: record.about.holds)
    }

    /// Times in milliseconds; a clip's in seconds.
    static func cut(_ times: [Double], end: Double, holds: [ClosedRange<Double>]) -> [Frame] {
        let kept = times.indices.filter { i in !holds.contains { $0.contains(times[i]) } }
        var frames: [Frame] = [], at = 0.0
        for (n, i) in kept.enumerated() {
            let until = n + 1 < kept.count ? times[kept[n + 1]] : max(end, times[i])
            let held = holds.reduce(0.0) { $0 + max(0, min($1.upperBound, until) - max($1.lowerBound, times[i])) }
            let lasted = max(until - times[i] - held, 0) / 1000
            let shown = n + 1 == kept.count ? Self.end : min(max(lasted, 1.0 / 30), still)
            frames.append(Frame(picture: i, start: at, shown: shown, lasted: lasted))
            at += shown
        }
        return frames
    }

    /// The frame shown at that time.
    func frame(at time: Double) -> Int { max((frames.firstIndex { $0.start > time } ?? frames.count) - 1, 0) }

    /// The picture of that frame.
    func image(_ frame: Int, side: Int? = nil) -> CGImage? { reel.image(frames[frame].picture, side: side) }

    // MARK: As a film

    /// Writes it as a video any page plays.
    @concurrent func write(to file: URL) async throws {
        // One that reads by itself.
        let reel = Reel(reel.folder)
        guard let first = frames.first.flatMap({ reel.image($0.picture) }) else { throw CocoaError(.fileReadNoSuchFile) }
        // The coder takes even sides only.
        let width = first.width / 2 * 2, height = first.height / 2 * 2
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        let film = try Movie(file, width: width, height: height, settings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        for frame in frames {
            guard let image = reel.image(frame.picture) else { continue }
            try await film.add(image, at: frame.start, in: Self.fit(image, width, height))
        }
        try await film.end(at: length)
    }

    /// One of another shape, a turned phone's, is fitted in.
    private static func fit(_ image: CGImage, _ width: Int, _ height: Int) -> CGRect {
        let w = Double(image.width), h = Double(image.height)
        let scale = abs(w / h - Double(width) / Double(height)) < 0.02
            ? max(Double(width) / w, Double(height) / h) : min(Double(width) / w, Double(height) / h)
        return CGRect(x: (Double(width) - w * scale) / 2, y: (Double(height) - h * scale) / 2, width: w * scale, height: h * scale)
    }
}
