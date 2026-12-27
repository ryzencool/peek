import AppKit
import ServiceManagement

/// What the person chose; the rest is as they left it.
@Observable
final class Settings {
    @ObservationIgnored private let defaults: UserDefaults
    /// How much is kept is another.
    @ObservationIgnored var changed: () -> Void = {}

    var records: Bool { didSet { defaults.set(records, forKey: "records") } }
    /// 0: for ever.
    var days: Int { didSet { defaults.set(days, forKey: "days"); changed() } }
    var gigabytes: Int { didSet { defaults.set(gigabytes, forKey: "gigabytes"); changed() } }

    static let allDays = [7, 14, 30, 0], allGigabytes = [1, 2, 5, 10]

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        records = defaults.object(forKey: "records") as? Bool ?? true
        days = defaults.object(forKey: "days") as? Int ?? 14
        gigabytes = defaults.object(forKey: "gigabytes") as? Int ?? 2
    }

    var limits: Records.Limits { .init(days: days == 0 ? nil : Double(days), bytes: gigabytes * 1_000_000_000) }

    // MARK: Agents

    /// The `peek` command, which has the skill in it.
    @ObservationIgnored var command = Bundle.main.bundleURL.appending(path: "Contents/Helpers/peek")
    @ObservationIgnored var home = URL.homeDirectory { didSet { shell.home = home } }
    @ObservationIgnored var shell = Shell()
    /// What can't be, and why.
    var trouble: (what: String, why: String)?

    /// `peek` can be typed in a terminal.
    var types: Bool {
        access(keyPath: \.types)
        return shell.there != nil
    }

    func setTypes(_ on: Bool) async {
        do { try await on ? shell.put(command) : shell.remove() } catch {
            trouble = switch error {
            case .elsewhere: (text("type-elsewhere"), "")
            case .said(let why): (text("type-failed"), why)
            }
        }
        withMutation(keyPath: \.types) {}
    }

    /// Agents know how to work with Peek: there is a skill for them.
    var teaches: Bool {
        get {
            access(keyPath: \.teaches)
            return FileManager.default.fileExists(atPath: home.appending(path: ".agents/skills/peek/SKILL.md").path)
        }
        set { withMutation(keyPath: \.teaches) { trouble = skill(newValue ? "--install" : "--remove").map { (text("teach-failed"), $0) } } }
    }

    /// Where it is, it says what this version does.
    func updateSkill() { if teaches { _ = skill("--update") } }

    private func skill(_ what: String) -> String? {
        let its = Process(), said = Pipe()
        (its.executableURL, its.arguments, its.standardError, its.standardOutput) = (command, ["skill", what], said, FileHandle.nullDevice)
        its.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { $1 }
        do { try its.run() } catch { return error.localizedDescription }
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        its.waitUntilExit()
        return its.terminationStatus == 0 ? nil : words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Kept by the system, which has a switch for it too.
    var opensAtLogin: Bool {
        get {
            access(keyPath: \.opensAtLogin)
            return SMAppService.mainApp.status == .enabled
        }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
            }
        }
    }
}
