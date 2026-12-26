import CoreGraphics
import Foundation

/// A device's own picture, whatever window shows the device, or none; and a
/// finger on it.
protocol DeviceScreen: Feed {
    /// The person takes it in their hands: touches will come.
    func take()
    func letGo()
    /// `point` on the picture, from 0 to 1, y down; `fromEdge` when it began
    /// at the lower edge, as a finger that goes home does.
    func touch(_ move: Move, _ point: CGPoint, fromEdge: Bool)
    func key(_ key: Key, down: Bool)
    func wheel(_ point: CGPoint, _ dx: Double, _ dy: Double)
    /// The button that goes back, where there is one.
    func back()
}

enum Move: String { case down = "Down", move = "Move", up = "Up" }

extension DeviceScreen {
    var frame: CGRect? { nil }
    func take() {}
    func letGo() {}
    func wheel(_ point: CGPoint, _ dx: Double, _ dy: Double) {}
    func back() {}
}

/// Quarters of a turn, clockwise, from how a screen draws to how it is read.
nonisolated enum Turn: Int, Sendable {
    case none, right, half, left

    /// As a simulator numbers the way its device is held.
    init(interface: UInt32) {
        self = switch interface {
        case 2: .half
        case 3: .right
        case 4: .left
        default: .none
        }
    }

    var isSideways: Bool { self == .right || self == .left }

    /// Where on the screen a point of the upright picture is; both from 0 to
    /// 1, y down.
    func onScreen(_ p: CGPoint) -> CGPoint {
        switch self {
        case .none: p
        case .right: CGPoint(x: p.y, y: 1 - p.x)
        case .half: CGPoint(x: 1 - p.x, y: 1 - p.y)
        case .left: CGPoint(x: 1 - p.y, y: p.x)
        }
    }

    /// The edge of the screen that is the upright picture's lower one.
    var lowerEdge: String { ["bottom", "right", "top", "left"][rawValue] }
}
