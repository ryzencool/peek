import AppKit

/// What agents do in ego lite: each task space an agent has is a page here.
/// The person's own spaces are never told of, and nothing of these is
/// recorded: they are signed in as the person is.
final class Ego: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?

    private let bundle: String
    private let tool: URL?
    private let folder: URL
    private var line: EgoLine?
    private var script: Process?
    private var began = Date.distantPast
    /// The ego lite it was tried with, how often in vain, and when again.
    private var tried: (pid: Int32, times: Int, next: Date)?
    private var spaces: [EgoLine.Space] = []
    private var used: [Int: Date] = [:]
    private var screens: [Int: Weak] = [:]
    private var waiting: [Int: (String?) -> Void] = [:]
    private var sent = 0
    private var loop: Task<Void, Never>?

    private struct Weak { weak var screen: EgoScreen? }

    /// `tool` stands in for `ego-browser` in Peek's own tests.
    init(bundle: String = "com.citrolabs.ego.lite", tool: URL? = nil, folder: URL = Wire().folder) {
        self.bundle = bundle
        self.tool = tool
        self.folder = folder
    }

    func start() {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.look()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first }

    private func look() {
        reach()
        told?(
            spaces.map { Device(id: Self.id($0.id), name: $0.name, kind: .space, isYours: $0.isYours) },
            // One that waits for the person is not left alone.
            spaces.map { .init(id: Self.id($0.id), last: used[$0.id] ?? .distantPast, busy: $0.isYours) })
    }

    nonisolated static func id(_ space: Int) -> String { "ego-\(space)" }

    // MARK: The way in

    /// A script of Peek's in ego lite, where that runs: it is never started
    /// for this.
    private func reach() {
        guard script == nil else { return }
        guard let (pid, tool) = tool.map({ (getpid(), $0) }) ?? app.flatMap({ app in
            app.bundleURL.map { (app.processIdentifier, $0.appending(path: "Contents/Frameworks/ego Framework.framework/Versions/Current/Helpers/ego-browser")) }
        }) else { return tried = nil }
        if tried?.pid != pid { tried = (pid, 0, .distantPast) }
        // An old one can't be asked this way.
        guard let tried, tried.times < 6, tried.next <= .now, FileManager.default.isExecutableFile(atPath: tool.path) else { return }
        let path = folder.appending(path: "ego.sock").path, file = folder.appending(path: "ego.mjs")
        line = line ?? EgoLine(path) { [weak self] in self?.hear($0) }
        guard line != nil, let name = Self.quoted(path),
            (try? Data(Self.bridge.replacing("PATH", with: name).utf8).write(to: file, options: .atomic)) != nil,
            // Each time another name, or it may be the last one's module.
            let module = Self.quoted("\(file.absoluteString)?\(Int(Date.now.timeIntervalSince1970 * 1000))")
        else { return }
        let new = Process()
        new.executableURL = tool
        // No more than this line: ego lite reads the text of a script it is
        // given, in the background, and with that of the bridge it crashed
        // (0.6.5.39), whether any of it ran or not.
        new.arguments = ["nodejs", "-e", "await import(\(module))"]
        new.currentDirectoryURL = folder
        new.standardInput = FileHandle.nullDevice
        new.standardOutput = FileHandle.nullDevice
        new.standardError = FileHandle.nullDevice
        new.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.over(ended) } }
        }
        self.tried = (pid, tried.times + 1, .now + 2 * pow(2, Double(tried.times)))
        guard (try? new.run()) != nil else { return }
        script = new
        began = .now
    }

    private nonisolated static func quoted(_ text: String) -> String? {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self).replacing("\\/", with: "/") }
    }

    private func over(_ ended: Process) {
        guard ended === script else { return }
        script = nil
        // One that is cut short again and again is not brought back for ever.
        if began.timeIntervalSinceNow < -60 { tried?.times = 0 }
        lost()
    }

    private func lost() {
        spaces = []
        used = [:]
        waiting = [:]
        for screen in screens.values { screen.screen?.lost() }
        look()
    }

    /// Passes on what is asked and answered, and ends with the line to Peek:
    /// ego lite runs a script on even once the command that brought it is
    /// killed.
    nonisolated static let bridge = """
        const { connect } = await import('node:net')
        const line = connect(PATH)
        await new Promise((yes, no) => line.once('connect', yes).once('error', no))
        let over = false, rest = '', last
        const casts = new Map()
        line.on('error', () => {}).on('close', () => { over = true })
        const say = m => over || line.write(JSON.stringify(m) + '\\n')
        ego.onSendCDPMessageError = () => {}
        ego.onCDPMessage = m => over || line.write(m + '\\n')
        const send = (space, m) => { try { ego.sendCDPMessage(space, JSON.stringify(m)) } catch {} }
        line.setEncoding('utf8').on('data', d => {
          const all = (rest + d).split('\\n')
          rest = all.pop()
          for (const one of all) {
            const { space, cdp } = JSON.parse(one)
            if (!cdp) { ego.listTabs(space).then(t => say({ space, tabs: t.tabs ?? null }), () => {}); continue }
            if (cdp.method === 'Page.startScreencast') casts.set(cdp.sessionId, space)
            if (cdp.method === 'Target.detachFromTarget') casts.delete(cdp.params.sessionId)
            send(space, cdp)
          }
        })
        const wait = ms => new Promise(done => setTimeout(done, ms))
        while (!over) {
          const { taskSpaces = [] } = await ego.listTaskSpaces()
          const spaces = taskSpaces.filter(s => s.ownership === 'agent' || s.ownership === 'agentDelegatedToUser')
            .map(({ id, name, ownership, recentTabTitles }) => ({ id, name, ownership, recentTabTitles }))
          const now = JSON.stringify(spaces)
          if (now !== last) say({ spaces })
          last = now
          await wait(500)
        }
        for (const [sessionId, space] of casts) {
          send(space, { id: 1, method: 'Page.stopScreencast', sessionId })
          send(space, { id: 2, method: 'Target.detachFromTarget', params: { sessionId } })
        }
        await wait(200)
        ego.onCDPMessage = null
        """

    // MARK: What is said there

    private func hear(_ word: EgoLine.Word) {
        switch word {
        case .spaces(let now):
            let before = Dictionary(uniqueKeysWithValues: spaces.map { ($0.id, $0) })
            // Those there were before Peek came may be long left.
            let known = isKnown
            isKnown = true
            for space in now where known ? before[space.id] != space : false { used[space.id] = .now }
            spaces = now
            used = used.filter { id, _ in now.contains { $0.id == id } }
            for space in now { screens[space.id]?.screen?.isYours = space.isYours }
            look()
        case .tabs(let space, let target): screens[space]?.screen?.turn(to: target)
        case .answer(let id, let session): waiting.removeValue(forKey: id)?(session)
        case .frame(let session, let frame):
            for (space, one) in screens where one.screen?.session == session {
                // Something moves there.
                used[space] = .now
                one.screen?.got(frame)
            }
        case .left(let session): for one in screens.values where one.screen?.session == session { one.screen?.lost() }
        case .over:
            isKnown = false
            lost()
        }
    }

    private var isKnown = false

    func screen(of id: String) -> DeviceScreen {
        let space = Int(id.dropFirst("ego-".count)) ?? -1
        let screen = EgoScreen(id: id, space: space, ego: self)
        screen.isYours = spaces.first { $0.id == space }?.isYours ?? false
        screens = screens.filter { $0.value.screen != nil }
        screens[space] = Weak(screen: screen)
        return screen
    }

    /// Where the person goes on by themselves.
    func open(_ id: String) {
        if let app { Front.give(app.processIdentifier) }
    }

    func askForTabs(of space: Int) { line?.say(["space": space]) }

    func send(_ space: Int, _ method: String, _ parameters: [String: Any], session: String? = nil, _ answer: ((String?) -> Void)? = nil) {
        sent += 1
        // The script's own last words are 1 and 2.
        let id = sent + 100
        var m: [String: Any] = ["id": id, "method": method, "params": parameters]
        if let session { m["sessionId"] = session }
        if let answer { waiting[id] = answer }
        line?.say(["space": space, "cdp": m])
    }
}

/// The page an agent has open in its space.
final class EgoScreen: PageTools {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?

    private let space: Int
    private weak var ego: Ego?
    private(set) var session: String?
    private(set) var size = CGSize(width: 1280, height: 720)
    private var target: String?
    private var asked: Date?
    private var isTaken = false
    private var loop: Task<Void, Never>?
    /// In the person's control nothing may be asked of the page. Its picture
    /// stays as it was, and is asked for anew after that.
    var isYours = false {
        didSet {
            guard isYours != oldValue else { return }
            if isYours { before = session } else { detach(before) }
            lost()
        }
    }
    /// What it was filmed by before that: only now can that be ended.
    private var before: String?

    init(id: String, space: Int, ego: Ego) {
        self.id = id
        self.space = space
        self.ego = ego
    }

    func start(width: Double, rate: Int32) {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let ego = self.ego else { return }
                if !self.isYours { ego.askForTabs(of: self.space) }
                try? await Task.sleep(for: .seconds(self.session == nil ? 0.2 : 0.5))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        leave()
    }

    func lost() {
        session = nil
        target = nil
        asked = nil
    }

    private func leave() {
        if session != nil { send("Page.stopScreencast", [:]) }
        detach(session)
        lost()
    }

    private func detach(_ session: String?) {
        if let session { ego?.send(space, "Target.detachFromTarget", ["sessionId": session]) }
    }

    /// The tab the space shows.
    func turn(to now: String?) {
        guard loop != nil, !isYours, let now, now != target || session == nil else { return }
        // What was asked may never be answered.
        if now == target, let asked, asked.timeIntervalSinceNow > -2 { return }
        leave()
        target = now
        asked = .now
        ego?.send(space, "Target.attachToTarget", ["targetId": now, "flatten": true]) { [weak self] session in
            guard let self, let session else { return }
            guard self.loop != nil, !self.isYours, self.target == now, self.session == nil else { return self.detach(session) }
            self.session = session
            self.cast()
        }
    }

    /// It is the person's own browser that works for this: small, and not
    /// every frame, until they look closer.
    private func cast() {
        send("Page.startScreencast", [
            "format": "jpeg", "quality": isTaken ? 85 : 70, "maxWidth": isTaken ? 1920 : 1000, "maxHeight": isTaken ? 1920 : 1000,
            "everyNthFrame": isTaken ? 1 : 2,
        ])
    }

    func got(_ frame: PageFrame) {
        // The next comes once this one is taken.
        send("Page.screencastFrameAck", ["sessionId": frame.session])
        if let size = frame.size { self.size = size }
        if let picture = frame.picture, loop != nil { show?(picture) }
    }

    func send(_ method: String, _ parameters: [String: Any]) {
        guard let session, !isYours else { return }
        ego?.send(space, method, parameters, session: session)
    }

    func take() { look(closer: true) }
    func letGo() { look(closer: false) }

    private func look(closer: Bool) {
        guard isTaken != closer else { return }
        isTaken = closer
        guard session != nil else { return }
        send("Page.stopScreencast", [:])
        cast()
    }
}

/// The line to the script in ego lite: a JSON message a line. It is read, and
/// its pictures made, beside the main thread.
nonisolated final class EgoLine: @unchecked Sendable {
    struct Space: Equatable, Sendable {
        let id: Int
        let name: String
        /// The person has it in hand: they took it, or the agent asks them to.
        let isYours: Bool
        let titles: [String]
    }

    enum Word: Sendable {
        case spaces([Space])
        /// The tab that shows in that space.
        case tabs(Int, String?)
        case answer(Int, session: String?)
        case frame(String, PageFrame)
        case left(String)
        /// The script is gone.
        case over
    }

    private let listener: Int32
    private let path: String
    private let queue = DispatchQueue(label: "peek.ego", qos: .userInitiated)
    private let hear: @MainActor (Word) -> Void
    private var accepts: DispatchSourceRead?
    private var reads: DispatchSourceRead?
    private var peer: Int32 = -1
    private var rest = Data()
    private var decoders: [String: Decoder] = [:]

    init?(_ path: String, _ hear: @escaping @MainActor (Word) -> Void) {
        self.path = path
        self.hear = hear
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        unlink(path)
        guard Wire.with(address: path, { bind(listener, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(listener, 2) == 0 else {
            close(listener)
            return nil
        }
        let accepts = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        accepts.setEventHandler { [weak self] in self?.accept() }
        accepts.setCancelHandler { [listener] in close(listener) }
        accepts.resume()
        self.accepts = accepts
    }

    deinit {
        accepts?.cancel()
        reads?.cancel()
        unlink(path)
    }

    private func accept() {
        let new = Darwin.accept(listener, nil, nil)
        guard new >= 0 else { return }
        var on: Int32 = 1
        setsockopt(new, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(new, F_SETFD, FD_CLOEXEC)
        // The newest script is the one.
        reads?.cancel()
        rest = Data()
        decoders = [:]
        peer = new
        let reads = DispatchSource.makeReadSource(fileDescriptor: new, queue: queue)
        reads.setEventHandler { [weak self] in self?.read(new) }
        reads.setCancelHandler { close(new) }
        reads.resume()
        self.reads = reads
    }

    private func read(_ from: Int32) {
        guard from == peer else { return }
        var buffer = [UInt8](repeating: 0, count: 1 << 18)
        let size = recv(from, &buffer, buffer.count, MSG_DONTWAIT)
        guard size > 0 else {
            if size < 0, errno == EAGAIN || errno == EINTR { return }
            reads?.cancel()
            reads = nil
            peer = -1
            return tell(.over)
        }
        let seen = rest.count
        rest.append(contentsOf: buffer[..<size])
        var from = rest.startIndex, look = rest.startIndex + seen
        while let end = rest[look...].firstIndex(of: 10) {
            take(rest[from..<end])
            from = end + 1
            look = from
        }
        rest = Data(rest[from...])
    }

    private func take(_ line: Data) {
        guard let word = Self.word(line, { session in
            if decoders[session] == nil { decoders[session] = Decoder() }
            return decoders[session]!
        }) else { return }
        if case .left(let session) = word { decoders[session] = nil }
        tell(word)
    }

    private func tell(_ word: Word) {
        DispatchQueue.main.async { [hear] in MainActor.assumeIsolated { hear(word) } }
    }

    static func word(_ line: Data, _ decoder: (String) -> Decoder) -> Word? {
        guard let m = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return nil }
        if let all = m["spaces"] as? [[String: Any]] {
            return .spaces(all.compactMap {
                guard let id = $0["id"] as? Int, let owner = $0["ownership"] as? String, owner != "user" else { return nil }
                let name = $0["name"] as? String ?? ""
                return Space(id: id, name: name.isEmpty ? "ego" : name, isYours: owner != "agent", titles: $0["recentTabTitles"] as? [String] ?? [])
            })
        }
        if let space = m["space"] as? Int {
            let tabs = m["tabs"] as? [[String: Any]] ?? []
            return .tabs(space, (tabs.first { $0["active"] as? Bool == true } ?? tabs.first)?["targetId"] as? String)
        }
        if let id = m["id"] as? Int { return .answer(id, session: (m["result"] as? [String: Any])?["sessionId"] as? String) }
        switch m["method"] as? String {
        case "Page.screencastFrame":
            guard let session = m["sessionId"] as? String, let frame = PageFrame(m, decoder(session)) else { return nil }
            return .frame(session, frame)
        case "Target.detachedFromTarget":
            return ((m["params"] as? [String: Any])?["sessionId"] as? String).map { .left($0) }
        default: return nil
        }
    }

    func say(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        queue.async { [self, data] in
            guard peer >= 0 else { return }
            // A script that takes no more of it is stuck, and let go.
            if data.withUnsafeBytes({ Darwin.send(peer, $0.baseAddress!, data.count, MSG_DONTWAIT) }) != data.count { shutdown(peer, SHUT_RDWR) }
        }
    }
}
