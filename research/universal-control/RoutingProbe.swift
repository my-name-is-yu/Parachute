import AppKit
import ApplicationServices
import Darwin

private struct Case: Decodable {
    let target: Target
    let element: Selector
    let attribute: String
    let inactive: Bool
}

private func focusedIn(_ window: AXUIElement, app: AXUIElement, nodes: [AXUIElement]) -> Bool {
    guard let focused = read(app, "AXFocusedUIElement") else { return false }
    return CFEqual(window, focused) || nodes.contains { CFEqual($0, focused) }
}

private func snapshot(_ app: AXUIElement, _ window: AXUIElement, _ control: AXUIElement,
                      _ nodes: [AXUIElement]) -> [String: Any] {
    var pid: pid_t = 0
    AXUIElementGetPid(app, &pid)
    func equals(_ name: String) -> Bool {
        read(app, name).map { CFEqual($0, window) } ?? false
    }
    return ["frontPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
            "active": NSRunningApplication(processIdentifier: pid)?.isActive ?? false,
            "mainB": equals("AXMainWindow"), "focusedWindowB": equals("AXFocusedWindow"),
            "focusedWindowTitle": read(app, "AXFocusedWindow").flatMap {
                guard CFGetTypeID($0) == AXUIElementGetTypeID() else { return nil }
                return read($0 as! AXUIElement, "AXTitle") as? String
            } ?? "",
            "focusInB": focusedIn(window, app: app, nodes: nodes),
            "elementFocused": read(control, "AXFocused") as? Bool ?? false,
            "value": textValue(control) ?? "", "actions": actions(control),
            "rangeAttributes": rangeAttributes(control)]
}

private func probe(_ request: Case) -> [String: Any] {
    let target = request.target
    let app = AXUIElementCreateApplication(target.pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
          (front != target.pid) == request.inactive,
          let window = uniqueWindow(target, in: app), let nodes = descendants(window),
          let control = resolve(request.element, in: window, nodes: nodes, supports: { _ in true })
    else { return ["setup": "foreground expectation or exact B window/element unavailable"] }
    let before = snapshot(app, window, control, nodes)
    var statuses: [[String: Any]] = []
    func set(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) {
        let status = AXUIElementSetAttributeValue(element, name as CFString, value)
        statuses.append(["attribute": name, "status": status.rawValue])
    }
    switch request.attribute {
    case "windowMain": set(window, "AXMain", kCFBooleanTrue)
    case "windowFocused": set(window, "AXFocused", kCFBooleanTrue)
    case "elementFocused", "edit": set(control, "AXFocused", kCFBooleanTrue)
    case "value":
        set(control, "AXValue", "Whole AX value" as CFString)
    case "omnibox":
        set(control, "AXValue", "javascript:void(document.dispatchEvent(new Event('routing-probe')))" as CFString)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.18))
        let suggestion = descendants(window)?.first { candidate in
            ["AXRow", "AXMenuItem", "AXButton"].contains(role(candidate)) &&
                names(candidate).contains(where: { $0.contains("routing-probe") }) &&
                actions(candidate).contains("AXPress")
        }
        if let suggestion {
            let status = AXUIElementPerformAction(suggestion, "AXPress" as CFString)
            statuses.append(["attribute": "suggestion AXPress", "status": status.rawValue])
        } else {
            statuses.append(["suggestion": "no exact AXPress suggestion exposed"])
        }
        let status = AXUIElementPerformAction(control, "AXConfirm" as CFString)
        statuses.append(["attribute": "AXConfirm", "status": status.rawValue])
    default: return ["setup": "unsupported probe"]
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.18))
    let focused = snapshot(app, window, control, nodes)
    if request.attribute == "edit", NSWorkspace.shared.frontmostApplication?.processIdentifier == front {
        var range = CFRange(location: 0, length: 1)
        if let value = AXValueCreate(.cfRange, &range) {
            set(control, "AXSelectedTextRange", value)
            set(control, "AXSelectedText", "R" as CFString)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        statuses.append(["afterSelectedText": textValue(control) ?? ""])
        set(control, "AXValue", "Whole AX value" as CFString)
    }
    if request.inactive, !["edit", "omnibox"].contains(request.attribute),
       NSWorkspace.shared.frontmostApplication?.processIdentifier == front {
        postProbeKeys(target, statuses: &statuses)
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.23))
    return ["before": before, "focused": focused, "after": snapshot(app, window, control, nodes), "steps": statuses]
}

private func postProbeKeys(_ target: Target, statuses: inout [[String: Any]]) {
    typealias Post = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Void
    typealias Set = @convention(c) (UnsafeMutableRawPointer, UInt32, Int64) -> Void
    guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .privateState) else {
        statuses.append(["keyRefused": "posting access or private source unavailable"])
        return
    }
    let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL)
    let post = handle.flatMap { dlsym($0, "SLEventPostToPid") }.map { unsafeBitCast($0, to: Post.self) }
    let set = handle.flatMap { dlsym($0, "SLEventSetIntegerValueField") }.map { unsafeBitCast($0, to: Set.self) }
    for (route, code) in [("public-z", CGKeyCode(6)), ("private-x", CGKeyCode(7))] {
        if route == "private-x", post == nil || set == nil {
            statuses.append(["keyRefused": "private symbols unavailable"])
            continue
        }
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            if route == "private-x", let post, let set {
                let raw = Unmanaged.passUnretained(event).toOpaque()
                set(raw, 40, Int64(target.pid))
                for field: UInt32 in [51, 52, 91, 92] { set(raw, field, Int64(target.windowID)) }
                post(target.pid, raw)
            } else {
                event.postToPid(target.pid)
            }
            statuses.append(["key": route, "down": down])
        }
    }
}

func routingProbe() throws {
    let request = try JSONDecoder().decode(Case.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let data = try JSONSerialization.data(withJSONObject: probe(request), options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}
