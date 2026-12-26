import AVFoundation
import AppKit
import Carbon.HIToolbox

@testable import PeekKit

/// Each runs by itself, with sockets of its own: scripts/e2e.sh runs them
/// side by side.
let scenarios: [(String, () async -> Void)] = [("one", one), ("many", many), ("failure", failure), ("recorded", withoutHelper), ("device", device), ("pages", pages), ("spaces", spaces), ("several", several), ("replay", replay), ("left-held", leftHeld), ("devices", devices), ("look", look), ("motion", motion), ("tabs", tabs), ("front", front)]

func scenario() async {
    // The person may turn to another app meanwhile; never to one of these.
    var taken: [String] = []
    let watch = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let app, app.processIdentifier == getpid() || app.executableURL?.lastPathComponent == "nsh-macos-host" {
            MainActor.assumeIsolated { taken.append(app.localizedName ?? "") }
        }
    }
    defer { NSWorkspace.shared.notificationCenter.removeObserver(watch) }
    // Nor does anything come over what the person works in: a window seen
    // for a moment is one too many.
    var seen: Set<String> = []
    let eyes = FloatingPanel.hidden ? Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
        MainActor.assumeIsolated { seen.formUnion(visible()) }
    } : nil
    defer { eyes?.invalidate() }
    if let folder = ProcessInfo.processInfo.environment["PEEK_WORDS"], let bundle = Bundle(path: folder) { words = bundle }
    // Where the test's mouse is, not the person's.
    peek.stage.mouse = { peek.stage.tiles.first { $0.model.hovered }?.rect.rect.middle ?? .zero }
    if traces { peek.heard = { say("    \($0)") } }
    check("Peek listens", peek.start())
    for (name, run) in scenarios where only == name || only == nil && !["devices", "look", "motion", "tabs", "front"].contains(name) { await run() }
    if only != "front" { check("nobody's front was taken", taken.isEmpty, "\(taken)") }
    if eyes != nil { check("no window was seen", seen.isEmpty, "\(seen)") }
}

/// Windows of Peek and of the tests that lie over the desktop.
func visible() -> [String] {
    let ours = Set(peek.sessions.all.compactMap(\.pid) + [getpid()])
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[CFString: Any]] ?? []
    return all.compactMap { window in
        guard let pid = window[kCGWindowOwnerPID] as? Int32, ours.contains(pid), let level = window[kCGWindowLayer] as? Int,
            level > Int(CGWindowLevelForKey(.desktopIconWindow))
        else { return nil }
        return "\(window[kCGWindowOwnerName] ?? "") at level \(level)"
    }
}

/// One test, moved about, brought to the front and sent back.
func one() async {
    let stage = peek.stage
    let run = test("counts")
    let begun = ProcessInfo.processInfo.systemUptime
    guard await until("a test shows", 12, { stage.tiles.first?.panel.isVisible == true }) else { return }
    say("  \(Int((ProcessInfo.processInfo.systemUptime - begun) * 1000)) ms after its command")
    let tile = stage.tiles[0]
    await until("it comes to rest", 2) { stage.isStill }
    let area = NSScreen.screens[0].visibleFrame
    check("in the corner", abs(tile.rect.rect.maxX - (area.maxX - 16)) < 1 && abs(tile.rect.rect.minY - (area.minY + 16)) < 1, "\(tile.rect.rect)")

    // What it costs to watch.
    let used = cpu()
    await wait(1)
    let share = (cpu() - used) * 100
    if traces { say("    still: \(stage.isStill)") }
    say("  \(String(format: "%.1f", share)) % of a core while the test clicks four times a second")
    check("watching costs next to nothing", share < 5)
    await picture("1-running", tile.panel)
    stage.hover(tile, true)
    await wait(0.5)
    await picture("2-hover", tile.panel)
    stage.hover(tile, false)

    // Thrown to the other corner.
    stage.pace = []
    let moving = cpu(), since = ProcessInfo.processInfo.systemUptime
    await drag(tile, by: CGVector(dx: -620, dy: 160), steps: 14)
    check("it follows the mouse, then glides on", tile.rect.x.velocity < -200, "\(tile.rect.x.velocity)")
    await until("it rests in the corner it was thrown to", 2) { stage.isStill }
    let pace = stage.pace?.sorted() ?? []
    if pace.count > 4 {
        say(String(
            format: "  %d frames: %.1f ms apart, the slowest %.1f; drawn in %.1f ms, at most %.1f; %.0f %% of a core",
            pace.count, pace[pace.count / 2].apart * 1000, pace.last!.apart * 1000,
            pace.map(\.took).sorted()[pace.count / 2] * 1000, pace.map(\.took).max()! * 1000,
            (cpu() - moving) / (ProcessInfo.processInfo.systemUptime - since) * 100))
    }
    stage.pace = nil
    check("top left", abs(tile.rect.rect.minX - (area.minX + 16)) < 1 && abs(tile.rect.rect.maxY - (area.maxY - 16)) < 1, "\(tile.rect.rect)")

    // Wider, from its corner.
    let before = tile.rect.rect
    await drag(tile, from: CGPoint(x: before.maxX - 2, y: before.minY + 2), by: CGVector(dx: 90, dy: -60))
    await until("it rests", 2) { stage.isStill }
    check("sized by its corner, held in the other", tile.rect.rect.width > before.width + 50 && abs(tile.rect.rect.minX - before.minX) < 1, "\(before) \(tile.rect.rect)")

    check("and the next time as well", Stage(defaults: defaults).size == stage.size && stage.size != Layout.size)

    // Behind the side, and out again.
    await drag(tile, by: CGVector(dx: -tile.rect.rect.width * 0.75, dy: -200), steps: 20, pause: 0.1)
    await until("it rests", 2) { stage.isStill }
    check("tucked behind the side", tile.model.tucked == .left && abs(tile.rect.rect.maxX - Layout.tab - area.minX) < 1, "\(tile.rect.rect)")
    await wait(0.3)
    await picture("3-tucked", tile.panel)
    await click(tile, CGPoint(x: area.minX + 10, y: tile.rect.rect.midY))
    await until("a click brings it out", 2) { stage.isStill && tile.model.tucked == nil }

    // To the front, and back, while the test goes on.
    await click(tile)
    await until("the app says it is in front", 2) { peek.sessions.all.first?.front == true }
    await until("the picture is a button now", 2) { stage.isStill && tile.model.front }
    check("as large as a button", tile.rect.rect.size == Layout.pill, "\(tile.rect.rect)")
    let runner = Holds.runners(run.processIdentifier, apps: [peek.sessions.all[0].pid ?? 0], parents: parents(), name: Processes.name)
    check("its test waits", tile.model.held && !runner.isEmpty && runner.allSatisfy(isStopped), "\(tile.model.held) \(runner)")
    await wait(0.4)
    await picture("4-front", tile.panel)
    await click(tile)
    await until("back behind", 2) { peek.sessions.all.first?.front == false && !tile.model.front }
    if await !until("the picture is back", 2, { stage.isStill && !tile.flying }) { say("    still \(stage.isStill), flying \(tile.flying), rect \(tile.rect), alpha \(tile.alpha), squeeze \(tile.squeeze)") }
    await wait(0.3)
    await picture("5-back", tile.panel)

    check("and goes on", !tile.model.held && !runner.contains(where: isStopped))
    // Held by its button, where it is.
    stage.hover(tile, true)
    await wait(0.4)
    await click(act: .hold, of: tile)
    await until("a button holds it", 2) { tile.model.held && runner.allSatisfy(isStopped) }
    await wait(0.3)
    await picture("5-held-hover", tile.panel)
    stage.hover(tile, false)
    await wait(0.5)
    await picture("5-held", tile.panel)
    stage.hover(tile, true)
    await wait(0.3)
    await click(act: .hold, of: tile)
    await until("and lets it go on", 2) { !tile.model.held && !runner.contains(where: isStopped) }
    stage.hover(tile, false)

    await until("the test passes, through all of it", 12) { peek.sessions.all.first?.phase == .passed }
    await wait(0.6)
    await picture("6-passed", tile.panel)
    let record = peek.records.all().first
    say("  \(record?.pictures().count ?? 0) pictures of it, held \(record?.about.holds.count ?? 0) times")
    check("it was recorded", (record?.pictures().count ?? 0) > 8 && record?.about.holds.count == 2 && record?.about.touched == true)
    run.waitUntilExit()
    check("its exit code is its own", run.terminationStatus == 0, "\(run.terminationStatus)")
    await until("then it goes", 5) { stage.tiles.isEmpty }
}

/// Several at once: one picture, a tab for each.
func many() async {
    let stage = peek.stage, bar = stage.bar
    let runs = [test("counts"), test("wide", shell: true), test("counts")]
    guard await until("three tabs", 15, { bar.model.tabs.count == 3 && bar.isShown }) else { return }
    await until("they come to rest", 3) { stage.isStill }
    guard let first = stage.current else { return check("one is shown", false) }
    let shown = { stage.tiles.filter(\.isShown) }
    check("one picture", shown().count == 1 && shown().first === first)
    check("the tabs lie under it", bar.rect.maxY == first.rect.rect.minY - Layout.gap && bar.rect.maxX == first.rect.rect.maxX, "\(bar.rect) \(first.rect.rect)")
    check("each has its name", Set(Tab.labels(bar.model.tabs.map(\.title))).count >= 2, "\(bar.model.tabs.map(\.title))")
    await picture("many-1", first.panel)
    await picture("many-tabs", bar.panel)

    // Another tab, and back before it has quite come.
    let ids = bar.model.tabs.map(\.id)
    check("with its shadow", first.shade == 1)
    guard let other = ids.first(where: { $0 != first.id }), let next = stage[other] else { return check("another", false) }
    await click(tab: other)
    await until("a click on a tab shows its test", 2) { stage.current === next && next.isShown }
    await wait(0.05)
    await click(tab: first.id)
    await until("and one back, midway", 2) { stage.isStill && shown().count == 1 && shown().first === first }
    let lay = bar.rect
    var stayed = true
    await click(tab: other)
    await until("and there again", 2) {
        stayed = stayed && abs(bar.rect.minX - lay.minX) < 0.5 && abs(bar.rect.minY - lay.minY) < 0.5
        return stage.isStill && shown().count == 1 && shown().first === next
    }
    check("the tabs stay where they are", stayed, "\(lay) \(bar.rect)")
    check("with its shadow", next.shade == 1, "\(next.shade)")
    check("in its corner", abs(next.rect.rect.maxX - first.rect.rect.maxX) < 1 && abs(next.rect.rect.minY - first.rect.rect.minY) < 1)
    check("its tab is marked", bar.model.selected == other)
    await picture("many-2", next.panel)
    stage.turn(by: ids.firstIndex(of: other)! > 0 ? -1 : 1)
    await until("a swipe turns to the one beside", 2) { stage.isStill && stage.current !== next && shown().count == 1 }
    guard let now = stage.current else { return }

    // Moved by its tabs, all of it moves.
    await drag(bar.panel, from: bar.rect.middle, by: CGVector(dx: 0, dy: 500), steps: 16)
    await until("they rest", 3) { stage.isStill }
    check("at the top the tabs are over it", bar.rect.minY == now.rect.rect.maxY + Layout.gap && bar.rect.maxY == NSScreen.screens[0].visibleFrame.maxY - 16, "\(bar.rect) \(now.rect.rect)")

    bar.model.hovered = other
    await wait(0.3)
    await picture("many-3", bar.panel)
    await click(tab: other, close: true)
    await until("its button closes it", 2) { bar.model.tabs.count == 2 && stage.tiles.count == 2 }
    bar.model.hovered = nil
    check("its test goes on", runs.allSatisfy(\.isRunning))
    stage.close?(now.id)
    await until("the last one left needs no tabs", 2) { stage.isStill && !bar.isShown && !bar.panel.isVisible && shown().count == 1 }

    peek.isHidden = true
    await until("hidden, none shows", 2) { stage.tiles.isEmpty }
    peek.isHidden = false
    await until("and it is back", 2) { shown().count == 1 && stage.isStill }
    for run in runs { run.terminate() }
    await until("stopped tests go", 4) { stage.tiles.isEmpty && peek.sessions.all.isEmpty }
}

/// A failure stays until it is seen, or the test runs again.
func failure() async {
    let stage = peek.stage
    let run = test("fails")
    guard await until("a test shows", 15, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it fails", 10) { if case .failed = tile.model.phase { true } else { false } }
    run.waitUntilExit()
    check("it says why", tile.model.phase == .failed("expected false to be true"), "\(tile.model.phase)")
    check("its exit code is its own", run.terminationStatus == 1)
    await wait(0.7)
    await picture("failed", tile.panel)
    if case .still = tile.view.picture.canvas.content {} else { check("its last picture stays", false) }
    await wait(2.5)
    check("it stays", stage.tiles.first === tile && !tile.leaving)

    let again = test("fails")
    await until("again, in its place", 15) { stage.tiles.first === tile && tile.model.phase == .running }
    await until("live again", 10) { if case .scene = tile.view.picture.canvas.content { true } else { false } }
    check("one tile", stage.tiles.count == 1)
    check("nobody touched it", !tile.model.touched)
    await until("it rests", 2) { stage.isStill }
    await click(tile)
    await until("in the person's hands", 2) { tile.model.front && peek.sessions.all.first?.front == true && stage.isStill }
    await click(tile)
    await until("and back", 2) { !tile.model.front && !tile.flying && !tile.model.held }
    await until("it fails again", 10) { if case .failed = tile.model.phase { true } else { false } }
    again.waitUntilExit()
    check("which may be the person's doing", tile.model.touched)
    await wait(0.7)
    await picture("failed-touched", tile.panel)
    await click(tile)
    await until("a click puts it away", 2) { stage.tiles.isEmpty }
}

/// An app without the helper is recorded.
func withoutHelper() async {
    guard CGPreflightScreenCaptureAccess(), CGDisplayIsAsleep(CGMainDisplayID()) == 0 else {
        return say("- recording needs the screen and its permission")
    }
    let stage = peek.stage
    let p = Process()
    p.executableURL = URL(filePath: "/usr/bin/env")
    p.arguments = ["nsh", "test", "counts.test.tsx", "--target", "macos", "--headless"]
    p.currentDirectoryURL = URL(filePath: toy)
    p.standardOutput = FileHandle.nullDevice
    try? p.run()
    // Not the apps other people test at the moment.
    let watcher = Watcher { pid, title in if title == "toy" { peek.watch(pid, title) } }
    guard await until("a test without `peek` is found", 12, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    check("called by its project", tile.model.title == "toy", tile.model.title)
    check("it cannot come forward", !tile.model.comes)
    await until("it rests", 2) { stage.isStill }
    await wait(1)
    await picture("recorded", tile.panel)
    p.waitUntilExit()
    await until("it goes with its app", 4) { stage.tiles.isEmpty }
    _ = watcher
}

/// A device an agent drives, and a test on it: found, shown, taken in the
/// person's hands and given back.
func device() async {
    let stage = peek.stage
    let folder = URL(filePath: ProcessInfo.processInfo.environment["ARGENT_HOME_DIR"] ?? "")
    guard folder.path.hasPrefix("/tmp/") else { return check("a folder for the toy Argent", false) }
    let state = { (busy: Bool, last: Double) in
        try? Data("{\"busy\": \(busy), \"last\": \(last)}".utf8).write(to: folder.appending(path: "state.json"), options: .atomic)
    }
    state(false, 1000)
    for (i, color) in [NSColor.systemIndigo, .systemTeal].enumerated() { screenshot(color, "\(i + 1)", folder.appending(path: "\(i).jpg")) }
    let argent = Process()
    argent.executableURL = URL(filePath: "/usr/bin/python3")
    argent.arguments = [toy + "/argent.py", folder.path]
    try? argent.run()
    defer { argent.terminate() }
    guard await until("Peek finds the devices", 12, { peek.allDevices.map(\.name) == ["Toy Phone"] }) else { return }
    check("one nobody uses is let be", peek.sessions.all.isEmpty)

    state(false, 1)
    guard await until("one an agent uses shows", 8, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it rests", 2) { stage.isStill }
    check("in its shape", abs(tile.aspect - 1206.0 / 2622) < 0.005, "\(tile.aspect)")
    check("called by its name", tile.model.title == "Toy Phone")
    let shown = { (tile: Tile) -> IOSurface? in
        if case .picture(let picture) = tile.view.picture.canvas.content { picture.surface } else { nil }
    }
    let first = shown(tile)
    await until("live", 3) { shown(tile) != nil && shown(tile) !== first }
    let used = cpu()
    await wait(1)
    let share = (cpu() - used) * 100
    say("  \(String(format: "%.1f", share)) % of a core for ten frames a second")
    check("watching costs little", share < 12)
    await picture("device-1", tile.panel)

    // In the person's hands.
    await click(tile)
    await until("a click brings it large", 2) { peek.hands.session == tile.id && tile.model.front && stage.isStill }
    let hands = peek.hands.frame, area = NSScreen.screens[0].visibleFrame
    check("large, in the middle", hands.height > area.height * 0.85 && abs(hands.midX - area.midX) < 1, "\(hands)")
    await picture("device-2-hands", peek.hands.window)
    let told = { () -> [[String: Any]] in
        ((try? String(contentsOf: folder.appending(path: "told.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    let window = peek.hands.window
    let at = CGPoint(x: hands.minX + hands.width / 4, y: hands.maxY - hands.height / 4)
    await drag(window, from: at, by: CGVector(dx: hands.width / 2, dy: 0), steps: 5)
    await until("the mouse is a finger on it", 2) { told().last?["type"] as? String == "Up" }
    let down = told().first ?? [:], up = told().last ?? [:]
    check("where it points", down["type"] as? String == "Down"
        && abs((down["x"] as? Double ?? 0) - 0.25) < 0.01 && abs((down["y"] as? Double ?? 0) - 0.25) < 0.01
        && abs((up["x"] as? Double ?? 0) - 0.75) < 0.01, "\(down) \(up)")
    for kind in [NSEvent.EventType.keyDown, .keyUp] {
        window.sendEvent(NSEvent.keyEvent(
            with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "p", charactersIgnoringModifiers: "p",
            isARepeat: false, keyCode: 35)!)
    }
    await until("the keyboard is its own", 2) { told().filter { $0["code"] as? Int == 19 }.count == 2 }
    await click(tile)
    await until("a click sends it back", 2) { stage.isStill && !tile.flying && !tile.model.front && !window.isVisible }

    // A test on the same device.
    state(true, 0)
    let run = Process()
    run.executableURL = URL(filePath: command)
    run.arguments = ["./argent", "e2e", "run", "e2e/buy.yaml"]
    run.currentDirectoryURL = URL(filePath: toy)
    run.standardOutput = Pipe()
    try? run.run()
    await until("a test on it takes its picture", 4) { tile.model.title.hasSuffix("· buy") }
    check("one picture", stage.tiles.count == 1)
    await until("it fails, and says why", 8) { tile.model.phase == .failed("no element says \"Buy\"") }
    state(false, 0)
    let last = shown(tile)
    await wait(0.7)
    check("as the test left it", shown(tile) === last)
    await picture("device-3-failed", tile.panel)
    state(false, 1000)
    await click(tile)
    await until("a click puts it away", 3) { stage.tiles.isEmpty }
    run.waitUntilExit()
}

/// A browser without a window, as Playwright starts one.
func pages() async {
    let stage = peek.stage
    guard let browser = headlessBrowser() else { return say("- no browser of Playwright's here") }
    let folder = FileManager.default.temporaryDirectory.appending(path: "pages-\(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // By way of a shell, as `pnpm test` is.
    let run = start(["/bin/sh", "-c", "node pages.mjs '\(browser)' '\(folder.path)'"])
    guard await until("its page shows", 15, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it rests", 2) { stage.isStill }
    check("in its shape", tile.aspect > 1.2, "\(tile.aspect)")
    let shown = { () -> IOSurface? in if case .picture(let p) = tile.view.picture.canvas.content { p.surface } else { nil } }
    let first = shown()
    await until("live", 3) { shown() != nil && shown() !== first }
    await picture("page-1", tile.panel)
    await click(tile)
    await until("a click brings it large", 2) { peek.hands.session == tile.id && tile.model.front && stage.isStill }
    await picture("page-2-hands", peek.hands.window)
    let told = { () -> [[String: Any]] in
        ((try? String(contentsOf: folder.appending(path: "told.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    let hands = peek.hands.frame, window = peek.hands.window
    await click(window, CGPoint(x: hands.minX + hands.width * 0.25, y: hands.maxY - hands.height * 0.75))
    await until("the mouse is the page's", 3) { told().contains { $0["kind"] as? String == "click" } }
    let at = told().first ?? [:]
    check("where it points", abs((at["x"] as? Double ?? 0) - 0.25) < 0.01 && abs((at["y"] as? Double ?? 0) - 0.75) < 0.01, "\(at)")
    for kind in [NSEvent.EventType.keyDown, .keyUp] {
        window.sendEvent(NSEvent.keyEvent(
            with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "p", charactersIgnoringModifiers: "p",
            isARepeat: false, keyCode: 35)!)
    }
    await until("and the keyboard", 3) { told().contains { $0["key"] as? String == "p" } }
    await click(tile)
    await until("a click sends it back", 2) { stage.isStill && !tile.flying && !tile.model.front && !window.isVisible }
    await until("it passes, and goes", 25) { stage.tiles.isEmpty && !run.isRunning }
}

func headlessBrowser() -> String? {
    let caches = URL.homeDirectory.appending(path: "Library/Caches/ms-playwright")
    let browser = (try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil))?
        .filter { $0.lastPathComponent.hasPrefix("chromium_headless_shell") }.max { $0.path < $1.path }?
        .appending(path: "chrome-headless-shell-mac-arm64/chrome-headless-shell").path
    return browser.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
}

/// Watched again: a run that failed, beside the one before that passed, and
/// as a video.
func replay() async {
    guard let browser = headlessBrowser() else { return say("- no browser of Playwright's here") }
    let folder = FileManager.default.temporaryDirectory.appending(path: "replay-\(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = peek.stage
    let run = { (mode: String) in start(["/bin/sh", "-c", "exec node pages.mjs '\(browser)' '\(folder.path)' \(mode) #"]) }
    // The same command, as far as its name goes.
    let good = run("steps")
    await until("one that passes", 20) { peek.records.all().first?.about.passed == true }
    good.waitUntilExit()
    let bad = run("broken")
    guard await until("one that fails", 20, { stage.tiles.first?.model.phase == .failed("Error: expected \"Pay\"") }) else { return }
    bad.waitUntilExit()
    let tile = stage.tiles[0]
    guard await until("it can be watched again", 3, { tile.model.acts.contains(.replay) && stage.isStill }) else { return }
    stage.hover(tile, true)
    await wait(0.4)
    await picture("replay-1-tile", tile.panel)
    await click(act: .replay, of: tile)
    guard await until("a button opens it", 2, { peek.replays.model != nil }), let model = peek.replays.model, let panel = peek.replays.panel
    else { return }
    await wait(0.4)
    check("all of it", model.clip.files.count >= 3 && model.clip.length > 2, "\(model.clip.files.count), \(model.clip.length) s")
    model.toggle()
    await until("it plays", 2) { model.time > 0.3 }
    model.toggle()
    await until("the last that passed is found", 6) { model.comparison != nil }
    model.compare()
    await wait(0.5)
    let first = model.comparison?.differences.first.map { model.clip.frames[$0] }
    say("  parts at \(model.comparison?.differences ?? []) of \(model.clip.frames.count), places \(model.places)")
    check("they part in the third step", first.map { $0.picture >= 2 && $0.start > 0.8 } ?? false, "\(String(describing: first))")
    check("where the word is", model.places.count >= 1 && model.places.allSatisfy { CGRect(x: 0.15, y: 0.25, width: 0.7, height: 0.5).contains($0) }, "\(model.places)")
    await picture("replay-2-compare", panel)
    let board = NSPasteboard(name: .init("peek.e2e.\(getpid())"))
    model.copy(to: board)
    await until("a video to paste", 10) { model.export == .done }
    let film = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
    board.releaseGlobally()
    let asset = film.map { AVURLAsset(url: $0) }
    let length = (try? await asset?.load(.duration))?.seconds ?? 0
    let bytes = film.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
    say("  \(film?.lastPathComponent ?? "-"), \(length) s, \(bytes / 1024) KB")
    check("as long as the clip", abs(length - model.clip.length) < 0.15 && bytes > 2000, "\(length) \(model.clip.length)")
    peek.replays.close()
    check("closed", peek.replays.model == nil)
    stage.hover(tile, false)
    await click(tile)
    await until("a click puts it away", 2) { stage.tiles.isEmpty }
}

/// Held tests nobody would let go of any more.
func leftHeld() async {
    let stage = peek.stage
    for killed in [false, true] {
        let run = test("counts")
        guard await until("a test shows", 15, { stage.tiles.first?.isShown == true && stage.tiles.first?.model.holds == true }) else { return }
        let session = peek.sessions.all[0]
        let runner = Holds.runners(run.processIdentifier, apps: [session.pid ?? 0], parents: parents(), name: Processes.name)
        peek.hold(session.id)
        await until("held", 2) { !runner.isEmpty && runner.allSatisfy(isStopped) }
        if killed { kill(run.processIdentifier, SIGKILL) } else { stage.close?(session.id) }
        await until(killed ? "its peek killed, it goes on" : "put away, it goes on", 3) { !runner.contains(where: isStopped) }
        run.terminate()
        for pid in runner where killed { kill(pid, SIGTERM) }
        await until("gone", 4) { stage.tiles.isEmpty }
    }
}

/// Two apps of one run, the second while the first is still there.
func several() async {
    let stage = peek.stage
    let test = "nsh test counts.test.tsx --target macos --headless"
    let run = start(["/bin/sh", "-c", "\(test) & sleep 5; \(test); wait"])
    let session = { peek.sessions.all.first { $0.run == run.processIdentifier } }
    guard await until("two apps of one run", 20, { session()?.others.count == 1 }) else { return }
    check("one picture", stage.tiles.count == 1)
    let one = session()?.pid
    await until("the second takes the place of the first", 25) { session().map { $0.pid != one && $0.pid != nil } ?? false }
    await until("live", 3) { if case .scene? = stage.tiles.first?.view.picture.canvas.content { true } else { false } }
    await until("and it goes with the run", 25) { stage.tiles.isEmpty && !run.isRunning }
}

/// What an agent does in a browser of the person's own.
func spaces() async {
    guard ProcessInfo.processInfo.environment["PEEK_EGO"] == nil else { return await realSpaces() }
    let stage = peek.stage, folder = peek.wire.folder
    func space(_ id: Int, _ name: String, _ owner: String = "agent", tab: String = "a") -> String {
        "{\"id\": \(id), \"name\": \"\(name)\", \"ownership\": \"\(owner)\", \"tab\": \"\(tab)\", \"recentTabTitles\": [\"\(tab)\"]}"
    }
    let state = { (all: [String]) in
        try? Data("[\(all.joined(separator: ","))]".utf8).write(to: folder.appending(path: "ego.json"), options: .atomic)
    }
    let own = space(1, "Private", "user"), old = space(2, "left")
    for (i, color) in [NSColor.systemIndigo, .systemTeal].enumerated() {
        screenshot(color, "\(i + 1)", folder.appending(path: "\(i).jpg"), size: CGSize(width: 1000, height: 528))
    }
    state([own, old])
    let told = { () -> [[String: Any]] in
        ((try? String(contentsOf: folder.appending(path: "told.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
    let asked = { (method: String) in told().filter { $0["method"] as? String == method }.compactMap { $0["params"] as? [String: Any] } }
    guard await until("Peek finds the agent's space, and not the person's", 12, { peek.allDevices.map(\.name) == ["left"] }) else { return }
    await wait(0.6)
    check("one left before is let be", peek.sessions.all.isEmpty)

    state([own, old, space(3, "research")])
    guard await until("a new one shows", 6, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it rests", 2) { stage.isStill }
    check("called by its name, in its shape", tile.model.title == "research" && abs(tile.aspect - 1000.0 / 528) < 0.01, "\(tile.model.title) \(tile.aspect)")
    let shown = { () -> IOSurface? in if case .picture(let p) = tile.view.picture.canvas.content { p.surface } else { nil } }
    var first = shown()
    await until("live", 3) { shown() != nil && shown() !== first }
    await picture("space-1", tile.panel)

    await click(tile)
    await until("a click brings it large", 2) { peek.hands.session == tile.id && tile.model.front && stage.isStill }
    await until("sharper there", 2) { asked("Page.startScreencast").last?["maxWidth"] as? Int == 1920 }
    let hands = peek.hands.frame, window = peek.hands.window
    await click(window, CGPoint(x: hands.minX + hands.width * 0.25, y: hands.maxY - hands.height * 0.75))
    await until("the mouse is the page's", 2) { asked("Input.dispatchMouseEvent").count >= 2 }
    let at = asked("Input.dispatchMouseEvent").first ?? [:]
    check("where it points", abs((at["x"] as? Double ?? 0) - 1458 / 4) < 3 && abs((at["y"] as? Double ?? 0) - 770 * 0.75) < 3, "\(at)")

    // The person takes over in the browser itself, or the agent asks them to.
    state([own, old, space(3, "research", "agentDelegatedToUser")])
    await until("in the person's control, it leaves their hands here", 4) { tile.model.isYours && !tile.model.front && stage.isStill && !window.isVisible }
    await wait(0.4)
    await picture("space-2-yours", tile.panel)
    let count = asked("Input.dispatchMouseEvent").count
    await click(tile)
    await wait(0.5)
    check("a click takes nothing", peek.hands.session == nil && !tile.model.front && asked("Input.dispatchMouseEvent").count == count)
    state([own, old, space(3, "research")])
    await until("the agent has it again", 3) { !tile.model.isYours }
    first = shown()
    await until("and it is live again", 3) { shown() !== first }

    state([own, old, space(3, "research", tab: "b")])
    await until("it follows the agent to another tab", 3) { asked("Target.attachToTarget").last?["targetId"] as? String == "3-b" }
    check("and leaves nothing behind", asked("Target.detachFromTarget").count == asked("Target.attachToTarget").count - 1,
        "\(asked("Target.attachToTarget").count) \(asked("Target.detachFromTarget").count)")

    // The browser goes, and comes back.
    let pid = { (try? String(contentsOf: folder.appending(path: "ego.pid"), encoding: .utf8)).flatMap { Int32($0) } }
    if let pid = pid() { kill(pid, SIGKILL) }
    await until("the browser gone, so is it", 3) { stage.tiles.isEmpty }
    await until("the browser back, it is there to choose", 8) { peek.allDevices.map(\.name) == ["left", "research"] }
    if let device = peek.allDevices.last { peek.watch(device) }
    await until("and shows", 4) { stage.tiles.first?.isShown == true }
    state([own])
    await until("the agent done, it goes", 4) { stage.tiles.isEmpty }
    check("nothing of it is kept", peek.records.all().isEmpty)
    check("nor was the person's own space ever asked for", !told().contains { $0["space"] as? Int == 1 })
}

/// In a real ego lite: whatever an agent does there meanwhile, for a while.
func realSpaces() async {
    let stage = peek.stage
    guard await until("an agent's space shows", 25, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it rests", 3) { stage.isStill }
    var frames = 0
    let show = tile.feed?.show
    tile.feed?.show = { frames += 1; show?($0) }
    let used = cpu()
    await wait(4)
    say("  \(tile.model.title): \(tile.view.picture.canvas.size), \(frames / 4) a second, \(String(format: "%.1f", (cpu() - used) * 25)) % of a core here")
    check("live", frames > 20)
    await picture("space-real-1", tile.panel)
    await click(tile)
    await until("a click brings it large", 2) { peek.hands.session == tile.id && tile.model.front && stage.isStill }
    frames = 0
    await wait(1)
    say("  in hand: \(tile.view.picture.canvas.size), \(frames) a second")
    let hands = peek.hands.frame
    let from = CGPoint(x: hands.minX + 14 / 900 * hands.width, y: hands.maxY - 86 / 524 * hands.height)
    await click(peek.hands.window, from)
    await wait(0.6)
    await picture("space-real-2-hands", peek.hands.window)
    await click(tile)
    await until("a click sends it back", 2) { stage.isStill && !tile.model.front }
    await until("handed to the person", 25) { tile.model.isYours }
    await until("and back to the agent", 15) { !tile.model.isYours }
    frames = 0
    await until("live again", 5) { frames > 10 }
    await until("done, it goes", 20) { stage.tiles.isEmpty }
}

/// The devices there really are on this Mac right now, only looked at.
func devices() async {
    let stage = peek.stage
    guard await until("there are devices", 15, { !peek.allDevices.isEmpty }) else { return }
    await wait(3)
    // A page a run opened goes with it, any moment.
    for device in peek.allDevices where device.run == nil {
        peek.watch(device)
        let tile = { peek.sessions.all.first { $0.device == device.id }.flatMap { stage[$0.id] } }
        await until("\(device.name) shows", 8) { tile()?.isShown == true && stage.isStill }
        guard let tile = tile() else { continue }
        let used = cpu()
        await wait(1)
        say("  \(device.kind), by \(type(of: tile.feed!)): \(tile.view.picture.canvas.size), \(tile.rect.rect.size), \(String(format: "%.1f", (cpu() - used) * 100)) % of a core")
        await picture("devices-\(device.id)", tile.panel)
    }
}

/// A picture as large as a phone's screen.
func screenshot(_ color: NSColor, _ text: String, _ file: URL, size: CGSize = CGSize(width: 1206, height: 2622)) {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    color.setFill()
    CGRect(origin: .zero, size: size).fill()
    text.draw(at: CGPoint(x: size.width / 3, y: size.height * 0.38), withAttributes: [.font: NSFont.boldSystemFont(ofSize: size.height * 0.27), .foregroundColor: NSColor.white])
    NSGraphicsContext.restoreGraphicsState()
    try? bitmap.representation(using: .jpeg, properties: [:])?.write(to: file)
}

/// The front itself, taken and given back three times, by a click, the
/// shortcut and the menu: scripts/front.sh.
func front() async {
    guard let before = Front.now else { return check("an app is in front", false) }
    defer { if Front.now != before { Front.give(before) } }
    let stage = peek.stage
    let run = test("counts")
    guard await until("a test shows", 12, { stage.tiles.first?.isShown == true && stage.isStill }) else { return }
    check("behind what was in front", Front.now == before)
    let tile = stage.tiles[0], pid = peek.sessions.all[0].pid ?? 0
    let since = { (t: Double) in "\(Int((ProcessInfo.processInfo.systemUptime - t) * 1000)) ms" }
    /// The window that takes the keyboard, over all others.
    let shows = { visible().contains { $0.hasSuffix("level 0") } }
    func come(_ how: String, _ act: () async -> Void) async {
        let at = ProcessInfo.processInfo.systemUptime
        await act()
        await until("\(how): the test's app is in front", 2) { Front.now == pid && shows() }
        say("  after \(since(at))")
        await until("Peek knows", 2) { peek.sessions.all.first?.front == true && tile.model.front && stage.isStill }
        await wait(0.3)
    }
    func go(_ how: String, _ act: () async -> Void) async {
        let at = ProcessInfo.processInfo.systemUptime
        await act()
        await until("\(how): what was in front is again", 2) { Front.now == before }
        say("  after \(since(at))")
        await until("the picture is back, the window gone", 2) { !tile.model.front && !tile.flying && stage.isStill && !shows() }
        await wait(0.3)
    }
    await come("a click") { await click(tile) }
    await go("a click") { await click(tile) }

    let shortcut = Shortcut { if let id = peek.sessions.main?.id { peek.pressed(id) } }
    check("the shortcut is Peek's", shortcut.isOurs)
    let press = {
        var event: EventRef?, id = Shortcut.id
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout.size(ofValue: id), &id)
        SendEventToEventTarget(event, GetApplicationEventTarget())
    }
    await come("the shortcut") { _ = press() }
    // The person turns to another app.
    await go("turning to another app") { Front.give(before) }

    let status = StatusMenu(peek), menu = NSMenu()
    status.menuNeedsUpdate(menu)
    check("the menu has the test", menu.items.first?.title == tile.model.title && menu.items.first?.isEnabled == true)
    await come("the menu") { menu.performActionForItem(at: 0) }
    await go("the menu") {
        status.menuNeedsUpdate(menu)
        menu.performActionForItem(at: 0)
    }
    await until("the test passes, through all of it", 12) { peek.sessions.all.first?.phase == .passed }
    run.waitUntilExit()
    check("its exit code is its own", run.terminationStatus == 0)
}

/// How it looks on the screen itself: with PEEK_HIDDEN unset. Nothing comes
/// to the front.
func look() async {
    let stage = peek.stage
    let run = test("counts")
    guard await until("a test shows", 12, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0]
    await until("it rests", 2) { stage.isStill }
    let around = tile.rect.rect.insetBy(dx: -40, dy: -16)
    await wait(0.3)
    await screen("look-1", around)
    stage.hover(tile, true)
    await wait(0.5)
    await screen("look-2", around)
    stage.hover(tile, false)
    tile.setFront(true)
    stage.arrange()
    await wait(0.8)
    await screen("look-3", around)
    tile.setFront(false)
    stage.arrange()
    await wait(0.5)
    peek.hear(.end(peek.sessions.all[0].run, code: 0, why: nil))
    await wait(0.6)
    await screen("look-4", around)
    // Two, with their tabs.
    let more = [test("counts"), test("wide")]
    if await until("tabs", 12, { stage.bar.isShown }) {
        await wait(0.8)
        await screen("look-5", stage.bar.rect.union(stage.current?.rect.rect ?? .zero).insetBy(dx: -40, dy: -16))
        await click(tab: stage.bar.model.tabs.last!.id)
        await wait(0.8)
        await screen("look-6", stage.bar.rect.union(stage.current?.rect.rect ?? .zero).insetBy(dx: -40, dy: -16))
    }
    for run in [run] + more { run.terminate() }
    await wait(0.2)
}

/// Films one tab giving way to another, and the picture pulled larger.
func tabs() async {
    let stage = peek.stage
    let runs = [test("counts"), test("wide")]
    guard await until("two tabs", 15, { stage.bar.model.tabs.count == 2 && stage.bar.isShown }) else { return }
    await until("they rest", 3) { stage.isStill }
    let pids = peek.sessions.all.compactMap(\.pid)
    let other = { stage.bar.model.tabs.first { $0.id != stage.current?.id }?.id ?? 0 }
    for (name, act) in [
        ("film-tab", { await click(tab: other()) }), ("film-tab-back", { await click(tab: other()) }),
        ("film-size", {
            guard let tile = stage.current else { return }
            stage.hover(tile, true)
            let r = tile.rect.rect
            await drag(tile, from: CGPoint(x: r.minX + 4, y: r.maxY - 4), by: CGVector(dx: -160, dy: 100), steps: 40)
            stage.hover(tile, false)
        }),
        ("film-tabs-throw", { await drag(stage.bar.panel, from: stage.bar.rect.middle, by: CGVector(dx: -300, dy: 460), steps: 18) }),
    ] as [(String, () async -> Void)] {
        let film = Film()
        check("filming", await film.start(pids))
        await wait(0.2)
        await act()
        await wait(0.8)
        await film.stop(name)
    }
    for run in runs { run.terminate() }
    await wait(0.2)
}

/// Films it coming, going to the front, coming back, and being thrown.
func motion() async {
    let stage = peek.stage
    let run = test("counts")
    guard await until("a test shows", 12, { stage.tiles.first?.isShown == true }) else { return }
    let tile = stage.tiles[0], pid = peek.sessions.all[0].pid ?? 0
    await until("it rests", 2) { stage.isStill }
    for (name, act) in [
        ("film-front", { await click(tile) }), ("film-back", { await click(tile) }),
        ("film-throw", { await drag(tile, by: CGVector(dx: -620, dy: 160), steps: 14) }),
    ] as [(String, () async -> Void)] {
        let film = Film()
        check("filming", await film.start([pid]))
        await wait(0.2)
        await act()
        await wait(0.9)
        await film.stop(name)
    }
    run.terminate()
    await wait(0.2)
}
