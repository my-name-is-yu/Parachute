import AppKit
import ApplicationServices
import Darwin

private typealias Post = @convention(c) (pid_t, CGEvent) -> Void
private typealias Connection = @convention(c) () -> UInt32
private typealias Owner = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<UInt32>) -> Int32
private typealias PSN = @convention(c) (UInt32, UnsafeMutableRawPointer) -> Int32
private typealias Record = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> Int32
private typealias WindowLocation = @convention(c) (CGEvent, CGPoint) -> Void

@main
@MainActor
struct SkyLight {
    static func main() {
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        guard let handle = dlopen(path, RTLD_LAZY) else { emit("refused", ["reason": "missing SkyLight"]); exit(3) }
        defer { dlclose(handle) }
        func resolve<F>(_ name: String, _ type: F.Type) -> F? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        let post = resolve("SLEventPostToPid", Post.self)
        let connection = resolve("CGSMainConnectionID", Connection.self)
        let owner = resolve("SLSGetWindowOwner", Owner.self)
        let serial = resolve("SLSGetConnectionPSN", PSN.self)
        let record = resolve("SLPSPostEventRecordTo", Record.self)
        let windowLocation = resolve("CGEventSetWindowLocation", WindowLocation.self)
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["env"] {
            emit("skylight-symbols", ["post": post != nil, "lookup": connection != nil && owner != nil && serial != nil,
                                     "record": record != nil, "windowLocation": windowLocation != nil])
            return
        }
        guard args.count == 7, args[0] == "agent", let pid = Int32(args[2]), let wid = UInt32(args[3]),
              let location = point(args[5...6]), let post, AXIsProcessTrusted(), CGPreflightPostEventAccess(),
              labWindow(pid, Int(wid)),
              let window = windows().first(where: {
                  $0[kCGWindowNumber as String] as? UInt32 == wid && $0[kCGWindowOwnerPID as String] as? Int32 == pid
              }) else { emit("refused", ["reason": "SkyLight probe setup"]); exit(3) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard (ax(app, "AXWindows") as? [AXUIElement])?.contains(where: {
            ax($0, "AXTitle") as? String == "B"
        }) == true else { emit("refused", ["reason": "not the B fixture"]); exit(3) }
        let method = args[1], op = args[4]
        guard ["sky", "sky-wid", "sky-focus"].contains(method) else { exit(2) }
        let events = actionEvents(op, location)
        guard !events.isEmpty else { exit(2) }
        if method == "sky-focus" {
            guard let connection, let owner, let serial, let record else { exit(3) }
            var ownerID: UInt32 = 0
            var psn: UInt64 = 0
            guard owner(connection(), wid, &ownerID) == 0, ownerID != 0,
                  serial(ownerID, &psn) == 0 else { emit("refused", ["reason": "PSN lookup failed"]); exit(3) }
            for kind: UInt8 in [0x0d, 0x01, 0x02] {
                var bytes = [UInt8](repeating: 0, count: 0xf8)
                bytes[0x04] = 0xf8
                bytes[0x08] = kind
                withUnsafeBytes(of: wid.littleEndian) { bytes[0x3c..<0x40].replaceSubrange(0x3c..<0x40, with: $0) }
                if kind == 0x0d { bytes[0x8a] = 1 } else {
                    bytes[0x3a] = 0x10
                    bytes.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 16))
                }
                let status = bytes.withUnsafeBytes { buffer in
                    withUnsafePointer(to: &psn) { key in
                        buffer.baseAddress.map { record(key, $0) } ?? -1
                    }
                }
                emit("focus-record", ["event": kind, "status": status])
                guard status == 0 else { exit(4) }
                if kind == 0x0d { usleep(120_000) }
            }
        }
        emit("agent-send", ["method": method, "op": op, "events": events.count])
        for event in events {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: agentTag)
            if method != "sky", op != "text" {
                for field in [CGEventField.mouseEventWindowUnderMousePointer,
                              .mouseEventWindowUnderMousePointerThatCanHandleThisEvent] {
                    event.setIntegerValueField(field, value: Int64(wid))
                }
                if let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                   let x = bounds["X"], let y = bounds["Y"] {
                    windowLocation?(event, CGPoint(x: location.x - x, y: location.y - y))
                }
            }
            post(pid, event)
            usleep(op == "text" ? 1_000 : 15_000)
        }
        emit("agent-result", ["op": op, "status": "posted, not delivery ack"])
    }
}
