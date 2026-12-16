import AppKit
import SwiftUI

@MainActor
func emit(_ event: String, _ fields: [String: Any] = [:]) {
    var record = fields
    record["event"] = event
    record["time"] = ProcessInfo.processInfo.systemUptime
    guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
    print(String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

final class MarkedEditor: NSTextView {
    static let streamTag: Int64 = 0x50415241
    var streamRole = "original"

    override func keyDown(with event: NSEvent) {
        let serial = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
        if serial >> 16 == Self.streamTag {
            emit("stream-key", ["serial": serial & 0xffff, "receiver": window?.windowNumber ?? 0, "role": streamRole,
                                "characters": event.characters ?? ""])
        }
        if ProbeApplication.activeProbe != nil {
            emit("human-key", ["hadMark": hasMarkedText(), "wid": event.windowNumber,
                               "receiver": window?.windowNumber ?? 0, "characters": event.characters ?? ""])
        }
        super.keyDown(with: event)
        if serial >> 16 == Self.streamTag {
            emit("stream-storage", ["serial": serial & 0xffff, "receiver": window?.windowNumber ?? 0, "role": streamRole,
                                    "value": string, "marked": hasMarkedText()])
        }
    }

    override func unmarkText() {
        emit("human-unmark", ["hadMark": hasMarkedText()])
        super.unmarkText()
    }
}

@MainActor
func traceStreamKey(_ stage: String, _ event: NSEvent, mode: String? = nil) {
    guard event.type == .keyDown, let data = event.cgEvent?.getIntegerValueField(.eventSourceUserData),
          data >> 16 == MarkedEditor.streamTag else { return }
    emit(stage, ["serial": data & 0xffff, "pid": getpid(), "window": event.windowNumber,
                 "mode": mode ?? ""])
}

final class ContextProbeButton: NSButton {
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu else { return false }
        emit("context-action")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            menu.popUp(positioning: nil, at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
        }
        return true
    }
}

final class DrawnMenuPad: NSView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Drawn menu pad" }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        bounds.fill()
        ("Drawn menu pad" as NSString).draw(at: CGPoint(x: 8, y: 8),
                                             withAttributes: [.foregroundColor: NSColor.white])
    }

    override func mouseDown(with event: NSEvent) {
        emit("drawn-pad-down")
        _ = accessibilityPerformShowMenu()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            menu.popUp(positioning: nil, at: CGPoint(x: self.bounds.midX, y: self.bounds.midY), in: self)
        }
        return true
    }
}

@MainActor
final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate, NSMenuDelegate {
    var human: NSWindow?
    var target: NSWindow?
    var editor: MarkedEditor?
    var probeEditor: NSTextView?
    var counter: NSTextField?
    var canvases: [TrackingView] = []
    var count = 0
    var timer: Timer?
    weak var trackedMenu: NSMenu?
    let swiftUI = CommandLine.arguments.contains("swiftui")
    let continuityProbe = CommandLine.arguments.contains("continuity-probe")
    let menuProbe = CommandLine.arguments.contains("menu-probe")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let human = NSWindow(contentRect: CGRect(x: 60, y: 100, width: 450, height: 250),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        human.title = "Universal Control Human"
        if CommandLine.arguments.contains("continuity-mouse") {
            human.acceptsMouseMovedEvents = true
            human.level = .statusBar
            human.setFrameOrigin(CGPoint(x: CGDisplayBounds(CGMainDisplayID()).maxX - 470, y: 90))
        }
        human.delegate = self
        let editor = MarkedEditor(frame: human.contentView!.bounds)
        human.contentView = editor
        if CommandLine.arguments.contains("continuity-mouse") {
            editor.addSubview(ContinuityMousePad(frame: CGRect(x: 0, y: editor.bounds.height - 70,
                                                              width: editor.bounds.width, height: 70)))
        }
        self.human = human
        self.editor = editor
        human.makeKeyAndOrderFront(nil)
        human.makeFirstResponder(editor)
        NSApp.activate(ignoringOtherApps: true)

        let target = ProbeWindow(contentRect: CGRect(x: 530, y: 98, width: 385, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        target.title = "Universal Control Target"
        target.delegate = self
        self.target = target
        if menuProbe {
            target.title = "Universal Control Menu Target"
            installMenus(in: target.contentView!)
        } else if swiftUI {
            target.contentView = NSHostingView(rootView: SwiftControls())
        } else if continuityProbe {
            let alternate = MarkedEditor(frame: target.contentView!.bounds)
            alternate.streamRole = "other-window"
            target.contentView = alternate
            target.makeFirstResponder(alternate)
        } else {
            installAppKit(in: target.contentView!)
        }
        target.orderBack(nil)
        FileHandle.standardInput.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let command = String(decoding: data, as: UTF8.self)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch command {
                case "drag\n": self.stroke()
                case "continuity-notify\n" where self.continuityProbe:
                    if let editor = self.editor {
                        emit("control-notify")
                        NSAccessibility.post(element: editor, notification: .focusedUIElementChanged)
                    }
                case "continuity-switch\n" where self.continuityProbe:
                    emit("control-switch")
                    self.target?.makeKeyAndOrderFront(nil)
                case "continuity-resign\n" where self.continuityProbe:
                    emit("control-resign")
                    self.human?.resignKey()
                case "continuity-responder\n" where self.continuityProbe:
                    emit("control-responder")
                    if let window = self.human, let parent = window.contentView {
                        let alternate = MarkedEditor(frame: CGRect(x: 0, y: 0, width: 80, height: 60))
                        alternate.streamRole = "other-responder"
                        parent.addSubview(alternate)
                        window.makeFirstResponder(alternate)
                    }
                case "scoped-text\n": self.scopedText()
                case "pid-session\n": self.pidEvents(1)
                case "pid-private\n": self.pidEvents(2)
                case "pid-key\n": self.pidEvents(3)
                case "skylight-key\n": self.pidEvents(5)
                case "skylight-focus-key\n": self.pidEvents(6)
                case "skylight-mouse\n": self.pidEvents(7)
                case "inactive-key\n": self.pidEvents(5, inactive: true)
                case "inactive-focus-key\n": self.pidEvents(6, inactive: true)
                case "inactive-focus-only\n": self.pidEvents(6, inactive: true, focusOnly: true)
                case "inactive-mouse\n": self.pidEvents(7, inactive: true)
                case "mouse-first\n": self.pidEvents(7, firstMouse: true)
                case "mouse-subtype\n": self.pidEvents(7, mouseSubtype: 3)
                case "mouse-nonkey\n": self.pidEvents(7, firstMouse: true, preventKey: true)
                case "mouse-tracking\n": self.pidEvents(7, firstMouse: true, track: true)
                case "inactive-mouse-first\n": self.pidEvents(7, inactive: true, firstMouse: true)
                case "mouse-query-private\n": self.pidEvents(7, firstMouse: true, preventKey: true)
                case "mouse-query-session\n": self.pidEvents(7, firstMouse: true, preventKey: true, sourceState: .combinedSessionState)
                case "scoped-key\n": self.pidEvents(6, scopedKey: true)
                case "inactive-scoped-key\n": self.pidEvents(6, inactive: true, scopedKey: true)
                case "observe-routing\n":
                    self.target?.makeFirstResponder(nil)
                    ProbeApplication.activeProbe = 5
                    emit("routing-observe")
                default: break
                }
            }
        }
        emit("windows", ["pid": getpid(), "human": human.windowNumber, "target": target.windowNumber,
                         "appClass": String(describing: type(of: NSApp!))])
        if CommandLine.arguments.contains("continuity-mouse") {
            emit("human-pad-position", ["x": human.frame.midX,
                                        "y": CGDisplayBounds(CGMainDisplayID()).height - human.frame.minY - 35])
        }
        let timer = Timer(timeInterval: continuityProbe ? 0.008 : 0.04, repeats: true) { _ in
            MainActor.assumeIsolated {
                if editor.string.isEmpty && human.isKeyWindow && NSApp.isActive &&
                    !CommandLine.arguments.contains("continuity-type") {
                    editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                                         replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                emit("human", ["active": NSApp.isActive, "key": human.isKeyWindow,
                               "responder": human.firstResponder === editor, "marked": editor.hasMarkedText(),
                               "front": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                               "targetKey": target.isKeyWindow,
                               "targetResponder": self.probeEditor.map { target.firstResponder === $0 } ?? false])
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func installMenus(in view: NSView) {
        let context = ContextProbeButton(title: "Tracking Context", target: nil, action: nil)
        context.frame = CGRect(x: 24, y: 174, width: 160, height: 30)
        context.menu = NSMenu()
        let popup = NSPopUpButton(frame: CGRect(x: 24, y: 125, width: 160, height: 30), pullsDown: false)
        popup.setAccessibilityIdentifier("Tracking Popup")
        for menu in [context.menu, popup.menu].compactMap({ $0 }) {
            menu.delegate = self
            for char in "abcdefghijklmnopqrstuvwxyz" {
                menu.addItem(withTitle: "\(char) Item", action: #selector(menuSelected), keyEquivalent: "").target = self
            }
        }
        view.addSubview(context)
        view.addSubview(popup)
        let pad = DrawnMenuPad(frame: CGRect(x: 205, y: 174, width: 135, height: 30))
        pad.menu = context.menu
        view.addSubview(pad)
    }

    @objc func menuSelected() { emit("menu-selected") }

    func menuWillOpen(_ menu: NSMenu) {
        emit("menu-open", ["pid": getpid(), "active": NSApp.isActive])
        trackedMenu = menu
        let timer = Timer(timeInterval: 0.65, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackedMenu?.cancelTracking() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    func menuDidClose(_ menu: NSMenu) {
        trackedMenu = nil
        emit("menu-close", ["pid": getpid()])
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let item else { return }
        emit("menu-highlight", ["title": item.title])
        if let event = NSApp.currentEvent { traceStreamKey("menu-current", event) }
    }

    func installAppKit(in view: NSView) {
        let button = NSButton(title: "Count", target: self, action: #selector(increment))
        button.frame = CGRect(x: 24, y: 174, width: 120, height: 30)
        view.addSubview(button)
        let counter = NSTextField(labelWithString: "0")
        counter.setAccessibilityIdentifier("Counter")
        counter.frame = CGRect(x: 24, y: 132, width: 120, height: 26)
        view.addSubview(counter)
        self.counter = counter
        let field = ModelField(string: "seed")
        field.delegate = self
        field.setAccessibilityIdentifier("Editor")
        field.frame = CGRect(x: 24, y: 80, width: 240, height: 26)
        view.addSubview(field)
        if CommandLine.arguments.contains("eventprobe") {
            let probeEditor = ProbeEditor(frame: CGRect(x: 24, y: 108, width: 240, height: 22))
            probeEditor.string = "seed"
            view.addSubview(probeEditor)
            target?.makeFirstResponder(probeEditor)
            self.probeEditor = probeEditor
        }
        for (index, usesGlobalState) in [false, true].enumerated() {
            let canvas = TrackingView(frame: CGRect(x: 24 + CGFloat(index) * 161, y: 18, width: 150, height: 44))
            canvas.usesGlobalState = usesGlobalState
            view.addSubview(canvas)
            canvases.append(canvas)
        }
    }

    func stroke() {
        guard let target, !target.isKeyWindow, human?.isKeyWindow == true else { return }
        for canvas in canvases {
            for (type, offset) in [(NSEvent.EventType.leftMouseDown, 5), (.leftMouseDragged, 30), (.leftMouseUp, 50)] {
                let point = canvas.convert(CGPoint(x: offset, y: 15), to: nil)
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: target.windowNumber, context: nil,
                                                    eventNumber: 0, clickCount: 1, pressure: 1) else { return }
                switch type {
                case .leftMouseDown: canvas.mouseDown(with: event)
                case .leftMouseDragged: canvas.mouseDragged(with: event)
                case .leftMouseUp: canvas.mouseUp(with: event)
                default: break
                }
            }
        }
    }

    @objc func increment() {
        count += 1
        counter?.stringValue = String(count)
        counter?.textColor = count.isMultiple(of: 2) ? .systemBlue : .systemRed
        emit("model-count", ["value": count])
    }

    func controlTextDidChange(_ notification: Notification) {
        emit("model-edit-callback")
    }

    func windowDidResignKey(_ notification: Notification) {
        emit("resign-key", ["window": (notification.object as? NSWindow)?.windowNumber ?? 0])
    }

    func windowDidBecomeKey(_ notification: Notification) {
        emit("become-key", ["window": (notification.object as? NSWindow)?.windowNumber ?? 0])
    }

    func applicationDidResignActive(_ notification: Notification) {
        emit("resign-active")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        emit("become-active")
    }
}

final class ContinuityMousePad: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways,
                                                             .mouseEnteredAndExited, .mouseMoved],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { emit("human-pad-enter") }
    override func mouseExited(with event: NSEvent) { emit("human-pad-exit") }
    override func mouseMoved(with event: NSEvent) {
        emit("human-pad-move", ["x": event.locationInWindow.x, "y": event.locationInWindow.y,
                                "marker": event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
}

final class ModelField: NSTextField {
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        super.setAccessibilityValue(accessibilityValue)
        emit("storage-write", ["text": stringValue])
    }
}

final class TrackingView: NSView {
    var usesGlobalState = false
    var localHeld = false
    var points: [CGPoint] = []
    var firstMouse = false
    var track = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        emit("canvas-first-mouse", ["accepts": firstMouse, "wid": window?.windowNumber ?? 0])
        return firstMouse
    }

    override func mouseDown(with event: NSEvent) {
        localHeld = true
        if ProbeApplication.activeProbe != nil {
            emit("canvas-down", ["wid": event.windowNumber, "pressedMouseButtons": NSEvent.pressedMouseButtons])
        }
        if track, let window {
            let deadline = Date(timeIntervalSinceNow: 0.2)
            while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: deadline,
                                              inMode: .eventTracking, dequeue: true) {
                emit("canvas-tracking-event", ["kind": next.type.rawValue, "wid": next.windowNumber,
                                               "pressedMouseButtons": NSEvent.pressedMouseButtons])
                if next.type == .leftMouseUp { break }
            }
            localHeld = false
        }
    }

    override func mouseUp(with event: NSEvent) {
        localHeld = false
        if ProbeApplication.activeProbe != nil { emit("canvas-up", ["wid": event.windowNumber]) }
    }
    override func mouseDragged(with event: NSEvent) {
        let buttons = NSEvent.pressedMouseButtons
        let globalHeld = buttons & 1 != 0
        let painted = usesGlobalState ? globalHeld : localHeld
        if painted {
            points.append(convert(event.locationInWindow, from: nil))
            needsDisplay = true
        }
        emit("scoped-drag", ["policy": usesGlobalState ? "global" : "local",
                             "globalHeld": globalHeld, "pressedMouseButtons": buttons,
                             "painted": painted, "wid": event.windowNumber])
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.darkGray.setFill()
        bounds.fill()
        NSColor.yellow.setFill()
        for point in points { CGRect(x: point.x, y: point.y, width: 8, height: 8).fill() }
    }
}

struct SwiftControls: View {
    @State private var count = 0
    @State private var text = "seed"

    var body: some View {
        VStack {
            Button("Count") {
                count += 1
                emit("model-count", ["value": count])
            }
            Text(String(count)).accessibilityIdentifier("Counter")
                .foregroundStyle(count.isMultiple(of: 2) ? Color.blue : Color.red)
            TextField("Editor", text: $text).accessibilityIdentifier("Editor")
                .onChange(of: text) { _, value in emit("model-edit-callback", ["text": value]) }
        }.padding(30)
    }
}

@MainActor
func continuityStream(_ args: [String]) {
    guard (3...4).contains(args.count), let pid = pid_t(args[0]), let window = CGWindowID(args[1]),
          ["mark", "type"].contains(args[2]),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
          let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
          rows.contains(where: {
              $0[kCGWindowNumber as String] as? CGWindowID == window &&
                  $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
                  $0[kCGWindowName as String] as? String == "Universal Control Human"
          }) else {
        emit("stream-refused", ["reason": "synthetic foreground fixture identity unavailable"])
        return
    }
    let typing = args[2] == "type"
    guard !typing || CGPreflightPostEventAccess(),
          let source = CGEventSource(stateID: .hidSystemState) else {
        emit("stream-refused", ["reason": "event posting/source unavailable"])
        return
    }
    let app = AXUIElementCreateApplication(pid)
    var observer: AXObserver?
    let status = AXObserverCreate(pid, { _, _, notification, _ in
        MainActor.assumeIsolated { emit("ax-focus-notification", ["name": notification as String]) }
    }, &observer)
    guard status == .success, let observer else { return }
    for name in ["AXFocusedWindowChanged", "AXFocusedUIElementChanged"] {
        let result = AXObserverAddNotification(observer, app, name as CFString, nil)
        emit("ax-subscription", ["name": name, "status": result.rawValue])
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    var taps: [CFMachPort] = []
    if args.last == "tap" {
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap, .cgAnnotatedSessionEventTap] {
            let tap = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .listenOnly,
                                        eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, event, info in
                let tag = event.getIntegerValueField(.eventSourceUserData)
                if type == .keyDown, tag >> 16 == MarkedEditor.streamTag {
                    MainActor.assumeIsolated {
                        emit("tap-key", ["serial": tag & 0xffff, "stage": Int(bitPattern: info),
                                         "target": event.getIntegerValueField(.eventTargetUnixProcessID)])
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: UnsafeMutableRawPointer(bitPattern: Int(location.rawValue) + 1))
            emit("tap-install", ["stage": location.rawValue + 1, "available": tap != nil])
            if let tap, let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) {
                taps.append(tap)
                CFRunLoopAddSource(CFRunLoopGetCurrent(), runSource, .defaultMode)
            }
        }
    }
    defer { for tap in taps { CFMachPortInvalidate(tap) } }
    var previous: pid_t?
    let alphabet = Array("abcdefghijklmnopqrstuvwxyz".utf16)
    for serial in 1...140 {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if previous != front {
            emit("frontmost", ["pid": front ?? 0])
            previous = front
        }
        if typing && serial.isMultiple(of: 2) {
            let ch = alphabet[(serial / 2 - 1) % alphabet.count]
            let text = String(UnicodeScalar(ch)!)
            if front == pid {
                for down in [true, false] {
                    guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                    e.keyboardSetUnicodeString(stringLength: 1, unicodeString: [ch])
                    e.setIntegerValueField(.eventSourceUserData, value: (MarkedEditor.streamTag << 16) | Int64(serial))
                    if down { emit("stream-post", ["serial": serial, "character": text]) }
                    e.post(tap: .cghidEventTap)
                }
            } else {
                emit("stream-blocked", ["serial": serial, "front": front ?? 0])
            }
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }
}

@main
struct FixtureMain {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "continuity-stream" {
            continuityStream(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "chrome-key-probe" {
            chromeKeyProbe(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        #if COORDINATE_PROBE
        if CommandLine.arguments.dropFirst().first == "coordinate-probe" {
            coordinateProbe(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        #endif
        #if TRACKING_GATE
        if CommandLine.arguments.dropFirst().first == "tracking-gate" {
            trackingGate(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "tracking-send" {
            sendTrackingGate(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "tracking-focus-records" {
            sendTrackingFocusRecords(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "tracking-focus-stock" {
            sendTrackingFocusStock(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "tracking-human-click" {
            sendTrackingHumanClick(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        if CommandLine.arguments.dropFirst().first == "tracking-hid" {
            sendTrackingHID(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        #endif
        let app = ProbeApplication.shared
        app.setActivationPolicy(.regular)
        let fixture = Fixture()
        app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }
}
