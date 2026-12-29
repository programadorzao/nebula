import Cocoa

/// Same mechanism as `KeyboardTapController`, for every mouse/trackpad event
/// instead: movement, clicks (all three buttons), drags, the scroll wheel,
/// and trackpad gestures (pinch, rotate, two/three-finger swipe). The way out
/// is Control+Option+Command+Escape: `ProtectionCenter` always has the
/// keyboard tap running (blocking or just listening) before starting this one.
///
/// Honest limitation: some multi-finger gestures the system treats as
/// reserved (the 3/4-finger swipe between full-screen Spaces, Mission
/// Control) are handled by the WindowServer before an ordinary event tap
/// gets a look, the same way Cmd+Tab can't be caught by one either — this
/// blocks everything that *does* reach a tap, which in practice is most
/// gesture input, but not every system-reserved swipe.
final class MouseTapController {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    func start() -> Bool {
        guard !isActive else { return true }
        let types: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .scrollWheel,
        ]
        var mask: CGEventMask = types.reduce(0) { $0 | (1 << $1.rawValue) }
        // Gesture-family event types aren't exposed as named CGEventType
        // cases, only as raw numbers (matching NSEvent.EventType's own
        // raw values, since both ride the same underlying event stream):
        // rotate=18, beginGesture=19, endGesture=20, gesture=29,
        // magnify=30, swipe=31, smartMagnify=32.
        let gestureRawTypes: [UInt64] = [18, 19, 20, 29, 30, 31, 32]
        for raw in gestureRawTypes {
            mask |= (1 << raw)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, _, refcon in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let refcon {
                    let controller = Unmanaged<MouseTapController>.fromOpaque(refcon).takeUnretainedValue()
                    if let tap = controller.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                }
                // Consume every mouse event: no movement, no clicks.
                return nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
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
    }

    var isActive: Bool { eventTap != nil }
}
