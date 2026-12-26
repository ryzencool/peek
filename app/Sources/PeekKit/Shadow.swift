import AppKit

/// A picture's shadow, in a window under it that the mouse goes through:
/// the system's is faint for an app that is never in front.
final class Shadow {
    private let panel = FloatingPanel()
    private let layer = CALayer()
    private var radius = 0.0
    /// How far it reaches.
    private static let reach = 44.0
    private static var images: [Double: NSImage] = [:]

    init(under window: NSWindow) {
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        let view = NSView()
        view.wantsLayer = true
        view.layer!.addSublayer(layer)
        layer.anchorPoint = .zero
        panel.contentView = view
        self.window = window
    }

    private weak var window: NSWindow?

    /// Under a picture at `rect` on the screen.
    func lay(_ rect: CGRect, radius: Double, alpha: Double) {
        guard let window else { return }
        let all = rect.insetBy(dx: -Self.reach, dy: -Self.reach)
        let frame = all.integral
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        layer.frame = all.offsetBy(dx: -frame.minX, dy: -frame.minY)
        if radius != self.radius {
            self.radius = radius
            let image = Self.image(radius)
            layer.contents = image
            layer.contentsScale = 2
            // Its corners keep their size, the rest gives.
            let middle = 1 / image.size.width
            layer.contentsCenter = CGRect(x: 0.5 - middle / 2, y: 0.5 - middle / 2, width: middle, height: middle)
        }
        CATransaction.commit()
        if panel.alphaValue != alpha { panel.alphaValue = alpha }
        if window.isVisible, panel.parent == nil { window.addChildWindow(panel, ordered: .below) }
    }

    func remove() {
        window?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// The shadow of the smallest picture with such corners, and nothing
    /// where the picture itself is: it may be glass.
    private static func image(_ radius: Double) -> NSImage {
        if let made = images[radius] { return made }
        let inner = 2 * radius + 1, side = inner + 2 * reach
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let shape = CGPath(
                roundedRect: bounds.insetBy(dx: reach, dy: reach), cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.addRect(bounds)
            context.addPath(shape)
            context.clip(using: .evenOdd)
            for (y, blur, alpha) in [(-10.0, 34.0, 0.34), (-1.0, 5.0, 0.20)] {
                context.setShadow(
                    offset: CGSize(width: 0, height: y), blur: blur, color: CGColor(gray: 0, alpha: alpha))
                context.addPath(shape)
                context.setFillColor(.black)
                context.fillPath()
            }
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.addPath(shape)
            context.setStrokeColor(CGColor(gray: 0, alpha: 0.13))
            context.setLineWidth(1)
            context.strokePath()
            return true
        }
        images[radius] = image
        return image
    }
}
