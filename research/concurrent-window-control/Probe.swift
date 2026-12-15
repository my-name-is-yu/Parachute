import AppKit
import ApplicationServices

func ax(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
    return result
}

func descendants(_ root: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 5 else { return [root] }
    let children = ax(root, "AXChildren") as? [AXUIElement] ?? []
    return [root] + children.flatMap { descendants($0, depth: depth + 1) }
}

@MainActor
func front() -> pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1 }

func topAmong(_ ids: [Int]) -> [Int] {
    windows().compactMap { $0[kCGWindowNumber as String] as? Int }.filter { ids.contains($0) }
}

func point(_ args: ArraySlice<String>) -> CGPoint? {
    let coords = args.compactMap(Double.init)
    guard coords.count == 2, coords.allSatisfy(\.isFinite) else { return nil }
    return CGPoint(x: coords[0], y: coords[1])
}

func actionEvents(_ operation: String, _ location: CGPoint) -> [CGEvent] {
    let source = CGEventSource(stateID: .privateState)
    switch operation {
    case "click":
        return [CGEventType.leftMouseDown, .leftMouseUp].compactMap {
            let event = CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: location, mouseButton: .left)
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            return event
        }
    case "scroll":
        let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                            wheel1: -120, wheel2: 0, wheel3: 0)
        event?.location = location
        return [event].compactMap { $0 }
    case "text":
        return targetText.flatMap { char -> [CGEvent] in
            let units = Array(String(char).utf16)
            return [true, false].compactMap { down in
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                return event
            }
        }
    default: return []
    }
}

func labProcess(_ pid: pid_t, executable: String = "fixture") -> Bool {
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
    let pathBytes = path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:))
    let target = URL(fileURLWithPath: String(decoding: pathBytes, as: UTF8.self)).resolvingSymlinksInPath()
    let expected = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent().appendingPathComponent(executable)
    return target == expected
}

func labWindow(_ pid: pid_t, _ wid: Int, executable: String = "fixture") -> Bool {
    labProcess(pid, executable: executable) && windows().contains {
        $0[kCGWindowNumber as String] as? Int == wid && $0[kCGWindowOwnerPID as String] as? Int32 == pid
    }
}

func axOperation(_ pid: pid_t, _ operation: String, perform: Bool = true) -> Bool {
    guard AXIsProcessTrusted() else { emit("refused", ["reason": "AX unavailable"]); return false }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.25)
    guard let target = (ax(app, "AXWindows") as? [AXUIElement])?.first(where: {
        ax($0, "AXTitle") as? String == "B"
    }), let role = ["click": "AXButton", "scroll": "AXScrollBar", "text": "AXTextField"][operation],
          let control = descendants(target).first(where: { element in
              ax(element, "AXRole") as? String == role
                  && (operation != "click" || ax(element, "AXTitle") as? String == "Click target")
                  && (operation != "text" || ax(element, "AXDescription") as? String == "Test input")
          }) else { emit("refused", ["reason": "AX control not found", "op": operation]); return false }
    var supported: CFArray?
    AXUIElementCopyActionNames(control, &supported)
    let actions = supported as? [String] ?? []
    var settable = DarwinBoolean(false)
    let check = AXUIElementIsAttributeSettable(control, kAXValueAttribute as CFString, &settable)
    guard operation == "click" ? actions.contains(kAXPressAction) : check == .success && settable.boolValue else {
        emit("refused", ["reason": "not an approved AX action; handoff required", "op": operation])
        return false
    }
    guard perform else { emit("classified", ["op": operation, "hint": "AX capability present"]); return true }
    emit("agent-send", ["method": "ax", "op": operation, "actions": actions])
    let result: AXError
    switch operation {
    case "click": result = AXUIElementPerformAction(control, kAXPressAction as CFString)
    case "scroll": result = AXUIElementSetAttributeValue(control, kAXValueAttribute as CFString, 0.25 as CFNumber)
    case "text": result = AXUIElementSetAttributeValue(control, kAXValueAttribute as CFString, targetText as CFString)
    default: return false
    }
    emit("agent-result", ["op": operation, "status": result.rawValue])
    return result == .success
}

#if !LIBRARY
@main
@MainActor
struct Probe {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "env":
            emit("env", [
                "ax": AXIsProcessTrusted(), "screen": CGPreflightScreenCaptureAccess(),
                "post": CGPreflightPostEventAccess(), "listen": CGPreflightListenEventAccess(),
                "displays": NSScreen.screens.map { $0.frame.debugDescription },
                "front": front(),
            ])
        case "request-ax":
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            emit("request-ax", ["trusted": AXIsProcessTrustedWithOptions(options)])
        case "request-screen":
            emit("request-screen", ["trusted": CGRequestScreenCaptureAccess()])
        case "pointer":
            if let whereNow = CGEvent(source: nil)?.location {
                emit("pointer", ["x": whereNow.x, "y": whereNow.y])
            }
        case "observe":
            guard (3...4).contains(args.count), let a = Int(args[1]), let b = Int(args[2]),
                  let seconds = args.count == 4 ? Int(args[3]) : 10, (1...180).contains(seconds) else { exit(2) }
            let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + UInt64(seconds) * 1_000_000_000
            while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < end {
                if let whereNow = CGEvent(source: nil)?.location {
                    emit("sample", ["front": front(), "x": whereNow.x, "y": whereNow.y, "z": topAmong([a, b])])
                }
                usleep(5_000)
            }
        case "human":
            guard args.count == 6, let pid = Int32(args[1]), let a = Int(args[2]), let b = Int(args[3]),
                  let origin = point(args[4...5]), CGPreflightPostEventAccess(), AXIsProcessTrusted() else {
                emit("refused", ["reason": "human setup or permission"])
                exit(3)
            }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.08)
            let source = CGEventSource(stateID: .privateState)
            func send(_ event: CGEvent) {
                event.flags = []
                event.setIntegerValueField(.eventSourceUserData, value: humanTag)
                emit("human-send", ["event": event.type.rawValue, "x": event.location.x, "y": event.location.y])
                event.post(tap: .cghidEventTap)
            }
            for i in 0..<60 {
                guard front() == pid, topAmong([a, b]).first == a,
                      let focused = ax(app, "AXFocusedWindow"),
                      CFGetTypeID(focused) == AXUIElementGetTypeID(),
                      ax(unsafeDowncast(focused, to: AXUIElement.self), "AXTitle") as? String == "A" else {
                    emit("refused", ["reason": "A no longer front/key", "step": i])
                    exit(4)
                }
                if i < 28 {
                    for down in [true, false] {
                        if let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) {
                            var aChar: UniChar = 97
                            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &aChar)
                            send(event)
                        }
                    }
                } else if i < 48 {
                    let p = CGPoint(x: origin.x + Double((i % 3) * 3), y: origin.y)
                    if let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                           mouseCursorPosition: p, mouseButton: .left) { send(event) }
                }
                usleep(50_000)
            }
            emit("human-end")
        case "agent":
            guard args.count == 7, let pid = Int32(args[2]), let wid = Int(args[3]),
                  let location = point(args[5...6]),
                  labWindow(pid, wid, executable: args[1] == "relay" ? "relay" : "fixture") else {
                emit("refused", ["reason": "fixture identity mismatch"]); exit(2)
            }
            let method = args[1], operation = args[4]
            if method == "ax" || method == "classify" {
                guard axOperation(pid, operation, perform: method == "ax") else { exit(4) }
            } else if method == "relay" {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.5)
                let label = ["click": "Increment B once", "scroll": "Scroll B to 25 percent",
                             "text": "Set B to known 140-character sample"][operation]
                guard AXIsProcessTrusted(), let label,
                      let button = descendants(app).first(where: {
                          ax($0, "AXRole") as? String == "AXButton" && ax($0, "AXTitle") as? String == label
                      }) else { emit("refused", ["reason": "relay action unavailable"]); exit(4) }
                emit("agent-send", ["method": method, "op": operation])
                let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
                emit("agent-result", ["op": operation, "status": result.rawValue])
                guard result == .success else { exit(4) }
            } else if method == "pid" || method == "pid-wid" {
                guard CGPreflightPostEventAccess() else { emit("refused", ["reason": "posting unavailable"]); exit(3) }
                let events = actionEvents(operation, location)
                guard !events.isEmpty else { exit(2) }
                emit("agent-send", ["method": method, "op": operation, "events": events.count])
                for event in events {
                    event.flags = []
                    event.setIntegerValueField(.eventSourceUserData, value: agentTag)
                    if method == "pid-wid" && operation != "text" {
                        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(wid))
                        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(wid))
                    }
                    event.postToPid(pid)
                    usleep(operation == "text" ? 1_000 : 15_000)
                }
                emit("agent-result", ["op": operation, "status": "posted, not delivery ack"])
            } else { exit(2) }
        default: exit(2)
        }
    }
}
#endif
