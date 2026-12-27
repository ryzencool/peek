import AppKit

/// All that was recorded: what is still wrong, and what came before.
@Observable
final class History {
    /// A test, and each time it ran.
    struct Test: Identifiable, Equatable {
        /// The first first.
        let runs: [Record]
        /// It failed, and that is still to be looked into.
        let isOpen: Bool
        var last: Record { runs[runs.count - 1] }
        var id: String { last.about.key }
        var name: String { last.about.name }
        var project: String { last.about.project }
        var failed: Bool { last.about.passed == false }
        var isKept: Bool { runs.contains { $0.about.isKept } }
    }

    struct Project: Identifiable, Equatable {
        let id: String
        /// How many of its tests are open.
        let open: Int
    }

    let records: Records
    private let films: URL
    /// The `peek` command, to run a test again.
    @ObservationIgnored var command = Bundle.main.bundleURL.appending(path: "Contents/Helpers/peek").path

    /// The ones that ran last come first.
    private(set) var tests: [Test] = []
    private(set) var isLoaded = false
    private(set) var bytes = 0
    /// Nil: all of them.
    var project: String? { didSet { if project != oldValue { picked = []; close() } } }
    var search = "" { didSet { picked = [] } }
    /// Cards chosen, by the keys or with ⌘.
    var picked: Set<String> = []
    /// The test looked at.
    private(set) var page: String?
    private(set) var replay: ReplayModel?
    /// Tests that are run again, and the run each is the next try of.
    private(set) var retries: [String: Record] = [:]
    /// What a command that would not run said.
    var trouble: String?
    /// How many cards are in a row.
    @ObservationIgnored var columns = 1
    private var compares = false
    /// What was drawn and written on runs, for as long as the window is open.
    @ObservationIgnored private var drafts: [String: (drawings: [Int: [Drawing]], note: String)] = [:]
    @ObservationIgnored let undo = UndoManager()
    @ObservationIgnored private var loading: Task<Void, Never>?

    init(_ records: Records, films: URL) {
        self.records = records
        self.films = films
    }

    // MARK: Read

    private struct Found: Sendable {
        var all: [Record]
        var bytes = 0
        /// Folders that are no more: what failed there cannot be run again.
        var gone: Set<String> = []
    }

    /// All, each with the project it is of; the last first.
    @concurrent static func all(_ records: Records) async -> [Record] { find(records).all }

    nonisolated private static func find(_ records: Records) -> Found {
        var found = Found(all: records.all()), repos: [String: Repo?] = [:]
        for i in found.all.indices {
            guard let place = found.all[i].about.place else { continue }
            if repos[place] == nil {
                repos[place] = .some(Repo.of(place))
                if !FileManager.default.fileExists(atPath: place) { found.gone.insert(place) }
            }
            if found.all[i].about.repo == nil { found.all[i].about.repo = repos[place] ?? nil }
        }
        // Of a copy that is no more, its name says which project it was.
        let names = Set(found.all.compactMap(\.about.repo?.name))
        for i in found.all.indices where found.all[i].about.repo == nil {
            let copy = found.all[i].about.project
            if let name = names.filter({ copy.hasPrefix($0 + "-") }).max(by: { $0.count < $1.count }) { found.all[i].about.repo = Repo(name: name, copy: copy) }
        }
        return found
    }

    @concurrent private static func read(_ records: Records) async -> Found {
        var found = find(records)
        found.bytes = found.all.reduce(0) { $0 + $1.bytes }
        return found
    }

    /// Something was recorded, or let go.
    func load() {
        loading?.cancel()
        loading = Task {
            let found = await Self.read(records)
            guard !Task.isCancelled else { return }
            take(found)
            bytes = found.bytes
        }
    }

    /// At once: the person waits for it.
    func reload() {
        loading?.cancel()
        take(Self.find(records))
        load()
    }

    private func take(_ found: Found) {
        // The same test in another copy of the project may have passed since.
        var passed: [String: Double] = [:]
        let same = { (about: Record.About) in about.project + "\n" + about.name }
        for one in found.all where one.about.passed == true { passed[same(one.about)] = max(passed[same(one.about)] ?? 0, one.about.start) }
        let now = Dictionary(grouping: found.all, by: \.about.key).values.map { runs in
            let last = runs[0].about
            let isOpen = last.passed == false && last.settled != true && !(last.place.map(found.gone.contains) ?? false)
                && (passed[same(last)] ?? 0) < last.start
            return Test(runs: runs.reversed(), isOpen: isOpen)
        }.sorted { $0.last.about.start > $1.last.about.start }
        isLoaded = true
        if tests != now { tests = now }
        if let project, !tests.contains(where: { $0.project == project }) { self.project = nil }
        picked.formIntersection(tests.map(\.id))
        settle()
    }

    /// The page shows what there is.
    private func settle() {
        guard let page else { return }
        guard let test = tests.first(where: { $0.id == page }) else { return close() }
        if let before = retries[page], test.last.id != before.id {
            retries[page] = nil
            show(test.last, after: before)
        } else if let now = replay?.record, let same = test.runs.first(where: { $0.id == now.id }) {
            if same != now { replay?.record = same }
        } else {
            show(test.last)
        }
        for (id, before) in retries where tests.first(where: { $0.id == id }).map({ $0.last.id != before.id }) ?? true { retries[id] = nil }
    }

    // MARK: The cards

    var projects: [Project] {
        var order: [String] = []
        for test in tests where !order.contains(test.project) { order.append(test.project) }
        return order.map { name in Project(id: name, open: tests.count { $0.project == name && $0.isOpen }) }
    }

    var open: Int { tests.count(where: \.isOpen) }

    private var found: [Test] {
        tests.filter { (project == nil || $0.project == project) && (search.isEmpty || $0.last.about.title.localizedStandardContains(search) || $0.project.localizedStandardContains(search)) }
    }

    /// What is open first, then the others.
    var cards: (open: [Test], others: [Test]) {
        let found = found
        return (found.filter(\.isOpen), found.filter { !$0.isOpen })
    }

    var chosen: [Test] { found.filter { picked.contains($0.id) } }

    /// The arrow keys.
    func move(_ x: Int, _ y: Int) {
        let (open, others) = cards
        let rows = [open, others].flatMap { group in stride(from: 0, to: group.count, by: columns).map { Array(group[$0..<min($0 + columns, group.count)]) } }
        guard !rows.isEmpty else { return }
        guard let row = rows.firstIndex(where: { $0.contains { picked.contains($0.id) } }), let column = rows[row].firstIndex(where: { picked.contains($0.id) })
        else { return picked = [rows[0][0].id] }
        if y != 0 {
            let to = rows[min(max(row + y, 0), rows.count - 1)]
            picked = [to[min(column, to.count - 1)].id]
        } else {
            let all = rows.flatMap(\.self), at = all.firstIndex { $0.id == rows[row][column].id }!
            picked = [all[min(max(at + x, 0), all.count - 1)].id]
        }
    }

    // MARK: The page

    var run: Record? { replay?.record }
    var test: Test? { page.flatMap { page in tests.first { $0.id == page } } }

    func show(_ test: Test) {
        page = test.id
        picked = [test.id]
        show(test.last)
    }

    /// `after`: what it is the next try of.
    func show(_ record: Record, after before: Record? = nil) {
        guard record.id != replay?.record.id else { return }
        leave()
        let new = ReplayModel(
            record, beside: before ?? records.passed(before: record), isRetry: before != nil, films: films, compares: before != nil || compares)
        new.changed = { [weak self] in self?.compares = self?.replay?.compares ?? false }
        new.undo = undo
        if let draft = drafts[record.id] { (new.drawings, new.note) = draft }
        replay = new
        turned()
    }

    /// Back to the cards.
    func close() {
        page = nil
        leave()
        replay = nil
        turned()
    }

    // MARK: Asked by an agent

    /// The recordings an agent waits for the person to look at.
    var reviews: [Review] = []
    /// Another page, or none.
    @ObservationIgnored var turned: () -> Void = {}
    @ObservationIgnored var answered: (Review, String) -> Void = { _, _ in }

    var review: Review? { reviews.last { $0.record == replay?.record.id } }

    /// What was drawn and written, or that all is well.
    func answer() {
        guard let review, let replay else { return }
        let words = replay.hasRemarks ? replay.words(asked: true) : String(format: text("answer-fine"), replay.record.about.name)
        replay.nod()
        for one in reviews where one.record == review.record { answered(one, words) }
    }

    private func leave() {
        guard let replay else { return }
        replay.stop()
        replay.written()
        drafts[replay.record.id] = replay.drawings.isEmpty && replay.note.isEmpty ? nil : (replay.drawings, replay.note)
        undo.removeAllActions(withTarget: replay)
    }

    /// To the test above or below, as the cards have them.
    func turn(_ by: Int) {
        let (open, others) = cards, all = open + others
        guard let at = all.firstIndex(where: { $0.id == page }), all.indices.contains(at + by) else { return }
        show(all[at + by])
    }

    /// The window is gone.
    func end() {
        close()
        drafts = [:]
        undo.removeAllActions()
        let records = records
        Task.detached(priority: .utility) { records.empty() }
    }

    // MARK: Run again

    func canRetry(_ record: Record) -> Bool {
        guard retries[record.about.key] == nil, record.about.args?.isEmpty == false, let place = record.about.place else { return false }
        return FileManager.default.fileExists(atPath: place)
    }

    /// Behind all else, as it was run before. What it needs is found where a
    /// terminal of the person's finds it.
    func retry(_ record: Record) {
        guard canRetry(record), let args = record.about.args, let place = record.about.place else { return }
        let key = record.about.key, its = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let shell = its.hasSuffix("/bash") ? its : "/bin/zsh"
        let process = Process(), said = Pipe()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-lic", "exec \"$0\" \"$@\"", command] + args
        process.currentDirectoryURL = URL(filePath: place)
        process.standardInput = FileHandle.nullDevice
        (process.standardOutput, process.standardError) = (said, said)
        retries[key] = tests.first { $0.id == key }?.last ?? record
        do { try process.run() } catch {
            retries[key] = nil
            return trouble = error.localizedDescription
        }
        Task.detached {
            let all = said.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            // Its record is written by then.
            try? await Task.sleep(for: .seconds(2))
            await self.retried(key, process.terminationStatus, String(decoding: all.suffix(600), as: UTF8.self))
        }
    }

    private func retried(_ key: String, _ code: Int32, _ said: String) {
        guard retries[key] != nil else { return }
        reload()
        guard retries[key] != nil else { return }
        retries[key] = nil
        if code != 0 { trouble = said.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    // MARK: Put in order

    private func undoes(_ back: @escaping @MainActor (History) -> Void) { undo.step(self, back) }

    func keep(_ some: [Record], _ on: Bool) {
        for one in some { records.change(one) { $0.kept = on } }
        undoes { me in me.keep(some, !on) }
        reload()
    }

    /// Nothing more to look into.
    func settle(_ some: [Record], _ on: Bool) {
        for one in some { records.change(one) { $0.settled = on } }
        undoes { me in me.settle(some, !on) }
        reload()
    }

    /// What was drawn last, the run on the page, or all of the cards chosen.
    func removeShown() {
        if replay?.removeLast() == true { return }
        remove(replay.map { [$0.record] } ?? chosen.flatMap(\.runs))
    }

    func remove(_ some: [Record]) {
        guard !some.isEmpty else { return }
        let moved = records.putAway(some)
        undoes { me in me.bringBack(moved, some) }
        reload()
    }

    private func bringBack(_ moved: [(from: URL, to: URL)], _ some: [Record]) {
        records.bringBack(moved)
        undoes { me in me.remove(some) }
        reload()
    }

    /// All but what is kept, for good.
    func clear() {
        for one in records.all() where !one.about.isKept { records.remove(one) }
        records.empty()
        undo.removeAllActions()
        reload()
    }
}

extension UndoManager {
    /// Each thing done is undone by itself.
    func step<Target: AnyObject>(_ target: Target, _ back: @escaping @MainActor (Target) -> Void) {
        let its = groupsByEvent
        groupsByEvent = false
        beginUndoGrouping()
        registerUndo(withTarget: target) { me in MainActor.assumeIsolated { back(me) } }
        endUndoGrouping()
        // What is typed in a field counts on it.
        groupsByEvent = its
    }
}
