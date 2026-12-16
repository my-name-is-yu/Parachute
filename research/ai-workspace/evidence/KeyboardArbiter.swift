import AppKit
import ApplicationServices

private let stages: [(String, CGEventTapLocation)] = [
    ("hid", .cghidEventTap), ("session", .cgSessionEventTap), ("annotated", .cgAnnotatedSessionEventTap)
]
private let aiTag: Int64 = 62000
private let humanTag: Int64 = 61000
private let sequence: [(CGKeyCode, CGEventFlags, String)] = [
    (37, .maskCommand, ""), (7, [], ""), (0, [], "日本語"), (16, [], ""), (36, [], "")
]

private func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func emit(_ row: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: row.merging(["time": now()]) { $1 }, options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private func post(_ code: CGKeyCode, _ flags: CGEventFlags, _ content: String,
                  _ down: Bool, _ tag: Int64, _ route: String, _ pid: pid_t) {
    let source = CGEventSource(stateID: .privateState)
    source?.userData = tag
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { exit(4) }
    event.flags = flags
    if !content.isEmpty {
        let chars = Array(content.utf16)
        chars.withUnsafeBufferPointer {
            event.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress)
        }
    }
    if route == "pid" { event.postToPid(pid) }
    else if let stage = stages.first(where: { $0.0 == route }) { event.post(tap: stage.1) }
}

private func read(_ node: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(node, attribute as CFString, &value) == .success ? value : nil
}

private let stockSequence = [0, 1, 3, 4]

@MainActor private final class Relay {
    let a: pid_t
    let b: pid_t
    let window: AXUIElement
    let field: AXUIElement
    let button: AXUIElement
    let route: String
    var targetSelected = false
    var text = ""

    init?(_ a: pid_t, _ b: pid_t, _ wid: UInt32, _ route: String) {
        self.a = a
        self.b = b
        self.route = route
        typealias WindowID = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2)!, "_AXUIElementGetWindow") else { return nil }
        let windowID = unsafeBitCast(symbol, to: WindowID.self)
        let app = AXUIElementCreateApplication(b)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let windows = read(app, kAXWindowsAttribute) as? [AXUIElement],
              let window = windows.first(where: {
                  var id: UInt32 = 0
                  return windowID($0, &id) == 0 && id == wid
                    && (read($0, kAXTitleAttribute) as? String)?.hasPrefix("Parachute Takeover B") == true
              }) else { return nil }
        self.window = window
        var nodes = [window]
        var fields: [AXUIElement] = []
        var buttons: [AXUIElement] = []
        for _ in 0..<400 {
            guard let node = nodes.popLast() else { break }
            let role = read(node, kAXRoleAttribute) as? String
            let title = read(node, kAXTitleAttribute) as? String
            if role == kAXTextFieldRole,
               (title == "Fixture text" || read(node, kAXDescriptionAttribute) as? String == "Fixture text"),
               read(node, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole { fields.append(node) }
            if role == kAXButtonRole, title == "Fixture submit" { buttons.append(node) }
            nodes += read(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        guard nodes.isEmpty, fields.count == 1, buttons.count == 1 else { return nil }
        field = fields[0]
        button = buttons[0]
    }

    func consume(_ index: Int, _ ingress: UInt64, _ code: CGKeyCode, _ flags: CGEventFlags, _ unicode: String) {
        let started = now()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == a,
              read(window, kAXMinimizedAttribute) as? Bool == false else {
            emit(["kind": "refused", "index": index]); return
        }
        var status: Int32 = 0
        var action = "select-owned-editor"
        if flags == .maskCommand, code == 37 {
            targetSelected = true
        } else if targetSelected, code == 36 {
            action = "AXPress"
            status = AXUIElementPerformAction(button, kAXPressAction as CFString).rawValue
        } else if targetSelected {
            text += unicode.isEmpty ? (code == 7 ? "x" : "y") : unicode
            action = route
            if route == "pid", a != b {
                for down in [true, false] { post(code, flags, unicode, down, 63000 + Int64(index), "pid", b) }
            } else if route == "value" || route == "selected" {
                let attribute = route == "value" ? kAXValueAttribute : kAXSelectedTextAttribute
                let payload = route == "value" ? text : (unicode.isEmpty ? (code == 7 ? "x" : "y") : unicode)
                status = AXUIElementSetAttributeValue(field, attribute as CFString, payload as CFString).rawValue
            } else { status = -1 }
        } else { status = -1 }
        emit(["kind": "proxy", "index": index, "action": action, "status": status,
              "value": read(field, kAXValueAttribute) as? String ?? "", "expected": text,
              "ingressToStartNs": started - ingress, "ingressToReadbackNs": now() - ingress])
    }
}

private final class Tap {
    let name: String
    let sender: pid_t
    let stage: String
    let pipe: Int32?
    let stock: Bool
    var stockNext = 0
    var stockHeld: CGKeyCode?
    var disabled = false
    init(_ name: String, _ sender: pid_t, _ stage: String, _ pipe: Int32?, stock: Bool) {
        self.name = name
        self.sender = sender
        self.stage = stage
        self.pipe = pipe
        self.stock = stock
    }

    func enqueue(_ index: Int, _ stamp: UInt64, _ pipe: Int32) {
        let (code, flags, text) = sequence[index]
        let payload = text.isEmpty ? "-" : Data(text.utf8).base64EncodedString()
        let line = "\(index) \(stamp) \(code) \(flags.rawValue) \(payload)\n"
        if line.withCString({ write(pipe, $0, line.utf8.count) }) != line.utf8.count {
            disabled = true
            emit(["kind": "pipe-error", "stage": name])
        }
    }

    func stockDrop(_ type: CGEventType, _ event: CGEvent, _ stamp: UInt64) -> Bool {
        guard name == stage, let pipe else { return false }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp, let held = stockHeld, code == Int64(held) {
            stockHeld = nil
            stockNext += 1
            return true
        }
        guard !disabled, stockSequence.indices.contains(stockNext) else { return false }
        if type == .keyDown, let held = stockHeld, code == Int64(held) { return true }
        let index = stockSequence[stockNext]
        let (expected, flags, _) = sequence[index]
        guard type == .keyDown, stockHeld == nil, code == Int64(expected),
              event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]) == flags else {
            if type == .keyDown {
                disabled = true
                emit(["kind": "unexpected-stock-down", "stage": name])
            }
            return false
        }
        stockHeld = expected
        enqueue(index, stamp, pipe)
        return true
    }

    func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            disabled = true
            emit(["kind": "disabled", "stage": name])
            return pass
        }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        let pid = event.getIntegerValueField(.eventSourceUnixProcessID)
        let down = type == .keyDown
        if stock {
            guard pid == Int64(sender) else { return pass }
            let stamp = now()
            let drop = stockDrop(type, event, stamp)
            emit(["kind": "stock-tap", "stage": name, "tag": tag, "pid": pid, "down": down,
                  "drop": drop, "stamp": stamp, "eventTime": event.timestamp])
            return drop ? nil : pass
        }
        let ai = pid == Int64(sender) && (aiTag..<aiTag + Int64(sequence.count)).contains(tag)
        guard ai || (humanTag..<humanTag + 12).contains(tag) || (63000..<63005).contains(tag) else { return pass }
        let stamp = now()
        let drop = ai && name == stage && !disabled && pipe != nil
        emit(["kind": "tap", "stage": name, "tag": tag, "pid": pid, "down": down, "drop": drop,
              "stamp": stamp, "code": event.getIntegerValueField(.keyboardEventKeycode)])
        guard drop, let pipe else { return pass }
        if down {
            let index = tag - aiTag
            var chars = [UniChar](repeating: 0, count: 16)
            var length = 0
            chars.withUnsafeMutableBufferPointer {
                event.keyboardGetUnicodeString(maxStringLength: $0.count, actualStringLength: &length,
                                               unicodeString: $0.baseAddress)
            }
            let text = String(decoding: chars.prefix(length), as: UTF16.self)
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let command = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
            let (expectedCode, expectedFlags, expectedText) = sequence[Int(index)]
            guard code == Int64(expectedCode), command == expectedFlags,
                  expectedText.isEmpty || text == expectedText else {
                emit(["kind": "unmapped-key", "index": index, "code": code, "unicodeLength": length])
                return nil
            }
            enqueue(Int(index), stamp, pipe)
        }
        return nil
    }
}

private final class KeyboardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@main private struct Probe {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "send" where args.count == 3 && CGPreflightPostEventAccess():
            guard let pid = pid_t(args[2]), pid > 0, readLine() != nil else { exit(2) }
            if args[1] == "human" {
                for index in 0..<12 {
                    let code: CGKeyCode = index.isMultiple(of: 2) ? 40 : 0
                    emit(["kind": "send", "index": index, "code": code])
                    for down in [true, false] { post(code, [], "", down, humanTag + Int64(index), "hid", pid) }
                    Thread.sleep(forTimeInterval: 0.09)
                }
            } else {
                let stockFixture = args[1] == "stock-fixture"
                guard stockFixture || args[1] == "pid" || stages.contains(where: { $0.0 == args[1] })
                else { exit(2) }
                for index in stockFixture ? stockSequence : Array(sequence.indices) {
                    let (code, flags, text) = sequence[index]
                    emit(["kind": "send", "index": index, "code": code])
                    for down in [true, false] {
                        post(code, flags, text, down, stockFixture ? 0 : aiTag + Int64(index),
                             stockFixture ? "hid" : args[1], pid)
                    }
                    Thread.sleep(forTimeInterval: 0.145)
                }
            }
        case "proxy" where args.count == 6 && AXIsProcessTrusted():
            guard let a = pid_t(args[1]), let b = pid_t(args[2]), let wid = UInt32(args[3]),
                  let display = UInt32(args[5]), display != CGMainDisplayID(),
                  let relay = Relay(a, b, wid, args[4]),
                  let screen = NSScreen.screens.first(where: {
                      ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
                  }) else { exit(3) }
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.finishLaunching()
            let panel = KeyboardPanel(contentRect: CGRect(x: screen.frame.minX + 30, y: screen.frame.minY + 35,
                                                           width: 320, height: 110),
                                      styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Workspace AI Keyboard Proxy"
            panel.hidesOnDeactivate = false
            let label = NSTextField(labelWithString: "Owned keyboard target: none")
            label.frame = CGRect(x: 15, y: 40, width: 290, height: 22)
            panel.contentView?.addSubview(label)
            panel.orderFrontRegardless()
            emit(["kind": "ready", "wid": panel.windowNumber, "key": panel.isKeyWindow,
                  "active": app.isActive, "display": display])
            DispatchQueue.global(qos: .userInitiated).async {
                var last = -1
                while let line = readLine() {
                    let parts = line.split(separator: " ")
                    guard parts.count == 5, let index = Int(parts[0]), sequence.indices.contains(index),
                          index > last, let stamp = UInt64(parts[1]), stamp <= now(),
                          let code = CGKeyCode(parts[2]), let flags = UInt64(parts[3]) else { continue }
                    let unicode: String
                    if parts[4] == "-" { unicode = "" }
                    else if let data = Data(base64Encoded: String(parts[4])),
                            let decoded = String(data: data, encoding: .utf8) { unicode = decoded }
                    else { continue }
                    last = index
                    DispatchQueue.main.async {
                        relay.consume(index, stamp, code, CGEventFlags(rawValue: flags), unicode)
                        label.stringValue = relay.targetSelected ? "Owned keyboard target: Fixture text" : "Owned keyboard target: none"
                    }
                }
                DispatchQueue.main.async { app.stop(nil) }
            }
            withExtendedLifetime(panel) { app.run() }
        case "tap", "stock-tap":
            guard (3...4).contains(args.count), CGPreflightListenEventAccess(),
                  let pid = pid_t(args[1]), pid > 0 else { exit(2) }
            let stock = args[0] == "stock-tap"
            let fd = args.count == 4 ? Int32(args[3]) : nil
            guard (args.count == 3 && (!stock || args[2] == "observe")) ||
                (fd != nil && stages.contains(where: { $0.0 == args[2] }) && CGPreflightPostEventAccess())
            else { exit(2) }
            signal(SIGPIPE, SIG_IGN)
            let taps = stages.map { Tap($0.0, pid, args[2], fd, stock: stock) }
            let ports = stages.enumerated().map { offset, stage -> CFMachPort in
                guard let port = CGEvent.tapCreate(tap: stage.1, place: .headInsertEventTap,
                    options: stage.0 == args[2] && fd != nil ? .defaultTap : .listenOnly,
                    eventsOfInterest: (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue),
                    callback: { _, type, event, context in
                        Unmanaged<Tap>.fromOpaque(context!).takeUnretainedValue().receive(type, event)
                    }, userInfo: Unmanaged.passUnretained(taps[offset]).toOpaque()) else { exit(4) }
                CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
                return port
            }
            emit(["kind": "ready"])
            CFRunLoopRunInMode(.defaultMode, stock ? 30 : 2.7, false)
            ports.forEach(CFMachPortInvalidate)
            withExtendedLifetime(taps) {}
        default: exit(2)
        }
    }
}
