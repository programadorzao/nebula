import Cocoa
import ApplicationServices
import Carbon.HIToolbox

/// Control+Option+Command+Escape, the way out of every lock.
enum EmergencyCombo {
    static let keyCode: Int64 = 53 // kVK_Escape
    static let flags: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]

    /// Extra modifiers (Shift, Caps Lock, fn) don't get in the way: someone
    /// trying to get out in a hurry must not fail over a stray finger.
    static func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        keyCode == self.keyCode && flags.isSuperset(of: self.flags)
    }

    /// NSEvent modifiers use the same bits as CGEventFlags.
    static func matches(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        matches(keyCode: Int64(keyCode), flags: CGEventFlags(rawValue: UInt64(modifiers.rawValue)))
    }
}

/// The raw `CGEventTap` for the keyboard, in one of two modes: swallowing
/// every key (Teclado, Geral), or letting everything through and only
/// listening for the emergency combo (Mouse, Tela). Needs Accessibility.
///
/// The tap lives on the main run loop, so the callback always runs on the
/// main thread, the same one that calls `start` and `stop`.
final class KeyboardTapController {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var onEmergencyUnlock: (() -> Void)?
    private var swallowsKeys = false

    var isActive: Bool { eventTap != nil }

    /// Calling it again while running only changes the mode; it never goes
    /// back from swallowing to listening (that takes a `stop`).
    func start(swallowingKeys: Bool, onEmergencyUnlock: @escaping () -> Void) -> Bool {
        self.onEmergencyUnlock = onEmergencyUnlock
        if isActive {
            swallowsKeys = swallowsKeys || swallowingKeys
            return true
        }
        swallowsKeys = swallowingKeys

        // Ordinary keys (letters, numbers, Esc, F1–F12 when the Mac is set to
        // treat them as function keys) plus NX_SYSDEFINED (type 14) — the
        // lower-level event macOS sends for hardware media keys (brightness,
        // volume, play/pause) when F1–F12 act as those instead. Blocking both
        // masks is what it takes to actually stop F-row/media keys rather
        // than just the alphanumeric keys.
        let systemDefined: UInt64 = 14
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << systemDefined)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                // passUnretained: the system still owns the event it handed
                // us; retaining it here would leak one event per key.
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<KeyboardTapController>.fromOpaque(refcon).takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = controller.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return nil // a notice, not an event: the return value is ignored
                }

                if type == .keyDown, EmergencyCombo.matches(
                    keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags) {
                    // After the callback returns: unlocking tears down this tap.
                    if let unlock = controller.onEmergencyUnlock { DispatchQueue.main.async(execute: unlock) }
                    return nil
                }

                // Returning nil consumes the event — this is the block.
                return controller.swallowsKeys ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            stop()
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        // With a stale permission macOS can hand out a tap that never turns on.
        guard CGEvent.tapIsEnabled(tap: tap) else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        onEmergencyUnlock = nil
        swallowsKeys = false
    }
}

/// The same combo as a system-wide hot key. It needs no permission and does
/// not depend on which app is in front, so it covers Tela without
/// Accessibility and backs up the tap when secure input hides keys from it.
final class EmergencyHotKey {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var onPress: (() -> Void)?

    func start(onPress: @escaping () -> Void) {
        self.onPress = onPress
        guard hotKey == nil else { return }

        if handler == nil {
            var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, refcon in
                guard let refcon else { return OSStatus(eventNotHandledErr) }
                let me = Unmanaged<EmergencyHotKey>.fromOpaque(refcon).takeUnretainedValue()
                if let onPress = me.onPress { DispatchQueue.main.async(execute: onPress) }
                return noErr
            }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: 0x4E_45_42_4C, id: 1) // "NEBL"
        RegisterEventHotKey(UInt32(kVK_Escape), UInt32(controlKey | optionKey | cmdKey), id,
                            GetApplicationEventTarget(), 0, &hotKey)
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        onPress = nil
    }
}

/// While a password field is active macOS sends keys straight to it, past
/// every event tap.
enum SecureInput {
    static var isActive: Bool { IsSecureEventInputEnabled() }
}
