import AppKit

/// The browsers a run starts without a window (Playwright's, Puppeteer's,
/// `nsh test --target web`), by what they let developer tools see.
final class Pages: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?
    var isAwaited = false
    private var started = Started()
    private var browsers: [(run: Int32, pid: Int32, port: Port)] = []
    private var loop: Task<Void, Never>?

    /// Where a browser listens: said as it started, or left in its folder.
    enum Port: Equatable {
        case number(Int), file(String)

        var now: Int? {
            switch self {
            case .number(let port): port
            case .file(let path): (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n").first.flatMap { Int($0) }
            }
        }
    }

    func start() {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let isAwaited = self?.isAwaited else { return }
                self?.look()
                try? await Task.sleep(for: .seconds(isAwaited ? 0.1 : 0.5))
            }
        }
    }

    private func look() {
        browsers.removeAll { kill($0.pid, 0) != 0 }
        for (run, (pid, port)) in started.look({ pid, start in Self.port(start.arguments).map { (pid, $0) } }) {
            browsers.append((run, pid, port))
        }
        told?(browsers.map { Device(id: "page-\($0.pid)", name: "Chromium", kind: .page, run: $0.run) }, [])
    }

    func screen(of id: String) -> DeviceScreen {
        let port = browsers.first { "page-\($0.pid)" == id }?.port
        return PageScreen(id: id) { port?.now }
    }

    /// Only a browser itself, and only one nobody sees.
    nonisolated static func port(_ arguments: [String]) -> Port? {
        let value = { (name: String) in arguments.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } }
        guard arguments.contains(where: { $0 == "--headless" || $0.hasPrefix("--headless=") }), value("--type") == nil,
            let port = value("--remote-debugging-port").flatMap(Int.init)
        else { return nil }
        if port != 0 { return .number(port) }
        return value("--user-data-dir").map { .file($0 + "/DevToolsActivePort") }
    }
}

/// A page, by what developer tools can do with it.
protocol PageTools: DeviceScreen {
    /// As the page counts.
    var size: CGSize { get }
    func send(_ method: String, _ parameters: [String: Any])
}

extension PageTools {
    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool) {
        let type = switch move {
        case .down: "mousePressed"
        case .move: "mouseMoved"
        case .up: "mouseReleased"
        }
        send("Input.dispatchMouseEvent", [
            "type": type, "x": point.x * size.width, "y": point.y * size.height, "button": "left",
            "buttons": move == .up ? 0 : 1, "clickCount": move == .move ? 0 : 1,
        ])
    }

    func wheel(_ point: CGPoint, _ dx: Double, _ dy: Double) {
        send("Input.dispatchMouseEvent", [
            "type": "mouseWheel", "x": point.x * size.width, "y": point.y * size.height, "deltaX": dx, "deltaY": dy,
        ])
    }

    func key(_ key: Key, down: Bool) {
        guard let name = key.name else { return }
        var p: [String: Any] = ["type": down ? "keyDown" : "keyUp", "key": name]
        if let code = key.windows { p["windowsVirtualKeyCode"] = code }
        if let text = key.text, down { p["text"] = text }
        send("Input.dispatchKeyEvent", p)
    }
}

/// One picture of a page, as developer tools film it.
nonisolated struct PageFrame: @unchecked Sendable {
    let session: Int
    let size: CGSize?
    let picture: Picture?

    init?(_ m: [String: Any], _ decoder: Decoder) {
        guard m["method"] as? String == "Page.screencastFrame", let p = m["params"] as? [String: Any],
            let session = p["sessionId"] as? Int
        else { return nil }
        self.session = session
        let about = p["metadata"] as? [String: Any]
        if let w = about?["deviceWidth"] as? Double, let h = about?["deviceHeight"] as? Double {
            size = CGSize(width: w, height: h)
        } else {
            size = nil
        }
        picture = (p["data"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap(decoder.picture(jpeg:))
    }
}

/// The page a browser opened last, as developer tools see it.
final class PageScreen: PageTools {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?

    private let port: () -> Int?
    private var page: URL?
    private var socket: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private(set) var size = CGSize(width: 1280, height: 720)
    private var sent = 0
    private let decoder = Decoder()

    init(id: String, port: @escaping () -> Int?) {
        self.id = id
        self.port = port
    }

    func start(width: Double, rate: Int32) {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.follow() != nil else { return }
                try? await Task.sleep(for: .seconds(self?.socket == nil ? 0.05 : 0.3))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        leave()
    }

    private func leave() {
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        page = nil
    }

    private func follow() async {
        guard let port = port(), let list = URL(string: "http://127.0.0.1:\(port)/json/list"),
            let (data, _) = try? await Frames.session.data(from: list), loop != nil
        else { return }
        let now = Self.page(data)
        guard now != page || socket == nil else { return }
        leave()
        guard let now else { return }
        page = now
        let new = Frames.session.webSocketTask(with: now)
        // A frame of a large page is more than the usual message.
        new.maximumMessageSize = 64 << 20
        new.resume()
        socket = new
        send("Page.startScreencast", ["format": "jpeg", "quality": 85, "maxWidth": 1920, "maxHeight": 1920])
        Task { [weak self] in
            while let message = try? await new.receive() {
                guard let self, self.socket === new else { return }
                if case .string(let text) = message { await self.got(Data(text.utf8)) }
            }
            if self?.socket === new { self?.socket = nil }
        }
    }

    /// The browser names its newest page first.
    nonisolated static func page(_ list: Data) -> URL? {
        let all = (try? JSONSerialization.jsonObject(with: list)) as? [[String: Any]] ?? []
        let pages = all.filter { $0["type"] as? String == "page" }
        let one = pages.first { $0["url"] as? String != "about:blank" } ?? pages.first
        guard let url = (one?["webSocketDebuggerUrl"] as? String).flatMap(URL.init), ["127.0.0.1", "localhost"].contains(url.host())
        else { return nil }
        return url
    }

    private func got(_ data: Data) async {
        let decoder = decoder
        let frame = await Task.detached(priority: .userInitiated) {
            ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { PageFrame($0, decoder) }
        }.value
        guard let frame else { return }
        // The next comes once this one is taken.
        send("Page.screencastFrameAck", ["sessionId": frame.session])
        if let size = frame.size { self.size = size }
        if let picture = frame.picture, loop != nil { show?(picture) }
    }

    func send(_ method: String, _ parameters: [String: Any]) {
        sent += 1
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": sent, "method": method, "params": parameters]) else { return }
        socket?.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }
}
