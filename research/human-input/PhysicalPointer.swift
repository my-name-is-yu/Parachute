import AppKit

func row(_ fields: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
          let line = String(data: data, encoding: .utf8) else { return }
    print(line)
    fflush(stdout)
}

func xy(_ point: CGPoint) -> [CGFloat] { [point.x, point.y] }

let arguments = CommandLine.arguments
guard arguments.count == 2, let seconds = Int(arguments[1]), (1...120).contains(seconds),
      CGPreflightListenEventAccess() else {
    fputs("usage: physical-pointer SECONDS (1–120; Input Monitoring required)\n", stderr)
    exit(2)
}

_ = NSApplication.shared
let mask = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]
    .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
var disabled = false
guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .tailAppendEventTap,
                                  options: .listenOnly, eventsOfInterest: mask,
                                  callback: { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        disabled = true
        row(["kind": "tap-disabled", "type": type.rawValue])
        CFRunLoopStop(CFRunLoopGetCurrent())
        return Unmanaged.passUnretained(event)
    }
    var fields: [String: Any] = [
        "kind": "pointer", "ns": clock_gettime_nsec_np(CLOCK_UPTIME_RAW), "eventNs": event.timestamp,
        "type": type.rawValue, "point": xy(event.location),
        "sourcePID": event.getIntegerValueField(.eventSourceUnixProcessID)
    ]
    if type == .scrollWheel {
        fields["scrollPhase"] = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        fields["momentumPhase"] = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        fields["pointDelta"] = [event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
                                event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)]
    } else {
        fields["delta"] = [event.getIntegerValueField(.mouseEventDeltaX), event.getIntegerValueField(.mouseEventDeltaY)]
    }
    row(fields)
    return Unmanaged.passUnretained(event)
}, userInfo: nil), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
    fputs("listen-only HID tap unavailable\n", stderr)
    exit(3)
}

let screens = NSScreen.screens.compactMap { screen -> [String: Any]? in
    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
        return nil
    }
    let id = number.uint32Value
    let box = CGDisplayBounds(id)
    return ["id": id, "bounds": [box.minX, box.minY, box.width, box.height],
            "scale": screen.backingScaleFactor, "main": CGDisplayIsMain(id) != 0]
}
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
row(["kind": "observe-ready", "displays": screens])
CFRunLoopRunInMode(.defaultMode, Double(seconds), false)
CFMachPortInvalidate(tap)
row(["kind": "observe-done", "disabled": disabled, "buttons": NSEvent.pressedMouseButtons])
exit(disabled ? 4 : 0)
