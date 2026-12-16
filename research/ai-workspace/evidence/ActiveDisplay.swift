import AppKit
import Carbon

private typealias Connection = @convention(c) () -> UInt32
private typealias MenuDisplay = @convention(c) (UInt32) -> Unmanaged<CFString>?
private typealias ManagedDisplays = @convention(c) (UInt32) -> Unmanaged<CFArray>?
private typealias Membership = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?

private func emit(_ row: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: row, options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

@main private struct ActiveDisplay {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.count == 2 && ["switch", "input-switch"].contains(args[1]) {
            guard CGPreflightPostEventAccess() else { exit(2) }
            let appSwitch = args[1] == "switch"
            let modifier = appSwitch ? kVK_Command : kVK_Control
            let key = appSwitch ? kVK_Tab : kVK_Space
            let held: CGEventFlags = appSwitch ? .maskCommand : .maskControl
            for (code, type, flags): (Int, CGEventType, CGEventFlags) in [
                (modifier, .flagsChanged, held), (key, .keyDown, held),
                (key, .keyUp, held), (modifier, .flagsChanged, [])
            ] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code),
                                          keyDown: type != .keyUp) else { exit(2) }
                event.type = type
                event.flags = flags
                event.post(tap: .cghidEventTap)
                Thread.sleep(forTimeInterval: 0.09)
            }
            return
        }
        guard args.count == 3 || (args.count == 4 && args[1] == "watch"),
              ["snapshot", "watch"].contains(args[1]), let wid = UInt32(args[2]),
              let duration = args.count == 4 ? Double(args[3]) : 12,
              duration.isFinite, duration > 0,
              let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let rawConnection = dlsym(sky, "CGSMainConnectionID"),
              let rawMenu = dlsym(sky, "SLSCopyActiveMenuBarDisplayIdentifier"),
              let rawDisplays = dlsym(sky, "SLSCopyManagedDisplaySpaces"),
              let rawMembership = dlsym(sky, "SLSCopySpacesForWindows")
        else { exit(2) }
        _ = NSApplication.shared
        let cid = unsafeBitCast(rawConnection, to: Connection.self)()
        let menu = unsafeBitCast(rawMenu, to: MenuDisplay.self)
        let managed = unsafeBitCast(rawDisplays, to: ManagedDisplays.self)
        let membership = unsafeBitCast(rawMembership, to: Membership.self)
        let ids = [NSNumber(value: wid)] as CFArray
        let center = NSWorkspace.shared.notificationCenter
        var previous: Data?
        func sample(_ kind: String) {
            let began = mach_absolute_time()
            let menuID = menu(cid)?.takeRetainedValue() as String?
            let menuRead = mach_absolute_time()
            let spaceRows = managed(cid)?.takeRetainedValue() as? [[String: Any]]
            let displays: [[String: Any]] = NSScreen.screens.compactMap { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                      let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
                      let name = CFUUIDCreateString(nil, uuid) as String? else { return nil }
                let identifier = id == CGMainDisplayID() ? "Main" : name
                let row = spaceRows?.first {
                    guard let value = $0["Display Identifier"] as? String else { return false }
                    return [identifier, name].contains { $0.caseInsensitiveCompare(value) == .orderedSame }
                }
                let current = (row?["Current Space"] as? [String: Any])?["id64"]
                return ["id": id, "uuid": name, "currentSpace": current ?? NSNull()]
            }
            let state: [String: Any] = [
                "menuBar": menuID as Any? ?? NSNull(), "primary": CGMainDisplayID(),
                "appKitMain": NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? 0,
                "displays": displays, "separate": NSScreen.screensHaveSeparateSpaces,
                "membership": membership(cid, 0x7, ids)?.takeRetainedValue() as Any? ?? NSNull(),
                "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                "cursor": (CGEvent(source: nil)?.location).map { [$0.x, $0.y] } ?? []
            ]
            let signature = try! JSONSerialization.data(withJSONObject: state, options: .sortedKeys)
            emit(["kind": kind, "began": began, "menuRead": menuRead, "ended": mach_absolute_time(),
                  "state": signature == previous && kind == "poll" ? NSNull() as Any : state])
            previous = signature
        }
        if args[1] == "snapshot" {
            sample("snapshot")
            return
        }
        let observer = center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                          object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { sample("active-space-change") }
        }
        sample("ready")
        let timer = Timer.scheduledTimer(withTimeInterval: 0.012, repeats: true) { _ in
            MainActor.assumeIsolated { sample("poll") }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: duration))
        timer.invalidate()
        center.removeObserver(observer)
    }
}
