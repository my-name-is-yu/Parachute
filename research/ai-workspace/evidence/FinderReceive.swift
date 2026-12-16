import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else { exit(2) }
let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .mouseMoved, .scrollWheel]
let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .tailAppendEventTap, options: .listenOnly,
                                       eventsOfInterest: mask, callback: { _, type, event, _ in
    print("{\"ns\":\(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)),\"type\":\(type.rawValue),\"x\":\(event.location.x),\"y\":\(event.location.y)}")
    fflush(stdout)
    return Unmanaged.passUnretained(event)
}, userInfo: nil), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { exit(3) }
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)
print("{\"ready\":true}")
fflush(stdout)
CFRunLoopRun()
