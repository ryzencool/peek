import Foundation

/// What runs on this Mac.
nonisolated enum Processes {
    static func all() -> [Int32] {
        var pids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        return pids.prefix(max(Int(count), 0)).filter { $0 > 0 }
    }

    static func parent(_ pid: Int32) -> Int32 {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? Int32(info.pbsi_ppid) : 0
    }

    static func name(_ pid: Int32) -> String {
        var name = [CChar](repeating: 0, count: 64)
        return proc_name(pid, &name, 64) > 0 ? String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) : ""
    }
}

/// Programs the runs of `peek` started, told of once each: everything a run
/// starts has its number with it.
nonisolated struct Started {
    /// How often each was looked at: one just born is still its parent's
    /// double, and becomes itself a moment later.
    private var seen: [Int32: Int] = [:]

    /// Those that are new, and what `pick` makes of them.
    mutating func look<T>(_ pick: (Int32, Start) -> T?) -> [(run: Int32, T)] {
        var now: [Int32: Int] = [:], found: [(Int32, T)] = []
        for pid in Processes.all() {
            let looks = seen[pid] ?? 0
            now[pid] = looks
            guard looks < 3 else { continue }
            now[pid] = looks + 1
            let start = Start(pid)
            guard let run = start.run, let made = pick(pid, start) else { continue }
            now[pid] = 3
            found.append((run, made))
        }
        seen = now
        return found
    }
}

extension Start {
    nonisolated var run: Int32? {
        environment.first { $0.hasPrefix("PEEK_RUN=") }.flatMap { Int32($0.dropFirst("PEEK_RUN=".count)) }
    }
}
