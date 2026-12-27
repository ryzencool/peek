import AppKit

/// A device in front: its screen, large, for the person's own hands. It takes
/// the keyboard without taking the front from the app at work.
final class DeviceWindow {
    private(set) var session: Int?
    /// The person turned to something else.
    var left: (() -> Void)?

    private let panel = Panel(above: 1)
    private let view = DeviceView()
    private let shadow: Shadow
    private(set) var frame = CGRect.zero

    static let radius = 24.0

    init() {
        shadow = Shadow(under: panel)
        panel.contentView = view
        panel.hasShadow = false
        panel.left = { [weak self] in self?.left?() }
    }

    /// Its window, which the pictures' of the tests need.
    var window: NSPanel { panel }

    func open(_ id: Int, _ kind: Device.Kind, _ screen: DeviceScreen, _ content: Canvas.Content, at frame: CGRect) {
        session = id
        view.kind = kind
        view.screen = screen
        screen.take()
        view.picture.canvas.show(content)
        lay(frame)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        if !Front.isLeft { panel.makeKey() }
        panel.makeFirstResponder(view)
        shadow.lay(frame, radius: Self.radius, alpha: 1)
    }

    /// Turned or folded, its screen has another shape.
    func show(_ content: Canvas.Content, at frame: CGRect) {
        view.picture.canvas.show(content)
        if frame == self.frame { return view.picture.fit() }
        lay(frame)
        shadow.lay(frame, radius: Self.radius, alpha: 1)
    }

    private func lay(_ frame: CGRect) {
        self.frame = frame
        panel.setFrame(frame, display: false)
        view.picture.lay(CGRect(origin: .zero, size: frame.size), radius: Self.radius)
    }

    func close() {
        guard session != nil else { return }
        session = nil
        view.letGo()
        view.screen?.letGo()
        view.screen = nil
        shadow.remove()
        panel.orderOut(nil)
    }

    private final class Panel: FloatingPanel {
        var left: (() -> Void)?
        /// Never in Peek's own tests: what the person types would go here.
        override var canBecomeKey: Bool { !Front.isLeft }
        override func resignKey() {
            super.resignKey()
            left?()
        }
    }
}

/// The mouse is a finger on it, the keyboard the device's.
final class DeviceView: NSView {
    let picture = PictureView(frame: .zero)
    var screen: DeviceScreen?
    var kind = Device.Kind.ios

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(picture)
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// On the device's screen, from 0 to 1, y down; a finger that slides off
    /// it stays at its edge.
    private func place(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x / bounds.width, 0), 1), y: min(max(1 - p.y / bounds.height, 0), 1))
    }

    /// Where the finger is while it is down, and whether it came in from the
    /// lower edge, as it does to go home.
    private var finger: (at: CGPoint, fromEdge: Bool)?

    private func down(_ point: CGPoint) {
        letGoFinger()
        let fromEdge = kind == .ios && point.y > 0.985
        finger = (point, fromEdge)
        screen?.touch(.down, point, fromEdge: fromEdge)
    }

    private func move(_ point: CGPoint) {
        guard let last = finger, last.at != point else { return }
        finger?.at = point
        screen?.touch(.move, point, fromEdge: last.fromEdge)
    }

    private func letGoFinger() {
        guard let last = finger else { return }
        finger = nil
        screen?.touch(.up, last.at, fromEdge: last.fromEdge)
    }

    override func mouseDown(with event: NSEvent) { down(place(event)) }
    override func mouseDragged(with event: NSEvent) { move(place(event)) }
    override func mouseUp(with event: NSEvent) {
        move(place(event))
        letGoFinger()
    }

    /// Back, where a device has such a button.
    override func rightMouseDown(with event: NSEvent) {
        if kind == .android { screen?.back() }
    }

    /// Two fingers on the trackpad are one that drags on the device; how it
    /// glides on is up to the device.
    override func scrollWheel(with event: NSEvent) {
        if kind.isPage {
            screen?.wheel(place(event), -event.scrollingDeltaX, -event.scrollingDeltaY)
            return
        }
        switch event.phase {
        case .began: down(place(event))
        case .changed:
            guard let at = finger?.at else { return }
            move(CGPoint(
                x: min(max(at.x + event.scrollingDeltaX / bounds.width, 0.001), 0.999),
                y: min(max(at.y + event.scrollingDeltaY / bounds.height, 0.001), 0.999)))
        case .ended, .cancelled: letGoFinger()
        default: break
        }
    }

    // MARK: Keys

    private var held: [UInt16: Key] = [:]

    override func keyDown(with event: NSEvent) { press(event.keyCode, event.characters ?? "") }
    override func keyUp(with event: NSEvent) { release(event.keyCode) }

    override func flagsChanged(with event: NSEvent) {
        if held[event.keyCode] != nil { release(event.keyCode) } else { press(event.keyCode, "") }
    }

    /// The Mac tells of no key let go while ⌘ is held.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else { return false }
        press(event.keyCode, event.characters ?? "")
        release(event.keyCode)
        return true
    }

    private func press(_ code: UInt16, _ characters: String) {
        let key = Key(code: code, characters: characters)
        held[code] = key
        screen?.key(key, down: true)
    }

    private func release(_ code: UInt16) {
        if let key = held.removeValue(forKey: code) { screen?.key(key, down: false) }
    }

    /// Nothing stays pressed on a device nobody holds.
    func letGo() {
        letGoFinger()
        for code in held.keys { release(code) }
    }
}
