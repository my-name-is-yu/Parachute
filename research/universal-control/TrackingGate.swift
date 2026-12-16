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
    application.synthesize = args[3] == "synth"
    window.orderFrontRegardless()
    if args[0] != "inactive" {
        (args[0] == "key" ? window : other).makeKeyAndOrderFront(nil)
        application.activate(ignoringOtherApps: true)
    }
    emit("tracking-ready", ["pid": getpid(), "wid": window.windowNumber,
                            "x": window.frame.minX,
                            "y": CGDisplayBounds(CGMainDisplayID()).height - window.frame.maxY])
    withExtendedLifetime((window, other)) { application.run() }
}

@MainActor
private final class GateApplication: NSApplication {
    weak var target: NSWindow?
    var synthesize = false
    private var began = false

    override func sendEvent(_ event: NSEvent) {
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
        emit("tracking-view", ["kind": event.type.rawValue, "origin": origin, "entered": entered,
                               "localHeld": held, "sharedHeld": NSEvent.pressedMouseButtons & 1 != 0,
                               "active": NSApp.isActive, "key": window?.isKeyWindow ?? false,
                               "cursorX": NSEvent.mouseLocation.x, "cursorY": NSEvent.mouseLocation.y,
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
    guard args.count == 2, let pid = pid_t(args[0]), let wid = Int32(args[1]),
          let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(wid)) as? [[String: Any]],
          let row = rows.first, row[kCGWindowOwnerPID as String] as? pid_t == pid,
          let raw = row[kCGWindowBounds as String] as? NSDictionary,
          let bounds = CGRect(dictionaryRepresentation: raw), CGPreflightPostEventAccess(),
          let source = CGEventSource(stateID: .privateState),
          !CGEventSource.buttonState(.combinedSessionState, button: .left) else {
        emit("tracking-refused")
        return
    }
    let sequence: [(CGEventType, CGFloat)] = [(.mouseMoved, gateStartX), (.leftMouseDown, gateStartX),
                                             (.leftMouseDragged, 180), (.leftMouseUp, 180)]
    for (kind, x) in sequence {
        let local = CGPoint(x: x, y: 140)
        let screen = CGPoint(x: bounds.minX + x, y: bounds.minY + local.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: screen,
                                  mouseButton: .left),
              skyPost(event, pid: pid, target: wid, arm: gateArm, windowLocation: local, mouseSubtype: 0)
        else {
            emit("tracking-incomplete", ["kind": kind.rawValue])
            return
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.06))
    }
    emit("tracking-sent")
}
