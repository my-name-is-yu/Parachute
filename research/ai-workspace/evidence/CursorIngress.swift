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
    init(_ name: String) { self.name = name }

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel].contains(type)
        else { return Unmanaged.passUnretained(event) }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag == aiTag || tag == controlTag else {
            untaggedMoves += 1
            return Unmanaged.passUnretained(event)
        }
        let dropped = tag == aiTag && clock() < deadline
        record(["kind": "tap", "tap": name, "location": xy(event.location), "cursor": xy(position()),
                "type": type.rawValue, "tag": tag, "pid": event.getIntegerValueField(.eventSourceUnixProcessID),
                "state": event.getIntegerValueField(.eventSourceStateID), "dropped": dropped])
        if dropped && type == .leftMouseUp { droppedUp?() }
        return dropped ? nil : Unmanaged.passUnretained(event)
    }

    var deadline: UInt64 = 0
    var untaggedMoves = 0
    var droppedUp: (() -> Void)?
}

private final class Observation {
    let target: CGRect
    var lastInside: Bool
    var disabled = false

    init(target: CGRect) {
        self.target = target
        lastInside = target.contains(position())
    }
}

private final class ObservingTap {
    let name: String
    let observation: Observation
    init(_ name: String, _ observation: Observation) {
        self.name = name
        self.observation = observation
    }
}

private func observe(displayID: CGDirectDisplayID, seconds: Int) -> Int32 {
    guard displayID != CGMainDisplayID(), CGDisplayIsActive(displayID) != 0,
          CGDisplayIsInMirrorSet(displayID) == 0, (1...120).contains(seconds) else { return 2 }
    let observation = Observation(target: CGDisplayBounds(displayID))
    let contexts = ["hid", "session", "annotated"].map { ObservingTap($0, observation) }
    let mask = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .scrollWheel,
                .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    var taps: [CFMachPort] = []
    defer { taps.forEach(CFMachPortInvalidate); withExtendedLifetime(contexts) {} }
    for (index, location) in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap, .cgAnnotatedSessionEventTap].enumerated() {
        let context = contexts[index]
        guard let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: { _, type, event, data in
                let context = Unmanaged<ObservingTap>.fromOpaque(data!).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    context.observation.disabled = true
                    record(["kind": "tap-disabled", "tap": context.name])
                    fflush(stdout)
                    return Unmanaged.passUnretained(event)
                }
                let global = position()
                if context.observation.target.contains(event.location) || context.observation.target.contains(global) {
                    record(["kind": "observed-event", "tap": context.name, "type": type.rawValue,
                            "location": xy(event.location), "cursor": xy(global), "eventTimestamp": event.timestamp,
                            "pid": event.getIntegerValueField(.eventSourceUnixProcessID),
                            "state": event.getIntegerValueField(.eventSourceStateID),
                            "tag": event.getIntegerValueField(.eventSourceUserData)])
                    fflush(stdout)
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(context).toOpaque()) else {
            record(["kind": "blocked", "reason": "listen-only tap creation failed", "tap": context.name])
            return 3
        }
        taps.append(tap)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }
    let poll = Timer(timeInterval: 0.004, repeats: true) { _ in
        let global = position()
        let inside = observation.target.contains(global)
        guard inside != observation.lastInside else { return }
        observation.lastInside = inside
        record(["kind": "cursor-crossing", "inside": inside, "cursor": xy(global)])
        fflush(stdout)
    }
    RunLoop.current.add(poll, forMode: .common)
    defer { poll.invalidate() }
    record(["kind": "observe-ready", "display": displayID, "cursor": xy(position()),
            "inside": observation.lastInside, "pid": getpid()])
    fflush(stdout)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: Double(seconds)))
    record(["kind": "observe-done", "tapDisabled": observation.disabled])
    return observation.disabled ? 4 : 0
}

func main() -> Int32 {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.first == "observe" {
        guard arguments.count == 3, let did = UInt32(arguments[1]), let seconds = Int(arguments[2]),
              CGPreflightListenEventAccess() else {
            record(["kind": "blocked", "reason": "expected observe DISPLAY_ID SECONDS and Input Monitoring access"])
            return 2
        }
        return observe(displayID: did, seconds: seconds)
    }
    guard CGPreflightListenEventAccess(), CGPreflightPostEventAccess() else {
        record(["kind": "blocked", "reason": "Input Monitoring or event posting not authorized"])
        return 2
    }
    let hid = Tap("hid")
    let session = Tap("session")
    let annotated = Tap("annotated")
    let contexts = [hid, session, annotated]
    let mask = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]
        .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    var ports: [CFMachPort] = []
    for (location, context) in [(CGEventTapLocation.cghidEventTap, hid), (.cgSessionEventTap, session),
                                  (.cgAnnotatedSessionEventTap, annotated)] {
        guard let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
            options: context === annotated ? .listenOnly : .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, data in
                guard let data else { return Unmanaged.passUnretained(event) }
                return Unmanaged<Tap>.fromOpaque(data).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(context).toOpaque()) else {
            record(["kind": "blocked", "reason": "tap creation failed", "tap": context.name])
            if context === hid { continue }
            return 3
        }
        ports.append(tap)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    defer { ports.forEach(CFMachPortInvalidate) }
    let original = position()
    let screen = CGDisplayBounds(CGMainDisplayID())
    guard screen.contains(original), NSEvent.pressedMouseButtons == 0 else {
        record(["kind": "blocked", "reason": "cursor not on main display or button held",
                "cursor": xy(original), "buttons": NSEvent.pressedMouseButtons])
        return 4
    }
    defer { CGWarpMouseCursorPosition(original) }
    let origin = CGPoint(x: screen.midX, y: screen.midY)
    let target = CGPoint(x: origin.x + 24, y: origin.y)
    let second = CGPoint(x: origin.x, y: origin.y + 24)
    func post(_ point: CGPoint, tag: Int64, at location: CGEventTapLocation, type: CGEventType = .mouseMoved,
              state: CGEventSourceStateID = .privateState) {
        let source = CGEventSource(stateID: state)
        source?.userData = tag
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: location)
    }
    if arguments.count == 9, let hx = Double(arguments[0]), let hy = Double(arguments[1]),
       let bx = Double(arguments[2]), let by = Double(arguments[3]) {
        let human = CGPoint(x: hx, y: hy)
        let ai = CGPoint(x: bx, y: by)
        guard screen.insetBy(dx: 60, dy: 60).contains(human), !screen.contains(ai) else { return 5 }
        let relay = Process()
        relay.executableURL = URL(fileURLWithPath: arguments[4])
        relay.standardOutput = FileHandle.nullDevice
        relay.arguments = ["7", "drag", arguments[5], arguments[6], arguments[7],
                           "Parachute Cursor B", "145", "160", arguments[8]]
        var started = false
        session.droppedUp = {
            DispatchQueue.main.async {
                guard !started else { return }
                do {
                    try relay.run()
                    started = true
                } catch {
                    record(["kind": "relay-launch-failed", "error": String(describing: error)])
                }
            }
        }
        let drag = CGPoint(x: human.x + 60, y: human.y + 10)
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.07)) }
        func humanEvent(_ type: CGEventType, _ at: CGPoint) {
            post(at, tag: controlTag, at: .cghidEventTap, type: type, state: .hidSystemState)
            settle()
            record(["kind": "human", "type": type.rawValue, "target": xy(at), "cursor": xy(position())])
        }
        func humanStroke(interleave: Bool) {
            humanEvent(.mouseMoved, human)
            humanEvent(.leftMouseDown, human)
            humanEvent(.leftMouseUp, human)
            humanEvent(.leftMouseDown, human)
            if interleave {
                session.deadline = clock() + 1_000_000_000
                post(ai, tag: aiTag, at: .cgSessionEventTap)
                post(ai, tag: aiTag, at: .cgSessionEventTap, type: .leftMouseDown)
                post(ai, tag: aiTag, at: .cgSessionEventTap, type: .leftMouseUp)
                settle()
                record(["kind": "overlap-gap", "human": xy(human), "cursor": xy(position())])
            }
            humanEvent(.leftMouseDragged, drag)
            humanEvent(.leftMouseUp, drag)
            let source = CGEventSource(stateID: .hidSystemState)
            source?.userData = controlTag
            let wheel = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                                wheelCount: 1, wheel1: -90, wheel2: 0, wheel3: 0)
            wheel?.location = drag
            wheel?.post(tap: .cghidEventTap)
            settle()
            record(["kind": "human", "type": CGEventType.scrollWheel.rawValue,
                    "target": xy(drag), "cursor": xy(position())])
        }
        record(["kind": "stroke", "mode": "baseline"])
        humanStroke(interleave: false)
        record(["kind": "stroke", "mode": "overlap"])
        humanStroke(interleave: true)
        let end = Date(timeIntervalSinceNow: 2)
        while started && relay.isRunning && Date() < end { settle() }
        if started && relay.isRunning { relay.terminate(); return 6 }
        record(["kind": "relay", "exit": started ? relay.terminationStatus : -1])
        return started && relay.terminationStatus == 0 ? 0 : 6
    }
    guard arguments.isEmpty else { return 2 }
    func measure(_ step: String, point: CGPoint, _ send: () -> Void) {
        CGWarpMouseCursorPosition(origin)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        contexts.forEach { $0.untaggedMoves = 0; $0.deadline = 0 }
        record(["kind": "begin", "step": step, "target": xy(point), "cursor": xy(position()), "pid": getpid()])
        send()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        record(["kind": "sample", "step": step, "cursor": xy(position()),
                "untagged": Dictionary(uniqueKeysWithValues: contexts.map { ($0.name, $0.untaggedMoves) })])
    }
    measure("warp", point: target) {
        record(["kind": "warp-result", "status": CGWarpMouseCursorPosition(target).rawValue])
    }
    measure("hid-allowed", point: target) { post(target, tag: controlTag, at: .cghidEventTap) }
    measure("session-allowed", point: target) {
        post(target, tag: controlTag, at: .cgSessionEventTap, state: .combinedSessionState)
    }
    measure("filter-session-hid", point: target) {
        session.deadline = clock() + 400_000_000
        post(target, tag: aiTag, at: .cghidEventTap)
    }
    measure("filter-session-post", point: target) {
        session.deadline = clock() + 400_000_000
        post(target, tag: aiTag, at: .cgSessionEventTap)
    }
    measure("filter-hid-post", point: target) {
        hid.deadline = clock() + 400_000_000
        post(target, tag: aiTag, at: .cghidEventTap)
    }
    measure("filter-session-stroke", point: second) {
        session.deadline = clock() + 400_000_000
        post(second, tag: aiTag, at: .cghidEventTap, type: .leftMouseDown)
        post(second, tag: aiTag, at: .cghidEventTap, type: .leftMouseUp)
        post(target, tag: controlTag, at: .cghidEventTap)
    }
    measure("warp-restore", point: target) {
        let start = clock()
        CGWarpMouseCursorPosition(target)
        let deadline = start + 100_000_000
        while clock() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.008))
            let sampled = position()
            if sampled != origin {
                let detected = clock()
                let status = CGWarpMouseCursorPosition(origin)
                record(["kind": "restore", "detectedNs": detected - start, "returnedNs": clock() - start,
                        "sampled": xy(sampled), "after": xy(position()), "status": status.rawValue])
                break
            }
        }
    }
    return 0
}

exit(main())
