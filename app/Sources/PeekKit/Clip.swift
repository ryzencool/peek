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

    let files: [URL]
    let frames: [Frame]
    var length: Double { frames.last.map { $0.start + $0.shown } ?? 0 }

    /// A picture that stays longer has said what it has to say.
    static let still = 0.6
    /// The last is what it came to.
    static let end = 1.6

    init(_ record: Record) {
        let all = record.pictures()
        files = all.map(\.file)
        frames = Self.cut(all.map(\.at), end: record.about.end ?? all.last?.at ?? 0, holds: record.about.holds)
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

    static func image(_ file: URL, side: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        guard let side else {
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    // MARK: As a film

    /// Writes it as a video any page plays.
    @concurrent func write(to file: URL) async throws {
        guard let first = frames.first.flatMap({ Self.image(files[$0.picture]) }) else { throw CocoaError(.fileReadNoSuchFile) }
        // The coder takes even sides only.
        let width = first.width / 2 * 2, height = first.height / 2 * 2
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        let to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let time = { (t: Double) in CMTime(seconds: t, preferredTimescale: 600) }
        for frame in frames {
            guard let image = Self.image(files[frame.picture]), let pool = to.pixelBufferPool else { continue }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { continue }
            Self.draw(image, in: buffer, width, height)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(5))
            }
            to.append(buffer, withPresentationTime: time(frame.start))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: time(length))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// One of another shape, a turned phone's, is fitted in.
    private static func draw(_ image: CGImage, in buffer: CVPixelBuffer, _ width: Int, _ height: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let w = Double(image.width), h = Double(image.height)
        let scale = abs(w / h - Double(width) / Double(height)) < 0.02
            ? max(Double(width) / w, Double(height) / h) : min(Double(width) / w, Double(height) / h)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: (Double(width) - w * scale) / 2, y: (Double(height) - h * scale) / 2, width: w * scale, height: h * scale))
    }
}
