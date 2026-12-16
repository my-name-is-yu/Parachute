import AppKit
import ApplicationServices

private typealias Connection = @convention(c) () -> UInt32
private typealias MoveSpace = @convention(c) (UInt32, CFArray, UInt64) -> Void
private typealias SpaceList = @convention(c) (UInt32, CFArray, CFArray) -> Void
private typealias CopySpaces = @convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?
private typealias CopyDisplays = @convention(c) (UInt32) -> Unmanaged<CFArray>?
private typealias Order = @convention(c) (UInt32, UInt32, Int32, UInt32) -> Int32
private typealias Level = @convention(c) (UInt32, UInt32, Int32) -> Int32
private typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32

private func load<T>(_ handle: UnsafeMutableRawPointer, _ name: String, _: T.Type) -> T? {
    dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
}

private func ax(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var raw: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success ? raw : nil
}

private func emit(_ row: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) else { exit(5) }
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

let args = CommandLine.arguments
guard (3...4).contains(args.count), let pid = Int32(args[1]), let wid = UInt32(args[2]), AXIsProcessTrusted(),
      let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
      let connection = load(sky, "CGSMainConnectionID", Connection.self),
      let copy = load(sky, "SLSCopySpacesForWindows", CopySpaces.self),
      let getID = load(UnsafeMutableRawPointer(bitPattern: -2)!, "_AXUIElementGetWindow", WindowID.self)
else { exit(2) }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 0.5)
guard let windows = ax(app, kAXWindowsAttribute) as? [AXUIElement],
      let window = windows.first(where: { element in
          var id: UInt32 = 0
          return getID(element, &id) == 0 && id == wid
      }),
      let title = ax(window, kAXTitleAttribute) as? String,
      (args.count == 4 ? args[3] == title :
       title.hasPrefix("Parachute Takeover B") || title.hasPrefix("Parachute Debugger "))
else { exit(3) }
let cid = connection()
let ids = [NSNumber(value: wid)] as CFArray

func frame(_ row: [String: Any]?) -> [CGFloat]? {
    guard let bounds = row?[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
    return [rect.minX, rect.minY, rect.width, rect.height]
}

func state() -> [String: Any] {
    let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, wid) as? [[String: Any]]
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let axFocused = ax(app, kAXFocusedWindowAttribute)
    var focusedID: UInt32 = 0
    var focusedTitle: String?
    if let axFocused, CFGetTypeID(axFocused) == AXUIElementGetTypeID() {
        let focused = axFocused as! AXUIElement
        _ = getID(focused, &focusedID)
        focusedTitle = ax(focused, kAXTitleAttribute) as? String
    }
    var position = CGPoint.zero
    var axPosition: [CGFloat]?
    if let raw = ax(window, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID(),
       AXValueGetValue(raw as! AXValue, .cgPoint, &position) {
        axPosition = [position.x, position.y]
    }
    let onscreen = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    return [
        "frame": frame(rows?.first) as Any? ?? NSNull(),
        "layer": rows?.first?[kCGWindowLayer as String] as Any? ?? NSNull(),
        "listedOnScreen": onscreen.contains { $0[kCGWindowNumber as String] as? UInt32 == wid },
        "spaces": copy(cid, 0x7, ids)?.takeRetainedValue() as Any? ?? NSNull(),
        "front": front as Any? ?? NSNull(), "chromeAXFocusedWID": focusedID,
        "chromeAXFocusedTitle": focusedTitle as Any? ?? NSNull(), "axPosition": axPosition as Any? ?? NSNull(),
        "minimized": ax(window, kAXMinimizedAttribute) as? Bool as Any? ?? NSNull(),
        "onScreenOrder": onscreen.filter {
            (($0[kCGWindowOwnerPID as String] as? Int32) == pid || ($0[kCGWindowOwnerPID as String] as? Int32) == front) &&
            ($0[kCGWindowLayer as String] as? Int) == 0
        }.compactMap { $0[kCGWindowNumber as String] as? UInt32 }
    ]
}

func dockNodes(_ root: AXUIElement, depth: Int = 5) -> [AXUIElement] {
    guard depth > 0 else { return [] }
    let children = ax(root, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children + children.flatMap { dockNodes($0, depth: depth - 1) }
}

func dockMenuRestore(_ dock: AXUIElement, title: String) -> Any {
    let apps = dockNodes(dock).filter {
        ax($0, kAXRoleAttribute) as? String == "AXDockItem" &&
        ax($0, kAXTitleAttribute) as? String == "Google Chrome"
    }
    guard apps.count == 1, let item = apps.first else { return "no unique Chrome Dock item" }
    let opened = AXUIElementPerformAction(item, "AXShowMenu" as CFString)
    guard opened == .success else { return ["open": opened.rawValue] }
    defer { _ = AXUIElementPerformAction(item, "AXCancel" as CFString) }
    let expected = Set([title, "Parachute Takeover B"])
    for _ in 0..<10 {
        let nodes = dockNodes(item) + dockNodes(dock)
        var candidates: [AXUIElement] = []
        for node in nodes where ax(node, kAXRoleAttribute) as? String == kAXMenuItemRole {
            if let name = ax(node, kAXTitleAttribute) as? String, expected.contains(name),
               !candidates.contains(where: { CFEqual($0, node) }) {
                candidates.append(node)
            }
        }
        if candidates.count == 1 {
            return ["open": opened.rawValue,
                    "press": AXUIElementPerformAction(candidates[0], kAXPressAction as CFString).rawValue]
        }
        if candidates.count > 1 { return "ambiguous B window menu item" }
        Thread.sleep(forTimeInterval: 0.1)
    }
    return "B window menu item not exposed"
}

while let line = readLine() {
    let fields = line.split(separator: " ")
    guard let op = fields.first else { continue }
    let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    var result: Any = NSNull()
    if op == "pos", fields.count == 3, let x = Double(fields[1]), let y = Double(fields[2]),
       x.isFinite, y.isFinite {
        var point = CGPoint(x: x, y: y)
        if let value = AXValueCreate(.cgPoint, &point) {
            result = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value).rawValue
        }
    } else if op == "sample-ax" {
        result = ax(window, kAXTitleAttribute) as? String ?? ""
    } else if op == "minimize" || op == "restore" || op == "restore-blind" {
        result = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString,
                                             op == "minimize" ? kCFBooleanTrue : kCFBooleanFalse).rawValue
    } else if op == "move-space", fields.count == 2, let space = UInt64(fields[1]),
              let move = load(sky, "SLSMoveWindowsToManagedSpace", MoveSpace.self) {
        move(cid, ids, space)
        result = "called (void)"
    } else if ["add-space", "remove-space"].contains(op), fields.count == 2, let space = UInt64(fields[1]),
              let mutate = load(sky, op == "add-space" ? "SLSAddWindowsToSpaces" : "SLSRemoveWindowsFromSpaces",
                                SpaceList.self) {
        mutate(cid, ids, [NSNumber(value: space)] as CFArray)
        result = "called (void)"
    } else if op == "below", fields.count == 2, let relative = UInt32(fields[1]), relative != wid,
              let order = load(sky, "SLSOrderWindow", Order.self) {
        result = order(cid, wid, -1, relative)
    } else if op == "order-in", fields.count == 1, ax(window, kAXMinimizedAttribute) as? Bool == true,
              let order = load(sky, "SLSOrderWindow", Order.self) {
        result = order(cid, wid, 1, 0)
    } else if op == "float", fields.count == 1, ax(window, kAXMinimizedAttribute) as? Bool == true,
              let level = load(sky, "SLSSetWindowLevel", Level.self) {
        result = level(cid, wid, CGWindowLevelForKey(.floatingWindow))
    } else if ["dock-restore", "dock-menu"].contains(op), fields.count == 1,
              ax(window, kAXMinimizedAttribute) as? Bool == true,
              let title = ax(window, kAXTitleAttribute) as? String,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        if op == "dock-menu" {
            result = dockMenuRestore(root, title: title)
        } else {
            let matches = dockNodes(root).filter {
                ax($0, kAXTitleAttribute) as? String == title &&
                ax($0, kAXSubroleAttribute) as? String == "AXMinimizedWindowDockItem"
            }
            result = matches.count == 1
                ? AXUIElementPerformAction(matches[0], kAXPressAction as CFString).rawValue as Any
                : "no unique minimized Dock item (\(matches.count))" as Any
        }
    } else if op == "display-space", fields.count == 2, let display = UInt32(fields[1]),
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
              let name = CFUUIDCreateString(nil, uuid) as String?,
              let displays = load(sky, "SLSCopyManagedDisplaySpaces", CopyDisplays.self),
              let rows = displays(cid)?.takeRetainedValue() as? [[String: Any]],
              let current = rows.first(where: {
                  ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(name) == .orderedSame
              })?["Current Space"] as? [String: Any], let space = current["id64"] as? UInt64 {
        result = space
    } else if op == "state" {
        result = "read"
    }
    let returned = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    if op == "restore-blind" || op == "sample-ax" {
        emit(["op": line, "started": started, "returned": returned, "result": result])
    } else {
        if op != "state" { Thread.sleep(forTimeInterval: 0.45) }
        emit(["op": line, "started": started, "returned": returned, "result": result, "state": state()])
    }
}
