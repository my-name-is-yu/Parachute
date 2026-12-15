import ApplicationServices
import Darwin

private typealias Post = @convention(c) (pid_t, CGEvent) -> Void
private typealias Connection = @convention(c) () -> UInt32
private typealias Owner = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<UInt32>) -> Int32
private typealias PSN = @convention(c) (UInt32, UnsafeMutableRawPointer) -> Int32
private typealias FrontPSN = @convention(c) (UnsafeMutableRawPointer) -> Int32
private typealias Record = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> Int32
private typealias WindowLocation = @convention(c) (CGEvent, Double, Double) -> Void
private typealias StampField = @convention(c) (CGEvent, UInt32, Int64) -> Void

func cuaClick(_ pid: pid_t, _ window: UInt32, _ target: CGPoint, _ origin: CGPoint,
              focus: Bool, primer: Bool) -> Bool {
    guard CGPreflightPostEventAccess(),
          let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    else { return false }
    defer { dlclose(handle) }
    func load<F>(_ name: String, _ type: F.Type) -> F? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }
    guard let post = load("SLEventPostToPid", Post.self),
          let stamp = load("SLEventSetIntegerValueField", StampField.self),
          let setLocation = load("CGEventSetWindowLocation", WindowLocation.self),
          let source = CGEventSource(stateID: .hidSystemState) else { return false }
    if focus {
        guard let front = load("_SLPSGetFrontProcess", FrontPSN.self),
              let connection = load("CGSMainConnectionID", Connection.self),
              let owner = load("SLSGetWindowOwner", Owner.self),
              let psn = load("SLSGetConnectionPSN", PSN.self),
              let record = load("SLPSPostEventRecordTo", Record.self) else { return false }
        var frontPSN: UInt64 = 0
        var targetPSN: UInt64 = 0
        var ownerID: UInt32 = 0
        guard front(&frontPSN) == 0, owner(connection(), window, &ownerID) == 0,
              ownerID != 0, psn(ownerID, &targetPSN) == 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x08] = 0x0d
        bytes[0x8a] = 1
        withUnsafeBytes(of: window.littleEndian) { bytes[0x3c..<0x40].replaceSubrange(0x3c..<0x40, with: $0) }
        let status = bytes.withUnsafeBytes { record(&targetPSN, $0.baseAddress!) }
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
