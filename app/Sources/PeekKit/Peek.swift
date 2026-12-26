import AppKit
import ScreenCaptureKit

/// The app: hears of tests, shows them, and brings them forward and back.
public final class Peek: NSObject, NSApplicationDelegate {
    private static var app: Peek?

    public static func run() {
        let peek = Peek()
        app = peek
        NSApplication.shared.delegate = peek
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.run()
    }

    private(set) var sessions = Sessions()
    let stage: Stage
    let wire: Wire
    private lazy var status = StatusMenu(self)
    private var watcher: Watcher?
    /// The tools whose devices are watched.
    let tools: [DeviceTool]
    private var shortcut: Shortcut?
    /// Ends of processes: a killed test says nothing.
    private var ends: [Int32: DispatchSourceProcess] = [:]
    /// Passed ones, and when they may go.
    private var leaving: [Int: Task<Void, Never>] = [:]
    private var allowed = CGPreflightScreenCaptureAccess()
    private var asking: Task<Void, Never>?

    /// How long a passed test's picture stays.
    static let farewell = Duration.seconds(2.4)

    var isHidden = false { didSet { refresh() } }

    /// Each device is shown by the first that has it.
    static var allTools: [DeviceTool] {
        let argent = Argent()
        return [Simulators(argent: argent), argent, Android(), Pages(), Ego()]
    }

    /// What tests looked like, to watch again.
    let records: Records
    private var recordings: [Int32: Recording] = [:]
    /// The record of the run each picture is of, once that is over.
    private var done: [Int: (run: Int32, record: Record)] = [:]
    let replays = ReplayWindow()
    private let begun = Date.now
    private let defaults: UserDefaults
    var isRecording: Bool {
        get { defaults.object(forKey: "records") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "records") }
    }
    private(set) lazy var holds = Holds(
        runners: { [weak self] in self?.runners($0) ?? [] }, tell: { [wire] in wire.tell(run: $0, $1) })

    init(wire: Wire = Wire(), tools: [DeviceTool] = Peek.allTools, defaults: UserDefaults = .standard) {
        self.wire = wire
        self.tools = tools
        self.defaults = defaults
        records = Records(folder: wire.folder.appending(path: "records"))
        stage = Stage(defaults: defaults)
        super.init()
        holds.changed = { [weak self] run, on in self?.recordings[run]?.hold(on) }
        stage.hold = { [weak self] in self?.hold($0) }
        stage.replay = { [weak self] in self?.replay($0) }
        stage.come = { [weak self] in self?.pressed($0) }
        stage.choose = { [weak self] id in
            self?.sessions.choose(id)
            self?.refresh()
        }
        stage.close = { [weak self] id in
            guard let self else { return }
            if self.sessions[id]?.front == true { self.back(id) }
            self.close(id)
        }
        stage.hovered = { [weak self] id, on in if !on { self?.farewell(id) } }
        stage.menu = { [weak self] in self?.status.menu(for: $0) ?? NSMenu() }
        stage.rested = { [weak self] in self?.stream() }
        hands.left = { [weak self] in
            guard let self, let id = self.hands.session else { return }
            self.back(id)
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        guard start() else { return NSApp.terminate(nil) }
        _ = status
        shortcut = Shortcut { [weak self] in
            guard let self, let id = self.sessions.main?.id else { return }
            self.pressed(id)
        }
        watcher = Watcher { [weak self] pid, title in
            // Found, not asked for: without the permission it is let be.
            guard let self, CGPreflightScreenCaptureAccess(), !self.sessions.all.contains(where: { $0.pid == pid }) else { return }
            self.allowed = true
            self.watch(pid, title)
        }
        allowCursors()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        holds.letGo()
        for session in sessions.all where session.front { wire.tell(session.pid ?? 0, .back(before ?? 0)) }
        wire.stop()
    }

    func start() -> Bool {
        guard wire.listen({ [weak self] in self?.hear($0) }) else { return false }
        wire.greet()
        tidy()
        Task { [weak self] in
            while let self {
                for recording in self.recordings.values { recording.trim() }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        for (i, tool) in tools.enumerated() {
            tool.told = { [weak self] devices, uses in self?.told(i, devices, uses) }
            tool.start()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        return true
    }

    // MARK: What is told

    var heard: ((Message) -> Void)?

    func hear(_ message: Message) {
        heard?(message)
        var device: String?
        if case .end(let run, let code, let why) = message {
            device = sessions.all.first { $0.run == run }?.device
            finish(run, code, why)
        }
        sessions.hear(message)
        switch message {
        case .run(let run, _, _, _):
            holds.begin(run)
            expectEnd(of: run)
        case .app(let run, let pid, _, _, let scene):
            if run != 0 { expectEnd(of: run) }
            expectEnd(of: pid)
            scenes[pid] = scene
        case .scene(let pid, let scene): scenes[pid] = scene
        case .last(let pid, let file):
            keep(pid, file)
            return
        case .front(let pid, let front):
            if front { arrived(pid) } else { left(pid) }
        case .drives: seeDevices()
        case .end:
            if let device { uses.end(device, at: .now) }
        }
        refresh()
    }

    // MARK: Devices

    private var uses = Uses()
    /// What each tool said last.
    private var devices: [Int: (all: [Device], uses: [Uses.Use])] = [:]
    /// Those something was done on both now and when last told: a run's, not
    /// the short touch of an agent.
    private var steady: Set<String> = []
    private var busy: Set<String> = []
    /// The device in the person's hands.
    let hands = DeviceWindow()

    /// Every device that could be shown, once.
    var allDevices: [Device] {
        var all: [Device] = []
        for tool in devices.keys.sorted() {
            for device in devices[tool]!.all {
                if let at = all.firstIndex(where: { $0.id == device.id }) {
                    all[at].run = all[at].run ?? device.run
                } else {
                    all.append(device)
                }
            }
        }
        return all
    }

    private func tool(of id: String) -> Int? { devices.keys.sorted().first { devices[$0]!.all.contains { $0.id == id } } }

    private func told(_ tool: Int, _ all: [Device], _ now: [Uses.Use]) {
        devices[tool] = (all, now)
        let last = busy
        busy = Set(devices.values.flatMap(\.uses).filter(\.busy).map(\.id))
        steady = busy.intersection(last)
        seeDevices()
    }

    private func seeDevices() {
        let before = sessions.all
        let all = allDevices
        // One that is only there was used, as far as is known, never.
        var last: [String: Uses.Use] = [:]
        for device in all { last[device.id] = .init(id: device.id, last: .distantPast, busy: false) }
        for use in devices.values.flatMap(\.uses) { last[use.id] = use }
        sessions.see(all, used: Set(uses.shown(Array(last.values), at: .now).map(\.id)), busy: steady)
        guard sessions.all != before else { return }
        refresh()
        // In hand here it can't be any more.
        for session in sessions.all where session.isYours && session.front { back(session.id) }
    }

    /// A device, chosen from the menu.
    func watch(_ device: Device) {
        uses.keep(device.id)
        seeDevices()
        if let session = sessions.all.first(where: { $0.device == device.id }) { sessions.choose(session.id) }
        refresh()
    }

    private func close(_ id: Int) {
        // One that ended has left its device already.
        if let session = sessions[id], session.phase == .running, let device = session.device { uses.close(device) }
        // Nobody would see that it waits.
        if let run = sessions[id]?.run, holds.held.contains(run) { holds.go(run) }
        sessions.close(id)
        refresh()
    }

    /// Which tool each device is shown by.
    private var shownBy: [String: Int] = [:]

    private func feed(for source: Source) -> Feed? {
        switch source {
        case .app(let pid): return Mirror(pid: pid)
        case .device(let id):
            guard let tool = tool(of: id) else { return nil }
            shownBy[id] = tool
            return tools[tool].screen(of: id)
        }
    }

    /// The tool that shows it has it no more, but another has.
    private func isStale(_ source: Source) -> Bool {
        guard case .device(let id) = source, let tool = tool(of: id) else { return false }
        return shownBy[id] != tool && hands.session.flatMap { sessions[$0]?.device } != id
    }

    /// Any app, chosen from the menu or found by the watcher.
    func watch(_ pid: Int32, _ title: String) {
        sessions.watch(pid: pid, title: title)
        if let session = sessions.all.first(where: { $0.pid == pid }) { sessions.choose(session.id) }
        expectEnd(of: pid)
        refresh()
    }

    /// The windows of the apps with the helper.
    private var scenes: [Int32: Scene] = [:]

    /// The app is about to go: its picture stays as it looked last.
    private func keep(_ pid: Int32, _ file: String) {
        defer { unlink(file) }
        scenes[pid] = nil
        guard let session = sessions.all.first(where: { $0.pid == pid }),
            let source = CGImageSourceCreateWithURL(URL(filePath: file) as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return }
        recordings[session.run]?.keep(image)
        stage[session.id]?.show(.still(image))
    }

    // MARK: Held, and watched again

    /// The programs that give that run's apps their orders.
    private func runners(_ run: Int32) -> [Int32] {
        guard let session = sessions.all.first(where: { $0.run == run }) else { return [] }
        let apps = ([session.source].compactMap(\.self) + session.others.map(\.source)).compactMap { source -> Int32? in
            switch source {
            case .app(let pid): pid
            case .device(let id): id.hasPrefix("page-") ? Int32(id.dropFirst("page-".count)) : nil
            }
        }
        let parents = Dictionary(uniqueKeysWithValues: Set(Processes.all()).map { ($0, Processes.parent($0)) })
        return Holds.runners(run, apps: apps, parents: parents, name: Processes.name)
    }

    func hold(_ id: Int) {
        guard let session = sessions[id], session.run != 0, session.phase == .running else { return }
        holds.toggle(session.run)
        refresh()
    }

    /// Sees to it that each run is recorded, and held while the person has it.
    private func mind() {
        let runs = sessions.all.contains { $0.run != 0 && $0.phase == .running }
        for tool in tools where tool.isAwaited != runs { tool.isAwaited = runs }
        for session in sessions.all where session.run != 0 {
            let tile = stage[session.id]
            guard session.phase == .running else {
                holds.forget(session.run)
                continue
            }
            if session.source != nil, isRecording, recordings[session.run] == nil { recordings[session.run] = Recording(records, session) }
            if let recording = recordings[session.run], let pid = session.pid, session.helped, recording.told.insert(pid).inserted {
                wire.tell(pid, .film(recording.record.folder.path))
            }
            let holdable = session.source != nil && wire.holds(session.run)
            if holdable { holds.front(session.run, session.front || tile?.model.front == true) }
            if let tile, tile.model.holds != holdable { tile.model.holds = holdable }
        }
        for session in sessions.all {
            guard let model = stage[session.id]?.model else { continue }
            let held = holds.held.contains(session.run), touched = holds.touched.contains(session.run)
            let replays = done[session.id]?.run == session.run && session.run != 0
            if model.held != held { model.held = held }
            if model.touched != touched { model.touched = touched }
            if model.replays != replays { model.replays = replays }
        }
    }

    private func finish(_ run: Int32, _ code: Int32, _ why: String?) {
        guard let recording = recordings.removeValue(forKey: run) else { return }
        // Stopped, it says nothing of the test.
        guard code <= 128 else { return recording.drop() }
        let id = sessions.all.first { $0.run == run }?.id
        recording.finish(passed: code == 0, why: why, touched: holds.touched.contains(run)) { [weak self] record in
            guard let self else { return }
            guard !record.pictures().isEmpty else { return self.records.remove(record) }
            if let id, self.sessions[id]?.run == run { self.done[id] = (run, record) }
            self.tidy()
            self.refresh()
        }
    }

    private func tidy() {
        Task.detached(priority: .utility) { [records, clips, begun] in
            records.tidy(begun: begun)
            for file in (try? FileManager.default.contentsOfDirectory(at: clips, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                let made = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if let made, made.timeIntervalSinceNow < -7 * 86400 { try? FileManager.default.removeItem(at: file) }
            }
        }
    }

    /// Videos made of records, for as long as they may be pasted.
    private var clips: URL { wire.folder.appending(path: "clips") }

    func replay(_ id: Int) {
        if let record = done[id]?.record { replay(record) }
    }

    func replay(_ record: Record) {
        replays.open(record, passed: records.passed(before: record), films: clips, on: stage.current?.panel.screen)
    }

    private func expectEnd(of pid: Int32) {
        guard ends[pid] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.ends.removeValue(forKey: pid)?.cancel()
                // Its last word may still be on its way.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self?.scenes[pid] = nil
                    self?.holds.forget(pid)
                    self?.sessions.ended(pid)
                    self?.recordings.removeValue(forKey: pid)?.drop()
                    self?.refresh()
                }
            }
        }
        ends[pid] = source
        source.resume()
    }

    // MARK: What is shown

    func refresh() {
        for id in done.keys where sessions[id] == nil { done[id] = nil }
        let all = sessions.all
        let shown = isHidden ? [] : all.filter { $0.source != nil || stage[$0.id]?.hasPicture == true }
        stage.show(shown.map(\.id), main: shown.contains { $0.id == sessions.main?.id } ? sessions.main?.id : shown.first?.id)
        for session in shown {
            guard let tile = stage[session.id] else { continue }
            let model = tile.model
            if model.title != session.title { model.title = session.title }
            if model.phase != session.phase { model.phase = session.phase }
            let comes = session.phase == .running && canCome(session)
            if model.comes != comes { model.comes = comes }
            if model.isYours != session.isYours { model.isYours = session.isYours }
            if session.front != model.front, flight == nil { tile.setFront(session.front) }
            if let pid = session.pid, let scene = scenes[pid] { tile.show(.scene(scene)) }
            let face: TileModel.Face = allowed || tile.hasPicture || session.helped || session.pid == nil ? .picture : .permission
            if model.face != face { model.face = face }
            if face == .permission { ask() }
        }
        let tabs = shown.filter { stage[$0.id].map { $0.hasPicture || $0.model.face == .permission } ?? false }
            .map { Tab(id: $0.id, title: $0.title, phase: $0.phase) }
        if stage.bar.model.tabs != tabs { stage.bar.model.tabs = tabs }
        if stage.bar.model.selected != stage.current?.id { stage.bar.model.selected = stage.current?.id }
        for tile in stage.tiles where tile.model.tabbed != (tabs.count > 1) { tile.model.tabbed = tabs.count > 1 }
        // Over, or gone, while it was held.
        if let id = hands.session, sessions[id]?.front != true, returning != id { hands.close() }
        for session in all where session.phase == .passed && leaving[session.id] == nil { farewell(session.id) }
        for (id, task) in leaving where sessions[id]?.phase != .passed {
            task.cancel()
            leaving[id] = nil
        }
        mind()
        stage.arrange()
        stream()
        status.update()
    }

    /// Apps without the helper are recorded, and devices' screens read: as
    /// large as it is shown, and only the one that is. How a run left its
    /// device stays.
    private func stream() {
        for session in sessions.all {
            guard let tile = stage[session.id] else { continue }
            let isDevice = session.device != nil
            guard !session.helped, let source = session.source, isDevice ? session.phase == .running : allowed && !session.front,
                !tile.hasPicture || session.front || isDevice && recordings[session.run] != nil || tile === stage.current && !stage.place.isTucked
            else {
                tile.feed?.stop()
                if tile.feed?.source != session.source { tile.feed = nil }
                continue
            }
            if tile.feed?.source != source || isStale(source) {
                // The last picture stays until the new app has one.
                tile.feed?.stop()
                guard let feed = feed(for: source) else { continue }
                feed.show = { [weak self, weak tile] picture in
                    guard let self, let tile else { return }
                    let new = !tile.hasPicture || abs(tile.aspect / picture.aspect - 1) > 0.005
                    tile.show(.picture(picture))
                    if let run = self.sessions[session.id]?.run, let recording = self.recordings[run] {
                        recording.record.about.isPhone = self.allDevices.contains { $0.id == source.device && !$0.kind.isPage }
                        recording.take(picture)
                    }
                    if self.hands.session == session.id {
                        self.hands.show(.picture(picture), at: self.stage.handsFrame(tile))
                    }
                    if new { self.refresh() }
                }
                feed.stopped = { [weak self] in self?.stage.close?(session.id) }
                tile.feed = feed
            }
            let width = tile.hasPicture ? tile.rect.target.width : Layout.size * 1.3
            tile.feed?.start(width: width * 2, rate: 60)
        }
    }

    /// A passed test's picture goes after a while, not while looked at.
    private func farewell(_ id: Int) {
        guard sessions[id]?.phase == .passed else { return }
        leaving[id]?.cancel()
        leaving[id] = Task { [weak self] in
            try? await Task.sleep(for: Self.farewell)
            guard !Task.isCancelled, let self, self.stage[id]?.model.hovered != true else { return }
            self.leaving[id] = nil
            self.sessions.close(id)
            self.refresh()
        }
    }

    // MARK: Permission

    /// Waits for the permission to see other apps' windows.
    private func ask() {
        guard asking == nil else { return }
        asking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if CGPreflightScreenCaptureAccess() {
                    self.allowed = true
                    self.asking = nil
                    self.refresh()
                    return
                }
            }
        }
    }

    private func requestPermission() {
        // The system asks once; after that only its settings can.
        if !CGRequestScreenCaptureAccess(), UserDefaults.standard.bool(forKey: "asked") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        UserDefaults.standard.set(true, forKey: "asked")
    }

    // MARK: To the front, and back

    private var flight: Flight?
    /// The app that had the front before.
    private var before: Int32?
    /// The app brought forward was in front: leaving it sends it back.
    private var active: Int32?

    private func canCome(_ session: Session) -> Bool {
        guard let pid = session.pid else { return session.device != nil }
        return session.helped || NSRunningApplication(processIdentifier: pid)?.activationPolicy != .prohibited
    }

    func pressed(_ id: Int) {
        if isHidden { isHidden = false }
        guard let session = sessions[id], let tile = stage[id] else { return }
        if tile.model.face == .permission { return requestPermission() }
        guard session.phase == .running else {
            // Over: a click puts it away.
            return close(id)
        }
        if session.isYours, let device = session.device, let tool = tool(of: device) { return tools[tool].open(device) }
        if session.front || tile.model.front { back(id) } else { front(id) }
    }

    func front(_ id: Int) {
        guard flight == nil, let session = sessions[id], canCome(session),
            let tile = stage[id], !tile.model.front
        else { return }
        if let other = sessions.all.first(where: { $0.front && $0.id != id }) { back(other.id) }
        guard let pid = session.pid else { return take(id, tile) }
        let now = Front.now
        if let now, now != pid, now != getpid() { before = now }
        let from = tile.rect.rect
        let order = { [weak self] in
            guard let self else { return }
            if session.helped { self.wire.tell(pid, .front) } else { Front.give(pid) }
            // An app that does not answer goes on as it was.
            Task {
                try? await Task.sleep(for: .seconds(1))
                if self.sessions[id]?.front != true, self.sessions[id]?.pid == pid { self.left(pid) }
            }
        }
        guard !stage.reduceMotion, let content = tile.view.picture.canvas.content,
            let window = scenes[pid]?.frame ?? tile.feed?.frame
        else {
            tile.setFront(true)
            stage.arrange()
            return order()
        }
        tile.flying = true
        flight = Flight(content, from: from, to: window, radius: (Chrome.radius, 12)) { [weak self] in
            self?.land(pid)
        }
        tile.setFront(true)
        mind()
        stage.arrange()
        // The window itself comes up under the picture once that all but covers it.
        Task {
            try? await Task.sleep(for: .seconds(Flight.time * 0.8))
            order()
        }
    }

    /// A device's screen comes to the person's hands: in a window of Peek's
    /// own, wherever else the device is shown.
    private func take(_ id: Int, _ tile: Tile) {
        guard let feed = tile.feed as? DeviceScreen, let content = tile.view.picture.canvas.content else { return }
        sessions.setFront(id, true)
        let window = stage.handsFrame(tile)
        let land = { [weak self] in
            guard let self else { return }
            // It may have ended on the way.
            if self.sessions[id]?.front == true {
                let kind = self.allDevices.first { $0.id == feed.source.device }?.kind ?? .ios
                self.hands.open(id, kind, feed, tile.view.picture.canvas.content ?? content, at: self.stage.handsFrame(tile))
            }
            self.finish()
        }
        guard !stage.reduceMotion else {
            tile.setFront(true)
            stage.arrange()
            return land()
        }
        tile.flying = true
        flight = Flight(content, from: tile.rect.rect, to: window, radius: (Chrome.radius, DeviceWindow.radius), landed: land)
        tile.setFront(true)
        mind()
        stage.arrange()
    }

    private var isLanded = false

    /// The picture is over its window; the window may still be on its way.
    private func land(_ pid: Int32) {
        isLanded = true
        if sessions.all.first(where: { $0.pid == pid })?.front != false { finish() }
    }

    private func finish() {
        flight?.end()
        flight = nil
        isLanded = false
        refresh()
    }

    /// The app is in front.
    private func arrived(_ pid: Int32) {
        // It shows; the keyboard is given to it from here.
        if Front.now != pid { Front.give(pid) }
        if Front.now == pid { active = pid }
        if flight != nil, isLanded { finish() }
    }

    /// The app is behind again, or never came.
    private func left(_ pid: Int32) {
        active = nil
        guard let session = sessions.all.first(where: { $0.pid == pid }) else { return }
        guard returning != session.id else { return }
        if flight != nil { finish() }
        stage[session.id]?.setFront(false)
        stage[session.id]?.flying = false
        refresh()
    }

    /// Its picture is on its way back.
    private var returning: Int?

    func back(_ id: Int) {
        guard returning == nil, let session = sessions[id], let source = session.source, let tile = stage[id] else { return }
        flight?.end(fade: 0.08)
        flight = nil
        returning = id
        active = nil
        let done = { [weak self] in
            guard let self else { return }
            self.returning = nil
            self.sessions.setFront(id, false)
            tile.flying = false
            self.refresh()
        }
        // The picture leaves from over the window, which goes under it.
        if !stage.reduceMotion, stage[id] === tile, let content = tile.view.picture.canvas.content,
            let window = session.pid.flatMap({ scenes[$0]?.frame }) ?? tile.feed?.frame ?? (hands.session == nil ? nil : hands.frame)
        {
            flight = Flight(content, from: window, to: stage.home(tile), radius: (session.pid == nil ? DeviceWindow.radius : 12, Chrome.radius)) { [weak self] in
                done()
                self?.flight?.end(fade: 0.06)
                self?.flight = nil
            }
            tile.flying = true
            tile.setFront(false)
            stage.arrange()
        } else {
            tile.setFront(false)
            done()
        }
        // The keyboard is with the app that had it.
        guard case .app(let pid) = source else { return hands.close() }
        if session.helped {
            wire.tell(pid, .back(before ?? 0))
        } else {
            sessions.hear(.front(pid: pid, false))
        }
        if let before, before != pid { Front.give(before) }
    }

    /// The front changed: an app brought forward goes back once the person
    /// turns to another.
    @objc private func activated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let pid = app.processIdentifier
        guard pid != getpid() else { return }
        if let session = sessions.all.first(where: { $0.pid == pid }) {
            active = pid
            if !session.helped, !session.front { hear(.front(pid: pid, true)) }
        } else if let last = active, let session = sessions.all.first(where: { $0.pid == last && $0.front }) {
            before = nil
            back(session.id)
        }
    }

    /// The resize cursor also shows while another app is in front, as Peek
    /// never is.
    private func allowCursors() {
        typealias Connection = @convention(c) () -> Int32
        typealias Set = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let here = UnsafeMutableRawPointer(bitPattern: -2)
        guard let c = dlsym(here, "CGSMainConnectionID"), let s = dlsym(here, "CGSSetConnectionProperty") else { return }
        let connection = unsafeBitCast(c, to: Connection.self)()
        _ = unsafeBitCast(s, to: Set.self)(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
