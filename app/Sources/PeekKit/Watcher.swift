import AppKit

/// Finds the apps under test that `peek` did not start: `nsh test` run by
/// itself, and apps Argent drives.
final class Watcher: NSObject {
    private let found: (Int32, String) -> Void
    private var observation: NSKeyValueObservation?
    private var seen: Set<Int32> = []

    init(_ found: @escaping (Int32, String) -> Void) {
        self.found = found
        super.init()
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.look() } }
        }
    }

    private func look() {
        let running = NSWorkspace.shared.runningApplications
        let pids = Set(running.map(\.processIdentifier))
        let new = running.filter { !seen.contains($0.processIdentifier) && $0.processIdentifier > 0 }
        seen = pids
        for app in new {
            let pid = app.processIdentifier
            guard let title = Self.title(of: app) else { continue }
            wait(pid, title, tries: 100)
        }
    }

    /// Once it has a window.
    private func wait(_ pid: Int32, _ title: String, tries: Int) {
        guard tries > 0, kill(pid, 0) == 0 else { return }
        if Mirror.hasWindow(pid) { return found(pid, title) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.wait(pid, title, tries: tries - 1) }
    }

    /// What a tested app is called; nil for one that is not tested, or
    /// that `peek` tells of.
    private static func title(of app: NSRunningApplication) -> String? {
        let started = Start(app.processIdentifier)
        let has = { (name: String, word: String) in
            started.environment.contains { $0.hasPrefix(name + "=") && $0.localizedCaseInsensitiveContains(word) }
        }
        if has("PEEK_RUN", "="), has("DYLD_INSERT_LIBRARIES", "loader.dylib") { return nil }
        let host = app.executableURL?.lastPathComponent == "nsh-macos-host"
        let headless = started.arguments.contains { $0 == "--headless" || $0 == "--background" }
        let argent = has("DYLD_INSERT_LIBRARIES", "argent")
        guard argent || host && headless else { return nil }
        if host, let folder = folder(of: app.processIdentifier) { return folder }
        return app.localizedName ?? ""
    }
}

/// The project a process runs in.
private func folder(of pid: Int32) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    let name = URL(filePath: path).lastPathComponent
    return name.isEmpty || name == "/" ? nil : name
}

/// What a process was started with.
nonisolated struct Start {
    var arguments: [String] = []
    var environment: [String] = []

    init(_ pid: Int32) {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        sysctl(&name, 3, nil, &size, nil, 0)
        var bytes = [UInt8](repeating: 0, count: size)
        let read = sysctl(&name, 3, &bytes, &size, nil, 0) == 0
        self.init(bytes: bytes.prefix(read ? size : 0))
    }

    /// The number of arguments, the program's path, zeros, then the
    /// arguments and the environment, each ended by a zero.
    init(bytes: ArraySlice<UInt8>) {
        guard bytes.count > 4 else { return }
        let count = bytes.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        var rest = bytes.dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        var words: [String] = []
        while let end = rest.firstIndex(of: 0), end > rest.startIndex || words.count < count {
            words.append(String(decoding: rest[..<end], as: UTF8.self))
            rest = rest[(end + 1)...]
        }
        arguments = Array(words.prefix(count))
        environment = Array(words.dropFirst(count))
    }
}
