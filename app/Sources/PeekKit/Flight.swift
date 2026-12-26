import AppKit

/// A picture on its way between its place in the corner and the app's real
/// window. The system's own animation carries it: it stays smooth whatever
/// Peek does meanwhile.
final class Flight {
    private let panel = FloatingPanel(above: 1)
    private let body = CALayer()
    private let clip = CALayer()
    private let canvas: Canvas
    private var landed: (() -> Void)?

    static let time = 0.3

    init(_ content: Canvas.Content, from: CGRect, to: CGRect, radius: (CGFloat, CGFloat), landed: @escaping () -> Void) {
        self.landed = landed
        canvas = Canvas(content)
        let room = from.union(to).insetBy(dx: -60, dy: -60).integral
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.setFrame(room, display: false)
        let view = NSView(frame: CGRect(origin: .zero, size: room.size))
        view.wantsLayer = true
        panel.contentView = view

        body.shadowColor = .black
        body.shadowOpacity = 0.35
        body.shadowRadius = 24
        body.shadowOffset = CGSize(width: 0, height: -10)
        clip.masksToBounds = true
        clip.cornerCurve = .continuous
        clip.addSublayer(canvas.layer)
        body.addSublayer(clip)
        view.layer!.addSublayer(body)

        let start = from.offsetBy(dx: -room.minX, dy: -room.minY)
        let end = to.offsetBy(dx: -room.minX, dy: -room.minY)
        let bounds = { (r: CGRect) in CGRect(origin: .zero, size: r.size) }
        let shape = { (r: CGRect, c: CGFloat) in CGPath(roundedRect: bounds(r), cornerWidth: c, cornerHeight: c, transform: nil) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.bounds = bounds(end)
        body.position = CGPoint(x: end.midX, y: end.midY)
        body.shadowPath = shape(end, radius.1)
        clip.bounds = bounds(end)
        clip.position = CGPoint(x: end.width / 2, y: end.height / 2)
        clip.cornerRadius = radius.1
        canvas.layer.transform = canvas.scale(to: end.size)
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                self?.landed?()
                self?.landed = nil
            }
        }
        animate(body, "position", CGPoint(x: start.midX, y: start.midY))
        animate(body, "bounds", bounds(start))
        animate(body, "shadowPath", shape(start, radius.0))
        animate(clip, "bounds", bounds(start))
        animate(clip, "position", CGPoint(x: start.width / 2, y: start.height / 2))
        animate(clip, "cornerRadius", radius.0)
        animate(canvas.layer, "transform", canvas.scale(to: start.size))
        CATransaction.commit()
        panel.orderFrontRegardless()
    }

    private func animate(_ layer: CALayer, _ key: String, _ from: Any) {
        let spring = CASpringAnimation(perceptualDuration: Self.time, bounce: 0.12)
        spring.keyPath = key
        spring.fromValue = from
        spring.duration = Self.time * 1.35
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        layer.add(spring, forKey: key)
    }

    /// The real thing is there: gives way to it.
    func end(fade: Double = 0.14) {
        landed = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = fade
            panel.animator().alphaValue = 0
        } completionHandler: { [panel] in
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }
}
