import AppKit
import ApplicationServices

typealias Notify = @convention(c) (UInt32, UnsafeRawPointer?, Int, UnsafeRawPointer?, UInt32) -> Void
typealias SystemNotify = @convention(c) (UInt32, UnsafeRawPointer?, UInt32, UnsafeRawPointer?) -> Void
typealias Connection = @convention(c) () -> UInt32
typealias Membership = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
typealias Bind = @convention(c) (UInt32, CFDictionary) -> Void
typealias BindCompat = @convention(c) (UInt32, CFDictionary) -> Int32
typealias Move = @convention(c) (UInt32, CFArray, UInt64) -> Void
typealias AddRemove = @convention(c) (UInt32, UInt64, CFArray, UInt32) -> Void
typealias Add = @convention(c) (UInt32, CFArray, CFArray) -> Void
typealias Workspace = @convention(c) (UInt32, UnsafePointer<UInt32>, Int32, Int32) -> Int32
typealias Alpha = @convention(c) (UInt32, UInt32, Float) -> Int32
typealias GetAlpha = @convention(c) (UInt32, UInt32, UnsafeMutablePointer<Float>) -> Int32
typealias Order = @convention(c) (UInt32, UInt32, Int32, UInt32) -> Int32

final class BirthCallback {
    let receive: (AXUIElement) -> Void

    init(_ receive: @escaping (AXUIElement) -> Void) {
        self.receive = receive
    }
}

let args = CommandLine.arguments
guard args.count >= 2,
      let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { exit(2) }

func require<T>(_ name: String, _: T.Type) -> T {
    guard let p = dlsym(sky, name) else {
        emit("missing", ["symbol": name])
        exit(3)
    }
    return unsafeBitCast(p, to: T.self)
}

func emit(_ kind: String, _ fields: [String: Any] = [:]) {
    var row = fields
    row["kind"] = kind
    row["ns"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let bytes = try! JSONSerialization.data(withJSONObject: row, options: .sortedKeys)
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
}

let cid = require("CGSMainConnectionID", Connection.self)()
let membership = require("SLSCopySpacesForWindows", Membership.self)
let getAlpha = require("SLSGetWindowAlpha", GetAlpha.self)

func sample(_ wid: UInt32) -> [String: Any] {
    let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]] ?? []
    let row = rows.first ?? [:]
    var alpha: Float = -1
    let status = getAlpha(cid, wid, &alpha)
    return ["id": wid, "spaces": membership(cid, 7, [wid] as CFArray)?.takeRetainedValue() as Any? ?? NSNull(),
            "onScreen": row[kCGWindowIsOnscreen as String] ?? false,
            "frame": row[kCGWindowBounds as String] ?? NSNull(),
            "alpha": row[kCGWindowAlpha as String] ?? NSNull(), "alphaStatus": status,
            "slsAlpha": status == 0 ? alpha as Any : NSNull()]
}

func apply(_ action: String, _ wid: UInt32, _ space: UInt64) -> Any {
    let ids = [wid] as CFArray
    switch action {
    case "move":
        require("SLSMoveWindowsToManagedSpace", Move.self)(cid, ids, space)
    case "swap":
        require("SLSSpaceAddWindowsAndRemoveFromSpaces", AddRemove.self)(cid, space, ids, 7)
    case "add":
        require("CGSAddWindowsToSpaces", Add.self)(cid, ids, [space] as CFArray)
    case "workspace":
        var id = wid
        return require("SLSSetWindowListWorkspace", Workspace.self)(cid, &id, 1, Int32(space))
    case "alpha":
        return require("SLSSetWindowAlpha", Alpha.self)(cid, wid, 0)
    case "order":
        return require("SLSOrderWindow", Order.self)(cid, wid, 0, 0)
    case "control":
        break
    default:
        exit(2)
    }
    return NSNull()
}

func restore(_ action: String, _ wid: UInt32) {
    if action == "alpha" {
        _ = require("SLSSetWindowAlpha", Alpha.self)(cid, wid, 1)
    } else if action == "order", sample(wid)["onScreen"] as? Bool == false {
        _ = require("SLSOrderWindow", Order.self)(cid, wid, 1, 0)
    }
}

func subscribe() {
    typealias Register = @convention(c) (UInt32, Notify, UInt32, UnsafeRawPointer?) -> Int32
    typealias RegisterSystem = @convention(c) (SystemNotify, UInt32, UnsafeRawPointer?) -> Int32
    let register = require("SLSRegisterConnectionNotifyProc", Register.self)
    let system = require("SLSRegisterNotifyProc", RegisterSystem.self)
    let callback: Notify = { type, _, size, _, id in
        emit("notify", ["route": "connection", "type": type, "bytes": size, "cid": id])
    }
    let systemCallback: SystemNotify = { type, _, size, _ in
        emit("notify", ["route": "system", "type": type, "bytes": size])
    }
    for type: UInt32 in [802, 803, 804, 808, 811, 1000, 1001, 1002, 1003] {
        emit("register", ["route": "connection", "type": type, "status": register(cid, callback, type, nil)])
    }
    for type: UInt32 in [811, 1000, 1001, 1002, 1003] {
        emit("register", ["route": "system", "type": type, "status": system(systemCallback, type, nil)])
    }
}

if args[1] == "binding" || args[1] == "binding-compat" {
    guard args.count == 4, UUID(uuidString: args[3]) != nil,
          CFPreferencesCopyAppValue("app-bindings" as CFString, "com.apple.spaces" as CFString) == nil else { exit(2) }
    let map = [args[2].lowercased(): args[3]] as CFDictionary
    let cleared = [:] as CFDictionary
    if args[1] == "binding" {
        let bind = require("CGSSessionSetCurrentSessionWorkspaceApplicationBindings", Bind.self)
        bind(cid, map)
        emit("bound", ["status": NSNull()])
        _ = readLine()
        bind(cid, cleared)
        emit("cleared", ["status": NSNull()])
    } else {
        let bind = require("SLSSessionSetApplicationBindingsForWorkspaces", BindCompat.self)
        emit("bound", ["status": bind(cid, map)])
        _ = readLine()
        emit("cleared", ["status": bind(cid, cleared)])
    }
    exit(0)
}

guard args.count == 5, let pid = Int32(args[2]), let space = UInt64(args[4]), space <= Int32.max else { exit(2) }
let action = args[3]
var target: UInt32 = 0
func measure(_ wid: UInt32) {
    target = wid
    emit("before", sample(wid))
    let status = apply(action, wid, space)
    emit("returned", ["action": action, "status": status])
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
        emit("settled", sample(wid))
        restore(action, wid)
        emit("restored", sample(wid))
    }
}

_ = NSApplication.shared
subscribe()
if args[1] == "owner" {
    NSApplication.shared.setActivationPolicy(.accessory)
    emit("ready", ["pid": ProcessInfo.processInfo.processIdentifier])
    let window = NSWindow(contentRect: NSRect(x: 710, y: 350, width: 470, height: 340),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.backgroundColor = .magenta
    window.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { measure(UInt32(window.windowNumber)) }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.2))
    window.orderOut(nil)
    window.close()
    exit(0)
}

guard args[1] == "watch", pid > 0,
      let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else { exit(2) }
let windowID = unsafeBitCast(address, to: WindowID.self)
let app = AXUIElementCreateApplication(pid)
let existing = Set((CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]] ?? []).compactMap {
    $0[kCGWindowOwnerPID as String] as? Int32 == pid ? $0[kCGWindowNumber as String] as? UInt32 : nil
})
let callback = BirthCallback { window in
    let received = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    var id: UInt32 = 0
    let status = windowID(window, &id)
    guard status == 0, id != 0, !existing.contains(id), target == 0 else { return }
    emit("ax-created", ["id": id, "receivedNs": received])
    measure(id)
}
var observer: AXObserver?
guard AXObserverCreate(pid, { _, window, _, context in
    if let context { Unmanaged<BirthCallback>.fromOpaque(context).takeUnretainedValue().receive(window) }
}, &observer) == .success, let observer,
AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString,
                          Unmanaged.passUnretained(callback).toOpaque()) == .success else { exit(4) }
CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .commonModes)
var first = Set<UInt32>()
let timer = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in
    for row in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? [] {
        guard row[kCGWindowOwnerPID as String] as? Int32 == pid,
              row[kCGWindowLayer as String] as? Int == 0,
              let wid = row[kCGWindowNumber as String] as? UInt32,
              !existing.contains(wid), first.insert(wid).inserted else { continue }
        emit("first-polled-on-screen", sample(wid))
    }
}
emit("ready", ["pid": pid])
RunLoop.main.run(until: Date(timeIntervalSinceNow: 4))
timer.invalidate()
