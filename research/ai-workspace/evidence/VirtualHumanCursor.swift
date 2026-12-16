import AppKit

private let humanTag: Int64 = 0x50415248
private let clientTag: Int64 = 0x50415243
private let clock = { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private let motionTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
private let eventTypes = motionTypes + [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown,
                                        .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel]
private func point(_ value: CGPoint) -> [CGFloat] { [value.x, value.y] }
private func cursor() -> CGPoint { CGEvent(source: nil)!.location }

private func emit(_ data: [String: Any]) {
    let json = try! JSONSerialization.data(withJSONObject: data.merging(["t": clock()]) { $1 }, options: [.sortedKeys])
    print(String(decoding: json, as: UTF8.self))
}

private final class Surface: NSView {
    let name: String

    init(_ name: String, frame: NSRect) {
        self.name = name
        super.init(frame: frame)
        let text = NSTextField(labelWithString: name)
        text.frame.origin = CGPoint(x: 8, y: 8)
        addSubview(text)
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited,
                                                             .mouseMoved], owner: self))
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: name == "left" ? .iBeam : .pointingHand)
    }

    func received(_ name: String, _ event: NSEvent) {
        let system = NSCursor.currentSystem?.image.tiffRepresentation
        let shape = system == nil ? "unavailable" : ([
            ("arrow", NSCursor.arrow), ("ibeam", .iBeam), ("hand", .pointingHand)
        ].first { $0.1.image.tiffRepresentation == system }?.0 ?? "other")
        emit(["kind": "receive", "surface": self.name, "event": name, "local": point(event.locationInWindow),
              "system": point(cursor()), "shape": shape,
              "tag": event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0,
              "sequence": event.cgEvent?.getIntegerValueField(.mouseEventNumber) ?? 0])
    }

    override func mouseEntered(with event: NSEvent) { received("enter", event) }
    override func mouseExited(with event: NSEvent) { received("exit", event) }
    override func mouseMoved(with event: NSEvent) { received("move", event) }
    override func mouseDown(with event: NSEvent) { received("down", event) }
    override func mouseDragged(with event: NSEvent) { received("drag", event) }
    override func mouseUp(with event: NSEvent) { received("up", event) }
    override func scrollWheel(with event: NSEvent) { received("scroll", event) }
}

private final class Overlay: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class Trial {
    let physical: CGRect
    let humanBounds: CGRect
    let overlay: Overlay
    var human: CGPoint = .zero
    var rewrite = false
    var disabled = false

    init(physical: CGRect, humanBounds: CGRect, overlay: Overlay) {
        self.physical = physical
        self.humanBounds = humanBounds
        self.overlay = overlay
    }

    func draw(_ expected: CGPoint, sequence: Int64) {
        let before = clock()
        let view = overlay.contentView as! NSImageView
        let shape: NSCursor = expected.x < humanBounds.midX ? .iBeam : .pointingHand
        view.image = shape.image
        overlay.setFrameTopLeftPoint(CGPoint(x: expected.x - shape.hotSpot.x,
                                             y: physical.maxY - expected.y + shape.hotSpot.y))
        emit(["kind": "overlay", "sequence": sequence, "requested": point(expected),
              "origin": point(overlay.frame.origin), "shape": expected.x < humanBounds.midX ? "ibeam" : "hand",
              "updateNs": clock() - before])
    }

    func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { disabled = true }
        let tag = event.getIntegerValueField(.eventSourceUserData)
        guard tag == humanTag, eventTypes.contains(type) else { return Unmanaged.passUnretained(event) }
        let original = event.location
        let delta = CGPoint(x: CGFloat(event.getIntegerValueField(.mouseEventDeltaX)),
                            y: CGFloat(event.getIntegerValueField(.mouseEventDeltaY)))
        if rewrite {
            if motionTypes.contains(type) {
                human.x = min(physical.maxX - 1, max(physical.minX, human.x + delta.x))
                human.y = min(physical.maxY - 1, max(physical.minY, human.y + delta.y))
            }
            event.location = human
        }
        let sequence = event.getIntegerValueField(.mouseEventNumber)
        let sent = event.location
        if rewrite { DispatchQueue.main.async { self.draw(sent, sequence: sequence) } }
        emit(["kind": "tap", "type": type.rawValue, "sequence": sequence, "original": point(original),
              "location": point(sent), "system": point(cursor()), "delta": point(delta),
              "rewrite": rewrite, "pid": event.getIntegerValueField(.eventSourceUnixProcessID)])
        return Unmanaged.passUnretained(event)
    }
}

private func main() -> Int32 {
    let args = CommandLine.arguments
    guard args.count == 3, let x = Double(args[1]), let y = Double(args[2]),
          CGPreflightListenEventAccess(), CGPreflightPostEventAccess(),
          NSEvent.pressedMouseButtons == 0 else { return 2 }
    let virtual = CGPoint(x: x, y: y)
    let did = CGMainDisplayID()
    let physical = CGDisplayBounds(did)
    let original = cursor()
    guard !physical.contains(virtual), physical.contains(original) else { return 3 }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.finishLaunching()
    let window = NSWindow(contentRect: CGRect(x: 100, y: physical.maxY - 510, width: 440, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Parachute Virtual Human"
    window.acceptsMouseMovedEvents = true
    let root = NSView(frame: window.contentView!.bounds)
    root.addSubview(Surface("left", frame: CGRect(x: 0, y: 0, width: 220, height: 240)))
    root.addSubview(Surface("right", frame: CGRect(x: 220, y: 0, width: 220, height: 240)))
    let popup = NSPopUpButton(frame: CGRect(x: 22, y: 34, width: 160, height: 30))
    popup.addItems(withTitles: ["Fixture menu", "Alternative"])
    root.addSubview(popup)
    window.contentView = root
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)

    let overlay = Overlay(contentRect: CGRect(x: 0, y: 0, width: 24, height: 24), styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true
    overlay.level = .statusBar
    overlay.contentView = NSImageView(frame: overlay.contentView!.bounds)
    let content = window.contentRect(forFrameRect: window.frame)
    let bounds = CGRect(x: content.minX, y: physical.maxY - content.maxY, width: content.width, height: content.height)
    let trial = Trial(physical: physical, humanBounds: bounds, overlay: overlay)
    let mask = eventTypes.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
    guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: { _, type, event, user in
        guard let user else { return Unmanaged.passUnretained(event) }
        return Unmanaged<Trial>.fromOpaque(user).takeUnretainedValue().handle(type, event)
    }, userInfo: Unmanaged.passUnretained(trial).toOpaque()) else { return 4 }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    defer { CFMachPortInvalidate(tap); CGWarpMouseCursorPosition(original) }

    func pump() {
        let end = Date().addingTimeInterval(0.07)
        while Date() < end, let event = app.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
            app.sendEvent(event)
        }
    }
    for _ in 0..<10 where !app.isActive { pump() }
    guard app.isActive, window.isKeyWindow else {
        emit(["kind": "setup", "active": app.isActive, "key": window.isKeyWindow])
        return 5
    }
    let left = CGPoint(x: bounds.minX + 95, y: bounds.midY)
    let right = CGPoint(x: bounds.minX + 305, y: bounds.midY)
    let end = CGPoint(x: right.x + 38, y: right.y + 20)
    let source = CGEventSource(stateID: .hidSystemState)!
    let client = CGEventSource(stateID: .privateState)!
    source.userData = humanTag
    client.userData = clientTag
    var sequence: Int64 = 0
    func send(_ type: CGEventType, expected: CGPoint, raw: CGPoint, dx: Int64 = 0, dy: Int64 = 0) {
        sequence += 1
        let event = type == .scrollWheel
            ? CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1, wheel1: -90, wheel2: 0, wheel3: 0)
            : CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: raw, mouseButton: .left)
        guard let event else { return }
        event.location = raw
        event.setIntegerValueField(.mouseEventDeltaX, value: dx)
        event.setIntegerValueField(.mouseEventDeltaY, value: dy)
        event.setIntegerValueField(.mouseEventNumber, value: sequence)
        emit(["kind": "send", "sequence": sequence, "type": type.rawValue, "expected": point(expected), "raw": point(raw)])
        event.post(tap: .cghidEventTap)
        pump()
    }
    func stroke(rawVirtual: Bool) {
        let raw = { (expected: CGPoint) in rawVirtual ? virtual : expected }
        send(.mouseMoved, expected: left, raw: raw(left))
        send(.leftMouseDown, expected: left, raw: raw(left))
        send(.leftMouseUp, expected: left, raw: raw(left))
        if rawVirtual {
            let status = CGWarpMouseCursorPosition(virtual)
            pump()
            emit(["kind": "client-warp", "status": status.rawValue, "system": point(cursor()), "human": point(trial.human)])
        }
        send(.mouseMoved, expected: right, raw: raw(right), dx: Int64(right.x - left.x))
        send(.leftMouseDown, expected: right, raw: raw(right))
        if rawVirtual {
            let posted = CGPoint(x: virtual.x + 24, y: virtual.y)
            CGEvent(mouseEventSource: client, mouseType: .mouseMoved, mouseCursorPosition: posted, mouseButton: .left)?
                .post(tap: .cgSessionEventTap)
            pump()
            emit(["kind": "client-post", "requested": point(posted), "system": point(cursor()), "human": point(trial.human)])
        }
        send(.leftMouseDragged, expected: end, raw: raw(end), dx: 38, dy: 20)
        send(.leftMouseUp, expected: end, raw: raw(end))
        send(.scrollWheel, expected: end, raw: raw(end))
    }
    emit(["kind": "ready", "bounds": [bounds.minX, bounds.minY, bounds.width, bounds.height],
          "window": window.windowNumber, "physical": did])
    emit(["kind": "phase", "phase": "baseline"])
    stroke(rawVirtual: false)
    guard NSEvent.pressedMouseButtons == 0 else { return 6 }

    let cursorVisibility = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGCursorIsVisible").map {
        unsafeBitCast($0, to: (@convention(c) () -> UInt32).self)
    }
    let visibleBefore = cursorVisibility?()
    let hidden = CGDisplayHideCursor(did)
    defer {
        if hidden == .success {
            let restored = CGDisplayShowCursor(did)
            emit(["kind": "visibility-restore", "status": restored.rawValue, "after": cursorVisibility?() ?? 2])
        }
    }
    emit(["kind": "visibility", "before": visibleBefore ?? 2, "hideStatus": hidden.rawValue,
          "after": cursorVisibility?() ?? 2])
    overlay.orderFrontRegardless()
    trial.human = left
    trial.rewrite = true
    emit(["kind": "phase", "phase": "virtual"])
    stroke(rawVirtual: true)
    for _ in 0..<3 { pump() }
    emit(["kind": "done", "system": point(cursor()), "human": point(trial.human),
          "active": app.isActive, "key": window.isKeyWindow, "tapDisabled": trial.disabled])

    var menuBegan = false
    let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                                         object: popup.menu, queue: nil) { _ in
        menuBegan = true
        emit(["kind": "menu-began", "system": point(cursor())])
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let menuPoint = CGPoint(x: bounds.minX + popup.frame.midX, y: bounds.maxY - popup.frame.midY)
    trial.human = menuPoint
    let cancellation = Timer(timeInterval: 0.35, repeats: false) { _ in popup.menu?.cancelTracking() }
    RunLoop.current.add(cancellation, forMode: .common)
    RunLoop.current.add(cancellation, forMode: .eventTracking)
    send(.leftMouseDown, expected: menuPoint, raw: virtual)
    send(.leftMouseUp, expected: menuPoint, raw: virtual)
    emit(["kind": "menu-result", "tracking": menuBegan, "selection": popup.indexOfSelectedItem])

    for (name, target) in [
        ("menu-bar-middle", CGPoint(x: physical.midX, y: physical.minY + 1)),
        ("dock-edge-middle", CGPoint(x: physical.midX, y: physical.maxY - 1)),
        ("top-left-corner", CGPoint(x: physical.minX, y: physical.minY))
    ] {
        trial.human = target
        send(.mouseMoved, expected: target, raw: virtual)
        emit(["kind": "edge", "edge": name, "target": point(target), "system": point(cursor()),
              "active": app.isActive, "key": window.isKeyWindow])
    }
    return trial.disabled ? 7 : 0
}

exit(main())
