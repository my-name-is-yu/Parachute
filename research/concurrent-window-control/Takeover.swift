import AppKit
import ApplicationServices
import Carbon
import CryptoKit
import Darwin
import ScreenCaptureKit

private let titleA = "Parachute Takeover A"
private let titleB = "Parachute Takeover B"
private let bufferedHumanTag: Int64 = 0x50415243
private let replayHumanTag: Int64 = 0x50415244

private typealias StampField = @convention(c) (CGEvent, UInt32, Int64) -> Void

private struct TapConfig {
    let pid: pid_t
    let window: Int
    let stamp: StampField?
    var human = 0
    var agent = 0
    var disabled = false
}

private func tapKeys(pid: pid_t, window: Int, rewrite: Bool) -> Bool {
    let handle = rewrite ? dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) : nil
    defer { if let handle { dlclose(handle) } }
    let stamp = handle.flatMap { dlsym($0, "SLEventSetIntegerValueField") }
        .map { unsafeBitCast($0, to: StampField.self) }
    guard !rewrite || stamp != nil else { return false }
    var config = TapConfig(pid: pid, window: window, stamp: stamp)
    return withUnsafeMutablePointer(to: &config) { ptr in
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .tailAppendEventTap,
                options: rewrite ? .defaultTap : .listenOnly, eventsOfInterest: CGEventMask(mask),
                callback: { _, type, event, data in
                    let config = data!.assumingMemoryBound(to: TapConfig.self)
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        config.pointee.disabled = true
                        return Unmanaged.passUnretained(event)
                    }
                    let tag = event.getIntegerValueField(.eventSourceUserData)
                    if tag == humanTag { config.pointee.human += 1 }
                    if tag == agentTag {
                        config.pointee.agent += 1
                        if let stamp = config.pointee.stamp {
                            stamp(event, 40, Int64(config.pointee.pid))
                            for field: UInt32 in [51, 91, 92] { stamp(event, field, Int64(config.pointee.window)) }
                        }
                    }
                    return Unmanaged.passUnretained(event)
                }, userInfo: ptr),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        let loop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(loop, source, .defaultMode)
        defer {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(loop, source, .defaultMode)
            CFMachPortInvalidate(tap)
        }
        emit("tap-ready", ["rewrite": rewrite, "placement": "tail"])
        CFRunLoopRunInMode(.defaultMode, 1.6, false)
        emit("tap-result", ["agent": ptr.pointee.agent, "human": ptr.pointee.human, "disabled": ptr.pointee.disabled])
        return !ptr.pointee.disabled
    }
}

private func attr(_ name: String, of element: AXUIElement) -> String? {
    ax(element, name) as? String
}

private func set(_ attr: String, _ value: CFTypeRef, on element: AXUIElement) -> AXError {
    AXUIElementSetAttributeValue(element, attr as CFString, value)
}

private func perform(_ action: String, _ element: AXUIElement) -> AXError {
    AXUIElementPerformAction(element, action as CFString)
}

private func rect(_ window: AXUIElement) -> CGRect? {
    guard let p = ax(window, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
          let s = ax(window, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
          AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

private func cgRect(_ row: [String: Any]) -> CGRect? {
    guard let bounds = row[kCGWindowBounds as String] as? [String: Double],
          let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"] else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
}

private func element(_ root: AXUIElement, _ roles: [String], label: String? = nil, depth: Int = 0) -> AXUIElement? {
    if let role = attr("AXRole", of: root), roles.contains(role),
       label == nil || ["AXTitle", "AXDescription", "AXValue", "AXHelp"].contains(where: { attr($0, of: root) == label }) {
        return root
    }
    guard depth < 14 else { return nil }
    for child in ax(root, "AXChildren") as? [AXUIElement] ?? [] {
        if let found = element(child, roles, label: label, depth: depth + 1) { return found }
    }
    return nil
}

private func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
    guard let focused = ax(app, "AXFocusedWindow"), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
    return unsafeDowncast(focused, to: AXUIElement.self)
}

private func actions(_ element: AXUIElement) -> [String] {
    var names: CFArray?
    AXUIElementCopyActionNames(element, &names)
    return names as? [String] ?? []
}

private func settable(_ name: String, _ element: AXUIElement) -> Bool {
    var value = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, name as CFString, &value) == .success && value.boolValue
}

@MainActor
private struct ChromePair {
    let pid: pid_t
    let app: AXUIElement

    init?(_ pid: pid_t) {
        guard AXIsProcessTrusted(),
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.google.Chrome" else { return nil }
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
    }

    func window(_ title: String) -> AXUIElement? {
        let matches = (ax(app, "AXWindows") as? [AXUIElement] ?? []).filter {
            let name = attr("AXTitle", of: $0) ?? ""
            return name == title || name.hasPrefix(title + " - ")
        }
        return matches.count == 1 ? matches.first : nil
    }

    func windowID(_ candidate: AXUIElement, includeOffscreen: Bool = false) -> Int? {
        guard let frame = rect(candidate) else { return nil }
        let candidates = includeOffscreen ?
            (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []) : windows()
        let matches = candidates.filter { row in
            row[kCGWindowOwnerPID as String] as? Int32 == pid
                && row[kCGWindowLayer as String] as? Int == 0 && cgRect(row) == frame
        }
        guard matches.count == 1 else { return nil }
        return matches[0][kCGWindowNumber as String] as? Int
    }

    func humanFocus(_ a: Int, _ b: Int) -> Bool {
        guard front() == pid, topAmong([a, b]).first == a, let window = focusedWindow(app) else { return false }
        let name = attr("AXTitle", of: window) ?? ""
        return name == titleA || name.hasPrefix(titleA + " - ")
    }

    func state(_ a: Int, _ b: Int) -> [String: Any] {
        let pointer = CGEvent(source: nil)?.location ?? .zero
        let name = focusedWindow(app).flatMap { attr("AXTitle", of: $0) }
        let frontPID = front()
        let order = topAmong([a, b])
        let isA = name == titleA || name?.hasPrefix(titleA + " - ") == true
        return ["front": frontPID, "aFocused": frontPID == pid && order.first == a && isA, "z": order,
                "x": pointer.x, "y": pointer.y, "focusedWindow": name.map {
                    isA ? "A" : $0.hasPrefix(titleB) ? "B" : "other"
                } ?? "unavailable"]
    }

    func age() -> Double {
        [CGEventType.keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown,
         .otherMouseDown, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel].map {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0)
        }.min() ?? 0
    }
}

@MainActor
private func enable(_ pair: ChromePair, _ target: AXUIElement, _ method: String) {
    let before = element(target, ["AXWebArea"]) != nil
    emit("enable-before", ["method": method, "web": before])
    var observer: AXObserver?
    if method == "observer" || method == "observer-manual" {
        let status = AXObserverCreate(pair.pid, { _, _, _, _ in }, &observer)
        emit("observer-create", ["status": status.rawValue])
        if let observer {
            for (recipient, notice) in [(pair.app, "AXFocusedUIElementChanged"), (target, "AXLayoutChanged")] {
                let result = AXObserverAddNotification(observer, recipient, notice as CFString, nil)
                emit("observer-add", ["notification": notice, "status": result.rawValue])
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        if method == "observer-manual" { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
    }
    if let attribute = ["enhanced": "AXEnhancedUserInterface", "manual": "AXManualAccessibility",
                        "observer-manual": "AXManualAccessibility"][method] {
        let status = set(attribute, NSNumber(value: true), on: pair.app)
        emit("enable-set", ["attribute": attribute, "status": status.rawValue,
                            "readback": ax(pair.app, attribute) as? Bool ?? false])
    }
    for index in 0..<45 {
        let visible = element(target, ["AXWebArea"]) != nil
        emit("enable-poll", ["index": index, "web": visible])
        if visible { break }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    if let observer {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
}

private func position(_ window: AXUIElement, _ position: CGPoint) -> AXError {
    var p = position
    guard let value = AXValueCreate(.cgPoint, &p) else { return .illegalArgument }
    return set("AXPosition", value, on: window)
}

private func resize(_ window: AXUIElement, _ size: CGSize) -> AXError {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return .illegalArgument }
    return set("AXSize", value, on: window)
}

@main
@MainActor
struct Takeover {
    static func main() async {
        _ = NSApplication.shared
        _ = NSScreen.screens
        let args = Array(CommandLine.arguments.dropFirst())
        if args == ["ime-env"] {
            let enabled = TISCreateInputSourceList([kTISPropertyInputSourceIsEnabled: true] as CFDictionary,
                                                   false).takeRetainedValue() as NSArray
            let ids = enabled.compactMap { source -> String? in
                guard let pointer = TISGetInputSourceProperty((source as! TISInputSource), kTISPropertyInputSourceID)
                else { return nil }
                return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
            }
            emit("ime-env", ["enabled": ids])
            return
        }
        if args == ["sky-move-self"] {
            guard NSApplication.shared.setActivationPolicy(.accessory) else { exit(3) }
            let panel = NSPanel(contentRect: CGRect(x: 120, y: 120, width: 240, height: 180),
                                styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.orderFrontRegardless()
            defer { panel.orderOut(nil) }
            try? await Task.sleep(for: .milliseconds(300))
            let id = panel.windowNumber
            guard let start = windowFrame(id, pid: getpid()) else {
                emit("refused", ["reason": "self-move panel not visible", "id": id])
                exit(3)
            }
            for symbol in ["SLSMoveWindow", "CGSMoveWindow"] {
                guard let origin = windowFrame(id, pid: getpid())?.origin else { exit(3) }
                let destination = CGPoint(x: origin.x + 50, y: origin.y + 50)
                let status = skyMove(UInt32(id), destination, symbol: symbol)
                try? await Task.sleep(for: .milliseconds(300))
                let actual = windowFrame(id, pid: getpid())?.origin
                emit("sky-move-self", ["symbol": symbol, "status": status ?? -1, "moved": actual == destination])
            }
            _ = skyMove(UInt32(id), start.origin, symbol: "SLSMoveWindow")
            return
        }
        guard args.count >= 2, let pid = Int32(args[1]), let pair = ChromePair(pid),
              let aWindow = pair.window(titleA), let bWindow = pair.window(titleB) else {
            emit("refused", ["reason": "requires Chrome AX and two unique Parachute fixture windows"])
            exit(2)
        }
        if args[0] == "layout" {
            guard let screen = NSScreen.screens.first, screen.frame.width >= 1450 else { exit(3) }
            let primary = CGDisplayBounds(CGMainDisplayID())
            let wideA = args.count == 3 && args[2] == "cover"
            for (window, x, size) in [(bWindow, 790.0, CGSize(width: 700, height: 650)),
                                      (aWindow, 40.0, CGSize(width: wideA ? 800 : 700, height: wideA ? 730 : 650))] {
                let size = resize(window, size)
                usleep(250_000)
                let moved = position(window, CGPoint(x: primary.minX + x, y: primary.minY + 100))
                usleep(300_000)
                let frame = rect(window) ?? .zero
                emit("layout", ["size": size.rawValue, "position": moved.rawValue,
                                "frame": [frame.minX, frame.minY, frame.width, frame.height]])
            }
            return
        }
        let includeOffscreen = ["place-behind", "behind-ax", "behind-capture", "behind-restore"].contains(args[0])
        guard let a = pair.windowID(aWindow), let b = pair.windowID(bWindow, includeOffscreen: includeOffscreen), a != b else {
            emit("refused", ["reason": "AX to CG window mapping not unique"])
            exit(3)
        }
        switch args[0] {
        case "identify":
            guard let frame = rect(bWindow) else { exit(3) }
            emit("identified", ["a": a, "b": b, "targetPid": pid, "aFocused": pair.humanFocus(a, b),
                                "bFrame": [frame.minX, frame.minY, frame.width, frame.height]])
        case "restore", "behind-restore":
            guard args.count == 7, args[2] == "\(b)",
                  let desired = point(args[3...4]), let size = point(args[5...6]) else { exit(3) }
            let frame = CGRect(origin: desired, size: CGSize(width: size.x, height: size.y))
            guard restore(pair, b, bWindow, frame) else { exit(4) }
        case "place-behind":
            guard args.count == 3, ["occluded", "offscreen"].contains(args[2]), NSScreen.screens.count == 1,
                  pair.humanFocus(a, b), let aFrame = rect(aWindow) else { exit(4) }
            let bounds = CGDisplayBounds(CGMainDisplayID())
            let occlude = args[2] == "occluded"
            let destination = occlude ? CGPoint(x: aFrame.minX + 20, y: aFrame.minY + 20)
                : CGPoint(x: bounds.maxX + 700, y: bounds.minY + 130)
            let status = position(bWindow, destination)
            var actual: CGRect?
            for _ in 0..<8 {
                usleep(60_000)
                if let frame = rect(bWindow), pair.windowID(bWindow, includeOffscreen: true) == b {
                    actual = frame
                    break
                }
            }
            guard let frame = actual else {
                let frame = rect(bWindow)
                let cg = windowFrame(b, pid: pid, includeOffscreen: true)
                emit("behind-unmapped", ["status": status.rawValue, "requested": [destination.x, destination.y],
                                         "axFrame": frame.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? [],
                                         "cgFrame": cg.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []])
                exit(4)
            }
            let visible = frame.intersection(bounds)
            emit("behind-placement", ["status": status.rawValue, "aFocused": pair.humanFocus(a, b),
                                      "requested": [destination.x, destination.y],
                                      "frame": [frame.minX, frame.minY, frame.width, frame.height],
                                      "occluded": aFrame.contains(frame) && topAmong([a, b]).first == a,
                                      "visibleArea": visible.isNull ? 0 : visible.width * visible.height])
        case "behind-ax":
            guard args.count == 3, args[2] == "\(b)",
                  sequence(pair, a, b, bWindow, display: nil, requiresDisplay: false,
                           experimentActiveMove: false, includeOffscreen: true) else { exit(4) }
        case "behind-capture":
            guard args.count == 3, args[2] == "\(b)", CGPreflightScreenCaptureAccess() else { exit(4) }
            await captureBehind(pid, b)
        case "enable":
            guard args.count == 3 else { exit(2) }
            enable(pair, bWindow, args[2])
        case "watch", "move-watch":
            let watchMove = args[0] == "move-watch"
            guard args.count == 2 || (watchMove && args.count == 4 && Int32(args[2]) != nil && Int(args[3]) != nil) else { exit(2) }
            let otherPID = args.count == 4 ? Int32(args[2])! : nil
            let otherID = args.count == 4 ? Int(args[3])! : nil
            if let otherPID, let otherID, !labWindow(otherPID, otherID) { exit(3) }
            let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 10_000_000_000
            while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline {
                var state = pair.state(a, b)
                if let otherPID, let otherID {
                    state["aFocused"] = fixtureAIsKey(otherPID, otherID, b)
                    state["z"] = topAmong([otherID, b])
                }
                if watchMove {
                    state["bAX"] = rect(bWindow).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                    state["bCG"] = windowFrame(b, pid: pid).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                }
                emit("watch", state)
                usleep(5_000)
            }
        case "tap":
            guard args.count == 3, ["tap-listen", "tap-rewrite"].contains(args[2]), CGPreflightListenEventAccess(),
                  tapKeys(pid: pid, window: b, rewrite: args[2] == "tap-rewrite") else { exit(4) }
        case "human":
            guard CGPreflightPostEventAccess(), args.count == 2 ||
                    (args.count == 4 && Int32(args[2]) != nil && Int(args[3]) != nil) else { exit(3) }
            let fixture = args.count == 4 ? (Int32(args[2])!, Int(args[3])!) : nil
            if let (externalPID, externalID) = fixture, !labWindow(externalPID, externalID) { exit(3) }
            let source = CGEventSource(stateID: .privateState)
            for i in 0..<48 {
                let isKey = fixture.map { fixtureAIsKey($0.0, $0.1, b) } ?? pair.humanFocus(a, b)
                guard isKey else {
                    var state = pair.state(a, b)
                    state["count"] = i
                    emit("human-stop", state)
                    exit(4)
                }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { exit(3) }
                    event.flags = []
                    var letter: UniChar = 97
                    event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                    event.setIntegerValueField(.eventSourceUserData, value: humanTag)
                    event.post(tap: .cghidEventTap)
                    if down { emit("human-key", ["i": i]) }
                }
                usleep(55_000)
            }
            emit("human-end")
        case "buffer-human":
            guard args.count == 3, ["forced", "idle"].contains(args[2]), CGPreflightPostEventAccess() else { exit(3) }
            let source = CGEventSource(stateID: .privateState)
            for i in 0..<32 {
                if i == 8, args[2] == "idle" {
                    emit("human-gap")
                    usleep(1_250_000)
                }
                guard front() == pid else { exit(4) }
                for down in [true, false] {
                    guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { exit(3) }
                    var letter = UniChar(49 + (i % 6))
                    event.flags = []
                    event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                    event.setIntegerValueField(.eventSourceUserData, value: bufferedHumanTag)
                    if down { emit("human-key", ["i": i]) }
                    event.post(tap: .cghidEventTap)
                }
                usleep(45_000)
            }
            emit("human-end")
        case "buffer-keys":
            guard args.count == 3, ["forced", "idle", "forced-copy", "idle-copy"].contains(args[2]), pair.humanFocus(a, b),
                  let aWeb = element(aWindow, ["AXWebArea"]),
                  let aField = element(aWeb, ["AXTextField"], label: "Human draft"),
                  let bWeb = element(bWindow, ["AXWebArea"]),
                  let bField = element(bWeb, ["AXTextField"], label: "Fixture text") else {
                emit("buffer-refused", ["reason": "test windows or fields not ready"]); exit(4)
            }
            guard bufferKeys(pair, a, b, aWindow, bWindow, aField, bField,
                             idle: args[2].hasPrefix("idle"), copyReplay: args[2].hasSuffix("-copy")) else { exit(4) }
        case "move-probe":
            guard (5...6).contains(args.count), let destination = point(args[3...4]),
                  let original = rect(bWindow), pair.windowID(bWindow) == b else { exit(3) }
            let method = args[2]
            guard ["ax", "sl", "cgs", "display-only"].contains(method),
                  args.count == 5 || (["restore-focus", "restore-key", "enforce-focus"].contains(args[5])
                                      && pair.humanFocus(a, b)) else { exit(3) }
            func snapshot(_ name: String, _ status: Int32? = nil) {
                var state = pair.state(a, b)
                state["status"] = status ?? -1
                state["bAX"] = rect(bWindow).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                state["bCG"] = windowFrame(b, pid: pid).map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
                emit(name, state)
            }
            func move(_ target: CGPoint) -> Int32? {
                if method == "ax" { return position(bWindow, target).rawValue }
                if method == "display-only" { return 0 }
                return skyMove(UInt32(b), target, symbol: method == "sl" ? "SLSMoveWindow" : "CGSMoveWindow")
            }
            snapshot("move-probe-start")
            let status = move(destination)
            snapshot("move-probe-send", status)
            if args.last == "enforce-focus" {
                let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 450_000_000
                while clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline, front() == pid {
                    if !pair.humanFocus(a, b) {
                        guard pair.windowID(aWindow) == a, pair.windowID(bWindow) == b else { break }
                        emit("focus-enforce-send", ["status": skyFocus(UInt32(a)) ?? -1])
                    }
                    usleep(10_000)
                }
            } else {
                if args.count == 6 {
                    usleep(160_000)
                    snapshot("focus-restore-send", skyFocus(UInt32(a), makeKey: args[5] == "restore-key"))
                }
                usleep(450_000)
            }
            snapshot("move-probe-settled", status)
            if method == "ax" {
                _ = restore(pair, b, bWindow, original)
            } else if method != "display-only", windowFrame(b, pid: pid) != original {
                snapshot("move-probe-restore", move(original.origin))
                usleep(400_000)
            }
            snapshot("move-probe-end", status)
        case "inputs":
            guard args.count == 3 else { exit(2) }
            let op = args[2]
            guard let web = element(bWindow, ["AXWebArea"]) else {
                emit("handoff", ["reason": "no Web AX tree", "hidAge": pair.age()])
                exit(4)
            }
            inputProbe(pair, a, b, web, op)
        case "key-control":
            guard args.count == 3, let web = element(bWindow, ["AXWebArea"]),
                  let field = element(web, ["AXTextField"], label: "Fixture text"),
                  let code = ["enter": UInt16(36), "tab": 48, "shortcut": 36][args[2]] else { exit(2) }
            emit("control-raise", ["status": perform("AXRaise", bWindow).rawValue])
            usleep(150_000)
            emit("control-field-focus", ["status": set("AXFocused", NSNumber(value: true), on: field).rawValue])
            usleep(100_000)
            let state = pair.state(a, b)
            emit("control-before", state)
            guard state["focusedWindow"] as? String == "B", front() == pid,
                  topAmong([a, b]).first == b else { exit(4) }
            guard postKey(pid, code: code, modifiers: args[2] == "shortcut" ? .maskCommand : [],
                          hid: true) else { exit(4) }
        case "takeover":
            guard (3...5).contains(args.count), args[2] == "\(b)" || args[2] == titleB,
                  args.count < 5 || args[4] == "--experiment-active-move" else {
                emit("refused", ["reason": "target must be the exact B fixture window ID or title"])
                exit(3)
            }
            guard sequence(pair, a, b, bWindow, display: args.count >= 4 ? UInt32(args[3]) : nil,
                           requiresDisplay: args.count >= 4, experimentActiveMove: args.count == 5) else { exit(4) }
        default: exit(2)
        }
    }

    private static func windowFrame(_ wid: Int, pid: pid_t, includeOffscreen: Bool = false) -> CGRect? {
        let candidates = includeOffscreen ?
            (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []) : windows()
        return candidates.first { $0[kCGWindowNumber as String] as? Int == wid &&
            $0[kCGWindowOwnerPID as String] as? Int32 == pid }.flatMap(cgRect)
    }

    private static func captureBehind(_ pid: pid_t, _ b: Int) async {
        for i in 0..<3 {
            do {
                let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
                guard let window = list.windows.first(where: { Int($0.windowID) == b && $0.owningApplication?.processID == pid }) else {
                    emit("behind-capture-missing", ["i": i]); continue
                }
                let config = SCStreamConfiguration()
                config.width = Int(window.frame.width)
                config.height = Int(window.frame.height)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let area = CGRect(x: image.width - 116, y: image.height - 28, width: 108, height: 24)
                let bytes = image.cropping(to: area).flatMap { cropped -> Data? in
                    guard let bitmap = CGContext(data: nil, width: cropped.width, height: cropped.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                    bitmap.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
                    return bitmap.data.map { Data(bytes: $0, count: bitmap.bytesPerRow * bitmap.height) }
                }
                emit("behind-capture", ["i": i, "onScreen": window.isOnScreen,
                                        "frame": [window.frame.minX, window.frame.minY, window.frame.width, window.frame.height],
                                        "hash": bytes.map { SHA256.hash(data: $0).description } ?? "missing"])
            } catch {
                emit("behind-capture-error", ["i": i, "error": String(describing: error)])
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    private struct KeyBuffer {
        var holding = false
        var disabled = false
        var lastHuman: UInt64?
        var pending: [(CGEvent, UInt64)] = []
    }

    private static func bufferKeys(_ pair: ChromePair, _ a: Int, _ b: Int,
                                   _ aWindow: AXUIElement, _ bWindow: AXUIElement,
                                   _ aField: AXUIElement, _ bField: AXUIElement, idle: Bool, copyReplay: Bool) -> Bool {
        guard CGPreflightPostEventAccess(), CGPreflightListenEventAccess() else { return false }
        var buffer = KeyBuffer()
        return withUnsafeMutablePointer(to: &buffer) { ptr in
            let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                    eventsOfInterest: CGEventMask(mask), callback: { _, type, event, data in
                        let p = data!.assumingMemoryBound(to: KeyBuffer.self)
                        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                            p.pointee.disabled = true
                        }
                        if !p.pointee.disabled, event.getIntegerValueField(.eventSourceUserData) == bufferedHumanTag {
                            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                            p.pointee.lastHuman = now
                            if p.pointee.holding, let copy = event.copy() {
                                p.pointee.pending.append((copy, now))
                                return nil
                            }
                        }
                        return Unmanaged.passUnretained(event)
                    }, userInfo: ptr), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
                emit("buffer-refused", ["reason": "session event tap unavailable"]); return false
            }
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .defaultMode)
            defer {
                CGEvent.tapEnable(tap: tap, enable: false)
                CFRunLoopRemoveSource(loop, source, .defaultMode)
                CFMachPortInvalidate(tap)
            }
            func pump(_ seconds: Double) { CFRunLoopRunInMode(.defaultMode, seconds, false) }
            @MainActor func stillTarget() -> Bool { front() == pair.pid }
            @MainActor func focus(_ window: AXUIElement, _ field: AXUIElement, _ wid: Int) {
                guard stillTarget(), pair.windowID(window) == wid else { return }
                let main = set("AXMain", NSNumber(value: true), on: window)
                let raise = perform("AXRaise", window)
                let focused = set("AXFocused", NSNumber(value: true), on: field)
                emit("flip-request", ["window": wid, "main": main.rawValue, "raise": raise.rawValue,
                                      "focused": focused.rawValue])
                pump(0.15)
            }
            emit("buffer-ready")
            let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 2_000_000_000
            var age: UInt64?
            while stillTarget(), !ptr.pointee.disabled, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline {
                pump(0.01)
                age = ptr.pointee.lastHuman.map { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - $0 }
                if let age, idle ? age >= 180_000_000 : age < 25_000_000 { break }
            }
            guard !ptr.pointee.disabled, let age, idle ? age >= 180_000_000 : age < 25_000_000,
                  pair.humanFocus(a, b) else {
                emit("buffer-refused", ["reason": "requested input timing or focus unavailable"]); return false
            }
            ptr.pointee.holding = true
            emit("buffer-start", ["humanAgeMs": Double(age) / 1e6])
            focus(bWindow, bField, b)
            let bState = pair.state(a, b)
            emit("buffer-b", bState)
            var posted = false
            if !ptr.pointee.disabled, stillTarget(), bState["focusedWindow"] as? String == "B",
               topAmong([a, b]).first == b {
                posted = [UInt16(26), 28, 25].allSatisfy { postKey(pair.pid, code: $0) }
                pump(0.12)
            }
            focus(aWindow, aField, a)
            let restored = pair.humanFocus(a, b)
            let pending = ptr.pointee.pending
            ptr.pointee.holding = false
            var maxDelay: UInt64 = 0
            var replayed = 0
            let replaySource = CGEventSource(stateID: .privateState)
            if restored, !ptr.pointee.disabled {
                for (original, held) in pending {
                    guard stillTarget() else { break }
                    let event: CGEvent
                    if copyReplay {
                        event = original
                    } else {
                        var length = 0
                        var letter: UniChar = 0
                        original.keyboardGetUnicodeString(maxStringLength: 1, actualStringLength: &length, unicodeString: &letter)
                        guard length == 1, (49...54).contains(letter),
                              let rebuilt = CGEvent(keyboardEventSource: replaySource, virtualKey: 0,
                                                    keyDown: original.type == .keyDown) else { break }
                        rebuilt.flags = []
                        rebuilt.keyboardSetUnicodeString(stringLength: 1, unicodeString: &letter)
                        event = rebuilt
                    }
                    event.setIntegerValueField(.eventSourceUserData, value: replayHumanTag)
                    event.post(tap: .cghidEventTap)
                    if event.type == .keyDown {
                        replayed += 1
                        maxDelay = max(maxDelay, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - held)
                    }
                }
            }
            emit("buffer-end", ["posted": posted, "restored": restored, "disabled": ptr.pointee.disabled,
                                "copyReplay": copyReplay,
                                "heldDown": pending.filter { $0.0.type == .keyDown }.count, "replayedDown": replayed,
                                "maxQueueMs": Double(maxDelay) / 1e6])
            return posted && restored && !ptr.pointee.disabled && replayed == pending.filter { $0.0.type == .keyDown }.count
        }
    }

    private static func postKey(_ pid: pid_t, code: UInt16,
                                modifiers: CGEventFlags = [], fields: Int? = nil, hid: Bool = false) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return false }
            e.flags = modifiers
            e.setIntegerValueField(.eventSourceUserData, value: agentTag)
            if let fields {
                e.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
                e.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(fields))
                e.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(fields))
            }
            if hid {
                guard front() == pid else { return false }
                e.post(tap: .cghidEventTap)
            } else {
                e.postToPid(pid)
            }
        }
        return true
    }

    private static func fixtureAIsKey(_ pid: pid_t, _ a: Int, _ b: Int) -> Bool {
        guard front() == pid, topAmong([a, b]).first == a else { return false }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        return focusedWindow(app).flatMap { attr("AXTitle", of: $0) } == "A"
    }

    private static func restore(_ pair: ChromePair, _ b: Int, _ window: AXUIElement, _ original: CGRect) -> Bool {
        let status = position(window, original.origin)
        usleep(330_000)
        if rect(window)?.size != original.size {
            _ = resize(window, original.size)
            usleep(330_000)
            _ = position(window, original.origin)
            usleep(330_000)
        }
        let restored = rect(window) == original && pair.windowID(window) == b
        let frame = rect(window) ?? .zero
        emit("takeover-restore", ["status": status.rawValue, "restored": restored,
                                  "frame": [frame.minX, frame.minY, frame.width, frame.height]])
        return restored
    }

    private static func sequence(_ pair: ChromePair, _ a: Int, _ b: Int, _ window: AXUIElement,
                                 display: UInt32?, requiresDisplay: Bool, experimentActiveMove: Bool,
                                 includeOffscreen: Bool = false) -> Bool {
        let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 4_000_000_000
        func handoff(_ reason: String) -> Bool {
            emit("handoff", ["reason": reason, "hidAge": pair.age()])
            return false
        }
        guard pair.humanFocus(a, b) else { return handoff("A must remain the focused window") }
        guard let web = element(window, ["AXWebArea"]),
              let click = element(web, ["AXButton"], label: "Fixture increment"), actions(click).contains("AXPress"),
              let scroll = element(web, ["AXButton"], label: "Fixture scroll destination"),
              actions(scroll).contains("AXScrollToVisible"),
              let input = element(web, ["AXTextField"], label: "Fixture text"), settable("AXValue", input)
        else { return handoff("B has no supported AX click, scroll and text route; no HID fallback") }
        var original: CGRect?
        var okay = true
        func valid() -> Bool {
            let focus = pair.humanFocus(a, b)
            let mapped = pair.windowID(window, includeOffscreen: includeOffscreen)
            let inTime = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline
            if !(focus && mapped == b && inTime) {
                emit("guard-failed", ["aFocused": focus, "mappedB": mapped ?? -1, "inTime": inTime,
                                      "bInWindowList": topAmong([b]) == [b]])
            }
            return focus && mapped == b && inTime
        }
        emit("takeover-start", ["b": b, "hidAge": pair.age(), "virtual": requiresDisplay])
        let operations: [(String, () -> AXError)] = [
            ("click", { perform("AXPress", click) }),
            ("text", { set("AXValue", targetText as CFString, on: input) }),
            ("scroll", { perform("AXScrollToVisible", scroll) }),
        ]
        if requiresDisplay {
            guard experimentActiveMove || pair.age() >= 0.5 else {
                return handoff("recent HID activity; leave B in place or ask for handoff")
            }
            guard let display, CGDisplayIsActive(display) != 0, CGDisplayIsMain(display) == 0,
                  CGDisplayIsInMirrorSet(display) == 0, let frame = rect(window),
                  valid(), settable("AXPosition", window) else { return handoff("invalid virtual display or target") }
            original = frame
            let bounds = CGDisplayBounds(display)
            let destination = CGPoint(x: bounds.midX - frame.width / 2, y: bounds.minY + 45)
            emit("takeover-move-start", ["from": [frame.minX, frame.minY, frame.width, frame.height]])
            let status = position(window, destination)
            usleep(330_000)
            let moved = rect(window).map { bounds.contains($0) && $0.origin != frame.origin } == true
            emit("takeover-move", ["status": status.rawValue, "moved": moved, "did": display,
                                  "from": [frame.minX, frame.minY], "to": [destination.x, destination.y]])
            okay = status == .success && moved
            if !okay { _ = handoff("could not verify B moved onto temporary display") }
        }
        if okay {
            for (op, action) in operations {
                guard valid() else { okay = handoff("A focus, B identity or deadline changed"); break }
                let status = action()
                emit("takeover-step", ["op": op, "status": status.rawValue])
                guard status == .success else { okay = handoff("AX operation refused"); break }
                usleep(100_000)
            }
        }
        if let original {
            let restored = restore(pair, b, window, original)
            okay = okay && restored
        }
        guard valid() else { return handoff("postcondition changed") }
        emit("takeover-end", pair.state(a, b))
        return okay
    }

    private static func inputProbe(_ pair: ChromePair, _ a: Int, _ b: Int, _ web: AXUIElement, _ op: String) {
        guard pair.humanFocus(a, b) else { emit("handoff", ["reason": "A is not unchanged"]); exit(4) }
        emit("input-start", ["op": op, "hidAge": pair.age(), "a": a, "b": b])
        switch op {
        case "ax", "focus", "selection":
            let candidates = [("Fixture text", targetText), ("Fixture controlled", "sample9"),
                              ("Fixture caret", "head|#tail"), ("Fixture editable", "head|#tail")]
            for (label, desired) in candidates {
                guard let field = element(web, ["AXTextField", "AXTextArea"], label: label) else {
                    emit("field-missing", ["label": label]); continue
                }
                let attributes = ["AXValue", "AXSelectedText", "AXSelectedTextRange", "AXFocused"]
                emit("field", ["label": label, "actions": actions(field),
                               "settable": attributes.filter { settable($0, field) }])
                if op == "focus" {
                    let status = set("AXFocused", NSNumber(value: true), on: field).rawValue
                    emit("input-step", ["label": label, "attribute": "AXFocused", "status": status])
                    break
                }
                if op == "selection", label == "Fixture caret" || label == "Fixture editable" {
                    var range = CFRange(location: 5, length: 0)
                    if let value = AXValueCreate(.cfRange, &range) {
                        emit("input-step", ["label": label, "attribute": "AXSelectedTextRange",
                                            "status": set("AXSelectedTextRange", value, on: field).rawValue])
                    }
                    emit("input-step", ["label": label, "attribute": "AXSelectedText",
                                        "status": set("AXSelectedText", "#" as CFString, on: field).rawValue])
                    emit("input-value", ["label": label, "matches": attr("AXValue", of: field) == desired])
                } else if op == "ax" {
                    emit("input-step", ["label": label, "attribute": "AXValue",
                                        "status": set("AXValue", desired as CFString, on: field).rawValue])
                    emit("input-value", ["label": label, "matches": attr("AXValue", of: field) == desired])
                }
            }
        case "scroll", "press", "confirm":
            let label = op == "scroll" ? "Fixture scroll destination" : "Fixture increment"
            guard let button = element(web, ["AXButton"], label: label) else { exit(4) }
            let action = ["scroll": "AXScrollToVisible", "press": "AXPress", "confirm": "AXConfirm"][op] ?? ""
            emit("input-step", ["action": action, "actions": actions(button), "status": perform(action, button).rawValue])
        case "cua", "cua-no-focus", "cua-no-primer":
            guard let button = element(web, ["AXButton"], label: "Fixture increment"), let frame = rect(button),
                  !frame.isEmpty, let window = pair.window(titleB), let bounds = rect(window),
                  bounds.contains(frame) else { exit(4) }
            guard cuaClick(pair.pid, UInt32(b), CGPoint(x: frame.midX, y: frame.midY), bounds.origin,
                           focus: op != "cua-no-focus", primer: op != "cua-no-primer") else { exit(4) }
        case "ax-japanese":
            guard let field = element(web, ["AXTextField"], label: "Fixture text"), settable("AXValue", field) else { exit(4) }
            emit("input-step", ["op": op, "status": set("AXValue", "にほんご比較" as CFString, on: field).rawValue])
        case "submit", "field-confirm", "tab-focus":
            let label = ["submit": "Fixture submit", "field-confirm": "Fixture text", "tab-focus": "Fixture controlled"][op]!
            guard let target = element(web, op == "submit" ? ["AXButton"] : ["AXTextField"], label: label) else { exit(4) }
            let status: AXError
            if op == "tab-focus" { status = set("AXFocused", NSNumber(value: true), on: target) }
            else { status = perform(op == "submit" ? "AXPress" : "AXConfirm", target) }
            emit("input-step", ["op": op, "status": status.rawValue])
        case "key-fields", "key", "focus-key", "make-key", "enter", "tab", "shortcut":
            if op == "focus-key" || op == "make-key" {
                guard let status = skyFocus(UInt32(b), makeKey: op == "make-key") else { exit(4) }
                emit("synthetic-focus-send", ["status": status])
                guard status == 0 else { exit(4) }
                usleep(50_000)
                emit("synthetic-focus-settle", pair.state(a, b))
                guard front() == pair.pid else { exit(4) }
            }
            let code: UInt16 = ["enter": 36, "tab": 48, "shortcut": 36][op] ?? 26
            guard postKey(pair.pid, code: code, modifiers: op == "shortcut" ? .maskCommand : [],
                          fields: op == "key-fields" ? b : nil) else { exit(3) }
            emit("input-step", ["op": op, "status": "posted"])
        default: exit(2)
        }
        emit("input-end", pair.state(a, b))
    }
}
