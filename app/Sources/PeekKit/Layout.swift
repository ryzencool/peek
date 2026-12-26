import Foundation

nonisolated enum Side: String, Codable {
    case left, right
}

/// Where the pictures rest: in a corner, where they were put (⌘), or tucked
/// behind the side of the screen. Fractions of it, so they hold on another
/// screen; where they were put, of the edges nearest to the screen's, so
/// those stay as the picture changes its shape.
nonisolated enum Place: Codable, Equatable {
    case corner(right: Bool, top: Bool)
    case free(x: Double, y: Double)
    case tucked(Side, y: Double)

    var isTucked: Bool {
        if case .tucked = self { true } else { false }
    }

    /// The edges it is held at: the others move as it is sized, and the tabs
    /// lie along these.
    var isTop: Bool {
        switch self {
        case .corner(_, let top): top
        case .free(_, let y), .tucked(_, let y): y > 0.5
        }
    }

    var isRight: Bool {
        switch self {
        case .corner(let right, _): right
        case .free(let x, _): x > 0.5
        case .tucked(let side, _): side == .right
        }
    }
}

/// Where every picture goes. In screen points, y up.
nonisolated enum Layout {
    static let margin = 16.0
    /// What stays of a tucked picture.
    static let tab = 28.0
    static let pill = CGSize(width: 132, height: 40)
    /// The side of a square as large as the picture: a tall window and a
    /// wide one take the same room.
    static let sizes = 150.0...720.0
    static let size = 270.0

    static func picture(aspect: Double, size: Double, within area: CGRect) -> CGSize {
        let aspect = min(max(aspect, 0.2), 5)
        let width = size * aspect.squareRoot()
        let fits = min(1, area.width * 0.72 / width, area.height * 0.72 / (width / aspect))
        return CGSize(width: (width * fits).rounded(), height: (width * fits / aspect).rounded())
    }

    /// The picture's place. `area` is what the menu bar and the Dock leave.
    static func main(_ size: CGSize, at place: Place, in area: CGRect) -> CGRect {
        let inner = area.insetBy(dx: margin, dy: margin)
        let x: Double, y: Double
        switch place {
        case .corner(let right, let top):
            x = right ? inner.maxX - size.width : inner.minX
            y = top ? inner.maxY - size.height : inner.minY
        case .free(let fx, let fy):
            x = min(max(inner.minX + inner.width * fx - (fx > 0.5 ? size.width : 0), inner.minX), inner.maxX - size.width)
            y = min(max(inner.minY + inner.height * fy - (fy > 0.5 ? size.height : 0), inner.minY), inner.maxY - size.height)
        case .tucked(let side, let fy):
            x = side == .right ? area.maxX - tab : area.minX + tab - size.width
            y = inner.minY + (inner.height - size.height) * fy
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    /// A device in the person's hands: in the middle, as large as it goes
    /// without filling the screen.
    static func device(aspect: Double, in area: CGRect) -> CGRect {
        let height = min(area.height * 0.9, area.width * 0.8 / aspect), width = height * aspect
        return CGRect(
            x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(),
            width: width.rounded(), height: height.rounded())
    }

    static let tabs = 30.0
    static let gap = 8.0

    /// As wide whatever picture is shown: a tab stays where it was clicked.
    static func tabs(_ count: Int) -> Double { min(Double(count) * 120, 360) }

    /// What the tabs, along the picture's outer edge, leave of `area`.
    static func beside(tabs: Bool, top: Bool, in area: CGRect) -> CGRect {
        guard tabs else { return area }
        let taken = Self.tabs + gap
        return CGRect(x: area.minX, y: area.minY + (top ? 0 : taken), width: area.width, height: area.height - taken)
    }

    /// Where a picture let go at `rect`, moving by `velocity`, comes to rest.
    static func rest(_ rect: CGRect, velocity: CGVector, in area: CGRect, free: Bool, tucks: (Side) -> Bool) -> Place {
        let glide = 0.14
        let at = free ? rect : rect.offsetBy(dx: velocity.dx * glide, dy: velocity.dy * glide)
        let inner = area.insetBy(dx: margin, dy: margin)
        let fraction = { (v: Double, low: Double, room: Double) in room > 0 ? min(max((v - low) / room, 0), 1) : 0 }
        if free, abs(at.midX - area.midX) <= area.width / 2 {
            return .free(
                x: fraction(at.midX > inner.midX ? at.maxX : at.minX, inner.minX, inner.width),
                y: fraction(at.midY > inner.midY ? at.maxY : at.minY, inner.minY, inner.height))
        }
        let y = fraction(at.minY, inner.minY, inner.height - rect.height)
        // More than half of it over the side: it goes behind it.
        if at.midX > area.maxX, tucks(.right) { return .tucked(.right, y: y) }
        if at.midX < area.minX, tucks(.left) { return .tucked(.left, y: y) }
        return .corner(right: at.midX > area.midX, top: at.midY > area.midY)
    }

    /// `value` pulled past its limits gives way less and less.
    static func rubber(_ value: Double, _ limits: ClosedRange<Double>) -> Double {
        let over = value - min(max(value, limits.lowerBound), limits.upperBound)
        return value - over + over * 0.55 / (1 + abs(over) / 60)
    }
}
