import ApplicationServices
import Darwin
import Foundation

private typealias Post = @convention(c) (pid_t, CGEvent) -> Void
private typealias Connection = @convention(c) () -> UInt32
private typealias Owner = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<UInt32>) -> Int32
private typealias PSN = @convention(c) (UInt32, UnsafeMutableRawPointer) -> Int32
private typealias FrontPSN = @convention(c) (UnsafeMutableRawPointer) -> Int32
private typealias Record = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> Int32
private typealias WindowLocation = @convention(c) (CGEvent, Double, Double) -> Void
private typealias StampField = @convention(c) (CGEvent, UInt32, Int64) -> Void
private typealias Move = @convention(c) (UInt32, UInt32, UnsafePointer<CGPoint>) -> Int32
private typealias ManagedSpaces = @convention(c) (UInt32) -> Unmanaged<CFArray>?
private typealias WindowSpaces = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
private typealias MoveToSpace = @convention(c) (UInt32, CFArray, UInt64) -> Void
private typealias AddToSpaces = @convention(c) (UInt32, CFArray, CFArray) -> Void

private let skyPath = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

private func load<F>(_ handle: UnsafeMutableRawPointer, _ name: String, _ type: F.Type) -> F? {
    dlsym(handle, name).map { unsafeBitCast($0, to: type) }
}

func skyDisplaySpaces() -> [[String: Any]]? {
    guard let handle = dlopen(skyPath, RTLD_LAZY) else { return nil }
    defer { dlclose(handle) }
    guard let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let copy = load(handle, "CGSCopyManagedDisplaySpaces", ManagedSpaces.self)
            ?? load(handle, "SLSCopyManagedDisplaySpaces", ManagedSpaces.self),
          let displays = copy(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
    return displays.map { display in
        let current = display["Current Space"] as? [String: Any]
        return ["display": display["Display Identifier"] as? String ?? "",
                "current": current?["id64"] as? UInt64 ?? 0,
                "spaces": (display["Spaces"] as? [[String: Any]] ?? []).compactMap { $0["id64"] as? UInt64 }]
    }
}

func skyWindowSpaces(_ window: UInt32) -> [UInt64]? {
    guard let handle = dlopen(skyPath, RTLD_LAZY) else { return nil }
    defer { dlclose(handle) }
    guard let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let copy = load(handle, "SLSCopySpacesForWindows", WindowSpaces.self) else { return nil }
    return copy(connection(), 0x7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [UInt64]
}

func skyMoveToSpace(_ window: UInt32, _ space: UInt64) -> Bool {
    guard let handle = dlopen(skyPath, RTLD_LAZY) else { return false }
    defer { dlclose(handle) }
    guard let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let move = load(handle, "SLSMoveWindowsToManagedSpace", MoveToSpace.self) else { return false }
    move(connection(), [NSNumber(value: window)] as CFArray, space)
    return true
}

func skyAddToSpace(_ window: UInt32, _ space: UInt64) -> Bool {
    guard let handle = dlopen(skyPath, RTLD_LAZY) else { return false }
    defer { dlclose(handle) }
    guard let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let add = load(handle, "SLSAddWindowsToSpaces", AddToSpaces.self) else { return false }
    add(connection(), [NSNumber(value: window)] as CFArray, [NSNumber(value: space)] as CFArray)
    return true
}

func skyMove(_ window: UInt32, _ target: CGPoint, symbol: String) -> Int32? {
    guard ["SLSMoveWindow", "CGSMoveWindow"].contains(symbol),
          let handle = dlopen(skyPath, RTLD_LAZY) else { return nil }
    defer { dlclose(handle) }
    guard let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let move = load(handle, symbol, Move.self) else { return nil }
    var point = target
    return move(connection(), window, &point)
}

func skyFocus(_ window: UInt32, makeKey: Bool = false) -> Int32? {
    guard let handle = dlopen(skyPath, RTLD_LAZY) else { return nil }
    defer { dlclose(handle) }
    guard let front = load(handle, "_SLPSGetFrontProcess", FrontPSN.self),
          let connection = load(handle, "CGSMainConnectionID", Connection.self),
          let owner = load(handle, "SLSGetWindowOwner", Owner.self),
          let psn = load(handle, "SLSGetConnectionPSN", PSN.self),
          let record = load(handle, "SLPSPostEventRecordTo", Record.self) else { return nil }
    var frontPSN: UInt64 = 0
    var targetPSN: UInt64 = 0
    var ownerID: UInt32 = 0
    guard front(&frontPSN) == 0, owner(connection(), window, &ownerID) == 0,
          ownerID != 0, psn(ownerID, &targetPSN) == 0 else { return nil }
    var bytes = [UInt8](repeating: 0, count: 0xf8)
    bytes[0x04] = 0xf8
    bytes[0x08] = 0x0d
    bytes[0x8a] = 1
    withUnsafeBytes(of: window.littleEndian) { bytes[0x3c..<0x40].replaceSubrange(0x3c..<0x40, with: $0) }
    let status = bytes.withUnsafeBytes { record(&targetPSN, $0.baseAddress!) }
    guard status == 0, makeKey else { return status }
    usleep(120_000)
    bytes[0x8a] = 0
    bytes[0x3a] = 0x10
    bytes.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 16))
    for kind: UInt8 in [0x01, 0x02] {
        bytes[0x08] = kind
        let keyStatus = bytes.withUnsafeBytes { record(&targetPSN, $0.baseAddress!) }
        emit("sky-key-record", ["event": kind, "status": keyStatus])
        if keyStatus != 0 { return keyStatus }
    }
    return 0
}

func cuaClick(_ pid: pid_t, _ window: UInt32, _ target: CGPoint, _ origin: CGPoint,
              focus: Bool, primer: Bool) -> Bool {
    guard CGPreflightPostEventAccess(),
          let handle = dlopen(skyPath, RTLD_LAZY)
    else { return false }
    defer { dlclose(handle) }
    guard let post = load(handle, "SLEventPostToPid", Post.self),
          let stamp = load(handle, "SLEventSetIntegerValueField", StampField.self),
          let setLocation = load(handle, "CGEventSetWindowLocation", WindowLocation.self),
          let source = CGEventSource(stateID: .hidSystemState) else { return false }
    if focus {
        guard let status = skyFocus(window) else { return false }
        emit("cua-focus", ["status": status])
        guard status == 0 else { return false }
        usleep(50_000)
    }
    let local = CGPoint(x: target.x - origin.x, y: target.y - origin.y)
    let off = CGPoint(x: -1, y: -1)
    let group = Int64(clock_gettime_nsec_np(CLOCK_REALTIME) % 1_000_000_000)
    var steps: [(CGEventType, CGPoint, CGPoint, Int64, Int64, useconds_t)] = [
        (.mouseMoved, target, local, 2, 0, 15_000),
    ]
    if primer {
        steps += [(.leftMouseDown, off, off, 1, 1, 1_000), (.leftMouseUp, off, off, 2, 1, 100_000)]
    }
    steps += [(.leftMouseDown, target, local, 3, 1, 1_000), (.leftMouseUp, target, local, 3, 1, 0)]
    for (kind, point, windowPoint, phase, clicks, delay) in steps {
        guard windows().contains(where: { $0[kCGWindowNumber as String] as? UInt32 == window &&
            $0[kCGWindowOwnerPID as String] as? Int32 == pid }),
              let event = CGEvent(mouseEventSource: source, mouseType: kind,
                                  mouseCursorPosition: point, mouseButton: .left) else { return false }
        for (field, value): (UInt32, Int64) in [(0, phase), (1, clicks), (3, 0), (7, 3), (40, Int64(pid)),
            (51, Int64(window)), (58, group), (91, Int64(window)), (92, Int64(window))] {
            stamp(event, field, value)
        }
        setLocation(event, windowPoint.x, windowPoint.y)
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: agentTag)
        post(pid, event)
        emit("cua-event", ["phase": phase, "type": kind.rawValue, "primer": point == off])
        if delay != 0 { usleep(delay) }
    }
    return true
}
