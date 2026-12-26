import AppKit
import ScreenCaptureKit

/// A frame of an app's window, in the graphics memory it was drawn to:
/// shown without a copy.
nonisolated struct Picture: @unchecked Sendable {
    /// Keeps the memory; a simulator's screen is kept by itself.
    let buffer: CVPixelBuffer?
    let surface: IOSurface?
    /// The part of it that is the window (the rest is empty while the
    /// window's shape changes), from 0 to 1, y down.
    let crop: CGRect
    /// As it lies in memory; a device held sideways still draws upright.
    private let shape: Double
    var turn = Turn.none

    var aspect: Double { turn.isSideways ? 1 / shape : shape }

    /// All of the buffer.
    init(whole buffer: CVPixelBuffer) {
        self.buffer = buffer
        surface = Self.surface(buffer)
        crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        shape = Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer))
    }

    private static func surface(_ buffer: CVPixelBuffer) -> IOSurface? {
        CVPixelBufferGetIOSurface(buffer).map { unsafeBitCast($0.takeUnretainedValue(), to: IOSurface.self) }
    }

    /// Memory that is drawn to again and again.
    init(live surface: IOSurface, turn: Turn) {
        buffer = nil
        self.surface = surface
        self.turn = turn
        crop = CGRect(x: 0, y: 0, width: 1, height: 1)
        shape = Double(surface.width) / Double(max(surface.height, 1))
    }

    init?(_ sample: CMSampleBuffer) {
        guard let buffer = sample.imageBuffer,
            let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
            let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue
        else { return nil }
        self.buffer = buffer
        surface = Self.surface(buffer)
        let width = Double(CVPixelBufferGetWidth(buffer)), height = Double(CVPixelBufferGetHeight(buffer))
        let scale = info[.scaleFactor] as? Double ?? 1
        var content = CGRect(x: 0, y: 0, width: width, height: height)
        if let given = info[.contentRect], let rect = CGRect(dictionaryRepresentation: given as! CFDictionary) {
            let pixels = CGRect(
                x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            if pixels.width > 1, pixels.height > 1 { content = pixels.intersection(content) }
        }
        crop = CGRect(
            x: content.minX / width, y: content.minY / height,
            width: content.width / width, height: content.height / height)
        shape = content.width / content.height
    }
}

/// The largest window of an app without the helper, recorded live wherever
/// the window is: behind others, or below the desktop.
final class Mirror: NSObject, Feed {
    let pid: Int32
    var source: Source { .app(pid) }
    var show: ((Picture) -> Void)?
    /// The person stopped it from the system's menu.
    var stopped: (() -> Void)?

    private var stream: SCStream?
    private var window: CGWindowID = 0
    private var aspect = 1.0
    private var pixels = 0.0
    private var rate: Int32 = 60
    private var loop: Task<Void, Never>?
    private let queue = DispatchQueue(label: "peek.mirror", qos: .userInteractive)

    init(pid: Int32) {
        self.pid = pid
    }

    /// Of `width` pixels, at most `rate` frames a second; a window that does
    /// not change costs none.
    func start(width: Double, rate: Int32) {
        let changed = abs(width - pixels) > 1 || rate != self.rate
        pixels = width
        self.rate = rate
        if loop == nil {
            loop = Task { await follow() }
        } else if changed {
            configure()
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        let last = stream
        stream = nil
        window = 0
        if let last { Task { try? await last.stopCapture() } }
    }

    /// Its window's place on the screen.
    var frame: CGRect? {
        guard let bounds = (window != 0 ? Self.windows(of: pid).first { $0.id == window } : nil)?.bounds
            ?? Self.largest(of: pid)?.bounds
        else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    /// Keeps to the app's largest window: it may open late, and give way to
    /// another.
    private func follow() async {
        while !Task.isCancelled {
            let best = Self.largest(of: pid)?.id
            if let best, best != window || stream == nil {
                if let found = await find(), !Task.isCancelled { await turn(to: found.filter, found.id, found.aspect) }
            }
            try? await Task.sleep(for: .milliseconds(stream == nil ? 60 : 1000))
        }
    }

    private func find() async -> (filter: SCContentFilter, id: CGWindowID, aspect: Double)? {
        guard let id = Self.largest(of: pid)?.id,
            let content = await Self.content(),
            let window = content.windows.first(where: { $0.windowID == id })
        else { return nil }
        return (SCContentFilter(desktopIndependentWindow: window), id, window.frame.width / max(window.frame.height, 1))
    }

    /// The system does not always answer; then it is asked again.
    static func content() async -> SCShareableContent? {
        await withDeadline(.seconds(1.5)) {
            try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
    }

    private func turn(to filter: SCContentFilter, _ id: CGWindowID, _ aspect: Double) async {
        self.aspect = aspect
        if let stream {
            window = id
            try? await stream.updateContentFilter(filter)
            configure()
            return
        }
        let new = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            try new.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            stream = new
            window = id
            try await new.startCapture()
        } catch {
            if stream === new {
                stream = nil
                window = 0
            }
        }
    }

    private var configuration: SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = max(Int(pixels), 16)
        c.height = max(Int(pixels / aspect), 16)
        c.minimumFrameInterval = CMTime(value: 1, timescale: rate)
        c.queueDepth = 4
        c.showsCursor = false
        c.ignoreShadowsSingleWindow = true
        c.pixelFormat = kCVPixelFormatType_32BGRA
        return c
    }

    private func configure() {
        guard let stream else { return }
        let c = configuration
        Task { try? await stream.updateConfiguration(c) }
    }

    private func got(_ picture: Picture) {
        guard loop != nil else { return }
        if abs(picture.aspect / aspect - 1) > 0.01 {
            aspect = picture.aspect
            configure()
        }
        show?(picture)
    }

    private struct Window {
        let id: CGWindowID
        let bounds: CGRect
        let onScreen: Bool
    }

    private static func windows(of pid: Int32) -> [Window] {
        let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return all.compactMap { w in
            guard w[kCGWindowOwnerPID] as? Int32 == pid, let id = w[kCGWindowNumber] as? CGWindowID,
                let given = w[kCGWindowBounds], let bounds = CGRect(dictionaryRepresentation: given as! CFDictionary),
                bounds.width >= 80, bounds.height >= 80, w[kCGWindowAlpha] as? Double ?? 1 > 0
            else { return nil }
            return Window(id: id, bounds: bounds, onScreen: w[kCGWindowIsOnscreen] as? Bool ?? false)
        }
    }

    private static func largest(of pid: Int32) -> Window? {
        windows(of: pid).max {
            ($0.onScreen ? 1 : 0, $0.bounds.width * $0.bounds.height)
                < ($1.onScreen ? 1 : 0, $1.bounds.width * $1.bounds.height)
        }
    }

    /// Whether the app has a window to show.
    static func hasWindow(_ pid: Int32) -> Bool {
        largest(of: pid)?.onScreen ?? false
    }
}

extension Mirror: SCStreamOutput, SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let picture = Picture(sample) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.got(picture) } }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let byPerson = (error as? SCStreamError)?.code == .userStopped
        let which = ObjectIdentifier(stream)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let now = self.stream, ObjectIdentifier(now) == which else { return }
                self.stream = nil
                self.window = 0
                if byPerson { self.stopped?() }
            }
        }
    }
}

/// What `work` gives, or nil once the time is up, whether it ever ends or not.
func withDeadline<T>(_ time: Duration, _ work: @escaping @MainActor () async -> T?) async -> T? {
    let answer: Answer<T> = await withCheckedContinuation { continuation in
        var answered = false
        let answer = { (value: T?) in
            guard !answered else { return }
            answered = true
            continuation.resume(returning: Answer(value: value))
        }
        Task { answer(await work()) }
        Task {
            try? await Task.sleep(for: time)
            answer(nil)
        }
    }
    return answer.value
}

/// Made and used on the main thread alone.
private struct Answer<T>: @unchecked Sendable {
    let value: T?
}
