import AVFoundation
import AppKit
import Carbon.HIToolbox
import SwiftUI

@testable import PeekKit

/// Each runs by itself, with sockets of its own: scripts/e2e.sh runs them
/// side by side.
let scenarios: [(String, () async -> Void)] = [("one", one), ("many", many), ("failure", failure), ("recorded", withoutHelper), ("device", device), ("pages", pages), ("spaces", spaces), ("several", several), ("replay", replay), ("asleep", asleep), ("history", history), ("agents", agents), ("browse", browse), ("shots", shots), ("left-held", leftHeld), ("devices", devices), ("look", look), ("motion", motion), ("tabs", tabs), ("front", front)]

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
    for (name, run) in scenarios where only == name || only == nil && !["devices", "browse", "shots", "look", "motion", "tabs", "front"].contains(name) { await run() }
    if FloatingPanel.hidden { check("the keyboard stayed where it was", NSApp.keyWindow == nil, "\(NSApp.keyWindow?.title ?? "")") }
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
    // The Dock grows and shrinks meanwhile.
    var area: CGRect { NSScreen.screens[0].visibleFrame }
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
    let record = peek.records.all().first, count = record.map { Reel($0.folder).times.count } ?? 0
    say("  \(count) pictures of it, held \(record?.about.holds.count ?? 0) times")
    check("it was recorded", count > 8 && record?.about.holds.count == 2 && record?.about.touched == true)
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
    check("no keys but the test's", !told().contains { $0["kind"] as? String == "key" }, "\(told())")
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

/// A run that failed, and a click that shows where: beside the one before
/// that passed, marked, and told to an agent.
func replay() async {
    guard let browser = headlessBrowser() else { return say("- no browser of Playwright's here") }
    let folder = FileManager.default.temporaryDirectory.appending(path: "replay-\(getpid())")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = peek.stage, mode = folder.appending(path: "mode")
    func now(_ how: String) { try? how.write(to: mode, atomically: true, encoding: .utf8) }
    let run = { start(["/bin/sh", "-c", "exec node pages.mjs '\(browser)' '\(folder.path)' $(cat '\(mode.path)') #"]) }
    now("steps")
    let good = run()
    await until("one that passes", 20) { peek.records.all().first?.about.passed == true }
    good.waitUntilExit()
    now("broken")
    let bad = run()
    guard await until("one that fails", 20, { stage.tiles.first?.model.phase == .failed("Error: expected \"Pay\"") }) else { return }
    bad.waitUntilExit()
    let tile = stage.tiles[0]
    guard await until("it can be looked into", 3, { peek.record(tile.id) != nil && stage.isStill }) else { return }
    await click(tile)
    let history = peek.history
    guard await until("a click opens it", 2, { history.replay != nil }), let model = history.replay, let window = peek.windows.window else { return }
    await until("and puts the picture away", 2) { stage.tiles.isEmpty }
    await wait(0.2)
    check("keys are the window's", !(window.firstResponder is NSText))
    check("where it ended", model.time == model.clip.length && model.record.about.passed == false)
    check("all of it", model.clip.reel.times.count >= 3 && model.clip.length > 2, "\(model.clip.reel.times.count), \(model.clip.length) s")
    await until("the last that passed is found", 6) { model.comparison != nil }
    say("  key pictures \(model.moments.map(\.frame)) of \(model.clip.frames.count)")
    check("its key pictures", (2...8).contains(model.moments.count) && model.moments.last?.frame == model.clip.frames.count - 1)
    model.compare()
    await wait(0.5)
    let first = model.comparison?.differences.first.map { model.clip.frames[$0] }
    say("  parts at \(model.comparison?.differences ?? []) of \(model.clip.frames.count), places \(model.places)")
    check("they part in the third step", first.map { $0.picture >= 2 && $0.start > 0.8 } ?? false, "\(String(describing: first))")
    check("where the word is", model.places.count >= 1 && model.places.allSatisfy { CGRect(x: 0.15, y: 0.25, width: 0.7, height: 0.5).contains($0) }, "\(model.places)")
    await picture("replay-1-compare", window)
    model.compare()

    // Told to an agent.
    await wait(0.4)
    /// On the picture, from 0 to 1, y down.
    func at(_ x: Double, _ y: Double) -> CGPoint {
        let r = model.paper, height = window.contentView?.bounds.height ?? 0
        return window.convertPoint(toScreen: CGPoint(x: r.minX + x * r.width, y: height - r.minY - y * r.height))
    }
    func pull(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double) async {
        let (a, b) = (at(x, y), at(toX, toY))
        await drag(window, from: a, by: CGVector(dx: b.x - a.x, dy: b.y - a.y))
        await wait(0.1)
    }
    let drawn = { model.drawings[model.frame] ?? [] }
    model.tool = .box
    await pull(0.3, 0.38, 0.7, 0.62)
    check("a pull draws a box", drawn().count == 1 && { if case .box(let r) = drawn().first?.shape { abs(r.minX - 0.3) < 0.02 && abs(r.maxY - 0.62) < 0.02 } else { false } }(), "\(drawn())")
    await pull(0.3, 0.5, 0.28, 0.5)
    check("and moves it", drawn().count == 1 && { if case .box(let r) = drawn().first?.shape { abs(r.minX - 0.28) < 0.02 && abs(r.width - 0.4) < 0.02 } else { false } }(), "\(drawn())")
    history.undo.undo()
    check("which is undone by itself", { if case .box(let r) = drawn().first?.shape { abs(r.minX - 0.3) < 0.02 } else { false } }(), "\(drawn())")
    model.tool = .arrow
    await pull(0.62, 0.84, 0.55, 0.66)
    model.tool = .pen
    await pull(0.32, 0.25, 0.68, 0.27)
    check("an arrow, and a line", drawn().count == 3)
    model.tool = .words
    await click(window, at(0.6, 0.88))
    await until("a click is where words go", 1) { model.writing != nil && window.firstResponder is NSTextView }
    // As an input method does it: not yet chosen, then chosen.
    let field = window.firstResponder as? NSTextView, end = NSRange(location: NSNotFound, length: 0)
    field?.setMarkedText("zhe li ying gai shi", selectedRange: NSRange(location: 19, length: 0), replacementRange: end)
    await wait(0.2)
    check("there is room for what is being composed", drawn().last?.words == "zhe li ying gai shi" && field?.hasMarkedText() == true, "\(drawn().last?.words ?? "-") \(field?.hasMarkedText() ?? false)")
    await picture("replay-2-composing", window)
    field?.insertText("这里应该是 Pay", replacementRange: end)
    await wait(0.2)
    await picture("replay-2-writing", window)
    await click(window, at(0.1, 0.1))
    await wait(0.4)
    check("a click elsewhere ends them", model.writing == nil && drawn().last?.words == "这里应该是 Pay", "\(drawn().last?.words ?? "-")")
    check("and leaves nothing empty", drawn().count == 4, "\(drawn().count)")
    model.note = "按钮上的字不对"
    await wait(0.3)
    await picture("replay-2-marked", window)
    let board = NSPasteboard(name: .init("peek.e2e.\(getpid())"))
    model.copyPicture(to: board)
    let copy = board.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))?.cgImage
    if let copy { save(copy, "replay-2-copied") }
    check("the picture with all of it to paste", copy.flatMap { Look($0) }.map { $0.changed(from: Look(model.clip.image(model.frame))!).count > 100 } ?? false)
    model.hand(to: board)
    let words = board.string(forType: .string) ?? ""
    say(words.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    let shot = words.firstMatch(of: /(\/.+\.png)/).flatMap { NSImage(contentsOfFile: String($0.1)) }
    check("what an agent needs", words.contains("按钮上的字不对 / 这里应该是 Pay") && words.contains("expected \"Pay\"") && words.contains("pages.mjs:") && words.contains("peek /bin/sh -c") && shot != nil)
    model.copyFilm(to: board)
    await until("a video to paste", 10) { model.film == .done }
    let film = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first
    board.releaseGlobally()
    let asset = film.map { AVURLAsset(url: $0) }
    let length = (try? await asset?.load(.duration))?.seconds ?? 0
    check("as long as the clip", abs(length - model.clip.length) < 0.15, "\(length) \(model.clip.length)")

    // Mended, and run again from there.
    now("steps")
    history.command = command
    check("it can be run again", history.canRetry(model.record))
    history.retry(model.record)
    await until("it runs", 15) { stage.tiles.first?.isShown == true }
    await until("it passed: beside the last try", 30) { history.replay?.record.about.passed == true && history.replay?.isRetry == true && history.replay?.compares == true }
    check("nothing is open any more", history.open == 0 && history.trouble == nil && history.retries.isEmpty, "\(history.trouble ?? "")")
    await wait(0.5)
    await picture("replay-3-again", window)
    window.close()
    check("closed", history.replay == nil)
    await until("it passes, and goes", 5) { stage.tiles.isEmpty }
}

/// What agents ask: how a run looked, and what the person says of it.
func agents() async {
    let stage = peek.stage, history = peek.history
    let pictures = { (said: String) in said.matches(of: /\/\S+\.png/).map { String($0.0) } }
    let there = { (files: [String]) in files.allSatisfy { NSImage(contentsOfFile: $0)?.isValid == true } }

    let bad = ask("nsh", "test", "fails.test.tsx", "--target", "macos", "--headless")
    await until("a test fails", 25) { !bad.run.isRunning }
    let hint = bad.said().split(separator: "\n").filter { $0.hasPrefix("peek:") }.joined(separator: "\n")
    say(hint.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    check("it says how it looked, and ends as it did", bad.run.terminationStatus == 1 && !pictures(hint).isEmpty && there(pictures(hint)) && hint.contains("peek show fails"), "\(bad.run.terminationStatus)")
    await until("it stays", 3) { stage.tiles.first.map { peek.record($0.id) != nil } == true }
    stage.close?(stage.tiles[0].id)

    let good = ask("nsh", "test", "counts.test.tsx", "--target", "macos", "--headless")
    await until("another passes", 40) { !good.run.isRunning }
    check("and nothing is said", good.run.terminationStatus == 0 && !good.said().contains("peek:"), good.said())

    let list = ask("show"), whole = ask("show", "fails.test.tsx"), none = ask("show", "nothing-like-it")
    await until("it can be asked", 10) { !list.run.isRunning && !whole.run.isRunning && !none.run.isRunning }
    say((list.said() + whole.said() + none.said()).split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    check("what fails first", list.said().hasPrefix("failed") && list.said().contains("passed") && list.run.terminationStatus == 0)
    check("all of one, in pictures", pictures(whole.said()).count >= 2 && there(pictures(whole.said())) && whole.said().contains("run again: peek nsh test fails.test.tsx"))
    check("one there is not", none.run.terminationStatus == 1)
    if let sheet = pictures(whole.said()).first(where: { $0.hasSuffix("sheet.png") }), let image = NSImage(contentsOfFile: sheet)?.cgImage(forProposedRect: nil, context: nil, hints: nil) { save(image, "agents-1-sheet") }

    // The person is asked.
    let first = ask("review", "counts", "-m", "数字现在够大吗？")
    guard await until("it is in the corner", 10, { stage.tiles.contains { $0.model.phase == .asks("数字现在够大吗？") && $0.hasPicture } && stage.isStill }) else { return say(first.said()) }
    await until("alone, once the test has gone", 6) { stage.tiles.count == 1 }
    await wait(0.4)
    await picture("agents-2-asks", stage.tiles[0].panel)
    // It says it again; that is no second one.
    await wait(3.4)
    check("once", stage.tiles.count == 1 && history.reviews.count == 1, "\(stage.tiles.count), \(history.reviews.count)")
    await click(stage.tiles[0])
    guard await until("a click opens it", 3, { history.review?.question == "数字现在够大吗？" }), let window = peek.windows.window, let page = history.replay else { return }
    await until("the picture goes meanwhile", 2) { stage.tiles.isEmpty }
    await wait(0.6)
    await picture("agents-3-review", window)
    window.close()
    await until("not answered, it is back", 3) { stage.tiles.first?.hasPicture == true && stage.isStill }
    await click(stage.tiles[0])
    guard await until("and open again", 3, { history.review != nil && history.replay !== page }), let again = history.replay else { return }
    again.put(Drawing(shape: .box(CGRect(x: 0.3, y: 0.1, width: 0.4, height: 0.2))))
    again.put(Drawing(shape: .words(CGPoint(x: 0.3, y: 0.35), "再大一点")))
    check("it waits", first.run.isRunning)
    await wait(0.4)
    await picture("agents-4-marked", peek.windows.window!)
    history.answer()
    await until("the answer is there", 3) { !first.run.isRunning }
    say(first.said().split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    check("with what was drawn", first.run.terminationStatus == 0 && first.said().contains("再大一点") && !pictures(first.said()).isEmpty && there(pictures(first.said())))
    check("and asked no more", history.reviews.isEmpty && history.review == nil)
    peek.windows.window?.close()

    let fine = ask("review", "counts")
    await until("another", 10) { stage.tiles.first?.hasPicture == true && stage.isStill }
    await click(stage.tiles[0])
    await until("open", 3) { history.review != nil }
    again.stop()
    history.replay?.drawings = [:]
    history.answer()
    await until("all is well", 3) { !fine.run.isRunning && fine.said().contains("没有问题") }
    peek.windows.window?.close()

    let its = { (run: Process) in peek.sessions.all.first { $0.run == run.processIdentifier }.flatMap { stage[$0.id] } }
    let shut = ask("review", "counts")
    await until("a third", 10) { its(shut.run)?.hasPicture == true }
    if let tile = its(shut.run) { stage.close?(tile.id) }
    await until("closed, that is no yes", 3) { !shut.run.isRunning && shut.said().contains("不要当成同意") }

    let gone = ask("review", "counts")
    await until("a last one", 10) { its(gone.run)?.hasPicture == true }
    gone.run.terminate()
    await until("nobody waits, nobody is asked", 3) { stage.tiles.isEmpty && history.reviews.isEmpty }
    let left = (try? FileManager.default.contentsOfDirectory(atPath: peek.wire.folder.appending(path: "asks").path)) ?? []
    check("nothing is left", left.isEmpty, "\(left)")
}

/// While the display sleeps the window server has no pictures of windows:
/// what a test looked like is recorded all the same.
func asleep() async {
    let stage = peek.stage
    var last: [CGImage] = []
    for blind in [false, true] {
        if blind { setenv("PEEK_BLIND", "1", 1) }
        let run = test("fails")
        unsetenv("PEEK_BLIND")
        guard await until("a test fails", 20, { !run.isRunning && stage.tiles.first.map { peek.record($0.id) != nil } == true }) else { return }
        guard let record = peek.records.all().first else { return check("a record", false) }
        let reel = Reel(record.folder), pictures = reel.times.indices.compactMap { reel.image($0) }
        say("  \(pictures.count) pictures, \(pictures.last.map { "\($0.width) × \($0.height)" } ?? "-"), at \(reel.times.map { Int($0 - record.about.start) }) of \(Int((record.about.end ?? 0) - record.about.start)) ms")
        check("how it went", pictures.count >= 2)
        if let image = pictures.last {
            last.append(image)
            save(image, blind ? "asleep-2-drawn" : "asleep-1-server")
        }
        stage.close?(stage.tiles[0].id)
        await until("put away", 3) { stage.tiles.isEmpty }
    }
    guard last.count == 2, let a = Look(last[0]), let b = Look(last[1]) else { return check("two looks", false) }
    check("they look the same", a.width == b.width && a.height == b.height && b.changed(from: a).count < a.cells.count / 3 / 100, "\(b.changed(from: a).count)")
}

/// The window with all recordings: found, kept, removed and brought back.
func history() async {
    let records = peek.records, now = Recording.now, day = 86_400_000.0
    // Runs of a counter, in two projects.
    func add(_ title: String, ago: Double, _ counts: [Int], why: String? = nil) {
        var about = Record.About(title: title, key: title, start: now - ago)
        (about.end, about.passed, about.why) = (now - ago + Double(counts.count) * 500, why == nil, why)
        guard let record = records.begin(about, run: 1) else { return check("a record", false) }
        for (i, count) in counts.enumerated() {
            guard let image = counter(count), let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { continue }
            try? data.write(to: record.folder.appending(path: "\(Int(about.start) + i * 500).jpg"))
        }
    }
    add("shop · cart", ago: 3 * day, [0, 1, 2, 3, 4])
    add("shop · cart", ago: 2 * day, [0, 1, 2, 3, 4])
    add("shop · cart", ago: 60000, [0, 1, 2, 7], why: "expected 3 to be 7")
    add("shop · sign-in", ago: 50000, [0, 1])
    add("notes · find", ago: day, [2, 4, 6])
    add("notes · write", ago: day / 2, [5, 4, 3], why: "`id:save` showing never happened in 5000 ms; on screen: [\"5\", \"4\"]")
    await records.tidy(begun: .now)
    let history = peek.history
    peek.windows.open()
    guard await until("it opens", 3, { history.isLoaded }), let window = peek.windows.window else { return }
    check("the projects, and what is open in each", history.projects == [.init(id: "shop", open: 1), .init(id: "notes", open: 1)], "\(history.projects)")
    check("what is open first", history.cards.open.map(\.name) == ["cart", "write"] && history.cards.others.map(\.name) == ["sign-in", "find"], "\(history.cards)")
    await wait(0.8)
    await picture("history-1-cards", window)

    func key(_ code: UInt16, _ letter: String) {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
            window.sendEvent(event)
        }
    }
    let (left, right, down, up) = ((UInt16(123), "\u{F702}"), (UInt16(124), "\u{F703}"), (UInt16(125), "\u{F701}"), (UInt16(126), "\u{F700}"))
    check("cards in a row", history.columns >= 2, "\(history.columns)")
    key(right.0, right.1)
    key(right.0, right.1)
    check("arrows go over the cards", history.chosen.map(\.name) == ["write"], "\(history.chosen.map(\.name))")
    key(down.0, down.1)
    key(up.0, up.1)
    key(left.0, left.1)
    check("and over the rows", history.chosen.map(\.name) == ["cart"], "\(history.chosen.map(\.name))")
    key(36, "\r")
    guard let page = history.replay else { return check("return opens one", false) }
    check("return opens one, how it ended", history.test?.name == "cart" && page.time == page.clip.length && page.record.about.why != nil)
    await until("its key pictures", 4) { page.moments.count == 4 }
    await until("beside the last that passed", 5) { page.comparison != nil }
    await wait(0.4)
    await picture("history-2-page", window)
    key(left.0, left.1)
    check("an arrow goes to the key picture before", page.frame == 2 && page.moment == 2, "\(page.frame)")
    key(49, " ")
    check("space plays", page.isPlaying)
    key(right.0, right.1)
    check("and stops", !page.isPlaying && page.frame == 3)
    page.compare()
    check("from where they part", page.places.isEmpty == false)
    key(down.0, down.1)
    check("the next test, without going back", history.test?.name == "write" && Reason.short(history.run?.about.why ?? "") == "没等到 id:save", Reason.short(history.run?.about.why ?? ""))
    key(up.0, up.1)
    await until("still beside each other", 5) { history.replay?.compares == true }
    history.replay?.compare()
    history.replay?.put(Drawing(shape: .box(CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.3))))
    history.replay?.put(Drawing(shape: .words(CGPoint(x: 0.1, y: 0.5), "7?")))
    let board = NSPasteboard(name: .init("peek.e2e.picture.\(getpid())"))
    history.replay?.copyPicture(to: board)
    check("a picture to paste", (board.readObjects(forClasses: [NSImage.self]) as? [NSImage])?.first?.representations.first?.pixelsWide == 720)
    board.releaseGlobally()
    key(51, "\u{7F}")
    check("⌫ takes what was drawn last, not the run", history.replay?.drawings.values.first?.count == 1 && history.test?.runs.count == 3)
    key(down.0, down.1)
    key(up.0, up.1)
    check("what is drawn is there again", history.replay?.drawings.values.first?.count == 1)
    key(53, "\u{1B}")
    check("back to the cards", history.replay == nil && history.page == nil)

    if let test = history.tests.first(where: { $0.name == "cart" }) {
        history.keep([test.runs[1]], true)
        check("kept", history.tests.first { $0.name == "cart" }?.isKept == true)
        history.settle([test.last], true)
        check("resolved, it is not open", history.cards.open.map(\.name) == ["write"] && history.projects.first?.open == 0)
        history.undo.undo()
        check("and is again", history.cards.open.map(\.name) == ["cart", "write"])
    }
    history.project = "notes"
    check("one project", history.cards.open.map(\.name) == ["write"] && history.cards.others.map(\.name) == ["find"])
    history.search = "nothing like it"
    check("nothing found", history.cards.open.isEmpty && history.cards.others.isEmpty)
    history.search = "FIND"
    check("found", history.cards.others.map(\.name) == ["find"])
    history.search = ""
    history.project = nil
    history.picked = Set(history.tests.filter { ["cart", "find"].contains($0.name) }.map(\.id))
    key(51, "\u{7F}")
    check("two removed", history.tests.count == 2, "\(history.tests.map(\.name))")
    history.undo.undo()
    check("and back", history.tests.count == 4 && history.tests.first { $0.name == "cart" }?.runs.count == 3)

    // In a home of its own, not the person's.
    let home = FileManager.default.temporaryDirectory.appending(path: "peek-home-\(getpid())")
    try? FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
    (peek.settings.home, peek.settings.command) = (home, URL(filePath: command))
    let skill = home.appending(path: ".claude/skills/peek/SKILL.md")
    peek.settings.teaches = true
    check("agents have the skill", peek.settings.teaches && peek.settings.trouble == nil && (try? String(contentsOf: skill, encoding: .utf8))?.contains("peek review") == true, peek.settings.trouble?.why ?? "")
    peek.settings.teaches = false
    check("and have it no more", !peek.settings.teaches && !FileManager.default.fileExists(atPath: skill.path))
    let bin = home.appending(path: "it's a bin"), typed = { peek.settings.shell.there?.deletingLastPathComponent().lastPathComponent }
    peek.settings.shell.common = bin
    let before = typed()
    await peek.settings.setTypes(true)
    let link = bin.appending(path: "peek").path
    check("it can be typed", (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == command && FileManager.default.isExecutableFile(atPath: link) && peek.settings.types && peek.settings.trouble == nil, peek.settings.trouble?.why ?? "")
    await peek.settings.setTypes(false)
    check("another peek is left alone", FileManager.default.fileExists(atPath: link))
    let app = home.appending(path: "Peek.app/Contents/Helpers")
    try? FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try? FileManager.default.copyItem(at: URL(filePath: command), to: app.appending(path: "peek"))
    peek.settings.command = app.appending(path: "peek")
    await peek.settings.setTypes(true)
    await peek.settings.setTypes(false)
    check("its own goes", !FileManager.default.fileExists(atPath: link) && typed() == before)
    peek.settings.command = URL(filePath: "/Volumes/Peek/Peek.app/Contents/Helpers/peek")
    await peek.settings.setTypes(true)
    check("not from the disk it came on", peek.settings.trouble?.what == text("type-elsewhere") && !FileManager.default.fileExists(atPath: link))
    peek.settings.trouble = nil
    try? FileManager.default.removeItem(at: home)

    peek.windows.openSettings()
    peek.settings.days = 7
    peek.stage.setSize(260)
    await wait(0.4)
    history.clear()
    check("all but the kept one is gone", history.tests.map(\.name) == ["cart"] && history.tests.first?.runs.count == 1)
    check("menus", peek.windows.menu().items.compactMap(\.submenu).count == 5)
    window.close()
    peek.windows.settingsWindow?.close()
    check("closed", !peek.windows.isOpen && history.replay == nil)
}

private func counter(_ count: Int) -> CGImage? {
    let view = VStack(spacing: 14) {
        Text("Cart").font(.system(size: 22, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
        Text("\(count)").font(.system(size: 64, weight: .bold)).frame(maxWidth: .infinity, minHeight: 110).background(.white, in: .rect(cornerRadius: 16))
        Text("Pay").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 40).background(.blue, in: .capsule)
    }
    .foregroundStyle(.black).padding(24).frame(width: 360, height: 280).background(Color(white: 0.95))
    let drawn = ImageRenderer(content: view)
    drawn.scale = 2
    return drawn.cgImage
}

/// The window with all recordings, on a copy of real ones: PEEK_RECORDS.
func browse() async {
    guard let from = ProcessInfo.processInfo.environment["PEEK_RECORDS"] else { return say("- no recordings to look at") }
    try? FileManager.default.removeItem(at: peek.records.folder)
    try? FileManager.default.copyItem(at: URL(filePath: from), to: peek.records.folder)
    let began = Date.now
    await peek.records.tidy(begun: .now)
    say("  put in order in \(-began.timeIntervalSinceNow) s")
    let history = peek.history
    peek.windows.open()
    guard await until("it opens", 3, { history.isLoaded }), let window = peek.windows.window else { return }
    say("  \(history.projects.map { "\($0.id) \($0.open)" }), \(history.tests.count) tests")
    await wait(1.5)
    await picture("browse-1", window)
    for (i, name) in ["send", "island", "node"].enumerated() {
        guard let test = history.tests.first(where: { $0.name == name }) else { continue }
        let run = test.runs.last { $0.about.passed == false } ?? test.last
        history.show(test)
        history.show(run)
        let began = Date.now
        await until("its key pictures", 8) { history.replay?.moments.isEmpty == false }
        say("  \(name): \(history.replay?.moments.count ?? 0) of \(history.replay?.clip.frames.count ?? 0) in \(-began.timeIntervalSinceNow) s; \(run.about.why.map(Reason.short) ?? "")")
        if i == 1 { window.appearance = NSAppearance(named: .darkAqua) }
        await wait(0.8)
        await picture("browse-\(i + 2)-\(name)", window)
        window.appearance = nil
    }
    window.close()
}

/// Pictures for the docs: website/shots/run.sh.
func shots() async {
    let stage = peek.stage, history = peek.history
    func tea(_ name: String) -> (run: Process, said: () -> String) { ask("node", "\(name).test.mjs") }
    func ends(_ all: [Process]) async { await until("they end", 40) { all.allSatisfy { !$0.isRunning } } }
    let first = tea("checkout")
    guard await until("one runs", 15, { stage.tiles.first?.isShown == true }) else { return say(first.said()) }
    await wait(5)
    stage.hover(stage.tiles[0], true)
    await wait(0.5)
    await picture("tile", stage.tiles[0].panel)
    stage.hover(stage.tiles[0], false)
    let more = ["checkout-phone", "dark"].map(tea)
    await ends([first.run] + more.map(\.run))
    await ends(["checkout-android", "coupon"].map(tea).map(\.run))
    await until("all gone", 8) { stage.tiles.isEmpty }
    setenv("TEA_BROKEN", "1", 1)
    let bad = tea("checkout")
    await ends([bad.run])
    unsetenv("TEA_BROKEN")
    say(bad.said())
    guard await until("it stays", 8, { stage.tiles.first.map { peek.record($0.id) != nil && stage.isStill } == true }) else { return }
    await wait(0.6)
    await picture("failed", stage.tiles[0].panel)
    let whole = ask("show", "checkout")
    await ends([whole.run])
    say(ask("show").said() + whole.said())
    if let sheet = whole.said().firstMatch(of: /\/\S+sheet\.png/), let image = NSImage(contentsOfFile: String(sheet.0))?.cgImage(forProposedRect: nil, context: nil, hints: nil) { save(image, "sheet") }

    peek.windows.open()
    guard await until("it opens", 3, { history.isLoaded && history.tests.count == 5 }), let window = peek.windows.window else { return }
    await wait(1)
    await picture("cards", window)
    await click(stage.tiles[0])
    guard await until("a click opens it", 3, { history.replay != nil }), let page = history.replay else { return }
    await until("beside the last that passed", 10) { page.comparison != nil && !page.moments.isEmpty }
    await wait(0.6)
    await picture("page", window)
    page.compare()
    await wait(0.6)
    await picture("compare", window)
    page.compare()
    await wait(0.4)
    let marks = [Drawing(shape: .box(CGRect(x: 0.66, y: 0.52, width: 0.31, height: 0.11))), Drawing(shape: .arrow(CGPoint(x: 0.48, y: 0.4), CGPoint(x: 0.645, y: 0.53))), Drawing(shape: .words(CGPoint(x: 0.36, y: 0.37), "多减了十倍"))]
    marks.forEach(page.put)
    await wait(0.4)
    await picture("marked", window)
    window.close()

    let asks = ask("review", "checkout-phone", "-m", "优惠这样写清楚吗？")
    await until("it asks", 10) { stage.tiles.contains { $0.model.phase == .asks("优惠这样写清楚吗？") && $0.hasPicture } && stage.isStill }
    await wait(0.5)
    if let tile = stage.tiles.first(where: { $0.model.phase == .asks("优惠这样写清楚吗？") }) {
        await picture("asks", tile.panel)
        await click(tile)
        await until("open", 3) { history.review != nil }
        await wait(0.8)
        if let window = peek.windows.window { await picture("review", window) }
    }
    asks.run.terminate()
    peek.windows.window?.close()
    let before = Set(NSApp.windows)
    peek.settings.home = FileManager.default.temporaryDirectory
    peek.windows.openSettings()
    await wait(0.6)
    if let window = NSApp.windows.first(where: { !before.contains($0) && $0.isVisible }) { await picture("settings", window); window.close() }
    history.remove(history.tests.flatMap(\.runs))
    peek.windows.open()
    await wait(0.8)
    if let window = peek.windows.window { await picture("start", window) }
    peek.windows.window?.close()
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
