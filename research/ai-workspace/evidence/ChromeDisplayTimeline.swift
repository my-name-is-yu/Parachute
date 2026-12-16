import AppKit
import ApplicationServices

private typealias Connection = @convention(c) () -> UInt32
private typealias Membership = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
private typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32

private func emit(_ kind: String, _ fields: [String: Any]) {
    var row = fields
    row["kind"] = kind
    row["ns"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    guard let bytes = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) else { return }
    print(String(decoding: bytes, as: UTF8.self))
    fflush(stdout)
}

private func reconfigured(_ id: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags,
                          _ context: UnsafeMutableRawPointer?) {
    emit("cg-display", ["id": id, "flags": flags.rawValue])
}

let args = CommandLine.arguments
let followsRelaunch = args.count == 2 && args[1] == "relaunch"
guard args.count == 2, let pid = followsRelaunch ? 0 : Int32(args[1]),
      let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let connection = dlsym(sky, "CGSMainConnectionID"),
      let member = dlsym(sky, "SLSCopySpacesForWindows"),
      let getID = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow")
else { exit(2) }
let app = NSApplication.shared
let chrome = followsRelaunch ? AXUIElementCreateSystemWide() : AXUIElementCreateApplication(pid)
if !followsRelaunch { AXUIElementSetMessagingTimeout(chrome, 0.1) }
let cid = unsafeBitCast(connection, to: Connection.self)()
private let membership = unsafeBitCast(member, to: Membership.self)
private let windowID = unsafeBitCast(getID, to: WindowID.self)
let physical = CGMainDisplayID()
var lastGeometry: Data?
var lastFocus: [Int32] = []

func sample(_ kind: String) {
    let p = CGDisplayBounds(physical)
    let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let windows = rows.compactMap { info -> [String: Any]? in
        guard let owner = info[kCGWindowOwnerPID as String] as? Int32,
              followsRelaunch ? info[kCGWindowOwnerName as String] as? String == "Google Chrome" : owner == pid,
              info[kCGWindowLayer as String] as? Int == 0,
              let id = info[kCGWindowNumber as String] as? UInt32,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return ["id": id, "pid": owner,
                "frame": [frame.minX, frame.minY, frame.width, frame.height],
                "spaces": membership(cid, 0x7, [id] as CFArray)?.takeRetainedValue() as Any? ?? NSNull(),
                "onScreen": info[kCGWindowIsOnscreen as String] as? Bool ?? false,
                "physical": frame.intersects(p), "alpha": info[kCGWindowAlpha as String] as? Double ?? -1]
    }
    let screens: [[String: Any]] = NSScreen.screens.map { screen in
        ["id": screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? 0,
         "frame": [screen.frame.minX, screen.frame.minY, screen.frame.width, screen.frame.height]]
    }
    let fields: [String: Any] = ["windows": windows, "screens": screens, "primary": CGMainDisplayID(),
        "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0]
    let data = try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
    if kind != "geometry" || data != lastGeometry {
        emit(kind, fields)
        lastGeometry = data
    }
}

func focus() {
    var value: CFTypeRef?
    var id: UInt32 = 0
    let status = AXUIElementCopyAttributeValue(chrome, kAXFocusedWindowAttribute as CFString, &value)
    if status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
        _ = windowID(value as! AXUIElement, &id)
    }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    let current = [front, Int32(bitPattern: id), status.rawValue]
    if current != lastFocus {
        emit("focus", ["front": front, "id": id, "status": status.rawValue])
        lastFocus = current
    }
}

func created(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString,
             _ context: UnsafeMutableRawPointer?) {
    var id: UInt32 = 0
    let status = windowID(element, &id)
    emit("ax-window-created", ["id": id, "status": status])
}

var windowObserver: AXObserver?
if !followsRelaunch, AXObserverCreate(pid, created, &windowObserver) == .success, let windowObserver {
    let status = AXObserverAddNotification(windowObserver, chrome, kAXWindowCreatedNotification as CFString, nil)
    emit("ax-observer", ["status": status.rawValue])
    if status == .success {
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(windowObserver), .commonModes)
    }
}

guard CGDisplayRegisterReconfigurationCallback(reconfigured, nil) == .success else { exit(3) }
let screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                      object: app, queue: .main) { _ in sample("appkit-displays") }
sample("ready")
if !followsRelaunch { focus() }
let geometryTimer = Timer.scheduledTimer(withTimeInterval: 0.010, repeats: true) { _ in sample("geometry") }
let focusTimer = followsRelaunch ? nil : Timer.scheduledTimer(withTimeInterval: 0.070, repeats: true) { _ in focus() }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 100))
geometryTimer.invalidate()
focusTimer?.invalidate()
NotificationCenter.default.removeObserver(screens)
CGDisplayRemoveReconfigurationCallback(reconfigured, nil)
