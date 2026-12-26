import Foundation

/// The screen of a device Argent has open, as Argent streams it.
final class ArgentScreen: DeviceScreen {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?

    private let argent: Argent
    private let finger: ArgentTouch
    private var screen: URLRequest?
    private var frames: Frames?
    private var loop: Task<Void, Never>?

    init(id: String, argent: Argent) {
        self.id = id
        self.argent = argent
        finger = ArgentTouch(id: id, argent: argent)
    }

    func start(width: Double, rate: Int32) {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.follow() != nil else { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        frames?.stop()
        frames = nil
        finger.stop()
    }

    /// The way to it may end, and begin again elsewhere.
    private func follow() async {
        guard frames?.isOver != false, let link = await argent.link(to: id), loop != nil else { return }
        frames = Frames(link.screen) { [weak self] picture in
            guard let self, self.loop != nil else { return }
            self.show?(picture)
        }
    }

    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool) { finger.touch(move, point, edge: fromEdge ? "bottom" : nil) }
    func key(_ key: Key, down: Bool) { finger.key(key, down: down) }
    func back() { finger.press("back") }
}

/// A finger on a device, and its keys, by way of Argent: what is sent before
/// the way is known waits for it.
final class ArgentTouch {
    private let id: String
    private let argent: Argent
    private var socket: URLSessionWebSocketTask?
    private var waiting: [[String: Any]] = []
    private var asking: Task<Void, Never>?
    private var sent = 0

    init(id: String, argent: Argent) {
        self.id = id
        self.argent = argent
    }

    func touch(_ move: Move, _ at: CGPoint, edge: String?, panel: Int? = nil) {
        var m: [String: Any] = ["cmd": edge == nil ? "touch" : "edgeTouch", "type": move.rawValue, "x": at.x, "y": at.y]
        if let edge { m["edge"] = edge }
        if let panel { m["screen"] = panel }
        send(m)
    }

    func key(_ key: Key, down: Bool) {
        guard let code = key.usage else { return }
        send(["cmd": "key", "direction": down ? "Down" : "Up", "code": code])
    }

    func press(_ button: String) {
        for direction in ["Down", "Up"] { send(["cmd": "button", "direction": direction, "button": button]) }
    }

    func stop() {
        asking?.cancel()
        asking = nil
        socket?.cancel()
        socket = nil
        waiting = []
    }

    /// Asked for by the person's own hands, so here Argent may have to open
    /// the device first.
    func open() {
        guard socket == nil, asking == nil else { return }
        asking = Task { [weak self] in
            guard let self else { return }
            let link = await self.argent.link(to: self.id, opening: true)
            guard !Task.isCancelled else { return }
            self.asking = nil
            guard let link else { return self.waiting = [] }
            let new = Frames.session.webSocketTask(with: link.touch)
            new.resume()
            self.socket = new
            self.listen(new)
            let waiting = self.waiting
            self.waiting = []
            for message in waiting { self.send(message) }
        }
    }

    private func send(_ message: [String: Any]) {
        guard let socket else {
            waiting.append(message)
            return open()
        }
        sent += 1
        var message = message
        message["id"] = "peek-\(sent)"
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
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
