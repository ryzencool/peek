import Foundation

/// Tests held where they are: by the button, or while the person has the app
/// in their hands. The `peek` command stops and starts them
/// (`cli/src/hold.rs`); it wants to hear so again and again.
final class Holds {
    private(set) var held: Set<Int32> = []
    /// Those held only as long as the app is in front.
    private var auto: Set<Int32> = []
    private var fronts: Set<Int32> = []
    private(set) var touched: Set<Int32> = []
    /// The processes each held one has stopped.
    private var said: [Int32: Set<Int32>] = [:]

    private let tell: (Int32, String) -> Bool
    private let runners: (Int32) -> [Int32]
    /// Told as one is held, and as it goes on.
    var changed: ((Int32, Bool) -> Void)?
    private var loop: Task<Void, Never>?

    init(runners: @escaping (Int32) -> [Int32], tell: @escaping (Int32, String) -> Bool) {
        self.runners = runners
        self.tell = tell
    }

    func toggle(_ run: Int32) {
        if held.contains(run) { go(run) } else { hold(run) }
    }

    /// An app that comes to the front is the person's: its test waits, and
    /// goes on as it goes back, unless the person said otherwise.
    func front(_ run: Int32, _ isFront: Bool) {
        if isFront, fronts.insert(run).inserted {
            touched.insert(run)
            _ = tell(run, "touched")
            guard !held.contains(run) else { return }
            hold(run)
            auto.insert(run)
        } else if !isFront, fronts.remove(run) != nil, auto.contains(run) {
            go(run)
        }
    }

    /// It is over. Killed, its `peek` let go of nobody.
    func forget(_ run: Int32) {
        if held.remove(run) != nil { for pid in said[run] ?? [] { kill(pid, SIGCONT) } }
        said[run] = nil
        auto.remove(run)
        fronts.remove(run)
    }

    /// A new one has the number of one long gone.
    func begin(_ run: Int32) {
        forget(run)
        touched.remove(run)
    }

    func letGo() {
        for run in held { go(run) }
    }

    private func hold(_ run: Int32) {
        guard say(run) else { return }
        held.insert(run)
        changed?(run, true)
        loop = loop ?? Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.held.isEmpty else { break }
                // Also what it started since.
                for run in self.held { _ = self.say(run) }
            }
            self?.loop = nil
        }
    }

    private func say(_ run: Int32) -> Bool {
        let all = runners(run)
        said[run, default: []].formUnion(all)
        return tell(run, "hold " + all.map(String.init).joined(separator: " "))
    }

    func go(_ run: Int32) {
        _ = tell(run, "go")
        said[run] = nil
        auto.remove(run)
        if held.remove(run) != nil { changed?(run, false) }
    }

    /// The programs that give `apps` their orders: those between `peek` and
    /// each app. What else a run started goes on, as a server its pages come
    /// from does. For a device none lies between: there it is all of them.
    nonisolated static func runners(_ run: Int32, apps: [Int32], parents: [Int32: Int32], name: (Int32) -> String) -> [Int32] {
        let above = { (pid: Int32) -> [Int32]? in
            var chain: [Int32] = [], at = pid
            while let next = parents[at], next > 1, chain.count < 40 {
                if next == run { return chain }
                chain.append(next)
                at = next
            }
            return nil
        }
        let chains = apps.compactMap(above)
        guard chains.allSatisfy(\.isEmpty) else { return Array(Set(chains.joined())).sorted() }
        let others = ["adb", "emulator", "qemu-system", "launchd_sim", "Simulator"]
        return parents.keys.filter { pid in
            pid != run && !apps.contains(pid) && above(pid) != nil && !others.contains { name(pid).hasPrefix($0) }
        }.sorted()
    }
}
