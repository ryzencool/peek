import AppKit
import Carbon.HIToolbox

@testable import PeekKit

/// Each runs by itself, with sockets of its own: scripts/e2e.sh runs them
/// side by side.
let scenarios: [(String, () async -> Void)] = [("one", one), ("many", many), ("failure", failure), ("recorded", withoutHelper), ("look", look), ("motion", motion), ("tabs", tabs), ("front", front)]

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
    for (name, run) in scenarios where only == name || only == nil && !["look", "motion", "tabs", "front"].contains(name) { await run() }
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
    await wait(0.4)
    await picture("4-front", tile.panel)
    await click(tile)
    await until("back behind", 2) { peek.sessions.all.first?.front == false && !tile.model.front }
    if await !until("the picture is back", 2, { stage.isStill && !tile.flying }) { say("    still \(stage.isStill), flying \(tile.flying), rect \(tile.rect), alpha \(tile.alpha), squeeze \(tile.squeeze)") }
    await wait(0.3)
    await picture("5-back", tile.panel)

    await until("the test passes, through all of it", 12) { peek.sessions.all.first?.phase == .passed }
    await wait(0.6)
    await picture("6-passed", tile.panel)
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
    await until("it fails again", 10) { if case .failed = tile.model.phase { true } else { false } }
    again.waitUntilExit()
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
