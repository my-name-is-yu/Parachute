import AppKit
import CoreImage
import ImageIO
@preconcurrency import ScreenCaptureKit

func relayLog(_ event: String, _ fields: [String: Any] = [:]) {
    var row = fields
    row["event"] = event
    row["time"] = ProcessInfo.processInfo.systemUptime
    if let bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
        FileHandle.standardOutput.write(bytes + Data([10]))
    }
}

struct RelayInput: Decodable {
    let phase: String
    let x: Double
    let y: Double

    var point: CGPoint { CGPoint(x: x, y: y) }
}

@MainActor
private final class RelaySender {
    let target: Target
    let bounds: CGRect
    let front: NSRunningApplication
    let receiver: NSRunningApplication
    let source: CGEventSource
    let post: ControlSkyPost
    let set: ControlSkyInteger
    let locate: ControlSkyLocation
    let tabletPoint: Bool
    private var primed = false
    private var held: CGPoint?
    private var previous: CGPoint?

    init?(target: Target, tabletPoint: Bool) {
        guard let front = NSWorkspace.shared.frontmostApplication, let receiver = NSRunningApplication(processIdentifier: target.pid),
              front.processIdentifier != target.pid, front.processIdentifier != getpid(), !receiver.isActive,
              CGPreflightPostEventAccess(), let bounds = windowBounds(target), !bounds.isEmpty,
              let source = CGEventSource(stateID: .privateState),
              let post = controlSky("SLEventPostToPid", ControlSkyPost.self),
              let set = controlSky("SLEventSetIntegerValueField", ControlSkyInteger.self),
              let locate = controlSky("CGEventSetWindowLocation", ControlSkyLocation.self) else { return nil }
        self.target = target
        self.bounds = bounds
        self.front = front
        self.receiver = receiver
        self.source = source
        self.post = post
        self.set = set
        self.locate = locate
        self.tabletPoint = tabletPoint
    }

    private func identity() -> Bool { !receiver.isTerminated && windowBounds(target) == bounds }

    private func safe() -> Bool {
        identity() && !front.isTerminated && !receiver.isActive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier == front.processIdentifier
    }

    func prime() async -> Bool {
        for (kind, subtype, delay): (UInt8, UInt8, UInt64) in [(0x0D, 1, 120), (1, 0, 50)] {
            guard safe(), controlFocus(target.pid, window: target.windowID, kind: kind, subtype: subtype) else { return false }
            relayLog("relay-prime", ["kind": kind])
            try? await Task.sleep(nanoseconds: delay * 1_000_000)
        }
        primed = safe()
        return primed
    }

    func input(_ phase: String, at point: CGPoint) {
        guard primed, safe() else {
            end()
            relayLog("relay-refused", ["phase": phase, "reason": "identity or foreground changed"])
            return
        }
        let kind: CGEventType
        switch (phase, held) {
        case ("hover", nil): kind = .mouseMoved
        case ("down", nil): kind = .leftMouseDown
        case ("move", .some): kind = .leftMouseDragged
        case ("up", .some): kind = .leftMouseUp
        default:
            relayLog("relay-refused", ["phase": phase, "reason": "unexpected phase"])
            return
        }
        if send(kind, point) {
            if kind == .leftMouseUp { held = nil }
            else if kind != .mouseMoved { held = point }
        }
    }

    func end() {
        if let held, identity() { _ = send(.leftMouseUp, held) }
        held = nil
        primed = false
    }

    private func send(_ kind: CGEventType, _ point: CGPoint) -> Bool {
        let global = CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y)
        guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: global,
                                  mouseButton: .left) else { return false }
        let old = previous ?? point
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        event.setIntegerValueField(.mouseEventNumber, value: 17)
        event.setDoubleValueField(.mouseEventPressure, value: kind == .leftMouseDown || kind == .leftMouseDragged ? 1 : 0)
        let delta = CGPoint(x: point.x.rounded() - old.x.rounded(), y: point.y.rounded() - old.y.rounded())
        let cursor = CGEvent(source: nil)?.location
        let shared = CGEventSource.buttonState(.combinedSessionState, button: .left)
        controlCoordinate(event, pid: target.pid, window: target.windowID, location: point, delta: delta,
                          post: post, set: set, setLocation: locate, mouseSubtype: tabletPoint ? 1 : 0)
        previous = point
        relayLog("relay-post", ["kind": kind.rawValue, "x": point.x, "y": point.y,
                                "sharedLeft": shared, "cursorX": cursor?.x ?? -1, "cursorY": cursor?.y ?? -1])
        return true
    }
}

@MainActor
private final class RelayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class RelaySurface: NSView {
    let sender: RelaySender
    var image: CGImage? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(frame: NSRect, sender: RelaySender) {
        self.sender = sender
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
        if let image {
            NSImage(cgImage: image, size: bounds.size).draw(in: bounds, from: .zero,
                                                            operation: .sourceOver, fraction: 1, respectFlipped: true,
                                                            hints: nil)
        }
    }

    func accept(_ phase: String, at point: CGPoint) {
        guard image != nil, bounds.contains(point) else {
            if phase == "up" { sender.end() }
            relayLog("surface-refused", ["phase": phase, "reason": "outside the visible proxy frame"])
            return
        }
        let x = sender.bounds.width * point.x / bounds.width
        let y = sender.bounds.height * point.y / bounds.height
        relayLog("surface-input", ["phase": phase, "x": point.x, "y": point.y])
        sender.input(phase, at: CGPoint(x: x, y: y))
    }

    override func mouseMoved(with event: NSEvent) { accept("hover", at: convert(event.locationInWindow, from: nil)) }
    override func mouseDown(with event: NSEvent) { accept("down", at: convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { accept("move", at: convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { accept("up", at: convert(event.locationInWindow, from: nil)) }
}

private final class RelayFrames: NSObject, SCStreamOutput {
    private let context = CIContext()
    private let output: URL
    private let update: @MainActor @Sendable (CGImage) -> Void
    private var sequence = 0
    private var last = -1.0

    init(output: URL, update: @escaping @MainActor @Sendable (CGImage) -> Void) {
        self.output = output
        self.update = update
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = sample.imageBuffer,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        let received = ProcessInfo.processInfo.systemUptime
        let source = CIImage(cvImageBuffer: buffer)
        guard let image = context.createCGImage(source, from: source.extent) else { return }
        let update = self.update
        DispatchQueue.main.async { update(image) }
        guard received - last >= 0.055, sequence < 200 else { return }
        last = received
        sequence += 1
        let name = String(format: "frame-%04d.png", sequence)
        guard let destination = CGImageDestinationCreateWithURL(output.appendingPathComponent(name) as CFURL,
                                                               "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        if CGImageDestinationFinalize(destination) { relayLog("relay-frame", ["file": name, "received": received]) }
    }
}

@main
struct CoordinateRelay {
    @MainActor
    static func run(_ args: [String]) async {
        guard args.count == 3 || (args.count == 4 && args.last == "--tablet-point"),
              let pid = pid_t(args[0]), let wid = CGWindowID(args[1]),
              CGPreflightScreenCaptureAccess(),
              let sender = RelaySender(target: Target(pid: pid, windowID: wid), tabletPoint: args.count == 4),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              let window = content.windows.first(where: { $0.windowID == wid && $0.owningApplication?.processID == pid })
        else { relayLog("relay-refused", ["reason": "target, foreground, or capture unavailable"]); exit(1) }
        let size = CGSize(width: 480, height: 480 * sender.bounds.height / sender.bounds.width)
        let origin = NSPoint(x: (NSScreen.main?.visibleFrame.maxX ?? 1000) - size.width - 10, y: 48)
        let panel = RelayPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Coordinate video relay"
        panel.level = .floating
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        let surface = RelaySurface(frame: NSRect(origin: .zero, size: size), sender: sender)
        panel.contentView = surface
        let config = SCStreamConfiguration()
        config.width = Int(sender.bounds.width)
        config.height = Int(sender.bounds.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 15)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: nil)
        let frames = RelayFrames(output: URL(fileURLWithPath: args[2], isDirectory: true)) { surface.image = $0 }
        do {
            try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label: "relay-frames"))
            try await stream.startCapture()
        } catch {
            relayLog("relay-refused", ["reason": String(describing: error)])
            exit(1)
        }
        panel.orderFrontRegardless()
        guard await sender.prime() else { relayLog("relay-refused", ["reason": "priming failed"]); exit(1) }
        relayLog("relay-ready", ["width": size.width, "height": size.height, "targetWidth": sender.bounds.width,
                                 "targetHeight": sender.bounds.height, "window": panel.windowNumber,
                                 "front": sender.front.processIdentifier])
        DispatchQueue.global().async {
            while let line = readLine() {
                guard let input = try? JSONDecoder().decode(RelayInput.self, from: Data(line.utf8)) else { continue }
                DispatchQueue.main.sync { surface.accept(input.phase, at: input.point) }
            }
            DispatchQueue.main.async {
                sender.end()
                panel.orderOut(nil)
                Task {
                    try? await stream.stopCapture()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    @MainActor
    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.dropFirst().first == "--human" {
            runRelayHuman(Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        app.setActivationPolicy(.accessory)
        Task { await run(Array(CommandLine.arguments.dropFirst())) }
        app.run()
    }
}
