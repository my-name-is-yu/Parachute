import ApplicationServices
import Foundation

let types: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
    options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
        let point = event.location
        guard point.x >= 800, point.x <= 1440, point.y >= 110, point.y <= 650 else {
            return Unmanaged.passUnretained(event)
        }
        let fields: [CGEventField] = [.mouseEventNumber, .mouseEventClickState, .mouseEventPressure,
            .mouseEventButtonNumber, .mouseEventDeltaX, .mouseEventDeltaY,
            .mouseEventInstantMouser, .mouseEventSubtype, .mouseEventWindowUnderMousePointer,
            .mouseEventWindowUnderMousePointerThatCanHandleThisEvent]
        let row: [String: Any] = [
            "type": type.rawValue,
            "flags": event.flags.rawValue,
            "fields": fields.map { event.getDoubleValueField($0) },
            "hidLeft": CGEventSource.buttonState(.hidSystemState, button: .left),
            "sessionLeft": CGEventSource.buttonState(.combinedSessionState, button: .left),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: row),
           let line = String(data: data, encoding: .utf8) {
            print(line)
            fflush(stdout)
        }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil) else { exit(2) }
let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
print("{\"ready\":true}")
fflush(stdout)
CFRunLoopRun()
