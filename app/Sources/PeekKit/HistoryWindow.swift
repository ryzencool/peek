import AppKit
import SwiftUI

/// The windows Peek has as an app like any other: with a menu bar and a
/// place in the Dock, for as long as one of them is open.
final class HistoryWindow: NSObject, NSWindowDelegate {
    static let find = Notification.Name("peek.find")

    let history: History
    private let settings: Settings
    private let stage: Stage
    private(set) var window: NSWindow?
    private(set) var settingsWindow: NSWindow?
    var isOpen: Bool { window != nil || settingsWindow != nil }

    init(_ history: History, _ settings: Settings, _ stage: Stage) {
        (self.history, self.settings, self.stage) = (history, settings, stage)
    }

    /// With a run: at once where it ended.
    func open(_ record: Record? = nil) {
        if let record {
            history.reload()
            if let test = history.tests.first(where: { $0.id == record.about.key }) {
                history.project = nil
                history.show(test)
                history.show(record)
            }
        } else {
            history.load()
        }
        let window = window ?? make()
        self.window = window
        show(window)
    }

    func openSettings() {
        history.load()
        let window = settingsWindow ?? {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings, history: history, stage: stage)))
            new.styleMask = [.titled, .closable]
            new.title = text("settings")
            new.isReleasedWhenClosed = false
            new.delegate = self
            new.center()
            return new
        }()
        settingsWindow = window
        show(window)
    }

    private func make() -> NSWindow {
        let host = NSHostingController(rootView: HistoryView(model: history, settings: settings) { [weak self] in self?.openSettings() })
        host.sceneBridgingOptions = .all
        host.sizingOptions = []
        let new = Window(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        new.history = history
        new.contentViewController = host
        new.toolbarStyle = .unified
        new.isReleasedWhenClosed = false
        new.delegate = self
        new.setContentSize(NSSize(width: 1080, height: 720))
        new.contentMinSize = NSSize(width: 640, height: 420)
        new.center()
        if !FloatingPanel.hidden { new.setFrameAutosaveName("history") }
        return new
    }

    private func show(_ window: NSWindow) {
        // Its keys are for the window, until a field is clicked.
        defer {
            window.makeFirstResponder(nil)
            Task { window.makeFirstResponder(nil) }
        }
        // Peek's own tests: where nobody sees it.
        guard !FloatingPanel.hidden else {
            window.level = NSWindow.Level(Int(CGWindowLevelForKey(.minimumWindow)) + 2)
            return window.orderFrontRegardless()
        }
        NSApp.setActivationPolicy(.regular)
        if NSApp.mainMenu == nil { NSApp.mainMenu = menu() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow == window {
            history.end()
            window?.contentViewController = nil
            window = nil
        } else {
            settingsWindow = nil
        }
        if !isOpen, !FloatingPanel.hidden { NSApp.setActivationPolicy(.accessory) }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { history.undo }

    // MARK: Its keys

    /// They are the window's wherever the focus is, but for a field being
    /// written in.
    private final class Window: NSWindow {
        weak var history: History?
        override var canBecomeKey: Bool { !Front.isLeft }

        override func sendEvent(_ event: NSEvent) {
            // A click beside a field is the end of writing in it.
            if event.type == .leftMouseDown, let field = firstResponder as? NSText,
                !field.convert(field.visibleRect, to: nil).insetBy(dx: -14, dy: -14).contains(event.locationInWindow) { makeFirstResponder(nil) }
            guard event.type == .keyDown, let history else { return super.sendEvent(event) }
            if firstResponder is NSText {
                // Out of the field first; what is written there stays.
                if event.keyCode == 53, history.page != nil { makeFirstResponder(nil) } else { super.sendEvent(event) }
                return
            }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return super.sendEvent(event) }
            let replay = history.replay
            switch (event.keyCode, replay) {
            case (53, .some): history.close()
            case (49, let replay?): if !event.isARepeat { replay.toggle() }
            case (123, let replay?): replay.step(-1)
            case (124, let replay?): replay.step(1)
            case (125, .some): history.turn(1)
            case (126, .some): history.turn(-1)
            case (53, nil): history.picked = []
            case (36, nil), (76, nil), (49, nil): if let test = history.chosen.first { history.show(test) }
            case (123, nil): history.move(-1, 0)
            case (124, nil): history.move(1, 0)
            case (125, nil): history.move(0, 1)
            case (126, nil): history.move(0, -1)
            case (51, _), (117, _): history.removeShown()
            default: super.sendEvent(event)
            }
        }

        @objc func copy(_ sender: Any?) { history?.replay?.copyPicture() }
        @objc func delete(_ sender: Any?) { history?.removeShown() }
    }

    // MARK: Its menus

    func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title), item = NSMenuItem()
            items.forEach(menu.addItem)
            item.submenu = menu
            bar.addItem(item)
        }
        func item(_ key: String, _ selector: Selector, _ letter: String = "", _ keys: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: text(key), action: selector, keyEquivalent: letter)
            item.keyEquivalentModifierMask = keys
            return item
        }
        func act(_ key: String, _ letter: String, _ keys: NSEvent.ModifierFlags = .command, when can: @escaping () -> Bool = { true }, _ run: @escaping () -> Void) -> NSMenuItem {
            let action = Action(run, can: can), item = NSMenuItem(title: text(key), action: #selector(Action.act), keyEquivalent: letter)
            item.keyEquivalentModifierMask = keys
            item.target = action
            item.representedObject = action
            return item
        }
        let history = history, replay = { history.replay != nil }
        add("Peek", [
            item("about", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            act("settings-menu", ",") { [weak self] in self?.openSettings() }, .separator(),
            item("hide-app", #selector(NSApplication.hide(_:)), "h"), .separator(),
            item("quit", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(text("file"), [item("close", #selector(NSWindow.performClose(_:)), "w")])
        add(text("edit"), [
            item("undo", Selector(("undo:")), "z"), item("redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("cut", #selector(NSText.cut(_:)), "x"), item("copy", #selector(NSText.copy(_:)), "c"),
            act("export", "c", [.command, .shift], when: replay) { history.replay?.copyFilm() },
            item("paste", #selector(NSText.paste(_:)), "v"), item("select-all", #selector(NSText.selectAll(_:)), "a"), .separator(),
            item("delete", #selector(NSText.delete(_:)), "\u{8}"), .separator(),
            act("find", "f") { NotificationCenter.default.post(name: Self.find, object: nil) },
        ])
        add(text("test"), [
            act("compare", "d", when: { history.replay?.comparison != nil }) { history.replay?.compare() },
            act("rerun", "r", when: { history.run.map(history.canRetry) ?? false }) { if let run = history.run { history.retry(run) } },
            act("keep", "k", when: { history.run?.about.isKept == false }) { if let run = history.run { history.keep([run], true) } }, .separator(),
            act("back-to-all", "[", when: replay) { history.close() },
        ])
        let windows = NSMenu(title: text("window")), last = NSMenuItem()
        windows.addItem(item("minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windows.addItem(item("zoom", #selector(NSWindow.performZoom(_:))))
        last.submenu = windows
        bar.addItem(last)
        NSApp.windowsMenu = windows
        return bar
    }
}
