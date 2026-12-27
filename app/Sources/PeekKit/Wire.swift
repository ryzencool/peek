import Foundation

/// What the `peek` command and the helper in a tested app say: a JSON
/// message a datagram (`cli/src/wire.rs`, `cli/agent/helper.m`).
nonisolated enum Message: Equatable, Sendable {
    /// `device` is the one it names, or empty for one it does not.
    case run(Int32, title: String, folder: String, device: String? = nil, args: [String]? = nil)
    /// It turned out to drive that device.
    case drives(Int32, device: String)
    /// `at`: the line of the test, `file:line`.
    case end(Int32, code: Int32, why: String?, at: String? = nil)
    case app(run: Int32, pid: Int32, title: String, front: Bool, Scene)
    /// Its windows changed.
    case scene(pid: Int32, Scene)
    /// Its window is about to go; how it looked is in that file.
    case last(pid: Int32, file: String)
    case front(pid: Int32, Bool)
    case ask(Ask)

    init?(_ data: Data) {
        guard let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let number = { (name: String) in (m[name] as? NSNumber)?.int32Value }
        let title = m["title"] as? String ?? ""
        switch m["kind"] as? String {
        case "run":
            guard let run = number("run") else { return nil }
            self = .run(run, title: title, folder: m["folder"] as? String ?? "", device: m["device"] as? String, args: m["args"] as? [String])
        case "drives":
            guard let run = number("run"), let device = m["device"] as? String else { return nil }
            self = .drives(run, device: device)
        case "end":
            guard let run = number("run"), let code = number("code") else { return nil }
            self = .end(run, code: code, why: m["why"] as? String, at: m["at"] as? String)
        case "app":
            guard let pid = number("pid"), let scene = Scene(m["scene"]) else { return nil }
            self = .app(run: number("run") ?? 0, pid: pid, title: title, front: m["front"] as? Bool ?? false, scene)
        case "scene":
            guard let pid = number("pid"), let scene = Scene(m["scene"]) else { return nil }
            self = .scene(pid: pid, scene)
        case "last":
            guard let pid = number("pid"), let file = m["file"] as? String else { return nil }
            self = .last(pid: pid, file: file)
        case "front":
            guard let pid = number("pid") else { return nil }
            self = .front(pid: pid, m["front"] as? Bool ?? false)
        case "ask":
            guard let from = number("from"), let what = (m["what"] as? String).flatMap(Ask.What.init) else { return nil }
            self = .ask(Ask(from: from, what: what, name: m["name"] as? String, folder: m["folder"] as? String ?? "", question: m["question"] as? String))
        default: return nil
        }
    }
}

/// An app's windows, by the layers it draws them with.
nonisolated struct Scene: Equatable, Sendable {
    struct Part: Equatable, Sendable {
        let context: UInt32
        /// In the main window, y up.
        let frame: CGRect
    }

    /// The main window, on the screen.
    let frame: CGRect
    let parts: [Part]

    init?(_ json: Any?) {
        let rect = { (json: Any?) -> CGRect? in
            guard let n = json as? [Double], n.count == 4 else { return nil }
            return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        }
        guard let m = json as? [String: Any], let frame = rect(m["frame"]), let parts = m["parts"] as? [[Any]],
            frame.width > 0, frame.height > 0
        else { return nil }
        self.frame = frame
        self.parts = parts.compactMap { part in
            guard part.count == 2, let context = (part[0] as? NSNumber)?.uint32Value, let frame = rect(part[1]) else { return nil }
            return Part(context: context, frame: frame)
        }
    }
}

nonisolated enum Order: Equatable {
    /// Say again what you are: Peek has just opened.
    case hello
    case front
    /// Back behind; the front goes to that app.
    case back(Int32)
    /// Leave pictures of your window in that folder, as it changes.
    case film(String)

    var text: String {
        switch self {
        case .hello: "hello"
        case .front: "front"
        case .back(let next): "back \(next)"
        case .film(let folder): "film \(folder)"
        }
    }
}

/// Peek's end of the sockets in `~/.peek` (`PEEK_DIR`).
final class Wire {
    let folder: URL
    private var source: DispatchSourceRead?

    init(folder: URL? = nil) {
        self.folder = folder
            ?? ProcessInfo.processInfo.environment["PEEK_DIR"].map { URL(filePath: $0) }
            ?? URL.homeDirectory.appending(path: ".peek")
    }

    private var apps: URL { folder.appending(path: "apps") }

    /// False when another Peek listens.
    func listen(_ hear: @escaping @MainActor (Message) -> Void) -> Bool {
        try? FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let path = folder.appending(path: "peek.sock").path
        let here = Self.open()
        guard Self.with(address: path, { connect(here, $0, $1) }) != 0 else {
            Darwin.close(here)
            return false
        }
        // One left by a Peek that is gone.
        unlink(path)
        guard Self.with(address: path, { bind(here, $0, $1) }) == 0 else {
            Darwin.close(here)
            return false
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: here, queue: .main)
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 16384)
            while case let size = recv(here, &buffer, buffer.count, MSG_DONTWAIT), size > 0 {
                if let message = Message(Data(buffer[..<size])) { MainActor.assumeIsolated { hear(message) } }
            }
        }
        source.setCancelHandler {
            Darwin.close(here)
            unlink(path)
        }
        source.resume()
        self.source = source
        return true
    }

    func stop() {
        source?.cancel()
    }

    /// False when that app has no helper.
    @discardableResult
    func tell(_ pid: Int32, _ order: Order) -> Bool { send(order.text, to: apps.appending(path: "\(pid).sock")) }

    private func socket(of run: Int32) -> URL { folder.appending(path: "runs/\(run).sock") }

    /// Whether that `peek` can hold its test.
    func holds(_ run: Int32) -> Bool { FileManager.default.fileExists(atPath: socket(of: run).path) }

    func tell(run: Int32, _ order: String) -> Bool { send(order, to: socket(of: run)) }

    private func answer(of from: Int32, _ kind: String) -> URL { folder.appending(path: "asks/\(from).\(kind)") }

    /// What a command waits for: longer than a message may be.
    func answer(_ from: Int32, _ words: String) {
        guard FileManager.default.fileExists(atPath: answer(of: from, "sock").path) else { return }
        try? words.write(to: answer(of: from, "txt"), atomically: true, encoding: .utf8)
        _ = send("ready", to: answer(of: from, "sock"))
    }

    /// One that was stopped leaves them.
    func forget(_ from: Int32) { for kind in ["sock", "txt"] { unlink(answer(of: from, kind).path) } }

    private func send(_ text: String, to file: URL) -> Bool {
        let socket = Self.open()
        defer { Darwin.close(socket) }
        let text = Array(text.utf8)
        return Self.with(address: file.path) {
            sendto(socket, text, text.count, MSG_DONTWAIT, $0, $1)
        } == text.count
    }

    /// The apps that run already say what they are.
    func greet() {
        for file in (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? [] {
            guard let pid = Int32(file.deletingPathExtension().lastPathComponent) else { continue }
            if kill(pid, 0) != 0 || file.pathExtension != "sock" || !tell(pid, .hello) { unlink(file.path) }
        }
    }

    private nonisolated static func open() -> Int32 {
        let new = Darwin.socket(AF_UNIX, SOCK_DGRAM, 0)
        _ = fcntl(new, F_SETFD, FD_CLOEXEC)
        return new
    }

    nonisolated static func with<R>(address path: String, _ use: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { room in
            _ = path.withCString { strlcpy(room.baseAddress!, $0, room.count) }
        }
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
