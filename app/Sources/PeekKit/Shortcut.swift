import AppKit
import Carbon.HIToolbox

/// ⌃⌥P, in any app: the test to the front, and back.
final class Shortcut {
    private var key: EventHotKeyRef?
    /// Whether the system let Peek have it.
    var isOurs: Bool { key != nil }
    static let id = EventHotKeyID(signature: 0x5045_454B, id: 1)
    private let press: () -> Void

    init(_ press: @escaping () -> Void) {
        self.press = press
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, me in
                let shortcut = Unmanaged<Shortcut>.fromOpaque(me!).takeUnretainedValue()
                MainActor.assumeIsolated { shortcut.press() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey), Self.id,
            GetApplicationEventTarget(), 0, &key)
    }
}
