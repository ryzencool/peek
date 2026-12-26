import AppKit
import SwiftUI

/// Where the pictures are, and how the person moves them.
final class Stage: NSObject {
    private(set) var tiles: [Tile] = []
    private(set) var main: Int?
    let bar = TabBar()

    /// Told of a click on the picture (or its button), on a tab, and on a
    /// button to close one.
    var come: ((Int) -> Void)?
    var choose: ((Int) -> Void)?
    var close: ((Int) -> Void)?
    var hold: ((Int) -> Void)?
    var replay: ((Int) -> Void)?
    var hovered: ((Int, Bool) -> Void)?
    var menu: ((Int) -> NSMenu)?
    /// The stage is still, and everything in its place.
    var rested: (() -> Void)?

    private(set) var place: Place
    private(set) var size: Double
    private var screen: NSScreen
    private var clock: Clock?
    private var last: CFTimeInterval = 0
    /// Peek's own tests also run while the display sleeps, and its clock
    /// with it.
    var ticksAlone = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        place = defaults.data(forKey: "place").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
            ?? .corner(right: true, top: false)
        size = defaults.object(forKey: "size") as? Double ?? Layout.size
        let saved = defaults.object(forKey: "screen") as? Int
        screen = NSScreen.screens.first { $0.number == saved } ?? NSScreen.screens.first ?? NSScreen()
        super.init()
        bar.view.stage = self
        bar.model.choose = { [weak self] in self?.choose?($0) }
        bar.model.close = { [weak self] in self?.close?($0) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(place), forKey: "place")
        defaults.set(size, forKey: "size")
        defaults.set(screen.number, forKey: "screen")
    }

    subscript(id: Int) -> Tile? { tiles.first { $0.id == id && !$0.leaving } }

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: What is shown

    /// A picture for each of `ids`: `main` is shown, the others are tabs.
    func show(_ ids: [Int], main: Int?) {
        for tile in tiles where !tile.leaving && !ids.contains(tile.id) {
            tile.leaving = true
            tile.model.hovered = false
            if grip?.tile === tile { grip = nil }
        }
        for id in ids where self[id] == nil {
            let tile = Tile(id: id)
            tile.view.stage = self
            tile.model.close = { [weak self] in self?.close?(id) }
            tile.model.come = { [weak self] in self?.come?(id) }
            tile.model.hold = { [weak self] in self?.hold?(id) }
            tile.model.replay = { [weak self] in self?.replay?(id) }
            tiles.append(tile)
        }
        self.main = main
        arrange()
    }

    private var ready: [Tile] { tiles.filter { !$0.leaving && ($0.hasPicture || $0.model.face == .permission) } }

    /// The one shown: `main`, once it has a picture.
    var current: Tile? { ready.first { $0.id == main } ?? ready.first }

    private var area: CGRect { screen.visibleFrame }

    /// What the tabs leave of the area for a picture, at the top or not.
    private func room(top: Bool) -> CGRect { Layout.beside(tabs: ready.count > 1 && !place.isTucked, top: top, in: area) }

    /// Where `tile`'s app goes back to.
    func home(_ tile: Tile) -> CGRect {
        Layout.main(Layout.picture(aspect: tile.aspect, size: size, within: area), at: place, in: room(top: place.isTop))
    }

    /// Where `tile`'s device is, in the person's hands.
    func handsFrame(_ tile: Tile) -> CGRect { Layout.device(aspect: tile.aspect, in: area) }

    /// Sends the picture to its place, or to `held`, where the mouse has it.
    func arrange(held: CGRect? = nil) {
        guard let tile = current else {
            for tile in tiles where tile.leaving {
                tile.alpha.target = 0
                tile.grows = true
            }
            bar.aim(shown: false, width: bar.rect.width, over: place.isTop)
            return wake()
        }
        // A button to come back by does not hide behind the side.
        var at = place
        if tile.model.front, case .tucked(let side, let y) = place { at = .free(x: side == .right ? 1 : 0, y: y) }
        let rect = held
            ?? (tile.model.front ? Layout.main(Layout.pill, at: at, in: area) : home(tile))
        let tucked: Side? = if held == nil, case .tucked(let side, _) = at { side } else { nil }
        if tile.model.tucked != tucked { tile.model.tucked = tucked }
        let grip = Alignment(
            horizontal: place.isRight ? .leading : .trailing, vertical: place.isTop ? .bottom : .top)
        if tile.model.grip != grip { tile.model.grip = grip }

        let anchor = CGPoint(x: place.isRight ? 1 : 0, y: place.isTop ? 1 : 0)
        for tile in tiles { tile.rect.hold(anchor) }
        if !tile.isShown {
            // In the place of the one shown before, or out of nothing.
            let before = tiles.filter(\.isShown).max { $0.order < $1.order }
            tile.order = (before?.order ?? 0) + 1
            tile.rect.jump(to: before?.rect.rect ?? rect)
            tile.grows = before == nil
            tile.alpha.jump(to: 0)
            tile.panel.orderFrontRegardless()
            tile.apply()
        }
        tile.alpha.target = 1
        if tile.flying, !tile.model.front {
            tile.landing = rect
        } else if held != nil || reduceMotion {
            tile.rect.jump(to: rect)
        } else {
            tile.rect.target = rect
        }
        for other in tiles where other !== tile && other.isShown {
            other.rect.target = rect
            // One over it goes; one under it stays until it is covered.
            if other.order > tile.order {
                other.grows = false
                other.alpha.target = 0
            }
        }
        bar.aim(
            shown: ready.count > 1 && !tile.model.front && !tile.flying && tucked == nil,
            width: Layout.tabs(ready.count), over: held.map { $0.midY > area.midY } ?? place.isTop)
        wake()
    }

    /// The next test, or the one before.
    func turn(by step: Int) {
        let ids = bar.model.tabs.map(\.id)
        guard bar.isShown, let now = ids.firstIndex(where: { $0 == main }), ids.indices.contains(now + step) else { return }
        choose?(ids[now + step])
    }

    // MARK: Movement

    private func wake() {
        guard clock == nil else { return }
        last = 0
        clock = Clock(screen, alone: ticksAlone) { [weak self] in self?.tick($0) }
    }

    private func rest() {
        clock?.stop()
        clock = nil
    }

    /// How far apart the frames were, and how long Peek took for each: for
    /// its own tests.
    struct Pace: Comparable {
        let apart, took: Double
        static func < (a: Pace, b: Pace) -> Bool { a.apart < b.apart }
    }
    var pace: [Pace]?

    private func tick(_ now: CFTimeInterval) {
        let begun = CACurrentMediaTime(), before = last
        defer { if before != 0 { pace?.append(Pace(apart: now - before, took: CACurrentMediaTime() - begun)) } }
        let dt = last == 0 ? 1.0 / 120 : min(now - last, 0.05)
        last = now
        var moves = false
        let current = current
        // Of two that lie on each other, one shadow.
        for tile in tiles where tile.isShown {
            let over = tiles.filter { $0.isShown && $0.order > tile.order }.map(\.alpha.value).max() ?? 0
            tile.shade = 1 - min(max(over, 0), 1)
        }
        for tile in tiles where tile.isShown && tile.step(dt) { moves = true }
        if let current {
            moves = bar.step(dt, beside: current.rect.rect, right: place.isRight) || moves
        } else {
            moves = bar.step(dt, beside: tiles.first?.rect.rect ?? bar.rect, right: place.isRight) || moves
        }
        for tile in tiles where tile !== current {
            // Gone by itself, or covered by the one shown now.
            let covered = current.map { $0.order > tile.order && $0.alpha.value > 0.995 } ?? false
            guard covered || tile.alpha.value == 0 || !tile.isShown else { continue }
            if tile.isShown {
                moves = true
                hover(tile, false)
                tile.hide()
            }
            if tile.leaving {
                tile.remove()
                tiles.removeAll { $0 === tile }
            }
        }
        guard !moves, grip == nil else { return }
        rest()
        for tile in tiles {
            // One that moved away from under the mouse hears nothing of it.
            if tile.model.hovered, !tile.rect.rect.contains(mouse()) { hover(tile, false) }
        }
        rested?()
    }

    var isStill: Bool { clock == nil }

    @objc private func screensChanged() {
        screen = NSScreen.screens.first { $0.number == screen.number } ?? NSScreen.screens.first ?? screen
        rest()
        arrange()
    }

    // MARK: The mouse

    private struct Grip {
        let tile: Tile
        let start: CGPoint
        let edges: Edges
        /// The picture, and its size, when it was taken.
        let main: CGRect
        let size: Double
        /// What letting go does when it was not moved.
        let click: () -> Void
        var moved = false
        var trail: [(CGPoint, TimeInterval)] = []
        var at: CGRect
    }

    /// The edges that size the picture: the ones across from its corner.
    var sizable: Edges {
        if case .free = place { return [.left, .right, .top, .bottom] }
        return [place.isRight ? .left : .right, place.isTop ? .bottom : .top]
    }

    private var grip: Grip?
    var mouse: () -> CGPoint = { NSEvent.mouseLocation }

    func hover(_ tile: Tile, _ on: Bool) {
        guard tile.model.hovered != on, !tile.leaving else { return }
        tile.model.hovered = on
        hovered?(tile.id, on)
    }

    func down(at point: CGPoint, edges: Edges = [], click: @escaping () -> Void) {
        guard let tile = current, !tile.flying || tile.model.front else { return }
        let rect = tile.rect.rect
        grip = Grip(tile: tile, start: point, edges: edges, main: rect, size: size, click: click, at: rect)
        if edges.isEmpty {
            tile.squeeze.target = 0.97
            wake()
        }
    }

    func drag(to point: CGPoint, at time: TimeInterval) {
        guard var g = grip else { return }
        let by = CGVector(dx: point.x - g.start.x, dy: point.y - g.start.y)
        if !g.moved {
            guard hypot(by.dx, by.dy) > 3 else { return }
            g.moved = true
            g.tile.squeeze.target = 1
        }
        if g.edges.isEmpty {
            g.trail.append((point, time))
            g.trail.removeAll { time - $0.1 > 0.08 }
            g.at = g.main.offsetBy(dx: by.dx, dy: by.dy)
            grip = g
            arrange(held: g.at)
        } else {
            grip = g
            resize(g, by: by)
        }
    }

    private func resize(_ g: Grip, by: CGVector) {
        let dx = g.edges.contains(.left) ? -by.dx : g.edges.contains(.right) ? by.dx : 0
        let dy = g.edges.contains(.bottom) ? -by.dy : g.edges.contains(.top) ? by.dy : 0
        // The edge follows the mouse; at a corner, the one pulled further.
        let wide = (g.main.width + dx) / g.main.width, high = (g.main.height + dy) / g.main.height
        let grown = abs(wide - 1) > abs(high - 1) ? wide : high
        setSize(Layout.rubber(g.size * grown, Layout.sizes), held: g)
    }

    private func setSize(_ new: Double, held g: Grip) {
        size = new
        let picture = Layout.picture(aspect: g.tile.aspect, size: new, within: area)
        // Its corner in the screen's corner stays; one put anywhere is held
        // by the edge across.
        var x = place.isRight ? g.main.maxX - picture.width : g.main.minX
        var y = place.isTop ? g.main.maxY - picture.height : g.main.minY
        if case .free = place {
            x = g.edges.contains(.left) ? g.main.maxX - picture.width : g.main.minX
            y = g.edges.contains(.bottom) ? g.main.maxY - picture.height : g.main.minY
        }
        let rect = CGRect(origin: CGPoint(x: x, y: y), size: picture)
        grip?.at = rect
        arrange(held: rect)
    }

    func up(at time: TimeInterval, free: Bool) {
        guard let g = grip else { return }
        grip = nil
        g.tile.squeeze.target = 1
        guard g.moved else {
            if case .tucked(let side, let y) = place, !g.tile.model.front {
                untuck(side, y)
            } else {
                g.click()
            }
            wake()
            return
        }
        defer { save() }
        if !g.edges.isEmpty {
            size = min(max(size, Layout.sizes.lowerBound), Layout.sizes.upperBound)
            if case .free = place { place = Layout.rest(g.at, velocity: .zero, in: room(top: g.at.midY > area.midY), free: true) { _ in false } }
            arrange()
            return
        }
        // Let go as it moves, it glides on.
        var velocity = CGVector.zero
        if let first = g.trail.first, let end = g.trail.last, end.1 > first.1, time - end.1 < 0.05 {
            let span = max(end.1 - first.1, 1.0 / 240)
            velocity = CGVector(dx: (end.0.x - first.0.x) / span, dy: (end.0.y - first.0.y) / span)
        }
        if let point = g.trail.last?.0, let on = NSScreen.screens.first(where: { $0.frame.contains(point) }), on != screen {
            screen = on
            rest()
        }
        let before = place
        place = Layout.rest(g.at, velocity: velocity, in: room(top: g.at.midY > area.midY), free: free) { side in isOpen(side) }
        g.tile.place = .place
        g.tile.rect.x.velocity = velocity.dx
        g.tile.rect.y.velocity = velocity.dy
        if place != before { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        arrange()
    }

    private func untuck(_ side: Side, _ y: Double) {
        place = .corner(right: side == .right, top: y > 0.5)
        save()
        arrange()
    }

    /// Whether nothing is beyond that side of the screen: tucked there, a
    /// picture would lie on the next screen.
    private func isOpen(_ side: Side) -> Bool {
        let edge = side == .right ? screen.frame.maxX : screen.frame.minX
        return !NSScreen.screens.contains {
            $0 != screen && abs((side == .right ? $0.frame.minX : $0.frame.maxX) - edge) < 1
                && $0.frame.maxY > screen.frame.minY && $0.frame.minY < screen.frame.maxY
        }
    }

    func pinch(_ tile: Tile, by amount: Double, ended: Bool) {
        guard !tile.model.front, !place.isTucked, tile.model.face == .picture else { return }
        size = ended
            ? min(max(size, Layout.sizes.lowerBound), Layout.sizes.upperBound)
            : min(max(size * (1 + amount), Layout.sizes.lowerBound * 0.9), Layout.sizes.upperBound * 1.08)
        tile.place = ended ? .place : .follow
        if ended { save() }
        arrange()
    }

    func setSize(_ new: Double) {
        size = new
        save()
        arrange()
    }
}

extension NSScreen {
    var number: Int { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0 }
}

/// Calls once for each frame of a screen.
final class Clock: NSObject {
    private var link: CADisplayLink?
    private var timer: Timer?
    private let tick: (CFTimeInterval) -> Void

    init(_ screen: NSScreen, alone: Bool, _ tick: @escaping (CFTimeInterval) -> Void) {
        self.tick = tick
        super.init()
        if alone {
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(CACurrentMediaTime()) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            let link = screen.displayLink(target: self, selector: #selector(frame))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    @objc private func frame(_ link: CADisplayLink) { tick(link.targetTimestamp) }

    func stop() {
        link?.invalidate()
        timer?.invalidate()
    }
}
