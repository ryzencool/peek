import AppKit
import SwiftUI

/// The windows Peek shows float over every app and space, and never take
/// the keyboard or the front.
class FloatingPanel: NSPanel {
    /// Peek's own tests: below the desktop picture, seen by nobody.
    static let hidden = ProcessInfo.processInfo.environment["PEEK_HIDDEN"] != nil

    init(above: Int = 0) {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = Self.hidden
            ? NSWindow.Level(Int(CGWindowLevelForKey(.minimumWindow)) + 1 + above)
            : NSWindow.Level(NSWindow.Level.floating.rawValue + above)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        animationBehavior = .none
        isMovable = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Glass goes dull in the windows of an app that is not in front, which
    /// Peek never is.
    @objc(_hasActiveAppearance) var hasActiveAppearance: Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) var hasActiveAppearanceIgnoringKeyFocus: Bool { true }
    @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// One session's picture: a window as large as the picture, moved by springs.
final class Tile {
    let id: Int
    let model = TileModel()
    let panel = FloatingPanel()
    let view: TileView
    private let shadow: Shadow

    var rect: MovingRect
    var alpha = Moving(0)
    /// Pressed, it gives a little.
    var squeeze = Moving(1)
    var place = Spring.place

    var feed: Feed?
    var aspect = 1.6
    var hasPicture = false
    /// On its way out.
    var leaving = false
    /// Whether it grows as it comes; one that takes another's place does not.
    var grows = true
    /// How much of its shadow it keeps while another lies over it.
    var shade = 1.0
    /// Which of two that show is over the other.
    var order = 0
    /// Its picture is up in the air, on its way to or from the app's window.
    var flying = false {
        didSet {
            view.picture.isHidden = flying || model.front
            guard oldValue, !flying, let landing else { return }
            rect.jump(to: landing)
            self.landing = nil
        }
    }
    /// Where a picture on its way back lands. The tile waits for it there:
    /// nothing shows of it but the button it was, going.
    var landing: CGRect?

    /// Room around the picture for a fraction of a point.
    private static let room = 1.0

    init(id: Int) {
        self.id = id
        rect = MovingRect(.zero)
        view = TileView(model: model)
        shadow = Shadow(under: panel)
        view.tile = self
        panel.contentView = view
        panel.hasShadow = false
        panel.alphaValue = 0
    }

    var isShown: Bool { panel.isVisible }

    /// A frame of its movement. False when it has come to rest.
    func step(_ dt: Double) -> Bool {
        var moves = rect.step(dt, place: place, size: .size)
        moves = alpha.step(dt, .fade, near: 0.002) || moves
        moves = squeeze.step(dt, Spring(response: 0.24, damping: 0.7), near: 0.0005) || moves
        apply()
        return moves
    }

    func apply() {
        // It comes and goes a little smaller.
        let scale = squeeze.value * (grows ? 0.86 + 0.14 * min(max(alpha.value, 0), 1) : 1)
        let r = rect.rect
        let drawn = r.insetBy(dx: r.width * (1 - scale) / 2, dy: r.height * (1 - scale) / 2)
        let frame = drawn.insetBy(dx: -Self.room, dy: -Self.room).integral
        if panel.frame.size != frame.size {
            panel.setFrame(frame, display: false)
        } else if panel.frame.origin != frame.origin {
            panel.setFrameOrigin(frame.origin)
        }
        view.lay(drawn.offsetBy(dx: -frame.minX, dy: -frame.minY), radius: Chrome.radius)
        let shown = min(max(alpha.value, 0), 1)
        if panel.alphaValue != shown { panel.alphaValue = shown }
        let corner = model.front ? (Layout.pill.height - 1) / 2 : Chrome.radius
        shadow.lay(drawn, radius: corner, alpha: flying && !model.front ? 0 : shown * shade)
    }

    func show(_ content: Canvas.Content) {
        let canvas = view.picture.canvas
        canvas.show(content)
        view.picture.fit()
        aspect = canvas.size.width / canvas.size.height
        hasPicture = true
    }

    /// Whether its app is in front, and this the button back.
    func setFront(_ front: Bool) {
        guard model.front != front else { return }
        model.front = front
        view.picture.isHidden = flying || front
    }

    /// Off the screen, behind its tab.
    func hide() {
        alpha.jump(to: 0)
        shadow.remove()
        panel.orderOut(nil)
    }

    func remove() {
        feed?.stop()
        feed = nil
        shadow.remove()
        panel.orderOut(nil)
    }
}

/// The picture itself, in the tile's corners.
final class PictureView: NSView {
    let canvas = Canvas()
    private let edge = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer!.cornerCurve = .continuous
        layer!.masksToBounds = true
        layer!.backgroundColor = NSColor.windowBackgroundColor.cgColor
        edge.borderWidth = 0.5
        edge.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
        edge.cornerCurve = .continuous
        layer!.addSublayer(canvas.layer)
        layer!.addSublayer(edge)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func lay(_ rect: CGRect, radius: CGFloat) {
        frame = rect
        layer!.cornerRadius = radius
        edge.frame = CGRect(origin: .zero, size: rect.size)
        edge.cornerRadius = radius
        fit()
    }

    func fit() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.layer.transform = canvas.scale(to: frame.size)
        CATransaction.commit()
    }
}

/// Finds out what the mouse does on a tile.
final class TileView: NSView {
    weak var tile: Tile?
    weak var stage: Stage?
    let model: TileModel
    let picture = PictureView(frame: .zero)
    private let chrome: NSHostingView<Chrome>
    private var drawn = CGRect.zero

    init(model: TileModel) {
        self.model = model
        chrome = NSHostingView(rootView: Chrome(model: model))
        chrome.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(picture)
        addSubview(chrome)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    func lay(_ rect: CGRect, radius: CGFloat) {
        guard rect != drawn else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawn = rect
        picture.lay(rect, radius: radius)
        chrome.frame = rect
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The round buttons are the chrome's, everything else is for moving,
    /// sizing and clicking.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let at = superview.map { convert(point, from: $0) } ?? point
        guard drawn.contains(at) else { return nil }
        return isButton(at) ? chrome.hitTest(chrome.superview!.convert(at, from: self)) ?? self : self
    }

    func isButton(_ point: CGPoint) -> Bool {
        if model.front {
            let half = Layout.pill.height / 2
            return model.holds && hypot(point.x - (drawn.maxX - half), point.y - drawn.midY) <= Chrome.button / 2 + 1
        }
        guard model.hovered, model.tucked == nil else { return false }
        let reach = Chrome.button / 2 + 1, middle = Chrome.inset + Chrome.button / 2
        // From the side they are at.
        let x = model.grip.horizontal == .leading ? drawn.maxX - point.x : point.x - drawn.minX
        return model.acts.indices.contains { i in
            hypot(x - middle - Double(i) * (Chrome.button + Chrome.between), drawn.maxY - point.y - middle) <= reach
        }
    }

    /// Which edges of the picture the mouse would pull at here.
    private func edges(_ point: CGPoint) -> Edges {
        guard !model.front, model.tucked == nil, model.face == .picture, drawn.contains(point), !isButton(point),
            let sizable = stage?.sizable
        else { return [] }
        let reach = 8.0, corner = 26.0
        let from: [(Edges, Double)] = [
            (.left, point.x - drawn.minX), (.right, drawn.maxX - point.x),
            (.top, drawn.maxY - point.y), (.bottom, point.y - drawn.minY),
        ].filter { sizable.contains($0.0) }
        let near = from.filter { $0.1 < reach }, around = from.filter { $0.1 < corner }
        // In a corner, both of its edges.
        if around.contains(where: { [.left, .right].contains($0.0) }), around.contains(where: { [.top, .bottom].contains($0.0) }) {
            return Edges(around.map(\.0))
        }
        return Edges(near.map(\.0))
    }

    // MARK: The mouse

    /// Where Peek's own tests have the mouse: an event made up is placed by
    /// where the window server has the window, which a busy Mac knows late.
    static var told: CGPoint?

    /// On the screen, also while the window moves under the mouse.
    static func place(_ event: NSEvent) -> CGPoint {
        if let told { return told }
        guard let at = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY else {
            return event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        }
        return CGPoint(x: at.x, y: top - at.y)
    }

    override func mouseEntered(with event: NSEvent) {
        if let tile { stage?.hover(tile, true) }
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        if let tile { stage?.hover(tile, false) }
        cursor([])
    }

    override func mouseMoved(with event: NSEvent) {
        cursor(edges(convert(event.locationInWindow, from: nil)))
    }

    private var cursorEdges = Edges()
    /// How far this swipe went; nil once it did what it does.
    private var swiped: Double?

    private func cursor(_ edges: Edges) {
        guard edges != cursorEdges else { return }
        cursorEdges = edges
        model.sizes = !edges.isEmpty
        (edges.cursor ?? .arrow).set()
    }

    override func mouseDown(with event: NSEvent) {
        guard let tile, let stage else { return }
        stage.down(at: Self.place(event), edges: edges(convert(event.locationInWindow, from: nil))) { [weak stage] in
            stage?.come?(tile.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        stage?.drag(to: Self.place(event), at: event.timestamp)
    }

    override func mouseUp(with event: NSEvent) {
        stage?.up(at: event.timestamp, free: event.modifierFlags.contains(.command))
    }

    override func magnify(with event: NSEvent) {
        guard let tile else { return }
        stage?.pinch(tile, by: event.magnification, ended: event.phase == .ended || event.phase == .cancelled)
    }

    /// Two fingers to the side: the next test, or the one before.
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { swiped = 0 }
        guard event.phase == .changed, let sofar = swiped else { return }
        swiped = sofar + event.scrollingDeltaX
        guard abs(sofar + event.scrollingDeltaX) > 44, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        swiped = nil
        stage?.turn(by: sofar < 0 ? 1 : -1)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        tile.flatMap { stage?.menu?($0.id) }
    }
}

nonisolated struct Edges: OptionSet, Hashable {
    let rawValue: Int
    static let left = Edges(rawValue: 1), right = Edges(rawValue: 2)
    static let top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)

    @MainActor var cursor: NSCursor? {
        let position: NSCursor.FrameResizePosition
        switch self {
        case .left: position = .left
        case .right: position = .right
        case .top: position = .top
        case .bottom: position = .bottom
        case [.left, .top]: position = .topLeft
        case [.right, .top]: position = .topRight
        case [.left, .bottom]: position = .bottomLeft
        case [.right, .bottom]: position = .bottomRight
        default: return nil
        }
        return .frameResize(position: position, directions: .all)
    }
}
