import Foundation

/// A simulator, an emulator, a phone, or a page in Chromium.
nonisolated struct Device: Equatable, Sendable {
    let id: String
    var name: String

    /// Whether a command that says `word` means this one.
    func answers(to word: String) -> Bool {
        id.caseInsensitiveCompare(word) == .orderedSame || name.caseInsensitiveCompare(word) == .orderedSame
    }
}

/// How a tool that drives devices lets Peek see them, and reach them. Another
/// tool is another one of these: Peek knows nothing else of it.
protocol DeviceTool: AnyObject {
    /// Told again and again of every device the tool has open.
    var told: (([Device], [Uses.Use]) -> Void)? { get set }
    func start()
    /// Nil while the tool does not have that device open: looking at one
    /// never starts anything. `afresh` when the last one led nowhere.
    func link(to id: String, afresh: Bool) async -> DeviceLink?
}

/// The way to a device: its screen as a stream of JPEGs, and a socket that
/// takes touches and keys.
nonisolated struct DeviceLink: Equatable, Sendable {
    enum Kind: Sendable { case ios, android, chromium }

    let kind: Kind
    let screen: URLRequest
    let touch: URLRequest
    /// Which of its screens, for one that folds.
    var panel: Int?
    /// How the picture is turned to stand upright.
    var turn = Turn.none
}

/// Quarters of a turn, clockwise, from how a screen draws to how it is read.
nonisolated enum Turn: Int, Sendable {
    case none, right, half, left

    var isSideways: Bool { self == .right || self == .left }

    /// Where on the screen a point of the upright picture is; both from 0 to
    /// 1, y down.
    func onScreen(_ p: CGPoint) -> CGPoint {
        switch self {
        case .none: p
        case .right: CGPoint(x: p.y, y: 1 - p.x)
        case .half: CGPoint(x: 1 - p.x, y: 1 - p.y)
        case .left: CGPoint(x: 1 - p.y, y: p.x)
        }
    }

    /// The edge of the screen that is the upright picture's lower one.
    var lowerEdge: String { ["bottom", "right", "top", "left"][rawValue] }
}

/// Which of the devices a tool has open are worth a picture: those it uses,
/// and those the person asked for.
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
