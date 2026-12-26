import Foundation
import VideoToolbox

/// A stream of JPEGs.
nonisolated final class Frames: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// Nothing comes while the screen stays as it is.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = 7 * 24 * 3600
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private let show: @MainActor (Picture) -> Void
    private var task: URLSessionDataTask?
    private var jpeg = Data()
    private let decoder = Decoder()
    private let lock = NSLock()
    private var over = false

    var isOver: Bool { lock.withLock { over } }

    init(_ request: URLRequest, _ show: @escaping @MainActor (Picture) -> Void) {
        self.show = show
        super.init()
        var request = request
        request.timeoutInterval = 7 * 24 * 3600
        let task = Self.session.dataTask(with: request)
        task.delegate = self
        self.task = task
        task.resume()
    }

    func stop() { task?.cancel() }

    // URLSession takes such a stream apart itself: a response for each part.
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        jpeg.removeAll(keepingCapacity: true)
        completionHandler((response as? HTTPURLResponse)?.statusCode ?? 200 == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        jpeg.append(data)
        // Shown as soon as it is whole: the next may be long in coming.
        let end = jpeg.suffix(4)
        guard end.suffix(2) == Data([0xFF, 0xD9]) || end == Data([0xFF, 0xD9, 0x0D, 0x0A]) else { return }
        defer { jpeg.removeAll(keepingCapacity: true) }
        guard let picture = decoder.picture(jpeg: jpeg) else { return }
        DispatchQueue.main.async { [show] in MainActor.assumeIsolated { show(picture) } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.withLock { over = true }
    }
}

/// Pictures out of JPEG or H.264, by the machine's own circuits, in memory
/// the window server draws from. For one thread at a time.
nonisolated final class Decoder: @unchecked Sendable {
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    func picture(jpeg: Data) -> Picture? {
        guard let size = Self.size(of: jpeg) else { return nil }
        let last = format.map(CMVideoFormatDescriptionGetDimensions)
        if last?.width != size.width || last?.height != size.height {
            var new: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreate(
                allocator: nil, codecType: kCMVideoCodecType_JPEG, width: size.width, height: size.height,
                extensions: nil, formatDescriptionOut: &new)
            turn(to: new)
        }
        return picture(jpeg)
    }

    /// What an H.264 stream says of itself before its first picture.
    func begin(h264 parameters: [Data]) {
        var new: CMVideoFormatDescription?
        let whole = parameters.map { [UInt8]($0) }
        whole[0].withUnsafeBufferPointer { a in
            whole[1].withUnsafeBufferPointer { b in
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: [a.baseAddress!, b.baseAddress!],
                    parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4, formatDescriptionOut: &new)
            }
        }
        if let format, let new, CMFormatDescriptionEqual(format, otherFormatDescription: new) { return }
        turn(to: new)
    }

    /// One picture of an H.264 stream.
    func picture(h264 unit: Data) -> Picture? {
        let count = UInt32(unit.count)
        return picture(Data([UInt8(count >> 24 & 255), UInt8(count >> 16 & 255), UInt8(count >> 8 & 255), UInt8(count & 255)]) + unit)
    }

    private func turn(to new: CMVideoFormatDescription?) {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = new
        guard let new else { return }
        let into: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        VTDecompressionSessionCreate(
            allocator: nil, formatDescription: new, decoderSpecification: nil,
            imageBufferAttributes: into as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
    }

    private func picture(_ data: Data) -> Picture? {
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, length = data.count
        guard let session,
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &block) == noErr, let block,
            data.withUnsafeBytes({
                CMBlockBufferReplaceDataBytes(
                    with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: length)
            }) == noErr,
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
                sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &length, sampleBufferOut: &sample) == noErr,
            let sample
        else { return nil }
        // Without the flag to do it later, it is done when this returns.
        nonisolated(unsafe) var picture: Picture?
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { _, _, buffer, _, _ in
            picture = buffer.map { Picture(whole: $0) }
        }
        return picture
    }

    /// From the picture's frame header.
    static func size(of jpeg: Data) -> CMVideoDimensions? {
        jpeg.withUnsafeBytes { b in
            var at = 2
            while at + 9 < b.count, b[at] == 0xFF {
                let marker = b[at + 1]
                if marker == 0xFF { at += 1; continue }
                if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                    return CMVideoDimensions(
                        width: Int32(b[at + 7]) << 8 | Int32(b[at + 8]), height: Int32(b[at + 5]) << 8 | Int32(b[at + 6]))
                }
                at += 2 + (Int(b[at + 2]) << 8 | Int(b[at + 3]))
            }
            return nil
        }
    }
}
