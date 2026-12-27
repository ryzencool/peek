// Peek from one end to the other, with real tests, real capture and real
// mouse events, in windows nobody sees: scripts/e2e.sh.
import AppKit
import ScreenCaptureKit

@testable import PeekKit

let started = ProcessInfo.processInfo.systemUptime
let arguments = CommandLine.arguments
/// The `peek` command, the toy tests, and where pictures go.
let command = arguments[1], toy = arguments[2], pictures = URL(filePath: arguments[3])
let only = arguments.dropFirst(4).first

setbuf(stdout, nil)
var failures = 0
let traces = ProcessInfo.processInfo.environment["PEEK_TRACE"] != nil

func say(_ line: String) {
    print(String(format: "%5.1f ", ProcessInfo.processInfo.systemUptime - started) + line)
}

func check(_ what: String, _ holds: Bool, _ detail: @autoclosure () -> String = "") {
    if !holds { failures += 1 }
    say((holds ? "✓ " : "✗ ") + what + (holds ? "" : "  " + detail()))
}

func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

@discardableResult
func until(_ what: String, _ seconds: Double = 10, _ holds: () -> Bool) async -> Bool {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    while !holds() {
        if ProcessInfo.processInfo.systemUptime > end {
            check(what, false, "not within \(seconds) s")
            return false
        }
        await wait(0.01)
    }
    check(what, true)
    return true
}

typealias TakeWindow = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
let takeWindow = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: TakeWindow.self)

/// What the window server draws for a panel, also while the screen is locked.
func image(_ panel: NSWindow) -> CGImage? {
    takeWindow(.null, 8, UInt32(panel.windowNumber), 1 << 3 | 1)?.takeRetainedValue()
}

/// The same with the layers of the tested app in it.
func recorded(_ panel: NSWindow) async -> CGImage? {
    guard let content = await Mirror.content(),
        let window = content.windows.first(where: { $0.windowID == CGWindowID(panel.windowNumber) })
    else { return nil }
    let c = SCStreamConfiguration()
    c.width = Int(window.frame.width * 2)
    c.height = Int(window.frame.height * 2)
    c.showsCursor = false
    return await withDeadline(.seconds(1.5)) {
        try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: c)
    }
}

/// That part of the screen as the person sees it.
func screen(_ name: String, _ rect: CGRect) async {
    guard let content = await Mirror.content(), let display = content.displays.first else { return check("screen", false) }
    let c = SCStreamConfiguration()
    c.sourceRect = CGRect(x: rect.minX, y: CGFloat(display.height) - rect.maxY, width: rect.width, height: rect.height)
    c.width = Int(rect.width * 2)
    c.height = Int(rect.height * 2)
    let image = await withDeadline(.seconds(1.5)) {
        try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: c)
    }
    guard let image else { return check("screen", false) }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
        .write(to: pictures.appending(path: name + ".png"))
}

func save(_ image: CGImage, _ name: String) {
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: pictures.appending(path: name + ".png"))
}

func picture(_ name: String, _ panel: NSWindow) async {
    // Several scenarios at once make the system's recorder slow to answer,
    // which would hold up the test.
    let live = ProcessInfo.processInfo.environment["PEEK_LIVE"] != nil
    guard let image = live ? await recorded(panel) ?? image(panel) : image(panel) else { return check("picture of \(name)", false) }
    save(image, name)
}

/// A mouse event on a tile, `at` from its middle or at a corner.
func send(_ kind: NSEvent.EventType, _ panel: NSWindow, _ point: CGPoint, flags: NSEvent.ModifierFlags = [], at time: Double? = nil) {
    let local = panel.convertPoint(fromScreen: point)
    let event = NSEvent.mouseEvent(
        with: kind, location: local, modifierFlags: flags, timestamp: time ?? ProcessInfo.processInfo.systemUptime,
        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    TileView.told = point
    defer { TileView.told = nil }
    panel.sendEvent(event)
}

func click(_ tile: Tile, _ point: CGPoint? = nil) async {
    await click(tile.panel, point ?? tile.rect.rect.middle)
}

func click(_ panel: NSWindow, _ p: CGPoint) async {
    send(.leftMouseDown, panel, p)
    await wait(0.05)
    send(.leftMouseUp, panel, p)
}

/// A round button on a picture.
func click(act: TileModel.Act, of tile: Tile) async {
    guard let i = tile.model.acts.firstIndex(of: act) else { return check("a button for \(act)", false) }
    let r = tile.rect.rect, from = Chrome.inset + Chrome.button / 2 + Double(i) * (Chrome.button + Chrome.between)
    let x = tile.model.grip.horizontal == .leading ? r.maxX - from : r.minX + from
    await click(tile.panel, CGPoint(x: x, y: r.maxY - Chrome.inset - Chrome.button / 2))
}

func parents() -> [Int32: Int32] {
    Dictionary(uniqueKeysWithValues: Set(Processes.all()).map { ($0, Processes.parent($0)) })
}

func isStopped(_ pid: Int32) -> Bool {
    var info = proc_bsdshortinfo()
    let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
    return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size && info.pbsi_status == UInt32(SSTOP)
}

/// The tab of that session, or its button to close it.
func click(tab id: Int, close: Bool = false) async {
    let bar = peek.stage.bar
    guard let index = bar.model.tabs.firstIndex(where: { $0.id == id }) else { return check("a tab", false) }
    let each = bar.rect.width / Double(bar.model.tabs.count)
    await click(bar.panel, CGPoint(x: bar.rect.minX + each * Double(index) + (close ? 14 : each / 2), y: bar.rect.midY))
}

func drag(_ tile: Tile, from: CGPoint? = nil, by: CGVector, steps: Int = 24, pause: Double = 0, flags: NSEvent.ModifierFlags = []) async {
    await drag(tile.panel, from: from ?? tile.rect.rect.middle, by: by, steps: steps, pause: pause, flags: flags)
}

/// As fast as meant, however busy the Mac is.
func drag(_ panel: NSWindow, from a: CGPoint, by: CGVector, steps: Int = 24, pause: Double = 0, flags: NSEvent.ModifierFlags = []) async {
    let began = ProcessInfo.processInfo.systemUptime, time = { (i: Int) in began + Double(i) / 120 }
    send(.leftMouseDown, panel, a, at: began)
    var p = a
    for i in 1...steps {
        p = CGPoint(x: a.x + by.dx * Double(i) / Double(steps), y: a.y + by.dy * Double(i) / Double(steps))
        send(.leftMouseDragged, panel, p, at: time(i))
        await wait(1.0 / 120)
    }
    await wait(pause)
    send(.leftMouseUp, panel, p, flags: flags, at: time(steps + 1) + pause)
}

/// `peek nsh test <name>` in the toy project.
func test(_ name: String, shell: Bool = false) -> Process {
    let line = ["nsh", "test", "\(name).test.tsx", "--target", "macos", "--headless"]
    return start(shell ? ["/bin/sh", "-c", line.joined(separator: " ")] : line)
}

/// `peek` with that command, there.
func start(_ line: [String]) -> Process {
    let p = Process()
    p.executableURL = URL(filePath: command)
    p.arguments = line
    p.currentDirectoryURL = URL(filePath: toy)
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    return p
}

/// The same, and what it says.
func ask(_ line: String...) -> (run: Process, said: () -> String) {
    let p = Process(), file = FileManager.default.temporaryDirectory.appending(path: "peek-said-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: file.path, contents: nil)
    let out = try? FileHandle(forWritingTo: file)
    (p.executableURL, p.arguments, p.currentDirectoryURL) = (URL(filePath: command), line, URL(filePath: toy))
    (p.standardOutput, p.standardError) = (out, out)
    try? p.run()
    return (p, { (try? String(contentsOf: file, encoding: .utf8)) ?? "" })
}

extension CGRect {
    var middle: CGPoint { CGPoint(x: midX, y: midY) }
}

func cpu() -> Double {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
}

let defaults = UserDefaults(suiteName: "peek.e2e.\(getpid())")!
/// Not what others do at the moment on the devices there are.
let tools: [DeviceTool] = switch only {
case "device": [Argent()]
case "pages", "replay", "shots": [Pages()]
case "devices": Peek.allTools
// With PEEK_EGO, the ego lite of that name; or a stand-in for its command.
case "spaces": [ProcessInfo.processInfo.environment["PEEK_EGO"].map { Ego(bundle: $0) } ?? Ego(tool: URL(filePath: toy + "/ego.mjs"))]
default: []
}
let peek = Peek(tools: tools, defaults: defaults)

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                say("the display sleeps: a timer runs the animations")
                peek.stage.ticksAlone = true
            }
            await scenario()
            for session in peek.sessions.all where session.run > 0 { kill(session.run, SIGTERM) }
            peek.wire.stop()
            UserDefaults().removePersistentDomain(forName: "peek.e2e.\(getpid())")
            say(failures == 0 ? "all good" : "\(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }
}

let delegate = Delegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
