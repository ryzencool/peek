import Foundation

/// A run being watched, or an app on its own.
nonisolated struct Session: Identifiable, Equatable {
    enum Phase: Equatable {
        case running, passed
        case failed(String?)
    }

    let id: Int
    /// The same test run again takes the place of its last run.
    let key: String
    var title: String
    /// Its `peek` process; 0 for an app started otherwise.
    var run: Int32
    /// The app it tests now; a test opens one after another.
    var pid: Int32?
    var phase = Phase.running
    /// Whether the app has the helper, and comes forward from inside.
    var helped = false
    var front = false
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
        let seen = all.filter { $0.pid != nil || $0.phase != .running }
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
        case .run(let run, let title, let folder):
            start(key: folder + "\n" + title, title: title, run: run)
        case .end(let run, let code, let why):
            closed.remove(run)
            // Stopped, not over.
            if code > 128 { all.removeAll { $0.run == run } }
            change({ $0.run == run }) {
                $0.phase = code == 0 ? .passed : .failed(why)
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
        case .scene, .last: break
        }
    }

    /// An app on its own (`run` 0), or the one a run tests now.
    mutating func watch(pid: Int32, title: String, run: Int32 = 0, helped: Bool = false) {
        guard !all.contains(where: { $0.pid == pid }) else { return }
        if run == 0 {
            start(key: "app\n" + title, title: title, run: 0)
            all[all.count - 1].pid = pid
            all[all.count - 1].helped = helped
        } else {
            change({ $0.run == run }) {
                $0.pid = pid
                $0.helped = helped
                $0.front = false
            }
        }
        if let session = all.first(where: { $0.pid == pid }) { opened(session) }
    }

    /// A process ended: a run without a word of how, or an app.
    mutating func ended(_ process: Int32) {
        defer { settle() }
        all.removeAll { $0.run == process && $0.phase == .running || $0.run == 0 && $0.pid == process }
        change({ $0.pid == process }) {
            $0.pid = nil
            $0.front = false
        }
        closed.remove(process)
    }

    private mutating func start(key: String, title: String, run: Int32) {
        // In place of the last run of the same, once that is over.
        if let at = all.firstIndex(where: { $0.key == key && $0.phase != .running }) {
            all[at] = Session(id: all[at].id, key: key, title: title, run: run)
        } else {
            all.append(Session(id: next, key: key, title: title, run: run))
            next += 1
        }
    }

    private mutating func change(_ which: (Session) -> Bool, _ change: (inout Session) -> Void) {
        for i in all.indices where which(all[i]) { change(&all[i]) }
    }
}
