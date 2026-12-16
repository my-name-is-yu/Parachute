import AppKit
import CoreGraphics
import Darwin

let arguments = CommandLine.arguments
guard arguments.count == 3, let pid = pid_t(arguments[1]), pid > 0,
      let seconds = Double(arguments[2]), seconds > 0, seconds <= 30 else { exit(64) }

let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
guard CGPreflightListenEventAccess(),
      let tap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .listenOnly,
                                      eventsOfInterest: mask, callback: { _, type, event, _ in
    let fields: [UInt32] = [0, 1, 2, 3, 4, 5, 7, 40, 41, 42, 45, 51, 52, 91, 92, 101]
    let fieldsByNumber = Dictionary(uniqueKeysWithValues: fields.compactMap { raw -> (String, Int64)? in
        guard let field = CGEventField(rawValue: raw) else { return nil }
        return (String(raw), event.getIntegerValueField(field))
    })
    let record: [String: Any] = [
        "type": type.rawValue, "timestamp": event.timestamp,
        "x": event.location.x, "y": event.location.y, "flags": event.flags.rawValue,
        "pressure": event.getDoubleValueField(.mouseEventPressure), "fields": fieldsByNumber
    ]
    if let data = try? JSONSerialization.data(withJSONObject: record, options: .sortedKeys) {
        print(String(decoding: data, as: UTF8.self))
    }
    return Unmanaged.passUnretained(event)
}, userInfo: nil),
      let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
    print("process tap unavailable")
    exit(1)
}
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
print("process tap ready for PID \(pid)")
RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
CFMachPortInvalidate(tap)
