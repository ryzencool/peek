import AppKit
import ScreenCaptureKit

@testable import PeekKit

/// Films Peek's windows and the tested app's as they move, each frame a
/// picture with its time, wherever the windows are.
final class Film: NSObject, SCStreamOutput {
    /// The configuration does not hold on to it.
    private static let behind = CGColor(red: 0.35, green: 0.47, blue: 0.63, alpha: 1)
    private var stream: SCStream?
    private nonisolated(unsafe) var frames: [(Double, CGImage)] = []
    private nonisolated let context = CIContext()
    private nonisolated let queue = DispatchQueue(label: "film")

    func start(_ pids: [Int32], rate: Int32 = 60) async -> Bool {
        guard let content = await Mirror.content(), let display = content.displays.first else { return false }
        let apps = content.applications.filter { pids.contains($0.processID) || $0.processID == getpid() }
        let c = SCStreamConfiguration()
        c.width = display.width
        c.height = display.height
        c.minimumFrameInterval = CMTime(value: 1, timescale: rate)
        c.showsCursor = false
        c.backgroundColor = Self.behind
        let stream = SCStream(
            filter: SCContentFilter(display: display, including: apps, exceptingWindows: []), configuration: c, delegate: nil)
        try? stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        return await withDeadline(.seconds(2)) {
            try? await stream.startCapture()
            return true
        } ?? false
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let picture = Picture(sample) else { return }
        let image = CIImage(cvPixelBuffer: picture.buffer)
        if let made = context.createCGImage(image, from: image.extent) {
            frames.append((sample.presentationTimeStamp.seconds, made))
        }
    }

    func stop(_ name: String) async {
        try? await stream?.stopCapture()
        let folder = pictures.appending(path: name)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let all = queue.sync { frames }
        for (time, image) in all {
            let file = folder.appending(path: String(format: "%06d.png", Int((time - all[0].0) * 1000)))
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        }
        say("  \(all.count) frames of \(name)")
    }
}
