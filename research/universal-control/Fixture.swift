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
    override func keyDown(with event: NSEvent) {
        if ProbeApplication.activeProbe != nil {
            emit("human-key", ["hadMark": hasMarkedText(), "wid": event.windowNumber,
                               "receiver": window?.windowNumber ?? 0, "characters": event.characters ?? ""])
        }
        super.keyDown(with: event)
    }

    override func unmarkText() {
        emit("human-unmark", ["hadMark": hasMarkedText()])
        super.unmarkText()
    }
}

@MainActor
final class Fixture: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    var human: NSWindow?
    var target: NSWindow?
    var editor: MarkedEditor?
    var probeEditor: NSTextView?
    var counter: NSTextField?
    var canvases: [TrackingView] = []
    var count = 0
    var timer: Timer?
    let swiftUI = CommandLine.arguments.contains("swiftui")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let human = NSWindow(contentRect: CGRect(x: 60, y: 100, width: 450, height: 250),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        human.title = "Universal Control Human"
        human.delegate = self
        let editor = MarkedEditor(frame: human.contentView!.bounds)
        human.contentView = editor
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
        if swiftUI {
            target.contentView = NSHostingView(rootView: SwiftControls())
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
        let timer = Timer(timeInterval: 0.04, repeats: true) { _ in
            MainActor.assumeIsolated {
                if editor.string.isEmpty && human.isKeyWindow && NSApp.isActive {
                    editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                                         replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                emit("human", ["active": NSApp.isActive, "key": human.isKeyWindow,
                               "responder": human.firstResponder === editor, "marked": editor.hasMarkedText(),
                               "targetKey": target.isKeyWindow,
                               "targetResponder": self.probeEditor.map { target.firstResponder === $0 } ?? false])
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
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

@main
struct FixtureMain {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "chrome-key-probe" {
            chromeKeyProbe(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        let app = ProbeApplication.shared
        app.setActivationPolicy(.regular)
        let fixture = Fixture()
        app.delegate = fixture
        withExtendedLifetime(fixture) { app.run() }
    }
}
