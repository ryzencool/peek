import AppKit

/// Android's emulators and phones, by way of the `adb` server, where one
/// runs already.
final class Android: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?
    private var names: [String: String] = [:]
    /// The emulators that runs started, by the port in their names.
    private var started = Started()
    private var runs: [String: Int32] = [:]
    private var loop: Task<Void, Never>?

    func start() {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard await self?.look() != nil else { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func look() async {
        let serials = Self.serials(await Adb.ask("host:devices"))
        for serial in serials where names[serial] == nil {
            let name = await Adb.ask("exec:getprop ro.boot.qemu.avd_name; getprop ro.product.model", on: serial)
            names[serial] = name?.split(separator: "\n").first.map { String($0).replacing("_", with: " ") } ?? serial
        }
        names = names.filter { serials.contains($0.key) }
        if !serials.isEmpty {
            for (run, serial) in started.look({ _, start in Self.serial(start.arguments) }) { runs[serial] = run }
        }
        told?(serials.map { Device(id: $0, name: names[$0] ?? $0, kind: .android, run: runs[$0]) }, [])
    }

    func screen(of id: String) -> DeviceScreen { AndroidScreen(id: id) }

    nonisolated static func serials(_ answer: String?) -> [String] {
        (answer ?? "").split(separator: "\n").compactMap {
            let words = $0.split(separator: "\t")
            return words.count == 2 && words[1] == "device" ? String(words[0]) : nil
        }
    }

    /// An emulator's name, from what it was started with.
    nonisolated static func serial(_ arguments: [String]) -> String? {
        guard arguments.first?.contains("qemu-system") == true else { return nil }
        for (word, value) in zip(arguments, arguments.dropFirst()) {
            if word == "-port" { return "emulator-" + value }
            if word == "-ports" { return "emulator-" + (value.split(separator: ",").first ?? "") }
        }
        return "emulator-5554"
    }
}

/// The screen of an Android device: the device films it, as it would to a
/// file, and what is typed and touched here is typed and touched there.
final class AndroidScreen: DeviceScreen {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?

    private var film: Film?
    private var input: Adb?
    private var size = CGSize(width: 1080, height: 2400)
    private var loop: Task<Void, Never>?
    private var moved = 0.0

    init(id: String) { self.id = id }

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
        film?.stop()
        film = nil
        input?.close()
        input = nil
    }

    /// Turned, it is filmed anew; and a film lasts three minutes at most.
    private func follow() async {
        let answer = await Adb.ask("exec:dumpsys window displays | sed -n '/mDisplayId=0/,/cur=/p' | grep -o 'cur=[0-9x]*'", on: id)
        guard loop != nil, let now = Self.size(answer), now != size || film?.isOver != false else { return }
        size = now
        film?.stop()
        film = Film(id, Self.film(now)) { [weak self] picture in
            guard let self, self.loop != nil else { return }
            self.show?(picture)
        }
    }

    nonisolated static func size(_ answer: String?) -> CGSize? {
        let sides = (answer ?? "").split(separator: "\n").first?.dropFirst("cur=".count).split(separator: "x").compactMap { Double($0) }
        guard let sides, sides.count == 2, sides[0] > 0, sides[1] > 0 else { return nil }
        return CGSize(width: sides[0], height: sides[1])
    }

    /// No larger than it is ever shown, in the steps a coder takes.
    nonisolated static func film(_ size: CGSize) -> CGSize {
        let scale = min(1, 1600 / max(size.width, size.height))
        let side = { (v: Double) in (v * scale / 16).rounded() * 16 }
        return CGSize(width: side(size.width), height: side(size.height))
    }

    // MARK: A finger, and keys

    func take() {
        guard input == nil else { return }
        // One shell takes them all: a new one for each would lag behind.
        input = Adb(id, "exec:sh")
    }

    private func type(_ line: String) {
        take()
        input?.write(Data(("input " + line + "\n").utf8))
    }

    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        // Each takes the device a moment; the last one says where it is.
        if move == .move, now - moved < 0.03 { return }
        moved = now
        let x = Int(point.x * (size.width - 1)), y = Int(point.y * (size.height - 1))
        type("motionevent \(move.rawValue.uppercased()) \(x) \(y)")
    }

    func key(_ key: Key, down: Bool) {
        guard down else { return }
        if let code = Self.keys[key.name ?? ""] { return type("keyevent \(code)") }
        guard let text = key.text else { return }
        type("text '" + (text == " " ? "%s" : text.replacing("'", with: "'\\''")) + "'")
    }

    private static let keys = [
        "Enter": 66, "Backspace": 67, "Tab": 61, "Escape": 111, "Delete": 112, "Home": 122, "End": 123, "PageUp": 92,
        "PageDown": 93, "ArrowUp": 19, "ArrowDown": 20, "ArrowLeft": 21, "ArrowRight": 22,
    ]

    func back() { type("keyevent 4") }
}

/// What the device films of itself, as it comes.
private nonisolated final class Film: @unchecked Sendable {
    private let adb: Adb
    private let lock = NSLock()
    private var over = false
    var isOver: Bool { lock.withLock { over } }

    init(_ serial: String, _ size: CGSize, _ show: @escaping @MainActor (Picture) -> Void) {
        adb = Adb(
            serial, "exec:screenrecord --output-format=h264 --size \(Int(size.width))x\(Int(size.height)) --bit-rate 8000000 -")
        let thread = Thread { [self] in
            let decoder = Decoder()
            var units = Units(), parameters: [UInt8: Data] = [:]
            while let data = adb.read(within: 30) {
                for unit in data.isEmpty ? units.rest() : units.add(data) {
                    switch (unit.first ?? 0) & 31 {
                    case 7, 8:
                        parameters[unit.first! & 31] = unit
                        if let a = parameters[7], let b = parameters[8] { decoder.begin(h264: [a, b]) }
                    case 1, 5:
                        guard let picture = decoder.picture(h264: unit) else { continue }
                        DispatchQueue.main.async { MainActor.assumeIsolated { show(picture) } }
                    default: break
                    }
                }
            }
            lock.withLock { over = true }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { adb.close() }
}

/// The parts of an H.264 stream, which begin with 0 0 1.
nonisolated struct Units {
    private var data = Data()
    /// How much of the last one was given before its end was seen.
    private var given = 0

    /// Those that are whole: where one ends shows only as the next begins.
    mutating func add(_ new: Data) -> [Data] {
        var from = max(data.count - 2, 0)
        data.append(new)
        var units: [Data] = [], begun: Int? = data.count - new.count >= 3 ? 3 : nil
        data.withUnsafeBytes { b in
            while from + 2 < b.count {
                guard b[from] == 0, b[from + 1] == 0, b[from + 2] == 1 else {
                    from += 1
                    continue
                }
                if let begun, from > begun {
                    let unit = Self.trimmed(b[begun..<from])
                    if unit.count > given { units.append(unit) }
                    given = 0
                }
                begun = from + 3
                from += 3
            }
        }
        if let begun, begun > 3 { data = Data([0, 0, 1]) + data.dropFirst(begun) }
        return units
    }

    /// Nothing more comes for now: what is there is most likely whole. If
    /// not, all of it comes again with its end.
    mutating func rest() -> [Data] {
        let unit = Self.trimmed(data.dropFirst(3))
        guard unit.count > given else { return [] }
        given = unit.count
        return [unit]
    }

    /// The zeros at the end are the next one's.
    private static func trimmed(_ unit: some BidirectionalCollection<UInt8>) -> Data {
        Data(unit.reversed().drop { $0 == 0 }.reversed())
    }
}

/// A connection to the `adb` server, which speaks for the devices.
nonisolated final class Adb: @unchecked Sendable {
    private let socket: Int32
    private let queue = DispatchQueue(label: "peek.adb", qos: .userInteractive)
    private let lock = NSLock()
    private var isOpen: Bool
    private var written = false

    /// `service` on that device; nothing can be read of one that failed.
    init(_ serial: String?, _ service: String) {
        socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        setsockopt(socket, IPPROTO_TCP, TCP_NODELAY, &on, 4)
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = UInt16(5037).bigEndian
        a.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        isOpen = true
        let socket = socket
        let connected = withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
        if !connected || serial.map({ !say("host:transport:" + $0) }) ?? false || !say(service) { close() }
    }

    deinit { close() }

    func close() {
        lock.withLock {
            guard isOpen else { return }
            isOpen = false
            // Who waits to read is let go before the number is used again.
            shutdown(socket, SHUT_RDWR)
            queue.asyncAfter(deadline: .now() + 0.2) { [socket] in Darwin.close(socket) }
        }
    }

    private func say(_ request: String) -> Bool {
        let count = String(request.utf8.count, radix: 16)
        let text = Array((String(repeating: "0", count: 4 - count.count) + count + request).utf8)
        guard send(socket, text, text.count, 0) == text.count else { return false }
        var answer = [UInt8](repeating: 0, count: 4)
        return recv(socket, &answer, 4, MSG_WAITALL) == 4 && answer == Array("OKAY".utf8)
    }

    func write(_ data: Data) {
        queue.async { [self] in
            guard lock.withLock({ isOpen }) else { return }
            _ = data.withUnsafeBytes { send(socket, $0.baseAddress!, $0.count, 0) }
        }
    }

    /// What has come; empty when nothing did for so many milliseconds, once
    /// after something had. Nil at its end.
    func read(within ms: Int32) -> Data? {
        guard lock.withLock({ isOpen }) else { return nil }
        var one = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        let ready = poll(&one, 1, written ? ms : -1)
        if ready == 0 {
            written = false
            return Data()
        }
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        let count = recv(socket, &buffer, buffer.count, 0)
        guard count > 0 else { return nil }
        written = true
        return Data(buffer[..<count])
    }

    /// All a service has to say. The server's own answers begin with their
    /// length.
    static func ask(_ service: String, on serial: String? = nil) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let adb = Adb(serial, service)
                // A device that hangs must not hold up the others.
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { adb.close() }
                var all = Data()
                while let data = adb.read(within: 3000) {
                    if data.isEmpty { break }
                    all.append(data)
                }
                adb.close()
                if serial == nil { all = all.dropFirst(4) }
                done.resume(returning: all.isEmpty ? nil : String(decoding: all, as: UTF8.self))
            }
        }
    }
}
