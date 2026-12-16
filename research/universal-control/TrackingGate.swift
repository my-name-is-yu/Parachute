import AppKit

private let gateArm = 15
private let gateStartX: CGFloat = 140

@MainActor
func trackingGate(_ args: [String]) {
    guard args.count == 4 else { return }
    let application = GateApplication.shared as! GateApplication
    application.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 110, y: 405, width: 420, height: 380),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let other = NSWindow(contentRect: NSRect(x: 560, y: 110, width: 170, height: 150),
                         styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Owned tracking gate"
    other.title = "Owned alternate key"
    let view = GateView(frame: window.contentLayoutRect)
    let scopes: [String: NSTrackingArea.Options] = [
        "always": .activeAlways, "key": .activeInKeyWindow, "app": .activeInActiveApp
    ]
    guard let option = scopes[args[2]] else { return }
    let area = NSTrackingArea(rect: .zero, options: [option, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                              owner: view, userInfo: nil)
    view.addTrackingArea(area)
    view.firstMouse = args[1] == "accept"
    window.contentView = view
    window.acceptsMouseMovedEvents = true
    application.target = window
    application.alternate = other
    application.synthesize = args[3] == "synth"
    if args[3] == "focus-hid" { window.level = .statusBar }
    if ["focus", "focus-hid"].contains(args[3]) { application.observeFocus() }
    window.orderFrontRegardless()
    if args[0] != "inactive" {
        (args[0] == "key" ? window : other).makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
    }
    emit("tracking-ready", ["pid": getpid(), "wid": window.windowNumber, "alternate": other.windowNumber,
                            "x": window.frame.minX,
                            "y": CGDisplayBounds(CGMainDisplayID()).height - window.frame.maxY])
    withExtendedLifetime((window, other)) { application.run() }
}

@MainActor
private final class GateApplication: NSApplication {
    weak var target: NSWindow?
    weak var alternate: NSWindow?
    var synthesize = false
    private var began = false
    private var focusState: [String: Int] = [:]

    func observeFocus() {
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                let name = notification.name.rawValue
                MainActor.assumeIsolated { emit("tracking-focus-notification", ["name": name]) }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 0.015, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleFocus() }
        }
    }

    private func sampleFocus() {
        let state = ["active": isActive ? 1 : 0, "key": keyWindow?.windowNumber ?? 0,
                     "targetKey": target?.isKeyWindow == true ? 1 : 0,
                     "alternateKey": alternate?.isKeyWindow == true ? 1 : 0,
                     "front": Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)]
        if state != focusState {
            focusState = state
            emit("tracking-focus", state)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        traceStreamKey("tracking-target", event)
        traceTrackingHID(event)
        guard let target, let view = target.contentView as? GateView else {
            return super.sendEvent(event)
        }
        let targeted = event.windowNumber == target.windowNumber
            && [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type)
        if targeted {
            if !began && abs(event.locationInWindow.x - gateStartX) < 0.01 {
                began = true
                let cursor = CGEvent(source: nil)?.location
                let above = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow,
                                                       CGWindowID(target.windowNumber)) as? [[String: Any]] ?? []
                let covering = above.filter { row in
                    guard row[kCGWindowLayer as String] as? Int == 0,
                          let cursor, let raw = row[kCGWindowBounds as String] as? NSDictionary,
                          let bounds = CGRect(dictionaryRepresentation: raw) else { return false }
                    return bounds.contains(cursor)
                }
                emit("tracking-before", ["active": isActive, "key": target.isKeyWindow,
                                         "inside": view.bounds.contains(view.convert(target.mouseLocationOutsideOfEventStream, from: nil)),
                                         "entered": view.entered, "coveringLayerZero": covering.count])
                if synthesize { synthesizeTracking(.mouseEntered, from: event, window: target, view: view) }
            }
            emit("tracking-receipt", ["kind": event.type.rawValue, "wid": event.windowNumber,
                                      "active": isActive, "key": target.isKeyWindow])
        }
        super.sendEvent(event)
        if targeted && synthesize && event.type == .leftMouseUp {
            synthesizeTracking(.mouseExited, from: event, window: target, view: view)
        }
    }

    private func synthesizeTracking(_ type: NSEvent.EventType, from event: NSEvent, window: NSWindow, view: GateView) {
        guard let tracking = NSEvent.enterExitEvent(with: type, location: event.locationInWindow,
                                                    modifierFlags: [], timestamp: event.timestamp,
                                                    windowNumber: window.windowNumber, context: nil,
                                                    eventNumber: 0, trackingNumber: 0, userData: nil) else { return }
        view.record(tracking, origin: "receiver-local")
    }
}

@MainActor
private final class GateView: NSView {
    var firstMouse = false
    var entered = false
    private var held = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        emit("tracking-first-mouse", ["accept": firstMouse])
        return firstMouse
    }

    func record(_ event: NSEvent, origin: String = "appkit") {
        if event.type == .mouseEntered { entered = true }
        if event.type == .mouseExited { entered = false }
        if event.type == .leftMouseDown { held = true }
        if event.type == .leftMouseUp { held = false }
        let cursor = NSEvent.mouseLocation
        let windowCursor = window?.mouseLocationOutsideOfEventStream
        emit("tracking-view", ["kind": event.type.rawValue, "origin": origin, "entered": entered,
                               "localHeld": held, "sharedHeld": NSEvent.pressedMouseButtons & 1 != 0,
                               "active": NSApp.isActive, "key": window?.isKeyWindow ?? false,
                               "cursorX": cursor.x, "cursorY": cursor.y,
                               "windowCursorX": windowCursor?.x ?? 0, "windowCursorY": windowCursor?.y ?? 0,
                               "x": event.locationInWindow.x, "y": event.locationInWindow.y])
    }

    override func mouseEntered(with event: NSEvent) { record(event) }
    override func mouseExited(with event: NSEvent) { record(event) }
    override func mouseMoved(with event: NSEvent) { record(event) }
    override func mouseDown(with event: NSEvent) { record(event) }
    override func mouseDragged(with event: NSEvent) { record(event) }
    override func mouseUp(with event: NSEvent) { record(event) }
}

@MainActor
func sendTrackingGate(_ args: [String]) {
    guard args.count == 2 || (args.count == 3 && ["overlap", "no-fields"].contains(args[2])),
          let pid = pid_t(args[0]), let wid = Int32(args[1]),
          let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(wid)) as? [[String: Any]],
          let row = rows.first, row[kCGWindowOwnerPID as String] as? pid_t == pid,
          let raw = row[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: raw), CGPreflightPostEventAccess(),
          let source = CGEventSource(stateID: .privateState),
          !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
        emit("tracking-refused")
        return
    }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let overlap = args.last == "overlap"
    let sequence: [(CGEventType, CGFloat)] = [(.mouseMoved, gateStartX), (.leftMouseDown, gateStartX)]
        + (overlap ? [155, 170, 185, 200, 215, 230] : [180]).map { (.leftMouseDragged, $0) }
        + [(.leftMouseUp, overlap ? 230 : 180)]
    var last: CGPoint?
    func send(_ type: CGEventType, _ point: CGPoint) -> Bool {
        let screen = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: screen,
                                  mouseButton: .left) else { return false }
        return skyPost(event, pid: pid, target: wid, arm: gateArm, windowLocation: point, mouseSubtype: 0,
                       pointerWindow: args.last == "no-fields" ? 0 : nil)
    }
    for (kind, x) in sequence {
        let local = CGPoint(x: x, y: 140)
        guard (!overlap || NSWorkspace.shared.frontmostApplication?.processIdentifier == front),
              send(kind, local) else {
            if let last { _ = send(.leftMouseUp, last) }
            emit("tracking-incomplete", ["kind": kind.rawValue])
            return
        }
        if kind != .mouseMoved { last = local }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: overlap ? 0.085 : 0.06))
    }
    emit("tracking-sent")
}

@MainActor
func sendTrackingHID(_ args: [String]) {
    guard args.count == 4, let front = pid_t(args[0]), let pid = pid_t(args[1]), let wid = CGWindowID(args[2]),
          ["human", "receiver"].contains(args[3]), let app = NSRunningApplication(processIdentifier: pid),
          let url = app.executableURL?.resolvingSymlinksInPath(),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
          CGPreflightPostEventAccess(), !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let source = CGEventSource(stateID: .hidSystemState) else {
        emit("tracking-hid-refused", ["reason": "identity, foreground or HID precondition"])
        return
    }
    let receiver = args[3] == "receiver"
    let sender = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let executable = receiver ? sender : sender.deletingLastPathComponent().appendingPathComponent("fixture")
    let title = receiver ? "Owned tracking gate" : "Universal Control Human"
    guard url == executable else {
        emit("tracking-hid-refused", ["reason": "not an owned fixture"])
        return
    }
    func point(_ offset: CGFloat) -> CGPoint? {
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              let index = rows.firstIndex(where: { $0[kCGWindowNumber as String] as? CGWindowID == wid }),
              rows[index][kCGWindowOwnerPID as String] as? pid_t == pid,
              rows[index][kCGWindowName as String] as? String == title,
              let raw = rows[index][kCGWindowBounds as String] as? NSDictionary,
              let box = CGRect(dictionaryRepresentation: raw) else { return nil }
        let point = CGPoint(x: box.midX + offset, y: box.minY + (receiver ? 100 : 50))
        guard box.contains(point), CGDisplayBounds(CGMainDisplayID()).contains(point),
              !rows.prefix(index).contains(where: { above in
                  guard let layer = above[kCGWindowLayer as String] as? Int, layer >= 0,
                        let raw = above[kCGWindowBounds as String] as? NSDictionary,
                        let bounds = CGRect(dictionaryRepresentation: raw) else { return false }
                  if above[kCGWindowOwnerName as String] as? String == "Window Server",
                     layer == CGWindowLevelForKey(.cursorWindow) { return false }
                  return bounds.contains(point)
              }) else { return nil }
        return point
    }
    let offsets: [CGFloat] = receiver ? [0] : [-36, -12, 12, 36]
    for offset in offsets {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
              let location = point(offset),
              let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: location,
                                 mouseButton: .left) else {
            emit("tracking-hid-refused", ["reason": "window point occluded or foreground changed"])
            return
        }
        move.setIntegerValueField(.eventSourceUserData, value: trackingHIDMarker)
        move.post(tap: .cghidEventTap)
        emit("tracking-hid-post", ["kind": move.type.rawValue, "wid": wid])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
    }
    guard let offset = offsets.last, NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let location = point(offset),
          let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: location, mouseButton: .left),
          let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: location, mouseButton: .left) else {
        emit("tracking-hid-refused", ["reason": "click precondition changed"])
        return
    }
    for event in [down, up] {
        event.setIntegerValueField(.eventSourceUserData, value: trackingHIDMarker)
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.post(tap: .cghidEventTap)
        emit("tracking-hid-post", ["kind": event.type.rawValue, "wid": wid])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.055))
    }
}

@MainActor
func sendTrackingFocusRecords(_ args: [String]) {
    let steps = ["defocus": (UInt8(0x0D), UInt8(2)), "focus": (UInt8(0x0D), UInt8(1)),
                 "key1": (UInt8(1), UInt8(0)), "key2": (UInt8(2), UInt8(0))]
    guard args.count >= 4, let pid = pid_t(args[0]), let alternate = Int32(args[1]), let target = Int32(args[2]),
          let app = NSRunningApplication(processIdentifier: pid),
          app.executableURL?.resolvingSymlinksInPath().path ==
            URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path,
          let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != pid,
          let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]],
          [(alternate, "Owned alternate key"), (target, "Owned tracking gate")].allSatisfy({ wid, title in
              windows.contains { row in
                  row[kCGWindowNumber as String] as? Int32 == wid &&
                  row[kCGWindowOwnerPID as String] as? pid_t == pid &&
                  row[kCGWindowName as String] as? String == title
              }
          }), args.dropFirst(3).allSatisfy({ steps[$0] != nil }) else {
        emit("tracking-focus-refused")
        return
    }
    for name in args.dropFirst(3) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front, let (kind, subtype) = steps[name] else {
            emit("tracking-focus-aborted", ["step": name])
            return
        }
        skyFocusRecord(pid, window: name == "defocus" ? alternate : target, kind: kind, subtype: subtype)
        if name == "defocus" || name == "focus" {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
        }
    }
}

@MainActor
func sendTrackingFocusStock(_ args: [String]) {
    let steps = ["defocus": (UInt8(0x0D), UInt8(2)), "focus": (UInt8(0x0D), UInt8(1)),
                 "key1": (UInt8(1), UInt8(0)), "key2": (UInt8(2), UInt8(0))]
    guard args.count >= 4, let pid = pid_t(args[0]), let target = Int32(args[1]),
          let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == args[2],
          let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != pid, !app.isActive,
          let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(target)) as? [[String: Any]],
          rows.first?[kCGWindowOwnerPID as String] as? pid_t == pid,
          args.dropFirst(3).allSatisfy({ steps[$0] != nil }) else {
        emit("tracking-focus-stock-refused")
        return
    }
    for name in args.dropFirst(3) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front,
              let (kind, subtype) = steps[name] else {
            emit("tracking-focus-stock-aborted", ["step": name])
            return
        }
        skyFocusRecord(pid, window: target, kind: kind, subtype: subtype)
        if name == "defocus" || name == "focus" {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
        }
    }
    emit("tracking-focus-stock-sent", ["pid": pid, "window": target])
}

@MainActor
func sendTrackingHumanClick(_ args: [String]) {
    guard args.count == 2, let pid = pid_t(args[0]), let wid = CGWindowID(args[1]),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
          let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
          let row = rows.first(where: { $0[kCGWindowNumber as String] as? CGWindowID == wid }),
          row[kCGWindowOwnerPID as String] as? pid_t == pid,
          row[kCGWindowName as String] as? String == "Universal Control Human",
          let raw = row[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: raw),
          CGPreflightPostEventAccess(), !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let source = CGEventSource(stateID: .hidSystemState) else {
        emit("tracking-click-refused")
        return
    }
    let above = rows.prefix { $0[kCGWindowNumber as String] as? CGWindowID != wid }
    let covering = above.compactMap { row -> CGRect? in
        guard let layer = row[kCGWindowLayer as String] as? Int, layer >= 0,
              let raw = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }
    let points = [0.5, 0.65, 0.85].map { CGPoint(x: box.minX + box.width * $0, y: box.minY + 14) }
    guard let point = points.first(where: { p in !covering.contains { $0.contains(p) } }),
       let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
       let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
    else {
        emit("tracking-click-refused")
        return
    }
    emit("tracking-click-begin", ["recipient": pid])
    down.setIntegerValueField(.eventSourceUserData, value: probeMarker + 16)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    emit("tracking-click-sent", ["recipient": pid])
}
