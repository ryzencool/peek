import AppKit

/// Which app is in front, and changing it at the person's click.
enum Front {
    static var now: Int32? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    /// Peek's own tests leave the person's app where it is.
    static let isLeft = ProcessInfo.processInfo.environment["PEEK_NO_ACTIVATE"] != nil

    /// Brings an app to the front. The system may turn down one app asking
    /// for another, as Peek, never in front itself, has to; the window
    /// server does what a click in the Dock does.
    @discardableResult
    static func give(_ pid: Int32) -> Bool {
        guard !isLeft, let app = NSRunningApplication(processIdentifier: pid) else { return false }
        if app.isHidden { app.unhide() }
        return setFront(pid) || app.activate()
    }

    private typealias Find = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias Set = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> CGError

    private static let server = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let set = dlsym(server, "_SLPSSetFrontProcessWithOptions").map { unsafeBitCast($0, to: Set.self) }
    private static let find = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessForPID")
        .map { unsafeBitCast($0, to: Find.self) }

    private static func setFront(_ pid: Int32) -> Bool {
        var process = ProcessSerialNumber()
        let byPerson: UInt32 = 0x200
        guard let find, let set, find(pid, &process) == noErr else { return false }
        return set(&process, 0, byPerson) == .success
    }
}
