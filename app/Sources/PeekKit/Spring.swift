import Foundation

/// How a spring feels: the time it takes to answer, and how much it
/// overshoots (1: not at all).
nonisolated struct Spring {
    var response: Double
    var damping: Double

    static let place = Spring(response: 0.42, damping: 0.8)
    static let size = Spring(response: 0.38, damping: 0.86)
    static let follow = Spring(response: 0.26, damping: 0.82)
    static let fade = Spring(response: 0.22, damping: 1)

    var stiffness: Double { pow(2 * .pi / response, 2) }
    var friction: Double { 4 * .pi * damping / response }
}

/// A number on its way to another. Taken where it is and as fast as it
/// goes, whenever its target changes.
nonisolated struct Moving {
    var value: Double
    var velocity = 0.0
    var target: Double

    init(_ value: Double) {
        self.value = value
        target = value
    }

    mutating func jump(to value: Double) {
        self = Moving(value)
    }

    /// `dt` later, exactly, however long a frame took. False once it is there.
    mutating func step(_ dt: Double, _ spring: Spring, near: Double = 0.05) -> Bool {
        let w = 2 * .pi / spring.response
        let x = value - target, v = velocity
        if spring.damping < 1 {
            let d = spring.damping * w, wd = w * (1 - spring.damping * spring.damping).squareRoot()
            let b = (v + d * x) / wd, e = exp(-d * dt), c = cos(wd * dt), s = sin(wd * dt)
            value = target + e * (x * c + b * s)
            velocity = e * ((b * wd - d * x) * c - (x * wd + d * b) * s)
        } else {
            let k = v + w * x, e = exp(-w * dt)
            value = target + (x + k * dt) * e
            velocity = (v - w * k * dt) * e
        }
        guard abs(value - target) < near, abs(velocity) < near * 20 else { return true }
        jump(to: target)
        return false
    }
}

/// A rectangle on its way: the point it is held at and its size move on
/// their own, so that an edge it rests on stays while it is sized.
nonisolated struct MovingRect {
    var x, y, width, height: Moving
    /// Which point of it that is: 0 its left and bottom edge, 1 the others.
    private(set) var anchor = CGPoint(x: 0.5, y: 0.5)

    init(_ rect: CGRect) {
        x = Moving(rect.midX)
        y = Moving(rect.midY)
        width = Moving(rect.width)
        height = Moving(rect.height)
    }

    var rect: CGRect {
        CGRect(
            x: x.value - width.value * anchor.x, y: y.value - height.value * anchor.y,
            width: width.value, height: height.value)
    }

    var target: CGRect {
        get {
            CGRect(
                x: x.target - width.target * anchor.x, y: y.target - height.target * anchor.y,
                width: width.target, height: height.target)
        }
        set {
            x.target = newValue.minX + newValue.width * anchor.x
            y.target = newValue.minY + newValue.height * anchor.y
            width.target = newValue.width
            height.target = newValue.height
        }
    }

    /// Held at another point, it goes on as it moves.
    mutating func hold(_ new: CGPoint) {
        guard new != anchor else { return }
        let moved = { (from: Moving, side: Moving, by: Double) in
            var to = from
            to.value += side.value * by
            to.velocity += side.velocity * by
            to.target += side.target * by
            return to
        }
        x = moved(x, width, new.x - anchor.x)
        y = moved(y, height, new.y - anchor.y)
        anchor = new
    }

    mutating func jump(to rect: CGRect) {
        let held = anchor
        self = MovingRect(rect)
        hold(held)
    }

    mutating func step(_ dt: Double, place: Spring, size: Spring) -> Bool {
        let a = x.step(dt, place), b = y.step(dt, place)
        let c = width.step(dt, size), d = height.step(dt, size)
        return a || b || c || d
    }
}
