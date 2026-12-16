import AppKit

private let aiTag: Int64 = 0x50415241
private let controlTag: Int64 = 0x50415242
private let clock = { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func position() -> CGPoint { CGEvent(source: nil)!.location }
private func xy(_ point: CGPoint) -> [CGFloat] { [point.x, point.y] }
private func record(_ data: [String: Any]) {
    let line = try! JSONSerialization.data(withJSONObject: data.merging(["t": clock()]) { $1 },
                                           options: [.sortedKeys])
    print(String(decoding: line, as: UTF8.self))
}

final class Tap {
    let name: String
    let filter: Bool
    init(_ name: String, _ filter: Bool) { self.name = name; self.filter = filter }

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard type == .mouseMoved else { return Unmanaged.passUnretained(event) }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag == aiTag || tag == controlTag else {
            untaggedMoves += 1
            return Unmanaged.passUnretained(event)
        }
        let dropped = filter && tag == aiTag && clock() < deadline
        record(["kind": "tap", "tap": name, "location": xy(event.location), "cursor": xy(position()),
                "tag": tag, "pid": event.getIntegerValueField(.eventSourceUnixProcessID),
                "state": event.getIntegerValueField(.eventSourceStateID), "dropped": dropped])
        return dropped ? nil : Unmanaged.passUnretained(event)
    }

    var deadline: UInt64 = 0
    var untaggedMoves = 0
}

func main() -> Int32 {
    guard CGPreflightListenEventAccess(), CGPreflightPostEventAccess() else {
        record(["kind": "blocked", "reason": "Input Monitoring or event posting not authorized"])
        return 2
    }
    let session = Tap("session", true)
    let annotated = Tap("annotated", false)
    var ports: [CFMachPort] = []
    for (location, context) in [(CGEventTapLocation.cgSessionEventTap, session), (.cgAnnotatedSessionEventTap, annotated)] {
        guard let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
            options: context.filter ? .defaultTap : .listenOnly, eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue,
            callback: { _, type, event, data in
                guard let data else { return Unmanaged.passUnretained(event) }
                return Unmanaged<Tap>.fromOpaque(data).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(context).toOpaque()) else {
            record(["kind": "blocked", "reason": "tap creation failed", "tap": context.name])
            return 3
        }
        ports.append(tap)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    defer { ports.forEach(CFMachPortInvalidate) }
    let original = position()
    let screen = CGDisplayBounds(CGMainDisplayID())
    guard screen.insetBy(dx: 48, dy: 48).contains(original), NSEvent.pressedMouseButtons == 0 else {
        record(["kind": "blocked", "reason": "cursor not in safe main-display area or button held"])
        return 4
    }
    defer { CGWarpMouseCursorPosition(original) }
    let target = CGPoint(x: original.x + 24, y: original.y)
    let second = CGPoint(x: original.x, y: original.y + 24)
    func post(_ point: CGPoint, tag: Int64) {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = tag
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
    func measure(_ step: String, point: CGPoint, _ send: () -> Void) {
        session.untaggedMoves = 0
        annotated.untaggedMoves = 0
        record(["kind": "begin", "step": step, "target": xy(point), "cursor": xy(position())])
        send()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        record(["kind": "sample", "step": step, "cursor": xy(position()),
                "untaggedSessionMoves": session.untaggedMoves, "untaggedAnnotatedMoves": annotated.untaggedMoves])
        CGWarpMouseCursorPosition(original)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    measure("warp", point: target) {
        record(["kind": "warp-result", "status": CGWarpMouseCursorPosition(target).rawValue])
    }
    measure("hid-allowed", point: target) { post(target, tag: controlTag) }
    measure("hid-dropped", point: target) {
        session.deadline = clock() + 400_000_000
        post(target, tag: aiTag)
    }
    measure("hid-filtered", point: second) {
        session.deadline = clock() + 400_000_000
        post(second, tag: aiTag)
        post(target, tag: controlTag)
    }
    return 0
}

exit(main())
