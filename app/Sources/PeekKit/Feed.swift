import CoreGraphics

/// Where the picture of a session comes from when its app does not hand over
/// its own layers: a window that is recorded, or a device's screen.
protocol Feed: AnyObject {
    var source: Source { get }
    var show: ((Picture) -> Void)? { get set }
    /// The person stopped it from the system's menu.
    var stopped: (() -> Void)? { get set }

    /// Shown `width` pixels wide, at most `rate` frames a second.
    func start(width: Double, rate: Int32)
    func stop()

    /// Its window's place on the screen.
    var frame: CGRect? { get }
}
