import AppKit

/// The simulators of this Mac, whoever drives them: their screens are the
/// memory they draw to, shown without a copy. Touches go by way of Argent,
/// where it is there.
final class Simulators: DeviceTool {
    var told: (([Device], [Uses.Use]) -> Void)?
    private let argent: Argent
    private let service = SimulatorService()
    private var loop: Task<Void, Never>?

    init(argent: Argent) {
        self.argent = argent
    }

    func start() {
        loop = loop ?? Task { [weak self] in
            while !Task.isCancelled {
                guard let service = self?.service else { return }
                let devices = await service.booted()
                self?.told?(devices, [])
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func screen(of id: String) -> DeviceScreen {
        SimulatorScreen(id: id, service: service, finger: ArgentTouch(id: id, argent: argent))
    }
}

final class SimulatorScreen: DeviceScreen {
    let id: String
    var source: Source { .device(id) }
    var show: ((Picture) -> Void)?
    var stopped: (() -> Void)?

    private let service: SimulatorService
    private let finger: ArgentTouch
    private var panels: Panels?
    /// The one shown last: where touches go.
    private var turn = Turn.none
    private var panel: Int?

    init(id: String, service: SimulatorService, finger: ArgentTouch) {
        self.id = id
        self.service = service
        self.finger = finger
    }

    func start(width: Double, rate: Int32) {
        guard panels == nil else { return }
        panels = Panels(service, id) { [weak self] shown in
            guard let self, self.panels != nil else { return }
            self.turn = shown.turn
            self.panel = shown.isOneOfMany ? shown.id : nil
            self.show?(Picture(live: shown.surface, turn: shown.turn))
        }
    }

    func stop() {
        panels?.stop()
        panels = nil
        finger.stop()
    }

    func take() { finger.open() }

    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool) {
        finger.touch(move, turn.onScreen(point), edge: fromEdge ? turn.lowerEdge : nil, panel: panel)
    }

    func key(_ key: Key, down: Bool) { finger.key(key, down: down) }
}

// MARK: CoreSimulator

// Not public, so by the names they answer to.
@objc private nonisolated protocol SimContext {
    @objc(sharedServiceContextForDeveloperDir:error:)
    func shared(developer: NSString, error: UnsafeMutableRawPointer?) -> AnyObject?
    @objc(defaultDeviceSetWithError:) func devices(error: UnsafeMutableRawPointer?) -> AnyObject?
}

@objc private nonisolated protocol SimPort {
    @objc optional var io: AnyObject? { get }
    @objc optional var ioPorts: [AnyObject]? { get }
    @objc optional var descriptor: AnyObject? { get }
}

@objc private nonisolated protocol SimPanel {
    @objc var framebufferSurface: IOSurface? { get }
    @objc var screenProperties: AnyObject? { get }
    @objc(registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:)
    func register(
        _ id: NSUUID, _ queue: DispatchQueue, _ frame: @escaping @convention(block) () -> Void,
        _ surfaces: @escaping @convention(block) (AnyObject?, AnyObject?) -> Void,
        _ properties: @escaping @convention(block) (AnyObject?) -> Void)
    @objc(unregisterScreenCallbacksWithUUID:) func unregister(_ id: NSUUID)
}

@objc private nonisolated protocol SimPanelProperties {
    @objc var screenID: UInt32 { get }
    @objc var uiOrientation: UInt32 { get }
}

private nonisolated func answers(_ object: AnyObject?, _ name: String) -> Bool {
    object?.responds(to: Selector((name))) == true
}

/// The system's service for simulators, asked away from the main thread.
nonisolated final class SimulatorService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "peek.simulators")
    private var set: NSObject?

    /// Nothing is asked, and no service started, while no simulator runs.
    func booted() async -> [Device] {
        await withCheckedContinuation { done in
            queue.async {
                guard Processes.all().contains(where: { Processes.name($0) == "launchd_sim" }) else { return done.resume(returning: []) }
                done.resume(returning: self.devices().compactMap { device in
                    guard let id = (device.value(forKey: "UDID") as? NSUUID)?.uuidString else { return nil }
                    return Device(id: id, name: device.value(forKey: "name") as? String ?? id, kind: .ios)
                })
            }
        }
    }

    private func devices() -> [NSObject] {
        if set == nil {
            guard dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_LAZY) != nil,
                let kind = NSClassFromString("SimServiceContext") as AnyObject?,
                answers(kind, "sharedServiceContextForDeveloperDir:error:")
            else { return [] }
            let context = unsafeBitCast(kind, to: SimContext.self).shared(developer: Self.developer as NSString, error: nil)
            guard let context, answers(context, "defaultDeviceSetWithError:") else { return [] }
            set = unsafeBitCast(context, to: SimContext.self).devices(error: nil) as? NSObject
        }
        guard let set, answers(set, "devices") else { return [] }
        return (set.value(forKey: "devices") as? [NSObject] ?? []).filter { ($0.value(forKey: "state") as? Int) == 3 }
    }

    /// The Xcode in use.
    private static var developer: String {
        ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
            ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
            ?? "/Applications/Xcode.app/Contents/Developer"
    }

    /// The panels of that device that have a picture: one, or two for one
    /// that folds.
    fileprivate func panels(_ id: String, _ use: @escaping @Sendable ([AnyObject]) -> Void) {
        queue.async {
            let device = self.devices().first { ($0.value(forKey: "UDID") as? NSUUID)?.uuidString == id }
            guard let device, answers(device, "io"), let io = unsafeBitCast(device, to: SimPort.self).io ?? nil, answers(io, "ioPorts")
            else { return use([]) }
            let ports = (unsafeBitCast(io, to: SimPort.self).ioPorts ?? nil) ?? []
            use(ports.compactMap { port in
                guard answers(port, "descriptor"), let panel = unsafeBitCast(port, to: SimPort.self).descriptor ?? nil,
                    answers(panel, "framebufferSurface"), answers(panel, "screenProperties"),
                    answers(panel, "registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:"),
                    unsafeBitCast(panel, to: SimPanel.self).framebufferSurface != nil
                else { return nil }
                return panel
            })
        }
    }
}

/// A simulator's panels, and the picture of the one it draws on.
private nonisolated final class Panels: @unchecked Sendable {
    struct Shown: @unchecked Sendable {
        let id: Int
        let surface: IOSurface
        let turn: Turn
        let isOneOfMany: Bool
    }

    private struct Panel {
        let object: AnyObject
        let key = NSUUID()
        var id = 0
        var surface: IOSurface?
        var turn = Turn.none
    }

    private let queue = DispatchQueue(label: "peek.panels", qos: .userInteractive)
    private let service: SimulatorService
    private let device: String
    private let show: @MainActor (Shown) -> Void
    private var panels: [Panel] = []
    private var current = 0
    private var over = false
    /// The last picture has not been taken yet: another waits for that.
    private var isOut = false, isDue = false

    init(_ service: SimulatorService, _ device: String, _ show: @escaping @MainActor (Shown) -> Void) {
        self.service = service
        self.device = device
        self.show = show
        find()
    }

    /// One that has just started has no picture yet.
    private func find() {
        service.panels(device) { [weak self] found in
            guard let self else { return }
            nonisolated(unsafe) let found = found
            self.queue.async {
                guard !self.over else { return }
                guard !found.isEmpty else {
                    return self.queue.asyncAfter(deadline: .now() + 0.5) { if !self.over { self.find() } }
                }
                self.panels = found.map { Panel(object: $0) }
                for i in self.panels.indices { self.watch(i) }
                // The one that was drawn on most, until one is drawn on.
                self.current = self.panels.indices.max { self.panels[$0].surface?.seed ?? 0 < self.panels[$1].surface?.seed ?? 0 } ?? 0
                self.tell()
            }
        }
    }

    private func watch(_ i: Int) {
        let panel = unsafeBitCast(panels[i].object, to: SimPanel.self)
        read(i, panel.screenProperties)
        panels[i].surface = panel.framebufferSurface
        panel.register(panels[i].key, queue) { [weak self] in
            guard let self, !self.over else { return }
            self.current = i
            self.tell()
        } _: { [weak self] _, _ in
            guard let self, !self.over else { return }
            self.panels[i].surface = unsafeBitCast(self.panels[i].object, to: SimPanel.self).framebufferSurface
            if self.current == i { self.tell() }
        } _: { [weak self] properties in
            guard let self, !self.over else { return }
            self.read(i, properties)
            if self.current == i { self.tell() }
        }
    }

    private func read(_ i: Int, _ properties: AnyObject?) {
        guard let properties, answers(properties, "uiOrientation"), answers(properties, "screenID") else { return }
        let p = unsafeBitCast(properties, to: SimPanelProperties.self)
        panels[i].id = Int(p.screenID)
        panels[i].turn = Turn(interface: p.uiOrientation)
    }

    private func tell() {
        guard !isOut else { return isDue = true }
        guard let surface = panels[current].surface else { return }
        isOut = true
        let shown = Shown(id: panels[current].id, surface: surface, turn: panels[current].turn, isOneOfMany: panels.count > 1)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.show(shown) }
            self.queue.async {
                self.isOut = false
                if self.isDue, !self.over {
                    self.isDue = false
                    self.tell()
                }
            }
        }
    }

    func stop() {
        queue.async {
            self.over = true
            for panel in self.panels { unsafeBitCast(panel.object, to: SimPanel.self).unregister(panel.key) }
            self.panels = []
        }
    }
}
