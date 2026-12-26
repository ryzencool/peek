import CoreGraphics
import Foundation

/// A picture as coarse as one tells two apart by: noise and the edges of
/// letters go under, a word that changed does not.
nonisolated struct Look: Sendable, Equatable {
    let width, height: Int
    /// Red, green and blue of each cell, the upper left one first.
    let cells: [UInt8]

    static let side = 96

    init(width: Int, height: Int, cells: [UInt8]) {
        self.width = width
        self.height = height
        self.cells = cells
    }

    /// `like`: in as many cells as that one.
    init?(_ image: CGImage?, like: (width: Int, height: Int)? = nil) {
        guard let image else { return nil }
        let long = Double(max(image.width, image.height))
        let width = like?.width ?? max(Int((Double(image.width) / long * Double(Self.side)).rounded()), 1)
        let height = like?.height ?? max(Int((Double(image.height) / long * Double(Self.side)).rounded()), 1)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { room in
            guard let context = CGContext(
                data: room.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.init(width: width, height: height, cells: pixels.indices.filter { $0 % 4 != 3 }.map { pixels[$0] })
    }

    /// Cells that are not alike. `top`: rows left out, where a phone has its
    /// clock.
    func changed(from other: Look, top: Int = 0, most: Int = .max) -> [Int] {
        guard width == other.width, height == other.height else { return Array(0..<width * height) }
        var found: [Int] = []
        cells.withUnsafeBufferPointer { a in
            other.cells.withUnsafeBufferPointer { b in
                for i in top * width..<width * height {
                    let c = i * 3
                    if abs(Int(a[c]) - Int(b[c])) > 20 || abs(Int(a[c + 1]) - Int(b[c + 1])) > 20 || abs(Int(a[c + 2]) - Int(b[c + 2])) > 20 {
                        found.append(i)
                        if found.count >= most { return }
                    }
                }
            }
        }
        return found
    }

    /// Those cells as places on the picture, from 0 to 1, y down: ones that
    /// touch, or nearly do, together.
    func places(_ cells: [Int]) -> [CGRect] {
        var left = Set(cells), places: [CGRect] = []
        while let first = left.first {
            left.remove(first)
            var open = [first], (x0, x1, y0, y1) = (first % width, first % width, first / width, first / width)
            while let cell = open.popLast() {
                let x = cell % width, y = cell / width
                (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y))
                for ny in max(y - 3, 0)...min(y + 3, height - 1) {
                    for nx in max(x - 3, 0)...min(x + 3, width - 1) where left.remove(ny * width + nx) != nil { open.append(ny * width + nx) }
                }
            }
            places.append(CGRect(
                x: Double(x0) / Double(width), y: Double(y0) / Double(height),
                width: Double(x1 - x0 + 1) / Double(width), height: Double(y1 - y0 + 1) / Double(height)))
        }
        return places.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }
}

/// A run beside the last one that passed: which of its frames go with which,
/// and where it no longer looks like it.
nonisolated struct Comparison: Sendable {
    /// For each frame, the one of the other run beside it.
    let beside: [Int]
    /// The frames that run did not have, the first one first.
    let differences: [Int]

    /// A picture that stays that long is one a person sees; what flies by
    /// between is never the same twice.
    static let still = 0.35

    /// `went`: the other run went on from there, this one ended.
    init(_ now: [(look: Look, lasted: Double)], _ then: [Look], top: Int = 0, failed: Bool) {
        guard !now.isEmpty, !then.isEmpty else {
            beside = now.map { _ in 0 }
            differences = []
            return
        }
        // In the order they came, each still picture finds its own.
        var at = 0, met: [(Int, Int)] = [], odd: [Int] = []
        for i in now.indices where now[i].lasted >= Self.still || i == now.count - 1 {
            if let j = (at..<then.count).first(where: { now[i].look.changed(from: then[$0], top: top, most: 1).isEmpty }) {
                met.append((i, j))
                at = j
            } else {
                odd.append(i)
            }
        }
        // What came before the other's first picture was there too, most
        // likely: it takes a moment to find what a run opens.
        if let first = met.first, first.1 == 0 { odd.removeAll { $0 < first.0 } }
        // Between those, by the way.
        var beside = [Int](repeating: 0, count: now.count)
        var last = (0, 0)
        for next in met + [(now.count - 1, met.last?.1 ?? then.count - 1)] {
            for i in last.0...max(next.0, last.0) {
                let part = next.0 == last.0 ? 1 : Double(i - last.0) / Double(next.0 - last.0)
                beside[i] = last.1 + Int((Double(next.1 - last.1) * part).rounded())
            }
            last = next
        }
        // One without its own is beside the one most like it.
        for i in odd {
            let from = met.last { $0.0 < i }?.1 ?? 0, to = met.first { $0.0 > i }?.1 ?? then.count - 1
            // Its own was most likely another than the last one found.
            beside[i] = (min(from + (met.isEmpty ? 0 : 1), to)...max(from, to)).min {
                now[i].look.changed(from: then[$0], top: top).count < now[i].look.changed(from: then[$1], top: top).count
            } ?? from
        }
        // It looks as it should as far as it came, and came no further.
        if odd.isEmpty, failed, let next = (at..<then.count).first(where: { !then[$0].changed(from: then[at], top: top, most: 1).isEmpty }) {
            beside[now.count - 1] = next
            odd = [now.count - 1]
        }
        self.beside = beside
        differences = odd
    }

    /// Two clips, all their pictures looked at.
    @concurrent static func of(_ now: Clip, _ then: Clip, isPhone: Bool, failed: Bool) async -> (Comparison, now: [Look], then: [Look])? {
        guard let first = now.frames.first.flatMap({ Look(Clip.image(now.files[$0.picture], side: 384)) }) else { return nil }
        let size = (first.width, first.height)
        let looks = { (clip: Clip) -> [Look] in
            let empty = Look(width: size.0, height: size.1, cells: [UInt8](repeating: 0, count: size.0 * size.1 * 3))
            let files = clip.frames.map { clip.files[$0.picture] }
            return [Look](unsafeUninitializedCapacity: files.count) { room, count in
                let out = Out(room)
                DispatchQueue.concurrentPerform(iterations: files.count) { i in
                    out.put(Look(Clip.image(files[i], side: 384), like: size) ?? empty, at: i)
                }
                count = files.count
            }
        }
        let a = looks(now), b = looks(then)
        let top = isPhone ? size.1 / 18 : 0
        return (Comparison(Array(zip(a, now.frames.map(\.lasted))), b, top: top, failed: failed), a, b)
    }

    private struct Out: @unchecked Sendable {
        let room: UnsafeMutableBufferPointer<Look>
        init(_ room: UnsafeMutableBufferPointer<Look>) { self.room = room }
        func put(_ look: Look, at i: Int) { (room.baseAddress! + i).initialize(to: look) }
    }
}
