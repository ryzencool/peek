import AVFoundation
import Accelerate
import AppKit
import VideoToolbox

/// A run's pictures: files of their own while it runs, after that one video,
/// a small part as large.
nonisolated final class Reel: @unchecked Sendable {
    /// Beside the video: when each picture was, in milliseconds, and how
    /// large. One smaller than the video is in its upper left corner.
    private struct Index: Codable {
        var frames: [[Double]]
    }

    private enum Store {
        case files([URL])
        case video([[Double]], [CMSampleBuffer])
    }

    let folder: URL
    /// When each picture was, the first first.
    let times: [Double]
    private let lock = NSLock()
    private var store: Store
    private let decoder = Decoder()

    init(_ folder: URL) {
        self.folder = folder
        if let index = Self.index(folder) {
            store = .video(index, [])
            times = index.map { $0[0] }
        } else {
            let files = Self.files(folder)
            store = .files(files.map(\.file))
            times = files.map(\.at)
        }
    }

    private static func index(_ folder: URL) -> [[Double]]? {
        guard let data = try? Data(contentsOf: folder.appending(path: "film.json")),
            let index = try? JSONDecoder().decode(Index.self, from: data), index.frames.allSatisfy({ $0.count == 3 })
        else { return nil }
        return index.frames
    }

    /// The pictures not in a video yet.
    static func files(_ folder: URL) -> [(at: Double, file: URL)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "jpg", let at = Double(file.deletingPathExtension().lastPathComponent) else { return nil }
            return (at, file)
        }.sorted { $0.at < $1.at }
    }

    /// One picture; quick for the one after the last asked for.
    func image(_ i: Int, side: Int? = nil) -> CGImage? {
        lock.withLock {
            if case .files(let files) = store, files.indices.contains(i) {
                if let image = Self.image(files[i], side: side) { return image }
                // Put into a video meanwhile.
                guard let index = Self.index(folder) else { return nil }
                store = .video(index, [])
            }
            return frame(i, side: side)
        }
    }

    private func frame(_ i: Int, side: Int?) -> CGImage? {
        guard case .video(let index, var samples) = store else { return nil }
        if samples.isEmpty {
            samples = Self.samples(folder.appending(path: "film.mp4"))
            store = .video(index, samples)
        }
        guard samples.indices.contains(i), index.indices.contains(i),
            let image = decoder.frame(i, of: samples, width: Int(index[i][1]), height: Int(index[i][2]))
        else { return nil }
        return side.map { Self.scaled(image, $0) } ?? image
    }

    /// Each of them, several at a time, in no order.
    func each(_ wanted: [Int], side: Int, _ body: @Sendable (Int, CGImage?) -> Void) {
        let part = 30
        DispatchQueue.concurrentPerform(iterations: (wanted.count + part - 1) / part) { n in
            // One that reads by itself.
            let reel = Reel(folder)
            for at in n * part..<min((n + 1) * part, wanted.count) {
                autoreleasepool { body(at, reel.times.indices.contains(wanted[at]) ? reel.image(wanted[at], side: side) : nil) }
            }
        }
    }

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

    static func scaled(_ image: CGImage, _ side: Int) -> CGImage {
        let scale = Double(side) / Double(max(image.width, image.height))
        guard scale < 1, let format = vImage_CGImageFormat(cgImage: image), var whole = try? vImage_Buffer(cgImage: image, format: format) else { return image }
        defer { whole.free() }
        guard var small = try? vImage_Buffer(
            width: max(Int((Double(image.width) * scale).rounded()), 1), height: max(Int((Double(image.height) * scale).rounded()), 1), bitsPerPixel: 32)
        else { return image }
        defer { small.free() }
        guard vImageScale_ARGB8888(&whole, &small, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return image }
        return (try? small.createCGImage(format: format)) ?? image
    }

    // MARK: Read

    private static func samples(_ file: URL) -> [CMSampleBuffer] {
        let asset = AVURLAsset(url: file)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var track: AVAssetTrack?
        asset.loadTracks(withMediaType: .video) { tracks, _ in
            track = tracks?.first
            done.signal()
        }
        done.wait()
        guard let track, let reader = try? AVAssetReader(asset: asset) else { return [] }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(out)
        guard reader.startReading() else { return [] }
        var samples: [CMSampleBuffer] = []
        while let sample = out.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { samples.append(sample) }
        }
        return samples
    }

    /// Goes through a video from any of its pictures on.
    private final class Decoder: @unchecked Sendable {
        private var session: VTDecompressionSession?
        /// The one it has decoded last.
        private var at = -1
        private var image: CGImage?

        deinit { if let session { VTDecompressionSessionInvalidate(session) } }

        func frame(_ i: Int, of samples: [CMSampleBuffer], width: Int, height: Int) -> CGImage? {
            if i == at, let image { return image }
            let key = (0...i).last { Self.isKey(samples[$0]) } ?? 0
            var next = i > at && at >= key ? at + 1 : key
            guard let format = CMSampleBufferGetFormatDescription(samples[next]) else { return nil }
            if session == nil || !VTDecompressionSessionCanAcceptFormatDescription(session!, formatDescription: format) {
                if let session { VTDecompressionSessionInvalidate(session) }
                session = nil
                VTDecompressionSessionCreate(
                    allocator: nil, formatDescription: format, decoderSpecification: nil,
                    imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary,
                    outputCallback: nil, decompressionSessionOut: &session)
                next = key
            }
            guard let session else { return nil }
            image = nil
            for n in next...i {
                let last = n == i
                VTDecompressionSessionDecodeFrame(session, sampleBuffer: samples[n], flags: last ? [] : ._DoNotOutputFrame, infoFlagsOut: nil) { [self] _, _, buffer, _, _ in
                    guard last, let buffer else { return }
                    image = Self.copy(buffer, width, height)
                }
            }
            VTDecompressionSessionWaitForAsynchronousFrames(session)
            at = image == nil ? -1 : i
            return image
        }

        /// The buffer is used again for the next one.
        private static func copy(_ buffer: CVPixelBuffer, _ width: Int, _ height: Int) -> CGImage? {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let from = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let row = CVPixelBufferGetBytesPerRow(buffer)
            guard width <= CVPixelBufferGetWidth(buffer), height <= CVPixelBufferGetHeight(buffer),
                let bytes = CGDataProvider(data: Data(bytes: from, count: row * height) as CFData)
            else { return nil }
            return CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: bytes, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }

        private static func isKey(_ sample: CMSampleBuffer) -> Bool {
            let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            return all?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        }
    }

    // MARK: Written

    /// The longest side of a picture in a video.
    static let side = 2560.0

    /// Puts the pictures there into one video.
    static func wind(_ folder: URL) async throws {
        let files = files(folder)
        var shapes: [(at: Double, file: URL, width: Int, height: Int)] = []
        for (at, file) in files {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let w = about[kCGImagePropertyPixelWidth] as? Double, let h = about[kCGImagePropertyPixelHeight] as? Double, w > 1, h > 1
            else { continue }
            let scale = min(1, side / max(w, h))
            shapes.append((at, file, Int(w * scale), Int(h * scale)))
        }
        guard let first = shapes.first, let last = shapes.last else { return }
        // The coder takes even sides only.
        let width = (shapes.map(\.width).max()! + 1) / 2 * 2, height = (shapes.map(\.height).max()! + 1) / 2 * 2
        let part = folder.appending(path: "film.part")
        try? FileManager.default.removeItem(at: part)
        let film = try Movie(part, width: width, height: height, settings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoQualityKey: 0.6, AVVideoAllowFrameReorderingKey: false, AVVideoMaxKeyFrameIntervalKey: 30,
            ] as [String: Any],
        ])
        for shape in shapes {
            guard let image = image(shape.file) else { throw CocoaError(.fileReadCorruptFile) }
            try await film.add(image, at: (shape.at - first.at) / 1000, in: CGRect(x: 0, y: height - shape.height, width: shape.width, height: shape.height))
        }
        try await film.end(at: (last.at - first.at) / 1000 + 0.2)
        if let image = image(last.file, side: 480) { try cover(image, folder) }
        let index = Index(frames: shapes.map { [$0.at, Double($0.width), Double($0.height)] })
        let to = folder.appending(path: "film.mp4")
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: part, to: to)
        guard samples(to).count == shapes.count else { throw CocoaError(.fileWriteUnknown) }
        try JSONEncoder().encode(index).write(to: folder.appending(path: "film.json"), options: .atomic)
        for file in files { try? FileManager.default.removeItem(at: file.file) }
    }

    private static func cover(_ image: CGImage, _ folder: URL) throws {
        guard let out = CGImageDestinationCreateWithURL(folder.appending(path: "cover") as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(out)
    }

    /// How it ended, small.
    static func cover(_ folder: URL) -> CGImage? {
        image(folder.appending(path: "cover")) ?? files(folder).last.flatMap { image($0.file, side: 480) }
    }
}

/// A video being written, a picture at a time.
nonisolated final class Movie {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let to: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int, height: Int

    init(_ file: URL, width: Int, height: Int, settings: [String: Any]) throws {
        (self.width, self.height) = (width, height)
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        to = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        input.mediaTimeScale = 1000
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
    }

    private func time(_ seconds: Double) -> CMTime { CMTime(value: CMTimeValue((seconds * 1000).rounded()), timescale: 1000) }

    /// The rest is black.
    func add(_ image: CGImage, at seconds: Double, in rect: CGRect) async throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            try await Task.sleep(for: .milliseconds(5))
        }
        var made: CVPixelBuffer?
        if let pool = to.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
        guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
        draw(image, in: buffer, rect)
        guard to.append(buffer, withPresentationTime: time(seconds)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private func draw(_ image: CGImage, in buffer: CVPixelBuffer, _ rect: CGRect) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: rect)
    }

    func end(at seconds: Double) async throws {
        input.markAsFinished()
        writer.endSession(atSourceTime: time(seconds))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
