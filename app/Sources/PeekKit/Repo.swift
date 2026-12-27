import AppKit

/// The project a folder belongs to. One checked out several times is one
/// project, and `copy` says which.
nonisolated struct Repo: Codable, Sendable, Equatable {
    var name: String
    var copy: String?

    static func of(_ folder: String) -> Repo? {
        var at = URL(filePath: folder)
        while at.path != "/" {
            let git = at.appending(path: ".git")
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: git.path, isDirectory: &isFolder) {
                let here = at.lastPathComponent
                guard !isFolder.boolValue, let text = try? String(contentsOf: git, encoding: .utf8),
                    let main = text.firstMatch(of: /gitdir: (.+)\/\.git\/worktrees\//)
                else { return Repo(name: here) }
                return Repo(name: URL(filePath: String(main.1)).lastPathComponent, copy: here)
            }
            at.deleteLastPathComponent()
        }
        return nil
    }
}

/// A line of a test's code.
nonisolated struct Line: Sendable, Equatable {
    let file: URL
    let number: Int
    let text: String

    init?(_ about: Record.About) {
        guard let at = about.at, let colon = at.lastIndex(of: ":"), let number = Int(at[at.index(after: colon)...]), let place = about.place else { return nil }
        let name = String(at[..<colon]), folder = URL(filePath: place)
        // As the test names it: from its folder, or only what it is called.
        let given = (about.args ?? []).filter { URL(filePath: $0).lastPathComponent == URL(filePath: name).lastPathComponent }
        let found = ([name] + given).map { $0.hasPrefix("/") ? URL(filePath: $0) : folder.appending(path: $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let file = found, let all = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let lines = all.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.indices.contains(number - 1) else { return nil }
        (self.file, self.number, text) = (file, number, lines[number - 1].trimmingCharacters(in: .whitespaces))
    }

    /// In the editor there is, at that line.
    @MainActor func open() {
        let space = NSWorkspace.shared
        for (id, scheme) in [("com.microsoft.VSCode", "vscode"), ("com.todesktop.230313mzl4w4u92", "cursor"), ("dev.zed.Zed", "zed")] {
            guard space.urlForApplication(withBundleIdentifier: id) != nil,
                let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "\(scheme)://file\(path):\(number)")
            else { continue }
            space.open(url)
            return
        }
        let xed = Process()
        xed.executableURL = URL(filePath: "/usr/bin/xed")
        xed.arguments = ["--line", "\(number)", file.path]
        if space.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") == nil || (try? xed.run()) == nil { space.open(file) }
    }
}

/// Why a test failed, in as few words as that takes.
nonisolated enum Reason {
    /// One line, and without what was on the screen.
    static func plain(_ why: String) -> String {
        var line = why
        for list in ["; on screen:", ": [\""] { if let at = line.range(of: list) { line = String(line[..<at.lowerBound]) } }
        return line.trimmingCharacters(in: .whitespaces)
    }

    static func short(_ why: String) -> String {
        // What was on the screen is there to be seen.
        let line = plain(why).replacing(/^(?:\w*Error|error): (?=\S)/, with: "")
        func say(_ key: String, _ words: Substring...) -> String { String(format: text(key), arguments: words.map { String($0) }) }
        if let m = line.firstMatch(of: /^`?(.+?)`?(?: showing| \(true\))? never happened/) { return say("why-never", m.1) }
        if let m = line.firstMatch(of: /^no pressable view matches `(.+)`/) { return say("why-none", m.1) }
        if let m = line.firstMatch(of: /^`(.+?)` matches (\d+) pressable views/) { return say("why-many", m.1, m.2) }
        if let m = line.firstMatch(of: /^expected (.+) to be (.+)$/) { return say("why-other", m.2, m.1) }
        return line
    }
}
