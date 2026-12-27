import Foundation

/// The `peek` command where terminals and agents find it. scripts/install.sh
/// puts a link in the person's own folder; the app, in the one that is on
/// every path, for which the system may ask for a password.
nonisolated struct Shell: Sendable {
    var home = URL.homeDirectory
    /// On the path of every shell.
    var common = URL(filePath: "/usr/local/bin")

    private var links: [URL] { [home.appending(path: ".local/bin"), URL(filePath: "/opt/homebrew/bin"), common].map { $0.appending(path: "peek") } }
    /// The first there is, whoever put it there.
    var there: URL? { links.first { FileManager.default.isExecutableFile(atPath: $0.path) } }

    enum Trouble: Error { case elsewhere, said(String) }

    /// Links to the command in this app.
    @concurrent func put(_ command: URL) async throws(Trouble) {
        // Where it is opened from now, it won't be tomorrow.
        guard !command.path.hasPrefix("/Volumes/"), !command.path.contains("/AppTranslocation/") else { throw .elsewhere }
        try run("mkdir -p \(Self.quoted(common.path)) && ln -sfn \(Self.quoted(command.path)) \(Self.quoted(common.appending(path: "peek").path))")
    }

    /// Only links into a Peek: another `peek` is not ours to take.
    @concurrent func remove() async throws(Trouble) {
        let ours = links.filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path))?.hasSuffix("Peek.app/Contents/Helpers/peek") == true }
        if !ours.isEmpty { try run("rm -f " + ours.map { Self.quoted($0.path) }.joined(separator: " ")) }
    }

    /// As the person, else as an administrator, which the system asks for.
    private func run(_ line: String) throws(Trouble) {
        if (try? Self.start("/bin/sh", ["-c", line]))?.code == 0 { return }
        let script = "on run argv\ndo shell script (item 1 of argv) with administrator privileges\nend run"
        guard let asked = try? Self.start("/usr/bin/osascript", ["-e", script, line]) else { throw .said("osascript") }
        // -128: thought better of.
        guard asked.code == 0 || asked.said.contains("-128") else { throw .said(asked.said) }
    }

    private static func start(_ program: String, _ arguments: [String]) throws -> (code: Int32, said: String) {
        let its = Process(), said = Pipe()
        (its.executableURL, its.arguments, its.standardError, its.standardOutput) = (URL(filePath: program), arguments, said, FileHandle.nullDevice)
        try its.run()
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        its.waitUntilExit()
        return (its.terminationStatus, words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func quoted(_ path: String) -> String { "'" + path.replacing("'", with: "'\\''") + "'" }
}
