import AppKit
import CryptoKit
import ScreenCaptureKit

private func emit(_ kind: String, _ data: [String: Any] = [:]) {
    var row = data
    row["kind"] = kind
    row["time"] = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    guard let encoded = try? JSONSerialization.data(withJSONObject: row, options: .sortedKeys) else { exit(5) }
    print(String(decoding: encoded, as: UTF8.self))
    fflush(stdout)
}

private func point(_ p: CGPoint) -> [CGFloat] { [p.x, p.y] }
private func cursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }
private let clientTag: Int64 = 0x504149

private func fixtureSequence(_ event: NSEvent) -> Int64 {
    event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
}

private class InputArea: NSView {
    var handler: ((String, NSEvent) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved,
                                                            .mouseEnteredAndExited], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { handler?("move", e) }
    override func mouseEntered(with e: NSEvent) { handler?("os-enter", e) }
    override func mouseExited(with e: NSEvent) { handler?("os-exit", e) }
    override func mouseDown(with e: NSEvent) { handler?("down", e) }
    override func mouseUp(with e: NSEvent) { handler?("up", e) }
    override func mouseDragged(with e: NSEvent) { handler?("drag", e) }
    override func scrollWheel(with e: NSEvent) { handler?("scroll", e) }
    override func keyDown(with e: NSEvent) { handler?("key", e) }
}

private final class ProxyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ValueField: NSTextField {
    var changed: ((String) -> Void)?
    override func setAccessibilityValue(_ value: Any?) {
        guard let value = value as? String else { return }
        stringValue = value
        changed?(value)
    }
}

private final class Workspace: NSObject {
    let area = InputArea()
    let label = NSTextField(labelWithString: "0")
    var pointer: CGPoint?
    var held = false
    var hover = false
    var revision = 0
    var selectedTarget = "draft"
    var keyboardTarget = "draft"
    private var gesture = 0

    override init() {
        super.init()
        label.frame = CGRect(x: 16, y: 16, width: 65, height: 22)
        area.addSubview(label)
        area.handler = { [weak self] kind, event in self?.receive(kind, event) }
    }

    func update(_ kind: String) {
        revision += 1
        label.stringValue = String(revision)
        emit(kind, ["revision": revision, "pointer": pointer.map(point) as Any? ?? NSNull(),
                    "held": held, "hover": hover, "target": selectedTarget, "keyboardTarget": keyboardTarget,
                    "global": point(cursor()),
                    "active": NSApp.isActive, "key": area.window?.isKeyWindow ?? false])
    }

    @objc func press(_ sender: Any?) {
        selectedTarget = "button"
        update("ax-or-native-press")
    }

    func receive(_ kind: String, _ event: NSEvent) {
        let local = event.locationInWindow
        if kind.hasPrefix("os-") {
            emit(kind, ["local": point(local), "global": point(cursor()), "ownedHover": hover])
            return
        }
        let inside = CGRect(x: 0, y: 0, width: 280, height: 156).contains(local)
        let tag = event.cgEvent?.getIntegerValueField(.eventSourceUserData)
        if let tag, tag / 100000 == 33 {
            emit("native-callback", ["id": tag, "event": kind, "local": point(local), "inside": inside])
        }
        guard inside || (held && ["drag", "up"].contains(kind)), kind != "key" else { return }
        guard tag == clientTag || tag.map({ $0 / 100000 == 33 }) == true else {
            emit("unowned-event", ["event": kind, "local": point(local), "held": held, "id": fixtureSequence(event)])
            return
        }
        if kind == "drag" || kind == "up", !held { return }
        pointer = local
        hover = inside
        if kind == "down" {
            held = true
            selectedTarget = "canvas"
            gesture += 1
            let generation = gesture
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                guard let self, self.held, self.gesture == generation else { return }
                self.held = false
                self.update("cancel-timeout")
            }
        }
        if kind == "up" { held = false }
        if tag != clientTag {
            emit("delivered", ["id": fixtureSequence(event), "event": kind, "local": point(local), "held": held,
                               "osHeld": NSEvent.pressedMouseButtons & 1 != 0])
        }
        update(kind)
    }
}

@MainActor private func host(_ human: Bool, display: UInt32?, inputFD: Int32? = nil) {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    let screenKey = NSDeviceDescriptionKey("NSScreenNumber")
    guard let screen = human ? NSScreen.screens.first : NSScreen.screens.first(where: {
        ($0.deviceDescription[screenKey] as? NSNumber)?.uint32Value == display
    }),
          let primary = NSScreen.screens.first else { exit(3) }
    let rect = CGRect(x: screen.frame.minX + 100, y: screen.frame.maxY - 390, width: 400, height: 270)
    let workspace = Workspace()
    let window: NSWindow
    workspace.area.frame = CGRect(origin: .zero, size: rect.size)
    if human {
        window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false, screen: screen)
        workspace.label.stringValue = "Human fixture"
        workspace.area.handler = { kind, event in
            emit("human-" + kind, ["local": point(event.locationInWindow), "key": window.isKeyWindow,
                                   "field": window.firstResponder === workspace.area, "id": fixtureSequence(event)])
        }
    } else {
        let panel = ProxyPanel(contentRect: rect, styleMask: [.titled, .nonactivatingPanel],
                               backing: .buffered, defer: false, screen: screen)
        panel.hidesOnDeactivate = false
        window = panel
        let button = NSButton(title: "Workspace action", target: workspace, action: #selector(Workspace.press(_:)))
        button.frame = CGRect(x: 18, y: 192, width: 168, height: 30)
        button.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Select workspace draft") { [weak workspace] in
            guard let workspace else { return false }
            workspace.selectedTarget = "draft"
            workspace.keyboardTarget = "draft"
            workspace.update("semantic-focus")
            return true
        }])
        workspace.area.addSubview(button)
        let value = ValueField(string: "seed")
        value.setAccessibilityLabel("Workspace draft")
        value.frame = CGRect(x: 20, y: 228, width: 168, height: 24)
        value.changed = { [weak workspace] _ in
            workspace?.keyboardTarget = "draft"
            workspace?.update("ax-value")
        }
        workspace.area.addSubview(value)
    }
    window.setFrameOrigin(rect.origin)
    window.title = human ? "Workspace Human A" : "Workspace AI Proxy"
    window.acceptsMouseMovedEvents = true
    window.contentView = workspace.area
    let monitor = human ? NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .leftMouseDragged]) { event in
        emit("human-app-event", ["id": fixtureSequence(event), "window": event.windowNumber])
        return event
    } : nil
    defer { if let monitor { NSEvent.removeMonitor(monitor) } }
    let input = inputFD.map { FileHandle(fileDescriptor: $0, closeOnDealloc: true) }
    if let input {
        var pending = Data()
        let reader = DispatchSource.makeReadSource(fileDescriptor: input.fileDescriptor, queue: .main)
        reader.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = read(input.fileDescriptor, &bytes, bytes.count)
            guard count > 0 else { return }
            pending.append(contentsOf: bytes.prefix(count))
            while let end = pending.firstIndex(of: 10) {
                let fields = String(decoding: pending[..<end], as: UTF8.self).split(separator: " ")
                pending.removeSubrange(...end)
                guard fields.count == 7, Int(fields[0]) == window.windowNumber,
                      let id = Int64(fields[1]), id / 100000 == 33,
                      let x = Double(fields[3]), let y = Double(fields[4]),
                      (0..<280).contains(x), (0..<156).contains(y),
                      let delta = Int(fields[6]) else { continue }
                let kind = String(fields[2])
                let expectedHeld = kind == "down" || (workspace.held && kind != "up")
                guard (fields[5] == "1") == expectedHeld,
                      ["move", "down", "drag", "up", "scroll"].contains(kind),
                      kind != "down" || !workspace.held,
                      !["drag", "up"].contains(kind) || workspace.held else { continue }
                workspace.pointer = CGPoint(x: x, y: y)
                workspace.hover = true
                workspace.held = expectedHeld
                if kind == "down" { workspace.selectedTarget = "canvas" }
                emit("delivered", ["id": id, "event": kind, "local": [x,y], "held": workspace.held,
                                   "osHeld": NSEvent.pressedMouseButtons & 1 != 0, "scrollDelta": delta])
            }
        }
        reader.resume()
        withExtendedLifetime((workspace, input, reader)) {
            window.orderFrontRegardless()
            emit("ready", ["pid": getpid(), "wid": window.windowNumber,
                           "display": screen.deviceDescription[screenKey] as? NSNumber ?? 0,
                           "content": [rect.minX, primary.frame.maxY - rect.maxY, rect.width, rect.height]])
            app.run()
        }
        return
    }
    signal(SIGUSR1, SIG_IGN)
    let activation = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    activation.setEventHandler {
        app.activate(ignoringOtherApps: true)
        emit("self-activation", ["active": app.isActive, "key": window.isKeyWindow])
    }
    activation.resume()
    if human {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(workspace.area)
        app.activate(ignoringOtherApps: true)
    } else { window.orderFrontRegardless() }
    emit("ready", ["pid": getpid(), "wid": window.windowNumber,
                   "display": screen.deviceDescription[screenKey] as? NSNumber ?? 0,
                   "content": [rect.minX, primary.frame.maxY - rect.maxY, rect.width, rect.height]])
    withExtendedLifetime((workspace, activation)) { app.run() }
}

private func ax(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

@MainActor private func runClient(_ mode: String, _ pid: pid_t, _ wid: CGWindowID, _ origin: CGPoint) throws {
    let source = CGEventSource(stateID: .privateState)
    source?.userData = clientTag
    let target = CGPoint(x: origin.x + 190, y: origin.y + 180)
    let app = AXUIElementCreateApplication(pid)
    func children(_ node: AXUIElement) -> [AXUIElement] { ax(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    func catalog() -> [AXUIElement] {
        guard let w = (ax(app, kAXWindowsAttribute) as? [AXUIElement])?.first else { return [] }
        return children(w).flatMap { [$0] + children($0) }
    }
    func front() -> Int32 { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
    let before = cursor()
    if mode == "snapshot" {
        let tree = catalog().compactMap { node -> [String: String]? in
            guard let role = ax(node, kAXRoleAttribute) as? String else { return nil }
            return ["role": role, "title": ax(node, kAXTitleAttribute) as? String ?? "",
                    "description": ax(node, kAXDescriptionAttribute) as? String ?? "",
                    "value": ax(node, kAXValueAttribute) as? String ?? ""]
        }
        emit("tree", ["children": tree])
        return
    }
    if mode == "semantic" {
        let tree = catalog()
        guard let button = tree.first(where: { ax($0, kAXTitleAttribute) as? String == "Workspace action" }),
              let draft = tree.first(where: { ax($0, kAXRoleAttribute) as? String == kAXTextFieldRole }),
              let raw = ax(button, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { exit(4) }
        var position = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &position),
              CGRect(origin: origin, size: CGSize(width: 400, height: 270)).contains(position) else { exit(4) }
        var hit: AXUIElement?
        let hitResult = AXUIElementCopyElementAtPosition(app, Float(position.x + 4), Float(position.y + 4), &hit)
        let sameElement = hit.map { CFEqual($0, button) } ?? false
        let press = AXUIElementPerformAction(button, kAXPressAction as CFString)
        let set = AXUIElementSetAttributeValue(draft, kAXValueAttribute as CFString, "fixture draft" as CFString)
        emit("semantic", ["press": press.rawValue, "set": set.rawValue, "value": ax(draft, kAXValueAttribute) as? String ?? "",
                          "before": point(before), "after": point(cursor()), "front": front(),
                          "axPosition": point(position), "axHitResult": hitResult.rawValue, "axHitButton": sameElement])
        return
    }
    let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    typealias Post = @convention(c) (pid_t, CGEvent) -> Void
    typealias Locate = @convention(c) (CGEvent, Double, Double) -> Void
    typealias Stamp = @convention(c) (CGEvent, UInt32, Int64) -> Void
    let post = dlsym(sky, "SLEventPostToPid").map { unsafeBitCast($0, to: Post.self) }
    let locate = dlsym(sky, "CGEventSetWindowLocation").map { unsafeBitCast($0, to: Locate.self) }
    let stamp = dlsym(sky, "SLEventSetIntegerValueField").map { unsafeBitCast($0, to: Stamp.self) }
    if mode == "activate" || mode == "self-activate" {
        let sent = mode == "self-activate" ? kill(pid, SIGUSR1) == 0
            : NSRunningApplication(processIdentifier: pid)?.activate(options: []) ?? false
        Thread.sleep(forTimeInterval: 0.15)
        emit("activate", ["requested": sent, "front": front(), "proxy": pid])
    }
    if mode == "targeted" {
        guard let post, let locate, let stamp else { exit(4) }
        for (type, dx) in [(CGEventType.mouseMoved, 0), (.leftMouseDown, 0), (.leftMouseDragged, 30),
                           (.leftMouseUp, 45), (.scrollWheel, 45)] {
            let p = CGPoint(x: target.x + CGFloat(dx), y: target.y)
            let candidate = type == .scrollWheel
                ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -24, wheel2: 0, wheel3: 0)
                : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            guard let event = candidate else { exit(4) }
            event.location = p
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(wid))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(wid))
            let fields: [(UInt32, Int64)] = [(0, type == .leftMouseDown ? 2 : 3), (1, 1), (3, 0), (7, 3),
                                            (40, Int64(pid)), (51, Int64(wid)), (58, 6001),
                                            (91, Int64(wid)), (92, Int64(wid))]
            for (field, value) in fields { stamp(event, field, value) }
            locate(event, p.x - origin.x, 270 - (p.y - origin.y))
            post(pid, event)
            Thread.sleep(forTimeInterval: 0.09)
        }
        emit("targeted", ["before": point(before), "after": point(cursor()), "front": front()])
        return
    }
    let status = CGWarpMouseCursorPosition(target)
    emit("warp", ["status": status.rawValue, "target": point(target), "sample": point(cursor()), "front": front()])
    Thread.sleep(forTimeInterval: 0.40)
    let sampled = cursor()
    let used = mode == "reread" ? sampled : target
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: used, mouseButton: .left)?.post(tap: .cgSessionEventTap)
        Thread.sleep(forTimeInterval: 0.08)
    }
    emit("global-click", ["mode": mode, "preClick": point(sampled), "used": point(used), "front": front()])
}

private func humanEvents(_ mode: String, _ origin: CGPoint) {
    let source = CGEventSource(stateID: .hidSystemState)
    let p = CGPoint(x: origin.x + 187, y: origin.y + 178)
    func mouse(_ type: CGEventType, dx: CGFloat = 0) {
        let to = CGPoint(x: p.x + dx, y: p.y)
        let event = type == .scrollWheel
            ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -24, wheel2: 0, wheel3: 0)
            : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: to, mouseButton: .left)
        event?.location = to
        event?.post(tap: .cghidEventTap)
    }
    if mode == "mouse" {
        for _ in 0..<3 {
            mouse(.mouseMoved)
            mouse(.leftMouseDown)
            for dx in [10.0, 25.0, 42.0] { mouse(.leftMouseDragged, dx: dx); Thread.sleep(forTimeInterval: 0.025) }
            mouse(.leftMouseUp, dx: 42)
            mouse(.scrollWheel, dx: 42)
            Thread.sleep(forTimeInterval: 0.075)
        }
    } else {
        for _ in 0..<24 {
            for down in [true, false] {
                CGEvent(keyboardEventSource: source, virtualKey: 40, keyDown: down)?.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.038)
        }
    }
}

@main private struct Probe {
    @MainActor static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "human":
            host(true, display: nil)
        case "proxy":
            guard (2...3).contains(args.count), let display = UInt32(args[1]) else { exit(2) }
            host(false, display: display, inputFD: args.count == 3 ? Int32(args[2]) : nil)
        case "human-events":
            guard args.count == 4, let x = Double(args[2]), let y = Double(args[3]) else { exit(2) }
            humanEvents(args[1], CGPoint(x: x, y: y))
        case "snapshot":
            guard args.count == 3, let pid = Int32(args[1]), let wid = UInt32(args[2]) else { exit(2) }
            _ = NSApplication.shared
            do {
                let inventory = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                if let window = inventory.windows.first(where: { $0.windowID == wid }) {
                    let config = SCStreamConfiguration()
                    config.showsCursor = false
                    config.width = Int(window.frame.width)
                    config.height = Int(window.frame.height)
                    let img = try await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
                    if let bytes = img.dataProvider?.data {
                        emit("image", ["hash": SHA256.hash(data: bytes as Data).description,
                                       "width": img.width, "height": img.height])
                    } else { emit("image-unavailable", ["error": "no pixel data"]) }
                } else { emit("image-unavailable", ["error": "window not enumerated"]) }
            } catch {
                emit("image-unavailable", ["error": String(describing: error)])
            }
            try runClient("snapshot", pid, wid, .zero)
        case "client":
            guard args.count == 6, let pid = Int32(args[2]), let wid = UInt32(args[3]),
                  let x = Double(args[4]), let y = Double(args[5]) else { exit(2) }
            try runClient(args[1], pid, wid, CGPoint(x: x, y: y))
        default: exit(2)
        }
    }
}
