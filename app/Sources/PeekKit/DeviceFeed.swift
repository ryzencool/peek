import AppKit
import VideoToolbox

/// A device's screen, live, and a finger on it. It is the device's own
/// picture, whatever window shows the device, or none.
final class DeviceFeed: Feed {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?
    var frame: CGRect? { nil }

    private let tool: DeviceTool
    private(set) var link: DeviceLink?
    private var frames: Frames?
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?

    init(id: String, tool: DeviceTool) {
        self.id = id
        self.tool = tool
    }

    func start(width: Double, rate: Int32) {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.follow() else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        frames?.stop()
        frames = nil
        socket?.cancel()
        socket = nil
    }

    /// Keeps to the screen in use, upright: one that folds has two, any may be
    /// turned, and the way to it may end and begin again. Says when to look
    /// next.
    private func follow() async -> Duration {
        let now = await tool.link(to: id, afresh: frames?.isOver == true)
        guard loop != nil, !Task.isCancelled else { return .zero }
        if let now, now.screen == link?.screen, now.touch == link?.touch, frames?.isOver == false {
            guard now != link else { return .seconds(1) }
            link = now
            // Turned, a screen may have nothing new to draw.
            if let last { got(last) }
        } else if let now {
            if now.touch != link?.touch {
                socket?.cancel()
                socket = nil
            }
            link = now
            frames?.stop()
            frames = Frames(now.screen) { [weak self] picture in
                self?.got(picture)
            }
        }
        return .seconds(1)
    }

    private var last: Picture?

    private func got(_ picture: Picture) {
        guard loop != nil else { return }
        var picture = picture
        picture.turn = link?.turn ?? .none
        last = picture
        show?(picture)
    }

    // MARK: A finger, and keys

    enum Move: String { case down = "Down", move = "Move", up = "Up" }

    /// `point` on the picture, from 0 to 1, y down; from its lower edge a
    /// finger goes home.
    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool = false) {
        let turn = link?.turn ?? .none, at = turn.onScreen(point)
        var m: [String: Any] = ["cmd": fromEdge ? "edgeTouch" : "touch", "type": move.rawValue, "x": at.x, "y": at.y]
        if fromEdge { m["edge"] = turn.lowerEdge }
        if let panel = link?.panel { m["screen"] = panel }
        send(m)
    }

    func key(_ key: Key, down: Bool) {
        var m: [String: Any] = ["cmd": "key", "direction": down ? "Down" : "Up"]
        if link?.kind == .chromium {
            guard let name = key.name else { return }
            m["key"] = name
            if let code = key.windows { m["code"] = code }
            if let text = key.text, down { m["text"] = text }
        } else {
            guard let code = key.usage else { return }
            m["code"] = code
        }
        send(m)
    }

    func press(_ button: String) {
        for direction in ["Down", "Up"] { send(["cmd": "button", "direction": direction, "button": button]) }
    }

    func wheel(_ point: CGPoint, _ dx: Double, _ dy: Double) {
        send(["cmd": "wheel", "x": point.x, "y": point.y, "dx": dx, "dy": dy])
    }

    private var sent = 0

    private func send(_ message: [String: Any]) {
        guard let link else { return }
        if socket == nil {
            let new = Frames.session.webSocketTask(with: link.touch)
            new.resume()
            socket = new
            listen(new)
        }
        sent += 1
        var message = message
        message["id"] = "peek-\(sent)"
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        socket?.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// What it answers is read, and let go; once it ends, the next touch
    /// opens another.
    private func listen(_ task: URLSessionWebSocketTask) {
        Task { [weak self] in
            while (try? await task.receive()) != nil {}
            if self?.socket === task { self?.socket = nil }
        }
    }
}

/// A stream of JPEGs, each decoded by the machine's own circuits into memory
/// the window server draws from.
private nonisolated final class Frames: NSObject, URLSessionDataDelegate, @unchecked Sendable {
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
    private var decoder: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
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
        guard let picture = decode(jpeg) else { return }
        DispatchQueue.main.async { [show] in MainActor.assumeIsolated { show(picture) } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.withLock { over = true }
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
        decoder = nil
    }

    private func decode(_ jpeg: Data) -> Picture? {
        guard let size = Self.size(of: jpeg) else { return nil }
        let last = format.map(CMVideoFormatDescriptionGetDimensions)
        if decoder == nil || last?.width != size.width || last?.height != size.height {
            if let decoder { VTDecompressionSessionInvalidate(decoder) }
            decoder = nil
            CMVideoFormatDescriptionCreate(
                allocator: nil, codecType: kCMVideoCodecType_JPEG, width: size.width, height: size.height,
                extensions: nil, formatDescriptionOut: &format)
            guard let format else { return nil }
            let into: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ]
            VTDecompressionSessionCreate(
                allocator: nil, formatDescription: format, decoderSpecification: nil,
                imageBufferAttributes: into as CFDictionary, outputCallback: nil, decompressionSessionOut: &decoder)
        }
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, length = jpeg.count
        guard let decoder,
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &block) == noErr, let block,
            jpeg.withUnsafeBytes({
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
        VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { _, _, buffer, _, _ in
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

/// A key of this Mac, as devices know it: by its place on a keyboard (USB),
/// or as a browser names it.
nonisolated struct Key: Equatable {
    let usage: Int?
    var name: String?
    var text: String?
    var windows: Int?

    init(code: UInt16, characters: String = "") {
        usage = Self.usages[code]
        if let (name, windows, text) = Self.named[code] {
            (self.name, self.windows, self.text) = (name, windows, text)
        } else if !characters.isEmpty, characters.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) }) {
            name = characters
            text = characters
        }
    }

    private static let named: [UInt16: (String, Int, String?)] = [
        36: ("Enter", 13, "\r"), 76: ("Enter", 13, "\r"), 48: ("Tab", 9, nil), 51: ("Backspace", 8, nil), 53: ("Escape", 27, nil),
        117: ("Delete", 46, nil), 115: ("Home", 36, nil), 119: ("End", 35, nil), 116: ("PageUp", 33, nil), 121: ("PageDown", 34, nil),
        123: ("ArrowLeft", 37, nil), 126: ("ArrowUp", 38, nil), 124: ("ArrowRight", 39, nil), 125: ("ArrowDown", 40, nil),
        56: ("Shift", 16, nil), 60: ("Shift", 16, nil), 59: ("Control", 17, nil), 62: ("Control", 17, nil),
        58: ("Alt", 18, nil), 61: ("Alt", 18, nil), 55: ("Meta", 91, nil), 54: ("Meta", 93, nil),
    ]

    private static let usages: [UInt16: Int] = {
        var all: [UInt16: Int] = [
            36: 40, 53: 41, 51: 42, 48: 43, 49: 44, 27: 45, 24: 46, 33: 47, 30: 48, 42: 49, 41: 51, 39: 52, 50: 53, 43: 54,
            47: 55, 44: 56, 115: 74, 116: 75, 117: 76, 119: 77, 121: 78, 124: 79, 123: 80, 125: 81, 126: 82, 75: 84, 67: 85,
            78: 86, 69: 87, 76: 88, 65: 99, 10: 100, 59: 224, 56: 225, 58: 226, 55: 227, 62: 228, 60: 229, 61: 230, 54: 231,
        ]
        // A to Z, 1 to 0, and 1 to 0 beside them, in the order USB has them.
        let letters: [UInt16] = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29], pad: [UInt16] = [83, 84, 85, 86, 87, 88, 89, 91, 92, 82]
        for (i, code) in letters.enumerated() { all[code] = 4 + i }
        for (i, code) in digits.enumerated() { all[code] = 30 + i }
        for (i, code) in pad.enumerated() { all[code] = 89 + i }
        return all
    }()
}
