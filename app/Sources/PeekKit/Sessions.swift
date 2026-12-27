import Foundation

/// What a session is a picture of.
nonisolated enum Source: Hashable {
    case app(Int32), device(String)

    var device: String? { if case .device(let id) = self { id } else { nil } }
}

/// A run being watched, or an app or a device on its own.
nonisolated struct Session: Identifiable, Equatable {
    enum Phase: Equatable {
        case running, passed
        case failed(String?)
        /// Over, and an agent asks the person to look at it.
        case asks(String?)
    }

    let id: Int
    /// The same test run again takes the place of its last run.
    let key: String
    var title: String
    /// Its `peek` process; 0 for what was started otherwise.
    var run: Int32
    /// The app it tests now, or the device it drives; a test opens one app
    /// after another.
    var source: Source?
    /// The device its command names, before that is seen; empty when it
    /// drives one without saying which.
    var wants: String?
    /// Where its command was given, and what it was, to give it again.
    var folder: String?
    var args: [String]?
    /// What else it has open at once: shown when this one goes.
    var others: [Other] = []

    struct Other: Equatable {
        let source: Source
        let helped: Bool
    }
    var phase = Phase.running
    /// Whether the app has the helper, and comes forward from inside.
    var helped = false
    var front = false
    /// It waits for the person, who has it in hand elsewhere.
    var isYours = false

    var asks: Bool { if case .asks = phase { true } else { false } }
    var pid: Int32? { if case .app(let pid) = source { pid } else { nil } }
    var device: String? { source?.device }
}

/// What is told by the command and the apps, as a list of sessions.
nonisolated struct Sessions {
    private(set) var all: [Session] = []
    /// The one shown: it stays until it goes, or the person chooses another.
    private var chosen: Int?
    private var next = 1
    /// Runs the person closed: what they still tell is let go.
    private var closed: Set<Int32> = []

    subscript(id: Int) -> Session? { all.first { $0.id == id } }

    /// The one whose picture is shown; the others are tabs.
    var main: Session? { all.first { $0.front } ?? chosen.flatMap { self[$0] } }

    private mutating func settle() {
        guard chosen.flatMap({ self[$0] }) == nil else { return }
        let seen = all.filter { $0.source != nil || $0.phase != .running }
        chosen = (seen.first { $0.phase == .running } ?? seen.last)?.id
    }

    /// One whose app has just opened is shown, unless one that runs is.
    private mutating func opened(_ session: Session) {
        if chosen.flatMap({ self[$0] })?.phase != .running { chosen = session.id }
    }

    mutating func choose(_ id: Int) {
        chosen = id
    }

    mutating func close(_ id: Int) {
        guard let session = self[id] else { return }
        if session.run != 0 { closed.insert(session.run) }
        all.removeAll { $0.id == id }
        settle()
    }

    mutating func hear(_ message: Message) {
        defer { settle() }
        switch message {
        case .run(let run, let title, let folder, let device, let args):
            start(key: folder + "\n" + title, title: title, run: run, wants: device, folder: folder, args: args)
        case .drives(let run, let device):
            // The first says it: a test may ask others for one thing or another.
            change({ $0.run == run && $0.source == nil }) { if $0.wants.flatMap(UUID.init) == nil { $0.wants = device } }
        case .end(let run, let code, let why, _):
            closed.remove(run)
            // Stopped, not over.
            if code > 128 { all.removeAll { $0.run == run } }
            change({ $0.run == run }) {
                $0.phase = code == 0 ? .passed : .failed(why)
                $0.others = []
                $0.front = false
            }
        case .app(let run, let pid, let title, let front, _):
            guard !closed.contains(run) else { return }
            if run != 0, !all.contains(where: { $0.run == run }) {
                // Peek opened after the run did.
                start(key: title, title: title, run: run)
            }
            watch(pid: pid, title: title, run: run, helped: true)
            change({ $0.pid == pid }) { $0.front = front }
        case .front(let pid, let front):
            change({ $0.pid == pid }) { $0.front = front }
        case .scene, .last, .ask: break
        }
    }

    /// An app on its own (`run` 0), or the one a run tests now.
    mutating func watch(pid: Int32, title: String, run: Int32 = 0, helped: Bool = false) {
        guard !all.contains(where: { $0.pid == pid || $0.others.contains { $0.source == .app(pid) } }) else { return }
        if run == 0 {
            start(key: "app\n" + title, title: title, run: 0)
            all[all.count - 1].source = .app(pid)
            all[all.count - 1].helped = helped
        } else {
            change({ $0.run == run }) {
                guard $0.source == nil else { return $0.others.append(.init(source: .app(pid), helped: helped)) }
                $0.source = .app(pid)
                $0.helped = helped
                $0.front = false
            }
        }
        if let session = all.first(where: { $0.pid == pid }) { opened(session) }
    }

    /// What it showed is gone: another it has open takes its place.
    private static func leave(_ session: inout Session) {
        let next = session.others.isEmpty ? nil : session.others.removeFirst()
        session.source = next?.source
        session.helped = next?.helped ?? false
        session.front = false
    }

    /// Every device there is, and those that tools use (`used`) or do
    /// something on right now (`busy`). A run has the devices it started or
    /// drives; one that is used otherwise has a session of its own, which
    /// goes when it is not used any more.
    mutating func see(_ devices: [Device], used: Set<String>, busy: Set<String>) {
        defer { settle() }
        let there = Set(devices.map(\.id))
        all.removeAll { $0.run == 0 && !$0.front && $0.device.map { !used.contains($0) || !there.contains($0) } ?? false }
        change({ $0.run != 0 && $0.phase == .running }) { session in
            session.others.removeAll { if case .device(let id) = $0.source { !there.contains(id) } else { false } }
            if let id = session.device, !there.contains(id) { Self.leave(&session) }
        }
        for device in devices {
            let source = Source.device(device.id)
            guard !all.contains(where: { $0.run != 0 && $0.phase == .running && ($0.source == source || $0.others.contains { $0.source == source }) })
            else { continue }
            let own = all.firstIndex { $0.run == 0 && $0.source == source }
            let run = all.firstIndex { $0.run != 0 && $0.phase == .running && drives($0, device, devices, busy) }
            if let run, all[run].source != nil {
                all[run].others.append(.init(source: source, helped: false))
            } else if let run, let own {
                // It is shown already: the run takes it as it is.
                let taken = all[run]
                all[own] = Session(
                    id: all[own].id, key: taken.key, title: taken.title, run: taken.run,
                    source: source, wants: taken.wants, folder: taken.folder, args: taken.args, front: all[own].front)
                all.remove(at: run)
            } else if let run {
                all[run].source = source
                all[run].helped = false
                opened(all[run])
            } else if let own {
                all[own].title = device.name
                all[own].isYours = device.isYours
            } else if used.contains(device.id) {
                start(key: "device\n" + device.id, title: device.name, run: 0)
                all[all.count - 1].source = source
                all[all.count - 1].isYours = device.isYours
                opened(all[all.count - 1])
            }
        }
    }

    private func drives(_ session: Session, _ device: Device, _ devices: [Device], _ busy: Set<String>) -> Bool {
        // What an agent does in the person's browser is no run's.
        guard device.kind != .space else { return false }
        if let run = device.run { return run == session.run }
        guard session.source == nil, let wants = session.wants else { return false }
        switch wants {
        case "":
            // One nobody else's run drives, and the only one: a guess between
            // two would show the wrong one.
            let free = devices.filter { device in
                busy.contains(device.id) && !all.contains { $0.run != 0 && $0.phase == .running && $0.device == device.id }
            }
            return free.count == 1 && free[0].id == device.id
        case "android": return device.kind == .android && devices.count { $0.kind == .android } == 1
        default: return device.answers(to: wants)
        }
    }

    /// Peek itself brings a device to the front, and back.
    mutating func setFront(_ id: Int, _ front: Bool) {
        change({ $0.id == id }) { $0.front = front }
    }

    /// A process ended: a run without a word of how, or an app.
    mutating func ended(_ process: Int32) {
        defer { settle() }
        all.removeAll { $0.run == process && ($0.phase == .running || $0.asks) || $0.run == 0 && $0.pid == process }
        change({ _ in true }) { session in
            session.others.removeAll { $0.source == .app(process) }
            if session.pid == process { Self.leave(&session) }
        }
        closed.remove(process)
    }

    /// An agent, of a run that is over. Nil: it has asked already.
    mutating func ask(_ from: Int32, _ title: String, _ question: String?) -> Int? {
        guard !all.contains(where: { $0.run == from }) else { return nil }
        defer { settle() }
        start(key: "ask\n\(from)", title: title, run: from)
        all[all.count - 1].phase = .asks(question)
        return all[all.count - 1].id
    }

    private mutating func start(key: String, title: String, run: Int32, wants: String? = nil, folder: String? = nil, args: [String]? = nil) {
        // In place of the last run of the same, once that is over.
        if let at = all.firstIndex(where: { $0.key == key && $0.phase != .running }) {
            all[at] = Session(id: all[at].id, key: key, title: title, run: run, wants: wants, folder: folder, args: args)
        } else {
            all.append(Session(id: next, key: key, title: title, run: run, wants: wants, folder: folder, args: args))
            next += 1
        }
    }

    private mutating func change(_ which: (Session) -> Bool, _ change: (inout Session) -> Void) {
        for i in all.indices where which(all[i]) { change(&all[i]) }
    }
}
