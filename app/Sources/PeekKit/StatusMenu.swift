import AppKit
import ServiceManagement

/// Peek in the menu bar.
final class StatusMenu: NSObject, NSMenuDelegate {
    private unowned let peek: Peek
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var shows = ""

    init(_ peek: Peek) {
        self.peek = peek
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        update()
    }

    func update() {
        let all = peek.sessions.all
        let failed = all.contains { if case .failed = $0.phase { true } else { false } }
        let now = failed ? "failed" : all.contains { $0.phase == .running } ? "running" : "idle"
        guard now != shows else { return }
        shows = now
        let image = NSImage(systemSymbolName: now == "idle" ? "pip" : "pip.fill", accessibilityDescription: "Peek")
        item.button?.image = failed
            ? image?.withSymbolConfiguration(.init(paletteColors: [.systemRed, .labelColor])) : image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let main = peek.sessions.main?.id
        for session in peek.sessions.all {
            let item = add(menu, session.title) { [peek] in peek.pressed(session.id) }
            item.image = Self.image(session.phase, front: session.front)
            if session.phase == .running, session.source == nil { item.isEnabled = false }
            if session.id == main, item.isEnabled { shortcut(item) }
        }
        if !peek.sessions.all.isEmpty { menu.addItem(.separator()) }
        add(menu, text(peek.isHidden ? "show" : "hide")) { [peek] in peek.isHidden.toggle() }
        let apps = NSMenuItem(title: text("watch"), action: nil, keyEquivalent: "")
        let list = NSMenu()
        for device in peek.allDevices {
            let item = add(list, device.name) { [peek] in peek.watch(device) }
            item.image = NSImage(systemSymbolName: device.kind == .page ? "globe" : "iphone", accessibilityDescription: nil)
        }
        if !peek.allDevices.isEmpty { list.addItem(.separator()) }
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
        for app in running {
            let title = app.localizedName ?? ""
            let item = add(list, title) { [peek] in peek.watch(app.processIdentifier, title) }
            let icon = app.icon?.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
        apps.submenu = list
        menu.addItem(apps)
        let last = peek.records.all().prefix(12)
        if !last.isEmpty {
            let recent = NSMenuItem(title: text("recent"), action: nil, keyEquivalent: "")
            let list = NSMenu()
            for record in last {
                add(list, record.about.title) { [peek] in peek.replay(record) }.image = Self.image(record.about.passed == true ? .passed : .failed(nil))
            }
            recent.submenu = list
            menu.addItem(recent)
        }
        menu.addItem(.separator())
        add(menu, text("record")) { [peek] in peek.isRecording.toggle() }.state = peek.isRecording ? .on : .off
        let login = add(menu, text("login")) {
            let service = SMAppService.mainApp
            try? service.status == .enabled ? service.unregister() : service.register()
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let quit = add(menu, text("quit")) { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
    }

    /// A click with the other button on a picture.
    func menu(for id: Int) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let session = peek.sessions[id], let tile = peek.stage[id] else { return menu }
        if tile.model.comes {
            shortcut(add(menu, text(session.front ? "back" : "front")) { [peek] in peek.pressed(id) })
        }
        if tile.model.acts.contains(.hold) { add(menu, text(tile.model.held ? "go" : "hold")) { [peek] in peek.hold(id) } }
        if tile.model.acts.contains(.replay) { add(menu, text("replay")) { [peek] in peek.replay(id) } }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        for (name, size) in [("small", 200.0), ("medium", Layout.size), ("large", 400.0)] {
            let item = add(menu, text(name)) { [peek] in peek.stage.setSize(size) }
            item.state = abs(peek.stage.size - size) < 1 ? .on : .off
        }
        menu.addItem(.separator())
        add(menu, text("hide")) { [peek] in peek.isHidden = true }
        add(menu, text("close")) { [peek] in peek.stage.close?(id) }
        return menu
    }

    private func shortcut(_ item: NSMenuItem) {
        item.keyEquivalent = "p"
        item.keyEquivalentModifierMask = [.control, .option]
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let action = Action(action)
        let item = NSMenuItem(title: title, action: #selector(Action.act), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        menu.addItem(item)
        return item
    }

    private static func image(_ phase: Session.Phase, front: Bool = false) -> NSImage? {
        let (name, color): (String, NSColor) =
            switch phase {
            case .running: (front ? "pip.exit" : "circle.fill", .systemBlue)
            case .passed: ("checkmark.circle.fill", .systemGreen)
            case .failed: ("xmark.circle.fill", .systemRed)
            }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: name.contains("mark") ? [.white, color] : [color]))
    }
}

/// What an item does; it keeps it.
private final class Action: NSObject {
    private let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }

    @objc func act() { run() }
}
