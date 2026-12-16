import ApplicationServices
import Foundation

typealias GetID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
guard CommandLine.arguments.count == 4 || (CommandLine.arguments.count == 5 && CommandLine.arguments[4] == "hidden-only"),
      let pid = Int32(CommandLine.arguments[1]),
      let x = Double(CommandLine.arguments[2]), let y = Double(CommandLine.arguments[3]),
      let symbol = dlsym(dlopen(nil, RTLD_LAZY), "_AXUIElementGetWindow") else { exit(2) }
let getID = unsafeBitCast(symbol, to: GetID.self)
let destination = CGPoint(x: x, y: y)
let app = AXUIElementCreateApplication(pid)
let hiddenOnly = CommandLine.arguments.count == 5
AXUIElementSetMessagingTimeout(app, 0.5)
var observer: AXObserver?

func emit(_ fields: [String: Any]) {
    var row = fields
    row["ns"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    print(String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self))
    fflush(stdout)
}

func isAppHidden() -> Bool? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXHiddenAttribute as CFString, &raw) == .success else { return nil }
    return raw as? Bool
}

guard AXObserverCreate(pid, { _, window, _, _ in
    var id: UInt32 = 0
    let idStatus = getID(window, &id)
    emit(["kind": "notification", "id": id, "status": idStatus])
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &raw) == .success,
          raw as? String == (kAXStandardWindowSubrole as String) else { return }
    var point = destination
    guard let value = AXValueCreate(.cgPoint, &point) else { return }
    if hiddenOnly {
        let hidden = isAppHidden()
        emit(["kind": "pre-move-hidden", "id": id, "hidden": hidden.map { $0 as Any } ?? NSNull()])
        guard idStatus == 0, id != 0, hidden == true else { return }
    }
    let status = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    emit(["kind": "move-return", "id": id, "status": status.rawValue])
    if hiddenOnly {
        emit(["kind": "post-move-hidden", "id": id, "hidden": isAppHidden().map { $0 as Any } ?? NSNull()])
    }
}, &observer) == .success, let observer,
      AXObserverAddNotification(observer, app, kAXWindowCreatedNotification as CFString, nil) == .success else { exit(3) }
CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .commonModes)
emit(["kind": "ready"])
CFRunLoopRun()
