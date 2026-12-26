import Foundation

/// A simulator, an emulator, a phone, a page in Chromium, or a space an agent
/// has in the person's own browser.
nonisolated struct Device: Equatable, Sendable {
    enum Kind: Sendable {
        case ios, android, page, space

        var isPage: Bool { self == .page || self == .space }
    }

    let id: String
    var name: String
    var kind = Kind.ios
    /// The run that started it, for one that is that run's alone.
    var run: Int32?
    /// It waits for the person, who has it in hand elsewhere.
    var isYours = false

    /// Whether a command that says `word` means this one.
    func answers(to word: String) -> Bool {
        id.caseInsensitiveCompare(word) == .orderedSame || name.caseInsensitiveCompare(word) == .orderedSame
    }
}

/// A way to devices: which there are, and to their screens. Another tool, or
/// another kind of device, is another one of these: Peek knows nothing else
/// of it. Looking never starts a device.
protocol DeviceTool: AnyObject {
    /// Told again and again of every device there is, and when each was used,
    /// as far as the tool knows.
    var told: (([Device], [Uses.Use]) -> Void)? { get set }
    func start()
    /// A run goes on, which may open something any moment.
    var isAwaited: Bool { get set }
    func screen(of id: String) -> DeviceScreen
    /// To where the person has it in hand.
    func open(_ id: String)
}

extension DeviceTool {
    func open(_ id: String) {}
    var isAwaited: Bool {
        get { false }
        set {}
    }
}

/// Which of the devices there are are worth a picture: those a tool uses, and
/// those the person asked for.
nonisolated struct Uses {
    struct Use: Equatable, Sendable {
        let id: String
        let last: Date
        /// Something is being done on it right now.
        let busy: Bool
    }

    /// Left alone that long, a device is not in use: an agent may think for
    /// a while between two touches.
    static let idle = 180.0

    private var kept: Set<String> = []
    /// Closed by the person: not shown again before it was left alone.
    private var closed: Set<String> = []
    /// A run on it ended: what was done until then was the run's.
    private var over: [String: Date] = [:]

    mutating func shown(_ all: [Use], at now: Date) -> [Use] {
        closed.formIntersection(all.map(\.id))
        kept.formIntersection(all.map(\.id))
        return all.filter { use in
            if kept.contains(use.id) { return true }
            guard use.busy || now.timeIntervalSince(use.last) < Self.idle else {
                closed.remove(use.id)
                return false
            }
            if closed.contains(use.id) { return false }
            return over[use.id].map { use.last > $0 } ?? true
        }
    }

    mutating func keep(_ id: String) {
        kept.insert(id)
        closed.remove(id)
    }

    mutating func close(_ id: String) {
        kept.remove(id)
        closed.insert(id)
    }

    mutating func end(_ id: String, at now: Date) {
        // The tool's own last word on it comes a moment later.
        over[id] = now.addingTimeInterval(1)
    }
}
