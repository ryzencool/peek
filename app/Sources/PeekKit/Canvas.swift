import AppKit

/// What an app's window looks like, on a layer: its own layers, live; frames
/// recorded of it; or how it looked last. Drawn as large as the window is,
/// and scaled to where it is shown.
final class Canvas {
    enum Content {
        case scene(Scene)
        case picture(Picture)
        case still(CGImage)
    }

    let layer = CALayer()
    private(set) var content: Content?
    private(set) var size = CGSize(width: 1, height: 1)
    private let image = CALayer()
    private var hosts: [CALayer] = []

    private static let changed = Selector(("setContentsChanged"))
    private static let host = NSClassFromString("CALayerHost") as? CALayer.Type

    init(_ content: Content? = nil) {
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        image.minificationFilter = .trilinear
        image.contentsGravity = .resize
        if let content { show(content) }
    }

    func show(_ new: Content) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch new {
        case .scene(let scene):
            size = scene.frame.size
            var last: [UInt32] = []
            if case .scene(let old) = content { last = old.parts.map(\.context) }
            if last != scene.parts.map(\.context) {
                hosts.forEach { $0.removeFromSuperlayer() }
                hosts = scene.parts.compactMap { part in
                    guard let host = Self.host?.init() else { return nil }
                    host.setValue(part.context, forKey: "contextId")
                    host.anchorPoint = .zero
                    layer.addSublayer(host)
                    return host
                }
            }
            for (host, part) in zip(hosts, scene.parts) {
                host.bounds = CGRect(origin: .zero, size: part.frame.size)
                host.position = part.frame.origin
            }
            image.removeFromSuperlayer()
            image.contents = nil
        case .picture(let picture):
            size = CGSize(width: 1000 * picture.aspect, height: 1000)
            put(picture.surface, crop: picture.crop, turn: picture.turn)
        case .still(let still):
            size = CGSize(width: still.width, height: still.height)
            put(still, crop: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        layer.bounds = CGRect(origin: .zero, size: size)
        CATransaction.commit()
        // A frame's memory is the recording's: kept until the next is shown.
        content = new
    }

    private func put(_ contents: Any?, crop: CGRect, turn: Turn = .none) {
        hosts.forEach { $0.removeFromSuperlayer() }
        hosts = []
        if let new = contents as AnyObject?, new === image.contents as AnyObject?, image.responds(to: Self.changed) {
            // The same memory, drawn to again.
            image.perform(Self.changed)
        }
        image.contents = contents
        image.contentsRect = crop
        image.bounds.size = turn.isSideways ? CGSize(width: size.height, height: size.width) : size
        image.position = CGPoint(x: size.width / 2, y: size.height / 2)
        image.setAffineTransform(CGAffineTransform(rotationAngle: -Double(turn.rawValue) * .pi / 2))
        if image.superlayer == nil { layer.addSublayer(image) }
    }

    /// Covers a place of that size from its middle, never out of shape: on
    /// its way from another's place it is cut, not stretched.
    func scale(to place: CGSize) -> CATransform3D {
        let scale = max(place.width / size.width, place.height / size.height)
        return CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1),
            CATransform3DMakeTranslation(
                (place.width - size.width * scale) / 2, (place.height - size.height * scale) / 2, 0))
    }
}
