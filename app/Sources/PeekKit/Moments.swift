import CoreGraphics

/// The pictures of a run worth a look: those in which something had changed,
/// and stayed for a person to see.
nonisolated enum Moments {
    static func pick(_ frames: [(look: Look, lasted: Double)], top: Int = 0, most: Int = 24) -> [Int] {
        guard !frames.isEmpty else { return [] }
        // A caret that blinks or a wheel that turns changes nothing.
        let near = max(frames[0].look.cells.count / 2000, 1)
        var groups: [(first: Int, lasted: Double)] = []
        for i in frames.indices {
            if let at = groups.last?.first, frames[i].look.distance(from: frames[at].look, top: top, most: near) < near {
                groups[groups.count - 1].lasted += frames[i].lasted
            } else {
                groups.append((i, frames[i].lasted))
            }
        }
        let last = frames.count - 1, end = groups.removeLast()
        // Nothing to see there; how it ended is told all the same.
        groups.removeAll { frames[$0.first].look.isBlank }
        var kept: [Int] = []
        // One that never stands still shows its way all the same.
        for still in [Comparison.still, 0.6, 1, 2] {
            kept = groups.filter { $0.lasted >= still }.map(\.first) + [end.first]
            if kept.count <= most { break }
        }
        // Nor one that is over at once.
        if kept.count < 5 { kept = groups.filter { $0.lasted >= 0.08 }.map(\.first) + [end.first] }
        if kept.count > most { kept = (0..<most).map { kept[$0 * (kept.count - 1) / (most - 1)] } }
        // How it ended is the very last one.
        kept[kept.count - 1] = last
        return kept
    }
}
